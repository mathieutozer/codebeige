#!/usr/bin/env python3
"""Takes the website's screenshots of Code Beige: every feature, in light and dark, each window
the same golden-ratio size, with the Mac's own window shadow.

It builds Release (no development-only UI), launches it with fresh window state, opens a scratch
copy of the app's own bundled Star Wars sample (so the sample always fits the app's Classic SDK),
and walks each scene through the app's MCP server: `app_windows` opens and sizes windows and
switches light and dark, `show_in_editor` picks what each shows. Each window is captured with
`screencapture -l` into Services/Web/site/img as WebP (scene.webp, scene-dark.webp), and the light
designer also as og.png, the picture in link previews. Then it quits the app. Code Beige must not
already be running: both would want MCP's port.

A window's sidebar, toolbar and inspector are glass, and a Mac's wallpaper gets into them twice:
blurred, as whatever is behind the window, and as a tint of its colour ("wallpaper tinting in
windows"). Over a photo that is an uneven, coloured wash. So while it captures, a plain backdrop
(scripts/screenshots-backdrop.swift) covers the desktop in the website's own desktop colour, light
or dark, and the app is launched with the tinting off. The glass then shows only the app.

  python3 scripts/screenshots.py                          every scene, light and dark
  python3 scripts/screenshots.py --scenes designer,icons --appearances dark
  python3 scripts/screenshots.py --no-build               use the last build
  python3 scripts/screenshots.py --app "/Applications/Code Beige.app"

To leave this Mac alone, scripts/screenshots-vm.sh runs it in a Tart VM with a released build. It
uses the two halves separately: --png DIR captures there (no cwebp needed) and --encode DIR turns
those captures into the site's pictures here.

The terminal needs Screen Recording permission (System Settings › Privacy & Security), or the
captures come out empty. The display must be 2× (Retina), or they come out soft. The preview and
emulator scenes build the sample and boot the Code Beige emulator, so they need Workspace Setup
done; leave them out with --scenes when that isn't so.
"""
import argparse
import json
import pathlib
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

REPO = pathlib.Path(__file__).resolve().parent.parent
BUILD = REPO / 'build/release/DerivedData'   # shared with scripts/release.sh, so builds are incremental
BUILT_APP = BUILD / 'Build/Products/Release/Code Beige.app'
# The build is unsigned, and its Sparkle.framework carries Sparkle's own signature, which the
# hardened runtime won't load into another team's app. A copy, signed ad hoc throughout with the
# app's entitlements, runs here.
LOCAL_APP = REPO / 'build/screenshots/Code Beige.app'
OUT = REPO / 'Services/Web/site/img'
ENDPOINT = 'http://127.0.0.1:7341/mcp'
SCENES = ['designer', 'inspector', 'preview', 'emulator', 'graphql', 'icons', 'samples']
WIDTH = 1456          # points; the height is the width over the golden ratio (900)
MAX_PIXELS = 2400     # the longest side of a saved shot (plenty for a 2× page column)
# The Preview window keeps its own size. The page draws it at that size, so style.css says how
# wide it is (figure.narrow's --points); a capture of another width says so.
PREVIEW_WIDTH = 720
SAMPLE = 'Star Wars'  # the bundled sample every scene shows
# What is behind the windows while they are captured: the website's desktop (--bg in style.css).
BACKDROP = {'light': 'd6d6d6', 'dark': '262626'}
BACKDROP_SOURCE = pathlib.Path(__file__).resolve().parent / 'screenshots-backdrop.swift'


def fail(message):
    sys.exit('✗ ' + message)


class MCP:
    """Just enough of an MCP client: initialize, then tools/call."""

    def __init__(self):
        self.opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        self.next_id = 0

    def rpc(self, method, params=None, notification=False, timeout=600):
        message = {'jsonrpc': '2.0', 'method': method}
        if not notification:
            self.next_id += 1
            message['id'] = self.next_id
        if params is not None:
            message['params'] = params
        request = urllib.request.Request(ENDPOINT, data=json.dumps(message).encode(), headers={
            'Content-Type': 'application/json', 'Accept': 'application/json, text/event-stream',
            'MCP-Protocol-Version': '2025-06-18'})
        with self.opener.open(request, timeout=timeout) as response:
            body = response.read()
        if notification:
            return None
        value = json.loads(body)
        if 'error' in value:
            raise RuntimeError(str(value['error']))
        return value['result']

    def connect(self, wait=60):
        deadline = time.monotonic() + wait
        while True:
            try:
                self.rpc('initialize', {'protocolVersion': '2025-06-18', 'capabilities': {},
                                        'clientInfo': {'name': 'codebeige-screenshots', 'version': '1'}}, timeout=5)
                break
            except (OSError, urllib.error.URLError):
                if time.monotonic() > deadline:
                    fail("Code Beige's MCP server didn't answer at " + ENDPOINT)
                time.sleep(0.5)
        self.rpc('notifications/initialized', notification=True)

    def image(self, name, path, **arguments):
        """Saves the first image a tool returns."""
        import base64
        result = self.rpc('tools/call', {'name': name, 'arguments': arguments})
        for part in result.get('content', []):
            if part.get('type') == 'image':
                pathlib.Path(path).write_bytes(base64.b64decode(part['data']))
                return True
        return False

    def call(self, name, timeout=600, **arguments):
        result = self.rpc('tools/call', {'name': name, 'arguments': arguments}, timeout=timeout)
        text = ''.join(part.get('text', '') for part in result.get('content', []))
        if result.get('isError'):
            raise RuntimeError(f'{name}: {text}')
        return text


