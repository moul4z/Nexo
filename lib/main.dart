// lib/main.dart
import 'dart:async';
import 'dart:ui' show PlatformDispatcher;
import 'package:intl/intl.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'database/db_helper.dart' show NewerDatabaseException;
import 'providers/app_provider.dart';
import 'services/diagnostics.dart';
import 'services/budget_notification_service.dart';
import 'services/daily_reminder_service.dart';
import 'l10n/app_localizations.dart';
import 'theme/app_theme.dart';
import 'screens/main_shell.dart';
import 'screens/onboarding_screen.dart';
import 'screens/add_transaction_screen.dart';
import 'screens/notification_inbox_screen.dart';
import 'services/notification_service.dart';
import 'services/lended_notification_service.dart';
import 'services/quick_add_service.dart';
import 'services/loan_reminder_service.dart';
import 'services/credit_reminder_service.dart';
import 'services/finance_bootstrap_service.dart';
import 'services/nexo_security.dart';
import 'services/financial_reminders.dart';
import 'widgets/security_gate.dart';
import 'services/desktop_profile.dart';
import 'services/desktop_window.dart';
import 'screens/agenda_screen.dart';
import 'screens/month_review_screen.dart';
import 'sync/supabase_auth.dart';
import 'sync/sync_config.dart';
import 'sync/sync_controller.dart';
import 'services/pluggy_inbox.dart';
import 'services/bank_notices.dart';
import 'sync/mcp_connectors.dart';
import 'sync/assistant_commands.dart';
import 'services/receipt_scan_mlkit.dart';
import 'investments/foreign_quotes.dart';
import 'sync/claude_queue.dart';
import 'sync/claude_queue_runner.dart';

final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

void main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  _recordUncaughtErrors();
  // A headless pass of the assistant's queue may be writing: wait for it
  // before this isolate opens the database.
  await ClaudeQueue.waitForHeadless();
  wireReceiptScan();
  try {
    await DesktopProfile.initialize(arguments);
    await startNexo();
  } catch (e) {
    Diagnostics.note('abertura', e);
    final newer = e is NewerDatabaseException;
    runApp(MaterialApp(
        home: Scaffold(
            body: Center(
                child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.folder_off_outlined, size: 48),
        const Text('Não foi possível abrir o Nexo.'),
        Text(
            newer
                ? 'Seus dados foram gravados por uma versão mais nova do Nexo. Atualize o app neste aparelho. Nada foi alterado nem apagado.'
                : 'Confira espaço e permissão na pasta de dados. Nenhum banco foi apagado. Feche outras janelas do Nexo e tente novamente.',
            textAlign: TextAlign.center),
        FilledButton(
            onPressed: () => main(arguments),
            child: const Text('Tentar novamente')),
      ]),
    )))));
  }
}

/// A failure outside any `try` (a widget that throws while building, an
/// unawaited future) used to vanish. It is counted in Ajuda › Diagnóstico,
/// without numbers, and still reaches Flutter's own handler.
void _recordUncaughtErrors() {
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    Diagnostics.note('interface', details.exceptionAsString());
    previous?.call(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    Diagnostics.note('app', error);
    return false; // not handled: the platform still reports it
  };
}

Future<void> startNexo() async {
  Intl.defaultLocale = 'pt_BR';
  await initializeDateFormatting('pt_BR');
  await NotificationService().initialize();
  await LendedNotificationService().initialize();
  await BudgetNotificationService().initialize();
  await DailyReminderService().initialize();
  await LoanReminderService().initialize();
  await CreditReminderService().initialize();

  final provider = AppProvider();
  await NexoSecurity.instance.load();
  await provider.load();
  await DesktopWindow.start();
  await FinanceBootstrapService.apply(provider);
  final syncConfig = SyncConfig.current;
  SupabaseAuth.app = syncConfig == null ? null : SupabaseAuth(syncConfig);
  SyncController.instance = SyncController.forApp(
      syncConfig, SupabaseAuth.app, provider.reloadFromStorage,
      real: !DesktopProfile.isTest);
  // Open Finance reads real bank data: never in a test profile. The
  // assistant does work there, on the synthetic dataset the server allows.
  if (syncConfig != null) {
    if (!DesktopProfile.isTest) {
      PluggyInbox.instance =
          PluggyInbox(SupabasePluggyRemote(syncConfig, SupabaseAuth.app!));
    }
    McpConnectors.instance = McpConnectors(syncConfig, SupabaseAuth.app!);
    SupabaseForeignQuotes.instance =
        SupabaseForeignQuotes(syncConfig, SupabaseAuth.app!);
    wireAssistant(provider, syncConfig);
    ClaudeQueue.listen(runQueueInApp);
  }
  // Never blocks opening the app: offline or signed out just waits.
  unawaited(SyncController.instance?.start().then((_) => _queueInBackground()));
  NexoSecurity.instance.addListener(provider.updateHomeWidgets);
  provider
      .addListener(() => FinancialReminders.instance.requestRefresh(provider));
  provider.addListener(() => unawaited(provider.applyEmergencyPlan()));
  FinancialReminders.instance.requestRefresh(provider);

  runApp(
    ChangeNotifierProvider.value(
      value: provider,
      child: const NexoApp(),
    ),
  );
}

