import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/app_provider.dart';
import '../services/purchase_options.dart';
import '../theme/app_theme.dart';
import '../utils/finance_input.dart';
import '../widgets/nexo_ui.dart';

/// Ways to pay for something big, side by side: what each one costs and what
/// the month looks like with it. Nothing is recorded.
class ComparePurchaseScreen extends StatefulWidget {
  const ComparePurchaseScreen({super.key, this.price});

  /// Starts with this price typed.
  final double? price;
  @override
  State<ComparePurchaseScreen> createState() => _ComparePurchaseScreenState();
}

class _ComparePurchaseScreenState extends State<ComparePurchaseScreen> {
  final _price = TextEditingController(),
      _monthly = TextEditingController(),
      _yearly = TextEditingController();
  final _options = <PurchaseOption>[const PurchaseOption('cash')];

  @override
  void initState() {
    super.initState();
    if (widget.price case final price?) {
      _price.text = price.toStringAsFixed(2).replaceAll('.', ',');
    }
  }

  @override
  void dispose() {
    for (final c in [_price, _monthly, _yearly]) {
      c.dispose();
    }
    super.dispose();
  }

  int get _cents => ((parseMoney(_price.text) ?? 0) * 100).round();

  Future<void> _edit(String kind, [int? index]) async {
    final o = await showModalBottomSheet<PurchaseOption>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (_) => _OptionSheet(
            kind: kind,
            price: _cents,
            existing: index == null ? null : _options[index]));
    if (o == null || !mounted) return;
    setState(() => index == null ? _options.add(o) : _options[index] = o);
  }

  Widget _field(TextEditingController c, String label, [String? helper]) =>
      TextField(
          controller: c,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
              labelText: label, prefixText: 'R\$ ', helperText: helper));

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final theme = Theme.of(context);
    String money(double v) =>
        formatShown(v, app.settings.currency, app.settings.hideBalance);
    final room = app.monthlyRoom(DateTime.now());
    final running =
        (parseMoney(_monthly.text) ?? 0) + (parseMoney(_yearly.text) ?? 0) / 12;
    final price = _cents;
    return Scaffold(
      appBar: AppBar(title: const Text('Comparar compra')),
      body: ListView(padding: pagePadding(context), children: [
        Text(
            'Moto, carro, eletrônico: veja quanto custa cada forma de pagar e o que sobra no mês. Nada é gravado.',
            style: theme.textTheme.bodyMedium),
        const SizedBox(height: 16),
        _field(_price, 'Preço à vista'),
        const SizedBox(height: 12),
        // Two by two only where the labels are not cut.
        if (MediaQuery.sizeOf(context).width >=
            380 * MediaQuery.textScalerOf(context).scale(1))
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
                child:
                    _field(_monthly, 'Custo por mês', 'Combustível, seguro')),
            const SizedBox(width: 12),
            Expanded(child: _field(_yearly, 'Custo por ano', 'IPVA, revisão')),
          ])
        else ...[
          _field(_monthly, 'Custo por mês', 'Combustível, seguro'),
          const SizedBox(height: 12),
          _field(_yearly, 'Custo por ano', 'IPVA, revisão'),
        ],
        const SizedBox(height: 16),
        if (price <= 0)
          const Text('Digite o preço para comparar.')
        else ...[
          NexoChipRow(children: [
            for (final k in const ['installments', 'financing', 'consorcio'])
              ActionChip(
                  avatar: const Icon(Icons.add, size: 18),
                  label: Text(PurchaseOption.kinds[k]!),
                  onPressed: _options.length >= 8 ? null : () => _edit(k)),
          ]),
          const SizedBox(height: 12),
          for (final (i, o) in _options.indexed)
            Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _OptionCard(
                    option: o,
                    price: price,
                    running: running,
                    income: room.income,
                    left: room.left,
                    cash: app.totalBalance,
                    money: money,
                    onEdit: o.kind == 'cash' ? null : () => _edit(o.kind, i),
                    onRemove: o.kind == 'cash'
                        ? null
                        : () => setState(() => _options.removeAt(i)))),
          Text(
              'Sobra do mês = recorrentes do próximo mês menos o gasto do dia a dia (média de 4 semanas). Hoje dá ${money(room.left)}. Nos juros, use o CET da proposta: ele já inclui tarifas e seguros.',
              style: theme.textTheme.bodySmall),
        ],
      ]),
    );
  }
}

