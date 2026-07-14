# hammerspoon-animfx

A small, generic animation engine for [Hammerspoon](https://www.hammerspoon.org/),
built as a Spoon. Provides an event registry (`on`/`emit`) plus
self-contained, named effects — `wiggle`, a decaying sinusoidal shake for a
window, and `slide`, an eased translation — and `sequence`/`parallel`/`stagger`
combinators that compose those effects into larger animations under a single
cancellable handle. Has no knowledge of any particular window-management tool;
it animates whatever `hs.window` (or other target) you hand it.

Architecturally mirrors the sibling Neovim plugin
[animfx.nvim](https://github.com/TimboGP/animfx.nvim) — an event registry
decoupled from independently-timed effects — while adding a shared
progress/setter tween abstraction (`tween.lua`) that animfx.nvim doesn't
have, since Neovim effects there interleave progress math and the UI-mutating
call inline.

## Install

Standalone, via `hs.loadSpoon`:

```sh
git clone https://github.com/TimboGP/hammerspoon-animfx.git ~/.hammerspoon/Spoons/AnimFX.spoon
```

```lua
hs.loadSpoon("AnimFX")
spoon.AnimFX:init()
spoon.AnimFX:start()
spoon.AnimFX:wiggle(hs.window.focusedWindow())
```

If you're consuming this from another Spoon (e.g.
[hammerspoon-window-mgmt](https://github.com/TimboGP/hammerspoon-windowmanagement)
vendors it as a git submodule), just `dofile` this repo's `init.lua` instead
— `hs.spoons.scriptPath()` resolves correctly regardless of how the file was
loaded.

## API

- `AnimFX:init()` / `AnimFX:start()` / `AnimFX:stop()` — lifecycle.
  `stop()` cancels every in-flight animation.
- `AnimFX:cancel(target)` — cancels whatever single-target effect this Spoon is
  currently animating on `target` (if any); returns `true` if it cancelled one.
- `AnimFX:on(event, fn)` / `AnimFX:off(event, id)` / `AnimFX:emit(event, data)`
  — a small pcall-isolated event registry, independent of the effects below.
  Nothing in this repo calls `emit` itself; it's there for consumers to wire
  their own triggers to effects if they want event-driven animation instead
  of calling `run`/`wiggle` directly.
- `AnimFX:run(effectName, target, opts)` — runs a named effect (see
  `effects.lua`) against `target`, returns `{ cancel(), isRunning() }`. Starting
  an effect on a target cancels any single-target effect already running on that
  same target (see [Interruption](#interruption)); pass `opts.interrupt = false`
  to run concurrently and untracked instead.
- `AnimFX:wiggle(window, opts)` — sugar for `run("wiggle", window, opts)`.
  `opts`: `axis` (`"x"`|`"y"`, default `"x"`), `amplitude` (px, default 18),
  `frequency` (Hz, default 6), `duration` (seconds, default 0.45), `fps`
  (default 60), `onComplete(cancelled)`.
- `AnimFX:slide(window, opts)` — sugar for `run("slide", window, opts)`. Eased
  translation of a window by `opts.dx`/`opts.dy` pixels, optionally also easing
  its size by `opts.dw`/`opts.dh`. `opts`: `dx`/`dy` (px, default 0),
  `dw`/`dh` (px, default 0 — i.e. pure translation; pass them to ease into a
  differently-sized slot so the resize tracks the move instead of snapping),
  `duration` (seconds, default 0.28), `easing` (a curve name from
  [`easing.lua`](easing.lua) or an easing function itself, default
  `"outCubic"`), `fps` (default 60), `onComplete(cancelled)`. It knows nothing
  about screens or "off-screen": to slide a window *out*, pass a `dx`/`dy` that
  carries it past a screen edge; to slide one *in*, position it off-screen
  first, then pass the inverse offset.
- `AnimFX:sequence(clips, opts)` — run `clips` back-to-back; each step starts
  only once the previous one finishes.
- `AnimFX:parallel(clips, opts)` — run every clip at once; completes with the
  last one.
- `AnimFX:stagger(targets, effectName, effectOpts, cfg)` — cascade one effect
  across a list of targets, `cfg.delay` seconds apart (default `0.05`).

All three return the same `{ cancel(), isRunning() }` handle as a bare effect,
are cancelled by `AnimFX:stop()`, and take an `onComplete(cancelled)` (in
`opts`/`cfg`) that fires once when the whole group finishes.

## Composing effects

`sequence`/`parallel`/`stagger` are combinators over the same
`{ cancel, isRunning }` handle every effect returns, so they nest freely and a
composed animation cancels (and reports completion) as one unit. A `clip` is a
descriptor the timeline turns into a step:

- `{ "slide", window, { dx = 800 } }` — an effect: `{ effectName, target, opts }`
- `{ delay = 0.15 }` — a pure pause
- any starter function from `AnimFX.timeline.*` — e.g. a nested combinator

```lua
local fx = spoon.AnimFX
local win = hs.window.focusedWindow()

-- Slide out, then wiggle once it's parked:
fx:sequence({
  { "slide",  win, { dx = 900 } },
  { "wiggle", win, { amplitude = 20 } },
})

-- Move two windows apart together, one cancellable handle:
fx:parallel({
  { "slide", winA, { dx = -400 } },
  { "slide", winB, { dx =  400 } },
})

-- Cascade a workspace-switch slide across every window, 40ms apart:
fx:stagger(windows, "slide", { dx = 900 }, { delay = 0.04 })

-- Nest: a pause, then two windows sliding in parallel — inside a sequence.
fx:sequence({
  { delay = 0.2 },
  fx.timeline.parallel({
    { "slide", winA, { dx = -400 } },
    { "slide", winB, { dx =  400 } },
  }),
})
```

Cancel semantics: cancelling a `sequence` cancels the step currently running
and abandons the rest; cancelling a `parallel` cancels every child still
running. If a child self-cancels (e.g. its window vanished mid-flight), a
`sequence` abandons the remaining steps and a `parallel` still waits for its
siblings — either way the group reports `cancelled = true`.

## Interruption

`run`/`wiggle`/`slide` are *self-interrupting per target*: starting one on a
window cancels whatever this Spoon was already animating on that same window,
so a rapid re-fire (two workspace switches back-to-back, say) never leaves two
timers fighting over one window's `setFrame`. Because an effect snapshots the
window's geometry when it starts, the replacement picks up from the
mid-interrupt position rather than snapping.

```lua
fx:slide(win, { dx = 600, duration = 0.4 })  -- starts
fx:slide(win, { dx = -600 })                 -- cancels the first, continues from
                                             -- wherever the window currently is
fx:cancel(win)                               -- or cancel it outright
```

Targets are matched by `target:id()` when the target exposes one (so two
`hs.window` handles to the same window collide), else by object identity. Pass
`opts.interrupt = false` to opt a call out — it then runs concurrently and is
neither cancelled by, nor cancels, others. This policy applies only to the
single-target entry points; the clips inside a `sequence`/`parallel`/`stagger`
run as their author wrote them (so you *can* deliberately layer two effects on
one window inside a `parallel`) and are cancelled only via the composition's
own handle or `AnimFX:stop()`.

## Easing

[`easing.lua`](easing.lua) is a standalone, dependency-free module of the
standard [Penner curves](https://easings.net) — `linear` plus `in`/`out`/
`inOut` variants of `Quad`, `Cubic`, `Quart`, `Quint`, `Sine`, `Expo`, `Circ`,
`Back`, `Elastic`, and `Bounce`. Each maps progress `t ∈ [0,1]` to an eased
fraction (`Back`/`Elastic` intentionally overshoot outside `[0,1]`). Resolve
one by name with `AnimFX.easing.get("outBack")` or reach it directly as
`AnimFX.easing.outBack`. Any effect can pull from this shared catalog rather
than carrying its own curves; `slide` is the first consumer.

## Adding a new effect

Add a function to `effects.lua` with the shape `function(target, opts)`
that builds a `tween.run({ duration, fps, progressFn, setterFn, onComplete })`
call and returns its handle, then `M.register("name", fn)`. No changes
needed elsewhere — `AnimFX:run("name", target, opts)` picks it up
automatically.

## License

MIT
