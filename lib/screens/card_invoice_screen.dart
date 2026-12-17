import 'package:flutter/material.dart';
import '../widgets/nexo_brand.dart';
import '../widgets/nexo_ui.dart';
import '../widgets/shared_widgets.dart' show CategoryDot;
import '../services/balance_check.dart';
import '../services/bank_snapshots.dart';
import '../services/official_invoice.dart';
import 'add_transaction_screen.dart';
import 'balance_check_screen.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../database/db_helper.dart';
import '../models/models.dart';
import '../providers/app_provider.dart';
import '../services/card_invoices.dart';
import '../services/finance_rules.dart';
import '../services/transaction_metadata_service.dart';
import '../theme/app_theme.dart';
import '../services/billing_cycle.dart';
import '../utils/finance_input.dart';
import '../utils/snackbar.dart';

class CardInvoiceScreen extends StatefulWidget {
  final String cardId;
  final DateTime? initialCycleEnd;

  const CardInvoiceScreen(
      {super.key, required this.cardId, this.initialCycleEnd});

  @override
  State<CardInvoiceScreen> createState() => _CardInvoiceScreenState();
}

class _CardInvoiceScreenState extends State<CardInvoiceScreen> {
  Future<List<dynamic>>? _invoiceData;
  String? _invoiceKey;
  List<AppTransaction>? _lastTransactions;
  int _metadataRevision = -1;
  int _monthOffset = 0;
  bool _paying = false;

  BillingCycle _cycle(Account card) {
    final initial = widget.initialCycleEnd;
    final day = BillingCycle.date(
        initial?.year ?? DateTime.now().year,
        (initial?.month ?? DateTime.now().month) + _monthOffset,
        initial?.day ?? DateTime.now().day);
    // A closing date given by the caller is the invoice that closes on it.
    return initial == null
        ? BillingCycle.forDate(day, card.statementDay, card.dueDay)
        : BillingCycle.endingOn(day, card.statementDay, card.dueDay);
  }

  Future<void> _editSettings(Account card) async {
    final statementCtrl = TextEditingController(
      text: card.statementDay?.toString() ?? '',
    );
    final dueCtrl = TextEditingController(text: card.dueDay?.toString() ?? '');
    final limitCtrl = TextEditingController(
      text: card.creditLimit?.toStringAsFixed(2).replaceAll('.', ',') ?? '',
    );

    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Configurar fatura'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: statementCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Dia de fechamento',
                hintText: 'Ex.: 20',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: dueCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Dia de vencimento',
                hintText: 'Ex.: 27',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: limitCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Limite do cartão'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );

    if (save != true || !mounted) return;
    final statement = int.tryParse(statementCtrl.text.trim());
    final due = int.tryParse(dueCtrl.text.trim());
    final limit = parseMoney(limitCtrl.text);
    if (statement == null || statement < 1 || statement > 31) {
      _snack('Informe um dia de fechamento entre 1 e 31.');
      return;
    }
    if (due == null || due < 1 || due > 31) {
      _snack('Informe um dia de vencimento entre 1 e 31.');
      return;
    }

    await context.read<AppProvider>().updateAccount(
          card.copyWith(
            statementDay: statement,
            dueDay: due,
            creditLimit: limit,
          ),
        );
    if (mounted) setState(() {});
  }

