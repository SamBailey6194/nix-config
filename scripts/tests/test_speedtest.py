import contextlib
import importlib.util
import io
import json
from pathlib import Path
import subprocess
import unittest

spec = importlib.util.spec_from_file_location('speedtest', Path(__file__).parents[1] / 'speedtest.py')
assert spec and spec.loader, 'speedtest.py not found next to tests/'
speedtest = importlib.util.module_from_spec(spec)
spec.loader.exec_module(speedtest)

# Trimmed from real runs of speedtest-go 1.8.3, cfspeedtest 2.3.2 and librespeed-cli 1.0.15.
GO = {'servers': [{'name': 'Slough', 'sponsor': 'Hey! Broadband', 'latency': 4573775,
                   'dl_speed': 60858118.27784542, 'ul_speed': 8095467.776303658}]}


def cf_speed(kind, size, median, successes=10):
    return {'test_type': kind, 'payload_size': size, 'median': median, 'successes': successes}


CF = {'metadata': {'colo': 'LHR'}, 'status': 'complete', 'stop_reason': None,
      'speed_measurements': [cf_speed('Download', 100000, 22.3), cf_speed('Download', 25000000, 473.8),
                             cf_speed('Upload', 100000, 42.1), cf_speed('Upload', 10000000, 68.4)],
      'latency_measurement': {'avg_latency_ms': 179.7, 'latency_measurements': [34.0, 28.0, 477.0]}}
LIBRE = [{'server': {'name': 'London, England (Clouvider)'}, 'ping': 3.84, 'jitter': 0.17,
          'upload': 68.82, 'download': 497.51}]
OUTPUT = {'speedtest-go': GO, 'cfspeedtest': CF, 'librespeed-cli': LIBRE}


class FakeRun:
    """Stands in for subprocess.run; a keyword is one tool's output, or an exception to raise."""

    def __init__(self, status=0, stderr='', **replace):
        self.calls, self.status, self.stderr = [], status, stderr
        self.output = dict(OUTPUT, **{k.replace('_', '-'): v for k, v in replace.items()})

    def __call__(self, command, **_):
        self.calls.append(command)
        output = self.output[command[0]]
        if isinstance(output, BaseException):
            raise output
        text = output if isinstance(output, str) else json.dumps(output)
        return subprocess.CompletedProcess(command, self.status, text, self.stderr)


def main(*argv, run=None):
    run = run or FakeRun()
    out = io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(io.StringIO()):
        status = speedtest.main(list(argv), run)
    return status, out.getvalue(), [call[0] for call in run.calls]


class SpeedtestTests(unittest.TestCase):
    def test_units_are_normalised(self):
        go = speedtest.measure('go', run=FakeRun())
        self.assertAlmostEqual(go['download_mbps'], 486.86, places=1)
        self.assertAlmostEqual(go['upload_mbps'], 64.76, places=1)
        self.assertAlmostEqual(go['ping_ms'], 4.57, places=1)
        libre = speedtest.measure('libre', run=FakeRun())
        self.assertEqual((libre['download_mbps'], libre['upload_mbps'], libre['ping_ms']), (497.51, 68.82, 3.84))

    def test_cloudflare_uses_largest_working_payload_and_median_latency(self):
        cf = speedtest.measure('cf', run=FakeRun())
        self.assertEqual((cf['download_mbps'], cf['upload_mbps'], cf['ping_ms']), (473.8, 68.4, 34.0))
        failed = dict(CF, speed_measurements=CF['speed_measurements'] + [cf_speed('Download', 100000000, None, 0)])
        self.assertEqual(speedtest.measure('cf', run=FakeRun(cfspeedtest=failed))['download_mbps'], 473.8)

    def test_tool_flags_combine(self):
        every = ['speedtest-go', 'cfspeedtest', 'librespeed-cli']
        self.assertEqual(main()[2], every)
        self.assertEqual(main('--all')[2], every)
        self.assertEqual(main('--all', '--go')[2], every)
        self.assertEqual(main('--libre', '--go')[2], ['speedtest-go', 'librespeed-cli'])
        self.assertEqual(main('--cf', '--cloudflare')[2], ['cfspeedtest'])

    def test_comparison_only_with_two_results(self):
        status, out, _ = main('--go')
        self.assertEqual(status, 0)
        self.assertNotIn('median', out)
        self.assertNotIn('best', out)
        status, out, _ = main()
        self.assertEqual(status, 0)
        self.assertIn('497.5 (best)', out)
        self.assertIn('473.8 (-5%)', out)
        self.assertRegex(out, r'median\s+486\.9\s+68\.4')
        self.assertNotIn('differ', out)

    def test_wide_spread_is_pointed_out(self):
        slow = [dict(LIBRE[0], download=100)]
        self.assertIn('Download results differ by 79%', main('--go', '--libre', run=FakeRun(librespeed_cli=slow))[1])

    def test_one_failure_keeps_the_others(self):
        for broken, reason in ((FileNotFoundError(), 'not installed'),
                               (subprocess.TimeoutExpired('x', 1), 'no result after'),
                               ('Fatal: no servers', 'Fatal: no servers'), ({'servers': []}, 'failed'),
                               ('', 'no usable output'), ('null', 'failed')):
            with self.subTest(broken=broken):
                status, out, calls = main(run=FakeRun(speedtest_go=broken))
                self.assertEqual((status, len(calls)), (1, 3))
                self.assertIn('speedtest-go failed', out)
                self.assertIn(reason, out)
                self.assertIn('497.5 (best)', out)

    def test_partial_cloudflare_run_is_kept_with_a_warning(self):
        partial = dict(CF, status='partial', stop_reason='deadline')
        status, out, _ = main('--cf', run=FakeRun(status=1, cfspeedtest=partial))
        self.assertEqual(status, 1)
        self.assertIn('473.8', out)
        self.assertIn('run was partial (deadline)', out)

    def test_zero_speeds_are_a_failure_not_a_result(self):
        dead = {'servers': [dict(GO['servers'][0], dl_speed=0, ul_speed=-1)]}
        self.assertEqual(speedtest.measure('go', run=FakeRun(speedtest_go=dead))['error'], 'no speed measured')

    def test_offline_cloudflare_run_says_why(self):
        offline = dict(CF, status='failed', latency_measurement=None, metadata=None,
                       speed_measurements=[cf_speed('Download', 100000, None, 0)])
        run = FakeRun(status=1, stderr='download: error sending request\nRun status: Failed', cfspeedtest=offline)
        self.assertIn('cfspeedtest failed: no speed measured: download: error sending request', main('--cf', run=run)[1])

    def test_only_the_fastest_is_best(self):
        close = [dict(LIBRE[0], download=486.0)]
        out = main('--go', '--libre', '--download-only', run=FakeRun(librespeed_cli=close))[1]
        self.assertIn('486.9 (best)', out)
        self.assertIn('486.0 (-<1%)', out)

    def test_one_direction(self):
        run = FakeRun()
        status, out, _ = main('--download-only', '--json', run=run)
        self.assertEqual(status, 0)
        self.assertEqual([call[-1] for call in run.calls], ['--no-upload', '--download-only', '--no-upload'])
        data = json.loads(out)
        self.assertEqual([r['upload_mbps'] for r in data['results']], [None] * 3)
        self.assertEqual(list(data['comparison']), ['download_mbps'])

    def test_interrupt_reports_what_finished(self):
        status, out, _ = main(run=FakeRun(cfspeedtest=KeyboardInterrupt()))
        self.assertEqual(status, 130)
        self.assertIn('486.9', out)


if __name__ == '__main__':
    unittest.main()
