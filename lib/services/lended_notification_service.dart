/// Compatibility adapter: the reminders of money lent and owed are planned
/// in FinancialReminders. This keeps the permission questions of the form
/// and clears what older versions scheduled.
library;

import 'platform_capabilities.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import '../models/models.dart';

class LendedNotificationService {
  // ── Singleton ────────────────────────────────────────────────────────────
  static final LendedNotificationService _instance =
      LendedNotificationService._();
  factory LendedNotificationService() => _instance;
  LendedNotificationService._();

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  // ── Initialization ──────────────────────────────────────────────────────

  /// Must be called once during app startup (in main(), after
  /// WidgetsFlutterBinding.ensureInitialized()). Registers the lended
  /// notification channel so it's immediately visible in system settings
  /// even before any reminder is ever scheduled.
  Future<void> initialize() async {
    if (!PlatformCapabilities.scheduledNotifications) return;
    if (_initialized) return;

    const androidSettings = AndroidInitializationSettings('ic_notification');
    await _plugin
        .initialize(const InitializationSettings(android: androidSettings));
    _initialized = true;
  }

  // ── Permissions ─────────────────────────────────────────────────────────

  /// Request POST_NOTIFICATIONS (Android 13+) and SCHEDULE_EXACT_ALARM
  /// (Android 12+). Returns true when the app can post notifications.
  Future<bool> requestPermissions() async {
    if (!PlatformCapabilities.scheduledNotifications) return false;
    await _ensureInit();
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (android == null) return false;

    final notifGranted =
        await android.requestNotificationsPermission() ?? false;
    if (notifGranted) await android.requestExactAlarmsPermission();
    return notifGranted;
  }

  /// Whether the app currently holds notification permission.
  Future<bool> hasPermission() async {
    if (!PlatformCapabilities.scheduledNotifications) return false;
    await _ensureInit();
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    return await android?.areNotificationsEnabled() ?? false;
  }

  // ── Scheduling ──────────────────────────────────────────────────────────

  Future<void> scheduleLendedReminder(
    LendedMoney l,
    String mainCurrency, {
    required String personName,
  }) =>
      cancelLendedReminder(l.id);

  /// Cancel the lended reminder for [lendedId].
  Future<void> cancelLendedReminder(String lendedId) async {
    if (!PlatformCapabilities.scheduledNotifications) return;
    await _ensureInit();
    await _plugin.cancel(_notifId(lendedId));
  }

  Future<void> rescheduleAllLended(
    List<LendedMoney> lended,
    String mainCurrency, {
    String Function(String personId)? personNameOf,
  }) async {
    for (final l in lended) {
      await cancelLendedReminder(l.id);
    }
  }

  /// Stable positive int ID for lended notifications.
  /// Uses a 'lended_' prefix to guarantee it never collides with recurring
  /// payment notification IDs even if the underlying UUIDs matched.
  int _notifId(String lendedId) => 'lended_$lendedId'.hashCode & 0x7FFFFFFF;

  Future<void> _ensureInit() async {
    if (!_initialized) await initialize();
  }
}
