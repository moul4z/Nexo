import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../providers/app_provider.dart';
import '../services/monthly_room.dart';
import '../theme/app_theme.dart';
import '../utils/finance_input.dart';
import '../utils/snackbar.dart';
import '../widgets/nexo_brand.dart';
import '../widgets/nexo_ui.dart';
import '../widgets/savings_goal_sheet.dart';
import 'savings_goal_detail_screen.dart';

/// How to split what a month leaves: percent per goal, the rest is free,
/// with the month each goal is reached. A plan: no money moves from here.
class LeftoverScreen extends StatefulWidget {
  const LeftoverScreen({super.key});
  @override
  State<LeftoverScreen> createState() => _LeftoverScreenState();
}

class _LeftoverScreenState extends State<LeftoverScreen> {
  /// What the person is trying; null shows what is saved.
  Map<String, int>? _draft;
  bool _saving = false;

  Future<void> _save(AppProvider app) async {
    setState(() => _saving = true);
    try {
      await app.updateSetting('leftoverPlan', _draft!);
      if (!mounted) return;
      setState(() => _draft = null);
      showAppSnackbar(context, 'Divisão salva');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final theme = Theme.of(context);
    final now = DateTime.now();
    String money(double v) =>
        formatShown(v, app.settings.currency, app.settings.hideBalance);
    final goals = app.savingsGoals.where((g) => !g.isCompleted).toList();
    final room = app.monthlyRoom(now);
    final plan = LeftoverPlan.of(_draft ?? app.settings.leftoverPlan, goals);
    final left = room.left;
    void change(SavingsGoal g, int by) => setState(() {
          final next = {...plan.shares};
          final current = next[g.id] ?? 0;
          final value = (current + by).clamp(0, current + plan.free);
          value == 0 ? next.remove(g.id) : next[g.id] = value;
          _draft = next;
        });
    final planned = plan.shares.values
        .fold<double>(0, (s, p) => s + LeftoverPlan.part(left, p));
    return Scaffold(
      appBar: AppBar(title: const Text('Dividir a sobra')),
      bottomNavigationBar: _draft == null
          ? null
          : SafeArea(
              child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: FilledButton(
                      onPressed: _saving ? null : () => _save(app),
                      child: const Text('Salvar divisão')))),
      body: ListView(padding: pagePadding(context), children: [
        NexoInkPanel(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              'Sobra prevista em ${DateFormat("MMMM 'de' yyyy", 'pt_BR').format(room.month)}',
              style: const TextStyle(color: NexoBrand.onInkMuted)),
          const SizedBox(height: 4),
          FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(money(left),
                  style: TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.w600,
                      fontFeatures: NexoTones.figures,
                      color: left < 0 ? NexoTones.expenseOnInk : null))),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
                child: NexoInkStat(label: 'Entra', value: money(room.income))),
            const SizedBox(width: 8),
            Expanded(
                child: NexoInkStat(
                    label: 'Contas fixas', value: money(room.fixed))),
            const SizedBox(width: 8),
            Expanded(
                child:
                    NexoInkStat(label: 'Dia a dia', value: money(room.daily))),
          ]),
        ])),
        const SizedBox(height: 8),
        Text(
            'Recorrentes do próximo mês menos o gasto do dia a dia (média de 4 semanas). É estimativa e muda sozinha quando você muda uma recorrente.',
            style: theme.textTheme.bodySmall),
        if (left <= 0)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                  'Com os números de hoje não sobra nada no mês. A divisão fica guardada e passa a valer quando sobrar.',
                  style: TextStyle(color: NexoTones.warning(context)))),
        const SizedBox(height: 20),
        const NexoSectionTitle('Para onde vai',
            subtitle: 'Toque no objetivo para guardar dinheiro nele'),
        const SizedBox(height: 8),
        if (goals.isEmpty)
          NexoCard(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                const Text(
                    'Crie um objetivo, como a reserva ou uma viagem, para dividir a sobra entre eles.'),
                const SizedBox(height: 8),
                FilledButton.tonalIcon(
                    onPressed: () => showModalBottomSheet<void>(
                        context: context,
                        isScrollControlled: true,
                        builder: (_) => const SavingsGoalSheet()),
                    icon: const Icon(Icons.add),
                    label: const Text('Novo objetivo')),
              ])),
        for (final g in goals)
          Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _GoalShare(
                  goal: g,
                  percent: plan.shares[g.id] ?? 0,
                  monthly: LeftoverPlan.part(left, plan.shares[g.id] ?? 0),
                  missing: app.goalMissing(g),
                  now: now,
                  money: money,
                  canAdd: plan.free > 0,
                  onChange: (by) => change(g, by))),
        if (goals.isNotEmpty)
          NexoCard(
              child: Row(children: [
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  const Text('Livre',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  Text('Para gastar ou deixar na conta',
                      style: theme.textTheme.bodySmall),
                ])),
            const SizedBox(width: 12),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(money(left <= 0 ? 0 : left - planned),
                  style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontFeatures: NexoTones.figures)),
              Text('${plan.free}%', style: theme.textTheme.bodySmall),
            ]),
          ])),
      ]),
    );
  }
}

class _GoalShare extends StatelessWidget {
  const _GoalShare(
      {required this.goal,
      required this.percent,
      required this.monthly,
      required this.missing,
      required this.now,
      required this.money,
      required this.canAdd,
      required this.onChange});
  final SavingsGoal goal;
  final int percent;
  final double monthly, missing;
  final DateTime now;
  final String Function(double) money;
  final bool canAdd;
  final void Function(int by) onChange;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final months = LeftoverPlan.monthsTo(missing, monthly);
    final when = missing <= 0
        ? 'Meta atingida'
        : percent == 0
            ? 'Fora da divisão · faltam ${money(missing)}'
            : months == null
                ? 'Faltam ${money(missing)}'
                : 'Faltam ${money(missing)} · fecha em ${ptMonthYear(DateTime(now.year, now.month + months))}';
    return NexoCard(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      child: Row(children: [
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(NexoRadius.chip),
            onTap: () => Navigator.push(context,
                NexoRoute(builder: (_) => SavingsGoalDetailScreen(goal: goal))),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(goal.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w600)),
              if (percent > 0)
                Text('${money(monthly)} por mês',
                    style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontFeatures: NexoTones.figures)),
              Text(when, style: theme.textTheme.bodySmall),
            ]),
          ),
        ),
        IconButton(
            tooltip: 'Menos 5% para ${goal.name}',
            onPressed: percent == 0 ? null : () => onChange(-5),
            icon: const Icon(Icons.remove_circle_outline)),
        Text('$percent%',
            style: const TextStyle(
                fontWeight: FontWeight.w600, fontFeatures: NexoTones.figures)),
        IconButton(
            tooltip: 'Mais 5% para ${goal.name}',
            onPressed: canAdd ? () => onChange(5) : null,
            icon: const Icon(Icons.add_circle_outline)),
      ]),
    );
  }
}
