#!/usr/bin/env python3
"""Install the pinned Code Beige environment, build a sample, and prove it runs."""
import argparse
import datetime
import fcntl
import hashlib
import json
import os
import pathlib
import platform
import re
import secrets
import signal
import shutil
import socket
import struct
import subprocess
import sys
import tarfile
import tempfile
import time

from automation import Client, read_heartbeat
from brand import APP_NAME, WORKSPACE_NAME
import hfs

BUNDLE = pathlib.Path(__file__).resolve().parent


class SetupError(Exception):
    pass


def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            h.update(block)
    return h.hexdigest()


def atomic_json(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + '.tmp')
    tmp.write_text(json.dumps(value, indent=2, sort_keys=True) + '\n')
    tmp.replace(path)


def validate_rom(path):
    # ROM_VERSION_32 in the pinned fork's include/rom_patches.h. This profile
    # uses a 68040 and 64 MB, rather than the older 24-bit Macintosh models.
    with path.open('rb') as stream:
        stream.seek(8)
        version = stream.read(2)
    if path.stat().st_size not in (512 * 1024, 1024 * 1024) or version != b'\x06\x7c':
        raise SetupError('This profile requires a 32-bit-clean 512 KB or 1 MB Macintosh ROM')


def create_machine_preferences(machine, shared, installer=None):
    """Create a complete private configuration even on a Mac that has never run BasiliskII.

    With an installer, Macintosh HD stays the first disk: while it's blank the Mac starts up
    from the installer (read-only, after it), and once the System is on it a restart starts
    up from Macintosh HD."""
    machine.mkdir(parents=True, exist_ok=True)
    shared.mkdir(parents=True, exist_ok=True)
    prefs = machine / 'prefs'
    disks = ['disk ' + str(machine / 'system.dsk')] + (['disk *' + str(installer)] if installer else [])
    prefs.write_text('\n'.join([
        'rom ' + str(machine / 'rom'), *disks,
        'extfs ' + str(shared), 'screen win/800/600', 'displaycolordepth 32',
        'ramsize 67108864', 'modelid 5', 'cpu 4', 'fpu true',
        'nosound true', 'nocdrom true', 'frameskip 0', 'ether slirp',
        # Beige Link in the guest, reached from this Mac on port 6801.
        'redir tcp:6801::6800',
        'seriala /dev/null', 'serialb /dev/null', ''
    ]))
    return prefs


# Beige Link listens on the guest's port 6800; the machine's `redir` forwards this Mac's 6801 to it.
LINK_PORT = 6801
LINK_NAME = 'Beige Link'


class LinkSilent(SetupError):
    """Nothing answered. slirp takes the connection even with nothing listening in the guest."""


def link_reply(stream):
    while True:
        header = stream.read(8)
        if len(header) < 8:
            raise LinkSilent(LINK_NAME + ' closed the connection')
        kind, length = header[:4], struct.unpack('>I', header[4:])[0]
        payload = stream.read(length)
        # Log lines, screen frames and exits aren't replies (PROTOCOL.md).
        if kind not in (b'LOGL', b'FRAM', b'EXIT'):
            return kind, payload


def link_start_at_boot(port=LINK_PORT, timeout=4):
    """Says hello to Beige Link in the emulator and asks it to open at every startup (STRT, version 10).
    Returns its version."""
    try:
        with socket.create_connection(('127.0.0.1', port), timeout=timeout) as connection:
            stream = connection.makefile('rb')
            connection.sendall(b'HELO' + struct.pack('>IH', 2, 1))
            kind, payload = link_reply(stream)
            info = dict(line.split('=', 1) for line in payload.decode('mac_roman').splitlines() if '=' in line)
            version = int(info['version']) if info.get('version', '').isdigit() else 0
            if kind != b'INFO':
                raise SetupError(LINK_NAME + ' answered hello with ' + kind.decode('mac_roman'))
            if version < 10:
                raise SetupError('An older ' + info.get('agent', LINK_NAME) + ' (version ' + str(version) +
                                 ') answered in the emulator. Update it from Devices, or quit it and rerun setup')
            connection.sendall(b'STRT' + struct.pack('>IB', 1, 1))
            kind, payload = link_reply(stream)
            if kind != b'OKAY':
                raise SetupError(LINK_NAME + " couldn't set itself to open at startup: " + payload.decode('mac_roman', 'replace'))
            return version
    except OSError as error:
        raise LinkSilent(LINK_NAME + ' did not answer on port ' + str(port)) from error


def port_free(port):
    with socket.socket() as probe:
        try:
            probe.bind(('', port))
        except OSError:
            return False
    return True


