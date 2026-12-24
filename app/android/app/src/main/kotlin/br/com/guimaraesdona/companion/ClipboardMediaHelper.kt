package br.com.guimaraesdona.companion

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.net.Uri
import androidx.core.content.FileProvider
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.util.UUID

/**
 * Reads `image/*` clip URIs from Android's [ClipboardManager] and writes downloaded
 * clipboard images through a private [FileProvider] cache capped to the last 10 files.
 */
object ClipboardMediaHelper {
    const val MAX_IMAGE_BYTES = 10 * 1024 * 1024
    const val MAX_CACHED_FILES = 10
    const val CACHE_SUBDIR = "clipboard_images"
    const val ERROR_TOO_LARGE = "CLIPBOARD_IMAGE_TOO_LARGE"
    const val ERROR_UNSUPPORTED_MIME = "UNSUPPORTED_IMAGE_MIME_TYPE"

    private val allowedMimeTypes = setOf(
        "image/png",
        "image/jpeg",
        "image/webp",
    )

    sealed class ReadImageResult {
        data object None : ReadImageResult()
        data class Success(val bytes: ByteArray, val mimeType: String) : ReadImageResult()
        data class Error(val code: String, val message: String) : ReadImageResult()
    }

    fun normalizeAllowedMimeType(rawMimeType: String?): String? {
        val cleaned = rawMimeType
            ?.substringBefore(';')
            ?.trim()
            ?.lowercase()
            .orEmpty()
        if (cleaned.isEmpty()) return null
        val normalized = if (cleaned == "image/jpg") "image/jpeg" else cleaned
        return if (normalized in allowedMimeTypes) normalized else null
    }

    fun readClipboardImage(context: Context): ReadImageResult {
        val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
            ?: return ReadImageResult.None
        val clip = clipboard.primaryClip ?: return ReadImageResult.None
        if (clip.itemCount <= 0) return ReadImageResult.None

        val item = clip.getItemAt(0) ?: return ReadImageResult.None
        val uri = item.uri ?: return ReadImageResult.None

        val rawMime = resolveImageMimeType(context, clip, uri) ?: return ReadImageResult.None
        val normalizedMime = normalizeAllowedMimeType(rawMime)
            ?: return ReadImageResult.Error(
                ERROR_UNSUPPORTED_MIME,
                "Unsupported clipboard image MIME type: $rawMime",
            )

        val bytes = try {
            readBoundedBytes(context, uri, MAX_IMAGE_BYTES)
        } catch (_: PayloadTooLargeException) {
            return ReadImageResult.Error(
                ERROR_TOO_LARGE,
                "Clipboard image exceeds 10 MiB limit.",
            )
        } catch (e: Exception) {
            return ReadImageResult.Error(
                "CLIPBOARD_IMAGE_READ_FAILED",
                e.message ?: "Failed to read clipboard image.",
            )
        }

        if (bytes.isEmpty()) return ReadImageResult.None
        return ReadImageResult.Success(bytes = bytes, mimeType = normalizedMime)
    }

    fun writeClipboardImage(
        context: Context,
        bytes: ByteArray,
        rawMimeType: String = "image/png",
    ): Boolean {
        if (bytes.isEmpty() || bytes.size > MAX_IMAGE_BYTES) {
            return false
        }
        val mimeType = normalizeAllowedMimeType(rawMimeType) ?: return false
        val cacheDir = File(context.cacheDir, CACHE_SUBDIR).apply {
            if (!exists()) mkdirs()
        }
        val extension = when (mimeType) {
            "image/jpeg" -> "jpg"
            "image/webp" -> "webp"
            else -> "png"
        }
        val fileName = "clip_${System.currentTimeMillis()}_${UUID.randomUUID().toString().take(8)}.$extension"
        val targetFile = File(cacheDir, fileName)
        targetFile.writeBytes(bytes)
        pruneCacheDirectory(cacheDir, MAX_CACHED_FILES)

        val authority = "${context.packageName}.clipboard.fileprovider"
        val uri = FileProvider.getUriForFile(context, authority, targetFile)
        val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
            ?: return false
        val clip = ClipData.newUri(context.contentResolver, "Command Image", uri)
        clipboard.setPrimaryClip(clip)
        return true
    }

    internal fun pruneCacheDirectory(directory: File, maxFiles: Int = MAX_CACHED_FILES) {
        val files = directory.listFiles()?.filter { it.isFile } ?: return
        if (files.size <= maxFiles) return
        files.sortedByDescending { it.lastModified() }
            .drop(maxFiles)
            .forEach { file ->
                try {
                    file.delete()
                } catch (_: Exception) {
                }
            }
    }

    private fun resolveImageMimeType(context: Context, clip: ClipData, uri: Uri): String? {
        val fromResolver = try {
            context.contentResolver.getType(uri)
        } catch (_: Exception) {
            null
        }
        if (!fromResolver.isNullOrBlank() && fromResolver.lowercase().startsWith("image/")) {
            return fromResolver
        }

        val description = clip.description
        if (description != null) {
            for (i in 0 until description.mimeTypeCount) {
                val candidate = description.getMimeType(i)
                if (!candidate.isNullOrBlank() && candidate.lowercase().startsWith("image/")) {
                    return candidate
                }
            }
        }
        return null
    }

    private fun readBoundedBytes(context: Context, uri: Uri, maxBytes: Int): ByteArray {
        val stream = context.contentResolver.openInputStream(uri)
            ?: throw IOException("Unable to open clipboard image URI.")
        stream.use { input ->
            val output = ByteArrayOutputStream()
            val buffer = ByteArray(64 * 1024)
            var total = 0
            while (true) {
                val read = input.read(buffer)
                if (read <= 0) break
                total += read
                if (total > maxBytes) {
                    throw PayloadTooLargeException()
                }
                output.write(buffer, 0, read)
            }
            return output.toByteArray()
        }
    }

    private class PayloadTooLargeException : IOException()
}
