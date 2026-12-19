#!/usr/bin/env python3
"""Regression checks without a Docker daemon, network or real user profile."""
import os
from pathlib import Path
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
    env = dict(os.environ, PATH=str(base) + os.pathsep + os.environ['PATH'], RETRY_LOG=str(retrylog))
    result = subprocess.run(['bash', '-c', 'set -eu\nBREW_PREFIX="$1/missing"\nART="$1"\nbrew_healthy() { return 1; }\n' + block,
                             'test', str(base)], env=env, capture_output=True, text=True)
    assert result.returncode == 1, result
    assert len(retrylog.read_text().splitlines()) == 3
    assert 'after 3 attempts' in result.stderr
    print('PASS: failed Homebrew curl retries three times and fails closed')

kitty = (ROOT / 'roles/kitty/files/kitty.conf').read_text()
policy = next(line.split()[1:] for line in kitty.splitlines() if line.startswith('clipboard_control '))
assert set(policy) == {'write-clipboard', 'write-primary', 'read-clipboard-ask', 'read-primary-ask'}
print('PASS: Kitty allows clipboard writes and prompts for both read selections')
