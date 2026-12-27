import Foundation

// 앱스토어 스크린샷·미리보기 영상을 다시 만들 때 붙여넣을 지시문을 만든다.
//
// 왜 앱이 이 글을 쓰나: 시뮬레이터를 켜고 찍는 일 자체는 Claude Code 가 한다.
// 못 하는 건 **무엇을 다시 찍어야 하는지 아는 것**이다 —
// 지금 걸려 있는 그림이 언제 찍혔는지, 그 뒤로 어느 화면 파일이 바뀌었는지,
// 이번 버전이 스토어에서 뭘 자랑한다고 써 뒀는지는 DeployBar 만 알고 있다.
// 그걸 매번 손으로 옮겨 적지 않게 한 번에 적어 준다.
//
// ⚠️ 여기서 AI 를 부르지 않는다. 글만 만들고 실제 작업은 사람이 붙여넣은 세션이 한다
//    (릴리즈노트 번역과 달리 API 키가 필요 없는 이유).
enum ShotPrompt {

    enum Kind: String {
        case shots      // 기본 캡처 + 마케팅 합성
        case video      // 앱 미리보기 영상
        case creative   // 제품 페이지 헤더 · 검색 결과 (iOS·iPadOS 27)
        var label: String {
            switch self { case .shots: return "스크린샷"; case .video: return "미리보기 영상"; case .creative: return "헤더·검색 결과" }
        }
    }

    // ── 지금이 다시 찍을 때인가 ──────────────────────────────────────
    // 체크리스트가 "가끔 있는 그때" 를 스스로 말하려면 이 판단이 필요하다.
    //
    // ⚠️ 그림 폴더가 없는 앱에는 **아무 말도 하지 않는다.** 이 워크플로를 쓰지 않는
    //    앱에까지 "스크린샷이 없습니다" 를 띄우면, 사람이 고칠 생각이 없는 경고가
    //    34개 카드에 영원히 붙는다 — 그런 경고는 체크리스트 전체의 신뢰를 깎는다.
    struct Staleness {
        var rel: String          // "docs/screenshots"
        var takenAt: Date
        var shots: Int
        var commits: Int
        var screens: [String]    // 그림을 찍은 뒤 손댄 화면 파일
        /// 화면이 바뀐 뒤로 그림이 그대로다 = 다시 찍을 때
        var isStale: Bool { !screens.isEmpty }
    }

    static func staleness(_ root: String) -> Staleness? {
        let a = scan(root)
        guard a.dir != nil, !a.files.isEmpty, let taken = a.newest,
              GitInfo.isRepo(root) else { return nil }
        let c = changes(root, since: taken)
        return Staleness(rel: a.rel, takenAt: taken, shots: a.imageCount,
                         commits: c.commits.count, screens: c.screens)
    }

    // ── 배포가 끝났을 때 ──────────────────────────────────────────────
    /// "지금이 다시 찍을 때인가" 를 배포 끝에서 한 번 더 묻는다.
    ///
    /// 체크리스트도 같은 걸 말하지만, **사람이 가장 확실히 보는 순간은 배포 직후**다.
    /// 그때 지시문까지 손에 쥐어 주면 "다음에 찍어야지" 가 다음 버전으로 밀리지 않는다.
    /// 찍는 것은 여전히 붙여넣은 세션(Claude Code)이 한다 — 여기서는 글만 만든다.
    ///
    /// - storeShots: App Store 에 지금 걸려 있는 그림 수 (nil = 못 물어봄).
    ///   레포에 그림 폴더가 아예 없는 앱은 평소엔 조용히 두지만,
    ///   **스토어에도 한 장이 없으면** 그건 심사 제출을 막는 진짜 문제라 말해 준다.
    static func forDeploy(_ app: ManagedApp, status: AppStatus? = nil,
                          storeShots: Int? = nil) -> (reason: String, text: String)? {
        if let s = staleness(app.path), s.isStale {
            let head = s.screens.prefix(3).joined(separator: ", ")
            return ("스크린샷이 화면 변화보다 오래됐습니다 — 커밋 \(s.commits)개에서 화면 파일이 바뀌었습니다 (\(head))",
                    text(for: app, status: status, kind: .shots))
        }
        if storeShots == 0 {
            return ("App Store 에 그림이 한 장도 없습니다 — 이대로는 심사 제출이 안 됩니다",
                    text(for: app, status: status, kind: .shots))
        }
        return nil
    }

