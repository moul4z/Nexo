import 'dart:convert';
import 'dart:math' as math;

import 'cdi_benchmark.dart';
import 'investment_models.dart';
import 'investment_repository.dart';

/// How a fixed income asset (CDB, caixinha, LCI/LCA, Tesouro Selic, prefixado)
/// earns. Kept as text in `investments.yield_json`. The value is calculated by
/// each device and by the server (supabase/functions/nexo-mcp/fixed_income.ts);
/// test/fixtures/fixed_income_cases.json pins both.
class FixedYield {
  const FixedYield(
      {required this.index,
      required this.rate,
      this.maturity,
      this.taxFree = false,
      this.taxPercent,
      this.dailyLiquidity = true});

  /// 'cdi' or 'selic' ([rate] is a percent of it), 'pre' ([rate] a year) or
  /// 'ipca' ([rate] a year above the inflation).
  final String index;
  final double rate;
  final DateTime? maturity;

  /// LCI, LCA, CRI, CRA: no income tax for a person.
  final bool taxFree;

  /// A single income tax rate in place of the table by age, as the 5% voted
  /// in 12/2026 for LCI, LCA, CRI and CRA issued from 2027 on.
  final double? taxPercent;
  final bool dailyLiquidity;

  static const indexes = {
    'cdi': '% do CDI',
    'selic': '% da Selic',
    'pre': 'Prefixado (% ao ano)',
    'ipca': 'IPCA + (% ao ano)',
  };

  String get label => switch (index) {
        'pre' => '${_number(rate)}% ao ano',
        'ipca' => 'IPCA + ${_number(rate)}%',
        'selic' => '${_number(rate)}% da Selic',
        _ => '${_number(rate)}% do CDI',
      };
  static String _number(double v) =>
      (v == v.roundToDouble() ? v.toStringAsFixed(0) : '$v')
          .replaceAll('.', ',');

  void validate() {
    if (!indexes.containsKey(index) ||
        !rate.isFinite ||
        rate <= 0 ||
        rate > (index == 'pre' || index == 'ipca' ? 100 : 500) ||
        (taxPercent != null && !(taxPercent! >= 0 && taxPercent! <= 100))) {
      throw const FormatException('Rendimento inválido.');
    }
  }

  static String _day(DateTime d) => d.toIso8601String().substring(0, 10);

  Map<String, Object?> toJson() => {
        'index': index,
        'rate': rate,
        if (maturity != null) 'maturity': _day(maturity!),
        if (taxFree) 'tax_free': true,
        if (taxPercent != null && !taxFree) 'tax_percent': taxPercent,
        if (!dailyLiquidity) 'daily_liquidity': false,
      };
  String encode() => jsonEncode(toJson());

  static FixedYield? decode(Object? raw) {
    if (raw is! String || raw.isEmpty) return null;
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final y = FixedYield(
          index: m['index'] as String,
          rate: (m['rate'] as num).toDouble(),
          maturity: m['maturity'] == null
              ? null
              : DateTime.parse(m['maturity'] as String),
          taxFree: m['tax_free'] == true,
          taxPercent: (m['tax_percent'] as num?)?.toDouble(),
          dailyLiquidity: m['daily_liquidity'] != false);
      y.validate();
      return y;
    } catch (_) {
      return null;
    }
  }

  /// Series of the Banco Central with the daily rate: 11 is the Selic, 12 the
  /// CDI (also the calendar of business days for a fixed rate).
  int get series => index == 'selic' ? 11 : 12;
}

/// The inflation as a rate per business day: each month of the IPCA spread
/// over 21 business days (252 a year), on the calendar of [days]. A month
/// not published yet repeats the last one known, so the value is an estimate
/// that settles when the IPCA comes out. `ipcaDaily` in fixed_income.ts is
/// the same rule.
CdiSeries? ipcaSeries(CdiSeries days, CdiSeries monthly) {
  if (monthly.rates.isEmpty) return null;
  final known = {
    for (final e in monthly.rates.entries)
      DateTime(e.key.year, e.key.month): e.value
  };
  final months = known.keys.toList()..sort();
  double of(DateTime d) {
    final m = DateTime(d.year, d.month);
    final v = known[m] ??
        known[months.lastWhere((x) => x.isBefore(m),
            orElse: () => months.first)]!;
    return (math.pow(1 + v / 100, 1 / 21) - 1) * 100;
  }

  return CdiSeries({for (final d in days.rates.keys) d: of(d)},
      from: days.from);
}

