import Foundation

// 검색 결과 영상 보기 — 배포가 심사에 내기 직전에 저절로 하는 검사를 따로 불러 본다. 읽기만 한다.
//
//   --searchvideo <앱>
//   --selftest-searchvideo
extension CLI {
    static let searchVideoFlags: Set<String> = ["--searchvideo", "--selftest-searchvideo"]
    static let searchVideoUsage = """

      --searchvideo <앱>         스토어의 언어마다 레포의 검색 결과 영상과 미리보기 영상이 올라가 있는지 (읽기만 · 배포 때도 제출 직전에 저절로)
      --selftest-searchvideo     그 판단 규칙 검증
    """

    static func runSearchVideoIfRequested() {
        let a = CommandLine.arguments
        if a.contains("--selftest-searchvideo") { selftest() }
        guard let i = a.firstIndex(of: "--searchvideo") else { return }
        let name = a.count > i + 1 ? a[i + 1] : ""
        let apps = AppRepo.registry()
        guard !name.isEmpty, let app = apps.first(where: { $0.name == name }) ?? apps.first(where: { $0.name.contains(name) }) else {
            print("앱을 찾지 못했습니다: \(name)"); exit(1)
        }
        let sem = DispatchSemaphore(value: 0)
        var code: Int32 = 0
        Task.detached {
            do {
                let info = try AppRepo.buildSettings(AppRepo.resolve(app))
                guard let id = try await ASCClient.appId(bundleId: info.bundleId),
                      let v = try await ASCClient.appStoreVersions(appId: id, platform: info.platform).first else {
                    print("App Store Connect 에서 버전을 찾지 못했습니다"); code = 1; sem.signal(); return
                }
                print("\(app.name) v\(v.versionString) · \(ASCState.label(v.state) ?? v.state)")
                let r = try await SearchVideo.check(app.path, versionId: v.id)
                SearchVideo.lines(r).forEach { print("   \($0)") }
                if !r.wrong.isEmpty { code = 1 }
                // 미리보기 영상도 같이 본다. 레포에 있는 파일이 이름 · 크기까지 같게 올라가 있고 처리가 끝났는지
                let p = try await StorePublish.previewsInStore(app.path, versionId: v.id)
                if p.total > 0 {
                    print("   \(p.missing.isEmpty ? "✅" : "❌") 미리보기 영상 — 레포의 \(p.total)개 언어 가운데 \(p.total - p.missing.count)개가 올라가 있습니다")
                    if !p.missing.isEmpty { print("      빠진 언어: \(p.missing.map { Locales.displayName($0) }.joined(separator: ", "))"); code = 1 }
                }
            } catch { print("❌ \(error.localizedDescription)"); code = 1 }
            sem.signal()
        }
        sem.wait()
        exit(code)
    }

    /// 지키려는 것: 영상이 있어야 할 칸에 그림 · 빈칸 · 옛 영상 · 실패한 영상이 있으면 반드시 잡고, 레포에 없으면 막지 않는다.
    private static func selftest() -> Never {
        var bad = 0
        func asset(_ kind: ASCClient.MediaKind, _ ref: String, _ state: String) -> ASCClient.LibraryAsset {
            .init(kind: kind, id: "1", fileName: "search", fileSize: 1, referenceName: ref, state: state, stateDetail: nil, specId: nil)
        }
        func check(_ name: String, _ got: SearchVideo.State, _ ok: (SearchVideo.State) -> Bool) {
            if !ok(got) { bad += 1 }
            print("\(ok(got) ? "✅" : "❌") \(name) → \(got)")
        }
        let wrong: (SearchVideo.State) -> Bool = { if case .wrong = $0 { return true } else { return false } }
        check("같은 영상", SearchVideo.judge(reference: "a", placed: asset(.video, "a", "PREPARE_FOR_SUBMISSION"))) { $0 == .live }
        check("승인된 같은 영상", SearchVideo.judge(reference: "a", placed: asset(.video, "a", "APPROVED"))) { $0 == .live }
        check("처리 중", SearchVideo.judge(reference: "a", placed: asset(.video, "a", "UPLOAD_COMPLETE"))) { $0 == .processing }
        check("그림이 걸림", SearchVideo.judge(reference: "a", placed: asset(.image, "a", "APPROVED")), wrong)
        check("빈칸", SearchVideo.judge(reference: "a", placed: nil), wrong)
        check("옛 영상", SearchVideo.judge(reference: "a", placed: asset(.video, "b", "APPROVED")), wrong)
        check("처리 실패", SearchVideo.judge(reference: "a", placed: asset(.video, "a", "FAILED")), wrong)
        check("레포에 영상 없음", SearchVideo.judge(reference: nil, placed: asset(.image, "a", "APPROVED"))) { $0 == .none }
        check("레포에서 지운 영상이 스토어에 있음", SearchVideo.judge(reference: nil, placed: asset(.video, "a", "APPROVED"))) { $0 == .live }
        check("레포에서 지운 영상을 애플이 거절", SearchVideo.judge(reference: nil, placed: asset(.video, "a", "REJECTED")), wrong)
        for (name, placed, keep) in [("스토어 영상 지킴", asset(.video, "a", "APPROVED"), true), ("거절된 영상은 안 지킴", asset(.video, "a", "REJECTED"), false),
                                     ("스토어 그림은 바꿈", asset(.image, "a", "APPROVED"), false), ("빈칸은 채움", nil, false)]
            as [(String, ASCClient.LibraryAsset?, Bool)] {
            let ok = StorePublish.keepsStoreVideo(placed) == keep
            if !ok { bad += 1 }
            print("\(ok ? "✅" : "❌") \(name)")
        }
        print(bad == 0 ? "\n✅ 모두 통과" : "\n❌ \(bad)개 실패")
        exit(bad == 0 ? 0 : 1)
    }
}
