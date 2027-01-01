import copy
import json
from pathlib import Path
import tempfile
import subprocess
import unittest

class CapabilityKnowledgeTests(unittest.TestCase):
    def setUp(self):
        from tools import capability_knowledge as knowledge
        self.knowledge=knowledge
        self.root=Path(__file__).resolve().parents[1]
        self.sample=json.loads((self.root/'docs/development/knowledge/identity.registration.json').read_text())

    def test_source_verified_registration_map(self):
        self.knowledge.validate_map(self.sample,self.root)

    def test_missing_contract_unknown_field_wrong_type_and_revision_refuse(self):
        for change in [dict(capability_id='bad id'),dict(schema_version=2),dict(unknown=True),dict(interfaces='prose')]:
            with self.subTest(change=change),self.assertRaises(ValueError):
                self.knowledge.validate_map(dict(self.sample,**change),self.root)
        changed=copy.deepcopy(self.sample);del changed['lifecycle']
        with self.assertRaises(ValueError):self.knowledge.validate_map(changed,self.root)

    def test_missing_traversal_alias_symbol_and_changed_source_refuse(self):
        for change in [dict(path='../AGENTS.md'),dict(path='/etc/passwd'),dict(path='lib/../AGENTS.md'),
                       dict(path='lib/not_real.ex'),dict(symbol='invented_public_api'),dict(sha256='0'*64)]:
            changed=copy.deepcopy(self.sample);changed['sources'][0].update(change)
            with self.subTest(change=change),self.assertRaises(ValueError):self.knowledge.validate_map(changed,self.root)

    def test_unknown_source_reference_refuses(self):
        changed=copy.deepcopy(self.sample);changed['interfaces'][0]['source_ids']=['invented']
        with self.assertRaises(ValueError):self.knowledge.validate_map(changed,self.root)

    def test_zero_arity_public_interfaces_allow_empty_arguments(self):
        changed=copy.deepcopy(self.sample)
        changed['interfaces'][0]['arity']=0
        changed['interfaces'][0]['arguments']=[]
        self.knowledge.validate_map(changed,self.root)

    def test_interface_schema_constrains_argument_descriptions_to_arity(self):
        schema = self.knowledge.loads(self.knowledge.SCHEMA.read_text())
        interface_rule = schema['properties']['interfaces']['items']
        invalid = [(0, ['unexpected']), (2, [])]
        for arity, arguments in invalid:
            interface = copy.deepcopy(self.sample['interfaces'][0])
            interface['arity'] = arity
            interface['arguments'] = arguments
            with self.subTest(arity=arity, arguments=arguments), self.assertRaises(ValueError):
                self.knowledge.validate(interface, interface_rule, schema)

        for arity, arguments in [(0, []), (2, ['first argument', 'second argument'])]:
            interface = copy.deepcopy(self.sample['interfaces'][0])
            interface['arity'] = arity
            interface['arguments'] = arguments
            with self.subTest(arity=arity, arguments=arguments):
                self.knowledge.validate(interface, interface_rule, schema)

    def test_argument_descriptions_are_empty_only_for_zero_arity(self):
        for arity, arguments in [(0, ['unexpected']), (2, [])]:
            changed=copy.deepcopy(self.sample)
            changed['interfaces'][0]['arity']=arity
            changed['interfaces'][0]['arguments']=arguments
            with self.subTest(arity=arity, arguments=arguments), self.assertRaisesRegex(
                ValueError, 'arguments'
            ):
                self.knowledge.validate_map(changed,self.root)

    def test_invented_table_or_unlinked_migration_refuses(self):
        changed=copy.deepcopy(self.sample);changed['persistence'][1]['tables']=['invented_table']
        with self.assertRaises(ValueError):self.knowledge.validate_map(changed,self.root)
        changed=copy.deepcopy(self.sample);changed['persistence'][1]['migration']='priv/repo/not_a_migration.exs'
        with self.assertRaises(ValueError):self.knowledge.validate_map(changed,self.root)

    def test_duplicate_json_keys_refuse(self):
        with self.assertRaises(ValueError):self.knowledge.loads('{"schema_version":1,"schema_version":2}')

    def test_refresh_generates_source_hashes_and_revision_from_committed_source(self):
        refresher = getattr(self.knowledge, 'refresh_sources', None)
        self.assertTrue(callable(refresher), 'source hash refresh is missing')
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            sample = copy.deepcopy(self.sample)
            for source in sample['sources']:
                target = root / source['path']
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes((self.root / source['path']).read_bytes())
                source['sha256'] = '0' * 64
            def git(*args):
                return subprocess.check_output(['git', *args], cwd=root).decode().strip()
            git('init', '-q')
            git('add', '.')
            # The temporary repository must work without the host's signing agent.
            git('-c', 'user.name=Test', '-c', 'user.email=test@example.invalid',
                'commit', '--no-gpg-sign', '-qm', 'source')
            refreshed = refresher(sample, root)
            self.knowledge.validate_map(refreshed, root)
            self.assertEqual(git('rev-parse', 'HEAD'), refreshed['implementation_revision']['git_sha'])
            self.assertEqual(self.sample['sources'], refreshed['sources'])
            self.assertEqual('0' * 64, sample['sources'][0]['sha256'])
            target = root / sample['sources'][0]['path']
            target.write_text(target.read_text() + '\n# uncommitted source\n')
            with self.assertRaisesRegex(ValueError, 'committed'):
                refresher(sample, root)

if __name__=='__main__':unittest.main()
