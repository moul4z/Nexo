// What each notice says, when it arrives and where a tap goes. Every name and
// amount here is fictitious.
import 'package:flutter_test/flutter_test.dart';
import 'package:nexo/models/models.dart';
import 'package:nexo/screens/reminder_routes.dart';
import 'package:nexo/services/budget_notices.dart';
import 'package:nexo/services/card_limit_alerts.dart';
import 'package:nexo/services/cash_forecast.dart';
import 'package:nexo/services/financial_reminders.dart';

void main() {
  final now = DateTime(2026, 9, 1, 8);
  String money(double v, String _) =>
      'R\$ ${v.toStringAsFixed(2).replaceAll('.', ',')}';
  final style = ReminderStyle(
      names: true,
      money: money,
      accountName: (id) => const {'a': 'Conta Um', 'c': 'Cartão Dois'}[id]);
  final only = {
    for (final e in FinancialReminders.defaults.entries)
      e.key: e.value is bool ? false : e.value
  };

  ForecastEvent event(String kind, DateTime date, double amount,
          {String title = 'Luz',
          String id = 'x',
          String account = 'a',
          DateTime? cycle}) =>
      ForecastEvent(
          date: date,
          title: title,
          accountId: account,
          kind: kind,
          id: id,
          currency: 'BRL',
          amount: amount,
          cycleEnd: cycle);
  CashForecast of(List<ForecastEvent> events, {double current = 1000}) =>
      CashForecast(current, current, events, const []);

  test('a bill says what, how much, from where and when', () {
    final plans = ReminderPlanner.build(
        of([event('transaction', DateTime(2026, 9, 10), -120.5)]),
        {...only, 'bills': true},
        now,
        style: style);
    expect(plans.map((p) => (p.at.day, p.title, p.urgent)).take(4), [
      (7, 'Luz vence em 3 dias', false),
      (9, 'Luz vence amanhã', false),
      (10, 'Luz vence hoje', true),
      (11, 'Luz está em aberto', true),
    ]);
    expect(plans.first.body,
        'R\$ 120,50 de Conta Um até qui, 10/09. Toque para dar baixa quando pagar.');
    expect(plans[3].body,
        'R\$ 120,50, vencimento em qui, 10/09. Se já pagou, dê baixa no Nexo.');
    expect(plans.first.route, 'agenda');
    // Remembered after 1, 3, 7, 14 and 21 days (28 is past the horizon).
    expect(plans.map((p) => p.at.day).skip(3), [11, 13, 17, 24, 1]);
  });

  test('a card tells the closing with the amount and opens its invoice', () {
    final cycle = DateTime(2026, 9, 5);
    final plans = ReminderPlanner.build(
        of([
          event('closing', cycle, 0,
              title: 'Fechamento Cartão Dois', account: 'c', cycle: cycle),
          event('invoice', DateTime(2026, 9, 12), -640,
              title: 'Fatura Cartão Dois', account: 'c', cycle: cycle),
        ]),
        {...only, 'closing': true, 'invoice': true},
        now,
        style: style);
    expect(plans[0].title, 'Cartão Dois fecha amanhã');
    expect(plans[0].body,
        'A fatura deve fechar em R\$ 640,00. Compra feita a partir de sáb, 05/09 já cai na próxima.');
    expect(plans[1].title, 'Cartão Dois fechou a fatura');
    expect(plans[1].body, contains('com vencimento em sáb, 12/09'));
    expect(plans[2].title, 'Fatura Cartão Dois vence em 3 dias');
    expect(plans[2].body,
        'R\$ 640,00 a pagar até sáb, 12/09. Toque para ver a fatura e dar baixa.');
    expect(plans.take(3).map((p) => p.route).toSet(), {'card:c:2026-09-05'});
  });

  test('an expected pay: on the day, and the day after when not confirmed', () {
    final plans = ReminderPlanner.build(
        of([event('recurring', DateTime(2026, 9, 5), 3000, title: 'Salário')]),
        {...only, 'income': true},
        now,
        style: style);
    expect(plans[0].title, 'Salário previsto para hoje');
    expect(plans[0].body,
        'R\$ 3000,00 em Conta Um. Confirme no Nexo quando cair.');
    expect(plans[1].at, DateTime(2026, 9, 6, 9));
    expect(plans[1].title, 'Salário ainda não foi confirmado');
    expect(plans[1].body,
        'Eram R\$ 3000,00 em Conta Um, esperados em sáb, 05/09. Confira se caiu e confirme no Nexo.');
  });

  test('a recurring with its own time keeps it, with the early notice', () {
    RecurringPayment recurring({bool early = false}) => RecurringPayment(
        id: 'r',
        name: 'Academia',
        amount: 90,
        accountId: 'a',
        categoryId: 'k',
        freqVal: 1,
        freqUnit: 'months',
        startDate: DateTime(2026, 9, 10),
        nextDate: DateTime(2026, 9, 10),
        reminderEnabled: true,
        reminderTime: '20:30',
        earlyReminderEnabled: early);
    List<DateTime> at(RecurringPayment r) => ReminderPlanner.build(
        of([
          event('recurring', DateTime(2026, 9, 10), -90,
              id: 'r', title: 'Academia')
        ]),
        {...only, 'recurring': true},
        now,
        style: style,
        recurring: {'r': r}).take(2).map((p) => p.at).toList();
    expect(at(recurring()),
        [DateTime(2026, 9, 10, 20, 30), DateTime(2026, 9, 11, 20, 30)]);
    expect(at(recurring(early: true)),
        [DateTime(2026, 9, 8, 20, 30), DateTime(2026, 9, 10, 20, 30)]);
  });

  test('a trade that settles: where the money goes, and no chasing', () {
    final plans = ReminderPlanner.build(
        of([
          event('transaction', DateTime(2026, 9, 3), -500,
              id: 'investment:1', title: 'Compra de ABCD3')
        ]),
        {...only, 'bills': true},
        now,
        style: style);
    expect(plans.single.title, 'Compra de ABCD3 liquida hoje');
    expect(plans.single.body, 'Saem R\$ 500,00 de Conta Um.');
    expect(plans.single.route, 'investments');
  });

  test('the day the money runs out, and what does it', () {
    final forecast = of([
      event('transaction', DateTime(2026, 9, 4), -300),
      event('invoice', DateTime(2026, 9, 12), -900, title: 'Fatura X'),
      event('recurring', DateTime(2026, 9, 12), 100, title: 'Aluguel recebido'),
      event('recurring', DateTime(2026, 9, 20), 5000, title: 'Salário'),
    ]);
    final s = ReminderPlanner.firstShortfall(forecast, now, (v, _) => v)!;
    expect((s.date, s.balance, s.after),
        (DateTime(2026, 9, 12), -100, 'Fatura X'));
    final plans = ReminderPlanner.build(
        const CashForecast(0, 0, [], []), {...only, 'forecast': true}, now,
        style: style, shortfall: s);
    expect(plans.map((p) => p.at.day), [5, 9, 11, 12]);
    expect(plans.first.title, 'Pode faltar dinheiro em sáb, 12/09');
    expect(plans.first.body,
        'Com o que está previsto, as contas ficam em R\$ -100,00 depois de Fatura X. Toque para ver a agenda.');
    // Enough money, or already below zero: nothing to foresee.
    expect(
        ReminderPlanner.firstShortfall(
            of(forecast.events, current: 5000), now, (v, _) => v),
        isNull);
    expect(
        ReminderPlanner.firstShortfall(
            of(forecast.events, current: -1), now, (v, _) => v),
        isNull);
  });

  test('the notice of a card opens its invoice, whatever the id', () {
    expect(cardOfRoute('agenda'), isNull);
    expect(cardOfRoute('card:c1'), ('c1', null));
    expect(cardOfRoute('card:c1:2026-09-04'), ('c1', DateTime(2026, 9, 4)));
    expect(cardOfRoute('card:assistant-acc:ab-12:2026-09-04'),
        ('assistant-acc:ab-12', DateTime(2026, 9, 4)));
    expect(
        cardOfRoute('card:assistant-acc:ab-12'), ('assistant-acc:ab-12', null));
  });

  test('notices of the same moment arrive together', () {
    final plans = ReminderPlanner.build(
        of([
          event('transaction', DateTime(2026, 9, 5), -50,
              id: '1', title: 'Gás'),
          event('transaction', DateTime(2026, 9, 5), -80,
              id: '2', title: 'Água'),
          event('transaction', DateTime(2026, 9, 6), -10,
              id: '3', title: 'Rifa'),
        ]),
        {
          ...only,
          'bills': true,
          'days': [1, 0]
        },
        now,
        style: style);
    final day = plans.singleWhere((p) => p.at == DateTime(2026, 9, 5, 9));
    expect(day.title, 'Gás vence hoje e mais 2');
    expect(day.body,
        '• Gás vence hoje: R\$ 50,00\n• Água vence hoje: R\$ 80,00\n• Rifa vence amanhã: R\$ 10,00');
    expect(day.urgent, isTrue);
    expect(plans.map((p) => p.at).toSet(), hasLength(plans.length));
  });

  test('without the permission to tell, no name and no amount leaves', () {
    final events = [
      event('transaction', DateTime(2026, 9, 5), -77, title: 'Segredo'),
      event('invoice', DateTime(2026, 9, 8), -77, title: 'Segredo'),
      event('closing', DateTime(2026, 9, 4), 0, title: 'Segredo'),
      event('recurring', DateTime(2026, 9, 7), 77, title: 'Segredo'),
    ];
    final plans = ReminderPlanner.build(
        of(events), FinancialReminders.defaults, now,
        shortfall: Shortfall(DateTime(2026, 9, 9), -77, 'Segredo'),
        extra: ReminderPlanner.people(
            lended: [
              LendedMoney(
                  id: 'l',
                  personId: 'p',
                  amount: 77,
                  type: 'lent',
                  date: now,
                  dueDate: DateTime(2026, 9, 10))
            ],
            personName: (_) => 'Segredo',
            currency: 'BRL',
            style: const ReminderStyle()));
    final text = plans.map((p) => '${p.title} ${p.body}').join('\n');
    expect(text, isNot(contains('Segredo')));
    expect(text, isNot(contains('77')));
    expect(text, isNot(contains('R\$')));
    // Names without amounts: the balances are hidden in the app.
    final hidden = ReminderPlanner.build(
        of(events), {...only, 'bills': true}, now,
        style: ReminderStyle(names: true, accountName: (_) => 'Conta Um'));
    expect(hidden.first.title, 'Segredo vence em 3 dias');
    expect(hidden.map((p) => p.body).join(), isNot(contains('77')));
  });

  test('limit, people, loans and fixed income', () {
    final card = Account(
        id: 'c',
        name: 'Cartão Dois',
        type: 'credit',
        balance: -950,
        creditLimit: 1000,
        currency: 'BRL',
        colorValue: 0);
    final charge = RecurringPayment(
        id: 'r',
        name: 'Streaming',
        amount: 60,
        accountId: 'c',
        categoryId: 'k',
        freqVal: 1,
        freqUnit: 'months',
        startDate: DateTime(2026, 9, 9),
        nextDate: DateTime(2026, 9, 9));
    final limits = ReminderPlanner.limits(
        cardLimitAlerts(accounts: [card], recurring: [charge], now: now),
        style);
    expect(
        limits.first.title, 'Streaming pode não passar no cartão Cartão Dois');
    expect(limits.first.body,
        'São R\$ 60,00 em qua, 09/09, com R\$ 50,00 livres no limite.');

    LendedMoney lended(String type) => LendedMoney(
        id: type,
        personId: 'p',
        amount: 35,
        type: type,
        date: now,
        dueDate: DateTime(2026, 9, 10));
    final people = ReminderPlanner.people(
        lended: [lended('lent'), lended('borrowed')],
        personName: (_) => 'Fulano',
        currency: 'BRL',
        style: style);
    expect(people.map((p) => p.title).toSet(), {
      'Fulano ficou de te pagar hoje',
      'Fulano ainda não te pagou',
      'Hoje é o dia de pagar Fulano',
      'Falta pagar Fulano',
    });

    final loan = Loan(
        id: 'e',
        name: 'Moto',
        principal: 1200,
        currency: 'BRL',
        startDate: DateTime(2026, 1),
        endDate: DateTime(2027, 1),
        reminderEnabled: true,
        reminderDay: 31,
        reminderTime: '10:00');
    List<ReminderPlan> loans(List<LoanPayment> payments) =>
        ReminderPlanner.loans(
            loans: [loan], payments: payments, now: now, style: style);
    expect(loans(const []).single.at, DateTime(2026, 9, 30, 10),
        reason: 'September has 30 days');
    expect(loans(const []).single.title, 'Parcela de Moto vence hoje');
    expect(
        loans([
          LoanPayment(
              id: 'p',
              loanId: 'e',
              date: DateTime(2026, 9, 1),
              amount: 100,
              currency: 'BRL')
        ]).single.at,
        DateTime(2026, 10, 31, 10),
        reason: 'September is paid');

    final matures = ReminderPlanner.maturities(
        [(id: 'i', name: 'CDB Exemplo', date: DateTime(2026, 9, 10))], style);
    expect(matures.map((p) => p.title),
        ['CDB Exemplo vence em 3 dias', 'CDB Exemplo vence hoje']);
  });

  test('a new amount is scheduled again in the same notice', () {
    ReminderPlan plan(double v) => ReminderPlanner.build(
            of([event('transaction', DateTime(2026, 9, 10), -v)]),
            {...only, 'bills': true},
            now,
            style: style)
        .first;
    expect(plan(10).id, plan(20).id);
    expect(plan(10).signature, isNot(plan(20).signature));
  });

  test('each limit is told once at 80% and once when it passes', () {
    BudgetNotice notice(int level) =>
        BudgetNotice('budget:1:01/09/2026', level, 't', 'b', 'budget');
    expect(BudgetNotices.fresh([notice(80)], {}), hasLength(1));
    expect(
        BudgetNotices.fresh([notice(80)], {'budget:1:01/09/2026|80'}), isEmpty);
    expect(BudgetNotices.fresh([notice(100)], {'budget:1:01/09/2026|80'}),
        hasLength(1));
    // A refund that brings it back under the limit is not news.
    expect(BudgetNotices.fresh([notice(80)], {'budget:1:01/09/2026|100'}),
        isEmpty);
  });
}
