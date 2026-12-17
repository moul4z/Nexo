import 'dart:math' as math;

import '../investments/fixed_income.dart';
import '../investments/investment_models.dart';

/// An investment position as the bank reports it (Open Finance). The server
/// keeps no owner name, tax number or security number.
class BankPosition {
  const BankPosition(
      {required this.id,
      required this.bank,
      required this.type,
      required this.name,
      required this.grossCents,
      this.subtype = '',
      this.ticker,
      this.currency = 'BRL',
      this.quantityMicros,
      this.netCents,
      this.costCents,
      this.rateIndex,
      this.rate,
      this.taxExempt,
      this.purchaseDate,
      this.dueDate,
      this.pricedOn,
      this.nexoInvestmentId,
      this.ignored = false});
  final String id, bank, type, subtype, name, currency;
  final String? ticker, rateIndex, nexoInvestmentId;
  final int grossCents;
  final int? quantityMicros, netCents, costCents;
  final double? rate;
  final bool? taxExempt;
  final DateTime? purchaseDate, dueDate, pricedOn;
  final bool ignored;

  /// Null for a row without its essentials (never guessed).
  static BankPosition? fromJson(Map<String, dynamic> j) {
    final id = j['position_id'], gross = j['gross_cents'];
    if (id is! String || gross is! num) return null;
    DateTime? day(Object? v) {
      final d = v is String ? DateTime.tryParse(v) : null;
      return d == null ? null : DateTime(d.year, d.month, d.day);
    }

    return BankPosition(
        id: id,
        bank: j['bank'] as String? ?? 'Banco',
        type: j['type'] as String? ?? 'OTHER',
        subtype: j['subtype'] as String? ?? '',
        name: j['name'] as String? ?? 'Investimento',
        ticker: j['ticker'] as String?,
        currency: j['currency'] as String? ?? 'BRL',
        quantityMicros: (j['quantity_micros'] as num?)?.toInt(),
        grossCents: gross.toInt(),
        netCents: (j['net_cents'] as num?)?.toInt(),
        costCents: (j['cost_cents'] as num?)?.toInt(),
        rateIndex: j['rate_index'] as String?,
        rate: (j['rate'] as num?)?.toDouble(),
        taxExempt: j['tax_exempt'] as bool?,
        purchaseDate: day(j['purchase_date']),
        dueDate: day(j['due_date']),
        pricedOn: day(j['priced_on']),
        nexoInvestmentId: j['nexo_investment_id'] as String?,
        ignored: j['ignored'] == true);
  }

  /// The class of the portfolio it goes to.
  String get assetClass => switch (type) {
        'EQUITY' => subtype == 'REAL_ESTATE_FUND' ? 'FIIs' : 'Ações',
        'ETF' => 'ETFs',
        'FIXED_INCOME' => 'Renda fixa',
        _ => 'Outros'
      };

  /// How it earns, when the bank says it in one of the forms the Nexo
  /// calculates.
  FixedYield? get earns {
    final index = rateIndex, percent = rate;
    if (type != 'FIXED_INCOME' || index == null || percent == null) return null;
    final y = FixedYield(
        index: index,
        rate: percent,
        maturity: dueDate,
        taxFree: taxExempt ?? false);
    try {
      y.validate();
      return y;
    } on FormatException {
      return null;
    }
  }
}

/// same: agrees. quantity: other number of units. value: other value.
/// missing: not in the Nexo. ignored: the person said so. onlyNexo: the bank
/// is connected and does not show it.
enum HoldingState { same, quantity, value, missing, ignored, onlyNexo }

class HoldingCheck {
  const HoldingCheck(this.state, this.bank, this.nexo);
  final HoldingState state;
  final List<BankPosition> bank;
  final InvestmentPosition? nexo;
  int get bankCents => bank.fold(0, (s, p) => s + p.grossCents);
  int get bankUnits => bank.fold(0, (s, p) => s + (p.quantityMicros ?? 0));
}

String _plain(String s) {
  const from = 'áàâãäéèêëíìîïóòôõöúùûüç', to = 'aaaaaeeeeiiiiooooouuuuc';
  final out = StringBuffer();
  for (final c in s.toLowerCase().split('')) {
    final i = from.indexOf(c);
    out.write(i < 0 ? c : to[i]);
  }
  return out.toString().replaceAll(RegExp('[^a-z0-9]'), '');
}