def build():
    print('Building Release…', flush=True)
    count = subprocess.run(['git', '-C', str(REPO), 'rev-list', '--count', 'HEAD'], capture_output=True, text=True).stdout.strip()
    subprocess.run([str(REPO / 'scripts/generate.sh')], check=True, stdout=subprocess.DEVNULL)
    log = REPO / 'build/screenshots-build.log'
    with open(log, 'w') as out:
        done = subprocess.run([
            'xcodebuild', 'build', '-workspace', str(REPO / 'CodeBeige.xcworkspace'), '-scheme', 'CodeBeige',
            '-configuration', 'Release', '-destination', 'generic/platform=macOS', '-derivedDataPath', str(BUILD),
            '-skipMacroValidation', 'DEPLOYMENT_POSTPROCESSING=YES', 'ARCHS=arm64', f'CURRENT_PROJECT_VERSION={count}',
            'CODE_SIGN_IDENTITY=-', 'CODE_SIGNING_REQUIRED=NO', 'CODE_SIGN_ENTITLEMENTS='], stdout=out, stderr=subprocess.STDOUT)
    if done.returncode:
        fail(f'the build failed: {log}')


def signed_copy(app):
    shutil.rmtree(LOCAL_APP, ignore_errors=True)
    LOCAL_APP.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(['ditto', str(app), str(LOCAL_APP)], check=True)
    subprocess.run(['codesign', '--force', '--deep', '--sign', '-', '--options', 'runtime',
                    '--entitlements', str(REPO / 'App/macOS/MacApp.entitlements'), str(LOCAL_APP)],
                   check=True, capture_output=True)
    return LOCAL_APP


def running():
    return subprocess.run(['pgrep', '-f', 'Code Beige.app/Contents/MacOS/Code Beige'], capture_output=True).returncode == 0


def launch(app):
    # Fresh window state, no update checks, no Workspace Setup window, no recent projects in the
    # Projects window, the Preview at 1× (640 × 480 is then 640 points), scroll bars only while
    # scrolling (a Mac with no trackpad, like a VM, otherwise always shows them), and no tint of
    # the wallpaper in the windows. These are arguments, so they hold for this launch only and the
    # app's and the Mac's saved settings stay as they were.
    subprocess.run(['open', '-n', '-F', '-a', str(app), '--args', '-ApplePersistenceIgnoreState', 'YES',
                    '-SUEnableAutomaticChecks', 'NO', '-CodeBeige.setupDismissed', 'YES',
                    '-CodeBeige.projectsHideRecents', 'YES', '-previewScale', '1',
                    '-AppleShowScrollBars', 'WhenScrolling', '-AppleReduceDesktopTinting', 'YES'], check=True)


def quit_app():
    subprocess.run(['osascript', '-e', 'tell application id "com.tozer.codebeige" to quit'], capture_output=True)
    for _ in range(40):
        if not running():
            return
        time.sleep(0.5)
    subprocess.run(['pkill', '-f', 'Code Beige.app/Contents/MacOS/Code Beige'])


def build_backdrop(scratch):
    """The backdrop program, compiled from its source beside this script; None (with a note) when
    that can't be done, and the windows are then captured over the desktop as it is."""
    binary = scratch / 'screenshots-backdrop'
    done = subprocess.run(['xcrun', 'swiftc', '-O', str(BACKDROP_SOURCE), '-o', str(binary)], capture_output=True, text=True)
    if done.returncode:
        print("  ! Couldn't build the backdrop, so the windows are captured over this Mac's own desktop:\n    "
              + (done.stderr.strip().splitlines() or ['no swiftc'])[-1], flush=True)
        return None
    return binary


