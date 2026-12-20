#!/usr/bin/env python3
"""Run the Git, Kitty, ripgrep and tmux roles against an isolated home and Git remote."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

REPO = Path(__file__).resolve().parent.parent


def run(*args, **kwargs):
    return subprocess.run(args, text=True, check=True, **kwargs)


def write(path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content)


def verify_roles(root):
    home = root / "home"
    config = home / ".config"
    data = home / ".local/share"
    original = config / "git/config"
    keep = (
        config / "git/allowed_signers",
        config / "git/config.100.backup",
        config / "kitty/themes/custom.conf",
        config / "tmux/local.conf",
        config / "ripgrep/local",
        data / "tmux/plugins/custom/plugin",
    )
    for path in (original, *keep):
        write(path, "local contents")
    bare = root / "tpm.git"
    run("git", "init", "--bare", "-q", "--initial-branch=main", str(bare))
    run("git", "-C", str(bare), "fast-import", "--quiet", input=(
        "commit refs/heads/main\ncommitter Example <t@example.invalid> 1 +0000\n"
        "data 4\nseed\nM 100644 inline tpm\ndata 4\nseed\n\ndone\n"
    ))
    # The tmux role pins tpm to a full SHA (tpm_version default); point it at this fixture's
    # own commit so the offline bare repo can satisfy the checkout.
    tpm_fixture_sha = subprocess.run(["git", "-C", str(bare), "rev-parse", "HEAD"],
                                     text=True, capture_output=True, check=True).stdout.strip()
    gitconfig = root / "fixture.gitconfig"
    run("git", "config", "--file", str(gitconfig), "url." + bare.as_uri() + ".insteadOf",
        "https://github.com/tmux-plugins/tpm.git")
    env = dict(os.environ, HOME=str(home), GIT_CONFIG_GLOBAL=str(gitconfig),
               GIT_CONFIG_NOSYSTEM="1", GIT_ALLOW_PROTOCOL="file",
               ANSIBLE_ROLES_PATH=str(REPO / "roles"), ANSIBLE_LOCAL_TEMP=str(root / "controller"),
               ANSIBLE_REMOTE_TEMP=str(root / "remote"), ANSIBLE_NOCOLOR="1")
    facts = {"env": {"HOME": str(home), "XDG_CONFIG_HOME": "", "XDG_DATA_HOME": ""},
             "python": {"executable": sys.executable}}
    roles = ["git", "kitty", "ripgrep", "tmux"]

    def deploy(desired_state, selected_roles=roles, check=False, **extra):
        variables = {"ansible_facts": facts, "ansible_python_interpreter": sys.executable,
                     "desired_state": desired_state, "tmux_tpm_version": tpm_fixture_sha, **extra}
        play = [{"name": "Isolated config role regression", "hosts": "localhost",
                 "connection": "local", "gather_facts": False, "vars": variables, "roles": selected_roles}]
        playbook = root / "test.json"
        playbook.write_text(json.dumps(play))
        options = ["--check"] if check else []
        proc = subprocess.run(["ansible-playbook", "-i", "localhost,", *options, str(playbook)],
                              cwd=REPO, env=env, text=True, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT)
        return proc

    def succeeds(*args):
        result = deploy(*args)
        assert result.returncode == 0, result.stdout

    # Failure in the last root must happen before the first creates any directory.
    bad_root = root / "file"
    bad_root.touch()
    result = deploy("present", ["xdg"], xdg_state_home=str(bad_root / "state"))
    assert result.returncode and "unusable directory component" in result.stdout, result.stdout
    assert not (home / ".local/bin").exists()

    # Seed the shared roots so the check-mode recap measures only the file deployment.
    # An existing root keeps its nonstandard permissions; only missing roots get modes.
    config_root = home / ".config"  # Already created by the local-content fixtures above.
    os.chmod(config_root, 0o750)
    succeeds("present", ["xdg"])
    assert config_root.stat().st_mode & 0o777 == 0o750
    assert (home / ".cache").stat().st_mode & 0o777 == 0o700
    assert (home / ".local/bin").stat().st_mode & 0o777 == 0o755
    result = deploy("present", ["xdg"])
    assert result.returncode == 0 and "changed=0 " in result.stdout, result.stdout

    def preview(state, expected, role="kitty"):
        result = deploy(state, [role], check=True)
        assert result.returncode == 0 and f"changed={expected} " in result.stdout, result.stdout

    preview("present", 1)
    preview("present", 1, "git")
    assert original.read_text() == "local contents"
    assert not (config / "kitty/kitty.conf").exists()
    assert not (home / ".dotfiles-ownership").exists()
    tpm = data / "tmux/plugins/tpm"
    run("git", "clone", "--quiet", bare.as_uri(), str(tpm), env=env)
    write(tpm / "custom", "preexisting checkout")
    succeeds("absent")
    assert (tpm / "custom").read_text() == "preexisting checkout"
    succeeds("present")
    preview("present", 0)
    preview("absent", 1)
    assert (tpm / "custom").read_text() == "preexisting checkout"
    assert original.read_text() != "local contents"
    assert (config / "kitty/themes/onedarkpro_onedark_dark.conf").exists()
    succeeds("absent")
    assert original.read_text() == "local contents"
    assert all(p.read_text() == "local contents" for p in keep)
    assert (tpm / "custom").read_text() == "preexisting checkout"
    assert not (config / "kitty/kitty.conf").exists()
    assert not (config / "git/ignore").exists()

    tpm.rename(root / "preexisting-checkout")
    succeeds("present", ["tmux"])
    assert (tpm / ".git").is_dir() and (tpm / "tpm").read_text() == "seed"
    succeeds("absent", ["tmux"])
    assert not tpm.exists() and keep[-1].exists()

    succeeds("present", ["tmux"])
    write(tpm / "custom", "local plugin changes")
    succeeds("present", ["tmux"])
    succeeds("absent", ["tmux"])
    assert (tpm / "custom").read_text() == "local plugin changes"


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="dotfiles-config-roles-") as temp:
        verify_roles(Path(temp))
    print("PASS: XDG validation, config restoration, and checkout ownership")
