import importlib.util
import json
import pathlib
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('uninstaller', pathlib.Path(__file__).resolve().parents[1] / 'uninstall.py')
uninstaller = importlib.util.module_from_spec(spec)
spec.loader.exec_module(uninstaller)


class UninstallTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.base = pathlib.Path(self.temporary.name).resolve()
        self.root = self.base / 'workspace'
        self.root.mkdir()
        (self.root / 'installation.json').write_text(json.dumps({'owner': 'codebeige-agent-setup'}))

    def test_plan_does_not_remove_anything(self):
        (self.root / 'sample').mkdir()
        review = uninstaller.plan(self.root)
        self.assertIn(str(self.root / 'sample'), review['remove'])
        self.assertTrue((self.root / 'sample').exists())

    def test_removes_owned_data_preserves_external_and_unknown(self):
        external = self.base / 'developer-sdk'
        external.mkdir()
        (external / 'edits').write_text('mine')
        (self.root / 'environment.json').write_text(json.dumps({'sdkMode': 'localCheckout', 'sdkRoot': str(external)}))
        (self.root / 'sample').mkdir()
        (self.root / 'shared').mkdir()
        (self.root / 'my-files').mkdir()
        # Nested symlinks must never cause deletion outside the installation.
        (self.root / 'sample' / 'link').symlink_to(external, target_is_directory=True)
        uninstaller.uninstall(self.root)
        self.assertEqual((external / 'edits').read_text(), 'mine')
        self.assertTrue((self.root / 'my-files').exists())
        self.assertFalse((self.root / 'sample').exists())
        self.assertFalse((self.root / 'shared').exists())

    def test_refuses_unowned_or_symlinked_root(self):
        (self.root / 'installation.json').write_text('{"owner":"someone-else"}')
        with self.assertRaises(ValueError):
            uninstaller.plan(self.root)
        link = self.base / 'link'
        link.symlink_to(self.root, target_is_directory=True)
        with self.assertRaises(ValueError):
            uninstaller.plan(link)

    def test_refuses_developer_sdk_inside_removal_tree(self):
        (self.root / 'sdks').mkdir()
        (self.root / 'environment.json').write_text(json.dumps({'sdkRoot': str(self.root / 'sdks/dev')}))
        with self.assertRaisesRegex(ValueError, 'developer SDK'):
            uninstaller.plan(self.root)

    def test_does_not_uninstall_preexisting_or_shared_brew_packages(self):
        (self.root / 'dependencies.json').write_text(json.dumps({'brew': '/brew', 'installed': ['cmake', 'sdl2']}))
        def output(args, **kwargs):
            if 'list' in args: return 'cmake\nsdl2\nother-app\n'
            return 'other-app\n' if args[-1] == 'sdl2' else ''
        with patch.object(uninstaller.subprocess, 'check_output', side_effect=output), patch.object(uninstaller.subprocess, 'run') as run:
            uninstaller.uninstall(self.root, remove_dependencies=True)
        run.assert_called_once_with(['/brew', 'uninstall', '--formula', 'cmake'], check=True)

    def test_default_uninstall_never_touches_brew(self):
        (self.root / 'dependencies.json').write_text(json.dumps({'brew': '/brew', 'installed': ['cmake']}))
        with patch.object(uninstaller.subprocess, 'run') as run:
            uninstaller.uninstall(self.root)
        run.assert_not_called()

    def test_running_owned_emulator_blocks_removal(self):
        (self.root / 'machine').mkdir()
        record = {'pid': 123, 'executable': '/owned/BasiliskII', 'preferences': '/owned/prefs'}
        (self.root / 'machine/process.json').write_text(json.dumps(record))
        with patch.object(uninstaller.subprocess, 'run') as run:
            run.return_value.stdout = '/owned/BasiliskII --config /owned/prefs'
            with self.assertRaisesRegex(ValueError, 'still running'):
                uninstaller.uninstall(self.root)
        self.assertTrue((self.root / 'installation.json').exists())