/// The phone checks the assistant's queue with the app closed: every 15
/// minutes and, with Firebase configured, as soon as the server asks.
Future<void> _queueInBackground() async {
  final sync = SyncController.instance;
  if (!ClaudeQueue.supported || sync == null || !sync.bound) return;
  await ClaudeQueue.schedule();
  final remote = AssistantCommands.instance?.remote;
  if (remote is! SupabaseAssistantRemote) return;
  try {
    await ClaudeQueue.registerPush(sync.datasetId!, sync.deviceId!,
        (token) => remote.registerPush(sync.datasetId!, sync.deviceId!, token));
  } catch (_) {
    // A server without the 1.17.0 migration: the 15-minute check remains.
  }
}

/// Entry point of the headless engine started by `NexoBackground.kt`.
@pragma('vm:entry-point')
Future<void> nexoBackgroundQueue() async {
  WidgetsFlutterBinding.ensureInitialized();
  Map<String, Object?> result;
  try {
    final source =
        await ClaudeQueue.channel.invokeMethod<String>('source') ?? 'periodic';
    result = (await runHeadlessQueue(source)).toJson();
  } catch (e) {
    result = {'error': '${e.runtimeType}'};
  }
  await ClaudeQueue.channel.invokeMethod<void>('done', result);
}

class NexoApp extends StatefulWidget {
  const NexoApp({super.key});

  @override
  State<NexoApp> createState() => _NexoAppState();
}

class _NexoAppState extends State<NexoApp> {
  StreamSubscription<String?>? _quickAddSub;
  StreamSubscription<String>? _reminderSub;

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final initialRoute = await QuickAddService.instance.getInitialRoute();
      if (initialRoute == QuickAddService.routeQuickAdd) {
        _pushQuickAdd();
      } else if (initialRoute == 'notification_inbox') {
        _pushInbox();
      } else if (initialRoute == 'agenda') {
        _pushAgenda();
      }
    });

    void open(String route) {
      if (route == weeklyReviewRoute) {
        _pushWeeklyReview();
      } else if (route.startsWith(BankNotices.inboxRoute)) {
        _pushInbox(day: BankNotices.dayOf(route));
      }
    }

    _reminderSub = FinancialReminders.instance.routes.listen(open);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final route = await FinancialReminders.instance.listenToTaps();
      if (route != null) open(route);
    });

    _quickAddSub = QuickAddService.instance.routeStream.listen((route) {
      if (route == QuickAddService.routeQuickAdd) {
        _pushQuickAdd();
      } else if (route == 'notification_inbox') {
        _pushInbox();
      } else if (route == 'agenda') {
        _pushAgenda();
      }
    });
  }

  void _pushAgenda() {
    if (!mounted || !context.read<AppProvider>().settings.onboarded) return;
    rootNavigatorKey.currentState
        ?.push(MaterialPageRoute(builder: (_) => const AgendaScreen()));
  }

  void _pushQuickAdd() {
    final app = context.read<AppProvider>();
    if (!app.settings.onboarded) return;

    rootNavigatorKey.currentState?.push(
      NexoSlideUpRoute(builder: (_) => const AddTransactionScreen()),
    );
  }

  /// The review is computed on screen from local data; the notification
  /// itself never carries amounts. The security gate still applies.
  void _pushWeeklyReview() {
    if (!mounted || !context.read<AppProvider>().settings.onboarded) return;
    rootNavigatorKey.currentState
        ?.push(MaterialPageRoute(builder: (_) => const MonthReviewScreen()));
  }

  void _pushInbox({DateTime? day}) {
    if (!mounted || !context.read<AppProvider>().settings.onboarded) return;
    rootNavigatorKey.currentState?.push(
        MaterialPageRoute(builder: (_) => NotificationInboxScreen(day: day)));
  }

  @override
  void dispose() {
    _quickAddSub?.cancel();
    _reminderSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settingsRecord = context.select<AppProvider,
        (bool, String, String, String, String, bool, bool)>((app) {
      final s = app.settings;
      return (
        s.dynamicColorEnabled,
        s.languageCode,
        s.themeMode,
        s.themeSeed,
        s.appFont,
        s.amoledSurfaces,
        s.onboarded
      );
    });

    final usesDynamic = settingsRecord.$1;
    final themeMode = settingsRecord.$3;
    final themeSeed = settingsRecord.$4;
    final appFont = settingsRecord.$5;
    final amoledSurfaces = settingsRecord.$6;
    final onboarded = settingsRecord.$7;

    return DynamicColorBuilder(
      builder: (ColorScheme? lightDynamic, ColorScheme? darkDynamic) {
        final view = View.of(context);
        final mediaQueryData = MediaQueryData.fromView(view);

        return MediaQuery(
          data: mediaQueryData,
          child: MaterialApp(
            title: 'Nexo',
            navigatorKey: rootNavigatorKey,
            debugShowCheckedModeBanner: false,
            builder: (context, child) => DesktopProfile.isTest
                ? Banner(
                    message: DesktopProfile.testName.isEmpty
                        ? 'TESTE LOCAL'
                        : 'TESTE ${DesktopProfile.testName.toUpperCase()}',
                    location: BannerLocation.topEnd,
                    child: SecurityGate(child: child!))
                : SecurityGate(child: child!),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('pt'),
            themeMode: resolveThemeMode(themeMode),
            theme: buildTheme(
              seed: themeSeed,
              dark: false,
              appFont: appFont,
              dynamicScheme: usesDynamic ? lightDynamic : null,
            ),
            darkTheme: buildTheme(
              seed: themeSeed,
              dark: true,
              amoled: amoledSurfaces,
              appFont: appFont,
              dynamicScheme: usesDynamic ? darkDynamic : null,
            ),
            home: onboarded ? const MainShell() : const OnboardingScreen(),
          ),
        );
      },
    );
  }
}
