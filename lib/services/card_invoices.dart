import 'package:sqflite/sqflite.dart';

import '../models/models.dart';
import 'billing_cycle.dart';
import 'finance_rules.dart';
import 'transaction_metadata_service.dart';

/// One invoice of a card: what was bought in the cycle and what is still to
/// pay, in the card's currency.
class CardInvoice {
  const CardInvoice(this.cycle,
      {required this.purchases, required this.due, this.adjustments = 0});
  final BillingCycle cycle;

  /// Purchases minus refunds. Balance adjustments are not purchases.
  final double purchases;

  /// Still to pay, after the payments were applied to the oldest first.
  final double due;

  /// Balance adjustments dated in the cycle (positive: more debt).
  final double adjustments;

  /// What the payments (and credits) already cover.
  double get paid => (purchases - due).clamp(0.0, double.infinity).toDouble();
}

/// The invoices of one card, oldest first. The only place that decides how
/// much of each is still to pay; `cardBills` in
/// supabase/functions/nexo-mcp/invoices.ts is the same rule, and
/// test/fixtures/invoice_cases.json pins both.
///
/// Like the bank, a payment covers the oldest open invoice first, whatever
/// invoice it was registered against: the stored closing date goes stale
/// when the closing day of the card changes. Any transfer to the card is a
/// payment, and a balance adjustment corrects what was paid, so the sum to
/// pay is always the debt of the card.
class CardInvoices {
  const CardInvoices(this.invoices, this.credit);
  final List<CardInvoice> invoices;

  /// Paid beyond everything entered: covers what is still to come.
  final double credit;

  static int _cents(double v) => (v * 100).round();

  static CardInvoices of({
    required Account card,
    required Iterable<AppTransaction> transactions,
    required Map<String, TransactionMetadata> metadata,
    required Iterable<Map<String, dynamic>> payments,
    double Function(double amount, String currency)? toCard,
  }) {
    final cycles = <DateTime, BillingCycle>{};
    final bought = <DateTime, int>{};
    final adjusted = <DateTime, int>{};
    var pool = 0;
    final registered = <String>{};
    for (final p in payments) {
      if (p['card_id'] != card.id) continue;
      registered.add('${p['id']}');
      pool += _cents((p['amount'] as num).toDouble());
    }
    for (final tx in transactions) {
      if (tx.accountId != card.id) continue;
      final m = metadata[tx.id];
      final currency = tx.currency.isEmpty ? card.currency : tx.currency;
      final amount = currency == card.currency || toCard == null
          ? tx.amount
          : toCard(tx.amount, currency);
      final charge = _cents(tx.type == 'income' ? -amount : amount);
      final source = m?.source ?? '';
      if (source.startsWith('transfer:')) {
        if (m?.isPending != true && !registered.contains(source.substring(9))) {
          pool -= charge;
        }
        continue;
      }
      if (!FinanceRules.onInvoice(tx, m)) continue;
      final cycle =
          BillingCycle.forDate(tx.date, card.statementDay, card.dueDay);
      cycles[cycle.end] = cycle;
      final into = source == 'opening_balance' ? adjusted : bought;
      into[cycle.end] = (into[cycle.end] ?? 0) + charge;
    }
    pool -= adjusted.values.fold<int>(0, (s, v) => s + v);
    final ends = cycles.keys.toList()..sort();
    final due = <DateTime, int>{};
    // Debt nobody bought here (the opening balance of the card, or an
    // adjustment upwards) is owed in the invoice of the last adjustment.
    if (pool < 0) {
      final at = ends.lastWhere((e) => (adjusted[e] ?? 0) > 0,
          orElse: () => ends.isEmpty ? DateTime(0) : ends.last);
      if (ends.isNotEmpty) due[at] = -pool;
      pool = 0;
    }
    for (final e in ends) {
      final total = bought[e] ?? 0;
      if (total < 0) {
        pool -= total;
        continue;
      }
      final covered = total < pool ? total : pool;
      pool -= covered;
      due[e] = (due[e] ?? 0) + total - covered;
    }
    // A refund may come after the debt of the adjustment.
    for (final e in ends) {
      final covered = (due[e] ?? 0) < pool ? (due[e] ?? 0) : pool;
      pool -= covered;
      due[e] = (due[e] ?? 0) - covered;
    }
    return CardInvoices([
      for (final e in ends)
        CardInvoice(cycles[e]!,
            purchases: (bought[e] ?? 0) / 100,
            due: (due[e] ?? 0) / 100,
            adjustments: (adjusted[e] ?? 0) / 100)
    ], pool / 100);
  }

  /// The same, read from the database (inside a transaction when paying).
  static Future<CardInvoices> load(DatabaseExecutor db, Account card) async {
    final rows = await db
        .query('transactions', where: 'account_id = ?', whereArgs: [card.id]);
    final metas = await db.rawQuery(
        'SELECT m.* FROM transaction_metadata m JOIN transactions t ON t.id = m.transaction_id WHERE t.account_id = ?',
        [card.id]);
    return of(
        card: card,
        transactions: rows.map(AppTransaction.fromMap),
        metadata: {
          for (final m in metas)
            m['transaction_id'] as String: TransactionMetadata.fromMap(m)
        },
        payments: await db.query('card_invoice_payments',
            where: 'card_id = ?', whereArgs: [card.id]));
  }

  CardInvoice? at(DateTime cycleEnd) {
    for (final i in invoices) {
      if (i.cycle.end == cycleEnd) return i;
    }
    return null;
  }

  double dueOf(DateTime cycleEnd) => at(cycleEnd)?.due ?? 0;

  /// To pay in this invoice and in the ones before it: a payment covers the
  /// older ones first.
  double payable(DateTime cycleEnd) =>
      invoices
          .where((i) => !i.cycle.end.isAfter(cycleEnd))
          .fold<int>(0, (s, i) => s + _cents(i.due)) /
      100;
}
