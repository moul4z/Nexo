import '../models/models.dart';
import 'card_limit_alerts.dart';
import 'cash_forecast.dart';

/// Opened when the person taps the weekly closing notification.
const weeklyReviewRoute = 'weekly_review';

/// One notice: what it says, when, and the screen a tap opens.
class ReminderPlan {
  const ReminderPlan(this.key, this.title, this.body, this.at,
      {this.route, this.urgent = false, this.line});
  final String key, title, body;
  final DateTime at;

  /// Screen to open on tap; null keeps the app on its current screen.
  final String? route;

  /// Due today, late, or money missing: shown on top of the screen.
  final bool urgent;

  /// How it reads inside a notice that gathers several.
  final String? line;

  /// Stable for the same event, so a new amount replaces the notice instead
  /// of adding another.
  int get id {
    var hash = 2166136261;
    for (final c in key.codeUnits) {
      hash = ((hash ^ c) * 16777619) & 0x7fffffff;
    }
    return 1000000000 + hash % 900000000;
  }

  /// What was scheduled; any change schedules it again.
  String get signature => '$key|$at|$title|$body|$route|$urgent';
}

/// How much a notice may tell. The default tells nothing about the person's
/// money: no names and no amounts.
class ReminderStyle {
  const ReminderStyle({this.names = false, this.money, this.accountName});
  final bool names;

  /// Formats an amount; null keeps amounts out.
  final String Function(double amount, String currency)? money;
  final String? Function(String accountId)? accountName;

  String? amount(double value, String currency) =>
      names ? money?.call(value.abs(), currency) : null;
  String? account(String id) => names ? accountName?.call(id) : null;
  String name(String value, String generic) {
    final clean = value.trim();
    if (!names || clean.isEmpty) return generic;
    return clean.length <= 40 ? clean : '${clean.substring(0, 39).trim()}…';
  }
}

/// The first day the money planned to go out is more than what there is.
class Shortfall {
  const Shortfall(this.date, this.balance, this.after);
  final DateTime date;
  final double balance;

  /// The largest payment of that day.
  final String after;
}

const _weekdays = ['seg', 'ter', 'qua', 'qui', 'sex', 'sáb', 'dom'];

/// "qua, 23/12".
String reminderDay(DateTime d) =>
    '${_weekdays[d.weekday - 1]}, ${'${d.day}'.padLeft(2, '0')}/${'${d.month}'.padLeft(2, '0')}';

/// The lines of a notice that lists things, at most [max].
String noticeLines(List<String> all, {int max = 5}) => [
      for (final l in all.take(max)) '• $l',
      if (all.length > max) 'e mais ${all.length - max}',
    ].join('\n');

String _iso(DateTime d) => d.toIso8601String().substring(0, 10);

String _when(int days) => switch (days) {
      0 => 'hoje',
      1 => 'amanhã',
      _ => 'em $days dias',
    };

String _sentence(List<String> parts) =>
    parts.where((p) => p.isNotEmpty).join(' ');

/// Title, body and the line used when several notices are gathered.
typedef _Text = (String title, String body, String line);

class ReminderPlanner {
  static const _horizon = Duration(days: 32);

  /// Days after the date on which something still open is remembered.
  static const followUps = [1, 3, 7, 14, 21, 28];

