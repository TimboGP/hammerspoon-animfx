--- === AnimFX ===
---
--- A small, generic animation engine for Hammerspoon: an event registry
--- (on/emit) plus self-contained, named effects (`wiggle`, `slide`) and
--- sequence/parallel/stagger combinators that compose them into larger
--- animations under a single cancellable handle.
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
local easing = dofile(obj.spoonPath .. "easing.lua")
local effects = dofile(obj.spoonPath .. "effects.lua")(tween, easing)
local timeline = dofile(obj.spoonPath .. "timeline.lua")(effects.get)

-- Exposed so consumers can build nested combinators (e.g. a parallel inside a
-- sequence): timeline.sequence/parallel/stagger/wait return starter functions
-- that any of the :sequence/:parallel/:stagger clip lists accept as a clip.
obj.timeline = timeline

-- Exposed so consumers can enumerate available easing curves or pass one
-- directly (e.g. AnimFX.easing.outBack) rather than by name string.
obj.easing = easing

-- Identity key for per-target interruption. hs.window handles are cheap
-- values: two handles to the *same* window don't compare equal, but they
-- share a stable :id(), so key on that when the target exposes one. Anything
-- without an id (a canvas, an arbitrary table) keys on the target itself by
-- reference, which is still a usable "same target" test for that object.
local function targetKey(target)
  if target ~= nil and (type(target) == "userdata" or type(target) == "table") then
    local ok, id = pcall(function() return target.id and target:id() end)
    if ok and id ~= nil then return id end
  end
  return target
end

function obj:init()
  self._bus = EventBus.new()
  self._active = {} -- handle -> true, for obj:stop() to cancel every in-flight animation
  self._byTarget = {} -- target key -> the handle currently owning that target (interruption)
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
  self._byTarget = {}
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
--
-- Per-target interruption: starting an effect on a target cancels whatever
-- this Spoon was already animating on that same target, so a rapid re-fire
-- (two workspace switches in quick succession, say) never leaves two timers
-- fighting over one window's setFrame. The replacement effect snapshots the
-- window's current, mid-interrupt geometry when it starts, so it continues
-- from where the cancelled one left off rather than snapping. Pass
-- opts.interrupt = false to run concurrently and untracked instead (e.g. to
-- deliberately layer two effects on one window). Note this applies only to
-- these single-target entry points, not to the clips inside a
-- sequence/parallel/stagger - a composition's author has already chosen how
-- its steps overlap, so its clips are left to run as written.
function obj:run(effectName, target, opts)
  local fn = effects.get(effectName)
  assert(fn, "AnimFX: unknown effect '" .. tostring(effectName) .. "'")

  opts = opts or {}
  local userOnComplete = opts.onComplete
  local wrapped = {}
  for k, v in pairs(opts) do wrapped[k] = v end

  -- Resolve the target slot and evict the incumbent before starting the new
  -- effect, so the incumbent's onComplete (which clears its own slot) runs
  -- first and our assignment below wins.
  local key = opts.interrupt ~= false and targetKey(target) or nil
  if key ~= nil then
    local prior = self._byTarget[key]
    if prior and prior.isRunning and prior.isRunning() then
      pcall(prior.cancel)
    end
  end

  local handle
  wrapped.onComplete = function(cancelled)
    self._active[handle] = nil
    if key ~= nil and self._byTarget[key] == handle then
      self._byTarget[key] = nil
    end
    if userOnComplete then userOnComplete(cancelled) end
  end

  handle = fn(target, wrapped)
  self._active[handle] = true
  if key ~= nil then
    self._byTarget[key] = handle
  end
  return handle
end

-- Cancels whatever this Spoon is currently animating on `target` (via a
-- single-target :run/:wiggle/:slide), if anything. Returns true if it
-- cancelled a live animation, false if the target had none. Compositions are
-- not tracked per-target - cancel those through their own handle or :stop().
function obj:cancel(target)
  local key = targetKey(target)
  if key == nil then return false end
  local handle = self._byTarget[key]
  if handle and handle.isRunning and handle.isRunning() then
    pcall(handle.cancel)
    return true
  end
  return false
end

-- Sugar for the common case.
function obj:wiggle(window, opts)
  return self:run("wiggle", window, opts)
end

-- Sugar for the slide effect (eased translation by opts.dx/opts.dy).
function obj:slide(window, opts)
  return self:run("slide", window, opts)
end

-- Runs a composed starter (from timeline.lua) and tracks its handle in
-- _active exactly like obj:run does for a single effect, so obj:stop()
-- cancels it - which cascades to every child - and it unregisters itself on
-- completion. handle is captured before onComplete can fire because every
-- combinator completes asynchronously (children tick on timers; even the
-- empty case defers via doAfter), so the upvalue is always set by then.
function obj:_play(starter, onComplete)
  local handle
  handle = starter(function(cancelled)
    self._active[handle] = nil
    if onComplete then onComplete(cancelled) end
  end)
  self._active[handle] = true
  return handle
end

-- Run clips back-to-back. `clips` is a list of clip descriptors (see
-- timeline.lua's toStarter for the accepted forms; array-style
-- { effectName, target, opts } is the common one). opts.onComplete(cancelled)
-- fires once when the whole sequence finishes. Returns { cancel, isRunning }.
function obj:sequence(clips, opts)
  opts = opts or {}
  return self:_play(timeline.sequence(clips), opts.onComplete)
end

-- Run every clip at once under one handle; opts.onComplete fires when the
-- last finishes. Returns { cancel, isRunning }.
function obj:parallel(clips, opts)
  opts = opts or {}
  return self:_play(timeline.parallel(clips), opts.onComplete)
end

-- Cascade one named effect across a list of targets, cfg.delay seconds apart
-- (default 0.05). effectOpts is applied to every target; cfg.onComplete fires
-- when the last target's effect finishes. Returns { cancel, isRunning }.
function obj:stagger(targets, effectName, effectOpts, cfg)
  cfg = cfg or {}
  return self:_play(timeline.stagger(targets, effectName, effectOpts, cfg), cfg.onComplete)
end

return obj
