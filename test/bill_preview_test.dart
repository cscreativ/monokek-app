import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monokek_flutter/data/pos_api.dart';

/// Records the request and answers with the server's `{status, message, data}` envelope (or an error).
class _Server implements HttpClientAdapter {
  RequestOptions? last;
  int status = 200;
  Object body = {'status': 'success', 'message': 'Pré-facture envoyée à l\'imprimante', 'data': {'previewNumber': 2}};

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    last = options;
    return ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late _Server server;
  late PosApi api;

  setUp(() {
    server = _Server();
    api = PosApi(Dio(BaseOptions(baseUrl: 'http://x'))..httpClientAdapter = server);
  });

  test('billPreview POSTs to the order\'s pre-bill endpoint (by uuid, no payment involved) and returns the paper number', () async {
    final n = await api.billPreview('11111111-2222-3333-4444-555555555555');

    expect(server.last!.method, 'POST');
    expect(server.last!.path, '/api/pos/orders/11111111-2222-3333-4444-555555555555/bill-preview');
    expect(n, 2);
  });

  test('an order already paid or cancelled is refused by the server: the error reaches the caller (shown as a toast)', () async {
    server.status = 409;
    server.body = {'status': 'error', 'message': 'Cette commande est déjà payée.'};

    expect(() => api.billPreview('u'), throwsA(isA<DioException>()));
  });
}
