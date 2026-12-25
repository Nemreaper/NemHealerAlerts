local NHA = _G.NemHealerAlerts
if not (NHA and NHA.Forever) then return end

local function GetTime() return NHA.GetTime() end
local issecretvalue = NHA.issecretvalue
local Perf = NHA.Perf
local AA = NHA.AuraAccess
local AURA_ABSENT, AURA_UNKNOWN = AA.ABSENT, AA.UNKNOWN

local HOLY_SHOCK    = { 1311606, 20473, 20929, 20930 }  -- SpellID ranks 1-4
local LIGHTS_VIGIL  = { 1310911, 1311590, 1311595 }     -- SpellID ranks 1-3
local OATH_OF_LIGHT_ID = 1328548                        -- SpellID; the cast and the ally buff share it

local VIGIL_MARK_SECONDS = 30    -- Light's Vigil buff on the target (tooltip, all ranks)
local OATH_SECONDS       = 300   -- SpellMisc DurationIndex 5 = 300000 ms

local OATH_FIELDS = { "expirationTime", "sourceUnit" }

local vigil = { untilAt = nil, uncertainUntil = nil }
local oath = NHA.GroupAuraLedger:New(nil, {
    spellID = OATH_OF_LIGHT_ID,
    fields = OATH_FIELDS,
    duration = OATH_SECONDS,
    expiryKey = "oath-expiry",
})

local function ResetVigil(ctx)
    vigil.untilAt, vigil.uncertainUntil = nil, nil
    if ctx and ctx.state then ctx.state.vigilExpiry = nil end
end

-- Under combatOnly the core skips Evaluate out of combat, and ACTIVATING reads nothing once
-- the combat flag is up, so the out-of-combat reconciliation runs from its own events.
local function ReconcileOath(ctx)
    oath.mod = ctx.mod
    local db = NHA.db
    if not (db and db.oathEnabled and ctx.state.talented.oath == true) then return end
    oath:Reconcile(false)
end

local function DeferReconcile(ctx, key, delay)
    oath.mod = ctx.mod
    NHA.DeferForModule(ctx.mod, key, delay, function()
        ReconcileOath(ctx)
        NHA.ScheduleEvaluate()
    end)
end

-- Live out-of-restriction reads win; in combat only the cast ledger and the snapshot remain.
local function OathPresence(ctx)
    oath.mod = ctx.mod
    return oath:QueryPresence()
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
    extraEvents = { "UNIT_AURA", "UNIT_SPELLCAST_SENT" },
    unitEvents = { UNIT_SPELLCAST_SENT = "player" },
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

    OnCast = function(ctx, key, _, castGUID)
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
            oath.mod = ctx.mod
            oath:RecordCast(castGUID, OATH_OF_LIGHT_ID)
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
        oath:OnOpaqueCast()
    end,

    OnEvent = function(ctx, db, event, ...)
        if event == "UNIT_SPELLCAST_SENT" then
            local unit, target, castGUID, spellID = ...
            if not issecretvalue(unit) and type(unit) == "string" and unit == "player" then
                if not issecretvalue(spellID) and type(spellID) == "number" and spellID == OATH_OF_LIGHT_ID then
                    oath:RecordSent(castGUID, target, OATH_OF_LIGHT_ID)
                end
            end
            return true, true
        end
        if event == "UNIT_AURA" then
            local unit = ...
            if not NHA.IsRosterUnit(unit) then
                return true, true
            end
            if NHA.SafeInCombat() ~= false then return true, true end
            if not (ctx.mod._deferredWork and ctx.mod._deferredWork.auras) then
                DeferReconcile(ctx, "auras", 0.1)
            end
            return true, nil, true
        end
        if event == "GROUP_ROSTER_UPDATE" then
            oath:OnRosterUpdate()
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
            oath.mod = ctx.mod
            local db = NHA.db
            if db and db.oathEnabled and ctx.state.talented.oath == true then
                oath:Reconcile(true)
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
        oath:Reset(NHA.CooldownTracker.preserveTrackers == true)
    end,

    Debug = function()
        NHA.Msg(("  vigil mark: until=%s uncertainUntil=%s"):format(
            tostring(vigil.untilAt), tostring(vigil.uncertainUntil)))
        NHA.Msg(("  oath: presence=%s until=%s uncertain=%s"):format(
            tostring(oath.presence), tostring(oath.untilAt), tostring(oath.uncertain)))
    end,
})
