import '../utils/finance_input.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../models/models.dart';
import '../providers/app_provider.dart';
import '../widgets/shared_widgets.dart';
import '../theme/app_theme.dart';
import '../utils/haptics.dart';
import '../l10n/app_localizations.dart';
import '../utils/snackbar.dart';
import '../services/loan_reminder_service.dart';
import 'loan_detail_screen.dart';
import '../widgets/nexo_ui.dart';

class LoansScreen extends StatefulWidget {
  const LoansScreen({super.key});

  @override
  State<LoansScreen> createState() => _LoansScreenState();
}

class _LoansScreenState extends State<LoansScreen> {
  static void _openSheet(BuildContext context, {Loan? existing}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => LoanSheet(existing: existing),
    );
  }

  Color _barColor(double pct) {
    if (pct >= 0.8) return NexoTones.income(context); // Green
    if (pct >= 0.4) return NexoTones.warning(context); // Orange
    return NexoTones.expense(context); // Red
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final cur = app.settings.currency;

    final activeLoans = app.loans.where((l) => !l.isSettled).toList();
    final settledLoans = app.loans.where((l) => l.isSettled).toList();

    return Scaffold(
      appBar: AppBar(
        actions: [
          IconButton(
              tooltip: 'Novo empréstimo',
              icon: const Icon(Icons.add),
              onPressed: () {
                AppHaptics.tap(context, HapticStrength.light);
                _openSheet(context);
              }),
        ],
        title: Text(l10n.loans_title,
            style: TextStyle(fontWeight: FontWeight.w600)),
      ),
      body: Column(
        children: [
          // Summary row
          if (app.loans.isNotEmpty)
            Padding(
              padding: pagePadding(context, bottom: 8),
              child: Row(
                children: [
                  _SumChip(
                    label: l10n.loans_outstandingDebt,
                    value: app.settings.hideBalance
                        ? '••••'
                        : formatAmount(app.totalOutstandingLoanDebt, cur),
                    color: NexoTones.expense(context),
                  ),
                  const SizedBox(width: 8),
                  _SumChip(
                    label: 'Média mensal dos contratos',
                    value: app.settings.hideBalance
                        ? '••••'
                        : formatAmount(app.totalMonthlyLoanObligation, cur),
                    color: cs.primary,
                  ),
                ],
              ),
            ),

          Expanded(
            child: app.loans.isEmpty
                ? Center(
                    child: Text(
                      'Nenhum empréstimo cadastrado',
                      style: TextStyle(
                        color: cs.onSurfaceVariant,
                        fontSize: 14,
                      ),
                    ),
                  )
                : ListView(
                    padding: pagePadding(context, bottom: 100),
                    children: [
                      if (activeLoans.isNotEmpty) ...[
                        ...activeLoans.map((l) => _LoanCard(
                              loan: l,
                              app: app,
                              barColor: _barColor(app.loanProgress(l)),
                              onTap: () => Navigator.push(
                                context,
                                NexoRoute(
                                    builder: (_) => LoanDetailScreen(loan: l)),
                              ),
                              onLongPress: () =>
                                  _openSheet(context, existing: l),
                            )),
                      ],
                      if (settledLoans.isNotEmpty) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(
                              vertical: 12, horizontal: 4),
                          child: Text(
                            l10n.loans_settled,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: cs.onSurface.withValues(alpha: 0.4),
                            ),
                          ),
                        ),
                        ...settledLoans.map((l) => Opacity(
                              opacity: 0.6,
                              child: _LoanCard(
                                loan: l,
                                app: app,
                                barColor: NexoTones.income(context),
                                onTap: () => Navigator.push(
                                  context,
                                  NexoRoute(
                                      builder: (_) =>
                                          LoanDetailScreen(loan: l)),
                                ),
                                onLongPress: () =>
                                    _openSheet(context, existing: l),
                              ),
                            )),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _SumChip extends StatelessWidget {
  final String label, value;
  final Color color;
  const _SumChip(
      {required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) => Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: color.withValues(alpha: 0.25)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: color,
                ),
              ),
              const SizedBox(height: 1),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      );
}

class _LoanCard extends StatelessWidget {
  final Loan loan;
  final AppProvider app;
  final Color barColor;
  final VoidCallback onTap, onLongPress;
  const _LoanCard(
      {required this.loan,
      required this.app,
      required this.barColor,
      required this.onTap,
      required this.onLongPress});
  @override
  Widget build(BuildContext context) {
    String money(double v) =>
        app.settings.hideBalance ? '••••' : formatAmount(v, loan.currency);
    final paid = app.loanTotalPaid(loan);
    final remaining = app.loanRemaining(loan);
    final count =
        app.loanPaymentsFor(loan.id).where((p) => p.amount > 0).length;
    return Card(
        margin: const EdgeInsets.only(bottom: 10),
        child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(16),
            child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Expanded(
                            child: Text(loan.name,
                                style:
                                    Theme.of(context).textTheme.titleMedium)),
                        IconButton(
                            tooltip: 'Editar empréstimo',
                            onPressed: onLongPress,
                            icon: const Icon(Icons.edit_outlined))
                      ]),
                      Text(
                          loan.isSettled
                              ? 'Marcado como quitado'
                              : 'Falta pagar',
                          style: Theme.of(context).textTheme.labelLarge),
                      Text(money(remaining),
                          style: Theme.of(context)
                              .textTheme
                              .headlineSmall
                              ?.copyWith(fontFeatures: NexoTones.figures)),
                      const SizedBox(height: 8),
                      LinearProgressIndicator(
                          value: app.loanProgress(loan), color: barColor),
                      const SizedBox(height: 8),
                      Text(
                          'Pago: ${money(paid)} • $count pagamentos registrados'),
                      Text('Total do contrato: ${money(loan.totalPayable)}'),
                      Text(
                          'Média contratual: ${money(loan.monthlyPayment)}/mês'),
                      Text('Fim do contrato: ${ptDate(loan.endDate)}'),
                      if (loan.reminderEnabled)
                        Text(
                            'Lembrete: dia ${loan.reminderDay} às ${loan.reminderTime}'),
                      const SizedBox(height: 8),
                      TextButton.icon(
                          onPressed: onTap,
                          icon: const Icon(Icons.chevron_right),
                          label: const Text('Histórico e registrar pagamento')),
                    ]))));
  }
}

