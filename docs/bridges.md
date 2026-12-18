# Bridges

What gg_lib connects our scripts to, and how to override it.

[← back to the README](../README.md)

---

## Bridges

The **Bridges** page shows what gg_lib connected to and whether each connection
worked. If a script is not behaving, look here first.

Everything is detected automatically. To force a choice instead, select the
resource on the **Bridges** page. Clear that selection to return to automatic
detection.

A forced name that is not running is shown in red on the Bridges page, so a typo
is visible instead of silent.

Dispatch is optional. When no dispatch bridge is running, gg_lib waits until a
script actually attempts an alert before printing one plain warning. Repeated
alerts do not repeat that warning.

The same page lets you choose who draws notifications, progress bars and text
prompts. Those apply the moment you pick them — no restart.


---

## AK47 inventory

`ak47_qb_inventory` is checked first, followed by `ak47_inventory`, before the
other inventory providers. Start the framework and inventory before gg_lib's
job consumers. An explicit saved inventory selection still takes priority;
clear an old compatibility-provider selection on **Bridges** to use detection.

Both bridges use `web/build/images/` under the detected resource's NUI host.
Item definitions can supply their own image filename, extension or full URL.
The QBCore variant uses its original export namespace through version 12.5
and the unified namespace on newer versions, while keeping its own image host.

For a customized image directory, set **Generic → Items → Item Image Path**,
for example `https://cfx-nui-ak47_qb_inventory/web/build/images/%s.png`.
Leave it empty to use the bridge. Restart the consuming jobs after changing
inventory selection; verify an item icon and an item reward on the server.

