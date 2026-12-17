import 'package:shared_preferences/shared_preferences.dart';

import '../providers/app_provider.dart';
import '../utils/finance_input.dart';
import 'budget_insights.dart';
import 'envelopes.dart';
import 'financial_reminders.dart';
import 'platform_capabilities.dart';
import 'spendable.dart';
import 'wish_research.dart';

/// The income the spending types share: the one the person typed, or the
/// fixed income of the cycle.
double envelopeReferenceIncome(AppProvider app, DateTime now) {
  if (app.settings.referenceIncome > 0) return app.settings.referenceIncome;
  return spendable(
    transactions: app.transactions,
    metadata: app.transactionMetadata,
    recurring: app.recurring,
    goals: app.savingsGoals,
    toMain: (t) => app.convertToMain(
        t.amount,
        t.currency.isEmpty
            ? app.accountById(t.accountId)?.currency ?? app.settings.currency
            : t.currency),
    convert: app.convertToMain,
    currencyOf: (r) =>
        app.accountById(r.accountId)?.currency ?? app.settings.currency,
    now: now,
  ).fixedIncome;
}

/// A limit that is close or passed, or a goal reached.
class BudgetNotice {
  const BudgetNotice(this.key, this.level, this.title, this.body, this.route);

  /// What it is about and since when ("budget:id:2026-12-01").
  final String key, title, body, route;

  /// 80 near the limit, 100 past it (or goal reached).
  final int level;
}

/// Budgets, spending types and goals: each limit is told once when it gets
/// to 80% and once when it passes, in each period, wherever the entry came
/// from (typed here, by Claude, by the bank or on the other device).
abstract final class BudgetNotices {
  static const toldKey = 'nexo_budget_notices_v1';
  static const near = .8;

  /// Wishes whose recent price is at the target and the lowest so far.
  static List<BudgetNotice> wishes(
      AppProvider app, DateTime now, ReminderStyle style) {
    final out = <BudgetNotice>[];
    for (final w in app.wishlist) {
      if (w.isPurchased || w.targetPrice <= 0) continue;
      final r = WishReading.of(w.research, (w.targetPrice * 100).round(), now);
      final best = r.best;
      if (r.state != WishState.target || best!.total > r.lowest!.total) {
        continue;
      }
      final total = style.amount(best.total / 100, app.settings.currency);
      out.add(BudgetNotice(
          'wish:${w.id}:${best.total}',
          100,
          '${style.name(w.name, 'Um desejo')} chegou no preço alvo',
          total == null
              ? 'Toque para ver na lista de desejos.'
              : '$total em ${best.store}, com frete e cupom. Visto em ${reminderDay(best.date)}.',
          'wishlist'));
    }
    return out;
  }

  static List<BudgetNotice> current(
      AppProvider app, DateTime now, ReminderStyle style) {
    final out = <BudgetNotice>[];
    final currency = app.settings.currency;
    void limit(String key, String label, String generic, double spent,
        double planned, DateTime end) {
      if (planned <= 0 || spent < planned * near) return;
      final over = spent > planned + .005;
      final name = style.name(label, generic);
      final used = style.amount(spent, currency);
      final total = style.amount(planned, currency);
      final left = style.amount(planned - spent, currency);
      final last = DateTime(end.year, end.month, end.day - 1);
      out.add(BudgetNotice(
          key,
          over ? 100 : 80,
          over
              ? '$name passou do limite'
              : '$name já usou ${(spent / planned * 100).floor()}% do limite',
          used == null
              ? 'Toque para ver no Orçamento.'
              : over
                  ? 'Foram $used de $total, $left a mais. O período vai até ${reminderDay(last)}.'
                  : 'Foram $used de $total. Restam $left até ${reminderDay(last)}.',
          'budget'));
    }

    for (final b in app.budgets) {
      final window = budgetWindow(b, now, weekStart: app.settings.weekStart);
      limit('budget:${b.id}:${ptDate(window.start)}', app.budgetName(b),
          'Um orçamento', app.budgetSpent(b), app.budgetLimit(b), window.end);
    }
    final month = DateTime(now.year, now.month);
    final report = envelopeReport(
        categories: app.categories,
        transactions: app.transactions,
        metadata: app.transactionMetadata,
        contributions: app.savingsContributions,
        investedCents: 0,
        shares: app.settings.envelopeShares,
        referenceIncome: envelopeReferenceIncome(app, now),
        toMain: (t) => app.convertToMain(
            t.amount,
            t.currency.isEmpty
                ? app.accountById(t.accountId)?.currency ?? currency
                : t.currency),
        now: now);
    for (final l in report.lines) {
      // Saving and investing past the share is the point, not a problem.
      if (l.def.id == 'goals' || l.def.id == 'freedom') continue;
      limit('type:${l.def.id}:${ptDate(month)}', l.def.name, 'Um tipo de gasto',
          l.spent, l.planned, DateTime(now.year, now.month + 1));
    }
    for (final g in app.savingsGoals) {
      if (g.targetAmount <= 0 || g.currentAmount + .005 < g.targetAmount) {
        continue;
      }
      final total = style.amount(g.targetAmount, g.currency);
      out.add(BudgetNotice(
          'goal:${g.id}:${g.targetAmount}',
          100,
          'Objetivo alcançado: ${style.name(g.name, 'uma meta')}',
          total == null
              ? 'Toque para ver o objetivo.'
              : 'Você juntou os $total planejados.',
          'goals'));
    }
    return out;
  }

  /// What was not told yet. [told] holds "key|level".
  static List<BudgetNotice> fresh(List<BudgetNotice> all, Set<String> told) => [
        for (final n in all)
          if (!told.contains('${n.key}|${n.level}') &&
              !told.contains('${n.key}|100'))
            n
      ];

  /// After any change of the data. Several at once become one notice.
  static Future<void> afterChange(AppProvider app,
      {DateTime? now,
      Future<void> Function(int id, String title, String body, String route)?
          send}) async {
    if (send == null && !PlatformCapabilities.scheduledNotifications) return;
    if (app.settings.currency.isEmpty) return;
    final wishesOn =
        (await FinancialReminders.instance.preferences())['wishes'] == true;
    if (!app.settings.budgetAlertsEnabled && !wishesOn) return;
    final clock = now ?? DateTime.now();
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(toldKey);
    final told = {...?saved};
    final style = await FinancialReminders.styleFor(app);
    final all = [
      if (app.settings.budgetAlertsEnabled) ...current(app, clock, style),
      if (wishesOn) ...wishes(app, clock, style),
    ];
    // Goals reached before the notices existed are not news.
    if (saved == null) {
      told.addAll([
        for (final n in all)
          if (n.route == 'goals') '${n.key}|${n.level}'
      ]);
    }
    final news = fresh(all, told);
    if (news.isEmpty && saved != null) return;
    told.addAll([for (final n in news) '${n.key}|${n.level}']);
    final list = told.toList();
    await prefs.setStringList(
        toldKey, list.length > 300 ? list.sublist(list.length - 300) : list);
    if (news.isEmpty) return;
    final single = news.length == 1 ? news.single : null;
    final title = single?.title ?? '${news.length} avisos para ver';
    final body = single?.body ?? noticeLines([for (final n in news) n.title]);
    final routes = {for (final n in news) n.route};
    final route = routes.length == 1 ? routes.single : 'budget';
    final id = 7200 + (news.first.key.hashCode & 0x3f);
    if (send != null) return send(id, title, body, route);
    await FinancialReminders.instance.plugin.show(
        id, title, body, FinancialReminders.details(body, urgent: true),
        payload: route);
  }
}
