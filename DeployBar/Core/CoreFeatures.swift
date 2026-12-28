import Foundation

// 핵심 기능 체크리스트 — 배포 전에 "이 앱이 꼭 해야 하는 일" 이 되는지 확인한다.
//
//   정의: 앱 레포의 docs/core-features.json (레포가 원본)
//         { "features": [ { "id": "note", "title": "발표 화면 위에 메모 붙이기",
//                           "test": "AppTests/NoteTests",
//                           "steps": ["Keynote 를 전체 화면으로", "메모를 새로 붙인다"],
//                           "expect": "메모가 Keynote 위에 떠 있다" } ] }
//   확인: test 가 적힌 기능은 DeployBar 가 배포 전 게이트에서 그 테스트를 돌려 통과하면 체크한다 (verify).
//         test 가 없는 기능은 배포를 막지 않는다 — 사람이 체크하는 칸은 없다 (2026-12-26 뺐다). 목록에 '테스트 없음' 으로만 보인다.
//         기록은 ~/Library/Application Support/DeployBar/core-checks/<앱>.json
//         (레포 밖에 둔다 — 체크했다고 '커밋 안 된 변경' 이 생기면 안 된다)
//
// 체크는 **확인한 그 코드에만** 유효하다. 앱에 들어가는 파일이 바뀌면(문서 · 스토어 문구 · 버전 번호만 바꾼 커밋은 빼고)
// 체크가 풀리고, 다음 배포 때 테스트가 다시 돈다.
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

    /// 테스트를 통과한 기능을 적는다.
    private static func markPassed(_ app: ManagedApp, id: String) {
        let now = GitInfo.shippingFingerprint(app)
        var c = (try? Data(contentsOf: checksURL(app))).flatMap { try? JSONDecoder().decode(Checks.self, from: $0) }
            ?? Checks(fingerprint: now, checked: [:])
        if c.fingerprint != now { c = Checks(fingerprint: now, checked: [:]) }  // 옛 코드의 체크는 버린다
        c.checked[id] = Date()
        if let data = try? JSONEncoder().encode(c) { try? data.write(to: checksURL(app), options: .atomic) }
    }

    // ── 배포 준비 항목 ───────────────────────────────────────────────────
    static func readyItem(_ app: ManagedApp) -> ReadyItem {
        switch load(app.path) {
        case .none:
            // 정의가 없는 앱은 잠그지 않는다 — 정의를 쓰는 순간부터 잠근다
            return ReadyItem(key: "core", level: .need, title: "핵심 기능 정의 없음",
                             detail: "\(file) 이 없어 배포 전에 무엇을 확인할지 정해져 있지 않습니다",
                             todo: "핵심 기능 3~7개와 그 테스트를 정의하면 배포 전에 DeployBar 가 돌려 확인합니다")
        case .invalid(let why):
            return ReadyItem(key: "core", level: .blocked, title: "핵심 기능 정의를 읽지 못함",
                             detail: "\(file) — \(why)",
                             todo: "파일 형식을 고치세요")
        case .ok(let features):
            let done = checked(app)
            let tested = features.filter { $0.test != nil }
            let untested = features.filter { $0.test == nil }
            if tested.isEmpty {
                return ReadyItem(key: "core", level: .need, title: "핵심 기능에 테스트가 없음",
                                 detail: "확인하지 않고 나갑니다: \(summary(untested))",
                                 todo: "기능마다 테스트를 쓰고 \(file) 에 test 를 적으면 배포 전에 DeployBar 가 돌려 확인합니다")
            }
            let note = untested.isEmpty ? "" : " · 테스트가 없어 확인하지 않는 것: \(summary(untested))"
            let left = tested.filter { !done.contains($0.id) }
            if left.isEmpty {
                return ReadyItem(key: "core", level: .ok, title: "핵심 기능 \(tested.count)가지 확인함",
                                 detail: "지금 코드에서 테스트를 통과했습니다 — 앱 코드가 바뀌면 다시 확인합니다" + note)
            }
            return ReadyItem(key: "core", level: .need,
                             title: "핵심 기능 확인 \(tested.count - left.count)/\(tested.count) — 남은 것은 배포 때 테스트로 확인",
                             detail: "남은 것: \(summary(left))" + note,
                             todo: "배포(또는 점검)하면 DeployBar 가 테스트를 돌려 확인합니다 — 실패하면 배포가 멈춥니다")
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
        // 배포하는 플랫폼에서 돌리되, 시험 타겟이 그 플랫폼을 지원하지 않으면 지원하는 플랫폼에서 돌린다
        let order = [platform] + (r.platforms + [.iOS]).filter { $0 != platform }
        var schemes: [(platform: Platform, scheme: String, targets: [String: String])] = []
        for p in order where !schemes.contains(where: { $0.platform == p }) {
            let scheme = p == platform ? r.scheme : AppRepo.resolve(app, as: p).scheme
            schemes.append((p, scheme, schemes.first { $0.scheme == scheme }?.targets ?? testTargets(r, scheme: scheme)))
        }
        var destinations: [Platform: String] = [:]
        var failed: [(feature: CoreFeature, why: String)] = []
        // 기능마다 따로 돌린다 — 어느 기능이 안 되는지와, 테스트가 실제로 돌았는지를 기능 단위로 알아야 한다
        for f in pending {
            let place = testPlace(f.test!, schemes) ?? (platform, r.scheme)
            guard let destination = destinations[place.platform] ?? testDestination(place.platform) else {
                onLog("   ❌ \(f.title) — \(place.platform.rawValue) 시뮬레이터가 없습니다")
                failed.append((f, "테스트를 돌릴 \(place.platform.rawValue) 시뮬레이터가 없습니다"))
                continue
            }
            if destinations[place.platform] == nil {
                destinations[place.platform] = destination
                if place.platform != platform { onLog("   ↳ 시험이 \(platform.rawValue) 를 지원하지 않아 \(place.platform.rawValue) 에서 돌립니다") }
            }
            let args = ["test", r.projFlag, r.projContainer, "-scheme", place.scheme,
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
                markPassed(app, id: f.id)
            }
        }
        return failed
    }

    /// 시험을 돌릴 플랫폼과 스킴: 앞에서부터 보아 그 시험 타겟이 스킴에 들어 있고 그 플랫폼을 지원하는 첫 곳.
    static func testPlace(_ test: String, _ schemes: [(platform: Platform, scheme: String, targets: [String: String])])
        -> (platform: Platform, scheme: String)? {
        let target = String(test.split(separator: "/").first ?? "")
        return schemes.first { s in
            (s.targets[target] ?? "").lowercased().split(separator: " ").contains(Substring(sdk(s.platform)))
        }.map { ($0.platform, $0.scheme) }
    }

    private static func sdk(_ platform: Platform) -> String {
        switch platform {
        case .iOS: return "iphonesimulator"
        case .macOS: return "macosx"
        case .visionOS: return "xrsimulator"
        case .tvOS: return "appletvsimulator"
        }
    }

    /// 스킴의 test 에 들어 있는 타겟 → SUPPORTED_PLATFORMS. 시험이 없는 스킴이면 비어 있다.
    private static func testTargets(_ r: ResolvedApp, scheme: String) -> [String: String] {
        guard let out = try? Shell.capture("/usr/bin/xcodebuild",
                                           ["-showBuildSettings", "-json", r.projFlag, r.projContainer, "-scheme", scheme, "test"],
                                           cwd: URL(fileURLWithPath: r.path), timeout: 90),
              let list = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [[String: Any]] else { return [:] }
        var targets: [String: String] = [:]
        for t in list {
            guard let name = t["target"] as? String, let bs = t["buildSettings"] as? [String: Any] else { continue }
            targets[name] = bs["SUPPORTED_PLATFORMS"] as? String
        }
        return targets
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
        let (runtime, device, simulator): (String, String, String)
        switch platform {
        case .macOS: return "platform=macOS"
        case .visionOS: (runtime, device, simulator) = ("xrOS", "Vision", "visionOS Simulator")
        case .tvOS: (runtime, device, simulator) = ("tvOS", "Apple TV", "tvOS Simulator")
        case .iOS: (runtime, device, simulator) = ("iOS", "iPhone", "iOS Simulator")
        }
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
        let out = (try? Shell.capture("/usr/bin/git", ["log", "-n", "30", "--pretty=%H"] + spec, cwd: URL(fileURLWithPath: dir))) ?? ""
        let commits = out.split(separator: "\n").map(String.init)
        return commits.first { !onlyVersionNumbers(dir, $0, spec) } ?? commits.first ?? ""
    }
}
