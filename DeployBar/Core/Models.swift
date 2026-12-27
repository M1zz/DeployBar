import Foundation

// apps.json 의 레지스트리 항목 (이름/경로만; 나머지는 자동 해석)
struct ManagedApp: Codable, Identifiable, Hashable {
    var name: String
    var path: String
    /// 폴더 이름이 바뀌어도 같은 앱임을 알아보는 열쇠 = 최상단 .xcodeproj 파일 이름.
    /// 없던 시절에 저장된 apps.json 과도 호환되도록 옵셔널이다.
    var key: String?
    var id: String { path }
}

// 프로젝트에서 해석한 배포 설정
struct ResolvedApp {
    var name: String
    var path: String
    var projFlag: String        // "-project" | "-workspace"
    var projContainer: String   // .xcodeproj/.xcworkspace 전체 경로
    var scheme: String
    var versionXcconfig: String?
    var predeploy: String?
    var exists: Bool
    // 이 앱이 지원하는 App Store 언어 (deploy.env 의 LOCALES). 비면 .xcstrings/ASC 에서 자동 판단.
    var locales: [String] = []
    // 다국어 게이트 강도 (deploy.env 의 LOCALIZATION_GATE): strict 는 번역 구멍이 있으면 배포 중단
    var localizationGate: String = "warn"
    // 릴리즈노트 게이트 (deploy.env 의 RELEASE_NOTES_GATE): strict 면 '이 버전의 새로운 기능' 이
    // 비어 있는 채로는 배포하지 않는다. 빈 노트로 나간 버전은 되돌릴 수 없어서 기본값이 strict 다.
    var releaseNotesGate: String = "strict"
    // 플랫폼 지정 (deploy.env 의 PLATFORM=ios|macos|visionos|tvos). 자동 판별이 틀릴 때, 또는 둘 이상일 때 적는다.
    var platformOverride: String?
    /// PLATFORM 에 적힌 순서대로. 둘 이상이면 배포가 플랫폼마다 한 바퀴씩 돌고, 첫 것이 대표다(카드·상태).
    var platforms: [Platform] { Platform.parseList(platformOverride) }
    // 업로드가 끝나면 빌드를 버전에 붙이고 심사까지 낼지 (deploy.env 의 AUTO_SUBMIT=off 로 끈다).
    // 사람이 웹에서 [제출] 을 누르던 마지막 칸이다. 막히는 게 남아 있으면 내지 않는다.
    var autoSubmit: Bool = true
    // 심사를 통과하면 곧바로 출시할지 (AUTO_RELEASE=off 면 '출시 대기' 에서 사람을 기다린다)
    var autoRelease: Bool = true
    // 수출 규정 준수(암호화) 답 (deploy.env 의 ENCRYPTION_EXEMPT=yes|no). 적지 않았으면 nil.
    // yes 는 "운영체제 암호화(HTTPS 등)만 쓴다 — 면제 대상" 이라는 **사람의 선언**이다.
    // 선언이 있을 때만 DeployBar 가 빌드마다 그 답을 대신 넣는다.
    var encryptionExempt: Bool?
    // 미리보기 영상의 대표 프레임(초) (deploy.env 의 PREVIEW_POSTER). 자동 재생이 꺼진 기기에는 이 한 장만 보인다.
    // 적지 않으면 애플 기본값(5초).
    var previewPoster: Double?
}

