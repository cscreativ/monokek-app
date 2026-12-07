import 'package:flutter_test/flutter_test.dart';
import 'package:monokek_flutter/core/sound/alert_policy.dart';
import 'package:monokek_flutter/core/sse/notifications_service.dart';

void main() {
  test('a slip that did not come out rings and says which table', () {
    const event = SseEvent('print.failed', {'orderId': 7, 'tableName': 'T4', 'reason': 'not_printed'});

    expect(alertFor(event, myUserId: 1), AlertKind.printFailed);
    expect(printFailedMessage(event.map), contains('table T4'));
    expect(printFailedMessage(event.map), contains('réimprimez'));
  });

  test('no printer at all is said plainly, with the order number when there is no table', () {
    final message = printFailedMessage({'orderId': 7, 'tableName': '', 'reason': 'no_printer'});

    expect(message, contains('commande #7'));
    expect(message, contains('aucune imprimante'));
  });
}
