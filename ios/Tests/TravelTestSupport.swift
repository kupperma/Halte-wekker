import XCTest

/// Shared helpers for the travel core tests (SPEC 2.4, Appendix A): the shared files in docs/travel, the steps, and
/// reading the app's own sources for the source checks. The rules are the ones the `about` texts of
/// docs/travel/legacy-readers.json, decider-allow.json and host-greps.json state; Android's SourceScan.kt follows the
/// same rules.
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

    /// A file of the checkout by its path from the root ("ios/App/Go.swift").
    static func source(_ path: String) throws -> String {
        try String(contentsOf: root().appendingPathComponent(path), encoding: .utf8)
    }

    static func sourceExists(_ path: String) -> Bool {
        var dir: ObjCBool = false
        let there = FileManager.default.fileExists(atPath: root().appendingPathComponent(path).path, isDirectory: &dir)
        return there && !dir.boolValue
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

    static func strings(_ o: Any?) -> [String] {
        o as? [String] ?? []
    }
}

/// The steps in order and the step being built: docs/travel/tc-claims.json `order` and `current`. Every check covers
/// the shipped steps, those up to `current`. d1 (the deferred matcher step) is known but never shipped.
enum TravelSteps {
    static func claims() throws -> [String: Any] {
        try TravelFiles.object("tc-claims.json")
    }

    static func order() throws -> [String] {
        TravelFiles.strings(try claims()["order"])
    }

    static func current() throws -> String {
        try XCTUnwrap(try claims()["current"] as? String, "tc-claims.json: current")
    }

    static func known(_ step: String) throws -> Bool {
        if step == "d1" { return true }
        return try order().contains(step)
    }

    static func shipped(_ step: String) throws -> Bool {
        let o = try order()
        guard let i = o.firstIndex(of: step), let c = o.firstIndex(of: try current()) else { return false }
        return i <= c
    }

    static func shippedSteps() throws -> [String] {
        try order().filter { try shipped($0) }
    }
}

/// Reading Swift sources (Appendix A.2-A.5). Twin of Android's SourceScan.kt.
enum SourceScan {
    /// The text with comments and string literal contents replaced by spaces, line breaks kept, so lines and columns
    /// stay. Handles `//`, nested `/* */`, `"…"` with escapes, `"""…"""` and raw strings (`#"…"#`). An interpolation
    /// (`\(…)`, or `\#(…)` in a raw string) is code, not string: `"\(trip.distance) to go"` reads `trip.distance`, and a
    /// string inside it is a string again. With `keepStrings` only comments go.
    static func code(_ text: String, keepStrings: Bool = false) -> String {
        var scan = CodeScan(Array(text), keepStrings: keepStrings)
        scan.code(interpolation: false)
        return String(scan.out)
    }

    /// The scanner behind `code`: comments blanked, string contents blanked (or kept), each interpolation scanned as
    /// code up to its closing parenthesis, recursively.
    private struct CodeScan {
        let s: [Character]
        let keepStrings: Bool
        var out: [Character] = []
        var i = 0

        init(_ s: [Character], keepStrings: Bool) {
            self.s = s
            self.keepStrings = keepStrings
            out.reserveCapacity(s.count)
        }

        func at(_ k: Int, _ lit: [Character]) -> Bool {
            if k + lit.count > s.count { return false }
            for (j, c) in lit.enumerated() where s[k + j] != c { return false }
            return true
        }

        mutating func blank() {
            out.append(s[i].isNewline ? s[i] : " ")
            i += 1
        }

        mutating func keep() {
            out.append(s[i])
            i += 1
        }

        mutating func inString() {
            if keepStrings { keep() } else { blank() }
        }

        /// The number of `#` before a string's opening quote at `k`, and whether it opens `"""`; nil if no string
        /// starts at `k`.
        func stringStart(_ k: Int) -> (hashes: Int, multi: Bool)? {
            var h = 0
            while k + h < s.count && s[k + h] == "#" { h += 1 }
            guard k + h < s.count, s[k + h] == "\"" else { return nil }
            return (h, at(k + h, ["\"", "\"", "\""]))
        }

