# QAs for macOS

QAs 是一款用 SwiftUI 和 AppKit 编写的 macOS 命令管理工具。按项目保存常用命令，在主窗口、右侧抽屉或菜单栏启动和停止任务，在主窗口查看实时日志。

[下载最新源码 ZIP](https://github.com/zhujian-xin/QAs/archive/refs/heads/main.zip) · [查看配置示例](#配置文件说明) · [MIT 许可证](LICENSE)

## 下载与安装

需要 macOS 14 或更高版本，以及包含 `git` 和 `swiftc` 的 Xcode 命令行工具。首次安装工具时，在终端运行以下命令，按系统提示完成安装后再继续。

```bash
xcode-select --install
```

### 用 Git 安装

在准备存放源码的目录中打开终端，执行以下命令。

```bash
git clone https://github.com/zhujian-xin/QAs.git
cd QAs
./scripts/build.sh --install --launch
```

### 用源码 ZIP 安装

下载上方的源码 ZIP，在访达中双击解压。假设解压后的 `QAs-main` 文件夹位于「下载」目录，运行以下命令。如果文件夹位置或名称不同，请将第一行改成实际路径。

```bash
cd "$HOME/Downloads/QAs-main"
bash scripts/build.sh --install --launch
```

两种方式都会在本机编译并执行自检，然后将应用安装到 `~/Applications/QAs.app` 并启动。以后可以在访达中打开应用，或在终端执行 `open "$HOME/Applications/QAs.app"`。

### 更新已安装的版本

先停止正在运行的任务。安装脚本会退出 QAs 并替换应用。使用 Git 安装的用户在原仓库根目录执行以下命令，使用 ZIP 的用户重新下载并按上面的步骤安装。

```bash
git pull --ff-only
./scripts/build.sh --install --launch
```

### 本地试用与打包

在源码根目录执行 `./scripts/build.sh --launch` 可直接启动 `dist/QAs.app`。如需生成同时支持 Apple Silicon 和 Intel 的应用压缩包，执行以下命令，产物为 `dist/QAs-macOS.zip`。

```bash
./scripts/build.sh --universal --zip
```

运行 `./scripts/build.sh --help` 查看全部参数。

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

QAs 将项目和命令保存在以下文件中。手动编辑前请先备份该文件。

```text
~/Library/Application Support/QAs/actions.json
```

可以将下面的示例粘贴到「AI 导入」，选择「智能合并」，然后运行「查看工作目录」。日志会显示 `/tmp` 或 macOS 解析后的 `/private/tmp`。

`path` 是项目根目录的绝对路径，`cwd` 相对于该目录，`.` 表示项目根目录。QAs 通过 `/bin/zsh -lc` 执行 `command`。新增项目和命令时可以省略 `id`，QAs 会自动生成。

```json
{
  "workspaces": [
    {
      "name": "QAs 示例",
      "path": "/tmp",
      "actions": [
        {
          "name": "查看工作目录",
          "cwd": ".",
          "command": "pwd",
          "description": "打印当前工作目录"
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
