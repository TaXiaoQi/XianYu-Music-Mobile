package com.xianyumusic.app

import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.util.SparseArray
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * SAF 引擎：让用户选择一个目录树并持久化读取授权，随后递归枚举其中的音频文件，
 * 并把每个文件以 Android fd 交给 Dart（Rust 侧经 `/proc/self/fd/N` 复用路径式解析）。
 */
class SafEngine(private val context: Context) {

    private val resolver: ContentResolver = context.applicationContext.contentResolver

    companion object {
        /** 进程级 fd 池：Activity 重建后仍能 closeFd，避免实例字段随旧 Activity 丢失。 */
        private val openFds = SparseArray<android.os.ParcelFileDescriptor>()

        /**
         * 目录树选择的异步回填目标。
         *
         * 必须放 companion：系统选择器是独立 Activity，期间本 Activity 可能被
         * 回收重建（onActivityResult 时是全新实例），实例字段会丢失回填目标，
         * 导致 Dart 侧 Future 永久挂起。engine 同进程存活时静态引用依然有效。
         */
        var pendingTreeResult: MethodChannel.Result? = null

        /** 本次目录树选择是否持久化授权（一次性导出等场景传 false）。 */
        var pendingTreePersist: Boolean = true
    }

    fun onTreeResult(uri: Uri?) {
        val result = pendingTreeResult
        pendingTreeResult = null
        val persist = pendingTreePersist
        pendingTreePersist = true
        if (uri != null && persist) {
            takePersistable(uri)
        }
        result?.success(uri?.toString() ?: "")
    }

    /**
     * 持久化目录树读写授权。部分文档提供器只授予只读，先尝试读写双授权，
     * 失败再退回只读，保证扫描目录等旧能力不回归。
     */
    private fun takePersistable(uri: Uri) {
        try {
            resolver.takePersistableUriPermission(
                uri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
            )
            return
        } catch (_: Exception) {
            // 只读提供器或已有授权：回退只读
        }
        try {
            resolver.takePersistableUriPermission(
                uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        } catch (_: Exception) {
            // 权限已拥有或无法持久化均不致命
        }
    }

    fun persistPermission(treeUriStr: String) {
        takePersistable(Uri.parse(treeUriStr))
    }

    /** 该目录树的读取授权是否仍在本应用的持久化名单中（重启后依然有效的前提）。 */
    fun isTreePersisted(treeUriStr: String): Boolean {
        val treeUri = Uri.parse(treeUriStr)
        return resolver.persistedUriPermissions.any {
            it.isReadPermission && it.uri.toString() == treeUri.toString()
        }
    }

    /**
     * 目录树当前是否真正可读：持久化名单命中 + 实际探测根 document 可 query。
     *
     * 名单缺失（清除数据/系统撤销/ROM 限制）或探测失败（SD 卡拔出）都算失效。
     */
    fun isTreeAvailable(treeUriStr: String): Boolean {
        if (!isTreePersisted(treeUriStr)) return false
        return try {
            val treeUri = Uri.parse(treeUriStr)
            val rootDoc = DocumentsContract.buildDocumentUriUsingTree(
                treeUri, DocumentsContract.getTreeDocumentId(treeUri))
            resolver.query(
                rootDoc,
                arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID),
                null, null, null,
            )?.use { it.count > 0 } ?: false
        } catch (_: Exception) {
            false
        }
    }

