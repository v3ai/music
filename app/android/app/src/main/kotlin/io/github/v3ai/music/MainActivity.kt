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
        take(intent)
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
        val text: String? = try {
            when (intent.action) {
                Intent.ACTION_SEND -> intent.getStringExtra(Intent.EXTRA_TEXT)
                    ?: streamOf(intent)?.let { read(it) }
                Intent.ACTION_VIEW -> intent.data?.let { if (it.scheme == "content" || it.scheme == "file") read(it) else it.toString() }
                else -> null
            }
        } catch (e: Exception) {
            null
        }
        if (text.isNullOrBlank()) return
        // mark it handled, so rotating the screen doesn't import it again
        intent.action = Intent.ACTION_MAIN
        pending.add(text)
        links?.invokeMethod("incoming", null)
    }

    @Suppress("DEPRECATION")
    private fun streamOf(intent: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else intent.getParcelableExtra(Intent.EXTRA_STREAM)

    private fun read(uri: Uri): String? = contentResolver.openInputStream(uri)?.use { s ->
        val bytes = s.readBytes()
        if (bytes.size > 20_000_000) null else String(bytes, Charsets.UTF_8)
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
            contentResolver.openOutputStream(uri, "wt")?.use { out -> file.inputStream().use { it.copyTo(out) } }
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
                        saving?.second?.success(false)
                        saving = Pair(File(call.argument<String>("path")!!), result)
                        startActivityForResult(
                            Intent(Intent.ACTION_CREATE_DOCUMENT)
                                .addCategory(Intent.CATEGORY_OPENABLE)
                                .setType(call.argument<String>("mime") ?: "application/json")
                                .putExtra(Intent.EXTRA_TITLE, call.argument<String>("name")),
                            SAVE_AS
                        )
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
