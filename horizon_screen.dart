import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/horizon_models.dart';
import '../models/sanctum_models.dart';
import '../theme/simurg_theme.dart';

class HorizonScreen extends StatefulWidget {
  final SimurgHorizonController controller;
  final bool isFounderDevice;
  final ValueChanged<PeerIdentitySummary> onOpenSanctum;
  final VoidCallback onStartNewPairing;
  final VoidCallback onOpenMiragePanel;
  final VoidCallback? onOpenFounderConsole;
  final VoidCallback onVaultLocked;

  const HorizonScreen({
    super.key,
    required this.controller,
    required this.isFounderDevice,
    required this.onOpenSanctum,
    required this.onStartNewPairing,
    required this.onOpenMiragePanel,
    required this.onVaultLocked,
    this.onOpenFounderConsole,
  });

  @override
  State<HorizonScreen> createState() => _HorizonScreenState();
}

class _HorizonScreenState extends State<HorizonScreen> {
  bool _maskPreviews = true;

  Future<void> _handleLockNow() async {
    HapticFeedback.mediumImpact();
    await widget.controller.lockVaultNow();
    if (mounted) widget.onVaultLocked();
  }

  Future<void> _handleDiscreetFounderGesture() async {
    if (!widget.isFounderDevice || widget.onOpenFounderConsole == null) return;
    HapticFeedback.mediumImpact();
    await Future.delayed(const Duration(milliseconds: 70));
    HapticFeedback.lightImpact();
    if (mounted) widget.onOpenFounderConsole!();
  }

