package dev.brijesh.propcremote

import android.Manifest
import android.app.DownloadManager
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import androidx.annotation.RequiresApi
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

class MainActivity : FlutterFragmentActivity() {
    companion object {
        private const val CHANNEL_NAME = "com.propc.remote/files"
        private const val SHARE_CHANNEL_NAME = "com.propc.remote/share"
        private const val RELATIVE_SUBDIR = "ProPcRemote"
        private const val STORAGE_PERMISSION_REQUEST_CODE = 4401
        private const val COPY_BUFFER_BYTES = 256 * 1024
    }

    private val uploads = java.util.concurrent.ConcurrentHashMap<String, Upload>()
    private class Upload(val source: java.io.InputStream) {
        val digest = java.security.MessageDigest.getInstance("SHA-256")
        fun read(count: Int): ByteArray {
            require(count in 1..(2 * 1024 * 1024))
            val bytes = ByteArray(count)
            var offset = 0
            while (offset < count) {
                val n = source.read(bytes, offset, count - offset)
                if (n < 0) break
                check(n > 0)
                offset += n
            }
            digest.update(bytes, 0, offset)
            return if (offset == count) bytes else bytes.copyOf(offset)
        }
    }

    private var pickerReply: MethodChannel.Result? = null
    private val picker = registerForActivityResult(
        androidx.activity.result.contract.ActivityResultContracts.OpenDocument()
    ) { uri ->
        pickerReply?.success(uri?.toString())
        pickerReply = null
    }

    private fun uploadTask(result: MethodChannel.Result, task: () -> Any?) {
        ioExecutor.execute {
            try {
                val value = task()
                result.success(value)
            } catch (e: Exception) {
                result.error("UPLOAD_IO", e.message, null)
            }
        }
    }

    // Legacy copies only. Never walk the download staging area or follow links.
    private fun clearUploadCache(keep: List<String>? = null): Long {
        var freed = 0L
        fun remove(file: File) {
            if (file.canonicalFile != file.absoluteFile || keep?.contains(file.path) == true) return
            if (file.isDirectory) file.listFiles()?.forEach { remove(it) }
            val size = if (file.isFile) file.length() else 0L
            if (file.delete()) freed += size
        }
        cacheDir.listFiles()?.filter {
            it.name.startsWith("propc_upload_") && it.isDirectory
        }?.forEach { remove(it) }
        if (keep != null) remove(File(cacheDir, "file_picker"))
        return freed
    }

    private val pendingShareQueue: ArrayDeque<Map<String, String>> = ArrayDeque()

    private data class PendingLegacyExport(
        val sourcePath: String,
        val fileName: String,
        val result: MethodChannel.Result,
    )

