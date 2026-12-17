gg.minigames = gg.minigames or {}

local RESOURCE = GetCurrentResourceName()
local EVENT    = ("gg_lib:minigame:%s"):format(RESOURCE)

-- The butcher call this script has running: its token (from the start event) and its callbacks.
-- The callbacks stay in this script's VM; gg_lib only sends events named for it.
local cutting = nil

AddEventHandler(EVENT, function(token, event, data)
    local call = cutting

    if not call then return end

    if event == "start" then
        if call.token then return end

        call.token = token
        call.kind = data and data.name

        if call.onStart then call.onStart(call.kind) end

        return
    end

    if token ~= call.token then return end

    if event == "progress" and call.onProgress then
        call.onProgress(data.progress, data.cut, data.cuts, data.state)
    elseif event == "cut" and call.onCut then
        call.onCut(data.cut, data.quality)
    end
end)

--- Any minigame by name ("any" picks one at random from opts.pool). Returns ok and gg_lib's
--- result table ({ name, quality, cuts, stopped }; quality and cuts only from the cutting games;
--- release adds passed, centre, centres, miss; spam emptied, timeout, variant, mode, presses).
function gg.minigames.play(name, opts)
    local ok, result = exports.gg_lib:ggMinigame(name, opts)

    return ok == true, type(result) == "table" and result or nil
end

