// "Nuit en veille" ON A DEVICE, with the REAL app UI (login screens, role homes), driven together with
// tool/overnight_session_e2e.py which plays the part of the night: it reads the MARK: lines this test prints and
// cuts the network, switches the screen off and forces Doze, then restores everything.
//   python3 tool/overnight_session_e2e.py        (builds + runs this test; see the script for the prerequisites)
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:monokek_flutter/core/api/api_client.dart';
import 'package:monokek_flutter/features/auth/auth_controller.dart';
import 'package:monokek_flutter/main.dart' as app;
import 'package:shared_preferences/shared_preferences.dart';

const _api = String.fromEnvironment('LIVE_API', defaultValue: '127.0.0.1:8090');
const _sleepSeconds = int.fromEnvironment('SLEEP_SECONDS', defaultValue: 150);
const _wakelockSeconds = int.fromEnvironment('WAKELOCK_SECONDS', defaultValue: 45);

void mark(String m) => debugPrint('MARK:$m');

Future<void> waitFor(WidgetTester t, bool Function() ok, String what, {int seconds = 40}) async {
  for (var i = 0; i < seconds * 5; i++) {
    await t.pump(const Duration(milliseconds: 200));
    if (ok()) return;
  }
  throw TestFailure('introuvable apres ${seconds}s: $what');
}

bool shown(String s) => find.text(s).evaluate().isNotEmpty;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('3 roles: session survives a night asleep without network; kitchen screen stays on', timeout: const Timeout(Duration(minutes: 40)), (t) async {
    SharedPreferences.setMockInitialValues({'backend-ip': _api});
    await app.main();
    await t.pump(const Duration(seconds: 2));
    final container = ProviderScope.containerOf(t.element(find.byType(MaterialApp)));
    await container.read(authProvider.notifier).logout(remote: false); // clean slate (a previous run may have left a session)
    await waitFor(t, () => shown('SE CONNECTER'), 'ecran de connexion');

    Future<void> uiLogin(String email, String role) async {
      await waitFor(t, () => shown('SE CONNECTER'), 'ecran de connexion');
      final fields = find.byType(TextFormField);
      await t.enterText(fields.at(0), email);
      await t.enterText(fields.at(1), 'password');
      await t.tap(find.text('SE CONNECTER'));
      await waitFor(t, () => !shown('SE CONNECTER') && container.read(authProvider).isAuthenticated, 'connexion $role');
      expect(container.read(authProvider).user!.role, role);
      await t.pump(const Duration(seconds: 3)); // let the role home settle
      expect(shown('SE CONNECTER'), isFalse, reason: '$role: on the role home, not the login');
      mark('LOGGED_IN:$role');
    }

    Future<int> me() async => (await container.read(apiClientProvider).get('/api/me')).statusCode ?? 0;

    for (final (email, role) in [('cashier@resto.com', 'cashier'), ('waiter@resto.com', 'waiter'), ('kitchen@resto.com', 'kitchen')]) {
      await uiLogin(email, role);
      final tokenBefore = container.read(authProvider).token;
      final refreshBefore = container.read(authProvider).refreshToken;

      // --- the night: host cuts the network, screen off, Doze; the access token (1 min on this stack) expires meanwhile
      mark('SLEEP_BEGIN:$role');
      await Future<void>.delayed(const Duration(seconds: _sleepSeconds));
      mark('SLEEP_END:$role');
      await t.pump(const Duration(seconds: 1));

      // --- morning: what the user sees and what the server says
      expect(container.read(authProvider).isAuthenticated, isTrue, reason: '$role: still signed in after the night');
      expect(shown('SE CONNECTER'), isFalse, reason: '$role: never sent back to the login screen');
      var status = 0;
      for (var i = 0; i < 6 && status != 200; i++) {
        try {
          status = await me();
        } catch (_) {
          await Future<void>.delayed(const Duration(seconds: 3)); // network just came back
        }
      }
      expect(status, 200, reason: '$role: first request after the night works (silent refresh)');
      final after = container.read(authProvider);
      expect(after.isAuthenticated, isTrue);
      expect(after.token, isNot(tokenBefore), reason: '$role: access token was renewed');
      expect(after.refreshToken, isNot(refreshBefore), reason: '$role: refresh token rotated');
      expect(shown('SE CONNECTER'), isFalse);
      mark('MORNING_OK:$role');

      if (role == 'waiter') {
        // control for the wakelock check: no wakelock -> the host must see the screen go to sleep by itself
        mark('WAKELOCK_BEGIN:control');
        await Future<void>.delayed(const Duration(seconds: _wakelockSeconds));
        mark('WAKELOCK_END:control');
        await t.pump(const Duration(seconds: 2));
        expect(container.read(authProvider).isAuthenticated, isTrue);
      }
      if (role == 'kitchen') {
        mark('WAKELOCK_BEGIN:kitchen');
        await Future<void>.delayed(const Duration(seconds: _wakelockSeconds));
        mark('WAKELOCK_END:kitchen');
        await t.pump(const Duration(seconds: 2));
        expect(container.read(authProvider).isAuthenticated, isTrue);
      }

      await container.read(authProvider.notifier).logout(remote: false);
      await waitFor(t, () => shown('SE CONNECTER'), 'retour au login apres deconnexion');
      if (role == 'kitchen') {
        // wakelock released on sign-out: the host must now see the screen go to sleep again
        mark('WAKELOCK_BEGIN:released');
        await Future<void>.delayed(const Duration(seconds: _wakelockSeconds));
        mark('WAKELOCK_END:released');
      }
    }
    mark('ALL_DONE');
  });
}
