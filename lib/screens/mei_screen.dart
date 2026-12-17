import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/app_provider.dart';
import '../services/mei_year.dart';
import '../theme/app_theme.dart';
import '../utils/finance_input.dart';
import '../widgets/nexo_brand.dart';
import '../widgets/nexo_ui.dart';

/// Revenue of the year against the ceiling of the MEI.
class MeiScreen extends StatefulWidget {
  const MeiScreen({super.key});
  @override
  State<MeiScreen> createState() => _MeiScreenState();
}

class _MeiScreenState extends State<MeiScreen> {
  int _year = DateTime.now().year;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final theme = Theme.of(context);
    final now = DateTime.now();
    String money(double v) =>
        formatShown(v, app.settings.currency, app.settings.hideBalance);
    final profile = app.settings.meiProfile;
    Set<String> ids(String key) =>
        {for (final v in (profile[key] as List? ?? const [])) '$v'};
    final income = app.categories.where((c) => c.type == 'income').toList();
    final chosen = ids('category_ids')
        .where((id) => income.any((c) => c.id == id))
        .toSet();
    final opened = DateTime.tryParse('${profile['opened_on'] ?? ''}');
    final mei = MeiYear.of(
        year: _year,
        now: now,
        transactions: app.transactions,
        metadata: (id) => app.transactionMetadata[id],
        recurring: app.recurring,
        convert: app.convertToMain,
        currencyOf: (id) =>
            app.accountById(id)?.currency ?? app.settings.currency,
        categoryIds: chosen,
        accountIds: ids('account_ids'),
        opened: opened);
    final used = mei.projected / mei.ceiling;
    void save(Map<String, dynamic> change) => app.updateSetting('meiProfile', {
          for (final e in {...profile, ...change}.entries)
            if (e.value != null && !(e.value is List && e.value.isEmpty))
              e.key: e.value
        });
    return Scaffold(
      appBar: AppBar(title: const Text('Teto do MEI')),
      body: ListView(padding: pagePadding(context), children: [
        NexoChipRow(children: [
          for (final y in [now.year, now.year + 1])
            ChoiceChip(
                label: Text('$y'),
                selected: _year == y,
                onSelected: (_) => setState(() => _year = y)),
        ]),
        const SizedBox(height: 12),
        NexoInkPanel(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Previsto em $_year',
              style: const TextStyle(color: NexoBrand.onInkMuted)),
          const SizedBox(height: 4),
          FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(money(mei.projected),
                  style: const TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.w600,
                      fontFeatures: NexoTones.figures))),
          const SizedBox(height: 12),
          NexoProgress(value: used),
          const SizedBox(height: 8),
          Text(
              '${(used * 100).round()}% do teto de ${money(mei.ceiling)}${mei.months < 12 ? ' (${ptCount(mei.months, 'mês', 'meses')})' : ''}'),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
                child: NexoInkStat(
                    label: 'Já recebido', value: money(mei.received))),
            const SizedBox(width: 8),
            Expanded(
                child: NexoInkStat(
                    label: 'Ainda entra', value: money(mei.expected))),
            const SizedBox(width: 8),
            Expanded(
                child: NexoInkStat(
                    label: mei.over ? 'Passa em' : 'Espaço',
                    value: money((mei.ceiling - mei.projected).abs()),
                    color: mei.over ? NexoTones.expenseOnInk : null)),
          ]),
        ])),
        if (mei.over)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                  'Pela previsão, o ano passa do teto. Fale com um contador antes de emitir as próximas notas.',
                  style: TextStyle(color: NexoTones.warning(context)))),
        const SizedBox(height: 20),
        NexoSectionTitle('O que é da empresa',
            subtitle: chosen.isEmpty
                ? 'Sem escolha, todas as receitas contam'
                : 'Só estas categorias contam'),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final c in income)
            FilterChip(
                label: Text(c.name),
                selected: chosen.contains(c.id),
                onSelected: (on) => save({
                      'category_ids': on
                          ? [...chosen, c.id]
                          : chosen.where((id) => id != c.id).toList()
                    })),
        ]),
        const SizedBox(height: 12),
        NexoCard(
            padding: EdgeInsets.zero,
            child: ListTile(
                title: const Text('Abertura do MEI'),
                subtitle: Text(opened == null
                    ? 'No ano da abertura o teto é proporcional'
                    : ptDate(opened)),
                trailing: opened == null
                    ? const Icon(Icons.event_outlined)
                    : IconButton(
                        tooltip: 'Tirar a data',
                        onPressed: () => save({'opened_on': null}),
                        icon: const Icon(Icons.close)),
                onTap: () async {
                  final d = await showDatePicker(
                      context: context,
                      initialDate: opened ?? now,
                      firstDate: DateTime(2009, 7),
                      lastDate: now);
                  if (d != null && mounted) {
                    save({'opened_on': d.toIso8601String().substring(0, 10)});
                  }
                })),
        const SizedBox(height: 16),
        Text(
            'Teto: R\$ 81 mil em 2026, R\$ 110 mil em 2027 e R\$ 140 mil de 2028 em diante, se o orçamento do governo previr (Lei Complementar 238/2026). No ano da abertura conta por mês, o primeiro inteiro.',
            style: theme.textTheme.bodySmall),
        const SizedBox(height: 8),
        Text(
            'O Nexo soma o que entrou na conta, já sem taxas. A declaração usa o valor bruto das notas, que pode ser maior.',
            style: theme.textTheme.bodySmall),
      ]),
    );
  }
}
