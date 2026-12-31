import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from tools import knowledge_capture as capture
from tests.synthetic_git_fixture import fixture_git_environment


class SyntheticGitFixtureTests(unittest.TestCase):
    def test_fixture_history_ignores_ambient_signing_hooks_and_repository_overrides(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            home, repo = root / 'home', root / 'fixture'
            home.mkdir()
            repo.mkdir()
            global_config = home / '.gitconfig'
            global_bytes = (b'[commit]\n\tgpgsign = true\n'
                            b'[gpg]\n\tprogram = /nonexistent/synthetic-fixture-signer\n')
            global_config.write_bytes(global_bytes)
            hooks = root / 'hooks'
            hooks.mkdir()
            sentinel = root / 'hook-ran'
            hook = hooks / 'pre-commit'
            # Both path and marker are fixture-owned; no real hook is executed.
            hook.write_text(f'#!/bin/sh\ntouch "{sentinel}"\nexit 1\n')
            hook.chmod(0o700)
            hostile = {
                'HOME': str(home), 'GIT_CONFIG_GLOBAL': str(global_config),
                'GIT_CONFIG_NOSYSTEM': '0', 'GIT_CONFIG_COUNT': '2',
                'GIT_CONFIG_KEY_0': 'commit.gpgsign', 'GIT_CONFIG_VALUE_0': 'true',
                'GIT_CONFIG_KEY_1': 'core.hooksPath', 'GIT_CONFIG_VALUE_1': str(hooks),
                'GIT_DIR': str(root / 'not-the-fixture'),
                'GIT_INDEX_FILE': str(root / 'not-the-index'),
                'GIT_CONFIG_PARAMETERS': 'invalid synthetic override',
                'SSH_AUTH_SOCK': str(root / 'synthetic-missing-agent'),
                'GH_TOKEN': 'synthetic-never-forward',
            }
            with patch.dict(os.environ, hostile):
                env = fixture_git_environment()
                self.assertEqual(env['GIT_CONFIG_GLOBAL'], os.devnull)
                self.assertEqual(env['GIT_CONFIG_NOSYSTEM'], '1')
                for name in ('GIT_DIR', 'GIT_INDEX_FILE', 'GIT_CONFIG_PARAMETERS',
                             'SSH_AUTH_SOCK', 'GH_TOKEN'):
                    self.assertNotIn(name, env)

                def git(*args, input=None):
                    return subprocess.run(['git', *args], cwd=repo, env=env,
                                          input=input, check=True, text=True,
                                          capture_output=True).stdout.strip()

                git('init', '-qb', 'main')
                git('config', 'user.email', 'fixture@example.invalid')
                git('config', 'user.name', 'Synthetic Fixture')
                # Even a fixture's own signing/hook defaults cannot derail it.
                git('config', '--local', 'commit.gpgsign', 'true')
                git('config', '--local', 'core.hooksPath', str(hooks))
                (repo / 'base.txt').write_text('base')
                git('add', '.')
                git('commit', '-qm', 'base')
                base = git('rev-parse', 'HEAD')
                git('switch', '-qc', 'feature')
                (repo / 'feature.txt').write_text('feature')
                git('add', '.')
                git('commit', '-qm', 'feature')
                git('switch', '-q', 'main')
                (repo / 'main.txt').write_text('main')
                git('add', '.')
                git('commit', '-qm', 'main advance')
                main = git('rev-parse', 'HEAD')
                git('switch', '-q', 'feature')
                git('rebase', 'main')
                feature = git('rev-parse', 'HEAD')
                self.assertEqual(git('rev-parse', 'HEAD^'), main)
                git('switch', '-q', 'main')
                git('merge', '--no-ff', '-qm', 'merge fixture', 'feature')
                merged = git('rev-parse', 'HEAD')
                self.assertEqual(git('rev-list', '--parents', '-n1', merged).split(),
                                 [merged, main, feature])
                tree = git('rev-parse', 'HEAD^{tree}')
                synthetic = git('commit-tree', tree, '-p', merged, input='synthetic\n')
                self.assertEqual(git('rev-parse', synthetic + '^'), merged)
                for sha in (base, main, feature, merged, synthetic):
                    self.assertNotIn('\ngpgsig ', git('cat-file', 'commit', sha))
                self.assertFalse(sentinel.exists())
                self.assertEqual(global_config.read_bytes(), global_bytes)
                self.assertEqual(os.environ['GIT_DIR'], hostile['GIT_DIR'])
                self.assertEqual(os.environ['GIT_CONFIG_VALUE_0'], 'true')
            self.assertFalse((root / 'not-the-fixture').exists())
            self.assertFalse((root / 'not-the-index').exists())


class KnowledgeCaptureTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.repo = Path(self.temp.name)
        self.git('init', '-q')
        self.git('config', 'user.email', 'test@example.invalid')
        self.git('config', 'user.name', 'Test')
        (self.repo / 'lib').mkdir()
        (self.repo / 'test').mkdir()

    def tearDown(self):
        self.temp.cleanup()

    def git(self, *args):
        return subprocess.run(['git', *args], cwd=self.repo, check=True, text=True,
                              stdout=subprocess.PIPE, env=fixture_git_environment()).stdout.strip()

    def commit(self, message):
        self.git('add', '-A')
        self.git('commit', '-qm', message)
        return self.git('rev-parse', 'HEAD')

    def event(self, base, head):
        return {'number': 224, 'repository': {'full_name': 'Carpe-Diem-Media/NewYou'},
                'pull_request': {'number': 224, 'base': {'sha': base}, 'head': {'sha': head},
                                 'html_url': 'https://github.com/Carpe-Diem-Media/NewYou/pull/224'}}

    def test_snapshot_tracks_base_head_rebase_and_merge_without_repository_writes(self):
        (self.repo / 'base.txt').write_text('base')
        common = self.commit('base')
        main = self.git('branch', '--show-current')
        self.git('checkout', '-qb', 'feature')
        (self.repo / 'feature.md').write_text('feature')
        head = self.commit('feature')
        with tempfile.TemporaryDirectory() as output:
            out, summary = Path(output) / 'snapshot.json', Path(output) / 'summary.md'
            first = capture.snapshot(self.repo, self.event(common, head), out, summary)
            self.assertEqual(first['head_sha'], head)
            self.assertEqual(first['comparison_source'], 'informational-pr-event-range')
            self.assertEqual(first['range_base_sha'], common)
            self.assertNotIn('tickets', first)
            self.assertEqual(json.loads(out.read_text()), first)
            self.assertIn('event-reported base', summary.read_text())
            self.assertIn('not the tested integration', summary.read_text())
            self.git('checkout', '-q', main)
            (self.repo / 'main.txt').write_text('main')
            base = self.commit('advance main')
            advanced = capture.snapshot(self.repo, self.event(base, head), out, summary)
            self.assertEqual([f['path'] for f in advanced['files']], ['feature.md'])
            self.assertEqual(advanced['range_base_sha'], common)
            self.git('checkout', '-q', 'feature')
            (self.repo / 'another.txt').write_text('new')
            head = self.commit('feature changes')
            changed = capture.snapshot(self.repo, self.event(base, head), out, summary)
            self.assertEqual({f['path'] for f in changed['files']}, {'feature.md', 'another.txt'})
            self.git('rebase', base)
            rebased = self.git('rev-parse', 'HEAD')
            result = capture.snapshot(self.repo, self.event(base, rebased), out, summary)
            self.assertEqual((result['head_sha'], result['range_base_sha']), (rebased, base))
            self.git('checkout', '-q', main)
            (self.repo / 'main2.txt').write_text('next')
            next_base = self.commit('advance again')
            self.git('checkout', '-q', 'feature')
            self.git('merge', '--no-ff', '-qm', 'merge main', next_base)
            merged = self.git('rev-parse', 'HEAD')
            result = capture.snapshot(self.repo, self.event(next_base, merged), out, summary)
            self.assertEqual((result['head_sha'], result['range_base_sha']), (merged, next_base))
            self.assertEqual({f['path'] for f in result['files']}, {'feature.md', 'another.txt'})
            self.assertEqual(self.git('status', '--porcelain'), '')
            self.assertEqual(self.git('rev-parse', 'HEAD'), merged)
            with self.assertRaises(ValueError):
                capture.snapshot(self.repo, self.event(next_base, merged), self.repo / 'bad.json', summary)

    def test_mandatory_parser_uses_the_immutable_merge_checkout_not_stale_event_range(self):
        (self.repo / 'base.md').write_text('base')
        common = self.commit('base')
        original = self.git('branch', '--show-current')
        self.git('checkout', '-qb', 'feature')
        (self.repo / 'lib' / 'change.ex').write_text('defmodule Change do\nend\n')
        advertised = self.commit('source already present at advertised tip')
        (self.repo / 'readme.md').write_text('doc')
        head = self.commit('feature docs')
        self.git('checkout', '-q', original)
        (self.repo / 'other.md').write_text('target')
        target = self.commit('actual target')
        self.git('merge', '--no-ff', '-qm', 'integration', 'feature')
        merge = self.git('rev-parse', 'HEAD')

        def mandatory(event_base, event_head, action_sha, **metadata):
            msg = self.event(event_base, event_head)
            name = msg['repository']['full_name']
            for side, ref in [('base', original), ('head', 'feature')]:
                msg['pull_request'][side].update(ref=ref, repo={'id': 2, 'full_name': name})
            env = dict(GITHUB_REPOSITORY=name, GITHUB_REPOSITORY_ID='2', GITHUB_EVENT_NAME='pull_request',
                       GITHUB_REF='refs/pull/224/merge', GITHUB_SHA=action_sha, GITHUB_RUN_ID='3',
                       GITHUB_RUN_ATTEMPT='1')
            with patch.dict(os.environ, env):
                return capture.parser_needed(self.repo, {**msg, **metadata}, integration=True)

        self.assertFalse(capture.parser_needed(self.repo, self.event(advertised, head)))
        self.assertTrue(mandatory(advertised, head, merge))
        self.assertTrue(mandatory(target, head, merge, files=['readme.md']))
        self.assertTrue(mandatory(target, head, common))  # unverifiable checkout: never skip
        self.assertTrue(capture.parser_needed(self.repo, {}, integration=True))

        self.git('checkout', '-qb', 'docs', head)
        (self.repo / 'guide.md').write_text('more')
        docs = self.commit('docs')
        self.git('checkout', '-q', 'feature')
        self.git('merge', '--no-ff', '-qm', 'docs integration', 'docs')
        self.assertTrue(capture.parser_needed(self.repo, self.event(common, docs)))
        self.assertFalse(mandatory(common, docs, self.git('rev-parse', 'HEAD'), files=['lib/change.ex']))

    def test_snapshot_rejects_invalid_event_identity(self):
        (self.repo / 'base.txt').write_text('base')
        base = self.commit('base')
        (self.repo / 'feature.txt').write_text('feature')
        head = self.commit('feature')
        event = self.event(base, head)
        with tempfile.TemporaryDirectory() as output:
            out, summary = Path(output) / 'snapshot.json', Path(output) / 'summary.md'
            variants = [dict(event, repository={'full_name': 'other/repo'}),
                        dict(event, number=225),
                        dict(event, pull_request=dict(event['pull_request'], html_url='https://example.invalid')),
                        dict(event, pull_request=dict(event['pull_request'], head={'sha': '0' * 40})),
                        dict(event, pull_request=dict(event['pull_request'], base={'sha': 'HEAD'}))]
            for invalid in variants:
                with self.subTest(event=invalid), self.assertRaises(ValueError):
                    capture.snapshot(self.repo, invalid, out, summary)

    def test_snapshot_records_renames_removals_tests_and_migrations(self):
        (self.repo / 'old.txt').write_text('rename me')
        (self.repo / 'removed.txt').write_text('remove me')
        base = self.commit('base')
        self.git('mv', 'old.txt', 'new.txt')
        (self.repo / 'removed.txt').unlink()
        (self.repo / 'tests').mkdir()
        (self.repo / 'tests/check.py').write_text('assert True\n')
        migrations = self.repo / 'priv/repo/migrations'
        migrations.mkdir(parents=True)
        (migrations / 'migration.sql').write_text('select 1;\n')
        head = self.commit('changes')
        with tempfile.TemporaryDirectory() as output:
            with patch.object(capture, '_elixir_result', side_effect=AssertionError('unexpected parser')):
                result = capture.snapshot(self.repo, self.event(base, head), Path(output) / 's.json', Path(output) / 's.md')
        files = {item['path']: item for item in result['files']}
        self.assertEqual(files['new.txt']['status'], 'renamed')
        self.assertEqual(files['new.txt']['old_path'], 'old.txt')
        self.assertEqual(files['removed.txt']['status'], 'deleted')
        self.assertTrue(files['removed.txt']['old_sha256'])
        self.assertEqual(result['tests'], ['tests/check.py'])
        self.assertEqual(result['migrations'], ['priv/repo/migrations/migration.sql'])
        self.assertEqual(result['symbols'], [])

    def test_snapshot_cli_uses_event_metadata_without_history(self):
        (self.repo / 'base.txt').write_text('base')
        base = self.commit('base')
        (self.repo / 'change.txt').write_text('changed')
        head = self.commit('change')
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            event = root / 'event.json'
            event.write_text(json.dumps(self.event(base, head)))
            out, summary = root / 'out.json', root / 'summary.md'
            subprocess.run(['python3', '-m', 'tools.knowledge_capture', '--repo', str(self.repo),
                            'snapshot', '--metadata-json', str(event), '--output', str(out),
                            '--summary', str(summary)], check=True, capture_output=True)
            self.assertEqual(json.loads(out.read_text())['head_sha'], head)
            self.assertEqual(self.git('status', '--porcelain'), '')
            self.assertEqual(self.git('rev-parse', 'HEAD'), head)

    def test_changed_functions_only_with_clauses_default_arity_and_nested_module(self):
        source = '''defmodule Demo do
  def keep(x), do: x
  def change(x \\\\ 1), do: x
  def change(x) when is_integer(x), do: x + 1
  def change(_), do: :other
  defmodule Inner do
    def nested(x), do: x
  end
end
'''
        (self.repo / 'lib/demo.ex').write_text(source)
        base = self.commit('base')
        (self.repo / 'lib/demo.ex').write_text(source.replace('x + 1', 'x + 2'))
        (self.repo / 'test/demo_test.exs').write_text('assert true\n')
        head = self.commit('change')

        result = capture.extract(self.repo, base, head, 224, ['WELL-121'])
        self.assertEqual(result['files'][0]['path'], 'lib/demo.ex')
        symbols = result['symbols']
        self.assertEqual([(s['module'], s['name'], s['arity'], s['change']) for s in symbols
                          if s.get('kind') == 'function'], [('Demo', 'change', 1, 'changed')])
        self.assertEqual(result['tests'], ['test/demo_test.exs'])

    def test_renamed_and_deleted_files_record_modes_blobs_and_removed_symbols(self):
        (self.repo / 'lib/old.ex').write_text('defmodule Old do\n def gone, do: :ok\nend\n')
        base = self.commit('base')
        self.git('mv', 'lib/old.ex', 'lib/new.ex')
        head = self.commit('rename')
        record = capture.extract(self.repo, base, head, 224, [])
        self.assertEqual(record['files'][0]['status'], 'renamed')
        self.assertEqual(record['files'][0]['old_path'], 'lib/old.ex')
        self.assertEqual(record['files'][0]['path'], 'lib/new.ex')
        self.assertEqual(record['files'][0]['old_mode'], '100644')
        self.assertTrue(record['files'][0]['old_blob'])
        self.assertTrue(record['files'][0]['sha256'])
        self.assertFalse(record['symbols'])

        (self.repo / 'lib/new.ex').unlink()
        deleted = self.commit('delete')
        deleted_record = capture.extract(self.repo, head, deleted, 224, [])
        self.assertEqual(deleted_record['files'][0]['status'], 'deleted')
        self.assertTrue(any(s['change'] == 'removed' and s['name'] == 'gone'
                            for s in deleted_record['symbols']))

    def test_capture_uses_merge_base_range_when_base_advances(self):
        (self.repo / 'lib/a.ex').write_text('defmodule A do\n def value, do: :base\nend\n')
        common = self.commit('common')
        base_branch = self.git('branch', '--show-current')
        self.git('checkout', '-qb', 'feature')
        (self.repo / 'lib/a.ex').write_text('defmodule A do\n def value, do: :feature\nend\n')
        feature = self.commit('feature change')
        self.git('checkout', '-q', base_branch)
        (self.repo / 'docs.md').write_text('main-only update\n')
        base = self.commit('base advances')
        record = capture.extract(self.repo, base, feature, 224, [])
        self.assertEqual(base, record['base_sha'])
        self.assertEqual(common, record['range_base_sha'])
        self.assertEqual(['lib/a.ex'], [entry['path'] for entry in record['files']])

    def test_unparseable_source_is_unknown_with_reason(self):
        (self.repo / 'lib/bad.ex').write_text('defmodule Bad do\n def x( do: 1\n')
        base = self.commit('base')
        (self.repo / 'lib/bad.ex').write_text('defmodule Bad do\n def x( do: 2\n')
        head = self.commit('broken')
        record = capture.extract(self.repo, base, head, 224, [])
        self.assertTrue(any(symbol['status'] == 'unknown' and symbol['reason'] for symbol in record['symbols']))

    def test_alias_affected_namespace_is_unknown_and_atom_modules_are_absolute(self):
        parsed = capture._elixir_result(b'', b'alias Example, as: X\ndefmodule X.Inner do\n def f, do: :ok\nend\n')['new']
        self.assertEqual('unknown', parsed['status'])
        self.assertTrue(parsed['unknown'])
        atoms = capture._elixir_result(b'', b'defmodule Parent do\n defmodule :child do\n def f, do: :ok\nend\nend\n')['new']
        self.assertEqual('child', atoms['functions'][0]['module'])

    def test_metadata_and_record_tampering_are_rejected(self):
        (self.repo / 'lib/a.ex').write_text('defmodule A do\n def x, do: 1\nend\n')
        base = self.commit('base')
        (self.repo / 'lib/a.ex').write_text('defmodule A do\n def x, do: 2\nend\n')
        head = self.commit('head')
        with self.assertRaises(ValueError):
            capture.extract(self.repo, base, head, 225, ['WELL-999'], metadata={'number': 224})
        with self.assertRaises(ValueError):
            capture.extract(self.repo, base, head, 224, ['WELL-999'], metadata={
                'number': 224, 'base': {'sha': base}, 'head': {'sha': '0' * 40},
                'html_url': 'https://github.com/Carpe-Diem-Media/NewYou/pull/224',
                'title': 'WELL-121 test', 'body': ''})
        record = capture.extract(self.repo, base, head, 224, ['WELL-121'])
        record['files'][0]['sha256'] = '0' * 64
        with self.assertRaises(ValueError):
            capture.check_record(self.repo, record, capture.extract(self.repo, base, head, 224, ['WELL-121']))

    def test_raw_github_metadata_and_event_regenerate_identically_and_refuse_false_evidence(self):
        (self.repo / 'lib/a.py').write_text('value = 1\n')
        base = self.commit('base')
        (self.repo / 'lib/a.py').write_text('value = 2\n')
        head = self.commit('head')
        pr = dict(number=224, base={'sha': base}, head={'sha': head}, title='WELL-121 capture', body=None,
                  html_url='https://github.com/Carpe-Diem-Media/NewYou/pull/224',
                  url='https://api.github.com/repos/Carpe-Diem-Media/NewYou/pulls/224')
        expected = capture.extract(self.repo, base, head, 224, ['WELL-121'], metadata=pr)
        event = dict(number=224, pull_request=pr, repository={'full_name': 'Carpe-Diem-Media/NewYou'})
        self.assertEqual(expected, capture.extract(self.repo, base, head, 224, ['WELL-121'], metadata=event))
        for change in (dict(number=225), dict(base={'sha': '0' * 40}),
                       dict(head={'sha': '0' * 40}), dict(html_url='https://github.com/other/repo/pull/224')):
            with self.subTest(change=change), self.assertRaises(ValueError):
                capture.extract(self.repo, base, head, 224, ['WELL-121'], metadata=dict(pr, **change))
        for change in (dict(ci={'status': 'PASS'}), dict(pr_url='https://example.invalid'),
                       dict(schema_version=True), dict(unknown='false evidence')):
            with self.subTest(change=change), self.assertRaises(ValueError):
                capture.check_record(self.repo, dict(expected, **change), expected)
        with self.assertRaisesRegex(ValueError, 'duplicate JSON key'):
            capture._loads('{"schema_version":1,"schema_version":true}')

        pristine = capture.extract(self.repo, base, head, 224, ['WELL-121'])
        pristine['ci'] = {'source': 'external GitHub checks', 'status': 'PASS'}
        with self.assertRaises(ValueError):
            capture.check_record(self.repo, pristine, capture.extract(self.repo, base, head, 224, ['WELL-121']))

        metadata = {'number': 224, 'base': {'sha': base, 'repo': {'full_name': 'Carpe-Diem-Media/NewYou'}},
                    'head': {'sha': head}, 'html_url': 'https://github.com/Carpe-Diem-Media/NewYou/pull/224',
                    'title': 'WELL-121 capture', 'body': None}
        linked = capture.extract(self.repo, base, head, 224, ['WELL-123'], metadata=metadata)
        self.assertEqual(linked['tickets'], ['WELL-123'])
        event = {'number': 224, 'repository': {'full_name': 'Carpe-Diem-Media/NewYou'},
                 'pull_request': {'number': 224, 'base': {'sha': base}, 'head': {'sha': head},
                                  'html_url': metadata['html_url'], 'title': 'WELL-121 capture', 'body': ''}}
        self.assertEqual(capture.extract(self.repo, base, head, 224, ['WELL-123'], metadata=event)['tickets'], ['WELL-123'])
        for changed in (dict(event, number=225), dict(event, repository={'full_name': 'other/repo'}),
                        dict(event, pull_request=dict(event['pull_request'], number=225)),
                        dict(event, pull_request=dict(event['pull_request'],
                             base={'sha': base, 'repo': {'full_name': 'other/repo'}}))):
            with self.subTest(event=changed), self.assertRaises(ValueError):
                capture.extract(self.repo, base, head, 224, ['WELL-123'], metadata=changed)

    def test_clause_order_default_arity_empty_module_and_dynamic_declaration(self):
        original = '''defmodule Demo do
  def pick(x) when is_integer(x), do: :integer
  def pick(_), do: :other
end
'''
        (self.repo / 'lib/demo.ex').write_text(original)
        base = self.commit('base')
        reordered = original.replace('  def pick(x) when is_integer(x), do: :integer\n  def pick(_), do: :other',
                                     '  def pick(_), do: :other\n  def pick(x) when is_integer(x), do: :integer')
        (self.repo / 'lib/demo.ex').write_text(reordered)
        head = self.commit('reorder')
        reordered_record = capture.extract(self.repo, base, head, 224, [])
        self.assertTrue(any(s.get('name') == 'pick' and s['change'] == 'changed'
                            for s in reordered_record['symbols']))

        (self.repo / 'lib/demo.ex').write_text('defmodule Empty do\nend\n')
        base = self.commit('empty base')
        (self.repo / 'lib/demo.ex').write_text('defmodule Empty do\n def run(a, b \\\\ 1), do: a + b\nend\n')
        head = self.commit('default arity')
        record = capture.extract(self.repo, base, head, 224, [])
        self.assertEqual({1, 2}, {s['arity'] for s in record['symbols'] if s.get('name') == 'run'})

        (self.repo / 'lib/demo.ex').write_text('defmodule unquote(name) do\nend\n')
        base = self.commit('dynamic base')
        (self.repo / 'lib/demo.ex').write_text('defmodule unquote(other) do\nend\n')
        head = self.commit('dynamic change')
        record = capture.extract(self.repo, base, head, 224, [])
        self.assertTrue(any(s['status'] == 'unknown' and s['reason'] for s in record['symbols']))

    def test_history_change_is_captured_except_exact_record(self):
        path = self.repo / 'docs/development/knowledge/history/pr-224.json'
        path.parent.mkdir(parents=True)
        path.write_text('{}\n')
        base = self.commit('base')
        path.write_text('{"old":true}\n')
        other = path.parent / 'pr-225.json'
        other.write_text('{}\n')
        head = self.commit('records')
        record = capture.extract(self.repo, base, head, 224, [])
        paths = [file['path'] for file in record['files']]
        self.assertNotIn('docs/development/knowledge/history/pr-224.json', paths)
        self.assertIn('docs/development/knowledge/history/pr-225.json', paths)

    def test_index_query_shows_only_current_tracked_sources_and_map_drift(self):
        (self.repo / 'lib/a.ex').write_text('defmodule A do\n def x, do: 1\nend\n')
        (self.repo / 'docs/development/knowledge').mkdir(parents=True)
        base = self.commit('base')
        import hashlib
        data = {'implementing_tickets': ['WELL-6'], 'sources': [{'path': 'lib/a.ex', 'symbol': 'def x',
                             'sha256': hashlib.sha256((self.repo / 'lib/a.ex').read_bytes()).hexdigest()}]}
        (self.repo / 'docs/development/knowledge/sample.json').write_text(json.dumps(data))
        head = self.commit('map')
        results = capture.query_index(self.repo, 'A')['results']
        self.assertTrue(any(row['path'] == 'lib/a.ex' for row in results))
        self.assertTrue(capture.query_index(self.repo, 'WELL-6')['results'])
        (self.repo / 'lib/a.ex').write_text('defmodule A do\n def y, do: 2\nend\n')
        rows = capture.query_index(self.repo, 'A', revision=head)
        self.assertTrue(any(row['path'] == 'lib/a.ex' for row in rows['results']))
        self.commit('source changed without map update')
        with self.assertRaisesRegex(ValueError, 'source drift'):
            capture.query_index(self.repo, 'A')

    def test_rename_out_of_test_or_migration_keeps_old_classification_and_lookup(self):
        old_test = self.repo / 'test/old_test.exs'
        old_test.write_text('defmodule ExampleTest do\nend\n')
        old_migration = self.repo / 'priv/repo/migrations/001_old.exs'
        old_migration.parent.mkdir(parents=True)
        old_migration.write_text('defmodule ExampleMigration do\nend\n')
        base = self.commit('base')
        self.git('mv', 'test/old_test.exs', 'lib/moved.exs')
        self.git('mv', 'priv/repo/migrations/001_old.exs', 'lib/migration.exs')
        head = self.commit('move')
        record = capture.extract(self.repo, base, head, 224, ['WELL-121'])
        self.assertIn('test/old_test.exs', record['tests'])
        self.assertIn('priv/repo/migrations/001_old.exs', record['migrations'])
        path = capture.record_path(self.repo, 224)
        path.parent.mkdir(parents=True)
        path.write_text(json.dumps(record))
        self.commit('history')
        self.assertTrue(capture.query_index(self.repo, 'test/old_test.exs')['results'])

    def test_elixir_extension_renames_parse_only_elixir_side_and_symlinks_are_unknown(self):
        (self.repo / 'lib/source.ex').write_text('defmodule Source do\n def removed, do: :ok\nend\n')
        base = self.commit('Elixir source')
        self.git('mv', 'lib/source.ex', 'lib/source.txt')
        renamed = self.commit('rename out of Elixir')
        record = capture.extract(self.repo, base, renamed, 224, [])
        removed = [symbol for symbol in record['symbols'] if symbol.get('name') == 'removed']
        self.assertEqual([('removed', 'lib/source.ex')], [(symbol['change'], symbol['path']) for symbol in removed])
        self.assertEqual('public', removed[0]['visibility'])

        (self.repo / 'lib/link.ex').symlink_to('source.txt')
        symlink_head = self.commit('Elixir symlink')
        symlink_record = capture.extract(self.repo, renamed, symlink_head, 224, [])
        self.assertTrue(any(symbol.get('status') == 'unknown' and 'symlink' in symbol.get('reason', '')
                            for symbol in symlink_record['symbols']))

    def test_history_query_finds_python_file_by_ticket(self):
        (self.repo / 'lib/a.py').write_text('value = 1\n')
        base = self.commit('base')
        (self.repo / 'lib/a.py').write_text('value = 2\n')
        head = self.commit('head')
        record = capture.extract(self.repo, base, head, 224, ['WELL-121'])
        history = capture.record_path(self.repo, 224)
        history.parent.mkdir(parents=True)
        history.write_text(json.dumps(record))
        self.commit('history')
        result = capture.query_index(self.repo, 'WELL-121')
        self.assertTrue(any(row['path'] == 'lib/a.py' and row['historical'] for row in result['results']))

    def test_current_index_reconciles_historical_symbols_and_reports_visibility(self):
        source = '''defmodule Demo do
  def visible, do: :ok
  defp hidden, do: :private
end
'''
        (self.repo / 'lib/demo.ex').write_text(source)
        base = self.commit('base')
        (self.repo / 'lib/demo.ex').write_text(source.replace('  defp hidden, do: :private\n', ''))
        head = self.commit('remove private function')
        record = capture.extract(self.repo, base, head, 224, ['WELL-121'])
        self.assertTrue(any(symbol.get('name') == 'hidden' and symbol.get('visibility') == 'private'
                            and symbol.get('change') == 'removed' for symbol in record['symbols']))
        history = capture.record_path(self.repo, 224)
        history.parent.mkdir(parents=True)
        history.write_text(json.dumps(record))
        self.commit('capture')
        results = capture.query_index(self.repo, 'hidden')['results']
        current = [row for row in results if not row['historical']]
        historical = [row for row in results if row['historical']]
        self.assertFalse(current)
        self.assertTrue(historical)
        qualified = capture.query_index(self.repo, 'Demo.visible/0')['results']
        self.assertTrue(any(row.get('symbol') == 'visible' and not row['historical'] for row in qualified))
        parsed = capture._elixir_result(b'', source.encode())['new']
        visibility = {(row['name'], row.get('visibility')) for row in parsed['functions']}
        self.assertEqual({('visible', 'public'), ('hidden', 'private')}, visibility)

    def test_check_ignores_legacy_plane_administration_but_preserves_source_checks(self):
        (self.repo / 'lib/a.py').write_text('value = 1\n')
        base = self.commit('base')
        (self.repo / 'lib/a.py').write_text('value = 2\n')
        head = self.commit('head')
        metadata = dict(number=224, base={'sha': base}, head={'sha': head}, title='WELL-121 capture', body='',
                        html_url='https://github.com/Carpe-Diem-Media/NewYou/pull/224')
        capture.generate(self.repo, base, head, 224, ['WELL-121'], metadata=metadata)
        history = capture.record_path(self.repo, 224)
        legacy = json.loads(history.read_text())
        legacy.update(intent={'title': 'Old PR explanation'},
                      plane={'status': 'agent_verified', 'items': [{'state': 'In Review'}]},
                      ci={'source': 'external GitHub checks', 'status': 'unknown'})
        for state in ('In Review', 'Changes Requested', 'Done'):
            legacy['plane']['items'][0]['state'] = state
            history.write_text(json.dumps(legacy))
            metadata['head']['sha'] = self.commit('historical administration')
            self.assertEqual('PASS', capture.generate(self.repo, base, metadata['head']['sha'], 224, [],
                                                      metadata=metadata, check=True)['status'])
        (self.repo / 'lib/a.py').write_text('value = 3\n')
        metadata['head']['sha'] = self.commit('uncaptured source')
        with self.assertRaisesRegex(ValueError, 'differs.*files'):
            capture.generate(self.repo, base, metadata['head']['sha'], 224, [], metadata=metadata, check=True)

    def test_parser_gate_uses_changed_paths(self):
        (self.repo / 'lib/a.py').write_text('value = 1\n')
        base = self.commit('base')
        (self.repo / 'lib/a.py').write_text('value = 2\n')
        head = self.commit('head')
        event = {'pull_request': {'base': {'sha': base}, 'head': {'sha': head}}}
        (self.repo / 'lib/a.ex').write_text('defmodule A do\nend\n')
        source_head = self.commit('elixir file')
        event['pull_request']['head']['sha'] = source_head
        self.assertTrue(capture.parser_needed(self.repo, event))
        docs_event = {'pull_request': {'base': {'sha': source_head}, 'head': {'sha': source_head}},
                      'changed_files': ['docs/readme.md']}
        self.assertFalse(capture.parser_needed(self.repo, docs_event))

    def test_pr_prose_and_authorship_do_not_identify_tickets_or_change_capture(self):
        (self.repo / 'lib/a.py').write_text('value = 1\n')
        base = self.commit('base')
        (self.repo / 'lib/a.py').write_text('value = 2\n')
        head = self.commit('source')
        metadata = dict(number=224, base={'sha': base}, head={'sha': head},
                        html_url='https://github.com/Carpe-Diem-Media/NewYou/pull/224',
                        title='WELL-121 original', body='## Summary\nOriginal explanation.',
                        user={'login': 'original', 'id': 1})
        expected = capture.extract(self.repo, base, head, 224, ['WELL-123'], metadata=metadata)
        metadata.update(title='A corrected title', body='## Summary\nWELL-999 unrelated context.',
                        user={'login': 'another', 'id': 2})
        actual = capture.extract(self.repo, base, head, 224, ['WELL-123'], metadata=metadata)
        self.assertEqual(expected, actual)
        self.assertEqual(['WELL-123'], actual['tickets'])
        self.assertTrue({'intent', 'plane', 'ci'}.isdisjoint(actual))

    def test_generation_and_event_check_need_no_plane_receipt_or_ticket_in_pr_text(self):
        (self.repo / 'lib/a.py').write_text('value = 1\n')
        base = self.commit('base')
        (self.repo / 'lib/a.py').write_text('value = 2\n')
        head = self.commit('source')
        metadata = dict(number=224, base={'sha': base}, head={'sha': head},
                        html_url='https://github.com/Carpe-Diem-Media/NewYou/pull/224',
                        title='No ticket in prose', body='An explanation.')
        capture.generate(self.repo, base, head, 224, ['WELL-123'], metadata=metadata)
        record = capture.record_path(self.repo, 224)
        committed_head = self.commit('capture')
        metadata.update(head={'sha': committed_head}, body='Corrected explanation.')
        event = {'number': 224, 'repository': {'full_name': 'Carpe-Diem-Media/NewYou'},
                 'pull_request': metadata}
        event_path = self.repo / '.git/event.json'
        event_path.write_text(json.dumps(event))
        result = subprocess.run(['python3', str(Path(capture.__file__)), '--repo', str(self.repo),
                                 'check', '--metadata-json', str(event_path)],
                                capture_output=True, text=True)
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertEqual(['WELL-123'], json.loads(record.read_text())['tickets'])

    def test_current_and_actual_historical_records_remain_queryable_together(self):
        (self.repo / 'lib/a.py').write_text('value = 1\n')
        base = self.commit('base')
        (self.repo / 'lib/a.py').write_text('value = 2\n')
        head = self.commit('source')
        path = capture.record_path(self.repo, 9999)
        path.parent.mkdir(parents=True)
        current = capture.extract(self.repo, base, head, 9999, ['WELL-123'])
        for field in ('intent', 'plane', 'ci'):
            current.pop(field, None)
        path.write_text(json.dumps(current))
        root = Path(__file__).resolve().parents[1]
        historical = {}
        for number in (224, 228):
            name = f'pr-{number}.json'
            historical[name] = (root / capture.HISTORY / name).read_bytes()
            (path.parent / name).write_bytes(historical[name])
        self.commit('mixed records')
        for ticket, number in [('WELL-121', 224), ('WELL-16', 228), ('WELL-123', 9999)]:
            rows = capture.query_index(self.repo, ticket)['results']
            self.assertTrue(any(row.get('pr') == number and row['historical'] for row in rows), ticket)
        for name, data in historical.items():
            self.assertEqual(data, (path.parent / name).read_bytes())

    def test_explicit_ref_generation_matches_event_check_without_metadata(self):
        (self.repo / 'lib/a.py').write_text('value = 1\n')
        base = self.commit('base')
        (self.repo / 'lib/a.py').write_text('value = 2\n')
        head = self.commit('source')
        capture.generate(self.repo, base, head, 224, ['WELL-123'])
        recorded_head = self.commit('record')
        metadata = dict(number=224, base={'sha': base}, head={'sha': recorded_head},
                        html_url='https://github.com/Carpe-Diem-Media/NewYou/pull/224')
        self.assertEqual('PASS', capture.generate(self.repo, base, recorded_head, 224, [],
                                                  metadata=metadata, check=True)['status'])

    def test_generate_requires_explicit_ticket_and_rejects_invalid_references(self):
        (self.repo / 'lib/a.py').write_text('value = 1\n')
        base = self.commit('base')
        (self.repo / 'lib/a.py').write_text('value = 2\n')
        head = self.commit('source')
        for tickets in ([], ['WELL-0'], ['OTHER-123'], ['WELL-123 extra'], [123]):
            with self.subTest(tickets=tickets), self.assertRaises(ValueError):
                capture.generate(self.repo, base, head, 224, tickets)

    def test_event_check_rejects_missing_or_tampered_source_history(self):
        (self.repo / 'lib/old.py').write_text('value = 1\n')
        (self.repo / 'lib/deleted.py').write_text('deleted = True\n')
        base = self.commit('base')
        self.git('mv', 'lib/old.py', 'lib/new.py')
        (self.repo / 'lib/deleted.py').unlink()
        head = self.commit('rename and delete')
        with self.assertRaisesRegex(ValueError, 'missing PR history'):
            capture.generate(self.repo, base, head, 224, ['WELL-123'], check=True)
        capture.generate(self.repo, base, head, 224, ['WELL-123'])
        path = capture.record_path(self.repo, 224)
        record = json.loads(path.read_text())
        self.assertEqual({'renamed', 'deleted'}, {entry['status'] for entry in record['files']})
        for field, value in [('files', []), ('range_base_sha', head), ('base_sha', head),
                             ('tests', ['test/missed_test.exs']), ('migrations', ['priv/migrations/missed.exs'])]:
            with self.subTest(field=field):
                path.write_text(json.dumps(dict(record, **{field: value})))
                current_head = self.commit('tamper record')
                with self.assertRaisesRegex(ValueError, 'differs'):
                    capture.generate(self.repo, base, current_head, 224, [], check=True)
        path.write_text(json.dumps(record))
        current_head = self.commit('restore record')
        with self.assertRaisesRegex(ValueError, 'ticket references differ'):
            capture.generate(self.repo, base, current_head, 224, ['WELL-999'], check=True)

    def test_history_directory_symlink_cannot_escape_repository(self):
        (self.repo / 'docs/development/knowledge').mkdir(parents=True)
        outside = Path('/tmp')
        history = self.repo / 'docs/development/knowledge/history'
        history.symlink_to(outside, target_is_directory=True)
        with self.assertRaises(ValueError):
            capture.record_path(self.repo, 224)

    def test_attribute_only_change_records_module_syntax_without_inventing_functions(self):
        path = self.repo / 'lib/attributes.ex'
        path.write_text('defmodule Attributes do\n @value 1\n def value, do: @value\nend\n')
        base = self.commit('base')
        path.write_text('defmodule Attributes do\n @value 2\n def value, do: @value\nend\n')
        head = self.commit('attribute only')
        record = capture.extract(self.repo, base, head, 224, ['WELL-121'])
        modules = [symbol for symbol in record['symbols'] if symbol.get('kind') == 'module']
        self.assertEqual([('Attributes', 'changed')], [(s['module'], s['change']) for s in modules])
        self.assertNotEqual(modules[0]['old_sha256'], modules[0]['sha256'])
        self.assertFalse(any(s.get('kind') == 'function' for s in record['symbols']))


if __name__ == '__main__':
    unittest.main()
