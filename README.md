# Switch 助手（SwitchUpdater）

一款专为 **macOS（Apple Silicon / Intel）** 打造的原生 SwiftUI 应用，集成了 **Switch 大气层无污染更新**、**SD 卡 macOS 垃圾清理** 与 **访达风格原生中文 DBI / MTP 文件管理与安装客户端**。

---

## 为什么要写这个工具？

在 macOS 上管理 Nintendo Switch 的 TF 卡和传输文件，长期存在两个典型痛点：

1. **在 Mac 上更新大气层容易黑屏 / 无法启动**
   * macOS Finder 默认文件夹“替换”是整夹删除而不是合并，极易误删原有引导配置与插件。
   * macOS 会向 FAT32 / exFAT 卡内写入大量 `._*`（AppleDouble）和 `.DS_Store` 隐藏文件——甚至连 `FileManager` 在默认枚举时都会将其隐藏——导致 Hekate / Atmosphère 加载补丁或模块时解析崩溃。
   * 复制过程产生的扩展属性（`xattr`）和错误拔卡导致写缓存未落盘，也容易引发引导异常。
2. **Mac 原生不支持 MTP，连 Switch DBI 麻烦**
   * macOS 访达原生不挂载 MTP 设备；常规商业工具较重或收费，而旧工具常因后台 `PTPCamera` / 网盘同步进程抢占 USB 接口，以及 Finder 自动写入隐藏文件/预读探测导致 DBI 卡死或大文件传输中断。

**Switch 助手** 将这两套流程整合为一个原生 macOS 客户端（主体仅约 5 MB），从底层彻底规避 macOS 的文件与 USB 兼容坑。

---

## 核心功能

### 1. 一键无污染更新大气层
* **手动精准检测 SD 卡**：通过「刷新磁盘（`⌘R`）」按需识别 Switch TF 卡（展示容量条、文件系统与 `emuMMC` / `Nintendo` / `大气层` 标签），避免后台轮询干扰；内置 3 种 Switch 储存卡连接方法指引。
* **更新前自动快照与一键回滚**：更新大气层前自动备份旧版 `atmosphere`、`bootloader`、`switch` 等系统文件（排除 `emuMMC` 与 `Nintendo`），新包报错或异常时可随时一键回滚。
* **安全保留策略 + 变更预览**：
  * `emuMMC` 与 `Nintendo` 目录**强制锁定保留**，绝不删改或被更新包覆盖。
  * 自动识别并默认建议保留 `JKSV`（手动存档备份）、`warmboot_mariko`（Mariko 休眠唤醒缓存）等，同时支持自由勾选卡根目录任意目录。
  * 支持额外备份并恢复 `bootloader/hekate_ipl.ini` 与 `atmosphere/hosts`（官方纯净版默认开启，整合包默认关闭）。
  * 更新前弹出**更新计划确认窗**，逐项展示“保留 / 备份恢复 / 清理 / 写入”清单，并拦截系统敏感路径（`/`、`/System`、用户主目录等）。
* **三种更新来源**：
  * **在线整合包（内置 6 个中文及热门源，支持扩展）**
  * **本地整合包**：支持拖拽 `.zip` / `.7z` / `.rar` 压缩包或已解压文件夹，自动剥离外层“套娃”目录。
  * **官方纯净三件套**：直接从 GitHub 拉取 `Atmosphere-NX/Atmosphere`（含 `fusee.bin`）与 `CTCaer/hekate` 最新版并自动合并，可选将 Hekate 主程序复制为根目录 `payload.bin`。
* **macOS 防踩坑清理流水线**：
  * 原始字节无属性写入，部署后通过 POSIX `opendir` / `readdir` 底层遍历全卡清除 `._*`、`.DS_Store`、`__MACOSX`、`.Trashes`、`.Spotlight-V100` 等垃圾文件（不依赖会被系统隐藏过滤的 `FileManager`）。
  * 执行 `dot_clean -m`、`xattr -cr`（仅作用于 CFW 目录，不干扰 `Nintendo`/`emuMMC`）、`sync` 刷盘，并支持一键安全推出 SD 卡。