class Backdrop:
    """The plain colour behind the windows: one program, started again for each appearance."""

    def __init__(self, binary):
        self.binary = binary
        self.process = None

    def show(self, appearance):
        self.hide()
        if self.binary:
            self.process = subprocess.Popen([str(self.binary), BACKDROP.get(appearance, BACKDROP['light'])])
            time.sleep(1)   # until it has drawn, and the windows' glass has it behind them

    def hide(self):
        if self.process:
            self.process.terminate()
            self.process.wait()
            self.process = None


def windows(mcp):
    return json.loads(mcp.call('app_windows', action='list'))['windows']


def wait_for_window(mcp, title, seconds=180):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        found = windows(mcp)
        # An exact id or title first: "Star Wars" is the document, not "Star Wars Preview".
        for window in found:
            if window.get('id') == title or window['title'] == title:
                return window
        for window in found:
            if title.lower() in window['title'].lower():
                return window
        time.sleep(1)
    fail(f'no window titled "{title}" appeared')


def wait_for_document(mcp, seconds=180):
    """The sample's own window. A fresh launch also opens an untitled document, and both have the
    id "document", so this one is told apart by its title; scenes then name it by that title."""
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        for window in windows(mcp):
            if window.get('id') == 'document' and window['title'].startswith(SAMPLE):
                return window['title']
        time.sleep(1)
    fail(f"the {SAMPLE} sample's window didn't open")


def wait_for_preview(mcp, seconds=300):
    """Until the Preview window's build is done (its first one compiles the app natively)."""
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        project = next((p for p in json.loads(mcp.call('codebeige_status'))['projects'] if p['name'] == SAMPLE), {})
        status = project.get('preview')
        if status == 'succeeded':
            time.sleep(2)   # its first frames
            return
        if status == 'failed':
            problem = project.get('sdk', {}).get('problem')
            fail('the preview failed to build' + (': ' + problem if problem else ''))
        time.sleep(2)
    fail('the preview was still building after %d seconds' % seconds)


def capture(mcp, title, name, pngs, size=True):
    """Sizes the window (unless size is False), brings it to the front, lets it draw, and saves it
    with its shadow as pngs/name.png."""
    if size:
        mcp.call('app_windows', action='frame', window=title, width=WIDTH)
    else:
        # Its own size, set again: "frame" is also what makes a window key and frontmost, and a
        # window captured in the background has grey buttons and a smaller shadow.
        frame = wait_for_window(mcp, title, seconds=10)['frame']
        mcp.call('app_windows', action='frame', window=title, width=frame[2], height=frame[3])
    time.sleep(1.5)
    window = wait_for_window(mcp, title, seconds=10)
    points = window['frame'][2]
    png = pngs / f'{name}.png'
    subprocess.run(['screencapture', '-x', '-l', str(window['number']), str(png)], check=True)
    # The capture is the window and its shadow, in pixels: a 2× one is over twice the window's width.
    pixels = int(subprocess.run(['sips', '-g', 'pixelWidth', str(png)], capture_output=True, text=True, check=True).stdout.split()[-1])
    if pixels < 2 * points:
        fail(f'{name} was captured at 1× ({pixels} pixels for a {points}-point window): the display must be 2× (Retina)')
    if name.startswith('preview') and points != PREVIEW_WIDTH:
        print(f"  ! The Preview window is {points} points wide, not {PREVIEW_WIDTH}: set figure.narrow's --points in "
              'Services/Web/site/style.css (and PREVIEW_WIDTH here) to match.', flush=True)
    print(f'  ✓ {name}', flush=True)