// 배포 대상 플랫폼 — archive destination·altool 타입·export 산출물이 다르다.
// 한 앱이 둘 이상이면(deploy.env 의 PLATFORM=ios,visionos) 배포가 플랫폼마다 한 바퀴씩 돈다 (Store+Deploy).
enum Platform: String, CaseIterable {
    case iOS, macOS, visionOS, tvOS
    /// 좁은 자리에서 글자 대신 쓰는 그림 (SF Symbols)
    var symbol: String {
        switch self {
        case .iOS: return "iphone"
        case .macOS: return "macbook"
        case .visionOS: return "vision.pro"
        case .tvOS: return "appletv"
        }
    }
    var destination: String {
        switch self {
        case .iOS: return "generic/platform=iOS"
        case .macOS: return "generic/platform=macOS"
        case .visionOS: return "generic/platform=visionOS"
        case .tvOS: return "generic/platform=tvOS"
        }
    }
    var altoolType: String {                                      // xcrun altool -t
        switch self {
        case .iOS: return "ios"
        case .macOS: return "macos"
        case .visionOS: return "visionos"
        case .tvOS: return "appletvos"
        }
    }
    var exportExt: String { self == .macOS ? "pkg" : "ipa" }      // export 산출물 확장자
    /// App Store Connect 가 쓰는 플랫폼 이름 (버전·심사 제출을 만들 때 필요하다)
    var ascPlatform: String {
        switch self {
        case .iOS: return "IOS"
        case .macOS: return "MAC_OS"
        case .visionOS: return "VISION_OS"
        case .tvOS: return "TV_OS"
        }
    }
    /// 빌드 목록을 이 플랫폼 것으로만 좁히는 조건 (/v1/builds 의 쿼리 한 조각)
    var buildFilter: String { "filter[preReleaseVersion.platform]=\(ascPlatform)" }
    /// deploy.env 의 PLATFORM 에 적는 이름
    var envName: String { rawValue.lowercased() }
    /// 안내문에 나열하는 이름들 ("ios | macos | visionos | tvos") — 플랫폼이 늘어도 안내가 뒤처지지 않는다
    static var envNames: String { allCases.map(\.envName).joined(separator: " | ") }

    static func parse(_ s: String) -> Platform? {
        switch s.trimmingCharacters(in: .whitespaces).lowercased() {
        case "ios", "iphoneos": return .iOS
        case "macos", "mac", "osx": return .macOS
        case "visionos", "xros", "vision": return .visionOS
        case "tvos", "appletvos", "appletv": return .tvOS
        default: return nil
        }
    }
    /// "ios,visionos" → [.iOS, .visionOS]. 모르는 이름은 버리고 중복은 한 번만.
    static func parseList(_ s: String?) -> [Platform] {
        var out: [Platform] = []
        for part in (s ?? "").split(whereSeparator: { $0 == "," || $0 == " " }) {
            if let p = parse(String(part)), !out.contains(p) { out.append(p) }
        }
        return out
    }
}

struct BuildInfo {
    var bundleId: String
    var marketingVersion: String
    var buildNumber: String
    var team: String?
    var platform: Platform = .iOS
}

enum DeployState: String, Codable {
    case loading, dev, ready, deployed, error
    var label: String {
        switch self {
        case .loading: return "조회 중…"
        case .dev: return "개발 중"
        case .ready: return "배포 준비완료"
        case .deployed: return "배포 완료"
        case .error: return "오류"
        }
    }
}

/// 스토어에 올릴 그림이 제대로 준비됐나 — 카드 뱃지가 쓴다.
/// 업로드(`StorePublish.group`)와 같은 판별을 쓰므로, 여기서 잡힌 장수가 곧 올라갈 장수다.
struct ShotReport: Codable, Equatable {
    /// 화면에 적는 순서
    static let families = ["iPhone", "iPad", "Watch", "Mac", "Vision", "TV"]
    /// 기기 묶음(iPhone·iPad·Watch·Mac·Vision·TV) → 한 언어에 올라가는 장수(언어 중 가장 많은 쪽)
    var devices: [String: Int] = [:]
    /// deploy.env 의 LOCALES 중 그림이 한 장도 없는 언어
    var missingLocales: [String] = []
    /// 규격이 아니거나 읽지 못해 빠지는 파일
    var skipped: [String] = []
    /// 대표 기기 그림이 있나 — 없으면 애플이 심사 제출을 받지 않는다
    var hasPrimary: Bool = false
    /// 대표 기기 묶음. 보통 iPhone(Mac 앱은 Mac), 아이패드 전용 앱은 iPad. nil 은 예전 캐시 — iPhone 으로 본다
    var primary: String? = nil
    /// 안내문에 쓰는 대표 기기 이름 ("아이폰 그림이 없어 …")
    var primaryLabel: String {
        switch primary {
        case "iPad": return "아이패드"
        case "Mac": return "Mac"
        case "Vision": return "Vision Pro"
        case "TV": return "Apple TV"
        default: return "아이폰"
        }
    }
    var ready: Bool { hasPrimary && missingLocales.isEmpty && skipped.isEmpty }
}

