package com.gulshan.allinone

import android.content.Intent
import android.content.Context
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.drawable.Icon
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import android.view.View
import android.view.ViewGroup
import android.webkit.WebView
import android.print.PrintManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// FlutterFragmentActivity (not FlutterActivity) is required so androidx
// BiometricPrompt has a FragmentActivity host for our BiometricKey channel.
class MainActivity : FlutterFragmentActivity() {
    private var featureShortcutChannel: MethodChannel? = null
    private var pendingFeatureIntent: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        pendingFeatureIntent = featureIdFromIntent(intent)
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

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            RESULT_PDF_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "exportVisibleResultPdf" -> exportVisibleResultPdf(result)
                else -> result.notImplemented()
            }
        }

        featureShortcutChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            FEATURE_SHORTCUT_CHANNEL,
        )
        featureShortcutChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialFeatureIntent" -> {
                    val featureId = pendingFeatureIntent
                    pendingFeatureIntent = null
                    result.success(featureId)
                }
                "disableUnavailableFeatureShortcuts" -> {
                    val featureIds = call.argument<List<String>>("featureIds")
                    if (featureIds.isNullOrEmpty()) {
                        result.error("bad_args", "Available featureIds are required", null)
                    } else {
                        try {
                            disableUnavailableFeatureShortcuts(featureIds.toSet())
                            result.success(null)
                        } catch (error: Exception) {
                            result.error("shortcut_cleanup", error.message, null)
                        }
                    }
                }
                "createPinnedFeatureShortcut" -> {
                    val featureId = call.argument<String>("featureId")
                    val label = call.argument<String>("label")
                    if (featureId.isNullOrBlank() || label.isNullOrBlank()) {
                        result.error("bad_args", "featureId and label are required", null)
                    } else {
                        result.success(
                            createPinnedFeatureShortcut(
                                featureId,
                                label,
                                call.argument<Int>("iconCodePoint"),
                                call.argument<Int>("iconColor"),
                            ),
                        )
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val featureId = featureIdFromIntent(intent) ?: return
        val channel = featureShortcutChannel
        if (channel == null) {
            pendingFeatureIntent = featureId
        } else {
            channel.invokeMethod("featureIntent", featureId)
        }
    }

    private fun applyScreenshotProtection(enabled: Boolean) {
        if (enabled) {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }

    /** Opens Android's print UI, where the user can select "Save as PDF". */
    private fun exportVisibleResultPdf(result: MethodChannel.Result) {
        val webView = findWebView(window.decorView.rootView)
        if (webView == null) {
            result.error("no_webview", "No result page is currently visible.", null)
            return
        }

        if (webView.width <= 0 || webView.height <= 0) {
            result.error("webview_size", "The result page is not ready yet.", null)
            return
        }
        try {
            val adapter = webView.createPrintDocumentAdapter("college_result")
            val printManager = getSystemService(Context.PRINT_SERVICE) as PrintManager
            printManager.print("college_result", adapter, null)
            result.success(null)
        } catch (error: Exception) {
            result.error("pdf_print", "Could not open the PDF print dialog: ${error.message}", null)
        }
    }

    private fun findWebView(view: View): WebView? {
        if (view is WebView) return view
        if (view !is ViewGroup) return null
        for (index in 0 until view.childCount) {
            findWebView(view.getChildAt(index))?.let { return it }
        }
        return null
    }

    /** Pinned icons belong to the launcher; disable retired tools on upgrade. */
    private fun disableUnavailableFeatureShortcuts(featureIds: Set<String>) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N_MR1) return
        val manager = getSystemService(ShortcutManager::class.java) ?: return
        val unavailableIds = (manager.pinnedShortcuts + manager.dynamicShortcuts)
            .filter { shortcut ->
                shortcut.isEnabled && shortcut.id.startsWith("feature_") &&
                    shortcut.id.removePrefix("feature_") !in featureIds
            }
            .map { it.id }
            .distinct()
        if (unavailableIds.isNotEmpty()) {
            manager.disableShortcuts(
                unavailableIds,
                "This tool has been removed from CampusVault.",
            )
        }
    }

    private fun createPinnedFeatureShortcut(
        featureId: String,
        label: String,
        iconCodePoint: Int?,
        iconColor: Int?,
    ): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        val shortcutManager = getSystemService(ShortcutManager::class.java) ?: return false
        if (!shortcutManager.isRequestPinShortcutSupported) return false

        val shortcutIntent = Intent(this, MainActivity::class.java).apply {
            action = Intent.ACTION_VIEW
            data = Uri.parse("allinone://feature/$featureId")
            putExtra(EXTRA_FEATURE_ID, featureId)
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val shortcut = ShortcutInfo.Builder(this, "feature_$featureId")
            .setShortLabel(label)
            .setLongLabel(label)
            .setIcon(createFeatureIcon(iconCodePoint, iconColor))
            .setIntent(shortcutIntent)
            .build()

        shortcutManager.requestPinShortcut(shortcut, null)
        return true
    }

    /** Creates the same coloured Material icon treatment used by feature tiles. */
    private fun createFeatureIcon(iconCodePoint: Int?, iconColor: Int?): Icon {
        if (iconCodePoint == null || iconColor == null) {
            return Icon.createWithResource(this, R.mipmap.ic_launcher)
        }

        return try {
            val size = (108 * resources.displayMetrics.density).toInt()
            val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            val background = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = iconColor }
            canvas.drawCircle(size / 2f, size / 2f, size / 2f, background)

            val materialTypeface = Typeface.createFromAsset(
                assets,
                "flutter_assets/fonts/MaterialIcons-Regular.otf",
            )
            val glyph = String(Character.toChars(iconCodePoint))
            val glyphPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = android.graphics.Color.WHITE
                typeface = materialTypeface
                textAlign = Paint.Align.CENTER
                textSize = size * 0.56f
            }
            val baseline = size / 2f - (glyphPaint.ascent() + glyphPaint.descent()) / 2f
            canvas.drawText(glyph, size / 2f, baseline, glyphPaint)
            Icon.createWithBitmap(bitmap)
        } catch (_: Exception) {
            // Keep shortcut creation available if a Flutter font cannot be read.
            Icon.createWithResource(this, R.mipmap.ic_launcher)
        }
    }

    private fun featureIdFromIntent(intent: Intent?): String? {
        if (intent == null) return null
        intent.getStringExtra(EXTRA_FEATURE_ID)?.let { return it }
        val data = intent.data ?: return null
        if (data.scheme != "allinone" || data.host != "feature") return null
        return data.pathSegments.firstOrNull()
    }

    companion object {
        private const val FEATURE_SHORTCUT_CHANNEL =
            "com.gulshan.allinone/feature_shortcuts"
        private const val RESULT_PDF_CHANNEL =
            "com.gulshan.allinone/result_pdf"
        private const val EXTRA_FEATURE_ID = "featureId"
    }
}
