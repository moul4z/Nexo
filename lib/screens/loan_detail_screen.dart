import '../utils/finance_input.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../models/models.dart';
import '../providers/app_provider.dart';
import '../widgets/shared_widgets.dart';
import '../theme/app_theme.dart';
import '../l10n/app_localizations.dart';
import '../utils/snackbar.dart';
import 'loans_screen.dart';
import '../widgets/nexo_brand.dart';
import '../widgets/nexo_ui.dart';

class LoanDetailScreen extends StatefulWidget {
  final Loan loan;
  const LoanDetailScreen({super.key, required this.loan});

  @override
  State<LoanDetailScreen> createState() => _LoanDetailScreenState();
}

class _LoanDetailScreenState extends State<LoanDetailScreen> {
  late Loan _loan;

  @override
  void initState() {
    super.initState();
    _loan = widget.loan;
  }

  void _openLogPaymentSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => _LogPaymentSheet(loan: _loan),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;

    // Refresh local loan reference in case it was edited
    _loan = app.loans.firstWhere((l) => l.id == _loan.id, orElse: () => _loan);

    final payments = app.loanPaymentsFor(_loan.id);
    final totalPaid = app.loanTotalPaid(_loan);
    final remaining = app.loanRemaining(_loan);
    final progress = app.loanProgress(_loan);
    final cur = _loan.currency;
    final hidden = app.settings.hideBalance;
    String money(double v, String code) => formatShown(v, code, hidden);

    final df = DateFormat('dd/MM/yyyy');

    return Scaffold(
      appBar: AppBar(
        title: Text(_loan.name),
        actions: [
          IconButton(
            tooltip: 'Editar empréstimo',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () {
              showModalBottomSheet(
                context: context,
                isScrollControlled: true,
                builder: (_) => LoanSheet(existing: _loan),
              );
            },
          ),
          IconButton(
            tooltip: 'Excluir empréstimo',
            icon: const Icon(Icons.delete_outline),
            onPressed: () {
              showDialog(
                context: context,
                builder: (c) => AlertDialog(
                  title: Text(l10n.loans_deleteLoan),
                  content: Text(l10n.loans_confirmDeleteLoan),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(c),
                      child: Text(l10n.shared_widgets_cancel),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(
                          foregroundColor: NexoTones.expense(context)),
                      onPressed: () async {
                        Navigator.pop(c); // close dialog
                        final undo = await app.deleteLoanWithUndo(_loan.id);
                        if (context.mounted) {
                          showAppSnackbar(
                            context,
                            'Excluído: ${_loan.name}',
                            onUndo: undo,
                          );
                          Navigator.pop(context);
                        }
                      },
                      child: Text(l10n.shared_widgets_delete_),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
      body: ListView(
        padding: pagePadding(context, bottom: 100),
        children: [
          NexoInkPanel(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(_loan.isSettled ? l10n.loans_settled : 'Falta pagar',
                    style: const TextStyle(color: NexoBrand.onInkMuted)),
                const SizedBox(height: 4),
                FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(money(remaining, cur),
                        style: const TextStyle(
                            fontFeatures: NexoTones.figures,
                            fontSize: 34,
                            fontWeight: FontWeight.w600))),
                const SizedBox(height: 12),
                NexoProgress(value: progress, height: 10),
                const SizedBox(height: 8),
                Text(
                    '${l10n.loans_paid}: ${money(totalPaid, cur)} · ${(progress * 100).toStringAsFixed(0)}%'),
              ])),
          const SizedBox(height: 12),
          NexoCard(
              child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                      child: _DetailStat(
                          'Principal', money(_loan.principal, cur))),
                  Expanded(
                    child: _DetailStat(
                      'Juros ao ano',
                      _loan.interestRate != null && _loan.interestRate! > 0
                          ? '${'${_loan.interestRate}'.replaceAll(RegExp(r'\.0$'), '').replaceAll('.', ',')}%'
                          : '0%',
                    ),
                  ),
                ],
              ),
              const Divider(height: 16, thickness: 0.5),
              Row(
                children: [
                  Expanded(
                      child: _DetailStat('Duração',
                          l10n.loans_durationMonths(_loan.durationMonths))),
                  Expanded(
                      child: _DetailStat(
                          'Total a pagar', money(_loan.totalPayable, cur))),
                ],
              ),
              if (_loan.accountId != null) ...[
                const Divider(height: 16, thickness: 0.5),
                Row(
                  children: [
                    Expanded(
                      child: _DetailStat(
                        'Conta vinculada',
                        app.accountById(_loan.accountId!)?.name ??
                            'Conta excluída',
                      ),
                    ),
                  ],
                ),
              ],
              if (_loan.notes.trim().isNotEmpty) ...[
                const Divider(height: 16, thickness: 0.5),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.loans_notes,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _loan.notes,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ],
          )),
          const SizedBox(height: 20),
          NexoSectionTitle(l10n.loans_paymentHistory),
          const SizedBox(height: 8),
          if (payments.isEmpty)
            Text(l10n.loans_noPayments,
                style: TextStyle(color: cs.onSurfaceVariant)),
          for (final p in payments)
            Builder(builder: (context) {
              final acc =
                  p.accountId != null ? app.accountById(p.accountId!) : null;

              return Card(
                margin: const EdgeInsets.only(bottom: 6),
                child: Dismissible(
                  key: Key(p.id),
                  direction: DismissDirection.endToStart,
                  background: Container(
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: 20),
                    decoration: BoxDecoration(
                      color: NexoTones.expense(context),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.delete, color: Colors.white),
                  ),
                  confirmDismiss: (dir) async {
                    return await showDialog<bool>(
                      context: context,
                      builder: (c) => AlertDialog(
                        title: Text(l10n.loans_deletePayment),
                        content: Text(l10n.loans_confirmDeletePayment),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.pop(c, false),
                              child: Text(l10n.shared_widgets_cancel)),
                          TextButton(
                            style: TextButton.styleFrom(
                                foregroundColor: NexoTones.expense(context)),
                            onPressed: () => Navigator.pop(c, true),
                            child: Text(l10n.shared_widgets_delete_),
                          ),
                        ],
                      ),
                    );
                  },
                  onDismissed: (dir) async {
                    final undo = await app.deleteLoanPaymentWithUndo(p.id);
                    if (context.mounted) {
                      showAppSnackbar(
                        context,
                        'Pagamento excluído',
                        onUndo: undo,
                      );
                    }
                  },
                  child: ListTile(
                    leading: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: cs.primary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(Icons.payment, color: cs.primary, size: 18),
                    ),
                    title: Text(
                      money(p.amount, p.currency),
                      style: TextStyle(
                          fontFeatures: NexoTones.figures,
                          fontWeight: FontWeight.w600,
                          fontSize: 14),
                    ),
                    subtitle: Text(
                      [
                        df.format(p.date),
                        if (acc != null) acc.name,
                        if (p.notes.trim().isNotEmpty) p.notes
                      ].join('  ·  '),
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              );
            }),
        ],
      ),
      floatingActionButton: !_loan.isSettled
          ? FloatingActionButton.extended(
              onPressed: () => _openLogPaymentSheet(context),
              icon: const Icon(Icons.add),
              label: Text(l10n.loans_logPayment),
            )
          : null,
    );
  }
}

