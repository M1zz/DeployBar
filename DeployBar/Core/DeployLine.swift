import Foundation

// 배포 줄 전체를 한눈에 — "지금 무엇이 돌고, 무엇이 기다리고, 오늘 무엇이 끝났나".
//
// 연속 배포 중에 이 질문의 답은 세 군데에 흩어져 있었다: 지금 빌드하는 앱은 DeployBar 안에,
// 차례를 기다리는 앱은 `deploy.sh` 의 번호표 폴더에, 끝난 결과는 로그 파일에. 그래서 사람은
// 배포를 시킨 Claude 세션에 "큐 보여줘" 를 물어야 했다 (2026-12-28, 하루에 다섯 번).
// 세 곳을 읽어 한 장으로 만든다. 읽기만 하고 아무것도 바꾸지 않는다.
struct DeployLine: Equatable {
    /// 줄 선 앱의 차례를 말로 — 다음 · 다다음 · 세 번째 · 네 번째 …
    static func turn(_ i: Int) -> String {
        let words = ["다음", "다다음", "세 번째", "네 번째", "다섯 번째", "여섯 번째", "일곱 번째", "여덟 번째", "아홉 번째", "열 번째"]
        return i < words.count ? words[i] : "\(i + 1)번째"
    }

    /// `deploy.sh` 로 줄 선 배포 한 건 (번호표 순서 = 도는 순서)
    struct Waiting: Equatable, Identifiable {
        let id: Int32          // 번호표 주인 프로세스
        let label: String      // "앱" 또는 "앱 --platform ios"
        /// 배포 줄의 차례는 받았다 — DeployBar 에 넘어갔거나, 맥 번호표(빌드 차례)를 기다리는 중
        let atFront: Bool
    }
    /// 오늘 끝난 배포 한 건 (로그 파일의 마지막 판정 줄)
    struct Finished: Equatable, Identifiable {
        enum Kind { case ok, incomplete, failed }
        let id: String         // 로그 파일 경로
        let time: String       // "13:25"
        let title: String      // "질문노트"
        let kind: Kind
        let note: String       // 판정 뒤의 설명
    }
    var waiting: [Waiting] = []
    var finished: [Finished] = []

    /// `deploy.sh` 가 번호표를 두는 곳. 내용이 비어 있으면 아직 기다리는 중, 시각이 적혀 있으면 차례를 받은 것.
    static var laneDir: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/locks/deploy/queue")
    }

    static func read() -> DeployLine { DeployLine(waiting: readWaiting(), finished: readFinished()) }

    /// 번호표(이름 끝이 프로세스 번호) → 그 프로세스를 부른 `deploy.sh <앱 …>` 에서 앱 이름을 읽는다.
    static func readWaiting() -> [Waiting] {
        let fm = FileManager.default
        guard let tickets = try? fm.contentsOfDirectory(atPath: laneDir.path), !tickets.isEmpty,
              let ps = try? Shell.capture("/bin/ps", ["-axo", "pid=,ppid=,command="], timeout: 5) else { return [] }
        var parent: [Int32: Int32] = [:], command: [Int32: String] = [:]
        for line in ps.split(separator: "\n") {
            let f = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard f.count == 3, let pid = Int32(f[0]), let ppid = Int32(f[1]) else { continue }
            parent[pid] = ppid; command[pid] = String(f[2])
        }
        var out: [Waiting] = []
        for t in tickets.sorted() {
            guard let pid = t.split(separator: ".").last.flatMap({ Int32($0) }),
                  let cmd = parent[pid].flatMap({ command[$0] }),   // 죽은 번호표는 주인이 없다
                  let r = cmd.range(of: "locks/deploy.sh ") else { continue }
            let started = (try? String(contentsOf: laneDir.appendingPathComponent(t), encoding: .utf8)) ?? ""
            out.append(Waiting(id: pid,
                               label: String(cmd[r.upperBound...]).precomposedStringWithCanonicalMapping
                                   .trimmingCharacters(in: .whitespaces),
                               atFront: !started.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
        }
        return out
    }

    /// 오늘 날짜의 로그에서 "🏁 결과:" 줄이 있는 것만 — 아직 도는 배포와 점검만 한 기록은 빠진다.
    static func readFinished() -> [Finished] {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        let today = f.string(from: Date()) + "_"
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: RunLog.dir.path)) ?? [])
            .filter { $0.hasPrefix(today) && $0.hasSuffix(".log") }.sorted(by: >)
        let clock = DateFormatter(); clock.dateFormat = "HH:mm"
        var out: [Finished] = []
        for name in names {
            let url = RunLog.dir.appendingPathComponent(name)
            guard let line = tail(url).split(separator: "\n").last(where: { $0.contains("🏁 결과: ") }),
                  let r = line.range(of: "🏁 결과: ") else { continue }
            let verdict = String(line[r.upperBound...])
            let kind: Finished.Kind = verdict.hasPrefix("✅") ? .ok : verdict.hasPrefix("⚠️") ? .incomplete : .failed
            // 파일 이름: 2026-12-29_132105_App_Store_질문노트.log
            let stem = name.dropLast(4).precomposedStringWithCanonicalMapping
            let parts = stem.split(separator: "_", maxSplits: 2).map(String.init)
            guard parts.count == 3 else { continue }
            // 파일 이름의 시각은 시작한 때다 — 끝난 때(마지막으로 쓴 때)를 보인다
            let ended = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? nil
            let hm = ended.map(clock.string) ?? ""
            let title = parts[2].replacingOccurrences(of: "App_Store_", with: "")
                .replacingOccurrences(of: "_", with: " ")
            let note = verdict.split(separator: "—", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? verdict
            out.append(Finished(id: url.path, time: hm, title: title, kind: kind, note: note))
        }
        return out
    }

    /// 판정은 로그 끝에 있다 — 수 MB 짜리 빌드 로그를 다 읽지 않는다
    private static func tail(_ url: URL, bytes: UInt64 = 6000) -> String {
        guard let h = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > bytes ? size - bytes : 0)
        return String(decoding: (try? h.readToEnd()) ?? Data(), as: UTF8.self)
    }
}
