-- skills/annodiff/scripts/last_answer.py: the agent's last answer from a Claude transcript,
-- the input of `open.sh --last` (/annodiff last).
local root = vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p")))
local script = root .. "/skills/annodiff/scripts/last_answer.py"

-- A transcript as Claude Code writes it: one JSON entry per line, each linked to its parent.
local function transcript(entries)
  local lines, parent = {}, nil
  for i, e in ipairs(entries) do
    e.uuid = e.uuid or ("%08d-0000-0000-0000-000000000000"):format(i)
    if e.parentUuid == nil and not e.root then
      e.parentUuid = parent
    end
    e.root = nil
    e.sessionId = "s1"
    parent = e.uuid
    table.insert(lines, vim.json.encode(e))
  end
  local path = vim.fn.tempname() .. ".jsonl"
  vim.fn.writefile(lines, path)
  return path
end

local function prompt(text)
  return { type = "user", message = { role = "user", content = text } }
end
local function says(...)
  local blocks = {}
  for _, t in ipairs({ ... }) do
    table.insert(blocks, { type = "text", text = t })
  end
  return { type = "assistant", message = { role = "assistant", content = blocks } }
end
local function tool(name)
  return { type = "assistant", message = { role = "assistant", content = { { type = "tool_use", id = "t", name = name, input = {} } } } }
end
local function result()
  return { type = "user", message = { role = "user", content = { { type = "tool_result", tool_use_id = "t", content = "ok" } } } }
end
local function meta(text)
  return { type = "user", isMeta = true, message = { role = "user", content = { { type = "text", text = text } } } }
end

local function run(args, env)
  local res = vim.system(vim.list_extend({ "python3", "-I", script }, args), { text = true, env = env }):wait()
  return res.code, res.stdout, res.stderr
end

describe("last_answer.py", function()
  it("prints the final message of the last finished turn, leaving out the turn asking", function()
    local t = transcript({
      prompt("first question"),
      says("first answer"),
      prompt("plan the cache"),
      says("I am reading the code."),
      tool("Bash"),
      result(),
      says("## Plan\n\n1. Add a cache.\n2. Test it."),
      prompt("<command-message>annodiff</command-message>\n<command-name>/annodiff</command-name>\n<command-args>last</command-args>"),
      meta("Base directory for this skill: ..."),
      says("Opening it."),
      tool("Bash"),
    })
    local code, out = run({ "--transcript", t })
    eq(0, code)
    eq("## Plan\n\n1. Add a cache.\n2. Test it.\n", out)
  end)

  it("--include-current takes the newest turn (a Stop hook, where it just ended)", function()
    local t = transcript({ prompt("q1"), says("a1"), prompt("q2"), says("a2") })
    local _, out = run({ "--transcript", t, "--include-current" })
    eq("a2\n", out)
    _, out = run({ "--transcript", t })
    eq("a1\n", out)
  end)

  it("joins the text blocks of the final message and keeps them verbatim", function()
    local t = transcript({ prompt("q"), says("part one\n", "  part two  "), says("part three"), prompt("now") })
    local _, out = run({ "--transcript", t })
    eq("part one\n\n  part two  \n\npart three\n", out)
  end)

  it("skips turns with no text (a local /command) back to the last answer", function()
    local t = transcript({
      prompt("q"),
      says("the answer"),
      prompt("<command-name>/plugin</command-name>"),
      { type = "user", message = { role = "user", content = "<local-command-stdout>ok</local-command-stdout>" } },
      prompt("/annodiff last"),
    })
    local _, out = run({ "--transcript", t })
    eq("the answer\n", out)
  end)

  it("follows the live branch, not a rewound one written later in the file", function()
    local t = transcript({
      { uuid = "a", type = "user", message = { content = "q" } },
      { uuid = "b", type = "assistant", message = { content = { { type = "text", text = "old answer" } } } },
      { uuid = "c", parentUuid = "b", type = "user", message = { content = "abandoned prompt" } },
      { uuid = "d", parentUuid = "c", type = "assistant", message = { content = { { type = "text", text = "abandoned answer" } } } },
      -- the user rewound to "b" and asked again
      { uuid = "e", parentUuid = "b", type = "user", message = { content = "/annodiff last" } },
    })
    local _, out = run({ "--transcript", t })
    eq("old answer\n", out)
  end)

  it("ignores subagent (sidechain) text and crosses a compact boundary", function()
    local t = transcript({
      prompt("q"),
      says("answer before compaction"),
      { uuid = "cb", root = true, type = "system", subtype = "compact_boundary", logicalParentUuid = "00000002-0000-0000-0000-000000000000" },
      { type = "user", isCompactSummary = true, message = { content = "summary of the session" } },
      { type = "assistant", isSidechain = true, message = { content = { { type = "text", text = "subagent text" } } } },
      prompt("/annodiff last"),
    })
    local _, out = run({ "--transcript", t })
    eq("answer before compaction\n", out)
  end)

  it("errors when there is no answer yet", function()
    local t = transcript({ prompt("only the question") })
    local code, out, err = run({ "--transcript", t })
    eq(1, code)
    eq("", out)
    truthy(err:find("no agent answer yet", 1, true), err)
  end)

  it("finds the session's transcript from CLAUDE_CODE_SESSION_ID", function()
    local cfg = vim.fn.tempname()
    vim.fn.mkdir(cfg .. "/projects/-some-project", "p")
    local t = transcript({ prompt("q"), says("from the session file"), prompt("now") })
    vim.uv.fs_rename(t, cfg .. "/projects/-some-project/abc-123.jsonl")
    local code, out = run({}, { CLAUDE_CONFIG_DIR = cfg, CLAUDE_CODE_SESSION_ID = "abc-123" })
    eq(0, code)
    eq("from the session file\n", out)
    local _, _, err = run({}, { CLAUDE_CONFIG_DIR = cfg, CLAUDE_CODE_SESSION_ID = "nope" })
    truthy(err:find("no Claude transcript found", 1, true), err)
  end)

  it("--out-dir writes one file per answer, named for its first words, and reuses it", function()
    local dir = vim.fn.tempname()
    local t = transcript({ prompt("q"), says("# Cache plan: v2\n\nbody"), prompt("now") })
    local _, out = run({ "--transcript", t, "--out-dir", dir })
    local path = vim.trim(out)
    eq("cache-plan-v2.md", vim.fs.basename(path))
    eq("00000002", vim.fs.basename(vim.fs.dirname(path)))
    eq({ "# Cache plan: v2", "", "body" }, vim.fn.readfile(path))
    local _, again = run({ "--transcript", t, "--out-dir", dir })
    eq(out, again)
  end)
end)