class _DetailStat extends StatelessWidget {
  final String label, value;
  const _DetailStat(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: cs.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _LogPaymentSheet extends StatefulWidget {
  final Loan loan;
  const _LogPaymentSheet({required this.loan});

  @override
  State<_LogPaymentSheet> createState() => _LogPaymentSheetState();
}

class _LogPaymentSheetState extends State<_LogPaymentSheet> {
  final _formKey = GlobalKey<FormState>();
  late double _amount;
  String? _accountId;
  String _notes = '';

  @override
  void initState() {
    super.initState();
    _amount = widget.loan.monthlyPayment;
    _accountId = widget.loan.accountId;
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final l10n = AppLocalizations.of(context)!;
    final viewInsets = MediaQuery.of(context).viewInsets;

    final accountsList = app.accounts.where((a) => !a.isGold).toList();

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + viewInsets.bottom),
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.loans_logPayment,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 16),

              // Amount Form Field
              TextFormField(
                initialValue: _amount.toStringAsFixed(2).replaceAll('.', ','),
                decoration: InputDecoration(
                  labelText: l10n.loans_amount,
                  suffixText: widget.loan.currency,
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                validator: (val) {
                  if (val == null || val.trim().isEmpty) return 'Required';
                  final num = parseMoney(val);
                  if (num == null || num <= 0) return 'Invalid';
                  return null;
                },
                onChanged: (val) =>
                    setState(() => _amount = parseMoney(val) ?? 0.0),
              ),
              const SizedBox(height: 16),

              // Account Picker
              Text(
                l10n.loans_account,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
              ),
              const SizedBox(height: 6),
              AccountCardPicker(
                accounts: accountsList,
                selectedId: _accountId,
                allowNone: true,
                onSelected: (id) => setState(() => _accountId = id),
              ),
              const SizedBox(height: 16),

              // Notes
              TextFormField(
                decoration: InputDecoration(
                  labelText: l10n.loans_notes,
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                maxLines: 2,
                onChanged: (val) => setState(() => _notes = val),
              ),
              const SizedBox(height: 20),

              // Log Button
              FilledButton(
                onPressed: () async {
                  if (!_formKey.currentState!.validate()) return;

                  await app.payLoanInstallment(
                    widget.loan,
                    amount: _amount,
                    accountId: _accountId,
                    notes: _notes,
                  );

                  if (mounted) {
                    Navigator.pop(context);
                    showAppSnackbar(context,
                        'Pagamento registrado: ${formatAmount(_amount, widget.loan.currency)}');
                  }
                },
                child: Text(l10n.loans_logPayment),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
