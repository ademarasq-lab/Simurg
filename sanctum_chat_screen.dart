import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/sanctum_models.dart';
import '../theme/simurg_theme.dart';
import '../widgets/dissolving_message_block.dart';

class SanctumChatScreen extends StatefulWidget {
  final PeerIdentitySummary peer;
  final SimurgSanctumController controller;
  final VoidCallback onOpenSealRitual;

  const SanctumChatScreen({
    super.key,
    required this.peer,
    required this.controller,
    required this.onOpenSealRitual,
  });

  @override
  State<SanctumChatScreen> createState() => _SanctumChatScreenState();
}

class _SanctumChatScreenState extends State<SanctumChatScreen> {
  final _inputCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();

  Duration? _selectedTtl = const Duration(minutes: 5);
  bool _sending = false;

  static const List<({String label, Duration? duration})> _ttlPresets = [
    (label: '30 SN', duration: Duration(seconds: 30)),
    (label: '5 DK', duration: Duration(minutes: 5)),
    (label: '1 SA', duration: Duration(hours: 1)),
    (label: 'KALICI', duration: null),
  ];

  @override
  void dispose() {
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleSend() async {
    if (widget.peer.trustState == PeerTrustState.keyMismatchAlert) return;
    final text = _inputCtrl.text.trim();
    if (text.isEmpty || _sending) return;

    HapticFeedback.lightImpact();
    _inputCtrl.clear();

    setState(() => _sending = true);
    try {
      await widget.controller.sendEncryptedMessage(
        peerFingerprint: widget.peer.fingerprintShort,
        plaintext: text,
        selfDestructAfter: _selectedTtl,
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _openTtlPicker() {
    HapticFeedback.selectionClick();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: SimurgColors.anthraciteSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.zero,
        side: BorderSide(color: SimurgColors.hairlineBorder, width: 0.5),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'OTOMATİK İMHA SÜRESİ',
                  style: Theme.of(ctx).textTheme.labelSmall?.copyWith(letterSpacing: 1.8),
                ),
                const SizedBox(height: 16),
                Row(
                  children: _ttlPresets.map((preset) {
                    final active = _selectedTtl == preset.duration;
                    return Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: GestureDetector(
                          onTap: () {
                            HapticFeedback.selectionClick();
                            setState(() => _selectedTtl = preset.duration);
                            Navigator.pop(ctx);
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
                              preset.label,
                              style: TextStyle(
                                fontFamily: 'JetBrainsMono',
                                fontSize: 11,
                                color: active ? SimurgColors.champagneGold : SimurgColors.brushedTitanium,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _ttlBadgeText() {
    final d = _selectedTtl;
    if (d == null) return 'KALICI';
    if (d.inSeconds < 60) return '${d.inSeconds}SN';
    if (d.inMinutes < 60) return '${d.inMinutes}DK';
    return '${d.inHours}SA';
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final locked = widget.peer.trustState == PeerTrustState.keyMismatchAlert;
    final verified = widget.peer.trustState == PeerTrustState.verifiedSeal;

    return Scaffold(
      backgroundColor: SimurgColors.obsidianBase,
      appBar: AppBar(
        backgroundColor: SimurgColors.obsidianBase,
        elevation: 0,
        titleSpacing: 0,
        title: GestureDetector(
          onTap: () {
            HapticFeedback.selectionClick();
            widget.onOpenSealRitual();
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(widget.peer.alias, style: textTheme.titleMedium),
                  const SizedBox(width: 8),
                  Icon(
                    locked
                        ? Icons.gpp_maybe_outlined
                        : (verified ? Icons.verified_outlined : Icons.shield_outlined),
                    size: 15,
                    color: locked
                        ? SimurgColors.deepCrimson
                        : (verified ? SimurgColors.champagneGold : SimurgColors.brushedTitanium),
                  ),
                ],
              ),
              Text('${widget.peer.fingerprintShort} · E2EE ÇİFT SARIM', style: textTheme.labelSmall?.copyWith(fontSize: 10)),
            ],
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'QR Mühür Doğrulama',
            icon: const Icon(Icons.qr_code_2_outlined, color: SimurgColors.champagneGold, size: 20),
            onPressed: () {
              HapticFeedback.selectionClick();
              widget.onOpenSealRitual();
            },
          ),
          const SizedBox(width: 6),
        ],
        bottom: const PreferredSize(preferredSize: Size.fromHeight(0.5), child: Divider()),
      ),
      body: Column(
        children: [
          if (locked)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              color: SimurgColors.deepCrimson.withValues(alpha: 0.16),
              child: Row(
                children: [
                  const Icon(Icons.lock_outline, size: 16, color: SimurgColors.deepCrimson),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'ANAHTAR UYUŞMAZLIĞI: Sohbet kilitlendi. Devam etmek için yüz yüze QR Mührü yenileyin.',
                      style: textTheme.labelSmall?.copyWith(color: SimurgColors.silkIvory),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: StreamBuilder<List<SanctumMessage>>(
              stream: widget.controller.watchMessages(widget.peer.fingerprintShort),
              builder: (context, snapshot) {
                final messages = snapshot.data ?? const <SanctumMessage>[];
                if (messages.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 40),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'M A H R E M   O D A',
                            style: textTheme.labelSmall?.copyWith(
                              color: SimurgColors.champagneGold,
                              letterSpacing: 2.4,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Tüm iletiler 4 KB sabit bloklarda şifrelenir; cihazdan asla GPS veya ham metadata çıkmaz.',
                            textAlign: TextAlign.center,
                            style: textTheme.bodyMedium?.copyWith(color: SimurgColors.brushedTitanium, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                return ListView.builder(
                  controller: _scrollCtrl,
                  reverse: true,
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                  itemCount: messages.length,
                  itemBuilder: (context, index) {
                    final msg = messages[index];
                    return DissolvingMessageBlock(
                      key: ValueKey(msg.id),
                      message: msg,
                      onPurgeRequired: (id) => widget.controller.purgeExpiredMessage(id),
                    );
                  },
                );
              },
            ),
          ),
          const Divider(),
          SafeArea(
            top: false,
            child: Container(
              color: SimurgColors.obsidianBase,
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  GestureDetector(
                    onTap: locked ? null : _openTtlPicker,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
                      decoration: BoxDecoration(
                        border: Border.all(color: SimurgColors.hairlineBorder, width: 0.5),
                      ),
                      child: Text(
                        _ttlBadgeText(),
                        style: textTheme.labelSmall?.copyWith(
                          color: _selectedTtl != null ? SimurgColors.champagneGold : SimurgColors.brushedTitanium,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _inputCtrl,
                      enabled: !locked,
                      minLines: 1,
                      maxLines: 4,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _handleSend(),
                      enableSuggestions: false,
                      autocorrect: false,
                      style: textTheme.bodyMedium,
                      decoration: InputDecoration(
                        hintText: locked ? 'Mühür doğrulaması bekleniyor' : 'Şifreli ileti...',
                        hintStyle: textTheme.bodyMedium?.copyWith(
                          color: SimurgColors.brushedTitanium.withValues(alpha: 0.7),
                        ),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        filled: true,
                        fillColor: SimurgColors.anthraciteSurface,
                        border: const OutlineInputBorder(
                          borderRadius: BorderRadius.zero,
                          borderSide: BorderSide(color: SimurgColors.hairlineBorder, width: 0.5),
                        ),
                        enabledBorder: const OutlineInputBorder(
                          borderRadius: BorderRadius.zero,
                          borderSide: BorderSide(color: SimurgColors.hairlineBorder, width: 0.5),
                        ),
                        focusedBorder: const OutlineInputBorder(
                          borderRadius: BorderRadius.zero,
                          borderSide: BorderSide(color: SimurgColors.champagneGold, width: 0.6),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  GestureDetector(
                    onTap: locked ? null : _handleSend,
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: locked ? SimurgColors.anthraciteSurface : SimurgColors.elevatedSlate,
                        border: Border.all(
                          color: locked
                              ? SimurgColors.hairlineBorder
                              : SimurgColors.champagneGold.withValues(alpha: 0.75),
                          width: 0.6,
                        ),
                      ),
                      child: Icon(
                        Icons.arrow_upward_rounded,
                        size: 18,
                        color: locked ? SimurgColors.brushedTitanium : SimurgColors.champagneGold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
