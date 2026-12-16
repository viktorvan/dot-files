-- Colemak alt+m/n/e/i: move between Neovim windows and, at an edge, Rex panes.
-- The Rex half is in ~/.config/rex/plugins.lua. Outside Rex (no REX_BLOCK),
-- the keys only move between Neovim windows.
-- Pinned to reviewed commits. Only focus is used: the Rex backend's resize can
-- fail halfway through a nested layout, so it is removed below.
return {
  {
    "smart-splits-nvim/smart-splits.nvim",
    commit = "5fd4fe53c2df2009e689f61511e3c474a9eccbaf", -- v3.0.0
    pin = true,
    main = "smart-splits",
    dependencies = {
      {
        "rawnly/smart-splits-backend-rex",
        commit = "13950be0566162a54d8e5225dadf6de2399e2ea4",
        pin = true,
        main = "smart-splits-backend-rex",
        opts = { timeout = 300 }, -- ms to wait for the rex CLI at an edge
      },
    },
    opts = {
      move = {
        -- Called at a Neovim edge when Rex did not move focus (outside Rex,
        -- or at Rex's outer edge). Inside Herdr, hand off to Herdr's panes;
        -- elsewhere, stop.
        at_edge = function(ctx)
          if vim.env.HERDR_ENV ~= "1" then return end
          vim.system(
            { "herdr", "pane", "focus", "--current", "--direction", ctx.direction },
            { text = true },
            function(result)
              if result.code ~= 0 then
                vim.schedule(function()
                  vim.notify("Herdr navigation failed: " .. (result.stderr or ""), vim.log.levels.WARN)
                end)
              end
            end
          )
        end,
      },
      log = { file = false },
      mux = {
        warn_if_unusable = false,
        backend = function()
          local backend = vim.tbl_extend("force", {}, require("smart-splits-backend-rex"))
          backend.resize = nil
          return backend
        end,
      },
    },
    keys = function()
      local keys = {}
      -- { alt key, macOS Option character fallback, direction }
      local directions = {
        { "m", "˛", "left" },
        { "n", "‘", "down" },
        { "e", "é", "up" },
        { "i", "ı", "right" },
      }
      for _, d in ipairs(directions) do
        local alt, char, direction = d[1], d[2], d[3]
        local cmd = "<Cmd>lua require('smart-splits').move_cursor_" .. direction .. "()<CR>"
        local desc = "Move " .. direction
        keys[#keys + 1] = { "<A-" .. alt .. ">", cmd, mode = { "n", "i" }, desc = desc }
        keys[#keys + 1] = { "<A-" .. alt .. ">", "<C-\\><C-n>" .. cmd, mode = "t", desc = desc }
        -- Normal mode only, so the characters can still be typed in insert mode.
        keys[#keys + 1] = { char, cmd, mode = "n", desc = desc }
      end
      return keys
    end,
  },
}
