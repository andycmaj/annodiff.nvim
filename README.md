# annodiff.nvim

Review git diffs inside Neovim: a changed-file tree beside one inline diff window
(or native side-by-side diff windows), with the worktree side as your real, editable file
(LSP, treesitter, gitsigns all work). Neovim port of [revdiff](https://github.com/andycmaj/revdiff).
Annotate lines, ranges and files; export in revdiff's `##` format so the
revdiff agent skills read it unchanged. Annotations and reviewed marks persist
per review and follow the code when it moves. Send them to an agent, or ask
a read-only agent about a line and read the answer in place (see
[docs/plan.md](docs/plan.md)).

![Inline layout: removed lines as ghost rows, an annotation and an agent answer under the changed block](docs/images/inline.png)

*Inline layout (the default): removed lines as ghost rows above their replacement, a
range annotation, and an agent's answer to `\c` streamed in under the block.*

Neovim 0.10+, no dependencies.

## Install

This section installs the Neovim plugin. The Claude Code skill and plan-review hook are
a separate install, see [Claude Code](#claude-code).

### lazy.nvim / LazyVim

Installs straight from git: no build step, no dependencies. In LazyVim, save this as
`~/.config/nvim/lua/plugins/annodiff.lua`:

```lua
return {
  "andycmaj/annodiff.nvim",
  -- load on first use of a command or key
  cmd = {
    "Annodiff", "AnnodiffClose", "AnnodiffRefresh", "AnnodiffExport",
    "AnnodiffSend", "AnnodiffClear", "AnnodiffLayout", "AnnodiffBack",
  },
  keys = {
    -- <leader>gv is free in LazyVim (<leader>gB, gP, gd are taken)
    { "<leader>gvv", "<cmd>Annodiff HEAD<cr>", desc = "Annodiff: uncommitted changes" },
    { "<leader>gvb", "<cmd>Annodiff --base<cr>", desc = "Annodiff: since base branch" },
    { "<leader>gvp", "<cmd>Annodiff --pr<cr>", desc = "Annodiff: this branch's PR" },
    { "<leader>gvd", "<cmd>Annodiff --doc<cr>", desc = "Annodiff: annotate this file" },
  },
  opts = {
    -- every option is optional; see Config below
    -- layout = "split", -- old | new side by side instead of the inline default
    -- agent = { model = "haiku" }, -- cheaper, faster inline answers
  },
}
```

`opts` goes to `require("annodiff").setup()`; `opts = {}` (or leaving `opts` out)
gives the defaults. Review keys (`\a`, `\s`, `]c`, ...) are buffer-local to the review
tab, so they need no lazy-loading entries; `keys` above are only global shortcuts to
open one. A plain `{ "andycmaj/annodiff.nvim", opts = {} }` works too: it loads at
startup, which costs only defining the commands.

`:help annodiff` has the reference; lazy.nvim generates the help tags on install and
update.

#### Pinning

`lazy-lock.json` already records the installed commit. To hold a version in the spec
itself, add one of (`tag` and `version` need release tags on the repo):

```lua
branch = "main",        -- track a branch
tag = "v0.2.0",         -- a release tag
commit = "123bab6",     -- an exact commit
version = "*",          -- latest semver tag (LazyVim defaults to version = false)
```

To run a local checkout instead (hacking on annodiff), replace the repo name with
`dir = "~/path/to/annodiff.nvim"`; `dir` is a filesystem path, not a GitHub name.

### Other plugin managers

Any manager that clones the repo onto `runtimepath` works (`plugin/annodiff.lua`
registers the commands). With no manager:

```sh
git clone https://github.com/andycmaj/annodiff.nvim \
  ~/.local/share/nvim/site/pack/annodiff/start/annodiff.nvim
nvim --headless -c 'helptags ALL' -c q
```

Then, optionally, `require("annodiff").setup({ ... })` in your config.

## Use

| Command | Left | Right |
|---|---|---|
| `:Annodiff` | index | worktree |
| `:Annodiff <ref>` | `<ref>` | worktree |
| `:Annodiff --staged [ref]` | `<ref>` (default `HEAD`) | index |
| `:Annodiff A..B` | `A` | `B` |
| `:Annodiff A...B` | merge base of `A` and `B` | `B` |
| `:Annodiff --base [branch]` | merge base of `branch` and `HEAD` | worktree |
| `:Annodiff --pr [N\|URL]` | merge base of the PR's base and head | PR head (worktree when checked out) |
| `:Annodiff <file> [ref]` | a document, not a diff: see [Documents](#documents-doc-mode) | |

`:Annodiff HEAD` is the uncommitted changes, staged and unstaged.

`--base` is everything since the branch forked: its commits plus uncommitted changes.
Without a branch it is the default branch, picked like Plannotator's review:
`origin/HEAD`'s target, else `origin/main`, `main`, `origin/master`, `master`. On a
stacked branch, `--base <the branch below>` shows only this layer.

`--pr` reviews a GitHub pull request the way GitHub diffs it, so line numbers match
the PR head. It needs `gh`; with no number it is the current branch's PR. Nothing is
checked out: unless the PR head is this worktree's `HEAD` with a clean tree, annodiff
fetches `refs/pull/N/head` and the base branch from the remote that points at the PR's
repo and reads the head commit (read-only, like any range). When the head is checked
out and clean, the right side is the worktree, so edits show live.

`:AnnodiffClose`, `:AnnodiffRefresh`, `:AnnodiffExport [path]`, `:AnnodiffSend` and
`:AnnodiffClear[!]` (drop annotations and reviewed marks; `!` skips the prompt)
act on the review in the current tab. `:AnnodiffBack` returns to the review from any
window or tab: see [Getting back after a jump](#getting-back-after-a-jump).
Each review opens in its own tab: `tree | old | new`.

<img src="docs/images/tree.png" width="228" alt="File tree: status letters, reviewed marks and annotation counts">

*The tree: git status per file, `✓` for reviewed files, `[N]` annotations.*

### Documents (doc mode)

For a plan, spec or README you want to annotate rather than diff:

```vim
:Annodiff docs/plan.md          " any markdown file path opens doc mode
:Annodiff src/app.ts            " so does any other file that is not a ref
:Annodiff --doc notes.txt       " --doc forces it, for any file
:Annodiff --doc                 " the current buffer's file
:Annodiff docs/plan.md main     " also mark what changed since main
```

The tab is `index | document`: the file in one window (your real, editable file,
no diff mode) and, in place of the file tree, its markdown headings nested by level.
`<CR>` / `o` on a heading jumps there, `<Tab>` / `<S-Tab>` step to the next / previous
heading, and the heading of the section the cursor is in is highlighted. Each heading
shows `[N]` for the annotations in its section. The index follows your edits.

Annotations, asking the agent, send, export and persistence work as in a diff review;
notes are `( )` lines of the file. With a ref, lines changed since it are marked as in
the inline layout (added highlighted, removed as ghost rows) and annotate as `(+)` /
`(-)`; without one, or when the file is empty or missing at the ref, nothing is marked
until you edit.

The file does not have to be in a git repository. Outside one, the file's directory is
the review's root, a ref is refused, the state and export live under Neovim's state dir
(`stdpath("state")/annodiff/docs/`), the export there is rewritten on every change (so the
notes survive even when no send or close runs), and no revdiff history entry is written. That is how
`/annodiff` annotates one of Claude's own messages: it writes the message to a scratch
`.md` file and opens it with `--doc`.

`/annodiff last` opens Claude's last answer that way without retyping it. The skill runs
`open.sh --last`, which reads the answer from the session's transcript
(`~/.claude/projects/<project>/<session id>.jsonl`, found by `$CLAUDE_CODE_SESSION_ID`).
The answer is the final message of the last finished turn: the text after its last tool
call, verbatim. The file goes to `$TMPDIR/annodiff-last/<id>/<first words>.md`, and the
same answer always reopens the same file, so its notes carry over. It needs `python3`.

Why both an explicit flag and auto-detection: an existing file is almost never a ref
anyone means to diff, so `:Annodiff plan.md` or `:Annodiff src/app.ts` can just do the
right thing. A readable markdown file wins over a ref of the same name; any other file
opens doc mode unless its name resolves as a commit (a branch called `release` beside a
file called `release` is still a diff), and `--doc` settles it either way.
Plan review (`annodiff-planning`) passes `--doc plan.md HEAD` explicitly rather than
relying on detection.

### Layouts

- **inline** (default): `tree | new`. One window with the new side (your real file for
  worktree reviews): added lines highlighted, removed lines drawn as ghost
  rows above the line they were removed before (below the last line when
  removed at the end). A deleted file shows its old content with every line
  marked removed; an added file is all highlighted.
- **split**: `tree | old | new`, Neovim's diff mode.

Pick per review with `:Annodiff --split ...` / `--inline`, make split the
default in your plugin config, or switch any time with `\i` /
`:AnnodiffLayout [inline|split]`:

```lua
-- lazy.nvim
{
  "andycmaj/annodiff.nvim",
  cmd = { "Annodiff", "AnnodiffLayout" },
  opts = { layout = "split" },
}

-- or without a plugin manager
require("annodiff").setup({ layout = "split" })
```

In inline, `]c` / `[c` step through the changed rows, and since the cursor
can't sit on a ghost row, `\a`, `\c` and `\d` on a line with ghost rows above
it open a picker: the line itself, each removed line, or the whole removed
block. Notes on removed lines keep their old-side numbers, so the export is
the same in both layouts.

![Split layout: changed-file tree, old and new sides in diff mode, annotations under the lines they belong to](docs/images/split.png)

*Split layout: the changed-file tree beside old and new in diff mode, with
annotations drawn under their lines.*

### Keys

| Key | Where | Action |
|---|---|---|
| `<Tab>` / `<S-Tab>` | everywhere | next / previous file |
| `]c` / `[c` | diff windows | next / previous hunk; past the last / first hunk moves to the next / previous file |
| `<CR>` / `o` | tree | open file, or collapse / expand directory |
| `R` | tree | refresh the file list |
| `q` | tree, read-only buffers | close the review (not mapped on your real file buffers) |
| `<localleader>a` | diff windows (normal / visual) | annotate the line or range; on an annotated line, edit it (save empty to delete) |
| `<localleader>A` | everywhere | file-level annotation |
| `<localleader>d` | diff windows | delete the annotation under the cursor |
| `<localleader>l` | everywhere | pick an annotation (`vim.ui.select`) and jump to it |
| `<localleader>n` / `<localleader>N` | everywhere | next / previous annotation, across files |
| `<Space>` | tree | mark the file under the cursor reviewed (✓) |
| `<localleader>r` | diff windows | mark the open file reviewed |
| `f` / `F` | tree | show only annotated / only unreviewed files (again to clear); `<Tab>` skips hidden files |
| `<localleader>s` / `O` (tree) | everywhere | send the annotations to your agent (see below) |
| `<localleader>q` | everywhere | send what is unsent, close the review and quit Neovim (`:confirm qall`, so unsaved buffers prompt) |
| `<localleader>c` | diff windows (normal / visual) | ask the agent about the line or range; on a line with a thread, open it |
| `<localleader>C` | everywhere | ask about the whole file, or open its thread |
| `<localleader>i` | everywhere | toggle split / inline layout |
| `<localleader>w` / `<localleader>W` | everywhere | focus the next / previous pane (tree → old → new, wrapping) |
| `<localleader>e` | everywhere, and on files a jump opens in the review tab | focus the tree; from the tree, back to the diff. After a jump, put the review back and focus the file under review: see [Getting back after a jump](#getting-back-after-a-jump) |
| `<localleader>f` | everywhere | pick a changed file (`vim.ui.select`, so Telescope / fzf-lua / snacks if they replace it) and open it; filtered files are listed too. In doc mode, pick a heading |
| `<C-h>` / `<C-l>` | everywhere | focus the window to the left / right (tree, old, new); past the outer edge, [vim-tmux-navigator](https://github.com/christoomey/vim-tmux-navigator)'s `:TmuxNavigateLeft` / `Right` when installed (on to the tmux pane), else `:wincmd h` / `l` |

In the annotation float: `<C-s>` (or `<CR>` in normal mode) saves, `q` / `<Esc>`
in normal mode cancels. A note still open in the float when the review closes or Neovim
exits (`:qa`, `\q`) is saved, not lost; an empty one is dropped, never taken as a delete.

### Getting back after a jump

A goto definition, a tag jump, `gf` or `:edit` in a review window opens another file
in that window. That file is yours, so it gets only one review key.

- While the cursor is in such a file in the review tab, `<localleader>e` puts the tree
  and the diff back and focuses the file under review, at the line you left it on. The
  key goes away when you leave the file. Annodiff never sets it over a buffer-local map
  of your own.
- On the review's own windows, `<localleader>e` also puts back a side that a jump
  replaced, then focuses the file under review.
- `:AnnodiffBack` does the same from any window, also from another tab. Map it
  yourself if you want a global key.
- A file that opens in the tree window moves to the diff window, and the tree stays.
- `:q` in a review window still closes the review.
- Your LSP and jump keys (`gd`, `<C-o>`, `<C-i>` / `<Tab>`, `<C-h>` / `<C-l>`) stay as
  they are on files outside the review.

## Annotations

Records follow revdiff: `+` added line (new-side number), `-` removed line
(old-side number), ` ` context line (new-side number, from either window),
file-level, and `start-end` ranges. A comment containing the word "hunk" on a
`+` / `-` line widens to the end of that changed block, as in revdiff.

Annotations and agent threads on your real file follow edits, and changes made
on disk (a reload, `R` refresh) by finding their line's text again. Each
annotation gets matching blank
virtual lines in the other window so the two sides stay row-aligned.

### Persistence

Each review (`:Annodiff HEAD`, `:Annodiff main...feature`, ...) keeps its
annotations and reviewed marks in `.git/annodiff/reviews/<review>.json`,
written on every change and restored when you open the same review again.
Each annotation stores its line's text; on restore it finds that text again
(same line, else the nearest match), so annotations follow code that moved.
When the text is gone the annotation is kept, drawn where it was, and flagged
"orphaned".

On close, a review with annotations also writes a history entry in revdiff's
format to `$REVDIFF_HISTORY_DIR` or `~/.config/revdiff/history/<repo>/`, so the
revdiff Claude skill's "use my latest revdiff annotations" finds it. Set
`history = false` to turn that off, or `history_dir` to move it.

### Sending to an agent

`:AnnodiffSend` (`\s`, or `O` in the tree) is revdiff's `O` flush with a
post-flush command: the full current set, in revdiff `##` format, goes on
stdin to a shell command, and the same snapshot is written to the export file.
The command comes from `send_command` in `setup()`, then
`$ANNODIFF_SEND_COMMAND`, then revdiff's `$REVDIFF_POST_FLUSH_COMMAND`. With
`send_on_close = true` (or `$ANNODIFF_SEND_ON_CLOSE=1`) closing the review or
quitting Neovim sends the set again if it changed since the last send. With
`send_on_close = "always"` (or `$ANNODIFF_SEND_ON_CLOSE=always`) every close runs the
command, with empty stdin when there is nothing new, so whoever launched the review
hears that it ended even with no notes. The command gets `$ANNODIFF_SEND_REASON`
(`send`, or `close`) and `$ANNODIFF_ANNOTATION_COUNT` (all annotations, sent or not).
`\q` sends what is unsent even when `send_on_close` is off, then quits Neovim.

The `/annodiff` Claude Code skill is built on that; see [Claude Code](#claude-code).

### Asking an agent inline

`\c` (or `\C` for the file) asks a headless `claude -p` a question about the
line, range or file. The answer streams in under the line (the last few rows,
with `+N more` when there is more), separate from annotations: questions and
answers are never exported or sent, only written to the history entry as
`## Agent Q&A`. This is a port of the revdiff fork's ask-agent
(`feat/ask-agent`), with the same agent setup:

- read-only: `Read`, `Glob`, `Grep` and an allowlist of read-only `git` / `jj`
  / `hg` commands; edits, web access and config overrides are refused,
  `--permission-mode dontAsk`, user settings only, no MCP servers
- the prompt (file, line, change type, the diff around the line, the review
  scope, your question) goes on stdin, run from the repo root
- each thread forks `$ANNODIFF_AGENT_PARENT_SESSION` (or revdiff's
  `$REVDIFF_AGENT_PARENT_SESSION`, `claude:<id>`) when set, so the agent
  starts with that session's context; the `/annodiff` skill sets it to the
  calling Claude session
- stalls show `no output for Ns`; after 5 silent minutes the agent is stopped

![Asking about a range: the question float titled with the selected lines](docs/images/ask-question.png)

*Select lines 10-12 and press `\c`. The float's title names the range; type
the question and press `<C-s>`.*

![The question under the range while the agent reads a file, the tree header counting threads still answering](docs/images/ask-streaming.png)

*While it works, the row under the question shows what the agent is doing and
the tree header counts `⟢ 1 answering`.*

![The answer's last rows under the range, with a count of the rows left](docs/images/ask-answer.png)

*The answer's last rows stay under the range; `+N more` points to the full
thread.*

`\c` on a line that has a thread opens it in a window: `c` follow-up (resumes
the thread's session) or retry after a failure, `y` promote the thread to an
annotation (an existing annotation there is kept above it), `x` cancel, `d`
delete, `q` close. The tree header shows `⟢ N answering` while answers stream.

Promoting first runs a cheap, tool-less `claude -p`
(`agent.rewrite.model`, haiku by default) that rewrites the suggestion the
thread settled on as a standalone note for the author; the annotation input
opens with that text when it is ready. If the pass fails or takes longer than
`agent.rewrite.timeout_ms`, the input opens with the raw answer instead;
`agent.rewrite = false` skips it. That input is larger than the usual one and
centred: 80% of the editor's width (at most 140 columns) and 60% of its
height, set with `agent.promote_input` (fractions of the editor, or cells
above 1; always kept inside the editor).

When an answer (or an error) arrives, its thread window opens by itself, also
after a follow-up. It does not take focus while you are busy: in insert,
visual or command-line mode, in another float (an annotation you are typing,
another thread) or outside the review, you get an `answer ready: f.lua:2 (+)`
notice instead, and the window opens once you are back in the review in
normal mode. Canceled answers stay closed. `agent = { auto_show = false }`
turns this off.
Threads live for the review and follow their line when the code moves;
refresh drops threads whose file left it.

![The thread window: question, full answer and the thread keys](docs/images/ask-thread.png)

*`\c` on the line again opens the whole thread, with follow-up, promote,
cancel and delete keys.*

The question and that context go to the `claude` CLI; annodiff sends nothing
anywhere itself. Turn the feature off with `agent = false`.

### Export

`:AnnodiffExport [path]` writes them (atomic, mode 0600); the default path is
`.git/annodiff/annotations.md`, and closing a review with annotations writes
there too. The output is byte-identical to what revdiff's own `FormatOutput`
produces for the same records.

Revision and index sides are read-only scratch buffers. Added and deleted files
show an empty side; binary files show a placeholder.

## Claude Code

A Claude Code plugin marketplace, mirroring revdiff's: a review skill (`annodiff`) and
an optional plan-review hook (`annodiff-planning`). Needs tmux, Neovim 0.10+ and git;
the hook also needs python3.

```text
/plugin marketplace add andycmaj/annodiff.nvim
/plugin install annodiff@annodiff
/plugin install annodiff-planning@annodiff   # optional: review plans before they run
```

From a checkout: `claude --plugin-dir /path/to/annodiff.nvim` (and
`--plugin-dir /path/to/annodiff.nvim/plugins/annodiff-planning`), or link the skill:
`ln -s "$PWD/skills/annodiff" ~/.claude/skills/annodiff`.

### `/annodiff` (review skill)

`/annodiff:annodiff [annodiff args]` opens `:Annodiff` over or beside the Claude pane and
returns at once: in a Riker task window, a zoomed split; otherwise a tmux popup over the
Claude pane (as revdiff opens), so the session stays in view behind it. The popup needs
tmux 3.3+ and an attached client looking at the Claude pane's window; without one, or
with `ANNODIFF_POPUP=0` in Claude's environment, or while an earlier review's Neovim is
still up in a popup (a client shows one popup at a time), it opens in a new tmux window
instead. `ANNODIFF_POPUP_WIDTH` / `ANNODIFF_POPUP_HEIGHT` size the popup (tmux sizes,
default `90%`). Every way out of the popup (`\q`, `:qa`, the popup or Neovim killed, the
client detached) reaches Claude as below. Notes you
send with `\s` (or `O` in the tree, or by closing the review) are pasted into the Claude
session; Claude answers questions (`??`, explain/what/how/why) and makes the rest as
changes, which you see live on the worktree side. `\q` sends what is unsent and quits
Neovim in one key.

Closing the review always tells Claude, notes or not: unsent notes arrive as the final
set, and a review closed with nothing to say arrives as `annodiff review closed ...: no
annotations, so no edits or suggestions`, so Claude carries on instead of waiting. If
Neovim quits before any review closed (it failed to open: no changes, a bad ref),
Claude gets `annodiff exited ... without closing a review`; if Neovim was killed after
notes were saved, that message carries them. Every message names its
review (`from /annodiff nvim, review: plan.md` or `review: --base main`).

One review at a time per Claude session: while one is open, a second `/annodiff` from
the same session is refused (`error: a review opened from this pane is still open`), so
nothing opens over a review you are still in. Its close message frees the session for
the next one.

"Use my latest annodiff annotations" (`read-latest.sh`) also finds notes on documents
reviewed outside any repo (Claude's own messages, under Neovim's state dir).

With no args Claude asks which diff to review, offering only what applies:

- everything since the base branch (`--base <branch>`; first on a feature branch),
- uncommitted changes (`HEAD`), or the last commit (`HEAD~1`) when the tree is clean,
- a pull request: this branch's PR by number when `gh` finds one, else any PR you name
  (`--pr N|URL`; a bare `12`, `#12` or PR URL works too),
- any ref or range you type (`HEAD~3`, `A..B`, `A...B`, `--staged`).

With args (`/annodiff:annodiff --pr 12`) it opens straight away. `/annodiff last` opens
Claude's last answer in doc mode (see [Documents](#documents-doc-mode)).
"Use my latest annodiff annotations" reads the newest of
`.git/annodiff/annotations.md` and this checkout's history entries. An executable
`$CLAUDE_PLUGIN_DATA/scripts/open.sh` replaces the bundled launcher.

### Plan review (`annodiff-planning`)

A `PreToolUse` hook on `ExitPlanMode`. Each session gets a plan repo
(`$TMPDIR/annodiff-plan-<session>/`) whose HEAD is the previous revision of `plan.md`; the
review is [doc mode](#documents-doc-mode), `:Annodiff --doc plan.md HEAD`, blocking until
you quit Neovim: the plan in one buffer with its headings as the tree. The first round
marks nothing; later rounds mark what changed since the last revision. Annotations, and any edits you make to `plan.md`,
go back as the denial reason and Claude revises the plan; quitting without notes gives
Claude Code's normal plan prompt. Failures (no tmux, no nvim) fail open. Override the
launcher with an executable `$CLAUDE_PLUGIN_DATA/scripts/launch-plan-review.sh` (same
contract as revdiff's: annotations on stdout, exit 10 when there are any).

### Differences from revdiff's plugin

- The review does not block Claude: notes are pushed into the session as they are sent
  (revdiff's skill waits on the TUI and reads its stdout, where empty output means "quit
  with no notes"; annodiff sends an explicit close message instead). Claude makes changes directly
  instead of entering plan mode, since the worktree side shows them live.
- Plan rounds are chained by the session id, not by a marker the agent has to copy into
  its next plan, and no agent-supplied path is read.
- tmux only (revdiff also drives zellij, kitty, wezterm, ghostty, iTerm2 and others).
- No all-files, `--stdin` patch or `--annotations` preload modes, and no explanation
  loop: annodiff reviews git diffs and single documents (doc mode stands in for
  revdiff's file-only `--only`, with a heading index), and `\c` answers questions in place.
  A PR is reviewed from local git with `--pr` (fetched, not checked out), not from
  `gh pr diff` piped in; `gh pr checkout N` first if Claude should edit it live.
- Codex, opencode and pi plugins are not ported.

## Config

```lua
require("annodiff").setup({
  tree_width = 35,
  layout = "inline", -- or "split": old | new in diff mode
  history = true, -- revdiff-format history entry on close
  history_dir = nil, -- default $REVDIFF_HISTORY_DIR or ~/.config/revdiff/history
  send_command = nil, -- sh -c; annotations on stdin
  send_on_close = false, -- true: send unsent notes on close; "always": run the command on every close
  agent = { -- false turns inline questions off
    binary = "claude",
    model = nil, -- e.g. "haiku"
    args = {}, -- extra CLI arguments, appended last
    system_prompt = nil, -- replaces the default answer guidance
    auto_show = true, -- open the thread window when its answer arrives
    rewrite = { -- y: a cheap pass rewrites the agreed suggestion as an annotation; false skips it
      model = "haiku",
      timeout_ms = 30000, -- past this, the raw answer is used
      system_prompt = nil, -- replaces the default rewrite guidance
    },
    promote_input = { width = 0.8, height = 0.6 }, -- y: centred input; fractions (<= 1) or cells
  },
  keymaps = {
    next_file = "<Tab>",
    prev_file = "<S-Tab>",
    next_hunk = "]c",
    prev_hunk = "[c",
    select = { "<CR>", "o" },
    refresh = "R",
    close = "q",
    annotate = "<localleader>a",
    annotate_file = "<localleader>A",
    delete_annotation = "<localleader>d",
    list_annotations = "<localleader>l",
    next_annotation = "<localleader>n",
    prev_annotation = "<localleader>N",
    toggle_reviewed = "<localleader>r",
    tree_toggle_reviewed = "<Space>",
    filter_annotated = "f",
    filter_unreviewed = "F",
    send = "<localleader>s",
    tree_send = "O",
    quit = "<localleader>q",
    ask = "<localleader>c",
    ask_file = "<localleader>C",
    toggle_layout = "<localleader>i",
    next_pane = "<localleader>w",
    prev_pane = "<localleader>W",
    focus_tree = "<localleader>e",
    pick_file = "<localleader>f",
    focus_left = "<C-h>",
    focus_right = "<C-l>",
  },
})
```

Set any key to `false` to disable it.

## Tests

```sh
make test   # nvim --clean --headless -l tests/run.lua
```

The end-to-end tests build throwaway git repos and drive the real UI headless.

## License

MIT, see [LICENSE](LICENSE).
