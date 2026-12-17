import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexo/database/database_platform.dart';
import 'package:nexo/database/db_helper.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexo/investments/cdi_benchmark.dart';
import 'package:nexo/investments/fixed_income.dart';
import 'package:nexo/investments/investment_models.dart';
import 'package:nexo/investments/investment_repository.dart';
import 'package:nexo/models/models.dart';
import 'package:nexo/models/transaction_metadata.dart';
import 'package:nexo/providers/app_provider.dart';
import 'package:nexo/services/budget_insights.dart';
import 'package:nexo/services/envelopes.dart';
import 'package:nexo/services/finance_rules.dart';
import 'package:nexo/services/import_rules_service.dart';
import 'package:nexo/sync/assistant_commands.dart';
import 'package:nexo/sync/ledger_capture.dart';
import 'package:nexo/sync/ledger_sync.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

/// Server queue stand-in (claim in order, finish once, undo data kept).
class _Queue implements AssistantRemote {
  final pending = <AssistantCommand>[];
  final finished = <String, (String, Map<String, Object?>)>{};
  final undone = <String>[];

  void add(String id, String kind, Map<String, dynamic> args) =>
      pending.add(AssistantCommand(id, kind, args,
          createdAt: DateTime.utc(2026, 10, 29, 12)));

  @override
  Future<AssistantCommand?> claim(String datasetId, String deviceId) async =>
      pending.isEmpty ? null : pending.removeAt(0);

  @override
  Future<void> finish(
          String id, String status, Map<String, Object?> result) async =>
      finished[id] = (status, result);

  @override
  Future<void> report(String datasetId, String deviceId, String version,
      List<String> kinds, Map<String, Object?> settings) async {}

  @override
  Future<void> markUndone(String id, String by) async => undone.add(id);

  @override
  Future<List<AssistantHistoryItem>> history(String datasetId,
          {int limit = 50}) async =>
      const [];

  @override
  Future<Map<String, Object?>?> undoData(String id) async {
    // As the server keeps it: JSON, then read back.
    final undo = finished[id]?.$2['undo'];
    return undo == null
        ? null
        : (jsonDecode(jsonEncode(undo)) as Map).cast<String, Object?>();
  }
}

