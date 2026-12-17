import '../utils/finance_input.dart';
import 'package:flutter/material.dart';
import '../l10n/app_localizations.dart';
import 'package:provider/provider.dart';
import '../providers/app_provider.dart';
import '../models/models.dart';
import '../theme/app_theme.dart';
import '../widgets/planning_dialogs.dart';
import '../widgets/shared_widgets.dart';
import '../widgets/savings_goal_sheet.dart';
import '../utils/haptics.dart';
import 'package:intl/intl.dart';
import '../widgets/nexo_brand.dart';
import '../widgets/nexo_ui.dart';

class SavingsGoalDetailScreen extends StatelessWidget {
  final SavingsGoal goal;
  const SavingsGoalDetailScreen({super.key, required this.goal});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final app = context.watch<AppProvider>();
    final cs = Theme.of(context).colorScheme;

    // The goal instance might have updated
    final currentGoal =
        app.savingsGoals.where((g) => g.id == goal.id).firstOrNull;
    if (currentGoal == null) {
      return Scaffold(body: Center(child: Text(l10n.savings_goalNotFound)));
    }

    final progress = app.goalProgress(currentGoal);
    final invested = app.goalInvested(currentGoal);
    final saved = currentGoal.currentAmount + invested;
    final missing = app.goalMissing(currentGoal);
    String money(double v) =>
        formatShown(v, currentGoal.currency, app.settings.hideBalance);

    return Scaffold(
      appBar: AppBar(
        title: Text(currentGoal.name,
            style: TextStyle(fontWeight: FontWeight.w600)),
        actions: [
          IconButton(
            tooltip: 'Meta automática',
            icon: const Icon(Icons.autorenew),
            onPressed: () => showEmergencyPlanDialog(
                context, context.read<AppProvider>(), currentGoal),
          ),
          IconButton(
            tooltip: 'Editar objetivo',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () {
              AppHaptics.tap(context);
              showModalBottomSheet(
                context: context,
                isScrollControlled: true,
                shape: const RoundedRectangleBorder(
                    borderRadius:
                        BorderRadius.vertical(top: Radius.circular(24))),
                builder: (_) => SavingsGoalSheet(existing: currentGoal),
              );
            },
          ),
        ],
      ),
      body: ListView(
        padding: pagePadding(context, bottom: 100),
        children: [
          NexoInkPanel(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(l10n.savings_savedSoFar,
                    style: const TextStyle(color: NexoBrand.onInkMuted)),
                const SizedBox(height: 4),
                FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(money(saved),
                        style: const TextStyle(
                            fontFeatures: NexoTones.figures,
                            fontSize: 34,
                            fontWeight: FontWeight.w600))),
                const SizedBox(height: 12),
                NexoProgress(value: progress, height: 10),
                const SizedBox(height: 8),
                Text(
                    '${(progress * 100).toStringAsFixed(1).replaceAll('.', ',')}% de ${money(currentGoal.targetAmount)}'),
                const SizedBox(height: 8),
                if (invested > 0)
                  Text(
                      '${money(currentGoal.currentAmount)} guardados e ${money(invested)} em investimentos ligados.'),
                if (missing > 0)
                  Text('Faltam ${money(missing)}'
                      '${currentGoal.targetDate == null ? '' : ' até ${ptDate(currentGoal.targetDate!)}: ${money(missing / ((currentGoal.targetDate!.difference(DateTime.now()).inDays / 30).ceil().clamp(1, 1200)))} por mês'}.'),
              ])),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () {
                      AppHaptics.tap(context, HapticStrength.light);
                      _showContributionSheet(context, app, currentGoal, true);
                    },
                    icon: const Icon(Icons.add),
                    label: Text(l10n.savings_contribute),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      AppHaptics.tap(context, HapticStrength.light);
                      _showContributionSheet(context, app, currentGoal, false);
                    },
                    icon: const Icon(Icons.remove),
                    label: Text(l10n.savings_withdraw),
                  ),
                ),
              ],
            ),
          ),
          Builder(
            builder: (context) {
              final contributions = app.contributionsFor(currentGoal.id);
              if (contributions.isEmpty) {
                return const Padding(
                    padding: EdgeInsets.only(top: 48),
                    child: EmptyState(
                      icon: Icons.history,
                      message: 'Nenhum aporte registrado',
                    ));
              }
              return Column(children: [
                for (final c in contributions)
                  Builder(builder: (context) {
                    final isContrib = c.type == 'contribution';
                    final acc = app.accountById(c.accountId);
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        backgroundColor: isContrib
                            ? NexoTones.income(context).withValues(alpha: 0.1)
                            : cs.error.withValues(alpha: 0.1),
                        child: Icon(
                          isContrib ? Icons.arrow_downward : Icons.arrow_upward,
                          color:
                              isContrib ? NexoTones.income(context) : cs.error,
                        ),
                      ),
                      title: Text(isContrib ? 'Aporte' : 'Retirada',
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(
                          '${DateFormat('dd/MM/yyyy').format(c.date)} • ${acc?.name ?? (c.accountId.isEmpty ? 'Só no objetivo' : 'Conta desconhecida')}',
                          style: TextStyle(
                              fontSize: 12, color: cs.onSurfaceVariant)),
                      trailing: Text(
                        '${isContrib ? '+' : '-'}${money(c.amount)}',
                        style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: isContrib
                                ? NexoTones.income(context)
                                : cs.onSurface),
                      ),
                    );
                  }),
              ]);
            },
          ),
        ],
      ),
    );
  }

  void _showContributionSheet(BuildContext context, AppProvider app,
      SavingsGoal goal, bool isContribution) {
    AppHaptics.tap(context, HapticStrength.medium);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _ContributionSheet(
          goal: goal, isContribution: isContribution, app: app),
    );
  }
}

