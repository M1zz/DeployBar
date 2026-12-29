import SwiftUI
import AppKit

// 메뉴바는 창의 축소판이 아니다.
//
// 예전엔 MenuBarExtra 안에 ContentView 를 그대로 넣었다. 그래서 메뉴바를 눌러도
// 창에 있는 것과 글자 하나까지 같은 화면이 나왔고, 31개 카드가 좁은 팝오버에
// 그대로 들어가 스크롤만 길어졌다. 창이 이미 열려 있으면 메뉴바를 누를 이유가 없었다.
//
// 두 표면은 답해야 할 질문이 다르다.
//   창    — "무엇을 어떻게 고치나" (체크리스트·순서·릴리즈노트·로그 전문)
//   메뉴바 — "지금 뭐가 돌고 있고, 내가 지금 누를 게 있나"
//
// 그래서 여기엔 **지금 당장 할 수 있는 것과 지금 돌아가는 것**만 둔다.
// 고르고 읽고 편집하는 일은 전부 창으로 보낸다.
struct MenuBarPanel: View {
    @EnvironmentObject var store: Store
    @Environment(\.openWindow) private var openWindow

    /// 심사 현황은 몇 줄이면 충분하다 — 그 이상은 창의 몫이다
    private static let maxRows = 6

    private var ready: [AppStatus] { store.statuses.filter { $0.deployable } }
    private var blocked: [AppStatus] { store.statuses.filter(AppFilter.blocked.matches) }
    private var reviewing: [AppStatus] { store.statuses.filter(\.inReview) }
    private var busy: Bool { store.busy }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            // 줄 전체 — 도는 것이 없어도 줄 선 앱과 오늘 결과는 여기서 본다
            DeployLineView(compact: true)
            // 도는 동안에만 진행 화면을 보여 준다.
            // job 은 끝나도 남아 있어서, progress 유무로 가르면 지난 배포의 진행 막대가
            // 다음 배포까지 메뉴바에 눌러앉는다 — 오래된 화면은 틀린 화면이다.
            if let job = store.job, job.running {
                runningSection(job)
            } else {
                if let last = store.job {
                    if let err = last.failure {
                        stoppedBanner(stoppedPlace(last, app: err.app) + Text(" · \(err.stage) 에서 멈췄습니다"), err.title)
                    } else if case .incomplete(let why)? = last.verdict {
                        stoppedBanner(stoppedPlace(last, app: nil) + Text(" · 심사에 내지 못했습니다"), why)
                    } else if case .failed(let why)? = last.verdict {
                        stoppedBanner(stoppedPlace(last, app: nil) + Text(" · 멈췄습니다"), why)
                    }
                }
                idleSection
            }
            Divider()
            footer
        }
        .frame(width: 340)
    }

    // ── 맨 윗줄: 지금 상태 한 문장 ────────────────────────────────────
    private var header: some View {
        HStack(spacing: 8) {
            Text(headline)
                .font(.callout.weight(.semibold))
                .lineLimit(1)
            Spacer(minLength: 4)
            Button {
                Task { await store.refresh(fresh: true, pull: true) }
            } label: {
                if store.loading { ProgressView().controlSize(.small) }
                else { Image(systemName: "arrow.clockwise") }
            }
            .buttonStyle(.borderless)
            .disabled(store.loading)
            .help("상태 다시 조회")
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
    }

    // 배포 날이 일정으로 잡힌 뒤로 "지금 몇 개를 올릴 수 있나" 는 사람이 챙길 숫자가 아니다.
    // 머리말은 메뉴바 아이콘과 같은 것을 말한다 — 손댈 일이 있는가.
    private var headline: String {
        if busy { return "배포 중" }
        if store.statuses.isEmpty { return store.loading ? "앱을 찾는 중…" : "관리 중인 앱 없음" }
        let n = store.attentionCount
        if n > 0 { return "손댈 일 \(n)개" }
        return reviewing.isEmpty ? "손댈 일 없음" : "손댈 일 없음 · 심사 중 \(reviewing.count)"
    }

    // ── 배포 중: 이 화면이 존재하는 첫 번째 이유 ──────────────────────
    // 창을 닫아 놓고도 "지금 어디쯤인가" 를 알 수 있어야 메뉴바가 쓸모를 갖는다.
    @ViewBuilder private func runningSection(_ job: Job) -> some View {
        DeployQueueView(job: job, compact: true)
        DeployProgressPanel(job: job, compact: true)
        HStack(spacing: 6) {
            Button {
                open("log")
            } label: {
                Label("로그 보기", systemImage: "text.alignleft").font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderedProminent).controlSize(.small)
            Button("콘솔 열기") { open("dashboard") }
                .buttonStyle(.bordered).controlSize(.small)
            Spacer()
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
    }

    // 마지막 배포가 깨진 채로 끝났으면 그건 알고 있어야 한다.
    // 진행 화면은 사라져도 실패 사실은 남긴다 — 다음에 열었을 때 아무 일 없었던 듯하면 안 된다.
    /// 멈춘 곳의 이름 — "앱 · 플랫폼". 여러 바퀴를 돈 배포는 멈춘 바퀴의 이름을, 한 바퀴짜리는 그 앱의 플랫폼을 붙인다.
    private func stoppedPlace(_ job: Job, app: String?) -> Text {
        if let q = job.queue.first(where: { $0.state == .failed || $0.state == .incomplete }) {
            // 바퀴 이름은 "앱 · iOS" — 끝의 플랫폼을 그림으로 바꾼다
            let parts = q.label.components(separatedBy: " · ")
            if parts.count > 1, let p = parts.last.flatMap(Platform.init(rawValue:)) {
                return Text(parts.dropLast().joined(separator: " · ") + " ") + Text(Image(systemName: p.symbol))
            }
            return Text(q.label)
        }
        guard let app else { return Text(job.title) }
        guard let p = store.statuses.first(where: { $0.name == app })?.platform.flatMap(Platform.init(rawValue:))
        else { return Text(app) }
        return Text(app + " ") + Text(Image(systemName: p.symbol))
    }

    // 미완(올라갔지만 심사에 못 냄)도 같은 자리에 — 메뉴바의 ⚠ 가 무엇을 가리키는지 여기서 보여야 한다.
    @ViewBuilder private func stoppedBanner(_ title: Text, _ why: String) -> some View {
        Button { open("log") } label: {
            HStack(spacing: 7) {
                Image(systemName: "exclamationmark.octagon.fill")
                    .font(.caption).foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 1) {
                    title.font(.caption.weight(.medium)).lineLimit(1)
                    Text(why).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.10))
        }
        .buttonStyle(.plain)
        .help("로그에서 무엇이 멈췄는지 봅니다")
    }

    // ── 대기 중: 현황 ────────────────────────────────────────────────
    // 예전엔 배포 가능한 앱마다 [배포] 버튼을 늘어놨지만, 한 앱씩 고르는 일은 창에서 했다.
    // 메뉴바를 여는 이유는 "애플이 지금 무엇을 보고 있고, 그사이 무슨 일이 있었나" 다.
    // 그래서 분류별 개수 → 심사 현황 → 최근 소식 순서로 보인다. 배포는 일정이 내고, 손으로 낼 때는 콘솔에서 한다.
    @ViewBuilder private var idleSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                tile(.ready, ready.count)
                tile(.review, reviewing.count)
                tile(.blocked, blocked.count)
                tile(.done, store.statuses.filter(AppFilter.done.matches).count)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)

            if !upcoming.isEmpty {
                Divider()
                sectionTitle("배포 일정")
                ForEach(upcoming) { d in
                    HStack(spacing: 7) {
                        Text(d.title).font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(d.isToday ? Color.orange : Color.secondary)
                            .frame(width: 66, alignment: .leading)
                        // 이름을 늘어놓으면 하루 다섯 앱에 두 줄이 넘친다 — 아이콘은 한 줄에 다 들어가고 더 빨리 읽힌다.
                        HStack(spacing: 4) {
                            ForEach(d.apps) { AppIconView(status: $0, size: 20) }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 3)
                }
                Spacer().frame(height: 6)
            }

            if !reviewRows.isEmpty {
                Divider()
                sectionTitle("심사")
                ForEach(reviewRows.prefix(Self.maxRows)) { r in
                    HStack(spacing: 7) {
                        Circle().fill(r.color).frame(width: 6, height: 6)
                        Text(r.name).font(.caption.weight(.medium)).lineLimit(1)
                        if let p = r.platform {
                            // 글자("macOS")보다 그림이 한눈에 갈린다. 모르는 이름이면 글자 그대로.
                            if let sym = Platform(rawValue: p)?.symbol {
                                Image(systemName: sym).font(.caption2).foregroundStyle(.secondary).help(p)
                            } else {
                                Text(p).font(.caption2).foregroundStyle(.tertiary)
                            }
                        }
                        Text("v\(r.version)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        Text(r.label).font(.caption2.weight(.semibold)).foregroundStyle(r.color)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 3)
                }
                if reviewRows.count > Self.maxRows {
                    Button { focus(.review) } label: {
                        Text("외 \(reviewRows.count - Self.maxRows)개 — 콘솔에서 보기")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 12).padding(.vertical, 3)
                }
                Spacer().frame(height: 6)
            }

            if !store.notices.isEmpty {
                Divider()
                sectionTitle("최근 소식")
                ForEach(store.notices.prefix(3)) { n in
                    HStack(spacing: 7) {
                        Circle().fill(noticeColor(n.kind)).frame(width: 6, height: 6)
                        Text(n.title).font(.caption).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(ago(n.at)).font(.caption2).foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 3)
                }
                Spacer().frame(height: 6)
            }
        }
    }

    /// 분류 하나 — 큰 숫자와 이름. 누르면 콘솔에서 그 분류만 걸어 준다.
    private func tile(_ f: AppFilter, _ n: Int) -> some View {
        Button { focus(f) } label: {
            VStack(spacing: 1) {
                Text("\(n)").font(.title3.weight(.semibold).monospacedDigit())
                Text(f.label).font(.caption2)
            }
            .foregroundStyle(n > 0 ? f.color : Color.secondary.opacity(0.5))
            .frame(maxWidth: .infinity).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7).fill((n > 0 ? f.color : .secondary).opacity(0.09)))
        }
        .buttonStyle(.plain)
        .help("콘솔에서 \(f.label) 앱만 보기")
    }

    // 배포는 허브 캘린더가 정한 날 밤에 저절로 나간다 — 여기서는 앞으로 한 주 동안 무엇이 언제 나가는지 미리 보인다.
    // 그 뒤의 날과 일정 없는 앱은 콘솔의 몫이다 (콘솔 목록이 같은 묶음으로 전부 보인다).
    private var upcoming: [DeploySchedule.Day] {
        let cal = Calendar.current
        let end = cal.date(byAdding: .day, value: 7, to: cal.startOfDay(for: Date()))!
        return store.schedule.days(store.statuses).filter { $0.day.map { $0 < end } ?? false }
    }

    private func sectionTitle(_ t: String) -> some View {
        Text(t).font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
            .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 3)
    }

    /// 심사 현황 한 줄 — 플랫폼이 둘 이상인 앱은 플랫폼마다. 하나뿐인 앱도 플랫폼을 적는다 —
    /// 앱 이름만으로는 아이폰판이 돌려받았는지 맥판이 돌려받았는지 알 수 없다. 거부된 것이 맨 위다(할 일이 생긴 것).
    private struct ReviewRow: Identifiable {
        let name: String, platform: String?, version: String, state: String
        var id: String { "\(name)-\(platform ?? "")" }
        var label: String { ASCState.label(state) ?? state }
        var rejected: Bool { ASCState.isRejected(state) }
        var color: Color { rejected ? .red : AppFilter.review.color }
    }
    private var reviewRows: [ReviewRow] {
        var out: [ReviewRow] = []
        for st in store.statuses {
            let watch = { (s: String) in ASCState.isSubmitted(s) || ASCState.isRejected(s) }
            if let rows = st.platformRows, rows.count > 1 {
                for r in rows {
                    if let s = r.reviewState, watch(s) {
                        out.append(.init(name: st.name, platform: r.platform, version: r.reviewVersion ?? "?", state: s))
                    }
                }
            } else if let s = st.reviewState, watch(s) {
                out.append(.init(name: st.name, platform: st.platform, version: st.reviewVersion ?? "?", state: s))
            }
        }
        return out.sorted { $0.rejected && !$1.rejected }
    }

    private func noticeColor(_ k: StatusChange.Kind) -> Color {
        switch k { case .good: return .green; case .warn: return .orange; case .info: return .blue }
    }
    private func ago(_ date: Date) -> String {
        let s = Int(Date().timeIntervalSince(date))
        if s < 60 { return "방금" }
        if s < 3600 { return "\(s / 60)분 전" }
        if s < 86400 { return "\(s / 3600)시간 전" }
        return "\(s / 86400)일 전"
    }

    // ── 맨 아랫줄: 창으로 가는 문 ─────────────────────────────────────
    private var footer: some View {
        HStack(spacing: 10) {
            Button { open("dashboard") } label: {
                Label("배포 콘솔", systemImage: "macwindow").font(.caption)
            }
            .buttonStyle(.plain)
            Button { open("guide") } label: {
                Label("사용법", systemImage: "questionmark.circle").font(.caption)
            }
            .buttonStyle(.plain)
            Spacer()
            Button("종료") { NSApplication.shared.terminate(nil) }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    // 메뉴바에서 연 창은 다른 앱 뒤에 숨어 열린다 — 눌렀는데 아무 일도 안 일어난 것처럼 보인다
    //
    // 콘솔은 WindowGroup 이라 openWindow 가 부를 때마다 **새 창**을 만든다. 이미 열린 콘솔 옆에 조금씩 밀린
    // 창이 하나씩 더 생겨 화면 아래로 잘려 나갔다 — 열려 있으면 그 창을 앞으로 가져오기만 한다.
    private func open(_ id: String) {
        if id == "dashboard",
           let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("dashboard") == true }) {
            if w.isMiniaturized { w.deminiaturize(nil) }
            w.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: id)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private func focus(_ f: AppFilter) {
        store.focusFilter = f
        open("dashboard")
    }
}