The export selection and image directories follow the author's
[inventory integration](https://github.com/MenanAk47/ak47_lib/blob/ee901dcab76335ec13a7a47e30eddf3e88673372/integration/client/inventory.lua)
and [export documentation](https://docs.menanak47.com/qbcore/ak47_qb_inventory/exports/server).

---

## HEX Inventory

`hex_4_inventory` (HEX Inventory v4) is an ESX inventory screen over ESX's own
player items, so its bridge gives, takes and counts items through ESX's
`xPlayer` calls, as PiotreeQ's p_bridge and Oxide's o-link do. ESX items carry
no metadata, so scripts that need metadata fall back to plain counts. Icons
come from `dist/img/icons/` in the HEX resource; a custom HEX image folder goes
in **Shared Settings → Items → Item Image Path**. Its own exports only cover stashes,
trunks and hooks ([HEX docs](https://docs.hexscripts.com/docs/hexscripts/versionfour/inventory/exports)).

---

## Importing only declared modules

A resource that only needs Script Studio can skip automatic bridges and gameplay
modules in its manifest:

```lua
shared_scripts { '@gg_lib/init.lua' }
gg_lib_mode 'modules'
gg_lib 'settings'

server_scripts { '@oxmysql/lib/MySQL.lua' }
dependencies { 'gg_lib', 'oxmysql' }
```

This loads the declared settings module and its dependencies as needed. It does
not detect bridges, install bridge fallbacks, or watch for bridge providers
starting later. Declare the resource's own settings with `settings.script`,
`settings.group` and `settings.define`; they appear in `/ggsettings` with the
usual permissions, database storage and live updates.

Omit `gg_lib_mode` for the standard job import. Existing consumers keep their
automatic bridges, default modules and missing-provider warnings.

---

## Which key script is used

gg_lib uses the first key script it finds running. Key scripts sold on their own
(p_vehiclekeys, JG, qs-vehiclekeys, Renewed, MrNewb, wasabi_carlock, p_carkeys and
the rest) are checked first, each through its own exports. `qbx_vehiclekeys` and
`qb-vehiclekeys` come after them: Qbox runs `qbx_vehiclekeys` by default, and many
key scripts also answer to those two names. Garages that cut keys (`bhd_garage`,
`cd_garage`, `okokGarage`) come last, for a server with no key script.

To use another one, pick it under **Keys** on the **Bridges** page, save, and
restart the server.

---

## p_vehiclekeys

`p_vehiclekeys` is detected before the legacy keys providers. Its native client
exports handle giving and removing keys, so its compatibility shims can be off.
Install its dependencies and inventory items using the
[provider's installation guide](https://github.com/PiotreeQ/p_vehiclekeys#installation),
then start `p_vehiclekeys` before `gg_lib` and the consuming jobs such as
`gg_taxijob`.

If you previously forced a different keys provider, clear the saved **Keys**
selection on the **Bridges** page or select `p_vehiclekeys`, then restart the
consuming jobs. Vehicle creation must finish networking the entity before keys
are requested. The provider sends key requests asynchronously; the bridge does
not report whether the inventory accepted the key.

---

## jg-vehiclekeys

JG Vehicle Keys also answers to the names `qbx_vehiclekeys` and
`qb-vehiclekeys`, so it is detected before both and gets its own calls. A car
the job spawned gets its key from the job's own server, so a key handed over at
a desk works from any distance, and returning the vehicle takes the key back.
Any other car asks JG from the player's side, which JG only allows beside the
car.

Nothing needs configuring. Start `jg-vehiclekeys` before `gg_lib` and the jobs,
keep `qb-vehiclekeys` and `qbx_vehiclekeys` stopped, and keep its folder named
`jg-vehiclekeys`.

---

## qbx_vehiclekeys

Newer `qbx_vehiclekeys` builds only hand out keys when the player is standing
right next to the car. A job that gives keys at a desk or from a clerk would be
turned down, so on those servers the keys are given by the job's own server
instead. It works the same on older builds, and returning the vehicle now takes
the key back too.

Nothing needs configuring. Start `qbx_vehiclekeys` before `gg_lib` and the
jobs, and keep its folder named `qbx_vehiclekeys`.

---

## Keys for a car the server did not spawn

JG Vehicle Keys and `qbx_vehiclekeys` get their keys from the script's own
server, and only for a car that server spawned with
`gg.vehicleManager.spawnVehicle`. A player cannot name any car on the server
and get its keys. A car your script makes another way, such as on the
player's side, is turned down until your server code vouches for it:

```lua
-- server side, after your own checks: the player started this job, the net id
-- is the car you told them to make, the model is right
gg.vehicleManager.vouch(netId)   -- true, or false when the net id is no vehicle
```

From then on the car counts as spawned by your script, and its keys are handed
out like a spawned car's. It is forgotten when the car is deleted or removed
with `gg.vehicleManager.removeVehicle`.

`vouch` runs on the server only; called on a client it raises an error. Never
call it straight from an event or callback with a net id a player sent. Check
the car with your own server code first, or any player could vouch for any car
on the server and take its keys.

Needs gg_lib 1.0.33.

---

## Adding a fuel or keys script

Fuel and keys live in one file each — `bridge/fuel/client.lua` and
`bridge/keys/client.lua`. Add a row and restart:

```lua
['my_fuel'] = {
    get = function(veh) return exports['my_fuel']:GetFuel(veh) end,
    set = function(veh, level) return exports['my_fuel']:SetFuel(veh, level) end,
},
```

```lua
['my_keys'] = {
    add    = function(veh, plate) return exports['my_keys']:GiveKey(plate) end,
    remove = function(veh, plate) return exports['my_keys']:RemoveKey(plate) end,
},
```

Then add the resource name to its category in `bridge/manifest.lua` so it gets
detected. Leave `remove` out if the script has no way to take keys back — it
returns false on its own.

The vehicle is already checked before your function runs, and `plate` is handed
to you, so there is no guard to write.

Everything else — framework, inventory, target, dispatch — is a folder per
resource, holding `client.lua`, `server.lua` or both. Those genuinely differ
from one script to the next, so they stay separate files.


---

## Door locks

Optional. `ox_doorlock` is detected and shown on the **Bridges** page; with no
door lock running, our scripts simply leave doors alone.

A script that locks or unlocks a door names it by its ox_doorlock id or name, as
you set it in `/doorlock`. A player using a door through one of our scripts
still has to pass that door's groups, items or passcode.

Some of our scripts set up the doors of the buildings they come with (the
casinos' MLOs, for one). On ox_doorlock 1.21, the version Qbox ships, nothing
can add a door while it runs except an admin's own `/doorlock` menu, so a new
door is saved to ox_doorlock's table and ox_doorlock is started again once to
read it, only while nobody is on the server and nothing depends on it. When
players are on, the console says so and the doors come at the next restart.
A door you edit in `/doorlock` afterwards is yours: our scripts never change it
back.

ox_doorlock decides who a door's jobs let in from qbx_core, es_extended, ox_core
or nd_core. It has nothing for qb-core: there a door's jobs open nothing, and
only its ace does (`add_ace group.admin "doorlock.<door name>" allow`).

## Jobs

A script that runs on a job of its own (each casino's, for one) makes it when
your server does not have it, and never touches one you already have: your own
grades and boss grade are used. On qbx_core and qb-core the job lives for the
run (your `shared/jobs.lua` is never rewritten) and is made again at every
start; add it to `shared/jobs.lua` yourself to keep your own grades and pay. On
es_extended it is saved to your `jobs` and `job_grades` tables like any other.


---

## HUDs

Our scripts can hide your HUD while they need the screen — a tablet, a
preview, a cutscene — and bring it back afterwards. The **Bridges** page shows
which HUD was found. If a script stops or restarts while your HUD is hidden,
the HUD comes back on its own.

Some HUDs cannot be hidden by another resource at all, because they never
added a way to: qb-hud, ps-hud and Renewed-Hud among them. With one of those,
our scripts hide the game's minimap but your HUD stays on screen. qbx_hud can
only hide its speedometer, and only while standing still.

If you run a HUD of your own, none of the above applies: with no supported HUD
running, our scripts send the client event `hud:client:ToggleHud` with `false` to
hide and `true` to show. Give your HUD a handler for it:

```lua
AddEventHandler('hud:client:ToggleHud', function(show)
    SendNUIMessage({ action = 'setVisible', visible = show })
end)
```

If your HUD already has an event that takes the same true or false, put its name
in **Custom HUD Event**, in Shared Settings under General. Leave it empty to send
nothing.

If you hid your HUD yourself, most HUDs will show it again when our script is
done — they give us no way to ask whether it was showing.

To add a HUD that is not detected, add a row to `bridge/hud/client.lua` and its
name to `hud` in `bridge/manifest.lua`:

```lua
['my_hud'] = {
    hide = function() exports['my_hud']:SetVisible(false) end,
    show = function() exports['my_hud']:SetVisible(true) end,
},
```


---

## Start order and restarts

gg_lib can go anywhere in server.cfg. A script that lists `gg_lib` in its
fxmanifest `dependencies` -- every GG Studio script does -- is held back by the
server until gg_lib is up, and the server starts gg_lib first even when its
own `ensure` line comes later. A script without it that starts before gg_lib
is stopped by `@gg_lib/init.lua`, with an error saying to add it.

A script does not have to start after its target script, and it does not
have to notice when that one restarts. Every zone, ped and model it registers
through `gg.target` is journaled in its own VM -- a removal cancels its add --
and the journal is played back into the target script whenever that starts,
the first time or the fiftieth. While there is no target script the calls are
simply held: the console says so, and then how many were replayed. A zone's
handle is its name, before and after: `addBoxZone` answers with it, and it is
what `removeZone` takes.

The framework and inventory bridges answer questions rather than take
registrations. Each script loads them again the moment a framework or
inventory starts after it, but a usable item it registers as it starts needs
that one up already, so keep your framework and inventory above the GG
scripts, as for any script that uses them.

`restart gg_lib` stops every resource that declares `dependency 'gg_lib'`,
and FXServer does not start them again -- its own source calls that a TODO.
gg_lib brings back what went down with it, target and framework scripts
first, so the scripts that need them find them started. For that it needs
one line in server.cfg:

```cfg
add_ace resource.gg_lib command.ensure allow
```

Without it, it prints the `ensure` lines to run, in order, for you to paste
into the console. `set gg_lib_restart_dependants false` turns the automatic
part off.

A script that gg_lib bridges *to* and that also uses gg_lib -- a target
script with its settings in Script Studio, say -- should not declare
`dependency 'gg_lib'`. Keep `@gg_lib/init.lua` and start it after gg_lib in
server.cfg: it stays up when gg_lib restarts, and Script Studio finds its
settings again within a couple of seconds, because it finds scripts by
asking them rather than by remembering them.