class _OptionCard extends StatelessWidget {
  const _OptionCard(
      {required this.option,
      required this.price,
      required this.running,
      required this.income,
      required this.left,
      required this.cash,
      required this.money,
      this.onEdit,
      this.onRemove});
  final PurchaseOption option;
  final int price;
  final double running, income, left, cash;
  final String Function(double) money;
  final VoidCallback? onEdit, onRemove;

  static String _percent(double v) =>
      '${(v == v.roundToDouble() ? '${v.round()}' : '$v').replaceAll('.', ',')}%';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final PurchaseCost c;
    try {
      c = PurchaseCost.of(price, option);
    } on FormatException catch (e) {
      // The price changed and this option no longer makes sense.
      return NexoCard(
          child: Row(children: [
        Expanded(
            child: Text(e.message,
                style: TextStyle(color: theme.colorScheme.error))),
        TextButton(onPressed: onEdit, child: const Text('Corrigir')),
      ]));
    }
    final perMonth = c.first / 100 + running;
    final after = left - perMonth;
    final cashAfter = cash - c.upfront / 100;
    final fits = after >= 0 && cashAfter >= 0;
    final extra = (c.total - price) / 100;
    Widget line(String label, String value, {Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Expanded(child: Text(label, style: theme.textTheme.bodyMedium)),
          const SizedBox(width: 8),
          Flexible(
              child: Text(value,
                  textAlign: TextAlign.end,
                  style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: color,
                      fontFeatures: NexoTones.figures))),
        ]));
    final rule = switch (option.kind) {
      'financing' =>
        '${option.sac ? 'SAC' : 'Price'}, ${_percent(option.rate)} ao mês',
      'consorcio' =>
        'Taxa de ${_percent(option.adminFee)}. O bem só vem com sorteio ou lance, e a parcela sobe com o preço dele.',
      _ => null,
    };
    return NexoCard(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
              child: Text(option.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w600))),
          if (onEdit != null) ...[
            IconButton(
                tooltip: 'Mudar ${option.name}',
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined, size: 20)),
            IconButton(
                tooltip: 'Tirar ${option.name}',
                onPressed: onRemove,
                icon: const Icon(Icons.close, size: 20)),
          ] else
            const SizedBox(height: 48),
        ]),
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: Column(children: [
            if (c.upfront > 0)
              line(option.kind == 'cash' ? 'Paga agora' : 'Entrada',
                  money(c.upfront / 100)),
            if (c.months > 0)
              line(
                  ptCount(c.months, 'parcela'),
                  c.first == c.last
                      ? money(c.first / 100)
                      : '${money(c.first / 100)} a ${money(c.last / 100)}'),
            line('Total pago', money(c.total / 100)),
            if (extra > .005)
              line('Custo a mais', money(extra),
                  color: NexoTones.expense(context)),
            if (perMonth > 0)
              line(
                  running > 0 ? 'Por mês, com o uso' : 'Por mês',
                  income > 0
                      ? '${money(perMonth)} · ${(perMonth / income * 100).round()}% da renda'
                      : money(perMonth)),
            line('Sobra do mês depois', money(after),
                color: after < 0 ? NexoTones.expense(context) : null),
            if (c.upfront > 0)
              line('Fica na conta hoje', money(cashAfter),
                  color: cashAfter < 0 ? NexoTones.expense(context) : null),
          ]),
        ),
        Padding(
            padding: const EdgeInsets.only(top: 6, right: 8),
            child: Text(
                [
                  fits
                      ? 'Cabe no mês e na conta.'
                      : after < 0
                          ? 'Não cabe no mês de hoje.'
                          : 'Falta dinheiro na conta hoje.',
                  if (rule != null) rule,
                ].join(' '),
                style: theme.textTheme.bodySmall?.copyWith(
                    color: fits ? null : NexoTones.warning(context)))),
      ]),
    );
  }
}

class _OptionSheet extends StatefulWidget {
  const _OptionSheet({required this.kind, required this.price, this.existing});
  final String kind;
  final int price;
  final PurchaseOption? existing;
  @override
  State<_OptionSheet> createState() => _OptionSheetState();
}

