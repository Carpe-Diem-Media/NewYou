from __future__ import annotations

import unittest
from tools import newyou_attest as attest


class FounderIdentityTests(unittest.TestCase):
    def test_founder_must_be_active_organization_owner(self):
        from unittest.mock import patch
        repository = {'id': 1332946467, 'full_name': 'Carpe-Diem-Media/NewYou',
                      'owner': {'id': 352920747, 'login': 'Carpe-Diem-Media', 'type': 'Organization'}}
        membership = {'state': 'active', 'role': 'admin',
                      'organization': {'id': 352920747, 'login': 'Carpe-Diem-Media'},
                      'user': {'id': 216185530, 'login': 'JCSchoeman96'}}
        with patch('tools.ci_attestation._api', return_value=membership):
            self.assertEqual(216185530, attest.founder_account_id(repository))
        for change in ({'state': 'pending'}, {'role': 'member'},
                       {'user': {'id': 1, 'login': 'JCSchoeman96'}},
                       {'organization': {'id': 1, 'login': 'Carpe-Diem-Media'}}):
            with self.subTest(change=change), patch('tools.ci_attestation._api', return_value=dict(membership, **change)):
                with self.assertRaises(attest.AttestationError):
                    attest.founder_account_id(repository)

    def test_organization_identity_cannot_replace_founder_account(self):
        from unittest.mock import patch
        repository = {'id': 1332946467, 'full_name': 'Carpe-Diem-Media/NewYou',
                      'owner': {'id': 352920747, 'login': 'Carpe-Diem-Media', 'type': 'Organization'}}
        membership = {'state': 'active', 'role': 'admin',
                      'organization': {'id': 352920747, 'login': 'Carpe-Diem-Media'},
                      'user': {'id': 352920747, 'login': 'Carpe-Diem-Media'}}
        with patch('tools.ci_attestation._api', return_value=membership), self.assertRaises(attest.AttestationError):
            attest.founder_account_id(repository)

    def test_retired_custody_command_fails_without_writing(self):
        from unittest.mock import patch
        with patch('builtins.print'), patch('builtins.open') as file:
            self.assertEqual(1, attest.main())
            file.assert_not_called()


class PRPreflightTests(unittest.TestCase):
    def test_either_account_can_open_and_update_its_own_pr(self):
        from unittest.mock import patch
        for login, account_id in attest.PR_ACCOUNTS.items():
            actor = {'login': login, 'id': account_id}
            with self.subTest(login=login):
                with patch('tools.ci_attestation._api', side_effect=[actor, {'user': actor}]):
                    self.assertEqual(login, attest.pr_preflight(237))
                with patch('tools.ci_attestation._api', return_value=actor):
                    self.assertEqual(login, attest.pr_preflight())

    def test_pr_events_accept_either_account_and_cross_account_sync(self):
        for login, account_id in attest.PR_ACCOUNTS.items():
            author = {'login': login, 'id': account_id}
            other = attest.counterpart(author)
            opened = {'action': 'opened', 'pull_request': {'user': author}}
            with self.subTest(author=login):
                attest.verify_pr_event(opened)
                attest.verify_pr_event(dict(opened, action='synchronize', sender=author))
                attest.verify_pr_event(dict(opened, action='synchronize',
                                            sender={'login': other, 'id': attest.PR_ACCOUNTS[other]}))

    def test_pr_events_reject_invalid_author_even_with_valid_sender(self):
        sender = {'login': attest.AGENT_LOGIN, 'id': attest.AGENT_ID}
        for author in ({}, {'login': attest.AGENT_LOGIN, 'id': 1},
                       {'login': 'someone', 'id': attest.AGENT_ID}):
            for action in ('opened', 'synchronize'):
                with self.subTest(author=author, action=action):
                    with self.assertRaises(attest.AttestationError):
                        attest.verify_pr_event({'action': action, 'sender': sender,
                                                'pull_request': {'user': author}})

    def test_wrong_missing_or_unavailable_authentication_fails_closed(self):
        from unittest.mock import patch
        for actor in ({},
                      {'login': 'JC-Agents', 'id': 1}, {'login': 'someone', 'id': 355419376}):
            with self.subTest(actor=actor), patch('tools.ci_attestation._api', return_value=actor):
                with self.assertRaises(attest.AttestationError):
                    attest.pr_preflight()
        with patch('tools.ci_attestation._api', side_effect=attest.AttestationError('authentication unavailable')):
            with self.assertRaises(attest.AttestationError):
                attest.pr_preflight()

    def test_other_accounts_pr_cannot_be_updated(self):
        from unittest.mock import patch
        actor = {'login': 'JC-Agents', 'id': 355419376}
        with patch('tools.ci_attestation._api', side_effect=[actor, {'user': {'login': 'JCSchoeman96', 'id': 216185530}}]):
            with self.assertRaises(attest.AttestationError):
                attest.pr_preflight(235)


