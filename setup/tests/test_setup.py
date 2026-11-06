import argparse
import hashlib
import importlib.util
import io
import json
import pathlib
import socket
import struct
import sys
import tarfile
import tempfile
import unittest
import zlib
from unittest.mock import patch

HERE = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(HERE))
from automation import Client, read_heartbeat, REPLY, UINT, END, ACK, ARRAY, CHAR
spec = importlib.util.spec_from_file_location('installer', HERE / 'setup.py')
installer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(installer)


class FragmentedSocket:
    def __init__(self, data):
        self.data = data
    def recv(self, size):
        part, self.data = self.data[:min(3, size)], self.data[min(3, size):]
        return part
    def sendall(self, data):
        self.sent = data


class ProtocolTests(unittest.TestCase):
    def client(self, values):
        client = Client.__new__(Client)
        client.socket = FragmentedSocket(struct.pack('>' + 'i' * len(values), *values))
        return client

    def test_fragmented_reply(self):
        self.assertEqual(self.client([REPLY, UINT, 1, END, ACK]).call(110), [1])

    def test_truncated_reply(self):
        with self.assertRaises(ConnectionError):
            self.client([REPLY, UINT]).call(110)

    def test_rejects_unbounded_framebuffer(self):
        with self.assertRaisesRegex(ValueError, 'limit'):
            self.client([REPLY, ARRAY, CHAR, 40 * 1024 * 1024]).call(107)

    def test_rejects_missing_ack(self):
        with self.assertRaisesRegex(ValueError, 'acknowledgement'):
            self.client([REPLY, END, 123]).call(110)

    def test_stale_and_partial_proof_never_pass(self):
        with tempfile.TemporaryDirectory() as temp:
            path = pathlib.Path(temp) / 'ready'
            for text in ['old-nonce 5', 'current', 'current nope', 'current 0', 'current -1']:
                path.write_text(text)
                self.assertIsNone(read_heartbeat(path, 'current'))
            path.write_text('current 2\n')
            self.assertEqual(read_heartbeat(path, 'current'), 2)

    def test_screenshot_byte_order_and_row_padding(self):
        for pixel_format, red in [(0, bytes([0, 255, 0, 0])), (1, bytes([0, 0, 255, 0]))]:
            client = Client.__new__(Client)
            client.call = lambda method: [1, 1, 32, 8, red + b'pad!', pixel_format]
            with tempfile.TemporaryDirectory() as temp:
                path = pathlib.Path(temp) / 'capture.png'
                client.screenshot(path)
                png = path.read_bytes()
                offset = 8
                while offset < len(png):
                    size = struct.unpack('>I', png[offset:offset+4])[0]
                    if png[offset+4:offset+8] == b'IDAT':
                        self.assertEqual(zlib.decompress(png[offset+8:offset+8+size]), b'\x00\xff\x00\x00')
                        break
                    offset += size + 12
                else:
                    self.fail('PNG has no image data')

    def test_rom_profile_rejects_older_addressing_models(self):
        with tempfile.TemporaryDirectory() as temp:
            path = pathlib.Path(temp) / 'test.rom'
            data = bytearray(512 * 1024)
            data[8:10] = b'\x06\x7c'
            path.write_bytes(data)
            installer.validate_rom(path)
            data[8:10] = b'\x01\x78'
            path.write_bytes(data)
            with self.assertRaisesRegex(installer.SetupError, '32-bit-clean'):
                installer.validate_rom(path)


class InstallerTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.base = pathlib.Path(self.temp.name)
        self.bundle = self.base / 'bundle'
        self.bundle.mkdir()
        self.root = self.base / 'installation'
        self.profile = {'id': 'test', 'sdkArchiveSHA256': ''}
        self.patch = patch.object(installer, 'BUNDLE', self.bundle)
        self.patch.start()
        self.addCleanup(self.patch.stop)

    def setup(self, entries=None, sdk=None):
        archive = self.bundle / 'classic-sdk.tar.gz'
        with tarfile.open(archive, 'w:gz') as tar:
            for name, content in (entries or {'sdk/cmake/ClassicApplications.cmake': b'test'}).items():
                member = tarfile.TarInfo(name)
                member.size = len(content)
                tar.addfile(member, io.BytesIO(content))
        self.profile['sdkArchiveSHA256'] = installer.digest(archive)
        (self.bundle / 'profile.json').write_text(json.dumps(self.profile))
        return installer.Setup(argparse.Namespace(root=self.root, sdk=sdk))

    def test_sdk_update_preserves_existing_environment_and_machine(self):
        setup = self.setup()
        installer.atomic_json(self.root / 'installation.json', {'owner': 'codebeige-agent-setup'})
        manifest = {'schemaVersion': 1, 'sdkMode': 'managed', 'sdkRoot': '/old/sdk',
                    'compilerExecutable': '/existing/compiler', 'emulator': {'systemDisk': '/private/disk'}}
        installer.atomic_json(self.root / 'environment.json', manifest)
        setup.update_sdk()
        updated = json.loads((self.root / 'environment.json').read_text())
        self.assertNotEqual(updated.pop('sdkRoot'), manifest.pop('sdkRoot'))
        self.assertEqual(updated, manifest)
        self.assertTrue((setup.logs / 'environment-before-sdk.json').is_file())

    def test_sdk_update_refuses_developer_checkout(self):
        setup = self.setup()
        installer.atomic_json(self.root / 'installation.json', {'owner': 'codebeige-agent-setup'})
        manifest = {'schemaVersion': 1, 'sdkMode': 'localCheckout', 'sdkRoot': '/my/source'}
        installer.atomic_json(self.root / 'environment.json', manifest)
        with self.assertRaisesRegex(installer.SetupError, 'developer checkouts'):
            setup.update_sdk()
        self.assertEqual(json.loads((self.root / 'environment.json').read_text()), manifest)
        self.assertFalse((self.root / 'sdks').exists())

    def test_archive_traversal_rejected(self):
        setup = self.setup({'../escaped': b'bad'})
        with self.assertRaises(installer.SetupError):
            setup.sdk()
        self.assertFalse((self.root / 'sdks/escaped').exists())

    def test_archive_tampering_rejected(self):
        setup = self.setup()
        (self.bundle / 'classic-sdk.tar.gz').write_bytes(b'changed')
        with self.assertRaisesRegex(installer.SetupError, 'checksum'):
            setup.sdk()

    def test_edited_managed_sdk_preserved(self):
        setup = self.setup()
        sdk = setup.sdk()
        source = sdk / 'cmake/ClassicApplications.cmake'
        source.write_text('my edits')
        with self.assertRaisesRegex(installer.SetupError, 'edited'):
            setup.sdk()
        self.assertEqual(source.read_text(), 'my edits')

    def test_added_managed_source_detected(self):
        setup = self.setup()
        sdk = setup.sdk()
        (sdk / 'new.cpp').write_text('new source')
        with self.assertRaisesRegex(installer.SetupError, 'edited'):
            setup.sdk()

    def test_local_sdk_not_copied_or_modified(self):
        sdk = self.base / 'developer-sdk'
        (sdk / 'cmake').mkdir(parents=True)
        (sdk / 'cmake/ClassicApplications.cmake').write_text('developer edits')
        setup = self.setup(sdk=sdk)
        self.assertEqual(setup.sdk(), sdk.resolve())
        self.assertFalse((self.root / 'sdks').exists())
        self.assertEqual((sdk / 'cmake/ClassicApplications.cmake').read_text(), 'developer edits')

    def test_failure_and_interrupt_never_report_success(self):
        setup = self.setup()
        for error in [installer.SetupError('failed build'), KeyboardInterrupt()]:
            def fail():
                raise error
            with self.assertRaises(type(error)):
                setup.step('sample-launch', fail)
            report = json.loads(setup.report_path.read_text())
            self.assertEqual(report['status'], 'incomplete')
            self.assertEqual(report['steps']['sample-launch']['status'], 'failed')

    def test_fresh_mac_creates_complete_private_preferences(self):
        machine = self.root / 'machine'
        shared = self.root / 'shared'
        global_prefs = self.base / '.basilisk_ii_prefs'
        self.assertFalse(global_prefs.exists())
        with patch.object(pathlib.Path, 'home', return_value=self.base):
            prefs = installer.create_machine_preferences(machine, shared)
        content = prefs.read_text()
        for line in ['rom ' + str(machine / 'rom'), 'disk ' + str(machine / 'system.dsk'),
                     'extfs ' + str(shared), 'ramsize 67108864', 'cpu 4', 'screen win/800/600', 'ether slirp']:
            self.assertIn(line + '\n', content)
        self.assertFalse(global_prefs.exists())
        self.assertTrue(shared.is_dir())
        global_prefs.write_text('user-owned configuration')
        installer.create_machine_preferences(machine, shared)
        self.assertEqual(global_prefs.read_text(), 'user-owned configuration')

    def test_command_failure_has_timestamped_logs_and_exit_code(self):
        setup = self.setup()
        with self.assertRaises(installer.SetupError):
            setup.step('probe', lambda: setup.run([sys.executable, '-c', 'print("diagnostic-output"); raise SystemExit(7)'], 'probe'))
        report = json.loads(setup.report_path.read_text())
        self.assertEqual(report['steps']['probe']['status'], 'failed')
        self.assertIn('runID', report)
        self.assertIn('updatedAt', report)
        events = [json.loads(line) for line in (setup.logs / 'events.jsonl').read_text().splitlines()]
        self.assertTrue(all('time' in event and event['runID'] == report['runID'] for event in events))
        self.assertEqual(next(e['exitCode'] for e in events if e['event'] == 'command-finished'), 7)
        self.assertIn('diagnostic-output', (setup.logs / 'probe.log').read_text())

    def test_unowned_sample_is_never_overwritten(self):
        setup = self.setup()
        (self.root / 'sample').mkdir()
        source = self.root / 'sample/main.cpp'
        source.write_text('my application')
        with self.assertRaisesRegex(installer.SetupError, 'existing application data'):
            setup.execute()
        self.assertEqual(source.read_text(), 'my application')


if __name__ == '__main__':
    unittest.main()
