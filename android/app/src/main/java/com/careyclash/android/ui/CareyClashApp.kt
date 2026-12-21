package com.careyclash.android.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Dns
import androidx.compose.material.icons.rounded.Home
import androidx.compose.material.icons.rounded.PowerSettingsNew
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Rule
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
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
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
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
    var nodeSubTab by remember { mutableIntStateOf(0) } // 0 = AI Channel, 1 = Download Channel
    var isSyncing by remember { mutableStateOf(false) }
    var isTestingDelay by remember { mutableStateOf(false) }
    var showStatsDialog by remember { mutableStateOf(false) }
    var showModeDialog by remember { mutableStateOf(false) }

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
                val ms = withContext(Dispatchers.IO) {
                    if (nodeName.equals("DIRECT", true)) 1 else api.testNodeDelay(nodeName)
                }
                VpnStateHolder.update {
                    if (isAiChannel) it.copy(aiDelayMs = ms) else it.copy(downloadDelayMs = ms)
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
                VpnStateHolder.update { state ->
                    if (isAiChannel) {
                        val activeDelay = updatedList.firstOrNull { it.name == state.currentAiNode }?.delayMs ?: state.aiDelayMs
                        state.copy(aiNodes = updatedList, aiDelayMs = activeDelay)
                    } else {
                        val activeDelay = updatedList.firstOrNull { it.name == state.currentDownloadNode }?.delayMs ?: state.downloadDelayMs
                        state.copy(downloadNodes = updatedList, downloadDelayMs = activeDelay)
                    }
                }
            } finally {
                isTestingDelay = false
            }
        }
    }

    CareyClashTheme(themeMode = settings.themeMode) { isDark ->
        val lang = settings.language
        val bg = if (isDark) CareyBgDark else CareyBgLight

        Scaffold(
            containerColor = bg,
            snackbarHost = { SnackbarHost(snackbarHostState) },
            bottomBar = {
                WindowsStyleBottomBar(
                    selectedTab = selectedTab,
                    lang = lang,
                    isDark = isDark,
                    onSelect = { selectedTab = it }
                )
            }
        ) { innerPadding ->
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(bg)
                    .padding(innerPadding)
            ) {
                // Subtle top radial aura glow matching Windows MainWindow.cs topGlow
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(320.dp)
                        .background(
                            Brush.radialGradient(
                                colors = listOf(
                                    Color(0x2E818CF8),
                                    Color(0x1A38BDF8),
                                    Color.Transparent
                                ),
                                center = Offset(540f, 120f),
                                radius = 780f
                            )
                        )
                )

                when (selectedTab) {
                    0 -> WindowsStyleHomeTab(
                        settings = settings,
                        vpnState = vpnState,
                        detectedMode = configBuilder.detectDualChannelMode(settings),
                        isDark = isDark,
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
                                                "请先在「设置」中粘贴订阅链接并同步。"
                                            )
                                        )
                                    }
                                } else {
                                    onRequestStartVpn()
                                }
                            }
                        },
                        onSwapAi = {
                            nodeSubTab = 0
                            selectedTab = 1
                        },
                        onSwapDownload = {
                            nodeSubTab = 1
                            selectedTab = 1
                        },
                        onOpenStats = { showStatsDialog = true },
                        onOpenRules = { selectedTab = 2 },
                        onOpenMode = { showModeDialog = true }
                    )

                    1 -> WindowsStyleNodesTab(
                        lang = lang,
                        isDark = isDark,
                        vpnState = vpnState,
                        subTab = nodeSubTab,
                        onSwitchSubTab = { nodeSubTab = it },
                        isTesting = isTestingDelay,
                        onSelectNode = ::selectChannelNode,
                        onTestAll = ::testAllNodes
                    )

                    2 -> WindowsStyleRulesTab(
                        settings = settings,
                        isDark = isDark,
                        onUpdateSettings = { updateSettings(it, reloadIfConnected = true) }
                    )

                    3 -> WindowsStyleSettingsTab(
                        settings = settings,
                        vpnState = vpnState,
                        isDark = isDark,
                        isSyncing = isSyncing,
                        onSyncSubscriptions = ::syncNow,
                        onUpdateSettings = { updateSettings(it, reloadIfConnected = false) },
                        onUpdateChainRelay = { updateSettings(it, reloadIfConnected = true) }
                    )
                }
            }
        }

        if (showStatsDialog) {
            val total = vpnState.traffic.totalUpBytes + vpnState.traffic.totalDownBytes
            AlertDialog(
                onDismissRequest = { showStatsDialog = false },
                title = { Text(Strings.t(lang, "Session Traffic Stats", "本次会话流量统计"), fontWeight = FontWeight.Bold) },
                text = {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text("${Strings.t(lang, "Total Proxy Traffic", "累计代理流量")}：${Strings.formatBytes(total)}")
                        Text("${Strings.t(lang, "Upload", "上行")}：${Strings.formatBytes(vpnState.traffic.upBytesPerSec)}/s  (${Strings.formatBytes(vpnState.traffic.totalUpBytes)})")
                        Text("${Strings.t(lang, "Download", "下行")}：${Strings.formatBytes(vpnState.traffic.downBytesPerSec)}/s  (${Strings.formatBytes(vpnState.traffic.totalDownBytes)})")
                        if (vpnState.coreVersion.isNotBlank()) {
                            Text("Mihomo Core：${vpnState.coreVersion}", fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                },
                confirmButton = {
                    TextButton(onClick = { showStatsDialog = false }) {
                        Text(Strings.t(lang, "Close", "关闭"))
                    }
                }
            )
        }

        if (showModeDialog) {
            AlertDialog(
                onDismissRequest = { showModeDialog = false },
                title = { Text(Strings.t(lang, "Proxy Mode", "代理模式切换"), fontWeight = FontWeight.Bold) },
                text = {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        listOf(
                            Triple("rule", Strings.t(lang, "Rule (Recommended)", "规则分流（推荐）"), Strings.t(lang, "AI -> AI Channel, Video/Downloads -> Download Channel, CN -> Direct", "AI 走 AI 通道，视频/下载走下载通道，国内自动直连")),
                            Triple("global", Strings.t(lang, "Global", "全局代理"), Strings.t(lang, "All traffic routes through proxy", "所有流量均走代理")),
                            Triple("direct", Strings.t(lang, "Direct", "全局直连"), Strings.t(lang, "Bypass proxy for all traffic", "全部流量直连"))
                        ).forEach { (key, title, desc) ->
                            val selected = settings.routingMode.equals(key, true)
                            Surface(
                                shape = RoundedCornerShape(14.dp),
                                color = if (selected) CareyIosBlue.copy(alpha = 0.12f) else MaterialTheme.colorScheme.surfaceVariant,
                                border = if (selected) BorderStroke(1.dp, CareyIosBlue) else null,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable {
                                        val updated = settings.copy(routingMode = key)
                                        settings = updated
                                        repo.save(updated)
                                        if (vpnState.connectionState == ConnectionState.CONNECTED) {
                                            scope.launch(Dispatchers.IO) { api.setMode(key) }
                                        }
                                        showModeDialog = false
                                    }
                            ) {
                                Column(modifier = Modifier.padding(12.dp)) {
                                    Text(title, fontWeight = FontWeight.Bold, fontSize = 14.sp, color = if (selected) CareyIosBlue else MaterialTheme.colorScheme.onSurface)
                                    Text(desc, fontSize = 11.5.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                            }
                        }
                    }
                },
                confirmButton = {
                    TextButton(onClick = { showModeDialog = false }) {
                        Text(Strings.t(lang, "Cancel", "取消"))
                    }
                }
            )
        }
    }
}

@Composable
private fun WindowsStyleBottomBar(
    selectedTab: Int,
    lang: String,
    isDark: Boolean,
    onSelect: (Int) -> Unit
) {
    val barBg = if (isDark) CareyCardDark else CareyCardLight
    val divider = if (isDark) CareyDividerDark else CareyDividerLight
    val inactive = if (isDark) CareyTextSubDark else CareyTextSubLight

    val items = listOf(
        Triple(0, Icons.Rounded.Home, Strings.t(lang, "Home", "首页")),
        Triple(1, Icons.Rounded.Dns, Strings.t(lang, "Nodes", "节点")),
        Triple(2, Icons.Rounded.Rule, Strings.t(lang, "Rules", "规则")),
        Triple(3, Icons.Rounded.Settings, Strings.t(lang, "Settings", "设置"))
    )

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(barBg)
            .navigationBarsPadding()
    ) {
        HorizontalDivider(thickness = 0.8.dp, color = divider)
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(60.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            items.forEach { (idx, icon, label) ->
                val active = selectedTab == idx
                val tint = if (active) CareyIosBlue else inactive
                Column(
                    modifier = Modifier
                        .weight(1f)
                        .clickable { onSelect(idx) }
                        .padding(vertical = 6.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.Center
                ) {
                    Icon(
                        imageVector = icon,
                        contentDescription = label,
                        tint = tint,
                        modifier = Modifier.size(22.dp)
                    )
                    Spacer(modifier = Modifier.height(2.dp))
                    Text(
                        text = label,
                        fontSize = 11.sp,
                        fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                        color = tint
                    )
                }
            }
        }
    }
}

@Composable
private fun WindowsStyleHomeTab(
    settings: AppSettings,
    vpnState: VpnUiState,
    detectedMode: DualChannelMode,
    isDark: Boolean,
    onToggleVpn: () -> Unit,
    onSwapAi: () -> Unit,
    onSwapDownload: () -> Unit,
    onOpenStats: () -> Unit,
    onOpenRules: () -> Unit,
    onOpenMode: () -> Unit
) {
    val lang = settings.language
    val isConnected = vpnState.connectionState == ConnectionState.CONNECTED
    val isConnecting = vpnState.connectionState == ConnectionState.CONNECTING
    val textPrimary = if (isDark) CareyTextPrimaryDark else CareyTextPrimaryLight
    val textSub = if (isDark) CareyTextSubDark else CareyTextSubLight
    val aiAccent = if (isDark) CareyAiIndigoDark else CareyAiIndigoLight
    val dlAccent = if (isDark) CareyDlTealDark else CareyDlTealLight

    val effectiveMode = if (vpnState.dualChannelMode != DualChannelMode.NOT_CONFIGURED) {
        vpnState.dualChannelMode
    } else detectedMode

    val modeTag = when (effectiveMode) {
        DualChannelMode.DUAL_SUB_CHAIN -> Strings.t(lang, "Dual-Sub Chain", "双订阅独立链式")
        DualChannelMode.SINGLE_SUB_REUSE -> Strings.t(lang, "Single-Sub Reuse", "单订阅自动复用")
        DualChannelMode.NOT_CONFIGURED -> Strings.t(lang, "Not Configured", "未导入订阅")
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 18.dp, vertical = 10.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        // Top Brand Row matching Windows Header + CareyClash Title
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Image(
                painter = painterResource(id = R.drawable.ic_careyclash_logo),
                contentDescription = "CareyClash",
                modifier = Modifier
                    .size(34.dp)
                    .clip(RoundedCornerShape(9.dp))
            )
            Spacer(modifier = Modifier.width(10.dp))
            Text(
                text = "CareyClash",
                fontSize = 25.sp,
                fontWeight = FontWeight.Bold,
                color = textPrimary,
                modifier = Modifier.weight(1f)
            )
            Surface(
                shape = RoundedCornerShape(10.dp),
                color = if (isDark) Color(0x22FFFFFF) else Color(0x100F172A)
            ) {
                Text(
                    text = modeTag,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.Medium,
                    color = textSub,
                    modifier = Modifier.padding(horizontal = 9.dp, vertical = 4.dp)
                )
            }
        }

        Spacer(modifier = Modifier.height(14.dp))

        // 1:1 Windows Hero Power Orb (136dp radial halo + 100dp glossy sphere)
        val haloColor = when {
            isConnected -> CareyEmerald
            isConnecting -> CareyAmber
            else -> Color(0xFF94A3B8)
        }
        val sphereGradient = when {
            isConnected -> Brush.linearGradient(listOf(Color(0xFF34D399), Color(0xFF059669)))
            isConnecting -> Brush.linearGradient(listOf(Color(0xFFFBBF24), Color(0xFFD97706)))
            isDark -> Brush.linearGradient(listOf(Color(0xFF32323D), Color(0xFF23232B)))
            else -> Brush.linearGradient(listOf(Color(0xFFFFFFFF), Color(0xFFEAF0F9)))
        }
        val orbForeground = if (isConnected || isConnecting) Color.White else textSub

        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .size(136.dp)
                .clickable(onClick = onToggleVpn)
        ) {
            // Outer soft halo
            Box(
                modifier = Modifier
                    .size(136.dp)
                    .clip(CircleShape)
                    .background(
                        Brush.radialGradient(
                            colors = listOf(
                                haloColor.copy(alpha = if (isConnected || isConnecting) 0.34f else 0.16f),
                                Color.Transparent
                            )
                        )
                    )
            )
            // Inner glossy sphere
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .size(100.dp)
                    .shadow(elevation = 14.dp, shape = CircleShape, ambientColor = haloColor, spotColor = haloColor)
                    .clip(CircleShape)
                    .background(sphereGradient)
                    .border(
                        width = 1.5.dp,
                        color = if (isDark) Color(0x44FFFFFF) else Color(0xCCFFFFFF),
                        shape = CircleShape
                    )
            ) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    if (isConnecting) {
                        CircularProgressIndicator(
                            color = Color.White,
                            strokeWidth = 2.5.dp,
                            modifier = Modifier.size(24.dp)
                        )
                    } else {
                        Icon(
                            imageVector = Icons.Rounded.PowerSettingsNew,
                            contentDescription = null,
                            tint = orbForeground,
                            modifier = Modifier.size(28.dp)
                        )
                    }
                    Spacer(modifier = Modifier.height(4.dp))
                    Text(
                        text = when {
                            isConnected -> Strings.t(lang, "Connected", "已连接")
                            isConnecting -> Strings.t(lang, "Connecting", "连接中...")
                            else -> Strings.t(lang, "Disconnected", "未连接")
                        },
                        fontSize = 12.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = orbForeground
                    )
                }
            }
        }

        // Hero status line
        Text(
            text = when {
                isConnected -> vpnState.currentAiNode.ifBlank { Strings.t(lang, "Dual-Channel Active", "双通道已稳连") }
                isConnecting -> Strings.t(lang, "Starting Mihomo core...", "正在启动 Mihomo 内核...")
                else -> Strings.t(lang, "Tap to Connect", "点击按钮一键稳连")
            },
            fontSize = 15.sp,
            fontWeight = FontWeight.Bold,
            color = textPrimary,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(top = 4.dp, bottom = 6.dp)
        )

        if (vpnState.errorMessage.isNotBlank()) {
            Surface(
                shape = RoundedCornerShape(12.dp),
                color = CareyRose.copy(alpha = 0.12f),
                border = BorderStroke(1.dp, CareyRose.copy(alpha = 0.35f)),
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(bottom = 8.dp)
            ) {
                Text(
                    text = vpnState.errorMessage,
                    fontSize = 11.5.sp,
                    color = CareyRose,
                    modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp)
                )
            }
        }

        Spacer(modifier = Modifier.height(4.dp))

        // 1:1 Windows Expanded Channel Card #1: AI 节点
        val aiNodeText = vpnState.currentAiNode.ifBlank {
            settings.selectedAiNode.ifBlank { Strings.t(lang, "Disconnected", "未连接") }
        }
        val aiDelayStr = when {
            vpnState.aiDelayMs > 0 -> "${vpnState.aiDelayMs} ms"
            vpnState.aiDelayMs == 0 -> Strings.t(lang, "Timeout", "超时")
            else -> Strings.t(lang, "Delay --", "延迟 --")
        }
        WindowsExpandedChannelCard(
            roleLabel = Strings.t(lang, "AI Node", "AI节点"),
            subBadge = Strings.t(lang, "AI Proxy Channel", "AI代理通道"),
            accent = aiAccent,
            nodeText = aiNodeText,
            middleText = if (effectiveMode == DualChannelMode.DUAL_SUB_CHAIN) {
                Strings.t(lang, "Chain Relay", "独立链式落地")
            } else {
                Strings.t(lang, "Auto-Reuse", "单订阅防自环")
            },
            delayText = aiDelayStr,
            delayMs = vpnState.aiDelayMs,
            swapLabel = Strings.t(lang, "Swap", "更换"),
            isDark = isDark,
            onSwap = onSwapAi
        )

        Spacer(modifier = Modifier.height(8.dp))

        // 1:1 Windows Expanded Channel Card #2: 下载节点
        val dlNodeText = vpnState.currentDownloadNode.ifBlank {
            settings.selectedDownloadNode.ifBlank { Strings.t(lang, "Disconnected", "未连接") }
        }
        val dlDelayStr = when {
            vpnState.downloadDelayMs > 0 -> "${vpnState.downloadDelayMs} ms"
            vpnState.downloadDelayMs == 0 -> Strings.t(lang, "Timeout", "超时")
            else -> Strings.t(lang, "Delay --", "延迟 --")
        }
        WindowsExpandedChannelCard(
            roleLabel = Strings.t(lang, "DL Node", "下载节点"),
            subBadge = Strings.t(lang, "Download Channel", "下载代理通道"),
            accent = dlAccent,
            nodeText = dlNodeText,
            middleText = "↓ ${Strings.formatBytes(vpnState.traffic.downBytesPerSec)}/s  ↑ ${Strings.formatBytes(vpnState.traffic.upBytesPerSec)}/s",
            delayText = dlDelayStr,
            delayMs = vpnState.downloadDelayMs,
            swapLabel = Strings.t(lang, "Swap", "更换"),
            isDark = isDark,
            onSwap = onSwapDownload
        )

        Spacer(modifier = Modifier.height(10.dp))

        // 1:1 Windows 3-Node Connection Pipeline Bar: 应用 ──→ 核心 ──→ 代理
        WindowsPipelineBar(
            lang = lang,
            isDark = isDark,
            isConnected = isConnected,
            isConnecting = isConnecting
        )

        Spacer(modifier = Modifier.height(12.dp))

        // 1:1 Windows Bottom 3-Card Bento Row: 统计 / 规则 / 代理
        val totalSessionBytes = vpnState.traffic.totalUpBytes + vpnState.traffic.totalDownBytes
        val modeLabel = when (settings.routingMode.lowercase()) {
            "global" -> Strings.t(lang, "Global", "全局")
            "direct" -> Strings.t(lang, "Direct", "直连")
            else -> Strings.t(lang, "Rule", "规则")
        }
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            WindowsHomeActionCard(
                modifier = Modifier.weight(1f),
                emoji = "📊",
                accent = CareyIosBlue,
                title = Strings.t(lang, "Stats", "统计"),
                value = Strings.formatBytes(totalSessionBytes),
                valueColor = textSub,
                isDark = isDark,
                onClick = onOpenStats
            )
            WindowsHomeActionCard(
                modifier = Modifier.weight(1f),
                emoji = "📋",
                accent = Color(0xFF6366F1),
                title = Strings.t(lang, "Rules", "规则"),
                value = Strings.t(lang, "Visual Split", "可视化分流"),
                valueColor = textSub,
                isDark = isDark,
                onClick = onOpenRules
            )
            WindowsHomeActionCard(
                modifier = Modifier.weight(1f),
                emoji = "⚡",
                accent = CareyEmerald,
                title = Strings.t(lang, "Proxy", "代理"),
                value = modeLabel,
                valueColor = if (isDark) CareyEmerald else CareyDlTealLight,
                isDark = isDark,
                onClick = onOpenMode
            )
        }

        Spacer(modifier = Modifier.height(12.dp))
    }
}

