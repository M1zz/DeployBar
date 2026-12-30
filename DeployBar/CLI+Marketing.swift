import Foundation

// 마케팅 칸 명령 — 인앱 이벤트 · 피처링 추천 · 제품 페이지 최적화 · 맞춤형 제품 페이지.
// `--status` · `--check` · `--submit` 이 다른 명령의 이름과 겹쳐서, 다른 명령보다 **먼저** 본다.
//
//   --event <앱> [--check] [--submit]       docs/app-event.md → 인앱 이벤트
//   --nominate <앱> [--check]               docs/nomination.md → 피처링 추천
//   --ppo <앱> --start <폴더> [--check] · --status · --end [--apply-winner [이름]]
//   --cpp <앱> --sync [--check] [--submit]  docs/custom-pages/<slug>/
extension CLI {
    static let marketingFlags: Set<String> = ["--event", "--nominate", "--ppo", "--cpp", "--start", "--end", "--apply-winner", "--sync"]

    static let marketingUsage = """

    마케팅 칸 (레포가 원본 · --check 는 읽기만)
      --event <앱> [--check] [--submit]   docs/app-event.md → 인앱 이벤트 만들기 · 고치기 (--submit 이면 따로 심사에. 없으면 다음 배포 제출에 같이)
      --nominate <앱> [--check]           docs/nomination.md → App Store 피처링 추천 내기 (같은 이름을 이미 냈으면 그대로)
      --ppo <앱> --start <폴더> [--check] 제품 페이지 최적화 — 처리안 폴더로 실험 만들고 심사에 (승인 뒤 한 번 더 부르면 시작)
      --ppo <앱> --status                 실험 · 처리안 상태
      --ppo <앱> --end [--apply-winner [처리안]]  실험 멈춤 (시작 전이면 지움). --apply-winner 면 처리안을 버전에 적용
      --cpp <앱> --sync [--check] [--submit]  docs/custom-pages/<slug>/ → 맞춤형 제품 페이지
    """