### 2. 访达风格原生中文 DBI / MTP 文件管理客户端
基于 **SwiftUI + Go `go-mtpx` + 静态链接 `libusb-1.0`** 实现（独立子进程 `switch-mtp-helper`）：
* **类访达（Finder）交互体验**：
  * 原生多列表格视图（名称 / 大小 / 类型 / 修改日期，支持点击表头排序）。
  * 支持 **`⌘A` 全选**、`Shift` 连选、`⌘` 多选、面包屑路径跳转、当前目录实时筛选、双击打开文件夹/下载、右键菜单与键盘快捷键（`⌫` 批量删除、`⇧⌘N` 新建文件夹、`⌘R` 刷新）。
* **批量操作稳定性优化**：
  * 底层采用目录 ObjectID 缓存与同目录文件索引缓存，**批量导入几十/上百个文件时无需反复遍历树状路径**，避免 DBI 卡顿。
  * 采用严格串行 FIFO 命令队列与独立串口行读取线程，**连续快速删除或批量删除（`rmBatch`）不锁死**。
* **USB 抢占进程检测与释放**：自动扫描 `PTPCamera`、旧版 `Android File Transfer`、Dropbox、Google Drive、OneDrive 等可能占用 USB 的进程，支持一键结束占用。
* **针对 Switch DBI 的专门适配**：
  * 自动识别 DBI 虚拟安装分区（如 `MicroSD install`、`NAND install`、`Installed games`）。
  * 严格过滤 `.DS_Store` 与 `._*` 隐藏文件，绝不发送给 DBI。
  * 浏览目录使用非递归单层请求，禁用预读探测；传输超时提升至 `60s`，支持 `>4GB` 大文件流式安装。
  * 支持队列管理、实时速率（`MB/s`）显示，以及**安全取消传输（即时中止并重置 USB/DBI 会话）**。

### 3. Switch 主题中心（带缩略图、本地导入与 SD / MTP 双通道一键部署）
* **内置 5 大 Themezer 实时源**：接入 **Themezer 热门主题包**、**Themezer 近期流行趋势**、**Themezer 最新发布主题包**、**Themezer 最多收藏精选** 与 **Themezer 单页主题库**（支持按主界面/锁屏/系统设置等页面过滤），支持网格缩略图预览与分页搜索，也可通过 `theme_sources.json` 自定义添加 Themezer Hex ID 集合或直链主题源。
* **本地主题导入**：支持从 Finder 选择或直接拖拽本地 `.nxtheme` 单页文件、`.zip` / `.7z` / `.rar` 主题压缩包或解压后的主题文件夹。
* **SD 卡 / USB MTP 双通道一键安装**：下载或导入的主题自动清除 Mac 隐藏垃圾（`._*` / `.DS_Store`）后，既可一键写入 SD 卡 `/themes/`，也可直接通过 **USB DBI MTP** 部署到 Switch。
* **NXThemesInstaller 部署**：支持一键获取官方最新版 `NXThemesInstaller.nro` 并直接安装到 SD 卡 `/switch/` 目录，或通过 **MTP** 一键部署到 Switch。

### 4. 诊断、备份与清理工具箱
* **开机报错 Crash Report 智能诊断**：自动读取 `/atmosphere/crash_reports/` 与 `/atmosphere/fatal_reports/`，识别常见崩溃 `Program ID`（如旧主题 `0100000000001000`、旧版 `MissionControl`、`nx-ovlloader` 等）与 `toolbox.json` 插件名，支持一键禁用或移除冲突模块。
* **系统快照回滚** & **一键清理 Mac 隐藏垃圾** & Hekate `Fix Archive Bit` 操作步骤指引。

### 5. 内置 MCP Server（让大模型直接操作 Switch 助手）
应用内打包了标准 **MCP (Model Context Protocol) JSON-RPC 2.0 stdio** 服务端 `switch-helper-mcp`（位于 `/Applications/Switch 助手.app/Contents/MacOS/switch-helper-mcp`），暴露 16 个工具供 Claude Desktop、Cursor、Antigravity 等 AI 客户端直接调用（扫描 SD 卡、清理垃圾、崩溃诊断、快照备份/回滚、搜索安装主题、本地更新大气层、USB DBI/MTP 传输等），可在 App 内「MCP 服务」页面一键复制接入配置并自检握手。

---

## 内置整合包来源

