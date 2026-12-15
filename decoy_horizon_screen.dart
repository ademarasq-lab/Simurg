import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/simurg_theme.dart';

class DecoyHorizonScreen extends StatefulWidget {
  final VoidCallback onVaultLocked;

  const DecoyHorizonScreen({super.key, required this.onVaultLocked});

  @override
  State<DecoyHorizonScreen> createState() => _DecoyHorizonScreenState();
}

class _DecoyHorizonScreenState extends State<DecoyHorizonScreen> {
  bool _scanning = false;
  bool _maskPreviews = true;

  Future<void> _simulateHarmlessMeshScan() async {
    if (_scanning) return;
    HapticFeedback.lightImpact();
    setState(() => _scanning = true);
    await Future.delayed(const Duration(milliseconds: 1200));
    if (mounted) setState(() => _scanning = false);
  }

  void _openHarmlessPairingSheet() {
    HapticFeedback.selectionClick();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: SimurgColors.anthraciteSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.zero,
        side: BorderSide(color: SimurgColors.hairlineBorder, width: 0.5),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'YETKİ SERTİFİKASI BEKLENİYOR',
                style: Theme.of(ctx).textTheme.labelSmall?.copyWith(
                      color: SimurgColors.champagneGold,
                      letterSpacing: 1.8,
                    ),
              ),
              const SizedBox(height: 12),
              Text(
                'Bu cihazda aktif bir ağ sertifikası bulunmuyor. Yakındaki yetkili bir düğümden yüz yüze davet QR kodu okutulduğunda iletişim kanalı açılır.',
                style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(color: SimurgColors.brushedTitanium, fontSize: 13.5),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(ctx),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: SimurgColors.hairlineBorder, width: 0.6),
                    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
                    padding: const EdgeInsets.symmetric(vertical: 13),
                  ),
                  child: Text('KAPAT', style: Theme.of(ctx).textTheme.labelSmall),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openHarmlessShieldSheet() {
    HapticFeedback.selectionClick();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: SimurgColors.anthraciteSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.zero,
        side: BorderSide(color: SimurgColors.hairlineBorder, width: 0.5),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('KONUM İZOLASYONU', style: Theme.of(ctx).textTheme.labelSmall?.copyWith(letterSpacing: 1.8)),
              const SizedBox(height: 10),
              Text(
                'Konum servisleri sistem düzeyinde devre dışıdır. Uygulama GPS erişimi talep etmez.',
                style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(color: SimurgColors.brushedTitanium, fontSize: 13.5),
              ),
              const SizedBox(height: 18),
            ],
          ),
        ),
      ),
    );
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
        title: Text('S I M U R G', style: textTheme.titleMedium?.copyWith(letterSpacing: 2.6)),
        actions: [
          IconButton(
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
            icon: const Icon(Icons.radar_outlined, size: 19, color: SimurgColors.brushedTitanium),
            onPressed: _openHarmlessShieldSheet,
          ),
          IconButton(
            icon: const Icon(Icons.lock_outline_rounded, size: 19, color: SimurgColors.champagneGold),
            onPressed: () {
              HapticFeedback.mediumImpact();
              widget.onVaultLocked();
            },
          ),
          const SizedBox(width: 10),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(31),
          child: Column(
            children: [
              const Divider(),
              Container(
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
                        color: _scanning ? SimurgColors.champagneGold : SimurgColors.brushedTitanium,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _scanning ? 'BLE MESH TARANIYOR · YAKIN DÜĞÜM ARANIYOR' : 'MESH: 0 DÜĞÜM · OFF-GRID',
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelSmall?.copyWith(fontSize: 10, letterSpacing: 1.4),
                      ),
                    ),
                    Text(
                      'GPS KAPALI',
                      style: textTheme.labelSmall?.copyWith(
                        fontSize: 9.5,
                        color: SimurgColors.brushedTitanium.withValues(alpha: 0.75),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(),
            ],
          ),
        ),
      ),
      body: RefreshIndicator(
        color: SimurgColors.champagneGold,
        backgroundColor: SimurgColors.anthraciteSurface,
        onRefresh: _simulateHarmlessMeshScan,
        child: ListView(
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
            onPressed: _openHarmlessPairingSheet,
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