    // ── 만들기 ────────────────────────────────────────────────────────
    static func text(for app: ManagedApp, status: AppStatus? = nil, kind: Kind = .shots) -> String {
        let r = AppRepo.resolve(app)
        let info = try? AppRepo.buildSettings(r)
        let platform = info?.platform ?? .iOS
        // 아이패드 전용 앱엔 아이폰 그림이 필요 없다 — 시뮬레이터·제출 규격을 아이패드로 잡는다
        let padOnly = DeployPrep.padOnly(r, info: info)
        let version = status?.localVersion ?? info?.marketingVersion ?? ""
        let assets = scan(app.path)
        let locales = r.locales

        var s = "\(app.path) 의 App Store \(kind.label)\(kind == .creative ? "를" : "을") v\(version.isEmpty ? "?" : version) 에 맞게 다시 만들어줘.\n"
        s += "appstore-assets 스킬이 있으면 먼저 읽고 그 순서를 따라라. 아래는 DeployBar 가 이 앱에 대해 알고 있는 사실이다.\n"

        // ── 앱 ────────────────────────────────────────────────────────
        s += "\n## 앱\n"
        s += "- \(app.name) · \(platform.rawValue)\n"
        if r.exists {
            s += "- 프로젝트: `\(r.projFlag) \((r.projContainer as NSString).lastPathComponent)` · scheme `\(r.scheme)`\n"
        }
        if let b = info?.bundleId { s += "- 번들 ID: \(b)\n" }
        let live = status?.liveVersion.map { "v\($0)" } ?? "미등록"
        s += "- 버전: 올릴 v\(version.isEmpty ? "?" : version)(\(status?.localBuild ?? info?.buildNumber ?? "?")) · 스토어 \(live)\n"
        if !locales.isEmpty {
            s += "- 스토어 언어: \(Locales.sorted(locales).joined(separator: ", "))"
            // 그림도 영상도 언어별로 올릴 수 있다. 영상은 언어마다 자막이 달라야 다른 나라 검색에서 읽힌다
            switch kind {
            case .shots: s += ", 그림도 언어별로 올릴 수 있다. 한국어부터 찍고, 나머지는 시간이 남을 때.\n"
            case .video: s += ", 영상도 언어별 폴더에 두면 언어별로 올라간다. 한국어부터 만들고 확인받은 뒤 넓힌다.\n"
            case .creative: s += ", 헤더·검색 결과는 글이 들어가므로 **모든 언어**를 만든다. 한국어부터 만들고 확인받은 뒤 넓힌다.\n"
            }
        }
        if platform == .iOS, let sim = simulator(pad: padOnly) {
            s += "- 시뮬레이터: \(sim)\n"
        }

        // ── 지금 있는 그림 ────────────────────────────────────────────
        s += "\n## 지금 걸려 있는 것\n"
        if let dir = assets.dir {
            let rel = relative(dir, to: app.path)
            s += "\(rel)/\(assets.newest.map { " · 마지막 갱신 \(dateLabel($0))" } ?? "")\n"
            for a in assets.files { s += "  \(a.line)\n" }
            for g in assets.groups { s += "  \(g.name)/ — \(g.count)개\n" }
        } else {
            s += "없다. `docs/screenshots/` 에 새로 만들어라 (01-, 02- … 번호 접두사).\n"
        }
        if let m = assets.script {
            s += "합성 스크립트: \(relative(m.path, to: app.path))"
            s += m.size.map { " (출력 \($0))" } ?? ""
            s += " — 원본만 다시 찍고 이 스크립트를 다시 돌리면 된다.\n"
            if let size = m.size, size != Spec.submit {
                s += "⚠️ 제출 규격은 \(Spec.submit) 이다. 스크립트의 `W, H` 를 그 값으로 고치고 렌더링해라.\n"
            }
        } else if platform == .iOS {
            s += "합성 스크립트 없음 — appstore-assets 스킬의 `scripts/make_marketing_screenshots.py` 를"
            s += " 이 레포 `scripts/` 로 복사해서 쓰고, 다음 릴리즈에 재활용하도록 커밋해라.\n"
        }

        // ── 그 뒤로 바뀐 것 ──────────────────────────────────────────
        // 이 절이 이 글의 핵심이다. "다시 찍어야 하나" 는 여기서만 답이 나온다.
        if let since = assets.newest, GitInfo.isRepo(app.path) {
            let changed = changes(app.path, since: since)
            s += "\n## 그림을 찍은 뒤 바뀐 것 — 어느 화면을 다시 찍을지의 근거\n"
            if changed.commits.isEmpty && changed.screens.isEmpty {
                s += "없다. 화면이 그대로면 다시 찍을 필요도 없다 — 규격·문구만 확인하고 끝내라.\n"
            } else {
                s += "- 커밋 \(changed.commits.count)개 (\(dayOnly(since)) 이후)\n"
                if !changed.screens.isEmpty {
                    s += "- 손댄 화면 파일: \(changed.screens.joined(separator: ", "))\n"
                }
                for c in changed.commits.prefix(12) { s += "  · \(c)\n" }
                if changed.commits.count > 12 { s += "  · … 외 \(changed.commits.count - 12)개\n" }
            }
        }

        // ── 이번 버전이 자랑하는 것 ──────────────────────────────────
        if !version.isEmpty, let notes = RepoNotes.read(app.path, version: version, locales: locales) {
            let ko = notes.texts.first(where: { Locales.isKorean($0.key) })?.value
                ?? notes.texts.sorted(by: { $0.key < $1.key }).first?.value ?? ""
            if !ko.isEmpty {
                s += "\n## 이번 버전이 스토어에서 자랑하는 것 (\(notes.source))\n"
                for line in ko.split(separator: "\n") { s += "\(line)\n" }
                s += "\n헤드라인은 여기서 뽑아라 — 기능 이름이 아니라 사용자가 얻는 것으로.\n"
            }
        }

        // 헤더·검색 결과는 찍는 일이 아니라 **합성**이다. 저장 자리·지킬 것이 스크린샷과 달라 따로 쓴다
        if kind == .creative { return s + creativeBody(app, locales: locales) }

        // ── 할 일 ────────────────────────────────────────────────────
        s += "\n## 할 일\n"
        s += kind == .shots ? shotsSteps(assets, platform: platform, padOnly: padOnly)
                            : videoSteps(assets, platform: platform)

        // ── 규격 ─────────────────────────────────────────────────────
        s += "\n## 규격\n"
        s += platform == .macOS ? Spec.mac : platform == .tvOS ? Spec.tv : (kind == .shots ? (padOnly ? Spec.padOnlyShots : Spec.iosShots) : Spec.iosVideo)
        if platform == .iOS { s += Spec.creative }

        // ── 어디에 저장하나 ──────────────────────────────────────────
        // 이 절이 이 글에서 제일 중요하다. **DeployBar 가 배포할 때 이 폴더를 그대로 올리므로**,
        // 다른 곳에 두면 찍어 놓고도 스토어에는 아무 일도 일어나지 않는다.
        let base = StorePublish.canonicalShotDir
        s += "\n## 어디에 저장하나 — 이 경로가 곧 배포다\n"
        s += "```\n"
        if locales.count > 1 {
            let first = Locales.sorted(locales).first ?? "ko"
            s += "\(base)/marketing/\(first)/01-….png   ← 제출본. 언어별로 다르게 만들 때\n"
            s += "\(base)/marketing/01-….png        ← 제출본. 한 벌로 모든 언어에 쓸 때\n"
        } else {
            s += "\(base)/marketing/01-….png        ← 제출본 (스토어에 올라가는 그림)\n"
        }
        s += "\(base)/raw/01-….png              ← 원본 캡처. 올라가지 않는다\n"
        s += "```\n"
        s += "- **제출본은 `marketing/` 에 둬라.** 배포가 그 폴더를 스토어에 그대로 올린다.\n"
        s += "  원본과 제출본이 한 폴더에 섞여 있으면 **제출본 쪽이 이긴다** — 그래서 둘을 나눠 둬야 한다.\n"
        s += "  (이미 `appstore-65/` 같은 폴더를 쓰는 앱이면 그 이름을 그대로 유지해라. 이름은 달라도 같은 자리다)\n"
        s += "- **파일 이름 순서가 스토어에 보이는 순서다.** `01-`, `02-` … 접두사를 꼭 붙여라.\n"
        s += "- **규격이 아닌 크기는 DeployBar 가 건너뛴다.** 아래 규격표의 크기로 저장해라 —\n"
        s += "  올릴 때 픽셀로 기기를 판별하므로 파일 이름으로는 못 구한다.\n"
        s += "- 다 만든 뒤 `DeployBar --shotplan \(app.name)` 으로 무엇이 어느 자리에 올라갈지 확인해라.\n"

        // ── 지켜야 할 것 ─────────────────────────────────────────────
        s += """

        ## 지켜야 할 것
        - 빌드해서 올리지 마. 배포는 DeployBar 가 한다 — 너는 시뮬레이터로 찍기만 해라.
        - **스토어에 올리는 건 DeployBar 가 한다.** 다음 배포 때 위 폴더의 그림으로 스토어를 맞춘다
          (지금 당장 올리려면 사람이 `⋯ ▸ 스토어 페이지 ▸ [스토어에 올리기]` 를 누르면 된다).
          너는 규격에 맞는 파일을 그 폴더에 놓고, 무엇을 몇 장 찍었는지 알려주면 된다.
        - 원본 캡처와 최종 제출본을 같은 폴더에 섞지 마라. 다음 릴리즈에 원본만 다시 찍게.
        - 찍다가 UI 버그(잘림·번역 누락·오타)를 보면 **고치지 말고 목록으로 알려줘.** 지금 목적은 에셋이다.
        - 빈 화면(empty state)은 찍지 마라. 데이터를 먼저 만들어 넣고 찍어라.
        - 각 장을 저장한 뒤 Read 로 열어 잘림·팝업·오타를 직접 확인해라. 안 본 그림은 만든 게 아니다.
        - 다 끝나면 커밋까지 해줘. 커밋되지 않은 변경이 남으면 배포가 막힌다.
        """
        return s
    }

