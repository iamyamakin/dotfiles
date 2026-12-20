#!/usr/bin/env python3
"""Exercise deployment provenance in temporary directories, never the real HOME."""
from pathlib import Path
from types import SimpleNamespace
import errno
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

SCRIPT = Path(__file__).with_name("deployment-ownership.py").resolve()
spec = importlib.util.spec_from_file_location("deployment_ownership", SCRIPT)
ownership = importlib.util.module_from_spec(spec)
with mock.patch.object(sys, "dont_write_bytecode", True):
    spec.loader.exec_module(ownership)


class OwnershipTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.state = self.root / "state"
        self.target = self.root / "target"

    def run_action(self, action, target=None, *args, success=True):
        result = subprocess.run([sys.executable, str(SCRIPT), action, str(self.state),
                                 str(target or self.target), *map(str, args)],
                                text=True, capture_output=True, check=False)
        self.assertEqual(result.returncode == 0, success, result.stdout + result.stderr)
        return result.stdout

    def test_original_survives_repeated_install_and_foreign_backups(self):
        self.target.write_text("A")
        foreign = self.root / ".zshenv.123.2026-01-01@01:02:03~"
        foreign.write_text("foreign")
        for version in ("B", "C"):
            self.run_action("capture-file")
            self.target.write_text(version)
            self.run_action("record-file")
        self.run_action("restore-file")
        self.assertEqual(self.target.read_text(), "A")
        self.assertEqual(foreign.read_text(), "foreign")
        self.assertFalse(self.state.exists())

    def test_manifest_directory_and_records_are_private(self):
        # SEC-007: the manifest directory is 0700 and every record file is 0600, so saved
        # originals are readable only by the owning user.
        self.target.write_text("original")
        self.run_action("capture-file")
        self.target.write_text("managed")
        self.run_action("record-file")
        self.assertEqual(self.state.stat().st_mode & 0o777, 0o700)
        records = list(self.state.glob("*.json"))
        self.assertTrue(records)
        for record in records:
            self.assertEqual(record.stat().st_mode & 0o777, 0o600, record)

    def test_unknown_or_modified_file_and_original_backup_preserved(self):
        self.target.write_text("original")
        self.run_action("restore-file")
        self.assertEqual(self.target.read_text(), "original")
        self.run_action("capture-file")
        self.target.write_text("managed")
        self.run_action("record-file")
        self.target.write_text("local edit")
        self.run_action("restore-file")
        self.assertEqual(self.target.read_text(), "local edit")
        self.assertTrue(list(self.state.glob("*.json")))

    def test_lockfile_local_update_is_not_claimed_on_reinstall(self):
        self.run_action("capture-file")
        self.target.write_text("seed")
        self.run_action("record-file-once")
        self.target.write_text("local lock update")
        self.run_action("capture-file")
        self.run_action("record-file-once")
        self.run_action("restore-file")
        self.assertEqual(self.target.read_text(), "local lock update")

    def test_seed_respects_local_content_deletion_and_replaced_parent(self):
        source = self.root / "seed"
        source.write_text("repository")
        self.target.mkdir()
        lock = self.target / "lock"
        lock.write_text("personal")
        self.run_action("seed-file", lock, "--source", source)
        self.assertEqual(lock.read_text(), "personal")
        lock.unlink()
        self.run_action("seed-file", lock, "--source", source)
        self.assertFalse(lock.exists())
        self.target.rename(self.root / "original-directory")
        self.target.mkdir()
        self.run_action("seed-file", lock, "--source", source)
        self.assertFalse(lock.exists())
        lock.write_text("personal")
        self.run_action("restore-file", lock)
        self.assertEqual(lock.read_text(), "personal")

    def test_file_deployment_validates_source_and_parents_before_writing(self):
        source = self.root / "source"
        broken = self.root / "broken"
        broken.symlink_to(self.root / "missing-directory", target_is_directory=True)
        plain = self.root / "plain"
        plain.write_text("local")
        for action in ("sync-file", "seed-file"):
            destination = self.root / action / "nested" / "config"
            self.state = destination.parent / ".records"
            for flags in (("--check",), ()):
                self.run_action(action, destination, "--source", source, *flags, success=False)
                self.assertFalse((self.root / action).exists())
        self.state = self.root / "state"
        source.write_text("managed")
        for action in ("sync-file", "seed-file"):
            for parent in (broken, broken / "nested", plain, plain / "nested"):
                for flags in (("--check",), ()):
                    self.run_action(action, parent / "config", "--source", source, *flags, success=False)
                    self.assertFalse(self.state.exists())
            destination = self.root / action / "nested" / "config"
            self.assertIn("changed=true", self.run_action(action, destination, "--source", source, "--check"))
            self.assertFalse(destination.parent.exists())
            self.run_action(action, destination, "--source", source)
            self.assertEqual(destination.read_text(), "managed")
            self.run_action("restore-file", destination)
        self.assertFalse((self.root / "missing-directory").exists())

    def test_first_seed_checks_tree_identity_even_without_a_file_record(self):
        source = self.root / "config"
        source.mkdir()
        (source / "init").write_text("config")
        seed = self.root / "seed"
        seed.write_text("lock")
        self.run_action("sync", self.target, "--source", source)
        lock = self.target / "lock"
        saved = self.root / "moved"
        self.target.rename(saved)
        tree_manifest, = self.state.glob("*.json")
        initial = tree_manifest.read_bytes()
        for replacement in ("absent", "directory", "symlink"):
            with self.subTest(replacement=replacement):
                if replacement == "directory":
                    self.target.mkdir()
                elif replacement == "symlink":
                    self.target.symlink_to(saved, target_is_directory=True)
                for flags in (("--check",), ("--check", "--parent-will-be-created"), ()):
                    result = self.run_action("seed-file", lock, "--source", seed, *flags)
                    self.assertIn("tree_available=false", result)
                    self.assertIn("changed=false", result)
                    self.assertFalse(lock.exists())
                    self.assertEqual(list(self.state.glob("*.json")), [tree_manifest])
                    self.assertEqual(tree_manifest.read_bytes(), initial)
                if replacement == "directory":
                    self.target.rmdir()
                elif replacement == "symlink":
                    self.target.unlink()
                else:
                    self.assertFalse(self.target.exists())
        self.run_action("seed-file", lock, "--source", seed, "--parent-will-be-created", success=False)
        self.assertFalse(self.target.exists())
        saved.rename(self.target)
        self.assertIn("tree_available=true", self.run_action("seed-file", lock, "--source", seed))
        self.assertEqual(lock.read_text(), "lock")

    def test_legacy_single_file_preserves_original_record_and_replacement(self):
        self.target.mkdir()
        path = self.target / "config"
        source = self.root / "source"
        source.write_text("managed")
        path.write_text("my original")
        self.run_action("sync-file", path, "--source", source)
        manifest, = self.state.glob("*.json")
        legacy = json.loads(manifest.read_text())
        del legacy["parent"]
        manifest.write_text(json.dumps(legacy))
        self.target.rename(self.root / "old")
        shutil.copytree(self.root / "old", self.target)
        source.write_text("updated")
        self.run_action("sync-file", path, "--source", source)
        for flags in (("--check",), (), ()):
            self.run_action("restore-file", path, *flags)
            self.assertEqual(path.read_text(), "managed")
            self.assertEqual(json.loads(manifest.read_text()), legacy)

    def test_seed_finishes_interrupted_write_without_replacing_existing_contents(self):
        source = self.root / "source"
        source.write_text("first seed")
        args = SimpleNamespace(action="seed-file", target=self.target, state_dir=self.state, source=source)
        restore = ownership.restore

        def interrupt_after_write(path, value):
            restore(path, value)
            raise InterruptedError("after seed write")

        with mock.patch.object(ownership, "restore", side_effect=interrupt_after_write):
            with self.assertRaisesRegex(InterruptedError, "after seed write"):
                ownership.run(args)
        source.write_text("next seed")
        self.run_action("seed-file", self.target, "--source", source)
        self.assertEqual(self.target.read_text(), "first seed")
        self.assertIn("changed=false", self.run_action("seed-file", self.target, "--source", source))
        self.run_action("restore-file")
        self.assertFalse(self.target.exists())
        self.assertFalse(self.state.exists())

    def test_original_symlink_restored_without_changing_its_referent(self):
        original = self.root / "original"
        original.write_text("A")
        self.target.symlink_to(original)
        self.run_action("capture-file")
        self.target.unlink()
        self.target.write_text("B")
        self.run_action("record-file")
        self.run_action("restore-file")
        self.assertTrue(self.target.is_symlink())
        self.assertEqual(original.read_text(), "A")

    def test_sync_file_updates_captured_file_preserving_original_and_later_edits(self):
        self.target.write_text("original")
        self.run_action("capture-file")
        self.target.write_text("version one")
        self.run_action("record-file")
        source = self.root / "source"
        source.write_text("version two")
        self.run_action("sync-file", self.target, "--source", source)
        self.assertEqual(self.target.read_text(), "version two")
        self.target.write_text("local")
        self.assertIn("Preserving modified", self.run_action("sync-file", self.target, "--source", source))
        self.run_action("restore-file")
        self.assertEqual(self.target.read_text(), "local")
        self.target.write_text("version two")
        self.run_action("restore-file")
        self.assertEqual(self.target.read_text(), "original")

    def test_runtime_directories_preexisting_owned_and_replaced(self):
        self.target.mkdir()
        (self.target / "user-cache").write_text("keep")
        self.run_action("capture-dir")
        self.run_action("record-dir")
        self.run_action("remove-dir")
        self.assertEqual((self.target / "user-cache").read_text(), "keep")
        owned = self.root / "new-runtime"
        self.run_action("capture-dir", owned)
        owned.mkdir()
        (owned / "generated-cache").write_text("managed")
        self.run_action("record-dir", owned)
        self.run_action("remove-dir", owned)
        self.assertFalse(owned.exists())
        self.run_action("capture-dir", owned)
        owned.mkdir()
        self.run_action("record-dir", owned)
        owned.rename(self.root / "old-runtime")
        owned.mkdir()
        (owned / "replacement").write_text("keep")
        self.run_action("remove-dir", owned)
        self.assertTrue((owned / "replacement").exists())

    def test_empty_directory_provenance(self):
        self.target.mkdir()
        self.run_action("capture-dir")
        self.run_action("record-dir")
        self.run_action("remove-empty-dir")
        self.assertTrue(self.target.exists())
        new = self.root / "new-empty"
        self.run_action("capture-dir", new)
        new.mkdir()
        self.run_action("record-dir", new)
        self.run_action("remove-empty-dir", new)
        self.assertFalse(new.exists())
        new.mkdir()
        self.run_action("capture-dir", new)
        self.run_action("remove-empty-dir", new)
        self.assertTrue(new.exists())

    def test_checkout_fingerprint_allows_updates_and_preserves_local_changes(self):
        checked = ("--verify-contents",)
        self.assertIn("may_deploy=true", self.run_action("capture-dir", self.target, *checked))
        self.target.mkdir()
        (self.target / ".git").mkdir()
        (self.target / ".git/HEAD").write_text("original head")
        link = self.target / "link"
        link.symlink_to("one")
        self.run_action("record-dir", self.target, *checked)
        self.assertIn("may_deploy=true", self.run_action("capture-dir", self.target, *checked))
        (self.target / ".git/HEAD").write_text("updated head")
        self.run_action("record-dir", self.target, *checked)
        for path, new_text in ((self.target / ".git/HEAD", "local head"), (self.target / ".ignored", "local")):
            old = path.read_text() if path.exists() else None
            path.write_text(new_text)
            self.assertIn("may_deploy=false", self.run_action("capture-dir", self.target, *checked))
            self.run_action("remove-dir", self.target, *checked)
            self.assertEqual(path.read_text(), new_text)
            if old is None:
                path.unlink()
            else:
                path.write_text(old)
        link.unlink()
        link.symlink_to("two")
        self.run_action("remove-dir", self.target, *checked)
        self.assertEqual(os.readlink(link), "two")
        link.unlink()
        link.symlink_to("one")
        self.run_action("remove-dir", self.target, *checked)
        self.assertFalse(self.target.exists())

    def test_checkout_without_initial_digest_is_preserved(self):
        self.run_action("capture-dir")
        self.target.mkdir()
        self.run_action("record-dir")
        self.assertIn("may_deploy=false", self.run_action("capture-dir", self.target, "--verify-contents"))
        self.run_action("record-dir", self.target, "--verify-contents")
        self.run_action("remove-dir", self.target, "--verify-contents")
        self.assertTrue(self.target.is_dir())

    def test_interrupted_checkout_requires_recovery_before_reuse_or_removal(self):
        def checked(action):
            return subprocess.run([sys.executable, str(SCRIPT), action, str(self.state),
                                   str(self.target), "--verify-contents"], text=True, capture_output=True)

        self.assertEqual(checked("capture-dir").returncode, 0)
        self.target.mkdir()
        local = self.target / "work"
        local.write_text("preserve")
        for action in ("capture-dir", "remove-dir"):
            result = checked(action)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(f"Unfinished checkout at {self.target}", result.stderr)
            self.assertEqual(local.read_text(), "preserve")
        self.target.rename(self.root / "saved")
        self.assertIn("may_deploy=true", checked("capture-dir").stdout)
        self.assertEqual(checked("remove-dir").returncode, 0)
        self.assertFalse(self.state.exists())

    def test_file_plan_leaves_previous_journal_intact(self):
        self.target.mkdir()
        (self.target / "entry").write_text("current")
        snapshot = ownership.snapshot(self.target / "entry")
        previous = {"entry": {"original": None, "deployed": snapshot}}
        original_json = json.dumps(previous)
        wanted = dict(snapshot, mode=0o700)
        operations, journal = ownership.plan_files(self.target, {"entry": wanted}, previous, [])
        self.assertEqual(json.dumps(previous), original_json)
        self.assertEqual(journal["entry"]["pending"], wanted)
        self.assertEqual(operations, [("entry", snapshot, wanted, False)])

    def test_file_becomes_directory_and_uninstall_removes_owned_parents(self):
        source = self.root / "source"
        source.mkdir()
        entry = source / "settings"
        entry.write_text("old layout")
        self.run_action("sync", None, "--source", source)
        entry.unlink()
        (entry / "nested").mkdir(parents=True)
        (entry / "nested/main").write_text("new layout")
        self.assertIn("changed=true", self.run_action("sync", None, "--source", source, "--check"))
        self.assertTrue((self.target / "settings").is_file())
        args = SimpleNamespace(action="sync", target=self.target, state_dir=self.state, source=source, exclude=[])
        save = ownership.save_state
        def interrupt_final_save(path, state):
            if (self.target / "settings/nested/main").is_file():
                raise OSError("interrupted before final save")
            save(path, state)
        with mock.patch.object(ownership, "save_state", side_effect=interrupt_final_save):
            with self.assertRaisesRegex(OSError, "interrupted before final save"):
                ownership.run(args)
        self.run_action("sync", None, "--source", source)
        self.assertEqual((self.target / "settings/nested/main").read_text(), "new layout")
        self.run_action("unsync")
        self.assertFalse(self.target.exists())
        self.assertFalse(self.state.exists())

    def test_uninstall_preserves_directory_created_by_user_after_interruption(self):
        source = self.root / "source"
        (source / "settings").mkdir(parents=True)
        (source / "settings/main").write_text("managed")
        self.target.mkdir()
        args = SimpleNamespace(action="sync", target=self.target, state_dir=self.state, source=source, exclude=[])
        with mock.patch.object(ownership, "create_directories", side_effect=OSError("before mkdir")):
            with self.assertRaisesRegex(OSError, "before mkdir"):
                ownership.run(args)
        foreign = self.target / "settings"
        foreign.mkdir()
        self.run_action("unsync")
        self.assertTrue(foreign.is_dir())
        self.assertFalse(self.state.exists())

    def test_replaced_and_legacy_directories_survive_uninstall(self):
        source = self.root / "source"
        (source / "nested").mkdir(parents=True)
        (source / "nested/main").write_text("managed")
        for legacy in (False, True):
            with self.subTest(legacy=legacy):
                target = self.root / ("legacy" if legacy else "replaced")
                self.state = self.root / (target.name + "-state")
                self.run_action("sync", target, "--source", source)
                directory = target / "nested"
                if legacy:
                    manifest, = self.state.glob("*.json")
                    state = json.loads(manifest.read_text())
                    state["directories"] = [".", "nested"]
                    state.pop("parents")
                    state.pop("displaced")
                    manifest.write_text(json.dumps(state))
                else:
                    directory.rename(self.root / "old-directory")
                    directory.mkdir()
                self.run_action("unsync", target)
                self.assertTrue(directory.is_dir())
                if legacy:
                    self.assertEqual((directory / "main").read_text(), "managed")
                else:
                    self.assertEqual(list(directory.iterdir()), [])

    def test_old_tree_updates_only_below_recorded_directories(self):
        # Older versions recorded installer-created directories but omitted shared ones.
        source = self.root / "source"
        (source / "shared").mkdir(parents=True)
        managed = source / "shared/config"
        managed.write_text("version one")
        (source / "verified").write_text("version one")
        self.run_action("sync", None, "--source", source)
        manifest, = self.state.glob("*.json")
        legacy = json.loads(manifest.read_text())
        del legacy["parents"]
        del legacy["directories"]["shared"]
        manifest.write_text(json.dumps(legacy))
        shared = self.target / "shared"
        shared.rename(self.root / "old")
        shutil.copytree(self.root / "old", shared)
        managed.write_text("version two")
        (source / "shared/new").write_text("new")
        (source / "verified").write_text("version two")
        for flags in (("--check",), (), ()):
            self.run_action("sync", None, "--source", source, *flags)
            self.assertEqual((shared / "config").read_text(), "version one")
            self.assertFalse((shared / "new").exists())
        self.assertEqual((self.target / "verified").read_text(), "version two")
        self.run_action("unsync")
        self.assertFalse((self.target / "verified").exists())
        self.assertEqual((shared / "config").read_text(), "version one")

    def test_directory_upgrade_defers_original_until_local_additions_are_gone(self):
        self.target.mkdir()
        original = self.target / "settings"
        original.write_text("personal")
        original.chmod(0o640)
        source = self.root / "source"
        source.mkdir()
        entry = source / "settings"
        entry.write_text("managed file")
        self.run_action("sync", None, "--source", source)
        entry.unlink()
        (entry / "nested").mkdir(parents=True)
        (entry / "nested/main").write_text("managed child")
        manifest, = self.state.glob("*.json")
        before = manifest.read_bytes()
        self.assertIn("changed=true", self.run_action("sync", None, "--source", source, "--check"))
        self.assertEqual(original.read_text(), "managed file")
        self.assertEqual(manifest.read_bytes(), before)
        self.run_action("sync", None, "--source", source)
        self.assertIn("changed=false", self.run_action("sync", None, "--source", source))
        local = original / "note"
        local.write_text("mine")
        self.run_action("unsync")
        self.assertEqual(local.read_text(), "mine")
        self.assertFalse((original / "nested").exists())
        self.assertTrue(manifest.exists())
        local.unlink()
        self.assertIn("changed=true", self.run_action("unsync", None, "--check"))
        self.assertTrue(original.is_dir())
        self.run_action("unsync")
        self.assertEqual(original.read_text(), "personal")
        self.assertEqual(original.stat().st_mode & 0o777, 0o640)
        self.assertFalse(manifest.exists())

    def install_directory_upgrade(self, original="personal settings"):
        source = self.root / "source"
        source.mkdir()
        self.target.mkdir()
        if original is not None:
            (self.target / "settings").write_text(original)
        entry = source / "settings"
        entry.write_text("managed file")
        self.run_action("sync", None, "--source", source)
        entry.unlink()
        entry.mkdir()
        (entry / "main").write_text("managed child")
        self.run_action("sync", None, "--source", source)
        return source

    def test_replacing_directory_protects_matching_children_and_new_source_files(self):
        source = self.root / "source"
        (source / "theme").mkdir(parents=True)
        (source / "theme/colors").write_text("managed")
        for preexisting in (True, False):
            with self.subTest(preexisting=preexisting):
                target = self.root / str(preexisting)
                if preexisting:
                    (target / "theme").mkdir(parents=True)
                self.run_action("sync", target, "--source", source)
                folder = target / "theme"
                saved = self.root / ("backup-" + target.name)
                folder.rename(saved)
                shutil.copytree(saved, folder)
                extra = source / "theme/extra"
                extra.write_text("new version")
                self.run_action("sync", target, "--source", source)
                extra.unlink()
                self.assertFalse((folder / "extra").exists())
                for args in (("--check",), (), ()):
                    self.run_action("unsync", target, *args)
                    self.assertEqual((folder / "colors").read_text(), "managed")

    def test_export_relative_link_before_cleanup_preserves_its_literal_target(self):
        self.target.mkdir()
        (self.target / "original").write_text("local")
        link = self.target / "kitty.conf"
        link.symlink_to("original")
        source = self.root / "source"
        source.mkdir()
        (source / link.name).write_text("managed")
        self.run_action("sync", None, "--source", source)
        manifest, = self.state.glob("*.json")
        before = manifest.read_bytes()
        output = self.root / "exported"
        self.run_action("recover-original", None, "--entry", link.name, "--output", output)
        self.assertEqual(os.readlink(output), "original")
        self.assertFalse(output.exists())  # Relative to the export directory.
        self.assertEqual(link.read_text(), "managed")
        self.assertEqual(manifest.read_bytes(), before)
        self.run_action("unsync")
        self.assertEqual(os.readlink(link), "original")
        self.assertEqual(link.read_text(), "local")
        self.assertFalse(manifest.exists())
        self.assertIn("changed=false", self.run_action("unsync", None, "--check"))

    def test_local_directory_deletion_keeps_backup_for_explicit_recovery(self):
        source = self.install_directory_upgrade()
        shutil.rmtree(self.target / "settings")
        self.run_action("sync", None, "--source", source)
        self.run_action("unsync")
        self.run_action("unsync")
        self.assertFalse((self.target / "settings").exists())
        manifest, = self.state.glob("*.json")
        before = manifest.read_bytes()
        output = self.root / "recovered"
        self.run_action("recover-original", None, "--entry", "settings", "--output", output)
        self.assertEqual(output.read_text(), "personal settings")
        output.write_text("keep this version")
        self.run_action("recover-original", None, "--entry", "settings", "--output", output, success=False)
        self.assertEqual(output.read_text(), "keep this version")
        self.assertEqual(manifest.read_bytes(), before)

    def test_nested_originals_restore_before_their_parent(self):
        source = self.install_directory_upgrade()
        theme = self.target / "settings/theme"
        theme.write_text("my theme")
        entry = source / "settings/theme"
        entry.write_text("managed theme")
        self.run_action("sync", None, "--source", source)
        entry.unlink()
        entry.mkdir()
        (entry / "colors").write_text("new format")
        self.run_action("sync", None, "--source", source)
        self.assertIn("changed=true", self.run_action("unsync", None, "--check"))
        self.assertTrue((theme / "colors").exists())
        self.run_action("unsync")
        self.assertEqual(theme.read_text(), "my theme")
        self.assertIn("changed=false", self.run_action("unsync"))
        theme.rename(self.root / "saved-theme")
        self.run_action("unsync")
        self.assertEqual((self.target / "settings").read_text(), "personal settings")
        self.assertEqual((self.root / "saved-theme").read_text(), "my theme")
        self.assertFalse(self.state.exists())

    def test_legacy_interrupted_nested_restore_exports_child_without_overwriting_parent(self):
        self.target.mkdir()
        parent = self.target / "settings"
        parent.write_text("already restored")
        child_original = {"link": "my-theme"}
        # The old helper had already restored the outer original before its last write failed.
        state = {"kind": "tree", "directories": {}, "displaced": {}, "files": {
            "settings": {"original": ownership.snapshot(parent), "deployed": None,
                         "pending": ownership.snapshot(parent)},
            "settings/theme": {"original": child_original, "deployed": None, "pending": child_original},
        }}
        source = self.root / "empty"
        source.mkdir()
        self.run_action("sync", None, "--source", source)
        manifest, = self.state.glob("*.json")
        manifest.write_text(json.dumps(state))
        self.assertIn("recover-original", self.run_action("unsync"))
        self.assertEqual(parent.read_text(), "already restored")
        output = self.root / "recovered-theme"
        self.run_action("recover-original", None, "--entry", "settings/theme", "--output", output)
        self.assertEqual(os.readlink(output), "my-theme")
        self.assertFalse((self.root / "my-theme").exists())

    def test_clean_install_rolls_directory_back_to_file(self):
        source = self.install_directory_upgrade(original=None)
        entry = source / "settings"
        shutil.rmtree(entry)
        entry.write_text("rolled back")
        self.assertIn("changed=true", self.run_action("sync", None, "--source", source, "--check"))
        self.assertTrue((self.target / "settings/main").exists())
        self.run_action("sync", None, "--source", source)
        self.assertEqual((self.target / "settings").read_text(), "rolled back")
        self.assertIn("changed=false", self.run_action("sync", None, "--source", source))
        self.run_action("unsync")
        self.assertFalse((self.target / "settings").exists())

    def test_pruning_permission_error_and_interrupted_rmdir_are_retryable(self):
        self.install_directory_upgrade()
        args = SimpleNamespace(action="unsync", target=self.target, state_dir=self.state, exclude=[])
        folder = self.target / "settings"
        rmdir = Path.rmdir

        def refuse_folder(path):
            if path == folder:
                raise PermissionError("test denied rmdir")
            return rmdir(path)

        with mock.patch.object(Path, "rmdir", refuse_folder):
            with self.assertRaisesRegex(PermissionError, "denied rmdir"):
                ownership.run(args)
        self.assertTrue(self.state.exists())
        self.assertTrue(folder.is_dir())

        def interrupt_after_rmdir(path):
            rmdir(path)
            if path == folder:
                raise InterruptedError("after rmdir")

        with mock.patch.object(Path, "rmdir", interrupt_after_rmdir):
            with self.assertRaisesRegex(InterruptedError, "after rmdir"):
                ownership.run(args)
        self.assertFalse(folder.exists())
        self.run_action("unsync")
        self.assertEqual(folder.read_text(), "personal settings")
        self.assertFalse(self.state.exists())

    def test_move_after_denied_rmdir_preserves_absence_and_original_backup(self):
        self.install_directory_upgrade()
        folder = self.target / "settings"
        args = SimpleNamespace(action="unsync", target=self.target, state_dir=self.state, exclude=[])
        with mock.patch.object(Path, "rmdir", side_effect=PermissionError(errno.EACCES, "denied")):
            with self.assertRaises(PermissionError):
                ownership.run(args)
        folder.rename(self.root / "moved")
        for flags in (("--check",), (), ()):
            self.run_action("unsync", None, *flags)
            self.assertFalse(folder.exists())
        recovered = self.root / "original"
        self.run_action("recover-original", None, "--entry", "settings", "--output", recovered)
        self.assertEqual(recovered.read_text(), "personal settings")

    def test_old_batch_of_planned_removals_does_not_prove_who_removed_directory(self):
        self.install_directory_upgrade()
        manifest, = self.state.glob("*.json")
        legacy = json.loads(manifest.read_text())
        legacy["files"] = {}
        legacy["pruning"] = ["settings"]
        manifest.write_text(json.dumps(legacy))
        (self.target / "settings").rename(self.root / "moved")
        self.run_action("unsync")
        self.assertFalse((self.target / "settings").exists())
        self.assertIsNotNone(json.loads(manifest.read_text())["displaced"]["settings"])

    def test_interrupted_restore_of_displaced_symlink_is_retryable(self):
        self.target.mkdir()
        local = self.root / "personal"
        local.mkdir()
        target = self.target / "settings"
        target.symlink_to(local)
        source = self.root / "source"
        source.mkdir()
        entry = source / "settings"
        entry.write_text("managed")
        self.run_action("sync", None, "--source", source)
        entry.unlink()
        entry.mkdir()
        (entry / "config").write_text("new layout")
        self.run_action("sync", None, "--source", source)
        args = SimpleNamespace(action="unsync", target=self.target, state_dir=self.state, exclude=[])
        save = ownership.save_state

        def interrupt_final_save(path, state):
            if state is None:
                raise OSError("after restoring link")
            save(path, state)

        with mock.patch.object(ownership, "save_state", side_effect=interrupt_final_save):
            with self.assertRaisesRegex(OSError, "after restoring link"):
                ownership.run(args)
        self.run_action("unsync")
        self.assertTrue(target.is_symlink())
        self.assertEqual(target.readlink(), local)
        self.assertEqual(list(local.iterdir()), [])
        self.assertFalse(self.state.exists())

    def test_check_mode_predicts_updates_and_restoration_without_writes(self):
        source = self.root / "source"
        source.mkdir()
        (source / "config").write_text("managed")
        args = (None, "--source", source)
        self.assertIn("changed=true", self.run_action("sync", *args, "--check"))
        self.assertFalse(self.target.exists())
        self.assertFalse(self.state.exists())
        self.run_action("sync", *args)
        manifest, = self.state.iterdir()
        before = manifest.read_bytes()
        self.assertIn("changed=false", self.run_action("sync", *args, "--check"))
        self.assertIn("changed=true", self.run_action("unsync", None, "--check"))
        self.assertEqual((self.target / "config").read_text(), "managed")
        self.assertEqual(manifest.read_bytes(), before)
        (self.target / "config").write_text("edited")
        self.assertIn("changed=false", self.run_action("unsync", None, "--check"))
        self.assertEqual((self.target / "config").read_text(), "edited")

    def test_sync_preserves_additions_retires_owned_files_restores_originals(self):
        source = self.root / "source"
        source.mkdir()
        self.target.mkdir()
        (self.target / "init.lua").write_text("original init")
        (source / "init.lua").write_text("managed init B")
        (source / "obsolete.lua").write_text("obsolete")
        (source / "edited.lua").write_text("managed edited")
        (source / "lazy-lock.json").write_text("repo lock")
        (self.target / "lazy-lock.json").write_text("local lock")
        self.run_action("sync", None, "--source", source, "--exclude", "lazy-lock.json")
        (self.target / "after").mkdir()
        (self.target / "after" / "local.lua").write_text("local addition")
        (self.target / "99_local.zsh").write_text("local shell")
        (self.target / "edited.lua").write_text("operator edit")
        (source / "obsolete.lua").unlink()
        (source / "edited.lua").unlink()
        (source / "init.lua").write_text("managed init C")
        self.run_action("sync", None, "--source", source, "--exclude", "lazy-lock.json")
        self.assertFalse((self.target / "obsolete.lua").exists())
        self.assertEqual((self.target / "edited.lua").read_text(), "operator edit")
        self.assertEqual((self.target / "after" / "local.lua").read_text(), "local addition")
        self.assertEqual((self.target / "99_local.zsh").read_text(), "local shell")
        self.assertEqual((self.target / "lazy-lock.json").read_text(), "local lock")
        self.run_action("unsync")
        self.assertEqual((self.target / "init.lua").read_text(), "original init")
        self.assertEqual((self.target / "edited.lua").read_text(), "operator edit")
        self.assertTrue((self.target / "after" / "local.lua").exists())

    def test_tree_and_directory_provenance_have_separate_namespaces(self):
        source = self.root / "source"
        source.mkdir()
        (source / "init.lua").write_text("managed")
        self.run_action("capture-dir")
        self.run_action("sync", None, "--source", source)
        self.run_action("record-dir")
        self.run_action("unsync")
        self.run_action("remove-empty-dir")
        self.assertFalse(self.target.exists())
        self.assertFalse(self.state.exists())

    def test_reinstall_preserves_modified_and_deleted_active_files_without_rewriting_manifest(self):
        source = self.root / "source"
        source.mkdir()
        for name in ("changed", "deleted", "normal"):
            (source / name).write_text("managed")
        self.run_action("sync", None, "--source", source)
        manifest, = self.state.glob("*.json")
        os.utime(manifest, ns=(100, 100))
        previous_mtime = manifest.stat().st_mtime_ns
        self.assertIn("changed=false", self.run_action("sync", None, "--source", source))
        (self.target / "changed").write_text("user edit")
        (self.target / "deleted").unlink()
        (source / "changed").write_text("new distribution")
        result = self.run_action("sync", None, "--source", source)
        self.assertIn("changed=false", result)
        self.assertEqual(manifest.stat().st_mtime_ns, previous_mtime)
        self.assertEqual((self.target / "changed").read_text(), "user edit")
        self.assertFalse((self.target / "deleted").exists())
        self.run_action("unsync")
        self.assertEqual((self.target / "changed").read_text(), "user edit")
        self.assertFalse((self.target / "normal").exists())

    def test_batch_journal_recovers_after_interruption(self):
        source = self.root / "source"
        source.mkdir()
        self.target.mkdir()
        for name in ("a", "b", "c"):
            (source / name).write_text("new")
            (self.target / name).write_text("old")
        args = SimpleNamespace(action="sync", target=self.target, state_dir=self.state, source=source, exclude=[])
        actual_restore = ownership.restore

        def interrupt(path, value):
            if path.name == "b":
                raise OSError("simulated interruption")
            actual_restore(path, value)

        with mock.patch.object(ownership, "restore", side_effect=interrupt), \
             mock.patch.object(ownership, "save_state", wraps=ownership.save_state) as save:
            with self.assertRaisesRegex(OSError, "simulated interruption"):
                ownership.run(args)
            self.assertEqual(save.call_count, 1)
        manifest, = self.state.glob("*.json")
        self.assertEqual(len(json.loads(manifest.read_text())["files"]), 3)
        self.assertEqual((self.target / "a").read_text(), "new")
        self.assertEqual((self.target / "c").read_text(), "old")
        self.run_action("sync", None, "--source", source)
        for name in ("a", "b", "c"):
            self.assertEqual((self.target / name).read_text(), "new")
        self.run_action("unsync")
        self.assertFalse(self.state.exists())
        for name in ("a", "b", "c"):
            self.assertEqual((self.target / name).read_text(), "old")

    def test_missing_manifest_and_symlink_parent_fail_safe(self):
        self.target.mkdir()
        (self.target / "local").write_text("keep")
        self.assertIn("changed=false", self.run_action("unsync", None, "--check"))
        self.run_action("unsync")
        self.assertTrue((self.target / "local").exists())
        source = self.root / "source"
        (source / "nested").mkdir(parents=True)
        (source / "nested" / "config").write_text("managed")
        other = self.root / "other"
        other.mkdir()
        (other / "config").write_text("foreign")
        (self.target / "nested").symlink_to(other)
        self.run_action("sync", None, "--source", source, success=False)
        self.assertEqual((other / "config").read_text(), "foreign")


if __name__ == "__main__":
    unittest.main()
