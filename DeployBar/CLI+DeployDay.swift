import Foundation

// 배포 날 — 밤 10시에 launchd(com.leeo.deploy-day)가 이 명령을 부르고, 이 명령이 허브의 scripts/deploy-day.sh 를 돌린다.
//
//   --deploy-day [--dry]
//
// 왜 DeployBar 를 거치나: launchd 가 /bin/zsh 를 바로 부르면 macOS 가 ~/Documents 를 막는다("Operation not permitted").
// 스크립트도 레포도 허브 설정도 못 읽어, 허브와 DeployBar 가 "밤 10시에 나간다" 고 보여 줘도 아무것도 나가지 않았다.
// DeployBar 는 문서 폴더 권한을 이미 받은 앱이라, DeployBar 가 띄운 스크립트는 그 권한을 물려받는다.
extension CLI {
    static let deployDayFlags: Set<String> = ["--deploy-day", "--dry"]
    static let deployDayUsage = """

      --deploy-day [--dry]       허브 배포 캘린더의 오늘 앱을 낸다 (launchd 가 밤 10시에 부름 · --dry 는 오늘 앱만 보기)
    """

    /// 일정의 주인은 허브다 — 배포 날 스크립트도 허브 레포에 있다.
    static let deployDayScript = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Documents/workspace/개발중/FeedbackHubViewer/scripts/deploy-day.sh")

    static func runDeployDayIfRequested() {
        let a = CommandLine.arguments
        guard a.contains("--deploy-day") else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = [deployDayScript.path] + (a.contains("--dry") ? ["--dry"] : [])
        do { try p.run() } catch {
            FileHandle.standardError.write(Data("배포 날 스크립트를 열지 못했습니다: \(deployDayScript.path) — \(error.localizedDescription)\n".utf8))
            exit(1)
        }
        p.waitUntilExit()
        exit(p.terminationStatus)
    }
}
