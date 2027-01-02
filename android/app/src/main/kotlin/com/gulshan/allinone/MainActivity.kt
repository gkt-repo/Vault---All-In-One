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
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.print.PageRange
import android.print.PrintAttributes
import android.print.PrintDocumentAdapter
import android.print.PrintManager
import android.view.WindowManager
import android.view.View
import android.view.ViewGroup
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import androidx.annotation.RequiresApi
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private class PendingPdfRequest(
        val webView: WebView,
        val result: MethodChannel.Result,
        var cancelled: Boolean = false,
        var finished: Boolean = false,
        var pageStartedPrint: Boolean = false,
        var timeoutRunnable: Runnable? = null,
        var startRunnable: Runnable? = null,
    )

    private var featureShortcutChannel: MethodChannel? = null
    private var pendingFeatureIntent: String? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private var pendingPdfRequest: PendingPdfRequest? = null
    private val activePdfWebViews = mutableSetOf<WebView>()

    override fun onCreate(savedInstanceState: Bundle?) {
        pendingFeatureIntent = featureIdFromIntent(intent)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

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
                "exportHtmlResultPdf" -> exportHtmlResultPdf(
                    html = call.argument<String>("html"),
                    baseUrl = call.argument<String>("baseUrl"),
                    jobName = call.argument<String>("jobName"),
                    result = result,
                )
                "cancelHtmlResultPdf" -> {
                    cancelPendingPdfExport("Result screen closed.")
                    result.success(null)
                }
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

    /**
     * Loads the exact official NITH result HTML in an offscreen WebView (with JS
     * disabled) and opens Android's Print / "Save as PDF" UI without navigating
     * away from the Flutter result screen.
     */
    private fun exportHtmlResultPdf(
        html: String?,
        baseUrl: String?,
        jobName: String?,
        result: MethodChannel.Result,
    ) {
        if (html.isNullOrBlank()) {
            result.error("bad_args", "Result HTML is required.", null)
            return
        }
        if (isFinishing || isDestroyed) {
            result.error("activity_unavailable", "Activity is not ready.", null)
            return
        }
        val container = window.decorView.findViewById<ViewGroup>(android.R.id.content)
        if (container == null) {
            result.error("no_container", "Unable to attach offscreen renderer.", null)
            return
        }

        cancelPendingPdfExport("Replaced by a newer PDF export request.")

        val safeBaseUrl = validateResultBaseUrl(baseUrl)
        val safeJobName = sanitizePdfJobName(jobName)
        val webView = WebView(this)
        val request = PendingPdfRequest(webView = webView, result = result)
        pendingPdfRequest = request

        fun failOnce(code: String, message: String) {
            if (request.cancelled || request.finished || pendingPdfRequest !== request) return
            request.finished = true
            clearPendingPdfCallbacks(request)
            pendingPdfRequest = null
            releaseOffscreenWebView(webView)
            request.result.error(code, message, null)
        }

        fun openPrintDialog() {
            if (request.cancelled || request.finished || request.pageStartedPrint ||
                pendingPdfRequest !== request
            ) {
                return
            }
            request.pageStartedPrint = true
            if (isFinishing || isDestroyed) {
                failOnce("activity_unavailable", "Activity closed before PDF export finished.")
                return
            }
            clearPendingPdfCallbacks(request)
            pendingPdfRequest = null
            request.finished = true
            try {
                val delegate = webView.createPrintDocumentAdapter(safeJobName)
                val printManager = getSystemService(Context.PRINT_SERVICE) as PrintManager
                val printAttributes = PrintAttributes.Builder()
                    .setMediaSize(PrintAttributes.MediaSize.ISO_A4)
                    .setColorMode(PrintAttributes.COLOR_MODE_COLOR)
                    .build()
                val wrappedAdapter = object : PrintDocumentAdapter() {
                    override fun onStart() {
                        delegate.onStart()
                    }

                    override fun onLayout(
                        oldAttributes: PrintAttributes?,
                        newAttributes: PrintAttributes,
                        cancellationSignal: CancellationSignal,
                        callback: LayoutResultCallback,
                        extras: Bundle?,
                    ) {
                        delegate.onLayout(
                            oldAttributes,
                            newAttributes,
                            cancellationSignal,
                            callback,
                            extras,
                        )
                    }

                    override fun onWrite(
                        pages: Array<out PageRange>?,
                        destination: ParcelFileDescriptor?,
                        cancellationSignal: CancellationSignal?,
                        callback: WriteResultCallback?,
                    ) {
                        delegate.onWrite(pages, destination, cancellationSignal, callback)
                    }

                    override fun onFinish() {
                        try {
                            delegate.onFinish()
                        } finally {
                            releaseOffscreenWebView(webView)
                        }
                    }
                }
                printManager.print(safeJobName, wrappedAdapter, printAttributes)
                request.result.success(null)
            } catch (error: Exception) {
                releaseOffscreenWebView(webView)
                request.result.error(
                    "pdf_print",
                    "Could not open the PDF print dialog: ${error.message}",
                    null,
                )
            }
        }

        val timeoutRunnable = Runnable {
            failOnce("pdf_timeout", "Timed out while preparing the official result PDF.")
        }
        request.timeoutRunnable = timeoutRunnable
        mainHandler.postDelayed(timeoutRunnable, HTML_PDF_TIMEOUT_MS)

        fun onPageFinishedOnce() {
            if (request.cancelled || request.finished || request.pageStartedPrint ||
                request.startRunnable != null || pendingPdfRequest !== request
            ) {
                return
            }
            val startRunnable = Runnable { openPrintDialog() }
            request.startRunnable = startRunnable
            mainHandler.postDelayed(startRunnable, HTML_PDF_SETTLE_DELAY_MS)
        }

        webView.apply {
            setBackgroundColor(android.graphics.Color.WHITE)
            visibility = View.INVISIBLE
            alpha = 0f
            isClickable = false
            isFocusable = false
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
            settings.apply {
                javaScriptEnabled = false
                allowFileAccess = false
                allowContentAccess = false
                domStorageEnabled = false
                loadsImagesAutomatically = true
                useWideViewPort = true
                loadWithOverviewMode = true
            }
            webViewClient = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                createApi26PdfWebViewClient(
                    onFinished = ::onPageFinishedOnce,
                    onError = ::failOnce,
                )
            } else {
                createLegacyPdfWebViewClient(
                    onFinished = ::onPageFinishedOnce,
                    onError = ::failOnce,
                )
            }
        }

        activePdfWebViews.add(webView)
        val params = FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.MATCH_PARENT,
        )
        container.addView(webView, 0, params)
        webView.loadDataWithBaseURL(safeBaseUrl, html, "text/html", "UTF-8", null)
    }

    private fun createLegacyPdfWebViewClient(
        onFinished: () -> Unit,
        onError: (code: String, message: String) -> Unit,
    ): WebViewClient = object : WebViewClient() {
        override fun shouldOverrideUrlLoading(
            view: WebView,
            request: WebResourceRequest,
        ): Boolean = true

        @Suppress("OVERRIDE_DEPRECATION")
        override fun shouldOverrideUrlLoading(
            view: WebView?,
            url: String?,
        ): Boolean = true

        override fun onPageFinished(view: WebView, url: String?) {
            onFinished()
        }

        override fun onReceivedError(
            view: WebView,
            request: WebResourceRequest,
            error: WebResourceError,
        ) {
            if (request.isForMainFrame) {
                onError(
                    "pdf_render",
                    "Could not render the official result page: ${error.description}",
                )
            }
        }
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun createApi26PdfWebViewClient(
        onFinished: () -> Unit,
        onError: (code: String, message: String) -> Unit,
    ): WebViewClient = object : WebViewClient() {
        override fun shouldOverrideUrlLoading(
            view: WebView,
            request: WebResourceRequest,
        ): Boolean = true

        @Suppress("OVERRIDE_DEPRECATION")
        override fun shouldOverrideUrlLoading(
            view: WebView?,
            url: String?,
        ): Boolean = true

        override fun onPageFinished(view: WebView, url: String?) {
            onFinished()
        }

        override fun onReceivedError(
            view: WebView,
            request: WebResourceRequest,
            error: WebResourceError,
        ) {
            if (request.isForMainFrame) {
                onError(
                    "pdf_render",
                    "Could not render the official result page: ${error.description}",
                )
            }
        }

        override fun onRenderProcessGone(
            view: WebView,
            detail: RenderProcessGoneDetail,
        ): Boolean {
            onError("pdf_renderer_gone", "WebView renderer stopped unexpectedly.")
            return true
        }
    }

    private fun validateResultBaseUrl(raw: String?): String {
        val candidate = raw?.trim().orEmpty()
        if (candidate.isNotEmpty()) {
            val parsed = Uri.parse(candidate)
            val scheme = parsed.scheme?.lowercase()
            val host = parsed.host?.lowercase()
            if ((scheme == "http" || scheme == "https") && host == "results.nith.ac.in") {
                return candidate
            }
        }
        return DEFAULT_RESULT_BASE_URL
    }

    private fun sanitizePdfJobName(raw: String?): String {
        val cleaned = raw
            ?.replace(Regex("[^A-Za-z0-9_-]+"), "_")
            ?.trim('_')
            .orEmpty()
        return if (cleaned.isNotEmpty()) cleaned else "NITH_Result"
    }

    private fun clearPendingPdfCallbacks(request: PendingPdfRequest) {
        request.timeoutRunnable?.let { mainHandler.removeCallbacks(it) }
        request.timeoutRunnable = null
        request.startRunnable?.let { mainHandler.removeCallbacks(it) }
        request.startRunnable = null
    }

    private fun cancelPendingPdfExport(reason: String) {
        val request = pendingPdfRequest ?: return
        pendingPdfRequest = null
        if (request.cancelled || request.finished) return
        request.cancelled = true
        request.finished = true
        clearPendingPdfCallbacks(request)
        releaseOffscreenWebView(request.webView)
        request.result.error("pdf_cancelled", reason, null)
    }

    private fun releaseOffscreenWebView(webView: WebView) {
        activePdfWebViews.remove(webView)
        (webView.parent as? ViewGroup)?.removeView(webView)
        try {
            webView.stopLoading()
            webView.destroy()
        } catch (_: Exception) {
            // Best-effort cleanup if the WebView was already torn down.
        }
    }

    override fun onDestroy() {
        cancelPendingPdfExport("Activity destroyed.")
        for (webView in activePdfWebViews.toList()) {
            releaseOffscreenWebView(webView)
        }
        super.onDestroy()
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
        private const val DEFAULT_RESULT_BASE_URL = "http://results.nith.ac.in/"
        private const val HTML_PDF_TIMEOUT_MS = 15_000L
        private const val HTML_PDF_SETTLE_DELAY_MS = 250L
    }
}
