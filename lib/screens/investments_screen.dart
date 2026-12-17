import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import 'package:fl_chart/fl_chart.dart';
import '../investments/fixed_income.dart';
import '../investments/quote_refresh.dart';
import '../investments/cdi_benchmark.dart';
import '../investments/investment_models.dart';
import '../investments/investment_repository.dart';
import '../investments/investment_quotes.dart';
import '../investments/foreign_quotes.dart';
import '../models/models.dart' show SavingsGoal;
import '../providers/app_provider.dart';
import 'bank_positions_screen.dart';
import 'contribution_screen.dart';
import '../theme/app_theme.dart';
import '../utils/finance_input.dart';
import '../widgets/analysis_widgets.dart';
import '../widgets/investment_market_info.dart';
import '../widgets/investment_price_chart.dart';
import '../widgets/portfolio_charts.dart';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import '../services/bank_movements.dart';
import '../services/b3_import.dart';
import '../services/market_indices.dart';
import '../services/net_worth_history.dart';
import '../utils/snackbar.dart';
import '../widgets/nexo_ui.dart';
import '../services/diagnostics.dart';
import '../widgets/nexo_brand.dart';

String _money(BuildContext context, int cents) =>
    context.read<AppProvider>().settings.hideBalance
        ? '••••'
        : formatAmount(cents / 100, 'BRL');

/// An amount in the currency of the asset (dollars for a US stock).
String _moneyIn(BuildContext context, int cents, String currency) =>
    context.read<AppProvider>().settings.hideBalance
        ? '••••'
        : formatAmount(cents / 100, currency);
String _quantity(int units) =>
    NumberFormat('0.######', 'pt_BR').format(units / investmentScale);

/// What a quote round could not update: the first problem, and how many
/// more. Null when everything was read.
String? quoteProblems(List<String> problems) => problems.isEmpty
    ? null
    : problems.length == 1
        ? problems.first
        : '${problems.first} E mais ${problems.length - 1} sem cotação.';
const _trackingNotice =
    'Aportes e resgates vinculados movimentam o saldo da conta, sem contar como consumo. Proventos vinculados entram como receita. Posições antigas continuam sem movimentar contas até sua revisão.';

class InvestmentsScreen extends StatefulWidget {
  final bool active;
  const InvestmentsScreen({super.key, this.active = true});
  @override
  State<InvestmentsScreen> createState() => _InvestmentsScreenState();
}

class _InvestmentsScreenState extends State<InvestmentsScreen> {
  final repository = InvestmentRepository();
  late Future<List<InvestmentPosition>> _data;
  bool _refreshing = false;
  String _search = '', _class = 'Todas', _groupBy = 'Classe';

  /// Only positions of this group of [_groupBy]; null shows all.
  String? _group;
  bool _showArchived = false;
  String? _quoteStatus;
  @override
  void initState() {
    super.initState();
    _data = repository.load();
    InvestmentRepository.revision.addListener(_reload);
    _autoQuotes();
    _earn();
  }

  bool _earning = false;

  /// What the fixed income is worth today; writes only when it changed.
  Future<void> _earn() async {
    if (_earning) return;
    _earning = true;
    try {
      await FixedIncomeRefresh.run(repository: repository);
    } catch (_) {
      // The last value stays, with its date.
    } finally {
      _earning = false;
    }
  }

  @override
  void dispose() {
    InvestmentRepository.revision.removeListener(_reload);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant InvestmentsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) {
      _autoQuotes();
      _earn();
    }
  }

  void _reload() {
    if (mounted)
      setState(() {
        _data = repository.load();
      });
  }

  Future<void> _autoQuotes() async {
    try {
      if ((await InvestmentQuoteSettings.enabled() ||
              SupabaseForeignQuotes.instance != null) &&
          mounted) {
        await _quotes(auto: true);
      }
    } catch (_) {
      if (mounted)
        setState(() => _quoteStatus =
            'Não foi possível ler a configuração de cotações. A carteira continua disponível.');
    }
  }

  /// One round for both markets: the B3 through brapi (when configured) and
  /// the United States through the Nexo server. A failure in one keeps the
  /// last price of the other untouched.
  Future<void> _quotes({bool auto = false}) async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      final quotable = (await repository.load())
          .where((p) => p.quantity > 0 && p.investment.canQuote)
          .toList();
      final foreign = quotable.where((p) => p.investment.foreign).toList();
      final brapiOn = await InvestmentQuoteSettings.enabled();
      final positions = brapiOn
          ? quotable.where((p) => !p.investment.foreign).toList()
          : <InvestmentPosition>[];
      if (positions.isEmpty && foreign.isEmpty) {
        if (!brapiOn && !auto && quotable.isNotEmpty) {
          if (mounted) await _settings();
          return;
        }
        if (mounted && !auto)
          setState(() => _quoteStatus =
              'Cadastre uma ação, FII ou ETF com ticker para consultar. Renda fixa e cripto usam preço manual.');
        return;
      }
      if (!await InvestmentQuoteSettings.claimRefresh()) {
        if (mounted && !auto)
          setState(() => _quoteStatus =
              'Consultas limitadas a uma rodada a cada 15 minutos. Os últimos valores continuam disponíveis.');
        return;
      }
      final r = await QuoteRefresh.round(
          b3: positions,
          foreign: foreign,
          usdFx: mounted ? context.read<AppProvider>().fxMicros('USD') : null,
          alive: () => mounted);
      final updated = r.updated, problems = r.problems;
      if (mounted)
        setState(() => _quoteStatus =
            '$updated código(s) consultado(s). ${quoteProblems(problems) ?? (r.codes > QuoteRefresh.maxCodes ? 'Limite de 20 códigos por rodada.' : 'Confira a data de cada preço; cotações podem ter atraso.')}');
    } catch (_) {
      if (mounted)
        setState(() => _quoteStatus =
            'Falha ao consultar ou salvar cotações. Você pode continuar usando a carteira offline.');
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _settings() async {
    await showDialog<void>(
        context: context, builder: (_) => const _QuoteSettingsDialog());
    _reload();
  }

  Future<void> _create() async {
    await showDialog<void>(
        context: context, builder: (_) => const _OperationDialog());
  }

  @override
  Widget build(BuildContext context) {
    final private = context.watch<AppProvider>().settings.hideBalance;
    return Scaffold(
      appBar: AppBar(
          title: Text('Investimentos',
              style: TextStyle(fontWeight: FontWeight.w600)),
          actions: [
            IconButton(
                tooltip: 'Adicionar investimento',
                onPressed: _create,
                icon: const Icon(Icons.add)),
            IconButton(
                tooltip: 'Plano de aportes',
                onPressed: () => Navigator.push(context,
                    NexoRoute(builder: (_) => const ContributionScreen())),
                icon: const Icon(Icons.track_changes_outlined)),
            IconButton(
                tooltip: 'Atualizar cotações',
                onPressed: _refreshing ? null : _quotes,
                icon: _refreshing
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.refresh)),
            PopupMenuButton<VoidCallback>(
                tooltip: 'Mais ações',
                onSelected: (run) => run(),
                itemBuilder: (_) => [
                      PopupMenuItem(
                          value: () => Navigator.push(
                              context,
                              NexoRoute(
                                  builder: (_) => const BankPositionsScreen())),
                          child: const Text('Comparar com os bancos')),
                      PopupMenuItem(
                          value: _importB3,
                          child: const Text('Importar negociações da B3')),
                      PopupMenuItem(
                          value: _settings,
                          child: const Text('Configurar cotações')),
                    ]),
          ]),
      body: FutureBuilder<List<InvestmentPosition>>(
          future: _data,
          builder: (context, snapshot) {
            if (snapshot.hasError)
              return Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Text('Não foi possível carregar a carteira.'),
                TextButton(
                    onPressed: _reload, child: const Text('Tentar novamente'))
              ]));
            if (!snapshot.hasData)
              return const Center(child: CircularProgressIndicator());
            final all = snapshot.data!;
            final shown = all
                .where((p) =>
                    (_showArchived || !p.investment.archived) &&
                    (_class == 'Todas' || p.investment.assetClass == _class) &&
                    (_group == null || portfolioGroup(p, _groupBy) == _group) &&
                    '${p.investment.name} ${p.investment.ticker} ${p.investment.institution}'
                        .toLowerCase()
                        .contains(_search.toLowerCase()))
                .toList()
              ..sort((a, b) => b.value.compareTo(a.value));
            List<Widget> brokerCash(BuildContext context) {
              final app = context.read<AppProvider>();
              final brokers =
                  app.accounts.where((a) => a.type == 'broker').toList();
              final waiting = app.transactions
                  .where((t) =>
                      t.id.startsWith('investment:') &&
                      app.transactionMetadata[t.id]?.isPending == true)
                  .toList();
              if (brokers.isEmpty && waiting.isEmpty) return const [];
              final cash = brokers.fold<double>(
                  0, (s, a) => s + app.convertToMain(a.balance, a.currency));
              final net = waiting.fold<double>(
                  0,
                  (s, t) =>
                      s +
                      app.convertToMain(
                          t.type == 'expense' ? -t.amount : t.amount,
                          t.currency.isEmpty
                              ? app.settings.currency
                              : t.currency));
              return [
                const SizedBox(height: 8),
                if (brokers.isNotEmpty)
                  Text(
                      'Caixa na corretora: ${_money(context, (cash * 100).round())}, fora do disponível para gastar.'),
                if (waiting.isNotEmpty)
                  Text(
                      'Aguardando liquidação: ${waiting.length == 1 ? '1 operação' : '${waiting.length} operações'} (${net >= 0 ? '+' : '−'} ${_money(context, (net.abs() * 100).round())}). O dinheiro entra ou sai da conta no dia útil da B3.'),
              ];
            }

            int sum(int Function(InvestmentPosition) pick) =>
                all.fold(0, (v, p) => v + pick(p));
            final groups = portfolioGroups(all, _groupBy);
            final now = DateTime.now();
            final monthly = all
                .expand((p) => p.operations)
                .where((o) =>
                    o.kind == 'buy' &&
                    o.date.toLocal().year == now.year &&
                    o.date.toLocal().month == now.month)
                .fold(0, (v, o) => v + o.mainCents);
            return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                child: Center(
                    child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1440),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              NexoInkPanel(
                                  padding: const EdgeInsets.all(
                                      NexoSpace.lg + NexoSpace.xs),
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Text('Sua carteira, em reais',
                                            style: TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w600)),
                                        const SizedBox(height: NexoSpace.md),
                                        AnalysisMetrics(values: [
                                          (
                                            'Valor de referência',
                                            _money(context, sum((p) => p.value))
                                          ),
                                          (
                                            'Custo da posição',
                                            _money(context, sum((p) => p.cost))
                                          )
                                        ]),
                                        const SizedBox(height: 12),
                                        _PositionChange(
                                          change: sum((p) => p.unrealized),
                                          cost: sum((p) => p.cost),
                                        ),
                                        const SizedBox(height: 8),
                                        const Text(
                                            'Variação sobre o custo da posição atual, sem vendas e proventos. Não é o rendimento do dia.'),
                                        ...brokerCash(context),
                                      ])),
                              if (all.any((p) => p.operations.isNotEmpty)) ...[
                                const SizedBox(height: 16),
                                _CdiCard(positions: all),
                                const SizedBox(height: 16),
                                _HistoryCard(positions: all),
                              ],
                              const SizedBox(height: 16),
                              const _IndicesCard(),
                              if (_quoteStatus != null)
                                Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 12),
                                    child: Text(_quoteStatus!)),
                              if (all.isEmpty)
                                Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 32),
                                    child: Column(children: [
                                      const Icon(Icons.show_chart, size: 56),
                                      const SizedBox(height: 12),
                                      Text('Seu próximo passo começa aqui',
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleLarge),
                                      const SizedBox(height: 8),
                                      const Text(
                                          'Cadastre o que você já tem ou registre sua primeira compra. Separe o que aportou da valorização e acompanhe a distribuição da carteira.',
                                          textAlign: TextAlign.center),
                                      TextButton(
                                          onPressed: _create,
                                          child: const Text(
                                              'Cadastrar primeiro investimento')),
                                    ])),
                              if (all.isNotEmpty) ...[
                                const SizedBox(height: 16),
                                PortfolioCharts(
                                    positions: all,
                                    onAsset: (id) => Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                            builder: (_) =>
                                                _InvestmentDetail(id: id)))),
                                const SizedBox(height: 16),
                                TextField(
                                    decoration: const InputDecoration(
                                        labelText:
                                            'Buscar ativo ou instituição',
                                        prefixIcon: Icon(Icons.search)),
                                    onChanged: (v) =>
                                        setState(() => _search = v)),
                                const SizedBox(height: 12),
                                Wrap(spacing: 8, children: [
                                  for (final c in [
                                    'Todas',
                                    ...investmentClasses
                                  ])
                                    ChoiceChip(
                                        label: Text(c),
                                        selected: c == _class,
                                        onSelected: (_) =>
                                            setState(() => _class = c))
                                ]),
                                const SizedBox(height: 12),
                                if (all.any((p) => p.investment.archived))
                                  SwitchListTile.adaptive(
                                    contentPadding: EdgeInsets.zero,
                                    title: const Text(
                                        'Mostrar posições retiradas'),
                                    subtitle: const Text(
                                        'O histórico e os resultados continuam preservados.'),
                                    value: _showArchived,
                                    onChanged: (v) =>
                                        setState(() => _showArchived = v),
                                  ),
                                if (shown.isEmpty)
                                  const Text(
                                      'Nenhum investimento neste filtro.'),
                                for (final p in shown)
                                  _PositionCard(
                                    position: p,
                                    onTap: () => Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                            builder: (_) => _InvestmentDetail(
                                                id: p.investment.id))),
                                  ),
                                const SizedBox(height: 24),
                                LayoutBuilder(builder: (context, c) {
                                  final allocation = AnalysisCard(
                                      title: 'Distribuição da carteira',
                                      child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            SingleChildScrollView(
                                              scrollDirection: Axis.horizontal,
                                              child: SegmentedButton<String>(
                                                  showSelectedIcon: false,
                                                  segments: [
                                                    for (final g
                                                        in portfolioDimensions)
                                                      ButtonSegment(
                                                          value: g,
                                                          label: Text(g))
                                                  ],
                                                  selected: {_groupBy},
                                                  onSelectionChanged: (v) =>
                                                      setState(() {
                                                        _groupBy = v.single;
                                                        _group = null;
                                                      })),
                                            ),
                                            const SizedBox(height: 12),
                                            if (_group != null)
                                              Align(
                                                  alignment:
                                                      Alignment.centerLeft,
                                                  child: InputChip(
                                                      label: Text('Só $_group'),
                                                      onDeleted: () => setState(
                                                          () =>
                                                              _group = null))),
                                            private
                                                ? const Text(
                                                    'Distribuição oculta no modo privado.')
                                                : _Allocation(
                                                    groups: groups,
                                                    onClass: (v) =>
                                                        setState(() {
                                                          if (_groupBy ==
                                                              'Classe') {
                                                            _class = v;
                                                          } else {
                                                            _group = v;
                                                          }
                                                        })),
                                          ]));
                                  final results = AnalysisCard(
                                      title: 'Resultados registrados',
                                      child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            AnalysisMetrics(values: [
                                              (
                                                'Vendas: ganho/perda',
                                                _money(context,
                                                    sum((p) => p.realized))
                                              ),
                                              (
                                                'Proventos recebidos',
                                                _money(context,
                                                    sum((p) => p.income))
                                              ),
                                              (
                                                'Compras neste mês',
                                                _money(context, monthly)
                                              )
                                            ]),
                                            const SizedBox(height: 12),
                                            const Text(
                                                'Custo médio nas vendas. Informe valores líquidos de taxas. Sem apuração de impostos ou recomendação de compra.'),
                                          ]));
                                  if (c.maxWidth < 800)
                                    return Column(children: [
                                      allocation,
                                      const SizedBox(height: 12),
                                      results
                                    ]);
                                  return Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Expanded(child: allocation),
                                        const SizedBox(width: 16),
                                        Expanded(child: results)
                                      ]);
                                }),
                              ],
                              const SizedBox(height: 16),
                              const Text(_trackingNotice),
                            ]))));
          }),
    );
  }
}

