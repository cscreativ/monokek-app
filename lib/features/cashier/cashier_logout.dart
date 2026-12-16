import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/envelope.dart';
import '../../core/roles.dart';
import '../../data/cashier_api.dart';
import '../auth/auth_controller.dart';
import 'cash_dialogs.dart';

enum _Choice { close, leave }

/// Logout for every screen a cashier can leave from: an open till stays open on the server and blocks the register for
/// the others, so say it and offer to close. Never blocks the logout itself (break, network down).
Future<void> requestLogout(BuildContext context, WidgetRef ref) async {
  final auth = ref.read(authProvider.notifier);
  if (ref.read(authProvider).user?.role != Roles.cashier) return auth.logout();

  final api = ref.read(cashierApiProvider);
  String registerName;
  try {
    final status = await api.status().timeout(const Duration(seconds: 4));
    if (!status.isOpen) return auth.logout();
    registerName = status.session?.registerName ?? '';
  } catch (_) {
    return auth.logout();
  }
  if (!context.mounted) return;

  final choice = await showDialog<_Choice>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Votre caisse est encore ouverte'),
      content: Text('$registerName restera occupée : personne d\'autre ne pourra l\'ouvrir tant qu\'elle n\'est pas clôturée.'),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('ANNULER')),
        TextButton(onPressed: () => Navigator.of(ctx).pop(_Choice.leave), child: const Text('ME DÉCONNECTER QUAND MÊME')),
        FilledButton(onPressed: () => Navigator.of(ctx).pop(_Choice.close), child: const Text('CLÔTURER LA CAISSE')),
      ],
    ),
  );
  if (choice == null) return;

  if (choice == _Choice.close) {
    try {
      final summary = await api.currentSummary();
      if (!context.mounted) return;
      final report = await showCloseShiftDialog(context, summary);
      if (report == null) return;
      if (context.mounted) await showCloseReportDialog(context, report);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorMessage(e, 'Impossible de clôturer la caisse'))));
      }
      return;
    }
  }
  await auth.logout();
}