class _ContributionSheet extends StatefulWidget {
  final SavingsGoal goal;
  final bool isContribution;
  final AppProvider app;

  const _ContributionSheet(
      {required this.goal, required this.isContribution, required this.app});

  @override
  State<_ContributionSheet> createState() => _ContributionSheetState();
}

class _ContributionSheetState extends State<_ContributionSheet> {
  final _amountCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  String? _selectedAccountId;
  bool _submitted = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    // Preselect the primary account or the first one with matching currency
    final matches = widget.app.cashAccounts
        .where((a) => a.currency == widget.goal.currency);
    if (matches.isNotEmpty) {
      _selectedAccountId = matches.first.id;
    } else if (widget.app.cashAccounts.isNotEmpty) {
      _selectedAccountId = widget.app.cashAccounts.first.id;
    }
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    setState(() => _submitted = true);
    final amt = parseMoney(_amountCtrl.text) ?? 0.0;
    if (amt <= 0 || _selectedAccountId == null) return;
    if (!widget.isContribution && amt > widget.goal.currentAmount) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('A retirada não pode superar o valor guardado.')));
      return;
    }

    setState(() => _saving = true);
    try {
      if (widget.isContribution) {
        await widget.app.contributeToGoal(
          goalId: widget.goal.id,
          fromAccountId: _selectedAccountId!,
          amount: amt, // Amount entered in account currency
          note: _noteCtrl.text.trim(),
        );
      } else {
        await widget.app.withdrawFromGoal(
          goalId: widget.goal.id,
          toAccountId: _selectedAccountId!,
          amount: amt, // Amount entered in goal currency
          note: _noteCtrl.text.trim(),
        );
      }
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'Não foi possível concluir. Confira a conta e o valor e tente novamente.')));
      return;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.only(left: 16, right: 16, top: 24, bottom: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
              widget.isContribution
                  ? 'Adicionar aporte'
                  : 'Retirar do objetivo',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
          const SizedBox(height: 20),
          if (widget.app.cashAccounts.isEmpty)
            Text(l10n.savings_noAccounts)
          else ...[
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: _selectedAccountId,
              decoration: InputDecoration(
                labelText: widget.isContribution
                    ? 'Conta de origem'
                    : 'Conta de destino',
                border:
                    OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
              items: widget.app.cashAccounts
                  .map((a) => DropdownMenuItem(
                        value: a.id,
                        child: Text('${a.name} (${a.currency})'),
                      ))
                  .toList(),
              onChanged: (v) => setState(() => _selectedAccountId = v),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _amountCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'Valor',
                border:
                    OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                prefixIcon: const Icon(Icons.monetization_on_outlined),
                errorText:
                    _submitted && (parseMoney(_amountCtrl.text) ?? 0.0) <= 0
                        ? 'Informe um valor válido'
                        : null,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _noteCtrl,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'Observação (opcional)',
                border:
                    OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                prefixIcon: const Icon(Icons.notes),
              ),
            ),
            const SizedBox(height: 32),
            FilledButton(
              onPressed: () {
                AppHaptics.tap(context, HapticStrength.light);
                _submit();
              },
              style: FilledButton.styleFrom(
                  backgroundColor: widget.isContribution
                      ? NexoTones.income(context)
                      : Theme.of(context).colorScheme.error,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16))),
              child: Text(
                  widget.isContribution ? 'Adicionar aporte' : 'Retirar',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            ),
          ],
        ],
      ),
    );
  }
}
