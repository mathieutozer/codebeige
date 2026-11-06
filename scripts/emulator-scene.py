#!/usr/bin/env python3
"""Plays a snapshot scene against a Classic app in Code Beige's test emulator.

The test emulator is a second BasiliskII just for tests. It has its own folder
(~/.codebeige/test-machine), a large screen and no window. It boots from a
copy-on-write clone of your system disk, so it never touches the emulator you
use, and every fresh boot starts from the same disk.

  scripts/emulator-scene.py <App.APPL> <scene> --output <dir>
      [--references <dir>] [--compare <classic-snapshot>] [--update-baseline]
      [--fresh] [--stop]

It reads the same scene files as classic-snapshot (see
ClassicSDK/Tests/Snapshot/SnapshotRunner.cpp). Coordinates are in the window's
content, which ClassicWindow centres on the screen; `origin X Y` puts the
content somewhere else, for apps that place their own windows. Each
`snapshot NAME` saves the content as <output>/<scene>/NAME.emulator.png. With
--references and --compare, it also scores the content against the preview's
reference: "fidelity gallery/initial: match 91.20% (...)". Scores may only go
up: a drop of more than a quarter point below <references>/<scene>/fidelity.json
fails the run, and
--update-baseline keeps the new scores there.

The test emulator keeps running between runs, so the next one only relaunches
the app. --fresh reboots it from a new clone first; --stop shuts it down at the end.
"""
import argparse
import hashlib
import json
import os
import pathlib
import re
import secrets
import shutil
import signal
import struct
import subprocess
import sys
import time
import zlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / 'setup'))
from automation import Client  # noqa: E402

WORKSPACE = pathlib.Path(os.environ.get('CODE_BEIGE_HOME', str(pathlib.Path.home() / '.codebeige')))
TEST = WORKSPACE / 'test-machine'
SCREEN = (1024, 768)

# Automation methods in Code Beige's macemu (basilisk_client.py).
KEY_DOWN, KEY_UP, MOUSE_MOVE, MOUSE_DOWN, MOUSE_UP = 101, 102, 103, 104, 105
SCREENSHOT, TYPE_TEXT, CLICK, PING = 107, 108, 109, 110

# ADB key codes.
KEYS = dict(zip('asdfhgzxcv', range(0x00, 0x0A)))
KEYS.update({'b': 0x0B, 'q': 0x0C, 'w': 0x0D, 'e': 0x0E, 'r': 0x0F, 'y': 0x10, 't': 0x11, '1': 0x12, '2': 0x13,
             '3': 0x14, '4': 0x15, '6': 0x16, '5': 0x17, '=': 0x18, '9': 0x19, '7': 0x1A, '-': 0x1B, '8': 0x1C,
             '0': 0x1D, ']': 0x1E, 'o': 0x1F, 'u': 0x20, '[': 0x21, 'i': 0x22, 'p': 0x23, 'return': 0x24,
             'l': 0x25, 'j': 0x26, "'": 0x27, 'k': 0x28, ';': 0x29, '\\': 0x2A, ',': 0x2B, '/': 0x2C, 'n': 0x2D,
             'm': 0x2E, '.': 0x2F, 'tab': 0x30, 'space': 0x31, '`': 0x32, 'delete': 0x33, 'escape': 0x35,
             'enter': 0x4C, 'left': 0x7B, 'right': 0x7C, 'down': 0x7D, 'up': 0x7E})
MODIFIERS = {'cmd': 0x37, 'shift': 0x38, 'option': 0x3A, 'ctrl': 0x3B}
POWER = 0x7F


def environment():
    manifest = json.loads((WORKSPACE / 'environment.json').read_text())
    emulator = manifest.get('emulator')
    if not emulator:
        raise SystemExit('Code Beige has no emulator set up yet: finish Workspace Setup first.')
    return emulator


# --- The test machine --------------------------------------------------------

