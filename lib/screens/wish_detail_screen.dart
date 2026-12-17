import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/models.dart';
import '../providers/app_provider.dart';
import '../services/wish_research.dart';
import '../theme/app_theme.dart';
import '../utils/finance_input.dart';
import '../utils/snackbar.dart';
import '../widgets/nexo_ui.dart';
import 'compare_purchase_screen.dart';

/// How a wish stands, in a few words, with its icon and color.
(String, IconData, Color) wishStatus(BuildContext context, WishReading r) =>
    switch (r.state) {
      WishState.search => (
          'Sem preço ainda',
          Icons.search_rounded,
          Theme.of(context).colorScheme.onSurfaceVariant
        ),
      WishState.stale => (
          'Preço antigo',
          Icons.history_rounded,
          NexoTones.warning(context)
        ),
      WishState.target => (
          'Chegou no alvo',
          Icons.check_circle_outline_rounded,
          NexoTones.income(context)
        ),
      WishState.low => (
          'Perto do menor',
          Icons.trending_down_rounded,
          NexoTones.income(context)
        ),
      WishState.high => (
          'Acima do costume',
          Icons.trending_up_rounded,
          NexoTones.expense(context)
        ),
      WishState.normal => (
          'Preço de costume',
          Icons.trending_flat_rounded,
          Theme.of(context).colorScheme.onSurfaceVariant
        ),
      WishState.learning => (
          'Poucos preços',
          Icons.hourglass_empty_rounded,
          Theme.of(context).colorScheme.onSurfaceVariant
        ),
    };

String wishDeadline(int days) => days < 0
    ? 'O prazo passou'
    : days == 0
        ? 'O prazo é hoje'
        : days == 1
            ? 'Falta 1 dia'
            : 'Faltam $days dias';

/// One wish: what was seen in the stores, whether today is a good day and
/// when each card would charge it.
class WishDetailScreen extends StatelessWidget {
  const WishDetailScreen({super.key, required this.id, required this.onEdit});
  final String id;
  final void Function(BuildContext, WishlistItem) onEdit;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final item = app.wishlist.where((w) => w.id == id).firstOrNull;
    if (item == null) {
      return Scaffold(
          appBar: AppBar(title: const Text('Desejo')),
          body: const Center(child: Text('Este item foi excluído.')));
    }
    final theme = Theme.of(context);
    final now = DateTime.now();
    final r = item.research;
    final reading = WishReading.of(r, (item.targetPrice * 100).round(), now);
    String cents(int v) =>
        formatShown(v / 100, app.settings.currency, app.settings.hideBalance);
    final (label, icon, color) = wishStatus(context, reading);
    final best = reading.best;
    final newest = r.prices.reversed.toList();
    return Scaffold(
      appBar: AppBar(title: Text(item.name), actions: [
        IconButton(
            tooltip: 'Editar',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => onEdit(context, item)),
      ]),
      floatingActionButton: FloatingActionButton.extended(
          onPressed: () => _priceSheet(context, item),
          icon: const Icon(Icons.add),
          label: const Text('Registrar preço')),
      body: ListView(padding: pagePadding(context, bottom: 100), children: [
        NexoCard(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: NexoSpace.sm, runSpacing: NexoSpace.xs, children: [
            NexoStatusTag(label: label, icon: icon, color: color),
            if (reading.daysLeft != null && !item.isPurchased)
              NexoStatusTag(
                  label: wishDeadline(reading.daysLeft!),
                  icon: Icons.event_outlined,
                  color: reading.daysLeft! <= 3
                      ? NexoTones.expense(context)
                      : theme.colorScheme.onSurfaceVariant),
          ]),
          const SizedBox(height: NexoSpace.md),
          Text(
              best == null
                  ? 'Nenhum preço recente'
                  : '${cents(best.total)} em ${best.store}',
              style: theme.textTheme.titleLarge),
          const SizedBox(height: NexoSpace.xs),
          Text(_advice(reading, cents), style: theme.textTheme.bodyMedium),
          if (r.must.isNotEmpty) ...[
            const SizedBox(height: NexoSpace.sm),
            Text('Precisa ter: ${r.must}', style: theme.textTheme.bodySmall),
          ],
          if (item.notes.isNotEmpty) ...[
            const SizedBox(height: NexoSpace.xs),
            Text(item.notes, style: theme.textTheme.bodySmall),
          ],
        ])),
        const SizedBox(height: NexoSpace.md),
        Row(children: [
          Expanded(
              child: NexoStatPill(
                  label: 'Alvo',
                  value: item.targetPrice > 0
                      ? formatShown(item.targetPrice, app.settings.currency,
                          app.settings.hideBalance)
                      : 'Sem alvo')),
          const SizedBox(width: NexoSpace.sm),
          Expanded(
              child: NexoStatPill(
                  label: 'Menor visto',
                  value: reading.lowest == null
                      ? '–'
                      : cents(reading.lowest!.total))),
          const SizedBox(width: NexoSpace.sm),
          Expanded(
              child: NexoStatPill(
                  label: 'De costume',
                  value: reading.usual == null ? '–' : cents(reading.usual!))),
        ]),
        if (r.prices.length > 1) ...[
          const SizedBox(height: NexoSpace.md),
          Semantics(
              label: 'Preços de ${ptDate(r.prices.first.date)} a '
                  '${ptDate(r.prices.last.date)}',
              child: NexoSparkline(
                  values: [for (final p in r.prices) p.total / 100])),
        ],
        if (!item.isPurchased) ...[
          const SizedBox(height: NexoSpace.md),
          _WhenToBuy(
              amount: best != null
                  ? best.total / 100
                  : item.targetPrice > 0
                      ? item.targetPrice
                      : 0,
              reading: reading,
              now: now),
        ],
        NexoSectionTitle('Preços vistos'),
        if (newest.isEmpty)
          const Text(
              'Anote aqui o que achar nas lojas, ou peça ao Claude: ele pesquisa, registra os preços e só mostra o que for novo.')
        else
          for (final p in newest)
            _PriceTile(item: item, price: p, cents: cents),
        const SizedBox(height: NexoSpace.md),
        Wrap(spacing: NexoSpace.sm, runSpacing: NexoSpace.sm, children: [
          OutlinedButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(
                    text:
                        'Pesquise "${item.name}" da minha lista de desejos do Nexo, registre os preços com frete e cupom e me diga só o que for novo.'));
                showAppSnackbar(context, 'Pedido copiado. Cole no Claude.');
              },
              icon: const Icon(Icons.copy_rounded, size: 18),
              label: const Text('Copiar pedido para o Claude')),
          OutlinedButton.icon(
              onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => ComparePurchaseScreen(
                          price: best != null
                              ? best.total / 100
                              : item.targetPrice > 0
                                  ? item.targetPrice
                                  : null))),
              icon: const Icon(Icons.compare_arrows_rounded, size: 18),
              label: const Text('Comparar formas de pagar')),
        ]),
      ]),
    );
  }

  static String _advice(WishReading r, String Function(int) cents) {
    final low = r.lowest;
    return switch (r.state) {
      WishState.search => 'Registre um preço para começar a comparar.',
      WishState.stale =>
        'O último preço tem mais de ${WishReading.freshDays} dias. O menor foi ${cents(low!.total)} em ${low.store}, em ${ptDate(low.date)}.',
      WishState.target =>
        'Está no preço que você queria. Confira o frete e o vendedor antes de pagar.',
      WishState.low =>
        'O menor que já apareceu foi ${cents(low!.total)}, em ${ptDate(low.date)}.',
      WishState.high =>
        'O de costume é ${cents(r.usual!)}. Se puder esperar, espere.',
      WishState.normal =>
        'O menor que já apareceu foi ${cents(low!.total)}, em ${ptDate(low.date)}.',
      WishState.learning =>
        'Com 4 preços em pelo menos ${WishReading.freshDays} dias dá para dizer se está barato.',
    };
  }

  static void _priceSheet(BuildContext context, WishlistItem item) =>
      showModalBottomSheet(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          showDragHandle: true,
          builder: (_) => _PriceSheet(item: item));
}

