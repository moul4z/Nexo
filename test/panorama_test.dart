// The panorama: what asks for attention, what is fine and what is missing.
// Fictitious values.
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:nexo/models/models.dart';
import 'package:nexo/providers/app_provider.dart';
import 'package:nexo/services/cash_forecast.dart';
import 'package:nexo/services/panorama.dart';
import 'package:nexo/services/reminder_planner.dart';
import 'package:nexo/services/wish_research.dart';

void main() {
  setUpAll(() => initializeDateFormatting('pt_BR'));
  final now = DateTime(2026, 12, 17, 10);
  late AppProvider app;
  RecurringPayment rec(String id, double amount,
          {String type = 'expense', DateTime? next}) =>
      RecurringPayment(
          id: id,
          name: 'Conta $id',
          accountId: 'a',
          categoryId: '',
          amount: amount,
          paymentType: type,
          freqVal: 1,
          freqUnit: 'months',
          startDate: DateTime(2026, 1, 5),
          nextDate: next ?? DateTime(2027, 1, 5));

  Map<String, PanoramaArea> areas({int toReview = 0}) {
    final p = Panorama.of(app,
        now: now,
        forecast: CashForecast.calculate(
            now: now,
            until: now.add(const Duration(days: 31)),
            accounts: app.accounts,
            transactions: app.transactions,
            recurring: app.recurring,
            metadata: app.transactionMetadata,
            invoicePayments: const [],
            convert: app.convertToMain),
        invoicePayments: const [],
        toReview: toReview,
        money: (v) => v.toStringAsFixed(0));
    return {for (final a in p.areas) a.id: a};
  }

  setUp(() {
    app = AppProvider()..settings.currency = 'BRL';
    app.accounts = [
      Account(
          id: 'a',
          name: 'Conta Um',
          type: 'bank',
          balance: 1000,
          currency: 'BRL',
          colorValue: 0)
    ];
  });

  test('nothing registered: says what is missing, invents nothing', () {
    final a = areas();
    expect(a['month']!.level, AreaLevel.empty);
    expect(a['emergency']!.level, AreaLevel.empty);
    expect(a['investments']!.level, AreaLevel.empty);
    expect(a['wishes']!.level, AreaLevel.empty);
    expect(a['cash']!.level, AreaLevel.good);
    expect(a['debts']!.headline, 'Nenhuma cadastrada');
    expect(a.keys, isNot(contains('cards')));
    expect(a.keys, isNot(contains('review')));
  });

  test('what is serious comes first', () {
    app.recurring = [
      rec('renda', 2000, type: 'income'),
      rec('aluguel', 1500, next: DateTime(2026, 12, 10)),
    ];
    app.savingsGoals = [
      SavingsGoal(
          id: 'g',
          name: 'Reserva de emergência',
          targetAmount: 9000,
          currency: 'BRL',
          colorValue: 0)
    ];
    app.loans = [
      Loan(
          id: 'l',
          name: 'Empréstimo',
          principal: 12000,
          currency: 'BRL',
          startDate: DateTime(2026, 1, 1),
          endDate: DateTime(2027, 1, 1))
    ];
    app.lended = [
      LendedMoney(
          id: 'x',
          personId: 'p',
          amount: 50,
          type: 'lent',
          date: DateTime(2026, 11, 1),
          dueDate: DateTime(2026, 12, 1))
    ];
    app.wishlist = [
      WishlistItem(
          id: 'w',
          name: 'Fone Exemplo',
          targetPrice: 200,
          priority: 'low',
          research: WishResearch(prices: [
            WishPrice(id: '1', date: now, store: 'Loja', price: 19000)
          ]))
    ];
    final a = areas(toReview: 3);
    expect(a['month']!.headline, 'Sobram 500 por mês');
    expect([a['late']!.level, a['late']!.headline],
        [AreaLevel.act, '1 conta passou do dia']);
    expect(a['cash']!.level, AreaLevel.act);
    expect(a['emergency']!.level, AreaLevel.act);
    expect(a['emergency']!.detail, contains('1500'));
    expect([a['debts']!.level, a['debts']!.detail],
        [AreaLevel.act, 'Parcelas de 1000 por mês, 50% da renda.']);
    expect(a['lended']!.detail, '1 passou do combinado');
    expect(a['wishes']!.headline, 'Fone Exemplo chegou no alvo');
    expect(a['review']!.headline, '3 movimentos do banco');
    final p = Panorama(a.values.toList());
    expect(p.attention.first.level, AreaLevel.act);
    expect(p.attention.last.level, AreaLevel.look);
  });

  test('a reserve that pays some months says how many', () {
    app.recurring = [rec('aluguel', 1000)];
    app.savingsGoals = [
      SavingsGoal(
          id: 'g',
          name: 'Emergência',
          targetAmount: 6000,
          currentAmount: 2500,
          currency: 'BRL',
          colorValue: 0)
    ];
    expect(areas()['emergency']!.detail, 'Paga 2,5 meses do seu custo fixo.');
    expect(areas()['emergency']!.level, AreaLevel.look);
  });

  test('the points go only in the next summary of the week', () {
    final plans = ReminderPlanner.weekly({'weeklyTime': '22:00'}, now,
        points: ['Dívidas: 10 em aberto']);
    expect(plans.first.body, '• Dívidas: 10 em aberto');
    expect(plans[1].body, isNot(contains('Dívidas')));
  });
}