  /// [recurring]: the recurring entries by id, for the ones with a time of
  /// their own. [extra]: notices that do not come from the forecast.
  static List<ReminderPlan> build(
      CashForecast forecast, Map<String, dynamic> prefs, DateTime now,
      {ReminderStyle style = const ReminderStyle(),
      Map<String, RecurringPayment> recurring = const {},
      Shortfall? shortfall,
      List<String> weekPoints = const [],
      List<ReminderPlan> extra = const []}) {
    final plans = <ReminderPlan>[];
    final limit = now.add(_horizon);
    bool fits(DateTime at) => at.isAfter(now) && at.isBefore(limit);

    for (final e in forecast.events) {
      final type = switch (e.kind) {
        'closing' => 'closing',
        'invoice' => 'invoice',
        'recurring' => 'recurring',
        'transaction' => e.amount >= 0 ? 'income' : 'bills',
        _ => null
      };
      if (type == null) continue;
      final pay = e.amount > 0 && type != 'closing';
      // A pay that repeats follows the switch of the incomes too.
      if (prefs[type] != true && !(pay && prefs['income'] == true)) continue;

      final own = type == 'recurring' ? recurring[e.id] : null;
      final timed = own != null && own.reminderEnabled;
      final (hour, minute) = timed ? _time(own.reminderTime) : (9, 0);
      final settles = e.id.startsWith('investment:');
      final List<int> before;
      if (timed) {
        before = own.earlyReminderEnabled ? [2, 0] : [0];
      } else if (settles || pay) {
        before = [0];
      } else if (type == 'closing' || type == 'recurring') {
        before = [1, 0];
      } else {
        before = ((prefs['days'] as List?) ?? const [3, 1, 0]).cast<int>();
      }
      final key = '${e.kind}:${e.id}:${e.date.toIso8601String()}';
      void add(int offset, _Text text, {bool late = false}) {
        final at = DateTime(
            e.date.year, e.date.month, e.date.day - offset, hour, minute);
        if (!fits(at)) return;
        plans.add(ReminderPlan('$key:$offset', text.$1, text.$2, at,
            line: text.$3,
            route: _route(e, type),
            urgent: late || offset == 0 && type != 'closing' && !settles));
      }

      for (final days in before) {
        add(
            days,
            settles
                ? _settlement(e, days, pay, style)
                : type == 'closing'
                    ? _closing(e, days, forecast, style)
                    : pay
                        ? _income(e, days, style)
                        : _bill(e, type, days, style));
      }
      // Remembered until the person settles it; never settled by itself.
      if (type != 'closing' && !settles) {
        for (final days in followUps) {
          add(-days, _late(e, type, pay, style), late: true);
        }
      }
    }
    if (prefs['forecast'] == true && shortfall != null) {
      plans.addAll(_negative(shortfall, style).where((p) => fits(p.at)));
    }
    plans.addAll(extra.where((p) => fits(p.at)));
    return [
      ...gather(plans),
      if (prefs['weekly'] == true) ...weekly(prefs, now, points: weekPoints),
    ]..sort((a, b) => a.at.compareTo(b.at));
  }

  static (int, int) _time(String value) {
    final parts = value.split(':');
    return (
      (int.tryParse(parts.first) ?? 9).clamp(0, 23),
      (parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0).clamp(0, 59)
    );
  }

  static String _route(ForecastEvent e, String type) =>
      type == 'invoice' || type == 'closing'
          ? 'card:${e.accountId}:${_iso(e.cycleEnd ?? e.date)}'
          : e.id.startsWith('investment:')
              ? 'investments'
              : 'agenda';

  static String _line(String title, String? money) =>
      money == null ? title : '$title: $money';

  static _Text _settlement(
      ForecastEvent e, int days, bool pay, ReminderStyle style) {
    final money = style.amount(e.amount, e.currency);
    final account = style.account(e.accountId);
    final name = style.name(e.title, 'Uma operação de investimento');
    final title = '$name liquida ${_when(days)}';
    final where = account == null ? '' : ' ${pay ? 'em' : 'de'} $account';
    return (
      title,
      money == null
          ? 'O dinheiro se move na conta ligada ao investimento.'
          : '${pay ? 'Entram' : 'Saem'} $money$where.',
      _line(title, money)
    );
  }

  static _Text _closing(
      ForecastEvent e, int days, CashForecast forecast, ReminderStyle style) {
    final invoice = forecast.events
        .where((i) =>
            i.kind == 'invoice' &&
            i.accountId == e.accountId &&
            i.cycleEnd == e.cycleEnd)
        .firstOrNull;
    final total =
        invoice == null ? null : style.amount(invoice.amount, invoice.currency);
    final card = style.account(e.accountId);
    final name = card == null
        ? 'Um cartão'
        : card.toLowerCase().startsWith('cartão')
            ? card
            : 'O cartão $card';
    if (days > 0) {
      final title = '$name fecha ${_when(days)}';
      return (
        title,
        _sentence([
          if (total != null) 'A fatura deve fechar em $total.',
          'Compra feita a partir de ${reminderDay(e.date)} já cai na próxima.',
        ]),
        _line(title, total)
      );
    }
    final title = '$name fechou a fatura';
    return (
      title,
      _sentence([
        if (total != null)
          'Ficou em $total, com vencimento em ${reminderDay(invoice!.date)}.',
        'O que você comprar a partir de hoje cai na próxima.',
      ]),
      _line(title, total)
    );
  }

