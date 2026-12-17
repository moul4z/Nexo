import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../investments/investment_models.dart';
import '../providers/app_provider.dart';
import '../services/contribution_plan.dart';
import '../theme/app_theme.dart';
import '../utils/finance_input.dart';
import '../utils/snackbar.dart';
import '../widgets/nexo_ui.dart';

/// The portfolio the person wants, where the next contribution goes to get
/// there and what a monthly contribution becomes. Nothing is bought here.
class ContributionScreen extends StatefulWidget {
  const ContributionScreen({super.key});
  @override
  State<ContributionScreen> createState() => _ContributionScreenState();
}

class _ContributionScreenState extends State<ContributionScreen> {
  final _amount = TextEditingController();
  final _rate = TextEditingController(text: '5');

  /// What the person is trying; null shows what is saved.
  Map<String, int>? _draft;
  bool _saving = false;

  @override
  void dispose() {
    _amount.dispose();
    _rate.dispose();
    super.dispose();
  }

  Future<void> _save(AppProvider app) async {
    setState(() => _saving = true);
    try {
      await app.updateSetting('allocationTargets', _draft!);
      if (!mounted) return;
      setState(() => _draft = null);
      showAppSnackbar(context, 'Carteira desejada salva');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final theme = Theme.of(context);
    String money(double v) => formatShown(v, 'BRL', app.settings.hideBalance);
    final current = <String, int>{};
    for (final p in app.investmentPositions) {
      if (p.investment.archived || p.value <= 0) continue;
      current[p.investment.assetClass] =
          (current[p.investment.assetClass] ?? 0) + p.value;
    }
    final total = current.values.fold<int>(0, (s, v) => s + v);
    final targets = _draft ??
        {
          for (final e in app.settings.allocationTargets.entries)
            if (investmentClasses.contains(e.key) && e.value is num)
              e.key: (e.value as num).toInt()
        };
    final sum = targets.values.fold<int>(0, (s, v) => s + v);
    final amount = ((parseMoney(_amount.text) ?? 0) * 100).round();
    final split = sum == 100
        ? ContributionPlan.split(current, targets, amount)
        : const <String, int>{};
    final rate = parseMoney(_rate.text) ?? 0;
    void change(String c, int by) => setState(() {
          final next = {...targets};
          final value = ((next[c] ?? 0) + by).clamp(0, 100);
          value == 0 ? next.remove(c) : next[c] = value;
          _draft = next;
        });
    return Scaffold(
      appBar: AppBar(title: const Text('Plano de aportes')),
      bottomNavigationBar: _draft == null
          ? null
          : SafeArea(
              child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: FilledButton(
                      onPressed: _saving || (sum != 100 && sum != 0)
                          ? null
                          : () => _save(app),
                      child: Text(sum == 100 || sum == 0
                          ? 'Salvar carteira desejada'
                          : 'Soma $sum%: precisa dar 100%')))),
      body: ListView(padding: pagePadding(context), children: [
        TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
                labelText: 'Aporte por mês', prefixText: 'R\$ ')),
        const SizedBox(height: 20),
        NexoSectionTitle('Carteira desejada',
            subtitle: total == 0
                ? 'Escolha a % de cada classe'
                : 'Hoje são ${money(total / 100)}; escolha a % de cada classe'),
        const SizedBox(height: 8),
        if (targets.isEmpty && total > 0)
          Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                  onPressed: () =>
                      setState(() => _draft = ContributionPlan.shares(current)),
                  icon: const Icon(Icons.pie_chart_outline),
                  label: const Text('Começar pela carteira de hoje'))),
        NexoCard(
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
          child: Column(children: [
            for (final c in investmentClasses)
              Row(children: [
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text(c,
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text(
                          [
                            'hoje ${total == 0 ? 0 : ((current[c] ?? 0) * 100 / total).round()}%',
                            if (split[c] != null)
                              'aportar ${money(split[c]! / 100)}',
                          ].join(' · '),
                          style: theme.textTheme.bodySmall?.copyWith(
                              color: split[c] == null
                                  ? null
                                  : NexoTones.income(context),
                              fontWeight:
                                  split[c] == null ? null : FontWeight.w600)),
                    ])),
                IconButton(
                    tooltip: 'Menos 5% em $c',
                    onPressed:
                        (targets[c] ?? 0) == 0 ? null : () => change(c, -5),
                    icon: const Icon(Icons.remove_circle_outline)),
                Text('${targets[c] ?? 0}%',
                    style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontFeatures: NexoTones.figures)),
                IconButton(
                    tooltip: 'Mais 5% em $c',
                    onPressed: sum >= 100 ? null : () => change(c, 5),
                    icon: const Icon(Icons.add_circle_outline)),
              ]),
          ]),
        ),
        const SizedBox(height: 8),
        Text(
            sum == 100
                ? amount > 0
                    ? 'O aporte vai para o que está abaixo da sua meta, sem vender nada.'
                    : 'Digite o aporte para ver quanto vai em cada classe.'
                : 'As metas somam $sum%. Com 100%, o Nexo divide o aporte.',
            style: theme.textTheme.bodySmall),
        const SizedBox(height: 20),
        const NexoSectionTitle('Quanto vira',
            subtitle: 'Em dinheiro de hoje, já sem a inflação'),
        const SizedBox(height: 8),
        TextField(
            controller: _rate,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
                labelText: 'Rendimento real ao ano',
                helperText: 'Hipótese sua, não promessa. Mude para comparar.',
                suffixText: '%')),
        const SizedBox(height: 12),
        NexoCard(
            child: Column(children: [
          for (final years in const [1, 5, 10, 20])
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [
                  Expanded(child: Text('Em ${ptCount(years, 'ano')}')),
                  Text(
                      money(ContributionPlan.future(total / 100, amount / 100,
                          rate.clamp(0, 30).toDouble(), years * 12)),
                      style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontFeatures: NexoTones.figures)),
                ])),
        ])),
        const SizedBox(height: 8),
        Text(
            'Conta simples com o que você tem hoje mais o aporte todo mês, sem impostos. Não é recomendação de investimento.',
            style: theme.textTheme.bodySmall),
      ]),
    );
  }
}
