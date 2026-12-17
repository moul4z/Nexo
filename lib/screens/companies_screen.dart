import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../investments/company_screener.dart';
import '../providers/app_provider.dart';
import '../services/diagnostics.dart';
import '../theme/app_theme.dart';
import '../utils/finance_input.dart';
import '../widgets/nexo_ui.dart';

/// Listed companies by their public numbers. A filter with known criteria:
/// it shows the numbers and what they mean, never what to buy.
class CompaniesScreen extends StatefulWidget {
  const CompaniesScreen({super.key, this.source});

  /// For tests.
  final CompanySource? source;
  @override
  State<CompaniesScreen> createState() => _CompaniesScreenState();
}

class _CompaniesScreenState extends State<CompaniesScreen> {
  static const _page = 30;
  CompanyMarket? _market;
  bool _loading = true, _liquid = true;
  CompanyLens _lens = CompanyLens.graham;
  String _search = '';
  int _shown = _page;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    CompanyMarket? market;
    try {
      market = await (widget.source ?? CompanySource()).read();
    } catch (e) {
      Diagnostics.note('empresas da bolsa', e);
    }
    if (!mounted) return;
    setState(() {
      _market = market;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final market = _market;
    final query = _search.trim().toUpperCase();
    final mine = {
      for (final p in context.watch<AppProvider>().investmentPositions)
        if (p.quantity > 0 && p.investment.ticker.length > 4)
          p.investment.ticker.substring(0, 4)
    };
    final found = market == null
        ? const <CompanyReading>[]
        : query.isNotEmpty
            ? screenCompanies(market.companies, CompanyLens.all)
                .where((r) =>
                    r.ticker.startsWith(query) ||
                    query.startsWith(r.company.root) ||
                    r.company.name.toUpperCase().contains(query))
                .toList()
            : screenCompanies(market.companies, _lens,
                minTraded: _liquid ? 1e6 : 0);
    return Scaffold(
      appBar: AppBar(title: const Text('Filtrar empresas')),
      body: ListView(padding: pagePadding(context), children: [
        Text(
            'Números dos balanços e preço na bolsa, por critérios conhecidos. É um filtro para você estudar, não uma recomendação.',
            style: theme.textTheme.bodyMedium),
        const SizedBox(height: NexoSpace.lg),
        TextField(
            onChanged: (v) => setState(() {
                  _search = v;
                  _shown = _page;
                }),
            decoration: const InputDecoration(
                labelText: 'Buscar por código ou nome',
                prefixIcon: Icon(Icons.search))),
        const SizedBox(height: NexoSpace.md),
        if (query.isEmpty) ...[
          NexoChipRow(children: [
            for (final l in [...CompanyLens.values.skip(1), CompanyLens.all])
              ChoiceChip(
                  label: Text(l.label),
                  selected: _lens == l,
                  onSelected: (_) => setState(() {
                        _lens = l;
                        _shown = _page;
                      })),
          ]),
          const SizedBox(height: NexoSpace.sm),
          Text(_lens.what, style: theme.textTheme.bodySmall),
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Só as mais negociadas'),
              subtitle: const Text('R\$ 1 milhão ou mais no dia.'),
              value: _liquid,
              onChanged: (v) => setState(() => _liquid = v)),
        ],
        const SizedBox(height: NexoSpace.sm),
        if (_loading)
          const Center(child: CircularProgressIndicator())
        else if (market == null) ...[
          const Text(
              'Não foi possível ler os preços da B3 agora. Tente de novo mais tarde.'),
          const SizedBox(height: NexoSpace.sm),
          Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonal(
                  onPressed: () {
                    setState(() => _loading = true);
                    _load();
                  },
                  child: const Text('Tentar de novo'))),
        ] else ...[
          Text(
              found.isEmpty
                  ? 'Nenhuma empresa encontrada.'
                  : ptCount(found.length, 'empresa', 'empresas'),
              style: theme.textTheme.titleMedium),
          const SizedBox(height: NexoSpace.sm),
          for (final r in found.take(_shown))
            Padding(
                padding: const EdgeInsets.only(bottom: NexoSpace.sm),
                child: _CompanyCard(
                    reading: r, mine: mine.contains(r.company.root))),
          if (found.length > _shown)
            Center(
                child: TextButton(
                    onPressed: () => setState(() => _shown += _page),
                    child: const Text('Ver mais'))),
          const SizedBox(height: NexoSpace.sm),
          Text(
              'Preços de ${ptDate(market.priceDay)} (B3). Balanços da CVM, lidos em ${ptDate(market.built)}. Desdobramento ou grupamento depois do balanço distorce os números até o próximo.',
              style: theme.textTheme.bodySmall),
        ],
      ]),
    );
  }
}

