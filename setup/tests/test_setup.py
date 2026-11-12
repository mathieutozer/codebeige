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
import hfs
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


class SystemDiskTests(unittest.TestCase):
    """The ROM and the System: a disk that starts up, or an installer and a blank Macintosh HD."""

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.base = pathlib.Path(self.temp.name)
        self.bundle = self.base / 'bundle'
        self.bundle.mkdir()
        (self.bundle / 'profile.json').write_text(json.dumps({'id': 'test'}))
        patcher = patch.object(installer, 'BUNDLE', self.bundle)
        patcher.start()
        self.addCleanup(patcher.stop)
        self.root = self.base / 'installation'
        self.rom = self.base / 'PERFORMA.ROM'
        rom = bytearray(1024 * 1024)
        rom[8:10] = b'\x06\x7c'
        self.rom.write_bytes(bytes(rom))

    def volume(self, name, blessed=False, size=800 * 1024):
        path = self.base / name
        hfs.make_blank(path, size, name[:27])
        if blessed:
            with path.open('r+b') as stream:
                stream.seek(1024 + 0x5C)
                stream.write(struct.pack('>I', 20))
        return path

    def setup(self, **inputs):
        args = argparse.Namespace(root=self.root, sdk=None, rom=None, disk=None, installer=None,
                                  disk_size=250, headless=False, install_timeout=60)
        for key, value in inputs.items():
            setattr(args, key, value)
        return installer.Setup(args)

    def test_an_installer_gets_a_blank_macintosh_hd_to_install_onto(self):
        cd = self.volume('Mac OS 8.1', blessed=True)
        machine = self.setup(rom=self.rom, installer=cd, disk_size=250).disks()
        self.assertEqual((machine / 'installer.img').read_bytes(), cd.read_bytes())
        disk = hfs.inspect(machine / 'system.dsk')
        self.assertEqual((disk['format'], disk['name'], disk['blessed']), ('hfs', 'Macintosh HD', False))
        self.assertEqual((machine / 'system.dsk').stat().st_size, 250 * 1024 * 1024)
        receipt = json.loads((machine / 'inputs.json').read_text())
        self.assertEqual((receipt['installerSource'], receipt['installerName'], receipt['systemInstalled']),
                         (str(cd.resolve()), 'Mac OS 8.1', False))

    def test_a_disk_that_starts_up_is_used_as_it_is(self):
        disk = self.volume('My HD', blessed=True)
        machine = self.setup(rom=self.rom, disk=disk).disks()
        self.assertEqual((machine / 'system.dsk').read_bytes(), disk.read_bytes())
        self.assertFalse((machine / 'installer.img').exists())
        self.assertNotIn('systemInstalled', json.loads((machine / 'inputs.json').read_text()))

    def test_disks_that_cannot_start_up_are_refused_before_anything_is_copied(self):
        with self.assertRaisesRegex(installer.SetupError, 'no System Folder'):
            self.setup(rom=self.rom, disk=self.volume('Blank')).disks()
        plus = self.base / 'plus.dsk'
        plus.write_bytes(bytes(1024) + b'H+' + bytes(3070))
        with self.assertRaisesRegex(installer.SetupError, 'Mac OS Extended'):
            self.setup(rom=self.rom, disk=plus).disks()
        with self.assertRaisesRegex(installer.SetupError, 'not both'):
            self.setup(rom=self.rom, disk=self.volume('A', blessed=True), installer=self.volume('B', blessed=True)).disks()
        self.assertFalse((self.root / 'machine/system.dsk').exists())

    def test_without_a_rom_or_disk_setup_goes_on_without_the_emulator(self):
        self.assertIsNone(self.setup().disks())
        with self.assertRaisesRegex(installer.SetupError, '--installer'):
            self.setup(rom=self.rom).disks()

    def test_macintosh_hd_comes_first_and_the_installer_is_read_only(self):
        machine, shared = self.base / 'machine', self.base / 'shared'
        prefs = installer.create_machine_preferences(machine, shared, installer=machine / 'installer.img').read_text()
        disks = [line for line in prefs.splitlines() if line.startswith('disk ')]
        self.assertEqual(disks, ['disk ' + str(machine / 'system.dsk'), 'disk *' + str(machine / 'installer.img')])
        prefs = installer.create_machine_preferences(machine, shared).read_text()
        self.assertEqual([line for line in prefs.splitlines() if line.startswith('disk ')], ['disk ' + str(machine / 'system.dsk')])

    def install(self, installs):
        machine = self.setup(rom=self.rom, installer=self.volume('Mac OS 8.1', blessed=True)).disks()
        setup = self.setup()
        launched = []

        class Emulator:
            pid = 4242

            def __init__(self, argv, **kwargs):
                launched.append(argv)

            def wait(self, timeout=None):
                if installs:  # the person ran the Installer, then shut down
                    with (machine / 'system.dsk').open('r+b') as stream:
                        stream.seek(1024 + 0x5C)
                        stream.write(struct.pack('>I', 31))
                return 0

            def poll(self):
                return 0

        with patch.object(installer.subprocess, 'Popen', Emulator):
            setup.install_system(self.base / 'macemu', machine)
        return machine, launched

    def test_the_install_finishes_once_macintosh_hd_starts_up(self):
        machine, launched = self.install(installs=True)
        self.assertIn('--automation', launched[0])
        self.assertFalse((machine / 'installer.img').exists())
        self.assertTrue(json.loads((machine / 'inputs.json').read_text())['systemInstalled'])
        self.assertFalse((machine / 'process.json').exists())

    def test_closing_the_emulator_before_installing_keeps_the_installer_for_another_go(self):
        with self.assertRaisesRegex(installer.SetupError, 'no System Folder yet'):
            self.install(installs=False)
        self.assertTrue((self.root / 'machine/installer.img').exists())

    def test_the_agent_can_see_the_setup_emulators_screen(self):
        import automation
        machine = self.root / 'machine'
        machine.mkdir(parents=True)
        installer.atomic_json(machine / 'process.json', {'pid': 1, 'socket': 'codebeige-test.sock'})
        seen = []

        class Emulator:
            def __init__(self, name):
                seen.append(name)

            def screenshot(self, path):
                path.write_bytes(b'png')

            def close(self):
                seen.append('closed')

        with patch.object(automation, 'Client', Emulator):
            self.assertEqual(automation.main(['screenshot', str(self.root), str(self.base / 'screen.png')]), 0)
        self.assertEqual(seen, ['codebeige-test.sock', 'closed'])
        self.assertEqual((self.base / 'screen.png').read_bytes(), b'png')
        (machine / 'process.json').unlink()
        self.assertEqual(automation.main(['screenshot', str(self.root), str(self.base / 'screen.png')]), 1)

    def system_only(self, replace=False, installs=True, in_use=False):
        setup = self.setup(rom=self.rom, installer=self.volume('Mac OS 8.1', blessed=True), disk_size=250,
                           system_only=True, replace_machine=replace)
        machine = self.root / 'machine'
        launched = []
        real_popen = installer.subprocess.Popen

        class Emulator:
            pid = 4242

            def __init__(self, argv, **kwargs):
                launched.append(argv)

            def wait(self, timeout=None):
                if installs:
                    with (machine / 'system.dsk').open('r+b') as stream:
                        stream.seek(1024 + 0x5C)
                        stream.write(struct.pack('>I', 31))
                return 0

            def poll(self):
                return 0

        def popen(argv, **kwargs):  # only the emulator is pretend; copies are real
            return Emulator(argv, **kwargs) if 'BasiliskII' in str(argv[0]) else real_popen(argv, **kwargs)

        with patch.object(installer.Setup, 'dependencies', lambda self: None), \
                patch.object(installer.Setup, 'tool', lambda self, kind: self.root / 'sources/macemu-test'), \
                patch.object(installer.Setup, 'machine_in_use', lambda self: in_use), \
                patch.object(installer.subprocess, 'Popen', popen):
            setup.system_only()
        return setup, launched

    def test_system_only_installs_without_touching_the_main_setup(self):
        self.root.mkdir(parents=True)
        (self.root / 'report.json').write_text('{"status": "passed"}')
        (self.root / 'environment.json').write_text('{"emulator": null}')
        setup, launched = self.system_only()
        self.assertEqual(len(launched), 1)
        self.assertTrue(hfs.is_startup_disk(self.root / 'machine/system.dsk'))
        self.assertTrue(json.loads((self.root / 'machine/inputs.json').read_text())['systemInstalled'])
        self.assertEqual((self.root / 'report.json').read_text(), '{"status": "passed"}')
        self.assertEqual((self.root / 'environment.json').read_text(), '{"emulator": null}')
        self.assertEqual(setup.report_path.name, 'system-install.json')
        self.assertEqual(json.loads(setup.report_path.read_text())['status'], 'passed')

    def test_replacing_keeps_the_previous_machine_aside(self):
        previous = self.root / 'machine'
        previous.mkdir(parents=True)
        installer.atomic_json(self.root / 'installation.json', {'schemaVersion': 1, 'owner': 'codebeige-agent-setup'})
        (previous / 'inputs.json').write_text('{"romSource": "/old.rom", "diskSource": "/old.dsk"}')
        (previous / 'system.dsk').write_bytes(b'my old Mac')
        with self.assertRaisesRegex(installer.SetupError, 'Different emulator inputs'):
            self.system_only()
        self.system_only(replace=True)
        kept = [p for p in self.root.iterdir() if p.name.startswith('machine-')]
        self.assertEqual(len(kept), 1)
        self.assertEqual((kept[0] / 'system.dsk').read_bytes(), b'my old Mac')
        self.assertTrue(hfs.is_startup_disk(self.root / 'machine/system.dsk'))

    def test_a_rom_from_the_machine_being_replaced_is_followed_to_where_it_went(self):
        previous = self.root / 'machine'
        previous.mkdir(parents=True)
        installer.atomic_json(self.root / 'installation.json', {'schemaVersion': 1, 'owner': 'codebeige-agent-setup'})
        (previous / 'inputs.json').write_text('{"romSource": "/old.rom", "diskSource": "/old.dsk"}')
        (previous / 'rom').write_bytes(self.rom.read_bytes())
        self.rom = previous / 'rom'  # what someone picks when the ROM's only copy is the workspace's
        self.system_only(replace=True)
        self.assertEqual((self.root / 'machine/rom').read_bytes()[8:10], b'\x06\x7c')
        kept = next(p for p in self.root.iterdir() if p.name.startswith('machine-'))
        self.assertTrue((kept / 'rom').is_file())
        receipt = json.loads((self.root / 'machine/inputs.json').read_text())
        self.assertEqual(receipt['romSource'], str((kept / 'rom').resolve()))

    def test_system_only_refuses_while_that_emulator_is_running(self):
        with self.assertRaisesRegex(installer.SetupError, 'running'):
            self.system_only(replace=True, in_use=True)

    def test_full_setup_refuses_while_the_apps_emulator_runs_the_machine(self):
        # The app starts the machine without a process.json, and sample-launch would boot a second
        # emulator on the same Macintosh HD.
        setup = self.setup()
        installer.atomic_json(self.root / 'installation.json', {'schemaVersion': 1, 'owner': 'codebeige-agent-setup'})

        def went_on(self):
            raise AssertionError('setup carried on while the machine was in use')

        with patch.object(installer.Setup, 'machine_in_use', lambda self: True), \
                patch.object(installer.Setup, 'dependencies', went_on):
            with self.assertRaisesRegex(installer.SetupError, 'running'):
                setup.execute()

    def test_installing_needs_a_window(self):
        machine = self.setup(rom=self.rom, installer=self.volume('Mac OS 8.1', blessed=True)).disks()
        with self.assertRaisesRegex(installer.SetupError, 'window'):
            self.setup(headless=True).install_system(self.base / 'macemu', machine)


