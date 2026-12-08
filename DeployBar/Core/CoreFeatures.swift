import Foundation

// 핵심 기능 체크리스트 — 배포 전에 "이 앱이 꼭 해야 하는 일" 이 되는지 사람이 확인한다.
//
//   정의: 앱 레포의 docs/core-features.json (레포가 원본)
//         { "features": [ { "id": "note", "title": "발표 화면 위에 메모 붙이기",
//                           "steps": ["Keynote 를 전체 화면으로", "메모를 새로 붙인다"],
//                           "expect": "메모가 Keynote 위에 떠 있다" } ] }
//   확인: DeployBar 카드에서 체크 → ~/Library/Application Support/DeployBar/core-checks/<앱>.json
//         (레포 밖에 둔다 — 체크했다고 '커밋 안 된 변경' 이 생기면 안 된다)
//
// 체크는 **확인한 그 코드에만** 유효하다. 앱에 들어가는 파일이 바뀌면(문서 · 스토어 문구 · 버전 번호만 바꾼 커밋은 빼고)
// 체크가 풀리고, 다 다시 확인할 때까지 배포가 잠긴다.
struct CoreFeature: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var steps: [String]? = nil
    var expect: String? = nil
}

enum CoreFeatures {
    static let file = "docs/core-features.json"

    enum Load {
        case none                  // 파일 없음 — 아직 정의하지 않은 앱
        case invalid(String)       // 파일은 있는데 읽지 못함
        case ok([CoreFeature])
    }

    private struct Doc: Codable { var features: [CoreFeature] }
    private struct Checks: Codable {
        var fingerprint: String
        var checked: [String: Date]
    }

    static func load(_ dir: String) -> Load {
        let url = URL(fileURLWithPath: dir).appendingPathComponent(file)
        guard let data = try? Data(contentsOf: url) else { return .none }
        do {
            let features = try JSONDecoder().decode(Doc.self, from: data).features
            if features.isEmpty { return .invalid("features 가 비어 있습니다") }
            let ids = features.map(\.id)
            if Set(ids).count != ids.count { return .invalid("같은 id 가 두 번 나옵니다") }
            if features.contains(where: { $0.id.isEmpty || $0.title.isEmpty }) { return .invalid("id 나 title 이 빈 항목이 있습니다") }
            return .ok(features)
        } catch {
            return .invalid("JSON 을 읽지 못했습니다 — \(error.localizedDescription)")
        }
    }

    // ── 체크 기록 ────────────────────────────────────────────────────────
    private static func checksURL(_ app: ManagedApp) -> URL {
        let dir = Config.supportDir.appendingPathComponent("core-checks", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = app.name.replacingOccurrences(of: "/", with: "_")
        return dir.appendingPathComponent("\(name).json")
    }

    /// 지금 코드에서 확인을 마친 항목. 코드가 바뀌었으면 비어 있다.
    static func checked(_ app: ManagedApp) -> Set<String> {
        guard let data = try? Data(contentsOf: checksURL(app)),
              let c = try? JSONDecoder().decode(Checks.self, from: data),
              c.fingerprint == GitInfo.shippingFingerprint(app) else { return [] }
        return Set(c.checked.keys)
    }

    static func set(_ app: ManagedApp, id: String, on: Bool) {
        let now = GitInfo.shippingFingerprint(app)
        var c = (try? Data(contentsOf: checksURL(app))).flatMap { try? JSONDecoder().decode(Checks.self, from: $0) }
            ?? Checks(fingerprint: now, checked: [:])
        if c.fingerprint != now { c = Checks(fingerprint: now, checked: [:]) }  // 옛 코드의 체크는 버린다
        c.checked[id] = on ? Date() : nil
        if let data = try? JSONEncoder().encode(c) { try? data.write(to: checksURL(app), options: .atomic) }
    }

    // ── 배포 준비 항목 ───────────────────────────────────────────────────
    static func readyItem(_ app: ManagedApp) -> ReadyItem {
        switch load(app.path) {
        case .none:
            // 정의가 없는 앱은 잠그지 않는다 — 정의를 쓰는 순간부터 잠근다
            return ReadyItem(key: "core", level: .need, title: "핵심 기능 정의 없음",
                             detail: "\(file) 이 없어 배포 전에 무엇을 확인할지 정해져 있지 않습니다",
                             todo: "핵심 기능 3~7개를 정의하면 배포 전에 체크리스트로 확인합니다")
        case .invalid(let why):
            return ReadyItem(key: "core", level: .blocked, title: "핵심 기능 정의를 읽지 못함",
                             detail: "\(file) — \(why)",
                             todo: "파일 형식을 고치세요")
        case .ok(let features):
            let done = checked(app)
            let left = features.filter { !done.contains($0.id) }
            if left.isEmpty {
                return ReadyItem(key: "core", level: .ok, title: "핵심 기능 \(features.count)가지 확인함",
                                 detail: "지금 코드에서 모두 확인했습니다 — 앱 코드가 바뀌면 다시 확인합니다")
            }
            let head = left.prefix(3).map(\.title).joined(separator: " · ")
            return ReadyItem(key: "core", level: .blocked,
                             title: "핵심 기능 확인 \(features.count - left.count)/\(features.count)",
                             detail: "남은 것: \(head)\(left.count > 3 ? " 외 \(left.count - 3)" : "")",
                             todo: "기기에서 되는지 확인하고 아래 목록에서 체크하세요 — 다 체크해야 배포가 풀립니다")
        }
    }
}

extension GitInfo {
    /// 앱에 들어가는 파일을 마지막으로 바꾼 커밋. 문서 · 스토어 문구 · 스크린샷 · 버전 번호 파일만 바꾼 커밋은 세지 않는다 —
    /// 릴리즈노트를 쓰거나 배포가 번호를 올렸다고 확인한 것이 풀리면 안 된다.
    static func shippingFingerprint(_ app: ManagedApp) -> String {
        let dir = app.path
        var spec = pathspec(dir)
        spec = (spec.isEmpty ? ["--", "."] : spec) + notShipped.map { ":(exclude)\($0)" }
        if let xc = AppRepo.resolve(app).versionXcconfig { spec.append(":(exclude)\(xc)") }
        let out = (try? Shell.capture("/usr/bin/git", ["log", "-n", "1", "--pretty=%H"] + spec, cwd: URL(fileURLWithPath: dir))) ?? ""
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
