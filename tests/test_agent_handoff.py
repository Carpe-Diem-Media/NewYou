"""Deterministic handoff proofs. No network, OCR subscription, or database calls."""
import copy
import importlib.util
import json
import os
from pathlib import Path
import signal
import stat
import subprocess
import tempfile
import unittest
from contextlib import contextmanager, nullcontext
from types import SimpleNamespace
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[1] / '.agents/skills/code-change-verification/scripts/handoff.py'
SPEC = importlib.util.spec_from_file_location('agent_handoff', SCRIPT) if SCRIPT.exists() else None
if SPEC:
    gate = importlib.util.module_from_spec(SPEC)
    SPEC.loader.exec_module(gate)
else:
    gate = None

HEAD, BASE, MERGE = 'a' * 40, 'b' * 40, 'c' * 40
BINDING = dict(head=HEAD, base=BASE, merge_base=MERGE, tree='d' * 40)
PR = dict(number=232, state='open', html_url='https://github.com/Carpe-Diem-Media/NewYou/pull/232',
          head=dict(sha=HEAD, ref='feature/well-17-primary-email-change', repo=dict(full_name='Carpe-Diem-Media/NewYou')),
          base=dict(sha=BASE, ref='main', repo=dict(full_name='Carpe-Diem-Media/NewYou')))
PREVIEW = dict(files=[dict(path='.agents/skills/code-change-verification/scripts/handoff.py', will_review=True),
                      dict(path='assets/page.heex', will_review=False, exclude_reason='unsupported_ext')],
               total_files=2, reviewable_count=1, excluded_count=1)
FOUNDATION_JOBS = ('Route CI lanes', 'Foundation Smoke', 'Foundation Integrity')
APPLICATION_JOBS = ('Application CI / Discover application tests',
                    'Application CI / Static application checks',
                    *(f'Application CI / {name}' for name in ('DEV environment exclusion',
                       'PROD environment exclusion', 'Integrated workload proof', 'Studio committed-state proof', 'Paystack fast proof',
                       'Paystack worker recovery', 'Paystack PostgreSQL recovery', 'Paystack unexpected Repo recovery')),
                    *(f'Application CI / Test shard {n}' for n in range(1, 9)),
                    'Application CI / Verify application coverage')
DEEP_JOB = 'Application CI / mix check.deep'
HEX_JOB = 'Hex security audit / Fresh Hex advisory and retirement audit'


def ci_evidence(*jobs):
    return dict(head=HEAD, base=BASE, premerge_main=BASE, reviewed_head=HEAD,
                candidate_parents=[BASE, HEAD],
                jobs=[dict(name=name, status='completed', conclusion='success') for name in jobs])


def result():
    item = dict(item_id='file-1', path='.agents/skills/code-change-verification/scripts/handoff.py', fingerprint='digest')
    return dict(status='complete', session_id='session-1', comments=[],
                summary=dict(files_reviewed=1, comments=0, total_tokens=1200),
                tool_calls=dict(failure=0),
                manifest=dict(schema_version='ocr.run-manifest/v1', operation='review',
                              run_id='session-1', terminal_state='complete',
                              input=dict(mode='range', resolved_base=MERGE, resolved_head=HEAD,
                                         exact_range=f'{MERGE}..{HEAD}'),
                              execution=dict(provider='chatgpt', model='gpt-6-luna', configured_concurrency=1),
                              coverage=dict(selected=[item], completed=[copy.deepcopy(item)], reused=[], failed=[], waived=[],
                                            excluded=[dict(item_id='file-2', path='assets/page.heex', exclude_reason='unsupported_ext')])))


