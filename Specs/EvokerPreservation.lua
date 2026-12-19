local NHA = _G.NemHealerAlerts
if not NHA then return end

local ipairs              = ipairs
local GetTime             = GetTime
local C_Spell             = C_Spell
local wipe                = wipe
local issecretvalue       = NHA.issecretvalue

-- =============================================================
-- Spell IDs
-- =============================================================
local REVERSION_ID         = 366155   -- SpellID, whitelisted; 2 charges / 9s recharge
-- Replaces Reversion through the override chain and shares its charge pool.
local MERITHRAS_BLESSING_ID = 1256581 -- SpellID; GetOverrideSpell(366155) returns it while the proc is active
-- The empower cast, NOT the 355941 HoT it applies. Only the cast carries a
-- cooldown; querying the HoT returns nothing and the alert never fires.
local DREAM_BREATH_CAST_ID = 355936   -- SpellID
local TEMPORAL_ANOMALY_ID  = 373861   -- SpellID; 15s CD
local TEMPORAL_BARRIER_ID  = 1291636  -- SpellID; 15s CD, overrides Temporal Anomaly when talented
local VERDANT_EMBRACE_ID   = 360995   -- SpellID; 24s CD
local FIRE_BREATH_ID       = 357208   -- SpellID; 30s CD empower

local ESSENCE_POWER_TYPE = (Enum and Enum.PowerType and Enum.PowerType.Essence) or 19

-- Untalented maxima on purpose: every Preservation modifier only shortens
-- these, so a prediction can run long but never short. A late cue is
-- recoverable; one that fires while the spell is still on cooldown is not.
-- SPELL_UPDATE_COOLDOWN corrects the window whenever the API is readable.
local TEMPORAL_ANOMALY_BASE_CD = 15
local VERDANT_EMBRACE_BASE_CD  = 24
local DREAM_BREATH_BASE_CD     = 30
local FIRE_BREATH_BASE_CD      = 30
local REVERSION_BASE_CD        = 9

-- =============================================================
-- Taint-Safe Helpers
-- =============================================================
local function _toNumber(val)
    return val + 0
end
local function SafeNum(val, fallback)
    if val == nil then return fallback end
    if issecretvalue and issecretvalue(val) then return fallback end
    local ok, result = pcall(_toNumber, val)
    if ok then return result end
    return fallback
end

-- =============================================================
-- State
-- =============================================================
local state = {
    dbActive        = false,
    dbWasActive     = false,
    revcapActive    = false,
    revcapWasActive = false,
    merithraActive         = false,
    merithraWasActive      = false,
    -- Until the override resolves, Reversion keeps the axis and Merithra stays silent.
    merithraKnown          = false,
    merithraOverrideActive = false,
    -- Set by the events that can hand over the proc; read once, at evaluation time.
    merithraDirty          = false,
    taActive        = false,
    taWasActive     = false,
    veActive        = false,
    veWasActive     = false,
    fbActive        = false,
    fbWasActive     = false,
    essenceActive   = false,
    essenceState    = {},

    -- Resolved from the live client. nil means "not yet known" and must
    -- never be collapsed into a real value; every consumer fails closed.
    taSpellID       = TEMPORAL_ANOMALY_ID,
    taKnown         = false,

}

local COOLDOWNS = {
    db     = { spellID = DREAM_BREATH_CAST_ID, duration = DREAM_BREATH_BASE_CD },
    revcap = { spellID = REVERSION_ID, duration = REVERSION_BASE_CD, chargeCapped = true },
    -- Merithra rides Reversion's charge pool, so one banked charge is enough to cast it.
    merithra = { spellID = MERITHRAS_BLESSING_ID, cooldownSpellID = REVERSION_ID,
                 duration = REVERSION_BASE_CD, mode = "charge-ready" },
    ta     = { spellID = TEMPORAL_ANOMALY_ID, duration = TEMPORAL_ANOMALY_BASE_CD },
    ve     = { spellID = VERDANT_EMBRACE_ID, duration = VERDANT_EMBRACE_BASE_CD, mode = "charge-cap-multi" },
    fb     = { spellID = FIRE_BREATH_ID, duration = FIRE_BREATH_BASE_CD },
}
local cooldownSet = NHA.CooldownTracker:CreateSet(COOLDOWNS)
local cooldowns = cooldownSet.trackers
state.cooldowns = cooldowns

