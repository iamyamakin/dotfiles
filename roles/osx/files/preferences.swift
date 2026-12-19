// Preserve the exact property-list type and edit individual preferences without replacing the domain.
import Foundation
import CoreFoundation
import Darwin

typealias Preference = [String: Any]
typealias Snapshot = [Any]  // Empty means absent; one element holds the original property list.

func encode(_ value: Any) throws -> Data {
    try PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0)
}

enum PreferenceError: Error {
    case invalidInput
    case synchronizationFailed(String)
}

func reconcile(_ settings: [Preference], present: Bool, record: URL,
               read: (String, String) throws -> Snapshot,
               write: (String, String, Snapshot) throws -> Void) throws -> [String] {
    let fs = FileManager.default
    for path in [record.deletingLastPathComponent(), record] {
        if (try? fs.destinationOfSymbolicLink(atPath: path.path)) != nil {
            throw CocoaError(.fileWriteNoPermission)
        }
    }
    var history = [String: [String: Snapshot]]()
    if fs.fileExists(atPath: record.path) {
        let contents = try Data(contentsOf: record)
        guard let stored = try PropertyListSerialization.propertyList(from: contents, format: nil)
                as? [String: [String: Snapshot]] else { throw PreferenceError.invalidInput }
        history = stored
    }
    func save() throws {
        if history.isEmpty {
            if fs.fileExists(atPath: record.path) { try fs.removeItem(at: record) }
            // Other roles share this directory. rmdir only ever deletes an empty directory.
            _ = rmdir(record.deletingLastPathComponent().path)
        } else {
            try fs.createDirectory(at: record.deletingLastPathComponent(), withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
            try encode(history).write(to: record, options: .atomic)
        }
    }

    var desired = [String: Snapshot]()
    if present {
        for setting in settings {
            guard let domain = setting["domain"] as? String, !domain.isEmpty, !domain.contains("/"),
                  let key = setting["key"] as? String, !key.isEmpty,
                  let value = setting["value"] else { throw PreferenceError.invalidInput }
            desired[domain + "/" + key] = [value]
        }
    }
    let ids = present ? desired.keys.sorted() : history.keys.sorted()
    var changed = [String]()
    for id in ids {
        let parts = id.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { throw PreferenceError.invalidInput }
        let (domain, key) = (String(parts[0]), String(parts[1]))
        let current = try read(domain, key)
        var entry = history[id] ?? ["original": current]
        guard let original = entry["original"] else { throw PreferenceError.invalidInput }
        let previous = entry["deployed"] ?? original
        let bytes = try encode(current)
        // A pending operation may have changed the preference just before an interruption.
        let candidates = [previous] + (entry["pending"].map { [$0] } ?? [])
        if !(try candidates.contains { try encode($0) == bytes }) { continue }
        let target = desired[id] ?? original
        if try encode(target) != bytes {
            entry["pending"] = target
            history[id] = entry
            try save()
            try write(domain, key, target)
            changed.append(id)
        }
        if present {
            entry["deployed"] = target
            entry.removeValue(forKey: "pending")
            if let existing = history[id], try encode(existing) == encode(entry) { continue }
            history[id] = entry
        } else {
            history.removeValue(forKey: id)
        }
        try save()
    }
    return changed
}

func preferenceDomain(_ name: String) -> CFString {
    name == "NSGlobalDomain" ? kCFPreferencesAnyApplication : name as CFString
}

func synchronize(_ domain: String) throws {
    guard CFPreferencesSynchronize(preferenceDomain(domain), kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        else { throw PreferenceError.synchronizationFailed(domain) }
}

#if !PREFERENCE_TEST
func main() throws {
    umask(0o077)
    let args = CommandLine.arguments
    guard args.count == 4, ["present", "absent"].contains(args[1]),
          let settings = try JSONSerialization.jsonObject(with: Data(args[3].utf8)) as? [Preference]
        else { throw PreferenceError.invalidInput }
    let record = URL(fileURLWithPath: args[2])
    let fd = open(record.deletingLastPathComponent().deletingLastPathComponent().path, O_RDONLY)
    guard fd >= 0, flock(fd, LOCK_EX) == 0 else { throw PreferenceError.invalidInput }
    defer { close(fd) }
    let changes = try reconcile(settings, present: args[1] == "present", record: record, read: { domain, key in
        try synchronize(domain)
        return CFPreferencesCopyValue(key as CFString, preferenceDomain(domain), kCFPreferencesCurrentUser,
                                      kCFPreferencesAnyHost).map { [$0] } ?? []
    }, write: { domain, key, value in
        CFPreferencesSetValue(key as CFString, value.first.map { $0 as CFPropertyList }, preferenceDomain(domain),
                              kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        try synchronize(domain)
    })
    print(String(decoding: try JSONSerialization.data(withJSONObject: changes), as: UTF8.self))
}

do {
    try main()
} catch {
    FileHandle.standardError.write(Data("Could not reconcile macOS preferences: \(error)\n".utf8))
    exit(1)
}
#endif
