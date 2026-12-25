import SwiftUI

/// 온통 분홍인 화면. 녹화에서 앱 장면의 앞뒤를 표시한다.
@main struct Marker: App {
    var body: some Scene {
        WindowGroup { Color(red: 1, green: 0, blue: 1).ignoresSafeArea().statusBarHidden().persistentSystemOverlays(.hidden) }
    }
}