    // ── 단계 ─────────────────────────────────────────────────────────
    private static func shotsSteps(_ a: Assets, platform: Platform, padOnly: Bool) -> String {
        if platform == .tvOS {
            return """
            1. `xcrun simctl list devices available` 에서 Apple TV 를 골라 부팅한다 (`at 1080p` 기기면 크기를 바꿀 필요가 없다).
            2. `-destination 'platform=tvOS Simulator,id=<UDID>'` 로 빌드해 설치·실행하고, 권한 팝업을 먼저 닫는다.
            3. 화면마다 `xcrun simctl io <UDID> screenshot <파일>` 로 저장한다. 주요 화면 3~5장.
               4K 기기로 찍었으면 `sips -z 1080 1920 <파일>` 로 줄인다.
            4. 각 장을 Read 로 열어 글자가 화면 가장자리에 잘리지 않았는지 확인한다.

            """
        }
        if platform == .visionOS {
            return """
            1. `xcrun simctl list devices available` 에서 Apple Vision Pro 를 골라 부팅한다.
            2. `-destination 'platform=visionOS Simulator,id=<UDID>'` 로 빌드해 설치·실행하고, 온보딩·권한 팝업을 먼저 닫는다.
            3. 화면마다 `xcrun simctl io <UDID> screenshot <파일>` 로 저장한다 — 시뮬레이터가 뱉는 3840×2160 이 그대로 제출 규격이다.
               창이 방 안에 떠 있는 모습 그대로 찍는다 (목업·합성 없음). 주요 화면 3~5장.
            4. 각 장을 Read 로 열어 창이 잘리거나 시스템 창이 덮이지 않았는지 확인한다.

            """
        }
        if platform == .macOS {
            return """
            1. 앱을 Release 로 빌드해 실행하고, 창 크기를 규격 비율(16:10)에 맞춘다.
            2. `screencapture -l $(...windowid...) -o 01-main.png` 로 창만 찍는다 (그림자 없이).
            3. 배경·헤드라인을 붙일 거면 HTML/CSS → 헤드리스 Chrome 렌더링으로 합성한다.
            4. 각 장을 Read 로 열어 확인한다.

            """
        }
        var s = """
        1. `xcrun simctl list devices available` 에서 \(padOnly ? "13인치 아이패드(iPad Pro 13-inch 등)" : "6.9인치급(iPhone 17 Pro Max 등)")을 골라 부팅한다.
        2. Release 로 빌드해 설치·실행하고, 온보딩·권한 팝업·코치마크를 먼저 닫아 화면을 깨끗하게 만든다.
        3. 화면마다 `xcrun simctl io <UDID> screenshot <파일>` 로 **풀해상도**로 저장한다
           (MCP 스크린샷은 확인용이지 저장용이 아니다). 주요 화면 4~6장: 메인 · 핵심 기능 실행 중 · 부가 모드 · 설정.
        """
        if a.dir != nil, !a.files.isEmpty {
            s += "\n   \(a.rel)/ 의 기존 파일 이름을 그대로 덮어써라 — 합성 스크립트가 그 이름을 참조한다.\n"
        } else {
            s += "\n   `\(StorePublish.canonicalShotDir)/01-….png` 처럼 번호 접두사로 저장한다 (아래 '어디에 저장하나' 참고).\n"
        }
        s += """
        4. 마케팅 합성: 헤드라인 + 서브카피 + 디바이스 목업으로 슬라이드마다 레이아웃을 다르게
           (hero-bleed / left-text / text-bottom / flat-rotate / dark). 출력 캔버스를 \(padOnly ? Spec.padSubmit : Spec.submit) 로 두면
           변환 없이 그대로 제출할 수 있다.
        5. 렌더링한 각 장을 Read 로 열어 **핵심 UI 가 블리드에 잘리지 않았는지** 확인하고, 잘렸으면 폰 위치를 고쳐 다시 렌더링한다.

        """
        return s
    }

