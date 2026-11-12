#!/usr/bin/env python3
"""Package the current SDK sources and installer, with checksums and provenance."""
import argparse
import gzip
import hashlib
import io
import json
import pathlib
import posixpath
import re
import shutil
import subprocess
import tarfile

HERE = pathlib.Path(__file__).resolve().parent


def git(sdk, *args):
    return subprocess.run(['git', '-C', str(sdk), *args], check=True, capture_output=True,
                          text=True).stdout.strip()


# The SDK paths a bundle includes: the reusable SDK, its version and changes, and
# original notices. Not unrelated legacy apps or build output; these names are the
# SDK CMake API's source dependencies.
SDK_ROOTS = ['CMakeLists.txt', 'VERSION', 'CHANGELOG.md', 'README.md', 'LICENSE', 'THIRD-PARTY.md', 'AGENTS.md',
             'GOTCHAS.md', 'cmake', 'Runtime',
             'Apps/ClassicUI', 'Apps/ComposableArchitecture', 'Apps/Networking',
             'Apps/JSONCodable', 'Apps/GraphQL', 'Apps/Emoji', 'Apps/Preferences', 'Apps/Threading',
             'Apps/yoga/yoga', 'Apps/yoga/LICENSE', 'Apps/yoga/LICENSE-examples',
             'Packages', 'Link', 'Extensions',
             'Tools/classicui2rez.swift', 'Tools/check-preview.py', 'Tools/set-bundle-bit.py',
             'Tools/analyze-68k-binary.py', 'Preview', 'Tests/ToolboxShim', 'Tests/Snapshot']


def tracked_files(repo, roots):
    """The files under `roots` that the repository tracks: never build folders or
    local leftovers in a checkout (Beige Link's build-beige-* folders, say)."""
    tracked = set(git(repo, 'ls-files', '-z', '--', *roots).split('\0')) - {''}
    return [repo / name for name in sorted(tracked) if (repo / name).is_file()]


def copy_samples(repo, destination):
    """The repository's Samples as git has them staged: no builds, nothing left
    untracked, and no edits nobody has added (Code Beige rewrites a sample's
    Generated files when it opens one)."""
    samples = repo / 'Samples'
    for source in tracked_files(repo, ['Samples']):
        target = destination / source.relative_to(samples)
        target.parent.mkdir(parents=True, exist_ok=True)
        staged = subprocess.run(['git', '-C', str(repo), 'show', ':' + str(source.relative_to(repo))],
                                check=True, capture_output=True).stdout
        target.write_bytes(staged)
        shutil.copymode(source, target)


# A file path in a CMake file: ending in a source, script or CMake extension.
CMAKE_PATH = re.compile(r'[A-Za-z0-9_./+${}-]+\.(?:c|cc|cpp|h|hpp|m|mm|swift|py|cmake|in|r|json|txt)\b')


def missing_cmake_sources(sdk, files):
    """The SDK's files that its own CMake names but `files` (what the bundle includes) leaves
    out. CMake rejects a target whose source is missing even when nothing builds it, so one
    left out breaks every build with the bundled SDK."""
    included = {str(p.relative_to(sdk)) for p in files}
    tracked = set(git(sdk, 'ls-files', '-z').split('\0')) - {''}
    missing = set()
    for name in sorted(included):
        if not (name.endswith('CMakeLists.txt') or name.endswith('.cmake')):
            continue
        base = posixpath.dirname(name)
        # Comments can mention files a build never reads.
        text = '\n'.join(re.split(r'(?:^|\s)#', line, maxsplit=1)[0]
                         for line in (sdk / name).read_text(errors='replace').splitlines())
        for token in CMAKE_PATH.findall(text):
            # Relative to the CMake file; a path through any other variable can't be followed.
            for prefix in ('${CMAKE_CURRENT_LIST_DIR}/', '${CMAKE_CURRENT_SOURCE_DIR}/'):
                if token.startswith(prefix):
                    token = token[len(prefix):]
            if '${' in token:
                continue
            for candidate in (posixpath.normpath(posixpath.join(base, token)), posixpath.normpath(token)):
                if candidate in tracked and candidate not in included:
                    missing.add(candidate)
    return sorted(missing)


