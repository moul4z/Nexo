import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../providers/app_provider.dart';
import '../services/transaction_metadata_service.dart';
import '../theme/app_theme.dart';
import '../database/db_helper.dart';
import '../utils/snackbar.dart';
import 'accounts_screen.dart';
import 'add_transaction_screen.dart';
import '../services/transaction_filter.dart';
import '../utils/finance_input.dart';
import '../widgets/desktop_transaction_table.dart';
import '../services/finance_rules.dart';
import '../widgets/nexo_ui.dart';
import '../widgets/nexo_brand.dart';
import '../widgets/shared_widgets.dart' show CategoryDot;

class TransactionSearchScreen extends StatefulWidget {
  final FocusNode? searchFocus;
  final bool autofocus;

  /// Opens as the statement of one account.
  final String? accountId;
  const TransactionSearchScreen(
      {super.key, this.searchFocus, this.autofocus = true, this.accountId});

  @override
  State<TransactionSearchScreen> createState() =>
      _TransactionSearchScreenState();
}

class _TransactionSearchScreenState extends State<TransactionSearchScreen> {
  final _controller = TextEditingController();
  String _query = '';
  String _type = 'all';

  /// Month in view; null shows every month. A search always looks at all.
  DateTime? _month = DateTime(DateTime.now().year, DateTime.now().month);
  late TransactionFilter _filter = TransactionFilter()
    ..accountId = widget.accountId;

  /// Entries a bank movement is tied to (Open Finance).
  Set<String> _seen = const {};

