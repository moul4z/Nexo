import '../models/models.dart';
import 'billing_cycle.dart';
import 'recurring_projection.dart';

enum RecurringState { paid, late, planned }

/// One occurrence of a recurring entry inside the month view.
class RecurringMonthItem {
  const RecurringMonthItem(this.recurring, this.account, this.date, this.cashOn,
      this.amount, this.state);
  final RecurringPayment recurring;
  final Account? account;

  /// Day of the charge (or of the payment expected).
  final DateTime date;

  /// Day it weighs in the cash forecast: the due date of the invoice for a
  /// card, the day itself for an account. Null for a card without due day.
  final DateTime? cashOn;

  /// Positive, in the currency of the account, with the IOF when there is.
  final double amount;
  final RecurringState state;

  bool get income => recurring.paymentType == 'income';
  bool get onCard => account?.type == 'credit';
}

/// What comes in and goes out in a month through the recurring entries:
/// paid, late and still to come, in one place. `recurringMonth` in
/// supabase/functions/nexo-mcp/recurring.ts is the same rule, and
/// test/fixtures/recurring_month_cases.json pins both.
///
/// An item belongs to the month of its charge, also on a card; [cashOn]
/// tells when the money leaves. What is late from before the current month
/// is still owed, so it shows in the current month.
class RecurringMonth {
  const RecurringMonth(this.month, this.items, this.incomplete);
  final DateTime month;
  final List<RecurringMonthItem> items;
  final bool incomplete;

  static RecurringMonth of({
    required DateTime month,
    required DateTime now,
    required Iterable<RecurringPayment> recurring,
    required Iterable<RecurringHistoryEntry> history,
    required Account? Function(String id) accountById,
    Set<String> registeredIds = const {},
  }) {
    final today = RecurringProjection.day(now);
    final first = DateTime(month.year, month.month);
    final last = DateTime(month.year, month.month + 1, 0);
    final current = first.year == today.year && first.month == today.month;
    bool inMonth(DateTime d) => !d.isBefore(first) && !d.isAfter(last);
    final byId = {for (final r in recurring) r.id: r};
    final items = <RecurringMonthItem>[];
    void add(RecurringPayment r, DateTime date, double amount,
        RecurringState state) {
      final account = accountById(r.accountId);
      items.add(RecurringMonthItem(
          r,
          account,
          date,
          account?.type == 'credit'
              ? BillingCycle.forDate(
                      date, account!.statementDay, account.dueDay)
                  .due
              : date,
          amount,
          state));
    }

    for (final h in history) {
      final r = byId[h.recurringId];
      final date = RecurringProjection.day(h.date);
      if (r == null || h.action != 'paid' || !inMonth(date)) continue;
      add(r, date, h.amount, RecurringState.paid);
    }
    final projection = RecurringProjection.calculate(recurring,
        until: last, registeredIds: registeredIds);
    for (final e in projection.occurrences) {
      final late = e.date.isBefore(today);
      if (!inMonth(e.date) && !(current && late)) continue;
      add(e.recurring, e.date, e.recurring.withIof(e.amount),
          late ? RecurringState.late : RecurringState.planned);
    }
    items.sort((a, b) {
      final byDate = a.date.compareTo(b.date);
      return byDate != 0
          ? byDate
          : a.recurring.name.compareTo(b.recurring.name);
    });
    return RecurringMonth(
        first, List.unmodifiable(items), projection.incomplete);
  }

  Iterable<RecurringMonthItem> get incoming => items.where((i) => i.income);
  Iterable<RecurringMonthItem> get outgoing => items.where((i) => !i.income);

  /// Expenses by the account or card they leave from, biggest first.
  List<(Account?, List<RecurringMonthItem>)> outgoingByAccount(
      double Function(RecurringMonthItem) value) {
    final groups = <String, List<RecurringMonthItem>>{};
    for (final i in outgoing) {
      (groups[i.recurring.accountId] ??= []).add(i);
    }
    double sum(List<RecurringMonthItem> rows) =>
        rows.fold(0, (s, i) => s + value(i));
    final out = [for (final g in groups.values) (g.first.account, g)];
    out.sort((a, b) => sum(b.$2).compareTo(sum(a.$2)));
    return out;
  }
}
