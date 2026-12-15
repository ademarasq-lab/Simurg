import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/sanctum_models.dart';
import '../theme/simurg_theme.dart';

typedef QrCameraScannerBuilder = Widget Function(ValueChanged<String> onQrDetected);

class SealRitualScreen extends StatefulWidget {
  final PeerIdentitySummary peer;
  final SimurgSanctumController controller;
  final QrCameraScannerBuilder? scannerBuilder;

  const SealRitualScreen({
    super.key,
    required this.peer,
    required this.controller,
    this.scannerBuilder,
  });

  @override
  State<SealRitualScreen> createState() => _SealRitualScreenState();
}

class _SealRitualScreenState extends State<SealRitualScreen> {
  bool _scanMode = false;
  bool _sealCommitted = false;
  List<String>? _computedBlocks;
  String? _errorText;

  Future<void> _onQrDetected(String rawPayload) async {
    if (_computedBlocks != null) return;
    HapticFeedback.lightImpact();

    try {
      final blocks = await widget.controller.verifyScannedQrAndComputeSafetyBlocks(rawPayload);
      if (!mounted) return;
      setState(() {
        _computedBlocks = blocks;
        _scanMode = false;
        _errorText = null;
      });
    } catch (_) {
      HapticFeedback.heavyImpact();
      if (!mounted) return;
      setState(() {
        _errorText = 'Geçersiz sertifika veya Kurucu Root CA imzası doğrulanamadı.';
      });
    }
  }

  Future<void> _commitSeal() async {
    if (_sealCommitted) return;
    HapticFeedback.mediumImpact();
    await Future.delayed(const Duration(milliseconds: 80));
    HapticFeedback.heavyImpact();

    await widget.controller.commitVerifiedPeerSeal(widget.peer.fingerprintShort);
    if (!mounted) return;
    setState(() => _sealCommitted = true);
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final activeBlocks = _computedBlocks ?? widget.peer.safetyBlocks12;

    return Scaffold(
      backgroundColor: SimurgColors.obsidianBase,
      appBar: AppBar(
        backgroundColor: SimurgColors.obsidianBase,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Mühür Ritüeli', style: textTheme.titleMedium),
            Text('NOISE_XX · YÜZ YÜZE ANAHTAR DOĞRULAMA', style: textTheme.labelSmall?.copyWith(color: SimurgColors.champagneGold)),
          ],
        ),
        bottom: const PreferredSize(preferredSize: Size.fromHeight(0.5), child: Divider()),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
        children: [
          Row(
            children: [
              Expanded(child: _modeTab('MÜHRÜMÜ GÖSTER', !_scanMode, () => setState(() => _scanMode = false))),
              const SizedBox(width: 10),
              Expanded(child: _modeTab('MÜHÜR TARA', _scanMode, () => setState(() => _scanMode = true))),
            ],
          ),
          const SizedBox(height: 24),
          if (_errorText != null) ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: SimurgColors.deepCrimson.withValues(alpha: 0.14),
                border: Border.all(color: SimurgColors.deepCrimson, width: 0.5),
              ),
              child: Text(_errorText!, style: textTheme.labelSmall?.copyWith(color: SimurgColors.silkIvory)),
            ),
            const SizedBox(height: 16),
          ],
          AspectRatio(
            aspectRatio: 1.0,
            child: Container(
              decoration: BoxDecoration(
                color: SimurgColors.anthraciteSurface,
                border: Border.all(color: SimurgColors.hairlineBorder, width: 0.5),
              ),
              child: _scanMode ? _buildScannerFrame() : _buildQrPresentation(),
            ),
          ),
          const SizedBox(height: 28),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('12 BLOKLU GÜVENLİK PARMAK İZİ', style: textTheme.labelSmall),
              if (_sealCommitted)
                Text('MÜHÜRLENDİ', style: textTheme.labelSmall?.copyWith(color: SimurgColors.champagneGold)),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
            decoration: BoxDecoration(
              color: SimurgColors.anthraciteSurface,
              border: Border.all(
                color: _sealCommitted ? SimurgColors.champagneGold : SimurgColors.hairlineBorder,
                width: _sealCommitted ? 0.8 : 0.5,
              ),
            ),
            child: GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: activeBlocks.length.clamp(0, 12),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 4,
                mainAxisSpacing: 12,
                crossAxisSpacing: 8,
                childAspectRatio: 2.6,
              ),
              itemBuilder: (_, idx) => Center(
                child: Text(
                  activeBlocks[idx],
                  style: textTheme.labelSmall?.copyWith(
                    fontSize: 13,
                    letterSpacing: 1.4,
                    color: _sealCommitted ? SimurgColors.champagneGold : SimurgColors.silkIvory,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'Karşı cihazdaki 12 blokla birebir eşleştiğini gözle doğrulayın. Onaylandığında MITM koruması kilitlenir.',
            style: textTheme.bodyMedium?.copyWith(fontSize: 12.5, color: SimurgColors.brushedTitanium),
          ),
          const SizedBox(height: 22),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: _sealCommitted ? null : _commitSeal,
              style: OutlinedButton.styleFrom(
                side: BorderSide(
                  color: _sealCommitted ? SimurgColors.hairlineBorder : SimurgColors.champagneGold,
                  width: 0.75,
                ),
                shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
                padding: const EdgeInsets.symmetric(vertical: 15),
              ),
              child: Text(
                _sealCommitted ? 'KRİPTOGRAFİK MÜHÜR AKTİF' : 'PARMAK İZİNİ ONAYLA VE MÜHÜRLE',
                style: textTheme.labelSmall?.copyWith(
                  color: _sealCommitted ? SimurgColors.brushedTitanium : SimurgColors.champagneGold,
                  letterSpacing: 1.6,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _modeTab(String label, bool active, VoidCallback onTap) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active ? SimurgColors.elevatedSlate : Colors.transparent,
          border: Border.all(
            color: active ? SimurgColors.champagneGold : SimurgColors.hairlineBorder,
            width: 0.5,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: 'JetBrainsMono',
            fontSize: 10.5,
            letterSpacing: 1.4,
            color: active ? SimurgColors.champagneGold : SimurgColors.brushedTitanium,
          ),
        ),
      ),
    );
  }

  Widget _buildQrPresentation() {
    return Padding(
      padding: const EdgeInsets.all(28),
      child: CustomPaint(
        painter: _DeterministicSealMatrixPainter(seed: widget.peer.myPairingQrPayload),
        child: const SizedBox.expand(),
      ),
    );
  }

  Widget _buildScannerFrame() {
    return Stack(
      fit: StackFit.expand,
      children: [
        if (widget.scannerBuilder != null)
          widget.scannerBuilder!(_onQrDetected)
        else
          Center(child: Text('KAMERA TARAYICI BAĞLANTISI HAZIR', style: Theme.of(context).textTheme.labelSmall)),
        IgnorePointer(child: CustomPaint(painter: _LeicaViewfinderPainter())),
      ],
    );
  }
}

