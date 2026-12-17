import '../models/models.dart';
import 'daily_spending.dart';
import 'recurring_month.dart';

/// What a full month leaves: the recurring entries of the next month and the
/// day-to-day spending of the last four weeks. An estimate in the main
/// currency; `monthly` in supabase/functions/nexo-mcp/task_actions.ts is the
/// same rule.
class MonthlyRoom {
  const MonthlyRoom(
      {required this.month,
      required this.income,
      required this.fixed,
      required this.daily});
  final DateTime month;
  final double income, fixed, daily;
  double get left => income - fixed - daily;

  static MonthlyRoom of(
      {required DateTime now,
      required Iterable<RecurringPayment> recurring,
      required Account? Function(String id) accountById,
      required DailySpending daily,
      required double Function(double amount, String currency) convert,
      required String currency}) {
    final month = RecurringMonth.of(
        month: DateTime(now.year, now.month + 1),
        now: now,
        recurring: recurring,
        history: const [],
        accountById: accountById);
    double sum(Iterable<RecurringMonthItem> items) => items.fold(
        0, (s, i) => s + convert(i.amount, i.account?.currency ?? currency));
    final cards = daily.cards.entries.fold<double>(
        0,
        (s, e) =>
            s + convert(e.value, accountById(e.key)?.currency ?? currency));
    return MonthlyRoom(
        month: month.month,
        income: sum(month.incoming),
        fixed: sum(month.outgoing),
        daily: (daily.cash + cards) * 30);
  }
}

/// How the person splits what is left: percent per goal, the rest is free.
/// Kept in the shared setting `leftoverPlan`.
class LeftoverPlan {
  const LeftoverPlan(this.shares);
  final Map<String, int> shares;

  int get planned => shares.values.fold(0, (s, v) => s + v);
  int get free => 100 - planned;

  static LeftoverPlan of(
      Map<String, dynamic> raw, Iterable<SavingsGoal> goals) {
    final open = {
      for (final g in goals)
        if (!g.isCompleted) g.id
    };
    return LeftoverPlan({
      for (final e in raw.entries)
        if (open.contains(e.key) && e.value is num && e.value > 0)
          e.key: (e.value as num).toInt()
    });
  }

  /// Amount of a share of [left]; nothing when nothing is left.
  static double part(double left, int percent) =>
      left <= 0 ? 0 : (left * percent).round() / 100;

  /// Months until [missing] is covered at [monthly]; null when it never is
  /// (or takes over fifty years).
  static int? monthsTo(double missing, double monthly) {
    if (missing <= 0) return 0;
    if (monthly <= 0) return null;
    final n = (missing / monthly).ceil();
    return n > 600 ? null : n;
  }
}
