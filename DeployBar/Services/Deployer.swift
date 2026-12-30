import Foundation

// fastlane 없이 배포: 게이트 → 빌드번호+1 → archive → export → altool 업로드
enum Deployer {
    enum Lane: String { case check, beta, appstore }

    /// git pull 이 왜 실패했는지 git 출력에서 읽어 낸다.
    /// "원격과 동기화 후 다시 배포하세요" 한 줄로는 무엇을 해야 할지 알 수 없어서,
    /// 갈라진 건지·인증인지·네트워크인지까지 나누고 각각의 할 일을 붙인다.
    private static func pullFailure(_ e: Shell.Error) -> (title: String, todo: [String]) {
        let out = e.output.lowercased()
        func has(_ needles: [String]) -> Bool { needles.contains { out.contains($0) } }

        if has(["not possible to fast-forward", "divergent", "non-fast-forward", "diverged"]) {
            return ("로컬과 원격이 갈라졌습니다 — 한쪽에만 있는 커밋이 서로 있습니다", [
                "터미널에서 `git pull --rebase` 로 원격 커밋 위에 내 커밋을 얹으세요",
                "또는 내 커밋을 먼저 `git push` 한 뒤 다시 배포하세요",
                "합친 뒤 [배포] 를 다시 누르면 됩니다",
            ])
        }
        if has(["local changes", "unstaged", "would be overwritten", "please commit your changes"]) {
            return ("저장 안 된 변경이 원격 변경과 겹칩니다", [
                "`git commit` 으로 커밋하거나 `git stash` 로 잠시 치워 두세요",
                "그다음 [배포] 를 다시 누르세요",
            ])
        }
        if has(["could not read username", "authentication failed", "permission denied", "403",
                "terminal prompts disabled", "invalid username or password"]) {
            return ("원격 인증에 실패했습니다", [
                "터미널에서 `git pull` 을 한 번 실행해 자격증명을 갱신하세요",
                "GitHub 토큰이 만료됐다면 새로 발급해 keychain 에 저장하세요",
                "GUI 앱에서는 비밀번호 입력창을 띄울 수 없어 그냥 실패합니다",
            ])
        }
        if has(["could not resolve host", "timed out", "connection refused",
                "network is unreachable", "failed to connect", "operation timed out"]) {
            return ("원격에 접속하지 못했습니다 (네트워크)", [
                "네트워크 연결을 확인하세요",
                "VPN·프록시를 쓰고 있으면 잠시 끄고 다시 시도하세요",
            ])
        }
        return ("git pull 이 종료코드 \(e.code) 로 끝났습니다", [
            "터미널에서 `git pull --ff-only` 를 직접 실행해 무슨 말이 나오는지 보세요",
            "아래 'git 이 한 말' 이 그대로 원인입니다",
        ])
    }

    /// 셸 명령 한 단계. 실패하면 그 단계에 맞는 '할 일' 을 붙여 던진다.
    @discardableResult
    private static func stage(
        _ name: String, _ app: ManagedApp, _ launch: String, _ args: [String], cwd: URL,
        title: String, todo: [String], fix: Fix? = nil,
        onLog: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        do { return try await Shell.run(launch, args, cwd: cwd, onLog: onLog) }
        catch let e as Shell.Error {
            throw DeployError(app: app.name, path: app.path, stage: name,
                              title: "\(title) (종료코드 \(e.code))",
                              todo: todo, detail: e.tail, fix: fix)
        }
    }

