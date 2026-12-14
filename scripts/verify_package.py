"""Check the app's metadata, icon resources and the ZIP produced by ditto."""

import argparse
from pathlib import Path
import plistlib
import re
import stat
from zipfile import BadZipFile, ZipFile


def require(condition, message):
    if not condition:
        raise ValueError(message)


def check_metadata(bundle, source):
    identity = {
        'CFBundleIdentifier': 'local.trackline.app',
        'CFBundleName': 'Trackpad Prime',
        'CFBundleDisplayName': 'Trackpad Prime',
        'CFBundleExecutable': 'TrackpadPrime',
        'CFBundleIconFile': 'AppIcon',
    }
    for key, value in identity.items():
        require(bundle.get(key) == value, f'{key} must be {value}')

    # Match the numeric releases accepted by TrackpadPrimeCore.AppVersion.
    for key, pattern in (
        ('CFBundleShortVersionString', r'[0-9]{1,6}(?:\.[0-9]{1,6}){0,3}'),
        ('CFBundleVersion', r'[0-9]+(?:\.[0-9]+){0,2}'),
    ):
        value = bundle.get(key)
        require(isinstance(value, str) and re.fullmatch(pattern, value), f'invalid {key}')
        require(value == source.get(key), f'{key} differs from Resources/Info.plist')
    require(bundle == source, 'packaged Info.plist differs from Resources/Info.plist')


def check_bundle(app, source_plist):
    bundle = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
    check_metadata(bundle, plistlib.loads(source_plist.read_bytes()))

    resources = app / 'Contents/Resources'
    icon = (resources / (bundle['CFBundleIconFile'] + '.icns')).read_bytes()
    require(len(icon) > 8 and icon[:4] == b'icns' and int.from_bytes(icon[4:8], 'big') == len(icon),
            'selected app icon must have a valid ICNS header')
    artwork = (resources / 'AppIconArtwork.png').read_bytes()
    require(len(artwork) > 33 and artwork.startswith(b'\x89PNG\r\n\x1a\n'),
            'AppIconArtwork.png must be a nonempty PNG')
    print(f"PASS: bundle identity, version {bundle['CFBundleShortVersionString']} "
          f"(build {bundle['CFBundleVersion']}), and selected app icon resources")


def check_archive(app, archive):
    # Compare in place. Never extract or execute code from the ZIP.
    expected = {p.relative_to(app.parent).as_posix(): p for p in app.rglob('*') if p.is_file()}
    with ZipFile(archive) as package:
        for entry in package.infolist():
            name = entry.filename
            # ditto --sequesterRsrc stores Finder metadata outside the app.
            if entry.is_dir() or name.startswith('__MACOSX/'):
                continue
            require(name in expected, f'unexpected or duplicate ZIP entry: {name}')
            path = expected.pop(name)
            mode = entry.external_attr >> 16
            require(stat.S_ISREG(mode), f'not a regular file in ZIP: {name}')
            info = path.stat()
            require(mode & 0o111 == info.st_mode & 0o111, f'executable bits differ in ZIP: {name}')
            require(entry.file_size == info.st_size and package.read(entry) == path.read_bytes(),
                    f'ZIP contents differ from bundle: {name}')
    require(not expected, 'missing from ZIP: ' + ', '.join(sorted(expected)))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('app', type=Path)
    parser.add_argument('source_plist', type=Path)
    parser.add_argument('--archive', type=Path)
    args = parser.parse_args()
    try:
        check_bundle(args.app, args.source_plist)
        if args.archive:
            check_archive(args.app, args.archive)
            print('PASS: ZIP file contents and executable bits match the app bundle')
    except (OSError, ValueError, BadZipFile, plistlib.InvalidFileException) as error:
        raise SystemExit(f'Package validation failed: {error}')