String _n(double? v, [int places = 1]) =>
    v == null ? 'não há' : v.toStringAsFixed(places).replaceAll('.', ',');
String _p(double? v) => v == null ? 'não há' : '${_n(v * 100)}%';
String _money(num thousands) {
  final v = thousands / 1000; // Millions.
  return v.abs() >= 1000
      ? 'R\$ ${_n(v / 1000)} bi'
      : 'R\$ ${v.toStringAsFixed(0)} mi';
}

class _CompanyCard extends StatelessWidget {
  const _CompanyCard({required this.reading, required this.mine});
  final CompanyReading reading;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = reading;
    final warnings = r.warnings(DateTime.now()).length;
    return NexoCard(
        padding: EdgeInsets.zero,
        child: InkWell(
            borderRadius: BorderRadius.circular(NexoRadius.card),
            onTap: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                useSafeArea: true,
                showDragHandle: true,
                builder: (_) => _CompanySheet(reading: r)),
            child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          spacing: 12,
                          runSpacing: 2,
                          children: [
                            Text(mine ? '${r.ticker} · você tem' : r.ticker,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600)),
                            Text(formatAmount(r.price, 'BRL'),
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontFeatures: NexoTones.figures)),
                          ]),
                      Text(r.company.name, style: theme.textTheme.bodySmall),
                      const SizedBox(height: NexoSpace.xs),
                      Text([
                        'P/L ${_n(r.pl)}',
                        'P/VP ${_n(r.pvp, 2)}',
                        'ROE ${_p(r.roe)}',
                        'dividendos ${_p(r.dividendYield)}',
                      ].join(' · ')),
                      if (warnings > 0)
                        Text(
                            ptCount(warnings, 'ponto de atenção',
                                'pontos de atenção'),
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: theme.colorScheme.error)),
                    ]))));
  }
}

class _CompanySheet extends StatelessWidget {
  const _CompanySheet({required this.reading});
  final CompanyReading reading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = reading, c = r.company;
    final warnings = r.warnings(DateTime.now());
    final numbers = [
      (
        'Preço sobre lucro (P/L)',
        _n(r.pl),
        'Anos de lucro atual para pagar o preço da empresa.'
      ),
      (
        'Preço sobre patrimônio (P/VP)',
        _n(r.pvp, 2),
        'Abaixo de 1, o mercado paga menos do que está no balanço.'
      ),
      (
        'Retorno sobre o patrimônio (ROE)',
        _p(r.roe),
        'Lucro de 12 meses sobre o dinheiro dos donos.'
      ),
      ('Margem líquida', _p(r.margin), 'Quanto sobra de cada real vendido.'),
      (
        'Dividendos em 12 meses',
        _p(r.dividendYield),
        'O que saiu do caixa para os donos, sobre o valor de mercado.'
      ),
      (
        'Dívida líquida sobre lucro operacional',
        _n(r.debtEbit),
        c.netDebt == null
            ? 'Não se aplica a bancos.'
            : 'Anos de lucro operacional para pagar a dívida. Negativo: tem mais caixa que dívida.'
      ),
      (
        'Crescimento das vendas',
        r.growth == null ? 'não há' : '${_p(r.growth)} ao ano',
        'De ${c.firstYear} a ${c.lastYear}.'
      ),
      ('Valor de mercado', _money(r.value), 'Preço de todas as ações.'),
      ('Lucro em 12 meses', _money(c.profit), 'Até ${ptDate(c.day)}.'),
    ];
    return ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        children: [
          Text('${r.ticker} · ${formatAmount(r.price, 'BRL')}',
              style: theme.textTheme.titleLarge),
          Text([c.name, if (c.sector.isNotEmpty) c.sector].join(' · '),
              style: theme.textTheme.bodySmall),
          const SizedBox(height: NexoSpace.md),
          for (final w in warnings)
            Padding(
                padding: const EdgeInsets.only(bottom: NexoSpace.xs),
                child:
                    Text(w, style: TextStyle(color: theme.colorScheme.error))),
          for (final (name, value, what) in numbers)
            Padding(
                padding: const EdgeInsets.symmetric(vertical: NexoSpace.xs),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          spacing: 12,
                          children: [
                            Text(name),
                            Text(value,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontFeatures: NexoTones.figures)),
                          ]),
                      Text(what, style: theme.textTheme.bodySmall),
                    ])),
          const SizedBox(height: NexoSpace.sm),
          Text('Lucro por ano', style: theme.textTheme.titleMedium),
          for (final (i, p) in c.profits.indexed)
            Text(
                '${c.lastYear - c.profits.length + 1 + i}: ${p == null ? 'não informado' : _money(p)}'),
        ]);
  }
}