class LoanSheet extends StatefulWidget {
  final Loan? existing;
  const LoanSheet({super.key, this.existing});

  @override
  State<LoanSheet> createState() => _LoanSheetState();
}

class _LoanSheetState extends State<LoanSheet> {
  final _formKey = GlobalKey<FormState>();
  late String _name;
  late double _principal;
  late String _currency;
  late DateTime _startDate;
  late DateTime _endDate;
  double? _interestRate;
  String? _accountId;
  String? _transferAccountId;
  late bool _reminderEnabled;
  late int _reminderDay;
  late String _reminderTime;
  late String _notes;

  @override
  void initState() {
    super.initState();
    final app = context.read<AppProvider>();
    final ex = widget.existing;

    _name = ex?.name ?? '';
    _principal = ex?.principal ?? 0.0;
    _currency = ex?.currency ?? app.settings.currency;
    _startDate = ex?.startDate ?? DateTime.now();
    _endDate = ex?.endDate ?? DateTime.now().add(const Duration(days: 365));
    _interestRate = ex?.interestRate;
    _accountId = ex?.accountId;
    _transferAccountId = ex?.transferAccountId;
    _reminderEnabled = ex?.reminderEnabled ?? false;
    _reminderDay = ex?.reminderDay ?? 1;
    _reminderTime = ex?.reminderTime ?? '09:00';
    _notes = ex?.notes ?? '';
  }

  int get _durationMonths {
    final months = (_endDate.year - _startDate.year) * 12 +
        (_endDate.month - _startDate.month);
    return months < 1 ? 1 : months;
  }

  double get _totalPayable {
    if (_interestRate == null || _interestRate == 0) return _principal;
    final years = _durationMonths / 12.0;
    final totalInterest = _principal * (_interestRate! / 100) * years;
    return _principal + totalInterest;
  }

  double get _monthlyPayment => _totalPayable / _durationMonths;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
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
              // Header
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    widget.existing == null
                        ? l10n.loans_addLoan
                        : l10n.loans_editLoan,
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Loan Name
              TextFormField(
                initialValue: _name,
                decoration: InputDecoration(
                  labelText: l10n.loans_loanName,
                  prefixIcon: const Icon(Icons.label_outline),
                ),
                textInputAction: TextInputAction.next,
                validator: (val) =>
                    val == null || val.trim().isEmpty ? 'Required' : null,
                onChanged: (val) => setState(() => _name = val),
              ),
              const SizedBox(height: 12),

