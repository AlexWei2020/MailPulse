# MailPulse

<p align="left">
  <img src="Assets/icon_preview.png" width="108" alt="MailPulse Icon" />
</p>

**MailPulse** 是一款原生 macOS SwiftUI 效率应用与桌面小组件（WidgetKit），用于**自动读取今日邮件、智能提炼摘要与日程时间节点、一键同步至 macOS 系统日历，并在 macOS 桌面与菜单栏实时展示今日脉络**。

---

## 核心特性

1. **双源邮件接入**
   - **方式一：macOS 自带邮箱（Apple Mail）**：通过 AppleScript 自动化直接读取本地 Mail.app 当天 / 近 24 小时邮件，无需单独输入密码。
   - **方式二：IMAP / SMTP 通用协议**：原生 `Network.framework` TLS 实现（支持 IMAPS 993 / IMAP 143、SMTPS 465 / 587），内置 QQ 邮箱、163、126、Gmail、Outlook、iCloud、腾讯企业邮与自定义服务器预设；密码安全存储于本地受保护存储（`0600` 权限），支持一键连通性与延迟测试。
2. **分模块智能引擎 & 升级版提取规则**
   - **三大能力独立分配引擎**：在「邮箱与设置 → 智能引擎分配」中，可分别为**每日摘要与邮件总结**、**日程时间节点提取**、**重要度与邮件分类**独立选择 `本地智能引擎` 或 `大模型 (LLM API)`。
   - **OpenAI 兼容大模型增强**：支持配置自定义 `Base URL`、API Key（本地受保护存储），点击 **「获取模型列表」** 自动拉取可用模型（`GET /models`）并下拉选择或手动填写，点击 **「测试连通性」** 实时验证延迟与模型响应；支持大模型结合转发邮件正文提取日程，若网络或 API 异常则自动无感回退至本地引擎并给出提示。
   - **升级版本地日程与分类引擎**：
     - 完整保留转发邮件（`Fwd:/Fw:/转发`）正文中的重要日期与多节点里程碑，合并多行 `日期：` / `时间：` 字段，支持星期插注（如 `12月18日（周五）14:00`）、日期区间（`12月18日-20日`）等中英文混合格式。
     - 严格过滤广告促销、验证码、新闻简报、交易回执、签名落款日期与邮件头/版权时间戳，对无真实日程节点的邮件不误生成日程，保持营销与通知类邮件为普通优先级。
   - **「重新整理」与严格懒更新缓存**：工具栏提供 **「重新整理」（`⌘⇧R`）** 与 **「同步邮件」（`⌘R`）**。同步邮件时仅对未缓存的新邮件执行摘要、日程提取与分类（无新邮件时直接跳过重复计算）；切换智能引擎或模型后点击「重新整理」仅重算引擎签名变更的邮件；在「邮箱与设置 → 缓存与重算」中可点击 **「清空缓存并全量重算」**（已加入日历与已隐藏日程会完整保留）。
3. **一键加入 macOS 系统日历 & 日程「忽略 / 恢复」管理**
   - 基于 `EventKit` 直接写入用户选择的 macOS 日历，支持**单条直接加入**、**编辑时间/地点/提醒后加入**、以及**全部加入日历**；已添加的日程自动持久化绑定状态，支持在系统日历中直接跳转定位。
   - **忽略日程与「已隐藏日程」文件夹**：对无需关注或误提取的日程节点点击 **「忽略」**，即可从日程列表、今日摘要、菜单栏及桌面小组件中隐藏（并排除在「全部加入日历」之外）；随时切换到 **「已隐藏日程」** 文件夹查看并点击 **「恢复显示」** 或 **「全部恢复」**。
4. **后台常驻菜单栏 & macOS 桌面 Widget**
   - **后台常驻菜单栏开关**：在主窗口侧边栏底部、设置页面及菜单栏面板均提供 **「后台常驻菜单栏」** 快捷开关。开启时，关闭主窗口或按下 `⌘Q` 会自动隐藏 Dock 图标并在菜单栏持续保活与后台定时同步（点击菜单栏内 **「彻底退出」** 可完全终止）；关闭该开关时，关闭主窗口或 `⌘Q` 会立即退出应用。
   - 原生 `WidgetKit` 桌面组件（`MailPulse 桌面组件`），支持 **Small / Medium / Large** 三种尺寸（聚焦展示充裕空间的今日 Summary 摘要与日程时间节点）与 Deep Link 点击跳转（`mailpulse://summary`、`mailpulse://event/<id>`、`mailpulse://refresh`）。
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
└── dist/                           # 构建产物（MailPulse.app 与 MailPulse-1.0.2.dmg，不入库）
```

---

## 快速使用与权限配置

### 1. 接入邮箱
- **使用 Apple Mail**：在「邮箱与设置」中开启「macOS 自带邮箱 (Apple Mail)」，点击「测试读取」或在系统弹出自动化授权时允许 MailPulse 控制 `Mail.app`（也可在 **系统设置 → 隐私与安全性 → 自动化** 中手动开启）。
- **使用 IMAP / SMTP**：在「邮箱与设置 → 添加邮箱账号」中选择邮箱服务商预设（如 QQ 邮箱 / 163 / Gmail 等，注意国内邮箱需使用**授权码**而非登录密码），点击「测试 IMAP & SMTP 连接」确认延迟与连通性后保存。

### 2. 配置智能引擎、日历与桌面小组件
- 在「邮箱与设置 → OpenAI 兼容大模型增强」中填写 `Base URL` 与 API Key，点击「获取模型列表」选择模型并「测试连通性」，再在「智能引擎分配」中按需为摘要、日程提取、分类分别选择本地引擎或大模型。
- 点击「授权日历权限」并选择默认写入的日历及提前提醒时间。
- 打开 macOS 桌面小组件库（桌面右键 → **编辑小组件**），搜索 **MailPulse 桌面组件**，按需添加小/中/大尺寸到桌面或通知中心。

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
- `dist/MailPulse-1.0.2.dmg`（包含 `MailPulse.app` 与 `/Applications` 快捷安装链接）

> **关于本地开发签名**：脚本默认采用 Ad-hoc 签名（`CODE_SIGN_IDENTITY="-"`），无需 Apple Developer 证书即可在本地运行与测试；如需公证分发，可在 Xcode 中切换为您的 Developer ID 证书并开启 Hardened Runtime。
