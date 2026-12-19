#!/usr/bin/env python3
"""Track only resources this deployment can prove it owns (stdlib only)."""
import argparse
import base64
from collections import ChainMap, namedtuple
import copy
import errno
import fcntl
import fnmatch
import hashlib
import json
import os
from pathlib import Path
import shutil
import stat
import tempfile


def snapshot(path):
    if path.is_symlink():
        return {"link": os.readlink(path)}
    if path.is_file():
        return {"data": base64.b64encode(path.read_bytes()).decode(),
                "mode": stat.S_IMODE(path.stat().st_mode)}
    if path.exists():
        raise ValueError(f"Refusing non-file: {path}")
    return None


def ensure_private_parents(path, *, check=False):
    missing = []
    directory = path.parent
    while not directory.is_dir():
        if os.path.lexists(directory):
            raise ValueError(f"Cannot deploy a file under {directory}")
        missing.append(directory)
        directory = directory.parent
    if not check:
        for directory in reversed(missing):
            directory.mkdir(mode=0o700, exist_ok=True)


def restore(path, value):
    if value is None:
        path.unlink(missing_ok=True)
        return
    ensure_private_parents(path)
    with tempfile.TemporaryDirectory(dir=path.parent) as staging:
        staged = Path(staging) / "replacement"
        if "link" in value:
            staged.symlink_to(value["link"])
        else:
            staged.write_bytes(base64.b64decode(value["data"]))
            staged.chmod(value["mode"])
        staged.replace(path)


def recover_original(state, entry, output):
    """Export a saved tree original without changing the manifest or replacing a file."""
    original = state.get("displaced", {}).get(entry)
    if original is None:
        original = state.get("files", {}).get(entry, {}).get("original")
    if original is None:
        raise ValueError(f"No original recorded for {entry}")
    if "link" in original:
        output.symlink_to(original["link"])
    else:
        with tempfile.NamedTemporaryFile(dir=output.parent) as staged:
            staged.write(base64.b64decode(original["data"]))
            staged.flush()
            os.fchmod(staged.fileno(), original["mode"])
            os.link(staged.name, output)
    return True


def relative_entry(name):
    relative = Path(name)
    if relative.is_absolute() or ".." in relative.parts:
        raise ValueError(f"Unsafe manifest entry: {name}")
    return relative


def checked_child(root, name):
    child = root / relative_entry(name)
    if any(parent.is_symlink() for parent in child.parents if parent != root and root in parent.parents):
        raise ValueError(f"Refusing symlink parent: {child}")
    return child


def save_state(path, state):
    if state is None:
        path.unlink(missing_ok=True)
        if path.parent.is_dir():
            try:
                path.parent.rmdir()
            except OSError:
                pass  # Other deployment manifests share this directory.
        return
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as output:
        temporary = Path(output.name)
        try:
            json.dump(state, output, sort_keys=True)
            output.write("\n")
            output.flush()
            temporary.replace(path)
        finally:
            temporary.unlink(missing_ok=True)


def fingerprint(directory):
    """Cover the whole checkout, including Git metadata, ignored files and links."""
    digest = hashlib.sha256()
    remaining = [directory]
    while remaining:
        path = remaining.pop()
        mode = path.lstat().st_mode
        digest.update(os.fsencode(path.relative_to(directory)) + b"\0")
        digest.update(str(mode).encode() + b"\0")
        if stat.S_ISLNK(mode):
            digest.update(os.fsencode(os.readlink(path)) + b"\0")
        elif stat.S_ISREG(mode):
            with path.open("rb") as stream:
                digest.update(hashlib.file_digest(stream, "sha256").digest())
        elif stat.S_ISDIR(mode):
            # iterdir propagates unreadable-directory errors, so an incomplete scan
            # can never vouch for the checkout.
            remaining.extend(sorted(path.iterdir(), reverse=True))
        else:
            raise ValueError(f"Cannot fingerprint special file: {path}")
    return digest.hexdigest()


def directory_identity(path):
    try:
        info = path.lstat()
    except (FileNotFoundError, NotADirectoryError):
        return None
    return [info.st_dev, info.st_ino] if stat.S_ISDIR(info.st_mode) else None


def capture_directory(path, state, verify):
    if state is None:
        state = {"kind": "directory", "created": not os.path.lexists(path)}
    if verify:
        allowed = state["created"] and not os.path.lexists(path) and "identity" not in state
        if state["created"] and "digest" in state and directory_identity(path) == state["identity"]:
            allowed = fingerprint(path) == state["digest"]
        print("may_deploy=" + str(allowed).lower())
    return state