def write_prefs(emulator, disk):
    """The managed machine's settings, with the test machine's disk, folder and screen.

    The screen is always millions of colours, like the preview, whatever depth
    the managed machine was last set to (a 1-bit e-ink device, say)."""
    kept = [line for line in pathlib.Path(emulator['preferencesFile']).read_text().splitlines()
            if line.split(' ', 1)[0] not in ('disk', 'extfs', 'screen', 'redir', 'displaycolordepth')]
    (TEST / 'shared').mkdir(parents=True, exist_ok=True)
    lines = ['disk ' + str(disk), 'extfs ' + str(TEST / 'shared'), 'screen win/%d/%d' % SCREEN,
             'displaycolordepth 32'] + kept
    (TEST / 'prefs').write_text('\n'.join(lines) + '\n')


def running():
    receipt = TEST / 'process.json'
    if not receipt.exists():
        return None
    info = json.loads(receipt.read_text())
    command = subprocess.run(['ps', '-p', str(info['pid']), '-o', 'command='], capture_output=True, text=True).stdout
    return info if str(TEST / 'prefs') in command else None


def boot(emulator, disk):
    write_prefs(emulator, disk)
    xpram = pathlib.Path(emulator['preferencesFile']).parent / 'xpram'
    if xpram.exists() and not (TEST / 'xpram').exists():
        shutil.copy(xpram, TEST / 'xpram')
    socket_name = 'codebeige-test-%d-%s.sock' % (os.getuid(), secrets.token_hex(4))
    log = (WORKSPACE / 'logs').joinpath('test-emulator.log').open('ab')
    process = subprocess.Popen(
        [emulator['executable'], '--vmdir', str(TEST), '--config', str(TEST / 'prefs'), '--automation', socket_name,
         '--sharedfb', str(TEST / 'prefs.screen'), '--hidewindow', 'true'],
        cwd=TEST, stdout=log, stderr=log, start_new_session=True)
    info = {'pid': process.pid, 'socket': socket_name}
    (TEST / 'process.json').write_text(json.dumps(info))
    deadline = time.monotonic() + 120
    while True:
        try:
            client = Client(socket_name)
            client.call(PING)
            break
        except (OSError, ValueError, ConnectionError):
            if time.monotonic() > deadline or process.poll() is not None:
                raise SystemExit('The test emulator did not start. See ~/.codebeige/logs/test-emulator.log.')
            time.sleep(0.5)
    print('test emulator: booting', flush=True)
    started = time.monotonic()
    last_return = started
    while not finder_ready(client):
        if time.monotonic() - started > 180 or process.poll() is not None:
            raise SystemExit('The test emulator did not reach the Finder. See ~/.codebeige/logs/test-emulator.log.')
        # An alert ("may not have been shut down properly") holds the Finder
        # back until it's answered; Return answers it.
        if time.monotonic() - last_return > 6:
            key(client, 'return')
            last_return = time.monotonic()
        time.sleep(1)
    wait_until_still(client, 3.0, 30)
    return client, info


def shut_down(client, pid):
    """The power key, then Return for Shut Down, so Mac OS closes cleanly."""
    for _ in range(3):
        try:
            key(client, POWER)
            time.sleep(3)  # the confirmation takes a moment to appear
            key(client, 'return')
        except (OSError, ValueError, ConnectionError):
            pass  # it may already be on its way out
        for _ in range(40):
            if not alive(pid):
                return True
            time.sleep(0.2)
    os.kill(pid, signal.SIGTERM)
    return False


def alive(pid):
    # The emulator this script started is its child: an exited one lingers
    # as a zombie, which kill(0) still finds, until it's reaped.
    try:
        if os.waitpid(pid, os.WNOHANG)[0] == pid:
            return False
    except ChildProcessError:
        pass
    try:
        os.kill(pid, 0)
        return True
    except OSError:
        return False


def golden_disk(emulator):
    """A clone of the system disk, booted once and shut down cleanly, so the
    clones made from it start without an improper-shutdown alert."""
    golden = TEST / 'golden.dsk'
    if golden.exists():
        return golden
    TEST.mkdir(parents=True, exist_ok=True)
    partial = TEST / 'golden.dsk.partial'
    subprocess.run(['cp', '-c', emulator['systemDisk'], str(partial)], check=True)
    print('test emulator: first boot of the cloned disk', flush=True)
    client, info = boot(emulator, partial)
    if not shut_down(client, info['pid']):
        partial.unlink(missing_ok=True)
        raise SystemExit("The cloned disk didn't shut down cleanly; run again to retry.")
    (TEST / 'process.json').unlink(missing_ok=True)
    partial.rename(golden)
    return golden


