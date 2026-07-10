# hammerspoon-animfx

A small, generic animation engine for [Hammerspoon](https://www.hammerspoon.org/),
built as a Spoon. Provides an event registry (`on`/`emit`) plus
self-contained, named effects — `wiggle`, a decaying sinusoidal shake for a
window, and `slide`, an eased translation. Has no knowledge of any particular
window-management tool; it animates whatever `hs.window` (or other target)
you hand it.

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
- `AnimFX:on(event, fn)` / `AnimFX:off(event, id)` / `AnimFX:emit(event, data)`
  — a small pcall-isolated event registry, independent of the effects below.
  Nothing in this repo calls `emit` itself; it's there for consumers to wire
  their own triggers to effects if they want event-driven animation instead
  of calling `run`/`wiggle` directly.
- `AnimFX:run(effectName, target, opts)` — runs a named effect (see
  `effects.lua`) against `target`, returns `{ cancel(), isRunning() }`.
- `AnimFX:wiggle(window, opts)` — sugar for `run("wiggle", window, opts)`.
  `opts`: `axis` (`"x"`|`"y"`, default `"x"`), `amplitude` (px, default 18),
  `frequency` (Hz, default 6), `duration` (seconds, default 0.45), `fps`
  (default 60), `onComplete(cancelled)`.
- `AnimFX:slide(window, opts)` — sugar for `run("slide", window, opts)`. Eased
  translation of a window by `opts.dx`/`opts.dy` pixels (pure translation —
  size is held constant). `opts`: `dx`/`dy` (px, default 0), `duration`
  (seconds, default 0.28), `easing` (`"linear"`|`"inCubic"`|`"outCubic"`|
  `"inOutCubic"`, default `"outCubic"`), `fps` (default 60),
  `onComplete(cancelled)`. It knows nothing about screens or "off-screen": to
  slide a window *out*, pass a `dx`/`dy` that carries it past a screen edge; to
  slide one *in*, position it off-screen first, then pass the inverse offset.

## Adding a new effect

Add a function to `effects.lua` with the shape `function(target, opts)`
that builds a `tween.run({ duration, fps, progressFn, setterFn, onComplete })`
call and returns its handle, then `M.register("name", fn)`. No changes
needed elsewhere — `AnimFX:run("name", target, opts)` picks it up
automatically.

## License

MIT