/// The portfolio against the same money at 100% of the CDI.
/// Import from the B3 investor area ("Negociação" Excel): each trade becomes
/// a buy or sell; the id is the trade's fingerprint, so a second import of
/// the same file adds nothing. New tickers become investments in "Ações".
extension _B3 on _InvestmentsScreenState {
  Future<void> _importB3() async {
    final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom, allowedExtensions: ['xlsx'], withData: true);
    if (picked == null || picked.files.isEmpty || !mounted) return;
    final file = picked.files.first;
    final bytes = file.bytes ?? await File(file.path!).readAsBytes();
    final B3ImportResult result;
    try {
      result = B3Import.parse(bytes);
    } catch (e) {
      if (mounted) showAppSnackbar(context, 'Arquivo não reconhecido: $e');
      return;
    }
    if (!mounted) return;
    if (result.trades.isEmpty) {
      showAppSnackbar(
          context,
          result.skipped.isEmpty
              ? 'Nenhuma negociação encontrada. Exporte "Negociação" na área do investidor da B3.'
              : 'Nada importável. ${result.skipped.first}');
      return;
    }
    final positions = await repository.load();
    final known = {
      for (final p in positions)
        for (final o in p.operations) o.id
    };
    final fresh =
        result.trades.where((t) => !known.contains(t.fingerprint)).toList();
    if (!mounted) return;
    final go = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (_) => _B3ReviewSheet(
            trades: fresh,
            already: result.trades.length - fresh.length,
            skipped: result.skipped));
    if (go != true || !mounted) return;
    var done = 0;
    final byTicker = {
      for (final p in positions) p.investment.ticker.toUpperCase(): p.investment
    };
    for (final t in fresh) {
      try {
        var inv = byTicker[t.ticker];
        final op = t.toOperation(inv?.id ?? const Uuid().v4());
        if (inv == null) {
          if (t.kind == 'sell') continue; // nothing to sell from
          inv = Investment(
              id: op.investmentId,
              name: t.ticker,
              assetClass: 'Ações',
              ticker: t.ticker,
              institution: t.institution,
              priceMicros: t.priceCents * 10000,
              priceAt: t.date);
          await repository.create(inv, op);
          byTicker[t.ticker] = inv;
        } else {
          await repository.record(op);
        }
        done++;
      } catch (e) {
        Diagnostics.note('importação B3', e);
      }
    }
    if (mounted) {
      showAppSnackbar(context,
          'Importadas $done de ${fresh.length} negociações. Confira as posições e vincule o caixa se quiser.');
    }
  }
}

class _B3ReviewSheet extends StatelessWidget {
  const _B3ReviewSheet(
      {required this.trades, required this.already, required this.skipped});
  final List<B3Trade> trades;
  final int already;
  final List<String> skipped;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * .75,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text('Negociações da B3',
              style: theme.textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.w600)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Text(
              '${trades.length} nova(s)${already > 0 ? ', $already já importada(s)' : ''}${skipped.isNotEmpty ? ', ${skipped.length} linha(s) ilegível(is)' : ''}. Compras e vendas entram como operações; o caixa não é movimentado até você vincular uma conta.',
              style: theme.textTheme.bodySmall),
        ),
        Expanded(
          child: ListView(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
              children: [
                for (final t in trades)
                  ListTile(
                      dense: true,
                      leading: Icon(t.kind == 'buy'
                          ? Icons.south_west_rounded
                          : Icons.north_east_rounded),
                      title: Text(
                          '${t.ticker} · ${t.quantity} × ${formatAmount(t.priceCents / 100, 'BRL')}'),
                      subtitle: Text(
                          '${DateFormat('dd/MM/yyyy').format(t.date)} · ${t.kind == 'buy' ? 'compra' : 'venda'} · ${t.institution}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                      trailing: Text(formatAmount(t.totalCents / 100, 'BRL'),
                          style: TextStyle(
                              fontFeatures: NexoTones.figures,
                              fontWeight: FontWeight.w600))),
              ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: FilledButton(
              onPressed:
                  trades.isEmpty ? null : () => Navigator.of(context).pop(true),
              child: Text('Importar ${trades.length} negociação(ões)')),
        ),
      ]),
    );
  }
}