  Future<void> _payInvoice(
    Account card,
    DateTime cycleEnd,
    double remaining,
  ) async {
    if (remaining <= 0 || _paying) return;
    final amountCtrl = TextEditingController(
        text: remaining.toStringAsFixed(2).replaceAll('.', ','));
    final selected = await showDialog<double>(
        context: context,
        builder: (ctx) => AlertDialog(
              title: const Text('Pagamento total ou parcial'),
              content: TextField(
                  controller: amountCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                      labelText: 'Valor a pagar',
                      helperText:
                          'Em aberto: ${formatAmount(remaining, card.currency)}')),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Cancelar')),
                FilledButton(
                    onPressed: () {
                      final value = parseMoney(amountCtrl.text);
                      if (value == null ||
                          value <= 0 ||
                          value > remaining + 0.005) {
                        _snack(
                            'Informe um valor maior que zero e até o total em aberto.');
                        return;
                      }
                      Navigator.pop(ctx, value);
                    },
                    child: const Text('Continuar'))
              ],
            ));
    if (selected == null || !mounted) return;
    remaining = selected;
    final app = context.read<AppProvider>();
    final linked = card.linkedAccountId == null
        ? null
        : app.accountById(card.linkedAccountId!);
    if (linked == null) {
      _snack(
        'Vincule uma conta bancária ao cartão na tela de Contas e cartões antes de registrar o pagamento.',
      );
      return;
    }

    final fromAmount = linked.currency == card.currency
        ? remaining
        : (app.convertBetween(remaining, card.currency, linked.currency) ??
            remaining);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Pagar fatura'),
        content: Text(
          'Registrar ${formatAmount(remaining, card.currency)} na fatura, saindo ${formatAmount(fromAmount, linked.currency)} de ${linked.name}?\n\nO pagamento será tratado como transferência e não será contado novamente como despesa.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Registrar pagamento'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _paying = true);
    try {
      await app.addTransfer(
          fromId: linked.id,
          toId: card.id,
          fromAmount: fromAmount,
          toAmount: remaining,
          invoiceCycleEnd: cycleEnd,
          note: 'Pagamento da fatura ${card.name}');
    } catch (_) {
      _snack(
          'Não foi possível pagar. Atualize a fatura e confira o valor e a conta.');
      return;
    } finally {
      if (mounted) setState(() => _paying = false);
    }
    if (!mounted) return;
    _snack('Pagamento registrado sem duplicar seus gastos.');
    setState(() {
      _invoiceData = null;
    });
  }

  Future<void> _open(AppTransaction tx) => Navigator.push(
      context,
      MaterialPageRoute<void>(
          builder: (_) =>
              AddTransactionScreen(existing: tx, initialType: tx.type)));

  /// The bank closes the invoice by the day it posts the purchase, which can
  /// be one or two days after it was made. Moving it changes only the date.
  Future<void> _moveInvoice(
      Account card, BillingCycle cycle, AppTransaction tx) async {
    if (card.statementDay == null) {
      _snack('Configure o dia de fechamento do cartão primeiro.');
      return;
    }
    final to = await showModalBottomSheet<DateTime>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(
                  title: Text(
                      tx.description.trim().isEmpty ? 'Compra' : tx.description,
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: const Text(
                      'O banco fecha a fatura pela data em que registra a compra. Mudar de fatura troca só a data do lançamento.')),
              for (final (label, day, icon) in [
                ('Passar para a próxima fatura', cycle.until, Icons.redo),
                (
                  'Voltar para a fatura anterior',
                  cycle.start.subtract(const Duration(days: 1)),
                  Icons.undo
                ),
              ])
                ListTile(
                    leading: Icon(icon),
                    title: Text(label),
                    subtitle:
                        Text('Data vira ${DateFormat('dd/MM').format(day)}'),
                    onTap: () => Navigator.pop(ctx, day)),
            ])));
    if (to == null || !mounted) return;
    final app = context.read<AppProvider>();
    try {
      await app.updateTransaction(
          tx.copyWith(date: DateTime(to.year, to.month, to.day, 12)), tx);
      _snack('Compra passada para a outra fatura.');
    } catch (e) {
      _snack(failureReason(e) ?? 'Não foi possível mudar a data.');
    }
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final card = app.accountById(widget.cardId);
    if (card == null) {
      return const Scaffold(
          body: Center(child: Text('Cartão não encontrado.')));
    }

    final cycle = _cycle(card);
    final allCycleTx = app.transactions
        .where((t) => t.accountId == card.id && cycle.contains(t.date));
    final invoiceKey = '${card.id}|${cycle.start}|${cycle.end}';
    final revision = TransactionMetadataService.instance.revision.value;
    if (_invoiceKey != invoiceKey ||
        !identical(_lastTransactions, app.transactions) ||
        _metadataRevision != revision) {
      _invoiceData = null;
      _invoiceKey = invoiceKey;
      _lastTransactions = app.transactions;
      _metadataRevision = revision;
    }
    _invoiceData ??= Future.wait<dynamic>([
      TransactionMetadataService.instance
          .getForMany(allCycleTx.map((e) => e.id)),
      DBHelper.database.then((db) => CardInvoices.load(db, card)),
    ]);

    return FutureBuilder<List<dynamic>>(
      key: ObjectKey(_invoiceData),
      future: _invoiceData,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Scaffold(
              appBar: AppBar(title: Text(card.name)),
              body: Center(
                  child: TextButton(
                      onPressed: () => setState(() => _invoiceData = null),
                      child: const Text(
                          'Não foi possível carregar a fatura. Tentar novamente'))));
        }
        if (!snapshot.hasData) {
          return Scaffold(
              appBar: AppBar(title: Text(card.name)),
              body: const Center(child: CircularProgressIndicator()));
        }
        final values = snapshot.data;
        final meta = values == null
            ? const <String, TransactionMetadata>{}
            : values[0] as Map<String, TransactionMetadata>;
        final invoices = values == null
            ? const CardInvoices([], 0)
            : values[1] as CardInvoices;
        final invoice = invoices.at(cycle.end);
        final purchases = allCycleTx
            .where((t) => FinanceRules.onInvoice(t, meta[t.id]))
            .toList()
          ..sort((a, b) => b.date.compareTo(a.date));
        final double total = invoice?.purchases ?? 0;
        final double remaining = invoice?.due ?? 0;
        final double alreadyPaid = invoice?.paid ?? 0;
        // The bank covers the older invoices first, and so does the Nexo.
        final payable = invoices.payable(cycle.end);
        final older = payable - remaining;
        final freeLimit = card.creditLimit == null
            ? null
            : (card.creditLimit! +
                    card.balance.clamp(double.negativeInfinity, 0))
                .clamp(0.0, double.infinity)
                .toDouble();

        return Scaffold(
          appBar: AppBar(
            title:
                Text(card.name, style: TextStyle(fontWeight: FontWeight.w600)),
            actions: [
              IconButton(
                  tooltip: 'Fatura anterior',
                  icon: const Icon(Icons.chevron_left),
                  onPressed: () => setState(() {
                        _monthOffset--;
                        _invoiceData = null;
                      })),
              IconButton(
                  tooltip: 'Próxima fatura',
                  icon: const Icon(Icons.chevron_right),
                  onPressed: () => setState(() {
                        _monthOffset++;
                        _invoiceData = null;
                      })),
              IconButton(
                tooltip: 'Configurar fatura',
                onPressed: () => _editSettings(card),
                icon: const Icon(Icons.tune_rounded),
              ),
            ],
          ),
          body: ListView(
            padding: pagePadding(context),
            children: [
              NexoInkPanel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        '${_monthOffset == 0 && widget.initialCycleEnd == null ? 'Fatura atual' : 'Fatura do período'} · a pagar'),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        app.settings.hideBalance
                            ? '••••'
                            : formatAmount(remaining, card.currency),
                        style: const TextStyle(
                            fontSize: 34,
                            fontWeight: FontWeight.w600,
                            fontFeatures: NexoTones.figures),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Compras de ${DateFormat('dd/MM').format(cycle.start)} a ${DateFormat('dd/MM').format(cycle.lastDay)} · fecha ${DateFormat('dd/MM').format(cycle.end)}',
                    ),
                    if (cycle.due != null)
                      Text(
                          'Vencimento ${DateFormat('dd/MM/yyyy').format(cycle.due!)}'),
                    Text(
                      app.settings.hideBalance
                          ? 'Valores ocultos'
                          : [
                              'Compras ${formatAmount(total, card.currency)}',
                              if (alreadyPaid > 0)
                                'já pago ${formatAmount(alreadyPaid, card.currency)}',
                              if (remaining <= 0 && total > 0) 'paga',
                            ].join(' · '),
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    if (older > 0.005 && !app.settings.hideBalance)
                      Text(
                          'Mais ${formatAmount(older, card.currency)} de faturas anteriores, pagas primeiro'),
                    if (freeLimit != null && !app.settings.hideBalance)
                      Text(
                          'Limite disponível ${formatAmount(freeLimit, card.currency)}'),
                    if (!app.settings.hideBalance)
                      _BankLimit(cardId: card.id, currency: card.currency),
                    if (!app.settings.hideBalance)
                      _OfficialBill(
                          cardId: card.id,
                          cycle: cycle,
                          nexoTotal: total,
                          currency: card.currency),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              if (card.statementDay == null || card.dueDay == null)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.info_outline_rounded),
                    title: const Text('Configure fechamento e vencimento'),
                    subtitle: const Text(
                      'Esses dias são necessários para calcular a fatura corretamente.',
                    ),
                    onTap: () => _editSettings(card),
                  ),
                ),
              if (payable > 0) ...[
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _paying
                      ? null
                      : () => _payInvoice(card, cycle.end, payable),
                  icon: const Icon(Icons.payments_outlined),
                  label: Text(
                    alreadyPaid > 0
                        ? 'Pagar restante da fatura'
                        : 'Registrar pagamento da fatura',
                  ),
                ),
              ],
              const SizedBox(height: 24),
              Text(
                'Compras e créditos da fatura',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              if (purchases.isNotEmpty)
                Text(
                    'Toque para abrir. Segure para passar a compra para outra fatura.',
                    style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 8),
              if (purchases.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 36),
                  child: Center(child: Text('Nenhuma compra nesta fatura.')),
                )
              else
                ...purchases.map((tx) {
                  final category = app.categoryFor(tx);
                  final txMeta = meta[tx.id];
                  return Card(
                    elevation: 0,
                    child: ListTile(
                      leading: CategoryDot(category: category, size: 40),
                      title: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          spacing: 12,
                          children: [
                            Text(app.settings.hideBalance
                                ? 'Movimentação no cartão'
                                : tx.description.trim().isEmpty
                                    ? (category?.name ?? 'Compra')
                                    : tx.description),
                            Text(
                              app.settings.hideBalance
                                  ? '••••'
                                  : '${tx.type == 'income' ? '− ' : ''}${formatAmount(tx.amount, card.currency)}',
                              style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: NexoTones.figures),
                            ),
                          ]),
                      subtitle: Text([
                        DateFormat('dd/MM').format(tx.date),
                        if (category != null) category.name,
                        if ((txMeta?.subcategory ?? '').isNotEmpty)
                          txMeta!.subcategory,
                        if ((txMeta?.installmentLabel ?? '').isNotEmpty)
                          'Parcela ${txMeta!.installmentLabel}',
                        if (txMeta?.source == 'opening_balance')
                          'Ajuste de saldo, não é compra',
                      ].join(' · ')),
                      onTap: () => _open(tx),
                      onLongPress: txMeta?.source == 'opening_balance'
                          ? null
                          : () => _moveInvoice(card, cycle, tx),
                    ),
                  );
                }),
            ],
          ),
        );
      },
    );
  }
}

