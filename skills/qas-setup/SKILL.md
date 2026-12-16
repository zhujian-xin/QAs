---
name: qas-setup
description: 扫描当前本地项目（package.json、Makefile、go.mod、pubspec.yaml、Cargo.toml 等）的常用开发、构建、测试命令，直接写入或合并到 macOS QAs 配置文件（~/Library/Application Support/QAs/actions.json），实现零手工配置与实时热更新。触发词：配置 QAs、把当前项目加到 QAs、导入命令到 QAs、生成 QAs 配置。
---

# QAs 自动配置技能

当用户希望把当前项目或指定目录的常用命令快速添加到 macOS 应用 **QAs** 时，按以下流程执行。

## 配置文件位置与结构

QAs 的本地配置文件位于：
`~/Library/Application Support/QAs/actions.json`

QAs 会自动监听该目录变更，写入后无需重启应用即可实时热更新。

配置字段说明（写入时将示例值替换为项目实际值）

```json
{
  "workspaces": [
    {
      "id": "UUID 字符串（新增时生成标准 UUID）",
      "name": "项目显示名称",
      "path": "/项目根目录绝对路径",
      "actions": [
        {
          "id": "UUID 字符串",
          "name": "命令简称（如 dev、build、test）",
          "cwd": "相对项目根目录的工作目录，根目录填 .",
          "command": "实际在 zsh 中执行的终端命令",
          "description": "简短中文说明（选填）"
        }
      ]
    }
  ]
}
```

## 执行步骤

1. **扫描目标项目**：
   - 识别项目根目录绝对路径 `path` 与项目名称 `name`。
   - 检查常见脚本来源：`package.json`（含 monorepo 子包 `packages/*/package.json`、`apps/*/package.json`）、`Makefile`、`justfile`、`go.mod`、`pubspec.yaml`、`Cargo.toml`、`pyproject.toml`、`README.md`。
   - 仅挑选高频、有价值的命令（开发启动、联调、构建、测试、代码检查），避免把内部辅助 hook（如 `postinstall`、`prepare`）全部堆进去。

2. **读取现有配置并智能合并（严禁直接覆盖丢数据）**：
   - 若 `~/Library/Application Support/QAs/actions.json` 不存在，先创建目录并初始化 `{"workspaces": []}`。
   - 若已存在：
     - 按标准化后的 `path` 匹配已有项目；
     - 已有项目保留原 `id` 与其他未冲突命令，同名命令仅在用户确认或命令明显失效时更新；
     - 新增项目和新增命令生成唯一 UUID 作为 `id`，`cwd` 默认 `"."`。

3. **校验与写入**：
   - 确认每个项目的 `path` 为已存在的绝对目录，逐条检查 `cwd` 相对于项目根目录解析后指向有效目录，且 `command` 非空。QAs 使用 `/bin/zsh -lc` 执行命令。
   - 使用原子方式写回格式化后的 UTF-8 JSON（2 空格缩进，不转义 `/`）。
   - 向用户汇报新增/更新了哪些项目与命令名称，提醒可在 QAs 中直接点击启动。