        /// Code until the end; with `interpolation`, until and with the `)` that closes the `(` just written.
        mutating func code(interpolation: Bool) {
            var depth = 0
            while i < s.count {
                let c = s[i]
                if c == "/" && at(i, ["/", "/"]) {
                    while i < s.count && !s[i].isNewline { blank() }
                } else if c == "/" && at(i, ["/", "*"]) {
                    blockComment()
                } else if c == "\"" || c == "#", let open = stringStart(i) {
                    string(hashes: open.hashes, multi: open.multi)
                } else if interpolation && c == ")" && depth == 0 {
                    keep()
                    return
                } else {
                    if interpolation && c == "(" { depth += 1 }
                    if interpolation && c == ")" { depth -= 1 }
                    keep()
                }
            }
        }

        mutating func blockComment() {
            var depth = 0
            while i < s.count {
                if at(i, ["/", "*"]) {
                    depth += 1
                    blank()
                    blank()
                } else if at(i, ["*", "/"]) {
                    depth -= 1
                    blank()
                    blank()
                    if depth == 0 { return }
                } else {
                    blank()
                }
            }
        }

        /// A string literal from its opening `#…"` (or `#…"""`): delimiters kept, contents blanked or kept, an escape
        /// (`\` with the string's hashes, and the character after it) as contents, an interpolation as code. A one-line
        /// string also ends at a line break (unterminated).
        mutating func string(hashes: Int, multi: Bool) {
            let quotes: [Character] = multi ? ["\"", "\"", "\""] : ["\""]
            let pounds = [Character](repeating: "#", count: hashes)
            for _ in 0..<(hashes + quotes.count) { keep() }
            let close: [Character] = quotes + pounds
            let escape: [Character] = ["\\"] + pounds
            while i < s.count {
                if at(i, close) {
                    for _ in close { keep() }
                    return
                }
                if !multi && s[i].isNewline { return }
                if at(i, escape) {
                    for _ in escape { inString() }
                    if i < s.count && s[i] == "(" {
                        keep()
                        code(interpolation: true)
                    } else if i < s.count && (multi || !s[i].isNewline) {
                        inString()
                    }
                    continue
                }
                inString()
            }
        }
    }

    /// Where the body of the first declaration whose line matches `decl` (a regex on code, for example
    /// `func progress\(`) lies, in characters: from the start of that line to the brace that closes the first `{` after
    /// it, braces counted on code. Nil if not found or not closed.
    static func bodyRange(_ text: String, _ decl: String) throws -> ClosedRange<Int>? {
        let c: [Character] = Array(code(text))
        let re = try NSRegularExpression(pattern: decl)
        var lineStart = 0
        for line in Self.lines(String(c)) {
            if re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil {
                return braced(c, from: lineStart)
            }
            lineStart += line.count + 1
        }
        return nil
    }

    /// The body (as `bodyRange`) with comments and strings blanked.
    static func body(_ text: String, _ decl: String) throws -> String? {
        guard let r = try bodyRange(text, decl) else { return nil }
        return String(Array(code(text))[r])
    }

    /// The characters `r` of `text` (a `bodyRange` result on the raw text).
    static func slice(_ text: String, _ r: ClosedRange<Int>) -> String {
        String(Array(text)[r])
    }

    /// The lines of `text`, split at every line break character (so a line N here is line N of an editor).
    static func lines(_ text: String) -> [String] {
        var out: [String] = []
        var cur = ""
        for c in text {
            if c.isNewline {
                out.append(cur)
                cur = ""
            } else {
                cur.append(c)
            }
        }
        out.append(cur)
        return out
    }

    private static func braced(_ c: [Character], from: Int) -> ClosedRange<Int>? {
        var depth = 0
        var opened = false
        var i = from
        while i < c.count {
            if c[i] == "{" {
                depth += 1
                opened = true
            } else if c[i] == "}" {
                depth -= 1
                if opened && depth == 0 { return from...i }
            }
            i += 1
        }
        return nil
    }

