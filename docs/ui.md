# Esc guard

The Esc that closes a menu or a camera view never also opens the pause menu.

[← back to the README](../README.md)

---

Every gg_lib menu, Script Studio, the editors, the minigames, placement and every page a script opens
with `gg.nui.toggle` already have it. While one is open, and after it closes until Esc (or P) is let go
plus 400 ms, the game's pause keys do nothing, and a pause menu that opens anyway is shut.

A script's own UI that takes focus some other way, or a camera view with no focus at all, adds it with
one call each side:

```lua
gg.ui.escGuard(true, "jukebox")    -- when the view opens
gg.ui.escGuard(false, "jukebox")   -- when it closes

gg.ui.holdPause()                  -- or, after a close that did not hold it: 400 ms (up to 5000)
gg.ui.escHeld()                    -- true while the guard is on
```

The key names the hold: one per script and key, so holding it twice is still one hold, and two views
never release each other's. A script's holds go when it stops.

Exports: `escGuard(on, key)`, `holdPause(ms)`, `escHeld()`.
