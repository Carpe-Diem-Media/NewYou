"""Local-only, fail-closed implementation handoff for WELL-125.

Private evidence lives in this worktree's Git directory. It is an execution
receipt, not approval or durable business authority. GitHub evidence collection
reuses ci_attestation; this module never changes GitHub state or runs in CI.
OCR v1 schema verified against alibaba/open-code-review 7e5ce06, v1.13.10.
"""
from __future__ import annotations

import argparse
from contextlib import ExitStack, contextmanager
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shlex
import signal
import stat
import subprocess
import sys
import time
from uuid import uuid4

# Make repository modules importable when this skill script is run by path.
sys.path.insert(0, str(Path(__file__).resolve().parents[4]))

from tools import ci_attestation, full_verification_lease, hosted_verification, local_verification, newyou_attest, parallel_admission
from tools.exunit_ci import CAPACITY, SHARDS
from tools.foundation_integrity_routing import (
    classify_changed_paths,
    classify_deep_application_changes,
    classify_hex_audit_changes,
)

REPO = 'Carpe-Diem-Media/NewYou'
ROOT = Path.cwd()
DEFAULT_BUDGET = 100000
DISPOSABLE = ['bash', 'tools/disposable_test.sh']
TEST_MIX = ['mise', 'exec', '--', 'devcore-project', 'run', 'test', '--', 'mix']
DEFAULT_VERIFICATION = 'serial'  # Change only after the independent operational cutover gate.
EXCLUDE_REASONS = {'user_exclude', 'unsupported_ext', 'default_path', 'secret_exclude',
                   'provider_directory', 'deleted', 'binary', 'too_large'}


class GateError(ValueError):
    """Required evidence is missing, stale, failed, or cannot be interpreted."""


def require(condition, message):
    if not condition:
        raise GateError(message)


def command(*args, timeout=60):
    """Execute argv without a shell. Never include captured diagnostics in errors."""
    try:
        options = {"env": {**os.environ, "GIT_OPTIONAL_LOCKS": "0"}} if args[0] == 'git' else {}
        return subprocess.run(args, cwd=ROOT, check=True, capture_output=True,
                              text=True, timeout=timeout, **options).stdout.strip()
    except (OSError, subprocess.SubprocessError) as exc:
        raise GateError(f'{args[0]} failed or unavailable; no evidence accepted') from exc


def decode(text):
    """Reject duplicate JSON keys rather than letting a later value hide a failure."""
    def unique(pairs):
        value = {}
        for key, item in pairs:
            require(key not in value, 'duplicate JSON key')
            value[key] = item
        return value
    return json.loads(text, object_pairs_hook=unique)


def api(path):
    return decode(command('gh', 'api', f'repos/{REPO}/{path}'))


def worktree():
    """Resolve the actual cwd, including detached linked worktrees, without writes."""
    require(not command('git', 'status', '--porcelain'), 'a clean committed worktree is required')
    origin = command('git', 'remote', 'get-url', 'origin')
    require(origin in (f'git@github.com:{REPO}.git', f'https://github.com/{REPO}.git',
                       f'https://github.com/{REPO}'), 'origin is not the canonical NewYou repository')
    head = command('git', 'rev-parse', 'HEAD')
    base = command('git', 'rev-parse', 'origin/main')
    binding = dict(head=head, base=base, merge_base=command('git', 'merge-base', base, head),
                   tree=command('git', 'rev-parse', 'HEAD^{tree}'))
    require(all(re.fullmatch('[0-9a-f]{40}', sha) for sha in binding.values()), 'unresolved Git identity')
    paths = command('git', 'diff', '--no-renames', '--name-only', '-z', f'{binding["merge_base"]}..{head}').strip('\0').split('\0')
    return binding, [p for p in paths if p]


def validate_pr(pr, head):
    require(isinstance(pr, dict), 'invalid PR association')
    require(pr.get('state') == 'open', 'absent open PR association')
    require(pr.get('head', {}).get('sha') == head, 'stale PR head association')
    require(pr.get('base', {}).get('ref') == 'main'
            and pr['base'].get('repo', {}).get('full_name') == REPO
            and pr['head'].get('repo', {}).get('full_name') == REPO, 'PR repository/base mismatch')
    return pr


def discover_pr(head, override=None):
    """Use branch context then exact remote head association, never T3 UI metadata.

    The commit endpoint is bounded deliberately. A full page fails closed rather
    than guessing whether a later page could contain another exact association.
    """
    if override is not None:
        return validate_pr(api(f'pulls/{override}'), head)
    branch_number = None
    try:
        branch_number = decode(command('gh', 'pr', 'view', '--json', 'number')).get('number')
    except (GateError, ValueError):
        pass
    prs = api(f'commits/{head}/pulls?per_page=100')
    require(isinstance(prs, list) and len(prs) < 100, 'PR associations unavailable or truncated')
    opened = [p for p in prs if p.get('state') == 'open']
    exact = [p for p in opened if p.get('head', {}).get('sha') == head]
    require(len(exact) < 2, 'ambiguous exact-head PR associations; use --pr after investigation')
    require(exact, 'stale PR association' if opened else 'absent open PR association')
    number = exact[0]['number']
    if branch_number == number:
        return validate_pr(api(f'pulls/{branch_number}'), head)
    return validate_pr(api(f'pulls/{number}'), head)


def disposable_evidence(argv, log):
    # Only the wrapper emits this final line after checking exact-ID absence.
    match = re.search(r'(?m)^Disposable TEST cleaned: ([a-f0-9]{32}) ([0-9]+) ([a-f0-9]{64})\n\Z',
                      log.read_text())
    require(match and argv[2:5] == [match[2], '--handoff-id', match[1]],
            f'missing or mismatched disposable cleanup evidence; inspect {log}')
    return dict(execution=match[1], port=int(match[2]), container=match[3], cleanup='verified')


def require_local(state, binding):
    require(state.get('binding') == binding, 'stale or missing local verification binding')
    results = state.get('local')
    require(isinstance(results, list) and results and all(r.get('exit_code') == 0 for r in results),
            'local verification failed or is missing')
    for result in results:
        argv = result.get('command', [])
        effective = full_verification_lease.guarded_shared_command(argv)
        if effective != argv or 'effective_command' in result:
            require(result.get('effective_command') == effective,
                    'missing or invalid effective shared TEST command evidence')
        if argv[:2] == DISPOSABLE or 'disposable' in result:
            require(argv[:2] == DISPOSABLE and result.get('disposable') == disposable_evidence(argv, Path(result['log'])),
                    'invalid disposable allocation receipt')
        parallel = result.get('parallel', {})
        if ('--exact-workers' in argv or parallel.get('profile') == parallel_admission.EXACT_EIGHT
                or parallel.get('workers') == 8):
            require(argv.count('--exact-workers') == 1 and argv[argv.index('--exact-workers') + 1:] in (['8'], ['8', '--deep'])
                    and parallel.get('profile') == parallel_admission.EXACT_EIGHT and parallel.get('workers') == 8,
                    'exact-eight receipt is not bound to its explicitly approved command')
            local_verification.validate_retained_eight_receipt(parallel, binding, Path(result['log']), ROOT)