  static _Text _income(ForecastEvent e, int days, ReminderStyle style) {
    final money = style.amount(e.amount, e.currency);
    final account = style.account(e.accountId);
    final title =
        '${style.name(e.title, 'Um recebimento')} previsto para ${_when(days)}';
    return (
      title,
      _sentence([
        if (money != null) '$money${account == null ? '' : ' em $account'}.',
        'Confirme no Nexo quando cair.',
      ]),
      _line(title, money)
    );
  }

  static _Text _bill(
      ForecastEvent e, String type, int days, ReminderStyle style) {
    final money = style.amount(e.amount, e.currency);
    final account = style.account(e.accountId);
    final invoice = type == 'invoice';
    final title =
        '${style.name(e.title, invoice ? 'Uma fatura' : 'Um compromisso')} vence ${_when(days)}';
    final until = days > 1 ? ' até ${reminderDay(e.date)}' : '';
    return (
      title,
      _sentence([
        if (money != null)
          invoice
              ? '$money a pagar$until.'
              : '$money${account == null ? '' : ' de $account'}$until.',
        invoice
            ? 'Toque para ver a fatura e dar baixa.'
            : 'Toque para dar baixa quando pagar.',
      ]),
      _line(title, money)
    );
  }

  static _Text _late(
      ForecastEvent e, String type, bool pay, ReminderStyle style) {
    final money = style.amount(e.amount, e.currency);
    final account = style.account(e.accountId);
    final date = reminderDay(e.date);
    if (pay) {
      final title =
          '${style.name(e.title, 'Um recebimento')} ainda não foi confirmado';
      return (
        title,
        _sentence([
          money == null
              ? 'Era esperado em $date.'
              : 'Eram $money${account == null ? '' : ' em $account'}, esperados em $date.',
          'Confira se caiu e confirme no Nexo.',
        ]),
        _line(title, money)
      );
    }
    final title =
        '${style.name(e.title, type == 'invoice' ? 'Uma fatura' : 'Um compromisso')} está em aberto';
    return (
      title,
      _sentence([
        money == null ? 'Venceu em $date.' : '$money, vencimento em $date.',
        'Se já pagou, dê baixa no Nexo.',
      ]),
      _line(title, money)
    );
  }

  static List<ReminderPlan> _negative(Shortfall s, ReminderStyle style) {
    final money = style.names ? style.money?.call(s.balance, '') : null;
    final title = 'Pode faltar dinheiro em ${reminderDay(s.date)}';
    final after = s.after.isEmpty
        ? ''
        : ' depois de ${style.name(s.after, 'um pagamento')}';
    return [
      for (final days in const [14, 7, 3, 1, 0])
        ReminderPlan(
            'negative:${_iso(s.date)}:$days',
            title,
            _sentence([
              money == null
                  ? 'O que está previsto passa do que você tem em conta.'
                  : 'Com o que está previsto, as contas ficam em $money$after.',
              'Toque para ver a agenda.',
            ]),
            DateTime(s.date.year, s.date.month, s.date.day - days, 9),
            route: 'agenda',
            urgent: true)
    ];
  }

