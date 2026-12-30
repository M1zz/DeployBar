import Foundation

// 제품 페이지 최적화(PPO, appStoreVersionExperiments v2) 와 맞춤형 제품 페이지(CPP).
// 둘 다 원본은 레포다 — 글은 md, 그림은 폴더. 스크린샷 규격 판정은 배포와 같은 함수(StorePublish.group)를 쓴다.
//
// PPO   --ppo <앱> --start <폴더> [--check]   폴더 = 처리안(treatment) 하나
//         <폴더>/treatment.md   (선택)  Name: 큰-글씨 · Traffic: 30 · Experiment: 2026-12 헤드라인
//         <폴더>/<언어>/*.png    또는  <폴더>/*.png (모든 언어에 같은 벌)
//       --ppo <앱> --status
//       --ppo <앱> --end [--apply-winner [처리안 이름]]
//
// CPP   --cpp <앱> --sync [--check] [--submit]
//         docs/custom-pages/<slug>/page.md        Name · Deep link · Visible + 언어 절(### Promotional text · ### Keywords)
//         docs/custom-pages/<slug>/screenshots/<언어>/*.png
enum ProductPages {

    // ── 공통: 그림 묶음을 레포와 같게 ────────────────────────────────────
    /// 한 언어 칸(맞춤형 페이지 언어 · 처리안 언어)의 스크린샷을 레포 그림으로 맞춘다.
    /// 같은 이름 · 크기 · 순서면 손대지 않는다.
    static func syncShots(owner: (rel: String, type: String, id: String), files: [URL], platform: Platform,
                          tag: String, dryRun: Bool, out: inout [String], warnings: inout [String]) async throws {
        let g = StorePublish.group(files, platform: platform)
        warnings += g.skipped
        var live: [ASCClient.ShotSet] = []
        if !owner.id.isEmpty { live = try await ASCClient.shotSets(owner: owner.type, id: owner.id) }
        for (type, fs) in g.byType.sorted(by: { $0.key < $1.key }) {
            let want = fs.sorted { $0.lastPathComponent < $1.lastPathComponent }
            let set = live.first { $0.displayType == type }
            let same = set.map { s in
                s.shots.count == want.count && zip(s.shots, want).allSatisfy {
                    $0.fileName == $1.lastPathComponent && $0.fileSize == MarketingDoc.fileSize($1)
                }
            } ?? false
            if same { continue }
            let label = "\(tag) \(StorePublish.typeLabel(type)) \(want.count)장"
            if dryRun { out.append(label + " (미리보기)"); continue }
            let setId: String
            if let set {
                for s in set.shots { try await ASCClient.deleteShot(id: s.id) }
                setId = set.id
            } else {
                setId = try await ASCClient.createShotSet(owner: owner, displayType: type)
            }
            var ids: [String] = []
            for f in want { ids.append(try await ASCClient.uploadShot(setId: setId, file: f)) }
            try await ASCClient.orderShots(setId: setId, ids: ids)
            out.append(label)
        }
    }

    /// 언어 → 그림. `""` 키(모든 언어에 같은 벌)는 locales 전부에 편다.
    static func shotsByLocale(_ dir: URL, locales: [String]) -> [String: [URL]] {
        let m = StorePublish.resolveShots(dir, locales: locales)
        var out: [String: [URL]] = [:]
        for loc in locales {
            let files = Locales.pick(m, for: loc) ?? m[""] ?? []
            if !files.isEmpty { out[loc] = files }
        }
        return out
    }

    /// 판매 중인 버전 · 그 언어들 — PPO 는 판매 중인 버전에 대고 시험한다
    static func liveVersion(appId: String, platform: Platform) async throws -> (version: ASCClient.Version, locales: [String])? {
        guard let v = try await ASCClient.appStoreVersions(appId: appId, platform: platform)
            .first(where: { $0.state == "READY_FOR_SALE" }) else { return nil }
        return (v, try await ASCClient.storeTexts(versionId: v.id).map(\.locale))
    }

