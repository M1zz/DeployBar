import Foundation

// 명령줄에서 배포 시키기 — `DeployBar --deploy <앱>` 이 떠 있는 DeployBar 에 일을 넘긴다.
//
// 폰에서 Claude Code(Remote Control)로 "달빛 배포해줘" 하면 그 세션이 이 Mac 에서 명령을 부른다.
// 배포를 명령줄 프로세스가 직접 돌리지 않는 이유: 배포 버튼은 릴리즈노트 미리 채우기 → 업로드 →
// 처리 대기 → 빌드 연결 → 심사 제출을 한 흐름(Store.runOneDeploy)으로 묶고, 진행판·알림·로그도 거기 붙어 있다.
// 그걸 둘로 만들면 언젠가 갈라진다. 그래서 요청만 넘기고, 돌리는 건 버튼과 **같은 코드**다.
//
// 통로는 DistributedNotificationCenter(같은 사용자 세션 안의 프로세스끼리). 주고받는 것:
//   요청  kind = ping | ready | queue | deploy   (+ id, app, bump, lane, pull)
//   답    kind = pong | list | accepted | rejected | done   (+ id, message, log)
enum RemoteDeploy {
    static let request = Notification.Name("com.leeo.deploybar.remote.request")
    static let reply = Notification.Name("com.leeo.deploybar.remote.reply")
}

extension Store {
    /// 앱이 뜰 때 한 번 — 명령줄의 요청을 듣기 시작한다.
    func listenForRemote() {
        DistributedNotificationCenter.default().addObserver(
            forName: RemoteDeploy.request, object: nil, queue: .main
        ) { [weak self] note in
            let info = note.userInfo as? [String: String] ?? [:]
            Task { @MainActor in await self?.handleRemote(info) }
        }
    }

    private func replyRemote(_ id: String, _ kind: String, _ message: String = "", log: String = "") {
        DistributedNotificationCenter.default().postNotificationName(
            RemoteDeploy.reply, object: nil,
            userInfo: ["id": id, "kind": kind, "message": message, "log": log],
            deliverImmediately: true)
    }

    private func handleRemote(_ info: [String: String]) async {
        let id = info["id"] ?? ""
        switch info["kind"] {
        case "ping":
            replyRemote(id, "pong", busy ? "배포 중: \(job!.title)" : "")
        case "ready":
            // --pull: 원격부터 받아 온 뒤 답한다. 다른 조회가 돌고 있으면 그게 끝나길 기다렸다가 한 번 더 —
            // 그 조회는 받아오기를 안 했을 수 있다(15분 자동 조회는 fetch 만 한다).
            if info["pull"] == "1" {
                while isRefreshing { try? await Task.sleep(nanoseconds: 500_000_000) }
                await refresh(fresh: false, pull: true)
            }
            replyRemote(id, "list", readyList(pulled: info["pull"] == "1"))
        case "queue":
            line = await Task.detached { DeployLine.read() }.value
            replyRemote(id, "list", queueText())
        case "deploy":
            await remoteDeploy(id, info)
        default:
            replyRemote(id, "rejected", "모르는 요청입니다: \(info["kind"] ?? "-")")
        }
    }

    /// 지금 배포할 수 있는 앱과, 막힌 앱의 이유 한 줄 — 폰에서 "뭐 배포할 수 있어?" 의 답.
    private func readyList(pulled: Bool = false) -> String {
        var ready: [String] = [], review: [String] = [], blocked: [String] = [], got: [String] = []
        for st in statuses {
            if st.pulledCommits > 0 { got.append("⬇️ \(st.name) — 원격 커밋 \(st.pulledCommits)개\(st.pulledByMerge ? " (내 커밋과 합침)" : "")") }
            if st.deployable { ready.append("🟢 \(st.name) — \(st.readiness.headline)") }
            else if st.inReview { review.append("🟣 \(st.name) — \(st.reviewLabel ?? "심사 중") v\(st.reviewVersion ?? "?")") }
            else if st.state == .ready || st.state == .dev, !st.readiness.blockers.isEmpty {
                blocked.append("🟠 \(st.name) — \(st.readiness.headline)")
            }
        }
        var out = ready.isEmpty ? ["배포할 수 있는 앱이 없습니다"] : ["배포 가능 \(ready.count)개"] + ready
        if pulled { out = (got.isEmpty ? ["받아올 새 커밋 없음"] : ["최신 코드 받음 \(got.count)개"] + got) + [""] + out }
        if !review.isEmpty { out += ["", "심사 중 \(review.count)개"] + review }
        if !blocked.isEmpty { out += ["", "변경은 있지만 막힘 \(blocked.count)개"] + blocked }
        if busy { out += ["", "⏳ 지금 배포 중: \(job!.title)"] }
        if !finishing.isEmpty {
            out += ["", "🍎 애플 처리를 기다리는 중 \(finishing.count)개 — \(finishing.values.map(\.title).sorted().joined(separator: ", "))"]
        }
        return out.joined(separator: "\n")
    }

