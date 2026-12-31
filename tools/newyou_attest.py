"""GitHub account checks for PR authorship and independent review."""
from __future__ import annotations

from datetime import datetime, timedelta, timezone
import json
import os
from pathlib import Path
import re
import shlex
import stat
import subprocess
from urllib.parse import quote, urlencode

from tools.ci_attestation import AttestationError, require

REPOSITORY = 'Carpe-Diem-Media/NewYou'
FOUNDER_LOGIN = 'JCSchoeman96'
FOUNDER_ID = 216185530
ORGANIZATION_ID = 352920747
REPOSITORY_ID = 1332946467
AGENT_LOGIN = 'JC-Agents'
AGENT_ID = 355419376
PR_ACCOUNTS = {AGENT_LOGIN: AGENT_ID, FOUNDER_LOGIN: FOUNDER_ID}
CODEOWNERS = f'* @{FOUNDER_LOGIN} @{AGENT_LOGIN}\n'
HTTPS_URL = f'https://github.com/{REPOSITORY}.git'
SSH_URL = f'git@github.com:{REPOSITORY}.git'
HTTPS_OPTIONS = ('-c', 'credential.helper=', '-c', 'credential.helper=!gh auth git-credential')
ZERO_SHA = '0' * 40
ACTIVITY_LIMIT = 100
PUSH_PROOF_AGE = timedelta(minutes=10)
CLOCK_SKEW = timedelta(seconds=5)


def pr_account(user: dict) -> str:
    login = user.get('login') if isinstance(user, dict) else None
    require(isinstance(login, str) and login in PR_ACCOUNTS and user.get('id') == PR_ACCOUNTS[login],
            'PR workflow requires authenticated JC-Agents or JCSchoeman96')
    return login


def counterpart(user: dict) -> str:
    return FOUNDER_LOGIN if pr_account(user) == AGENT_LOGIN else AGENT_LOGIN


def verify_pr_event(event: dict) -> None:
    """Validate PR authorship; native review rules govern the latest push."""
    # A synchronization event can be triggered by the other authorized account.
    # Do not conflate the event sender with the PR author or final reviewer.
    pr_account(event['pull_request']['user'])


def founder_account_id(repository: dict) -> int:
    """Resolve the founder account independently of the organization owner ID."""
    from tools import ci_attestation as ci
    owner = repository.get('owner', {})
    require(repository.get('id') == REPOSITORY_ID and repository.get('full_name') == REPOSITORY
            and owner.get('id') == ORGANIZATION_ID and owner.get('login') == 'Carpe-Diem-Media'
            and owner.get('type') == 'Organization', 'repository owner is unverifiable')
    membership = ci._api(f'orgs/Carpe-Diem-Media/memberships/{FOUNDER_LOGIN}')
    require(membership.get('state') == 'active' and membership.get('role') == 'admin'
            and membership.get('organization', {}).get('id') == ORGANIZATION_ID
            and membership.get('organization', {}).get('login') == 'Carpe-Diem-Media'
            and membership.get('user', {}).get('id') == FOUNDER_ID
            and membership.get('user', {}).get('login') == FOUNDER_LOGIN,
            'founder organization ownership is unverifiable')
    return FOUNDER_ID


def pr_preflight(pr_number: int | None = None) -> str:
    """Fail closed on actual authentication and the existing PR author, read-only."""
    from tools import ci_attestation as ci
    actor = pr_account(ci._api('user'))
    if pr_number is not None:
        pr = ci._api(f'repos/{REPOSITORY}/pulls/{pr_number}')
        require(pr_account(pr['user']) == actor, 'existing PR belongs to the other account')
    return actor


def _probe(argv: list[str], allowed=(0,)) -> subprocess.CompletedProcess:
    """Capture diagnostics privately; never include command output/config in errors."""
    try:
        result = subprocess.run(argv, capture_output=True, text=True, timeout=20, check=False)
    except (OSError, UnicodeError, subprocess.SubprocessError) as exc:
        raise AttestationError('routine push transport probe unavailable') from exc
    require(result.returncode in allowed, 'routine push transport probe failed')
    return result