class RoutinePushTestCase(unittest.TestCase):
    def setUp(self):
        from unittest.mock import patch
        self.patch = patch
        environment = patch.dict('os.environ', {}, clear=True)
        environment.start()
        self.addCleanup(environment.stop)

    def result(self, stdout='', stderr='', code=0):
        from subprocess import CompletedProcess
        return CompletedProcess([], code, stdout, stderr)

class RoutinePushTransportTests(RoutinePushTestCase):
    def test_https_requires_exact_helper_url_and_no_ambiguous_auth_settings(self):
        with self.assertRaisesRegex(attest.AttestationError, 'non-interactive'):
            attest._https_transport(attest.AGENT_LOGIN)
        terminal = self.patch.dict('os.environ', {'GIT_TERMINAL_PROMPT':'0'})
        terminal.start()
        self.addCleanup(terminal.stop)
        expected = {'credential.helper': '!gh auth git-credential', 'credential.username': 'JC-Agents'}
        for override in ({}, {'credential.helper': 'unapproved'},
                         {'credential.username': 'JCSchoeman96'}, {'http.sslVerify': 'false'}):
            config = dict(expected, **override)
            with self.subTest(override=list(override)), \
                 self.patch.object(attest, '_canonical_url') as canonical, \
                 self.patch.object(attest, '_url_config', side_effect=lambda k, _: config.get(k, '')), \
                 self.patch.object(attest, '_require_no_config_matches') as filters:
                if not override:
                    attest._https_transport(attest.AGENT_LOGIN)
                    canonical.assert_called_once_with(attest.HTTPS_URL, attest.HTTPS_OPTIONS)
                    self.assertEqual(filters.call_count, 6)
                    self.assertTrue(all(call.args[2] == attest.HTTPS_OPTIONS for call in filters.call_args_list))
                else:
                    with self.assertRaises(attest.AttestationError) as failure:
                        attest._https_transport(attest.AGENT_LOGIN)
                    self.assertNotIn('synthetic-canary', str(failure.exception))
        with self.patch.dict('os.environ', {'GIT_SSH_COMMAND': 'unexpected'}):
            with self.assertRaisesRegex(attest.AttestationError, 'conflicts'):
                attest._https_transport(attest.AGENT_LOGIN)

    def test_explicit_url_probe_rejects_fetch_and_push_rewrite_including_hidden_target(self):
        for url in (attest.HTTPS_URL, attest.SSH_URL):
            with self.subTest(url=url), self.patch.object(attest, '_git',
                    side_effect=[self.result(code=1), self.result(code=1), self.result(url)]) as git:
                attest._canonical_url(url)
                self.assertTrue(all('--name-only' in call.args for call in git.call_args_list[:2]))
                self.assertEqual(git.call_args_list[-1].args, ('ls-remote', '--get-url', url))
            for config in ('url.synthetic-canary-target.insteadof',
                           'url.synthetic-canary-target.pushinsteadof'):
                with self.subTest(config=config), self.patch.object(attest, '_git',
                        side_effect=[self.result(code=1), self.result(config + '\0')]) as git:
                    with self.assertRaises(attest.AttestationError) as failure:
                        attest._canonical_url(url)
                    self.assertNotIn('synthetic-canary', str(failure.exception))
                    self.assertEqual(git.call_count, 2)  # no expanded URL probe
            with self.patch.object(attest, '_git', side_effect=[self.result('remote.synthetic-canary.pushurl\0')]) as git:
                with self.assertRaisesRegex(attest.AttestationError, 'configured remote name') as failure:
                    attest._canonical_url(url)
                self.assertNotIn('synthetic-canary', str(failure.exception))
                self.assertEqual(git.call_count, 1)
            with self.patch.object(attest, '_git',
                                   side_effect=[self.result(code=1), self.result(code=1), self.result('unexpected')]):
                with self.assertRaisesRegex(attest.AttestationError, 'rewritten'):
                    attest._canonical_url(url)

    def test_name_only_config_absence_is_fail_closed(self):
        for response in (self.result(), self.result('http.synthetic-canary.extraheader\0'),
                         self.result(stderr='synthetic-canary', code=1),
                         self.result('synthetic-canary', code=1)):
            with self.patch.object(attest, '_git', return_value=response) as git:
                with self.assertRaisesRegex(attest.AttestationError, 'fixed category') as failure:
                    attest._require_no_config_matches(r'^http\.extraheader$', '!^$', attest.HTTPS_OPTIONS,
                                                     'fixed category')
                self.assertNotIn('synthetic-canary', str(failure.exception))
                self.assertIn('--name-only', git.call_args.args)
                self.assertIn('--null', git.call_args.args)
        with self.patch.object(attest, '_git', return_value=self.result(code=1)):
            attest._require_no_config_matches(r'^http\.extraheader$', '!^$', attest.HTTPS_OPTIONS,
                                             'fixed category')

    def test_actual_synthetic_git_config_multivalue_and_scoped_auth_refusals(self):
        # No network, helper execution, live HOME/config or actual push.
        from pathlib import Path
        from tempfile import TemporaryDirectory
        import subprocess
        for actor in attest.PR_ACCOUNTS:
            with self.subTest(actor=actor), TemporaryDirectory() as directory:
                root = Path(directory)
                home = root / 'home'
                home.mkdir()
                repo = root / 'repo'
                repo.mkdir()
                with self.patch.dict('os.environ', {'HOME': str(home), 'GIT_CONFIG_GLOBAL': '/dev/null',
                                                    'GIT_CONFIG_NOSYSTEM': '1', 'GIT_TERMINAL_PROMPT': '0'}):
                    def git(*args, allowed=(0,)):
                        result = attest._probe(['git', '-C', str(repo), *args], allowed)
                        if '--name-only' in args:
                            self.assertNotIn('synthetic-canary-value', result.stdout)
                        return result

                    git('init', '-q')
                    def add(key, value):
                        git('config', '--local', '--add', key, value)

                    with self.patch.object(attest, '_git', side_effect=git):
                        attest._https_transport(actor)
                        add('credential.https://github.com.helper', '')
                        add('credential.https://github.com.helper', '!gh auth git-credential')
                        add('credential.https://github.com.username', actor)
                        add('http.https://github.com/.extraHeader', '')
                        add('http.https://github.com/.extraHeader', '')
                        add('http.https://github.com/.sslVerify', 'true')
                        attest._https_transport(actor)
                        # Inherited generic or URL-specific values can be
                        # hidden by later empty or approved scalar results.
                        other = attest.FOUNDER_LOGIN if actor == attest.AGENT_LOGIN else attest.AGENT_LOGIN
                        cases = (
                            ('credential.helper', 'synthetic-canary-value', ''),
                            ('credential.https://github.com/Carpe-Diem-Media.helper',
                             'synthetic-canary-value', '!gh auth git-credential'),
                            ('credential.https://github.com/Carpe-Diem-Media.username', other, actor),
                            ('http.extraHeader', 'synthetic-canary-value', ''),
                            ('http.https://github.com/Carpe-Diem-Media.extraHeader', 'synthetic-canary-value', ''),
                            ('http.https://github.com/Carpe-Diem-Media.cookieFile', 'synthetic-canary-value', ''),
                            ('http.https://github.com/Carpe-Diem-Media.sslVerify', 'false', 'true'),
                            ('http.https://github.com/Carpe-Diem-Media.sslVerify', '', 'true'),
                            ('http.https://github.com/Carpe-Diem-Media.sslCert', 'synthetic-canary-value', ''),
                            ('http.https://github.com/Carpe-Diem-Media.sslKey', 'synthetic-canary-value', ''),
                            ('http.https://github.com/Carpe-Diem-Media.proxy', 'synthetic-canary-value', ''),
                            ('http.https://github.com/Carpe-Diem-Media.curloptResolve', 'synthetic-canary-value', ''),
                            ('core.askpass', 'synthetic-canary-value', ''),
                        )
                        for key, unsafe, reset in cases:
                            with self.subTest(key=key):
                                add(key, unsafe)
                                add(key, reset)
                                with self.assertRaises(attest.AttestationError) as failure:
                                    attest._https_transport(actor)
                                self.assertNotIn('synthetic-canary-value', str(failure.exception))
                                git('config', '--local', '--unset-all', key)
                                attest._https_transport(actor)
                        add('push.pushOption', 'synthetic-canary-value')
                        add('push.pushOption', '')
                        for options in (attest.HTTPS_OPTIONS, attest.PUSH_OPTIONS):
                            with self.assertRaisesRegex(attest.AttestationError, 'server push options') as failure:
                                attest._branch_push_context(options)
                            self.assertNotIn('synthetic-canary-value', str(failure.exception))
                        git('config', '--local', '--unset-all', 'push.pushOption')
                        for options in (attest.HTTPS_OPTIONS, attest.PUSH_OPTIONS):
                            attest._branch_push_context(options)
                        for url, options in ((attest.HTTPS_URL, attest.HTTPS_OPTIONS),
                                             (attest.SSH_URL, attest.PUSH_OPTIONS)):
                            with self.subTest(url=url):
                                add('url.https://example.invalid.insteadof', 'https://unrelated.invalid/')
                                attest._canonical_url(url, options)
                                git('config', '--local', '--unset-all', 'url.https://example.invalid.insteadof')
                                for name in ('insteadof', 'pushinsteadof'):
                                    key = f'url.https://example.invalid.{name}'
                                    add(key, url[:12])
                                    with self.assertRaisesRegex(attest.AttestationError, 'configured rewrite'):
                                        attest._canonical_url(url, options)
                                    git('config', '--local', '--unset-all', key)
                                key = f'remote.{url}.pushurl'
                                add(key, 'https://example.invalid/')
                                with self.assertRaisesRegex(attest.AttestationError, 'configured remote name'):
                                    attest._canonical_url(url, options)
                                git('config', '--local', '--unset-all', key)
                                attest._canonical_url(url, options)

    def test_environment_rejects_ambiguous_git_and_interactive_overrides(self):
        attest._transport_environment()
        with self.patch.dict('os.environ', {'GIT_CONFIG_COUNT': '0'}):
            attest._transport_environment()
        for name in ('GIT_CONFIG_COUNT', 'GIT_CONFIG_PARAMETERS', 'GIT_CONFIG', 'GIT_SSH',
                     'GIT_SSH_VARIANT', 'GIT_ASKPASS', 'SSH_ASKPASS', 'GIT_SSL_NO_VERIFY', 'GIT_DIR', 'GIT_WORK_TREE',
                     'GIT_COMMON_DIR', 'GIT_INDEX_FILE', 'GIT_REPLACE_REF_BASE', 'GIT_NO_REPLACE_OBJECTS',
                     'GIT_OBJECT_DIRECTORY', 'GIT_ALTERNATE_OBJECT_DIRECTORIES', 'GIT_NAMESPACE'):
            with self.subTest(name=name), self.patch.dict('os.environ', {name: 'synthetic'}):
                with self.assertRaisesRegex(attest.AttestationError, 'ambiguous transport'):
                    attest._transport_environment()
        for name in ('GIT_TRACE', 'GIT_TRACE_CURL', 'GIT_TRACE2_EVENT', 'GIT_CURL_VERBOSE', 'GH_DEBUG'):
            with self.patch.dict('os.environ', {name:'synthetic-canary'}):
                with self.assertRaisesRegex(attest.AttestationError, 'trace/debug') as failure:
                    attest._transport_environment()
                self.assertNotIn('synthetic-canary', str(failure.exception))

    def test_ssh_probes_exact_fixed_transport_greeting_and_exit_status(self):
        from pathlib import Path
        import shlex
        import socket
        from tempfile import TemporaryDirectory
        with TemporaryDirectory() as directory, socket.socket(socket.AF_UNIX) as agent:
            public = Path(directory) / 'public.pub'
            public.write_text('ssh-ed25519 inert-public-selector\n')
            public.chmod(0o600)
            path = str(Path(directory) / 'agent.sock')
            agent.bind(path)
            with self.patch.dict('os.environ', {'SSH_AUTH_SOCK': path}):
                options = ['ssh', '-F', '/dev/null', '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=yes',
                           '-o', 'UpdateHostKeys=no', '-o', 'IdentitiesOnly=yes', '-o', f'IdentityAgent={path}',
                           '-i', str(public)]
                self.assertEqual(attest._ssh_options(str(public)), options)
                with self.patch.dict('os.environ', {'GIT_SSH_COMMAND': shlex.join(options)+ '; echo bad'}):
                    with self.assertRaisesRegex(attest.AttestationError, 'planned Git command'):
                        attest._ssh_transport(attest.AGENT_LOGIN, str(public))
                with self.patch.dict('os.environ', {'GIT_SSH_COMMAND': shlex.join(options)}):
                    for actor in attest.PR_ACCOUNTS:
                        greeting = f"Hi {actor}! You've successfully authenticated, but GitHub does not provide shell access."
                        with self.patch.object(attest, '_canonical_url') as url, \
                             self.patch.object(attest, '_branch_push_context') as branch, \
                             self.patch('subprocess.run', return_value=self.result(stderr=greeting, code=1)) as run:
                            attest._ssh_transport(actor, str(public))
                            url.assert_called_once_with(attest.SSH_URL, attest.PUSH_OPTIONS)
                            branch.assert_called_once_with(attest.PUSH_OPTIONS)
                            self.assertEqual(run.call_args.args[0], [*options, '-T', 'git@github.com'])
                        for response in (self.result(stderr=greeting, code=0),
                                         self.result(stderr=greeting+'\nsynthetic-canary', code=1),
                                         self.result(stderr='Hi wrong-account! synthetic-canary', code=1)):
                            with self.patch.object(attest, '_canonical_url'), \
                                 self.patch.object(attest, '_branch_push_context'), \
                                 self.patch('subprocess.run', return_value=response):
                                with self.assertRaises(attest.AttestationError) as failure:
                                    attest._ssh_transport(actor, str(public))
                                self.assertNotIn('synthetic-canary', str(failure.exception))
                private_lookalike = Path(directory) / 'wrong.pub'
                private_lookalike.write_text('-----BEGIN private canary')
                private_lookalike.chmod(0o600)
                with self.assertRaisesRegex(attest.AttestationError, 'not a recognized'):
                    attest._ssh_options(str(private_lookalike))
                symlink = Path(directory) / 'link.pub'
                symlink.symlink_to(public)
                with self.assertRaises(attest.AttestationError):
                    attest._ssh_options(str(symlink))

    def test_metadata_is_bound_to_explicit_host_and_malformed_payload_fails_closed(self):
        with self.patch.object(attest, '_probe',
                               return_value=self.result('{"login":"JC-Agents","id":355419376}')) as probe:
            self.assertEqual(attest.pr_account(attest._metadata('user')), attest.AGENT_LOGIN)
            self.assertEqual(probe.call_args.args[0], ['gh','api','--hostname','github.com','user'])
        with self.patch.object(attest, '_probe', return_value=self.result('[[{"ref":"refs/heads/a"}]]')):
            self.assertEqual(attest._metadata_list('path', paginate=True), [{'ref':'refs/heads/a'}])
        for invalid in ('synthetic-canary', '{"secret":"synthetic-canary"}', '[1]', '[{}]'):
            with self.subTest(invalid=invalid), self.patch.object(attest, '_probe', return_value=self.result(invalid)):
                with self.assertRaises(attest.AttestationError) as failure:
                    attest._metadata_list('path', paginate=True)
                self.assertNotIn('synthetic-canary', str(failure.exception))


