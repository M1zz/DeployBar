import Foundation

// 기본 언어 — 모든 앱의 App Store 기본 언어는 영어(미국)다 (사용자, 2026-12-01).
//
// 기본 언어는 그 나라 말 페이지가 없는 곳에서 보이는 페이지다. 한국어로 두면 한국 밖 대부분의 나라에서
// 한국어 이름 · 설명이 나온다. 배포할 때마다 보고, 아니면 영어로 바꾼다.
//
// 영어(미국) 앱 정보 페이지(이름)가 있어야 바꿀 수 있다 — 없으면 바꾸지 않고 이유를 말한다.
// 배포를 막지 않는다: 여기서 난 오류로 업로드한 빌드가 무효가 되면 안 된다.
enum PrimaryLocale {
    static let english = "en-US"

    enum Outcome: Equatable {
        case alreadyEnglish
        case changed(from: String)
        case wouldChange(from: String)
        case noEnglishPage(current: String)
        /// 애플: 기본 언어를 바꾸려면 모든 버전(플랫폼)에 그 언어 스크린샷이 다 있어야 한다
        case missingEnglishShots(current: String)
        case failed(String)

        var line: String {
            switch self {
            case .alreadyEnglish: return "기본 언어: 영어(미국) ✓"
            case .changed(let from): return "🌐 기본 언어를 \(Locales.displayName(from)) → 영어(미국) 로 바꿨습니다"
            case .wouldChange(let from): return "🌐 기본 언어가 \(Locales.displayName(from)) 입니다 — 영어(미국) 로 바꿀 차례"
            case .noEnglishPage(let current):
                return "⚠️  기본 언어가 \(Locales.displayName(current)) 인데 영어(미국) 앱 정보 페이지가 없어 바꾸지 못했습니다"
                    + " — APPSTORE.md 에 English 절을 두면 다음 배포가 페이지를 만들고 바꿉니다"
            case .missingEnglishShots(let current):
                return "⚠️  기본 언어가 \(Locales.displayName(current)) 인데 영어(미국) 스크린샷이 빠진 버전이 있어 애플이 바꿔 주지 않습니다"
                    + " — docs/screenshots 에 영어 그림을 두면 다음 배포가 올리고 바꿉니다"
            case .failed(let why): return "⚠️  기본 언어를 확인하지 못했습니다 — \(why)"
            }
        }
    }

    static func ensureEnglish(appId: String, dryRun: Bool = false) async -> Outcome {
        var current = ""
        do {
            let app = try await ASCClient.api("GET", "/v1/apps/\(appId)?fields[apps]=primaryLocale")
            current = ((app["data"] as? [String: Any])?["attributes"] as? [String: Any])?["primaryLocale"] as? String ?? ""
            if current == english { return .alreadyEnglish }
            guard let info = try await ASCClient.appInfo(appId: appId),
                  try await ASCClient.infoTexts(appInfoId: info.id).contains(where: { $0.locale == english })
            else { return .noEnglishPage(current: current) }
            if dryRun { return .wouldChange(from: current) }
            let body = try JSONSerialization.data(withJSONObject: ["data": [
                "type": "apps", "id": appId, "attributes": ["primaryLocale": english],
            ]])
            _ = try await ASCClient.api("PATCH", "/v1/apps/\(appId)", body: body)
            return .changed(from: current)
        } catch {
            let why = (error as? DeployError)?.title ?? error.localizedDescription
            return why.contains("screenshots") ? .missingEnglishShots(current: current) : .failed(why)
        }
    }
}
