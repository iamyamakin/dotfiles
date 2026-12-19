#!/usr/bin/env python3
"""Exercise screenshots in a temporary HOME and preference restoration with a fake store."""
import json
import os
from pathlib import Path
import shutil
import sys
import subprocess
import tempfile

repo = Path(__file__).resolve().parent.parent
ansible = shutil.which('ansible-playbook')
if not ansible:
    raise SystemExit('ansible-playbook is required')
interpreter = Path(ansible).read_text().splitlines()[0].removeprefix('#!')
# YAML is already an Ansible dependency; use its interpreter instead of installing anything.
source = subprocess.check_output([
    interpreter, '-c',
    'import json,sys,yaml; print(json.dumps(yaml.safe_load(open(sys.argv[1]))))',
    str(repo / 'roles/osx/tasks/main.yaml'),
], text=True)
tasks = [task for task in json.loads(source)
         if 'screenshots directory' in task['name'].lower()]
assert len(tasks) == 4, 'Update this test when screenshots filesystem tasks change'
for task in tasks:
    if 'ansible.builtin.include_tasks' in task:
        task['ansible.builtin.include_tasks'] = str(repo / 'roles/xdg/tasks/ownership.yaml')
with tempfile.TemporaryDirectory(prefix='dotfiles-screenshots-test-') as temp:
    root = Path(temp)
    if sys.platform == 'darwin':
        harness = root / 'main.swift'
        harness.write_text((repo / 'roles/osx/files/preferences.swift').read_text() + '\n'
                           + (repo / 'scripts/test-osx-preferences.swift').read_text())
        subprocess.run(['swift', '-module-cache-path', str(root / 'swiftcache'), '-D', 'PREFERENCE_TEST',
                        str(harness), str(root)], check=True)
    home = root / 'home'
    home.mkdir()
    existing = home / 'existing'
    existing.mkdir()
    fresh = home / 'fresh'
    populated = home / 'populated'
    play_tasks = []
    taskfile = root / 'screenshots.json'
    taskfile.write_text(json.dumps(tasks))
    for directory in (existing, fresh, populated):
        for state in ('present', 'absent'):
            if directory == populated and state == 'absent':
                play_tasks.append({'name': 'Write user screenshot in temporary directory',
                                   'ansible.builtin.copy': {
                                       'dest': str(directory / 'user.png'), 'content': 'user data',
                                       'mode': '0600'}})
            play_tasks.append({'name': state + ' ' + directory.name,
                               'ansible.builtin.include_tasks': str(taskfile),
                               'vars': {'desired_state': state,
                                        'osx_screenshots_dir': str(directory)}})
    playbook = root / 'play.json'
    playbook.write_text(json.dumps([{
        'name': 'Isolated screenshots provenance regression', 'hosts': 'localhost',
        'connection': 'local', 'gather_facts': False,
        'vars': {'ansible_facts': {'env': {'HOME': str(home)},
                                  'python': {'executable': interpreter}},
                 'ansible_python_interpreter': interpreter,
                 'role_path': str(repo / 'roles/osx')},
        'tasks': play_tasks,
    }]))
    env = os.environ | {'ANSIBLE_LOCAL_TEMP': str(root / 'controller-tmp'),
                        'ANSIBLE_REMOTE_TEMP': str(root / 'remote-tmp')}
    result = subprocess.run([ansible, '-i', 'localhost,', str(playbook)],
                            env=env, text=True, capture_output=True)
    assert result.returncode == 0, result.stdout + result.stderr
    assert existing.is_dir(), 'Preexisting empty screenshots directory was deleted'
    assert not fresh.exists(), 'Owned empty directory was not removed'
    assert (populated / 'user.png').read_text() == 'user data'
    print('screenshots filesystem tasks: preexisting empty and populated retained; owned empty removed')
