import 'dart:math' as math;

/// Where the next contribution goes so the portfolio moves towards the
/// percentages the person chose, buying only (nothing is sold). Arithmetic on
/// their own targets, not advice. `contributionSplit` in portfolio.ts is the
/// same rule; test/fixtures/contribution_cases.json pins both.
class ContributionPlan {
  const ContributionPlan._();

  /// Cents per class of [amount]. A class below its target receives in
  /// proportion to what it lacks; the parts always add up to the amount.
  static Map<String, int> split(
      Map<String, int> current, Map<String, int> targets, int amount) {
    final wanted = {
      for (final e in targets.entries)
        if (e.value > 0) e.key: e.value
    };
    if (amount <= 0 || wanted.isEmpty) return const {};
    final total = wanted.keys.fold<int>(0, (s, k) => s + (current[k] ?? 0)) +
        current.entries
            .where((e) => !wanted.containsKey(e.key))
            .fold<int>(0, (s, e) => s + e.value) +
        amount;
    final lacks = {
      for (final e in wanted.entries)
        e.key: math.max(0, total * e.value ~/ 100 - (current[e.key] ?? 0))
    };
    final sum = lacks.values.fold<int>(0, (s, v) => s + v);
    if (sum == 0) return const {};
    final out = <String, int>{};
    var left = amount;
    final keys = lacks.keys.where((k) => lacks[k]! > 0).toList();
    for (final k in keys) {
      final part = k == keys.last
          ? left
          : (amount * (lacks[k]! / sum)).round().clamp(0, left);
      if (part > 0) out[k] = part;
      left -= part;
    }
    return out;
  }

  /// Today's portfolio as whole percents that add up to 100: the biggest
  /// remainders take the points lost in rounding.
  static Map<String, int> shares(Map<String, int> current) {
    final total = current.values.fold<int>(0, (s, v) => s + v);
    if (total <= 0) return const {};
    final out = {
      for (final e in current.entries) e.key: e.value * 100 ~/ total
    };
    final keys = current.keys.toList()
      ..sort((a, b) =>
          (current[b]! * 100 % total).compareTo(current[a]! * 100 % total));
    final left = 100 - out.values.fold<int>(0, (s, v) => s + v);
    for (var i = 0; i < left; i++) {
      out[keys[i]] = out[keys[i]]! + 1;
    }
    return {
      for (final e in out.entries)
        if (e.value > 0) e.key: e.value
    };
  }

  /// What [monthly] becomes after [months] with [yearly] percent a year above
  /// the inflation, on top of [start]: in money of today.
  static double future(
      double start, double monthly, double yearly, int months) {
    final rate = math.pow(1 + yearly / 100, 1 / 12) - 1;
    var value = start;
    for (var i = 0; i < months; i++) {
      value = value * (1 + rate) + monthly;
    }
    return value;
  }
}