class _LeicaViewfinderPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = SimurgColors.champagneGold
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;

    const inset = 34.0;
    const arm = 24.0;
    final rect = Rect.fromLTWH(inset, inset, size.width - inset * 2, size.height - inset * 2);

    canvas.drawLine(rect.topLeft, rect.topLeft + const Offset(arm, 0), paint);
    canvas.drawLine(rect.topLeft, rect.topLeft + const Offset(0, arm), paint);
    canvas.drawLine(rect.topRight, rect.topRight + const Offset(-arm, 0), paint);
    canvas.drawLine(rect.topRight, rect.topRight + const Offset(0, arm), paint);
    canvas.drawLine(rect.bottomLeft, rect.bottomLeft + const Offset(arm, 0), paint);
    canvas.drawLine(rect.bottomLeft, rect.bottomLeft + const Offset(0, -arm), paint);
    canvas.drawLine(rect.bottomRight, rect.bottomRight + const Offset(-arm, 0), paint);
    canvas.drawLine(rect.bottomRight, rect.bottomRight + const Offset(0, -arm), paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _DeterministicSealMatrixPainter extends CustomPainter {
  final String seed;
  const _DeterministicSealMatrixPainter({required this.seed});

  @override
  void paint(Canvas canvas, Size size) {
    const grid = 21;
    final cell = size.width / grid;
    final fill = Paint()..color = SimurgColors.silkIvory;
    final gold = Paint()..color = SimurgColors.champagneGold;

    int hash = 2166136261;
    for (final unit in seed.codeUnits) {
      hash ^= unit;
      hash = (hash * 16777619) & 0x7fffffff;
    }

    for (int y = 0; y < grid; y++) {
      for (int x = 0; x < grid; x++) {
        final inFinder = (x < 7 && y < 7) || (x >= grid - 7 && y < 7) || (x < 7 && y >= grid - 7);
        if (inFinder) {
          final lx = x >= grid - 7 ? x - (grid - 7) : x;
          final ly = y >= grid - 7 ? y - (grid - 7) : y;
          final border = lx == 0 || lx == 6 || ly == 0 || ly == 6;
          final core = lx >= 2 && lx <= 4 && ly >= 2 && ly <= 4;
          if (border || core) {
            canvas.drawRect(Rect.fromLTWH(x * cell, y * cell, cell, cell), core ? gold : fill);
          }
          continue;
        }
        final bit = ((hash >> ((x * 3 + y * 5) % 29)) ^ (x * 17 + y * 31)) & 1;
        if (bit == 1) {
          canvas.drawRect(Rect.fromLTWH(x * cell, y * cell, cell, cell), fill);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DeterministicSealMatrixPainter old) => old.seed != seed;
}
