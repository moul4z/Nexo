import '../database/db_helper.dart';
import '../providers/app_provider.dart';
import '../utils/finance_input.dart';
import 'card_invoices.dart';
import 'cash_forecast.dart';
import 'mei_year.dart';
import 'pluggy_inbox.dart';
import 'notification_inbox.dart';
import 'planning_rules.dart';
import 'reminder_planner.dart';
import 'savings_finder.dart';
import 'wish_research.dart';

/// How a part of the money is doing.
enum AreaLevel {
  /// Needs something from the person.
  act,

  /// Worth a look.
  look,
  good,

  /// Nothing registered yet.
  empty,
}

/// One part of the person's money: how it is and what to do next.
class PanoramaArea {
  const PanoramaArea(this.id, this.title, this.level, this.headline,
      [this.detail = '']);

  /// Which screen it opens (see `areaScreen` in panorama_screen.dart).
  final String id;
  final String title, headline, detail;
  final AreaLevel level;
}

/// Everything that touches the person's money, part by part, from what the
/// app already knows. It reads and points; it never changes anything.
class Panorama {
  const Panorama(this.areas);
  final List<PanoramaArea> areas;

  List<PanoramaArea> at(AreaLevel level) => [
        for (final a in areas)
          if (a.level == level) a
      ];

  /// What asks for attention, the most serious first.
  List<PanoramaArea> get attention =>
      [...at(AreaLevel.act), ...at(AreaLevel.look)];

  /// The same, reading what is only in the database.
  static Future<Panorama> load(AppProvider app,
      {DateTime? now, required String Function(double) money}) async {
    final clock = now ?? DateTime.now();
    final db = await DBHelper.database;
    final payments = await db.query('card_invoice_payments');
    return of(app,
        now: clock,
        forecast: CashForecast.calculate(
            now: clock,
            until: clock.add(const Duration(days: 31)),
            accounts: app.accounts,
            transactions: app.transactions,
            recurring: app.recurring,
            metadata: app.transactionMetadata,
            invoicePayments: payments,
            convert: app.convertToMain),
        invoicePayments: payments,
        toReview: (await NotificationInbox.pending()).length,
        missingTrades: await PluggyInbox.missingTrades(),
        money: money);
  }

