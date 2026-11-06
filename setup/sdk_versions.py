"""Which installed Classic SDK builds a project.

A project's document pins the SDK version it works with ("sdk": "0.2.0"). The
candidates are the environment's SDK (managed, or a developer checkout) and every
managed SDK setup has installed, each in <root>/sdks/<16 hex> beside its receipt.
The rules match the SDK's own (cmake/ClassicVersion.cmake) and Code Beige's
SDKResolver; all three are tested against ClassicSDK/Tests/Version/cases.json.
"""
import json
import pathlib
import re
from brand import APP_NAME, DOCUMENT_EXTENSION

UNVERSIONED = (0, 1, 0)  # an SDK from before VERSION existed
_VERSION = re.compile(r'^([0-9]+)\.([0-9]+)(?:\.([0-9]+))?$')
_DOCUMENT = re.compile(r'CODE_BEIGE_DOCUMENT \[=\[(.+?)\]=\]')
_MANAGED = re.compile(r'^[0-9a-f]{16}$')


class SDKResolutionError(Exception):
    pass


def parse(text):
    """(major, minor, patch) for "x.y.z" or "x.y", else None."""
    match = _VERSION.match(text) if isinstance(text, str) else None
    if not match:
        return None
    return int(match.group(1)), int(match.group(2)), int(match.group(3) or 0)


def compatible(pin, sdk):
    """Whether SDK version `sdk` satisfies `pin` (Cargo's caret rule)."""
    if pin is None or sdk is None or sdk[0] != pin[0]:
        return False
    if pin[0] == 0:
        return sdk[1] == pin[1] and sdk[2] >= pin[2]
    return (sdk[1], sdk[2]) >= (pin[1], pin[2])


def text(version):
    return '%d.%d.%d' % version


def _line(version):
    return '0.%d' % version[1] if version[0] == 0 else str(version[0])


def version_of(sdk_root):
    try:
        return parse(pathlib.Path(sdk_root, 'VERSION').read_text().strip()) or UNVERSIONED
    except OSError:
        return UNVERSIONED


def project_document(project):
    """The document a project pins with: the one its CMakeLists names, else its only one."""
    project = pathlib.Path(project)
    try:
        named = _DOCUMENT.search((project / 'CMakeLists.txt').read_text(errors='replace'))
    except OSError:
        named = None
    if named and (project / named.group(1)).is_file():
        return project / named.group(1)
    documents = sorted(project.glob('*.' + DOCUMENT_EXTENSION))
    return documents[0] if len(documents) == 1 else None


def _pin_text(project):
    document = project_document(project)
    if document is None:
        return None
    try:
        value = json.loads(document.read_text()).get('sdk')
    except (OSError, ValueError, AttributeError):
        return None  # a document that won't load doesn't pin anything
    return value if value is None else str(value)


def installed(root, manifest):
    """Every SDK this installation can build with, the environment's own first."""
    default = pathlib.Path(manifest['sdkRoot'])
    entries = [{'root': str(default), 'version': version_of(default), 'default': True}]
    seen = {default.resolve()}
    sdks = pathlib.Path(root) / 'sdks'
    if sdks.is_dir():
        for folder in sorted(sdks.iterdir()):
            if not (_MANAGED.match(folder.name) and folder.is_dir() and (sdks / (folder.name + '.json')).is_file()):
                continue
            if folder.resolve() in seen:
                continue
            seen.add(folder.resolve())
            entries.append({'root': str(folder), 'version': version_of(folder), 'default': False})
    entries[1:] = sorted(entries[1:], key=lambda entry: entry['version'], reverse=True)
    return entries


def resolve(project, root, manifest):
    """{'root', 'version', 'pin'} for the SDK that builds `project`, or SDKResolutionError."""
    pin_text = _pin_text(project)
    candidates = installed(root, manifest)
    default = candidates[0]
    if pin_text is None:
        return {'root': default['root'], 'version': default['version'], 'pin': None}
    pin = parse(pin_text)
    if pin is None:
        raise SDKResolutionError('The document\'s "sdk" is "%s"; it should be a version like "0.2.0".' % pin_text)
    if compatible(pin, default['version']):
        chosen = default
    else:
        fitting = [entry for entry in candidates[1:] if compatible(pin, entry['version'])]
        if not fitting:
            # Each version once: setup may have kept several folders of one.
            listed, seen = [], set()
            for entry in candidates:
                if entry['version'] not in seen:
                    seen.add(entry['version'])
                    listed.append(text(entry['version']) + (' (default)' if entry['default'] else ''))
            versions = ', '.join(listed)
            needs = 'This project needs Classic SDK %s (its document says "sdk": "%s"), and none installed fits: %s. ' % (
                _line(pin), pin_text, versions)
            if default['version'] < pin:
                # Newer than this Code Beige's SDK: never suggest moving the project back.
                raise SDKResolutionError(needs + 'It needs a newer %s, one with Classic SDK %s.' % (APP_NAME, _line(pin)))
            raise SDKResolutionError(needs + 'In ' + APP_NAME + ', Project › General › Classic SDK › Use %s moves it to the '
                                     'installed SDK.' % text(default['version']))
        chosen = max(fitting, key=lambda entry: entry['version'])
    return {'root': chosen['root'], 'version': chosen['version'], 'pin': pin}
