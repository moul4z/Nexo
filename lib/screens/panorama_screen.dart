import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/app_provider.dart';
import '../services/panorama.dart';
import '../theme/app_theme.dart';
import '../utils/finance_input.dart';
import '../widgets/nexo_ui.dart';
import 'accounts_screen.dart';
import 'agenda_screen.dart';
import 'budget_screen.dart';
import 'investments_screen.dart';
import 'lended_screen.dart';
import 'loans_screen.dart';
import 'mei_screen.dart';
import 'month_review_screen.dart';
import 'notification_inbox_screen.dart';
import 'recurring_screen.dart';
import 'savings_screen.dart';
import 'wishlist_screen.dart';

Widget _areaScreen(String id) => switch (id) {
      'month' || 'late' => const RecurringScreen(),
      'cash' => const AgendaScreen(),
      'cards' => const AccountsScreen(),
      'emergency' || 'goals' => const BudgetScreen(),
      'debts' => const LoansScreen(),
      'lended' => const LendedScreen(),
      'investments' => const InvestmentsScreen(),
      'savings' => const SavingsScreen(),
      'mei' => const MeiScreen(),
      'wishes' => const WishlistScreen(),
      _ => const NotificationInboxScreen(),
    };

const _icons = <String, IconData>{
  'month': Icons.repeat,
  'cash': Icons.account_balance_wallet_outlined,
  'late': Icons.event_busy_outlined,
  'cards': Icons.credit_card_outlined,
  'emergency': Icons.health_and_safety_outlined,
  'debts': Icons.account_balance_outlined,
  'lended': Icons.handshake_outlined,
  'investments': Icons.trending_up_rounded,
  'goals': Icons.flag_outlined,
  'savings': Icons.savings_outlined,
  'mei': Icons.storefront_outlined,
  'wishes': Icons.star_outline_rounded,
  'review': Icons.inbox_outlined,
};

/// Every part of the person's money on one screen: what asks for attention
/// first, then what is fine, then what is not registered yet.
class PanoramaScreen extends StatefulWidget {
  const PanoramaScreen({super.key});
  @override
  State<PanoramaScreen> createState() => _PanoramaScreenState();
}

class _PanoramaScreenState extends State<PanoramaScreen> {
  Panorama? _shown;
  int? _revision;
  Object? _error;

  Future<void> _load(AppProvider app) async {
    final revision = _revision = app.revision;
    try {
      final p = await Panorama.load(app,
          money: (v) =>
              formatShown(v, app.settings.currency, app.settings.hideBalance));
      if (mounted && revision == _revision) {
        setState(() {
          _shown = p;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    if (_revision != app.revision) _load(app);
    final p = _shown;
    final theme = Theme.of(context);
    String money(double v) =>
        formatShown(v, app.settings.currency, app.settings.hideBalance);
    return Scaffold(
      appBar: AppBar(title: const Text('Panorama'), actions: [
        IconButton(
            tooltip: 'Mês em revisão',
            icon: const Icon(Icons.auto_stories_outlined),
            onPressed: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const MonthReviewScreen()))),
      ]),
      body: p == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : const Text('Não foi possível montar o panorama agora.'))
          : ListView(padding: pagePadding(context), children: [
              NexoCard(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text('Patrimônio', style: theme.textTheme.labelLarge),
                    Text(money(app.netWorthNow),
                        style: theme.textTheme.headlineSmall),
                    const SizedBox(height: NexoSpace.xs),
                    Text(
                        p.attention.isEmpty
                            ? 'Nada pede sua atenção agora.'
                            : '${ptCount(p.attention.length, 'ponto pede', 'pontos pedem')} sua atenção.',
                        style: theme.textTheme.bodyMedium),
                  ])),
              for (final (title, areas) in [
                ('Resolver', p.at(AreaLevel.act)),
                ('Dar uma olhada', p.at(AreaLevel.look)),
                ('Em dia', p.at(AreaLevel.good)),
                ('Ainda sem informação', p.at(AreaLevel.empty)),
              ])
                if (areas.isNotEmpty) ...[
                  const SizedBox(height: NexoSpace.lg),
                  NexoSectionTitle(title),
                  for (final a in areas)
                    Padding(
                        padding: const EdgeInsets.only(bottom: NexoSpace.sm),
                        child: _AreaTile(a)),
                ],
            ]),
    );
  }
}

class _AreaTile extends StatelessWidget {
  const _AreaTile(this.area);
  final PanoramaArea area;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = switch (area.level) {
      AreaLevel.act => NexoTones.expense(context),
      AreaLevel.look => NexoTones.warning(context),
      AreaLevel.good => NexoTones.income(context),
      AreaLevel.empty => theme.colorScheme.onSurfaceVariant,
    };
    return NexoCard(
        padding: EdgeInsets.zero,
        child: ListTile(
            leading: Icon(_icons[area.id], color: color),
            title: Text(area.title, style: theme.textTheme.labelLarge),
            subtitle:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(area.headline, style: theme.textTheme.titleMedium),
              if (area.detail.isNotEmpty) Text(area.detail),
            ]),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => _areaScreen(area.id)))));
  }
}
