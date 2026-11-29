import Foundation

// 인앱 이벤트 — 원본은 레포의 `docs/app-event.md`.
//
//   # 인앱 이벤트
//
//   참조 이름: winter-2026           ← 스토어에서 이벤트를 찾는 열쇠. 바꾸면 새 이벤트가 된다
//   배지: MAJOR_UPDATE               ← LIVE_EVENT · PREMIERE · CHALLENGE · COMPETITION · NEW_SEASON · MAJOR_UPDATE · SPECIAL_EVENT
//   목적: ATTRACT_NEW_USERS          ← APPROPRIATE_FOR_ALL_USERS · ATTRACT_NEW_USERS · KEEP_ACTIVE_USERS_INFORMED · BRING_BACK_LAPSED_USERS
//   우선순위: NORMAL                 ← HIGH · NORMAL
//   공개: 2026-12-07                 ← 스토어에 보이기 시작 (시작보다 14일 넘게 앞설 수 없다)
//   시작: 2026-12-07 10:00
//   끝: 2026-12-21 23:59             ← 시작에서 31일 안
//   지역: 전체                       ← 또는 KOR, USA, JPN
//   딥 링크: myapp://event           (선택)
//   구입 조건: 구독 필요             (선택)
//   기본 언어: ko                    (선택 — 없으면 첫 언어 절)
//
//   ## 한국어 (ko)
//   ### 이름          (30자)
//   ### 짧은 설명     (50자)
//   ### 긴 설명       (120자)
//   ### 카드          docs/app-event/ko/card.png    1920×1080 (영상이면 .mov/.mp4)
//   ### 상세          docs/app-event/ko/details.png 1080×1920
//
// 그림 칸을 비우면 `docs/app-event/<언어>/card.*` · `details.*`, 그다음 `docs/app-event/card.*` 를 찾는다.
//
// 배포는 이 파일이 있으면 이벤트를 만들거나 고치고(심사 전 상태일 때만), 심사 제출에 같이 싣는다.
// **이벤트 문제로 배포를 실패시키지 않는다** — 모두 경고로 남는다.
enum AppEvent {

    static let relPath = "docs/app-event.md"
    static let mediaDir = "docs/app-event"

    static let badges = ["LIVE_EVENT", "PREMIERE", "CHALLENGE", "COMPETITION", "NEW_SEASON", "MAJOR_UPDATE", "SPECIAL_EVENT"]
    static let purposes = ["APPROPRIATE_FOR_ALL_USERS", "ATTRACT_NEW_USERS", "KEEP_ACTIVE_USERS_INFORMED", "BRING_BACK_LAPSED_USERS"]
    /// 애플이 고칠 수 있게 두는 상태. 이 밖(심사 중 · 승인 · 게시 · 지남)은 손대지 않는다
    static let editableStates: Set<String> = ["DRAFT", "READY_FOR_REVIEW", "REJECTED"]
    /// 심사에 실을 수 있는 상태
    static let submittableStates: Set<String> = ["DRAFT", "READY_FOR_REVIEW", "REJECTED"]

    /// 글자 수 한도 (App Store Connect ▸ 인앱 이벤트 화면과 같다)
    static let nameLimit = 30, shortLimit = 50, longLimit = 120
    /// 이벤트 카드 16:9 · 상세 페이지 9:16
    static let cardSize = (w: 1920, h: 1080), detailsSize = (w: 1080, h: 1920)

    struct Media { let file: URL; var isVideo: Bool { MarketingDoc.videoExts.contains(file.pathExtension.lowercased()) } }
    struct Loc {
        let locale: String          // ASC 코드
        var name = "", short = "", long = ""
        var card: Media?, details: Media?
    }
    struct Spec {
        var referenceName = ""
        var badge: String?, purpose: String?, priority: String?
        var deepLink: String?, purchaseRequirement: String?, primaryLocale: String?
        var publishStart: Date?, eventStart: Date?, eventEnd: Date?
        var territories: [String]?          // nil = 전체
        var locales: [Loc] = []
    }
    struct Found { var spec: Spec; var errors: [String]; var notes: [String] }

