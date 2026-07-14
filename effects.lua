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

  -- hs.window.animationDuration is a single global. Effects that drive their
  -- own per-tick setFrame (wiggle, slide) need it at 0 so CoreAnimation
  -- doesn't smear each tick into an overlapping implicit tween. Unlike
  -- wiggle (only ever one at a time), slide runs concurrently - one per
  -- window during a workspace switch - so this is reference-counted: the
  -- first acquirer snapshots and zeroes the global, the last releaser
  -- restores the snapshot. Restoring per-effect would let one effect restore
  -- a 0 that a still-running sibling had set, leaking 0 into every later
  -- setFrame the consumer makes. release() is called from every effect's
  -- onComplete, which tween.run guarantees fires exactly once (success or
  -- cancel), so acquire/release always balance back to depth 0.
  local animGuard = { depth = 0, saved = nil }

  local function acquireZeroAnim()
    if animGuard.depth == 0 then
      animGuard.saved = hs.window.animationDuration
      hs.window.animationDuration = 0
    end
    animGuard.depth = animGuard.depth + 1
  end

  local function releaseZeroAnim()
    animGuard.depth = animGuard.depth - 1
    if animGuard.depth <= 0 then
      animGuard.depth = 0
      if animGuard.saved ~= nil then
        hs.window.animationDuration = animGuard.saved
        animGuard.saved = nil
      end
    end
  end

  -- Easing curves for slide (progress t in [0,1] -> eased fraction). Kept
  -- here rather than in tween.lua so the tween layer stays a dumb driver.
  local EASINGS = {
    linear     = function(t) return t end,
    inCubic    = function(t) return t * t * t end,
    outCubic   = function(t) local u = 1 - t; return 1 - u * u * u end,
    inOutCubic = function(t)
      if t < 0.5 then return 4 * t * t * t end
      local u = -2 * t + 2
      return 1 - (u * u * u) / 2
    end,
  }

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
    -- of a crisp wiggle, so this holds that global at 0 for the effect's
    -- lifetime (reference-counted, see acquireZeroAnim above) and releases it
    -- unconditionally afterward (success, cancel, or the window vanishing) so
    -- it never leaks into any other setFrame call the consumer makes.
    acquireZeroAnim()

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
        releaseZeroAnim()
        onComplete(cancelled)
      end,
    })
  end

  M.register("wiggle", wiggle)

  -- Eased translation: moves a window from its current top-left by (dx, dy),
  -- optionally also easing its size by (dw, dh), over duration. Deliberately
  -- generic - it knows nothing about screens or what "off-screen" means. A
  -- consumer wanting a slide-*out* passes a (dx, dy) that carries the window
  -- past a screen edge; a slide-*in* consumer positions the window at the
  -- off-screen start itself, then passes the inverse offset to bring it home
  -- (see hammerspoon-window-mgmt's windowanim.lua). dw/dh default to 0, i.e.
  -- pure translation - pass them when the destination frame also has a
  -- different size (e.g. a differently-sized layout slot) so the resize eases
  -- in step with the move instead of snapping separately.
  --
  -- opts: dx=px (default 0), dy=px (default 0), dw=px (default 0), dh=px
  --       (default 0), duration=seconds (default 0.28), easing=name into
  --       EASINGS (default "outCubic"), fps (default 60),
  --       onComplete=function(cancelled)
  -- Returns { cancel = fn, isRunning = fn }.
  local function slide(window, opts)
    opts = opts or {}
    local dx = opts.dx or 0
    local dy = opts.dy or 0
    local dw = opts.dw or 0
    local dh = opts.dh or 0
    local duration = opts.duration or 0.28
    local ease = EASINGS[opts.easing] or EASINGS.outCubic
    local onComplete = opts.onComplete or function() end

    local origin = window:topLeft()
    local size = window:size()

    -- Same global-animationDuration concern as wiggle above, except slides
    -- run concurrently (one per window during a workspace switch), which is
    -- exactly why the guard is reference-counted rather than a plain
    -- save/restore.
    acquireZeroAnim()

    local function progressFn(t)
      return ease(t)
    end

    local function setterFn(e)
      local frame = {
        x = origin.x + dx * e,
        y = origin.y + dy * e,
        w = size.w + dw * e,
        h = size.h + dh * e,
      }
      return pcall(function() window:setFrame(frame, 0) end)
    end

    return tween.run({
      duration = duration,
      fps = opts.fps or 60,
      progressFn = progressFn,
      setterFn = setterFn,
      onComplete = function(cancelled)
        releaseZeroAnim()
        onComplete(cancelled)
      end,
    })
  end

  M.register("slide", slide)

  return M
end
