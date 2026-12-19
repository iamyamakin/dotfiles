"""Remember the original account shell before Ansible switches it."""
import json
import os
from pathlib import Path
import sys
import tempfile


def save(record, state):
    record.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode='w', dir=record.parent, delete=False) as scratch:
        json.dump(state, scratch)
    os.replace(scratch.name, record)


def run(action, record, current, managed, fallback, prefix):
    if record.parent.is_symlink() or record.is_symlink():
        raise ValueError(f"Refusing symlink in shell provenance path: {record}")
    state = json.loads(record.read_text()) if record.is_file() else None
    if action == 'installed':
        if state and not state['applied']:
            save(record, dict(state, applied=True))
        return
    if action == 'uninstalled':
        record.unlink(missing_ok=True)
        try:
            record.parent.rmdir()
        except OSError:
            pass
        return
    if action == 'present':
        if state is None:
            state = {'original': current, 'managed': managed, 'applied': current == managed}
            save(record, state)
        if current == state['original'] and not state['applied'] and current != managed:
            print(managed)
        return
    if action != 'absent':
        raise ValueError(action)
    # The legacy installation has no record. Leaving a soon-to-be-removed
    # Homebrew executable in the account database would break the next login.
    cellar = (prefix / 'Cellar').resolve()
    if current != (state['managed'] if state else managed):
        if Path(current).resolve().is_relative_to(cellar):
            raise ValueError(f'Login shell {current} belongs to Homebrew. Select a system shell before uninstalling.')
        return
    original = state['original'] if state else fallback
    candidate = fallback if original == current or Path(original).resolve().is_relative_to(cellar) else original
    if not os.path.isabs(candidate) or not os.path.isfile(candidate) or not os.access(candidate, os.X_OK):
        raise ValueError(f'Cannot restore login shell {candidate!r}; repair it before uninstalling Homebrew')
    print(candidate)


if __name__ == '__main__':
    action, filename, current, managed, fallback, prefix = sys.argv[1:]
    run(action, Path(filename), current, managed, fallback, Path(prefix))