-- =============================================================
-- Talent-Dependent Resolution
-- =============================================================
-- Temporal Barrier does not sit beside Temporal Anomaly — it overrides it,
-- so the action bar's real spell comes from the override chain. Alerting on
-- a spell the player does not have would fire on a permanently ready button.
local function ResolveTemporalSpell()
    state.taDirty = false
    local baseResolved = false
    if C_Spell and C_Spell.GetOverrideSpell then
        local ok, override = pcall(C_Spell.GetOverrideSpell, TEMPORAL_ANOMALY_ID)
        local id = ok and SafeNum(override, nil) or nil
        if id and id > 0 then
            if id ~= TEMPORAL_ANOMALY_ID then
                state.taSpellID, state.taKnown = id, true
                return
            end
            baseResolved = true
        end
    end
    if NHA.IsKnownSpell(TEMPORAL_BARRIER_ID) == true then
        state.taSpellID, state.taKnown = TEMPORAL_BARRIER_ID, true
    elseif baseResolved then
        state.taSpellID = TEMPORAL_ANOMALY_ID
        state.taKnown = NHA.IsKnownSpell(TEMPORAL_ANOMALY_ID)
    else
        state.taKnown = nil
    end
end

-- Merithra's Blessing replaces Reversion rather than sitting beside it, so the override
-- chain names the occupant. An unresolved read leaves both alerts unknown.
local function ResolveMerithraOverride()
    state.merithraDirty = false
    state.merithraKnown = false
    state.merithraOverrideActive = nil
    if not (C_Spell and C_Spell.GetOverrideSpell) then return end
    local ok, override = pcall(C_Spell.GetOverrideSpell, REVERSION_ID)
    if not ok then return end
    local id = SafeNum(override, nil)
    if not id or id <= 0 then return end
    state.merithraOverrideActive = id == MERITHRAS_BLESSING_ID
    state.merithraKnown    = true
end

local function RefreshTalentState()
    ResolveTemporalSpell()
    cooldowns.ta.spellID = state.taSpellID
    ResolveMerithraOverride()
end

local function SeedCooldowns()
    NHA.CooldownTracker:SeedSet(cooldownSet)
end

-- Paired talent events replace one deferred refresh, canceled on deactivation.
local EvokerPres
local function ScheduleTalentRefresh()
    NHA.DeferForModule(EvokerPres, "talents", 0.5, function()
        RefreshTalentState()
        SeedCooldowns()
        NHA.ScheduleEvaluate()
    end)
end

-- =============================================================
-- Alert Definitions
-- =============================================================
-- Merithra replaces Reversion, so the two are mutually exclusive and share one row.
local REVERSION_Y = -25
local MERITHRA_Y  = REVERSION_Y

