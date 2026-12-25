import importlib.util
import math
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import urllib.parse

spec = importlib.util.spec_from_file_location('llm_stats', Path(__file__).parents[1] / 'local-llm-stats.py')
assert spec and spec.loader, 'local-llm-stats.py not found next to tests/'
stats = importlib.util.module_from_spec(spec)
spec.loader.exec_module(stats)

# 2026-12-21T10:00:00Z
T0 = 1797847200


def row(row_id, ts, model='qwen', input_tokens=100, cached=40, output=50, reasoning=10,
        pps=200.0, tps=20.0, duration=1000, status=200):
    """One activity row in llama-swap 280's JSON shape (store.ActivityLogEntry)."""
    return {
        'id': row_id,
        'timestamp': stats.iso(ts),
        'model': model,
        'resp_status_code': status,
        'duration_ms': duration,
        'tokens': {
            'input_tokens': input_tokens, 'cache_tokens': cached, 'output_tokens': output,
            'reasoning_tokens': reasoning, 'prompt_per_second': pps, 'tokens_per_second': tps,
            'draft_tokens': -1, 'draft_acc_tokens': -1, 'draft_rounds': -1,
        },
    }


class FakeSwap:
    """Serves /api/metrics/activity with llama-swap's paging and filters."""

    def __init__(self, rows, running=()):
        self.rows = rows
        self.running = list(running)
        self.requests = []

    def __call__(self, url, timeout=5):
        del timeout  # accepted for http_json's signature; nothing waits here
        self.requests.append(url)
        parsed = urllib.parse.urlparse(url)
        if parsed.path == '/running':
            return {'running': self.running}
        query = dict(urllib.parse.parse_qsl(parsed.query))
        rows = list(self.rows)
        if 'start' in query:
            # Server-side comparison is on whole seconds (ts_created >= start.Unix()).
            start = stats.parse_timestamp(query['start'])
            rows = [r for r in rows if math.floor(stats.parse_timestamp(r['timestamp'])) >= start]
        rows.sort(key=lambda r: r['id'], reverse=query.get('order', 'desc') == 'desc')
        limit, page = int(query.get('limit', 25)), int(query.get('page', 1))
        total = len(rows)
        return {'data': rows[(page - 1) * limit:page * limit], 'page': page, 'limit': limit,
                'total': total, 'total_pages': math.ceil(total / limit) if total else 0}


class ActivityTests(unittest.TestCase):
    def test_pagination_collects_every_page_in_id_order(self):
        rows = [row(i, T0 + i) for i in range(1, 1201)]
        fake = FakeSwap(rows)
        fetched = stats.fetch_activity('http://swap', T0, fake)
        self.assertEqual([r['id'] for r in fetched], list(range(1, 1201)))
        self.assertEqual(len(fake.requests), 3)  # 500 + 500 + 200
        for url in fake.requests:
            query = dict(urllib.parse.parse_qsl(urllib.parse.urlparse(url).query))
            self.assertLess(int(query['limit']), 1000)  # llama-swap's maximum is 999
            self.assertEqual((query['sort'], query['order']), ('id', 'asc'))

    def test_empty_window_is_one_request_and_an_empty_report(self):
        fake = FakeSwap([])
        self.assertEqual(stats.fetch_activity('http://swap', T0, fake), [])
        self.assertEqual(len(fake.requests), 1)
        summary = stats.summarise([])
        self.assertEqual(summary['models'], {})
        self.assertEqual(summary['total']['requests'], 0)
        self.assertIsNone(summary['total']['gen_tps_median'])
        text = stats.render_session({'id': 'x', 'name': 'x', 'start': T0, 'end': None}, summary)
        self.assertIn('No requests', text)

    def test_start_is_sent_as_whole_second_rfc3339(self):
        fake = FakeSwap([])
        stats.fetch_activity('http://swap', T0 + 0.75, fake)
        query = dict(urllib.parse.parse_qsl(urllib.parse.urlparse(fake.requests[0]).query))
        self.assertEqual(query['start'], '2026-12-21T10:00:00Z')


