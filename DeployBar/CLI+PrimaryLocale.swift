import Foundation

// 기본 언어 한꺼번에 보기 · 맞추기 — 배포 때마다 저절로 하지만, 한 번에 모든 앱을 볼 때 쓴다.
//
//   --primary-locale [앱] [--dry-run]
extension CLI {
    static let primaryLocaleFlags: Set<String> = ["--primary-locale"]
    static let primaryLocaleUsage = """

      --primary-locale [앱] [--dry-run]  App Store 기본 언어가 영어(미국)인지 보고 아니면 바꾼다 (배포 때도 저절로)
    """

    static func runPrimaryLocaleIfRequested() {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--primary-locale") else { return }
        let name = a.count > i + 1 && !a[i + 1].hasPrefix("--") ? a[i + 1] : nil
        let dry = a.contains("--dry-run")

        // 번들 ID 는 지난 조회 결과에서 — 앱마다 xcodebuild 를 돌리지 않는다
        let cache = Config.supportDir.appendingPathComponent("status-cache.json")
        let known = ((try? Data(contentsOf: cache)).flatMap { try? JSONDecoder().decode([AppStatus].self, from: $0) }) ?? []
        let apps = known.filter { $0.bundleId != nil && (name == nil || $0.name == name || $0.name.contains(name!)) }
        guard !apps.isEmpty else { print("앱을 찾지 못했습니다\(name.map { ": \($0)" } ?? "") — DeployBar 를 한 번 열어 조회해 주세요"); exit(1) }

        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            var bad = 0
            for st in apps.sorted(by: { $0.name < $1.name }) {
                guard let bundleId = st.bundleId, let id = try? await ASCClient.appId(bundleId: bundleId) else {
                    print("\(st.name) — App Store Connect 에 앱이 없습니다"); continue
                }
                let out = await PrimaryLocale.ensureEnglish(appId: id, dryRun: dry)
                if out != .alreadyEnglish { bad += 1 }
                print("\(st.name) — \(out.line)")
            }
            print("\n영어가 아니던 앱 \(bad)개\(dry ? " (미리보기 — 아무것도 바꾸지 않았습니다)" : "")")
            sem.signal()
        }
        sem.wait()
        exit(0)
    }
}
