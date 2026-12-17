// Budgets, spending types and goals: what the notice says, and that each one
// is told once per period. Fictitious values.
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:nexo/models/models.dart';
import 'package:nexo/providers/app_provider.dart';
import 'package:nexo/services/budget_notices.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late AppProvider app;
  late List<(String, String, String)> sent;
  Future<void> send(int id, String title, String body, String route) async =>
      sent.add((title, body, route));
  void spend(String id, double amount, {String category = 'food'}) =>
      app.transactions = [
        ...app.transactions,
        AppTransaction(
            id: id,
            type: 'expense',
            amount: amount,
            description: 'Loja Exemplo',
            accountId: 'a',
            categoryId: category,
            currency: 'BRL',
            date: DateTime.now())
      ];
  Future<void> check() => BudgetNotices.afterChange(app, send: send);

  setUpAll(() => initializeDateFormatting('pt_BR'));
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    sent = [];
    app = AppProvider();
    app.settings.currency = 'BRL';
    app.accounts = [
      Account(
          id: 'a',
          name: 'Conta Um',
          type: 'bank',
          balance: 0,
          currency: 'BRL',
          colorValue: 0)
    ];
    app.categories = [
      AppCategory(id: 'food', name: 'Mercado', type: 'expense', colorValue: 0)
    ];
    app.budgets = [
      Budget(
          id: 'b',
          categoryId: 'food',
          amount: 200,
          period: 'monthly',
          createdAt: DateTime(2026, 1, 1))
    ];
  });

  test('80% once, the limit once, and the amounts of each', () async {
    spend('1', 100);
    await check();
    expect(sent, isEmpty);
    spend('2', 70);
    await check();
    expect(sent.single.$1, 'Mercado já usou 85% do limite');
    expect(
        sent.single.$2.replaceAll('\u00a0', ' '),
        allOf(contains('Foram R\$ 170,00 de R\$ 200,00.'),
            contains('Restam R\$ 30,00 até')));
    expect(sent.single.$3, 'budget');
    await check();
    expect(sent, hasLength(1), reason: 'already told');
    spend('3', 50);
    await check();
    expect(sent.last.$1, 'Mercado passou do limite');
    expect(
        sent.last.$2.replaceAll('\u00a0', ' '), contains('R\$ 20,00 a mais'));
    await check();
    expect(sent, hasLength(2));
  });

  test('hidden balances keep the amounts out; turned off, nothing', () async {
    app.settings.hideBalance = true;
    spend('1', 190);
    await check();
    expect(sent.single.$1, 'Mercado já usou 95% do limite');
    expect(sent.single.$2, 'Toque para ver no Orçamento.');
    app.settings.budgetAlertsEnabled = false;
    spend('2', 100);
    await check();
    expect(sent, hasLength(1));
  });

  test('a goal reached is news only once the notices exist', () async {
    SavingsGoal goal(String id, double current) => SavingsGoal(
        id: id,
        name: 'Viagem $id',
        targetAmount: 1000,
        currentAmount: current,
        currency: 'BRL',
        colorValue: 0,
        createdAt: DateTime(2026, 1, 1));
    app.savingsGoals = [goal('antiga', 1000), goal('nova', 900)];
    await check();
    expect(sent, isEmpty);
    app.savingsGoals = [goal('antiga', 1000), goal('nova', 1000)];
    await check();
    expect(sent.single.$1, 'Objetivo alcançado: Viagem nova');
    await check();
    expect(sent, hasLength(1));
  });
}