class RoutinePushEvidenceTests(RoutinePushTestCase):
    """The exact expected branch transition and actual latest Activity actor."""
    REF = 'refs/heads/well/source'
    OLD = 'a' * 40
    HEAD = 'b' * 40
    START = '2026-12-31T08:30:00Z'
    EVENT = '2026-12-31T08:30:10Z'

    def now(self):
        return attest._timestamp('2026-12-31T08:30:30Z')

    def row(self, actor='JC-Agents', before=OLD, after=HEAD, **kw):
        kind = 'branch_creation' if before == attest.ZERO_SHA else 'push'
        return dict(ref=self.REF, before=before, after=after, actor={'login':actor, 'id':attest.PR_ACCOUNTS[actor]},
                    activity_type=kind, timestamp=self.EVENT, **kw)

    def test_metadata_context_requires_author_exact_repo_source_head_and_base(self):
        for actor in attest.PR_ACCOUNTS:
            auth = {'login':actor,'id':attest.PR_ACCOUNTS[actor]}
            repo = {'id':attest.REPOSITORY_ID,'full_name':attest.REPOSITORY,'default_branch':'main'}
            pr = {'number':550,'state':'open','user':auth,
                  'head':{'repo':{'id':attest.REPOSITORY_ID},'ref':'well/source','sha':self.OLD},
                  'base':{'repo':{'id':attest.REPOSITORY_ID},'ref':'main'}}
            with self.patch.object(attest, '_metadata', side_effect=[auth,repo,pr]):
                self.assertEqual(attest._routine_context(550,self.REF,self.OLD),actor)
            invalid = [dict(pr, user={'login':attest.counterpart(auth),'id':attest.PR_ACCOUNTS[attest.counterpart(auth)]}),
                       dict(pr, head=dict(pr['head'], sha=self.HEAD)),dict(pr,head=dict(pr['head'],repo={'id':3})),
                       dict(pr,base=dict(pr['base'],ref='other')),dict(pr,number=551),dict(pr,head='malformed')]
            for wrong in invalid:
                with self.patch.object(attest,'_metadata',side_effect=[auth,repo,wrong]):
                    with self.assertRaises(attest.AttestationError):
                        attest._routine_context(550,self.REF,self.OLD)
            with self.patch.object(attest,'_metadata',side_effect=[auth,dict(repo,id=3)]):
                with self.assertRaises(attest.AttestationError):attest._routine_context(None,self.REF,self.OLD)
        auth={'login':attest.AGENT_LOGIN,'id':attest.AGENT_ID}
        repo={'id':attest.REPOSITORY_ID,'full_name':attest.REPOSITORY,'default_branch':'main'}
        for open_prs in ([], [{'number':550}]):
            with self.patch.object(attest,'_metadata',side_effect=[auth,repo]), \
                 self.patch.object(attest,'_metadata_list',return_value=open_prs) as list_prs:
                if open_prs:
                    with self.assertRaisesRegex(attest.AttestationError,'requires explicit --pr'):
                        attest._routine_context(None,self.REF,self.OLD)
                else:
                    self.assertEqual(attest._routine_context(None,self.REF,self.OLD),attest.AGENT_LOGIN)
                self.assertIn('head=Carpe-Diem-Media%3Awell%2Fsource',list_prs.call_args.args[0])
        with self.patch.dict('os.environ', {'GH_TOKEN':'synthetic-canary'}):
            with self.assertRaises(attest.AttestationError) as failure:
                attest._routine_context(None,self.REF,self.OLD)
            self.assertNotIn('synthetic-canary',str(failure.exception))

    def test_named_ref_creation_absence_exact_commit_and_ambiguous_prefix(self):
        row = {'ref':self.REF,'object':{'type':'commit','sha':self.OLD}}
        for rows, expected in (([],attest.ZERO_SHA),([row],self.OLD),
                               ([dict(row,ref=self.REF+'-sibling')],attest.ZERO_SHA)):
            with self.patch.object(attest,'_metadata_list',return_value=rows):
                self.assertEqual(attest._named_ref(self.REF),expected)
        for invalid in ([row,row],[dict(row,ref='refs/heads/other')],[dict(row,ref=self.REF+'/child')],
                        [dict(row,object={'type':'tag','sha':self.OLD})],[dict(row,object='malformed')]):
            with self.patch.object(attest,'_metadata_list',return_value=invalid):
                with self.assertRaises(attest.AttestationError):attest._named_ref(self.REF)

    def test_preflight_binds_exact_local_head_and_remote_before_with_same_actor_after_transport(self):
        for before, pr in ((attest.ZERO_SHA,None),(self.OLD,550)):
            for transport in ('https','ssh'):
                for actor in attest.PR_ACCOUNTS:
                    responses = [self.result(),self.result(),self.result(self.HEAD),self.result()]
                    if before != attest.ZERO_SHA: responses.append(self.result())
                    responses.extend([self.result(self.HEAD),self.result()])
                    with self.subTest(before=before,transport=transport,actor=actor), \
                         self.patch.object(attest,'_git',side_effect=responses) as git, \
                         self.patch.object(attest,'_routine_context',return_value=actor) as context, \
                         self.patch.object(attest,'_named_ref',return_value=before), \
                         self.patch.object(attest,'_https_transport') as https, \
                         self.patch.object(attest,'_ssh_transport') as ssh, \
                         self.patch.object(attest,'_utc_now',return_value=self.now()):
                        report = attest.routine_push_preflight(pr,transport,self.REF,before,self.HEAD,
                                    '/public.pub' if transport=='ssh' else None)
                        self.assertEqual(report['status'],'TRANSPORT_PREFLIGHT')
                        self.assertEqual(report['actor_id'],attest.PR_ACCOUNTS[actor])
                        self.assertEqual(report['checked_at'],'2026-12-31T08:30:30Z')
                        calls=[call.args for call in git.call_args_list]
                        self.assertEqual(calls.count(('rev-parse','HEAD')),2)
                        self.assertEqual(calls.count(('--no-optional-locks','status','--porcelain')),2)
                        self.assertEqual(('--no-replace-objects','merge-base','--is-ancestor',before,self.HEAD) in calls, bool(pr))
                        self.assertEqual(context.call_count,2)
                        (ssh if transport=='ssh' else https).assert_called_once()
                        (https if transport=='ssh' else ssh).assert_not_called()
        with self.patch.object(attest,'_git',side_effect=[self.result(),self.result('refs/replace/x')]):
            with self.assertRaisesRegex(attest.AttestationError,'replacement refs'):
                attest.routine_push_preflight(None,'https',self.REF,attest.ZERO_SHA,self.HEAD)
        for first, last in ((self.HEAD,self.HEAD),(self.OLD,self.HEAD)):
            with self.patch.object(attest,'_git',side_effect=[self.result(),self.result(),self.result(self.HEAD),self.result(),self.result()]), \
                 self.patch.object(attest,'_routine_context',return_value=attest.AGENT_LOGIN), \
                 self.patch.object(attest,'_named_ref',side_effect=[first,last]), \
                 self.patch.object(attest,'_https_transport'):
                with self.assertRaisesRegex(attest.AttestationError,'ref changed|ref, account or local source changed'):
                    attest.routine_push_preflight(550,'https',self.REF,self.OLD,self.HEAD)
        with self.patch.object(attest,'_git',side_effect=[self.result(),self.result(),self.result('c'*40)]):
            with self.assertRaisesRegex(attest.AttestationError,'HEAD differs'):
                attest.routine_push_preflight(None,'https',self.REF,attest.ZERO_SHA,self.HEAD)
        with self.patch.object(attest,'_git',side_effect=[self.result(),self.result(),self.result(self.HEAD),self.result(' M test')]):
            with self.assertRaisesRegex(attest.AttestationError,'not clean'):
                attest.routine_push_preflight(None,'https',self.REF,attest.ZERO_SHA,self.HEAD)
        with self.patch.object(attest,'_git',side_effect=[self.result(),self.result(),self.result(self.HEAD),self.result(),self.result('c'*40)]), \
             self.patch.object(attest,'_routine_context',return_value=attest.AGENT_LOGIN), \
             self.patch.object(attest,'_named_ref',return_value=attest.ZERO_SHA), \
             self.patch.object(attest,'_https_transport'):
            with self.assertRaisesRegex(attest.AttestationError,'local source changed'):
                attest.routine_push_preflight(None,'https',self.REF,attest.ZERO_SHA,self.HEAD)

    def capture(self, actor='JC-Agents', before=OLD, started=START, **changes):
        witness={'schema':attest.TRANSPORT_PREFLIGHT_SCHEMA,'status':'TRANSPORT_PREFLIGHT',
                 'repository_id':attest.REPOSITORY_ID,'pr':None,'actor':actor,
                 'actor_id':attest.PR_ACCOUNTS[actor],'transport':'https','ref':self.REF,
                 'before':before,'after':self.HEAD,'checked_at':started}
        return dict(witness, **changes)

    def proof(self, rows, *, actor='JC-Agents', before=OLD, started=START, refs=None, context=None, capture=None):
        with self.patch.object(attest,'_git',return_value=self.result()), \
             self.patch.object(attest,'_utc_now',return_value=self.now()), \
             self.patch.object(attest,'_routine_context',side_effect=context or [actor,actor]), \
             self.patch.object(attest,'_named_ref',side_effect=refs or [self.HEAD,self.HEAD]), \
             self.patch.object(attest,'_metadata_list',return_value=rows) as activity:
            result=attest.routine_push_proof(self.capture(actor,before,started) if capture is None else capture)
            self.assertIn('activity?ref=refs%2Fheads%2Fwell%2Fsource',activity.call_args.args[0])
            return result

    def test_actual_post_push_actor_both_identities_and_creation(self):
        for actor in attest.PR_ACCOUNTS:
            for before in (attest.ZERO_SHA,self.OLD):
                report = self.proof([self.row(actor,before=before)],actor=actor,before=before)
                self.assertEqual(report['status'],'PUSH_ACTOR_VERIFIED')
                self.assertEqual(report['actor_id'],attest.PR_ACCOUNTS[actor])
                self.assertEqual(report['activity_type'],'branch_creation' if before==attest.ZERO_SHA else 'push')

    def test_post_push_requires_captured_expected_actor_and_intent_not_current_actor_inference(self):
        # A valid current account and matching actual Activity cannot rescue
        # a transport preflight captured under the other authorized account.
        with self.assertRaisesRegex(attest.AttestationError,'captured transport preflight actor'):
            self.proof([self.row('JCSchoeman96')],actor='JCSchoeman96',capture=self.capture('JC-Agents'))
        for change in ({'actor_id':1},{'actor_id':float(attest.AGENT_ID)}, {'transport':'unknown'},
                       {'schema':'old'}, {'status':'unverified'}, {'pr':True},
                       {'repository_id':0}, {'ref':'refs/heads/main'}, {'after':'invalid'},
                       {'unknown':'synthetic-canary'}):
            with self.assertRaises(attest.AttestationError) as failure:
                self.proof([self.row()],capture=self.capture(**change))
            self.assertNotIn('synthetic-canary',str(failure.exception))
        with self.assertRaisesRegex(attest.AttestationError,'duplicate fields'):
            attest._decode_preflight_capture('{"actor":"JC-Agents","actor":"JCSchoeman96"}')
        with self.assertRaises(attest.AttestationError):
            attest._decode_preflight_capture('x'*4097)

    def test_post_push_rejects_mismatched_or_ambiguous_provider_activity(self):
        good=self.row()
        cases=[[],[self.row('JCSchoeman96')],[dict(good,actor={'login':'JC-Agents','id':1})],
               [dict(good,ref='refs/heads/other')],[dict(good,before='c'*40)],
               [dict(good,after='c'*40)],[dict(good,activity_type='force_push')],
               [dict(good,timestamp='2026-12-31T08:29:00Z')],
               [dict(good,timestamp='2026-12-31T08:31:00Z')],
               [good,good],[dict(good,after='c'*40,timestamp='2026-12-31T08:30:20Z'),good],
               [self.row(),dict(good,after='c'*40,timestamp=self.EVENT)],
               [dict(good,timestamp='synthetic-canary')],
               [dict(good,actor={'login':'synthetic-canary','id':5})]]
        for rows in cases:
            with self.subTest(rows=len(rows)):
                with self.assertRaises(attest.AttestationError) as failure:self.proof(rows)
                self.assertNotIn('synthetic-canary',str(failure.exception))
        # A full page still within the proof interval cannot establish
        # uniqueness across an unknown next page.
        truncated = [good] + [dict(good, after='c'*40, timestamp='2026-12-31T08:30:09Z')]*99
        with self.assertRaisesRegex(attest.AttestationError,'ambiguous or truncated'):
            self.proof(truncated)
        for started in ('2026-12-31T08:00:00Z','2026-12-31T08:31:00Z'):
            with self.assertRaisesRegex(attest.AttestationError,'stale or future'):
                self.proof([good],started=started)
        for refs in ([self.OLD,self.HEAD],[self.HEAD,self.OLD]):
            with self.assertRaises(attest.AttestationError):self.proof([good],refs=refs)
        with self.assertRaisesRegex(attest.AttestationError,'ref or account changed'):
            self.proof([good],context=['JC-Agents','JCSchoeman96'])