| 序号 | 名称 | 语言 | 来源方式 | 说明 |
| :---: | :--- | :---: | :--- | :--- |
| 1（置顶） | **Hahappify 整合包（nswiki 国内直链）** | 中文 | 国内高速直链 (`.zip`) | B 站 UP 主 Hahappify 维护的中文整合包，关联使用说明文档 |
| 2 | **Atmosphere-Stable（中文稳定版）** | 中文 | GitHub (`rumla3434/Atmosphere-Stable`) | 内置中文 Hekate、DBI、Tesla 与常用插件（`.7z`） |
| 3 | **Atmosphere-AIO（中文全功能包）** | 中文 | GitHub (`zghenhen/Atmosphere-AIO`) | 整合汉化 Hekate、DBI 汉化版、Sphaira 等（`.7z`） |
| 4 | **SwitchScript（中文自动整合包）** | 中文 | GitHub (`huangqian8/SwitchScript`) | 提供 `ldn_mitm` 与 `roomcircuit` 分支可选（`.zip`） |
| 5 | **RoastDuck 烤鸭整合包（纯净整合）** | 中文 | GitHub (`sskyNS/RoastDuck-CFWPack`) | 跟进官方的中文纯净兼容整合包（`.zip`） |
| 6 | **HATS（国际全套整合包）** | 英文/通用 | GitHub (`sthetix/HATS`) | Sthetix 维护的知名全套整合包（`.zip`） |

> 提示：可选填写的「GitHub 加速前缀」仅作用于 GitHub 来源，不会改写 `nswiki.cn` 等国内直链地址。

---

## 如何自行新增整合包来源

### 方式一：在 App 界面内新增（推荐）
1. 打开 **「一键更新」→「在线整合包」**，点击 **「新增来源」**。
2. 选择来源类型：
   * **GitHub Releases 仓库**：填写 `owner/repo`（或完整 GitHub 仓库 URL），可选填写附件关键字（如 `.zip`、`.7z`、`ldn_mitm`）。
   * **直接下载链接**：填写任意 `.zip` 或 `.7z` 压缩包直链。
3. 保存后立即生效。

### 方式二：直接编辑配置文件 `sources.json`
配置文件路径：`~/Library/Application Support/SwitchUpdater/sources.json`（可在 App 内点击「管理配置 → 打开 sources.json 所在目录」直接定位）。

#### 字段说明
| 字段 | 类型 | 必填 | 说明 |
| :--- | :--- | :---: | :--- |
| `id` | `string` | 是 | 唯一标识符（英文/数字/短横线） |
| `name` | `string` | 是 | 界面展示名称 |
| `description` | `string` | 是 | 来源说明 |
| `languageTag` | `string` | 是 | 语言标签，如 `"中文"`、`"英文"` |
| `kind` | `string` | 是 | `"githubRelease"` 或 `"directArchiveURL"` |
| `owner` / `repo` | `string?` | GitHub 源必填 | GitHub 仓库作者与仓库名 |
| `assetKeyword` | `string?` | 否 | 附件文件名关键字过滤；留空则自动匹配 `.zip` / `.7z` / `.rar` |
| `directURL` | `string?` | 直链源必填 | 压缩包直链 URL |
| `homepageURL` | `string?` | 否 | 主页或说明文档链接 |
| `includePreReleases` | `bool` | 否 | 是否包含 GitHub Pre-release 预发布版 |
| `isBuiltIn` | `bool` | 是 | 自定义来源请填 `false` |

#### 示例配置
```json
{
  "id": "my-custom-pack",
  "name": "我的自定义中文整合包",
  "description": "个人常用的精选插件包",
  "languageTag": "中文",
  "kind": "githubRelease",
  "owner": "your-github-name",
  "repo": "your-pack-repo",
  "assetKeyword": ".zip",
  "directURL": null,
  "homepageURL": "https://github.com/your-github-name/your-pack-repo",
  "includePreReleases": true,
  "isBuiltIn": false
}
```
保存后在 App 内点击 **「管理配置 → 重新从磁盘加载配置」** 即可生效。

### 自定义主题源 (`theme_sources.json`)
主题源配置文件位于 `~/Library/Application Support/SwitchUpdater/theme_sources.json`，支持以下 `kind`：
* `themezerPopularPacks` / `themezerTrendingPacks` / `themezerLatestPacks` / `themezerMostSavedPacks` / `themezerSingleThemes`：Themezer GraphQL 实时源
* `themezerHexList`：指定多个 Themezer 主题/包 Hex ID（`hexIds` 数组）组成合集
* `directThemeArchive`：任意 `.zip` / `.7z` / `.rar` / `.nxtheme` 直链主题（配合 `directURL` 与可选 `thumbnailURL`）

---

## MCP Server 接入示例（AI 客户端）

