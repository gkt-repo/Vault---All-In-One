package com.gulshan.allinone

import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// FlutterFragmentActivity (not FlutterActivity) is required so androidx
// BiometricPrompt has a FragmentActivity host, both for local_auth and our
// BiometricKey channel.
class MainActivity : FlutterFragmentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // FLAG_SECURE blocks screenshots/screen-recording and excludes the
        // window contents from the recent-apps thumbnail. Applied app-wide (a
        // superset of the vault/unlock screens) so a space's contents can never
        // be captured — including the recents snapshot taken at the instant the
        // app is backgrounded, before lock-on-background finishes.
        applyScreenshotProtection(true)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val biometricKey = BiometricKey(this)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            BiometricKey.CHANNEL,
        ).setMethodCallHandler { call, result ->
            biometricKey.handle(call, result)
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.gulshan.allinone/screen_security",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "setScreenshotProtection" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: true
                    applyScreenshotProtection(enabled)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun applyScreenshotProtection(enabled: Boolean) {
        if (enabled) {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }
}
