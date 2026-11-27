package ai.ikunattacker.ikunwb

import android.content.ContentValues
import android.content.Context
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream

object KomiMedia {
    fun saveFromFile(c: Context, srcPath: String, name: String, mime: String): String {
        val srcFile = File(srcPath)
        if (!srcFile.exists()) {
            throw IllegalArgumentException("源文件不存在: $srcPath")
        }
        val isVideo = mime.startsWith("video")
        if (Build.VERSION.SDK_INT >= 29) {
            val sub = if (isVideo) Environment.DIRECTORY_MOVIES else Environment.DIRECTORY_PICTURES
            val cv = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                put(MediaStore.MediaColumns.MIME_TYPE, mime)
                put(MediaStore.MediaColumns.RELATIVE_PATH, "$sub/ikun")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val col = if (isVideo) {
                MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            } else {
                MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            }
            val uri = c.contentResolver.insert(col, cv)
                ?: throw IllegalStateException("MediaStore 创建条目失败")
            try {
                c.contentResolver.openOutputStream(uri)?.use { os ->
                    FileInputStream(srcFile).use { ins ->
                        ins.copyTo(os, 64 * 1024)
                    }
                    os.flush()
                } ?: throw IllegalStateException("无法打开相册写入流")
                val done = ContentValues().apply {
                    put(MediaStore.MediaColumns.IS_PENDING, 0)
                }
                c.contentResolver.update(uri, done, null, null)
            } catch (e: Exception) {
                try { c.contentResolver.delete(uri, null, null) } catch (_: Exception) {}
                throw e
            }
            return "$sub/ikun/$name"
        } else {
            val pubDir = Environment.getExternalStoragePublicDirectory(
                if (isVideo) Environment.DIRECTORY_MOVIES else Environment.DIRECTORY_PICTURES
            )
            val targetDir = File(pubDir, "ikun")
            val dest = if (targetDir.mkdirs() || targetDir.exists()) {
                File(targetDir, name)
            } else {
                val extDir = c.getExternalFilesDir(
                    if (isVideo) Environment.DIRECTORY_MOVIES else Environment.DIRECTORY_PICTURES
                )!!
                File(extDir, "ikun/$name").also { it.parentFile?.mkdirs() }
            }
            FileInputStream(srcFile).use { ins ->
                FileOutputStream(dest).use { os ->
                    ins.copyTo(os, 64 * 1024)
                    os.flush()
                }
            }
            return dest.absolutePath
        }
    }
}