在 Claude Desktop、Cursor 或 Antigravity 的 MCP 配置中添加以下 stdio 服务条目（也可在 App 内「MCP 服务」页面一键复制并自检）：

```json
{
  "mcpServers": {
    "switch-helper": {
      "command": "/Applications/Switch 助手.app/Contents/MacOS/switch-helper-mcp",
      "args": []
    }
  }
}
```

提供 `scan_sd_cards`、`clean_sd_junk`、`diagnose_crash_reports`、`create_snapshot` / `restore_snapshot`、`search_switch_themes`、`install_switch_theme`、`install_nxthemes_installer`、`update_atmosphere_from_local`、`mtp_connect_and_list`、`mtp_upload_files` 等 16 个工具。

---

## 环境要求与从源码构建

### 运行环境要求
* **系统要求**：macOS 14.0 (Sonoma) 及以上（支持 Apple Silicon 与 Intel）。
* **解压 `.7z` / `.rar` 整合包**：若下载 `.7z` 或 `.rar` 格式整合包，建议安装 `unar` 或 `7zip`：
  ```bash
  brew install unar
  ```

### 从源码编译打包（开发者）
依赖：Xcode Command Line Tools（Swift 5.10+）、Go（1.21+）、Homebrew `libusb`（`brew install libusb`）。

```bash
# 1. 运行单元测试
swift test -Xswiftc -load-plugin-library -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib

# 2. 编译 Release 版本并打包为 .app（自动静态链接 libusb 与生成图标）
./scripts/build_app.sh

# 3. 安装到应用程序目录
rm -rf "/Applications/Switch 助手.app"
ditto "dist/Switch 助手.app" "/Applications/Switch 助手.app"
```

---

## 项目结构

```text
SwitchUpdater/
├── Package.swift                      # SwiftPM 配置（Core / App / SwitchHelperMCP / Tests）
├── Sources/
│   ├── SwitchUpdaterCore/             # 核心业务逻辑与服务层
│   │   ├── Models.swift               # 卷信息、更新计划、发布信息与错误模型
│   │   ├── SDCardService.swift        # 卷扫描、安全路径校验、保留策略与安全推出
│   │   ├── DirectoryCleaner.swift     # POSIX 底层 ._* / .DS_Store / 垃圾清理器
│   │   ├── PackagePreparationService.swift # 多格式解压、防套娃目录剥离与暂存清理
│   │   ├── GitHubReleaseService.swift # GitHub Releases API、直链下载与镜像控制
│   │   ├── PackSourceStore.swift      # 内置与自定义整合包源持久化管理
│   │   ├── DeploymentService.swift    # 更新计划预览、子配置备份恢复与部署流水线
│   │   ├── SnapshotService.swift      # 更新前自动系统快照备份与一键回滚
│   │   ├── CrashReportService.swift   # 大气层崩溃日志解析与冲突模块诊断禁用
│   │   ├── ThemeService.swift         # Themezer GraphQL 主题源、缩略图、本地导入与部署
│   │   ├── MtpService.swift           # Go MTP 守护进程通信与 USB 冲突进程管理
│   │   └── ProcessRunner.swift        # 异步子进程执行封装
│   ├── SwitchUpdaterApp/              # 原生 macOS SwiftUI 客户端
│   │   ├── SwitchUpdaterApp.swift
│   │   ├── AppViewModel.swift
│   │   └── ContentView.swift
│   └── SwitchHelperMCP/               # 标准 MCP JSON-RPC 2.0 stdio 服务端（16 个工具）
│       └── main.swift
├── MtpHelper/                         # 基于 go-mtpx + libusb 的轻量 MTP 后台服务
│   ├── go.mod
│   └── main.go
├── Tests/SwitchUpdaterTests/          # 核心单元测试
├── assets/icon_raw.jpg                # 应用图标原画
└── scripts/build_app.sh               # Release 编译、图标裁剪与 .app 签名脚本
```

---

## 免责声明与注意事项

* 本工具仅用于方便 Nintendo Switch 玩家在 macOS 环境下管理自制系统文件与备份数据，**不提供任何游戏本体或版权内容**。
* 虽然更新前强制锁定保留 `emuMMC` 与 `Nintendo` 目录并提供了计划二次确认，仍建议在跨大版本升级系统固件前做好重要存档备份。
* 若在更新后偶发目录标志位异常，可进入 Switch 的 `Hekate → Tools → Arch bit • RCM • Touch → Fix Archive Bit` 修复。