def validate_ci(evidence, binding, *, application, deep, hex_audit):
    require(evidence.get('head') == binding['head'] == evidence.get('reviewed_head')
            and evidence.get('base') == binding['base'] == evidence.get('premerge_main'), 'stale CI head/base')
    require(evidence.get('candidate_parents') == [binding['base'], binding['head']], 'stale CI candidate/base')
    jobs = evidence.get('jobs')
    require(isinstance(jobs, list) and all(isinstance(job, dict) and isinstance(job.get('name'), str)
                                          and job['name'] for job in jobs), 'invalid CI job evidence')
    by_name = {job['name']: job for job in jobs}
    require(len(jobs) == len(by_name), 'duplicate CI jobs')
    expected = ['Route CI lanes', 'Foundation Smoke', 'Foundation Integrity']
    if application:
        expected.extend([CAPACITY + 'Discover application tests',
                         CAPACITY + 'Static application checks',
                         *(CAPACITY + name for name in ('DEV environment exclusion',
                             'PROD environment exclusion', 'Integrated workload proof', 'Studio committed-state proof', 'Paystack fast proof',
                             'Paystack worker recovery', 'Paystack PostgreSQL recovery', 'Paystack unexpected Repo recovery')),
                         *(CAPACITY + f'Test shard {n}' for n in range(1, SHARDS + 1)),
                         CAPACITY + 'Verify application coverage'])
    if deep:
        expected.append(CAPACITY + 'mix check.deep')
    if hex_audit:
        expected.append('Hex security audit / Fresh Hex advisory and retirement audit')
    for name in expected:
        job = by_name.get(name, {})
        require(job.get('status') == 'completed' and job.get('conclusion') == 'success',
                f'missing or unsuccessful required check: {name}')


def collect_ci(binding, paths, override, *, witnessed_base=False):
    """Read hosted exact-head proof. ci_attestation checks logs and candidate tree.

    collect does not require or create approval. The reviewed_head argument only
    binds the candidate being inspected, before independent Master Gate review.
    """
    pr = discover_pr(binding['head'], override)
    if not witnessed_base:
        require(pr['base']['sha'] == binding['base'], 'stale local origin/main or PR base')
    runs = api(f'actions/workflows/foundation-integrity.yml/runs?event=pull_request&head_sha={binding["head"]}&per_page=100')
    require(runs.get('total_count', 101) <= 100, 'workflow list unavailable or truncated')
    matching = [r for r in runs.get('workflow_runs', [])
                if any(p.get('number') == pr['number'] for p in r.get('pull_requests', []))]
    require(matching, 'missing required exact-head Foundation Integrity run')
    run = matching[0]
    require(run.get('status') == 'completed' and run.get('conclusion') == 'success',
            'exact-head CI pending, failed, or cancelled; final handoff blocked')
    try:
        evidence = ci_attestation.collect(pr['number'], binding['head'], run['id'], trust_mode='public-protected')
    except ci_attestation.AttestationError as exc:
        raise GateError(f'hosted candidate verification failed: {exc}') from exc
    if witnessed_base:
        # This exception applies only to the informational PR base snapshot,
        # not named main/candidate parents or the local binding.
        ci_attestation._check_reported_base(pr, binding['base'], evidence.get('named_ref_witnesses') is True)
    route = classify_changed_paths(paths, pr_number=pr['number'])
    validate_ci(evidence, binding, application=route['application_changes'],
                deep=classify_deep_application_changes(paths), hex_audit=classify_hex_audit_changes(paths))
    return dict(pr=pr['number'], url=pr['html_url'], evidence=evidence)


def path_map(items, label):
    require(isinstance(items, list), f'{label} must be an array')
    result = {}
    for item in items:
        require(isinstance(item, dict) and isinstance(item.get('path'), str) and item['path'], f'invalid {label} item')
        require(item['path'] not in result, f'duplicate {label} path')
        result[item['path']] = item
    return result


def validate_preview(preview, paths):
    require(isinstance(preview, dict), 'invalid OCR preview')
    files = path_map(preview.get('files'), 'preview')
    require(set(files) == set(paths) and preview.get('total_files') == len(paths), 'unknown or missing preview coverage')
    require(all(type(i.get('will_review')) is bool for i in files.values()), 'unknown preview selection')
    selected = [i for i in files.values() if i['will_review']]
    excluded = [i for i in files.values() if not i['will_review']]
    require(selected, 'no eligible files; explicit manual exemption/review required, no OCR pass')
    require(preview.get('reviewable_count') == len(selected) and preview.get('excluded_count') == len(excluded),
            'inconsistent preview counts')
    require(all(not i.get('exclude_reason') for i in selected)
            and all(i.get('exclude_reason') in EXCLUDE_REASONS for i in excluded), 'unknown exclusion reason')
    return preview


def ocr_args(binding, budget, exclude):
    require(type(budget) is int and budget > 0, 'a positive soft token budget is required')
    args = ['ocr', 'review', '--from', binding['merge_base'], '--to', binding['head'],
            '--provider', 'chatgpt', '--model', 'gpt-6-luna', '--effort', 'low', '--concurrency', '1',
            '--max-tokens-budget', str(budget), '--format', 'json', '--audience', 'agent']
    if exclude:
        args += ['--exclude', exclude]
    return args


def verify_base(binding):
    remote = command('git', 'ls-remote', 'origin', 'refs/heads/main')
    require(remote.split() == [binding['base'], 'refs/heads/main'],
            'stale origin/main; fetch and refresh affected local/OCR proof')


def prepare_preview(state, binding, paths, *, budget=DEFAULT_BUDGET, exclude=None):
    # Local verification is the only prerequisite. No PR or CI calls here.
    require_local(state, binding)
    verify_base(binding)
    preview = validate_preview(decode(command(*ocr_args(binding, budget, exclude), '--preview')), paths)
    return dict(preview=preview, budget=budget, exclude=exclude)


def proof_binding(state, final):
    """Require the tested and scanned candidate to match the final candidate."""
    scanned = state.get('binding', {})
    require_local(state, scanned)
    require(scanned.get('base') == final['base'] and scanned.get('merge_base') == final['merge_base'],
            'comparison base changed; fresh local/OCR proof required')
    require(scanned == final, 'candidate changed after local/OCR proof')
    return dict(implementation=scanned['head'])


def validate_reuse_preview(scanned, final):
    previous = path_map(scanned.get('files'), 'scanned preview')
    current = path_map(final.get('files'), 'final preview')
    require(previous == current, 'selected inputs/exclusions changed; fresh OCR required')


def object_field(parent, key):
    value = parent.get(key)
    require(isinstance(value, dict), f'invalid/missing OCR {key} object')
    return value


def require_subscription():
    # Capture status without publishing account identity or credentials.
    require('Status: Using ChatGPT plan' in command('ocr', 'auth', 'status'),
            'ChatGPT subscription unavailable')