    static let headerKeys = ["참조 이름", "reference name", "referenceName", "배지", "badge", "목적", "purpose",
                             "우선순위", "priority", "딥 링크", "deep link", "deepLink", "구입 조건", "purchase requirement",
                             "purchaseRequirement", "기본 언어", "primary locale", "primaryLocale", "공개", "publish start",
                             "publishStart", "시작", "start", "event start", "eventStart", "끝", "end", "event end", "eventEnd",
                             "지역", "territories"]

    // ── 읽기 · 검사 (네트워크 없음) ──────────────────────────────────────
    static func read(_ dir: String, locales: [String]) -> Found? {
        let path = (dir as NSString).appendingPathComponent(relPath)
        guard let p = MarketingDoc.read(path, locales: locales) else { return nil }
        var errors = MarketingDoc.unknownKeys(p, known: headerKeys)
        var notes: [String] = []
        var s = Spec()
        func v(_ n: [String]) -> String? { MarketingDoc.value(p, n) }
        s.referenceName = v(["참조 이름", "reference name"]) ?? ""
        if s.referenceName.isEmpty { errors.append("`참조 이름:` 이 없습니다 — 스토어에서 이 이벤트를 찾는 열쇠입니다") }
        func pick(_ raw: String?, _ allowed: [String], _ label: String) -> String? {
            guard let raw else { return nil }
            let up = raw.uppercased().replacingOccurrences(of: " ", with: "_")
            if allowed.contains(up) { return up }
            errors.append("\(label) '\(raw)' 는 애플 값이 아닙니다 — \(allowed.joined(separator: " · "))")
            return nil
        }
        s.badge = pick(v(["배지", "badge"]), badges, "배지")
        s.purpose = pick(v(["목적", "purpose"]), purposes, "목적")
        s.priority = pick(v(["우선순위", "priority"]), ["HIGH", "NORMAL"], "우선순위")
        if s.badge == nil, v(["배지", "badge"]) == nil { errors.append("`배지:` 가 없습니다 — \(badges.joined(separator: " · "))") }
        if s.purpose == nil, v(["목적", "purpose"]) == nil { errors.append("`목적:` 이 없습니다 — \(purposes.joined(separator: " · "))") }
        s.deepLink = v(["딥 링크", "deep link"])
        s.purchaseRequirement = v(["구입 조건", "purchase requirement"])
        func d(_ n: [String], _ label: String) -> Date? {
            guard let raw = v(n) else { errors.append("`\(label):` 이 없습니다"); return nil }
            guard let x = MarketingDoc.date(raw) else { errors.append("\(label) '\(raw)' 를 날짜로 읽지 못했습니다 — 2026-12-07 또는 2026-12-07 10:00"); return nil }
            return x
        }
        s.publishStart = d(["공개", "publish start"], "공개")
        s.eventStart = d(["시작", "event start", "start"], "시작")
        s.eventEnd = d(["끝", "event end", "end"], "끝")
        if let a = s.publishStart, let b = s.eventStart, let c = s.eventEnd {
            if a > b { errors.append("공개가 시작보다 늦습니다") }
            if b.timeIntervalSince(a) > 14 * 86400 { errors.append("공개는 시작보다 14일 넘게 앞설 수 없습니다") }
            if c <= b { errors.append("끝이 시작보다 빠릅니다") }
            if c.timeIntervalSince(b) > 31 * 86400 { errors.append("이벤트는 31일을 넘을 수 없습니다") }
            if c < Date() { notes.append("끝이 이미 지났습니다 — 올리지 않습니다") }
        }
        let terr = v(["지역", "territories"])
        s.territories = MarketingDoc.isAll(terr) ? nil : MarketingDoc.list(terr).map { $0.uppercased() }

        for sec in p.sections {
            guard let loc = sec.locale else { errors.append("절 '\(sec.title)' 가 어느 언어인지 모릅니다 — `## 한국어 (ko)` 처럼"); continue }
            let code = Locales.ascCode(loc)
            var l = Loc(locale: code)
            l.name = MarketingDoc.field(sec, ["이름", "name"]) ?? ""
            l.short = MarketingDoc.field(sec, ["짧은 설명", "short description", "shortDescription"]) ?? ""
            l.long = MarketingDoc.field(sec, ["긴 설명", "long description", "longDescription"]) ?? ""
            let tag = Locales.displayName(code)
            for (text, limit, label) in [(l.name, nameLimit, "이름"), (l.short, shortLimit, "짧은 설명"), (l.long, longLimit, "긴 설명")] {
                if text.isEmpty { errors.append("\(tag) — \(label) 이 비었습니다") }
                else if text.count > limit { errors.append("\(tag) — \(label) \(text.count)자 (\(limit)자까지)") }
            }
            l.card = media(dir, MarketingDoc.field(sec, ["카드", "card", "event card"]), loc: loc, base: "card")
            l.details = media(dir, MarketingDoc.field(sec, ["상세", "details", "details page"]), loc: loc, base: "details")
            for (m, want, label) in [(l.card, cardSize, "카드(1920×1080)"), (l.details, detailsSize, "상세(1080×1920)")] {
                guard let m else { errors.append("\(tag) — \(label) 그림이 없습니다 (`\(mediaDir)/\(loc)/\(label.hasPrefix("카드") ? "card" : "details").png`)"); continue }
                if m.isVideo { continue }
                if let px = MarketingDoc.pixelSize(m.file), (px.w, px.h) != (want.w, want.h) {
                    errors.append("\(tag) — \(m.file.lastPathComponent) \(px.w)×\(px.h), \(label) 이어야 합니다")
                }
            }
            s.locales.append(l)
        }
        if s.locales.isEmpty { errors.append("언어 절이 없습니다 — `## 한국어 (ko)` 아래 `### 이름` · `### 짧은 설명` · `### 긴 설명`") }
        if let raw = v(["기본 언어", "primary locale"]) {
            let code = Locales.ascCode(StoreMeta.sectionLocale(raw, among: locales) ?? raw)
            if !s.locales.contains(where: { $0.locale == code }) { errors.append("기본 언어 '\(raw)' 의 절이 없습니다") }
            s.primaryLocale = code
        } else { s.primaryLocale = s.locales.first?.locale }
        return Found(spec: s, errors: errors, notes: notes)
    }