@Composable
private fun WindowsExpandedChannelCard(
    roleLabel: String,
    subBadge: String,
    accent: Color,
    nodeText: String,
    middleText: String,
    delayText: String,
    delayMs: Int,
    swapLabel: String,
    isDark: Boolean,
    onSwap: () -> Unit
) {
    val cardBg = if (isDark) CareyCardDark else CareyCardLight
    val textPrimary = if (isDark) CareyTextPrimaryDark else CareyTextPrimaryLight
    val textSub = if (isDark) CareyTextSubDark else CareyTextSubLight
    val pillBg = if (isDark) Color(0x1EFFFFFF) else CareyPillBgLight

    Surface(
        shape = RoundedCornerShape(16.dp),
        color = cardBg,
        shadowElevation = 2.dp,
        border = BorderStroke(1.dp, accent.copy(alpha = if (isDark) 0.24f else 0.14f)),
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onSwap)
    ) {
        Column(modifier = Modifier.padding(horizontal = 13.dp, vertical = 10.dp)) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.fillMaxWidth()
            ) {
                Surface(
                    shape = RoundedCornerShape(7.dp),
                    color = accent.copy(alpha = if (isDark) 0.20f else 0.10f)
                ) {
                    Text(
                        text = roleLabel,
                        fontSize = 11.sp,
                        fontWeight = FontWeight.Bold,
                        color = accent,
                        modifier = Modifier.padding(horizontal = 7.dp, vertical = 2.dp)
                    )
                }
                Spacer(modifier = Modifier.width(8.dp))
                Text(
                    text = nodeText,
                    fontSize = 13.sp,
                    fontWeight = FontWeight.Bold,
                    color = textPrimary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f)
                )
                Spacer(modifier = Modifier.width(8.dp))
                Surface(
                    shape = RoundedCornerShape(9.dp),
                    color = accent.copy(alpha = if (isDark) 0.20f else 0.10f),
                    modifier = Modifier.clickable(onClick = onSwap)
                ) {
                    Text(
                        text = swapLabel,
                        fontSize = 11.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = accent,
                        modifier = Modifier.padding(horizontal = 9.dp, vertical = 3.dp)
                    )
                }
            }

            Spacer(modifier = Modifier.height(7.dp))

            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier.fillMaxWidth()
            ) {
                Surface(
                    shape = RoundedCornerShape(6.dp),
                    color = pillBg
                ) {
                    Text(
                        text = "订阅·$subBadge",
                        fontSize = 10.sp,
                        color = textSub,
                        modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp)
                    )
                }
                Spacer(modifier = Modifier.width(8.dp))
                Text(
                    text = middleText,
                    fontSize = 11.sp,
                    color = textSub,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f)
                )
                Spacer(modifier = Modifier.width(6.dp))
                val delayColor = when {
                    delayMs in 1..159 -> CareyEmerald
                    delayMs in 160..349 -> CareyAmber
                    delayMs == 0 || delayMs >= 350 -> CareyRose
                    else -> textSub
                }
                Surface(
                    shape = RoundedCornerShape(6.dp),
                    color = pillBg
                ) {
                    Text(
                        text = delayText,
                        fontSize = 10.5.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = delayColor,
                        modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp)
                    )
                }
            }
        }
    }
}

