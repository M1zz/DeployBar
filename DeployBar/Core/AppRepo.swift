import Foundation

// 관리 대상 앱 레지스트리 + 프로젝트 설정 자동 해석
final class BuildCache: @unchecked Sendable {
    private var map: [String: BuildInfo] = [:]
    private let lock = NSLock()
    func get(_ k: String) -> BuildInfo? { lock.lock(); defer { lock.unlock() }; return map[k] }
    func set(_ k: String, _ v: BuildInfo) { lock.lock(); defer { lock.unlock() }; map[k] = v }
    func clear() { lock.lock(); defer { lock.unlock() }; map.removeAll() }
    func remove(_ k: String) { lock.lock(); defer { lock.unlock() }; map[k] = nil }
}

/// 지금 도는 배포가 고른 플랫폼 (앱 경로 → 플랫폼). PLATFORM 에 둘 이상 적힌 앱을 플랫폼마다 한 바퀴씩
/// 돌릴 때 그 바퀴 동안 buildSettings 가 이 값을 쓴다 — 아래의 모든 호출이 info.platform 하나를 읽으므로
/// 여기 한 곳만 바꾸면 archive·업로드·버전·스크린샷·제출이 그 플랫폼으로 간다.
/// `cli` 는 명령줄 `--platform` 이 넣는 값으로 모든 앱에 걸린다 (명령 한 번에 앱 하나).
final class RunPlatform: @unchecked Sendable {
    private var map: [String: Platform] = [:]
    private let lock = NSLock()
    var cli: Platform?
    func get(_ k: String) -> Platform? { lock.lock(); defer { lock.unlock() }; return map[k] ?? cli }
    func set(_ k: String, _ v: Platform) { lock.lock(); defer { lock.unlock() }; map[k] = v }
    func remove(_ k: String) { lock.lock(); defer { lock.unlock() }; map[k] = nil }
}

enum AppRepo {
    static let cache = BuildCache()
    static let runPlatform = RunPlatform()

    // 관리 대상 앱들이 모여 있는 루트 — 이 아래에서 앱을 자동 발견한다.
    static let root = "/Users/hyunholee/Documents/workspace/Auto"
    // 자동 발견에서 제외할 폴더 (배포 도구 자신 등). Swift 패키지(xcodeproj 없음)는 자동으로 빠진다.
    static let excludedDirs: Set<String> = ["DeployBar"]