local ALERTS = {
    {
        key          = "db",
        spellID      = DREAM_BREATH_CAST_ID,
        spellFallback = "Dream Breath",
        textSpellFallback = "DREAM BREATH",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 0.486, g = 1.000, b = 0.831 },  -- #7CFFD4
        hasTimer     = false,
        yOffset      = 75,
        defaultSound = "Evoker: Dream Breath",
        rank         = 5,
        priority     = NHA.VOICE_PRIO_NORMAL,
    },
    {
        key          = "fb",
        spellID      = FIRE_BREATH_ID,
        spellFallback = "Fire Breath",
        textSpellFallback = "FIRE BREATH",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 1.000, g = 0.475, b = 0.259 },  -- #FF7942
        hasTimer     = false,
        yOffset      = 50,
        defaultSound = "Evoker: Fire Breath",
        rank         = 7,
        priority     = NHA.VOICE_PRIO_LOW,
    },
    {
        key          = "ta",
        spellID      = TEMPORAL_ANOMALY_ID,
        spellFallback = "Temporal Anomaly",
        textSpellFallback = "TEMPORAL ANOMALY",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 1.000, g = 0.816, b = 0.000 },  -- #FFD000
        hasTimer     = false,
        yOffset      = 25,
        defaultSound = "Evoker: Temporal Anomaly",
        rank         = 4,
        priority     = NHA.VOICE_PRIO_HIGH,
    },
    {
        key          = "ve",
        spellID      = VERDANT_EMBRACE_ID,
        spellFallback = "Verdant Embrace",
        textSpellFallback = "VERDANT EMBRACE",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 0.373, g = 0.796, b = 1.000 },  -- #5FCBFF
        hasTimer     = false,
        yOffset      = 0,
        defaultSound = "Evoker: Verdant Embrace",
        rank         = 6,
        priority     = NHA.VOICE_PRIO_NORMAL,
    },
    -- noTest keeps /nha test showing Reversion alone on the shared row.
    {
        key          = "merithra",
        spellID      = MERITHRAS_BLESSING_ID,
        spellFallback = "Merithra's Blessing",
        textSpellFallback = "MERITHRA'S BLESSING",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 0.400, g = 0.898, b = 0.400 },  -- #66E566
        hasTimer     = false,
        yOffset      = MERITHRA_Y,
        defaultSound = "Evoker: Merithra's Blessing",
        rank         = 2,
        priority     = NHA.VOICE_PRIO_HIGH,
        noTest       = true,
    },
    {
        key          = "revcap",
        spellID      = REVERSION_ID,
        spellFallback = "Reversion",
        textSpellFallback = "REVERSION",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 0.000, g = 0.831, b = 0.671 },  -- #00D4AB
        hasTimer     = false,
        yOffset      = REVERSION_Y,
        defaultSound = "Evoker: Reversion",
        rank         = 3,
        priority     = NHA.VOICE_PRIO_HIGH,
    },
    {
        key          = "essence",
        label        = "Essence Capped",
        text         = "* SPEND ESSENCE *",
        defaultColor = { r = 1.000, g = 0.200, b = 0.200 },  -- #FF3333
        hasTimer     = false,
        yOffset      = -50,
        defaultSound = "Evoker: Spend Essence",
        rank         = 1,
        priority     = NHA.VOICE_PRIO_CRITICAL,
    },
}

-- =============================================================
-- Defaults
-- =============================================================
local DEFAULTS = {
    dbEnabled            = true,
    dbSoundEnabled       = true,
    dbSoundName          = "Evoker: Dream Breath",
    revcapEnabled        = true,
    revcapSoundEnabled   = true,
    revcapSoundName      = "Evoker: Reversion",
    merithraEnabled      = true,
    merithraSoundEnabled = true,
    merithraSoundName    = "Evoker: Merithra's Blessing",
    taEnabled            = true,
    taSoundEnabled       = true,
    taSoundName          = "Evoker: Temporal Anomaly",
    veEnabled            = true,
    veSoundEnabled       = true,
    veSoundName          = "Evoker: Verdant Embrace",
    fbEnabled            = true,
    fbSoundEnabled       = true,
    fbSoundName          = "Evoker: Fire Breath",
    essenceEnabled       = true,
    essenceSoundEnabled  = true,
    essenceSoundName     = "Evoker: Spend Essence",
    alertColors           = {
        db       = { r = 0.486, g = 1.000, b = 0.831 },  -- #7CFFD4
        fb       = { r = 1.000, g = 0.475, b = 0.259 },  -- #FF7942
        ta       = { r = 1.000, g = 0.816, b = 0.000 },  -- #FFD000
        ve       = { r = 0.373, g = 0.796, b = 1.000 },  -- #5FCBFF
        merithra = { r = 0.400, g = 0.898, b = 0.400 },  -- #66E566
        revcap   = { r = 0.000, g = 0.831, b = 0.671 },  -- #00D4AB
        essence  = { r = 1.000, g = 0.200, b = 0.200 },  -- #FF3333
    },
}

-- =============================================================
-- Module Table
-- =============================================================
EvokerPres = {
    class     = "EVOKER",
    specIndex = 2,
    specID    = 1468,
    specName  = "Preservation",
    alerts    = ALERTS,
    defaults  = DEFAULTS,
    state     = state,

    extraEvents = {
        "UNIT_AURA",
        "SPELL_UPDATE_COOLDOWN",
        "SPELL_UPDATE_CHARGES",
        "SPELLS_CHANGED",
        "UNIT_POWER_FREQUENT",
        "UNIT_MAXPOWER",
        "UNIT_SPELLCAST_SUCCEEDED",
    },
    unitEvents = {
        UNIT_AURA = "player",
        UNIT_POWER_FREQUENT = "player",
        UNIT_MAXPOWER = "player",
        UNIT_SPELLCAST_SUCCEEDED = "player",
    },
}

