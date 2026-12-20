#!/usr/bin/env python3
"""Run bootstrap entry points with a temporary HOME, mock Homebrew and no network."""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


def executable(path, body):
    path.write_text(body)
    path.chmod(0o700)


class BootstrapTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.home = self.root / "home"
        self.repo = self.root / "repo"
        self.bin = self.root / "bin"
        self.prefix = self.root / "usr/local"
        for path in (self.home, self.repo / "scripts", self.bin, self.prefix / "bin"):
            path.mkdir(parents=True)
        shutil.copy(ROOT / "Makefile", self.repo)
        for name in ("brew-casks.py", "brew-profile.py", "homebrew-installer.sh", "validate-xdg-roots.py"):
            shutil.copy(ROOT / "scripts" / name, self.repo / "scripts")
        self.log = self.root / "calls"
        self.log.touch()
        self.poetry = self.bin / "poetry"
        self.brew = self.prefix / "bin/brew"
        self.env = {
            "HOME": str(self.home), "SHELL": "/bin/bash",
            "PATH": f"{self.bin}:/usr/bin:/bin", "TMPDIR": str(self.root),
            "DOTFILES_ASSUME_YES": "1", "TEST_LOG": str(self.log),
            "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull,
        }
        self.fake("uname", 'case "$1" in -s) echo Darwin;; -m) echo x86_64;; *) exit 97;; esac')
        for name in ("sudo", "ansible-playbook", "ansible-galaxy", "xcode-select", "xcrun"):
            self.fake(name, 'exit 97')
        self.fake("curl", 'exit 22')
        self.fake("mkdir", 'exit 0')  # Log every mkdir, including attempts outside the test.
        self.fake("rm", 'if [ "$#" = 2 ] && [ "$1" = -f ]; then\n'
                  '    case "$2" in "$TMPDIR"/*) exec /bin/rm -f "$2";; esac\nfi\nexit 97')
        (self.bin / "python3").symlink_to(sys.executable)
        executable(self.poetry, '#!/bin/sh\necho "poetry $*" >> "$TEST_LOG"\nexit 0\n')

    def fake(self, name, shell):
        executable(self.bin / name, f'#!/bin/sh\necho "{name} $*" >> "$TEST_LOG"\n{shell}\n')

    def run_program(self, command, *, ok=True, stdin=None):
        result = subprocess.run(command, cwd=self.repo, env=self.env, input=stdin,
                                capture_output=True, text=True, timeout=20)
        self.assertEqual(result.returncode == 0, ok, result.stdout + result.stderr)
        return result

    def make(self, target, *options, ok=True, stdin=None):
        return self.run_program([
            "make", "-s", *options, target, f"HOMEBREW_PREFIX={self.prefix}",
            f"POETRY={self.poetry}",
        ], ok=ok, stdin=stdin)

    def stub_installer_checksum(self, action="uninstall"):
        # Orchestration tests stub the hash tool as they stub curl; the checksum gate
        # itself is covered by test_installer_verifies_checksum_before_execution.
        script = (self.repo / "scripts/homebrew-installer.sh").read_text()
        expected = re.search(rf"{action.upper()}_SHA256=([0-9a-f]{{64}})", script).group(1)
        self.fake("sha256sum", f'echo "{expected}  $1"')

    def test_download_or_upstream_failure_propagates(self):
        marker = self.root / "executed"
        for action in ("install", "uninstall"):
            command = ["bash", "scripts/homebrew-installer.sh", action]
            self.fake("curl", "exit 22")
            self.assertEqual(self.run_program(command, ok=False).returncode, 22)
            # Contract revision: integrity is verified before execution, so foreign
            # content is rejected by the checksum gate instead of running (old exit 19).
            self.fake("curl", f'printf "%s\\n" "touch {marker}; exit 19" > "$3"')
            result = self.run_program(command, ok=False)
            self.assertNotEqual(result.returncode, 19)
            self.assertIn("checksum", result.stderr)
            self.assertFalse(marker.exists())
            self.fake("curl", ': > "$3"')
            self.run_program(command, ok=False)
            self.assertFalse(marker.exists())

        self.fake("curl", "exit 22")
        self.make("brew-install", "-o", "xdg-dirs", ok=False)
        self.assertFalse((self.home / ".bash_profile").exists())
        executable(self.brew, "#!/bin/sh\nexit 0\n")
        for download in ("exit 22", 'printf "if then\\n" > "$3"'):
            self.fake("curl", download)
            self.log.write_text("")
            result = self.make("uninstall", ok=False)
            self.assertNotIn("Done", result.stdout)
            self.assertNotIn("poetry ", self.log.read_text())

    def test_installer_verifies_checksum_before_execution(self):
        script = (self.repo / "scripts/homebrew-installer.sh").read_text()
        hashes = dict(re.findall(r"(INSTALL|UNINSTALL)_SHA256=([0-9a-f]{64})", script))
        marker = self.root / "executed"
        for action in ("install", "uninstall"):
            other = "UNINSTALL" if action == "install" else "INSTALL"
            self.fake("curl", f'printf "%s\\n" "touch {marker}" > "$3"')
            # The other action's checksum must not authorize this script.
            self.fake("sha256sum", f'echo "{hashes[other]}  $1"')
            result = self.run_program(["bash", "scripts/homebrew-installer.sh", action], ok=False)
            self.assertIn("checksum", result.stderr)
            self.assertFalse(marker.exists())
            # A matching checksum passes the gate and the downloaded script executes.
            self.fake("sha256sum", f'echo "{hashes[action.upper()]}  $1"')
            self.run_program(["bash", "scripts/homebrew-installer.sh", action])
            self.assertTrue(marker.exists())
            marker.unlink()

    def test_poetry_requires_successful_pipx_and_executable(self):
        self.poetry.unlink()
        (self.prefix / "bin/python3.13").symlink_to(sys.executable)
        pipx = self.prefix / "bin/pipx"
        for status in (16, 0):
            with self.subTest(pipx_status=status):
                executable(pipx, f'#!/bin/sh\necho pipx >> "$TEST_LOG"\nexit {status}\n')
                result = self.make("poetry-install", "-o", "brew-install", ok=False)
                self.assertNotIn("Poetry installed", result.stdout)
                self.assertFalse(self.poetry.exists())
        self.assertEqual(self.log.read_text().splitlines().count("pipx"), 2)

    def test_xdg_creates_only_user_roots(self):
        self.make("xdg-dirs", "-o", "xcode-install")
        calls = self.log.read_text().splitlines()
        self.assertFalse(any(s.startswith("sudo ") for s in calls))
        mkdir_args = [p for s in calls if s.startswith("mkdir ") for p in s.split()[1:] if p != "-p"]
        self.assertCountEqual(mkdir_args, [str(self.home / p) for p in (
            ".local/bin", ".cache", ".config", ".local/share", ".local/lib", ".local/state",
        )])

    def test_xdg_respects_inherited_config_root(self):
        custom = self.root / "custom-config"
        self.env["XDG_CONFIG_HOME"] = str(custom)
        self.make("xdg-dirs", "-o", "xcode-install")
        args = [p for line in self.log.read_text().splitlines() if line.startswith("mkdir ")
                for p in line.split()[1:]]
        self.assertIn(str(custom), args)
        self.assertNotIn(str(self.home / ".config"), args)

    def validate_roots(self, *roots, ok=True):
        return self.run_program(
            [sys.executable, "scripts/validate-xdg-roots.py", str(self.home), *map(str, roots)], ok=ok)

    def test_xdg_validator_rejects_system_roots_and_root_execution(self):
        for root in ("/etc", "/tmp", "/etc/new-root", "/tmp/new-root", self.home, self.root):
            with self.subTest(root=root):
                self.assertTrue(self.validate_roots(root, ok=False).stderr.strip())
        # Exercise the euid-0 refusal without elevating privileges.
        program = (
            "import os, runpy, sys\n"
            "os.geteuid = lambda: 0\n"
            f"sys.argv = ['validate-xdg-roots.py', {str(self.home)!r}, {str(self.home / '.config')!r}]\n"
            "runpy.run_path('scripts/validate-xdg-roots.py', run_name='__main__')\n"
        )
        result = self.run_program([sys.executable, "-c", program], ok=False)
        self.assertIn("root", result.stderr)

    def test_xdg_validator_accepts_user_roots_and_rejects_overlap(self):
        outside = self.root / "outside"
        outside.mkdir()
        self.validate_roots(self.home / ".config", outside, self.root / "missing" / "config")
        for roots in (
            (self.home / ".config", self.home / ".config"),
            (self.home / ".config", self.home / ".config" / "sub"),
            (outside, outside / "child"),
        ):
            with self.subTest(roots=roots):
                self.validate_roots(*roots, ok=False)
        self.validate_roots("relative/path", ok=False)

    def test_xdg_validator_validates_symlink_targets(self):
        elsewhere = self.root / "elsewhere"
        elsewhere.mkdir()
        link = self.root / "link"
        for target, ok in (("/etc", False), (self.home, False), (elsewhere, True)):
            link.symlink_to(target)
            with self.subTest(target=target):
                self.validate_roots(link, ok=ok)
            link.unlink()
        link.symlink_to(self.root / "missing-directory")
        self.validate_roots(link, ok=False)

    def test_xdg_bootstrap_preserves_existing_root_modes(self):
        (self.bin / "mkdir").unlink()  # Create real directories for this fixture.
        config = self.home / ".config"
        config.mkdir()
        config.chmod(0o750)
        self.make("xdg-dirs", "-o", "xcode-install")
        self.assertEqual(config.stat().st_mode & 0o777, 0o750)
        self.assertEqual((self.home / ".cache").stat().st_mode & 0o777, 0o700)
        bin_root = self.home / ".local/bin"
        self.assertEqual(bin_root.stat().st_mode & 0o777, 0o755)
        self.make("xdg-dirs", "-o", "xcode-install")
        self.assertEqual(config.stat().st_mode & 0o777, 0o750)
        self.assertEqual(bin_root.stat().st_mode & 0o777, 0o755)

    def test_fish_install_stops_before_system_preparation(self):
        self.env["SHELL"] = "/usr/local/bin/fish"
        for goal in ("brew-install", "personal-install", "install"):
            with self.subTest(goal=goal):
                self.log.write_text("")
                result = self.make(goal, "-j2", ok=False)
                self.assertIn("requires Bash or Zsh", result.stderr)
                self.assertFalse(any(line.startswith(("mkdir ", "xcode-select ", "poetry ", "curl "))
                                     for line in self.log.read_text().splitlines()))

    def test_poetry_directory_with_spaces(self):
        self.poetry = self.root / "tools with spaces" / "poetry"
        self.poetry.parent.mkdir()
        (self.prefix / "bin/python3.13").symlink_to(sys.executable)
        executable(self.prefix / "bin/pipx", '#!/bin/sh\ntouch "$PIPX_BIN_DIR/poetry" && chmod +x "$PIPX_BIN_DIR/poetry"\n')
        self.make("poetry-install", "-o", "brew-install")
        self.assertTrue(os.access(self.poetry, os.X_OK))

    def test_legacy_shellenv_cleanup_names_the_profile_and_preserves_user_lines(self):
        profile = self.home / ".bashrc"
        command = f'eval "$({self.brew} shellenv)"'
        original = f'export BEFORE=1\n{command}\nexport AFTER=1\n'
        profile.write_text(original)
        result = self.run_program(["python3", "scripts/brew-profile.py", "uninstall", str(self.brew)])
        self.assertIn(str(profile), result.stderr)
        self.assertIn(command, result.stderr)
        self.assertEqual(profile.read_text(), original)

    def test_uninstall_keeps_intel_prefix_and_restores_original_shell_profile(self):
        executable(self.brew, "#!/bin/sh\nexit 0\n")
        self.fake("curl", 'printf \'echo "upstream $*" >> "$TEST_LOG"\\n\' > "$3"')
        self.stub_installer_checksum()
        foreign = self.prefix / "share/operator.txt"
        foreign.parent.mkdir()
        foreign.write_text("unrelated Intel prefix content")
        original = self.home / ".bash_profile"
        original.write_bytes(b"export BEFORE=1")
        other = self.home / ".zprofile"
        other.write_text("export UNRELATED=1\n")
        self.make("brew-install", "-o", "xdg-dirs")
        self.assertIn(str(self.brew).encode(), original.read_bytes())
        self.env["SHELL"] = "/bin/fish"
        self.make("uninstall")
        self.assertEqual(original.read_bytes(), b"export BEFORE=1")
        self.assertEqual(other.read_text(), "export UNRELATED=1\n")
        self.assertEqual(foreign.read_text(), "unrelated Intel prefix content")
        calls = self.log.read_text()
        self.assertIn(f"upstream --force --path {self.prefix}\n", calls)
        self.assertNotIn("sudo ", calls)

    def test_make_dispatches_casks_with_inventory_and_foreground_stdin(self):
        # Execute the real helper even on a Linux test runner. Ansible and brew are stubbed.
        executable(self.poetry, f"""#!{sys.executable}
import runpy, sys
from unittest.mock import patch
if sys.argv[1:3] == ['run', 'python']:
    sys.argv = sys.argv[3:]
    with patch('platform.system', return_value='Darwin'):
        runpy.run_path(sys.argv[0], run_name='__main__')
elif sys.argv[1:3] == ['run', 'ansible-playbook']:
    assert 'brew_casks_from_terminal=true' in sys.argv
else:
    sys.exit(97)
""")
        inventory = {"brew_has_casks": True, "brew_packages": {
            "casks": ["operator/already/present", "operator/tap/missing"],
        }}
        self.fake("ansible-inventory", f"test \"$*\" = '--host localhost' || exit 96\necho '{json.dumps(inventory)}'")
        executable(self.brew, '''#!/bin/sh
if [ "$*" = 'list --cask -1' ]; then echo present; exit 0; fi
read -r word
echo "brew $* stdin=$word" >> "$TEST_LOG"
''')
        self.make("personal-install", "-o", "xcode-install", "-o", "collections-install", stdin="from-terminal\n")
        self.fake("curl", 'printf "exit 0\\n" > "$3"')
        self.stub_installer_checksum()
        self.make("uninstall", stdin="from-terminal\n")
        calls = self.log.read_text()
        self.assertIn("brew install --cask --adopt operator/tap/missing stdin=from-terminal\n", calls)
        self.assertIn("brew uninstall --cask operator/already/present stdin=from-terminal\n", calls)
        role = (ROOT / "roles/brew/tasks/main.yaml").read_text()
        self.assertNotIn("sudo_password:", role)
        self.assertNotIn("ansible_become_password", role)

    def test_cask_removal_skips_when_homebrew_already_absent(self):
        inventory = {"brew_has_casks": True, "brew_packages": {"casks": ["operator/tap/app"]}}
        self.fake("ansible-inventory", f"echo '{json.dumps(inventory)}'")
        missing = self.prefix / "bin" / "brew"  # Never created: Homebrew is already gone.
        program = (
            "import runpy, sys\n"
            "from unittest.mock import patch\n"
            "sys.argv = ['brew-casks.py', 'absent', sys.argv[1]]\n"
            "with patch('platform.system', return_value='Darwin'):\n"
            "    runpy.run_path('scripts/brew-casks.py', run_name='__main__')\n"
        )
        self.run_program([sys.executable, "-c", program, str(missing)])
        self.assertEqual(self.log.read_text(), "")

    @unittest.skipUnless(shutil.which("gitleaks") and shutil.which("lefthook"), "gitleaks and lefthook required")
    def test_gitleaks_hook_reads_staged_changes(self):
        for name in ("lefthook", "gitleaks"):
            (self.bin / name).symlink_to(shutil.which(name))
        self.run_program(["git", "init", "--quiet"])
        shutil.copy(ROOT / "lefthook.yaml", self.repo)
        # A synthetic rule lets the hook detect a harmless, deterministic marker.
        (self.repo / ".gitleaks.toml").write_text(
            '[[rules]]\nid="fixture-marker"\ndescription="test fixture"\nregex="STAGED_FIXTURE_MARKER"\n'
        )
        fixture = self.repo / "file.txt"
        fixture.write_text("ordinary content\n")
        self.run_program(["git", "add", "file.txt"])
        marker = self.repo / "marker.txt"
        marker.write_text("STAGED_FIXTURE_MARKER\n")
        hook = ["lefthook", "run", "pre-commit", "--command", "gitleaks"]
        self.run_program(hook)
        self.run_program(["git", "add", marker.name])
        self.run_program(hook, ok=False)


if __name__ == "__main__":
    unittest.main()
