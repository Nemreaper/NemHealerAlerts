local NHA = _G.NemHealerAlerts
if not (NHA and NHA.Forever) then return end

local ipairs = ipairs
local GetTime = GetTime
local issecretvalue = NHA.issecretvalue
local Perf = NHA.Perf
local AA = NHA.AuraAccess
local AURA_PRESENT, AURA_ABSENT, AURA_UNKNOWN = AA.PRESENT, AA.ABSENT, AA.UNKNOWN

local HOLY_SHOCK    = { 1311606, 20473, 20929, 20930 }  -- SpellID ranks 1-4
local LIGHTS_VIGIL  = { 1310911, 1311590, 1311595 }     -- SpellID ranks 1-3
local OATH_OF_LIGHT_ID = 1328548                        -- SpellID; the cast and the ally buff share it

local VIGIL_MARK_SECONDS = 30    -- Light's Vigil buff on the target (tooltip, all ranks)
local OATH_SECONDS       = 300   -- SpellMisc DurationIndex 5 = 300000 ms

local OATH_FIELDS = { "expirationTime", "isFromPlayerOrPlayerPet", "sourceUnit" }

local vigil = { untilAt = nil, uncertainUntil = nil }
local oath = { presence = nil, untilAt = nil, armedFor = nil, uncertain = false }

local function ResetVigil(ctx)
    vigil.untilAt, vigil.uncertainUntil = nil, nil
    if ctx and ctx.state then ctx.state.vigilExpiry = nil end
end

local function ResetOath()
    oath.presence, oath.untilAt, oath.armedFor, oath.uncertain = nil, nil, nil, false
end

-- Only the first instance is returned, so another Paladin's Oath cannot prove ours absent.
local function Owned(data)
    local own = data.isFromPlayerOrPlayerPet
    if type(own) == "boolean" then return own end
    if data.sourceUnit == "player" then return true end
    return nil
end

local function ReadNumber(value)
    if issecretvalue(value) or type(value) ~= "number" then return nil end
    return value
end

-- PRESENT (with expiry when readable) / ABSENT / UNKNOWN across the group.
local function GroupOath()
    local units = NHA:GetGroupUnits()
    if not units then return AURA_UNKNOWN end
    local seen, sawUnknown = {}, false
    for _, unit in ipairs(units) do
        local guid = AA.SafeUnitGUID(unit)
        if guid == nil or not seen[guid] then
            local exists = AA.UnitPresence(unit)
            if exists == nil then
                sawUnknown = true
            elseif exists then
                local result, data = AA.GetAuraBySpellID(unit, OATH_OF_LIGHT_ID, OATH_FIELDS)
                if result == AURA_PRESENT then
                    if Owned(data) == true then return AURA_PRESENT, ReadNumber(data.expirationTime) end
                    sawUnknown = true
                elseif result ~= AURA_ABSENT then
                    sawUnknown = true
                end
            end
            if guid then seen[guid] = true end
        end
    end
    return sawUnknown and AURA_UNKNOWN or AURA_ABSENT
end

-- A known expiry becomes ABSENT through one self-checking one-shot, unless an unreadable
-- cast since then could have renewed the buff.
local function RecordOath(ctx, presence, untilAt)
    oath.presence, oath.untilAt = presence, untilAt
    if presence ~= AURA_PRESENT or not untilAt or oath.armedFor == untilAt then return end
    local delay = untilAt - GetTime()
    if delay <= 0 then return end
    oath.armedFor = untilAt
    NHA.DeferForModule(ctx.mod, "oath-expiry", delay, function()
        if oath.untilAt ~= untilAt then return end
        if oath.uncertain then oath.presence = nil else oath.presence = AURA_ABSENT end
        oath.untilAt, oath.armedFor, oath.uncertain = nil, nil, false
        NHA.ScheduleEvaluate()
    end)
end