@Composable
private fun WindowsPipelineBar(
    lang: String,
    isDark: Boolean,
    isConnected: Boolean,
    isConnecting: Boolean
) {
    val cardBg = if (isDark) CareyCardDark else CareyCardLight
    val textPrimary = if (isDark) CareyTextPrimaryDark else CareyTextPrimaryLight
    val textSub = if (isDark) CareyTextSubDark else CareyTextSubLight
    val linkColor = when {
        isConnected -> CareyEmerald
        isConnecting -> CareyAmber
        else -> textSub.copy(alpha = 0.45f)
    }

    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.Center
    ) {
        PipelinePill("📱", Strings.t(lang, "App", "应用"), cardBg, textPrimary, Modifier.weight(1f))
        Text(
            text = if (isConnected) " ──→ " else " ── ",
            fontSize = 12.sp,
            fontWeight = FontWeight.Bold,
            color = linkColor
        )
        PipelinePill("⚙️", Strings.t(lang, "Core", "核心"), cardBg, textPrimary, Modifier.weight(1f))
        Text(
            text = if (isConnected) " ──→ " else " ── ",
            fontSize = 12.sp,
            fontWeight = FontWeight.Bold,
            color = linkColor
        )
        PipelinePill("🌐", Strings.t(lang, "Proxy", "代理"), cardBg, textPrimary, Modifier.weight(1f))
    }
}

