# 盯gent喵（AgentMiao）

[English](README.md)

一个轻量级 macOS 菜单栏应用，实时监控你的 [WorkBuddy](https://www.workbuddy.cn) AI 会话工作状态，并将状态推送到你指定的 HTTP 地址。

名字由来：**Agent** + **Miao**（喵）——一只替你盯着 AI 干活的猫。

## 功能特性

- **菜单栏常驻** —— Agent 应用（无 Dock 图标），关闭窗口不会退出
- **实时状态检测** —— 三种状态，对应不同颜色的猫脸图标：
  - 🟢 **WORKING** —— Agent 正在输出 / 调用工具
  - 🔵 **AVAILABLE** —— Agent 空闲
  - 🟡 **QUESTION** —— Agent 正在等待你：问题卡片待回答（通过会话 transcript 实时检测）**或**文件安全审批弹窗待处理（通过审计 spool 实时检测）
- **多会话聚合** —— 并行跟踪所有 WorkBuddy 会话：任一会话有待答问题则 🟡，否则任一会话工作则 🟢，全部空闲则 🔵
- **多条 Webhook 请求** —— 自由添加、编辑、删除请求。每条请求独立配置 URL、HTTP 方法（POST / PUT / GET / DELETE）、Headers、Body、图标方案、绑定状态、发送条件和心跳间隔：
  - 绑定状态可多选，至少选择一项。
  - 发送条件：状态触发、心跳、触发+心跳。
  - 请求未设置心跳间隔时使用通用心跳间隔。
  - “请求头”页签中的公共请求头会应用到每条请求。同名 Header 由请求内配置覆盖。
- **图标方案** —— 可定义任意多套方案。每套方案提供 WORKING、AVAILABLE、QUESTION 三个 `{{state_icon}}` 值。菜单栏猫脸图标固定，不受图标方案影响。
- **占位符** 可用于 Body 和 Header 值：
  - `{{state}}` —— `WORKING` / `AVAILABLE` / `QUESTION`
  - `{{state_icon}}` —— 请求所选图标方案中的当前状态值
  - `{{timestamp}}` —— 系统时区 `YYYY-MM-DD HH:mm:ss`
  - `{{session_id}}`、`{{message}}`
- **API 中转站** —— 设置中的“中转”页签可选启用，包含数据源与中转任务：
  - 数据源按可配置间隔拉取任意 JSON 接口，可为每个数据源单独配置请求超时（秒，默认 15）。成功响应只在内存中保留最近一次快照；拉取失败时保留旧快照，但关联任务不会发送过期数据。
  - 可配置 HTTP 方法、apiKey（仅可在该数据源 Header 中以 `{{@apiKey}}` 引用）、Headers、`extractPath`、`successCondition`，以及结果裁剪（`trimPath` / `trimMaxItems` / `trimKeepFields`，限制数组条数并只保留指定字段）。
  - 数据源请求默认固定发送 `Accept-Language: en`；若数据源 Header 中自定义了 `Accept-Language`，以自定义值为准。其余默认 Header 由 URLSession 提供（`User-Agent`、`Accept`、`Accept-Encoding`、`Connection`），再加上数据源配置的 Header。
  - 中转任务按心跳取关联数据源的快照，渲染 Body 模板并以 JSON 发送；任务未显式设置 `Content-Type` 时默认发送 `application/json`。
  - 429、超时和网络错误触发指数退避（上限 15 分钟）；401 / 403 停止自动轮询，直到修改配置或手动触发。
- **推送控制** —— 菜单和设置中均有总开关，可配置通用心跳间隔
- **日志** —— OSLog + 按天轮转的日志文件（`~/Library/Logs/AgentMiao/`，保留 7 天）：记录界面操作、设置变更（旧值 → 新值）、每次推送（紧凑 JSON）及全部状态转换
- **国际化** —— 支持 English 与简体中文，可通过 String Catalog 自行添加更多语言

## 工作原理

```
WorkBuddy hooks ──> hook_report.sh ──> ~/.workbuddy/status-monitor/sessions/<id>.json
                                                            │
transcript (.jsonl) ──> TranscriptWatcher（待答问题检测）      ▼
audit spool (.jsonl) ──> AuditWatcher（待审批检测）      AgentMiao 聚合状态 ──> 菜单栏图标 + HTTP 推送
```

1. **Hooks**（`UserPromptSubmit`、`Stop`、`SessionEnd`、`Pre/PostToolUse`）调用 `hook_report.sh`，将各会话状态写入独立文件；`SessionEnd` 删除对应文件；超过 30 分钟未更新的文件判定为已退出。
2. **Transcript 监听** —— 桌面版 WorkBuddy 只在你作答后才触发 `AskUserQuestion` 的 hooks，因此 AgentMiao 直接尾随每个会话的 transcript JSONL，用"有 `function_call` 无 `function_call_result`"判断问题卡片正等待回答。
3. **审计监听** —— `AuditWatcher`（独立模块）尾随 `~/.workbuddy/audit-log/spool/*.jsonl`，按 `toolCallId` 配对 `file-safety.needs-approval` 与其解除事件（`approved` / `auto-approved` 等）；超过 30 分钟未解除的判为孤儿。注意：沙箱提权审批在你做出决定前不会写入任何记录，无法检测。
4. **聚合** —— 有待答问题或待审批 → 🟡；否则有会话工作 → 🟢；否则 🔵。文件审批事件带 `sessionId`，对应会话会变为 QUESTION。
5. **请求调度** —— `RequestScheduler` 筛选绑定状态包含当前状态、且触发方式匹配当前事件的请求并发送。心跳使用每条请求自己的间隔，未设置时使用通用间隔。



## 安装

1. 从 Releases 下载对应架构的 DMG（`arm64` 或 `x64`）
2. 将 **AgentMiao.app** 拖入 **Applications（应用程序）**
3. 应用未公证：首次**右键 → 打开**，或在 系统设置 → 隐私与安全性 中允许
4. hooks 会在首次启动时自动安装。菜单栏 **Install/Update WorkBuddy Hooks…** 仍可手动使用，修改前会自动备份 `~/.workbuddy/settings.json`
5. 打开 **设置**，在“请求列表”页签添加请求，在“请求头”页签配置公共请求头；如需 API 中转，在“中转”页签配置数据源与中转任务

## 从源码构建

要求：Xcode 16+（使用 Xcode 27 开发），macOS 14+。工程部署目标为 macOS 14.0。

```bash
git clone <你的仓库地址>
cd AgentMiao
xcodebuild -project AgentMiao.xcodeproj -scheme AgentMiao \
  -configuration Release CODE_SIGNING_ALLOWED=NO build
```

或用 Xcode 打开 `AgentMiao.xcodeproj` 按 ⌘R。

## 配置位置一览

| 项目                                   | 位置                                                                                                   |
| ------------------------------------ | ---------------------------------------------------------------------------------------------------- |
| 应用设置（请求列表、图标方案、公共请求头、心跳、推送开关、中转配置；中转快照仅在内存，不落盘） | `~/Library/Preferences/vip.aptx4869.agentmiao.plist`                                                 |
| 各会话状态文件                              | `~/.workbuddy/status-monitor/sessions/`                                                              |
| Hook 上报脚本                            | `~/.workbuddy/status-monitor/hook_report.sh`                                                         |
| WorkBuddy hooks 注册                   | `~/.workbuddy/settings.json`                                                                         |
| 日志（含中转拉取/发送状态与脱敏错误，不记录 payload 与密钥） | `~/Library/Logs/AgentMiao/AgentMiao-YYYY-MM-DD.log`（亦可在「控制台」按 subsystem `vip.aptx4869.agentmiao` 过滤） |

## 国际化

界面文案在 `AgentMiao/Localizable.xcstrings`（源语言 English，含简体中文）；应用显示名在 `AgentMiao/InfoPlist.xcstrings`（简体中文为"盯gent喵"）。添加新语言：在 Xcode 中打开对应 catalog 添加即可。

## 开源协议

见 [LICENSE](LICENSE)。
