"""Track current implementation provenance separately from the immutable E5 archive."""
import argparse
import json
from pathlib import Path

from resources import DESCRIPTOR, SOURCE, digest, inventory, require, validate_descriptor

ROOT = Path(__file__).resolve().parents[2]
CURRENT = Path(__file__).with_name('implementation-files.json')


def implementation_files():
    paths = [
        *ROOT.glob('apps/EmojiMatch/AppSources/Search/EmojiMultilingual*.swift'),
        *ROOT.glob('apps/EmojiMatch/Feature/EmojiMatchTests/EmojiMultilingual*.swift'),
        *ROOT.glob('scripts/emoji-multilingual/*.py'),
        *ROOT.glob('scripts/emoji-multilingual/*.swift'),
        *ROOT.glob('scripts/emoji-multilingual/*.sh'),
        *ROOT.glob('scripts/emoji-models/*.py'),
        ROOT / 'scripts/emoji-multilingual/requirements.txt',
        ROOT / 'apps/EmojiMatch/AppSources/Search/EmojiSearchInput.swift',
        ROOT / 'apps/EmojiMatch/AppSources/Search/EmojiModelResourceValidation.swift',
        ROOT / 'apps/EmojiMatch/AppSources/Search/EmojiModelInference.swift',
    ]
    return {path.relative_to(ROOT).as_posix(): digest(path) for path in sorted(paths)}


def verify_pinned_resources():
    descriptor = json.loads(DESCRIPTOR.read_text())
    validate_descriptor(descriptor)
    revision, files = inventory(SOURCE)
    require(revision == descriptor['modelRevision'] and files == descriptor['files'],
            'Resource inventory does not match the download descriptor')
    return files


def verify_implementation(expected, current):
    require(expected.keys() == current.keys(), 'Implementation file inventory changed')
    for name, value in current.items():
        require(value == expected[name], f'Implementation file changed: {name}')


def main():
    parser = argparse.ArgumentParser(description='Refresh source hashes without changing the shipped archive')
    parser.add_argument('--export', action='store_true',
                        help='Also stamp a newly exported model manifest before packaging')
    args = parser.parse_args()
    current = implementation_files()
    if args.export:
        inventory(SOURCE)
        path = SOURCE / 'multilingual-manifest.json'
        manifest = json.loads(path.read_text())
        manifest['implementationFiles'] = current
        path.write_text(json.dumps(manifest, indent=2) + '\n')
    else:
        verify_pinned_resources()
    CURRENT.write_text(json.dumps(current, indent=2) + '\n')
    print(f'Refreshed {len(current)} implementation hashes')


if __name__ == '__main__':
    main()