              // Amount & Currency Row
              TextFormField(
                initialValue: _principal > 0 ? _principal.toString() : '',
                decoration: InputDecoration(
                  labelText: l10n.loans_amount,
                  prefixIcon: const Icon(Icons.account_balance_wallet_outlined),
                ),
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                textInputAction: TextInputAction.next,
                validator: (val) {
                  if (val == null || val.trim().isEmpty) return 'Required';
                  final num = parseMoney(val);
                  if (num == null || num <= 0) return 'Invalid';
                  return null;
                },
                onChanged: (val) =>
                    setState(() => _principal = parseMoney(val) ?? 0.0),
              ),
              const SizedBox(height: 16),

              // Currency Picker
              Text(l10n.accounts_currency,
                  style: Theme.of(context).textTheme.labelMedium),
              const SizedBox(height: 8),
              GestureDetector(
                onTap: () async {
                  final picked =
                      await showCurrencyPicker(context, current: _currency);
                  if (picked != null) setState(() => _currency = picked);
                },
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(12),
                    border:
                        Border.all(color: cs.primary.withValues(alpha: 0.5)),
                  ),
                  child: Row(children: [
                    Icon(Icons.monetization_on_outlined,
                        size: 18, color: cs.primary),
                    const SizedBox(width: 10),
                    Expanded(
                        child: Text(
                            '$_currency  ${currencyInfo(_currency).symbol}  —  ${currencyInfo(_currency).name}',
                            style: const TextStyle(
                                fontWeight: FontWeight.w600, fontSize: 14))),
                    const Icon(Icons.arrow_drop_down_rounded),
                  ]),
                ),
              ),
              const SizedBox(height: 16),

              // Duration Dates Row
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () async {
                        final res = await showDatePicker(
                          context: context,
                          initialDate: _startDate,
                          firstDate: DateTime(2000),
                          lastDate: DateTime(2100),
                        );
                        if (res != null) {
                          setState(() {
                            _startDate = res;
                            if (_endDate.isBefore(_startDate)) {
                              _endDate =
                                  _startDate.add(const Duration(days: 30));
                            }
                          });
                        }
                      },
                      child: InputDecorator(
                        decoration: InputDecoration(
                          labelText: l10n.loans_startDate,
                          prefixIcon: const Icon(Icons.calendar_today_outlined),
                        ),
                        child:
                            Text(DateFormat('dd/MM/yyyy').format(_startDate)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: InkWell(
                      onTap: () async {
                        final res = await showDatePicker(
                          context: context,
                          initialDate: _endDate,
                          firstDate: _startDate,
                          lastDate: DateTime(2100),
                        );
                        if (res != null) {
                          setState(() => _endDate = res);
                        }
                      },
                      child: InputDecorator(
                        decoration: InputDecoration(
                          labelText: l10n.loans_endDate,
                          prefixIcon: const Icon(Icons.event_outlined),
                        ),
                        child: Text(DateFormat('dd/MM/yyyy').format(_endDate)),
                      ),
                    ),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(top: 4, left: 4),
                child: Text(
                  'Duração: ${l10n.loans_durationMonths(_durationMonths)}',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ),
              const SizedBox(height: 12),

              // Interest Rate (Optional)
              TextFormField(
                initialValue:
                    _interestRate != null ? _interestRate.toString() : '',
                decoration: InputDecoration(
                  labelText: l10n.loans_interestRateOptional,
                  prefixIcon: const Icon(Icons.percent_outlined),
                ),
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                textInputAction: TextInputAction.next,
                validator: (val) {
                  if (val != null && val.trim().isNotEmpty) {
                    final num = parseMoney(val);
                    if (num == null || num < 0) return 'Invalid';
                  }
                  return null;
                },
                onChanged: (val) {
                  setState(() => _interestRate = parseMoney(val));
                },
              ),
              const SizedBox(height: 16),

              // Account Card Picker
              // Transfer Account Card Picker
              Text(
                'Depositar o empréstimo em',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
              ),
              const SizedBox(height: 6),
              AccountCardPicker(
                accounts: accountsList,
                selectedId: _transferAccountId,
                allowNone: true,
                onSelected: (id) => setState(() => _transferAccountId = id),
              ),
              const SizedBox(height: 16),

              // Installment Account Card Picker
              Text(
                'Pagar as parcelas de',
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

              // Live Monthly Preview Card
              if (_principal > 0)
                Card(
                  color: cs.primaryContainer.withValues(alpha: 0.3),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: BorderSide(color: cs.primary.withValues(alpha: 0.25)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(l10n.loans_monthlyPayment,
                                style: TextStyle(
                                    fontSize: 12, fontWeight: FontWeight.w500)),
                            Text(formatAmount(_monthlyPayment, _currency),
                                style: TextStyle(
                                    fontFeatures: NexoTones.figures,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: cs.primary)),
                          ],
                        ),
                        if (_interestRate != null && _interestRate! > 0) ...[
                          const SizedBox(height: 4),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(l10n.loans_totalPayable,
                                  style: TextStyle(fontSize: 12)),
                              Text(formatAmount(_totalPayable, _currency),
                                  style: TextStyle(
                                      fontFeatures: NexoTones.figures,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500)),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 12),

              // Reminder Toggle
              SwitchListTile(
                value: _reminderEnabled,
                title: Text(l10n.loans_paymentReminder,
                    style:
                        TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                contentPadding: EdgeInsets.zero,
                onChanged: (val) async {
                  if (val) {
                    final granted = await LoanReminderService().hasPermission();
                    if (!granted) {
                      if (context.mounted) {
                        showAppSnackbar(
                            context, 'Notifications permission required');
                      }
                      return;
                    }
                  }
                  setState(() => _reminderEnabled = val);
                },
              ),
              if (_reminderEnabled) ...[
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<int>(
                        initialValue: _reminderDay,
                        decoration: InputDecoration(
                          labelText: l10n.loans_reminderDay,
                          prefixIcon: const Icon(Icons.today),
                        ),
                        items: List.generate(31, (i) => i + 1)
                            .map((day) => DropdownMenuItem(
                                value: day, child: Text(day.toString())))
                            .toList(),
                        onChanged: (val) {
                          if (val != null) {
                            setState(() => _reminderDay = val);
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: InkWell(
                        onTap: () async {
                          final timeParts = _reminderTime.split(':');
                          final initialTime = TimeOfDay(
                            hour: int.tryParse(timeParts[0]) ?? 9,
                            minute: timeParts.length > 1
                                ? (int.tryParse(timeParts[1]) ?? 0)
                                : 0,
                          );
                          final res = await showTimePicker(
                            context: context,
                            initialTime: initialTime,
                          );
                          if (res != null) {
                            setState(() {
                              _reminderTime =
                                  '${res.hour.toString().padLeft(2, '0')}:${res.minute.toString().padLeft(2, '0')}';
                            });
                          }
                        },
                        child: InputDecorator(
                          decoration: const InputDecoration(
                            labelText: 'Horário do lembrete',
                            prefixIcon: Icon(Icons.access_time),
                          ),
                          child: Text(_reminderTime),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
              ],

              // Notes
              TextFormField(
                initialValue: _notes,
                decoration: InputDecoration(
                  labelText: l10n.loans_notes,
                  prefixIcon: const Icon(Icons.notes),
                ),
                textInputAction: TextInputAction.done,
                maxLines: 2,
                onChanged: (val) => setState(() => _notes = val),
              ),
              const SizedBox(height: 24),

              // Save Button
              FilledButton(
                onPressed: () async {
                  if (!_formKey.currentState!.validate()) return;

                  final loan = Loan(
                    id: widget.existing?.id ?? app.newId(),
                    name: _name,
                    principal: _principal,
                    currency: _currency,
                    startDate: _startDate,
                    endDate: _endDate,
                    interestRate: _interestRate,
                    accountId: _accountId,
                    transferAccountId: _transferAccountId,
                    reminderEnabled: _reminderEnabled,
                    reminderDay: _reminderDay,
                    reminderTime: _reminderTime,
                    isSettled: widget.existing?.isSettled ?? false,
                    notes: _notes,
                    createdAt: widget.existing?.createdAt,
                  );

                  if (widget.existing == null) {
                    await app.addLoan(loan);
                  } else {
                    await app.updateLoan(loan);
                  }

                  if (context.mounted) {
                    Navigator.pop(context);
                  }
                },
                child: Text(l10n.loans_saveLoan),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
