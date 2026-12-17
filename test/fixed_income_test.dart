import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexo/investments/cdi_benchmark.dart';
import 'package:nexo/investments/fixed_income.dart';
import 'package:nexo/investments/investment_models.dart';

/// The same cases as tool/test_nexo_mcp.mjs: the app and the connector must
/// tell the same value.
void main() {
  final data = jsonDecode(
      File('test/fixtures/fixed_income_cases.json').readAsStringSync()) as Map;
  DateTime day(Object? iso) => DateTime.parse(iso as String);
  final rates = <DateTime, double>{};
  for (var d = day(data['first']);
      !d.isAfter(day(data['published']));
      d = DateTime(d.year, d.month, d.day + 1)) {
    if (d.weekday < 6) rates[d] = (data['dailyRate'] as num).toDouble();
  }
  final series = CdiSeries(rates, from: day(data['from']));

  final monthly = CdiSeries({
    for (final e in (data['ipca'] as Map).entries)
      day(e.key): (e.value as num).toDouble()
  }, from: day(data['from']));

  for (final c in data['cases'] as List) {
    test(c['name'] as String, () {
      final y = FixedYield.decode(jsonEncode(c['yield']))!;
      var i = 0;
      final v = fixedIncomeValue(
          y,
          [
            for (final o in c['operations'] as List)
              InvestmentOperation(
                  id: 'o${i++}',
                  investmentId: 'cdb',
                  kind: o[0] as String,
                  quantity: o[2] as int,
                  cents: o[3] as int,
                  date: day(o[1]).add(const Duration(hours: 12)),
                  createdAt: day(o[1]))
          ],
          y.index == 'ipca' ? ipcaSeries(series, monthly)! : series,
          day(data['today']))!;
      final e = c['expected'] as Map;
      expect([
        v.until,
        v.gross,
        v.incomeTax,
        v.iof,
        v.net,
        v.perDay
      ], [
        day(e['until']),
        e['gross'],
        e['incomeTax'],
        e['iof'],
        e['net'],
        e['perDay']
      ]);
      expect(FixedYield.decode(y.encode())!.encode(), y.encode());
    });
  }

  test('units follow the amount: one per real, then the value of the day', () {
    final value = FixedIncomeValue(
        until: DateTime(2026, 12, 15),
        gross: 110000,
        incomeTax: 2000,
        iof: 0,
        perDay: 50);
    int units(String kind, int cents, {int held = 1000000000}) =>
        fixedIncomeUnits(
            kind: kind,
            cents: cents,
            held: held,
            value: held == 0 ? null : value,
            priceMicros: 1100000);
    expect(units('buy', 50000, held: 0), 500000000);
    expect(units('buy', 11000), 100000000);
    // What reached the account is net: half of it takes half of the units.
    expect(units('sell', 54000), 500000000);
    expect(units('sell', 107900), 1000000000, reason: 'closes the position');
  });

  test('a yield that does not make sense is refused', () {
    for (final raw in [
      '{"index":"tr","rate":6}',
      '{"index":"cdi","rate":0}',
      '{"index":"cdi","rate":90,"tax_percent":120}',
      '{"index":"pre","rate":150}',
      'x'
    ]) {
      expect(FixedYield.decode(raw), isNull);
    }
    expect(assistantYield(null), isNull);
    expect(() => assistantYield({'index': 'tr', 'rate': 6}),
        throwsFormatException);
  });
}
