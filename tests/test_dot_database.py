"""Offline, mocked profile tests. Never call Docker or Mix."""
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch, Mock, MagicMock

from tools import dot_database as d


def fixture_lease():
    lease = MagicMock()
    lease.row = {"lease": "a" * 32, "owner": ["boot", 99, "1"]}
    lease.fd = 99
    lease.begin.return_value = {"id": "b" * 32}
    lease.load.return_value = {"operation": {"launch": ["boot", 999999, "2"]}}
    return lease


def fixture_manifest():
    rows = {k: d.allocation(k, ch * 32) for k, ch in [("dev", "a"), ("test", "b")]}
    rows["dev"]["container_id"] = "c" * 64
    rows["test"]["container_id"] = "d" * 64
    return {"version": 1, "state": "ready", "host": "jc-kubuntu", "image_id": d.IMAGE_ID,
            "allocations": rows}


class DotDatabaseTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.root.chmod(0o700)

    def test_manifest_fixed_distinct_endpoints_and_no_partial_or_unknown_record(self):
        self.assertEqual(d.validate_manifest(fixture_manifest())["allocations"]["dev"]["port"], 55820)
        for field, value in [("port", 55820.0), ("port", 55432), ("database", "new_you_test"), ("marker", "newyou-disposable:a"),
                             ("container_id", "d" * 64), ("volume_name", "foreign")]:
            with self.subTest(field=field):
                value_map = fixture_manifest()
                value_map["allocations"]["dev"][field] = value
                with self.assertRaises(d.ProfileError):
                    d.validate_manifest(value_map)
        for version in (True, 1.0):
            with self.subTest(version=version):
                malformed = fixture_manifest()
                malformed["version"] = version
                with self.assertRaises(d.ProfileError):
                    d.validate_manifest(malformed)
        m = fixture_manifest()
        m["state"] = "provisioning"
        with self.assertRaises(d.ProfileError):
            d.validate_manifest(m)

    def test_focused_only_no_canonical_or_destructive_commands(self):
        for args in (["mix", "test"], ["mix", "check"], ["mix", "ecto.drop"], ["mix", "run", "-e", " :ok"],
                     ["mix", "test", "test"], ["mix", "test", "test/../other_test.exs"],
                     ["mix", "test", "test/a_test.exs", "--seed"], ["mix", "test", "test/a_test.exs", "--force"],
                     ["mix", "do", "test"], ["mix", "phx.server"]):
            with self.subTest(args=args), self.assertRaises(d.ProfileError):
                d.focused_command("test", args)
        self.assertEqual(d.focused_command("dev", ["mix", "ecto.migrate"]), ["mix", "ecto.migrate"])
        args = ["mix", "test", "test/new_you/dot_database_profile_test.exs", "--seed", "123"]
        self.assertEqual(d.focused_command("test", args), args)
        with self.assertRaises(d.ProfileError):
            d.focused_command("dev", args)

    def test_private_read_and_durable_write_refuse_nonprivate_or_symlink(self):
        path = self.root / "test.password"
        d.durable_write(path, b"a" * 64 + b"\n")
        self.assertEqual(d.secret(self.root, path.name), b"a" * 64)
        path.chmod(0o644)
        with self.assertRaises(d.ProfileError):
            d.read_private(path)
        path.chmod(0o600)
        link = self.root / "link"
        link.symlink_to(path)
        with self.assertRaises(OSError):
            d.read_private(link)
        with self.assertRaises(FileExistsError):
            d.durable_write(path, b"new")
        self.assertEqual(d.secret(self.root, path.name), b"a" * 64)

    def test_reject_before_process_or_record_when_identity_not_verified(self):
        with patch.object(d, "checkout_binding", return_value=("a" * 40, "b" * 40)), \
                patch.object(d, "read_manifest", return_value=fixture_manifest()), \
                patch.object(d, "verify_database", side_effect=d.ProfileError("identity")), \
                patch.object(d, "capacity_slot") as slot, patch.object(d.subprocess, "Popen") as run:
            slot.return_value.__enter__.return_value = fixture_lease()
            with self.assertRaises(d.ProfileError):
                d.run_profile(self.root, "test", ["mix", "test", "test/x_test.exs"], self.root)
            run.assert_not_called()
            self.assertFalse((self.root / "test.run.json").exists())

    def test_no_inherited_secret_profile_and_unresolved_launch_held(self):
        command = ["mix", "test", "test/x_test.exs"]
        with patch.dict(os.environ, {"TEST_DATABASE_PASSWORD": "DO_NOT_USE", "NEWYOU_EXECUTION_LANE": "shared"}), \
                patch.object(d, "checkout_binding", return_value=("a" * 40, "b" * 40)), \
                patch.object(d, "read_manifest", return_value=fixture_manifest()), \
                patch.object(d, "verify_database"), patch.object(d, "capacity_slot") as slot, \
                patch.object(d.full_lease, "valid_identity", return_value=True), \
                patch.object(d.full_lease, "identity", return_value=None), \
                patch.object(d.full_lease, "surviving_children", return_value=[]), \
                patch.object(d.full_lease, "wait_managed") as wait_managed, \
                patch.object(d.subprocess, "Popen") as run:
            slot.return_value.__enter__.return_value = fixture_lease()
            run.return_value = Mock(pid=999999, **{"wait.return_value": 0})
            self.assertEqual(d.run_profile(self.root, "test", command, self.root), 0)
            wait_managed.assert_called_once_with(run.return_value)
            run.return_value.wait.assert_called_once_with()
            environment = run.call_args.kwargs["env"]
            self.assertNotIn("TEST_DATABASE_PASSWORD", environment)
            self.assertNotIn("NEWYOU_EXECUTION_LANE", environment)
            self.assertEqual(environment["MIX_ENV"], "test")
            self.assertFalse((self.root / "test.run.json").exists())
            self.assertFalse((self.root / "test.intent.json").exists())
            run.side_effect = OSError("uncertain launch")
            with self.assertRaises(OSError):
                d.run_profile(self.root, "test", command, self.root)
            self.assertTrue((self.root / "test.run.json").exists())
            self.assertTrue((self.root / "test.intent.json").exists())
            run.reset_mock()
            with self.assertRaisesRegex(d.ProfileError, "unresolved"):
                d.run_profile(self.root, "test", command, self.root)
            run.assert_not_called()

    def test_surviving_descendants_or_failed_target_keep_both_private_intents(self):
        command = ["mix", "test", "test/x_test.exs"]
        for surviving, result in [([123], 0), ([], 1)]:
            with self.subTest(surviving=surviving, result=result), tempfile.TemporaryDirectory() as raw:
                state = Path(raw)
                lease = fixture_lease()
                with patch.object(d, "checkout_binding", return_value=("a" * 40, "b" * 40)), \
                        patch.object(d, "read_manifest", return_value=fixture_manifest()), \
                        patch.object(d, "verify_database"), patch.object(d, "capacity_slot") as slot, \
                        patch.object(d.full_lease, "valid_identity", return_value=True), \
                        patch.object(d.full_lease, "identity", return_value=None), \
                        patch.object(d.full_lease, "surviving_children", return_value=surviving), \
                        patch.object(d.full_lease, "wait_managed") as wait_managed, \
                        patch.object(d.subprocess, "Popen") as run:
                    slot.return_value.__enter__.return_value = lease
                    run.return_value = Mock(pid=999999, **{"wait.return_value": result})
                    if surviving:
                        with self.assertRaisesRegex(d.ProfileError, "descendants"):
                            d.run_profile(state, "test", command, state)
                    else:
                        self.assertEqual(d.run_profile(state, "test", command, state), 1)
                    wait_managed.assert_called_once_with(run.return_value)
                    self.assertTrue((state / "test.intent.json").exists())
                    self.assertTrue((state / "test.run.json").exists())
                    lease.complete.assert_not_called()

    def test_uncertain_start_or_stop_durably_blocks_next_operation(self):
        for action, running in [("start", False), ("stop", True)]:
            with self.subTest(action=action), tempfile.TemporaryDirectory() as raw:
                root = Path(raw)
                lease = fixture_lease()
                with patch.object(d, "read_manifest", return_value=fixture_manifest()), \
                        patch.object(d, "verify_container", return_value=running), \
                        patch.object(d, "free_port"), \
                        patch.object(d, "docker", side_effect=d.ProfileError("uncertain Docker response")) as docker:
                    with self.assertRaisesRegex(d.ProfileError, "uncertain"):
                        d.operator(root, action, "test", lease)
                    intent = json.loads(d.read_private(root / "test.lifecycle.json"))
                    self.assertEqual(intent["container"], "d" * 64)
                    self.assertEqual(intent["action"], action)
                    self.assertEqual(intent["phase"], "intent")
                    docker.reset_mock()
                    with self.assertRaisesRegex(d.ProfileError, "unresolved"):
                        d.operator(root, "status", "test")
                    docker.assert_not_called()
                    lease.complete.assert_not_called()

    def test_actual_entrypoint_parses_targeted_separator(self):
        with patch.object(d, "state_root", return_value=self.root), \
                patch.object(d, "run_profile", return_value=0) as run:
            self.assertEqual(d.main(["run", "test", "--", "mix", "test", "test/x_test.exs"]), 0)
            run.assert_called_once_with(self.root, "test", ["mix", "test", "test/x_test.exs"], Path.cwd())

    def test_existing_or_occupied_profile_never_provisions_docker(self):
        with patch.object(d, "docker") as docker:
            with self.assertRaises(d.ProfileError):
                d.provision(self.root)
            docker.assert_not_called()
        new = self.root / "candidate"
        with patch.object(d, "ensure_ports_unmapped", side_effect=d.ProfileError("occupied")), \
                patch.object(d, "docker") as docker:
            with self.assertRaises(d.ProfileError):
                d.provision(new)
            docker.assert_not_called()
            self.assertFalse(new.exists())

    def test_parent_directory_fsync_precedes_any_provision_operation(self):
        new = self.root / "candidate"
        with patch.object(d, "ensure_ports_unmapped"), \
                patch.object(d.os, "fsync", side_effect=OSError("parent fsync unavailable")) as sync, \
                patch.object(d, "docker") as docker:
            with self.assertRaises(OSError):
                d.provision(new, fixture_lease())
            sync.assert_called_once()
            docker.assert_not_called()
            self.assertTrue(new.is_dir())
            self.assertFalse((new / "manifest.json").exists())

    def test_failed_actual_catalogue_proof_stops_before_login(self):
        row = fixture_manifest()["allocations"]["test"]
        with patch.object(d, "verify_container"), patch.object(d, "private_sql", return_value="f"), \
                patch.object(d, "secret") as password, patch.object(d, "docker") as docker:
            with self.assertRaisesRegex(d.ProfileError, "owner/marker/role"):
                d.verify_database(self.root, fixture_manifest(), row)
            password.assert_not_called()
            docker.assert_not_called()


if __name__ == "__main__":
    unittest.main()
