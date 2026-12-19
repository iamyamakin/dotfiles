// Appended to preferences.swift by test-screenshots-ownership.py with the native entry point disabled.
let fixture = URL(fileURLWithPath: CommandLine.arguments[1])
let manifest = fixture.appendingPathComponent("state/macos-preferences.plist")
let original: [String: Any] = ["folder": Data([0, 1, 2]), "flags": [true, false]]
var values: [String: Snapshot] = ["path": [original], "count": [true], "edited": ["original"]]
var settings: [Preference] = [
    ["domain": "test", "key": "path", "value": "new"],
    ["domain": "test", "key": "count", "value": 1],
    ["domain": "test", "key": "new", "value": true],
    ["domain": "test", "key": "edited", "value": "deployed"],
]
var failOnWrite = false
func apply(_ present: Bool) throws -> [String] {
    try reconcile(settings, present: present, record: manifest, read: { _, key in
        values[key] ?? []
    }, write: { _, key, value in
        if failOnWrite { throw PreferenceError.synchronizationFailed("test") }
        values[key] = value
    })
}
func expect(_ value: Bool) { precondition(value) }
expect(try apply(false).isEmpty)
failOnWrite = true
do {
    _ = try apply(true)
    fatalError("write failure lost")
} catch PreferenceError.synchronizationFailed {}
failOnWrite = false
expect(try apply(true).count == 4)
expect(try apply(true).isEmpty)
values["edited"] = ["changed by user"]
settings[0]["value"] = "next"
expect(try apply(true) == ["test/path"])
settings.removeAll()
expect(try apply(false).count == 3)
expect(try encode(values["path"]!) == encode([original]))
expect(try encode(values["count"]!) == encode([true]))
expect(values["new"]!.isEmpty)
expect(values["edited"]!.first as? String == "changed by user")
expect(try apply(false).isEmpty)
print("macOS preference stubs: typed originals, missing values, edits, retry and legacy preserved")
