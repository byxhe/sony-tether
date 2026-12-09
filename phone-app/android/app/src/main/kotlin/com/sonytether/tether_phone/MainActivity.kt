package com.sonytether.tether_phone

import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pendingFavorite: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) // the screen stays on while Tether is open
        // draw under the camera's punch hole too: on its side the picture runs past it instead of a black notch strip
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes = window.attributes.apply {
                // ALWAYS (Android 11+): on every edge, the inner screen's hole sits on a long edge when it is turned
                layoutInDisplayCutoutMode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R)
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
                else
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
        // the background-link notification needs this on Android 13+ (asked once; the link works without it too)
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 4712)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tether/gallery").setMethodCallHandler { call, result ->
            when (call.method) {
                "favorite" -> favorite(call.argument<String>("name")!!, call.argument<Boolean>("on")!!, result)
                "tidyNames" -> result.success(tidyNames())
                "savedNames" -> result.success(savedNames())
                "savedItems" -> result.success(savedItems())
                "cutouts" -> result.success(cutouts())
                "deleteSaved" -> result.success(deleteSaved(call.argument<String>("name")!!))
                "patchSaved" -> result.success(patchSaved(
                    call.argument<String>("name")!!,
                    call.argument<List<Int>>("offsets")!!,
                    call.argument<ByteArray>("bytes")!!,
                    call.argument<Number>("takenMs")!!.toLong(),
                ))
                "savedPath" -> result.success(savedPath(call.argument<String>("name")!!))
                "keepAlive" -> result.success(keepAlive(call.argument<Boolean>("on") ?: false, call.argument<String>("text")))
                else -> result.notImplemented()
            }
        }
    }

    /** start / update (on) or stop the background-link service; false when Android refused to start it */
    private fun keepAlive(on: Boolean, text: String?): Boolean {
        val i = Intent(this, TetherService::class.java)
        if (!on) { stopService(i); return true }
        i.putExtra("text", text)
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startForegroundService(i) else startService(i)
            true
        } catch (_: Exception) { false }
    }

    /** the newest gallery copy of [name] that Tether saved into Pictures/Tether */
    private fun findSaved(name: String): Uri? {
        val col = MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        contentResolver.query(
            col,
            arrayOf(MediaStore.MediaColumns._ID),
            "${MediaStore.MediaColumns.RELATIVE_PATH} LIKE ? AND ${MediaStore.MediaColumns.DISPLAY_NAME} LIKE ?",
            arrayOf("Pictures/Tether%", "%$name%"),   // also older copies saved as <arrival time>_<name>.jpg
            "${MediaStore.MediaColumns.DATE_ADDED} DESC",
        )?.use { c -> if (c.moveToFirst()) return ContentUris.withAppendedId(col, c.getLong(0)) }
        return null
    }

    /** the file path of the newest copy of [name] Tether saved into Pictures/Tether, or null */
    @Suppress("DEPRECATION")
    private fun savedPath(name: String): String? {
        contentResolver.query(
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            arrayOf(MediaStore.MediaColumns.DATA),
            "${MediaStore.MediaColumns.RELATIVE_PATH} LIKE ? AND ${MediaStore.MediaColumns.DISPLAY_NAME} LIKE ? AND ${MediaStore.MediaColumns.OWNER_PACKAGE_NAME} = ?",
            arrayOf("Pictures/Tether%", "$name%", packageName),
            "${MediaStore.MediaColumns.DATE_ADDED} DESC",
        )?.use { c -> if (c.moveToFirst()) return c.getString(0) }
        return null
    }

    /** display names of Tether's own copies still in Pictures/Tether (the user may delete some in the gallery) */
    private fun savedNames(): List<String> {
        val out = ArrayList<String>()
        contentResolver.query(
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            arrayOf(MediaStore.MediaColumns.DISPLAY_NAME),
            "${MediaStore.MediaColumns.RELATIVE_PATH} LIKE ? AND ${MediaStore.MediaColumns.OWNER_PACKAGE_NAME} = ?",
            arrayOf("Pictures/Tether%", packageName),
            null,
        )?.use { c -> while (c.moveToNext()) c.getString(0)?.let { out.add(it) } }
        return out
    }

    /**
     * Rewrite [bytes] at each of [offsets] inside Tether's gallery copy of [name] (the shooting-time fix: same length,
     * nothing moves), then set the gallery's DATE_TAKEN. Through the media store, which lets the owner app write.
     */
    private fun patchSaved(name: String, offsets: List<Int>, bytes: ByteArray, takenMs: Long): Boolean {
        val col = MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        var uri: Uri? = null
        contentResolver.query(
            col, arrayOf(MediaStore.MediaColumns._ID),
            "${MediaStore.MediaColumns.RELATIVE_PATH} LIKE ? AND ${MediaStore.MediaColumns.DISPLAY_NAME} LIKE ? AND ${MediaStore.MediaColumns.OWNER_PACKAGE_NAME} = ?",
            arrayOf("Pictures/Tether%", "$name%", packageName),
            "${MediaStore.MediaColumns.DATE_ADDED} DESC",
        )?.use { c -> if (c.moveToFirst()) uri = ContentUris.withAppendedId(col, c.getLong(0)) }
        val u = uri ?: return false
        return try {
            contentResolver.openFileDescriptor(u, "rw")?.use { pfd ->
                java.io.FileOutputStream(pfd.fileDescriptor).channel.use { ch ->
                    for (o in offsets) ch.write(java.nio.ByteBuffer.wrap(bytes), o.toLong())
                }
            } ?: return false
            try {
                val v = ContentValues().apply { put(MediaStore.Images.Media.DATE_TAKEN, takenMs) }
                contentResolver.update(u, v, null, null)
            } catch (_: Exception) { }
            true
        } catch (_: Exception) { false }
    }

    /** the camera holes in the screen, in physical pixels [left, top, right, bottom] for the current rotation */
    private fun cutouts(): List<List<Int>> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return emptyList()
        val c = window.decorView.rootWindowInsets?.displayCutout ?: return emptyList()
        return c.boundingRects.map { listOf(it.left, it.top, it.right, it.bottom) }
    }

    /** delete Tether's own gallery copies of [name] (the owner app may, without asking); how many went */
    private fun deleteSaved(name: String): Int {
        val col = MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        val ids = ArrayList<Long>()
        contentResolver.query(
            col, arrayOf(MediaStore.MediaColumns._ID),
            "${MediaStore.MediaColumns.RELATIVE_PATH} LIKE ? AND ${MediaStore.MediaColumns.DISPLAY_NAME} LIKE ? AND ${MediaStore.MediaColumns.OWNER_PACKAGE_NAME} = ?",
            arrayOf("Pictures/Tether%", "$name.%", packageName),
            null,
        )?.use { c -> while (c.moveToNext()) ids.add(c.getLong(0)) }
        var n = 0
        for (id in ids) {
            try { n += contentResolver.delete(ContentUris.withAppendedId(col, id), null, null) } catch (_: Exception) { }
        }
        return n
    }

    /** Tether's own copies in Pictures/Tether with path, capture time and size: to rebuild list entries it lost */
    @Suppress("DEPRECATION")
    private fun savedItems(): List<Map<String, Any?>> {
        val out = ArrayList<Map<String, Any?>>()
        contentResolver.query(
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            arrayOf(MediaStore.MediaColumns.DISPLAY_NAME, MediaStore.MediaColumns.DATA, MediaStore.Images.Media.DATE_TAKEN, MediaStore.MediaColumns.SIZE),
            "${MediaStore.MediaColumns.RELATIVE_PATH} LIKE ? AND ${MediaStore.MediaColumns.OWNER_PACKAGE_NAME} = ?",
            arrayOf("Pictures/Tether%", packageName),
            null,
        )?.use { c ->
            while (c.moveToNext()) {
                out.add(mapOf("name" to c.getString(0), "path" to c.getString(1), "taken" to c.getLong(2), "size" to c.getLong(3)))
            }
        }
        return out
    }

    /**
     * Older builds saved originals as "<arrival time>_DSC00401.jpg". Rename Tether's own copies to the camera's name
     * ("DSC00401.jpg"), skipping any whose plain name is taken. Returns how many were renamed.
     */
    private fun tidyNames(): Int {
        val col = MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        val prefixed = Regex("^\\d{10,}_(.+)$")
        var renamed = 0
        contentResolver.query(
            col,
            arrayOf(MediaStore.MediaColumns._ID, MediaStore.MediaColumns.DISPLAY_NAME),
            "${MediaStore.MediaColumns.RELATIVE_PATH} LIKE ? AND ${MediaStore.MediaColumns.OWNER_PACKAGE_NAME} = ?",
            arrayOf("Pictures/Tether%", packageName),
            null,
        )?.use { c ->
            while (c.moveToNext()) {
                val m = prefixed.find(c.getString(1) ?: continue) ?: continue
                try {
                    val v = ContentValues().apply { put(MediaStore.MediaColumns.DISPLAY_NAME, m.groupValues[1]) }
                    if (contentResolver.update(ContentUris.withAppendedId(col, c.getLong(0)), v, null, null) > 0) renamed++
                } catch (_: Exception) { }
            }
        }
        return renamed
    }

    /**
     * Android's own favourite flag (MediaStore IS_FAVORITE). Tether owns the copy, so a direct update is tried first;
     * if Android refuses, it asks the user with the system favourite dialog. Answers "direct", "request", "denied".
     */
    private fun favorite(name: String, on: Boolean, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) { result.error("old", "Android 11 이상이 필요해요", null); return }
        val uri = findSaved(name) ?: run { result.error("notfound", "사진첩에서 $name 을 못 찾았어요 (먼저 사진첩에 저장돼야 해요)", null); return }
        try {
            val v = ContentValues().apply { put(MediaStore.MediaColumns.IS_FAVORITE, if (on) 1 else 0) }
            if (contentResolver.update(uri, v, null, null) > 0) { result.success("direct"); return }
        } catch (_: Exception) { }
        try {
            val pi = MediaStore.createFavoriteRequest(contentResolver, listOf(uri), on)
            pendingFavorite = result
            startIntentSenderForResult(pi.intentSender, REQ_FAVORITE, null, 0, 0, 0)
        } catch (e: Exception) {
            pendingFavorite = null
            result.error("failed", e.toString(), null)
        }
    }

    @Deprecated("startIntentSenderForResult result")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQ_FAVORITE) {
            pendingFavorite?.success(if (resultCode == RESULT_OK) "request" else "denied")
            pendingFavorite = null
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    companion object { private const val REQ_FAVORITE = 4711 }
}
