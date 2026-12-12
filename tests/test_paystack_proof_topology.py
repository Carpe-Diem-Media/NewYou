"""Regression checks for the required isolated Paystack proof lanes."""

from pathlib import Path
import os
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from tools import exunit_ci


class PaystackProofTopologyTests(unittest.TestCase):
    def test_success_marker_cannot_override_nonzero_launcher_exit(self):
        original_popen = subprocess.Popen

        def launcher(_argv, **options):
            return original_popen([sys.executable, '-c',
                                   "print('WELL226_SCENARIO verify_worker_exit 1'); raise SystemExit(42)"],
                                  **options)

        with TemporaryDirectory() as root, patch.object(exunit_ci, 'candidate', return_value={}), \
                patch.object(exunit_ci.subprocess, 'Popen', side_effect=launcher):
            directory = Path(root) / 'evidence'
            with self.assertRaisesRegex(ValueError, 'Paystack proof launcher exited with status 42'):
                exunit_ci.capture_paystack(directory, 'worker')
            self.assertEqual(list(directory.iterdir()), [])

    def test_successful_launcher_with_complete_marker_writes_evidence(self):
        original_popen = subprocess.Popen

        def launcher(_argv, **options):
            return original_popen([sys.executable, '-c',
                                   "print('WELL226_SCENARIO verify_worker_exit 1')"], **options)

        env = {'RUNNER_NAME': 'synthetic', 'CI_TEST_DATABASE_ID': 'allocation',
               'CI_TEST_CACHE_RESULT': 'cold'}
        with TemporaryDirectory() as root, patch.object(exunit_ci, 'candidate', return_value={}), \
                patch.dict(os.environ, env), patch.object(exunit_ci.subprocess, 'Popen', side_effect=launcher):
            directory = Path(root) / 'evidence'
            exunit_ci.capture_paystack(directory, 'worker')
            self.assertEqual({path.name for path in directory.iterdir()}, {'job.json', 'scenarios.json'})

    def test_zero_exit_without_scenario_cannot_write_evidence(self):
        original_popen = subprocess.Popen

        def launcher(_argv, **options):
            return original_popen([sys.executable, '-c', 'pass'], **options)

        with TemporaryDirectory() as root, patch.object(exunit_ci, 'candidate', return_value={}), \
                patch.object(exunit_ci.subprocess, 'Popen', side_effect=launcher):
            directory = Path(root) / 'evidence'
            with self.assertRaisesRegex(ValueError, 'wrong scenario evidence'):
                exunit_ci.capture_paystack(directory, 'worker')
            self.assertEqual(list(directory.iterdir()), [])

    def test_invalid_selector_is_rejected_before_database_access(self):
        env = dict(os.environ, GITHUB_ACTIONS='true', P815_JOB_DATABASE='marker',
                   TEST_DATABASE_HOST='127.0.0.1', TEST_DATABASE_PORT='55433')
        result = subprocess.run(['bash', 'test/proof/well190_dev_checkout.sh', '--ci', 'invalid'],
                                env=env, capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Invalid DEV proof group', result.stderr)

    def test_evidence_rejects_missing_duplicate_unexpected_and_failed_scenarios(self):
        verify = getattr(exunit_ci, 'verify_paystack_scenarios', lambda *_: False)
        expected = {'worker': ['verify_worker_exit']}
        self.assertTrue(verify(expected, {'worker': ['verify_worker_exit']}))
        for observed in ({}, {'worker': []}, {'worker': ['verify_worker_exit'] * 2},
                         {'worker': ['other']}, {'worker': ['verify_worker_exit'], 'extra': []}):
            with self.subTest(observed=observed), self.assertRaises(ValueError):
                verify(expected, observed)
        with self.assertRaises(ValueError):
            verify({'fast': ['first', 'second']}, {'fast': ['second', 'first']})

    def test_required_proofs_have_independent_blocking_lanes(self):
        workflow = Path('.github/workflows/application-ci.yml').read_text()
        for job in ('Paystack fast proof', 'Paystack worker recovery',
                    'Paystack PostgreSQL recovery', 'Paystack unexpected Repo recovery', 'DEV environment exclusion',
                    'PROD environment exclusion'):
            with self.subTest(job=job):
                self.assertIn('name: ' + job, workflow)

    def test_original_proof_inventory_is_complete(self):
        self.assertEqual(exunit_ci.PAYSTACK_SCENARIOS, {
            'fast': ['diagnostic_migration', 'exhausted', 'legacy', 'webhook_commit_failure',
                     'webhook_first', 'concurrent_confirmation', 'restart_recovery',
                     'temporary_verify_failures', 'shared_verify_cooldown',
                     'provider_identity_and_schema', 'failure_evidence', 'initialize_failure',
                     'initialize_write_failure'],
            'worker': ['verify_worker_exit'],
            'postgres': ['unattended_recovery'],
            'repo-exit': ['unexpected_repo_exit'],
        })


if __name__ == '__main__':
    unittest.main()
