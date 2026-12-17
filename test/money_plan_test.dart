import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexo/models/models.dart';
import 'package:nexo/services/contribution_plan.dart';
import 'package:nexo/services/mei_year.dart';
import 'package:nexo/services/monthly_room.dart';
import 'package:nexo/services/purchase_options.dart';
import 'package:nexo/sync/assistant_settings.dart';
import 'package:nexo/utils/finance_input.dart';

/// The planning rules shared with the connector: both read these files.
void main() {
  Map<String, dynamic> read(String name) =>
      jsonDecode(File('test/fixtures/$name.json').readAsStringSync())
          as Map<String, dynamic>;

  group('compare purchase', () {
    final data = read('purchase_cases');
    for (final c in data['cases'] as List) {
      test(c['name'] as String, () {
        final o = c['option'] as Map;
        final cost = PurchaseCost.of(
            data['price'] as int,
            PurchaseOption(o['kind'] as String,
                down: o['down'] as int? ?? 0,
                months: o['months'] as int? ?? 0,
                rate: (o['rate'] as num?)?.toDouble() ?? 0,
                sac: o['sac'] == true,
                total: o['total'] as int?,
                adminFee: (o['adminFee'] as num?)?.toDouble() ?? 0));
        expect({
          'upfront': cost.upfront,
          'first': cost.first,
          'last': cost.last,
          'total': cost.total,
          'months': cost.months
        }, c['expected']);
      });
    }
    test('impossible options say why', () {
      expect(() => PurchaseCost.of(100, const PurchaseOption('installments')),
          throwsFormatException);
      expect(
          () => PurchaseCost.of(
              100, const PurchaseOption('financing', months: 2, down: 100)),
          throwsFormatException);
    });
  });

  test('MEI ceiling by year and month of opening', () {
    for (final c in read('mei_cases')['cases'] as List) {
      final opened = c['opened'] as String?;
      expect(
          (MeiYear.ceilingOf(c['year'] as int,
                      opened: opened == null ? null : DateTime.parse(opened)) *
                  100)
              .round(),
          c['expected'],
          reason: '$c');
    }
  });

  group('contribution', () {
    for (final c in read('contribution_cases')['cases'] as List) {
      test(c['name'] as String, () {
        expect(
            ContributionPlan.split((c['current'] as Map).cast(),
                (c['targets'] as Map).cast(), c['amount'] as int),
            c['expected']);
      });
    }
    test('growth: no rate is only the sum, a rate compounds monthly', () {
      expect(ContributionPlan.future(100, 10, 0, 12), closeTo(220, .001));
      expect(ContributionPlan.future(1000, 0, 5, 12), closeTo(1050, .001));
    });
  });

  test('leftover: only open goals count, the rest is free', () {
    SavingsGoal goal(String id, {bool done = false}) => SavingsGoal(
        id: id,
        name: id,
        targetAmount: 100,
        currentAmount: 0,
        currency: 'BRL',
        colorValue: 0,
        isCompleted: done);
    final plan = LeftoverPlan.of(
        {'a': 50, 'b': 30, 'gone': 10}, [goal('a'), goal('b', done: true)]);
    expect(plan.shares, {'a': 50});
    expect(plan.free, 50);
    expect(LeftoverPlan.part(-10, 50), 0);
    expect(LeftoverPlan.monthsTo(500, 200), 3);
    expect(LeftoverPlan.monthsTo(500, 0), isNull);
  });

  test('an amount accepts a sum, and only a sum', () {
    expect(parseMoney('12,50+8'), 20.5);
    expect(parseMoney('3x19,90'), closeTo(59.7, .0001));
    expect(parseMoney('90/3'), 30);
    expect(parseMoney('1.234,56'), 1234.56);
    expect(parseMoney('10/0'), isNull);
    expect(parseMoney('abc'), isNull);
  });

  group('settings', () {
    test('account checks and the wanted portfolio are validated', () {
      Object? set(String key, Object? value) =>
          validateAssistantSetting(key, value);
      expect(set('allocationTargets', {'Renda fixa': 60, 'Ações': 40}),
          {'Renda fixa': 60, 'Ações': 40});
      expect(set('allocationTargets', <String, Object?>{}), isEmpty);
      expect(() => set('allocationTargets', {'Renda fixa': 60}),
          throwsA(anything));
      expect(
          () => set('allocationTargets', {'Imóveis': 100}), throwsA(anything));
      expect(set('accountChecks', {'a': '2026-12-15'}), {'a': '2026-12-15'});
      expect(() => set('accountChecks', {'a': 'ontem'}), throwsA(anything));
    });
  });
}
