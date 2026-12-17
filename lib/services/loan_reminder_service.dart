import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import '../models/models.dart';
import 'platform_capabilities.dart';

/// Compatibility adapter: loan instalments are planned in
/// FinancialReminders. This clears what older versions scheduled.
class LoanReminderService {
  static final LoanReminderService _instance = LoanReminderService._();
  factory LoanReminderService() => _instance;
  LoanReminderService._();

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  Future<void> initialize() async {
    if (!PlatformCapabilities.scheduledNotifications) return;
    if (_initialized) return;
    const androidSettings = AndroidInitializationSettings('ic_notification');
    await _plugin
        .initialize(const InitializationSettings(android: androidSettings));
    _initialized = true;
  }

  Future<void> _ensureInit() async {
    if (!_initialized) await initialize();
  }

  Future<bool> hasPermission() async {
    await _ensureInit();
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    return (await android?.areNotificationsEnabled()) ?? false;
  }

  int _notifId(String loanId) {
    var hash = 0;
    for (var i = 0; i < loanId.length; i++) {
      hash = 31 * hash + loanId.codeUnitAt(i);
    }
    return (hash & 0x7FFFFFFF) +
        1000000; // offset distinct from credit, recurring, lended
  }

  Future<void> scheduleReminder(Loan l) => cancelReminder(l.id);

  Future<void> cancelReminder(String loanId) async {
    if (!PlatformCapabilities.scheduledNotifications) return;
    await _ensureInit();
    await _plugin.cancel(_notifId(loanId));
  }

  Future<void> rescheduleAllLoans(List<Loan> loans, String mainCurrency) async {
    for (final l in loans) {
      await cancelReminder(l.id);
    }
  }
}
