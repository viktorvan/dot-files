-- float_toggle: open a program in a floating window, or minimize and restore it.
-- The floating window is found by its block label on each press. When the
-- program exits (for example `q` in lazygit), the pane and its layer close.

local terminal = "com.superlogical.terminal"
local bounds = { 0.025, 0.025, 0.95, 0.95 }

local function active_window(view)
  for _, w in ipairs(view.windows or {}) do
    if w.window_id == view.active_window_id then return w end
  end
end

local function find_layer(window, label)
  for _, layer in ipairs(window.layers or {}) do
    if layer.kind ~= "tiled" then
      for _, b in ipairs(layer.blocks or {}) do
        if b.label == label then return layer end
      end
    end
  end
end

local function layer_has_block(layer, block_id)
  for _, b in ipairs(layer.blocks or {}) do
    if b.block_id == block_id then return true end
  end
  return false
end

-- The pane's directory: the one the shell reported, else the foreground process's.
local function block_cwd(block_id)
  if not block_id then return nil end
  local pwd = rex.block.call(terminal, "pwd", { block_id = block_id })
  if pwd and pwd.pwd and pwd.pwd ~= "" then return pwd.pwd end
  local proc = rex.block.call(terminal, "process", { block_id = block_id })
  if proc and proc.foreground and proc.foreground.cwd then
    return proc.foreground.cwd
  end
end

rex.action{
  name = "float_toggle",
  title = "Toggle Floating Program",
  description = "Open a program in a floating window. Press again to minimize or restore it.",
  category = "Panes",
  args = { command = "string", label = "string?" },
  run = function(ctx, args)
    local label = args.label or args.command
    local view, err = rex.session.view{}
    if not view then error(err, 0) end
    local window = active_window(view)
    if not window then error("no active window", 0) end

    local layer = find_layer(window, label)
    if layer then
      local focused = layer_has_block(layer, window.focused_block_id)
      local minimize = layer.state ~= "minimized" and focused
      local _, serr = rex.session.set_layer_state{
        layer_id = layer.layer_id,
        state = minimize and "minimized" or "normal",
        focus = not minimize,
      }
      if serr then error(serr, 0) end
      return
    end

    local options = { command = { args.command } }
    local cwd = block_cwd(ctx.block_id or window.focused_block_id)
    if cwd then options.cwd = cwd end
    local _, nerr = rex.session.new_layer{
      window_id = window.window_id,
      bounds = bounds,
      focus = true,
      layout = { block = { flavor = terminal .. ".shell", label = label, options = options } },
    }
    if nerr then error(nerr, 0) end
  end,
}

-- close_pane: close the focused pane. Unlike pane.close, it also closes the
-- last pane of a tab, which closes the tab (as in tmux).
rex.action{
  name = "close_pane",
  title = "Close Pane (Including Last)",
  category = "Panes",
  run = function(ctx)
    if not ctx.block_id then error("no focused pane", 0) end
    local _, err = rex.call("block.close", {
      session_id = ctx.session_id,
      block_id = ctx.block_id,
      undoable = true,
    })
    if err then error(err, 0) end
  end,
}

-- close_tab_confirm: ask in the command palette, then close the active tab.
rex.action{
  name = "close_tab_confirm",
  title = "Close Tab (Confirm)…",
  category = "Tabs",
  run = function(ctx)
    local answer = rex.ui.pick{
      title = "Close this tab?",
      items = {
        { id = "close", title = "Close tab" },
        { id = "cancel", title = "Cancel" },
      },
    }
    if answer ~= "close" then return end
    local _, err = rex.call("session.close_window", {
      session_id = ctx.session_id,
      undoable = true,
    })
    if err then error(err, 0) end
  end,
}

return { block_cwd = block_cwd }
