import 'sanctum_models.dart';

class RadioTelemetry {
  final int activeMeshNodes;
  final bool wifiDirectReady;
  final bool loraBridgeConnected;
  final bool torOnionSynced;

  const RadioTelemetry({
    required this.activeMeshNodes,
    required this.wifiDirectReady,
    required this.loraBridgeConnected,
    required this.torOnionSynced,
  });

  String formatStatusLine() {
    final parts = <String>[
      'MESH: $activeMeshNodes DÜĞÜM',
      if (wifiDirectReady) 'WI-FI DIRECT',
      if (loraBridgeConnected) 'LORA 868',
      torOnionSynced ? 'TOR .ONION' : 'OFF-GRID',
    ];
    return parts.join(' · ');
  }
}

class HorizonThread {
  final PeerIdentitySummary peer;
  final String lastMessagePreview;
  final DateTime lastActivityUtc;
  final bool hasUnread;
  final DeliveryRoute lastRoute;
  final bool hasAutoDestruct;

  const HorizonThread({
    required this.peer,
    required this.lastMessagePreview,
    required this.lastActivityUtc,
    required this.hasUnread,
    required this.lastRoute,
    this.hasAutoDestruct = true,
  });
}

abstract class SimurgHorizonController {
  Stream<RadioTelemetry> watchRadioTelemetry();
  Stream<List<HorizonThread>> watchThreads();
  Future<void> triggerManualSync();
  Future<void> lockVaultNow();
}