def record_directory(path, state, verify):
    if not state or not state["created"]:
        return state
    identity = directory_identity(path)
    if identity is None:
        return state
    if "identity" not in state:
        state["identity"] = identity
    elif state["identity"] != identity or "digest" not in state:
        return state
    if verify:
        state["digest"] = fingerprint(path)
    return state


def remove_directory(args, state):
    path = args.target
    if not state or not state["created"] or not os.path.lexists(path):
        return None
    if "identity" not in state or directory_identity(path) != state["identity"]:
        return state
    if args.verify_contents and ("digest" not in state or state["digest"] != fingerprint(path)):
        print(f"Preserving modified or unverified directory: {path}")
        return state
    if args.action == "remove-empty-dir":
        try:
            path.rmdir()
        except OSError:
            return state
    else:
        shutil.rmtree(path)
    return None


def directory_action(args, state):
    if args.action == "record-tree-root":
        _, tree = read_manifest(args.state_dir, "tree", args.target)
        owned = (tree or {}).get("directories", {})
        identity = owned.get(".") if isinstance(owned, dict) else None
        if identity is not None and identity == directory_identity(args.target):
            return {"kind": "directory", "created": True, "identity": identity, "origin": "tree"}
        # A legacy record-dir could identify a root the user created after capture-dir.
        # Only a record copied from the tree proves creation after the tree journal is gone.
        return state if state and state.get("origin") == "tree" else None
    if args.action == "record-dir":
        return record_directory(args.target, state, args.verify_contents)
    if (args.verify_contents and args.action in ("capture-dir", "remove-dir")
            and state and state["created"] and "identity" not in state and os.path.lexists(args.target)):
        raise ValueError(f"Unfinished checkout at {args.target}. Move it aside to preserve its contents, then rerun.")
    if args.action == "capture-dir":
        return capture_directory(args.target, state, args.verify_contents)
    return remove_directory(args, state)


def deployment_value(source):
    value = snapshot(source)
    if value is None:
        raise ValueError(f"Missing source file: {source}")
    if "mode" in value:
        value["mode"] = 0o700 if value["mode"] & 0o111 else 0o600
    return value


def tree_sources(args):
    if args.action == "unsync":
        return {}
    if args.source is None or not args.source.is_dir():
        raise ValueError("sync requires a source directory")
    files = {}
    for path in sorted(args.source.rglob("*")):
        name = path.relative_to(args.source).as_posix()
        if any(fnmatch.fnmatch(name, p.rstrip("/")) or name.startswith(p.rstrip("/") + "/") for p in args.exclude):
            continue
        if path.is_file() or path.is_symlink():
            files[name] = deployment_value(path)
    return files


FileOperation = namedtuple("FileOperation", ["name", "current", "wanted", "retiring"])


def obstructed_restore(target, name, entry):
    # Older interrupted restores can have a pending child below an already restored file.
    if entry["original"] is None or entry.get("pending") != entry["original"]:
        return False
    for parent in reversed(relative_entry(name).parents):
        path = target / parent
        if os.path.lexists(path) and directory_identity(path) is None:
            print(f"Recover the original for {target / name} with recover-original; its parent is occupied.")
            return True
    return False


def plan_files(target, source, previous_entries, directory_files, protected=()):
    entries = copy.deepcopy(previous_entries)
    operations = []
    removed_parents = set()
    for name in sorted(entries.keys() | source.keys()):
        if within(name, protected):
            continue
        entry = entries.get(name)
        retiring = name not in source
        if removed_parents.intersection(str(parent) for parent in Path(name).parents):
            # The old managed file (possibly a symlink) will be unlinked first.
            current = None
        else:
            if retiring and obstructed_restore(target, name, entry):
                continue
            path = checked_child(target, name)
            if entry and directory_identity(path) is not None:
                if retiring and "pending" in entry and entry["pending"] is None and (
                        name in directory_files or entry["original"] is None):
                    del entries[name]
                else:
                    print(f"Preserving locally replaced file: {path}")
                continue
            current = snapshot(path)
        if entry is None:
            entry = entries[name] = {"original": current, "deployed": current}
        if retiring and "deployed" not in entry and "pending" not in entry:
            print(f"Preserving unrecorded file and its original backup: {target / name}")
            continue
        managed = current == entry.get("deployed", entry["original"]) or (
            "pending" in entry and current == entry["pending"])
        if not managed:
            if retiring and current is None and entry["original"] is None:
                del entries[name]
                continue
            print(f"Preserving modified file and its original backup: {target / name}")
            continue
        wanted = entry["original"] if retiring else source[name]
        if retiring and name in directory_files:
            wanted = None
            removed_parents.add(name)
        if current != wanted:
            entry.update(deployed=current, pending=wanted)
        operations.append(FileOperation(name, current, wanted, retiring))
    return operations, entries