// Synthetic ledgers only, in temporary folders.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late _Queue queue;
  late AppProvider app;
  late AssistantCommands assistant;
  var n = 0;

  Future<double> balance(String id) async =>
      (await DBHelper.getAccounts()).firstWhere((a) => a.id == id).balance;

  /// As on a synced device: every operation is journaled (needed to undo).
  Future<void> capture() async =>
      LedgerCapture.install(await DBHelper.database);

  Future<(String, Map<String, Object?>)> send(
      String kind, Map<String, dynamic> args,
      {String? id}) async {
    final cid = id ?? 'req-${n++}';
    queue.add(cid, kind, args);
    await assistant.run(datasetId: 'd', deviceId: 'device');
    return queue.finished[cid]!;
  }

  /// Undo through the queue, with the data as it comes back from JSON.
  Future<(String, Map<String, Object?>)> undo(String requestId) async =>
      send('request.undo', {
        'request_id': requestId,
        'undo': await queue.undoData(requestId),
      });

  Future<TransactionMetadata> metaOf(String id) async =>
      TransactionMetadata.fromMap((await (await DBHelper.database).query(
              'transaction_metadata',
              where: 'transaction_id = ?',
              whereArgs: [id]))
          .single);

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('home_widget'), (call) async => true);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    root = await Directory.systemTemp.createTemp('nexo-parity-');
    await DBHelper.close();
    await DatabasePlatform.initialize(testDirectory: p.join(root.path, 'db'));
    app = AppProvider()..settings.budgetAlertsEnabled = false;
    app.categories = await DBHelper.getCategories();
    await app.addAccount(Account(
        id: 'bank',
        name: 'Conta fictícia',
        type: 'bank',
        balance: 1000,
        currency: 'BRL',
        colorValue: 0));
    await app.addAccount(Account(
        id: 'nu',
        name: 'Cartão fictício',
        type: 'credit',
        balance: 0,
        currency: 'BRL',
        colorValue: 0,
        statementDay: 19,
        dueDay: 26,
        creditLimit: 650));
    queue = _Queue();
    assistant = AssistantCommands(queue, app);
    n = 0;
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    await DBHelper.close();
    try {
      await root.delete(recursive: true);
    } catch (_) {}
  });

  AppTransaction expense(String id, double amount,
          {String account = 'bank',
          String category = 'food_exp',
          DateTime? date}) =>
      AppTransaction(
          id: id,
          type: 'expense',
          amount: amount,
          description: id,
          accountId: account,
          categoryId: category,
          date: date ?? DateTime(2026, 10, 15, 12),
          currency: 'BRL');

  test('Classificar and Ajustar (por tipo de gasto), then undone', () async {
    await capture();
    await app.seedSharedSettings(); // what a synced device does first
    final (refused, why) = await send('category.envelope', {
      'assignments': [
        {'id': 'food_exp', 'envelope': 'fixed'},
        {'id': 'salary', 'envelope': 'fixed'},
      ]
    });
    expect(refused, 'rejected');
    expect(why['reason'], contains('receita'));
    expect(
        app.categories.firstWhere((c) => c.id == 'food_exp').envelope, isNull,
        reason: 'nothing applied when one item is refused');

    final (done, _) = await send(
        'category.envelope',
        {
          'assignments': [
            {'id': 'food_exp', 'envelope': 'fixed'},
            {'id': 'entertainment', 'envelope': 'pleasures'},
          ]
        },
        id: 'classify');
    expect(done, 'done');
    expect(
        app.categories.firstWhere((c) => c.id == 'food_exp').envelope, 'fixed');

    const shares = {
      'fixed': 50,
      'comfort': 10,
      'goals': 10,
      'pleasures': 10,
      'knowledge': 5,
      'freedom': 15
    };
    final (set, result) = await send(
        'settings.set',
        {
          'values': {'referenceIncome': 1800, 'envelopeShares': shares}
        },
        id: 'targets');
    expect(set, 'done');
    expect(result['shared'], ['referenceIncome', 'envelopeShares']);
    expect(app.settings.referenceIncome, 1800);
    expect(app.settings.envelopeShares, shares);
    expect((await DBHelper.getSharedSettings()).keys,
        containsAll(['referenceIncome', 'envelopeShares']));

    final (bad, badWhy) = await send('settings.set', {
      'values': {
        'envelopeShares': {...shares, 'fixed': 60}
      }
    });
    expect(bad, 'rejected');
    expect(badWhy['reason'], contains('110%'));

    expect((await undo('targets')).$1, 'done');
    expect(app.settings.referenceIncome, 0, reason: 'back to the default');
    expect(app.settings.envelopeShares, defaultEnvelopeShares);
    expect(queue.undone, ['targets']);
    expect((await undo('classify')).$1, 'done');
    expect(
        app.categories.firstWhere((c) => c.id == 'food_exp').envelope, isNull);
    final (again, againWhy) = await undo('classify');
    expect(again, 'rejected', reason: 'undone once');
    expect(againWhy['reason'], contains('mudou'));
  });

  test('undo works on rows recorded before a column existed', () async {
    await capture();
    // Devices synced before schema 26 recorded categories without
    // `envelope`; found on a copy of a real ledger.
    final db = await DBHelper.database;
    final state = await db.query('sync_entity_state',
        where: 'table_name = ? AND row_key = ?',
        whereArgs: ['categories', 'food_exp']);
    final old = (jsonDecode(state.single['value_json'] as String) as Map)
      ..remove('envelope');
    await db.update('sync_entity_state', {'value_json': jsonEncode(old)},
        where: 'table_name = ? AND row_key = ?',
        whereArgs: ['categories', 'food_exp']);
    await send(
        'category.envelope',
        {
          'assignments': [
            {'id': 'food_exp', 'envelope': 'fixed'}
          ]
        },
        id: 'stale');
    expect((await undo('stale')).$1, 'done');
    expect(
        app.categories.firstWhere((c) => c.id == 'food_exp').envelope, isNull);
  });

  test('full edit of an entry: pending to paid moves the balance once',
      () async {
    await capture();
    await app.addTransaction(expense('light', 150, category: 'bills'),
        metadata: TransactionMetadata(
            transactionId: 'light',
            status: 'pending',
            dueDate: DateTime(2026, 11, 5)));
    expect(await balance('bank'), 1000, reason: 'pending is not paid');
    final (status, _) = await send(
        'transaction.edit',
        {
          'id': 'light',
          'status': 'paid',
          'subcategory': 'Energia',
          'due_date': null,
        },
        id: 'paid');
    expect(status, 'done');
    expect(await balance('bank'), 850);
    final m = await metaOf('light');
    expect([m.status, m.subcategory, m.dueDate], ['paid', 'Energia', null]);

    expect((await undo('paid')).$1, 'done');
    expect(await balance('bank'), 1000);
    expect((await metaOf('light')).status, 'pending');

    final (wrong, why) =
        await send('transaction.edit', {'id': 'light', 'type': 'income'});
    expect(wrong, 'rejected');
    expect(why['reason'], contains('despesa'));

    // "É a renda do mês?": a manual income counts as the recurring salary.
    await app.addRecurring(RecurringPayment(
        id: 'sal',
        name: 'Salário',
        accountId: 'bank',
        categoryId: 'salary',
        amount: 1800,
        paymentType: 'income',
        freqVal: 1,
        freqUnit: 'months',
        startDate: DateTime(2026, 11, 5),
        nextDate: DateTime(2026, 11, 5)));
    await app.addTransaction(AppTransaction(
        id: 'pix',
        type: 'income',
        amount: 1800,
        description: 'Pix do trabalho',
        accountId: 'bank',
        categoryId: 'salary',
        date: DateTime(2026, 10, 5, 12),
        currency: 'BRL'));
    await send('transaction.edit', {'id': 'pix', 'recurring_income_id': 'sal'});
    expect((await metaOf('pix')).source, 'recurring:sal');
    expect(await balance('bank'), 2800, reason: 'only metadata changed');
  });

  test('batch: recategorize, neutral adjustment, delete; transfers stay out',
      () async {
    await capture();
    for (final (id, v, c) in [
      ('a', 10.0, 'food_exp'),
      ('b', 20.0, 'food_exp'),
      ('c', 30.0, 'shopping')
    ]) {
      await app.addTransaction(expense(id, v, category: c));
    }
    await app.addTransfer(fromId: 'bank', toId: 'nu', fromAmount: 100);
    expect(await balance('bank'), 840);

    final (s1, r1) = await send('transaction.bulk_update', {
      'ids': ['a', 'b'],
      'category_id': 'shopping',
      'subcategory': 'Feira',
      'expense_class': 'extraordinary',
    });
    expect([s1, r1['count']], ['done', 2]);
    expect(app.transactions.where((t) => t.categoryId == 'shopping'),
        hasLength(3));
    expect((await metaOf('a')).expenseClass, 'extraordinary');
    expect(await balance('bank'), 840, reason: 'classification only');

    final transfer = app.transactions
        .firstWhere((t) => t.description == 'Transferência enviada');
    final (s2, r2) = await send('transaction.bulk_update', {
      'ids': ['a', transfer.id],
      'category_id': 'food_exp'
    });
    expect(s2, 'rejected');
    expect(r2['reason'], contains('Transferências'));
    expect(
        app.transactions.firstWhere((t) => t.id == 'a').categoryId, 'shopping',
        reason: 'all or nothing');

    // An old balance fix recorded as income becomes a neutral adjustment.
    await app.addTransaction(AppTransaction(
        id: 'fix',
        type: 'income',
        amount: 67.26,
        description: 'Ajuste',
        accountId: 'bank',
        categoryId: 'gift',
        date: DateTime(2026, 10, 8, 12),
        currency: 'BRL'));
    final before = await balance('bank');
    expect(
        (await send('transaction.neutralize', {
          'ids': ['fix']
        }))
            .$1,
        'done');
    expect(await balance('bank'), before, reason: 'the balance stays');
    final fixMeta = await metaOf('fix');
    expect(fixMeta.source, 'opening_balance');
    expect(
        FinanceRules.isNeutral(
            app.transactions.firstWhere((t) => t.id == 'fix'), fixMeta),
        isTrue,
        reason: 'no longer income');

    final (s3, r3) = await send(
        'transaction.bulk_delete',
        {
          'ids': ['a', 'c']
        },
        id: 'wipe');
    expect([s3, r3['count']], ['done', 2]);
    expect(await balance('bank'), closeTo(before + 40, 1e-9));
    expect((await undo('wipe')).$1, 'done');
    expect(await balance('bank'), closeTo(before, 1e-9));
    expect(app.transactions.map((t) => t.id), containsAll(['a', 'c']));
    expect((await metaOf('a')).expenseClass, 'extraordinary',
        reason: 'metadata comes back too');
  });

  test('create like the form: pending with due date, installments, once',
      () async {
    final water = {
      'type': 'expense',
      'amount_cents': 9000,
      'description': 'Água',
      'account_id': 'bank',
      'category_id': 'bills',
      'date': '2026-10-29',
      'note': '',
      'status': 'pending',
      'due_date': '2026-11-10',
      'subcategory': 'Água',
    };
    final (s1, r1) = await send('transaction.create', water, id: 'water');
    expect(s1, 'done');
    expect(await balance('bank'), 1000, reason: 'pending does not leave');
    final m = await metaOf(r1['transaction_id'] as String);
    expect([m.status, m.subcategory, m.dueDate, m.source],
        ['pending', 'Água', DateTime(2026, 11, 10, 12), 'assistant']);
    // The same request offered again (lost answer) records nothing new.
    queue.add('water', 'transaction.create', water);
    await assistant.run(datasetId: 'd', deviceId: 'device');
    expect(
        app.transactions.where((t) => t.description == 'Água'), hasLength(1));

    final (s2, r2) = await send('transaction.create', {
      'type': 'expense',
      'amount_cents': 120000,
      'description': 'Notebook',
      'account_id': 'nu',
      'category_id': 'shopping',
      'date': '2026-10-29',
      'installments': 10,
    });
    expect([s2, r2['message']], ['done', 'Lançado em 10 parcelas.']);
    expect(app.transactions.where((t) => t.description == 'Notebook'),
        hasLength(10));
    expect(await balance('nu'), closeTo(-1200, 1e-9));
    final (s3, _) = await send('transaction.create', {
      'type': 'income',
      'amount_cents': 100,
      'description': 'x',
      'account_id': 'bank',
      'category_id': 'food_exp',
      'date': '2026-10-29',
    });
    expect(s3, 'rejected');
  });

  test('split into installments keeps the total, on the bank and the card',
      () async {
    await capture();
    await app.addTransaction(expense('tv', 1000));
    final (s1, _) = await send(
        'transaction.split', {'id': 'tv', 'installments': 3},
        id: 'split');
    expect(s1, 'done');
    final parts = (await DBHelper.getTransactions())
        .where((t) => t.id.startsWith('tv'))
        .toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    expect(parts.map((t) => t.amount), [333.34, 333.33, 333.33]);
    expect(parts[2].date, DateTime(2026, 12, 15));
    expect((await metaOf('tv:installment:2')).status, 'pending');
    expect(await balance('bank'), closeTo(666.66, 1e-9),
        reason: 'only the first installment left the bank');

    await app.addTransaction(expense('phone', 100, account: 'nu'));
    await send('transaction.split', {'id': 'phone', 'installments': 3});
    expect(await balance('nu'), closeTo(-100, 1e-9),
        reason: 'on the card the debt stays the same');
    expect((await metaOf('phone:installment:3')).status, 'paid');
    final (again, why) =
        await send('transaction.split', {'id': 'phone', 'installments': 2});
    expect(again, 'rejected');
    expect(why['reason'], contains('parcela'));

    expect((await undo('split')).$1, 'done');
    expect(await balance('bank'), closeTo(0, 1e-9));
    expect(app.transactions.where((t) => t.id.startsWith('tv:')), isEmpty);
    expect(app.transactions.firstWhere((t) => t.id == 'tv').amount, 1000);
  });

  test('merge categories moves entries, recurring and budget; undone',
      () async {
    await capture();
    await app.addTransaction(expense('course', 200, category: 'education'));
    await app.addRecurring(RecurringPayment(
        id: 'school',
        name: 'Escola',
        accountId: 'bank',
        categoryId: 'education',
        amount: 300,
        freqVal: 1,
        freqUnit: 'months',
        startDate: DateTime(2026, 11, 10),
        nextDate: DateTime(2026, 11, 10)));
    await app.addBudget(Budget(
        id: 'b-edu',
        categoryId: 'education',
        amount: 500,
        period: 'monthly',
        createdAt: DateTime(2026, 9, 1)));
    final (status, result) = await send(
        'category.merge', {'from_id': 'education', 'into_id': 'other_exp'},
        id: 'merge');
    expect(status, 'done');
    expect(result['message'], contains('1 lançamento'));
    expect(app.categories.any((c) => c.id == 'education'), isFalse);
    expect(app.transactions.single.categoryId, 'other_exp');
    expect(app.recurring.single.categoryId, 'other_exp');
    expect(app.budgets.single.categoryId, 'other_exp');
    expect(await balance('bank'), 800, reason: 'no money moved');

    expect((await undo('merge')).$1, 'done');
    expect(app.categories.any((c) => c.id == 'education'), isTrue);
    expect(app.transactions.single.categoryId, 'education');
    expect(app.recurring.single.categoryId, 'education');
    expect(app.budgets.single.categoryId, 'education');

    final (wrong, _) = await send(
        'category.merge', {'from_id': 'education', 'into_id': 'salary'});
    expect(wrong, 'rejected');
  });

  test('budget in full or proportional in the month it starts', () async {
    final now = DateTime.now();
    final (s1, r1) = await send('budget.save', {
      'category_id': 'food_exp',
      'amount_cents': 40000,
      'period': 'monthly'
    });
    expect(s1, 'done');
    final b = app.budgets.single;
    expect(r1['limit_now'], closeTo(budgetWindow(b, now).limit, .001),
        reason: 'a new budget counts from today, as in the screen');
    await send('budget.save', {
      'id': b.id,
      'category_id': 'food_exp',
      'amount_cents': 40000,
      'full_period': true
    });
    expect(app.budgetLimit(app.budgets.single), 400);
    expect(app.budgets.single.createdAt, DateTime(now.year, now.month));
    await send('budget.save', {
      'id': b.id,
      'category_id': 'food_exp',
      'amount_cents': 40000,
      'full_period': false
    });
    expect(app.budgets.single.createdAt.day, now.day);
    await app.updateSetting('weekStart', 'sunday');
    await send('budget.save', {
      'category_id': 'shopping',
      'amount_cents': 10000,
      'period': 'weekly',
      'full_period': true
    });
    final weekly = app.budgets.firstWhere((x) => x.categoryId == 'shopping');
    expect(weekly.createdAt.weekday, DateTime.sunday);
    expect(app.budgetLimit(weekly), 100);
    final (wrong, _) = await send(
        'budget.save', {'category_id': 'salary', 'amount_cents': 100});
    expect(wrong, 'rejected');
  });

  test('card details: payment account, minimum, limit; refused on a bank',
      () async {
    final (s1, _) = await send('account.edit', {
      'id': 'nu',
      'linked_account_id': 'bank',
      'min_payment_cents': 6500,
      'reminder_enabled': false,
      'credit_limit_cents': 80000,
    });
    expect(s1, 'done');
    final nu = app.accountById('nu')!;
    expect([nu.linkedAccountId, nu.minPaymentAmount, nu.creditLimit],
        ['bank', 65, 800]);
    expect([nu.statementDay, nu.dueDay], [19, 26], reason: 'kept');
    await send('account.edit', {'id': 'nu', 'interest_monthly_percent': 9.5});
    expect(app.accountById('nu')!.interestMonthlyPercent, 9.5);
    await send('account.edit', {'id': 'nu', 'credit_limit_cents': null});
    expect(app.accountById('nu')!.creditLimit, isNull);
    expect(app.accountById('nu')!.interestMonthlyPercent, 9.5,
        reason: 'what is not sent is kept');
    expect(
        (await send(
                'account.edit', {'id': 'bank', 'interest_monthly_percent': 3}))
            .$1,
        'rejected');
    expect((await send('account.edit', {'id': 'bank', 'due_day': 10})).$1,
        'rejected');
    expect(
        (await send('account.edit', {'id': 'nu', 'linked_account_id': 'nu'}))
            .$1,
        'rejected');
    expect(await balance('bank'), 1000, reason: 'details never move money');
  });

  test('goal only on paper: no account moves; completion; undone', () async {
    await capture();
    await app.addSavingsGoal(SavingsGoal(
        id: 'trip',
        name: 'Viagem',
        targetAmount: 1000,
        currency: 'BRL',
        colorValue: 0));
    await app.contributeToGoal(
        goalId: 'trip', fromAccountId: 'bank', amount: 300);
    expect(await balance('bank'), 700);
    final (s1, _) = await send('goal.adjust',
        {'goal_id': 'trip', 'amount_cents': 10000, 'direction': 'withdraw'},
        id: 'paper');
    expect(s1, 'done');
    expect(app.savingsGoals.single.currentAmount, 200);
    expect(await balance('bank'), 700, reason: 'the reserve was bookkeeping');
    expect(app.savingsContributions.where((c) => c.accountId.isEmpty),
        hasLength(1));
    expect(
        (await send('goal.adjust', {
          'goal_id': 'trip',
          'amount_cents': 90000,
          'direction': 'withdraw'
        }))
            .$1,
        'rejected');
    await send('goal.edit', {'id': 'trip', 'completed': true});
    expect(app.savingsGoals.single.isCompleted, isTrue);
    await send('goal.edit', {'id': 'trip', 'completed': false});
    expect(app.savingsGoals.single.isCompleted, isFalse);
    expect((await undo('paper')).$1, 'done');
    expect(app.savingsGoals.single.currentAmount, 300);
  });

  test('recurring details: frequency, end, kind, notes', () async {
    await app.addRecurring(RecurringPayment(
        id: 'net',
        name: 'Internet',
        accountId: 'bank',
        categoryId: 'bills',
        amount: 99.9,
        freqVal: 1,
        freqUnit: 'months',
        startDate: DateTime(2026, 11, 10),
        nextDate: DateTime(2026, 11, 10),
        endDate: DateTime(2027, 11, 10)));
    final (s1, _) = await send('recurring.edit', {
      'id': 'net',
      'freq_unit': 'years',
      'end_date': null,
      'notes': 'plano anual',
      'amount_cents': 109900,
    });
    expect(s1, 'done');
    final r = app.recurring.single;
    expect([r.freqUnit, r.endDate, r.notes, r.amount],
        ['years', null, 'plano anual', 1099]);
    // The IOF of a purchase abroad: set, kept by another change, taken out.
    expect((await send('recurring.edit', {'id': 'net', 'iof_percent': 3.5})).$1,
        'done');
    expect(
        (await send('recurring.edit', {'id': 'net', 'notes': 'em dólar'})).$1,
        'done');
    expect(app.recurring.single.iofPercent, 3.5);
    expect(app.recurring.single.forecastAmount, 1137.47);
    expect(
        (await send('recurring.edit', {'id': 'net', 'iof_percent': null})).$1,
        'done');
    expect(app.recurring.single.iofPercent, isNull);
    expect(
        (await send('recurring.edit', {'id': 'net', 'kind': 'installment'})).$1,
        'rejected',
        reason: 'an installment plan needs an end');
  });

  test('a pay in dollars: the fee that changes and only the next one',
      () async {
    final income = app.categories.firstWhere((c) => c.type == 'income').id;
    final foreign = {
      'currency': 'USD',
      'amount': 1000,
      'rate': 5,
      'fee': 0.2,
      'fee_kind': 'percent',
      'then_fee': 0.6,
      'then_at': 1
    };
    await app.addRecurring(RecurringPayment(
        id: 'pay',
        name: 'Contrato',
        paymentType: 'income',
        accountId: 'bank',
        categoryId: income,
        amount: 100,
        freqVal: 1,
        freqUnit: 'months',
        startDate: DateTime(2026, 10, 5),
        nextDate: DateTime(2026, 10, 5)));
    expect((await send('recurring.edit', {'id': 'pay', 'foreign': foreign})).$1,
        'done');
    expect(app.recurring.single.amount, 4990);
    expect(
        (await send('recurring.edit', {
          'id': 'pay',
          'next_only': {'date': '2026-10-07', 'amount_cents': 480000}
        }))
            .$1,
        'done');
    var r = app.recurring.single;
    expect([r.nextActionDate, r.nextActionAmount, r.nextDate, r.amount],
        [DateTime(2026, 10, 7), 4800, DateTime(2026, 10, 5), 4990]);
    final before = await balance('bank');
    await app.markRecurringPaid(r);
    expect(await balance('bank'), before + 4800);
    r = app.recurring.single;
    expect(
        [r.nextOnly, r.nextDate, r.amount], [null, DateTime(2026, 11, 5), 4970],
        reason: 'back to the rule, with the fee of the second receipt');
    expect((await send('recurring.edit', {'id': 'pay', 'foreign': null})).$1,
        'done');
    expect(app.recurring.single.foreign, isNull);
    expect(app.recurring.single.amount, 4970);
  });

  test('fixed income: only the amount, the value follows the rate', () async {
    CdiSource.instance = () => CdiSource(
        clientFactory: () => MockClient((_) async => http.Response(
            '[{"data":"01/10/2026","valor":"0.05"},{"data":"02/10/2026","valor":"0.05"}]',
            200)));
    addTearDown(() => CdiSource.instance = CdiSource.new);
    final (s1, r1) = await send('investment.add', {
      'name': 'CDB de teste',
      'asset_class': 'Renda fixa',
      'quantity_micros': 1000000000,
      'cents': 100000,
      'date': '2026-10-01',
      'yield': {'index': 'cdi', 'rate': 100},
    });
    expect(s1, 'done');
    final id = r1['investment_id'] as String;
    final repo = InvestmentRepository();
    await FixedIncomeRefresh.run(repository: repo);
    var p = (await repo.load()).firstWhere((p) => p.investment.id == id);
    expect([p.value, p.investment.priceSource], [100100, 'rendimento']);
    final (s2, _) = await send('investment.operation', {
      'investment_id': id,
      'kind': 'buy',
      'cents': 50000,
      'date': '2026-10-01',
      'created_at': '2026-10-01T15:00:00.000Z',
    });
    expect(s2, 'done');
    p = (await repo.load()).firstWhere((p) => p.investment.id == id);
    expect(p.quantity, 1500000000, reason: 'same day, same value of the unit');
    expect(
        (await send('investment.edit', {'id': id, 'yield': null})).$1, 'done');
    p = (await repo.load()).firstWhere((p) => p.investment.id == id);
    expect([p.investment.earns, p.investment.priceSource], [null, 'manual']);
  });

  test('schemas 32 and 33 only add columns, and the new ones sync', () async {
    final db = await DBHelper.database;
    for (final (table, column) in [
      ('recurring_payments', 'foreign_json'),
      ('recurring_payments', 'override_json'),
      ('investments', 'yield_json'),
      ('wishlist', 'research_json')
    ]) {
      final names = (await db.rawQuery('PRAGMA table_info($table)'))
          .map((c) => c['name']);
      expect(names.where((n) => n == column).length, 1);
    }
    await DBHelper.schema32(db); // a second run changes nothing
    await DBHelper.schema33(db);
  });

  test('loans, money lent, people and category rules', () async {
    final (s1, r1) = await send('loan.add', {
      'name': 'Notebook',
      'principal_cents': 100000,
      'start_date': '2026-11-01',
      'end_date': '2027-11-01',
      'transfer_account_id': 'bank',
      'account_id': 'bank',
    });
    expect(s1, 'done');
    expect(await balance('bank'), 2000, reason: 'the loan money arrived');
    final loanId = r1['loan_id'] as String;
    await send('loan.edit', {'id': loanId, 'name': 'Notebook novo'});
    expect(app.loans.single.name, 'Notebook novo');
    await send('loan.pay', {'id': loanId, 'amount_cents': 10000});
    expect(await balance('bank'), 1900);
    await send('loan.unpay', {'payment_id': app.loanPayments.single.id});
    expect(await balance('bank'), 2000);
    await send('loan.delete', {'id': loanId});
    expect(app.loans, isEmpty);
    expect(await balance('bank'), 1000);

    await send('lended.add', {
      'person': 'Pessoa fictícia',
      'type': 'lent',
      'amount_cents': 5000,
      'account_id': 'bank',
      'date': '2026-10-20',
    });
    final lent = app.lended.single;
    await send('lended.edit', {'id': lent.id, 'amount_cents': 6000});
    expect(await balance('bank'), 940);
    expect((await send('person.delete', {'id': lent.personId})).$1, 'rejected',
        reason: 'money still open with this person');
    await send('person.edit', {'id': lent.personId, 'name': 'Outro nome'});
    expect(app.lendedPeople.single.name, 'Outro nome');
    await send('lended.delete', {'id': lent.id});
    expect(await balance('bank'), 1000);
    await send('person.delete', {'id': lent.personId});
    expect(app.lendedPeople, isEmpty);

    final (s2, r2) = await send('rule.save',
        {'pattern': 'IFOOD', 'type': 'expense', 'category_id': 'food_exp'});
    expect(s2, 'done');
    expect((await ImportRulesService.load()).single.pattern, 'IFOOD');
    await send('rule.delete', {'id': r2['rule_id']});
    expect(await ImportRulesService.load(), isEmpty);
  });

  test('a recurring bill from the bank, and an occurrence already entered',
      () async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    for (final id in ['stream', 'gym']) {
      await app.addRecurring(RecurringPayment(
          id: id,
          name: id == 'stream' ? 'Streaming Exemplo' : 'Academia Exemplo',
          accountId: id == 'stream' ? 'nu' : 'bank',
          categoryId: 'food_exp',
          amount: id == 'stream' ? 39.90 : 119,
          freqVal: 1,
          freqUnit: 'months',
          startDate: today,
          nextDate: today));
    }
    await (await DBHelper.database).insert('notification_suggestions', {
      'id': 'pluggy:m',
      'app_id': 'pluggy',
      'amount_cents': 3990,
      'description': 'STREAMING EXEMPLO',
      'kind': 'expense',
      'medium': 'credit',
      'occurred_at': today.add(const Duration(hours: 9)).millisecondsSinceEpoch,
      'status': 'pending',
      'direction': 'out',
      'nexo_account_id': 'nu',
    });
    final due = today.toIso8601String().substring(0, 10);
    // Another occurrence than the one the assistant saw: refused.
    final (stale, why) = await send('suggestion.recurring', {
      'id': 'pluggy:m',
      'recurring_id': 'stream',
      'expected_date': '2020-01-01'
    });
    expect(stale, 'rejected');
    expect('$why', contains('mudou'));
    final (s1, r1) = await send('suggestion.recurring',
        {'id': 'pluggy:m', 'recurring_id': 'stream', 'expected_date': due});
    expect(s1, 'done');
    expect(r1['transaction_id'], startsWith('recurring:stream:'));
    expect(app.transactions, hasLength(1));
    expect(app.recurring.singleWhere((r) => r.id == 'stream').nextDate,
        isNot(today));
    // Repeated: the suggestion is already confirmed, nothing new.
    final (s2, r2) = await send('suggestion.recurring',
        {'id': 'pluggy:m', 'recurring_id': 'stream', 'expected_date': due});
    expect(s2, 'done');
    expect(r2['message'], contains('Já estava'));
    expect(app.transactions, hasLength(1));

    await app.addTransaction(expense('gym-typed', 119, date: today));
    final (s3, _) = await send('recurring.link',
        {'id': 'gym', 'transaction_id': 'gym-typed', 'expected_date': due});
    expect(s3, 'done');
    expect(app.transactions, hasLength(2), reason: 'nothing entered again');
    expect(
        app.recurring.singleWhere((r) => r.id == 'gym').nextDate, isNot(today));
  });

  test('rules: transfer, internal and "register by itself"', () async {
    final (s1, r1) = await send('rule.save', {
      'pattern': 'Casa de Apostas Exemplo',
      'type': 'transfer',
      'category_id': '',
      'subcategory': '',
      'target_account_id': 'bank',
      'auto': true,
    });
    expect(s1, 'done');
    expect(r1['message'], contains('sozinho'));
    var rule = (await ImportRulesService.load()).single;
    expect([rule.type, rule.auto, rule.targetAccountId, rule.categoryId],
        ['transfer', true, 'bank', '']);

    // Changing it keeps the id: one rule, now a plain question.
    await send('rule.save', {
      'id': rule.id,
      'pattern': 'Casa de Apostas Exemplo',
      'type': 'internal',
      'category_id': '',
    });
    rule = (await ImportRulesService.load()).single;
    expect([rule.type, rule.auto, rule.targetAccountId],
        ['internal', false, null]);
    await send('rule.delete', {'id': rule.id});

    // Refused with what is missing, and nothing is saved.
    final (s2, r2) = await send(
        'rule.save', {'pattern': 'Corretora Exemplo', 'type': 'transfer'});
    expect(s2, 'rejected');
    expect('$r2', contains('conta'));
    final (s3, r3) = await send('rule.save', {
      'pattern': 'ab',
      'type': 'expense',
      'category_id': 'food_exp',
      'auto': true
    });
    expect(s3, 'rejected');
    expect('$r3', contains('3 letras'));
    expect(await ImportRulesService.load(), isEmpty);
  });

  test('investments: archive only when closed, remove and link operations',
      () async {
    await send(
        'investment.add',
        {
          'name': 'CDB fictício',
          'asset_class': 'Renda fixa',
          'quantity_micros': 1000000,
          'cents': 20000,
          'date': '2026-10-01',
          'cash_account_id': 'bank',
        },
        id: 'inv');
    expect(await balance('bank'), 800);
    expect((await send('investment.archive', {'id': 'assistant-inv:inv'})).$1,
        'rejected',
        reason: 'the position is still open');
    await send('investment.unrecord', {'operation_id': 'assistant-invop:inv'});
    expect(await balance('bank'), 1000, reason: 'the cash came back');
    final (s1, _) = await send(
        'investment.archive', {'id': 'assistant-inv:inv', 'archived': true});
    expect(s1, 'done');

    await send(
        'investment.add',
        {
          'name': 'Posição antiga',
          'asset_class': 'Ações',
          'quantity_micros': 2000000,
          'cents': 5000,
          'date': '2026-01-10',
        },
        id: 'old');
    expect(await balance('bank'), 1000,
        reason: 'an old position moves no cash');
    await send('investment.link',
        {'operation_id': 'assistant-invop:old', 'account_id': 'bank'});
    expect(await balance('bank'), 950);
    final positions = await InvestmentRepository().load();
    expect(positions.where((p) => !p.investment.archived), hasLength(1));
    final (edited, _) = await send('investment.edit', {
      'id': 'assistant-inv:old',
      'ticker': 'abcd3f',
      'institution': 'Corretora Exemplo'
    });
    expect(edited, 'done');
    final old = (await InvestmentRepository().load())
        .firstWhere((p) => p.investment.id == 'assistant-inv:old')
        .investment;
    expect([old.name, old.ticker, old.institution],
        ['Posição antiga', 'ABCD3', 'Corretora Exemplo']);
    expect(await balance('bank'), 950, reason: 'editing data moves no money');
    expect(
        (await send('investment.edit',
                {'id': 'assistant-inv:old', 'ticker': 'não vale!'}))
            .$1,
        'rejected');

    // A corporate event: units from the data com, no money, retried safely.
    final split = {
      'investment_id': 'assistant-inv:old',
      'event': 'split',
      'date': '2026-02-01',
      'from': 1,
      'to': 3
    };
    expect((await send('investment.event', split, id: 'ev')).$1, 'done');
    expect((await send('investment.event', split, id: 'ev')).$1, 'done');
    Future<InvestmentPosition> oldPosition() async =>
        (await InvestmentRepository().load())
            .firstWhere((p) => p.investment.id == 'assistant-inv:old');
    expect((await oldPosition()).quantity, 6000000);
    expect((await oldPosition()).cost, 5000);
    expect(await balance('bank'), 950);
    expect(
        (await send('investment.event',
                {...split, 'event': 'reverse_split', 'from': 1, 'to': 2}))
            .$1,
        'rejected');
  });

  test('variable budget: base plus profit, by settings, on every device',
      () async {
    await capture();
    await app.addCategory(AppCategory(
        id: 'ganhos', name: 'Ganhos', type: 'income', colorValue: 0));
    await app.addBudget(Budget(
        id: 'b',
        categoryId: 'food_exp',
        amount: 50,
        period: 'monthly',
        createdAt: DateTime(2026, 1, 1)));
    final set = await send('settings.set', {
      'values': {
        'budgetRules': {
          'food_exp': {
            'base': 50,
            'percent': 50,
            'income_category_id': 'ganhos'
          }
        }
      }
    });
    expect(set.$1, 'done', reason: '$set');
    await app.addTransaction(expense('aposta', 100, date: DateTime.now()));
    await app.addTransaction(AppTransaction(
        id: 'ganho',
        type: 'income',
        amount: 300,
        description: 'Ganho',
        accountId: 'bank',
        categoryId: 'ganhos',
        date: DateTime.now(),
        currency: 'BRL'));
    final budget = app.budgets.single;
    expect(app.budgetRuleOf(budget)!.profit, 200);
    expect(app.budgetLimit(budget), 150);
    final bad = await send('settings.set', {
      'values': {
        'budgetRules': {
          'food_exp': {'base': 50, 'percent': 300}
        }
      }
    });
    expect(bad.$1, 'rejected');
  });

  test('emergency plan moves the target and nothing else', () async {
    await capture();
    await app.addSavingsGoal(SavingsGoal(
        id: 'g',
        name: 'Reserva',
        targetAmount: 100,
        currentAmount: 40,
        currency: 'BRL',
        colorValue: 0));
    await app.addRecurring(RecurringPayment(
        id: 'r',
        name: 'Aluguel',
        accountId: 'bank',
        categoryId: 'food_exp',
        amount: 700,
        freqVal: 1,
        freqUnit: 'months',
        startDate: DateTime(2026, 1, 1),
        nextDate: DateTime.now().add(const Duration(days: 10))));
    final set = await send('settings.set', {
      'values': {
        'emergencyPlan': {'goal_id': 'g', 'months': 6, 'food_minimum': 200}
      }
    });
    expect(set.$1, 'done', reason: '$set');
    final accounts = await balance('bank');
    await app.applyEmergencyPlan();
    final goal = app.savingsGoals.single;
    expect(goal.targetAmount, 5400);
    expect(goal.currentAmount, 40);
    expect(await balance('bank'), accounts);
    final unknown = await send('settings.set', {
      'values': {
        'emergencyPlan': {'goal_id': 'x', 'months': 6, 'food_minimum': 0}
      }
    });
    expect(unknown.$1, 'rejected');
  });

  test('split bill: your part is the spending, the rest comes back as neutral',
      () async {
    await capture();
    await app.addTransaction(
        expense('assinatura', 41.00, account: 'nu', date: DateTime.now()));
    final card = await balance('nu');
    final split = await send(
        'transaction.split_bill',
        {
          'id': 'assinatura',
          'people': ['Ana', 'Bia', 'Caio', 'Duda', 'Edu']
        },
        id: 'split');
    expect(split.$1, 'done', reason: '$split');
    expect(await balance('nu'), closeTo(card, .001),
        reason: 'the card still owes the whole bill');
    final entries = await DBHelper.getTransactions();
    final mine = entries.firstWhere((t) => t.id == 'assinatura');
    final rest = entries.firstWhere((t) => t.id == 'assinatura:shared');
    expect(mine.amount, closeTo(6.85, .001), reason: 'keeps the odd cents');
    expect(rest.amount, closeTo(34.15, .001));
    final m = await metaOf(rest.id);
    expect(FinanceRules.isNeutral(rest, m), isTrue);
    expect(FinanceRules.onInvoice(rest, m), isTrue);
    expect(app.lended.length, 5);
    expect(
        app.lended.every((l) => l.accountId == null && !l.isSettled), isTrue);
    expect(app.lended.first.amount, closeTo(6.83, .001));

    final bank = await balance('bank');
    final pix = await send(
        'lended.receive', {'id': app.lended.first.id, 'account_id': 'bank'});
    expect(pix.$1, 'done', reason: '$pix');
    expect(await balance('bank'), closeTo(bank + 6.83, .001));
    final received = (await DBHelper.getTransactions())
        .firstWhere((t) => t.id.startsWith('lended-received:'));
    expect(FinanceRules.isNeutral(received, await metaOf(received.id)), isTrue);
    await send(
        'lended.receive', {'id': app.lended.first.id, 'account_id': 'bank'});
    expect(await balance('bank'), closeTo(bank + 6.83, .001),
        reason: 'a repeat moves nothing');

    final again = await send('transaction.split_bill', {
      'id': 'assinatura',
      'people': ['Ana']
    });
    expect(again.$1, 'rejected');
  });

  test('split bill is undone as a whole', () async {
    await capture();
    await app.addTransaction(
        expense('conta', 30, account: 'nu', date: DateTime.now()));
    await send(
        'transaction.split_bill',
        {
          'id': 'conta',
          'people': ['Ana', 'Bia']
        },
        id: 'split');
    expect((await undo('split')).$1, 'done');
    final left = await DBHelper.getTransactions();
    expect(left.single.amount, 30);
    await app.reloadFromStorage();
    expect(app.lended, isEmpty);
  });

  test('a request saved in part says so, with its undo (SYNC-11)', () async {
    // The queue only runs on a synced device: operations are captured.
    await capture();
    // The entry is saved, then 121 installments are refused.
    final (status, result) = await send('transaction.create', {
      'type': 'expense',
      'amount_cents': 12100,
      'description': 'Compra fictícia',
      'account_id': 'bank',
      'category_id': 'food_exp',
      'date': '2026-11-02',
      'installments': 121,
    });
    expect(status, 'done',
        reason: 'money already moved: not "rejected" $result');
    expect(result['partial'], true);
    expect(result['message'] as String, startsWith('Feito em parte'));
    expect(await balance('bank'), 879);
    final (undone, _) = await undo(queue.finished.keys.last);
    expect(undone, 'done');
    expect(await balance('bank'), 1000, reason: 'the part that stayed undoes');
  });

  test('invoice paid on a given day keeps that day', () async {
    // Inside the last closed invoice whatever today is (the card closes on
    // the 19th); "40 days ago" fell in the one before it on some days.
    final now = DateTime.now();
    final closed = now.day > 19
        ? DateTime(now.year, now.month, 19)
        : DateTime(now.year, now.month - 1, 19);
    await app.addTransaction(expense('compra', 80,
        account: 'nu', date: closed.subtract(const Duration(days: 2))));
    final paid = await send('invoice.pay', {
      'card_id': 'nu',
      'from_account_id': 'bank',
      'amount_cents': 8000,
      'invoice': 'closed',
      'date': DateTime.now()
          .subtract(const Duration(days: 1))
          .toIso8601String()
          .substring(0, 10),
    });
    expect(paid.$1, 'done', reason: '$paid');
    final yesterday = DateTime.now().subtract(const Duration(days: 1));
    final out = (await DBHelper.getTransactions())
        .where((t) => t.accountId == 'bank')
        .single;
    expect([out.date.year, out.date.month, out.date.day],
        [yesterday.year, yesterday.month, yesterday.day]);
  });

  test('a request can build on one still waiting, applied in order', () async {
    queue.add('t1', 'transaction.add', {
      'type': 'expense',
      'amount_cents': 2500,
      'description': 'Lançado agora',
      'account_id': 'bank',
      'category_id': 'food_exp',
      'date': '2026-10-29',
    });
    queue.add(
        't2', 'transaction.update', {'id': 'assistant:t1', 'account_id': 'nu'});
    queue.add('l1', 'lended.add', {
      'person': 'Pessoa fictícia',
      'type': 'lent',
      'amount_cents': 4000,
      'date': '2026-10-29',
      'due_date': null,
      'notes': '',
    });
    queue.add('l2', 'lended.settle', {'id': 'assistant-lend:l1'});
    await assistant.run(datasetId: 'd', deviceId: 'device');
    expect(queue.finished['t2']!.$1, 'done');
    expect(queue.finished['l2']!.$1, 'done');
    final moved = (await DBHelper.getTransactions())
        .firstWhere((t) => t.id == 'assistant:t1');
    expect(moved.accountId, 'nu');
    expect(await balance('bank'), 1000, reason: 'moved off the account');
    expect(app.lended.firstWhere((x) => x.id == 'assistant-lend:l1').isSettled,
        isTrue);
    // The server cannot see a pending entry's type; the app refuses here.
    final refused = await send('transaction.update',
        {'id': 'assistant:t1', 'category_id': 'salary_inc'});
    expect(refused.$1, 'rejected');
  });

  test('investment cash: category and text change, money stays put', () async {
    await capture();
    final repo = InvestmentRepository();
    final at = DateTime(2026, 10, 20);
    final item = Investment(
        id: 'asset',
        name: 'Ativo fictício',
        assetClass: investmentClasses.first,
        priceMicros: 10 * investmentScale,
        priceAt: at,
        ticker: 'TEST3',
        institution: '');
    await repo.create(
        item,
        InvestmentOperation(
            id: 'buy',
            investmentId: 'asset',
            kind: 'buy',
            quantity: 10 * investmentScale,
            cents: 10000,
            date: at,
            createdAt: at,
            cashAccountId: 'bank'));
    await app.reloadFromStorage();
    final before = await balance('bank');
    final moved = await send('transaction.update',
        {'id': 'investment:buy', 'category_id': 'food_exp', 'note': 'x'});
    expect(moved.$1, 'done');
    expect(await balance('bank'), before);
    final entry = (await DBHelper.getTransactions()).single;
    expect(entry.categoryId, 'food_exp');
    expect((await metaOf(entry.id)).excludeFromSpending, isTrue,
        reason: 'still not consumption');
    final amount = await send(
        'transaction.update', {'id': 'investment:buy', 'amount_cents': 1});
    expect(amount.$1, 'rejected');
    final bulk = await send('transaction.bulk_update', {
      'ids': ['investment:buy'],
      'category_id': 'investments-expense'
    });
    expect(bulk.$1, 'done');
    expect((await DBHelper.getTransactions()).single.categoryId,
        'investments-expense');
  });

  test('undoing the first investment keeps the shared category', () async {
    await capture();
    final add = await send(
        'investment.add',
        {
          'name': 'Ativo fictício',
          'asset_class': investmentClasses.first,
          'ticker': 'TEST3',
          'institution': '',
          'date': '2026-10-20',
          'quantity_micros': 10 * investmentScale,
          'cents': 10000,
          'cash_account_id': 'bank',
        },
        id: 'first');
    expect(add.$1, 'done', reason: '$add');
    expect((await undo('first')).$1, 'done');
    expect(
        (await DBHelper.getCategories())
            .any((c) => c.id == 'investments-expense'),
        isTrue);
  });

  test('undo is refused when something changed after; account comes back',
      () async {
    await capture();
    final (s1, _) = await send(
        'transaction.add',
        {
          'type': 'expense',
          'amount_cents': 3290,
          'description': 'iFood',
          'account_id': 'bank',
          'category_id': 'food_exp',
          'date': '2026-10-20',
        },
        id: 'buy');
    expect(s1, 'done');
    final t = app.transactions.single;
    await app.updateTransaction(t.copyWith(amount: 40), t);
    final (refused, why) = await undo('buy');
    expect(refused, 'rejected');
    expect(why['reason'], contains('mudou depois'));
    expect(app.transactions.single.amount, 40, reason: 'nothing undone');
    expect(await balance('bank'), 960);

    await send('account.add',
        {'name': 'Carteira', 'type': 'cash', 'balance_cents': 5000},
        id: 'wallet');
    await send('account.delete', {'id': 'assistant-acc:wallet'}, id: 'drop');
    expect(app.accountById('assistant-acc:wallet'), isNull);
    expect((await undo('drop')).$1, 'done');
    expect(await balance('assistant-acc:wallet'), 50,
        reason: 'the account and its money come back');
    expect((await undo('wallet')).$1, 'done');
    expect(app.accountById('assistant-acc:wallet'), isNull);
  });

  test('without sync on the device, nothing pretends to be undoable', () async {
    final (s1, r1) = await send('category.edit',
        {'id': 'food_exp', 'name': 'Comida', 'color': 0xFF1E88E5, 'icon': 13},
        id: 'edit');
    expect(s1, 'done');
    final c = app.categories.firstWhere((c) => c.id == 'food_exp');
    expect([c.name, c.colorValue, c.iconCodePoint], ['Comida', 0xFF1E88E5, 13]);
    expect(r1.containsKey('undo'), isFalse);
    final (s2, r2) = await send('request.undo', {'request_id': 'edit'});
    expect(s2, 'rejected');
    expect(r2['reason'], contains('não guardou'));
  });

  group('shared settings', () {
    test('seeded once, then the ledger wins; a joining device takes them',
        () async {
      app.settings.referenceIncome = 1800;
      await app.seedSharedSettings();
      expect(
          jsonDecode((await DBHelper.getSharedSettings())['referenceIncome']!),
          1800);
      // Another device changed it (a synced row): the app follows.
      await DBHelper.saveSharedSettings({'weekStart': 'sunday'}, 'sync.test');
      await app.reloadFromStorage();
      expect(app.settings.weekStart, 'sunday');
      expect(app.settings.referenceIncome, 1800);

      // A device that joins drops its own copy; the dataset brings them.
      final db = await DBHelper.database;
      await db.delete('accounts');
      await LedgerSync.joinDataset(db,
          datasetId: 'dataset-1', epoch: 'epoch-1', deviceId: 'pc');
      expect(await DBHelper.getSharedSettings(), isEmpty);
    });

    test('schema 27 from 26 keeps data; capture covers the new table',
        () async {
      await app.addTransaction(expense('keep', 12));
      final db = await DBHelper.database;
      await capture();
      // Simulate a device synced before schema 27.
      for (final t in ['ins', 'upd', 'del']) {
        await db.execute('DROP TRIGGER sync_capture_shared_settings_$t');
      }
      await db.execute('DROP TABLE shared_settings');
      await db.execute('PRAGMA user_version = 26');
      await DBHelper.close();
      await DBHelper.database; // upgrade + triggers
      expect((await DBHelper.getTransactions()).single.id, 'keep');
      expect(await balance('bank'), 988);
      final journal = (await DBHelper.database).query('sync_journal');
      final before = (await journal).length;
      await DBHelper.saveSharedSettings(
          {'weekStart': 'sunday'}, 'setting.update');
      final ops = await (await DBHelper.database).query('sync_journal');
      expect(ops.length, before + 1);
      expect(ops.last['payload'] as String, contains('shared_settings'));
    });

    test('backups carry them; older backups still restore', () async {
      await DBHelper.saveSharedSettings(
          {'referenceIncome': 1800}, 'setting.update');
      final data = await DBHelper.exportAll();
      expect(
          (data['shared_settings'] as List).single['key'], 'referenceIncome');
      final roundTrip =
          (jsonDecode(jsonEncode(data)) as Map).cast<String, dynamic>();
      await DBHelper.importAll(roundTrip);
      expect((await DBHelper.getSharedSettings()).keys, ['referenceIncome']);

      final old = Map<String, dynamic>.from(roundTrip)
        ..remove('shared_settings')
        ..['version'] = 26;
      DBHelper.validateBackup(old);
      final missing = Map<String, dynamic>.from(roundTrip)
        ..remove('shared_settings');
      expect(() => DBHelper.validateBackup(missing), throwsFormatException);
    });
  });
}
