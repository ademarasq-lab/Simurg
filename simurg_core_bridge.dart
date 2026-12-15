enum VaultAccessResult {
  normalMember,
  founderSovereign,
  duressWipedDecoy,
  denied,
}

enum SimurgNodeRole {
  founderRoot,
  authorizedMember,
  relayOnly,
}

class IssuedInviteCertificate {
  final String memberFingerprint;
  final SimurgNodeRole role;
  final DateTime expiresAt;
  final String qrPayloadBase64;

  const IssuedInviteCertificate({
    required this.memberFingerprint,
    required this.role,
    required this.expiresAt,
    required this.qrPayloadBase64,
  });
}

class DecryptedAuditRecord {
  final String packetIdShort;
  final String channelTag;
  final String senderFingerprint;
  final String recipientFingerprint;
  final String decryptedPreview;
  final DateTime timestampUtc;

  const DecryptedAuditRecord({
    required this.packetIdShort,
    required this.channelTag,
    required this.senderFingerprint,
    required this.recipientFingerprint,
    required this.decryptedPreview,
    required this.timestampUtc,
  });
}

class MirageTelemetrySnapshot {
  final double decoyLat;
  final double decoyLon;
  final double reportedAccuracyM;
  final double headingDeg;
  final double speedMps;
  final String observerHashShort;
  final DateTime nextAnchorRotationUtc;

  const MirageTelemetrySnapshot({
    required this.decoyLat,
    required this.decoyLon,
    required this.reportedAccuracyM,
    required this.headingDeg,
    required this.speedMps,
    required this.observerHashShort,
    required this.nextAnchorRotationUtc,
  });
}

abstract class SimurgCoreBridge {
  Future<VaultAccessResult> evaluateVaultPin(String pin);
  Future<VaultAccessResult> unlockWithBiometrics();
  Future<IssuedInviteCertificate> issueInviteCertificate({
    required SimurgNodeRole role,
    required Duration validity,
  });
  Future<void> revokeNodeFingerprint(String fingerprint);
  Future<List<DecryptedAuditRecord>> fetchFounderAuditFeed();
  Future<MirageTelemetrySnapshot> synthesizeMirageDecoy({
    required double queriedLat,
    required double queriedLon,
    required String observerLabel,
    required double minOffsetMeters,
    required double maxOffsetMeters,
  });
  Future<void> rotateMirageEpochSecret();
}