def check_directory_ancestors(target, name, identities):
    for parent in reversed(Path(name).parents):
        key = str(parent)
        if key in identities and directory_identity(target / parent) != identities[key]:
            raise RuntimeError(f"Directory changed during deployment: {target / parent}")


def apply_file_operations(target, operations, entries, check, identities=()):
    after = dict(entries)
    changed = False
    for name, current, wanted, retiring in operations:
        if current != wanted:
            if not check:
                check_directory_ancestors(target, name, identities)
                path = checked_child(target, name)
                if snapshot(path) != current:
                    raise RuntimeError(f"File changed during deployment: {path}")
                restore(path, wanted)
            changed = True
        if retiring:
            del after[name]
        else:
            after[name] = {**entries[name], "deployed": wanted}
            after[name].pop("pending", None)
    return after, changed


class Manifest:
    """Checkpoint each recoverable phase only when its durable state changes."""

    def __init__(self, path, previous, check):
        self.path = path
        self.saved = previous
        self.check = check

    def checkpoint(self, state):
        if not self.check and state != self.saved:
            save_state(self.path, state)
            self.saved = copy.deepcopy(state)


def plan_directories(target, operations):
    retiring = {name for name, _, wanted, retire in operations if retire and wanted is None}
    needed = {parent for name, current, wanted, retire in operations if not retire and current != wanted
              for parent in Path(name).parents}
    missing = []
    for parent in sorted(needed, key=lambda path: (len(path.parts), path)):
        path = target / parent
        if retiring.intersection(str(p) for p in (parent, *parent.parents)):
            missing.append(parent)
        elif directory_identity(path) is None:
            if os.path.lexists(path):
                raise ValueError(f"Cannot create a deployment directory over {path}")
            missing.append(parent)
    return missing


def create_directories(target, missing, identities):
    for relative in missing:
        name = str(relative)
        check_directory_ancestors(target, name, identities)
        path = checked_child(target, name)
        if path == target:
            ensure_private_parents(target)
        path.mkdir(mode=0o700)
        identity = directory_identity(path)
        if identity is None:
            raise RuntimeError(f"Created directory changed during deployment: {path}")
        yield name, identity


def within(name, roots):
    return name in roots or any(str(parent) in roots for parent in Path(name).parents)


def parents_of(names):
    return {str(parent) for name in names for parent in Path(name).parents}


def inspect_tree(target, state, needed):
    """Check recorded ancestors before looking inside them, including shared directories."""
    owned = state["directories"]
    protected = set()
    pruned = set()
    pending = set(state.get("rmdir_attempts", ()))
    previous_files = state.get("files", {})
    previous_parents = parents_of(previous_files.keys() | state["displaced"].keys())
    # Older records cannot tell an existing shared directory from a replacement.
    # Retain unknown identities across retries, including when the path is absent.
    parents = (dict(state["parents"]) if "parents" in state
               else dict.fromkeys(previous_parents - owned.keys()))
    known = {**parents, **owned}
    if target.is_symlink() and "." not in known:
        raise ValueError(f"Refusing symlink deployment root: {target}")
    unverified = previous_parents - known.keys()
    for name in sorted(known.keys() | needed | previous_parents, key=lambda n: len(relative_entry(n).parts)):
        if within(name, protected):
            continue
        path = target / name
        if name in known and known[name] is None:
            protected.add(name)
            print(f"Preserving unverified directory: {path}. Use recover-original for saved files.")
            continue
        # A managed file may currently be a symlink that will give way to a directory.
        if any((target / parent).is_symlink() for parent in reversed(Path(name).parents)):
            continue
        identity = directory_identity(path)
        if name not in known:
            if identity is None:
                continue
            if name in unverified or name in previous_files:
                protected.add(name)
                print(f"Preserving unverified directory: {path}")
            else:
                parents[name] = identity
        elif identity != known[name]:
            if name in pending and not os.path.lexists(path):
                pruned.add(name)
            else:
                print(f"Preserving locally replaced or deleted directory: {path}")
                protected.add(name)
    return parents, protected, pruned


