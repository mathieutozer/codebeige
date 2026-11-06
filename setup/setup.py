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
import subprocess
import sys
import tarfile
import tempfile
import time

from automation import Client, read_heartbeat
from brand import APP_NAME, WORKSPACE_NAME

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


def create_machine_preferences(machine, shared):
    """Create a complete private configuration even on a Mac that has never run BasiliskII."""
    machine.mkdir(parents=True, exist_ok=True)
    shared.mkdir(parents=True, exist_ok=True)
    prefs = machine / 'prefs'
    prefs.write_text('\n'.join([
        'rom ' + str(machine / 'rom'), 'disk ' + str(machine / 'system.dsk'),
        'extfs ' + str(shared), 'screen win/800/600', 'displaycolordepth 32',
        'ramsize 67108864', 'modelid 5', 'cpu 4', 'fpu true',
        'nosound true', 'nocdrom true', 'frameskip 0', 'ether slirp',
        # Beige Link in the guest, reached from this Mac on port 6801.
        'redir tcp:6801::6800',
        'seriala /dev/null', 'serialb /dev/null', ''
    ]))
    return prefs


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
        machine = self.root / 'machine'
        machine.mkdir(exist_ok=True)
        receipt = machine / 'inputs.json'
        if receipt.exists():
            previous = json.loads(receipt.read_text())
            for arg, key in [(self.args.rom, 'romSource'), (self.args.disk, 'diskSource')]:
                if arg and str(arg.expanduser().resolve()) != previous[key]:
                    raise SetupError('Different emulator inputs: choose a new --root to keep the existing machine')
            if (machine / 'rom').is_file() and (machine / 'system.dsk').is_file():
                validate_rom(machine / 'rom')
                return machine
            raise SetupError('Emulator input receipt exists but its private files are missing')
        if not self.args.rom or not self.args.disk:
            raise SetupError('Supply --rom /path/to/Mac.ROM and --disk /path/to/bootable-System-7-or-8.dsk; copies will be used')
        rom, disk = [p.expanduser().resolve() for p in (self.args.rom, self.args.disk)]
        if not rom.is_file() or not disk.is_file():
            raise SetupError('ROM and bootable system disk must be existing files')
        validate_rom(rom)
        if shutil.disk_usage(machine).free < disk.stat().st_size + 1024**3:
            raise SetupError('Not enough free space for a private system-disk copy')
        for source, target in [(rom, machine / 'rom'), (disk, machine / 'system.dsk')]:
            temp = target.with_suffix('.copying')
            self.run(['/usr/bin/ditto', source, temp], 'copy-' + target.name)
            temp.replace(target)
        atomic_json(receipt, {'romSource': str(rom), 'diskSource': str(disk), 'romSHA256': digest(rom)})
        return machine

    def launch(self, macemu, build, nonce, machine):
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
        process_receipt = self.root / 'machine/process.json'
        if process_receipt.exists():
            previous = json.loads(process_receipt.read_text())
            command = subprocess.run(['ps', '-p', str(previous['pid']), '-o', 'command='], capture_output=True, text=True).stdout
            if previous['executable'] in command and previous['preferences'] in command:
                raise SetupError('This setup emulator is still running. Close its window before rerunning setup')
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
        prefs, shared, executable = self.step('sample-launch', lambda: self.launch(macemu, build, nonce, machine))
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
    parser.add_argument('--disk', type=pathlib.Path, help='Bootable System 7/8 disk; setup uses its own copy')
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
            setup.update_sdk() if args.update_sdk else setup.execute()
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
