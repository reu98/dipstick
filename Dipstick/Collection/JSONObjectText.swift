import Foundation

/// One strict JSON object as bytes, so that a member can be changed with every other byte kept.
///
/// Stricter than Foundation, which accepts a byte order mark, a trailing comma and repeated keys.
nonisolated struct JSONObjectText {
    struct Refused: Error {}

    private struct Member {
        let name: String
        let start: Int
        let value: Range<Int>
    }

    private(set) var data: Data
    private var members: [Member]
    private var openingBrace: Int

    init(_ data: Data) throws {
        guard String(data: data, encoding: .utf8) != nil else { throw Refused() }
        var scanner = Scanner(bytes: [UInt8](data))
        scanner.skipSpace()
        openingBrace = scanner.index
        members = try scanner.object(depth: 0).map { quoted, start, value in
            let decoded = try JSONSerialization.jsonObject(with: Data(scanner.bytes[quoted]), options: .fragmentsAllowed)
            guard let name = decoded as? String else { throw Refused() }
            return Member(name: name, start: start, value: value)
        }
        scanner.skipSpace()
        guard scanner.index == scanner.bytes.count else { throw Refused() }
        self.data = Data(data)
    }

    /// The original text of the member's value.
    func value(of name: String) throws -> Data? {
        try index(of: name).map { data.subdata(in: members[$0].value) }
    }

    /// A new member goes after the last one, spaced as that one is.
    mutating func set(_ name: String, to value: Data) throws {
        if let found = try index(of: name) {
            try replace(members[found].value, with: value)
            return
        }
        let quoted = try JSONEncoder().encode(name)
        guard let last = members.last else {
            try replace(openingBrace + 1..<openingBrace + 1, with: quoted + Data(":".utf8) + value)
            return
        }
        var space = last.start
        while space > 0, Scanner.spaces.contains(data[space - 1]) { space -= 1 }
        var nameEnd = last.value.lowerBound
        while data[nameEnd - 1] != UInt8(ascii: "\"") { nameEnd -= 1 }
        let text = Data(",".utf8) + data.subdata(in: space..<last.start) + quoted
            + data.subdata(in: nameEnd..<last.value.lowerBound) + value
        try replace(last.value.upperBound..<last.value.upperBound, with: text)
    }

    mutating func remove(_ name: String) throws {
        guard let found = try index(of: name) else { return }
        let member = members[found]
        let range = if members.count == 1 {
            member.start..<member.value.upperBound
        } else if found == members.count - 1 {
            members[found - 1].value.upperBound..<member.value.upperBound
        } else {
            member.start..<members[found + 1].start
        }
        try replace(range, with: Data())
    }

    private func index(of name: String) throws -> Int? {
        let found = members.indices.filter { members[$0].name == name }
        guard found.count < 2 else { throw Refused() }
        return found.first
    }

    private mutating func replace(_ range: Range<Int>, with text: Data) throws {
        var edited = data
        edited.replaceSubrange(range, with: text)
        self = try JSONObjectText(edited)
    }

    private struct Scanner {
        static let spaces: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0D]

        let bytes: [UInt8]
        var index = 0

        var next: UInt8? { index < bytes.count ? bytes[index] : nil }

        mutating func skipSpace() {
            while let byte = next, Self.spaces.contains(byte) { index += 1 }
        }

        mutating func take(_ character: Unicode.Scalar) -> Bool {
            guard next == UInt8(ascii: character) else { return false }
            index += 1
            return true
        }

        mutating func expect(_ character: Unicode.Scalar) throws {
            guard take(character) else { throw Refused() }
        }

        /// The members: the range of the quoted name, where the member starts and the range of its value.
        mutating func object(depth: Int) throws -> [(Range<Int>, Int, Range<Int>)] {
            try expect("{")
            var members: [(Range<Int>, Int, Range<Int>)] = []
            skipSpace()
            if take("}") { return members }
            repeat {
                skipSpace()
                let start = index
                try string()
                let quoted = start..<index
                skipSpace()
                try expect(":")
                skipSpace()
                let valueStart = index
                try value(depth: depth + 1)
                members.append((quoted, start, valueStart..<index))
                skipSpace()
            } while take(",")
            try expect("}")
            return members
        }

        private mutating func value(depth: Int) throws {
            guard depth < 500 else { throw Refused() }
            switch next {
            case UInt8(ascii: "{"):
                _ = try object(depth: depth)
            case UInt8(ascii: "["):
                index += 1
                skipSpace()
                if take("]") { return }
                repeat {
                    skipSpace()
                    try value(depth: depth + 1)
                    skipSpace()
                } while take(",")
                try expect("]")
            case UInt8(ascii: "\""):
                try string()
            default:
                try literal()
            }
        }

        private mutating func string() throws {
            try expect("\"")
            while let byte = next, byte >= 0x20 {
                index += 1
                if byte == UInt8(ascii: "\"") { return }
                if byte == UInt8(ascii: "\\") { index += 1 }
            }
            throw Refused()
        }

        /// A number, `true`, `false` or `null`.
        private mutating func literal() throws {
            let start = index
            while let byte = next, !Self.spaces.contains(byte), !",]}".utf8.contains(byte) { index += 1 }
            let text = String(decoding: bytes[start..<index], as: UTF8.self)
            guard text.wholeMatch(of: /true|false|null|-?(0|[1-9]\d*)(\.\d+)?([eE][+-]?\d+)?/) != nil else { throw Refused() }
        }
    }
}