def source_baseline(sdk, files):
    # Provenance is the SDK repository's own commit; a dirty tree could not be reproduced.
    if git(sdk, 'status', '--porcelain'):
        raise SystemExit('Commit or stash the SDK checkout first; bundles record its exact revision')
    remote = git(sdk, 'remote', 'get-url', 'origin')
    repository = remote.removesuffix('.git').replace('git@github.com:', '').replace('https://github.com/', '')
    return {'repository': repository, 'revision': git(sdk, 'rev-parse', 'HEAD'), 'files': len(files)}


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def pack(destination, entries):
    # Stable metadata makes the bundle content-addressable across repeated builds.
    with destination.open('wb') as output, gzip.GzipFile(fileobj=output, mode='wb', mtime=0, filename='') as gz:
        with tarfile.open(fileobj=gz, mode='w') as tar:
            for name, source in sorted(entries):
                info = tarfile.TarInfo(name)
                content = source.read_bytes()
                info.size = len(content)
                info.mode = 0o755 if source.suffix == '.sh' else 0o644
                tar.addfile(info, io.BytesIO(content))


def build(sdk, output):
    if output.exists():
        raise SystemExit('Choose a new output directory; existing bundles are never replaced')
    if not (sdk / 'cmake/ClassicApplications.cmake').is_file():
        raise SystemExit('SDK must expose the ClassicApplications CMake API')
    output.mkdir(parents=True)
    files = tracked_files(sdk, SDK_ROOTS)
    missing = missing_cmake_sources(sdk, files)
    if missing:
        raise SystemExit("The SDK's CMake names files the bundle would leave out (add them to SDK_ROOTS): " + ', '.join(missing))
    if any(p.is_symlink() for p in files):
        raise SystemExit('SDK source snapshot must not contain symlinks')
    pack(output / 'classic-sdk.tar.gz', [('sdk/' + str(p.relative_to(sdk)), p) for p in files])
    for name in ['setup.py', 'setup.sh', 'build-tools.sh', 'macemu-isolation.patch', 'automation.py', 'hfs.py', 'uninstall.py', 'project.py', 'sdk_versions.py', 'brand.py', 'project.sh', 'AGENT-PROMPT.txt', 'README.md']:
        shutil.copy2(HERE / name, output / name)
    shutil.copytree(HERE / 'sample', output / 'sample')
    copy_samples(HERE.parent, output / 'samples')
    (output / 'Resources').mkdir()
    font = HERE.parent / 'Package/BeigeKit/Sources/ClassicRendering/Resources/ChicagoFLF.ttf'
    shutil.copy2(font, output / 'Resources/ChicagoFLF.ttf')
    profile = json.loads((HERE / 'profile.json').read_text())
    profile['sdkArchiveSHA256'] = sha(output / 'classic-sdk.tar.gz')
    profile['sdkSourceBaseline'] = source_baseline(sdk, files)
    profile['sdkSnapshotFiles'] = {str(p.relative_to(sdk)): sha(p) for p in sorted(files)}
    profile['fontSource'] = 'Chicago: Package/BeigeKit/Sources/ClassicRendering/Resources/ChicagoFLF.ttf'
    (output / 'profile.json').write_text(json.dumps(profile, indent=2) + '\n')
    paths = sorted(p for p in output.rglob('*') if p.is_file())
    (output / 'SHA256SUMS').write_text(''.join(sha(p) + '  ' + str(p.relative_to(output)) + '\n' for p in paths))
    archive = output.with_suffix('.tar.gz')
    pack(archive, [(output.name + '/' + str(p.relative_to(output)), p) for p in output.rglob('*') if p.is_file()])
    print(str(archive))
    print('SHA256 ' + sha(archive))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--sdk', type=pathlib.Path, required=True)
    parser.add_argument('--output', type=pathlib.Path, required=True)
    args = parser.parse_args()
    build(args.sdk.resolve(), args.output.resolve())
