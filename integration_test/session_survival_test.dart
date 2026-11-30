// Runs ON A DEVICE against a live stack: the app's real HTTP client, interceptors, TokenRefresher and secure storage.
//   adb reverse tcp:8090 tcp:8090
//   flutter test integration_test/session_survival_test.dart -d <device> --dart-define=POS_CLIENT_SECRET=...
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:monokek_flutter/core/api/api_client.dart';
import 'package:monokek_flutter/core/storage/app_storage.dart';
import 'package:monokek_flutter/features/auth/auth_controller.dart';

const _api = String.fromEnvironment('LIVE_API', defaultValue: '127.0.0.1:8090');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late AppStorage storage;
  late ProviderContainer c;

  ProviderContainer newContainer() => ProviderContainer(overrides: [storageProvider.overrideWithValue(storage)]);

  setUp(() async {
    storage = await AppStorage.create();
    await storage.setBackendIp(_api);
    await storage.clearSession();
    c = newContainer();
  });
  tearDown(() async {
    await storage.clearSession();
    c.dispose();
  });

  Future<int> me() async => (await c.read(apiClientProvider).get('/api/me')).statusCode ?? 0;

  testWidgets('login gives a long session and the secure storage keeps it', (t) async {
    final user = await c.read(authProvider.notifier).login('cashier@resto.com', 'password');
    expect(user.role, 'cashier');
    final left = c.read(authProvider).expiresAt!.difference(DateTime.now());
    expect(left.inMinutes, greaterThan(58), reason: 'access token lifetime comes from the server (default: 24 h)');
    // "app killed and relaunched": a fresh container reads the persisted session
    final c2 = newContainer();
    addTearDown(c2.dispose);
    expect(c2.read(authProvider).isAuthenticated, isTrue);
    expect(c2.read(authProvider).refreshToken, c.read(authProvider).refreshToken);
  });

  testWidgets('expired access token: the next request refreshes silently, 5 times in a row, user stays signed in', (t) async {
    await c.read(authProvider.notifier).login('waiter@resto.com', 'password');
    for (var i = 1; i <= 5; i++) {
      final before = c.read(authProvider);
      // what a phone waking up after > 1 h holds: an access token the server no longer accepts
      await c.read(authProvider.notifier).setTokens('eyJhbGciOiJSUzI1NiJ9.e30.perime', before.refreshToken, 3600);
      expect(await me(), 200, reason: 'round $i: the 401 interceptor must refresh and replay the request');
      final after = c.read(authProvider);
      expect(after.isAuthenticated, isTrue, reason: 'round $i: still signed in');
      expect(after.token, isNot('eyJhbGciOiJSUzI1NiJ9.e30.perime'));
      expect(after.refreshToken, isNot(before.refreshToken), reason: 'round $i: refresh token rotated');
    }
  });

  testWidgets('resume after sleep: token expiring within 20 min is renewed proactively, no 401 needed', (t) async {
    await c.read(authProvider.notifier).login('kitchen@resto.com', 'password');
    final s = c.read(authProvider);
    // 10 min left: below the 20 min resume margin, above the 5 min periodic margin
    await c.read(authProvider.notifier).setTokens(s.token!, s.refreshToken, 600);
    await c.read(tokenRefresherProvider).refreshIfNeeded(margin: const Duration(minutes: 5));
    expect(c.read(authProvider).token, s.token, reason: 'periodic 5 min margin: not yet');
    await c.read(tokenRefresherProvider).refreshIfNeeded(margin: const Duration(minutes: 20));
    final after = c.read(authProvider);
    expect(after.token, isNot(s.token), reason: 'resume margin renews it');
    expect(after.expiresAt!.difference(DateTime.now()).inMinutes, greaterThan(50));
    expect(await me(), 200);
  });

  testWidgets('parallel requests with an expired token share ONE refresh and all succeed', (t) async {
    await c.read(authProvider.notifier).login('waiter@resto.com', 'password');
    await c.read(authProvider.notifier).setTokens('eyJhbGciOiJSUzI1NiJ9.e30.perime', c.read(authProvider).refreshToken, 3600);
    final results = await Future.wait(List.generate(6, (_) => me()));
    expect(results, everyElement(200));
    expect(c.read(authProvider).isAuthenticated, isTrue);
  });

  testWidgets('really dead refresh token (revoked / unknown) is the ONLY thing that signs the user out', (t) async {
    await c.read(authProvider.notifier).login('cashier@resto.com', 'password');
    await c.read(authProvider.notifier).setTokens('eyJhbGciOiJSUzI1NiJ9.e30.perime', 'refresh-inconnu', 3600);
    try {
      await me();
    } catch (_) {}
    expect(c.read(authProvider).isAuthenticated, isFalse);
  });
}