    /** 释放目录树的持久化读取授权（移除扫描目录时调用，避免耗尽系统名额）。 */
    fun releasePermission(treeUriStr: String) {
        val uri = Uri.parse(treeUriStr)
        try {
            resolver.releasePersistableUriPermission(
                uri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
            )
            return
        } catch (_: Exception) {
            // 仅有只读授权时退回按只读释放
        }
        try {
            resolver.releasePersistableUriPermission(
                uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        } catch (_: Exception) { }
    }

    /**
     * 经 MediaStore 聚合设备上包含音频的真实目录，返回 JSONArray[{path,count}]。
     *
     * 已授予 READ_MEDIA_AUDIO / READ_EXTERNAL_STORAGE 后媒体库即可看到全部音频，
     * 应用内目录选择器以此构建目录树——添加目录不再弹系统 SAF 授权框
     * （音乐权限只授一次；SAF 选择器仅作 DSD / USB 等特殊目录的兜底）。
     * path 为真实绝对路径（如 `/storage/emulated/0/Music`），count 为该目录
     * 直属歌曲数，可被 Rust 路径式扫描直接消费。
     */
    fun listMediaAudioFolders(): String {
        val counts = LinkedHashMap<String, Int>()
        val projection = arrayOf(MediaStore.Audio.Media.DATA)
        resolver.query(
            MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
            projection, null, null, null,
        )?.use { c ->
            val dataIdx = c.getColumnIndex(MediaStore.Audio.Media.DATA)
            if (dataIdx >= 0) {
                while (c.moveToNext()) {
                    val data = c.getString(dataIdx) ?: continue
                    val parent = data.substringBeforeLast('/', "")
                    if (parent.isEmpty()) continue
                    counts[parent] = (counts[parent] ?: 0) + 1
                }
            }
        }
        val arr = JSONArray()
        counts.entries.sortedBy { it.key }.forEach { (path, count) ->
            arr.put(JSONObject().put("path", path).put("count", count))
        }
        return arr.toString()
    }

    /** 把 tree URI 转成用户可读的路径（如 `primary:Music/Flac` → `内部存储/Music/Flac`）。 */
    fun friendlyTreeName(treeUriStr: String): String {
        val docId = try {
            DocumentsContract.getTreeDocumentId(Uri.parse(treeUriStr))
        } catch (_: Exception) {
            return treeUriStr
        }
        val idx = docId.indexOf(':')
        if (idx < 0) return docId
        val volume = docId.substring(0, idx)
        val path = docId.substring(idx + 1)
        val label = when (volume) {
            "primary", "home" -> "内部存储"
            else -> "存储卡"
        }
        return if (path.isEmpty()) label else "$label/$path"
    }

    /** 递归枚举 tree 下的音频文件，返回 JSONArray[{docId,name,ext,size}]。 */
    fun listAudioTree(treeUriStr: String, whitelist: List<String>): String {
        // 授权失效时显式抛错，让 Dart 收到明确原因而非静默的空列表
        // （用户会误以为目录里没有音乐）。
        if (!isTreeAvailable(treeUriStr)) {
            throw SecurityException("目录授权已失效，请在扫描文件夹页重新授权")
        }
        val out = JSONArray()
        val treeUri = Uri.parse(treeUriStr)
        val extSet: Set<String> = whitelist
            .map { it.trim().lowercase().trimStart('.') }
            .filter { it.isNotEmpty() }
            .toSet()
        val root = DocumentsContract.getTreeDocumentId(treeUri)
        walk(treeUri, root, extSet, out, 0)
        return out.toString()
    }

    private fun walk(
        treeUri: Uri,
        docId: String,
        extSet: Set<String>,
        out: JSONArray,
        depth: Int,
    ) {
        if (depth > 24) return
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, docId)
        val cursor = try {
            resolver.query(
                childrenUri,
                arrayOf(
                    DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                    DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                    DocumentsContract.Document.COLUMN_MIME_TYPE,
                    DocumentsContract.Document.COLUMN_SIZE,
                ),
                null, null, null,
            )
        } catch (_: Exception) {
            null
        } ?: return
        cursor.use { c ->
            while (c.moveToNext()) {
                val id = c.getString(0) ?: continue
                val name = c.getString(1) ?: continue
                val mime = c.getString(2) ?: ""
                if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                    walk(treeUri, id, extSet, out, depth + 1)
                    continue
                }
                val ext = name.substringAfterLast('.', "").lowercase()
                if (ext.isNotEmpty() && extSet.contains(ext)) {
                    val o = JSONObject()
                    o.put("docId", id)
                    o.put("name", name)
                    o.put("ext", ext)
                    o.put("size", c.getLong(3))
                    out.put(o)
                }
            }
        }
    }

    /** 打开 tree 下某个 document，返回其 fd（fd 由本引擎持有保活，需 closeFd）。 */
    fun openFd(treeUriStr: String, docId: String): Int {
        val treeUri = Uri.parse(treeUriStr)
        val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
        val pfd = resolver.openFileDescriptor(docUri, "r") ?: return -1
        val fd = pfd.fd
        synchronized(openFds) { openFds.append(fd, pfd) }
        return fd
    }

    fun closeFd(fd: Int) {
        val pfd = synchronized(openFds) {
            val found = openFds.get(fd)
            openFds.delete(fd)
            found
        }
        pfd?.close()
    }

    /**
     * 在 tree 根目录创建文本文件并写入 UTF-8 内容，返回创建后的 docId。
     *
     * 供应用备份等一次性导出使用：依赖 ACTION_OPEN_DOCUMENT_TREE 活动结果
     * 授予的临时读写授权（无需持久化），同名文件由文档提供器自动追加 "(1)"。
     */
    fun createTreeFile(treeUriStr: String, fileName: String, content: String): String {
        val treeUri = Uri.parse(treeUriStr)
        val parentDocUri = DocumentsContract.buildDocumentUriUsingTree(
            treeUri, DocumentsContract.getTreeDocumentId(treeUri))
        val docUri = DocumentsContract.createDocument(
            resolver, parentDocUri, "application/json", fileName)
            ?: throw IllegalStateException("无法在所选目录创建文件")
        val out = try {
            resolver.openOutputStream(docUri)
        } catch (_: Exception) {
            null
        } ?: throw IllegalStateException("无法写入所选目录")
        out.use { it.write(content.toByteArray(Charsets.UTF_8)) }
        return DocumentsContract.getDocumentId(docUri)
    }

    /**
     * 把应用缓存/临时目录中的二进制文件流式复制到 tree 根目录，返回新文档的 docId。
     *
     * 用于自定义下载目录（SAF 树）落盘音频/歌词：不依赖 MANAGE_EXTERNAL_STORAGE，
     * 只在用户显式授权的目录内创建文件；重名由文档提供器自动追加 "(1)"。
     */
    fun copyFileToTree(
        treeUriStr: String,
        fileName: String,
        mime: String,
        srcPath: String,
    ): String {
        val treeUri = Uri.parse(treeUriStr)
        val parentDocUri = DocumentsContract.buildDocumentUriUsingTree(
            treeUri, DocumentsContract.getTreeDocumentId(treeUri))
        val docUri = DocumentsContract.createDocument(
            resolver, parentDocUri, mime, fileName)
            ?: throw IllegalStateException("无法在所选目录创建文件")
        try {
            val out = resolver.openOutputStream(docUri)
                ?: throw IllegalStateException("无法写入所选目录")
            out.use { os ->
                File(srcPath).inputStream().use { ins -> ins.copyTo(os) }
            }
        } catch (e: Exception) {
            runCatching { DocumentsContract.deleteDocument(resolver, docUri) }
            throw e
        }
        return DocumentsContract.getDocumentId(docUri)
    }

    /**
     * 删除 tree 下某个 document（SAF 授权目录内的真实文件）。
     *
     * 曲库「彻底删除」用：SAF 授权只给到目录树，路径是 `content://` 形态，
     * 不能用 File.delete，必须经 DocumentsContract 由文档提供器代为删除。
     * 返回 false 表示提供器拒绝（只读授权、目录被移除、文件已不存在等），
     * 调用方据此回退到「移入回收站」或提示用户用系统文件管理器。
     */
    fun deleteTreeDoc(treeUriStr: String, docId: String): Boolean {
        val treeUri = Uri.parse(treeUriStr)
        val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
        return try {
            DocumentsContract.deleteDocument(resolver, docUri)
        } catch (_: Exception) {
            false
        }
    }

    /**
     * 把一批真实路径映射成 MediaStore 的 content URI（供系统级删除确认框用）。
     *
     * 只返回在媒体库里能查到的条目：未被索引的文件（新拷贝、非常规目录）
     * 交给调用方按普通文件处理。API 30+ 的 `MediaStore.createDeleteRequest`
     * 需要的就是这些 URI。
     */
    fun mediaStoreUrisFor(paths: List<String>): List<Uri> {
        if (paths.isEmpty()) return emptyList()
        val collection = MediaStore.Files.getContentUri("external")
        val out = ArrayList<Uri>(paths.size)
        for (path in paths) {
            if (path.isBlank()) continue
            try {
                resolver.query(
                    collection,
                    arrayOf(MediaStore.Files.FileColumns._ID),
                    "${MediaStore.Files.FileColumns.DATA} = ?",
                    arrayOf(path),
                    null,
                )?.use { c ->
                    if (c.moveToFirst()) {
                        out.add(
                            android.content.ContentUris.withAppendedId(
                                collection, c.getLong(0))
                        )
                    }
                }
            } catch (_: Exception) {
                // 单条查询失败不影响其余条目
            }
        }
        return out
    }

    /**
     * 把 tree 下某个 document 的内容流式复制到应用内部临时目录，返回真实文件路径。
     *
     * just_audio 无法可靠播放 `content://` 树文档 URI，故播放时将文件物化为
     * 本地真实路径后再交给 ExoPlayer。需要应用对该 tree 持有读取授权。
     */
    fun copyTreeDocToInternal(treeUriStr: String, docId: String, destDir: String): String {
        val dir = File(destDir)
        if (!dir.exists()) dir.mkdirs()
        val treeUri = Uri.parse(treeUriStr)
        val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)

        val rawName = docId.substringAfterLast('/').ifBlank { "song" }
        val dot = rawName.lastIndexOf('.')
        val stem = if (dot >= 0) rawName.substring(0, dot) else rawName
        val ext = if (dot >= 0) rawName.substring(dot + 1) else "dat"
        val safeStem = stem.replace(Regex("[^A-Za-z0-9_\\-]"), "_").take(80)
        val dest = File(dir, "${safeStem}_${System.currentTimeMillis()}.$ext")

        val input = try {
            resolver.openInputStream(docUri)
        } catch (_: Exception) {
            null
        } ?: return ""
        input.use { ins ->
            dest.outputStream().use { out -> ins.copyTo(out) }
        }
        return dest.absolutePath
    }
}
