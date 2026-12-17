import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../investments/investment_models.dart';
import '../investments/investment_repository.dart';
import '../providers/app_provider.dart';
import '../services/bank_movements.dart';
import '../services/bank_positions.dart';
import '../services/diagnostics.dart';
import '../services/pluggy_inbox.dart';
import '../theme/app_theme.dart';
import '../utils/finance_input.dart';
import '../utils/snackbar.dart';
import '../widgets/nexo_ui.dart';
import '../widgets/shared_widgets.dart' show EmptyState;
import 'investments_screen.dart' show registerBankTrade;
import 'sync_settings_screen.dart';

/// The portfolio against what the connected banks hold. Nothing enters by
/// itself: each position is brought, linked or left out by the person.
class BankPositionsScreen extends StatefulWidget {
  const BankPositionsScreen({super.key, this.source});

  /// Tests pass a fake; the app uses the signed-in connection.
  final BankPositionSource? source;
  @override
  State<BankPositionsScreen> createState() => _BankPositionsScreenState();
}

class _BankPositionsScreenState extends State<BankPositionsScreen> {
  final _repository = InvestmentRepository();
  List<BankPosition>? _bank;
  List<BankTrade> _trades = const [];
  List<InvestmentPosition> _nexo = const [];
  String? _error;
  bool _busy = false, _showIgnored = false, _showIgnoredTrades = false;

