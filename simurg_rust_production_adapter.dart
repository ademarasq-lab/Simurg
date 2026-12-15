import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:local_auth/local_auth.dart';
import '../models/horizon_models.dart';
import '../models/sanctum_models.dart';
import 'native_hardware_channel.dart';
import 'simurg_core_bridge.dart';

abstract class SimurgRustBindings {
  Future<int> unlockVault({required String pinUtf8, required Uint8List hardwareSecret32});
  Future<void> lockVault();
  Future<Map<String, dynamic>> issueFounderCertificate({required int roleCode, required int validitySecs});
  Future<void> revokeNode({required String fingerprint});
  Future<List<Map<String, dynamic>>> fetchFounderAuditFeed();
  Future<Map<String, dynamic>> synthesizeMirageDecoy({
    required double queriedLat,
    required double queriedLon,
    required String observerLabel,
    required double minOffsetMeters,
    required double maxOffsetMeters,
  });
  Future<void> rotateMirageSecret({required double minOffsetMeters, required double maxOffsetMeters});
  Future<List<Map<String, dynamic>>> loadThreads();
  Future<List<Map<String, dynamic>>> loadMessages(String peerFingerprint);
  Future<Uint8List> sendEncryptedMessage({
    required String peerFingerprint,
    required String plaintext,
    int? selfDestructSecs,
  });
  Future<void> purgeExpiredMessage(String messageId);
  Future<List<String>> verifyScannedQr(String rawQrPayload);
  Future<void> commitVerifiedPeerSeal(String peerFingerprint);
  Future<String> currentEphemeralDiscoveryTokenHex();
  Future<List<Uint8List>> onIncomingMeshFrame({required String peerId, required Uint8List rawFrame});
  Future<int> runTorSyncCycle();
}

