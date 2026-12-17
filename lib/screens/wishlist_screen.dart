import '../utils/finance_input.dart';
// lib/screens/wishlist_screen.dart
import 'package:flutter/material.dart';
import '../utils/snackbar.dart';
import '../l10n/app_localizations.dart';
import 'package:provider/provider.dart';
import '../providers/app_provider.dart';
import '../models/models.dart';
import '../theme/app_theme.dart';
import '../widgets/shared_widgets.dart';
import '../utils/haptics.dart';
import '../widgets/nexo_ui.dart';
import '../services/wish_research.dart';
import 'wish_detail_screen.dart';

class WishlistScreen extends StatelessWidget {
  const WishlistScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final l10n = AppLocalizations.of(context)!;
    String fmt(double v) =>
        formatShown(v, app.settings.currency, app.settings.hideBalance);

    // What was bought goes to the end; the rest keeps its order.
    final items = [
      ...app.wishlist.where((w) => !w.isPurchased),
      ...app.wishlist.where((w) => w.isPurchased),
    ];
    return Scaffold(
      appBar: AppBar(
        actions: [
          IconButton(
              tooltip: 'Novo desejo',
              icon: const Icon(Icons.add),
              onPressed: () {
                AppHaptics.tap(context, HapticStrength.light);
                _openSheet(context);
              }),
        ],
        title: Text(l10n.wishlist_wishlist,
            style: TextStyle(fontWeight: FontWeight.w600)),
      ),
      body: app.wishlist.isEmpty
          ? EmptyState(
              icon: Icons.star_outline_rounded,
              message: l10n.wishlist_noItems,
              subMessage: l10n.wishlist_noItemsSub,
              action: 'Adicionar desejo',
              onAction: () => _openSheet(context))
          : ListView.builder(
              padding: pagePadding(context, bottom: 100),
              itemCount: items.length,
              itemBuilder: (_, i) => _WishCard(item: items[i], fmt: fmt),
            ),
    );
  }

  static void _openSheet(BuildContext ctx, {WishlistItem? existing}) {
    showModalBottomSheet(
      context: ctx,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _WishSheet(existing: existing),
    );
  }
}

class _WishCard extends StatelessWidget {
  final WishlistItem item;
  final String Function(double) fmt;
  const _WishCard({required this.item, required this.fmt});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final reading = WishReading.of(
        item.research, (item.targetPrice * 100).round(), DateTime.now());
    final (label, icon, color) = wishStatus(context, reading);
    final best = reading.best;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        leading: IconButton(
            tooltip: item.isPurchased
                ? 'Marcar como não comprado'
                : 'Marcar como comprado',
            isSelected: item.isPurchased,
            icon: Icon(Icons.circle_outlined, color: cs.onSurfaceVariant),
            selectedIcon: Icon(Icons.check_circle_outline_rounded,
                color: NexoTones.income(context)),
            onPressed: () => context
                .read<AppProvider>()
                .updateWishlist(item.copyWith(isPurchased: !item.isPurchased))),
        title: Text(item.name,
            style: TextStyle(
                fontWeight: FontWeight.w600,
                decoration:
                    item.isPurchased ? TextDecoration.lineThrough : null)),
        subtitle:
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              [
                if (best != null) '${fmt(best.total / 100)} em ${best.store}',
                if (item.targetPrice > 0) 'alvo ${fmt(item.targetPrice)}',
                'prioridade ${switch (item.priority) {
                  'high' => 'alta',
                  'low' => 'baixa',
                  _ => 'média'
                }}',
              ].join(' · '),
              style: TextStyle(
                  fontFeatures: NexoTones.figures,
                  fontSize: 12,
                  color: cs.onSurfaceVariant)),
          if (!item.isPurchased)
            Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Wrap(spacing: 8, runSpacing: 4, children: [
                  NexoStatusTag(label: label, icon: icon, color: color),
                  if (reading.daysLeft != null)
                    NexoStatusTag(
                        label: wishDeadline(reading.daysLeft!),
                        icon: Icons.event_outlined,
                        color: reading.daysLeft! <= 3
                            ? NexoTones.expense(context)
                            : cs.onSurfaceVariant),
                ])),
        ]),
        onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
                builder: (_) => WishDetailScreen(
                    id: item.id,
                    onEdit: (context, item) =>
                        WishlistScreen._openSheet(context, existing: item)))),
        trailing: PopupMenuButton<String>(
            tooltip: 'Ações do desejo',
            onSelected: (v) async {
              if (v == 'edit') {
                return WishlistScreen._openSheet(context, existing: item);
              }
              if (!await showDeleteConfirm(context, item.name) ||
                  !context.mounted) {
                return;
              }
              final undo = await context
                  .read<AppProvider>()
                  .deleteWishlistWithUndo(item.id);
              if (context.mounted) {
                showAppSnackbar(context, 'Excluído: ${item.name}',
                    onUndo: undo);
              }
            },
            itemBuilder: (_) => const [
                  PopupMenuItem(value: 'edit', child: Text('Editar')),
                  PopupMenuItem(value: 'delete', child: Text('Excluir')),
                ]),
      ),
    );
  }
}

class _WishSheet extends StatefulWidget {
  final WishlistItem? existing;
  const _WishSheet({this.existing});
  @override
  State<_WishSheet> createState() => _WishSheetState();
}

class _WishSheetState extends State<_WishSheet> {
  final _nameCtrl = TextEditingController();
  final _priceCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  final _mustCtrl = TextEditingController();
  DateTime? _deadline;
  String _priority = 'medium';
  bool _submitted = false;
  bool _saving = false;

