import Foundation

// UI 없이 확인만 할 때 쓰는 명령들. 앱이 뜨기 전에 처리하고 그대로 종료한다.
//
//   --status [--pull]   앱별 배포 준비 N/M + 체크리스트 전체 (--pull 이면 원격 커밋도 받아온다)
//   --audit             무엇이 관리되고, 무엇이 왜 빠졌나
//   --builds  <앱>      올린 빌드가 App Store Connect 에 도착했나
//   --prompt  <앱>      잠김 해결 지시문 (UI 의 [해결 프롬프트] 와 같은 글)
//   --doctor  [앱]      배포 규칙 점검
//   --template <앱>     설치될 deploy.env·predeploy.sh 미리보기 (--write 로 실제 설치)
//   --notes   <앱>      언어별 릴리즈노트 초안 미리보기
//   --reponotes [앱] [버전]  레포의 RELEASE_NOTES.md 에서 무엇을 읽어 가는지
//   --check   <앱>      게이트까지만 돌려 본다 (업로드 안 함)
//   --help              사용법 (모르는 -- 명령도 창을 띄우지 않고 사용법으로 끝난다)
//   --shots   <앱>      앱스토어 스크린샷 다시 만들 때 붙여넣을 지시문 (--video 면 미리보기 영상, --creative 면 헤더·검색 결과)
//   --storemeta <앱>    APPSTORE.md 에서 무엇을 읽어 가는지 (--write 면 뼈대 생성)
//   --publish <앱>      스토어 페이지 올리기 (--dry-run 이면 무엇이 올라갈지만)
//   --a11y <앱>         APPSTORE.md `## 손쉬운 사용` → '앱의 손쉬운 사용' 게시 (--dry-run 이면 비교만)
//   --attach/--submit/--release <앱>   빌드 연결 · 심사 제출 · 출시
//   --logs [n|last]     지난 배포·점검 로그 (창을 닫아도 남는다). last 면 최근 것 전체를 출력
//   --dsym [앱] [UUID]  배포마다 보관한 dSYM — 버전·빌드 목록, UUID 를 주면 맞는 빌드 (읽기만)
//   --selftest-changes  상태 변화 알림 규칙 검증
//   --selftest-lock     '무엇이 배포를 잠그는가' 규칙 검증 (조회 실패는 잠그면 안 된다)
//   --selftest-version  배포가 마케팅 버전을 스토어에 맞춰 정하는 규칙 검증
//   --selftest-keywords 키워드를 레포 값으로 바꿀지 정하는 비교 규칙 검증
//   --selftest-a11y     `## 손쉬운 사용` 절을 읽는 규칙 검증
//
// App.init 에서 부른다 — Scene 이 만들어지기 전에 끝나야 창이 뜨지 않는다.
enum CLI {
    static let usage = """
    DeployBar — UI 없이 확인만 할 때 쓰는 명령

      --status [--pull]          앱별 배포 준비 N/M + 체크리스트 전체 (--pull 이면 원격 커밋도 받아온다)
      --audit                    무엇이 관리되고, 무엇이 왜 빠졌나
      --doctor [앱]              배포 규칙 점검
      --builds <앱>              올린 빌드가 App Store Connect 에 도착했나
      --held                     앞 버전이 심사 중이라 건너뛴 플랫폼 — 심사가 끝나면 이어서 낸다 (읽기만)
      --versions <앱>            플랫폼별 스토어 버전 상태 (한 플랫폼만 막힐 때 무엇에 걸렸는지 본다)
      --prompt <앱>              잠김 해결 지시문 (UI 의 [해결 프롬프트] 와 같은 글)
      --template <앱> [--write]  설치될 deploy.env·predeploy.sh 미리보기 (--write 로 실제 설치)
      --notes <앱>               언어별 릴리즈노트 초안 미리보기 (업로드 안 함)
      --reponotes [앱] [버전]    레포의 RELEASE_NOTES.md 에서 무엇을 읽어 가는지
      --check <앱> [--verbose]   게이트까지만 돌려 보고 단계판을 그린다 (업로드 안 함)
      --shots <앱> [--video|--creative]  스크린샷(영상·헤더) 다시 만들 때 붙여넣을 지시문
      --storemeta <앱> [--write] APPSTORE.md 를 어떻게 읽는지 (--write 면 뼈대 생성)
      --shotplan <앱>            docs/screenshots 의 그림이 어느 기기 자리에 올라갈지 (네트워크 없음)
      --todo <앱>                제출까지 남은 일 — 도구가 할 것 / 사람만 할 수 있는 것
      --publish <앱> [--dry-run] [--text-only] 스토어 페이지 올리기 (문구·스크린샷·버전·빌드 연결 · --text-only 면 문구만)
                 [--videos-only]  영상만 올린다 (미리보기 · 검색 결과 영상 · 이미 열린 버전에만, 문구와 그림은 그대로)
                     [--overwrite]  스토어에 이미 있는 글까지 레포 글로 덮어쓴다
                     [--replace-shots]  모든 언어 그림이 준비됐을 때만 기존 스크린샷을 지우고 올린다
      --a11y <앱> [--dry-run]    APPSTORE.md 의 `## 손쉬운 사용` 을 '앱의 손쉬운 사용' 에 게시
                                 (레포 · 스토어 · 바뀔 것을 보여 주고 올린다. --publish · 배포도 같이 맞춘다)
      --prepare <앱>              자동 배포 완비 기준 검사 + Claude Code 에 붙여넣을 배포 준비 지시문
      --prepare <앱> --lang <로케일>  새 언어 하나만 — 그 언어를 다른 언어 수준으로 채우는 지시문 (예: --lang fr-FR)
      --storetext <앱>            App Store Connect 에 지금 올라가 있는 문구를 언어별로 (읽기만)
      --autowrite <앱> [--dry-run] [--no-commit]
                                 빈 스토어 문구(이름·부제·키워드·프로모션·설명)와 이번 버전 릴리즈노트를
                                 모든 언어로 AI 가 써서 APPSTORE.md · RELEASE_NOTES.md 에 채우고 커밋한다
      --ready                    지금 배포할 수 있는 앱 · 심사 중 · 막힌 앱 (떠 있는 DeployBar 에 묻는다)
      --ready --pull             모든 앱의 원격을 먼저 받아 온 뒤(갈라졌으면 합침) 같은 목록
      --queue                    배포 줄 — 지금 빌드 · 뒤에서 마무리 · 줄 선 앱 · 오늘 끝난 것 (창의 '배포 줄' 과 같다)
      --deploy <앱> [--bump] [--check] [--no-wait] [--quiet] [--timeout <분>]
                                 배포 버튼과 똑같이 배포 — 떠 있는 DeployBar 가 돌리고 결과를 돌려준다
                                 (끝 코드 0 성공 · 2 미완 · 1 실패 · 3 거절). 폰의 Claude Code 에서 부르는 용도
      --platform <ios|macos|visionos|tvos>
                                 PLATFORM 에 둘 이상 적힌 앱에서 이 명령을 그 플랫폼으로 (--shotplan · --publish · --attach 등)
      --attach <앱>              올라간 빌드를 App Store 버전에 연결
      --pushnotes <앱>           레포 RELEASE_NOTES.md 의 이번 버전 글을 '이 버전의 새로운 기능' 에 올린다
                                 (배포 뒤에 새로 생긴 언어 페이지가 비어 심사 제출이 막혔을 때)
      --submit <앱>              심사 제출 (여기서부터 애플이 본다)
      --release <앱>             '출시 대기' 를 지금 출시
      --logs [n|last]            지난 배포·점검 로그
      --dsym [앱] [UUID]         배포마다 보관한 dSYM — 버전·빌드 목록, UUID 를 주면 어느 빌드인지 (읽기만)
      --selftest-changes         상태 변화 알림 규칙 검증
      --selftest-lock            '무엇이 배포를 잠그는가' 규칙 검증
      --selftest-version         배포가 버전 번호를 스토어에 맞춰 정하는 규칙 검증
      --selftest-keywords        키워드를 레포 값으로 바꿀지 정하는 비교 규칙 검증
      --selftest-platform        플랫폼 이름 · 그림과 영상 규격 · 개인정보 본문 칸을 가르는 규칙 검증
      --selftest-held            심사 중인 플랫폼을 건너뛰고 이어 내는 규칙 검증
      --selftest-locales         스토어 페이지가 레포의 어느 언어 자리를 채우는지 가르는 규칙 검증
      --selftest-a11y            `## 손쉬운 사용` 절을 읽는 규칙 검증 (모르는 기기·키는 줄 번호와 함께 오류)
      --help                     이 안내
    """

    /// 명령줄에서 부른 걸 창으로 받지 않는다. 모르는 `--` 명령이 오면 앱을 띄우지 말고
    /// 사용법을 말하고 끝낸다 — 에이전트가 `--help` 나 옛 빌드에 없는 명령으로 부를 때마다
    /// 창 달린 앱이 하나씩 더 뜨고 있었다. (Xcode 가 넘기는 `-NS…` 같은 한 줄 인자는 건드리지 않는다)
    static let known: Set<String> = Set<String>([
        "--status", "--pull", "--audit", "--doctor", "--builds", "--versions", "--held", "--selftest-held", "--prompt", "--template", "--write",
        "--notes", "--reponotes", "--check", "--verbose", "--shots", "--video", "--creative", "--logs",
        "--selftest-changes", "--selftest-lock", "--selftest-version", "--selftest-keywords", "--selftest-platform", "--selftest-locales",
        "--storemeta", "--publish", "--dry-run", "--overwrite", "--replace-shots", "--text-only", "--videos-only", "--autowrite", "--no-commit", "--attach", "--submit", "--release", "--pushnotes",
        "--shotplan", "--todo", "--prepare", "--lang", "--storetext",
        "--ready", "--queue", "--deploy", "--bump", "--no-wait", "--quiet", "--timeout",
        "--dsym", "--platform",
        "--a11y", "--selftest-a11y",
    ]).union(marketingFlags).union(preversionFlags).union(deployDayFlags).union(primaryLocaleFlags).union(coreFlags).union(searchVideoFlags)