/// Months back: cash plus what was put into investments (at cost), and the
/// income the investments paid. Bars, not a market curve: this is what the
/// person holds and put in, month by month. Negative is real: a card bill
/// bigger than what is in the accounts.
class _HistoryCard extends StatelessWidget {
  const _HistoryCard({required this.positions});
  final List<InvestmentPosition> positions;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final data = app.netWorthInputs(positions);
    final points = netWorthHistory(data, now: DateTime.now(), months: 6);
    final top =
        points.fold<double>(0, (m, p) => p.total.abs() > m ? p.total.abs() : m);
    final last = points.last;
    final atMarket = last.total - last.invested + data.marketValue;
    final hidden = app.settings.hideBalance;
    String money(double v) =>
        hidden ? '••••' : formatAmount(v, app.settings.currency);
    return AnalysisCard(
        title: 'Patrimônio ao longo do tempo',
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final p in points)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                SizedBox(
                    width: 44,
                    child: Text(DateFormat('MMM', 'pt_BR').format(p.month),
                        style: Theme.of(context).textTheme.labelSmall)),
                Expanded(
                    child: NexoProgress(
                        color: p.total < 0
                            ? NexoTones.expense(context)
                            : Theme.of(context).colorScheme.primary,
                        value: top <= 0
                            ? 0
                            : (p.total.abs() / top).clamp(0, 1).toDouble())),
                const SizedBox(width: 8),
                SizedBox(
                    width: 112,
                    child: Text(money(p.total),
                        textAlign: TextAlign.end,
                        style: TextStyle(
                            fontFeatures: NexoTones.figures,
                            fontWeight: FontWeight.w500,
                            fontSize: 12))),
              ]),
            ),
          const SizedBox(height: 6),
          Text(
              'Contas e cartões no fim de cada mês, mais investimentos ao custo, objetivos e bens, menos dívidas. Negativo é quando a fatura passa do que há nas contas.'
              '${points.length < 6 ? ' Seus registros começam em ${DateFormat('MMMM', 'pt_BR').format(points.first.month)}.' : ''}'
              ' Hoje, pela cotação: ${money(atMarket)}. Proventos nos últimos 6 meses: ${money(points.fold(0.0, (s, p) => s + p.income))}.',
              style: Theme.of(context).textTheme.bodySmall),
        ]));
  }
}

/// IPCA, Selic and the dollar from the Central Bank, as context.
class _IndicesCard extends StatefulWidget {
  const _IndicesCard();
  @override
  State<_IndicesCard> createState() => _IndicesCardState();
}

class _IndicesCardState extends State<_IndicesCard> {
  late final Future<IndexReading?> _reading = MarketIndices().read();

  @override
  Widget build(BuildContext context) => FutureBuilder<IndexReading?>(
      future: _reading,
      builder: (context, snapshot) {
        final r = snapshot.data;
        final small = Theme.of(context).textTheme.bodySmall;
        if (snapshot.connectionState != ConnectionState.done) {
          return AnalysisCard(
              title: 'Índices do Banco Central',
              child: Text('Lendo…', style: small));
        }
        if (r == null) {
          return AnalysisCard(
              title: 'Índices do Banco Central',
              child: Text(
                  'Sem leitura ainda: precisa de internet uma vez por dia.',
                  style: small));
        }
        String pct(double? v) =>
            v == null ? '—' : '${v.toStringAsFixed(2).replaceAll('.', ',')}%';
        return AnalysisCard(
            title: 'Índices do Banco Central',
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              AnalysisMetrics(values: [
                ('IPCA 12 meses', pct(r.ipca12m)),
                ('Selic ao ano', pct(r.selic)),
                (
                  'Dólar (PTAX)',
                  r.ptax == null ? '—' : formatAmount(r.ptax!, 'BRL')
                ),
              ]),
              const SizedBox(height: 6),
              Text(
                  'Lidos em ${DateFormat('dd/MM HH:mm').format(r.at)}. Fonte: BCB (SGS 433, 432; PTAX).',
                  style: small),
            ]));
      });
}

class _CdiCard extends StatefulWidget {
  const _CdiCard({required this.positions});
  final List<InvestmentPosition> positions;

  @override
  State<_CdiCard> createState() => _CdiCardState();
}

class _CdiCardState extends State<_CdiCard> {
  CdiSeries? _series;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  DateTime? get _since => widget.positions
      .expand((p) => p.operations)
      .map((o) => o.date.toLocal())
      .fold<DateTime?>(null, (a, d) => a == null || d.isBefore(a) ? d : a);

  Future<void> _load() async {
    final since = _since;
    if (since == null) return;
    final cached = await CdiSource.cached();
    if (mounted && cached != null) setState(() => _series = cached);
    final fresh = await CdiSource.instance().load(since);
    if (mounted) {
      setState(() {
        _series = fresh ?? _series;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final private = context.watch<AppProvider>().settings.hideBalance;
    final series = _series;
    final result = series == null
        ? null
        : compareWithCdi(widget.positions, series, DateTime.now());
    final Widget body;
    if (result == null) {
      body = Text(_loading
          ? 'Buscando o CDI no Banco Central…'
          : 'CDI indisponível agora. A comparação aparece quando houver conexão.');
    } else {
      final ahead = result.difference >= 0;
      final color =
          ahead ? NexoTones.income(context) : NexoTones.expense(context);
      body = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AnalysisMetrics(values: [
          ('Sua carteira hoje', _money(context, result.portfolio)),
          ('Os mesmos aportes no CDI', _money(context, result.cdi)),
        ]),
        const SizedBox(height: 12),
        if (private)
          const Text('Resultado oculto no modo privado.')
        else
          Row(children: [
            Icon(ahead ? Icons.trending_up : Icons.trending_down, color: color),
            const SizedBox(width: 8),
            Expanded(
                child: Text(
                    '${_money(context, result.difference.abs())} ${ahead ? 'acima' : 'abaixo'} do CDI',
                    style: TextStyle(
                        color: color,
                        fontWeight: FontWeight.w600,
                        fontSize: 16))),
          ]),
        const SizedBox(height: 8),
        Text(
            'Os mesmos aportes, vendas e proventos rendendo o CDI cheio desde ${ptDate(result.since)} (Banco Central, dados até ${ptDate(result.coveredUntil)}). Preço manual desatualizado distorce a comparação.'),
      ]);
    }
    return AnalysisCard(title: 'Comparado ao CDI', child: body);
  }
}

String _source(Investment i) => '${switch (i.priceSource) {
      'brapi' => 'brapi',
      'mercado' => i.foreign ? 'Cotação dos EUA' : 'Preço da corretora',
      'entrada' => 'Preço de entrada',
      'rendimento' => 'Rendimento calculado',
      _ => 'Preço manual'
    }} · ${ptDate(i.priceAt.toLocal())}${i.foreign ? ' · US\$ 1 = ${_rate(i.fxMicros)}' : ''}';

/// Ways to split the portfolio: what it is, where it is kept, in which
/// currency and in which country it trades.
const portfolioDimensions = ['Classe', 'Corretora', 'Moeda', 'País'];

String portfolioGroup(InvestmentPosition p, String dimension) =>
    switch (dimension) {
      'Corretora' => p.investment.institution.trim().isEmpty
          ? 'Sem corretora'
          : p.investment.institution.trim(),
      'Moeda' => p.investment.currency,
      'País' => p.investment.country,
      _ => p.investment.assetClass,
    };

/// Value in reais of each group, only positions worth something.
Map<String, int> portfolioGroups(
    List<InvestmentPosition> all, String dimension) {
  final out = <String, int>{};
  for (final p in all.where((p) => p.value > 0)) {
    out.update(portfolioGroup(p, dimension), (v) => v + p.value,
        ifAbsent: () => p.value);
  }
  return out;
}

/// A rate in reais per unit of foreign currency.
String _rate(int micros) =>
    'R\$ ${NumberFormat('0.0000', 'pt_BR').format(micros / fxScale)}';

/// Where the asset is kept and where it trades, for the card and the detail.
String _place(Investment i) => [
      i.assetClass,
      if (i.institution.isNotEmpty) i.institution,
      if (i.foreign) '${i.country} · ${i.currency}',
    ].join(' · ');

/// Price return on remaining cost, deliberately not time-weighted performance.
class _PositionChange extends StatelessWidget {
  final int change, cost;
  const _PositionChange({required this.change, required this.cost});

  @override
  Widget build(BuildContext context) {
    final private = context.watch<AppProvider>().settings.hideBalance;
    final color = private || change == 0
        ? Theme.of(context).colorScheme.onSurfaceVariant
        : change > 0
            ? NexoTones.income(context)
            : NexoTones.expense(context);
    final sign = change > 0
        ? '+'
        : change < 0
            ? '−'
            : '';
    final percent = cost > 0
        ? '$sign${NumberFormat('0.00', 'pt_BR').format(change.abs() * 100 / cost)}%'
        : 'Sem base percentual';
    return Semantics(
      label: 'Variação da posição',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .10),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Icon(
                  private || change == 0
                      ? Icons.horizontal_rule
                      : change > 0
                          ? Icons.trending_up
                          : Icons.trending_down,
                  size: 20,
                  color: color),
              Text(private ? '••••' : '$sign${_money(context, change.abs())}',
                  style: TextStyle(color: color, fontWeight: FontWeight.w600)),
              if (!private)
                Text(percent,
                    style:
                        TextStyle(color: color, fontWeight: FontWeight.w600)),
              Text(
                  private
                      ? 'Variação oculta'
                      : change > 0
                          ? 'Ganho na posição'
                          : change < 0
                              ? 'Perda na posição'
                              : 'Sem variação',
                  style: TextStyle(color: color, fontSize: 12)),
            ]),
      ),
    );
  }
}

