-- Rex configuration. Run `rex config check`, then `rex config reload`.
require("remote") -- first: actions defined after it run on the session's host
require("actions")
require("plugins")
require("keys")

-- OpenCode resume after a Rex restart (reported by the opencode-osc7577
-- plugin). The `oc` alias runs `opencode --auto`, so keep --auto on resume.
-- The built-in rule trusts only `opencode --session <id>`.
rex.set("resume.trust.opencode", {
  command = { "opencode", "--session", rex.match.id },
  flags = {
    ["--auto"] = "keep",
    ["--session"] = { "drop", values = 1 },
    ["-s"] = { "drop", values = 1 },
    ["--continue"] = "drop",
    ["-c"] = "drop",
    ["--prompt"] = { "drop", values = 1 },
  },
})

-- Fix low-contrast inline code pills in light themes (Catppuccin Latte)
rex.set("theme.minimum_contrast", 4.5)