    private static func videoSteps(_ a: Assets, platform: Platform) -> String {
        if platform == .tvOS {
            return """
            1. Apple TV 시뮬레이터에서 `xcrun simctl io <UDID> recordVideo --codec h264 --force demo.mov` 로 녹화한다.
            2. 핵심 흐름을 2~4초 간격으로 천천히 시연하고, ffmpeg 로 정지 구간을 잘라 15~30초 · 1920×1080 으로 맞춘다.

            """
        }
        if platform == .visionOS {
            return """
            1. Apple Vision Pro 시뮬레이터에서 `xcrun simctl io <UDID> recordVideo --codec h264 --force demo.mov` 로 녹화한다.
            2. 핵심 흐름을 2~4초 간격으로 천천히 시연하고, ffmpeg 로 정지 구간을 잘라 15~30초로 맞춘다.

            """
        }
        if platform == .macOS {
            return """
            1. 앱을 실행하고 창을 규격 비율에 맞춘 뒤 `screencapture -v` 또는 QuickTime 으로 창만 녹화한다.
            2. 핵심 흐름을 2~4초 간격으로 천천히 시연한다.
            3. ffmpeg 로 정지 구간을 잘라내고 15~30초로 맞춘다.

            """
        }
        return """
        1. 녹화 시작: `xcrun simctl io <UDID> recordVideo --codec h264 --force demo.mov` (백그라운드)
           **"Recording started" 가 찍힐 때까지 기다리고 +3초 여유를 둔 뒤** 조작을 시작해라. 안 그러면 앞부분이 잘린다.
        2. 시연 흐름: 설정 → 시작 → 핵심 상태 → 전환 → 종료. 각 탭 사이에 2~4초 의도된 대기.
        3. 종료: `pkill -INT -f "simctl io.*recordVideo"` (exit code 1 은 무시). 파일이 다 써질 때까지 기다린다.
        4. 정지 구간 컷 편집 — 멈춰 있는 구간은 각 1.2초만 남긴다:
           `ffmpeg -i demo.mov -vf "freezedetect=n=0.0005:d=2.5" -map 0:v -f null - 2>&1 | grep freeze_`
           찾은 구간으로 `trim` + `concat` 하고 `scale=886:1920,fps=30` 으로 규격 변환.
        5. 완성본에서 여러 시점 프레임을 뽑아 콘택트 시트로 만들어 Read 로 확인한다.
        6. **15~30초**에 맞춘다. 넘치면 freeze 유지를 0.8초로 줄이거나 시연 단계를 덜어낸다.
        7. **소리 트랙(무음이어도)과 bt709 색 태그**를 붙인다. 둘 중 하나라도 없으면 애플이 처리 뒤에 "손상된 파일" 로 돌려보낸다:
           `-f lavfi -i anullsrc=r=44100:cl=stereo -shortest -c:a aac` · 필터 끝에 `setparams=color_primaries=bt709:color_trc=bt709:colorspace=bt709`
        8. **저장 위치**, 배포가 여기서 읽어 언어별 미리보기 칸에 올린다(다른 곳에 두면 안 올라간다):
           `\(StorePublish.canonicalPreviewDir)/<로케일>/app-preview.mp4` (언어마다 따로) 또는
           `\(StorePublish.canonicalPreviewDir)/app-preview.mp4` (모든 언어에 한 벌).
           한 칸에 세 개까지, 파일 이름 순서가 스토어 순서다. 대표 프레임은 deploy.env 의 `PREVIEW_POSTER=<초>`.
           확인: `DeployBar --shotplan <앱>` 끝의 '미리보기 영상' 줄이 언어마다 ✅ 여야 한다.

        좋은 미리보기는 기능을 차례로 눌러 보이는 것이 아니라 **쓰는 장면**이다. 첫 2초에 무슨 앱인지 보여야 하고
        (검색 결과에서 소리 없이 자동 재생된다), 자막만으로 읽혀야 한다.
        \(a.videos.isEmpty ? "" : "   (지금 걸린 영상: \(a.videos.joined(separator: ", ")))\n")

        """
    }

