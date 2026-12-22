package br.com.guimaraesdona.companion

import android.content.Context
import android.net.Uri
import org.json.JSONArray
import org.json.JSONObject

/**
 * Armazenamento leve em SharedPreferences para o catálogo sincronizado de perfis/botões
 * do Stream Deck, configurações por instância de widget e estado local de botões toggle.
 *
 * Mantém apenas metadados leves (profileId, buttonId, label, toggle, iconName),
 * nunca armazenando imagens base64.
 */
object DeckCatalogStore {
    private const val PREFS_NAME = "command_deck_catalog_prefs"
    private const val KEY_CATALOG_JSON = "deck_catalog_json"
    private const val KEY_WIDGET_CONFIG_PREFIX = "deck_widget_cfg_"
    private const val KEY_TOGGLE_STATE_PREFIX = "deck_toggle_state_"
    private const val CONTROL_ID_PREFIX = "deck"

    data class DeckButtonMeta(
        val id: String,
        val label: String,
        val toggle: Boolean = false,
        val iconName: String? = null,
        val activeLabel: String? = null,
        val activeIconName: String? = null,
    )

    data class DeckProfileMeta(
        val id: String,
        val name: String,
        val isFolder: Boolean = false,
        val isDefault: Boolean = false,
        val buttons: List<DeckButtonMeta> = emptyList(),
    )

    data class DeckCatalog(
        val pcId: String? = null,
        val pcName: String? = null,
        val profiles: List<DeckProfileMeta> = emptyList(),
    ) {
        fun findProfile(profileId: String?): DeckProfileMeta? {
            if (profileId.isNullOrBlank()) return null
            return profiles.firstOrNull { it.id == profileId }
        }

        fun findButton(profileId: String?, buttonId: String?): Pair<DeckProfileMeta, DeckButtonMeta>? {
            if (profileId.isNullOrBlank() || buttonId.isNullOrBlank()) return null
            val profile = findProfile(profileId) ?: return null
            val button = profile.buttons.firstOrNull { it.id == buttonId } ?: return null
            return profile to button
        }

        fun allButtons(): List<Pair<DeckProfileMeta, DeckButtonMeta>> =
            profiles.flatMap { profile -> profile.buttons.map { button -> profile to button } }
    }

    data class WidgetConfig(
        val profileId: String,
        val selectedButtonIds: List<String> = emptyList(),
    ) {
        val showAllButtons: Boolean get() = selectedButtonIds.isEmpty()
    }

