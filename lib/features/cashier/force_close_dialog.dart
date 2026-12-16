import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/envelope.dart';
import '../../core/theme/app_theme.dart';
import '../../data/cashier_api.dart';
import '../../models/cashier.dart';

/// Closes the session someone else left open on [register]: counted cash, reason and a manager's PIN.
/// Resolves with the Z report, null when dismissed. The expected amount is deliberately not shown (blind count).
Future<CloseReport?> showForceCloseDialog(BuildContext context, CashRegister register) => showDialog<CloseReport>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ForceCloseDialog(register: register),
    );

class _ForceCloseDialog extends ConsumerStatefulWidget {
  const _ForceCloseDialog({required this.register});
  final CashRegister register;
  @override
  ConsumerState<_ForceCloseDialog> createState() => _ForceCloseDialogState();
}

class _ForceCloseDialogState extends ConsumerState<_ForceCloseDialog> {
  final _amount = TextEditingController();
  final _reason = TextEditingController();
  final _pin = TextEditingController();
  bool _busy = false;

  bool get _valid => double.tryParse(_amount.text.trim()) != null && _reason.text.trim().isNotEmpty && _pin.text.length == 4;

  @override
  void dispose() {
    _amount.dispose();
    _reason.dispose();
    _pin.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_valid || _busy) return;
    setState(() => _busy = true);
    try {
      final report = await ref.read(cashierApiProvider).forceClose(
            widget.register.openSessionId!,
            double.parse(_amount.text.trim()),
            _reason.text.trim(),
            _pin.text,
          );
      if (mounted) Navigator.of(context).pop(report);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorMessage(e, 'Clôture impossible')), backgroundColor: Theme.of(context).colorScheme.error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.register;
    return AlertDialog(
      title: Text('Forcer la clôture — ${r.name}'),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Session ouverte par ${r.openedByUserName ?? 'un autre utilisateur'}. Comptez l\'argent présent dans la caisse.'),
            const SizedBox(height: 16),
            TextField(
              key: const Key('force-amount'),
              controller: _amount,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
              onChanged: (_) => setState(() {}),
              style: const TextStyle(fontSize: 22, fontFamily: 'monospace'),
              decoration: const InputDecoration(labelText: 'Montant compté (FCFA)'),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('force-reason'),
              controller: _reason,
              maxLength: 500,
              minLines: 2,
              maxLines: 3,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Motif', counterText: ''),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('force-pin'),
              controller: _pin,
              obscureText: true,
              keyboardType: TextInputType.number,
              maxLength: 4,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _submit(),
              style: const TextStyle(fontSize: 22, letterSpacing: 10, fontFamily: 'monospace'),
              decoration: const InputDecoration(labelText: 'Code PIN manager', counterText: ''),
            ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: const Text('RETOUR')),
        FilledButton(
          onPressed: (_valid && !_busy) ? _submit : null,
          style: FilledButton.styleFrom(backgroundColor: AppColors.slate950, foregroundColor: Colors.white),
          child: const Text('CLÔTURER'),
        ),
      ],
    );
  }
}