    static func runIfRequested() {
    let args = CommandLine.arguments.dropFirst()
    if args.contains("--help") || args.contains("-h") {
        print(usage + preversionUsage + deployDayUsage + primaryLocaleUsage + coreUsage + searchVideoUsage + marketingUsage); exit(0)
    }
    if let unknown = args.first(where: { $0.hasPrefix("--") && !known.contains($0) }) {
        FileHandle.standardError.write(Data("모르는 명령입니다: \(unknown)\n\n\(usage)\n".utf8))
        exit(2)
    }
    // --platform: PLATFORM 이 둘 이상인 앱에서 이 명령 한 번을 그 플랫폼으로 돌린다
    if let i = args.firstIndex(of: "--platform") {
        guard i + 1 < args.endIndex, let p = Platform.parse(args[i + 1]) else {
            FileHandle.standardError.write(Data("--platform 은 \(Platform.envNames) 중 하나입니다\n".utf8))
            exit(2)
        }
        AppRepo.runPlatform.cli = p
    }
    // 마케팅 칸 — `--ppo <앱> --status` 처럼 다른 명령 이름(--status · --check · --submit)을 같이 쓰므로 가장 먼저
    runMarketingIfRequested()
    runPreversionIfRequested()
    runDeployDayIfRequested()
    runPrimaryLocaleIfRequested()
    runCoreIfRequested()
    runSearchVideoIfRequested()
    // 헤드리스 상태 조회 (테스트/CLI 용): DeployBar --status
    if CommandLine.arguments.contains("--status") {
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            let all = await Status.all(pull: CommandLine.arguments.contains("--pull"))
            for s in all {
                let local = "v\(s.localVersion ?? "?")/\(s.localBuild ?? "?")"
                let live = s.liveVersion.map { "v\($0)" } ?? "—"
                let mark = s.inReview ? "🟣" : (s.deployable ? "🟢" : (s.readiness.blockers.isEmpty ? "⚪️" : "🟠"))
                print("\(mark) \(s.name.padding(toLength: 20, withPad: " ", startingAt: 0)) \(s.state.rawValue.padding(toLength: 9, withPad: " ", startingAt: 0)) local:\(local)  live:\(live)")
                let head = s.inReview ? "제출함 · \(s.reviewLabel ?? "심사 중") — 결과 기다리는 중" : s.readiness.headline
                print("   배포 준비 \(s.readiness.passedCount)/\(s.readiness.total) — \(head)")
                // 통과한 항목도 전부 보여 준다: 아무것도 안 뜨면 준비된 건지 검사를 안 한 건지 알 수 없다
                for item in s.readiness.sorted {
                    let mark = item.level == .blocked ? "❌" : (item.level == .need ? "⚠️" : "✅")
                    print("     \(mark) \(item.title) — \(item.detail)\(item.fix.map { " [\($0.label)]" } ?? "")")
                    if let todo = item.todo { print("        → \(todo)") }
                }
            }
            sem.signal()
        }
        sem.wait()
        exit(0)
    }
    // 헤드리스 배포 규칙 점검: DeployBar --doctor [앱이름]
    if CommandLine.arguments.contains("--doctor") {
        let filter = CommandLine.arguments.last.flatMap { $0 == "--doctor" ? nil : $0 }
        var bad = 0
        let apps = AppRepo.registry().filter { filter == nil || $0.name.contains(filter!) }
        for app in apps {
            let checks = Scaffold.doctor(app)
            let problems = checks.filter { $0.level != .ok }
            print("\n━━━ \(app.name) \(problems.isEmpty ? "✅" : "· 손볼 곳 \(problems.count)")")
            for c in checks { print("  \(c.line)") }
            if !problems.isEmpty { bad += 1 }
        }
        print("\n규칙 충족 \(apps.count - bad)/\(apps.count)")
        exit(0)
    }
    // 변화 감지 규칙 검증: DeployBar --selftest-changes
    if CommandLine.arguments.contains("--selftest-changes") {
        func app(_ name: String, live: String?, review: String?, rv: String?,
                 state: DeployState = .ready, blockers: [ReadyItem] = []) -> AppStatus {
            var s = AppStatus(name: name, path: "/tmp/\(name)", state: state)
            s.bundleId = "com.test.\(name)"
            s.liveVersion = live; s.reviewState = review; s.reviewVersion = rv
            s.readiness = Readiness(items: blockers)
            return s
        }
        let blocker = ReadyItem(key: "git", level: .blocked, title: "커밋되지 않은 변경", detail: "")
        let cases: [(String, AppStatus, AppStatus, Bool)] = [
            ("심사 대기 → 심사 중",
             app("A", live: "1.0", review: "WAITING_FOR_REVIEW", rv: "1.1"),
             app("A", live: "1.0", review: "IN_REVIEW", rv: "1.1"), true),
            ("심사 중 → 거부됨",
             app("B", live: "1.0", review: "IN_REVIEW", rv: "1.1"),
             app("B", live: "1.0", review: "REJECTED", rv: "1.1"), true),
            ("심사 중 → 출시 대기",
             app("C", live: "1.0", review: "IN_REVIEW", rv: "1.1"),
             app("C", live: "1.0", review: "PENDING_DEVELOPER_RELEASE", rv: "1.1"), true),
            ("스토어 버전 올라감(출시)",
             app("D", live: "1.0", review: "PENDING_DEVELOPER_RELEASE", rv: "1.1"),
             app("D", live: "1.1", review: nil, rv: nil), true),
            ("막힘 → 배포 가능",
             app("E", live: "1.0", review: nil, rv: nil, blockers: [blocker]),
             app("E", live: "1.0", review: nil, rv: nil), true),
            ("아무 변화 없음",
             app("F", live: "1.0", review: "IN_REVIEW", rv: "1.1"),
             app("F", live: "1.0", review: "IN_REVIEW", rv: "1.1"), false),
            ("첫 조회(과거 없음) — 알리지 않아야",
             AppStatus(name: "G", path: "/tmp/G", state: .loading),
             app("G", live: "1.0", review: "IN_REVIEW", rv: "1.1"), false),
            ("스토어 버전이 낮아짐 — 알리지 않아야",
             app("H", live: "2.0", review: nil, rv: nil),
             app("H", live: "1.9", review: nil, rv: nil), false),
        ]
        var bad = 0
        for (name, old, new, expect) in cases {
            let e = StatusChange.event(from: old, to: new)
            let ok = (e != nil) == expect
            if !ok { bad += 1 }
            print("\(ok ? "✅" : "❌") \(name)\(e.map { "  → \($0.title): \($0.body)" } ?? "  → (알림 없음)")")
        }
        print(bad == 0 ? "\n전부 통과" : "\n실패 \(bad)건")
        exit(bad == 0 ? 0 : 1)
    }
    // 잠금 규칙 검증: DeployBar --selftest-lock
    //
    // 지키려는 것 하나: **우리가 못 물어본 것으로 사람의 배포를 막지 않는다.**
    // 애플이 429 를 주거나 와이파이가 끊겼다고 앱 전부가 '잠김' 이 되면,
    // 정작 altool 로는 올라갔을 배포를 시도조차 못 하게 된다.
    if CommandLine.arguments.contains("--selftest-lock") {
        guard let app = AppRepo.registry().first else { print("관리 중인 앱이 없습니다"); exit(1) }
        func level(_ reach: AppStatus.ASCReach?, _ msg: String) -> ReadyItem.Level? {
            var st = AppStatus(name: app.name, path: app.path, state: .ready)
            if let r = AppRepo.resolve(app) as ResolvedApp?, r.exists {
                st.bundleId = (try? AppRepo.buildSettings(r))?.bundleId
                st.localVersion = (try? AppRepo.buildSettings(r))?.marketingVersion
            }
            st.ascError = msg
            st.ascReach = reach
            return Readiness.evaluate(app, status: st).items.first { $0.key == "asc" }?.level
        }
        let cases: [(String, AppStatus.ASCReach?, ReadyItem.Level)] = [
            ("네트워크 끊김 — 잠그면 안 된다", .unreachable, .need),
            ("애플 5xx·429 — 잠그면 안 된다", .unreachable, .need),
            ("ASC 에 앱이 없음 — 잠가야 한다", .missing, .blocked),
            ("키·발급자 오류 — 잠가야 한다 (altool 도 같은 키)", .unauthorized, .blocked),
            ("옛 캐시(분류 없음) — 예전처럼 잠근다", nil, .blocked),
        ]
        var bad = 0
        for (name, reach, expect) in cases {
            let got = level(reach, "테스트")
            let ok = got == expect
            if !ok { bad += 1 }
            print("\(ok ? "✅" : "❌") \(name) — \(got.map { "\($0)" } ?? "항목 없음") (기대: \(expect))")
        }
        // 첫 출시 앱을 '이미 나간 앱' 으로 읽어 잠그지 않는다 — (스토어 버전, 상태, 올라간 빌드, 그 버전에 붙었나, 물어봤나)
        let first: [(String, String?, String?, String?, Bool?, Bool, Bool)] = [
            ("빈 1.0 · 올린 빌드 없음: 첫 출시", "1.0", "PREPARE_FOR_SUBMISSION", nil, false, true, true),
            ("빈 1.0 · 시험 빌드만 올라감: 첫 출시", "1.0", "PREPARE_FOR_SUBMISSION", "1", false, true, true),
            ("빌드가 붙은 버전: 올릴 것 없음", "1.0", "PREPARE_FOR_SUBMISSION", "1", true, true, false),
            ("첫 심사 대기 중", "1.0", "WAITING_FOR_REVIEW", "1", nil, true, false),
            ("이미 판매 중", "1.0", "READY_FOR_SALE", "1", nil, true, false),
            ("판매 중 + 빈 새 버전", "1.0", "READY_FOR_SALE", "1", false, true, false),
            ("스토어에 못 물어봄", "1.0", "PREPARE_FOR_SUBMISSION", nil, nil, false, false),
        ]
        for (name, v, state, build, attached, asked, expect) in first {
            let got = Status.neverShipped(storeVersion: v, storeState: state, uploadedBuild: build, editableHasBuild: attached, asked: asked)
            if got != expect { bad += 1 }
            print("\(got == expect ? "✅" : "❌") \(name) → \(got ? "첫 출시" : "아님") (기대: \(expect ? "첫 출시" : "아님"))")
        }
        print(bad == 0 ? "\n전부 통과 (기준 앱: \(app.name))" : "\n실패 \(bad)건")
        exit(bad == 0 ? 0 : 1)
    }
    // 버전 규칙 검증: DeployBar --selftest-version
    //
    // 지키려는 것 셋: 번호는 연도.주.회차이고, 아직 안 나간 번호(스토어 준비 · 레포 · 릴리즈노트)가 있으면
    // **그 번호로** 올라가야 하고(그래야 빌드와 글이 거기 붙는다), 이미 나간 번호로는 절대 올리지 않는다.
    if CommandLine.arguments.contains("--selftest-version") {
        // 2026-11-28 (토) = ISO 2026년 48째 주 · 2026-12-30 (수) = ISO 2026년 53째 주 · 2027-01-01 = 같은 53째 주
        func day(_ s: String) -> Date { ISO8601DateFormatter().date(from: s + "T12:00:00+09:00")! }
        let w48 = day("2026-11-28")
        let cases: [(String, String, Deployer.VersionBump?, String?, String?, String?, Date, String)] = [
            ("옛 번호에서 처음 — 이번 주 .1", "4.1.4", nil, nil, nil, "4.1.4", w48, "2026.48.1"),
            ("첫 출시 1.0 — 이번 주 .1", "1.0", nil, "1.0", nil, nil, w48, "2026.48.1"),
            ("스토어에 옛 번호 준비 — 이번 주 .1 로 바꿈", "4.1.4", nil, "4.1.5", nil, "4.1.4", w48, "2026.48.1"),
            ("이번 주에 이미 나감 — 회차 + 1", "2026.48.1", nil, nil, nil, "2026.48.1", w48, "2026.48.2"),
            ("지난주에 나감 — 이번 주 .1", "2026.47.2", nil, nil, nil, "2026.47.2", w48, "2026.48.1"),
            ("지난주에 연 번호가 아직 안 나감 — 그대로", "2026.46.1", nil, "2026.46.1", nil, "2026.45.1", w48, "2026.46.1"),
            ("릴리즈노트에 먼저 써 둔 번호 — 그 번호로", "2026.45.1", nil, nil, "2026.47.1", "2026.45.1", w48, "2026.47.1"),
            ("리젝된 번호 다시 — 그대로", "2026.48.1", nil, "2026.48.1", "2026.48.1", "2026.47.1", w48, "2026.48.1"),
            ("새 번호를 골랐음 — 열린 번호 위로", "2026.48.1", .next, "2026.48.1", nil, "2026.47.1", w48, "2026.48.2"),
            ("연말 — ISO 주의 연도", "2026.52.1", nil, nil, nil, "2026.52.1", day("2027-01-01"), "2026.53.1"),
        ]
        var bad = 0
        for (name, local, bump, editable, notes, closed, now, expect) in cases {
            let got = Deployer.planVersion(local: local, bump: bump, editable: editable, notes: notes,
                                           closed: closed, now: now).version
            if got != expect { bad += 1 }
            print("\(got == expect ? "✅" : "❌") \(name) — 로컬 \(local) · 준비 \(editable ?? "없음") · 노트 \(notes ?? "없음") · 나감 \(closed ?? "없음") → \(got) (기대 \(expect))")
        }
        print(bad == 0 ? "\n전부 통과" : "\n실패 \(bad)건")
        exit(bad == 0 ? 0 : 1)
    }
    // 플랫폼 규칙 검증: DeployBar --selftest-platform
    //
    // 지키려는 것: 한 폴더에 같이 둔 그림이 제 플랫폼 칸에만 가고(3840×2160 은 Vision Pro 와 겹쳐 TV 로 보지 않는다),
    // 개인정보처리방침의 주소 칸과 본문 칸이 섞이지 않는다.
    if CommandLine.arguments.contains("--selftest-platform") {
        var bad = 0
        func check(_ name: String, _ got: String?, _ expect: String?) {
            if got != expect { bad += 1 }
            print("\(got == expect ? "✅" : "❌") \(name) → \(got ?? "없음") (기대 \(expect ?? "없음"))")
        }
        for p in Platform.allCases { check("\(p.rawValue) 이름을 되읽음", Platform.parse(p.envName)?.rawValue, p.rawValue) }
        check("쉼표 목록", Platform.parseList("ios,tvos, macos,visionos").map(\.rawValue).joined(separator: ","), "iOS,tvOS,macOS,visionOS")
        check("tvOS 업로드 이름", Platform.tvOS.altoolType, "appletvos")
        check("tvOS 스토어 이름", Platform.tvOS.ascPlatform, "TV_OS")
        check("tvOS 키 접미사", Platform.tvOS.envName, "tvos")
        func shot(_ w: Int, _ h: Int, _ p: Platform) -> String? { StorePublish.displayType(w: w, h: h, platform: p) }
        check("TV 그림 1920×1080", shot(1920, 1080, .tvOS), "APP_APPLE_TV")
        check("세운 1080×1920 은 TV 가 아님", shot(1080, 1920, .tvOS), nil)
        check("3840×2160 은 TV 바퀴에서 안 씀", shot(3840, 2160, .tvOS), nil)
        check("3840×2160 은 Vision Pro", shot(3840, 2160, .visionOS), "APP_APPLE_VISION_PRO")
        check("TV 그림은 iOS 바퀴에서 안 씀", shot(1920, 1080, .iOS), nil)
        check("TV 그림은 Mac 바퀴에서 안 씀", shot(1920, 1080, .macOS), nil)
        check("아이폰 그림은 TV 바퀴에서 안 씀", shot(1242, 2688, .tvOS), nil)
        check("TV 그림 묶음", StorePublish.deviceFamily("APP_APPLE_TV"), StorePublish.primaryFamily(platform: .tvOS, padOnly: false))
        func video(_ w: Int, _ h: Int, _ p: Platform) -> String? {
            StorePublish.previewType(w: w, h: h, platform: p, iphoneShotType: "APP_IPHONE_65")
        }
        check("TV 영상 1920×1080", video(1920, 1080, .tvOS), "APPLE_TV")
        check("아이폰 영상은 TV 바퀴에서 안 씀", video(886, 1920, .tvOS), nil)
        check("Vision Pro 영상 3840×2160", video(3840, 2160, .visionOS), "APPLE_VISION_PRO")
        check("아이폰 영상은 Vision Pro 바퀴에서 안 씀", video(886, 1920, .visionOS), nil)
        check("아이폰 영상은 그대로", video(886, 1920, .iOS), "IPHONE_65")
        let folders = ["en": "en", "en-GB": "en-GB", "es-MX": "es-MX", "zh-Hans": "zh-Hans", "": "shared"]
        for (loc, want) in [("en-US", "en"), ("en-GB", "en-GB"), ("en-AU", "en"), ("es-ES", "es-MX"),
                            ("zh-Hans", "zh-Hans"), ("ko", nil)] as [(String, String?)] {
            check("\(loc) 페이지의 그림 폴더", Locales.pick(folders, for: loc), want)
        }
        for (title, want) in [("개인정보처리방침 URL", "privacyPolicyUrl"), ("Privacy Policy URL", "privacyPolicyUrl"),
                              ("개인정보처리방침", "privacyPolicyUrl"), ("개인정보처리방침 본문", "privacyPolicyText"),
                              ("Apple TV Privacy Policy", "privacyPolicyText")] {
            check("칸 '\(title)'", "\(StoreMeta.normalizeField(title))", want)
        }
        print(bad == 0 ? "\n전부 통과" : "\n실패 \(bad)건")
        exit(bad == 0 ? 0 : 1)
    }
    // 언어 자리 규칙 검증: DeployBar --selftest-locales
    //
    // 지키려는 것: `en` 과 `en-GB` 를 다 적은 앱은 두 페이지를 다 갖는다. `en` 만 적은 앱에 있던 페이지로 충분하면 더 만들지 않는다.
    if CommandLine.arguments.contains("--selftest-locales") {
        let cases: [(String, String, String, [String], Bool)] = [
            ("en 과 en-GB 를 다 적음: 영국 페이지는 en 이 아니다", "en-GB", "en", ["ko", "en", "en-GB"], false),
            ("en 과 en-GB 를 다 적음: 미국 페이지가 en", "en-US", "en", ["ko", "en", "en-GB"], true),
            ("en-GB 는 영국 페이지", "en-GB", "en-GB", ["en", "en-GB"], true),
            ("en-GB 는 미국 페이지로 안 된다", "en-US", "en-GB", ["en", "en-GB"], false),
            ("en 만 적음: 있던 영국 페이지로 충분", "en-GB", "en", ["ko", "en"], true),
            ("en-US 와 en-GB 를 적음", "en-GB", "en-US", ["en-US", "en-GB"], false),
            ("es 만 적음: 멕시코 페이지로 충분", "es-MX", "es", ["es"], true),
            ("es 와 es-MX 를 다 적음", "es-MX", "es", ["es", "es-MX"], false),
            ("ko 는 ko", "ko", "ko", ["ko", "en"], true),
            ("nb 는 스토어의 no", "no", "nb", ["nb"], true),
            ("다른 언어", "ja", "en", ["en"], false),
        ]
        var bad = 0
        for (name, have, want, declared, expect) in cases {
            let got = StorePublish.covers(have, want, among: declared)
            if got != expect { bad += 1 }
            print("\(got == expect ? "✅" : "❌") \(name) → \(got ? "채움" : "못 채움") (기대 \(expect ? "채움" : "못 채움"))")
        }
        print(bad == 0 ? "\n전부 통과" : "\n실패 \(bad)건")
        exit(bad == 0 ? 0 : 1)
    }