local function RecordLiveOath(ctx, presence, expiresAt)
    if presence == AURA_UNKNOWN then return false end
    oath.uncertain = false
    if presence == AURA_PRESENT then
        local untilAt = (expiresAt and expiresAt > GetTime()) and expiresAt or nil
        RecordOath(ctx, AURA_PRESENT, untilAt or oath.untilAt)
    else
        RecordOath(ctx, AURA_ABSENT, nil)
    end
    return true
end

-- Under combatOnly the core skips Evaluate out of combat, and ACTIVATING reads nothing once
-- the combat flag is up, so the out-of-combat reconciliation runs from its own events.
local function ReconcileOath(ctx)
    local db = NHA.db
    if not (db and db.oathEnabled and ctx.state.talented.oath == true) then return end
    if AA.AllRestrictionsInactive() then RecordLiveOath(ctx, GroupOath()) end
end

local function DeferReconcile(ctx, key, delay)
    NHA.DeferForModule(ctx.mod, key, delay, function()
        ReconcileOath(ctx)
        NHA.ScheduleEvaluate()
    end)
end

-- Live out-of-restriction reads win; in combat only the cast ledger and the snapshot remain.
local function OathPresence(ctx)
    if AA.AllRestrictionsInactive() then
        local live, expiresAt = GroupOath()
        if RecordLiveOath(ctx, live, expiresAt) then return live end
    end
    return oath.presence or AURA_UNKNOWN
end

local function VigilOpen()
    local now = GetTime()
    if vigil.uncertainUntil and vigil.uncertainUntil > now then return nil end
    return vigil.untilAt ~= nil and vigil.untilAt > now
end

local function Gated(ctx, db, healer, key)
    if not healer or not db[key .. "Enabled"] then return false end
    return ctx.state.talented[key]
end

