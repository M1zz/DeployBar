import Foundation

// 핵심 기능 체크리스트를 읽기만 한다. 테스트가 적힌 기능은 배포 전 게이트가, 나머지는 사람이 카드에서 체크한다 — 이 명령으로는 체크할 수 없다.
//
//   --core <앱>
extension CLI {
    static let coreFlags: Set<String> = ["--core"]
    static let coreUsage = """

      --core <앱>                핵심 기능 체크리스트 — 정의(docs/core-features.json)와 지금 코드에서 확인한 것 (읽기만)
    """

    static func runCoreIfRequested() {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--core") else { return }
        let name = a.count > i + 1 ? a[i + 1] : ""
        guard !name.isEmpty, let app = AppRepo.registry().first(where: { $0.name == name })
                ?? AppRepo.registry().first(where: { $0.name.contains(name) }) else {
            print("앱을 찾지 못했습니다: \(name)"); exit(1)
        }
        switch CoreFeatures.load(app.path) {
        case .none:
            print("\(app.name) — 핵심 기능 정의가 없습니다 (\(CoreFeatures.file))"); exit(1)
        case .invalid(let why):
            print("\(app.name) — \(CoreFeatures.file) 을 읽지 못했습니다: \(why)"); exit(1)
        case .ok(let features):
            let done = CoreFeatures.checked(app)
            print("━━ \(app.name) — 핵심 기능 \(features.filter { done.contains($0.id) }.count)/\(features.count) 확인")
            for f in features {
                print("\(done.contains(f.id) ? "✅" : "⬜") \(f.title)  [\(f.id)]")
                if let test = f.test { print("    테스트: \(test)") }
                if let steps = f.steps, !steps.isEmpty { print("    확인: \(steps.joined(separator: " → "))") }
                if let e = f.expect { print("    되면: \(e)") }
            }
            let left = features.filter { !done.contains($0.id) }
            let byHand = left.filter { $0.test == nil }.count
            if left.isEmpty {
                print("\n✅ 지금 코드에서 모두 확인함")
            } else if byHand == 0 {
                print("\n⬜ \(left.count)가지 남음 — 배포(또는 --deploy <앱> --check) 때 DeployBar 가 테스트로 확인합니다")
            } else {
                print("\n⬜ \(left.count)가지 남음 — 그중 \(byHand)가지는 테스트가 없어 DeployBar 카드에서 사람이 체크해야 배포가 풀립니다")
            }
            exit(left.isEmpty ? 0 : 2)
        }
    }
}