class Setup:
    def __init__(self, args):
        self.args = args
        self.root = args.root.expanduser().resolve()
        self.profile = json.loads((BUNDLE / 'profile.json').read_text())
        self.env = dict(os.environ)
        self.run_id = datetime.datetime.now(datetime.timezone.utc).strftime('%Y%m%dT%H%M%SZ') + '-' + secrets.token_hex(4)
        self.report = {'schemaVersion': 1, 'profile': self.profile['id'], 'status': 'incomplete', 'steps': {},
                       'runID': self.run_id, 'startedAt': self.timestamp(),
                       'host': {'system': platform.platform(), 'architecture': platform.machine(),
                                'python': sys.version, 'bundle': str(BUNDLE)}}
        self.report_path = self.root / 'report.json'
        self.logs = self.root / 'logs' / self.run_id
        self.logs.mkdir(parents=True, exist_ok=True)
        self.report['logDirectory'] = str(self.logs)
        self.event('setup-start', root=str(self.root), profile=self.profile['id'])

    @staticmethod
    def timestamp():
        return datetime.datetime.now(datetime.timezone.utc).isoformat()

    def event(self, event, **fields):
        with (self.logs / 'events.jsonl').open('a') as output:
            output.write(json.dumps({'time': self.timestamp(), 'runID': self.run_id, 'event': event, **fields}) + '\n')

    def save_report(self):
        self.report['updatedAt'] = self.timestamp()
        atomic_json(self.report_path, self.report)

    def step(self, name, action):
        print(name + '…', flush=True)
        started = time.monotonic()
        self.event('step-start', step=name)
        self.report['steps'][name] = {'status': 'running', 'startedAt': self.timestamp()}
        self.save_report()
        try:
            value = action()
        except BaseException as error:
            self.event('step-failed', step=name, error=str(error), elapsedSeconds=round(time.monotonic() - started, 2))
            self.report['steps'][name] = {'status': 'failed', 'error': str(error), 'finishedAt': self.timestamp()}
            self.save_report()
            raise
        self.event('step-passed', step=name, elapsedSeconds=round(time.monotonic() - started, 2))
        self.report['steps'][name] = {'status': 'passed', 'finishedAt': self.timestamp()}
        self.save_report()
        return value

    def optional(self, name, action):
        """A step setup passes without: its failure is reported and said, and setup carries on."""
        try:
            return self.step(name, action)
        except Exception as error:
            print('  ' + str(error), flush=True)
            return None

    def run(self, command, name, cwd=None, timeout=14400):
        log = self.logs / (name + '.log')
        print('  Log: ' + str(log), flush=True)
        started = time.monotonic()
        self.event('command-start', name=name, argv=[str(x) for x in command], cwd=str(cwd) if cwd else os.getcwd(), log=str(log))
        with log.open('a') as output:
            output.write('\n' + self.timestamp() + ' COMMAND: ' + repr([str(x) for x in command]) + '\n')
            output.flush()
            process = subprocess.Popen([str(x) for x in command], cwd=cwd, env=self.env,
                                       stdout=output, stderr=subprocess.STDOUT, start_new_session=True)
            try:
                code = process.wait(timeout=timeout)
            except BaseException as error:
                self.stop(process)
                self.event('command-interrupted', name=name, error=str(error), elapsedSeconds=round(time.monotonic() - started, 2))
                raise
        self.event('command-finished', name=name, exitCode=code, elapsedSeconds=round(time.monotonic() - started, 2))
        if code:
            raise SetupError(f'{name} exited {code}; inspect {log} and rerun the same command after fixing it')

    @staticmethod
    def stop(process):
        if process.poll() is None:
            try:
                os.killpg(process.pid, signal.SIGTERM)
            except ProcessLookupError:
                return
            try:
                process.wait(timeout=10)
            except subprocess.TimeoutExpired:
                os.killpg(process.pid, signal.SIGKILL)
                process.wait()

    def dependencies(self):
        if platform.system() != 'Darwin' or platform.machine() not in ('arm64', 'x86_64'):
            raise SetupError('This profile supports macOS on Apple Silicon or Intel')
        if subprocess.run(['xcrun', '--find', 'clang'], capture_output=True).returncode:
            raise SetupError('Install Apple Command Line Tools with xcode-select --install, finish the system dialog, then rerun')
        brew = next((p for p in [shutil.which('brew'), '/opt/homebrew/bin/brew', '/usr/local/bin/brew']
                     if p and pathlib.Path(p).is_file()), None)
        if not brew:
            raise SetupError('Homebrew is missing. Install it using https://brew.sh, then rerun this command')
        prefix = subprocess.check_output([brew, '--prefix'], text=True).strip()
        self.env['PATH'] = ':'.join([prefix + '/opt/bison/bin', prefix + '/opt/texinfo/bin',
                                    prefix + '/bin', '/usr/bin', '/bin', self.env.get('PATH', '')])
        self.env['HOMEBREW_NO_AUTO_UPDATE'] = '1'
        missing = [p for p in self.profile['brewPackages']
                   if subprocess.run([brew, 'list', '--versions', p], capture_output=True).returncode]
        if missing:
            receipt = self.root / 'dependencies.json'
            before = set(subprocess.check_output([brew, 'list', '--formula', '-1'], text=True).splitlines())
            record = json.loads(receipt.read_text()) if receipt.exists() else {'brew': brew, 'installed': []}
            # Persist before installation so a killed installer can still be audited.
            record['before'] = sorted(before)
            record['requested'] = missing
            atomic_json(receipt, record)
            try:
                self.run([brew, 'install', *missing], 'dependencies')
            finally:
                after = set(subprocess.check_output([brew, 'list', '--formula', '-1'], text=True).splitlines())
                record['installed'] = sorted(set(record['installed']) | (after - before))
                atomic_json(receipt, record)
        for label, command in [('macos', ['/usr/bin/sw_vers']), ('xcode', ['/usr/bin/xcodebuild', '-version']),
                               ('homebrew', [brew, '--version']), ('swift', ['/usr/bin/swift', '--version'])]:
            result = subprocess.run(command, capture_output=True, text=True, timeout=30)
            (self.logs / ('version-' + label + '.log')).write_text(result.stdout + result.stderr)
        self.cmake = shutil.which('cmake', path=self.env['PATH'])
        if not self.cmake:
            raise SetupError('CMake was not found after dependency installation')

    def sdk(self):
        if self.args.sdk:
            sdk = self.args.sdk.expanduser().resolve()
            if not (sdk / 'cmake/ClassicApplications.cmake').is_file():
                raise SetupError('The local SDK does not expose the ClassicApplications CMake API')
            return sdk
        archive = BUNDLE / 'classic-sdk.tar.gz'
        sha = self.profile['sdkArchiveSHA256']
        if digest(archive) != sha:
            raise SetupError('SDK archive checksum does not match the bundled profile')
        sdk = self.root / 'sdks' / sha[:16]
        receipt = sdk.with_suffix('.json')
        if sdk.exists():
            if not receipt.is_file():
                raise SetupError('SDK directory has no installer receipt; it will not be overwritten')
            files = json.loads(receipt.read_text())
            actual = {str(p.relative_to(sdk)) for p in sdk.rglob('*') if p.is_file()}
            if actual != set(files) or any((sdk / name).is_symlink() or digest(sdk / name) != expected for name, expected in files.items()):
                raise SetupError('Managed SDK was edited. Use --sdk for a developer checkout; no files were overwritten')
            return sdk
        sdk.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=sdk.parent) as temp:
            with tarfile.open(archive) as tar:
                for member in tar.getmembers():
                    path = pathlib.PurePosixPath(member.name)
                    if path.is_absolute() or '..' in path.parts or not (member.isfile() or member.isdir()):
                        raise SetupError('Unexpected SDK archive member')
                tar.extractall(temp)
            pathlib.Path(temp, 'sdk').replace(sdk)
        atomic_json(receipt, {str(p.relative_to(sdk)): digest(p) for p in sdk.rglob('*') if p.is_file()})
        return sdk

    def tool(self, kind):
        pin = self.profile[kind]
        if kind == 'retro68':
            root = self.root / 'builds' / ('Retro68-' + pin) / 'toolchain'
            binary = root / 'bin/m68k-apple-macos-g++'
            if self.args.toolchain:
                root = self.args.toolchain.expanduser().resolve()
                binary = root / 'bin/m68k-apple-macos-g++'
                self.run([binary, '--version'], 'adopted-toolchain', timeout=30)
                self.report['adoptedToolchain'] = str(root)
                return root
        else:
            root = self.root / 'sources' / ('macemu-' + pin)
            binary = root / 'BasiliskII/src/Unix/BasiliskII'
        recipe_bytes = ((BUNDLE / 'build-tools.sh').read_bytes() + pin.encode()
                        + platform.machine().encode())
        if kind == 'macemu':
            recipe_bytes += (BUNDLE / 'macemu-isolation.patch').read_bytes()
        recipe = hashlib.sha256(recipe_bytes).hexdigest()
        receipt = self.root / (kind + '-build.json')
        previous = json.loads(receipt.read_text()) if receipt.exists() else {}
        if previous.get('recipe') != recipe or not binary.is_file() or previous.get('binarySHA256') != digest(binary):
            self.run(['bash', BUNDLE / 'build-tools.sh', self.root, kind, pin, str(self.args.jobs)], kind)
            if kind == 'macemu':
                self.patch_macemu(root)
                # macOS make 3.81 compares whole-second mtimes, so objects rebuilt in the
                # same second as the unpatched link would not trigger a relink.
                binary.unlink(missing_ok=True)
                self.run(['make','-j' + str(self.args.jobs)], 'macemu-isolation', cwd=root / 'BasiliskII/src/Unix')
            if not binary.is_file():
                raise SetupError(kind + ' build did not produce the expected executable')
            atomic_json(receipt, {'recipe': recipe, 'binarySHA256': digest(binary), 'revision': pin})
        if kind == 'retro68':
            self.run([binary, '--version'], 'compiler-check', timeout=30)
            for path in ['bin/Rez', 'm68k-apple-macos/cmake/retro68.toolchain.cmake']:
                if not (root / path).is_file():
                    raise SetupError('Incomplete Retro68 installation: ' + path)
        return root

    def patch_macemu(self, root):
        # Skip already-applied file patches, including an interrupted prior run.
        # Unexpected source edits cause git apply --check to fail; never reset them.
        parts = re.split(r'(?=^--- a/)', (BUNDLE / 'macemu-isolation.patch').read_text(), flags=re.M)
        with tempfile.TemporaryDirectory(dir=self.root) as temp:
            for index, part in enumerate(p for p in parts if p.strip()):
                patch = pathlib.Path(temp) / str(index)
                patch.write_text(part)
                applied = subprocess.run(['git', '-C', str(root), 'apply', '--reverse', '--check', str(patch)],
                                         capture_output=True).returncode == 0
                if not applied:
                    self.run(['git', '-C', root, 'apply', '--check', patch], 'macemu-patch-check')
                    self.run(['git', '-C', root, 'apply', patch], 'macemu-patch')

    def sample(self, sdk, toolchain):
        project = self.root / 'sample'
        project.mkdir(exist_ok=True)
        for source in (BUNDLE / 'sample').iterdir():
            if source.is_dir():
                shutil.copytree(source, project / source.name, dirs_exist_ok=True)
            else:
                shutil.copy2(source, project / source.name)
        nonce = secrets.token_hex(16)
        build = project / ('build-' + self.profile['retro68'][:12])
        self.run([self.cmake, '-S', project, '-B', build,
                  '-DCLASSIC_SDK_ROOT=' + str(sdk), '-DCLASSIC_SDK_MULTIVERSAL=ON',
                  '-DCMAKE_TOOLCHAIN_FILE=' + str(toolchain / 'm68k-apple-macos/cmake/retro68.toolchain.cmake'),
                  '-DCODE_BEIGE_LAUNCH_NONCE=' + nonce], 'sample-configure')
        self.run([self.cmake, '--build', build, '--parallel', str(self.args.jobs)], 'sample-build')
        return build, nonce

    def preview(self, sdk, toolchain):
        build = self.root / 'sample/build-preview'
        self.run([self.cmake, '-S', self.root / 'sample', '-B', build,
                  '-DCLASSIC_SDK_ROOT=' + str(sdk), '-DCLASSIC_SDK_NATIVE=ON',
                  '-DRETRO68_CINCLUDES=' + str(toolchain / 'multiversal/CIncludes')], 'preview-configure')
        self.run([self.cmake, '--build', build, '--parallel', str(self.args.jobs)], 'preview-build')
        self.run([sys.executable, sdk / 'Tools/check-preview.py', build / 'libclassicpreview.dylib',
                  BUNDLE / 'Resources/ChicagoFLF.ttf', '--png', self.root / 'preview.png'], 'preview-verify')

    def disks(self):
        """The machine's ROM and System disk, as private copies. The System comes from a disk
        that starts up (--disk), or from an install CD or floppy image (--installer) that
        install_system runs onto a new, blank Macintosh HD. With neither, and no ROM, there's
        no machine: setup does everything else, and the emulator can be added later."""
        machine = self.root / 'machine'
        disk_arg, installer_arg = self.args.disk, getattr(self.args, 'installer', None)
        if disk_arg and installer_arg:
            raise SetupError('Give --disk (a disk that starts up) or --installer (an install CD or floppy image), not both')
        receipt = machine / 'inputs.json'
        if receipt.exists():
            previous = json.loads(receipt.read_text())
            for arg, key in [(self.args.rom, 'romSource'), (disk_arg, 'diskSource'), (installer_arg, 'installerSource')]:
                if arg and str(arg.expanduser().resolve()) != previous.get(key):
                    raise SetupError('Different emulator inputs: choose a new --root to keep the existing machine')
            if (machine / 'rom').is_file() and (machine / 'system.dsk').is_file():
                validate_rom(machine / 'rom')
                return machine
            raise SetupError('Emulator input receipt exists but its private files are missing')
        if not (self.args.rom or disk_arg or installer_arg):
            return None
        if not self.args.rom or not (disk_arg or installer_arg):
            raise SetupError('Supply --rom /path/to/Mac.ROM, and either --disk /path/to/a-disk-that-starts-up.dsk or '
                             '--installer /path/to/an-install-CD-or-floppy-image; copies will be used')
        rom = self.args.rom.expanduser().resolve()
        system = (disk_arg or installer_arg).expanduser().resolve()
        if not rom.is_file() or not system.is_file():
            raise SetupError('The ROM and the ' + ('disk' if disk_arg else 'installer') + ' must be existing files')
        validate_rom(rom)
        info = hfs.inspect(system)
        if info['format'] == 'hfs+':
            raise SetupError(system.name + ' is Mac OS Extended (HFS+): a 68k Mac can only start up from a standard HFS disk')
        if info['format'] != 'hfs':
            raise SetupError(system.name + " isn't a Mac disk image the emulator can read (no HFS volume in it)")
        if not info['blessed']:
            raise SetupError(system.name + ' has no System Folder, so it can\'t start up' +
                             ('' if disk_arg else '; an installer must start up to run'))
        size = 0 if disk_arg else self.args.disk_size * 1024 * 1024
        machine.mkdir(exist_ok=True)
        if shutil.disk_usage(machine).free < system.stat().st_size + size + 1024**3:
            raise SetupError('Not enough free space for the private disk copies')
        targets = [(rom, machine / 'rom'), (system, machine / ('system.dsk' if disk_arg else 'installer.img'))]
        for source, target in targets:
            temp = target.with_suffix('.copying')
            self.run(['/usr/bin/ditto', source, temp], 'copy-' + target.name)
            temp.replace(target)
        facts = {'romSource': str(rom), 'romSHA256': digest(rom)}
        if disk_arg:
            facts['diskSource'] = str(system)
        else:
            blank = machine / 'system.dsk.creating'
            try:
                hfs.make_blank(blank, size, 'Macintosh HD')
            except ValueError as error:
                raise SetupError('--disk-size: ' + str(error)) from error
            blank.replace(machine / 'system.dsk')
            facts.update(installerSource=str(system), installerName=info['name'], diskSizeMB=self.args.disk_size,
                         systemInstalled=False)
        atomic_json(receipt, facts)
        return machine

    def machine_in_use(self):
        """Whether an emulator, setup's or the app's, is running this workspace's machine."""
        prefs = str(self.root / 'machine/prefs')
        listing = subprocess.run(['ps', '-ax', '-o', 'command='], capture_output=True, text=True).stdout
        return any('BasiliskII' in line and prefs in line for line in listing.splitlines())

    def system_only(self):
        """Code Beige's Install Now button: only the emulator and its System, without an agent.
        Builds or reuses BasiliskII, makes the machine from --rom and --installer (or --disk),
        moving a previous machine aside with --replace-machine, and runs the install. It reports
        to logs/<run>/system-install.json and leaves report.json and environment.json alone:
        a full setup run (the agent's) verifies the machine with the sample afterwards."""
        self.report_path = self.logs / 'system-install.json'
        ownership = self.root / 'installation.json'
        if not ownership.exists():
            if any((self.root / name).exists() for name in ('sample', 'machine', 'sdks')):
                raise SetupError('This root has existing application data but no setup receipt; choose a new --root')
            atomic_json(ownership, {'schemaVersion': 1, 'owner': 'codebeige-agent-setup'})
        elif json.loads(ownership.read_text()).get('owner') != 'codebeige-agent-setup':
            raise SetupError('Unrecognized installation owner; choose a new --root')
        if self.machine_in_use():
            raise SetupError("This workspace's emulator is running: quit it, then try again")
        machine = self.root / 'machine'
        if getattr(self.args, 'replace_machine', False) and machine.exists():
            aside = self.root / ('machine-' + datetime.datetime.now().strftime('%Y%m%d-%H%M%S'))
            machine.rename(aside)
            self.event('machine-kept-aside', path=str(aside))
            # A ROM or disk picked from the machine being replaced (its private copies) moved with it.
            machine_path = machine.resolve(strict=False)
            for name in ('rom', 'disk', 'installer'):
                value = getattr(self.args, name, None)
                if value and value.expanduser().resolve(strict=False).is_relative_to(machine_path):
                    setattr(self.args, name, aside / value.expanduser().resolve(strict=False).relative_to(machine_path))
            print('Your previous machine is kept in ' + str(aside), flush=True)
        self.step('dependencies', self.dependencies)
        macemu = self.step('macemu', lambda: self.tool('macemu'))
        machine = self.step('emulator-inputs', self.disks)
        if machine is None:
            raise SetupError('Choose a ROM and an installer (or a disk that starts up) first')
        if self.install_pending(machine):
            self.step('system-install', lambda: self.install_system(macemu, machine))
        create_machine_preferences(machine, self.root / 'shared')
        self.report['status'] = 'passed'
        self.event('system-only-passed')
        self.save_report()
        print('PASS: Macintosh HD starts up with its System. Report: ' + str(self.report_path), flush=True)

    @staticmethod
    def install_pending(machine):
        return json.loads((machine / 'inputs.json').read_text()).get('systemInstalled') is False

    def install_system(self, macemu, machine):
        """Opens the emulator on the installer with the blank Macintosh HD, for the person to
        install the System, and waits for them to shut it down. Done once Macintosh HD has a
        System Folder; otherwise the installer stays, so running setup again starts over."""
        receipt_path = machine / 'inputs.json'
        receipt = json.loads(receipt_path.read_text())
        system, installer = machine / 'system.dsk', machine / 'installer.img'
        if not hfs.is_startup_disk(system):
            if self.args.headless:
                raise SetupError('Installing the System needs the emulator window: run setup again without --headless')
            if not installer.is_file():
                raise SetupError('The installer copy is missing: choose a new --root, or run uninstall.py and set up again')
            prefs = create_machine_preferences(machine, self.root / 'shared', installer=installer)
            executable = macemu / 'BasiliskII/src/Unix/BasiliskII'
            name = 'codebeige-' + str(os.getuid()) + '-' + secrets.token_hex(6) + '.sock'
            print('\n'.join([
                'The emulator is open, starting up from ' + receipt['installerName'] + ' with a blank Macintosh HD.',
                'Install the System in it:',
                '  1. Open the installer on ' + receipt['installerName'] + '.',
                '  2. Choose Macintosh HD as the destination, and click Install.',
                '  3. When it finishes, choose Shut Down from the Special menu (Restart is fine too:',
                '     the Mac then starts up from Macintosh HD, and you shut it down from there).',
                'Setup carries on when the emulator closes. To see its screen:',
                '  python3 ' + str(BUNDLE / 'automation.py') + ' screenshot ' + str(self.root) + ' screen.png',
            ]), flush=True)
            self.event('system-install-open', installer=receipt['installerName'], socket=name)
            with (self.logs / 'emulator.log').open('ab') as log:
                process = subprocess.Popen([str(executable), '--vmdir', str(machine), '--config', str(prefs), '--automation', name],
                                           cwd=machine, env=dict(self.env), stdout=log, stderr=log, start_new_session=True)
                atomic_json(machine / 'process.json', {'pid': process.pid, 'executable': str(executable),
                                                       'preferences': str(prefs), 'socket': name})
                try:
                    process.wait(timeout=self.args.install_timeout)
                except subprocess.TimeoutExpired:
                    raise SetupError('The emulator was still open after ' + str(self.args.install_timeout // 60) +
                                     ' minutes; run setup again to carry on installing')
                finally:
                    self.stop(process)
                    (machine / 'process.json').unlink(missing_ok=True)
                    pathlib.Path('/tmp', name).unlink(missing_ok=True)
            if not hfs.is_startup_disk(system):
                raise SetupError('Macintosh HD has no System Folder yet: the emulator closed before the install finished. '
                                 'Run setup again to open the installer again')
        receipt['systemInstalled'] = True
        atomic_json(receipt_path, receipt)
        installer.unlink(missing_ok=True)
        self.event('system-installed', disk=str(system))

    def build_link(self, sdk, toolchain, shared):
        """Beige Link from the SDK, into the shared folder (the Unix volume) while no emulator has it open."""
        source = sdk / 'Link'
        if not (source / 'CMakeLists.txt').is_file():
            raise SetupError('This Classic SDK has no ' + LINK_NAME)
        build = self.root / 'link' / ('build-' + self.profile['retro68'][:12])
        self.run([self.cmake, '-S', source, '-B', build, '-DCMAKE_BUILD_TYPE=Release',
                  '-DCMAKE_TOOLCHAIN_FILE=' + str(toolchain / 'm68k-apple-macos/cmake/retro68.toolchain.cmake'),
                  '-DCLASSIC_SDK_ROOT=' + str(sdk), '-DCLASSIC_SWIFT_EXECUTABLE=/usr/bin/swift'], 'link-configure')
        self.run([self.cmake, '--build', build, '--parallel', str(self.args.jobs)], 'link-build')
        shared.mkdir(parents=True, exist_ok=True)
        # ditto keeps the resource fork, where the 68k code is.
        self.run(['/usr/bin/ditto', build / 'BeigeLink.APPL', shared / LINK_NAME], 'link-transfer')
        return True

    def open_link(self, macemu, socket_name, built, port_was_free):
        """Opens Beige Link from the Unix volume once, as the app's Devices › Set Up does, and asks it to
        open at every startup. Then Run sends apps through it instead of typing at the Finder."""
        if not built:
            raise SetupError(LINK_NAME + " didn't build; see link-build.log in " + str(self.logs))
        if not port_was_free:
            raise SetupError('Another program was listening on port ' + str(LINK_PORT) + ', so ' + LINK_NAME +
                             " in this emulator can't be reached. Quit it and rerun setup")
        try:
            return link_start_at_boot(LINK_PORT)  # Already open, from the Startup Items folder.
        except LinkSilent:
            pass
        self.run([sys.executable, macemu / 'BasiliskII/src/Unix/launch_app.py', LINK_NAME, '--socket', socket_name],
                 'link-open', timeout=120)
        deadline = time.monotonic() + 45
        while True:
            try:
                return link_start_at_boot(LINK_PORT)
            except LinkSilent:
                if time.monotonic() >= deadline:
                    raise SetupError(LINK_NAME + " didn't answer in the emulator. Check it opened from the Unix volume, "
                                     'and that the TCP/IP control panel connects via Ethernet')
                time.sleep(2)

    def launch(self, macemu, build, nonce, machine, then=None):
        """Runs the sample until it proves itself, then `then` with the automation socket's name while
        the emulator is still up (headless setup stops it afterwards)."""
        shared = self.root / 'shared'
        shared.mkdir(exist_ok=True)
        # ditto preserves the resource fork containing the actual Classic executable.
        self.run(['/usr/bin/ditto', build / 'BeigeSample.APPL', shared / 'BeigeSample'], 'sample-transfer')
        proof = shared / 'BeigeSample.ready'
        proof.unlink(missing_ok=True)
        name = 'codebeige-' + str(os.getuid()) + '-' + secrets.token_hex(6) + '.sock'
        prefs = create_machine_preferences(machine, shared)
        executable = macemu / 'BasiliskII/src/Unix/BasiliskII'
        env = dict(self.env)
        if self.args.headless:
            env['SDL_VIDEODRIVER'] = 'dummy'
            env['SDL_AUDIODRIVER'] = 'dummy'
            env['SDL_RENDER_DRIVER'] = 'software'
        deadline = time.monotonic() + self.args.launch_timeout
        success = False
        client = None
        with (self.logs / 'emulator.log').open('ab') as log:
            log.write(('\nLAUNCH NONCE: ' + nonce + '\n').encode())
            log.flush()
            self.event('emulator-launch', executable=str(executable), preferences=str(prefs), socket=name, nonce=nonce, headless=self.args.headless)
            process = subprocess.Popen([str(executable), '--vmdir', str(machine), '--config', str(prefs), '--automation', name],
                                       cwd=machine, env=env, stdout=log, stderr=log, start_new_session=True)
            atomic_json(machine / 'process.json', {'pid': process.pid, 'executable': str(executable), 'preferences': str(prefs), 'socket': name})
            try:
                while time.monotonic() < deadline and process.poll() is None:
                    try:
                        client = Client(name)
                        if client.call(110) == [1]:
                            break
                        client.close()
                        client = None
                    except (OSError, ValueError, ConnectionError):
                        if client:
                            client.close()
                        client = None
                    time.sleep(0.5)
                if not client:
                    raise SetupError('BasiliskII did not expose automation; inspect ' + str(self.logs / 'emulator.log'))
                next_attempt = 0
                first = None
                while time.monotonic() < deadline and process.poll() is None:
                    value = read_heartbeat(proof, nonce)
                    if value is not None:
                        if first is not None and value > first:
                            client.screenshot(self.root / 'sample-running.png')
                            self.report['launchProof'] = {'nonce': nonce, 'firstHeartbeat': first,
                                                          'lastHeartbeat': value, 'screenshot': str(self.root / 'sample-running.png')}
                            self.event('sample-heartbeat-verified', nonce=nonce, first=first, last=value)
                            success = True
                            if then:
                                client.close()
                                client = None
                                then(name)
                            return prefs, shared, executable
                        if first is None:
                            first = value
                    elif time.monotonic() >= next_attempt:
                        # These keystrokes go only to our dedicated emulator, never the user's session.
                        client.key(0x24)  # Dismiss a startup disk-check acknowledgement if present.
                        client.key(0x0D, command=True)  # Close Finder windows.
                        client.key(0x0D, command=True)
                        client.call(109, 10, 50, 0)
                        time.sleep(0.3)
                        client.call(108, 'Unix')
                        time.sleep(0.3)
                        client.key(0x1F, command=True)
                        time.sleep(1)
                        client.call(108, 'BeigeSample')
                        time.sleep(0.3)
                        client.key(0x1F, command=True)
                        next_attempt = time.monotonic() + 10
                    time.sleep(0.5)
                try:
                    client.screenshot(self.root / 'launch-failure.png')
                except Exception:
                    pass
                raise SetupError('Sample did not produce an advancing heartbeat; inspect launch-failure.png and ' + str(self.logs / 'emulator.log'))
            finally:
                if client:
                    client.close()
                if not success or self.args.headless:
                    self.stop(process)
                    (machine / 'process.json').unlink(missing_ok=True)
                    pathlib.Path('/tmp', name).unlink(missing_ok=True)
                else:
                    self.report['emulatorPID'] = process.pid

    def update_sdk(self):
        """Refresh a receipt-owned SDK without rebuilding tools or touching the machine."""
        self.report_path = self.logs / 'sdk-update.json'
        receipt = self.root / 'installation.json'
        manifest_path = self.root / 'environment.json'
        if not receipt.is_file() or json.loads(receipt.read_text()).get('owner') != 'codebeige-agent-setup':
            raise SetupError('SDK update requires an existing ' + APP_NAME + ' installation')
        manifest = json.loads(manifest_path.read_text())
        if manifest.get('schemaVersion') != 1 or manifest.get('sdkMode') != 'managed' or self.args.sdk:
            raise SetupError('SDK update only supports managed SDKs; developer checkouts are never changed')
        sdk = self.step('sdk', self.sdk)
        atomic_json(self.logs / 'environment-before-sdk.json', manifest)
        manifest['sdkRoot'] = str(sdk)
        atomic_json(manifest_path, manifest)
        self.report.update(status='ready', sdkRoot=str(sdk), environment=str(manifest_path))
        self.event('sdk-updated', sdk=str(sdk))
        self.save_report()
        print('SDK updated: ' + str(sdk), flush=True)
        print('Log: ' + str(self.logs), flush=True)

    def execute(self):
        ownership = self.root / 'installation.json'
        if not ownership.exists():
            if any((self.root / name).exists() for name in ('sample', 'machine', 'sdks')):
                raise SetupError('This root has existing application data but no setup receipt; choose a new --root')
            atomic_json(ownership, {'schemaVersion': 1, 'owner': 'codebeige-agent-setup'})
        elif json.loads(ownership.read_text()).get('owner') != 'codebeige-agent-setup':
            raise SetupError('Unrecognized installation owner; choose a new --root')
        # Setup's own emulator or the app's: sample-launch would start a second one on Macintosh HD.
        if self.machine_in_use():
            raise SetupError("This workspace's emulator is running. Quit it, then rerun setup")
        self.step('dependencies', self.dependencies)
        sdk = self.step('sdk', self.sdk)
        toolchain = self.step('retro68', lambda: self.tool('retro68'))
        macemu = self.step('macemu', lambda: self.tool('macemu'))
        build, nonce = self.step('sample-build', lambda: self.sample(sdk, toolchain))
        self.report['sdkRoot'] = str(sdk)
        self.step('native-preview', lambda: self.preview(sdk, toolchain))
        manifest = {
            'schemaVersion': 1, 'sdkRoot': str(sdk), 'sdkMode': 'localCheckout' if self.args.sdk else 'managed',
            'cmakeExecutable': self.cmake, 'swiftExecutable': '/usr/bin/swift', 'hostCompilerExecutable': '/usr/bin/clang++',
            'toolchainFile': str(toolchain / 'm68k-apple-macos/cmake/retro68.toolchain.cmake'),
            'compilerExecutable': str(toolchain / 'bin/m68k-apple-macos-g++'), 'rezExecutable': str(toolchain / 'bin/Rez'),
            'multiversalIncludes': str(toolchain / 'multiversal/CIncludes'), 'fontFile': str(BUNDLE / 'Resources/ChicagoFLF.ttf'),
            'emulator': None
        }
        atomic_json(self.root / 'environment.json', manifest)
        self.report['environment'] = str(self.root / 'environment.json')
        machine = self.step('emulator-inputs', self.disks)
        if machine is None:
            # No ROM or disk yet: everything but the emulator is ready. They can be added later.
            self.report.update(status='passed', emulatorSkipped=True,
                               environmentSHA256=digest(self.root / 'environment.json'))
            self.event('setup-passed-without-emulator')
            self.save_report()
            print('PASS without the emulator: the toolchain, SDK, sample build and native preview are ready.', flush=True)
            print('To run apps in BasiliskII, rerun with --rom and --disk (or --installer). Report: ' + str(self.report_path), flush=True)
            return
        if self.install_pending(machine):
            self.step('system-install', lambda: self.install_system(macemu, machine))
        # Beige Link goes in before the emulator starts: a copy it opened at startup would be in use.
        link_built = self.optional('link-build', lambda: self.build_link(sdk, toolchain, self.root / 'shared'))
        link_port_free = port_free(LINK_PORT)
        open_link = lambda socket_name: self.optional(
            'beige-link', lambda: self.open_link(macemu, socket_name, link_built, link_port_free))
        prefs, shared, executable = self.step('sample-launch', lambda: self.launch(macemu, build, nonce, machine, then=open_link))
        manifest['emulator'] = {'executable': str(executable), 'launchScript': str(macemu / 'BasiliskII/src/Unix/launch_app.py'),
                         'pythonExecutable': sys.executable, 'preferencesFile': str(prefs), 'romFile': str(machine / 'rom'),
                         'systemDisk': str(machine / 'system.dsk'), 'sharedDirectory': str(shared)}
        atomic_json(self.root / 'environment.json', manifest)
        self.report['environmentSHA256'] = digest(self.root / 'environment.json')
        self.report['status'] = 'passed'
        self.report['environment'] = str(self.root / 'environment.json')
        self.event('setup-passed')
        self.save_report()
        print('PASS: the compiled sample ran in your macemu fork and produced two fresh heartbeats.', flush=True)
        if self.report['steps'].get('beige-link', {}).get('status') == 'passed':
            print(LINK_NAME + ' is in the emulator and opens at every startup, so Run sends apps through it.', flush=True)
        else:
            print(LINK_NAME + " isn't set up in the emulator, so Run opens apps by typing at the Finder. Set it up from "
                  'Devices › ' + APP_NAME + ' Emulator › Set Up, or rerun setup.', flush=True)
        print('Report: ' + str(self.report_path), flush=True)


def main():
    # A job runner's cancellation must clean up our foreground build/emulator
    # process group as reliably as Ctrl-C does.
    def cancelled(signum, frame):
        raise KeyboardInterrupt('Setup was cancelled; rerun to resume')
    signal.signal(signal.SIGTERM, cancelled)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=pathlib.Path, default=pathlib.Path.home() / WORKSPACE_NAME)
    parser.add_argument('--update-sdk', action='store_true', help='Update only a managed SDK in an existing installation; preserve toolchains and emulator data')
    parser.add_argument('--sdk', type=pathlib.Path, help='Use a developer checkout without modifying it')
    parser.add_argument('--toolchain', type=pathlib.Path, help='Explicitly reuse an existing toolchain instead of building one')
    parser.add_argument('--rom', type=pathlib.Path)
    parser.add_argument('--disk', type=pathlib.Path, help='A System 7/8 disk that starts up; setup uses its own copy')
    parser.add_argument('--installer', type=pathlib.Path,
                        help='Instead of --disk: an install CD or floppy image. Setup makes a blank Macintosh HD '
                             'and opens the emulator for you to install the System onto it')
    parser.add_argument('--disk-size', type=int, default=500, help='With --installer: Macintosh HD\'s size in MB (default 500)')
    parser.add_argument('--system-only', action='store_true',
                        help="Only the emulator and its System (Code Beige's Install Now): build or reuse BasiliskII, "
                             'make the machine, run the install. Leaves report.json and environment.json alone')
    parser.add_argument('--replace-machine', action='store_true',
                        help='With --system-only: move an existing machine aside (to machine-<date>) and make a new one')
    parser.add_argument('--install-timeout', type=int, default=3 * 60 * 60,
                        help='With --installer: seconds to wait for the install before stopping (default 3 hours)')
    parser.add_argument('--jobs', type=int, default=min(4, os.cpu_count() or 2))
    parser.add_argument('--headless', action='store_true', help='Verify without opening a host window; exit emulator afterwards')
    parser.add_argument('--launch-timeout', type=int, default=240)
    args = parser.parse_args()
    if args.jobs < 1 or args.launch_timeout < 30:
        parser.error('jobs must be positive and launch-timeout must be at least 30 seconds')
    if any(c.isspace() for c in str(args.root.expanduser().resolve())):
        parser.error('Choose a --root without whitespace; the upstream Retro68 build currently requires this')
    args.root.expanduser().mkdir(parents=True, exist_ok=True)
    with (args.root.expanduser() / 'setup.lock').open('w') as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            parser.error('Another setup owns this root; wait for it to finish')
        setup = Setup(args)
        try:
            setup.update_sdk() if args.update_sdk else setup.system_only() if args.system_only else setup.execute()
        except (SetupError, OSError, ValueError, subprocess.SubprocessError, KeyboardInterrupt) as error:
            setup.report['status'] = 'incomplete'
            setup.report['error'] = str(error) or 'Interrupted; rerun to resume'
            setup.event('setup-incomplete', error=setup.report['error'])
            setup.save_report()
            print('INCOMPLETE: ' + str(error), file=sys.stderr)
            print('Report: ' + str(setup.report_path), file=sys.stderr)
            return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
