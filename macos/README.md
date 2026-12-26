# CareyClash-Mac v1.02（Open-Source 公开版）

原生 **Swift + SwiftUI + AppKit** 与 **Mihomo (Clash Meta)** 内核打造的 macOS 双通道代理客户端，专为 **Claude 零封号 + Mac mini 7×24 永不关机 + IP 零泄露** 设计。

## v1.02 新增极严零泄露加固

- **macOS 内核 `pf` 防泄露断网锁（Kill-Switch）+ 热重载**：改规则/模块走 Mihomo 热重载（0ms 重启真空期）；开启 `pf` 锚点锁后，保留局域网与 Tailscale（`100.64.0.0/10`），核心重启/崩溃瞬间拦截所有非 TUN 出站及非局域网 IPv6。
- **10 项 Claude 极严质检**：在原 8 项基础上新增「活跃网卡 IPv6 一键关闭」「内核 `pf` 断网锁 & iCloud Private Relay 风险检测」与「AI 出口 IP 漂移锁状态」。
- **补全 Claude 关联风控域 + DNS 防泄露**：将 `challenges.cloudflare.com`、`stripe.com`、`statsig`、`sentry.io`、`intercom.io` 全部纳入 AI 通道（消除人机验证 IP 分裂）；DNS 开启 `respect-rules: true` 与国内/海外 DoH 分流。
- **`CareyRelay` 自动高可用中转组 + AI 出口 IP 漂移熔断锁**：前置多条高速中转专线自动故障转移，末端死锁独享静态落地 IP；若 AI 出口 IP 非预期变化，自动切 `REJECT` 熔断并弹窗告警。
- **Mac mini 7×24 永不休眠服务器模式 + 运行期日志轮转**：一键配置 `sleep=0 / disksleep=0 / autorestart=1 / powernap=0`（可逆还原），守护进程自带 2MB 日志轮转与凌晨 4 点无 AI 会话空闲连接清理。

## 核心特性

- **双通道并行分流**：下载代理通道（`CareyProxy`）+ AI 代理通道（`CareyAI`），支持双订阅链式代理（`dialer-proxy`）与单订阅自动复用双通道防自环；内置 5 大独立分流模块，更新订阅不覆盖。
- **双通道默认节点**　进入节点页，选择 AI 或下载通道，点「切换默认节点」。两次确认后保存。点普通节点行只切换当前节点。公开版更新沿用本机配置。
- **macOS 系统级后台守护 (`LaunchDaemon`) + TUN 全接管**：开机优先拉起、异常秒重启、`NWPathMonitor` 网络切换自愈 + 休眠唤醒巡检；节点波动时弹窗问询（10 日稳定性加权 Top 5），绝不擅自切换导致 AI 封号。
- **三段链路可视化诊断 + 多 VPN 冲突接管**：首页展示 `应用 → 核心 → 代理`，自动扫描 ClashX / Clash Verge / FlClash / Surge / sing-box / Hiddify / V2rayU 等冲突进程并一键清理夺回接管。
- **8 项 Claude / AI 环境质检**：出口地区、固定节点锁、TUN、严格路由、`networksetup` 系统代理关闭、QUIC 屏蔽、`LaunchDaemon` 守护状态，以及 macOS Chrome / Edge / Brave / Vivaldi / Firefox 安全 DNS (DoH) 扫描与官方策略一键关闭。
- **跨平台 `.careybackup` 备份互通**：可直接导入 Windows 版 CareyClash 导出的 `.careybackup` 备份包，一键同步双订阅、自定义规则与 10 日历史测速库。
- **零 Xcode 依赖编译**：仅需系统自带 Command Line Tools（Swift），双击 `一键编译并启动.command` 或 `一键打包DMG安装包.command` 即可完成原生打包。

## 快速开始

1. 双击 **`一键编译并启动.command`** 自动下载 `mihomo` 与离线 GeoIP 库、编译 `Release/CareyClash.app` 并启动菜单栏图标。
2. 点击顶部菜单栏 7 色彩虹 C 图标，打开 **节点 → 增加订阅** 粘贴双订阅（或去 **设置 → 备份与恢复** 直接导入 Windows 版导出的 `.careybackup`）。
3. 进入 **质检** 或 **设置** 点击 **macOS 后台守护服务 → 一键安装**，输入一次管理员密码即可启用开机优先守护 + TUN 全机接管。