    // 심사 중인 플랫폼 건너뛰기 규칙 검증: DeployBar --selftest-held
    //
    // 지키려는 것: 애플이 받지 않을 플랫폼은 빌드하지 않고, 못 물어본 플랫폼은 건너뛰지 않으며,
    // 심사가 끝난 뒤 같은 코드일 때만 이어서 낸다.
    if CommandLine.arguments.contains("--selftest-held") {
        var bad = 0
        func check(_ name: String, _ ok: Bool) { if !ok { bad += 1 }; print("\(ok ? "✅" : "❌") \(name)") }
        func split(_ r: [Platform?], _ s: [Platform: String]) -> String {
            let x = HeldPlatform.split(r, submitted: s)
            return x.run.map { $0?.rawValue ?? "-" }.joined(separator: ",") + "|" + x.skip.map { $0.0.rawValue }.joined(separator: ",")
        }
        check("심사 중인 맥판만 뺀다", split([.iOS, .macOS, .visionOS], [.macOS: "1"]) == "iOS,visionOS|macOS")
        check("둘 다 심사 중이면 아이폰만", split([.iOS, .macOS, .visionOS], [.macOS: "1", .visionOS: "1"]) == "iOS|macOS,visionOS")
        check("대표 플랫폼은 빼지 않는다", split([.iOS, .macOS], [.iOS: "1"]) == "iOS,macOS|")
        check("못 물어봤으면 그대로 돈다", split([.iOS, .macOS], [:]) == "iOS,macOS|")
        check("플랫폼이 하나인 앱은 그대로", split([nil], [:]) == "-|")
        let now = Date()
        var h = HeldPlatform(path: "/tmp/A", platform: "macOS", blocking: "2026.53.1", since: now)
        func dropped(_ s: HeldPlatform.Step) -> Bool { if case .drop = s { return true }; return false }
        check("심사 대기 — 기다린다", h.step(live: "2026.52.1", review: "WAITING_FOR_REVIEW", changed: false) == .wait)
        check("출시 대기 — 기다린다", h.step(live: "2026.52.1", review: "PENDING_DEVELOPER_RELEASE", changed: false) == .wait)
        check("심사 중이면 코드가 바뀌어도 아직 정하지 않는다", h.step(live: nil, review: "IN_REVIEW", changed: true) == .wait)
        check("출시됨 — 이어서 낸다", h.step(live: "2026.53.1", review: nil, changed: false) == .go)
        check("첫 출시도 이어서 낸다", h.step(live: nil, review: nil, changed: false) == .go)
        check("새 버전 칸만 열려 있음 — 이어서 낸다", h.step(live: "2026.53.1", review: "PREPARE_FOR_SUBMISSION", changed: false) == .go)
        check("거부됨 — 내지 않고 알린다", dropped(h.step(live: nil, review: "REJECTED", changed: false)))
        check("더 높은 버전이 이미 나감 — 조용히 뺀다", h.step(live: "2026.53.2", review: nil, changed: false) == .drop(nil))
        check("코드가 바뀜 — 내지 않는다", dropped(h.step(live: "2026.53.1", review: nil, changed: true)))
        h.attempts = 1; h.lastAttempt = now
        check("방금 시도함 — 기다린다", h.step(live: "2026.53.1", review: nil, changed: false, now: now) == .wait)
        check("세 시간 뒤 한 번 더", h.step(live: "2026.53.1", review: nil, changed: false, now: now.addingTimeInterval(4 * 3600)) == .go)
        h.attempts = 2
        check("두 번 실패 — 그만두고 알린다", dropped(h.step(live: "2026.53.1", review: nil, changed: false, now: now.addingTimeInterval(9 * 3600))))
        print(bad == 0 ? "\n전부 통과" : "\n실패 \(bad)건")
        exit(bad == 0 ? 0 : 1)
    }
    // 키워드 비교 규칙 검증: DeployBar --selftest-keywords
    //
    // 지키려는 것 둘: 레포에 키워드가 없으면 스토어 값을 절대 건드리지 않고,
    // 쉼표 앞뒤 공백만 다른 것은 바꾸지 않는다 (배포마다 같은 칸을 다시 쓰면 안 된다).
    if CommandLine.arguments.contains("--selftest-keywords") {
        let cases: [(String, String?, String, Bool)] = [
            ("레포에 키워드 없음 — 그대로", nil, "a,b,c", false),
            ("레포가 빈칸 — 그대로", "  ", "a,b,c", false),
            ("같음 — 그대로", "a,b,c", "a,b,c", false),
            ("쉼표 뒤 공백만 다름 — 그대로", "a, b, c", "a,b,c", false),
            ("앞뒤 공백·끝 쉼표만 다름 — 그대로", " a,b ,c, ", "a,b,c", false),
            ("낱말 안의 공백은 다른 말 — 교체", "photo editor,b", "photoeditor,b", true),
            ("새 키워드 — 교체", "x,y", "a,b,c", true),
            ("순서가 다름 — 교체 (레포 순서가 원본)", "b,a", "a,b", true),
            ("스토어가 비어 있음 — 채움", "a,b", "", true),
        ]
        var bad = 0
        for (name, repo, store, expect) in cases {
            let got = StorePublish.keywordsDiffer(repo: repo, store: store)
            if got != expect { bad += 1 }
            print("\(got == expect ? "✅" : "❌") \(name) — 레포 '\(repo ?? "없음")' · 스토어 '\(store)' → \(got ? "교체" : "그대로") (기대 \(expect ? "교체" : "그대로"))")
        }
        let n = StorePublish.normalizedKeywords(" a, b ,,c ")
        if n != "a,b,c" { bad += 1 }
        print("\(n == "a,b,c" ? "✅" : "❌") 올리는 값은 쉼표만으로 — ' a, b ,,c ' → '\(n)' (기대 'a,b,c')")
        print(bad == 0 ? "\n전부 통과" : "\n실패 \(bad)건")
        exit(bad == 0 ? 0 : 1)
    }
    // 손쉬운 사용 절 읽기 규칙 검증: DeployBar --selftest-a11y
    //
    // 지키려는 것: 적은 기기만 맞추고(빈 절 = 지원 기능 없음), 모르는 기기·키는 줄 번호와 함께 오류,
    // 주석은 읽지 않되 줄 번호는 파일과 같게, 절이 없으면 nil(= 스토어를 건드리지 않음).
    if CommandLine.arguments.contains("--selftest-a11y") {
        var bad = 0
        func check(_ name: String, _ ok: Bool, _ got: String) {
            if !ok { bad += 1 }
            print("\(ok ? "✅" : "❌") \(name) → \(got)")
        }
        let good = """
        ## 한국어
        ### 이름
        앱

        ## 손쉬운 사용

        <!-- DeployBar 가 올린다.
             여러 줄 주석 -->

        ### iPhone
        voiceOver
        largerText
        - darkInterface

        ### iPad

        ### Apple Watch
        VoiceOver

        ## 연령 등급
        voiceControl
        """
        let p = A11y.parse(good)
        let decl = p?.declarations ?? []
        check("기기 세 절", decl.map(\.device) == [.iPhone, .iPad, .watch], decl.map(\.device.label).joined(separator: ","))
        check("iPhone 키 셋", decl.first?.supports == ["supportsVoiceover", "supportsLargerText", "supportsDarkInterface"],
              decl.first.map { A11y.describe($0.supports) } ?? "-")
        check("빈 iPad 절 = 지원 기능 없음", decl.count > 1 && decl[1].supports.isEmpty, decl.count > 1 ? A11y.describe(decl[1].supports) : "-")
        check("키는 대소문자 무관", decl.count > 2 && decl[2].supports == ["supportsVoiceover"], decl.count > 2 ? A11y.describe(decl[2].supports) : "-")
        check("다음 ## 절에서 끝난다", p?.errors.isEmpty == true, p?.errors.joined(separator: " / ") ?? "nil")
        check("절이 없으면 nil", A11y.parse("## 한국어\n### 이름\n앱\n") == nil, "nil")
        let wrong = A11y.parse("# 앱\n## 손쉬운 사용\n<!-- a\nb -->\n### Android\nvoiceOver\n### iPhone\nbigText\n### iPhone\n")
        let errs = wrong?.errors ?? []
        check("모르는 기기 — 줄 번호 (5행)", errs.contains { $0.contains("5행") && $0.contains("Android") }, errs.first ?? "-")
        check("기기 없이 온 키는 오류 (6행)", errs.contains { $0.contains("6행") }, errs.count > 1 ? errs[1] : "-")
        check("모르는 키 — 줄 번호 (8행)", errs.contains { $0.contains("8행") && $0.contains("bigText") }, errs.count > 2 ? errs[2] : "-")
        check("같은 기기 두 번 (9행)", errs.contains { $0.contains("9행") }, errs.last ?? "-")
        // 비교: 같으면 그대로, 다르면 남은 초안을 고치거나 새로 만든다. 레포에 없는 기기는 계획에 없다
        let live = [
            ASCClient.AccessibilityDeclaration(id: "1", deviceFamily: "IPHONE", state: "PUBLISHED", supports: ["supportsVoiceover"]),
            ASCClient.AccessibilityDeclaration(id: "2", deviceFamily: "IPAD", state: "PUBLISHED", supports: ["supportsVoiceover"]),
            ASCClient.AccessibilityDeclaration(id: "3", deviceFamily: "IPAD", state: "DRAFT", supports: []),
            ASCClient.AccessibilityDeclaration(id: "4", deviceFamily: "MAC", state: "PUBLISHED", supports: []),
            ASCClient.AccessibilityDeclaration(id: "5", deviceFamily: "IPHONE", state: "REPLACED", supports: []),
        ]
        let plan = A11y.plan([A11y.Declaration(device: .iPhone, supports: ["supportsVoiceover"]),
                              A11y.Declaration(device: .iPad, supports: []),
                              A11y.Declaration(device: .watch, supports: [])], live: live)
        check("게시본과 같음 → 그대로", plan[0].action == .same, "\(plan[0].action)")
        check("초안 있음 → 초안을 고쳐 게시", plan[1].action == .updateDraft("3"), "\(plan[1].action)")
        check("스토어에 없음 → 새로 만들어 게시", plan[2].action == .create, "\(plan[2].action)")
        check("레포에 없는 기기(Mac)는 손대지 않음", !plan.contains { $0.want.device == .mac }, "\(plan.count)개 기기")
        print(bad == 0 ? "\n전부 통과" : "\n실패 \(bad)건")
        exit(bad == 0 ? 0 : 1)
    }
    // 관리 대상 점검: DeployBar --audit  (뭐가 관리되고, 뭐가 왜 빠졌나)
    if CommandLine.arguments.contains("--audit") {
        let apps = AppRepo.registry()
        print("루트: \(AppRepo.root)")
        print("\n관리 중 \(apps.count)개")
        for a in apps {
            let dup = AppRepo.ambiguousProjects(a.path)
            print("  ✅ \(a.name)\(dup.count > 1 ? "  ⚠️ 프로젝트 \(dup.count)개: \(dup.joined(separator: ", "))" : "")")
        }
        let hidden = AppRepo.hiddenApps()
        if !hidden.isEmpty {
            print("\n관리에서 뺌 \(hidden.count)개")
            for h in hidden { print("  🚫 \(h.name)") }
        }
        let skipped = AppRepo.skipped()
        if !skipped.isEmpty {
            print("\n자동 발견에서 빠짐 \(skipped.count)개")
            for k in skipped { print("  \(k.fixable ? "⚠️" : "·") \(k.name) — \(k.reason)") }
        }
        print("\n루트 밖의 앱은 자동 발견되지 않습니다. apps.json 에 경로를 직접 넣으면 관리됩니다.")
        exit(0)
    }
    // 업로드한 빌드가 App Store Connect 에 도착했나: DeployBar --builds 앱이름
    // 심사 중이라 건너뛴 플랫폼: DeployBar --held
    if CommandLine.arguments.contains("--held") {
        let all = HeldPlatform.load()
        if all.isEmpty { print("건너뛴 플랫폼이 없습니다") }
        for h in all {
            let name = URL(fileURLWithPath: h.path).lastPathComponent
            print("⏭  \(name) · \(h.platform) — 앞 버전 v\(h.blocking) 심사를 기다립니다" + (h.attempts > 0 ? " (이어 내기 \(h.attempts)번 시도)" : ""))
        }
        exit(0)
    }
    // 플랫폼별 스토어 버전 상태: DeployBar --versions 앱이름
    // "새 버전을 만들 수 없음(409)" 처럼 한 플랫폼만 막힐 때, 그 플랫폼의 버전이 지금 어떤 상태인지 본다.
    if let i = CommandLine.arguments.firstIndex(of: "--versions") {
        let name = CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : ""
        guard let app = AppRepo.registry().first(where: { $0.name.contains(name) }), !name.isEmpty else {
            print("앱을 찾지 못했습니다: \(name)"); exit(1)
        }
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                let r = AppRepo.resolve(app)
                let info = try AppRepo.buildSettings(r)
                guard let id = try await ASCClient.appId(bundleId: info.bundleId) else {
                    print("ASC 에서 앱을 찾지 못했습니다: \(info.bundleId)"); sem.signal(); return
                }
                print("\(app.name) · \(info.bundleId) · 로컬 v\(info.marketingVersion)")
                for p in r.platforms.isEmpty ? [info.platform] : r.platforms {
                    let vers = try await ASCClient.appStoreVersions(appId: id, platform: p)
                    print("  \(p.rawValue)" + (vers.isEmpty ? " — 버전 없음" : ""))
                    for v in vers {
                        let editable = ReleaseNotes.editableStates.contains(v.state) ? " · 편집 가능" : ""
                        print("    v\(v.versionString)  \(v.state)\(v.hasBuild ? " · 빌드 붙음" : " · 빌드 없음")\(editable)")
                    }
                }
            } catch { print("조회 실패: \(error.localizedDescription)") }
            sem.signal()
        }
        sem.wait()
        exit(0)
    }
    if let i = CommandLine.arguments.firstIndex(of: "--builds") {
        let name = CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : ""
        guard let app = AppRepo.registry().first(where: { $0.name.contains(name) }), !name.isEmpty else {
            print("앱을 찾지 못했습니다: \(name)"); exit(1)
        }
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                let r = AppRepo.resolve(app)
                let info = try AppRepo.buildSettings(r)
                guard let id = try await ASCClient.appId(bundleId: info.bundleId) else {
                    print("ASC 에서 앱을 찾지 못했습니다: \(info.bundleId)"); sem.signal(); return
                }
                print("\(app.name) · \(info.bundleId) · 로컬 v\(info.marketingVersion)(\(info.buildNumber))")
                let builds = try await ASCClient.recentBuilds(appId: id, platform: info.platform)
                for b in builds {
                    print("  v\(b.version) build \(b.build)  \(b.state)  \(b.uploaded)")
                }
                // 배포의 '빌드 연결' 칸이 기다릴 때 쓰는 조회 — 번호 하나를 콕 집어 묻는다
                if let top = builds.first, let n = Int(top.build) {
                    let hit = try await ASCClient.build(appId: id, platform: info.platform, marketingVersion: top.version, number: n)
                    print("  ↳ 빌드 연결 칸이 보는 값: v\(top.version) build \(n) → \(hit?.state ?? "못 찾음")")
                }
            } catch { print("조회 실패: \(error.localizedDescription)") }
            sem.signal()
        }
        sem.wait()
        exit(0)
    }
    // 잠김 해결 프롬프트: DeployBar --prompt 앱이름  (UI 의 [해결 프롬프트] 와 같은 글)
    if let i = CommandLine.arguments.firstIndex(of: "--prompt") {
        let name = CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : ""
        guard let app = AppRepo.registry().first(where: { $0.name.contains(name) }), !name.isEmpty else {
            print("앱을 찾지 못했습니다: \(name)"); exit(1)
        }
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            let st = await Status.of(app)
            if st.readiness.passedCount == st.readiness.total {
                print("\(app.name): 배포에 필요한 \(st.readiness.total)가지가 모두 준비됐습니다 — 고칠 게 없습니다.")
            } else {
                print(st.readiness.promptText(for: st))
            }
            sem.signal()
        }
        sem.wait()
        exit(0)
    }
    // 보관한 dSYM: DeployBar --dsym [앱] [UUID]
    //
    // 크래시 보고(MetricKit 등)는 빌드 UUID 와 주소만 준다. 그 빌드의 dSYM 이 있어야 함수 이름이 나오는데,
    // archive 는 배포마다 덮어써지므로 배포가 올린 빌드마다 따로 남겨 둔 것(DSymArchive)을 여기서 찾는다.
    // 앱 없이 UUID 만 줘도 전체 보관소에서 찾는다. 파일은 읽기만 한다.
    if let i = CommandLine.arguments.firstIndex(of: "--dsym") {
        let rest = CommandLine.arguments.dropFirst(i + 1).filter { !$0.hasPrefix("--") }
        let uuid = rest.first(where: { DSymArchive.looksLikeUUID($0) })
        let name = rest.first(where: { !DSymArchive.looksLikeUUID($0) }) ?? ""
        let all = DSymArchive.bundleIds()
        print("보관소: \(DSymArchive.root.path)")
        guard !all.isEmpty else {
            print("보관된 dSYM 이 없습니다 — 배포가 업로드를 마칠 때마다 여기에 쌓입니다"); exit(0)
        }
        // 앱 이름 → 번들 ID. 등록된 앱이 아니면 보관소 폴더 이름(번들 ID)으로도 찾는다.
        var ids = all
        if !name.isEmpty {
            if let app = AppRepo.registry().first(where: { $0.name.contains(name) }),
               let bid = try? AppRepo.buildSettings(AppRepo.resolve(app)).bundleId {
                ids = all.filter { $0 == bid || $0.hasPrefix(bid + ".") }
                if ids.isEmpty { print("\(app.name) (\(bid)) 로 보관된 dSYM 이 없습니다"); exit(1) }
            } else {
                ids = all.filter { $0.localizedCaseInsensitiveContains(name) }
                if ids.isEmpty { print("앱을 찾지 못했습니다: \(name)"); exit(1) }
            }
        }
        let builds = ids.flatMap { DSymArchive.list(bundleId: $0) }
        if let uuid {
            let hits = DSymArchive.match(uuid, in: builds)
            guard !hits.isEmpty else {
                print("UUID \(uuid) 와 맞는 빌드가 없습니다 — 보관을 시작하기 전 빌드이거나 다른 앱입니다"); exit(1)
            }
            for (b, line) in hits {
                print("✅ \(b.bundleId) · \(b.label)")
                print("   \(line)")
            }
            exit(0)
        }
        for id in ids {
            print("\n━━━ \(id)")
            for b in DSymArchive.list(bundleId: id) {
                print("  \(b.label)  UUID \(b.uuids.count)개  \(b.dir.path)")
            }
        }
        print("\nUUID 로 찾기: DeployBar --dsym [앱] <UUID>  ·  직접: grep -ri <UUID> '\(DSymArchive.root.path)'")
        exit(0)
    }
    // 지난 실행 로그: DeployBar --logs [개수|last]
    //
    // 로그 창은 닫으면 사라지지만 파일은 남는다. "어젯밤 업로드가 왜 거부됐더라" 는
    // 앱을 다시 돌려서는 알 수 없으므로, 여기서 지난 실행을 그대로 다시 읽는다.
    if let i = CommandLine.arguments.firstIndex(of: "--logs") {
        let arg = CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : ""
        let files = RunLog.recent(Int(arg) ?? 20)
        guard !files.isEmpty else {
            print("남은 로그가 없습니다 — \(RunLog.dir.path)"); exit(0)
        }
        if arg == "last" {
            let u = files[0]
            print("━━ \(u.path)\n")
            print((try? String(contentsOf: u, encoding: .utf8)) ?? "읽지 못했습니다")
            exit(0)
        }
        print("로그 폴더: \(RunLog.dir.path)\n")
        for u in files {
            // 실패한 실행부터 눈에 띄어야 한다 — 로그를 뒤지는 이유는 거의 항상 실패다
            let body = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
            let bad = body.contains("❌") || body.contains("끝 실패")
            let head = body.split(separator: "\n").first(where: { $0.contains("━━ ") }).map(String.init) ?? ""
            print("\(bad ? "❌" : "✅") \(u.lastPathComponent)")
            if !head.isEmpty { print("   \(head)") }
            if bad, let line = body.split(separator: "\n").first(where: { $0.contains("❌") }) {
                print("   \(line)")
            }
        }
        print("\n전체 보기: DeployBar --logs last  ·  파일 하나: cat '<위 경로>'")
        exit(0)
    }
    // 스크린샷·미리보기 영상 지시문: DeployBar --shots 앱이름 [--video|--creative]
    //
    // 스크린샷은 DeployBar 가 찍지 않는다 (올리는 건 배포·`--publish` 가 docs/screenshots 에서 한다).
    // 대신 **무엇을 다시 찍어야 하는지**를 아는 것은 이쪽이므로, 그 사실을 지시문으로 만들어 준다. `| pbcopy` 로 바로 붙여넣기.
    if let i = CommandLine.arguments.firstIndex(of: "--shots") {
        let name = CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : ""
        guard let app = AppRepo.registry().first(where: { $0.name.contains(name) }),
              !name.isEmpty, !name.hasPrefix("--") else {
            print("앱을 찾지 못했습니다: \(name)"); exit(1)
        }
        let kind: ShotPrompt.Kind = CommandLine.arguments.contains("--video") ? .video
            : CommandLine.arguments.contains("--creative") ? .creative : .shots
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            // 스토어 버전을 같이 적어 주려고 조회한다. 안 되면 프로젝트 값만으로도 글은 나온다.
            let st = await Status.of(app)
            print(ShotPrompt.text(for: app, status: st, kind: kind))
            sem.signal()
        }
        sem.wait()
        exit(0)
    }
    // 템플릿 미리보기(파일을 쓰지 않음): DeployBar --template 앱이름
    if let i = CommandLine.arguments.firstIndex(of: "--template") {
        let name = CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : ""
        guard let app = AppRepo.registry().first(where: { $0.name.contains(name) }), !name.isEmpty else {
            print("앱을 찾지 못했습니다: \(name)"); exit(1)
        }
        // --write 를 주면 UI 의 [배포 템플릿 설치] 와 똑같이 파일을 만든다 (있는 파일은 안 건드림)
        if CommandLine.arguments.contains("--write") {
            for line in Scaffold.autoConfigure(app).lines { print(line) }
            exit(0)
        }
        let r = AppRepo.resolve(app)
        let report = Localization.scan(app.path)
        let locales = r.locales.isEmpty ? report.locales : r.locales
        let platform = (try? AppRepo.buildSettings(r))?.platform ?? .iOS
        // 실제 [자동 설정] 과 같은 기준으로 게이트를 정해 보여 준다 (번역 구멍이 있으면 warn)
        let gate = locales.count > 1 ? (report.ok ? "strict" : "warn") : "off"
        print("───── \(app.name)/deploy.env ─────")
        print(Scaffold.deployEnvTemplate(scheme: r.scheme, locales: locales,
                                         versionXcconfig: Scaffold.findVersionXcconfig(app.path),
                                         platform: platform, gate: gate))
        print("\n───── \(app.name)/scripts/predeploy.sh ─────")
        print(Scaffold.predeployTemplate(scheme: r.scheme, projectFlag: r.projFlag,
                                         container: (r.projContainer as NSString).lastPathComponent,
                                         isMac: platform == .macOS))
        exit(0)
    }
    // 레포에 써 둔 릴리즈노트를 제대로 읽는지: DeployBar --reponotes [앱] [버전]
    // 인자를 안 주면 관리 중인 앱 전부를 훑어 "어느 앱이 원고를 갖고 있나" 를 보여 준다.
    if let i = CommandLine.arguments.firstIndex(of: "--reponotes") {
        let rest = Array(CommandLine.arguments.dropFirst(i + 1))
        let apps = rest.isEmpty ? AppRepo.registry()
                                : AppRepo.registry().filter { $0.name.contains(rest[0]) }
        for app in apps {
            // 버전을 안 주면 그 앱의 로컬 마케팅 버전을 쓴다
            let v = rest.count > 1 ? rest[1]
                : ((try? AppRepo.buildSettings(AppRepo.resolve(app)))?.marketingVersion ?? "")
            guard !v.isEmpty else { print("· \(app.name) — 버전을 읽지 못했습니다"); continue }
            if let found = RepoNotes.read(app.path, version: v,
                                          locales: AppRepo.resolve(app).locales) {
                print("\n✅ \(app.name) v\(v) — \(found.source)")
                for (lang, text) in found.texts.sorted(by: { $0.key < $1.key }) {
                    print("   ── \(lang)")
                    for line in text.split(separator: "\n") { print("      \(line)") }
                }
            } else if rest.count > 0 {
                print("\n· \(app.name) v\(v) — 스토어용 절을 찾지 못했습니다")
            }
        }
        exit(0)
    }
    // 게이트까지만 돌려 보고 단계판을 그린다(업로드하지 않음): DeployBar --check 앱이름
    //
    // check 레인은 원격 받기·다국어·릴리즈노트·predeploy 까지만 하고 멈춘다.
    // UI 의 진행 패널과 **같은 보고 채널**을 쓰므로, 여기서 칸이 제대로 켜지면
    // 창에서도 제대로 켜진다. 배포를 실제로 돌리지 않고 배선을 확인할 수 있는 유일한 길이다.
    // 명령줄 배포·배포 가능 목록 — 떠 있는 창 앱에 넘긴다 (CLI+Remote)
    if args.contains("--deploy") || args.contains("--ready") || args.contains("--queue") { RemoteCLI.run() }
    if let i = CommandLine.arguments.firstIndex(of: "--check") {
        let name = CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : ""
        guard let app = AppRepo.registry().first(where: { $0.name.contains(name) }), !name.isEmpty else {
            print("앱을 찾지 못했습니다: \(name)"); exit(1)
        }
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            let box = ProgressBox()
            let verbose = CommandLine.arguments.contains("--verbose")
            // 릴리즈노트 미리 채우기는 Store(UI)가 Deployer 앞에서 도는 칸이라
            // CLI 의 check 경로에는 없다. 대기로 남겨 두면 "안 한 건가" 로 읽히므로 밝혀 둔다.
            box.report(.notesPrefill, .skipped, "check 모드 — 스토어에 쓰지 않습니다")
            do {
                _ = try await Deployer.deploy(app, lane: .check,
                                              onLog: { if verbose { print("   \($0)") } },
                                              onStage: { box.report($0, $1, $2) })
            } catch let e as DeployError {
                box.fail(e.title)
                print("\n❌ \(e.stage) — \(e.title)")
                for t in e.todo { print("   → \(t)") }
            } catch {
                box.fail(error.localizedDescription)
                print("\n❌ \(error.localizedDescription)")
            }
            print(box.board(app.name))
            sem.signal()
        }
        sem.wait()
        exit(0)
    }
    // 릴리즈노트 미리보기(업로드하지 않음): DeployBar --notes 앱이름
    if let i = CommandLine.arguments.firstIndex(of: "--notes") {
        let name = CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : ""
        guard let app = AppRepo.registry().first(where: { $0.name.contains(name) }), !name.isEmpty else {
            print("앱을 찾지 못했습니다: \(name)"); exit(1)
        }
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            var codes: [String] = []
            do {
                if let t = try await ReleaseNotes.editableVersionAndLocales(app) {
                    codes = t.localeCodes
                    print("App Store v\(t.versionString) · 편집 가능 · 언어 \(codes.count)개")
                } else {
                    print("편집 가능한 App Store 버전 없음 — 프로젝트 설정 기준으로 표시")
                }
            } catch { print("ASC 조회 실패: \(error.localizedDescription)") }
            if codes.isEmpty {
                let r = AppRepo.resolve(app)
                codes = r.locales.isEmpty ? Localization.scan(app.path).locales : r.locales
            }
            // 실제 배포 경로와 같은 기준(직전 릴리즈 = App Store 라이브 버전)으로 뽑는다
            let st = await Status.of(app)
            let d = await ReleaseNotes.draft(app, liveVersion: st.liveVersion,
                                             localVersion: st.localVersion, locales: codes)
            print("기준: \(d.note ?? "-")")
            print("커밋 \(d.commits.count)개 · 대상 언어: \(Locales.sorted(codes).joined(separator: ", "))")
            for loc in Locales.sorted(codes) {
                let text = d.texts[loc] ?? ""
                let onDevice = Locales.supportsOnDeviceTranslation(loc) ? "온디바이스 번역 가능" : "온디바이스 번역 불가 — 직접 입력 필요"
                print("\n── \(loc) (\(Locales.displayName(loc))) \(text.isEmpty ? "· 비어 있음 · \(onDevice)" : "")")
                if !text.isEmpty { print(text) }
            }
            sem.signal()
        }
        sem.wait()
        exit(0)
    }
    // 스토어 문구 원본(APPSTORE.md)을 어떻게 읽는지: DeployBar --storemeta 앱이름 [--write]
    //
    // --reponotes 와 같은 자리의 명령이다. 올리기 전에 "무엇이 어느 칸에 들어가는지" 를
    // 눈으로 확인할 수 있어야, 스토어에 올라간 뒤에 처음 알게 되는 일이 없다.
    if let i = CommandLine.arguments.firstIndex(of: "--storemeta") {
        let name = CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : ""
        guard let app = AppRepo.registry().first(where: { $0.name.contains(name) }), !name.isEmpty else {
            print("앱을 찾지 못했습니다: \(name)"); exit(1)
        }
        let r = AppRepo.resolve(app)
        if let found = StoreMeta.read(app.path, locales: r.locales) {
            print("\(found.source) · \(found.entries.count)개 언어")
            if found.ageRatingNone { print("연령 등급: '해당 없음' 으로 신고하라고 적혀 있습니다") }
            for loc in found.locales {
                guard let e = found.entries[loc] else { continue }
                print("\n── \(loc) (\(Locales.displayName(loc)))")
                func row(_ label: String, _ v: String?, _ limit: Int) {
                    guard let v else { return }
                    let one = v.replacingOccurrences(of: "\n", with: " ⏎ ")
                    let head = one.count > 60 ? String(one.prefix(60)) + "…" : one
                    print("   \(label.padding(toLength: 18, withPad: " ", startingAt: 0))\(head)  (\(v.count)/\(limit))")
                }
                row("이름", e.name, 30)
                row("부제", e.subtitle, 30)
                row("설명", e.description, 4000)
                row("키워드", e.keywords, 100)
                row("프로모션 텍스트", e.promotionalText, 170)
                row("지원 URL", e.supportUrl, 255)
                row("마케팅 URL", e.marketingUrl, 255)
                row("개인정보 URL", e.privacyPolicyUrl, 255)
                if let t = e.privacyPolicyText { print("   개인정보 본문(Apple TV) \(t.count)자") }
                for p in StoreMeta.problems(loc, e) { print("   ⚠️  \(p)") }
            }
            if let dir = StorePublish.shotDir(app.path) {
                print("\n── 그림: \(dir.path)")
            } else {
                print("\n── 그림: 없음 (docs/screenshots/ 에 두면 같이 올라갑니다)")
            }
        } else if CommandLine.arguments.contains("--write") {
            let path = (app.path as NSString).appendingPathComponent("APPSTORE.md")
            let locales = r.locales.isEmpty ? Localization.scan(app.path).locales : r.locales
            try? StoreMeta.template(appName: app.name, locales: locales)
                .write(toFile: path, atomically: true, encoding: .utf8)
            print("만들었습니다: \(path)")
            print("문구를 채운 뒤 `--publish \(app.name)` 으로 올리세요.")
        } else {
            print("\(app.name): APPSTORE.md 가 없습니다. --write 를 붙이면 뼈대를 만듭니다.")
        }
        exit(0)
    }
    // 제출까지 남은 일을 둘로 갈라 본다: DeployBar --todo 앱이름
    //
    // 대부분을 도구가 하게 된 뒤로, 남은 몇 가지가 **정말 사람 몫인지 버튼을 안 누른 것인지**가
    // 헷갈리기 시작했다. 헷갈리면 사람은 둘 다 안 한다. 그래서 갈라서 보여 준다.
    if let i = CommandLine.arguments.firstIndex(of: "--todo") {
        let name = CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : ""
        guard let app = AppRepo.registry().first(where: { $0.name.contains(name) }), !name.isEmpty else {
            print("앱을 찾지 못했습니다: \(name)"); exit(1)
        }
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            let t = await StorePublish.inspect(app)
            print("\n━━ \(app.name) — 제출까지 남은 일\(t.isFirstRelease ? " (첫 출시)" : "")")
            // 다음 배포가 어떤 번호로 올라가는지 — 배포 앞 '버전·빌드번호' 칸과 같은 규칙 (읽기만)
            if let info = try? AppRepo.buildSettings(AppRepo.resolve(app)),
               let id = try? await ASCClient.appId(bundleId: info.bundleId),
               let vers = try? await ASCClient.appStoreVersions(appId: id, platform: info.platform) {
                let editable = vers.first { ReleaseNotes.editableStates.contains($0.state) }?.versionString
                let closed = vers.filter { !ReleaseNotes.editableStates.contains($0.state) }
                    .map(\.versionString).max { Status.cmpVer($0, $1) < 0 }
                let plan = Deployer.planVersion(local: info.marketingVersion, bump: nil, editable: editable,
                                                notes: RepoNotes.topVersion(app.path), closed: closed)
                print("\n📦 다음 배포: v\(plan.version)\(plan.reason.map { " — \($0)" } ?? " (로컬 그대로)")")
            }
            if t.mine.isEmpty && t.human.isEmpty { print("\n남은 게 없습니다.") }
            if !t.mine.isEmpty {
                print("\n🤖 DeployBar 가 합니다 (\(t.mine.count))")
                for x in t.mine { print("   · \(x)") }
            }
            if !t.human.isEmpty {
                print("\n🙋 사람만 할 수 있습니다 (\(t.human.count))  — appstoreconnect.apple.com")
                for x in t.human { print("   · \(x)") }
            }
            print("")
            sem.signal()
        }
        sem.wait()
        exit(0)
    }
    // 그림이 어디로 갈지만 본다(네트워크 없음): DeployBar --shotplan 앱이름
    //
    // 업로드와 **같은 함수**로 묶으므로, 여기서 제대로 나뉘면 올릴 때도 제대로 나뉜다.
    // 규격이 아닌 그림은 올릴 때 조용히 빠지는 게 아니라 여기서 미리 이름을 말해 준다.
    if let i = CommandLine.arguments.firstIndex(of: "--shotplan") {
        let name = CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : ""
        guard let app = AppRepo.registry().first(where: { $0.name.contains(name) }), !name.isEmpty else {
            print("앱을 찾지 못했습니다: \(name)"); exit(1)
        }
        let r = AppRepo.resolve(app)
        let info = try? AppRepo.buildSettings(r)
        let platform = info?.platform ?? .iOS
        let plan = StorePublish.shotPlan(app.path, platform: platform, locales: r.locales)
        guard let dir = plan.dir else {
            print("\(app.name): 그림 폴더가 없습니다 — \(StorePublish.canonicalShotDir)/ 에 두면 배포가 올립니다")
            exit(0)
        }
        print("\(dir.path)")
        if plan.rows.isEmpty { print("  올릴 그림이 없습니다") }
        for row in plan.rows {
            print("\n── \(row.locale) · \(StorePublish.typeLabel(row.type)) (\(row.type)) · \(row.files.count)장")
            for (n, f) in row.files.enumerated() {
                print("   \(n + 1). \(f.lastPathComponent)")
            }
        }
        if !plan.skipped.isEmpty {
            print("\n⚠️  올라가지 않는 파일 \(plan.skipped.count)개")
            for x in plan.skipped { print("   · \(x)") }
        }
        // 카드 뱃지와 같은 판단 — 뱃지가 주황인데 왜인지 모를 때 여기서 본다
        if let rep = StorePublish.shotReport(app.path, platform: platform, locales: r.locales,
                                             padOnly: DeployPrep.padOnly(r, info: info)) {
            let devices = ShotReport.families.compactMap { f in rep.devices[f].map { "\(f) \($0)장" } }
            print("\n뱃지: \(rep.ready ? "✅ 준비됨" : "⚠️ 확인 필요") · \(devices.joined(separator: " · "))")
            if !rep.hasPrimary { print("   · \(rep.primaryLabel) 그림이 없어 심사 제출이 막힙니다") }
            if !rep.missingLocales.isEmpty {
                print("   · 그림 없는 언어: \(rep.missingLocales.map { Locales.displayName($0) }.joined(separator: ", "))")
            }
        }
        // 미리보기 영상, 업로드와 같은 함수로 판단한다
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            let rows = await StorePublish.previewPlan(app.path, platform: platform, locales: r.locales)
            if rows.isEmpty {
                print("\n미리보기 영상: 없음 (\(StorePublish.canonicalPreviewDir)/<로케일>/app-preview.mp4 에 두면 배포가 올립니다)")
            } else {
                print("\n미리보기 영상 \(rows.count)개 · 대표 프레임 \(r.previewPoster.map { StorePublish.timeCode($0) } ?? "애플 기본값 5초 (deploy.env 의 PREVIEW_POSTER)")")
                for row in rows {
                    let slot = row.type.map { StorePublish.previewTypeLabel($0) } ?? "규격 아님"
                    let mark = (row.problem == nil && row.type != nil) ? "✅" : "⚠️"
                    print("   \(mark) \(row.locale.isEmpty ? "모든 언어" : row.locale) · \(slot) · \(row.file.lastPathComponent)\(row.problem.map { ", \($0)" } ?? "")")
                }
                let covered = Set(rows.filter { $0.problem == nil && $0.type != nil }.map(\.locale))
                if !covered.contains("") {
                    let missing = r.locales.filter { want in !covered.contains { Locales.sameLanguage($0, want) } }
                    if !missing.isEmpty {
                        print("   · 영상 없는 언어: \(missing.map { Locales.displayName($0) }.joined(separator: ", "))")
                    }
                }
            }
            // 헤더·검색 결과, 업로드와 같은 함수로 판단한다
            let creative = await StorePublish.creativePlan(app.path, locales: r.locales)
            if creative.isEmpty {
                print("\n헤더·검색 결과: 없음 (\(StorePublish.canonicalCreativeDir)/<로케일>/header.png · search.png 에 두면 배포가 올립니다. 비우면 검색 결과는 스크린샷이 대신)")
            } else {
                print("\n헤더·검색 결과 \(creative.count)개")
                for row in creative {
                    let c = row.file
                    let slot = c.types.isEmpty ? "규격 아님" : c.types.map { StorePublish.creativeLabel($0) }.joined(separator: "·")
                    print("   \(c.problem == nil ? "✅" : "⚠️") \(row.locale.isEmpty ? "모든 언어" : row.locale) · \(slot) · \(c.file.lastPathComponent)\(c.problem.map { ", \($0)" } ?? "")")
                }
                var byLocale: [String: [StorePublish.CreativeFile]] = [:]
                for row in creative { byLocale[row.locale, default: []].append(row.file) }
                for type in ASCClient.creativeTypes {
                    let missing = r.locales.filter { StorePublish.creativesFor($0, resolved: byLocale).byType[type] == nil }
                    if !missing.isEmpty && missing.count < r.locales.count {
                        print("   · \(StorePublish.creativeLabel(type)) 없는 언어: \(missing.map { Locales.displayName($0) }.joined(separator: ", "))")
                    }
                }
            }
            sem.signal()
        }
        sem.wait()
        print("\n보이는 순서가 스토어 순서입니다. 실제로 올리려면 `--publish \(app.name)` 또는 배포하세요.")
        exit(0)
    }
    // 스토어 문구 보기: DeployBar --storetext 앱이름 — 지금 ASC 에 실제로 무엇이 있나 (읽기만)
    if let i = CommandLine.arguments.firstIndex(of: "--storetext") {
        let name = CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : ""
        guard let app = AppRepo.registry().first(where: { $0.name.contains(name) }), !name.isEmpty else {
            print("앱을 찾지 못했습니다: \(name)"); exit(1)
        }
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                let info = try AppRepo.buildSettings(AppRepo.resolve(app))
                guard let appId = try await ASCClient.appId(bundleId: info.bundleId) else { print("ASC 에 앱이 없습니다"); sem.signal(); return }
                let vers = try await ASCClient.appStoreVersions(appId: appId, platform: info.platform)
                guard let v = vers.first(where: { ReleaseNotes.editableStates.contains($0.state) }) ?? vers.first else {
                    print("버전이 없습니다"); sem.signal(); return
                }
                print("App Store v\(v.versionString) · \(v.state)")
                let texts = try await ASCClient.storeTexts(versionId: v.id)
                let infos = (try? await ASCClient.appInfo(appId: appId)).flatMap { $0 }
                let names = infos == nil ? [] : ((try? await ASCClient.infoTexts(appInfoId: infos!.id)) ?? [])
                func show(_ label: String, _ v: String) {
                    let one = v.replacingOccurrences(of: "\n", with: " ⏎ ")
                    print("   \(label.padding(toLength: 10, withPad: " ", startingAt: 0)) \(v.isEmpty ? "(비어 있음)" : String(one.prefix(110)) + (one.count > 110 ? "… (\(v.count)자)" : ""))")
                }
                for loc in Locales.sorted(Array(Set(texts.map(\.locale) + names.map(\.locale)))) {
                    print("\n── \(loc) (\(Locales.displayName(loc)))")
                    let n = names.first { $0.locale == loc }
                    let t = texts.first { $0.locale == loc }
                    show("이름", n?.name ?? ""); show("부제", n?.subtitle ?? "")
                    show("키워드", t?.keywords ?? ""); show("프로모션", t?.promotionalText ?? "")
                    show("설명", t?.description ?? ""); show("릴리즈노트", t?.whatsNew ?? "")
                }
            } catch { print("❌ \(error.localizedDescription)") }
            sem.signal()
        }
        sem.wait()
        exit(0)
    }
    // 배포 준비: DeployBar --prepare 앱이름
    //
    // 완비 기준에서 빠진 것을 찾아 지시문으로 낸다. 끝에 판정 한 줄 — Claude Code 가 "다 됐나" 를 이걸로 확인한다.
    if let i = CommandLine.arguments.firstIndex(of: "--prepare") {
        let name = CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : ""
        guard let app = AppRepo.registry().first(where: { $0.name.contains(name) }), !name.isEmpty else {
            print("앱을 찾지 못했습니다: \(name)"); exit(1)
        }
        let lang = CommandLine.arguments.firstIndex(of: "--lang").flatMap {
            CommandLine.arguments.count > $0 + 1 ? CommandLine.arguments[$0 + 1] : nil
        }
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            let audit = await DeployPrep.audit(app)
            print(DeployPrep.prompt(app, audit, lang: lang))
            print("")
            if let lang {
                // 새 언어 하나의 판정 — LOCALES 에 없으면 아직 검사 대상도 아니므로 완비일 수 없다
                let name = Locales.displayName(lang)
                let declared = audit.locales.contains { Locales.sameLanguage($0, lang) }
                let left = audit.gaps.filter { g in !g.human && (g.locales?.contains { Locales.sameLanguage($0, lang) } ?? false) }
                if !declared { print("❌ \(name) 미완 — deploy.env 의 LOCALES 에 아직 없습니다") }
                else if left.isEmpty { print("✅ \(name) 완비") }
                else { print("❌ \(name) 미완 — 빠진 것 \(left.count)개") }
                sem.signal()
                return
            }
            let mine = audit.gaps.filter { !$0.human }
            let human = audit.gaps.filter(\.human)
            if mine.isEmpty {
                print("✅ 자동 배포 완비" + (human.isEmpty ? "" : " — 사람 몫 \(human.count)개만 남음"))
            } else {
                print("❌ 미완 — 빠진 것 \(mine.count)개" + (human.isEmpty ? "" : " · 사람 몫 \(human.count)개"))
            }
            sem.signal()
        }
        sem.wait()
        exit(0)
    }
    // 스토어 문구 자동 작성: DeployBar --autowrite 앱이름 [--dry-run] [--no-commit]
    //
    // 빈 칸만 채운다. 레포·ASC 에 이미 있는 글은 건드리지 않는다. 올리는 건 배포·--publish 가 한다.
    if let i = CommandLine.arguments.firstIndex(of: "--autowrite") {
        let name = CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : ""
        guard let app = AppRepo.registry().first(where: { $0.name.contains(name) }), !name.isEmpty else {
            print("앱을 찾지 못했습니다: \(name)"); exit(1)
        }
        let dry = CommandLine.arguments.contains("--dry-run")
        let commit = !CommandLine.arguments.contains("--no-commit")
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                let res = try await StoreWriter.run(app, dryRun: dry, commit: commit) { print($0) }
                print(Store.describe(res, dryRun: dry).joined(separator: "\n"))
            } catch {
                print("❌ \(error.localizedDescription)")
            }
            sem.signal()
        }
        sem.wait()
        exit(0)
    }
    // 앱의 손쉬운 사용: DeployBar --a11y 앱이름 [--dry-run]
    //
    // 레포(APPSTORE.md `## 손쉬운 사용`) · 스토어에 지금 게시된 것 · 바뀔 것을 기기마다 보여 주고,
    // --dry-run 이 아니면 다른 기기만 게시한다. 레포에 없는 기기는 건드리지 않는다.
    if let i = CommandLine.arguments.firstIndex(of: "--a11y") {
        let name = CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : ""
        guard let app = AppRepo.registry().first(where: { $0.name.contains(name) }), !name.isEmpty else {
            print("앱을 찾지 못했습니다: \(name)"); exit(1)
        }
        let dryRun = CommandLine.arguments.contains("--dry-run")
        guard let repo = A11y.read(app.path) else {
            print("\(app.name): APPSTORE.md 에 `## 손쉬운 사용` 섹션 없음 — 스토어의 손쉬운 사용은 건드리지 않습니다")
            exit(0)
        }
        print("\(app.name) · \(repo.source) `## 손쉬운 사용`\(dryRun ? " (미리보기 — 아무것도 쓰지 않습니다)" : "")")
        if !repo.errors.isEmpty {
            print("\n❌ 잘못된 줄 \(repo.errors.count)개 — 고칠 때까지 아무것도 올리지 않습니다")
            for e in repo.errors { print("   · \(e)") }
            exit(1)
        }
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                let info = try AppRepo.buildSettings(AppRepo.resolve(app))
                guard let appId = try await ASCClient.appId(bundleId: info.bundleId) else {
                    print("❌ App Store Connect 에 \(info.bundleId) 앱이 없습니다"); exit(1)
                }
                let live = try await ASCClient.accessibilityDeclarations(appId: appId)
                let steps = A11y.plan(repo.declarations, live: live)
                for s in steps {
                    print("\n── \(s.want.device.label)")
                    print("   레포    \(A11y.describe(s.want.supports))")
                    print("   스토어  \(s.live.map { A11y.describe($0) } ?? "게시된 신고 없음")")
                    switch s.action {
                    case .same: print("   → 그대로 (같음)")
                    case .create: print("   → 새 초안을 만들어 게시")
                    case .updateDraft: print("   → 남아 있던 초안을 레포 값으로 고쳐 게시")
                    }
                }
                let untouched = Set(live.filter { $0.state == "PUBLISHED" }.map(\.deviceFamily))
                    .subtracting(repo.declarations.map(\.device.rawValue))
                    .compactMap { A11y.Device(rawValue: $0)?.label }.sorted()
                if !untouched.isEmpty { print("\n레포에 없어 건드리지 않는 기기: \(untouched.joined(separator: ", "))") }
                let o = await A11y.sync(appId: appId, repo: repo, dryRun: dryRun, live: live)
                print("")
                if o.changed.isEmpty && o.warnings.isEmpty { print("바꾼 것 없음 — 스토어가 이미 레포와 같습니다") }
                for c in o.changed { print("\(dryRun ? "📝" : "✅") \(c)") }
                for w in o.warnings { print("⚠️  \(w)") }
            } catch {
                print("❌ \(StorePublish.reason(error))"); exit(1)
            }
            sem.signal()
        }
        sem.wait()
        exit(0)
    }
    // 스토어 페이지 올리기: DeployBar --publish 앱이름 [--dry-run] [--overwrite]
    if let i = CommandLine.arguments.firstIndex(of: "--publish") {
        let name = CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : ""
        guard let app = AppRepo.registry().first(where: { $0.name.contains(name) }), !name.isEmpty else {
            print("앱을 찾지 못했습니다: \(name)"); exit(1)
        }
        var o = StorePublish.Options()
        o.dryRun = CommandLine.arguments.contains("--dry-run")
        if CommandLine.arguments.contains("--overwrite") { o.overwriteText = true; o.replaceShots = true }
        // 배포의 '이번 배포에서 스크린샷 교체' 와 같은 동작 — 모든 언어가 준비됐을 때만 전부 지우고 올린다
        if CommandLine.arguments.contains("--replace-shots") { o.shotMode = .replaceAll }
        // 문구만 — 배포가 도는 중에 빈 언어 칸만 채울 때. 버전·빌드·그림·연령 등급은 건드리지 않는다
        if CommandLine.arguments.contains("--text-only") {
            o.screenshots = false; o.previews = false; o.creatives = false; o.attachBuild = false; o.ageRating = false; o.createVersion = false; o.manualCheck = false
            o.accessibility = false; o.events = false
        }
        // 영상만 — 미리보기와 검색 결과 · 헤더의 영상. 이미 열려 있는 버전에만 올리고 문구 · 그림 · 빌드는 건드리지 않는다
        if CommandLine.arguments.contains("--videos-only") {
            o.videosOnly = true
            o.text = false; o.screenshots = false; o.attachBuild = false; o.ageRating = false; o.createVersion = false; o.manualCheck = false
            o.accessibility = false; o.events = false
        }
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                let rep = try await StorePublish.run(app, options: o) { print("   \($0)") }
                print("")
                print("── v\(rep.version) \(o.dryRun ? "(미리보기 — 아무것도 쓰지 않았습니다)" : "")")
                func list(_ title: String, _ items: [String]) {
                    guard !items.isEmpty else { return }
                    print("\n\(title) \(items.count)건")
                    for x in items { print("   · \(x)") }
                }
                if rep.changed.isEmpty { print("\n바꾼 것 없음 — 스토어가 이미 레포와 같습니다") }
                list(o.dryRun ? "✅ 올라갈 것" : "✅ 바꾼 것", rep.changed)
                list("그대로 둔 것", rep.kept)
                list("⚠️  하려다 못 한 것", rep.warnings)
                list("🙋 사람이 웹에서 해야 하는 것", rep.manual)
            } catch let e as DeployError {
                print("\n❌ \(e.stage) — \(e.title)")
                for t in e.todo { print("   → \(t)") }
                if !e.detail.isEmpty { print("   \(e.detail)") }
            } catch {
                print("\n❌ \(error.localizedDescription)")
            }
            sem.signal()
        }
        sem.wait()
        exit(0)
    }
    // 릴리즈노트만 다시 — 배포가 노트를 올린 뒤에 생긴 언어 페이지는 whatsNew 가 비어 심사 제출이 409 로 막힌다
    if let i = CommandLine.arguments.firstIndex(of: "--pushnotes") {
        let name = CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : ""
        guard let app = AppRepo.registry().first(where: { $0.name.contains(name) }), !name.isEmpty else {
            print("앱을 찾지 못했습니다: \(name)"); exit(1)
        }
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                guard let target = try await ReleaseNotes.editableVersionAndLocales(app) else {
                    print("❌ 편집 가능한 App Store 버전이 없습니다"); sem.signal(); return
                }
                guard let found = RepoNotes.read(app.path, version: target.versionString, locales: target.localeCodes) else {
                    print("❌ RELEASE_NOTES.md 에 v\(target.versionString) 스토어용 절이 없습니다"); sem.signal(); return
                }
                let r = try await ReleaseNotes.upload(app, texts: found.texts, mode: .repoWins(Set(found.texts.keys)))
                print("✅ v\(r.version) 릴리즈노트 — \(found.source)")
                if !r.locales.isEmpty { print("   새로 올림 \(r.locales.count): \(r.locales.joined(separator: ", "))") }
                if !r.kept.isEmpty { print("   그대로 \(r.kept.count): \(r.kept.joined(separator: ", "))") }
                if !r.skipped.isEmpty { print("   ⚠️ 글이 없어 못 올림 \(r.skipped.count): \(r.skipped.joined(separator: ", "))") }
            } catch {
                print("❌ \(error.localizedDescription)")
            }
            sem.signal()
        }
        sem.wait()
        exit(0)
    }
    // 빌드 연결 · 심사 제출 · 출시 — 한 줄짜리 동작들
    for (flag, label) in [("--attach", "빌드 연결"), ("--submit", "심사 제출"), ("--release", "출시")] {
        guard let i = CommandLine.arguments.firstIndex(of: flag) else { continue }
        let name = CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : ""
        guard let app = AppRepo.registry().first(where: { $0.name.contains(name) }), !name.isEmpty else {
            print("앱을 찾지 못했습니다: \(name)"); exit(1)
        }
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                let msg: String
                switch flag {
                case "--attach": msg = try await StorePublish.attachBuild(app)
                case "--submit": msg = try await StorePublish.submit(app) { print("   \($0)") }
                default: msg = try await StorePublish.release(app)
                }
                print("✅ \(label): \(msg)")
            } catch let e as DeployError {
                print("❌ \(label) — \(e.title)")
                for t in e.todo { print("   → \(t)") }
            } catch {
                print("❌ \(label) — \(error.localizedDescription)")
            }
            sem.signal()
        }
        sem.wait()
        exit(0)
    }
    // 여기까지 왔는데 `--` 인자가 남아 있으면(--pull 만 단독으로 줬다든가) 역시 창을 띄우지 않는다
    if args.contains(where: { $0.hasPrefix("--") }) {
        FileHandle.standardError.write(Data("혼자서는 쓸 수 없는 옵션입니다\n\n\(usage)\n".utf8))
        exit(2)
    }
    }
}

