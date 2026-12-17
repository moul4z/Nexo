import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../investments/fixed_income_offers.dart';
import '../providers/app_provider.dart';
import '../services/market_indices.dart';
import '../theme/app_theme.dart';
import '../utils/finance_input.dart';
import '../widgets/nexo_ui.dart';

/// CDB, LCI/LCA and Tesouro side by side for an amount and a period, after
/// taxes. It only compares: nothing is bought, recorded or recommended.
class CompareFixedIncomeScreen extends StatefulWidget {
  const CompareFixedIncomeScreen({super.key, this.indices, this.treasury});

  /// For tests.
  final MarketIndices? indices;
  final TreasuryRates? treasury;
  @override
  State<CompareFixedIncomeScreen> createState() =>
      _CompareFixedIncomeScreenState();
}

class _CompareFixedIncomeScreenState extends State<CompareFixedIncomeScreen> {
  static const _key = 'nexo_fixed_offers';
  final _amount = TextEditingController(text: '1.000,00');
  int _months = 12;
  bool _anyDay = false;
  bool _loading = true;
  MarketRates? _market;
  DateTime? _day;
  List<FixedOffer> _bonds = const [], _offers = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    var offers = const <FixedOffer>[];
    try {
      offers = [
        for (final m in jsonDecode(prefs.getString(_key) ?? '[]') as List)
          FixedOffer.fromJson((m as Map).cast<String, dynamic>())
      ];
    } catch (_) {} // Unreadable: starts empty.
    final (indices, bonds) = await (
      _indices(),
      (widget.treasury ?? TreasuryRates()).read().catchError((_) => null),
    ).wait;
    if (!mounted) return;
    setState(() {
      _offers = offers;
      _loading = false;
      _bonds = bonds?.$2 ?? const [];
      _day = bonds?.$1;
      final cdi = indices?.cdi, ipca = indices?.ipca12m;
      _market = cdi == null || ipca == null
          ? null
          : MarketRates(cdi: cdi, ipca: ipca);
    });
  }

  /// Without the CDI or the IPCA there is nothing to compare: asks again
  /// even when the day was already read.
  Future<IndexReading?> _indices() async {
    final source = widget.indices ?? MarketIndices();
    try {
      final r = await source.read();
      return r?.cdi != null && r?.ipca12m != null
          ? r
          : await source.read(force: true);
    } catch (_) {
      return null;
    }
  }

  Future<void> _save(List<FixedOffer> offers) async {
    setState(() => _offers = offers);
    await (await SharedPreferences.getInstance())
        .setString(_key, jsonEncode([for (final o in offers) o.toJson()]));
  }

  Future<void> _edit([FixedOffer? old]) async {
    final o = await showModalBottomSheet<FixedOffer>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (_) => _OfferSheet(existing: old));
    if (o == null || !mounted) return;
    await _save(old == null
        ? [..._offers, o]
        : [for (final x in _offers) identical(x, old) ? o : x]);
  }

  /// The fixed income the person already has, at its own terms.
  static List<FixedOffer> _mine(AppProvider app) => [
        for (final p in app.investmentPositions)
          if (p.quantity > 0 && !p.investment.archived)
            if (p.investment.earns case final y?)
              FixedOffer(
                  kind: 'cdb',
                  index: y.index == 'selic' ? 'cdi' : y.index,
                  rate: y.rate,
                  label: p.investment.name,
                  maturity: y.maturity,
                  dailyLiquidity: y.dailyLiquidity,
                  taxPercent: y.taxFree ? 0 : y.taxPercent,
                  mine: true)
      ];

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final theme = Theme.of(context);
    final cents = ((parseMoney(_amount.text) ?? 0) * 100).round();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final days = DateTime.utc(today.year, today.month + _months, today.day)
        .difference(DateTime.utc(today.year, today.month, today.day))
        .inDays;
    final market = _market;
    String money(int v) =>
        formatShown(v / 100, app.settings.currency, app.settings.hideBalance);
    final results = market == null || cents <= 0
        ? const <OfferResult>[]
        : OfferResult.rank([
            for (final o in [..._mine(app), ..._offers, ..._bonds])
              if (!_anyDay || o.dailyLiquidity) o
          ], cents: cents, days: days, market: market, today: today);
    return Scaffold(
      appBar: AppBar(title: const Text('Comparar renda fixa')),
      floatingActionButton: FloatingActionButton.extended(
          onPressed: _edit,
          icon: const Icon(Icons.add),
          label: const Text('Oferta do banco')),
      body: ListView(padding: pagePadding(context, bottom: 100), children: [
        Text(
            'Quanto sobra de cada uma depois do imposto e das taxas, se os juros ficarem como estão hoje. É uma conta, não uma recomendação.',
            style: theme.textTheme.bodyMedium),
        const SizedBox(height: NexoSpace.lg),
        TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
                labelText: 'Quanto vai aplicar', prefixText: 'R\$ ')),
        const SizedBox(height: NexoSpace.md),
        NexoChipRow(children: [
          for (final (n, label) in const [
            (6, '6 meses'),
            (12, '1 ano'),
            (24, '2 anos'),
            (36, '3 anos'),
            (60, '5 anos')
          ])
            ChoiceChip(
                label: Text(label),
                selected: _months == n,
                onSelected: (_) => setState(() => _months = n)),
        ]),
        SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Só com resgate a qualquer dia'),
            subtitle: const Text('Para a reserva de emergência.'),
            value: _anyDay,
            onChanged: (v) => setState(() => _anyDay = v)),
        const SizedBox(height: NexoSpace.sm),
        if (_loading)
          const Center(child: CircularProgressIndicator())
        else if (market == null)
          const Text(
              'Não foi possível ler o CDI e o IPCA no Banco Central agora. Tente de novo mais tarde.')
        else if (cents <= 0)
          const Text('Digite quanto vai aplicar.')
        else ...[
          for (final r in results)
            Padding(
                padding: const EdgeInsets.only(bottom: NexoSpace.sm),
                child: _ResultCard(
                    result: r,
                    money: money,
                    invested: cents,
                    onEdit:
                        _offers.contains(r.offer) ? () => _edit(r.offer) : null,
                    onRemove: _offers.contains(r.offer)
                        ? () => _save([
                              for (final o in _offers)
                                if (!identical(o, r.offer)) o
                            ])
                        : null)),
          const SizedBox(height: NexoSpace.sm),
          Text(
              [
                'CDI ${_percent(market.cdi)} e IPCA de 12 meses ${_percent(market.ipca)}, do Banco Central.',
                _day == null
                    ? 'As taxas do Tesouro não vieram agora.'
                    : 'Tesouro: taxas de compra de ${ptDate(_day!)}, do Tesouro Transparente.',
                'As taxas de CDB, LCI e LCA são as que você digitar: não existe fonte aberta com as ofertas dos bancos.',
              ].join(' '),
              style: theme.textTheme.bodySmall),
        ],
      ]),
    );
  }
}

