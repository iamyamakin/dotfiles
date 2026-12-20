#!/usr/bin/env python3
"""Behavioral regression for the fail-closed lazy.nvim bootstrap (SEC-004).

Runs utils/bootstrap.lua's ensure() in headless Neovim against temporary XDG roots, isolated
from the live config and from plugin loading. Proves: a fresh bootstrap lands on the lockfile
commit; a missing/invalid lockfile, a bad pin, a failed fetch, a partial/corrupted checkout and
a dirty worktree all fail closed before any lazy.nvim code runs; an existing clean pinned
checkout is accepted without modification. Network tests skip when GitHub is unreachable.
"""
import atexit
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
BOOTSTRAP = ROOT / "roles/nvim/files/nvim.d/lua/utils/bootstrap.lua"
LOCKFILE = ROOT / "roles/nvim/files/nvim.d/lazy-lock.json"
NVIM = shutil.which("nvim")
GIT = shutil.which("git")
REPO_URL = "https://github.com/folke/lazy.nvim.git"


def network_available():
    if not GIT:
        return False
    try:
        proc = subprocess.run([GIT, "ls-remote", "--heads", REPO_URL, "main"],
                              capture_output=True, text=True, timeout=30)
        return proc.returncode == 0
    except (subprocess.TimeoutExpired, OSError):
        return False


NETWORK = network_available()
PIN = __import__("json").loads(LOCKFILE.read_text())["lazy.nvim"]["commit"]

# A single pinned clone shared by the existing-checkout cases, kept outside per-test temp dirs.
_CLONE_DIR = Path(tempfile.mkdtemp(prefix="nvim-bootstrap-clone-"))
atexit.register(shutil.rmtree, _CLONE_DIR, ignore_errors=True)
_PINNED_CLONE = _CLONE_DIR / "lazy.nvim"


@unittest.skipUnless(NVIM and GIT, "nvim and git are required")
class NvimBootstrapTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name).resolve()
        self.config = self.base / "config" / "nvim"
        self.data = self.base / "data" / "nvim"
        self.config.mkdir(parents=True)
        self.data.mkdir(parents=True)
        self.lazypath = self.data / "lazy" / "lazy.nvim"

    def env(self):
        return dict(os.environ,
                    XDG_CONFIG_HOME=str(self.base / "config"),
                    XDG_DATA_HOME=str(self.base / "data"),
                    XDG_STATE_HOME=str(self.base / "state"),
                    XDG_CACHE_HOME=str(self.base / "cache"),
                    GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull,
                    GIT_TERMINAL_PROMPT="0")

    def run_bootstrap(self):
        snippet = (
            f"local b = dofile({str(BOOTSTRAP)!r})\n"
            "local p = b.ensure()\n"
            "print('LAZYPATH=' .. p)\n"
        )
        script = self.base / "run.lua"
        script.write_text(snippet)
        proc = subprocess.run([NVIM, "--headless", "-u", "NONE", "-l", str(script)],
                              env=self.env(), capture_output=True, text=True, timeout=180)
        return proc

    def write_lock(self, commit=None, omit_entry=False):
        import json
        lock = json.loads(LOCKFILE.read_text())
        if omit_entry:
            lock.pop("lazy.nvim", None)
        elif commit is not None:
            lock["lazy.nvim"]["commit"] = commit
        (self.config / "lazy-lock.json").write_text(__import__("json").dumps(lock))

    def seed_checkout(self):
        # Clone once at the pin and copy into this case's data dir (avoids repeated network).
        if not (_PINNED_CLONE / ".git").exists():
            subprocess.run([GIT, "clone", "--filter=blob:none", REPO_URL, str(_PINNED_CLONE)],
                           env=self.env(), capture_output=True, text=True, timeout=180, check=True)
            subprocess.run([GIT, "-C", str(_PINNED_CLONE), "fetch", "origin", PIN],
                           env=self.env(), capture_output=True, text=True, timeout=120, check=True)
            subprocess.run([GIT, "-C", str(_PINNED_CLONE), "checkout", "--detach", PIN],
                           env=self.env(), capture_output=True, text=True, timeout=60, check=True)
        shutil.copytree(_PINNED_CLONE, self.lazypath)

    def head(self):
        return subprocess.run([GIT, "-C", str(self.lazypath), "rev-parse", "HEAD"],
                              capture_output=True, text=True).stdout.strip()

    def assert_failed(self, proc, fragment):
        self.assertNotEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertIn(fragment, proc.stderr)
        self.assertNotIn("LAZYPATH=", proc.stdout)

    def test_missing_lockfile_fails_closed(self):
        self.assert_failed(self.run_bootstrap(), "missing lockfile")

    def test_missing_entry_fails_closed(self):
        self.write_lock(omit_entry=True)
        self.assert_failed(self.run_bootstrap(), "missing lazy.nvim entry")

    def test_short_sha_fails_closed(self):
        self.write_lock(commit=PIN[:12])
        self.assert_failed(self.run_bootstrap(), "full 40-hex SHA")

    def test_non_hex_sha_fails_closed(self):
        self.write_lock(commit="z" * 40)
        self.assert_failed(self.run_bootstrap(), "full 40-hex SHA")

    def test_partial_checkout_fails_closed(self):
        self.write_lock()
        self.lazypath.mkdir(parents=True)  # exists but is not a git repo
        (self.lazypath / "garbage").write_text("not a checkout")
        self.assert_failed(self.run_bootstrap(), "invalid checkout")

    @unittest.skipUnless(NETWORK, "GitHub unreachable")
    def test_fresh_bootstrap_lands_on_pin(self):
        self.write_lock()
        proc = self.run_bootstrap()
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertIn("LAZYPATH=", proc.stdout)
        self.assertEqual(self.head(), PIN)
        status = subprocess.run([GIT, "-C", str(self.lazypath), "status", "--porcelain"],
                                capture_output=True, text=True).stdout
        self.assertEqual(status.strip(), "")

    @unittest.skipUnless(NETWORK, "GitHub unreachable")
    def test_unreachable_pin_fails_closed(self):
        self.write_lock(commit="0" * 40)  # valid format, nonexistent commit
        self.assert_failed(self.run_bootstrap(), "cannot fetch pinned commit")

    @unittest.skipUnless(NETWORK, "GitHub unreachable")
    def test_existing_clean_pinned_checkout_accepted(self):
        self.write_lock()
        self.seed_checkout()
        proc = self.run_bootstrap()
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertEqual(self.head(), PIN)

    @unittest.skipUnless(NETWORK, "GitHub unreachable")
    def test_modified_tracked_file_fails_closed(self):
        self.write_lock()
        self.seed_checkout()
        tracked = self.lazypath / "lua" / "lazy" / "init.lua"
        tracked.write_text(tracked.read_text() + "\n-- injected change\n")
        self.assert_failed(self.run_bootstrap(), "is modified")
        self.assertIn("-- injected change", tracked.read_text())  # not reset away

    @unittest.skipUnless(NETWORK, "GitHub unreachable")
    def test_untracked_executable_fails_closed(self):
        self.write_lock()
        self.seed_checkout()
        rogue = self.lazypath / "rogue.lua"
        rogue.write_text("-- untracked addition\n")
        rogue.chmod(0o755)
        self.assert_failed(self.run_bootstrap(), "is modified")
        self.assertTrue(rogue.exists())  # not cleaned away


if __name__ == "__main__":
    unittest.main()