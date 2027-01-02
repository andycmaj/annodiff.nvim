-- End-to-end: a real git repo, :Annodiff, native diff windows, navigation.
local api = vim.api

local function sh(dir, cmd)
  local res = vim.system(cmd, { cwd = dir, text = true }):wait()
  assert(res.code == 0, table.concat(cmd, " ") .. "\n" .. (res.stderr or ""))
  return res.stdout
end

local function write(dir, path, lines)
  local full = vim.fs.joinpath(dir, path)
  vim.fn.mkdir(vim.fs.dirname(full), "p")
  vim.fn.writefile(lines, full)
end

local function make_repo()
  local dir = vim.fn.resolve(vim.fn.tempname())
  vim.fn.mkdir(dir, "p")
  sh(dir, { "git", "init", "-q", "-b", "main" })
  write(dir, "src/app.lua", { "local a = 1", "local b = 2", "local c = 3", "return a + b + c" })
  write(dir, "src/old_name.lua", { "return 'moved'", "-- same", "-- content", "-- here" })
  write(dir, "gone.txt", { "bye" })
  write(dir, "README.md", { "# demo", "", "text" })
  sh(dir, { "git", "add", "-A" })
  sh(dir, { "git", "commit", "-q", "-m", "init" })
  -- working changes vs HEAD
  write(dir, "src/app.lua", { "local a = 1", "local b = 20", "local c = 3", "return a + b + c", "-- tail" })
  sh(dir, { "git", "mv", "src/old_name.lua", "src/new_name.lua" })
  sh(dir, { "git", "rm", "-q", "gone.txt" })
  write(dir, "docs/new.md", { "fresh" })
  sh(dir, { "git", "add", "docs/new.md" })
  return dir
end

local function tree_lines(s)
  return api.nvim_buf_get_lines(s.buf_tree, 0, -1, false)
end

local function buf_lines(win)
  return api.nvim_buf_get_lines(api.nvim_win_get_buf(win), 0, -1, false)
end

local function path_of(s)
  return s.files[s.current].path
end

local function press(keys)
  api.nvim_feedkeys(api.nvim_replace_termcodes(keys, true, false, true), "mx", false)
end

