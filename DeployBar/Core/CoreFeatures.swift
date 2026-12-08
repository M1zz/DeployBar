import Foundation

// 핵심 기능 체크리스트 — 배포 전에 "이 앱이 꼭 해야 하는 일" 이 되는지 확인한다.
//
//   정의: 앱 레포의 docs/core-features.json (레포가 원본)
//         { "features": [ { "id": "note", "title": "발표 화면 위에 메모 붙이기",
//                           "test": "AppTests/NoteTests",
//                           "steps": ["Keynote 를 전체 화면으로", "메모를 새로 붙인다"],
//                           "expect": "메모가 Keynote 위에 떠 있다" } ] }
//   확인: test 가 적힌 기능은 DeployBar 가 배포 전 게이트에서 그 테스트를 돌려 통과하면 체크한다 (verify).
//         test 가 없는 기능만 사람이 카드에서 체크한다.
//         기록은 ~/Library/Application Support/DeployBar/core-checks/<앱>.json
//         (레포 밖에 둔다 — 체크했다고 '커밋 안 된 변경' 이 생기면 안 된다)
//
// 체크는 **확인한 그 코드에만** 유효하다. 앱에 들어가는 파일이 바뀌면(문서 · 스토어 문구 · 버전 번호만 바꾼 커밋은 빼고)
// 체크가 풀리고, 다 다시 확인할 때까지 배포가 잠긴다.
struct CoreFeature: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    /// xcodebuild 의 -only-testing 식별자 ("타겟/클래스" 또는 "타겟/클래스/테스트"). 있으면 DeployBar 가 돌려서 확인한다.
    var test: String? = nil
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
            let progress = "핵심 기능 확인 \(features.count - left.count)/\(features.count)"
            // 테스트가 적힌 기능은 배포 전 게이트가 확인한다 — 사람이 볼 것이 남았을 때만 잠근다
            let byHand = left.filter { $0.test == nil }
            if byHand.isEmpty {
                return ReadyItem(key: "core", level: .need, title: "\(progress) — 남은 것은 배포 때 테스트로 확인",
                                 detail: "남은 것: \(summary(left))",
                                 todo: "배포(또는 점검)하면 DeployBar 가 테스트를 돌려 확인합니다 — 실패하면 배포가 멈춥니다")
            }
            return ReadyItem(key: "core", level: .blocked, title: progress,
                             detail: "사람이 볼 것: \(summary(byHand))",
                             todo: "기기에서 되는지 확인하고 아래 목록에서 체크하세요 — 다 체크해야 배포가 풀립니다")
        }
    }

    private static func summary(_ features: [CoreFeature]) -> String {
        features.prefix(3).map(\.title).joined(separator: " · ") + (features.count > 3 ? " 외 \(features.count - 3)" : "")
    }

    // ── 테스트로 확인 ────────────────────────────────────────────────────
    /// test 가 적힌 기능 중 지금 코드에서 아직 확인하지 않은 것을 돌려 보고, 통과한 것을 체크한다.
    /// 통과하지 못한 기능과 그 이유를 돌려준다 (비어 있으면 다 통과).
    static func verify(_ app: ManagedApp, _ r: ResolvedApp, platform: Platform,
                       onLog: @escaping @Sendable (String) -> Void) async -> [(feature: CoreFeature, why: String)] {
        guard case .ok(let features) = load(app.path) else { return [] }
        let done = checked(app)
        let pending = features.filter { $0.test != nil && !done.contains($0.id) }
        guard !pending.isEmpty else { return [] }

        onLog("🧪 핵심 기능 테스트: \(pending.count)가지")
        guard let destination = testDestination(platform) else {
            return pending.map { ($0, "테스트를 돌릴 시뮬레이터가 없습니다") }
        }
        var failed: [(feature: CoreFeature, why: String)] = []
        // 기능마다 따로 돌린다 — 어느 기능이 안 되는지와, 테스트가 실제로 돌았는지를 기능 단위로 알아야 한다
        for f in pending {
            let args = ["test", r.projFlag, r.projContainer, "-scheme", r.scheme,
                        "-destination", destination, "-only-testing:\(f.test!)"]
            var why: String?
            do {
                let out = try await Shell.run("/usr/bin/xcodebuild", args, cwd: URL(fileURLWithPath: r.path)) { _ in }
                // 식별자가 틀려도 xcodebuild 는 "0개 실행" 으로 성공한다 — 그건 확인한 것이 아니다
                if executedTests(out) == 0 { why = "테스트가 하나도 돌지 않았습니다 — test 식별자 \(f.test!) 를 확인하세요" }
            } catch let e as Shell.Error {
                why = e.tail.split(separator: "\n").first.map(String.init) ?? "종료코드 \(e.code)"
            } catch {
                why = error.localizedDescription
            }
            if let why {
                onLog("   ❌ \(f.title) — \(why)")
                failed.append((f, why))
            } else {
                onLog("   ✓ \(f.title)")
                set(app, id: f.id, on: true)
            }
        }
        return failed
    }

    /// xcodebuild 출력에서 실제로 돈 테스트 수 (XCTest "Executed 3 tests" · Swift Testing "Test run with 3 tests")
    static func executedTests(_ output: String) -> Int {
        let pattern = try! NSRegularExpression(pattern: #"(?:Executed|Test run with) (\d+) tests?"#)
        let ns = output as NSString
        return pattern.matches(in: output, range: NSRange(location: 0, length: ns.length))
            .compactMap { Int(ns.substring(with: $0.range(at: 1))) }.max() ?? 0
    }

    /// 테스트를 돌릴 곳. 시뮬레이터는 가장 최신 런타임의 기기로 고른다 (구버전 런타임 기기는 destination 을 못 찾는다).
    static func testDestination(_ platform: Platform) -> String? {
        if platform == .macOS { return "platform=macOS" }
        let (runtime, device, simulator) = platform == .visionOS
            ? ("xrOS", "Vision", "visionOS Simulator") : ("iOS", "iPhone", "iOS Simulator")
        guard let out = try? Shell.capture("/usr/bin/xcrun", ["simctl", "list", "devices", "available", "--json"], timeout: 30),
              let json = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any],
              let runtimes = json["devices"] as? [String: [[String: Any]]] else { return nil }
        var best: (version: [Int], udid: String)?
        for (name, devices) in runtimes {
            guard let match = name.range(of: "\(runtime)-[0-9]+-[0-9]+", options: .regularExpression) else { continue }
            let version = name[match].split(separator: "-").compactMap { Int($0) }
            for d in devices where (d["name"] as? String)?.contains(device) == true {
                guard let udid = d["udid"] as? String else { continue }
                if best == nil || best!.version.lexicographicallyPrecedes(version) { best = (version, udid) }
            }
        }
        return best.map { "platform=\(simulator),id=\($0.udid)" }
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
