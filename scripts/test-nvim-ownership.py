#!/usr/bin/env python3
"""Execute nvim deployment tasks in a temporary HOME with a fake plugin installer."""
import json
import os
from pathlib import Path
import subprocess
import shutil
import tempfile

REPO = Path(__file__).resolve().parent.parent
# Match Ansible's installed runtime; system Python may be too new for its modules.
ansible = shutil.which("ansible-playbook")
if not ansible:
    raise SystemExit("ansible-playbook is required")
interpreter = Path(ansible).read_text().splitlines()[0].removeprefix("#!")
with tempfile.TemporaryDirectory(prefix="dotfiles-nvim-ownership-") as temporary:
    root = Path(temporary)
    home = root / "home"
    home.mkdir()
    config = home / ".config"
    data = home / ".local/share"
    cache = home / ".cache"
    state = home / ".local/state"
    for directory in (config, data, cache, state):
        directory.mkdir(parents=True, exist_ok=True)
    local = config / "nvim/after/plugin/local.lua"
    original = config / "nvim/init.lua"
    # Existing data/cache must survive. Newly generated nvim state/cache is owned.
    existing_paths = (data / "nvim", cache / "tree-sitter")
    for directory in existing_paths:
        directory.mkdir()
        (directory / "user-data").write_text("preexisting")
    brew = root / "brew"
    (brew / "bin").mkdir(parents=True)
    installer = brew / "bin/nvim"
    installer.write_text('''#!/bin/sh
set -eu
[ "$1" = --headless ]
for directory in "$XDG_DATA_HOME/nvim" "$XDG_STATE_HOME/nvim" "$XDG_CACHE_HOME/nvim" "$XDG_CACHE_HOME/tree-sitter"; do
  mkdir -p "$directory"
  printf generated > "$directory/generated"
done
''')
    installer.chmod(0o700)
    variables = {
        "ansible_facts": {"env": {"HOME": str(home)}, "python": {"executable": interpreter}},
        "ansible_python_interpreter": interpreter,
        "role_path": str(REPO / "roles/nvim"),
        "brew_prefix": str(brew), "xdg_config_home": str(config),
        "xdg_data_home": str(data), "xdg_cache_home": str(cache), "xdg_state_home": str(state),
    }

    def run_role(*states, check=False):
        tasks = [{"name": "Test nvim " + desired_state,
                  "ansible.builtin.include_tasks": str(REPO / "roles/nvim/tasks/main.yaml"),
                  "vars": {"desired_state": desired_state}} for desired_state in states]
        playbook = root / "test.json"
        playbook.write_text(json.dumps([{
            "name": "Temporary nvim ownership regression", "hosts": "localhost", "connection": "local",
            "gather_facts": False, "vars": variables, "tasks": tasks,
            "environment": {"XDG_DATA_HOME": str(data), "XDG_CACHE_HOME": str(cache),
                            "XDG_CONFIG_HOME": str(config), "XDG_STATE_HOME": str(state)},
        }]))
        command = ["ansible-playbook", "-i", "localhost,", str(playbook)]
        if check:
            command.append("--check")
        result = subprocess.run(command,
                                env=os.environ | {"ANSIBLE_LOCAL_TEMP": str(root / "controller-tmp"),
                                                  "ANSIBLE_REMOTE_TEMP": str(root / "remote-tmp")},
                                text=True, capture_output=True)
        assert result.returncode == 0, result.stdout + result.stderr
        return result.stdout

    source = REPO / "roles/nvim/files/nvim.d"
    tree = config / "nvim"
    lock = tree / "lazy-lock.json"
    helper = [interpreter, str(REPO / "scripts/deployment-ownership.py")]
    records = home / ".dotfiles-ownership"
    sync = [*helper, "sync", records, tree, "--source", source, "--exclude", lock.name, "--exclude", "spell/"]

    # The old role could record a user-created root between capture-dir and record-dir.
    for tree_already_unsynced in (False, True):
        subprocess.run([*helper, "capture-dir", records, tree], check=True)
        tree.mkdir()
        user_root = tree.stat()
        subprocess.run(sync, check=True)
        subprocess.run([*helper, "seed-file", records, lock, "--source", source / lock.name], check=True)
        subprocess.run([*helper, "record-dir", records, tree], check=True)
        if tree_already_unsynced:
            # An interrupted old uninstall retired the tree before restoring the lockfile.
            subprocess.run([*helper, "unsync", records, tree], check=True)
        for _ in range(2):
            run_role("absent")
            assert tree.is_dir() and os.path.samestat(tree.stat(), user_root), "uninstall removed the user's root"
            assert not list(tree.iterdir()) and not records.exists()
        tree.rmdir()

    # A blocked mkdir leaves the real initial tree plan on disk, without any root identity.
    config.rmdir()
    config.touch()
    failure = subprocess.run(sync, capture_output=True, text=True)
    assert failure.returncode and "Cannot deploy a file under" in failure.stderr, failure.stderr
    config.unlink()
    config.mkdir()
    journal, = records.glob("*.json")
    before = journal.read_bytes()
    assert json.loads(before)["directories"] == {}
    preview = run_role("present", check=True)
    assert "changed=2 " in preview, preview  # Tree creation and the separately tracked lockfile.
    assert not tree.exists() and not (cache / "nvim").exists()
    assert list(records.iterdir()) == [journal] and journal.read_bytes() == before
    run_role("present")
    assert lock.read_bytes() == (source / lock.name).read_bytes()
    assert (cache / "nvim/generated").exists()
    addition = tree / "notes.txt"
    addition.write_text("mine")
    run_role("absent")
    assert addition.read_text() == "mine"
    # A reinstall sees this verified, installer-created root as already present.
    run_role("present", "absent")
    assert addition.read_text() == "mine"
    addition.unlink()
    run_role("absent")
    assert not tree.exists() and not records.exists()

    # An older installation stopped after seeding, before confirming the directory capture.
    subprocess.run([*helper, "capture-dir", records, tree], check=True)
    subprocess.run(sync, check=True)
    subprocess.run([*helper, "seed-file", records, lock, "--source", source / lock.name], check=True)
    run_role("absent")
    assert not tree.exists() and not records.exists()

    # Older uninstalls could also leave only an unconfirmed capture. Start with present.
    subprocess.run([*helper, "capture-dir", records, tree], check=True)
    tree.mkdir()
    user_root = tree.stat()
    run_role("present", "absent")
    assert tree.stat().st_ino == user_root.st_ino and not list(tree.iterdir())
    assert not records.exists()

    local.parent.mkdir(parents=True)
    local.write_text("-- local custom plugin\n")
    original.write_text("-- original init\n")
    run_role("present", "absent")
    assert original.read_text() == "-- original init\n"
    assert local.read_text() == "-- local custom plugin\n"
    for directory in existing_paths:
        assert (directory / "user-data").read_text() == "preexisting"
    assert not (cache / "nvim").exists()
    assert not (state / "nvim").exists()
    assert not lock.exists()

    # Resume from the actual tree journal at the boundary before the first lockfile seed.
    subprocess.run([*helper, "capture-dir", records, str(tree)], check=True)
    subprocess.run(sync, check=True)
    saved = root / "interrupted"
    tree.rename(saved)
    for check in (True, False):
        run_role("present", check=check)
        assert not tree.exists()
        assert not (cache / "nvim").exists()
    saved.rename(tree)
    run_role("present")
    seed = lock.read_bytes()
    assert seed == (source / "lazy-lock.json").read_bytes()
    assert (cache / "nvim/generated").exists()
    (config / "nvim").rename(root / "moved")
    shutil.copytree(root / "moved", config / "nvim")
    run_role("absent")
    assert lock.read_bytes() == seed
    assert original.read_bytes() == (root / "moved/init.lua").read_bytes()
    print("nvim tasks passed for interrupted installs, lockfile previews, and user-owned directories")
