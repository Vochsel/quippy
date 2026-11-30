package com.example.shout.ui.space

import android.annotation.SuppressLint
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.view.View
import android.view.ViewGroup
import android.webkit.JavascriptInterface
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.FileProvider
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import com.example.shout.BuildConfig
import com.example.shout.data.ShoutJson
import com.example.shout.ui.components.SecondaryButton
import com.example.shout.ui.theme.Tokens
import com.example.shout.util.Share
import com.example.shout.util.str
import kotlinx.serialization.json.JsonObject
import java.io.File

/**
 * `window.ShoutAndroid.postMessage(json)` from the mini-app SDK (APPS.md "Native host bridge"):
 * `{type:"haptic", style}` and `{type:"openChat"}`. Called on a WebView binder thread.
 */
class ShoutBridge(
    private val onHaptic: (String?) -> Unit,
    private val onOpenChat: () -> Unit,
) {
    private val main = Handler(Looper.getMainLooper())

    @JavascriptInterface
    fun postMessage(json: String?) {
        val obj = runCatching { ShoutJson.parseToJsonElement(json ?: return) as? JsonObject }.getOrNull() ?: return
        when (obj["type"].str()) {
            "haptic" -> {
                val style = obj["style"].str()
                main.post { onHaptic(style) }
            }
            "openChat" -> main.post { onOpenChat() }
        }
    }
}

/** Pending `<input type=file>` request from the page. */
private class FileRequest(val callback: ValueCallback<Array<Uri>>, val captures: List<Uri>)

/**
 * The pinned page: a WebView of the space's view URL. JavaScript + DOM storage on, inline media
 * without a gesture, JS dialogs, a file chooser (camera + gallery) for `<input type=file>`, and the
 * `ShoutAndroid` bridge. Reloads whenever [loadSerial] changes.
 */
@SuppressLint("SetJavaScriptEnabled")
@Composable
fun PinnedPage(
    url: String?,
    loadSerial: Int,
    onHaptic: (String?) -> Unit,
    onOpenChat: () -> Unit,
    modifier: Modifier = Modifier,
    error: String? = null,
    onRetry: () -> Unit = {},
) {
    val context = LocalContext.current
    val haptic by rememberUpdatedState(onHaptic)
    val openChat by rememberUpdatedState(onOpenChat)
    var loading by remember { mutableStateOf(true) }
    var pageError by remember { mutableStateOf<String?>(null) }
    val pending = remember { mutableStateOf<FileRequest?>(null) }
    val bg = Tokens.bg.toArgb()

    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val req = pending.value ?: return@rememberLauncherForActivityResult
        pending.value = null
        val uris: Array<Uri>? = if (result.resultCode == Activity.RESULT_OK) {
            val data = result.data
            val clip = data?.clipData
            when {
                clip != null && clip.itemCount > 0 -> Array(clip.itemCount) { clip.getItemAt(it).uri }
                data?.data != null -> arrayOf(data.data!!)
                else -> req.captures.firstOrNull { capturedSize(context, it) > 0 }?.let { arrayOf(it) }
            }
        } else null
        req.callback.onReceiveValue(uris)
    }

    val webView = remember {
        WebView(context).apply {
            layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
            setBackgroundColor(bg)
            overScrollMode = View.OVER_SCROLL_NEVER
            settings.apply {
                javaScriptEnabled = true
                domStorageEnabled = true
                mediaPlaybackRequiresUserGesture = false
                mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE
                allowFileAccess = false
                allowContentAccess = true
                javaScriptCanOpenWindowsAutomatically = false
                setSupportMultipleWindows(false)
                loadWithOverviewMode = true
                useWideViewPort = true
                builtInZoomControls = false
                displayZoomControls = false
            }
            WebView.setWebContentsDebuggingEnabled(BuildConfig.DEBUG)
            addJavascriptInterface(ShoutBridge({ haptic(it) }, { openChat() }), "ShoutAndroid")
            webViewClient = object : WebViewClient() {
                override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                    val target = request.url
                    val current = view.url?.let(Uri::parse)
                    // Stay inside the pinned page's origin; anything else opens in the browser.
                    if (current != null && target.host == current.host && target.port == current.port) return false
                    if (target.scheme == "http" || target.scheme == "https") Share.openBrowser(view.context, target.toString())
                    return true
                }

                override fun onPageStarted(view: WebView?, url: String?, favicon: Bitmap?) {
                    loading = true
                    pageError = null
                }

                override fun onPageFinished(view: WebView?, url: String?) {
                    loading = false
                }

                override fun onReceivedError(view: WebView?, request: WebResourceRequest?, error: WebResourceError?) {
                    if (request?.isForMainFrame == true) {
                        loading = false
                        pageError = "Couldn't load the page (${error?.description ?: "network error"})."
                    }
                }
            }
            webChromeClient = object : WebChromeClient() {
                // onJsAlert / onJsConfirm / onJsPrompt keep the default dialogs.

                override fun onShowFileChooser(
                    view: WebView, callback: ValueCallback<Array<Uri>>, params: FileChooserParams,
                ): Boolean {
                    pending.value?.callback?.onReceiveValue(null)
                    pending.value = null
                    val (intent, captures) = buildChooser(view.context, params)
                    return try {
                        pending.value = FileRequest(callback, captures)
                        launcher.launch(intent)
                        true
                    } catch (e: ActivityNotFoundException) {
                        pending.value = null
                        callback.onReceiveValue(null)
                        true
                    }
                }
            }
        }
    }

    LaunchedEffect(url, loadSerial) {
        if (url != null) webView.loadUrl(url)
    }

    LifecycleEventEffect(Lifecycle.Event.ON_PAUSE) { webView.onPause() }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { webView.onResume() }

    DisposableEffect(webView) {
        onDispose {
            pending.value?.callback?.onReceiveValue(null)
            pending.value = null
            webView.stopLoading()
            webView.removeJavascriptInterface("ShoutAndroid")
            webView.destroy()
        }
    }

    Box(modifier.background(Tokens.bg)) {
        AndroidView(factory = { webView }, modifier = Modifier.fillMaxSize())
        val err = error ?: pageError
        when {
            err != null -> Column(
                Modifier.fillMaxSize().background(Tokens.bg).padding(32.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = androidx.compose.foundation.layout.Arrangement.Center,
            ) {
                Text("🙈", style = MaterialTheme.typography.displayLarge)
                Spacer(Modifier.height(8.dp))
                Text(err, color = Tokens.muted, textAlign = TextAlign.Center)
                Spacer(Modifier.height(16.dp))
                SecondaryButton("Try again", onClick = { pageError = null; onRetry() })
            }
            url == null || loading -> Box(Modifier.fillMaxSize().padding(bottom = 120.dp), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = Tokens.accent)
            }
        }
    }
}

