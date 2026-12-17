# Shifts

One shift at a time for every player, a group trimmed to each job's size,
and shifts that end when nobody is working.

[← back to the README](../README.md)

---

## What players see

- **Starting a second job** asks first: "End your Go Postal shift and start Taxi?" Yes ends the first
  job properly (it pays out and takes its vehicle back), then the new one starts. No keeps the first.
- **A group bigger than the job allows** asks the leader: "Go Postal takes 2 workers and your group has 4.
  Go with the first 2: Ana, Ben?" Yes takes the leader and the next in join order. The rest stay in the
  group and are told they are not on this shift. No starts nothing.
- **Idle shifts end.** With no pickup or delivery for 8 minutes the crew is warned, and at 10 the shift
  ends the same way as above. Each job sets its own times, or turns this off.

No answer within 60 seconds counts as no.

## For a job (server)

```lua
gg.shift.register({ id = "gopostal", label = "Go Postal", maxGroup = 2, idleMinutes = 10,
    onEnd = function(src, reason) EndRoute(src, reason) end })   -- reason: "switched" or "idle"

RegisterNetEvent("gg_gopostal:server:startShift", function()
    local src = source
    local ok, info = gg.shift.start(src, "gopostal")
    if not ok then return end                  -- info is the reason: declined, not_leader, ...
    StartRoute(info.leader, info.crew)         -- crew: sources, leader first
end)

-- On each pickup or delivery:     gg.shift.activity(src)
-- The job's own End Shift button: gg.shift.stop(src)
```

- `gg.shift.register{ id, label, maxGroup, idleMinutes = 10, warnMinutes = 8, onEnd, onWarn }`.
  `idleMinutes = false` turns the idle rule off.
- `gg.shift.start(src, id[, { maxGroup, group = false, ask = false }])` waits while the player answers,
  so call it from a thread (a net event handler is one). It gives `true, shift` or `false, reason`.
  `shift.crew` is the crew, leader first; `shift.left` is who did not fit.
- `gg.shift.stop(src)` ends the shift the job's own way; it does not call `onEnd`.
- `gg.shift.current(src)` is the player's shift in any job, or `nil`.

Only the job's own resource can start, stop or report work for its shifts. When a job's resource
stops, its shifts are cleared. A player who leaves is cleared without `onEnd`, so a job that keeps their
place for a reconnect calls `start` again when they are back.

Under it are the exports `ggShiftRegister`, `ggShiftStart`, `ggShiftActivity`, `ggShiftStop` and
`ggShiftCurrent`. `gg.shift` wraps them (the answers and the end callback come back by event), so use it.
