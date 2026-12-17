import 'package:flutter/material.dart';
import '../widgets/nexo_ui.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../widgets/nexo_brand.dart';
import '../database/db_helper.dart';
import '../providers/app_provider.dart';
import '../services/cash_forecast.dart';
import '../services/daily_spending.dart';
import '../services/transaction_metadata_service.dart';
import '../theme/app_theme.dart';
import '../utils/finance_input.dart';
import 'add_transaction_screen.dart';
import 'card_invoice_screen.dart';
import 'recurring_detail_screen.dart';
import 'recurring_screen.dart' show confirmRecurringAction;
import 'dart:convert';
import '../services/agenda_ics.dart';
import '../services/file_output.dart';
import '../widgets/nexo_month_grid.dart';
import '../utils/snackbar.dart';
import 'dart:typed_data';

class AgendaScreen extends StatefulWidget {
  final int initialDays;
  const AgendaScreen({super.key, this.initialDays = 7})
      : assert(initialDays == -1 || initialDays >= 0 && initialDays <= 90);
  @override
  State<AgendaScreen> createState() => _AgendaScreenState();
}

class _AgendaScreenState extends State<AgendaScreen> {
  late int _days = widget.initialDays;

  /// In the month grid, the day the person tapped (null = all days).
  DateTime? _day;

  /// Day-to-day spending (average of four weeks) as an estimate.
  bool _withDaily = false;

  Map<DateTime, DayLoad> _loads(List<ForecastEvent> events) {
    final loads = <DateTime, DayLoad>{};
    for (final e in events) {
      if (e.kind == 'closing' || e.kind == 'estimate') continue;
      final k = NexoMonthGrid.dayKey(e.date);
      loads[k] = (loads[k] ?? const DayLoad()).add(e.amount);
    }
    return loads;
  }

  bool _visible(ForecastEvent e) =>
      e.kind != 'estimate' &&
      (_days != -2 ||
          _day == null ||
          NexoMonthGrid.dayKey(e.date) == NexoMonthGrid.dayKey(_day!));

  Future<void> _exportIcs(List<ForecastEvent> events, AppProvider app) async {
    final ics = AgendaIcs.build(
        events.where((e) => e.kind != 'estimate').toList(),
        money: formatAmount,
        accountName: (id) => app.accountById(id)?.name ?? '');
    try {
      final path = await FileOutput.save(
          title: 'Agenda do Nexo',
          name: 'nexo-agenda',
          extension: 'ics',
          bytes: Uint8List.fromList(utf8.encode(ics)));
      if (!mounted) return;
      showAppSnackbar(context,
          path == null ? 'Exportação cancelada.' : 'Agenda salva: $path');
    } catch (e) {
      if (mounted) showAppSnackbar(context, 'Não foi possível salvar: $e');
    }
  }

  bool _busy = false;

  /// What the list shows, for the export button of the bar.
  List<ForecastEvent> _events = const [];

  static String _dayLabel(DateTime day, DateTime today) {
    final days = (day.difference(today).inHours / 24).round();
    final date = DateFormat("EEE, d 'de' MMM", 'pt_BR').format(day);
    return switch (days) {
      0 => 'Hoje · $date',
      1 => 'Amanhã · $date',
      < 0 => '$date · Atrasado',
      _ => date,
    };
  }

  Future<List<Map<String, dynamic>>> _payments() async =>
      (await DBHelper.database).query('card_invoice_payments');