class _WhenToBuy extends StatelessWidget {
  const _WhenToBuy(
      {required this.amount, required this.reading, required this.now});
  final double amount;
  final WishReading reading;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final theme = Theme.of(context);
    String money(double v) =>
        formatShown(v, app.settings.currency, app.settings.hideBalance);
    final cards = WishCard.of(app.accounts, now);
    final left = app.monthlyRoom(now).left;
    if (amount <= 0) return const SizedBox.shrink();
    return NexoCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Melhor dia para pagar', style: theme.textTheme.titleMedium),
      const SizedBox(height: NexoSpace.sm),
      Text(left >= amount
          ? 'Cabe na sobra de um mês: ficam ${money(left - amount)}.'
          : left > 0
              ? 'Leva ${(amount / left).ceil()} meses da sua sobra (${money(left)} por mês).'
              : 'Hoje o mês não tem sobra: a compra sairia do que já está guardado.'),
      for (final c in cards) ...[
        const Divider(height: NexoSpace.lg),
        Text(c.card.name, style: theme.textTheme.titleSmall),
        const SizedBox(height: NexoSpace.xs),
        Text(!c.fits(amount)
            ? 'Não cabe no limite: restam ${money(c.free! < 0 ? 0 : c.free!)}.'
            : [
                if (c.dueToday != null)
                  'Comprando hoje, vence em ${ptDate(c.dueToday!)}.',
                if (c.dueNext != null)
                  if (reading.daysLeft == null ||
                      reading.daysLeft! >=
                          c.nextFrom.difference(now).inDays + 1)
                    'A partir de ${ptShortDate(c.nextFrom)}, só em ${ptDate(c.dueNext!)}.'
                  else
                    'A próxima fatura abre depois do seu prazo.',
              ].join(' ')),
      ],
    ]));
  }
}

class _PriceTile extends StatelessWidget {
  const _PriceTile(
      {required this.item, required this.price, required this.cents});
  final WishlistItem item;
  final WishPrice price;
  final String Function(int) cents;