struct AppStatus: Identifiable, Codable {
    var name: String
    var path: String
    var id: String { path }
    var state: DeployState
    var bundleId: String?
    var team: String?
    var localVersion: String?
    var localBuild: String?
    var liveVersion: String?
    var liveState: String?
    var ascBuild: String?
    /// 가장 최근 올라간 빌드의 마케팅 버전. "이 버전 빌드가 아직 없는 것" 과
    /// "있는데 버전에 안 붙인 것" 을 가르는 데 쓴다.
    var ascBuildVersion: String?
    /// ASC 조회가 왜 실패했나. **'앱이 없다' 와 '못 물어봤다' 는 전혀 다른 일이다** —
    /// 앞은 사람이 고쳐야 배포되고, 뒤는 잠시 뒤 저절로 풀린다. 예전엔 둘을 같은
    /// 잠김으로 다뤄서, 와이파이가 끊기거나 애플이 429 를 주면 관리 중인 앱 전부가
    /// 동시에 '잠김' 이 되어 **배포를 시도조차 못 했다.** 정작 업로드는 altool 이 하므로
    /// 조회가 안 돼도 대개 그냥 성공했을 일이었다.
    enum ASCReach: String, Codable {
        case missing        // ASC 에 그 번들 ID 의 앱이 없다 — 올릴 자리가 없으니 진짜 잠김
        case unauthorized   // 키·발급자 문제 — altool 도 같은 키를 쓰므로 업로드도 못 한다
        case unreachable    // 네트워크·5xx·429·타임아웃 — 우리가 못 물어본 것뿐
    }
    var ascError: String?
    /// 옵셔널인 이유: status-cache.json 에 이 키가 없던 시절 파일도 그대로 읽혀야 한다.
    var ascReach: ASCReach?
    var dirty: Bool = false
    var branch: String?
    var error: String?
    /// 최상단 .xcodeproj 파일 이름. 뷰에서 디스크를 뒤지지 않도록 조회할 때 담아 둔다.
    var projectFile: String?
    // 마지막 배포 태그(deploy-*) 이후 HEAD 까지의 새 커밋 수 (같은 버전 재배포 신호)
    var commitsSinceDeploy: Int = 0
    // 심사 파이프라인 상태 (READY_FOR_SALE 이 아닌 진행 중 버전)
    var reviewState: String?
    var reviewVersion: String?
    // 편집 가능한 App Store 버전의 릴리즈노트 상태 (채워진 언어 / 빈 언어)
    var notesVersion: String?
    var notesFilled: [String] = []
    var notesMissing: [String] = []
    /// 편집 가능한 버전이 아직 없어 확인 자체를 못 한 경우 (첫 업로드 전)
    var notesUncheckable: Bool = false
    /// 첫 출시(아직 판매된 적 없음) — 이 버전에는 '새로운 기능' 칸 자체가 없다
    var notesFirstRelease: Bool = false
    /// 편집 가능한 App Store 버전에 빌드가 붙어 있는가 (안 붙으면 심사 제출이 안 된다)
    var editableHasBuild: Bool?
    /// 첫 출시 앱이 심사 제출에 닿기까지 남은 칸 (설명·키워드·스크린샷·연령 등급).
    /// nil = 확인하지 않음(이미 판매 중인 앱은 지난 버전 값이 따라오므로 볼 필요가 없다),
    /// [] = 확인했고 다 찼다. 옛 status-cache.json 과도 호환되도록 옵셔널이다.
    var storeGaps: [String]?
    /// 첫 출시 앱에서 **사람만** 할 수 있는 일 (연령 등급·인앱결제·가격·개인정보 라벨…).
    /// 도구가 할 수 있는 것과 섞으면 사람은 둘 다 안 한다 — 그래서 따로 들고 다닌다.
    var humanTodo: [String]?
    /// deploy.env 의 LOCALES 중 App Store 페이지에 없는 언어.
    /// 여기에 적어 둔 언어의 릴리즈노트는 만들어도 올라갈 자리가 없어 조용히 버려진다.
    var notesUnlistedLocales: [String] = []
    /// 원격 대비 앞선/뒤처진 커밋 수 (upstream 이 없으면 nil)
    var ahead: Int?
    var behind: Int?
    /// 원격을 못 봤다면 그 이유. ahead/behind 는 마지막으로 성공한 fetch 기준이므로,
    /// 이 값이 있으면 "동기화됨" 이라고 말하면 안 된다.
    var remoteError: String?
    /// 이번 조회에서 받아온 원격 커밋 수 (0 이면 받은 게 없음)
    var pulledCommits: Int = 0
    /// 받아온 방식이 병합이었나 (갈라진 저장소를 합침) — 이 Mac 에 병합 커밋이 하나 생긴다
    var pulledByMerge = false
    /// 뒤처져 있는데도 받아오지 못한 이유 (더럽거나 갈라진 저장소)
    var pullSkipped: String?
    /// 이번 조회가 받아오기까지 시도했는가. 자동 조회는 fetch 만 하므로 false —
    /// "못 받았다" 와 "아직 안 받아 봤다" 를 섞으면 사람에게 없는 문제를 만들어 준다.
    var pullAttempted: Bool = false