def validate_ocr(result, preview, binding, budget):
    """Accept only fresh, complete v1 range coverage matching the paid-run preview."""
    require(isinstance(result, dict) and result.get('status') == 'complete', 'OCR status is not complete')
    manifest = result.get('manifest')
    require(isinstance(manifest, dict) and manifest.get('schema_version') == 'ocr.run-manifest/v1', 'unknown/missing OCR manifest version')
    require(manifest.get('operation') == 'review' and manifest.get('terminal_state') == 'complete'
            and not manifest.get('run_failure'), 'OCR manifest incomplete or failed')
    frozen = object_field(manifest, 'input')
    require(frozen.get('mode') == 'range' and frozen.get('resolved_head') == binding['head']
            and frozen.get('resolved_base') == binding['merge_base']
            and frozen.get('exact_range') == f'{binding["merge_base"]}..{binding["head"]}', 'stale OCR resolved head/range')
    require(isinstance(result.get('session_id'), str) and result['session_id']
            and manifest.get('run_id') == result['session_id'] and not manifest.get('parent_run_id'), 'unknown/resumed OCR session')
    execution = object_field(manifest, 'execution')
    require(execution.get('provider') == 'chatgpt' and execution.get('model') == 'gpt-6-luna'
            and execution.get('configured_concurrency') == 1, 'OCR provider/model/concurrency mismatch')
    require(not result.get('warnings'), 'unresolved OCR warnings, including review/token limits')
    summary = object_field(result, 'summary')
    used = summary.get('total_tokens')
    require(type(used) is int and 0 < used < budget and not summary.get('budget_exceeded'), 'OCR soft budget exhausted or unknown usage')
    require(object_field(result, 'tool_calls').get('failure') == 0, 'unresolved/unknown OCR tool failures')
    if 'retry_report' in result:
        retry = object_field(result, 'retry_report')
        require(retry.get('schema_version') == 'ocr.llm-retry-report/v1', 'unknown OCR retry report')
        requests = retry.get('requests')
        require(isinstance(requests, list) and all(isinstance(r, dict) and r.get('outcome') in ('recovered', 'succeeded') for r in requests), 'unresolved OCR request failures')
    coverage = object_field(manifest, 'coverage')
    selected = path_map(coverage.get('selected'), 'selected')
    completed = path_map(coverage.get('completed'), 'completed')
    excluded = path_map(coverage.get('excluded'), 'excluded')
    for name in ('failed', 'waived', 'reused'):
        require(coverage.get(name) == [], f'OCR {name} selected files cannot attest fresh complete coverage')
    require(selected and selected == completed and all(i.get('fingerprint') for i in selected.values()),
            'selected file did not complete with exact identity')
    identities = [i.get('item_id') for i in [*selected.values(), *excluded.values()]]
    require(all(isinstance(i, str) and i for i in identities) and len(identities) == len(set(identities)), 'invalid OCR item identities')
    files = path_map(preview.get('files'), 'preview')
    require(set(selected) == {p for p, i in files.items() if i['will_review']}
            and set(excluded) == {p for p, i in files.items() if not i['will_review']}, 'preview/result coverage mismatch')
    require(all(i.get('exclude_reason') == files[p].get('exclude_reason') for p, i in excluded.items()), 'OCR exclusion reason changed')
    require(summary.get('files_reviewed') == len(completed), 'OCR file count mismatch')
    findings = result.get('comments')
    require(isinstance(findings, list) and summary.get('comments') == len(findings), 'unknown OCR findings/count')
    require(all(isinstance(f, dict) and f.get('path') in selected and f.get('content')
                and type(f.get('start_line')) is int for f in findings), 'malformed OCR finding')
    return dict(session=result['session_id'], manifest=manifest['schema_version'], model=execution['model'],
                tool_version=execution.get('ocr_version', 'unknown'), effort='low', concurrency=1, selected=list(selected),
                budget=budget, tokens=used, findings=findings, excluded=list(excluded.values()))


def validate_findings(summary, review, head, author):
    """Use an existing authenticated independent PR review, not author waivers.

    This triage disposition is not final approval. Master Gate still reviews the
    entire diff and required evidence. Corrections need a new full sequence.
    """
    if not summary['findings']:
        return
    try:
        reviewer = newyou_attest.counterpart(author)
    except ci_attestation.AttestationError as error:
        raise GateError(str(error)) from error
    require(isinstance(review, dict) and review.get('user', {}).get('login') == reviewer
            and review.get('user', {}).get('id') == newyou_attest.PR_ACCOUNTS[reviewer]
            and review.get('commit_id') == head and review.get('state') in ('COMMENTED', 'APPROVED'),
            'OCR findings require exact-head independent reviewed disposition or verified repair; keep Draft')
    for index, _finding in enumerate(summary['findings'], 1):
        pattern = rf'(?m)^OCR {re.escape(summary["session"])} finding {index}: (NON-BLOCKING|FALSE POSITIVE)\. [^\n]+$'
        require(re.search(pattern, review.get('body', '')), f'OCR finding {index} unresolved; keep Draft')


def optional_ocr(state, binding, review, author=None):
    """Report optional evidence honestly; never discard known findings."""
    history = state.get('ocr_history', [])
    require(isinstance(history, list), 'invalid OCR history')
    prior = []
    for previous in history:
        previous_result = previous.get('result') if isinstance(previous, dict) else None
        if isinstance(previous_result, dict):
            prior_findings = previous_result.get('comments', [])
            if not isinstance(prior_findings, list):
                prior.append(dict(status='FAILED', limitation='Malformed prior OCR findings; independent inspection required.'))
                continue
            previous_session = previous_result.get('session_id')
            if prior_findings:
                require(isinstance(previous_session, str) and previous_session, 'prior OCR findings have no session identity')
                validate_findings(dict(findings=prior_findings, session=previous_session), review, binding['head'], author or {})
            manifest = previous_result.get('manifest') if isinstance(previous_result.get('manifest'), dict) else {}
            execution = manifest.get('execution') if isinstance(manifest.get('execution'), dict) else {}
            prior.append(dict(status='UNVERIFIED', reported_status=previous_result.get('status', 'unknown'), session=previous_session,
                              model=execution.get('model'),
                              coverage=manifest.get('coverage'), usage=previous_result.get('summary'),
                              budget=(previous.get('prepared') or {}).get('budget'),
                              command=previous.get('command'), reasoning_effort='unverified',
                              warnings=previous_result.get('warnings'), findings=prior_findings,
                              limitation=previous_result.get('message')))
        else:
            prior.append(dict(status='FAILED', limitation='Prior OCR output unavailable.'))
    evidence = state.get('ocr')
    if not evidence:
        return dict(status='NOT_RUN', limitation='No OCR result recorded for this candidate.', prior_attempts=prior)
    require(isinstance(evidence, dict), 'invalid OCR evidence')
    result = evidence.get('result')
    if result is None:
        return dict(status='FAILED', prior_attempts=prior, limitation=evidence.get('limitation', 'OCR attempt failed or was unavailable.'),
                    command=evidence.get('command'))
    require(isinstance(result, dict), 'invalid OCR result')
    findings = result.get('comments', [])
    if not isinstance(findings, list):
        return dict(status='FAILED', prior_attempts=prior, limitation='Malformed OCR findings; independent inspection required.')
    session = result.get('session_id')
    if findings:
        require(isinstance(session, str) and session, 'OCR findings have no session identity')
        validate_findings(dict(findings=findings, session=session), review, binding['head'], author or {})
    if not all(isinstance(f, dict) and f.get('content') for f in findings):
        return dict(status='FAILED', prior_attempts=prior, limitation='Malformed OCR findings; independent inspection required.')
    prepared = evidence.get('prepared') or state.get('prepared')
    try:
        require(evidence.get('exit_code', 0) == 0, 'OCR process failed')
        require(isinstance(prepared, dict), 'OCR preview unavailable')
        summary = validate_ocr(result, prepared['preview'], binding, prepared['budget'])
    except (GateError, ValueError, KeyError, TypeError, AttributeError) as exc:
        manifest = result.get('manifest') if isinstance(result.get('manifest'), dict) else {}
        coverage = manifest.get('coverage') if isinstance(manifest.get('coverage'), dict) else {}
        execution = manifest.get('execution') if isinstance(manifest.get('execution'), dict) else {}
        usage = result.get('summary') if isinstance(result.get('summary'), dict) else {}
        return dict(status='PARTIAL' if result.get('status') == 'partial' else 'FAILED', prior_attempts=prior,
                    limitation=str(exc), session=session, model=execution.get('model'),
                    reasoning_effort='unverified', tokens=usage.get('total_tokens'),
                    selected=coverage.get('selected'), completed=coverage.get('completed'),
                    failed=coverage.get('failed'), excluded=coverage.get('excluded'), findings=findings,
                    command=evidence.get('command'))
    return dict(status='COMPLETE', prior_attempts=prior, reasoning_effort='unverified', command=evidence.get('command'), **summary)


