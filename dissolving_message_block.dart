import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/sanctum_models.dart';
import '../theme/simurg_theme.dart';

class DissolvingMessageBlock extends StatefulWidget {
  final SanctumMessage message;
  final ValueChanged<String> onPurgeRequired;

  const DissolvingMessageBlock({
    super.key,
    required this.message,
    required this.onPurgeRequired,
  });

  @override
  State<DissolvingMessageBlock> createState() => _DissolvingMessageBlockState();
}

class _DissolvingMessageBlockState extends State<DissolvingMessageBlock>
    with SingleTickerProviderStateMixin {
  late final AnimationController _dissolveCtrl;
  late final Animation<double> _opacityAnim;
  late final Animation<double> _blurAnim;
  late final Animation<double> _riseAnim;
  late final Animation<double> _collapseAnim;

  Timer? _tickTimer;
  double _remainingRatio = 1.0;
  String _remainingLabel = '';
  bool _dissolving = false;

  @override
  void initState() {
    super.initState();
    _dissolveCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );

    _opacityAnim = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(parent: _dissolveCtrl, curve: const Interval(0.0, 0.72, curve: Curves.easeOut)),
    );
    _blurAnim = Tween<double>(begin: 0.0, end: 7.5).animate(
      CurvedAnimation(parent: _dissolveCtrl, curve: const Interval(0.0, 0.75, curve: Curves.easeIn)),
    );
    _riseAnim = Tween<double>(begin: 0.0, end: -8.0).animate(
      CurvedAnimation(parent: _dissolveCtrl, curve: const Interval(0.0, 0.75, curve: Curves.easeOut)),
    );
    _collapseAnim = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(parent: _dissolveCtrl, curve: const Interval(0.55, 1.0, curve: Curves.easeInOut)),
    );

    if (widget.message.expiresAtUtc != null) {
      _updateCountdown();
      _tickTimer = Timer.periodic(const Duration(milliseconds: 200), (_) => _updateCountdown());
    }
  }

  void _updateCountdown() {
    final expiresAt = widget.message.expiresAtUtc;
    if (expiresAt == null || _dissolving) return;

    final now = DateTime.now().toUtc();
    final totalMs = expiresAt.difference(widget.message.createdAtUtc).inMilliseconds.clamp(1, 1 << 30);
    final remMs = expiresAt.difference(now).inMilliseconds;

    if (remMs <= 0) {
      _triggerDissolve();
      return;
    }

    final secs = (remMs / 1000).ceil();
    final formatted = secs >= 3600
        ? '${secs ~/ 3600}s ${(secs % 3600) ~/ 60}d'
        : secs >= 60
            ? '${secs ~/ 60}d ${secs % 60}sn'
            : '${secs}sn';

    if (mounted) {
      setState(() {
        _remainingRatio = (remMs / totalMs).clamp(0.0, 1.0);
        _remainingLabel = formatted;
      });
    }
  }

  Future<void> _triggerDissolve() async {
    if (_dissolving) return;
    _dissolving = true;
    _tickTimer?.cancel();

    HapticFeedback.selectionClick();
    await _dissolveCtrl.forward();
    if (mounted) {
      widget.onPurgeRequired(widget.message.id);
    }
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    _dissolveCtrl.dispose();
    super.dispose();
  }

  String _routeBadge(DeliveryRoute route, int hops) {
    switch (route) {
      case DeliveryRoute.bleMesh:
        return hops > 1 ? 'MESH · $hops HOP' : 'BLE MESH';
      case DeliveryRoute.wifiDirect:
        return 'WI-FI DIRECT';
      case DeliveryRoute.loraBridge:
        return 'LORA 868';
      case DeliveryRoute.torOnion:
        return 'TOR · .ONION';
      case DeliveryRoute.queuedOffline:
        return 'KUYRUKTA · OFF-GRID';
    }
  }

  @override
  Widget build(BuildContext context) {
    final msg = widget.message;
    final textTheme = Theme.of(context).textTheme;
    final isOut = msg.isOutgoing;

    return AnimatedBuilder(
      animation: _dissolveCtrl,
      builder: (context, child) {
        return SizeTransition(
          sizeFactor: _collapseAnim,
          axisAlignment: -1.0,
          child: Opacity(
            opacity: _opacityAnim.value,
            child: Transform.translate(
              offset: Offset(0, _riseAnim.value),
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(
                  sigmaX: _blurAnim.value,
                  sigmaY: _blurAnim.value,
                ),
                child: child,
              ),
            ),
          ),
        );
      },
      child: Padding(
        padding: EdgeInsets.only(
          top: 8,
          bottom: 12,
          left: isOut ? 36 : 0,
          right: isOut ? 0 : 36,
        ),
        child: Container(
          decoration: BoxDecoration(
            color: isOut ? SimurgColors.anthraciteSurface : SimurgColors.obsidianBase,
            border: Border(
              right: isOut
                  ? const BorderSide(color: SimurgColors.champagneGold, width: 1.5)
                  : const BorderSide(color: SimurgColors.hairlineBorder, width: 0.5),
              left: isOut
                  ? const BorderSide(color: SimurgColors.hairlineBorder, width: 0.5)
                  : const BorderSide(color: SimurgColors.brushedTitanium, width: 1.0),
              top: const BorderSide(color: SimurgColors.hairlineBorder, width: 0.5),
              bottom: const BorderSide(color: SimurgColors.hairlineBorder, width: 0.5),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      msg.body,
                      style: textTheme.bodyMedium?.copyWith(
                        color: SimurgColors.silkIvory,
                        letterSpacing: 0.15,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _routeBadge(msg.route, msg.hopCount),
                          style: textTheme.labelSmall?.copyWith(
                            fontSize: 10,
                            color: msg.route == DeliveryRoute.queuedOffline
                                ? SimurgColors.brushedTitanium
                                : SimurgColors.champagneGold.withValues(alpha: 0.85),
                          ),
                        ),
                        Row(
                          children: [
                            if (msg.expiresAtUtc != null) ...[
                              Icon(
                                Icons.hourglass_bottom_rounded,
                                size: 11,
                                color: _remainingRatio < 0.2
                                    ? SimurgColors.deepCrimson
                                    : SimurgColors.brushedTitanium,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                _remainingLabel,
                                style: textTheme.labelSmall?.copyWith(
                                  fontSize: 10,
                                  color: _remainingRatio < 0.2
                                      ? SimurgColors.deepCrimson
                                      : SimurgColors.brushedTitanium,
                                ),
                              ),
                              const SizedBox(width: 10),
                            ],
                            Text(
                              '${msg.createdAtUtc.hour.toString().padLeft(2, '0')}:${msg.createdAtUtc.minute.toString().padLeft(2, '0')}',
                              style: textTheme.labelSmall?.copyWith(fontSize: 10),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (msg.expiresAtUtc != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: _remainingRatio,
                    child: Container(
                      height: 1.0,
                      color: _remainingRatio < 0.2
                          ? SimurgColors.deepCrimson
                          : SimurgColors.champagneGold.withValues(alpha: 0.65),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