  /// Walks the forecast day by day. Null when the money is enough, or when
  /// it is already below zero today (the home screen shows it).
  static Shortfall? firstShortfall(CashForecast forecast, DateTime now,
      double Function(double amount, String currency) convert) {
    final today = DateTime(now.year, now.month, now.day);
    final byDay = <DateTime, List<ForecastEvent>>{};
    for (final e in forecast.events) {
      if (e.amount == 0) continue;
      final day = DateTime(e.date.year, e.date.month, e.date.day);
      (byDay[day.isBefore(today) ? today : day] ??= []).add(e);
    }
    var balance = forecast.current;
    if (balance < 0) return null;
    for (final day in byDay.keys.toList()..sort()) {
      ForecastEvent? largest;
      for (final e in byDay[day]!) {
        balance += convert(e.amount, e.currency);
        if (e.amount < 0 && (largest == null || e.amount < largest.amount)) {
          largest = e;
        }
      }
      if (balance < -.005) return Shortfall(day, balance, largest?.title ?? '');
    }
    return null;
  }

  /// Notices of the same moment become one, so the phone rings once.
  static List<ReminderPlan> gather(List<ReminderPlan> plans) {
    final moments = <DateTime, List<ReminderPlan>>{};
    for (final p in plans) {
      (moments[p.at] ??= []).add(p);
    }
    return [
      for (final MapEntry(key: at, value: all) in moments.entries)
        if (all.length == 1)
          all.single
        else
          ReminderPlan(
              'moment:${at.toIso8601String()}',
              // The one that matters most names the notice.
              '${(all.where((p) => p.urgent).firstOrNull ?? all.first).title}'
                  ' e mais ${all.length - 1}',
              noticeLines([
                for (final p in all)
                  if (p.urgent) p.line ?? p.title,
                for (final p in all)
                  if (!p.urgent) p.line ?? p.title,
              ], max: 6),
              at,
              route: 'agenda',
              urgent: all.any((p) => p.urgent)),
    ];
  }

  /// The last days to buy something with a deadline.
  static List<ReminderPlan> wishes(
          List<WishlistItem> wishlist, ReminderStyle style) =>
      [
        for (final w in wishlist)
          if (!w.isPurchased && w.research.deadline != null)
            for (final left in const [3, 0])
              ReminderPlan(
                  'wish:${w.id}:${_iso(w.research.deadline!)}:$left',
                  left == 0
                      ? '${style.name(w.name, 'Um desejo')}: o prazo é hoje'
                      : '${style.name(w.name, 'Um desejo')}: faltam $left dias',
                  'Veja o melhor preço encontrado na lista de desejos.',
                  DateTime(
                      w.research.deadline!.year,
                      w.research.deadline!.month,
                      w.research.deadline!.day - left,
                      9),
                  route: 'wishlist')
      ];

  /// The summary of the week: the next Sundays at the chosen time (22:00
  /// default). [points] is what asks for attention today; it only goes in
  /// the next notice, because the others are scheduled again before then.
  static List<ReminderPlan> weekly(Map<String, dynamic> prefs, DateTime now,
      {List<String> points = const []}) {
    final time = '${prefs['weeklyTime'] ?? '22:00'}'.split(':');
    final hour = (int.tryParse(time.first) ?? 22).clamp(0, 23);
    final minute =
        (time.length > 1 ? int.tryParse(time[1]) ?? 0 : 0).clamp(0, 59);
    final weekday =
        ((prefs['weeklyDay'] as int?) ?? DateTime.sunday).clamp(1, 7);
    var day =
        DateTime(now.year, now.month, now.day + (weekday - now.weekday) % 7);
    final plans = <ReminderPlan>[];
    while (plans.length < 4) {
      final at = DateTime(day.year, day.month, day.day, hour, minute);
      if (at.isAfter(now)) {
        plans.add(ReminderPlan(
            'weekly:${at.toIso8601String()}',
            'Resumo da semana',
            plans.isEmpty && points.isNotEmpty
                ? noticeLines(points)
                : 'Toque para ver como está cada parte do seu dinheiro.',
            at,
            route: weeklyReviewRoute));
      }
      day = DateTime(day.year, day.month, day.day + 7);
    }
    return plans;
  }