@Composable
private fun PipelinePill(
    emoji: String,
    label: String,
    cardBg: Color,
    textColor: Color,
    modifier: Modifier
) {
    Surface(
        shape = RoundedCornerShape(12.dp),
        color = cardBg,
        shadowElevation = 1.dp,
        modifier = modifier
    ) {
        Row(
            modifier = Modifier.padding(vertical = 7.dp, horizontal = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.Center
        ) {
            Text(text = emoji, fontSize = 12.sp)
            Spacer(modifier = Modifier.width(4.dp))
            Text(text = label, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = textColor)
        }
    }
}

@Composable
private fun WindowsHomeActionCard(
    modifier: Modifier,
    emoji: String,
    accent: Color,
    title: String,
    value: String,
    valueColor: Color,
    isDark: Boolean,
    onClick: () -> Unit
) {
    val cardBg = if (isDark) CareyCardDark else CareyCardLight
    val textPrimary = if (isDark) CareyTextPrimaryDark else CareyTextPrimaryLight

    Surface(
        shape = RoundedCornerShape(18.dp),
        color = cardBg,
        shadowElevation = 2.dp,
        modifier = modifier
            .height(112.dp)
            .clickable(onClick = onClick)
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(horizontal = 8.dp, vertical = 12.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center
        ) {
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .size(38.dp)
                    .clip(CircleShape)
                    .background(accent.copy(alpha = if (isDark) 0.22f else 0.12f))
            ) {
                Text(text = emoji, fontSize = 17.sp)
            }
            Spacer(modifier = Modifier.height(7.dp))
            Text(
                text = title,
                fontSize = 13.5.sp,
                fontWeight = FontWeight.Bold,
                color = textPrimary
            )
            Spacer(modifier = Modifier.height(2.dp))
            Text(
                text = value,
                fontSize = 11.sp,
                fontWeight = FontWeight.SemiBold,
                color = valueColor,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
    }
}

@Composable
private fun WindowsStyleNodesTab(
    lang: String,
    isDark: Boolean,
    vpnState: VpnUiState,
    subTab: Int,
    onSwitchSubTab: (Int) -> Unit,
    isTesting: Boolean,
    onSelectNode: (Boolean, String) -> Unit,
    onTestAll: (Boolean) -> Unit
) {
    val textPrimary = if (isDark) CareyTextPrimaryDark else CareyTextPrimaryLight
    val textSub = if (isDark) CareyTextSubDark else CareyTextSubLight
    val cardBg = if (isDark) CareyCardDark else CareyCardLight
    val segTrackBg = if (isDark) CareySegTrackDark else CareySegTrackLight

    val viewingAi = subTab == 0
    val nodes = if (viewingAi) vpnState.aiNodes else vpnState.downloadNodes
    val current = if (viewingAi) vpnState.currentAiNode else vpnState.currentDownloadNode

    Column(
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding()
            .padding(horizontal = 18.dp, vertical = 10.dp)
    ) {
        // Header row: 节点 + [全部测速]
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Text(
                text = Strings.t(lang, "Nodes", "节点"),
                fontSize = 24.sp,
                fontWeight = FontWeight.Bold,
                color = textPrimary,
                modifier = Modifier.weight(1f)
            )
            Surface(
                shape = RoundedCornerShape(13.dp),
                color = if (vpnState.connectionState == ConnectionState.CONNECTED && !isTesting) CareyIosBlue else CareyIosBlue.copy(alpha = 0.45f),
                modifier = Modifier.clickable(enabled = !isTesting && vpnState.connectionState == ConnectionState.CONNECTED) {
                    onTestAll(viewingAi)
                }
            ) {
                Text(
                    text = if (isTesting) Strings.t(lang, "Testing...", "测速中...") else Strings.t(lang, "Test All", "全部测速"),
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = Color.White,
                    modifier = Modifier.padding(horizontal = 13.dp, vertical = 6.dp)
                )
            }
        }

        Spacer(modifier = Modifier.height(12.dp))

        // 1:1 Windows iOS Segmented Tab Bar: AI代理通道 | 下载代理通道
        Surface(
            shape = RoundedCornerShape(14.dp),
            color = segTrackBg,
            modifier = Modifier.fillMaxWidth()
        ) {
            Row(modifier = Modifier.padding(3.dp)) {
                SegmentedPill(
                    label = Strings.t(lang, "AI Proxy Channel", "AI代理通道"),
                    selected = viewingAi,
                    cardBg = cardBg,
                    textSub = textSub,
                    modifier = Modifier.weight(1f),
                    onClick = { onSwitchSubTab(0) }
                )
                SegmentedPill(
                    label = Strings.t(lang, "Download Channel", "下载代理通道"),
                    selected = !viewingAi,
                    cardBg = cardBg,
                    textSub = textSub,
                    modifier = Modifier.weight(1f),
                    onClick = { onSwitchSubTab(1) }
                )
            }
        }

        Spacer(modifier = Modifier.height(12.dp))

        if (vpnState.connectionState != ConnectionState.CONNECTED) {
            Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text(
                    text = Strings.t(
                        lang,
                        "Connect on Home tab to view & lock nodes independently.",
                        "请先在「首页」点击连接球启动核心，即可分别为 AI 通道与下载通道锁节点。"
                    ),
                    color = textSub,
                    fontSize = 13.5.sp,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.padding(horizontal = 24.dp)
                )
            }
        } else {
            LazyColumn(
                verticalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier.fillMaxSize()
            ) {
                items(nodes, key = { it.name }) { node ->
                    WindowsNodeRow(
                        node = node,
                        selected = node.name == current,
                        isDark = isDark,
                        onClick = { onSelectNode(viewingAi, node.name) }
                    )
                }
            }
        }
    }
}

