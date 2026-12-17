package com.ma.expensy

import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import io.flutter.embedding.android.FlutterFragmentActivity
import android.os.Build
import android.os.Bundle
import android.app.NotificationManager
import android.view.WindowManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * Bridges the "Quick Add Transaction" home screen widget tap to Dart.
 *
 * No `home_widget` plugin dependency is used here (see HOMESCREEN_WIDGET.md
 * §4.1/§4.2) — this is a plain MethodChannel + EventChannel pair, since the
 * widget only ever needs to signal "open Add Transaction", not exchange any
 * app data. Two channels are used because the two cases are genuinely
 * different android lifecycles:
 *   - Cold start:  Dart asks for the launch intent's extra once, at startup.
 *   - Warm start:  the Activity is already alive; a new Intent arrives via
 *                  onNewIntent() and must be *pushed* to Dart as a stream
 *                  event instead, since Dart isn't calling anything at that
 *                  point.
 *
 * The "nexo/privacy" channel carries the privacy flags (hide recents,
 * block capture) that the security settings set.
 */
class MainActivity : FlutterFragmentActivity() {
    private fun privacy() {
        val p = getSharedPreferences("nexo_automation", 0)
        if (Build.VERSION.SDK_INT >= 33) setRecentsScreenshotEnabled(!p.getBoolean("hide_recents", false))
        if (p.getBoolean("block_capture", false)) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        privacy()
        shortcuts()
    }

    /**
     * What a long press on the app icon offers. Set here, not in an XML
     * file, so the test build opens itself and never the app in daily use.
     */
    private fun shortcuts() {
        if (Build.VERSION.SDK_INT < 25) return
        val manager = getSystemService(ShortcutManager::class.java) ?: return
        fun shortcut(route: String, label: String, icon: Int) =
            ShortcutInfo.Builder(this, route)
                .setShortLabel(label)
                .setIcon(Icon.createWithResource(this, icon))
                .setIntent(Intent(this, MainActivity::class.java)
                    .setAction(Intent.ACTION_VIEW)
                    .putExtra(QuickAddWidgetProvider.EXTRA_ROUTE, route))
                .build()
        try {
            manager.dynamicShortcuts = listOf(
                shortcut(QuickAddWidgetProvider.ROUTE_QUICK_ADD, "Novo lançamento", R.drawable.ic_widget_add),
                shortcut("notification_inbox", "Para revisar", R.mipmap.ic_launcher),
                shortcut("agenda", "Agenda", R.mipmap.ic_launcher),
            )
        } catch (_: Exception) {
            // Some launchers refuse shortcuts; the app works without them.
        }
    }
    private val methodChannelName = "nexo/quick_add"
    private val eventChannelName = "nexo/quick_add_stream"
    private var eventSink: EventChannel.EventSink? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        NexoBackground.attach(flutterEngine, this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nexo/privacy")
            .setMethodCallHandler { call, result ->
                val p = getSharedPreferences("nexo_automation", 0)
                try {
                    when (call.method) {
                        "status" -> result.success(mapOf(
                            "notificationsAllowed" to (Build.VERSION.SDK_INT < 24 || (getSystemService(NOTIFICATION_SERVICE) as NotificationManager).areNotificationsEnabled()),
                            "recentsSupported" to (Build.VERSION.SDK_INT >= 33)))
                        "privacy" -> {
                            p.edit().putBoolean("hide_recents", call.argument<Boolean>("recents") == true)
                                .putBoolean("block_capture", call.argument<Boolean>("capture") == true).commit()
                            privacy(); result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (_: Exception) { result.error("native_error", "Não foi possível acessar o recurso local.", null) }
            }

        // Cold-start case: Dart calls this once at startup to read the
        // route extra the launching Intent (if any) was created with.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, methodChannelName)
            .setMethodCallHandler { call, result ->
                if (call.method == "getInitialRoute") {
                    result.success(intent?.getStringExtra(QuickAddWidgetProvider.EXTRA_ROUTE))
                    intent?.removeExtra(QuickAddWidgetProvider.EXTRA_ROUTE)
                } else {
                    result.notImplemented()
                }
            }

        // Warm-start case: app already running, widget tapped again ->
        // onNewIntent fires below and is forwarded here as a stream event.
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, eventChannelName)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            })
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        NexoBackground.detach(flutterEngine)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val route = intent.getStringExtra(QuickAddWidgetProvider.EXTRA_ROUTE)
        if (route != null) {
            eventSink?.success(route)
        }
    }
}
