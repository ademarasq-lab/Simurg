import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../bridge/simurg_core_bridge.dart';
import '../theme/simurg_theme.dart';

class FounderConsoleScreen extends StatefulWidget {
  final SimurgCoreBridge core;
  final VoidCallback onOpenMiragePanel;

  const FounderConsoleScreen({
    super.key,
    required this.core,
    required this.onOpenMiragePanel,
  });

  @override
  State<FounderConsoleScreen> createState() => _FounderConsoleScreenState();
}

class _FounderConsoleScreenState extends State<FounderConsoleScreen> {
  SimurgNodeRole _selectedRole = SimurgNodeRole.authorizedMember;
  int _validityDays = 30;
  IssuedInviteCertificate? _lastCert;
  List<DecryptedAuditRecord> _auditFeed = const [];
  bool _loadingFeed = true;

  @override
  void initState() {
    super.initState();
    _refreshAuditFeed();
  }

  Future<void> _refreshAuditFeed() async {
    setState(() => _loadingFeed = true);
    final items = await widget.core.fetchFounderAuditFeed();
    if (!mounted) return;
    setState(() {
      _auditFeed = items;
      _loadingFeed = false;
    });
  }

  Future<void> _issueCertificate() async {
    HapticFeedback.mediumImpact();
    final cert = await widget.core.issueInviteCertificate(
      role: _selectedRole,
      validity: Duration(days: _validityDays),
    );
    if (!mounted) return;
    HapticFeedback.lightImpact();
    setState(() => _lastCert = cert);
  }

