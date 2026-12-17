// lib/screens/main_shell.dart
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import '../services/diagnostics.dart';
import '../investments/investment_repository.dart';
import '../services/auto_backup.dart';
import '../services/ledger_audit.dart';
import 'package:provider/provider.dart';
import '../providers/app_provider.dart';
import 'finance_home_screen.dart';
import 'recurring_screen.dart';
import 'accounts_screen.dart';
import 'budget_screen.dart';
import 'more_screen.dart';
import '../utils/haptics.dart';
import 'analysis_screen.dart';
import 'agenda_screen.dart';
import 'transaction_search_screen.dart';
import 'settings_screen.dart';
import 'statement_import_screen.dart';
import 'investments_screen.dart';
import 'add_transaction_screen.dart';
import '../widgets/nexo_brand.dart';
import '../widgets/command_palette.dart';
import '../services/nexo_security.dart';
import '../services/bank_snapshots.dart';
import '../services/pluggy_inbox.dart';
import 'package:flutter/services.dart';

class MainShell extends StatefulWidget {
  const MainShell({super.key});
  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> with WidgetsBindingObserver {
  // Keep internal route IDs stable for Home shortcuts and desktop navigation.
  // Hoje · Extrato · Orçamento · Investir · Mais. Accounts and cards open
  // from the balance card on Hoje and from Mais.
  static const _mobileTabs = [0, 8, 4, 11, 5];
  int _index = 0;
  final searchFocus = FocusNode();
  AppProvider? _app;
  final Set<int> _visited = {0};
  Widget get _body {
    _visited.add(_index);
    return IndexedStack(index: _index, children: [
      for (var i = 0; i < _screens.length; i++)
        _visited.contains(i) ? _screens[i] : const SizedBox.shrink(),
    ]);
  }

  List<Widget> get _screens => [
        FinanceHomeScreen(),
        // Slot 1 was the legacy Despesas list; it stays so the other tab
        // numbers keep their meaning. Nothing navigates here.
        SizedBox.shrink(),
        RecurringScreen(),
        AccountsScreen(),
        BudgetScreen(),
        MoreScreen(),
        AnalysisScreen(),
        AgendaScreen(),
        TransactionSearchScreen(searchFocus: searchFocus, autofocus: false),
        SettingsScreen(),
        StatementImportScreen(),
        InvestmentsScreen(active: _index == 11),
      ];

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleDesktopKey);
    WidgetsBinding.instance.addObserver(this);
    _refreshBank();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshBank();
  }

  /// Bank data arrives on opening the app, not only in "Para revisar". The
  /// daily copy of the database is made then too (never in tests).
  Future<void> _refreshBank() async {
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      unawaited(AutoBackup.runIfDue());
      unawaited(LedgerAudit.runIfDue());
      // Trades whose settlement day came leave pending (Investir).
      final app = context.read<AppProvider>();
      unawaited(InvestmentRepository().settleDue().then((n) {
        if (n > 0) return app.refreshInvestmentCash();
      }, onError: (Object e) => Diagnostics.note('liquidação', e)));
    }
    final pluggy = PluggyInbox.instance;
    if (pluggy == null || !await pluggy.refreshInBackground()) return;
    await BankSnapshots.load(force: true);
  }

  bool _handleDesktopKey(KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    if (!mounted ||
        event is! KeyDownEvent ||
        !keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed ||
        keyboard.isShiftPressed ||
        MediaQuery.sizeOf(context).width < 900 ||
        !_canUseShortcut) {
      return false;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyN) {
      Navigator.push(context,
          MaterialPageRoute(builder: (_) => const AddTransactionScreen()));
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyK) {
      showCommandPalette(context);
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyF) {
      _app!.tabIndexNotifier.value = 8;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) searchFocus.requestFocus();
      });
      return true;
    }
    return false;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = context.read<AppProvider>();
    if (_app != app) {
      _app?.tabIndexNotifier.removeListener(_onTabChange);
      _app = app;
      app.tabIndexNotifier.addListener(_onTabChange);
    }
    if (_index != app.tabIndexNotifier.value) {
      _index = app.tabIndexNotifier.value;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_handleDesktopKey);
    searchFocus.dispose();
    _app?.tabIndexNotifier.removeListener(_onTabChange);
    super.dispose();
  }

  void _onTabChange() {
    final app = context.read<AppProvider>();
    if (_index != app.tabIndexNotifier.value && mounted) {
      setState(() {
        _index = app.tabIndexNotifier.value;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.sizeOf(context).width >= 900) {
      return Scaffold(
          body: Row(children: [
        SizedBox(
            width: 220,
            child: SafeArea(
                child: ListView(children: [
              Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 24, 16),
                  child: Row(children: [
                    const NexoMark(size: 32),
                    const SizedBox(width: NexoSpace.sm),
                    Text('Nexo',
                        style: Theme.of(context).textTheme.headlineSmall),
                  ])),
              for (final entry in const [
                (0, 'Hoje', Icons.today_outlined),
                (8, 'Extrato', Icons.receipt_long_outlined),
                (4, 'Orçamento', Icons.pie_chart_outline),
                (3, 'Contas e cartões', Icons.account_balance_wallet_outlined),
                (11, 'Investir', Icons.show_chart),
                (2, 'Recorrentes', Icons.repeat),
                (6, 'Análises', Icons.bar_chart),
                (7, 'Agenda', Icons.event_note),
                (10, 'Importar', Icons.upload_file_outlined),
                (9, 'Configurações', Icons.settings_outlined),
                (5, 'Mais', Icons.more_horiz),
              ])
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: ListTile(
                      dense: true,
                      visualDensity: const VisualDensity(vertical: -1),
                      selected: _index == entry.$1,
                      selectedTileColor: Theme.of(context)
                          .colorScheme
                          .primary
                          .withValues(alpha: .12),
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 12),
                      horizontalTitleGap: 12,
                      leading: Icon(entry.$3, size: 20),
                      title: Text(entry.$2,
                          style: Theme.of(context).textTheme.labelLarge),
                      onTap: () => context
                          .read<AppProvider>()
                          .tabIndexNotifier
                          .value = entry.$1),
                ),
              const Divider(),
              Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                      'Ctrl+N  Novo lançamento\nCtrl+K  Buscar ou fazer\nCtrl+F  Extrato',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color:
                              Theme.of(context).colorScheme.onSurfaceVariant))),
            ]))),
        const VerticalDivider(width: 1),
        Expanded(child: _body),
      ]));
    }
    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        final app = context.read<AppProvider>();
        if (app.isTransactionSelectionMode) return;
        setState(() {
          _index = 0;
          app.tabIndexNotifier.value = 0;
        });
      },
      child: Scaffold(
        extendBody: false,
        body: _body,
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(40),
              child: NavigationBarTheme(
                data: NavigationBarThemeData(
                  height: 72,
                  indicatorShape: const StadiumBorder(),
                  iconTheme: WidgetStateProperty.resolveWith((states) {
                    return IconThemeData(
                      size: 24,
                      color: states.contains(WidgetState.selected)
                          ? Theme.of(context).colorScheme.primary
                          : Theme.of(context).colorScheme.onSurfaceVariant,
                    );
                  }),
                ),
                // Five labels share the width: past 1.15 they would break.
                child: MediaQuery.withClampedTextScaling(
                    maxScaleFactor: 1.15,
                    child: NavigationBar(
                      labelBehavior:
                          NavigationDestinationLabelBehavior.alwaysShow,
                      selectedIndex: _mobileTabs.contains(_index)
                          ? _mobileTabs.indexOf(_index)
                          : _index == 1
                              ? 1
                              : 4,
                      animationDuration: const Duration(milliseconds: 120),
                      onDestinationSelected: (i) {
                        FocusScope.of(context).unfocus();
                        AppHaptics.tap(context, HapticStrength.selection);
                        final app = context.read<AppProvider>();
                        setState(() {
                          _index = _mobileTabs[i];
                          app.tabIndexNotifier.value = _index;
                        });
                      },
                      destinations: [
                        const NavigationDestination(
                            icon: Icon(Icons.today_outlined),
                            selectedIcon: Icon(Icons.today),
                            label: 'Hoje'),
                        const NavigationDestination(
                            icon: Icon(Icons.receipt_long_outlined),
                            selectedIcon: Icon(Icons.receipt_long),
                            label: 'Extrato'),
                        NavigationDestination(
                            icon: const Icon(Icons.pie_chart_outline),
                            selectedIcon: const Icon(Icons.pie_chart),
                            tooltip: 'Orçamento',
                            // The longest word does not fit a fifth of a
                            // very narrow screen.
                            label: MediaQuery.sizeOf(context).width < 350
                                ? 'Limites'
                                : 'Orçamento'),
                        const NavigationDestination(
                            icon: Icon(Icons.show_chart),
                            selectedIcon: Icon(Icons.insights),
                            label: 'Investir'),
                        NavigationDestination(
                            icon: const Icon(Icons.more_horiz_outlined),
                            selectedIcon: const Icon(Icons.more_horiz),
                            label: 'Mais'),
                      ],
                    )),
              ),
            ),
          ),
        ),
      ),
    );
  }

  bool get _canUseShortcut =>
      ModalRoute.of(context)?.isCurrent == true &&
      NexoSecurity.instance.ready &&
      !NexoSecurity.instance.locked &&
      !NexoSecurity.instance.storageError;
}

class FadeIndexedStack extends StatefulWidget {
  final int index;
  final List<Widget> children;
  final Duration duration;

  const FadeIndexedStack({
    super.key,
    required this.index,
    required this.children,
    this.duration = const Duration(milliseconds: 250),
  });

  @override
  State<FadeIndexedStack> createState() => _FadeIndexedStackState();
}

class _FadeIndexedStackState extends State<FadeIndexedStack>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration);
    _controller.forward();
  }

  @override
  void didUpdateWidget(FadeIndexedStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index != oldWidget.index) {
      _controller.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _controller,
      child: IndexedStack(
        index: widget.index,
        children: widget.children,
      ),
    );
  }
}
