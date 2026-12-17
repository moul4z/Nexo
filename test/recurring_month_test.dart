import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexo/models/models.dart';
import 'package:nexo/services/recurring_month.dart';

/// The same file is read by tool/test_nexo_mcp.mjs.
void main() {
  final data = jsonDecode(
          File('test/fixtures/recurring_month_cases.json').readAsStringSync())
      as Map<String, dynamic>;
  List<Map<String, dynamic>> rows(String key) =>
      (data[key] as List).cast<Map<String, dynamic>>();
  final accounts = {
    for (final a in rows('accounts'))
      a['id'] as String: Account(
          id: a['id'] as String,
          name: a['name'] as String,
          type: a['type'] as String,
          balance: 0,
          currency: 'BRL',
          colorValue: 0,
          statementDay: a['closingDay'] as int?,
          dueDay: a['dueDay'] as int?)
  };
  int cents(double v) => (v * 100).round();
  for (final c in rows('cases')) {
    test(c['name'] as String, () {
      final month = RecurringMonth.of(
          month: DateTime.parse('${c['month']}-01'),
          now: DateTime.parse('${data['today']}T15:00:00'),
          accountById: (id) => accounts[id],
          history: [
            for (final h in rows('history'))
              RecurringHistoryEntry(
                  id: h['id'] as String,
                  recurringId: h['recurringId'] as String,
                  action: h['action'] as String,
                  date: DateTime.parse(h['date'] as String),
                  amount: (h['amount'] as num).toDouble(),
                  currency: 'BRL')
          ],
          recurring: [
            for (final r in rows('recurring'))
              RecurringPayment(
                  id: r['id'] as String,
                  name: r['name'] as String,
                  accountId: r['accountId'] as String,
                  categoryId: '',
                  amount: (r['amount'] as num).toDouble(),
                  paymentType: r['type'] as String,
                  freqVal: 1,
                  freqUnit: 'months',
                  startDate: DateTime.parse(r['start'] as String),
                  nextDate: DateTime.parse(r['next'] as String),
                  paidPayments: r['paid'] as int? ?? 0,
                  foreign: r['foreign'] == null
                      ? null
                      : ForeignIncome.decode(jsonEncode(r['foreign'])),
                  nextOnly: r['nextOnly'] == null
                      ? null
                      : NextOnly.decode(jsonEncode(r['nextOnly'])),
                  iofPercent: (r['iofPercent'] as num?)?.toDouble())
          ]);
      String day(DateTime d) => d.toIso8601String().substring(0, 10);
      expect([
        for (final i in month.items)
          [
            i.recurring.name,
            day(i.date),
            day(i.cashOn!),
            cents(i.amount),
            i.state.name
          ]
      ], c['items']);
      expect(month.incoming.fold<int>(0, (s, i) => s + cents(i.amount)),
          c['income']);
      expect(month.outgoing.fold<int>(0, (s, i) => s + cents(i.amount)),
          c['expense']);
    });
  }
}
