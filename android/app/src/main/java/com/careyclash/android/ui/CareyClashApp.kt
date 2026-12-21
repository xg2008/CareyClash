package com.careyclash.android.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.CloudDownload
import androidx.compose.material.icons.rounded.Dns
import androidx.compose.material.icons.rounded.Home
import androidx.compose.material.icons.rounded.PowerSettingsNew
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Rule
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.Speed
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.careyclash.android.R
import com.careyclash.android.core.ConfigBuilder
import com.careyclash.android.core.MihomoApiClient
import com.careyclash.android.core.NodeScorer
import com.careyclash.android.model.AppSettings
import com.careyclash.android.model.ConnectionState
import com.careyclash.android.model.DualChannelMode
import com.careyclash.android.model.ProxyNode
import com.careyclash.android.model.SettingsRepository
import com.careyclash.android.model.VpnUiState
import com.careyclash.android.vpn.VpnStateHolder
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
fun CareyClashApp(
    onRequestStartVpn: () -> Unit,
    onRequestStopVpn: () -> Unit,
    onRequestReloadVpn: () -> Unit
) {
    val context = LocalContext.current
    val repo = remember { SettingsRepository(context) }
    val configBuilder = remember { ConfigBuilder(context) }
    val api = remember { MihomoApiClient() }
    val scope = rememberCoroutineScope()
    val snackbarHostState = remember { SnackbarHostState() }

    var settings by remember { mutableStateOf(repo.load()) }
    val vpnState by VpnStateHolder.state.collectAsState()
    var selectedTab by remember { mutableIntStateOf(0) }
    var isSyncing by remember { mutableStateOf(false) }
    var isTestingDelay by remember { mutableStateOf(false) }

    fun updateSettings(newSettings: AppSettings, reloadIfConnected: Boolean = false) {
        settings = newSettings
        repo.save(newSettings)
        if (reloadIfConnected && vpnState.connectionState == ConnectionState.CONNECTED) {
            scope.launch(Dispatchers.IO) {
                configBuilder.rebuildFromSaved(newSettings)
                withContext(Dispatchers.Main) { onRequestReloadVpn() }
            }
        }
    }

    fun syncNow(primaryUrl: String, aiUrl: String) {
        if (isSyncing) return
        val updated = settings.copy(primarySubUrl = primaryUrl.trim(), aiSubUrl = aiUrl.trim())
        settings = updated
        repo.save(updated)
        isSyncing = true
        scope.launch {
            try {
                val result = withContext(Dispatchers.IO) {
                    configBuilder.syncSubscriptions(updated)
                }
                val saved = updated.copy(
                    primaryGroupName = result.primaryGroupName,
                    lastUpdated = result.updatedAt,
                    lastNodeCount = result.nodeCount
                )
                settings = saved
                repo.save(saved)
                VpnStateHolder.update {
                    it.copy(
                        dualChannelMode = result.mode,
                        activeDownloadGroup = result.primaryGroupName,
                        activeAiGroup = saved.aiGroupName
                    )
                }
                snackbarHostState.showSnackbar(result.summary)
                if (vpnState.connectionState == ConnectionState.CONNECTED) {
                    onRequestReloadVpn()
                }
            } catch (e: Exception) {
                snackbarHostState.showSnackbar(e.message ?: "Subscription sync failed")
            } finally {
                isSyncing = false
            }
        }
    }

    fun selectChannelNode(isAiChannel: Boolean, nodeName: String) {
        val groupName = if (isAiChannel) vpnState.activeAiGroup else vpnState.activeDownloadGroup
        scope.launch {
            val ok = withContext(Dispatchers.IO) { api.selectNode(groupName, nodeName) }
            if (ok) {
                val updated = if (isAiChannel) {
                    settings.copy(selectedAiNode = nodeName)
                } else {
                    settings.copy(selectedDownloadNode = nodeName)
                }
                settings = updated
                repo.save(updated)
                VpnStateHolder.update {
                    if (isAiChannel) it.copy(currentAiNode = nodeName)
                    else it.copy(currentDownloadNode = nodeName)
                }
            }
        }
    }

    fun testAllNodes(isAiChannel: Boolean) {
        if (isTestingDelay || vpnState.connectionState != ConnectionState.CONNECTED) return
        isTestingDelay = true
        scope.launch {
            try {
                val nodes = if (isAiChannel) vpnState.aiNodes else vpnState.downloadNodes
                val updatedList = withContext(Dispatchers.IO) {
                    nodes.map { node ->
                        async {
                            val delay = if (node.name.equals("DIRECT", true)) 1 else api.testNodeDelay(node.name)
                            node.copy(delayMs = delay)
                        }
                    }.awaitAll()
                }
                VpnStateHolder.update {
                    if (isAiChannel) it.copy(aiNodes = updatedList)
                    else it.copy(downloadNodes = updatedList)
                }
            } finally {
                isTestingDelay = false
            }
        }
    }

    CareyClashTheme(themeMode = settings.themeMode) {
        val lang = settings.language
        Scaffold(
            snackbarHost = { SnackbarHost(snackbarHostState) },
            bottomBar = {
                NavigationBar {
                    NavigationBarItem(
                        selected = selectedTab == 0,
                        onClick = { selectedTab = 0 },
                        icon = { Icon(Icons.Rounded.Home, contentDescription = null) },
                        label = { Text(Strings.t(lang, "Home", "首页")) }
                    )
                    NavigationBarItem(
                        selected = selectedTab == 1,
                        onClick = { selectedTab = 1 },
                        icon = { Icon(Icons.Rounded.Dns, contentDescription = null) },
                        label = { Text(Strings.t(lang, "Nodes", "节点")) }
                    )
                    NavigationBarItem(
                        selected = selectedTab == 2,
                        onClick = { selectedTab = 2 },
                        icon = { Icon(Icons.Rounded.Rule, contentDescription = null) },
                        label = { Text(Strings.t(lang, "Rules", "规则")) }
                    )
                    NavigationBarItem(
                        selected = selectedTab == 3,
                        onClick = { selectedTab = 3 },
                        icon = { Icon(Icons.Rounded.Settings, contentDescription = null) },
                        label = { Text(Strings.t(lang, "Settings", "设置")) }
                    )
                }
            }
        ) { innerPadding ->
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(MaterialTheme.colorScheme.background)
                    .padding(innerPadding)
            ) {
                when (selectedTab) {
                    0 -> HomeTab(
                        settings = settings,
                        vpnState = vpnState,
                        detectedMode = configBuilder.detectDualChannelMode(settings),
                        onToggleVpn = {
                            if (vpnState.connectionState == ConnectionState.CONNECTED ||
                                vpnState.connectionState == ConnectionState.CONNECTING
                            ) {
                                onRequestStopVpn()
                            } else {
                                if (settings.primarySubUrl.isBlank() && !configBuilder.rawPrimarySubFile.exists()) {
                                    selectedTab = 3
                                    scope.launch {
                                        snackbarHostState.showSnackbar(
                                            Strings.t(
                                                lang,
                                                "Please add your subscription URL in Settings first.",
                                                "请先在「设置」中添加订阅链接并同步。"
                                            )
                                        )
                                    }
                                } else {
                                    onRequestStartVpn()
                                }
                            }
                        },
                        onChangeMode = { mode ->
                            val updated = settings.copy(routingMode = mode)
                            settings = updated
                            repo.save(updated)
                            if (vpnState.connectionState == ConnectionState.CONNECTED) {
                                scope.launch(Dispatchers.IO) { api.setMode(mode) }
                            }
                        },
                        onOpenNodesTab = { selectedTab = 1 }
                    )

                    1 -> NodesTab(
                        lang = lang,
                        vpnState = vpnState,
                        isTesting = isTestingDelay,
                        onSelectNode = ::selectChannelNode,
                        onTestAll = ::testAllNodes
                    )

                    2 -> RulesTab(
                        settings = settings,
                        onUpdateSettings = { updateSettings(it, reloadIfConnected = true) }
                    )

                    3 -> SettingsTab(
                        settings = settings,
                        isSyncing = isSyncing,
                        onSyncSubscriptions = ::syncNow,
                        onUpdateSettings = { updateSettings(it, reloadIfConnected = false) },
                        onUpdateChainRelay = { updateSettings(it, reloadIfConnected = true) }
                    )
                }
            }
        }
    }
}

