# SShell Product Blueprint

## 产品定位

SShell 是一个面向 macOS 的原生远程开发与运维工作台。它可以覆盖 FinalShell 的核心使用场景，但设计目标不是“复制一个同类工具”，而是把 SSH 终端、SFTP 文件、端口转发、服务器监控和脚本执行整合成一个符合 macOS 最新设计语言的专业桌面应用。

关键原则：

- 原生优先：SwiftUI + 必要的 AppKit 互操作，不做网页套壳。
- 专业密度：界面适合长期使用、快速扫描和重复操作。
- 系统一致：使用 macOS 侧边栏、工具栏、菜单、快捷键、设置窗口和自适应材料。
- 安全边界清晰：密码和密钥引用走 Keychain；连接配置、日志、命令历史分层保存。
- 渐进实现：先做稳定 SSH 终端和连接管理，再扩展 SFTP、隧道、监控和批量任务。

## 目标用户

- 开发者：经常连接测试机、云服务器、容器宿主机，需要多标签终端和文件传输。
- 运维/平台工程师：需要管理大量服务器、跳板机、端口转发、命令模板和批量操作。
- 科研/数据用户：需要稳定连接远程 GPU 服务器，上传脚本、查看日志、监控资源。

## 信息架构

```text
SShell
├── Connections
│   ├── Favorites
│   ├── Recent
│   ├── Groups
│   └── Server Profiles
├── Workspace
│   ├── Terminal Tabs
│   ├── SFTP Browser
│   ├── Monitor
│   └── Task Output
├── Tunnels
│   ├── Local Forward
│   ├── Remote Forward
│   └── SOCKS Proxy
├── Scripts
│   ├── Snippets
│   ├── Batch Jobs
│   └── Run History
└── Settings
    ├── Appearance
    ├── Terminal
    ├── Security
    ├── SSH Defaults
    └── Sync & Backup
```

## 主窗口线框

```text
┌──────────────────────────────────────────────────────────────────────────────┐
│ Toolbar: Quick Connect  New Tab  Split  Upload  Search  Command Palette     │
├───────────────┬─────────────────────────────────────────────┬────────────────┤
│ Sidebar       │ Workspace                                   │ Inspector      │
│               │                                             │                │
│ Library       │ ┌─────────────────────────────────────────┐ │ Server Detail  │
│ - Connections │ │ prod-api-01       Online      42 ms     │ │ Host/User/Port │
│ - Favorites   │ └─────────────────────────────────────────┘ │ Auth Method    │
│ - Recent      │                                             │ Tags           │
│ - Tunnels     │ ┌ Tab: Terminal │ Files │ Monitor ───────┐ │                │
│ - Scripts     │ │                                         │ │ Metrics        │
│               │ │ Terminal / SFTP / Monitor surface       │ │ CPU / Memory   │
│ Groups        │ │                                         │ │ Disk / Network │
│ - Production  │ └─────────────────────────────────────────┘ │                │
│ - Research    │                                             │ Quick Commands │
│               │                                             │ Tunnels        │
└───────────────┴─────────────────────────────────────────────┴────────────────┘
```

布局策略：

- 左侧为系统 source-list 风格，不做卡片化侧边栏。
- 中间是主要工作区，终端、文件、监控以标签或分屏方式切换。
- 右侧检查器按需显示，承载服务器详情、资源指标、快捷命令和隧道状态。
- 顶部工具栏使用图标和短标签，重要功能也放进菜单和快捷键。

## MVP 功能边界

第一阶段：

- SwiftUI 原生主窗口、侧边栏、工作区、检查器。
- 连接配置模型：名称、主机、端口、用户、认证方式、分组、标签。
- 模拟终端、模拟 SFTP、模拟监控，用于确认交互和布局。
- App 菜单、工具栏、设置窗口、运行脚本。

第二阶段：

- 接入系统 OpenSSH：优先支持 `~/.ssh/config`、ssh-agent、known_hosts。
- 多标签终端和会话状态恢复。
- 基础 SFTP：目录浏览、上传、下载、拖拽。
- Keychain 保存密码或密钥引用。

第三阶段：

- 端口转发：local、remote、SOCKS。
- 跳板机和代理链路。
- 命令片段、批量执行、任务日志。
- 服务器资源监控。

第四阶段：

- 配置导入导出、iCloud/本地同步。
- 插件接口。
- 更完整的审计日志和团队配置模板。

## 数据模型草案

```text
ServerProfile
- id
- name
- host
- port
- username
- group
- tags
- authMethod
- identityRef
- proxyProfileID
- lastConnectedAt

WorkspaceTab
- id
- serverID
- kind: terminal | files | monitor | task
- title
- workingDirectory
- isPinned

TunnelProfile
- id
- serverID
- type: local | remote | socks
- localHost
- localPort
- remoteHost
- remotePort
- status

CommandSnippet
- id
- title
- command
- scope
- tags
- lastRunAt
```

## 技术架构

```text
App
├── Views
│   ├── Sidebar
│   ├── Workspace
│   ├── Terminal
│   ├── File Browser
│   ├── Monitor
│   └── Inspector
├── Stores
│   └── AppStore
├── Models
│   ├── ServerProfile
│   ├── WorkspaceTab
│   └── CommandSnippet
├── Services
│   ├── SSHClient
│   ├── SFTPClient
│   ├── KeychainVault
│   └── ConnectionRepository
└── Support
    ├── Formatters
    └── Theme
```

建议技术选择：

- UI：SwiftUI，必要时用 AppKit 承载终端和低层窗口行为。
- 终端：优先评估 SwiftTerm 或成熟 PTY/terminal 组件。
- SSH：MVP 可先调用系统 OpenSSH，后续再决定是否引入 SwiftNIO SSH/libssh2。
- 安全：Keychain 存储敏感信息；配置库只保存引用。
- 持久化：SwiftData 或 SQLite，先从本地 JSON/SQLite 过渡。
- 分发：Developer ID 签名和 notarization 优先；Mac App Store 沙盒作为后续评估项。

## macOS 视觉方向

- 使用系统 sidebar、toolbar、sheet、popover 和 settings window。
- 使用系统语义颜色和 materials，自动适配 Light/Dark mode。
- Liquid Glass 方向只用于功能层和系统控件，不用自定义模糊层覆盖整个窗口。
- 终端本体可以保持深色专业界面，但外层导航和检查器应尊重系统主题。
- 色彩仅表达状态：online、offline、warning、error、active tunnel。
- 避免卡片套卡片；重复信息块才用小卡片，半径不超过 8px。

## 关键交互

- `Command+N`：新建快速连接。
- `Command+T`：打开新终端标签。
- `Command+F`：搜索服务器、命令和终端输出。
- `Command+Shift+I`：显示/隐藏检查器。
- `Command+K`：打开命令面板。
- 双击服务器：打开终端。
- 服务器右键：打开文件、复制 SSH 命令、创建隧道、编辑配置。

## 下一步开发顺序

1. 把当前 mock UI 跑通并确认窗口布局。
2. 接入真实连接配置的本地持久化。
3. 接入系统 OpenSSH 的终端会话。
4. 替换 mock 终端为真实终端组件。
5. 增加 SFTP 文件浏览。
6. 增加 Keychain 和密钥管理。
7. 增加隧道与监控。

