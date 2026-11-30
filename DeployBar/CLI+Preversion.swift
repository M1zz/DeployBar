import Foundation

// 배포 날이 잡힌 앱의 다음 버전을 App Store Connect 에 **미리** 만든다.
//
//   --preversion [앱] [--dry-run]     앱을 안 적으면 허브 배포 캘린더에 있는 앱 전부
//
// 배포가 '버전·빌드번호' 칸에서 하는 일(Deployer.resolveVersion)의 앞쪽 절반이다 — 번호는 같은 규칙(planVersion,
// 연도.주.회차)으로 정하고, 그 번호의 버전이 스토어에 없으면 만든다. 배포 날 밤이 오기 전에 자리가 있으면
// 스토어 글 · 릴리즈노트를 먼저 올려 둘 수 있고, 배포는 만들어 둔 그 번호를 그대로 쓴다.
//
// 조심스럽게 한다 — 만들기만 한다:
//  - 이미 준비 중인 버전이 있으면 그대로 둔다 (번호를 맞추는 일은 배포가 한다).
//  - 심사에 들어가 있는 플랫폼은 건너뛴다 (애플이 새 버전을 받지 않는다).
//  - 지난 배포 뒤 바뀐 게 없는 앱은 건너뛴다 (배포 날에도 나가지 않는다).
extension CLI {
    static let preversionFlags: Set<String> = ["--preversion"]
    static let preversionUsage = """

      --preversion [앱] [--dry-run]   배포 날이 잡힌 앱의 다음 버전을 App Store Connect 에 미리 만든다
                                 (앱을 안 적으면 허브 배포 캘린더의 앱 전부 · 이미 있거나 심사 중이면 건너뜀)
    """

    static func runPreversionIfRequested() {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--preversion") else { return }
        let name = a.count > i + 1 && !a[i + 1].hasPrefix("--") ? a[i + 1] : nil
        let dry = a.contains("--dry-run")

        // 지난 조회 결과 — 번들 ID(일정 대조)와 '바뀐 게 있나' 를 xcodebuild 없이 안다
        let cache = Config.supportDir.appendingPathComponent("status-cache.json")
        let known = ((try? Data(contentsOf: cache)).flatMap { try? JSONDecoder().decode([AppStatus].self, from: $0) }) ?? []
        let byPath = Dictionary(known.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        let schedule = DeploySchedule.load()

        var apps = AppRepo.registry()
        if let name {
            guard let app = apps.first(where: { $0.name == name }) ?? apps.first(where: { $0.name.contains(name) }) else {
                print("앱을 찾지 못했습니다: \(name)"); exit(1)
            }
            apps = [app]
        } else {
            guard !schedule.slots.isEmpty else { print("허브 배포 캘린더를 읽지 못했습니다 — 앱 이름을 적어 주세요"); exit(1) }
            // 가까운 배포 날부터
            apps = schedule.days(apps.compactMap { byPath[$0.path] }).filter { $0.day != nil }
                .flatMap { d in d.apps.compactMap { st in apps.first { $0.path == st.path } } }
        }
        print("다음 버전 미리 만들기 — \(apps.count)개 앱\(dry ? " (미리보기 — 아무것도 만들지 않습니다)" : "")")

        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            var made = 0, failed = 0
            for app in apps {
                let st = byPath[app.path]
                let day = st?.due(in: schedule).map { DeploySchedule.label($0) } ?? "일정 없음"
                print("\n\(app.name) · \(day)")
                if name == nil, st?.state == .deployed { print("   – 지난 배포 뒤 바뀐 게 없습니다"); continue }
                let r = AppRepo.resolve(app)
                guard let info = try? AppRepo.buildSettings(r) else { print("   ❌ 프로젝트 설정을 읽지 못했습니다"); failed += 1; continue }
                guard let appId = try? await ASCClient.appId(bundleId: info.bundleId) else {
                    print("   – App Store Connect 에 앱이 없습니다 (\(info.bundleId)) — 앱 레코드는 사람이 웹에서 만듭니다"); continue
                }
                // 번호는 대표 플랫폼이 정하고 나머지는 따른다 — 배포의 바퀴와 같다
                var local = info.marketingVersion
                let platforms = r.platforms.isEmpty ? [info.platform] : r.platforms
                for p in platforms {
                    guard let vers = try? await ASCClient.appStoreVersions(appId: appId, platform: p) else {
                        print("   ❌ \(p.rawValue) 버전 목록을 읽지 못했습니다"); failed += 1; continue
                    }
                    let editable = vers.first { ReleaseNotes.editableStates.contains($0.state) }
                    let closed = vers.filter { !ReleaseNotes.editableStates.contains($0.state) }
                        .map(\.versionString).max { Status.cmpVer($0, $1) < 0 }
                    let target = Deployer.planVersion(local: local, bump: nil, editable: editable?.versionString,
                                                      notes: RepoNotes.topVersion(app.path), closed: closed).version
                    local = target
                    if let e = editable {
                        print("   – \(p.rawValue) 이미 있음 v\(e.versionString) · \(ASCState.label(e.state) ?? e.state)")
                    } else if let busy = vers.first(where: { ASCState.isSubmitted($0.state) }) {
                        print("   – \(p.rawValue) v\(busy.versionString) \(ASCState.label(busy.state) ?? busy.state) — 끝난 뒤에 만들 수 있습니다")
                    } else if dry {
                        print("   📝 \(p.rawValue) v\(target) 을 만듭니다"); made += 1
                    } else {
                        do {
                            _ = try await ASCClient.createVersion(appId: appId, versionString: target, platform: p)
                            print("   🆕 \(p.rawValue) v\(target) 을 만들었습니다"); made += 1
                        } catch {
                            print("   ❌ \(p.rawValue) v\(target) 을 만들지 못했습니다 — \(error.localizedDescription)"); failed += 1
                        }
                    }
                }
            }
            print("\n\(dry ? "만들 버전" : "만든 버전") \(made)개\(failed > 0 ? " · 실패 \(failed)개" : "")")
            sem.signal()
        }
        sem.wait()
        exit(0)
    }
}