class _PositionCard extends StatelessWidget {
  final InvestmentPosition position;
  final VoidCallback onTap;
  const _PositionCard({required this.position, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = position;
    final private = context.watch<AppProvider>().settings.hideBalance;
    final average = p.averageCost;
    final currency = p.investment.currency;
    final price = private
        ? '••••'
        : NumberFormat.currency(
                locale: 'pt_BR',
                symbol: currency == 'USD' ? 'US\$' : 'R\$',
                decimalDigits: p.investment.priceMicros % 10000 == 0 ? 2 : 6)
            .format(p.investment.priceMicros / investmentScale);
    return Card(
      key: ValueKey('investment-position-${p.investment.id}'),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    if (p.investment.ticker.isNotEmpty)
                      Text(p.investment.ticker,
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w600)),
                    Text(p.investment.name,
                        style: TextStyle(
                            fontWeight: p.investment.ticker.isEmpty
                                ? FontWeight.w600
                                : FontWeight.normal)),
                    Text(
                        '${_place(p.investment)} · ${p.quantity == 0 ? 'Posição encerrada' : private ? '••••' : '${_quantity(p.quantity)} unidades'}',
                        style: Theme.of(context).textTheme.bodySmall),
                  ])),
              const Icon(Icons.chevron_right),
            ]),
            const SizedBox(height: 12),
            if (p.investment.canQuote && !p.investment.foreign)
              InvestmentMarketInfo(
                  ticker: p.investment.ticker, priceAt: p.investment.priceAt),
            if (p.quantity > 0)
              _PositionChange(change: p.unrealized, cost: p.cost)
            else
              Text('Resultado das vendas: ${_money(context, p.realized)}'),
            const SizedBox(height: 12),
            AnalysisMetrics(values: [
              ('Valor atual', _money(context, p.value)),
              ('Custo da posição', _money(context, p.cost)),
              if (p.investment.foreign)
                ('Valor em dólar', _moneyIn(context, p.nativeValue, currency)),
              (
                'Preço médio',
                private
                    ? '••••'
                    : average == null
                        ? '—'
                        : _moneyIn(context, average, currency)
              ),
              ('Último preço', price),
            ]),
            const SizedBox(height: 8),
            Text(_source(p.investment),
                style: Theme.of(context).textTheme.bodySmall),
          ]),
        ),
      ),
    );
  }
}

class _Allocation extends StatelessWidget {
  final Map<String, int> groups;
  final ValueChanged<String> onClass;
  const _Allocation({required this.groups, required this.onClass});
  @override
  Widget build(BuildContext context) {
    final total = groups.values.fold(0, (a, b) => a + b);
    if (total == 0) return const Text('Sem posições com valor positivo.');
    final entries = groups.entries.toList();
    return Column(children: [
      SizedBox(
          height: 170,
          child: PieChart(PieChartData(
              centerSpaceRadius: 42,
              sections: [
                for (var i = 0; i < entries.length; i++)
                  PieChartSectionData(
                      value: entries[i].value.toDouble(),
                      color: NexoChart.slot(context, i),
                      radius: 34,
                      showTitle: false)
              ],
              pieTouchData: PieTouchData(touchCallback: (event, response) {
                final index =
                    response?.touchedSection?.touchedSectionIndex ?? -1;
                if (event is FlTapUpEvent &&
                    index >= 0 &&
                    index < entries.length) onClass(entries[index].key);
              })))),
      for (var i = 0; i < entries.length; i++)
        ListTile(
            dense: true,
            leading:
                Icon(Icons.circle, size: 14, color: NexoChart.slot(context, i)),
            title: Text(entries[i].key),
            subtitle: Text(
                '${(entries[i].value / total * 100).toStringAsFixed(1).replaceAll('.', ',')}% · ${_money(context, entries[i].value)}'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => onClass(entries[i].key)),
    ]);
  }
}

class _InvestmentDetail extends StatefulWidget {
  final String id;
  const _InvestmentDetail({required this.id});
  @override
  State<_InvestmentDetail> createState() => _InvestmentDetailState();
}

class _InvestmentDetailState extends State<_InvestmentDetail> {
  final repository = InvestmentRepository();
  late Future<List<InvestmentPosition>> data;
  @override
  void initState() {
    super.initState();
    data = repository.load();
    InvestmentRepository.revision.addListener(reload);
  }

  void reload() {
    if (mounted)
      setState(() {
        data = repository.load();
      });
  }

  @override
  void dispose() {
    InvestmentRepository.revision.removeListener(reload);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final private = context.watch<AppProvider>().settings.hideBalance;
    return Scaffold(
        appBar: AppBar(title: const Text('Detalhes do investimento')),
        body: FutureBuilder<List<InvestmentPosition>>(
            future: data,
            builder: (context, snapshot) {
              if (snapshot.hasError)
                return Center(
                    child: TextButton(
                        onPressed: reload,
                        child:
                            const Text('Falha ao carregar. Tentar novamente')));
              if (!snapshot.hasData)
                return const Center(child: CircularProgressIndicator());
              final p = snapshot.data!
                  .where((p) => p.investment.id == widget.id)
                  .firstOrNull;
              if (p == null)
                return const Center(
                    child: Text('Investimento não encontrado.'));
              return SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Center(
                      child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1000),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(p.investment.name,
                                    style: Theme.of(context)
                                        .textTheme
                                        .headlineSmall),
                                Text(
                                    '${_place(p.investment)}${p.investment.ticker.isEmpty ? '' : ' · ${p.investment.ticker}'}'),
                                const SizedBox(height: 16),
                                AnalysisMetrics(values: [
                                  (
                                    'Valor de referência',
                                    _money(context, p.value)
                                  ),
                                  ('Custo restante', _money(context, p.cost)),
                                  (
                                    'Quantidade',
                                    private ? '••••' : _quantity(p.quantity)
                                  ),
                                  (
                                    'Preço médio',
                                    private || p.averageCost == null
                                        ? (private ? '••••' : '—')
                                        : _moneyIn(context, p.averageCost!,
                                            p.investment.currency)
                                  )
                                ]),
                                const SizedBox(height: 12),
                                if (p.quantity > 0)
                                  _PositionChange(
                                      change: p.unrealized, cost: p.cost),
                                if (p.investment.foreign) ...[
                                  const SizedBox(height: 16),
                                  _ForeignBreakdown(position: p),
                                ],
                                if (p.investment.earns != null &&
                                    p.quantity > 0) ...[
                                  const SizedBox(height: 16),
                                  _YieldCard(
                                      key: ValueKey(
                                          '${p.investment.earns!.encode()}:${p.value}:${p.operations.length}'),
                                      position: p),
                                ],
                                const SizedBox(height: 12),
                                Text(_source(p.investment)),
                                if (p.investment.canQuote) ...[
                                  const SizedBox(height: 16),
                                  InvestmentPriceChart(
                                      ticker: p.investment.ticker,
                                      foreign: p.investment.foreign,
                                      averageCost: p.averageCost == null
                                          ? null
                                          : p.averageCost! / 100),
                                ],
                                if (p.investment.canQuote &&
                                    !p.investment.foreign)
                                  InvestmentMarketInfo(
                                      ticker: p.investment.ticker,
                                      priceAt: p.investment.priceAt,
                                      expanded: true),
                                if (DateTime.now()
                                        .difference(p.investment.priceAt) >
                                    const Duration(days: 2))
                                  const Text(
                                      'Preço antigo: atualize antes de usar este valor para uma decisão.'),
                                const SizedBox(height: 16),
                                Wrap(spacing: 12, runSpacing: 8, children: [
                                  FilledButton.icon(
                                      onPressed: () => showDialog<void>(
                                          context: context,
                                          builder: (_) =>
                                              _OperationDialog(position: p)),
                                      icon: const Icon(Icons.add),
                                      label: const Text('Registrar operação')),
                                  if (p.quantity > 0)
                                    OutlinedButton.icon(
                                        onPressed: () => showDialog<void>(
                                            context: context,
                                            builder: (_) =>
                                                _EventDialog(position: p)),
                                        icon: const Icon(Icons.call_split),
                                        label: const Text('Evento da empresa')),
                                  OutlinedButton.icon(
                                      onPressed: () => showDialog<void>(
                                          context: context,
                                          builder: (_) =>
                                              _PriceDialog(position: p)),
                                      icon: const Icon(Icons.edit_outlined),
                                      label: const Text('Informar preço')),
                                  OutlinedButton.icon(
                                      onPressed: () => showDialog<void>(
                                          context: context,
                                          builder: (_) => _EditAssetDialog(
                                              investment: p.investment)),
                                      icon: const Icon(Icons.badge_outlined),
                                      label: const Text('Editar dados')),
                                ]),
                                const SizedBox(height: 20),
                                if (p.quantity == 0)
                                  OutlinedButton.icon(
                                    icon: Icon(p.investment.archived
                                        ? Icons.unarchive_outlined
                                        : Icons.archive_outlined),
                                    label: Text(p.investment.archived
                                        ? 'Mostrar na carteira'
                                        : 'Retirar da carteira'),
                                    onPressed: () async {
                                      try {
                                        await repository.archive(
                                            p.investment.id,
                                            archived: !p.investment.archived);
                                        if (context.mounted) {
                                          Navigator.pop(context);
                                          _message(context,
                                              'Lista atualizada. Histórico e saldos preservados.');
                                        }
                                      } on FormatException catch (e) {
                                        if (context.mounted)
                                          _message(context, e.message);
                                      } catch (_) {
                                        if (context.mounted)
                                          _message(context,
                                              'Não foi possível atualizar a lista. Tente novamente.');
                                      }
                                    },
                                  ),
                                const Text(_trackingNotice),
                                const SizedBox(height: 24),
                                Text('Histórico',
                                    style:
                                        Theme.of(context).textTheme.titleLarge),
                                if (p.operations.isEmpty)
                                  const Text(
                                      'Sem operações. Registre uma compra para começar.'),
                                for (final op in p.operations.reversed)
                                  Card(
                                      child: ListTile(
                                          title: Text(op.label),
                                          subtitle: Text(op.isEvent
                                              ? '${ptDate(op.date.toLocal())} · ${op.kind == 'reverse_split' ? '−' : '+'}${private ? '••••' : _quantity(op.quantity)} un.${op.kind == 'bonus' ? ' · custo ${_moneyIn(context, op.cents, p.investment.currency)}' : ''}\nSem dinheiro em conta'
                                              : '${ptDate(op.date.toLocal())} · ${_moneyIn(context, op.cents, p.investment.currency)}${p.investment.foreign ? ' (${_money(context, op.mainCents)}${op.fxMicros == null ? '' : ' a ${_rate(op.fxMicros!)}'})' : ''}${op.kind == 'income' ? (op.taxCents > 0 ? ' · retido ${_moneyIn(context, op.taxCents, p.investment.currency)}' : '') : ' · ${private ? '••••' : _quantity(op.quantity)} un.'}\n${op.cashAccountId == null ? 'Sem movimentação em conta' : 'Conta: ${context.read<AppProvider>().accountById(op.cashAccountId!)?.name ?? 'Vinculada'}'}'),
                                          onTap: op.cashAccountId == null &&
                                                  op.cents > 0 &&
                                                  !op.isEvent
                                              ? () => showDialog<void>(
                                                  context: context,
                                                  builder: (_) =>
                                                      _LinkCashDialog(
                                                          operation: op,
                                                          currency: p.investment
                                                              .currency))
                                              : null,
                                          trailing: IconButton(
                                              tooltip: 'Excluir operação',
                                              icon: const Icon(
                                                  Icons.delete_outline),
                                              onPressed: () async {
                                                final confirmed = await showDialog<
                                                        bool>(
                                                    context: context,
                                                    builder: (ctx) =>
                                                        AlertDialog(
                                                            title: const Text(
                                                                'Excluir esta operação?'),
                                                            content: Text(
                                                                'A posição será recalculada. ${op.cashAccountId == null ? 'Não há conta vinculada.' : 'A movimentação será estornada na conta vinculada.'} A exclusão será bloqueada se deixar alguma venda sem quantidade.'),
                                                            actions: [
                                                              TextButton(
                                                                  onPressed: () =>
                                                                      Navigator.pop(
                                                                          ctx,
                                                                          false),
                                                                  child: const Text(
                                                                      'Cancelar')),
                                                              FilledButton(
                                                                  onPressed: () =>
                                                                      Navigator.pop(
                                                                          ctx,
                                                                          true),
                                                                  child: const Text(
                                                                      'Excluir'))
                                                            ]));
                                                if (confirmed != true) return;
                                                try {
                                                  await repository
                                                      .removeOperation(op.id);
                                                  if (context.mounted)
                                                    await context
                                                        .read<AppProvider>()
                                                        .refreshInvestmentCash();
                                                  if (context.mounted)
                                                    _message(context,
                                                        'Operação excluída; posição recalculada.');
                                                } on FormatException catch (e) {
                                                  if (context.mounted)
                                                    _message(
                                                        context, e.message);
                                                } catch (_) {
                                                  if (context.mounted)
                                                    _message(context,
                                                        'Não foi possível excluir. Tente novamente.');
                                                }
                                              }))),
                              ]))));
            }));
  }
}

