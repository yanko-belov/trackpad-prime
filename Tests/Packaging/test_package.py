"""Offline release checks using a temporary bundle, never the installed app."""

from pathlib import Path
import plistlib
import sys
import tempfile
import unittest
from zipfile import BadZipFile, ZipFile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'scripts'))
from verify_package import check_archive, check_metadata


class MetadataTests(unittest.TestCase):
    def setUp(self):
        self.source = plistlib.loads((ROOT / 'Resources/Info.plist').read_bytes())

    def test_future_version_needs_no_verifier_edit(self):
        future = dict(self.source, CFBundleShortVersionString='10.2.3', CFBundleVersion='108')
        check_metadata(future.copy(), future)

    def test_stale_version_or_build_fails(self):
        for key in ('CFBundleShortVersionString', 'CFBundleVersion'):
            with self.subTest(key=key), self.assertRaisesRegex(ValueError, key):
                check_metadata(dict(self.source, **{key: '999999'}), self.source)

    def test_invalid_source_and_bundle_fail_even_when_they_match(self):
        for key, value in (
            ('CFBundleShortVersionString', '1.0-beta'),
            ('CFBundleShortVersionString', '1..0'),
            ('CFBundleShortVersionString', '9999999.1'),
            ('CFBundleVersion', ''),
            ('CFBundleVersion', 42),
            ('CFBundleIdentifier', 'wrong.identifier'),
        ):
            with self.subTest(key=key, value=value), self.assertRaisesRegex(ValueError, key):
                invalid = dict(self.source, **{key: value})
                check_metadata(invalid, invalid)


class ArchiveTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.archive = Path(folder.name) / 'Trackpad-Prime.zip'
        self.app = Path(folder.name) / 'Trackpad Prime.app'
        self.binary = self.app / 'Contents/MacOS/TrackpadPrime'
        self.binary.parent.mkdir(parents=True)
        self.binary.write_bytes(b'original')
        self.binary.chmod(0o755)
        with ZipFile(self.archive, 'w') as package:
            package.write(self.binary, self.binary.relative_to(self.app.parent))
            package.writestr('__MACOSX/Trackpad Prime.app/._Contents', b'metadata')

    def test_accepts_matching_files_and_ditto_metadata(self):
        check_archive(self.app, self.archive)

    def test_rejects_stale_binary_even_at_the_same_length(self):
        self.binary.write_bytes(b'modified')
        with self.assertRaisesRegex(ValueError, 'contents differ'):
            check_archive(self.app, self.archive)

    def test_rejects_missing_file(self):
        (self.app / 'Contents/Info.plist').write_bytes(b'new')
        with self.assertRaisesRegex(ValueError, 'missing from ZIP'):
            check_archive(self.app, self.archive)

    def test_rejects_extra_file(self):
        with ZipFile(self.archive, 'a') as package:
            package.writestr('extra', b'unexpected')
        with self.assertRaisesRegex(ValueError, 'unexpected'):
            check_archive(self.app, self.archive)

    def test_rejects_duplicate_file(self):
        with ZipFile(self.archive, 'a') as package, self.assertWarns(UserWarning):
            package.write(self.binary, self.binary.relative_to(self.app.parent))
        with self.assertRaisesRegex(ValueError, 'duplicate'):
            check_archive(self.app, self.archive)

    def test_rejects_lost_executable_bit(self):
        self.binary.chmod(0o644)
        with ZipFile(self.archive, 'w') as package:
            package.write(self.binary, self.binary.relative_to(self.app.parent))
        self.binary.chmod(0o755)
        with self.assertRaisesRegex(ValueError, 'executable bits'):
            check_archive(self.app, self.archive)

    def test_rejects_corrupt_zip(self):
        self.archive.write_bytes(b'incomplete')
        with self.assertRaises(BadZipFile):
            check_archive(self.app, self.archive)


if __name__ == '__main__':
    unittest.main()