// 메뉴바 아이콘 자체가 상태를 말한다.
//
// 아이콘만 있으면 눌러 보기 전에는 아무것도 알 수 없다. 메뉴바에 상주하는 이유는
// **누르지 않고도 아는 것**이라, 아이콘 옆에 둘 중 하나만 붙인다.
//   배포 중      — 지금 칸과 얼마나 왔는지 ("빌드 42%")
//   손댈 일 있음 — ⚠ 와 개수 (돌려받은 심사 · 멈춘 배포)
// 예전엔 "지금 올릴 수 있는 앱 수" 였지만, 배포 날이 일정으로 잡힌 뒤로 그 숫자는 사람이 챙길 게 아니다.
// 손댈 일이 없으면 아무것도 없다 — 늘 켜져 있는 배지는 곧 배경이 되어 아무도 안 본다.
struct MenuBarLabel: View {
    @ObservedObject var store: Store

    var body: some View {
        HStack(spacing: 3) {
            Image("MenuBarIcon").renderingMode(.template)
            if let job = store.job, job.running {
                RunningLabel(job: job)
            } else if store.attentionCount > 0 {
                Image(systemName: "exclamationmark.triangle.fill")
                Text("\(store.attentionCount)").font(.caption2.monospacedDigit())
            }
        }
    }
}