class FakeLink:
    """Beige Link's side of PROTOCOL.md, on a loopback port: answers HELO with `info` and STRT with
    `startup` (None says nothing, like the forwarded port with nothing listening in the guest)."""

    def __init__(self, test, info=b'agent=Beige Link\nversion=19\n', startup=(b'OKAY', b'')):
        self.info, self.startup, self.requests = info, startup, []
        self.server = socket.socket()
        self.server.bind(('127.0.0.1', 0))
        self.server.listen(1)
        self.port = self.server.getsockname()[1]
        test.addCleanup(self.server.close)
        import threading
        self.thread = threading.Thread(target=self.serve, daemon=True)
        self.thread.start()

    def serve(self):
        connection, _ = self.server.accept()
        with connection:
            stream = connection.makefile('rb')
            while True:
                header = stream.read(8)
                if len(header) < 8:
                    return
                kind, length = header[:4], struct.unpack('>I', header[4:])[0]
                self.requests.append((kind, stream.read(length)))
                reply = {b'HELO': (b'INFO', self.info) if self.info is not None else None,
                         b'STRT': self.startup}.get(kind)
                if reply is None:
                    stream.read(1)  # Say nothing until the client gives up.
                    return
                connection.sendall(reply[0] + struct.pack('>I', len(reply[1])) + reply[1])


