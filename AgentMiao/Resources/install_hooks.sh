#!/bin/bash
# install_hooks.sh
# Installs hook_report.sh into ~/.workbuddy/status-monitor/ and registers
# WorkBuddy hooks in ~/.workbuddy/settings.json (idempotent, with backup).
#
# State mapping:
#   UserPromptSubmit               -> WORKING
#   Stop                           -> AVAILABLE
#   SessionEnd                     -> AVAILABLE
#   PreToolUse  AskUserQuestion    -> QUESTION (agent asks the user)
#   PostToolUse AskUserQuestion    -> WORKING  (user answered)
set -eu

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
MONITOR_DIR="$HOME/.workbuddy/status-monitor"
SETTINGS="$HOME/.workbuddy/settings.json"

mkdir -p "$MONITOR_DIR"
cp -f "$SCRIPT_DIR/hook_report.sh" "$MONITOR_DIR/hook_report.sh"
chmod +x "$MONITOR_DIR/hook_report.sh"

python3 - <<'PY'
import datetime, json, os, shutil

settings = os.path.expanduser("~/.workbuddy/settings.json")
hook = os.path.expanduser("~/.workbuddy/status-monitor/hook_report.sh")
marker = "status-monitor/hook_report.sh"

data = {}
if os.path.exists(settings):
    backup = settings + ".bak-" + datetime.datetime.now().strftime("%Y%m%d%H%M%S")
    shutil.copy2(settings, backup)
    print("Backup: " + backup)
    with open(settings) as f:
        data = json.load(f)

hooks = data.setdefault("hooks", {})

# (event, matcher or None, state)
mapping = [
    ("UserPromptSubmit", None, "WORKING"),
    ("Stop", None, "AVAILABLE"),
    ("SessionEnd", None, "AVAILABLE"),
    ("PreToolUse", "AskUserQuestion", "QUESTION"),
    ("PostToolUse", "AskUserQuestion", "WORKING"),
]

def entry(matcher, state):
    group = {"hooks": [{"type": "command", "command": hook + " " + state}]}
    if matcher:
        group["matcher"] = matcher
    return group

for event, matcher, state in mapping:
    groups = hooks.get(event, [])
    groups = [g for g in groups if marker not in json.dumps(g)]
    groups.append(entry(matcher, state))
    hooks[event] = groups

with open(settings, "w") as f:
    json.dump(data, f, indent=2, ensure_ascii=False)

print("Hooks registered in " + settings)
for event, matcher, state in mapping:
    label = event + (" (matcher: " + matcher + ")" if matcher else "")
    print("  %-38s -> %s" % (label, state))
PY
