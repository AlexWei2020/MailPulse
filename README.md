# MailPulse（邮脉）

<p align="left">
  <img src="Assets/icon_preview.png" width="108" alt="MailPulse Icon" />
</p>

**MailPulse（邮脉）** 是一款原生 macOS SwiftUI 效率应用与桌面小组件（WidgetKit），用于**自动读取今日邮件、智能提炼摘要与日程时间节点、一键同步至 macOS 系统日历，并在 macOS 桌面与菜单栏实时展示今日脉络**。

---

## 核心特性

1. **双源邮件接入**
   - **方式一：macOS 自带邮箱（Apple Mail）**：通过 AppleScript 自动化直接读取本地 Mail.app 当天 / 近 24 小时邮件，无需单独输入密码。
   - **方式二：IMAP / SMTP 通用协议**：原生 `Network.framework` TLS 实现（支持 IMAPS 993 / IMAP 143、SMTPS 465 / 587），内置 QQ 邮箱、163、126、Gmail、Outlook、iCloud、腾讯企业邮与自定义服务器预设；密码安全存储于 macOS Keychain，支持一键连通性与延迟测试。
2. **邮件智能摘要与日程提取**
   - **本地规则引擎**：高精度解析中英文混合日期时间表达（如 `今天下午3点`、`今晚20:00`、`明天上午10:30`、`本周五 16:00`、`下周一上午9点半`、`2026年12月18日 14:00-15:30`、`Dec 18 at 2:30 PM`、`tomorrow at 10am`、`截止时间：今晚20:00` 等），自动识别会议地点与线上会议链接（Zoom / Teams / 腾讯会议 / 飞书 / 钉钉），并去重同一邮件往来线程中的重复日程。
   - **可选 OpenAI 兼容增强**：可在设置中配置自定义 `Base URL`、`Model` 与 API Key（Keychain 加密存储），获得更自然的高管级摘要；网络不可用或未配置时自动无感回退本地引擎。
3. **一键加入 macOS 系统日历**
   - 基于 `EventKit` 直接写入用户选择的 macOS 日历，支持**单条直接加入**、**编辑时间/地点/提醒后加入**、以及**全部加入日历**。
   - 已添加的日程自动持久化绑定状态（再次刷新不会重复添加），并支持在系统日历中直接跳转定位。
4. **菜单栏快捷入口 & macOS 桌面 Widget**
   - 原生 `MenuBarExtra` 菜单栏面板：快速查看今日概览、接下来 3 个日程节点并支持快捷「+」加入日历。
   - 原生 `WidgetKit` 桌面组件（`MailPulse 桌面组件`），支持 **Small / Medium / Large** 三种尺寸：
     - **Small**：今日邮件数、紧急徽章与最近一条待办日程。
     - **Medium**：左侧每日摘要与 KPI 徽章，右侧最多 3 条日程节点与日历同步状态点。
     - **Large**：完整今日简报、重点/紧急邮件摘要以及最多 5 条日程节点（含地点与日历状态）。
   - 支持 Deep Link 点击跳转：`mailpulse://summary`、`mailpulse://event/<id>`、`mailpulse://refresh`。
5. **精致品牌图标与 DMG 安装包**
   - `Assets/generate_icon.py` 基于 2048×2048 2x 超采样生成圆润 macOS Squircle 图标（深靛蓝至钴蓝渐变背景 + 发光白信封 + 上升脉冲日程卡片与珊瑚橙脉冲圆点），自动产出 `AppIcon.appiconset`、`AppIcon.icns` 及 `dmg_background.png`。

---

## 目录结构

```text
MailPulse/
├── Packages/MailPulseCore/         # 核心 Swift Package（模型、存储、IMAP/SMTP/Apple Mail、智能提取、日历）
├── App/                            # macOS 主程序（SwiftUI 界面、ViewModel、菜单栏、Asset Catalog）
├── Widget/                         # WidgetKit 桌面小组件扩展（MailPulseWidget.appex）
├── Assets/                         # 图标生成脚本、icon_preview.png、AppIcon.icns、dmg_background.png
├── Scripts/                        # generate_xcodeproj.py 与 build_dmg.sh 打包脚本
├── MailPulse.xcodeproj/            # 可复现生成的 Xcode 工程
└── dist/                           # 构建产物（MailPulse.app 与 MailPulse-1.0.0.dmg，不入库）
```

---

## 快速使用与权限配置

### 1. 接入邮箱
- **使用 Apple Mail**：在「邮箱与设置」中开启「macOS 自带邮箱 (Apple Mail)」，点击「测试读取」或在系统弹出自动化授权时允许 MailPulse 控制 `Mail.app`（也可在 **系统设置 → 隐私与安全性 → 自动化** 中手动开启）。
- **使用 IMAP / SMTP**：在「邮箱与设置 → 添加邮箱账号」中选择邮箱服务商预设（如 QQ 邮箱 / 163 / Gmail 等，注意国内邮箱需使用**授权码**而非登录密码），点击「测试 IMAP & SMTP 连接」确认延迟与连通性后保存。

### 2. 日历与桌面小组件
- 在「邮箱与设置」中点击「授权日历权限」并选择默认写入的日历及提前提醒时间。
- 打开 macOS 桌面小组件库（桌面右键 → **编辑小组件**），搜索 **MailPulse 桌面组件**，按需添加小/中/大尺寸到桌面或通知中心。
- 主程序还支持命令行 `--demo` 参数或界面内「载入示例邮件演示」，方便无真实邮箱环境下的体验与预览。

---

## 从源码构建与打包 DMG

环境要求：macOS 14.0+、Xcode（需设置 `DEVELOPER_DIR`）、Python 3 + Pillow（仅重新生成图标时需要）。

```bash
# 1. 运行核心包单元测试
cd Packages/MailPulseCore
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test

# 2. （可选）重新生成应用图标与 DMG 背景
cd ../..
python3 Assets/generate_icon.py

# 3. 一键构建 Release MailPulse.app、Ad-hoc 签名并打包 DMG
chmod +x Scripts/build_dmg.sh
./Scripts/build_dmg.sh
```

构建完成后将在 `dist/` 目录生成：
- `dist/MailPulse.app`（已内嵌 `Contents/PlugIns/MailPulseWidget.appex` 与 `AppIcon.icns`，并通过 `codesign --verify --deep --strict`）
- `dist/MailPulse-1.0.0.dmg`（包含 `MailPulse.app` 与 `/Applications` 快捷安装链接）

> **关于本地开发签名**：脚本默认采用 Ad-hoc 签名（`CODE_SIGN_IDENTITY="-"`），无需 Apple Developer 证书即可在本地运行与测试；如需公证分发，可在 Xcode 中切换为您的 Developer ID 证书并开启 Hardened Runtime。
