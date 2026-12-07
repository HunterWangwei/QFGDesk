# QFGDesk 运营站服务端与客户端编译部署手册

本仓库已完成基于官方 RustDesk v1.5.4 的 **QFGDesk** 深度二开定制：
- **配置与目录完全隔离**：应用名固化为 `QFGDesk`，本地配置隔离至 `%APPDATA%\QFGDesk`，单文件解压缓存隔离至 `%LOCALAPPDATA%\qfgdesk`，与用户电脑原有的官方版 RustDesk 互不干扰。
- **隐藏服务器设置防篡改**：已通过底层 `BUILTIN_SETTINGS` 隐藏 `网络 -> ID/中继服务器` 菜单（保留本地代理与 WebSocket 开关），并在全进程入口（主界面、后台服务、托盘进程、命令行）强绑定编译期注入的服务器地址与公钥，防 `.toml` 修改与 `.exe` 文件名注入绕过。
- **主控强登、被控免登**：未登录账号时右侧主控面板锁定并引导登录/注册（同时保留底部“就绪”连接状态栏与左侧本机 ID/一次性密码供客户免登被控）；结合服务端 `MUST_LOGIN=Y` 实现彻底防抓包白嫖。
- **全套本地品牌资源**：窗口顶栏、任务栏、右下角系统托盘、便携版启动框、“关于”页面及 7 层高清 `.ico` / 明暗自适应横幅均已替换为本地 `QFGDesk` 资源。

---

## 一、 服务端部署（Ubuntu 24.04 一体化强制登录鉴权后端）

1. **放行防火墙与安全组端口**：
   - `21114/tcp`：Web 管理后台与客户端登录鉴权 API（建议后续用 Nginx 反代为 HTTPS）
   - `21115/tcp`：NAT 类型测试
   - `21116/tcp` & `21116/udp`：ID 注册、心跳与打洞信令
   - `21117/tcp`：远程桌面中继流量

2. **启动 `lejianwen/rustdesk-server-s6` 容器**：
   ```bash
   sudo mkdir -p /opt/rustdesk-ops && cd /opt/rustdesk-ops

   sudo tee compose.yml > /dev/null << 'EOF'
   services:
     rustdesk-ops:
       container_name: rustdesk-ops
       image: lejianwen/rustdesk-server-s6:latest
       network_mode: "host"
       environment:
         - TZ=Asia/Shanghai
         - RELAY=你的服务器IP或域名:21117
         - RUSTDESK_API_RUSTDESK_ID_SERVER=你的服务器IP或域名:21116
         - RUSTDESK_API_RUSTDESK_RELAY_SERVER=你的服务器IP或域名:21117
         - RUSTDESK_API_RUSTDESK_API_SERVER=http://你的服务器IP或域名:21114
         - ENCRYPTED_ONLY=1
         - MUST_LOGIN=Y
         - RUSTDESK_API_APP_REGISTER=true
         - RUSTDESK_API_APP_REGISTER_STATUS=1
         - RUSTDESK_API_JWT_KEY=请替换为一串32位随机复杂字符串
         - RUSTDESK_API_RUSTDESK_KEY_FILE=/data/id_ed25519.pub
         - LIMIT_SPEED=4
         - RUSTDESK_API_LANG=zh-CN
       volumes:
         - ./data:/data
       restart: unless-stopped
   EOF

   sudo docker compose up -d
   ```

3. **提取初始管理员密码与客户端编译公钥**：
   ```bash
   sudo docker logs rustdesk-ops | grep -i -E "admin|password"
   cat /opt/rustdesk-ops/data/id_ed25519.pub && echo ""
   ```
   浏览器访问 `http://你的服务器IP或域名:21114/_admin/` 即可登录管理用户、设备与连接审计。

---

## 二、 GitHub Actions 云端编译 `QFGDesk-x64.exe`

1. **上传代码到你的 GitHub 仓库**（推荐新建私有仓库保护定制代码）：
   ```bash
   git remote set-url origin https://github.com/你的用户名/QFGDesk.git
   git add -A
   git commit -m "feat: customize QFGDesk branding, local icons, server lock and mandatory login gate"
   git push -u origin master
   ```

2. **配置仓库 Secrets**（进入 GitHub 仓库 `Settings → Secrets and variables → Actions → New repository secret`）：

   | Secret 名称 | 是否必填 | 填写示例 | 说明 |
   | --- | --- | --- | --- |
   | `RENDEZVOUS_SERVER` | **必填** | `rd.example.com` 或 `1.2.3.4` | ID/信令服务器 IP 或域名（不带 `http://` 和端口） |
   | `API_SERVER` | **必填** | `http://1.2.3.4:21114` 或 `https://api.example.com` | `rustdesk-api` 地址（带协议头，末尾不带 `/`） |
   | `RS_PUB_KEY` | **必填** | `8BLLhtzUBU/XKAH4...=` | 服务端 `id_ed25519.pub` 完整公钥字符串 |
   | `RELAY_SERVER` | 可选 | `1.2.3.4` | 仅当 `hbbr` 与 `hbbs` 分离部署在不同机器时填写 |
   | `REGISTER_URL` | 可选 | `https://vip.example.com/register` | 自定义注册页 URL；留空时客户端点击“前往注册”默认跳转 `${API_SERVER}/_admin/` |

3. **触发构建出包**：
   - **方式 A（手动构建）**：进入仓库 `Actions` → 选择左侧 **Build QFGDesk Windows Release** → 点击 `Run workflow`（如需同步发版可填入 `v1.0.0`）。
   - **方式 B（Tag 自动发版）**：
     ```bash
     git tag v1.0.0
     git push origin v1.0.0
     ```
   构建完成后即可在 `Actions Artifacts` 或 `Releases` 下载单文件 `QFGDesk-x64.exe`（直接运行为绿色免安装版；重命名为 `QFGDesk-install.exe` 双击可一键唤起系统服务安装向导）。

---

## 三、 后续更换自定义品牌 Logo（可选）

若后续设计了专属透明底 PNG Logo：
1. 将高清正方形 PNG 命名为 `qfgdesk_logo.png` 放入仓库根目录。
2. 执行图标生成脚本并提交推送即可：
   ```bash
   python scripts/generate_qfgdesk_icons.py
   ```
