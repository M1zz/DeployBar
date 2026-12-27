import Foundation
import CryptoKit

// App Store Connect 에 **쓰는** 쪽. 조회만 하던 ASCClient 의 반대편이다.
//
// 왜 필요한가: DeployBar 는 여태 빌드를 올리는 데서 멈췄고, 그 뒤 —
// 버전 만들기, 빌드 고르기, 설명·키워드 쓰기, 스크린샷 올리기, 심사 제출 — 은
// 전부 "App Store Connect 웹에서 사람이" 였다. 그런데 그 일들 대부분은 API 가 한다.
// 체크리스트가 "이건 네가 할 수 있는 일이 아니다" 라고 적어 둔 항목 중
// 진짜로 못 하는 것은 **앱 레코드 생성과 앱 개인정보(데이터 수집) 라벨** 둘뿐이다.
//
// 쓰기는 조회와 달리 되돌리기 어렵다. 그래서 이 파일의 규칙:
//   1. 함수 하나가 API 호출 하나 — 조립은 StorePublish 가 한다.
//   2. 실패는 그대로 던진다. 삼키면 "올린 줄 알았는데 안 올라간" 상태가 된다.
//   3. 지우는 건 부르는 쪽이 명시적으로 부를 때만 (스크린샷 교체 등).
extension ASCClient {

    // ── 버전 ────────────────────────────────────────────────────────────
    /// 편집 가능한 새 App Store 버전을 만든다.
    /// 첫 업로드 앱이 "편집 가능한 버전이 없어 릴리즈노트를 못 넣는" 상태를 푸는 열쇠다.
    static func createVersion(appId: String, versionString: String,
                              platform: Platform) async throws -> Version {
        let payload: [String: Any] = ["data": [
            "type": "appStoreVersions",
            "attributes": ["platform": platform.ascPlatform, "versionString": versionString],
            "relationships": ["app": ["data": ["type": "apps", "id": appId]]],
        ]]
        let j = try await api("POST", "/v1/appStoreVersions",
                              body: try JSONSerialization.data(withJSONObject: payload))
        let d = j["data"] as? [String: Any] ?? [:]
        let attr = d["attributes"] as? [String: Any] ?? [:]
        return Version(id: d["id"] as? String ?? "",
                       versionString: attr["versionString"] as? String ?? versionString,
                       state: attr["appStoreState"] as? String ?? "PREPARE_FOR_SUBMISSION")
    }

    /// 아직 안 낸 버전의 번호를 바꾼다. 거기 적어 둔 문구(부제·키워드·릴리즈노트)는 그대로 따라온다 —
    /// 버전을 지우고 새로 만들면 그 글이 전부 사라지므로, 번호가 어긋나면 이쪽으로 맞춘다.
    static func updateVersionString(versionId: String, to versionString: String) async throws {
        let payload: [String: Any] = ["data": [
            "type": "appStoreVersions", "id": versionId,
            "attributes": ["versionString": versionString],
        ]]
        _ = try await api("PATCH", "/v1/appStoreVersions/\(versionId)",
                          body: try JSONSerialization.data(withJSONObject: payload))
    }

    /// 심사를 통과하면 바로 출시할지(AFTER_APPROVAL), 사람이 [출시] 를 누를 때까지 기다릴지(MANUAL).
    static func setReleaseType(versionId: String, afterApproval: Bool) async throws {
        let payload: [String: Any] = ["data": [
            "type": "appStoreVersions", "id": versionId,
            "attributes": ["releaseType": afterApproval ? "AFTER_APPROVAL" : "MANUAL"],
        ]]
        _ = try await api("PATCH", "/v1/appStoreVersions/\(versionId)",
                          body: try JSONSerialization.data(withJSONObject: payload))
    }

    /// 이번에 올린 **바로 그 빌드**. attachableBuild 는 '고를 수 있는 아무 빌드' 라서,
    /// 방금 올린 빌드가 처리 중일 때 지난 빌드를 대신 돌려준다 — 그걸 붙이면 옛 바이너리가 심사에 나간다.
    static func build(appId: String, platform: Platform, marketingVersion: String, number: Int) async throws -> BuildRef? {
        let v = marketingVersion.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? marketingVersion
        let j = try await api("GET", "/v1/builds?filter[app]=\(appId)&\(platform.buildFilter)"
            + "&filter[preReleaseVersion.version]=\(v)&filter[version]=\(number)&limit=5"
            + "&fields[builds]=version,processingState")
        let item = (j["data"] as? [[String: Any]] ?? []).first
        guard let id = item?["id"] as? String, let attr = item?["attributes"] as? [String: Any] else { return nil }
        return BuildRef(id: id, build: attr["version"] as? String ?? "\(number)",
                        state: attr["processingState"] as? String ?? "?")
    }

    /// 업로드된 빌드를 버전에 고른다. 이걸 안 하면 심사 제출 버튼 자체가 안 눌린다.
    static func attachBuild(versionId: String, buildId: String) async throws {
        let payload: [String: Any] = ["data": ["type": "builds", "id": buildId]]
        _ = try await api("PATCH", "/v1/appStoreVersions/\(versionId)/relationships/build",
                          body: try JSONSerialization.data(withJSONObject: payload))
    }

    /// 이 마케팅 버전으로 올라간 빌드 중 **고를 수 있는 것**(처리 완료) 하나.
    /// 처리 중(PROCESSING)인 빌드는 버전에 붙일 수 없어서 제외한다 —
    /// 붙이려다 실패하는 것보다 "아직 처리 중입니다" 라고 말하는 편이 낫다.
    struct BuildRef { let id: String; let build: String; let state: String }
    static func attachableBuild(appId: String, platform: Platform, marketingVersion: String) async throws -> BuildRef? {
        let v = marketingVersion.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? marketingVersion
        let j = try await api("GET", "/v1/builds?filter[app]=\(appId)&\(platform.buildFilter)"
            + "&filter[preReleaseVersion.version]=\(v)&limit=50&sort=-uploadedDate"
            + "&fields[builds]=version,processingState")
        let data = j["data"] as? [[String: Any]] ?? []
        let refs = data.compactMap { item -> BuildRef? in
            guard let id = item["id"] as? String,
                  let attr = item["attributes"] as? [String: Any] else { return nil }
            return BuildRef(id: id, build: attr["version"] as? String ?? "?",
                            state: attr["processingState"] as? String ?? "?")
        }
        return refs.first { $0.state == "VALID" } ?? refs.first
    }