def write_state(path, state):
    temporary = path.with_suffix('.tmp')
    with private_output(temporary) as output:
        output.write(json.dumps(state, indent=2) + '\n')
    temporary.replace(path)


def focused_kind(argv):
    """Recognize repository test commands; supplemental checks are not tests."""
    require(argv, 'empty focused command')
    if re.fullmatch(r'python(?:3(?:\.\d+)?)?', Path(argv[0]).name) and argv[1:3] == ['-m', 'unittest']:
        # Explicit targets avoid discovery overrides and mixed external suites.
        targets = [t for t in argv[3:] if t not in ('-v', '--verbose', '-q', '--quiet')]
        require(targets and all(re.fullmatch(r'tests\.test_[A-Za-z0-9_]+(?:\.[A-Za-z_][A-Za-z0-9_]*)*', t)
                                for t in targets), 'focused unittest requires only explicit repository test targets')
        return 'python-test'
    if argv[:9] == [*TEST_MIX, 'test']:
        targets = argv[9:]
        test_root = (ROOT / 'test').resolve()
        require(targets and test_root.is_relative_to(ROOT.resolve()), 'focused Mix requires repository test files')
        for target in targets:
            require(re.fullmatch(r'test/[^\s:]+_test\.exs(?::[1-9][0-9]*)*', target),
                    'focused Mix requires only explicit test files and optional line numbers')
            path = (ROOT / target.split(':', 1)[0]).resolve()
            require(path.is_file() and path.is_relative_to(test_root), 'focused Mix target is outside repository tests')
        return 'mix-test'
    if argv[:3] == ['git', 'diff', '--check']:
        return 'check'
    if (Path(argv[0]).name in ('python', 'python3')
            and argv[1:3] == ['-m', 'tools.capability_knowledge']):
        return 'check'
    raise GateError('unsupported focused command; use ticket-scoped unittest or Mise/DevCore mix test')


def run_owned(argv, *, lease, parallel_operation_id=None, **options):
    """Record actual child identity before waiting; intent was durable before Popen."""
    effective = full_verification_lease.guarded_shared_command(argv)
    if effective != argv:
        # The internal effective-environment guard must verify the actual
        # inherited OFD. Its environment-only binding is removed before exec.
        options["env"].update({full_verification_lease.FD: str(lease.fd),
                               full_verification_lease.LEASE: lease.row["lease"]})
    if parallel_operation_id is not None:
        lease.parallel_launch_attempted(parallel_operation_id)
    with subprocess.Popen(effective, **options) as child:
        lease.record_launch(child.pid)
        return subprocess.CompletedProcess(effective, child.wait())


def run_disposable(argv, output, **options):
    # Raising inside Popen can lose the handle after the new session starts.
    # Latch both signals until we own the child and throughout its EXIT trap.
    cancelled = False

    def cancel(signum, frame):
        nonlocal cancelled
        cancelled = True

    previous_int = signal.signal(signal.SIGINT, cancel)
    try:
        previous_term = signal.signal(signal.SIGTERM, cancel)
        try:
            with subprocess.Popen(argv, cwd=ROOT, stdout=output, stderr=subprocess.STDOUT,
                                  start_new_session=True, **options) as process:
                while not cancelled:
                    try:
                        process.wait(timeout=0.1)
                        break
                    except subprocess.TimeoutExpired:
                        continue
                if cancelled and process.returncode is None:
                    try:
                        os.killpg(process.pid, signal.SIGTERM)
                    except ProcessLookupError:
                        pass
                    process.wait()
        finally:
            signal.signal(signal.SIGTERM, previous_term)
    finally:
        signal.signal(signal.SIGINT, previous_int)
    if cancelled:
        raise KeyboardInterrupt
    return process.returncode


def validate_disposable_port(verification, disposable_port):
    """Reject shared and retained DEV endpoints before any local work."""
    if disposable_port is not None:
        require(verification == 'serial' and 1024 <= disposable_port <= 65535
                and full_verification_lease.valid_disposable_port(disposable_port),
                'select an unreserved serial disposable TEST port')


def run_exact_eight(argv, output, options, witness, source, seed, deep, first, immediate, *,
                    preflight, lease, operation_id):
    """One engine, overlapping observer and exact PID-bound cancellation.

    The integrated WELL-566 lease owns durable begin/launch/terminal records.
    No replacement engine, group-wide kill, or cleanup certification on failure.
    """
    cancelled = False
    process = None
    pidfd = None
    descendants = set()
    next_observation = 0

    def cancel(signum, frame):
        nonlocal cancelled
        cancelled = True

    def cancellation():
        nonlocal next_observation
        now = time.monotonic()
        if not cancelled and now >= next_observation:
            descendants.update(tuple(owned) for owned in parallel_admission.owned_descendants(engine))
            next_observation = now + parallel_admission.SAMPLE_SECONDS
        return cancelled

    def stop_exact():
        if process is None or process.poll() is not None:
            return
        # pidfd ties forwarding to the exact child, never a reused PID.
        require(pidfd is not None, 'exact-eight engine identity unresolved; preserve lease for recovery')
        try:
            signal.pidfd_send_signal(pidfd, signal.SIGTERM)
        except ProcessLookupError:
            pass
        try:
            process.wait(timeout=90)
        except subprocess.TimeoutExpired as cleanup:
            raise GateError('exact-eight engine cleanup is not proven; retain inherited lease and recover before retry') from cleanup

    previous_int = signal.signal(signal.SIGINT, cancel)
    try:
        previous_term = signal.signal(signal.SIGTERM, cancel)
        try:
            parallel_admission.require_clean_cache_publication()
            if cancelled:
                raise KeyboardInterrupt
            lease.begin("parallel", profile=parallel_admission.EXACT_EIGHT,
                        engine_pin=parallel_admission.eight_pin(), operation_id=operation_id)
            # Signal handlers only latch here. This explicit branch certifies
            # that Popen was never invoked; any attempted launch stays unknown
            # on exception and must retain the durable quarantine.
            if cancelled:
                lease.parallel_not_started(operation_id)
                raise KeyboardInterrupt
            lease.parallel_launch_attempted(operation_id)
            process = subprocess.Popen(argv, cwd=ROOT, stdout=output, stderr=subprocess.STDOUT,
                                       start_new_session=True, **options)
            # The durable operation exists before launch and actual exact
            # engine identity must be recorded before the observer or adapter.
            pidfd = os.pidfd_open(process.pid)
            engine = parallel_admission.process_identity(process.pid)
            lease.record_launch(process.pid)
            operation = lease.load()["operation"]
            require(operation["kind"] == "parallel" and operation["profile"] == parallel_admission.EXACT_EIGHT
                    and operation["engine_pin"] == parallel_admission.eight_pin() and operation["launch"] == engine,
                    'exact-eight launch lacks its durable common lease binding')
            lease_binding = {"lease": lease.row["lease"], "operation": operation["id"]}
            proof = parallel_admission.observe_eight_engine(process, witness, source, seed, deep, first, immediate,
                                                           preflight=preflight, cancellation=cancellation, lease_binding=lease_binding)
            while process.poll() is None and not cancellation():
                try:
                    process.wait(timeout=1)
                except subprocess.TimeoutExpired:
                    continue
            if cancelled:
                stop_exact()
                raise KeyboardInterrupt
            status = process.wait()
            if status == 0:
                require(re.fullmatch(r"[0-9a-f]{32}", proof["generation"]), 'exact-eight completion generation differs')
                run = parallel_admission.registry_directory() / f"run-{proof['generation']}"
                parallel_admission.private_path(run, directory=True)
                row = parallel_admission.private_json(run / "state.json")
                require(row["owner"] == engine and row["source"] == source
                        and row["generation"] == proof["generation"] and row["state"] == "completed"
                        and row["cleanup"] == "clean" and not parallel_admission.process_is_alive(engine),
                        'exact-eight completed engine does not match its recorded exit')
                parallel_admission.save_private_observation(
                    run / "evidence" / "newyou-exact-eight-processes.json",
                    dict(generation=proof["generation"], source=source, engine=engine, handoff=proof["handoff"],
                         status="exited", exit_code=0, lease_binding=lease_binding,
                         observed_descendants=[list(i) for i in sorted(descendants)]))
            return status, proof
        except BaseException:
            stop_exact()
            raise
        finally:
            if pidfd is not None:
                os.close(pidfd)
            signal.signal(signal.SIGTERM, previous_term)
    finally:
        signal.signal(signal.SIGINT, previous_int)