def _git(*args: str, allowed=(0,)) -> subprocess.CompletedProcess:
    return _probe(['git', *args], allowed)


def _metadata(path: str) -> dict:
    try:
        data = json.loads(_probe(['gh', 'api', '--hostname', 'github.com', path]).stdout)
    except (AttestationError, ValueError) as exc:
        raise AttestationError('authenticated GitHub metadata unavailable') from exc
    require(isinstance(data, dict), 'GitHub metadata malformed')
    return data


def _metadata_list(path: str, *, paginate=False) -> list:
    try:
        args = ['gh', 'api', '--hostname', 'github.com']
        if paginate:
            args.extend(['--paginate', '--slurp'])
        data = json.loads(_probe([*args, path]).stdout)
    except (AttestationError, ValueError) as exc:
        raise AttestationError('authenticated GitHub list metadata unavailable') from exc
    require(isinstance(data, list), 'GitHub list evidence malformed')
    if paginate:
        require(all(isinstance(page, list) for page in data), 'GitHub list pages malformed')
        data = [row for page in data for row in page]
    require(all(isinstance(row, dict) for row in data), 'GitHub list rows malformed')
    return data


def _routine_context(pr_number: int | None, ref: str, head: str) -> str:
    """Require one of the authorized actors and, if present, the actual source PR."""
    require(os.environ.get('GH_HOST', 'github.com') in ('', 'github.com'),
            'routine push requires the canonical GitHub host')
    require(not any(os.environ.get(key) for key in
                    ('GH_TOKEN', 'GITHUB_TOKEN', 'GH_ENTERPRISE_TOKEN', 'GITHUB_ENTERPRISE_TOKEN')),
            'routine push requires an explicit authenticated account context, not ambient token override')
    actor = pr_account(_metadata('user'))
    repository = _metadata(f'repos/{REPOSITORY}')
    require(repository.get('id') == REPOSITORY_ID and repository.get('full_name') == REPOSITORY
            and repository.get('default_branch') == 'main', 'routine push repository identity is unverifiable')
    if pr_number is not None:
        require(type(pr_number) is int and pr_number > 0 and head != ZERO_SHA,
                'invalid existing routine PR intent')
        pr = _metadata(f'repos/{REPOSITORY}/pulls/{pr_number}')
        source = pr.get('head')
        base = pr.get('base')
        require(isinstance(source, dict) and isinstance(base, dict)
                and isinstance(source.get('repo'), dict) and isinstance(base.get('repo'), dict),
                'existing routine PR metadata is malformed')
        require(pr.get('number') == pr_number and pr.get('state') == 'open'
                and pr_account(pr.get('user')) == actor
                and source['repo'].get('id') == REPOSITORY_ID
                and source.get('ref') == ref.removeprefix('refs/heads/') and source.get('sha') == head
                and base['repo'].get('id') == REPOSITORY_ID and base.get('ref') == 'main',
                'existing routine PR actor/source/ref differs')
    return actor


def _intent(ref: str, before: str, after: str) -> None:
    require(isinstance(ref, str) and ref.startswith('refs/heads/') and ref != 'refs/heads/main',
            'routine push requires an explicit non-main source branch')
    _git('check-ref-format', ref)
    require(all(isinstance(value, str) and re.fullmatch(r'[0-9a-f]{40}', value)
                for value in (before, after)) and after != ZERO_SHA and before != after,
            'routine push requires distinct exact before/after revisions')


def _named_ref(ref: str) -> str:
    suffix = quote(ref.removeprefix('refs/'), safe='/')
    rows = _metadata_list(f'repos/{REPOSITORY}/git/matching-refs/{suffix}?per_page=100',
                          paginate=True)
    require(all(isinstance(row.get('ref'), str) and row['ref'].startswith(ref) for row in rows),
            'routine source ref evidence malformed')
    matches = [row for row in rows if row['ref'] == ref]
    require(len(matches) <= 1, 'routine source ref is ambiguous')
    if not matches:
        require(not any(row['ref'].startswith(ref + '/') for row in rows),
                'routine source ref conflicts with existing descendants')
        return ZERO_SHA
    obj = matches[0].get('object')
    require(isinstance(obj, dict), 'routine source ref commit metadata malformed')
    sha = obj.get('sha')
    require(obj.get('type') == 'commit' and isinstance(sha, str)
            and re.fullmatch(r'[0-9a-f]{40}', sha) and sha != ZERO_SHA,
            'routine source ref does not bind an actual commit')
    return sha