  /// [money] formats an amount of the main currency; [invoicePayments] are
  /// the rows of `card_invoice_payments`.
  static Panorama of(AppProvider app,
      {required DateTime now,
      required CashForecast forecast,
      required List<Map<String, dynamic>> invoicePayments,
      required int toReview,
      int missingTrades = 0,
      required String Function(double) money}) {
    final today = DateTime(now.year, now.month, now.day);
    final areas = <PanoramaArea>[];
    final currency = app.settings.currency;

    // The month: what comes in against what goes out.
    final room = app.monthlyRoom(now);
    final months = 'Entram ${money(room.income)}. Saem ${money(room.fixed)} '
        'fixos e ${money(room.daily)} no dia a dia.';
    areas.add(room.income <= 0
        ? const PanoramaArea('month', 'Sobra do mês', AreaLevel.empty,
            'Sem receita cadastrada', 'Cadastre sua renda em Recorrentes.')
        : room.left < 0
            ? PanoramaArea('month', 'Sobra do mês', AreaLevel.act,
                'Faltam ${money(-room.left)} por mês', months)
            : PanoramaArea('month', 'Sobra do mês', AreaLevel.good,
                'Sobram ${money(room.left)} por mês', months));

    // Cash for the next 31 days.
    final short =
        ReminderPlanner.firstShortfall(forecast, now, app.convertToMain);
    areas.add(forecast.current < 0
        ? PanoramaArea('cash', 'Dinheiro em conta', AreaLevel.act,
            '${money(forecast.current)} disponíveis', 'O saldo está negativo.')
        : short == null
            ? PanoramaArea(
                'cash',
                'Dinheiro em conta',
                AreaLevel.good,
                '${money(forecast.current)} disponíveis',
                'Cobre o que está previsto para 31 dias.')
            : PanoramaArea(
                'cash',
                'Dinheiro em conta',
                AreaLevel.act,
                'Faltam ${money(-short.balance)} em ${ptShortDate(short.date)}',
                'O maior pagamento do dia é ${short.after}.'));

    // Bills that passed their day and are still open.
    final late = [
      for (final r in app.recurring)
        if (r.paymentType != 'income' &&
            r.canComplete &&
            r.nextActionDate.isBefore(today))
          r
    ];
    if (late.isNotEmpty) {
      areas.add(PanoramaArea(
          'late',
          'Contas em aberto',
          AreaLevel.act,
          ptCount(late.length, 'conta passou do dia', 'contas passaram do dia'),
          late.take(3).map((r) => r.name).join(', ')));
    }

    // Cards.
    final cards = app.accounts.where((a) => a.type == 'credit').toList();
    if (cards.isNotEmpty) {
      var owed = 0.0, overdue = 0.0;
      DateTime? next;
      String tight = '';
      for (final c in cards) {
        owed += app.convertToMain(c.balance < 0 ? -c.balance : 0, c.currency);
        final invoices = CardInvoices.of(
                card: c,
                transactions: app.transactions,
                metadata: app.transactionMetadata,
                payments: invoicePayments)
            .invoices;
        for (final i in invoices) {
          final due = i.cycle.due;
          if (i.due <= .004 || due == null) continue;
          if (due.isBefore(today)) {
            overdue += app.convertToMain(i.due, c.currency);
          } else if (next == null || due.isBefore(next)) {
            next = due;
          }
        }
        final limit = c.creditLimit ?? 0;
        if (limit > 0 && -c.balance >= limit * .8) tight = c.name;
      }
      areas.add(PanoramaArea(
          'cards',
          'Cartões',
          overdue > 0
              ? AreaLevel.act
              : tight.isNotEmpty
                  ? AreaLevel.look
                  : AreaLevel.good,
          overdue > 0
              ? '${money(overdue)} em fatura vencida'
              : owed > 0
                  ? '${money(owed)} a pagar'
                  : 'Nada a pagar',
          [
            if (next != null) 'Próximo vencimento em ${ptDate(next)}.',
            if (tight.isNotEmpty) '$tight usa 80% do limite ou mais.',
          ].join(' ')));
    }

    // Emergencies: how many months what is kept would pay.
    final plan = EmergencyPlan.fromJson(app.settings.emergencyPlan);
    final reserve = app.savingsGoals
            .where((g) => g.id == plan?.goalId)
            .firstOrNull ??
        app.savingsGoals
            .where((g) => RegExp('reserva|emerg[eê]ncia', caseSensitive: false)
                .hasMatch(g.name))
            .firstOrNull;
    final cost =
        monthlyFixedCosts(app.recurring, now) + (plan?.foodMinimum ?? 0);
    if (reserve == null) {
      areas.add(const PanoramaArea(
          'emergency',
          'Reserva de emergência',
          AreaLevel.empty,
          'Sem reserva cadastrada',
          'Crie um objetivo com 3 a 12 meses do seu custo.'));
    } else {
      final saved = app.convertToMain(
          reserve.currentAmount + app.goalInvested(reserve), reserve.currency);
      final target = app.convertToMain(reserve.targetAmount, reserve.currency);
      final covered = cost <= 0 ? null : saved / cost;
      areas.add(PanoramaArea(
          'emergency',
          'Reserva de emergência',
          saved + .005 >= target
              ? AreaLevel.good
              : covered != null && covered < 1
                  ? AreaLevel.act
                  : AreaLevel.look,
          '${money(saved)} de ${money(target)}',
          covered == null
              ? ''
              : saved <= 0
                  ? 'Um mês do seu custo fixo é ${money(cost)}: comece por ele.'
                  : 'Paga ${covered.toStringAsFixed(1).replaceAll('.', ',')} ${covered < 2 ? 'mês' : 'meses'} do seu custo fixo.'));
    }

    // Debts with a bank or a person.
    final borrowed = app.lended
        .where((l) => !l.isSettled && l.type == 'borrowed')
        .fold(0.0, (s, l) => s + l.amount);
    final debt = app.totalOutstandingLoanDebt + borrowed;
    final monthly = app.totalMonthlyLoanObligation;
    final heavy = room.income > 0 && monthly > room.income * .3;
    areas.add(debt <= .004
        ? const PanoramaArea('debts', 'Dívidas', AreaLevel.good,
            'Nenhuma cadastrada', 'Empréstimo fora do Nexo não aparece aqui.')
        : PanoramaArea(
            'debts',
            'Dívidas',
            heavy ? AreaLevel.act : AreaLevel.look,
            '${money(debt)} em aberto',
            monthly <= 0
                ? ''
                : 'Parcelas de ${money(monthly)} por mês${room.income <= 0 ? '' : ', ${(monthly / room.income * 100).round()}% da renda'}.'));

    // Money to receive that passed its day.
    final owedToMe =
        app.lended.where((l) => !l.isSettled && l.type != 'borrowed').toList();
    if (owedToMe.isNotEmpty) {
      final overdue = owedToMe
          .where((l) => l.dueDate != null && l.dueDate!.isBefore(today))
          .length;
      areas.add(PanoramaArea(
          'lended',
          'A receber de pessoas',
          overdue > 0 ? AreaLevel.look : AreaLevel.good,
          money(owedToMe.fold(0.0, (s, l) => s + l.amount)),
          overdue == 0
              ? ''
              : ptCount(
                  overdue, 'passou do combinado', 'passaram do combinado')));
    }

    // Investments.
    final positions =
        app.investmentPositions.where((p) => p.quantity > 0).toList();
    final invested = positions.fold(0, (s, p) => s + p.value) / 100;
    final maturing = [
      for (final p in positions)
        if (p.investment.earns?.maturity case final m?
            when !m.isBefore(today) && m.difference(today).inDays <= 30)
          p
    ];
    areas.add(positions.isEmpty
        ? const PanoramaArea('investments', 'Investimentos', AreaLevel.empty,
            'Nenhum cadastrado')
        : PanoramaArea(
            'investments',
            'Investimentos',
            maturing.isEmpty && missingTrades == 0
                ? AreaLevel.good
                : AreaLevel.look,
            money(invested),
            missingTrades > 0
                ? '${ptCount(missingTrades, 'movimento da corretora', 'movimentos da corretora')} para registrar em Carteira e bancos.'
                : maturing.isEmpty
                    ? ptCount(positions.length, 'investimento na carteira',
                        'investimentos na carteira')
                    : '${maturing.first.investment.name} vence em ${ptDate(maturing.first.investment.earns!.maturity!)}.'));

    // Other goals.
    final goals = [
      for (final g in app.savingsGoals)
        if (!g.isCompleted && g.id != reserve?.id) g
    ];
    if (goals.isNotEmpty) {
      final overdue = goals
          .where((g) =>
              g.targetDate != null &&
              g.targetDate!.isBefore(today) &&
              app.goalMissing(g) > .004)
          .length;
      areas.add(PanoramaArea(
          'goals',
          'Objetivos',
          overdue > 0 ? AreaLevel.look : AreaLevel.good,
          goals.length == 1
              ? '${goals.single.name}: ${(app.goalProgress(goals.single) * 100).floor()}%'
              : '${goals.length} em andamento',
          overdue > 0
              ? ptCount(overdue, 'passou da data', 'passaram da data')
              : ''));
    }

    // Where less could leave.
    final savings = SavingsFinder.of(
        now: now,
        recurring: app.recurring,
        transactions: app.transactions,
        metadata: app.transactionMetadata,
        toMain: (t) => app.convertToMain(
            t.amount,
            t.currency.isEmpty
                ? app.accountById(t.accountId)?.currency ?? currency
                : t.currency),
        convert: app.convertToMain,
        currencyOf: (r) => app.accountById(r.accountId)?.currency ?? currency);
    areas.add(PanoramaArea(
        'savings',
        'Onde economizar',
        savings.feesTotal > 0 || savings.rising.isNotEmpty
            ? AreaLevel.look
            : AreaLevel.good,
        '${money(savings.fixedMonthly / 100)} por mês em contas fixas',
        [
          if (savings.feesTotal > 0)
            '${money(savings.feesTotal / 100)} em juros, IOF e tarifas em 12 meses.',
          if (savings.rising.isNotEmpty)
            '${ptCount(savings.rising.length, 'categoria', 'categorias')} acima do costume.',
        ].join(' ')));

    // The company.
    final profile = app.settings.meiProfile;
    if (profile.isNotEmpty) {
      Set<String> ids(String key) =>
          {for (final v in (profile[key] as List? ?? const [])) '$v'};
      final mei = MeiYear.of(
          year: now.year,
          now: now,
          transactions: app.transactions,
          metadata: (id) => app.transactionMetadata[id],
          recurring: app.recurring,
          convert: app.convertToMain,
          currencyOf: (id) => app.accountById(id)?.currency ?? currency,
          categoryIds: ids('category_ids'),
          accountIds: ids('account_ids'),
          opened: DateTime.tryParse('${profile['opened_on'] ?? ''}'));
      final share = mei.projected / mei.ceiling;
      areas.add(PanoramaArea(
          'mei',
          'Teto do MEI',
          mei.over
              ? AreaLevel.act
              : share >= .8
                  ? AreaLevel.look
                  : AreaLevel.good,
          '${(share * 100).round()}% do teto até dezembro',
          'Entraram ${money(mei.received)} no ano.'));
    }

    // What the person wants to buy.
    final wishes = app.wishlist.where((w) => !w.isPurchased).toList();
    if (wishes.isEmpty) {
      areas.add(const PanoramaArea(
          'wishes',
          'Lista de desejos',
          AreaLevel.empty,
          'Vazia',
          'Anote o que quer comprar e o preço alvo.'));
    } else {
      final read = {
        for (final w in wishes)
          w: WishReading.of(w.research, (w.targetPrice * 100).round(), now)
      };
      final ready = [
        for (final e in read.entries)
          if (e.value.state == WishState.target) e.key.name
      ];
      final soon = [
        for (final e in read.entries)
          if (e.value.daysLeft case final d? when d <= 7) e.key.name
      ];
      areas.add(PanoramaArea(
          'wishes',
          'Lista de desejos',
          ready.isNotEmpty || soon.isNotEmpty ? AreaLevel.look : AreaLevel.good,
          ready.isNotEmpty
              ? '${ready.first} chegou no alvo'
              : ptCount(wishes.length, 'item', 'itens'),
          soon.isNotEmpty ? 'Prazo acabando: ${soon.first}.' : ''));
    }

    if (toReview > 0) {
      areas.add(PanoramaArea(
          'review',
          'Para revisar',
          AreaLevel.look,
          ptCount(toReview, 'movimento do banco', 'movimentos do banco'),
          'Sem revisar, os números acima ficam incompletos.'));
    }
    return Panorama(areas);
  }
}
