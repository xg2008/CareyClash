package com.careyclash.android.core

import android.content.Context
import android.net.Uri
import android.util.Base64
import com.careyclash.android.model.AppSettings
import com.careyclash.android.model.DualChannelMode
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject
import java.io.File
import java.net.URLDecoder
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.TimeUnit

data class SyncResult(
    val nodeCount: Int,
    val primaryGroupName: String,
    val mode: DualChannelMode,
    val summary: String,
    val updatedAt: String
)

class ConfigBuilder(private val context: Context) {

    private val httpClient = OkHttpClient.Builder()
        .connectTimeout(20, TimeUnit.SECONDS)
        .readTimeout(25, TimeUnit.SECONDS)
        .followRedirects(true)
        .build()

    val mihomoDir: File
        get() = File(context.filesDir, "mihomo").apply { mkdirs() }

    val rawPrimarySubFile: File
        get() = File(mihomoDir, "raw_primary.txt")

    val rawAiSubFile: File
        get() = File(mihomoDir, "raw_ai.txt")

    val runtimeConfigFile: File
        get() = File(mihomoDir, "config.yaml")

    val tun2SocksConfigFile: File
        get() = File(mihomoDir, "hev-socks5-tunnel.yml")

    fun ensureGeoAssetsExtracted() {
        val assetFiles = listOf("geoip.metadb", "Country.mmdb")
        for (name in assetFiles) {
            val dest = File(mihomoDir, name)
            if (dest.exists() && dest.length() > 1024L) continue
            try {
                context.assets.open("mihomo/$name").use { input ->
                    dest.outputStream().use { output ->
                        input.copyTo(output)
                    }
                }
            } catch (_: Exception) {
            }
        }
    }

    fun detectDualChannelMode(settings: AppSettings): DualChannelMode {
        if (!rawPrimarySubFile.exists() || rawPrimarySubFile.length() < 20L) {
            return DualChannelMode.NOT_CONFIGURED
        }
        val hasAi = settings.aiSubUrl.isNotBlank() && rawAiSubFile.exists() && rawAiSubFile.length() > 20L
        return if (hasAi) DualChannelMode.DUAL_SUB_CHAIN else DualChannelMode.SINGLE_SUB_REUSE
    }