describe(":Annodiff HEAD", function()
  local repo = make_repo()
  vim.cmd.cd(repo)
  local tabs_before = #api.nvim_list_tabpages()
  vim.cmd("Annodiff --split HEAD")
  local s = require("annodiff.view").current()

  it("opens a review tab with tree + two diff windows", function()
    truthy(s, "session")
    eq(tabs_before + 1, #api.nvim_list_tabpages())
    eq(3, #api.nvim_tabpage_list_wins(s.tab))
    eq(true, vim.wo[s.win_old].diff)
    eq(true, vim.wo[s.win_new].diff)
    eq(false, vim.wo[s.win_tree].diff)
    eq(35, api.nvim_win_get_width(s.win_tree))
    eq(s.win_new, api.nvim_get_current_win())
  end)

  it("renders the tree", function()
    eq({
      "HEAD → worktree",
      "4 files",
      "▾ docs/",
      "  A new.md",
      "▾ src/",
      "  M app.lua",
      "  R new_name.lua ← src/old_name.lua",
      "D gone.txt",
    }, tree_lines(s))
  end)

  it("first file: added file, empty left side", function()
    eq("docs/new.md", path_of(s))
    eq({ "" }, buf_lines(s.win_old))
    eq({ "fresh" }, buf_lines(s.win_new))
  end)

  it("worktree side is the real, editable file buffer", function()
    local buf = api.nvim_win_get_buf(s.win_new)
    eq(vim.fs.joinpath(repo, "docs/new.md"), api.nvim_buf_get_name(buf))
    eq("", vim.bo[buf].buftype)
    eq(true, vim.bo[buf].modifiable)
    eq("markdown", vim.bo[buf].filetype)
  end)

  it("<Tab> moves to the next file; left side is HEAD content, read-only", function()
    press("<Tab>")
    eq("src/app.lua", path_of(s))
    eq({ "local a = 1", "local b = 2", "local c = 3", "return a + b + c" }, buf_lines(s.win_old))
    local old = api.nvim_win_get_buf(s.win_old)
    eq("nofile", vim.bo[old].buftype)
    eq(false, vim.bo[old].modifiable)
    eq("lua", vim.bo[old].filetype)
    eq(s.win_new, api.nvim_get_current_win())
  end)

  it("lands on the first hunk", function()
    eq(2, api.nvim_win_get_cursor(s.win_new)[1])
  end)

  it("]c walks hunks, then crosses into the next file", function()
    press("]c")
    eq("src/app.lua", path_of(s))
    eq(5, api.nvim_win_get_cursor(s.win_new)[1])
    press("]c")
    eq("src/new_name.lua", path_of(s))
  end)

  it("renames diff against the old path", function()
    eq(buf_lines(s.win_old), buf_lines(s.win_new))
  end)

  it("[c at the first hunk goes back to the previous file's last hunk", function()
    press("[c")
    eq("src/app.lua", path_of(s))
    eq(5, api.nvim_win_get_cursor(s.win_new)[1])
  end)

  it("deleted file: right side empty scratch", function()
    press("<Tab><Tab>")
    eq("gone.txt", path_of(s))
    eq({ "bye" }, buf_lines(s.win_old))
    eq({ "" }, buf_lines(s.win_new))
    eq("nofile", vim.bo[api.nvim_win_get_buf(s.win_new)].buftype)
  end)

  it("<Tab> past the last file stays put", function()
    press("<Tab>")
    eq("gone.txt", path_of(s))
  end)

  it("tree <CR> opens a file and focuses the diff", function()
    api.nvim_set_current_win(s.win_tree)
    api.nvim_win_set_cursor(s.win_tree, { 6, 0 }) -- "  M app.lua"
    press("<CR>")
    eq("src/app.lua", path_of(s))
    eq(s.win_new, api.nvim_get_current_win())
  end)

  it("tree <CR> on a directory collapses it", function()
    api.nvim_set_current_win(s.win_tree)
    api.nvim_win_set_cursor(s.win_tree, { 3, 0 })
    press("<CR>")
    eq("▸ docs/", tree_lines(s)[3])
    eq("▾ src/", tree_lines(s)[4])
    press("<CR>")
    eq("  A new.md", tree_lines(s)[4])
  end)

  it("edits in the real buffer update the diff live", function()
    api.nvim_set_current_win(s.win_new)
    local buf = api.nvim_win_get_buf(s.win_new)
    api.nvim_buf_set_lines(buf, 1, 2, false, { "local b = 2" })
    vim.cmd("diffupdate")
    eq(0, vim.fn.diff_hlID(2, 1), "line 2 no longer differs")
    vim.cmd("silent write")
  end)

  it("R refreshes the file list", function()
    vim.fn.writefile({ "local a = 1", "local b = 2", "local c = 3", "return a + b + c" }, repo .. "/src/app.lua")
    vim.cmd("checktime")
    api.nvim_set_current_win(s.win_tree)
    press("R")
    eq("3 files", tree_lines(s)[2])
    eq(nil, vim.tbl_contains(tree_lines(s), "  M app.lua") or nil)
  end)

  it("navigation maps leave the real buffer when the review moves on", function()
    local real = api.nvim_win_get_buf(s.win_new)
    eq("", vim.bo[real].buftype)
    truthy(vim.fn.maparg("<Tab>", "n", false, true).buffer == 1)
    press("<Tab>")
    local has = false
    for _, m in ipairs(api.nvim_buf_get_keymap(real, "n")) do
      if m.lhs == "<Tab>" then
        has = true
      end
    end
    eq(false, has)
  end)

  it("\\w / \\W cycle tree -> old -> new, wrapping", function()
    api.nvim_set_current_win(s.win_new)
    press("\\w")
    eq(s.win_tree, api.nvim_get_current_win())
    press("\\w")
    eq(s.win_old, api.nvim_get_current_win())
    press("\\w")
    eq(s.win_new, api.nvim_get_current_win())
    press("\\W")
    eq(s.win_old, api.nvim_get_current_win())
    press("\\W\\W")
    eq(s.win_new, api.nvim_get_current_win())
  end)

  it("\\w in the inline layout cycles tree <-> diff", function()
    local view = require("annodiff.view")
    view.set_layout(s, "inline")
    api.nvim_set_current_win(s.win_new)
    press("\\w")
    eq(s.win_tree, api.nvim_get_current_win())
    press("\\w")
    eq(s.win_new, api.nvim_get_current_win())
    view.set_layout(s, "split")
    api.nvim_set_current_win(s.win_new)
  end)

  it("\\e focuses the tree, and from the tree goes back to the diff", function()
    api.nvim_set_current_win(s.win_old)
    press("\\e")
    eq(s.win_tree, api.nvim_get_current_win())
    press("\\e")
    eq(s.win_new, api.nvim_get_current_win())
  end)

  it("\\f picks any file, filtered ones too, and opens it", function()
    local orig = vim.ui.select
    local shown
    vim.ui.select = function(items, opts, on_choice)
      shown = vim.tbl_map(opts.format_item, items)
      for _, it in ipairs(items) do
        if it.entry.path == "docs/new.md" then
          on_choice(it)
        end
      end
    end
    s.filter = "annotated" -- hides every file but the open one in the tree
    api.nvim_set_current_win(s.win_tree)
    press("\\f")
    vim.ui.select = orig
    s.filter = nil
    require("annodiff.view").render_tree(s)
    eq(#s.files, #shown)
    truthy(vim.tbl_contains(shown, "R src/new_name.lua ← src/old_name.lua (open)"), vim.inspect(shown))
    eq("docs/new.md", path_of(s))
    eq(s.win_new, api.nvim_get_current_win())
  end)

  it("pane / picker maps leave the real buffer when the review moves on", function()
    require("annodiff.view").open_file(s, 2) -- src/new_name.lua: the real file
    local real = api.nvim_win_get_buf(s.win_new)
    eq("", vim.bo[real].buftype)
    require("annodiff.view").open_file(s, 3)
    for _, m in ipairs(api.nvim_buf_get_keymap(real, "n")) do
      truthy(m.lhs ~= "\\w" and m.lhs ~= "\\f" and m.lhs ~= "\\e", m.lhs)
    end
  end)

  it("q closes the review tab", function()
    api.nvim_set_current_win(s.win_tree)
    press("q")
    eq(tabs_before, #api.nvim_list_tabpages())
    eq(nil, require("annodiff.view").current())
  end)
end)

describe(":Annodiff ranges and modes", function()
  local repo = make_repo()
  vim.cmd.cd(repo)
  sh(repo, { "git", "commit", "-qam", "second" })
  sh(repo, { "git", "checkout", "-q", "-b", "feature" })
  write(repo, "README.md", { "# demo", "", "text", "feature line" })
  sh(repo, { "git", "commit", "-q", "-am", "feature" })

  it("A...B uses the merge base and read-only sides", function()
    vim.cmd("Annodiff --split main...feature")
    local s = require("annodiff.view").current()
    eq({ "README.md" }, vim.tbl_map(function(e)
      return e.path
    end, s.files))
    eq({ "# demo", "", "text" }, buf_lines(s.win_old))
    eq({ "# demo", "", "text", "feature line" }, buf_lines(s.win_new))
    eq("nofile", vim.bo[api.nvim_win_get_buf(s.win_new)].buftype)
    vim.cmd("AnnodiffClose")
  end)

  it("--staged compares HEAD to the index", function()
    write(repo, "README.md", { "staged" })
    sh(repo, { "git", "add", "README.md" })
    write(repo, "README.md", { "unstaged" })
    vim.cmd("Annodiff --staged")
    local s = require("annodiff.view").current()
    eq({ "staged" }, buf_lines(s.win_new))
    vim.cmd("AnnodiffClose")
  end)

  it("no args compares the index to the worktree", function()
    vim.cmd("Annodiff --split")
    local s = require("annodiff.view").current()
    eq({ "staged" }, buf_lines(s.win_old))
    eq({ "unstaged" }, buf_lines(s.win_new))
    vim.cmd("AnnodiffClose")
  end)

  it("binary files get a placeholder, no diff", function()
    local f = io.open(repo .. "/img.bin", "wb")
    f:write("\0\1\2\3")
    f:close()
    sh(repo, { "git", "add", "img.bin" })
    vim.cmd("Annodiff --staged")
    local s = require("annodiff.view").current()
    local idx
    for i, e in ipairs(s.files) do
      if e.path == "img.bin" then
        idx = i
      end
    end
    require("annodiff.view").open_file(s, idx)
    eq("Binary file: img.bin", buf_lines(s.win_new)[1])
    eq(false, vim.wo[s.win_new].diff)
    vim.cmd("AnnodiffClose")
  end)

  it("bad ref reports an error and opens nothing", function()
    local tabs = #api.nvim_list_tabpages()
    local msgs = {}
    local orig = vim.notify
    vim.notify = function(m)
      table.insert(msgs, m)
    end
    vim.cmd("Annodiff nope-not-a-ref")
    vim.notify = orig
    eq(tabs, #api.nvim_list_tabpages())
    eq("annodiff: unknown revision: nope-not-a-ref", msgs[1])
  end)
end)

describe("default layout", function()
  local config = require("annodiff.config")
  local repo = make_repo()
  vim.cmd.cd(repo)
  sh(repo, { "git", "commit", "-qam", "second" })
  sh(repo, { "git", "checkout", "-q", "-b", "feature" })
  write(repo, "README.md", { "# demo", "", "text", "feature line" })
  sh(repo, { "git", "commit", "-q", "-am", "feature" })
  write(repo, "README.md", { "# demo", "", "text", "feature line", "wip" })

  local function open(args)
    vim.cmd("Annodiff " .. args)
    return require("annodiff.view").current()
  end

  it("is inline out of the box", function()
    eq("inline", config.defaults.layout)
    config.setup()
    eq("inline", config.options.layout)
  end)

  it("a ref vs the worktree opens inline on the real file", function()
    config.setup()
    local s = open("HEAD")
    eq("inline", s.layout)
    eq(nil, s.win_old)
    eq(2, #api.nvim_tabpage_list_wins(s.tab))
    eq(repo .. "/README.md", api.nvim_buf_get_name(api.nvim_win_get_buf(s.win_new)))
    eq("", vim.bo[api.nvim_win_get_buf(s.win_new)].buftype)
    vim.cmd("AnnodiffClose")
  end)

  it("A...B opens inline with a read-only new side", function()
    config.setup()
    local s = open("main...feature")
    eq("inline", s.layout)
    eq(nil, s.win_old)
    eq({ "# demo", "", "text", "feature line" }, buf_lines(s.win_new))
    eq("nofile", vim.bo[api.nvim_win_get_buf(s.win_new)].buftype)
    vim.cmd("AnnodiffClose")
  end)

  it("setup({ layout = 'split' }) wins over the default", function()
    config.setup({ layout = "split" })
    local s = open("HEAD")
    eq("split", s.layout)
    eq(3, #api.nvim_tabpage_list_wins(s.tab))
    eq(true, vim.wo[s.win_old].diff)
    vim.cmd("AnnodiffClose")
    config.setup()
  end)

  it("--split on the command wins over the inline default", function()
    config.setup()
    local s = open("--split HEAD")
    eq("split", s.layout)
    eq(3, #api.nvim_tabpage_list_wins(s.tab))
    vim.cmd("AnnodiffClose")
  end)

  it("the toggle still switches an inline review to split", function()
    config.setup()
    local s = open("HEAD")
    vim.cmd("AnnodiffLayout")
    eq("split", s.layout)
    eq(3, #api.nvim_tabpage_list_wins(s.tab))
    vim.cmd("AnnodiffClose")
  end)
end)

describe("<C-h> / <C-l> move between tree and diff", function()
  local view = require("annodiff.view")
  local config = require("annodiff.config")
  local repo = make_repo()
  vim.cmd.cd(repo)

  -- vim-tmux-navigator stand-in: records each call
  local calls = {}
  local function stub_navigator()
    calls = {}
    api.nvim_create_user_command("TmuxNavigateLeft", function()
      table.insert(calls, "left")
    end, {})
    api.nvim_create_user_command("TmuxNavigateRight", function()
      table.insert(calls, "right")
    end, {})
  end
  local function drop_navigator()
    pcall(api.nvim_del_user_command, "TmuxNavigateLeft")
    pcall(api.nvim_del_user_command, "TmuxNavigateRight")
  end

  it("split: tree -> old -> new and back", function()
    vim.cmd("Annodiff --split HEAD")
    local s = view.current()
    api.nvim_set_current_win(s.win_tree)
    press("<C-l>")
    eq(s.win_old, api.nvim_get_current_win())
    press("<C-l>")
    eq(s.win_new, api.nvim_get_current_win())
    press("<C-h>")
    eq(s.win_old, api.nvim_get_current_win())
    press("<C-h>")
    eq(s.win_tree, api.nvim_get_current_win())
    vim.cmd("AnnodiffClose")
  end)

  it("inline: tree <-> diff", function()
    vim.cmd("Annodiff --inline HEAD")
    local s = view.current()
    api.nvim_set_current_win(s.win_tree)
    press("<C-l>")
    eq(s.win_new, api.nvim_get_current_win())
    press("<C-h>")
    eq(s.win_tree, api.nvim_get_current_win())
    vim.cmd("AnnodiffClose")
  end)

  it("works from the real (worktree) file buffer", function()
    vim.cmd("Annodiff --split HEAD")
    local s = view.current()
    view.open_file(s, 2, { focus = "new" }) -- src/app.lua: the real file
    eq("", vim.bo[api.nvim_win_get_buf(s.win_new)].buftype)
    press("<C-h>")
    eq(s.win_old, api.nvim_get_current_win())
    vim.cmd("AnnodiffClose")
  end)

  it("past the outer edge hands off to vim-tmux-navigator; inside, it does not", function()
    stub_navigator()
    vim.cmd("Annodiff --split HEAD")
    local s = view.current()
    api.nvim_set_current_win(s.win_tree)
    press("<C-l>")
    eq({}, calls)
    api.nvim_set_current_win(s.win_tree)
    press("<C-h>")
    eq({ "left" }, calls)
    api.nvim_set_current_win(s.win_new)
    press("<C-l>")
    eq({ "left", "right" }, calls)
    vim.cmd("AnnodiffClose")
    drop_navigator()
  end)

  it("past the outer edge without vim-tmux-navigator: :wincmd, focus stays", function()
    vim.cmd("Annodiff --split HEAD")
    local s = view.current()
    api.nvim_set_current_win(s.win_tree)
    press("<C-h>")
    eq(s.win_tree, api.nvim_get_current_win())
    api.nvim_set_current_win(s.win_new)
    press("<C-l>")
    eq(s.win_new, api.nvim_get_current_win())
    vim.cmd("AnnodiffClose")
  end)

  it("leave the real file buffer when the review moves on", function()
    vim.cmd("Annodiff --split HEAD")
    local s = view.current()
    view.open_file(s, 2, { focus = "new" })
    local real = api.nvim_win_get_buf(s.win_new)
    view.open_file(s, 1)
    for _, m in ipairs(api.nvim_buf_get_keymap(real, "n")) do
      truthy(m.lhs ~= "<C-H>" and m.lhs ~= "<C-L>", "still mapped: " .. m.lhs)
    end
    vim.cmd("AnnodiffClose")
  end)

  it("remap or turn off under keymaps", function()
    config.options.keymaps.focus_left = false
    config.options.keymaps.focus_right = "<M-l>"
    vim.cmd("Annodiff --split HEAD")
    local s = view.current()
    eq(vim.empty_dict(), vim.fn.maparg("<C-h>", "n", false, true))
    eq(1, vim.fn.maparg("<M-l>", "n", false, true).buffer)
    api.nvim_set_current_win(s.win_tree)
    press("<M-l>")
    eq(s.win_old, api.nvim_get_current_win())
    vim.cmd("AnnodiffClose")
    config.options.keymaps = vim.deepcopy(config.defaults.keymaps)
  end)
end)

-- RIKER-0512: a goto definition (here :edit, which puts a file in the window the same
-- way) opens a file outside the diff in a review window. The focus_tree key (\e)
-- and :AnnodiffBack must always lead back to the tree and the diff.
describe("back to the review after a jump to a file outside the diff", function()
  vim.g.maplocalleader = "\\"
  local view = require("annodiff.view")
  local BACK = "annodiff: back to the file under review"

  local function jump_repo()
    local dir = vim.fn.resolve(vim.fn.tempname())
    vim.fn.mkdir(dir, "p")
    sh(dir, { "git", "init", "-q", "-b", "main" })
    write(dir, "src/app.lua", { "local a = 1", "local b = 2", "return a + b" })
    write(dir, "src/lib.lua", { "-- not in the diff", "return 42" })
    sh(dir, { "git", "add", "-A" })
    sh(dir, { "git", "commit", "-q", "-m", "init" })
    write(dir, "src/app.lua", { "local a = 10", "local b = 2", "return a + b" })
    return dir
  end

  local function back_map(buf)
    for _, m in ipairs(api.nvim_buf_get_keymap(buf, "n")) do
      if m.lhs == "\\e" then
        return m
      end
    end
  end

  local function open(layout)
    vim.cmd.cd(jump_repo())
    local quiet = vim.notify
    vim.notify = function() end
    vim.cmd("Annodiff --" .. layout .. " HEAD")
    vim.notify = quiet
    return view.current()
  end

  local function close(s)
    view.close(s)
  end

  -- settle scheduled callbacks (the tree guard)
  local function settle()
    vim.wait(20, function()
      return false
    end)
  end

  local function name_of(win)
    return api.nvim_buf_get_name(api.nvim_win_get_buf(win))
  end

  for _, layout in ipairs({ "split", "inline" }) do
    for _, from in ipairs({ "new", "old", "tree" }) do
      if not (layout == "inline" and from == "old") then
        it(("%s layout, jump from the %s side: \\e restores the review"):format(layout, from), function()
          local s = open(layout)
          eq("src/app.lua", path_of(s))
          api.nvim_set_current_win(s["win_" .. from])
          vim.cmd("silent edit src/lib.lua")
          settle()
          local lib = api.nvim_get_current_buf()
          truthy(name_of(0):find("src/lib.lua$"), "lib.lua is the current buffer")
          if from == "tree" then
            -- the tree window keeps the tree; the file goes to the diff window
            eq(s.buf_tree, api.nvim_win_get_buf(s.win_tree))
            eq(s.win_new, api.nvim_get_current_win())
          end
          eq(BACK, (back_map(lib) or {}).desc, "\\e on the jumped-to file")
          for _, key in ipairs({ "<Tab>", "<C-h>", "<C-l>", "]c" }) do
            truthy(vim.fn.maparg(key, "n", false, true).buffer ~= 1, key .. " is not taken")
          end
          press("\\e")
          truthy(view.intact(s), "layout restored")
          eq(s.win_new, api.nvim_get_current_win(), "on the file under review")
          eq("src/app.lua", path_of(s))
          eq({ "local a = 10", "local b = 2", "return a + b" }, buf_lines(s.win_new))
          if layout == "split" then
            eq({ "local a = 1", "local b = 2", "return a + b" }, buf_lines(s.win_old))
            eq(true, vim.wo[s.win_old].diff)
            eq(true, vim.wo[s.win_new].diff)
          end
          eq(nil, back_map(lib), "the jumped-to file loses the key when you leave it")
          view.render_tree(s) -- the tree works again
          eq("M app.lua", vim.trim(tree_lines(s)[#tree_lines(s)]))
          close(s)
        end)
      end
    end
  end

  it("opening a review and switching files give no foreign map and no hint", function()
    local msgs = {}
    local orig = vim.notify
    vim.notify = function(m)
      table.insert(msgs, m)
    end
    vim.cmd.cd(jump_repo())
    vim.cmd("Annodiff HEAD")
    local s = view.current()
    view.refresh(s)
    vim.notify = orig
    eq({}, msgs)
    eq({}, s.foreign)
    eq("annodiff: focus the tree (from the tree: the diff)", back_map(api.nvim_win_get_buf(s.win_new)).desc)
    close(s)
  end)

  it("\\e keeps the line the new side was left on", function()
    local s = open("split")
    api.nvim_win_set_cursor(s.win_new, { 3, 0 })
    vim.cmd("silent edit src/lib.lua")
    press("\\e")
    eq(3, api.nvim_win_get_cursor(s.win_new)[1])
    close(s)
  end)

  it("old side: <C-o> after a jump shows the worktree file there; \\e puts HEAD back", function()
    local s = open("split")
    api.nvim_set_current_win(s.win_old)
    vim.cmd("silent edit src/lib.lua")
    vim.cmd('execute "normal! \\<C-o>"')
    settle()
    -- the old-side scratch is gone: the old window now shows the worktree file
    eq({ "local a = 10", "local b = 2", "return a + b" }, buf_lines(s.win_old))
    eq(false, view.intact(s))
    press("\\e") -- on the real file, which keeps the review's maps
    truthy(view.intact(s))
    eq({ "local a = 1", "local b = 2", "return a + b" }, buf_lines(s.win_old))
    eq(s.win_new, api.nvim_get_current_win())
    close(s)
  end)

  it("from a broken tree layout, \\e on the tree restores and goes to the diff", function()
    local s = open("split")
    api.nvim_set_current_win(s.win_old)
    vim.cmd("silent edit src/lib.lua") -- the old side is gone
    api.nvim_set_current_win(s.win_tree)
    press("\\e")
    truthy(view.intact(s))
    eq(s.win_new, api.nvim_get_current_win())
    close(s)
  end)

  it("in an intact review \\e still toggles tree and diff", function()
    local s = open("split")
    api.nvim_set_current_win(s.win_old)
    press("\\e")
    eq(s.win_tree, api.nvim_get_current_win())
    press("\\e")
    eq(s.win_new, api.nvim_get_current_win())
    close(s)
  end)

  it(":q on a jumped-to file in the diff window still closes the review", function()
    local s = open("split")
    local tabs = #api.nvim_list_tabpages()
    vim.cmd("silent edit src/lib.lua")
    vim.cmd("quit")
    vim.wait(50, function()
      return view.current() ~= s
    end)
    eq(tabs - 1, #api.nvim_list_tabpages())
    truthy(s.closing, "review closed")
  end)

  it("a buffer-local map of yours on \\e is kept", function()
    local s = open("split")
    vim.cmd("silent edit src/lib.lua")
    local lib = api.nvim_get_current_buf()
    vim.cmd("silent edit src/app.lua") -- leave lib.lua, then map on it
    vim.keymap.set("n", "\\e", "<Nop>", { buffer = lib, desc = "mine" })
    vim.cmd("silent buffer " .. lib)
    eq("mine", back_map(lib).desc)
    vim.cmd("AnnodiffBack") -- the command still works
    truthy(view.intact(s))
    eq("mine", back_map(lib).desc, "not deleted on leave")
    close(s)
    pcall(vim.keymap.del, "n", "\\e", { buffer = lib })
  end)

  it("the key stays out of other tabs and goes when the review closes", function()
    local s = open("split")
    vim.cmd("silent edit src/lib.lua")
    local lib = api.nvim_get_current_buf()
    truthy(back_map(lib))
    vim.cmd("tab sbuffer " .. lib) -- the same file in another tab
    eq(nil, back_map(lib), "not in another tab")
    -- :AnnodiffBack from another tab goes to the review and restores it
    vim.cmd("AnnodiffBack")
    eq(s.tab, api.nvim_get_current_tabpage())
    truthy(view.intact(s))
    eq(s.win_new, api.nvim_get_current_win(), "another tab counts as away: the file under review")
    api.nvim_set_current_win(s.win_new)
    vim.cmd("silent edit src/lib.lua")
    truthy(back_map(lib))
    close(s)
    eq(nil, back_map(lib), "gone after close")
    eq(false, api.nvim_buf_is_valid(s.buf_tree), "tree buffer deleted on close")
    vim.cmd("silent! tabonly")
  end)
end)
