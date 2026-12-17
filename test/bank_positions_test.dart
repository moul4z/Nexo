import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexo/investments/fixed_income.dart';
import 'package:nexo/investments/investment_models.dart';
import 'package:nexo/services/bank_positions.dart';

void main() {
  final day = DateTime(2026, 12, 15);
  InvestmentPosition held(Map<String, dynamic> n) {
    final units = n['quantity_micros'] as int, value = n['value_cents'] as int;
    final item = Investment(
        id: n['id'] as String,
        name: n['id'] as String,
        assetClass: 'Outros',
        ticker: n['ticker'] as String,
        institution: n['institution'] as String,
        priceMicros: units == 0 ? 0 : roundedRatio(value, 10000000000, units),
        priceAt: day);
    return InvestmentPosition(item, [
      if (units > 0)
        InvestmentOperation(
            id: 'o',
            investmentId: item.id,
            kind: 'opening',
            quantity: units,
            cents: value,
            date: day,
            createdAt: day)
    ]);
  }

  group('the portfolio against the banks, as the server does', () {
    final cases = (jsonDecode(
            File('test/fixtures/bank_positions_cases.json').readAsStringSync())
        as List);
    for (final c in cases.cast<Map<String, dynamic>>()) {
      test(c['name'] as String, () {
        final found = compareHoldings([
          for (final b in (c['bank'] as List).cast<Map<String, dynamic>>())
            BankPosition.fromJson(b)!
        ], [
          for (final n in (c['nexo'] as List).cast<Map<String, dynamic>>())
            held(n)
        ]);
        expect([
          for (final f in found)
            {
              'state':
                  f.state == HoldingState.onlyNexo ? 'only_nexo' : f.state.name,
              'positions': [for (final p in f.bank) p.id],
              'investment': f.nexo?.investment.id
            }
        ], c['checks']);
      });
    }
  });

  test('a row without its essentials is left out, never guessed', () {
    expect(BankPosition.fromJson({'position_id': 'x'}), isNull);
    expect(
        BankPosition.fromJson({
          'position_id': 'x',
          'gross_cents': 1,
          'type': 'FIXED_INCOME',
          'rate_index': 'cdi',
          'rate': 9000
        })!
            .earns,
        isNull);
  });

  group('bringing a position', () {
    final cdb = BankPosition(
        id: 'c',
        bank: 'Banco Fictício',
        type: 'FIXED_INCOME',
        name: 'CDB',
        grossCents: 101000,
        costCents: 100000,
        quantityMicros: 1000000,
        rateIndex: 'cdi',
        rate: 110,
        purchaseDate: DateTime(2026, 11, 3),
        pricedOn: day);
    Future<(Investment, InvestmentOperation)> bring(BankPosition b,
            {int? estimate}) =>
        bringPosition(b,
            investmentId: 'i',
            operationId: 'o',
            now: day,
            valueOf: (_) async => estimate == null
                ? null
                : FixedIncomeValue(
                    until: day,
                    gross: estimate,
                    incomeTax: 0,
                    iof: 0,
                    perDay: 0));

    test('keeps what was invested and when, if the estimate agrees', () async {
      final (item, op) = await bring(cdb, estimate: 101200);
      expect((op.kind, op.cents, op.date),
          ('opening', 100000, DateTime(2026, 11, 3)));
      expect(op.cashAccountId, isNull, reason: 'no account changes');
      expect(item.earns!.label, '110% do CDI');
      expect(InvestmentPosition(item, [op]).value, 101000);
    });

    test('starts from the value of the bank when it does not', () async {
      for (final estimate in [110000, null]) {
        final (item, op) = await bring(cdb, estimate: estimate);
        expect((op.cents, op.date), (101000, day));
        expect(InvestmentPosition(item, [op]).value, 101000);
      }
    });

    test('a stock keeps its units; without a cost, today\'s value', () async {
      final (item, op) = await bring(const BankPosition(
          id: 's',
          bank: 'Corretora Fictícia',
          type: 'EQUITY',
          subtype: 'REAL_ESTATE_FUND',
          name: 'FII',
          ticker: 'WXYZ11',
          quantityMicros: 4000000,
          grossCents: 4000));
      expect(
          (item.assetClass, item.ticker, item.earns), ('FIIs', 'WXYZ11', null));
      expect((op.quantity, op.cents), (4000000, 4000));
    });

    test('another currency is refused: it needs the rate of the day', () {
      expect(
          bring(const BankPosition(
              id: 'u',
              bank: 'B',
              type: 'EQUITY',
              name: 'X',
              currency: 'USD',
              grossCents: 100)),
          throwsFormatException);
    });
  });
}
