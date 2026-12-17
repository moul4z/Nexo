import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexo/models/models.dart';
import 'package:nexo/services/card_invoices.dart';
import 'package:nexo/services/transaction_metadata_service.dart';

/// The same file is read by tool/test_nexo_mcp.mjs: the app and the
/// connector must agree on every invoice.
void main() {
  final cases =
      (jsonDecode(File('test/fixtures/invoice_cases.json').readAsStringSync())
          as Map<String, dynamic>)['cases'] as List;
  int cents(double v) => (v * 100).round();
  for (final c in cases.cast<Map<String, dynamic>>()) {
    test(c['name'] as String, () {
      final txs = (c['transactions'] as List).cast<Map<String, dynamic>>();
      final out = CardInvoices.of(
          card: Account(
              id: 'card',
              name: 'Cartão',
              type: 'credit',
              balance: 0,
              currency: 'BRL',
              colorValue: 0,
              statementDay: c['closingDay'] as int,
              dueDay: c['dueDay'] as int),
          transactions: [
            for (final t in txs)
              AppTransaction(
                  id: t['id'] as String,
                  type: t['type'] as String,
                  amount: (t['amount'] as num).toDouble(),
                  description: '',
                  accountId: 'card',
                  categoryId: '',
                  date: DateTime.parse('${t['date']}T12:00:00'))
          ],
          metadata: {
            for (final t in txs)
              t['id'] as String: TransactionMetadata(
                  transactionId: t['id'] as String,
                  status: (t['status'] as String?) ?? 'paid',
                  excludeFromSpending: t['excludeFromSpending'] == true,
                  source: (t['source'] as String?) ?? 'manual')
          },
          payments: [
            for (final p in c['payments'] as List)
              {...p as Map<String, dynamic>, 'card_id': 'card'}
          ]);
      final want = c['expect'] as Map<String, dynamic>;
      expect([
        for (final i in out.invoices)
          [
            i.cycle.end.toIso8601String().substring(0, 10),
            cents(i.purchases),
            cents(i.due)
          ]
      ], want['invoices']);
      expect(cents(out.credit), want['credit']);
    });
  }
}