def _transport_environment() -> None:
    require(os.environ.get('GIT_CONFIG_COUNT', '0') in ('', '0')
            and not any(os.environ.get(key) for key in
                        ('GIT_CONFIG', 'GIT_CONFIG_PARAMETERS', 'GIT_SSH', 'GIT_SSH_VARIANT',
                         'GIT_ASKPASS', 'SSH_ASKPASS', 'GIT_SSL_NO_VERIFY')),
            'routine push environment contains ambiguous transport override')


def _canonical_url(url: str, options=()) -> None:
    expanded = _git(*options, 'ls-remote', '--get-url', url).stdout.strip()
    require(expanded == url, 'canonical routine push URL is rewritten')
    # Check both fetch and push-specific effective rewrites. Never display them.
    config = _git(*options, 'config', '--get-regexp',
                  r'^url\..*\.(insteadof|pushinsteadof)$', allowed=(0, 1))
    for line in config.stdout.splitlines():
        parts = line.split(None, 1)
        require(len(parts) == 2 and bool(parts[1]), 'URL rewrite configuration is ambiguous')
        require(not url.startswith(parts[1]), 'canonical routine push URL has a configured rewrite')


def _url_config(name: str, options=()) -> str:
    result = _git(*options, 'config', '--get-urlmatch', name, HTTPS_URL, allowed=(0, 1))
    return result.stdout.strip() if result.returncode == 0 else ''


def _https_transport(actor: str) -> None:
    require(not os.environ.get('GIT_SSH_COMMAND'), 'HTTPS transport conflicts with SSH override')
    require(os.environ.get('GIT_TERMINAL_PROMPT') == '0', 'HTTPS routine push requires non-interactive credentials')
    _canonical_url(HTTPS_URL, HTTPS_OPTIONS)
    require(_url_config('credential.helper', HTTPS_OPTIONS) == '!gh auth git-credential'
            and _url_config('credential.username', HTTPS_OPTIONS) in ('', actor)
            and not _url_config('http.extraHeader', HTTPS_OPTIONS)
            and not _url_config('http.cookieFile', HTTPS_OPTIONS)
            and _url_config('http.sslVerify', HTTPS_OPTIONS).lower() in ('', 'true', 'yes', 'on', '1')
            and not _git('config', '--get-all', 'core.askpass', allowed=(0, 1)).stdout.strip(),
            'HTTPS credential or TLS configuration does not match the approved helper context')


def _ssh_options(public_key: str) -> list[str]:
    """Bind existing public selector and socket, rejecting a private-key file."""
    require(isinstance(public_key, str) and bool(public_key), 'explicit SSH public selector required')
    path = Path(public_key)
    agent_name = os.environ.get('SSH_AUTH_SOCK', '')
    agent = Path(agent_name)
    require(path.is_absolute() and path.suffix == '.pub' and agent_name and agent.is_absolute(),
            'SSH requires absolute public selector and existing agent socket')
    try:
        socket_status = agent.stat()
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        try:
            key_status = os.fstat(fd)
            require(stat.S_ISREG(key_status.st_mode) and key_status.st_size <= 8192
                    and key_status.st_uid == os.getuid() and not key_status.st_mode & 0o022,
                    'SSH public selector must be regular and user-controlled')
            # Read just the non-secret public-format header; never return its
            # bytes, key body, fingerprint or other SSH probe output.
            kind = bytearray()
            delimiter = b''
            for _ in range(65):
                item = os.read(fd, 1)
                if item in (b'', b' ', b'\n', b'\r', b'\t'):
                    delimiter = item
                    break
                kind.extend(item)
            require(delimiter == b' ' and bytes(kind) in (b'ssh-ed25519', b'ssh-rsa',
                                     b'ecdsa-sha2-nistp256', b'ecdsa-sha2-nistp384', b'ecdsa-sha2-nistp521',
                                     b'sk-ssh-ed25519@openssh.com', b'sk-ecdsa-sha2-nistp256@openssh.com'),
                    'SSH selector is not a recognized OpenSSH public-key file')
        finally:
            os.close(fd)
    except OSError as exc:
        raise AttestationError('SSH public selector or agent socket unavailable') from exc
    require(stat.S_ISSOCK(socket_status.st_mode) and socket_status.st_uid == os.getuid(),
            'SSH agent socket invalid')
    return ['ssh', '-F', '/dev/null', '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=yes',
            '-o', 'UpdateHostKeys=no', '-o', 'IdentitiesOnly=yes', '-o', f'IdentityAgent={agent_name}',
            '-i', public_key]


