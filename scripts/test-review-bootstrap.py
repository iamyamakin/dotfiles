#!/usr/bin/env python3
"""Regression checks without a Docker daemon, network or real user profile."""
import os
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]

# Follow Make's prerequisite graph without running bootstrap commands on the host.
makefile = (ROOT / 'Makefile').read_text()
prerequisites = {}
for line in makefile.splitlines():
    if line and not line.startswith(('\t', '#', '.')) and ':' in line and ':=' not in line:
        target, deps = line.split(':', 1)
        prerequisites[target.strip()] = deps.split()


def dependencies(target):
    result = set(prerequisites.get(target, []))
    for dependency in tuple(result):
        result.update(dependencies(dependency))
    return result


assert 'poetry-install' in dependencies('personal-install')
assert 'poetry-install-dependencies' in dependencies('collections-install')
print('PASS: personal-install bootstraps Poetry before collection/playbook commands')


def run(*args, **kwargs):
    return subprocess.run(args, text=True, check=True, **kwargs)


with tempfile.TemporaryDirectory() as tmp:
    base = Path(tmp)
    profile = base / 'profile'
    first = 'eval "$(/opt/homebrew/bin/brew shellenv)"'
    other = 'eval "$(/custom/brew/bin/brew shellenv)"'
    foreign = '# keep this shellenv)"'
    initial = '\n'.join([first, other, foreign, 'export HOMEBREW_NO_ANALYTICS=1',
                         'export HOMEBREW_NO_ANALYTICS=10', 'echo local']) + '\n'
    profile.write_text(initial)
    backup = Path(str(profile) + '.dotfiles-bak')
    backup.write_text('operator backup')
    run('bash', str(ROOT / 'scripts/remove-shellenv.sh'), str(profile), '/opt/homebrew/bin/brew')
    assert profile.read_text() == initial.replace(first + '\n', '')
    assert backup.read_text() == 'operator backup'
    run('bash', str(ROOT / 'scripts/remove-shellenv.sh'), str(profile), '/custom/brew/bin/brew')
    assert profile.read_text() == '\n'.join([foreign, 'export HOMEBREW_NO_ANALYTICS=10', 'echo local']) + '\n'
    before = profile.read_bytes()
    run('bash', str(ROOT / 'scripts/remove-shellenv.sh'), str(profile), '/missing/bin/brew')
    assert before == profile.read_bytes()
    profile.write_text(first + '\n')
    run('bash', str(ROOT / 'scripts/remove-shellenv.sh'), str(profile), '/opt/homebrew/bin/brew')
    assert profile.read_text() == ''
    print('PASS: exact shellenv removal, two prefixes, foreign lines/backups, idempotency')

    log = base / 'docker.log'
    docker = base / 'docker'
    # Model a shared daemon: remove only resources selected by the project label.
    state = base / 'resources'
    state.write_text('owned-container\nforeign-container\nowned-image\nforeign-image\nnetwork\ncache\n')
    docker.write_text('''#!/usr/bin/env python3
import os, sys
from pathlib import Path
args = sys.argv[1:]
with open(os.environ['DOCKER_TEST_LOG'], 'a') as f: f.write(' '.join(args) + '\\n')
assert args in [
 ['container', 'prune', '-f', '--filter', 'label=io.dotfiles.parity=true'],
 ['image', 'prune', '-af', '--filter', 'label=io.dotfiles.parity=true']
], args
p = Path(os.environ['DOCKER_TEST_STATE'])
kind = 'owned-container' if args[0] == 'container' else 'owned-image'
p.write_text(''.join(line + '\\n' for line in p.read_text().splitlines() if line != kind))
''')
    docker.chmod(0o755)
    env = dict(os.environ, SHELL='/bin/zsh', DOCKER_TEST_LOG=str(log), DOCKER_TEST_STATE=str(state))
    run('make', '-s', 'ubuntu-clean', 'DOCKER=' + str(docker), cwd=ROOT, env=env)
    assert state.read_text().splitlines() == ['foreign-container', 'foreign-image', 'network', 'cache']
    recipe = run('make', '-n', 'ubuntu-check', cwd=ROOT, env=env, capture_output=True).stdout
    assert 'build --label io.dotfiles.parity=true' in recipe
    assert 'run --rm --label io.dotfiles.parity=true' in recipe
    print('PASS: parity cleanup selects labeled containers/images and preserves shared state')

    for goals, inherited, expected in [
        (['ubuntu-check-fast'], 'false', 'true'),
        (['ubuntu-check', 'MINIMAL=false'], 'true', 'false'),
    ]:
        preview = run('make', '-n', *goals, cwd=ROOT, env=dict(env, MINIMAL=inherited),
                      capture_output=True).stdout
        assert '-e MINIMAL=' + expected in preview, preview
    print('PASS: fast and full parity commands override inherited MINIMAL')

    # Execute the production retry block only, with failed curl and no-op sleep.
    harness = (ROOT / 'scripts/container-parity.sh').read_text()
    start = harness.index('if ! [ -x "$BREW_PREFIX/bin/brew" ]; then')
    end = harness.index('eval "$("$BREW_PREFIX/bin/brew" shellenv)"', start)
    block = harness[start:end]
    curl = base / 'curl'
    curl.write_text('#!/bin/sh\necho attempt >> "$RETRY_LOG"\nexit 22\n')
    curl.chmod(0o755)
    sleep = base / 'sleep'
    sleep.write_text('#!/bin/sh\nexit 0\n')
    sleep.chmod(0o755)
    retrylog = base / 'retry.log'
    # The retry block now delegates to the pinned installer, which needs REPO.
    env = dict(os.environ, PATH=str(base) + os.pathsep + os.environ['PATH'],
               RETRY_LOG=str(retrylog), REPO=str(ROOT))
    result = subprocess.run(['bash', '-c', 'set -eu\nBREW_PREFIX="$1/missing"\nART="$1"\nbrew_healthy() { return 1; }\n' + block,
                             'test', str(base)], env=env, capture_output=True, text=True)
    assert result.returncode == 1, result
    assert len(retrylog.read_text().splitlines()) == 3
    assert 'after 3 attempts' in result.stderr
    print('PASS: failed Homebrew curl retries three times and fails closed')