-- A solo Evaluate clears gameplay state on every pass; the talent re-probe is not gameplay.
local KEEP_ON_CLEAR = { talents = true }

-- =============================================================
-- ClearAllState
-- =============================================================
function EvokerPres:ClearAllState()
    state.dbActive      = false
    state.dbWasActive   = false
    state.revcapActive  = false
    state.revcapWasActive = false
    state.merithraActive         = false
    state.merithraWasActive      = false
    state.merithraKnown          = false
    state.merithraOverrideActive = false
    state.merithraDirty          = true
    state.taActive      = false
    state.taWasActive   = false
    state.veActive      = false
    state.veWasActive   = false
    state.fbActive      = false
    state.fbWasActive   = false
    state.essenceActive = false
    wipe(state.essenceState)
    NHA.CancelModuleWork(self, KEEP_ON_CLEAR)
    state.taSpellID = TEMPORAL_ANOMALY_ID
    state.taKnown   = nil
    state.taDirty   = true
    NHA.CooldownTracker:ResetSet(cooldownSet)
end

-- =============================================================
-- Cooldown readiness
-- =============================================================
local function EvaluateCooldown(key, enabled)
    local ready
    if enabled == true then ready = NHA.CooldownTracker:IsReady(cooldowns[key])
    elseif enabled == false then ready = false end
    NHA.AlertHelpers.UpdateReady(state, key, ready)
end

-- =============================================================
-- Evaluate
-- =============================================================
function EvokerPres:Evaluate(db)
    if state.taDirty then
        ResolveTemporalSpell()
        cooldowns.ta.spellID = state.taSpellID
    end
    EvaluateCooldown("db", db.dbEnabled)
    -- Resolved here, once, so a burst of events costs one read of the freshest value.
    if state.merithraDirty then ResolveMerithraOverride() end
    -- One axis, one occupant: whichever spell the player actually has.
    local merithra, reversion
    if state.merithraKnown then
        merithra = state.merithraOverrideActive
        reversion = not merithra
    end
    EvaluateCooldown("revcap", db.revcapEnabled and reversion)
    EvaluateCooldown("merithra", db.merithraEnabled and merithra)
    EvaluateCooldown("ta", db.taEnabled and state.taKnown)
    EvaluateCooldown("ve", db.veEnabled)
    EvaluateCooldown("fb", db.fbEnabled)

    if db.essenceEnabled then
        state.essenceActive = NHA.AlertHelpers.EvalPowerCap(
            state.essenceState, ESSENCE_POWER_TYPE, "essence")
    else
        state.essenceActive = false
        state.essenceState.wasCapped = false
    end

end

-- =============================================================
-- OnActivate
-- =============================================================
function EvokerPres:OnActivate(db)
    NHA:ResolveAlertSpellNames(ALERTS, C_Spell, issecretvalue)
    RefreshTalentState()
    NHA.CooldownTracker:ActivateSet(cooldownSet)
    SeedCooldowns()
end

function EvokerPres:OnDeactivate()
    NHA.CancelModuleWork(self)
    NHA.CooldownTracker:DeactivateSet(cooldownSet)
end

-- =============================================================
-- Debug — resolves the IDs that could not be pinned outside the client
-- =============================================================
function EvokerPres:Debug(db)
    NHA.Msg("Evoker: temporal spell = " .. tostring(state.taSpellID)
        .. ", known = " .. tostring(state.taKnown)
        .. " (anomaly " .. TEMPORAL_ANOMALY_ID .. " / barrier " .. TEMPORAL_BARRIER_ID .. ")")
    NHA.Msg("Evoker: maxCharges VE = " .. tostring(cooldowns.ve.maxCharges)
        .. ", DB = " .. tostring(cooldowns.db.maxCharges)
        .. ", FB = " .. tostring(cooldowns.fb.maxCharges)
        .. ", Reversion = " .. tostring(cooldowns.revcap.maxCharges))
    NHA.Msg("Evoker: Essence " .. tostring(state.essenceState.current)
        .. "/" .. tostring(state.essenceState.max)
        .. " (powerType " .. tostring(ESSENCE_POWER_TYPE) .. ")")
    for _, key in ipairs({ "ta", "ve", "db", "fb", "revcap" }) do
        local tracker = cooldowns[key]
        NHA.Msg("Evoker: " .. key .. " known = " .. tostring(tracker.known)
            .. ", readyIn = " .. tostring(tracker.readyAt and
                string.format("%.1f", tracker.readyAt - GetTime()) or "?"))
    end
