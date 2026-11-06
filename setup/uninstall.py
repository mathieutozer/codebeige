#!/usr/bin/env python3
"""Review or remove an installer-owned Code Beige environment. Never removes external SDKs or disks."""
import argparse
import fcntl
import json
import os
import pathlib
import shutil
import subprocess
import sys
from brand import APP_NAME, WORKSPACE_NAME

OWNED = {'sources', 'builds', 'downloads', 'sdks', 'sample', 'shared', 'machine', 'logs',
         'environment.json', 'report.json', 'retro68-build.json', 'macemu-build.json',
         'sample-running.png', 'launch-failure.png', 'preview.png', 'dependencies.json',
         'installation.json'}


def plan(root):
    root = pathlib.Path(root).expanduser()
    if root.is_symlink() or root.resolve() == pathlib.Path.home() or len(root.resolve().parts) < 4:
        raise ValueError('Refusing an unsafe installation root')
    root = root.resolve()
    receipt = json.loads((root / 'installation.json').read_text())
    if receipt.get('owner') != 'codebeige-agent-setup':
        raise ValueError('No ' + APP_NAME + ' installation ownership receipt; nothing will be removed')
    remove = sorted((p for p in root.iterdir() if p.name in OWNED), key=lambda p: (p.name == 'installation.json', p.name == 'dependencies.json', p.name))
    manifest = root / 'environment.json'
    if manifest.exists():
        config = json.loads(manifest.read_text())
        if config.get('sdkMode') != 'managed':
            sdk = pathlib.Path(config['sdkRoot']).resolve()
            if any(sdk == p.resolve() or p.resolve() in sdk.parents for p in remove):
                raise ValueError('Move your developer SDK outside the installation root before uninstalling')
    process = root / 'machine/process.json'
    if process.exists():
        record = json.loads(process.read_text())
        command = subprocess.run(['ps', '-p', str(int(record['pid'])), '-o', 'command='],
                                 capture_output=True, text=True).stdout
        if record['executable'] in command and record['preferences'] in command:
            raise ValueError('Close the ' + APP_NAME + ' setup emulator before uninstalling; it is still running')
    deps = root / 'dependencies.json'
    dependencies = json.loads(deps.read_text()) if deps.exists() else {}
    return {'root': str(root), 'remove': [str(p) for p in remove],
            'preserve': [str(p) for p in root.iterdir() if p.name not in OWNED | {'setup.lock'}],
            'dependencies': dependencies.get('installed', []), 'brew': dependencies.get('brew'),
            'note': 'Removes edits in the managed SDK and sample, and private emulator disk changes. '
                    'External SDK checkouts, original ROM/disks, pre-existing Homebrew packages, '
                    'Homebrew itself and Apple developer tools are preserved.'}


def uninstall(root, remove_dependencies=False):
    # Revalidate while holding the same lock as setup. Never recursively delete an unowned root.
    root = pathlib.Path(root).expanduser()
    if not root.is_dir() or root.is_symlink():
        raise ValueError('Installation root is missing or is a symlink')
    with (root / 'setup.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        review = plan(root)
        if remove_dependencies and review['dependencies']:
            brew = review['brew']
            installed = set(subprocess.check_output([brew, 'list', '--formula', '-1'], text=True).splitlines())
            candidates = set(review['dependencies']) & installed
            protected = set()
            # Protect packages used by ANY remaining formula, even through transitive dependencies.
            for formula in candidates:
                users = set(subprocess.check_output([brew, 'uses', '--installed', '--recursive', formula],
                                                   text=True).split())
                if users - candidates:
                    protected.add(formula)
            removable = sorted(candidates - protected)
            if removable:
                subprocess.run([brew, 'uninstall', '--formula', *removable], check=True)
            print('Shared Homebrew packages preserved: ' + ', '.join(sorted(protected)), flush=True)
        for name in review['remove']:
            path = pathlib.Path(name)
            if path.is_symlink() or path.is_file():
                path.unlink()
            elif path.is_dir():
                shutil.rmtree(path)
        print('Removed ' + APP_NAME + ' environment. External SDKs and original disks were preserved.', flush=True)
    (root / 'setup.lock').unlink(missing_ok=True)
    if not any(root.iterdir()):
        root.rmdir()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=pathlib.Path, default=pathlib.Path.home() / WORKSPACE_NAME)
    parser.add_argument('--confirm-root', help='Exact absolute installation path; omit for a read-only plan')
    parser.add_argument('--remove-dependencies', action='store_true', help='Remove recorded new Homebrew formulas unless shared')
    args = parser.parse_args()
    try:
        review = plan(args.root)
        if args.confirm_root is None:
            print(json.dumps(review, indent=2))
        elif args.confirm_root != review['root']:
            raise ValueError('Confirmation must match the exact installation root')
        else:
            uninstall(args.root, args.remove_dependencies)
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        print(str(error), file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
