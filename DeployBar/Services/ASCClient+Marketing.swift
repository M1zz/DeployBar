import Foundation
import CryptoKit

// 마케팅 칸 — 인앱 이벤트 · 제품 페이지 최적화(PPO) · 맞춤형 제품 페이지(CPP) · 피처링 추천.
//
// 이름과 칸은 애플이 내는 OpenAPI 명세(4.6.1)에서 그대로 옮겼다:
// https://developer.apple.com/sample-code/app-store-connect/app-store-connect-openapi-specification.zip
// 짐작으로 적은 이름은 HTTP 409 · 400 으로 돌아오는데, 어느 칸이 틀렸는지는 말해 주지 않는다.
extension ASCClient {

    /// JSON:API 한 줄 — 이 파일의 조회가 모두 이 모양으로 돌려준다.
    struct Res {
        let id: String
        let type: String
        let attrs: [String: Any]
        let rels: [String: Any]
        func s(_ k: String) -> String? { attrs[k] as? String }
        /// 관계가 가리키는 id 들 (include 로 받았을 때만 채워진다)
        func ids(_ rel: String) -> [String] {
            let d = (rels[rel] as? [String: Any])?["data"]
            if let one = d as? [String: Any] { return [one["id"] as? String].compactMap { $0 } }
            return (d as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        }
    }

    static func res(_ item: [String: Any]) -> Res? {
        guard let id = item["id"] as? String else { return nil }
        return Res(id: id, type: item["type"] as? String ?? "",
                   attrs: item["attributes"] as? [String: Any] ?? [:],
                   rels: item["relationships"] as? [String: Any] ?? [:])
    }

    /// GET 목록 — `data` 와 `included` 를 함께.
    static func list(_ path: String) async throws -> (data: [Res], included: [Res]) {
        let j = try await api("GET", path)
        return ((j["data"] as? [[String: Any]] ?? []).compactMap(res),
                (j["included"] as? [[String: Any]] ?? []).compactMap(res))
    }

    /// POST · PATCH — `{"data": …}` 로 싸서 보내고 돌아온 한 줄을 준다.
    @discardableResult
    static func send(_ method: String, _ path: String, _ data: [String: Any],
                     included: [[String: Any]]? = nil) async throws -> Res? {
        var payload: [String: Any] = ["data": data]
        if let included { payload["included"] = included }
        let j = try await api(method, path, body: try JSONSerialization.data(withJSONObject: payload))
        return (j["data"] as? [String: Any]).flatMap(res)
    }

    static func link(_ type: String, _ id: String) -> [String: Any] {
        ["data": ["type": type, "id": id]]
    }

    // ── 파일 올리기 (예약 → 조각 → 확정) ────────────────────────────────
    /// 스크린샷 올리기와 같은 길을 이벤트 그림 · 영상에도 쓴다. 확정에 실패하면 예약을 지운다.
    /// - commitChecksum: 확정 요청이 `sourceFileChecksum` 을 받는 자원인가 (이벤트 그림은 받지 않는다)
    @discardableResult
    static func uploadAsset(type: String, attributes: [String: Any], parent: (rel: String, type: String, id: String),
                            file: URL, commitChecksum: Bool) async throws -> String {
        let data = try Data(contentsOf: file)
        var a = attributes
        a["fileName"] = file.lastPathComponent
        a["fileSize"] = data.count
        guard let made = try await send("POST", "/v1/\(type)", [
            "type": type, "attributes": a,
            "relationships": [parent.rel: link(parent.type, parent.id)],
        ]) else { throw APIError(status: 0, body: "\(file.lastPathComponent) 자리를 예약하지 못했습니다") }
        let ops = made.attrs["uploadOperations"] as? [[String: Any]] ?? []
        do {
            for op in ops { try await runUpload(op, data: data) }
            var commit: [String: Any] = ["uploaded": true]
            if commitChecksum {
                commit["sourceFileChecksum"] = Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
            }
            try await send("PATCH", "/v1/\(type)/\(made.id)", ["type": type, "id": made.id, "attributes": commit])
        } catch {
            _ = try? await api("DELETE", "/v1/\(type)/\(made.id)")
            throw error
        }
        return made.id
    }

