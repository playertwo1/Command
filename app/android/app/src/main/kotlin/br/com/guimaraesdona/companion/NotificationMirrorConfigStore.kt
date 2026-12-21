package br.com.guimaraesdona.companion

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ResolveInfo
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Build
import android.provider.Settings
import java.io.ByteArrayOutputStream

/**
 * Armazena a configuração opt-in de espelhamento de notificações no Android:
 * desativado por padrão e com allowlist vazia (todos os apps excluídos até o usuário habilitar).
 * Nunca armazena conteúdo de notificações.
 */
object NotificationMirrorConfigStore {
    private const val PREFS_NAME = "command_notification_mirror"
    private const val KEY_ENABLED = "enabled"
    private const val KEY_ALLOWED_PACKAGES = "allowed_packages"
    private const val ICON_THUMBNAIL_SIZE_PX = 48

    fun isEnabled(context: Context): Boolean {
        val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        return prefs.getBoolean(KEY_ENABLED, false)
    }

    fun getAllowedPackages(context: Context): Set<String> {
        val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val raw = prefs.getStringSet(KEY_ALLOWED_PACKAGES, emptySet()) ?: emptySet()
        val ownPackage = context.applicationContext.packageName
        return raw.asSequence()
            .map { it.trim() }
            .filter { it.isNotEmpty() && it != ownPackage }
            .toSet()
    }

    fun isPackageAllowed(context: Context, packageName: String): Boolean {
        if (packageName.isBlank() || packageName == context.applicationContext.packageName) {
            return false
        }
        return getAllowedPackages(context).contains(packageName)
    }

    fun saveConfig(context: Context, enabled: Boolean, allowedPackages: Collection<String>) {
        val ownPackage = context.applicationContext.packageName
        val cleaned = allowedPackages.asSequence()
            .map { it.trim() }
            .filter { it.isNotEmpty() && it != ownPackage }
            .toSet()
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(KEY_ENABLED, enabled)
            .putStringSet(KEY_ALLOWED_PACKAGES, cleaned)
            .apply()
    }

    fun isPermissionGranted(context: Context): Boolean {
        return try {
            val enabledListeners = Settings.Secure.getString(
                context.contentResolver,
                "enabled_notification_listeners",
            ) ?: return false
            val target = ComponentName(
                context.applicationContext,
                CommandNotificationListenerService::class.java,
            )
            val flattened = target.flattenToString()
            val shortFlattened = target.flattenToShortString()
            enabledListeners.split(':').any { entry ->
                val trimmed = entry.trim()
                trimmed.equals(flattened, ignoreCase = true) ||
                    trimmed.equals(shortFlattened, ignoreCase = true) ||
                    ComponentName.unflattenFromString(trimmed) == target
            }
        } catch (_: Exception) {
            false
        }
    }

    fun getAppLabel(context: Context, packageName: String): String {
        return try {
            val pm = context.packageManager
            val appInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getApplicationInfo(packageName, PackageManager.ApplicationInfoFlags.of(0L))
            } else {
                @Suppress("DEPRECATION")
                pm.getApplicationInfo(packageName, 0)
            }
            pm.getApplicationLabel(appInfo)?.toString()?.trim().takeUnless { it.isNullOrEmpty() }
                ?: packageName
        } catch (_: Exception) {
            packageName
        }
    }

    private fun loadIconThumbnail(pm: PackageManager, resolveInfo: ResolveInfo): ByteArray? {
        return try {
            val drawable = resolveInfo.loadIcon(pm) ?: return null
            val bitmap = Bitmap.createBitmap(
                ICON_THUMBNAIL_SIZE_PX,
                ICON_THUMBNAIL_SIZE_PX,
                Bitmap.Config.ARGB_8888,
            )
            try {
                val canvas = Canvas(bitmap)
                drawable.setBounds(0, 0, ICON_THUMBNAIL_SIZE_PX, ICON_THUMBNAIL_SIZE_PX)
                drawable.draw(canvas)
                val out = ByteArrayOutputStream()
                bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)
                out.toByteArray()
            } finally {
                bitmap.recycle()
            }
        } catch (_: Exception) {
            null
        } catch (_: OutOfMemoryError) {
            null
        }
    }

    fun getInstalledLaunchableApps(context: Context): List<Map<String, Any>> {
        val pm = context.packageManager
        val ownPackage = context.applicationContext.packageName
        val launcherIntent = Intent(Intent.ACTION_MAIN, null).apply {
            addCategory(Intent.CATEGORY_LAUNCHER)
        }
        val activities = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.queryIntentActivities(
                    launcherIntent,
                    PackageManager.ResolveInfoFlags.of(0L),
                )
            } else {
                @Suppress("DEPRECATION")
                pm.queryIntentActivities(launcherIntent, 0)
            }
        } catch (_: Exception) {
            emptyList()
        }

        val byPackage = LinkedHashMap<String, Pair<String, ResolveInfo>>()
        for (resolveInfo in activities) {
            val pkg = resolveInfo.activityInfo?.packageName?.trim() ?: continue
            if (pkg.isEmpty() || pkg == ownPackage || byPackage.containsKey(pkg)) {
                continue
            }
            val label = resolveInfo.loadLabel(pm)?.toString()?.trim()
                .takeUnless { it.isNullOrEmpty() }
                ?: pkg
            byPackage[pkg] = label to resolveInfo
        }

        return byPackage.entries
            .sortedBy { it.value.first.lowercase() }
            .map { (pkg, entry) ->
                val (label, resolveInfo) = entry
                val map = mutableMapOf<String, Any>(
                    "packageName" to pkg,
                    "appLabel" to label,
                )
                val iconBytes = loadIconThumbnail(pm, resolveInfo)
                if (iconBytes != null && iconBytes.isNotEmpty()) {
                    map["iconBytes"] = iconBytes
                }
                map
            }
    }
}