def local(state_path, binding, paths, focused, deep=False, *,
          verification=DEFAULT_VERIFICATION, seed=None, workers=None, parallel_approved=False,
          disposable_port=None, four_or_two=False, lock_evidence=False, exact_workers=None):
    parallel = verification == 'parallel'
    validate_disposable_port(verification, disposable_port)
    require(parallel_approved == parallel, 'use --approve-parallel with explicit parallel selection and owner approval')
    require(workers is None or (parallel and workers in (1, 2)), '--workers requires parallel verification with one or two workers')
    if exact_workers is not None:
        require(type(exact_workers) is int and exact_workers == 8 and parallel and workers is None
                and not four_or_two, '--exact-workers 8 requires explicit approved parallel without other worker options')
        require(parallel_admission.is_kubuntu_host(), 'exact-eight qualification is restricted to jc-kubuntu')
    if four_or_two:
        require(parallel and workers is None, '--four-or-two requires parallel verification without --workers')
        require(parallel_admission.is_kubuntu_host(), '--four-or-two is restricted to jc-kubuntu')
        workers = 4
    # ExitStack itself has no side effects. Acquire the common full lease
    # before creating/truncating *any* per-worktree evidence. Retain the
    # eventual worktree lock through terminal-clean receipt publication.
    with ExitStack() as evidence_lock:
        with full_verification_lease.acquire(verification, binding, ROOT) as lease:
            if lock_evidence:
                evidence_lock.enter_context(handoff_directory(state_path.parent))
            state = run_local(state_path, binding, paths, focused, deep, seed, workers, lease, disposable_port,
                              verification=verification, exact_workers=exact_workers)
            lease.expect_success()
        # Publish only after the lease has made a terminal clean disposition.
        if exact_workers == 8:
            receipt = state["local"][-1]["parallel"]
            observation = parallel_admission.private_json(Path(receipt["witness"]))
            receipt["terminal_lease"] = local_verification.validate_terminal_eight_lease(
                lease.row, binding, ROOT, observation)
        write_state(state_path, state)
        return state


