package io.github.v3ai.music

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

// AudioServiceActivity keeps the player connected to the background media service,
// so music continues with the screen off or the app closed.
class MainActivity : AudioServiceActivity() {
    private val pending = ArrayList<String>()
    // a "Save as" in progress: the file to copy, and who to tell
    private var saving: Pair<File, MethodChannel.Result>? = null
    private var links: MethodChannel? = null

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        // Only a fresh launch: when Android recreates the activity (after the process was
        // killed, or from Recents) it hands back the original intent, already handled.
        val fromHistory = (intent?.flags ?: 0) and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if (savedInstanceState == null && !fromHistory) take(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        take(intent)
    }

    // Links and playlist files other apps hand us: "Share → music", "Open with music",
    // or a v3ai-music:// link from the website. Read here (content:// needs a Context),
    // passed to Dart as text.
    private fun take(intent: Intent?) {
        if (intent == null) return
        var text: String? = null
        var file: Uri? = null
        try {
            when (intent.action) {
                Intent.ACTION_SEND -> {
                    text = intent.getStringExtra(Intent.EXTRA_TEXT)
                    if (text == null) file = streamOf(intent)
                }
                // only content:// files (what other apps grant us), never file:// paths
                Intent.ACTION_VIEW -> intent.data?.let { if (it.scheme == "content") file = it else if (it.scheme != "file") text = it.toString() }
            }
        } catch (e: Exception) {
            return
        }
        if (text.isNullOrBlank() && file == null) return
        // mark it handled, so rotating the screen doesn't import it again
        intent.action = Intent.ACTION_MAIN
        if (file == null) {
            deliver(text!!)
            return
        }
        // a file can be slow to arrive (a cloud drive) or big: read it off the main thread
        val uri = file!!
        Thread {
            val t = try { read(uri) } catch (e: Throwable) { null }
            if (!t.isNullOrBlank()) runOnUiThread { deliver(t) }
        }.start()
    }

    private fun deliver(text: String) {
        pending.add(text)
        links?.invokeMethod("incoming", null)
    }

    @Suppress("DEPRECATION")
    private fun streamOf(intent: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else intent.getParcelableExtra(Intent.EXTRA_STREAM)

    // Playlists and backups are small; stop reading anything far bigger than that.
    private fun read(uri: Uri): String? = contentResolver.openInputStream(uri)?.use { s ->
        val limit = 20_000_000
        val out = java.io.ByteArrayOutputStream()
        val buf = ByteArray(64 * 1024)
        while (true) {
            val n = s.read(buf)
            if (n < 0) break
            out.write(buf, 0, n)
            if (out.size() > limit) return null
        }
        String(out.toByteArray(), Charsets.UTF_8)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != SAVE_AS) return
        val (file, result) = saving ?: return
        saving = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            result.success(false)
            return
        }
        try {
            val out = contentResolver.openOutputStream(uri, "wt") ?: throw java.io.IOException("can't write there")
            out.use { o -> file.inputStream().use { it.copyTo(o) } }
            result.success(true)
        } catch (e: Exception) {
            result.error("save", e.message, null)
        }
    }

    companion object {
        private const val SAVE_AS = 7341
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Dart asks for what arrived (and is told when more does)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "music/links")
        links = ch
        ch.setMethodCallHandler { call, result ->
            if (call.method == "incoming") {
                result.success(ArrayList(pending))
                pending.clear()
            } else {
                result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "music/update").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    // Hand a downloaded update to Android's installer (it asks the user to confirm).
                    "install" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
                            startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
                            result.success("permission")
                        } else {
                            val file = File(call.argument<String>("path")!!)
                            val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
                            startActivity(
                                Intent(Intent.ACTION_VIEW)
                                    .setDataAndType(uri, "application/vnd.android.package-archive")
                                    // CLEAR_TASK: start fresh even if the installer's screen from the last update is still open
                                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
                            )
                            result.success("started")
                        }
                    }
                    // System share sheet, with text and/or a file from the app's folder.
                    "share" -> {
                        val send = Intent(Intent.ACTION_SEND)
                        call.argument<String>("subject")?.let { send.putExtra(Intent.EXTRA_SUBJECT, it) }
                        val path = call.argument<String>("path")
                        if (path != null) {
                            val uri = FileProvider.getUriForFile(this, "$packageName.updates", File(path))
                            send.type = call.argument<String>("mime") ?: "application/octet-stream"
                            send.putExtra(Intent.EXTRA_STREAM, uri)
                            // the read grant reaches the share sheet and the chosen app only via ClipData
                            send.clipData = android.content.ClipData.newRawUri(null, uri)
                            send.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        } else {
                            send.type = "text/plain"
                        }
                        call.argument<String>("text")?.let { send.putExtra(Intent.EXTRA_TEXT, it) }
                        startActivity(Intent.createChooser(send, null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION))
                        result.success(null)
                    }
                    // Let the user pick where to save a file (e.g. Downloads, Drive), then copy it there.
                    "saveAs" -> {
                        // an earlier save whose screen never reported back: tell it it's over
                        saving?.second?.let { try { it.success(false) } catch (e: Exception) {} }
                        saving = null
                        startActivityForResult(
                            Intent(Intent.ACTION_CREATE_DOCUMENT)
                                .addCategory(Intent.CATEGORY_OPENABLE)
                                .setType(call.argument<String>("mime") ?: "application/json")
                                .putExtra(Intent.EXTRA_TITLE, call.argument<String>("name")),
                            SAVE_AS
                        )
                        // only once the picker is open (if it throws, the error below answers)
                        saving = Pair(File(call.argument<String>("path")!!), result)
                    }
                    "open" -> {
                        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(call.argument<String>("url"))).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("update", e.message, null)
            }
        }
    }
}
