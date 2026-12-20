# gg_lib

The shared foundation every GG Studio script runs on. Install it once and your
scripts work with whatever your server already has — your framework, your
inventory, your target system, your dispatch — with nothing to wire up.

It also gives you **Script Studio**: one in-game menu that edits the settings
for every GG script, saved to your database, so updating a script never wipes
what you configured.

---

## Install

**1.** Install [oxmysql](https://github.com/overextended/oxmysql).

**2.** Drop `gg_lib` into your resources folder.

**3.** Add it to `server.cfg`, anywhere:

```cfg
ensure oxmysql
ensure gg_lib
ensure gg_taxijob
```

The order does not matter. Every GG Studio script that runs on gg_lib lists it as a dependency,
so the server starts gg_lib first and holds the script back until it is up,
even when its `ensure` line comes later.

**4.** Open `server_config.lua`, put your license in `admins`, and restart.

Now type **`/ggsettings`** in game.

That is the whole install. gg_lib builds its own database tables the first time
it starts, so there is no `.sql` to import, and it does not need ox_lib —
though individual scripts may, so follow each one's own notes.

> To find your license, join your server and read the `license2` line off the
> console. Other ways to let people in — your framework's admins, a Discord
> role, an allow list — are in [Access](docs/access.md).

---

## Documentation

| | |
| --- | --- |
| [Access](docs/access.md) | Who can open Script Studio, and how to grant it |
| [Language](docs/language.md) | Setting the language, and translating it yourself |
| [Script Studio](docs/studio.md) | Using the menu: search, presets, placing things in the world |
| [Hooks](docs/hooks.md) | Running your own code when a GG script reports something |
| [Bridges](docs/bridges.md) | Forcing a framework, inventory, target or dispatch |
| [Waypoints](docs/waypoints.md) | The shared world markers every script draws |
| [Markers](docs/markers.md) | The dot, circle and pin over a job's things: three priorities, words when looked at, the screen edge |
| [Money](docs/money.md) | Prices in Cash, Bank or Dirty Money: the owner's toggles, the player's pick, dirty money items and refunds |
| [Placement](docs/placement.md) | Letting a player set a prop down with the placement tool |
| [Places](docs/places.md) | The shared library of world places: mailboxes, doors, bins, bays, by area |
| [World Editor](docs/world-editor.md) | Moving a script's world positions in the world, live for every admin |
| [Music](docs/music.md) | The shared song library and music zones that play it from speakers |
| [Shifts](docs/shifts.md) | One job shift at a time, group sizes per job, idle shifts ended |
| [Job panel](docs/job-panel.md) | Moving the job panel, its tag, short numbers, job vehicle blips, the uniform change |
| [Esc guard](docs/ui.md) | The Esc that closes a menu never opens the pause menu |
| [Close-ups](docs/closeup.md) | Hands-on close-ups of a prop: switches, keypads, safes |
| [Daily reset](docs/daily-reset.md) | The clock every script's daily counters share |
| [Screenshots](docs/screenshots.md) | Saving vehicle photos locally or with FiveManage |
| [Images](docs/images.md) | Keeping pictures in the database instead of image files |
| [Server map](docs/servermap.md) | Showing the map your server streams in a script's own map |
| [Home feed](docs/feed.md) | Publishing the home page, the shop and the update logs |
| [Support bundle](docs/support.md) | One click to copy what a ticket needs: versions, the server console and what a script printed |

---

## Updating

Replace the folder and restart. Your settings live in your database, so nothing
you changed in game is lost.

Two files are yours and are replaced along with everything else, so keep a copy
of them first: `server_config.lua`, which holds your admins, and
`hooks/server.lua`, if you have written anything in it.

---

## Support

- Discord: <https://discord.gg/DqMXJzATph>
- Store and docs: <https://www.ggstudio.store>

## License

See [LICENSE](LICENSE).
