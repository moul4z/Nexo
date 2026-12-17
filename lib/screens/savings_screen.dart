import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/app_provider.dart';
import '../services/savings_finder.dart';
import '../theme/app_theme.dart';
import '../widgets/nexo_ui.dart';
import 'analysis_screen.dart';
import 'recurring_detail_screen.dart';

/// What the app found, with the person's own currency and accounts.
SavingsFinder savingsOf(AppProvider app, DateTime now) => SavingsFinder.of(
    now: now,
    recurring: app.recurring,
    transactions: app.transactions,
    metadata: app.transactionMetadata,
    toMain: (t) => app.convertToMain(
        t.amount,
        t.currency.isEmpty
            ? app.accountById(t.accountId)?.currency ?? app.settings.currency
            : t.currency),
    convert: app.convertToMain,
    currencyOf: (r) =>
        app.accountById(r.accountId)?.currency ?? app.settings.currency);

/// Fixed bills by month and year, what banks charged, categories over their
/// usual and the cost of converting a pay. Nothing is cancelled here.
class SavingsScreen extends StatelessWidget {
  const SavingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final theme = Theme.of(context);
    final s = savingsOf(app, DateTime.now());
    String money(int cents) => formatShown(
        cents / 100, app.settings.currency, app.settings.hideBalance);
    String full(double v) =>
        formatShown(v, app.settings.currency, app.settings.hideBalance);
    return Scaffold(
        appBar: AppBar(title: const Text('Onde economizar')),
        body: ListView(padding: pagePadding(context), children: [
          Row(children: [
            Expanded(
                child: NexoStatPill(
                    label: 'Contas fixas por mês',
                    value: money(s.fixedMonthly))),
            const SizedBox(width: NexoSpace.sm),
            Expanded(
                child: NexoStatPill(
                    label: 'No ano', value: money(s.fixedMonthly * 12))),
          ]),
          const SizedBox(height: NexoSpace.lg),
          const NexoSectionTitle('Juros, IOF e tarifas em 12 meses'),
          if (s.fees.isEmpty)
            const Text('Nada encontrado nos seus lançamentos.')
          else ...[
            for (final e in SavingsFinder.feeKinds.entries)
              if (s.fees[e.key] case final value?)
                ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(e.value),
                    trailing:
                        Text(money(value), style: theme.textTheme.titleSmall)),
            Text(
                'Juros e multas somem pagando a fatura inteira e no dia. Tarifa de conta se negocia ou se evita com conta sem tarifa.',
                style: theme.textTheme.bodySmall),
          ],
          if (s.conversion.isNotEmpty) ...[
            const SizedBox(height: NexoSpace.lg),
            const NexoSectionTitle('Custo de converter moeda'),
            for (final c in s.conversion)
              ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(c.recurring.name),
                  subtitle: Text(
                      '${money(c.monthly * 12)} por ano entre a cotação e o que chega'),
                  trailing: Text('${money(c.monthly)} por mês',
                      style: theme.textTheme.titleSmall),
                  onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => RecurringDetailScreen(
                              recurring: c.recurring, fmt: full)))),
          ],
          if (s.rising.isNotEmpty) ...[
            const SizedBox(height: NexoSpace.lg),
            const NexoSectionTitle('Acima do seu costume'),
            for (final r in s.rising.take(5))
              ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                      app.categoryById(r.categoryId)?.name ?? 'Sem categoria'),
                  subtitle: Text(
                      '${money(r.now)} em 30 dias; o costume é ${money(r.usual)}'),
                  trailing: Text('+${money(r.now - r.usual)}',
                      style: theme.textTheme.titleSmall
                          ?.copyWith(color: NexoTones.expense(context))),
                  onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => const AnalysisScreen()))),
          ],
          const SizedBox(height: NexoSpace.lg),
          const NexoSectionTitle('Contas fixas, da maior para a menor'),
          if (s.fixed.isEmpty) const Text('Nenhuma conta fixa cadastrada.'),
          for (final f in s.fixed)
            ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(f.recurring.name),
                subtitle: Text([
                  '${money(f.yearly)} por ano',
                  if (f.recurring.splitWith.isNotEmpty) 'só a sua parte',
                  if ((f.recurring.iofPercent ?? 0) > 0) 'com IOF',
                ].join(' · ')),
                trailing:
                    Text(money(f.monthly), style: theme.textTheme.titleSmall),
                onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => RecurringDetailScreen(
                            recurring: f.recurring, fmt: full)))),
          if (s.fixed.length > 1)
            Text(
                'Se uma delas saísse hoje, o valor por ano é o que voltaria para você em 12 meses. Parcelas não entram: elas terminam sozinhas.',
                style: theme.textTheme.bodySmall),
        ]));
  }
}