def run_local(state_path, binding, paths, focused, deep, seed, workers, lease, disposable_port, *, verification, exact_workers=None):
    """Invalidate old receipts first; record only observed successful local runs."""
    prior = []
    history_path = state_path.with_name('ocr-history.json')
    if not state_path.exists() and history_path.exists():
        prior = decode(history_path.read_text()).get('attempts', [])
    if state_path.exists():
        old = decode(state_path.read_text())
        prior = old.get('ocr_history', [])
        if old.get('ocr'):
            prior.append(old['ocr'])
        else:
            for attempt in old.get('attempts', []):
                path = Path(attempt.get('result', ''))
                if path.parent == state_path.parent and path.is_file() and not path.is_symlink():
                    try:
                        prior.append(dict(result=decode(path.read_text()), prepared=old.get('prepared'),
                                          command=old.get('ocr', {}).get('command')))
                    except (OSError, ValueError):
                        prior.append(dict(result=None))
    if prior:
        write_state(history_path, dict(attempts=prior))
    state_path.unlink(missing_ok=True)
    require(focused, 'at least one ticket-scoped --focused command is required')
    commands = [shlex.split(c) for c in focused]
    kinds = [focused_kind(c) for c in commands]
    require(any(k.endswith('-test') for k in kinds), 'focused verification requires an explicit repository test command')
    deep = deep or classify_deep_application_changes(paths)
    selection = local_verification.select_executable(exact_workers=exact_workers)
    if disposable_port is None and (verification == "serial" or "mix-test" in kinds):
        full_verification_lease.require_ordinary_shared(ROOT)
    if verification == "parallel":
        seed = 17 if seed is None else seed
        verify = [selection.path, 'verify', '--adapter', local_verification.ADAPTER,
                  '--seed', str(seed), '--wait', str(parallel_admission.ADMISSION_WAIT_SECONDS),
                  *(('--exact-workers', '8') if exact_workers == 8 else ('--workers', str(workers or 2)))]
        if deep:
            verify.append('--deep')
        commands.append(verify)
        kinds.append('parallel')
        samples = []
        preflight_context = {}
        preflight = state_path.with_name(f'parallel-preflight-{uuid4().hex}.json')

        def save_preflight(status, **details):
            write_state(preflight, dict(binding=binding, status=status, samples=samples,
                                       **preflight_context, **details))

        print(f'Observing workstation pressure for 120 seconds; evidence {preflight}', flush=True)
        try:
            parallel_admission.observe(samples)
            if exact_workers == 8:
                parallel_admission.check_eight_window(samples)
        except (ValueError, OSError) as exc:
            save_preflight('deferred', reason=str(exc))
            raise
        save_preflight('observed')
        require(worktree()[0] == binding, 'worktree changed during parallel preflight')
    else:
        serial = [*TEST_MIX, 'check']
        if seed is not None:
            serial += ['--seed', str(seed)]
        commands.append(serial)
        kinds.append('serial')
        if deep:
            commands.append([*TEST_MIX, 'check.deep'])
            kinds.append('deep')
    assets = None
    if verification == "serial" and local_verification.supports_serial_tailwind():
        argv = [sys.executable, '-m', 'tools.local_verification', 'prepare-serial-tailwind']
        log = state_path.parent / 'serial-tailwind.log'
        print(f'Running {shlex.join(argv)}; log {log}', flush=True)
        lease.begin("asset")
        with private_output(log) as output:
            status = run_owned(argv, lease=lease, cwd=ROOT, stdout=output, stderr=subprocess.STDOUT,
                               pass_fds=(lease.fd,), env=lease.environment()).returncode
        if status == 0:
            lease.complete(exit_code=status)
        require(status == 0, f'serial Tailwind preparation failed; inspect {log}; no tests started')
        require(worktree()[0] == binding, 'worktree changed during serial Tailwind preparation')
        assets = dict(command=argv, exit_code=0, log=str(log))
    results = []
    for index, argv in enumerate(commands):
        disposable = disposable_port is not None and kinds[index] in ('mix-test', 'serial', 'deep')
        if disposable:
            argv = [*DISPOSABLE, str(disposable_port), '--handoff-id', uuid4().hex, '--', 'mix', *argv[len(TEST_MIX):]]
        log = state_path.parent / f'local-{index}.log'
        print(f'Running {shlex.join(argv)}; log {log}', flush=True)
        options = {}
        if kinds[index] == 'parallel':
            immediate = None
            witness = None
            try:
                verify_base(binding)
                require(local_verification.select_executable(exact_workers=exact_workers) == selection,
                        'installed DevCore changed before verification launch')
                age = parallel_admission.preflight_age(samples)
                original_first = samples[0]
                if age > parallel_admission.MAX_PRELAUNCH_WINDOW_AGE_SECONDS:
                    # This is one planned freshness refresh before any DevCore
                    # request, never a recovery from a rejected admission check.
                    preflight_context.update(
                        initial_samples=samples,
                        refresh=dict(reason='aged after focused verification',
                                     age_seconds=age,
                                     limit_seconds=parallel_admission.MAX_PRELAUNCH_WINDOW_AGE_SECONDS))
                    samples = []
                    save_preflight('refreshing')
                    print(f'Refreshing aged 120-second preflight before launch; evidence {preflight}', flush=True)
                    parallel_admission.observe(samples)
                    if exact_workers == 8:
                        parallel_admission.check_eight_window(samples, original_first)
                    # Preserve the cumulative hard swap-out budget across
                    # both windows and the zero-swap guard across the unsampled gap.
                    original_last = preflight_context["initial_samples"][-1]
                    for sample_index, row in enumerate(samples):
                        try:
                            parallel_admission.check_resources(original_first, row)
                            parallel_admission.check_resources(original_last, row)
                            if sample_index == 0 and row["swap_out_bytes"] != original_last["swap_out_bytes"]:
                                raise parallel_admission.AdmissionError(
                                    "parallel verification deferred: host swapped out between preflight windows")
                        except parallel_admission.AdmissionError as exc:
                            exc.rejected_sample = row
                            raise
                    save_preflight('observed')
                    require(worktree()[0] == binding, 'worktree changed during parallel preflight refresh')
                    verify_base(binding)
                    refreshed_age = parallel_admission.preflight_age(samples)
                    preflight_context['refresh']['post_refresh_age_seconds'] = refreshed_age
                    require(refreshed_age <= parallel_admission.MAX_PRELAUNCH_WINDOW_AGE_SECONDS,
                            'refreshed parallel preflight expired before launch')
                    immediate = parallel_admission.recheck(samples, original_first=original_first)
                else:
                    immediate = parallel_admission.recheck(samples)
                source = {key: binding[key] for key in ('head', 'tree')}
                if exact_workers == 8:
                    parallel_admission.check_eight_immediate(original_first, samples[-1], immediate)
                    witness = state_path.with_name(f'exact-eight-launch-{uuid4().hex}.json').resolve()
                operation_id = uuid4().hex
                parallel_admission.bind_launch(lease.fd, source, seed, deep, original_first, immediate,
                                               four_or_two=workers == 4, exact_workers=exact_workers,
                                               witness=witness, engine_pin=selection.pin, checkout=ROOT,
                                               preflight=preflight.resolve() if exact_workers == 8 else None,
                                               lease_binding={"lease": lease.row["lease"], "operation": operation_id})
            except (ValueError, OSError) as exc:
                details = dict(reason=str(exc))
                rejected = getattr(exc, 'rejected_sample', immediate)
                if rejected is not None:
                    details['rejected_sample'] = rejected
                save_preflight('deferred', **details)
                raise
            if exact_workers == 8:
                save_preflight('engine-observing', immediate=immediate, exact_eight_witness=str(witness))
            else:
                save_preflight('admitted', immediate=immediate)
        if disposable:
            lease.begin("disposable", execution=argv[4], port=disposable_port)
        elif kinds[index] in ('serial', 'deep'):
            lease.begin("shared")
        elif kinds[index] != 'parallel':
            lease.begin("focused")
        options.update(pass_fds=(lease.fd,), env=lease.planned_parallel_environment(operation_id)
                       if kinds[index] == 'parallel' else lease.environment(disposable=disposable))
        with private_output(log) as output:
            if disposable:
                status = run_disposable(argv, output, **options)
            elif kinds[index] == 'parallel' and exact_workers == 8:
                try:
                    status, proof = run_exact_eight(argv, output, options, witness, source, seed, deep,
                                                     original_first, immediate,
                                                     preflight=parallel_admission.private_json(preflight), lease=lease,
                                                     operation_id=operation_id)
                except (ValueError, OSError, KeyboardInterrupt) as exc:
                    save_preflight('deferred', immediate=immediate, exact_eight_witness=str(witness),
                                   reason=str(exc) if isinstance(exc, ValueError) else type(exc).__name__)
                    raise
                save_preflight('admitted', immediate=immediate, exact_eight_witness=str(witness),
                               observer_generation=proof['generation'])
            else:
                if kinds[index] == 'parallel':
                    lease.begin("parallel", engine_pin=selection.pin, operation_id=operation_id)
                status = run_owned(argv, lease=lease, cwd=ROOT, stdout=output, stderr=subprocess.STDOUT,
                                   parallel_operation_id=operation_id if kinds[index] == 'parallel' else None, **options).returncode
        if disposable:
            if status == 0:
                lease.complete(disposable=True, exit_code=status)
        elif kinds[index] != 'parallel' and status == 0:
            lease.complete(exit_code=status)
        if status != 0 and kinds[index] == 'parallel' and exact_workers == 8:
            reason = rf'(?:resource admission timed out|describe adapter exited {os.EX_TEMPFAIL}; see describe)'
            if re.search(rf'(?m)^Verification failed: {reason}\. Evidence: ', log.read_text()):
                save_preflight('deferred', immediate=immediate, exact_eight_witness=str(witness),
                               reason='exact-eight engine did not admit the approved profile')
                raise GateError(f'exact-eight verification deferred; inspect {log}; no fallback')
        if status == 1 and kinds[index] == 'parallel' and workers == 4:
            # Pinned DevCore reports a distinct terminal state for uncertain cleanup.
            reason = rf'(?:resource admission timed out|describe adapter exited {os.EX_TEMPFAIL}; see describe)'
            if re.search(rf'(?m)^Verification failed: {reason}\. Evidence: ', log.read_text()):
                save_preflight('deferred', immediate=immediate, reason='insufficient worker capacity')
                raise GateError(f'parallel verification deferred: four or two workers unavailable; inspect {log}')
        require(status == 0, f'local verification failed; inspect {log}; stop before OCR/hosted CI')
        if kinds[index].endswith('-test'):
            report = log.read_text()
            if kinds[index] == 'python-test':
                ran = re.search(r'(?m)^Ran ([1-9][0-9]*) tests? in ', report)
                status = re.fullmatch(r'OK(?: \(([^)\n]+)\))?', report.strip().splitlines()[-1] if report.strip() else '')
                details = status[1].split(', ') if status and status[1] else []
                known = all(re.fullmatch(r'(?:skipped|expected failures)=[0-9]+', item) for item in details)
                omitted = sum(int(item.split('=')[1]) for item in details) if known else 0
                require(ran and status and known and int(ran[1]) > omitted,
                        f'focused command reported no tests passing or unknown coverage; inspect {log}')
            else:
                require(re.search(r'(?m)^Result: [1-9][0-9]* passed', report),
                        f'focused command reported no tests; inspect {log}')
        require(worktree()[0] == binding, 'worktree changed during local verification')
        result = dict(command=argv, exit_code=0, log=str(log))
        effective = full_verification_lease.guarded_shared_command(argv)
        if effective != argv:
            result['effective_command'] = effective
        if disposable:
            result['disposable'] = disposable_evidence(argv, log)
        if kinds[index] == 'serial':
            require(re.search(r'(?m)^Result: [1-9][0-9]* passed$', log.read_text()),
                    f'serial verification did not report a complete ExUnit result; inspect {log}')
        if kinds[index] == 'parallel':
            require(local_verification.select_executable(exact_workers=exact_workers) == selection,
                    'installed DevCore changed during verification')
            run, record = local_verification.evidence_directory(log.read_text(), ROOT, exact_workers=exact_workers)
            verdict = local_verification.response(run / 'evidence', 'verify', exact=exact_workers == 8)
            source = {key: binding[key] for key in ('head', 'tree')}
            result['parallel'] = local_verification.validate_receipt(record, verdict, source,
                                                                     binding['base'], seed, deep,
                                                                     pin=selection.pin, exact_workers=exact_workers,
                                                                     run=run, witness=witness)
            actual = result['parallel']['workers']
            if exact_workers == 8:
                require(actual == 8, 'DevCore did not return exactly eight approved workers')
            elif workers == 4:
                require(actual in (2, 4), 'DevCore returned an unapproved worker count')
            else:
                require(actual <= (workers or 2), 'DevCore exceeded the approved worker limit')
            result['parallel']['evidence'] = str(run)
            result['parallel']['preflight'] = str(preflight)
            if exact_workers == 8:
                result['parallel']['preflight_sha256'] = hashlib.sha256(preflight.read_bytes()).hexdigest()
            verify_base(binding)
            lease.complete(exit_code=status)
        results.append(result)
    if disposable_port is not None:
        verify_base(binding)
    state = dict(binding=binding, local=results, ocr_history=prior)
    if assets is not None:
        state['serial_tailwind'] = assets
    return state


