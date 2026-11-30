import AppKit
import SwiftUI

// 앱 아이콘 — 좁은 자리(메뉴바의 배포 일정)에서 앱 이름 대신 쓴다.
//
// 스토어에 나간 아이콘이 먼저다: 번들 ID 로 App Store 에 한 번 물어(허브의 StoreIcons 와 같은 길) 받아 두고
// 지원 폴더의 icons/ 에 남긴다. 아직 스토어에 없는 앱은 레포의 AppIcon.appiconset 에서 가장 큰 그림을 쓴다.
// 둘 다 없으면 nil — 그리는 쪽이 이름 첫 글자로 대신한다.
@MainActor
final class AppIcons: ObservableObject {
    static let shared = AppIcons()

    /// 앱 경로 → 그림
    @Published private var images: [String: NSImage] = [:]
    private var asked: Set<String> = []
    private nonisolated static var dir: URL { Config.supportDir.appendingPathComponent("icons", isDirectory: true) }
    /// 아이콘은 가끔 바뀐다 — 받아 둔 지 오래된 것은 다시 묻는다
    private nonisolated static let maxAge: TimeInterval = 14 * 86400

    func image(for status: AppStatus) -> NSImage? { images[status.path] }

    /// 아직 그림이 없는 앱의 아이콘을 구한다. 한 번 물은 앱은 이번 실행에서 다시 묻지 않는다.
    func resolve(_ statuses: [AppStatus]) async {
        let todo = statuses.filter { images[$0.path] == nil && !asked.contains($0.path) }
        guard !todo.isEmpty else { return }
        asked.formUnion(todo.map(\.path))
        try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)

        // 1) 받아 둔 것
        var missing: [AppStatus] = []
        for st in todo {
            if let id = st.bundleId, let img = Self.cached(id) { images[st.path] = img } else { missing.append(st) }
        }
        // 2) 스토어에 묻는다 (한국에 없으면 미국)
        var left = Dictionary(missing.compactMap { st in st.bundleId.map { ($0.lowercased(), st) } }, uniquingKeysWith: { a, _ in a })
        for country in ["kr", "us"] where !left.isEmpty {
            for (id, url) in await Self.lookup(Array(left.keys), country: country) {
                guard let st = left[id], let (data, _) = try? await URLSession.shared.data(from: url),
                      let img = NSImage(data: data) else { continue }
                try? data.write(to: Self.file(id))
                images[st.path] = img
                left[id] = nil
            }
        }
        // 3) 레포의 그림
        for st in missing where images[st.path] == nil {
            let path = st.path
            if let img = await Task.detached(operation: { Self.repoIcon(path) }).value { images[st.path] = img }
        }
    }

    private nonisolated static func file(_ bundleId: String) -> URL {
        dir.appendingPathComponent(bundleId.lowercased() + ".img")
    }
    private static func cached(_ bundleId: String) -> NSImage? {
        let url = file(bundleId)
        guard let at = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
              Date().timeIntervalSince(at) < maxAge else { return nil }
        return NSImage(contentsOf: url)
    }

    /// 번들 ID(소문자) → 아이콘 주소
    private nonisolated static func lookup(_ ids: [String], country: String) async -> [String: URL] {
        var c = URLComponents(string: "https://itunes.apple.com/lookup")!
        c.queryItems = [.init(name: "bundleId", value: ids.sorted().joined(separator: ",")),
                        .init(name: "country", value: country)]
        guard let url = c.url, let (data, _) = try? await URLSession.shared.data(from: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = obj["results"] as? [[String: Any]] else { return [:] }
        var out: [String: URL] = [:]
        for r in results {
            if let id = r["bundleId"] as? String, let s = r["artworkUrl100"] as? String, let u = URL(string: s) {
                out[id.lowercased()] = u
            }
        }
        return out
    }

    /// 레포에서 AppIcon.appiconset 의 가장 큰 그림. 워치 · 위젯 · 앱 클립 것은 뒤로 미룬다.
    private nonisolated static func repoIcon(_ repo: String) -> NSImage? {
        let fm = FileManager.default
        let skip: Set<String> = ["build", ".build", "DerivedData", "Pods", "node_modules", ".git"]
        var sets: [URL] = []
        var queue: [(URL, Int)] = [(URL(fileURLWithPath: repo), 0)]
        while let (d, depth) = queue.popLast() {
            for u in (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: [.isDirectoryKey])) ?? [] {
                guard (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
                      !skip.contains(u.lastPathComponent) else { continue }
                if u.pathExtension == "appiconset" { sets.append(u) }
                else if depth < 5 { queue.append((u, depth + 1)) }
            }
        }
        let minor = ["watch", "widget", "clip"]
        sets.sort { a, b in
            let am = minor.contains { a.path.lowercased().contains($0) }, bm = minor.contains { b.path.lowercased().contains($0) }
            return am == bm ? a.path < b.path : !am
        }
        for set in sets {
            let pics = ((try? fm.contentsOfDirectory(at: set, includingPropertiesForKeys: [.fileSizeKey])) ?? [])
                .filter { ["png", "jpg", "jpeg"].contains($0.pathExtension.lowercased()) }
                .max { (try? $0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0 < (try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0 }
            if let pics, let img = NSImage(contentsOf: pics) { return img }
        }
        return nil
    }
}

/// 앱 아이콘 한 칸. 그림이 없으면 이름 첫 글자. 마우스를 올리면 앱 이름.
struct AppIconView: View {
    let status: AppStatus
    var size: CGFloat = 20
    @ObservedObject private var icons = AppIcons.shared

    var body: some View {
        Group {
            if let img = icons.image(for: status) {
                Image(nsImage: img).resizable().interpolation(.high)
            } else {
                ZStack {
                    Color.secondary.opacity(0.18)
                    Text(String(status.name.prefix(1))).font(.system(size: size * 0.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
        .help(status.name)
        .accessibilityLabel(status.name)
    }
}