  Future<void> _act(ForecastEvent event, String action) async {
    final app = context.read<AppProvider>();
    if (action == 'edit') {
      Widget? page;
      if (event.kind == 'transaction') {
        final tx = app.transactions.where((t) => t.id == event.id).firstOrNull;
        if (tx != null)
          page = AddTransactionScreen(existing: tx, initialType: tx.type);
      } else if (event.kind == 'recurring') {
        final r = app.recurring.where((r) => r.id == event.id).firstOrNull;
        if (r != null)
          page = RecurringDetailScreen(
              recurring: r, fmt: (v) => formatAmount(v, event.currency));
      } else {
        page = CardInvoiceScreen(
            cardId: event.id, initialCycleEnd: event.cycleEnd);
      }
      if (page != null)
        await Navigator.push(context, MaterialPageRoute(builder: (_) => page!));
      if (mounted) setState(() {});
      return;
    }
    // Paying a recurring asks the same as the Recorrentes screen, including
    // "já foi paga" when an entry already looks like it.
    if (event.kind == 'recurring' && action != 'skip') {
      final r = app.recurring.where((r) => r.id == event.id).firstOrNull;
      if (r == null ||
          r.nextActionDate.year != event.date.year ||
          r.nextActionDate.month != event.date.month ||
          r.nextActionDate.day != event.date.day) return;
      await confirmRecurringAction(context, app, r);
      if (mounted) setState(() {});
      return;
    }
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: Text(action == 'skip'
                    ? 'Pular ocorrência?'
                    : 'Confirmar pagamento ou recebimento?'),
                content: Text('${event.title}\n${ptDate(event.date)}'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Cancelar')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Confirmar'))
                ]));
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      if (event.kind == 'recurring') {
        final r = app.recurring.firstWhere((r) => r.id == event.id);
        if (r.nextActionDate.year != event.date.year ||
            r.nextActionDate.month != event.date.month ||
            r.nextActionDate.day != event.date.day) return;
        if (action == 'skip') {
          await app.skipNextRecurring(r);
        } else {
          await app.markRecurringPaid(r);
        }
      } else {
        final tx = app.transactions.firstWhere((t) => t.id == event.id);
        final meta = app.transactionMetadata[tx.id] ??
            TransactionMetadata(transactionId: tx.id);
        if (meta.isPending)
          await app.updateTransaction(tx, tx,
              metadata: TransactionMetadata.fromMap(
                  {...meta.toMap(), 'status': 'paid'}));
      }
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'Não foi possível concluir. Revise o lançamento e tente novamente.')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final until = _days == -1 || _days == -2
        ? DateTime(now.year, now.month + 1, 0)
        : today.add(Duration(days: _days));
    String money(double v) => app.settings.hideBalance
        ? '••••'
        : formatAmount(v, app.settings.currency);
    return Scaffold(
        appBar: AppBar(title: const Text('Agenda e previsão'), actions: [
          IconButton(
              tooltip: 'Exportar para o calendário (.ics)',
              onPressed: _busy || _events.isEmpty
                  ? null
                  : () => _exportIcs(_events, app),
              icon: const Icon(Icons.ios_share_outlined)),
        ]),
        body: FutureBuilder<List<Map<String, dynamic>>>(
            future: _payments(),
            builder: (context, snapshot) {
              if (snapshot.hasError)
                return const Center(
                    child: Text(
                        'Não foi possível carregar a previsão. Reabra a agenda.'));
              if (!snapshot.hasData)
                return const Center(child: CircularProgressIndicator());
              CashForecast calculate(DailySpending? daily) =>
                  CashForecast.calculate(
                      now: now,
                      until: until,
                      accounts: app.accounts,
                      transactions: app.transactions,
                      recurring: app.recurring,
                      metadata: app.transactionMetadata,
                      invoicePayments: snapshot.data!,
                      convert: app.convertToMain,
                      daily: daily);
              final base = calculate(null);
              final daily = _withDaily
                  ? DailySpending.average(
                      now: now,
                      accounts: app.accounts,
                      transactions: app.transactions,
                      metadata: app.transactionMetadata,
                      currency: app.settings.currency,
                      convert: app.convertToMain)
                  : null;
              final forecast = daily == null ? base : calculate(daily);
              final safe = until.isAfter(today)
                  ? CashForecast.safePerDay(base, now, until, app.convertToMain)
                  : null;
              final cardsPerDay = daily?.cards.entries.fold<double>(
                      0,
                      (s, e) =>
                          s +
                          app.convertToMain(
                              e.value,
                              app.accountById(e.key)?.currency ??
                                  app.settings.currency)) ??
                  0;
              // The export button sits above this builder: it only learns
              // that there is something to export in the next frame.
              if (_events.isEmpty != forecast.events.isEmpty) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) setState(() {});
                });
              }
              _events = forecast.events;
              var coming = 0.0, going = 0.0;
              final days = <DateTime, List<ForecastEvent>>{};
              for (final e in forecast.events) {
                if (e.kind != 'closing' && e.kind != 'estimate') {
                  final v = app.convertToMain(e.amount, e.currency);
                  v >= 0 ? coming += v : going -= v;
                }
                if (_visible(e)) {
                  (days[NexoMonthGrid.dayKey(e.date)] ??= []).add(e);
                }
              }
              return ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  children: [
                    NexoChipRow(children: [
                      for (final e in {
                        0: 'Hoje',
                        7: '7 dias',
                        15: '15 dias',
                        30: '30 dias',
                        90: '90 dias',
                        -1: 'Este mês',
                        -2: 'Mês em grade'
                      }.entries)
                        ChoiceChip(
                            label: Text(e.value),
                            selected: _days == e.key,
                            onSelected: _busy
                                ? null
                                : (_) => setState(() => _days = e.key))
                    ]),
                    const SizedBox(height: 12),
                    NexoInkPanel(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          Text('Previsto até ${ptDate(until)}',
                              style:
                                  const TextStyle(color: NexoBrand.onInkMuted)),
                          const SizedBox(height: 4),
                          FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(money(forecast.projected),
                                  style: TextStyle(
                                      fontSize: 34,
                                      fontWeight: FontWeight.w600,
                                      fontFeatures: NexoTones.figures,
                                      color: forecast.projected < 0
                                          ? NexoTones.expenseOnInk
                                          : null))),
                          const SizedBox(height: 12),
                          Row(children: [
                            for (final (label, value, color) in [
                              ('Saldo atual', forecast.current, null),
                              ('Entra', coming, NexoTones.incomeOnInk),
                              ('Sai', going, NexoTones.expenseOnInk),
                            ]) ...[
                              Expanded(
                                  child: NexoInkStat(
                                      label: label,
                                      value: money(value),
                                      color: value == 0 ? null : color)),
                              if (label != 'Sai') const SizedBox(width: 8),
                            ],
                          ]),
                          if (safe != null) ...[
                            const SizedBox(height: 12),
                            Text(safe > 0
                                ? 'Para não ficar negativo até ${ptDate(until)}: até ${money(safe)} por dia, a partir de amanhã.'
                                : 'Os compromissos já passam do saldo antes de ${ptDate(until)}: não sobra para o dia a dia.'),
                          ],
                        ])),
                    for (final warning in forecast.warnings)
                      Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(warning,
                              style: TextStyle(
                                  color: NexoTones.warning(context)))),
                    SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: _withDaily,
                        onChanged: until.isAfter(today)
                            ? (v) => setState(() => _withDaily = v)
                            : null,
                        title: const Text('Incluir o gasto do dia a dia'),
                        subtitle: Text(daily == null
                            ? 'Estimativa pela média das últimas 4 semanas.'
                            : 'Estimativa: ${money(daily.cash)} por dia na conta e ${money(cardsPerDay)} no cartão (média de 4 semanas, sem recorrentes, parcelas e gastos pontuais).')),
                    const ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        shape: Border(),
                        title: Text('Como calculamos'),
                        children: [
                          Text(
                              'Saldo atual + receitas previstas − compromissos cadastrados, incluindo atrasados e faturas após pagamentos parciais. O gasto do dia a dia só entra se você ligar a opção acima, como estimativa: o da conta sai todo dia e o do cartão entra na fatura do ciclo. O valor por dia é o menor saldo de cada dia dividido pelos dias até ele, sem o gasto do dia a dia. Usa as cotações disponíveis no app; não é dinheiro disponível.')
                        ]),
                    if (_days == -2) ...[
                      const SizedBox(height: 8),
                      NexoMonthGrid(
                          month: today,
                          loads: _loads(forecast.events),
                          money: money,
                          today: today,
                          selected: _day,
                          hidden: app.settings.hideBalance,
                          onDay: (d) =>
                              setState(() => _day = _day == d ? null : d)),
                      const SizedBox(height: 6),
                      Text(
                          _day == null
                              ? 'Toque em um dia para ver só o que vence nele.'
                              : 'Mostrando ${ptDate(_day!)}. Toque de novo para ver o mês.',
                          style: Theme.of(context).textTheme.bodySmall),
                    ],
                    if (forecast.events.isEmpty)
                      const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text('Nenhum compromisso neste período.')),
                    for (final day in days.entries) ...[
                      Padding(
                          padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
                          child: Text(_dayLabel(day.key, today),
                              style: Theme.of(context)
                                  .textTheme
                                  .titleSmall
                                  ?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: day.key.isBefore(today)
                                          ? NexoTones.expense(context)
                                          : null))),
                      NexoCard(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Column(children: [
                            for (final (i, event) in day.value.indexed) ...[
                              if (i > 0) const Divider(height: 1, indent: 16),
                              _EventRow(
                                  event: event,
                                  app: app,
                                  busy: _busy,
                                  onAct: (action) => _act(event, action)),
                            ],
                          ])),
                    ],
                  ]);
            }));
  }
}