  /// A subscription that will not fit in what is left of the card's limit.
  static List<ReminderPlan> limits(
      List<CardLimitAlert> alerts, ReminderStyle style) {
    final plans = <ReminderPlan>[];
    for (final a in alerts) {
      final card = style.account(a.card.id);
      final charge = style.amount(a.amount, a.card.currency);
      final free = style.amount(a.free, a.card.currency);
      final day = reminderDay(a.date);
      for (final days in const [3, 1]) {
        plans.add(ReminderPlan(
            'limit:${a.card.id}:${a.charge.id}:${_iso(a.date)}:$days',
            '${style.name(a.charge.name, 'Uma cobrança')} pode não passar no cartão${card == null ? '' : ' $card'}',
            charge == null || free == null
                ? 'O limite livre é menor que a cobrança de $day.'
                : 'São $charge em $day, com $free livres no limite.',
            DateTime(a.date.year, a.date.month, a.date.day - days, 9),
            route: 'card:${a.card.id}',
            urgent: true));
      }
    }
    return plans;
  }

  /// Money lent or owed with a date agreed.
  static List<ReminderPlan> people(
      {required List<LendedMoney> lended,
      required String Function(String personId) personName,
      required String currency,
      required ReminderStyle style}) {
    final plans = <ReminderPlan>[];
    for (final l in lended) {
      final due = l.dueDate;
      if (l.isSettled || due == null) continue;
      final lent = l.type == 'lent';
      final person = personName(l.personId);
      final money = style.amount(l.amount, currency);
      final (hour, minute) = l.reminderEnabled ? _time(l.reminderTime) : (9, 0);
      for (final late in const [0, 1, 7, 14, 28]) {
        final title = lent
            ? '${style.name(person, 'Alguém')} ${late == 0 ? 'ficou de te pagar hoje' : 'ainda não te pagou'}'
            : '${late == 0 ? 'Hoje é o dia de pagar' : 'Falta pagar'} ${style.name(person, 'o que você deve')}';
        plans.add(ReminderPlan(
            'lended:${l.id}:${_iso(due)}:$late',
            title,
            _sentence([
              if (money != null) '$money.',
              if (late > 0) 'O combinado era ${reminderDay(due)}.',
              'Se já ${lent ? 'recebeu' : 'pagou'}, dê baixa no Nexo.',
            ]),
            DateTime(due.year, due.month, due.day + late, hour, minute),
            line: _line(title, money),
            route: 'lended',
            urgent: true));
      }
    }
    return plans;
  }

  /// The next instalment of each loan with a reminder.
  static List<ReminderPlan> loans(
      {required List<Loan> loans,
      required List<LoanPayment> payments,
      required DateTime now,
      required ReminderStyle style}) {
    final plans = <ReminderPlan>[];
    for (final l in loans) {
      if (!l.reminderEnabled || l.isSettled) continue;
      final (hour, minute) = _time(l.reminderTime);
      for (var ahead = 0; ahead < 2; ahead++) {
        final last = DateTime(now.year, now.month + ahead + 1, 0).day;
        final at = DateTime(now.year, now.month + ahead,
            l.reminderDay.clamp(1, last), hour, minute);
        final paid = payments.any((p) =>
            p.loanId == l.id &&
            p.date.year == at.year &&
            p.date.month == at.month);
        if (paid || !at.isAfter(now)) continue;
        final title =
            'Parcela de ${style.name(l.name, 'empréstimo')} vence hoje';
        final money = style.amount(l.monthlyPayment, l.currency);
        plans.add(ReminderPlan(
            'loan:${l.id}:${_iso(at)}',
            title,
            _sentence([
              if (money != null) '$money.',
              'Toque para registrar o pagamento.',
            ]),
            at,
            line: _line(title, money),
            route: 'loans',
            urgent: true));
        break;
      }
    }
    return plans;
  }

  /// A fixed-income deposit that reaches its date.
  static List<ReminderPlan> maturities(
          List<({String id, String name, DateTime date})> deposits,
          ReminderStyle style) =>
      [
        for (final d in deposits)
          for (final days in const [3, 0])
            ReminderPlan(
                'maturity:${d.id}:${_iso(d.date)}:$days',
                '${style.name(d.name, 'Um investimento')} vence ${_when(days)}',
                'Depois de ${reminderDay(d.date)} ele para de render. Registre o resgate e decida onde reaplicar.',
                DateTime(d.date.year, d.date.month, d.date.day - days, 9),
                route: 'investments',
                urgent: days == 0),
      ];
}
