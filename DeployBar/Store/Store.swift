import SwiftUI

@MainActor
final class Job: ObservableObject {
    let title: String
    /// 화면에 찍히는 줄. **여기에 들어간 것은 그대로 파일에도 남는다** —
    /// 창을 닫으면 사라지던 실패 원인을 나중에도 읽을 수 있게 (RunLog 주석 참고).
    /// 훅을 append 자리마다 두지 않고 didSet 에 두는 이유는, 새 로그 줄을 더하는
    /// 코드가 앞으로도 여기저기 생길 텐데 그때마다 파일 쓰기를 잊지 않게 하기 위해서다.
    @Published var lines: [String] = [] { didSet { flushToFile() } }
    @Published var running = true {
        didSet {
            guard !running else { return }
            // 끝났는데 아직 대기인 바퀴는 앞에서 멈춰 돌지 못한 것이다
            for i in queue.indices where queue[i].state == .waiting { queue[i].state = .skipped }
            closeFile()
        }
    }
    /// 맥에서 할 일(빌드 · 올리기)은 끝났고 애플 처리만 기다리는 중. 이때는 다음 배포를 받는다.
    @Published var parked = false
    @Published var error: String?
    /// 마지막 실패를 구조로 들고 있는다 — 로그 창이 '지금 할 일' 을 그릴 수 있도록.
    /// 문자열만 남기면 사람이 수백 줄 로그를 거슬러 올라가 원인을 찾아야 한다.
    @Published var failure: DeployError?
    /// 이번 작업의 최종 판정. 로그 끝줄(━━ 끝 …)과 알림이 이것 하나를 본다.
    ///
    /// 예전엔 '던진 오류가 없으면 성공' 이었다. 그래서 업로드는 됐지만 심사 제출에서 멈춘 배포도
    /// "━━ 끝 성공" 으로 닫혔다 — 로그 끝만 보고는 스토어에 나갔는지 알 수 없었다.
    @Published var verdict: Verdict?
    enum Verdict {
        case success(String)      // 하려던 것을 끝까지 했다
        case incomplete(String)   // 앞은 됐지만 뒤에서 멈췄다 (예: 업로드 O, 심사 제출 X)
        case failed(String)       // 멈췄다

        var line: String {
            switch self {
            case .success(let m): return "✅ 성공 — \(m)"
            case .incomplete(let m): return "⚠️ 미완 — \(m)"
            case .failed(let m): return "❌ 실패 — \(m)"
            }
        }
    }

    /// 지금 어느 칸까지 왔나. 로그가 '무슨 일이 있었나' 를 말한다면 이쪽은 '얼마나 남았나' 를 말한다.
    /// 배포가 아닌 작업(점검 등)은 비어 있고, 그때는 진행 패널을 그리지 않는다.
    @Published var progress: DeployProgress?
    /// 전체 배포에서 지금 몇 번째 앱인가 (단일 배포면 nil)
    @Published var batch: (index: Int, total: Int, name: String)?

    /// 배포 대기열 — 이번 작업이 돌 바퀴(앱 · 플랫폼) 전부. 하나만 도는 배포면 비어 있다.
    /// 로그 한 줄("배포 순서: A → B → C")로는 지금 무엇이 밀려 있는지 보이지 않아서 따로 든다.
    @Published var queue: [QueueItem] = []
    /// 전체 배포에서 대상에서 빠진 앱과 그 이유 (대기열 아래에 한 줄로)
    @Published var queueExcluded: [String] = []

    struct QueueItem: Identifiable {
        enum State { case waiting, running, uploaded, done, incomplete, failed, skipped }
        let id = UUID()
        let label: String
        var state: State = .waiting
        var note: String?
    }
    func setQueue(_ label: String, _ state: QueueItem.State, _ note: String? = nil) {
        guard let i = queue.firstIndex(where: { $0.label == label }) else { return }
        queue[i].state = state
        if let note { queue[i].note = note }
    }

    /// 앱 하나의 배포를 시작할 때 칸을 처음 상태로 되돌린다 (전체 배포는 앱마다 다시 센다)
    func resetProgress(app: String, batch: (index: Int, total: Int, name: String)? = nil) {
        progress = DeployProgress()
        self.batch = batch
    }
    func report(_ stage: DeployStage, _ state: StageState, _ note: String?) {
        guard progress != nil else { return }
        if state == .running {
            // 이미 도는 칸에 다시 running 이 오면 설명만 바꾼다 (시작 시각을 되돌리지 않는다)
            if progress?.current?.stage == stage, let note { progress?.update(stage, note: note) }
            else { progress?.begin(stage); if let note { progress?.update(stage, note: note) } }
        }
        else { progress?.finish(stage, state, note: note) }
    }

