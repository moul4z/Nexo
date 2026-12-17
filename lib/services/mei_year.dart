import '../models/models.dart';
import '../models/transaction_metadata.dart';
import 'finance_rules.dart';
import 'recurring_projection.dart';

/// Revenue of the year against the ceiling of the MEI. `meiCeiling` and
/// `get_yearly_revenue` in supabase/functions/nexo-mcp/task_actions.ts are
/// the same rule, and test/fixtures/mei_cases.json pins the ceiling.
class MeiYear {
  const MeiYear(
      {required this.year,
      required this.received,
      required this.expected,
      required this.ceiling,
      required this.months});
  final int year, months;
  final double received, expected, ceiling;
  double get projected => received + expected;
  double get left => ceiling - received;
  bool get over => projected > ceiling;

  /// Ceiling in reais. Lei Complementar 238/2026: R$ 110 mil in 2027 and
  /// R$ 140 mil from 2028 on (the last one depends on the federal budget).
  /// In the opening year it follows the months, the opening one in full.
  static double ceilingOf(int year, {DateTime? opened}) {
    final monthCents = year <= 2026
        ? 675000
        : year == 2027
            ? 916667
            : 1166667;
    final yearly = year <= 2026
        ? 81000.0
        : year == 2027
            ? 110000.0
            : 140000.0;
    if (opened == null || opened.year != year) return yearly;
    final months = 13 - opened.month;
    return months == 12 ? yearly : monthCents * months / 100;
  }

  static MeiYear of(
      {required int year,
      required DateTime now,
      required Iterable<AppTransaction> transactions,
      required TransactionMetadata? Function(String id) metadata,
      required Iterable<RecurringPayment> recurring,
      required double Function(double amount, String currency) convert,
      required String Function(String accountId) currencyOf,
      Set<String> categoryIds = const {},
      Set<String> accountIds = const {},
      DateTime? opened}) {
    bool wanted(String account, String? category) =>
        (categoryIds.isEmpty || categoryIds.contains(category)) &&
        (accountIds.isEmpty || accountIds.contains(account));
    final today = DateTime(now.year, now.month, now.day);
    var received = 0.0;
    for (final t in transactions) {
      final day = DateTime(t.date.year, t.date.month, t.date.day);
      if (t.type != 'income' ||
          day.year != year ||
          day.isAfter(today) ||
          (opened != null && day.isBefore(opened)) ||
          !wanted(t.accountId, t.categoryId)) {
        continue;
      }
      final m = metadata(t.id);
      if (FinanceRules.isNeutral(t, m) || m?.isPending == true) continue;
      received += convert(
          t.amount, t.currency.isEmpty ? currencyOf(t.accountId) : t.currency);
    }
    var expected = 0.0;
    final planned = RecurringProjection.calculate(
        recurring.where((r) =>
            r.paymentType == 'income' && wanted(r.accountId, r.categoryId)),
        until: DateTime(year, 12, 31));
    for (final p in planned.occurrences) {
      if (p.date.year == year) {
        expected += convert(p.amount, currencyOf(p.recurring.accountId));
      }
    }
    return MeiYear(
        year: year,
        received: received,
        expected: expected,
        ceiling: ceilingOf(year, opened: opened),
        months: opened != null && opened.year == year ? 13 - opened.month : 12);
  }
}