String _percent(double v) => '${v.toStringAsFixed(2).replaceAll('.', ',')}%';

class _ResultCard extends StatelessWidget {
  const _ResultCard(
      {required this.result,
      required this.money,
      required this.invested,
      this.onEdit,
      this.onRemove});
  final OfferResult result;
  final String Function(int) money;
  final int invested;
  final VoidCallback? onEdit, onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final o = result.offer, r = result;
    final name = o.label.isEmpty ? FixedOffer.kinds[o.kind]! : o.label;
    final notes = [
      o.mine
          ? 'Você já tem.'
          : o.guaranteed
              ? 'Coberto pelo FGC até R\$ 250 mil por instituição.'
              : o.kind == 'tesouro'
                  ? 'Garantido pelo Tesouro Nacional.'
                  : 'Sem cobertura do FGC.',
      if (!o.dailyLiquidity) 'Sem resgate antes do vencimento.',
      if (r.beforeMaturity)
        'Vence depois do seu prazo: vendendo antes, o preço do dia pode dar menos que isto.',
      if (r.afterMaturity)
        'Vence antes do seu prazo: o resto depende da taxa que houver lá.',
    ];
    return NexoCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: Text(name, style: theme.textTheme.titleMedium)),
        if (onEdit != null)
          IconButton(
              tooltip: 'Editar oferta',
              icon: const Icon(Icons.edit_outlined),
              onPressed: onEdit),
        if (onRemove != null)
          IconButton(
              tooltip: 'Excluir oferta',
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: onRemove),
      ]),
      Text([
        o.terms,
        if (o.maturity != null) 'vence em ${ptDate(o.maturity!)}',
      ].join(' · ')),
      const SizedBox(height: NexoSpace.sm),
      Text('Sobram ${money(r.net)}', style: theme.textTheme.titleLarge),
      Text(
          '${money(r.net - invested)} de ganho, ${_percent(r.netYear)} ao ano líquido. Igual a um CDB de ${r.cdbEquivalent.toStringAsFixed(0)}% do CDI.',
          style: theme.textTheme.bodyMedium),
      const SizedBox(height: NexoSpace.xs),
      Text(
          [
            r.taxes == 0 ? 'Sem imposto.' : 'Imposto de ${money(r.taxes)}.',
            if (r.fee > 0) 'Custódia da B3 de ${money(r.fee)}.',
            ...notes,
          ].join(' '),
          style: theme.textTheme.bodySmall),
    ]));
  }
}

