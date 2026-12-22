#!/usr/bin/env python3
"""Print the last answer the Claude agent gave in a Claude Code session, as markdown.

The source is the session's transcript, the JSONL file Claude Code writes as it goes:
  ${CLAUDE_CONFIG_DIR:-~/.claude}/projects/<cwd slug>/<session id>.jsonl
found from $CLAUDE_CODE_SESSION_ID (Claude Code sets it for the tools it runs), else the
newest transcript of this directory's project when that is not set. --transcript names one instead (a hook's
transcript_path, a test fixture).

What counts as the last answer:
  - Only the live branch: walk parentUuid back from the newest entry, so a rewound or
    edited-away branch never shows; a compact boundary is crossed by its logicalParentUuid.
  - A turn starts at a prompt the user typed (or pasted: annodiff notes). Tool results,
    meta entries (skill bodies, caveats) and sidechains (subagents) start no turn.
  - The turn being answered now is left out (it is the one that asked to open the last
    answer), unless --include-current (a Stop hook, where that turn just ended).
  - Of the newest remaining turn with any text: its final message, the text blocks after
    its last tool call. Narration before tool calls ("I am reading X") is not the answer.
    Text blocks of that message are joined by blank lines, verbatim otherwise.

usage: last_answer.py [--transcript <file>] [--include-current] [--out-dir <dir>]
  Without --out-dir: prints the answer. With it: writes it to <dir>/<id>/<slug>.md (the
  same file each time for the same answer, so its notes carry over) and prints that path.
Exit 1 with a message on stderr when there is no transcript or no answer in it.
"""

import json
import os
import re
import sys


def die(msg):
    print(f"error: {msg}", file=sys.stderr)
    sys.exit(1)


def project_slug(path):
    # Claude Code names a project dir after its cwd, every non-alphanumeric char as "-"
    return re.sub(r"[^A-Za-z0-9]", "-", path)


def find_transcript():
    projects = os.path.join(os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude"), "projects")
    sid = os.environ.get("CLAUDE_CODE_SESSION_ID", "")
    if sid:
        hits = []
        if os.path.isdir(projects):
            for d in os.listdir(projects):
                p = os.path.join(projects, d, sid + ".jsonl")
                if os.path.isfile(p):
                    hits.append(p)
        if hits:
            return max(hits, key=os.path.getmtime)
        # never another session's file: that would open someone else's answer
        die(f"no Claude transcript found for this session ({sid}) under {projects}")
    d = os.path.join(projects, project_slug(os.getcwd()))
    if os.path.isdir(d):
        files = [os.path.join(d, f) for f in os.listdir(d) if f.endswith(".jsonl")]
        if files:
            return max(files, key=os.path.getmtime)
    die(f"no Claude transcript found for this session (CLAUDE_CODE_SESSION_ID is not set) under {projects}")


def load(path):
    entries = []
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                e = json.loads(line)
            except ValueError:
                continue  # a line cut off mid-write
            if isinstance(e, dict) and e.get("uuid"):
                entries.append(e)
    return entries


def live_branch(entries):
    """The entries from the root to the newest one, following parent links."""
    by_id = {e["uuid"]: e for e in entries}
    chain, seen = [], set()
    cur = entries[-1] if entries else None
    while cur is not None and cur["uuid"] not in seen:
        seen.add(cur["uuid"])
        chain.append(cur)
        parent = cur.get("parentUuid") or cur.get("logicalParentUuid")
        cur = by_id.get(parent) if parent else None
    chain.reverse()
    return chain


def is_prompt(e):
    if e.get("type") != "user" or e.get("isMeta") or e.get("isSidechain") or e.get("isCompactSummary"):
        return False
    content = (e.get("message") or {}).get("content")
    if isinstance(content, str):
        return bool(content.strip())
    if isinstance(content, list):
        kinds = {b.get("type") for b in content if isinstance(b, dict)}
        return "text" in kinds and "tool_result" not in kinds
    return False


def final_message(turn):
    """The text blocks after the turn's last tool call (the last run of text)."""
    runs, run = [], []
    for e in turn:
        if e.get("type") != "assistant" or e.get("isSidechain"):
            continue
        content = (e.get("message") or {}).get("content")
        if isinstance(content, str):
            content = [{"type": "text", "text": content}]
        for b in content or []:
            if not isinstance(b, dict):
                continue
            if b.get("type") == "tool_use":
                if run:
                    runs.append(run)
                run = []
            elif b.get("type") == "text" and b.get("text", "").strip():
                run.append((e, b["text"]))
    if run:
        runs.append(run)
    return runs[-1] if runs else None


def last_answer(entries, include_current):
    turns, cur = [], []
    for e in live_branch(entries):
        if is_prompt(e):
            turns.append(cur)
            cur = []
        cur.append(e)
    turns.append(cur)
    if not include_current and len(turns) > 1:
        turns.pop()  # the turn being answered now: everything after the newest prompt
    for turn in reversed(turns):
        msg = final_message(turn)
        if msg:
            return msg
    return None


def slug(text):
    for line in text.splitlines():
        line = re.sub(r"[`*_#>\[\]()]", "", line).strip()
        if line:
            words = re.findall(r"[A-Za-z0-9]+", line.lower())[:6]
            if words:
                return "-".join(words)[:48].strip("-")
    return "answer"


def main(argv):
    transcript, include_current, out_dir = None, False, None
    args = list(argv)
    while args:
        a = args.pop(0)
        if a == "--transcript" and args:
            transcript = args.pop(0)
        elif a == "--include-current":
            include_current = True
        elif a == "--out-dir" and args:
            out_dir = args.pop(0)
        else:
            die(f"unknown argument: {a} (usage: last_answer.py [--transcript <file>] [--include-current] [--out-dir <dir>])")
    transcript = transcript or find_transcript()
    if not os.path.isfile(transcript):
        die(f"no such transcript: {transcript}")
    msg = last_answer(load(transcript), include_current)
    if not msg:
        die(f"no agent answer yet in {transcript}")
    text = "\n\n".join(t.strip("\n") for _, t in msg) + "\n"
    if out_dir is None:
        sys.stdout.write(text)
        return
    # one folder per answer (its first entry's uuid), so the same answer reopens the same
    # file and its notes, and two answers on the same subject never share one
    d = os.path.join(out_dir, msg[0][0]["uuid"][:8])
    os.makedirs(d, exist_ok=True)
    path = os.path.join(d, slug(text) + ".md")
    if not (os.path.isfile(path) and open(path, encoding="utf-8").read() == text):
        with open(path, "w", encoding="utf-8") as f:
            f.write(text)
    print(os.path.realpath(path))


if __name__ == "__main__":
    main(sys.argv[1:])