/// The bank's own invoice for this cycle (Open Finance), next to the Nexo
/// total: the bank is the final word once it closes.
class _OfficialBill extends StatelessWidget {
  const _OfficialBill(
      {required this.cardId,
      required this.cycle,
      required this.nexoTotal,
      required this.currency});
  final String cardId, currency;
  final BillingCycle cycle;
  final double nexoTotal;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<BankAccountSnapshot>>(
        future: BankSnapshots.load(),
        builder: (context, snapshot) {
          final list = snapshot.data ?? const <BankAccountSnapshot>[];
          final linked = BankSnapshots.linkedTo(list, cardId);
          if (linked == null &&
              list.any((s) => s.isCard && s.nexoAccountId == null)) {
            // A bank card nobody linked yet: the official invoice is one
            // choice away.
            return Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                  onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => const BalanceCheckScreen())),
                  icon: const Icon(Icons.link_rounded),
                  label: const Text(
                      'Vincular ao cartão do banco para ver a fatura oficial')),
            );
          }
          final official = officialFor(linked, cycle,
              nexoTotal: nexoTotal, currency: currency);
          if (official == null) return const SizedBox.shrink();
          final bill = official.bill;
          String money(int cents) => formatAmount(cents / 100, currency);
          final scheme = Theme.of(context).colorScheme;
          final diff = official.differenceCents;
          return Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                  color: scheme.surface.withValues(alpha: .6),
                  borderRadius: BorderRadius.circular(16)),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Fatura do banco ${money(bill.totalCents)}',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                    Text([
                      'vence ${DateFormat('dd/MM').format(bill.dueDate)}',
                      if (bill.minimumCents != null)
                        'mínimo ${money(bill.minimumCents!)}',
                      if (bill.paidCents > 0)
                        'pago no banco ${money(bill.paidCents)}',
                    ].join(' · ')),
                    if (bill.chargesCents > 0)
                      Text(
                          'Inclui ${money(bill.chargesCents)} de encargos (juros, multa, IOF).'),
                    const SizedBox(height: 4),
                    Text(
                        official.matches
                            ? 'Bate com o Nexo.'
                            : 'O banco cobra ${money(diff.abs())} a ${diff > 0 ? 'mais' : 'menos'} que o Nexo. O valor do banco é o final: confira compras que faltam ou foram lançadas duas vezes.',
                        style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: official.matches
                                ? scheme.primary
                                : scheme.error)),
                  ]),
            ),
          );
        });
  }
}

