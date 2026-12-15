import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'bridge/simurg_core_bridge.dart';
import 'bridge/simurg_in_memory_adapter.dart';
import 'models/horizon_models.dart';
import 'models/sanctum_models.dart';
import 'screens/decoy_horizon_screen.dart';
import 'screens/founder_console_screen.dart';
import 'screens/horizon_screen.dart';
import 'screens/mirage_control_screen.dart';
import 'screens/sanctum_chat_screen.dart';
import 'screens/seal_ritual_screen.dart';
import 'screens/vault_gate_screen.dart';
import 'theme/simurg_theme.dart';

const bool kSimurgDemoMode = bool.fromEnvironment(
  'SIMURG_DEMO_MODE',
  defaultValue: true,
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (kSimurgDemoMode) {
    final demo = SimurgInMemoryAdapter();
    runApp(SimurgApp(
      coreBridge: demo,
      horizonController: demo,
      sanctumController: demo,
    ));
    return;
  }

  throw UnsupportedError(
    'Üretim modu için önce `flutter_rust_bridge_codegen generate` çalıştırıp '
    'SimurgRustProductionAdapter örneğini bağlayın.',
  );
}

class SimurgApp extends StatefulWidget {
  final SimurgCoreBridge coreBridge;
  final SimurgHorizonController horizonController;
  final SimurgSanctumController sanctumController;

  const SimurgApp({
    super.key,
    required this.coreBridge,
    required this.horizonController,
    required this.sanctumController,
  });

  @override
  State<SimurgApp> createState() => _SimurgAppState();
}

class _SimurgAppState extends State<SimurgApp> with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();

  static const Duration _inactivityLimit = Duration(minutes: 2);
  Timer? _inactivityTimer;
  bool _vaultUnlocked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        systemNavigationBarColor: SimurgColors.obsidianBase,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
    );
  }

  @override
  void dispose() {
    _inactivityTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _lockAndResetToGate();
    }
  }

  void _resetInactivityTimer() {
    if (!_vaultUnlocked) return;
    _inactivityTimer?.cancel();
    _inactivityTimer = Timer(_inactivityLimit, _lockAndResetToGate);
  }

  Future<void> _lockAndResetToGate() async {
    _inactivityTimer?.cancel();
    if (!_vaultUnlocked) return;
    _vaultUnlocked = false;
    await widget.horizonController.lockVaultNow();

    _navKey.currentState?.pushAndRemoveUntil(
      _obsidianFadeRoute(_buildVaultGate()),
      (_) => false,
    );
  }

  PageRoute<void> _obsidianFadeRoute(Widget page) {
    return PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 220),
      reverseTransitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (_, __, ___) => page,
      transitionsBuilder: (_, anim, __, child) => FadeTransition(opacity: anim, child: child),
    );
  }

  void _enterHorizon({required bool isFounder}) {
    _vaultUnlocked = true;
    _resetInactivityTimer();

    _navKey.currentState?.pushAndRemoveUntil(
      _obsidianFadeRoute(
        HorizonScreen(
          controller: widget.horizonController,
          isFounderDevice: isFounder,
          onOpenSanctum: (peer) => _pushSanctum(peer),
          onStartNewPairing: () => _pushSealRitual(
            const PeerIdentitySummary(
              alias: 'Yeni Düğüm',
              fingerprintShort: 'BEKLENİYOR',
              safetyBlocks12: [
                '----', '----', '----', '----',
                '----', '----', '----', '----',
                '----', '----', '----', '----',
              ],
              trustState: PeerTrustState.unverifiedRootCa,
              myPairingQrPayload: 'SIMURG-LOCAL-CERT-PAYLOAD',
            ),
          ),
          onOpenMiragePanel: _pushMiragePanel,
          onOpenFounderConsole: isFounder ? _pushFounderConsole : null,
          onVaultLocked: _lockAndResetToGate,
        ),
      ),
      (_) => false,
    );
  }

  void _enterDecoyHorizon() {
    _vaultUnlocked = true;
    _resetInactivityTimer();

    _navKey.currentState?.pushAndRemoveUntil(
      _obsidianFadeRoute(
        DecoyHorizonScreen(
          onVaultLocked: () {
            _vaultUnlocked = false;
            _inactivityTimer?.cancel();
            _navKey.currentState?.pushAndRemoveUntil(
              _obsidianFadeRoute(_buildVaultGate()),
              (_) => false,
            );
          },
        ),
      ),
      (_) => false,
    );
  }

  void _pushFounderConsole() {
    _navKey.currentState?.push(_obsidianFadeRoute(FounderConsoleScreen(core: widget.coreBridge, onOpenMiragePanel: _pushMiragePanel)));
  }

  void _pushMiragePanel() {
    _navKey.currentState?.push(_obsidianFadeRoute(MirageControlScreen(core: widget.coreBridge)));
  }

  void _pushSanctum(PeerIdentitySummary peer) {
    _navKey.currentState?.push(
      _obsidianFadeRoute(
        SanctumChatScreen(
          peer: peer,
          controller: widget.sanctumController,
          onOpenSealRitual: () => _pushSealRitual(peer),
        ),
      ),
    );
  }

  void _pushSealRitual(PeerIdentitySummary peer) {
    _navKey.currentState?.push(
      _obsidianFadeRoute(
        SealRitualScreen(
          peer: peer,
          controller: widget.sanctumController,
        ),
      ),
    );
  }

  Widget _buildVaultGate() {
    return VaultGateScreen(
      core: widget.coreBridge,
      onOpenMemberHorizon: () => _enterHorizon(isFounder: false),
      onOpenFounderConsole: () => _enterHorizon(isFounder: true),
      onOpenDecoyHorizon: _enterDecoyHorizon,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _resetInactivityTimer(),
      child: MaterialApp(
        title: 'Simurg',
        debugShowCheckedModeBanner: false,
        theme: SimurgTheme.build(),
        navigatorKey: _navKey,
        home: _buildVaultGate(),
      ),
    );
  }
}
