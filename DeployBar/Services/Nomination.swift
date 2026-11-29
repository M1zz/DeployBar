import Foundation

// App Store 피처링 추천(Featuring Nominations) — 원본은 레포의 `docs/nomination.md`.
// 편집팀이 읽는 글이라 영어로 쓴다. 앱에 실제로 있는 것만 쓴다.
//
//   # Featuring nomination
//
//   Name: Fire Tracker for Mac             ← 추천 이름 (스토어에서 이 추천을 찾는 열쇠)
//   Type: APP_LAUNCH                        ← APP_LAUNCH · APP_ENHANCEMENTS · NEW_CONTENT
//   Publish start: 2026-12-07               ← 출시(공개) 예정일
//   Publish end:                            (선택)
//   Devices: MAC                            ← IPHONE · IPAD · MAC · APPLE_WATCH · APPLE_TV · VISION (선택)
//   Locales: en-US, ko                      (선택)
//   Territories: ALL                        (선택 — 또는 USA, KOR …)
//   Related apps: com.leeo.other            (선택 — 이 앱은 늘 들어간다)
//   Supplemental materials: https://…       (선택)
//   In-app events: no                       (선택)
//   Select markets first: no                (선택)
//   Pre-order: no                           (선택)
//   Version: 2026.48.1                      (선택 — 배포가 이 버전을 낼 때만 자동으로 낸다)
//   Platform: macos                         (선택 — 이 플랫폼 배포에서만 자동으로 낸다)
//
//   ## Description
//   편집팀에게 하는 설명
//
//   ## Notes
//   (선택)
//
// 배포는 심사 제출을 마친 뒤 이 파일이 있고 같은 이름의 추천을 아직 내지 않았으면 낸다. 실패해도 배포는 성공이다.
enum Nomination {

    static let relPath = "docs/nomination.md"
    static let types = ["APP_LAUNCH", "APP_ENHANCEMENTS", "NEW_CONTENT"]
    static let devices = ["IPHONE", "IPAD", "APPLE_TV", "APPLE_WATCH", "MAC", "VISION"]

    struct Spec {
        var name = "", type = "", description = "", notes: String?
        var publishStart: Date?, publishEnd: Date?
        var devices: [String]?, locales: [String]?, territories: [String]?
        var relatedBundleIds: [String] = [], supplemental: [String]?
        var hasInAppEvents: Bool?, selectMarketsFirst: Bool?, preOrder: Bool?
        var version: String?, platform: Platform?
    }
    struct Found { var spec: Spec; var errors: [String]; var notes: [String] }

    static let headerKeys = ["name", "type", "publish start", "publish end", "devices", "locales", "territories",
                             "related apps", "supplemental materials", "in-app events", "select markets first",
                             "pre-order", "version", "platform"]

    static func read(_ dir: String) -> Found? {
        guard let p = MarketingDoc.read((dir as NSString).appendingPathComponent(relPath), locales: []) else { return nil }
        var errors = MarketingDoc.unknownKeys(p, known: headerKeys)
        var notes: [String] = []
        var s = Spec()
        func v(_ n: String) -> String? { MarketingDoc.value(p, [n]) }
        s.name = v("name") ?? ""
        if s.name.isEmpty { errors.append("`Name:` 이 없습니다") }
        let t = (v("type") ?? "").uppercased().replacingOccurrences(of: " ", with: "_")
        if types.contains(t) { s.type = t } else { errors.append("`Type:` 은 \(types.joined(separator: " · ")) 중 하나입니다 (지금: '\(t)')") }
        if let raw = v("publish start") {
            s.publishStart = MarketingDoc.date(raw)
            if s.publishStart == nil { errors.append("Publish start '\(raw)' 를 날짜로 읽지 못했습니다") }
        } else { errors.append("`Publish start:` 가 없습니다 — 출시(공개) 예정일") }
        if let raw = v("publish end") {
            s.publishEnd = MarketingDoc.date(raw)
            if s.publishEnd == nil { errors.append("Publish end '\(raw)' 를 날짜로 읽지 못했습니다") }
        }
        if let a = s.publishStart {
            if a < Date() { errors.append("Publish start 가 이미 지났습니다") }
            else if a.timeIntervalSinceNow < 14 * 86400 {
                notes.append("공개까지 \(Int(a.timeIntervalSinceNow / 86400) + 1)일 — 애플은 가능한 한 일찍(몇 주 앞서) 내기를 권합니다")
            }
            if let b = s.publishEnd, b <= a { errors.append("Publish end 가 시작보다 빠릅니다") }
        }
        if let raw = v("devices") {
            let ds = MarketingDoc.list(raw).map { $0.uppercased().replacingOccurrences(of: " ", with: "_") }
            let bad = ds.filter { !devices.contains($0) }
            if !bad.isEmpty { errors.append("Devices 에 모르는 값: \(bad.joined(separator: ", ")) — \(devices.joined(separator: " · "))") }
            s.devices = ds
        }
        if let raw = v("locales") { s.locales = MarketingDoc.list(raw).map(Locales.ascCode) }
        if let raw = v("territories"), !MarketingDoc.isAll(raw) { s.territories = MarketingDoc.list(raw).map { $0.uppercased() } }
        s.relatedBundleIds = MarketingDoc.list(v("related apps"))
        if let raw = v("supplemental materials") { s.supplemental = MarketingDoc.list(raw) }
        s.hasInAppEvents = MarketingDoc.bool(v("in-app events"))
        s.selectMarketsFirst = MarketingDoc.bool(v("select markets first"))
        s.preOrder = MarketingDoc.bool(v("pre-order"))
        s.version = v("version")
        if let raw = v("platform") {
            s.platform = Platform.parse(raw)
            if s.platform == nil { errors.append("Platform '\(raw)' — ios · macos · visionos") }
        }
        let k = MarketingDoc.key
        s.description = p.sections.first { k($0.title) == "description" || k($0.title) == "설명" }?.body ?? ""
        s.notes = p.sections.first { k($0.title) == "notes" || k($0.title) == "메모" }?.body
        if s.description.isEmpty { errors.append("`## Description` 절이 비었습니다 — 편집팀이 읽는 설명") }
        if Localization.hasHangul(s.description + (s.notes ?? "") + s.name) {
            notes.append("한글이 섞여 있습니다 — 편집팀은 영어로 읽습니다")
        }
        return Found(spec: s, errors: errors, notes: notes)
    }

