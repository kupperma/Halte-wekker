import XCTest

/// Shared helpers for the travel core tests (SPEC 2.4, Appendix A): the shared files in docs/travel, the step being
/// shipped, and reading the app's own sources for the source checks (purity, legacy readers, start sites, host greps).
enum TravelFiles {
    private final class Token {}

    /// The checkout's root, from this file's place (ios/Tests).
    static func root(_ here: String = #filePath) -> URL {
        URL(fileURLWithPath: here).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// docs/travel/<name>: from the test bundle (project.yml lists the folder), else from the checkout.
    static func url(_ name: String) -> URL {
        let ns = name as NSString
        if let u = Bundle(for: Token.self).url(forResource: ns.deletingPathExtension, withExtension: ns.pathExtension) {
            return u
        }
        return root().appendingPathComponent("docs/travel/" + name)
    }

    static func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: url(name).path)
    }

    static func json(_ name: String) throws -> Any {
        let d = try Data(contentsOf: url(name))
        return try JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed])
    }

    static func object(_ name: String) throws -> [String: Any] {
        try XCTUnwrap(try json(name) as? [String: Any], name + " is not an object")
    }

    /// A source file of the checkout by its path from the root ("ios/App/Go.swift").
    static func source(_ path: String) throws -> String {
        try String(contentsOf: root().appendingPathComponent(path), encoding: .utf8)
    }

    static func sourceExists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: root().appendingPathComponent(path).path)
    }

    /// The files with extension `ext` under `dir` (from the root, recursively), as paths from the root, sorted.
    static func files(under dir: String, ext: String) -> [String] {
        let base = root().appendingPathComponent(dir)
        guard let walk = FileManager.default.enumerator(atPath: base.path) else { return [] }
        var out: [String] = []
        while let rel = walk.nextObject() as? String {
            if rel.hasSuffix("." + ext) { out.append(dir + "/" + rel) }
        }
        return out.sorted()
    }
}

/// The steps of the rebuild in order (SPEC 6), and the one this branch ships: every check covers it and all before it.
enum TravelSteps {
    static let order: [String] = ["s0", "s1a", "s1b", "s1c", "s1u", "s2a", "s2b", "s3a", "s3b", "s4", "s5", "s6a",
                                  "s6b", "s7", "s8a", "s8b"]
    static let current: String = "s0"

    static var shipped: [String] {
        guard let i = order.firstIndex(of: current) else { return [] }
        return Array(order[...i])
    }
}

/// Reading sources the way Appendix A says: bare reads of a name, function bodies, call sites and tags.
enum SourceScan {
    /// The text from the line that holds `declaration` to the brace that closes the body opened after it (braces in
    /// comments and string literals don't count). Nil when the declaration or its body isn't there.
    static func body(of declaration: String, in text: String) -> String? {
        guard let found = text.range(of: declaration) else { return nil }
        let lineStart: String.Index = text[..<found.lowerBound].lastIndex(of: "\n").map { text.index(after: $0) }
            ?? text.startIndex
        let chars: [Character] = Array(text[found.lowerBound...])
        var depth = 0
        var opened = false
        var i = 0
        var inString = false
        var inLineComment = false
        var inBlockComment = false
        while i < chars.count {
            let c = chars[i]
            let next: Character? = i + 1 < chars.count ? chars[i + 1] : nil
            if inLineComment {
                if c == "\n" { inLineComment = false }
            } else if inBlockComment {
                if c == "*" && next == "/" { inBlockComment = false; i += 1 }
            } else if inString {
                if c == "\\" { i += 1 } else if c == "\"" || c == "\n" { inString = false }
            } else if c == "/" && next == "/" {
                inLineComment = true
            } else if c == "/" && next == "*" {
                inBlockComment = true
                i += 1
            } else if c == "\"" {
                inString = true
            } else if c == "{" {
                depth += 1
                opened = true
            } else if c == "}" {
                depth -= 1
                if opened && depth == 0 {
                    let end: String.Index = text.index(found.lowerBound, offsetBy: i + 1)
                    return String(text[lineStart..<end])
                }
            }
            i += 1
        }
        return nil
    }

    /// The lines (1-based) that read `name` bare or as `self.name` (Appendix A.2): `(^|[^.A-Za-z0-9_]|self\.)name\b`.
    /// So `frame.ride.nextStop` passes and `nextStop` or `self.nextStop` doesn't. Whole-line comments are left out.
    static func reads(_ name: String, in text: String) throws -> [Int] {
        let escaped: String = NSRegularExpression.escapedPattern(for: name)
        let wordEnd: Bool = name.last.map { $0.isLetter || $0.isNumber || $0 == "_" } ?? false
        let pattern: String = "(^|[^.A-Za-z0-9_]|self\\.)" + escaped + (wordEnd ? "\\b" : "")
        return try lines(matching: pattern, in: text)
    }

    /// The lines (1-based) that match a regular expression, whole-line comments left out.
    static func lines(matching pattern: String, in text: String) throws -> [Int] {
        let re = try NSRegularExpression(pattern: pattern)
        var out: [Int] = []
        for (n, line) in text.components(separatedBy: "\n").enumerated() {
            if isComment(line) { continue }
            let r = NSRange(line.startIndex..., in: line)
            if re.firstMatch(in: line, range: r) != nil { out.append(n + 1) }
        }
        return out
    }

    static func matches(_ pattern: String, _ text: String) throws -> Bool {
        let re = try NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
        return re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    static func isComment(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces).hasPrefix("//")
    }
}