    static func runMarketingIfRequested() {
        let a = CommandLine.arguments
        guard let cmd = ["--event", "--nominate", "--ppo", "--cpp"].first(where: a.contains) else { return }
        let i = a.firstIndex(of: cmd)!
        let name = a.count > i + 1 ? a[i + 1] : ""
        guard !name.isEmpty, !name.hasPrefix("--"),
              let app = AppRepo.registry().first(where: { $0.name == name }) ?? AppRepo.registry().first(where: { $0.name.contains(name) }) else {
            print("앱을 찾지 못했습니다: \(name)"); exit(1)
        }
        let check = a.contains("--check")
        func arg(after flag: String) -> String? {
            guard let j = a.firstIndex(of: flag), a.count > j + 1, !a[j + 1].hasPrefix("--") else { return nil }
            return a[j + 1]
        }
        let r = AppRepo.resolve(app)

        // 네트워크 없이 먼저 할 수 있는 검사
        if cmd == "--event" {
            guard let f = AppEvent.read(app.path, locales: r.locales) else {
                print("\(app.name): \(AppEvent.relPath) 없음 — 인앱 이벤트는 건드리지 않습니다"); exit(0)
            }
            let s = f.spec
            print("\(app.name) · \(AppEvent.relPath)\(check ? " (미리보기 — 아무것도 쓰지 않습니다)" : "")")
            print("  참조 이름 \(s.referenceName) · 배지 \(s.badge ?? "-") · 목적 \(s.purpose ?? "-") · 우선순위 \(s.priority ?? "NORMAL")")
            let fmt = { (d: Date?) in d.map { MarketingDoc.day($0) } ?? "-" }
            print("  공개 \(fmt(s.publishStart)) · 시작 \(fmt(s.eventStart)) · 끝 \(fmt(s.eventEnd)) · 지역 \(s.territories?.joined(separator: ",") ?? "전체")")
            for l in s.locales {
                print("  ── \(Locales.displayName(l.locale)) (\(l.locale))")
                print("     이름 \(l.name.count)/\(AppEvent.nameLimit) · 짧은 설명 \(l.short.count)/\(AppEvent.shortLimit) · 긴 설명 \(l.long.count)/\(AppEvent.longLimit)")
                print("     카드 \(l.card.map { StorePublish.rel($0.file, app.path) } ?? "없음") · 상세 \(l.details.map { StorePublish.rel($0.file, app.path) } ?? "없음")")
            }
            for n in f.notes { print("ℹ️  \(n)") }
            if !f.errors.isEmpty {
                print("\n❌ 고칠 곳 \(f.errors.count)개 — 고칠 때까지 올리지 않습니다")
                for e in f.errors { print("   · \(e)") }
                exit(1)
            }
        }
        if cmd == "--nominate", let f = Nomination.read(app.path) {
            let s = f.spec
            print("\(app.name) · \(Nomination.relPath)\(check ? " (미리보기 — 아무것도 내지 않습니다)" : "")")
            print("  \(s.name) · \(s.type) · 공개 \(s.publishStart.map(MarketingDoc.day) ?? "-")"
                + (s.devices.map { " · 기기 \($0.joined(separator: ","))" } ?? "") + (s.version.map { " · v\($0)" } ?? ""))
            print("  설명 \(s.description.count)자" + (s.notes.map { " · 메모 \($0.count)자" } ?? ""))
            for n in f.notes { print("ℹ️  \(n)") }
            if !f.errors.isEmpty {
                print("\n❌ 고칠 곳 \(f.errors.count)개"); for e in f.errors { print("   · \(e)") }; exit(1)
            }
        } else if cmd == "--nominate" {
            print("\(app.name): \(Nomination.relPath) 없음"); exit(0)
        }

        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            var code: Int32 = 0
            defer { exit(code) }   // 끝 코드는 여기서 — 바깥은 기다리기만 한다
            do {
                let info = try AppRepo.buildSettings(r)
                guard let appId = try await ASCClient.appId(bundleId: info.bundleId) else {
                    print("❌ App Store Connect 에 \(info.bundleId) 앱이 없습니다"); code = 1; return
                }
                switch cmd {
                case "--event":
                    let f = AppEvent.read(app.path, locales: r.locales)!
                    let o = await AppEvent.sync(appId: appId, dir: app.path, found: f, dryRun: check) { print("   \($0)") }
                    print("")
                    for c in o.changed { print("\(check ? "📝" : "✅") \(c)") }
                    for k in o.kept { print("·  \(k)") }
                    for w in o.warnings { print("⚠️  \(w)") }
                    if let id = o.eventId { print("이벤트 \(id) · \(o.state ?? "?")") }
                    if a.contains("--submit"), !check, let id = o.eventId, o.warnings.isEmpty,
                       AppEvent.submittableStates.contains(o.state ?? "") {
                        do {
                            try await ASCClient.submitAlone(appId: appId, platform: info.platform, rel: "appEvent", type: "appEvents", ids: [id])
                            print("📮 이벤트를 심사에 냈습니다")
                        } catch { print("⚠️  심사에 내지 못했습니다: \(StorePublish.reason(error))") }
                    } else if !check, o.eventId != nil {
                        print("→ 다음 배포의 심사 제출에 같이 실립니다 (지금 따로 내려면 --submit)")
                    }
                    if !o.warnings.isEmpty { code = 1 }
                case "--nominate":
                    let existing = try await ASCClient.nominations(appId: appId)
                    for e in existing { print("  스토어: \(e.s("name") ?? "?") · \(e.s("type") ?? "?") · \(e.s("state") ?? "?") · \(e.id)") }
                    let o = await Nomination.submit(app, appId: appId, check: check)
                    print("\(o.warning ? "❌" : (check ? "📝" : "✅")) \(o.message)" + (o.id.map { " · \($0)" } ?? "") + (o.state.map { " · \($0)" } ?? ""))
                    if o.warning { code = 1 }
                case "--ppo":
                    let lines: [String]
                    if a.contains("--status") {
                        lines = try await ProductPages.ppoStatus(appId: appId)
                    } else if a.contains("--end") {
                        if check { lines = try await ProductPages.ppoStatus(appId: appId) + ["(--check — 아무것도 멈추지 않았습니다)"] }
                        else {
                            let winner = a.contains("--apply-winner") ? (arg(after: "--apply-winner") ?? "") : nil
                            lines = try await ProductPages.ppoEnd(app, appId: appId, platform: info.platform, applyWinner: winner)
                        }
                    } else if let dir = arg(after: "--start") {
                        let path = dir.hasPrefix("/") ? dir : (app.path as NSString).appendingPathComponent(dir)
                        lines = try await ProductPages.ppoStart(app, appId: appId, platform: info.platform, treatmentDir: path, check: check)
                    } else {
                        lines = ["--ppo <앱> --start <폴더> | --status | --end [--apply-winner [처리안]]"]
                    }
                    lines.forEach { print($0) }
                    if lines.contains(where: { $0.hasPrefix("❌") }) { code = 1 }
                case "--cpp":
                    guard a.contains("--sync") else { print("--cpp <앱> --sync [--check] [--submit]"); code = 2; return }
                    let lines = await ProductPages.cppSync(app, appId: appId, platform: info.platform, check: check, submit: a.contains("--submit"))
                    lines.forEach { print($0) }
                    if lines.contains(where: { $0.contains("❌") }) { code = 1 }
                default: break
                }
            } catch {
                print("❌ \(StorePublish.reason(error))"); code = 1
            }
        }
        sem.wait()
    }
}