def encode(pngs):
    """The site's pictures from a folder of captures: each as WebP, and the light designer as og.png."""
    if not shutil.which('cwebp'):
        fail('cwebp is missing: brew install webp')
    shots = sorted(pngs.glob('*.png'))
    if not shots:
        fail(f'no captures in {pngs}')
    OUT.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as scratch:
        for shot in shots:
            sized = pathlib.Path(scratch) / shot.name
            subprocess.run(['sips', '-Z', str(MAX_PIXELS), str(shot), '--out', str(sized)], check=True, stdout=subprocess.DEVNULL)
            # Lossless WebP: a screenshot is flat colour, fine patterns and faint gradients, which it
            # keeps exactly at a fifth to a half of the PNG's size. Lossy WebP is no smaller on these
            # and turns the gradients in the glass into bands.
            path = OUT / f'{shot.stem}.webp'
            subprocess.run(['cwebp', '-quiet', '-lossless', '-z', '9', str(sized), '-o', str(path)], check=True)
            if shot.stem == 'designer':
                subprocess.run(['sips', '-Z', '1200', str(shot), '--out', str(OUT / 'og.png')], check=True, stdout=subprocess.DEVNULL)
            print(f'  ✓ {path.relative_to(REPO)}', flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--scenes', default=','.join(SCENES), help='comma-separated: ' + ', '.join(SCENES))
    parser.add_argument('--appearances', default='light,dark')
    parser.add_argument('--app', help='an app to use instead of building one')
    parser.add_argument('--no-build', action='store_true', help='use the last build')
    parser.add_argument('--png', metavar='DIR', help="only capture: save each window's PNG in DIR, and leave the site's pictures alone")
    parser.add_argument('--encode', metavar='DIR', help="only encode: make the site's pictures from the PNGs in DIR")
    parser.add_argument('--backdrop', metavar='PROGRAM', help='the backdrop already built (else it is compiled from screenshots-backdrop.swift)')
    args = parser.parse_args()
    if args.encode:
        encode(pathlib.Path(args.encode))
        print('Done.')
        return
    scenes = [s for s in args.scenes.split(',') if s]
    unknown = set(scenes) - set(SCENES)
    if unknown:
        fail('unknown scenes: ' + ', '.join(sorted(unknown)))

    if running():
        fail('Code Beige is running: quit it first (the screenshots need its MCP port)')
    if not args.png and not shutil.which('cwebp'):
        fail('cwebp is missing: brew install webp')
    app = pathlib.Path(args.app) if args.app else BUILT_APP
    if not args.app and not args.no_build:
        build()
    if not app.exists():
        fail(f'no app at {app}')
    if not args.app:
        app = signed_copy(app)

    pngs = pathlib.Path(args.png or tempfile.mkdtemp(prefix='codebeige-shots-png-'))
    pngs.mkdir(parents=True, exist_ok=True)
    projects = pathlib.Path(tempfile.mkdtemp(prefix='codebeige-shots-'))
    backdrop = Backdrop(pathlib.Path(args.backdrop) if args.backdrop else build_backdrop(projects))
    launch(app)
    mcp = MCP()
    try:
        mcp.connect()
        # The app's own copy of the sample, so it's never touched and always fits the app's SDK.
        mcp.call('create_sample_project', directory=str(projects))
        document = wait_for_document(mcp)
        emulator_started = False
        for appearance in args.appearances.split(','):
            print(f'{appearance.capitalize()}:', flush=True)
            mcp.call('app_windows', action='appearance', appearance=appearance)
            backdrop.show(appearance)
            suffix = '' if appearance == 'light' else '-' + appearance
            for scene in scenes:
                if scene == 'designer':
                    mcp.call('show_in_editor', id='mainWindow')
                    capture(mcp, document, 'designer' + suffix, pngs)
                elif scene == 'inspector':
                    mcp.call('show_in_editor', id='reload')
                    capture(mcp, document, 'inspector' + suffix, pngs)
                elif scene == 'graphql':
                    mcp.call('show_in_editor', id='AllFilms')
                    mcp.call('app_windows', action='run-query')
                    time.sleep(4)   # the films, from SWAPI through Code Beige's proxy
                    capture(mcp, document, 'graphql' + suffix, pngs)
                elif scene == 'icons':
                    mcp.call('show_in_editor', id=SAMPLE)
                    capture(mcp, document, 'icons' + suffix, pngs)
                elif scene == 'preview':
                    if not any(w.get('id') == 'preview' for w in windows(mcp)):
                        mcp.call('app_windows', action='open', window='preview')
                    wait_for_window(mcp, 'preview')
                    wait_for_preview(mcp)
                    capture(mcp, 'preview', 'preview' + suffix, pngs, size=False)
                elif scene == 'samples':
                    mcp.call('app_windows', action='open', window='samples')
                    wait_for_window(mcp, 'projects')
                    capture(mcp, 'projects', 'samples' + suffix, pngs)
                elif scene == 'emulator':
                    if not emulator_started:
                        print('  Building the sample and starting the emulator…', flush=True)
                        mcp.call('run', target='emulator', timeout=900)
                        emulator_started = True
                        time.sleep(20)   # the app opens a moment after the Finder
                        # What the emulated Mac shows, to check the app is in front.
                        mcp.image('emulator_screenshot', pngs.parent / 'emulator-screen.png')
                    mcp.call('app_windows', action='open', window='devices')
                    wait_for_window(mcp, 'devices')
                    capture(mcp, 'devices', 'emulator' + suffix, pngs)
    finally:
        quit_app()
        backdrop.hide()
        shutil.rmtree(projects, ignore_errors=True)
    if not args.png:
        encode(pngs)
        shutil.rmtree(pngs, ignore_errors=True)
    print('Done.')


if __name__ == '__main__':
    main()
