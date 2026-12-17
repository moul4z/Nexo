import 'dart:async';
import 'dart:convert';
import 'platform_capabilities.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;
import 'time_zones.dart';
import '../providers/app_provider.dart';
import '../database/db_helper.dart';
import '../investments/investment_repository.dart';
import '../theme/app_theme.dart';
import 'budget_notices.dart';
import 'card_limit_alerts.dart';
import 'cash_forecast.dart';
import 'panorama.dart';
import 'reminder_planner.dart';

export 'reminder_planner.dart';

class FinancialReminders {
  static final instance = FinancialReminders();
  final plugin = FlutterLocalNotificationsPlugin();
  Timer? _debounce;
  bool _running = false;
  Completer<void>? _completion;
  String? lastError;

  /// Everything on: the person turns off what is noise. "amounts" says
  /// whether the notices carry names and amounts.
  static const defaults = <String, dynamic>{
    'v': 2,
    'bills': true,
    'income': true,
    'recurring': true,
    'closing': true,
    'invoice': true,
    'forecast': true,
    'limit': true,
    'people': true,
    'maturity': true,
    'wishes': true,
    'weekly': true,
    'amounts': true,
    'weeklyTime': '22:00',
    'days': [3, 1, 0]
  };

  final _routes = StreamController<String>.broadcast();

  /// Screens requested by tapping a financial reminder.
  Stream<String> get routes => _routes.stream;

  /// Registers the tap handler once, after every other notification service
  /// initialized the shared plugin. Returns the route that launched the app.
  Future<String?> listenToTaps() async {
    if (!PlatformCapabilities.scheduledNotifications) return null;
    try {
      await plugin.initialize(
          const InitializationSettings(
              android: AndroidInitializationSettings('ic_notification')),
          onDidReceiveNotificationResponse: (response) {
        final payload = response.payload;
        if (payload != null && _known(payload)) _routes.add(payload);
      });
      final launch = await plugin.getNotificationAppLaunchDetails();
      final payload = launch?.notificationResponse?.payload;
      return launch?.didNotificationLaunchApp == true &&
              payload != null &&
              _known(payload)
          ? payload
          : null;
    } catch (_) {
      return null;
    }
  }

  /// Screens a notification may open (see reminderScreen).
  static bool _known(String payload) => const [
        weeklyReviewRoute,
        'notification_inbox',
        'agenda',
        'card:',
        'budget',
        'goals',
        'investments',
        'lended',
        'loans',
        'bank_connections',
        'claude_history',
        'wishlist',
      ].any(payload.startsWith);

