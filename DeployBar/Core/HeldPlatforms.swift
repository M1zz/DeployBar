import Foundation

/// 앞 버전이 아직 심사에 걸려 있어 이번 배포에서 건너뛴 플랫폼.
///
/// 애플은 심사에 낸 버전이 있는 플랫폼에는 새 버전을 만들지 못하게 한다(HTTP 409). 예전엔 그걸 모르고
/// 맥 · 비전판을 빌드해 올린 뒤에야 거절당했고, 아이폰판이 잘 나간 배포까지 '미완' 으로 끝났다 (2027-01-02).
/// 건너뛴 것은 파일에 적어 두고, 그 심사가 끝나면 이어서 낸다 (Store+Held).
struct HeldPlatform: Codable, Equatable {
    var path: String
    var platform: String        // Platform.rawValue
    /// 심사에 걸려 있던 그 버전 — 이보다 높은 것이 나갔으면 누가 이미 낸 것이다
    var blocking: String
    var since: Date
    var attempts = 0
    var lastAttempt: Date?

    /// 심사가 끝났나, 이어서 내도 되나.
    enum Step: Equatable {
        case wait
        case go
        /// 이어 내지 않고 목록에서 뺀다. 사람이 알아야 하면 이유를 준다.
        case drop(String?)
    }

    /// 이어 내는 시도는 두 번까지 — 실패하는 빌드를 밤새 되풀이하지 않는다.
    static let maxAttempts = 2
    static let retryAfter: TimeInterval = 3 * 3600

    /// changed: 마지막 배포 뒤에 앱에 들어가는 코드가 바뀌었거나 커밋 안 된 변경이 있다.
    func step(live: String?, review: String?, changed: Bool, now: Date = Date()) -> Step {
        if let review, ASCState.isSubmitted(review) { return .wait }
        if let review, ASCState.isRejected(review) {
            return .drop("앞 버전 v\(blocking) 이 \(ASCState.label(review) ?? "거부됨") 상태입니다 — 이유를 보고 고친 뒤 다시 배포하세요")
        }
        if let live, Status.cmpVer(live, blocking) > 0 { return .drop(nil) }
        // 다음 버전을 만들던 코드가 이 플랫폼에만 먼저 나가면 안 된다
        if changed { return .drop("그 사이 코드가 바뀌어 이어 내지 않았습니다 — 다음 배포가 함께 냅니다") }
        if attempts >= Self.maxAttempts {
            return .drop("두 번 시도했지만 내지 못했습니다 — 로그를 보고 다시 배포하세요")
        }
        if let lastAttempt, now.timeIntervalSince(lastAttempt) < Self.retryAfter { return .wait }
        return .go
    }

    // ── 저장 ──
    static var url: URL { Config.supportDir.appendingPathComponent("held-platforms.json") }
    static func load() -> [HeldPlatform] {
        guard let d = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([HeldPlatform].self, from: d)) ?? []
    }
    static func save(_ all: [HeldPlatform]) {
        guard let d = try? JSONEncoder().encode(all) else { return }
        try? d.write(to: url, options: .atomic)
    }
    static func put(_ h: HeldPlatform) {
        save(load().filter { !($0.path == h.path && $0.platform == h.platform) } + [h])
    }
    static func remove(path: String, platform: String) {
        let all = load()
        let left = all.filter { !($0.path == path && $0.platform == platform) }
        if left.count != all.count { save(left) }
    }

    /// 이번에 돌 바퀴와 건너뛸 플랫폼을 가른다. 첫 플랫폼(대표)은 여기서 빼지 않는다 —
    /// 그쪽이 심사 중이면 배포 자체가 시작되지 않고, 창의 [심사 취소하고 다시 배포] 는 사람이 고른 것이다.
    /// submitted: 그 플랫폼에서 심사에 걸려 있는 버전 번호 (모르면 nil — 못 물어본 것으로 건너뛰지 않는다)
    static func split(_ rounds: [Platform?], submitted: [Platform: String]) -> (run: [Platform?], skip: [(Platform, String)]) {
        var run: [Platform?] = [], skip: [(Platform, String)] = []
        for (i, p) in rounds.enumerated() {
            if i > 0, let p, let v = submitted[p] { skip.append((p, v)) } else { run.append(p) }
        }
        return (run, skip)
    }

    static func note(_ skip: [(Platform, String)]) -> String {
        skip.map { "\($0.0.rawValue) 은 앞 버전 v\($0.1) 심사가 끝나면 이어서 냅니다" }.joined(separator: " · ")
    }
}
