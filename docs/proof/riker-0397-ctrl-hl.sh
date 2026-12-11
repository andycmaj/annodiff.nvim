#!/usr/bin/env bash
# RIKER-0397: <C-h>/<C-l> move between the tree and diff windows, and past the left edge go
# on to the tmux pane beside Neovim through vim-tmux-navigator. Real tmux, real Neovim with
# the user's own config (vim-tmux-navigator installed), this checkout loaded the way
# skills/annodiff/scripts/open.sh loads it.
# usage: riker-0397-ctrl-hl.sh <annodiff checkout> <scratch dir>
set -u
W="$1"; S="$2"
T() { tmux -L ad397 "$@"; }; T kill-server 2>/dev/null
r="$S/r397"; rm -rf "$r"; mkdir -p "$r"; cd "$r" || exit 1
git init -q; printf 'a\nb\n' > f.txt; git add .; git -c user.name=t -c user.email=t@t commit -qm i; printf 'a\nB\n' > f.txt
# panes: 0 cat | 1 nvim | 2 cat
T -f /dev/null new-session -d -x 240 -y 40 -c "$r" "stty -echo; exec cat >/dev/null"
T split-window -h -c "$r" "nvim -c 'set rtp^=$W | runtime plugin/annodiff.lua | Annodiff --split'"
T split-window -h -c "$r" "stty -echo; exec cat >/dev/null"
T select-pane -t 1
sleep 5
# which review window has focus: tree, old or new
win() {
  T send-keys -t 1 Escape ":lua local s, w = require('annodiff.view').current(), vim.api.nvim_get_current_win(); vim.fn.writefile({w == s.win_tree and 'tree' or w == s.win_old and 'old' or w == s.win_new and 'new' or 'other'}, '$r/w')" Enter
  sleep 0.4; cat "$r/w"
}
where() { printf 'nvim window: %-5s active tmux pane: %s\n' "$(win)" "$(T display-message -p '#{pane_index}')"; }
key() { T send-keys -t 1 "$1"; sleep 0.6; printf '%-5s ' "$1"; where; }
T send-keys -t 1 ":lua vim.fn.writefile({debug.getinfo(require('annodiff.view').focus_step).source, vim.fn.exists(':TmuxNavigateLeft')}, '$r/src')" Enter; sleep 0.4
echo "focus_step from: $(head -1 "$r/src" | sed "s|$W|<checkout>|")   :TmuxNavigateLeft exists: $(tail -1 "$r/src")"
echo "tmux panes: 0 cat | 1 nvim | 2 cat"
printf '%-5s ' start; where
key C-h; key C-h          # new -> old -> tree, tmux untouched
key C-h                   # tree is the left edge: tmux pane 0
T select-pane -t 1
key C-l; key C-l          # tree -> old -> new
key C-l                   # new is the right edge: tmux pane 2
T kill-server