  bool get isEdit => widget.existing != null;

  /// Typed, but not a price. Empty is fine: the target is optional.
  bool get _badPrice =>
      _priceCtrl.text.trim().isNotEmpty &&
      (parseMoney(_priceCtrl.text) ?? 0) <= 0;

  Future<void> _pickDeadline() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
        context: context,
        initialDate:
            _deadline != null && _deadline!.isAfter(now) ? _deadline! : now,
        firstDate: DateTime(now.year, now.month, now.day),
        lastDate: DateTime(now.year + 5, 12, 31));
    if (picked != null && mounted) setState(() => _deadline = picked);
  }

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e != null) {
      _nameCtrl.text = e.name;
      if (e.targetPrice > 0) {
        _priceCtrl.text = e.targetPrice.toStringAsFixed(2).replaceAll('.', ',');
      }
      _mustCtrl.text = e.research.must;
      _deadline = e.research.deadline;
      _notesCtrl.text = e.notes;
      _priority = e.priority;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _priceCtrl.dispose();
    _notesCtrl.dispose();
    _mustCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() => _submitted = true);
    if (_nameCtrl.text.trim().isEmpty || _badPrice) return;
    final price = parseMoney(_priceCtrl.text) ?? 0;
    WishResearch research(WishResearch r) => r.copyWith(
        deadline: _deadline,
        clearDeadline: _deadline == null,
        must: _mustCtrl.text.trim());
    final app = context.read<AppProvider>();
    final done = await saveOnce(
        this, () => _saving, (v) => setState(() => _saving = v), () async {
      if (isEdit) {
        // The prices may have changed while this was open.
        final now =
            app.wishlist.where((w) => w.id == widget.existing!.id).firstOrNull;
        await app.updateWishlist((now ?? widget.existing!).copyWith(
          name: _nameCtrl.text.trim(),
          research: research((now ?? widget.existing!).research),
          targetPrice: price,
          priority: _priority,
          notes: _notesCtrl.text.trim(),
        ));
      } else {
        await app.addWishlist(WishlistItem(
          id: app.newId(),
          name: _nameCtrl.text.trim(),
          targetPrice: price,
          priority: _priority,
          notes: _notesCtrl.text.trim(),
          research: research(const WishResearch()),
        ));
      }
    });
    if (done && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final l10n = AppLocalizations.of(context)!;
    final sym = currencyInfo(app.settings.currency).symbol;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16, left: 20, right: 20, top: 20),
      child: SingleChildScrollView(
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                  isEdit
                      ? l10n.wishlist_editItem
                      : l10n.wishlist_addWishlistItem,
                  style: Theme.of(context)
                      .textTheme
                      .titleLarge
                      ?.copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: 16),
              TextField(
                controller: _nameCtrl,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: l10n.wishlist_itemName,
                  prefixIcon: const Icon(Icons.star_outline_rounded),
                  errorText: _submitted && _nameCtrl.text.trim().isEmpty
                      ? l10n.error_required
                      : null,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _priceCtrl,
                textInputAction: TextInputAction.next,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Preço alvo (opcional)',
                  helperText:
                      'O Nexo avisa quando aparecer por esse valor, com frete e cupom.',
                  helperMaxLines: 2,
                  prefixText: '$sym ',
                  errorText: _submitted && _badPrice
                      ? 'Digite um valor maior que zero.'
                      : null,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                  controller: _mustCtrl,
                  maxLength: 200,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                      labelText: 'O que precisa ter (opcional)',
                      hintText: 'Ex.: microfone bom, entrega rápida',
                      prefixIcon: Icon(Icons.checklist_rounded))),
              ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.event_outlined),
                  title: const Text('Comprar até'),
                  subtitle: Text(
                      _deadline == null ? 'Sem prazo' : ptDate(_deadline!)),
                  onTap: _pickDeadline,
                  trailing: _deadline == null
                      ? null
                      : IconButton(
                          tooltip: 'Tirar o prazo',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => setState(() => _deadline = null))),
              const SizedBox(height: 14),
              Text(l10n.wishlist_priority,
                  style: Theme.of(context).textTheme.labelMedium),
              const SizedBox(height: 8),
              Row(children: [
                for (final p in [
                  ('low', l10n.wishlist_priorityLow, 0xFF2E7D32),
                  ('medium', l10n.wishlist_priorityMedium, 0xFFE65100),
                  ('high', l10n.wishlist_priorityHigh, 0xFFC62828)
                ])
                  Expanded(
                      child: Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: GestureDetector(
                      onTap: () => setState(() => _priority = p.$1),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 100),
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        decoration: BoxDecoration(
                            color: _priority == p.$1
                                ? Color(p.$3)
                                : Color(p.$3).withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(10)),
                        child: Center(
                            child: Text(p.$2,
                                style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    color: _priority == p.$1
                                        ? Theme.of(context)
                                            .colorScheme
                                            .onPrimary
                                        : Color(p.$3)))),
                      ),
                    ),
                  )),
              ]),
              const SizedBox(height: 12),
              TextField(
                  controller: _notesCtrl,
                  maxLines: 2,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                      labelText: l10n.wishlist_notesOptional,
                      prefixIcon: const Icon(Icons.sticky_note_2_outlined))),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _saving
                    ? null
                    : () {
                        AppHaptics.tap(context, HapticStrength.light);
                        _submit();
                      },
                style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(28))),
                child: Text(
                    isEdit ? l10n.wishlist_saveChanges : l10n.wishlist_addItem),
              ),
            ]),
      ),
    );
  }
}
