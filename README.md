# CareyClash · Windows v1.07 公开版

Windows 默认跟随 CareyDesk 的材质和底栏位置。可在设置中选择「跟随 CareyDesk」「浅色」「深色」或「透明」。旧版默认透明会转为跟随，既有浅色和深色选择保留。未安装 CareyDesk 或协议文件不可用时，跟随模式使用原生玻璃外观。手动拖动后，下一次从底栏打开时重新对齐。

程序只读本机 CareyDesk 的 ui-bridge.json 与旧版位置文件。材质以协议色板为准，颜色采用 #RRGGBBAA，位置、间距和圆角以物理像素为单位。系统关掉透明效果时使用实色背景。

## Windows 1.07 使用说明

「质检」页按进程列出活动连接，展开后可断开连接或添加域名规则。体检访问四个公开站点。深度诊断同时比较直连和代理的五次采样，勾选路由追踪会额外运行最多 8 秒。结果只在窗口内显示。

「设置」中的「排序与应用」可拖动、置顶和停用规则。主权直连始终优先。修改分流规则后请在 60 秒内确认，超时或内核失联会恢复原配置。订阅导入、节点选择和系统级操作保留原有流程。

扫码同步只导出分流策略。手机需自行添加节点并选择固定出口。临时链接仅供同一局域网或 Tailscale 上的设备读取，关闭窗口或满 10 分钟即失效。局域网使用明文 HTTP，请仅在可信网络分享。也可以直接导出文件。

```powershell
careyclash-cli mobile export --format shadowrocket --out phone.conf --json
careyclash-cli mobile export --format stash --out phone.yaml --json
careyclash-cli diag netwatch-snapshot --json
careyclash-cli diag full-diagnose --include-traceroute --json
careyclash-cli rule reorder --ids id1,id2 --dry-run --json
careyclash-cli control rollback-pending --dry-run --json
careyclash-cli warp status --json
careyclash-cli warp enable --mode wireguard --dry-run --json
```

WARP 默认关闭，只在规则模式下用于下载。注册会向 Cloudflare 发送设备公钥，操作前请确认接受其服务条款。内置 WireGuard 无需额外程序。可选 MASQUE 需自行安装可信的 `core\usque.exe`，并在管理员保护的 `security\usque` 目录准备独立的 `config.json`。缺少程序或配置时可改用 WireGuard。服务只监听本地 SOCKS5 端口 29094。请勿分享设备凭据。

七个 MCP 工具见 [SKILL.md](SKILL.md)。订阅和密钥不随分流模板导出。版本 1.06 升级至 1.07 时，安装程序使用 `--silent-upgrade --preserve-core` 可在内核哈希相同并通过健康检查时接管原进程。


**CareyClash** 是一款跨端（Windows / macOS / Android）轻量级双通道代理客户端，基于 Mihomo (Clash Meta) 内核打造，专为重度 AI 工具使用者（Claude、ChatGPT、Gemini、Cursor、Codex、Antigravity 等）与日常高速上网零泄露分流而设计。

## 接管与升级

设置中的「AI 接管」默认关闭。本机 CLI 和远程 MCP 独立授权，可选择 30 分钟、2 小时或常驻。写入前先加上 `--dry-run` 预览，使用 `careyclash-cli rollback list` 查看快照。固定出口另有独立开关。远程 MCP 只接受回环和已验证的 Tailscale 连接。请像保管密码一样保管复制的远程 MCP 配置。

安装程序默认尝试保留内核。支持交接的版本在内核文件相同时可复用运行中的进程。从旧版升级或更换内核时会短暂重启。

规则模式下，外网默认使用 CareyAI。首次导入优先固定新加坡节点。没有新加坡节点或已锁定的节点缺失时，固定通道会阻断，请手动指定可用出口。公开版不含订阅或预设服务器。

CareyRelay 每 20 秒检查中转，依次使用香港、日本、新加坡和台湾。下载组仅使用香港、日本和新加坡节点，优先在同地区避险。每 60 秒探测一次原节点，冷静期满 3 分钟且连续成功 3 次才自动切回。可在首页手动重试。

CareyDesk 透明主题支持实时模糊，面板与工作区相隔 10 像素。Tailscale 和 t3coderelay.com 优先直连。应急端口 29092 仅供经认证的回环和 Tailscale 连接使用。公开版默认检查 xg2008/CareyClash 的发布页。仅当安装包的 SHA-256 与发布记录一致时才启动升级。

## 跨端功能

