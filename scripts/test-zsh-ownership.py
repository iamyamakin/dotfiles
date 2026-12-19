#!/usr/bin/env python3
"""Run only the zsh role against a temporary HOME; never change the login shell."""
import json
import sys
import os
from pathlib import Path
import subprocess
import shutil
import tempfile
repo = Path(__file__).resolve().parent.parent
# Match Ansible's installed runtime; system Python may be too new for its modules.
ansible = shutil.which("ansible-playbook")
if not ansible:
    raise SystemExit("ansible-playbook is required")
interpreter = Path(ansible).read_text().splitlines()[0].removeprefix("#!")
with tempfile.TemporaryDirectory(prefix='dotfiles-zsh-test-') as temp:
    root = Path(temp)
    home = root / 'home'
    home.mkdir()
    (home / '.zshenv').write_text('original A\n')
    foreign = home / '.zshenv.123.2026-01-01@01:02:03~'
    foreign.write_text('foreign backup\n')
    config = home / '.config'
    local = config / 'zsh' / 'zsh.d' / '99_local.zsh'
    local.parent.mkdir(parents=True)
    local.write_text('# local custom shell\n')
    # Exercise the exact planning helper with simulated account values; no chsh/sudo.
    record = home / 'shell-state/login-shell.json'
    helper = repo / 'roles/zsh/files/login-shell.py'
    def plan(action, current):
        return subprocess.check_output([sys.executable, str(helper), action, str(record),
                                        current, '/brew/zsh', '/bin/sh', str(root / 'brew')], text=True).strip()
    assert plan('present', '/bin/bash') == '/brew/zsh'
    assert plan('present', '/bin/bash') == '/brew/zsh'  # interrupted chsh
    plan('installed', '/bin/bash')
    assert not plan('present', '/brew/zsh')
    assert not plan('present', '/bin/sh')  # changed by user
    assert not plan('absent', '/bin/sh')
    assert plan('absent', '/brew/zsh') == '/bin/bash'
    plan('uninstalled', '/bin/bash')
    assert plan('absent', '/brew/zsh') == '/bin/sh'  # legacy machine

    variables = {
        'ansible_facts': {'env': {'HOME': str(home)}, 'python': {'executable': interpreter},
                          'user_shell': '/bin/sh', 'user_id': 'test'},
        'ansible_python_interpreter': interpreter,
        'brew_prefix': str(root / 'brew'),
        'zsh_bin': '/bin/sh',
        'xdg_bin_home': str(home / '.local/bin'), 'xdg_cache_home': str(home / '.cache'),
        'xdg_config_home': str(config), 'xdg_data_home': str(home / '.local/share'),
        'xdg_lib_home': str(home / '.local/lib'), 'xdg_state_home': str(home / '.local/state'),
        'xdg_config_dirs': '/etc/xdg', 'xdg_data_dirs': '/usr/local/share:/usr/share',
    }
    tasks = []
    for version in ['B', 'C']:
        tasks.append({'name': 'Install '+version, 'ansible.builtin.include_role': {'name': str(repo / 'roles/zsh')},
                      'vars': {'desired_state': 'present', 'zsh_exports': [{'name': 'TEST_VERSION', 'value': version}]}})
        if version == 'B':
            tasks.append({'name': 'Customize the deployed profile',
                          'ansible.builtin.lineinfile': {'path': str(config / 'zsh/.zprofile'),
                                                        'line': '# retain my local profile edit'}})
    # Model a Linux minimal install with neither prompt nor suggestions installed.
    brew_bin = root / 'brew/bin'
    brew_bin.mkdir(parents=True)
    brew = brew_bin / 'brew'
    brew.write_text("""#!/bin/sh
echo 'export HOMEBREW_PREFIX="$TEST_BREW"'
echo 'export PATH="$TEST_BREW/bin:$PATH"'
""")
    brew.chmod(0o700)
    probe = ('[[ "$RIPGREP_CONFIG_PATH" == "$XDG_CONFIG_HOME/ripgrep/ripgreprc" ]] && '
             '[[ "$path[1]" == "$XDG_BIN_HOME" ]] && '
             '[[ -n "${widgets[history-beginning-search-backward]}" ]] && '
             '[[ "$(bindkey \'^[k\')" == *history-beginning-search-backward ]]')
    probe_file = root / 'probe.zsh'
    probe_file.write_text(probe)
    tasks.append({'name': 'Open the minimal interactive shell',
                  'ansible.builtin.command': {'argv': ['env', '-i', 'HOME='+str(home),
                    'PATH=/usr/bin:/bin', 'TERM=xterm', 'TEST_BREW='+str(brew_bin.parent),
                    shutil.which('zsh'), '-d', '-li', str(probe_file)]},
                  'register': 'shell_probe', 'changed_when': False,
                  'failed_when': 'shell_probe.rc != 0 or shell_probe.stderr | length > 0'})
    tasks.append({'name': 'Uninstall test only', 'ansible.builtin.include_role': {'name': str(repo / 'roles/zsh')},
                  'vars': {'desired_state': 'absent'}})
    play = [{'name': 'Isolated zsh ownership regression', 'hosts': 'localhost', 'connection': 'local',
             'gather_facts': False, 'vars': variables, 'tasks': tasks}]
    playbook = root / 'play.json'
    playbook.write_text(json.dumps(play))
    env = os.environ | {'ANSIBLE_LOCAL_TEMP': str(root/'controller-tmp'), 'ANSIBLE_REMOTE_TEMP': str(root/'remote-tmp'),
                        'ANSIBLE_ROLES_PATH': str(repo / 'roles')}
    result = subprocess.run(['ansible-playbook', '-i', 'localhost,', str(playbook), '--skip-tags', 'become'],
                            env=env, text=True, capture_output=True)
    if result.returncode:
        print(result.stdout)
        print(result.stderr)
    assert result.returncode == 0
    assert (home/'.zshenv').read_text() == 'original A\n'
    assert '# retain my local profile edit' in (config / 'zsh/.zprofile').read_text()
    assert foreign.read_text() == 'foreign backup\n'
    assert local.read_text() == '# local custom shell\n'
    print('zsh actual role A -> B -> C -> absent: original A, foreign backup and local snippet preserved')
