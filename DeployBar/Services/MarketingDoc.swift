import Foundation
import ImageIO

// 마케팅 문서(docs/app-event.md · docs/nomination.md · docs/custom-pages/<slug>/page.md)를 읽는 한 가지 모양.
//
//   # 제목 (읽지 않음)
//
//   키: 값                 ← 첫 `##` 앞의 `키: 값` 줄 = 문서 전체에 걸리는 값
//   Badge: MAJOR_UPDATE      (한국어 · 영어 이름 다 받는다)
//
//   ## 한국어 (ko)         ← 절. 제목이 언어면 언어 절 (APPSTORE.md 와 같은 규칙)
//   ### 이름               ← 칸
//   본문
//
// `<!-- -->` 주석은 읽지 않는다. 모르는 키는 줄 번호와 함께 오류로 돌려준다 — 조용히 버리면
// 사람은 적어 둔 값이 올라간 줄 안다.
enum MarketingDoc {

    struct Section {
        let title: String
        let locale: String?
        var fields: [String: String] = [:]     // 정규화한 칸 이름 → 본문
        var body: String = ""                  // `###` 없이 바로 쓴 본문
    }

    struct Parsed {
        var header: [String: (value: String, line: Int)] = [:]   // 정규화한 키 → 값
        var sections: [Section] = []
    }

    static func read(_ path: String, locales: [String]) -> Parsed? {
        guard let body = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        return parse(body, locales: locales)
    }

    static func parse(_ text: String, locales: [String]) -> Parsed {
        var out = Parsed()
        var cur: Section?
        var field: String?
        var buf: [String] = []
        func flush() {
            let t = buf.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            buf = []
            guard var s = cur, !t.isEmpty else { return }
            if let f = field { s.fields[f] = t } else { s.body = t }
            cur = s
        }
        var inComment = false
        for (i, raw) in text.components(separatedBy: "\n").enumerated() {
            var line = raw
            // 주석 걷기 (여러 줄 포함). 줄 번호는 파일과 같게 둔다
            if inComment {
                guard let end = line.range(of: "-->") else { continue }
                line = String(line[end.upperBound...]); inComment = false
            }
            while let s = line.range(of: "<!--") {
                if let e = line.range(of: "-->", range: s.upperBound..<line.endIndex) {
                    line.removeSubrange(s.lowerBound..<e.upperBound)
                } else { line = String(line[..<s.lowerBound]); inComment = true }
            }
            if line.hasPrefix("## ") {
                flush(); field = nil
                if let c = cur { out.sections.append(c) }
                let title = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                cur = Section(title: title, locale: StoreMeta.sectionLocale(title, among: locales))
            } else if line.hasPrefix("###"), cur != nil {
                flush()
                field = key(String(line.drop { $0 == "#" }))
            } else if line.hasPrefix("# ") && cur == nil {
                continue
            } else if cur == nil {
                let t = line.trimmingCharacters(in: .whitespaces)
                guard !t.isEmpty, let colon = t.firstIndex(where: { $0 == ":" || $0 == "：" }) else { continue }
                let k = key(String(t[..<colon]))
                let v = String(t[t.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                if !k.isEmpty, !k.hasPrefix("http") { out.header[k] = (v, i + 1) }
            } else {
                buf.append(line)
            }
        }
        flush()
        if let c = cur { out.sections.append(c) }
        return out
    }

    /// 키 · 칸 이름 정규화 — 공백 · 괄호 · 하이픈을 걷고 소문자로 (`Short description` = `shortdescription`)
    static func key(_ s: String) -> String { Locales.normalizeName(s) }

    /// 여러 이름 중 처음 있는 값
    static func value(_ p: Parsed, _ names: [String]) -> String? {
        for n in names { if let v = p.header[key(n)]?.value, !v.isEmpty { return v } }
        return nil
    }

    static func field(_ s: Section, _ names: [String]) -> String? {
        for n in names { if let v = s.fields[key(n)], !v.isEmpty { return v } }
        return nil
    }

    /// 알아보는 키 밖의 것 — 줄 번호와 함께
    static func unknownKeys(_ p: Parsed, known: [String]) -> [String] {
        let k = Set(known.map(key))
        return p.header.filter { !k.contains($0.key) }.sorted { $0.value.line < $1.value.line }
            .map { "\($0.value.line)행: 모르는 키 '\($0.key)'" }
    }

    // ── 값 읽기 ──────────────────────────────────────────────────────────
    /// `2026-12-07` · `2026-12-07 10:00` · `2026-12-07T10:00:00+09:00`. 시간대가 없으면 이 Mac 의 시간대.
    static func date(_ s: String) -> Date? {
        let t = s.trimmingCharacters(in: .whitespaces)
        let iso = ISO8601DateFormatter()
        if let d = iso.date(from: t) { return d }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: t) { return d }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        for fmt in ["yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mmZZZZZ", "yyyy-MM-dd HH:mmZZZZZ", "yyyy-MM-dd"] {
            f.dateFormat = fmt
            if let d = f.date(from: t) { return d }
        }
        return nil
    }

    static func isoString(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.timeZone = TimeZone(identifier: "UTC")
        return f.string(from: d)
    }

    /// 사람이 읽는 날짜 — 이 Mac 의 시간대로 (`2026-12-07`). 올리는 값은 isoString(UTC)
    static func day(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: d).replacingOccurrences(of: " 00:00", with: "")
    }

    static func list(_ s: String?) -> [String] {
        (s ?? "").split(whereSeparator: { $0 == "," || $0 == "\n" || $0 == "、" })
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func bool(_ s: String?) -> Bool? {
        guard let s else { return nil }
        let k = key(s)
        if ["yes", "true", "y", "예", "네", "있음", "켜기", "on"].contains(k) { return true }
        if ["no", "false", "n", "아니오", "아니요", "없음", "끄기", "off"].contains(k) { return false }
        return nil
    }

    /// `ALL` · `전체` 면 nil(= 모든 나라), 아니면 대문자 코드 목록
    static func isAll(_ s: String?) -> Bool {
        guard let s else { return true }
        return ["all", "전체", "모든나라", "worldwide", "everywhere"].contains(key(s))
    }

    static func pixelSize(_ url: URL) -> (w: Int, h: Int)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (w, h)
    }

    static func fileSize(_ url: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0
    }

    static let imageExts: Set<String> = ["png", "jpg", "jpeg"]
    static let videoExts: Set<String> = ["mov", "mp4", "m4v"]

    /// 레포 안의 상대 경로 → 파일 (없으면 nil)
    static func file(_ dir: String, _ rel: String?) -> URL? {
        guard let rel, !rel.isEmpty else { return nil }
        let line = rel.split(separator: "\n").first.map(String.init) ?? rel
        let clean = line.trimmingCharacters(in: CharacterSet(charactersIn: " `"))
        let path = clean.hasPrefix("/") ? clean : (dir as NSString).appendingPathComponent(clean)
        return FileManager.default.fileExists(atPath: path) ? URL(fileURLWithPath: path) : nil
    }
}