/// One thing to pay or receive: what, where and how much, with the actions
/// that make sense for it.
class _EventRow extends StatelessWidget {
  const _EventRow(
      {required this.event,
      required this.app,
      required this.busy,
      required this.onAct});
  final ForecastEvent event;
  final AppProvider app;
  final bool busy;
  final void Function(String action) onAct;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hidden = app.settings.hideBalance;
    final invoice = event.kind == 'invoice' || event.kind == 'closing';
    final r = event.kind == 'recurring'
        ? app.recurring.where((r) => r.id == event.id).firstOrNull
        : null;
    // Only the next occurrence of a recurring can be paid or skipped.
    final next = r != null &&
        NexoMonthGrid.dayKey(r.nextActionDate) ==
            NexoMonthGrid.dayKey(event.date);
    return InkWell(
      onTap: busy ? null : () => onAct('edit'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text(event.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text(app.accountById(event.accountId)?.name ?? '',
                      style: theme.textTheme.bodySmall),
                ])),
            const SizedBox(width: 12),
            if (event.kind != 'closing')
              ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 170),
                  child: Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                  hidden
                                      ? '••••'
                                      : '${event.amount >= 0 ? '+' : '−'} ${formatAmount(event.amount.abs(), event.currency)}',
                                  style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontFeatures: NexoTones.figures,
                                      color: event.amount >= 0
                                          ? NexoTones.income(context)
                                          : null))),
                          if (event.estimated != 0 && !hidden)
                            Text(
                                'inclui ${formatAmount(event.estimated.abs(), event.currency)} estimado',
                                textAlign: TextAlign.end,
                                style: theme.textTheme.bodySmall),
                        ]),
                  )),
          ]),
          Wrap(spacing: 4, children: [
            TextButton(
                onPressed: busy ? null : () => onAct('edit'),
                child: Text(invoice ? 'Ver fatura' : 'Editar / detalhes')),
            if (event.kind == 'transaction' || next)
              TextButton(
                  onPressed: busy ? null : () => onAct('pay'),
                  child: Text(event.amount >= 0 ? 'Receber' : 'Pagar')),
            if (next && r.canSkip)
              TextButton(
                  onPressed: busy ? null : () => onAct('skip'),
                  child: const Text('Pular')),
          ]),
        ]),
      ),
    );
  }
}
