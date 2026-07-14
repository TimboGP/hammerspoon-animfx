-- Composition layer: turns individual effects into an animation *system*.
-- The combinators here (sequence/parallel/stagger) consume and re-emit the
-- exact same { cancel, isRunning } handle shape every effect already returns,
-- so they nest arbitrarily and slot into init.lua's _active tracking (and
-- therefore obj:stop()) identically to a bare effect. Nothing here knows what
-- an effect actually does - it only starts them and listens for completion.
--
-- Loaded as a factory (like effects.lua) so it can receive the effect
-- resolver without relying on require/package.path - Spoons load via dofile.
--
-- The unit of composition is a "starter": function(onComplete) -> handle,
-- where onComplete(cancelled) is guaranteed to fire exactly once and handle
-- is { cancel, isRunning }. Starters are lazy on purpose: a sequence must not
-- build/start step N until step N-1 has finished, which an already-running
-- handle couldn't express. Every effect is trivially adapted into a starter
-- by currying its onComplete (see effectStarter).
return function(resolveEffect)
  local M = {}

  -- Wraps a named effect + its target/opts into a starter. The effect is
  -- resolved eagerly so a typo in a clip fails when the timeline is built, not
  -- whenever that clip happens to start (which, inside a sequence, could be
  -- seconds later). opts is shallow-copied so the injected onComplete can't
  -- clobber the caller's table and so one opts table can back every target of
  -- a stagger without cross-talk.
  local function effectStarter(name, target, opts)
    local fn = resolveEffect(name)
    assert(fn, "AnimFX: unknown effect '" .. tostring(name) .. "'")
    return function(onComplete)
      local merged = {}
      for k, v in pairs(opts or {}) do merged[k] = v end
      local userOnComplete = merged.onComplete
      merged.onComplete = function(cancelled)
        if userOnComplete then pcall(userOnComplete, cancelled) end
        if onComplete then onComplete(cancelled) end
      end
      return fn(target, merged)
    end
  end

  -- A pure delay: a starter that does nothing but wait, then completes. The
  -- building block for stagger and for inserting pauses into a sequence.
  -- Cancelling it stops the pending timer and reports cancelled.
  function M.wait(seconds)
    seconds = seconds or 0
    return function(onComplete)
      local done = false
      local timer
      local function finish(cancelled)
        if done then return end
        done = true
        if timer then timer:stop(); timer = nil end
        if onComplete then onComplete(cancelled) end
      end
      timer = hs.timer.doAfter(seconds, function()
        timer = nil
        finish(false)
      end)
      return {
        cancel = function() finish(true) end,
        isRunning = function() return not done end,
      }
    end
  end

  -- Normalizes a "clip" into a starter. Accepted forms:
  --   { "slide", target, opts }                 -- array-style effect clip
  --   { effect = "slide", target = w, opts = t } -- keyed effect clip
  --   { delay = 0.2 }                            -- pure wait
  --   <function(onComplete) -> handle>           -- an existing starter, e.g.
  --                                                 a nested M.sequence/parallel
  local function toStarter(clip)
    if type(clip) == "function" then
      return clip
    end
    if type(clip) == "table" then
      if clip[1] == nil and clip.effect == nil and clip.delay ~= nil then
        return M.wait(clip.delay)
      end
      local name = clip[1] or clip.effect
      if name ~= nil then
        return effectStarter(name, clip[2] or clip.target, clip[3] or clip.opts)
      end
    end
    error("AnimFX: invalid clip - expected { effect, target, opts }, { delay = n }, or a starter function")
  end

  local function toStarters(clips)
    local out = {}
    for i = 1, #clips do out[i] = toStarter(clips[i]) end
    return out
  end

  -- Runs clips one after another; each starts only once its predecessor has
  -- completed successfully. If a child cancels - either via the sequence's own
  -- cancel(), or because it self-cancelled (e.g. its window vanished mid-flight
  -- and the effect's setter returned false) - the remaining steps are
  -- abandoned and the sequence completes as cancelled. Cancelling the sequence
  -- cancels whichever child is currently running.
  function M.sequence(clips)
    local starters = toStarters(clips)
    return function(onComplete)
      local done = false
      local current = nil
      local i = 0

      local function finish(cancelled)
        if done then return end
        done = true
        current = nil
        if onComplete then onComplete(cancelled) end
      end

      local function startNext()
        if done then return end
        i = i + 1
        if i > #starters then
          finish(false)
          return
        end
        current = starters[i](function(childCancelled)
          current = nil
          if childCancelled then
            finish(true)
          else
            startNext()
          end
        end)
      end

      -- An empty sequence still completes, but asynchronously (next runloop)
      -- so the caller has its handle in hand before onComplete can fire.
      if #starters == 0 then
        hs.timer.doAfter(0, function() finish(false) end)
      else
        startNext()
      end

      return {
        cancel = function()
          if done then return end
          local c = current
          current = nil
          if c then pcall(c.cancel) end -- child's onComplete(true) drives finish(true)
          if not done then finish(true) end
        end,
        isRunning = function() return not done end,
      }
    end
  end

  -- Runs every clip at once under a single handle. Completes when the last
  -- child completes; reports cancelled if any child was cancelled (its own
  -- doing or the group's). Cancelling the group cancels every child still
  -- running.
  function M.parallel(clips)
    local starters = toStarters(clips)
    return function(onComplete)
      local done = false
      local remaining = #starters
      local anyCancelled = false
      local handles = {}

      local function finish(cancelled)
        if done then return end
        done = true
        if onComplete then onComplete(cancelled) end
      end

      if remaining == 0 then
        hs.timer.doAfter(0, function() finish(false) end) -- async, see sequence
        return {
          cancel = function() finish(true) end,
          isRunning = function() return not done end,
        }
      end

      local function childDone(cancelled)
        if cancelled then anyCancelled = true end
        remaining = remaining - 1
        if remaining <= 0 then finish(anyCancelled) end
      end

      for idx = 1, #starters do
        handles[idx] = starters[idx](childDone)
      end

      return {
        cancel = function()
          if done then return end
          -- Cancel only the children still running; each fires childDone(true),
          -- and the last one drives finish(true).
          for _, h in ipairs(handles) do
            if h and h.isRunning and h.isRunning() then pcall(h.cancel) end
          end
          if not done then finish(true) end
        end,
        isRunning = function() return not done end,
      }
    end
  end

  -- Cascades one effect across many targets: target i starts (i-1)*delay after
  -- the first. Pure sugar over parallel + wait + the named effect - which is
  -- the point, the primitives compose. `cfg.delay` defaults to 0.05s. The same
  -- effectOpts backs every target (effectStarter copies it per start, so
  -- there's no cross-target mutation).
  function M.stagger(targets, name, effectOpts, cfg)
    cfg = cfg or {}
    local delay = cfg.delay or 0.05
    local clips = {}
    for i = 1, #targets do
      local starter = effectStarter(name, targets[i], effectOpts)
      local d = (i - 1) * delay
      if d > 0 then
        clips[i] = M.sequence({ M.wait(d), starter })
      else
        clips[i] = starter
      end
    end
    return M.parallel(clips)
  end

  return M
end