    /// 업로드한 빌드가 App Store Connect 에 실제로 도착했는지 확인한다.
    /// altool 의 말만 믿지 않기 위한 이중 확인 — 도착이 곧 진실이다.
    /// quietMiss: altool 이 성공을 말했고 뒤에서 처리 완료를 따로 기다리는 경우 — 안 보여도 경고가 아니다.
    private static func confirmOnASC(bundleId: String, platform: Platform, marketingVersion: String, build: Int,
                                     quietMiss: Bool = false,
                                     onLog: @escaping @Sendable (String) -> Void) async -> Bool {
        onLog("🔍 App Store Connect 에 빌드 도착 확인 중… (v\(marketingVersion) build \(build))")
        // 업로드 직후엔 아직 안 보일 수 있어 조금씩 기다리며 다시 본다 (최대 약 90초)
        for delay in [3, 7, 15, 25, 40] {
            try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000)
            guard let id = try? await ASCClient.appId(bundleId: bundleId) else { continue }
            let latest = (try? await ASCClient.latestBuild(appId: id, platform: platform, marketingVersion: marketingVersion)) ?? nil
            guard let n = latest else { continue }
            if n >= build {
                onLog("✅ 확인됨 — App Store Connect 에 v\(marketingVersion) build \(n) 이 있습니다")
                return true
            }
        }
        onLog(quietMiss
              ? "ℹ️  아직 목록에 안 보입니다 — 애플이 받아서 처리하는 중입니다 (뒤에서 처리 완료까지 기다립니다)"
              : "⚠️  아직 확인되지 않았습니다 — Apple 처리가 늦는 것일 수 있습니다 (TestFlight 에서 확인하세요)")
        return false
    }

    /// 업로드 뒤의 스토어 단계(글 · 그림 맞추기, 첫 출시 안내)가 낸 것.
    struct Late {
        /// 배포 끝에서 "지금이 다시 찍을 때" 로 판정됐을 때의 붙여넣기용 지시문.
        /// 찍는 것은 이 글을 받은 세션(Claude Code)이 한다 — Deployer 는 글만 만든다.
        var shotPrompt: String? = nil
        var shotReason: String? = nil
        /// '스크린샷 교체' 를 체크했는데 준비가 덜 돼 교체하지 않았다면 그 이유.
        /// 부르는 쪽은 이걸 보고 심사 제출을 멈춘다 — 옛 그림으로 심사에 내면 사람이 원한 게 아니다.
        var shotsRefused: String? = nil
        /// 첫 출시에서 **사람만** 할 수 있는 남은 일. 배포가 끝나는 자리에서 알려 준다 —
        /// 여기서 안 말하면 사람은 웹에 가 보고서야 제출 버튼이 회색인 걸 알게 된다.
        var humanTodo: [String] = []
    }
    typealias StoreStage = @Sendable (_ onLog: @escaping @Sendable (String) -> Void,
                                      _ onStage: @escaping StageReport) async -> Late
    struct Result {
        let version: String
        let build: Int
        var late = Late()
        /// 스토어 단계를 미뤘으면 그 일 — 부르는 쪽이 맥을 다 쓴 뒤에 돌린다
        var later: StoreStage? = nil
    }

    // versionBump: nil = 안 나간 번호가 있으면 그대로, .next = 새 번호(연도.주.회차)로 배포
    /// 단계가 바뀔 때마다 부르는 보고 채널. 로그(무슨 일이 있었나)와 별개로
    /// "지금 어느 칸인가" 를 UI 가 알 수 있게 한다.
    typealias StageReport = @Sendable (DeployStage, StageState, String?) -> Void

    static func deploy(_ app: ManagedApp, lane: Lane, versionBump: VersionBump? = nil,
                       replaceShots: Bool = false,
                       holdStoreStage: Bool = false,
                       onLog: @escaping @Sendable (String) -> Void,
                       onStage: @escaping StageReport = { _, _, _ in }) async throws -> Result {
        func begin(_ s: DeployStage) { onStage(s, .running, nil) }
        func done(_ s: DeployStage, _ note: String? = nil) { onStage(s, .done, note) }
        func skip(_ s: DeployStage, _ note: String) { onStage(s, .skipped, note) }

        begin(.prepare)
        let r = AppRepo.resolve(app)
        guard r.exists else {
            throw DeployError(app: app.name, path: app.path, stage: "프로젝트 확인",
                              title: "Xcode 프로젝트를 찾지 못했습니다",
                              todo: ["앱 폴더 최상단에 .xcodeproj / .xcworkspace 가 있어야 합니다",
                                     "폴더 안쪽에 있다면 최상단으로 옮기세요"])
        }
        let info: BuildInfo
        do { info = try AppRepo.buildSettings(r, fresh: true) }
        catch {
            throw DeployError(app: app.name, path: app.path, stage: "빌드 설정 조회",
                              title: "xcodebuild 가 빌드 설정을 읽지 못했습니다",
                              todo: ["deploy.env 의 SCHEME 이 실제 scheme 이름과 같은지 확인하세요",
                                     "터미널에서 `xcodebuild -list` 로 scheme 이름을 볼 수 있습니다",
                                     "[자동 설정] 이 scheme 을 다시 잡아 줍니다"],
                              detail: error.localizedDescription, fix: .configure)
        }
        done(.prepare, "\(r.scheme) · \(info.bundleId) · \(info.platform.rawValue)")
        var marketingVersion = info.marketingVersion
        let cwd = URL(fileURLWithPath: r.path)
        let workDir = cwd.appendingPathComponent("build/deploy-console")
        try? FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        // 0) 최신 코드 반영: 배포 전 git pull (원격의 최신 커밋을 먼저 가져온다)
        if GitInfo.isRepo(r.path) {
            if let up = GitInfo.upstream(r.path) {
                begin(.pull)
                onLog("⬇️  git pull --ff-only  (\(up))")
                do {
                    try await Shell.run("/usr/bin/git", ["pull", "--ff-only"], cwd: cwd, onLog: onLog)
                    done(.pull, up)
                } catch let e as Shell.Error {
                    let f = pullFailure(e)
                    throw DeployError(app: app.name, path: app.path, stage: "git pull",
                                      title: f.title, todo: f.todo, detail: e.tail)
                }
            } else {
                // 원격을 안 따라가는 브랜치는 당겨 올 것이 없다 — 여기서 배포를 막을 이유가 없다
                onLog("⏭  원격 추적 브랜치 없음 — git pull 건너뜀")
                skip(.pull, "원격 추적 브랜치 없음")
            }
        } else {
            skip(.pull, "git 저장소가 아님")
        }

        // 1) 게이트 — 먼저 다국어(내장), 그다음 앱별 스크립트
        //    번역 구멍은 빌드가 아니라 사용자가 보는 화면의 문제라 xcodebuild 로는 절대 안 잡힌다.
        let gateMode = Localization.Mode(r.localizationGate)
        if gateMode == .off {
            onLog("🌐 다국어 검사: LOCALIZATION_GATE=off — 건너뜀")
            skip(.l10n, "LOCALIZATION_GATE=off")
        } else {
            begin(.l10n)
            let report = Localization.scan(r.path, expected: r.locales)
            for line in Localization.summaryLines(report, mode: gateMode) { onLog(line) }
            if gateMode == .strict && !report.ok {
                let head = report.byLocale.prefix(3)
                    .map { "\(Locales.displayName($0.locale)) \($0.count)건" }.joined(separator: ", ")
                throw DeployError(
                    app: app.name, path: app.path, stage: "다국어 검사",
                    title: "번역 구멍 \(report.issues.count)건 — LOCALIZATION_GATE=strict 라 배포를 멈췄습니다",
                    todo: ["Xcode 에서 String Catalog(.xcstrings)를 열어 빈 번역을 채우세요",
                           "지금 당장 내야 한다면 deploy.env 의 LOCALIZATION_GATE 를 warn 으로 바꾸면 경고만 하고 진행합니다",
                           "채운 뒤 커밋하고 [배포] 를 다시 누르세요"],
                    detail: head)
            }
            done(.l10n, report.ok ? "\(report.locales.count)개 언어 · 번역 구멍 없음"
                                  : "번역 구멍 \(report.issues.count)건 — \(gateMode == .strict ? "" : "warn 이라 진행")")
        }

        // 1.2) 릴리즈노트 게이트 — 빌드를 만들기 전에 막는다.
        //      업로드 뒤에 알면 이미 빈 '이 버전의 새로운 기능' 으로 버전이 나간 뒤다.
        let notesGate = Localization.Mode(r.releaseNotesGate)
        if notesGate == .off {
            onLog("📝 릴리즈노트 검사: RELEASE_NOTES_GATE=off — 건너뜀")
            skip(.notes, "RELEASE_NOTES_GATE=off")
        } else {
            begin(.notes)
            // ⚠️ 여기서 오류를 삼키면 안 된다.
            //    예전엔 `try?` 로 물어보고, 실패하면 nil → "편집 가능한 버전 없음" 으로 지나갔다.
            //    즉 **ASC 에 못 물어본 것을 '물어봤더니 괜찮더라' 로 읽었다.**
            //    strict 게이트는 빈 노트가 나가는 걸 막으려고 있는데, 못 물어본 순간
            //    조용히 통과해 버리면 게이트가 있으나 마나다. 못 물어봤으면 못 물어봤다고 말한다.
            var notes: ReleaseNotes.NotesState?
            var probeError: String?
            do {
                if let ascId = try await ASCClient.appId(bundleId: info.bundleId) {
                    notes = try await ReleaseNotes.notesState(appId: ascId, platform: info.platform)
                } else {
                    probeError = "ASC 에서 앱을 찾지 못했습니다 (bundleId \(info.bundleId))"
                }
            } catch let e as ASCClient.APIError {
                probeError = "App Store Connect 응답 HTTP \(e.status)"
            } catch {
                probeError = error.localizedDescription
            }
            if let probeError {
                if notesGate == .strict {
                    throw DeployError(
                        app: app.name, path: app.path, stage: "릴리즈노트 검사",
                        title: "릴리즈노트가 비었는지 확인하지 못했습니다",
                        todo: ["App Store Connect 조회가 실패했습니다 — 자격증명이나 네트워크를 확인하세요",
                               "~/Documents/workspace/fastlane-shared/asc.env 의 ASC_KEY_ID·ASC_ISSUER_ID 와 .p8 키를 확인하세요",
                               "확인 없이 내야 한다면 deploy.env 에 RELEASE_NOTES_GATE=warn 을 넣으세요"],
                        detail: probeError)
                }
                onLog("⚠️  릴리즈노트 확인 실패(\(probeError)) — RELEASE_NOTES_GATE=warn 이라 진행합니다")
                done(.notes, "확인 실패 — \(probeError)")
            } else if let notes {
                if notes.firstRelease {
                    // 첫 출시에는 쓸 칸이 없다 (App Store 는 업데이트에만 그 칸을 만든다).
                    // 없는 칸을 비었다고 막으면 첫 배포가 영원히 풀리지 않는다.
                    onLog("📝 릴리즈노트: 첫 출시라 '이 버전의 새로운 기능' 칸이 없습니다 — 검사 건너뜀")
                    skip(.notes, "첫 출시 — 스토어에 그 칸이 없습니다")
                } else if notes.missing.isEmpty {
                    onLog("📝 릴리즈노트 준비됨 — v\(notes.version) · \(notes.filled.count)개 언어")
                    done(.notes, "v\(notes.version) · \(notes.filled.count)개 언어 채워짐")
                } else {
                    let head = notes.missing.prefix(5).map { Locales.displayName($0) }.joined(separator: ", ")
                    let msg = "v\(notes.version) 의 '이 버전의 새로운 기능' 이 \(notes.missing.count)개 언어에서 비어 있습니다"
                    // check 는 스토어에 쓰지 않으므로 채우기(.notesPrefill)를 건너뛴다.
                    // 그래서 **진짜 배포라면 채워졌을 칸**을 비어 있다고 보고 ❌ 를 냈다 —
                    // 레포에 원고를 써 둔 사람에게 "그래도 비어 있다" 고 답하는 셈이라,
                    // 시키는 대로 원고를 다시 써도 check 는 계속 빨갛다. 여기서만 원고를 본다.
                    // (진짜 배포에서는 절대 이 완화를 쓰지 않는다. 채우기가 실패했는데도
                    //  통과시키면 빈 노트가 그대로 심사에 나간다 — 게이트가 있는 이유가 그거다.)
                    let repoCovers = lane == .check
                        && RepoNotes.read(app.path, version: info.marketingVersion,
                                          locales: notes.filled + notes.missing).map { found in
                            notes.missing.allSatisfy { loc in
                                found.texts.keys.contains { Locales.sameLanguage($0, loc) }
                            }
                        } == true
                    if repoCovers {
                        onLog("📝 릴리즈노트: App Store 칸은 비었지만 레포 원고가 \(notes.missing.count)개 언어를 덮습니다 — 배포하면 채웁니다")
                        done(.notes, "레포 원고로 채워집니다 (\(head))")
                    } else if notesGate == .strict {
                        throw DeployError(
                            app: app.name, path: app.path, stage: "릴리즈노트 검사",
                            title: msg,
                            todo: ["[릴리즈노트] 창을 열어 [빈 언어 채우기] 를 누른 뒤 적용하세요",
                                   "빈 채로 내야 한다면 deploy.env 에 RELEASE_NOTES_GATE=warn 을 넣으세요",
                                   "채운 뒤 [배포] 를 다시 누르면 됩니다"],
                            detail: "빈 언어: \(head)\(notes.missing.count > 5 ? " 외" : "")",
                            fix: .openNotes)
                    } else {
                        onLog("⚠️  릴리즈노트 비어 있음 (\(head)) — RELEASE_NOTES_GATE=warn 이라 진행합니다")
                        done(.notes, "\(notes.missing.count)개 언어 비어 있음 — warn 이라 진행")
                    }
                }
            } else {
                // 업로드가 App Store 버전을 만들어 주지는 않는다 (altool 은 빌드만 올린다).
                // 사람이 App Store Connect 에서 버전을 만들기 전까지는 쓸 자리가 없다.
                onLog("📝 릴리즈노트: App Store Connect 에 편집 가능한 버전이 없어 확인 생략 — 버전을 만든 뒤에 반영됩니다")
                skip(.notes, "편집 가능한 App Store 버전 없음 — ASC 에서 버전을 먼저 만드세요")
            }
        }

        if let predeploy = r.predeploy {
            begin(.gate)
            onLog("🛡  배포 전 게이트: \(predeploy)")
            try await stage("배포 전 검사", app, "/bin/sh", [predeploy], cwd: cwd,
                            title: "\(predeploy) 가 실패했습니다",
                            todo: ["위 로그에서 실패한 테스트·검사를 찾아 고치세요",
                                   "터미널에서 `sh \(predeploy)` 로 같은 검사를 돌려 볼 수 있습니다",
                                   "테스트 타겟이 없어서 실패하는 거라면 \(predeploy) 에서 그 단계를 지우세요"],
                            onLog: onLog)
            done(.gate, predeploy)
        } else {
            onLog("⚠️  PREDEPLOY_SCRIPT 미설정 — 게이트 건너뜀")
            skip(.gate, "PREDEPLOY_SCRIPT 미설정")
        }
        // 핵심 기능 중 테스트가 적힌 것은 여기서 돌려 확인한다 — 통과하면 체크되고, 하나라도 안 되면 내지 않는다
        let coreFailed = await CoreFeatures.verify(app, r, platform: info.platform, onLog: onLog)
        if !coreFailed.isEmpty {
            throw DeployError(app: app.name, path: app.path, stage: "핵심 기능 테스트",
                              title: "핵심 기능 \(coreFailed.count)가지가 테스트를 통과하지 못했습니다",
                              todo: ["아래 기능의 테스트를 Xcode 에서 돌려 실패한 이유를 고치세요",
                                     "기능이 맞게 되는데 테스트가 틀렸다면 테스트를 고치세요 — 정의에서 test 를 지워 넘기지 마세요"],
                              detail: coreFailed.map { "\($0.feature.title) [\($0.feature.test ?? "")] — \($0.why)" }.joined(separator: "\n"))
        }
        if lane == .check {
            onLog("✅ 게이트 통과 (check 모드 — 배포 없음)")
            onStage(.version, .skipped, "check 모드 — 여기까지만 합니다")
            // 스크린샷 판단은 읽기만 하므로 check 에서도 돌린다 —
            // "배포하면 어떻게 되나" 를 미리 보는 자리에서 이것도 미리 알수록 좋다.
            let shot = await shotStage(app, info: info, lane: lane, replaceShots: replaceShots,
                                   onLog: onLog, onStage: onStage)
            return Result(version: info.marketingVersion, build: Int(info.buildNumber) ?? 0,
                          late: Late(shotPrompt: shot?.text, shotReason: shot?.reason,
                                     shotsRefused: shot?.refused))
        }

        // 1.5) 버전 처리 — 배포 전에 결정한다. 올릴지(버전), 유지할지(빌드만) 여기서 갈린다.
        begin(.version)
        let next = await resolveVersion(local: marketingVersion, bump: versionBump, notes: RepoNotes.topVersion(r.path),
                                        bundleId: info.bundleId, platform: info.platform,
                                        createOnStore: lane == .appstore, onLog: onLog)
        if next != marketingVersion {
            setMarketingVersion(r, to: next, onLog: onLog)
            marketingVersion = next
            AppRepo.clearCache()   // 이후 상태 조회가 새 버전을 읽도록
        } else {
            onLog("🔁 버전 유지 — v\(marketingVersion)")
        }

        // 2) 빌드번호 설정 — **여태 올라간 것 중 제일 큰 번호 + 1.**
        //
        //    예전엔 "같은 마케팅 버전 안에서만 증가, 새 버전이면 1부터" 였다. iOS 는 그래도 되지만
        //    macOS 는 CFBundleVersion 이 버전과 무관하게 직전 업로드보다 커야 한다.
        //    그래서 무지개 공방 v1.1.2 가 빌드 1 로 나가 애플이 409 로 거부했다 —
        //    "must contain a higher version than that of the previously uploaded version [11]".
        //    번호가 큰 건 어느 플랫폼에서도 문제가 안 되므로, 낮아질 수 있는 규칙을 버린다.
        //    로컬 값도 바닥에 넣는다: ASC 조회가 실패했을 때 1 로 되돌아가지 않게.
        onLog("🔎 App Store 최신 빌드 확인 중… (v\(marketingVersion))")
        var ascBuild = 0    // 이 마케팅 버전에 올라간 최고 빌드
        var ascMax = 0      // 앱 전체에서 올라간 최고 빌드 (버전 무관)
        if let id = try? await ASCClient.appId(bundleId: info.bundleId) {
            if let n = try? await ASCClient.latestBuild(appId: id, platform: info.platform, marketingVersion: marketingVersion) {
                ascBuild = n ?? 0
            }
            if let n = try? await ASCClient.maxBuild(appId: id, platform: info.platform) { ascMax = n ?? 0 }
        }
        let localBuild = Int(info.buildNumber) ?? 0
        let floor = max(ascBuild, ascMax, localBuild)
        let newBuild = floor + 1
        if floor == 0 {
            onLog("🔢 빌드번호: v\(marketingVersion) 첫 빌드 → \(newBuild)")
        } else {
            onLog("🔢 빌드번호: v\(marketingVersion) · ASC 이 버전 \(ascBuild) · 앱 전체 최고 \(ascMax) · 로컬 \(localBuild) → \(newBuild)")
            if ascMax > ascBuild {
                onLog("   (버전이 달라도 직전 업로드보다 커야 합니다 — macOS 는 낮으면 거부됩니다)")
            }
        }
        try await setBuild(r, to: newBuild, onLog: onLog)
        done(.version, "v\(marketingVersion) · build \(newBuild)")

        // 3) archive 전에 — 심사 제출에서 막힐 것을 **지금** 말한다.
        //    수출 규정 준수(암호화) 답이 없으면 빌드·업로드·처리 대기를 다 거친 뒤 제출에서 멈춘다.
        //    배포를 막지는 않는다 (업로드는 의미가 있다) — 끝이 '미완' 이 된다는 걸 미리 알린다.
        // 사람이 면제라고 선언했으면(deploy.env 또는 전체 설정) **빌드에 그 답을 심는다.**
        // Info.plist 에 ITSAppUsesNonExemptEncryption=NO 가 있으면 애플이 빌드마다 묻지 않아서,
        // 심사 제출 때 API 로 답하는 것(StorePublish.submit)이 실패하거나 옛 DeployBar 로 배포해도 멈추지 않는다.
        // 레포 39개의 Info.plist 를 고치는 대신 archive 의 빌드 설정으로 넘긴다 (Info.plist 를 생성하는 타깃에 들어간다).
        let encryptionSetting = r.encryptionExempt == true ? ["INFOPLIST_KEY_ITSAppUsesNonExemptEncryption=NO"] : []
        if lane == .appstore, r.autoSubmit, !StorePublish.encryptionAnswered(r) {
            onLog("⚠️  수출 규정 준수(암호화) 답이 준비돼 있지 않습니다 — 이대로면 업로드는 되지만 심사 제출에서 멈춥니다")
            for t in StorePublish.encryptionTodo { onLog("   → \(t)") }
        }

        // 서명은 App Store Connect API 키로도 한다. Xcode 계정 로그인만 믿으면, 그 로그인이 풀린 날
        // archive 는 되고 export 가 "No Accounts · 배포 인증서 없음" 으로 막힌다(배포 인증서는 클라우드 서명이라
        // 이 맥 키체인에 없다). 키가 있으면 xcodebuild 가 계정 대신 키로 인증서 · 프로파일을 받는다.
        let signingAuth = Self.signingAuthArgs()

        // archive — 플랫폼(iOS/macOS)에 맞는 destination 사용
        onLog("🖥  플랫폼: \(info.platform.rawValue) (destination \(info.platform.destination))")
        let archivePath = workDir.appendingPathComponent("\(r.scheme).xcarchive").path
        begin(.archive)
        try await stage("archive", app, "/usr/bin/xcodebuild", [
            "archive", r.projFlag, r.projContainer,
            "-scheme", r.scheme, "-configuration", "Release",
            "-destination", info.platform.destination,
            "-archivePath", archivePath,
            "-allowProvisioningUpdates", "-quiet",
        ] + signingAuth + encryptionSetting, cwd: cwd,
           title: "xcodebuild archive 가 실패했습니다",
           todo: ["로그에서 **첫 번째** `error:` 줄이 원인입니다 (뒤쪽 줄은 그 여파인 경우가 많습니다)",
                  "Xcode 에서 같은 scheme 을 Product ▸ Archive 로 한 번 돌려 보면 같은 오류가 더 잘 보입니다",
                  "서명·프로비저닝 오류라면 Xcode ▸ Settings ▸ Accounts 에서 팀 로그인을 확인하세요"],
           onLog: { line in
               // -quiet 는 컴파일 **경고**를 "failed with exit code 0" 이라는 error: 줄에 담아 찍는다.
               // 종료코드 0 이면 실패가 아니다 — 빨간 줄로 겁주지 않고 경고라고 말한다.
               if line.contains("failed with exit code 0") {
                   onLog("⚠️  컴파일 경고 (오류 아님 — 빌드는 계속됩니다):")
               } else {
                   onLog(line)
               }
           })
        done(.archive, "Release · \(info.platform.rawValue)")

        // 4) export IPA
        let exportDir = workDir.appendingPathComponent("export")
        try? FileManager.default.removeItem(at: exportDir)
        let plist = try writeExportOptions(workDir, team: info.team)
        begin(.export)
        try await stage("export", app, "/usr/bin/xcodebuild", [
            "-exportArchive",
            "-archivePath", archivePath,
            "-exportPath", exportDir.path,
            "-exportOptionsPlist", plist.path,
            "-allowProvisioningUpdates",
        ] + signingAuth, cwd: cwd,
           title: "xcodebuild -exportArchive 가 실패했습니다",
           todo: ["아카이브는 됐는데 서명해서 꺼내는 데서 막혔습니다 — 대개 프로비저닝 프로파일 문제입니다",
                  "Xcode ▸ Settings ▸ Accounts 에서 팀(\(info.team ?? "미지정"))이 로그인돼 있는지 확인하세요",
                  "App Store Connect 에 이 번들 ID(\(info.bundleId))로 앱이 등록돼 있어야 합니다"],
           onLog: onLog)

        // 5) altool 업로드 — 산출물(iOS: .ipa / macOS: .pkg)과 -t 타입을 플랫폼에 맞춘다
        let ext = info.platform.exportExt
        let artifacts = (try? FileManager.default.contentsOfDirectory(atPath: exportDir.path)) ?? []
        guard let file = artifacts.first(where: { $0.hasSuffix(".\(ext)") }) else {
            throw DeployError(
                app: app.name, path: app.path, stage: "export",
                title: "export 는 끝났는데 .\(ext) 파일이 없습니다",
                todo: ["deploy.env 의 PLATFORM 이 실제 플랫폼과 맞는지 확인하세요 (지금 \(info.platform.rawValue))",
                       "iOS 앱인데 macos 로 잡혀 있으면 .ipa 대신 .pkg 를 찾게 됩니다",
                       "[자동 설정] 이 플랫폼을 다시 판별해 줍니다"],
                detail: "찾은 파일: \(artifacts.isEmpty ? "없음" : artifacts.joined(separator: ", "))",
                fix: .configure)
        }
        let uploadPath = exportDir.appendingPathComponent(file).path
        onLog("📦 \(ext.uppercased()): \(uploadPath)")
        done(.export, "\(ext.uppercased()) — \(file)")
        let asc = Config.asc
        begin(.upload)
        let uploadOutput = try await stage("업로드", app, "/usr/bin/xcrun", [
            "altool", "--upload-app", "-f", uploadPath, "-t", info.platform.altoolType,
            "--apiKey", asc.keyId, "--apiIssuer", asc.issuer,
        ], cwd: cwd,
           title: "altool 업로드가 실패했습니다",
           todo: ["로그의 `ERROR ITMS-xxxx` · `Validation failed` 줄이 App Store 가 말하는 거부 사유입니다",
                  "자격증명 문제라면 ~/Documents/workspace/fastlane-shared/asc.env 와 .p8 키를 확인하세요",
                  "빌드는 이미 만들어졌으니, 원인을 고친 뒤 [배포] 를 다시 누르면 됩니다",
                  altoolLogHint()],
           onLog: onLog)
        // altool 은 업로드 실패에도 종료코드 0 을 반환한다.
        // 예전엔 "오류 문구가 없으면 성공" 으로 봤는데, 출력이 잘리거나 문구가 바뀌면
        // **실패를 성공으로 읽는다.** 40개를 연속 배포할 때 이건 가장 비싼 실수다.
        // 그래서 성공은 성공이라고 말할 때만 인정하고, 애매하면 App Store Connect 에 직접 물어본다.
        let lower = uploadOutput.lowercased()
        let saidOK = lower.contains("no errors uploading") || lower.contains("upload succeeded")
        let saidBad = lower.contains("failed to upload") || lower.contains("error itms-")
            || lower.contains("*** error")
        done(.upload, saidOK ? "altool 이 성공을 보고했습니다" : "altool 응답이 애매합니다 — 도착으로 판정합니다")
        begin(.confirm)
        if saidBad || !saidOK {
            // 성공 문구가 없다고 바로 실패로 단정하지 않는다 — ASC 에 빌드가 도착했는지 확인한다.
            // (altool 문구가 바뀌었을 뿐인데 배포를 실패로 처리하면 그것대로 사고다)
            let landed = await confirmOnASC(bundleId: info.bundleId, platform: info.platform, marketingVersion: marketingVersion,
                                            build: newBuild, onLog: onLog)
            if !landed {
                var itms = uploadOutput.split(separator: "\n").map(String.init)
                    .filter { $0.contains("ITMS-") || $0.lowercased().contains("error")
                              || $0.contains("Validation failed") }
                    .prefix(4).joined(separator: "\n")
                // 우리가 잡은 출력은 잘릴 수 있다. 애플이 자기 로그에 남긴 원문이 더 정확하므로
                // 거부 사유를 거기서 한 번 더 읽어 온다 (409 검증 오류는 여기에만 자세히 나온다).
                if let reason = altoolReason() {
                    itms = itms.isEmpty ? reason : "\(itms)\n\(reason)"
                }
                throw DeployError(
                    app: app.name, path: app.path, stage: "업로드",
                    title: saidBad ? "App Store Connect 가 업로드를 거부했습니다"
                                   : "업로드 결과를 확인하지 못했습니다 — App Store Connect 에 빌드가 없습니다",
                    todo: ["아래 `ERROR ITMS-xxxx` · `Validation failed` 가 거부 사유입니다",
                           "빌드번호가 낮다는 말이면([CFBundleVersion] must be higher) [배포] 를 다시 누르세요 — 앱 전체 최고 빌드 +1 로 다시 잡습니다",
                           "App Store Connect ▸ TestFlight 에서 빌드가 정말 없는지 확인하세요",
                           altoolLogHint()],
                    detail: itms.isEmpty ? "altool 출력에 성공/실패 문구가 없었습니다" : itms)
            }
        } else {
            // 성공 문구가 있어도 실제 도착까지 확인해 둔다
            _ = await confirmOnASC(bundleId: info.bundleId, platform: info.platform, marketingVersion: marketingVersion,
                                   build: newBuild, quietMiss: lane == .appstore, onLog: onLog)
        }
        done(.confirm, "v\(marketingVersion) build \(newBuild)")

        // archive 는 다음 배포가 덮어쓴다 — 올라간 빌드의 dSYM 은 여기서 따로 남겨 둔다.
        // 실패해도 배포는 이미 끝난 것이므로 경고만 남긴다.
        DSymArchive.keep(archivePath: archivePath, onLog: onLog)

        onLog("🚀 [\(r.scheme)] 업로드 완료 — v\(marketingVersion) (build \(newBuild))")
        // '업로드 완료' 가 '출시됨' 으로 읽히지 않게, 여기서 끝나는 지점을 분명히 말한다.
        // 빌드 연결·심사 제출은 이 뒤의 칸(Store 쪽)이 이어서 한다.
        if lane == .appstore {
            onLog("ℹ️  업로드까지 끝났습니다. 이어서 애플 처리를 기다렸다가 빌드를 버전에 붙이고 심사에 냅니다.")
        }
        if GitInfo.isRepo(r.path) {
            begin(.tag)
            // 올린 빌드 번호(와 버전)를 **커밋하고 나서** 태그를 단다.
            // 예전엔 번호만 바꿔 두고 커밋하지 않아서, 배포가 끝나면 레포가 늘 더러웠고
            // 다음 배포가 '개발 중' 으로 잠겼다. 태그도 번호를 올리기 전 커밋을 가리켰다.
            commitVersionBump(r, version: marketingVersion, build: newBuild, onLog: onLog)
            let tag = "deploy-\(r.scheme)-\(marketingVersion)-\(newBuild)"
            if GitInfo.tag(r.path, name: tag, message: "deploy-bar: \(marketingVersion) (\(newBuild))") {
                onLog("🏷  태그: \(tag)")
                done(.tag, tag)
            } else {
                skip(.tag, "같은 이름의 태그가 이미 있습니다")
            }
        } else {
            skip(.tag, "git 저장소가 아님")
        }
        // 6) 스크린샷 — **찍지는 않지만, 지금이 다시 찍을 때인지는 배포가 제일 잘 안다.**
        //
        //    이 판단에 필요한 것(무엇이 바뀐 커밋인지, 이번 버전이 뭘 자랑하는지)은
        //    배포하는 이 자리에 다 모여 있다. 사람이 나중에 체크리스트를 펼쳐 보기를
        //    기다리는 대신, 끝나는 김에 붙여넣을 글까지 만들어 둔다.
        let storeStage: StoreStage = { onLog, onStage in
        let shot = await shotStage(app, info: info, lane: lane, replaceShots: replaceShots,
                                   onLog: onLog, onStage: onStage)

        // 7) 첫 출시라면 — **사람만 할 수 있는 일**을 여기서 안내한다.
        //
        //    업로드가 끝났다고 스토어에 나가는 게 아니다. 첫 출시는 연령 등급·인앱결제·
        //    가격·판매 지역·개인정보 라벨이 비어 있으면 제출 버튼이 아예 안 눌리는데,
        //    그걸 웹에 가 보고서야 알게 되면 "올렸는데 왜 아무 일도 안 일어나지" 가 된다.
        //    업데이트 앱에는 말하지 않는다 — 지난 버전 값이 그대로 따라오기 때문이다.
        var humanTodo: [String] = []
        let store = await StorePublish.inspect(app)
        if store.isFirstRelease, !store.human.isEmpty {
            humanTodo = store.human
            onLog("")
            onLog("🙋 첫 출시입니다 — 여기서부터는 사람이 App Store Connect 웹에서 해야 합니다 (\(store.human.count)가지)")
            for (n, item) in store.human.enumerated() { onLog("   \(n + 1)) \(item)") }
            if !store.mine.isEmpty {
                onLog("   · 나머지 \(store.mine.count)가지는 ⋯ ▸ 스토어 페이지 ▸ [스토어에 올리기] 가 합니다")
            }
            onLog("   · 언제든 다시 보려면: DeployBar --todo \(app.name)")
        }

        return Late(shotPrompt: shot?.text, shotReason: shot?.reason,
                    shotsRefused: shot?.refused, humanTodo: humanTodo)
        }

        // 버전은 사용자가 '버전 올리기'를 고를 때만 바뀐다 — 배포 후 자동 증가 없음
        // 뒤에 올릴 플랫폼이 남았으면 스토어 글 · 그림(네트워크뿐, 몇 분)은 부르는 쪽이 나중에 돌린다 —
        // 여기서 돌리면 그동안 다음 플랫폼의 빌드도, 줄 선 다음 앱도 기다린다.
        if holdStoreStage {
            return Result(version: marketingVersion, build: newBuild, later: storeStage)
        }
        return Result(version: marketingVersion, build: newBuild, late: await storeStage(onLog, onStage))
    }

    /// 배포가 바꾼 번호 파일(VERSION_XCCONFIG · project.pbxproj)만 커밋한다. 사람이 하던 다른 변경은 섞지 않는다.
    private static func commitVersionBump(_ r: ResolvedApp, version: String, build: Int,
                                          onLog: @escaping @Sendable (String) -> Void) {
        let dir = URL(fileURLWithPath: r.path)
        var candidates: [String] = []
        if let x = r.versionXcconfig { candidates.append(x) }
        if let proj = ((try? FileManager.default.contentsOfDirectory(atPath: r.path)) ?? []).first(where: { $0.hasSuffix(".xcodeproj") }) {
            candidates.append("\(proj)/project.pbxproj")
        }
        let dirty = Set(GitInfo.dirtyFiles(r.path))
        let files = candidates.filter { dirty.contains($0) }
        guard !files.isEmpty else { return }
        do {
            _ = try Shell.capture("/usr/bin/git", ["add", "--"] + files, cwd: dir)
            _ = try Shell.capture("/usr/bin/git", ["commit", "-m", "chore: \(version) 빌드 \(build) — DeployBar 배포분", "--"] + files, cwd: dir)
            onLog("📌 빌드 번호 변경을 커밋했습니다 (\(files.joined(separator: ", ")))")
        } catch {
            onLog("⚠️  빌드 번호 변경을 커밋하지 못했습니다 — \(error.localizedDescription) · 직접 커밋해야 다음 배포가 잠기지 않습니다")
        }
    }

    // ── 스크린샷 칸 ──────────────────────────────────────────────────
    /// 배포(와 check)가 끝나는 김에 "지금이 다시 찍을 때인가" 를 묻고, 그렇다면 지시문까지 만든다.
    ///
    /// **찍지는 않는다.** 시뮬레이터를 몰고 다니며 화면을 넘기는 건 사람이나 Claude Code 의 일이고,
    /// DeployBar 가 아는 것은 *언제 찍어야 하는지와 무엇을 찍어야 하는지* 다. 그 둘을 글로 넘긴다.
    /// 읽기만 하므로 배포를 실패시키지 않는다 — 여기서 나는 오류로 업로드가 무효가 되면 안 된다.
    ///
    /// replaceShots: 사람이 '이번 배포에서 스크린샷 교체' 를 체크했나.
    ///   false → 빈 칸을 채우고, 레포 그림이 스토어와 다른 칸을 바꾼다 (모든 언어가 준비됐을 때만. 덜 됐으면 옛 그림 유지)
    ///   true  → 모든 언어가 준비됐을 때만 기존 그림을 전부 지우고 올린다. 덜 됐으면 아무것도 안 지운다.
    private static func shotStage(_ app: ManagedApp, info: BuildInfo, lane: Lane, replaceShots: Bool,
                                  onLog: @escaping @Sendable (String) -> Void,
                                  onStage: @escaping StageReport)
        async -> (reason: String?, text: String?, refused: String?)? {
        onStage(.shots, .running, nil)

        // (1) 레포에 그림이 있으면 **그걸로 스토어를 맞춘다.**
        //     예전엔 찍어서 폴더에 두고도 사람이 웹에 하나씩 끌어다 놓아야 했다.
        //     폴더에 있는 것이 이번 버전의 그림이라는 뜻이므로, 배포가 그대로 올린다.
        //     (이미 같은 파일이 올라가 있으면 건너뛴다 — 한 장에 수 MB 라 느리다)
        var uploadedNote: String?
        var refused: String?
        if lane == .check && replaceShots {
            onLog("ℹ️  스크린샷 교체는 check 모드에선 하지 않습니다 — 미리 보려면 `--publish \(app.name) --dry-run`")
        }
        // (0) 문구 — APPSTORE.md 를 스토어에 맞춘다. 그림보다 먼저, 따로.
        //     문구는 원래 애플이 빌드를 처리한 뒤(빌드 연결 단계)에야 올라갔다. 그 사이 최대 한 시간 동안
        //     배포가 새로 만든 언어 페이지(예: 중국어 번체)는 설명·키워드·URL 이 빈 채로 보였고,
        //     처리를 기다리다 멈추면 그대로 남았다. 업로드 직후에 올려 두면 페이지가 먼저 완성된다.
        //     (빌드 연결 단계의 문구 올리기는 그대로 둔다 — 그땐 바뀐 게 없으면 아무 일도 안 한다)
        //     따로 돌리는 이유: 문구 한도 초과 같은 실패가 그림 올리기까지 막으면 안 된다.
        if lane == .appstore, StoreMeta.read(app.path, locales: AppRepo.resolve(app).locales) != nil
            || AppEvent.read(app.path, locales: AppRepo.resolve(app).locales) != nil {
            var o = StorePublish.Options()
            o.screenshots = false; o.previews = false; o.creatives = false; o.ageRating = false; o.attachBuild = false
            o.manualCheck = false; o.createVersion = true
            do {
                let rep = try await StorePublish.run(app, options: o, onLog: onLog)
                if !rep.changed.isEmpty {
                    onLog("✏️  스토어 문구·손쉬운 사용을 APPSTORE.md 로 맞췄습니다")
                    for c in rep.changed { onLog("   · \(c)") }
                }
                for w in rep.warnings { onLog("   ⚠️  \(w)") }
            } catch {
                let msg = (error as? DeployError)?.title ?? error.localizedDescription
                let todo = (error as? DeployError)?.todo ?? []
                onLog("⚠️  스토어 문구 반영 실패 — \(msg) (빌드는 그대로입니다. 고친 뒤 ⋯ ▸ 스토어 페이지 ▸ [스토어에 올리기])")
                for t in todo { onLog("   → \(t)") }
            }
        }
        if lane == .appstore, StorePublish.hasShots(app.path) || replaceShots {
            var o = StorePublish.Options()
            o.text = false; o.ageRating = false; o.attachBuild = false; o.accessibility = false; o.events = false
            o.manualCheck = false; o.createVersion = true
            o.shotMode = replaceShots ? .replaceAll : .fillEmpty
            o.refreshChangedShots = !replaceShots
            do {
                let rep = try await StorePublish.run(app, options: o, onLog: onLog)
                refused = rep.shotsRefused
                let shots = rep.changed.filter { $0.contains("장") }
                if !shots.isEmpty {
                    onLog("🖼  스토어 스크린샷을 레포의 그림으로 맞췄습니다")
                    for c in rep.changed { onLog("   · \(c)") }
                    uploadedNote = shots.joined(separator: " · ")
                } else if !rep.kept.isEmpty {
                    uploadedNote = "이미 같은 그림이 올라가 있습니다"
                }
                for w in rep.warnings { onLog("   ⚠️  \(w)") }
            } catch {
                // 그림 반영이 실패해도 **업로드된 빌드는 그대로다.** 배포를 깨지 않는다.
                let msg = (error as? DeployError)?.title ?? error.localizedDescription
                if replaceShots { refused = "스크린샷 교체 실패 — \(msg)" }
                onLog("⚠️  스크린샷 반영 실패 — \(msg) (⋯ ▸ 스토어 페이지 ▸ [스토어에 올리기] 로 다시 시도할 수 있습니다)")
                uploadedNote = "반영 실패 — \(msg)"
            }
        }
        // 기본 언어는 영어(미국) — 애플은 영어 페이지와 영어 스크린샷이 다 있어야 바꿔 준다. 그래서 문구 · 그림 다음에 본다.
        if lane == .appstore, let id = try? await ASCClient.appId(bundleId: info.bundleId) {
            onLog(await PrimaryLocale.ensureEnglish(appId: id).line)
        }

        // (2) 그러고도 다시 찍어야 하는가 — 그림이 화면보다 오래됐거나, 아직 한 장도 없거나.
        var state: ASCClient.ShotState?
        if let id = try? await ASCClient.appId(bundleId: info.bundleId) {
            state = try? await ASCClient.screenshotState(appId: id, platform: info.platform)
        }
        // 지시문이 이번 배포의 사실(올린 버전·스토어 버전·번들 ID)을 담도록 상태를 꾸려 넘긴다.
        // 이게 없으면 글에 "스토어 미등록" 처럼 틀린 말이 섞인다 — 붙여넣는 쪽은 그걸 믿는다.
        var st = AppStatus(name: app.name, path: app.path, state: .ready)
        st.bundleId = info.bundleId
        st.localVersion = info.marketingVersion
        st.localBuild = info.buildNumber
        st.liveVersion = state?.storeVersion
        let shot = ShotPrompt.forDeploy(app, status: st, storeShots: state?.count)
        // 교체를 체크했는데 못 했으면 그 칸은 '멈춤' 이다 — 지나간 게 아니라 사람이 원한 일을 못 한 것
        if let refused {
            if let shot {
                onLog("📸 \(shot.reason)")
                for line in shot.text.components(separatedBy: "\n") { onLog("   │ \(line)") }
            }
            onStage(.shots, .failed, refused)
            return (shot?.reason, shot?.text, refused)
        }
        guard let shot else {
            if let uploadedNote {
                onStage(.shots, .done, uploadedNote)
            } else {
                onStage(.shots, .skipped, state?.count == nil ? "App Store 쪽 그림을 확인하지 못했습니다"
                                                              : "그림이 이번 화면과 맞습니다")
            }
            return nil
        }
        onLog("")
        onLog("📸 \(shot.reason)")
        onLog("   아래 지시문을 Claude Code 에 붙여넣으면 시뮬레이터로 다시 찍습니다.")
        onLog("   (`--shots \(app.name)` 으로 언제든 다시 꺼낼 수 있고, 찍은 뒤 [스토어에 올리기] 가 올립니다)")
        onLog("")
        for line in shot.text.components(separatedBy: "\n") { onLog("   │ \(line)") }
        onStage(.shots, .done, [uploadedNote, shot.reason].compactMap { $0 }.joined(separator: " · "))
        return (shot.reason, shot.text, nil)
    }

    // ── 업로드 실패의 원문 찾기 ──────────────────────────────────────
    // altool 은 자기 로그를 따로 남긴다. 우리가 파이프로 잡은 몇 줄보다 그쪽이 정확하다 —
    // 2026-09-08 무지개 공방의 409 거부 사유(빌드번호가 이미 올라간 11 보다 낮다)는
    // 그 파일에만 온전히 있었다.
    static func altoolLogHint() -> String {
        let p = RunLog.latestAltoolLog()?.path ?? RunLog.altoolLogDir.path
        return "애플이 남긴 원문 로그: \(p)"
    }

    /// 그 로그에서 거부 사유 줄만 뽑는다 (없으면 nil)
    static func altoolReason() -> String? {
        guard let u = RunLog.latestAltoolLog(),
              let body = try? String(contentsOf: u, encoding: .utf8) else { return nil }
        let lines = body.split(separator: "\n").map(String.init)
            .filter { $0.contains("Validation failed") || $0.contains("ITMS-")
                      || $0.contains("UPLOAD FAILED") }
            .map { line -> String in
                // "2026-09-08 23:06:49.094 ERROR: [altool.10527EC70] 본문" → 본문만
                guard let r = line.range(of: "] ") else { return line }
                return String(line[r.upperBound...])
            }
        // 같은 문장이 NSUnderlyingError 로 한 번 더 나온다 — 중복은 걷어낸다
        var seen = Set<String>()
        let uniq = lines.filter { seen.insert($0).inserted }
        return uniq.isEmpty ? nil : uniq.prefix(3).joined(separator: "\n")
    }

    // 빌드번호를 지정한 값으로 설정 (VERSION_XCCONFIG 우선, 없으면 agvtool)
    private static func setBuild(_ r: ResolvedApp, to target: Int, onLog: @escaping @Sendable (String) -> Void) async throws {
        if let xc = r.versionXcconfig {
            let file = URL(fileURLWithPath: r.path).appendingPathComponent(xc)
            guard let content = try? String(contentsOf: file, encoding: .utf8) else {
                throw DeployError(app: r.name, path: r.path, stage: "빌드번호 설정",
                                  title: "VERSION_XCCONFIG 파일이 없습니다",
                                  todo: ["deploy.env 의 VERSION_XCCONFIG 경로가 실제 파일과 다릅니다",
                                         "[자동 설정] 이 실제 위치를 찾아 고쳐 줍니다"],
                                  detail: file.path, fix: .configure)
            }
            let lines = content.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            var found = false
            let updated = lines.map { line -> String in
                if line.range(of: #"^\s*CURRENT_PROJECT_VERSION\s*="#, options: .regularExpression) != nil {
                    found = true
                    return "CURRENT_PROJECT_VERSION = \(target)"
                }
                return line
            }
            guard found else {
                throw DeployError(app: r.name, path: r.path, stage: "빌드번호 설정",
                                  title: "\(xc) 에 CURRENT_PROJECT_VERSION 줄이 없습니다",
                                  todo: ["그 파일에 `CURRENT_PROJECT_VERSION = 1` 한 줄을 추가하세요",
                                         "MARKETING_VERSION 도 같은 파일에 두면 버전 관리가 한곳으로 모입니다"],
                                  detail: file.path)
            }
            try updated.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
            onLog("🔢 \(xc): CURRENT_PROJECT_VERSION = \(target)")
        } else if r.projFlag == "-project" {
            // xcconfig 가 없는 앱: project.pbxproj 의 CURRENT_PROJECT_VERSION 을 직접 설정
            // (agvtool 은 VERSIONING_SYSTEM=apple-generic 이 아니면 동작하지 않음)
            let pbxproj = URL(fileURLWithPath: r.projContainer).appendingPathComponent("project.pbxproj")
            guard let content = try? String(contentsOf: pbxproj, encoding: .utf8) else {
                throw err("project.pbxproj 를 읽지 못함: \(r.projContainer)")
            }
            guard content.range(of: #"CURRENT_PROJECT_VERSION = [^;]+;"#, options: .regularExpression) != nil else {
                throw err("project.pbxproj 에서 CURRENT_PROJECT_VERSION 을 찾지 못함. VERSION_XCCONFIG 설정을 권장합니다.")
            }
            let updated = content.replacingOccurrences(
                of: #"CURRENT_PROJECT_VERSION = [^;]+;"#,
                with: "CURRENT_PROJECT_VERSION = \(target);",
                options: .regularExpression)
            try updated.write(to: pbxproj, atomically: true, encoding: .utf8)
            onLog("🔢 project.pbxproj: CURRENT_PROJECT_VERSION = \(target)")
        } else {
            try await Shell.run("/usr/bin/xcrun", ["agvtool", "new-version", "-all", "\(target)"],
                                cwd: URL(fileURLWithPath: r.path), onLog: onLog)
        }
    }

    /// nil = 아직 안 나간 번호가 있으면 그대로, .next = 그 번호를 두고 새 번호로.
    enum VersionBump { case next }

    // ── 버전 = 연도.주.회차 (Photoroom 방식) ─────────────────────────────
    // 2026.48.1 = 2026년 48째 주(ISO 주)에 처음 연 번호. 같은 주에 한 번 더 나가면 2026.48.2.
    // 번호는 처음 열릴 때(스토어에 준비 · 레포에 적힘 · 릴리즈노트 맨 위) 정해지고 나갈 때까지 그대로다 —
    // 주가 바뀌었다고 번호를 바꾸면 써 둔 릴리즈노트 절과 어긋난다.
    // Apple 은 숫자 세 자리만 받으므로 0 을 채우지 않는다(2026.5.1). 예전 번호(4.1.4)보다 늘 크다.

    /// 연도로 시작하는 번호인가 (옛 1.2.3 번호와 가른다).
    static func isWeekly(_ v: String) -> Bool { (Int(v.split(separator: ".").first ?? "") ?? 0) >= 2000 }

    /// base 보다 큰 첫 번호 — 이번 주 .1, 이번 주 번호가 이미 쓰였으면 그 회차 + 1.
    static func nextVersion(after base: String?, now: Date = .now) -> String {
        let cal = Calendar(identifier: .iso8601)
        let week = "\(cal.component(.yearForWeekOfYear, from: now)).\(cal.component(.weekOfYear, from: now)).1"
        guard let base, Status.cmpVer(base, week) >= 0 else { return week }
        let p = base.split(separator: ".").map { Int($0) ?? 0 } + [0, 0, 0]
        return "\(p[0]).\(p[1]).\(p[2] + 1)"
    }

    /// 번호 규칙만 — 스토어에 묻거나 쓰지 않는다 (`--selftest-version` 이 이걸 검증한다).
    /// editable: 스토어에 준비 중인(아직 안 낸) 버전, closed: 이미 나갔거나 애플 손에 있는 가장 높은 번호,
    /// notes: 레포 RELEASE_NOTES.md 맨 위 `## ` 절의 번호.
    static func planVersion(local: String, bump: VersionBump?, editable: String?, notes: String? = nil,
                            closed: String?, now: Date = .now) -> (version: String, reason: String?) {
        let cmp = Status.cmpVer
        let higher = { (a: String, b: String) in cmp(a, b) < 0 }
        let open = [editable, local, notes].compactMap { $0 }
            .filter { v in isWeekly(v) && closed.map { cmp(v, $0) > 0 } ?? true }
            .max(by: higher)
        if bump == nil, let open {
            return (open, open == local ? nil : "🔗 아직 안 나간 v\(open) 로 냅니다 (로컬 \(local))")
        }
        let base = [closed, bump == nil ? nil : open].compactMap { $0 }.max(by: higher)
        let v = nextVersion(after: base, now: now)
        return (v, v == local ? nil : "🗓️  새 번호 v\(v) — 연도.주.회차 (로컬 \(local)\(closed.map { " · 나감 \($0)" } ?? ""))")
    }

    /// 이번 빌드의 마케팅 버전을 **스토어를 보고** 정한다.
    ///
    /// 번호를 맞추는 건 사람이 기억할 일이 아니다. 규칙은 planVersion (연도.주.회차):
    ///  - 아직 안 나간 날짜 번호(스토어 준비 · 레포 · 릴리즈노트 맨 위)가 있으면 그 번호.
    ///  - 없으면 새 번호 — 이번 주 .1, 이번 주에 이미 나갔으면 회차 + 1.
    ///    닫힌 번호로는 애플이 업로드를 받지 않는다.
    ///  - appstore 배포면 스토어 쪽도 이 번호에 맞춘다: 준비된 버전이 있으면 번호를 바꾸고
    ///    (거기 써 둔 글은 따라온다), 없으면 만든다. 그래야 업로드 뒤에 빌드를 붙일 자리가 있다.
    ///
    /// 스토어에 못 물어보면 예전처럼 로컬 기준으로 간다 — 조회 실패로 배포를 막지 않는다.
    private static func resolveVersion(local: String, bump: VersionBump?, notes: String?, bundleId: String,
                                       platform: Platform, createOnStore: Bool,
                                       onLog: @escaping @Sendable (String) -> Void) async -> String {
        let cmp = Status.cmpVer
        guard let appId = try? await ASCClient.appId(bundleId: bundleId),
              let versions = try? await ASCClient.appStoreVersions(appId: appId, platform: platform) else {
            let v = planVersion(local: local, bump: bump, editable: nil, notes: notes, closed: nil).version
            onLog("⚠️  스토어 버전을 확인하지 못해 로컬 기준으로 정합니다 — v\(v)")
            return v
        }
        let editable = versions.first { ReleaseNotes.editableStates.contains($0.state) }
        // 이미 나갔거나 애플 손에 있는 번호 중 가장 높은 것. 이 번호 이하로는 올릴 수 없다.
        let closed = versions.filter { !ReleaseNotes.editableStates.contains($0.state) }
            .map(\.versionString).max { cmp($0, $1) < 0 }

        let plan = planVersion(local: local, bump: bump, editable: editable?.versionString, notes: notes, closed: closed)
        let target = plan.version
        if let why = plan.reason { onLog(why) }

        guard createOnStore else { return target }
        if let e = editable {
            if e.versionString != target {
                do {
                    try await ASCClient.updateVersionString(versionId: e.id, to: target)
                    onLog("🔗 스토어의 준비 중인 버전 번호를 v\(e.versionString) → v\(target) 로 바꿨습니다 (써 둔 글은 그대로)")
                } catch {
                    onLog("⚠️  스토어 버전 번호를 v\(target) 로 바꾸지 못했습니다 — \(error.localizedDescription) · 빌드 연결에서 다시 확인합니다")
                }
            }
        } else {
            do {
                _ = try await ASCClient.createVersion(appId: appId, versionString: target, platform: platform)
                onLog("🆕 스토어에 v\(target) 버전을 만들었습니다")
            } catch {
                onLog("⚠️  스토어에 v\(target) 버전을 만들지 못했습니다 — \(error.localizedDescription) · 빌드 연결에서 다시 시도합니다")
            }
        }
        return target
    }

    // 수동 버전 설정 진입점 (UI 에서 호출)
    @discardableResult
    static func applyMarketingVersion(_ app: ManagedApp, to version: String) -> String {
        let r = AppRepo.resolve(app)
        var msg = ""
        setMarketingVersion(r, to: version) { msg = $0 }
        return msg
    }

    // MARKETING_VERSION 을 지정 값으로 설정 (xcconfig 에 있으면 거기, 없으면 pbxproj)
    private static func setMarketingVersion(_ r: ResolvedApp, to version: String, onLog: @escaping @Sendable (String) -> Void) {
        // 1) VERSION_XCCONFIG 에 MARKETING_VERSION 이 있으면 거기서
        if let xc = r.versionXcconfig {
            let file = URL(fileURLWithPath: r.path).appendingPathComponent(xc)
            if let content = try? String(contentsOf: file, encoding: .utf8) {
                let lines = content.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
                var found = false
                let updated = lines.map { line -> String in
                    if line.range(of: #"^\s*MARKETING_VERSION\s*="#, options: .regularExpression) != nil {
                        found = true
                        return "MARKETING_VERSION = \(version)"
                    }
                    return line
                }
                if found {
                    try? updated.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
                    onLog("📈 \(xc): MARKETING_VERSION = \(version)")
                    return
                }
            }
        }
        // 2) project.pbxproj
        if r.projFlag == "-project" {
            let pbxproj = URL(fileURLWithPath: r.projContainer).appendingPathComponent("project.pbxproj")
            if let content = try? String(contentsOf: pbxproj, encoding: .utf8),
               content.range(of: #"MARKETING_VERSION = [^;]+;"#, options: .regularExpression) != nil {
                let updated = content.replacingOccurrences(
                    of: #"MARKETING_VERSION = [^;]+;"#,
                    with: "MARKETING_VERSION = \(version);",
                    options: .regularExpression)
                try? updated.write(to: pbxproj, atomically: true, encoding: .utf8)
                onLog("📈 project.pbxproj: MARKETING_VERSION = \(version)")
                return
            }
        }
        onLog("⚠️ MARKETING_VERSION 을 찾지 못해 버전 자동 증가를 건너뜀")
    }

    /// xcodebuild 가 계정 대신 App Store Connect API 키로 서명 자산을 받게 하는 인자. 키가 없으면 비어 있다.
    static func signingAuthArgs() -> [String] {
        let asc = Config.asc
        guard !asc.keyId.isEmpty, !asc.issuer.isEmpty,
              FileManager.default.fileExists(atPath: asc.keyPath.path) else { return [] }
        return ["-authenticationKeyPath", asc.keyPath.path,
                "-authenticationKeyID", asc.keyId,
                "-authenticationKeyIssuerID", asc.issuer]
    }

    private static func writeExportOptions(_ dir: URL, team: String?) throws -> URL {
        let teamLine = team.map { "\n  <key>teamID</key><string>\($0)</string>" } ?? ""
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
          <key>method</key><string>app-store-connect</string>
          <key>destination</key><string>export</string>
          <key>signingStyle</key><string>automatic</string>\(teamLine)
          <key>uploadSymbols</key><true/>
          <key>stripSwiftSymbols</key><true/>
          <key>manageAppVersionAndBuildNumber</key><false/>
        </dict></plist>
        """
        let url = dir.appendingPathComponent("ExportOptions.plist")
        try plist.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private static func err(_ msg: String) -> NSError {
        NSError(domain: "DeployBar", code: 10, userInfo: [NSLocalizedDescriptionKey: msg])
    }
}

// 올린 빌드마다 dSYM 을 남긴다.
//
// 왜 필요한가: archive 는 `build/deploy-console/<scheme>.xcarchive` 한 자리에 만들어져
// 배포할 때마다 덮어써진다. 그래서 MetricKit 크래시 보고가 지난 빌드(예: 골드위크 2.1.5,
// 2.2.0 build 3)에서 오면 그 빌드의 dSYM 이 이미 없어 주소를 함수 이름으로 바꿀 수 없었다.
// 이제 업로드가 확인된 빌드는 버전·빌드별 폴더에 dSYM 을 복사해 두고, 지우지 않는다.
//
//   ~/Library/Application Support/DeployBar/dSYMs/<번들 ID>/<버전>(<빌드>)/
//       <앱>.app.dSYM …     archive 의 dSYMs/ 그대로
//       uuids.txt           dwarfdump --uuid 결과 — 크래시 보고의 UUID 를 grep -r 로 찾는다
enum DSymArchive {
    /// ~/Library/Application Support/DeployBar/dSYMs
    static var root: URL { Config.supportDir.appendingPathComponent("dSYMs", isDirectory: true) }

    struct Stored {
        var bundleId: String
        var label: String        // "2.2.0(3)"
        var dir: URL
        var uuids: [String]      // uuids.txt 의 줄 그대로
    }

    /// archive 의 dSYM 을 보관소로 복사한다. 실패는 경고로만 남긴다 — 배포를 실패시키지 않는다.
    static func keep(archivePath: String, onLog: (String) -> Void) {
        let fm = FileManager.default
        let archive = URL(fileURLWithPath: archivePath)
        let src = archive.appendingPathComponent("dSYMs", isDirectory: true)
        let plist = archive.appendingPathComponent("Info.plist")
        guard let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let props = info["ApplicationProperties"] as? [String: Any],
              let bundleId = props["CFBundleIdentifier"] as? String,
              let version = props["CFBundleShortVersionString"] as? String,
              let build = props["CFBundleVersion"] as? String else {
            onLog("⚠️  dSYM 보관 건너뜀 — archive 의 Info.plist 에서 번들 ID·버전·빌드를 읽지 못했습니다 (\(plist.path))")
            return
        }
        let dsyms = ((try? fm.contentsOfDirectory(atPath: src.path)) ?? []).filter { $0.hasSuffix(".dSYM") }
        guard !dsyms.isEmpty else {
            onLog("⚠️  dSYM 보관 건너뜀 — archive 에 dSYM 이 없습니다 (Release 의 DEBUG_INFORMATION_FORMAT 이 dwarf-with-dsym 인지 확인하세요)")
            return
        }
        let dest = root.appendingPathComponent(bundleId, isDirectory: true)
            .appendingPathComponent("\(version)(\(build))", isDirectory: true)
        // 같은 버전·빌드는 애플이 두 번 받지 않으므로, 이미 있으면 그때 올린 것이다 — 덮어쓰지 않는다.
        if fm.fileExists(atPath: dest.path) {
            onLog("🗃  dSYM 이미 보관됨 — \(dest.path)")
            return
        }
        // 반쯤 복사된 폴더가 '보관됨' 으로 읽히지 않게, 옆 자리에 다 만든 뒤 이름을 바꾼다.
        let partial = dest.deletingLastPathComponent()
            .appendingPathComponent(".\(dest.lastPathComponent).partial", isDirectory: true)
        do {
            try? fm.removeItem(at: partial)
            try fm.createDirectory(at: partial, withIntermediateDirectories: true)
            for name in dsyms {
                try fm.copyItem(at: src.appendingPathComponent(name), to: partial.appendingPathComponent(name))
            }
            // 복사본을 대상으로 돌려야 uuids.txt 의 경로가 보관소를 가리킨다 — 이름 바꾼 뒤 경로로 고쳐 적는다.
            var lines: [String] = []
            for name in dsyms.sorted() {
                let out = Shell.outcome("/usr/bin/dwarfdump", ["--uuid", partial.appendingPathComponent(name).path],
                                        timeout: 60)
                if !out.ok { onLog("⚠️  dwarfdump --uuid 실패 (\(name)): \(out.reason)") }
                lines += out.output.split(separator: "\n").map(String.init)
                    .filter { $0.hasPrefix("UUID:") }
                    .map { $0.replacingOccurrences(of: partial.path, with: dest.path) }
            }
            try (lines.joined(separator: "\n") + "\n")
                .write(to: partial.appendingPathComponent("uuids.txt"), atomically: true, encoding: .utf8)
            try fm.moveItem(at: partial, to: dest)
            onLog("🗃  dSYM 보관 — \(version)(\(build)) · \(dsyms.count)개 · UUID \(lines.count)개 → \(dest.path)")
        } catch {
            try? fm.removeItem(at: partial)
            onLog("⚠️  dSYM 보관 실패 (배포는 그대로 성공): \(error.localizedDescription)")
        }
    }

    /// 번들 ID 하나의 보관된 빌드들 (오래된 것부터). 읽기만 한다.
    static func list(bundleId: String) -> [Stored] {
        let dir = root.appendingPathComponent(bundleId, isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.filter { !$0.hasPrefix(".") }
            .sorted { $0.compare($1, options: .numeric) == .orderedAscending }
            .map { name in
                let d = dir.appendingPathComponent(name, isDirectory: true)
                let text = (try? String(contentsOf: d.appendingPathComponent("uuids.txt"), encoding: .utf8)) ?? ""
                return Stored(bundleId: bundleId, label: name, dir: d,
                              uuids: text.split(separator: "\n").map(String.init))
            }
    }

    /// 보관소에 있는 번들 ID 전부
    static func bundleIds() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [])
            .filter { !$0.hasPrefix(".") }.sorted()
    }

    /// 크래시 보고의 UUID 와 맞는 줄. 대시·대소문자는 가리지 않는다.
    static func match(_ uuid: String, in builds: [Stored]) -> [(Stored, String)] {
        let want = normalize(uuid)
        return builds.flatMap { b in
            b.uuids.filter { line in
                line.split(separator: " ").dropFirst().first.map { normalize(String($0)) == want } ?? false
            }.map { (b, $0) }
        }
    }

    static func normalize(_ s: String) -> String {
        s.uppercased().filter { $0.isHexDigit }
    }

    /// 인자가 UUID 처럼 생겼나 (16진수 32자, 대시는 있어도 없어도)
    static func looksLikeUUID(_ s: String) -> Bool {
        let n = normalize(s)
        return n.count == 32 && s.allSatisfy { $0.isHexDigit || $0 == "-" }
    }
}