/// 배포 중의 글자. Job 을 직접 본다 — Store 는 job 이 바뀔 때만 알리고 칸이 넘어가는 것은 알리지 않는다.
private struct RunningLabel: View {
    @ObservedObject var job: Job
    @ObservedObject private var clock = MenuBarClock.shared

    var body: some View {
        Text(text).font(.caption2.monospacedDigit())
    }

    /// "빌드 42%". 끝난 칸 수(7/16)가 아니라 걸리는 시간으로 잰 몫이다 —
    /// 빌드와 애플 처리 두 칸이 전체의 대부분이라 칸 수로는 한참 멈춘 것처럼 보인다.
    /// 여러 바퀴를 도는 배포는 끝난 바퀴 수를 앞에 붙인다 ("1/3 빌드 42%").
    private var text: String {
        var parts: [String] = []
        if job.queue.count > 1 {
            let ended = job.queue.filter { [.done, .incomplete, .failed, .skipped].contains($0.state) }.count
            parts.append("\(ended)/\(job.queue.count)")
        }
        if let p = job.progress {
            if let s = p.current?.stage { parts.append(s.short) }
            parts.append("\(Int(p.fraction(now: clock.now) * 100))%")
        }
        return parts.isEmpty ? "…" : parts.joined(separator: " ")
    }
}

/// 메뉴바 글자를 움직이는 시계. 칸 하나가 몇 분씩 걸려도 % 가 살아 있게 한다.
/// 메뉴바 라벨 안에서는 TimelineView 가 다시 그려진다는 보장이 없어, 라벨이 이미 쓰는 길(ObservableObject)로 알린다.
@MainActor
final class MenuBarClock: ObservableObject {
    static let shared = MenuBarClock()
    @Published private(set) var now = Date()
    private var timer: Timer?
    private init() {
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.now = Date() }
        }
    }
}
