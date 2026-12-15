import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../bridge/simurg_core_bridge.dart';
import '../theme/simurg_theme.dart';

class VaultGateScreen extends StatefulWidget {
  final SimurgCoreBridge core;
  final VoidCallback onOpenMemberHorizon;
  final VoidCallback onOpenFounderConsole;
  final VoidCallback onOpenDecoyHorizon;

  const VaultGateScreen({
    super.key,
    required this.core,
    required this.onOpenMemberHorizon,
    required this.onOpenFounderConsole,
    required this.onOpenDecoyHorizon,
  });

  @override
  State<VaultGateScreen> createState() => _VaultGateScreenState();
}

class _VaultGateScreenState extends State<VaultGateScreen> with SingleTickerProviderStateMixin {
  static const int _pinLength = 6;
  String _pin = '';
  bool _verifying = false;
  bool _shakeError = false;
  late final AnimationController _fadeController;

  @override
  void initState() {
    super.initState();
    _fadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    )..value = 1.0;
  }

  @override
  void dispose() {
    _fadeController.dispose();
    super.dispose();
  }

  Future<void> _onDigitPressed(String digit) async {
    if (_verifying || _pin.length >= _pinLength) return;
    HapticFeedback.selectionClick();
    setState(() {
      _shakeError = false;
      _pin += digit;
    });

    if (_pin.length == _pinLength) {
      await _submitPin();
    }
  }

  void _onBackspace() {
    if (_verifying || _pin.isEmpty) return;
    HapticFeedback.lightImpact();
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  Future<void> _submitPin() async {
    setState(() => _verifying = true);
    final submitted = _pin;
    _pin = '';

    final started = DateTime.now();
    final result = await widget.core.evaluateVaultPin(submitted);

    final elapsedMs = DateTime.now().difference(started).inMilliseconds;
    if (elapsedMs < 380) {
      await Future.delayed(Duration(milliseconds: 380 - elapsedMs));
    }

    if (!mounted) return;

    if (result == VaultAccessResult.denied) {
      HapticFeedback.heavyImpact();
      setState(() {
        _verifying = false;
        _shakeError = true;
      });
      return;
    }

    HapticFeedback.mediumImpact();
    await _fadeController.reverse();
    if (!mounted) return;

    switch (result) {
      case VaultAccessResult.founderSovereign:
        widget.onOpenFounderConsole();
        break;
      case VaultAccessResult.normalMember:
        widget.onOpenMemberHorizon();
        break;
      case VaultAccessResult.duressWipedDecoy:
        widget.onOpenDecoyHorizon();
        break;
      case VaultAccessResult.denied:
        break;
    }
  }

  Future<void> _triggerBiometric() async {
    if (_verifying) return;
    HapticFeedback.lightImpact();
    final result = await widget.core.unlockWithBiometrics();
    if (!mounted) return;

    if (result == VaultAccessResult.founderSovereign) {
      HapticFeedback.mediumImpact();
      widget.onOpenFounderConsole();
    } else if (result == VaultAccessResult.normalMember) {
      HapticFeedback.mediumImpact();
      widget.onOpenMemberHorizon();
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      backgroundColor: SimurgColors.obsidianBase,
      body: SafeArea(
        child: FadeTransition(
          opacity: _fadeController,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 5,
                      height: 5,
                      decoration: const BoxDecoration(
                        color: SimurgColors.champagneGold,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text('OFF-GRID · TOR HAZIR · GPS KAPALI', style: textTheme.labelSmall),
                  ],
                ),
                const Spacer(flex: 2),
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: SimurgColors.champagneGold.withValues(alpha: 0.65),
                      width: 0.75,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: const Text(
                    'S',
                    style: TextStyle(
                      fontFamily: 'CormorantGaramond',
                      fontSize: 24,
                      fontWeight: FontWeight.w400,
                      color: SimurgColors.champagneGold,
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Text('S I M U R G', style: textTheme.displaySmall),
                const SizedBox(height: 8),
                Text('KASA DOĞRULAMASI', style: textTheme.labelSmall?.copyWith(letterSpacing: 2.4)),
                const SizedBox(height: 36),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(_pinLength, (index) {
                    final filled = index < _pin.length;
                    final borderColor = _shakeError
                        ? SimurgColors.deepCrimson
                        : (filled ? SimurgColors.champagneGold : SimurgColors.hairlineBorder);
                    return AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      margin: const EdgeInsets.symmetric(horizontal: 10),
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: filled ? SimurgColors.champagneGold : Colors.transparent,
                        border: Border.all(color: borderColor, width: 1.0),
                      ),
                    );
                  }),
                ),
                const Spacer(flex: 2),
                _buildKeypad(),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildKeypad() {
    const rows = [
      ['1', '2', '3'],
      ['4', '5', '6'],
      ['7', '8', '9'],
    ];

    return Column(
      children: [
        for (final row in rows) ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: row.map((d) => _KeyButton(label: d, onTap: () => _onDigitPressed(d))).toList(),
          ),
          const SizedBox(height: 18),
        ],
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _KeyIconButton(icon: Icons.fingerprint_outlined, onTap: _triggerBiometric),
            _KeyButton(label: '0', onTap: () => _onDigitPressed('0')),
            _KeyIconButton(icon: Icons.backspace_outlined, onTap: _onBackspace),
          ],
        ),
      ],
    );
  }
}

class _KeyButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _KeyButton({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(36),
      splashColor: SimurgColors.champagneGold.withValues(alpha: 0.08),
      highlightColor: SimurgColors.elevatedSlate,
      child: Container(
        width: 72,
        height: 72,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: SimurgColors.hairlineBorder, width: 0.5),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: const TextStyle(
            fontFamily: 'Inter',
            fontSize: 22,
            fontWeight: FontWeight.w300,
            color: SimurgColors.silkIvory,
          ),
        ),
      ),
    );
  }
}

class _KeyIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _KeyIconButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(36),
      child: SizedBox(
        width: 72,
        height: 72,
        child: Icon(icon, size: 22, color: SimurgColors.brushedTitanium),
      ),
    );
  }
}