  BankPositionSource? get _source {
    final Object? remote = widget.source ?? PluggyInbox.instance?.remote;
    return remote is BankPositionSource ? remote : null;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final source = _source;
    if (source == null) return;
    try {
      final bank = await source.positions();
      final nexo = await _repository.load();
      var trades = const <BankTrade>[];
      if (source case final BankMovementSource moves) {
        try {
          trades = compareMovements(await moves.movements(), nexo);
          await PluggyInbox.keepMissingTrades(trades);
        } catch (e) {
          // An older server: the positions are compared anyway.
          Diagnostics.note('compras e vendas da corretora', e);
        }
      }
      if (!mounted) return;
      setState(() {
        _bank = bank;
        _nexo = nexo;
        _trades = trades;
        _error = null;
      });
    } on PluggyUnavailable catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      Diagnostics.note('open finance: investimentos', e);
      if (mounted) {
        setState(() => _error = 'Não foi possível ler os investimentos agora.');
      }
    }
  }

  Future<void> _run(Future<String?> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    String? done;
    try {
      done = await action();
    } on FormatException catch (e) {
      done = e.message;
    } on PluggyUnavailable catch (e) {
      done = e.message;
    } catch (e) {
      Diagnostics.note('carteira e bancos', e);
      done = 'Não foi possível salvar agora.';
    }
    await _load();
    if (!mounted) return;
    setState(() => _busy = false);
    if (done != null) showAppSnackbar(context, done);
  }

  Future<bool> _confirm(String title, String text, String action) async =>
      await showDialog<bool>(
          context: context,
          builder: (d) =>
              AlertDialog(title: Text(title), content: Text(text), actions: [
                TextButton(
                    onPressed: () => Navigator.pop(d, false),
                    child: const Text('Cancelar')),
                FilledButton(
                    onPressed: () => Navigator.pop(d, true),
                    child: Text(action)),
              ])) ==
      true;

  Future<void> _bring(BankPosition b, String amount) async {
    if (!await _confirm(
        'Trazer para o Nexo?',
        '${b.name}, ${b.bank}: $amount.\n\n'
            'Entra na carteira como posição que você já tinha. Nenhuma conta muda. '
            'Se esse dinheiro já está numa conta ou objetivo do Nexo, escolha '
            '"Não acompanhar", para ele não contar duas vezes.',
        'Trazer')) return;
    await _run(() async {
      // The same id on every try and device: it can never enter twice.
      final id = const Uuid().v5(Namespace.url.value, 'nexo:posicao:${b.id}');
      final known = _nexo.where((n) => n.investment.id == id).firstOrNull;
      if (known == null) {
        final (item, op) = await bringPosition(b,
            investmentId: id, operationId: '$id:opening', now: DateTime.now());
        await _repository.create(item, op);
      } else if (known.investment.archived) {
        await _repository.archive(id, archived: false);
      }
      await _source!.decidePosition(b.id, investmentId: id);
      return 'Na carteira. Nenhuma conta mudou.';
    });
  }

  Future<void> _link(BankPosition b) async {
    final options = _nexo
        .where((n) => !n.investment.archived && n.quantity > 0)
        .toList(growable: false);
    final id = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (s) => ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
                children: [
                  Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Text('Qual investimento é?',
                          style: Theme.of(s).textTheme.titleMedium)),
                  for (final n in options)
                    ListTile(
                        title: Text(n.investment.name),
                        subtitle: Text([
                          n.investment.assetClass,
                          if (n.investment.institution.isNotEmpty)
                            n.investment.institution
                        ].join(' · ')),
                        onTap: () => Navigator.pop(s, n.investment.id)),
                ]));
    if (id == null) return;
    await _run(() async {
      await _source!.decidePosition(b.id, investmentId: id);
      return null;
    });
  }

  Future<void> _register(BankTrade t) async {
    final saved = await registerBankTrade(context, t);
    if (saved) await _load();
  }

  Future<void> _ignoreTrade(BankTrade t, bool ignored) => _run(() async {
        await (_source! as BankMovementSource)
            .ignoreMovements(t.ids, ignored: ignored);
        return null;
      });

  Future<void> _useBankValue(HoldingCheck c, String amount) async {
    final n = c.nexo!;
    if (!await _confirm(
        'Usar o valor do banco?',
        '${n.investment.name} passa a valer $amount na carteira. '
            'Se faltou registrar um aporte ou resgate, registre a operação em vez disto.',
        'Usar')) return;
    await _run(() async {
      await _repository.price(
          n.investment.id,
          roundedRatio(c.bankCents, 10000000000, n.quantity),
          DateTime.now(),
          'manual');
      return 'Valor atualizado';
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final theme = Theme.of(context);
    String money(int cents, [String currency = 'BRL']) =>
        formatShown(cents / 100, currency, app.settings.hideBalance);
    final bank = _bank;
    final checks =
        bank == null ? const <HoldingCheck>[] : compareHoldings(bank, _nexo);
    List<HoldingCheck> of(Set<HoldingState> states) =>
        checks.where((c) => states.contains(c.state)).toList();
    final missing = of({HoldingState.missing});
    final differs = of({HoldingState.quantity, HoldingState.value});
    final onlyNexo = of({HoldingState.onlyNexo});
    final same = of({HoldingState.same});
    final ignored = of({HoldingState.ignored});

    Widget card(HoldingCheck c) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: _PositionCard(
            check: c,
            money: money,
            busy: _busy,
            canLink: _nexo.any((n) => !n.investment.archived && n.quantity > 0),
            onBring: () => _bring(
                c.bank.single, money(c.bankCents, c.bank.single.currency)),
            onLink: () => _link(c.bank.single),
            onIgnore: () => _run(() async {
                  await _source!
                      .decidePosition(c.bank.single.id, ignored: true);
                  return null;
                }),
            onUndo: () => _run(() async {
                  for (final b in c.bank) {
                    await _source!.decidePosition(b.id);
                  }
                  return null;
                }),
            onUseValue: () => _useBankValue(c, money(c.bankCents))));
    List<Widget> section(
            String title, String? subtitle, List<HoldingCheck> list) =>
        list.isEmpty
            ? const []
            : [
                NexoSectionTitle(title, subtitle: subtitle),
                const SizedBox(height: 8),
                for (final c in list) card(c),
                const SizedBox(height: 8),
              ];

    final missingTrades =
        _trades.where((t) => t.state == TradeState.missing).toList();
    final ignoredTrades =
        _trades.where((t) => t.state == TradeState.ignored).toList();
    final recorded =
        _trades.where((t) => t.state == TradeState.recorded).length;
    Widget tradeCard(BankTrade t) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: _TradeCard(
            trade: t,
            money: money,
            onRegister:
                _busy || t.kind == 'amortization' ? null : () => _register(t),
            onIgnore: _busy
                ? null
                : () => _ignoreTrade(t, t.state != TradeState.ignored)));

    return Scaffold(
      appBar: AppBar(title: const Text('Carteira e bancos'), actions: [
        IconButton(
            tooltip: 'Atualizar',
            onPressed: _source == null || _busy ? null : _load,
            icon: const Icon(Icons.refresh)),
      ]),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: pagePadding(context), children: [
          if (_source == null)
            Padding(
                padding: const EdgeInsets.only(top: 32),
                child: EmptyState(
                    icon: Icons.account_balance_outlined,
                    message: 'Banco não conectado',
                    subMessage:
                        'Os investimentos dos bancos chegam com a sincronização ligada.',
                    action: 'Sincronizar dispositivos',
                    actionIcon: Icons.sync,
                    onAction: () => Navigator.push(
                        context,
                        NexoRoute<void>(
                            builder: (_) => const SyncSettingsScreen()))))
          else if (_error != null)
            Text(_error!, style: TextStyle(color: theme.colorScheme.error))
          else if (bank == null)
            const LinearProgressIndicator()
          else if (bank.isEmpty && _trades.isEmpty)
            const Padding(
                padding: EdgeInsets.only(top: 32),
                child: EmptyState(
                    icon: Icons.savings_outlined,
                    message: 'Nenhum investimento informado',
                    subMessage:
                        'Os bancos conectados não mandaram posições. Corretora nova se conecta no Meu Pluggy.'))
          else ...[
            Text(
                'O que os bancos conectados guardam, na última leitura. Nada entra na carteira sem você escolher.',
                style: theme.textTheme.bodySmall),
            const SizedBox(height: 12),
            if (missingTrades.isNotEmpty) ...[
              const NexoSectionTitle('Compras, vendas e proventos que faltam',
                  subtitle: 'A corretora mostra e a carteira não tem'),
              const SizedBox(height: 8),
              for (final t in missingTrades) tradeCard(t),
              const SizedBox(height: 8),
            ],
            ...section('Só no banco',
                'Traga, ligue a um que já existe ou deixe de fora', missing),
            ...section('Diferente do banco', null, differs),
            ...section(
                'Só no Nexo',
                'O banco conectado não mostra: vendido, vencido ou em outra corretora',
                onlyNexo),
            ...section('Bate com o banco', null, same),
            if (recorded > 0)
              Text(
                  '${ptCount(recorded, 'compra, venda ou provento da corretora já está', 'compras, vendas e proventos da corretora já estão')} na carteira.',
                  style: theme.textTheme.bodySmall),
            if (ignoredTrades.isNotEmpty) ...[
              TextButton(
                  onPressed: () =>
                      setState(() => _showIgnoredTrades = !_showIgnoredTrades),
                  child: Text(_showIgnoredTrades
                      ? 'Esconder os movimentos que deixei de fora'
                      : 'Ver ${ptCount(ignoredTrades.length, 'movimento que deixei', 'movimentos que deixei')} de fora')),
              if (_showIgnoredTrades)
                for (final t in ignoredTrades) tradeCard(t),
            ],
            if (ignored.isNotEmpty) ...[
              TextButton(
                  onPressed: () => setState(() => _showIgnored = !_showIgnored),
                  child: Text(_showIgnored
                      ? 'Esconder os que não acompanho'
                      : 'Ver ${ptCount(ignored.length, 'posição que não acompanho', 'posições que não acompanho')}')),
              if (_showIgnored)
                for (final c in ignored) card(c),
            ],
          ],
        ]),
      ),
    );
  }
}