    // ── 버전별 문구 (설명·키워드·프로모션·URL·릴리즈노트) ────────────────
    static func createVersionLocalization(versionId: String, locale: String) async throws -> Localization {
        let payload: [String: Any] = ["data": [
            "type": "appStoreVersionLocalizations",
            "attributes": ["locale": locale],
            "relationships": ["appStoreVersion": ["data": ["type": "appStoreVersions", "id": versionId]]],
        ]]
        let j = try await api("POST", "/v1/appStoreVersionLocalizations",
                              body: try JSONSerialization.data(withJSONObject: payload))
        let d = j["data"] as? [String: Any] ?? [:]
        return Localization(id: d["id"] as? String ?? "", locale: locale)
    }

    /// 버전 문구를 통째로 읽는다 (릴리즈노트만 보는 versionLocalizations 의 확장판).
    /// 첫 출시 앱은 설명·키워드가 비어 있는 게 진짜 막는 요인이라, 같은 요청에서 같이 받는다.
    struct StoreText {
        let id: String
        let locale: String
        var description: String = ""
        var keywords: String = ""
        var promotionalText: String = ""
        var supportUrl: String = ""
        var marketingUrl: String = ""
        var whatsNew: String = ""
        var hasDescription: Bool { !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        var hasKeywords: Bool { !keywords.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
    static func storeTexts(versionId: String) async throws -> [StoreText] {
        let j = try await api("GET", "/v1/appStoreVersions/\(versionId)/appStoreVersionLocalizations"
            + "?limit=50&fields[appStoreVersionLocalizations]="
            + "locale,description,keywords,promotionalText,supportUrl,marketingUrl,whatsNew")
        let data = j["data"] as? [[String: Any]] ?? []
        return data.compactMap { item in
            guard let id = item["id"] as? String,
                  let a = item["attributes"] as? [String: Any],
                  let locale = a["locale"] as? String else { return nil }
            func s(_ k: String) -> String { a[k] as? String ?? "" }
            return StoreText(id: id, locale: locale, description: s("description"),
                             keywords: s("keywords"), promotionalText: s("promotionalText"),
                             supportUrl: s("supportUrl"), marketingUrl: s("marketingUrl"),
                             whatsNew: s("whatsNew"))
        }
    }

    /// nil 인 값은 **보내지 않는다** — 빈 문자열을 보내면 이미 있던 문구가 지워진다.
    static func patchVersionLocalization(id: String, fields: [String: String]) async throws {
        guard !fields.isEmpty else { return }
        let payload: [String: Any] = ["data": [
            "type": "appStoreVersionLocalizations", "id": id, "attributes": fields,
        ]]
        _ = try await api("PATCH", "/v1/appStoreVersionLocalizations/\(id)",
                          body: try JSONSerialization.data(withJSONObject: payload))
    }

    // ── 앱 심사 정보 ────────────────────────────────────────────────────
    // 버전마다 하나. 메모 · 연락처 · 데모 계정이 한 리소스다.
    struct ReviewDetail {
        let id: String; let notes: String
        /// 이름 · 전화 · 이메일이 모두 차 있나. 하나라도 비면 심사 제출이 막힌다.
        var hasContact = true
        /// '로그인 필요' 가 켜져 있는데 계정이 비어 있나 — 이것도 제출을 막는다.
        var demoBlank = false
    }
    static func reviewDetail(versionId: String) async throws -> ReviewDetail? {
        let j: [String: Any]
        do {
            j = try await api("GET", "/v1/appStoreVersions/\(versionId)/appStoreReviewDetail")
        } catch let e as APIError where e.status == 404 { return nil }
        guard let d = j["data"] as? [String: Any], let id = d["id"] as? String else { return nil }
        let a = d["attributes"] as? [String: Any] ?? [:]
        func filled(_ k: String) -> Bool { !((a[k] as? String) ?? "").isEmpty }
        return ReviewDetail(
            id: id, notes: a["notes"] as? String ?? "",
            hasContact: ["contactFirstName", "contactLastName", "contactPhone", "contactEmail"].allSatisfy(filled),
            demoBlank: (a["demoAccountRequired"] as? Bool ?? false)
                && !(filled("demoAccountName") && filled("demoAccountPassword")))
    }

    /// 있으면 고치고, 없으면 만든다. 넘긴 칸만 건드린다.
    /// 새로 만들 때는 '로그인 필요' 를 끈다 — 애플 기본값이 켜짐이라, 계정 없는 앱이 그대로 두면 제출이 막힌다.
    static func setReviewDetail(versionId: String, existing: ReviewDetail?, attributes: [String: Any]) async throws {
        if let existing {
            let payload: [String: Any] = ["data": [
                "type": "appStoreReviewDetails", "id": existing.id, "attributes": attributes,
            ]]
            _ = try await api("PATCH", "/v1/appStoreReviewDetails/\(existing.id)",
                              body: try JSONSerialization.data(withJSONObject: payload))
        } else {
            let payload: [String: Any] = ["data": [
                "type": "appStoreReviewDetails",
                "attributes": attributes.merging(["demoAccountRequired": false]) { mine, _ in mine },
                "relationships": ["appStoreVersion": ["data": ["type": "appStoreVersions", "id": versionId]]],
            ]]
            _ = try await api("POST", "/v1/appStoreReviewDetails",
                              body: try JSONSerialization.data(withJSONObject: payload))
        }
    }

    static func setReviewNotes(versionId: String, existing: ReviewDetail?, notes: String) async throws {
        try await setReviewDetail(versionId: versionId, existing: existing, attributes: ["notes": notes])
    }

    // ── 첫 출시 때만 비어 있는 칸 ───────────────────────────────────────
    // 카테고리 · 콘텐츠 권한 · 저작권. 한 번 채우면 다음 버전부터 애플이 이어 준다.
    // 그래서 처음 내는 앱에서만 걸리고, 비어 있으면 심사 제출이 409 로 막힌다.
    static func hasPrimaryCategory(appInfoId: String) async throws -> Bool {
        let j = try await api("GET", "/v1/appInfos/\(appInfoId)?include=primaryCategory&fields[appInfos]=primaryCategory")
        let rel = (j["data"] as? [String: Any])?["relationships"] as? [String: Any] ?? [:]
        return (rel["primaryCategory"] as? [String: Any])?["data"] is [String: Any]
    }

    static func setPrimaryCategory(appInfoId: String, category: String) async throws {
        let payload: [String: Any] = ["data": [
            "type": "appInfos", "id": appInfoId,
            "relationships": ["primaryCategory": ["data": ["type": "appCategories", "id": category]]],
        ]]
        _ = try await api("PATCH", "/v1/appInfos/\(appInfoId)",
                          body: try JSONSerialization.data(withJSONObject: payload))
    }

    /// 답하지 않았으면 빈 글 (조회 실패와 가르려고 nil 을 쓰지 않는다)
    static func contentRights(appId: String) async throws -> String {
        let j = try await api("GET", "/v1/apps/\(appId)?fields[apps]=contentRightsDeclaration")
        let a = (j["data"] as? [String: Any])?["attributes"] as? [String: Any] ?? [:]
        return a["contentRightsDeclaration"] as? String ?? ""
    }

    static func setContentRights(appId: String, declaration: String) async throws {
        let payload: [String: Any] = ["data": [
            "type": "apps", "id": appId, "attributes": ["contentRightsDeclaration": declaration],
        ]]
        _ = try await api("PATCH", "/v1/apps/\(appId)", body: try JSONSerialization.data(withJSONObject: payload))
    }

    static func copyright(versionId: String) async throws -> String {
        let j = try await api("GET", "/v1/appStoreVersions/\(versionId)?fields[appStoreVersions]=copyright")
        let a = (j["data"] as? [String: Any])?["attributes"] as? [String: Any] ?? [:]
        return a["copyright"] as? String ?? ""
    }

    static func setCopyright(versionId: String, _ text: String) async throws {
        let payload: [String: Any] = ["data": [
            "type": "appStoreVersions", "id": versionId, "attributes": ["copyright": text],
        ]]
        _ = try await api("PATCH", "/v1/appStoreVersions/\(versionId)",
                          body: try JSONSerialization.data(withJSONObject: payload))
    }

    // ── 앱 정보 (이름·부제·개인정보처리방침 URL) ─────────────────────────
    // 버전과 별개로 앱 전체에 붙는 값이다. 그래서 appInfo 라는 다른 리소스를 탄다.
    struct AppInfoRef { let id: String; let state: String }
    static func appInfo(appId: String) async throws -> AppInfoRef? {
        let j = try await api("GET", "/v1/apps/\(appId)/appInfos?limit=10&fields[appInfos]=state,appStoreState")
        let data = j["data"] as? [[String: Any]] ?? []
        let refs = data.compactMap { item -> AppInfoRef? in
            guard let id = item["id"] as? String else { return nil }
            let a = item["attributes"] as? [String: Any] ?? [:]
            return AppInfoRef(id: id, state: (a["state"] as? String) ?? (a["appStoreState"] as? String) ?? "")
        }
        // 출시된 앱은 appInfo 가 둘이다 (판매 중 사본 + 편집본). 고칠 수 있는 쪽을 고른다.
        return refs.first { ReleaseNotes.editableStates.contains($0.state) } ?? refs.first
    }

    struct InfoText {
        let id: String
        let locale: String
        var name: String = ""
        var subtitle: String = ""
        var privacyPolicyUrl: String = ""
        var privacyPolicyText: String = ""
    }
    static func infoTexts(appInfoId: String) async throws -> [InfoText] {
        let j = try await api("GET", "/v1/appInfos/\(appInfoId)/appInfoLocalizations"
            + "?limit=50&fields[appInfoLocalizations]=locale,name,subtitle,privacyPolicyUrl,privacyPolicyText")
        let data = j["data"] as? [[String: Any]] ?? []
        return data.compactMap { item in
            guard let id = item["id"] as? String,
                  let a = item["attributes"] as? [String: Any],
                  let locale = a["locale"] as? String else { return nil }
            return InfoText(id: id, locale: locale,
                            name: a["name"] as? String ?? "",
                            subtitle: a["subtitle"] as? String ?? "",
                            privacyPolicyUrl: a["privacyPolicyUrl"] as? String ?? "",
                            privacyPolicyText: a["privacyPolicyText"] as? String ?? "")
        }
    }

    static func createInfoText(appInfoId: String, locale: String, name: String) async throws -> InfoText {
        // name 은 필수다 — 이름 없는 현지화는 만들 수 없다.
        let payload: [String: Any] = ["data": [
            "type": "appInfoLocalizations",
            "attributes": ["locale": locale, "name": name],
            "relationships": ["appInfo": ["data": ["type": "appInfos", "id": appInfoId]]],
        ]]
        let j = try await api("POST", "/v1/appInfoLocalizations",
                              body: try JSONSerialization.data(withJSONObject: payload))
        let d = j["data"] as? [String: Any] ?? [:]
        return InfoText(id: d["id"] as? String ?? "", locale: locale, name: name)
    }

    static func patchInfoText(id: String, fields: [String: String]) async throws {
        guard !fields.isEmpty else { return }
        let payload: [String: Any] = ["data": [
            "type": "appInfoLocalizations", "id": id, "attributes": fields,
        ]]
        _ = try await api("PATCH", "/v1/appInfoLocalizations/\(id)",
                          body: try JSONSerialization.data(withJSONObject: payload))
    }

    // ── 연령 등급 ───────────────────────────────────────────────────────
    // 설문 문항 — 2026-12 에 애플 응답에서 그대로 옮겼다. 정도(없음·드묾·빈번)를 묻는 것과 예/아니요로 묻는 것.
    static let ageRatingLevels: Set<String> = [
        "alcoholTobaccoOrDrugUseOrReferences", "contests", "gamblingSimulated", "gunsOrOtherWeapons",
        "horrorOrFearThemes", "matureOrSuggestiveThemes", "medicalOrTreatmentInformation",
        "profanityOrCrudeHumor", "sexualContentGraphicAndNudity", "sexualContentOrNudity",
        "violenceCartoonOrFantasy", "violenceRealistic", "violenceRealisticProlongedGraphicOrSadistic",
    ]
    static let ageRatingFlags: Set<String> = [
        "advertising", "ageAssurance", "datingAndRelationships", "gambling", "healthOrWellnessTopics",
        "lootBox", "messagingAndChat", "parentalControls", "sharedLocation", "socialMedia",
        "socialMediaAgeRestricted", "unrestrictedWebAccess", "userGeneratedContent",
    ]
    /// 답이 아닌 칸 (등급 재정의 · 선택 정보). 비어 있어도 제출된다.
    static let ageRatingOptional: Set<String> = [
        "kidsAgeBand", "ageRatingOverride", "ageRatingOverrideV2", "koreaAgeRatingOverride",
        "gracRatingClassificationNumber", "developerAgeRatingInfoUrl",
    ]

    /// 아직 답하지 않은 문항. 하나라도 있으면 심사 제출이 막힌다.
    private static func ageRatingBlanks(_ attrs: [String: Any]) -> [String] {
        attrs.filter { $0.value is NSNull && !ageRatingOptional.contains($0.key) }.keys.sorted()
    }

    static func ageRatingDone(appInfoId: String) async throws -> Bool {
        let j = try await api("GET", "/v1/appInfos/\(appInfoId)/ageRatingDeclaration")
        let a = (j["data"] as? [String: Any])?["attributes"] as? [String: Any] ?? [:]
        return !a.isEmpty && ageRatingBlanks(a).isEmpty
    }

    /// 비어 있는 문항을 모두 "해당 없음" 으로 답한다 — 레포의 APPSTORE.md 에 사람이 그렇게 적어 둔 앱에만.
    ///
    /// ⚠️ 이건 애플에 하는 **내용 신고**다. 도구가 마음대로 정할 값이 아니라서
    ///    부르는 쪽(StoreMeta 의 `## 연령 등급` 절)이 사람의 뜻을 들고 와야 한다.
    ///    무엇이 비었는지는 애플 응답에서 읽는다. 애플이 문항을 늘려 여기 표에 없는 것이 나오면
    ///    짐작해 답하지 않고 그 이름을 말하며 멈춘다 — 사람이 웹에서 답하고, 표에 한 줄 더한다.
    static func declareAgeRatingNone(appInfoId: String) async throws {
        let j = try await api("GET", "/v1/appInfos/\(appInfoId)/ageRatingDeclaration")
        guard let d = j["data"] as? [String: Any], let id = d["id"] as? String else {
            throw APIError(status: 0, body: "연령 등급 설문을 찾지 못했습니다")
        }
        let blanks = ageRatingBlanks(d["attributes"] as? [String: Any] ?? [:])
        let unknown = blanks.filter { !ageRatingLevels.contains($0) && !ageRatingFlags.contains($0) }
        guard unknown.isEmpty else {
            throw APIError(status: 0, body: "DeployBar 가 모르는 새 문항이 있습니다: \(unknown.joined(separator: ", "))")
        }
        guard !blanks.isEmpty else { return }
        var attrs: [String: Any] = [:]
        for k in blanks { attrs[k] = ageRatingLevels.contains(k) ? "NONE" as Any : false }
        let payload: [String: Any] = ["data": [
            "type": "ageRatingDeclarations", "id": id, "attributes": attrs,
        ]]
        _ = try await api("PATCH", "/v1/ageRatingDeclarations/\(id)",
                          body: try JSONSerialization.data(withJSONObject: payload))
    }

    // ── 스크린샷 ────────────────────────────────────────────────────────
    struct Shot { let id: String; let fileName: String; let fileSize: Int; let state: String }
    struct ShotSet { let id: String; let displayType: String; var shots: [Shot] }

    static func shotSets(localizationId: String) async throws -> [ShotSet] {
        let j = try await api("GET", "/v1/appStoreVersionLocalizations/\(localizationId)/appScreenshotSets"
            + "?limit=50&include=appScreenshots"
            + "&fields[appScreenshotSets]=screenshotDisplayType,appScreenshots"
            + "&fields[appScreenshots]=fileName,fileSize,assetDeliveryState")
        let data = j["data"] as? [[String: Any]] ?? []
        let included = j["included"] as? [[String: Any]] ?? []
        var shotById: [String: Shot] = [:]
        for inc in included where inc["type"] as? String == "appScreenshots" {
            guard let id = inc["id"] as? String else { continue }
            let a = inc["attributes"] as? [String: Any] ?? [:]
            let delivery = (a["assetDeliveryState"] as? [String: Any])?["state"] as? String ?? "?"
            shotById[id] = Shot(id: id, fileName: a["fileName"] as? String ?? "?",
                                fileSize: a["fileSize"] as? Int ?? 0, state: delivery)
        }
        return data.compactMap { item in
            guard let id = item["id"] as? String,
                  let type = (item["attributes"] as? [String: Any])?["screenshotDisplayType"] as? String
            else { return nil }
            let rel = ((item["relationships"] as? [String: Any])?["appScreenshots"] as? [String: Any])?["data"] as? [[String: Any]] ?? []
            let shots = rel.compactMap { ($0["id"] as? String).flatMap { shotById[$0] } }
            return ShotSet(id: id, displayType: type, shots: shots)
        }
    }

    static func createShotSet(localizationId: String, displayType: String) async throws -> String {
        let payload: [String: Any] = ["data": [
            "type": "appScreenshotSets",
            "attributes": ["screenshotDisplayType": displayType],
            "relationships": ["appStoreVersionLocalization": [
                "data": ["type": "appStoreVersionLocalizations", "id": localizationId]]],
        ]]
        let j = try await api("POST", "/v1/appScreenshotSets",
                              body: try JSONSerialization.data(withJSONObject: payload))
        return (j["data"] as? [String: Any])?["id"] as? String ?? ""
    }

    static func deleteShot(id: String) async throws {
        _ = try await api("DELETE", "/v1/appScreenshots/\(id)")
    }

    /// 그림 한 장 올리기 — 예약 → 조각별 PUT → 체크섬으로 확정, 셋이 한 몸이다.
    ///
    /// 중간에 끊기면 App Store Connect 쪽에 '올리다 만' 자산이 남는다. 그래서 확정에
    /// 실패하면 예약한 자산을 지우고 던진다 — 반쯤 올라간 그림은 심사에서 막히는데
    /// 웹에서 보면 멀쩡해 보여서 원인을 찾기가 아주 어렵다.
    @discardableResult
    static func uploadShot(setId: String, file: URL) async throws -> String {
        let data = try Data(contentsOf: file)
        let name = file.lastPathComponent
        let payload: [String: Any] = ["data": [
            "type": "appScreenshots",
            "attributes": ["fileName": name, "fileSize": data.count],
            "relationships": ["appScreenshotSet": ["data": ["type": "appScreenshotSets", "id": setId]]],
        ]]
        let j = try await api("POST", "/v1/appScreenshots",
                              body: try JSONSerialization.data(withJSONObject: payload))
        let d = j["data"] as? [String: Any] ?? [:]
        guard let id = d["id"] as? String else {
            throw APIError(status: 0, body: "스크린샷 자리를 예약하지 못했습니다: \(name)")
        }
        let ops = (d["attributes"] as? [String: Any])?["uploadOperations"] as? [[String: Any]] ?? []
        do {
            for op in ops { try await runUpload(op, data: data) }
            let md5 = Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
            let commit: [String: Any] = ["data": [
                "type": "appScreenshots", "id": id,
                "attributes": ["uploaded": true, "sourceFileChecksum": md5],
            ]]
            _ = try await api("PATCH", "/v1/appScreenshots/\(id)",
                              body: try JSONSerialization.data(withJSONObject: commit))
        } catch {
            try? await deleteShot(id: id)   // 반쯤 올라간 자산을 남기지 않는다
            throw error
        }
        return id
    }

    /// 올린 순서대로 보이게 — 파일 이름 순서가 곧 스토어에서 보일 순서다.
    static func orderShots(setId: String, ids: [String]) async throws {
        guard !ids.isEmpty else { return }
        let payload: [String: Any] = ["data": ids.map { ["type": "appScreenshots", "id": $0] }]
        _ = try await api("PATCH", "/v1/appScreenshotSets/\(setId)/relationships/appScreenshots",
                          body: try JSONSerialization.data(withJSONObject: payload))
    }

    /// 예약 응답이 시키는 대로 조각을 올린다. 서명된 URL 이라 우리 토큰을 붙이지 않는다.
    /// (미리보기 영상도 같은 방식이라 `ASCClient+Previews` 가 함께 쓴다)
    static func runUpload(_ op: [String: Any], data: Data) async throws {
        guard let urlStr = op["url"] as? String, let url = URL(string: urlStr) else { return }
        let offset = op["offset"] as? Int ?? 0
        let length = op["length"] as? Int ?? data.count
        var req = URLRequest(url: url)
        req.httpMethod = (op["method"] as? String) ?? "PUT"
        for h in (op["requestHeaders"] as? [[String: Any]] ?? []) {
            if let n = h["name"] as? String, let v = h["value"] as? String {
                req.setValue(v, forHTTPHeaderField: n)
            }
        }
        let end = min(offset + length, data.count)
        guard offset < end else { return }
        let chunk = data.subdata(in: offset..<end)
        let (body, resp) = try await URLSession.shared.upload(for: req, from: chunk)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        if code >= 400 {
            throw APIError(status: code, body: String(data: body, encoding: .utf8) ?? "업로드 거부")
        }
    }

    /// 배포 끝에서 스크린샷을 판단하는 데 필요한 것 한 묶음.
    /// 요청을 아끼려고 그림 수와 스토어 버전을 같이 들고 온다 —
    /// 버전이 있어야 지시문에 "스토어 v1.0" 이라고 사실대로 적을 수 있다.
    struct ShotState { let count: Int?; let storeVersion: String? }

    static func screenshotState(appId: String, platform: Platform) async throws -> ShotState {
        let vers = try await appStoreVersions(appId: appId, platform: platform)
        let live = vers.first { $0.state == "READY_FOR_SALE" } ?? vers.first
        guard let editable = vers.first(where: { ReleaseNotes.editableStates.contains($0.state) })
        else { return ShotState(count: nil, storeVersion: live?.versionString) }
        let texts = try await storeTexts(versionId: editable.id)
        guard let first = texts.first else { return ShotState(count: 0, storeVersion: live?.versionString) }
        let n = try await shotSets(localizationId: first.id).reduce(0) { $0 + $1.shots.count }
        return ShotState(count: n, storeVersion: live?.versionString)
    }

    // ── 심사 제출 / 출시 ────────────────────────────────────────────────
    struct Submission { let id: String; let state: String; let submitted: Bool }

    /// 진행 중인 심사 제출 묶음. 같은 앱에 두 개를 만들 수 없어서 먼저 찾아본다.
    /// 묶음은 플랫폼마다 따로다 — iOS 묶음이 열려 있어도 맥은 제 묶음을 새로 만든다.
    static func openSubmission(appId: String, platform: Platform) async throws -> Submission? {
        // ⚠️ `sort` 를 붙이면 안 된다 — reviewSubmissions 는 정렬을 받지 않고 HTTP 400 을 낸다
        //    ("The parameter 'sort' can not be used with this request"). 상태로만 거르면 충분하다.
        // ⚠️ `submitted` 라는 필드는 없다 — 넣으면 HTTP 400 ("'submitted' is not a valid field name").
        //    냈는지는 submittedDate 가 있거나 상태가 심사 대기·심사 중인지로 본다.
        let j = try await api("GET", "/v1/reviewSubmissions?filter[app]=\(appId)&filter[platform]=\(platform.ascPlatform)&limit=10"
            + "&fields[reviewSubmissions]=state,submittedDate")
        let data = j["data"] as? [[String: Any]] ?? []
        let open = data.compactMap { item -> Submission? in
            guard let id = item["id"] as? String else { return nil }
            let a = item["attributes"] as? [String: Any] ?? [:]
            let state = a["state"] as? String ?? ""
            let submitted = a["submittedDate"] is String || ["WAITING_FOR_REVIEW", "IN_REVIEW"].contains(state)
            return Submission(id: id, state: state, submitted: submitted)
        }
        // 이미 끝난 것(COMPLETE·CANCELING)은 재사용하면 안 된다
        return open.first { ["READY_FOR_REVIEW", "WAITING_FOR_REVIEW", "IN_REVIEW", "UNRESOLVED_ISSUES"].contains($0.state) }
    }

    static func createSubmission(appId: String, platform: Platform) async throws -> String {
        let payload: [String: Any] = ["data": [
            "type": "reviewSubmissions",
            "attributes": ["platform": platform.ascPlatform],
            "relationships": ["app": ["data": ["type": "apps", "id": appId]]],
        ]]
        let j = try await api("POST", "/v1/reviewSubmissions",
                              body: try JSONSerialization.data(withJSONObject: payload))
        return (j["data"] as? [String: Any])?["id"] as? String ?? ""
    }

    static func addVersionToSubmission(submissionId: String, versionId: String) async throws {
        let payload: [String: Any] = ["data": [
            "type": "reviewSubmissionItems",
            "relationships": [
                "reviewSubmission": ["data": ["type": "reviewSubmissions", "id": submissionId]],
                "appStoreVersion": ["data": ["type": "appStoreVersions", "id": versionId]],
            ],
        ]]
        _ = try await api("POST", "/v1/reviewSubmissionItems",
                          body: try JSONSerialization.data(withJSONObject: payload))
    }

    /// App Clip 이 있는 앱은 버전마다 '기본 App Clip 경험' 이 있어야 묶음에 들어간다.
    /// 없으면 409 (`appClipDefaultExperience` required) 로 묶음이 비어 제출이 실패한다 — 보내죠가 매번 여기서 멈췄다.
    /// 지난 버전의 경험을 템플릿으로 복사해 이 버전에 붙인다(웹의 '이전 버전에서 가져오기' 와 같다).
    /// 붙였으면 true, App Clip 이 없거나 이미 있으면 false.
    /// 지난 버전이 없으면(앱 클립을 처음 내는 버전) 빈 경험('열기')을 새로 만든다 — 부제 · 카드 그림은
    /// 이어서 `fillAppClipLocalizations` 가 APPSTORE.md 와 레포의 `docs/app-clip/card.png` 로 채운다.
    @discardableResult
    static func ensureAppClipDefaultExperience(appId: String, versionId: String) async throws -> Bool {
        let clips = (try await api("GET", "/v1/apps/\(appId)/appClips?limit=1")["data"] as? [[String: Any]]) ?? []
        guard let clipId = clips.first?["id"] as? String else { return false }
        let mine = try await api("GET", "/v1/appStoreVersions/\(versionId)/relationships/appClipDefaultExperience")
        if mine["data"] is [String: Any] { return false }
        // 템플릿: 이 클립의 다른 버전에 붙은 기본 경험 (가장 최근 것이 목록 앞에 온다는 보장이 없어 버전 문자열로 고른다)
        let list = try await api("GET", "/v1/appClips/\(clipId)/appClipDefaultExperiences?limit=50"
            + "&include=releaseWithAppStoreVersion&fields[appStoreVersions]=versionString")
        let versions = Dictionary(uniqueKeysWithValues: ((list["included"] as? [[String: Any]]) ?? []).compactMap { v -> (String, String)? in
            guard let id = v["id"] as? String,
                  let s = (v["attributes"] as? [String: Any])?["versionString"] as? String else { return nil }
            return (id, s)
        })
        let candidates = ((list["data"] as? [[String: Any]]) ?? []).compactMap { e -> (id: String, version: String)? in
            guard let id = e["id"] as? String else { return nil }
            let rel = ((e["relationships"] as? [String: Any])?["releaseWithAppStoreVersion"] as? [String: Any])?["data"] as? [String: Any]
            let vid = rel?["id"] as? String
            if vid == versionId { return nil }
            return (id, vid.flatMap { versions[$0] } ?? "")
        }
        guard let template = candidates.max(by: { $0.version.compare($1.version, options: .numeric) == .orderedAscending }) else {
            // 처음 내는 앱 클립 — 복사할 것이 없으니 새로 만든다
            _ = try await api("POST", "/v1/appClipDefaultExperiences", body: try JSONSerialization.data(withJSONObject: ["data": [
                "type": "appClipDefaultExperiences",
                "attributes": ["action": "OPEN"],
                "relationships": [
                    "appClip": ["data": ["type": "appClips", "id": clipId]],
                    "releaseWithAppStoreVersion": ["data": ["type": "appStoreVersions", "id": versionId]],
                ],
            ]]))
            return true
        }
        let payload: [String: Any] = ["data": [
            "type": "appClipDefaultExperiences",
            "relationships": [
                "appClip": ["data": ["type": "appClips", "id": clipId]],
                "releaseWithAppStoreVersion": ["data": ["type": "appStoreVersions", "id": versionId]],
                "appClipDefaultExperienceTemplate": ["data": ["type": "appClipDefaultExperiences", "id": template.id]],
            ],
        ]]
        _ = try await api("POST", "/v1/appClipDefaultExperiences", body: try JSONSerialization.data(withJSONObject: payload))
        return true
    }

    /// App Clip 카드(기본 경험)는 그 버전의 **모든 스토어 언어**에 부제가 있어야 한다 — 하나라도 빠지면 409 로 묶음이 빈다.
    /// 복사해 온 카드에는 예전 언어만 있어, 언어를 늘린 다음 배포가 여기서 막혔다(두번알림 2026.51.1).
    /// 없는 언어만 만들고 카드 그림은 이미 있는 언어의 것을 그대로 쓴다. 있는 언어는 건드리지 않는다.
    /// - subtitle: 그 언어의 부제. nil 이면 건너뛰고 `missing` 으로 돌려준다.
    /// - card: 걸린 그림이 하나도 없을 때(처음 만든 경험) 쓸 레포의 카드 그림(1800×1200). 없으면 그림 없이 만든다.
    static func fillAppClipLocalizations(versionId: String, card: URL? = nil, subtitle: (String) -> String?) async throws
        -> (added: [String], missing: [String]) {
        let mine = try await api("GET", "/v1/appStoreVersions/\(versionId)/relationships/appClipDefaultExperience")
        guard let expId = (mine["data"] as? [String: Any])?["id"] as? String else { return ([], []) }
        let cur = try await api("GET", "/v1/appClipDefaultExperiences/\(expId)/appClipDefaultExperienceLocalizations"
            + "?limit=50&include=appClipHeaderImage")
        let have = Set(((cur["data"] as? [[String: Any]]) ?? []).compactMap {
            ($0["attributes"] as? [String: Any])?["locale"] as? String
        })
        let want = try await versionLocalizations(versionId: versionId).map(\.locale).filter { !have.contains($0) }.sorted()
        guard !want.isEmpty else { return ([], []) }
        var image = try await appClipCardImage((cur["included"] as? [[String: Any]]) ?? [])
        if image == nil, let card, FileManager.default.fileExists(atPath: card.path) {
            // 레포 파일을 그대로 올리되 지울 것은 임시 사본이다
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent("appclip-card-\(UUID().uuidString).\(card.pathExtension)")
            try FileManager.default.copyItem(at: card, to: copy)
            image = copy
        }
        defer { if let image { try? FileManager.default.removeItem(at: image) } }

        var added: [String] = [], missing: [String] = []
        for locale in want {
            guard let text = subtitle(locale), !text.isEmpty else { missing.append(locale); continue }
            guard let loc = try await send("POST", "/v1/appClipDefaultExperienceLocalizations", [
                "type": "appClipDefaultExperienceLocalizations",
                "attributes": ["locale": locale, "subtitle": String(text.prefix(56))],
                "relationships": ["appClipDefaultExperience": link("appClipDefaultExperiences", expId)],
            ]) else { missing.append(locale); continue }
            if let image {
                do {
                    try await uploadAsset(type: "appClipHeaderImages", attributes: [:],
                                          parent: ("appClipDefaultExperienceLocalization",
                                                   "appClipDefaultExperienceLocalizations", loc.id),
                                          file: image, commitChecksum: true)
                } catch {
                    // 그림 없는 언어를 남기면 다음 번에 '이미 있음' 으로 지나친다 — 방금 만든 것을 거둔다
                    _ = try? await api("DELETE", "/v1/appClipDefaultExperienceLocalizations/\(loc.id)")
                    throw error
                }
            }
            added.append(locale)
        }
        // 방금 올린 그림을 애플이 처리하는 동안은 묶음에 들어가지 않는다 (HEADER_IMAGE_UPLOAD_IN_PROGRESS)
        for _ in 0..<24 where image != nil && !added.isEmpty {
            let now = try await api("GET", "/v1/appClipDefaultExperiences/\(expId)/appClipDefaultExperienceLocalizations"
                + "?limit=50&include=appClipHeaderImage")
            let states = ((now["included"] as? [[String: Any]]) ?? []).map {
                (($0["attributes"] as? [String: Any])?["assetDeliveryState"] as? [String: Any])?["state"] as? String
            }
            if states.allSatisfy({ $0 == "COMPLETE" || $0 == "FAILED" }) { break }
            try await Task.sleep(for: .seconds(5))
        }
        return (added, missing)
    }

    /// 이미 걸려 있는 카드 그림을 임시 파일로 받는다(투명 정보가 없게 JPG 로). 걸린 그림이 없으면 nil.
    private static func appClipCardImage(_ included: [[String: Any]]) async throws -> URL? {
        for item in included {
            guard let asset = (item["attributes"] as? [String: Any])?["imageAsset"] as? [String: Any],
                  let template = asset["templateUrl"] as? String,
                  let w = asset["width"] as? Int, let h = asset["height"] as? Int,
                  let url = URL(string: template.replacingOccurrences(of: "{w}", with: "\(w)")
                    .replacingOccurrences(of: "{h}", with: "\(h)").replacingOccurrences(of: "{f}", with: "jpg"))
            else { continue }
            let (data, res) = try await URLSession.shared.data(from: url)
            guard (res as? HTTPURLResponse)?.statusCode == 200 else { continue }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("appclip-card-\(UUID().uuidString).jpg")
            try data.write(to: file)
            return file
        }
        return nil
    }

    /// 제출 버튼. 여기서부터 애플이 본다 — 되돌리려면 심사를 취소해야 한다.
    static func submit(submissionId: String) async throws {
        let payload: [String: Any] = ["data": [
            "type": "reviewSubmissions", "id": submissionId, "attributes": ["submitted": true],
        ]]
        _ = try await api("PATCH", "/v1/reviewSubmissions/\(submissionId)",
                          body: try JSONSerialization.data(withJSONObject: payload))
    }

    /// 심사가 돌려보낸 묶음(UNRESOLVED_ISSUES)의 거절된 항목을 '해결함' 으로 표시한다.
    /// 이걸 하지 않고 `submitted: true` 를 보내면 409 ("This resource cannot be reviewed") 다 — 웹의 [다시 제출] 이 하는 일.
    static func resolveRejectedItems(submissionId: String) async throws {
        let j = try await api("GET", "/v1/reviewSubmissions/\(submissionId)/items?fields[reviewSubmissionItems]=state")
        for item in j["data"] as? [[String: Any]] ?? [] {
            guard let id = item["id"] as? String,
                  (item["attributes"] as? [String: Any])?["state"] as? String == "REJECTED" else { continue }
            let payload: [String: Any] = ["data": [
                "type": "reviewSubmissionItems", "id": id, "attributes": ["resolved": true],
            ]]
            _ = try await api("PATCH", "/v1/reviewSubmissionItems/\(id)",
                              body: try JSONSerialization.data(withJSONObject: payload))
        }
    }

    static func cancelSubmission(submissionId: String) async throws {
        let payload: [String: Any] = ["data": [
            "type": "reviewSubmissions", "id": submissionId, "attributes": ["canceled": true],
        ]]
        _ = try await api("PATCH", "/v1/reviewSubmissions/\(submissionId)",
                          body: try JSONSerialization.data(withJSONObject: payload))
    }

    /// '출시 대기' 를 실제 출시로. 웹에서 [출시] 를 누르는 것과 같은 일이다.
    static func releaseVersion(versionId: String) async throws {
        let payload: [String: Any] = ["data": [
            "type": "appStoreVersionReleaseRequests",
            "relationships": ["appStoreVersion": ["data": ["type": "appStoreVersions", "id": versionId]]],
        ]]
        _ = try await api("POST", "/v1/appStoreVersionReleaseRequests",
                          body: try JSONSerialization.data(withJSONObject: payload))
    }

    // ── 제출 전에 사람이 해야만 하는 것들 (확인만 한다) ──────────────────
    /// 판매 지역이 정해져 있나. 안 정하면 제출 버튼이 안 눌린다 (404 = 아직 미설정).
    static func availabilitySet(appId: String) async -> Bool {
        do { _ = try await api("GET", "/v1/apps/\(appId)/appAvailabilityV2"); return true }
        catch { return false }
    }

    /// 가격이 정해져 있나 — 기준 지역이 잡혀 있으면 가격표가 선 것이다.
    static func priceSet(appId: String) async -> Bool {
        do {
            let j = try await api("GET", "/v1/appPriceSchedules/\(appId)/baseTerritory")
            return (j["data"] as? [String: Any])?["id"] != nil
        } catch { return false }
    }

    /// App Store Connect 의 상품 하나 — 인앱 구매(소모성·비소모성)와 자동 갱신 구독을 같이 다룬다.
    /// 구독은 inAppPurchasesV2 에 나오지 않고 구독 그룹 아래에만 있고, 심사에 싣는 길도 따로다.
    struct StoreProduct {
        enum Kind { case purchase, subscription }
        let id: String
        let productId: String
        let state: String
        let kind: Kind

        /// 아직 애플에 낸 적이 없고, 낼 준비는 끝난 상품. 버전과 함께 싣지 않으면
        /// 심사자가 페이월을 보고 "인앱 상품이 심사에 안 올라왔다" 로 거절한다 (지침 2.1(b)).
        var readyToSubmit: Bool { state == "READY_TO_SUBMIT" }
        /// 정보가 모자라 낼 수도 없는 상품 (심사용 스크린샷 · 가격 · 현지화 빠짐, 또는 거절됨).
        var needsDeveloper: Bool {
            ["MISSING_METADATA", "DEVELOPER_ACTION_NEEDED", "REJECTED"].contains(state)
        }
    }

    static func storeProducts(appId: String) async throws -> [StoreProduct] {
        let j = try await api("GET", "/v1/apps/\(appId)/inAppPurchasesV2?limit=200"
            + "&fields[inAppPurchases]=productId,state")
        var out = (j["data"] as? [[String: Any]] ?? []).compactMap { item -> StoreProduct? in
            guard let id = item["id"] as? String else { return nil }
            let a = item["attributes"] as? [String: Any] ?? [:]
            return StoreProduct(id: id, productId: a["productId"] as? String ?? id,
                                state: a["state"] as? String ?? "", kind: .purchase)
        }
        let g = try await api("GET", "/v1/apps/\(appId)/subscriptionGroups?limit=50&include=subscriptions"
                              + "&fields[subscriptions]=productId,state&limit[subscriptions]=50")
        out += (g["included"] as? [[String: Any]] ?? []).compactMap { item -> StoreProduct? in
            guard item["type"] as? String == "subscriptions", let id = item["id"] as? String else { return nil }
            let a = item["attributes"] as? [String: Any] ?? [:]
            return StoreProduct(id: id, productId: a["productId"] as? String ?? id,
                                state: a["state"] as? String ?? "", kind: .subscription)
        }
        return out
    }

    /// 상품을 다음 심사에 싣는다. **앱의 첫 인앱 구매 · 첫 구독은 여기로 실리지 않는다** —
    /// Apple 이 409(`FIRST_…_MUST_BE_SUBMITTED_ON_VERSION`, "no pending version")로 막고,
    /// 웹의 버전 페이지 '인앱 구입 및 구독' 에서 골라야만 붙는다.
    static func submitProduct(_ p: StoreProduct) async throws {
        let payload: [String: Any]
        switch p.kind {
        case .purchase:
            payload = ["data": [
                "type": "inAppPurchaseSubmissions",
                "relationships": ["inAppPurchaseV2": ["data": ["type": "inAppPurchases", "id": p.id]]],
            ]]
            _ = try await api("POST", "/v1/inAppPurchaseSubmissions",
                              body: try JSONSerialization.data(withJSONObject: payload))
        case .subscription:
            payload = ["data": [
                "type": "subscriptionSubmissions",
                "relationships": ["subscription": ["data": ["type": "subscriptions", "id": p.id]]],
            ]]
            _ = try await api("POST", "/v1/subscriptionSubmissions",
                              body: try JSONSerialization.data(withJSONObject: payload))
        }
    }

    /// 버전에 붙은 빌드와, 그 빌드가 수출 규정 준수(암호화) 질문에 답했는지. answer 가 nil 이면 답이 비어 있다.
    static func buildEncryptionAnswer(versionId: String) async throws -> (buildId: String?, answer: Bool?) {
        let j = try await api("GET", "/v1/appStoreVersions/\(versionId)/build?fields[builds]=usesNonExemptEncryption")
        let d = j["data"] as? [String: Any]
        let a = d?["attributes"] as? [String: Any]
        return (d?["id"] as? String, a?["usesNonExemptEncryption"] as? Bool)
    }

    /// 빌드의 수출 규정 준수 답을 적는다. 사람이 deploy.env 에 선언한 값만 넣는다.
    static func setBuildEncryption(buildId: String, usesNonExempt: Bool) async throws {
        let payload: [String: Any] = ["data": [
            "type": "builds", "id": buildId,
            "attributes": ["usesNonExemptEncryption": usesNonExempt],
        ]]
        _ = try await api("PATCH", "/v1/builds/\(buildId)",
                          body: try JSONSerialization.data(withJSONObject: payload))
    }

    /// App Store Connect 에 만들어진 상품 ID — 인앱결제와 자동 갱신 구독을 합친다.
    /// 구독은 inAppPurchasesV2 에 나오지 않고 구독 그룹 아래에만 있다. 그걸 빼먹으면
    /// 승인된 연간 구독도 "인앱결제 만들기" 로 잡혀 심사 제출이 막힌다.
    static func inAppPurchaseIds(appId: String) async throws -> [String] {
        let j = try await api("GET", "/v1/apps/\(appId)/inAppPurchasesV2?limit=50&fields[inAppPurchases]=productId")
        let data = j["data"] as? [[String: Any]] ?? []
        let iaps = data.compactMap { ($0["attributes"] as? [String: Any])?["productId"] as? String }
        return iaps + ((try? await subscriptionProductIds(appId: appId)) ?? [])
    }

    /// App Store Connect 에 자동 갱신 구독이 있나 — 심사 지침 3.1.2 의 이용약관 링크 검사가 쓴다
    static func subscriptionProductIds(appId: String) async throws -> [String] {
        let j = try await api("GET", "/v1/apps/\(appId)/subscriptionGroups?limit=50&include=subscriptions"
                              + "&fields[subscriptions]=productId&limit[subscriptions]=50")
        let included = j["included"] as? [[String: Any]] ?? []
        return included.compactMap {
            guard $0["type"] as? String == "subscriptions" else { return nil }
            return ($0["attributes"] as? [String: Any])?["productId"] as? String
        }
    }

    /// 앱에 **자체** 이용약관(EULA)이 올라가 있나. 있으면 표준 약관 링크를 설명에 넣지 않아도 된다.
    /// 없으면 애플이 404 로 답한다 — 그건 오류가 아니라 "표준 약관을 쓴다" 는 뜻이다.
    static func hasCustomEULA(appId: String) async throws -> Bool {
        do {
            let j = try await api("GET", "/v1/apps/\(appId)/endUserLicenseAgreement?fields[endUserLicenseAgreements]=agreementText")
            return j["data"] is [String: Any]
        } catch let e as APIError where e.status == 404 {
            return false
        }
    }
}