    fun saveCatalogFromMethodCall(context: Context, args: Map<*, *>?) {
        if (args == null) return
        val root = JSONObject()
        val pcId = (args["pcId"] as? String)?.trim()
        val pcName = (args["pcName"] as? String)?.trim()
        if (!pcId.isNullOrEmpty()) root.put("pcId", pcId)
        if (!pcName.isNullOrEmpty()) root.put("pcName", pcName)

        val profilesArray = JSONArray()
        val rawProfiles = args["profiles"] as? List<*> ?: emptyList<Any>()
        for (item in rawProfiles) {
            val map = item as? Map<*, *> ?: continue
            val profileId = (map["id"] as? String)?.trim().orEmpty()
            if (profileId.isEmpty()) continue
            val profileName = (map["name"] as? String)?.trim().orEmpty().ifEmpty { profileId }
            val isFolder = map["isFolder"] as? Boolean ?: false
            val isDefault = map["isDefault"] as? Boolean ?: false

            val buttonsArray = JSONArray()
            val rawButtons = map["buttons"] as? List<*> ?: emptyList<Any>()
            for (btnItem in rawButtons) {
                val btnMap = btnItem as? Map<*, *> ?: continue
                val buttonId = (btnMap["id"] as? String)?.trim().orEmpty()
                if (buttonId.isEmpty()) continue
                val label = (btnMap["label"] as? String)?.trim().orEmpty().ifEmpty { buttonId }
                val toggle = btnMap["toggle"] as? Boolean ?: false
                val iconName = (btnMap["iconName"] as? String)?.trim()?.takeIf { it.isNotEmpty() }
                val activeLabel = (btnMap["activeLabel"] as? String)?.trim()?.takeIf { it.isNotEmpty() }
                val activeIconName = (btnMap["activeIconName"] as? String)?.trim()?.takeIf { it.isNotEmpty() }

                val btnJson = JSONObject().apply {
                    put("id", buttonId)
                    put("label", label)
                    put("toggle", toggle)
                    if (iconName != null) put("iconName", iconName)
                    if (activeLabel != null) put("activeLabel", activeLabel)
                    if (activeIconName != null) put("activeIconName", activeIconName)
                }
                buttonsArray.put(btnJson)
            }

            val profileJson = JSONObject().apply {
                put("id", profileId)
                put("name", profileName)
                put("isFolder", isFolder)
                put("isDefault", isDefault)
                put("buttons", buttonsArray)
            }
            profilesArray.put(profileJson)
        }
        root.put("profiles", profilesArray)

        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_CATALOG_JSON, root.toString())
            .apply()
    }

    fun loadCatalog(context: Context): DeckCatalog {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val raw = prefs.getString(KEY_CATALOG_JSON, null) ?: return DeckCatalog()
        return try {
            val root = JSONObject(raw)
            val pcId = root.optString("pcId").trim().takeIf { it.isNotEmpty() }
            val pcName = root.optString("pcName").trim().takeIf { it.isNotEmpty() }
            val profilesJson = root.optJSONArray("profiles") ?: JSONArray()
            val profiles = mutableListOf<DeckProfileMeta>()
            for (i in 0 until profilesJson.length()) {
                val pObj = profilesJson.optJSONObject(i) ?: continue
                val pId = pObj.optString("id").trim()
                if (pId.isEmpty()) continue
                val pName = pObj.optString("name").trim().ifEmpty { pId }
                val isFolder = pObj.optBoolean("isFolder", false)
                val isDefault = pObj.optBoolean("isDefault", false)
                val buttonsJson = pObj.optJSONArray("buttons") ?: JSONArray()
                val buttons = mutableListOf<DeckButtonMeta>()
                for (j in 0 until buttonsJson.length()) {
                    val bObj = buttonsJson.optJSONObject(j) ?: continue
                    val bId = bObj.optString("id").trim()
                    if (bId.isEmpty()) continue
                    val label = bObj.optString("label").trim().ifEmpty { bId }
                    val toggle = bObj.optBoolean("toggle", false)
                    val iconName = bObj.optString("iconName").trim().takeIf { it.isNotEmpty() }
                    val activeLabel = bObj.optString("activeLabel").trim().takeIf { it.isNotEmpty() }
                    val activeIconName = bObj.optString("activeIconName").trim().takeIf { it.isNotEmpty() }
                    buttons.add(
                        DeckButtonMeta(
                            id = bId,
                            label = label,
                            toggle = toggle,
                            iconName = iconName,
                            activeLabel = activeLabel,
                            activeIconName = activeIconName,
                        ),
                    )
                }
                profiles.add(
                    DeckProfileMeta(
                        id = pId,
                        name = pName,
                        isFolder = isFolder,
                        isDefault = isDefault,
                        buttons = buttons,
                    ),
                )
            }
            DeckCatalog(pcId = pcId, pcName = pcName, profiles = profiles)
        } catch (_: Exception) {
            DeckCatalog()
        }
    }

    fun saveWidgetConfig(context: Context, appWidgetId: Int, config: WidgetConfig) {
        val json = JSONObject().apply {
            put("profileId", config.profileId)
            val ids = JSONArray()
            for (id in config.selectedButtonIds) {
                if (id.isNotBlank()) ids.put(id.trim())
            }
            put("selectedButtonIds", ids)
        }
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString("$KEY_WIDGET_CONFIG_PREFIX$appWidgetId", json.toString())
            .apply()
    }

    fun loadWidgetConfig(context: Context, appWidgetId: Int): WidgetConfig? {
        val raw = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getString("$KEY_WIDGET_CONFIG_PREFIX$appWidgetId", null)
            ?: return null
        return try {
            val json = JSONObject(raw)
            val profileId = json.optString("profileId").trim()
            if (profileId.isEmpty()) return null
            val idsArray = json.optJSONArray("selectedButtonIds") ?: JSONArray()
            val selectedIds = mutableListOf<String>()
            for (i in 0 until idsArray.length()) {
                val id = idsArray.optString(i).trim()
                if (id.isNotEmpty()) selectedIds.add(id)
            }
            WidgetConfig(profileId = profileId, selectedButtonIds = selectedIds)
        } catch (_: Exception) {
            null
        }
    }

    fun deleteWidgetConfig(context: Context, appWidgetId: Int) {
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .remove("$KEY_WIDGET_CONFIG_PREFIX$appWidgetId")
            .apply()
    }

    /**
     * Resolve o perfil e a lista de botões ativos para um widget, filtrando IDs obsoletos
     * sem falhar quando botões ou perfis são editados ou excluídos no Command.
     */
    fun resolveButtonsForWidget(
        context: Context,
        appWidgetId: Int,
    ): Pair<DeckProfileMeta?, List<DeckButtonMeta>> {
        val catalog = loadCatalog(context)
        if (catalog.profiles.isEmpty()) return null to emptyList()
        val config = loadWidgetConfig(context, appWidgetId)
        val profile = if (config != null) {
            catalog.findProfile(config.profileId)
        } else {
            catalog.profiles.firstOrNull { !it.isFolder && it.isDefault }
                ?: catalog.profiles.firstOrNull { !it.isFolder }
                ?: catalog.profiles.firstOrNull()
        }
        if (profile == null) return null to emptyList()
        val buttons = if (config == null || config.showAllButtons) {
            profile.buttons
        } else {
            val allowed = config.selectedButtonIds.toSet()
            profile.buttons.filter { it.id in allowed }
        }
        return profile to buttons
    }

    fun isToggleActive(context: Context, profileId: String, buttonId: String): Boolean {
        val key = "$KEY_TOGGLE_STATE_PREFIX${Uri.encode(profileId)}_${Uri.encode(buttonId)}"
        return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getBoolean(key, false)
    }

    fun setToggleActive(
        context: Context,
        profileId: String,
        buttonId: String,
        active: Boolean,
    ) {
        val key = "$KEY_TOGGLE_STATE_PREFIX${Uri.encode(profileId)}_${Uri.encode(buttonId)}"
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(key, active)
            .apply()
    }

    fun toggleLocalState(context: Context, profileId: String, buttonId: String): Boolean {
        val next = !isToggleActive(context, profileId, buttonId)
        setToggleActive(context, profileId, buttonId, next)
        return next
    }

    fun encodeControlId(profileId: String, buttonId: String): String =
        "$CONTROL_ID_PREFIX|${Uri.encode(profileId)}|${Uri.encode(buttonId)}"

    fun decodeControlId(controlId: String): Pair<String, String>? {
        val parts = controlId.split("|")
        if (parts.size != 3 || parts[0] != CONTROL_ID_PREFIX) return null
        val profileId = Uri.decode(parts[1]).trim()
        val buttonId = Uri.decode(parts[2]).trim()
        if (profileId.isEmpty() || buttonId.isEmpty()) return null
        return profileId to buttonId
    }

    fun deckButtonShortcutUri(profileId: String, buttonId: String): Uri =
        Uri.parse("command://shortcut/deck_button")
            .buildUpon()
            .appendQueryParameter("profileId", profileId)
            .appendQueryParameter("buttonId", buttonId)
            .build()
}