  /// Entries picked to sum, change or delete together.
  final _picked = <String>{};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadSeen();
  }

  Future<void> _loadSeen() async {
    final rows = await (await DBHelper.database).query(
        'notification_suggestions',
        columns: ['transaction_id'],
        where: "app_id = 'pluggy' AND transaction_id IS NOT NULL");
    if (mounted) {
      setState(() => _seen = {for (final r in rows) '${r['transaction_id']}'});
    }
  }

  void _pick(AppTransaction t) => setState(
      () => _picked.contains(t.id) ? _picked.remove(t.id) : _picked.add(t.id));

  /// Runs one change on the picked entries and says what happened.
  Future<void> _apply(Future<int> Function(AppProvider app) change,
      String Function(int) done) async {
    if (_busy) return;
    setState(() => _busy = true);
    final app = context.read<AppProvider>();
    try {
      final count = await change(app);
      if (!mounted) return;
      setState(_picked.clear);
      showAppSnackbar(context, done(count));
    } catch (e) {
      if (mounted) {
        showAppSnackbar(
            context, failureReason(e) ?? 'Não foi possível concluir.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changeCategory(List<AppTransaction> rows) async {
    final app = context.read<AppProvider>();
    final types = {for (final t in rows) t.type};
    if (types.length > 1) {
      showAppSnackbar(context,
          'Escolha só despesas ou só receitas para mudar a categoria.');
      return;
    }
    final id = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (ctx) => ListView(shrinkWrap: true, children: [
              ListTile(
                  title: Text(
                      'Categoria de ${ptCount(rows.length, 'lançamento')}',
                      style: const TextStyle(fontWeight: FontWeight.w600))),
              for (final c
                  in app.categories.where((c) => c.type == types.single))
                ListTile(
                    leading: CategoryDot(category: c, size: 36),
                    title: Text(c.name),
                    onTap: () => Navigator.pop(ctx, c.id)),
            ]));
    if (id == null || !mounted) return;
    await _apply(
        (app) => app.updateTransactionsBulk([for (final t in rows) t.id],
            categoryId: id),
        (n) => '${ptCount(n, 'lançamento')} em ${app.categoryById(id)?.name}');
  }

  Future<void> _deletePicked(List<AppTransaction> rows) async {
    final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
                title: Text('Excluir ${ptCount(rows.length, 'lançamento')}?'),
                content: const Text(
                    'O efeito de cada um no saldo é desfeito. Transferências e pagamentos de fatura saem com os dois lados. Não dá para desfazer.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(d, false),
                      child: const Text('Cancelar')),
                  FilledButton(
                      onPressed: () => Navigator.pop(d, true),
                      child: const Text('Excluir')),
                ]));
    if (ok != true || !mounted) return;
    await _apply((app) => app.deleteTransactions([for (final t in rows) t.id]),
        (n) => '${ptCount(n, 'lançamento excluído', 'lançamentos excluídos')}');
  }

  Future<void> _filters() async {
    final previous = _filter.copy();
    var applied = false;
    final app = context.read<AppProvider>();
    final min = TextEditingController(
        text: _filter.minimum?.toString().replaceAll('.', ',') ?? '');
    final max = TextEditingController(
        text: _filter.maximum?.toString().replaceAll('.', ',') ?? '');
    String? error;
    await showDialog<void>(
        context: context,
        builder: (ctx) => OwnsControllers(
            controllers: [min, max],
            child: StatefulBuilder(builder: (ctx, update) {
              Widget choice(
                      String label,
                      String? value,
                      Map<String, String> options,
                      void Function(String?) change) =>
                  DropdownButtonFormField<String>(
                      key: ValueKey('$label:$value'),
                      initialValue: options.containsKey(value) ? value : null,
                      isExpanded: true,
                      decoration: InputDecoration(labelText: label),
                      items: [
                        const DropdownMenuItem<String>(
                            value: null, child: Text('Todos')),
                        ...options.entries.map((e) => DropdownMenuItem(
                            value: e.key,
                            child:
                                Text(e.value, overflow: TextOverflow.ellipsis)))
                      ],
                      onChanged: (v) => update(() => change(v)));
              return AlertDialog(
                  title: const Text('Filtrar lançamentos'),
                  content: SingleChildScrollView(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                    choice(
                        'Conta ou cartão',
                        _filter.accountId,
                        {for (final a in app.accounts) a.id: a.name},
                        (v) => _filter.accountId = v),
                    choice(
                        'Categoria',
                        _filter.categoryId,
                        {for (final c in app.categories) c.id: c.name},
                        (v) => _filter.categoryId = v),
                    choice(
                        'Situação',
                        _filter.status,
                        {
                          'paid': 'Pago / recebido',
                          'pending': 'Pendente / previsto'
                        },
                        (v) => _filter.status = v),
                    choice(
                        'Origem',
                        _filter.source,
                        {
                          'manual': 'Manual',
                          'import': 'Importação',
                          'recurring': 'Recorrente',
                          'installment': 'Parcelamento'
                        },
                        (v) => _filter.source = v),
                    choice(
                        'Classe',
                        _filter.expenseClass,
                        {'normal': 'Normal', 'extraordinary': 'Pontual'},
                        (v) => _filter.expenseClass = v),
                    if (_seen.isNotEmpty)
                      choice(
                          'No banco (Open Finance)',
                          _filter.bank,
                          {'seen': 'O banco confirmou', 'unseen': 'Só no Nexo'},
                          (v) => _filter.bank = v),
                    CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Somente parcelados'),
                        value: _filter.installmentsOnly,
                        onChanged: (v) =>
                            update(() => _filter.installmentsOnly = v!)),
                    TextButton.icon(
                        icon: const Icon(Icons.date_range),
                        label: Text(_filter.from == null
                            ? 'Escolher período'
                            : '${ptDate(_filter.from!)} a ${ptDate(_filter.to!)}'),
                        onPressed: () async {
                          final range = await showDateRangePicker(
                              context: ctx,
                              firstDate: DateTime(1900),
                              lastDate: DateTime(2200),
                              initialDateRange: _filter.from == null
                                  ? null
                                  : DateTimeRange(
                                      start: _filter.from!, end: _filter.to!));
                          if (range != null && ctx.mounted)
                            update(() {
                              _filter.from = range.start;
                              _filter.to = range.end;
                            });
                        }),
                    const Text('Valores na moeda original de cada lançamento.'),
                    TextField(
                        controller: min,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration:
                            const InputDecoration(labelText: 'Valor mínimo')),
                    TextField(
                        controller: max,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration:
                            const InputDecoration(labelText: 'Valor máximo')),
                    if (error != null)
                      Text(error!,
                          style: TextStyle(
                              color: Theme.of(ctx).colorScheme.error)),
                  ])),
                  actions: [
                    TextButton(
                        onPressed: () {
                          update(() {
                            _filter = TransactionFilter();
                            min.clear();
                            max.clear();
                            error = null;
                          });
                        },
                        child: const Text('Limpar')),
                    FilledButton(
                        onPressed: () {
                          final low = min.text.trim().isEmpty
                              ? null
                              : parseMoney(min.text);
                          final high = max.text.trim().isEmpty
                              ? null
                              : parseMoney(max.text);
                          if ((min.text.trim().isNotEmpty && low == null) ||
                              (max.text.trim().isNotEmpty && high == null) ||
                              (low != null && low < 0) ||
                              (high != null && high < 0) ||
                              (low != null && high != null && low > high)) {
                            update(() => error =
                                'Informe valores válidos; o mínimo deve ser menor ou igual ao máximo.');
                            return;
                          }
                          _filter.minimum = low;
                          _filter.maximum = high;
                          applied = true;
                          Navigator.pop(ctx);
                        },
                        child: const Text('Aplicar'))
                  ]);
            })));
    if (!applied) _filter = previous;
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final transactions = List<AppTransaction>.from(app.transactions)
      ..sort((a, b) => b.date.compareTo(a.date));
    final meta = app.transactionMetadata;
    final searching = _query.trim().isNotEmpty;
    final searchedCents = TransactionFilter.searchedCents(_query);
    final month = _month;
    final filtered = transactions.where((tx) {
      if (!searching &&
          month != null &&
          (tx.date.year != month.year || tx.date.month != month.month)) {
        return false;
      }
      final m = meta[tx.id] ?? TransactionMetadata(transactionId: tx.id);
      if (!TransactionFilter.matchesType(tx, m, _type) ||
          !_filter.matches(tx, m) ||
          (_filter.bank != null &&
              (_filter.bank == 'seen') != _seen.contains(tx.id))) {
        return false;
      }
      if (_query.trim().isEmpty) return true;
      final q = _query.toLowerCase().trim();
      final account = app.accountById(tx.accountId)?.name ?? '';
      final category = app.categoryLabel(tx);
      final subcategory = meta[tx.id]?.subcategory ?? '';
      // "55,90" finds the entries of that amount (UX-06).
      return (searchedCents != null &&
              (tx.amount * 100).round() == searchedCents) ||
          tx.description.toLowerCase().contains(q) ||
          tx.note.toLowerCase().contains(q) ||
          account.toLowerCase().contains(q) ||
          category.toLowerCase().contains(q) ||
          subcategory.toLowerCase().contains(q) ||
          DateFormat('dd/MM/yyyy').format(tx.date).contains(q);
    }).toList();
    final account =
        widget.accountId == null ? null : app.accountById(widget.accountId!);
    // The account of the screen itself is not a filter the person set.
    final filters = _filter.count -
        (account != null && _filter.accountId == account.id ? 1 : 0);
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final picked = filtered.where((t) => _picked.contains(t.id)).toList();
    var sum = 0.0;
    for (final t in picked) {
      sum += t.type == 'income' ? _main(app, t) : -_main(app, t);
    }
    final head =
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Row(children: [
          Expanded(
              child: Text(
                  searching
                      ? 'Busca em todos os meses'
                      : month == null
                          ? 'Todos os meses'
                          : 'Mês em vista',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant))),
          ConstrainedBox(
            constraints:
                BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width - 32),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                NexoMonthPill(
                    label: month == null ? 'Todos' : ptMonthYear(month),
                    onPrevious: () => setState(() => _month = month == null
                        ? DateTime(DateTime.now().year, DateTime.now().month)
                        : DateTime(month.year, month.month - 1)),
                    onNext: month == null ||
                            (month.year == DateTime.now().year &&
                                month.month == DateTime.now().month)
                        ? null
                        : () => setState(() =>
                            _month = DateTime(month.year, month.month + 1))),
                const SizedBox(width: 6),
                IconButton(
                    tooltip: month == null ? 'Só este mês' : 'Todos os meses',
                    onPressed: () => setState(() => _month = month == null
                        ? DateTime(DateTime.now().year, DateTime.now().month)
                        : null),
                    icon: Icon(month == null
                        ? Icons.calendar_month_outlined
                        : Icons.all_inclusive)),
              ]),
            ),
          ),
        ]),
      ),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            _TypeChip(
              label: 'Todos',
              value: 'all',
              current: _type,
              onTap: (v) => setState(() => _type = v),
            ),
            _TypeChip(
              label: 'Despesas',
              value: 'expense',
              current: _type,
              onTap: (v) => setState(() => _type = v),
            ),
            _TypeChip(
              label: 'Receitas',
              value: 'income',
              current: _type,
              onTap: (v) => setState(() => _type = v),
            ),
            _TypeChip(
                label: 'Neutros',
                value: 'neutral',
                current: _type,
                onTap: (v) => setState(() => _type = v)),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            '${filtered.length} lançamento${filtered.length == 1 ? '' : 's'}',
            style: Theme.of(context).textTheme.labelMedium,
          ),
          if (filtered.isNotEmpty) ...[
            const SizedBox(height: 6),
            _Totals(app: app, rows: filtered),
          ],
        ]),
      ),
    ]);
    Future<void> open(AppTransaction tx) async {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => AddTransactionScreen(
            existing: tx,
            initialType: tx.type,
          ),
        ),
      );
      if (mounted) setState(() {});
    }

    const empty = Padding(
      padding: EdgeInsets.all(32),
      child: Text(
        'Nenhum lançamento encontrado. Tente outro termo ou filtro.',
        textAlign: TextAlign.center,
      ),
    );
    return PopScope(
      canPop: picked.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(_picked.clear);
      },
      child: Scaffold(
        appBar: picked.isNotEmpty
            ? AppBar(
                leading: IconButton(
                    tooltip: 'Cancelar seleção',
                    onPressed: () => setState(_picked.clear),
                    icon: const Icon(Icons.close)),
                title: Text(
                    app.settings.hideBalance
                        ? '${picked.length}'
                        : '${picked.length} · ${formatAmount(sum, app.settings.currency)}',
                    style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontFeatures: NexoTones.figures)),
                actions: [
                  IconButton(
                      tooltip: 'Mudar categoria',
                      onPressed: _busy ? null : () => _changeCategory(picked),
                      icon: const Icon(Icons.sell_outlined)),
                  IconButton(
                      tooltip: 'Excluir selecionados',
                      onPressed: _busy ? null : () => _deletePicked(picked),
                      icon: const Icon(Icons.delete_outline_rounded)),
                ],
              )
            : AppBar(
                actions: [
                  if (account != null)
                    IconButton(
                        tooltip: 'Editar conta',
                        onPressed: () => AccountsScreen.openSheet(context,
                            existing: account),
                        icon: const Icon(Icons.edit_outlined)),
                  IconButton(
                      tooltip: 'Novo lançamento (Ctrl+N)',
                      icon: const Icon(Icons.add),
                      onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => const AddTransactionScreen()))),
                  // A filter left on hides entries: the button says so (UX-07).
                  IconButton(
                      tooltip: filters == 0
                          ? 'Filtros'
                          : 'Filtros (${ptCount(filters, 'ativo')})',
                      onPressed: _filters,
                      icon: Badge(
                          isLabelVisible: filters > 0,
                          label: Text('$filters'),
                          child: Icon(filters == 0
                              ? Icons.filter_alt_outlined
                              : Icons.filter_alt)))
                ],
                title: Text(account?.name ?? 'Extrato',
                    style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
        body: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              controller: _controller,
              focusNode: widget.searchFocus,
              autofocus: widget.autofocus,
              onChanged: (value) => setState(() => _query = value),
              decoration: InputDecoration(
                hintText: 'Buscar por descrição, valor ou data',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        onPressed: () {
                          _controller.clear();
                          setState(() => _query = '');
                        },
                        tooltip: 'Limpar busca',
                        icon: const Icon(Icons.close_rounded),
                      ),
              ),
            ),
          ),
          if (wide) head,
          Expanded(
            child: wide && filtered.isEmpty
                ? const Center(child: empty)
                : wide
                    ? DesktopTransactionTable(
                        app: app,
                        rows: filtered,
                        picked: _picked,
                        onPick: _pick)
                    // On a phone only the search stays; the rest scrolls away.
                    : _DayList(
                        oneAccount: account != null,
                        app: app,
                        rows: filtered,
                        header: filtered.isEmpty
                            ? Column(children: [head, empty])
                            : head,
                        picked: _picked,
                        onPick: _pick,
                        onOpen: picked.isEmpty ? open : _pick),
          ),
        ]),
      ),
    );
  }
}

