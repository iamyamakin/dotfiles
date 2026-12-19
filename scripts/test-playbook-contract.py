#!/usr/bin/env python3
"""Read-only host selection and invalid-state assertions; never run role tasks."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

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


if __name__ == "__main__":
    unittest.main()