    private val ioExecutor: ExecutorService = Executors.newCachedThreadPool()
    private val pendingLegacyExports = mutableListOf<PendingLegacyExport>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ioExecutor.execute { runCatching { clearUploadCache() } }
        // Decode requests and encode replies away from the platform UI thread.
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "com.propc.remote/bulk",
            io.flutter.plugin.common.StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()).setMethodCallHandler { call, result ->
            if (call.method != "encrypt" && call.method != "decrypt") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val key = checkNotNull(call.argument<ByteArray>("key"))
            try {
                result.success(BulkCipher.apply(
                    call.method == "encrypt", key,
                    checkNotNull(call.argument<ByteArray>("nonce")),
                    checkNotNull(call.argument<ByteArray>("aad")),
                    checkNotNull(call.argument<ByteArray>("data"))
                ))
            } catch (_: java.security.GeneralSecurityException) {
                result.error("BULK_CIPHER", "Packet processing failed", null)
            } finally {
                key.fill(0)
            }
        }
        captureShareIntent(intent)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SHARE_CHANNEL_NAME)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "consumePendingShare" -> {
                        val payload = pendingShareQueue.removeFirstOrNull()
                        result.success(payload)
                    }
                    "consumeAllPendingShares" -> {
                        val batch = pendingShareQueue.toList()
                        pendingShareQueue.clear()
                        result.success(batch)
                    }
                    "sendEmail" -> handleSendEmail(
                        call.argument<String>("to"),
                        call.argument<String>("subject"),
                        call.argument<String>("body"),
                        result,
                    )
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickUpload" -> {
                        if (pickerReply != null) {
                            result.error("BUSY", "Picker already open", null)
                        } else {
                            pickerReply = result
                            try {
                                picker.launch(arrayOf("*/*"))
                            } catch (e: Exception) {
                                pickerReply = null
                                result.error("PICK", e.message, null)
                            }
                        }
                    }
                    "clearUploadCache" -> uploadTask(result) { clearUploadCache(call.argument<List<String>>("keep")) }
                    "uploadName" -> uploadTask(result) {
                        resolveDisplayName(Uri.parse(call.argument<String>("uri")!!))
                    }
                    "openUpload" -> uploadTask(result) {
                        val uri = Uri.parse(call.argument<String>("uri")!!)
                        require(uri.scheme == "content")
                        val key = java.util.UUID.randomUUID().toString()
                        val stream = checkNotNull(contentResolver.openInputStream(uri))
                        synchronized(uploads) {
                            if (ioExecutor.isShutdown) {
                                stream.close()
                                error("Activity closed")
                            }
                            uploads[key] = Upload(stream)
                        }
                        key
                    }
                    "readUpload" -> uploadTask(result) {
                        val upload = checkNotNull(uploads[call.argument<String>("key")!!])
                        upload.read(call.argument<Int>("count")!!)
                    }
                    "finishUpload" -> uploadTask(result) {
                        val upload = checkNotNull(uploads[call.argument<String>("key")!!])
                        check(upload.source.read() == -1) { "File grew during upload" }
                        upload.digest.digest().joinToString("") { "%02x".format(it) }
                    }
                    "closeUpload" -> uploadTask(result) {
                        uploads.remove(call.argument<String>("key")!!)?.source?.close()
                        null
                    }
                    "openFile" -> handleOpenFile(call.argument<String>("path"), result)
                    "exportToPublicDownloads" -> handleExportToPublicDownloads(
                        call.argument<String>("sourcePath"),
                        call.argument<String>("fileName"),
                        result,
                    )
                    "listPublicDownloads" -> handleListPublicDownloads(result)
                    "fileExists" -> handleFileExists(call.argument<String>("path"), result)
                    "fileLength" -> handleFileLength(call.argument<String>("path"), result)
                    "readFileBytes" -> handleReadFileBytes(call.argument<String>("path"), result)
                    "deleteFile" -> handleDeleteFile(call.argument<String>("path"), result)
                    "copyToTempFile" -> handleCopyToTempFile(
                        call.argument<String>("uri"),
                        call.argument<String>("tempPath"),
                        result,
                    )
                    "openPublicDownloadsFolder" -> handleOpenPublicDownloadsFolder(result)
                    else -> result.notImplemented()
                }
            }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureShareIntent(intent)
    }

    private fun resolveDisplayName(uri: Uri): String {
        var displayName = "shared_file"
        try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    val n = c.getString(0)
                    if (!n.isNullOrBlank()) displayName = n
                }
            }
        } catch (_: Exception) {}
        return displayName
    }

    private fun captureShareIntent(intent: Intent?) {
        val action = intent?.action ?: return
        if (action == Intent.ACTION_SEND_MULTIPLE) {
            val uris = mutableListOf<Uri>()
            val extraList: ArrayList<Uri>? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
            }
            if (extraList != null) {
                uris.addAll(extraList.filterNotNull())
            } else {
                intent.clipData?.let { clip ->
                    for (i in 0 until clip.itemCount) {
                        clip.getItemAt(i)?.uri?.let { uris.add(it) }
                    }
                }
            }
            for (uri in uris) {
                if (uri.scheme != "content") continue
                pendingShareQueue.addLast(
                    mapOf(
                        "type" to "file",
                        "uri" to uri.toString(),
                        "fileName" to "",
                    ),
                )
            }
            return
        }
        if (action != Intent.ACTION_SEND) return
        val streamUri: Uri? = (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(Intent.EXTRA_STREAM)
        }) ?: intent.clipData?.let { clip ->
            if (clip.itemCount > 0) clip.getItemAt(0)?.uri else null
        }
        if (streamUri != null && streamUri.scheme == "content") {
            pendingShareQueue.addLast(
                mapOf(
                    "type" to "file",
                    "uri" to streamUri.toString(),
                    "fileName" to "",
                ),
            )
            return
        }
        val sharedText = intent.getStringExtra(Intent.EXTRA_TEXT)
        if (!sharedText.isNullOrEmpty()) {
            pendingShareQueue.addLast(mapOf("type" to "text", "text" to sharedText))
        }
    }

    override fun onDestroy() {
        synchronized(uploads) {
            ioExecutor.shutdown()
            uploads.values.forEach { runCatching { it.source.close() } }
            uploads.clear()
        }
        super.onDestroy()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != STORAGE_PERMISSION_REQUEST_CODE) return

        val granted = grantResults.isNotEmpty() &&
            grantResults.all { it == PackageManager.PERMISSION_GRANTED }
        val pending = pendingLegacyExports.toList()
        pendingLegacyExports.clear()
        for (item in pending) {
            if (!granted) {
                item.result.success(null)
            } else {
                ioExecutor.execute {
                    val exported = exportLegacyPublicDownload(File(item.sourcePath), item.fileName)
                    runOnUiThread { item.result.success(exported) }
                }
            }
        }
    }

    private fun handleOpenFile(path: String?, result: MethodChannel.Result) {
        if (path.isNullOrBlank()) {
            result.success(false)
            return
        }
        try {
            val uri: Uri
            val mime: String
            if (path.startsWith("content://")) {
                uri = Uri.parse(path)
                mime = contentResolver.getType(uri) ?: "*/*"
            } else {
                val file = File(path)
                if (!file.exists()) {
                    result.success(false)
                    return
                }
                uri = FileProvider.getUriForFile(
                    this,
                    "${applicationContext.packageName}.fileprovider",
                    file,
                )
                mime = resolveMimeType(file.name)
            }
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, mime)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(Intent.createChooser(intent, "Open with"))
            result.success(true)
        } catch (_: Exception) {
            result.success(false)
        }
    }

    private fun handleExportToPublicDownloads(
        sourcePath: String?,
        rawFileName: String?,
        result: MethodChannel.Result,
    ) {
        if (sourcePath.isNullOrBlank() || rawFileName.isNullOrBlank()) {
            result.success(null)
            return
        }
        val sourceFile = File(sourcePath)
        if (!sourceFile.exists() || !sourceFile.isFile) {
            result.success(null)
            return
        }
        val safeName = sanitizeFileName(rawFileName)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ioExecutor.execute {
                val exported = exportMediaStoreDownload(sourceFile, safeName)
                runOnUiThread { result.success(exported) }
            }
        } else {
            val hasWrite = ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.WRITE_EXTERNAL_STORAGE,
            ) == PackageManager.PERMISSION_GRANTED
            if (hasWrite) {
                ioExecutor.execute {
                    val exported = exportLegacyPublicDownload(sourceFile, safeName)
                    runOnUiThread { result.success(exported) }
                }
            } else {
                val shouldAsk = pendingLegacyExports.isEmpty()
                pendingLegacyExports.add(PendingLegacyExport(sourcePath, safeName, result))
                if (shouldAsk) {
                    ActivityCompat.requestPermissions(
                        this,
                        arrayOf(
                            Manifest.permission.WRITE_EXTERNAL_STORAGE,
                            Manifest.permission.READ_EXTERNAL_STORAGE,
                        ),
                        STORAGE_PERMISSION_REQUEST_CODE,
                    )
                }
            }
        }
    }

    @RequiresApi(Build.VERSION_CODES.Q)
    private fun exportMediaStoreDownload(sourceFile: File, safeName: String): Map<String, Any>? {
        val resolver = applicationContext.contentResolver
        val mime = resolveMimeType(safeName)
        val relativeDir = "${Environment.DIRECTORY_DOWNLOADS}/$RELATIVE_SUBDIR"
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, safeName)
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            put(MediaStore.MediaColumns.RELATIVE_PATH, relativeDir)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }

        var insertedUri: Uri? = null
        return try {
            insertedUri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: return null
            resolver.openOutputStream(insertedUri)?.use { out ->
                FileInputStream(sourceFile).use { input ->
                    val buffer = ByteArray(COPY_BUFFER_BYTES)
                    while (true) {
                        val read = input.read(buffer)
                        if (read <= 0) break
                        out.write(buffer, 0, read)
                    }
                    out.flush()
                }
            } ?: run {
                resolver.delete(insertedUri, null, null)
                return null
            }

            val finishValues = ContentValues().apply {
                put(MediaStore.MediaColumns.IS_PENDING, 0)
            }
            resolver.update(insertedUri, finishValues, null, null)

            var actualName = safeName
            resolver.query(
                insertedUri,
                arrayOf(MediaStore.MediaColumns.DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(MediaStore.MediaColumns.DISPLAY_NAME)
                    if (idx >= 0) {
                        actualName = cursor.getString(idx) ?: safeName
                    }
                }
            }

            try {
                sourceFile.delete()
            } catch (_: Exception) {}

            mapOf(
                "path" to insertedUri.toString(),
                "displayPath" to "Downloads/$RELATIVE_SUBDIR/$actualName",
                "name" to actualName,
            )
        } catch (_: Exception) {
            if (insertedUri != null) {
                try {
                    resolver.delete(insertedUri, null, null)
                } catch (_: Exception) {}
            }
            null
        }
    }

    @Suppress("DEPRECATION")
    private fun exportLegacyPublicDownload(sourceFile: File, safeName: String): Map<String, Any>? {
        return try {
            val publicDownloads = Environment.getExternalStoragePublicDirectory(
                Environment.DIRECTORY_DOWNLOADS,
            )
            val targetDir = File(publicDownloads, RELATIVE_SUBDIR)
            if (!targetDir.exists() && !targetDir.mkdirs()) return null

            val destFile = resolveUniqueFile(targetDir, safeName)
            FileInputStream(sourceFile).use { input ->
                FileOutputStream(destFile).use { out ->
                    val buffer = ByteArray(COPY_BUFFER_BYTES)
                    while (true) {
                        val read = input.read(buffer)
                        if (read <= 0) break
                        out.write(buffer, 0, read)
                    }
                    out.flush()
                }
            }

            MediaScannerConnection.scanFile(
                applicationContext,
                arrayOf(destFile.absolutePath),
                arrayOf(resolveMimeType(destFile.name)),
                null,
            )
            try {
                sourceFile.delete()
            } catch (_: Exception) {}

            mapOf(
                "path" to destFile.absolutePath,
                "displayPath" to "Downloads/$RELATIVE_SUBDIR/${destFile.name}",
                "name" to destFile.name,
            )
        } catch (_: Exception) {
            null
        }
    }

    private fun handleListPublicDownloads(result: MethodChannel.Result) {
        ioExecutor.execute {
            val list = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                listMediaStoreDownloads()
            } else {
                listLegacyDownloads()
            }
            runOnUiThread { result.success(list) }
        }
    }

    @RequiresApi(Build.VERSION_CODES.Q)
    private fun listMediaStoreDownloads(): List<Map<String, Any>> {
        val out = mutableListOf<Map<String, Any>>()
        val resolver = applicationContext.contentResolver
        val projection = arrayOf(
            MediaStore.MediaColumns._ID,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.SIZE,
            MediaStore.MediaColumns.DATE_MODIFIED,
        )
        val selection = "${MediaStore.MediaColumns.IS_PENDING} = 0 AND " +
            "${MediaStore.MediaColumns.RELATIVE_PATH} LIKE ?"
        val selectionArgs = arrayOf("${Environment.DIRECTORY_DOWNLOADS}/$RELATIVE_SUBDIR%")
        val sortOrder = "${MediaStore.MediaColumns.DATE_MODIFIED} DESC"
        val formatter = SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US)

        try {
            resolver.query(
                MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                projection,
                selection,
                selectionArgs,
                sortOrder,
            )?.use { cursor ->
                val idCol = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
                val nameCol = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.DISPLAY_NAME)
                val sizeCol = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.SIZE)
                val modCol = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.DATE_MODIFIED)
                while (cursor.moveToNext()) {
                    val id = cursor.getLong(idCol)
                    val name = cursor.getString(nameCol) ?: continue
                    val size = cursor.getLong(sizeCol)
                    val modSec = cursor.getLong(modCol)
                    val uri = ContentUris.withAppendedId(
                        MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                        id,
                    )
                    out.add(
                        mapOf(
                            "path" to uri.toString(),
                            "displayPath" to "Downloads/$RELATIVE_SUBDIR/$name",
                            "name" to name,
                            "sizeBytes" to size,
                            "modified" to formatter.format(Date(modSec * 1000L)),
                        ),
                    )
                }
            }
        } catch (_: Exception) {}
        return out
    }

    @Suppress("DEPRECATION")
    private fun listLegacyDownloads(): List<Map<String, Any>> {
        val hasRead = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.READ_EXTERNAL_STORAGE,
        ) == PackageManager.PERMISSION_GRANTED
        if (!hasRead) return emptyList()

        val dir = File(
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
            RELATIVE_SUBDIR,
        )
        if (!dir.exists() || !dir.isDirectory) return emptyList()

        val formatter = SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US)
        return (dir.listFiles() ?: emptyArray())
            .filter { it.isFile && !it.name.endsWith(".propc.part") }
            .sortedByDescending { it.lastModified() }
            .map { file ->
                mapOf(
                    "path" to file.absolutePath,
                    "displayPath" to "Downloads/$RELATIVE_SUBDIR/${file.name}",
                    "name" to file.name,
                    "sizeBytes" to file.length(),
                    "modified" to formatter.format(Date(file.lastModified())),
                )
            }
    }

    private fun handleFileExists(path: String?, result: MethodChannel.Result) {
        if (path.isNullOrBlank()) {
            result.success(false)
            return
        }
        if (!path.startsWith("content://")) {
            result.success(File(path).exists())
            return
        }
        ioExecutor.execute {
            val exists = try {
                contentResolver.query(
                    Uri.parse(path),
                    arrayOf(MediaStore.MediaColumns._ID),
                    null,
                    null,
                    null,
                )?.use { it.moveToFirst() } == true
            } catch (_: Exception) {
                false
            }
            runOnUiThread { result.success(exists) }
        }
    }

    private fun handleFileLength(path: String?, result: MethodChannel.Result) {
        if (path.isNullOrBlank()) {
            result.success(0L)
            return
        }
        if (!path.startsWith("content://")) {
            result.success(File(path).length())
            return
        }
        ioExecutor.execute {
            var len = try {
                contentResolver.query(
                    Uri.parse(path),
                    arrayOf(OpenableColumns.SIZE),
                    null,
                    null,
                    null,
                )?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val idx = cursor.getColumnIndex(OpenableColumns.SIZE)
                        if (idx >= 0) cursor.getLong(idx) else 0L
                    } else {
                        0L
                    }
                } ?: 0L
            } catch (_: Exception) {
                0L
            }
            if (len <= 0L) {
                len = try {
                    contentResolver.openAssetFileDescriptor(Uri.parse(path), "r")?.use { afd ->
                        if (afd.length > 0L) afd.length else 0L
                    } ?: 0L
                } catch (_: Exception) {
                    0L
                }
            }
            runOnUiThread { result.success(len) }
        }
    }

    private fun handleReadFileBytes(path: String?, result: MethodChannel.Result) {
        if (path.isNullOrBlank()) {
            result.success(ByteArray(0))
            return
        }
        ioExecutor.execute {
            val bytes = try {
                if (path.startsWith("content://")) {
                    contentResolver.openInputStream(Uri.parse(path))?.use { it.readBytes() }
                        ?: ByteArray(0)
                } else {
                    File(path).readBytes()
                }
            } catch (_: Exception) {
                ByteArray(0)
            }
            runOnUiThread { result.success(bytes) }
        }
    }

    private fun handleDeleteFile(path: String?, result: MethodChannel.Result) {
        if (path.isNullOrBlank()) {
            result.success(false)
            return
        }
        ioExecutor.execute {
            val deleted = try {
                if (path.startsWith("content://")) {
                    contentResolver.delete(Uri.parse(path), null, null) > 0
                } else {
                    val f = File(path)
                    f.exists() && f.delete()
                }
            } catch (_: Exception) {
                false
            }
            runOnUiThread { result.success(deleted) }
        }
    }

    private fun handleCopyToTempFile(
        uriStr: String?,
        tempPath: String?,
        result: MethodChannel.Result,
    ) {
        if (uriStr.isNullOrBlank() || tempPath.isNullOrBlank()) {
            result.success(false)
            return
        }
        ioExecutor.execute {
            val ok = try {
                val input = contentResolver.openInputStream(Uri.parse(uriStr))
                if (input == null) {
                    false
                } else {
                    input.use { src ->
                        FileOutputStream(File(tempPath)).use { dst ->
                            val buffer = ByteArray(COPY_BUFFER_BYTES)
                            while (true) {
                                val read = src.read(buffer)
                                if (read <= 0) break
                                dst.write(buffer, 0, read)
                            }
                            dst.flush()
                        }
                    }
                    true
                }
            } catch (_: Exception) {
                false
            }
            runOnUiThread { result.success(ok) }
        }
    }

    private fun handleSendEmail(
        to: String?,
        subject: String?,
        body: String?,
        result: MethodChannel.Result,
    ) {
        if (to.isNullOrBlank()) {
            result.success(false)
            return
        }
        try {
            val mailtoUri = Uri.Builder()
                .scheme("mailto")
                .opaquePart(to)
                .build()
            val intent = Intent(Intent.ACTION_SENDTO, mailtoUri).apply {
                putExtra(Intent.EXTRA_EMAIL, arrayOf(to))
                if (!subject.isNullOrBlank()) putExtra(Intent.EXTRA_SUBJECT, subject)
                if (!body.isNullOrBlank()) putExtra(Intent.EXTRA_TEXT, body)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            result.success(true)
        } catch (_: Exception) {
            result.success(false)
        }
    }

    private fun handleOpenPublicDownloadsFolder(result: MethodChannel.Result) {
        try {
            val intent = Intent(DownloadManager.ACTION_VIEW_DOWNLOADS).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            result.success(true)
        } catch (_: Exception) {
            result.success(false)
        }
    }

    private fun resolveUniqueFile(dir: File, safeName: String): File {
        val base = File(dir, safeName)
        if (!base.exists()) return base
        val dot = safeName.lastIndexOf('.')
        val stem = if (dot > 0) safeName.substring(0, dot) else safeName
        val ext = if (dot > 0) safeName.substring(dot) else ""
        for (i in 1 until 1000) {
            val candidate = File(dir, "$stem ($i)$ext")
            if (!candidate.exists()) return candidate
        }
        return base
    }

    private fun sanitizeFileName(rawName: String): String {
        val base = rawName.split('/', '\\').lastOrNull { it.isNotEmpty() } ?: ""
        var cleaned = base.replace(Regex("[<>:\"/\\\\|?*\\x00-\\x1F]"), "_").trim()
        while (cleaned.endsWith('.')) {
            cleaned = cleaned.dropLast(1).trim()
        }
        return if (cleaned.isEmpty() || cleaned == "." || cleaned == "..") "download" else cleaned
    }

    private fun resolveMimeType(fileName: String): String {
        val ext = fileName.substringAfterLast('.', "").lowercase(Locale.US)
        if (ext.isEmpty()) return "application/octet-stream"
        return MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext)
            ?: "application/octet-stream"
    }
}
