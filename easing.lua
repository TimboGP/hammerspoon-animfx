-- Easing curves: pure functions mapping animation progress t in [0,1] to an
-- eased fraction. Most stay within [0,1]; back/elastic deliberately overshoot
-- outside it (that overshoot is the whole point of those curves). No
-- dependency on hs or anything else - kept a standalone module (not a factory
-- like effects.lua/timeline.lua) precisely because it's pure: trivially
-- testable, and any effect or consumer can pull a curve by name via
-- easing.get(name), by direct access (easing.outCubic), or by handing an
-- effect its own function.
--
-- Standard Penner set (see https://easings.net). init.lua injects this module
-- into the effects factory; effects.lua's slide resolves opts.easing through
-- it. Previously these four (linear/inCubic/outCubic/inOutCubic) lived inline
-- in effects.lua and only slide could reach them - pulling them out here lets
-- every present and future effect share one catalog.
local M = {}

local pi = math.pi
local sin, cos, sqrt = math.sin, math.cos, math.sqrt

-- Private so get()/direct-access can't accidentally surface get itself.
local fns = {}

fns.linear = function(t) return t end

-- Quadratic
fns.inQuad    = function(t) return t * t end
fns.outQuad   = function(t) local u = 1 - t; return 1 - u * u end
fns.inOutQuad = function(t)
  if t < 0.5 then return 2 * t * t end
  local u = -2 * t + 2
  return 1 - (u * u) / 2
end

-- Cubic
fns.inCubic    = function(t) return t * t * t end
fns.outCubic   = function(t) local u = 1 - t; return 1 - u * u * u end
fns.inOutCubic = function(t)
  if t < 0.5 then return 4 * t * t * t end
  local u = -2 * t + 2
  return 1 - (u * u * u) / 2
end

-- Quartic
fns.inQuart    = function(t) return t * t * t * t end
fns.outQuart   = function(t) local u = 1 - t; return 1 - u * u * u * u end
fns.inOutQuart = function(t)
  if t < 0.5 then return 8 * t * t * t * t end
  local u = -2 * t + 2
  return 1 - (u * u * u * u) / 2
end

-- Quintic
fns.inQuint    = function(t) return t * t * t * t * t end
fns.outQuint   = function(t) local u = 1 - t; return 1 - u * u * u * u * u end
fns.inOutQuint = function(t)
  if t < 0.5 then return 16 * t * t * t * t * t end
  local u = -2 * t + 2
  return 1 - (u * u * u * u * u) / 2
end

-- Sine
fns.inSine    = function(t) return 1 - cos((t * pi) / 2) end
fns.outSine   = function(t) return sin((t * pi) / 2) end
fns.inOutSine = function(t) return -(cos(pi * t) - 1) / 2 end

-- Exponential (near-instant tails, clamped to exact 0/1 at the endpoints)
fns.inExpo  = function(t) return t == 0 and 0 or 2 ^ (10 * t - 10) end
fns.outExpo = function(t) return t == 1 and 1 or 1 - 2 ^ (-10 * t) end
fns.inOutExpo = function(t)
  if t == 0 then return 0 end
  if t == 1 then return 1 end
  if t < 0.5 then return 2 ^ (20 * t - 10) / 2 end
  return (2 - 2 ^ (-20 * t + 10)) / 2
end

-- Circular
fns.inCirc  = function(t) return 1 - sqrt(1 - t * t) end
fns.outCirc = function(t) local u = t - 1; return sqrt(1 - u * u) end
fns.inOutCirc = function(t)
  if t < 0.5 then
    local u = 2 * t
    return (1 - sqrt(1 - u * u)) / 2
  end
  local u = -2 * t + 2
  return (sqrt(1 - u * u) + 1) / 2
end

-- Back (overshoots slightly past the endpoint, then settles)
local c1 = 1.70158
local c2 = c1 * 1.525
local c3 = c1 + 1
fns.inBack  = function(t) return c3 * t * t * t - c1 * t * t end
fns.outBack = function(t)
  local u = t - 1
  return 1 + c3 * u * u * u + c1 * u * u
end
fns.inOutBack = function(t)
  if t < 0.5 then
    local u = 2 * t
    return (u * u * ((c2 + 1) * u - c2)) / 2
  end
  local u = 2 * t - 2
  return (u * u * ((c2 + 1) * u + c2) + 2) / 2
end

-- Elastic (springy, oscillating overshoot)
local c4 = (2 * pi) / 3
local c5 = (2 * pi) / 4.5
fns.inElastic = function(t)
  if t == 0 then return 0 end
  if t == 1 then return 1 end
  return -(2 ^ (10 * t - 10)) * sin((10 * t - 10.75) * c4)
end
fns.outElastic = function(t)
  if t == 0 then return 0 end
  if t == 1 then return 1 end
  return 2 ^ (-10 * t) * sin((10 * t - 0.75) * c4) + 1
end
fns.inOutElastic = function(t)
  if t == 0 then return 0 end
  if t == 1 then return 1 end
  if t < 0.5 then
    return -(2 ^ (20 * t - 10) * sin((20 * t - 11.125) * c5)) / 2
  end
  return (2 ^ (-20 * t + 10) * sin((20 * t - 11.125) * c5)) / 2 + 1
end

-- Bounce (decaying rebounds at the end)
local function outBounce(t)
  local n1 = 7.5625
  local d1 = 2.75
  if t < 1 / d1 then
    return n1 * t * t
  elseif t < 2 / d1 then
    t = t - 1.5 / d1
    return n1 * t * t + 0.75
  elseif t < 2.5 / d1 then
    t = t - 2.25 / d1
    return n1 * t * t + 0.9375
  else
    t = t - 2.625 / d1
    return n1 * t * t + 0.984375
  end
end
fns.outBounce = outBounce
fns.inBounce  = function(t) return 1 - outBounce(1 - t) end
fns.inOutBounce = function(t)
  if t < 0.5 then return (1 - outBounce(1 - 2 * t)) / 2 end
  return (1 + outBounce(2 * t - 1)) / 2
end

-- Expose every curve directly (e.g. easing.outCubic(t)) ...
for name, fn in pairs(fns) do M[name] = fn end

-- ... and resolve one by name (easing.get("outCubic")). Returns nil for an
-- unknown or non-string name so callers can fall back to their own default.
-- Reads the private table, so it never hands back get itself.
function M.get(name)
  return fns[name]
end

return M