# The installer is pinned to a full commit SHA with per-script checksums verified before
# execution; the container reuses the same path instead of downloading from a moving ref.
installer_script = (ROOT / 'scripts/homebrew-installer.sh').read_text()
assert re.search(r'^INSTALL_REF=[0-9a-f]{40}$', installer_script, re.MULTILINE)
assert re.search(r'^INSTALL_SHA256=[0-9a-f]{64}$', installer_script, re.MULTILINE)
assert re.search(r'^UNINSTALL_SHA256=[0-9a-f]{64}$', installer_script, re.MULTILINE)
assert 'https://raw.githubusercontent.com/Homebrew/install/${INSTALL_REF}/${action}.sh' in installer_script
assert '/HEAD/' not in installer_script
assert installer_script.index('checksum mismatch') < installer_script.index('/bin/bash "$installer" "$@"')
assert '-O extglob -n' in installer_script
assert 'raw.githubusercontent.com' not in harness  # parity delegates to the pinned installer
print('PASS: Homebrew installer pinned by commit SHA and checksum before execution')

# The build context is fail-closed: deny all, allow only the provisioning set, then deny
# known local artifacts at any depth. Later rules win, so every allow must precede the
# nested denies. Bare `*.log`/`.DS_Store` would match only the context root.
dockerignore = [line.strip() for line in (ROOT / '.dockerignore').read_text().splitlines()
                if line.strip() and not line.strip().startswith('#')]
assert dockerignore[0] == '*'
allowed = ['!playbooks/', '!inventory/', '!roles/', '!scripts/',
           '!ansible.cfg', '!requirements.yml', '!poetry.lock']
denied = ['**/__pycache__/', '**/*.pyc', '**/.DS_Store', '**/*.log',
          '**/.ansible/', '**/.qwen/', '**/.map/', '**/.git/',
          'inventory/group_vars/personal.yaml']
for entry in allowed + denied:
    assert entry in dockerignore, entry
assert '!Makefile' not in dockerignore  # the image runs the bash harness, not make
for deny in denied:
    assert all(dockerignore.index(allow) < dockerignore.index(deny) for allow in allowed)
print('PASS: dockerignore allowlist, nested denies and rule order')

# SEC-014: the dangerous plain-sync branch is gone. No role task may invoke the
# ansible.posix.synchronize module (a comment may still name it), and sync_tree.yaml must
# deploy through ownership unconditionally (no sync_owned opt-in).
for role_file in (ROOT / 'roles').rglob('*.yaml'):
    assert 'ansible.posix.synchronize:' not in role_file.read_text(), role_file
sync_tree = (ROOT / 'roles/xdg/tasks/sync_tree.yaml').read_text()
assert 'sync_owned' not in sync_tree
assert 'ownership_action: sync' in sync_tree
print('PASS: no ansible.posix.synchronize in roles; sync_tree is ownership-only')

kitty = (ROOT / 'roles/kitty/files/kitty.conf').read_text()
policy = next(line.split()[1:] for line in kitty.splitlines() if line.startswith('clipboard_control '))
assert set(policy) == {'write-clipboard', 'write-primary', 'read-clipboard-ask', 'read-primary-ask'}
print('PASS: Kitty allows clipboard writes and prompts for both read selections')