/// A dollar position in reais: what the stock did and what the rate did,
/// which add up to the change shown above.
class _ForeignBreakdown extends StatelessWidget {
  final InvestmentPosition position;
  const _ForeignBreakdown({required this.position});
  @override
  Widget build(BuildContext context) {
    final p = position;
    final c = p.investment.currency;
    return AnalysisCard(
        title: 'Em dólar e em reais',
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          AnalysisMetrics(values: [
            ('Valor em dólar', _moneyIn(context, p.nativeValue, c)),
            ('Custo em dólar', _moneyIn(context, p.nativeCost, c)),
            (
              'Câmbio médio pago',
              p.averageFx == null ? '—' : _rate(p.averageFx!)
            ),
            ('Câmbio de hoje', _rate(p.investment.fxMicros)),
          ]),
          const SizedBox(height: 12),
          AnalysisMetrics(values: [
            ('Efeito do preço', _money(context, p.priceEffect)),
            ('Efeito do câmbio', _money(context, p.fxEffect)),
            if (p.nativeIncome > 0)
              ('Proventos', _moneyIn(context, p.nativeIncome, c)),
            if (p.nativeTax > 0)
              ('Imposto retido', _moneyIn(context, p.nativeTax, c)),
          ]),
          const SizedBox(height: 8),
          const Text(
              'Efeito do preço: quanto a ação andou, convertido pelo câmbio de hoje. Efeito do câmbio: quanto o dólar andou sobre o que você pagou. Somados, dão a variação acima. Sem apuração de imposto.'),
        ]));
  }
}

/// A fixed income asset today: gross, what taking it out now would cost in
/// tax, what would reach the account and what a business day brings.
class _YieldCard extends StatefulWidget {
  const _YieldCard({super.key, required this.position});
  final InvestmentPosition position;
  @override
  State<_YieldCard> createState() => _YieldCardState();
}

class _YieldCardState extends State<_YieldCard> {
  late final Future<FixedIncomeValue?> _value =
      FixedIncomeRefresh.valueOf(widget.position);
  @override
  Widget build(BuildContext context) {
    final y = widget.position.investment.earns!;
    return AnalysisCard(
        title: 'Rende ${y.label}',
        child: FutureBuilder<FixedIncomeValue?>(
            future: _value,
            builder: (context, snapshot) {
              final v = snapshot.data;
              if (v == null) {
                return Text(snapshot.connectionState == ConnectionState.done
                    ? 'Sem a taxa do Banco Central agora. O último valor continua valendo.'
                    : 'Calculando com a taxa do Banco Central…');
              }
              return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AnalysisMetrics(values: [
                      ('Rende por dia útil', _money(context, v.perDay)),
                      ('Bruto hoje', _money(context, v.gross)),
                      (
                        y.taxFree
                            ? 'Imposto de renda (isento)'
                            : 'Imposto de renda',
                        _money(context, v.incomeTax)
                      ),
                      if (v.iof > 0)
                        ('IOF (até 30 dias)', _money(context, v.iof)),
                      ('Líquido se resgatar hoje', _money(context, v.net)),
                    ]),
                    const SizedBox(height: 8),
                    Text([
                      'Estimativa com taxas publicadas até ${ptDate(v.until)}; o banco pode arredondar diferente.',
                      if (y.maturity != null)
                        'Vence em ${ptDate(y.maturity!)}.',
                      if (!y.dailyLiquidity) 'Só resgata no vencimento.',
                    ].join(' ')),
                  ]);
            }));
  }
}

/// The fields of how a fixed income asset earns, in the new asset form and in
/// "Editar dados".
class _YieldDraft {
  _YieldDraft([FixedYield? y])
      : index = y?.index,
        rate = TextEditingController(
            text: y == null
                ? ''
                : '${y.rate}'
                    .replaceAll(RegExp(r'\.0$'), '')
                    .replaceAll('.', ',')),
        maturity = y?.maturity,
        tax = y == null
            ? 'table'
            : y.taxFree
                ? 'free'
                : y.taxPercent == null
                    ? 'table'
                    : 'single',
        taxPercent = y?.taxPercent ?? 5,
        dailyLiquidity = y?.dailyLiquidity ?? true;
  String? index;
  final TextEditingController rate;
  DateTime? maturity;

  /// 'table' (by age), 'free' or 'single' ([taxPercent]).
  String tax;
  final double taxPercent;
  bool dailyLiquidity;

  /// Null without an index; throws when the rate does not make sense.
  FixedYield? build() {
    if (index == null) return null;
    final y = FixedYield(
        index: index!,
        rate: double.tryParse(rate.text.trim().replaceAll(',', '.')) ?? 0,
        maturity: maturity,
        taxFree: tax == 'free',
        taxPercent: tax == 'single' ? taxPercent : null,
        dailyLiquidity: dailyLiquidity);
    y.validate();
    return y;
  }
}

class _YieldFields extends StatelessWidget {
  const _YieldFields({required this.draft, required this.onChanged});
  final _YieldDraft draft;
  final VoidCallback onChanged;
  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DropdownButtonFormField<String?>(
            initialValue: draft.index,
            isExpanded: true,
            decoration: const InputDecoration(
                labelText: 'Como rende',
                helperText: 'O Nexo calcula o valor todo dia.'),
            items: [
              const DropdownMenuItem(
                  value: null, child: Text('Eu informo o valor')),
              for (final e in FixedYield.indexes.entries)
                DropdownMenuItem(value: e.key, child: Text(e.value)),
            ],
            onChanged: (v) {
              draft.index = v;
              if (v != null && v != 'pre' && draft.rate.text.isEmpty) {
                draft.rate.text = '100';
              }
              onChanged();
            }),
        if (draft.index != null) ...[
          TextField(
              controller: draft.rate,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                  labelText: FixedYield.indexes[draft.index],
                  helperText: draft.index == 'pre' ? 'Ex.: 13,5' : 'Ex.: 102')),
          DropdownButtonFormField<String>(
              initialValue: draft.tax,
              isExpanded: true,
              decoration: InputDecoration(
                  labelText: 'Imposto de renda',
                  helperMaxLines: 3,
                  helperText: draft.tax == 'single'
                      ? 'Para LCI, LCA, CRI e CRA emitidas a partir de 2027 (Lei 15.588/2026). As emitidas até 31/12/2026 seguem isentas.'
                      : null),
              items: [
                const DropdownMenuItem(
                    value: 'table', child: Text('Pelo prazo: 22,5% a 15%')),
                const DropdownMenuItem(
                    value: 'free', child: Text('Isento (LCI, LCA, CRI, CRA)')),
                DropdownMenuItem(
                    value: 'single',
                    child: Text(
                        'Único de ${'${draft.taxPercent}'.replaceAll(RegExp(r'\.0$'), '').replaceAll('.', ',')}%')),
              ],
              onChanged: (v) {
                draft.tax = v!;
                onChanged();
              }),
          SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Posso resgatar a qualquer dia'),
              value: draft.dailyLiquidity,
              onChanged: (v) {
                draft.dailyLiquidity = v;
                onChanged();
              }),
          ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Vencimento (opcional)'),
              subtitle: Text(draft.maturity == null
                  ? 'Sem vencimento'
                  : ptDate(draft.maturity!)),
              trailing: draft.maturity == null
                  ? const Icon(Icons.event_outlined)
                  : IconButton(
                      tooltip: 'Tirar o vencimento',
                      onPressed: () {
                        draft.maturity = null;
                        onChanged();
                      },
                      icon: const Icon(Icons.close)),
              onTap: () async {
                final now = DateTime.now();
                final picked = await showDatePicker(
                    context: context,
                    initialDate: draft.maturity ?? now,
                    firstDate: DateTime(now.year - 10),
                    lastDate: DateTime(now.year + 40));
                if (picked == null) return;
                draft.maturity = picked;
                onChanged();
              }),
        ],
      ]);
}