    // ── 파일로 남기기 ────────────────────────────────────────────────
    /// 이번 실행이 남는 파일. 실패 패널이 "어디에 남았는지" 를 말해 줄 수 있게 공개한다.
    let logFile: URL?
    private let log: RunLog?
    private var flushed = 0

    private func flushToFile() {
        guard let log else { return }
        if lines.count < flushed { flushed = 0 }   // 목록이 초기화된 경우
        while flushed < lines.count {
            log.write(lines[flushed])
            flushed += 1
        }
    }
    private func closeFile() {
        flushToFile()
        let end = verdict?.line ?? (error == nil && failure == nil ? "성공" : "실패")
        log?.close("━━ 끝 \(end)")
    }

    init(title: String) {
        self.title = title
        let log = RunLog(title: title)
        self.log = log
        self.logFile = log?.url
    }

    // ── 붙여넣기용 ──────────────────────────────────────────────────
    /// 로그 창은 줄마다 따로 된 Text 라 드래그로 여러 줄을 한 번에 고를 수 없다.
    /// 그래서 '로그 복사' 는 이 글을 통째로 클립보드에 넣는다.
    var plainLog: String {
        var s = "━━ \(title)\n"
        s += lines.joined(separator: "\n")
        if let verdict, !lines.contains(where: { $0.contains(verdict.line) }) { s += "\n\n🏁 결과: \(verdict.line)" }
        return s
    }

    /// 실패·미완일 때 Claude Code 에 그대로 붙여넣을 지시문.
    /// 구조화된 실패(DeployError)가 있으면 그 지시문에 로그를 덧붙이고,
    /// 없으면(예: 업로드는 됐지만 심사 제출에서 멈춤) 판정과 로그만으로 만든다.
    var claudePrompt: String {
        // 로그가 수천 줄이면 붙여넣기가 무거워진다 — 원인은 대개 끝에 있으니 꼬리만 싣고,
        // 전체는 파일 경로로 넘긴다 (Claude Code 는 그 파일을 직접 읽을 수 있다).
        let tailCount = 300
        let tail = lines.suffix(tailCount)
        var s: String
        if let failure {
            s = failure.promptText
        } else {
            let result = verdict?.line ?? (error.map { "❌ 실패 — \($0)" } ?? "결과 판정 없음")
            s = "DeployBar 로 '\(title)' 를 돌렸는데 끝까지 가지 못했어. 로그를 보고 원인을 찾아 고쳐줘.\n\n"
            s += "## 결과\n\(result)\n"
            s += """

            ## 지켜야 할 것
            - App Store 업로드는 하지 마 — 원인만 고쳐줘. 배포는 DeployBar 가 다시 돌린다.
              (확인이 필요하면 빌드까지만.)
            - 못 고치는 게 있으면 억지로 넘기지 말고 무엇이 왜 막혔는지 알려줘.
            """
        }
        s += "\n\n## 배포 로그"
        if lines.count > tailCount { s += " (마지막 \(tailCount)줄 / 전체 \(lines.count)줄)" }
        s += "\n```\n\(tail.joined(separator: "\n"))\n```\n"
        if let logFile { s += "\n전체 로그 파일: \(logFile.path)\n" }
        return s
    }
}

@MainActor
final class Store: ObservableObject {
    @Published var statuses: [AppStatus] = []
    @Published var loading = false
    @Published var job: Job?
    /// 루트에 있는데 자동 발견에서 빠진 폴더 (이유 포함)
    @Published var skipped: [AppRepo.Skipped] = []
    // 관리에서 잠시 빼둔 앱들
    @Published var hidden: [ManagedApp] = []

    // 릴리즈노트 편집 상태 — 언어 수가 앱마다 다르므로 로케일별 딕셔너리로 다룬다
    @Published var notesAppName = ""
    @Published var notesCommits: [String] = []
    @Published var notesLocales: [String] = []          // 편집 순서 (한국어·영어 먼저)
    @Published var notesTexts: [String: String] = [:]   // ASC 로케일 → 문구
    @Published var notesBase = ""                       // 번역의 출발점이 되는 한국어 원문
    @Published var notesMsg = ""
    @Published var notesLoading = false
    @Published var notesTranslating = false
    var notesApp: ManagedApp?                 // Store+ReleaseNotes 가 읽는다

