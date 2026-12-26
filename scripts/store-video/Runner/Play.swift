import XCTest

/// 장면 파일(plays/<앱>.json)대로 설치된 앱을 움직인다. 앱 코드는 건드리지 않는다.
/// 동작: ["wait", 초] · ["tap", 이름표나 식별자, (순번)] · ["has", 이름 일부, …] · ["at", x, y] · ["drag", x1, y1, x2, y2, (속도)]
///       · ["type", 글] · ["back"] · ["hold", x, y, 초]     (x · y 는 화면 비율 0~1)
/// "setup" 은 녹화에 안 남는 준비 동작이다.
@MainActor
final class Play: XCTestCase {
    func testPlay() throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        let path = try XCTUnwrap(env["PLAY"])
        let play = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as? [String: Any])
        let marker = XCUIApplication()
        let app = XCUIApplication(bundleIdentifier: play["bundle"] as! String)
        app.launchArguments = play["args"] as? [String] ?? []
        app.launchEnvironment = play["env"] as? [String: String] ?? [:]
        app.launch()
        Thread.sleep(forTimeInterval: play["settle"] as? Double ?? 5)
        // 허용 창(알림 · 마이크 …)은 녹화 전에 닫는다. 이 기기는 녹화 전용이라 모두 허용한다.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<5 {
            let buttons = springboard.alerts.firstMatch.buttons
            guard buttons.firstMatch.waitForExistence(timeout: 1) else { break }
            buttons.element(boundBy: buttons.count - 1).tap()
            Thread.sleep(forTimeInterval: 1)
        }
        try run(play["setup"], app)
        if env["PLAY_DUMP"] == "1" { print("TREE\n" + app.debugDescription + "\nENDTREE") }
        // 표시 화면에서 바로 앱으로 가면 왼쪽 위에 돌아가기 표시가 남는다. 홈을 거쳐 간다.
        marker.launch()
        Thread.sleep(forTimeInterval: 1.5)
        let pinkEnds = Date()
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1)
        app.activate()
        Thread.sleep(forTimeInterval: 1.5)
        let start = Date()
        try run(play["steps"], app)
        let end = Date()
        if env["PLAY_DUMP"] == "1" { print("TREE\n" + app.debugDescription + "\nENDTREE") }
        let back = Date()
        marker.activate()                    // 끝에도 표시. 녹화 시계와 이쪽 시계가 어긋난 만큼 맞춘다
        _ = marker.wait(for: .runningForeground, timeout: 5)
        print("CUT \(start.timeIntervalSince(pinkEnds)) \(end.timeIntervalSince(pinkEnds)) \(back.timeIntervalSince(pinkEnds))")
        Thread.sleep(forTimeInterval: 1.5)
    }

    private func run(_ steps: Any?, _ app: XCUIApplication) throws {
        for step in steps as? [[Any]] ?? [] {
            let n = step.dropFirst().compactMap { ($0 as? NSNumber)?.doubleValue }
            func point(_ x: Double, _ y: Double) -> XCUICoordinate { app.coordinate(withNormalizedOffset: .init(dx: x, dy: y)) }
            switch step[0] as! String {
            case "wait": Thread.sleep(forTimeInterval: n[0])
            case "at": point(n[0], n[1]).tap()
            case "double": point(n[0], n[1]).doubleTap()
            case "hold": point(n[0], n[1]).press(forDuration: n[2])
            case "drag":
                point(n[0], n[1]).press(forDuration: 0.05, thenDragTo: point(n[2], n[3]),
                                        withVelocity: .init(n.count > 4 ? n[4] : 500), thenHoldForDuration: 0)
            case "type": app.typeText(step[1] as! String)
            case "back": app.navigationBars.buttons.firstMatch.tap()
            case "has":      // 이름의 일부만 아는 카드. 글이 길어 높이가 언어마다 다를 때 좌표 대신 쓴다
                let any = NSCompoundPredicate(orPredicateWithSubpredicates: step.dropFirst().map { NSPredicate(format: "label CONTAINS %@", $0 as! String) })
                let card = app.buttons.matching(any).firstMatch
                guard card.waitForExistence(timeout: 6) else {
                    print("TREE\n" + app.debugDescription + "\nENDTREE")
                    return XCTFail("없음: \(step.dropFirst())")
                }
                card.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).tap()
            case "tap":
                let names = step[1] as? [String] ?? [step[1] as! String]      // 같은 영어 글의 번역이 여럿일 수 있다
                let found = app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN %@ OR label IN %@", names, names))
                let element = found.element(boundBy: Int(n.first ?? 0))
                guard element.waitForExistence(timeout: 6) else {
                    print("TREE\n" + app.debugDescription + "\nENDTREE")
                    return XCTFail("없음: \(names)")
                }
                let middle = CGPoint(x: element.frame.midX, y: element.frame.midY)
                if element.isHittable || !app.frame.contains(middle) { element.tap() } else { element.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).tap() }
            default: XCTFail("모르는 동작: \(step)")
            }
        }
    }
}
