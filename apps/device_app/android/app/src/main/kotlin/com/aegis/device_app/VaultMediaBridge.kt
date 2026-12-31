package com.aegis.device_app

import android.Manifest
import android.app.Activity
import android.app.RecoverableSecurityException
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.media.MediaMetadataRetriever
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.util.Log
import android.webkit.MimeTypeMap
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.concurrent.Executors

/**
 * Native Android bridge for:
 * 1. Picking gallery photos/videos/files while retaining original content URIs.
 * 2. Deleting original gallery items (Scoped Storage API 24-36) AFTER verified vault encryption.
 * 3. Persisting & restoring encrypted vault backups across uninstalls via SAF document tree.
 */
class VaultMediaBridge(private val activity: Activity) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL = "aegis/vault_media"
        const val TAG = "VaultMediaBridge"
        const val PICK_MEDIA_REQUEST_CODE = 4301
        const val DELETE_MEDIA_REQUEST_CODE = 4302
        const val PICK_BACKUP_TREE_CODE = 4303
        const val MANAGE_FILES_REQUEST_CODE = 4305
    }

    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    private var pendingPickResult: MethodChannel.Result? = null
    private var pendingDeleteResult: MethodChannel.Result? = null
    private var pendingTreeResult: MethodChannel.Result? = null
    private var pendingManageFilesResult: MethodChannel.Result? = null

    private var pendingDocDeleted = 0
    private var pendingDocFailed = 0
    private var pendingMediaCount = 0

    // Queue used only on Android 10 (API 29) when RecoverableSecurityException prompts per item.
    private val api29DeleteQueue = ArrayDeque<Uri>()
    private var api29DeletedCount = 0
    private var api29FailedCount = 0

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "hasAllFilesAccess" -> result.success(hasAllFilesAccessCompat())
            "requestAllFilesAccess" -> requestAllFilesAccess(result)
            "pickAndStage" -> {
                val kind = call.argument<String>("kind") ?: "media"
                pickAndStage(kind, result)
            }
            "deleteOriginals" -> {
                val uris = call.argument<List<String>>("uris") ?: emptyList()
                deleteOriginals(uris, result)
            }
            "cleanupPaths" -> {
                val paths = call.argument<List<String>>("paths") ?: emptyList()
                ioExecutor.execute {
                    val cacheRoot = activity.cacheDir.canonicalFile
                    for (p in paths) {
                        runCatching {
                            val target = File(p).canonicalFile
                            if (target.path.startsWith(cacheRoot.path + File.separator)) {
                                if (target.isDirectory) target.deleteRecursively() else target.delete()
                            }
                        }
                    }
                    mainHandler.post { result.success(true) }
                }
            }
            "pickBackupFolder" -> pickBackupFolder(result)
            "hasTreePermission" -> {
                val uriStr = call.argument<String>("treeUri")
                if (uriStr.isNullOrBlank()) {
                    result.success(false)
                } else {
                    val ok = runCatching {
                        activity.contentResolver.persistedUriPermissions.any {
                            it.uri.toString() == uriStr && it.isReadPermission && it.isWritePermission
                        }
                    }.getOrDefault(false)
                    result.success(ok)
                }
            }
            "syncToBackupTree" -> {
                val treeUri = call.argument<String>("treeUri")
                val upsert = call.argument<List<Map<String, String>>>("upsert") ?: emptyList()
                val deleteNames = call.argument<List<String>>("deleteNames") ?: emptyList()
                if (treeUri.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "treeUri is required", null)
                    return
                }
                syncToBackupTree(treeUri, upsert, deleteNames, result)
            }
            "stageBackupFromTree" -> {
                val treeUri = call.argument<String>("treeUri")
                if (treeUri.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "treeUri is required", null)
                    return
                }
                stageBackupFromTree(treeUri, result)
            }
            "generateThumbnail" -> {
                val path = call.argument<String>("path")
                val isVideo = call.argument<Boolean>("isVideo") ?: false
                val maxDim = call.argument<Int>("maxDim") ?: 360
                if (path.isNullOrBlank()) {
                    result.success(null)
                    return
                }
                generateThumbnail(path, isVideo, maxDim, result)
            }
            "playTempVideo" -> {
                val path = call.argument<String>("path")
                val title = call.argument<String>("title") ?: "معاينة الفيديو"
                if (path.isNullOrBlank() || !File(path).exists()) {
                    result.error("INVALID_PATH", "Video file not found", null)
                    return
                }
                val intent = Intent(activity, VideoPreviewActivity::class.java).apply {
                    putExtra(VideoPreviewActivity.EXTRA_VIDEO_PATH, path)
                    putExtra(VideoPreviewActivity.EXTRA_TITLE, title)
                }
                activity.startActivity(intent)
                result.success(true)
            }
            "saveBatchToGallery" -> {
                val items = call.argument<List<Map<String, String>>>("items") ?: emptyList()
                saveBatchToGallery(items, result)
            }
            "exportBatchToTree" -> {
                val treeUri = call.argument<String>("treeUri")
                val items = call.argument<List<Map<String, String>>>("items") ?: emptyList()
                if (treeUri.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "treeUri is required", null)
                    return
                }
                exportBatchToTree(treeUri, items, result)
            }
            else -> result.notImplemented()
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        when (requestCode) {
            PICK_MEDIA_REQUEST_CODE -> {
                val res = pendingPickResult ?: return true
                pendingPickResult = null
                if (resultCode != Activity.RESULT_OK || data == null) {
                    res.success(emptyList<Map<String, String>>())
                    return true
                }
                val uris = extractUris(data)
                if (uris.isEmpty()) {
                    res.success(emptyList<Map<String, String>>())
                    return true
                }
                stagePickedUris(uris, res)
                return true
            }
            DELETE_MEDIA_REQUEST_CODE -> {
                if (Build.VERSION.SDK_INT == Build.VERSION_CODES.Q && api29DeleteQueue.isNotEmpty()) {
                    if (resultCode == Activity.RESULT_OK) api29DeletedCount++ else api29FailedCount++
                    processNextApi29Delete()
                    return true
                }
                val res = pendingDeleteResult ?: return true
                pendingDeleteResult = null
                val approved = resultCode == Activity.RESULT_OK
                val deleted = if (approved) pendingDocDeleted + pendingMediaCount else pendingDocDeleted
                val failed = if (approved) pendingDocFailed else pendingDocFailed + pendingMediaCount
                Log.d(TAG, "onActivityResult DELETE_MEDIA resultCode=$resultCode deleted=$deleted")
                res.success(
                    mapOf(
                        "deletedCount" to deleted,
                        "failedCount" to failed,
                        "cancelled" to !approved,
                    )
                )
                return true
            }
            MANAGE_FILES_REQUEST_CODE -> {
                val res = pendingManageFilesResult ?: return true
                pendingManageFilesResult = null
                res.success(hasAllFilesAccessCompat())
                return true
            }
            PICK_BACKUP_TREE_CODE -> {
                val res = pendingTreeResult ?: return true
                pendingTreeResult = null
                val treeUri = data?.data
                if (resultCode != Activity.RESULT_OK || treeUri == null) {
                    res.success(null)
                    return true
                }
                val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                runCatching {
                    activity.contentResolver.takePersistableUriPermission(treeUri, flags)
                }
                res.success(treeUri.toString())
                return true
            }
            else -> return false
        }
    }

    private fun pickAndStage(kind: String, result: MethodChannel.Result) {
        if (pendingPickResult != null) {
            result.error("BUSY", "Another file picker is already active", null)
            return
        }
        val intent = buildPickerIntent(kind)
        pendingPickResult = result
        try {
            activity.startActivityForResult(intent, PICK_MEDIA_REQUEST_CODE)
        } catch (e: Exception) {
            // Fallback to ACTION_GET_CONTENT if Photo Picker or OPEN_DOCUMENT fails.
            val fallback = Intent(Intent.ACTION_GET_CONTENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                type = when (kind) {
                    "image" -> "image/*"
                    "video" -> "video/*"
                    "media" -> "*/*"
                    else -> "*/*"
                }
                if (kind == "media") {
                    putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/*", "video/*"))
                }
            }
            try {
                activity.startActivityForResult(
                    Intent.createChooser(fallback, null),
                    PICK_MEDIA_REQUEST_CODE
                )
            } catch (e2: Exception) {
                pendingPickResult = null
                result.error("PICKER_ERROR", e2.message ?: e.message, null)
            }
        }
    }

    private fun buildPickerIntent(kind: String): Intent {
        if (kind != "any" && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val photoPicker = Intent(MediaStore.ACTION_PICK_IMAGES).apply {
                putExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, MediaStore.getPickImagesMaxLimit())
                when (kind) {
                    "image" -> type = "image/*"
                    "video" -> type = "video/*"
                }
            }
            if (photoPicker.resolveActivity(activity.packageManager) != null) {
                return photoPicker
            }
        }

        return Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            )
            when (kind) {
                "image" -> type = "image/*"
                "video" -> type = "video/*"
                "media" -> {
                    type = "*/*"
                    putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/*", "video/*"))
                }
                else -> type = "*/*"
            }
        }
    }

    private fun extractUris(data: Intent): List<Uri> {
        val list = mutableListOf<Uri>()
        val clip = data.clipData
        if (clip != null) {
            for (i in 0 until clip.itemCount) {
                clip.getItemAt(i).uri?.let { list.add(it) }
            }
        }
        data.data?.let { single ->
            if (!list.contains(single)) list.add(single)
        }
        return list
    }

    private fun stagePickedUris(uris: List<Uri>, result: MethodChannel.Result) {
        ioExecutor.execute {
            val stageDir = File(activity.cacheDir, "vault_stage").apply { mkdirs() }
            val staged = mutableListOf<Map<String, String>>()
            val resolver = activity.contentResolver

            for (uri in uris) {
                try {
                    val mime = resolver.getType(uri)
                    val displayName = queryDisplayName(uri) ?: fallbackName(mime)
                    val safeName = displayName.replace(Regex("[\\\\/:*?\"<>|]"), "_")
                    val outFile = File(stageDir, "${System.nanoTime()}_$safeName")

                    resolver.openInputStream(uri)?.use { input ->
                        FileOutputStream(outFile).use { output ->
                            input.copyTo(output, bufferSize = 64 * 1024)
                            output.fd.sync()
                        }
                    } ?: continue

                    val deletable = resolveDeletableUri(uri, mime)?.toString() ?: ""
                    staged.add(
                        mapOf(
                            "tempPath" to outFile.absolutePath,
                            "displayName" to displayName,
                            "sourceUri" to deletable,
                            "mimeType" to (mime ?: ""),
                        )
                    )
                } catch (_: Exception) {
                    // Skip unreadable item without aborting remaining items.
                }
            }

            mainHandler.post { result.success(staged) }
        }
    }

    private fun queryDisplayName(uri: Uri): String? {
        runCatching {
            activity.contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME),
                null,
                null,
                null
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) {
                        val value = cursor.getString(idx)
                        if (!value.isNullOrBlank()) return value
                    }
                }
            }
        }
        return uri.lastPathSegment?.substringAfterLast('/')?.takeIf { it.isNotBlank() }
    }

    private fun fallbackName(mime: String?): String {
        val ts = System.currentTimeMillis()
        return when {
            mime?.startsWith("image/") == true -> "IMG_$ts.${mime.substringAfter('/').substringBefore('+')}"
            mime?.startsWith("video/") == true -> "VID_$ts.${mime.substringAfter('/')}"
            else -> "FILE_$ts.bin"
        }
    }

    private fun resolveDeletableUri(uri: Uri, mime: String?): Uri? {
        val authority = uri.authority ?: return uri
        if (authority == MediaStore.AUTHORITY) {
            val path = uri.path.orEmpty()
            // Android 13/14 Photo Picker URIs look like:
            // /picker/0/com.android.providers.media.photopicker/media/<id>
            // /picker_get_content/0/.../media/<id>
            if (path.startsWith("/picker")) {
                val id = uri.lastPathSegment?.toLongOrNull() ?: return null
                val collection = when {
                    mime?.startsWith("video/") == true -> MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                    mime?.startsWith("audio/") == true -> MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
                    mime?.startsWith("image/") == true -> MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                    else -> MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                }
                return ContentUris.withAppendedId(collection, id)
            }
            return uri
        }

        if (authority == "com.android.providers.media.documents") {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val mapped = runCatching { MediaStore.getMediaUri(activity, uri) }.getOrNull()
                if (mapped != null) return mapped
            }
            val docId = runCatching { DocumentsContract.getDocumentId(uri) }.getOrNull()
            if (docId != null && docId.contains(':')) {
                val parts = docId.split(':', limit = 2)
                val id = parts[1].toLongOrNull()
                if (id != null) {
                    val collection = when (parts[0]) {
                        "image" -> MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                        "video" -> MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                        "audio" -> MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
                        else -> MediaStore.Files.getContentUri("external")
                    }
                    return ContentUris.withAppendedId(collection, id)
                }
            }
        }

        return uri
    }

    private fun deleteOriginals(uriStrings: List<String>, result: MethodChannel.Result) {
        if (pendingDeleteResult != null) {
            result.error("BUSY", "Another delete operation is in progress", null)
            return
        }
        val parsed = uriStrings.filter { it.isNotBlank() }.mapNotNull {
            runCatching { Uri.parse(it) }.getOrNull()
        }
        if (parsed.isEmpty()) {
            result.success(mapOf("deletedCount" to 0, "failedCount" to 0, "cancelled" to false))
            return
        }

        ioExecutor.execute {
            val mediaUris = mutableListOf<Uri>()
            val docUris = mutableListOf<Uri>()
            for (uri in parsed) {
                if (uri.authority == MediaStore.AUTHORITY) {
                    mediaUris.add(uri)
                } else {
                    docUris.add(uri)
                }
            }

            var docDeleted = 0
            var docFailed = 0
            for (uri in docUris) {
                val deleted = runCatching {
                    DocumentsContract.deleteDocument(activity.contentResolver, uri)
                }.getOrElse {
                    runCatching {
                        activity.contentResolver.delete(uri, null, null) > 0
                    }.getOrDefault(false)
                }
                if (deleted) docDeleted++ else docFailed++
            }

            if (mediaUris.isEmpty()) {
                mainHandler.post {
                    result.success(
                        mapOf(
                            "deletedCount" to docDeleted,
                            "failedCount" to docFailed,
                            "cancelled" to false,
                        )
                    )
                }
                return@execute
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                if (hasAllFilesAccessCompat()) {
                    var mDeleted = 0
                    var mFailed = 0
                    for (u in mediaUris) {
                        if (deleteMediaSilently(u)) mDeleted++ else mFailed++
                    }
                    Log.d(TAG, "Silent AllFiles delete finished: deleted=$mDeleted failed=$mFailed")
                    mainHandler.post {
                        result.success(
                            mapOf(
                                "deletedCount" to docDeleted + mDeleted,
                                "failedCount" to docFailed + mFailed,
                                "cancelled" to false,
                            )
                        )
                    }
                    return@execute
                }

                try {
                    val pendingIntent = MediaStore.createDeleteRequest(
                        activity.contentResolver,
                        mediaUris
                    )
                    mainHandler.post {
                        pendingDeleteResult = result
                        pendingDocDeleted = docDeleted
                        pendingDocFailed = docFailed
                        pendingMediaCount = mediaUris.size
                        try {
                            activity.startIntentSenderForResult(
                                pendingIntent.intentSender,
                                DELETE_MEDIA_REQUEST_CODE,
                                null,
                                0,
                                0,
                                0
                            )
                        } catch (e: Exception) {
                            Log.e(TAG, "startIntentSenderForResult failed", e)
                            pendingDeleteResult = null
                            result.success(
                                mapOf(
                                    "deletedCount" to docDeleted,
                                    "failedCount" to docFailed + mediaUris.size,
                                    "cancelled" to false,
                                )
                            )
                        }
                    }
                } catch (e: Exception) {
                    Log.e(TAG, "createDeleteRequest failed, trying silent fallback", e)
                    var mDeleted = 0
                    var mFailed = 0
                    for (u in mediaUris) {
                        if (deleteMediaSilently(u)) mDeleted++ else mFailed++
                    }
                    mainHandler.post {
                        result.success(
                            mapOf(
                                "deletedCount" to docDeleted + mDeleted,
                                "failedCount" to docFailed + mFailed,
                                "cancelled" to false,
                            )
                        )
                    }
                }
                return@execute
            }

            if (Build.VERSION.SDK_INT == Build.VERSION_CODES.Q) {
                if (hasAllFilesAccessCompat()) {
                    var qDeleted = 0
                    var qFailed = 0
                    for (u in mediaUris) {
                        if (deleteMediaSilently(u)) qDeleted++ else qFailed++
                    }
                    mainHandler.post {
                        result.success(
                            mapOf(
                                "deletedCount" to docDeleted + qDeleted,
                                "failedCount" to docFailed + qFailed,
                                "cancelled" to false,
                            )
                        )
                    }
                    return@execute
                }
                mainHandler.post {
                    pendingDeleteResult = result
                    api29DeletedCount = docDeleted
                    api29FailedCount = docFailed
                    api29DeleteQueue.clear()
                    api29DeleteQueue.addAll(mediaUris)
                    processNextApi29Delete()
                }
                return@execute
            }

            // API 24-28 direct MediaStore delete
            var legacyDeleted = 0
            var legacyFailed = 0
            for (u in mediaUris) {
                val ok = runCatching {
                    activity.contentResolver.delete(u, null, null) > 0
                }.getOrDefault(false)
                if (ok) legacyDeleted++ else legacyFailed++
            }
            mainHandler.post {
                result.success(
                    mapOf(
                        "deletedCount" to docDeleted + legacyDeleted,
                        "failedCount" to docFailed + legacyFailed,
                        "cancelled" to false,
                    )
                )
            }
        }
    }

    private fun processNextApi29Delete() {
        if (Build.VERSION.SDK_INT != Build.VERSION_CODES.Q) return
        while (api29DeleteQueue.isNotEmpty()) {
            val nextUri = api29DeleteQueue.removeFirst()
            try {
                val rows = activity.contentResolver.delete(nextUri, null, null)
                if (rows > 0) api29DeletedCount++ else api29FailedCount++
            } catch (sec: SecurityException) {
                val recoverable = sec as? RecoverableSecurityException
                if (recoverable != null) {
                    try {
                        activity.startIntentSenderForResult(
                            recoverable.userAction.actionIntent.intentSender,
                            DELETE_MEDIA_REQUEST_CODE,
                            null,
                            0,
                            0,
                            0
                        )
                        return
                    } catch (_: Exception) {
                        api29FailedCount++
                    }
                } else {
                    api29FailedCount++
                }
            } catch (_: Exception) {
                api29FailedCount++
            }
        }
        val res = pendingDeleteResult ?: return
        pendingDeleteResult = null
        res.success(
            mapOf(
                "deletedCount" to api29DeletedCount,
                "failedCount" to api29FailedCount,
                "cancelled" to false,
            )
        )
    }

    private fun pickBackupFolder(result: MethodChannel.Result) {
        if (pendingTreeResult != null) {
            result.error("BUSY", "Backup folder picker already open", null)
            return
        }
        pendingTreeResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PREFIX_URI_PERMISSION
            )
        }
        try {
            activity.startActivityForResult(intent, PICK_BACKUP_TREE_CODE)
        } catch (e: Exception) {
            pendingTreeResult = null
            result.error("PICKER_ERROR", e.message, null)
        }
    }

    private fun listTreeChildren(treeUri: Uri): Map<String, Uri> {
        val resolver = activity.contentResolver
        val treeDocId = DocumentsContract.getTreeDocumentId(treeUri)
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, treeDocId)
        val map = mutableMapOf<String, Uri>()
        resolver.query(
            childrenUri,
            arrayOf(
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            ),
            null,
            null,
            null
        )?.use { cursor ->
            val idIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
            val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            while (cursor.moveToNext()) {
                val docId = if (idIdx >= 0) cursor.getString(idIdx) else null
                val name = if (nameIdx >= 0) cursor.getString(nameIdx) else null
                if (!docId.isNullOrBlank() && !name.isNullOrBlank()) {
                    map[name] = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
                }
            }
        }
        return map
    }

    private fun syncToBackupTree(
        treeUriStr: String,
        upsert: List<Map<String, String>>,
        deleteNames: List<String>,
        result: MethodChannel.Result,
    ) {
        ioExecutor.execute {
            try {
                val treeUri = Uri.parse(treeUriStr)
                val resolver = activity.contentResolver
                val existing = listTreeChildren(treeUri)
                val parentDocUri = DocumentsContract.buildDocumentUriUsingTree(
                    treeUri,
                    DocumentsContract.getTreeDocumentId(treeUri)
                )

                var synced = 0
                for (item in upsert) {
                    val name = item["name"] ?: continue
                    val localPath = item["localPath"] ?: continue
                    val mime = item["mimeType"] ?: "application/octet-stream"
                    val srcFile = File(localPath)
                    if (!srcFile.exists()) continue

                    val docUri = existing[name] ?: DocumentsContract.createDocument(
                        resolver,
                        parentDocUri,
                        mime,
                        name
                    ) ?: continue

                    resolver.openOutputStream(docUri, "wt")?.use { out ->
                        FileInputStream(srcFile).use { input ->
                            input.copyTo(out, bufferSize = 64 * 1024)
                        }
                        out.flush()
                    }
                    synced++
                }

                for (name in deleteNames) {
                    val docUri = existing[name] ?: continue
                    runCatching { DocumentsContract.deleteDocument(resolver, docUri) }
                }

                mainHandler.post { result.success(synced) }
            } catch (e: Exception) {
                mainHandler.post { result.error("BACKUP_SYNC_FAILED", e.message, null) }
            }
        }
    }

    private fun stageBackupFromTree(treeUriStr: String, result: MethodChannel.Result) {
        ioExecutor.execute {
            try {
                val treeUri = Uri.parse(treeUriStr)
                val resolver = activity.contentResolver
                val restoreDir = File(activity.cacheDir, "vault_restore").apply {
                    if (exists()) deleteRecursively()
                    mkdirs()
                }
                val children = listTreeChildren(treeUri)
                var hasManifest = false
                var count = 0

                for ((name, docUri) in children) {
                    val normalized = when {
                        name == "vault_backup_manifest.json" || name == "vault_backup_manifest.json.bin" ->
                            "vault_backup_manifest.json"
                        name.endsWith(".aegv.bin") -> name.removeSuffix(".bin")
                        name.endsWith(".aegv") -> name
                        else -> null
                    } ?: continue

                    val safeName = normalized.replace(Regex("[\\\\/:*?\"<>|]"), "_")
                    val outFile = File(restoreDir, safeName)
                    resolver.openInputStream(docUri)?.use { input ->
                        FileOutputStream(outFile).use { out ->
                            input.copyTo(out, bufferSize = 64 * 1024)
                        }
                    }
                    if (safeName == "vault_backup_manifest.json") {
                        hasManifest = true
                    } else {
                        count++
                    }
                }

                mainHandler.post {
                    result.success(
                        mapOf(
                            "dirPath" to restoreDir.absolutePath,
                            "hasManifest" to hasManifest,
                            "fileCount" to count,
                        )
                    )
                }
            } catch (e: Exception) {
                mainHandler.post { result.error("RESTORE_STAGE_FAILED", e.message, null) }
            }
        }
    }

    private fun generateThumbnail(
        path: String,
        isVideo: Boolean,
        maxDim: Int,
        result: MethodChannel.Result,
    ) {
        ioExecutor.execute {
            var bmp: Bitmap? = null
            var scaled: Bitmap? = null
            var retriever: MediaMetadataRetriever? = null
            try {
                val file = File(path)
                if (!file.exists()) {
                    mainHandler.post { result.success(null) }
                    return@execute
                }
                if (isVideo) {
                    retriever = MediaMetadataRetriever()
                    retriever.setDataSource(path)
                    bmp = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                        retriever.getScaledFrameAtTime(
                            -1,
                            MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                            maxDim,
                            maxDim,
                        ) ?: retriever.frameAtTime
                    } else {
                        retriever.frameAtTime
                    }
                } else {
                    val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                    BitmapFactory.decodeFile(path, opts)
                    val w = opts.outWidth
                    val h = opts.outHeight
                    if (w <= 0 || h <= 0) {
                        mainHandler.post { result.success(null) }
                        return@execute
                    }
                    var sample = 1
                    while ((w / sample) > maxDim * 2 || (h / sample) > maxDim * 2) {
                        sample *= 2
                    }
                    val decodeOpts = BitmapFactory.Options().apply {
                        inSampleSize = sample
                        inPreferredConfig = Bitmap.Config.RGB_565
                    }
                    var decoded = BitmapFactory.decodeFile(path, decodeOpts)
                    if (decoded != null) {
                        decoded = applyExifOrientation(path, decoded)
                    }
                    bmp = decoded
                }

                val targetBmp = bmp ?: run {
                    mainHandler.post { result.success(null) }
                    return@execute
                }
                scaled = scaleDownIfNeeded(targetBmp, maxDim)
                val finalBmp = scaled ?: targetBmp
                val baos = ByteArrayOutputStream()
                finalBmp.compress(Bitmap.CompressFormat.JPEG, 82, baos)
                val bytes = baos.toByteArray()
                mainHandler.post { result.success(bytes) }
            } catch (_: Exception) {
                mainHandler.post { result.success(null) }
            } finally {
                runCatching { retriever?.release() }
                if (scaled != null && scaled !== bmp) {
                    runCatching { scaled?.recycle() }
                }
                runCatching { bmp?.recycle() }
            }
        }
    }

    private fun applyExifOrientation(path: String, bitmap: Bitmap): Bitmap {
        val orientation = runCatching {
            ExifInterface(path).getAttributeInt(
                ExifInterface.TAG_ORIENTATION,
                ExifInterface.ORIENTATION_NORMAL,
            )
        }.getOrDefault(ExifInterface.ORIENTATION_NORMAL)

        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(270f)
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.preScale(-1f, 1f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.preScale(1f, -1f)
            else -> return bitmap
        }
        return runCatching {
            val rotated = Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
            if (rotated !== bitmap) bitmap.recycle()
            rotated
        }.getOrDefault(bitmap)
    }

    private fun scaleDownIfNeeded(bitmap: Bitmap, maxDim: Int): Bitmap? {
        val w = bitmap.width
        val h = bitmap.height
        if (w <= maxDim && h <= maxDim) return null
        val ratio = maxDim.toFloat() / maxOf(w, h).toFloat()
        val dstW = (w * ratio).toInt().coerceAtLeast(1)
        val dstH = (h * ratio).toInt().coerceAtLeast(1)
        return Bitmap.createScaledBitmap(bitmap, dstW, dstH, true)
    }

    private fun saveBatchToGallery(
        items: List<Map<String, String>>,
        result: MethodChannel.Result,
    ) {
        ioExecutor.execute {
            var saved = 0
            val resolver = activity.contentResolver
            for (item in items) {
                val tempPath = item["tempPath"] ?: continue
                val displayName = item["displayName"] ?: "vault_item"
                val kind = item["kind"] ?: "file"
                val mime = inferMimeType(displayName, item["mimeType"], kind)
                val srcFile = File(tempPath)
                if (!srcFile.exists()) continue

                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        val (collection, relDir) = when (kind) {
                            "image" -> MediaStore.Images.Media.EXTERNAL_CONTENT_URI to
                                "${Environment.DIRECTORY_PICTURES}/CalculatorVault"
                            "video" -> MediaStore.Video.Media.EXTERNAL_CONTENT_URI to
                                "${Environment.DIRECTORY_MOVIES}/CalculatorVault"
                            else -> MediaStore.Downloads.EXTERNAL_CONTENT_URI to
                                "${Environment.DIRECTORY_DOWNLOADS}/CalculatorVault"
                        }
                        val values = ContentValues().apply {
                            put(MediaStore.MediaColumns.DISPLAY_NAME, displayName)
                            put(MediaStore.MediaColumns.MIME_TYPE, mime)
                            put(MediaStore.MediaColumns.RELATIVE_PATH, relDir)
                            put(MediaStore.MediaColumns.IS_PENDING, 1)
                        }
                        val uri = resolver.insert(collection, values) ?: continue
                        try {
                            resolver.openOutputStream(uri)?.use { out ->
                                FileInputStream(srcFile).use { input ->
                                    input.copyTo(out, bufferSize = 64 * 1024)
                                }
                                out.flush()
                            }
                            values.clear()
                            values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                            resolver.update(uri, values, null, null)
                            saved++
                        } catch (e: Exception) {
                            runCatching { resolver.delete(uri, null, null) }
                        }
                    } else {
                        @Suppress("DEPRECATION")
                        val baseDir = when (kind) {
                            "image" -> Environment.getExternalStoragePublicDirectory(
                                Environment.DIRECTORY_PICTURES
                            )
                            "video" -> Environment.getExternalStoragePublicDirectory(
                                Environment.DIRECTORY_MOVIES
                            )
                            else -> Environment.getExternalStoragePublicDirectory(
                                Environment.DIRECTORY_DOWNLOADS
                            )
                        }
                        val outDir = File(baseDir, "CalculatorVault").apply { mkdirs() }
                        var outFile = File(outDir, displayName)
                        if (outFile.exists()) {
                            outFile = File(outDir, "${System.currentTimeMillis()}_$displayName")
                        }
                        FileInputStream(srcFile).use { input ->
                            FileOutputStream(outFile).use { out ->
                                input.copyTo(out, bufferSize = 64 * 1024)
                                out.flush()
                            }
                        }
                        MediaScannerConnection.scanFile(
                            activity,
                            arrayOf(outFile.absolutePath),
                            arrayOf(mime),
                            null,
                        )
                        saved++
                    }
                } catch (_: Exception) {
                    // Continue remaining items in batch.
                } finally {
                    runCatching { srcFile.delete() }
                }
            }
            mainHandler.post { result.success(saved) }
        }
    }

    private fun exportBatchToTree(
        treeUriStr: String,
        items: List<Map<String, String>>,
        result: MethodChannel.Result,
    ) {
        ioExecutor.execute {
            var exported = 0
            try {
                val treeUri = Uri.parse(treeUriStr)
                val resolver = activity.contentResolver
                val existing = listTreeChildren(treeUri)
                val parentDocUri = DocumentsContract.buildDocumentUriUsingTree(
                    treeUri,
                    DocumentsContract.getTreeDocumentId(treeUri),
                )

                for (item in items) {
                    val tempPath = item["tempPath"] ?: continue
                    val rawName = item["displayName"] ?: "vault_item"
                    val mime = inferMimeType(rawName, item["mimeType"], item["kind"] ?: "file")
                    val srcFile = File(tempPath)
                    if (!srcFile.exists()) continue

                    try {
                        var targetName = rawName
                        if (existing.containsKey(targetName)) {
                            targetName = "${System.currentTimeMillis()}_$rawName"
                        }
                        val docUri = DocumentsContract.createDocument(
                            resolver,
                            parentDocUri,
                            mime,
                            targetName,
                        ) ?: continue
                        resolver.openOutputStream(docUri, "wt")?.use { out ->
                            FileInputStream(srcFile).use { input ->
                                input.copyTo(out, bufferSize = 64 * 1024)
                            }
                            out.flush()
                        }
                        exported++
                    } catch (_: Exception) {
                        // Skip item without aborting rest of batch.
                    } finally {
                        runCatching { srcFile.delete() }
                    }
                }
                mainHandler.post { result.success(exported) }
            } catch (e: Exception) {
                mainHandler.post { result.error("BATCH_EXPORT_FAILED", e.message, null) }
            }
        }
    }

    private fun hasAllFilesAccessCompat(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Environment.isExternalStorageManager()
        } else {
            ContextCompat.checkSelfPermission(
                activity,
                Manifest.permission.WRITE_EXTERNAL_STORAGE
            ) == PackageManager.PERMISSION_GRANTED
        }
    }

    private fun requestAllFilesAccess(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R || hasAllFilesAccessCompat()) {
            result.success(hasAllFilesAccessCompat())
            return
        }
        if (pendingManageFilesResult != null) {
            result.error("BUSY", "All files access request already open", null)
            return
        }
        pendingManageFilesResult = result
        val pkgIntent = Intent(
            Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
            Uri.parse("package:${activity.packageName}")
        )
        val started = runCatching {
            activity.startActivityForResult(pkgIntent, MANAGE_FILES_REQUEST_CODE)
            true
        }.getOrElse {
            runCatching {
                activity.startActivityForResult(
                    Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION),
                    MANAGE_FILES_REQUEST_CODE
                )
                true
            }.getOrDefault(false)
        }
        if (!started) {
            pendingManageFilesResult = null
            result.success(false)
        }
    }

    private fun deleteMediaSilently(uri: Uri): Boolean {
        val resolver = activity.contentResolver
        val diskPath = runCatching {
            resolver.query(
                uri,
                arrayOf(MediaStore.MediaColumns.DATA),
                null,
                null,
                null
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(MediaStore.MediaColumns.DATA)
                    if (idx >= 0) cursor.getString(idx) else null
                } else {
                    null
                }
            }
        }.getOrNull()

        var removed = runCatching { resolver.delete(uri, null, null) > 0 }.getOrDefault(false)

        if (!diskPath.isNullOrBlank()) {
            val diskFile = File(diskPath)
            if (diskFile.exists()) {
                if (runCatching { diskFile.delete() }.getOrDefault(false)) {
                    removed = true
                }
            } else {
                // MediaStore row was deleted and file is already gone.
                removed = true
            }
            if (removed) {
                MediaScannerConnection.scanFile(activity, arrayOf(diskPath), null, null)
            }
        }
        return removed
    }

    private fun inferMimeType(displayName: String, fallback: String?, kind: String): String {
        if (!fallback.isNullOrBlank()) return fallback
        val ext = displayName.substringAfterLast('.', "").lowercase()
        if (ext.isNotEmpty()) {
            val detected = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext)
            if (detected != null) {
                if (kind == "image" && !detected.startsWith("image/")) return "image/jpeg"
                if (kind == "video" && !detected.startsWith("video/")) return "video/mp4"
                return detected
            }
        }
        return when (kind) {
            "image" -> "image/jpeg"
            "video" -> "video/mp4"
            else -> "application/octet-stream"
        }
    }
}
