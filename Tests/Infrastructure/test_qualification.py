import hashlib
import importlib.util
import json
import pathlib
import tempfile
import unittest

spec = importlib.util.spec_from_file_location(
    'qualification', pathlib.Path(__file__).resolve().parents[2] / 'Scripts/check-qualification.py')
qualification = importlib.util.module_from_spec(spec)
spec.loader.exec_module(qualification)


class QualificationTests(unittest.TestCase):
    def artifact(self, root, kind='test-summary', name='proof.json', **overrides):
        payload = {
            'schemaVersion': 1, 'kind': kind, 'commit': 'current', 'result': 'passed',
            'generatedBy': 'fixture-runner', 'executedAt': '2026-09-21T12:00:00Z',
        }
        payload.update(overrides)
        path = root / name
        path.write_text(json.dumps(payload))
        return {'kind': kind, 'path': name,
                'sha256': hashlib.sha256(path.read_bytes()).hexdigest()}

    def row(self, evidence, **overrides):
        row = {'requirementID': 'R01', 'commit': 'current', 'result': 'passed',
               'evidence': [evidence]}
        row.update(overrides)
        return row

    def test_missing_stale_failed_duplicate_or_legacy_evidence_is_rejected(self):
        with tempfile.TemporaryDirectory() as value:
            root = pathlib.Path(value)
            artifact = self.artifact(root)
            valid = self.row(artifact)
            cases = [[], [dict(valid, commit='old')], [dict(valid, result='notRun')],
                     [valid, valid], [{'requirementID': 'R01', 'commit': 'current',
                                      'result': 'passed', 'evidencePaths': ['proof.json']}]]
            for rows in cases:
                with self.subTest(rows=rows):
                    self.assertTrue(qualification.validate(rows, {'R01'}, 'current', root))

    def test_wrong_kind_checksum_or_artifact_commit_is_rejected(self):
        with tempfile.TemporaryDirectory() as value:
            root = pathlib.Path(value)
            artifact = self.artifact(root)
            cases = [dict(artifact, kind='manual-signoff'), dict(artifact, sha256='0' * 64),
                     self.artifact(root, commit='old')]
            for evidence in cases:
                with self.subTest(evidence=evidence):
                    self.assertTrue(
                        qualification.validate([self.row(evidence)], {'R01'}, 'current', root))

    def test_structured_current_checksummed_evidence_passes(self):
        with tempfile.TemporaryDirectory() as value:
            root = pathlib.Path(value)
            artifact = self.artifact(root)
            self.assertEqual(
                qualification.validate([self.row(artifact)], {'R01'}, 'current', root), [])

    def test_device_and_media_reports_require_real_signoff_metadata(self):
        with tempfile.TemporaryDirectory() as value:
            root = pathlib.Path(value)
            camera = self.artifact(root, kind='camera-report')
            self.assertTrue(qualification.validate_artifact(
                camera, 'R02', 'current', root, {'camera-report'}))
            camera = self.artifact(
                root, kind='camera-report',
                device={'physical': True, 'model': 'iPhone 16 Pro',
                        'osVersion': '18.5', 'build': '22F76'})
            self.assertFalse(qualification.validate_artifact(
                camera, 'R02', 'current', root, {'camera-report'}))
            media = self.artifact(root, kind='media-report')
            self.assertTrue(qualification.validate_artifact(
                media, 'R17', 'current', root, {'media-report'}))

    def test_recognized_supplemental_evidence_does_not_invalidate_required_kind(self):
        with tempfile.TemporaryDirectory() as value:
            root = pathlib.Path(value)
            required = self.artifact(root, name='summary.json')
            supplemental = self.artifact(root, kind='privacy-report', name='privacy.json')
            row = self.row(required)
            row['evidence'].append(supplemental)
            self.assertEqual(
                qualification.validate([row], {'R01'}, 'current', root), [])

    def test_ledger_may_be_committed_after_the_source_it_qualifies(self):
        rows = [{'requirementID': 'R01', 'commit': 'source'}]
        evidence_only = lambda commit: ['docs/evidence/release.json', 'docs/evidence/r01.json']
        self.assertEqual(
            qualification.candidate_commit(rows, 'head', evidence_only), ('source', []))
        self.assertEqual(
            qualification.candidate_commit(
                [{'requirementID': 'R01', 'commit': 'head'}], 'head', lambda commit: None),
            ('head', []))

    def test_source_changes_or_unrelated_history_after_the_candidate_are_rejected(self):
        rows = [{'requirementID': 'R01', 'commit': 'source'}]
        cases = [
            lambda commit: ['docs/evidence/release.json', 'cubeguide/ContentView.swift'],
            lambda commit: None,
        ]
        for changed in cases:
            with self.subTest(changed=changed):
                commit, errors = qualification.candidate_commit(rows, 'head', changed)
                self.assertIsNone(commit)
                self.assertTrue(errors)
        mixed = [{'requirementID': 'R01', 'commit': 'a'}, {'requirementID': 'R02', 'commit': 'b'}]
        self.assertTrue(qualification.candidate_commit(mixed, 'head', lambda commit: [])[1])

    def test_git_changed_paths_cannot_hide_a_moved_source_file(self):
        import subprocess
        with tempfile.TemporaryDirectory() as value:
            root = pathlib.Path(value)
            git = lambda *args: subprocess.run(['git', '-c', 'user.name=t', '-c', 'user.email=t@t',
                                                *args], cwd=root, check=True, capture_output=True)
            git('init', '-q')
            (root / 'Source.swift').write_text('let value = 1\n')
            git('add', '.'); git('commit', '-qm', 'source')
            source = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=root, text=True).strip()
            (root / 'docs/evidence').mkdir(parents=True)
            git('mv', 'Source.swift', 'docs/evidence/Source.swift')
            (root / 'docs/evidence/device report.json').write_text('{}')
            git('add', '.'); git('commit', '-qm', 'move')
            head = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=root, text=True).strip()
            changed = qualification.changed_paths(root, source)
            self.assertIn('Source.swift', changed)
            self.assertIn('docs/evidence/device report.json', changed)
            commit, errors = qualification.candidate_commit(
                [{'requirementID': 'R01', 'commit': source}], head,
                lambda commit: qualification.changed_paths(root, commit))
            self.assertIsNone(commit)
            self.assertIn('Source.swift', errors[0])

    def test_archive_step_requires_every_release_row_except_the_archive_evidence(self):
        required = qualification.required_requirements('release-pre-archive')
        self.assertEqual(required, {f'R{i:02}' for i in range(1, 19)})
        self.assertEqual(
            qualification.required_requirements('release'), {f'R{i:02}' for i in range(1, 21)})

    def test_release_requirement_kinds_match_specification(self):
        self.assertEqual(qualification.RELEASE_KINDS['R09'], {'mutation-report'})
        self.assertIn('test-summary', qualification.RELEASE_KINDS['R14'])
        self.assertEqual(qualification.RELEASE_KINDS['R15'], {'visual-report'})
        self.assertEqual(
            qualification.RELEASE_KINDS['R18'], {'lifecycle-report', 'privacy-report'})
        with tempfile.TemporaryDirectory() as value:
            root = pathlib.Path(value)
            lifecycle = self.artifact(
                root, kind='lifecycle-report', name='lifecycle.json',
                device={'physical': True, 'model': 'iPhone 16 Pro',
                        'osVersion': '18.5', 'build': '22F76'})
            privacy = self.artifact(root, kind='privacy-report', name='privacy.json')
            # Either artifact alone fails R18; both together pass.
            self.assertTrue(qualification.validate(
                [self.row(lifecycle, requirementID='R18')], {'R18'}, 'current', root))
            self.assertTrue(qualification.validate(
                [self.row(privacy, requirementID='R18')], {'R18'}, 'current', root))
            both = self.row(lifecycle, requirementID='R18')
            both['evidence'].append(privacy)
            self.assertEqual(qualification.validate([both], {'R18'}, 'current', root), [])


if __name__ == '__main__':
    unittest.main()