  Future<Map<String, dynamic>> preferences() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString('nexo_reminders');
    if (raw == null) return {...defaults};
    final saved = Map<String, dynamic>.from(jsonDecode(raw));
    // Before 1.20.1 every switch came off and the notices said nothing:
    // they start on once; the chosen days and time stay.
    if (saved['v'] != 2) saved.removeWhere((_, v) => v is bool);
    return {...defaults, ...saved, 'v': 2};
  }

  /// What the notices may tell: names and amounts unless the person turned
  /// them off, and no amounts while the balances are hidden in the app.
  static Future<ReminderStyle> styleFor(AppProvider app) async {
    final prefs = await instance.preferences();
    if (prefs['amounts'] != true) return const ReminderStyle();
    return ReminderStyle(
        names: true,
        money: app.settings.hideBalance
            ? null
            : (v, currency) => formatAmount(
                v, currency.isEmpty ? app.settings.currency : currency),
        accountName: (id) => app.accountById(id)?.name);
  }

  Future<void> save(Map<String, dynamic> values, AppProvider app) async {
    await (await SharedPreferences.getInstance())
        .setString('nexo_reminders', jsonEncode(values));
    await refresh(app);
  }

  void requestRefresh(AppProvider app) {
    if (!PlatformCapabilities.scheduledNotifications) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), () => refresh(app));
  }

  Future<void> refresh(AppProvider app) async {
    if (!PlatformCapabilities.scheduledNotifications) return;
    if (_running) {
      await _completion!.future;
      return refresh(app);
    }
    _running = true;
    _completion = Completer<void>();
    try {
      final p = await SharedPreferences.getInstance();
      final now = DateTime.now();
      final plans = await upcoming(app, now: now);
      final old = Map<String, dynamic>.from(
          jsonDecode(p.getString('nexo_reminder_jobs') ?? '{}'));
      final wanted = {for (final plan in plans) '${plan.id}': plan};
      for (final id in old.keys.where((id) => !wanted.containsKey(id))) {
        await plugin.cancel(int.parse(id));
      }
      ensureTimeZones();
      for (final entry in wanted.entries) {
        if (old[entry.key] == entry.value.signature) continue;
        await _schedule(entry.value);
      }
      await p.setString(
          'nexo_reminder_jobs',
          jsonEncode(
              {for (final e in wanted.entries) e.key: e.value.signature}));
      await BudgetNotices.afterChange(app, now: now);
      lastError = null;
    } catch (_) {
      lastError =
          'Não foi possível atualizar os lembretes. Confira a permissão de notificações.';
    } finally {
      _running = false;
      _completion!.complete();
    }
  }

  /// The notices of the next 31 days, in order. Reads only: the screen uses
  /// it to show what is coming, on the PC too.
  Future<List<ReminderPlan>> upcoming(AppProvider app, {DateTime? now}) async {
    final clock = now ?? DateTime.now();
    final prefs = await preferences();
    final style = await styleFor(app);
    final db = await DBHelper.database;
    final payments = await db.query('card_invoice_payments');
    final forecast = CashForecast.calculate(
        now: clock,
        until: clock.add(const Duration(days: 31)),
        accounts: app.accounts,
        transactions: app.transactions,
        recurring: app.recurring,
        metadata: app.transactionMetadata,
        invoicePayments: payments,
        convert: app.convertToMain);
    final byId = {for (final r in app.recurring) r.id: r};
    // Only the next actionable occurrence can need the person.
    final events = forecast.events.where((e) {
      if (e.kind != 'recurring') return true;
      final next = byId[e.id]?.nextActionDate;
      return next != null &&
          DateTime(next.year, next.month, next.day) == e.date;
    }).toList();
    var deposits = <({String id, String name, DateTime date})>[];
    if (prefs['maturity'] == true) {
      try {
        deposits = [
          for (final p in await InvestmentRepository().load())
            if (p.quantity > 0 && p.investment.earns?.maturity != null)
              (
                id: p.investment.id,
                name: p.investment.name,
                date: p.investment.earns!.maturity!
              )
        ];
      } catch (_) {} // No portfolio yet: nothing matures.
    }
    var points = const <String>[];
    if (prefs['weekly'] == true && style.names) {
      try {
        final panorama = await Panorama.load(app, now: clock, money: (v) {
          final shown = style.amount(v, app.settings.currency);
          return shown == null ? 'valor oculto' : '${v < 0 ? '-' : ''}$shown';
        });
        points = [
          for (final a in panorama.attention) '${a.title}: ${a.headline}'
        ];
      } catch (_) {} // The notice goes without the list.
    }
    String person(String id) =>
        app.lendedPeople.where((p) => p.id == id).firstOrNull?.name ?? '';
    return ReminderPlanner.build(
        CashForecast(
            forecast.current, forecast.projected, events, forecast.warnings),
        prefs,
        clock,
        style: style,
        recurring: byId,
        weekPoints: points,
        shortfall:
            ReminderPlanner.firstShortfall(forecast, clock, app.convertToMain),
        extra: [
          if (prefs['limit'] == true)
            ...ReminderPlanner.limits(
                cardLimitAlerts(
                    accounts: app.accounts,
                    recurring: app.recurring,
                    now: clock),
                style),
          if (prefs['people'] == true) ...[
            ...ReminderPlanner.people(
                lended: app.lended,
                personName: person,
                currency: app.settings.currency,
                style: style),
            ...ReminderPlanner.loans(
                loans: app.loans,
                payments: app.loanPayments,
                now: clock,
                style: style),
          ],
          ...ReminderPlanner.maturities(deposits, style),
          if (prefs['wishes'] == true)
            ...ReminderPlanner.wishes(app.wishlist, style),
        ]);
  }

  static NotificationDetails details(String body, {bool urgent = false}) =>
      NotificationDetails(
          android: AndroidNotificationDetails(
              urgent ? 'nexo_due_today' : 'nexo_financial_reminders',
              urgent ? 'Vence hoje e em aberto' : 'Lembretes financeiros',
              channelDescription: urgent
                  ? 'O que vence hoje, o que ficou em aberto, limites e falta de dinheiro prevista'
                  : 'Próximos vencimentos, fechamento de cartão e fechamento semanal',
              styleInformation: BigTextStyleInformation(body),
              category: AndroidNotificationCategory.reminder,
              visibility: NotificationVisibility.private,
              importance:
                  urgent ? Importance.high : Importance.defaultImportance,
              priority: urgent ? Priority.high : Priority.defaultPriority));

  Future<void> _schedule(ReminderPlan plan) async {
    Future<void> at(AndroidScheduleMode mode) => plugin.zonedSchedule(
        plan.id,
        plan.title,
        plan.body,
        tz.TZDateTime.from(plan.at.toUtc(), tz.UTC),
        details(plan.body, urgent: plan.urgent),
        payload: plan.route,
        androidScheduleMode: mode,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime);
    try {
      await at(AndroidScheduleMode.exactAllowWhileIdle);
    } on PlatformException {
      // Without the permission for exact alarms: around the time.
      await at(AndroidScheduleMode.inexactAllowWhileIdle);
    }
  }

  /// Shows now what the next notice will look like.
  Future<void> showSample(AppProvider app) async {
    if (!PlatformCapabilities.scheduledNotifications) return;
    final next = (await upcoming(app)).firstOrNull;
    final title = next?.title ?? 'Os avisos do Nexo chegam assim';
    final body = next?.body ?? 'Nada previsto para os próximos 31 dias.';
    await plugin.show(
        7300, title, body, details(body, urgent: next?.urgent ?? false),
        payload: next?.route);
  }
}
