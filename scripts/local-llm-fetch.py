#!/usr/bin/env python3
"""Fetch, verify and launch catalogue GGUF models from a pinned, hash-checked cache.

The model cache uses llama.cpp's Hugging Face layout (LLAMA_CACHE):

    models--<org>--<repo>/blobs/<sha256>             file contents
    models--<org>--<repo>/snapshots/<revision>/<path> relative symlink to the blob
    models--<org>--<repo>/refs/main                  revision llama.cpp --offline uses
    models--<org>--<repo>/verified/<sha256>          this tool hashed the blob (llama.cpp ignores it)

The cache is owned by the llm-models user, which only local-llm-fetch@ and
local-llm-verify@ run as; llama-swap and llm-bench read it through the group
and cannot change it. A blob counts as verified only once this tool has hashed
it, whether it downloaded it or found it already there.

Only `fetch` touches the network, and only inside local-llm-fetch@.service.
llama-swap runs offline behind `run`, which refuses to start llama-server
unless every file of the model resolves to a blob named by its pinned sha256
with the pinned size. `verify` re-hashes the blobs.

Commands:
  fetch KEY...                 download missing files, checking size and sha256
  verify KEY... | --all        re-hash cached files; non-zero exit on any problem
  run KEY -- COMMAND...        cheap pin check, then exec COMMAND
  template SOURCE [-o FILE]    print a GGUF's embedded chat template(s); SOURCE is a
                               path or an https URL (read with Range requests)
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import struct
import sys
import tempfile
import urllib.error
import urllib.request

CONTROL = Path('/etc/local-llm/control.json')
ENDPOINT = 'https://huggingface.co'
CHUNK = 8 * 1024 * 1024
SHA256 = re.compile(r'^[0-9a-f]{64}$')
REVISION = re.compile(r'^[0-9a-f]{40}$')
SPLIT = re.compile(r'^(.+)-(\d{5})-of-(\d{5})\.gguf$')
USER_AGENT = 'local-llm-fetch'


class PinError(Exception):
    pass


def load_catalog(path=CONTROL):
    return json.loads(Path(path).read_text())['catalog']


def cache_root():
    root = os.environ.get('LLAMA_CACHE')
    if not root:
        raise PinError('LLAMA_CACHE is not set (run through local-llm-fetch@.service or llama-swap)')
    return Path(root)


def repo_dir(root, repo):
    return root / ('models--' + repo.replace('/', '--'))


def check_entry(key, entry):
    """The catalogue entry pins a revision and every file the model loads."""
    revision, files = entry.get('revision', ''), entry.get('files') or {}
    if not REVISION.match(revision):
        raise PinError(f'{key}: no pinned 40-character revision')
    if entry['file'] not in files:
        raise PinError(f'{key}: {entry["file"]} has no pinned sha256')
    split = SPLIT.match(Path(entry['file']).name)
    if split:
        parent = str(Path(entry['file']).parent)
        prefix = '' if parent == '.' else parent + '/'
        count = int(split.group(3))
        for index in range(1, count + 1):
            part = f'{prefix}{split.group(1)}-{index:05d}-of-{count:05d}.gguf'
            if part not in files:
                raise PinError(f'{key}: split part {part} has no pinned sha256')
    for path, pin in files.items():
        if not SHA256.match(pin.get('sha256', '')):
            raise PinError(f'{key}: {path}: sha256 must be 64 lowercase hex characters')
        if not isinstance(pin.get('size'), int) or pin['size'] <= 0:
            raise PinError(f'{key}: {path}: size must be a positive integer')
        if path.startswith('/') or '..' in Path(path).parts:
            raise PinError(f'{key}: {path}: not a relative path inside the repository')
    return revision, files


def resolve(root, key, entry):
    """Problems with the cache for this entry, without hashing (cheap)."""
    revision, files = check_entry(key, entry)
    base = repo_dir(root, entry['repo'])
    problems = []
    ref = base / 'refs' / 'main'
    try:
        if ref.read_text().strip() != revision:
            problems.append(f'refs/main is not the pinned revision {revision[:12]}')
    except OSError:
        problems.append('refs/main is missing')
    blobs = (base / 'blobs').resolve()
    for path, pin in files.items():
        link = base / 'snapshots' / revision / path
        try:
            target = link.resolve(strict=True)
        except OSError:
            problems.append(f'{path}: not fetched')
            continue
        if target.parent != blobs or target.name != pin['sha256']:
            problems.append(f'{path}: resolves to {target}, not blob {pin["sha256"][:12]}')
        elif target.stat().st_size != pin['size']:
            problems.append(f'{path}: size {target.stat().st_size}, pinned {pin["size"]}')
        elif not marker(base, pin['sha256']).is_file():
            problems.append(f'{path}: never hashed by local-llm-fetch')
    return problems


def marker(base, sha256):
    return base / 'verified' / sha256


def mark_verified(base, sha256):
    path = marker(base, sha256)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(sha256 + '\n')


def hash_file(path, progress=None):
    digest = hashlib.sha256()
    done = 0
    with open(path, 'rb') as stream:
        while block := stream.read(CHUNK):
            digest.update(block)
            done += len(block)
            if progress:
                progress(done)
    return digest.hexdigest()


def atomic_write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile('w', dir=path.parent, delete=False) as stream:
        stream.write(text)
        temporary = Path(stream.name)
    os.chmod(temporary, 0o644)
    os.replace(temporary, path)


def link_snapshot(base, revision, path, sha256):
    link = base / 'snapshots' / revision / path
    link.parent.mkdir(parents=True, exist_ok=True)
    target = os.path.relpath(base / 'blobs' / sha256, link.parent)
    if link.is_symlink() and os.readlink(link) == target:
        return
    temporary = link.with_name(f'.{link.name}.link')
    temporary.unlink(missing_ok=True)
    os.symlink(target, temporary)
    os.replace(temporary, link)


def download(url, destination, pin, opener=urllib.request.urlopen, log=print):
    """Stream url to destination, hashing as it goes; raise PinError on mismatch."""
    partial = destination.with_name(destination.name + '.fetch-part')
    partial.unlink(missing_ok=True)
    digest, done, reported = hashlib.sha256(), 0, 0
    request = urllib.request.Request(url, headers={'User-Agent': USER_AGENT})
    try:
        with opener(request, timeout=60) as response, open(partial, 'wb') as out:
            while block := response.read(CHUNK):
                done += len(block)
                if done > pin['size']:
                    raise PinError(f'{url}: larger than the pinned {pin["size"]} bytes')
                digest.update(block)
                out.write(block)
                if done - reported >= 1024 ** 3:
                    reported = done
                    log(f'  {done / 1024 ** 3:.1f} / {pin["size"] / 1024 ** 3:.1f} GiB')
            out.flush()
            os.fsync(out.fileno())
        if done != pin['size']:
            raise PinError(f'{url}: {done} bytes, pinned {pin["size"]}')
        if digest.hexdigest() != pin['sha256']:
            raise PinError(f'{url}: sha256 {digest.hexdigest()} does not match the pinned {pin["sha256"]}')
        os.chmod(partial, 0o444)
        os.replace(partial, destination)
    finally:
        partial.unlink(missing_ok=True)


def fetch(root, key, entry, opener=urllib.request.urlopen, log=print):
    revision, files = check_entry(key, entry)
    base = repo_dir(root, entry['repo'])
    (base / 'blobs').mkdir(parents=True, exist_ok=True)
    for path, pin in files.items():
        blob = base / 'blobs' / pin['sha256']
        cached = blob.is_file() and not blob.is_symlink() and blob.stat().st_size == pin['size']
        if cached and marker(base, pin['sha256']).is_file():
            log(f'{key}: {path} already cached and verified ({pin["sha256"][:12]})')
        elif cached:
            # Present but never hashed here (an older llama.cpp download, or
            # moved in by hand): hash it before anything may load it.
            log(f'{key}: {path} cached but not yet verified; hashing')
            actual = hash_file(blob)
            if actual == pin['sha256']:
                mark_verified(base, pin['sha256'])
                log(f'{key}: {path} sha256 verified')
            else:
                log(f'{key}: {path}: sha256 {actual} does not match; downloading again')
                cached = False
        if not cached:
            marker(base, pin['sha256']).unlink(missing_ok=True)
            if blob.exists() or blob.is_symlink():
                if blob.is_file() and not blob.is_symlink() and blob.stat().st_size != pin['size']:
                    log(f'{key}: {path}: cached blob has the wrong size; downloading again')
                blob.unlink()
            url = f'{ENDPOINT}/{entry["repo"]}/resolve/{revision}/{path}'
            log(f'{key}: downloading {path} ({pin["size"] / 1024 ** 3:.2f} GiB) at {revision[:12]}')
            download(url, blob, pin, opener=opener, log=log)
            mark_verified(base, pin['sha256'])
            log(f'{key}: {path} sha256 verified')
        link_snapshot(base, revision, path, pin['sha256'])
    atomic_write(base / 'refs' / 'main', revision)
    template_report(key, entry, base / 'snapshots' / revision / entry['file'], log)


def verify(root, key, entry, log=print):
    """Re-hash every file; return the number of problems."""
    revision, files = check_entry(key, entry)
    problems = resolve(root, key, entry)
    base = repo_dir(root, entry['repo'])
    for path, pin in files.items():
        blob = base / 'blobs' / pin['sha256']
        if not blob.is_file():
            continue
        actual = hash_file(blob)
        if actual != pin['sha256']:
            problems.append(f'{path}: sha256 {actual} does not match the pinned {pin["sha256"]}')
            marker(base, pin['sha256']).unlink(missing_ok=True)
        else:
            mark_verified(base, pin['sha256'])
    for problem in problems:
        log(f'{key}: {problem}')
    if not problems:
        log(f'{key}: OK ({len(files)} file{"s" if len(files) > 1 else ""}, revision {revision[:12]})')
    return len(problems)


# GGUF metadata (https://github.com/ggml-org/ggml/blob/master/docs/gguf.md):
# magic, version, tensor count, key/value count, then the key/value pairs.
SCALARS = {0: '<B', 1: '<b', 2: '<H', 3: '<h', 4: '<I', 5: '<i', 6: '<f', 7: '<?', 10: '<Q', 11: '<q', 12: '<d'}
STRING, ARRAY = 8, 9


class Reader:
    """Sequential reads from a file or an https URL (fetched in ranges)."""

    def __init__(self, source, opener=urllib.request.urlopen):
        self.source, self.opener = source, opener
        self.remote = str(source).startswith('https://')
        self.stream = None if self.remote else open(source, 'rb')
        self.buffer, self.start, self.offset = b'', 0, 0

    def read(self, count):
        if self.stream is not None:
            data = self.stream.read(count)
        else:
            end = self.offset + count
            while self.start + len(self.buffer) < end:
                begin = self.start + len(self.buffer)
                request = urllib.request.Request(self.source, headers={
                    'User-Agent': USER_AGENT, 'Range': f'bytes={begin}-{begin + max(CHUNK, count) - 1}'})
                with self.opener(request, timeout=60) as response:
                    if getattr(response, 'status', 206) != 206:
                        raise PinError(f'{self.source}: server ignored the Range request')
                    block = response.read()
                if not block:
                    break
                # Keep only what is still needed: the tokenizer arrays are large.
                keep = self.offset - self.start
                self.buffer, self.start = self.buffer[keep:] + block, self.start + keep
            data = self.buffer[self.offset - self.start:end - self.start]
        if len(data) != count:
            raise PinError(f'{self.source}: truncated GGUF header')
        self.offset += count
        return data

    def unpack(self, fmt):
        return struct.unpack(fmt, self.read(struct.calcsize(fmt)))[0]

    def string(self):
        return self.read(self.unpack('<Q')).decode('utf-8', 'replace')

    def skip_value(self, kind):
        if kind == STRING:
            self.read(self.unpack('<Q'))
        elif kind == ARRAY:
            item, count = self.unpack('<I'), self.unpack('<Q')
            if item in SCALARS:
                self.read(struct.calcsize(SCALARS[item]) * count)
            else:
                for _ in range(count):
                    self.skip_value(item)
        elif kind in SCALARS:
            self.read(struct.calcsize(SCALARS[kind]))
        else:
            raise PinError(f'{self.source}: unknown GGUF value type {kind}')

    def close(self):
        if self.stream:
            self.stream.close()


def chat_templates(source, opener=urllib.request.urlopen):
    """{key: template} for every tokenizer.chat_template* string in the header."""
    reader = Reader(source, opener)
    try:
        if reader.read(4) != b'GGUF':
            raise PinError(f'{source}: not a GGUF file')
        version = reader.unpack('<I')
        if version < 2:
            raise PinError(f'{source}: GGUF version {version} is not supported')
        reader.unpack('<Q')
        count = reader.unpack('<Q')
        found = {}
        for _ in range(count):
            key, kind = reader.string(), reader.unpack('<I')
            if key.startswith('tokenizer.chat_template') and kind == STRING:
                found[key] = reader.string()
            else:
                reader.skip_value(kind)
        return found
    finally:
        reader.close()


def template_report(key, entry, gguf, log=print):
    """Say whether the GGUF's embedded template matches the pinned one in use."""
    pinned = entry.get('chatTemplate')
    try:
        embedded = chat_templates(gguf).get('tokenizer.chat_template')
    except (OSError, PinError) as error:
        log(f'{key}: could not read the embedded chat template: {error}')
        return
    if not pinned:
        log(f'{key}: WARNING no pinned chat template; the embedded one will be used')
        return
    if embedded is not None and embedded == Path(pinned).read_text():
        log(f'{key}: embedded chat template matches the pinned one')
    else:
        log(f'{key}: embedded chat template differs from the pinned one, which is what llama-server uses')


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest='command', required=True)
    sub.add_parser('fetch').add_argument('keys', nargs='+')
    verify_parser = sub.add_parser('verify')
    verify_parser.add_argument('keys', nargs='*')
    verify_parser.add_argument('--all', action='store_true')
    run_parser = sub.add_parser('run')
    run_parser.add_argument('key')
    run_parser.add_argument('argv', nargs=argparse.REMAINDER, metavar='-- COMMAND')
    template_parser = sub.add_parser('template')
    template_parser.add_argument('source')
    template_parser.add_argument('-o', '--output')
    args = parser.parse_args(argv)

    if args.command == 'template':
        templates = chat_templates(args.source)
        if not templates:
            raise PinError(f'{args.source}: no embedded chat template')
        main_template = templates.get('tokenizer.chat_template')
        for name, text in templates.items():
            print(f'{name}: {len(text)} bytes, sha256 {hashlib.sha256(text.encode()).hexdigest()}', file=sys.stderr)
        if args.output:
            if main_template is None:
                raise PinError(f'{args.source}: only named templates: {", ".join(templates)}')
            Path(args.output).write_text(main_template)
        else:
            sys.stdout.write(main_template if main_template is not None else '')
        return 0

    catalog = load_catalog()

    def entry_for(key):
        if key not in catalog:
            raise PinError(f'Unknown model {key!r}: see just llama-models')
        return catalog[key]

    if args.command == 'run':
        command = args.argv[1:] if args.argv[:1] == ['--'] else args.argv
        if not command:
            raise PinError('run: no command given after --')
        problems = resolve(cache_root(), args.key, entry_for(args.key))
        if problems:
            raise PinError(f'{args.key}: refusing to start: ' + '; '.join(problems)
                           + f'. Fetch it with: just llama-fetch {args.key}')
        os.execv(command[0], command)
        return 0  # not reached: execv replaces this process

    root = cache_root()
    if args.command == 'fetch':
        for key in args.keys:
            fetch(root, key, entry_for(key))
        return 0
    # `verify all` is what local-llm-verify@all.service runs.
    whole = args.all or not args.keys or args.keys == ['all']
    problems = 0
    for key in (list(catalog) if whole else args.keys):
        entry = entry_for(key)
        files = check_entry(key, entry)[1]
        blobs = repo_dir(root, entry['repo']) / 'blobs'
        if whole and not any((blobs / pin['sha256']).exists() for pin in files.values()):
            # A whole-catalogue run skips models that were never fetched.
            print(f'{key}: not fetched')
            continue
        problems += verify(root, key, entry)
    return 1 if problems else 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (PinError, OSError, urllib.error.URLError) as error:
        sys.exit(f'local-llm-fetch: {error}')
