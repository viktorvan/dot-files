-- tmux-style keys with the prefix ctrl+a.
-- Symbols are bound for the macOS "Swedish - Pro" layout: Rex matches the key
-- without shift, so " is shift+2 and $ is alt+4.
local P = "ctrl+a>"
local function bind(key, action, args) rex.bind(P .. key, action, args) end

-- Programs that use ctrl+a themselves still receive it
bind("ctrl+a", "pane.send_key", { key = "ctrl+a" })

-- Panes
bind("shift+5", "pane.split", { direction = "right" }) -- %
bind("shift+2", "pane.split", { direction = "down" })  -- "
for _, dir in ipairs({ "left", "down", "up", "right" }) do
  bind(dir, "pane.focus", { direction = dir })
end
bind("x", "close_pane") -- also closes the last pane, and its tab
bind("z", "pane.zoom")
bind("shift+1", "pane.move_to_new_tab") -- !
bind("o", "pane.focus_next")
bind("alt+8", "pane.copy_mode.enter") -- [

-- Tabs
bind("c", "client.tab.new")
bind("n", "client.tab.next")
bind("p", "client.tab.previous")
bind(",", "client.tab.rename")
bind("shift+6", "close_tab_confirm") -- & (asks first, see actions.lua)
for i = 1, 9 do
  bind(tostring(i), "client.tab.goto", { index = i })
end

-- Sessions
bind("s", "session.switch")
bind("alt+4", "session.rename")     -- $
bind("shift+8", "session.previous") -- (
bind("shift+9", "session.next")     -- )

-- Resize mode: arrows resize, shift+arrows resize in big steps
rex.mode("resize", { exclusive = true })
bind("r", "client.mode.enter", { name = "resize" })
for _, dir in ipairs({ "left", "down", "up", "right" }) do
  rex.bind("resize/" .. dir, "pane.resize", { direction = dir })
  rex.bind("resize/shift+" .. dir, "pane.resize", { direction = dir, amount = 15 })
end
rex.bind("resize/shift+0", "pane.balance") -- =
rex.bind("resize/enter", "client.mode.exit")

-- Agents and programs by state (working, blocked, done, failed) in the sidebar.
-- pane.view_activity only works when another tab has activity, else the key
-- reaches the terminal.
bind("g", "client.sidebar.activity.toggle")

-- Copy text with hints (rex-thumbs, see plugins.lua)
bind("f", "thumbs")

-- Floating programs (see actions.lua)
bind("alt+g", "float_toggle", { command = "lazygit" })
bind("alt+b", "float_toggle", { command = "btop" })

-- Worktrees (rex-worktrunk, see plugins.lua)
bind("shift+g", "worktree")        -- switch / create
bind("alt+d", "worktree_remove")   -- closes the worktree's session
bind("alt+p", "worktree_pr")       -- open a GitHub PR as a worktree

-- Colemak navigation across Neovim windows and Rex panes (no prefix).
-- The key goes on to Neovim when it is the foreground program.
for key, direction in pairs({ m = "left", n = "down", e = "up", i = "right" }) do
  rex.bind("alt+" .. key, "smart_splits_focus", { direction = direction, key = "alt+" .. key })
end