    /// 배포 줄을 글로 — 창의 '배포 줄' 과 같은 내용. Claude 세션에 묻지 않고 `DeployBar --queue` 로 본다.
    private func queueText() -> String {
        func name(_ j: Job) -> String { j.title.components(separatedBy: " · ").dropFirst().joined(separator: " · ") }
        var out: [String] = []
        if busy, let job { out.append("🔨 지금 시험 · 빌드: \(name(job))") }
        let fin = finishing.values.map(name).sorted()
        if !fin.isEmpty { out += ["🍎 뒤에서 마무리 \(fin.count)건 (업로드 · 애플 처리 · 심사 제출)"] + fin.map { "   · \($0)" } }
        let waiting = line.waiting.filter { !($0.atFront && busy) }
        if !waiting.isEmpty {
            out += ["⏳ 줄 선 배포 \(waiting.count)건"]
                + waiting.enumerated().map { "   \(DeployLine.turn($0)) · \($1.label)\($1.atFront ? " — 빌드 차례 기다림" : "")" }
        }
        if !line.finished.isEmpty {
            out += ["🏁 오늘 끝난 배포 \(line.finished.count)건"] + line.finished.map {
                "   \($0.kind == .ok ? "✅" : $0.kind == .incomplete ? "⚠️" : "❌") \($0.time) \($0.title) — \($0.note)"
            }
        }
        return out.isEmpty ? "배포 줄이 비어 있습니다 — 도는 것도, 기다리는 것도, 오늘 끝난 것도 없습니다" : out.joined(separator: "\n")
    }