    struct Outcome { var message: String; var id: String?; var state: String?; var warning: Bool }

    /// - check: 아무것도 쓰지 않고 무엇을 할지만
    /// - force: 버전 · 플랫폼 조건을 따지지 않는다 (`--nominate` 를 사람이 부를 때)
    static func submit(_ app: ManagedApp, appId: String, check: Bool, version: String? = nil,
                       platform: Platform? = nil) async -> Outcome {
        guard let f = read(app.path) else { return Outcome(message: "\(relPath) 없음", id: nil, state: nil, warning: false) }
        guard f.errors.isEmpty else {
            return Outcome(message: "피처링 추천 — \(relPath) 에 고칠 곳 \(f.errors.count)개: " + f.errors.joined(separator: " / "),
                           id: nil, state: nil, warning: true)
        }
        let s = f.spec
        if let want = s.version, let v = version, want != v {
            return Outcome(message: "피처링 추천은 v\(want) 용 — 이번(v\(v))에는 내지 않음", id: nil, state: nil, warning: false)
        }
        if let want = s.platform, let p = platform, want != p {
            return Outcome(message: "피처링 추천은 \(want.rawValue) 배포에서 냄", id: nil, state: nil, warning: false)
        }
        do {
            let existing = try await ASCClient.nominations(appId: appId).first { $0.s("name") == s.name }
            if let e = existing, e.s("state") == "SUBMITTED" {
                return Outcome(message: "피처링 추천 '\(s.name)' 은 이미 냈습니다 (\(e.s("submittedDate") ?? "?"))",
                               id: e.id, state: "SUBMITTED", warning: false)
            }
            var related = [appId]
            for b in s.relatedBundleIds {
                if b.allSatisfy(\.isNumber) { related.append(b) }
                else if let id = try await ASCClient.appId(bundleId: b) { related.append(id) }
                else { return Outcome(message: "Related apps 의 \(b) 를 App Store Connect 에서 찾지 못했습니다", id: nil, state: nil, warning: true) }
            }
            var a: [String: Any] = ["name": s.name, "type": s.type, "description": s.description, "submitted": true,
                                    "publishStartDate": MarketingDoc.isoString(s.publishStart!)]
            if let x = s.publishEnd { a["publishEndDate"] = MarketingDoc.isoString(x) }
            if let x = s.devices { a["deviceFamilies"] = x }
            if let x = s.locales { a["locales"] = x }
            if let x = s.supplemental { a["supplementalMaterialsUris"] = x }
            if let x = s.hasInAppEvents { a["hasInAppEvents"] = x }
            if let x = s.selectMarketsFirst { a["launchInSelectMarketsFirst"] = x }
            if let x = s.preOrder { a["preOrderEnabled"] = x }
            if let x = s.notes { a["notes"] = x }
            var rels: [String: Any] = ["relatedApps": ["data": Array(Set(related)).map { ["type": "apps", "id": $0] }]]
            if let t = s.territories { rels["supportedTerritories"] = ["data": t.map { ["type": "territories", "id": $0] }] }
            if check {
                let what = existing == nil ? "새로 내기" : "초안(\(existing!.id))을 고쳐 내기"
                return Outcome(message: "피처링 추천 '\(s.name)' \(s.type) · 공개 \(MarketingDoc.day(s.publishStart!)) — \(what) (미리보기)",
                               id: existing?.id, state: existing?.s("state"), warning: false)
            }
            let r: ASCClient.Res?
            if let e = existing {
                r = try await ASCClient.send("PATCH", "/v1/nominations/\(e.id)",
                                             ["type": "nominations", "id": e.id, "attributes": a, "relationships": rels])
            } else {
                r = try await ASCClient.send("POST", "/v1/nominations",
                                             ["type": "nominations", "attributes": a, "relationships": rels])
            }
            return Outcome(message: "피처링 추천 '\(s.name)' 을 냈습니다", id: r?.id ?? existing?.id,
                           state: r?.s("state") ?? "SUBMITTED", warning: false)
        } catch {
            return Outcome(message: "피처링 추천을 내지 못했습니다: \(StorePublish.reason(error))", id: nil, state: nil, warning: true)
        }
    }
}
