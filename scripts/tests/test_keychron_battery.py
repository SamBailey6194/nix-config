import importlib.util
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location('keychron_battery', Path(__file__).parents[1] / 'keychron-battery.py')
assert spec and spec.loader, 'keychron-battery.py not found next to tests/'
battery = importlib.util.module_from_spec(spec)
spec.loader.exec_module(battery)

# Captured from an M6 8K (firmware 0102) on its cable at 98%
STATUS = bytes.fromhex('b4060022220290012003400680 0c881315 05040a e2'.replace(' ', '')) + bytes(43)
CABLE = ('D049', '/dev/hidraw5')


class Parse(unittest.TestCase):
    def test_status(self):
        self.assertEqual(battery.parse_status(STATUS), (98, True))

    def test_other_reports_are_ignored(self):
        self.assertIsNone(battery.parse_status(b'\xb4\xe2' + STATUS[2:]))
        self.assertIsNone(battery.parse_status(STATUS[:20]))
        self.assertIsNone(battery.parse_status(STATUS[:20] + b'\x7f'))

    def test_connected_in_a_later_slot(self):
        slots = bytes.fromhex('343460d000' '343449d001')
        self.assertTrue(battery.parse_connected(b'\xb6\x03\x02' + slots))
        self.assertFalse(battery.parse_connected(b'\xb6\x03\x01' + slots[:5]))
        self.assertIsNone(battery.parse_connected(STATUS))


class Current(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.cache = Path(folder.name) / 'cache.json'

    def test_absent_mouse_hides_the_module(self):
        self.assertEqual(battery.render(battery.current(self.cache, None, 0), 0)['text'], '')

    def test_no_answer_keeps_the_last_value(self):
        battery.current(self.cache, CABLE, 1000, lambda *_: (40, False))
        reading = battery.current(self.cache, CABLE, 1600, lambda *_: None)
        shown = battery.render(reading, 1600)
        self.assertEqual(shown['class'], 'stale')
        self.assertIn('40%', shown['text'])
        self.assertIn('10 min ago', shown['tooltip'])

    def test_no_answer_and_no_history_shows_nothing(self):
        self.assertIsNone(battery.current(self.cache, CABLE, 0, lambda *_: None))

    def test_second_monitor_reuses_the_reading(self):
        battery.current(self.cache, CABLE, 1000, lambda *_: (40, False))
        self.assertEqual(battery.current(self.cache, CABLE, 1001, self.fail)['percent'], 40)

    def test_levels(self):
        for percent, power, state in ((80, False, 'normal'), (30, False, 'warning'),
                                      (15, False, 'critical'), (15, True, 'charging')):
            reading = {'percent': percent, 'power': power, 'time': 0, 'stale': False}
            self.assertEqual(battery.render(reading, 0)['class'], state)


if __name__ == '__main__':
    unittest.main()
