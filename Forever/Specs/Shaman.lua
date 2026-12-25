local NHA = _G.NemHealerAlerts
if not (NHA and NHA.Forever) then return end

local function GetTime() return NHA.GetTime() end
local issecretvalue = NHA.issecretvalue
local Perf = NHA.Perf
local AA = NHA.AuraAccess
local AURA_PRESENT, AURA_ABSENT, AURA_UNKNOWN = AA.PRESENT, AA.ABSENT, AA.UNKNOWN

local RIPTIDE = { 408521, 1239242, 1239243 }  -- SpellID ranks 1-3
local WATER_SHIELD_ID = 408510                -- SpellID; node 104732 / entry 129392
local WATER_SHIELD_SECONDS = 600              -- 10m buff duration fallback

local ws = { presence = nil, untilAt = nil, armedFor = nil, uncertain = false }

local function ResetWaterShield()
    ws.presence, ws.untilAt, ws.armedFor, ws.uncertain = nil, nil, nil, false
end

local function ReadNumber(value)
    if issecretvalue(value) or type(value) ~= "number" then return nil end
    return value
end

local function RecordWaterShield(ctx, presence, untilAt)
    ws.presence, ws.untilAt = presence, untilAt
    if presence ~= AURA_PRESENT or not untilAt or ws.armedFor == untilAt then return end
    local delay = untilAt - GetTime()
    if delay <= 0 then return end
    ws.armedFor = untilAt
    NHA.DeferForModule(ctx.mod, "ws-expiry", delay, function()
        if ws.untilAt ~= untilAt then return end
        if ws.uncertain then ws.presence = nil else ws.presence = AURA_ABSENT end
        ws.untilAt, ws.armedFor, ws.uncertain = nil, nil, false
        NHA.ScheduleEvaluate()
    end)
end

local function RecordLiveWaterShield(ctx, presence, expiresAt)
    if presence == AURA_UNKNOWN then return false end
    ws.uncertain = false
    if presence == AURA_PRESENT then
        local untilAt = (expiresAt and expiresAt > GetTime()) and expiresAt or nil
        RecordWaterShield(ctx, AURA_PRESENT, untilAt or ws.untilAt)
    else
        RecordWaterShield(ctx, AURA_ABSENT, nil)
    end
    return true
end

local function ReadSelfWaterShield()
    local result, data = AA.GetAuraBySpellID("player", WATER_SHIELD_ID, { "expirationTime" })
    if result == AURA_PRESENT then
        return AURA_PRESENT, ReadNumber(data and data.expirationTime)
    end
    return result, nil
end

local function ReconcileWaterShield(ctx)
    local db = NHA.db
    if not (db and db.wsEnabled and ctx.state.talented.ws == true) then return end
    if AA.AllRestrictionsInactive() then RecordLiveWaterShield(ctx, ReadSelfWaterShield()) end
end

local function DeferReconcile(ctx, key, delay)
    NHA.DeferForModule(ctx.mod, key, delay, function()
        ReconcileWaterShield(ctx)
        NHA.ScheduleEvaluate()
    end)
end

local function WaterShieldPresence(ctx)
    if AA.AllRestrictionsInactive() then
        local live, expiresAt = ReadSelfWaterShield()
        if RecordLiveWaterShield(ctx, live, expiresAt) then return live end
    end
    return ws.presence or AURA_UNKNOWN
end

-- Display values mirror Specs\ShamanRestoration.lua.
NHA.Forever.NewHealerSpec({
    key = "SHAMAN_FOREVER", class = "SHAMAN", specID = 1489, specName = "Forever Shaman Healer",
    extraEvents = { "UNIT_AURA" },
    unitEvents = { UNIT_AURA = "player" },
    alerts = {
        {
            key = "rt", kind = "ready", name = "Riptide", ranks = RIPTIDE,
            node = 104724, entry = 129384, cooldown = 8,  -- TalentID, EntryID; Dec 15 Forever tuning (was 12s)
            sound = "Shaman: Riptide", priority = NHA.VOICE_PRIO_NORMAL, rank = 1, yOffset = 60,
            color = { r = 0.133, g = 0.827, b = 0.902 },  -- #22D3E6
        },
        {
            key = "ws", kind = "custom", name = "Water Shield", ranks = { WATER_SHIELD_ID },
            node = 104732, entry = 129392,  -- TalentID, EntryID
            sound = "Shaman: Water Shield", priority = NHA.VOICE_PRIO_HIGH, rank = 2, yOffset = 30,
            pullMuteExempt = true,
            color = { r = 0.251, g = 0.651, b = 1.000 },  -- #40A6FF
        },
    },

    OnCast = function(ctx, key)
        if key == "ws" then
            ws.uncertain = false
            RecordWaterShield(ctx, AURA_PRESENT, GetTime() + WATER_SHIELD_SECONDS)
        end
    end,

    OnOpaqueCast = function()
        if ws.presence == AURA_PRESENT then
            ws.uncertain = true
        elseif ws.presence == AURA_ABSENT then
            ws.presence = nil
        end
    end,

    OnEvent = function(ctx, db, event, ...)
        if event == "UNIT_AURA" then
            local unit = ...
            if issecretvalue(unit) then return true, true end
            if unit ~= "player" then return true, true end
            if NHA.SafeInCombat() ~= false then return true, true end
            if not (ctx.mod._deferredWork and ctx.mod._deferredWork["ws-auras"]) then
                DeferReconcile(ctx, "ws-auras", 0.1)
            end
            return true, nil, true
        end
        if event == "GROUP_ROSTER_UPDATE" then
            DeferReconcile(ctx, "ws-roster", 0.2)
            return true
        end
        if event == "PLAYER_REGEN_ENABLED" or event == "PLAYER_ENTERING_WORLD" then
            DeferReconcile(ctx, "ws-reconcile", 0.1)
        end
        return false
    end,

    OnActivate = function(ctx)
        DeferReconcile(ctx, "ws-reconcile", 0.1)
    end,

    -- Must read inline: ACTIVATING is the last dispatch where aura reads still resolve.
    OnRestrictionPhase = function(ctx, phase)
        if phase == "ACTIVATING" then
            local db = NHA.db
            if db and db.wsEnabled and ctx.state.talented.ws == true then
                RecordLiveWaterShield(ctx, ReadSelfWaterShield())
            end
        elseif phase == "DEACTIVATED" then
            DeferReconcile(ctx, "ws-deactivated", 0.1)
        end
        NHA.ScheduleEvaluate()
    end,

    Evaluate = function(ctx, db, healer)
        local wsReady = false
        if healer and db.wsEnabled then
            local talented = ctx.state.talented.ws
            if talented == nil then
                wsReady = nil
            elseif talented == true then
                local presence = WaterShieldPresence(ctx)
                if presence == AURA_UNKNOWN then wsReady = nil else wsReady = (presence == AURA_ABSENT) end
            end
        end
        ctx.Update("ws", wsReady)
        Perf.Mark(ctx.state, "ws")
    end,

    OnClear = function()
        if NHA.CooldownTracker.preserveTrackers and ws.presence == AURA_ABSENT then
            ws.untilAt, ws.armedFor, ws.uncertain = nil, nil, false
        else
            ResetWaterShield()
        end
    end,

    Debug = function()
        NHA.Msg(("  water shield: presence=%s until=%s uncertain=%s"):format(
            tostring(ws.presence), tostring(ws.untilAt), tostring(ws.uncertain)))
    end,
})