@Composable
private fun SegmentedPill(
    label: String,
    selected: Boolean,
    cardBg: Color,
    textSub: Color,
    modifier: Modifier,
    onClick: () -> Unit
) {
    Surface(
        shape = RoundedCornerShape(11.dp),
        color = if (selected) cardBg else Color.Transparent,
        shadowElevation = if (selected) 2.dp else 0.dp,
        modifier = modifier.clickable(onClick = onClick)
    ) {
        Text(
            text = label,
            fontSize = 12.5.sp,
            fontWeight = if (selected) FontWeight.Bold else FontWeight.SemiBold,
            color = if (selected) CareyIosBlue else textSub,
            textAlign = TextAlign.Center,
            modifier = Modifier.padding(vertical = 8.dp)
        )
    }
}

@Composable
private fun WindowsNodeRow(
    node: ProxyNode,
    selected: Boolean,
    isDark: Boolean,
    onClick: () -> Unit
) {
    val cardBg = if (isDark) CareyCardDark else CareyCardLight
    val textPrimary = if (isDark) CareyTextPrimaryDark else CareyTextPrimaryLight
    val textSub = if (isDark) CareyTextSubDark else CareyTextSubLight

    Surface(
        shape = RoundedCornerShape(15.dp),
        color = if (selected) CareyIosBlue.copy(alpha = if (isDark) 0.18f else 0.08f) else cardBg,
        border = if (selected) BorderStroke(1.dp, CareyIosBlue.copy(alpha = 0.55f)) else null,
        shadowElevation = if (selected) 0.dp else 1.dp,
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
                    fontSize = 13.5.sp,
                    fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
                    color = textPrimary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                if (node.type.isNotBlank()) {
                    Text(text = node.type, fontSize = 11.sp, color = textSub)
                }
            }
            if (node.delayMs > 0) {
                val pingColor = when {
                    node.delayMs < 160 -> CareyEmerald
                    node.delayMs < 350 -> CareyAmber
                    else -> CareyRose
                }
                Surface(
                    shape = RoundedCornerShape(7.dp),
                    color = pingColor.copy(alpha = 0.12f)
                ) {
                    Text(
                        text = "${node.delayMs} ms",
                        color = pingColor,
                        fontSize = 11.5.sp,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.padding(horizontal = 7.dp, vertical = 2.dp)
                    )
                }
                Spacer(modifier = Modifier.width(8.dp))
            } else if (node.delayMs == 0) {
                Text(text = "Timeout", color = CareyRose, fontSize = 11.5.sp)
                Spacer(modifier = Modifier.width(8.dp))
            }
            if (selected) {
                Icon(
                    imageVector = Icons.Rounded.CheckCircle,
                    contentDescription = null,
                    tint = CareyIosBlue,
                    modifier = Modifier.size(19.dp)
                )
            }
        }
    }
}

