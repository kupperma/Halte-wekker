import XCTest

/// (0.44.0, overhaul phase 1) The generated Shared/Tokens.swift against design/tokens.json (Android TokensTest reads
/// the same file): every value, the radius rule (inner = outer − padding), text contrast ≥ 4.5:1, the motion limit.
final class TokensTests: XCTestCase {
    private var t: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = Bundle(for: Self.self).url(forResource: "tokens", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../design/tokens.json")
        t = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private func obj(_ o: Any?) -> [String: Any] { o as? [String: Any] ?? [:] }
    private func num(_ o: Any?) -> Double? { (o as? NSNumber)?.doubleValue }
    private func hex(_ s: Any?) -> UInt32? {
        guard let s = s as? String, s.hasPrefix("#"), s.count == 7 else { return nil }
        return UInt32(s.dropFirst(), radix: 16)
    }

    func test_colours_match() throws {
        let c = obj(t["color"])
        for m in ["light", "dark"] {
            let p = obj(c[m])
            XCTAssertGreaterThanOrEqual(p.count, 14)
            XCTAssertEqual(Mirror(reflecting: m == "dark" ? HWTokens.dark : HWTokens.light).children.count, p.count, "\(m): a colour missing or extra")
            for (k, v) in p {
                XCTAssertEqual(HWTokens.color(m, k), hex(v), "\(m).\(k)")
            }
        }
    }

    func test_modes_match() throws {
        let ms = obj(t["mode"])
        XCTAssertEqual(Set(ms.keys), Set(HWTokens.modes.keys))
        for (k, v) in ms {
            let o = obj(v)
            let g = try XCTUnwrap(HWTokens.modes[k])
            XCTAssertEqual(g.fill, hex(o["fill"]), k)
            XCTAssertEqual(g.fillDark, hex(o["fillDark"]), k)
            XCTAssertEqual(g.text, hex(o["text"]), k)
        }
        // the contrast fix: dark text on the bus and sprinter chips
        XCTAssertEqual(HWTokens.bus.text, 0x14171A)
        XCTAssertEqual(HWTokens.train.text, 0x14171A)
        // (0.54.22) one train token: NS blue for every NS train (the intercity was indigo)
        XCTAssertEqual(HWTokens.train.fill, 0x0A93B5)
    }

    func test_type_space_radius_elevation_motion_icon_match() throws {
        let ty = obj(t["type"])
        XCTAssertEqual(Set(ty.keys), Set(HWTokens.types.keys))
        for (k, v) in ty {
            let o = obj(v), g = try XCTUnwrap(HWTokens.types[k])
            XCTAssertEqual(g.size, num(o["size"]), k); XCTAssertEqual(g.line, num(o["line"]), k)
            XCTAssertEqual(g.weight, o["weight"] as? String, k); XCTAssertEqual(g.ios, o["ios"] as? String, k)
            XCTAssertEqual(g.rounded, o["rounded"] as? Bool ?? false, k)
        }
        let sp = obj(t["space"])
        XCTAssertEqual(Set(sp.keys), Set(HWTokens.spaces.keys))
        for (k, v) in sp { XCTAssertEqual(HWTokens.spaces[k], num(v), k) }
        var ra = obj(t["radius"]); ra["pairs"] = nil
        XCTAssertEqual(Set(ra.keys), Set(HWTokens.radii.keys))
        for (k, v) in ra { XCTAssertEqual(HWTokens.radii[k], num(v), k) }
        let el = obj(t["elevation"])
        XCTAssertEqual(Set(el.keys), Set(HWTokens.elevations.keys))
        for (k, v) in el {
            let o = obj(v), g = try XCTUnwrap(HWTokens.elevations[k])
            XCTAssertEqual(g.blur, num(o["blur"])); XCTAssertEqual(g.y, num(o["y"])); XCTAssertEqual(g.opacity, num(o["opacity"])); XCTAssertEqual(g.dp, num(o["dp"]))
        }
        var mo = obj(t["motion"]); let maxMs = try XCTUnwrap(num(mo["maxMs"])); mo["maxMs"] = nil
        XCTAssertEqual(HWTokens.motion_maxMs, maxMs)
        XCTAssertEqual(Set(mo.keys), Set(HWTokens.motions.keys))
        for (k, v) in mo {
            let o = obj(v), g = try XCTUnwrap(HWTokens.motions[k])
            XCTAssertEqual(g.ms, num(o["ms"]), k); XCTAssertEqual(g.spring, o["spring"] as? Bool ?? false, k)
            XCTAssertEqual(g.damping, num(o["damping"]) ?? 1, k); XCTAssertEqual(g.scale, num(o["scale"]) ?? 1, k)
            // Doherty: an eased animation (not a spring) never runs over the limit
            if !g.spring { XCTAssertLessThanOrEqual(g.ms, maxMs, k) }
        }
        let ic = obj(t["icon"])
        XCTAssertEqual(Set(ic.keys), Set(HWTokens.icons.keys))
        for (k, v) in ic { XCTAssertEqual(HWTokens.icons[k], num(v), k) }
        XCTAssertGreaterThanOrEqual(HWTokens.space_hit, 44)
        XCTAssertEqual(HWTokens.space_edge, 16)
    }

    /// Inner radius = outer radius − padding, for every nested pair.
    func test_radius_rule() throws {
        let pairs = try XCTUnwrap(obj(t["radius"])["pairs"] as? [[String: Any]])
        XCTAssertEqual(pairs.count, HWTokens.radiusPairs.count)
        for (p, g) in zip(pairs, HWTokens.radiusPairs) {
            XCTAssertEqual(g.name, p["name"] as? String)
            XCTAssertEqual(g.outer, num(p["outer"])); XCTAssertEqual(g.padding, num(p["padding"])); XCTAssertEqual(g.inner, num(p["inner"]))
            XCTAssertEqual(g.inner, g.outer - g.padding, g.name)
            XCTAssertEqual(HWTokens.radii[g.name], g.outer, g.name)
        }
    }

    /// WCAG relative luminance and contrast.
    static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        func lum(_ c: UInt32) -> Double {
            let ch: [Double] = [Double((c >> 16) & 0xff), Double((c >> 8) & 0xff), Double(c & 0xff)].map { v in
                let x = v / 255
                return x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * ch[0] + 0.7152 * ch[1] + 0.0722 * ch[2]
        }
        let la = lum(a), lb = lum(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    func test_contrast_AA() throws {
        XCTAssertEqual(Self.contrast(0x000000, 0xFFFFFF), 21, accuracy: 0.01)
        let pairs = try XCTUnwrap(obj(t["contrast"])["pairs"] as? [[String]])
        XCTAssertGreaterThanOrEqual(pairs.count, 15)
        for m in ["light", "dark"] {
            for p in pairs {
                let fg = try XCTUnwrap(HWTokens.color(m, p[0]), p[0]), bg = try XCTUnwrap(HWTokens.color(m, p[1]), p[1])
                XCTAssertGreaterThanOrEqual(Self.contrast(fg, bg), 4.5, "\(m): \(p[0]) on \(p[1])")
            }
        }
        for (k, g) in HWTokens.modes {
            XCTAssertGreaterThanOrEqual(Self.contrast(g.text, g.fill), 4.5, "\(k) chip")
            XCTAssertGreaterThanOrEqual(Self.contrast(g.text, g.fillDark), 4.5, "\(k) chip, dark")
        }
    }
}
