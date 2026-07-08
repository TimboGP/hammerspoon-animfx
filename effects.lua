-- Named-effect registry, plus the effects themselves. Loaded as a factory
-- function so it can receive tween.lua without relying on `require`/package
-- path (Hammerspoon Spoons are loaded via `dofile`, which takes no module
-- system - see init.lua).
return function(tween)
  local M = { registry = {} }

  function M.register(name, fn)
    M.registry[name] = fn
  end

  function M.get(name)
    return M.registry[name]
  end

  -- Sinusoidal, amplitude-decaying oscillation along one axis, driven by a
  -- repeating timer against hs.window:setFrame. Deliberately NOT animfx.nvim's
  -- shake (lua/animfx/effects.lua): that effect discretely alternates a
  -- floating window between offset 0 and a fixed amplitude because Neovim
  -- can't move a real window. Hammerspoon windows move freely, so this is a
  -- continuous decaying sine wave instead - looks like the window is shaken
  -- and settles back down, rather than jittering then snapping.
  --
  -- opts: axis="x"|"y" (default "x"), amplitude=px (default 18),
  --       frequency=Hz (default 6), duration=seconds (default 0.45),
  --       fps (default 60), onComplete=function(cancelled)
  -- Returns { cancel = fn, isRunning = fn }.
  local function wiggle(window, opts)
    opts = opts or {}
    local axis = opts.axis == "y" and "y" or "x"
    local amplitude = opts.amplitude or 18
    local frequency = opts.frequency or 6
    local duration = opts.duration or 0.45
    local onComplete = opts.onComplete or function() end

    local origin = window:topLeft()
    local size = window:size()

    -- hs.window:setFrame animates over the global hs.window.animationDuration
    -- (default 0.2s) unless told otherwise. At ~60 ticks/sec that would smear
    -- every tick into overlapping half-finished CoreAnimation tweens instead
    -- of a crisp wiggle, so this effect owns that global for its own
    -- lifetime and restores it unconditionally afterward (success, cancel,
    -- or the window vanishing) so it never leaks into any other setFrame
    -- call the consumer makes.
    local prevAnimDuration = hs.window.animationDuration
    hs.window.animationDuration = 0

    local function progressFn(t)
      local envelope = 1 - t -- linear decay to exactly 0 at t=1
      local theta = t * duration * frequency * 2 * math.pi
      return math.sin(theta) * envelope
    end

    local function setterFn(offset)
      local frame = { x = origin.x, y = origin.y, w = size.w, h = size.h }
      frame[axis] = frame[axis] + amplitude * offset
      return pcall(function() window:setFrame(frame, 0) end)
    end

    return tween.run({
      duration = duration,
      fps = opts.fps or 60,
      progressFn = progressFn,
      setterFn = setterFn,
      onComplete = function(cancelled)
        hs.window.animationDuration = prevAnimDuration
        onComplete(cancelled)
      end,
    })
  end

  M.register("wiggle", wiggle)

  return M
end