    /// 폴더 이름이 바뀌어도 그대로인 열쇠 = 최상단 .xcodeproj/.xcworkspace 파일 이름.
    /// 폴더 이름은 사람이 언제든 바꾸므로 신원으로 쓸 수 없다.
    static func projectKey(_ path: String) -> String? {
        (try? FileManager.default.contentsOfDirectory(atPath: path))?
            .filter { $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".xcworkspace") }
            .sorted().first
    }

    /// 프로젝트 파일만 덩그러니 있고 소스도 git 도 없는 폴더.
    /// 폴더 이름을 바꾸거나 옮기고 남은 껍데기라, 앱으로 잡으면 '오류' 카드만 늘어난다.
    static func isEmptyShell(_ path: String) -> Bool {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(atPath: path)) ?? []
        if files.contains(".git") { return false }
        let others = files.filter {
            !$0.hasPrefix(".") && !$0.hasSuffix(".xcodeproj") && !$0.hasSuffix(".xcworkspace")
        }
        return others.isEmpty
    }

    // root 바로 아래 폴더 중 .xcodeproj/.xcworkspace 를 가진 것을 배포 대상 앱으로 발견한다.
    static func discover() -> [ManagedApp] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: root) else { return [] }
        var apps: [ManagedApp] = []
        for name in entries.sorted(by: { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }) {
            if name.hasPrefix(".") || excludedDirs.contains(name) { continue }
            let dir = "\(root)/\(name)"
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue else { continue }
            let files = (try? fm.contentsOfDirectory(atPath: dir)) ?? []
            let hasProject = files.contains { $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".xcworkspace") }
            // 껍데기 폴더는 앱이 아니다 — skipped() 에서 이유와 함께 보여 준다
            if hasProject && !isEmptyShell(dir) {
                apps.append(ManagedApp(name: name, path: dir, key: projectKey(dir)))
            }
            // 앱 폴더 안에 따로 배포하는 앱 (맥 앱 레포 안의 아이폰 리모컨 같은 것)
            for sub in nestedAppDirs(dir) {
                let path = "\(dir)/\(sub)"
                if !isEmptyShell(path) { apps.append(ManagedApp(name: sub, path: path, key: projectKey(path))) }
            }
        }
        return apps
    }

    /// 앱 폴더 바로 아래에서 **따로 배포하는 앱** 폴더 이름들.
    /// 자기 .xcodeproj 와 deploy.env 가 둘 다 있어야 한다 — deploy.env 가 "이건 별개 앱이다" 라는 선언이다.
    /// (도구·예제·테스트용 하위 프로젝트까지 앱으로 잡지 않게, 프로젝트만으로는 고르지 않는다)
    static func nestedAppDirs(_ dir: String) -> [String] {
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).sorted().filter { name in
            if name.hasPrefix(".") || name == "build" { return false }
            let sub = "\(dir)/\(name)"
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: sub, isDirectory: &isDir), isDir.boolValue else { return false }
            let files = (try? fm.contentsOfDirectory(atPath: sub)) ?? []
            return files.contains("deploy.env") && files.contains { $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".xcworkspace") }
        }
    }

    /// 루트 아래에 있는데 관리 대상이 **안 된** 폴더와 그 이유.
    /// "내 앱이 목록에 왜 없지?" 를 사람이 폴더를 뒤져 알아내게 두지 않는다.
    struct Skipped: Identifiable, Hashable {
        var name: String, path: String, reason: String, fixable: Bool
        var id: String { path }
    }
    static func skipped() -> [Skipped] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: root) else { return [] }
        var out: [Skipped] = []
        for name in entries.sorted(by: { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }) {
            if name.hasPrefix(".") || excludedDirs.contains(name) { continue }
            let dir = "\(root)/\(name)"
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue else { continue }
            let files = (try? fm.contentsOfDirectory(atPath: dir)) ?? []
            let projects = files.filter { $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".xcworkspace") }
            if !projects.isEmpty && isEmptyShell(dir) {
                out.append(Skipped(
                    name: name, path: dir,
                    reason: "\(projects[0]) 만 있고 소스도 git 도 없습니다 — 폴더 이름을 바꾸고 남은 껍데기로 보입니다",
                    fixable: true))
            } else if projects.isEmpty {
                // Swift 패키지·문서 폴더는 앱이 아니므로 제외가 맞다. 다만 왜 빠졌는지는 보여 준다.
                let isPackage = files.contains("Package.swift")
                let deeper = (try? fm.subpathsOfDirectory(atPath: dir))?
                    .first { $0.hasSuffix(".xcodeproj") && !$0.contains("/.") }
                out.append(Skipped(
                    name: name, path: dir,
                    reason: isPackage ? "Swift 패키지 (앱이 아님) — 제외가 맞습니다"
                        : deeper != nil ? "Xcode 프로젝트가 폴더 안쪽에 있습니다: \(deeper!)"
                        : "Xcode 프로젝트가 없습니다",
                    fixable: !isPackage && deeper != nil))
            }
        }
        return out
    }

    /// 최상단에 Xcode 프로젝트가 둘 이상이면 어느 쪽을 쓸지 정해지지 않는다.
    static func ambiguousProjects(_ path: String) -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
        return files.filter { $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".xcworkspace") }.sorted()
    }

    // apps.json 에 저장된 목록 — 이 **배열 순서가 곧 배포 순서**다.
    static func savedApps() -> [ManagedApp] {
        guard let data = try? Data(contentsOf: Config.appsJSON),
              let wrap = try? JSONDecoder().decode([String: [ManagedApp]].self, from: data),
              let saved = wrap["apps"] else { return [] }
        return saved
    }

    static func registry() -> [ManagedApp] {
        let discovered = discover()
        let byPath = Dictionary(discovered.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        var ordered: [ManagedApp] = []
        var seen = Set<String>()

        // 폴더 이름이 바뀐 앱을 알아보기 위한 열쇠 → 앱
        var byKey: [String: ManagedApp] = [:]
        for d in discovered { if let k = projectKey(d.path) { byKey[k] = d } }

        // 1) 저장된 순서를 먼저 그대로 따른다 — 사용자가 정한 배포 순서를 폴더 이름순이 덮어쓰지 않게.
        for a in savedApps() where !seen.contains(a.path) {
            if let d = byPath[a.path] {
                ordered.append(d); seen.insert(a.path)          // root 안: 폴더가 아직 있는 것만
            } else if let key = a.key, let d = byKey[key], !seen.contains(d.path) {
                // 폴더 이름만 바뀐 같은 앱 — 목록 맨 뒤로 밀려나지 않게 이 자리를 물려준다
                ordered.append(d); seen.insert(d.path); seen.insert(a.path)
            } else if !a.path.hasPrefix("\(root)/") {
                ordered.append(a); seen.insert(a.path)          // root 밖에 수동 등록한 앱은 유지
            }
        }
        // 2) 새로 생긴 폴더는 뒤에 붙인다 (기존 순서를 흔들지 않는다)
        for d in discovered where !seen.contains(d.path) {
            ordered.append(d); seen.insert(d.path)
        }

        // apps.json 에는 숨긴 앱까지 전부 유지 — 되돌릴 때 root 밖 수동 등록 앱도 복원되도록.
        // 단, 바뀐 게 없으면 쓰지 않는다 — registry() 는 자주 불리고, 디스크 쓰기는 눈에 띄게 느리다.
        let before = savedApps()
        if before.count != ordered.count
            || zip(before, ordered).contains(where: { $0.path != $1.path || $0.key != $1.key }) {
            save(ordered)
        }
        // 관리에서 잠시 빼둔 앱만 화면·배포 대상에서 제외
        let hidden = Set(hiddenApps().map { $0.path })
        return ordered.filter { !hidden.contains($0.path) }
    }

    /// 화면에 보이는 앱들의 새 순서를 저장한다. 숨긴 앱은 목록 끝에 그대로 남긴다.
    static func reorder(visible paths: [String]) {
        let all = savedApps()
        let byPath = Dictionary(all.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        var out = paths.compactMap { byPath[$0] }
        let placed = Set(paths)
        out.append(contentsOf: all.filter { !placed.contains($0.path) })
        save(out)
    }

    // ── 관리에서 잠시 빼두기(숨김) ──────────────────────────────
    static func hiddenApps() -> [ManagedApp] {
        guard let data = try? Data(contentsOf: Config.hiddenJSON),
              let wrap = try? JSONDecoder().decode([String: [ManagedApp]].self, from: data),
              let saved = wrap["hidden"] else { return [] }
        return saved
    }

    private static func saveHidden(_ apps: [ManagedApp]) {
        let wrap = ["hidden": apps]
        if let data = try? JSONEncoder.pretty.encode(wrap) {
            try? data.write(to: Config.hiddenJSON)
        }
    }

    // 앱을 관리 목록에서 뺀다 (폴더는 그대로 둔다)
    static func hide(_ app: ManagedApp) {
        var h = hiddenApps()
        guard !h.contains(where: { $0.path == app.path }) else { return }
        h.append(app)
        saveHidden(h)
    }

    // 다시 관리 대상으로 되돌린다
    static func unhide(_ path: String) {
        saveHidden(hiddenApps().filter { $0.path != path })
    }

    static func save(_ apps: [ManagedApp]) {
        let wrap = ["apps": apps]
        if let data = try? JSONEncoder.pretty.encode(wrap) {
            try? data.write(to: Config.appsJSON)
        }
    }

    /// platform 을 주면 도는 바퀴와 상관없이 그 플랫폼의 `키_플랫폼` 값으로 읽는다.
    static func resolve(_ app: ManagedApp, as platform: Platform? = nil) -> ResolvedApp {
        let dir = URL(fileURLWithPath: app.path)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: app.path)) ?? []
        var flag = "-project", container = "", base = app.name, exists = false
        if let ws = files.first(where: { $0.hasSuffix(".xcworkspace") }) {
            flag = "-workspace"; container = dir.appendingPathComponent(ws).path
            base = (ws as NSString).deletingPathExtension; exists = true
        } else if let pj = files.first(where: { $0.hasSuffix(".xcodeproj") }) {
            flag = "-project"; container = dir.appendingPathComponent(pj).path
            base = (pj as NSString).deletingPathExtension; exists = true
        }
        let envA = Config.loadEnv(dir.appendingPathComponent("deploy.env"))
        let envB = Config.loadEnv(dir.appendingPathComponent("fastlane/.env"))
        // 플랫폼 바퀴(PLATFORM=ios,macos) 안에서는 `키_플랫폼` 이 먼저다 — SCHEME_MACOS=WeekBlocks 처럼.
        // 한 레포에 플랫폼마다 타깃 · 스킴이 따로인 앱(아이폰 + 맥 앱)을 위한 것. 없으면 공통 키를 쓴다.
        let suffix = (platform ?? runPlatform.get(app.path)).map { "_" + $0.envName.uppercased() }
        func pick(_ k: String) -> String? {
            if let s = suffix, let v = envA[k + s] ?? envB[k + s] { return v }
            return envA[k] ?? envB[k]
        }
        // 적지 않았으면 켜짐 — 끄는 쪽이 명시적이어야 한다 (off·false·0·no)
        func isOn(_ v: String?) -> Bool {
            guard let v = v?.trimmingCharacters(in: .whitespaces).lowercased(), !v.isEmpty else { return true }
            return !["off", "false", "0", "no"].contains(v)
        }
        // LOCALES=ko,en-US,ja  (쉼표/공백 구분). 비면 .xcstrings·ASC 에서 자동 판단한다.
        let locales = (pick("LOCALES") ?? "")
            .split(whereSeparator: { $0 == "," || $0 == " " })
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return ResolvedApp(
            name: app.name,
            path: app.path,
            projFlag: flag,
            projContainer: container,
            scheme: pick("SCHEME") ?? base,
            versionXcconfig: pick("VERSION_XCCONFIG"),
            predeploy: pick("PREDEPLOY_SCRIPT"),
            exists: exists,
            locales: locales,
            localizationGate: pick("LOCALIZATION_GATE") ?? "warn",
            releaseNotesGate: pick("RELEASE_NOTES_GATE") ?? "strict",
            platformOverride: pick("PLATFORM"),
            autoSubmit: isOn(pick("AUTO_SUBMIT")),
            autoRelease: isOn(pick("AUTO_RELEASE")),
            // 앱의 deploy.env 가 먼저, 없으면 DeployBar 전체 설정(config.env)의 값.
            // "내 앱은 전부 운영체제 암호화만 쓴다" 는 사람 단위의 선언이라 한 곳에 적으면 모든 앱에 간다 —
            // 레포 39개에 같은 줄을 심으면 새 앱을 추가할 때마다 빠뜨린다.
            encryptionExempt: (pick("ENCRYPTION_EXEMPT") ?? Config.loadEnv(Config.configEnv)["ENCRYPTION_EXEMPT"]).flatMap { v in
                let v = v.trimmingCharacters(in: .whitespaces).lowercased()
                if ["yes", "true", "1", "on"].contains(v) { return true }
                if ["no", "false", "0", "off"].contains(v) { return false }
                return nil
            },
            previewPoster: pick("PREVIEW_POSTER").flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        )
    }

    // xcodebuild -showBuildSettings 로 bundleId·버전·팀 획득 (느림 → 캐시)
    static func buildSettings(_ r: ResolvedApp, fresh: Bool = false) throws -> BuildInfo {
        if !fresh, let hit = cache.get(r.path),
           runPlatform.get(r.path).map({ $0 == hit.platform }) ?? true { return hit }
        guard r.exists else { throw NSError(domain: "DeployBar", code: 1, userInfo: [NSLocalizedDescriptionKey: "Xcode 프로젝트 없음: \(r.path)"]) }
        // 시간 제한을 둔다. xcodebuild 는 패키지 해석 락 같은 데서 영영 안 돌아오는 일이 있고,
        // 그러면 이 앱 하나 때문에 새로고침 전체가 끝나지 않는다 (git 쪽은 이미 제한이 있다).
        // 90초: 패키지를 처음 받아오는 앱도 그 안에는 끝난다.
        let out = try Shell.capture("/usr/bin/xcodebuild", [
            "-showBuildSettings", "-json",
            r.projFlag, r.projContainer,
            "-scheme", r.scheme, "-configuration", "Release",
        ], cwd: URL(fileURLWithPath: r.path), timeout: 90)
        guard let arr = try JSONSerialization.jsonObject(with: Data(out.utf8)) as? [[String: Any]] else {
            throw NSError(domain: "DeployBar", code: 2, userInfo: [NSLocalizedDescriptionKey: "빌드 설정 파싱 실패: \(r.name)"])
        }
        var best: [String: Any]?
        for t in arr {
            guard let bs = t["buildSettings"] as? [String: Any],
                  let bid = bs["PRODUCT_BUNDLE_IDENTIFIER"] as? String else { continue }
            let bestBid = (best?["PRODUCT_BUNDLE_IDENTIFIER"] as? String) ?? ""
            if best == nil || bid.count < bestBid.count { best = bs }
        }
        guard let bs = best,
              let bid = bs["PRODUCT_BUNDLE_IDENTIFIER"] as? String else {
            throw NSError(domain: "DeployBar", code: 3, userInfo: [NSLocalizedDescriptionKey: "앱 타겟을 찾지 못함: \(r.name)"])
        }
        // 플랫폼 판별.
        // ⚠️ SDKROOT 만 보면 안 된다: -destination 없이 -showBuildSettings 를 부르면
        //    iOS 앱이어도 SDKROOT 가 MacOSX SDK 로 잡히는 타겟이 있다(멀티플랫폼/Catalyst).
        //    그대로 믿으면 iOS 앱을 macOS 로 archive 하고 altool -t macos 로 올려 버린다.
        //    → SUPPORTED_PLATFORMS 에 iphoneos 가 있으면 iOS 로 본다. deploy.env 의 PLATFORM 이 최우선.
        let sdkroot = (bs["SDKROOT"] as? String ?? "").lowercased()
        let supported = (bs["SUPPORTED_PLATFORMS"] as? String ?? "").lowercased()
        let isMac = supported.isEmpty
            ? sdkroot.contains("macosx")
            : (supported.contains("macosx") && !supported.contains("iphoneos"))
        let isVisionOnly = supported.contains("xros") && !supported.contains("iphoneos") && !supported.contains("macosx")
        let isTVOnly = supported.contains("appletvos") && !supported.contains("iphoneos") && !supported.contains("macosx")
        var platform: Platform = isMac ? .macOS : (isVisionOnly ? .visionOS : (isTVOnly ? .tvOS : .iOS))
        if let first = r.platforms.first { platform = first }          // deploy.env 의 PLATFORM 이 최우선
        if let running = runPlatform.get(r.path) { platform = running }  // 이 바퀴가 고른 플랫폼
        let info = BuildInfo(
            bundleId: bid,
            marketingVersion: bs["MARKETING_VERSION"] as? String ?? "?",
            buildNumber: bs["CURRENT_PROJECT_VERSION"] as? String ?? "?",
            team: bs["DEVELOPMENT_TEAM"] as? String,
            platform: platform
        )
        cache.set(r.path, info)
        return info
    }

    static func clearCache() { cache.clear() }
    /// 앱 하나만 다시 조회할 때 — 나머지 앱의 xcodebuild 결과까지 버리지 않는다
    static func clearCache(_ path: String) { cache.remove(path) }
}

extension JSONEncoder {
    static var pretty: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        return e
    }
}
