import 'dart:convert';

/// A pay received in another currency: how much arrives in the account, as
/// an estimate the person changes whenever the rate or the fee changes. The
/// real amount is the one registered when the money arrives. Kept as text in
/// `recurring_payments.foreign_json`; `foreignNet` in
/// supabase/functions/nexo-mcp/finance.ts is the same rule.
class ForeignIncome {
  const ForeignIncome(
      {this.currency = 'USD',
      required this.amount,
      required this.rate,
      this.fee = 0,
      this.feePerUnit = false,
      this.thenFee,
      this.thenAt,
      this.keep = 0,
      this.via = ''});

  static const currencies = ['USD', 'EUR', 'GBP'];
  final String currency;

  /// In [currency].
  final double amount;

  /// Main currency per unit of [currency].
  final double rate;

  /// A percent of the amount or, with [feePerUnit], what each unit loses
  /// (the spread of who converts).
  final double fee;
  final bool feePerUnit;

  /// The fee from the receipt number [thenAt] on, counted from the first
  /// one of the recurring (0 is the first).
  final double? thenFee;
  final int? thenAt;

  /// The part that stays in [currency] (an account in dollars), out of what
  /// arrives in the main currency.
  final double keep;

  /// How it is received (ACH, wire), only to remember.
  final String via;

  double feeAt(int done) =>
      thenFee != null && thenAt != null && done >= thenAt! ? thenFee! : fee;

  /// What arrives at the receipt number [done].
  double netAt(int done) {
    final f = feeAt(done), amount = this.amount - keep;
    final cents =
        feePerUnit ? amount * (rate - f) * 100 : amount * rate * (100 - f);
    return cents <= 0 ? 0 : cents.round() / 100;
  }

  bool get valid =>
      currencies.contains(currency) &&
      amount.isFinite &&
      amount > 0 &&
      rate.isFinite &&
      rate > 0 &&
      fee >= 0 &&
      keep.isFinite &&
      keep >= 0 &&
      keep < amount &&
      (thenFee == null) == (thenAt == null) &&
      (thenFee ?? 0) >= 0 &&
      netAt(0) > 0 &&
      netAt(thenAt ?? 0) > 0;

  Map<String, Object?> toJson() => {
        'currency': currency,
        'amount': amount,
        'rate': rate,
        'fee': fee,
        'fee_kind': feePerUnit ? 'per_unit' : 'percent',
        if (thenFee != null) 'then_fee': thenFee,
        if (thenAt != null) 'then_at': thenAt,
        if (keep > 0) 'keep': keep,
        if (via.isNotEmpty) 'via': via,
      };
  String encode() => jsonEncode(toJson());

  static ForeignIncome fromJson(Map<String, dynamic> m) => ForeignIncome(
      currency: m['currency'] as String? ?? 'USD',
      amount: (m['amount'] as num).toDouble(),
      rate: (m['rate'] as num).toDouble(),
      fee: (m['fee'] as num?)?.toDouble() ?? 0,
      feePerUnit: m['fee_kind'] == 'per_unit',
      thenFee: (m['then_fee'] as num?)?.toDouble(),
      thenAt: (m['then_at'] as num?)?.toInt(),
      keep: (m['keep'] as num?)?.toDouble() ?? 0,
      via: m['via'] as String? ?? '');

  static ForeignIncome? decode(Object? raw) {
    if (raw is! String || raw.isEmpty) return null;
    try {
      final f = fromJson(jsonDecode(raw) as Map<String, dynamic>);
      return f.valid ? f : null;
    } catch (_) {
      return null;
    }
  }
}

/// Day and amount of the next occurrence only; the rule stays as it is.
class NextOnly {
  const NextOnly({this.date, this.amount});
  final DateTime? date;
  final double? amount;

  String encode() => jsonEncode({
        if (date != null) 'date': date!.toIso8601String().substring(0, 10),
        if (amount != null) 'amount': amount,
      });

  static NextOnly? decode(Object? raw) {
    if (raw is! String || raw.isEmpty) return null;
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final amount = (m['amount'] as num?)?.toDouble();
      final date =
          m['date'] == null ? null : DateTime.parse(m['date'] as String);
      if (date == null && (amount == null || amount <= 0)) return null;
      return NextOnly(
          date: date, amount: amount == null || amount <= 0 ? null : amount);
    } catch (_) {
      return null;
    }
  }
}
