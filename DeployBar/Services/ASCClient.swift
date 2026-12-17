import Foundation
import CryptoKit

// App Store Connect API 클라이언트 (CryptoKit ES256 JWT + URLSession, 의존성 0)
enum ASCClient {
    struct APIError: Error, LocalizedError {
        let status: Int
        let body: String
        /// 애플 오류 본문의 detail 을 꺼내 한 줄로. 이게 없으면 화면에는
        /// "DeployBar.ASCClient.APIError error 1." 만 남아 무엇이 왜 거부됐는지 알 수 없다.
        var errorDescription: String? {
            if let d = body.data(using: .utf8),
               let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
               let errs = j["errors"] as? [[String: Any]], !errs.isEmpty {
                let lines = errs.prefix(3).map { e -> String in
                    let detail = e["detail"] as? String ?? ""
                    return detail.isEmpty ? (e["title"] as? String ?? "") : detail
                }
                return "App Store Connect HTTP \(status) — " + lines.joined(separator: " / ")
            }
            return body.isEmpty ? "App Store Connect HTTP \(status)" : "App Store Connect HTTP \(status) — \(body.prefix(300))"
        }
    }

    static func base64url(_ d: Data) -> String {
        d.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func jwt() throws -> String {
        let asc = Config.asc
        guard !asc.keyId.isEmpty, !asc.issuer.isEmpty else {
            throw APIError(status: 0, body: "ASC_KEY_ID / ASC_ISSUER_ID 미설정 (asc.env 확인)")
        }
        let pem = try String(contentsOf: asc.keyPath, encoding: .utf8)
        let key = try P256.Signing.PrivateKey(pemRepresentation: pem)
        let headerStr = "{\"alg\":\"ES256\",\"kid\":\"\(asc.keyId)\",\"typ\":\"JWT\"}"
        let header = base64url(Data(headerStr.utf8))
        let now = Int(Date().timeIntervalSince1970)
        let payloadStr = "{\"iss\":\"\(asc.issuer)\",\"iat\":\(now),\"exp\":\(now + 1000),\"aud\":\"appstoreconnect-v1\"}"
        let payload = base64url(Data(payloadStr.utf8))
        let signingInput = "\(header).\(payload)"
        let sig = try key.signature(for: Data(signingInput.utf8))
        return "\(signingInput).\(base64url(sig.rawRepresentation))"
    }

    /// `filter[…]` 의 대괄호는 우리가 바꿔 둔다. `URL(string:)` 은 대괄호를 만나면 글자 전체를 다시 인코딩해
    /// 이미 바꿔 둔 `%20` 이 `%2520` 이 된다 — 빈칸 든 값으로 찾으면 늘 0건이었고, 자산 라이브러리에 이미 있는
    /// 그림 · 영상을 못 찾아 같은 이름으로 또 올리다 409 로 거절됐다(2026-12-18).
    static func apiURL(_ path: String) -> URL {
        let safe = path.contains("%")
            ? path.replacingOccurrences(of: "[", with: "%5B").replacingOccurrences(of: "]", with: "%5D")
            : path
        return URL(string: "https://api.appstoreconnect.apple.com\(safe)")!
    }

    @discardableResult
    static func api(_ method: String, _ path: String, body: Data? = nil) async throws -> [String: Any] {
        var req = URLRequest(url: apiURL(path))
        req.httpMethod = method
        req.setValue("Bearer \(try jwt())", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let body { req.httpBody = body }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        if code >= 400 {
            throw APIError(status: code, body: String(data: data, encoding: .utf8) ?? "")
        }
        if data.isEmpty { return [:] }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    // ── 조회 헬퍼 ──
    /// ⚠️ 애플의 `filter[bundleId]` 는 **앞부분 일치**다. `com.leeo.StickyPresenter` 로 물으면
    /// `com.leeo.StickyPresenter.Remote` 도 같이 오고, 그쪽이 먼저 올 때가 있다.
    /// 첫 줄을 그대로 쓰면 남의 레코드에서 인앱 상품을 찾아 "없다" 고 하고, 심사에도 싣지 못한다
    /// (스티키프레젠터 리모컨 1.2.0 이 '인앱 미제출' 로 거절된 까닭). 그래서 글자 그대로 같은 것만 고른다.
    static func appId(bundleId: String) async throws -> String? {
        let j = try await api("GET", "/v1/apps?filter[bundleId]=\(bundleId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? bundleId)&limit=200&fields[apps]=bundleId")
        let data = j["data"] as? [[String: Any]] ?? []
        let exact = data.first { ($0["attributes"] as? [String: Any])?["bundleId"] as? String == bundleId }
        return exact?["id"] as? String
    }

    struct Version { let id: String; let versionString: String; let state: String; var hasBuild: Bool = false }

    /// 한 앱에 iOS 와 macOS 가 같이 있으면(유니버설 구매) 버전도 빌드도 플랫폼마다 따로 간다.
    /// 플랫폼을 가리지 않고 읽으면 맥 카드가 iOS 버전을, iOS 카드가 맥 버전을 제 것으로 안다 —
    /// 그래서 버전과 빌드를 읽는 곳은 모두 플랫폼을 받는다.
    static func appStoreVersions(appId: String, platform: Platform) async throws -> [Version] {
        // build 관계를 같이 받는다 — '업로드는 했는데 버전에 빌드를 안 붙였다' 를 잡기 위해서다.
        // 이걸 모르면 심사 제출이 안 된 채로 "배포 완료" 로 보인다.
        //
        // ⚠️ include=build 가 반드시 있어야 한다. fields[...] 에 build 를 적는 것만으로는
        //    relationships.build 에 links 만 오고 data 는 아예 오지 않는다 → hasBuild 가
        //    **모든 버전에서 늘 false** 가 되어, 빌드를 제대로 붙여 놓은 앱에도
        //    "버전에 빌드 미연결" 경고가 영원히 뜬다. 사람이 고칠 수 없는 경고는
        //    체크리스트 전체의 신뢰를 깎으므로, 관계는 include 로 확실히 받는다.
        let j = try await api("GET", "/v1/apps/\(appId)/appStoreVersions?limit=10&filter[platform]=\(platform.ascPlatform)"
            + "&fields[appStoreVersions]=versionString,appStoreState,build"
            + "&include=build&fields[builds]=version")
        let data = j["data"] as? [[String: Any]] ?? []
        return data.compactMap { item in
            guard let id = item["id"] as? String,
                  let attr = item["attributes"] as? [String: Any] else { return nil }
            let rel = (item["relationships"] as? [String: Any])?["build"] as? [String: Any]
            let hasBuild = (rel?["data"] as? [String: Any])?["id"] != nil
            return Version(
                id: id,
                versionString: attr["versionString"] as? String ?? "",
                state: attr["appStoreState"] as? String ?? "",
                hasBuild: hasBuild
            )
        }
    }


    /// 가장 최근에 올라간 빌드 — 빌드번호와 **그 빌드의 마케팅 버전**을 함께.
    /// 마케팅 버전이 있어야 "이 버전 빌드가 아직 안 올라간 것" 과
    /// "올라갔는데 버전에 안 붙인 것" 을 가를 수 있다. 요청은 한 번 그대로다.
    struct Upload { let build: String; let version: String? }
    static func latestUpload(appId: String, platform: Platform) async throws -> Upload? {
        let j = try await api("GET", "/v1/builds?filter[app]=\(appId)&\(platform.buildFilter)&limit=1&sort=-uploadedDate"
            + "&fields[builds]=version,preReleaseVersion"
            + "&include=preReleaseVersion&fields[preReleaseVersions]=version")
        guard let item = (j["data"] as? [[String: Any]])?.first,
              let build = (item["attributes"] as? [String: Any])?["version"] as? String else { return nil }
        let pid = ((item["relationships"] as? [String: Any])?["preReleaseVersion"] as? [String: Any])?["data"] as? [String: Any]
        let version = (pid?["id"] as? String).flatMap { id in
            (j["included"] as? [[String: Any]])?.first { $0["id"] as? String == id }
                .flatMap { ($0["attributes"] as? [String: Any])?["version"] as? String }
        }
        return Upload(build: build, version: version)
    }

    // 특정 마케팅 버전(preReleaseVersion.version)에 이미 올라간 최신 빌드번호.
    // 그 버전으로 올라간 빌드가 아직 없으면 nil → 호출측에서 1부터 시작한다.
    static func latestBuild(appId: String, platform: Platform, marketingVersion: String) async throws -> Int? {
        let v = marketingVersion.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? marketingVersion
        let j = try await api("GET", "/v1/builds?filter[app]=\(appId)&\(platform.buildFilter)&filter[preReleaseVersion.version]=\(v)&limit=200&fields[builds]=version")
        let data = j["data"] as? [[String: Any]] ?? []
        let nums = data.compactMap { ($0["attributes"] as? [String: Any])?["version"] as? String }.compactMap { Int($0) }
        return nums.max()
    }

    /// 이 앱에 **여태까지 올라간 모든 빌드 중 가장 큰 번호** (마케팅 버전 무관).
    ///
    /// 왜 버전별 최고로는 모자란가: macOS 는 CFBundleVersion 이 마케팅 버전과 상관없이
    /// **직전 업로드보다 커야** 한다. v1.1.0 에 빌드 11 이 올라간 앱이 v1.1.2 를
    /// 빌드 1 로 올리면 애플이 409 로 거부한다 —
    /// "must contain a higher version than that of the previously uploaded version [11]".
    /// 더 큰 번호는 iOS 에서도 언제나 유효하므로, 두 플랫폼 다 이 값을 바닥으로 쓴다.
    static func maxBuild(appId: String, platform: Platform) async throws -> Int? {
        let j = try await api("GET", "/v1/builds?filter[app]=\(appId)&\(platform.buildFilter)&limit=200&fields[builds]=version")
        let data = j["data"] as? [[String: Any]] ?? []
        return data.compactMap { ($0["attributes"] as? [String: Any])?["version"] as? String }
            .compactMap { Int($0) }.max()
    }

    // 최근 업로드된 빌드들 — "방금 올린 게 진짜 도착했나" 를 확인하는 데 쓴다.
    struct BuildInfo { let build: String; let version: String; let state: String; let uploaded: String }
    static func recentBuilds(appId: String, platform: Platform, limit: Int = 8) async throws -> [BuildInfo] {
        let j = try await api("GET", "/v1/builds?filter[app]=\(appId)&\(platform.buildFilter)&limit=\(limit)&sort=-uploadedDate"
            + "&fields[builds]=version,processingState,uploadedDate,preReleaseVersion"
            + "&include=preReleaseVersion&fields[preReleaseVersions]=version")
        let data = j["data"] as? [[String: Any]] ?? []
        let included = j["included"] as? [[String: Any]] ?? []
        var verById: [String: String] = [:]
        for inc in included where inc["type"] as? String == "preReleaseVersions" {
            if let id = inc["id"] as? String,
               let v = (inc["attributes"] as? [String: Any])?["version"] as? String { verById[id] = v }
        }
        return data.map { d in
            let a = d["attributes"] as? [String: Any] ?? [:]
            let rel = ((d["relationships"] as? [String: Any])?["preReleaseVersion"] as? [String: Any])
            let vid = ((rel?["data"] as? [String: Any])?["id"] as? String) ?? ""
            return BuildInfo(build: a["version"] as? String ?? "?",
                             version: verById[vid] ?? "?",
                             state: a["processingState"] as? String ?? "?",
                             uploaded: a["uploadedDate"] as? String ?? "?")
        }
    }

    // ── 릴리즈노트 업로드 ──
    // whatsNew 를 같이 읽는다 — "이 버전에서 업그레이드된 사항" 이 비었는지 배포 **전에** 알아야 한다
    struct Localization {
        let id: String
        let locale: String
        var whatsNew: String = ""
        var isEmpty: Bool { whatsNew.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    static func versionLocalizations(versionId: String) async throws -> [Localization] {
        let j = try await api("GET", "/v1/appStoreVersions/\(versionId)/appStoreVersionLocalizations"
            + "?limit=50&fields[appStoreVersionLocalizations]=locale,whatsNew")
        let data = j["data"] as? [[String: Any]] ?? []
        return data.compactMap { item in
            guard let id = item["id"] as? String,
                  let attr = item["attributes"] as? [String: Any],
                  let locale = attr["locale"] as? String else { return nil }
            return Localization(id: id, locale: locale, whatsNew: attr["whatsNew"] as? String ?? "")
        }
    }

    static func patchWhatsNew(localizationId: String, whatsNew: String) async throws {
        let payload: [String: Any] = [
            "data": [
                "type": "appStoreVersionLocalizations",
                "id": localizationId,
                "attributes": ["whatsNew": whatsNew],
            ],
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        _ = try await api("PATCH", "/v1/appStoreVersionLocalizations/\(localizationId)", body: body)
    }
}
