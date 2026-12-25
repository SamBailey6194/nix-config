import importlib.util
from pathlib import Path
import subprocess
import unittest
import unittest.mock

spec = importlib.util.spec_from_file_location('disk_health', Path(__file__).parents[1] / 'disk-health.py')
assert spec and spec.loader, 'disk-health.py not found next to tests/'
health = importlib.util.module_from_spec(spec)
spec.loader.exec_module(health)


def attribute(ident, name, value=100, raw=0, when_failed=''):
    return {'id': ident, 'name': name, 'value': value, 'worst': value, 'thresh': 10,
            'when_failed': when_failed, 'raw': {'value': raw, 'string': str(raw)}}


def sata(attributes=(), passed=True, exit_status=0, temp=31, self_test=None):
    data = {'smartctl': {'exit_status': exit_status}, 'device': {'name': '/dev/sda', 'protocol': 'ATA'},
            'model_name': 'Samsung SSD 870 EVO 2TB', 'smart_status': {'passed': passed},
            'temperature': {'current': temp}, 'power_on_time': {'hours': 12000},
            'ata_smart_attributes': {'table': list(attributes)}}
    if self_test is not None:
        data['ata_smart_self_test_log'] = {'standard': {'table': [self_test]}}
    return data


def nvme(**log):
    defaults = {'critical_warning': 0, 'temperature': 40, 'available_spare': 100,
                'available_spare_threshold': 10, 'percentage_used': 3, 'media_errors': 0}
    return {'smartctl': {'exit_status': 0}, 'device': {'name': '/dev/nvme0', 'protocol': 'NVMe'},
            'model_name': 'CT1000P3SSD8', 'smart_status': {'passed': True},
            'temperature': {'current': 40}, 'power_on_time': {'hours': 900},
            'nvme_smart_health_information_log': dict(defaults, **log)}


