# Close-ups

Hands-on close-ups of a prop: a light switch, a keypad, an ATM, a press, a safe.

[← back to the README](../README.md)

---

`gg.closeup.run(opts, fn)` walks the player to the prop, glides the camera in from exactly where the
game's was, hands `fn` the cursor and the session, and puts everything back the same way however it
ends: done, cancelled, interrupted, an error, or the script stopping.

```lua
CreateThread(function()
    local result, why = gg.closeup.run({ entity = keypad, stand = { at = vector3(0.0, -0.6, 0.0) } }, function(session)
        -- pick parts with the cursor, press, turn and slide them (see client.lua)
        return true
    end)
    -- why: "done", "cancel", "far", "dead", "vehicle", "weapon", "busy", ...
end)
```

- **opts:** `entity` (or `frame` for a spot with no prop), `shot`, `stand`, `reach` (2.5 m),
  `leave` (3 m), `enter`/`out` glide times, `drift`, `dof`, `freeze`, `hud`, `cancellable`.
- **The rules it keeps:** the game's own cursor over the prop and nothing drawn on the screen; an
  outline on the part under the cursor, never on a ped; the camera never cuts; cancel is a release of
  Esc or Backspace; whatever the session started (sounds, clips, scenes, props, outlines) stops with it.
- **Helpers** without a session: `gg.closeup.aimed(parts, reach)` (the part the player looks at),
  `gg.closeup.glance(opts)`, `press`, `dial`, `slide` and `socket` for parts that move like the real thing.

The maths (`shared.lua`) has no natives in it, so a script can check its framing outside the game.
