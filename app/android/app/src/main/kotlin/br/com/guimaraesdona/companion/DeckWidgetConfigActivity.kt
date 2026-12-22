package br.com.guimaraesdona.companion

import android.app.Activity
import android.appwidget.AppWidgetManager
import android.content.Intent
import android.graphics.Color
import android.net.Uri
import android.os.Bundle
import android.view.View
import android.view.ViewGroup
import android.widget.AdapterView
import android.widget.ArrayAdapter
import android.widget.Button
import android.widget.CheckBox
import android.widget.LinearLayout
import android.widget.Spinner
import android.widget.TextView
import android.widget.Toast

/**
 * Tela de configuração do Command Deck Widget (`ACTION_APPWIDGET_CONFIGURE`).
 * Permite escolher um perfil sincronizado do Stream Deck e exibir todos os seus botões
 * ou um subconjunto selecionado para cada instância do widget na tela inicial.
 */
class DeckWidgetConfigActivity : Activity() {
    private var appWidgetId: Int = AppWidgetManager.INVALID_APPWIDGET_ID
    private var profiles: List<DeckCatalogStore.DeckProfileMeta> = emptyList()
    private var selectedProfileIndex: Int = 0
    private val buttonCheckBoxes = mutableListOf<Pair<String, CheckBox>>()

    private lateinit var emptyContainer: View
    private lateinit var contentContainer: View
    private lateinit var profileSpinner: Spinner
    private lateinit var allButtonsCheckBox: CheckBox
    private lateinit var buttonsHeader: TextView
    private lateinit var buttonsContainer: LinearLayout
    private lateinit var saveButton: Button
    private lateinit var cancelButton: Button
    private lateinit var openAppButton: Button

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        appWidgetId = intent?.extras?.getInt(
            AppWidgetManager.EXTRA_APPWIDGET_ID,
            AppWidgetManager.INVALID_APPWIDGET_ID,
        ) ?: AppWidgetManager.INVALID_APPWIDGET_ID