class _OptionSheetState extends State<_OptionSheet> {
  static String _text(num v) => v == 0
      ? ''
      : (v == v.roundToDouble() ? '${v.round()}' : '$v').replaceAll('.', ',');
  late final _down =
      TextEditingController(text: _text((widget.existing?.down ?? 0) / 100));
  late final _months =
      TextEditingController(text: _text(widget.existing?.months ?? 0));
  late final _total =
      TextEditingController(text: _text((widget.existing?.total ?? 0) / 100));
  late final _percent = TextEditingController(
      text: _text(widget.kind == 'financing'
          ? widget.existing?.rate ?? 0
          : widget.existing?.adminFee ?? 0));
  late final _label = TextEditingController(text: widget.existing?.label);
  late bool _sac = widget.existing?.sac ?? false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_down, _months, _total, _percent, _label]) {
      c.dispose();
    }
    super.dispose();
  }

  void _done() {
    int cents(TextEditingController c) =>
        ((parseMoney(c.text) ?? 0) * 100).round();
    final percent = parseMoney(_percent.text) ?? 0;
    final financing = widget.kind == 'financing';
    if (widget.kind != 'installments' && _percent.text.trim().isEmpty) {
      setState(() => _error = financing
          ? 'Informe os juros da proposta.'
          : 'Informe a taxa do contrato.');
      return;
    }
    final o = PurchaseOption(widget.kind,
        label: _label.text.trim(),
        down: cents(_down),
        months: int.tryParse(_months.text.trim()) ?? 0,
        rate: financing ? percent : 0,
        sac: _sac,
        total: _total.text.trim().isEmpty ? null : cents(_total),
        adminFee: financing ? 0 : percent);
    try {
      PurchaseCost.of(widget.price, o);
    } on FormatException catch (e) {
      setState(() => _error = e.message);
      return;
    }
    Navigator.pop(context, o);
  }

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall;
    Widget field(TextEditingController c, String label,
            {String? helper, String? prefix, String? suffix}) =>
        Padding(
            padding: const EdgeInsets.only(top: 12),
            child: TextField(
                controller: c,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                    labelText: label,
                    helperText: helper,
                    helperMaxLines: 3,
                    prefixText: prefix,
                    suffixText: suffix)));
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
          16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(PurchaseOption.kinds[widget.kind]!,
                style: Theme.of(context).textTheme.titleMedium),
            field(_months, 'Número de parcelas'),
            field(
                _down,
                widget.kind == 'consorcio'
                    ? 'Lance (opcional)'
                    : 'Entrada (opcional)',
                prefix: 'R\$ '),
            if (widget.kind == 'installments')
              field(_total, 'Total com juros (opcional)',
                  helper: 'Vazio: sem juros, o mesmo preço à vista.',
                  prefix: 'R\$ '),
            if (widget.kind == 'financing') ...[
              field(_percent, 'Juros ao mês',
                  helper: 'Use o CET da proposta.', suffix: '%'),
              const SizedBox(height: 12),
              SegmentedButton<bool>(segments: const [
                ButtonSegment(value: false, label: Text('Price')),
                ButtonSegment(value: true, label: Text('SAC')),
              ], selected: {
                _sac
              }, onSelectionChanged: (v) => setState(() => _sac = v.single)),
              const SizedBox(height: 4),
              Text(
                  _sac
                      ? 'A parcela começa maior e cai todo mês.'
                      : 'Todas as parcelas são iguais.',
                  style: small),
            ],
            if (widget.kind == 'consorcio')
              field(_percent, 'Taxa total do contrato',
                  helper: 'Administração, fundo de reserva e seguro somados.',
                  suffix: '%'),
            Padding(
                padding: const EdgeInsets.only(top: 12),
                child: TextField(
                    controller: _label,
                    maxLength: 40,
                    decoration: const InputDecoration(
                        labelText: 'Nome (opcional)',
                        hintText: 'Banco, loja ou proposta'))),
            if (_error != null)
              Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(_error!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error))),
            FilledButton(onPressed: _done, child: const Text('Comparar')),
          ]),
    );
  }
}