NHA.Forever.NewHealerSpec({
    key = "PALADIN_FOREVER", class = "PALADIN", specID = 1486, specName = "Forever Paladin Healer",
    extraEvents = { "UNIT_AURA" },
    alerts = {
        {
            key = "oath", kind = "custom", name = "Oath of Light", ranks = { OATH_OF_LIGHT_ID },
            node = 105330, entry = 130024,  -- TalentID, EntryID
            sound = "Paladin: Oath of Light", priority = NHA.VOICE_PRIO_HIGH, rank = 2, yOffset = 60,
            pullMuteExempt = true,
            color = { r = 1.000, g = 0.420, b = 0.722 },  -- #FF6BB8, as retail Beacon of Light
        },
        {
            key = "vigil", kind = "custom", name = "Light's Vigil", ranks = LIGHTS_VIGIL,
            node = 105320, entry = 130014,  -- TalentID, EntryID
            text = "* HOLY SHOCK MARKED *",
            inlineTimerField = "vigilExpiry",
            sound = "Paladin: Light's Vigil", priority = NHA.VOICE_PRIO_NORMAL, rank = 4, yOffset = -30,
            pullMuteExempt = true,
            color = { r = 0.722, g = 0.949, b = 1.000 },  -- #B8F2FF
        },
        {
            key = "hs", kind = "ready", name = "Holy Shock", ranks = HOLY_SHOCK,
            node = 105323, entry = 130017, cooldown = 10,  -- TalentID, EntryID
            sound = "Paladin: Holy Shock", priority = NHA.VOICE_PRIO_NORMAL, rank = 5, yOffset = -60,
            color = { r = 1.000, g = 0.486, b = 0.000 },  -- #FF7C00
        },
    },

    OnCast = function(ctx, key)
        local now = GetTime()
        if key == "vigil" then
            local untilAt = now + VIGIL_MARK_SECONDS
            vigil.untilAt, vigil.uncertainUntil = untilAt, nil
            ctx.state.vigilExpiry = untilAt
            NHA.DeferForModule(ctx.mod, "vigil-expiry", VIGIL_MARK_SECONDS, function()
                if vigil.untilAt ~= untilAt then return end
                vigil.untilAt = nil
                ctx.state.vigilExpiry = nil
                NHA.ScheduleEvaluate()
            end)
        elseif key == "hs" then
            ResetVigil(ctx)
        elseif key == "oath" then
            oath.uncertain = false
            RecordOath(ctx, AURA_PRESENT, now + OATH_SECONDS)
        end
    end,

    -- An unreadable cast may have been any of the three, so their ledgers stop being proof.
    -- A mark it could have opened lasts at most VIGIL_MARK_SECONDS.
    OnOpaqueCast = function(ctx)
        local untilAt = GetTime() + VIGIL_MARK_SECONDS
        vigil.uncertainUntil = untilAt
        NHA.DeferForModule(ctx.mod, "vigil-uncertain", VIGIL_MARK_SECONDS, function()
            if vigil.uncertainUntil ~= untilAt then return end
            vigil.untilAt, vigil.uncertainUntil = nil, nil
            ctx.state.vigilExpiry = nil
            NHA.ScheduleEvaluate()
        end)
        if oath.presence == AURA_PRESENT then
            oath.uncertain = true
        elseif oath.presence == AURA_ABSENT then
            oath.presence = nil
        end
    end,

    OnEvent = function(ctx, db, event, ...)
        if event == "UNIT_AURA" then
            local unit = ...
            if issecretvalue(unit) then return true end
            if type(unit) ~= "string"
                or (unit ~= "player" and not unit:match("^party%d+$") and not unit:match("^raid%d+$")) then
                return true, true
            end
            DeferReconcile(ctx, "auras", 0.1)
            return true
        end
        if event == "GROUP_ROSTER_UPDATE" then
            DeferReconcile(ctx, "roster", 0.2)
            return true
        end
        if event == "PLAYER_REGEN_ENABLED" or event == "PLAYER_ENTERING_WORLD" then
            DeferReconcile(ctx, "oath-reconcile", 0.1)
        end
        return false
    end,

    OnActivate = function(ctx)
        DeferReconcile(ctx, "oath-reconcile", 0.1)
    end,

    -- Must read inline: ACTIVATING is the last dispatch where aura reads still resolve.
    OnRestrictionPhase = function(ctx, phase)
        if phase == "ACTIVATING" then
            local db = NHA.db
            if db and db.oathEnabled and ctx.state.talented.oath == true then
                RecordLiveOath(ctx, GroupOath())
            end
        end
        NHA.ScheduleEvaluate()
    end,

    Evaluate = function(ctx, db, healer)
        local state = ctx.state
        local oathReady = Gated(ctx, db, healer, "oath")
        if oathReady == true then
            local presence = OathPresence(ctx)
            if presence == AURA_UNKNOWN then oathReady = nil else oathReady = presence == AURA_ABSENT end
        end
        ctx.Update("oath", oathReady)
        Perf.Mark(state, "oath")

        local cue = Gated(ctx, db, healer, "vigil")
        if cue == true then
            local open = VigilOpen()
            if open == true then cue = ctx.SpellReady("hs") else cue = open end
        end
        state.vigilExpiry = (cue == true) and vigil.untilAt or nil
        ctx.Update("vigil", cue)
        Perf.Mark(state, "vigil")
    end,

    -- Suppress generic Holy Shock only while Vigil is enabled and positively actionable.
    SuppressReady = function(ctx, db, healer, key)
        return key == "hs" and ctx.state.vigilActive == true
    end,

    OnClear = function(ctx)
        ResetVigil(ctx)
        ResetOath()
    end,

    Debug = function()
        NHA.Msg(("  vigil mark: until=%s uncertainUntil=%s"):format(
            tostring(vigil.untilAt), tostring(vigil.uncertainUntil)))
        NHA.Msg(("  oath: presence=%s until=%s uncertain=%s"):format(
            tostring(oath.presence), tostring(oath.untilAt), tostring(oath.uncertain)))
    end,
})