    // ── 헤더 · 검색 결과 ────────────────────────────────────────────
    /// 클립키보드에서 처음 만들며 정한 방식이다(scripts/make_creative_assets.py): HTML 을 헤드리스 Chrome 으로 그리고,
    /// 글이 안전 영역을 넘거나 적은 줄보다 쪼개지면 그림을 만들지 않고 멈춘다.
    static let creativeScript = "scripts/make_creative_assets.py"

    /// 본보기 생성 스크립트. 이 앱 자신 → appstore-assets 스킬에 번들된 사본 → 이미 만든 다른 앱 순.
    static func creativeReference(for app: ManagedApp) -> String? {
        let fm = FileManager.default
        let own = (app.path as NSString).appendingPathComponent(creativeScript)
        if fm.fileExists(atPath: own) { return own }
        let skill = Config.home.appendingPathComponent(".claude/skills/appstore-assets/\(creativeScript)").path
        if fm.fileExists(atPath: skill) { return skill }
        return AppRepo.registry().lazy
            .map { ($0.path as NSString).appendingPathComponent(creativeScript) }
            .first { fm.fileExists(atPath: $0) }
    }

    private static func creativeBody(_ app: ManagedApp, locales: [String]) -> String {
        let dir = StorePublish.canonicalCreativeDir
        var s = "\n## 지금 걸려 있는 헤더·검색 결과\n"
        let have = StorePublish.resolveCreatives(app.path, locales: locales)
        if have.isEmpty {
            s += "없다. 새로 만든다.\n"
        } else {
            for (loc, files) in have.sorted(by: { $0.key < $1.key }) {
                s += "  \(loc.isEmpty ? "(모든 언어)" : loc)/ \(files.map(\.lastPathComponent).joined(separator: ", "))\n"
            }
        }
        let own = (app.path as NSString).appendingPathComponent(creativeScript)
        if FileManager.default.fileExists(atPath: own) {
            s += "생성 스크립트: \(creativeScript), 문구·그림만 고치고 다시 돌리면 된다 (`python3 \(creativeScript) [언어 ...]`).\n"
        } else if let ref = creativeReference(for: app) {
            s += "생성 스크립트 없음. **\(ref) 를 이 레포 `scripts/` 로 복사해서** 이 앱에 맞게 고쳐 써라\n"
            s += "(문구 표 · 쓰는 원본 캡처 · 바탕색 · 로케일 표). 안전 영역 수치와 글 맞추기(FIT_JS)는 그대로 둔다.\n"
        }

        s += """

        ## 할 일
        1. **헤더(3840×1646)**: 처음 온 사람에게 **한 가지 약속**만 한다. 앱이 무엇을 해 주는지 한 문장 + 짧은 눈썹글.
           가운데 안전 영역에 글, 양옆(아이폰에서는 잘리는 곳)에 기기 그림·장식.
        2. **검색 결과(3840×2560)**: 스크린샷 1장과 **같은 이야기**다(검색에서 본 말이 페이지에서도 이어져야 한다).
           눈썹글은 **그 나라 사람이 검색창에 치는 말**, 헤드라인, 보조 한 줄 + 기기 한 대.
           아이폰에서 약 385pt 폭으로 줄어 보이므로 글이 커야 한다.
        3. 바탕·글자색·글꼴은 **지금 스크린샷(marketing)과 같게.** 다르면 헤더만 남의 앱처럼 보인다.
        4. 기기 화면은 원본 캡처(`docs/screenshots/raw/`)를 쓴다. 없는 언어는 그 언어로 먼저 찍는다.
        5. 문구는 언어마다 **따로 쓴다**(기계번역 금지). 줄바꿈 자리를 문구에 적고(`<br>`), 그보다 더 쪼개지거나
           안전 영역을 넘으면 글자를 줄이고, 최소 크기에서도 안 맞으면 **그림을 만들지 말고 멈춰서** 문구를 줄인다.
           잘린 글이 스토어에 올라가는 것보다 낫다.
        6. 만든 그림을 줄여서 Read 로 하나씩 열어 본다: 잘림·글자 깨짐(태국어·아랍어)·다른 언어 섞임.

        ## 어디에 저장하나, 이 경로가 곧 배포다
        ```
        \(dir)/<로케일>/header.png    3840×1646 PNG
        \(dir)/<로케일>/search.png    3840×2560 PNG (3:2 면 1920×1280 부터)
        ```
        - 로케일은 스토어 로케일(`en-US` · `es-MX` · `ko`). 같은 언어의 다른 지역(`en-GB`)은 폴더가 없으면 `en-US` 를 빌려 쓴다.
        - **투명(알파) 채널 없이** 저장한다. 있으면 애플이 거절한다 (Chrome 스크린샷은 알파가 없다).
        - 확인: `DeployBar --shotplan \(app.name)` 끝의 '헤더·검색 결과' 줄이 언어마다 ✅ 여야 한다.

        ## 지켜야 할 것
        - 가격·할인·주소(URL)·수상 내역·다른 플랫폼 이름은 넣지 않는다 (Apple 가이드). 4+ 등급에 맞는 그림만.
        - 앱에 없는 기능을 보이지 않는다.
        - 올리는 건 DeployBar 가 한다. 다음 배포가 빈 칸을 채우고, 바꾼 그림은 `--publish` 나 '스크린샷 교체' 체크로 올라간다.
          App Store Connect 를 직접 고치지 마라.
        - 다 끝나면 생성 스크립트와 그림을 함께 커밋해줘. 커밋되지 않은 변경이 남으면 배포가 막힌다.

        """
        s += Spec.creative
        return s
    }

