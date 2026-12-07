-- End-to-end ask-agent with revdiff's fake `claude` (tests/fixtures/fake-claude.sh).
local api = vim.api
local config = require("annodiff.config")
local annotate = require("annodiff.annotate")

local root = vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p")))
local fake = vim.fs.joinpath(root, "tests", "fixtures", "fake-claude.sh")

local function sh(dir, cmd)
  local res = vim.system(cmd, { cwd = dir, text = true }):wait()
  assert(res.code == 0, table.concat(cmd, " ") .. "\n" .. (res.stderr or ""))
  return res.stdout
end

local function press(keys)
  api.nvim_feedkeys(api.nvim_replace_termcodes(keys, true, false, true), "mx", false)
  vim.wait(20, function()
    return false
  end)
end

local function quiet(fn)
  local orig = vim.notify
  vim.notify = function() end
  local ok, err = pcall(fn)
  vim.notify = orig
  assert(ok, err)
end

local function wait_status(t, status)
  vim.wait(5000, function()
    return t.status == status
  end, 20)
  vim.wait(80, function()
    return false
  end) -- let the throttled redraw run
  eq(status, t.status, "thread status")
end

local function preview_text(s)
  local out = {}
  for _, win in ipairs({ s.win_old, s.win_new }) do
    for _, m in ipairs(api.nvim_buf_get_extmarks(api.nvim_win_get_buf(win), annotate.ns, 0, -1, { details = true })) do
      for _, line in ipairs(m[4].virt_lines or {}) do
        local parts = {}
        for _, chunk in ipairs(line) do
          table.insert(parts, chunk[1])
        end
        local text = table.concat(parts)
        if vim.trim(text) ~= "" then
          table.insert(out, text)
        end
      end
    end
  end
  return out
end

local function read(path)
  local f = io.open(path, "r")
  if not f then
    return nil
  end
  local t = f:read("*a")
  f:close()
  return t
end

vim.g.maplocalleader = "\\"