/// "BTG" and "BTG Pactual" are the same place; an empty name is none.
bool samePlace(String a, String b) {
  final x = _plain(a), y = _plain(b);
  return x.isNotEmpty && y.isNotEmpty && (x.contains(y) || y.contains(x));
}

/// The portfolio against the banks. Only a ticker matches by itself; a CDB
/// is linked by the person. The same rule as `compareHoldings` in
/// bank_positions.ts; test/fixtures/bank_positions_cases.json pins both.
List<HoldingCheck> compareHoldings(
    List<BankPosition> bank, List<InvestmentPosition> nexo) {
  final held = nexo
      .where((n) => !n.investment.archived && n.quantity > 0)
      .toList(growable: false);
  final groups = <String, List<BankPosition>>{};
  final out = <HoldingCheck>[];
  InvestmentPosition? only(Iterable<InvestmentPosition> list) =>
      list.length == 1 ? list.single : null;
  for (final b in bank) {
    if (b.ignored) {
      out.add(HoldingCheck(HoldingState.ignored, [b], null));
      continue;
    }
    var match =
        held.where((n) => n.investment.id == b.nexoInvestmentId).firstOrNull;
    if (match == null && b.ticker != null) {
      final same = held.where((n) => n.investment.ticker == b.ticker);
      final here =
          same.where((n) => samePlace(n.investment.institution, b.bank));
      // At another broker it is another position, not this one.
      match = here.isNotEmpty
          ? only(here)
          : only(same.where((n) => _plain(n.investment.institution).isEmpty));
    }
    if (match == null) {
      out.add(HoldingCheck(HoldingState.missing, [b], null));
    } else {
      (groups[match.investment.id] ??= []).add(b);
    }
  }
  for (final n in held) {
    final rows = groups[n.investment.id];
    if (rows == null) {
      if (bank.any((b) => samePlace(n.investment.institution, b.bank))) {
        out.add(HoldingCheck(HoldingState.onlyNexo, const [], n));
      }
      continue;
    }
    final HoldingState state;
    if (rows.every((r) => r.ticker != null && r.quantityMicros != null)) {
      state = rows.fold<int>(0, (s, r) => s + r.quantityMicros!) == n.quantity
          ? HoldingState.same
          : HoldingState.quantity;
    } else {
      final gross = rows.fold<int>(0, (s, r) => s + r.grossCents);
      // The bank and the estimate close the day at different hours.
      state = (gross - n.value).abs() <= math.max(100, gross ~/ 100)
          ? HoldingState.same
          : HoldingState.value;
    }
    out.add(HoldingCheck(state, rows, n));
  }
  return out;
}

/// The investment and its opening position, as the bank shows [b]. It never
/// moves an account: the money left it some time ago. With a yield the Nexo
/// calculates from the purchase only when that agrees with the bank
/// ([valueOf], within 1%); a deposit made in parts would come out wrong, so
/// then it starts from today's value.
Future<(Investment, InvestmentOperation)> bringPosition(BankPosition b,
    {required String investmentId,
    required String operationId,
    required DateTime now,
    Future<FixedIncomeValue?> Function(InvestmentPosition)? valueOf}) async {
  if (b.currency != 'BRL') {
    throw const FormatException(
        'Posição em outra moeda: cadastre pela carteira, com o câmbio do dia.');
  }
  final units = b.quantityMicros ?? b.grossCents * 10000;
  final earns = b.earns;
  (Investment, InvestmentOperation) build(int cents, DateTime date) => (
        Investment(
            id: investmentId,
            name: b.name,
            assetClass: b.assetClass,
            ticker: b.ticker ?? '',
            institution: b.bank,
            priceMicros: roundedRatio(b.grossCents, 10000000000, units),
            priceAt: b.pricedOn ?? now,
            earns: earns),
        InvestmentOperation(
            id: operationId,
            investmentId: investmentId,
            kind: 'opening',
            quantity: units,
            cents: cents,
            date: date,
            createdAt: now)
      );
  final today = b.pricedOn ?? DateTime(now.year, now.month, now.day);
  final cost = b.costCents, bought = b.purchaseDate;
  if (earns == null) return build(cost ?? b.grossCents, bought ?? today);
  if (cost != null && bought != null) {
    final (item, op) = build(cost, bought);
    final value = await (valueOf ??
        FixedIncomeRefresh.valueOf)(InvestmentPosition(item, [op]));
    if (value != null &&
        (value.gross - b.grossCents).abs() <=
            math.max(100, b.grossCents ~/ 100)) {
      return (item, op);
    }
  }
  return build(b.grossCents, today);
}