    private static func media(_ dir: String, _ written: String?, loc: String, base: String) -> Media? {
        if let f = MarketingDoc.file(dir, written) { return Media(file: f) }
        let exts = Array(MarketingDoc.imageExts) + Array(MarketingDoc.videoExts)
        for sub in ["\(mediaDir)/\(loc)", "\(mediaDir)/\(Locales.ascCode(loc))", mediaDir] {
            for e in exts {
                if let f = MarketingDoc.file(dir, "\(sub)/\(base).\(e)") { return Media(file: f) }
            }
        }
        return nil
    }

    // ── 스토어에 맞추기 ────────────────────────────────────────────────
    struct Outcome {
        var changed: [String] = [], kept: [String] = [], warnings: [String] = []
        var eventId: String?, state: String?
    }

    /// 던지지 않는다 — 문제는 모두 warnings 로 (배포를 이벤트 때문에 깨지 않는다)
    static func sync(appId: String, dir: String, found: Found, dryRun: Bool,
                     onLog: (String) -> Void = { _ in }) async -> Outcome {
        var o = Outcome()
        let s = found.spec
        if !found.errors.isEmpty {
            o.warnings.append("인앱 이벤트 — \(relPath) 에 고칠 곳 \(found.errors.count)개라 올리지 않았습니다: " + found.errors.prefix(3).joined(separator: " / "))
            return o
        }
        if let end = s.eventEnd, end < Date() { o.kept.append("인앱 이벤트 '\(s.referenceName)' 는 끝났습니다 — 건드리지 않음"); return o }
        do {
            let live = try await ASCClient.appEvents(appId: appId).first { $0.s("referenceName") == s.referenceName }
            var attrs: [String: Any] = ["referenceName": s.referenceName]
            if let x = s.badge { attrs["badge"] = x }
            if let x = s.purpose { attrs["purpose"] = x }
            attrs["priority"] = s.priority ?? "NORMAL"
            if let x = s.deepLink { attrs["deepLink"] = x }
            if let x = s.purchaseRequirement { attrs["purchaseRequirement"] = x }
            if let x = s.primaryLocale { attrs["primaryLocale"] = x }
            var territories = s.territories ?? []
            if s.territories == nil { territories = try await ASCClient.allTerritories() }
            attrs["territorySchedules"] = [[
                "territories": territories,
                "publishStart": MarketingDoc.isoString(s.publishStart!),
                "eventStart": MarketingDoc.isoString(s.eventStart!),
                "eventEnd": MarketingDoc.isoString(s.eventEnd!),
            ]]

            let eventId: String
            if let live {
                let state = live.s("eventState") ?? "?"
                o.eventId = live.id; o.state = state
                guard editableStates.contains(state) else {
                    o.kept.append("인앱 이벤트 '\(s.referenceName)' 는 \(state) — 고치려면 참조 이름을 바꿔 새 이벤트로")
                    return o
                }
                if sameEvent(live, attrs) {
                    o.kept.append("인앱 이벤트 설정은 같습니다")
                } else if dryRun {
                    o.changed.append("인앱 이벤트 '\(s.referenceName)' 설정 고침 (미리보기)")
                } else {
                    var a = attrs; a.removeValue(forKey: "referenceName")
                    try await ASCClient.send("PATCH", "/v1/appEvents/\(live.id)", ["type": "appEvents", "id": live.id, "attributes": a])
                    o.changed.append("인앱 이벤트 '\(s.referenceName)' 설정 고침")
                }
                eventId = live.id
            } else if dryRun {
                o.changed.append("인앱 이벤트 '\(s.referenceName)' 새로 만듦 · \(s.locales.count)개 언어 (미리보기)")
                return o
            } else {
                guard let made = try await ASCClient.send("POST", "/v1/appEvents", [
                    "type": "appEvents", "attributes": attrs,
                    "relationships": ["app": ASCClient.link("apps", appId)],
                ]) else { o.warnings.append("인앱 이벤트를 만들지 못했습니다 (빈 응답)"); return o }
                eventId = made.id; o.eventId = made.id; o.state = made.s("eventState") ?? "DRAFT"
                o.changed.append("인앱 이벤트 '\(s.referenceName)' 만듦")
                onLog("🎪 인앱 이벤트 '\(s.referenceName)' 만듦")
            }

            // 언어 칸
            let locs = try await ASCClient.appEventLocalizations(eventId: eventId)
            for l in s.locales {
                let tag = Locales.displayName(l.locale)
                let want: [String: String] = ["name": l.name, "shortDescription": l.short, "longDescription": l.long]
                var locId: String
                if let cur = locs.first(where: { $0.s("locale")?.caseInsensitiveCompare(l.locale) == .orderedSame }) {
                    locId = cur.id
                    let diff = want.filter { cur.s($0.key) != $0.value }
                    if diff.isEmpty { o.kept.append("이벤트 \(tag) 글 같음") }
                    else if dryRun { o.changed.append("이벤트 \(tag) 글 고침 (미리보기)") }
                    else {
                        try await ASCClient.send("PATCH", "/v1/appEventLocalizations/\(cur.id)",
                                                 ["type": "appEventLocalizations", "id": cur.id, "attributes": diff])
                        o.changed.append("이벤트 \(tag) 글 고침")
                    }
                } else if dryRun {
                    o.changed.append("이벤트 \(tag) 글 · 그림 올림 (미리보기)"); continue
                } else {
                    var a: [String: Any] = want; a["locale"] = l.locale
                    guard let made = try await ASCClient.send("POST", "/v1/appEventLocalizations", [
                        "type": "appEventLocalizations", "attributes": a,
                        "relationships": ["appEvent": ASCClient.link("appEvents", eventId)],
                    ]) else { continue }
                    locId = made.id
                    o.changed.append("이벤트 \(tag) 글")
                }
                try await syncMedia(locId: locId, loc: l, dryRun: dryRun, out: &o)
            }
        } catch {
            o.warnings.append("인앱 이벤트를 올리지 못했습니다: \(StorePublish.reason(error))")
        }
        return o
    }