    // ── 규격 표 ──────────────────────────────────────────────────────
    private enum Spec {
        /// 헤더·검색 결과 (iOS·iPadOS 27 부터). 스크린샷이 아니라 브랜드·시즌·새 콘텐츠를 보이는 그림이다.
        static let creative = """

        ### 헤더 · 검색 결과 (필수, 스크린샷과 함께 언어마다 갖춘다. 배포 준비가 빠지면 '미완' 으로 본다)
        제품 페이지 맨 위 한 장(헤더)과 검색 결과에 스크린샷 대신 뜨는 한 장. 사용 화면이 아니라 앱의 분위기·브랜드를 보이는 그림이나 영상이다.
        | 칸 | 크기 | 형식 |
        |---|---|---|
        | 헤더 | 3840×1646 (21:9) | PNG, 또는 같은 크기 영상 5~30초 30·60fps |
        | 검색 결과 | 3:2, 1920×1280 ~ 3840×2560 | PNG·JPEG, 또는 같은 비율 영상 5~30초 |
        | 둘 다 | 5244×2950 (16:9) | PNG |
        - **글은 안전 영역 안에만** (Apple PSD 템플릿에서 잰 값, 밖은 기기에 따라 잘린다. 배경·기기 그림은 넘쳐도 된다):
          헤더 3840×1646 → (1097, 493)–(2743, 1154) · 검색 결과 3840×2560 → (836, 765)–(3004, 1795)
        - **투명(알파) 채널이 있으면 거절된다.** 영상은 소리 없이 반복 재생되므로 자막·소리에 기대지 않는다. 4+ 등급에 맞는 그림만.
        - 저장: `\(StorePublish.canonicalCreativeDir)/<로케일>/header.png` · `search.png` (언어마다), 또는 `\(StorePublish.canonicalCreativeDir)/header.png` (모든 언어에 한 벌).
        - 확인: `DeployBar --shotplan <앱>` 끝의 '헤더·검색 결과' 줄이 ✅ 여야 한다.
        - 스크린샷 작업이면 끝에 헤더·검색 결과도 확인한다. 없거나 화면이 바뀌었으면 `DeployBar --shots <앱> --creative` 의 지시로 만든다.

        """
        /// 이 사람의 App Store Connect 제출은 늘 이 크기를 쓴다.
        static let submit = "1242×2688"
        static let iosShots = """
        | 용도 | 크기(세로) |
        |---|---|
        | **iPhone 제출 규격 (이 계정이 쓰는 값)** | **\(submit)** |
        | iPhone 6.9" 원본 캡처 | 1320×2868 (시뮬레이터가 그대로 출력) |
        | iPad 13" | 2064×2752 또는 2048×2732 |

        위 표의 크기여야 DeployBar 가 어느 기기 자리에 올릴지 판별한다.
        그 밖의 크기는 올릴 때 건너뛰고 "규격이 아닙니다" 로 보고된다.

        원본(1320×2868)을 제출 규격으로 바꿀 땐 리사이즈+크롭:
        `ffmpeg -i in.png -vf "scale=1242:2699,crop=1242:2688" out.png`
        합성 파이프라인이 있으면 변환 대신 **출력 캔버스를 \(submit) 로** 두는 쪽이 화질이 좋다.

        """
        /// 아이패드 전용 앱 — 아이패드 그림이 제출 규격이고 아이폰 칸은 없다.
        static let padSubmit = "2064×2752"
        static let padOnlyShots = """
        | 용도 | 크기(세로) |
        |---|---|
        | **iPad 13" 제출 규격 (이 앱은 아이패드 전용)** | **\(padSubmit)** 또는 2048×2732 |

        이 앱은 아이패드 전용이라 아이폰 그림은 찍지 않는다(App Store 가 요구하지 않는다).
        위 표의 크기여야 DeployBar 가 아이패드 자리에 올린다. 그 밖의 크기는 "규격이 아닙니다" 로 보고된다.

        """
        static let iosVideo = """
        | 용도 | 값 |
        |---|---|
        | 앱 미리보기 (6.5"/6.9") | 886×1920 · H.264 |
        | 길이 | **15~30초** (넘으면 App Store 가 거절한다) |

        """
        static let tv = """
        | 용도 | 크기(가로) |
        |---|---|
        | Apple TV 스크린샷 | 1920×1080 (투명 채널 없이) |
        | 앱 미리보기 | 1920×1080 · 15~30초 |

        """
        static let mac = """
        | 용도 | 크기(가로) |
        |---|---|
        | Mac App Store 스크린샷 | 1280×800 · 1440×900 · 2560×1600 · 2880×1800 중 하나 |
        | 앱 미리보기 | 1920×1080 · 15~30초 |

        """
    }