class DiskHealthTests(unittest.TestCase):
    def test_healthy_ssd_with_samsung_wear_attribute(self):
        drive = health.assess('/dev/sda', sata([attribute(177, 'Wear_Leveling_Count', value=97),
                                                attribute(5, 'Reallocated_Sector_Ct')]))
        self.assertEqual(drive['verdict'], 'OK')
        self.assertEqual(drive['wear'], 3)
        self.assertEqual(drive['notes'], [])

    def test_pending_sectors_fail_reallocated_and_crc_watch(self):
        drive = health.assess('/dev/sdb', sata([attribute(5, 'Reallocated_Sector_Ct', raw=8)]))
        self.assertEqual(drive['verdict'], 'WATCH')
        drive = health.assess('/dev/sdb', sata([attribute(199, 'UDMA_CRC_Error_Count', raw=3)]))
        self.assertIn('check the cable', drive['notes'][0])
        drive = health.assess('/dev/sdb', sata([attribute(5, 'Reallocated_Sector_Ct', raw=8),
                                                attribute(197, 'Current_Pending_Sector', raw=2)]))
        self.assertEqual(drive['verdict'], 'FAIL')
        self.assertIn('2 pending sectors', drive['notes'])

    def test_overall_failure_and_attribute_failing_now(self):
        self.assertEqual(health.assess('/dev/sda', sata(passed=False))['verdict'], 'FAIL')
        drive = health.assess('/dev/sda', sata([attribute(1, 'Raw_Read_Error_Rate', when_failed='now')]))
        self.assertEqual(drive['verdict'], 'FAIL')

    def test_failed_self_test(self):
        test = {'type': {'string': 'Extended offline'}, 'status': {'passed': False, 'string': 'Completed: read failure'}}
        drive = health.assess('/dev/sda', sata(self_test=test))
        self.assertEqual(drive['verdict'], 'FAIL')
        self.assertIn('read failure', drive['notes'][0])

    def test_nvme_wear_spare_and_critical_warning(self):
        self.assertEqual(health.assess('/dev/nvme0', nvme())['verdict'], 'OK')
        worn = health.assess('/dev/nvme0', nvme(percentage_used=85))
        self.assertEqual((worn['verdict'], worn['wear']), ('WATCH', 85))
        self.assertEqual(health.assess('/dev/nvme0', nvme(available_spare=5))['verdict'], 'FAIL')
        self.assertEqual(health.assess('/dev/nvme0', nvme(critical_warning=4))['verdict'], 'FAIL')
        nvme_test = dict(nvme(), nvme_self_test_log={'table': [
            {'self_test_code': {'string': 'Short'}, 'self_test_result': {'value': 7, 'string': 'Completed with segment failure'}}]})
        self.assertEqual(health.assess('/dev/nvme0', nvme_test)['verdict'], 'FAIL')

    def test_aborted_nvme_self_test_is_not_a_failure(self):
        data = dict(nvme(), nvme_self_test_log={'table': [
            {'self_test_code': {'string': 'Extended'}, 'self_test_result': {'value': 2, 'string': 'Aborted: Controller Reset'}}]})
        drive = health.assess('/dev/nvme0', data)
        self.assertEqual(drive['verdict'], 'OK')
        self.assertIn('last extended self-test aborted: controller reset', drive['notes'])

    def test_nvme_heat_warning_is_watch_not_fail(self):
        data = nvme(critical_warning=0x02)
        data['smart_status'] = {'passed': False}  # smartctl reports FAILED for any warning bit
        data['smartctl']['exit_status'] = 8
        drive = health.assess('/dev/nvme0', data)
        self.assertEqual(drive['verdict'], 'WATCH')
        self.assertEqual(health.assess('/dev/nvme0', dict(nvme(critical_warning=0x06),
                                                         smart_status={'passed': False}))['verdict'], 'FAIL')

    def test_drive_without_smart_data_is_unreadable_not_ok(self):
        data = {'smartctl': {'exit_status': 4, 'messages': [{'string': 'SMART support is: Unavailable'}]},
                'device': {'name': '/dev/sdf', 'protocol': 'ATA'}, 'model_name': 'USB bridge'}
        self.assertEqual(health.assess('/dev/sdf', data)['verdict'], 'unreadable')

    def test_setup_errors_have_their_own_exit_status(self):
        with unittest.mock.patch.object(health.shutil, 'which', return_value=None):
            self.assertEqual(health.main([], run=lambda a: {}), 4)
        with unittest.mock.patch.object(health.shutil, 'which', side_effect=lambda n: n == 'smartctl'):
            self.assertEqual(health.main([], run=lambda a: {'devices': []}), 4)

    def test_sleeping_drive_is_not_assessed(self):
        data = {'smartctl': {'exit_status': 2, 'messages': [{'string': 'Device is in STANDBY mode, exit(2)'}]}}
        drive = health.assess('/dev/sdd', data)
        self.assertEqual(drive['verdict'], 'asleep')
        self.assertEqual(health.exit_code([drive], []), 0)

    def test_unreadable_drive(self):
        data = {'smartctl': {'exit_status': 2, 'messages': [{'string': 'Permission denied'}]}}
        drive = health.assess('/dev/sda', data)
        self.assertEqual(drive['verdict'], 'unreadable')
        self.assertEqual(health.exit_code([drive], []), 3)

    def test_hot_drive_watch(self):
        self.assertEqual(health.assess('/dev/sda', sata(temp=63))['verdict'], 'WATCH')

    def test_btrfs_counters_and_report(self):
        def run(arguments, **_):
            if arguments[0] == 'findmnt':
                out = 'aaaa /\naaaa /home\nbbbb /mnt/data\n'
            else:
                out = ('[/dev/nvme0n1p2].write_io_errs    0\n[/dev/nvme0n1p2].corruption_errs  3\n'
                       '[/dev/nvme0n1p2].flush_io_errs    0\n')
            return subprocess.CompletedProcess(arguments, 0, out, '')
        self.assertEqual(health.btrfs_filesystems(run), [('aaaa', '/'), ('bbbb', '/mnt/data')])
        errors = health.btrfs_errors('/', run)
        self.assertEqual(errors, {'/dev/nvme0n1p2': {'corruption_errs': 3}})
        drives = [health.assess('/dev/nvme0', nvme())]
        text = health.report(drives, [('/', errors)])
        self.assertIn('btrfs /: FAIL', text)
        self.assertEqual(health.exit_code(drives, [('/', errors)]), 2)

    def test_btrfs_without_root_is_unreadable_not_ok(self):
        def run(arguments, **_):
            return subprocess.CompletedProcess(arguments, 1, '', 'ERROR: getting device info for / failed: Operation not permitted')
        self.assertIsNone(health.btrfs_errors('/', run))
        text = health.report([], [('/', None)])
        self.assertIn('btrfs /: unreadable', text)
        self.assertEqual(health.exit_code([], [('/', None)]), 3)

    def test_main_scans_and_never_wakes_drives(self):
        calls = []

        def run(arguments):
            calls.append(arguments)
            if arguments == ['--scan-open']:
                return {'devices': [{'name': '/dev/sda'}, {'name': '/dev/nvme0'}]}
            return sata() if arguments[-1] == '/dev/sda' else nvme()
        with unittest.mock.patch.object(health.shutil, 'which', side_effect=lambda name: name == 'smartctl'):
            code = health.main([], run=run)
        self.assertEqual(code, 0)
        self.assertEqual(calls[1:], [['-a', '-n', 'standby', '/dev/sda'], ['-a', '-n', 'standby', '/dev/nvme0']])


if __name__ == '__main__':
    unittest.main()