class _TypeChip extends StatelessWidget {
  final String label;
  final String value;
  final String current;
  final ValueChanged<String> onTap;

  const _TypeChip({
    required this.label,
    required this.value,
    required this.current,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: current == value,
        onSelected: (_) => onTap(value),
      ),
    );
  }
}

double _main(AppProvider app, AppTransaction t) => app.convertToMain(
    t.amount,
    t.currency.isNotEmpty
        ? t.currency
        : app.accountById(t.accountId)?.currency ?? app.settings.currency);

/// Counted income and spending of what is listed (neutral and pending out).
class _Totals extends StatelessWidget {
  final AppProvider app;
  final List<AppTransaction> rows;
  const _Totals({required this.app, required this.rows});
  @override
  Widget build(BuildContext context) {
    if (app.settings.hideBalance) return const SizedBox.shrink();
    var income = 0.0, expense = 0.0;
    for (final t in rows) {
      final m = app.transactionMetadata[t.id];
      if (FinanceRules.isNeutral(t, m) || m?.isPending == true) continue;
      if (t.type == 'income') income += _main(app, t);
      if (t.type == 'expense') expense += _main(app, t);
    }
    final result = income - expense;
    String money(double v) => formatAmount(v, app.settings.currency);
    // What came in, what went out, what was left.
    return NexoInkPanel(
      padding: const EdgeInsets.fromLTRB(
          NexoSpace.lg, NexoSpace.md, NexoSpace.lg, NexoSpace.md),
      child: Row(children: [
        Expanded(
            child: NexoInkStat(
                label: 'Entradas',
                value: money(income),
                color: NexoTones.incomeOnInk)),
        const SizedBox(width: NexoSpace.sm),
        Expanded(
            child: NexoInkStat(
                label: 'Saídas',
                value: money(expense),
                color: NexoTones.expenseOnInk)),
        const SizedBox(width: NexoSpace.sm),
        Expanded(
            child: NexoInkStat(
                label: 'Resultado',
                value: money(result),
                color: result >= 0
                    ? NexoTones.incomeOnInk
                    : NexoTones.expenseOnInk)),
      ]),
    );
  }
}