    private static func syncMedia(locId: String, loc l: Loc, dryRun: Bool, out o: inout Outcome) async throws {
        let shots = try await ASCClient.appEventScreenshots(localizationId: locId)
        let clips = try await ASCClient.appEventVideoClips(localizationId: locId)
        let tag = Locales.displayName(l.locale)
        for (m, type, label) in [(l.card, "EVENT_CARD", "카드"), (l.details, "EVENT_DETAILS_PAGE", "상세")] {
            guard let m else { continue }
            let mine = (shots + clips).filter { $0.s("appEventAssetType") == type }
            let size = MarketingDoc.fileSize(m.file)
            if mine.count == 1, mine[0].s("fileName") == m.file.lastPathComponent, mine[0].attrs["fileSize"] as? Int == size {
                o.kept.append("이벤트 \(tag) \(label) 같음"); continue
            }
            if dryRun { o.changed.append("이벤트 \(tag) \(label) \(m.file.lastPathComponent) (미리보기)"); continue }
            for old in mine { _ = try? await ASCClient.api("DELETE", "/v1/\(old.type)/\(old.id)") }
            if m.isVideo {
                try await ASCClient.uploadAsset(type: "appEventVideoClips", attributes: ["appEventAssetType": type],
                                                parent: ("appEventLocalization", "appEventLocalizations", locId),
                                                file: m.file, commitChecksum: false)
            } else {
                try await ASCClient.uploadAsset(type: "appEventScreenshots", attributes: ["appEventAssetType": type],
                                                parent: ("appEventLocalization", "appEventLocalizations", locId),
                                                file: m.file, commitChecksum: false)
            }
            o.changed.append("이벤트 \(tag) \(label) \(m.file.lastPathComponent)")
        }
    }