    /// Forbidden reads (A.2 as tightened in legacy-readers.json): every use of a name as a whole identifier in code (not a
    /// comment or string) unless the member chain it ends is rooted at one of `roots`. `frame.ride.nextStop` passes with
    /// roots ["frame"]; `nextStop`, `self.nextStop`, `trip.shownArrival` and `$0.nextStop` fail. A name written with a
    /// leading dot (".eta") counts only as a member read: `s?.eta` fails, a bare `eta` (a local) passes (as Android's
    /// SourceScan.kt). "line N: <line>" per hit.
    static func reads(_ text: String, _ names: [String], roots: [String] = ["frame"]) throws -> [String] {
        let codeLines = Self.lines(code(text))
        let raw = Self.lines(text)
        var hits: [String] = []
        for (ln, line) in codeLines.enumerated() {
            let chars: [Character] = Array(line)
            for entry in names {
                let member: Bool = entry.hasPrefix(".")
                let name: String = member ? String(entry.dropFirst()) : entry
                let pattern = "(?<![A-Za-z0-9_$])" + NSRegularExpression.escapedPattern(for: name) + "(?![A-Za-z0-9_])"
                let re = try NSRegularExpression(pattern: pattern)
                for m in re.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                    guard let r = Range(m.range, in: line) else { continue }
                    let at = line.distance(from: line.startIndex, to: r.lowerBound)
                    let rooted: String? = root(chars, at)
                    if member && rooted == nil { continue }
                    if rooted == nil || !roots.contains(rooted ?? "") {
                        let shown = ln < raw.count ? raw[ln].trimmingCharacters(in: .whitespaces) : ""
                        let hit = "line \(ln + 1): " + shown
                        if !hits.contains(hit) { hits.append(hit) }
                    }
                }
            }
        }
        return hits
    }

    /// The first identifier of the member chain that ends just before character `at` (`a.b?.c!.` gives a); nil for a
    /// bare name, "?" when the chain starts at a call or subscript result.
    static func root(_ line: String, _ at: Int) -> String? {
        root(Array(line), at)
    }

    static func root(_ line: [Character], _ at: Int) -> String? {
        var i = at
        var found: String?
        while true {
            var j = i
            if j >= 1 && line[j - 1] == "." { j -= 1 } else { return found }
            while j >= 1 && (line[j - 1] == "?" || line[j - 1] == "!") { j -= 1 }
            while j >= 1 && line[j - 1] == " " { j -= 1 }
            let end = j
            while j >= 1 && isWord(line[j - 1]) { j -= 1 }
            if j == end { return "?" }
            found = String(line[j..<end])
            i = j
        }
    }

    private static func isWord(_ c: Character) -> Bool {
        c.isLetter || c.isNumber || c == "_" || c == "$"
    }

    /// The call lines (1-based) of `pattern` (A.3 count): matching lines, leaving out definition lines (func/fun) and
    /// whole-line comments.
    static func sites(_ text: String, _ pattern: String) throws -> [Int] {
        let re = try NSRegularExpression(pattern: pattern)
        let def = try NSRegularExpression(pattern: "^\\s*(?:(?:public|private|internal|fileprivate|protected|override|open"
            + "|static|final|inline|suspend|@\\w+(?:\\([^)]*\\))?)\\s+)*(?:func|fun)\\s")
        let comment = try NSRegularExpression(pattern: "^\\s*(//|\\*|/\\*)")
        var out: [Int] = []
        for (k, line) in Self.lines(text).enumerated() {
            let r = NSRange(line.startIndex..., in: line)
            if comment.firstMatch(in: line, range: r) != nil || def.firstMatch(in: line, range: r) != nil { continue }
            if re.firstMatch(in: line, range: r) != nil { out.append(k + 1) }
        }
        return out
    }

    /// The A.3 tag of a call line: `// TC: <tag>` on that line, else on the line above (1-based `line`).
    static func tagOf(_ text: String, _ line: Int) -> String? {
        let all = Self.lines(text)
        guard let re = try? NSRegularExpression(pattern: "//\\s*TC:\\s*(.+?)\\s*$") else { return nil }
        for l in [line, line - 1] where l >= 1 && l <= all.count {
            let s = all[l - 1]
            if let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), let g = Range(m.range(at: 1), in: s) {
                return String(s[g])
            }
        }
        return nil
    }

    /// Whether a regular expression finds a match in `text`.
    static func finds(_ pattern: String, _ text: String) throws -> String? {
        let re = try NSRegularExpression(pattern: pattern)
        guard let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r = Range(m.range, in: text) else { return nil }
        return String(text[r])
    }
}
