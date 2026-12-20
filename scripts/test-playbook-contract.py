#!/usr/bin/env python3
"""Read-only host selection and invalid-state assertions; never run role tasks."""
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest

import yaml

ROOT = Path(__file__).resolve().parent.parent
ANSIBLE = shutil.which("ansible-playbook")


@unittest.skipUnless(ANSIBLE, "ansible-playbook is unavailable")
class PlaybookContractTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.env = dict(os.environ, ANSIBLE_LOCAL_TEMP=str(self.root / "ansible"),
                        ANSIBLE_NOCOLOR="1")

    def run_playbook(self, *args):
        return subprocess.run([ANSIBLE, "playbooks/personal.yaml",
                               "-e", "ansible_become_password=", *args],
                              cwd=ROOT, env=self.env, text=True,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              check=False)

    def test_macos_default_and_localhost_limit_select_one_personal_host(self):
        self.mock_system("Darwin")
        for args in ((), ("--limit", "localhost")):
            result = self.run_playbook("--list-hosts", *args)
            self.assertEqual(result.returncode, 0, result.stdout)
            self.assertIn("hosts (1)", result.stdout)
            self.assertIn("localhost", result.stdout)
            self.assertNotIn("linux-local", result.stdout)

    def test_linux_limit_selects_linux_host(self):
        self.mock_system("Linux")
        result = self.run_playbook("--list-hosts", "--limit", "linux")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("hosts (1)", result.stdout)
        self.assertIn("linux-local", result.stdout)

    def test_incompatible_limit_fails_instead_of_reporting_empty_success(self):
        self.mock_system("Darwin")
        result = self.run_playbook("--list-hosts", "--limit", "linux")
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertIn("selects no dotfiles host", result.stdout)

    def test_retry_file_selects_localhost(self):
        self.mock_system("Darwin")
        retry = self.root / "localhost.retry"
        retry.write_text("  localhost  \n")
        result = self.run_playbook("--list-hosts", "--limit", "@" + str(retry))
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("hosts (1)", result.stdout)
        self.assertIn("localhost", result.stdout)
        self.assertNotIn("linux-local", result.stdout)

    def test_incompatible_retry_file_fails(self):
        self.mock_system("Darwin")
        retry = self.root / "linux.retry"
        retry.write_text("linux-local\n")
        result = self.run_playbook("--list-hosts", "--limit", "@" + str(retry))
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertIn("selects no dotfiles host", result.stdout)

    def mock_system(self, name):
        shim = self.root / "bin"
        shim.mkdir()
        uname = shim / "uname"
        uname.write_text("#!/bin/sh\nif [ \"$1\" = -s ]; then echo " + name
                         + "; else exec /usr/bin/uname \"$@\"; fi\n")
        uname.chmod(0o755)
        self.env["PATH"] = str(shim) + os.pathsep + self.env["PATH"]

    def test_invalid_desired_state_rejected_even_with_unmatched_tags(self):
        # --tags excludes every role task; only facts and always-tagged validation run.
        # Use Ansible's own interpreter, not an unrelated default python on PATH.
        interpreter = Path(ANSIBLE).read_text().splitlines()[0].removeprefix("#!")
        result = self.run_playbook("--tags", "rvf_assertions_only",
                                   "-e", "desired_state=invalid",
                                   "-e", "ansible_python_interpreter=" + interpreter)
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertIn("desired_state must be 'present' or 'absent'", result.stdout)
        self.assertIn("changed=0", result.stdout)

    def test_git_repos_pin_a_full_commit_sha(self):
        self.assert_git_pins(ROOT)

    def test_inventory_overrides_must_pin_full_commits(self):
        for directory in ("tasks", "defaults"):
            path = Path("roles/tmux") / directory / "main.yaml"
            (self.root / path.parent).mkdir(parents=True)
            shutil.copyfile(ROOT / path, self.root / path)
        inventory = self.root / "inventory"
        groups = inventory / "group_vars"
        groups.mkdir(parents=True)
        pin = "a" * 40
        (groups / "dotfiles.yaml").write_text(f"tmux_tpm_version: {pin}\n")
        self.assert_git_pins(self.root)

        for path, template in (
            (groups / "linux.yaml", "tmux_tpm_version: {}\n"),
            (inventory / "hosts.yml", "all:\n  hosts:\n    localhost:\n      tmux_tpm_version: {}\n"),
        ):
            for value in ("main", "v3.1.0", "abcdef0", "''", "null"):
                with self.subTest(path=path, value=value):
                    path.write_text(template.format(value))
                    with self.assertRaisesRegex(AssertionError, "tmux_tpm_version"):
                        self.assert_git_pins(self.root)
            path.unlink()

    def assert_git_pins(self, root):
        # SEC-003: every managed Git checkout must pin an immutable full 40-hex commit SHA,
        # never a moving tag/branch or a short SHA. The only consumer today is tmux/tpm.
        def values_for(node, key):
            if isinstance(node, dict):
                for name, value in node.items():
                    if name == key:
                        yield value
                    else:
                        yield from values_for(value, key)
            elif isinstance(node, list):
                for item in node:
                    yield from values_for(item, key)

        def assert_pin(value, path, name):
            if not isinstance(value, str) or not re.fullmatch(r"[0-9a-f]{40}", value):
                self.fail(f"{path}: {name} must pin a full 40-hex SHA")

        checked = 0
        variables = set()
        for path in sorted((root / "roles").rglob("*.yaml")):
            for repos in values_for(yaml.safe_load(path.read_text()), "git_repos"):
                for entry in repos:
                    checked += 1
                    version = entry.get("version")
                    self.assertIsInstance(version, str, f"{path}: expected a Git version string")
                    ref = re.fullmatch(r"\{\{\s*(\w+)\s*\}\}", version)
                    if ref:
                        name = ref.group(1)
                        variables.add(name)
                        defaults = path.parent.parent / "defaults" / "main.yaml"
                        data = yaml.safe_load(defaults.read_text()) or {}
                        assert_pin(data.get(name), defaults, name)
                    else:
                        assert_pin(version, path, entry.get("repo"))
        self.assertGreater(checked, 0, "expected at least one git_repos entry (tmux/tpm)")

        # Check every definition, even when another group or host overrides it.
        for path in sorted((root / "inventory").rglob("*")):
            if path.suffix in (".yaml", ".yml") and path.is_file():
                data = yaml.safe_load(path.read_text())
                for name in sorted(variables):
                    for value in values_for(data, name):
                        assert_pin(value, path, name)


if __name__ == "__main__":
    unittest.main()