void _message(BuildContext context, String message) =>
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));

/// The form of an operation filled in with what the broker reported. The
/// person checks it and picks the account. True when it was saved.
Future<bool> registerBankTrade(BuildContext context, BankTrade trade) async =>
    await showDialog<bool>(
        context: context,
        builder: (_) =>
            _OperationDialog(position: trade.investment, trade: trade)) ==
    true;

class _OperationDialog extends StatefulWidget {
  final InvestmentPosition? position;
  final BankTrade? trade;
  const _OperationDialog({this.position, this.trade});
  @override
  State<_OperationDialog> createState() => _OperationDialogState();
}

class _OperationDialogState extends State<_OperationDialog> {
  final name = TextEditingController(),
      ticker = TextEditingController(),
      institution = TextEditingController(),
      quantity = TextEditingController(),
      amount = TextEditingController(),
      fx = TextEditingController(),
      tax = TextEditingController();
  final id = const Uuid().v4(), assetId = const Uuid().v4();
  String assetClass = 'Ações', kind = 'buy', currency = 'BRL';
  String? cashAccount;
  DateTime date = DateTime.now();
  String? error;
  bool busy = false;
  final earns = _YieldDraft();

  /// Earns by itself: the units follow from the amount.
  bool get yields => widget.position == null
      ? assetClass == 'Renda fixa' && !foreign && earns.index != null
      : widget.position!.investment.earns != null;
  bool get foreign => currency != 'BRL';
  String get symbol => currency == 'USD' ? 'US\$' : 'R\$';
  @override
  void initState() {
    super.initState();
    if (widget.position != null) kind = 'buy';
    currency = widget.position?.investment.currency ?? 'BRL';
    if (foreign) _suggestFx();
    final t = widget.trade;
    if (t == null) return;
    kind = t.kind;
    date = t.day;
    amount.text = (t.netCents / 100).toStringAsFixed(2).replaceAll('.', ',');
    // The units of what earns by itself are the Nexo's own.
    if (t.quantity > 0 && t.kind != 'income' && !yields) {
      quantity.text = BankTrade.units(t.quantity);
    }
  }

  /// Today's rate as a starting point; the broker's note has the real one.
  void _suggestFx() {
    final micros = context.read<AppProvider>().fxMicros(currency);
    fx.text = micros == null
        ? ''
        : NumberFormat('0.0000', 'pt_BR').format(micros / fxScale);
  }

