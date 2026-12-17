import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../models/models.dart';
import '../providers/app_provider.dart';
import '../services/finance_rules.dart';
import '../services/transaction_metadata_service.dart';
import '../theme/app_theme.dart';
import '../utils/finance_input.dart';
import 'nexo_ui.dart';
import '../screens/add_transaction_screen.dart';

class DesktopTransactionTable extends StatefulWidget {
  final AppProvider app;
  final List<AppTransaction> rows;

  /// Entries picked to sum, change or delete together.
  final Set<String> picked;
  final void Function(AppTransaction)? onPick;
  const DesktopTransactionTable(
      {super.key,
      required this.app,
      required this.rows,
      this.picked = const {},
      this.onPick});
  @override
  State<DesktopTransactionTable> createState() =>
      _DesktopTransactionTableState();
}

class _DesktopTransactionTableState extends State<DesktopTransactionTable> {
  int column = 0, page = 0;
  bool ascending = false;
  final horizontal = ScrollController();
  static const pageSize = 20;
  @override
  void dispose() {
    horizontal.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant DesktopTransactionTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.rows.length != oldWidget.rows.length) page = 0;
  }

  String category(AppTransaction t) => widget.app.categoryLabel(t);
  String account(AppTransaction t) =>
      widget.app.accountById(t.accountId)?.name ?? 'Conta indisponível';
  TransactionMetadata meta(AppTransaction t) =>
      widget.app.transactionMetadata[t.id] ??
      TransactionMetadata(transactionId: t.id);
  String type(AppTransaction t) => FinanceRules.isNeutral(t, meta(t))
      ? 'Movimentação'
      : t.type == 'income'
          ? 'Receita'
          : 'Despesa';
  String status(AppTransaction t) => meta(t).isPending
      ? 'Pendente'
      : t.type == 'income'
          ? 'Recebido'
          : 'Pago';
  int compare(AppTransaction a, AppTransaction b) => switch (column) {
        0 => a.date.compareTo(b.date),
        1 => a.description.toLowerCase().compareTo(b.description.toLowerCase()),
        2 => category(a).compareTo(category(b)),
        3 => account(a).compareTo(account(b)),
        4 => type(a).compareTo(type(b)),
        5 => status(a).compareTo(status(b)),
        _ => a.amount.compareTo(b.amount),
      };
  Future<void> edit(AppTransaction t, {bool repeat = false}) => Navigator.push(
      context,
      MaterialPageRoute<void>(
          builder: (_) => AddTransactionScreen(
              existing: repeat ? null : t,
              template: repeat ? t : null,
              initialType: t.type)));

  /// Same reading as the list on the phone: neutral is muted, an exception
  /// is warned about and income is the only green.
  Color? amountColor(BuildContext context, AppTransaction t) {
    final m = meta(t);
    if (FinanceRules.isNeutral(t, m)) {
      return Theme.of(context).colorScheme.onSurfaceVariant;
    }
    if (m.isOverdue) return NexoTones.expense(context);
    if (m.isPending) return NexoTones.warning(context);
    return t.type == 'income' ? NexoTones.income(context) : null;
  }

  DataCell cell(String text, double width, VoidCallback action,
          {bool amount = false, Color? color}) =>
      DataCell(
          SizedBox(
              width: width,
              child: Tooltip(
                  message: text,
                  child: Text(text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: amount ? TextAlign.end : null,
                      style: amount
                          ? TextStyle(
                              fontFeatures: NexoTones.figures, color: color)
                          : null))),
          onTap: action);
  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final rows = [...widget.rows]..sort((a, b) {
        final value = compare(a, b);
        return value == 0
            ? a.id.compareTo(b.id)
            : ascending
                ? value
                : -value;
      });
    final pages = (rows.length / pageSize).ceil().clamp(1, 1000000);
    page = page.clamp(0, pages - 1);
    return Column(children: [
      Expanded(
          child: ListView(padding: const EdgeInsets.all(16), children: [
        LayoutBuilder(builder: (context, constraints) {
          // What is left past the fixed columns goes to the ones with text.
          final room = math.max(0.0, constraints.maxWidth - 1088);
          return Scrollbar(
              controller: horizontal,
              thumbVisibility: true,
              child: SingleChildScrollView(
                  controller: horizontal,
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.only(bottom: 14),
                  child: DataTable(
                    sortColumnIndex: column,
                    sortAscending: ascending,
                    columnSpacing: 20,
                    horizontalMargin: 12,
                    showCheckboxColumn: widget.onPick != null,
                    checkboxHorizontalMargin: 4,
                    onSelectAll: widget.onPick == null
                        ? null
                        : (all) {
                            for (final t
                                in rows.skip(page * pageSize).take(pageSize)) {
                              if (widget.picked.contains(t.id) != all) {
                                widget.onPick!(t);
                              }
                            }
                          },
                    columns: [
                      for (final label in [
                        'Data',
                        'Descrição',
                        'Categoria',
                        'Conta / cartão',
                        'Tipo',
                        'Situação',
                        'Valor'
                      ])
                        DataColumn(
                            label: Text(label),
                            numeric: label == 'Valor',
                            onSort: (index, asc) => setState(() {
                                  column = index;
                                  ascending = asc;
                                  page = 0;
                                })),
                      const DataColumn(label: Text('Ações')),
                    ],
                    rows: rows
                        .skip(page * pageSize)
                        .take(pageSize)
                        .map((t) => DataRow(
                                selected: widget.picked.contains(t.id),
                                onSelectChanged: widget.onPick == null
                                    ? null
                                    : (_) => widget.onPick!(t),
                                cells: [
                                  cell(ptDate(t.date), 88, () => edit(t)),
                                  cell(t.description, 180 + room * .6,
                                      () => edit(t)),
                                  cell(category(t), 110 + room * .2,
                                      () => edit(t)),
                                  cell(account(t), 120 + room * .2,
                                      () => edit(t)),
                                  cell(type(t), 100, () => edit(t)),
                                  cell(status(t), 74, () => edit(t)),
                                  cell(
                                      app.settings.hideBalance
                                          ? '••••'
                                          : (t.type == 'income' ? '+' : '-') +
                                              formatAmount(
                                                  t.amount,
                                                  t.currency.isNotEmpty
                                                      ? t.currency
                                                      : app
                                                              .accountById(
                                                                  t.accountId)
                                                              ?.currency ??
                                                          app.settings
                                                              .currency),
                                      115,
                                      () => edit(t),
                                      amount: true,
                                      color: amountColor(context, t)),
                                  DataCell(PopupMenuButton<String>(
                                      tooltip: 'Ações do lançamento',
                                      onSelected: (action) =>
                                          edit(t, repeat: action == 'repeat'),
                                      itemBuilder: (_) => [
                                            const PopupMenuItem(
                                                value: 'edit',
                                                child: Text('Abrir / editar')),
                                            if (!FinanceRules.isNeutral(
                                                    t, meta(t)) &&
                                                meta(t).source == 'manual' &&
                                                meta(t).installmentTotal ==
                                                    null)
                                              const PopupMenuItem(
                                                  value: 'repeat',
                                                  child: Text(
                                                      'Repetir como novo…')),
                                          ])),
                                ]))
                        .toList(),
                  )));
        }),
      ])),
      Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        Text('Página ${page + 1} de $pages • até $pageSize por página'),
        IconButton(
            tooltip: 'Página anterior',
            onPressed: page > 0 ? () => setState(() => page--) : null,
            icon: const Icon(Icons.chevron_left)),
        IconButton(
            tooltip: 'Próxima página',
            onPressed: page + 1 < pages ? () => setState(() => page++) : null,
            icon: const Icon(Icons.chevron_right)),
        const SizedBox(width: 12),
      ]),
    ]);
  }
}