        // Garante que cancelar antes de salvar não adiciona um widget órfão.
        setResult(
            RESULT_CANCELED,
            Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, appWidgetId),
        )
        if (appWidgetId == AppWidgetManager.INVALID_APPWIDGET_ID) {
            finish()
            return
        }

        setContentView(R.layout.deck_widget_config)

        emptyContainer = findViewById(R.id.deck_config_empty_container)
        contentContainer = findViewById(R.id.deck_config_content)
        profileSpinner = findViewById(R.id.deck_config_profile_spinner)
        allButtonsCheckBox = findViewById(R.id.deck_config_all_buttons_checkbox)
        buttonsHeader = findViewById(R.id.deck_config_buttons_header)
        buttonsContainer = findViewById(R.id.deck_config_buttons_container)
        saveButton = findViewById(R.id.deck_config_save_btn)
        cancelButton = findViewById(R.id.deck_config_cancel_btn)
        openAppButton = findViewById(R.id.deck_config_open_app_btn)

        cancelButton.setOnClickListener { finish() }
        openAppButton.setOnClickListener {
            val openIntent = Intent(this, MainActivity::class.java).apply {
                action = Intent.ACTION_VIEW
                data = Uri.parse("command://shortcut/deck_button")
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            startActivity(openIntent)
            finish()
        }

        val catalog = DeckCatalogStore.loadCatalog(applicationContext)
        profiles = catalog.profiles
        if (profiles.isEmpty()) {
            emptyContainer.visibility = View.VISIBLE
            contentContainer.visibility = View.GONE
            saveButton.isEnabled = false
            saveButton.alpha = 0.5f
            return
        }

        emptyContainer.visibility = View.GONE
        contentContainer.visibility = View.VISIBLE

        val existingConfig = DeckCatalogStore.loadWidgetConfig(applicationContext, appWidgetId)
        val initialProfileIndex = if (existingConfig != null) {
            profiles.indexOfFirst { it.id == existingConfig.profileId }.coerceAtLeast(0)
        } else {
            profiles.indexOfFirst { !it.isFolder && it.isDefault }
                .takeIf { it >= 0 }
                ?: profiles.indexOfFirst { !it.isFolder }.coerceAtLeast(0)
        }
        selectedProfileIndex = initialProfileIndex

        val profileNames = profiles.map { it.name }
        val adapter = object : ArrayAdapter<String>(
            this,
            android.R.layout.simple_spinner_item,
            profileNames,
        ) {
            override fun getView(position: Int, convertView: View?, parent: ViewGroup): View {
                val view = super.getView(position, convertView, parent)
                (view as? TextView)?.setTextColor(Color.parseColor("#FFE4E1ED"))
                return view
            }

            override fun getDropDownView(position: Int, convertView: View?, parent: ViewGroup): View {
                val view = super.getDropDownView(position, convertView, parent)
                view.setBackgroundColor(Color.parseColor("#FF1F1F27"))
                (view as? TextView)?.apply {
                    setTextColor(Color.parseColor("#FFE4E1ED"))
                    setPadding(24, 24, 24, 24)
                }
                return view
            }
        }
        adapter.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item)
        profileSpinner.adapter = adapter
        profileSpinner.setSelection(initialProfileIndex)

        allButtonsCheckBox.isChecked = existingConfig?.showAllButtons ?: true
        allButtonsCheckBox.setOnCheckedChangeListener { _, isChecked ->
            updateButtonCheckBoxesEnabled(!isChecked)
        }

        profileSpinner.onItemSelectedListener = object : AdapterView.OnItemSelectedListener {
            override fun onItemSelected(parent: AdapterView<*>?, view: View?, position: Int, id: Long) {
                selectedProfileIndex = position
                val presetIds = if (existingConfig?.profileId == profiles[position].id) {
                    existingConfig.selectedButtonIds.toSet()
                } else {
                    emptySet()
                }
                renderButtonCheckBoxes(profiles[position], presetIds)
            }

            override fun onNothingSelected(parent: AdapterView<*>?) = Unit
        }

        val initialPresetIds = if (existingConfig?.profileId == profiles[initialProfileIndex].id) {
            existingConfig.selectedButtonIds.toSet()
        } else {
            emptySet()
        }
        renderButtonCheckBoxes(profiles[initialProfileIndex], initialPresetIds)

        saveButton.setOnClickListener { saveAndFinish() }
    }

    private fun renderButtonCheckBoxes(
        profile: DeckCatalogStore.DeckProfileMeta,
        preselectedIds: Set<String>,
    ) {
        buttonsContainer.removeAllViews()
        buttonCheckBoxes.clear()

        if (profile.buttons.isEmpty()) {
            val emptyLabel = TextView(this).apply {
                text = getString(R.string.deck_widget_config_no_buttons)
                setTextColor(Color.parseColor("#FFCAC4D4"))
                textSize = 13f
                setPadding(8, 12, 8, 12)
            }
            buttonsContainer.addView(emptyLabel)
            return
        }

        val selectAllByDefault = preselectedIds.isEmpty()
        for (button in profile.buttons) {
            val checkBox = CheckBox(this).apply {
                text = button.label
                setTextColor(Color.parseColor("#FFE4E1ED"))
                textSize = 14f
                isChecked = selectAllByDefault || button.id in preselectedIds
                setPadding(8, 14, 8, 14)
            }
            buttonCheckBoxes.add(button.id to checkBox)
            buttonsContainer.addView(checkBox)
        }
        updateButtonCheckBoxesEnabled(!allButtonsCheckBox.isChecked)
    }

    private fun updateButtonCheckBoxesEnabled(enabled: Boolean) {
        val alpha = if (enabled) 1.0f else 0.55f
        buttonsHeader.alpha = alpha
        for ((_, box) in buttonCheckBoxes) {
            box.isEnabled = enabled
            box.alpha = alpha
        }
    }

    private fun saveAndFinish() {
        val profile = profiles.getOrNull(selectedProfileIndex) ?: return
        val selectedIds = if (allButtonsCheckBox.isChecked) {
            emptyList()
        } else {
            val checked = buttonCheckBoxes
                .filter { (_, box) -> box.isChecked }
                .map { (id, _) -> id }
            if (checked.isEmpty() && profile.buttons.isNotEmpty()) {
                Toast.makeText(
                    this,
                    R.string.deck_widget_config_select_at_least_one,
                    Toast.LENGTH_SHORT,
                ).show()
                return
            }
            checked
        }

        DeckCatalogStore.saveWidgetConfig(
            applicationContext,
            appWidgetId,
            DeckCatalogStore.WidgetConfig(
                profileId = profile.id,
                selectedButtonIds = selectedIds,
            ),
        )
        DeckWidgetProvider.updateWidget(applicationContext, appWidgetId, notifyCollection = true)

        setResult(
            RESULT_OK,
            Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, appWidgetId),
        )
        finish()
    }
}