class AggregationTests(unittest.TestCase):
    def test_per_model_totals_and_total_row(self):
        rows = [row(1, T0, 'a', 100, 40, 50, 10), row(2, T0, 'a', 300, 0, 70, 0),
                row(3, T0, 'b', 10, 5, 5, 0, status=500)]
        summary = stats.summarise(rows)
        a = summary['models']['a']
        self.assertEqual((a['requests'], a['input'], a['cached'], a['output'], a['reasoning']), (2, 400, 40, 120, 10))
        self.assertEqual(a['total'], 520)  # input already includes cached, output includes reasoning
        self.assertEqual(summary['models']['b']['errors'], 1)
        total = summary['total']
        self.assertEqual((total['requests'], total['input'], total['output'], total['total']), (3, 410, 125, 535))
        self.assertEqual(total['duration_ms'], 3000)

    def test_unreported_speeds_are_ignored_and_none_gives_na(self):
        rows = [row(1, T0, pps=-1, tps=30.0), row(2, T0, pps=-1, tps=-1), row(3, T0, pps=-1, tps=10.0)]
        group = stats.summarise(rows)['total']
        self.assertIsNone(group['prompt_tps_mean'])
        self.assertEqual(stats.fmt_rate(group['prompt_tps_median']), 'n/a')
        self.assertEqual(group['gen_tps_mean'], 20.0)
        self.assertEqual(group['gen_tps_median'], 20.0)

    def test_median_odd_and_even(self):
        odd = stats.summarise([row(i, T0, tps=v) for i, v in enumerate([5.0, 100.0, 7.0], 1)])['total']
        even = stats.summarise([row(i, T0, tps=v) for i, v in enumerate([5.0, 100.0, 7.0, 9.0], 1)])['total']
        self.assertEqual(odd['gen_tps_median'], 7.0)
        self.assertEqual(even['gen_tps_median'], 8.0)
        self.assertAlmostEqual(even['gen_tps_mean'], 30.25)

    def test_failed_requests_do_not_drag_speeds_to_zero(self):
        # llama-swap leaves Go zero values in rows it parsed no usage from: a
        # 500 and a client disconnect (499) next to one good request.
        zeros = {'input_tokens': 0, 'cached': 0, 'output': 0, 'reasoning': -1, 'pps': 0.0, 'tps': 0.0}
        rows = [row(1, T0, pps=400.0, tps=40.0), row(2, T0, status=500, **zeros), row(3, T0, status=499, **zeros)]
        group = stats.summarise(rows)['total']
        self.assertEqual((group['gen_tps_median'], group['gen_tps_mean']), (40.0, 40.0))
        self.assertEqual((group['prompt_tps_median'], group['prompt_tps_mean']), (400.0, 400.0))
        self.assertEqual(group['errors'], 2)
        self.assertEqual((group['requests'], group['input'], group['output'], group['cached']), (3, 100, 50, 40))

    def test_ok_status_without_usage_is_an_error(self):
        rows = [row(1, T0, input_tokens=0, cached=0, output=0, reasoning=-1, pps=0.0, tps=0.0),
                {'id': 2, 'timestamp': stats.iso(T0), 'model': 'qwen'}]  # no status, no tokens
        group = stats.summarise(rows)['total']
        self.assertEqual(group['errors'], 2)
        self.assertIsNone(group['gen_tps_median'])

    def test_negative_counts_are_not_summed(self):
        group = stats.summarise([row(1, T0, reasoning=-1), row(2, T0, reasoning=4)])['total']
        self.assertEqual(group['reasoning'], 4)

    def test_report_has_total_row(self):
        summary = stats.summarise([row(1, T0, 'a'), row(2, T0, 'b')])
        text = stats.render_session({'id': 'x', 'name': 'x', 'start': T0, 'end': T0 + 60}, summary)
        self.assertIn('TOTAL', text)
        self.assertIn('a ', text)


