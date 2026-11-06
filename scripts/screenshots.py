#!/usr/bin/env python3
"""Takes the website's screenshots of Code Beige: every feature, in light and dark, each window
the same golden-ratio size, with the Mac's own window shadow.

It builds Release (no development-only UI), launches it with fresh window state, opens a scratch
copy of the Star Wars sample, and walks each scene through the app's MCP server: `app_windows`
opens and sizes windows and switches light and dark, `show_in_editor` picks what each shows. Each
window is captured with `screencapture -l` into Services/Web/site/img as WebP (scene.webp,
scene-dark.webp), and the light designer also as og.png, the picture in link previews.
Then it quits the app. Code Beige must not already be running: both would want MCP's port.

  python3 scripts/screenshots.py                          every scene, light and dark
  python3 scripts/screenshots.py --scenes designer,icons --appearances dark
  python3 scripts/screenshots.py --no-build               use the last build
  python3 scripts/screenshots.py --app "/Applications/Code Beige.app"

The terminal needs Screen Recording permission (System Settings › Privacy & Security), or the
captures come out empty. The emulator scene builds the sample and boots the Code Beige emulator,
so it needs Workspace Setup done; leave it out with --scenes when that isn't so.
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
    # Fresh window state, no update checks, and no recent projects in the Projects window.
    subprocess.run(['open', '-n', '-F', '-a', str(app), '--args', '-ApplePersistenceIgnoreState', 'YES',
                    '-SUEnableAutomaticChecks', 'NO', '-CodeBeige.projectsHideRecents', 'YES'], check=True)


def quit_app():
    subprocess.run(['osascript', '-e', 'tell application id "com.tozer.codebeige" to quit'], capture_output=True)
    for _ in range(40):
        if not running():
            return
        time.sleep(0.5)
    subprocess.run(['pkill', '-f', 'Code Beige.app/Contents/MacOS/Code Beige'])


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


def wait_for_preview(mcp, seconds=300):
    """Until the Preview window's build is done (its first one compiles the app natively)."""
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        status = json.loads(mcp.call('codebeige_status'))['projects'][0].get('preview')
        if status == 'succeeded':
            time.sleep(2)   # its first frames
            return
        if status == 'failed':
            fail('the preview failed to build')
        time.sleep(2)
    fail('the preview was still building after %d seconds' % seconds)


def capture(mcp, title, name, size=True):
    """Sizes the window (unless size is False), lets it draw, and saves it with its shadow."""
    if size:
        mcp.call('app_windows', action='frame', window=title, width=WIDTH)
    time.sleep(1.5)
    window = wait_for_window(mcp, title, seconds=10)
    png = LOCAL_APP.parent / f'{name}.png'
    subprocess.run(['screencapture', '-x', '-l', str(window['number']), str(png)], check=True)
    subprocess.run(['sips', '-Z', str(MAX_PIXELS), str(png)], check=True, stdout=subprocess.DEVNULL)
    # WebP keeps the shadow's transparency at a fifth of the PNG's size; quality 92 keeps text crisp.
    path = OUT / f'{name}.webp'
    subprocess.run(['cwebp', '-quiet', '-q', '92', '-alpha_q', '100', str(png), '-o', str(path)], check=True)
    if name == 'designer':
        subprocess.run(['sips', '-Z', '1200', str(png), '--out', str(OUT / 'og.png')], check=True, stdout=subprocess.DEVNULL)
    png.unlink()
    print(f'  ✓ {path.relative_to(REPO)}', flush=True)


def scratch_sample():
    """A copy of the Star Wars sample to open, so the repository's own is never touched."""
    folder = pathlib.Path(tempfile.mkdtemp(prefix='codebeige-shots-')) / 'Star Wars'
    shutil.copytree(REPO / 'Samples/StarWars', folder, ignore=shutil.ignore_patterns('build-*'))
    return folder / 'Star Wars.beige'


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--scenes', default=','.join(SCENES), help='comma-separated: ' + ', '.join(SCENES))
    parser.add_argument('--appearances', default='light,dark')
    parser.add_argument('--app', help='an app to use instead of building one')
    parser.add_argument('--no-build', action='store_true', help='use the last build')
    args = parser.parse_args()
    scenes = [s for s in args.scenes.split(',') if s]
    unknown = set(scenes) - set(SCENES)
    if unknown:
        fail('unknown scenes: ' + ', '.join(sorted(unknown)))

    if running():
        fail('Code Beige is running: quit it first (the screenshots need its MCP port)')
    if not shutil.which('cwebp'):
        fail('cwebp is missing: brew install webp')
    app = pathlib.Path(args.app) if args.app else BUILT_APP
    if not args.app and not args.no_build:
        build()
    if not app.exists():
        fail(f'no app at {app}')
    if not args.app:
        app = signed_copy(app)

    OUT.mkdir(parents=True, exist_ok=True)
    document = scratch_sample()
    launch(app)
    mcp = MCP()
    try:
        mcp.connect()
        mcp.call('open_project', path=str(document))
        wait_for_window(mcp, 'document')
        emulator_started = False
        for appearance in args.appearances.split(','):
            print(f'{appearance.capitalize()}:', flush=True)
            mcp.call('app_windows', action='appearance', appearance=appearance)
            suffix = '' if appearance == 'light' else '-' + appearance
            for scene in scenes:
                if scene == 'designer':
                    mcp.call('show_in_editor', id='mainWindow')
                    capture(mcp, 'document', 'designer' + suffix)
                elif scene == 'inspector':
                    mcp.call('show_in_editor', id='reload')
                    capture(mcp, 'document', 'inspector' + suffix)
                elif scene == 'graphql':
                    mcp.call('show_in_editor', id='AllFilms')
                    mcp.call('app_windows', action='run-query')
                    time.sleep(4)   # the films, from SWAPI through Code Beige's proxy
                    capture(mcp, 'document', 'graphql' + suffix)
                elif scene == 'icons':
                    mcp.call('show_in_editor', id='Star Wars')
                    capture(mcp, 'document', 'icons' + suffix)
                elif scene == 'preview':
                    if not any(w.get('id') == 'preview' for w in windows(mcp)):
                        mcp.call('app_windows', action='open', window='preview')
                    wait_for_window(mcp, 'preview')
                    wait_for_preview(mcp)
                    capture(mcp, 'preview', 'preview' + suffix, size=False)
                elif scene == 'samples':
                    mcp.call('app_windows', action='open', window='samples')
                    wait_for_window(mcp, 'projects')
                    capture(mcp, 'projects', 'samples' + suffix)
                elif scene == 'emulator':
                    if not emulator_started:
                        print('  Building the sample and starting the emulator…', flush=True)
                        mcp.call('run', target='emulator', timeout=900)
                        emulator_started = True
                        time.sleep(20)   # the app opens a moment after the Finder
                        # What the emulated Mac shows, to check the app is in front.
                        mcp.image('emulator_screenshot', LOCAL_APP.parent / 'emulator-screen.png')
                    mcp.call('app_windows', action='open', window='devices')
                    wait_for_window(mcp, 'devices')
                    capture(mcp, 'devices', 'emulator' + suffix)
    finally:
        quit_app()
        shutil.rmtree(document.parent.parent, ignore_errors=True)
    print('Done.')


if __name__ == '__main__':
    main()