/// CLI 에서 단계 보고를 모아 두는 상자. Deployer 의 onStage 는 @Sendable 이라
/// 액터 밖에서 불리므로 잠금으로 감싼다 (UI 는 Job 이 MainActor 에서 같은 일을 한다).
private final class ProgressBox: @unchecked Sendable {
    private var p = DeployProgress()
    private let lock = NSLock()

    func report(_ s: DeployStage, _ state: StageState, _ note: String?) {
        lock.lock(); defer { lock.unlock() }
        if state == .running { p.begin(s) } else { p.finish(s, state, note: note) }
    }
    func fail(_ note: String) {
        lock.lock(); defer { lock.unlock() }
        p.failCurrent(note: note)
    }

    func board(_ appName: String) -> String {
        lock.lock(); defer { lock.unlock() }
        let pct = Int((p.fraction() * 100).rounded())
        let filled = Int(p.fraction() * 30)
        let bar = String(repeating: "█", count: filled) + String(repeating: "░", count: 30 - filled)
        var out = "\n━━ \(appName) · \(bar) \(pct)% · \(p.finishedCount)/\(p.steps.count)\n"
        for s in p.steps {
            let mark: String
            switch s.state {
            case .pending: mark = "·"
            case .running: mark = "▶"
            case .done:    mark = "✅"
            case .skipped: mark = "⏭"
            case .failed:  mark = "❌"
            }
            let took = s.elapsed().map { $0 >= 1 ? "  (\($0.stageClock))" : "" } ?? ""
            let title = s.stage.title.padding(toLength: 16, withPad: " ", startingAt: 0)
            out += "  \(mark) \(title)\(s.note ?? "")\(took)\n"
        }
        return out
    }
}