class HandoffTests(unittest.TestCase):
    def setUp(self):
        self.assertIsNotNone(gate, 'the local handoff gate is not implemented')

        # Existing tests isolate the handoff from local asset/tool availability.
        self.serial_tailwind = self.enterContext(patch.object(
            gate.local_verification, 'supports_serial_tailwind', return_value=False))
        # Existing handoff tests mock command/receipt behavior. Keep their
        # actual descriptor in an isolated directory and test the journal
        # protocol independently in test_full_verification_lease.
        scratch = self.enterContext(tempfile.TemporaryDirectory())
        self.enterContext(patch.object(gate.parallel_admission, 'state_directory', return_value=Path(scratch)/'state'))
        @contextmanager
        def lease_fixture(*_args, **_kwargs):
            with gate.parallel_admission.exclusive() as fd:
                yield SimpleNamespace(fd=fd, begin=lambda *_a, **_k: None,
                                      complete=lambda **_k: None, expect_success=lambda: None,
                                      environment=lambda **_k: dict(os.environ), record_launch=lambda *_a: None)
        self.enterContext(patch.object(gate.full_verification_lease, 'acquire', side_effect=lease_fixture))
        self.enterContext(patch.object(gate.full_verification_lease, 'require_ordinary_shared'))

    def test_serial_tailwind_preflight_first_and_fail_closed(self):
        self.serial_tailwind.return_value = True
        for fail in (False, True):
            with self.subTest(fail=fail), tempfile.TemporaryDirectory() as dirname:
                root = Path(dirname)
                test = root / 'test/new_you/local_config_test.exs'
                test.parent.mkdir(parents=True)
                test.touch()
                state = root / 'state.json'
                state.write_text(json.dumps(dict(binding=BINDING, local=[dict(exit_code=0)])))
                events = []

                def asset(argv, **options):
                    self.assertEqual(argv[1:], ['-m', 'tools.local_verification', 'prepare-serial-tailwind'])
                    self.assertFalse(state.exists())
                    events.append('prepare')
                    options['stdout'].write('synthetic asset evidence\n')
                    return SimpleNamespace(returncode=1 if fail else 0)

                def run(argv, output, **options):
                    self.assertEqual(argv[:4], ['bash', 'tools/disposable_test.sh', '55434', '--handoff-id'])
                    events.append(argv[7])
                    output.write(f'Result: 2 passed\nDisposable TEST cleaned: {argv[4]} 55434 {argv[4]*2}\n')
                    return 0

                with patch.object(gate, 'ROOT', root), patch.object(gate, 'worktree', return_value=(BINDING, [])), \
                     patch.object(gate, 'verify_base'), patch.object(gate, 'run_disposable', side_effect=run), \
                     patch.object(gate, 'run_owned', side_effect=asset), patch('builtins.print'):
                    focused = 'mise exec -- devcore-project run test -- mix test test/new_you/local_config_test.exs:12'
                    if fail:
                        with self.assertRaisesRegex(gate.GateError, 'no tests started'):
                            gate.local(state, BINDING, ['mix.exs'], [focused], disposable_port=55434)
                        self.assertFalse(state.exists())
                        self.assertEqual(events, ['prepare'])
                    else:
                        receipt = gate.local(state, BINDING, ['mix.exs'], [focused], disposable_port=55434)
                        self.assertEqual(events, ['prepare', 'test', 'check', 'check.deep'])
                        self.assertEqual(receipt['serial_tailwind']['exit_code'], 0)
                        self.assertTrue(receipt['serial_tailwind']['log'].endswith('/serial-tailwind.log'))
                        self.assertEqual(len(receipt['local']), 3)
                        gate.require_local(receipt, BINDING)

    def test_insecure_existing_evidence_directory_stops_before_writes(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            artifacts = root/'evidence'
            artifacts.mkdir(mode=0o755)
            artifacts.chmod(0o755)
            original = json.dumps(dict(binding=BINDING, local=[dict(exit_code=0)]))
            (artifacts/'state.json').write_text(original)
            def command(*args, **kwargs):
                return str(root if '--show-toplevel' in args else artifacts)
            with patch('sys.argv', ['handoff', 'preview']), \
                 patch.dict('os.environ', {'CI':'false', 'GITHUB_ACTIONS':'false'}), \
                 patch.object(gate, 'worktree', return_value=(BINDING, [])), \
                 patch.object(gate, 'command', side_effect=command), \
                 patch.object(gate, 'prepare_preview', return_value={}) as preview, patch('sys.stderr'):
                self.assertEqual(gate.main(), 1)
                preview.assert_not_called()
            self.assertEqual((artifacts/'state.json').read_text(), original)
            self.assertFalse((artifacts/'lock').exists())

    def test_state_files_are_private_before_any_write(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)/'state.json'
            observed = []
            original_open, original_fdopen = Path.open, os.fdopen
            def inspect(handle):
                observed.append(stat.S_IMODE(os.fstat(handle.fileno()).st_mode))
                return handle
            def path_open(path, mode='r', *args, **kwargs):
                handle = original_open(path, mode, *args, **kwargs)
                return inspect(handle) if 'w' in mode else handle
            def fdopen(fd, *args, **kwargs):
                return inspect(original_fdopen(fd, *args, **kwargs))
            previous = os.umask(0o022)
            try:
                with patch.object(Path, 'open', path_open), patch.object(os, 'fdopen', fdopen):
                    gate.write_state(path, dict(private='evidence'))
            finally:
                os.umask(previous)
            self.assertTrue(observed)
            self.assertEqual(set(observed), {0o600})
            self.assertEqual(json.loads(path.read_text()), dict(private='evidence'))

    def test_renames_preserve_old_and_new_paths_for_local_and_ci_scope(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            def git(*args):
                return subprocess.run(['git', '-C', str(root), *args], check=True, capture_output=True, text=True).stdout.strip()
            git('init', '-q')
            git('config', 'user.email', 'fixture@example.invalid')
            git('config', 'user.name', 'Fixture')
            git('config', 'diff.renames', 'true')
            git('remote', 'add', 'origin', 'git@github.com:Carpe-Diem-Media/NewYou.git')
            (root/'lib').mkdir()
            (root/'docs').mkdir()
            (root/'lib/example.ex').write_text('defmodule Example do\n  def value, do: :ok\nend\n')
            git('add', '.')
            git('commit', '-qm', 'base')
            git('update-ref', 'refs/remotes/origin/main', 'HEAD')
            git('mv', 'lib/example.ex', 'docs/example.md')
            git('commit', '-qm', 'rename')
            with patch.object(gate, 'ROOT', root):
                _, paths = gate.worktree()
            self.assertEqual(set(paths), {'lib/example.ex', 'docs/example.md'})
            self.assertTrue(gate.classify_deep_application_changes(paths))
            # OCR v1 preview collapses the rename to its destination. Unknown
            # old-path coverage must stop before subscription calls.
            preview = dict(files=[dict(path='docs/example.md', will_review=True)],
                           total_files=1, reviewable_count=1, excluded_count=0)
            with self.assertRaisesRegex(gate.GateError, 'coverage'):
                gate.validate_preview(preview, paths)

    def test_all_skipped_or_expected_failure_python_tests_cannot_create_proof(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root/'tests').mkdir()
            (root/'tests/__init__.py').touch()
            (root/'tests/test_skipped.py').write_text(
                'import unittest\n@unittest.skip("not executed")\n'
                'class Skipped(unittest.TestCase):\n'
                '    def test_skipped(self): self.fail("not executed")\n')
            result = subprocess.run(['python3', '-m', 'unittest', 'tests.test_skipped', '-q'],
                                    cwd=root, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0)
            self.assertIn('Ran 1 test', result.stderr)
            self.assertIn('skipped=1', result.stderr)
            for report in [result.stderr, 'Ran 1 test in 0.001s\nOK (expected failures=1)\n',
                           'Ran 1 test in 0.001s\nOK (unknown=0)\n']:
                def passed(_argv, **kwargs):
                    kwargs['stdout'].write(report)
                    return SimpleNamespace(returncode=0)
                with self.subTest(report=report), patch.object(gate, 'ROOT', root), \
                     patch.object(gate, 'worktree', return_value=(BINDING, [])), \
                     patch.object(gate, 'run_owned', side_effect=passed), \
                     patch('builtins.print'), self.assertRaisesRegex(gate.GateError, 'no tests'):
                    gate.local(root/'state.json', BINDING, [], ['python3 -m unittest tests.test_skipped -q'])
                self.assertFalse((root/'state.json').exists())

    def test_existing_unsafe_file_or_link_is_not_overwritten(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            state = root/'state.json'
            temporary = state.with_suffix('.tmp')
            target = root/'target'
            target.write_text('preserve')
            for kind in ['broad', 'symlink', 'hardlink']:
                with self.subTest(kind=kind):
                    if kind == 'broad':
                        temporary.write_text('preserve')
                        temporary.chmod(0o644)
                    elif kind == 'symlink':
                        temporary.symlink_to(target)
                    else:
                        target.chmod(0o600)
                        os.link(target, temporary)
                    with self.assertRaises((gate.GateError, OSError)):
                        gate.write_state(state, dict(private='evidence'))
                    self.assertEqual(temporary.read_text(), 'preserve')
                    self.assertFalse(state.exists())
                    temporary.unlink()

    def test_mixed_pass_and_skip_remains_valid_focused_proof(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            report = 'Ran 3 tests in 0.001s\nOK (skipped=1, expected failures=1)\n'
            def passed(argv, **kwargs):
                kwargs['stdout'].write(report if argv[0] == 'python3' else 'Result: 2 passed\n')
                return SimpleNamespace(returncode=0)
            with patch.object(gate, 'ROOT', root), \
                 patch.object(gate, 'worktree', return_value=(BINDING, [])), \
                 patch.object(gate, 'run_owned', side_effect=passed), patch('builtins.print'):
                gate.local(root/'state.json', BINDING, [], ['python3 -m unittest tests.test_mixed -q'])
            saved = json.loads((root/'state.json').read_text())
            self.assertEqual([item['exit_code'] for item in saved['local']], [0, 0])

    def test_green_manifest_and_explicit_exclusions(self):
        summary = gate.validate_ocr(result(), PREVIEW, BINDING, 100000)
        self.assertEqual(summary['session'], 'session-1')
        self.assertEqual(summary['excluded'][0]['path'], 'assets/page.heex')

    def test_incomplete_zero_exit_and_unknown_coverage_fail_closed(self):
        mutations = [
            lambda r: r.update(status='partial'), lambda r: r.update(status='cancelled'),
            lambda r: r.update(warnings=[dict(type='review_limit_reached')]),
            lambda r: r['summary'].update(budget_exceeded=True),
            lambda r: r['summary'].update(total_tokens=100000),
            lambda r: r['manifest'].update(schema_version='future'),
            lambda r: r['manifest']['input'].update(resolved_head=BASE),
            lambda r: r['manifest']['input'].update(resolved_base=BASE),
            lambda r: r['manifest']['input'].update(exact_range='origin/main..HEAD'),
            lambda r: r['manifest']['coverage'].update(completed=[]),
            lambda r: r['manifest']['coverage'].update(failed=[dict(classification='budget')]),
            lambda r: r['manifest']['coverage'].update(waived=[dict(path='.agents/skills/code-change-verification/scripts/handoff.py')]),
            lambda r: r['manifest']['coverage'].update(reused=[dict(path='.agents/skills/code-change-verification/scripts/handoff.py')]),
            lambda r: r['manifest']['coverage'].update(excluded=[]),
            lambda r: r['manifest']['coverage']['completed'][0].update(fingerprint='changed'),
            lambda r: r['manifest'].update(run_failure=dict(classification='cancelled')),
            lambda r: r['tool_calls'].update(failure=1),
            lambda r: r['manifest']['execution'].update(provider='openai'),
            lambda r: r['manifest']['execution'].update(configured_concurrency=8),
            lambda r: r.pop('manifest'), lambda r: r.update(comments=None),
            lambda r: r['summary'].update(files_reviewed=0),
        ]
        for mutate in mutations:
            with self.subTest(mutation=mutate):
                r = result()
                mutate(r)
                with self.assertRaises(gate.GateError):
                    gate.validate_ocr(r, PREVIEW, BINDING, 100000)

    def test_preview_accounts_for_git_paths_and_rejects_no_eligible_files(self):
        self.assertEqual(gate.validate_preview(PREVIEW, ['.agents/skills/code-change-verification/scripts/handoff.py', 'assets/page.heex']), PREVIEW)
        for preview, paths in [(PREVIEW, ['assets/page.heex']),
                               (dict(files=[], total_files=0, reviewable_count=0, excluded_count=0), []),
                               (dict(files=[dict(path='assets/page.heex', will_review=False, exclude_reason='unsupported_ext')],
                                     total_files=1, reviewable_count=0, excluded_count=1), ['assets/page.heex'])]:
            with self.assertRaises(gate.GateError):
                gate.validate_preview(preview, paths)

    def test_findings_require_exact_head_independent_reviewed_disposition(self):
        r = result()
        r['comments'] = [dict(path='.agents/skills/code-change-verification/scripts/handoff.py', start_line=10, severity='high', content='Check this')]
        r['summary']['comments'] = 1
        summary = gate.validate_ocr(r, PREVIEW, BINDING, 100000)
        author = dict(login="JC-Agents", id=355419376)
        with self.assertRaises(gate.GateError):
            gate.validate_findings(summary, None, HEAD, author)
        review = dict(user=dict(login='JCSchoeman96', id=216185530), commit_id=HEAD, state='COMMENTED',
                      body='OCR session-1 finding 1: FALSE POSITIVE. The guard rejects that state.')
        gate.validate_findings(summary, review, HEAD, author)
        gate.validate_findings(summary, dict(review, user=author), HEAD, review['user'])
        for change in [dict(commit_id=BASE), dict(user=dict(login='JC-Agents')), dict(body='Looks good'),
                       dict(state='DISMISSED'), dict(body='OCR session-1 finding 1: NEEDS EVIDENCE. More proof.')]:
            with self.assertRaises(gate.GateError):
                gate.validate_findings(summary, dict(review, **change), HEAD, author)

    def test_discovery_prefers_worktree_branch_and_exact_remote_sha(self):
        with patch.object(gate, 'api', side_effect=lambda path: [PR] if path.endswith('/pulls?per_page=100') else PR), \
             patch.object(gate, 'command', return_value=json.dumps(dict(number=232))):
            self.assertEqual(gate.discover_pr(HEAD)['number'], 232)

    def test_discovery_detached_or_mismatched_branch_uses_exact_sha(self):
        for branch in [gate.GateError('detached'), json.dumps(dict(number=19))]:
            def cmd(*args, **kwargs):
                if isinstance(branch, Exception):
                    raise branch
                return branch
            with patch.object(gate, 'command', side_effect=cmd), \
                 patch.object(gate, 'api', side_effect=lambda path: [PR] if path.endswith('/pulls?per_page=100') else PR):
                self.assertEqual(gate.discover_pr(HEAD)['head']['sha'], HEAD)

    def test_discovery_absent_ambiguous_stale_and_merged_are_distinct(self):
        cases = [([], 'absent'), ([PR, dict(PR, number=99)], 'ambiguous'),
                 ([dict(PR, head=dict(PR['head'], sha=BASE))], 'stale'),
                 ([dict(PR, state='closed')], 'absent')]
        for prs, message in cases:
            with self.subTest(message=message), patch.object(gate, 'command', side_effect=gate.GateError('detached')), \
                 patch.object(gate, 'api', return_value=prs), self.assertRaisesRegex(gate.GateError, message):
                gate.discover_pr(HEAD)
        with patch.object(gate, 'api', return_value=dict(PR, head=dict(PR['head'], sha=BASE))), \
             self.assertRaisesRegex(gate.GateError, 'stale'):
            gate.discover_pr(HEAD, 232)

    def test_ci_accepts_current_complete_sharded_application_ci(self):
        evidence = ci_evidence(*FOUNDATION_JOBS, *APPLICATION_JOBS)
        gate.validate_ci(evidence, BINDING, application=True, deep=False, hex_audit=False)

    def test_ci_stops_on_incomplete_or_unsuccessful_routed_jobs(self):
        all_jobs = (*FOUNDATION_JOBS, *APPLICATION_JOBS, DEEP_JOB, HEX_JOB)
        evidence = ci_evidence(*all_jobs)
        route = dict(application=True, deep=True, hex_audit=True)
        gate.validate_ci(evidence, BINDING, **route)
        unsuccessful = [('queued', None), ('in_progress', None), ('completed', 'failure'),
                        ('completed', 'cancelled'), ('completed', 'skipped')]
        for name in all_jobs:
            with self.subTest(job=name, result='missing'):
                with self.assertRaisesRegex(gate.GateError, 'missing or unsuccessful required check') as exc:
                    gate.validate_ci(ci_evidence(*(job for job in all_jobs if job != name)), BINDING, **route)
                self.assertIn(name, str(exc.exception))
            for status, conclusion in unsuccessful:
                with self.subTest(job=name, status=status, conclusion=conclusion):
                    changed = dict(evidence, jobs=[dict(job, status=status, conclusion=conclusion)
                                                   if job['name'] == name else job for job in evidence['jobs']])
                    with self.assertRaisesRegex(gate.GateError, 'missing or unsuccessful required check') as exc:
                        gate.validate_ci(changed, BINDING, **route)
                    self.assertIn(name, str(exc.exception))

    def test_ci_stops_on_stale_binding_or_ambiguous_jobs(self):
        evidence = ci_evidence(*FOUNDATION_JOBS, *APPLICATION_JOBS)
        route = dict(application=True, deep=False, hex_audit=False)
        for change in [dict(head=BASE), dict(reviewed_head=BASE), dict(base=HEAD), dict(premerge_main=HEAD)]:
            with self.subTest(change=change), self.assertRaisesRegex(gate.GateError, 'stale CI head/base'):
                gate.validate_ci(dict(evidence, **change), BINDING, **route)
        with self.assertRaisesRegex(gate.GateError, 'stale CI candidate/base'):
            gate.validate_ci(dict(evidence, candidate_parents=[HEAD, BASE]), BINDING, **route)
        with self.assertRaisesRegex(gate.GateError, 'duplicate CI jobs'):
            gate.validate_ci(ci_evidence(*FOUNDATION_JOBS, *APPLICATION_JOBS, APPLICATION_JOBS[-1]), BINDING, **route)
        for jobs in [None, {}, [dict(status='completed', conclusion='success')]]:
            with self.subTest(jobs=jobs), self.assertRaisesRegex(gate.GateError, 'invalid CI job evidence'):
                gate.validate_ci(dict(evidence, jobs=jobs), BINDING, **route)

    def test_ci_does_not_require_unrouted_jobs(self):
        evidence = ci_evidence(*FOUNDATION_JOBS)
        gate.validate_ci(evidence, BINDING, application=False, deep=False, hex_audit=False)

    def test_collect_ci_enforces_the_current_hex_route(self):
        paths = ['tests/test_agent_handoff.py']
        run = dict(id=1, pull_requests=[dict(number=PR['number'])], status='completed', conclusion='success')
        evidence = ci_evidence(*FOUNDATION_JOBS, *APPLICATION_JOBS)
        with patch.object(gate, 'discover_pr', return_value=dict(PR, base=dict(PR['base'], sha=BASE))), \
             patch.object(gate, 'api', return_value=dict(total_count=1, workflow_runs=[run])), \
             patch.object(gate.ci_attestation, 'collect', return_value=evidence) as collect:
            with self.assertRaisesRegex(gate.GateError, 'missing or unsuccessful required check: Hex security audit'):
                gate.collect_ci(BINDING, paths, None)
            collect.assert_called_once_with(PR['number'], HEAD, run['id'], trust_mode='public-protected')
            collect.return_value = ci_evidence(*FOUNDATION_JOBS, *APPLICATION_JOBS, HEX_JOB)
            self.assertEqual(gate.collect_ci(BINDING, paths, None)['evidence'], collect.return_value)

    def test_preview_and_ocr_work_without_pr_or_ci(self):
        state = dict(binding=BINDING, local=[dict(exit_code=0)])
        for remote_context in ['no PR', 'Draft PR with pending CI', 'remote head behind local HEAD']:
            with self.subTest(context=remote_context), \
                 patch.object(gate, 'collect_ci', side_effect=AssertionError('CI must follow OCR')), \
                 patch.object(gate, 'discover_pr', side_effect=AssertionError('PR must be optional')), \
                 patch.object(gate, 'verify_base'), \
                 patch.object(gate, 'command', return_value=json.dumps(PREVIEW)) as cmd:
                prepared = gate.prepare_preview(state, BINDING, ['.agents/skills/code-change-verification/scripts/handoff.py', 'assets/page.heex'])
                self.assertEqual(prepared['preview'], PREVIEW)
                self.assertIn('--preview', cmd.call_args.args)
                self.assertNotIn('gh', cmd.call_args.args)

    def test_paid_scan_precedes_any_pr_or_ci_query(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            artifacts = root/'evidence'
            artifacts.mkdir(mode=0o700)
            state = dict(binding=BINDING, local=[dict(exit_code=0)],
                         prepared=dict(preview=PREVIEW, budget=100000, exclude=None))
            (artifacts/'state.json').write_text(json.dumps(state))
            def command(*args, **kwargs):
                if args[:3] == ('git', 'rev-parse', '--show-toplevel'):
                    return str(root)
                if args[:3] == ('git', 'rev-parse', '--path-format=absolute'):
                    return str(artifacts)
                if args[:3] == ('ocr', 'auth', 'status'):
                    return 'Status: Using ChatGPT plan'
                self.assertEqual(args[0:2], ('ocr', 'review'))
                self.assertIn('--preview', args)
                return json.dumps(PREVIEW)
            def paid(argv, **kwargs):
                self.assertEqual(argv[:2], ['ocr', 'review'])
                self.assertNotIn('--preview', argv)
                kwargs['stdout'].write(json.dumps(result()))
                return SimpleNamespace(returncode=0)
            with patch('sys.argv', ['handoff', 'ocr']), patch.dict('os.environ', {'CI':'false', 'GITHUB_ACTIONS':'false'}), \
                 patch.object(gate, 'ROOT', root), patch.object(gate, 'worktree', return_value=(BINDING, ['.agents/skills/code-change-verification/scripts/handoff.py', 'assets/page.heex'])), \
                 patch.object(gate, 'command', side_effect=command), patch.object(gate, 'verify_base'), \
                 patch.object(gate, 'collect_ci', side_effect=AssertionError('CI must follow OCR')), \
                 patch.object(gate, 'discover_pr', side_effect=AssertionError('PR must be optional')), \
                 patch.object(gate.subprocess, 'run', side_effect=paid) as run, patch('builtins.print'):
                self.assertEqual(gate.main(), 0)
                run.assert_called_once()
                saved = json.loads((artifacts/'state.json').read_text())
                self.assertEqual(saved['ocr']['summary']['session'], 'session-1')
                original_result = Path(saved['attempts'][0]['result'])
                self.assertTrue(original_result.exists())
                with patch('sys.stderr'):
                    self.assertEqual(gate.main(), 1)
                run.assert_called_once()
                self.assertTrue(original_result.exists())

    def test_local_failure_blocks_preview_before_subscription_calls(self):
        with patch.object(gate, 'command') as cmd, self.assertRaises(gate.GateError):
            gate.prepare_preview({}, BINDING, [])
        cmd.assert_not_called()

    def test_evidence_invalidates_on_head_base_tree_or_range_change(self):
        gate.require_local(dict(binding=BINDING, local=[dict(exit_code=0)]), BINDING)
        for key in BINDING:
            with self.assertRaises(gate.GateError):
                gate.require_local(dict(binding=BINDING, local=[dict(exit_code=0)]), dict(BINDING, **{key: 'e'*40}))
        with self.assertRaises(gate.GateError):
            gate.require_local(dict(binding=BINDING, local=[dict(exit_code=1)]), BINDING)

    def test_malformed_nested_json_and_duplicate_keys_fail_closed(self):
        for path in [('manifest', 'coverage'), ('manifest', 'input'), ('manifest', 'execution'),
                     ('summary',), ('tool_calls',), ('retry_report',)]:
            for invalid in [None, [], 'invalid', 42]:
                r = result()
                node = r
                for key in path[:-1]:
                    node = node[key]
                node[path[-1]] = invalid
                with self.subTest(path=path, invalid=invalid), self.assertRaises(gate.GateError):
                    gate.validate_ocr(r, PREVIEW, BINDING, 100000)
        with self.assertRaises(gate.GateError):
            gate.decode('{"status":"partial","status":"complete"}')

    def test_noop_focused_command_cannot_create_local_verification_receipt(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)/'state.json'
            with patch.object(gate, 'ROOT', Path(directory)), \
                 patch.object(gate, 'worktree', return_value=(BINDING, [])), \
                 patch.object(gate, 'run_owned', return_value=SimpleNamespace(returncode=0)), \
                 patch('builtins.print'), self.assertRaisesRegex(gate.GateError, 'focused'):
                gate.local(path, BINDING, [], ['true'])
            self.assertFalse(path.exists())

    def test_zero_exit_with_zero_test_report_is_not_regression_proof(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            def empty_run(argv, **kwargs):
                kwargs['stdout'].write('Ran 0 tests in 0.000s\nOK\n')
                return SimpleNamespace(returncode=0)
            with patch.object(gate, 'ROOT', root), patch('builtins.print'), \
                 patch.object(gate, 'worktree', return_value=(BINDING, [])), \
                 patch.object(gate, 'run_owned', side_effect=empty_run), \
                 self.assertRaisesRegex(gate.GateError, 'no tests'):
                gate.local(root/'state.json', BINDING, [], ['python3 -m unittest tests.test_empty -q'])
            self.assertFalse((root/'state.json').exists())

    def test_external_discovery_cannot_create_local_verification_receipt(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root/'tests').mkdir()
            external = root/'external'
            external.mkdir()
            (external/'test_external.py').write_text(
                'import unittest\nclass External(unittest.TestCase):\n'
                '    def test_passes(self):\n        self.assertTrue(True)\n')
            argv = ['python3', '-m', 'unittest', 'discover', '-s', 'tests',
                    '-s', str(external), '-p', 'test*.py']
            # Reproduce unittest's last-option-wins behavior with a real run.
            run = subprocess.run(argv, cwd=root, capture_output=True, text=True)
            self.assertEqual(run.returncode, 0)
            self.assertIn('Ran 1 test', run.stderr)
            def passed(_argv, **kwargs):
                kwargs['stdout'].write(run.stderr)
                return SimpleNamespace(returncode=0)
            with patch.object(gate, 'ROOT', root), patch('builtins.print'), \
                 patch.object(gate, 'worktree', return_value=(BINDING, [])), \
                 patch.object(gate, 'run_owned', side_effect=passed) as invoke, \
                 self.assertRaisesRegex(gate.GateError, 'focused'):
                gate.local(root/'state.json', BINDING, [], [gate.shlex.join(argv)])
            invoke.assert_not_called()
            self.assertFalse((root/'state.json').exists())

    def test_focused_unittest_accepts_only_explicit_repository_targets(self):
        for argv in [
            ['python3', '-m', 'unittest', 'tests.test_agent_handoff', '-q'],
            ['python3', '-m', 'unittest', '-v', 'tests.test_agent_handoff.HandoffTests'],
        ]:
            self.assertEqual(gate.focused_kind(argv), 'python-test')
        for arguments in [
            ['tests.test_empty', 'external.test_passes'],
            ['tests.test_agent_handoff', '-k', 'external'],
            ['discover', '-s', 'tests', '-p', 'test*.py'],
        ]:
            with self.subTest(arguments=arguments), self.assertRaises(gate.GateError):
                gate.focused_kind(['python3', '-m', 'unittest', *arguments])

    def test_focused_mix_rejects_external_paths_and_nonexecuting_options(self):
        prefix = ['mise', 'exec', '--', 'devcore-project', 'run', 'test', '--', 'mix', 'test']
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root/'test').mkdir()
            (root/'test/inside_test.exs').touch()
            (root/'external_test.exs').touch()
            (root/'test/link_test.exs').symlink_to(root/'external_test.exs')
            def passed(_argv, **kwargs):
                kwargs['stdout'].write('Result: 1 passed\n')
                return SimpleNamespace(returncode=0)
            for targets in [['test/../external_test.exs'], ['test/link_test.exs'],
                            ['test/inside_test.exs', str(root/'external_test.exs')],
                            ['test/inside_test.exs', '--dry-run'], ['test/inside_test.exs.bak']]:
                with self.subTest(targets=targets), patch.object(gate, 'ROOT', root), \
                     patch.object(gate, 'worktree', return_value=(BINDING, [])), \
                     patch.object(gate, 'run_owned', side_effect=passed) as invoke, \
                     patch('builtins.print'), self.assertRaises(gate.GateError):
                    gate.local(root/'state.json', BINDING, [], [gate.shlex.join(prefix+targets)])
                invoke.assert_not_called()
                self.assertFalse((root/'state.json').exists())

    def test_focused_mix_accepts_existing_repository_test_files_and_lines(self):
        prefix = ['mise', 'exec', '--', 'devcore-project', 'run', 'test', '--', 'mix', 'test']
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root/'test/nested').mkdir(parents=True)
            (root/'test/nested/inside_test.exs').touch()
            with patch.object(gate, 'ROOT', root):
                for target in ['test/nested/inside_test.exs', 'test/nested/inside_test.exs:12:24']:
                    self.assertEqual(gate.focused_kind(prefix+[target]), 'mix-test')

    def test_unavailable_subscription_does_not_run_paid_review(self):
        for status in ['', 'Status: expired', 'Status: API key']:
            with patch.object(gate, 'command', return_value=status) as cmd, self.assertRaises(gate.GateError):
                gate.require_subscription()
            self.assertEqual(cmd.call_args.args, ('ocr', 'auth', 'status'))

    def test_local_failure_removes_old_evidence_and_stops(self):
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory)/'state.json'
            state.write_text(json.dumps(dict(binding=BINDING, local=[dict(exit_code=0)])))
            with patch.object(gate, 'ROOT', Path(directory)), patch('builtins.print'):
                with self.assertRaisesRegex(gate.GateError, 'local verification failed'):
                    gate.local(state, BINDING, [], ['python3 -m unittest tests.test_missing -q'])
            self.assertFalse(state.exists())

    def test_disposable_serial_binds_fresh_allocations_to_focused_check_and_deep(self):
        focused = 'mise exec -- devcore-project run test -- mix test test/new_you/local_config_test.exs:12'
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory) / 'state.json'

            def run(argv, output, **options):
                self.assertEqual(argv[:4], ['bash', 'tools/disposable_test.sh', '55434', '--handoff-id'])
                output.write(f'Result: 2 passed\nDisposable TEST cleaned: {argv[4]} 55434 {argv[4]*2}\n')
                return 0

            with patch.object(gate, 'worktree', return_value=(BINDING, [])), patch.object(gate, 'verify_base'), \
                 patch.object(gate, 'run_disposable', side_effect=run), patch('builtins.print'):
                gate.local(state, BINDING, ['mix.exs'], [focused], disposable_port=55434, seed=42)
            receipt = json.loads(state.read_text())
            gate.require_local(receipt, BINDING)
            results = receipt['local']
            self.assertEqual([r['command'][5:] for r in results], [
                ['--', 'mix', 'test', 'test/new_you/local_config_test.exs:12'],
                ['--', 'mix', 'check', '--seed', '42'], ['--', 'mix', 'check.deep']])
            self.assertEqual(len({r['disposable']['execution'] for r in results}), 3)
            for key in ('execution', 'container', 'port', 'cleanup'):
                with self.subTest(key=key), self.assertRaises(gate.GateError):
                    stale = copy.deepcopy(receipt)
                    del stale['local'][0]['disposable'][key]
                    gate.require_local(stale, BINDING)
            results[0]['disposable'] = results[1]['disposable']
            with self.assertRaises(gate.GateError):
                gate.require_local(receipt, BINDING)

    def test_disposable_failure_cancellation_or_stale_output_invalidates_receipt(self):
        focused = 'mise exec -- devcore-project run test -- mix test test/new_you/local_config_test.exs'
        for code, marker in [(1, 'valid'), (-15, 'valid'), (0, ''), (0, 'stale'), (0, 'wrong port')]:
            with self.subTest(code=code, marker=marker), tempfile.TemporaryDirectory() as directory:
                state = Path(directory) / 'state.json'
                state.write_text(json.dumps(dict(binding=BINDING, local=[dict(exit_code=0)])))

                def run(argv, output, **options):
                    execution = '0'*32 if marker == 'stale' else argv[4]
                    port = 55435 if marker == 'wrong port' else 55434
                    output.write('Result: 2 passed\n')
                    if marker:
                        output.write(f"Disposable TEST cleaned: {execution} {port} {'a'*64}\n")
                    return code

                with patch.object(gate, 'worktree', return_value=(BINDING, [])), patch.object(gate, 'verify_base'), \
                     patch.object(gate, 'run_disposable', side_effect=run) as invoke, patch('builtins.print'), \
                     self.assertRaises(gate.GateError):
                    gate.local(state, BINDING, [], [focused], disposable_port=55434)
                self.assertEqual(invoke.call_count, 1)
                self.assertFalse(state.exists())

    def test_disposable_cancellation_during_popen_collects_child_without_receipt(self):
        real_popen = subprocess.Popen
        focused = 'mise exec -- devcore-project run test -- mix test test/new_you/local_config_test.exs'
        for signum in (signal.SIGINT, signal.SIGTERM):
            with self.subTest(signum=signum), tempfile.TemporaryDirectory() as directory:
                state = Path(directory) / 'state.json'
                state.write_text(json.dumps(dict(binding=BINDING, local=[dict(exit_code=0)])))
                child = None

                def launch(argv, **kwargs):
                    nonlocal child
                    # Synchronize on trap installation, then interrupt before Popen returns.
                    script = """
                        trap 'kill -INT "$PPID"; sleep 0.1; touch "$1"; exit 143' TERM
                        echo ready
                        read -t 5 -r unused
                    """
                    kwargs['stdout'] = subprocess.PIPE
                    child = real_popen(['bash', '-c', script, 'wrapper', str(state.parent / 'cleaned')],
                                       stdin=subprocess.PIPE, **kwargs)
                    self.assertEqual(child.stdout.readline(), b'ready\n')
                    os.kill(os.getpid(), signum)
                    return child

                try:
                    with patch.object(gate.subprocess, 'Popen', side_effect=launch), patch('builtins.print'), \
                         self.assertRaises(KeyboardInterrupt):
                        gate.local(state, BINDING, [], [focused], disposable_port=55434)
                    self.assertFalse(state.exists())
                    self.assertEqual(child.returncode, 143, 'wrapper was not collected')
                    self.assertTrue((state.parent / 'cleaned').exists())
                    with self.assertRaises(ChildProcessError):
                        os.waitpid(child.pid, os.WNOHANG)
                finally:
                    if child is not None:
                        if child.poll() is None:
                            os.killpg(child.pid, signal.SIGKILL)
                        child.wait()
                        child.stdin.close()
                        child.stdout.close()

    def test_disposable_cancellation_waits_for_wrapper_cleanup(self):
        script = """
            trap 'sleep 0.1; echo cleaned; exit 143' TERM
            kill -TERM "$PPID"
            sleep 3
        """
        with tempfile.TemporaryFile(mode='w+') as output:
            with self.assertRaises(KeyboardInterrupt):
                gate.run_disposable(['bash', '-c', script], output)
            output.seek(0)
            self.assertIn('cleaned', output.read())

    def test_disposable_port_does_not_allow_unsafe_targets_or_parallel(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(gate, 'run_owned') as invoke:
            for port, options, target in [(5432, {}, 'test/new_you/local_config_test.exs'),
                                          (55432, {}, 'test/new_you/local_config_test.exs'),
                                          (55433, {}, 'test/new_you/local_config_test.exs'),
                                          (55438, {}, 'test/new_you/local_config_test.exs'),
                                          (55434, {}, '--dry-run'),
                                          (55434, dict(verification='parallel', parallel_approved=True),
                                           'test/new_you/local_config_test.exs')]:
                with self.subTest(target=target, port=port), self.assertRaises(gate.GateError):
                    gate.local(Path(directory)/'state.json', BINDING, [],
                               ['mise exec -- devcore-project run test -- mix test ' + target],
                               disposable_port=port, **options)
            invoke.assert_not_called()

    def test_cli_refuses_protected_disposable_ports_before_git_or_evidence(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for port in (5432, 55432, 55433, 55438):
                with (self.subTest(port=port),
                      patch('sys.argv', ['handoff', 'local', '--disposable-port', str(port)]),
                      patch.dict('os.environ', {'CI': 'false', 'GITHUB_ACTIONS': 'false'}),
                      patch.object(gate, 'ROOT', root), patch('sys.stderr') as stderr,
                      patch.object(gate, 'command') as command,
                      patch.object(gate, 'worktree') as worktree,
                      patch.object(Path, 'mkdir') as mkdir,
                      patch.object(gate, 'private_output') as output,
                      patch.object(gate, 'local') as local):
                    self.assertEqual(gate.main(), 1)
                    self.assertIn('select an unreserved serial disposable TEST port',
                                  ''.join(call.args[0] for call in stderr.write.call_args_list))
                    for untouched in (command, worktree, mkdir, output, local):
                        untouched.assert_not_called()
                    self.assertEqual(list(root.iterdir()), [])

    def test_disposable_serial_accepts_eligible_ports(self):
        focused = ["mise exec -- devcore-project run test -- mix test test/new_you/local_config_test.exs"]
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory) / "state.json"
            for port in (55434, 55439):
                with self.subTest(port=port), patch.object(gate, "run_local", return_value={}) as run:
                    gate.local(state, BINDING, [], focused, disposable_port=port)
                    run.assert_called_once()
                    self.assertEqual(run.call_args.args[:7], (state, BINDING, [], focused, False, None, None))
                    self.assertIsInstance(run.call_args.args[7].fd, int)
                    self.assertEqual(run.call_args.args[8], port)
                    self.assertEqual(run.call_args.kwargs, {"verification": "serial"})

    def test_serial_zero_exit_requires_a_complete_exunit_result(self):
        focused = "python3 -m unittest tests.test_devcore_verification"
        for summary in ("", "Result: 1/2 passed\nFailed: 1 test\n", "Result: 2 passed\n"):
            with self.subTest(summary=summary), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                state = root / "state.json"

                def run(argv, *, cwd, stdout, stderr, **options):
                    if argv[1:] == ["-m", "unittest", "tests.test_devcore_verification"]:
                        stdout.write("Ran 1 test in 0.01s\n\nOK\n")
                    else:
                        stdout.write(summary)
                    return SimpleNamespace(returncode=0)

                with patch.object(gate, "ROOT", root), patch("builtins.print"), \
                     patch.object(gate, "worktree", return_value=(BINDING, [])), \
                     patch.object(gate, "run_owned", side_effect=run):
                    if summary == "Result: 2 passed\n":
                        gate.local(state, BINDING, [], [focused])
                        self.assertTrue(state.exists())
                    else:
                        with self.assertRaisesRegex(gate.GateError, "complete ExUnit result"):
                            gate.local(state, BINDING, [], [focused])
                        self.assertFalse(state.exists())

    def test_parallel_requires_approval_and_caps_workers_before_any_commands(self):
        focused = ["python3 -m unittest tests.test_devcore_verification"]
        with tempfile.TemporaryDirectory() as directory, patch.object(gate, "run_owned") as invoke:
            state = Path(directory) / "state.json"
            with self.assertRaisesRegex(gate.GateError, "approve-parallel"):
                gate.local(state, BINDING, [], focused, verification="parallel")
            with self.assertRaisesRegex(gate.GateError, "one or two"):
                gate.local(state, BINDING, [], focused, verification="parallel",
                           parallel_approved=True, workers=4)
            invoke.assert_not_called()
            self.assertFalse(state.exists())

    def test_four_or_two_requires_approved_parallel_on_kubuntu_without_override(self):
        with patch.object(gate, "run_local") as run:
            for options, message in [
                ({}, "four-or-two"),
                (dict(verification="parallel"), "approve-parallel"),
                (dict(verification="parallel", parallel_approved=True, workers=2), "four-or-two"),
            ]:
                with self.assertRaisesRegex(gate.GateError, message):
                    gate.local(None, BINDING, [], [], four_or_two=True, **options)
            with patch.object(gate.parallel_admission, "gethostname", return_value="another-machine"), \
                 self.assertRaisesRegex(gate.GateError, "jc-kubuntu"):
                gate.local(None, BINDING, [], [], verification="parallel", parallel_approved=True, four_or_two=True)
            run.assert_not_called()

    def test_parallel_preflight_defers_before_focused_or_engine_commands(self):
        focused = ["python3 -m unittest tests.test_devcore_verification"]
        with tempfile.TemporaryDirectory() as directory, patch('builtins.print'):
            state = Path(directory) / "state.json"
            state.write_text(json.dumps(dict(binding=BINDING)))
            with patch.object(gate.parallel_admission, "exclusive", return_value=nullcontext(7)), \
                 patch.object(gate.parallel_admission, "observe", side_effect=ValueError("swap-out exceeded")), \
                 patch.object(gate.local_verification, "executable", return_value="/reviewed/devcore-project"), \
                 patch.object(gate, "run_owned") as invoke:
                with self.assertRaisesRegex(ValueError, "swap-out exceeded"):
                    gate.local(state, BINDING, [], focused, verification="parallel", parallel_approved=True)
                invoke.assert_not_called()
            self.assertFalse(state.exists())
            evidence = json.loads(next(Path(directory).glob("parallel-preflight-*.json")).read_text())
            self.assertEqual(evidence["status"], "deferred")

    def test_parallel_rechecks_after_focused_and_refuses_before_engine(self):
        focused = ["python3 -m unittest tests.test_devcore_verification"]
        with tempfile.TemporaryDirectory() as directory, patch('builtins.print'):
            root = Path(directory)
            def pass_focused(argv, *, cwd, stdout, stderr, **options):
                self.assertEqual(argv, focused[0].split())
                stdout.write("Ran 1 test in 0.01s\n\nOK\n")
                return SimpleNamespace(returncode=0)

            with patch.object(gate, "ROOT", root), patch.object(gate, "verify_base"), \
                 patch.object(gate, "worktree", return_value=(BINDING, [])), \
                 patch.object(gate.parallel_admission, "exclusive", return_value=nullcontext(7)), \
                 patch.object(gate.parallel_admission, "observe", side_effect=lambda samples: samples.append({})), \
                 patch.object(gate.parallel_admission, "preflight_age", return_value=0), \
                 patch.object(gate.parallel_admission, "recheck", side_effect=ValueError("pressure changed")), \
                 patch.object(gate.local_verification, "executable", return_value="/reviewed/devcore-project"), \
                 patch.object(gate, "run_owned", side_effect=pass_focused) as invoke:
                with self.assertRaisesRegex(ValueError, "pressure changed"):
                    gate.local(root/"state.json", BINDING, [], focused,
                               verification="parallel", parallel_approved=True)
                invoke.assert_called_once()
            self.assertFalse((root/"state.json").exists())

    def test_aged_parallel_preflight_is_refreshed_once_before_the_first_engine_request(self):
        real_focus = ("python3 -m unittest tests.test_foundation_lane_routing "
                      "tests.test_knowledge_capture tests.test_exunit_ci_events")
        cases = (
            ("boundary", 60, None, False),
            ("long", 74, None, False),
            ("mixed", 74, None, True),
            ("observed fresh swap", 74, None, False),
            ("first window fails", 74, "first", False),
            ("focus fails", 74, "focus", False),
            ("refresh fails", 74, "refresh", False),
            ("refresh too old", 74, "age", False),
            ("quick recheck fails", 60, "recheck", False),
            ("fresh recheck fails", 74, "recheck", False),
            ("cumulative swap fails", 74, "swap", False),
            ("unsampled gap swap", 74, "gap swap", False),
            ("swap counter rollback", 74, "rollback", False),
        )
        for name, age, failure, mix_focus in cases:
            with self.subTest(name=name), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                state = root/"state.json"
                state.write_text(json.dumps(dict(binding=BINDING, local=[dict(exit_code=0)])))
                events = []
                def window(start):
                    return [dict(at=start+i, available_bytes=9*1024**3, swap_out_bytes=0,
                                 pss={"BEAM": 0, "browser": 0, "agent": 0},
                                 pressure={resource: (0, i*1000) for resource in gate.parallel_admission.PSI_LIMITS})
                            for i in range(0, 121, 5)]

                original, fresh = window(0), window(194)
                if failure == "swap":
                    for row in fresh:
                        row["swap_out_bytes"] = gate.parallel_admission.MAX_SWAP_OUT + 1
                if failure == "rollback":
                    original[-1]["swap_out_bytes"] = 4096
                if failure == "gap swap":
                    for row in fresh:
                        row["swap_out_bytes"] = 4096
                if name == "observed fresh swap":
                    fresh[-1]["swap_out_bytes"] = 4096

                @contextmanager
                def held():
                    events.append("lease acquired")
                    try:
                        yield 7
                    finally:
                        events.append("lease released")

                def observe(rows):
                    phase = "first" if "first" not in events else "refresh"
                    events.append(phase)
                    if failure == phase:
                        raise gate.parallel_admission.AdmissionError(f"{phase} failed")
                    rows.extend(original if phase == "first" else fresh)

                last = fresh[-1] if age > 60 else original[-1]
                immediate = dict(last, at=last["at"]+1)
                rejected = dict(immediate, pressure=dict(immediate["pressure"], cpu=(2.0, 0)))

                def recheck(rows, **options):
                    events.append("recheck")
                    self.assertEqual(rows, fresh if age > 60 else original)
                    self.assertEqual(options, {"original_first": original[0]} if age > 60 else {})
                    if failure == "recheck":
                        error = gate.parallel_admission.AdmissionError("cpu PSI changed after preflight")
                        error.rejected_sample = rejected
                        raise error
                    return immediate

                def bind(fd, source, seed, deep, first, current, **options):
                    events.append("bind")
                    self.assertEqual(fd, 7)
                    self.assertEqual(first, original[0])
                    self.assertEqual(current, immediate)

                focused = real_focus
                if mix_focus:
                    test = root/"test/preview_test.exs"
                    test.parent.mkdir()
                    test.touch()
                    focused = "mise exec -- devcore-project run test -- mix test test/preview_test.exs"

                def run(argv, *, cwd, stdout, stderr, **options):
                    if argv[0] == "/reviewed/devcore-project":
                        events.append("engine")
                        self.assertEqual(options["pass_fds"], (7,))
                        self.assertIn("env", options)
                        return SimpleNamespace(returncode=0)
                    events.append("focus")
                    self.assertEqual(argv, focused.split())
                    stdout.write("Result: 1 passed\n" if mix_focus else "Ran 1 test in 0.01s\n\nOK\n")
                    return SimpleNamespace(returncode=1 if failure == "focus" else 0)

                execution = root/"owned-generation"
                with patch.object(gate, "ROOT", root), patch("builtins.print"), \
                     patch.object(gate, "worktree", return_value=(BINDING, [])), patch.object(gate, "verify_base"), \
                     patch.object(gate.parallel_admission, "exclusive", side_effect=held), \
                     patch.object(gate.parallel_admission, "observe", side_effect=observe), \
                     patch.object(gate.parallel_admission, "preflight_age", side_effect=[age, 61 if failure == "age" else 1]), \
                     patch.object(gate.parallel_admission, "recheck", side_effect=recheck), \
                     patch.object(gate.parallel_admission, "bind_launch", side_effect=bind), \
                     patch.object(gate.local_verification, "executable", return_value="/reviewed/devcore-project"), \
                     patch.object(gate.local_verification, "evidence_directory", return_value=(execution, {})), \
                     patch.object(gate.local_verification, "response", return_value={}), \
                     patch.object(gate.local_verification, "validate_receipt", return_value={"workers": 2}), \
                     patch.object(gate, "run_owned", side_effect=run):
                    if failure:
                        with self.assertRaises(ValueError):
                            gate.local(state, BINDING, [], [focused], verification="parallel", parallel_approved=True)
                    else:
                        gate.local(state, BINDING, [], [focused], verification="parallel", parallel_approved=True)

                evidence = json.loads(next(root.glob("parallel-preflight-*.json")).read_text())
                expected = ["lease acquired", "first"]
                if failure != "first":
                    expected.append("focus")
                    if failure != "focus":
                        if age > 60:
                            expected.append("refresh")
                        if failure not in ("refresh", "age", "swap", "rollback", "gap swap"):
                            expected.append("recheck")
                            if not failure:
                                expected += ["bind", "engine"]
                self.assertEqual(events, expected+["lease released"])
                self.assertEqual(state.exists(), failure is None)
                if failure not in ("first", "focus") and age > 60:
                    self.assertEqual(json.loads(json.dumps(original)), evidence["initial_samples"])
                    self.assertEqual(age, evidence["refresh"]["age_seconds"])
                else:
                    self.assertNotIn("refresh", evidence)
                if failure == "recheck":
                    self.assertEqual(json.loads(json.dumps(rejected)), evidence["rejected_sample"])
                if failure in ("swap", "rollback", "gap swap"):
                    self.assertEqual(json.loads(json.dumps(fresh[0])), evidence["rejected_sample"])
                if failure == "gap swap":
                    self.assertIn("host swapped out between preflight windows", evidence["reason"])
                if not failure:
                    self.assertEqual(evidence["status"], "admitted")
                elif failure != "focus":
                    self.assertEqual(evidence["status"], "deferred")

    @patch.object(gate.parallel_admission, "gethostname", return_value="jc-kubuntu")
    def test_parallel_failure_does_not_fall_back_or_leave_a_receipt(self, _host):
        focused = "python3 -m unittest tests.test_devcore_verification"
        for case, code, adaptive in (("worker failure", 1, False), ("cancelled", -15, False),
                                     ("rejected evidence", 0, False), ("worker failure", 1, True),
                                     ("cancelled", -15, True), ("rejected evidence", 0, True),
                                     ("one worker", 1, True), ("timeout", 1, True), ("unclean", 1, True)):
            with self.subTest(case=case, adaptive=adaptive), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                state = root / "state.json"
                state.write_text(json.dumps(dict(binding=BINDING, local=[dict(exit_code=0)])))

                def run(argv, *, cwd, stdout, stderr, **options):
                    if argv[1:] == ["-m", "unittest", "tests.test_devcore_verification"]:
                        stdout.write("Ran 1 test in 0.01s\n\nOK\n")
                        return SimpleNamespace(returncode=0)
                    self.assertEqual(options["pass_fds"], (7,))
                    self.assertIn("env", options)
                    self.assertEqual(argv, ["/reviewed/devcore-project", "verify", "--adapter",
                                            ".devcore/verify", "--seed", "123", "--wait", "1",
                                            "--workers", "4" if adaptive else "2"])
                    if case in ("one worker", "unclean"):
                        terminal = "failed" if case == "one worker" else "incomplete"
                        stdout.write(f"Verification {terminal}: describe adapter exited 75; see describe. Evidence: /run\n")
                    if case == "timeout":
                        stdout.write("Verification failed: resource admission timed out. Evidence: /run\n")
                    return SimpleNamespace(returncode=code)

                with patch.object(gate, "ROOT", root), patch("builtins.print"), \
                     patch.object(gate, "worktree", return_value=(BINDING, [])), \
                     patch.object(gate, "verify_base"), \
                     patch.object(gate.parallel_admission, "exclusive", return_value=nullcontext(7)), \
                     patch.object(gate.parallel_admission, "observe", side_effect=lambda samples: samples.append({})), \
                     patch.object(gate.parallel_admission, "preflight_age", return_value=0), \
                     patch.object(gate.parallel_admission, "bind_launch"), \
                     patch.object(gate.parallel_admission, "recheck", return_value={}), \
                     patch.object(gate.local_verification, "executable", return_value="/reviewed/devcore-project"), \
                     patch.object(gate.local_verification, "evidence_directory",
                                  side_effect=ValueError("stale evidence")), \
                     patch.object(gate, "run_owned", side_effect=run) as invoke:
                    if case in ("one worker", "timeout"):
                        expected_error, message = gate.GateError, "verification deferred"
                    elif code:
                        expected_error, message = gate.GateError, "local verification failed"
                    else:
                        expected_error, message = ValueError, "stale evidence"
                    with self.assertRaisesRegex(expected_error, message):
                        gate.local(state, BINDING, [], [focused], verification="parallel", seed=123,
                                   parallel_approved=True, four_or_two=adaptive)

                self.assertEqual(invoke.call_count, 2)
                self.assertFalse(state.exists())

    @patch.object(gate.parallel_admission, "gethostname", return_value="jc-kubuntu")
    def test_parallel_receipt_preserves_admission_and_verifies_the_exact_candidate(self, _host):
        focused = ["python3 -m unittest tests.test_devcore_verification"]
        for adaptive, workers in [(False, 2), (False, 4), (True, 2), (True, 4), (True, 1), (True, 3)]:
            with self.subTest(workers=workers, adaptive=adaptive), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                state = root / "state.json"
                execution = root / "owned-generation"

                def run(argv, *, cwd, stdout, stderr, **options):
                    if argv[0] == "/reviewed/devcore-project":
                        self.assertEqual(options["pass_fds"], (7,))
                        self.assertIn("env", options)
                        self.assertEqual(argv[-4:], ["--wait", "1", "--workers", "4" if adaptive else "2"])
                    else:
                        self.assertEqual(argv, focused[0].split())
                        stdout.write("Ran 1 test in 0.01s\n\nOK\n")
                    return SimpleNamespace(returncode=0)

                record = {"cleanup": "clean"}
                verdict = {"status": "complete"}
                with patch.object(gate, "ROOT", root), patch("builtins.print"), \
                     patch.object(gate, "worktree", return_value=(BINDING, [])), patch.object(gate, "verify_base"), \
                     patch.object(gate.parallel_admission, "exclusive", return_value=nullcontext(7)), \
                     patch.object(gate.parallel_admission, "observe", side_effect=lambda samples: samples.append({})), \
                     patch.object(gate.parallel_admission, "preflight_age", return_value=0), \
                     patch.object(gate.parallel_admission, "bind_launch"), \
                     patch.object(gate.parallel_admission, "recheck", return_value={"available_bytes": 9*1024**3}), \
                     patch.object(gate.local_verification, "executable", return_value="/reviewed/devcore-project"), \
                     patch.object(gate.local_verification, "evidence_directory", return_value=(execution, record)), \
                     patch.object(gate.local_verification, "response", return_value=verdict), \
                     patch.object(gate.local_verification, "validate_receipt", return_value={"workers": workers}) as validator, \
                     patch.object(gate, "run_owned", side_effect=run):
                    if workers not in ((2, 4) if adaptive else (1, 2)):
                        with self.assertRaisesRegex(gate.GateError, "approved worker"):
                            gate.local(state, BINDING, [], focused, verification="parallel", parallel_approved=True, four_or_two=adaptive)
                        self.assertFalse(state.exists())
                    else:
                        receipt = gate.local(state, BINDING, [], focused,
                                             verification="parallel", parallel_approved=True, four_or_two=adaptive)
                        self.assertTrue(state.exists())
                        saved = Path(receipt["local"][-1]["parallel"]["preflight"])
                        self.assertEqual(json.loads(saved.read_text())["status"], "admitted")
                    validator.assert_called_once_with(record, verdict, {"head": HEAD, "tree": BINDING["tree"]},
                                                      BASE, 17, False)

    def test_cli_rejects_shared_ci_before_any_tool_call(self):
        with patch.dict('os.environ', {'GITHUB_ACTIONS': 'true'}), \
             patch('sys.argv', ['handoff', 'ocr']), patch.object(gate, 'command') as cmd, \
             patch('sys.stderr'), self.assertRaises(SystemExit) as stopped:
            raise SystemExit(gate.main())
        self.assertEqual(stopped.exception.code, 1)
        cmd.assert_not_called()

    def test_proof_binding_requires_exact_candidate_and_base(self):
        state = dict(binding=BINDING, local=[dict(exit_code=0)])
        self.assertEqual(gate.proof_binding(state, BINDING)['implementation'], HEAD)
        for key in ('head', 'tree', 'base', 'merge_base'):
            with self.subTest(key=key), self.assertRaises(gate.GateError):
                gate.proof_binding(state, dict(BINDING, **{key: 'e' * 40}))

    def test_preview_rejects_changed_selection(self):
        gate.validate_reuse_preview(PREVIEW, PREVIEW)
        fresh = copy.deepcopy(PREVIEW)
        fresh['files'].append(dict(path='new.py', will_review=True))
        with self.assertRaises(gate.GateError):
            gate.validate_reuse_preview(PREVIEW, fresh)

    def test_finish_requires_fresh_final_ci_after_valid_ocr(self):
        evidence = ci_evidence(*FOUNDATION_JOBS, *APPLICATION_JOBS)
        for outcome in ['success', 'pending', 'failure', 'missing', 'stale-head', 'stale-base']:
            with self.subTest(ci=outcome), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                artifacts = root/'evidence'
                artifacts.mkdir(mode=0o700)
                state = dict(binding=BINDING, local=[dict(exit_code=0)],
                             prepared=dict(preview=PREVIEW, budget=100000, exclude=None),
                             ocr=dict(result=result(), command=['ocr', 'review']))
                (artifacts/'state.json').write_text(json.dumps(state))
                def command(*args, **kwargs):
                    if args[:3] == ('git', 'rev-parse', '--show-toplevel'):
                        return str(root)
                    if args[:3] == ('git', 'rev-parse', '--path-format=absolute'):
                        return str(artifacts)
                    if args[:3] == ('gh', 'pr', 'view'):
                        return json.dumps(dict(number=232))
                    if args[:3] == ('git', 'ls-remote', 'origin'):
                        return f'{BASE}\trefs/heads/main'
                    self.fail(f'unexpected command: {args}')
                def api(path):
                    if path.startswith('commits/'):
                        return [PR]
                    if path == 'pulls/232':
                        return PR
                    run = dict(id=42, status='completed', conclusion='success', pull_requests=[dict(number=232)])
                    if outcome in ['pending', 'failure']:
                        run.update(status='in_progress' if outcome == 'pending' else 'completed', conclusion=None if outcome == 'pending' else 'failure')
                    return dict(total_count=0 if outcome == 'missing' else 1,
                                workflow_runs=[] if outcome == 'missing' else [run])
                e = copy.deepcopy(evidence)
                if outcome.startswith('stale-'):
                    e['head' if outcome == 'stale-head' else 'base'] = MERGE
                with patch('sys.argv', ['handoff', 'finish', '--ticket', 'WELL-125']), \
                     patch.dict('os.environ', {'CI':'false', 'GITHUB_ACTIONS':'false'}), \
                     patch.object(gate, 'ROOT', root), patch.object(gate, 'worktree', return_value=(BINDING, ['.agents/skills/code-change-verification/scripts/handoff.py', 'assets/page.heex'])), \
                     patch.object(gate, 'command', side_effect=command), patch.object(gate, 'api', side_effect=api), \
                     patch.object(gate.ci_attestation, 'collect', return_value=e), \
                     patch('builtins.print') as printed, patch('sys.stderr'):
                    self.assertEqual(gate.main(), 0 if outcome == 'success' else 1)
                    if outcome == 'success':
                        summary = json.loads(printed.call_args.args[0])
                        self.assertEqual(summary['status'], 'awaiting independent Master Gate')
                        self.assertEqual(summary['implementation_binding']['head'], HEAD)
                        self.assertEqual(summary['ocr']['status'], 'COMPLETE')

    def test_optional_ocr_status_and_findings(self):
        self.assertEqual(gate.optional_ocr({}, BINDING, None)['status'], 'NOT_RUN')
        self.assertEqual(gate.optional_ocr({'ocr': {'limitation': 'unavailable'}}, BINDING, None)['status'], 'FAILED')
        partial = result()
        partial['status'] = 'partial'
        state = {'ocr': {'result': partial}, 'prepared': {'preview': PREVIEW, 'budget': 100000}}
        self.assertEqual(gate.optional_ocr(state, BINDING, None)['status'], 'PARTIAL')
        partial['comments'] = [dict(path='example.py', start_line=1, content='Material concern')]
        with self.assertRaises(gate.GateError):
            gate.optional_ocr(state, BINDING, None)
        partial['comments'] = None
        self.assertEqual(gate.optional_ocr(state, BINDING, None)['status'], 'FAILED')
        previous = result()
        previous['comments'] = [dict(path='example.py', start_line=1, content='Prior concern')]
        with self.assertRaises(gate.GateError):
            gate.optional_ocr({'ocr_history': [{'result': previous}]}, BINDING, None)
        malformed = result()
        malformed['manifest'] = None
        self.assertEqual(gate.optional_ocr({'ocr': {'result': malformed}}, BINDING, None)['status'], 'FAILED')
        nonzero = {'ocr': {'result': result(), 'exit_code': 1}, 'prepared': {'preview': PREVIEW, 'budget': 100000}}
        self.assertEqual(gate.optional_ocr(nonzero, BINDING, None)['status'], 'FAILED')
        warned = result()
        warned['warnings'] = [{'type': 'review_limit_reached'}]
        history = gate.optional_ocr({'ocr_history': [{'result': warned}]}, BINDING, None)
        self.assertEqual(history['prior_attempts'][0]['status'], 'UNVERIFIED')
        self.assertEqual(history['prior_attempts'][0]['warnings'], warned['warnings'])

    def test_ocr_arguments_select_model_and_low_review_effort(self):
        args = gate.ocr_args(BINDING, 100000, None)
        for key, value in (('--model', 'gpt-6-luna'), ('--provider', 'chatgpt'),
                           ('--effort', 'low'), ('--concurrency', '1')):
            self.assertEqual(args[args.index(key) + 1], value)

    def test_finish_without_ocr_requires_local_and_ci_without_ocr_calls(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            root.chmod(0o700)
            state = dict(binding=BINDING, local=[dict(exit_code=0)])
            (root/'state.json').write_text(json.dumps(state))
            def command(*args, **kwargs):
                if args[:3] == ('git', 'rev-parse', '--show-toplevel'):
                    return str(root)
                if args[:3] == ('git', 'rev-parse', '--path-format=absolute'):
                    return str(root)
                if args[:3] == ('git', 'ls-remote', 'origin'):
                    return f'{BASE}\trefs/heads/main'
                self.fail(f'unexpected command: {args}')
            with patch('sys.argv', ['handoff', 'finish', '--ticket', 'WELL-151']), \
                 patch.dict('os.environ', {'CI': 'false', 'GITHUB_ACTIONS': 'false'}), \
                 patch.object(gate, 'ROOT', root), \
                 patch.object(gate, 'worktree', return_value=(BINDING, ['source.py'])), \
                 patch.object(gate, 'command', side_effect=command), \
                 patch.object(gate, 'discover_pr', return_value=PR), \
                 patch.object(gate, 'collect_ci', return_value={'evidence': 'verified'}), \
                 patch('builtins.print') as printed:
                self.assertEqual(gate.main(), 0)
                summary = json.loads(printed.call_args.args[0])
                self.assertEqual(summary['ocr']['status'], 'NOT_RUN')
                self.assertEqual(summary['status'], 'awaiting independent Master Gate')

    def test_actual_clean_committed_and_detached_git_worktrees(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            def git(*args):
                return subprocess.run(['git', '-C', str(root), *args], check=True, capture_output=True, text=True).stdout.strip()
            git('init', '-q')
            git('config', 'user.email', 'test@example.invalid')
            git('config', 'user.name', 'Fixture')
            (root/'file').write_text('base')
            git('add', '.')
            git('commit', '-qm', 'base')
            git('update-ref', 'refs/remotes/origin/main', 'HEAD')
            git('remote', 'add', 'origin', 'git@github.com:Carpe-Diem-Media/NewYou.git')
            (root/'file').write_text('head')
            git('commit', '-qam', 'head')
            with patch.object(gate, 'ROOT', root):
                binding, paths = gate.worktree()
                self.assertEqual(binding['head'], git('rev-parse', 'HEAD'))
                self.assertEqual(paths, ['file'])
                git('checkout', '--detach', '-q')
                self.assertEqual(gate.worktree(), (binding, paths))
                (root/'untracked').write_text('dirty')
                with self.assertRaisesRegex(gate.GateError, 'clean'):
                    gate.worktree()


if __name__ == '__main__':
    unittest.main()


class FullLeaseHandoffFailureTests(unittest.TestCase):
    """Actual private journal, stubbed application commands; no live backend."""
    def test_owned_process_records_exact_launch_and_guarded_effective_argv(self):
        events = []
        parent = SimpleNamespace(fd=7, row={"lease": "a"*32},
                                 record_launch=lambda pid: events.append(("record", pid)))
        argv = [*gate.TEST_MIX, "check"]
        with patch.object(gate.subprocess, "Popen") as popen:
            child = popen.return_value.__enter__.return_value
            child.pid = 12345
            def wait():
                self.assertEqual(events, [("record", child.pid)])
                return 0
            child.wait.side_effect = wait
            result = gate.run_owned(argv, lease=parent, env={}, pass_fds=(parent.fd,))
        expected = gate.full_verification_lease.guarded_shared_command(argv)
        self.assertEqual(result.args, expected)
        self.assertEqual(result.returncode, 0)
        self.assertEqual(popen.call_args.args, (expected,))
        self.assertEqual(popen.call_args.kwargs["env"], {
            gate.full_verification_lease.FD: "7", gate.full_verification_lease.LEASE: "a"*32})
        self.assertEqual(popen.call_args.kwargs["pass_fds"], (7,))

    def test_git_identity_commands_disable_optional_lock_writes(self):
        with patch.object(gate.subprocess, "run", return_value=SimpleNamespace(stdout="")) as invoke:
            gate.command("git", "status", "--porcelain")
            self.assertEqual(invoke.call_args.kwargs["env"]["GIT_OPTIONAL_LOCKS"], "0")
            gate.command("git", "rev-parse", "HEAD")
            self.assertEqual(invoke.call_args.kwargs["env"]["GIT_OPTIONAL_LOCKS"], "0")

    def test_actual_cli_contends_before_any_evidence_directory_or_lock_mutation(self):
        for mode in ("serial", "parallel"):
            for existing in (False, True):
                with self.subTest(mode=mode, existing=existing), tempfile.TemporaryDirectory() as directory:
                    root = Path(directory)
                    evidence = root / "agent-handoff"
                    if existing:
                        evidence.mkdir(mode=0o700)
                        (evidence/"lock").write_bytes(b"original lock bytes")
                        (evidence/"lock").chmod(0o600)
                        (evidence/"state.json").write_bytes(b"existing evidence")
                        (evidence/"state.json").chmod(0o600)
                    args = ['handoff', 'local', '--verification', mode, '--focused',
                            'python3 -m unittest tests.test_foundation_lane_routing']
                    if mode == "parallel":
                        args += ['--approve-parallel']
                    commands = []
                    def command(*argv):
                        commands.append(argv)
                        if argv == ('git','rev-parse','--show-toplevel'):
                            return str(root)
                        if argv == ('git','rev-parse','--path-format=absolute','--git-path','agent-handoff'):
                            return str(evidence)
                        self.fail(f"unexpected command before common lease: {argv[0]}")
                    with patch.object(gate, "ROOT", root), patch("sys.argv", args), patch("sys.stderr"),                          patch.object(gate.parallel_admission, "state_directory", return_value=root/"common"),                          patch.object(gate, "command", side_effect=command),                          patch.object(gate, "worktree", return_value=(BINDING, [])) as identity,                          patch.object(gate, "verify_base") as base, patch.object(gate, "run_local") as run,                          patch.object(gate, "private_output") as output, patch.object(gate, "write_state") as write:
                        with gate.parallel_admission.exclusive():
                            self.assertEqual(gate.main(), 1)
                        identity.assert_called_once()
                        base.assert_called_once_with(BINDING)
                        run.assert_not_called(); output.assert_not_called(); write.assert_not_called()
                    self.assertEqual(len(commands), 2)
                    if existing:
                        self.assertEqual((evidence/"lock").read_bytes(), b"original lock bytes")
                        self.assertEqual((evidence/"state.json").read_bytes(), b"existing evidence")
                    else:
                        self.assertFalse(evidence.exists())

    def exercise(self, kind, code):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            test_path = root / "test/focus_test.exs"
            test_path.parent.mkdir()
            test_path.touch()
            state = root / "state.json"
            binding = BINDING
            focus = ('mise exec -- devcore-project run test -- mix test test/focus_test.exs'
                     if kind == 'focused' else 'python3 -m unittest tests.test_foundation_lane_routing')
            def run(argv, *, cwd, stdout, stderr, **options):
                stdout.write("Result: 1 passed\n" if argv[0] == "mise" else "Ran 1 test in 0.01s\n\nOK\n")
                if kind == "asset" or (kind == "focused" and argv[8] == "test") or (kind == "shared" and argv[-1] == "check"):
                    return SimpleNamespace(returncode=code)
                return SimpleNamespace(returncode=0)
            with patch.object(gate, "ROOT", root), patch("builtins.print"),                  patch.object(gate, "worktree", return_value=(binding, [])),                  patch.object(gate.parallel_admission, "state_directory", return_value=root/"lease"),                  patch.object(gate.full_verification_lease, "require_ordinary_shared"),                  patch.object(gate.local_verification, "supports_serial_tailwind", return_value=kind=="asset"),                  patch.object(gate, "run_owned", side_effect=run):
                with self.assertRaises(gate.GateError):
                    gate.local(state, binding, [], [focus])
                self.assertFalse(state.exists())
                row = gate.full_verification_lease.read(root/"lease")
                self.assertEqual(row["status"], "quarantined")
                self.assertEqual(row["operation"]["kind"], kind)
                self.assertEqual(row["operation"]["phase"], "launch-intent")
            with patch.object(gate.parallel_admission, "state_directory", return_value=root/"lease"):
                with self.assertRaisesRegex(gate.parallel_admission.AdmissionError, "quarantine"):
                    with gate.full_verification_lease.acquire("parallel", binding):
                        self.fail("failed ordinary backend was treated as clean")

    def test_failed_shared_and_interrupted_focused_mix_remain_quarantined(self):
        self.exercise("shared", 1)
        self.exercise("focused", -15)

    def test_failed_asset_preparation_remains_unresolved(self):
        self.exercise("asset", 1)

    def test_final_quarantine_cannot_publish_success_receipt(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            state = root / "state.json"
            def run(argv, *, cwd, stdout, stderr, **options):
                stdout.write("Result: 1 passed\n" if argv[0] == "mise" else "Ran 1 test in 0.01s\n\nOK\n")
                return SimpleNamespace(returncode=0)
            with patch.object(gate, "ROOT", root), patch("builtins.print"),                  patch.object(gate, "worktree", return_value=(BINDING, [])),                  patch.object(gate.parallel_admission, "state_directory", return_value=root/"lease"),                  patch.object(gate.full_verification_lease, "require_ordinary_shared"),                  patch.object(gate.local_verification, "supports_serial_tailwind", return_value=False),                  patch.object(gate.full_verification_lease, "surviving_children", side_effect=[[], [], [123]]),                  patch.object(gate, "run_owned", side_effect=run):
                with self.assertRaisesRegex(gate.parallel_admission.AdmissionError, "no success receipt"):
                    gate.local(state, BINDING, [], ['python3 -m unittest tests.test_foundation_lane_routing'])
                self.assertFalse(state.exists())
                self.assertEqual(gate.full_verification_lease.read(root/"lease")["status"], "quarantined")