def start(emulator, fresh):
    info = running()
    if info and not fresh:
        try:
            client = Client(info['socket'])
            client.call(PING)
            return client, info
        except (OSError, ValueError, ConnectionError):
            pass
    if info:
        os.kill(info['pid'], signal.SIGKILL)
        time.sleep(0.5)
    golden = golden_disk(emulator)
    disk = TEST / 'run.dsk'
    disk.unlink(missing_ok=True)
    subprocess.run(['cp', '-c', str(golden), str(disk)], check=True)
    # Apps left in the shared folder by earlier runs: an alias in Startup
    # Items would open one during the boot. Each run copies its own app.
    shared = TEST / 'shared'
    if shared.exists():
        for item in shared.iterdir():
            if item.name != 'Desktop' and item.suffix not in ('.log',):
                shutil.rmtree(item) if item.is_dir() else item.unlink()
    return boot(emulator, disk)


# --- Screen and input --------------------------------------------------------

def screen(client):
    width, height, depth, stride, data, pixel_format = client.call(SCREENSHOT)
    if depth == 1:
        raise SystemExit("The test emulator's screen went 1-bit: the Mac is in MacsBug, so the app crashed "
                         "or broke into the debugger (a debug build bigger than its partition stops there "
                         "when a code segment can't load).")
    if depth != 32 or pixel_format not in (0, 1):
        raise SystemExit('Unexpected framebuffer format from the emulator (%d-bit)' % depth)
    return width, height, stride, data, pixel_format


def finder_ready(client):
    """Whether the menu bar has its titles (File, Edit, …): the desk pattern
    and an empty menu bar sit still for a while before the Finder is up."""
    width, height, stride, data, pixel_format = screen(client)
    dark = 0
    for row in range(4, 16):
        for col in range(30, min(width, 330)):
            p = data[row * stride + col * 4: row * stride + col * 4 + 4]
            r, g, b = (p[2], p[1], p[0]) if pixel_format == 1 else (p[1], p[2], p[3])
            if r + g + b < 200:
                dark += 1
    return dark > 60


def wait_until_still(client, quiet, limit):
    """Until the screen hasn't changed for `quiet` seconds, or `limit` passed."""
    start = last_change = time.monotonic()
    previous = None
    while time.monotonic() - start < limit:
        digest = hashlib.md5(screen(client)[3]).digest()
        if digest != previous:
            previous, last_change = digest, time.monotonic()
        elif time.monotonic() - last_change >= quiet:
            return True
        time.sleep(0.1)
    return False


def write_png(path, width, height, rows):
    def chunk(kind, payload):
        return struct.pack('>I', len(payload)) + kind + payload + struct.pack('>I', zlib.crc32(kind + payload))
    raw = b''.join(b'\0' + row for row in rows)
    path.write_bytes(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', width, height, 8, 2, 0, 0, 0))
                     + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b''))


def save_area(client, path, x, y, w, h):
    width, height, stride, data, pixel_format = screen(client)
    rows = []
    for row in range(y, y + h):
        out = bytearray()
        for col in range(x, x + w):
            if 0 <= row < height and 0 <= col < width:
                p = data[row * stride + col * 4: row * stride + col * 4 + 4]
                out += bytes((p[2], p[1], p[0])) if pixel_format == 1 else p[1:4]
            else:
                out += b'\xff\xff\xff'
        rows.append(bytes(out))
    write_png(path, w, h, rows)


def key(client, spec):
    if isinstance(spec, int):
        codes, mods = spec, []
    else:
        *mods, name = spec.split('+')
        if name not in KEYS:
            raise SystemExit('unknown key: ' + spec)
        codes = KEYS[name]
        mods = [MODIFIERS[m] for m in mods]
    for m in mods:
        client.call(KEY_DOWN, m)
    client.call(KEY_DOWN, codes)
    time.sleep(0.05)  # so the 60 Hz guest sees it pressed
    client.call(KEY_UP, codes)
    for m in reversed(mods):
        client.call(KEY_UP, m)
    time.sleep(0.1)