end

-- The core only reaches a spec's debug output through this table, so /nha
-- spelldump is what makes the dump above usable in game.
EvokerPres.slashCommands = {
    ["spelldump"] = function(mod, db)
        mod:Debug(db)
    end,
}

-- =============================================================
-- OnEvent
-- =============================================================
function EvokerPres:OnEvent(db, event, ...)
    if event == "UNIT_AURA" then
        local unit = ...
        -- Nothing evaluated here reads an ally's auras.
        if issecretvalue(unit) then return true end
        if unit ~= "player" then return true, true end
        -- Merithra procs as a player buff, and the override chain is what names it.
        state.merithraDirty = true
        NHA.ScheduleEvaluate()
        return true
    end

    if event == "SPELL_UPDATE_COOLDOWN" or event == "SPELL_UPDATE_CHARGES" then
        -- The override can flip mid-combat, and these arrive far more often than SPELLS_CHANGED.
        state.merithraDirty = true
        SeedCooldowns()
        NHA.ScheduleEvaluate()
        return true
    end

    if event == "UNIT_POWER_FREQUENT" or event == "UNIT_MAXPOWER" then
        local unit, powerToken = ...
        -- Explicitly exclude irrelevant source projection, without confusing it
        -- with the relevant Essence event's handled/scheduled result below.
        if issecretvalue(unit) or issecretvalue(powerToken) then return true, true end
        if unit ~= "player" or powerToken == nil then return true, true end
        if powerToken ~= "ESSENCE" then return true, true end
        -- An Essence spend is what hands over the proc, so the chain needs re-reading.
        state.merithraDirty = true
        NHA.ScheduleEvaluate()
        return true
    end

    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        local unit, _, spellID = ...
        if not issecretvalue(unit) and unit ~= "player" then return true, true end
        if issecretvalue(unit) or issecretvalue(spellID) then return true end
        local tracker
        if spellID == state.taSpellID then
            tracker = cooldowns.ta
        elseif spellID == VERDANT_EMBRACE_ID then
            tracker = cooldowns.ve
        elseif spellID == DREAM_BREATH_CAST_ID then
            tracker = cooldowns.db
        elseif spellID == FIRE_BREATH_ID then
            tracker = cooldowns.fb
        elseif spellID == REVERSION_ID or spellID == MERITHRAS_BLESSING_ID then
            -- One button, one charge pool: either cast spends from both trackers.
            NHA.CooldownTracker:Arm(cooldowns.revcap)
            NHA.CooldownTracker:Arm(cooldowns.merithra)
            -- Casting Merithra consumes the proc, so the chain reverts on this same cast.
            state.merithraDirty = true
            return false
        else
            return true
        end
        NHA.CooldownTracker:Arm(tracker)
        return false
    end

    if event == "PLAYER_TALENT_UPDATE" or event == "TRAIT_CONFIG_UPDATED" then
        state.taKnown = nil
        state.merithraKnown = false
        ScheduleTalentRefresh()
        return true
    end

    -- PLAYER_ALIVE is consumed by core; subsequent cooldown, charge, and
    -- combat-end events reconcile the shared model after resurrection.
    if event == "PLAYER_ENTERING_WORLD" then
        RefreshTalentState()
        SeedCooldowns()
        return false
    end

    if event == "PLAYER_REGEN_ENABLED" then
        if not state.taKnown then ResolveTemporalSpell() end
        cooldowns.ta.spellID = state.taSpellID
        state.merithraDirty = true
        SeedCooldowns()
        return false
    end

    if event == "SPELLS_CHANGED" then
        RefreshTalentState()
        SeedCooldowns()
        return false
    end

    return false
end

NHA:RegisterSpec("EVOKER_PRES", EvokerPres)