/// Statement grouped by day, like a bank app: day header with the net of
/// the day, then each movement with its category, account and status.
class _DayList extends StatelessWidget {
  final AppProvider app;
  final List<AppTransaction> rows;
  final void Function(AppTransaction) onOpen, onPick;

  /// Month, filters and totals: first in the list, so they scroll away.
  final Widget header;
  final Set<String> picked;

  /// The screen of one account does not repeat its name in every row.
  final bool oneAccount;
  const _DayList(
      {required this.app,
      required this.oneAccount,
      required this.rows,
      required this.header,
      required this.picked,
      required this.onPick,
      required this.onOpen});

  String _day(DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    if (day == today) return 'Hoje';
    if (day == today.subtract(const Duration(days: 1))) return 'Ontem';
    final label = DateFormat("EEE, d 'de' MMM", 'pt_BR').format(d);
    return day.year == today.year ? label : '$label de ${day.year}';
  }

  @override
  Widget build(BuildContext context) {
    final items = <Object>[];
    DateTime? current;
    final net = <DateTime, double>{};
    for (final t in rows) {
      final day = DateTime(t.date.year, t.date.month, t.date.day);
      if (day != current) {
        items.add(day);
        current = day;
      }
      items.add(t);
      final m = app.transactionMetadata[t.id];
      if (!FinanceRules.isNeutral(t, m) && m?.isPending != true) {
        net[day] = (net[day] ?? 0) +
            (t.type == 'income' ? _main(app, t) : -_main(app, t));
      }
    }
    final theme = Theme.of(context);
    final hidden = app.settings.hideBalance;
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: items.length + 1,
      itemBuilder: (context, position) {
        if (position == 0) return header;
        final index = position - 1;
        final item = items[index];
        if (item is DateTime) {
          final value = net[item] ?? 0;
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 6),
            child: Row(children: [
              Expanded(
                  child: Text(_day(item),
                      style: theme.textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w600))),
              if (!hidden && value != 0)
                Text(
                    '${value > 0 ? '+' : '−'}${formatAmount(value.abs(), app.settings.currency)}',
                    style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        fontFeatures: NexoTones.figures)),
            ]),
          );
        }
        final tx = item as AppTransaction;
        final account = app.accountById(tx.accountId);
        final category = app.categoryFor(tx);
        final m = app.transactionMetadata[tx.id];
        final neutral = FinanceRules.isNeutral(tx, m);
        final currency = tx.currency.isNotEmpty
            ? tx.currency
            : (account?.currency ?? app.settings.currency);
        final income = tx.type == 'income';
        final status = income && m?.isPending != true
            ? 'Recebido'
            : (m?.isOverdue == true
                ? 'Atrasado'
                : m?.status == 'pending'
                    ? 'Pendente'
                    : 'Pago');
        final color = neutral
            ? theme.colorScheme.onSurfaceVariant
            : m?.isOverdue == true
                ? NexoTones.expense(context)
                : m?.isPending == true
                    ? NexoTones.warning(context)
                    : income
                        ? NexoTones.income(context)
                        : null;
        // One block per day: the rows of a day read as a single group.
        final first = items[index - 1] is DateTime;
        final last = index == items.length - 1 || items[index + 1] is DateTime;
        final radius = BorderRadius.vertical(
            top: Radius.circular(first ? NexoRadius.card : 0),
            bottom: Radius.circular(last ? NexoRadius.card : 0));
        final selected = picked.contains(tx.id);
        // With large text the amount goes below the name instead of cutting it.
        final large = MediaQuery.textScalerOf(context).scale(1) > 1.15;
        final name = Text(
          tx.description.trim().isEmpty
              ? (category?.name ?? 'Lançamento')
              : tx.description,
          maxLines: large ? 2 : 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600),
        );
        final amount = Text(
            hidden
                ? '••••'
                : '${income ? '+' : '-'}${formatAmount(tx.amount, currency)}',
            style: TextStyle(
                fontWeight: FontWeight.w600,
                color: color,
                fontFeatures: NexoTones.figures));
        return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Material(
              color: selected
                  ? theme.colorScheme.secondaryContainer
                  : theme.colorScheme.surfaceContainerLow,
              borderRadius: radius,
              clipBehavior: Clip.antiAlias,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                ListTile(
                  shape: RoundedRectangleBorder(borderRadius: radius),
                  leading: selected
                      ? const CircleAvatar(
                          radius: 20, child: Icon(Icons.check, size: 20))
                      : neutral
                          ? CircleAvatar(
                              radius: 20,
                              backgroundColor:
                                  theme.colorScheme.surfaceContainerHigh,
                              child: const Icon(Icons.swap_horiz, size: 20))
                          : CategoryDot(category: category, size: 40),
                  title: large
                      ? Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          spacing: 12,
                          children: [name, amount])
                      : name,
                  subtitle: Text(
                    [
                      if (account != null && !oneAccount) account.name,
                      if (category != null && !neutral) category.name,
                      if ((m?.subcategory ?? '').isNotEmpty) m!.subcategory,
                      // Paid is the normal case; only the exceptions are said.
                      if (status != 'Pago' && status != 'Recebido') status,
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: large
                      ? null
                      : ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 130),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: amount,
                          ),
                        ),
                  selected: selected,
                  onTap: () => onOpen(tx),
                  onLongPress: () => onPick(tx),
                ),
                if (!last) const Divider(height: 1, indent: 72),
              ]),
            ));
      },
    );
  }
}