/** ACTION_GET_CONTENT for the accept types, offered alongside camera capture intents. */
private fun buildChooser(context: Context, params: WebChromeClient.FileChooserParams): Pair<Intent, List<Uri>> {
    val accept = params.acceptTypes.orEmpty()
        .flatMap { it.split(',') }
        .map { it.trim().lowercase() }
        .filter { it.isNotEmpty() }
    val any = accept.isEmpty() || accept.any { it == "*/*" }
    val videoExt = listOf(".mp4", ".mov", ".webm", ".m4v", ".3gp")
    val imageExt = listOf(".jpg", ".jpeg", ".png", ".gif", ".webp", ".heic")
    val wantsVideo = any || accept.any { it.startsWith("video") || it in videoExt }
    val wantsImage = any || accept.any { it.startsWith("image") || it in imageExt }

    val mimes = accept.filter { it.contains('/') }.toMutableList()
    if (accept.any { it in videoExt } && mimes.none { it.startsWith("video") }) mimes += "video/*"
    if (accept.any { it in imageExt } && mimes.none { it.startsWith("image") }) mimes += "image/*"

    val content = Intent(Intent.ACTION_GET_CONTENT).apply {
        addCategory(Intent.CATEGORY_OPENABLE)
        type = if (mimes.size == 1) mimes[0] else "*/*"
        if (mimes.size > 1) putExtra(Intent.EXTRA_MIME_TYPES, mimes.toTypedArray())
        if (params.mode == WebChromeClient.FileChooserParams.MODE_OPEN_MULTIPLE) putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
    }

    val captures = mutableListOf<Uri>()
    val captureIntents = mutableListOf<Intent>()
    fun capture(action: String, ext: String) {
        val dir = File(context.cacheDir, "captures").apply { mkdirs() }
        val file = File(dir, "capture_${System.currentTimeMillis()}.$ext")
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", file)
        captures += uri
        captureIntents += Intent(action).apply {
            putExtra(MediaStore.EXTRA_OUTPUT, uri)
            clipData = ClipData.newRawUri("", uri)
            addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
    }
    if (wantsVideo) capture(MediaStore.ACTION_VIDEO_CAPTURE, "mp4")
    if (wantsImage) capture(MediaStore.ACTION_IMAGE_CAPTURE, "jpg")

    // `capture` attribute → straight to the camera.
    if (params.isCaptureEnabled && captureIntents.isNotEmpty()) return captureIntents.first() to captures

    val chooser = Intent.createChooser(content, if (wantsVideo && !wantsImage) "Choose a video" else "Choose a file").apply {
        if (captureIntents.isNotEmpty()) putExtra(Intent.EXTRA_INITIAL_INTENTS, captureIntents.toTypedArray())
    }
    return chooser to captures
}

private fun capturedSize(context: Context, uri: Uri): Long =
    runCatching { context.contentResolver.openAssetFileDescriptor(uri, "r")?.use { it.length } ?: 0L }.getOrDefault(0L)