/// The limit as the bank reports it (Open Finance), when this card is
/// linked in "Conferir com o banco".
class _BankLimit extends StatelessWidget {
  const _BankLimit({required this.cardId, required this.currency});
  final String cardId, currency;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<BankAccountSnapshot>>(
        future: BankSnapshots.load(),
        builder: (context, snapshot) {
          final bank =
              BankSnapshots.linkedTo(snapshot.data ?? const [], cardId);
          final used = bank == null ? null : BankSnapshots.limitUsed(bank);
          if (bank == null || used == null) return const SizedBox.shrink();
          final warn = used >= .9;
          final color = warn
              ? Theme.of(context).colorScheme.error
              : Theme.of(context).colorScheme.onSurfaceVariant;
          return Padding(
            padding: const EdgeInsets.only(top: 8),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                  'No banco: limite ${formatAmount(bank.creditLimitCents! / 100, currency)} · disponível ${formatAmount(bank.availableCents! / 100, currency)}',
                  style: TextStyle(color: color)),
              const SizedBox(height: 4),
              NexoProgress(value: used),
              if (warn)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                      '${(used * 100).round()}% do limite usado. Compras novas podem ser recusadas.',
                      style:
                          TextStyle(color: color, fontWeight: FontWeight.w600)),
                ),
            ]),
          );
        });
  }
}