def private_output(path, *, exclusive=False):
    """Create private files before writing; never truncate unsafe existing files."""
    flags = os.O_WRONLY | os.O_CREAT | os.O_NOFOLLOW
    if exclusive:
        flags |= os.O_EXCL
    descriptor = os.open(path, flags, 0o600)
    try:
        info = os.fstat(descriptor)
        require(stat.S_ISREG(info.st_mode) and info.st_uid == os.getuid()
                and info.st_nlink == 1 and info.st_mode & 0o077 == 0,
                'evidence file must be private, owned and have a single link')
        os.ftruncate(descriptor, 0)
        return os.fdopen(descriptor, 'w')
    except BaseException:
        os.close(descriptor)
        raise


@contextmanager
def handoff_directory(directory):
    directory.mkdir(mode=0o700, exist_ok=True)
    info = directory.lstat()
    require(stat.S_ISDIR(info.st_mode) and info.st_uid == os.getuid()
            and info.st_mode & 0o077 == 0 and directory.resolve() == directory,
            'handoff directory permissions are not private')
    path = directory / 'lock'
    fd = os.open(path, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW | os.O_NONBLOCK, 0o600)
    try:
        info = os.fstat(fd)
        require(stat.S_ISREG(info.st_mode) and info.st_uid == os.getuid() and info.st_nlink == 1
                and info.st_mode & 0o077 == 0 and os.path.samestat(info, path.lstat()),
                'handoff lock must be private and owned')
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as exc:
            raise GateError('another handoff command owns this worktree') from exc
        yield
    finally:
        os.close(fd)


