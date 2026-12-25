import hashlib
import importlib.util
import io
import os
from pathlib import Path
import struct
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('llm_fetch', Path(__file__).parents[1] / 'local-llm-fetch.py')
assert spec and spec.loader, 'local-llm-fetch.py not found next to tests/'
fetch = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fetch)

REVISION = 'a' * 40
TEMPLATE = '{{ bos_token }}{% for m in messages %}{{ m.content }}{% endfor %}'


def gguf_string(text):
    data = text.encode()
    return struct.pack('<Q', len(data)) + data


def gguf(template=TEMPLATE, tokens=3):
    """A minimal GGUF v3 header: a token array before the chat template, as real files have."""
    kvs = [
        gguf_string('general.architecture') + struct.pack('<I', 8) + gguf_string('llama'),
        gguf_string('llama.context_length') + struct.pack('<I', 4) + struct.pack('<I', 4096),
        gguf_string('tokenizer.ggml.tokens') + struct.pack('<I', 9) + struct.pack('<IQ', 8, tokens)
        + b''.join(gguf_string(f'tok{i}') for i in range(tokens)),
        gguf_string('tokenizer.ggml.scores') + struct.pack('<I', 9) + struct.pack('<IQ', 6, tokens)
        + b'\0' * 4 * tokens,
    ]
    if template is not None:
        kvs.append(gguf_string('tokenizer.chat_template') + struct.pack('<I', 8) + gguf_string(template))
    return b'GGUF' + struct.pack('<IQQ', 3, 0, len(kvs)) + b''.join(kvs) + b'\0' * 64


def pin(data):
    return {'sha256': hashlib.sha256(data).hexdigest(), 'size': len(data)}


class FakeResponse(io.BytesIO):
    status = 200

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.close()


class opener_for:
    """urlopen stand-in serving {url: bytes}; records the URLs requested."""

    def __init__(self, contents):
        self.contents, self.calls = contents, []

    def __call__(self, request, timeout=None):
        del timeout
        self.calls.append(request.full_url)
        return FakeResponse(self.contents[request.full_url])


class LocalModelFetchTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.data = gguf()
        self.entry = {'repo': 'org/model-GGUF', 'file': 'model-Q4.gguf', 'revision': REVISION,
                      'files': {'model-Q4.gguf': pin(self.data)}}
        self.url = f'https://huggingface.co/org/model-GGUF/resolve/{REVISION}/model-Q4.gguf'
        self.base = self.root / 'models--org--model-GGUF'

    def tearDown(self):
        self.tmp.cleanup()

    def run_fetch(self, entry=None, contents=None):
        opener = opener_for(contents or {self.url: self.data})
        logs = []
        fetch.fetch(self.root, 'm', entry or self.entry, opener=opener, log=logs.append)
        return opener, logs

    def test_fetch_writes_llama_cpp_cache_layout(self):
        opener, logs = self.run_fetch()
        self.assertEqual(opener.calls, [self.url])
        sha = self.entry['files']['model-Q4.gguf']['sha256']
        link = self.base / 'snapshots' / REVISION / 'model-Q4.gguf'
        self.assertTrue(link.is_symlink())
        self.assertEqual(os.readlink(link), f'../../blobs/{sha}')
        self.assertEqual(link.read_bytes(), self.data)
        self.assertEqual((self.base / 'refs' / 'main').read_text(), REVISION)
        self.assertEqual(fetch.resolve(self.root, 'm', self.entry), [])
        self.assertIn('m: WARNING no pinned chat template; the embedded one will be used', logs)

    def test_fetch_is_idempotent_and_does_not_download_again(self):
        self.run_fetch()
        opener, logs = self.run_fetch()
        self.assertEqual(opener.calls, [])
        self.assertTrue(any('already cached' in line for line in logs))

    def test_existing_blob_is_hashed_once_before_it_counts(self):
        sha = self.entry['files']['model-Q4.gguf']['sha256']
        blob = self.base / 'blobs' / sha
        blob.parent.mkdir(parents=True)
        blob.write_bytes(self.data)  # e.g. moved in by hand: right name and size, never hashed here
        opener, logs = self.run_fetch()
        self.assertEqual(opener.calls, [])
        self.assertIn('m: model-Q4.gguf sha256 verified', logs)
        self.assertTrue((self.base / 'verified' / sha).is_file())
        _, logs = self.run_fetch()
        self.assertTrue(any('already cached and verified' in line for line in logs))

    def test_existing_blob_with_wrong_contents_is_replaced(self):
        sha = self.entry['files']['model-Q4.gguf']['sha256']
        blob = self.base / 'blobs' / sha
        blob.parent.mkdir(parents=True)
        blob.write_bytes(self.data[:-1] + b'\1')  # same size, tampered
        opener, _ = self.run_fetch()
        self.assertEqual(opener.calls, [self.url])
        self.assertEqual(blob.read_bytes(), self.data)

    def test_run_refuses_a_blob_never_hashed(self):
        self.run_fetch()
        (self.base / 'verified' / self.entry['files']['model-Q4.gguf']['sha256']).unlink()
        self.assertIn('model-Q4.gguf: never hashed by local-llm-fetch', fetch.resolve(self.root, 'm', self.entry))

    def test_hash_mismatch_leaves_nothing_behind(self):
        tampered = self.data[:-1] + b'\1'
        with self.assertRaisesRegex(fetch.PinError, 'does not match the pinned'):
            self.run_fetch(contents={self.url: tampered})
        self.assertEqual(list((self.base / 'blobs').iterdir()), [])
        self.assertFalse((self.base / 'refs' / 'main').exists())
        self.assertFalse((self.base / 'verified').exists() and any((self.base / 'verified').iterdir()))

    def test_oversized_download_is_cut_off(self):
        with self.assertRaisesRegex(fetch.PinError, 'larger than the pinned'):
            self.run_fetch(contents={self.url: self.data + b'payload' * 2_000_000})
        self.assertEqual(list((self.base / 'blobs').iterdir()), [])

    def test_short_download_is_rejected(self):
        with self.assertRaisesRegex(fetch.PinError, 'bytes, pinned'):
            self.run_fetch(contents={self.url: self.data[:10]})

    def test_split_parts_must_all_be_pinned(self):
        entry = dict(self.entry, file='Q3/m-00001-of-00002.gguf',
                     files={'Q3/m-00001-of-00002.gguf': pin(self.data)})
        with self.assertRaisesRegex(fetch.PinError, 'split part Q3/m-00002-of-00002.gguf'):
            fetch.check_entry('m', entry)

    def test_split_model_in_a_folder_is_fetched_and_linked(self):
        second = b'engram table'
        entry = dict(self.entry, file='Q3/m-00001-of-00002.gguf',
                     files={'Q3/m-00001-of-00002.gguf': pin(self.data), 'Q3/m-00002-of-00002.gguf': pin(second)})
        prefix = f'https://huggingface.co/org/model-GGUF/resolve/{REVISION}/Q3/'
        self.run_fetch(entry, {prefix + 'm-00001-of-00002.gguf': self.data, prefix + 'm-00002-of-00002.gguf': second})
        link = self.base / 'snapshots' / REVISION / 'Q3' / 'm-00002-of-00002.gguf'
        self.assertTrue(os.readlink(link).startswith('../../../blobs/'))
        self.assertEqual(link.read_bytes(), second)
        self.assertEqual(fetch.resolve(self.root, 'm', entry), [])

    def test_entry_validation(self):
        for change, message in [
            ({'revision': 'main'}, 'revision'),
            ({'files': {}}, 'no pinned sha256'),
            ({'files': {'model-Q4.gguf': {'sha256': 'ABC', 'size': 1}}}, '64 lowercase hex'),
            ({'files': {'model-Q4.gguf': pin(b'x'), '../escape.gguf': pin(b'y')}}, 'not a relative path'),
        ]:
            with self.subTest(change=change), self.assertRaisesRegex(fetch.PinError, message):
                fetch.check_entry('m', dict(self.entry, **change))

    def test_resolve_reports_unfetched_and_swapped_files(self):
        self.assertIn('model-Q4.gguf: not fetched', fetch.resolve(self.root, 'm', self.entry))
        self.run_fetch()
        # Point the snapshot at another blob, as a tampered cache would.
        other = self.base / 'blobs' / ('b' * 64)
        other.write_bytes(self.data)
        link = self.base / 'snapshots' / REVISION / 'model-Q4.gguf'
        link.unlink()
        link.symlink_to(f'../../blobs/{"b" * 64}')
        self.assertTrue(any('not blob' in p for p in fetch.resolve(self.root, 'm', self.entry)))
        (self.base / 'refs' / 'main').write_text('c' * 40)
        self.assertTrue(any('refs/main' in p for p in fetch.resolve(self.root, 'm', self.entry)))

    def test_verify_rehashes_blob_contents(self):
        self.run_fetch()
        logs = []
        self.assertEqual(fetch.verify(self.root, 'm', self.entry, log=logs.append), 0)
        blob = self.base / 'blobs' / self.entry['files']['model-Q4.gguf']['sha256']
        os.chmod(blob, 0o644)
        blob.write_bytes(self.data[:-1] + b'\1')  # same size, different contents
        self.assertEqual(fetch.verify(self.root, 'm', self.entry, log=logs.append), 1)
        self.assertTrue(any('does not match' in line for line in logs))
        # A failed re-hash withdraws the blob: the launch check refuses it.
        self.assertTrue(any('never hashed' in p for p in fetch.resolve(self.root, 'm', self.entry)))

    def test_run_refuses_unfetched_model_and_execs_pinned_one(self):
        catalog = {'m': self.entry}
        with patch.object(fetch, 'load_catalog', return_value=catalog), \
                patch.dict(os.environ, {'LLAMA_CACHE': str(self.root)}), \
                patch.object(fetch.os, 'execv') as execv:
            with self.assertRaisesRegex(fetch.PinError, 'refusing to start.*just llama-fetch m'):
                fetch.main(['run', 'm', '--', '/bin/llama-server', '--offline'])
            execv.assert_not_called()
            self.run_fetch()
            fetch.main(['run', 'm', '--', '/bin/llama-server', '--offline'])
            execv.assert_called_once_with('/bin/llama-server', ['/bin/llama-server', '--offline'])

    def test_template_extraction_from_file_and_ranged_url(self):
        path = self.root / 'm.gguf'
        path.write_bytes(gguf(tokens=5000))
        self.assertEqual(fetch.chat_templates(path), {'tokenizer.chat_template': TEMPLATE})
        data = gguf(tokens=5000)

        def ranged(request, timeout=None):
            del timeout
            start, end = map(int, request.headers['Range'].split('=')[1].split('-'))
            response = FakeResponse(data[start:end + 1])
            response.status = 206
            return response
        with patch.object(fetch, 'CHUNK', 1024):
            self.assertEqual(fetch.chat_templates('https://example.invalid/m.gguf', opener=ranged),
                             {'tokenizer.chat_template': TEMPLATE})

    def test_template_report_compares_with_pinned_file(self):
        pinned = self.root / 'm.jinja'
        pinned.write_text(TEMPLATE)
        self.run_fetch()
        gguf_path = self.base / 'snapshots' / REVISION / 'model-Q4.gguf'
        logs = []
        fetch.template_report('m', dict(self.entry, chatTemplate=str(pinned)), gguf_path, logs.append)
        self.assertEqual(logs, ['m: embedded chat template matches the pinned one'])
        pinned.write_text('different')
        logs.clear()
        fetch.template_report('m', dict(self.entry, chatTemplate=str(pinned)), gguf_path, logs.append)
        self.assertIn('differs', logs[0])

    def test_not_a_gguf(self):
        path = self.root / 'x.gguf'
        path.write_bytes(b'MZ\x90\x00' + b'\0' * 64)
        with self.assertRaisesRegex(fetch.PinError, 'not a GGUF'):
            fetch.chat_templates(path)


if __name__ == '__main__':
    unittest.main()