@Composable
private fun WindowsStyleRulesTab(
    settings: AppSettings,
    isDark: Boolean,
    onUpdateSettings: (AppSettings) -> Unit
) {
    val lang = settings.language
    val textPrimary = if (isDark) CareyTextPrimaryDark else CareyTextPrimaryLight
    val textSub = if (isDark) CareyTextSubDark else CareyTextSubLight
    val cardBg = if (isDark) CareyCardDark else CareyCardLight
    var customRuleText by remember(settings.customRules) {
        mutableStateOf(settings.customRules.joinToString("\n"))
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 18.dp, vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        Text(
            text = Strings.t(lang, "Routing Rules", "分流规则"),
            fontSize = 24.sp,
            fontWeight = FontWeight.Bold,
            color = textPrimary
        )

        AppleToggleCard(
            title = Strings.t(lang, "AI Platforms -> AI Channel", "AI 平台 → AI 代理通道"),
            subtitle = Strings.t(lang, "Claude, Gemini, ChatGPT, Cursor, Perplexity, xAI", "Claude、Gemini、ChatGPT、Cursor、xAI 等走纯净 AI 通道"),
            checked = settings.moduleAi,
            isDark = isDark,
            onCheckedChange = { onUpdateSettings(settings.copy(moduleAi = it)) }
        )

        AppleToggleCard(
            title = Strings.t(lang, "Video & Downloads -> Download Channel", "视频与大文件 → 下载代理通道"),
            subtitle = Strings.t(lang, "YouTube, Netflix, TikTok, GitHub Assets, Docker, Steam", "YouTube、Netflix、TikTok、GitHub 下载、Docker 等走高速下载通道"),
            checked = settings.moduleVideoDownload,
            isDark = isDark,
            onCheckedChange = { onUpdateSettings(settings.copy(moduleVideoDownload = it)) }
        )

        AppleToggleCard(
            title = Strings.t(lang, "China Direct -> DIRECT", "国内直连 → DIRECT"),
            subtitle = Strings.t(lang, "Bypass proxy for .cn and major domestic apps", "国内网站与常用 App 自动直连"),
            checked = settings.moduleCnDirect,
            isDark = isDark,
            onCheckedChange = { onUpdateSettings(settings.copy(moduleCnDirect = it)) }
        )

        AppleToggleCard(
            title = Strings.t(lang, "Privacy & Telemetry Block", "广告与遥测拦截"),
            subtitle = Strings.t(lang, "Block adservice, doubleclick, Microsoft telemetry", "屏蔽常见广告追踪与遥测域名"),
            checked = settings.modulePrivacyBlock,
            isDark = isDark,
            onCheckedChange = { onUpdateSettings(settings.copy(modulePrivacyBlock = it)) }
        )

        AppleToggleCard(
            title = Strings.t(lang, "Block QUIC (UDP 443)", "屏蔽 QUIC (UDP 443)"),
            subtitle = Strings.t(lang, "Prevents UDP blackhole & forces stable TCP/TLS", "防止机场 UDP 黑洞，提升 AI 连接稳定性"),
            checked = settings.blockQuic,
            isDark = isDark,
            onCheckedChange = { onUpdateSettings(settings.copy(blockQuic = it)) }
        )

        Surface(
            shape = RoundedCornerShape(16.dp),
            color = cardBg,
            shadowElevation = 1.dp,
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    text = Strings.t(lang, "Custom Rules (Optional)", "自定义规则（可选）"),
                    fontWeight = FontWeight.Bold,
                    fontSize = 14.sp,
                    color = textPrimary
                )
                Text(
                    text = Strings.t(
                        lang,
                        "One per line. Placeholders: {AI} or {PROXY}\nExample: DOMAIN-SUFFIX,example.com,{AI}",
                        "每行一条规则，支持 {AI} 或 {PROXY}\n示例：DOMAIN-SUFFIX,example.com,{AI}"
                    ),
                    fontSize = 11.5.sp,
                    color = textSub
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
                    shape = RoundedCornerShape(12.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = CareyIosBlue),
                    modifier = Modifier.align(Alignment.End)
                ) {
                    Text(Strings.t(lang, "Save & Apply", "保存并应用"))
                }
            }
        }
    }
}

