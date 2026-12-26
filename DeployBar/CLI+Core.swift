import Foundation

// 핵심 기능 체크리스트를 읽기만 한다. 확인은 배포 전 게이트가 테스트로 한다 — 이 명령으로는 체크할 수 없다.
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
            let tested = features.filter { $0.test != nil }
            let left = tested.filter { !done.contains($0.id) }
            print("━━ \(app.name) — 핵심 기능 \(tested.count - left.count)/\(tested.count) 확인")
            for f in features {
                print("\(f.test == nil ? "➖" : done.contains(f.id) ? "✅" : "⬜") \(f.title)  [\(f.id)]")
                print("    테스트: \(f.test ?? "없음 — 확인하지 않고 나갑니다")")
                if let steps = f.steps, !steps.isEmpty { print("    확인: \(steps.joined(separator: " → "))") }
                if let e = f.expect { print("    되면: \(e)") }
            }
            if tested.isEmpty {
                print("\n➖ 테스트가 적힌 기능이 없습니다")
            } else if left.isEmpty {
                print("\n✅ 테스트가 있는 기능은 지금 코드에서 모두 확인함")
            } else {
                print("\n⬜ \(left.count)가지 남음 — 배포(또는 --deploy <앱> --check) 때 DeployBar 가 테스트로 확인합니다")
            }
            exit(left.isEmpty && !tested.isEmpty ? 0 : 2)
        }
    }
}