    fun syncSubscriptions(settings: AppSettings): SyncResult {
        val primaryInput = settings.primarySubUrl.trim()
        if (primaryInput.isEmpty()) {
            throw IllegalArgumentException("Primary (Download) subscription URL or node link cannot be empty.")
        }

        val primaryRaw = if (primaryInput.startsWith("http://", true) || primaryInput.startsWith("https://", true)) {
            downloadText(primaryInput)
        } else {
            primaryInput
        }
        if (primaryRaw.isBlank()) {
            throw IllegalStateException("Downloaded primary subscription is empty.")
        }
        rawPrimarySubFile.writeText(primaryRaw, Charsets.UTF_8)

        val aiInput = settings.aiSubUrl.trim()
        var aiErr = ""
        if (aiInput.isNotEmpty()) {
            try {
                val aiRaw = if (aiInput.startsWith("http://", true) || aiInput.startsWith("https://", true)) {
                    downloadText(aiInput)
                } else {
                    aiInput
                }
                if (aiRaw.isNotBlank()) {
                    rawAiSubFile.writeText(aiRaw, Charsets.UTF_8)
                } else {
                    aiErr = "AI subscription returned empty"
                }
            } catch (e: Exception) {
                aiErr = e.message ?: "Network error"
            }
        } else {
            if (rawAiSubFile.exists()) rawAiSubFile.delete()
        }

        val (count, primaryGroup, mode) = buildRuntimeConfig(primaryRaw, settings)
        val ts = SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US).format(Date())
        val isZh = settings.language.startsWith("zh", ignoreCase = true)
        val summary = when {
            mode == DualChannelMode.DUAL_SUB_CHAIN -> if (isZh) {
                "双订阅双通道已更新：共 $count 个节点（AI 通道独立链式代理已就绪）。"
            } else {
                "Dual-subscription channels synced: $count nodes (AI chain relay ready)."
            }
            aiInput.isEmpty() -> if (isZh) {
                "单订阅双通道已启用：共 $count 个节点，AI 通道 (${settings.aiGroupName}) 已自动复用全部节点并关闭链式代理防自环。"
            } else {
                "Single-subscription auto-reuse enabled: $count nodes. AI Channel (${settings.aiGroupName}) reuses all nodes without dialer-proxy (zero self-loop)."
            }
            else -> if (isZh) {
                "主订阅已更新 ($count 节点)，AI 订阅拉取失败 ($aiErr)，已自动降级为单订阅双通道复用。"
            } else {
                "Primary synced ($count nodes). AI sub failed ($aiErr) — fell back to single-sub auto-reuse."
            }
        }
        return SyncResult(count, primaryGroup, mode, summary, ts)
    }

    fun rebuildFromSaved(settings: AppSettings): Triple<Int, String, DualChannelMode> {
        if (rawPrimarySubFile.exists() && rawPrimarySubFile.length() > 10L) {
            val raw = rawPrimarySubFile.readText(Charsets.UTF_8)
            return buildRuntimeConfig(raw, settings)
        }
        val minimal = buildHeaderYaml(settings) +
            "proxies: []\n" +
            "proxy-groups:\n" +
            "  - name: CareyProxy\n" +
            "    type: select\n" +
            "    proxies:\n" +
            "      - DIRECT\n" +
            "rules:\n" +
            "  - MATCH,DIRECT\n"
        runtimeConfigFile.writeText(minimal, Charsets.UTF_8)
        return Triple(0, "CareyProxy", DualChannelMode.NOT_CONFIGURED)
    }

    fun writeTun2SocksConfig() {
        val yml = """
            tunnel:
              mtu: 8500
            socks5:
              port: 7890
              address: 127.0.0.1
              udp: 'udp'
            mapdns:
              address: 198.18.0.2
              port: 53
              network: 240.0.0.0
              netmask: 240.0.0.0
              cache-size: 10000
            misc:
              task-stack-size: 81920
              tcp-buffer-size: 65536
              connect-timeout: 5000
              read-write-timeout: 60000
              log-level: warn
        """.trimIndent() + "\n"
        tun2SocksConfigFile.writeText(yml, Charsets.UTF_8)
    }

    private fun downloadText(url: String): String {
        val req = Request.Builder()
            .url(url)
            .header("User-Agent", "clash-verge/v1.7.7 mihomo/1.19.0 CareyClash-Android/1.01")
            .build()
        httpClient.newCall(req).execute().use { resp ->
            if (!resp.isSuccessful) {
                throw IllegalStateException("HTTP ${resp.code} fetching subscription")
            }
            return resp.body?.string() ?: ""
        }
    }

    private fun buildRuntimeConfig(rawContent: String, settings: AppSettings): Triple<Int, String, DualChannelMode> {
        var content = rawContent.trim()
        if (looksLikeClashYaml(content)) {
            return buildFromClashYaml(content, settings)
        }
        val decoded = tryDecodeBase64(content)
        if (!decoded.isNullOrBlank()) {
            if (looksLikeClashYaml(decoded)) {
                return buildFromClashYaml(decoded, settings)
            }
            content = decoded
        }

        val yamlProxies = mutableListOf<String>()
        val nodeNames = mutableListOf<String>()
        val lines = content.split('\n', '\r').map { it.trim() }.filter { it.isNotEmpty() && !it.startsWith("#") }
        var idx = 1
        for (line in lines) {
            val parsed = convertUriToClashProxyYaml(line, idx)
            if (parsed != null) {
                var uniqueName = parsed.first
                var dup = 2
                while (nodeNames.contains(uniqueName)) {
                    uniqueName = "${parsed.first} #$dup"
                    dup++
                }
                val yamlItem = if (uniqueName != parsed.first) {
                    parsed.second.replace("name: ${yamlQuote(parsed.first)}", "name: ${yamlQuote(uniqueName)}")
                } else {
                    parsed.second
                }
                nodeNames.add(uniqueName)
                yamlProxies.add(yamlItem)
                idx++
            }
        }

        if (yamlProxies.isEmpty()) {
            throw IllegalArgumentException("No valid proxy nodes found. Please provide a Clash YAML subscription, Base64 subscription, or proxy node URIs.")
        }

        val primaryGroup = "CareyProxy"
        val existingSet = nodeNames.toMutableSet()
        val (aiProxyBlocks, aiNodeNames) = extractDedicatedAiProxies(settings, primaryGroup, existingSet)
        val hasDedicatedAi = aiNodeNames.isNotEmpty()
        val mode = if (hasDedicatedAi) DualChannelMode.DUAL_SUB_CHAIN else DualChannelMode.SINGLE_SUB_REUSE

        val aiGroupName = settings.aiGroupName.ifBlank { "CareyAI" }
        val sb = StringBuilder()
        sb.append(buildHeaderYaml(settings))
        sb.appendLine("proxies:")
        yamlProxies.forEach { sb.appendLine(it) }
        aiProxyBlocks.forEach { sb.appendLine(it) }

        sb.appendLine("proxy-groups:")
        appendAiProxyGroup(sb, settings, primaryGroup, aiNodeNames, nodeNames)
        sb.appendLine("  - name: $primaryGroup")
        sb.appendLine("    type: select")
        sb.appendLine("    proxies:")
        nodeNames.filterNot { NodeScorer.isInfoNode(it) }.forEach { sb.appendLine("      - ${yamlQuote(it)}") }
        sb.appendLine("      - DIRECT")

        sb.appendLine("rules:")
        appendInjectedRules(sb, settings, primaryGroup, aiGroupName)
        sb.appendLine("  - DOMAIN-SUFFIX,local,DIRECT")
        sb.appendLine("  - IP-CIDR,127.0.0.0/8,DIRECT,no-resolve")
        sb.appendLine("  - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve")
        sb.appendLine("  - IP-CIDR,172.16.0.0/12,DIRECT,no-resolve")
        sb.appendLine("  - IP-CIDR,192.168.0.0/16,DIRECT,no-resolve")
        sb.appendLine("  - GEOIP,LAN,DIRECT,no-resolve")
        sb.appendLine("  - GEOIP,CN,DIRECT")
        sb.appendLine("  - MATCH,$primaryGroup")

        runtimeConfigFile.writeText(sb.toString(), Charsets.UTF_8)
        return Triple(nodeNames.size, primaryGroup, mode)
    }

    private fun buildFromClashYaml(yaml: String, settings: AppSettings): Triple<Int, String, DualChannelMode> {
        val managedTopKeys = setOf(
            "port", "socks-port", "redir-port", "tproxy-port", "mixed-port",
            "allow-lan", "bind-address", "mode", "log-level", "ipv6",
            "external-controller", "secret", "unified-delay", "tcp-concurrent",
            "keep-alive-interval", "find-process-mode", "dns", "tun", "profile",
            "geodata-mode", "geo-auto-update", "geox-url"
        )

        val lines = yaml.replace("\r\n", "\n").split('\n')
        var proxyCount = 0
        var detectedSelectGroup = ""
        var inProxies = false
        var inProxyGroups = false
        var currentGroupName = ""
        val existingProxyNames = mutableSetOf<String>()
        val mainNodeNames = mutableListOf<String>()

        for (rawLine in lines) {
            val trimEnd = rawLine.trimEnd()
            if (trimEnd.isNotEmpty() && !trimEnd[0].isWhitespace() && !trimEnd.startsWith("#")) {
                val cIdx = trimEnd.indexOf(':')
                if (cIdx > 0) {
                    val topKey = trimEnd.substring(0, cIdx).trim()
                    inProxies = topKey.equals("proxies", true)
                    inProxyGroups = topKey.equals("proxy-groups", true)
                }
            }
            if (inProxies) {
                val t = trimEnd.trim()
                if (t.startsWith("- {")) {
                    proxyCount++
                    extractFlowField(t, "name")?.let { nm ->
                        existingProxyNames.add(nm)
                        if (!NodeScorer.isInfoNode(nm) && !mainNodeNames.contains(nm)) mainNodeNames.add(nm)
                    }
                } else if (t.startsWith("- name:")) {
                    proxyCount++
                    val nm = unquoteYaml(t.substring(7).trim())
                    if (nm.isNotEmpty()) {
                        existingProxyNames.add(nm)
                        if (!NodeScorer.isInfoNode(nm) && !mainNodeNames.contains(nm)) mainNodeNames.add(nm)
                    }
                }
            } else if (inProxyGroups && detectedSelectGroup.isEmpty()) {
                val t = trimEnd.trim()
                if (t.startsWith("- {")) {
                    val gtype = extractFlowField(t, "type") ?: ""
                    if (gtype.equals("select", true)) {
                        extractFlowField(t, "name")?.let { detectedSelectGroup = it }
                    }
                } else if (t.startsWith("- name:")) {
                    currentGroupName = unquoteYaml(t.substring(7).trim())
                } else if (t.startsWith("name:") && currentGroupName.isEmpty()) {
                    currentGroupName = unquoteYaml(t.substring(5).trim())
                } else if (t.startsWith("type:")) {
                    val gtype = unquoteYaml(t.substring(5).trim())
                    if (gtype.equals("select", true) && currentGroupName.isNotEmpty()) {
                        detectedSelectGroup = currentGroupName
                    }
                }
            }
        }

        val primaryGroup = detectedSelectGroup.ifBlank { "GLOBAL" }
        val (aiProxyBlocks, aiNodeNames) = extractDedicatedAiProxies(settings, primaryGroup, existingProxyNames)
        val hasDedicatedAi = aiNodeNames.isNotEmpty()
        val hasAiGroup = hasDedicatedAi || mainNodeNames.isNotEmpty()
        val aiGroupName = settings.aiGroupName.ifBlank { "CareyAI" }
        val effectiveAiGroup = if (hasAiGroup) aiGroupName else primaryGroup
        val mode = if (hasDedicatedAi) DualChannelMode.DUAL_SUB_CHAIN else DualChannelMode.SINGLE_SUB_REUSE

        val keptBody = StringBuilder()
        var skippingSection = false
        var injectedAiProxies = false
        var injectedAiGroup = false
        var activeListSection = ""
        var rawListDelta = 0
        var detectedSectionIndent = false

        for (rawLine in lines) {
            val trimEnd = rawLine.trimEnd()
            if (trimEnd.isNotEmpty() && !trimEnd[0].isWhitespace() && !trimEnd.startsWith("#")) {
                val cIdx = trimEnd.indexOf(':')
                if (cIdx > 0) {
                    val topKey = trimEnd.substring(0, cIdx).trim()
                    skippingSection = managedTopKeys.contains(topKey.lowercase())
                    if (topKey.equals("proxies", true) || topKey.equals("proxy-groups", true) || topKey.equals("rules", true)) {
                        activeListSection = topKey.lowercase()
                        detectedSectionIndent = false
                        rawListDelta = 0
                    } else {
                        activeListSection = ""
                    }
                }
            }
            if (skippingSection) continue

            var outLine = trimEnd
            val t = trimEnd.trim()

            // Normalize indentation of proxies / proxy-groups / rules to 2 spaces so injected 2-space entries ALWAYS parse cleanly
            if (activeListSection.isNotEmpty() &&
                !t.equals("proxies:", true) &&
                !t.equals("proxy-groups:", true) &&
                !t.equals("rules:", true) &&
                t.isNotEmpty() && !t.startsWith("#")
            ) {
                var leadSpaces = 0
                while (leadSpaces < outLine.length && outLine[leadSpaces] == ' ') leadSpaces++
                if (!detectedSectionIndent && t.startsWith("-")) {
                    rawListDelta = 2 - leadSpaces
                    detectedSectionIndent = true
                }
                if (detectedSectionIndent && rawListDelta != 0) {
                    outLine = if (rawListDelta < 0) {
                        val removeCount = minOf(-rawListDelta, leadSpaces)
                        outLine.substring(removeCount)
                    } else {
                        " ".repeat(rawListDelta) + outLine
                    }
                }
            }

            if (activeListSection == "proxy-groups" && t.startsWith("- ") && !t.startsWith("- name:", true) && !t.startsWith("- {")) {
                val itemName = unquoteYaml(t.substring(2).trim())
                if (NodeScorer.isInfoNode(itemName)) continue
            }

            keptBody.appendLine(outLine)

            if (!injectedAiProxies && t.equals("proxies:", true) && aiProxyBlocks.isNotEmpty()) {
                aiProxyBlocks.forEach { keptBody.appendLine(it) }
                injectedAiProxies = true
            } else if (!injectedAiGroup && t.equals("proxy-groups:", true) && hasAiGroup) {
                appendAiProxyGroup(keptBody, settings, primaryGroup, aiNodeNames, mainNodeNames)
                injectedAiGroup = true
            } else if (t.equals("rules:", true)) {
                appendInjectedRules(keptBody, settings, primaryGroup, effectiveAiGroup)
            }
        }

        val finalYaml = buildHeaderYaml(settings) + keptBody.toString()
        runtimeConfigFile.writeText(finalYaml, Charsets.UTF_8)
        return Triple(proxyCount, primaryGroup, mode)
    }

    private fun extractDedicatedAiProxies(
        settings: AppSettings,
        relayGroup: String,
        existingNames: MutableSet<String>
    ): Pair<List<String>, List<String>> {
        val blocks = mutableListOf<String>()
        val names = mutableListOf<String>()
        if (settings.aiSubUrl.isBlank() || !rawAiSubFile.exists()) return Pair(blocks, names)
        val raw = rawAiSubFile.readText(Charsets.UTF_8)
        if (raw.isBlank()) return Pair(blocks, names)

        val lines = raw.replace("\r\n", "\n").split('\n')
        var inProxies = false
        val currentBlock = mutableListOf<String>()

        fun flush() {
            if (currentBlock.isEmpty()) return
            val firstTrim = currentBlock[0].trim()
            if (firstTrim.startsWith("- {") && firstTrim.endsWith("}")) {
                val origName = extractFlowField(firstTrim, "name") ?: return
                val finalName = ensureUniqueAiName(origName, existingNames)
                var line = "  $firstTrim"
                if (finalName != origName) {
                    line = line.replaceFirst(
                        Regex("""name\s*:\s*(?:"[^"]+"|'[^']+'|[^,}]+)"""),
                        "name: ${yamlQuote(finalName)}"
                    )
                }
                if (settings.enableAiChainRelay && relayGroup.isNotEmpty() && !line.contains("dialer-proxy", true)) {
                    val closeIdx = line.lastIndexOf('}')
                    if (closeIdx > 0) {
                        line = line.substring(0, closeIdx) + ", dialer-proxy: ${yamlQuote(relayGroup)}}"
                    }
                }
                existingNames.add(finalName)
                names.add(finalName)
                blocks.add(line)
                return
            }

            var extractedName = ""
            var nameLineIdx = -1
            var hasDialer = false
            for (i in currentBlock.indices) {
                val lt = currentBlock[i].trim()
                if (lt.startsWith("- name:")) {
                    extractedName = unquoteYaml(lt.substring(7).trim())
                    nameLineIdx = i
                } else if (lt.startsWith("name:") && extractedName.isEmpty()) {
                    extractedName = unquoteYaml(lt.substring(5).trim())
                    nameLineIdx = i
                }
                if (lt.startsWith("dialer-proxy:", true)) hasDialer = true
            }
            if (extractedName.isEmpty()) return

            val uniqueName = ensureUniqueAiName(extractedName, existingNames)
            val sb = StringBuilder()
            for (i in currentBlock.indices) {
                var l = currentBlock[i]
                if (i == nameLineIdx && uniqueName != extractedName) {
                    val colon = l.indexOf(':')
                    if (colon > 0) l = l.substring(0, colon + 1) + " " + yamlQuote(uniqueName)
                }
                sb.appendLine(l)
            }
            if (settings.enableAiChainRelay && relayGroup.isNotEmpty() && !hasDialer) {
                sb.appendLine("    dialer-proxy: ${yamlQuote(relayGroup)}")
            }
            existingNames.add(uniqueName)
            names.add(uniqueName)
            blocks.add(sb.toString().trimEnd())
        }

        for (rawLine in lines) {
            val line = rawLine.trimEnd()
            if (line.isNotEmpty() && !line[0].isWhitespace() && !line.startsWith("#")) {
                val cIdx = line.indexOf(':')
                if (cIdx > 0) {
                    if (inProxies) {
                        flush()
                        currentBlock.clear()
                    }
                    inProxies = line.substring(0, cIdx).trim().equals("proxies", true)
                    continue
                }
            }
            if (!inProxies) continue
            val t = line.trim()
            if (t.isEmpty() || t.startsWith("#")) continue
            if (t.startsWith("- ")) {
                flush()
                currentBlock.clear()
                currentBlock.add(line)
            } else if (currentBlock.isNotEmpty()) {
                currentBlock.add(line)
            }
        }
        flush()
        return Pair(blocks, names)
    }

    private fun ensureUniqueAiName(orig: String, existing: Set<String>): String {
        var candidate = orig
        if (existing.contains(candidate)) candidate = "[AI] $orig"
        var idx = 2
        while (existing.contains(candidate)) {
            candidate = "[AI] $orig #$idx"
            idx++
        }
        return candidate
    }

    private fun appendAiProxyGroup(
        sb: StringBuilder,
        settings: AppSettings,
        primaryGroup: String,
        dedicatedAiNodes: List<String>,
        fallbackMainNodes: List<String>
    ) {
        val hasDedicated = dedicatedAiNodes.isNotEmpty()
        val sourceNodes = if (hasDedicated) {
            dedicatedAiNodes
        } else {
            fallbackMainNodes.filter { it.isNotBlank() && !NodeScorer.isInfoNode(it) }.distinct()
        }
        if (sourceNodes.isEmpty()) return

        val ordered = sourceNodes.sortedBy { NodeScorer.aiOrderRank(it) }
        val aiGroup = settings.aiGroupName.ifBlank { "CareyAI" }
        sb.appendLine("  - name: ${yamlQuote(aiGroup)}")
        sb.appendLine("    type: select")
        sb.appendLine("    proxies:")
        ordered.forEach { sb.appendLine("      - ${yamlQuote(it)}") }
        if (hasDedicated) {
            sb.appendLine("      - ${yamlQuote(primaryGroup)}")
        } else {
            sb.appendLine("      - DIRECT")
        }
    }

    private fun appendInjectedRules(
        sb: StringBuilder,
        settings: AppSettings,
        primaryGroup: String,
        aiGroup: String
    ) {
        if (settings.blockQuic) {
            sb.appendLine("  - AND,((NETWORK,UDP),(DST-PORT,443)),REJECT")
        }

        for (r in settings.customRules) {
            val rule = r.trim()
            if (rule.isEmpty() || rule.startsWith("#")) continue
            val resolved = rule.replace("{PROXY}", primaryGroup).replace("{AI}", aiGroup)
            sb.appendLine("  - $resolved")
        }

        if (settings.modulePrivacyBlock) {
            val blockDomains = listOf(
                "adservice.google.com", "doubleclick.net", "googlesyndication.com",
                "telemetry.microsoft.com", "vortex.data.microsoft.com", "settings-win.data.microsoft.com"
            )
            blockDomains.forEach { sb.appendLine("  - DOMAIN-SUFFIX,$it,REJECT") }
        }

        if (settings.moduleVideoDownload) {
            val videoDomains = listOf(
                "youtube.com", "youtu.be", "googlevideo.com", "ytimg.com", "ggpht.com", "youtubei.googleapis.com",
                "dl.google.com", "gvt1.com", "gvt2.com", "redirector.gvt1.com", "storage.googleapis.com",
                "netflix.com", "nflxvideo.net", "nflximg.net", "nflxso.net",
                "tiktok.com", "tiktokv.com", "tiktokcdn.com",
                "twitch.tv", "ttvnw.net", "vimeo.com", "disneyplus.com", "spotify.com", "scdn.co",
                "objects.githubusercontent.com", "release-assets.githubusercontent.com", "githubassets.com",
                "docker.io", "registry-1.docker.io", "production.cloudflare.docker.com",
                "steamcontent.com", "steamstatic.com", "akamaihd.net"
            )
            videoDomains.forEach { sb.appendLine("  - DOMAIN-SUFFIX,$it,$primaryGroup") }
        }

        if (settings.moduleAi) {
            val aiDomains = listOf(
                "claude.ai", "anthropic.com", "claude.com", "claudeusercontent.com",
                "gemini.google.com", "aistudio.google.com", "generativelanguage.googleapis.com",
                "alkalimakersuite-pa.clients6.google.com", "deepmind.com", "deepmind.google",
                "notebooklm.google.com", "labs.google", "antigravity.google", "antigravity.dev",
                "codeassist.google.com", "cloudcode-pa.googleapis.com", "googleapis.com",
                "google.com", "gstatic.com", "googleusercontent.com", "usercontent.google.com", "accounts.google.com", "g.co",
                "openai.com", "chatgpt.com", "oaistatic.com", "oaiusercontent.com", "sora.com",
                "cursor.sh", "cursor.com", "api.githubcopilot.com", "copilot-proxy.githubusercontent.com",
                "perplexity.ai", "poe.com", "x.ai", "grok.com", "groq.com",
                "mistral.ai", "cohere.ai", "huggingface.co", "midjourney.com", "replicate.com"
            )
            aiDomains.forEach { sb.appendLine("  - DOMAIN-SUFFIX,$it,$aiGroup") }
        }

        if (settings.moduleCnDirect) {
            val cnDomains = listOf(
                "cn", "baidu.com", "bdstatic.com", "qq.com", "weixin.qq.com", "wechat.com",
                "taobao.com", "tmall.com", "alicdn.com", "aliyun.com", "aliyuncs.com",
                "jd.com", "360buyimg.com", "bilibili.com", "hdslb.com", "zhihu.com",
                "douyin.com", "bytedance.com", "feishu.cn", "dingtalk.com",
                "163.com", "126.com", "mi.com", "xiaomi.com", "huawei.com", "wps.cn", "meituan.com"
            )
            cnDomains.forEach { sb.appendLine("  - DOMAIN-SUFFIX,$it,DIRECT") }
        }
    }

    private fun buildHeaderYaml(settings: AppSettings): String {
        val mode = settings.routingMode.lowercase().takeIf { it in listOf("rule", "global", "direct") } ?: "rule"
        return """
            mixed-port: 7890
            allow-lan: false
            mode: $mode
            log-level: info
            ipv6: false
            unified-delay: true
            tcp-concurrent: true
            geodata-mode: false
            geo-auto-update: false
            external-controller: 127.0.0.1:9090
            profile:
              store-selected: true
              store-fake-ip: false
            dns:
              enable: true
              ipv6: false
              enhanced-mode: redir-host
              nameserver:
                - 223.5.5.5
                - 119.29.29.29
              fallback:
                - 8.8.8.8
                - 1.1.1.1
        """.trimIndent() + "\n"
    }

    private fun looksLikeClashYaml(text: String): Boolean {
        return text.contains("\nproxies:") || text.startsWith("proxies:") || text.contains("\nproxy-groups:")
    }

    private fun tryDecodeBase64(text: String): String? {
        val cleaned = text.replace("\r", "").replace("\n", "").trim()
        if (cleaned.length < 16 || cleaned.contains("://")) return null
        return try {
            val padded = cleaned.replace('-', '+').replace('_', '/')
            val bytes = Base64.decode(padded, Base64.DEFAULT)
            val decoded = String(bytes, Charsets.UTF_8)
            if (decoded.contains("://") || looksLikeClashYaml(decoded)) decoded else null
        } catch (_: Exception) {
            null
        }
    }

    private fun convertUriToClashProxyYaml(uri: String, index: Int): Pair<String, String>? {
        return try {
            when {
                uri.startsWith("ss://", true) -> parseShadowsocks(uri, index)
                uri.startsWith("vmess://", true) -> parseVmess(uri, index)
                uri.startsWith("vless://", true) -> parseVless(uri, index)
                uri.startsWith("trojan://", true) -> parseTrojan(uri, index)
                uri.startsWith("hysteria2://", true) || uri.startsWith("hy2://", true) -> parseHysteria2(uri, index)
                else -> null
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun parseShadowsocks(uri: String, index: Int): Pair<String, String>? {
        val body = uri.substring(5)
        val hashIdx = body.indexOf('#')
        val name = if (hashIdx >= 0) urlDecode(body.substring(hashIdx + 1)).ifBlank { "SS-$index" } else "SS-$index"
        val main = if (hashIdx >= 0) body.substring(0, hashIdx) else body
        val atIdx = main.lastIndexOf('@')
        val userInfo: String
        val hostPort: String
        if (atIdx >= 0) {
            val rawUser = main.substring(0, atIdx)
            userInfo = if (rawUser.contains(':')) rawUser else String(Base64.decode(rawUser.replace('-', '+').replace('_', '/'), Base64.DEFAULT), Charsets.UTF_8)
            hostPort = main.substring(atIdx + 1).substringBefore('?')
        } else {
            val dec = String(Base64.decode(main.replace('-', '+').replace('_', '/'), Base64.DEFAULT), Charsets.UTF_8)
            val i = dec.lastIndexOf('@')
            if (i < 0) return null
            userInfo = dec.substring(0, i)
            hostPort = dec.substring(i + 1)
        }
        val colon = userInfo.indexOf(':')
        val portColon = hostPort.lastIndexOf(':')
        if (colon < 0 || portColon < 0) return null
        val cipher = userInfo.substring(0, colon)
        val password = userInfo.substring(colon + 1)
        val server = hostPort.substring(0, portColon).trim('[', ']')
        val port = hostPort.substring(portColon + 1).toIntOrNull() ?: return null
        val yaml = "  - {name: ${yamlQuote(name)}, type: ss, server: ${yamlQuote(server)}, port: $port, cipher: ${yamlQuote(cipher)}, password: ${yamlQuote(password)}, udp: true}"
        return Pair(name, yaml)
    }

    private fun parseVmess(uri: String, index: Int): Pair<String, String>? {
        val raw = uri.substring(8).trim()
        val jsonStr = String(Base64.decode(raw.replace('-', '+').replace('_', '/'), Base64.DEFAULT), Charsets.UTF_8)
        val j = JSONObject(jsonStr)
        val name = j.optString("ps", "").ifBlank { "VMess-$index" }
        val server = j.optString("add", "")
        val port = j.optString("port", "0").toIntOrNull() ?: return null
        val uuid = j.optString("id", "")
        val aid = j.optString("aid", "0").toIntOrNull() ?: 0
        val net = j.optString("net", "tcp")
        val tls = j.optString("tls", "").equals("tls", true)
        val sni = j.optString("sni", "").ifBlank { j.optString("host", "") }
        val path = j.optString("path", "/")
        if (server.isBlank() || uuid.isBlank()) return null
        val sb = StringBuilder("  - {name: ${yamlQuote(name)}, type: vmess, server: ${yamlQuote(server)}, port: $port, uuid: ${yamlQuote(uuid)}, alterId: $aid, cipher: auto, udp: true")
        if (tls) {
            sb.append(", tls: true")
            if (sni.isNotBlank()) sb.append(", servername: ${yamlQuote(sni)}")
        }
        if (net == "ws") {
            sb.append(", network: ws, ws-opts: {path: ${yamlQuote(path)}")
            if (sni.isNotBlank()) sb.append(", headers: {Host: ${yamlQuote(sni)}}")
            sb.append("}")
        }
        sb.append("}")
        return Pair(name, sb.toString())
    }

    private fun parseVless(uri: String, index: Int): Pair<String, String>? {
        val parsed = Uri.parse(uri)
        val name = parsed.fragment?.let { urlDecode(it) }?.ifBlank { "VLESS-$index" } ?: "VLESS-$index"
        val server = parsed.host ?: return null
        val port = parsed.port.takeIf { it > 0 } ?: return null
        val uuid = parsed.userInfo ?: return null
        val security = parsed.getQueryParameter("security") ?: ""
        val sni = parsed.getQueryParameter("sni") ?: parsed.getQueryParameter("host") ?: ""
        val type = parsed.getQueryParameter("type") ?: "tcp"
        val flow = parsed.getQueryParameter("flow") ?: ""
        val fp = parsed.getQueryParameter("fp") ?: ""
        val pbk = parsed.getQueryParameter("pbk") ?: ""
        val sid = parsed.getQueryParameter("sid") ?: ""
        val path = parsed.getQueryParameter("path") ?: "/"
        val sb = StringBuilder("  - {name: ${yamlQuote(name)}, type: vless, server: ${yamlQuote(server)}, port: $port, uuid: ${yamlQuote(uuid)}, udp: true")
        if (flow.isNotBlank()) sb.append(", flow: ${yamlQuote(flow)}")
        if (security == "tls" || security == "reality") {
            sb.append(", tls: true")
            if (sni.isNotBlank()) sb.append(", servername: ${yamlQuote(sni)}")
            if (fp.isNotBlank()) sb.append(", client-fingerprint: ${yamlQuote(fp)}")
            if (security == "reality" && pbk.isNotBlank()) {
                sb.append(", reality-opts: {public-key: ${yamlQuote(pbk)}, short-id: ${yamlQuote(sid)}}")
            }
        }
        if (type == "ws") {
            sb.append(", network: ws, ws-opts: {path: ${yamlQuote(path)}")
            if (sni.isNotBlank()) sb.append(", headers: {Host: ${yamlQuote(sni)}}")
            sb.append("}")
        }
        sb.append("}")
        return Pair(name, sb.toString())
    }

    private fun parseTrojan(uri: String, index: Int): Pair<String, String>? {
        val parsed = Uri.parse(uri)
        val name = parsed.fragment?.let { urlDecode(it) }?.ifBlank { "Trojan-$index" } ?: "Trojan-$index"
        val server = parsed.host ?: return null
        val port = parsed.port.takeIf { it > 0 } ?: return null
        val password = parsed.userInfo ?: return null
        val sni = parsed.getQueryParameter("sni") ?: server
        val yaml = "  - {name: ${yamlQuote(name)}, type: trojan, server: ${yamlQuote(server)}, port: $port, password: ${yamlQuote(password)}, sni: ${yamlQuote(sni)}, udp: true}"
        return Pair(name, yaml)
    }

    private fun parseHysteria2(uri: String, index: Int): Pair<String, String>? {
        val normalized = if (uri.startsWith("hy2://", true)) "hysteria2://" + uri.substring(6) else uri
        val parsed = Uri.parse(normalized)
        val name = parsed.fragment?.let { urlDecode(it) }?.ifBlank { "Hy2-$index" } ?: "Hy2-$index"
        val server = parsed.host ?: return null
        val port = parsed.port.takeIf { it > 0 } ?: 443
        val password = parsed.userInfo ?: return null
        val sni = parsed.getQueryParameter("sni") ?: server
        val insecure = parsed.getQueryParameter("insecure") == "1"
        val yaml = "  - {name: ${yamlQuote(name)}, type: hysteria2, server: ${yamlQuote(server)}, port: $port, password: ${yamlQuote(password)}, sni: ${yamlQuote(sni)}, skip-cert-verify: $insecure}"
        return Pair(name, yaml)
    }

    private fun extractFlowField(line: String, field: String): String? {
        val regex = Regex("""$field\s*:\s*(?:"([^"]+)"|'([^']+)'|([^,}]+))""")
        val m = regex.find(line) ?: return null
        return m.groupValues[1].ifEmpty { m.groupValues[2].ifEmpty { m.groupValues[3].trim() } }.takeIf { it.isNotEmpty() }
    }

    private fun unquoteYaml(value: String): String {
        val v = value.trim()
        return if ((v.startsWith("\"") && v.endsWith("\"")) || (v.startsWith("'") && v.endsWith("'"))) {
            v.substring(1, v.length - 1)
        } else v
    }

    private fun yamlQuote(value: String): String {
        val escaped = value.replace("\\", "\\\\").replace("\"", "\\\"")
        return "\"$escaped\""
    }

    private fun urlDecode(s: String): String = try {
        URLDecoder.decode(s, "UTF-8")
    } catch (_: Exception) {
        s
    }
}