/// An estimate on a day, in cents: what it is worth, the taxes of taking it
/// out that day, and what one business day earns.
class FixedIncomeValue {
  const FixedIncomeValue(
      {required this.until,
      required this.gross,
      required this.incomeTax,
      required this.iof,
      required this.perDay});

  /// Last day whose rate is in the value.
  final DateTime until;
  final int gross, incomeTax, iof, perDay;
  int get net => gross - incomeTax - iof;
}

/// Regressive income tax (Lei 11.033/2004), by calendar days held.
double incomeTaxRate(int days) => days <= 180
    ? .225
    : days <= 360
        ? .20
        : days <= 720
            ? .175
            : .15;

/// IOF on the earnings of a redemption before 30 days (Decreto 6.306/2007),
/// in percent, from day 1 to day 29.
const _iofPercent = [
  96, 93, 90, 86, 83, 80, 76, 73, 70, 66, 63, 60, 56, 53, 50, //
  46, 43, 40, 36, 33, 30, 26, 23, 20, 16, 13, 10, 6, 3
];
double iofRate(int days) =>
    days >= 30 ? 0 : _iofPercent[(days < 1 ? 1 : days) - 1] / 100;

/// Value of a fixed income asset on [now]: each deposit earns from its own
/// day and is taxed by its own age, and a withdrawal takes the oldest first,
/// as the banks do. [series] has the business days (and the daily rates, for
/// CDI and Selic); a day without a published rate yet earns nothing until it
/// arrives. Null when the series does not cover the first deposit.
FixedIncomeValue? fixedIncomeValue(FixedYield y,
    List<InvestmentOperation> operations, CdiSeries series, DateTime now) {
  DateTime day(DateTime d) {
    final l = d.toLocal();
    return DateTime(l.year, l.month, l.day);
  }

  final lots = <({DateTime date, int quantity, int cents})>[];
  final ordered = [...operations]..sort((a, b) {
      final d = a.date.compareTo(b.date);
      return d != 0 ? d : a.createdAt.compareTo(b.createdAt);
    });
  for (final op in ordered) {
    if (op.kind == 'buy' || op.kind == 'opening') {
      lots.add((date: day(op.date), quantity: op.quantity, cents: op.cents));
    } else if (op.kind == 'sell') {
      var left = op.quantity;
      while (left > 0 && lots.isNotEmpty) {
        final lot = lots.first;
        if (lot.quantity <= left) {
          left -= lot.quantity;
          lots.removeAt(0);
        } else {
          lots[0] = (
            date: lot.date,
            quantity: lot.quantity - left,
            cents: lot.cents - roundedRatio(lot.cents, left, lot.quantity)
          );
          left = 0;
        }
      }
    }
  }
  final today = day(now);
  final first = series.from;
  if (lots.isEmpty || first == null || series.last == null) return null;
  final stop = y.maturity != null && y.maturity!.isBefore(today)
      ? day(y.maturity!)
      : today;
  final fixed = _perBusinessDay(y.rate);
  double daily(double published) => switch (y.index) {
        'pre' => fixed,
        'ipca' => (1 + published / 100) * (1 + fixed) - 1,
        _ => published / 100 * y.rate / 100,
      };
  var gross = 0.0, tax = 0.0, iofTotal = 0.0;
  for (final lot in lots) {
    if (lot.date.isBefore(first)) return null;
    var factor = 1.0;
    for (final e in series.rates.entries) {
      if (e.key.isBefore(lot.date)) continue;
      if (!e.key.isBefore(stop)) break;
      factor *= 1 + daily(e.value);
    }
    final value = lot.cents * factor;
    final gain = value - lot.cents;
    final days = (stop.difference(lot.date).inHours + 12) ~/ 24;
    final iof = gain * iofRate(days);
    gross += value;
    iofTotal += iof;
    if (!y.taxFree) {
      tax += (gain - iof) *
          (y.taxPercent == null ? incomeTaxRate(days) : y.taxPercent! / 100);
    }
  }
  final matured = y.maturity != null && !y.maturity!.isAfter(today);
  return FixedIncomeValue(
      until: series.last!.isBefore(stop) ? series.last! : stop,
      gross: gross.round(),
      incomeTax: tax.round(),
      iof: iofTotal.round(),
      perDay: matured ? 0 : (gross * daily(series.rates.values.last)).round());
}