- **三端协同架构（Windows + macOS + Android）**：Windows 原生 C# WPF 桌面端、macOS 原生桌面端（Arm64）与 Android 移动端统一采用双通道与零泄露设计规范。
- **零泄露与主权防抢占加固（10 项核心质检）**：
  - **Windows 防火墙极严断网锁 (Kill-Switch)**：一键阻断非代理出站与公网 IPv6，放行 Mihomo、后台守护服务、局域网、DHCP、Tailscale、Fake-IP 网段和 CareyClashTUN 出站，自动备份原策略并支持一键恢复。
  - **一键关闭物理网卡 IPv6（防旁路泄露）**：仅处理物理网卡，不动 Tailscale/TUN 等虚拟接口，支持备份与一键还原。
  - **主权最高优先级防抢占守护**：开启后服务定时锁定 `CareyClashTUN` 路由优先级并反劫持冲突代理，点击断开即立即放行。
  - **7×24 服务器永不休眠模式与 AI 出口 IP 守护**：支持防休眠常驻与 AI 落地出口 IP 锁定检测。
- **内嵌最新内核与离线 GeoIP 秒启**：Windows 单文件安装包内嵌 `Mihomo v1.19.36` 与离线 `geoip.metadb`，首次启动免等待。

## 核心特性

- **AI 代理通道 + 下载代理通道双通道架构**：内置独立分流模块，AI 工具与核心工作流流量自动走纯净 AI 代理通道，YouTube 网页与视频流共用固定出口，独立更新源、镜像和文件下载可走下载通道。
- **超强稳定性与 Windows 后台守护服务**：独立 `CareyClashService` 后台服务开机优先拉起，支持休眠唤醒自愈、网络接口切换重连、防杀后台守护；节点波动时仅在后台对下载通道进行静默避险。
- **10 项环境质检（含浏览器安全 DNS、IPv6 与 Kill-Switch 一键修复）**：自动检测出口地区、固定节点锁、TUN 虚拟网卡、严格路由防泄露、系统代理冲突、QUIC 屏蔽、后台守护服务、全电脑浏览器安全 DNS (DoH)、物理网卡 IPv6 以及防火墙断网锁状态，支持行内一键修复。
- **开机累计流量统计**：实时按 `TB / GB / MB` 统计开机至今代理总流量、AI 通道占比与下载通道占比，支持按「全部 / AI通道 / 下载通道 / 直连」查看各来源流量排行。
- **可视化规则管理（自动拉取网站图标）**：查看、新增、删除和一键切换所有分流规则，自动拉取并本地缓存对应软件与网站图标。
- **高度可自定义**：支持 32 种全球流通语言、macOS 浅色 / 黑夜模式一键切换、自定义首选节点、手动调整节点地区排序、一键备份与恢复配置、GitHub 自动检查更新。
- **完全免费开源**：MIT 开源协议，Windows 端纯原生 .NET Framework 4.8 编译，无需安装 Visual Studio 或任何第三方大型运行库，双击脚本即可自行修改并编译。

## 快速开始

1. 前往 GitHub Releases 直接下载对应平台的公开版安装包，或克隆 `xg2008/CareyClash` 仓库源码。
2. Windows 源码编译：双击根目录下的 **`一键编译并启动.bat`**（自动调用系统自带 `csc.exe` 编译客户端与后台服务，并自动下载 Mihomo 内核），或双击 **`一键打包EXE安装程序.bat`** 生成单文件安装程序。
3. 打开 **设置 → 双通道订阅**，分别粘贴你的 **下载代理通道订阅** 与 **AI 代理通道订阅**，点击「同步双订阅」即可开始使用。
4. 如需开机优先守护，右键以管理员身份运行 `一键编译并启动.bat`，或在设置页点击「Windows 后台守护服务 → 一键安装」。

## 项目结构

```text
CareyClash/
├── src/
│   ├── Shared/          # Models.cs, I18n.cs, TrafficStore.cs, ConfigBuilder.cs
│   ├── Service/         # CareyClashService.cs (Windows 后台守护、主权防抢占与流量采样)
│   ├── App/             # MainWindow.cs, FeatureWindows.cs, CoreClient.cs, PanelWindow.cs, DeskGlass.cs, GlassBlur.cs
│   └── Installer/       # CareyClashInstaller.cs (Apple 风格单文件安装程序)
├── android/             # Android 移动端工程与 APK 构建配置
├── scripts/             # 编译、打包、Kill-Switch、IPv6 关闭、网卡优化、DoH 关闭与发布脚本
├── 一键编译并启动.bat
├── 一键打包EXE安装程序.bat
├── 上传到GitHub.bat
└── LICENSE              # MIT License
```

## 免责声明

本项目仅供合法的网络技术学习、科研开发与网络环境测试使用。本软件不包含任何内置代理节点或订阅服务，使用者须自行遵守所在国家及地区的法律法规。
