# Server map

Showing the map your server streams in a script's own map.

[← back to the README](../README.md)

---

A GG script's map (the hunting journal, for one) can show the map your server
runs, not just Rockstar's. The pause menu's map is six pictures,
`minimap_sea_0_0` to `minimap_sea_2_1`, and a map pack replaces those same
pictures. gg_lib reads them once a session, keeps them, and hands them to any
script that asks. It knows whether they are the game's own pictures by
measuring them, never by a map's name.

Reading one of those pictures makes the game copy it off the graphics card and
unpack it. gg_lib does that once, one picture at a time, a little apart, so
opening a map never stutters the game.

The last good read stays on the player's PC, apart for each server, so from the
second join on a map shows at once. About half a minute later the pictures are
read once more in the background: after you change your map pack, a player's
first join may still show the old map for that moment.

**Shared Settings > General > Server's Own Map** (on by default) turns it off.
GG maps then show Rockstar's map.

## Land past the six pictures

Some map packs add land outside the pause map's grid, Roxwood or an island,
as extra tiles a minimap overlay draws over the pause map (the ExtraMapTiles
way). gg_lib finds them from what is running, never from a list of known
packs, and hands each over with its place in the world:

1. A running map resource (`this_is_a_map 'yes'`, or a `.gfx` overlay among its
   files) whose script holds an `extraTiles = { ... }` table. Escrowed packs
   usually keep that config readable. The table is read as plain values and never
   run. Tiles go by `xOffset`/`yOffset` from the grid's corner or by world
   `x`/`y`, with `centered` honoured.
2. If no readable config is found, ExtraMapTiles' own names
   (`minimap_extra_tile_<n>` holding `extra_tile_<n>`), placed by the four
   invisible corner blips it puts round its tiles. This is used only when it
   leaves no doubt: one tile inside a one-tile box.

An extra tile that does not load is left out, and the map still shows.

Not covered:

- A fully escrowed pack with its own texture names and more than one extra tile.
  There is nothing readable to place those tiles by.
- Land from a pack that draws it some other way.
- A changed `minimap.ymt` grid.

Cayo Perico is not on the pause map's pictures either.

## For script authors

Read it ahead of time, so the first map shows it at once (client):

```lua
pcall(function() exports.gg_lib:ggServerMapWarm() end)
```

In your page, ask gg_lib's frame (`window.parent.gg_lib`):

```ts
const lib = (window.parent as unknown as Record<string, Window | undefined>).gg_lib;
lib?.postMessage({ type: 'gg_servermap_ask', id: 'my-map' }, '*');
window.addEventListener('message', (event) => {
    const reply = event.data;
    if (event.source !== lib || reply?.type !== 'gg_servermap' || reply.id !== 'my-map') return;
    if (reply.status === 'reading') return; // gg_lib has it in hand; the pictures follow
    if (!reply.ok) return; // off, or it could not be read: show Rockstar's map
    // reply.map: { size, stock, differs, sea }; reply.tiles: [{ row, col, blob }]
    // Show URL.createObjectURL(tile.blob) over its square: row 0 north, 2 x 3 squares of 4500 world units
    // from x -4140, y 8400. When reply.map.stock is true, Rockstar's own tiles of the same map are sharper.
    // reply.extra: [{ bounds: [left, top, right, bottom] in world units, from, blob }], land past the six
    // (empty from an older gg_lib, or when the server adds none). Draw it like the six and let the map pan to it.
});
```

No `status: 'reading'` within a second or two means an older gg_lib: show
Rockstar's map.
