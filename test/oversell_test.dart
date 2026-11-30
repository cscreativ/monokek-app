import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monokek_flutter/core/api/api_client.dart';
import 'package:monokek_flutter/core/storage/app_storage.dart';
import 'package:monokek_flutter/features/pos/cart_store.dart';
import 'package:monokek_flutter/features/pos/pos_providers.dart';
import 'package:monokek_flutter/features/pos/stock_guard.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Answers GET /api/admin/settings with whatever [allowOversell] currently is (null = server error).
class _Settings implements HttpClientAdapter {
  bool? allowOversell = true;
  int calls = 0;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    calls++;
    if (allowOversell == null) return ResponseBody.fromString('boom', 500);
    return ResponseBody.fromString(jsonEncode({'allow_oversell': allowOversell}), 200, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late _Settings server;
  late ProviderContainer c;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'backend-ip': 'localhost:8090'});
    final storage = await AppStorage.create();
    server = _Settings();
    final dio = Dio()..httpClientAdapter = server;
    c = ProviderContainer(overrides: [storageProvider.overrideWithValue(storage), apiClientProvider.overrideWithValue(dio)]);
  });
  tearDown(() => c.dispose());

  test('product with stock 0 is refused by default, allowed once "vente en stock insuffisant" is on', () {
    const cart = CartState();
    bool blocked({required bool allow}) => wouldExceedStock(
        allowOversell: allow, cart: cart, order: null, productId: 7, productType: 'storable', stockCount: 0);
    expect(blocked(allow: false), isTrue);
    expect(blocked(allow: true), isFalse);
  });

  test('the setting is fetched from the server, and re-read after a refresh', () async {
    expect(await c.read(allowOversellProvider.future), isTrue);
    server.allowOversell = false;
    expect(await c.read(allowOversellProvider.future), isTrue, reason: 'cached until invalidated');
    c.invalidate(allowOversellProvider);
    expect(await c.read(allowOversellProvider.future), isFalse);
  });

  test('a failing settings call means "not allowed" (never blocks the app, never oversells by accident)', () async {
    server.allowOversell = null;
    expect(await c.read(allowOversellProvider.future), isFalse);
  });
}