--- One of the mouse games, on screen only, for any script: "release" (hold the left mouse button
--- while the ring fills, let go in its mark), "spam" (keep a draining ring up by clicking, or by a key), "any" for one of them at
--- random, or a list to pick from at random. They draw only shapes over the game and name nothing;
--- the screen shows the mouse and says what to do ("Hold, let go in the mark"), so the calling
--- script's own words stay its own. They never take the mouse: no cursor, the left button alone
--- plays them, and any other key or the right button stops them (Sag 11-25, S229). Once started a
--- cut has to be finished: let go before the mark or past it (release), or let the bar run down
--- (spam), and it is a bad cut, about 0.2.
---
--- Each cut's quality: release 1.0 in the mark's middle, 0.7 elsewhere in the mark, 0.2 out of it;
--- spam 0.4 + 0.8 of how high he kept the bar (at most 1), 0.2 when it ran down.
---
--- Release, strict (opts.strict = true; Sag 11-25 on Cut Pelt: "if its too early they fail ... place
--- it sometimes early or later between 25-75% on progress bar"): each round the mark is a new size
--- (opts.width = { smallest, biggest } share of the ring, smaller the harder by default) put anywhere
--- inside opts.range ({ 0.25, 0.75 } by default). Let go before it or past it and the game is lost
--- there: ok false, result.passed false, result.miss "early" or "late". In it, the quality runs 0.7
--- at the mark's ends to 1.0 dead centre. Every release result carries passed (each cut in its mark),
--- centre (1 dead centre .. 0 at the mark's ends, the cuts' mean), centres (each cut's) and miss.
---
--- Spam (Sag 11-25: "start bar halfway slowly ticking down and the further they get in the faster
--- they need to click ... some are slower some require more"; 11-30: "make it just a circular ... spam
--- E ... sometimes it's easy to break free and sometimes it's impossible ... starts at the middle ...
--- spam until it hits the top, and or require like 50 taps"): a ring, filled clockwise from 12 o'clock
--- to the level, a thin ring outside it for the time left, the mouse (or the key) in the middle. The
--- bar starts half full; nothing moves until the first press; then it drains, slowly and faster
--- further in, and each press fills it. Kept off the bottom to the end, ok; run down, ok false and
--- result.emptied. opts.variant "steady", "slow" (longer, gentler early) or "more" (each press fills
--- less), one at random when left out (result.variant says which); opts.time or opts.seconds the
--- run's length (the variant's own, 8 to 11 s, when left out; 3 to 30 s); opts.presses the presses
--- that fill it from empty (4 to 50; the variant's own when left out); difficulty speeds the drain.
--- recover is no longer read. Also:
---   key = "E"      play on that key instead of the left mouse button (E reads INPUT_PICKUP 38 and
---                  keeps INPUT_CONTEXT 51 off; also F G H Q R X Z; any other letter plays on E). Read
---                  as a disabled control, so it works under the caller's DisableAllControlActions.
---                  The left button does nothing then; the hint names the key ("Tap E fast").
---   goal = "top"   won when the bar reaches the top; lost run down (result.emptied) or, when opts.time
---                  is given (2 to 60 s), out of time first (result.timeout). No time: no clock.
---   start = 0.5    where the bar starts (0.05..0.95).
---   rate = n       the drain in presses a second (0..30), in place of the variant's and difficulty's;
---                  it climbs from 0 to rate over opts.ramp seconds (0.8; 0..5) from the run's start,
---                  so the first presses always lift the bar, even on a rate nobody can beat.
---   wait = s       no press within s seconds (0..30) and the clock and drain start anyway (left out:
---                  nothing moves until the first press).
---   taps = n       taps mode: the ring fills a tap at a time, n taps (1..500) before opts.time (the
---                  variant's when left out; 2 to 60 s) runs out wins; no drain; the time starts at
---                  the first tap (or after wait); out of time, ok false and result.timeout.
--- Result: presses (every press), mode ("taps", "top" or the variant), emptied, timeout, variant.
--- A top or taps run's quality is 1.0 won and 0.2 lost.
---
--- opts: cuts, difficulty (0..1: a quicker fill and a smaller mark, a harder part),
--- label (a title over the game; none unless given), stop (false: other keys do nothing), pool (with
--- "any"), and the callbacks onStart(kind), onProgress(progress, cut, cuts, state) and onCut(cut,
--- quality). onProgress's progress runs 0..1 as the cut goes (release: the fill to the mark's middle;
--- spam: the run's time gone, the bar's level for goal "top", the share of the taps made for taps;
--- state "slow" while the bar is low or a taps run is behind its pace).
---
--- gg.minigames.spam({ key = "E", goal = "top", presses = 20, rate = math.random(2, 30), wait = 2,
---     time = 10, stop = false })
---
--- One cut a call (then the walk to the next): step and steps place it among all the cuts, so the
--- dots show the earlier ones done, this one under way and the later ones open, and grades (the
--- earlier cuts' qualities, 0..1) color the done dots by how each went (clean, fair, rough):
--- gg.minigames.release({ cuts = 1, step = 3, steps = 6, grades = { 0.96, 0.58 } }). Up to 32.
---
--- Returns ok, quality (0..1, the mean of the cuts) and the result table.
function gg.minigames.butcher(kind, opts)
    if cutting then return false, 0.0, { stopped = false, error = "a butcher minigame is already running" } end

    local clean = {}

    for key, value in pairs(type(opts) == "table" and opts or {}) do
        if type(value) ~= "function" then clean[key] = value end
    end

    if type(kind) == "table" then
        clean.pool = kind
        kind = "any"
    end

    opts = type(opts) == "table" and opts or {}

    cutting = {
        onStart    = type(opts.onStart) == "function" and opts.onStart or nil,
        onProgress = type(opts.onProgress) == "function" and opts.onProgress or nil,
        onCut      = type(opts.onCut) == "function" and opts.onCut or nil,
    }

    local ok, result = exports.gg_lib:ggMinigame(kind or "any", clean)

    cutting = nil

    result = type(result) == "table" and result or {}

    return ok == true, tonumber(result.quality) or 0.0, result
end

function gg.minigames.release(opts)
    return gg.minigames.butcher("release", opts)
end

function gg.minigames.spam(opts)
    return gg.minigames.butcher("spam", opts)
end

function gg.minigames.skillcheck(opts)
    return gg.minigames.play("skillcheck", opts)
end

function gg.minigames.keymash(opts)
    return gg.minigames.play("keymash", opts)
end

function gg.minigames.timing(opts)
    return gg.minigames.play("timing", opts)
end

function gg.minigames.sequence(opts)
    return gg.minigames.play("sequence", opts)
end

function gg.minigames.memory(opts)
    return gg.minigames.play("memory", opts)
end

function gg.minigames.wordwiz(opts)
    return gg.minigames.play("wordwiz", opts)
end

function gg.minigames.connect(opts)
    return gg.minigames.play("connect", opts)
end

function gg.minigames.hold(opts)
    return gg.minigames.play("hold", opts)
end

function gg.minigames.reflex(opts)
    return gg.minigames.play("reflex", opts)
end

function gg.minigames.breach(opts)
    return gg.minigames.play("breach", opts)
end

function gg.minigames.lockpick(opts)
    return gg.minigames.play("lockpick", opts)
end

function gg.minigames.codecrack(opts)
    return gg.minigames.play("codecrack", opts)
end

function gg.minigames.pathfind(opts)
    return gg.minigames.play("pathfind", opts)
end

function gg.minigames.untangle(opts)
    return gg.minigames.play("untangle", opts)
end

function gg.minigames.wires(opts)
    return gg.minigames.play("wires", opts)
end

function gg.minigames.cancel()
    return exports.gg_lib:ggMinigameCancel()
end

function gg.minigames.active()
    return exports.gg_lib:ggMinigameActive() == true
end
