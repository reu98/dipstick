import Foundation
import Testing

struct JSONObjectTextTests {
    static let samples = [
        "{}", "{  }", "{\n}", #"{"a":1,"b":[2]}"#, #"{ "a": 1 }"#,
        "{\n  \"a\": 1,\n  \"b\": {\"c\": 2}\n}", "{\n    \"a\": 1\n}\n", "{\n\t\"a\": 41.20\n}",
    ]

    private func object(_ text: String) throws -> JSONObjectText { try JSONObjectText(Data(text.utf8)) }
    private func text(_ object: JSONObjectText) -> String { String(decoding: object.data, as: UTF8.self) }
    private func value(_ object: JSONObjectText, _ key: String) throws -> String? {
        try object.value(of: key).map { String(decoding: $0, as: UTF8.self) }
    }

    @Test(arguments: samples) func setThenRemoveGivesIdenticalBytes(sample: String) throws {
        var edited = try object(sample)
        try edited.set("new", to: Data(#"{"x":1}"#.utf8))
        _ = try JSONSerialization.jsonObject(with: edited.data)
        #expect(try value(edited, "new") == #"{"x":1}"#)
        try edited.remove("new")
        #expect(text(edited) == sample)
    }

    @Test(arguments: samples) func replaceThenRestoreGivesIdenticalBytes(sample: String) throws {
        var edited = try object(sample)
        guard let old = try edited.value(of: "a") else { return }
        try edited.set("a", to: Data(#""other""#.utf8))
        #expect(try value(edited, "a") == #""other""#)
        try edited.set("a", to: old)
        #expect(text(edited) == sample)
    }

    @Test(arguments: [
        ("a", "{\n  \"b\": 2,\n  \"c\": 3\n}"), ("b", "{\n  \"a\": 1,\n  \"c\": 3\n}"),
        ("c", "{\n  \"a\": 1,\n  \"b\": 2\n}"),
    ]) func removing(key: String, expected: String) throws {
        var edited = try object("{\n  \"a\": 1,\n  \"b\": 2,\n  \"c\": 3\n}")
        try edited.remove(key)
        #expect(text(edited) == expected)
    }

    @Test func removingTheOnlyMember() throws {
        var edited = try object("{\n  \"a\": 1\n}")
        try edited.remove("a")
        #expect(text(edited) == "{\n  \n}")
    }

    @Test func onlyTheObjectsOwnMembersCount() throws {
        let sample = #"{"a":{"key":1,"s":"}{"},"b":"\"key\": [","c":["key"],"key":2,"d\u0064":"é"}"#
        var edited = try object(sample)
        #expect(try value(edited, "key") == "2")
        #expect(try value(edited, "dd") == #""é""#)
        try edited.remove("key")
        #expect(text(edited) == #"{"a":{"key":1,"s":"}{"},"b":"\"key\": [","c":["key"],"d\u0064":"é"}"#)
        #expect(try value(edited, "key") == nil)
    }

    @Test(arguments: [
        "{\"a\":1,}", "{\"a\":[1,]}", "// c\n{}", "{/*c*/}", "\u{FEFF}{}", "[]", "1", "\"a\"", "{\"a\":1", "{\"a\":\"",
        "", " ", "{} {}", "{'a':1}", "{a:1}", "{\"a\":01}", "{\"a\":NaN}", "{\"a\":\"\n\"}",
    ]) func refused(sample: String) {
        #expect(throws: (any Error).self) { try object(sample) }
    }

    @Test func aDuplicateOfTheRequestedKeyIsRefused() throws {
        var edited = try object(#"{"a":1,"a":2,"b":3}"#)
        #expect(throws: (any Error).self) { try edited.value(of: "a") }
        #expect(throws: (any Error).self) { try edited.set("a", to: Data("1".utf8)) }
        #expect(throws: (any Error).self) { try edited.remove("a") }
        #expect(try value(edited, "b") == "3")
    }
}