    /// 이 앱이 지원하는 App Store 언어 (deploy.env 의 LOCALES). 카드의 국기 뱃지가 쓴다.
    /// 옵셔널 — 옛 status-cache.json 에 이 키가 없어도 읽혀야 한다.
    var locales: [String]?
    /// docs/screenshots/ 에서 읽은 그림 준비 상태 (네트워크 없이). nil = 그림 폴더가 없는 앱.
    var shots: ShotReport?
    /// 자동 배포 완비 기준(`--prepare`)에서 빠진 것. 배포를 막지는 않지만, 이걸 카드가 안 보여 주면
    /// 스토어 문구·스크린샷이 통째로 없는 앱도 "배포 가능 · 권장 2건" 으로 다 된 것처럼 보인다.
    /// nil = 확인하지 않음(옛 status-cache.json).
    var prepGaps: [DeployPrep.Gap]?
    /// 배포가 실제로 쓸 마케팅 버전 — 스토어에 준비된 버전·이미 나간 번호를 보고 정한다(Deployer.planVersion).
    /// 릴리즈노트 원고의 `## <버전>` 절은 이 번호로 찾는다. 로컬 번호로 찾으면 스토어에 v1.0.9 가 준비돼 있고
    /// 로컬이 1.0.8 일 때 "`## 1.0.8` 을 쓰라" 와 "`## 1.0.9` 에 없다" 가 한 카드에 같이 뜬다.
    var nextVersion: String?
    /// 마지막으로 이 Mac 의 DeployBar 가 배포한 때와 그 번호 (deploy-* 태그). 카드 한 줄에 "언제 무엇을" 보여 준다.
    /// 옵셔널 — 옛 status-cache.json 에 없어도 읽히게, 배포한 적 없는 앱은 nil.
    var lastDeployAt: Date?
    var lastDeployLabel: String?
    /// PLATFORM 이 둘 이상인 앱(iOS + macOS 처럼)의 플랫폼별 스토어 상태. deploy.env 에 적힌 순서, 대표가 맨 앞.
    /// 위의 liveVersion · reviewState 는 대표 플랫폼 것뿐이라, 이게 없으면 Mac 이 심사 중이어도 카드에 안 보인다.
    /// nil = 플랫폼이 하나뿐(또는 옛 status-cache.json).
    var platformRows: [PlatformRow]?
    /// 대표 플랫폼 ("iOS" · "macOS" …). 플랫폼이 하나뿐인 앱도 "어느 쪽이 돌려받았나" 를 말할 수 있게 든다.
    /// 옵셔널 — 옛 status-cache.json 에 없어도 읽히게.
    var platform: String?
    struct PlatformRow: Codable, Equatable, Identifiable {
        var platform: String          // Platform.rawValue ("iOS" · "macOS" · "visionOS")
        var liveVersion: String?
        var liveState: String?
        var reviewState: String?
        var reviewVersion: String?
        var id: String { platform }
    }

