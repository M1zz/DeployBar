import SwiftUI
import AppKit

// 배포 큐: 지금 → 다음 → 다다음 … 순서 목록 하나. 오늘 끝난 것은 한 줄로 접어 둔다.
//
// DeployQueueView 는 "배포 하나 안의 플랫폼 바퀴" 를 보여 준다. 이쪽은 그 바깥 —
// 여러 앱을 연달아 낼 때 줄 전체가 어디까지 왔는지를 보여 준다. 아무것도 없으면 그리지 않는다.
struct DeployLineView: View {
    @EnvironmentObject var store: Store
    var compact = false
    @State private var showAllWaiting = false
    @State private var showAllFinished = false

    private let ink = Color.primary.opacity(0.78)
    private let dim = Color.primary.opacity(0.55)

    private var building: Job? { store.busy ? store.job : nil }
    private var finishing: [Job] { store.finishing.values.sorted { $0.title < $1.title } }
    /// 줄 맨 앞이 DeployBar 에서 이미 도는 중이면 '지금' 에 보이므로 여기서는 뺀다
    private var waiting: [DeployLine.Waiting] {
        store.line.waiting.filter { !($0.atFront && store.busy) }
    }
    private var finished: [DeployLine.Finished] { store.line.finished }
    private var isEmpty: Bool { building == nil && finishing.isEmpty && waiting.isEmpty && finished.isEmpty }

    var body: some View {
        if !isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: "tray.full").font(.system(size: 11, weight: .semibold)).foregroundStyle(ink)
                    Text("배포 큐").font(.caption.weight(.semibold))
                    Spacer(minLength: 0)
                }
                // 순서 목록 하나: 지금 → (뒤에서 마무리) → 다음 → 다다음 → …
                if let job = building { row("지금", name(job), note: "시험 · 빌드 중", strong: true) }
                ForEach(finishing, id: \.title) { row("마무리", name($0), note: "애플에 올리고 심사 제출 중") }
                waitingRows
                if building == nil && finishing.isEmpty && waiting.isEmpty {
                    Text("줄 선 배포가 없습니다").font(.caption).foregroundStyle(dim)
                }
                finishedRows
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.03))
        }
    }

    private func name(_ job: Job) -> String { job.title.components(separatedBy: " · ").dropFirst().joined(separator: " · ") }

    /// 한 줄: 차례 · 앱 이름 · (한마디)
    private func row(_ turn: String, _ name: String, note: String = "", strong: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(turn).font(.caption2.weight(strong ? .semibold : .regular))
                .foregroundStyle(strong ? Color.accentColor : dim)
                .frame(width: 46, alignment: .trailing)
            Text(name).font(.caption.weight(strong ? .semibold : .regular)).foregroundStyle(ink).lineLimit(1)
            if !note.isEmpty { Text(note).font(.caption2).foregroundStyle(dim).lineLimit(1) }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var waitingRows: some View {
        let limit = compact ? 5 : 12
        let shown = showAllWaiting ? waiting : Array(waiting.prefix(limit))
        ForEach(Array(shown.enumerated()), id: \.element.id) { i, w in
            row(DeployLine.turn(i), w.label)
        }
        if waiting.count > limit {
            Button(showAllWaiting ? "접기" : "외 \(waiting.count - limit)개 더 보기") { showAllWaiting.toggle() }
                .buttonStyle(.plain).font(.caption).foregroundStyle(.blue).padding(.leading, 54)
        }
    }

    /// 오늘 끝난 것은 한 줄로 접어 둔다 — 누르면 펼친다
    @ViewBuilder private var finishedRows: some View {
        if !finished.isEmpty {
            let bad = finished.filter { $0.kind != .ok }.count
            Button { showAllFinished.toggle() } label: {
                HStack(spacing: 5) {
                    Image(systemName: showAllFinished ? "chevron.down" : "chevron.right").font(.system(size: 8, weight: .bold))
                    Text("오늘 끝난 것 \(finished.count)건" + (bad > 0 ? " · 확인할 것 \(bad)" : ""))
                        .font(.caption)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(bad > 0 ? Color.orange : dim)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showAllFinished {
                ForEach(finished) { f in
                    Button { NSWorkspace.shared.open(URL(fileURLWithPath: f.id)) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Image(systemName: icon(f.kind)).font(.system(size: 9, weight: .bold))
                                .foregroundStyle(color(f.kind)).frame(width: 13)
                            Text(f.title).font(.caption).foregroundStyle(ink).lineLimit(1)
                            Text(f.time).font(.caption2.monospacedDigit()).foregroundStyle(dim)
                            if f.kind != .ok {
                                Text(f.note).font(.caption2).foregroundStyle(color(f.kind)).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(f.note + "\n누르면 로그를 엽니다")
                }
            }
        }
    }

    private func icon(_ k: DeployLine.Finished.Kind) -> String {
        switch k {
        case .ok: return "checkmark"
        case .incomplete: return "exclamationmark.triangle.fill"
        case .failed: return "xmark"
        }
    }
    private func color(_ k: DeployLine.Finished.Kind) -> Color {
        switch k {
        case .ok: return .green
        case .incomplete: return .orange
        case .failed: return .red
        }
    }
}