  @override
  Widget build(BuildContext context) {
    final p = price;
    return ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text('${cents(p.total)} · ${p.store}'),
        subtitle: Text([
          ptDate(p.date),
          if (p.note.isNotEmpty) p.note,
          if (p.shipping > 0) 'frete ${cents(p.shipping)}',
          if (p.coupon > 0) 'cupom ${cents(p.coupon)}',
          if (p.byClaude) 'pelo Claude',
        ].join(' · ')),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (p.url.isNotEmpty)
            IconButton(
                tooltip: 'Abrir na loja',
                icon: const Icon(Icons.open_in_new_rounded),
                onPressed: () async {
                  final ok = await launchUrl(Uri.parse(p.url),
                      mode: LaunchMode.externalApplication);
                  if (!ok && context.mounted) {
                    showAppSnackbar(context, 'Não foi possível abrir a loja.');
                  }
                }),
          IconButton(
              tooltip: 'Excluir preço',
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: () async {
                final app = context.read<AppProvider>();
                final before = item.research;
                await app.updateWishlist(
                    item.copyWith(research: before.remove([p.id])));
                if (!context.mounted) return;
                showAppSnackbar(context, 'Preço excluído', onUndo: () async {
                  final now =
                      app.wishlist.where((w) => w.id == item.id).firstOrNull;
                  if (now != null) {
                    await app.updateWishlist(
                        now.copyWith(research: now.research.record([p])));
                  }
                });
              }),
        ]));
  }
}

class _PriceSheet extends StatefulWidget {
  const _PriceSheet({required this.item});
  final WishlistItem item;
  @override
  State<_PriceSheet> createState() => _PriceSheetState();
}

class _PriceSheetState extends State<_PriceSheet> {
  final _store = TextEditingController(),
      _price = TextEditingController(),
      _shipping = TextEditingController(),
      _coupon = TextEditingController(),
      _url = TextEditingController(),
      _note = TextEditingController();
  bool _tried = false, _saving = false;

  @override
  void dispose() {
    for (final c in [_store, _price, _shipping, _coupon, _url, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  int _cents(TextEditingController c) =>
      ((parseMoney(c.text) ?? 0) * 100).round();

  Future<void> _save() async {
    setState(() => _tried = true);
    if (_store.text.trim().isEmpty || _cents(_price) <= 0) return;
    if (_url.text.trim().isNotEmpty && WishPrice.safeUrl(_url.text).isEmpty) {
      return;
    }
    final app = context.read<AppProvider>();
    final done = await saveOnce(
        this, () => _saving, (v) => setState(() => _saving = v), () async {
      final now = DateTime.now();
      final item =
          app.wishlist.where((w) => w.id == widget.item.id).firstOrNull;
      if (item == null) return;
      await app.updateWishlist(item.copyWith(
          research: item.research.record([
        WishPrice(
            id: app.newId(),
            date: DateTime(now.year, now.month, now.day),
            store: _store.text.trim(),
            price: _cents(_price),
            shipping: _cents(_shipping),
            coupon: _cents(_coupon),
            url: WishPrice.safeUrl(_url.text),
            note: _note.text.trim())
      ])));
    });
    if (done && mounted) Navigator.pop(context);
  }

  Widget _money(TextEditingController c, String label, {String? error}) =>
      TextField(
          controller: c,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          textInputAction: TextInputAction.next,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
              labelText: label, prefixText: 'R\$ ', errorText: error));

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final total = (_cents(_price) + _cents(_shipping) - _cents(_coupon))
        .clamp(0, 1 << 52);
    return Padding(
        padding: EdgeInsets.fromLTRB(
            20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
              Text('Registrar preço',
                  style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 16),
              TextField(
                  controller: _store,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                      labelText: 'Loja',
                      errorText: _tried && _store.text.trim().isEmpty
                          ? 'Diga em qual loja.'
                          : null)),
              const SizedBox(height: 12),
              _money(_price, 'Preço',
                  error: _tried && _cents(_price) <= 0
                      ? 'Informe o preço.'
                      : null),
              const SizedBox(height: 12),
              _money(_shipping, 'Frete (opcional)'),
              const SizedBox(height: 12),
              _money(_coupon, 'Desconto do cupom (opcional)'),
              const SizedBox(height: 12),
              TextField(
                  controller: _note,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                      labelText: 'Modelo ou vendedor (opcional)')),
              const SizedBox(height: 12),
              TextField(
                  controller: _url,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(
                      labelText: 'Link (opcional)',
                      errorText: _tried &&
                              _url.text.trim().isNotEmpty &&
                              WishPrice.safeUrl(_url.text).isEmpty
                          ? 'O link começa com https://'
                          : null)),
              const SizedBox(height: 16),
              Text(
                  'Total: ${formatShown(total / 100, app.settings.currency, app.settings.hideBalance)}',
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 12),
              FilledButton(
                  onPressed: _saving ? null : _save,
                  child: const Text('Salvar')),
            ])));
  }
}