class _TradeCard extends StatelessWidget {
  const _TradeCard(
      {required this.trade,
      required this.money,
      this.onRegister,
      this.onIgnore});
  final BankTrade trade;
  final String Function(int cents, [String currency]) money;
  final VoidCallback? onRegister, onIgnore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = trade;
    final ignored = t.state == TradeState.ignored;
    return NexoCard(
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 12,
          runSpacing: 2,
          children: [
            Text(t.title, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(money(t.netCents, t.currency),
                style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontFeatures: NexoTones.figures)),
          ]),
      Text(
          [
            ptDate(t.day),
            t.bank,
            if (t.notes.isNotEmpty) 'nota ${t.notes.join(', ')}',
            if (t.feesCents > 0)
              'taxas e impostos ${money(t.feesCents, t.currency)}',
          ].join(' · '),
          style: theme.textTheme.bodySmall),
      if (t.kind == 'amortization')
        Text(
            'Devolução de parte do que você investiu. O Nexo ainda não tem essa operação: confira na corretora.',
            style: theme.textTheme.bodySmall),
      const SizedBox(height: 8),
      Wrap(spacing: 8, children: [
        if (!ignored && t.kind != 'amortization')
          FilledButton.tonal(
              onPressed: onRegister, child: const Text('Conferir e registrar')),
        TextButton(
            onPressed: onIgnore,
            child: Text(ignored ? 'Voltar a mostrar' : 'Deixar de fora')),
      ]),
    ]));
  }
}