    private func remoteDeploy(_ id: String, _ info: [String: String]) async {
        let want = (info["app"] ?? "").precomposedStringWithCanonicalMapping
        // 이름이 정확히 같은 앱이 먼저 — '클립키보드' 가 '탭클립키보드' 에, 'StickyPresenter' 가 리모컨에 걸리지 않게
        let names = statuses.map { ($0, $0.name.precomposedStringWithCanonicalMapping) }
        let hits = names.filter { $0.1 == want }.map(\.0)
        let candidates = hits.isEmpty ? names.filter { $0.1.localizedCaseInsensitiveContains(want) }.map(\.0) : hits
        guard !want.isEmpty, candidates.count == 1, let found = candidates.first,
              let app = app(named: found.path) else {
            let msg = candidates.count > 1
                ? "'\(want)' 에 맞는 앱이 여럿입니다: \(candidates.map(\.name).joined(separator: ", ")) — 정확한 이름으로 다시"
                : "'\(want)' 앱을 찾지 못했습니다 — `--ready` 로 목록을 보세요"
            return replyRemote(id, "rejected", msg)
        }
        if busy {
            return replyRemote(id, "rejected", "다른 작업이 도는 중입니다: \(job!.title) — 끝난 뒤 다시")
        }
        if finishing[app.path] != nil {
            return replyRemote(id, "rejected", "\(app.name) 은 앞 배포의 심사 제출을 마무리하는 중입니다 — 끝난 뒤 다시")
        }
        let lane = Deployer.Lane(rawValue: info["lane"] ?? "") ?? .appstore
        let bump: Deployer.VersionBump? = info["bump"] == nil ? nil : .next

        // --platform: 그 플랫폼 하나만. 심사 중 판정도 그 플랫폼의 버전으로 한다 —
        // iOS 가 심사 중이어도 Mac 업로드는 그 심사를 건드리지 않는다.
        var only: Platform?
        if let raw = info["platform"] {
            guard let p = Platform.parse(raw), AppRepo.resolve(app).platforms.contains(p) else {
                return replyRemote(id, "rejected", "\(app.name) 의 PLATFORM 에 '\(raw)' 이 없습니다")
            }
            only = p
        }

        // 카드에 남은 값은 몇 분 전 것일 수 있다 — 누르기 직전에 이 앱만 다시 본다 (pull 은 배포가 한다)
        // 한 플랫폼만이면 카드(앱 전체 기준)를 거치지 않고 그 플랫폼 상태를 직접 읽는다 —
        // 카드는 전체 조회 중이면 갱신을 건너뛰어 다른 플랫폼의 심사 상태가 남는다.
        var onePlatform: AppStatus?   // 카드를 거치지 않고 직접 읽은 상태
        if let only {
            Self.enterPlatform(app, only)
            onePlatform = await Status.of(app, fresh: true, sync: nil)
            Self.leavePlatform(app, only)
        } else if isRefreshing {
            // 전체 조회 중이면 refreshApp 은 건너뛰고, 카드에는 조회를 시작할 때의 낡은 값이 남는다.
            // 예전엔 그 조회가 끝나길 기다렸는데, 앱이 60개를 넘으니 몇 분이 걸려 DeployBar 를 다시 켠 직후
            // 줄 선 배포가 8분씩 멈췄다 (2026-12-28). 기다리지 않고 이 앱 하나를 직접 새로 읽는다.
            AppRepo.clearCache(app.path)
            onePlatform = await Status.of(app, fresh: true, sync: nil)
        } else {
            await refreshApp(app.path, fresh: true, pull: false)
        }
        // Xcode 설정 읽기는 맥이 바쁘면 한 번씩 실패한다 — 한 번 더 읽어 본다
        var direct = onePlatform
        if (onePlatform ?? statuses.first(where: { $0.path == app.path }))?.state == .error {
            Self.enterPlatform(app, only)
            AppRepo.clearCache(app.path)
            direct = await Status.of(app, fresh: true, sync: nil)
            Self.leavePlatform(app, only)
        }
        guard let st = direct ?? statuses.first(where: { $0.path == app.path }) else {
            return replyRemote(id, "rejected", "\(app.name) 상태를 읽지 못했습니다")
        }
        // 위에서 기다리는 사이 다른 요청이 먼저 시작했을 수 있다 — 같은 앱 배포 두 개가 겹쳐 돌았다(2026-12-26)
        if busy {
            return replyRemote(id, "rejected", "다른 작업이 도는 중입니다: \(job!.title) — 끝난 뒤 다시")
        }
        if finishing[app.path] != nil {
            return replyRemote(id, "rejected", "\(app.name) 은 앞 배포의 심사 제출을 마무리하는 중입니다 — 끝난 뒤 다시")
        }
        // 읽지 못한 앱을 '준비됨' 으로 말하지 않는다 — 점검 항목이 비어 "0가지 모두 준비됨" 이라며 거절했다 (2027-01-02)
        if st.state == .error {
            return replyRemote(id, "rejected", "\(st.name) 상태를 읽지 못했습니다: \(st.error ?? "이유 모름") — 잠시 뒤 다시")
        }
        if lane == .appstore {
            // 플랫폼 하나를 내라고 했는데 그 앞 버전이 심사 중이면 적어 두었다가 끝나면 낸다
            if st.inReview, let only, bump == nil {
                hold(app, [(only, st.reviewVersion ?? "?")])
                return replyRemote(id, "rejected",
                    "\(st.name) · \(only.rawValue) v\(st.reviewVersion ?? "?") 이 \(st.reviewLabel ?? "심사 중") 입니다 — 적어 두었다가 심사가 끝나면 이어서 냅니다 (`--held` 로 봅니다)")
            }
            if st.inReview {
                return replyRemote(id, "rejected",
                    "\(st.name) v\(st.reviewVersion ?? "?") 는 \(st.reviewLabel ?? "심사 중") 입니다 — 지금 올리면 그 심사가 취소됩니다. 급하면 창에서 [심사 취소하고 다시 배포]")
            }
            // 버튼과 같은 규칙: 막힌 게 있으면 안 된다. 단 '올릴 변경 없음' 하나뿐이고 버전을 올리라고 했으면
            // 그건 [버전 올리기] 를 누른 것과 같다 — 버전을 올리는 것 자체가 올릴 것이다.
            // 한 플랫폼만 낼 때 그 플랫폼의 준비 중 버전에 빌드가 비어 있으면 '따라잡을 플랫폼' 이다.
            // 배포 태그는 앱에 하나라 iOS 가 먼저 나가면 macOS 도 '올릴 변경 없음' 으로 보이지만, macOS 빌드는 아직 없다.
            // 준비 중 버전이 아예 없어도, 그 플랫폼 스토어 버전이 레포 번호보다 낮으면 뒤처진 것이다 —
            // iOS 가 v2026.50.3 을 냈는데 macOS 는 v2026.50.2 에 머물러 있는 경우.
            let lags = Status.cmpVer(st.localVersion, st.liveVersion) > 0
            let catchUp = only != nil && (st.editableHasBuild == false || lags)
            let blockers = st.readiness.blockers.filter { !((bump != nil || catchUp) && $0.key == "changes") }
            if !blockers.isEmpty {
                let why = blockers.map { "\($0.title)\($0.remedyShort.map { " → \($0)" } ?? "")" }
                return replyRemote(id, "rejected", "\(st.name) 배포가 막혀 있습니다:\n" + why.map { "  · \($0)" }.joined(separator: "\n"))
            }
            if !st.deployable && bump == nil && !catchUp {
                return replyRemote(id, "rejected", "\(st.name) — \(st.readiness.headline)")
            }
        }

        startDeploy(app, lane: lane, versionBump: bump, only: only) { [weak self] job in
            self?.replyRemote(id, "done", job.verdict?.line ?? "끝 — 판정 없음", log: job.logFile?.path ?? "")
        }
        replyRemote(id, "accepted", "\(app.name) \(laneLabel(lane)) 배포를 시작했습니다\(bump == nil ? "" : " (새 번호로)")",
                    log: job?.logFile?.path ?? "")
    }
}
