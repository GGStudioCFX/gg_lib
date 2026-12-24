functions = functions or {}

--------------------------------------------------
-- MARK: The group
--------------------------------------------------

-- City Hall runs no jobs, so its group is the one every GG job shares (gg.jobgroup): made here it shows on the
-- Taxi or Garbage tablet, and the other way round. Out on a job, the group is that job's until it is done.

local NEARBY = 40.0
local EVENT = "gg_cityhall:client:crew"

local ERRORS = {
    not_found       = "noti_crew_not_found",
    self            = "noti_crew_not_found",
    not_leader      = "noti_crew_not_leader",
    group_busy      = "noti_group_busy",
    full            = "noti_crew_full",
    target_busy     = "noti_crew_target_busy",
    already_invited = "noti_crew_already_invited",
    invite_gone     = "noti_crew_invite_gone",
    leave_first     = "noti_crew_leave_first",
    too_soon        = "noti_crew_too_soon",
}

functions.GroupActivity = function(source) return gg.jobgroup.activity(gg.jobgroup.of(source)) end

-- Players close by, for one-tap invites. Anyone online can be invited by their server id.
local function nearby(source, group)
    local out, taken = {}, { [source] = true }
    local here = functions.PlayerCoords(source)

    for _, member in ipairs(gg.jobgroup.sources(group)) do taken[member] = true end

    local invited = gg.jobgroup.invites(group)

    for _, id in ipairs(here and GetPlayers() or {}) do
        local target = tonumber(id)
        local there = target and not taken[target] and functions.PlayerCoords(target)

        if there and #(there - here) <= NEARBY and not gg.jobgroup.busy(target) then
            out[#out + 1] = { id = target, name = functions.PlayerName(target), invited = invited[tostring(target)] ~= nil }
        end

        if #out >= 12 then break end
    end

    return out
end

--- What the Group tab shows. status: 0 alone, 1 member, 2 leader.
functions.Crew = function(source)
    local group = gg.jobgroup.of(source)
    local out = { status = 0, members = {}, invites = {}, nearby = {}, max = gg.jobgroup.MAX, group = false }

    for index, entry in ipairs(gg.jobgroup.invitesFor(source)) do
        out.invites[index] = { id = entry.from, name = functions.PlayerName(entry.from), group = entry.group, job = entry.job }
    end

    if group then
        local activity = gg.jobgroup.activity(group)

        out.status = group.leader == source and 2 or 1
        out.group = { id = group.id, activity = activity and { label = tostring(activity.label or ""), detail = tostring(activity.detail or "") } or false }

        for index, member in ipairs(group.members or {}) do
            local job = functions.CurrentJob(member.source)

            out.members[index] = {
                id = member.source, name = functions.PlayerName(member.source), me = member.source == source,
                leader = member.source == group.leader, job = job and job.label or "",
            }
        end
    end

    if not group or group.leader == source then out.nearby = nearby(source, group) end

    return out
end

local function tell(list, except, key, ...)
    local message = lang:get(key, ...)

    for _, member in ipairs(list) do
        if member ~= except then functions.Notify(member, message) end
    end
end

local function push(list)
    for _, member in ipairs(list) do
        if GetPlayerName(member) then TriggerClientEvent(EVENT, member) end
    end
end

-- Each runs with (source, data, group, members before) and may return who else to refresh.
local AFTER = {
    invite  = function(_, data) return { tonumber(data.id) } end,
    join    = function(source, data)
        local group = gg.jobgroup.get(data.group)
        local members = gg.jobgroup.sources(group)

        tell(members, source, "noti_crew_joined", functions.PlayerName(source))

        return members
    end,
    leave   = function(source, _, members) tell(members, source, "noti_crew_member_left", functions.PlayerName(source)) end,
    kick    = function(_, data, members)
        local target = tonumber(data.id)

        tell({ target }, nil, "noti_crew_kicked")
        tell(members, target, "noti_crew_member_left", functions.PlayerName(target))
    end,
    promote = function(_, data, members)
        local target = tonumber(data.id)

        tell(members, target, "noti_group_new_leader", functions.PlayerName(target))
        tell({ target }, nil, "noti_group_you_lead")
    end,
    disband = function(source, _, members) tell(members, source, "noti_crew_disbanded") end,
    decline = function(_, data)
        local group = gg.jobgroup.get(data.group)

        return group and { group.leader } or nil
    end,
}

functions.CrewAction = function(source, action, data)
    local after = AFTER[action]

    if not after then return { ok = false, error = lang:get("default_error") } end

    local members = gg.jobgroup.sources(gg.jobgroup.of(source))
    local value = (action == "join" or action == "decline") and data.group or data.id
    local result

    if action == "invite" then
        result = gg.jobgroup.invite(source, value, { job = lang:get("ui_brand") })
    else
        result = gg.jobgroup[action](source, value)
    end

    if not result.ok then return { ok = false, error = lang:get(ERRORS[result.error] or "default_error", result.label or "") } end

    push(after(source, data, members) or {})
    push(members)

    return { ok = true, crew = functions.Crew(source) }
end