    /// 스토어 값과 레포 값이 같은가 — 날짜는 글자 모양이 달라도 같은 순간이면 같다
    private static func sameEvent(_ live: ASCClient.Res, _ want: [String: Any]) -> Bool {
        for k in ["badge", "purpose", "priority", "deepLink", "purchaseRequirement", "primaryLocale"] {
            if (want[k] as? String ?? "") != (live.s(k) ?? "") { return false }
        }
        func norm(_ a: Any?) -> [String] {
            (a as? [[String: Any]] ?? []).map { s in
                let t = (s["territories"] as? [String] ?? []).sorted().joined(separator: ",")
                let ds = ["publishStart", "eventStart", "eventEnd"].map {
                    (s[$0] as? String).flatMap(MarketingDoc.date).map { String(Int($0.timeIntervalSince1970)) } ?? "-"
                }
                return t + "|" + ds.joined(separator: "|")
            }.sorted()
        }
        return norm(want["territorySchedules"]) == norm(live.attrs["territorySchedules"])
    }

    // ── 심사 제출에 싣기 ────────────────────────────────────────────────
    /// 레포의 이벤트가 아직 심사 전이면 이번 심사 묶음에 싣는다. 실은 항목 id 를 준다 (실패하면 nil + 로그).
    static func ride(_ app: ManagedApp, appId: String, submissionId: String,
                     onLog: (String) -> Void) async -> String? {
        let r = AppRepo.resolve(app)
        guard let found = read(app.path, locales: r.locales) else { return nil }
        guard found.errors.isEmpty else { return nil }   // 올리기 단계가 이미 경고했다
        do {
            guard let ev = try await ASCClient.appEvents(appId: appId)
                    .first(where: { $0.s("referenceName") == found.spec.referenceName }),
                  submittableStates.contains(ev.s("eventState") ?? "") else { return nil }
            let id = try await ASCClient.addSubmissionItem(submissionId: submissionId, rel: "appEvent", type: "appEvents", id: ev.id)
            onLog("🎪 인앱 이벤트 '\(found.spec.referenceName)' 를 심사에 같이 싣습니다")
            return id
        } catch {
            onLog("⚠️  인앱 이벤트를 심사에 싣지 못했습니다 — \(StorePublish.reason(error)) (버전 제출은 그대로 갑니다)")
            return nil
        }
    }
}
