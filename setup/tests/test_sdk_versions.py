import json
import pathlib
import sys
import tempfile
import unittest

HERE = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(HERE))
import sdk_versions  # noqa: E402

CASES = json.loads((HERE.parent / 'ClassicSDK/Tests/Version/cases.json').read_text())


def make_sdk(path, version):
    """An SDK folder, with a VERSION file unless version is None."""
    path.mkdir(parents=True, exist_ok=True)
    (path / 'cmake').mkdir(exist_ok=True)
    if version is not None:
        (path / 'VERSION').write_text(version + '\n')
    return path


def make_managed(root, name, version, receipt=True):
    sdk = make_sdk(root / 'sdks' / name, version)
    if receipt:
        (root / 'sdks' / (name + '.json')).write_text('{}')
    return sdk


def make_project(folder, pin=None, name='App.beige'):
    folder.mkdir(parents=True, exist_ok=True)
    document = {'version': 2, 'appInfo': {'name': 'App'}}
    if pin is not None:
        document['sdk'] = pin
    (folder / name).write_text(json.dumps(document))
    return folder


class SDKVersionTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.base = pathlib.Path(self.temp.name)
        self.root = self.base / 'codebeige'
        (self.root / 'sdks').mkdir(parents=True)

    def tearDown(self):
        self.temp.cleanup()

    def manifest(self, default_version):
        return {'sdkRoot': str(make_sdk(self.base / 'default-sdk', default_version))}

    def test_cases_match_shared_table(self):
        for case in CASES['parse']:
            expected = tuple(case['version']) if case['version'] is not None else None
            self.assertEqual(sdk_versions.parse(case['text']), expected, case)
        for case in CASES['compatible']:
            pin, sdk = sdk_versions.parse(case['pin']), sdk_versions.parse(case['sdk'])
            self.assertEqual(sdk_versions.compatible(pin, sdk), case['compatible'], case)

    def test_document_from_cmakelists(self):
        project = make_project(self.base / 'p', name='A.beige')
        make_project(project, name='B.beige')
        (project / 'CMakeLists.txt').write_text('set(CODE_BEIGE_DOCUMENT [=[B.beige]=])\n')
        self.assertEqual(sdk_versions.project_document(project), project / 'B.beige')

    def test_document_single_beige_file(self):
        project = make_project(self.base / 'p', name='A.beige')
        self.assertEqual(sdk_versions.project_document(project), project / 'A.beige')

    def test_two_documents_without_cmake_name_is_unpinned(self):
        project = make_project(self.base / 'p', pin='0.9.0', name='A.beige')
        make_project(project, pin='0.9.0', name='B.beige')
        self.assertIsNone(sdk_versions.project_document(project))
        manifest = self.manifest('0.2.0')
        resolved = sdk_versions.resolve(project, self.root, manifest)
        self.assertEqual(resolved['root'], manifest['sdkRoot'])
        self.assertIsNone(resolved['pin'])

    def test_resolve_unpinned_uses_default(self):
        project = make_project(self.base / 'p')
        manifest = self.manifest('0.2.0')
        make_managed(self.root, '0123456789abcdef', '0.5.0')
        resolved = sdk_versions.resolve(project, self.root, manifest)
        self.assertEqual(resolved['root'], manifest['sdkRoot'])
        self.assertEqual(resolved['version'], (0, 2, 0))
        self.assertIsNone(resolved['pin'])

    def test_resolve_prefers_compatible_default(self):
        project = make_project(self.base / 'p', pin='0.2.0')
        manifest = self.manifest('0.2.4')
        make_managed(self.root, '0123456789abcdef', '0.2.9')
        resolved = sdk_versions.resolve(project, self.root, manifest)
        self.assertEqual(resolved['root'], manifest['sdkRoot'])
        self.assertEqual(resolved['version'], (0, 2, 4))
        self.assertEqual(resolved['pin'], (0, 2, 0))

    def test_resolve_falls_back_to_highest_compatible_managed(self):
        project = make_project(self.base / 'p', pin='0.2.0')
        manifest = self.manifest('0.3.0')
        make_managed(self.root, '1111111111111111', '0.2.1')
        newest = make_managed(self.root, '2222222222222222', '0.2.7')
        resolved = sdk_versions.resolve(project, self.root, manifest)
        self.assertEqual(resolved['root'], str(newest))
        self.assertEqual(resolved['version'], (0, 2, 7))

    def test_managed_without_receipt_ignored(self):
        manifest = self.manifest('0.2.0')
        unfinished = make_managed(self.root, '0123456789abcdef', '0.2.5', receipt=False)
        roots = [entry['root'] for entry in sdk_versions.installed(self.root, manifest)]
        self.assertNotIn(str(unfinished), roots)
        self.assertEqual(roots, [manifest['sdkRoot']])

    def test_missing_version_file_is_0_1_0(self):
        self.assertEqual(sdk_versions.version_of(make_sdk(self.base / 'old', None)), (0, 1, 0))
        manifest = self.manifest('0.2.0')
        old = make_managed(self.root, '0123456789abcdef', None)
        entries = {entry['root']: entry for entry in sdk_versions.installed(self.root, manifest)}
        self.assertEqual(entries[str(old)]['version'], (0, 1, 0))
        self.assertFalse(entries[str(old)]['default'])
        self.assertTrue(entries[manifest['sdkRoot']]['default'])

    def test_no_compatible_sdk_message(self):
        project = make_project(self.base / 'p', pin='0.2.0')
        manifest = self.manifest('0.3.0')
        make_managed(self.root, '0123456789abcdef', None)
        make_managed(self.root, '1111111111111111', None)  # listed once
        with self.assertRaises(sdk_versions.SDKResolutionError) as raised:
            sdk_versions.resolve(project, self.root, manifest)
        message = str(raised.exception)
        self.assertEqual(
            message,
            'This project needs Classic SDK 0.2 (its document says "sdk": "0.2.0"), and none installed fits: '
            '0.3.0 (default), 0.1.0. In Code Beige, Project › General › Classic SDK › Use 0.3.0 moves it to the '
            'installed SDK.')

    def test_newer_pin_than_installed_message(self):
        project = make_project(self.base / 'p', pin='0.3.0')
        with self.assertRaises(sdk_versions.SDKResolutionError) as raised:
            sdk_versions.resolve(project, self.root, self.manifest('0.2.0'))
        self.assertEqual(
            str(raised.exception),
            'This project needs Classic SDK 0.3 (its document says "sdk": "0.3.0"), and none installed fits: '
            '0.2.0 (default). It needs a newer Code Beige, one with Classic SDK 0.3.')

    def test_invalid_pin_message(self):
        project = make_project(self.base / 'p', pin='latest')
        with self.assertRaises(sdk_versions.SDKResolutionError) as raised:
            sdk_versions.resolve(project, self.root, self.manifest('0.2.0'))
        self.assertEqual(str(raised.exception), 'The document\'s "sdk" is "latest"; it should be a version like "0.2.0".')


if __name__ == '__main__':
    unittest.main()