def launch(client, name):
    """Opens the app from the shared folder, by keyboard as a person would.
    (Not Code Beige's launch_app.py: its Return for startup alerts renames a
    selected desktop icon instead.)"""
    key(client, 'cmd+q')  # the last test app; the Finder has no Quit
    time.sleep(1.5)
    for _ in range(3):  # Finder windows, so typing selects on the desktop
        key(client, 'cmd+w')
        time.sleep(0.3)
    client.call(CLICK, 10, 50, 0)  # the desktop, below the menu bar
    time.sleep(0.5)
    client.call(TYPE_TEXT, 'Unix')
    time.sleep(0.6)
    key(client, 'cmd+o')
    time.sleep(1.5)
    client.call(TYPE_TEXT, name)
    time.sleep(0.6)
    key(client, 'cmd+o')
    time.sleep(2)
    wait_until_still(client, 1.0, 10)


def centred_origin(screen_w, screen_h, w, h):
    """Where ClassicWindow puts a window's content (ClassicWindow.cpp)."""
    menu_bar, title_bar, border, padding = 20, 20, 4, 12
    w = min(w, screen_w - padding * 2 - border * 2)
    h = min(h, screen_h - menu_bar - title_bar - padding * 2 - border)
    top, bottom = menu_bar + padding, screen_h - padding - border
    return (screen_w - w) // 2, top + (bottom - top - (h + title_bar)) // 2 + title_bar


# --- The scene ---------------------------------------------------------------

