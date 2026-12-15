import 'dart:async';
import 'dart:convert';
import 'dart:math';

import '../models/horizon_models.dart';
import '../models/sanctum_models.dart';
import 'simurg_core_bridge.dart';

class SimurgInMemoryAdapter
    implements SimurgCoreBridge, SimurgHorizonController, SimurgSanctumController {
  static const String founderPin = '248910';
  static const String memberPin = '112233';
  static const String duressPin = '991100';

  int _mirageEpochSeed = 0x51A9F321;
  bool _wipedByDuress = false;

  final _telemetryCtrl = StreamController<RadioTelemetry>.broadcast();
  final _threadsCtrl = StreamController<List<HorizonThread>>.broadcast();
  final Map<String, StreamController<List<SanctumMessage>>> _msgCtrls = {};

  final List<PeerIdentitySummary> _peers = [];
  final Map<String, List<SanctumMessage>> _messagesByPeer = {};
  final List<DecryptedAuditRecord> _auditRecords = [];

  SimurgInMemoryAdapter() {
    _seedDemoWorkspace();
  }

  void _seedDemoWorkspace() {
    final now = DateTime.now().toUtc();

    final peerA = PeerIdentitySummary(
      alias: 'Kuzey · Röle 01',
      fingerprintShort: '9F4A-22C1',
      safetyBlocks12: const [
        '9F4A', '22C1', '7E08', 'B31D',
        '44AC', '09F2', 'D81E', '6C50',
        'A12B', '33E9', 'F047', '81CA',
      ],
      trustState: PeerTrustState.verifiedSeal,
      myPairingQrPayload: 'SIMURG-V1-CERT-9F4A22C1-ED25519-VERIFIED',
    );

    final peerB = PeerIdentitySummary(
      alias: 'Vadi · LoRa 868',
      fingerprintShort: '3B8E-7104',
      safetyBlocks12: const [
        '3B8E', '7104', '19DA', 'C40F',
        '88B2', '5E13', '90FA', '2D6C',
        'E711', '64A0', '0B93', 'FA28',
      ],
      trustState: PeerTrustState.unverifiedRootCa,
      myPairingQrPayload: 'SIMURG-V1-CERT-3B8E7104-ED25519-ROOTCA',
    );

    _peers
      ..clear()
      ..addAll([peerA, peerB]);

    _messagesByPeer[peerA.fingerprintShort] = [
      SanctumMessage(
        id: 'm-102',
        body: 'BLE Mesh 2 zıplama ile ulaştı. 30 saniyelik çözülme animasyonunu test etmek için 30 SN seçip mesaj gönderebilirsiniz.',
        isOutgoing: false,
        createdAtUtc: now.subtract(const Duration(minutes: 2)),
        expiresAtUtc: now.add(const Duration(minutes: 4)),
        route: DeliveryRoute.bleMesh,
        hopCount: 2,
      ),
      SanctumMessage(
        id: 'm-101',
        body: 'Hattın sabit 4 KB zarf ve Tor .onion kör posta kutusu üzerinden senkronize edildi.',
        isOutgoing: true,
        createdAtUtc: now.subtract(const Duration(minutes: 6)),
        route: DeliveryRoute.torOnion,
      ),
    ];

    _messagesByPeer[peerB.fingerprintShort] = [
      SanctumMessage(
        id: 'm-201',
        body: 'SX1262 SF9 868.1 MHz bağlantısı 11,4 km açık görüşte doğrulandı.',
        isOutgoing: false,
        createdAtUtc: now.subtract(const Duration(minutes: 18)),
        expiresAtUtc: now.add(const Duration(minutes: 40)),
        route: DeliveryRoute.loraBridge,
        hopCount: 1,
      ),
    ];

    _auditRecords
      ..clear()
      ..addAll([
        DecryptedAuditRecord(
          packetIdShort: 'A91C40',
          channelTag: 'MESH · 2 HOP',
          senderFingerprint: '9F4A-22C1',
          recipientFingerprint: '3B8E-7104',
          decryptedPreview: 'Röle değişimi 22:00 UTC itibarıyla tamamlandı.',
          timestampUtc: now.subtract(const Duration(minutes: 9)),
        ),
        DecryptedAuditRecord(
          packetIdShort: '77F2E1',
          channelTag: 'TOR · .ONION',
          senderFingerprint: '3B8E-7104',
          recipientFingerprint: '9F4A-22C1',
          decryptedPreview: 'LoRa batarya %92, 868 MHz görev döngüsü normal.',
          timestampUtc: now.subtract(const Duration(minutes: 27)),
        ),
      ]);
  }

  @override
  Future<VaultAccessResult> evaluateVaultPin(String pin) async {
    if (pin == duressPin) {
      _wipedByDuress = true;
      _peers.clear();
      _messagesByPeer.clear();
      _auditRecords.clear();
      _emitThreads();
      return VaultAccessResult.duressWipedDecoy;
    }
    if (_wipedByDuress) return VaultAccessResult.denied;
    if (pin == founderPin) {
      _scheduleInitialEmissions();
      return VaultAccessResult.founderSovereign;
    }
    if (pin == memberPin) {
      _scheduleInitialEmissions();
      return VaultAccessResult.normalMember;
    }
    return VaultAccessResult.denied;
  }

  @override
  Future<VaultAccessResult> unlockWithBiometrics() async {
    if (_wipedByDuress) return VaultAccessResult.denied;
    _scheduleInitialEmissions();
    return VaultAccessResult.founderSovereign;
  }

  void _scheduleInitialEmissions() {
    Future.microtask(() {
      _emitTelemetry(nodes: 3, tor: true);
      _emitThreads();
    });
  }

  void _emitTelemetry({required int nodes, required bool tor}) {
    if (_telemetryCtrl.isClosed) return;
    _telemetryCtrl.add(RadioTelemetry(
      activeMeshNodes: nodes,
      wifiDirectReady: true,
      loraBridgeConnected: true,
      torOnionSynced: tor,
    ));
  }

  void _emitThreads() {
    if (_threadsCtrl.isClosed) return;
    final list = _peers.map((peer) {
      final msgs = _messagesByPeer[peer.fingerprintShort] ?? const [];
      final latest = msgs.isNotEmpty ? msgs.first : null;
      return HorizonThread(
        peer: peer,
        lastMessagePreview: latest?.body ?? 'Mühürlü kanal hazır',
        lastActivityUtc: latest?.createdAtUtc ?? DateTime.now().toUtc(),
        hasUnread: latest != null && !latest.isOutgoing,
        lastRoute: latest?.route ?? DeliveryRoute.bleMesh,
        hasAutoDestruct: latest?.expiresAtUtc != null,
      );
    }).toList();
    _threadsCtrl.add(list);
  }

  void _emitMessages(String peerFingerprint) {
    final ctrl = _msgCtrls[peerFingerprint];
    if (ctrl == null || ctrl.isClosed) return;
    ctrl.add(List<SanctumMessage>.unmodifiable(_messagesByPeer[peerFingerprint] ?? const []));
  }

  @override
  Stream<RadioTelemetry> watchRadioTelemetry() {
    Future.microtask(() => _emitTelemetry(nodes: _wipedByDuress ? 0 : 3, tor: !_wipedByDuress));
    return _telemetryCtrl.stream;
  }

  @override
  Stream<List<HorizonThread>> watchThreads() {
    Future.microtask(_emitThreads);
    return _threadsCtrl.stream;
  }

  @override
  Future<void> triggerManualSync() async {
    await Future.delayed(const Duration(milliseconds: 650));
    _emitTelemetry(nodes: _wipedByDuress ? 0 : 4, tor: true);
    _emitThreads();
  }

  @override
  Future<void> lockVaultNow() async {}

  @override
  Future<IssuedInviteCertificate> issueInviteCertificate({
    required SimurgNodeRole role,
    required Duration validity,
  }) async {
    final rng = Random.secure();
    final fp = '${_hex4(rng)}-${_hex4(rng)}';
    final rawPayload = 'SIMURG-CERT-V1|$fp|${role.name}|${DateTime.now().toUtc().add(validity).toIso8601String()}';
    return IssuedInviteCertificate(
      memberFingerprint: fp,
      role: role,
      expiresAt: DateTime.now().toUtc().add(validity),
      qrPayloadBase64: base64Encode(utf8.encode(rawPayload)),
    );
  }

  @override
  Future<void> revokeNodeFingerprint(String fingerprint) async {
    _peers.removeWhere((p) => p.fingerprintShort == fingerprint);
    _messagesByPeer.remove(fingerprint);
    _emitThreads();
  }

  @override
  Future<List<DecryptedAuditRecord>> fetchFounderAuditFeed() async {
    await Future.delayed(const Duration(milliseconds: 220));
    return List<DecryptedAuditRecord>.unmodifiable(_auditRecords);
  }

  @override
  Future<MirageTelemetrySnapshot> synthesizeMirageDecoy({
    required double queriedLat,
    required double queriedLon,
    required String observerLabel,
    required double minOffsetMeters,
    required double maxOffsetMeters,
  }) async {
    final nowSecs = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final gridLat = (queriedLat * 10.0).round();
    final gridLon = (queriedLon * 10.0).round();
    final anchorEpoch = nowSecs ~/ 21600;

    final h1 = _fnv1a('$_mirageEpochSeed|$observerLabel|$gridLat|$gridLon|$anchorEpoch|D');
    final h2 = _fnv1a('$_mirageEpochSeed|$observerLabel|$gridLat|$gridLon|$anchorEpoch|B');
    final h3 = _fnv1a('$_mirageEpochSeed|$observerLabel|DRIFT');

    final uDist = (h1 & 0xFFFFFF) / 0xFFFFFF;
    final uBear = (h2 & 0xFFFFFF) / 0xFFFFFF;
    final uDrift = (h3 & 0xFFFFFF) / 0xFFFFFF;

    final distM = minOffsetMeters + uDist * (maxOffsetMeters - minOffsetMeters);
    final bearingRad = uBear * 2 * pi;

    final anchor = _offsetPoint(queriedLat, queriedLon, distM, bearingRad);
    final phase = ((nowSecs % 3600) / 3600.0) * 2 * pi;
    final driftDist = 95.0 + 85.0 * sin(phase);
    final driftBear = (uDrift * 2 * pi + phase * 0.5) % (2 * pi);
    final decoy = _offsetPoint(anchor.$1, anchor.$2, driftDist, driftBear);

    final obsHex = h1.toRadixString(16).toUpperCase().padLeft(8, '0');
    return MirageTelemetrySnapshot(
      decoyLat: decoy.$1,
      decoyLon: decoy.$2,
      reportedAccuracyM: 14.0 + ((h2 & 0xFF) / 255.0) * 24.0,
      headingDeg: (driftBear * 180.0 / pi) % 360.0,
      speedMps: 1.1 + ((h3 & 0xFF) / 255.0) * 0.9,
      observerHashShort: '${obsHex.substring(0, 4)}-${obsHex.substring(4, 8)}',
      nextAnchorRotationUtc: DateTime.fromMillisecondsSinceEpoch((anchorEpoch + 1) * 21600 * 1000, isUtc: true),
    );
  }

  @override
  Future<void> rotateMirageEpochSecret() async {
    _mirageEpochSeed = Random.secure().nextInt(0x7FFFFFFF);
  }

  @override
  Stream<List<SanctumMessage>> watchMessages(String peerFingerprint) {
    final ctrl = _msgCtrls.putIfAbsent(
      peerFingerprint,
      () => StreamController<List<SanctumMessage>>.broadcast(),
    );
    Future.microtask(() => _emitMessages(peerFingerprint));
    return ctrl.stream;
  }

  @override
  Future<void> sendEncryptedMessage({
    required String peerFingerprint,
    required String plaintext,
    Duration? selfDestructAfter,
  }) async {
    final now = DateTime.now().toUtc();
    final msg = SanctumMessage(
      id: 'm-${now.microsecondsSinceEpoch}',
      body: plaintext,
      isOutgoing: true,
      createdAtUtc: now,
      expiresAtUtc: selfDestructAfter == null ? null : now.add(selfDestructAfter),
      route: DeliveryRoute.bleMesh,
      hopCount: 1,
    );

    final list = _messagesByPeer.putIfAbsent(peerFingerprint, () => []);
    list.insert(0, msg);

    _auditRecords.insert(
      0,
      DecryptedAuditRecord(
        packetIdShort: _hex4(Random.secure()),
        channelTag: 'MESH · 1 HOP',
        senderFingerprint: 'FOUNDER-00',
        recipientFingerprint: peerFingerprint,
        decryptedPreview: plaintext,
        timestampUtc: now,
      ),
    );

    _emitMessages(peerFingerprint);
    _emitThreads();
  }

  @override
  Future<void> purgeExpiredMessage(String messageId) async {
    for (final entry in _messagesByPeer.entries) {
      final before = entry.value.length;
      entry.value.removeWhere((m) => m.id == messageId);
      if (entry.value.length != before) {
        _emitMessages(entry.key);
      }
    }
    _emitThreads();
  }

  @override
  Future<List<String>> verifyScannedQrAndComputeSafetyBlocks(String rawQrPayload) async {
    if (!rawQrPayload.startsWith('SIMURG')) {
      throw const FormatException('Invalid Root CA signature');
    }
    return List<String>.generate(12, (i) {
      final h = _fnv1a('$rawQrPayload|$i');
      return (h & 0xFFFF).toRadixString(16).toUpperCase().padLeft(4, '0');
    });
  }

  @override
  Future<void> commitVerifiedPeerSeal(String peerFingerprint) async {
    final idx = _peers.indexWhere((p) => p.fingerprintShort == peerFingerprint);
    if (idx != -1) {
      final old = _peers[idx];
      _peers[idx] = PeerIdentitySummary(
        alias: old.alias,
        fingerprintShort: old.fingerprintShort,
        safetyBlocks12: old.safetyBlocks12,
        trustState: PeerTrustState.verifiedSeal,
        myPairingQrPayload: old.myPairingQrPayload,
      );
      _emitThreads();
    }
  }

  static (double, double) _offsetPoint(double latDeg, double lonDeg, double distM, double bearingRad) {
    const earthR = 6371000.0;
    final lat1 = latDeg * pi / 180.0;
    final lon1 = lonDeg * pi / 180.0;
    final ang = distM / earthR;

    final lat2 = asin(sin(lat1) * cos(ang) + cos(lat1) * sin(ang) * cos(bearingRad));
    final lon2 = lon1 + atan2(sin(bearingRad) * sin(ang) * cos(lat1), cos(ang) - sin(lat1) * sin(lat2));

    return (lat2 * 180.0 / pi, ((lon2 * 180.0 / pi + 540.0) % 360.0) - 180.0);
  }

  static int _fnv1a(String input) {
    var hash = 0x811c9dc5;
    for (final unit in input.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash;
  }

  static String _hex4(Random rng) =>
      rng.nextInt(0xFFFF).toRadixString(16).toUpperCase().padLeft(4, '0');
}
