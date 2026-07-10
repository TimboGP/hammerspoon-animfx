--- === AnimFX ===
---
--- A small, generic animation engine for Hammerspoon: an event registry
--- (on/emit) plus self-contained, named effects (currently just `wiggle`).
--- Deliberately has no knowledge of any particular window-management tool -
--- it animates whatever `hs.window` (or other target) it's handed. Mirrors
--- the architecture of the sibling Neovim plugin animfx.nvim (an event
--- registry decoupled from effects), while adding a shared progress/setter
--- tween abstraction that animfx.nvim doesn't have.

local obj = {}
obj.__index = obj

obj.name = "AnimFX"
obj.version = "0.1.0"
obj.author = "tboehm"
obj.license = "MIT"
obj.homepage = "https://github.com/TimboGP/hammerspoon-animfx"

obj.spoonPath = hs.spoons.scriptPath()

local EventBus = dofile(obj.spoonPath .. "engine.lua")
local tween = dofile(obj.spoonPath .. "tween.lua")
local effects = dofile(obj.spoonPath .. "effects.lua")(tween)

function obj:init()
  self._bus = EventBus.new()
  self._active = {} -- handle -> true, for obj:stop() to cancel every in-flight animation
  return self
end

function obj:start()
  return self
end

-- Cancels every in-flight animation - called on hs.reload()/Spoon teardown
-- so nothing keeps ticking against a torn-down consumer.
function obj:stop()
  for handle in pairs(self._active) do
    pcall(handle.cancel)
  end
  self._active = {}
  return self
end

function obj:on(event, fn)
  return self._bus:on(event, fn)
end

function obj:off(event, id)
  return self._bus:off(event, id)
end

function obj:emit(event, data)
  return self._bus:emit(event, data)
end

-- Generic named-effect entry point. New effects just call effects.register()
-- in effects.lua - no changes needed here to expose them.
function obj:run(effectName, target, opts)
  local fn = effects.get(effectName)
  assert(fn, "AnimFX: unknown effect '" .. tostring(effectName) .. "'")

  opts = opts or {}
  local userOnComplete = opts.onComplete
  local wrapped = {}
  for k, v in pairs(opts) do wrapped[k] = v end

  local handle
  wrapped.onComplete = function(cancelled)
    self._active[handle] = nil
    if userOnComplete then userOnComplete(cancelled) end
  end

  handle = fn(target, wrapped)
  self._active[handle] = true
  return handle
end

-- Sugar for the common case.
function obj:wiggle(window, opts)
  return self:run("wiggle", window, opts)
end

-- Sugar for the slide effect (eased translation by opts.dx/opts.dy).
function obj:slide(window, opts)
  return self:run("slide", window, opts)
end

return obj
