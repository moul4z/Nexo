import '../models/models.dart';
import '../models/transaction_metadata.dart';
import 'charge_alerts.dart' show looksLikeBankCharge;
import 'finance_rules.dart';

/// A fixed bill or subscription: this person's part, in cents.
typedef FixedCost = ({RecurringPayment recurring, int monthly, int yearly});

/// A category that spent more than usual: the last 30 days against the
/// monthly average of the 90 days before them, in cents.
typedef RisingCategory = ({String categoryId, int now, int usual});

/// What converting a pay costs against the rate the person typed, in cents.
typedef ConversionCost = ({RecurringPayment recurring, int monthly});

/// Where money leaves and could leave less. Numbers only: the person decides
/// what to cut. `findSavings` in supabase/functions/nexo-mcp/savings.ts is
/// the same rule and test/fixtures/savings_cases.json pins both.
class SavingsFinder {
  const SavingsFinder(
      {required this.fixed,
      required this.fees,
      required this.rising,
      required this.conversion});

  /// From the most expensive to the cheapest.
  final List<FixedCost> fixed;

  /// Paid in the last 365 days, in cents, by kind.
  final Map<String, int> fees;
  final List<RisingCategory> rising;
  final List<ConversionCost> conversion;

  static const feeKinds = {
    'iof': 'IOF',
    'interest': 'Juros e multas',
    'bank': 'Tarifas e anuidades',
    'other': 'Seguros e serviços do banco',
  };

  int get fixedMonthly => fixed.fold(0, (s, f) => s + f.monthly);
  int get feesTotal => fees.values.fold(0, (s, v) => s + v);
  int get conversionMonthly => conversion.fold(0, (s, c) => s + c.monthly);

  /// How much over the usual the categories are, in a month.
  int get risingTotal => rising.fold(0, (s, r) => s + r.now - r.usual);

  static String feeKind(String description) {
    final d = description.toLowerCase();
    if (d.contains('iof')) return 'iof';
    if (RegExp('juros|multa|encargo').hasMatch(d)) return 'interest';
    if (RegExp('tarifa|anuidade|manuten|pacote|cesta').hasMatch(d)) {
      return 'bank';
    }
    return 'other';
  }

  /// Times a month an entry that repeats happens.
  static double perMonth(RecurringPayment r) => r.freqVal <= 0
      ? 0
      : switch (r.freqUnit) {
          'days' => 365 / 12 / r.freqVal,
          'weeks' => 52 / 12 / r.freqVal,
          'years' => 1 / 12 / r.freqVal,
          _ => 1 / r.freqVal,
        };

  static SavingsFinder of(
      {required DateTime now,
      required Iterable<RecurringPayment> recurring,
      required Iterable<AppTransaction> transactions,
      required Map<String, TransactionMetadata> metadata,
      required double Function(AppTransaction) toMain,
      required double Function(double amount, String currency) convert,
      required String Function(RecurringPayment) currencyOf}) {
    final today = DateTime(now.year, now.month, now.day);
    final fixed = <FixedCost>[];
    final conversion = <ConversionCost>[];
    for (final r in recurring) {
      if (!r.canComplete || (r.endDate?.isBefore(today) ?? false)) continue;
      final times = perMonth(r);
      if (r.paymentType == 'income') {
        final f = r.foreign;
        if (f == null) continue;
        final lost =
            (f.amount - f.keep) * f.rate - f.netAt(r.completedOccurrences);
        final cents = (lost * times * 100).round();
        if (cents > 0) conversion.add((recurring: r, monthly: cents));
        continue;
      }
      // An installment ends by itself; there is nothing to cancel.
      if (r.recurringType == 'installment') continue;
      final each =
          convert(r.forecastAmount, currencyOf(r)) / (r.splitWith.length + 1);
      final monthly = (each * times * 100).round();
      fixed.add((recurring: r, monthly: monthly, yearly: monthly * 12));
    }
    fixed.sort((a, b) => b.monthly.compareTo(a.monthly));
    conversion.sort((a, b) => b.monthly.compareTo(a.monthly));

    DateTime back(int days) =>
        DateTime(today.year, today.month, today.day - days);
    final year = back(364), month = back(29), before = back(119);
    final tomorrow = back(-1);
    final fees = <String, int>{};
    final recent = <String, int>{}, usual = <String, int>{};
    for (final t in transactions) {
      if (t.type != 'expense' ||
          t.date.isBefore(year) ||
          !t.date.isBefore(tomorrow)) {
        continue;
      }
      final m = metadata[t.id];
      if (FinanceRules.isNeutral(t, m) || m?.isPending == true) continue;
      final cents = (toMain(t) * 100).round();
      if (looksLikeBankCharge(t.description)) {
        fees.update(feeKind(t.description), (v) => v + cents,
            ifAbsent: () => cents);
      }
      if (m?.expenseClass == 'extraordinary' || t.date.isBefore(before)) {
        continue;
      }
      (t.date.isBefore(month) ? usual : recent)
          .update(t.categoryId, (v) => v + cents, ifAbsent: () => cents);
    }
    final rising = <RisingCategory>[
      for (final e in recent.entries)
        if ((usual[e.key] ?? 0) > 0)
          if ((usual[e.key]! / 3).round() case final normal
              when e.value * 100 >= normal * 120 && e.value - normal >= 3000)
            (categoryId: e.key, now: e.value, usual: normal)
    ]..sort((a, b) => (b.now - b.usual).compareTo(a.now - a.usual));
    return SavingsFinder(
        fixed: fixed, fees: fees, rising: rising, conversion: conversion);
  }
}
