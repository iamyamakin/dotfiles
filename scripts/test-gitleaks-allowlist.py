#!/usr/bin/env python3
"""Regression for the SEC-013 rule-level gitleaks allowlist (.gitleaks.toml).

Proves the allowlist suppresses only the confirmed MAP identifier formats under .map/ and
never blinds the scanner to real secrets: adjacent secrets on the same line, minified JSON,
multiple matches per line, wrong formats, other rules, paths outside .map/, and force-staged
files (git add -f) all stay visible. Assertions inspect specific findings, not just exit codes.
Uses synthetic secrets only, in temporary fixtures; needs gitleaks and git.
"""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
CONFIG = ROOT / ".gitleaks.toml"
GITLEAKS = shutil.which("gitleaks")
GIT = shutil.which("git")

# High-entropy confirmed-format MAP identifiers (sha256-derived hex) and a synthetic secret.
T64 = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
T48 = T64[:48]
T47 = T64[:47]
T65 = T64 + "a"
REAL = "Zx9Qw7Er2Ty5Ui8Op1As4Df6Gh0Jk3Lm"
# Assembled from fragments so this committed source is not itself an aws-access-token finding;
# the runtime fixture receives the full key and must be detected.
AWS = "AKIA" + "QYLPMN5TGEZ3KXAM"


def findings(report):
    if not report.exists():
        return []
    try:
        return json.loads(report.read_text())
    except json.JSONDecodeError:
        return []


def keys(found, root):
    # dir mode reports absolute paths; git --pre-commit --staged reports paths relative to
    # the scan CWD (the fixture root). Normalize both to a root-relative form.
    result = set()
    for f in found:
        path = f["File"]
        rel = os.path.relpath(path, root) if os.path.isabs(path) else os.path.normpath(path)
        result.add((rel, f["RuleID"]))
    return result


@unittest.skipUnless(GITLEAKS and GIT, "gitleaks and git are required")
class GitleaksAllowlistTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        (self.root / ".map").mkdir()
        (self.root / "outside").mkdir()

    def write(self, rel, text):
        path = self.root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)

    def scan_dir(self):
        report = self.root / "report.json"
        subprocess.run([GITLEAKS, "dir", str(self.root), "--config", str(CONFIG),
                        "--report-format", "json", "--report-path", str(report), "--redact"],
                       capture_output=True, text=True, check=False)
        return keys(findings(report), self.root)

    def test_confirmed_formats_suppressed_only_under_map(self):
        self.write(".map/confirmed.json",
                   f'{{"finalization_token": "{T48}"}}\n{{"finding_key": "{T64}"}}\n')
        self.write("outside/samefield.json",
                   f'{{"finalization_token": "{T48}"}}\n{{"finding_key": "{T64}"}}\n')
        found = self.scan_dir()
        self.assertNotIn((".map/confirmed.json", "generic-api-key"), found)
        # The same confirmed formats outside .map/ are still reported (path precision).
        self.assertIn(("outside/samefield.json", "generic-api-key"), found)

    def test_real_secrets_stay_visible_everywhere(self):
        self.write(".map/real.json", f'{{"api_key": "{REAL}"}}\n')
        self.write(".map/aws.txt", f"aws_access_key_id = {AWS}\n")
        self.write("outside/real.json", f'{{"api_key": "{REAL}"}}\n')
        found = self.scan_dir()
        self.assertIn((".map/real.json", "generic-api-key"), found)
        self.assertIn((".map/aws.txt", "aws-access-token"), found)  # other rules unaffected
        self.assertIn(("outside/real.json", "generic-api-key"), found)

    def test_wrong_formats_and_field_names_stay_visible(self):
        self.write(".map/wronglen.json",
                   f'{{"finalization_token": "{T47}"}}\n{{"finalization_token": "{T65}"}}\n')
        self.write(".map/wrongfield.json", f'{{"finalization_token2": "{T48}"}}\n')
        found = self.scan_dir()
        self.assertIn((".map/wronglen.json", "generic-api-key"), found)
        self.assertIn((".map/wrongfield.json", "generic-api-key"), found)

    def test_adjacent_secret_on_same_line_is_not_suppressed(self):
        # The critical line-allowlist hazard: a real secret sharing a line with an allowed id.
        self.write(".map/sameline.json",
                   f'{{"finalization_token": "{T48}", "api_key": "{REAL}"}}\n')
        self.write(".map/minified.json",
                   f'{{"finalization_token":"{T48}","password":"{REAL}"}}\n')
        self.write(".map/multi.json",
                   f'{{"finalization_token":"{T48}","finding_key":"{T64}","api_key":"{REAL}"}}\n')
        found = self.scan_dir()
        for name in ("sameline.json", "minified.json", "multi.json"):
            self.assertIn((f".map/{name}", "generic-api-key"), found, name)

    def test_prose_mention_suppresses_nothing(self):
        self.write(".map/prose.txt", "The finalization_token field stores an internal id.\n")
        self.write(".map/real.json", f'{{"api_key": "{REAL}"}}\n')
        found = self.scan_dir()
        self.assertNotIn((".map/prose.txt", "generic-api-key"), found)
        self.assertIn((".map/real.json", "generic-api-key"), found)

    def staged_findings(self):
        report = self.root / "staged.json"
        env = dict(os.environ, GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull)
        subprocess.run([GIT, "init", "--quiet"], cwd=self.root, env=env, check=True)
        subprocess.run([GIT, "add", "-f", ".map"], cwd=self.root, env=env, check=True)
        subprocess.run([GIT, "add", "outside"], cwd=self.root, env=env, check=True)
        subprocess.run([GITLEAKS, "git", "--pre-commit", "--staged", "--config", str(CONFIG),
                        "--report-format", "json", "--report-path", str(report), "--redact"],
                       cwd=self.root, env=env, capture_output=True, text=True, check=False)
        return keys(findings(report), self.root)

    def test_force_staged_map_real_secret_is_detected(self):
        # .map/ is git-ignored, but git add -f can stage it; pre-commit must still see a real
        # secret there. The allowlist only suppresses the confirmed identifier formats.
        self.write(".map/leak.json", f'{{"api_key": "{REAL}"}}\n')
        self.write(".map/confirmed.json", f'{{"finalization_token": "{T48}"}}\n')
        found = self.staged_findings()
        self.assertIn((".map/leak.json", "generic-api-key"), found)
        self.assertNotIn((".map/confirmed.json", "generic-api-key"), found)

    def test_staged_samefield_outside_map_is_detected(self):
        self.write("outside/samefield.json", f'{{"finalization_token": "{T48}"}}\n')
        found = self.staged_findings()
        self.assertIn(("outside/samefield.json", "generic-api-key"), found)


if __name__ == "__main__":
    unittest.main()