    // 한국어 원문 — 편집 화면에서 ko 칸을 고치면 그게 곧 번역 원문이 된다
    var notesKorean: String {
        if let ko = notesLocales.first(where: { Locales.isKorean($0) }), let t = notesTexts[ko], !t.isEmpty { return t }
        return notesBase
    }

    // 배포 성공 후 릴리즈노트 창을 열도록 뷰에 보내는 신호
    @Published var openNotesSignal = 0

    // ── 온디바이스 번역 브리지 (배포 자동 릴리즈노트용; LogView 가 실행) ──
    struct TranslationRequest: Equatable { let text: String; let source: String; let target: String }
    @Published var pendingTranslation: TranslationRequest?
    var translationCont: CheckedContinuation<String?, Never>?   // Store+ReleaseNotes
    // 요청 일련번호. 언어가 여러 개면 번역을 연달아 하는데, 지난 요청의 30초 타임아웃이
    // 지금 진행 중인 요청을 nil 로 끝내 버리는 사고를 막는다.
    var translationSeq = 0                    // Store+ReleaseNotes

    // ── 배포 순서 ───────────────────────────────────────────────────────
    // statuses 배열의 순서가 곧 화면 순서이자 '전체 배포' 순서다.
    // 화면을 먼저 바꾸고 apps.json 에 반영한다 (조회를 다시 돌리지 않아 즉시 반응).

    func moveApps(from source: IndexSet, to destination: Int) {
        statuses.move(fromOffsets: source, toOffset: destination)
        persistOrder()
    }

    /// 한 칸 위/아래로 (offset: -1 = 위, +1 = 아래)
    func moveApp(_ path: String, by offset: Int) {
        guard let i = statuses.firstIndex(where: { $0.path == path }) else { return }
        let j = i + offset
        guard statuses.indices.contains(j) else { return }
        statuses.swapAt(i, j)
        persistOrder()
    }

    /// 폴더 이름순으로 되돌린다
    func resetOrder() {
        statuses.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        persistOrder()
    }

    func persistOrder() {
        AppRepo.reorder(visible: statuses.map { $0.path })
        if let data = try? JSONEncoder().encode(statuses) { try? data.write(to: Self.cacheURL) }
    }

    // 앱을 관리에서 잠시 뺀다 — 목록·배포 대상에서 제외하되 폴더는 그대로 둔다
    func hideApp(_ path: String) {
        guard let st = statuses.first(where: { $0.path == path }) else { return }
        AppRepo.hide(ManagedApp(name: st.name, path: st.path))
        statuses.removeAll { $0.path == path }
        reloadRegistryCache()
        hidden = AppRepo.hiddenApps()
        skipped = AppRepo.skipped()
        if let data = try? JSONEncoder().encode(statuses) { try? data.write(to: Self.cacheURL) }
    }

    // 다시 관리 대상으로 되돌리고 상태를 조회한다
    func unhideApp(_ path: String) {
        AppRepo.unhide(path)
        reloadRegistryCache()
        hidden = AppRepo.hiddenApps()
        skipped = AppRepo.skipped()
        Task { await refresh(fresh: false) }
    }

    // 최초 1회만 조회를 시작한다. 뷰(팝오버)가 닫혀도 취소되지 않도록 별도 Task 로 실행.
    func loadIfNeeded() {
        guard !didStartInitialLoad else { return }
        didStartInitialLoad = true
        Task { await refresh(fresh: false) }
        startWatching()
    }

