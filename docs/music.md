# Music

A song library every GG script shares, and music zones that play it from
speakers in the world, every player hearing the same second.

[← back to the README](../README.md)

---

## The library

The songs live in `media/music/`. `library.json` lists them:

```json
[
    { "id": "holizna-earth", "file": "holizna-earth.mp3", "title": "Earth", "artist": "HoliznaCC0", "length": 200 }
]
```

`id` must be unique, `file` is the mp3 in the same folder and `length` is in seconds. A `cover` picture
in the folder is optional. gg_lib ships twelve songs, every one CC0 (public domain); `CREDITS.md`
lists where each came from. To add your own, drop the mp3 in and add its line.

## Zones (server)

A zone is a set of speakers that play one queue together.

```lua
local ok, reason = gg.music.zone("my_bar", {
    label    = "The Bar",
    speakers = { vector3(10.0, 20.0, 30.0), vector3(18.0, 20.0, 30.0) },
    range    = 22.0,          -- metres from the nearest speaker
    volume   = 0.8,           -- 0-1
    autoplay = true,          -- shuffle the library when the queue runs out, no repeats
    rooms    = { "my_bar_main" },   -- optional: the interior room(s) the zone fills
    neighbours = "muffled",   -- optional: heard through the walls in the same interior ("silent" by default)
    canControl = function(src) return true end,   -- optional: who may change Volume, Bass and Sub
})
```

- **Rooms.** With `rooms`, the music is full and even in those rooms. From another room or outside, it
  comes from the nearest open way in, low-passed like a doorway, and stops 20 m from it. With
  `neighbours = "muffled"`, the other rooms of the same interior also hear it through the walls,
  heavily muffled. With no `rooms`, it fades by distance alone.
- **Queue.** `gg.music.queue(id, trackId, by)` adds a song (at most 20 waiting); `by` is a source, or
  `{ source, name }`, shown beside it. `gg.music.skip(id)`, `gg.music.unqueue(id, index)`,
  `gg.music.setEnabled(id, on)` and `gg.music.removeZone(id)` do what they say. Each answers `ok, reason`.
- **Volume, Bass and Sub.** `gg.music.setEq(id, { volume = 0-100, bass = -10-10, sub = 0-10 }, src)`
  sets them for everyone, with the same curves as the GG Speaker System. Volume 50 is the zone's own
  level. With a `src`, the player must pass `canControl` and stand near a speaker.
- **State.** `gg.music.state(id)` gives `{ enabled, label, volume, eq, now, queue, serverNow }`.
  `now` holds the song playing, who queued it and how far in it is.
- **Songs.** `gg.music.library()` lists them: `{ id, title, artist, length, cover }`.

## Players (client)

```lua
local stop = gg.music.onState("my_bar", function(state) ... end)   -- every change, and once now
local state = gg.music.state("my_bar")                             -- elapsed is up to the second
gg.music.setMuted(true)   -- this player hears no music zone (kept between sessions)
```

There is no chat command for the mute: put it on your own UI.

Exports with the same arguments: `musicZone`, `musicQueue`, `musicSkip`, `musicUnqueue`, `musicSetEq`,
`musicSetEnabled`, `musicRemoveZone`, `musicState`, `musicLibrary` (server), and `musicState`,
`musicLibrary`, `musicSetMuted`, `musicIsMuted` (client).