@Composable
private fun HomeTab(
    settings: AppSettings,
    vpnState: VpnUiState,
    detectedMode: DualChannelMode,
    onToggleVpn: () -> Unit,
    onChangeMode: (String) -> Unit,
    onOpenNodesTab: () -> Unit
) {
    val lang = settings.language
    val isConnected = vpnState.connectionState == ConnectionState.CONNECTED
    val isConnecting = vpnState.connectionState == ConnectionState.CONNECTING
    val effectiveMode = if (vpnState.dualChannelMode != DualChannelMode.NOT_CONFIGURED) {
        vpnState.dualChannelMode
    } else detectedMode

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(18.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        // Brand Header
        Row(
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.fillMaxWidth()
        ) {
            Image(
                painter = painterResource(id = R.drawable.ic_careyclash_logo),
                contentDescription = "CareyClash Logo",
                modifier = Modifier
                    .size(44.dp)
                    .clip(RoundedCornerShape(12.dp))
            )
            Spacer(modifier = Modifier.width(12.dp))
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = "CareyClash",
                    fontSize = 22.sp,
                    fontWeight = FontWeight.Bold,
                    color = MaterialTheme.colorScheme.onBackground
                )
                Text(
                    text = Strings.t(lang, "Dual-Channel Proxy Client v1.01", "双通道代理客户端 v1.01"),
                    fontSize = 12.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }

        // Main Connect Card
        Card(
            shape = RoundedCornerShape(22.dp),
            colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
            elevation = CardDefaults.cardElevation(defaultElevation = 2.dp),
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(
                modifier = Modifier.padding(20.dp),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                val badgeColor = when {
                    isConnected -> CareyEmerald
                    isConnecting -> CareyAmber
                    else -> MaterialTheme.colorScheme.onSurfaceVariant
                }
                Text(
                    text = when {
                        isConnected -> Strings.t(lang, "CONNECTED", "已连接")
                        isConnecting -> Strings.t(lang, "CONNECTING...", "连接中...")
                        else -> Strings.t(lang, "DISCONNECTED", "未连接")
                    },
                    color = badgeColor,
                    fontWeight = FontWeight.SemiBold,
                    fontSize = 13.sp
                )
                Spacer(modifier = Modifier.height(14.dp))
                Button(
                    onClick = onToggleVpn,
                    shape = CircleShape,
                    colors = ButtonDefaults.buttonColors(
                        containerColor = if (isConnected) CareyEmerald else MaterialTheme.colorScheme.primary
                    ),
                    modifier = Modifier.size(86.dp),
                    contentPadding = PaddingValues(0.dp)
                ) {
                    if (isConnecting) {
                        CircularProgressIndicator(
                            color = Color.White,
                            strokeWidth = 3.dp,
                            modifier = Modifier.size(32.dp)
                        )
                    } else {
                        Icon(
                            imageVector = Icons.Rounded.PowerSettingsNew,
                            contentDescription = null,
                            modifier = Modifier.size(38.dp)
                        )
                    }
                }
                Spacer(modifier = Modifier.height(12.dp))

                val modeBadgeText = when (effectiveMode) {
                    DualChannelMode.DUAL_SUB_CHAIN -> Strings.t(
                        lang,
                        "Dual-Subscription Chain Relay Active",
                        "双订阅独立链式双通道"
                    )
                    DualChannelMode.SINGLE_SUB_REUSE -> Strings.t(
                        lang,
                        "Single-Sub Auto-Reuse Dual-Channel (Zero Self-Loop)",
                        "单订阅自动复用双通道（防自环）"
                    )
                    DualChannelMode.NOT_CONFIGURED -> Strings.t(
                        lang,
                        "No subscription synced yet",
                        "尚未导入订阅，请前往「设置」同步"
                    )
                }
                Text(
                    text = modeBadgeText,
                    fontSize = 12.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )

                if (vpnState.errorMessage.isNotBlank()) {
                    Spacer(modifier = Modifier.height(8.dp))
                    Text(
                        text = vpnState.errorMessage,
                        fontSize = 12.sp,
                        color = CareyRose
                    )
                }
            }
        }

        // Dual-Channel Quick Cards
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            ChannelQuickCard(
                modifier = Modifier.weight(1f),
                icon = Icons.Rounded.AutoAwesome,
                accent = CareyIndigo,
                title = Strings.t(lang, "AI Channel", "AI 代理通道"),
                nodeName = vpnState.currentAiNode.ifBlank { settings.selectedAiNode.ifBlank { "-" } },
                onClick = onOpenNodesTab
            )
            ChannelQuickCard(
                modifier = Modifier.weight(1f),
                icon = Icons.Rounded.CloudDownload,
                accent = CareyBlue,
                title = Strings.t(lang, "Download", "下载代理通道"),
                nodeName = vpnState.currentDownloadNode.ifBlank { settings.selectedDownloadNode.ifBlank { "-" } },
                onClick = onOpenNodesTab
            )
        }

        // Routing Mode Selector
        Card(
            shape = RoundedCornerShape(18.dp),
            colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(modifier = Modifier.padding(16.dp)) {
                Text(
                    text = Strings.t(lang, "Routing Mode", "代理模式"),
                    fontWeight = FontWeight.SemiBold,
                    fontSize = 14.sp
                )
                Spacer(modifier = Modifier.height(8.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf(
                        "rule" to Strings.t(lang, "Rule", "规则"),
                        "global" to Strings.t(lang, "Global", "全局"),
                        "direct" to Strings.t(lang, "Direct", "直连")
                    ).forEach { (key, label) ->
                        FilterChip(
                            selected = settings.routingMode.equals(key, true),
                            onClick = { onChangeMode(key) },
                            label = { Text(label) }
                        )
                    }
                }
            }
        }

        // Live Traffic Card
        Card(
            shape = RoundedCornerShape(18.dp),
            colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
            modifier = Modifier.fillMaxWidth()
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(16.dp),
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                Column {
                    Text(
                        text = Strings.t(lang, "Upload", "上行速度"),
                        fontSize = 12.sp,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                    Text(
                        text = "${Strings.formatBytes(vpnState.traffic.upBytesPerSec)}/s",
                        fontWeight = FontWeight.Bold,
                        fontSize = 16.sp
                    )
                    Text(
                        text = "${Strings.t(lang, "Total", "累计")}: ${Strings.formatBytes(vpnState.traffic.totalUpBytes)}",
                        fontSize = 11.sp,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
                Column(horizontalAlignment = Alignment.End) {
                    Text(
                        text = Strings.t(lang, "Download", "下行速度"),
                        fontSize = 12.sp,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                    Text(
                        text = "${Strings.formatBytes(vpnState.traffic.downBytesPerSec)}/s",
                        fontWeight = FontWeight.Bold,
                        fontSize = 16.sp,
                        color = CareyBlue
                    )
                    Text(
                        text = "${Strings.t(lang, "Total", "累计")}: ${Strings.formatBytes(vpnState.traffic.totalDownBytes)}",
                        fontSize = 11.sp,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }
        }
    }
}

@Composable
private fun ChannelQuickCard(
    modifier: Modifier,
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    accent: Color,
    title: String,
    nodeName: String,
    onClick: () -> Unit
) {
    Card(
        shape = RoundedCornerShape(18.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
        modifier = modifier.clickable(onClick = onClick)
    ) {
        Column(modifier = Modifier.padding(14.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(icon, contentDescription = null, tint = accent, modifier = Modifier.size(18.dp))
                Spacer(modifier = Modifier.width(6.dp))
                Text(title, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = accent)
            }
            Spacer(modifier = Modifier.height(8.dp))
            Text(
                text = "${NodeScorer.regionFlag(nodeName)} $nodeName",
                fontSize = 14.sp,
                fontWeight = FontWeight.Medium,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis
            )
        }
    }
}

@Composable
private fun NodesTab(
    lang: String,
    vpnState: VpnUiState,
    isTesting: Boolean,
    onSelectNode: (Boolean, String) -> Unit,
    onTestAll: (Boolean) -> Unit
) {
    var viewingAi by remember { mutableStateOf(true) }
    val nodes = if (viewingAi) vpnState.aiNodes else vpnState.downloadNodes
    val current = if (viewingAi) vpnState.currentAiNode else vpnState.currentDownloadNode

    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(16.dp)
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                FilterChip(
                    selected = viewingAi,
                    onClick = { viewingAi = true },
                    label = { Text(Strings.t(lang, "AI Channel", "AI 通道")) }
                )
                FilterChip(
                    selected = !viewingAi,
                    onClick = { viewingAi = false },
                    label = { Text(Strings.t(lang, "Download", "下载通道")) }
                )
            }
            OutlinedButton(
                onClick = { onTestAll(viewingAi) },
                enabled = !isTesting && vpnState.connectionState == ConnectionState.CONNECTED
            ) {
                Icon(Icons.Rounded.Speed, contentDescription = null, modifier = Modifier.size(16.dp))
                Spacer(modifier = Modifier.width(4.dp))
                Text(if (isTesting) "..." else Strings.t(lang, "Test", "测速"))
            }
        }

        Spacer(modifier = Modifier.height(10.dp))

        if (vpnState.connectionState != ConnectionState.CONNECTED) {
            Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text(
                    text = Strings.t(
                        lang,
                        "Connect VPN on Home tab to view & lock nodes independently.",
                        "请先在「首页」开启连接，即可分别为 AI 通道与下载通道锁定节点。"
                    ),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    fontSize = 14.sp
                )
            }
        } else {
            LazyColumn(
                verticalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier.fillMaxSize()
            ) {
                items(nodes, key = { it.name }) { node ->
                    NodeRowCard(
                        node = node,
                        selected = node.name == current,
                        onClick = { onSelectNode(viewingAi, node.name) }
                    )
                }
            }
        }
    }
}

@Composable
private fun NodeRowCard(node: ProxyNode, selected: Boolean, onClick: () -> Unit) {
    Card(
        shape = RoundedCornerShape(14.dp),
        colors = CardDefaults.cardColors(
            containerColor = if (selected) MaterialTheme.colorScheme.primary.copy(alpha = 0.12f)
            else MaterialTheme.colorScheme.surface
        ),
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 14.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Text(text = NodeScorer.regionFlag(node.name), fontSize = 18.sp)
            Spacer(modifier = Modifier.width(10.dp))
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = node.name,
                    fontSize = 14.sp,
                    fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                if (node.type.isNotBlank()) {
                    Text(
                        text = node.type,
                        fontSize = 11.sp,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }
            if (node.delayMs > 0) {
                val pingColor = when {
                    node.delayMs < 160 -> CareyEmerald
                    node.delayMs < 350 -> CareyAmber
                    else -> CareyRose
                }
                Text(
                    text = "${node.delayMs} ms",
                    color = pingColor,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold
                )
                Spacer(modifier = Modifier.width(8.dp))
            } else if (node.delayMs == 0) {
                Text(text = "Timeout", color = CareyRose, fontSize = 12.sp)
                Spacer(modifier = Modifier.width(8.dp))
            }
            if (selected) {
                Icon(
                    imageVector = Icons.Rounded.CheckCircle,
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.primary,
                    modifier = Modifier.size(20.dp)
                )
            }
        }
    }
}

@Composable
private fun RulesTab(
    settings: AppSettings,
    onUpdateSettings: (AppSettings) -> Unit
) {
    val lang = settings.language
    var customRuleText by remember(settings.customRules) {
        mutableStateOf(settings.customRules.joinToString("\n"))
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Text(
            text = Strings.t(lang, "Independent Routing Modules", "独立分流模块"),
            fontSize = 18.sp,
            fontWeight = FontWeight.Bold
        )

        ModuleToggleCard(
            title = Strings.t(lang, "AI Platforms -> AI Channel", "AI 平台 → AI 代理通道"),
            subtitle = Strings.t(
                lang,
                "Claude, Gemini, ChatGPT, Cursor, Perplexity, xAI, HuggingFace",
                "Claude、Gemini、ChatGPT、Cursor、Perplexity、xAI 等走纯净 AI 通道"
            ),
            checked = settings.moduleAi,
            onCheckedChange = { onUpdateSettings(settings.copy(moduleAi = it)) }
        )

        ModuleToggleCard(
            title = Strings.t(lang, "Video & Downloads -> Download Channel", "视频与大文件 → 下载代理通道"),
            subtitle = Strings.t(
                lang,
                "YouTube, Netflix, TikTok, GitHub Assets, Docker, Steam",
                "YouTube、Netflix、TikTok、GitHub 下载、Docker 等走高速下载通道"
            ),
            checked = settings.moduleVideoDownload,
            onCheckedChange = { onUpdateSettings(settings.copy(moduleVideoDownload = it)) }
        )

        ModuleToggleCard(
            title = Strings.t(lang, "China Direct -> DIRECT", "国内直连 → DIRECT"),
            subtitle = Strings.t(
                lang,
                "Bypass proxy for .cn and major domestic services",
                "国内网站与常用 App 自动直连，不消耗代理流量"
            ),
            checked = settings.moduleCnDirect,
            onCheckedChange = { onUpdateSettings(settings.copy(moduleCnDirect = it)) }
        )

        ModuleToggleCard(
            title = Strings.t(lang, "Privacy & Telemetry Block", "广告与遥测拦截"),
            subtitle = Strings.t(
                lang,
                "Block adservice, doubleclick, Microsoft telemetry",
                "屏蔽常见追踪与遥测域名"
            ),
            checked = settings.modulePrivacyBlock,
            onCheckedChange = { onUpdateSettings(settings.copy(modulePrivacyBlock = it)) }
        )

        ModuleToggleCard(
            title = Strings.t(lang, "Block QUIC (UDP 443)", "屏蔽 QUIC (UDP 443)"),
            subtitle = Strings.t(
                lang,
                "Prevents UDP blackhole & forces stable TCP/TLS",
                "防止部分机场 UDP 黑洞，提升 AI 工具连接稳定性"
            ),
            checked = settings.blockQuic,
            onCheckedChange = { onUpdateSettings(settings.copy(blockQuic = it)) }
        )

        Card(
            shape = RoundedCornerShape(16.dp),
            colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    text = Strings.t(lang, "Custom Rules (Optional)", "自定义规则（可选）"),
                    fontWeight = FontWeight.SemiBold,
                    fontSize = 14.sp
                )
                Text(
                    text = Strings.t(
                        lang,
                        "One rule per line. Placeholders: {AI} or {PROXY}\nExample: DOMAIN-SUFFIX,example.com,{AI}",
                        "每行一条规则，支持占位符 {AI} 或 {PROXY}\n示例：DOMAIN-SUFFIX,example.com,{AI}"
                    ),
                    fontSize = 12.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                OutlinedTextField(
                    value = customRuleText,
                    onValueChange = { customRuleText = it },
                    minLines = 3,
                    maxLines = 6,
                    modifier = Modifier.fillMaxWidth()
                )
                Button(
                    onClick = {
                        val list = customRuleText.lines().map { it.trim() }.filter { it.isNotEmpty() }
                        onUpdateSettings(settings.copy(customRules = list))
                    },
                    modifier = Modifier.align(Alignment.End)
                ) {
                    Text(Strings.t(lang, "Save & Apply", "保存并应用"))
                }
            }
        }
    }
}

@Composable
private fun ModuleToggleCard(
    title: String,
    subtitle: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit
) {
    Card(
        shape = RoundedCornerShape(16.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
        modifier = Modifier.fillMaxWidth()
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(14.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Column(modifier = Modifier.weight(1f)) {
                Text(title, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
                Spacer(modifier = Modifier.height(2.dp))
                Text(subtitle, fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Spacer(modifier = Modifier.width(10.dp))
            Switch(checked = checked, onCheckedChange = onCheckedChange)
        }
    }
}

@Composable
private fun SettingsTab(
    settings: AppSettings,
    isSyncing: Boolean,
    onSyncSubscriptions: (String, String) -> Unit,
    onUpdateSettings: (AppSettings) -> Unit,
    onUpdateChainRelay: (AppSettings) -> Unit
) {
    val lang = settings.language
    var primaryUrl by remember(settings.primarySubUrl) { mutableStateOf(settings.primarySubUrl) }
    var aiUrl by remember(settings.aiSubUrl) { mutableStateOf(settings.aiSubUrl) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        Text(
            text = Strings.t(lang, "Dual-Channel Subscriptions", "双通道订阅设置"),
            fontSize = 18.sp,
            fontWeight = FontWeight.Bold
        )

        Card(
            shape = RoundedCornerShape(18.dp),
            colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedTextField(
                    value = primaryUrl,
                    onValueChange = { primaryUrl = it },
                    label = { Text(Strings.t(lang, "Download Channel Subscription (Required)", "下载代理通道订阅（必填）")) },
                    placeholder = { Text("https://... or Clash YAML / node URI") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
                OutlinedTextField(
                    value = aiUrl,
                    onValueChange = { aiUrl = it },
                    label = { Text(Strings.t(lang, "AI Channel Subscription (Optional)", "AI 代理通道订阅（可选，留空自动单订阅复用）")) },
                    placeholder = { Text(Strings.t(lang, "Leave blank for Single-Sub Auto-Reuse", "留空将自动复用主订阅节点（防自环）")) },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = Strings.t(lang, "AI Chain Relay (Dual-Sub Only)", "AI 链式代理中转（仅双订阅生效）"),
                            fontSize = 13.sp,
                            fontWeight = FontWeight.Medium
                        )
                        Text(
                            text = Strings.t(
                                lang,
                                "Automatically disabled in Single-Sub mode to prevent self-loop.",
                                "单订阅模式下自动关闭 dialer-proxy，绝不自环。"
                            ),
                            fontSize = 11.sp,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                    Switch(
                        checked = settings.enableAiChainRelay,
                        onCheckedChange = { onUpdateChainRelay(settings.copy(enableAiChainRelay = it)) }
                    )
                }

                Button(
                    onClick = { onSyncSubscriptions(primaryUrl, aiUrl) },
                    enabled = !isSyncing,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    if (isSyncing) {
                        CircularProgressIndicator(
                            color = Color.White,
                            strokeWidth = 2.dp,
                            modifier = Modifier.size(18.dp)
                        )
                    } else {
                        Icon(Icons.Rounded.Refresh, contentDescription = null, modifier = Modifier.size(18.dp))
                    }
                    Spacer(modifier = Modifier.width(8.dp))
                    Text(Strings.t(lang, "Sync Subscriptions", "同步并生成双通道配置"))
                }

                if (settings.lastUpdated.isNotBlank()) {
                    Text(
                        text = Strings.t(
                            lang,
                            "Last synced: ${settings.lastUpdated} (${settings.lastNodeCount} nodes)",
                            "上次同步：${settings.lastUpdated}（共 ${settings.lastNodeCount} 个节点）"
                        ),
                        fontSize = 12.sp,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }
        }

        // Language & Theme Card
        Card(
            shape = RoundedCornerShape(18.dp),
            colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(
                    text = Strings.t(lang, "Appearance & Language", "界面语言与主题"),
                    fontWeight = FontWeight.SemiBold,
                    fontSize = 14.sp
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    FilterChip(
                        selected = !settings.language.startsWith("zh", true),
                        onClick = { onUpdateSettings(settings.copy(language = "en")) },
                        label = { Text("English") }
                    )
                    FilterChip(
                        selected = settings.language.startsWith("zh", true),
                        onClick = { onUpdateSettings(settings.copy(language = "zh")) },
                        label = { Text("简体中文") }
                    )
                }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf(
                        "system" to Strings.t(lang, "System", "跟随系统"),
                        "light" to Strings.t(lang, "Light", "浅色"),
                        "dark" to Strings.t(lang, "Dark", "深色")
                    ).forEach { (mode, label) ->
                        FilterChip(
                            selected = settings.themeMode == mode,
                            onClick = { onUpdateSettings(settings.copy(themeMode = mode)) },
                            label = { Text(label) }
                        )
                    }
                }
            }
        }

        // About Card
        Card(
            shape = RoundedCornerShape(18.dp),
            colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text("CareyClash Android v1.01", fontWeight = FontWeight.Bold, fontSize = 14.sp)
                Text(
                    text = Strings.t(
                        lang,
                        "Open-Source MIT Edition • Mihomo Core + hev-socks5-tunnel\nGitHub: xg2008/CareyClash",
                        "开源 MIT 版本 • Mihomo 内核 + hev-socks5-tunnel\nGitHub 仓库：xg2008/CareyClash"
                    ),
                    fontSize = 12.sp,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
    }
}
