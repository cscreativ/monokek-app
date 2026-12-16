import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:monokek_flutter/core/api/api_client.dart';
import 'package:monokek_flutter/core/storage/app_storage.dart';
import 'package:monokek_flutter/core/theme/app_theme.dart';
import 'package:monokek_flutter/features/auth/auth_controller.dart';
import 'package:monokek_flutter/features/cashier/cashier_logout.dart';
import 'package:monokek_flutter/features/cashier/register_picker_page.dart';
import 'package:monokek_flutter/models/app_user.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);
  final (int, Object?) Function(RequestOptions) handler;
  final requests = <RequestOptions>[];

  Iterable<RequestOptions> where(String method, String path) => requests.where((r) => r.method == method && r.path == path);

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    final (status, body) = handler(options);
    return ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }

  @override
  void close({bool force = false}) {}
}

Future<void> settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 250));
}

class _Auth extends AuthController {
  int logouts = 0;

  @override
  AuthState build() => const AuthState(
        user: AppUser(id: 2, uuid: 'u', name: 'Binta', role: 'cashier', permissions: [], branchId: 1),
        token: 't',
      );

  @override
  Future<void> logout({bool remote = true}) async => logouts++;
}

Future<void> _pump(WidgetTester t, _Adapter adapter, _Auth auth, Widget home) async {
  t.view.physicalSize = const Size(1400, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  SharedPreferences.setMockInitialValues({});
  final storage = (await t.runAsync(AppStorage.create))!;
  await t.pumpWidget(ProviderScope(
    overrides: [
      storageProvider.overrideWithValue(storage),
      apiClientProvider.overrideWithValue(Dio()..httpClientAdapter = adapter),
      authProvider.overrideWith(() => auth),
    ],
    child: MaterialApp(theme: buildTheme(Brightness.light), home: home),
  ));
  await settle(t);
}

void main() {
  setUpAll(() => initializeDateFormatting('fr_FR'));

  testWidgets('a register left open by someone else is force-closed with a manager PIN', (t) async {
    var open = true;
    final adapter = _Adapter((o) {
      switch ('${o.method} ${o.path}') {
        case 'GET /api/cash/registers':
          return (200, [
            {'id': 3, 'name': 'Caisse 1', 'branchId': 1, 'isOpen': open, 'openedByUserName': open ? 'Awa' : null,
              'openSessionId': open ? 12 : null, 'openedByUserId': open ? 1 : null, 'openedAt': open ? '2026-12-15T08:00:00' : null},
          ]);
        case 'POST /api/cash/sessions/12/force-close':
          open = false;
          return (200, {'message': 'ok', 'report': {'openingAmount': 5000, 'totalPayments': 0, 'expectedTotal': 5000,
            'actualTotal': 4500, 'difference': -500, 'note': 'Clôture forcée par Chef : oubli', 'paymentsDetail': []}});
      }
      return (404, {'message': 'unexpected ${o.method} ${o.path}'});
    });

    await _pump(t, adapter, _Auth(), const RegisterPickerPage());
    await t.tap(find.text('FORCER LA CLÔTURE'));
    await settle(t);
    await t.enterText(find.byKey(const Key('force-amount')), '4500');
    await t.enterText(find.byKey(const Key('force-reason')), 'oubli');
    await t.enterText(find.byKey(const Key('force-pin')), '1234');
    await t.pump();
    await t.tap(find.text('CLÔTURER'));
    await settle(t);
    await settle(t);

    final body = adapter.where('POST', '/api/cash/sessions/12/force-close').single.data as Map;
    expect(body, {'closingAmount': 4500, 'reason': 'oubli', 'managerPin': '1234'});
    expect(find.text('SHIFT TERMINÉ'), findsOneWidget);
    await t.tap(find.text('FERMER'));
    await settle(t);
    expect(find.text('FORCER LA CLÔTURE'), findsNothing);
  });

  testWidgets('logging out with an open till warns first', (t) async {
    final auth = _Auth();
    final adapter = _Adapter((o) => (200, {'isOpen': true, 'session': {'id': 1, 'registerId': 3, 'registerName': 'Caisse 1'}}));
    await _pump(
      t,
      adapter,
      auth,
      Scaffold(body: Consumer(builder: (context, ref, _) => TextButton(onPressed: () => requestLogout(context, ref), child: const Text('OUT')))),
    );

    await t.tap(find.text('OUT'));
    await settle(t);
    expect(find.text('Votre caisse est encore ouverte'), findsOneWidget);
    await t.tap(find.text('ANNULER'));
    await settle(t);
    expect(auth.logouts, 0);

    await t.tap(find.text('OUT'));
    await settle(t);
    await t.tap(find.text('ME DÉCONNECTER QUAND MÊME'));
    await settle(t);
    expect(auth.logouts, 1);
  });
}