  @override
  void dispose() {
    for (final c in [
      name,
      ticker,
      institution,
      quantity,
      amount,
      fx,
      tax,
      earns.rate
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> save() async {
    if (busy) return;
    if (kind != 'opening' && cashAccount == null) {
      setState(() => error =
          'Escolha a conta movimentada ou informe que o valor já foi registrado.');
      return;
    }
    final value = parseMoney(amount.text);
    FixedYield? yieldOf;
    int? units;
    try {
      if (widget.position == null && yields) yieldOf = earns.build();
      units = kind == 'income'
          ? 0
          : !yields || quantity.text.trim().isNotEmpty
              ? parseInvestmentQuantity(quantity.text)
              : value == null || value <= 0
                  ? null
                  : widget.position == null
                      ? (value * 100).round() * 10000
                      : await InvestmentRepository().unitsFor(
                          widget.position!.investment.id,
                          kind,
                          (value * 100).round(),
                          date);
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
      return;
    }
    if (!mounted) return;
    final rate = foreign ? parseRate(fx.text) : 1.0;
    final withheld = foreign && kind == 'income' && tax.text.trim().isNotEmpty
        ? parseMoney(tax.text)
        : 0.0;
    if (rate == null || rate <= 0 || rate > 1000) {
      setState(() => error =
          'Informe o câmbio do dia em reais por dólar, como na nota da corretora.');
      return;
    }
    if (withheld == null || withheld < 0) {
      setState(
          () => error = 'Imposto retido inválido. Use vírgula para decimais.');
      return;
    }
    if (units == null ||
        value == null ||
        value < 0 ||
        (widget.position == null && name.text.trim().isEmpty)) {
      setState(() => error =
          'Preencha nome, quantidade válida e valor total. Use vírgula para decimais.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final op = InvestmentOperation(
          id: id,
          investmentId: widget.position?.investment.id ?? assetId,
          kind: kind,
          quantity: units,
          cents: (value * 100).round(),
          date: date,
          createdAt: DateTime.now(),
          cashAccountId: kind == 'opening' || (cashAccount ?? '').isEmpty
              ? null
              : cashAccount,
          brlCents: foreign ? (value * 100 * rate).round() : null,
          taxCents: (withheld * 100).round());
      final repository = InvestmentRepository();
      if (widget.position == null) {
        await repository.create(
            Investment(
                id: assetId,
                name: name.text.trim(),
                assetClass: assetClass,
                ticker: normalizeTicker(ticker.text, currency: currency),
                institution: institution.text.trim(),
                priceMicros: roundedRatio(op.cents, 10000000000, units),
                priceAt: date,
                priceSource: 'entrada',
                currency: currency,
                fxMicros: foreign ? (rate * fxScale).round() : fxScale,
                earns: yieldOf),
            op);
      } else {
        await repository.record(op);
      }
      if (yields) {
        try {
          await FixedIncomeRefresh.run(repository: repository);
        } catch (_) {
          // Saved; the value follows when the rate can be read.
        }
      }
      if (mounted) await context.read<AppProvider>().refreshInvestmentCash();
      if (mounted) {
        Navigator.pop(context, true);
        _message(
            context,
            op.cashAccountId == null
                ? 'Operação registrada sem movimentar conta.'
                : 'Carteira e saldo da conta atualizados.');
      }
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted)
        setState(() => error =
            'Não foi possível salvar. Seus dados anteriores foram preservados.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// The total in reais the rate gives, so a typo in the rate shows up.
  String _brlLine() {
    final value = parseMoney(amount.text), rate = parseRate(fx.text);
    if (value == null || rate == null || value <= 0 || rate <= 0) {
      return 'Da nota da corretora ou do câmbio que você fez.';
    }
    return 'Em reais: ${formatAmount(value * rate, 'BRL')}. Fica guardado para separar o efeito do câmbio.';
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
          title: Text(widget.position == null
              ? 'Adicionar investimento'
              : widget.trade == null
                  ? 'Registrar operação'
                  : widget.position!.investment.name),
          content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                    if (widget.position == null) ...[
                      TextField(
                          controller: name,
                          maxLength: 120,
                          decoration: const InputDecoration(
                              labelText: 'Nome do investimento'),
                          textInputAction: TextInputAction.next),
                      DropdownButtonFormField<String>(
                          initialValue: assetClass,
                          isExpanded: true,
                          decoration:
                              const InputDecoration(labelText: 'Classe'),
                          items: [
                            for (final c in investmentClasses)
                              DropdownMenuItem(value: c, child: Text(c))
                          ],
                          onChanged: (v) => setState(() => assetClass = v!)),
                      const SizedBox(height: 12),
                      SegmentedButton<String>(
                          segments: const [
                            ButtonSegment(
                                value: 'BRL', label: Text('Reais · Brasil')),
                            ButtonSegment(
                                value: 'USD', label: Text('Dólar · EUA')),
                          ],
                          selected: {
                            currency
                          },
                          onSelectionChanged: busy
                              ? null
                              : (v) => setState(() {
                                    currency = v.single;
                                    cashAccount = null;
                                    if (foreign) _suggestFx();
                                  })),
                      const SizedBox(height: 8),
                      if (assetClass == 'Renda fixa' && !foreign)
                        _YieldFields(
                            draft: earns, onChanged: () => setState(() {})),
                      TextField(
                          controller: ticker,
                          maxLength: 12,
                          textCapitalization: TextCapitalization.characters,
                          decoration: InputDecoration(
                              labelText: 'Ticker (opcional)',
                              helperText: foreign
                                  ? 'Ex.: NVDA. Cotação pelo servidor do Nexo, com atraso.'
                                  : 'Ex.: PETR4 (BBAS3F vira BBAS3). Online: ações, FIIs e ETFs, conforme cobertura.')),
                      TextField(
                          controller: institution,
                          maxLength: 120,
                          decoration: InputDecoration(
                              labelText: 'Corretora ou instituição (opcional)',
                              helperText: foreign
                                  ? 'Onde a ação fica guardada, como Inter Global.'
                                  : 'Onde fica guardado, como Rico.')),
                    ],
                    DropdownButtonFormField<String>(
                        initialValue: kind,
                        isExpanded: true,
                        decoration:
                            const InputDecoration(labelText: 'Operação'),
                        items: [
                          if (widget.position == null)
                            const DropdownMenuItem(
                                value: 'opening',
                                child: Text('Posição que já possuo')),
                          const DropdownMenuItem(
                              value: 'buy', child: Text('Compra / aporte')),
                          if (widget.position != null) ...[
                            const DropdownMenuItem(
                                value: 'sell', child: Text('Venda / resgate')),
                            const DropdownMenuItem(
                                value: 'income',
                                child: Text('Provento recebido'))
                          ]
                        ],
                        onChanged: (v) => setState(() {
                              kind = v!;
                              if (kind == 'opening') cashAccount = null;
                            })),
                    if (kind != 'income')
                      TextField(
                          controller: quantity,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: InputDecoration(
                              labelText: yields
                                  ? 'Quantidade (opcional)'
                                  : 'Quantidade',
                              helperText: yields
                                  ? 'Deixe em branco: o Nexo calcula pelo valor.'
                                  : 'Até 6 casas decimais. Sem separador de milhar.')),
                    TextField(
                        controller: amount,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: InputDecoration(
                            labelText: kind == 'opening'
                                ? 'Custo total de aquisição ($symbol)'
                                : kind == 'income'
                                    ? 'Valor que chegou ($symbol)'
                                    : 'Valor total da operação ($symbol)',
                            helperText: kind == 'sell'
                                ? 'Valor líquido recebido, após taxas.'
                                : kind == 'income'
                                    ? 'Líquido, depois do imposto retido.'
                                    : 'Na compra, inclua as taxas no custo.'),
                        onChanged: (_) => setState(() {})),
                    if (foreign) ...[
                      TextField(
                          controller: fx,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: InputDecoration(
                              labelText: 'Câmbio do dia (R\$ por US\$)',
                              helperText: _brlLine()),
                          onChanged: (_) => setState(() {})),
                      if (kind == 'income')
                        TextField(
                            controller: tax,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            decoration: const InputDecoration(
                                labelText:
                                    'Imposto retido na fonte (US\$, opcional)',
                                helperText:
                                    'Só registro: fica guardado para a declaração, não muda o saldo.')),
                    ],
                    TextButton.icon(
                        onPressed: () async {
                          final picked = await showDatePicker(
                              context: context,
                              initialDate: date,
                              firstDate: DateTime(1970),
                              lastDate: DateTime.now());
                          if (picked != null && mounted)
                            setState(() => date = picked);
                        },
                        icon: const Icon(Icons.calendar_today_outlined),
                        label: Text(ptDate(date))),
                    if (assetClass == 'Renda fixa' && widget.position == null)
                      const Text(
                          'Você pode representar um título como 1 unidade e atualizar seu valor manualmente pelo extrato. Não estimamos juros futuros.'),
                    const SizedBox(height: 8),
                    if (kind != 'opening') ...[
                      DropdownButtonFormField<String>(
                        key: const ValueKey('investment-cash-account'),
                        initialValue: cashAccount,
                        isExpanded: true,
                        decoration: InputDecoration(
                            labelText: kind == 'buy'
                                ? 'De qual conta saiu?'
                                : 'Em qual conta entrou?'),
                        items: [
                          const DropdownMenuItem(
                              value: '',
                              child:
                                  Text('Não movimentar conta (já registrado)')),
                          for (final a in context
                              .read<AppProvider>()
                              .cashAccounts
                              .where((a) => a.currency == currency))
                            DropdownMenuItem(
                                value: a.id,
                                child: Text(a.name,
                                    overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: busy
                            ? null
                            : (v) => setState(() => cashAccount = v ?? ''),
                      ),
                      const SizedBox(height: 8),
                      Text(cashAccount == null
                          ? 'Escolha uma conta para atualizar seu saldo disponível junto com o investimento.'
                          : cashAccount!.isEmpty
                              ? 'Nenhum saldo será alterado. Se este dinheiro ainda está no saldo do Nexo, escolha a conta acima.'
                              : kind == 'buy'
                                  ? 'O total será descontado do saldo disponível. Aporte não entra nos gastos de consumo.'
                                  : kind == 'sell'
                                      ? 'O total será acrescentado ao saldo disponível. Resgate não entra como nova receita de trabalho.'
                                      : 'O valor será acrescentado ao saldo e registrado como receita de provento.'),
                      if (foreign)
                        const Text(
                            'Aparecem só contas em dólar. Para levar reais até lá, faça antes um câmbio em Transferir.'),
                    ] else
                      const Text(
                          'Posição antiga: informa apenas o que você já possui, sem descontar dinheiro novamente.'),
                    if (error != null)
                      Text(error!,
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error)),
                  ]))),
          actions: [
            TextButton(
                onPressed: busy ? null : () => Navigator.pop(context),
                child: const Text('Cancelar')),
            FilledButton(
                onPressed: busy ? null : save,
                child: Text(busy ? 'Salvando…' : 'Salvar'))
          ]);
}

/// Desdobramento, grupamento or bonificação: the quantity changes on the
/// event's day and no account moves. The units come from what was held on
/// that day, so an event registered late still lands right.
class _EventDialog extends StatefulWidget {
  final InvestmentPosition position;
  const _EventDialog({required this.position});
  @override
  State<_EventDialog> createState() => _EventDialogState();
}

class _EventDialogState extends State<_EventDialog> {
  final from = TextEditingController(text: '1'),
      to = TextEditingController(text: '2'),
      percent = TextEditingController(),
      unitCost = TextEditingController();
  final id = const Uuid().v4();
  String kind = 'split';
  DateTime date = DateTime.now();
  String? error;
  bool busy = false;

  @override
  void dispose() {
    for (final c in [from, to, percent, unitCost]) {
      c.dispose();
    }
    super.dispose();
  }

  Investment get asset => widget.position.investment;

  /// The operation the form describes, or the reason it cannot be one.
  (InvestmentOperation?, String?) _draft() {
    try {
      int a, b, unitCents = 0;
      if (kind == 'bonus') {
        final p = double.tryParse(percent.text.trim().replaceAll(',', '.'));
        final cost = parseMoney(unitCost.text);
        if (p == null || p <= 0 || p > 1000) {
          return (null, 'Informe o percentual, como 10 para 10%.');
        }
        if (cost == null || cost < 0) {
          return (null, 'Informe o custo por ação nova do fato relevante.');
        }
        (a, b) = bonusRatio(p);
        unitCents = (cost * 100).round();
      } else {
        final x = int.tryParse(from.text.trim()),
            y = int.tryParse(to.text.trim());
        if (x == null || y == null || x < 1 || y < 1 || x > 1000 || y > 1000) {
          return (null, 'Use números inteiros, como 1 para 2.');
        }
        (a, b) = (x, y);
      }
      return (
        widget.position.event(
            id: id,
            kind: kind,
            day: date,
            from: a,
            to: b,
            unitCostCents: unitCents),
        null
      );
    } on FormatException catch (e) {
      return (null, e.message);
    }
  }

  Future<void> save() async {
    if (busy) return;
    final (op, problem) = _draft();
    if (op == null) {
      setState(() => error = problem);
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await InvestmentRepository().record(op);
      if (mounted) {
        Navigator.pop(context);
        _message(context, 'Evento registrado. Nenhuma conta mudou.');
      }
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => error =
            'Não foi possível salvar. Seus dados anteriores foram preservados.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String _preview() {
    final (op, problem) = _draft();
    if (op == null) return problem ?? '';
    final before = widget.position.heldOn(date);
    final after = op.kind == 'reverse_split'
        ? before - op.quantity
        : before + op.quantity;
    final fraction = after % investmentScale;
    return [
      'Nessa data: ${_quantity(before)} un. Depois: ${_quantity(after)} un.',
      op.kind == 'bonus'
          ? 'O custo sobe ${_moneyIn(context, op.cents, asset.currency)}; não conta como aporte.'
          : 'O custo total não muda; o preço médio se ajusta.',
      if (op.kind == 'reverse_split' && fraction != 0)
        'A fração de ${_quantity(fraction)} un. é leiloada pela B3 e paga em dinheiro: registre como venda quando o valor cair.',
      'Conta quem tinha o ativo no fim da data com. Nenhuma conta é movimentada.',
    ].join('\n');
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
          title: const Text('Evento da empresa'),
          content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final (k, label) in [
                        ('split', 'Desdobramento'),
                        ('reverse_split', 'Grupamento'),
                        if (!asset.foreign) ('bonus', 'Bonificação'),
                      ])
                        ChoiceChip(
                            label: Text(label),
                            selected: kind == k,
                            onSelected: busy
                                ? null
                                : (_) => setState(() {
                                      kind = k;
                                      error = null;
                                      if (k == 'split') {
                                        from.text = '1';
                                        to.text = '2';
                                      } else if (k == 'reverse_split') {
                                        from.text = '10';
                                        to.text = '1';
                                      }
                                    })),
                    ]),
                    const SizedBox(height: 12),
                    if (kind == 'bonus') ...[
                      TextField(
                          key: const ValueKey('event-percent'),
                          controller: percent,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                              labelText: 'Bonificação (%)',
                              helperText:
                                  '10 quer dizer 1 ação nova a cada 10.')),
                      TextField(
                          key: const ValueKey('event-unit-cost'),
                          controller: unitCost,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                              labelText: 'Custo por ação nova (R\$)',
                              helperText:
                                  'O valor do fato relevante; entra no custo para o imposto.')),
                    ] else
                      Row(children: [
                        Expanded(
                            child: TextField(
                                key: const ValueKey('event-from'),
                                controller: from,
                                keyboardType: TextInputType.number,
                                onChanged: (_) => setState(() {}),
                                decoration:
                                    const InputDecoration(labelText: 'De'))),
                        const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 12),
                            child: Text('para')),
                        Expanded(
                            child: TextField(
                                key: const ValueKey('event-to'),
                                controller: to,
                                keyboardType: TextInputType.number,
                                onChanged: (_) => setState(() {}),
                                decoration:
                                    const InputDecoration(labelText: 'Para'))),
                      ]),
                    TextButton.icon(
                        onPressed: busy
                            ? null
                            : () async {
                                final picked = await showDatePicker(
                                    context: context,
                                    initialDate: date,
                                    firstDate: DateTime(1970),
                                    lastDate: DateTime.now());
                                if (picked != null && mounted) {
                                  setState(() => date = picked);
                                }
                              },
                        icon: const Icon(Icons.calendar_today_outlined),
                        label: Text('Data com: ${ptDate(date)}')),
                    Text(_preview()),
                    if (error != null)
                      Text(error!,
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error)),
                  ]))),
          actions: [
            TextButton(
                onPressed: busy ? null : () => Navigator.pop(context),
                child: const Text('Cancelar')),
            FilledButton(
                onPressed: busy ? null : save,
                child: Text(busy ? 'Salvando…' : 'Registrar'))
          ]);
}

