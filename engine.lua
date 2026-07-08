-- Pure event registry: event name -> ordered list of pcall-isolated
-- handlers. No animation math here, no knowledge of effects or windows -
-- mirrors animfx.nvim's on/emit idea (lua/animfx/init.lua), minus the
-- Neovim-specific `User` autocmd machinery, which has no Hammerspoon
-- equivalent.
local M = {}
M.__index = M

function M.new()
  return setmetatable({ handlers = {}, nextId = 1 }, M)
end

-- Registers fn against event; returns an id usable with :off. Multiple
-- handlers on the same event run in registration order.
function M:on(event, fn)
  assert(type(event) == "string", "AnimFX: event must be a string")
  assert(type(fn) == "function", "AnimFX: fn must be a function")
  self.handlers[event] = self.handlers[event] or {}
  local id = self.nextId
  self.nextId = id + 1
  table.insert(self.handlers[event], { id = id, fn = fn })
  return id
end

function M:off(event, id)
  local list = self.handlers[event]
  if not list then return end
  for i = #list, 1, -1 do
    if list[i].id == id then table.remove(list, i) end
  end
end

-- Snapshots the handler list before iterating, so a handler registering or
-- removing another handler mid-emit can't corrupt this pass. Each handler
-- is pcall-isolated so one throwing effect never blocks the rest.
function M:emit(event, data)
  local list = self.handlers[event]
  if not list then return end
  local snapshot = { table.unpack(list) }
  for _, entry in ipairs(snapshot) do
    local ok, err = pcall(entry.fn, data)
    if not ok then
      print(("AnimFX: handler for '%s' errored: %s"):format(event, tostring(err)))
    end
  end
end

return M