def _ssh_transport(actor: str, public_key: str) -> None:
    options = _ssh_options(public_key)
    # Require the exact shell-quoted argv intended for the real Git invocation.
    # The probe itself executes a fixed argv, never arbitrary shell text.
    require(os.environ.get('GIT_SSH_COMMAND') == shlex.join(options),
            'SSH planned Git command differs from explicit approved transport')
    _canonical_url(SSH_URL)
    result = _probe([*options, '-T', 'git@github.com'], allowed=(1,))
    greeting = f"Hi {actor}! You've successfully authenticated, but GitHub does not provide shell access."
    require((result.stdout + result.stderr).strip() == greeting,
            'actual SSH GitHub greeting does not match routine API actor')


def _timestamp(value: str) -> datetime:
    require(isinstance(value, str) and bool(re.fullmatch(r'\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?Z', value)),
            'push chronology timestamp malformed')
    try:
        return datetime.fromisoformat(value.replace('Z', '+00:00'))
    except ValueError as exc:
        raise AttestationError('push chronology timestamp malformed') from exc


def _utc_now() -> datetime:
    return datetime.now(timezone.utc).replace(microsecond=0)


def routine_push_preflight(pr_number: int | None, transport: str, ref: str, before: str,
                           after: str, ssh_public_key: str | None = None) -> dict:
    """Read-only exact intent and actual per-command transport witness before publication."""
    _transport_environment()
    _intent(ref, before, after)
    require(_git('rev-parse', 'HEAD').stdout.strip() == after, 'local HEAD differs from routine push intent')
    if before != ZERO_SHA:
        _git('merge-base', '--is-ancestor', before, after)
    actor = _routine_context(pr_number, ref, before)
    require(_named_ref(ref) == before, 'routine source ref changed before push')
    if transport == 'https':
        require(ssh_public_key is None, 'HTTPS transport must not include SSH selector')
        _https_transport(actor)
    elif transport == 'ssh':
        _ssh_transport(actor, ssh_public_key)
    else:
        raise AttestationError('explicit approved routine push transport required')
    require(_named_ref(ref) == before and _routine_context(pr_number, ref, before) == actor,
            'routine ref or account changed during transport preflight')
    return {'status': 'TRANSPORT_PREFLIGHT', 'actor': actor, 'actor_id': PR_ACCOUNTS[actor],
            'transport': transport, 'ref': ref, 'before': before, 'after': after,
            'checked_at': _utc_now().isoformat().replace('+00:00', 'Z')}