    /// 창을 안 열어 놔도 심사 결과·출시를 알 수 있게 주기적으로 다시 조회한다.
    /// 사람이 새로고침을 눌러야만 안다면, 기다리는 소식일수록 늦게 안다.
    /// 빌드 설정은 잘 안 바뀌므로 fresh:false — xcodebuild 를 다시 돌리지 않고 ASC 만 다시 본다.
    private func startWatching() {
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15 * 60 * 1_000_000_000)
                guard let self else { return }
                if self.job?.running == true { continue }   // 배포 중에는 건드리지 않는다
                await self.refresh(fresh: false)
            }
        }
    }

    // 앱을 하나씩 조회해 즉시 화면에 반영한다 (전체를 기다리지 않음 → 멈춘 것처럼 안 보임).
    //
    // pull: 원격의 새 커밋을 실제로 받아올지. 사람이 [새로고침] 을 눌렀을 때만 true 다 —
    // 15분마다 도는 자동 조회까지 파일을 바꾸면, Xcode 로 보고 있던 코드가 말없이 달라진다.
    // (pull 여부와 무관하게 fetch 는 늘 한다: 읽기라서 안전하고, 안 하면 원격 상태가 옛것이다)
    func refresh(fresh: Bool, pull: Bool = false) async {
        if isRefreshing { return }   // 중복 조회 방지
        isRefreshing = true
        loading = true
        // 어떻게 빠져나가든 깃발은 내린다. 하나라도 켜진 채 남으면 새로고침 버튼이
        // 스피너로 굳고(누를 수도 없다) 15분마다 도는 자동 조회까지 같이 멈춘다.
        defer { loading = false; isRefreshing = false }
        if fresh { AppRepo.clearCache() }

        fixResult.removeAll()   // 지난 '자동 설정' 결과 메시지는 새로 조회할 때 지운다
        schedule = DeploySchedule.load()
        let apps = AppRepo.registry()
        // 새로 생긴 앱도 카드에서 버튼이 뜨도록 경로→앱 캐시를 여기서 갱신한다
        appsByPath = Dictionary(apps.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        skipped = AppRepo.skipped()
        // 기존 값은 유지하고, 처음 보는 앱은 "조회 중"으로 자리부터 잡는다.
        var working: [AppStatus] = apps.map { app in
            statuses.first(where: { $0.path == app.path })
                ?? AppStatus(name: app.name, path: app.path, state: .loading)
        }
        statuses = working

        // 지난 조회와 견주기 위한 스냅샷 (앱별 완료 즉시 갱신되므로 미리 떠 둔다)
        let before = statuses

        // 원격을 먼저 다녀온다. 이게 앞에 와야 ahead/behind 가 옛 값이 아니고,
        // 받아온 커밋이 곧바로 이번 조회의 버전·커밋 수에 반영된다.
        let sync = await GitSync.run(apps, pull: pull)

        for (i, app) in apps.enumerated() {
            let st = await Status.of(app, fresh: fresh, sync: sync[app.path])
            working[i] = st
            statuses = working   // 앱별 완료 즉시 반영
        }
        announce(pullEvents(working) + StatusChange.events(from: before, to: working))

        if let data = try? JSONEncoder().encode(working) { try? data.write(to: Self.cacheURL) }
        await AppIcons.shared.resolve(working)   // 새로 생긴 앱의 아이콘
    }

    // 앱 하나만 다시 조회한다.
    //
    // 전체 새로고침은 앱 수만큼 xcodebuild 와 ASC 왕복을 도느라 수십 초가 걸린다.
    // 방금 한 앱을 고쳐 놓고 "이제 풀렸나" 를 보려고 나머지 서른 개를 기다릴 이유는 없다.
    // 전체와 같은 순서로 돈다: 원격 → 상태 → 변화 알림. 다른 카드는 건드리지 않는다.
    func refreshApp(_ path: String, fresh: Bool = true, pull: Bool = true) async {
        // 전체 조회가 도는 중이면 그쪽이 곧 이 앱도 덮어쓴다 — 두 번 돌 이유가 없다
        if isRefreshing || refreshingApps.contains(path) { return }
        guard let app = appsByPath[path] else { return }
        refreshingApps.insert(path)
        defer { refreshingApps.remove(path) }   // 카드가 영영 도는 표시로 남지 않게
        fixResult[path] = nil          // 지난 '자동 설정' 결과 한 줄은 새로 조회할 때 지운다
        if fresh { AppRepo.clearCache(path) }

        let before = statuses.first(where: { $0.path == path })
        let sync = await GitSync.run([app], pull: pull)
        let st = await Status.of(app, fresh: fresh, sync: sync[path])

        if let i = statuses.firstIndex(where: { $0.path == path }) { statuses[i] = st }

        var events = pullEvents([st])
        if let before, let e = StatusChange.event(from: before, to: st) { events.append(e) }
        announce(events)

        if let data = try? JSONEncoder().encode(statuses) { try? data.write(to: Self.cacheURL) }
    }

    /// 지금 혼자 조회 중인 앱들. 카드가 자기 자리에서만 도는 표시를 낼 수 있게.
    /// (전체 조회의 loading 과 달리, 다른 카드의 버튼을 잠그지 않는다)
    @Published var refreshingApps: Set<String> = []

    /// 경로 → 앱. 조회할 때 한 번 만들어 두고 여기서만 읽는다.
    /// (예전엔 부를 때마다 AppRepo.registry() 를 다시 만들어 폴더를 훑고 apps.json 까지 썼다)
    var appsByPath: [String: ManagedApp] = [:]
    func app(named path: String) -> ManagedApp? { appsByPath[path] }

    func reloadRegistryCache() {
        appsByPath = Dictionary(AppRepo.registry().map { ($0.path, $0) },
                                uniquingKeysWith: { a, _ in a })
    }

    // ── 저장 프로퍼티 ──────────────────────────────────────────────────
    // Swift 확장에는 저장 프로퍼티를 둘 수 없어 여기 모은다.
    // 기능별 코드는 Store+Deploy / Store+ReleaseNotes / Store+Scaffold / Store+Fix 에 있다.
    // 카드에 잠깐 띄우는 '자동 설정' 결과 한 줄 (path → 메시지)
    /// 배포가 만들어 둔 '스크린샷 다시 찍기' 지시문 (앱 경로 → 글).
    /// 단일 배포면 곧바로 클립보드로 가고, 전체 배포면 여기 남아 있다가
    /// 카드의 ⋯ ▸ 앱스토어 그림 프롬프트로 꺼내진다.
    @Published var shotPromptReady: [String: String] = [:]
    /// '이번 배포에서 스크린샷 교체' 를 체크한 앱(경로). 교체에 성공하면 그 앱만 빠진다 —
    /// 스크린샷은 매번 바꾸는 게 아니라서, 다음 배포까지 켜진 채 남으면 사고가 된다.
    @Published var shotRefresh: Set<String> = []
    /// 첫 출시 배포가 알아낸 '사람만 할 수 있는 일' (앱 경로 → 목록)
    @Published var humanTodoReady: [String: [String]] = [:]
    @Published var fixResult: [String: String] = [:]
    @Published var fixing: Set<String> = []

    var didStartInitialLoad = false
    var isRefreshing = false
    static var cacheURL: URL { Config.supportDir.appendingPathComponent("status-cache.json") }

    init() {
        // 지난 조회 결과를 디스크에서 즉시 로드. 없으면 앱 이름만이라도 즉시 표시("조회 중").
        if let data = try? Data(contentsOf: Self.cacheURL),
           let cached = try? JSONDecoder().decode([AppStatus].self, from: data) {
            statuses = cached
        } else {
            statuses = AppRepo.registry().map { AppStatus(name: $0.name, path: $0.path, state: .loading) }
        }
        reloadRegistryCache()
        hidden = AppRepo.hiddenApps()
        skipped = AppRepo.skipped()
        loadNotices()
        listenForRemote()
        watchLine()
        Task { await AppIcons.shared.resolve(statuses) }   // 지난 조회 결과만으로도 아이콘은 바로 구한다
    }

    /// 원격에서 코드를 받아왔으면 그 사실을 먼저 말한다.
    /// 이 한 줄이 없으면 "어제는 막혀 있던 앱이 왜 갑자기 배포 가능이지" 를 설명할 길이 없다.
    private func pullEvents(_ list: [AppStatus]) -> [StatusChange.Event] {
        list.filter { $0.pulledCommits > 0 }.map {
            StatusChange.Event(title: "\($0.name) 최신 코드 받음",
                               body: "원격 커밋 \($0.pulledCommits)개를 \($0.pulledByMerge ? "내 커밋과 합쳐 " : "")가져왔습니다 (\($0.branch ?? "-"))",
                               kind: .info)
        }
    }

    /// 지난 조회 이후 달라진 것을 콘솔 상단 배너에 올린다.
    /// 시스템 알림은 앱이 뒤에 있을 때를 위한 보조일 뿐, 권한이 없어도 배너는 뜬다.
    func announce(_ events: [StatusChange.Event]) {
        for e in events {
            notices.insert(e, at: 0)
            Notifier.notify(title: e.title, body: e.body)
        }
        if notices.count > 30 { notices.removeLast(notices.count - 30) }
        saveNotices()
    }

    /// 변화 히스토리. 사람이 ✕ 로 지울 때까지 남고, **앱을 껐다 켜도 남는다** —
    /// 메모리에만 두면 재시작 한 번에 "그때 뭐가 풀렸더라" 를 잃는다.
    /// 메뉴바에서 "막힘 2개" 를 눌렀을 때 창이 그 분류만 걸고 열리게 하는 신호.
    /// 세어서 보여 주기만 하고 누를 수 없으면, 31개 목록에서 그 2개를 눈으로 찾아야 한다.
    @Published var focusFilter: AppFilter?

    @Published var notices: [StatusChange.Event] = []

    /// 허브가 정한 배포 날. 새로 조회할 때마다 다시 읽는다 (DeploySchedule 주석 참고).
    @Published var schedule = DeploySchedule.load()

    /// 사람이 손대야 풀리는 일의 수 — 메뉴바 아이콘 옆 ⚠ 숫자.
    /// 돌려받은 심사(플랫폼마다 하나)와, 멈추거나 심사에 못 낸 마지막 배포.
    var attentionCount: Int {
        var n = 0
        for st in statuses {
            if let rows = st.platformRows, rows.count > 1 {
                n += rows.filter { $0.reviewState.map(ASCState.isRejected) ?? false }.count
            } else if let s = st.reviewState, ASCState.isRejected(s) {
                n += 1
            }
        }
        if let job, !job.running {
            if job.failure != nil { n += 1 }
            else if case .incomplete? = job.verdict { n += 1 }
            else if case .failed? = job.verdict { n += 1 }
        }
        return n
    }

    static var noticesURL: URL { Config.supportDir.appendingPathComponent("changes.json") }

    func loadNotices() {
        guard let d = try? Data(contentsOf: Self.noticesURL),
              let list = try? JSONDecoder().decode([StatusChange.Event].self, from: d) else { return }
        notices = list
    }
    func saveNotices() {
        if let d = try? JSONEncoder().encode(notices) { try? d.write(to: Self.noticesURL) }
    }

    func dismiss(_ id: UUID) { notices.removeAll { $0.id == id }; saveNotices() }
    func dismissAll() { notices.removeAll(); saveNotices() }

    @Published var batchRunning = false

    /// 올리기는 끝났고 애플 처리 → 빌드 연결 → 심사 제출을 뒤에서 이어 가는 배포 (앱 경로별).
    /// 기다리기만 하는 시간에 다음 앱이 빌드를 시작할 수 있게 `job` 자리를 비워 준 것들이다.
    @Published var finishing: [String: Job] = [:]
    /// 배포 줄(줄 선 앱 · 오늘 끝난 것) — 몇 초마다 다시 읽는다. 지금 도는 것은 job · finishing 이 말한다.
    @Published var line = DeployLine()
    /// 오늘 배포가 시작한 순서 — 로그 파일 경로 → 1, 2, 3… (끝난 것과 도는 것을 함께 센다).
    /// 줄 선 배포는 이 뒤 번호를 차례로 받는다. 로그 이름이 시작 시각으로 시작하므로 이름 순서가 곧 시작 순서다.
    var lineOrder: [String: Int] {
        var paths = Set(line.finished.map(\.id))
        for j in [job].compactMap({ $0 }) + Array(finishing.values) where j.running {
            if let p = j.logFile?.path { paths.insert(p) }
        }
        let sorted = paths.sorted { ($0 as NSString).lastPathComponent < ($1 as NSString).lastPathComponent }
        return Dictionary(uniqueKeysWithValues: sorted.enumerated().map { ($1, $0 + 1) })
    }
    func watchLine() {
        Task {
            while true {
                let fresh = await Task.detached(priority: .utility) { DeployLine.read() }.value
                if fresh != line { line = fresh }
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
    }
    /// 뒤 플랫폼을 먼저 올리느라 미뤄 둔 스토어 단계 (앱 경로|플랫폼)
    var heldStoreStage: [String: (run: Deployer.StoreStage, replaceShots: Bool)] = [:]
    /// 지금 맥을 쓰는 작업이 도는가 — 새 작업을 받을지는 이것으로 가른다
    var busy: Bool { job?.running == true && job?.parked != true }

    /// store: 업로드 뒤 빌드 연결·심사 제출이 어떻게 끝났나 (한 줄). 아직 안 했으면 nil.
    enum DeployOutcome {
        case success(version: String, build: Int, store: String?)
        /// 업로드는 됐지만 심사에 내지 못했다 — 사람이 이어서 해야 한다
        case incomplete(version: String, build: Int, reason: String)
        case failure(String)

        /// 대기열 한 줄에 쓸 상태와 짧은 설명
        var queueState: Job.QueueItem.State {
            switch self {
            case .success: return .done
            case .incomplete: return .incomplete
            case .failure: return .failed
            }
        }
        var queueNote: String {
            switch self {
            case .success(let v, let b, _): return "v\(v) (\(b))"
            case .incomplete(_, _, let why): return why
            case .failure(let m): return m
            }
        }
    }
}