class BeigeLinkTests(unittest.TestCase):
    """Setup puts Beige Link in the emulator, so Run sends apps through it rather than typing at the Finder."""

    def test_it_says_hello_then_asks_beige_link_to_open_at_every_startup(self):
        link = FakeLink(self)
        self.assertEqual(installer.link_start_at_boot(link.port, timeout=2), 19)
        link.thread.join(2)
        self.assertEqual(link.requests, [(b'HELO', b'\x00\x01'), (b'STRT', b'\x01')])

    def test_an_older_beige_link_is_left_as_it_is(self):
        link = FakeLink(self, info=b'agent=Chicago Link\nversion=9\n')
        with self.assertRaisesRegex(installer.SetupError, 'older'):
            installer.link_start_at_boot(link.port, timeout=2)
        self.assertEqual([kind for kind, _ in link.requests], [b'HELO'])

    def test_a_refusal_says_why(self):
        link = FakeLink(self, startup=(b'FAIL', b'No Startup Items folder'))
        with self.assertRaisesRegex(installer.SetupError, 'No Startup Items folder'):
            installer.link_start_at_boot(link.port, timeout=2)

    def test_silence_on_the_forwarded_port_is_no_beige_link(self):
        link = FakeLink(self, info=None)
        with self.assertRaises(installer.LinkSilent):
            installer.link_start_at_boot(link.port, timeout=0.3)

    def test_a_port_another_program_listens_on_isnt_free(self):
        listener = socket.socket()
        self.addCleanup(listener.close)
        listener.bind(('', 0))
        listener.listen(1)
        port = listener.getsockname()[1]
        self.assertFalse(installer.port_free(port))
        listener.close()
        self.assertTrue(installer.port_free(port))

    def setup(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        bundle = pathlib.Path(temp.name) / 'bundle'
        bundle.mkdir()
        (bundle / 'profile.json').write_text(json.dumps({'id': 'test'}))
        patcher = patch.object(installer, 'BUNDLE', bundle)
        patcher.start()
        self.addCleanup(patcher.stop)
        return installer.Setup(argparse.Namespace(root=pathlib.Path(temp.name) / 'installation', sdk=None))

    def test_a_failed_optional_step_is_reported_and_setup_carries_on(self):
        setup = self.setup()
        def fails():
            raise installer.SetupError('Beige Link did not build')
        self.assertIsNone(setup.optional('beige-link', fails))
        self.assertEqual(setup.report['steps']['beige-link']['status'], 'failed')
        self.assertIn('did not build', setup.report['steps']['beige-link']['error'])

    def test_beige_link_is_opened_from_the_shared_folder_once_then_set_to_open_at_startup(self):
        setup = self.setup()
        answers = iter([installer.LinkSilent(), 19])
        def start_at_boot(port, timeout=4):
            answer = next(answers)
            if isinstance(answer, Exception):
                raise answer
            return answer
        commands = []
        with patch.object(installer, 'link_start_at_boot', start_at_boot), \
                patch.object(installer.Setup, 'run', lambda self, command, name, **kw: commands.append(command)):
            setup.open_link(pathlib.Path('/macemu'), 'beige.sock', built=True, port_was_free=True)
        self.assertEqual([str(part) for part in commands[0][1:]],
                         ['/macemu/BasiliskII/src/Unix/launch_app.py', 'Beige Link', '--socket', 'beige.sock'])

    def test_beige_link_already_open_at_startup_is_left_running(self):
        setup = self.setup()
        commands = []
        with patch.object(installer, 'link_start_at_boot', lambda port, timeout=4: 19), \
                patch.object(installer.Setup, 'run', lambda self, command, name, **kw: commands.append(command)):
            setup.open_link(pathlib.Path('/macemu'), 'beige.sock', built=True, port_was_free=True)
        self.assertEqual(commands, [])

    def test_another_program_on_port_6801_means_beige_link_cant_be_reached(self):
        with self.assertRaisesRegex(installer.SetupError, '6801'):
            self.setup().open_link(pathlib.Path('/macemu'), 'beige.sock', built=True, port_was_free=False)


if __name__ == '__main__':
    unittest.main()
