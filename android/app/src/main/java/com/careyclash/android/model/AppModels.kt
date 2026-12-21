package com.careyclash.android.model

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

enum class DualChannelMode {
    NOT_CONFIGURED,
    SINGLE_SUB_REUSE,
    DUAL_SUB_CHAIN
}

data class AppSettings(
    val primarySubUrl: String = "",
    val aiSubUrl: String = "",
    val primaryGroupName: String = "CareyProxy",
    val aiGroupName: String = "CareyAI",
    val selectedDownloadNode: String = "",
    val selectedAiNode: String = "",
    val routingMode: String = "rule", // rule, global, direct
    val themeMode: String = "light",  // light, dark, system
    val language: String = "zh",      // zh, en
    val enableAiChainRelay: Boolean = true,
    val blockQuic: Boolean = true,
    val moduleAi: Boolean = true,
    val moduleVideoDownload: Boolean = true,
    val moduleCnDirect: Boolean = true,
    val modulePrivacyBlock: Boolean = true,
    val customRules: List<String> = emptyList(),
    val lastUpdated: String = "",
    val lastNodeCount: Int = 0
)

data class ProxyNode(
    val name: String,
    val type: String = "",
    val delayMs: Int = -1 // -1 = untested, 0 = timeout/error, >0 = ms
)

data class TrafficStats(
    val upBytesPerSec: Long = 0L,
    val downBytesPerSec: Long = 0L,
    val totalUpBytes: Long = 0L,
    val totalDownBytes: Long = 0L
)

enum class ConnectionState {
    DISCONNECTED,
    CONNECTING,
    CONNECTED
}

data class VpnUiState(
    val connectionState: ConnectionState = ConnectionState.DISCONNECTED,
    val statusMessage: String = "",
    val errorMessage: String = "",
    val dualChannelMode: DualChannelMode = DualChannelMode.NOT_CONFIGURED,
    val activeDownloadGroup: String = "CareyProxy",
    val activeAiGroup: String = "CareyAI",
    val currentDownloadNode: String = "",
    val currentAiNode: String = "",
    val aiDelayMs: Int = -1,
    val downloadDelayMs: Int = -1,
    val downloadNodes: List<ProxyNode> = emptyList(),
    val aiNodes: List<ProxyNode> = emptyList(),
    val traffic: TrafficStats = TrafficStats(),
    val coreVersion: String = "",
    val coreLogs: List<String> = emptyList()
)

class SettingsRepository(context: Context) {
    private val prefs = context.getSharedPreferences("careyclash_prefs", Context.MODE_PRIVATE)

    fun load(): AppSettings {
        val raw = prefs.getString(KEY_SETTINGS, null) ?: return AppSettings()
        return try {
            val j = JSONObject(raw)
            val rulesArr = j.optJSONArray("customRules")
            val rules = mutableListOf<String>()
            if (rulesArr != null) {
                for (i in 0 until rulesArr.length()) {
                    val item = rulesArr.optString(i, "").trim()
                    if (item.isNotEmpty()) rules.add(item)
                }
            }
            AppSettings(
                primarySubUrl = j.optString("primarySubUrl", ""),
                aiSubUrl = j.optString("aiSubUrl", ""),
                primaryGroupName = j.optString("primaryGroupName", "CareyProxy").ifBlank { "CareyProxy" },
                aiGroupName = j.optString("aiGroupName", "CareyAI").ifBlank { "CareyAI" },
                selectedDownloadNode = j.optString("selectedDownloadNode", ""),
                selectedAiNode = j.optString("selectedAiNode", ""),
                routingMode = j.optString("routingMode", "rule"),
                themeMode = j.optString("themeMode", "light"),
                language = j.optString("language", "zh"),
                enableAiChainRelay = j.optBoolean("enableAiChainRelay", true),
                blockQuic = j.optBoolean("blockQuic", true),
                moduleAi = j.optBoolean("moduleAi", true),
                moduleVideoDownload = j.optBoolean("moduleVideoDownload", true),
                moduleCnDirect = j.optBoolean("moduleCnDirect", true),
                modulePrivacyBlock = j.optBoolean("modulePrivacyBlock", true),
                customRules = rules,
                lastUpdated = j.optString("lastUpdated", ""),
                lastNodeCount = j.optInt("lastNodeCount", 0)
            )
        } catch (_: Exception) {
            AppSettings()
        }
    }

    fun save(settings: AppSettings) {
        val j = JSONObject().apply {
            put("primarySubUrl", settings.primarySubUrl)
            put("aiSubUrl", settings.aiSubUrl)
            put("primaryGroupName", settings.primaryGroupName)
            put("aiGroupName", settings.aiGroupName)
            put("selectedDownloadNode", settings.selectedDownloadNode)
            put("selectedAiNode", settings.selectedAiNode)
            put("routingMode", settings.routingMode)
            put("themeMode", settings.themeMode)
            put("language", settings.language)
            put("enableAiChainRelay", settings.enableAiChainRelay)
            put("blockQuic", settings.blockQuic)
            put("moduleAi", settings.moduleAi)
            put("moduleVideoDownload", settings.moduleVideoDownload)
            put("moduleCnDirect", settings.moduleCnDirect)
            put("modulePrivacyBlock", settings.modulePrivacyBlock)
            put("customRules", JSONArray(settings.customRules))
            put("lastUpdated", settings.lastUpdated)
            put("lastNodeCount", settings.lastNodeCount)
        }
        prefs.edit().putString(KEY_SETTINGS, j.toString()).apply()
    }

    companion object {
        private const val KEY_SETTINGS = "settings_json_v1"
    }
}
