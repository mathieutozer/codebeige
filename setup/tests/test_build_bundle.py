import importlib.util
import pathlib
import subprocess
import tempfile
import unittest

HERE = pathlib.Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('build_bundle', HERE / 'build-bundle.py')
bundle = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bundle)


def repository(files, untracked=()):
    """A git repository with `files` added (not committed) and `untracked` beside them."""
    root = pathlib.Path(tempfile.mkdtemp())
    subprocess.run(['git', 'init', '-q', str(root)], check=True)
    for name in list(files) + list(untracked):
        path = root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(name)
    subprocess.run(['git', '-C', str(root), 'add', '--', *files], check=True)
    return root


class BuildBundleTests(unittest.TestCase):
    def test_sdk_files_include_version_and_changelog(self):
        sdk = repository(['VERSION', 'CHANGELOG.md', 'CMakeLists.txt', 'cmake/ClassicVersion.cmake',
                          'Extensions/Classic Emoji/CMakeLists.txt'],
                         untracked=['build-beige-debug/leftover'])
        names = {str(p.relative_to(sdk)) for p in bundle.tracked_files(sdk, bundle.SDK_ROOTS)}
        self.assertIn('VERSION', names)
        self.assertIn('CHANGELOG.md', names)
        self.assertIn('Extensions/Classic Emoji/CMakeLists.txt', names)  # a sample in the catalog
        self.assertNotIn('build-beige-debug/leftover', names)

    def test_samples_copy_tracked_files_only(self):
        repo = repository(['Samples/Gallery/Gallery.beige', 'Samples/Gallery/main.cpp'],
                          untracked=['Samples/Gallery/build-beige-debug/Gallery.APPL',
                                     'Samples/Gallery/Generated/Wiring.cpp'])
        destination = pathlib.Path(tempfile.mkdtemp()) / 'samples'
        bundle.copy_samples(repo, destination)
        copied = sorted(str(p.relative_to(destination)) for p in destination.rglob('*') if p.is_file())
        self.assertEqual(copied, ['Gallery/Gallery.beige', 'Gallery/main.cpp'])

    def test_samples_copy_staged_content_not_unstaged_edits(self):
        repo = repository(['Samples/Gallery/Generated/Gallery.r'])
        (repo / 'Samples/Gallery/Generated/Gallery.r').write_text('edited, not staged')
        destination = pathlib.Path(tempfile.mkdtemp()) / 'samples'
        bundle.copy_samples(repo, destination)
        self.assertEqual((destination / 'Gallery/Generated/Gallery.r').read_text(), 'Samples/Gallery/Generated/Gallery.r')


if __name__ == '__main__':
    unittest.main()