  String _formatUtcTime(DateTime dt) {
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  String _routeShortLabel(DeliveryRoute route) {
    switch (route) {
      case DeliveryRoute.bleMesh:
        return 'MESH';
      case DeliveryRoute.wifiDirect:
        return 'WFD';
      case DeliveryRoute.loraBridge:
        return 'LORA';
      case DeliveryRoute.torOnion:
        return 'TOR';
      case DeliveryRoute.queuedOffline:
        return 'KUYRUK';
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      backgroundColor: SimurgColors.obsidianBase,
      appBar: AppBar(
        backgroundColor: SimurgColors.obsidianBase,
        elevation: 0,
        automaticallyImplyLeading: false,
        titleSpacing: 24,
        title: GestureDetector(
          onLongPress: _handleDiscreetFounderGesture,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('S I M U R G', style: textTheme.titleMedium?.copyWith(letterSpacing: 2.6)),
              if (widget.isFounderDevice) ...[
                const SizedBox(width: 8),
                Container(
                  width: 4,
                  height: 4,
                  decoration: const BoxDecoration(
                    color: SimurgColors.champagneGold,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          IconButton(
            tooltip: _maskPreviews ? 'Önizlemeleri Göster' : 'Önizlemeleri Maskele',
            icon: Icon(
              _maskPreviews ? Icons.visibility_off_outlined : Icons.visibility_outlined,
              size: 19,
              color: SimurgColors.brushedTitanium,
            ),
            onPressed: () {
              HapticFeedback.selectionClick();
              setState(() => _maskPreviews = !_maskPreviews);
            },
          ),
          IconButton(
            tooltip: 'Serap Konum Kalkanı',
            icon: const Icon(Icons.radar_outlined, size: 19, color: SimurgColors.brushedTitanium),
            onPressed: () {
              HapticFeedback.selectionClick();
              widget.onOpenMiragePanel();
            },
          ),
          IconButton(
            tooltip: 'Kasayı Kilitle',
            icon: const Icon(Icons.lock_outline_rounded, size: 19, color: SimurgColors.champagneGold),
            onPressed: _handleLockNow,
          ),
          const SizedBox(width: 10),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(31),
          child: Column(
            children: [
              const Divider(),
              _RadioTelemetryRibbon(stream: widget.controller.watchRadioTelemetry()),
              const Divider(),
            ],
          ),
        ),
      ),
      body: RefreshIndicator(
        color: SimurgColors.champagneGold,
        backgroundColor: SimurgColors.anthraciteSurface,
        onRefresh: () async {
          HapticFeedback.lightImpact();
          await widget.controller.triggerManualSync();
        },
        child: StreamBuilder<List<HorizonThread>>(
          stream: widget.controller.watchThreads(),
          builder: (context, snapshot) {
            final threads = snapshot.data ?? const <HorizonThread>[];
            if (threads.isEmpty) {
              return _EmptyHorizonView(onStartPairing: widget.onStartNewPairing);
            }

            return ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(bottom: 96),
              itemCount: threads.length,
              separatorBuilder: (_, __) => const Divider(indent: 24, endIndent: 24),
              itemBuilder: (context, index) {
                final item = threads[index];
                return _HorizonThreadRow(
                  thread: item,
                  maskPreview: _maskPreviews,
                  formattedTime: _formatUtcTime(item.lastActivityUtc),
                  routeLabel: _routeShortLabel(item.lastRoute),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    widget.onOpenSanctum(item.peer);
                  },
                );
              },
            );
          },
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Container(
          decoration: const BoxDecoration(
            color: SimurgColors.obsidianBase,
            border: Border(top: BorderSide(color: SimurgColors.hairlineBorder, width: 0.5)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          child: OutlinedButton(
            onPressed: () {
              HapticFeedback.lightImpact();
              widget.onStartNewPairing();
            },
            style: OutlinedButton.styleFrom(
              side: const BorderSide(color: SimurgColors.hairlineBorder, width: 0.6),
              shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            child: Text(
              'QR MÜHÜR İLE DÜĞÜM EKLE',
              style: textTheme.labelSmall?.copyWith(color: SimurgColors.silkIvory, letterSpacing: 1.8),
            ),
          ),
        ),
      ),
    );
  }
}

class _RadioTelemetryRibbon extends StatelessWidget {
  final Stream<RadioTelemetry> stream;
  const _RadioTelemetryRibbon({required this.stream});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<RadioTelemetry>(
      stream: stream,
      builder: (context, snapshot) {
        final telemetry = snapshot.data ??
            const RadioTelemetry(
              activeMeshNodes: 0,
              wifiDirectReady: false,
              loraBridgeConnected: false,
              torOnionSynced: false,
            );
        final active = telemetry.activeMeshNodes > 0 || telemetry.torOnionSynced;

        return Container(
          height: 30,
          width: double.infinity,
          color: SimurgColors.anthraciteSurface.withValues(alpha: 0.55),
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Row(
            children: [
              Container(
                width: 5,
                height: 5,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: active ? SimurgColors.champagneGold : SimurgColors.brushedTitanium,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  telemetry.formatStatusLine(),
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(fontSize: 10, letterSpacing: 1.4),
                ),
              ),
              Text(
                'GPS KAPALI',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      fontSize: 9.5,
                      color: SimurgColors.brushedTitanium.withValues(alpha: 0.75),
                    ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _HorizonThreadRow extends StatelessWidget {
  final HorizonThread thread;
  final bool maskPreview;
  final String formattedTime;
  final String routeLabel;
  final VoidCallback onTap;

  const _HorizonThreadRow({
    required this.thread,
    required this.maskPreview,
    required this.formattedTime,
    required this.routeLabel,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final peer = thread.peer;
    final alert = peer.trustState == PeerTrustState.keyMismatchAlert;
    final verified = peer.trustState == PeerTrustState.verifiedSeal;

    return InkWell(
      onTap: onTap,
      splashColor: SimurgColors.champagneGold.withValues(alpha: 0.06),
      highlightColor: SimurgColors.anthraciteSurface,
      child: Container(
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              color: alert
                  ? SimurgColors.deepCrimson
                  : (thread.hasUnread ? SimurgColors.champagneGold : Colors.transparent),
              width: 2.0,
            ),
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: SimurgColors.anthraciteSurface,
                border: Border.all(
                  color: verified
                      ? SimurgColors.champagneGold.withValues(alpha: 0.55)
                      : SimurgColors.hairlineBorder,
                  width: 0.5,
                ),
              ),
              child: Text(
                peer.alias.isNotEmpty ? peer.alias.substring(0, 1).toUpperCase() : 'S',
                style: const TextStyle(
                  fontFamily: 'CormorantGaramond',
                  fontSize: 20,
                  color: SimurgColors.silkIvory,
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          peer.alias,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodyMedium?.copyWith(
                            fontWeight: thread.hasUnread ? FontWeight.w500 : FontWeight.w400,
                            color: SimurgColors.silkIvory,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text('$routeLabel · $formattedTime', style: textTheme.labelSmall?.copyWith(fontSize: 10)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      if (alert)
                        const Padding(
                          padding: EdgeInsets.only(right: 6),
                          child: Icon(Icons.gpp_maybe_outlined, size: 13, color: SimurgColors.deepCrimson),
                        ),
                      Expanded(
                        child: Text(
                          alert
                              ? 'Anahtar uyuşmazlığı — doğrulama gerekli'
                              : (maskPreview ? 'Şifreli ileti · ${peer.fingerprintShort}' : thread.lastMessagePreview),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodyMedium?.copyWith(
                            fontSize: 13,
                            color: alert ? SimurgColors.deepCrimson : SimurgColors.brushedTitanium,
                          ),
                        ),
                      ),
                      if (thread.hasAutoDestruct) ...[
                        const SizedBox(width: 8),
                        const Icon(Icons.hourglass_bottom_rounded, size: 12, color: SimurgColors.brushedTitanium),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyHorizonView extends StatelessWidget {
  final VoidCallback onStartPairing;
  const _EmptyHorizonView({required this.onStartPairing});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 96),
      children: [
        Center(
          child: Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: SimurgColors.hairlineBorder, width: 0.6),
            ),
            child: const Icon(Icons.grain_outlined, size: 18, color: SimurgColors.brushedTitanium),
          ),
        ),
        const SizedBox(height: 22),
        Text(
          'U F U K   S E S S İ Z',
          textAlign: TextAlign.center,
          style: textTheme.labelSmall?.copyWith(color: SimurgColors.champagneGold, letterSpacing: 2.6),
        ),
        const SizedBox(height: 12),
        Text(
          'Henüz mühürlenmiş bir düğüm yok. Çevrimdışı iletişim başlatmak için yüz yüze QR Mührü okutun veya Kurucu davetini bekleyin.',
          textAlign: TextAlign.center,
          style: textTheme.bodyMedium?.copyWith(color: SimurgColors.brushedTitanium, fontSize: 13.5),
        ),
      ],
    );
  }
}