def routine_push_proof(pr_number: int | None, ref: str, before: str, after: str, started_at: str) -> dict:
    """Read-only actual latest provider Activity actor; no assumed commit/pusher equality."""
    _intent(ref, before, after)
    started = _timestamp(started_at)
    now = _utc_now()
    require(timedelta(0) <= now - started <= PUSH_PROOF_AGE,
            'routine push preflight time is stale or future')
    actor = _routine_context(pr_number, ref, after)
    require(_named_ref(ref) == after, 'routine source ref changed after push')
    query = urlencode({'ref': ref, 'per_page': ACTIVITY_LIMIT})
    rows = _metadata_list(f'repos/{REPOSITORY}/activity?{query}')
    require(rows and len(rows) <= ACTIVITY_LIMIT, 'routine push Activity unavailable or malformed')
    require(all(row.get('ref') == ref and isinstance(row.get('activity_type'), str)
                and all(isinstance(row.get(field), str) and re.fullmatch(r'[0-9a-f]{40}', row[field])
                        for field in ('before', 'after')) for row in rows),
            'routine push Activity ref or revision malformed')
    times = [_timestamp(row.get('timestamp')) for row in rows]
    require(all(a >= b for a, b in zip(times, times[1:]))
            and (len(times) == 1 or times[0] > times[1])
            and (len(times) < ACTIVITY_LIMIT or times[-1] < started - CLOCK_SKEW),
            'routine push Activity latest event is ambiguous or truncated')
    expected_type = 'branch_creation' if before == ZERO_SHA else 'push'
    latest = rows[0]
    matching = [row for row, at in zip(rows, times)
                if at >= started - CLOCK_SKEW and row.get('before') == before and row.get('after') == after]
    require(len(matching) == 1 and matching[0] is latest
            and latest['activity_type'] == expected_type
            and started - CLOCK_SKEW <= times[0] <= now + CLOCK_SKEW,
            'routine push Activity does not attest exact fresh expected ref transition')
    require(pr_account(latest.get('actor')) == actor,
            'actual routine push Activity actor differs from authenticated API account')
    require(_named_ref(ref) == after and _routine_context(pr_number, ref, after) == actor,
            'routine source ref or account changed during push proof')
    return {'status': 'PUSH_ACTOR_VERIFIED', 'actor': actor, 'actor_id': PR_ACCOUNTS[actor],
            'ref': ref, 'before': before, 'after': after, 'activity_type': expected_type,
            'activity_timestamp': latest['timestamp']}

def main() -> int:
    """Run read-only routine push identity checks or reject retired custody commands."""
    import argparse
    import sys
    if len(sys.argv) > 1 and sys.argv[1] in ('pr-preflight', 'pr-push-proof'):
        parser = argparse.ArgumentParser(description='Read-only routine PR identity and push evidence')
        parser.add_argument('phase', choices=['pr-preflight', 'pr-push-proof'])
        parser.add_argument('--pr', type=int)
        parser.add_argument('--transport', choices=['https', 'ssh'])
        parser.add_argument('--ref')
        parser.add_argument('--before')
        parser.add_argument('--after')
        parser.add_argument('--started-at')
        parser.add_argument('--ssh-public-key')
        args = parser.parse_args()
        try:
            if args.phase == 'pr-preflight' and not any((args.transport, args.ref, args.before,
                                                         args.after, args.started_at, args.ssh_public_key)):
                actor = pr_preflight(args.pr)
                print(f'PR API identity preflight passed (metadata only): {actor}')
                return 0
            require(all((args.ref, args.before, args.after)), 'exact routine push ref, before and after required')
            if args.phase == 'pr-preflight':
                require(args.transport and args.started_at is None, 'explicit routine push transport required')
                proof = routine_push_preflight(args.pr, args.transport, args.ref, args.before,
                                               args.after, args.ssh_public_key)
            else:
                require(args.started_at and not args.transport and not args.ssh_public_key,
                        'post-push proof requires preflight checked_at, not transport parameters')
                proof = routine_push_proof(args.pr, args.ref, args.before, args.after, args.started_at)
        except AttestationError as error:
            print(f'PR identity check failed: {error}', file=sys.stderr)
            return 1
        except (KeyError, TypeError, ValueError, AttributeError, OSError):
            print('PR identity check failed: malformed or unavailable evidence', file=sys.stderr)
            return 1
        print(json.dumps(proof, sort_keys=True))
        return 0
    print("Routine founder custody is retired. Use native GitHub review and the "
          "read-only tools.ci_attestation native-candidate/native-result commands.", file=sys.stderr)
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
