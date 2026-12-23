import Foundation

// 배포 날 — 허브(FeedbackHubViewer) '배포' 탭 캘린더가 정한 자리를 읽기만 한다.
//
// 일정의 주인은 허브다. 앱마다 2주(열나흘) 중 하루를 갖고, 그날 밤 10시에 launchd(com.leeo.deploy-day)가
// `--deploy` 를 부른다. DeployBar 는 자리를 정하거나 옮기지 않는다 — "이 앱이 언제 나가나" 를 같이 보여 줄 뿐이다.
// 날짜 계산은 허브의 DeployCalendar.swift · scripts/deploy-day.sh 와 같아야 한다(기준 2026-11-16, 14일 주기).
// 허브가 `deploy-calendar-daily` 에 "번들ID<TAB>자리" 줄들로 남긴다.
// 읽는 허브는 사용자가 늘 보는 Xcode 판(com.Ysoup.FeedbackHubViewer.prod)이다. 맥 · 비전 자리(`번들ID#MAC_OS`)는 허브 캘린더에서만 보여 준다.
struct DeploySchedule {
    /// 번들 ID(소문자) → 주기의 몇 번째 날(0~13)
    var slots: [String: Int] = [:]

    static let cycleDays = 14
    /// 자동 배포가 도는 시각 (launchd com.leeo.deploy-day)
    static let hourLabel = "밤 10시"
    private static var cal: Calendar { Calendar.current }
    /// 주기의 기준 월요일
    private static let anchor = cal.date(from: DateComponents(year: 2026, month: 11, day: 16))!
    /// 2주 배포를 정한 뒤 첫 주기 — 그 전 주기의 '놓침' 은 따라잡지 않는다
    private static let firstCycle = cal.date(byAdding: .day, value: cycleDays, to: anchor)!

    /// 허브는 샌드박스 앱이라 설정이 컨테이너 안에 있다. 다른 앱이 CFPreferences · UserDefaults(suiteName:) 로 물으면
    /// 컨테이너 밖(~/Library/Preferences)을 봐서 **아무것도 안 나온다** — 처음에 그렇게 읽어 일정이 통째로 비었다.
    /// `defaults` 명령은 컨테이너까지 찾아 주므로 배포 날 스크립트(deploy-day.sh)와 같은 길로 읽는다.
    static func load() -> DeploySchedule {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        p.arguments = ["export", "com.Ysoup.FeedbackHubViewer.prod", "-"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return .init() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let raw = plist["deploy-calendar-daily"] as? String else { return .init() }
        var out: [String: Int] = [:]
        for line in raw.split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 1)
            if parts.count == 2, let slot = Int(parts[1]), (0..<cycleDays).contains(slot) {
                out[parts[0].lowercased()] = slot
            }
        }
        return .init(slots: out)
    }

    enum Due: Equatable {
        /// 오늘이 그날
        case today
        /// 이번 주기의 날을 놓쳤다 — 오늘 밤 함께 나간다
        case catchUp
        /// 다음 배포 날
        case on(Date)

        /// 오늘 밤 자동 배포가 집어 가는가
        var tonight: Bool { self == .today || self == .catchUp }
    }

    /// 이 앱이 다음에 나가는 날. 일정에 없는 앱은 nil.
    /// lastDeploy 는 이 Mac 의 마지막 배포(deploy-* 태그) — 배포 날 스크립트가 '이번 주기에 나갔나' 를 보는 것과 같은 근거다.
    func due(bundleId: String?, lastDeploy: Date?, inReview: Bool, now: Date = Date()) -> Due? {
        guard let slot = bundleId.flatMap({ slots[$0.lowercased()] }) else { return nil }
        let cal = Self.cal
        let today = cal.startOfDay(for: now)
        let days = cal.dateComponents([.day], from: Self.anchor, to: today).day ?? 0
        let inCycle = ((days % Self.cycleDays) + Self.cycleDays) % Self.cycleDays
        let start = cal.date(byAdding: .day, value: -inCycle, to: today)!
        let day = cal.date(byAdding: .day, value: slot, to: start)!
        let next = cal.date(byAdding: .day, value: Self.cycleDays, to: day)!
        // 이번 주기에 이미 나갔으면 일정에서 빠진다 — 자기 날보다 먼저 손으로 냈어도 그날 칸에 남기지 않는다
        if let lastDeploy, lastDeploy >= start { return .on(next) }
        if day > today { return .on(day) }
        if day == today { return .today }
        return start >= Self.firstCycle && !inReview ? .catchUp : .on(next)
    }

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.dateFormat = "M/d (E)"
        return f
    }()

    /// "오늘" · "내일" · "12/5 (금)"
    static func label(_ due: Due, now: Date = Date()) -> String {
        switch due {
        case .today: return "오늘"
        case .catchUp: return "오늘 (놓친 날)"
        case .on(let d):
            let n = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: d).day ?? 0
            return n == 1 ? "내일" : dayFormat.string(from: d)
        }
    }
}

extension DeploySchedule {
    /// 배포 날 하나에 묶인 앱들
    struct Day: Identifiable {
        let day: Date?          // nil = 허브 캘린더에 없는 앱
        var apps: [AppStatus]
        var id: Date { day ?? .distantFuture }
        var isToday: Bool { day.map(Calendar.current.isDateInToday) ?? false }
        /// "오늘 밤 10시" · "내일" · "12/5 (금)" · "일정 없음"
        var title: String {
            guard let day else { return "일정 없음" }
            return isToday ? "오늘 \(DeploySchedule.hourLabel)" : DeploySchedule.label(.on(day))
        }
    }

    /// 앱들을 배포 날로 묶는다 — 가까운 날부터. 오늘 자리와 놓친 날(오늘 밤 함께 나감)은 한 묶음이고,
    /// 일정에 없는 앱은 맨 아래. 묶음 안의 순서는 받은 순서 그대로다. 콘솔 목록과 메뉴바가 같은 묶음을 쓴다.
    func days(_ statuses: [AppStatus], now: Date = Date()) -> [Day] {
        let today = Calendar.current.startOfDay(for: now)
        var byDay: [Date?: [AppStatus]] = [:]
        for st in statuses {
            let day: Date?
            switch st.due(in: self, now: now) {
            case .today?, .catchUp?: day = today
            case .on(let d)?: day = d
            case nil: day = nil
            }
            byDay[day, default: []].append(st)
        }
        return byDay.map { Day(day: $0.key, apps: $0.value) }.sorted { $0.id < $1.id }
    }
}

extension AppStatus {
    func due(in schedule: DeploySchedule, now: Date = Date()) -> DeploySchedule.Due? {
        schedule.due(bundleId: bundleId, lastDeploy: lastDeployAt, inReview: inReview, now: now)
    }
}