    // ── 지금 있는 에셋 훑기 ──────────────────────────────────────────
    private struct Assets {
        var dir: String?
        /// 레포 기준 상대 경로 ("docs/screenshots") — 지시문에 그대로 쓴다
        var rel: String = "docs/screenshots"
        var files: [(name: String, line: String)] = []
        var groups: [(name: String, count: Int)] = []
        var videos: [String] = []   // "demo.mp4 48초"
        var imageCount = 0          // 영상은 '몇 장' 에 넣지 않는다
        var newest: Date?
        var script: (path: String, size: String?)?
    }

    private static let shotDirs = ["docs/screenshots", "screenshots", "fastlane/screenshots", "docs/스크린샷"]
    private static let imageExts = ["png", "jpg", "jpeg"]
    private static let videoExts = ["mp4", "mov", "m4v"]

    private static func scan(_ root: String) -> Assets {
        var a = Assets(dir: nil)
        let fm = FileManager.default
        a.script = marketingScript(root)

        guard let dir = shotDirs
            .map({ (root as NSString).appendingPathComponent($0) })
            .first(where: { var d: ObjCBool = false; return fm.fileExists(atPath: $0, isDirectory: &d) && d.boolValue })
        else { return a }
        a.dir = dir
        a.rel = relative(dir, to: root)

        let names = ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).sorted()
        for name in names where !name.hasPrefix(".") {
            let path = (dir as NSString).appendingPathComponent(name)
            var isDir: ObjCBool = false
            fm.fileExists(atPath: path, isDirectory: &isDir)
            let ext = (name as NSString).pathExtension.lowercased()
            let attrs = try? fm.attributesOfItem(atPath: path)
            if let m = attrs?[.modificationDate] as? Date, !isDir.boolValue {
                if a.newest == nil || m > a.newest! { a.newest = m }
            }
            if isDir.boolValue {
                let inner = ((try? fm.contentsOfDirectory(atPath: path)) ?? [])
                    .filter { !$0.hasPrefix(".") }
                a.groups.append((name, inner.count))
            } else if imageExts.contains(ext) {
                let dim = pngSize(path).map { "\($0.w)×\($0.h)" } ?? ""
                a.files.append((name, "\(name.padded(28))\(dim)"))
                a.imageCount += 1
            } else if videoExts.contains(ext) {
                let secs = duration(path).map { "\(Int($0.rounded()))초" } ?? ""
                a.files.append((name, "\(name.padded(28))\(secs)"))
                a.videos.append(secs.isEmpty ? name : "\(name) \(secs)")
            }
        }
        return a
    }

    /// 마케팅 합성 스크립트와 그 출력 크기 (`W, H = 1284, 2778` 를 읽는다)
    private static func marketingScript(_ root: String) -> (path: String, size: String?)? {
        for name in ["scripts/make_marketing_screenshots.py", "scripts/make_shots.py", "scripts/make_shot.py"] {
            let path = (root as NSString).appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: path) else { continue }
            var size: String?
            if let body = try? String(contentsOfFile: path, encoding: .utf8),
               let m = body.range(of: #"W,\s*H\s*=\s*(\d+),\s*(\d+)"#, options: .regularExpression) {
                let nums = body[m].split(whereSeparator: { !$0.isNumber }).map(String.init)
                if nums.count == 2 { size = "\(nums[0])×\(nums[1])" }
            }
            return (path, size)
        }
        return nil
    }

    /// PNG 머리(IHDR)에서 크기를 읽는다 — 파일 하나에 프로세스 하나씩 띄우지 않으려고.
    private static func pngSize(_ path: String) -> (w: Int, h: Int)? {
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        guard let head = try? h.read(upToCount: 24), head.count == 24,
              head.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]) else { return nil }
        func be(_ r: Range<Int>) -> Int { head[r].reduce(0) { $0 << 8 | Int($1) } }
        return (be(16..<20), be(20..<24))
    }

    /// 영상 길이 — Spotlight 가 이미 알고 있다 (ffprobe 가 없어도 된다)
    private static func duration(_ path: String) -> Double? {
        let out = (try? Shell.capture("/usr/bin/mdls", ["-name", "kMDItemDurationSeconds", "-raw", path])) ?? ""
        return Double(out.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // ── 그림을 찍은 뒤의 변화 ────────────────────────────────────────
    private static func changes(_ dir: String, since: Date) -> (commits: [String], screens: [String]) {
        let iso = ISO8601DateFormatter().string(from: since)
        func git(_ args: [String]) -> String {
            (try? Shell.capture("/usr/bin/git", args, cwd: URL(fileURLWithPath: dir))) ?? ""
        }
        let commits = git(["log", "--since", iso, "--pretty=%s"])
            .split(separator: "\n").map(String.init)
        // 화면 파일만 고른다 — 커밋 목록만으로는 "찍은 그림이 낡았나" 에 답이 안 된다
        let files = Set(git(["log", "--since", iso, "--name-only", "--pretty=format:", "--", "*.swift"])
            .split(separator: "\n").map { ($0 as NSString).lastPathComponent })
        let screens: [String] = files
            .filter { (n: String) in n.contains("View") || n.contains("Screen") || n.contains("Panel") }
            .sorted().prefix(12).map { $0 }
        return (commits, screens)
    }

    // ── 시뮬레이터 ───────────────────────────────────────────────────
    /// 6.9인치급 기기 하나(아이패드 전용 앱이면 13인치 아이패드). 부팅돼 있으면 그걸 먼저 준다 — 새로 부팅할 이유가 없다.
    private static func simulator(pad: Bool = false) -> String? {
        let out = (try? Shell.capture("/usr/bin/xcrun", ["simctl", "list", "devices", "available"])) ?? ""
        let lines = out.split(separator: "\n").map(String.init)
            .filter { $0.contains(pad ? "iPad" : "iPhone") && $0.contains("(") }
        func pick(_ f: (String) -> Bool) -> String? { lines.last(where: f) }
        let line = pick { $0.contains("Booted") }
            ?? pick { $0.contains(pad ? "13-inch" : "Pro Max") }
            ?? lines.last
        guard let line else { return nil }
        let t = line.trimmingCharacters(in: .whitespaces)
        let name = t.components(separatedBy: " (").first ?? t
        let udid = t.components(separatedBy: " (").dropFirst().first?
            .components(separatedBy: ")").first ?? ""
        let booted = t.contains("Booted")
        return "\(name) · \(udid)\(booted ? " (부팅됨)" : " (꺼짐 — `xcrun simctl boot \(udid)`)")"
    }

    // ── 표시 ─────────────────────────────────────────────────────────
    private static func relative(_ path: String, to root: String) -> String {
        path.hasPrefix(root + "/") ? String(path.dropFirst(root.count + 1)) : path
    }

    /// 날짜만 ("8월 23일") — 문장 안에 상대일수까지 넣으면 "16일 전 이후" 가 된다
    private static func dayOnly(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.dateFormat = "M월 d일"
        return f.string(from: d)
    }

    static func dateLabel(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.dateFormat = "M월 d일"
        let days = Calendar.current.dateComponents([.day], from: d, to: Date()).day ?? 0
        return days <= 0 ? "오늘" : "\(f.string(from: d)) · \(days)일 전"
    }
}

private extension String {
    func padded(_ n: Int) -> String {
        count >= n ? self + " " : self + String(repeating: " ", count: n - count)
    }
}
