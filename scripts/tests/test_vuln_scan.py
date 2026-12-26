import email.message
import importlib.util
import json
import tempfile
import unittest
import unittest.mock
import urllib.error
from pathlib import Path

spec = importlib.util.spec_from_file_location('vuln_scan', Path(__file__).parents[1] / 'vuln-scan.py')
assert spec and spec.loader, 'vuln-scan.py not found next to tests/'
scan = importlib.util.module_from_spec(spec)
spec.loader.exec_module(scan)

VULNIX = [
    {'name': 'openssl-3.5.8', 'pname': 'openssl', 'version': '3.5.8', 'derivation': '/nix/store/x-openssl.drv',
     'affected_by': ['CVE-2026-1', 'CVE-2026-2'], 'whitelisted': ['CVE-2026-54875'],
     'cvssv3_basescore': {'CVE-2026-1': 9.8, 'CVE-2026-2': 5.3}, 'description': {}},
    {'name': 'libfoo-1.0', 'pname': 'libfoo', 'version': '1.0', 'derivation': '/nix/store/y-libfoo.drv',
     'affected_by': ['CVE-2025-9'], 'whitelisted': [], 'cvssv3_basescore': {}, 'description': {}},
]

GRYPE = {'matches': [
    {'vulnerability': {'id': 'CVE-2026-7', 'severity': 'High', 'cvss': [{'metrics': {'baseScore': 7.5}}],
                       'fix': {'state': 'fixed', 'versions': ['2.45']}},
     'artifact': {'name': 'glibc', 'version': '2.44-79'}},
    {'vulnerability': {'id': 'CVE-2026-8', 'severity': 'Medium', 'cvss': [], 'fix': {'state': 'not-fixed'}},
     'artifact': {'name': 'linux', 'version': '6.18.68'}},
    # The same match twice (grype lists one per matcher): kept once.
    {'vulnerability': {'id': 'CVE-2026-8', 'severity': 'Medium', 'cvss': [], 'fix': {'state': 'not-fixed'}},
     'artifact': {'name': 'linux', 'version': '6.18.68'}},
]}

META = {'tool': 'vulnix 1.12.5', 'whitelist': '/nix/store/w-whitelist.toml',
        'system': '/nix/store/s-nixos-system', 'generated': '2026-12-26 11:00:00 GMT'}


class ParseTests(unittest.TestCase):
    def test_vulnix_findings_use_pname_and_cvss_rating(self):
        findings = scan.parse_vulnix(VULNIX)
        self.assertEqual([(f['package'], f['id'], f['severity']) for f in findings], [
            ('libfoo', 'CVE-2025-9', 'Unknown'),
            ('openssl', 'CVE-2026-1', 'Critical'),
            ('openssl', 'CVE-2026-2', 'Medium'),
        ])
        # Whitelisted CVEs never become findings.
        self.assertNotIn('CVE-2026-54875', [f['id'] for f in findings])

    def test_grype_findings_deduplicated_with_fix_versions(self):
        findings = scan.parse_grype(GRYPE)
        self.assertEqual(len(findings), 2)
        glibc = next(f for f in findings if f['package'] == 'glibc')
        self.assertEqual((glibc['severity'], glibc['score'], glibc['fix']), ('High', 7.5, '2.45'))
        self.assertEqual(glibc['name'], 'glibc-2.44-79')

    def test_severity_bands(self):
        self.assertEqual([scan.severity_from_cvss(s) for s in (None, 0, 3.9, 4.0, 7.0, 9.0)],
                         ['Unknown', 'Unknown', 'Low', 'Medium', 'High', 'Critical'])


class DiffTests(unittest.TestCase):
    def test_version_bump_keeping_a_cve_is_not_new(self):
        before = [{'package': 'openssl', 'name': 'openssl-3.5.8', 'id': 'CVE-1'}]
        after = [{'package': 'openssl', 'name': 'openssl-3.5.9', 'id': 'CVE-1'},
                 {'package': 'curl', 'name': 'curl-8', 'id': 'CVE-2'}]
        new, resolved = scan.diff(before, after)
        self.assertEqual([f['id'] for f in new], ['CVE-2'])
        self.assertEqual(resolved, [])

    def test_resolved(self):
        new, resolved = scan.diff([{'package': 'a', 'name': 'a-1', 'id': 'CVE-1'}], [])
        self.assertEqual((new, [f['id'] for f in resolved]), ([], ['CVE-1']))

    def test_grype_alerts_only_for_chosen_severities(self):
        new = scan.parse_grype(GRYPE)
        self.assertEqual([f['id'] for f in scan.alert_worthy('grype', new, ['Critical', 'High'])], ['CVE-2026-7'])
        self.assertEqual(len(scan.alert_worthy('vulnix', new, ['Critical'])), 2)


class ReportTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name) / 'vulnix'

    def tearDown(self):
        self.tmp.cleanup()

    def test_baseline_then_diff_then_prune(self):
        first = scan.parse_vulnix(VULNIX[:1])
        new, resolved, previous = scan.write_report(self.dir, '2026-12-01_000000', 'vulnix', META, first, keep=2)
        self.assertEqual((new, resolved, previous), ([], [], None))
        text = (self.dir / 'latest.txt').read_text()
        self.assertIn('Baseline', text)
        self.assertIn('CVE-2026-1  (Critical 9.8)', text)

        second = scan.parse_vulnix(VULNIX)
        new, resolved, previous = scan.write_report(self.dir, '2026-12-08_000000', 'vulnix', META, second, keep=2)
        self.assertEqual(previous, '2026-12-01_000000')
        self.assertEqual([f['id'] for f in new], ['CVE-2025-9'])
        self.assertIn('+ libfoo-1.0  CVE-2025-9', (self.dir / '2026-12-08_000000.txt').read_text())

        scan.write_report(self.dir, '2026-12-15_000000', 'vulnix', META, second, keep=2)
        self.assertEqual([p.name for p in scan.reports(self.dir, '.txt')],
                         ['2026-12-08_000000.txt', '2026-12-15_000000.txt'])
        self.assertEqual(len(scan.reports(self.dir)), 2)
        self.assertEqual((self.dir / 'latest.txt').resolve().name, '2026-12-15_000000.txt')
        saved = json.loads((self.dir / '2026-12-15_000000.json').read_text())
        self.assertEqual(saved['scanner'], 'vulnix')
        self.assertEqual(len(saved['findings']), 3)

    def test_corrupt_previous_report_is_skipped(self):
        self.dir.mkdir(parents=True)
        (self.dir / '2026-12-01_000000.json').write_text('{not json')
        _, _, previous = scan.write_report(self.dir, '2026-12-08_000000', 'vulnix', META, [], keep=5)
        self.assertIsNone(previous)

    def test_report_command_prints_latest_and_handles_none(self):
        state = Path(self.tmp.name)
        args = scan.parse_args(['--state', str(state), 'report'])
        with unittest.mock.patch('sys.stderr'):
            self.assertEqual(scan.cmd_report(args), 1)
        scan.write_report(self.dir, '2026-12-01_000000', 'vulnix', META, [], keep=5)
        with unittest.mock.patch('sys.stdout') as out:
            self.assertEqual(scan.cmd_report(args), 0)
        self.assertIn('vuln-scan vulnix report', ''.join(c.args[0] for c in out.write.call_args_list))


class RunTests(unittest.TestCase):
    def test_offline_skips_quietly(self):
        with tempfile.TemporaryDirectory() as tmp:
            args = scan.parse_args(['--state', tmp, 'run', 'vulnix', '--attempts', '1', '--wait', '0'])
            with unittest.mock.patch.object(scan, 'online', return_value=False), \
                    unittest.mock.patch.object(scan, 'scan_vulnix') as scanner, \
                    unittest.mock.patch('builtins.print') as printed:
                self.assertEqual(scan.cmd_run(args), 0)
            scanner.assert_not_called()
            self.assertIn('offline', printed.call_args.args[0])
            self.assertEqual(list(Path(tmp).iterdir()), [])

    def test_online_probe(self):
        def refuse(*_a, **_k):
            raise urllib.error.URLError('down')

        def forbidden(*_a, **_k):
            raise urllib.error.HTTPError('u', 403, 'Forbidden', email.message.Message(), None)

        self.assertFalse(scan.online('https://x', 2, 0, opener=refuse))
        self.assertTrue(scan.online('https://x', 1, 0, opener=forbidden))

    def test_new_findings_notify_and_failure_exits_1(self):
        with tempfile.TemporaryDirectory() as tmp:
            argv = ['--state', tmp, 'run', 'vulnix', '--skip-online-check', '--notify']
            args = scan.parse_args(argv)
            meta = {'tool': 'vulnix', 'whitelist': ''}
            with unittest.mock.patch.object(scan, 'notify') as notify, \
                    unittest.mock.patch('builtins.print'):
                with unittest.mock.patch.object(scan, 'scan_vulnix',
                                                return_value=(scan.parse_vulnix(VULNIX[:1]), dict(meta))):
                    self.assertEqual(scan.cmd_run(args), 0)
                notify.assert_not_called()  # baseline
                with unittest.mock.patch.object(scan, 'scan_vulnix',
                                                return_value=(scan.parse_vulnix(VULNIX), dict(meta))), \
                        unittest.mock.patch.object(scan.dt, 'datetime', wraps=scan.dt.datetime) as clock:
                    clock.now.return_value = scan.dt.datetime(2030, 1, 1)
                    self.assertEqual(scan.cmd_run(args), 0)
                notify.assert_called_once()
                self.assertIn('1 new vulnerability', notify.call_args.args[0])
                with unittest.mock.patch.object(scan, 'scan_vulnix', side_effect=RuntimeError('boom')):
                    self.assertEqual(scan.cmd_run(args), 1)

    def test_vulnix_exit_codes(self):
        class Proc:
            def __init__(self, rc, out, err=''):
                self.returncode, self.stdout, self.stderr = rc, out, err

        with tempfile.TemporaryDirectory() as tmp:
            args = scan.parse_args(['run', 'vulnix', '--cache', tmp, '--whitelist', '/w.toml'])
            with unittest.mock.patch.object(scan.subprocess, 'run',
                                            return_value=Proc(2, json.dumps(VULNIX))) as run, \
                    unittest.mock.patch.object(scan, 'tool_version', return_value='vulnix 1.12.5'):
                findings, _meta = scan.scan_vulnix(args, '/nix/store/s')
            self.assertEqual(len(findings), 3)
            self.assertIn('--whitelist', run.call_args.args[0])
            # Exit 2 with no JSON is vulnix's caught RuntimeError, not findings.
            with unittest.mock.patch.object(scan.subprocess, 'run', return_value=Proc(2, '', 'error')), \
                    self.assertRaises(RuntimeError):
                scan.scan_vulnix(args, '/nix/store/s')
            with unittest.mock.patch.object(scan.subprocess, 'run', return_value=Proc(1, '', 'Traceback')), \
                    self.assertRaises(RuntimeError):
                scan.scan_vulnix(args, '/nix/store/s')


if __name__ == '__main__':
    unittest.main()
