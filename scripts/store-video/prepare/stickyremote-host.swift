// 타이머 리모컨 녹화용 가짜 Mac. 진짜 맥 앱 대신 리모컨의 명령을 받아 타이머를 움직인다. 화면에는 아무것도 띄우지 않고 3분 뒤 스스로 꺼진다.
// 앱 레포의 Shared/RemoteProtocol.swift 와 함께 컴파일한다.
import Foundation
import MultipeerConnectivity

final class Host: NSObject, MCNearbyServiceAdvertiserDelegate, MCSessionDelegate {
    let me = MCPeerID(displayName: "MacBook Pro")
    lazy var session = MCSession(peer: me, securityIdentity: nil, encryptionPreference: .required)
    lazy var advertiser = MCNearbyServiceAdvertiser(peer: me, discoveryInfo: [RemoteService.DiscoveryKey.hostID: "store-video-host"], serviceType: RemoteService.type)
    let desktop = RemoteDesktop(aspect: 2.84, screens: [
        RemoteScreen(id: 0, x: 0, y: 0.143, width: 0.37, height: 0.68, isMain: false),
        RemoteScreen(id: 1, x: 0.37, y: 0, width: 0.63, height: 1, isMain: true)])
    var timers = [Host.timer("15m", 900, left: 522)]

    static func timer(_ name: String, _ target: Double, left: Double) -> RemoteTimer {
        RemoteTimer(id: UUID(), name: name, remaining: left, target: target, isRunning: true, isFinished: false, isHidden: false,
                    isPomodoro: false, phaseTitle: nil, cycleNumber: 1, size: "L", theme: "system",
                    placement: RemotePlacement(x: 0.879, y: 0.098, widthRatio: 0.074, heightRatio: 0.11, screenID: 1))
    }

    func start() {
        session.delegate = self
        advertiser.delegate = self
        advertiser.startAdvertisingPeer()
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            for i in self.timers.indices where self.timers[i].isRunning { self.timers[i].remaining = max(0, self.timers[i].remaining - 1) }
            self.push()
        }
    }

    func push() {
        guard !session.connectedPeers.isEmpty,
              let data = try? RemotePacket.state(RemoteState(hostName: "MacBook Pro", timers: timers, desktop: desktop, hostTier: "pro")).encoded() else { return }
        try? session.send(data, toPeers: session.connectedPeers, with: .reliable)
    }

    func run(_ command: RemoteCommand) {
        func edit(_ id: UUID, _ change: (inout RemoteTimer) -> Void) { if let i = timers.firstIndex(where: { $0.id == id }) { change(&timers[i]) } }
        switch command {
        case .toggleRun(let id): edit(id) { $0.isRunning.toggle() }
        case .addSeconds(let id): edit(id) { $0.remaining += 30 }
        case .subtractSeconds(let id): edit(id) { $0.remaining = max(0, $0.remaining - 30) }
        case .reset(let id): edit(id) { $0.remaining = $0.target }
        case .setSize(let id, let size): edit(id) { $0.size = size }
        case .cycleTheme(let id): edit(id) { $0.theme = $0.theme == "system" ? "dark" : "system" }
        case .toggleHidden(let id): edit(id) { $0.isHidden.toggle() }
        case .align(let id): edit(id) { $0.placement?.x = 0.879; $0.placement?.y = 0.098 }
        case .moveWidget(let id, let x, let y): edit(id) { $0.placement?.x = x; $0.placement?.y = y; $0.placement?.screenID = x < 0.37 ? 0 : 1 }
        case .remove(let id): timers.removeAll { $0.id == id }
        case .addPreset(let seconds, let name): timers.append(Host.timer(name, seconds, left: seconds))
        case .requestState: break
        }
        push()
    }

    func advertiser(_ a: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer p: MCPeerID, withContext c: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        invitationHandler(true, session)
    }
    func advertiser(_ a: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) { print("광고 실패", error) }
    func session(_ s: MCSession, peer: MCPeerID, didChange state: MCSessionState) { print("연결 상태", state.rawValue); DispatchQueue.main.async { self.push() } }
    func session(_ s: MCSession, didReceive data: Data, fromPeer p: MCPeerID) {
        guard case .command(let command)? = try? RemotePacket.decode(data) else { return }
        DispatchQueue.main.async { self.run(command) }
    }
    func session(_ s: MCSession, didReceive stream: InputStream, withName n: String, fromPeer p: MCPeerID) {}
    func session(_ s: MCSession, didStartReceivingResourceWithName n: String, fromPeer p: MCPeerID, with progress: Progress) {}
    func session(_ s: MCSession, didFinishReceivingResourceWithName n: String, fromPeer p: MCPeerID, at url: URL?, withError e: Error?) {}
}

@main enum Main {
    static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        let host = Host()
        host.start()
        RunLoop.main.run(until: Date().addingTimeInterval(180))
    }
}