def removable_directories(target, owned, keep, removed_files, protected):
    empty = []
    absent = set(removed_files)
    for name in sorted(owned, key=lambda item: len(Path(item).parts), reverse=True):
        if name in keep or within(name, protected):
            continue
        path = checked_child(target, name)
        if directory_identity(path) != owned[name]:
            continue
        if any(child not in absent for child in path.iterdir()):
            continue
        empty.append(name)
        absent.add(path)
    return empty


def prune_directories(target, state, candidates, previously_pruned, manifest):
    owned = state["directories"]
    identities = ChainMap(owned, state["parents"])
    removed = set(previously_pruned)
    for name in candidates:
        check_directory_ancestors(target, name, identities)
        path = checked_child(target, name)
        if directory_identity(path) != owned[name]:
            continue
        if not manifest.check:
            manifest.checkpoint({**state, "rmdir_attempts": sorted(removed | {name})})
            try:
                path.rmdir()
            except OSError as exc:
                # A denied or obstructed removal never took effect. Other failures
                # may interrupt us after rmdir succeeded, so retain the intent.
                if isinstance(exc, (PermissionError, FileNotFoundError)) or exc.errno in (
                        errno.ENOTEMPTY, errno.EEXIST, errno.EROFS, errno.ENOTDIR, errno.EBUSY):
                    manifest.checkpoint({**state, "rmdir_attempts": sorted(removed)})
                if exc.errno in (errno.ENOTEMPTY, errno.EEXIST):
                    continue
                raise
        removed.add(name)
    return {name: identity for name, identity in owned.items() if name not in removed}, removed


def restore_displaced(target, source, eligible, removed, state, manifest):
    """Restore leaves first. A restored original keeps its ancestors occupied."""
    entries = dict(state["files"])
    backups = dict(state["displaced"])
    operations = []
    for name in sorted(eligible, key=lambda item: len(Path(item).parts), reverse=True):
        if name not in removed:
            print(f"Keeping the original backup for {target / name}")
            continue
        original = backups.pop(name)
        wanted = source.get(name, original)
        entries[name] = {"original": original, "deployed": None, "pending": wanted}
        operations.append(FileOperation(name, None, wanted, name not in source))
    if not operations:
        return state, False
    state = {**state, "files": entries, "displaced": backups}
    manifest.checkpoint(state)
    identities = ChainMap(state["directories"], state["parents"])
    state["files"], changed = apply_file_operations(target, operations, entries, manifest.check, identities)
    return state, changed


def finish_tree(target, source, state, retiring, manifest, *, protected, prior_pruned):
    owned = state["directories"]
    backups = state["displaced"]
    needed = parents_of(source)
    eligible = {name for name in backups.keys() - needed if not within(name, protected)}
    # Keep the entire path to any file that will exist after cleanup, even in --check.
    restored_files = {name for name in eligible if source.get(name, backups[name]) is not None}
    restored_files.update(op.name for op in retiring if op.wanted is not None)
    keep = needed | parents_of(restored_files)
    removed_files = {op.name for op in retiring if op.wanted is None}
    candidates = removable_directories(target, owned, keep, {target / n for n in removed_files}, protected)
    retained, removed_dirs = prune_directories(target, state, candidates, prior_pruned, manifest)
    state = {**state, "directories": retained}
    state.pop("rmdir_attempts", None)
    return restore_displaced(target, source, eligible, removed_dirs | removed_files, state, manifest)


def plan_tree(target, source, previous):
    needed = parents_of(source)
    recorded = previous.get("directories", {})
    # Older lists describe planned directories and do not establish ownership.
    owned = dict(recorded) if isinstance(recorded, dict) else {}
    backups = dict(previous.get("displaced", {}))
    state = {**previous, "kind": "tree", "directories": owned, "displaced": backups}
    # Old batches included unattempted paths. Absence alone cannot confirm their removal.
    state.pop("pruning", None)
    if not isinstance(recorded, dict):
        state.pop("parents", None)
    state["parents"], protected, prior_pruned = inspect_tree(target, state, needed)
    if "rmdir_attempts" in state:
        state["rmdir_attempts"] = sorted(prior_pruned)
    for name in source.keys() & owned.keys():
        backups.setdefault(name, None)  # A clean installation can also roll a directory back to a file.
    active = {name: value for name, value in source.items() if name not in backups}
    operations, entries = plan_files(target, active, previous.get("files", {}), needed | backups.keys(), protected)
    state["files"] = entries
    for op in operations:
        if op.retiring and op.name in needed:
            backups[op.name] = entries[op.name]["original"]
    return state, operations, protected, prior_pruned


