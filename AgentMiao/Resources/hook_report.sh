#!/bin/bash
# hook_report.sh <STATE>
# Called by WorkBuddy hooks. Reads the hook JSON from stdin and records the
# reporting session's state under ~/.workbuddy/status-monitor/sessions/.
# SessionEnd removes the session's file. Also updates the legacy single
# state.json for backward compatibility / debugging.
# STATE: WORKING | AVAILABLE | QUESTION
set -u

STATE="${1:-AVAILABLE}"
DIR="$HOME/.workbuddy/status-monitor"
SESS_DIR="$DIR/sessions"
mkdir -p "$SESS_DIR"

INPUT="$(cat || true)"
echo "[$(date '+%F %T')] arg=$STATE stdin=$INPUT" >> "$DIR/hook_debug.log"

INPUT="$INPUT" STATE="$STATE" SESS_DIR="$SESS_DIR" DIR="$DIR" python3 - <<'PY'
import json, os

state = os.environ.get("STATE", "AVAILABLE").upper()
raw = os.environ.get("INPUT", "")
sess_dir = os.environ["SESS_DIR"]
legacy = os.path.join(os.environ["DIR"], "state.json")

d = {}
try:
    d = json.loads(raw) if raw.strip() else {}
except Exception:
    pass

sid = d.get("session_id") or ""
msg = d.get("message") or d.get("reason") or ""
tp = d.get("transcript_path") or ""
event = d.get("hook_event_name") or ""

record = {"state": state, "session_id": sid, "message": msg, "transcript_path": tp}

def atomic_write(path, obj):
    tmp = path + ".tmp." + str(os.getpid())
    with open(tmp, "w") as f:
        json.dump(obj, f)
    os.replace(tmp, path)

if sid:
    sess_file = os.path.join(sess_dir, sid + ".json")
    if event == "SessionEnd":
        try:
            os.remove(sess_file)
        except FileNotFoundError:
            pass
    else:
        atomic_write(sess_file, record)

# Legacy single-file snapshot (last writer wins) kept for compatibility.
atomic_write(legacy, record)
PY
