# CareyClash v1.01

**CareyClash** 是一款基于 Windows 原生 C# WPF 与 Mihomo (Clash Meta) 内核打造的轻量级双通道代理客户端，专为重度 AI 工具使用者（Claude、ChatGPT、Gemini、Cursor、Codex、Antigravity 等）与日常高速上网分流而设计。

## 核心特性

- **AI 代理通道 + 下载代理通道双通道架构**：内置独立分流模块，AI 工具与核心工作流流量自动走纯净 AI 代理通道，视频、软件更新与大文件下载自动走高速下载代理通道，互不干扰、不浪费纯净 IP 流量。
- **超强稳定性与 Windows 后台守护服务**：独立 `CareyClashService` 后台服务开机优先拉起，支持休眠唤醒自愈、网络接口切换重连、防杀后台守护；节点波动时弹窗问询，绝不擅自切节点导致 AI 会话 IP 漂移。
- **8 项环境质检（含浏览器安全 DNS 一键关闭）**：自动检测出口地区、固定节点锁、TUN 虚拟网卡、严格路由防泄露、系统代理冲突、QUIC 屏蔽、后台守护服务，以及全电脑浏览器安全 DNS (DoH) 状态并支持官方策略一键关闭。
- **开机累计流量统计**：实时按 `TB / GB / MB` 统计开机至今代理总流量、AI 通道占比与下载通道占比，支持按「全部 / AI通道 / 下载通道 / 直连」查看各来源流量排行。
- **可视化规则管理（自动拉取网站图标）**：查看、新增、删除和一键切换所有分流规则，自动拉取并本地缓存对应软件与网站图标。
- **高度可自定义**：支持 32 种全球流通语言、macOS 浅色 / 黑夜模式一键切换、自定义首选节点、手动调整节点地区排序、一键备份与恢复配置、GitHub 自动检查更新。
- **完全免费开源**：MIT 开源协议，纯原生 .NET Framework 4.8 编译，无需安装 Visual Studio 或任何第三方大型运行库，双击脚本即可自行修改并编译。

## 快速开始

1. 从 GitHub 仓库 `xg2008/CareyClash` 克隆代码或下载源码压缩包。
2. 双击根目录下的 **`一键编译并启动.bat`**（自动调用 Windows 自带 `csc.exe` 编译客户端与后台服务，并自动下载 Mihomo 内核）。
3. 打开 **设置 → 双通道订阅**，分别粘贴你的 **下载代理通道订阅** 与 **AI 代理通道订阅**，点击「同步双订阅」即可开始使用。
4. 如需开机优先守护，右键以管理员身份运行 `一键编译并启动.bat`，或在设置页点击「Windows 后台守护服务 → 一键安装」。

## 项目结构

```text
CareyClash/
├── src/
│   ├── Shared/          # Models.cs, I18n.cs, TrafficStore.cs, ConfigBuilder.cs
│   ├── Service/         # CareyClashService.cs (Windows 后台守护与流量采样)
│   └── App/             # MainWindow.cs, FeatureWindows.cs, CoreClient.cs, AlertWindow.cs
├── scripts/             # 编译、内核下载、网卡节能优化、浏览器 DoH 关闭、GitHub 发布脚本
├── 一键编译并启动.bat
├── 上传到GitHub.bat
└── LICENSE              # MIT License
```

## 免责声明

本项目仅供合法的网络技术学习、科研开发与网络环境测试使用。本软件不包含任何内置代理节点或订阅服务，使用者须自行遵守所在国家及地区的法律法规。
