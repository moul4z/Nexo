// "Onde economizar": the same case as the connector. Fictitious values.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexo/models/models.dart';
import 'package:nexo/models/transaction_metadata.dart';
import 'package:nexo/services/savings_finder.dart';

void main() {
  test('shared case with the connector', () {
    final data =
        jsonDecode(File('test/fixtures/savings_cases.json').readAsStringSync())
            as Map<String, dynamic>;
    List<Map<String, dynamic>> rows(String key) =>
        (data[key] as List).cast<Map<String, dynamic>>();
    final found = SavingsFinder.of(
        now: DateTime.parse(data['today'] as String)
            .add(const Duration(hours: 20)),
        recurring: rows('recurring').map(RecurringPayment.fromMap),
        transactions: rows('transactions').map(AppTransaction.fromMap),
        metadata: {
          for (final m in rows('metadata'))
            m['transaction_id'] as String: TransactionMetadata.fromMap(m)
        },
        toMain: (t) => t.amount,
        convert: (v, _) => v,
        currencyOf: (_) => 'BRL');
    expect({
      'fixed': [
        for (final f in found.fixed) [f.recurring.id, f.monthly, f.yearly]
      ],
      'fees': found.fees,
      'rising': [
        for (final r in found.rising) [r.categoryId, r.now, r.usual]
      ],
      'conversion': [
        for (final c in found.conversion) [c.recurring.id, c.monthly]
      ],
    }, data['expected']);
    expect(found.feesTotal, 7750);
    expect(found.risingTotal, 30000);
  });
}
