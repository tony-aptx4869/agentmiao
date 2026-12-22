# AgentMiao

[简体中文](README_zh-cn.md)

A lightweight macOS menu-bar app that watches your [WorkBuddy](https://www.workbuddy.cn) AI agent sessions in real time and pushes their state to any HTTP endpoint you configure.

The name: **Agent** + **Miao** (喵, "meow") — a cat that keeps an eye on your agents. Simplified Chinese name: 盯gent喵.

## Features

- **Menu-bar resident** — runs as an agent app (no Dock icon); closing windows never quits it
- **Real-time state detection** — three states with colored cat-face icons:
  - 🟢 **WORKING** — the agent is generating output / running tools
  - 🔵 **AVAILABLE** — the agent is idle
  - 🟡 **QUESTION** — the agent is waiting for you: an open question card (detected from the session transcript) **or** a pending file-safety approval dialog (detected from the audit spool)
- **Multi-session aggregation** — tracks all WorkBuddy sessions in parallel; any waiting question wins, then any working session, otherwise idle
- **Multiple webhook requests** — add, edit, and delete independent requests. Each has its own URL, method (POST / PUT / GET / DELETE), headers, body, icon scheme, bound states, trigger mode, and optional heartbeat interval:
  - Bound states accept multiple values. At least one is required.
  - Trigger mode: state change, heartbeat, or both.
  - A request without its own heartbeat interval uses the global interval.
  - Common headers from the Headers tab apply to every request. Request headers override common headers with the same name.
- **Icon schemes** — define any number of schemes. Each scheme provides the three `{{state_icon}}` values for WORKING, AVAILABLE, and QUESTION. The menu-bar cat icons are fixed and are not affected by schemes.
- **Placeholders** in body and header values:
  - `{{state}}` — `WORKING` / `AVAILABLE` / `QUESTION`
  - `{{state_icon}}` — value from the request's selected scheme
  - `{{timestamp}}` — `YYYY-MM-DD HH:mm:ss` in system time zone
  - `{{session_id}}`, `{{message}}`
- **API relay** — optional Relay tab with data sources and relay tasks:
  - Data sources poll any JSON endpoint on a configurable interval and per-source timeout (seconds, default 15). A successful response is kept only in memory as the latest snapshot; failures keep the old snapshot but block linked tasks from sending stale data.
  - Options: HTTP method, apiKey (usable only as `{{@apiKey}}` inside that source's headers), headers, `extractPath`, `successCondition`, and result trimming (`trimPath`, `trimMaxItems`, `trimKeepFields`) to cap arrays and keep selected fields.
  - Outgoing data-source requests default to `Accept-Language: en`; a source header named `Accept-Language` overrides it. Other headers come from URLSession defaults (`User-Agent`, `Accept`, `Accept-Encoding`, `Connection`), plus whatever is configured on the source.
  - Relay tasks render a body template from linked source variables on their heartbeat and send JSON; `Content-Type: application/json` is added by default unless the task sets its own.
  - Exponential backoff (up to 15 minutes) on 429, timeout, and network errors; 401/403 stop automatic polling until the config changes or the source is triggered manually.
- **Push control** — master push switch in both the menu and Settings, plus a configurable global heartbeat interval
- **Logging** — OSLog + daily rotating log files (`~/Library/Logs/AgentMiao/`, 7-day retention): UI actions, setting changes (old → new), every push with compact JSON body, and all state transitions
- **Internationalized** — English and Simplified Chinese, ready for more languages via String Catalogs

## How it works

```
WorkBuddy hooks ──> hook_report.sh ──> ~/.workbuddy/status-monitor/sessions/<id>.json
                                                            │
transcript (.jsonl) ──> TranscriptWatcher (pending question?)   ▼
audit spool (.jsonl) ──> AuditWatcher (pending approval?)   AgentMiao aggregates ──> menu-bar icon + HTTP push
```

1. **Hooks** (`UserPromptSubmit`, `Stop`, `SessionEnd`, `Pre/PostToolUse`) run `hook_report.sh`, which records each session's state in its own file. `SessionEnd` removes the file. Files untouched for 30 minutes are treated as dead.
2. **Transcript tailing** — desktop WorkBuddy fires `AskUserQuestion` hooks only after you answer, so AgentMiao tails each session's transcript JSONL and detects a `function_call` without its `function_call_result` to know a question card is open.
3. **Audit tailing** — `AuditWatcher` (independent module) tails `~/.workbuddy/audit-log/spool/*.jsonl` and pairs `file-safety.needs-approval` with the resolving event (`approved` / `auto-approved`, …) by `toolCallId`. Entries older than 30 minutes are treated as orphaned. Note: sandbox-escalation approvals write nothing until you decide, so they cannot be detected.
4. **Aggregation** — any pending question or approval → 🟡; else any working session → 🟢; else 🔵. File-safety approval events carry their `sessionId`, so the matching session becomes QUESTION.
5. **Request dispatch** — `RequestScheduler` sends every enabled request whose bound states include the current state and whose trigger mode matches the event. Heartbeats use each request's interval, or the global interval when unset.

## Installation

1. Download the DMG for your Mac from Releases (`arm64` or `x64`)
2. Drag **AgentMiao.app** to **Applications**
3. The app is not notarized: **right-click → Open** the first time, or allow it in System Settings → Privacy & Security
4. Hooks are installed automatically on first launch. The menu item **Install/Update WorkBuddy Hooks…** remains available and backs up `~/.workbuddy/settings.json` before modifying it.
5. Open **Settings**, add requests in the **Requests** tab, configure common headers in the **Headers** tab, and (optionally) set up data sources and relay tasks in the **Relay** tab

## Build from source

Requirements: Xcode 16+ (developed with Xcode 27), macOS 14+. The deployment target is macOS 14.0.

```bash
git clone <your-repo-url>
cd AgentMiao
xcodebuild -project AgentMiao.xcodeproj -scheme AgentMiao \
  -configuration Release CODE_SIGNING_ALLOWED=NO build
```

Or open `AgentMiao.xcodeproj` in Xcode and press ⌘R.

## Configuration reference

| Item | Location |
|---|---|
| App settings (requests, icon schemes, common headers, heartbeat, push switch, relay config) | `~/Library/Preferences/vip.aptx4869.agentmiao.plist` |
| Per-session state files | `~/.workbuddy/status-monitor/sessions/` |
| Hook reporter script | `~/.workbuddy/status-monitor/hook_report.sh` |
| WorkBuddy hooks registration | `~/.workbuddy/settings.json` |
| Logs (includes relay fetch/send status and redacted errors; never payloads or secrets) | `~/Library/Logs/AgentMiao/AgentMiao-YYYY-MM-DD.log` (also in Console.app, subsystem `vip.aptx4869.agentmiao`) |

## Internationalization

UI strings live in `AgentMiao/Localizable.xcstrings` (source language: English; `zh-Hans` included). The app display name is localized in `AgentMiao/InfoPlist.xcstrings` (盯gent喵 for Simplified Chinese). To add a language, open either catalog in Xcode and add yours.

## License

See [LICENSE](LICENSE).
