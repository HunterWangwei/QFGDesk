<div align="center">
  <img src="./res/128x128.png" width="88" height="88" alt="QFGDesk Logo" />
  <h1>QFGDesk 远程协作桌面</h1>
  <p><strong>安全可控 · 原生高帧率 · 开箱即用的企业与运营级远程控制客户端</strong></p>
  <p>
    <img src="https://img.shields.io/badge/平台-Windows%20x64-2563EB?style=flat-square" alt="Windows x64" />
    <img src="https://img.shields.io/badge/画质-原生%204K%20%2F%20最高%20120%20FPS-0EA5E9?style=flat-square" alt="4K 120FPS" />
    <img src="https://img.shields.io/badge/安全-Ed25519%20%2B%20端到端加密-10B981?style=flat-square" alt="E2EE" />
    <img src="https://img.shields.io/badge/形态-单文件便携%20%2F%20系统服务安装-475569?style=flat-square" alt="Portable & Service" />
  </p>
</div>

---

## 项目简介

**QFGDesk** 是一套面向专属私有中继与运营场景深度定制的远程桌面客户端（基于 Rust 高性能通信编解码内核与 Flutter 桌面交互界面构建）。

客户端在编译期直接固化专属信令/中继节点与通信公钥，内置账号原生注册与强制登录鉴权工作台，兼顾**主控端严格鉴权管控**与**被控端零门槛免登协助**，适用于远程技术支持、跨地域办公、无人值守机房运维及专属远程协作平台运营。

---

## 核心特性

- **专属节点防篡改绑定**
  编译期固化信令服务器、中继服务器、鉴权 API 与 `Ed25519` 公钥，自动隐藏网络服务器配置入口，阻断本地配置文件修改与文件名参数注入绕过。
- **软件内原生注册与登录门禁**
  内置原生账号注册与登录弹窗（无需跳转浏览器），注册成功后自动绑定当前设备令牌登录；采用**“主控强登、被控免登”**策略——发起远控须验证有效账号，而客户仅作为被控端接受协助时双击即用、无需注册。
- **原生 4K 画质与最高 120 FPS 硬件加速**
  基于 Windows DXGI 桌面复制技术 1:1 采集真实物理分辨率（支持 1080P / 2K / 4K 及多显示器切换），默认启用 `--hwcodec` 与 `--vram` 显卡显存零拷贝硬编解码（支持 H.264 / H.265 / VP9 / AV1），自定义帧率最高可达 **120 FPS**，内置动态网络 QoS 自适应调控。
- **单文件免安装与系统服务双模式**
  发布的 `QFGDesk-x64.exe` 既是双击即用的绿色单文件客户端，也支持一键注册为 Windows 系统服务（开机自启、Windows 登录/锁屏界面远控、UAC 管理员权限窗口交互），支持无显示器主机动态创建虚拟显示器。
- **全套独立进程与环境隔离**
  主进程、安装目录（`C:\Program Files\QFGDesk\QFGDesk.exe`）、本地配置（`%APPDATA%\QFGDesk`）与便携运行缓存（`%LOCALAPPDATA%\qfgdesk`）完全独立隔离，可与系统内其他远程工具共存且互不干扰。
- **全功能远程协作套件**
  支持双向高速文件传输、跨设备剪贴板同步、云端设备地址簿漫游、远程音频传输、远程终端、摄像头查看及 TCP 端口隧道转发。

---

## 客户端使用说明

### 1. 获取与运行
从仓库右侧 [**Releases**](../../releases) 下载最新版 `QFGDesk-x64.exe`：

| 使用场景 | 操作方式 | 说明 |
| --- | --- | --- |
| **临时受控 / 绿色便携** | 直接双击运行 `QFGDesk-x64.exe` | 免安装即开即用，将左侧 **本机设备 ID** 与 **一次性密码** 发送给控制方即可接受协助 |
| **长期无人值守 / 主控办公** | 点击界面左下角 **安装**（或重命名为 `QFGDesk-install.exe` 运行） | 自动部署 `QFGDesk` 系统后台服务与桌面快捷方式，支持开机自启与锁屏远控 |

### 2. 注册登录与发起远控
1. 打开客户端，确认右下角状态胶囊显示绿色 **“就绪”**。
2. 点击右侧工作台的 **“注册新账号”** 或 **“登录账号”**，在软件弹窗内完成账号创建或登录。
3. 登录后工作台自动解锁并同步云端设备地址簿，在上方输入目标 **远程设备 ID** 点击 **“连接”**（或选择文件传输 / 终端模式）即可建立端到端加密会话。

---

## 目录结构

```text
QFGDesk/
├── src/                        # Rust 核心通信、信令打洞、音视频服务与平台系统接口
├── flutter/                    # QFGDesk 桌面端现代 UI（主题、原生注册登录弹窗、远程工作台）
├── libs/
│   ├── base/                   # 基础配置键值、消息协议与安全文件传输
│   ├── scrap/                  # 跨平台屏幕采集与 GPU 硬件编解码（DXGI / NVENC / AMF / QSV）
│   ├── enigo/                  # 键鼠与多点输入控制模拟
│   ├── clipboard/              # 跨端剪贴板同步
│   └── portable/               # Windows 单文件自解压启动器（独立 qfgdesk 缓存目录）
├── res/                        # 客户端多尺寸本地图标、系统托盘图标、驱动与打包资源
├── scripts/
│   └── generate_qfgdesk_icons.py  # 本地 7 图层高清 .ico 与明暗主题品牌横幅生成工具
├── .github/workflows/
│   └── qfgdesk-windows.yml     # GitHub Actions 自动化编译与 Release 发版流水线
└── QFGDESK_DEPLOY.md           # 服务端（强制登录鉴权后台 + 中继）与云端编译完整部署手册
```

---

## 服务端部署与自动化编译

完整的 Ubuntu 服务端（含 Web 用户管理后台、`MUST_LOGIN=Y` 强制登录鉴权信令与带宽限速中继）部署配置，以及 GitHub Actions Secrets 编译发版流程，请参阅仓库内的详细运维文档：

- **[QFGDESK_DEPLOY.md — 运营站服务端与客户端编译部署手册](./QFGDESK_DEPLOY.md)**

---

## 版权声明

Copyright © 2026 **QFGDesk**. All rights reserved.
