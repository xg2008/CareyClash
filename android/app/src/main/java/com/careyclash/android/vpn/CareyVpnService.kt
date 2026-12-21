package com.careyclash.android.vpn

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import androidx.core.app.NotificationCompat
import com.careyclash.android.MainActivity
import com.careyclash.android.R
import com.careyclash.android.core.ConfigBuilder
import com.careyclash.android.core.MihomoApiClient
import com.careyclash.android.model.ConnectionState
import com.careyclash.android.model.SettingsRepository
import com.careyclash.android.model.TrafficStats
import hev.htproxy.TProxyService
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.io.File

class CareyVpnService : VpnService() {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var vpnInterface: ParcelFileDescriptor? = null
    private var mihomoProcess: Process? = null
    private var monitorJob: Job? = null
    private val api = MihomoApiClient()

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopVpnInternal()
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_RELOAD -> {
                scope.launch {
                    stopVpnInternal()
                    delay(250)
                    startVpnInternal()
                }
                return START_STICKY
            }
            else -> {
                startForegroundCompat("Starting CareyClash dual-channel VPN...")
                scope.launch { startVpnInternal() }
                return START_STICKY
            }
        }
    }

    override fun onRevoke() {
        stopVpnInternal()
        super.onRevoke()
    }

    override fun onDestroy() {
        stopVpnInternal()
        scope.cancel()
        super.onDestroy()
    }

    private suspend fun startVpnInternal() {
        val repo = SettingsRepository(this)
        val settings = repo.load()
        val builder = ConfigBuilder(this)

        VpnStateHolder.update {
            it.copy(
                connectionState = ConnectionState.CONNECTING,
                errorMessage = "",
                statusMessage = "Starting Mihomo core..."
            )
        }

        try {
            // 1. Ensure runtime config & tun2socks config exist
            val (_, primaryGroup, mode) = builder.rebuildFromSaved(settings)
            builder.writeTun2SocksConfig()

            // 2. Locate native Mihomo binary extracted to nativeLibraryDir
            val mihomoBin = File(applicationInfo.nativeLibraryDir, "libmihomo.so")
            if (!mihomoBin.exists()) {
                throw IllegalStateException("Mihomo core binary (libmihomo.so) not found in nativeLibraryDir.")
            }

            // 3. Spawn Mihomo process
            stopMihomoProcess()
            val pb = ProcessBuilder(
                mihomoBin.absolutePath,
                "-d", builder.mihomoDir.absolutePath,
                "-f", builder.runtimeConfigFile.absolutePath
            )
            pb.redirectErrorStream(true)
            mihomoProcess = pb.start()

            // 4. Wait for Mihomo REST API on 127.0.0.1:9090
            var ready = false
            var coreVer = ""
            repeat(25) {
                val ver = api.getVersion()
                if (!ver.isNullOrBlank()) {
                    coreVer = ver
                    ready = true
                    return@repeat
                }
                delay(200)
            }
            if (!ready) {
                throw IllegalStateException("Mihomo core failed to listen on 127.0.0.1:9090.")
            }

            // 5. Establish Android TUN interface (disallowing our own app prevents Mihomo loop!)
            val vpnBuilder = Builder()
                .setSession("CareyClash")
                .setMtu(8500)
                .addAddress("198.18.0.1", 32)
                .addRoute("0.0.0.0", 0)
                .addDnsServer("198.18.0.2")
            try {
                vpnBuilder.addDisallowedApplication(packageName)
            } catch (_: Exception) {
            }

            val pfd = vpnBuilder.establish()
                ?: throw IllegalStateException("Android VPN permission not granted or revoked.")
            vpnInterface = pfd

            // 6. Start hev-socks5-tunnel bridging TUN fd <-> Mihomo SOCKS5 127.0.0.1:7890
            val started = TProxyService.TProxyStartService(
                builder.tun2SocksConfigFile.absolutePath,
                pfd.fd
            )
            if (!started) {
                throw IllegalStateException("Failed to start hev-socks5-tunnel bridge.")
            }

            // 7. Restore user's locked AI & Download nodes
            if (settings.selectedDownloadNode.isNotBlank()) {
                api.selectNode(primaryGroup, settings.selectedDownloadNode)
            }
            if (settings.selectedAiNode.isNotBlank()) {
                api.selectNode(settings.aiGroupName, settings.selectedAiNode)
            }

            val (primarySnap, aiSnap) = api.getGroupSnapshots(primaryGroup, settings.aiGroupName)

            VpnStateHolder.update {
                it.copy(
                    connectionState = ConnectionState.CONNECTED,
                    statusMessage = "Connected",
                    errorMessage = "",
                    dualChannelMode = mode,
                    activeDownloadGroup = primarySnap?.name ?: primaryGroup,
                    activeAiGroup = aiSnap?.name ?: settings.aiGroupName,
                    currentDownloadNode = primarySnap?.now ?: settings.selectedDownloadNode,
                    currentAiNode = aiSnap?.now ?: settings.selectedAiNode,
                    downloadNodes = primarySnap?.nodes ?: emptyList(),
                    aiNodes = aiSnap?.nodes ?: emptyList(),
                    coreVersion = coreVer
                )
            }

            val notifText = "AI: ${aiSnap?.now?.ifBlank { "-" } ?: "-"}  •  DL: ${primarySnap?.now?.ifBlank { "-" } ?: "-"}"
            startForegroundCompat(notifText)

            startTrafficMonitor()
        } catch (e: Exception) {
            stopVpnInternal()
            VpnStateHolder.update {
                it.copy(
                    connectionState = ConnectionState.DISCONNECTED,
                    errorMessage = e.message ?: "Failed to start CareyClash VPN",
                    statusMessage = ""
                )
            }
            stopSelf()
        }
    }

    private fun startTrafficMonitor() {
        monitorJob?.cancel()
        monitorJob = scope.launch {
            var totalUp = 0L
            var totalDown = 0L
            while (isActive) {
                val snap = api.readTrafficSnapshot()
                if (snap != null) {
                    totalUp += snap.first
                    totalDown += snap.second
                    VpnStateHolder.update {
                        it.copy(
                            traffic = TrafficStats(
                                upBytesPerSec = snap.first,
                                downBytesPerSec = snap.second,
                                totalUpBytes = totalUp,
                                totalDownBytes = totalDown
                            )
                        )
                    }
                }
                delay(1200)
            }
        }
    }

    private fun stopVpnInternal() {
        monitorJob?.cancel()
        monitorJob = null
        try {
            if (TProxyService.TProxyIsRunning()) {
                TProxyService.TProxyStopService()
            }
        } catch (_: Throwable) {
        }
        try {
            vpnInterface?.close()
        } catch (_: Exception) {
        }
        vpnInterface = null
        stopMihomoProcess()
        VpnStateHolder.update {
            it.copy(
                connectionState = ConnectionState.DISCONNECTED,
                traffic = TrafficStats(),
                statusMessage = ""
            )
        }
    }

    private fun stopMihomoProcess() {
        try {
            mihomoProcess?.destroy()
        } catch (_: Exception) {
        }
        mihomoProcess = null
    }

    private fun startForegroundCompat(contentText: String) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val ch = NotificationChannel(
                CHANNEL_ID,
                "CareyClash VPN",
                NotificationManager.IMPORTANCE_LOW
            )
            nm.createNotificationChannel(ch)
        }

        val openIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val stopIntent = PendingIntent.getService(
            this,
            1,
            Intent(this, CareyVpnService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        val notif: Notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("CareyClash Dual-Channel VPN")
            .setContentText(contentText)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setOngoing(true)
            .setContentIntent(openIntent)
            .addAction(0, "Disconnect", stopIntent)
            .build()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(NOTIF_ID, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(NOTIF_ID, notif)
        }
    }

    companion object {
        const val ACTION_START = "com.careyclash.android.START"
        const val ACTION_STOP = "com.careyclash.android.STOP"
        const val ACTION_RELOAD = "com.careyclash.android.RELOAD"
        private const val CHANNEL_ID = "careyclash_vpn_channel"
        private const val NOTIF_ID = 1001
    }
}
