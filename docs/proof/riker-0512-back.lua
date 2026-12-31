-- Repro for RIKER-0512: ways to get stuck after a jump to a file outside the diff,
-- and :AnnodiffBack after each. nvim --clean --headless -l tests/run.lua docs/proof/riker-0512-back.lua
local api = vim.api
vim.g.maplocalleader = "\\"

local function sh(dir, cmd)
  local res = vim.system(cmd, { cwd = dir, text = true }):wait()
  assert(res.code == 0, table.concat(cmd, " ") .. "\n" .. (res.stderr or ""))
end

local function repo()
  local dir = vim.fn.resolve(vim.fn.tempname())
  vim.fn.mkdir(dir .. "/src", "p")
  sh(dir, { "git", "init", "-q", "-b", "main" })
  vim.fn.writefile({ "local a = 1", "return a" }, dir .. "/src/app.lua")
  vim.fn.writefile({ "-- helper, not in the diff", "return 42" }, dir .. "/src/lib.lua")
  sh(dir, { "git", "add", "-A" })
  sh(dir, { "git", "commit", "-q", "-m", "init" })
  vim.fn.writefile({ "local a = 2", "return a" }, dir .. "/src/app.lua")
  return dir
end

local function has_map(buf, lhs)
  for _, m in ipairs(api.nvim_buf_get_keymap(buf, "n")) do
    if m.lhs == lhs then
      return true
    end
  end
  return false
end

local function report(label, s)
  local out = { label }
  local function w(name, win)
    if not win or not api.nvim_win_is_valid(win) then
      table.insert(out, ("  %s: window gone"):format(name))
      return
    end
    local b = api.nvim_win_get_buf(win)
    table.insert(out, ("  %s: %s diff=%s tabmap=%s"):format(
      name, api.nvim_buf_get_name(b):gsub("^.*/annodiff", "annodiff"):gsub("^/.*/src/", "src/"), tostring(vim.wo[win].diff), tostring(has_map(b, "<Tab>"))))
  end
  w("tree", s.win_tree)
  w("old", s.win_old)
  w("new", s.win_new)
  table.insert(out, "  buf_tree valid: " .. tostring(api.nvim_buf_is_valid(s.buf_tree)))
  local ok, err = pcall(require("annodiff.view").render_tree, s)
  table.insert(out, "  render_tree: " .. (ok and "ok" or ("ERROR " .. tostring(err):gsub("\n.*", ""))))
  io.stdout:write(table.concat(out, "\n") .. "\n")
end

local view = require("annodiff.view")
for _, layout in ipairs({ "split", "inline" }) do
  for _, from in ipairs({ "new", "old", "tree" }) do
    if not (layout == "inline" and from == "old") then
      local dir = repo()
      vim.cmd.cd(dir)
      vim.cmd("Annodiff --" .. layout .. " HEAD")
      local s = view.current()
      api.nvim_set_current_win(s["win_" .. from])
      -- stand-in for goto definition: open another file in the same window
      vim.cmd.edit("src/lib.lua")
      vim.wait(20, function() return false end)
      report(("%s layout, jump from %s side:"):format(layout, from), s)
      if vim.fn.exists(":AnnodiffBack") == 2 then
        vim.cmd("AnnodiffBack")
        report("  ... then :AnnodiffBack (intact=" .. tostring(view.intact(s)) .. "):", s)
      else
        pcall(vim.cmd, 'execute "normal! \\<C-o>"')
        report("  ... then <C-o> (no way back in annodiff):", s)
      end
      vim.cmd("silent! AnnodiffClose")
      vim.cmd("silent! tabonly")
    end
  end
end
it("repro ran", function() end)