class SimurgRustProductionAdapter
    implements SimurgCoreBridge, SimurgHorizonController, SimurgSanctumController {
  final SimurgRustBindings rust;
  final NativeHardwareChannel hardware;
  final File wrappedSecretFile;
  final LocalAuthentication _localAuth = LocalAuthentication();

  final Set<String> _connectedPeers = <String>{};
  final _telemetryCtrl = StreamController<RadioTelemetry>.broadcast();
  final _threadsCtrl = StreamController<List<HorizonThread>>.broadcast();
  final Map<String, StreamController<List<SanctumMessage>>> _msgCtrls = {};

  StreamSubscription<IncomingMeshEvent>? _meshSub;
  bool _torSynced = false;
  double _lastMirageMinM = 1400.0;
  double _lastMirageMaxM = 5200.0;

  SimurgRustProductionAdapter({
    required this.rust,
    required this.hardware,
    required this.wrappedSecretFile,
  });

  Future<Uint8List> _loadOrCreateHardwareSecret32() async {
    if (await wrappedSecretFile.exists()) {
      final wrapped = await wrappedSecretFile.readAsBytes();
      return hardware.unwrapKey(wrapped);
    }
    final rng = Random.secure();
    final fresh32 = Uint8List.fromList(List<int>.generate(32, (_) => rng.nextInt(256)));
    final wrapped = await hardware.wrapKey(fresh32);
    await wrappedSecretFile.parent.create(recursive: true);
    await wrappedSecretFile.writeAsBytes(wrapped, flush: true);
    return fresh32;
  }

  @override
  Future<VaultAccessResult> evaluateVaultPin(String pin) async {
    Uint8List hwSecret;
    try {
      hwSecret = await _loadOrCreateHardwareSecret32();
    } catch (_) {
      hwSecret = Uint8List(32);
    }

    final code = await rust.unlockVault(pinUtf8: pin, hardwareSecret32: hwSecret);
    hwSecret.fillRange(0, hwSecret.length, 0);

    switch (code) {
      case 0:
        await _startRadioAndSync();
        return VaultAccessResult.normalMember;
      case 1:
        await _startRadioAndSync();
        return VaultAccessResult.founderSovereign;
      case 2:
        await hardware.stopMesh();
        await hardware.destroyHardwareKey();
        if (await wrappedSecretFile.exists()) {
          await wrappedSecretFile.delete();
        }
        return VaultAccessResult.duressWipedDecoy;
      default:
        return VaultAccessResult.denied;
    }
  }

  @override
  Future<VaultAccessResult> unlockWithBiometrics() async {
    final supported = await _localAuth.isDeviceSupported();
    if (!supported) return VaultAccessResult.denied;

    final ok = await _localAuth.authenticate(
      localizedReason: 'Simurg kasasını açmak için doğrulayın',
      options: const AuthenticationOptions(biometricOnly: true, stickyAuth: true),
    );
    if (!ok) return VaultAccessResult.denied;

    final hwSecret = await _loadOrCreateHardwareSecret32();
    final code = await rust.unlockVault(pinUtf8: '__BIOMETRIC_HW__', hardwareSecret32: hwSecret);
    hwSecret.fillRange(0, hwSecret.length, 0);

    if (code == 1) {
      await _startRadioAndSync();
      return VaultAccessResult.founderSovereign;
    }
    if (code == 0) {
      await _startRadioAndSync();
      return VaultAccessResult.normalMember;
    }
    return VaultAccessResult.denied;
  }

  Future<void> _startRadioAndSync() async {
    final tokenHex = await rust.currentEphemeralDiscoveryTokenHex();
    await hardware.startMesh(tokenHex);

    await _meshSub?.cancel();
    _meshSub = hardware.watchMeshEvents().listen(_handleMeshEvent);

    await _emitThreads();
    _emitTelemetry();
    unawaited(triggerManualSync());
  }

  Future<void> _handleMeshEvent(IncomingMeshEvent event) async {
    if (event.type == 'peer_connected') {
      _connectedPeers.add(event.peerId);
      _emitTelemetry();
      return;
    }
    if (event.type == 'peer_disconnected') {
      _connectedPeers.remove(event.peerId);
      _emitTelemetry();
      return;
    }
    if (event.type == 'frame' && event.frame != null) {
      final outboundReplies = await rust.onIncomingMeshFrame(
        peerId: event.peerId,
        rawFrame: event.frame!,
      );
      for (final reply in outboundReplies) {
        await hardware.sendMeshFrame(event.peerId, reply);
      }
      await _emitThreads();
      for (final fp in _msgCtrls.keys) {
        await _emitMessagesFor(fp);
      }
    }
  }

  void _emitTelemetry() {
    if (_telemetryCtrl.isClosed) return;
    _telemetryCtrl.add(RadioTelemetry(
      activeMeshNodes: _connectedPeers.length,
      wifiDirectReady: true,
      loraBridgeConnected: false,
      torOnionSynced: _torSynced,
    ));
  }

  Future<void> _emitThreads() async {
    if (_threadsCtrl.isClosed) return;
    final rows = await rust.loadThreads();
    _threadsCtrl.add(rows.map(_mapThread).toList());
  }

  Future<void> _emitMessagesFor(String peerFingerprint) async {
    final ctrl = _msgCtrls[peerFingerprint];
    if (ctrl == null || ctrl.isClosed) return;
    final rows = await rust.loadMessages(peerFingerprint);
    ctrl.add(rows.map(_mapMessage).toList());
  }

  @override
  Stream<RadioTelemetry> watchRadioTelemetry() => _telemetryCtrl.stream;

  @override
  Stream<List<HorizonThread>> watchThreads() {
    unawaited(_emitThreads());
    return _threadsCtrl.stream;
  }

  @override
  Future<void> triggerManualSync() async {
    try {
      await rust.runTorSyncCycle();
      _torSynced = true;
    } catch (_) {
      _torSynced = false;
    }
    _emitTelemetry();
    await _emitThreads();
  }

  @override
  Future<void> lockVaultNow() async {
    await _meshSub?.cancel();
    _connectedPeers.clear();
    await hardware.stopMesh();
    await rust.lockVault();
  }

  @override
  Future<IssuedInviteCertificate> issueInviteCertificate({
    required SimurgNodeRole role,
    required Duration validity,
  }) async {
    final res = await rust.issueFounderCertificate(
      roleCode: role == SimurgNodeRole.relayOnly ? 3 : 2,
      validitySecs: validity.inSeconds,
    );
    return IssuedInviteCertificate(
      memberFingerprint: res['memberFingerprint'] as String,
      role: role,
      expiresAt: DateTime.fromMillisecondsSinceEpoch((res['expiresAtUnix'] as int) * 1000, isUtc: true),
      qrPayloadBase64: res['qrPayloadBase64'] as String,
    );
  }

  @override
  Future<void> revokeNodeFingerprint(String fingerprint) => rust.revokeNode(fingerprint: fingerprint);

  @override
  Future<List<DecryptedAuditRecord>> fetchFounderAuditFeed() async {
    final rows = await rust.fetchFounderAuditFeed();
    return rows
        .map((r) => DecryptedAuditRecord(
              packetIdShort: r['packetIdShort'] as String,
              channelTag: r['channelTag'] as String,
              senderFingerprint: r['senderFingerprint'] as String,
              recipientFingerprint: r['recipientFingerprint'] as String,
              decryptedPreview: r['decryptedPreview'] as String,
              timestampUtc: DateTime.fromMillisecondsSinceEpoch((r['timestampUnix'] as int) * 1000, isUtc: true),
            ))
        .toList();
  }

  @override
  Future<MirageTelemetrySnapshot> synthesizeMirageDecoy({
    required double queriedLat,
    required double queriedLon,
    required String observerLabel,
    required double minOffsetMeters,
    required double maxOffsetMeters,
  }) async {
    _lastMirageMinM = minOffsetMeters;
    _lastMirageMaxM = maxOffsetMeters;
    final r = await rust.synthesizeMirageDecoy(
      queriedLat: queriedLat,
      queriedLon: queriedLon,
      observerLabel: observerLabel,
      minOffsetMeters: minOffsetMeters,
      maxOffsetMeters: maxOffsetMeters,
    );
    return MirageTelemetrySnapshot(
      decoyLat: (r['decoyLat'] as num).toDouble(),
      decoyLon: (r['decoyLon'] as num).toDouble(),
      reportedAccuracyM: (r['reportedAccuracyM'] as num).toDouble(),
      headingDeg: (r['headingDeg'] as num).toDouble(),
      speedMps: (r['speedMps'] as num).toDouble(),
      observerHashShort: r['observerHashShort'] as String,
      nextAnchorRotationUtc: DateTime.now().toUtc().add(const Duration(hours: 6)),
    );
  }

  @override
  Future<void> rotateMirageEpochSecret() => rust.rotateMirageSecret(
        minOffsetMeters: _lastMirageMinM,
        maxOffsetMeters: _lastMirageMaxM,
      );

  @override
  Stream<List<SanctumMessage>> watchMessages(String peerFingerprint) {
    final ctrl = _msgCtrls.putIfAbsent(
      peerFingerprint,
      () => StreamController<List<SanctumMessage>>.broadcast(),
    );
    unawaited(_emitMessagesFor(peerFingerprint));
    return ctrl.stream;
  }

  @override
  Future<void> sendEncryptedMessage({
    required String peerFingerprint,
    required String plaintext,
    Duration? selfDestructAfter,
  }) async {
    final wireEnvelope = await rust.sendEncryptedMessage(
      peerFingerprint: peerFingerprint,
      plaintext: plaintext,
      selfDestructSecs: selfDestructAfter?.inSeconds,
    );
    for (final peerId in _connectedPeers) {
      await hardware.sendMeshFrame(peerId, wireEnvelope);
    }
    await _emitMessagesFor(peerFingerprint);
    await _emitThreads();
  }

  @override
  Future<void> purgeExpiredMessage(String messageId) async {
    await rust.purgeExpiredMessage(messageId);
    for (final fp in _msgCtrls.keys) {
      await _emitMessagesFor(fp);
    }
    await _emitThreads();
  }

  @override
  Future<List<String>> verifyScannedQrAndComputeSafetyBlocks(String rawQrPayload) =>
      rust.verifyScannedQr(rawQrPayload);

  @override
  Future<void> commitVerifiedPeerSeal(String peerFingerprint) async {
    await rust.commitVerifiedPeerSeal(peerFingerprint);
    await _emitThreads();
  }

  HorizonThread _mapThread(Map<String, dynamic> r) {
    return HorizonThread(
      peer: PeerIdentitySummary(
        alias: r['alias'] as String,
        fingerprintShort: r['fingerprintShort'] as String,
        safetyBlocks12: List<String>.from(r['safetyBlocks12'] as List),
        trustState: PeerTrustState.values[r['trustStateIndex'] as int],
        myPairingQrPayload: r['myPairingQrPayload'] as String,
      ),
      lastMessagePreview: r['lastMessagePreview'] as String,
      lastActivityUtc: DateTime.fromMillisecondsSinceEpoch((r['lastActivityUnix'] as int) * 1000, isUtc: true),
      hasUnread: r['hasUnread'] as bool,
      lastRoute: DeliveryRoute.values[r['routeIndex'] as int],
    );
  }

  SanctumMessage _mapMessage(Map<String, dynamic> r) {
    final exp = r['expiresAtUnix'] as int?;
    return SanctumMessage(
      id: r['id'] as String,
      body: r['body'] as String,
      isOutgoing: r['isOutgoing'] as bool,
      createdAtUtc: DateTime.fromMillisecondsSinceEpoch((r['createdAtUnix'] as int) * 1000, isUtc: true),
      expiresAtUtc: exp == null ? null : DateTime.fromMillisecondsSinceEpoch(exp * 1000, isUtc: true),
      route: DeliveryRoute.values[r['routeIndex'] as int],
      hopCount: r['hopCount'] as int? ?? 0,
    );
  }
}