class _LinkCashDialog extends StatefulWidget {
  final InvestmentOperation operation;
  final String currency;
  const _LinkCashDialog({required this.operation, this.currency = 'BRL'});
  @override
  State<_LinkCashDialog> createState() => _LinkCashDialogState();
}

class _LinkCashDialogState extends State<_LinkCashDialog> {
  String? account;
  bool confirmed = false, busy = false;
  String? error;
  @override
  Widget build(BuildContext context) {
    final op = widget.operation;
    final debit = InvestmentRepository.cashDebit(op);
    return AlertDialog(
      title: const Text('Vincular movimentação à conta'),
      content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                Text(
                    '${debit ? 'Saída' : 'Entrada'} de ${_money(context, op.cents)} na data ${ptDate(op.date.toLocal())}.'),
                const SizedBox(height: 12),
                const Text(
                    'Isso muda o saldo atual do Nexo. Se você já registrou a saída ou entrada, ou ajustou o saldo da conta depois, cancele para não contar duas vezes.'),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: account,
                  isExpanded: true,
                  decoration:
                      const InputDecoration(labelText: 'Conta movimentada'),
                  items: [
                    for (final a in context
                        .read<AppProvider>()
                        .cashAccounts
                        .where((a) => a.currency == widget.currency))
                      DropdownMenuItem(value: a.id, child: Text(a.name))
                  ],
                  onChanged: busy ? null : (v) => setState(() => account = v),
                ),
                CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                        'Esta movimentação ainda não está refletida no saldo do Nexo.'),
                    value: confirmed,
                    onChanged: busy
                        ? null
                        : (v) => setState(() => confirmed = v ?? false)),
                if (error != null)
                  Text(error!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
              ]))),
      actions: [
        TextButton(
            onPressed: busy ? null : () => Navigator.pop(context),
            child: const Text('Cancelar')),
        FilledButton(
            onPressed: busy || !confirmed || account == null
                ? null
                : () async {
                    setState(() => busy = true);
                    try {
                      await InvestmentRepository().linkCash(op.id, account!);
                      if (context.mounted)
                        await context
                            .read<AppProvider>()
                            .refreshInvestmentCash();
                      if (context.mounted) {
                        Navigator.pop(context);
                        _message(context,
                            'Movimentação vinculada. Saldo atualizado.');
                      }
                    } on FormatException catch (e) {
                      if (mounted) setState(() => error = e.message);
                    } catch (_) {
                      if (mounted)
                        setState(() => error =
                            'Não foi possível vincular. Nenhum saldo foi alterado.');
                    } finally {
                      if (mounted) setState(() => busy = false);
                    }
                  },
            child: Text(busy ? 'Salvando…' : 'Confirmar movimentação')),
      ],
    );
  }
}

class _PriceDialog extends StatefulWidget {
  final InvestmentPosition position;
  const _PriceDialog({required this.position});
  @override
  State<_PriceDialog> createState() => _PriceDialogState();
}

class _PriceDialogState extends State<_PriceDialog> {
  final price = TextEditingController();
  bool busy = false;
  String? error;
  @override
  void dispose() {
    price.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
          title: const Text('Preço unitário de hoje'),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                  controller: price,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                      labelText:
                          'Preço por unidade (${widget.position.investment.foreign ? 'US\$' : 'R\$'})',
                      errorText: error)),
              const SizedBox(height: 12),
              const Text(
                  'Atualiza somente a avaliação da posição. Não gera rendimento recebido nem altera o custo de aquisição.')
            ]),
          ),
          actions: [
            TextButton(
                onPressed: busy ? null : () => Navigator.pop(context),
                child: const Text('Cancelar')),
            FilledButton(
                onPressed: busy
                    ? null
                    : () async {
                        // A quote has more than two decimal places.
                        final value = parseRate(price.text);
                        if (value == null || value < 0) {
                          setState(() => error = 'Informe um preço válido.');
                          return;
                        }
                        setState(() => busy = true);
                        try {
                          await InvestmentRepository().price(
                              widget.position.investment.id,
                              (value * investmentScale).round(),
                              DateTime.now(),
                              'manual',
                              fxMicros: context.read<AppProvider>().fxMicros(
                                  widget.position.investment.currency));
                          if (context.mounted) Navigator.pop(context);
                        } catch (_) {
                          if (mounted)
                            setState(() =>
                                error = 'Não foi possível salvar o preço.');
                        } finally {
                          if (mounted) setState(() => busy = false);
                        }
                      },
                child: const Text('Salvar preço'))
          ]);
}

class _QuoteSettingsDialog extends StatefulWidget {
  const _QuoteSettingsDialog();
  @override
  State<_QuoteSettingsDialog> createState() => _QuoteSettingsDialogState();
}

class _QuoteSettingsDialogState extends State<_QuoteSettingsDialog> {
  final token = TextEditingController();
  bool enabled = false, busy = true;
  String? error;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final on = await InvestmentQuoteSettings.enabled();
      final key = await InvestmentQuoteSettings.token();
      if (mounted)
        setState(() {
          enabled = on;
          token.text = key ?? '';
          busy = false;
        });
    } catch (_) {
      if (mounted)
        setState(() => error =
            'Não foi possível acessar o armazenamento seguro. Feche e tente novamente.');
    }
  }

  @override
  void dispose() {
    token.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
          title: const Text('Cotações opcionais'),
          content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Text(
                    'A brapi recebe somente os códigos consultados e os dados técnicos da conexão, como IP. Quantidades, valores aplicados e histórico não são enviados. Sem vínculo com sua corretora.'),
                SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Consultar ao abrir a carteira'),
                    subtitle: const Text(
                        'No máximo a cada 15 minutos. Sem atualização em segundo plano.'),
                    value: enabled,
                    onChanged:
                        busy ? null : (v) => setState(() => enabled = v)),
                TextField(
                    controller: token,
                    enabled: !busy,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                        labelText: 'Chave pessoal brapi (opcional)',
                        helperText:
                            'Guardada no armazenamento seguro; fora do backup.')),
                const SizedBox(height: 12),
                const Text(
                    'Sem chave: PETR4, VALE3, ITUB4 e MGLU3 para teste. Ações, FIIs e ETFs dependem da cobertura do seu plano. Logos são carregados do servidor de imagens da brapi, sem sua chave. Renda fixa e cripto usam preço manual. Não é cotação em tempo real.'),
                if (error != null)
                  Text(error!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
              ]))),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancelar')),
            FilledButton(
                onPressed: busy
                    ? null
                    : () async {
                        setState(() => busy = true);
                        try {
                          await InvestmentQuoteSettings.configure(
                              enabled: enabled, token: token.text);
                          if (context.mounted) Navigator.pop(context);
                        } catch (_) {
                          if (mounted)
                            setState(() => error =
                                'Falha ao salvar a configuração segura.');
                        } finally {
                          if (mounted) setState(() => busy = false);
                        }
                      },
                child: const Text('Salvar'))
          ]);
}

/// Name, code and broker of an asset. Nothing about money changes here.
class _EditAssetDialog extends StatefulWidget {
  const _EditAssetDialog({required this.investment});
  final Investment investment;
  @override
  State<_EditAssetDialog> createState() => _EditAssetDialogState();
}

class _EditAssetDialogState extends State<_EditAssetDialog> {
  late final _name = TextEditingController(text: widget.investment.name);
  late final _ticker = TextEditingController(text: widget.investment.ticker);
  late final _broker =
      TextEditingController(text: widget.investment.institution);
  late final _earns = _YieldDraft(widget.investment.earns);
  late String? _goal = context
      .read<AppProvider>()
      .settings
      .goalInvestments[widget.investment.id] as String?;
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _ticker.dispose();
    _broker.dispose();
    _earns.rate.dispose();
    super.dispose();
  }

  List<SavingsGoal> get _goals => context
      .read<AppProvider>()
      .savingsGoals
      .where((g) => !g.isCompleted || g.id == _goal)
      .toList();

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final earns = _earns.build();
      await InvestmentRepository().edit(widget.investment.id,
          name: _name.text,
          ticker: _ticker.text,
          institution: _broker.text,
          earns: earns,
          clearEarns: earns == null && widget.investment.earns != null);
      if (!mounted) return;
      final app = context.read<AppProvider>();
      final links = {...app.settings.goalInvestments};
      if (links[widget.investment.id] != _goal) {
        _goal == null
            ? links.remove(widget.investment.id)
            : links[widget.investment.id] = _goal;
        await app.updateSetting('goalInvestments', links);
      }
      if (earns != null) {
        try {
          await FixedIncomeRefresh.run();
        } catch (_) {
          // Saved; the value follows when the rate can be read.
        }
      }
      if (mounted) Navigator.pop(context);
    } on FormatException {
      if (mounted) {
        setState(() {
          _saving = false;
          _error =
              'Confira o nome, o rendimento e o código (letras e números, até 12 caracteres).';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
          title: const Text('Dados do ativo'),
          content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                controller: _name,
                decoration: const InputDecoration(labelText: 'Nome')),
            TextField(
                controller: _ticker,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                    labelText: 'Código (ticker)', hintText: 'Ex.: ABCD3')),
            TextField(
                controller: _broker,
                decoration: const InputDecoration(
                    labelText: 'Corretora', hintText: 'Onde o ativo está')),
            if (widget.investment.assetClass == 'Renda fixa' &&
                !widget.investment.foreign)
              _YieldFields(draft: _earns, onChanged: () => setState(() {})),
            if (_goals.isNotEmpty)
              DropdownButtonFormField<String?>(
                  isExpanded: true,
                  initialValue: _goals.any((g) => g.id == _goal) ? _goal : null,
                  decoration: const InputDecoration(
                      labelText: 'Conta para o objetivo',
                      helperText:
                          'O valor investido entra no progresso do objetivo.',
                      helperMaxLines: 2),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('Nenhum')),
                    for (final g in _goals)
                      DropdownMenuItem(
                          value: g.id,
                          child: Text(g.name, overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (v) => _goal = v),
            if (_error != null)
              Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_error!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error))),
          ])),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancelar')),
            FilledButton(
                onPressed: _saving ? null : _save, child: const Text('Salvar')),
          ]);
}