def sync_tree(args, previous, manifest):
    target = args.target
    source = tree_sources(args)
    state, operations, protected, prior_pruned = plan_tree(target, source, previous)
    entries = state["files"]
    owned = state["directories"]
    retiring = [op for op in operations if op.retiring]
    missing = plan_directories(target, operations)
    if args.action == "sync" and manifest.check:
        print("root_will_be_created=" + str(Path(".") in missing).lower())
    manifest.checkpoint(state)
    identities = ChainMap(owned, state["parents"])
    after_retiring, changed = apply_file_operations(target, retiring, entries, manifest.check, identities)
    if missing and not manifest.check:
        try:
            for name, identity in create_directories(target, missing, identities):
                owned[name] = identity
                prior_pruned.discard(name)
        finally:
            # Keep file retirement intents durable until the replacement directories are recorded.
            if "rmdir_attempts" in state:
                state["rmdir_attempts"] = sorted(prior_pruned)
            manifest.checkpoint(state)
    installing = (op for op in operations if not op.retiring)
    state["files"], installed = apply_file_operations(target, installing, after_retiring, manifest.check, identities)
    changed |= installed
    state, restored = finish_tree(target, source, state, retiring, manifest,
                                  protected=protected, prior_pruned=prior_pruned)
    changed |= restored
    if args.action == "unsync":
        # A foreign subtree with no original backup needs no further uninstall work.
        state["files"] = {n: e for n, e in state["files"].items()
                          if e["original"] is not None or not within(n, protected)}
        state["displaced"] = {n: v for n, v in state["displaced"].items()
                              if v is not None or not within(n, protected)}
        if not state["files"] and not state["displaced"]:
            state = None
    manifest.checkpoint(state)
    return changed or state != (previous or None)


def sync_file(args, previous, manifest, parent, parent_record, source):
    name = args.target.name
    operations, entries = plan_files(parent, source, {name: previous} if previous else {}, ())
    if name in entries:
        entries[name].update(kind="file", parent=parent_record)
    if args.action == "seed-file" and operations and operations[0].current is not None:
        # The lock already exists. Record the observed contents without scheduling a write.
        entry = entries[name]
        entry["deployed"] = operations[0].current
        entry.pop("pending", None)
        manifest.checkpoint(entry)
        return entry != previous
    manifest.checkpoint(entries.get(name))
    entries, changed = apply_file_operations(parent, operations, entries, manifest.check,
                                             {".": parent_record["identity"]})
    manifest.checkpoint(entries.get(name))
    return changed or previous != entries.get(name)


DIRECTORY_ACTIONS = ("capture-dir", "record-dir", "record-tree-root", "remove-dir", "remove-empty-dir")
FILE_ACTIONS = ("capture-file", "record-file", "record-file-once", "sync-file", "seed-file", "restore-file")
TREE_ACTIONS = ("sync", "unsync")


def read_manifest(state_dir, kind, target):
    key = hashlib.sha256((kind + ":" + str(target)).encode()).hexdigest()
    path = state_dir / (key + ".json")
    previous = json.loads(path.read_text()) if path.exists() else None
    if previous is not None and previous["kind"] != kind:
        raise ValueError(f"Wrong manifest kind for {target}")
    return path, previous


def seed_tree_available(state_dir, parent, identity, *, parent_will_be_created=False):
    _, tree = read_manifest(state_dir, "tree", parent)
    if tree is None:
        return True  # Standalone files can create ordinary missing parents.
    owned = tree.get("directories", {})
    # Legacy directory lists do not establish identity.
    identities = ChainMap(owned if isinstance(owned, dict) else {}, tree.get("parents", {}))
    if parent_will_be_created and not os.path.lexists(parent):
        # A known root can be recreated only after its journaled removal.
        return "." not in identities or "." in tree.get("rmdir_attempts", ())
    return identity is not None and identity == identities.get(".")


