#!/usr/bin/env bash
# RIKER-0477: open.sh --last (/annodiff last) opens the agent's last answer, read from the
# session transcript, in doc mode; a note on it reaches the "Claude" pane as file:line.
# Real tmux, real Neovim, a fake Claude config dir holding one transcript.
# Server A holds the "Claude" pane (cat into a file, so pastes can be read back); server B
# runs a client attached to A, so the popup has a client and keys reach it.
# usage: riker-0477-last.sh <annodiff checkout> <scratch dir>
set -u
W="$1"; S="$2"; open="$W/skills/annodiff/scripts/open.sh"
A() { tmux -L ad477a "$@"; }; B() { tmux -L ad477b "$@"; }
A kill-server 2>/dev/null; B kill-server 2>/dev/null
d="$S/p477"; rm -rf "$d"; mkdir -p "$d/xdg" "$d/state" "$d/claude/projects/-work" "$d/tmp"
sid="11111111-2222-3333-4444-555555555555"
# A session: a question, narration + a tool call, then the final answer; then the
# "/annodiff last" turn in progress (its own narration must not be picked).
python3 -I - "$d/claude/projects/-work/$sid.jsonl" <<'EOF'
import json, sys
rows = [
  ("user", "How should the cache work?"),
  ("assistant", [{"type": "text", "text": "I am reading cache.lua first."}]),
  ("assistant", [{"type": "tool_use", "id": "t1", "name": "Read", "input": {}}]),
  ("user", [{"type": "tool_result", "tool_use_id": "t1", "content": "..."}]),
  ("assistant", [{"type": "text", "text": "## Cache plan\n\n1. Key entries by path and mtime.\n2. Drop an entry when its file changes.\n3. Cap the cache at 200 entries."}]),
  ("user", "<command-message>annodiff</command-message>\n<command-name>/annodiff</command-name>\n<command-args>last</command-args>"),
  ("assistant", [{"type": "text", "text": "Opening your last answer."}]),
]
parent = None
with open(sys.argv[1], "w") as f:
  for i, (t, c) in enumerate(rows):
    u = f"{i:08d}-aaaa-bbbb-cccc-dddddddddddd"
    f.write(json.dumps({"type": t, "uuid": u, "parentUuid": parent, "sessionId": "x", "message": {"role": t, "content": c}}) + "\n")
    parent = u
EOF
pasted="$d/claude.txt"; : > "$pasted"
XDG_CONFIG_HOME="$d/xdg" XDG_STATE_HOME="$d/state" A -f /dev/null new-session -d -s claude -x 200 -y 50 "stty -echo; exec cat > $pasted"
B -f /dev/null new-session -d -s view -x 200 -y 50 "env -u TMUX tmux -L ad477a attach -t claude"
sleep 0.5
pane="$(A display-message -p -t claude:0 '#{pane_id}')"; sock="$(A display-message -p '#{socket_path}')"
run_open() {
  TMUX="$sock,0,0" TMUX_PANE="$pane" CLAUDE_PLUGIN_DATA="" TMPDIR="$d/tmp" \
    CLAUDE_CONFIG_DIR="$d/claude" CLAUDE_CODE_SESSION_ID="${SID:-$sid}" "$open" "$@"
}
screen() { B capture-pane -p -t view; }
wait_for() { for _ in $(seq 80); do screen | grep -q "$1" && return 0; sleep 0.1; done; return 1; }
wait_paste() { for _ in $(seq 80); do grep -q "$1" "$pasted" && return 0; sleep 0.1; done; return 1; }
keys() { B send-keys -t view "$@"; sleep 0.3; }
step() { echo; echo "=== $*"; }

step "1. open.sh --last"
run_open --last; echo "exit $?"
f="$(find "$d/tmp/annodiff-last" -name '*.md')"
echo "file: ${f#"$d/"}"; echo "--- its text:"; cat "$f"
wait_for "Key entries" || echo "!! popup never showed the answer"
echo "--- client screen (top 8 lines):"; screen | head -8 | cut -c1-120

step "2. a note on line 4, then \\q: it reaches the Claude pane as <name>.md:4"
keys ":4" Enter; keys '\a'; sleep 0.3; keys "why 200?" C-s; sleep 0.3; keys '\q'
wait_paste "final set" || echo "!! nothing pasted"
sleep 0.5; echo "--- pasted into the Claude pane:"; cat "$pasted"

step "3. open.sh --last with extra args is refused"
run_open --last HEAD; echo "exit $?"

step "4. no transcript for the session: a clear error, nothing opens"
SID=missing run_open --last; echo "exit $?"

A kill-server 2>/dev/null; B kill-server 2>/dev/null
