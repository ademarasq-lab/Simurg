import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../bridge/simurg_core_bridge.dart';
import '../theme/simurg_theme.dart';

class MirageControlScreen extends StatefulWidget {
  final SimurgCoreBridge core;

  const MirageControlScreen({super.key, required this.core});

  @override
  State<MirageControlScreen> createState() => _MirageControlScreenState();
}

class _MirageControlScreenState extends State<MirageControlScreen> {
  bool _mirageActive = true;
  double _minOffsetKm = 1.4;
  double _maxOffsetKm = 5.2;

  final _latController = TextEditingController(text: '41.0082');
  final _lonController = TextEditingController(text: '28.9784');
  final _observerController = TextEditingController(text: 'EXTERNAL-PROBE-01');

  MirageTelemetrySnapshot? _snapshot;

  @override
  void initState() {
    super.initState();
    _simulateObserverProbe();
  }

  @override
  void dispose() {
    _latController.dispose();
    _lonController.dispose();
    _observerController.dispose();
    super.dispose();
  }

  Future<void> _simulateObserverProbe() async {
    final lat = double.tryParse(_latController.text) ?? 41.0082;
    final lon = double.tryParse(_lonController.text) ?? 28.9784;
    final snap = await widget.core.synthesizeMirageDecoy(
      queriedLat: lat,
      queriedLon: lon,
      observerLabel: _observerController.text.trim().isEmpty ? 'ANON-OBSERVER' : _observerController.text.trim(),
      minOffsetMeters: _minOffsetKm * 1000,
      maxOffsetMeters: _maxOffsetKm * 1000,
    );
    if (!mounted) return;
    setState(() => _snapshot = snap);
  }

