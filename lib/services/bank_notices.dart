import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/finance_input.dart';
import 'financial_reminders.dart';
import 'inbox_reconciler.dart';
import 'platform_capabilities.dart';
import 'pluggy_inbox.dart';
import 'reconciliation.dart';

/// Shows one local notification: id, title, body, the route a tap opens.
typedef NoticeSender = Future<void> Function(
    int id, String title, String body, String route);

/// Notices of the bank pass made with the app closed (Android): what the
/// app registered by itself (SEC-08), what arrived from the banks and waits
/// for the person, and a connection that needs to be renewed. With the app
/// open the person sees "Para revisar"; Windows has no notifications.
abstract final class BankNotices {
  static const autoKey = 'nexo_notice_auto_v1';
  static const morningKey = 'nexo_notice_morning_v1';
  static const _seenKey = 'nexo_notice_seen_v1';
  static const _banksKey = 'nexo_notice_banks_v1';
  static const connectionsRoute = 'bank_connections';
  static const inboxRoute = 'notification_inbox';
  static const autoId = 7301, morningId = 7302, connectionId = 7303;

  static Future<bool> autoEnabled() async =>
      (await SharedPreferences.getInstance()).getBool(autoKey) ?? true;
  static Future<void> setAutoEnabled(bool on) async =>
      (await SharedPreferences.getInstance()).setBool(autoKey, on);
  static Future<bool> morningEnabled() async =>
      (await SharedPreferences.getInstance()).getBool(morningKey) ?? true;
  static Future<void> setMorningEnabled(bool on) async =>
      (await SharedPreferences.getInstance()).setBool(morningKey, on);

  /// The route of movements of one day: "Para revisar" on that day.
  static String dayRoute(DateTime day) =>
      '$inboxRoute:${DateFormat('yyyy-MM-dd').format(day)}';

  /// The day a route asks for, or null for the whole list.
  static DateTime? dayOf(String route) {
    if (!route.startsWith('$inboxRoute:')) return null;
    return DateTime.tryParse(route.substring(inboxRoute.length + 1));
  }

  static String _movement(PendingMovement m, ReminderStyle style) {
    final name = style.name(m.description, 'Um movimento');
    final money = style.amount(m.amountCents / 100, 'BRL');
    if (money == null) return name;
    return '$name, ${m.direction == 'in' || m.kind == 'income' ? '+' : ''}$money';
  }

  /// After a pass with the app closed. [started]: when the pass began, so
  /// only what this pass registered is told.
  static Future<void> afterPass(InboxState state,
      {required DateTime started,
      DateTime? now,
      NoticeSender? send,
      ReminderStyle style = const ReminderStyle()}) async {
    if (send == null && !PlatformCapabilities.scheduledNotifications) return;
    final notify = send ?? _show;
    final clock = now ?? DateTime.now();
    final created = [
      for (final r in state.resolved)
        if (r.created && !r.at.isBefore(started)) r
    ];
    if (created.isNotEmpty && await autoEnabled()) {
      await notify(
          autoId,
          'O Nexo lançou ${ptCount(created.length, 'movimento')} do banco',
          style.names
              ? '${noticeLines([
                      for (final r in created)
                        [
                          style.name(r.description, 'Um movimento'),
                          style.amount(r.amountCents / 100, 'BRL')
                        ].whereType<String>().join(', ')
                    ])}\nToque para conferir ou desfazer.'
              : 'Toque para conferir ou desfazer.',
          inboxRoute);
    }
    // At night it waits for the morning.
    if (clock.hour < 7 || clock.hour >= 22 || !await morningEnabled()) return;
    final prefs = await SharedPreferences.getInstance();
    final waiting = [
      for (final m in state.matches)
        if (!m.automatic) m.movement
    ];
    final seen = {...?prefs.getStringList(_seenKey)};
    final news = waiting.where((m) => !seen.contains(m.id)).toList();
    // Only what still waits is remembered: the list never grows.
    await prefs.setStringList(_seenKey, [for (final m in waiting) m.id]);
    if (news.isEmpty) return;
    final days = {for (final m in news) dayRoute(m.occurredAt)};
    await notify(
        morningId,
        news.length == 1
            ? '${_movement(news.single, style)}: falta lançar'
            : '${news.length} movimentos do banco para revisar',
        news.length == 1
            ? 'Chegou do banco, de ${reminderDay(news.single.occurredAt)}. Toque para confirmar.'
            : style.names
                ? noticeLines([for (final m in news) _movement(m, style)])
                : 'Toque para revisar e confirmar.',
        days.length == 1 ? days.single : inboxRoute);
  }

  /// A bank that stopped sending, or is about to: told when it happens and
  /// again every week until it is renewed.
  static Future<void> connections(List<PluggyItem> items,
      {DateTime? now, NoticeSender? send}) async {
    if (send == null && !PlatformCapabilities.scheduledNotifications) return;
    final clock = now ?? DateTime.now();
    final prefs = await SharedPreferences.getInstance();
    final told = {
      for (final e in prefs.getStringList(_banksKey) ?? const <String>[])
        if (e.split('|') case [final id, final state, final at])
          id: (state, DateTime.tryParse(at))
    };
    final keep = <String>[];
    final news = <PluggyItem>[];
    for (final i in items) {
      if (i.state != 'reconnect' && i.state != 'expiring') continue;
      final (state, at) = told[i.itemId] ?? ('', null);
      final again =
          state != i.state || at == null || clock.difference(at).inDays >= 7;
      if (again) news.add(i);
      keep.add(
          '${i.itemId}|${i.state}|${(again ? clock : at).toIso8601String()}');
    }
    await prefs.setStringList(_banksKey, keep);
    if (news.isEmpty) return;
    String title(PluggyItem i) => i.state == 'reconnect'
        ? '${i.label} parou de enviar dados'
        : 'A autorização do ${i.label} está acabando';
    await (send ?? _show)(
        connectionId,
        news.length == 1
            ? title(news.single)
            : '${news.length} bancos precisam de atenção',
        news.length == 1
            ? news.single.message
            : noticeLines([for (final i in news) title(i)]),
        connectionsRoute);
  }

  /// In the closed app's isolate the plugin was not started by the screens.
  static Future<void> _show(
      int id, String title, String body, String route) async {
    final plugin = FinancialReminders.instance.plugin;
    await plugin.initialize(const InitializationSettings(
        android: AndroidInitializationSettings('ic_notification')));
    await plugin.show(
        id,
        title,
        body,
        NotificationDetails(
            android: AndroidNotificationDetails(
                'nexo_bank_notices', 'Movimentos do banco',
                channelDescription:
                    'O que chegou dos bancos, o que o Nexo lançou sozinho e conexões a renovar',
                styleInformation: BigTextStyleInformation(body),
                visibility: NotificationVisibility.private,
                importance: Importance.defaultImportance)),
        payload: route);
  }
}
