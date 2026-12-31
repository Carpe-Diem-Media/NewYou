"""Deterministic handoff proofs. No network, OCR subscription, or database calls."""
import copy
from collections import Counter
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
        self.mock_begins = []
        @contextmanager
        def lease_fixture(mode, binding, checkout):
            # Pure mock of the durable API; its actual Linux lifecycle is
            # independently covered by test_full_verification_lease.
            owner = ["12345678-1234-1234-1234-123456789abc", 41, "10"]
            engine = [owner[0], 42, "11"]
            row = dict(schema=1, lease="a"*32, owner=owner, mode=mode, checkout=str(checkout),
                       binding=binding, status="active", operation=None)
            def begin(kind, **options):
                self.mock_begins.append(kind)
                op = dict(id=options.pop("operation_id", None) or "b"*32, kind=kind, phase="launch-intent", launch=None, processes_drained=False, **options)
                row["operation"] = op
                return op
            def complete(**_options):
                if row["operation"] is not None:
                    row["operation"].update(phase="clean", processes_drained=True)
            def record_launch(_pid):
                row["operation"]["launch"] = engine
            with gate.parallel_admission.exclusive() as fd:
                yield SimpleNamespace(fd=fd, row=row, begin=begin, load=lambda:row,
                                      complete=complete, expect_success=lambda: None,
                                      environment=lambda **_k: dict(os.environ), record_launch=record_launch,
                                      planned_parallel_environment=lambda _id: dict(os.environ),
                                      parallel_launch_attempted=lambda _id: None)
                row["status"] = "clean"
        self.enterContext(patch.object(gate.full_verification_lease, 'acquire', side_effect=lease_fixture))
        self.enterContext(patch.object(gate.full_verification_lease, 'require_ordinary_shared'))
        self.select_engine = self.enterContext(patch.object(
            gate.local_verification, 'select_executable',
            return_value=gate.local_verification.EngineSelection('/reviewed/devcore-project', gate.local_verification.legacy_pin())))

    def test_serial_selection_refuses_old_engine_marker_before_focus(self):
        with tempfile.TemporaryDirectory() as dirname:
            path = Path(dirname)/"state.json"
            self.select_engine.side_effect = ValueError("archive independently clean exact profiles")
            with patch.object(gate.subprocess, "run") as run, self.assertRaisesRegex(ValueError, "archive"):
                gate.local(path, BINDING, [], ["python3 -m unittest tests.test_devcore_verification"])
            run.assert_not_called()
            self.assertFalse(path.exists())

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
            for port in (5432, 55432, 55433, 55438, *gate.parallel_admission.EIGHT_PORTS):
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
                    self.assertEqual(run.call_args.kwargs, {"verification": "serial", "exact_workers": None})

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
                 patch.object(gate.local_verification, "select_executable", return_value=gate.local_verification.EngineSelection("/reviewed/devcore-project", gate.local_verification.legacy_pin())), \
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
                 patch.object(gate.local_verification, "select_executable", return_value=gate.local_verification.EngineSelection("/reviewed/devcore-project", gate.local_verification.legacy_pin())), \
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
                     patch.object(gate.local_verification, "select_executable",
                                  return_value=gate.local_verification.EngineSelection(
                                      "/reviewed/devcore-project", gate.local_verification.legacy_pin())), \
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
                     patch.object(gate.local_verification, "select_executable",
                                  return_value=gate.local_verification.EngineSelection(
                                      "/reviewed/devcore-project", gate.local_verification.legacy_pin())), \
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
                     patch.object(gate.local_verification, "select_executable",
                                  return_value=gate.local_verification.EngineSelection(
                                      "/reviewed/devcore-project", gate.local_verification.legacy_pin())), \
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
                                                      BASE, 17, False, pin=gate.local_verification.legacy_pin(),
                                                      exact_workers=None, run=execution, witness=None)

    @patch.object(gate.parallel_admission, "gethostname", return_value="jc-kubuntu")
    def test_exact_eight_rejects_older_pin_before_focus_and_disallows_other_worker_modes(self, _host):
        focused = ["python3 -m unittest tests.test_devcore_verification"]
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory) / "state.json"
            for options in ({}, {"verification": "parallel"}, {"verification": "parallel", "parallel_approved": True,
                            "workers": 2}, {"verification": "parallel", "parallel_approved": True, "four_or_two": True}):
                with self.subTest(options=options), patch.object(gate.subprocess, "run") as invoke:
                    with self.assertRaises(ValueError):
                        gate.local(state, BINDING, [], focused, exact_workers=8, **options)
                    invoke.assert_not_called()
            with (patch.object(gate.parallel_admission, "exclusive", return_value=nullcontext(7)),
                  patch.object(gate.local_verification, "select_executable",
                               side_effect=ValueError(f"exact-eight requires reviewed DevCore {gate.parallel_admission.EIGHT_VERSION}")) as select,
                  patch.object(gate.parallel_admission, "observe") as observe,
                  patch.object(gate.subprocess, "run") as invoke):
                with self.assertRaisesRegex(ValueError, "requires reviewed DevCore"):
                    gate.local(state, BINDING, [], focused, verification="parallel", parallel_approved=True,
                               exact_workers=8)
                select.assert_called_once_with(exact_workers=8)
                observe.assert_not_called()
                invoke.assert_not_called()
                self.assertFalse(state.exists())

    @patch.object(gate.parallel_admission, "gethostname", return_value="jc-kubuntu")
    def test_exact_eight_requests_only_eight_and_retains_observer_and_pin(self, _host):
        focused = ["python3 -m unittest tests.test_devcore_verification"]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            state = root / "state.json"
            execution = root / "owned-generation"
            setup = gate.local_verification.EngineSelection("/reviewed/devcore-project",
                                                            gate.parallel_admission.eight_pin())
            immediate = {"available_bytes": 22 * 1024**3}
            def focus(argv, *, cwd, stdout, stderr, **options):
                self.assertEqual(argv, focused[0].split())
                stdout.write("Ran 1 test in 0.01s\n\nOK\n")
                return SimpleNamespace(returncode=0)
            def engine(argv, output, options, witness, *_, **metadata):
                self.assertEqual(argv[-4:], ["--wait", "1", "--exact-workers", "8"])
                self.assertEqual(options["pass_fds"], (7,))
                self.assertIn("env", options)
                self.assertTrue(witness.name.startswith("exact-eight-launch-"))
                lease = metadata["lease"]
                self.assertEqual(lease.row["operation"]["kind"],"focused")
                lease.begin("parallel", profile=gate.parallel_admission.EXACT_EIGHT,
                            engine_pin=gate.parallel_admission.eight_pin(), operation_id=metadata["operation_id"])
                lease.record_launch(42)
                proof = dict(handoff=lease.row["owner"], engine=lease.row["operation"]["launch"],
                             lease_binding={"lease":lease.row["lease"], "operation":lease.row["operation"]["id"]}, generation="a"*32)
                gate.parallel_admission.save_private_observation(witness, proof)
                return 0, proof
            with (patch.object(gate, "ROOT", root), patch("builtins.print"),
                  patch.object(gate, "worktree", return_value=(BINDING, [])), patch.object(gate, "verify_base"),
                  patch.object(gate.parallel_admission, "exclusive", return_value=nullcontext(7)),
                  patch.object(gate.parallel_admission, "observe", side_effect=lambda rows: rows.append({})),
                  patch.object(gate.parallel_admission, "check_eight_window"),
                  patch.object(gate.parallel_admission, "check_eight_immediate"),
                  patch.object(gate.parallel_admission, "preflight_age", return_value=0),
                  patch.object(gate.parallel_admission, "recheck", return_value=immediate),
                  patch.object(gate.parallel_admission, "bind_launch") as bind,
                  patch.object(gate.local_verification, "select_executable", return_value=setup),
                  patch.object(gate.local_verification, "evidence_directory", return_value=(execution, {})),
                  patch.object(gate.local_verification, "response", return_value={}),
                  patch.object(gate.local_verification, "validate_receipt", side_effect=lambda *a,**k: {"workers":8,"witness":str(k["witness"])}) as validate,
                  patch.object(gate, "run_owned", side_effect=focus),
                  patch.object(gate, "run_exact_eight", side_effect=engine) as launch):
                receipt = gate.local(state, BINDING, [], focused, verification="parallel", parallel_approved=True,
                                     exact_workers=8)
            launch.assert_called_once()
            self.assertEqual(bind.call_args.kwargs["exact_workers"], 8)
            self.assertEqual(bind.call_args.kwargs["engine_pin"], gate.parallel_admission.eight_pin())
            self.assertEqual(validate.call_args.kwargs["exact_workers"], 8)
            self.assertEqual(validate.call_args.kwargs["pin"], gate.parallel_admission.eight_pin())
            saved = Path(receipt["local"][-1]["parallel"]["preflight"])
            self.assertEqual(json.loads(saved.read_text())["observer_generation"], "a" * 32)
            terminal = receipt["local"][-1]["parallel"]["terminal_lease"]
            self.assertEqual(terminal["status"], "clean")
            self.assertEqual(terminal["operation"]["launch"][1], 42)
            self.assertTrue(terminal["operation"]["processes_drained"])

    def test_exact_eight_observer_failure_stops_only_its_engine_without_retry(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            process = unittest.mock.Mock(pid=42)
            process.poll.return_value = None
            process.wait.return_value = 1
            engine_identity = ["boot",42,"1"]
            op = dict(id="b"*32, kind="parallel", profile=gate.parallel_admission.EXACT_EIGHT,
                      engine_pin=gate.parallel_admission.eight_pin(), launch=engine_identity)
            mock_lease = SimpleNamespace(row={"lease":"a"*32}, begin=unittest.mock.Mock(),
                                         parallel_launch_attempted=unittest.mock.Mock(), record_launch=unittest.mock.Mock(),
                                         parallel_not_started=unittest.mock.Mock(), load=lambda:{"operation":op})
            with (patch.object(gate, "ROOT", root), patch.object(gate.subprocess, "Popen", return_value=process) as launch,
                  patch.object(gate.parallel_admission, "require_clean_cache_publication"),
                  patch.object(gate.parallel_admission, "process_identity", return_value=["boot",42,"1"]),
                  patch.object(gate.os, "pidfd_open", return_value=99), patch.object(gate.os, "close"),
                  patch.object(gate.signal, "pidfd_send_signal") as forward,
                  patch.object(gate.parallel_admission, "observe_eight_engine",
                               side_effect=ValueError("observer failed")) as observe):
                with self.assertRaisesRegex(ValueError, "observer failed"):
                    gate.run_exact_eight(["pinned-engine"], None, {"pass_fds": (7,)},
                                         root / "witness.json", {"head": HEAD, "tree": BINDING["tree"]},
                                         17, False, {}, {}, preflight={}, lease=mock_lease, operation_id=op["id"])
            launch.assert_called_once()
            mock_lease.begin.assert_called_once()
            mock_lease.parallel_launch_attempted.assert_called_once_with(op["id"])
            mock_lease.record_launch.assert_called_once_with(42)
            mock_lease.parallel_not_started.assert_not_called()
            observe.assert_called_once()
            forward.assert_called_once_with(99, signal.SIGTERM)
            process.wait.assert_called_once_with(timeout=90)

    @patch.object(gate.parallel_admission, "gethostname", return_value="jc-kubuntu")
    def test_known_bind_and_preflight_output_failures_never_record_parallel_launch_intent(self, _host):
        focused=["python3 -m unittest tests.test_devcore_verification"]
        for exact in (None,8):
            for failure in ("bind", "write"):
                with self.subTest(exact=exact,failure=failure), tempfile.TemporaryDirectory() as directory:
                    root=Path(directory); state=root/"state.json"
                    setup=gate.local_verification.EngineSelection("/reviewed/devcore-project", gate.parallel_admission.eight_pin() if exact else gate.local_verification.legacy_pin())
                    self.mock_begins.clear()
                    real_write=gate.write_state
                    def write(path,value):
                        if failure=="write" and value.get("status") in ("admitted","engine-observing"):
                            raise OSError("prelaunch write failed")
                        return real_write(path,value)
                    def focus(argv, *, stdout, **kwargs):
                        stdout.write("Ran 1 test in 0.01s\n\nOK\n")
                        return SimpleNamespace(returncode=0)
                    with (patch.object(gate,"ROOT",root),patch("builtins.print"),
                          patch.object(gate,"worktree",return_value=(BINDING,[])),patch.object(gate,"verify_base"),
                          patch.object(gate.local_verification,"select_executable",return_value=setup),
                          patch.object(gate.parallel_admission,"observe",side_effect=lambda rows:rows.append({})),
                          patch.object(gate.parallel_admission,"check_eight_window"),patch.object(gate.parallel_admission,"check_eight_immediate"),
                          patch.object(gate.parallel_admission,"preflight_age",return_value=0),
                          patch.object(gate.parallel_admission,"recheck",return_value={}),
                          patch.object(gate.parallel_admission,"bind_launch",side_effect=ValueError("prelaunch bind failed") if failure=="bind" else None),
                          patch.object(gate,"write_state",side_effect=write),patch.object(gate,"run_owned",side_effect=focus) as ran,
                          patch.object(gate,"run_exact_eight") as engine):
                        with self.assertRaisesRegex((ValueError,OSError),"prelaunch"):
                            gate.local(state,BINDING,[],focused,verification="parallel",parallel_approved=True,exact_workers=exact)
                    self.assertEqual(self.mock_begins,["focused"])
                    ran.assert_called_once();engine.assert_not_called();self.assertFalse(state.exists())

    def test_exact_engine_deterministic_prelaunch_failures_never_call_popen(self):
        for failure in ("cache", "cancel-before-intent", "cancel-after-intent"):
            with self.subTest(failure=failure), tempfile.TemporaryDirectory() as directory:
                root=Path(directory); handlers={}
                def register(sig,handler):
                    old=handlers.get(sig,signal.SIG_DFL);handlers[sig]=handler;return old
                def check():
                    if failure=="cache": raise ValueError("pending cache")
                    if failure=="cancel-before-intent": handlers[signal.SIGTERM](signal.SIGTERM,None)
                def begin(*args,**kwargs):
                    if failure=="cancel-after-intent":handlers[signal.SIGTERM](signal.SIGTERM,None)
                fake=SimpleNamespace(begin=unittest.mock.Mock(side_effect=begin),parallel_not_started=unittest.mock.Mock(),parallel_launch_attempted=unittest.mock.Mock())
                operation="b"*32
                with (patch.object(gate,"ROOT",root),patch.object(gate.signal,"signal",side_effect=register),
                      patch.object(gate.parallel_admission,"require_clean_cache_publication",side_effect=check),
                      patch.object(gate.subprocess,"Popen") as popen):
                    with self.assertRaises((ValueError,KeyboardInterrupt)):
                        gate.run_exact_eight(["engine"],None,{},root/"witness.json",{},17,False,{}, {},
                                             preflight={},lease=fake,operation_id=operation)
                if failure=="cancel-after-intent":
                    fake.begin.assert_called_once();fake.parallel_not_started.assert_called_once_with(operation)
                else:
                    fake.begin.assert_not_called();fake.parallel_not_started.assert_not_called()
                fake.parallel_launch_attempted.assert_not_called();popen.assert_not_called()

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


class HostedFirstTests(unittest.TestCase):
    """Pure source/JSON contracts: no GitHub, local DB, OCR or test runner."""
    def setUp(self):
        self.hosted = gate.hosted_verification
        self.head, self.base, self.tree, self.candidate = "a"*40, "b"*40, "c"*40, "d"*40
        self.author = dict(login=gate.newyou_attest.AGENT_LOGIN, id=gate.newyou_attest.AGENT_ID)
        self.reviewer = dict(login=gate.newyou_attest.FOUNDER_LOGIN, id=gate.newyou_attest.FOUNDER_ID)
        self.repo = dict(id=self.hosted.REPO_ID, full_name=self.hosted.REPO)
        self.pr = dict(number=71, user=self.author, draft=True, state="open", merged=False, merge_commit_sha=self.candidate,
                       base=dict(sha=self.base, ref="main", repo=self.repo),
                       head=dict(sha=self.head, ref="well/71", repo=self.repo))
        self.facts = dict(head=self.head, base=self.base, candidate=self.candidate, tree=self.tree, run=701, attempt=1)
        self.binding = dict(head=self.head, base=self.base, merge_base=self.base, tree=self.tree)
        self.ci = dict(pr=71, head=self.head, base=self.base, tree=self.tree, candidate=self.candidate,
                       run_id=701, run_attempt=1, run_event="pull_request", candidate_parents=[self.base, self.head],
                       repository=self.repo, check_suite_id=801, named_ref_witnesses=True)
        self.files = {f"test/new_you/commerce/item_{n}_test.exs": str(n)*40 for n in range(1,9)}
        self.identities = [[file, "Elixir.NewYou.ExampleTest", f"test {n}", ""] for n,file in enumerate(self.files)]
        self.requirements = [dict(criterion="AC-01", tests=[self.identities[0]], steps=[])]
        self.scope = dict(schema=self.hosted.SCHEMA, ticket="WELL-71", plane_decision="1"*8+"-"+"1"*4+"-"+"1"*4+"-"+"1"*4+"-"+"1"*12,
                          binding=self.facts, decision="eligible", local_required=False, unresolved_holds=False,
                          unknown_or_manual_required=False, local_only_coverage_unaffected=True, requirements=self.requirements)
        self.run = dict(id=701, run_attempt=1, status="completed", conclusion="success", event="pull_request",
                        head_sha=self.head, check_suite_id=801, path=".github/workflows/foundation-integrity.yml",
                        actor=self.author, updated_at="2026-12-30T09:01:00Z",
                        pull_requests=[dict(number=71, base=self.pr["base"], head=self.pr["head"])])
        self.review = dict(id=17, user=self.reviewer, state="COMMENTED", commit_id=self.head,
                           submitted_at="2026-12-30T09:02:00Z",
                           html_url=f"https://github.com/{self.hosted.REPO}/pull/71#pullrequestreview-17")
        self.jobs = {}
        for n,name in enumerate((self.hosted.DISCOVERY, self.hosted.COVERAGE, self.hosted.STUDIO,
                                 *(f"Application CI / Test shard {n}" for n in range(1,9))),1):
            self.jobs[name] = dict(id=n, name=name, status="completed", conclusion="success",
                                   run_id=701, run_attempt=1, head_sha=self.head, runner_name="GitHub Actions synthetic",
                                   runner_group_name="GitHub Actions", started_at="2026-12-30T09:00:00Z",
                                   completed_at="2026-12-30T09:01:00Z", steps=[])
        self.ci["jobs"] = [{k:row[k] for k in ("id","name","status","conclusion")} for row in self.jobs.values()]
        metadata = dict(self.hosted.artifact_binding(self.pr,self.ci), seed=123, allocation="d"*64,
                        runner=self.jobs[self.hosted.DISCOVERY]["runner_name"])
        self.plan = dict(seed=123, files=self.files, identities=self.identities, shards=[[f] for f in self.files])
        self.events = [dict(kind="declared", identity=row) for row in self.identities] + [
            dict(kind="suite", mode="discover", seed=123, max_cases=1)]
        self.report = dict(metadata, verdict="complete", version=1, tests=8,
                           files={f:dict(blob=b,us=1) for f,b in self.files.items()},
                           shards=[dict(shard=n,job=self.jobs[f"Application CI / Test shard {n}"]["id"]) for n in range(1,9)])
        self.metadata = metadata
        studio_ci = self.hosted.exunit_ci
        self.studio_ids = [list(row) for row in sorted(studio_ci.studio_identities())]
        registered = [dict(kind="declared", identity=row) for row in self.studio_ids]
        self.studio_discovery = registered + [dict(kind="suite",mode="discover",seed=studio_ci.STUDIO_SEED,max_cases=1)]
        self.studio_execution = registered + [dict(kind="finished",identity=row,status="passed",us=1) for row in self.studio_ids] + [
            dict(kind="module",file=studio_ci.STUDIO_FILE,status="passed",us=17),
            dict(kind="suite",mode="execute",seed=studio_ci.STUDIO_SEED,max_cases=1)]
        studio_hash = studio_ci.studio_inventory(self.studio_discovery,self.studio_execution)
        self.tracked = dict(self.files,**{studio_ci.STUDIO_FILE:"a"*40})
        self.studio_metadata = dict(self.hosted.artifact_binding(self.pr,self.ci),
            runner=self.jobs[self.hosted.STUDIO]["runner_name"],seed=studio_ci.STUDIO_SEED,
            port=studio_ci.STUDIO_PORT,postgres_version=180006,file=studio_ci.STUDIO_FILE,blob="a"*40,
            allocation="e"*64,container="f"*64,controls=studio_ci.STUDIO_CONTROLS,inventory_sha256=studio_hash)
        self.studio_cleanup = dict(allocation="e"*64,container="f"*64,port=studio_ci.STUDIO_PORT,
            database_identity_verified=True,owned_id_absent=True,allocation_label_absent=True,
            owned_name_absent=True,loopback_port_free=True)
        self.report["studio"] = dict(tests=17,file=studio_ci.STUDIO_FILE,blob="a"*40,seed=studio_ci.STUDIO_SEED,
                                     inventory_sha256=studio_hash,allocation="e"*64,cleanup=True)
        self.studio_summary = dict(tests=17,inventory_sha256=studio_hash,cleanup=True)
        self.studio_raw = {"job.json":json.dumps(self.studio_metadata).encode(),
                           "cleanup.json":json.dumps(self.studio_cleanup).encode(),
                           "discover.jsonl":"\n".join(json.dumps(r) for r in self.studio_discovery).encode(),
                           "execute.jsonl":"\n".join(json.dumps(r) for r in self.studio_execution).encode()}
        self.paths = [next(iter(self.files))]
        self.changes = {self.paths[0]: {"mode":"100644", "blob":self.files[self.paths[0]], "action":"M"}}

    def scope_review(self, scope=None, review=None, run=None):
        row = dict(self.review if review is None else review, body=json.dumps(self.scope if scope is None else scope))
        return self.hosted.scope_review(row,self.pr,"WELL-71",self.facts,self.run if run is None else run)

    def check_coverage(self, plan=None, report=None, events=None, requirements=None, metadata=None, changes=None, studio=None):
        raw = {"job.json":json.dumps(self.metadata if metadata is None else metadata).encode(),
               "plan.json":json.dumps(self.plan if plan is None else plan).encode(),
               "events.jsonl":"\n".join(json.dumps(r) for r in (self.events if events is None else events)).encode()}
        proof = {"report.json":json.dumps(self.report if report is None else report).encode()}
        return self.hosted.coverage(raw,proof,self.studio_raw if studio is None else studio,
                                    self.pr,self.ci,self.jobs,self.tracked,
                                    self.requirements if requirements is None else requirements, self.changes if changes is None else changes)

    def test_conservative_ordinary_scope_and_known_disposable_gap(self):
        self.assertEqual(self.hosted.ordinary_paths(["mix.lock"],71), (True,True))
        self.assertEqual(self.hosted.ordinary_paths(["lib/new_you/commerce/quote.ex",
            "test/new_you/commerce/quote_test.exs","docs/development/knowledge/commerce.quote.json"],71),(True,True))
        for path in ("tools/architecture/guard.exs","tools/hosted_verification.py",
                     "tools/full_verification_lease.py", "tools/disposable_test.sh",
                     "tests/test_full_verification_lease.py",
                     ".agents/skills/code-change-verification/scripts/handoff.py",
                     ".devcore/README.md", "AGENTS.md",
                     ".github/workflows/application-ci.yml",".devcore/verify",
                     "lib/new_you/programmes.ex","test/new_you/programmes/studio_proof_test.exs",
                     "lib/new_you/identity/token.ex","lib/new_you/audit/record.ex",
                     "lib/new_you/local_config.ex","test/support/ci_exunit_formatter.ex",
                     "docs/development/knowledge/capability.schema.json","unknown.py",
                     "docs/development/knowledge/identity.recovery.json",
                     "docs/development/knowledge/programmes.studio_authority.json",
                     "docs/development/knowledge/audit.example.json",
                     "priv/repo/migrations/20261229183222_well558_receipts.exs",
                     "priv/repo/migrations/20261229183311_well558_events.exs",
                     "priv/repo/migrations/20261229182811_well558_programmes.exs",
                     "priv/repo/migrations/20261229183005_well558_studio.exs",
                     "priv/repo/migrations/20261230044322_well558_studio_rejections.exs",
                     "priv/repo/migrations/20261230050000_unrelated_name.exs",
                     "lib/new_you/commerce/README.md","lib/new_you/commerce/unknown.py",
                     "test/assets/operations_search_test.mjs",
                     "test/new_you/_test.exs","test/new_you/commerce/_test.exs",
                     "test/new_you_web/_test.exs","test/new_you_web/controllers/_test.exs",
                     "lib/new_you/commerce/../programmes/one.ex",".tool-versions"):
            with self.subTest(path=path), self.assertRaises(ValueError):
                self.hosted.ordinary_paths([path],71)


    def test_raw_scope_rejects_symlink_gitlink_mode_change_and_deleted_test(self):
        p = self.paths[0]
        def raw(old="100644",new="100644",old_blob="a"*40,new_blob=None,status="M",path=p):
            return f":{old} {new} {old_blob} {new_blob or self.files[p]} {status}\0{path}\0"
        self.assertEqual(self.hosted.change_modes(raw(),[p]),self.changes)
        for invalid in (raw(new="120000",status="T"), raw(old="120000",status="T"),
                        raw(new="160000",status="T"),raw(old="100755"),raw(new="100755"),
                        raw(new="000000",new_blob="0"*40,status="D"),raw(status="R100"),
                        raw(path="unlisted"),raw()+raw()):
            with self.subTest(raw_case=invalid[:21]),self.assertRaises(ValueError):
                self.hosted.change_modes(invalid,[p])

    def test_every_changed_test_must_be_present_even_if_mapped_other_test_is_covered(self):
        absent_path="test/new_you/commerce/conditionally_missing_test.exs"
        for changes in ({absent_path:dict(mode="100644",blob="e"*40,action="M")},
                        {self.paths[0]:dict(mode="100644",blob="e"*40,action="M")},
                        {self.paths[0]:dict(mode="000000",blob="0"*40,action="D")}):
            with self.subTest(changes=changes),self.assertRaisesRegex(ValueError,"changed test absent"):
                self.check_coverage(changes=changes)

    def test_only_hosted_collector_can_accept_stale_informational_base_with_witness(self):
        pr=dict(PR,base=dict(PR["base"],sha="e"*40))
        paths=["test/new_you/commerce/quote_test.exs"]
        run=dict(id=701,status="completed",conclusion="success",pull_requests=[dict(number=232)])
        evidence=ci_evidence(*FOUNDATION_JOBS,*APPLICATION_JOBS)
        with patch.object(gate,"discover_pr",return_value=pr), \
             patch.object(gate,"api",return_value=dict(total_count=1,workflow_runs=[run])), \
             patch.object(gate.ci_attestation,"collect",return_value=dict(evidence,named_ref_witnesses=True)):
            with self.assertRaisesRegex(ValueError,"stale local origin"):
                gate.collect_ci(BINDING,paths,232)
            self.assertEqual(gate.collect_ci(BINDING,paths,232,witnessed_base=True)["pr"],232)
        with patch.object(gate,"discover_pr",return_value=pr), \
             patch.object(gate,"api",return_value=dict(total_count=1,workflow_runs=[run])), \
             patch.object(gate.ci_attestation,"collect",return_value=evidence):
            with self.assertRaisesRegex(ValueError,"base discrepancy"):
                gate.collect_ci(BINDING,paths,232,witnessed_base=True)

    def test_independent_scope_is_exact_positive_not_generic_override(self):
        self.assertEqual(self.scope_review(),self.scope)
        for changes in (dict(local_required=True),dict(unresolved_holds=True),dict(unknown_or_manual_required=True),
                        dict(local_only_coverage_unaffected=False),dict(decision="unknown"),dict(requirements=[]),
                        dict(binding=dict(self.facts,base="f"*40)),dict(binding=dict(self.facts,attempt=True)),
                        dict(plane_decision="quoted green"),dict(ticket="WELL-99")):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                self.scope_review(dict(self.scope,**changes))
        for review in (dict(self.review,user=self.author),dict(self.review,state="APPROVED"),
                       dict(self.review,commit_id="e"*40),dict(self.review,submitted_at="2026-12-30T09:00:00Z")):
            with self.subTest(review=review), self.assertRaises(ValueError):
                self.scope_review(review=review)
        with self.assertRaises(ValueError):
            self.hosted.scope_review(dict(self.review,body='green CI'),self.pr,"WELL-71",self.facts,self.run)


    def test_newer_independent_review_cannot_be_hidden_by_old_scope_id(self):
        review = dict(self.review, body=json.dumps(self.scope))
        self.hosted.require_scope_current(lambda _: [review], self.pr, review)
        for later in (dict(review,id=18,state="CHANGES_REQUESTED"),
                      dict(review,id=18,state="DISMISSED"),
                      dict(review,id=18,body=self.hosted.SCHEMA+" revised")):
            with self.subTest(state=later["state"]), self.assertRaises(ValueError):
                self.hosted.require_scope_current(lambda _: [review,later], self.pr, review)
        with self.assertRaises(ValueError):
            self.hosted.require_scope_current(lambda _: [], self.pr, review)

    def test_exact_signed_head_and_current_preview(self):
        self.assertEqual(self.hosted.exact_binding(self.binding,self.ci,self.pr),self.facts)
        for binding in (dict(self.binding,merge_base="f"*40),dict(self.binding,tree="f"*40)):
            with self.assertRaises(ValueError):
                self.hosted.exact_binding(binding,self.ci,self.pr)
        with self.assertRaises(ValueError):
            self.hosted.exact_binding(self.binding,dict(self.ci,run_event="push"),self.pr)
        signed = dict(sha=self.head,committer=self.author,
                      commit=dict(tree=dict(sha=self.tree),verification=dict(verified=True,reason="valid")))
        self.assertEqual(self.hosted.signed_author(lambda _:signed,self.pr,self.binding),self.author["login"])
        signed["commit"]["verification"]["verified"]=False
        with self.assertRaises(ValueError):
            self.hosted.signed_author(lambda _:signed,self.pr,self.binding)

    def test_actual_run_attempt_and_required_step_must_be_current(self):
        response = dict(total_count=len(self.jobs),jobs=list(self.jobs.values()))
        def api(path):
            return self.run if path.endswith("/701") else response
        self.assertEqual(self.hosted.exact_run_jobs(api,self.pr,self.ci)[1],self.jobs)
        for field,value in (("status","in_progress"),("conclusion","failure"),
                            ("run_attempt",2),("event","push"),("head_sha","f"*40)):
            with self.subTest(field=field), patch.dict(self.run,{field:value}), self.assertRaises(ValueError):
                self.hosted.exact_run_jobs(api,self.pr,self.ci)
        with patch.dict(response,total_count=99), self.assertRaises(ValueError):
            self.hosted.exact_run_jobs(api,self.pr,self.ci)
        with patch.dict(self.jobs[self.hosted.DISCOVERY],runner_group_name="self-hosted"), self.assertRaises(ValueError):
            self.hosted.exact_run_jobs(api,self.pr,self.ci)

    def test_exact_artifact_coverage_and_mapped_identity(self):
        self.assertEqual(self.check_coverage(),dict(tests=8,files=8,shards=8,seed=123,studio=self.studio_summary,criteria=1))
        bad_plans = (
            dict(self.plan,identities=self.identities[:-1]),
            dict(self.plan,identities=self.identities+[self.identities[0]]),
            dict(self.plan,shards=self.plan["shards"][:-1]+self.plan["shards"][:1]),
            dict(self.plan,files=dict(self.files,**{next(iter(self.files)):"f"*40})),
        )
        for plan in bad_plans:
            with self.subTest(plan_index=bad_plans.index(plan)), self.assertRaises(ValueError):
                self.check_coverage(plan=plan)
        for changes in (dict(tests=7),dict(verdict="partial"),dict(tree="f"*40),dict(run=99),dict(attempt=2),
                        dict(shards=self.report["shards"][:-1]+self.report["shards"][:1])):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                self.check_coverage(report=dict(self.report,**changes))
        with self.assertRaises(ValueError):
            self.check_coverage(metadata=dict(self.metadata,head="f"*40))
        with self.assertRaises(ValueError):
            self.check_coverage(events=self.events[:-1])
        absent = [["test/new_you/programmes/studio_proof_test.exs","Elixir.NewYou.StudioProof","test actual absent",""]]
        with self.assertRaisesRegex(ValueError,"absent"):
            self.check_coverage(requirements=[dict(criterion="AC",tests=absent,steps=[])])
        with self.assertRaises(ValueError):
            self.check_coverage(requirements=[dict(criterion="AC",tests=[self.identities[0]]*2,steps=[])])


    def test_studio_required_separate_owned_coverage_and_mapped_identity(self):
        self.assertEqual(self.check_coverage()["studio"],self.studio_summary)
        mapped = [dict(criterion="AC",tests=[self.studio_ids[0]],steps=[])]
        self.assertEqual(self.check_coverage(requirements=mapped)["criteria"],1)
        for altered in (dict(self.studio_metadata,blob="b"*40),dict(self.studio_metadata,attempt=2),
                        dict(self.studio_metadata,allocation=self.metadata["allocation"]),
                        dict(self.studio_metadata,controls=dict(self.studio_metadata["controls"],wrong_marker_rejected=False)),
                        dict(self.studio_metadata,port=55433),dict(self.studio_metadata,seed=123)):
            with self.subTest(metadata=altered),self.assertRaises(ValueError):
                self.check_coverage(studio=dict(self.studio_raw,**{"job.json":json.dumps(altered).encode()}))
        with self.assertRaises(ValueError):
            self.check_coverage(studio=dict(self.studio_raw,**{"cleanup.json":json.dumps(dict(self.studio_cleanup,loopback_port_free=False)).encode()}))
        with self.assertRaises(ValueError):
            self.check_coverage(studio=dict(self.studio_raw,**{"execute.jsonl":"\n".join(json.dumps(r) for r in self.studio_execution[:-1]).encode()}))
        with self.assertRaises(ValueError):
            self.check_coverage(studio=dict(self.studio_raw,**{"discover.jsonl":"\n".join(json.dumps(r) for r in
                [self.studio_discovery[0],*self.studio_discovery]).encode()}))
        for report in (dict(self.report,studio=None),dict(self.report,studio=dict(self.report["studio"],cleanup=False)),
                       dict(self.report,studio=dict(self.report["studio"],tests=16))):
            with self.assertRaises(ValueError):
                self.check_coverage(report=report)
        # A successful separate Studio case never licenses a direct changed
        # test scope that otherwise lacks ordinary exact discovery.
        with self.assertRaisesRegex(ValueError,"changed test absent"):
            self.check_coverage(changes={self.hosted.exunit_ci.STUDIO_FILE:
                dict(action="M",blob=self.tracked[self.hosted.exunit_ci.STUDIO_FILE],mode="100644")})

    def test_mapped_required_step_cannot_be_missing_or_skipped(self):
        name, step = "Application CI / mix check.deep","Run slower engineering gate"
        self.jobs[name] = dict(status="completed",conclusion="success",
                               steps=[dict(name=step,status="completed",conclusion="success")])
        requirement = [dict(criterion="AC",tests=[],steps=[[name,step]])]
        self.assertEqual(self.check_coverage(requirements=requirement)["criteria"],1)
        with patch.dict(self.jobs[name]["steps"][0],conclusion="skipped"),self.assertRaises(ValueError):
            self.check_coverage(requirements=requirement)
        with self.assertRaises(ValueError):
            self.check_coverage(requirements=[dict(criterion="AC",tests=[],steps=[[name,"quoted green"]])])

    def test_authenticated_artifact_role_origin_attempt_and_digest(self):
        import hashlib, io, zipfile
        from unittest.mock import patch
        def make(label,job):
            data=io.BytesIO()
            names=(("plan.json","job.json","events.jsonl") if "plan" in label else
                   self.hosted.STUDIO_ENTRIES if "studio" in label else ("report.json",))
            with zipfile.ZipFile(data,"w") as archive:
                for name in names: archive.writestr(name,"{}")
            body=data.getvalue()
            return (dict(id=11 if "plan" in label else 13 if "studio" in label else 12,name=label+"-attempt-1",expired=False,
                         size_in_bytes=len(body),digest="sha256:"+hashlib.sha256(body).hexdigest(),
                         workflow_run=dict(id=701,repository_id=self.hosted.REPO_ID,
                                           head_repository_id=self.hosted.REPO_ID,head_sha=self.head,head_branch="well/71"),
                         created_at="2026-12-30T09:00:30Z"),body,names)
        a,b,c=make("application-evidence-plan",self.hosted.DISCOVERY),make("application-timings",self.hosted.COVERAGE),make("studio-proof",self.hosted.STUDIO)
        items=dict(total_count=3,artifacts=[a[0],b[0],c[0]])
        self.assertEqual(self.hosted.run_artifacts(lambda _:items,self.pr,self.ci,self.jobs),[a[0],b[0],c[0]])
        with self.assertRaises(ValueError):
            self.hosted.run_artifacts(lambda _:dict(total_count=2,artifacts=[a[0],b[0]]),self.pr,self.ci,self.jobs)
        with patch.object(self.hosted.subprocess,"run",return_value=SimpleNamespace(stdout=a[1])):
            self.assertEqual(set(self.hosted.archive_data(a[0],a[2])),set(a[2]))
            with self.assertRaises(ValueError):
                self.hosted.archive_data(dict(a[0],digest="sha256:"+"0"*64),a[2])
            with self.assertRaises(ValueError):
                self.hosted.archive_data(a[0],("unexpected.json",))
        for changes in (dict(expired=True),dict(created_at="2026-12-30T08:59:00Z"),
                        dict(name="application-evidence-plan-attempt-2"),
                        dict(workflow_run=dict(a[0]["workflow_run"],id=700))):
            with patch.dict(a[0],changes),self.assertRaises(ValueError):
                self.hosted.run_artifacts(lambda _:items,self.pr,self.ci,self.jobs)


    def test_complete_hosted_finish_provider_contract_and_final_drift(self):
        import hashlib, io, zipfile
        hosted=self.hosted
        paths=[*self.paths,"mix.lock"]
        changes=dict(self.changes,**{"mix.lock":{"mode":"100644","blob":"f"*40,"action":"M"}})
        review=dict(self.review,body=json.dumps(self.scope))
        # Match the established provider rules exactly, not a mocked PASS.
        repository=dict(self.repo,private=False,visibility="public",default_branch="main")
        branch=dict(name="main",protected=True)
        pull_parameters=dict(allowed_merge_methods=["merge"],required_approving_review_count=1,
            require_code_owner_review=True,dismiss_stale_reviews_on_push=True,require_last_push_approval=True,
            required_review_thread_resolution=True)
        rules=[dict(type="required_status_checks",parameters=dict(strict_required_status_checks_policy=True,
                    required_status_checks=[dict(context="Foundation Integrity")])),
               dict(type="non_fast_forward"),dict(type="deletion"),dict(type="pull_request",parameters=pull_parameters)]
        ruleset=dict(id=24191860,source=hosted.REPO,source_type="Repository",target="branch",enforcement="active",
                     current_user_can_bypass="never",bypass_actors=[],
                     conditions=dict(ref_name=dict(include=["~DEFAULT_BRANCH"],exclude=[])),rules=rules)
        effective=[dict(row,ruleset_id=24191860,ruleset_source=hosted.REPO,ruleset_source_type="Repository") for row in rules]
        jobs=copy.deepcopy(self.jobs)
        def steps(job,*labels):
            if job not in jobs:
                jobs[job]=dict(jobs[self.hosted.DISCOVERY],id=len(jobs)+100,name=job)
            jobs[job]["steps"]=[dict(name=label,status="completed",conclusion="success") for label in labels]
        steps(hosted.DISCOVERY,"Discover independent inventory and schedule files","Preserve declared inventory")
        steps(hosted.COVERAGE,"Require complete and successful prerequisites","Download same-attempt Studio evidence",
              "Verify independent inventory and publish measurements")
        steps(hosted.STUDIO,hosted.STUDIO_STEP)
        steps("Application CI / Static application checks","Run canonical static obligations")
        steps("Application CI / mix check.deep","Run slower engineering gate")
        steps("Hex security audit / Fresh Hex advisory and retirement audit","Audit committed lock with isolated pinned Hex")
        for name,label in hosted.STEP_PROOFS:
            if name not in jobs:
                steps(name,label)
        for n in range(1,9):
            steps(f"Application CI / Test shard {n}","Run complete assigned files")
        for name in ("Route CI lanes","Foundation Smoke","Foundation Integrity"):
            steps(name,"actual provider step")
        ci=dict(self.ci,repository=repository,ruleset=ruleset,effective_rules=effective,
                jobs=[{k:row[k] for k in ("id","name","status","conclusion")} for row in jobs.values()])
        artifacts=[]
        archives={}
        def artifact(label,payload,ident):
            buffer=io.BytesIO()
            with zipfile.ZipFile(buffer,"w") as archive:
                for name,value in payload.items(): archive.writestr(name,value)
            body=buffer.getvalue()
            archives[ident]=body
            artifacts.append(dict(id=ident,name=label+"-attempt-1",expired=False,size_in_bytes=len(body),
                digest="sha256:"+hashlib.sha256(body).hexdigest(),created_at="2026-12-30T09:00:30Z",
                workflow_run=dict(id=701,repository_id=hosted.REPO_ID,head_repository_id=hosted.REPO_ID,
                                  head_sha=self.head,head_branch="well/71")))
        artifact("application-evidence-plan",{"plan.json":json.dumps(self.plan),"job.json":json.dumps(self.metadata),
                    "events.jsonl":"\n".join(json.dumps(row) for row in self.events)},11)
        artifact("application-timings",{"report.json":json.dumps(self.report)},12)
        artifact("studio-proof",self.studio_raw,13)
        # PR base.sha may be informationally stale, but named main/preview,
        # ordered candidate parents and authentic same-attempt witnesses agree.
        pr=dict(self.pr,base=dict(self.pr["base"],sha="e"*40))
        signed=dict(sha=self.head,committer=self.author,commit=dict(tree=dict(sha=self.tree),
                    verification=dict(verified=True,reason="valid")))
        def execute(case="ok"):
            seen=Counter()
            def api(path):
                seen[path]+=1
                if path=="pulls/71": return pr
                if path==f"commits/{self.head}": return signed
                if path=="pulls/71/reviews/17":
                    return dict(review,body="changed") if case=="review" and seen[path]>1 else review
                if path=="pulls/71/reviews?per_page=100": return [review]
                if path=="actions/runs/701":
                    if case=="run" and seen[path]>1: return dict(self.run,run_attempt=2)
                    return self.run
                if path=="actions/runs/701/attempts/1/jobs?per_page=100":
                    rows=copy.deepcopy(list(jobs.values()))
                    if case=="deep":
                        next(row for row in rows if row["name"]=="Application CI / mix check.deep")["steps"][0]["conclusion"]="skipped"
                    if case=="audit":
                        next(row for row in rows if row["name"].startswith("Hex security audit"))["steps"][0]["conclusion"]="skipped"
                    if case=="studio-step":
                        next(row for row in rows if row["name"]==hosted.STUDIO)["steps"][0]["conclusion"]="skipped"
                    if case=="studio-job":
                        rows=[row for row in rows if row["name"]!=hosted.STUDIO]
                    return dict(total_count=len(rows),jobs=rows)
                if path=="actions/runs/701/artifacts?per_page=100":
                    rows=copy.deepcopy(artifacts)
                    if case=="artifact" and seen[path]>1: rows[0]["digest"]="sha256:"+"0"*64
                    if case=="studio-artifact": rows=rows[:-1]
                    return dict(total_count=len(rows),artifacts=rows)
                if path.startswith("actions/workflows/foundation-integrity.yml/runs?"):
                    return dict(total_count=1,workflow_runs=[dict(self.run,id=702) if case=="superseded" else self.run])
                if path=="rulesets/24191860":
                    return dict(ruleset,enforcement="disabled") if case=="rules" else ruleset
                if path=="rules/branches/main": return effective
                if path=="branches/main": return branch
                if path=="git/ref/heads/main":
                    return dict(ref="refs/heads/main",object=dict(type="commit",sha="f"*40 if case=="base" else self.base))
                if path=="git/ref/heads/well/71": return dict(ref="refs/heads/well/71",object=dict(type="commit",sha=self.head))
                if path=="commits/refs/pull/71/head": return dict(sha=self.head)
                if path=="commits/refs/pull/71/merge": return dict(sha="f"*40 if case=="preview" else self.candidate)
                raise AssertionError(path)
            def native_api(path):
                prefix=f"repos/{hosted.REPO}"
                if path=="user": return self.author
                if path==prefix: return repository
                self.assertTrue(path.startswith(prefix+"/"))
                return api(path[len(prefix)+1:])
            def download(argv,**kwargs):
                data=archives[int(argv[-1].split("/")[-2])]
                return SimpleNamespace(stdout=data+b"x" if case=="digest" else data)
            def fresh():
                return (dict(self.binding,tree="e"*40),paths) if case=="source" else (self.binding,paths)
            with patch.object(hosted.ci_attestation,"_api",side_effect=native_api), \
                 patch.object(hosted.subprocess,"run",side_effect=download):
                return hosted.finish(binding=self.binding,paths=paths,changes=changes,ticket="WELL-71",
                    pr=pr,ci=dict(ci,named_ref_witnesses=case!="unwitnessed"),review_id=17,api=api,
                    blobs=self.tracked,fresh_binding=fresh)
        output=execute()
        self.assertEqual(output["verification"],"HOSTED_VERIFIED")
        self.assertEqual(output["local"],"NOT_RUN_BY_THIS_ROUTE")
        self.assertEqual(output["binding"],self.facts)
        self.assertEqual(output["coverage"]["tests"],8)
        self.assertEqual(output["coverage"]["studio"],self.studio_summary)
        self.assertEqual(len(output["artifacts"]),3)
        self.assertEqual(output["status"],"awaiting independent Master Gate")
        self.assertFalse("requirements" in output)
        for case in ("source","base","preview","run","review","rules","artifact","digest",
                     "superseded","deep","audit","unwitnessed","studio-step","studio-job","studio-artifact"):
            with self.subTest(case=case),self.assertRaises(ValueError):
                execute(case)

    def test_hosted_cli_path_does_not_read_or_write_local_state(self):
        paths=["test/new_you/commerce/item_1_test.exs"]
        with patch("sys.argv",["handoff","hosted-finish","--ticket","WELL-71","--scope-review","17"]), \
             patch.dict(os.environ,{"CI":"false","GITHUB_ACTIONS":"false"}), \
             patch.object(gate,"worktree",return_value=(self.binding,paths)), \
             patch.object(gate,"command",side_effect=[str(Path.cwd()), f":100644 100644 {'a'*40} {self.files[paths[0]]} M\0{paths[0]}\0",
                                                           f"100644 blob {self.files[paths[0]]}\t{paths[0]}"]), \
             patch.object(gate,"discover_pr",return_value=self.pr), \
             patch.object(gate,"collect_ci",return_value={"evidence":self.ci}), \
             patch.object(self.hosted,"finish",return_value={"verification":"HOSTED_VERIFIED","local":"NOT_RUN_BY_THIS_ROUTE"}) as finish, \
             patch.object(gate,"private_output") as local_file, patch.object(gate,"local") as local, \
             patch.object(gate,"require_local") as require_local, \
             patch.object(gate.full_verification_lease,"acquire") as common_lease, patch("builtins.print"):
            self.assertEqual(gate.main(),0)
            finish.assert_called_once()
            local_file.assert_not_called()
            local.assert_not_called()
            require_local.assert_not_called()
            common_lease.assert_not_called()


if __name__ == '__main__':
    unittest.main()


class FullLeaseHandoffFailureTests(unittest.TestCase):
    """Actual private journal, stubbed application commands; no live backend."""
    def setUp(self):
        self.enterContext(patch.object(gate.local_verification, "select_executable", return_value=
            gate.local_verification.EngineSelection("/reviewed/devcore-project", gate.local_verification.legacy_pin())))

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
                    # Exercise the local contention path even when this unit test itself runs in CI.
                    # The separate CLI CI-refusal regression keeps the real hosted guard active.
                    with (patch.dict(os.environ, {"CI": "false", "GITHUB_ACTIONS": "false"}),
                          patch.object(gate, "ROOT", root), patch("sys.argv", args), patch("sys.stderr"),
                          patch.object(gate.parallel_admission, "state_directory", return_value=root/"common"),
                          patch.object(gate, "command", side_effect=command),
                          patch.object(gate, "worktree", return_value=(BINDING, [])) as identity,
                          patch.object(gate, "verify_base") as base, patch.object(gate, "run_local") as run,
                          patch.object(gate, "private_output") as output, patch.object(gate, "write_state") as write):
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