def play(client, scene, output, references, compare):
    name = scene.stem
    out = output / name
    out.mkdir(parents=True, exist_ok=True)
    size = (512, 342)
    origin = None
    activated = False
    scores = []
    matches = {}
    ignored = []
    for number, line in enumerate(scene.read_text().splitlines(), 1):
        words = line.split('#', 1)[0].split()
        if not words:
            continue
        command, args = words[0], words[1:]
        if command == 'size':
            size = (int(args[0]), int(args[1]))
            continue
        if command == 'origin':
            origin = (int(args[0]), int(args[1]))
            continue
        if command == 'ignore':
            ignored.append(','.join(args[:4]))
            continue
        if origin is None:
            origin = centred_origin(SCREEN[0], SCREEN[1], *size)
        ox, oy = origin
        if not activated and command not in ('wait', 'settle'):
            # The app's window in front, once it's had time to open: a click
            # on its title bar brings a background app forward and does
            # nothing to one already there.
            # (Pressed and let go in place: a quick click can become a drag
            # of the window to wherever the pointer goes next.)
            client.call(MOUSE_MOVE, ox + size[0] // 2, oy - 10)
            time.sleep(0.1)
            client.call(MOUSE_DOWN, 0)
            time.sleep(0.15)
            client.call(MOUSE_UP, 0)
            time.sleep(1)
            activated = True
        if command == 'wait':
            time.sleep(float(args[0]))
        elif command == 'settle':
            wait_until_still(client, 0.5, float(args[0]) if args else 5)
        elif command == 'click':
            # Moved there first: the emulator's own click can press before the
            # pointer arrives, which drags whatever was under it (a title bar).
            client.call(MOUSE_MOVE, ox + int(args[0]), oy + int(args[1]))
            time.sleep(0.1)
            client.call(MOUSE_DOWN, 0)
            time.sleep(0.1)
            client.call(MOUSE_UP, 0)
            time.sleep(0.2)
        elif command in ('down', 'drag', 'up'):
            client.call(MOUSE_MOVE, ox + int(args[0]), oy + int(args[1]))
            time.sleep(0.1)  # so the Mac sees the pointer there before the button changes
            if command == 'down':
                client.call(MOUSE_DOWN, 0)
            elif command == 'up':
                client.call(MOUSE_UP, 0)
            time.sleep(0.1)
        elif command == 'key':
            key(client, args[0])
        elif command == 'type':
            client.call(TYPE_TEXT, line.split('type', 1)[1].split('#', 1)[0].strip())
            time.sleep(0.2)
        elif command == 'resize':
            print('%s:%d: resize has no meaning on the Mac; skipped' % (scene, number))
        elif command == 'snapshot':
            shot = out / (args[0] + '.emulator.png')
            save_area(client, shot, ox, oy, *size)
            save_area(client, out / (args[0] + '.screen.png'), 0, 0, *SCREEN)
            print('saved ' + str(shot), flush=True)
            reference = references / name / (args[0] + '.png') if references else None
            if reference and reference.exists() and compare:
                # A margin, so compare can line the two up a pixel or two either way.
                margin = 4
                padded = out / (args[0] + '.emulator-margin.png')
                save_area(client, padded, ox - margin, oy - margin, size[0] + 2 * margin, size[1] + 2 * margin)
                result = subprocess.run(
                    [compare, 'compare', str(reference), str(padded), '--at', '%d,%d' % (margin, margin),
                     '--search', str(margin), '--diff', str(out / (args[0] + '.fidelity-diff.png'))]
                    + [part for rect in ignored for part in ('--ignore', rect)],
                    capture_output=True, text=True)
                padded.unlink(missing_ok=True)
                score = result.stdout.strip() or result.stderr.strip()
                scores.append('%s/%s: %s' % (name, args[0], score))
                print('fidelity ' + scores[-1], flush=True)
                found = re.match(r'match ([0-9.]+)%', score)
                if found:
                    matches[args[0]] = float(found.group(1))
        else:
            raise SystemExit('%s:%d: unknown command %r' % (scene, number, command))
    if scores:
        (out / 'fidelity.txt').write_text('\n'.join(scores) + '\n')
    return matches


# How far a score may fall before it counts: the Mac's own screen varies a
# little from run to run (a blinking caret, the pointer over the content).
TOLERANCE = 0.25


def check_baseline(path, matches, update):
    """Scores may only go up: each is checked against the last one kept in
    <references>/<scene>/fidelity.json, which --update-baseline rewrites."""
    baseline = json.loads(path.read_text()) if path.exists() else {}
    dropped = []
    for name, value in matches.items():
        before = baseline.get(name)
        if before is None:
            print('fidelity %s: %.2f%% (no baseline)' % (name, value))
        elif value < before - TOLERANCE:
            dropped.append(name)
            print('fidelity %s: DOWN from %.2f%% to %.2f%%' % (name, before, value))
        elif value > before + TOLERANCE:
            print('fidelity %s: up from %.2f%% to %.2f%%' % (name, before, value))
    if update:
        path.write_text(json.dumps(matches, indent=2, sort_keys=True) + '\n')
        print('kept as the baseline: ' + str(path))
    elif not baseline and matches:
        print('no baseline yet: --update-baseline keeps these scores')
    return update or not dropped


def main():
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    parser.add_argument('app', type=pathlib.Path, help='the built .APPL')
    parser.add_argument('scene', type=pathlib.Path)
    parser.add_argument('--output', type=pathlib.Path, required=True)
    parser.add_argument('--references', type=pathlib.Path, help="the preview's references, to score against")
    parser.add_argument('--compare', help='the classic-snapshot tool, for scoring')
    parser.add_argument('--fresh', action='store_true', help='reboot from a new clone of the disk first')
    parser.add_argument('--stop', action='store_true', help='shut the test emulator down at the end')
    parser.add_argument('--update-baseline', action='store_true', help='keep these scores as the ones to beat')
    args = parser.parse_args()
    emulator = environment()
    client, info = start(emulator, args.fresh)
    app = args.app.resolve()
    shutil.rmtree(TEST / 'shared' / app.stem, ignore_errors=True)
    subprocess.run(['/usr/bin/ditto', str(app), str(TEST / 'shared' / app.stem)], check=True)
    client.close()
    client = Client(info['socket'], timeout=30)
    launch(client, app.stem)
    references = args.references.resolve() if args.references else None
    matches = play(client, args.scene.resolve(), args.output.resolve(), references, args.compare)
    if args.stop:
        shut_down(client, info['pid'])
        (TEST / 'process.json').unlink(missing_ok=True)
    if references and matches:
        if not check_baseline(references / args.scene.stem / 'fidelity.json', matches, args.update_baseline):
            sys.exit(1)


if __name__ == '__main__':
    main()