    // "지금 배포하려면 뭐가 필요한가" — 카드에서 바로 보여 주는 체크리스트
    var readiness: Readiness = Readiness()

    var reviewLabel: String? {
        guard let s = reviewState else { return nil }
        return ASCState.label(s)
    }
    /// 이미 제출해서 애플이 보고 있는 중 — 여기서 또 배포하면 심사가 취소된다
    var inReview: Bool { reviewState.map(ASCState.isSubmitted) ?? false }
    /// 지금 눌러도 되는 배포인가 (막힌 곳 없고, 심사 중도 아님)
    var deployable: Bool { state == .ready && readiness.canDeploy && !inReview }
}

// App Store Connect appStoreState → 한국어 라벨
enum ASCState {
    static func label(_ state: String) -> String? {
        switch state {
        case "PREPARE_FOR_SUBMISSION": return "제출 준비"
        case "WAITING_FOR_REVIEW": return "심사 대기"
        case "IN_REVIEW": return "심사 중"
        case "PENDING_DEVELOPER_RELEASE": return "출시 대기"
        case "PENDING_APPLE_RELEASE": return "출시 대기"
        case "PROCESSING_FOR_APP_STORE": return "처리 중"
        case "REJECTED", "METADATA_REJECTED": return "거부됨"
        case "DEVELOPER_REJECTED": return "개발자 취소"
        case "INVALID_BINARY": return "바이너리 오류"
        case "READY_FOR_SALE": return "판매 중"
        default: return nil
        }
    }
    /// **내가 제출 버튼을 눌러서** 애플 쪽으로 넘어간 상태.
    /// '제출 준비'(PREPARE_FOR_SUBMISSION)는 아직 안 낸 것이므로 여기 없다 —
    /// 그 차이가 "지금 배포해도 되나 / 배포하면 심사가 취소되나" 를 가른다.
    static func isSubmitted(_ state: String) -> Bool {
        ["WAITING_FOR_REVIEW", "IN_REVIEW", "PROCESSING_FOR_APP_STORE",
         "PENDING_DEVELOPER_RELEASE", "PENDING_APPLE_RELEASE"].contains(state)
    }

    /// 애플이 돌려보낸 상태 — 고쳐서 다시 내야 한다 (개발자가 스스로 거둔 것도 같은 처지)
    static func isRejected(_ state: String) -> Bool {
        ["REJECTED", "METADATA_REJECTED", "DEVELOPER_REJECTED", "INVALID_BINARY"].contains(state)
    }

    // 진행 중(파이프라인) 상태인지
    static func isInflight(_ state: String) -> Bool {
        ["PREPARE_FOR_SUBMISSION", "WAITING_FOR_REVIEW", "IN_REVIEW",
         "PENDING_DEVELOPER_RELEASE", "PENDING_APPLE_RELEASE", "PROCESSING_FOR_APP_STORE",
         "REJECTED", "METADATA_REJECTED", "DEVELOPER_REJECTED", "INVALID_BINARY"].contains(state)
    }
}