  Future<void> _promptRevokeDialog() async {
    final controller = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: SimurgColors.anthraciteSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(4),
          side: const BorderSide(color: SimurgColors.hairlineBorder, width: 0.5),
        ),
        title: Text('Düğüm İptali (CRL)', style: Theme.of(ctx).textTheme.titleMedium),
        content: TextField(
          controller: controller,
          style: Theme.of(ctx).textTheme.labelSmall?.copyWith(color: SimurgColors.silkIvory),
          decoration: const InputDecoration(
            hintText: 'Kriptografik parmak izi (örn. 9F4A-22C1)',
            hintStyle: TextStyle(color: SimurgColors.brushedTitanium, fontSize: 12),
            enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: SimurgColors.hairlineBorder)),
            focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: SimurgColors.deepCrimson)),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('VAZGEÇ', style: TextStyle(color: SimurgColors.brushedTitanium)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('İPTAL ET', style: TextStyle(color: SimurgColors.deepCrimson)),
          ),
        ],
      ),
    );

    if (confirmed == true && controller.text.trim().isNotEmpty) {
      HapticFeedback.heavyImpact();
      await widget.core.revokeNodeFingerprint(controller.text.trim());
    }
    controller.dispose();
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
            Text('Egemen Konsol', style: textTheme.titleMedium),
            Text('KURUCU ROOT CA · TAM ERİŞİM', style: textTheme.labelSmall?.copyWith(color: SimurgColors.champagneGold)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Serap Konum Kalkanı',
            icon: const Icon(Icons.radar_outlined, color: SimurgColors.champagneGold, size: 20),
            onPressed: () {
              HapticFeedback.selectionClick();
              widget.onOpenMiragePanel();
            },
          ),
          IconButton(
            tooltip: 'Düğüm İptal Et',
            icon: const Icon(Icons.gpp_bad_outlined, color: SimurgColors.deepCrimson, size: 20),
            onPressed: _promptRevokeDialog,
          ),
          const SizedBox(width: 8),
        ],
        bottom: const PreferredSize(preferredSize: Size.fromHeight(0.5), child: Divider()),
      ),
      body: RefreshIndicator(
        color: SimurgColors.champagneGold,
        backgroundColor: SimurgColors.anthraciteSurface,
        onRefresh: _refreshAuditFeed,
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          children: [
            _sectionHeader(context, '01 · DAVET SERTİFİKASI MÜHÜRLEME'),
            const SizedBox(height: 12),
            _buildCertificateCard(context),
            const SizedBox(height: 32),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _sectionHeader(context, '02 · ŞİFRELİ AĞ DENETİM AKIŞI'),
                Text('${_auditFeed.length} KAYIT', style: textTheme.labelSmall),
              ],
            ),
            const SizedBox(height: 12),
            if (_loadingFeed)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Center(
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 1.2, color: SimurgColors.champagneGold),
                  ),
                ),
              )
            else if (_auditFeed.isEmpty)
              _emptyStateCard(context)
            else
              ..._auditFeed.map((rec) => _AuditTile(record: rec)),
          ],
        ),
      ),
    );
  }

  Widget _sectionHeader(BuildContext context, String label) {
    return Text(label, style: Theme.of(context).textTheme.labelSmall?.copyWith(letterSpacing: 1.8));
  }

  Widget _buildCertificateCard(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: SimurgColors.anthraciteSurface,
        border: Border.all(color: SimurgColors.hairlineBorder, width: 0.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _roleChip('ÜYE', SimurgNodeRole.authorizedMember),
              const SizedBox(width: 10),
              _roleChip('PASİF RÖLE / LORA', SimurgNodeRole.relayOnly),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('GEÇERLİLİK SÜRESİ', style: textTheme.labelSmall),
              Text('$_validityDays GÜN', style: textTheme.labelSmall?.copyWith(color: SimurgColors.silkIvory)),
            ],
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: SimurgColors.champagneGold,
              inactiveTrackColor: SimurgColors.hairlineBorder,
              thumbColor: SimurgColors.champagneGold,
              trackHeight: 1.5,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
            ),
            child: Slider(
              min: 7,
              max: 365,
              divisions: 12,
              value: _validityDays.toDouble(),
              onChanged: (v) => setState(() => _validityDays = v.round()),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: _issueCertificate,
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: SimurgColors.champagneGold, width: 0.75),
                shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              child: Text(
                'ED25519 DAVET MÜHRÜ OLUŞTUR',
                style: textTheme.labelSmall?.copyWith(color: SimurgColors.champagneGold, letterSpacing: 1.6),
              ),
            ),
          ),
          if (_lastCert != null) ...[
            const SizedBox(height: 18),
            const Divider(),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('SON MÜHÜR PARMAK İZİ', style: textTheme.labelSmall),
                Text(_lastCert!.memberFingerprint, style: textTheme.labelSmall?.copyWith(color: SimurgColors.champagneGold)),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'QR YÜKÜ: ${_lastCert!.qrPayloadBase64.substring(0, _lastCert!.qrPayloadBase64.length.clamp(0, 42))}...',
              style: textTheme.labelSmall,
            ),
          ],
        ],
      ),
    );
  }

  Widget _roleChip(String label, SimurgNodeRole role) {
    final active = _selectedRole == role;
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() => _selectedRole = role);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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
            fontSize: 10,
            letterSpacing: 1.2,
            color: active ? SimurgColors.champagneGold : SimurgColors.brushedTitanium,
          ),
        ),
      ),
    );
  }

  Widget _emptyStateCard(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: SimurgColors.anthraciteSurface,
        border: Border.all(color: SimurgColors.hairlineBorder, width: 0.5),
      ),
      child: Text(
        'Senkronize edilmiş yeni zarf bulunmuyor. Mesh veya Tor .onion döngüsü bekleniyor.',
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: SimurgColors.brushedTitanium),
      ),
    );
  }
}

class _AuditTile extends StatelessWidget {
  final DecryptedAuditRecord record;
  const _AuditTile({required this.record});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: const BoxDecoration(
        color: SimurgColors.anthraciteSurface,
        border: Border(
          left: BorderSide(color: SimurgColors.champagneGold, width: 1.5),
          top: BorderSide(color: SimurgColors.hairlineBorder, width: 0.5),
          right: BorderSide(color: SimurgColors.hairlineBorder, width: 0.5),
          bottom: BorderSide(color: SimurgColors.hairlineBorder, width: 0.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(record.channelTag, style: textTheme.labelSmall?.copyWith(color: SimurgColors.champagneGold)),
              Text(
                '${record.timestampUtc.hour.toString().padLeft(2, '0')}:${record.timestampUtc.minute.toString().padLeft(2, '0')} UTC',
                style: textTheme.labelSmall,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text('${record.senderFingerprint}  →  ${record.recipientFingerprint}', style: textTheme.labelSmall?.copyWith(color: SimurgColors.silkIvory)),
          const SizedBox(height: 10),
          Text(record.decryptedPreview, style: textTheme.bodyMedium),
        ],
      ),
    );
  }
}
