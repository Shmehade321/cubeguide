"""V14/V17: absent, empty or escaping production assets cannot pass release lint."""
import importlib.util
import pathlib
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location('assets', ROOT / 'Scripts/validate-assets.py')
assets = importlib.util.module_from_spec(spec)
spec.loader.exec_module(assets)

class AssetTests(unittest.TestCase):
    def test_missing_inventory(self):
        with tempfile.TemporaryDirectory() as root:
            self.assertTrue(assets.validate({'assets': []}, pathlib.Path(root), {'N01'}))

    def test_missing_empty_and_outside_files(self):
        with tempfile.TemporaryDirectory() as root:
            root = pathlib.Path(root)
            (root / 'empty.m4a').touch()
            for path in ['missing.m4a', 'empty.m4a', '../outside.m4a']:
                with self.subTest(path=path):
                    self.assertTrue(assets.validate({'assets': [{'id':'N01', 'path':path, 'source':'rights.md'}]}, root, {'N01'}))

    def test_complete_nonempty_inventory(self):
        with tempfile.TemporaryDirectory() as root:
            root = pathlib.Path(root)
            (root / 'tone.m4a').write_bytes(b'fixture bytes; codec checking is a separate media gate')
            (root / 'rights.md').write_text('Fixture rights record')
            self.assertEqual(assets.validate({'assets':[{'id':'E01','path':'tone.m4a','source':'rights.md'}]},root,{'E01'}), [])

    def test_duplicate_id_rejected(self):
        with tempfile.TemporaryDirectory() as root:
            self.assertTrue(assets.validate({'assets':[{'id':'N01'},{'id':'N01'}]}, pathlib.Path(root), {'N01'}))

    def test_optional_narration_override_is_allowed_and_validated(self):
        with tempfile.TemporaryDirectory() as root:
            root = pathlib.Path(root)
            (root / 'phrases.json').write_text('{"N01":"Turn front"}')
            (root / 'N01.m4a').write_bytes(b'audio')
            (root / 'rights.md').write_text('Rights')
            manifest = {'assets': [
                {'id': 'N00', 'path': 'phrases.json', 'source': 'rights.md'},
                {'id': 'N01', 'path': 'N01.m4a', 'source': 'rights.md'},
            ]}
            self.assertEqual(assets.validate(manifest, root, {'N00'}, {'N01'}), [])
            self.assertTrue(assets.validate(
                {'assets': [{'id': 'N00', 'path': 'phrases.json', 'source': 'rights.md'},
                            {'id': 'N01', 'path': 'missing.m4a', 'source': 'rights.md'}]},
                root, {'N00'}, {'N01'}))

    def test_repository_asset_manifest_passes(self):
        import json
        manifest = json.loads((ROOT / 'TestPlans/assets.json').read_text())
        self.assertEqual(assets.validate(manifest, ROOT), [])
