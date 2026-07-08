-- Drives a timed animation by separating "compute progress" from "apply to
-- target" - an abstraction animfx.nvim's effects.lua doesn't have (its
-- effects interleave progress math and the UI-mutating call inline inside
-- each timer callback). Kept deliberately generic: nothing here knows about
-- windows or wiggling specifically.
local M = {}

-- spec = {
--   duration   = number (seconds)
--   fps        = number (default 60)
--   progressFn = function(t) -> value      -- t in [0,1], pure, no side effects
--   setterFn   = function(value) -> ok      -- applies value to the real target;
--                                              return false to self-cancel (e.g.
--                                              the target vanished mid-animation)
--   onComplete = function(cancelled)        -- called exactly once
-- }
-- Returns { cancel = fn, isRunning = fn }.
function M.run(spec)
  assert(spec.duration and spec.duration > 0, "AnimFX: tween.run needs a positive duration")
  assert(type(spec.progressFn) == "function", "AnimFX: tween.run needs a progressFn")
  assert(type(spec.setterFn) == "function", "AnimFX: tween.run needs a setterFn")

  local duration = spec.duration
  local interval = 1 / (spec.fps or 60)
  local startTime = hs.timer.secondsSinceEpoch()
  local finished = false
  local timer

  local function finish(cancelled)
    if finished then return end
    finished = true
    if timer then
      timer:stop()
      timer = nil
    end
    if spec.onComplete then spec.onComplete(cancelled) end
  end

  timer = hs.timer.doEvery(interval, function()
    if finished then return end
    local elapsed = hs.timer.secondsSinceEpoch() - startTime
    local t = math.min(elapsed / duration, 1)
    local ok = spec.setterFn(spec.progressFn(t))
    if ok == false then
      finish(true)
      return
    end
    if t >= 1 then finish(false) end
  end)

  return {
    cancel = function() finish(true) end,
    isRunning = function() return not finished end,
  }
end

return M
