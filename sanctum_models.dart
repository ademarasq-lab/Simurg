enum DeliveryRoute {
  bleMesh,
  wifiDirect,
  loraBridge,
  torOnion,
  queuedOffline,
}

enum PeerTrustState {
  verifiedSeal,
  unverifiedRootCa,
  keyMismatchAlert,
}

class SanctumMessage {
  final String id;
  final String body;
  final bool isOutgoing;
  final DateTime createdAtUtc;
  final DateTime? expiresAtUtc;
  final DeliveryRoute route;
  final int hopCount;

  const SanctumMessage({
    required this.id,
    required this.body,
    required this.isOutgoing,
    required this.createdAtUtc,
    this.expiresAtUtc,
    required this.route,
    this.hopCount = 0,
  });
}

class PeerIdentitySummary {
  final String alias;
  final String fingerprintShort;
  final List<String> safetyBlocks12;
  final PeerTrustState trustState;
  final String myPairingQrPayload;

  const PeerIdentitySummary({
    required this.alias,
    required this.fingerprintShort,
    required this.safetyBlocks12,
    required this.trustState,
    required this.myPairingQrPayload,
  });
}

abstract class SimurgSanctumController {
  Stream<List<SanctumMessage>> watchMessages(String peerFingerprint);
  Future<void> sendEncryptedMessage({
    required String peerFingerprint,
    required String plaintext,
    Duration? selfDestructAfter,
  });
  Future<void> purgeExpiredMessage(String messageId);
  Future<List<String>> verifyScannedQrAndComputeSafetyBlocks(String rawQrPayload);
  Future<void> commitVerifiedPeerSeal(String peerFingerprint);
}
