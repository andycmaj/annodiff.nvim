local M = {}

---@class annodiff.Keymaps
---@field next_file string|false
---@field prev_file string|false
---@field next_hunk string|false
---@field prev_hunk string|false
---@field select string[]|string|false
---@field refresh string|false
---@field close string|false
---@field annotate string|false
---@field annotate_file string|false
---@field delete_annotation string|false
---@field list_annotations string|false
---@field next_annotation string|false
---@field prev_annotation string|false
---@field toggle_reviewed string|false
---@field tree_toggle_reviewed string|false
---@field filter_annotated string|false
---@field filter_unreviewed string|false
---@field send string|false
---@field tree_send string|false
---@field quit string|false
---@field ask string|false
---@field ask_file string|false
---@field toggle_layout string|false
---@field next_pane string|false
---@field prev_pane string|false
---@field focus_tree string|false
---@field pick_file string|false
---@field focus_left string|false
---@field focus_right string|false

---@class annodiff.Config
---@field tree_width integer
---@field layout "split"|"inline" default "inline"; per review `--split` / `--inline`, or toggle with `toggle_layout`
---@field history boolean write a revdiff-format history entry when a review with annotations closes
---@field history_dir? string default $REVDIFF_HISTORY_DIR or ~/.config/revdiff/history
---@field send_command? string default $ANNODIFF_SEND_COMMAND, then $REVDIFF_POST_FLUSH_COMMAND
---@field send_on_close boolean|"always" also $ANNODIFF_SEND_ON_CLOSE=1|always; "always": run the command on every close, empty stdin when nothing is new
---@field agent annodiff.AgentConfig|false
---@field keymaps annodiff.Keymaps
M.defaults = {
  tree_width = 35,
  layout = "inline", -- one window, removed lines drawn as ghost rows; or "split": old | new in diff mode
  history = true,
  history_dir = nil,
  send_command = nil, -- sh -c command; annotations on stdin (revdiff post-flush-command)
  send_on_close = false, -- also send on close when the set changed since the last send; "always": on every close, empty stdin when nothing is new
  -- inline questions to a read-only `claude -p`; false turns the feature off
  agent = {
    binary = "claude",
    model = nil,
    args = {}, -- extra CLI arguments, appended last
    system_prompt = nil, -- replaces the default answer guidance
    auto_show = true, -- open the thread window when its answer arrives (waits while you type)
    -- y in a thread: a cheap pass rewrites the agreed suggestion as an
    -- annotation before the input opens; false seeds the raw answer
    rewrite = {
      model = "haiku",
      timeout_ms = 30000, -- past this, the raw answer is used
      system_prompt = nil, -- replaces the default rewrite guidance
    },
    -- y: the annotation input for a promoted answer, centred; fractions of
    -- the editor (<= 1) or cells (> 1), always kept inside the editor
    promote_input = { width = 0.8, height = 0.6 },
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
    toggle_reviewed = "<localleader>r", -- diff windows; <Space> in the tree
    tree_toggle_reviewed = "<Space>",
    filter_annotated = "f",
    filter_unreviewed = "F",
    send = "<localleader>s",
    tree_send = "O",
    quit = "<localleader>q", -- send unsent annotations, close the reviews, quit Neovim
    ask = "<localleader>c", -- diff windows, normal / visual; opens the thread if there is one
    ask_file = "<localleader>C",
    toggle_layout = "<localleader>i",
    next_pane = "<localleader>w", -- tree -> old -> new -> tree
    prev_pane = "<localleader>W",
    -- from the tree, back to the diff. After a jump opened another file in a review
    -- window, it puts the review back and focuses the file under review; that file
    -- gets this key, and only it
    focus_tree = "<localleader>e",
    pick_file = "<localleader>f", -- vim.ui.select over the changed files (headings in doc mode)
    -- move between tree and diff windows; at the outer edge, :TmuxNavigateLeft/Right
    -- when vim-tmux-navigator is installed (on to the tmux pane), else :wincmd h/l
    focus_left = "<C-h>",
    focus_right = "<C-l>",
  },
}

---@type annodiff.Config
M.options = vim.deepcopy(M.defaults)

---@param opts? table
function M.setup(opts)
  M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
end

return M