  Future<void> _rotateSecretNow() async {
    HapticFeedback.heavyImpact();
    await widget.core.rotateMirageEpochSecret();
    await _simulateObserverProbe();
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      backgroundColor: SimurgColors.obsidianBase,
      appBar: AppBar(
        backgroundColor: SimurgColors.obsidianBase,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Serap Kalkanı', style: textTheme.titleMedium),
            Text('GERÇEK GPS DEVRE DIŞI · HAYALET ÇAPA AKTİF', style: textTheme.labelSmall?.copyWith(color: SimurgColors.champagneGold)),
          ],
        ),
        bottom: const PreferredSize(preferredSize: Size.fromHeight(0.5), child: Divider()),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            decoration: BoxDecoration(
              color: SimurgColors.anthraciteSurface,
              border: Border.all(color: SimurgColors.hairlineBorder, width: 0.5),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('MANİPÜLATİF YANIT MOTORU', style: textTheme.labelSmall),
                    const SizedBox(height: 4),
                    Text(
                      _mirageActive
                          ? 'Her sorguya sahte çapa + doğal hız üretiliyor'
                          : 'Kalkan pasif (konum yanıtı tamamen sessiz)',
                      style: textTheme.bodyMedium?.copyWith(fontSize: 13),
                    ),
                  ],
                ),
                Switch(
                  value: _mirageActive,
                  activeThumbColor: SimurgColors.champagneGold,
                  activeTrackColor: SimurgColors.elevatedSlate,
                  inactiveTrackColor: SimurgColors.obsidianBase,
                  onChanged: (v) {
                    HapticFeedback.selectionClick();
                    setState(() => _mirageActive = v);
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Text('HALKA SAPMA YARIÇAPI (ORTALAMA SALDIRI BAĞIŞIKLIĞI)', style: textTheme.labelSmall),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: SimurgColors.anthraciteSurface,
              border: Border.all(color: SimurgColors.hairlineBorder, width: 0.5),
            ),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('MİNİMUM UZAKLIK', style: textTheme.labelSmall),
                    Text('${_minOffsetKm.toStringAsFixed(1)} KM', style: textTheme.labelSmall?.copyWith(color: SimurgColors.silkIvory)),
                  ],
                ),
                Slider(
                  min: 0.8,
                  max: 4.0,
                  activeColor: SimurgColors.champagneGold,
                  inactiveColor: SimurgColors.hairlineBorder,
                  value: _minOffsetKm,
                  onChanged: (v) => setState(() {
                    _minOffsetKm = v;
                    if (_maxOffsetKm <= v + 0.5) _maxOffsetKm = v + 0.8;
                  }),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('MAKSİMUM UZAKLIK', style: textTheme.labelSmall),
                    Text('${_maxOffsetKm.toStringAsFixed(1)} KM', style: textTheme.labelSmall?.copyWith(color: SimurgColors.silkIvory)),
                  ],
                ),
                Slider(
                  min: 1.6,
                  max: 12.0,
                  activeColor: SimurgColors.champagneGold,
                  inactiveColor: SimurgColors.hairlineBorder,
                  value: _maxOffsetKm,
                  onChanged: (v) => setState(() => _maxOffsetKm = v),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Text('ÜÇÜNCÜ TARAF SORGU SİMÜLASYONU', style: textTheme.labelSmall),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: SimurgColors.anthraciteSurface,
              border: Border.all(color: SimurgColors.hairlineBorder, width: 0.5),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(child: _monoField('ARATILAN ENLEM', _latController)),
                    const SizedBox(width: 14),
                    Expanded(child: _monoField('ARATILAN BOYLAM', _lonController)),
                  ],
                ),
                const SizedBox(height: 12),
                _monoField('SORGULAYAN PARMAK İZİ', _observerController),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () {
                          HapticFeedback.lightImpact();
                          _simulateObserverProbe();
                        },
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: SimurgColors.champagneGold, width: 0.75),
                          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
                          padding: const EdgeInsets.symmetric(vertical: 13),
                        ),
                        child: Text(
                          'SAHTE ÇAPA ÜRET',
                          style: textTheme.labelSmall?.copyWith(color: SimurgColors.champagneGold),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton(
                      onPressed: _rotateSecretNow,
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: SimurgColors.hairlineBorder, width: 0.75),
                        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                      ),
                      child: Text('TOHUMU DÖNDÜR', style: textTheme.labelSmall),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (_snapshot != null) ...[
            const SizedBox(height: 24),
            Text('DIŞA SERVİS EDİLEN MANİPÜLATİF TELEMETRİ', style: textTheme.labelSmall),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: const BoxDecoration(
                color: SimurgColors.anthraciteSurface,
                border: Border(
                  top: BorderSide(color: SimurgColors.champagneGold, width: 1.0),
                  left: BorderSide(color: SimurgColors.hairlineBorder, width: 0.5),
                  right: BorderSide(color: SimurgColors.hairlineBorder, width: 0.5),
                  bottom: BorderSide(color: SimurgColors.hairlineBorder, width: 0.5),
                ),
              ),
              child: Column(
                children: [
                  _metricRow(
                    'HAYALET KOORDİNAT',
                    '${_snapshot!.decoyLat.toStringAsFixed(5)}, ${_snapshot!.decoyLon.toStringAsFixed(5)}',
                    highlight: true,
                  ),
                  const Divider(height: 20),
                  _metricRow('SAHTE GPS SAPMASI', '±${_snapshot!.reportedAccuracyM.toStringAsFixed(1)} m'),
                  const SizedBox(height: 10),
                  _metricRow(
                    'DOĞAL HAREKET PROFİLİ',
                    '${(_snapshot!.speedMps * 3.6).toStringAsFixed(1)} km/s · ${_snapshot!.headingDeg.toStringAsFixed(0)}°',
                  ),
                  const SizedBox(height: 10),
                  _metricRow('GÖZLEMCİ KARMASI', _snapshot!.observerHashShort),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _monoField(String label, TextEditingController ctrl) {
    return TextField(
      controller: ctrl,
      style: const TextStyle(fontFamily: 'JetBrainsMono', fontSize: 13, color: SimurgColors.silkIvory),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(
          fontFamily: 'JetBrainsMono',
          fontSize: 10,
          letterSpacing: 1.2,
          color: SimurgColors.brushedTitanium,
        ),
        enabledBorder: const UnderlineInputBorder(borderSide: BorderSide(color: SimurgColors.hairlineBorder)),
        focusedBorder: const UnderlineInputBorder(borderSide: BorderSide(color: SimurgColors.champagneGold)),
      ),
    );
  }

  Widget _metricRow(String label, String value, {bool highlight = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelSmall),
        Text(
          value,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: highlight ? SimurgColors.champagneGold : SimurgColors.silkIvory,
              ),
        ),
      ],
    );
  }
}