def file_action(args, previous, manifest):
    logical_parent = args.target.parent
    identity = directory_identity(logical_parent)
    if args.action == "seed-file":
        planned = manifest.check and getattr(args, "parent_will_be_created", False)
        available = seed_tree_available(args.state_dir, logical_parent, identity, parent_will_be_created=planned)
        print("tree_available=" + str(available).lower())
        if not available:
            print(f"Preserving unverified or moved configuration directory: {logical_parent}")
            return False
    parent = logical_parent.resolve()
    path = parent / args.target.name
    parent_record = {"identity": identity}
    # Standalone files may have a symlink parent. Track both the link and its directory.
    if logical_parent.is_symlink():
        link = logical_parent.lstat()
        parent_record = {"identity": directory_identity(parent), "link": [link.st_dev, link.st_ino]}
    if previous is not None and (parent_record["identity"] is None or previous.get("parent") != parent_record):
        print(f"Preserving file in an unverified or replaced directory: {args.target}")
        if args.action == "restore-file" and previous["original"] is None:
            manifest.checkpoint(None)
            return True
        return False

    if args.action == "seed-file" and previous and "deployed" in previous and "pending" not in previous:
        return False
    source = {}
    if args.action in ("sync-file", "seed-file"):
        source[args.target.name] = deployment_value(args.source)
    if parent_record["identity"] is None and args.action in ("sync-file", "seed-file", "capture-file"):
        ensure_private_parents(args.target, check=manifest.check)
        parent_record["identity"] = directory_identity(parent)
    if args.action in ("sync-file", "seed-file", "restore-file"):
        return sync_file(args, previous, manifest, parent, parent_record, source)
    if args.action == "capture-file":
        state = previous or {"kind": "file", "parent": parent_record, "original": snapshot(path)}
    else:
        if previous is None:
            raise ValueError("File must be captured before deployment")
        state = dict(previous)
        if args.action == "record-file" or "deployed" not in state:
            state["deployed"] = snapshot(path)
            state.pop("pending", None)
    manifest.checkpoint(state)
    return previous != state


def run(args, check=False):
    kind = "file"
    if args.action in DIRECTORY_ACTIONS:
        kind = "directory"
    elif args.action in TREE_ACTIONS or args.action == "recover-original":
        kind = "tree"
    path, previous = read_manifest(args.state_dir, kind, args.target)
    if args.action == "recover-original":
        return recover_original(previous or {}, args.entry, args.output)
    if previous is None and args.action in ("unsync", "restore-file"):
        return False
    manifest = Manifest(path, previous, check)
    if kind == "tree":
        return sync_tree(args, previous or {}, manifest)
    if kind == "file":
        return file_action(args, previous, manifest)
    state = directory_action(args, copy.deepcopy(previous))
    if previous == state:
        return False
    save_state(path, state)
    return True


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=TREE_ACTIONS + DIRECTORY_ACTIONS + FILE_ACTIONS + ("recover-original",))
    parser.add_argument("state_dir", type=Path)
    parser.add_argument("target", type=Path)
    parser.add_argument("--source", type=Path)
    parser.add_argument("--entry", help="relative name of a saved original")
    parser.add_argument("--output", type=Path, help="unused destination for a recovered original")
    parser.add_argument("--exclude", action="append", default=[])
    parser.add_argument("--verify-contents", action="store_true")
    parser.add_argument("--check", action="store_true", help="preview file synchronization or restoration")
    parser.add_argument("--parent-will-be-created", action="store_true",
                        help="preview seeding after the tree preview schedules creation of the parent")
    args = parser.parse_args()
    if args.parent_will_be_created and not (args.check and args.action == "seed-file"):
        parser.error("--parent-will-be-created requires seed-file --check")
    if args.action == "recover-original":
        if not args.entry or args.output is None:
            parser.error("recover-original requires --entry and --output")
        if not args.state_dir.is_dir():
            parser.error(f"No ownership records in {args.state_dir}")
    elif args.entry is not None or args.output is not None:
        parser.error("--entry and --output require recover-original")
    if args.action in ("sync-file", "seed-file") and args.source is None:
        parser.error(f"{args.action} requires --source")
    if args.check and args.action not in (*TREE_ACTIONS, "sync-file", "seed-file", "restore-file"):
        parser.error("--check requires a file or tree synchronization action")
    args.target = args.target.absolute()  # Preserve any symlink at the final component.
    # The stable parent outlives the last manifest and needs no permanent lock file.
    if not args.state_dir.parent.exists():
        if args.check:
            print("changed=" + str(run(args, check=True)).lower())
            return
        if args.action in ("sync-file", "seed-file"):
            # The lock directory can overlap the destination's missing parents.
            deployment_value(args.source)
            ensure_private_parents(args.target, check=True)
        args.state_dir.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    lock = os.open(args.state_dir.parent, os.O_RDONLY)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX)
        print("changed=" + str(run(args, check=args.check)).lower())
    finally:
        os.close(lock)


if __name__ == "__main__":
    main()
