// Purchases, sales and income of the broker against the portfolio: the same
// case as the connector. Invented values.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexo/investments/investment_models.dart';
import 'package:nexo/services/bank_movements.dart';

void main() {
  final d = jsonDecode(
          File('test/fixtures/bank_movements_cases.json').readAsStringSync())
      as Map<String, dynamic>;
  List<Map<String, dynamic>> rows(String key) =>
      (d[key] as List).cast<Map<String, dynamic>>();
  final nexo = [
    for (final a in rows('assets'))
      InvestmentPosition(
          Investment(
              id: a['id'] as String,
              name: a['id'] as String,
              assetClass: 'Ações',
              ticker: a['ticker'] as String,
              institution: a['institution'] as String,
              priceMicros: 1000000,
              priceAt: DateTime(2026)),
          [
            for (final o in rows('operations'))
              if (o['investment_id'] == a['id'])
                InvestmentOperation(
                    id: o['id'] as String,
                    investmentId: a['id'] as String,
                    kind: o['kind'] as String,
                    quantity: o['quantity'] as int,
                    cents: o['cents'] as int,
                    date: DateTime.parse('${o['day']} 12:00'),
                    createdAt: DateTime.parse('${o['day']} 12:00'))
          ])
  ];

  test('what is missing, as the connector says', () {
    final trades = compareMovements(
        [for (final m in rows('movements')) BankMovement.fromJson(m)!], nexo);
    expect([
      for (final t in trades)
        {
          'state': t.state == TradeState.noAsset ? 'no_asset' : t.state.name,
          'ids': t.ids,
          'investment': t.investment?.investment.id,
          'quantity_micros': t.quantity,
          'net_cents': t.netCents,
          'notes': t.notes
        }
    ], d['expected']);
    expect(trades.first.title, 'Venda de 3 ABCD3');
    expect(trades[1].title, 'Provento de ABCD3');
  });

  test('a row without its essentials is left out; units read as typed', () {
    expect(BankMovement.fromJson({'movement_id': 'a', 'kind': 'buy'}), isNull);
    expect(
        BankMovement.fromJson(
            {'movement_id': 'a', 'kind': 'buy', 'net_cents': 1}),
        isNull);
    expect(BankTrade.units(100000000), '100');
    expect(BankTrade.units(1250000), '1,25');
  });
}