@Composable
private fun AppleToggleCard(
    title: String,
    subtitle: String,
    checked: Boolean,
    isDark: Boolean,
    onCheckedChange: (Boolean) -> Unit
) {
    val cardBg = if (isDark) CareyCardDark else CareyCardLight
    val textPrimary = if (isDark) CareyTextPrimaryDark else CareyTextPrimaryLight
    val textSub = if (isDark) CareyTextSubDark else CareyTextSubLight

    Surface(
        shape = RoundedCornerShape(16.dp),
        color = cardBg,
        shadowElevation = 1.dp,
        modifier = Modifier.fillMaxWidth()
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 14.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Column(modifier = Modifier.weight(1f)) {
                Text(title, fontWeight = FontWeight.SemiBold, fontSize = 13.5.sp, color = textPrimary)
                Spacer(modifier = Modifier.height(2.dp))
                Text(subtitle, fontSize = 11.5.sp, color = textSub)
            }
            Spacer(modifier = Modifier.width(10.dp))
            Switch(
                checked = checked,
                onCheckedChange = onCheckedChange,
                colors = SwitchDefaults.colors(checkedTrackColor = CareyEmerald)
            )
        }
    }
}

@Composable
private fun WindowsStyleSettingsTab(
    settings: AppSettings,
    vpnState: VpnUiState,
    isDark: Boolean,
    isSyncing: Boolean,
    onSyncSubscriptions: (String, String) -> Unit,
    onUpdateSettings: (AppSettings) -> Unit,
    onUpdateChainRelay: (AppSettings) -> Unit
) {
    val lang = settings.language
    val textPrimary = if (isDark) CareyTextPrimaryDark else CareyTextPrimaryLight
    val textSub = if (isDark) CareyTextSubDark else CareyTextSubLight
    val cardBg = if (isDark) CareyCardDark else CareyCardLight

    var primaryUrl by remember(settings.primarySubUrl) { mutableStateOf(settings.primarySubUrl) }
    var aiUrl by remember(settings.aiSubUrl) { mutableStateOf(settings.aiSubUrl) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .statusBarsPadding()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 18.dp, vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Text(
            text = Strings.t(lang, "Settings", "设置"),
            fontSize = 24.sp,
            fontWeight = FontWeight.Bold,
            color = textPrimary
        )

        Surface(
            shape = RoundedCornerShape(18.dp),
            color = cardBg,
            shadowElevation = 1.dp,
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(
                    text = Strings.t(lang, "Dual-Channel Subscriptions", "双通道订阅"),
                    fontWeight = FontWeight.Bold,
                    fontSize = 15.sp,
                    color = textPrimary
                )
                OutlinedTextField(
                    value = primaryUrl,
                    onValueChange = { primaryUrl = it },
                    label = { Text(Strings.t(lang, "Download Channel Subscription (Required)", "下载代理通道订阅（必填）")) },
                    placeholder = { Text("https://... / Clash YAML / URI") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
                OutlinedTextField(
                    value = aiUrl,
                    onValueChange = { aiUrl = it },
                    label = { Text(Strings.t(lang, "AI Channel Subscription (Optional)", "AI 代理通道订阅（可选，留空单订阅复用）")) },
                    placeholder = { Text(Strings.t(lang, "Leave blank for Single-Sub Auto-Reuse", "留空自动复用主订阅全部节点（防自环）")) },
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
                            fontWeight = FontWeight.Medium,
                            color = textPrimary
                        )
                        Text(
                            text = Strings.t(lang, "Auto-disabled in Single-Sub mode.", "单订阅模式下自动关闭 dialer-proxy 防自环。"),
                            fontSize = 11.sp,
                            color = textSub
                        )
                    }
                    Switch(
                        checked = settings.enableAiChainRelay,
                        onCheckedChange = { onUpdateChainRelay(settings.copy(enableAiChainRelay = it)) },
                        colors = SwitchDefaults.colors(checkedTrackColor = CareyEmerald)
                    )
                }

                Button(
                    onClick = { onSyncSubscriptions(primaryUrl, aiUrl) },
                    enabled = !isSyncing,
                    shape = RoundedCornerShape(13.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = CareyIosBlue),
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
                        fontSize = 11.5.sp,
                        color = textSub
                    )
                }
            }
        }

        // Language & Theme
        Surface(
            shape = RoundedCornerShape(18.dp),
            color = cardBg,
            shadowElevation = 1.dp,
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(
                    text = Strings.t(lang, "Appearance & Language", "界面语言与深浅模式"),
                    fontWeight = FontWeight.Bold,
                    fontSize = 15.sp,
                    color = textPrimary
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    ChoicePill("简体中文", settings.language.startsWith("zh", true), isDark) {
                        onUpdateSettings(settings.copy(language = "zh"))
                    }
                    ChoicePill("English", !settings.language.startsWith("zh", true), isDark) {
                        onUpdateSettings(settings.copy(language = "en"))
                    }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    ChoicePill(Strings.t(lang, "Light", "浅色"), settings.themeMode == "light", isDark) {
                        onUpdateSettings(settings.copy(themeMode = "light"))
                    }
                    ChoicePill(Strings.t(lang, "Dark", "深色"), settings.themeMode == "dark", isDark) {
                        onUpdateSettings(settings.copy(themeMode = "dark"))
                    }
                    ChoicePill(Strings.t(lang, "System", "跟随系统"), settings.themeMode == "system", isDark) {
                        onUpdateSettings(settings.copy(themeMode = "system"))
                    }
                }
            }
        }

        // Core Diagnostic Logs Card
        if (vpnState.coreLogs.isNotEmpty()) {
            Surface(
                shape = RoundedCornerShape(18.dp),
                color = cardBg,
                shadowElevation = 1.dp,
                modifier = Modifier.fillMaxWidth()
            ) {
                Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(
                        text = Strings.t(lang, "Mihomo Core Log", "Mihomo 内核运行日志"),
                        fontWeight = FontWeight.Bold,
                        fontSize = 13.5.sp,
                        color = textPrimary
                    )
                    Text(
                        text = vpnState.coreLogs.takeLast(10).joinToString("\n"),
                        fontSize = 10.5.sp,
                        fontFamily = FontFamily.Monospace,
                        color = textSub
                    )
                }
            }
        }

        Surface(
            shape = RoundedCornerShape(18.dp),
            color = cardBg,
            shadowElevation = 1.dp,
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text("CareyClash Android v1.01", fontWeight = FontWeight.Bold, fontSize = 14.sp, color = textPrimary)
                Text(
                    text = Strings.t(
                        lang,
                        "Open-Source MIT Edition • Mihomo Core + hev-socks5-tunnel\nGitHub: xg2008/CareyClash",
                        "开源 MIT 版本 • Mihomo 内核 + hev-socks5-tunnel\nGitHub 仓库：xg2008/CareyClash"
                    ),
                    fontSize = 12.sp,
                    color = textSub
                )
            }
        }
    }
}

@Composable
private fun ChoicePill(
    label: String,
    selected: Boolean,
    isDark: Boolean,
    onClick: () -> Unit
) {
    val bg = when {
        selected -> CareyIosBlue
        isDark -> CareyPillBgDark
        else -> CareyPillBgLight
    }
    val fg = when {
        selected -> Color.White
        isDark -> CareyTextPrimaryDark
        else -> CareyTextPrimaryLight
    }
    Surface(
        shape = RoundedCornerShape(10.dp),
        color = bg,
        modifier = Modifier.clickable(onClick = onClick)
    ) {
        Text(
            text = label,
            fontSize = 12.5.sp,
            fontWeight = FontWeight.SemiBold,
            color = fg,
            modifier = Modifier.padding(horizontal = 13.dp, vertical = 7.dp)
        )
    }
}
