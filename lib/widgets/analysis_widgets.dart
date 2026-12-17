import 'package:flutter/material.dart';
import '../providers/app_provider.dart';
import 'nexo_ui.dart';
import '../services/financial_analysis.dart';
import '../theme/app_theme.dart';

String analysisMoney(AppProvider app, double value) => app.settings.hideBalance
    ? '••••'
    : formatAmount(value, app.settings.currency);

class AnalysisCard extends StatelessWidget {
  final String title;
  final Widget child;
  final Widget? action;
  const AnalysisCard(
      {super.key, required this.title, required this.child, this.action});
  @override
  Widget build(BuildContext context) => NexoCard(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
              child: Text(title,
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w600))),
          if (action != null) action!
        ]),
        const SizedBox(height: 12),
        child
      ]));
}

class AnalysisMetrics extends StatelessWidget {
  final List<(String, String)> values;
  const AnalysisMetrics({super.key, required this.values});
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final readableWidth =
            c.maxWidth / MediaQuery.textScalerOf(context).scale(1);
        final columns = readableWidth < 250
            ? 1
            : c.maxWidth >= 700
                ? values.length
                : 2;
        return Wrap(spacing: 12, runSpacing: 16, children: [
          for (final v in values)
            SizedBox(
                width: (c.maxWidth - 12 * (columns - 1)) / columns,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(v.$1, style: Theme.of(context).textTheme.bodySmall),
                      const SizedBox(height: 4),
                      Text(v.$2,
                          style: Theme.of(context)
                              .textTheme
                              .titleLarge
                              ?.copyWith(fontWeight: FontWeight.w600))
                    ]))
        ]);
      });
}

/// Where the money went: each category as a bar on the same scale, with the
/// change against the period before it. Length reads better than slices.
class CategoryBreakdown extends StatelessWidget {
  final AppProvider app;
  final FinancialAnalysis data;

  /// The comparable period before this one.
  final FinancialAnalysis? previous;
  final void Function(String) onCategory;
  const CategoryBreakdown(
      {super.key,
      required this.app,
      required this.data,
      required this.onCategory,
      this.previous});
  @override
  Widget build(BuildContext context) {
    if (data.expense == 0)
      return const Text(
          'Sem despesas realizadas neste período. Registre uma despesa para começar a análise.');
    if (app.settings.hideBalance)
      return const Text('Valores e distribuição ocultos no modo privado.');
    final theme = Theme.of(context);
    final all = data.topCategories;
    final top = all.first.value;
    final before = {
      for (final e in previous?.topCategories ?? const []) e.key: e.value
    };
    return Column(children: [
      for (final e in all)
        InkWell(
          borderRadius: BorderRadius.circular(NexoRadius.chip),
          onTap: () => onCategory(e.key),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                    child: Text(
                        app.categoryById(e.key)?.name ?? 'Sem categoria',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600))),
                const SizedBox(width: 12),
                Text(analysisMoney(app, e.value),
                    style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontFeatures: NexoTones.figures)),
              ]),
              const SizedBox(height: 6),
              NexoProgress(
                  value: e.value / top,
                  height: 8,
                  color: NexoTones.category(
                      context,
                      Color(app.categoryById(e.key)?.colorValue ??
                          theme.colorScheme.outline.toARGB32()))),
              const SizedBox(height: 4),
              Text(
                  [
                    '${(e.value / data.expense * 100).toStringAsFixed(1).replaceAll('.', ',')}%',
                    if (before[e.key] case final double old when old > 0)
                      _change(e.value - old),
                  ].join(' · '),
                  style: theme.textTheme.bodySmall),
            ]),
          ),
        ),
    ]);
  }

  String _change(double diff) => diff.abs() < .005
      ? 'igual ao período anterior'
      : '${analysisMoney(app, diff.abs())} a ${diff > 0 ? 'mais' : 'menos'} que antes';
}
