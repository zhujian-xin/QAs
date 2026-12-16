# QAs for macOS

一个轻量、原生、零外部依赖的 macOS 开发者本地命令管理与实时日志工具（基于 SwiftUI + AppKit，单文件核心实现）。

用于集中管理多个本地项目的 `dev`、`build`、`test`、后端服务或脚本命令，支持一键启停/重启、实时日志查看、菜单栏快捷面板、贴边右侧抽屉、主题配色切换以及 **AI 快捷导入配置**。

## 核心特性

- **原生轻量**：纯 SwiftUI + AppKit，无 Electron、无第三方依赖，秒开低占用。
- **多项目管理与实时日志**：按项目分组折叠/展开命令，一键启动、停止、重启，实时流式查看并复制/清空终端输出，自动剥离 ANSI 控制符并记录运行时长（侧边栏紧凑时长 + 详情页与悬停完整时长）。
- **双窗口形态**：
  - **独立窗口模式**：标准 macOS 窗口，适合并排查看日志；
  - **右侧抽屉模式**：光标触碰屏幕右边缘自动呼出、点击外部自动失焦收起，点击图钉可置顶保持展开。
- **菜单栏快捷面板**：点击顶部状态栏图标，无需切换当前窗口即可随时启停任意项目服务，查看运行中任务数。
- **主题配色系统**：内置 6 套业界常用主题色（默认经典蓝 `#2563EB`、极光靛、翡翠青、森林绿、琥珀橙、玫瑰红），支持系统原生取色器自定义任意颜色并自动计算文字对比度。
- **AI 快捷配置 & 热更新**：
  - 内置「AI 快捷导入」弹窗：一键复制标准提示词发给任意 AI（ChatGPT / Claude / DeepSeek / Cursor 等），粘贴返回的 JSON 预览并支持「智能合并」或「覆盖全部配置」（覆盖前自动备份旧配置，最多保留 10 份并支持弹窗内一键恢复）；
  - 监听本地 `actions.json` 变更自动热重载，附带 [Agent Skill](skills/qas-setup/SKILL.md)，本地 AI 编程助手可直接写入配置实时生效。
- **新手引导教程**：首次启动自动引导，随时可点击右上角 `？` 重新查看。

## 环境要求

- macOS 14.0+（Sonoma 及以上）
- Xcode Command Line Tools（用于从源码编译，可通过 `xcode-select --install` 安装）

## 快速开始

### 方式一：从源码一键编译并安装（推荐）

```bash
git clone https://github.com/<your-username>/QAs.git
cd QAs
chmod +x scripts/build.sh

# 编译、运行自检、安装到 ~/Applications 并启动
./scripts/build.sh --install --launch
```

### 方式二：打包通用二进制 / 发布压缩包

```bash
# 构建 Apple Silicon + Intel 通用二进制并生成 dist/QAs-macOS.zip
./scripts/build.sh --universal --zip
```

> **提示（macOS 首次打开未公证应用）**：如果你从 GitHub Releases 直接下载预编译 `.app` 并遇到「无法验证开发者 / 已损坏」提示，可在终端执行以下命令解除隔离属性后重新打开：
> ```bash
> xattr -cr "/Applications/QAs.app"
> ```

## 使用 AI 快速配置项目与命令

### 1. 适用所有用户与任意 AI：应用内「AI 快捷导入」
1. 点击主窗口左下角 **「AI 导入」** 按钮；
2. 点击 **「复制提示词」**，发给任意 AI 并附上你的项目目录或 `package.json` / `Makefile`；
3. 将 AI 返回的 JSON（支持直接粘贴带 Markdown 代码块的整段回复）粘贴进输入框，确认预览无误后选择**智能合并（推荐）**或**覆盖全部配置**一键导入；
4. 若选择**覆盖全部配置**，应用会自动把被覆盖前的配置备份至 `~/Library/Application Support/QAs/backups/`（最多保留最近 10 份），下次打开「AI 导入」时顶部会显示 **「恢复备份」** 入口可一键回滚。

### 2. 适用本地 Coding Agent：附带 Skill
仓库内已提供 [`skills/qas-setup/SKILL.md`](skills/qas-setup/SKILL.md)。安装到你的 Agent Skill 目录后，在任意代码仓库中直接说：
> 「帮我把这个项目的常用启动和构建命令配置到 QAs」

Agent 会自动扫描仓库脚本并写入配置文件，QAs 会通过目录监听自动热更新，无需重启。

## 配置文件说明

所有项目与命令配置以纯文本 JSON 保存在：

```text
~/Library/Application Support/QAs/actions.json
```

```json
{
  "workspaces": [
    {
      "id": "550e8400-e29b-41d4-a716-446655440000",
      "name": "my-web-app",
      "path": "/Users/you/projects/my-web-app",
      "actions": [
        {
          "id": "550e8400-e29b-41d4-a716-446655440001",
          "name": "dev",
          "cwd": ".",
          "command": "npm run dev",
          "description": "启动本地开发服务器"
        }
      ]
    }
  ]
}
```

## 目录结构

```text
QAs/
├── main.swift                           # 应用全部 SwiftUI + AppKit 源码
├── Resources/
│   ├── AppIcon.icns                     # 应用图标
│   ├── MenuBarIcon.png                  # 菜单栏单色模板图标 (1x)
│   ├── MenuBarIcon@2x.png               # 菜单栏单色模板图标 (2x Retina)
│   └── Info.plist                       # Bundle 信息配置
├── scripts/
│   └── build.sh                         # 一键编译、自检、安装与打包脚本
├── skills/
│   └── qas-setup/SKILL.md               # AI Agent 自动配置技能
├── LICENSE                              # MIT 开源协议
└── README.md
```

## License

[MIT](LICENSE)
