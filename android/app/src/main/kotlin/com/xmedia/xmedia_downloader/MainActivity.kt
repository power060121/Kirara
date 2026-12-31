package com.xmedia.xmedia_downloader

import android.app.Activity
import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Android 端保存目录桥接：
 * - Android 10+ 分区存储下，App 不能直接用 File 往 /storage/emulated/0/Download 等公共目录写，
 *   必须走 MediaStore（默认目录）或 SAF 目录树（用户经系统选择器授权的任意文件夹）。
 * - 下载先落到 App 专属外部目录（免权限），完成后由这里导出到目标位置。
 */
class MainActivity : FlutterActivity() {
    private val channelName = "xmedia/storage"
    private val systemChannelName = "xmedia/system"
    private val reqPickDir = 4101
    private var pendingPick: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickDirectory" -> pickDirectory(result)
                    "defaultDownloadsLabel" -> {
                        val sub = call.argument<String>("subDir") ?: "XMediaDownloader"
                        result.success("${defaultDownloadsBasePath()}/$sub")
                    }
                    "saveToDownloads" -> {
                        val sourcePath = call.argument<String>("sourcePath") ?: ""
                        val name = call.argument<String>("name") ?: ""
                        val mime = call.argument<String>("mime") ?: "application/octet-stream"
                        val subDir = call.argument<String>("subDir") ?: "XMediaDownloader"
                        try {
                            result.success(saveToDownloads(sourcePath, name, mime, subDir))
                        } catch (e: Exception) {
                            result.error("save_failed", e.message ?: "保存失败", null)
                        }
                    }
                    "exportToTree" -> {
                        val treeUri = call.argument<String>("treeUri") ?: ""
                        val sourcePath = call.argument<String>("sourcePath") ?: ""
                        val name = call.argument<String>("name") ?: ""
                        val mime = call.argument<String>("mime") ?: "application/octet-stream"
                        try {
                            result.success(exportToTree(Uri.parse(treeUri), File(sourcePath), name, mime).toString())
                        } catch (e: Exception) {
                            result.error("export_failed", e.message ?: "写入所选目录失败", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, systemChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openUrl" -> {
                        val url = call.argument<String>("url") ?: ""
                        try {
                            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("open_failed", e.message ?: "无法打开链接", null)
                        }
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path") ?: ""
                        installApk(path, result)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /** 调起系统安装器安装更新包；Android 8+ 需先获得「安装未知应用」授权。 */
    private fun installApk(path: String, result: MethodChannel.Result) {
        val file = File(path)
        if (!file.exists()) {
            result.error("missing_file", "安装包不存在：$path", null)
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !packageManager.canRequestPackageInstalls()
        ) {
            try {
                val intent = Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName")
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(intent)
            } catch (_: Exception) {
            }
            result.error("need_permission", "请先允许本应用「安装未知应用」，返回后再次点击「重试」", null)
            return
        }
        try {
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            result.success(true)
        } catch (e: Exception) {
            result.error("install_failed", e.message ?: "无法调起系统安装器", null)
        }
    }

    private fun pickDirectory(result: MethodChannel.Result) {
        if (pendingPick != null) {
            result.error("busy", "目录选择器正在使用中", null)
            return
        }
        pendingPick = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
            )
        }
        try {
            startActivityForResult(intent, reqPickDir)
        } catch (e: Exception) {
            pendingPick = null
            result.error("no_picker", e.message ?: "系统文件选择器不可用", null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == reqPickDir) {
            val pending = pendingPick
            pendingPick = null
            if (resultCode == Activity.RESULT_OK && data?.data != null) {
                val uri = data.data!!
                try {
                    contentResolver.takePersistableUriPermission(
                        uri,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                    )
                } catch (_: Exception) {
                    // 某些提供方不支持持久授权，本次会话内仍可写
                }
                val docId = DocumentsContract.getTreeDocumentId(uri)
                pending?.success(
                    mapOf(
                        "uri" to uri.toString(),
                        "docId" to docId,
                        "path" to docIdToPath(docId)
                    )
                )
            } else {
                pending?.success(null)
            }
            return
        }
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    /** 把 SAF 文档 ID（如 primary:Download/XMedia）翻译成用户可读路径；非外部存储提供方返回 null。 */
    private fun docIdToPath(docId: String): String? {
        val idx = docId.indexOf(':')
        if (idx < 0) return null
        val volume = docId.substring(0, idx)
        val rel = docId.substring(idx + 1).trim('/')
        val root = if (volume.equals("primary", ignoreCase = true)) {
            Environment.getExternalStorageDirectory().absolutePath
        } else {
            "/storage/$volume"
        }
        return if (rel.isEmpty()) root else "$root/$rel"
    }

    private fun defaultDownloadsBasePath(): String {
        val pub = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        return pub.absolutePath
    }

    /** Android 10+：通过 MediaStore 写入公共「下载」目录，无需任何存储权限。 */
    private fun saveToDownloads(sourcePath: String, name: String, mime: String, subDir: String): String {
        val source = File(sourcePath)
        if (!source.exists()) throw IllegalStateException("暂存文件不存在：$sourcePath")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = contentResolver
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                put(MediaStore.MediaColumns.MIME_TYPE, mime)
                put(MediaStore.MediaColumns.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/$subDir")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val collection = MediaStore.Downloads.EXTERNAL_CONTENT_URI
            val uri = resolver.insert(collection, values)
                ?: throw IllegalStateException("MediaStore 创建文件失败：$name")
            try {
                resolver.openOutputStream(uri)?.use { out ->
                    source.inputStream().use { input -> input.copyTo(out) }
                } ?: throw IllegalStateException("无法打开输出流：$name")
                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
            } catch (e: Exception) {
                try {
                    resolver.delete(uri, null, null)
                } catch (_: Exception) {
                }
                throw e
            }
            return "${defaultDownloadsBasePath()}/$subDir/$name"
        }
        // Android 9 及以下：写入 App 专属下载目录（免权限），位于 文件管理/Android/data 下
        val dir = File(getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS), subDir)
        if (!dir.exists() && !dir.mkdirs()) throw IllegalStateException("无法创建目录：${dir.absolutePath}")
        val dst = File(dir, name)
        source.copyTo(dst, overwrite = true)
        return dst.absolutePath
    }

    /** 将暂存文件写入用户经 SAF 授权的目录树（任意文件夹，Android 5.0+ 通用）。 */
    private fun exportToTree(treeUri: Uri, source: File, name: String, mime: String): Uri {
        if (!source.exists()) throw IllegalStateException("暂存文件不存在：${source.absolutePath}")
        val resolver = contentResolver
        val treeDocId = DocumentsContract.getTreeDocumentId(treeUri)
        val parentDocUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, treeDocId)

        // 同名文件先删掉，避免系统自动改名为 "xxx (1).mp4" 造成重复堆积
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, treeDocId)
        try {
            resolver.query(
                childrenUri,
                arrayOf(
                    DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                    DocumentsContract.Document.COLUMN_DISPLAY_NAME
                ),
                null,
                null,
                null
            )?.use { cursor ->
                while (cursor.moveToNext()) {
                    if (cursor.getString(1) == name) {
                        val oldId = cursor.getString(0)
                        try {
                            DocumentsContract.deleteDocument(
                                resolver,
                                DocumentsContract.buildDocumentUriUsingTree(treeUri, oldId)
                            )
                        } catch (_: Exception) {
                        }
                    }
                }
            }
        } catch (_: Exception) {
            // 某些提供方不支持列举子文件，交给 createDocument 处理
        }

        val docUri = DocumentsContract.createDocument(resolver, parentDocUri, mime, name)
            ?: throw IllegalStateException("无法在所选目录创建文件：$name")
        try {
            resolver.openOutputStream(docUri)?.use { out ->
                source.inputStream().use { input -> input.copyTo(out) }
            } ?: throw IllegalStateException("无法写入所选目录：$name")
        } catch (e: Exception) {
            try {
                DocumentsContract.deleteDocument(resolver, docUri)
            } catch (_: Exception) {
            }
            throw e
        }
        return docUri
    }
}
