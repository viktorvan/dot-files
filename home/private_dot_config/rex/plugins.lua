-- Third-party plugins. Each is a git clone in ~/.local/share/rex/plugins,
-- checked out at a reviewed commit. To update one, review the diff first:
--   git -C ~/.local/share/rex/plugins/NAME fetch
--   git -C ~/.local/share/rex/plugins/NAME diff HEAD origin/HEAD
--   git -C ~/.local/share/rex/plugins/NAME checkout <reviewed commit>
--
--   rex-worktrunk             1ff9ba6fea2f31b37be23a028041abd49b0f42a5 + local patch
--                             (branch local-wt-timeout: wt list with list.timeout-ms=300)
--   smart-splits-backend-rex  13950be0566162a54d8e5225dadf6de2399e2ea4
--   rex-thumbs                9ce32328986cd5a95263c71f649051306edba7e9 + local patch
--                             (branch local-colors: colors, size wait, original colors)
--   rex-types                 876e9d3531aa5a245c9eaa9b1c34ae0d818c13b9 (editor only, see .luarc.json)

local actions = require("actions")
local PLUGINS = os.getenv("HOME") .. "/.local/share/rex/plugins"

-- Load a plugin. A failure is logged and doesn't stop the rest of the config.
local function load(name, fn)
  local ok, err = pcall(fn)
  if not ok then rex.log("warn", name .. " not loaded: " .. tostring(err)) end
  return ok
end

-- Worktrees through worktrunk: a Rex session per worktree.
-- Not installed: the README's worktrunk post-remove hook. It would close a
-- worktree's whole session (every terminal in it) on any `wt remove`/`wt merge`.
local worktrunk_script = PLUGINS .. "/rex-worktrunk/worktrunk.sh"

-- Session label for a new worktree session: "<repo> · MED-1234 <rest>",
-- where rest is the branch without its prefix (such as viktor/) and the ID.
-- "viktor/med-123-fix-login" in Api -> "Api · MED-123 fix-login". A branch
-- without an ID gives "<repo> · <branch>". Only used when a session is
-- created. Rename one with prefix $.
local function issue_id(branch)
  return branch:match("^(%a+%-%d+)$") or branch:match("^(%a+%-%d+)[^%w]")
    or branch:match("[/_-](%a+%-%d+)$") or branch:match("[/_-](%a+%-%d+)[^%w]")
end

local function worktree_label(path, worktree)
  local repo = (worktree.main or path):match("([^/]+)/*$")
  local branch = worktree.branch
  if not branch or branch == "" then return nil end -- plugin default: folder name
  local name = branch:match("[^/]+$")
  local id = issue_id(name)
  if id then
    local i, j = name:find(id, 1, true)
    local rest = (name:sub(1, i - 1) .. name:sub(j + 1)):gsub("^[-_]+", ""):gsub("[-_]+$", "")
    name = rest ~= "" and (id:upper() .. " " .. rest) or id:upper()
  end
  return repo .. " · " .. name
end

load("rex-worktrunk", function()
  dofile(PLUGINS .. "/rex-worktrunk/init.lua").setup{
    base = "@",
    picker = "native",
    group = "session",
    label = worktree_label,
  }
end)

-- Neovim-aware focus. Forwards the key to Neovim when it is the foreground
-- program; Neovim moves between its windows and hands off to Rex at an edge.
-- Only smart_splits_focus is used: the plugin's resize can fail halfway.
load("smart-splits-rex", function()
  dofile(PLUGINS .. "/smart-splits-backend-rex/rex/lua/smart-splits-rex/init.lua").setup({})
end)

-- Copy text from the screen by its hint, like tmux-fingers. Lowercase hint:
-- copy. Shift and the hint: copy and type it into the pane.
-- Hint letters: Colemak home row first.
load("rex-thumbs", function()
  dofile(PLUGINS .. "/rex-thumbs/init.lua").setup{
    key = false, -- bound in keys.lua
    alphabet = "arstneiodhwfpluyqzxcvbkmgj",
    -- Redraw the pane with its own colors; only matches and hints change.
    original_colors = true,
    -- Catppuccin Latte. text is used
    -- only when the original colors can't be read.
    colors = {
      text = "#6c6f85",    -- Subtext 0: other text stays readable
      match = "#e64553",   -- Maroon
      hint_fg = "#eff1f5", -- Base
      hint_bg = "#e64553", -- Maroon
    },
  }
end)

-- The login shell runs argv, so PATH has Homebrew. Arguments are not parsed
-- as shell syntax.
local function login(argv)
  local command = { os.getenv("SHELL") or "/bin/zsh", "-lc", 'exec "$@"', "rex" }
  for _, arg in ipairs(argv) do command[#command + 1] = arg end
  return command
end

-- worktree_pr: pick an open GitHub PR of the focused pane's repo and open it
-- as a worktree session through rex-worktrunk (`wt switch pr:N`).
rex.action{
  name = "worktree_pr",
  title = "Worktree: open GitHub PR…",
  category = "Worktree",
  run = function(ctx)
    local cwd = actions.block_cwd(ctx.block_id)
    if not cwd then error("can't tell the focused pane's directory", 0) end

    local r, err = rex.exec(login{
      "gh", "pr", "list", "--limit", "100",
      "--json", "number,title,headRefName,author,isDraft",
    }, { cwd = cwd, timeout = 20 })
    if not r then error("can't run gh: " .. tostring(err), 0) end
    if not r.ok then
      error("gh pr list failed: " .. ((r.stderr or ""):match("[^\n]+") or "no output"), 0)
    end

    local prs = rex.json.decode(r.stdout)
    if type(prs) ~= "table" or #prs == 0 then error("no open pull requests", 0) end
    local items = {}
    for _, pr in ipairs(prs) do
      items[#items + 1] = {
        id = tostring(pr.number),
        title = "#" .. pr.number .. " " .. (pr.title or ""),
        subtitle = (pr.headRefName or "") .. ((pr.author and pr.author.login) and (" · " .. pr.author.login) or ""),
        detail = pr.isDraft and "draft" or nil,
        icon = "branch",
      }
    end

    local number = rex.ui.pick{
      title = "Open PR as worktree",
      placeholder = "Filter pull requests",
      items = items,
    }
    if number == nil then return end
    if not tostring(number):match("^%d+$") then error("not a PR number: " .. tostring(number), 0) end

    -- Run worktrunk in a float, so its hooks and prompts can be seen. The
    -- script then opens the worktree's session with `rex do worktree_go`.
    local _, lerr = rex.session.new_layer{
      bounds = { 0.15, 0.1, 0.7, 0.8 },
      focus = true,
      layout = { block = {
        flavor = "com.superlogical.terminal.shell",
        label = "worktree pr:" .. number,
        options = { command = { worktrunk_script, "switch", "pr:" .. number }, cwd = cwd },
      } },
    }
    if lerr then error(lerr, 0) end
  end,
}