describe("ask the agent", function()
  local repo = vim.fn.resolve(vim.fn.tempname())
  vim.fn.mkdir(repo, "p")
  sh(repo, { "git", "init", "-q", "-b", "main" })
  vim.fn.writefile({ "local a = 1", "local b = 2", "return a + b" }, repo .. "/f.lua")
  sh(repo, { "git", "add", "-A" })
  sh(repo, { "git", "commit", "-q", "-m", "init" })
  vim.fn.writefile({ "local a = 1", "local b = 20", "return a + b" }, repo .. "/f.lua")
  vim.cmd.cd(repo)
  local record = repo .. "/rec"
  vim.env.FAKE_CLAUDE_RECORD = record
  vim.env.FAKE_CLAUDE_MODE = "ok"
  vim.env.ANNODIFF_AGENT_PARENT_SESSION = "claude:parent-123"
  config.options.agent = { binary = fake }
  quiet(function()
    vim.cmd("Annodiff --split HEAD")
  end)
  local s = require("annodiff.view").current()

  it("\\c asks about the line; the answer streams in under it", function()
    api.nvim_win_set_cursor(s.win_new, { 2, 0 })
    press("\\cwhy 20?<C-s>")
    local t = s.threads:get("f.lua", 2, "+")
    truthy(t, "thread created")
    wait_status(t, "idle")
    eq("hello", t.turns[1].answer)
    eq("sess-ok", t.session_id)
    eq({ "  ⟢ Q: why 20?", "    hello" }, preview_text(s))
    -- the owner stayed in the diff window: the thread window opened on its own
    truthy(s.overlay, "thread window auto-opened")
    eq(s.overlay.win, api.nvim_get_current_win())
    -- RIKER-0329: the window is sized by overlay_geometry, not the old 100x30 box
    local w, h = require("annodiff.ask").overlay_geometry(vim.o.columns, vim.o.lines - vim.o.cmdheight)
    eq(w, api.nvim_win_get_width(s.overlay.win))
    eq(h, api.nvim_win_get_height(s.overlay.win))
    press("q")
    eq(nil, s.overlay)
  end)

  it("the agent got a hermetic fork of the parent session, prompt on stdin, repo as cwd", function()
    local args = vim.split(vim.trim(read(record .. ".args")), "\n")
    local i = vim.fn.index(args, "--fork-session")
    truthy(i > 0, "forked")
    eq({ "--resume", "parent-123", "--fork-session", "--session-id" }, vim.list_slice(args, i - 1, i + 2))
    local stdin = read(record .. ".stdin")
    truthy(stdin:find("Review: git diff of the working tree against HEAD", 1, true), stdin)
    truthy(stdin:find("Asking about: line 2 (added line)", 1, true), stdin)
    truthy(stdin:find("  local a = 1\n -local b = 2\n>+local b = 20\n  return a + b", 1, true), stdin)
    truthy(stdin:find("Question: why 20?", 1, true))
    eq(repo, vim.trim(read(record .. ".pwd")))
  end)

  it("windows stay aligned with a preview drawn", function()
    vim.cmd("redraw")
    eq(vim.fn.screenpos(s.win_old, 3, 1).row, vim.fn.screenpos(s.win_new, 3, 1).row)
  end)

  it("\\c on the same line opens the thread; c follows up by resuming the session", function()
    api.nvim_set_current_win(s.win_new)
    api.nvim_win_set_cursor(s.win_new, { 2, 0 })
    press("\\c")
    truthy(s.overlay, "thread window open")
    local text = table.concat(api.nvim_buf_get_lines(s.overlay.buf, 0, -1, false), "\n")
    eq("# f.lua:2 (+)\n\n**Q:** why 20?\n\n**A:** hello\n", text)
    press("cand then?<C-s>") -- one feed: separate "x" feeds end insert mode
    local t = s.threads:get("f.lua", 2, "+")
    wait_status(t, "idle")
    eq(2, #t.turns)
    local args = vim.split(vim.trim(read(record .. ".args")), "\n")
    local i = vim.fn.index(args, "--resume")
    eq("sess-ok", args[i + 2])
    eq(-1, vim.fn.index(args, "--fork-session"))
    eq("Follow-up question about f.lua line 2:\n\nand then?\n", read(record .. ".stdin"))
    truthy(s.overlay and s.overlay.thread == t.id, "thread window reopened with the follow-up's answer")
    press("q")
  end)

  it("y promotes the answer to an annotation", function()
    api.nvim_set_current_win(s.win_new)
    api.nvim_win_set_cursor(s.win_new, { 2, 0 })
    press("\\c")
    press("y")
    eq("hello", api.nvim_get_current_line())
    press("<C-s>")
    local a = s.store:find("f.lua", 2, "+")
    eq("hello", a.text)
    eq("local b = 20", a.anchor)
    -- the annotation's rows come before the thread's on the same line, in one mark
    local rows = preview_text(s)
    eq("  ▍ hello", rows[1])
    eq("  ⟢ Q: and then?", rows[2])
  end)

  it("a failing agent shows its stderr; c in the thread retries", function()
    vim.env.FAKE_CLAUDE_MODE = "stderr"
    api.nvim_set_current_win(s.win_new)
    api.nvim_win_set_cursor(s.win_new, { 3, 0 })
    press("\\cexplain<C-s>")
    local t = s.threads:get("f.lua", 3, " ")
    wait_status(t, "failed")
    eq("Error: not logged in", t.err)
    truthy(vim.tbl_contains(preview_text(s), "    ✗ Error: not logged in"))
    vim.env.FAKE_CLAUDE_MODE = "ok"
    press("\\c")
    press("c")
    wait_status(t, "idle")
    eq("hello", t.turns[1].answer)
    eq(1, #t.turns)
  end)

  it("x cancels a hung agent and kills its whole process group", function()
    vim.env.FAKE_CLAUDE_MODE = "hang"
    api.nvim_set_current_win(s.win_new)
    press("\\Cfile question<C-s>")
    local t = s.threads:get("f.lua", 0, "")
    vim.wait(3000, function()
      return read(record .. ".child") ~= nil and t.turns[1].answer == "thinking"
    end, 20)
    eq("thinking", t.turns[1].answer)
    local child = tonumber(vim.trim(read(record .. ".child")))
    press("\\C")
    press("x")
    wait_status(t, "failed")
    eq("canceled", t.err)
    vim.wait(3000, function()
      return vim.uv.kill(child, 0) ~= 0
    end, 50)
    eq(false, pcall(function()
      assert(vim.uv.kill(child, 0) == 0)
    end), "child of the agent still alive")
    vim.env.FAKE_CLAUDE_MODE = "ok"
  end)

  it("d deletes a thread", function()
    local t = s.threads:get("f.lua", 0, "")
    api.nvim_set_current_win(s.win_new)
    press("\\C")
    press("d")
    eq(nil, s.threads:by(t.id))
  end)

  it("closing records the Q&A in history (not in the export)", function()
    local hist = vim.fn.tempname()
    config.options.history_dir = hist
    quiet(function()
      vim.cmd("AnnodiffClose")
    end)
    local files = vim.fn.glob(hist .. "/*/*.md", false, true)
    eq(1, #files)
    local text = read(files[1])
    truthy(text:find("\n## Annotations\n\n## f.lua:2 (+)\nhello\n\n## Agent Q&A\n\n### f.lua:2 (+)\n\n**Q:** why 20?\n\n**A:** hello\n\n**Q:** and then?\n\n**A:** hello\n\n### f.lua:3 ( )\n\n**Q:** explain\n\n**A:** hello\n\n", 1, true), text)
    eq(nil, read(repo .. "/.git/annodiff/annotations.md"):find("Agent", 1, true))
    config.options.history_dir = nil
    config.options.agent = vim.deepcopy(config.defaults.agent)
    vim.env.ANNODIFF_AGENT_PARENT_SESSION = nil
  end)
end)

-- RIKER-0259: an answer showed up too far up after the file gained lines above its
-- line and the review was refreshed. Threads kept the line number they were asked
-- on; a file reload left annotation marks at stale rows too.
describe("threads follow their line", function()
  local repo = vim.fn.resolve(vim.fn.tempname())
  vim.fn.mkdir(repo, "p")
  sh(repo, { "git", "init", "-q", "-b", "main" })
  local long = "local long = { " .. string.rep("'word', ", 40) .. "}"
  local base = { long, "local a = 1", long, "local b = 2", "local c = 3", "return a" }
  vim.fn.writefile(base, repo .. "/w.lua")
  sh(repo, { "git", "add", "-A" })
  sh(repo, { "git", "commit", "-q", "-m", "init" })
  -- line 4 changed, line 6 added
  local work = { long, "local a = 1", long, "local b = 20", "local c = 3", "local d = 4", "return a" }
  vim.fn.writefile(work, repo .. "/w.lua")
  vim.cmd.cd(repo)
  vim.env.FAKE_CLAUDE_RECORD = repo .. "/rec"
  vim.env.FAKE_CLAUDE_MODE = "ok"
  config.options.agent = { binary = fake, auto_show = false } -- keep focus in the diff for these
  quiet(function()
    vim.cmd("Annodiff --inline HEAD")
  end)
  local s = require("annodiff.view").current()
  vim.wo[s.win_new].wrap = true

  --- Buffer row each thread's / annotation's rows are drawn under: { [first row text] = row }.
  local function drawn()
    local out = {}
    for _, m in ipairs(api.nvim_buf_get_extmarks(s.buf_new, annotate.ns, 0, -1, { details = true })) do
      for _, line in ipairs(m[4].virt_lines or {}) do
        local parts = {}
        for _, chunk in ipairs(line) do
          table.insert(parts, chunk[1])
        end
        local text = vim.trim(table.concat(parts))
        if text:find("^⟢ Q:") or text:find("^▍") then
          out[text] = m[2] + 1
        end
      end
    end
    return out
  end

  local function reload(lines)
    vim.fn.writefile(lines, repo .. "/w.lua")
    -- a later mtime, or checktime may not see the change within the same second
    local t = os.time() + 5
    vim.uv.fs_utime(repo .. "/w.lua", t, t)
  end

  it("asks on wrapped-file lines land under their line", function()
    api.nvim_set_current_win(s.win_new)
    api.nvim_win_set_cursor(s.win_new, { 6, 0 })
    press("\\cwhy d?<C-s>")
    local t = s.threads:get("w.lua", 6, "+")
    truthy(t, "thread on the added line")
    wait_status(t, "idle")
    api.nvim_win_set_cursor(s.win_new, { 5, 0 })
    press("\\anote on c<C-s>")
    eq({ ["⟢ Q: why d?"] = 6, ["▍ note on c"] = 5 }, drawn())
  end)

  it("an edit above in the real buffer moves the thread with its line", function()
    api.nvim_buf_set_lines(s.buf_new, 0, 0, false, { "-- typed" })
    annotate.render(s)
    eq({ ["⟢ Q: why d?"] = 7, ["▍ note on c"] = 6 }, drawn())
    truthy(s.threads:get("w.lua", 7, "+"), "thread re-keyed to its new line")
    api.nvim_buf_call(s.buf_new, function()
      vim.cmd("silent write")
    end)
    eq(false, vim.bo[s.buf_new].modified)
  end)

  it("lines added above on disk + checktime + refresh: both follow", function()
    local lines = vim.list_extend({ "-- one", "-- two" }, api.nvim_buf_get_lines(s.buf_new, 0, -1, false))
    reload(lines)
    vim.cmd("checktime")
    quiet(function()
      require("annodiff.view").refresh(s)
    end)
    eq("local d = 4", api.nvim_buf_get_lines(s.buf_new, 8, 9, false)[1])
    eq({ ["⟢ Q: why d?"] = 9, ["▍ note on c"] = 8 }, drawn())
  end)

  it("lines added above on disk + refresh alone (refresh reloads the file): both follow", function()
    local lines = vim.list_extend({ "-- three" }, api.nvim_buf_get_lines(s.buf_new, 0, -1, false))
    reload(lines)
    quiet(function()
      require("annodiff.view").refresh(s)
    end)
    eq("local d = 4", api.nvim_buf_get_lines(s.buf_new, 9, 10, false)[1])
    eq({ ["⟢ Q: why d?"] = 10, ["▍ note on c"] = 9 }, drawn())
  end)

  it("\\c on the moved line opens its thread, not a new one", function()
    api.nvim_set_current_win(s.win_new)
    api.nvim_win_set_cursor(s.win_new, { 10, 0 })
    press("\\c")
    truthy(s.overlay, "thread window open")
    press("q")
    quiet(function()
      vim.cmd("AnnodiffClose")
    end)
    config.options.agent = vim.deepcopy(config.defaults.agent)
  end)
end)

-- RIKER-0286: the answer's thread window opens by itself when the answer
-- arrives, unless the owner is busy (typing, another float); then it waits
-- for them to come back to the review in normal mode.
describe("answers show themselves", function()
  local repo = vim.fn.resolve(vim.fn.tempname())
  vim.fn.mkdir(repo, "p")
  sh(repo, { "git", "init", "-q", "-b", "main" })
  vim.fn.writefile({ "one", "two", "three" }, repo .. "/g.txt")
  sh(repo, { "git", "add", "-A" })
  sh(repo, { "git", "commit", "-q", "-m", "init" })
  vim.fn.writefile({ "one", "TWO", "three", "four" }, repo .. "/g.txt")
  vim.cmd.cd(repo)
  vim.env.FAKE_CLAUDE_RECORD = repo .. "/rec"
  vim.env.FAKE_CLAUDE_MODE = "slow"
  vim.env.FAKE_CLAUDE_PAUSE = "0.4"
  config.options.agent = { binary = fake }
  quiet(function()
    vim.cmd("Annodiff --split HEAD")
  end)
  local s = require("annodiff.view").current()

  local notes = {}
  local orig_notify = vim.notify
  vim.notify = function(msg)
    table.insert(notes, msg)
  end

  it("typing a note when the answer lands: no focus steal, a notice, then it opens back in the diff", function()
    api.nvim_set_current_win(s.win_new)
    api.nvim_win_set_cursor(s.win_new, { 2, 0 })
    press("\\cwhy caps?<C-s>")
    local t = s.threads:get("g.txt", 2, "+")
    truthy(t, "thread created")
    eq("streaming", t.status)
    -- start a note on line 4; the answer lands while its input float has focus
    -- (the test feed ends insert mode; the float stays open, as mid-typing)
    api.nvim_win_set_cursor(s.win_new, { 4, 0 })
    press("\\amid-sen")
    local input_win = api.nvim_get_current_win()
    truthy(input_win ~= s.win_new, "annotation input open")
    vim.wait(5000, function()
      return t.status == "idle"
    end, 20)
    vim.wait(50, function()
      return false
    end)
    eq("idle", t.status)
    eq("late", t.turns[1].answer)
    eq(nil, s.overlay, "no thread window over the input")
    eq(input_win, api.nvim_get_current_win())
    eq("annodiff: answer ready: g.txt:2 (+) · \\c on the line opens it", notes[#notes])
    eq({ t.id }, s.answers_waiting)
    -- finish the note: back in the diff, normal mode, the answer opens
    press("Atence<C-s>")
    vim.wait(500, function()
      return s.overlay ~= nil
    end, 10)
    truthy(s.overlay, "thread window opened once back in the diff")
    eq(t.id, s.overlay.thread)
    eq(s.overlay.win, api.nvim_get_current_win())
    eq("mid-sentence", s.store:find("g.txt", 4, "+").text)
    eq({}, s.answers_waiting)
    press("q")
    eq(nil, s.overlay)
  end)

  it("not while typing: insert mode, a pending operator, another tab or float", function()
    local ask = require("annodiff.ask")
    api.nvim_set_current_win(s.win_new)
    eq(true, ask.safe_to_show(s))
    local get_mode = api.nvim_get_mode
    for _, m in ipairs({ "i", "no", "v", "c", "t" }) do
      api.nvim_get_mode = function()
        return { mode = m, blocking = false }
      end
      local ok = ask.safe_to_show(s)
      api.nvim_get_mode = get_mode
      eq(false, ok, "mode " .. m)
    end
    api.nvim_set_current_win(s.win_tree)
    eq(true, ask.safe_to_show(s), "the tree counts as the review")
    vim.cmd("tabnew")
    eq(false, ask.safe_to_show(s), "another tab")
    vim.cmd("tabclose")
    api.nvim_set_current_tabpage(s.tab)
    api.nvim_set_current_win(s.win_new)
  end)

  it("opening the thread by hand clears it from the waiting list", function()
    s.answers_waiting = {}
    local t = s.threads:get("g.txt", 2, "+")
    table.insert(s.answers_waiting, t.id)
    api.nvim_set_current_win(s.win_new)
    api.nvim_win_set_cursor(s.win_new, { 2, 0 })
    press("\\c")
    truthy(s.overlay, "opened")
    eq({}, s.answers_waiting)
    press("q")
  end)

  it("a canceled answer does not open", function()
    vim.env.FAKE_CLAUDE_MODE = "hang"
    api.nvim_set_current_win(s.win_new)
    press("\\Cfile?<C-s>")
    local t = s.threads:get("g.txt", 0, "")
    vim.wait(3000, function()
      return t.turns[1].answer == "thinking"
    end, 20)
    require("annodiff.ask").cancel(s, t)
    vim.wait(3000, function()
      return t.status == "failed"
    end, 20)
    vim.wait(100, function()
      return false
    end)
    eq("canceled", t.err)
    eq(nil, s.overlay)
    eq({}, s.answers_waiting)
    vim.env.FAKE_CLAUDE_MODE = "slow"
  end)

  it("agent.auto_show = false leaves it closed and says nothing", function()
    config.options.agent = { binary = fake, auto_show = false }
    local before = #notes
    api.nvim_set_current_win(s.win_new)
    api.nvim_win_set_cursor(s.win_new, { 3, 0 })
    press("\\cand this?<C-s>")
    local t = s.threads:get("g.txt", 3, " ")
    vim.wait(5000, function()
      return t.status == "idle"
    end, 20)
    vim.wait(100, function()
      return false
    end)
    eq("idle", t.status)
    eq(nil, s.overlay)
    eq(s.win_new, api.nvim_get_current_win())
    for i = before + 1, #notes do
      eq(nil, notes[i]:find("answer ready", 1, true), notes[i])
    end
  end)

  it("cleanup", function()
    vim.notify = orig_notify
    quiet(function()
      vim.cmd("AnnodiffClose")
    end)
    config.options.agent = vim.deepcopy(config.defaults.agent)
    vim.env.FAKE_CLAUDE_PAUSE = nil
  end)
end)

-- RIKER-0329: the thread window takes most of the editor, capped on big
-- screens, and never spills past the editor on small ones.
describe("thread window size", function()
  local geometry = require("annodiff.ask").overlay_geometry

  local function fits(columns, lines)
    local w, h, row, col = geometry(columns, lines)
    truthy(w >= 1 and h >= 1, ("%dx%d: positive size"):format(columns, lines))
    truthy(col + w + 2 <= columns, ("%dx%d: fits across with its border"):format(columns, lines))
    truthy(row + h + 2 <= lines, ("%dx%d: fits down with its border"):format(columns, lines))
    return w, h, row, col
  end

  it("a typical terminal: 90% wide, 85% tall, centred", function()
    local w, h, row, col = fits(120, 40)
    eq(108, w)
    eq(34, h)
    eq(2, row)
    eq(5, col)
  end)

  it("bigger than the old 100x30 box on a 160x50 editor", function()
    local w, h = fits(160, 50)
    eq(140, w) -- capped: 90% would be 144
    eq(42, h)
    truthy(w > 100 and h > 30, "larger than before")
  end)

  it("a huge screen is capped so lines stay readable", function()
    local w, h = fits(400, 120)
    eq(140, w)
    eq(60, h)
  end)

  it("small terminals stay inside the editor", function()
    for _, size in ipairs({ { 80, 24 }, { 40, 12 }, { 20, 6 }, { 10, 4 }, { 3, 3 }, { 1, 1 } }) do
      if size[1] > 2 and size[2] > 2 then
        fits(size[1], size[2])
      else
        local w, h = geometry(size[1], size[2])
        eq({ 1, 1 }, { w, h }, "degenerate editor: smallest window nvim accepts")
      end
    end
  end)
end)

describe("promote rewrites the agreed suggestion", function()
  local claude = require("annodiff.agent.claude")
  local repo = vim.fn.resolve(vim.fn.tempname())
  vim.fn.mkdir(repo, "p")
  sh(repo, { "git", "init", "-q", "-b", "main" })
  vim.fn.writefile({ "local a = 1", "local b = 2", "return a + b" }, repo .. "/f.lua")
  sh(repo, { "git", "add", "-A" })
  sh(repo, { "git", "commit", "-q", "-m", "init" })
  vim.fn.writefile({ "local a = 1", "local b = 20", "return a + b" }, repo .. "/f.lua")
  vim.cmd.cd(repo)
  vim.env.FAKE_CLAUDE_RECORD = repo .. "/rec"
  vim.env.FAKE_CLAUDE_MODE = "ok"
  config.options.agent = { binary = fake, auto_show = false } -- keep focus in the diff
  quiet(function()
    vim.cmd("Annodiff --split HEAD")
  end)
  local s = require("annodiff.view").current()

  -- stub the agent call: record what it was given, answer when told to
  local real_rewrite = claude.rewrite
  local calls, pending = {}, nil
  claude.rewrite = function(cfg, rcfg, prompt, work_dir, on_done)
    table.insert(calls, { cfg = cfg, rcfg = rcfg, prompt = prompt, work_dir = work_dir })
    pending = on_done
    return { cancel = function() end }
  end
  local function reply(text, err)
    local cb = pending
    pending = nil
    cb(text, err)
    vim.wait(20, function()
      return false
    end)
  end

  api.nvim_win_set_cursor(s.win_new, { 2, 0 })
  press("\\cshould b be 20?<C-s>")
  local t = s.threads:get("f.lua", 2, "+")
  wait_status(t, "idle")

  local function promote()
    api.nvim_set_current_win(s.win_new)
    api.nvim_win_set_cursor(s.win_new, { 2, 0 })
    press("\\c")
    press("y")
  end

  it("y asks the cheap model with the whole thread and does not block", function()
    promote()
    eq(1, #calls)
    eq("haiku", calls[1].rcfg.model)
    eq(fake, calls[1].cfg.binary)
    eq(s.root, calls[1].work_dir)
    local p = calls[1].prompt
    truthy(p:find("Annotation for: f.lua:2 (+)", 1, true), p)
    truthy(p:find("The line: local b = 20", 1, true), p)
    truthy(p:find("Reviewer: should b be 20?\n\nAssistant: hello", 1, true), p)
    -- nothing opened yet: the UI is free while the rewrite runs
    eq(nil, s.overlay)
    eq(s.win_new, api.nvim_get_current_win(), "focus back in the diff, no input open yet")
  end)

  it("a second y while the rewrite runs starts no second call", function()
    quiet(promote)
    eq(1, #calls)
  end)

  it("the rewritten note seeds the annotation input", function()
    reply("Keep `b` at 20: the total must be 21.")
    eq("Keep `b` at 20: the total must be 21.", api.nvim_get_current_line())
    press("<C-s>")
    local a = s.store:find("f.lua", 2, "+")
    eq("Keep `b` at 20: the total must be 21.", a.text)
    eq("local b = 20", a.anchor)
  end)

  it("a failed or timed-out rewrite falls back to the answer, below the existing note", function()
    local warned
    local orig = vim.notify
    vim.notify = function(msg, level)
      if level == vim.log.levels.WARN then
        warned = msg
      end
    end
    promote()
    reply(nil, "timed out")
    vim.notify = orig
    truthy(warned and warned:find("timed out", 1, true), warned)
    local lines = api.nvim_buf_get_lines(0, 0, -1, false)
    eq({ "Keep `b` at 20: the total must be 21.", "", "hello" }, lines)
    press("<Esc>")
    vim.wait(20, function()
      return false
    end)
  end)

  it("rewrite = false skips the pass", function()
    config.options.agent = { binary = fake, auto_show = false, rewrite = false }
    local before = #calls
    if api.nvim_win_get_config(0).relative ~= "" then
      api.nvim_win_close(0, true)
    end
    promote()
    eq(before, #calls)
    eq("hello", api.nvim_buf_get_lines(0, -2, -1, false)[1])
    api.nvim_win_close(0, true)
  end)

  it("the model is configurable", function()
    config.options.agent = { binary = fake, auto_show = false, rewrite = { model = "claude-haiku-5-5", timeout_ms = 5000 } }
    promote()
    eq("claude-haiku-5-5", calls[#calls].rcfg.model)
    eq(5000, calls[#calls].rcfg.timeout_ms)
    reply(nil, "canceled") -- a canceled rewrite opens nothing
    eq("", api.nvim_win_get_config(0).relative)
  end)

  -- RIKER-0294: a promoted answer is long, so its input is large and centred
  local function size_of_promote_input()
    promote()
    local win = api.nvim_get_current_win()
    local c = api.nvim_win_get_config(win)
    local got = { relative = c.relative, w = api.nvim_win_get_width(win), h = api.nvim_win_get_height(win) }
    press("<Esc>")
    vim.wait(20, function()
      return false
    end)
    return got
  end

  it("the promote input is large and centred in the editor", function()
    config.options.agent = { binary = fake, auto_show = false, rewrite = false }
    local got = size_of_promote_input()
    local w, h = annotate.input_geometry(vim.o.columns, vim.o.lines - vim.o.cmdheight)
    eq({ relative = "editor", w = w, h = h }, got)
    truthy(got.w > math.min(80, math.max(40, math.floor(vim.o.columns * 0.5))), "wider than the small input")
    truthy(got.h > 5, "taller than the small input")
  end)

  it("the promote input size is configurable", function()
    config.options.agent = { binary = fake, auto_show = false, rewrite = false, promote_input = { width = 50, height = 0.5 } }
    local got = size_of_promote_input()
    eq(50, got.w)
    eq(math.floor((vim.o.lines - vim.o.cmdheight) * 0.5), got.h)
  end)

  it("the normal annotation input keeps its small size under the cursor", function()
    api.nvim_set_current_win(s.win_new)
    api.nvim_win_set_cursor(s.win_new, { 3, 0 })
    press("\\a")
    local win = api.nvim_get_current_win()
    eq("win", api.nvim_win_get_config(win).relative, "under the cursor (nvim reports cursor floats as win)")
    eq(5, api.nvim_win_get_height(win))
    eq(math.min(80, math.max(40, math.floor(vim.o.columns * 0.5))), api.nvim_win_get_width(win))
    press("<Esc><Esc>")
    vim.wait(20, function()
      return false
    end)
  end)

  claude.rewrite = real_rewrite
  quiet(function()
    vim.cmd("AnnodiffClose")
  end)
  config.options.agent = vim.deepcopy(config.defaults.agent)
end)

-- RIKER-0294: the promote input takes most of the editor, capped on big
-- screens, and never spills past the editor on small ones.
describe("promote input size", function()
  local geometry = annotate.input_geometry

  local function fits(columns, lines, size)
    local w, h, row, col = geometry(columns, lines, size)
    truthy(w >= 1 and h >= 1, ("%dx%d: positive size"):format(columns, lines))
    truthy(col + w + 2 <= columns, ("%dx%d: fits across with its border"):format(columns, lines))
    truthy(row + h + 2 <= lines, ("%dx%d: fits down with its border"):format(columns, lines))
    return w, h, row, col
  end

  it("a typical terminal: 80% wide, 60% tall, centred", function()
    local w, h, row, col = fits(120, 40)
    eq(96, w)
    eq(24, h)
    eq(7, row)
    eq(11, col)
  end)

  it("a huge screen is capped in width so lines stay readable", function()
    local w, h = fits(400, 120)
    eq(140, w)
    eq(72, h)
  end)

  it("sizes are fractions or cells, and a partial size keeps the other default", function()
    local function wh(size)
      local w, h = fits(120, 40, size)
      return { w, h }
    end
    eq({ 60, 20 }, wh({ width = 60, height = 20 }))
    eq({ 118, 24 }, wh({ width = 1 })) -- 100% minus the border
    eq({ 96, 10 }, wh({ height = 0.25 }))
  end)

  it("sizes larger than the editor are capped to it", function()
    local w, h = fits(80, 24, { width = 500, height = 500 })
    eq(78, w)
    eq(22, h)
  end)

  it("small terminals stay inside the editor", function()
    for _, size in ipairs({ { 80, 24 }, { 40, 12 }, { 20, 6 }, { 10, 4 }, { 3, 3 } }) do
      fits(size[1], size[2])
    end
    local w, h = geometry(1, 1)
    eq({ 1, 1 }, { w, h }, "degenerate editor: smallest window nvim accepts")
  end)
end)
