import Foundation

// 검색 결과 영상 검사 — 심사에 내기 직전, 스토어의 언어 칸마다 레포의 영상이 정말 걸려 있는지 본다.
//
// 올리는 단계(pushCreatives)의 실패는 경고 한 줄로만 남아서, 그림이 걸린 채 심사에 들어가도 아무도 몰랐다.
// 심사가 시작되면 그림 · 영상은 심사를 취소해야만 바꿀 수 있으니 확인할 자리는 제출 직전뿐이다.
//
//  · 레포에 영상이 있는데 스토어에 안 걸렸다 → 한 번 다시 올리고, 그래도 없으면 제출을 멈춘다
//  · 레포에 영상이 없는 언어 → 막지 않고 결과에 말한다 (그 언어는 그림이 나간다)
enum SearchVideo {
    static let slot = "APP_STORE_SEARCH_RESULTS_ASSET"
    /// 영상을 스토어에 올린 뒤 레포에서 지웠다는 표시. 되살리는 방법이 적혀 있다.
    static let inStoreNote = "videos-in-store.txt"

    enum State: Equatable {
        case live                 // 레포의 영상(레포에서 지웠으면 스토어의 영상)이 걸려 있고 처리도 끝났다
        case processing           // 걸렸지만 애플이 아직 처리 중
        case wrong(String)        // 레포에 영상이 있는데 스토어는 다르다
        case none                 // 레포에 영상이 없다
    }

    struct Result {
        var rows: [(locale: String, state: State)] = []
        func locales(_ match: (State) -> Bool) -> [String] { rows.filter { match($0.state) }.map(\.locale) }
        var live: Int { locales { $0 == .live }.count }
        var processing: [String] { locales { $0 == .processing } }
        var missing: [String] { locales { $0 == .none } }
        var wrong: [(locale: String, why: String)] {
            rows.compactMap { if case .wrong(let why) = $0.state { return ($0.locale, why) } else { return nil } }
        }
        /// 배포 결과 줄에 붙는 한 마디
        var summary: String {
            let head = "검색 결과 영상 \(live)/\(rows.count)개 언어"
            return missing.isEmpty ? head : head + " (영상 없는 언어 \(missing.count))"
        }
    }

    /// 한 언어의 판단. `reference` 는 레포 영상의 이름표(내용 해시 포함), 레포에 영상이 없으면 nil.
    static func judge(reference: String?, placed: ASCClient.LibraryAsset?) -> State {
        guard let reference else {
            // 올라간 뒤 레포에서 지운 영상. 스토어 것이 원본이다
            guard let placed, placed.kind == .video else { return .none }
            switch placed.state {
            case "AWAITING_UPLOAD", "UPLOAD_COMPLETE": return .processing
            case "FAILED", "REJECTED", "ARCHIVED": return .wrong("애플이 받지 않았습니다 (\(placed.stateDetail ?? placed.state))")
            default: return .live
            }
        }
        guard let placed else { return .wrong("칸이 비어 있습니다") }
        guard placed.kind == .video else { return .wrong("영상 대신 그림이 걸려 있습니다 (\(placed.fileName))") }
        guard placed.referenceName == reference else { return .wrong("레포와 다른 영상이 걸려 있습니다 (\(placed.fileName))") }
        switch placed.state {
        case "AWAITING_UPLOAD", "UPLOAD_COMPLETE": return .processing
        case "FAILED", "REJECTED", "ARCHIVED": return .wrong("애플이 받지 않았습니다 (\(placed.stateDetail ?? placed.state))")
        default: return .live
        }
    }

    /// 스토어를 읽기만 한다.
    static func check(_ root: String, versionId: String) async throws -> Result {
        let texts = try await ASCClient.storeTexts(versionId: versionId)
        var files: [String: [StorePublish.CreativeFile]] = [:]
        for row in await StorePublish.creativePlan(root, locales: texts.map(\.locale)) {
            files[row.locale, default: []].append(row.file)
        }
        var out = Result()
        for t in texts.sorted(by: { $0.locale < $1.locale }) {
            let want = StorePublish.creativesFor(t.locale, resolved: files).byType[slot].flatMap { $0.kind == .video ? $0 : nil }
            let placed = try await ASCClient.creativePlacements(localizationId: t.id).first { $0.placementType == slot }?.asset
            out.rows.append((t.locale, judge(reference: want.map { StorePublish.creativeReference($0.file) ?? "" }, placed: placed)))
        }
        return out
    }

    /// 처리 중이면 끝날 때까지(최대 `wait` 초) 기다린다.
    static func settled(_ root: String, versionId: String, wait: TimeInterval, onLog: (String) -> Void) async throws -> Result {
        let deadline = Date().addingTimeInterval(wait)
        var r = try await check(root, versionId: versionId)
        if !r.processing.isEmpty { onLog("⏳ 검색 결과 영상을 애플이 처리하는 중입니다 (\(r.processing.count)개 언어)…") }
        while !r.processing.isEmpty && Date() < deadline {
            try? await Task.sleep(for: .seconds(15))
            r = try await check(root, versionId: versionId)
        }
        return r
    }

    static func lines(_ r: Result) -> [String] {
        var out: [String] = []
        if r.live > 0 { out.append("✅ 검색 결과 영상이 걸려 있습니다 — \(r.live)/\(r.rows.count)개 언어") }
        if !r.processing.isEmpty { out.append("⏳ 아직 처리 중 — \(names(r.processing))") }
        for w in r.wrong { out.append("❌ \(Locales.displayName(w.locale)) — \(w.why)") }
        if !r.missing.isEmpty {
            out.append("⚠️  검색 결과 영상이 레포에 없는 언어 \(r.missing.count)개 — \(names(r.missing)) (그림이 나갑니다)")
            out.append("   → \(StorePublish.canonicalCreativeDir)/<로케일>/search.mp4 에 두면 다음 배포가 올립니다")
        }
        return out
    }

    private static func names(_ locales: [String]) -> String {
        locales.prefix(6).map { Locales.displayName($0) }.joined(separator: ", ") + (locales.count > 6 ? " 외 \(locales.count - 6)" : "")
    }
}