double _perBusinessDay(double yearly) =>
    math.pow(1 + yearly / 100, 1 / 252).toDouble() - 1;

/// Units of a deposit or withdrawal of [cents] when the person does not say:
/// the first deposit makes one unit per real, and the next ones use the value
/// of the unit on that day, as a fund does. A withdrawal is what reached the
/// account, so it counts at the net value; taking (almost) all of it closes
/// the position. [value] is the position on that day, [held] its units.
int fixedIncomeUnits(
    {required String kind,
    required int cents,
    required int held,
    required FixedIncomeValue? value,
    required int priceMicros}) {
  if (held <= 0) return cents * 10000;
  final unit = value == null
      ? roundedRatio(held, priceMicros, 10000000000)
      : kind == 'sell'
          ? value.net
          : value.gross;
  if (unit <= 0) return cents * 10000;
  if (kind == 'sell' && cents >= unit * .995) return held;
  return roundedRatio(cents, held, unit);
}

/// Keeps the price of the assets with a yield: gross value over the units.
/// Each device calculates it, as a quote; nothing is written when it is the
/// same, and without the series the last price stays.
class FixedIncomeRefresh {
  static Future<void> run(
      {InvestmentRepository? repository, DateTime? now}) async {
    final repo = repository ?? InvestmentRepository();
    final at = now ?? DateTime.now();
    for (final p in await repo.load()) {
      if (p.investment.earns == null || p.quantity <= 0) continue;
      final value = await valueOf(p, now: at);
      if (value == null || value.gross <= 0) continue;
      final micros = roundedRatio(value.gross, 10000000000, p.quantity);
      if (micros == p.investment.priceMicros &&
          p.investment.priceSource == 'rendimento') {
        continue;
      }
      await repo.price(p.investment.id, micros, at, 'rendimento');
    }
  }

  /// The value on [now], from the series kept on the device (fetched when it
  /// is missing or older than half a day).
  static Future<FixedIncomeValue?> valueOf(InvestmentPosition p,
      {DateTime? now}) async {
    final y = p.investment.earns;
    if (y == null || p.operations.isEmpty) return null;
    final at = now ?? DateTime.now();
    final since = p.operations
        .map((o) => o.date.toLocal())
        .reduce((a, b) => a.isBefore(b) ? a : b);
    final source = CdiSource.instance();
    var series = await source.load(since, now: at, code: y.series);
    if (series == null) return null;
    if (y.index == 'ipca') {
      // Two months back: the IPCA of a month comes out in the next one.
      final monthly = await source
          .load(DateTime(since.year, since.month - 2, 1), now: at, code: 433);
      series = monthly == null ? null : ipcaSeries(series, monthly);
      if (series == null) return null;
    }
    final until = DateTime(at.year, at.month, at.day);
    return fixedIncomeValue(
        y,
        [
          for (final o in p.operations)
            if (!o.date.toLocal().isAfter(until.add(const Duration(days: 1)))) o
        ],
        series,
        at);
  }
}

/// The yield in a request of the assistant; a malformed one is refused.
FixedYield? assistantYield(Object? raw) {
  if (raw == null) return null;
  return FixedYield.decode(jsonEncode(raw)) ??
      (throw const FormatException('Rendimento inválido.'));
}
