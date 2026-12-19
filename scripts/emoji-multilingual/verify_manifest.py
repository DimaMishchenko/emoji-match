import argparse
import json
import sys
from pathlib import Path

from finalize_manifest import CURRENT, implementation_files, verify_implementation, verify_pinned_resources

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'emoji-models'))
from contracts import descriptors


def main():
    argparse.ArgumentParser(description='Verify packaged E5 resources and current implementation').parse_args()
    files = verify_pinned_resources()
    actual = implementation_files()
    verify_implementation(json.loads(CURRENT.read_text()), actual)
    descriptors()
    print(f"Verified {len(files) - 1} resources, their pinned manifest, and {len(actual)} implementation files")


if __name__ == '__main__':
    main()
