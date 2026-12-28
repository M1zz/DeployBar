import Foundation

// 핵심 기능 체크리스트를 읽기만 한다. 확인은 배포 전 게이트가 테스트로 한다 — 이 명령으로는 체크할 수 없다.
//
//   --core <앱>
//   --selftest-core   시험을 어디서 돌릴지 · 무엇이 확인을 푸는지 규칙 검증
extension CLI {
    static let coreFlags: Set<String> = ["--core", "--selftest-core"]
    static let coreUsage = """

      --core <앱>                핵심 기능 체크리스트 — 정의(docs/core-features.json)와 지금 코드에서 확인한 것 (읽기만)
      --selftest-core            시험을 돌릴 곳과 확인이 풀리는 규칙 검증
    """

    static func runCoreIfRequested() {
        let a = CommandLine.arguments
        if a.contains("--selftest-core") { selftestCore() }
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

    private static func selftestCore() -> Never {
        var bad = 0
        func check(_ name: String, _ got: String, _ want: String) {
            if got != want { bad += 1 }
            print("\(got == want ? "✅" : "❌") \(name) → \(got) (기대 \(want))")
        }
        let phone = "iphoneos iphonesimulator", all = phone + " xros xrsimulator macosx"
        func place(_ schemes: [(platform: Platform, scheme: String, targets: [String: String])]) -> String {
            CoreFeatures.testPlace("Tests/A", schemes).map { "\($0.platform.rawValue)/\($0.scheme)" } ?? "없음"
        }
        check("아이폰 전용 시험은 Mac 배포 때 iOS 에서", place([(.macOS, "App", ["Tests": phone]), (.iOS, "App", ["Tests": phone])]), "iOS/App")
        check("시험이 없는 TV 스킴은 iOS 스킴으로", place([(.tvOS, "TV", [:]), (.iOS, "App", ["Tests": phone])]), "iOS/App")
        check("그 플랫폼을 지원하면 그대로", place([(.macOS, "App", ["Tests": all]), (.iOS, "App", ["Tests": all])]), "macOS/App")
        check("맥 전용 시험은 iOS 배포 때 맥에서", place([(.iOS, "App", [:]), (.macOS, "Mac", ["Tests": "macosx"])]), "macOS/Mac")
        check("어디에도 없으면 정하지 않는다", place([(.iOS, "App", [:])]), "없음")

        func numbers(_ diff: String) -> String { "\(GitInfo.onlyVersionNumbers(diff: diff))" }
        let head = "diff --git a/p b/p\n--- a/p\n+++ b/p\n@@ -1 +1 @@\n"
        let bump = "-\t\tCURRENT_PROJECT_VERSION = 21;\n+\t\tCURRENT_PROJECT_VERSION = 22;"
        check("번호만 바꾼 커밋", numbers(head + bump), "true")
        check("버전과 번호", numbers(head + bump + "\n+\t\tMARKETING_VERSION = 2026.52.4;"), "true")
        check("다른 설정도 바꿈", numbers(head + bump + "\n+\t\tSWIFT_VERSION = 6.0;"), "false")
        check("그림도 바꿈", numbers(head + bump + "\nBinary files a/i.png and b/i.png differ"), "false")
        check("빈 파일을 더함", numbers(head + bump + "\nnew file mode 100644"), "false")
        check("바뀐 것이 없음(병합)", numbers(""), "false")
        print(bad == 0 ? "\n전부 통과" : "\n실패 \(bad)건")
        exit(bad == 0 ? 0 : 1)
    }
}
