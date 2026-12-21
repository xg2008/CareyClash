package com.careyclash.android.core

import com.careyclash.android.model.ProxyNode
import okhttp3.HttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject
import java.util.concurrent.TimeUnit

data class GroupSnapshot(
    val name: String,
    val now: String,
    val nodes: List<ProxyNode>
)

class MihomoApiClient(
    private val host: String = "127.0.0.1",
    private val port: Int = 9090
) {

    private val client = OkHttpClient.Builder()
        .connectTimeout(2, TimeUnit.SECONDS)
        .readTimeout(6, TimeUnit.SECONDS)
        .build()

    private val jsonMedia = "application/json; charset=utf-8".toMediaType()

    private fun apiUrl(vararg segments: String): HttpUrl {
        val builder = HttpUrl.Builder()
            .scheme("http")
            .host(host)
            .port(port)
        segments.forEach { builder.addPathSegment(it) }
        return builder.build()
    }

    fun getVersion(): String? {
        return try {
            val req = Request.Builder().url(apiUrl("version")).build()
            client.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) return null
                val body = resp.body?.string() ?: return null
                JSONObject(body).optString("version", "")
            }
        } catch (_: Exception) {
            null
        }
    }

    fun isAlive(): Boolean = !getVersion().isNullOrBlank()

    fun getGroupSnapshots(primaryGroupName: String, aiGroupName: String): Pair<GroupSnapshot?, GroupSnapshot?> {
        return try {
            val req = Request.Builder().url(apiUrl("proxies")).build()
            client.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) return Pair(null, null)
                val body = resp.body?.string() ?: return Pair(null, null)
                val proxiesObj = JSONObject(body).optJSONObject("proxies") ?: return Pair(null, null)

                fun parseGroup(groupName: String): GroupSnapshot? {
                    val gObj = proxiesObj.optJSONObject(groupName) ?: return null
                    val now = gObj.optString("now", "")
                    val allArr = gObj.optJSONArray("all") ?: return GroupSnapshot(groupName, now, emptyList())
                    val list = mutableListOf<ProxyNode>()
                    for (i in 0 until allArr.length()) {
                        val nodeName = allArr.optString(i, "")
                        if (nodeName.isBlank() || NodeScorer.isInfoNode(nodeName)) continue
                        val nodeObj = proxiesObj.optJSONObject(nodeName)
                        val type = nodeObj?.optString("type", "") ?: ""
                        var delay = -1
                        val hist = nodeObj?.optJSONArray("history")
                        if (hist != null && hist.length() > 0) {
                            delay = hist.optJSONObject(hist.length() - 1)?.optInt("delay", -1) ?: -1
                        }
                        list.add(ProxyNode(name = nodeName, type = type, delayMs = delay))
                    }
                    return GroupSnapshot(groupName, now, list)
                }

                val primarySnap = parseGroup(primaryGroupName)
                    ?: parseGroup("CareyProxy")
                    ?: parseGroup("GLOBAL")
                val aiSnap = parseGroup(aiGroupName)
                    ?: parseGroup("CareyAI")

                Pair(primarySnap, aiSnap)
            }
        } catch (_: Exception) {
            Pair(null, null)
        }
    }

    fun selectNode(groupName: String, nodeName: String): Boolean {
        return try {
            val payload = JSONObject().put("name", nodeName).toString()
            val req = Request.Builder()
                .url(apiUrl("proxies", groupName))
                .put(payload.toRequestBody(jsonMedia))
                .build()
            client.newCall(req).execute().use { it.isSuccessful }
        } catch (_: Exception) {
            false
        }
    }

    fun testNodeDelay(nodeName: String, timeoutMs: Int = 4500): Int {
        return try {
            val probeUrl = HttpUrl.Builder()
                .scheme("https")
                .host("www.gstatic.com")
                .addPathSegment("generate_204")
                .build()
                .toString()
            val url = apiUrl("proxies", nodeName, "delay")
                .newBuilder()
                .addQueryParameter("timeout", timeoutMs.toString())
                .addQueryParameter("url", probeUrl)
                .build()
            val req = Request.Builder().url(url).build()
            client.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) return 0
                val body = resp.body?.string() ?: return 0
                JSONObject(body).optInt("delay", 0)
            }
        } catch (_: Exception) {
            0
        }
    }

    fun setMode(mode: String): Boolean {
        return try {
            val payload = JSONObject().put("mode", mode.lowercase()).toString()
            val req = Request.Builder()
                .url(apiUrl("configs"))
                .patch(payload.toRequestBody(jsonMedia))
                .build()
            client.newCall(req).execute().use { it.isSuccessful }
        } catch (_: Exception) {
            false
        }
    }

    fun readTrafficSnapshot(): Pair<Long, Long>? {
        val streamClient = OkHttpClient.Builder()
            .connectTimeout(2, TimeUnit.SECONDS)
            .readTimeout(3, TimeUnit.SECONDS)
            .build()
        return try {
            val req = Request.Builder().url(apiUrl("traffic")).build()
            streamClient.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) return null
                val reader = resp.body?.charStream()?.buffered() ?: return null
                val line = reader.readLine() ?: return null
                val j = JSONObject(line)
                Pair(j.optLong("up", 0L), j.optLong("down", 0L))
            }
        } catch (_: Exception) {
            null
        }
    }
}
