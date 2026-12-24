import argparse
import hashlib
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DESCRIPTOR_SHA256 = 'c27e62acb4473c6de09b681c345d6528a8fc0025ace974024b1949e77950b73b'
LEXICAL_SHA256 = 'fdd260e968d5878511e453a346869c3f66df65298c7efb84e62658f9c4455f2a'


def require(condition, message):
    if not condition:
        raise ValueError(message)


def encode_rows(rows):
    return (json.dumps(rows, ensure_ascii=False, indent=2) + '\n').encode('utf-8')


def descriptor_row(identifier, name, tokens):
    return {'id': identifier, 'text': name + '. Keywords: ' + ', '.join(dict.fromkeys(tokens)) + '.'}


def descriptor_bytes():
    catalog = json.loads((ROOT / 'Sources/Emojis/Resources/emojis.json').read_text())
    english = json.loads((ROOT / 'Sources/Emojis/Resources/localizations/en.json').read_text())['entries']
    lexical, shipped = [], []
    for entry in catalog:
        identifier = entry['id']
        localized = english[identifier]
        row = descriptor_row(identifier, localized['name'], localized['searchTokens'])
        lexical.append(row)
        # Both exported indexes predate selector-insensitive CLDR lookup. All selector
        # sequences except the hash and asterisk keycaps used Unicode fallback words.
        if '-FE0F' in identifier and identifier not in {'0023-FE0F-20E3', '002A-FE0F-20E3'}:
            name = entry['fallbackName']
            row = descriptor_row(identifier, name, re.findall(r'[^\W_]+', name) + [name])
        shipped.append(row)
    require(len(shipped) == 1932, 'Unexpected model catalog size')
    require(hashlib.sha256(encode_rows(lexical)).hexdigest() == LEXICAL_SHA256,
            'English lexical data changed; review search and model input contracts')
    data = encode_rows(shipped)
    require(hashlib.sha256(data).hexdigest() == DESCRIPTOR_SHA256,
            'Export descriptors changed; shipped indices require coordinated regeneration')
    return data


def descriptors():
    return json.loads(descriptor_bytes())


def snapshot_argument(description):
    parser = argparse.ArgumentParser(description=description)
    parser.add_argument('--snapshot', type=Path, required=True, help='Local Hugging Face snapshot at the revision recorded in the packaged manifest')
    return parser


def checked_snapshot(path, manifest):
    path = path.resolve()
    require(path.is_dir(), f'Snapshot not found: {path}')
    for name, expected in manifest['sourceFiles'].items():
        require(hashlib.sha256((path / name).read_bytes()).hexdigest() == expected,
                f'Snapshot differs from pinned revision: {name}')
    return path


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description='Verify current catalog descriptors match both shipped model contracts')
    parser.parse_args()
    rows = descriptors()
    catalog = json.loads((ROOT / 'Sources/Emojis/Resources/emojis.json').read_text())
    expected_catalog = [{'id': row['id'], 'value': row['value']} for row in catalog]
    for directory, prefix, manifest_name in [('MiniLM', '', 'manifest.json'), ('Multilingual', 'multilingual-', 'multilingual-manifest.json')]:
        resources = ROOT / 'apps/MojiMoji' / ('Resources' if directory == 'MiniLM' else 'ModelResources') / directory
        manifest = json.loads((resources / manifest_name).read_text())
        if directory == 'MiniLM':
            for name, expected in manifest['files'].items():
                require(hashlib.sha256((resources / name).read_bytes()).hexdigest() == expected,
                        f'MiniLM resource changed: {name}')
            print(f"Verified {len(manifest['files'])} bundled MiniLM files")
        require(manifest['descriptorSHA256'] == DESCRIPTOR_SHA256, f'{directory} descriptor mismatch')
        require(manifest['count'] == len(rows) and manifest['dimensions'] == 384,
                f'{directory} dimensions changed')
        require(json.loads((resources / (prefix + 'catalog.json')).read_text()) == expected_catalog,
                f'{directory} catalog order changed')
        require((resources / (prefix + 'index.f32')).stat().st_size == len(rows) * 384 * 4,
                f'{directory} index size mismatch')
    print(f'Verified {len(rows)} canonical descriptors, SHA256 {DESCRIPTOR_SHA256}; both catalog orders and index dimensions match')