    // ── 심사 묶음에 싣기 ────────────────────────────────────────────────
    /// 버전 말고 다른 것(이벤트 · 맞춤형 페이지 · 실험)을 심사 묶음에 싣는다. 실은 항목의 id 를 준다 —
    /// 제출이 그 항목 때문에 거부되면 빼고 다시 내기 위해서다.
    @discardableResult
    static func addSubmissionItem(submissionId: String, rel: String, type: String, id: String) async throws -> String {
        let r = try await send("POST", "/v1/reviewSubmissionItems", [
            "type": "reviewSubmissionItems",
            "relationships": [
                "reviewSubmission": link("reviewSubmissions", submissionId),
                rel: link(type, id),
            ],
        ])
        return r?.id ?? ""
    }

    static func removeSubmissionItem(id: String) async throws {
        _ = try await api("DELETE", "/v1/reviewSubmissionItems/\(id)")
    }

    /// 버전 없이 그 하나만 심사에 낸다. 이미 열린 묶음이 있으면 **건드리지 않고** 이유를 던진다 —
    /// 남이 만들다 만 묶음에 넣고 내면 그 안의 버전까지 같이 심사로 간다.
    static func submitAlone(appId: String, platform: Platform, rel: String, type: String, ids: [String]) async throws {
        if let open = try await openSubmission(appId: appId, platform: platform) {
            throw APIError(status: 0, body: "이미 열린 심사 묶음이 있습니다(\(open.state)) — 다음 배포의 심사 제출에 같이 실립니다")
        }
        let sid = try await createSubmission(appId: appId, platform: platform)
        for id in ids { try await addSubmissionItem(submissionId: sid, rel: rel, type: type, id: id) }
        try await submit(submissionId: sid)
    }

    // ── 인앱 이벤트 ─────────────────────────────────────────────────────
    static func appEvents(appId: String) async throws -> [Res] {
        try await list("/v1/apps/\(appId)/appEvents?limit=200"
            + "&fields[appEvents]=referenceName,badge,eventState,deepLink,purchaseRequirement,primaryLocale,priority,purpose,territorySchedules").data
    }

    static func appEventLocalizations(eventId: String) async throws -> [Res] {
        try await list("/v1/appEvents/\(eventId)/localizations?limit=50"
            + "&fields[appEventLocalizations]=locale,name,shortDescription,longDescription").data
    }

    static func appEventScreenshots(localizationId: String) async throws -> [Res] {
        try await list("/v1/appEventLocalizations/\(localizationId)/appEventScreenshots?limit=10"
            + "&fields[appEventScreenshots]=fileName,fileSize,appEventAssetType,assetDeliveryState").data
    }

    static func appEventVideoClips(localizationId: String) async throws -> [Res] {
        try await list("/v1/appEventLocalizations/\(localizationId)/appEventVideoClips?limit=10"
            + "&fields[appEventVideoClips]=fileName,fileSize,appEventAssetType,assetDeliveryState").data
    }

    /// 나라 코드 전부 (`지역: 전체` 일 때)
    static func allTerritories() async throws -> [String] {
        try await list("/v1/territories?limit=200&fields[territories]=currency").data.map(\.id)
    }

    // ── 피처링 추천 ─────────────────────────────────────────────────────
    /// ⚠️ `filter[state]` 는 반드시 있어야 하고 **값 하나만** 받는다 — `DRAFT,SUBMITTED` 는 HTTP 400
    ///    ("Expect one of DRAFT,SUBMITTED,ARCHIVED"). 그래서 상태마다 따로 묻는다.
    static func nominations(appId: String) async throws -> [Res] {
        var out: [Res] = []
        for state in ["DRAFT", "SUBMITTED"] {
            out += try await list("/v1/nominations?filter[state]=\(state)&filter[relatedApps]=\(appId)&limit=200"
                + "&fields[nominations]=name,type,state,publishStartDate,submittedDate,description").data
        }
        return out
    }