class WindowTests(unittest.TestCase):
    def test_same_second_as_start_is_decided_by_id(self):
        marker = {'start': T0 + 0.5, 'start_id': 7}
        self.assertFalse(stats.in_window(row(7, T0), marker))   # existed at start
        self.assertTrue(stats.in_window(row(8, T0), marker))    # same second, after start
        self.assertFalse(stats.in_window(row(6, T0 - 1), marker))
        self.assertTrue(stats.in_window(row(9, T0 + 1), marker))

    def test_restart_renumbering_still_counts_later_rows(self):
        # An in-memory llama-swap store restarts ids at 1.
        marker = {'start': T0, 'start_id': 500}
        self.assertTrue(stats.in_window(row(1, T0 + 30), marker))

    def test_end_boundary(self):
        marker = {'start': T0, 'start_id': 0, 'end': T0 + 10.2, 'end_id': 20}
        self.assertTrue(stats.in_window(row(20, T0 + 10), marker))
        self.assertFalse(stats.in_window(row(21, T0 + 10), marker))  # after stop, same second
        self.assertFalse(stats.in_window(row(22, T0 + 11), marker))

    def test_session_start_report_stop_round_trip(self):
        fake = FakeSwap([row(1, T0 - 5), row(2, T0)])
        with tempfile.TemporaryDirectory() as directory:
            store = stats.Sessions(Path(directory))
            marker = stats.session_start(store, 'http://swap', 'tuning run', now=T0 + 0.2, opener=fake)
            self.assertEqual(marker['start_id'], 2)
            with self.assertRaises(SystemExit):
                stats.session_start(store, 'http://swap', 'again', now=T0 + 1, opener=fake)
            fake.rows += [row(3, T0, 'a'), row(4, T0 + 3, 'b', tps=-1)]
            rows, _, reachable = stats.session_collect(store, store.current(), fake)
            self.assertTrue(reachable)
            self.assertEqual([r['id'] for r in rows], [3, 4])
            marker, _, reachable = stats.session_stop(store, fake, now=T0 + 4)
            self.assertTrue(reachable)
            self.assertIsNone(store.current())
            saved = store.resolve('tuning run')
            self.assertEqual(saved['summary']['total']['requests'], 2)
            self.assertTrue((store.root / f'{marker["id"]}.txt').exists())
            self.assertIn('TOTAL', stats.session_compare(saved, saved))

    def test_rows_saved_before_a_restart_are_kept(self):
        fake = FakeSwap([row(10, T0 - 1)])
        with tempfile.TemporaryDirectory() as directory:
            store = stats.Sessions(Path(directory))
            stats.session_start(store, 'http://swap', 'restart', now=T0, opener=fake)
            fake.rows += [row(11, T0 + 1, 'a'), row(12, T0 + 2, 'a')]
            stats.session_collect(store, store.current(), fake)
            # llama-swap restarts: its in-memory log is empty and ids restart at 1.
            fake.rows = [row(1, T0 + 60, 'b'), row(2, T0 + 61, 'b')]
            rows, _, _ = stats.session_collect(store, store.current(), fake)
            self.assertEqual([(r['id'], r['model']) for r in rows], [(11, 'a'), (12, 'a'), (1, 'b'), (2, 'b')])
            _, summary, _ = stats.session_stop(store, fake, now=T0 + 62)
            self.assertEqual(summary['total']['requests'], 4)

    def test_report_and_stop_work_while_llama_swap_is_stopped(self):
        fake = FakeSwap([row(10, T0 - 1)])
        with tempfile.TemporaryDirectory() as directory:
            store = stats.Sessions(Path(directory))
            stats.session_start(store, 'http://swap', 'offline', now=T0, opener=fake)
            fake.rows += [row(11, T0 + 1, 'a')]
            stats.session_collect(store, store.current(), fake)

            def down(_url, timeout=5):
                del timeout
                raise stats.urllib.error.URLError(ConnectionRefusedError(111, 'Connection refused'))

            # just llama-stop: the service is gone, not merely idle.
            rows, summary, reachable = stats.session_collect(store, store.current(), down)
            self.assertFalse(reachable)
            self.assertEqual([r['id'] for r in rows], [11])
            self.assertIsNotNone(store.current())  # report leaves it open
            marker, summary, reachable = stats.session_stop(store, down, now=T0 + 30)
            self.assertFalse(reachable)
            self.assertIsNone(store.current())
            self.assertEqual((marker['end'], marker['end_id']), (T0 + 30, 0))
            self.assertEqual(summary['total']['requests'], 1)
            saved = store.resolve('offline')
            self.assertTrue(saved['closed_offline'])
            self.assertEqual([r['id'] for r in saved['rows']], [11])
            self.assertIn('not answering', (store.root / f'{marker["id"]}.txt').read_text())


