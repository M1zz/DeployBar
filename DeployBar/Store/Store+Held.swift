import Foundation

// 심사 중이라 건너뛴 플랫폼 — 배포를 시작할 때 가르고, 심사가 끝나면 이어서 낸다 (HeldPlatform 주석 참고).
extension Store {
    /// 배포 바퀴에서 앞 버전이 심사 중인 플랫폼을 뺀다.
    nonisolated static func splitRounds(_ app: ManagedApp, lane: Deployer.Lane) async -> (run: [Platform?], skip: [(Platform, String)]) {
        let all = rounds(app)
        guard lane == .appstore, all.count > 1,
              let info = try? AppRepo.buildSettings(AppRepo.resolve(app)),
              let id = try? await ASCClient.appId(bundleId: info.bundleId) else { return (all, []) }
        var submitted: [Platform: String] = [:]
        for case let p? in all.dropFirst() {
            let vers = (try? await ASCClient.appStoreVersions(appId: id, platform: p)) ?? []
            submitted[p] = vers.first { ASCState.isSubmitted($0.state) }?.versionString
        }
        return HeldPlatform.split(all, submitted: submitted)
    }

    /// 건너뛴 것을 로그에 말하고 적어 둔다.
    func hold(_ app: ManagedApp, _ skip: [(Platform, String)], into job: Job? = nil) {
        for (p, v) in skip {
            HeldPlatform.put(.init(path: app.path, platform: p.rawValue, blocking: v, since: Date()))
            job?.lines.append("⏭  \(app.name) · \(p.rawValue) 은 건너뜁니다 — 앞 버전 v\(v) 이 심사 중이라 애플이 새 버전을 받지 않습니다. 심사가 끝나면 이어서 냅니다")
        }
    }

    /// 15분마다 도는 조회가 끝난 뒤 부른다. 심사가 끝난 플랫폼을 배포 줄에 세운다.
    func resumeHeld() {
        for var h in HeldPlatform.load() {
            guard let app = app(named: h.path) else { continue }
            guard let st = statuses.first(where: { $0.path == h.path }), st.ascError == nil,
                  let row = st.platformRows?.first(where: { $0.platform == h.platform }),
                  let p = Platform.parse(h.platform) else { continue }   // 못 물어봤으면 다음 조회에서
            if finishing[h.path] != nil { continue }
            switch h.step(live: row.liveVersion, review: row.reviewState, changed: st.dirty || st.commitsSinceDeploy > 0) {
            case .wait: continue
            case .drop(let why):
                HeldPlatform.remove(path: h.path, platform: h.platform)
                if let why { announce([.init(title: "⏭ \(app.name) · \(h.platform) 이어 내지 않음", body: why, important: true)]) }
            case .go:
                h.attempts += 1; h.lastAttempt = Date()
                HeldPlatform.put(h)
                // 나간 번호가 레포 번호와 같거나 높으면 새 번호를 열어야 올릴 수 있다
                launchHeld(app, p, bump: Status.cmpVer(st.localVersion, row.liveVersion) <= 0)
                announce([.init(title: "▶️ \(app.name) · \(h.platform) 이어서 배포",
                                body: "앞 버전 심사가 끝나 배포 줄에 세웠습니다", important: false)])
            }
        }
    }

    /// 다른 배포와 똑같이 배포 줄을 선다 (deploy.sh). 줄이 없는 맥이면 바로 시작한다.
    private func launchHeld(_ app: ManagedApp, _ p: Platform, bump: Bool) {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let script = "\(home)/.claude/locks/deploy.sh"
        guard FileManager.default.fileExists(atPath: script) else {
            if !busy { startDeploy(app, lane: .appstore, versionBump: bump ? .next : nil, only: p) }
            return
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = [script, app.name, "--platform", p.envName] + (bump ? ["--bump"] : [])
        proc.environment = ["HOME": home, "USER": NSUserName(),
                            "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"]
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try? proc.run()
    }
}
