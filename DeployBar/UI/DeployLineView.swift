import SwiftUI
import AppKit

// 배포 줄 한 장: 지금 빌드 → 뒤에서 마무리 → 줄 선 앱 → 오늘 끝난 것.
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
                header
                if let job = building { nowRow(job) }
                ForEach(finishing, id: \.title) { finishingRow($0) }
                waitingRows
                finishedRows
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.03))
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "tray.full").font(.system(size: 11, weight: .semibold)).foregroundStyle(ink)
            Text("배포 줄").font(.caption.weight(.semibold))
                .help("맨 앞 숫자는 오늘 배포가 나간(나갈) 순서입니다")
            Text("빌드 \(building == nil ? 0 : 1) · 마무리 \(finishing.count) · 대기 \(waiting.count) · 오늘 끝 \(finished.count)")
                .font(.caption.monospacedDigit()).foregroundStyle(ink)
            Spacer(minLength: 0)
        }
    }

    /// 맨 앞 칸: 오늘 몇 번째로 나간(나갈) 배포인가
    private func num(_ n: Int?) -> some View {
        Text(n.map(String.init) ?? "").font(.caption2.monospacedDigit()).foregroundStyle(dim)
            .frame(width: 18, alignment: .trailing)
    }
    private func num(_ job: Job) -> some View { num(job.logFile.flatMap { store.lineOrder[$0.path] }) }

    private func name(_ job: Job) -> String { job.title.components(separatedBy: " · ").dropFirst().joined(separator: " · ") }

    private func nowRow(_ job: Job) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            num(job)
            ProgressView().controlSize(.mini).scaleEffect(0.8).frame(width: 13)
            Text(name(job)).font(.caption.weight(.semibold)).lineLimit(1)
            Text("시험 · 빌드 중").font(.caption2).foregroundStyle(ink)
            Spacer(minLength: 0)
        }
    }

    private func finishingRow(_ job: Job) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            num(job)
            Image(systemName: "icloud.and.arrow.up").font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.blue).frame(width: 13)
            Text(name(job)).font(.caption).lineLimit(1)
            Text("업로드 · 애플 처리 · 심사 제출").font(.caption2).foregroundStyle(.blue)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var waitingRows: some View {
        let limit = compact ? 4 : 10
        let shown = showAllWaiting ? waiting : Array(waiting.prefix(limit))
        let started = store.lineOrder.count   // 줄 선 배포는 이미 시작한 것들 뒤 번호
        ForEach(Array(shown.enumerated()), id: \.element.id) { i, w in
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                num(started + i + 1)
                Image(systemName: "hourglass").font(.system(size: 9)).foregroundStyle(dim).frame(width: 13)
                Text(w.label).font(.caption).foregroundStyle(ink).lineLimit(1)
                if w.atFront { Text("빌드 차례 기다림").font(.caption2).foregroundStyle(.orange) }
                Spacer(minLength: 0)
            }
        }
        if waiting.count > limit {
            Button(showAllWaiting ? "접기" : "외 \(waiting.count - limit)개 더 보기") { showAllWaiting.toggle() }
                .buttonStyle(.plain).font(.caption).foregroundStyle(.blue).padding(.leading, 20)
        }
    }

    @ViewBuilder private var finishedRows: some View {
        let limit = compact ? 4 : 8
        let shown = showAllFinished ? finished : Array(finished.prefix(limit))
        ForEach(shown) { f in
            Button { NSWorkspace.shared.open(URL(fileURLWithPath: f.id)) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    num(store.lineOrder[f.id])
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
        if finished.count > limit {
            Button(showAllFinished ? "접기" : "오늘 끝난 것 \(finished.count - limit)개 더 보기") { showAllFinished.toggle() }
                .buttonStyle(.plain).font(.caption).foregroundStyle(.blue).padding(.leading, 20)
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