def main():
    global ROOT
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('stage', choices=['discover', 'discover-pr', 'local', 'preview', 'ocr', 'finish', 'hosted-finish'])
    parser.add_argument('--focused', action='append', default=[], help='argv string, no shell, for ticket-scoped proof')
    parser.add_argument('--verification', choices=('serial', 'parallel'), default=DEFAULT_VERIFICATION,
                        help='select the local verification backend')
    parser.add_argument('--disposable-port', type=int, help='serial only: fresh disposable TEST per Mix command')
    parser.add_argument('--seed', type=int, help='explicit ExUnit seed for local verification')
    parser.add_argument('--workers', type=int, choices=(1, 2), help='upper bound for local parallel admission, default 2')
    parser.add_argument('--four-or-two', action='store_true',
                        help='Kubuntu qualification only: request four workers, accept two or defer')
    parser.add_argument('--exact-workers', type=int, choices=(8,),
                        help='Kubuntu qualification only: explicit exact eight or defer')
    parser.add_argument('--approve-parallel', action='store_true',
                        help='confirm owner approval for this opt-in invocation')
    parser.add_argument('--deep', action='store_true', help='also run check.deep for locally applicable scope')
    parser.add_argument('--pr', type=int, help='optional disambiguation; ordinarily discovered from the worktree')
    parser.add_argument('--budget', type=int, default=DEFAULT_BUDGET, help='soft aggregate OCR token budget')
    parser.add_argument('--exclude', default='', help='explicit OCR gitignore patterns; disclose each reason in PR')
    parser.add_argument('--ticket', help='WELL identifier for the final evidence summary')
    parser.add_argument('--retry-reason', help='explicit reason for another paid attempt on the same local receipt')
    parser.add_argument('--disposition-review', type=int, help='existing independent exact-head GitHub PR review ID')
    parser.add_argument('--scope-review', type=int, help='counterpart exact-head COMMENTED eligibility review for hosted-finish only')
    args = parser.parse_args()
    try:
        require(not any(os.environ.get(k, '').lower() not in ('', '0', 'false') for k in ('CI', 'GITHUB_ACTIONS')),
                'local developer machine only; subscription-backed OCR is forbidden in CI')
        require(args.disposable_port is None or args.stage == 'local', '--disposable-port requires local verification')
        require(not args.four_or_two or args.stage == 'local', '--four-or-two requires local verification')
        require(args.exact_workers is None or args.stage == 'local', '--exact-workers requires local verification')
        if args.exact_workers is not None:
            require(args.verification == 'parallel' and args.approve_parallel and args.workers is None
                    and not args.four_or_two and args.disposable_port is None
                    and parallel_admission.is_kubuntu_host(),
                    '--exact-workers 8 requires explicit Kubuntu parallel qualification without other worker options')
        require(not args.approve_parallel or args.stage == 'local', '--approve-parallel requires local verification')
        require(args.scope_review is None or args.stage == 'hosted-finish', '--scope-review requires hosted-finish')
        if args.stage == 'hosted-finish':
            require(args.ticket and re.fullmatch(r'WELL-[1-9][0-9]*', args.ticket)
                    and args.scope_review is not None and args.scope_review > 0, 'hosted-finish requires ticket and scope review')
            require(not args.focused and not args.deep and args.verification == DEFAULT_VERIFICATION
                    and args.seed is None and args.workers is None and not args.disposition_review
                    and not args.retry_reason and not args.exclude and args.budget == DEFAULT_BUDGET,
                    'hosted-finish does not accept local or OCR options')
        validate_disposable_port(args.verification, args.disposable_port)
        ROOT = Path(command('git', 'rev-parse', '--show-toplevel'))
        binding, paths = worktree()
        if args.stage in ('discover', 'discover-pr'):
            # Local discovery always works without a PR. Ask for remote association
            # explicitly with --pr or at the final handoff checkpoint.
            result = dict(worktree=str(ROOT), binding=binding, paths=paths, evidence='local candidate only')
            if args.stage == 'discover-pr' or args.pr is not None:
                result['pr'] = discover_pr(binding['head'], args.pr)
            print(json.dumps(result, indent=2))
            return 0
        if args.stage == 'hosted-finish':
            # Explicit separate evidence route, with no local state read/write,
            # local execution receipt, OCR or resource lease.
            try:
                pr = discover_pr(binding['head'], args.pr)
                hosted_verification.ordinary_paths(paths, pr['number'])
                changes = hosted_verification.change_modes(command('git', 'diff', '--raw', '--no-abbrev',
                    '--no-renames', '-z', f'{binding["merge_base"]}..{binding["head"]}'), paths)
                proof = collect_ci(binding, paths, pr['number'], witnessed_base=True)['evidence']
                tracked = {}
                for line in command('git', 'ls-tree', '-r', binding['head'], 'test').splitlines():
                    meta, path = line.split('\t', 1)
                    mode, kind, blob = meta.split()
                    if kind == 'blob' and mode in ('100644', '100755'):
                        tracked[path] = blob
                report = hosted_verification.finish(binding=binding, paths=paths, ticket=args.ticket,
                    pr=pr, ci=proof, changes=changes, review_id=args.scope_review, api=api, blobs=tracked, fresh_binding=worktree)
            except (KeyError, TypeError, AttributeError, IndexError, OverflowError) as exc:
                raise GateError('malformed hosted verification evidence; no handoff') from exc
            print(json.dumps(report, indent=2))
            return 0
        directory = Path(command('git', 'rev-parse', '--path-format=absolute', '--git-path', 'agent-handoff'))
        state_path = directory / 'state.json'
        if args.stage == 'local':
            # Read-only exact source binding may precede the lease; all local
            # evidence writes and work commands are inside local's common lease.
            verify_base(binding)
            require(args.seed is None or 0 <= args.seed <= 1_000_000, 'invalid ExUnit seed')
            local(state_path, binding, paths, args.focused, args.deep,
                  verification=args.verification, seed=args.seed, workers=args.workers,
                  parallel_approved=args.approve_parallel, disposable_port=args.disposable_port,
                  four_or_two=args.four_or_two, lock_evidence=True, exact_workers=args.exact_workers)
            return 0
        with handoff_directory(directory):
            state = decode(state_path.read_text()) if state_path.exists() else {}
            if args.stage == 'preview':
                state.pop('prepared', None)
                write_state(state_path, state)
                exclusions = args.exclude
                state['prepared'] = prepare_preview(state, binding, paths, budget=args.budget, exclude=exclusions)
                write_state(state_path, state)
                print(json.dumps(state['prepared'], indent=2))
                return 0
            if args.stage == 'ocr':
                prepared = state.get('prepared')
                require(isinstance(prepared, dict), 'run preview after local verification first')
                require(not state.get('attempts') or (args.retry_reason and args.retry_reason.strip()),
                        'paid OCR already attempted; inspect preserved evidence and supply --retry-reason for a deliberate rerun')
                fresh = prepare_preview(state, binding, paths, budget=prepared['budget'], exclude=prepared['exclude'])
                require(fresh['preview'] == prepared['preview'], 'OCR selection changed; inspect a new preview first')
                # auth status is captured, never printed or written to evidence.
                if state.get('ocr'):
                    state.setdefault('ocr_history', []).append(state['ocr'])
                state['ocr'] = dict(limitation='OCR attempt did not complete', prepared=prepared,
                                    command=ocr_args(binding, prepared['budget'], prepared['exclude']))
                write_state(state_path, state)
                require_subscription()
                require(worktree()[0] == binding, 'source changed before OCR')
                attempt = str(uuid4())
                result_path = directory / f'ocr-{attempt}.json'
                log_path = directory / f'ocr-{attempt}.log'
                state.setdefault('attempts', []).append(dict(result=str(result_path), log=str(log_path),
                                                            reason=args.retry_reason or 'first paid scan'))
                write_state(state_path, state)
                argv = ocr_args(binding, prepared['budget'], prepared['exclude'])
                print(f'Running {shlex.join(argv)}; result {result_path}', flush=True)
                with private_output(result_path, exclusive=True) as output, private_output(log_path, exclusive=True) as errors:
                    process = subprocess.run(argv, cwd=ROOT, stdout=output, stderr=errors)
                require(worktree()[0] == binding, 'source changed during OCR')
                try:
                    result = decode(result_path.read_text())
                except (ValueError, OSError):
                    result = None
                state['ocr'] = dict(result=result, command=argv, prepared=prepared, exit_code=process.returncode,
                                    limitation=f'OCR exit {process.returncode}; inspect private attempt evidence')
                write_state(state_path, state)
                require(process.returncode == 0 and result is not None, f'OCR CLI failed; inspect private result/log at {directory}')
                summary = validate_ocr(result, prepared['preview'], binding, prepared['budget'])
                state['ocr'] = dict(summary=summary, result=result, command=argv, prepared=prepared)
                write_state(state_path, state)
                print(json.dumps(summary, indent=2))
                if summary['findings']:
                    raise GateError('OCR findings require independent disposition or verified repair; keep Draft')
                return 0
            require(args.ticket and re.fullmatch(r'WELL-[1-9][0-9]*', args.ticket), 'finish requires the execution ticket')
            require_local(state, binding)
            verify_base(binding)
            pr = discover_pr(binding['head'], args.pr)
            reuse = proof_binding(state, binding)
            fresh_ci = collect_ci(binding, paths, pr['number'])
            review = api(f'pulls/{pr["number"]}/reviews/{args.disposition_review}') if args.disposition_review else None
            summary = optional_ocr(state, binding, review, pr.get("user"))
            require(worktree()[0] == binding, 'source changed while finishing')
            print(json.dumps(dict(ticket=args.ticket, binding=binding, local=state['local'], ci=fresh_ci,
                                  implementation_binding=state['binding'], proof_binding=reuse,
                                  ocr=summary,
                                  disposition_review=args.disposition_review,
                                  risks='Excluded paths require independent full-diff review. OCR is advisory.',
                                  status='awaiting independent Master Gate'), indent=2))
            return 0
    except (GateError, OSError, ValueError, KeyError, TypeError, AttributeError) as exc:
        print(f'BLOCKED: {exc}', file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main())
