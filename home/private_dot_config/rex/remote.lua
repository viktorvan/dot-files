-- Run custom actions on the host that holds the session.
--
-- The Rex app runs a key-bound action with the home server's config, also in
-- a session on another host. The action then sets ctx.server, and its
-- rex.exec, os.tmpname and file writes happen on the home server, not where
-- the panes run. So each action defined after this file is loaded forwards
-- itself to the same action on ctx.server. That host must have the same
-- config (~/.config/rex and ~/.local/share/rex/plugins).
--
-- On the session's own host ctx.server is nil, so the action runs there.

local define = rex.action
local origins = { key = true, palette = true, api = true }

-- Ask the app to perform a client action through the remote server. Queued
-- with rex.client.queue here, the app would look for the remote session on
-- the home server and fail with "not found on this server".
local function perform_remote(remote, ctx, action, args)
  local function apps(filter)
    local list = remote.call("client.list", filter)
    return list and list.clients or {}
  end
  local candidates = apps({ kinds = { "app" }, session_id = ctx.session_id })
  if #candidates == 0 then candidates = apps({ kinds = { "app" } }) end
  local last_err = "no Rex app is connected to " .. ctx.server
  for _, client in ipairs(candidates) do
    local _, err = remote.call("client.perform", {
      client_id = client.client_id, action = action, args = args,
      origin = origins[ctx.origin] and ctx.origin or nil,
    })
    if err == nil then return end
    last_err = err
  end
  error(last_err, 0)
end

local function forward(name, ctx, args)
  local request = {
    action = name,
    session_id = ctx.session_id,
    block_id = ctx.block_id,
    origin = origins[ctx.origin] and ctx.origin or nil,
  }
  if type(args) == "table" and next(args) ~= nil then request.args = args end
  local remote = rex.server(ctx.server)
  local result, err = remote.call("client.action", request)
  if err then error(ctx.server .. ": " .. tostring(err), 0) end
  for _, a in ipairs(result and result.client_actions or {}) do
    if type(a.args) == "table" and a.args.session_id then
      perform_remote(remote, ctx, a.action, a.args) -- such as session.select
    else
      rex.client.queue(a.action, a.args) -- acts on the focused pane
    end
  end
  return result and result.result
end

rex.action = function(definition)
  local run = definition.run
  if run then
    definition.run = function(ctx, args)
      if ctx and ctx.server then return forward(definition.name, ctx, args) end
      return run(ctx, args)
    end
  end
  return define(definition)
end
