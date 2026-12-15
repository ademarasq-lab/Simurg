import Foundation
import MultipeerConnectivity

protocol SimurgMeshFrameDelegate: AnyObject {
    func onPeerConnected(ephemeralId: String)
    func onPeerDisconnected(ephemeralId: String)
    func onFrameReceived(from ephemeralId: String, data: Data)
}

final class SimurgMultipeerTransport: NSObject {
    private static let serviceType = "simurg-mesh"

    private var localPeerId: MCPeerID?
    private var session: MCSession?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var activePeers: [String: MCPeerID] = [:]

    weak var delegate: SimurgMeshFrameDelegate?

    func start(ephemeralTokenHex: String) {
        stop()
        let peerId = MCPeerID(displayName: ephemeralTokenHex)
        let session = MCSession(peer: peerId, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self

        let advertiser = MCNearbyServiceAdvertiser(peer: peerId, discoveryInfo: nil, serviceType: Self.serviceType)
        advertiser.delegate = self

        let browser = MCNearbyServiceBrowser(peer: peerId, serviceType: Self.serviceType)
        browser.delegate = self

        self.localPeerId = peerId
        self.session = session
        self.advertiser = advertiser
        self.browser = browser

        advertiser.startAdvertisingPeer()
        browser.startBrowsingForPeers()
    }

    func sendFrame(to ephemeralId: String, data: Data) throws {
        guard let session = session, let target = activePeers[ephemeralId] else { return }
        try session.send(data, toPeers: [target], with: .reliable)
    }

    func stop() {
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        session?.disconnect()
        advertiser = nil
        browser = nil
        session = nil
        activePeers.removeAll()
    }
}

extension SimurgMultipeerTransport: MCNearbyServiceAdvertiserDelegate {
    func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser,
        didReceiveInvitationFromPeer peerID: MCPeerID,
        withContext context: Data?,
        invitationHandler: @escaping (Bool, MCSession?) -> Void
    ) {
        invitationHandler(true, session)
    }
}

extension SimurgMultipeerTransport: MCNearbyServiceBrowserDelegate {
    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        guard let session = session, let local = localPeerId else { return }
        if local.displayName < peerID.displayName {
            browser.invitePeer(peerID, to: session, withContext: nil, timeout: 12)
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        activePeers.removeValue(forKey: peerID.displayName)
    }
}

extension SimurgMultipeerTransport: MCSessionDelegate {
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        let id = peerID.displayName
        switch state {
        case .connected:
            activePeers[id] = peerID
            delegate?.onPeerConnected(ephemeralId: id)
        case .notConnected:
            activePeers.removeValue(forKey: id)
            delegate?.onPeerDisconnected(ephemeralId: id)
        case .connecting:
            break
        @unknown default:
            break
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        delegate?.onFrameReceived(from: peerID.displayName, data: data)
    }

    func session(_ session: MCSession, didReceive stream: InputStream, withName: String, fromPeer: MCPeerID) {}
    func session(_ session: MCSession, didStartReceivingResourceWithName: String, fromPeer: MCPeerID, with: Progress) {}
    func session(_ session: MCSession, didFinishReceivingResourceWithName: String, fromPeer: MCPeerID, at: URL?, withError: Error?) {}
}