    // ══ PPO ═════════════════════════════════════════════════════════════
    struct Treatment {
        var name: String, experiment: String, traffic: Int
        var shots: [String: [URL]]        // 레포 로케일 → 그림 (언어 공용이면 "" 하나)
        var errors: [String]
    }

    static func readTreatment(_ path: String, locales: [String]) -> Treatment {
        let dir = URL(fileURLWithPath: path)
        var t = Treatment(name: dir.lastPathComponent, experiment: "", traffic: 30, shots: [:], errors: [])
        if let p = MarketingDoc.read(dir.appendingPathComponent("treatment.md").path, locales: locales) {
            t.errors += MarketingDoc.unknownKeys(p, known: ["name", "experiment", "traffic"])
            if let n = MarketingDoc.value(p, ["name"]) { t.name = n }
            if let e = MarketingDoc.value(p, ["experiment"]) { t.experiment = e }
            if let raw = MarketingDoc.value(p, ["traffic"]) {
                let n = Int(raw.filter(\.isNumber)) ?? 0
                if (1...100).contains(n) { t.traffic = n } else { t.errors.append("Traffic '\(raw)' — 1~100 (처리안으로 보낼 방문 비율 %)") }
            }
        }
        if t.experiment.isEmpty { t.experiment = t.name }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
            t.errors.append("폴더가 없습니다: \(path)"); return t
        }
        t.shots = StorePublish.resolveShots(dir, locales: locales)
        if t.shots.isEmpty { t.errors.append("그림이 없습니다 — <폴더>/<언어>/*.png 또는 <폴더>/*.png") }
        return t
    }

    static func ppoStart(_ app: ManagedApp, appId: String, platform: Platform, treatmentDir: String, check: Bool) async throws -> [String] {
        var lines: [String] = []
        let r = AppRepo.resolve(app)
        let t = readTreatment(treatmentDir, locales: r.locales)
        lines.append("처리안 '\(t.name)' · 실험 '\(t.experiment)' · 방문의 \(t.traffic)% 를 처리안으로")
        if !t.errors.isEmpty { return lines + t.errors.map { "❌ \($0)" } }
        guard let live = try await liveVersion(appId: appId, platform: platform) else {
            return lines + ["❌ 판매 중인 \(platform.rawValue) 버전이 없습니다 — 실험은 판매 중인 페이지에 대고 합니다"]
        }
        lines.append("대조군: 판매 중 v\(live.version.versionString) · \(live.locales.count)개 언어")
        let existing = try await ASCClient.experiments(appId: appId)
        if let same = existing.first(where: { $0.s("name") == t.experiment }) {
            let st = same.s("state") ?? "?"
            if ["APPROVED", "ACCEPTED"].contains(st), same.s("startDate") == nil {
                if check { return lines + ["승인된 실험 '\(t.experiment)' — 시작합니다 (미리보기)"] }
                try await ASCClient.send("PATCH", "/v2/appStoreVersionExperiments/\(same.id)",
                                         ["type": "appStoreVersionExperiments", "id": same.id, "attributes": ["started": true]])
                return lines + ["✅ 실험 '\(t.experiment)' 을 시작했습니다"]
            }
            return lines + ["실험 '\(t.experiment)' 은 이미 있습니다 (\(st)) — 새로 하려면 Experiment 이름을 바꾸세요"]
        }
        if let running = existing.first(where: { !["COMPLETED", "STOPPED", "REJECTED"].contains($0.s("state") ?? "") }) {
            return lines + ["❌ 진행 중인 실험 '\(running.s("name") ?? "?")' (\(running.s("state") ?? "?")) 이 있습니다 — 한 번에 하나만 됩니다. `--ppo \(app.name) --end` 로 먼저 끝내세요"]
        }
        // 언어별 그림 — 스토어 언어마다 맞는 레포 그림
        var plan: [(String, [URL])] = []
        for loc in live.locales {
            let files = Locales.pick(t.shots, for: loc) ?? t.shots[""] ?? []
            if !files.isEmpty { plan.append((loc, files)) }
        }
        if plan.isEmpty { return lines + ["❌ 스토어 언어(\(live.locales.joined(separator: ", ")))에 맞는 그림이 없습니다"] }
        var warnings: [String] = []
        for (loc, files) in plan {
            let g = StorePublish.group(files, platform: platform)
            warnings += g.skipped
            lines.append("  \(Locales.displayName(loc)): " + g.byType.sorted { $0.key < $1.key }
                .map { "\(StorePublish.typeLabel($0.key)) \($0.value.count)장" }.joined(separator: " · "))
        }
        lines += Array(Set(warnings)).sorted().map { "⚠️  \($0)" }
        if check { return lines + ["(미리보기 — 실험을 만들지 않았습니다)"] }

        guard let exp = try await ASCClient.send("POST", "/v2/appStoreVersionExperiments", [
            "type": "appStoreVersionExperiments",
            "attributes": ["name": t.experiment, "platform": platform.ascPlatform, "trafficProportion": t.traffic],
            "relationships": ["app": ASCClient.link("apps", appId)],
        ]) else { return lines + ["❌ 실험을 만들지 못했습니다 (빈 응답)"] }
        lines.append("🧪 실험 만듦 \(exp.id)")
        guard let tr = try await ASCClient.send("POST", "/v1/appStoreVersionExperimentTreatments", [
            "type": "appStoreVersionExperimentTreatments", "attributes": ["name": t.name],
            "relationships": ["appStoreVersionExperimentV2": ASCClient.link("appStoreVersionExperiments", exp.id)],
        ]) else { return lines + ["❌ 처리안을 만들지 못했습니다"] }
        var done: [String] = []
        for (loc, files) in plan {
            guard let l = try await ASCClient.send("POST", "/v1/appStoreVersionExperimentTreatmentLocalizations", [
                "type": "appStoreVersionExperimentTreatmentLocalizations", "attributes": ["locale": loc],
                "relationships": ["appStoreVersionExperimentTreatment": ASCClient.link("appStoreVersionExperimentTreatments", tr.id)],
            ]) else { continue }
            try await syncShots(owner: ("appStoreVersionExperimentTreatmentLocalization", "appStoreVersionExperimentTreatmentLocalizations", l.id),
                                files: files, platform: platform, tag: Locales.displayName(loc), dryRun: false,
                                out: &done, warnings: &warnings)
        }
        lines += done.map { "🖼  \($0)" }
        do {
            try await ASCClient.submitAlone(appId: appId, platform: platform, rel: "appStoreVersionExperimentV2",
                                            type: "appStoreVersionExperiments", ids: [exp.id])
            lines.append("📮 실험을 심사에 냈습니다 — 승인되면 `--ppo \(app.name) --start \(treatmentDir)` 를 한 번 더 부르면 시작합니다")
        } catch {
            lines.append("⚠️  실험을 심사에 내지 못했습니다: \(StorePublish.reason(error))")
        }
        return lines
    }

    static func ppoStatus(appId: String) async throws -> [String] {
        let list = try await ASCClient.experiments(appId: appId)
        if list.isEmpty { return ["실험 없음"] }
        var out: [String] = []
        for e in list {
            out.append("🧪 \(e.s("name") ?? "?") · \(e.s("platform") ?? "?") · \(e.s("state") ?? "?") · 방문 \(e.attrs["trafficProportion"] as? Int ?? 0)%"
                + (e.s("startDate").map { " · 시작 \($0.prefix(10))" } ?? "") + (e.s("endDate").map { " · 끝 \($0.prefix(10))" } ?? ""))
            for t in try await ASCClient.treatments(experimentId: e.id) {
                out.append("   └ 처리안 \(t.s("name") ?? "?")" + (t.s("promotedDate").map { " · 적용됨 \($0.prefix(10))" } ?? ""))
            }
        }
        out.append("전환율 · 결과는 API 로 나오지 않습니다 — App Store Connect ▸ 제품 페이지 최적화 에서 보세요")
        return out
    }

    static func ppoEnd(_ app: ManagedApp, appId: String, platform: Platform, applyWinner: String?) async throws -> [String] {
        let list = try await ASCClient.experiments(appId: appId)
        guard let e = list.first(where: { $0.s("startDate") != nil && $0.s("endDate") == nil && ["APPROVED", "ACCEPTED"].contains($0.s("state") ?? "") })
                ?? list.first(where: { !["COMPLETED", "STOPPED", "REJECTED"].contains($0.s("state") ?? "") }) else {
            return ["끝낼 실험이 없습니다"]
        }
        var out: [String] = []
        if e.s("startDate") != nil {
            try await ASCClient.send("PATCH", "/v2/appStoreVersionExperiments/\(e.id)",
                                     ["type": "appStoreVersionExperiments", "id": e.id, "attributes": ["started": false]])
            out.append("⏹  실험 '\(e.s("name") ?? "?")' 을 멈췄습니다")
        } else {
            _ = try await ASCClient.api("DELETE", "/v2/appStoreVersionExperiments/\(e.id)")
            out.append("🗑  시작 전 실험 '\(e.s("name") ?? "?")' (\(e.s("state") ?? "?")) 을 지웠습니다")
            return out
        }
        guard let winner = applyWinner else { return out }
        let ts = try await ASCClient.treatments(experimentId: e.id)
        guard let t = winner.isEmpty ? (ts.count == 1 ? ts.first : nil) : ts.first(where: { $0.s("name") == winner }) else {
            return out + ["❌ 적용할 처리안을 고르지 못했습니다 — `--apply-winner <처리안 이름>` (있는 것: \(ts.compactMap { $0.s("name") }.joined(separator: ", ")))"]
        }
        let versions = try await ASCClient.appStoreVersions(appId: appId, platform: platform)
        guard let v = versions.first(where: { ReleaseNotes.editableStates.contains($0.state) })
                ?? versions.first(where: { $0.state == "READY_FOR_SALE" }) else {
            return out + ["❌ 처리안을 받을 버전이 없습니다"]
        }
        try await ASCClient.send("POST", "/v1/appStoreVersionPromotions", [
            "type": "appStoreVersionPromotions",
            "relationships": ["appStoreVersion": ASCClient.link("appStoreVersions", v.id),
                              "appStoreVersionExperimentTreatment": ASCClient.link("appStoreVersionExperimentTreatments", t.id)],
        ])
        out.append("🏆 처리안 '\(t.s("name") ?? "?")' 을 v\(v.versionString) 에 적용했습니다")
        out.append("→ 레포가 원본입니다: 그 처리안 폴더의 그림을 docs/screenshots 로 옮겨 커밋하세요. 안 그러면 다음 `--publish` 가 옛 그림으로 되돌립니다")
        return out
    }

    // ══ CPP ═════════════════════════════════════════════════════════════
    static let cppRoot = "docs/custom-pages"
    static let promoLimit = 170

    struct Page {
        var slug: String, dir: URL
        var name = "", deepLink: String?, visible: Bool?
        var locales: [String: (promo: String?, keywords: [String]?)] = [:]   // ASC 코드 →
        var shots: [String: [URL]] = [:]                                     // 레포 로케일 → 그림
        var errors: [String] = []
    }

    static func readPages(_ root: String, locales: [String]) -> [Page] {
        let base = URL(fileURLWithPath: root).appendingPathComponent(cppRoot)
        let slugs = ((try? FileManager.default.contentsOfDirectory(atPath: base.path)) ?? []).sorted()
        return slugs.compactMap { slug in
            let dir = base.appendingPathComponent(slug)
            guard let p = MarketingDoc.read(dir.appendingPathComponent("page.md").path, locales: locales) else { return nil }
            var pg = Page(slug: slug, dir: dir)
            pg.errors = MarketingDoc.unknownKeys(p, known: ["name", "이름", "deep link", "딥 링크", "visible", "공개"])
            pg.name = MarketingDoc.value(p, ["name", "이름"]) ?? ""
            if pg.name.isEmpty { pg.errors.append("`Name:` 이 없습니다") }
            pg.deepLink = MarketingDoc.value(p, ["deep link", "딥 링크"])
            pg.visible = MarketingDoc.bool(MarketingDoc.value(p, ["visible", "공개"]))
            for sec in p.sections {
                guard let loc = sec.locale else { pg.errors.append("절 '\(sec.title)' 가 어느 언어인지 모릅니다"); continue }
                let promo = MarketingDoc.field(sec, ["promotional text", "프로모션 텍스트", "프로모션"])
                if let promo, promo.count > promoLimit { pg.errors.append("\(Locales.displayName(loc)) 프로모션 텍스트 \(promo.count)자 (\(promoLimit)자까지)") }
                let kw = MarketingDoc.field(sec, ["keywords", "키워드"]).map { MarketingDoc.list($0) }
                pg.locales[Locales.ascCode(loc)] = (promo, kw)
            }
            let shotDir = dir.appendingPathComponent("screenshots")
            if FileManager.default.fileExists(atPath: shotDir.path) { pg.shots = StorePublish.resolveShots(shotDir, locales: locales) }
            if pg.locales.isEmpty { pg.errors.append("언어 절이 없습니다 — `## English (en-US)` 아래 `### Promotional text`") }
            return pg
        }
    }

    static let cppEditable: Set<String> = ["PREPARE_FOR_SUBMISSION", "READY_FOR_REVIEW", "REJECTED"]

    static func cppSync(_ app: ManagedApp, appId: String, platform: Platform, check: Bool, submit: Bool) async -> [String] {
        let r = AppRepo.resolve(app)
        let pages = readPages(app.path, locales: r.locales)
        if pages.isEmpty { return ["\(cppRoot)/<slug>/page.md 가 없습니다"] }
        var out: [String] = []
        var ready: [String] = []   // 심사에 낼 수 있는 페이지 버전
        for pg in pages {
            out.append("── \(pg.slug) · '\(pg.name)'")
            if !pg.errors.isEmpty { out += pg.errors.map { "   ❌ \($0)" }; continue }
            do {
                let r = try await syncPage(pg, appId: appId, platform: platform, check: check)
                out += r.lines.map { "   \($0)" }
                if let v = r.editable { ready.append(v) }
            } catch { out.append("   ❌ \(StorePublish.reason(error))") }
        }
        // 한 묶음으로 낸다 — 따로 내면 첫 페이지의 심사가 끝날 때까지 나머지가 막힌다
        if submit, !check, !ready.isEmpty {
            do {
                try await ASCClient.submitAlone(appId: appId, platform: platform, rel: "appCustomProductPageVersion",
                                                type: "appCustomProductPageVersions", ids: ready)
                out.append("📮 맞춤형 페이지 \(ready.count)개를 심사에 냈습니다")
            } catch { out.append("⚠️  심사에 내지 못했습니다: \(StorePublish.reason(error))") }
        }
        return out
    }

    private static let sameAsRepo = "스토어가 레포와 같습니다"

    /// editable: 심사에 낼 수 있는 버전. 심사 중이거나 바뀐 게 없으면 nil.
    private static func syncPage(_ pg: Page, appId: String, platform: Platform, check: Bool) async throws -> (lines: [String], editable: String?) {
        var out: [String] = []
        var warnings: [String] = []
        let locs = pg.locales.keys.sorted()
        let pages = try await ASCClient.customPages(appId: appId)
        var page = pages.first { $0.s("name") == pg.name }
        var versionId: String?
        var editable: String?
        if page == nil {
            if check { return (["새 맞춤형 페이지 · \(locs.count)개 언어 · 그림 \(pg.shots.values.map(\.count).reduce(0, +))장 (미리보기)"], nil) }
            // 페이지는 버전 · 언어를 같은 요청 안에서 만들어야 한다 (included 의 ${…} 임시 id)
            let locIncl: [[String: Any]] = locs.enumerated().map { i, loc in
                var a: [String: Any] = ["locale": loc]
                if let p = pg.locales[loc]?.promo { a["promotionalText"] = p }
                return ["type": "appCustomProductPageLocalizations", "id": "${loc\(i)}", "attributes": a]
            }
            var ver: [String: Any] = ["type": "appCustomProductPageVersions", "id": "${ver}",
                                      "relationships": ["appCustomProductPageLocalizations":
                                        ["data": locs.indices.map { ["type": "appCustomProductPageLocalizations", "id": "${loc\($0)}"] }]]]
            if let d = pg.deepLink { ver["attributes"] = ["deepLink": d] }
            page = try await ASCClient.send("POST", "/v1/appCustomProductPages", [
                "type": "appCustomProductPages", "attributes": ["name": pg.name],
                "relationships": ["app": ASCClient.link("apps", appId),
                                  "appCustomProductPageVersions": ["data": [["type": "appCustomProductPageVersions", "id": "${ver}"]]]],
            ], included: [ver] + locIncl)
            out.append("✅ 맞춤형 페이지 만듦 \(page?.id ?? "?")")
        }
        guard let page else { return (out + ["❌ 페이지를 만들지 못했습니다"], nil) }
        let versions = try await ASCClient.customPageVersions(pageId: page.id)
        if let v = versions.first(where: { cppEditable.contains($0.s("state") ?? "") }) {
            versionId = v.id
            editable = v.id
        } else if let v = versions.first(where: { ["WAITING_FOR_REVIEW", "IN_REVIEW"].contains($0.s("state") ?? "") }) {
            return (out + ["심사 중(\(v.s("state") ?? "?")) — 끝날 때까지 건드리지 않습니다"], nil)
        } else if check {
            versionId = (versions.first { $0.s("state") == "APPROVED" } ?? versions.first)?.id   // 지금 나가 있는 것과 견준다
        } else {
            // 바뀐 게 없으면 새 버전을 만들지 않는다
            let dry = try await syncPage(pg, appId: appId, platform: platform, check: true)
            if dry.lines.first == sameAsRepo { return dry }
            versionId = try await ASCClient.send("POST", "/v1/appCustomProductPageVersions", [
                "type": "appCustomProductPageVersions",
                "attributes": pg.deepLink.map { ["deepLink": $0] } ?? [:],
                "relationships": ["appCustomProductPage": ASCClient.link("appCustomProductPages", page.id)],
            ])?.id
            editable = versionId
            out.append("새 버전 만듦 (고칠 수 있는 버전이 없었습니다)")
        }
        if let vid = versionId {
            var live = try await ASCClient.customPageLocalizations(versionId: vid)
            for loc in locs {
                let want = pg.locales[loc]!
                let tag = Locales.displayName(loc)
                var cur = live.first { $0.s("locale")?.caseInsensitiveCompare(loc) == .orderedSame }
                if cur == nil {
                    if check { out.append("\(tag) 언어 추가 (미리보기)"); continue }
                    var a: [String: Any] = ["locale": loc]
                    if let p = want.promo { a["promotionalText"] = p }
                    cur = try await ASCClient.send("POST", "/v1/appCustomProductPageLocalizations", [
                        "type": "appCustomProductPageLocalizations", "attributes": a,
                        "relationships": ["appCustomProductPageVersion": ASCClient.link("appCustomProductPageVersions", vid)],
                    ])
                    if let c = cur { live.append(c) }
                    out.append("\(tag) 언어 추가")
                } else if let p = want.promo, cur?.s("promotionalText") != p {
                    if check { out.append("\(tag) 프로모션 텍스트 고침 (미리보기)") }
                    else {
                        try await ASCClient.send("PATCH", "/v1/appCustomProductPageLocalizations/\(cur!.id)",
                                                 ["type": "appCustomProductPageLocalizations", "id": cur!.id, "attributes": ["promotionalText": p]])
                        out.append("\(tag) 프로모션 텍스트 고침")
                    }
                }
                guard let c = cur else { continue }
                // 키워드 — 앱 키워드 칸에 있는 낱말만 붙일 수 있다
                if let kw = want.keywords {
                    let allowed = try await ASCClient.appKeywords(appId: appId, platform: platform, locale: loc)
                    let lower = Dictionary(allowed.map { ($0.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
                    let ok = kw.compactMap { lower[$0.lowercased()] }
                    let missing = kw.filter { lower[$0.lowercased()] == nil }
                    if !missing.isEmpty { warnings.append("\(tag) 키워드 \(missing.joined(separator: ", ")) 는 앱 키워드 칸에 없어 붙일 수 없습니다") }
                    let have = try await ASCClient.customPageKeywords(localizationId: c.id)
                    let add = ok.filter { !have.contains($0) }, remove = have.filter { !ok.contains($0) }
                    if !add.isEmpty || !remove.isEmpty {
                        if check { out.append("\(tag) 키워드 +\(add.count) −\(remove.count) (미리보기)") }
                        else {
                            try await ASCClient.setCustomPageKeywords(localizationId: c.id, add: add, remove: remove)
                            out.append("\(tag) 키워드 +\(add.count) −\(remove.count)")
                        }
                    }
                }
                let files = Locales.pick(pg.shots, for: loc) ?? pg.shots[""] ?? []
                if !files.isEmpty {
                    var done: [String] = []
                    try await syncShots(owner: ("appCustomProductPageLocalization", "appCustomProductPageLocalizations", c.id),
                                        files: files, platform: platform, tag: tag, dryRun: check, out: &done, warnings: &warnings)
                    out += done.map { "🖼  \($0)" }
                }
            }
        }
        if let want = pg.visible, (page.attrs["visible"] as? Bool) != want {
            if check { out.append("공개 \(want ? "켬" : "끔") (미리보기)") }
            else {
                try await ASCClient.send("PATCH", "/v1/appCustomProductPages/\(page.id)",
                                         ["type": "appCustomProductPages", "id": page.id, "attributes": ["visible": want]])
                out.append("공개 \(want ? "켬" : "끔")")
            }
        }
        if out.isEmpty { out.append(sameAsRepo) }
        if let u = page.s("url") { out.append("주소: \(u)") }
        out += Array(Set(warnings)).sorted().map { "⚠️  \($0)" }
        return (out, editable)
    }

    /// 배포의 심사 제출에 같이 싣기 — 레포에 있는 페이지 중 아직 심사 전인 버전만. 실은 항목 id 들.
    static func ride(_ app: ManagedApp, appId: String, submissionId: String, onLog: (String) -> Void) async -> [String] {
        let pages = readPages(app.path, locales: AppRepo.resolve(app).locales).filter { $0.errors.isEmpty }
        guard !pages.isEmpty else { return [] }
        var items: [String] = []
        do {
            let live = try await ASCClient.customPages(appId: appId)
            for pg in pages {
                guard let p = live.first(where: { $0.s("name") == pg.name }),
                      let v = try await ASCClient.customPageVersions(pageId: p.id)
                        .first(where: { ["PREPARE_FOR_SUBMISSION", "READY_FOR_REVIEW"].contains($0.s("state") ?? "") }) else { continue }
                items.append(try await ASCClient.addSubmissionItem(submissionId: submissionId, rel: "appCustomProductPageVersion",
                                                                   type: "appCustomProductPageVersions", id: v.id))
                onLog("📄 맞춤형 페이지 '\(pg.name)' 를 심사에 같이 싣습니다")
            }
        } catch {
            onLog("⚠️  맞춤형 페이지를 심사에 싣지 못했습니다 — \(StorePublish.reason(error)) (버전 제출은 그대로 갑니다)")
        }
        return items
    }
}
