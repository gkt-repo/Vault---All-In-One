package com.allinone.all_in_one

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
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE,
        )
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
    }
}
