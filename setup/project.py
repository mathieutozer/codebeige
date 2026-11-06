#!/usr/bin/env python3
"""Build editor projects using Code Beige's explicit machine manifest."""
import argparse
import datetime
import fcntl
import json
import os
import pathlib
import secrets
import signal
import subprocess
import sys
import time
from automation import Client
import sdk_versions
from brand import APP_NAME, WORKSPACE_NAME


def run(command):
    print('+ ' + ' '.join(str(x) for x in command), flush=True)
    process = subprocess.Popen([str(x) for x in command], start_new_session=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    try:
        for line in process.stdout:
            print(line, end="", flush=True)
        code = process.wait()
        print(datetime.datetime.now(datetime.timezone.utc).isoformat() + " exit=" + str(code), flush=True)
        if code:
            raise subprocess.CalledProcessError(code, command)
    except BaseException:
        if process.poll() is None:
            os.killpg(process.pid, signal.SIGTERM)
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                os.killpg(process.pid, signal.SIGKILL)
                process.wait()
        raise


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('command', choices=['build', 'clean', 'run', 'preview', 'deploy'])
    parser.add_argument('project', type=pathlib.Path)
    parser.add_argument('--release', action='store_true')
    parser.add_argument('--ppc', action='store_true')
    args = parser.parse_args()
    if args.ppc or args.command == 'deploy':
        parser.error('The managed environment supports 68k + BasiliskII. Select 68k and Emulator in the toolbar.')
    manifest_path = pathlib.Path(os.environ.get('CODE_BEIGE_ENVIRONMENT')
                                  or str(pathlib.Path.home() / WORKSPACE_NAME / 'environment.json'))
    log_directory = manifest_path.parent / 'logs'
    log_directory.mkdir(parents=True, exist_ok=True)
    log_path = log_directory / ('editor-' + datetime.datetime.now(datetime.timezone.utc).strftime('%Y%m%dT%H%M%SZ') + '-' + secrets.token_hex(4) + '.log')
    log_file = log_path.open('a', buffering=1)
    class Tee:
        def __init__(self, stream): self.stream = stream
        def write(self, text):
            self.stream.write(text)
            log_file.write(text)
        def flush(self):
            self.stream.flush()
            log_file.flush()
    sys.stdout = Tee(sys.stdout)
    sys.stderr = Tee(sys.stderr)
    print(APP_NAME + ' editor command: ' + args.command + '\nProject: ' + str(args.project) +
          '\nManifest: ' + str(manifest_path) + '\nLog: ' + str(log_path), flush=True)
    config = json.loads(manifest_path.read_text())
    if config['schemaVersion'] != 1:
        raise ValueError('Unsupported ' + APP_NAME + ' environment schema')
    project = args.project.resolve()
    preview = args.command == 'preview'
    variant = 'Release' if args.release else 'Debug'
    build = project / ('build-beige-preview' if preview else 'build-beige-' + variant.lower())
    cmake = config['cmakeExecutable']
    if args.command == 'clean':
        if (build / 'CMakeCache.txt').exists():
            run([cmake, '--build', build, '--target', 'clean'])
        return
    # The installed SDK the project's document pins (its "sdk"), or the
    # environment's own for a project that doesn't pin one.
    try:
        sdk = sdk_versions.resolve(project, manifest_path.parent, config)
    except sdk_versions.SDKResolutionError as error:
        print(str(error), flush=True)
        sys.exit(1)
    print('Classic SDK: ' + sdk_versions.text(sdk['version']) + ' (' + sdk['root'] + ')', flush=True)
    flags = ['-DCLASSIC_SDK_ROOT=' + sdk['root'], '-DCMAKE_BUILD_TYPE=' + variant,
             '-DCLASSIC_SWIFT_EXECUTABLE=' + config['swiftExecutable']]
    if preview:
        flags += ['-DCLASSIC_SDK_NATIVE=ON', '-DRETRO68_CINCLUDES=' + config['multiversalIncludes'],
                  '-DCMAKE_CXX_COMPILER=' + config['hostCompilerExecutable']]
    else:
        flags += ['-DCLASSIC_SDK_NATIVE=OFF', '-DCLASSIC_SDK_MULTIVERSAL=ON',
                  '-DCMAKE_TOOLCHAIN_FILE=' + config['toolchainFile']]
        # A plain Retro68 project, written for Apple's interfaces rather than
        # the SDK: build it against the open interfaces with the SDK's
        # compatibility headers, without changing its files.
        toolbox = pathlib.Path(sdk['root']) / 'cmake/ClassicToolbox.cmake'
        if 'CLASSIC_SDK_ROOT' not in (project / 'CMakeLists.txt').read_text(errors='replace') and toolbox.exists():
            flags += ['-DCMAKE_PROJECT_INCLUDE=' + str(toolbox)]
    run([cmake, '-S', project, '-B', build, *flags])
    run([cmake, '--build', build, '--parallel', '4'])
    if args.command != 'run':
        return
    emulator = config.get('emulator')
    if not emulator:
        raise ValueError('Run needs a ROM and system disk. Open ' + APP_NAME + ' → Workspace Setup to finish setup.')
    apps = list(build.glob('*.APPL'))
    if len(apps) != 1:
        raise ValueError('Expected exactly one built .APPL in ' + str(build))
    machine = pathlib.Path(emulator['preferencesFile']).parent
    # Serialize use of this machine with setup and uninstall.
    with (manifest_path.parent / 'setup.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        receipt = machine / 'process.json'
        previous = json.loads(receipt.read_text()) if receipt.exists() else None
        socket_name = None
        if previous:
            command = subprocess.run(['ps', '-p', str(previous['pid']), '-o', 'command='], capture_output=True, text=True).stdout
            if previous['executable'] in command and previous['preferences'] in command:
                socket_name = previous.get('socket')
                if not socket_name:
                    raise ValueError('Close the setup emulator window before Run. It belongs to an older session.')
        shared = pathlib.Path(emulator['sharedDirectory'])
        run(['/usr/bin/ditto', apps[0], shared / apps[0].stem])
        process = None
        if not socket_name:
            # Beige Link in the guest, reached from this Mac on port 6801.
            prefs = pathlib.Path(emulator['preferencesFile'])
            text = prefs.read_text()
            if 'ether slirp' in text and 'redir tcp:6801::6800' not in text:
                prefs.write_text(text.rstrip('\n') + '\nredir tcp:6801::6800\n')
            socket_name = 'codebeige-' + str(os.getuid()) + '-' + secrets.token_hex(6) + '.sock'
            with (manifest_path.parent / 'logs/editor-emulator.log').open('ab') as log:
                arguments = [emulator['executable'], '--vmdir', str(machine), '--config', emulator['preferencesFile'],
                             '--automation', socket_name]
                # Builds that can share their screen run embedded in Code Beige's
                # Devices window. Older ones exit on options they don't know.
                if b'hidewindow' in pathlib.Path(emulator['executable']).read_bytes():
                    arguments += ['--sharedfb', emulator['preferencesFile'] + '.screen', '--hidewindow', 'true']
                process = subprocess.Popen(arguments, cwd=machine, stdout=log, stderr=log, start_new_session=True)
            receipt.write_text(json.dumps({'pid': process.pid, 'executable': emulator['executable'],
                                           'preferences': emulator['preferencesFile'], 'socket': socket_name}))
        try:
            deadline = time.monotonic() + 120
            while True:
                try:
                    client = Client(socket_name)
                    client.call(110)
                    client.close()
                    break
                except (OSError, ValueError, ConnectionError):
                    if time.monotonic() > deadline or (process and process.poll() is not None):
                        raise ValueError('BasiliskII did not become available. See logs/editor-emulator.log.')
                    time.sleep(0.5)
            if process:
                time.sleep(10)  # Finder must finish booting before receiving launch keystrokes.
            run([emulator['pythonExecutable'], emulator['launchScript'], apps[0].stem, '--socket', socket_name])
            print('Launch requested in your ' + APP_NAME + ' emulator.', flush=True)
        except BaseException:
            if process and process.poll() is None:
                process.terminate()
                process.wait(timeout=10)
            raise


if __name__ == '__main__':
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(130))
    try:
        main()
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(APP_NAME + ': ' + str(error), file=sys.stderr)
        sys.exit(1)