class _PositionCard extends StatelessWidget {
  const _PositionCard(
      {required this.check,
      required this.money,
      required this.busy,
      required this.canLink,
      required this.onBring,
      required this.onLink,
      required this.onIgnore,
      required this.onUndo,
      required this.onUseValue});
  final HoldingCheck check;
  final String Function(int cents, [String currency]) money;
  final bool busy, canLink;
  final VoidCallback onBring, onLink, onIgnore, onUndo, onUseValue;

  static String units(int micros) {
    final v = micros / investmentScale;
    return (v == v.roundToDouble()
            ? v.toStringAsFixed(0)
            : v.toStringAsFixed(6).replaceAll(RegExp(r'0+$'), ''))
        .replaceAll('.', ',');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = check.bank.firstOrNull, n = check.nexo;
    final currency = b?.currency ?? 'BRL';
    final name = n?.investment.name ?? b!.name;
    final earns = b?.earns;
    final details = [
      if (b != null) check.bank.map((p) => p.bank).toSet().join(' + '),
      if (b == null && n!.investment.institution.isNotEmpty)
        n.investment.institution,
      if (b?.ticker != null && b!.ticker != name) b.ticker!,
      if (earns != null) earns.label,
      if (b?.dueDate != null) 'vence ${ptDate(b!.dueDate!)}',
    ].join(' · ');
    final net = check.bank.length == 1 ? b!.netCents : null;
    final lines = switch (check.state) {
      HoldingState.quantity => [
          'No banco: ${units(check.bankUnits)}. No Nexo: ${units(n!.quantity)}.',
          'Falta registrar uma compra, uma venda ou um desdobramento na carteira.'
        ],
      HoldingState.value => [
          'No Nexo: ${money(n!.value)}.',
        ],
      _ => const <String>[],
    };
    return NexoCard(
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 12,
          runSpacing: 2,
          children: [
            Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(b == null ? money(n!.value) : money(check.bankCents, currency),
                style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontFeatures: NexoTones.figures)),
          ]),
      if (details.isNotEmpty) Text(details, style: theme.textTheme.bodySmall),
      if (net != null && net != b!.grossCents)
        Text('Líquido: ${money(net, currency)}',
            style: theme.textTheme.bodySmall),
      for (final l in lines) ...[
        const SizedBox(height: 4),
        Text(l, style: theme.textTheme.bodySmall),
      ],
      if (check.state == HoldingState.missing ||
          check.state == HoldingState.value)
        const SizedBox(height: 10),
      if (check.state == HoldingState.missing)
        Wrap(spacing: 8, children: [
          FilledButton.tonal(
              onPressed: busy || currency != 'BRL' ? null : onBring,
              child: const Text('Trazer para o Nexo')),
          if (canLink)
            TextButton(
                onPressed: busy ? null : onLink,
                child: const Text('Já tenho no Nexo')),
          TextButton(
              onPressed: busy ? null : onIgnore,
              child: const Text('Não acompanhar')),
        ]),
      if (check.state == HoldingState.value)
        Wrap(spacing: 8, children: [
          FilledButton.tonal(
              onPressed: busy ? null : onUseValue,
              child: const Text('Usar o valor do banco')),
          TextButton(
              onPressed: busy ? null : onUndo, child: const Text('Desligar')),
        ]),
      if (check.state == HoldingState.ignored)
        Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
                onPressed: busy ? null : onUndo,
                child: const Text('Voltar a acompanhar'))),
    ]));
  }
}
