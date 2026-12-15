import Flutter
import UIKit

final class SimurgNativeBridge: NSObject, FlutterStreamHandler, SimurgMeshFrameDelegate {
    private let transport = SimurgMultipeerTransport()
    private let shield = SimurgScreenShield()
    private var eventSink: FlutterEventSink?

    func register(with controller: FlutterViewController, window: UIWindow) {
        shield.attach(to: window)
        transport.delegate = self

        let methodChannel = FlutterMethodChannel(name: "simurg.native/hardware", binaryMessenger: controller.binaryMessenger)
        methodChannel.setMethodCallHandler(handleMethodCall)

        let eventChannel = FlutterEventChannel(name: "simurg.native/mesh_frames", binaryMessenger: controller.binaryMessenger)
        eventChannel.setStreamHandler(self)
    }

    private func handleMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "wrapKey":
            guard let bytes = (call.arguments as? FlutterStandardTypedData)?.data else {
                result(FlutterError(code: "BAD_ARGS", message: "Expected 32-byte key", details: nil))
                return
            }
            do {
                let wrapped = try SimurgSecureEnclave.wrapKey(plaintext32: bytes)
                result(FlutterStandardTypedData(bytes: wrapped))
            } catch {
                result(FlutterError(code: "SE_WRAP_ERR", message: "\(error)", details: nil))
            }
        case "unwrapKey":
            guard let blob = (call.arguments as? FlutterStandardTypedData)?.data else {
                result(FlutterError(code: "BAD_ARGS", message: "Expected wrapped blob", details: nil))
                return
            }
            do {
                let plain = try SimurgSecureEnclave.unwrapKey(wrappedBlob: blob)
                result(FlutterStandardTypedData(bytes: plain))
            } catch {
                result(FlutterError(code: "SE_UNWRAP_ERR", message: "\(error)", details: nil))
            }
        case "destroyHardwareKey":
            SimurgSecureEnclave.destroyHardwareKey()
            result(nil)
        case "startMesh":
            guard let token = call.arguments as? String else {
                result(FlutterError(code: "BAD_ARGS", message: "Expected ephemeral token", details: nil))
                return
            }
            transport.start(ephemeralTokenHex: token)
            result(nil)
        case "sendMeshFrame":
            guard
                let args = call.arguments as? [String: Any],
                let peerId = args["peerId"] as? String,
                let frame = (args["frame"] as? FlutterStandardTypedData)?.data
            else {
                result(FlutterError(code: "BAD_ARGS", message: "Invalid frame args", details: nil))
                return
            }
            do {
                try transport.sendFrame(to: peerId, data: frame)
                result(nil)
            } catch {
                result(FlutterError(code: "MESH_SEND_ERR", message: "\(error)", details: nil))
            }
        case "stopMesh":
            transport.stop()
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        self.eventSink = events
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        self.eventSink = nil
        return nil
    }

    func onPeerConnected(ephemeralId: String) {
        DispatchQueue.main.async { self.eventSink?(["type": "peer_connected", "peerId": ephemeralId]) }
    }

    func onPeerDisconnected(ephemeralId: String) {
        DispatchQueue.main.async { self.eventSink?(["type": "peer_disconnected", "peerId": ephemeralId]) }
    }

    func onFrameReceived(from ephemeralId: String, data: Data) {
        DispatchQueue.main.async {
            self.eventSink?([
                "type": "frame",
                "peerId": ephemeralId,
                "frame": FlutterStandardTypedData(bytes: data)
            ])
        }
    }
}