class BenchTests(unittest.TestCase):
    def test_defaults_and_pass_through(self):
        flags = stats.bench_command(['-fa', 'on', '-t', '8'])
        self.assertEqual(flags[:6], ['-r', '3', '-n', '128', '-p', '512'])
        self.assertIn('-fitt', flags)
        self.assertEqual(flags[-2:], ['-o', 'json'])

    def test_placement_flag_disables_default_fit_and_user_values_win(self):
        flags = stats.bench_command(['-p', '64', '-n', '16', '-r', '1', '-ngl', '99', '-ncmoe', '20'])
        self.assertNotIn('-fitt', flags)
        self.assertEqual(flags.count('-p'), 1)
        self.assertIn('64', flags)

    def test_fit_ctx_alone_keeps_the_default_margin(self):
        # llama-bench fits with a 0 MiB margin when only -fitc is set.
        flags = stats.bench_command(['-fitc', '262144'])
        self.assertEqual(flags[flags.index('-fitt') + 1], '2048')
        served, _ = stats.served_flags('llama-server --fit-ctx 262144')
        self.assertIn('-fitt', stats.bench_command([], served))

    def test_owned_flags_are_refused(self):
        with self.assertRaises(SystemExit):
            stats.bench_command(['-o', 'md'])
        with self.assertRaises(SystemExit):
            stats.bench_command(['-m', '/tmp/x.gguf'])

    def test_served_command_translation(self):
        cmd = ("/nix/store/x/bin/llama-server --host 127.0.0.1 --port '${PORT}' --hf-repo r --hf-file f "
               "--alias m --ctx-size 262144 --fit-ctx 262144 --fit on --fit-target 2048 --parallel 1 "
               "--threads 8 --threads-batch 8 --batch-size 256 --ubatch-size 128 --flash-attn on --jinja "
               "--no-kv-offload --cache-type-k q8_0 --cache-type-v q8_0")
        flags, skipped = stats.served_flags(cmd)
        self.assertEqual(flags, ['-fitc', '262144', '-fitt', '2048', '-t', '8', '-b', '256', '-ub', '128',
                                 '-fa', 'on', '-nkvo', '1', '-ctk', 'q8_0', '-ctv', 'q8_0'])
        self.assertEqual(skipped, ['--threads-batch 8'])

    def test_served_command_behind_pin_check(self):
        cmd = ("/nix/store/f/bin/local-llm-fetch run m -- /nix/store/x/bin/llama-server --threads 8 "
               "--offline --no-mmproj --chat-template-file /nix/store/t-m.jinja")
        flags, skipped = stats.served_flags(cmd)
        self.assertEqual(flags, ['-t', '8'])
        self.assertEqual(skipped, [])

    def test_served_later_flag_wins(self):
        # A catalogue entry's extraArgs come after the module's flags.
        cmd = ("llama-server --ubatch-size 128 --no-kv-offload --cache-type-k q8_0 "
               "--kv-offload --ubatch-size 512 --lazy-mode on")
        flags, skipped = stats.served_flags(cmd)
        self.assertEqual(flags, ['-ub', '512', '-nkvo', '0', '-ctk', 'q8_0', '-lzm', 'on'])
        self.assertEqual(skipped, [])

    def test_refuses_while_a_model_is_loaded(self):
        control = {'url': 'http://swap', 'catalog': {'m': {'repo': 'r', 'file': 'f.gguf', 'aliases': []}},
                   'settings': {'models': {}}}
        fake = FakeSwap([], running=[{'model': 'm', 'state': 'ready'}])
        with patch.object(stats, 'load_control', return_value=control), \
                patch.object(stats, 'http_json', fake), \
                patch.object(stats.subprocess, 'run') as run:
            with self.assertRaises(SystemExit) as raised:
                stats.cmd_bench(['m'])
            self.assertIn('just llama-stop', str(raised.exception))
            run.assert_not_called()

    def test_loaded_models_ignores_stopped_and_unreachable(self):
        self.assertEqual(stats.loaded_models('http://swap', FakeSwap([], [{'model': 'm', 'state': 'stopped'}])), [])

        def down(_url, timeout=5):
            del timeout
            raise OSError('refused')
        self.assertIsNone(stats.loaded_models('http://swap', down))

    def test_sensor_summary(self):
        samples = [{'temperature.gpu': 60, 'clocks.sm': 1800, 'power.draw': 200.0, 'cpu.temp': 70},
                   {'temperature.gpu': 70, 'clocks.sm': 1600, 'power.draw': 250.0}, {}]
        summary = stats.sensor_summary(samples)
        self.assertEqual(summary['gpu_temp_peak'], 70)
        self.assertEqual(summary['gpu_sm_clock_mean'], 1700)
        self.assertEqual(summary['gpu_power_mean'], 225.0)
        self.assertEqual(summary['cpu_temp_peak'], 70)
        self.assertIsNone(summary['cpu_mhz_mean'])

    def test_render_bench(self):
        run = {'model': 'm', 'model_file': 'f.gguf', 'build': 'build 1 (abc)', 'flags': ['-p', '64'],
               'results': [{'n_prompt': 64, 'n_gen': 0, 'avg_ts': 1000.0, 'stddev_ts': 5.0},
                           {'n_prompt': 0, 'n_gen': 16, 'avg_ts': 50.0, 'stddev_ts': 1.0}],
               'sensors': stats.sensor_summary([])}
        text = stats.render_bench(run)
        self.assertIn('pp64', text)
        self.assertIn('tg16', text)
        self.assertIn('n/a', text)
        self.assertEqual(stats.pick(run['results'], 'tg'), '50.0')

    def test_render_bench_shows_nkvo_and_every_swept_flag(self):
        base = {'n_prompt': 0, 'n_gen': 16, 'n_gpu_layers': 99, 'n_cpu_moe': 24, 'flash_attn': 1,
                'type_k': 'q8_0', 'type_v': 'q8_0', 'n_batch': 2048, 'n_ubatch': 512, 'n_threads': 8,
                'poll': 50, 'lazy_mode': 'auto', 'test_time': 'x', 'stddev_ts': 0.0}
        results = [dict(base, no_kv_offload=False, lazy_mode='on', avg_ts=40.0, test_time='a'),
                   dict(base, no_kv_offload=True, lazy_mode='off', avg_ts=9.0, test_time='b')]
        run = {'model': 'm', 'flags': [], 'results': results, 'sensors': {}}
        header = stats.render_bench(run).splitlines()[3].split()
        self.assertEqual(header, ['test', 'ngl', 'ncmoe', 'fa', 'nkvo', 'ctk/ctv', 'b/ub', 't', 'lzm', 'tokens/s'])
        rows = stats.render_bench(run).splitlines()[5:7]
        self.assertEqual([row.split()[4] for row in rows], ['0', '1'])
        self.assertEqual([row.split()[8] for row in rows], ['on', 'off'])
        # Constant parameters (poll) and the test timestamp never get a column.
        self.assertNotIn('poll', header)

    def test_compare_shows_best_not_mean_and_deepest_depth(self):
        results = [{'n_prompt': 512, 'n_gen': 0, 'n_depth': 0, 'avg_ts': 100.0},
                   {'n_prompt': 512, 'n_gen': 0, 'n_depth': 0, 'avg_ts': 400.0},
                   {'n_prompt': 512, 'n_gen': 0, 'n_depth': 32768, 'avg_ts': 350.0},
                   {'n_prompt': 0, 'n_gen': 128, 'n_depth': 0, 'avg_ts': 9.0},
                   {'n_prompt': 0, 'n_gen': 128, 'n_depth': 0, 'avg_ts': 44.0},
                   {'n_prompt': 0, 'n_gen': 128, 'n_depth': 32768, 'avg_ts': 40.0}]
        run = {'timestamp': 't', 'model': 'm', 'results': results, 'sensors': {}, 'user_flags': ['-nkvo', '0,1']}
        row = stats.runs_table([run]).splitlines()[2].split()
        self.assertEqual(row[2:7], ['400.0', '44.0', 'd32768', '350.0', '40.0'])


if __name__ == '__main__':
    unittest.main()
