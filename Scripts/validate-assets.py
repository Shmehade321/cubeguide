#!/usr/bin/env python3
"""Production asset inventory gate; decoding/listening/bundle checks are additional gates."""
import json
import pathlib
import sys

REQUIRED = (
    {f'A{number:02}' for number in range(1, 9)}
    | {f'E{number:02}' for number in range(1, 4)}
    | {'N00'}
)
OPTIONAL = {f'N{number:02}' for number in range(1, 31)}


def validate(manifest, root, required=REQUIRED, optional=OPTIONAL):
    errors, seen = [], set()
    root = root.resolve()
    allowed = set(required) | set(optional)
    for asset in manifest.get('assets', []):
        identifier = asset.get('id')
        if identifier in seen or identifier not in allowed:
            errors.append(f'Duplicate or unknown asset ID: {identifier}')
        seen.add(identifier)
        for field in ('path', 'source'):
            value = asset.get(field)
            if not isinstance(value, str) or not value:
                errors.append(f'{identifier}: missing {field}')
                continue
            path = (root / value).resolve()
            if not path.is_relative_to(root) or not path.is_file() or path.stat().st_size == 0:
                errors.append(f'{identifier}: missing, empty or out-of-root {field}: {value}')
    errors += [f'Missing asset: {identifier}' for identifier in sorted(set(required) - seen)]
    return errors


if __name__ == '__main__':
    root = pathlib.Path(__file__).resolve().parents[1]
    errors = validate(json.loads((root / 'TestPlans/assets.json').read_text()), root)
    if errors:
        sys.exit('\n'.join(errors))
    print('Asset files and source records present; codec, bundle and human QA require separate evidence.')