    // ── 제품 페이지 최적화 (v2) ─────────────────────────────────────────
    static func experiments(appId: String) async throws -> [Res] {
        try await list("/v1/apps/\(appId)/appStoreVersionExperimentsV2?limit=50"
            + "&fields[appStoreVersionExperiments]=name,platform,trafficProportion,state,reviewRequired,startDate,endDate").data
    }

    static func treatments(experimentId: String) async throws -> [Res] {
        try await list("/v2/appStoreVersionExperiments/\(experimentId)/appStoreVersionExperimentTreatments?limit=10"
            + "&fields[appStoreVersionExperimentTreatments]=name,appIconName,promotedDate").data
    }

    // ── 맞춤형 제품 페이지 ──────────────────────────────────────────────
    static func customPages(appId: String) async throws -> [Res] {
        try await list("/v1/apps/\(appId)/appCustomProductPages?limit=50"
            + "&fields[appCustomProductPages]=name,url,visible").data
    }

    static func customPageVersions(pageId: String) async throws -> [Res] {
        try await list("/v1/appCustomProductPages/\(pageId)/appCustomProductPageVersions?limit=20"
            + "&fields[appCustomProductPageVersions]=version,state,deepLink").data
    }

    static func customPageLocalizations(versionId: String) async throws -> [Res] {
        try await list("/v1/appCustomProductPageVersions/\(versionId)/appCustomProductPageLocalizations?limit=50"
            + "&fields[appCustomProductPageLocalizations]=locale,promotionalText").data
    }

    /// 스크린샷 묶음 — 버전 언어 칸과 같은 모양이라 `ShotSet` 으로 돌려준다.
    /// - owner: `appCustomProductPageLocalizations` · `appStoreVersionExperimentTreatmentLocalizations`
    static func shotSets(owner: String, id: String) async throws -> [ShotSet] {
        let (data, included) = try await list("/v1/\(owner)/\(id)/appScreenshotSets?limit=50&include=appScreenshots"
            + "&fields[appScreenshotSets]=screenshotDisplayType,appScreenshots"
            + "&fields[appScreenshots]=fileName,fileSize,assetDeliveryState")
        var byId: [String: Shot] = [:]
        for s in included where s.type == "appScreenshots" {
            byId[s.id] = Shot(id: s.id, fileName: s.s("fileName") ?? "?", fileSize: s.attrs["fileSize"] as? Int ?? 0,
                              state: (s.attrs["assetDeliveryState"] as? [String: Any])?["state"] as? String ?? "?")
        }
        return data.map { d in
            ShotSet(id: d.id, displayType: d.s("screenshotDisplayType") ?? "",
                    shots: d.ids("appScreenshots").compactMap { byId[$0] })
        }
    }

    static func createShotSet(owner: (rel: String, type: String, id: String), displayType: String) async throws -> String {
        try await send("POST", "/v1/appScreenshotSets", [
            "type": "appScreenshotSets",
            "attributes": ["screenshotDisplayType": displayType],
            "relationships": [owner.rel: link(owner.type, owner.id)],
        ])?.id ?? ""
    }

    /// 앱이 그 언어 키워드 칸에 가진 낱말들. 맞춤형 페이지에는 **이 안의 것만** 붙일 수 있다.
    static func appKeywords(appId: String, platform: Platform, locale: String) async throws -> [String] {
        let loc = locale.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? locale
        return try await list("/v1/apps/\(appId)/searchKeywords?filter[platform]=\(platform.ascPlatform)&filter[locale]=\(loc)&limit=200").data.map(\.id)
    }

    static func customPageKeywords(localizationId: String) async throws -> [String] {
        try await list("/v1/appCustomProductPageLocalizations/\(localizationId)/searchKeywords?limit=200").data.map(\.id)
    }

    static func setCustomPageKeywords(localizationId: String, add: [String], remove: [String]) async throws {
        let path = "/v1/appCustomProductPageLocalizations/\(localizationId)/relationships/searchKeywords"
        func body(_ ids: [String]) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["data": ids.map { ["type": "appKeywords", "id": $0] }])
        }
        if !remove.isEmpty { _ = try await api("DELETE", path, body: try body(remove)) }
        if !add.isEmpty { _ = try await api("POST", path, body: try body(add)) }
    }
}
