#!/usr/bin/env python3
"""Isolated commit-message style checks; no repository or host writes."""
import importlib.util
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parent / "check-commit-msg.py"
spec = importlib.util.spec_from_file_location("check_commit_msg", SCRIPT)
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)


class CommitMessageStyleTests(unittest.TestCase):
    def errors(self, message):
        return gate.check(gate.clean_message(message))

    def test_owner_style_passes(self):
        self.assertEqual(self.errors(
            "Harden install/uninstall and add Ubuntu parity checks\n\n"
            "- personal.yaml: add ANDROID_HOME to zsh_exports\n"), [])

    def test_conventional_prefix_rejected(self):
        for subject in ("feat: add x", "fix(nvim): repair y",
                        "chore!: bump z", "REFACTOR: tidy"):
            self.assertTrue(self.errors(subject), subject)

    def test_lowercase_subject_rejected(self):
        self.assertTrue(self.errors("harden install/uninstall"))

    def test_co_author_trailer_rejected(self):
        message = "Add make help\n\nCo-Authored-By: Someone <a@b.c>\n"
        self.assertTrue(any("co-author" in e for e in self.errors(message)))

    def test_ai_attribution_rejected(self):
        self.assertTrue(self.errors("Add x\n\nGenerated with Claude Code\n"))
        self.assertTrue(self.errors("Add x\n\nClaude-Session: https://x\n"))

    def test_period_and_length_rejected(self):
        self.assertTrue(self.errors("Add make help."))
        self.assertTrue(self.errors("Add " + "x" * 120))

    def test_comments_and_scissors_ignored(self):
        message = ("Add make help\n"
                   "# comment line\n"
                   "# ------------------------ >8 ------------------------\n"
                   "diff --git a/x b/x\n")
        self.assertEqual(self.errors(message), [])

    def test_git_autosquash_prefixes_allowed(self):
        self.assertEqual(self.errors("fixup! Add make help"), [])
        self.assertEqual(self.errors("squash! Add make help"), [])

    def test_cli_exit_codes(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "COMMIT_EDITMSG"
            path.write_text("Harden install/uninstall\n")
            good = subprocess.run([sys.executable, str(SCRIPT), str(path)])
            self.assertEqual(good.returncode, 0)
            path.write_text("feat: harden\n")
            bad = subprocess.run([sys.executable, str(SCRIPT), str(path)],
                                 stderr=subprocess.PIPE, text=True)
            self.assertEqual(bad.returncode, 1)
            self.assertIn("conventional", bad.stderr)


if __name__ == "__main__":
    unittest.main()