class _OfferSheet extends StatefulWidget {
  const _OfferSheet({this.existing});
  final FixedOffer? existing;
  @override
  State<_OfferSheet> createState() => _OfferSheetState();
}

class _OfferSheetState extends State<_OfferSheet> {
  late String _kind = widget.existing?.kind ?? 'cdb';
  late String _index = widget.existing?.index ?? 'cdi';
  late bool _anyDay = widget.existing?.dailyLiquidity ?? true;
  late DateTime? _maturity = widget.existing?.maturity;
  late final _rate = TextEditingController(
      text: widget.existing == null
          ? ''
          : '${widget.existing!.rate}'.replaceAll('.', ','));
  late final _label = TextEditingController(text: widget.existing?.label);
  String? _error;

  @override
  void dispose() {
    _rate.dispose();
    _label.dispose();
    super.dispose();
  }

  void _done() {
    final rate = parseRate(_rate.text);
    final most = _index == 'cdi' ? 300 : 40;
    if (rate == null || rate <= 0 || rate > most) {
      setState(() => _error = _index == 'cdi'
          ? 'Digite o % do CDI, como 102.'
          : 'Digite a taxa ao ano, como 13,5.');
      return;
    }
    Navigator.pop(
        context,
        FixedOffer(
            kind: _kind,
            index: _index,
            rate: rate,
            label: _label.text.trim(),
            maturity: _maturity,
            dailyLiquidity: _anyDay));
  }

  @override
  Widget build(BuildContext context) => Padding(
      padding: EdgeInsets.fromLTRB(
          20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
            Text('Oferta do banco',
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
                initialValue: _kind,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Tipo'),
                items: [
                  for (final e in FixedOffer.kinds.entries)
                    if (e.key != 'tesouro')
                      DropdownMenuItem(value: e.key, child: Text(e.value)),
                ],
                onChanged: (v) => setState(() => _kind = v!)),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
                initialValue: _index,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Rende por'),
                items: const [
                  DropdownMenuItem(value: 'cdi', child: Text('% do CDI')),
                  DropdownMenuItem(
                      value: 'pre', child: Text('Taxa fixa ao ano')),
                  DropdownMenuItem(
                      value: 'ipca', child: Text('IPCA + taxa ao ano')),
                ],
                onChanged: (v) => setState(() => _index = v!)),
            const SizedBox(height: 12),
            TextField(
                controller: _rate,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                    labelText: 'Taxa', suffixText: '%', errorText: _error)),
            const SizedBox(height: 12),
            TextField(
                controller: _label,
                maxLength: 40,
                decoration: const InputDecoration(
                    labelText: 'Nome (opcional)', hintText: 'Banco e produto')),
            SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Resgate a qualquer dia'),
                value: _anyDay,
                onChanged: (v) => setState(() => _anyDay = v)),
            ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Vencimento'),
                subtitle: Text(
                    _maturity == null ? 'Não informado' : ptDate(_maturity!)),
                trailing: _maturity == null
                    ? null
                    : IconButton(
                        tooltip: 'Tirar o vencimento',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => setState(() => _maturity = null)),
                onTap: () async {
                  final now = DateTime.now();
                  final d = await showDatePicker(
                      context: context,
                      initialDate: _maturity != null && _maturity!.isAfter(now)
                          ? _maturity!
                          : DateTime(now.year + 1, now.month, now.day),
                      firstDate: now,
                      lastDate: DateTime(now.year + 40));
                  if (d != null && mounted) setState(() => _maturity = d);
                }),
            const SizedBox(height: 12),
            FilledButton(onPressed: _done, child: const Text('Comparar')),
          ])));
}
