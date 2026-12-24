local NHA = _G.NemHealerAlerts
if not NHA then return end

local string_format       = string.format
local GetTime             = GetTime
local issecretvalue       = NHA.issecretvalue

-- =============================================================
-- Spell / Aura IDs
-- =============================================================
local LIFEBLOOM_ID = 33763
-- Lifebloom is unreadable in combat, so its expiry is predicted from our own casts.
local LB_DURATION        = 15.0
-- A refresh carries over at most this much, and Expiring leads the predicted expiry by it.
local LB_PANDEMIC_WINDOW = 4.5
local REGROWTH_ID             = 8936
local NATURES_SWIFTNESS_ID    = 132158
local NATURES_SWIFTNESS_NODE  = 82050   -- TalentID
local NATURES_SWIFTNESS_ENTRY = 103101  -- EntryID
local NATURES_SWIFTNESS_CD    = 60.0
local EFFLORESCENCE_ID        = 145205
local EFFLORESCENCE_NODE      = 82057   -- TalentID
local EFFLORESCENCE_ENTRY     = 103111  -- EntryID
local EFFLORESCENCE_DURATION  = 30.0
local OVERGROWTH_NODE_ID      = 82051   -- TalentID
local OVERGROWTH_ENTRY_ID     = 103103  -- EntryID
local OVERGROWTH_TALENT_ID    = 203651  -- SpellID
local REBIRTH_ID              = 20484   -- SpellID; consumes Nature's Swiftness
local ENTANGLING_ROOTS_ID     = 339     -- SpellID; consumes Nature's Swiftness

local SPELL_SOTF              = 114108  -- SpellID, buff aura (not whitelisted); talent def = 158478 (live-verified 2026-05-27)
local SOTF_NODE_ID            = 82055   -- TalentID
local SOTF_ENTRY_ID           = 103109  -- EntryID
local SOTF_TALENT_SPELL_ID    = 158478  -- SpellID (talent definition; distinct from buff aura 114108)
local TALENT_REPROBE_DELAY    = 0.5
local WILD_GROWTH_ID          = 48438   -- SpellID; Node 82205, Entry 103283 (live-verified 2026-05-27)
local SWIFTMEND_ID            = 18562   -- SpellID; Node 82047, Entry 103098 (live-verified 2026-05-27)
local DREAMSURGE_SWIFTMEND_ID = 1320131 -- SpellID; 12.2 PTR2 Dreamsurge Swiftmend override (cat=1576)
local SOTF_CONSUMER_IDS       = { [774]=true, [155777]=true, [8936]=true }
local SOTF_BUFF_DURATION      = 15.0

local WG_DURATION_BASE       = 10.0
local SWIFTMEND_BASE_CD_SEC = 15.0

-- =============================================================
-- Module State
-- =============================================================
local DruidResto
local state = {
    lbExpiry            = nil,
    lbReminderDeadline  = nil,
    lbReminderAnnounced = false,
    castlbAnnounced     = false,
    lbTarget            = nil,
    lbLastCarry         = 0,
    lbSentSpell         = nil,
    lbSentGUID          = nil,
    lbSentTarget        = nil,
    lbOvergrowthArmed   = false,
    lbCastEpoch          = 0,
    lbActive             = false,
    sotfActive      = false,
    sotfWasActive   = false,
    sotfExpire      = 0,
    sotfTimeMod     = 1,
    sotfProcPending = false,
    sotfInstID      = nil,
    hasSOTFTalent   = false,
    hasOvergrowthTalent = nil,
    hasNSTalent     = nil,
    hasEffloTalent  = nil,
    dnsActive       = false,
    dnsWasActive    = false,
    effloActive     = false,
    effloWasActive  = false,
    effloExpire     = 0,
    wgActive      = false,
    wgWasReady    = false,
    wgOnRealCD    = false,
    wgInitialized = false,
    wgLogEnabled       = false,
    wgLogLastCastAt    = 0,
    wgLogLastPredicted = 0,
    swiftmendActive     = false,
    swWasReady          = false,
    swLastCastAt           = 0,
    swOverrideID        = nil,
    swSentOverrideID    = nil,
    swSentCastGUID      = nil,
    castlbActive   = false,
    castlbWasActive= false,
}

local DRUID_COOLDOWNS = {
    wg = { spellID = WILD_GROWTH_ID, duration = WG_DURATION_BASE },
    swiftmend = {
        spellID = SWIFTMEND_ID,
        duration = SWIFTMEND_BASE_CD_SEC,
        mode = "charge-cap-multi",
    },
    dns = {
        spellID = NATURES_SWIFTNESS_ID,
        duration = NATURES_SWIFTNESS_CD,
        mode = "spell-ready",
    },
}

local cooldownSet = NHA.CooldownTracker:CreateSet(DRUID_COOLDOWNS)
local cooldowns = cooldownSet.trackers

state.cooldowns = cooldowns

local function SwiftmendIsReady()
    return NHA.CooldownTracker:IsReady(cooldowns.swiftmend)
end

local SeedCooldowns

-- =============================================================
-- Alert Definitions
-- =============================================================
local SOTF_Y      =  30
local SWIFTMEND_Y =   0
local WG_Y        = -30
local CAST_LB_Y   = -60
local ALERTS = {
    {
        key          = "lb",
        spellID      = 33763,
        spellFallback = "Lifebloom",
        textSpellFallback = "LIFEBLOOM",
        label        = "%s Expiring",
        text         = "* %s EXPIRING *",
        defaultColor = { r = 0.0,   g = 1.0,   b = 0.400 },  -- #00FF66
        hasTimer     = false,
        inlineTimerField = "lbExpiry",
        yOffset      = CAST_LB_Y,
        defaultSound = "Druid: Lifebloom Expiring",
        rank         = 1,
        priority     = NHA.VOICE_PRIO_CRITICAL,
        pullMuteExempt = true,
    },
    {
        key          = "castlb",
        spellID      = 33763,
        spellFallback = "Lifebloom",
        textSpellFallback = "LIFEBLOOM",
        label        = "Cast %s",
        text         = "* CAST %s *",
        defaultColor = { r = 0.0,   g = 1.0,   b = 0.400 },  -- #00FF66
        hasTimer     = false,
        yOffset      = CAST_LB_Y,
        noTest       = true, -- Mutually exclusive Lifebloom phases share their display slot.
        defaultSound = "Druid: Lifebloom Missing",
        rank         = 2,
        priority     = NHA.VOICE_PRIO_HIGH,
        pullMuteExempt = true,
    },
    {
        key          = "sotf",
        spellID      = SPELL_SOTF,
        spellFallback = "Soul of the Forest",
        textSpellFallback = "SOUL OF THE FOREST",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 0.0,   g = 1.0,   b = 0.898 },  -- #00FFE5
        hasTimer     = false,
        yOffset      = SOTF_Y,
        defaultSound = "Druid: Soul of the Forest",
        rank         = 4,
        priority     = NHA.VOICE_PRIO_NORMAL,
        pullMuteExempt = true,
    },
    {
        key          = "wg",
        spellID      = WILD_GROWTH_ID,
        spellFallback = "Wild Growth",
        textSpellFallback = "WILD GROWTH",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 0.714, g = 1.0,   b = 0.0   },  -- #B6FF00
        hasTimer     = false,
        yOffset      = WG_Y,
        defaultSound = "Druid: Wild Growth",
        rank         = 6,
        priority     = NHA.VOICE_PRIO_LOW,
    },
    {
        key          = "swiftmend",
        spellID      = SWIFTMEND_ID,
        spellFallback = "Swiftmend",
        textSpellFallback = "SWIFTMEND",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 0.490, g = 0.643, b = 0.800 },  -- #7DA4CC calibrated blued slate
        hasTimer     = false,
        yOffset      = SWIFTMEND_Y,
        defaultSound = "Druid: Swiftmend",
        rank         = 3,
        priority     = NHA.VOICE_PRIO_NORMAL,
    },
    {
        key          = "dns",
        spellID      = NATURES_SWIFTNESS_ID,
        spellFallback = "Nature's Swiftness",
        textSpellFallback = "NATURE'S SWIFTNESS",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 0.796, g = 1.000, b = 0.302 },  -- #CBFF4D
        hasTimer     = false,
        yOffset      = -90,
        defaultSound = "Druid: Nature's Swiftness",
        rank         = 5,
        priority     = NHA.VOICE_PRIO_HIGH,
    },
    {
        key          = "efflo",
        spellID      = EFFLORESCENCE_ID,
        spellFallback = "Efflorescence",
        textSpellFallback = "EFFLORESCENCE",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 0.200, g = 0.851, b = 0.451 },  -- #33D973
        hasTimer     = false,
        yOffset      = -120,
        defaultSound = "Druid: Efflorescence",
        rank         = 7,
        priority     = NHA.VOICE_PRIO_LOW,
        pullMuteExempt = true,
    },

}

-- =============================================================
-- Saved-Variable Defaults
-- =============================================================
local DEFAULTS = {
    lbEnabled           = true,
    lbSoundEnabled      = true,
    lbSoundName         = "Druid: Lifebloom Expiring",
    sotfEnabled         = true,
    sotfSoundEnabled    = true,
    sotfSoundName       = "Druid: Soul of the Forest",
    wgEnabled           = false,
    wgSoundEnabled      = true,
    wgSoundName         = "Druid: Wild Growth",
    castlbEnabled       = true,
    castlbSoundEnabled  = true,
    castlbSoundName     = "Druid: Lifebloom Missing",
    swiftmendEnabled        = true,
    swiftmendSoundEnabled   = true,
    swiftmendSoundName      = "Druid: Swiftmend",
    dnsEnabled          = true,
    dnsSoundEnabled     = true,
    dnsSoundName        = "Druid: Nature's Swiftness",
    effloEnabled        = false,
    effloSoundEnabled   = true,
    effloSoundName      = "Druid: Efflorescence",
    lbAlertText         = nil,
    castlbAlertText     = nil,
    sotfAlertText       = nil,
    wgAlertText         = nil,
    swiftmendAlertText  = nil,
    dnsAlertText        = nil,
    effloAlertText      = nil,
    alertColors         = {
        lb        = { r = 0.0,   g = 1.0,   b = 0.400 },
        castlb    = { r = 0.0,   g = 1.0,   b = 0.400 },
        sotf      = { r = 0.0,   g = 1.0,   b = 0.898 },
        wg        = { r = 0.714, g = 1.0,   b = 0.0   },
        swiftmend = { r = 0.490, g = 0.643, b = 0.800 },  -- #7DA4CC calibrated blued slate
        dns       = { r = 0.796, g = 1.000, b = 0.302 },  -- #CBFF4D
        efflo     = { r = 0.200, g = 0.851, b = 0.451 },  -- #33D973
    },
}

-- Talent identity gates only the proc alerts. Charge capacity comes from the live API.
local function CheckSOTFTalent()
    return NHA.Talents.Check(SOTF_NODE_ID, SOTF_ENTRY_ID, SOTF_TALENT_SPELL_ID)
end

local function RefreshDruidTalents()
    state.hasSOTFTalent       = CheckSOTFTalent()
    state.hasOvergrowthTalent = NHA.Talents.Check(OVERGROWTH_NODE_ID, OVERGROWTH_ENTRY_ID, OVERGROWTH_TALENT_ID)
    state.hasNSTalent         = NHA.Talents.Check(NATURES_SWIFTNESS_NODE, NATURES_SWIFTNESS_ENTRY, NATURES_SWIFTNESS_ID)
    state.hasEffloTalent      = NHA.Talents.Check(EFFLORESCENCE_NODE, EFFLORESCENCE_ENTRY, EFFLORESCENCE_ID)
end

local function GetWGDuration()
    return cooldowns.wg.duration or WG_DURATION_BASE
end

local function GetSwiftmendCooldownDuration()
    return cooldowns.swiftmend.duration or SWIFTMEND_BASE_CD_SEC
end

-- =============================================================
-- Taint-Safe Static Workers
-- =============================================================
local function SafeNum(val, fallback)
    if issecretvalue(val) or type(val) ~= "number" then return fallback end
    return val
end

-- =============================================================
-- Swiftmend Dynamic Override (e.g. Dreamsurge)
-- =============================================================
-- Read dynamically so temporary spell overrides never depend on hardcoded IDs.
local function ReadSwiftmendOverride()
    if not (C_Spell and type(C_Spell.GetOverrideSpell) == "function") then return nil end
    local ok, override = pcall(C_Spell.GetOverrideSpell, SWIFTMEND_ID)
    if not ok then return nil end
    local id = SafeNum(override, nil)
    if not id or id <= 0 or id % 1 ~= 0 then return nil end
    return id
end

local function ClearSwiftmendSentOverride()
    state.swSentOverrideID = nil
    state.swSentCastGUID   = nil
end

local function ClearSwiftmendOverride()
    state.swOverrideID = nil
    cooldowns.swiftmend.overrideSpellID = nil
    ClearSwiftmendSentOverride()
end

local function RefreshSwiftmendOverride()
    local overrideID = ReadSwiftmendOverride()
    if overrideID == nil then return nil end
    if overrideID ~= SWIFTMEND_ID then
        state.swOverrideID = overrideID
        cooldowns.swiftmend.overrideSpellID = overrideID
    else
        state.swOverrideID = nil
        cooldowns.swiftmend.overrideSpellID = nil
    end
    return overrideID
end

local function RecordSwiftmendSentOverride(spellID, castGUID)
    local priorOverride = state.swOverrideID
    local liveOverride = RefreshSwiftmendOverride()
    local activeOverride = (liveOverride and liveOverride ~= SWIFTMEND_ID) and liveOverride or priorOverride
    ClearSwiftmendSentOverride()
    if spellID ~= SWIFTMEND_ID and activeOverride ~= nil and spellID == activeOverride then
        state.swSentOverrideID = spellID
        if not issecretvalue(castGUID) and type(castGUID) == "string" and castGUID ~= "" then
            state.swSentCastGUID = castGUID
        end
    end
end

local function IsSwiftmendCast(spellID, castGUID)
    local priorOverride = state.swOverrideID
    local liveOverride = RefreshSwiftmendOverride()
    if spellID == SWIFTMEND_ID or spellID == DREAMSURGE_SWIFTMEND_ID then
        ClearSwiftmendSentOverride()
        return true
    end
    local matched = false
    if liveOverride and liveOverride ~= SWIFTMEND_ID and spellID == liveOverride then
        matched = true
    elseif state.swSentOverrideID ~= nil and spellID == state.swSentOverrideID then
        if state.swSentCastGUID == nil then
            matched = true
        elseif not issecretvalue(castGUID) and type(castGUID) == "string"
           and castGUID == state.swSentCastGUID then
            matched = true
        end
    elseif priorOverride ~= nil and spellID == priorOverride then
        matched = true
    end
    if matched then
        ClearSwiftmendSentOverride()
        if liveOverride == nil then
            state.swOverrideID = nil
        end
    end
    return matched
end

SeedCooldowns = function()
    RefreshSwiftmendOverride()
    NHA.CooldownTracker:SeedSet(cooldownSet)
end

-- =============================================================
-- Cast payload readers
-- =============================================================
-- A secret or empty cast field reads as nil; a guess is worse than no answer at all.
local function CastNumber(value)
    if issecretvalue(value) then return nil end
    if type(value) ~= "number" then return nil end
    return value
end

-- =============================================================
-- Diagnostics
-- =============================================================
-- Event-driven only, and silent unless /nemdiag is running. Never prints an aura payload:
-- a secret field would throw, and the trace exists to survive the combat blackout.
local function Trace(fmt, ...)
    local diag = NHA.Diag
    if not (diag and diag:IsActive()) then return end
    diag:Log("druid", fmt, ...)
end

-- =============================================================
-- Tri-state aura read
-- =============================================================
local AA           = NHA.AuraAccess
local AURA_PRESENT = AA.PRESENT
local AURA_ABSENT  = AA.ABSENT
local AURA_UNKNOWN = AA.UNKNOWN

local SOTF_FIELDS = { "auraInstanceID", "expirationTime", "timeMod" }

-- =============================================================
-- Lifebloom Cast Reminder
-- =============================================================
local function LBSecondsUntil(at)
    if at == nil then return 0 end
    local remaining = at - GetTime()
    return remaining > 0 and remaining or 0
end

local function ClearLBSent()
    state.lbSentSpell  = nil
    state.lbSentGUID   = nil
    state.lbSentTarget = nil
end

local function ResetLBReminder()
    state.lbExpiry            = nil
    state.lbReminderDeadline  = nil
    state.lbReminderAnnounced = false
    state.castlbAnnounced     = false
    state.lbTarget            = nil
    state.lbLastCarry         = 0
    state.lbOvergrowthArmed   = false
    state.lbActive            = false
    state.castlbActive        = false
    state.castlbWasActive     = false
    ClearLBSent()
end

local function ScheduleLBWake(key, at)
    local delay = LBSecondsUntil(at)
    if delay <= 0 then return end
    NHA.DeferForModule(DruidResto, key, delay, function()
        NHA.ScheduleEvaluate()
    end)
end

local function ScheduleLBReminder()
    ScheduleLBWake("lb-reminder", state.lbReminderDeadline)
    ScheduleLBWake("lb-expiry", state.lbExpiry)
end

-- A secret or empty target name is unknown, never a match.
local function RecordLBSent(spellID, castGUID, target)
    ClearLBSent()
    if issecretvalue(castGUID) or type(castGUID) ~= "string" then return end
    state.lbSentSpell = spellID
    state.lbSentGUID  = castGUID
    if not issecretvalue(target) and type(target) == "string" and target ~= "" then
        state.lbSentTarget = target
    end
end

local function TakeLBSentTarget(spellID, castGUID)
    local target
    if state.lbSentSpell == spellID and not issecretvalue(castGUID)
       and type(castGUID) == "string" and castGUID == state.lbSentGUID then
        target = state.lbSentTarget
    end
    ClearLBSent()
    return target
end

-- Carry-over needs proof the recast landed on the same player. Without it the cast counts
-- as a fresh application, so a wrong guess makes Expiring early rather than late.
local function RecordLBCast(target)
    local now = GetTime()
    local carry = 0
    if target ~= nil and target == state.lbTarget then
        carry = LBSecondsUntil(state.lbExpiry)
        if carry > LB_PANDEMIC_WINDOW then carry = LB_PANDEMIC_WINDOW end
    end
    state.lbTarget            = target
    state.lbLastCarry         = carry
    state.lbExpiry            = now + LB_DURATION + carry
    state.lbReminderDeadline  = state.lbExpiry - LB_PANDEMIC_WINDOW
    state.lbReminderAnnounced = false
    state.castlbAnnounced     = false
    state.lbCastEpoch         = state.lbCastEpoch + 1
    state.lbActive            = false
    state.castlbActive        = false
    state.castlbWasActive     = false
    ScheduleLBReminder()
    NHA.ScheduleEvaluate()
end

-- Overgrowth applies Lifebloom through a Nature's Swiftness Regrowth with no Lifebloom
-- cast. Unless that Regrowth provably hit the current holder, the holder is unknown.
local function RecordOvergrowthRegrowth(target)
    if target == nil or target ~= state.lbTarget then state.lbTarget = nil end
end

-- =============================================================
-- Lifebloom out-of-combat reconciliation
-- =============================================================
-- Auras are readable only out of combat. A read corrects the cast clock; UNKNOWN keeps it.
local LB_AURA_FIELDS     = { "expirationTime", "sourceUnit" }
local LB_SEED_TOLERANCE  = 0.5

local function SeedLBFromAura(expiry, target)
    if state.lbExpiry ~= nil and math.abs(state.lbExpiry - expiry) < LB_SEED_TOLERANCE then
        if state.lbTarget == nil then state.lbTarget = target end
        return
    end
    state.lbTarget            = target
    state.lbLastCarry         = 0
    state.lbExpiry            = expiry
    state.lbReminderDeadline  = expiry - LB_PANDEMIC_WINDOW
    state.lbReminderAnnounced = false
    state.castlbAnnounced     = false
    state.lbCastEpoch         = state.lbCastEpoch + 1
    state.lbActive            = false
    state.castlbActive        = false
    state.castlbWasActive     = false
    ScheduleLBReminder()
    NHA.ScheduleEvaluate()
end

-- A proven absence ends an unexpired predicted clock. An expired one is already the same phase.
local function ClearLBFromAbsence()
    if state.lbExpiry == nil or LBSecondsUntil(state.lbExpiry) <= 0 then return end
    state.lbExpiry           = nil
    state.lbReminderDeadline = nil
    state.lbTarget           = nil
    state.lbLastCarry        = 0
    state.lbActive           = false
    NHA.ScheduleEvaluate()
end

-- Ownership must come from sourceUnit, never isFromPlayerOrPlayerPet.
local function OwnLifebloomOn(unit)
    local exists = AA.UnitPresence(unit)
    if exists == nil then return AURA_UNKNOWN end
    if exists == false then return AURA_ABSENT end
    local result, data = AA.GetAuraBySpellID(unit, LIFEBLOOM_ID, LB_AURA_FIELDS, "HELPFUL|PLAYER")
    if result == AURA_ABSENT then return AURA_ABSENT end
    if result ~= AURA_PRESENT or type(data) ~= "table" then return AURA_UNKNOWN end
    if AA.IsOwnSource(data.sourceUnit) then
        return AURA_PRESENT, data
    end
    return AURA_UNKNOWN
end

-- Matches the UNIT_SPELLCAST_SENT target form; a mismatch only drops carry-over.
local function LBHolderName(unit)
    local ok, name, realm = pcall(UnitName, unit)
    if not ok or issecretvalue(name) or issecretvalue(realm) then return nil end
    if type(name) ~= "string" or name == "" then return nil end
    if type(realm) == "string" and realm ~= "" then return name .. "-" .. realm end
    return name
end

local function ReconcileLifebloomAura()
    if NHA.SafeInCombat() ~= false then return end
    local units = NHA:GetGroupUnits()
    if not units then return end
    local now = GetTime()
    local seen, sawUnknown = {}, false
    local bestExpiry, bestUnit
    for _, unit in ipairs(units) do
        local guid = AA.SafeUnitGUID(unit)
        if guid == nil or not seen[guid] then
            if guid then seen[guid] = true end
            local result, data = OwnLifebloomOn(unit)
            if result == AURA_PRESENT then
                local expiry = SafeNum(data.expirationTime, nil)
                if expiry ~= nil and expiry > now then
                    if bestExpiry == nil or expiry > bestExpiry then
                        bestExpiry, bestUnit = expiry, unit
                    end
                else
                    sawUnknown = true
                end
            elseif result ~= AURA_ABSENT then
                sawUnknown = true
            end
        end
    end
    if bestExpiry ~= nil then
        SeedLBFromAura(bestExpiry, LBHolderName(bestUnit))
    elseif not sawUnknown then
        ClearLBFromAbsence()
    end
end

-- Talent-gated on 12.1.5 (node 82049). nil is UNKNOWN: neither fire nor clear.
local function RefreshLifebloomKnown()
    state.lbKnown = NHA.IsKnownSpell(LIFEBLOOM_ID)
end

-- =============================================================
-- SOTF Detection
-- =============================================================
-- Self-only buff: ownership needs no proof, so no source fields are requested.
local function CheckSOTF()
    if NHA.SafeInCombat() ~= false then return AURA_UNKNOWN, nil end
    return AA.GetAuraBySpellID("player", SPELL_SOTF, SOTF_FIELDS)
end

-- =============================================================
-- SOTF Buff Cache
-- =============================================================
local function ScheduleSOTFExpiry()
    local expiry = state.sotfExpire
    if expiry <= GetTime() then return end
    NHA.DeferForModule(DruidResto, "sotf-expiry", expiry - GetTime(), function()
        if state.sotfExpire ~= expiry then return end
        NHA.ScheduleEvaluate()
    end)
end

local function UpdateSOTFForPlayer()
    local sotfState, aura = CheckSOTF()
    if sotfState == AURA_PRESENT then
        state.sotfExpire = SafeNum(aura.expirationTime, 0)
        state.sotfTimeMod = SafeNum(aura.timeMod, 1)
        if state.sotfTimeMod <= 0 then state.sotfTimeMod = 1 end
        state.sotfInstID = aura.auraInstanceID
        state.sotfActive = state.sotfExpire > GetTime()
        state.sotfProcPending = false
        ScheduleSOTFExpiry()
    elseif sotfState == AURA_ABSENT then
        state.sotfActive = false
        state.sotfProcPending = false
        state.sotfExpire = 0
        state.sotfTimeMod = 1
        state.sotfInstID = nil
    end
    -- UNKNOWN retains bounded prior evidence. Evaluate always enforces its expiry.
end

-- =============================================================
-- Module Table
-- =============================================================
DruidResto = {
    class     = "DRUID",
    specIndex = 4,
    specID    = 105,
    specName  = "Restoration",
    alerts    = ALERTS,
    defaults  = DEFAULTS,
    state     = state,

    extraEvents = {
        "UNIT_AURA",
        "UNIT_SPELLCAST_SENT",
        "UNIT_SPELLCAST_SUCCEEDED",
        "SPELL_UPDATE_COOLDOWN",
        "SPELL_UPDATE_CHARGES",
        "SPELL_UPDATE_USABLE",
        "SPELLS_CHANGED",
    },
    -- Only the player's own auras and casts wake the spec.
    unitEvents = {
        UNIT_AURA = "player",
        UNIT_SPELLCAST_SENT = "player",
        UNIT_SPELLCAST_SUCCEEDED = "player",
    },
}

-- A solo Evaluate clears gameplay state on every pass; the talent re-probe is not gameplay.
local KEEP_ON_CLEAR = { talents = true }
local KEEP_ON_PRESERVE = { talents = true, ["lb-reminder"] = true, ["lb-expiry"] = true }

-- =============================================================
-- ClearAllState
-- =============================================================
function DruidResto:ClearAllState()
    local preserveReminder = NHA.CooldownTracker.preserveTrackers
        or (NHA.activeModule == self and NHA.db and NHA.db.enabled)
    NHA.CancelModuleWork(self, preserveReminder and KEEP_ON_PRESERVE or KEEP_ON_CLEAR)
    state.lbOvergrowthArmed  = false
    state.sotfActive         = false
    state.sotfWasActive      = false
    state.sotfProcPending    = false
    state.sotfExpire         = 0
    state.sotfTimeMod        = 1
    state.sotfInstID         = nil
    state.wgActive          = false
    state.wgWasReady        = false
    state.wgOnRealCD        = false
    state.swiftmendActive   = false
    state.swWasReady        = false
    state.swLastCastAt      = 0
    state.dnsActive         = false
    state.dnsWasActive      = false
    state.effloActive       = false
    state.effloWasActive    = false
    state.effloExpire       = 0
    state.castlbActive      = false
    state.lbActive          = false
    if preserveReminder then
        -- Death and group visibility gates do not change the age of our last cast.
        ClearSwiftmendSentOverride()
        local work = self._deferredWork
        local hasReminder = (work and work["lb-reminder"] ~= nil)
            or LBSecondsUntil(state.lbReminderDeadline) <= 0
        local hasExpiry = (work and work["lb-expiry"] ~= nil)
            or LBSecondsUntil(state.lbExpiry) <= 0
        if not (hasReminder and hasExpiry) then
            ScheduleLBReminder()
        end
    else
        ClearSwiftmendOverride()
        ResetLBReminder()
    end
    NHA.CooldownTracker:ResetSet(cooldownSet)
end

-- =============================================================
-- Evaluate
-- =============================================================
function DruidResto:Evaluate(db)
    NHA.Perf.Begin(state)

    local knownCast = state.lbExpiry ~= nil
    local expired = not knownCast or LBSecondsUntil(state.lbExpiry) <= 0
    local castLbFire = false
    if db.castlbEnabled and expired then
        if state.lbKnown == nil then
            castLbFire = nil
        else
            castLbFire = state.lbKnown == true
        end
    end
    -- With Cast disabled, Expiring keeps the slot past the predicted expiry.
    local lbFire = db.lbEnabled and state.lbKnown == true and knownCast and not castLbFire
        and LBSecondsUntil(state.lbReminderDeadline) <= 0 or false
    state.castlbEvidence = castLbFire
    state.castlbActive = castLbFire == true
    state.lbEvidence = lbFire
    state.lbActive = lbFire
    NHA.Perf.Mark(state, "LB")

    if state.sotfExpire <= GetTime() then
        state.sotfProcPending = false
        state.sotfActive = false
        state.sotfInstID = nil
        state.sotfExpire = 0
    end
    local sotfActive = false
    if db.sotfEnabled then
        if state.hasSOTFTalent == nil then
            sotfActive = nil
        elseif state.hasSOTFTalent == true then
            sotfActive = state.sotfExpire > GetTime()
                and (state.sotfInstID ~= nil or state.sotfProcPending)
        end
    end
    state.sotfEvidence = sotfActive
    state.sotfActive = sotfActive == true
    NHA.Perf.Mark(state, "SOTF")

    local wgReady = false
    if db.wgEnabled then wgReady = NHA.CooldownTracker:IsReady(cooldowns.wg) end
    state.wgEvidence = wgReady
    state.wgActive = wgReady == true
    NHA.Perf.Mark(state, "WG")

    local swReady = false
    if db.swiftmendEnabled then swReady = SwiftmendIsReady() end
    state.swiftmendEvidence = swReady
    state.swiftmendActive = swReady == true
    NHA.Perf.Mark(state, "SM")

    local dnsReady = false
    if db.dnsEnabled then
        if state.hasNSTalent == nil then
            dnsReady = nil
        elseif state.hasNSTalent == true then
            dnsReady = NHA.CooldownTracker:IsReady(cooldowns.dns)
        end
    end
    NHA.AlertHelpers.UpdateReady(state, "dns", dnsReady)

    local effloReady = false
    if db.effloEnabled then
        if state.hasEffloTalent == nil then
            effloReady = nil
        elseif state.hasEffloTalent == true then
            effloReady = (state.effloExpire == 0 or GetTime() >= state.effloExpire)
        end
    end
    NHA.AlertHelpers.UpdateReady(state, "efflo", effloReady)

    -- PlayAlertSound order: highest priority first.
    if state.lbActive and not state.lbReminderAnnounced then
        NHA:PlayAlertSound("lb")
    end
    if state.castlbActive and not state.castlbAnnounced then
        NHA:PlayAlertSound("castlb")
    end
    if swReady and not state.swWasReady then
        NHA:PlayAlertSound("swiftmend")
    end
    if sotfActive and not state.sotfWasActive   then NHA:PlayAlertSound("sotf")      end
    if wgReady and not state.wgWasReady
       and state.wgOnRealCD and state.wgInitialized then
        NHA:PlayAlertSound("wg"); state.wgOnRealCD = false
    end
    if wgReady == false then state.wgInitialized = true end
    NHA.Perf.Mark(state, "ENDSND")

    -- Suite-wide rule (see [[nha-combat-gate-rule]]): preserve all latches
    -- across combat boundaries so the next combat's first eval can fire on
    -- actual rising edges instead of resetting to false and re-tripping.
    if sotfActive ~= nil then state.sotfWasActive = sotfActive end
    if wgReady ~= nil then state.wgWasReady = wgReady end
    if swReady ~= nil then state.swWasReady = swReady end
    if castLbFire ~= nil then state.castlbWasActive = castLbFire end
    NHA.Perf.Mark(state, "ENDST")
end

-- =============================================================
-- OnActivate
-- =============================================================
function DruidResto:OnActivate(db)
    ClearSwiftmendOverride()
    ResetLBReminder()
    NHA:ResolveAlertSpellNames(ALERTS, C_Spell, issecretvalue)
    RefreshDruidTalents()
    RefreshLifebloomKnown()
    NHA.CooldownTracker:ActivateSet(cooldownSet)
    SeedCooldowns()
    ReconcileLifebloomAura()
end

-- =============================================================
-- OnDeactivate
-- =============================================================
function DruidResto:OnDeactivate(db)
    NHA.CancelModuleWork(self)
    ClearSwiftmendOverride()
    ResetLBReminder()
    NHA.CooldownTracker:DeactivateSet(cooldownSet)
end

-- =============================================================
-- OnRestrictionPhase
-- =============================================================
-- Aura restrictions gate reconciliation reads; they never move the Lifebloom clock themselves.
function DruidResto:OnRestrictionPhase(phase)
    if phase == "ACTIVATING" then
        state.sotfProcPending = false
        state.sotfActive      = false
        state.sotfWasActive   = false
        state.sotfExpire      = 0
        state.sotfTimeMod     = 1
        state.sotfInstID      = nil
        NHA.ScheduleEvaluate()
    elseif phase == "DEACTIVATED" then
        UpdateSOTFForPlayer()
        ReconcileLifebloomAura()
        NHA.ScheduleEvaluate()
    end
end

-- One successful playback per phase per cast, even when a core visibility gate changes.
function DruidResto:CanPlayAlertSound(key)
    if key == "lb" then return not state.lbReminderAnnounced end
    if key == "castlb" then return not state.castlbAnnounced end
    return true
end

function DruidResto:OnAlertSoundPlayed(key)
    if key == "lb" then state.lbReminderAnnounced = true end
    if key == "castlb" then state.castlbAnnounced = true end
end

-- A cast while hidden still starts a new episode if its deadline passes before reentry.
function DruidResto:GetAlertSoundEpoch(key)
    if key == "castlb" or key == "lb" then return state.lbCastEpoch end
end

-- =============================================================
-- OnEvent
-- =============================================================
function DruidResto:OnEvent(db, event, ...)
    if event == "UNIT_AURA" then
        local unit = ...
        if issecretvalue(unit) or type(unit) ~= "string" or unit ~= "player" then
            return true, true
        end
        if NHA.SafeInCombat() ~= false then return true, true end
        UpdateSOTFForPlayer()
        NHA.ScheduleEvaluate()
        return true
    end

    if event == "SPELL_UPDATE_USABLE" then
        RefreshSwiftmendOverride()
        return true, true
    end

    if event == "SPELL_UPDATE_COOLDOWN"
    or event == "SPELL_UPDATE_CHARGES"
    or event == "SPELLS_CHANGED" then
        if event == "SPELLS_CHANGED" then
            RefreshLifebloomKnown()
            -- A cancelled or early talent re-probe must not leave any Druid talent flag unknown.
            if state.hasSOTFTalent == nil or state.hasOvergrowthTalent == nil
                or state.hasNSTalent == nil or state.hasEffloTalent == nil then
                RefreshDruidTalents()
                if state.hasSOTFTalent then UpdateSOTFForPlayer() end
            end
        end
        SeedCooldowns()
        NHA.ScheduleEvaluate()
        return true
    end

    if event == "UNIT_SPELLCAST_SENT" then
        local unit, target, castGUID, spellID = ...
        if not issecretvalue(unit) and type(unit) == "string" and unit == "player" then
            if not issecretvalue(spellID) and type(spellID) == "number" then
                RecordSwiftmendSentOverride(spellID, castGUID)
                if spellID == LIFEBLOOM_ID or spellID == REGROWTH_ID then
                    RecordLBSent(spellID, castGUID, target)
                end
            else
                RefreshSwiftmendOverride()
                ClearSwiftmendSentOverride()
            end
        end
        return true, true
    end

    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        local unit, castGUID, spellID = ...
        if not issecretvalue(unit) and type(unit) == "string" and unit ~= "player" then
            return true, true
        end
        if not issecretvalue(unit) and type(unit) == "string" and unit == "player"
           and not issecretvalue(spellID) and type(spellID) == "number" then
            if spellID == NATURES_SWIFTNESS_ID then
                NHA.CooldownTracker:Arm(cooldowns.dns)
                if state.hasOvergrowthTalent ~= false then
                    state.lbOvergrowthArmed = true
                end
                NHA.ScheduleEvaluate()
            elseif spellID == REGROWTH_ID and state.lbOvergrowthArmed then
                state.lbOvergrowthArmed = false
                if state.hasOvergrowthTalent == true then
                    RecordLBCast(TakeLBSentTarget(spellID, castGUID))
                elseif state.hasOvergrowthTalent == nil then
                    RecordOvergrowthRegrowth(TakeLBSentTarget(spellID, castGUID))
                end
            elseif (spellID == REBIRTH_ID or spellID == ENTANGLING_ROOTS_ID) and state.lbOvergrowthArmed then
                state.lbOvergrowthArmed = false
            end
            if spellID == EFFLORESCENCE_ID then
                state.effloExpire = GetTime() + EFFLORESCENCE_DURATION
                NHA.DeferForModule(self, "efflo-expiry", EFFLORESCENCE_DURATION + 0.05, function()
                    NHA.ScheduleEvaluate()
                end)
                NHA.ScheduleEvaluate()
            end
            if spellID == WILD_GROWTH_ID then
                state.wgActive   = false
                state.wgWasReady = false
                state.wgOnRealCD = true
                local cdDur = GetWGDuration()
                NHA.CooldownTracker:Arm(cooldowns.wg)
                if state.wgLogEnabled then
                    local now   = GetTime()
                    local prev  = state.wgLogLastCastAt or 0
                    if prev > 0 then
                        local gap       = now - prev
                        local predicted = state.wgLogLastPredicted or cdDur
                        local delta     = gap - predicted
                        NHA.Msg(string_format(
                            "|cffffd700WG cast gap:|r %.3fs (predicted %.2fs, off by %+0.3fs)",
                            gap, predicted, delta))
                    end
                    state.wgLogLastCastAt    = now
                    state.wgLogLastPredicted = cdDur
                end
                NHA.ScheduleEvaluate()
            end
            if spellID == LIFEBLOOM_ID then
                RecordLBCast(TakeLBSentTarget(spellID, castGUID))
            end
            if IsSwiftmendCast(spellID, castGUID) then
                if state.hasSOTFTalent == true then
                    state.sotfProcPending = true
                    state.sotfExpire  = GetTime() + SOTF_BUFF_DURATION
                    state.sotfTimeMod = 1
                    ScheduleSOTFExpiry()
                    Trace("sotf arm until=%.1f", state.sotfExpire)
                else
                    state.sotfProcPending = false
                    state.sotfActive      = false
                    state.sotfExpire      = 0
                end
                local now = GetTime()
                local cdDur = GetSwiftmendCooldownDuration()
                if state.swLogEnabled then
                    local prev = state.swLogLastCastAt or 0
                    if prev > 0 then
                        local gap   = now - prev
                        local delta = gap - (state.swLogLastPredicted or cdDur)
                        NHA.Msg(string_format(
                            "|cffffd700SM cast gap:|r %.3fs  (predicted %.2fs, real off by %+0.3fs)",
                            gap, state.swLogLastPredicted or cdDur, delta))
                    end
                    state.swLogLastCastAt    = now
                    state.swLogLastPredicted = cdDur
                end
                state.swLastCastAt = now
                NHA.CooldownTracker:Arm(cooldowns.swiftmend)
                NHA.ScheduleEvaluate()
            elseif SOTF_CONSUMER_IDS[spellID] then
                local wasSOTFActive = (state.sotfInstID ~= nil) or state.sotfProcPending
                state.sotfProcPending = false
                state.sotfActive      = false
                state.sotfExpire      = 0
                state.sotfWasActive   = false
                if wasSOTFActive then
                    -- The raw ID never reaches string.format: a secret one would throw there.
                    Trace("sotf consume spell=%d armed=true", CastNumber(spellID) or 0)
                end
                NHA.ScheduleEvaluate()
            end
        end
        return true
    end

    if event == "PLAYER_TALENT_UPDATE"
    or event == "PLAYER_SPECIALIZATION_CHANGED"
    or event == "TRAIT_CONFIG_UPDATED" then
        ClearSwiftmendSentOverride()
        state.hasSOTFTalent          = nil
        state.hasOvergrowthTalent    = nil
        state.hasNSTalent            = nil
        state.hasEffloTalent         = nil
        state.sotfProcPending        = false
        state.sotfActive             = false
        state.sotfExpire             = 0
        state.sotfTimeMod            = 1
        state.sotfInstID             = nil
        SeedCooldowns()
        NHA.DeferForModule(self, "talents", TALENT_REPROBE_DELAY, function()
            RefreshDruidTalents()
            if state.hasSOTFTalent then UpdateSOTFForPlayer() end
            RefreshLifebloomKnown()
            SeedCooldowns()
            NHA.ScheduleEvaluate()
        end)
        return false
    end

    if event == "PLAYER_ENTERING_WORLD" then
        ClearSwiftmendSentOverride()
        state.sotfProcPending        = false
        RefreshDruidTalents()
        RefreshLifebloomKnown()
        UpdateSOTFForPlayer()
        SeedCooldowns()
        return false
    end

    if event == "PLAYER_REGEN_ENABLED" then
        SeedCooldowns()
        ReconcileLifebloomAura()
        NHA.ScheduleEvaluate()
        return false
    end

    return false
end

-- =============================================================
-- Slash Commands
-- =============================================================
DruidResto.slashCommands = {

    ["lb"] = function(self, db)
        if state.lbExpiry == nil then
            NHA.Msg("Lifebloom: no cast recorded this session.")
            return
        end
        NHA.Msg(string_format(
            "Lifebloom: warning in %.1fs, predicted expiry in %.1fs, last carry-over %.1fs, target readable=%s",
            LBSecondsUntil(state.lbReminderDeadline), LBSecondsUntil(state.lbExpiry),
            state.lbLastCarry, tostring(state.lbTarget ~= nil)))
    end,

    ["sotf"] = function(self, db)
        NHA.Msg("|cffffd700SOTF State:|r")
        NHA.Msg("  sotfActive="      .. tostring(state.sotfActive))
        NHA.Msg("  sotfProcPending=" .. tostring(state.sotfProcPending))
        NHA.Msg("  sotfExpire="      .. string_format("%.2f", state.sotfExpire))
        NHA.Msg("  CheckSOTF()=" .. tostring(CheckSOTF()))
    end,

    -- /nha wg
    ["wg"] = function(self, db)
        NHA.Msg("|cffffd700WG State:|r")
        NHA.Msg("  wgActive="    .. tostring(state.wgActive))
        NHA.Msg("  wgOnRealCD="  .. tostring(state.wgOnRealCD))
        NHA.Msg("  GetWGDuration()=" .. tostring(GetWGDuration()))
    end,

    ["smlog"] = function(self, db)
        state.swLogEnabled = not state.swLogEnabled
        if state.swLogEnabled then
            state.swLogLastCastAt    = 0
            state.swLogLastPredicted = 0
            NHA.Msg("|cff00ff00SM cast-gap logging: ON|r — cast SM twice on-ready to measure real CD vs predicted. /nha smlog to stop.")
        else
            NHA.Msg("|cffffd700SM cast-gap logging: OFF|r")
        end
    end,

    ["wglog"] = function(self, db)
        state.wgLogEnabled = not state.wgLogEnabled
        if state.wgLogEnabled then
            state.wgLogLastCastAt    = 0
            state.wgLogLastPredicted = 0
            NHA.Msg("|cff00ff00WG cast-gap logging: ON|r — cast WG twice on-ready to measure real CD vs predicted. /nha wglog to stop.")
        else
            NHA.Msg("|cffffd700WG cast-gap logging: OFF|r")
        end
    end,

    ["sm"] = function(self, db)
        local tracker = cooldowns.swiftmend
        NHA.Msg(string_format("Swiftmend: active=%s current=%s max=%s duration=%s readyAt=%s",
            tostring(state.swiftmendActive), tostring(tracker.currentCharges),
            tostring(tracker.maxCharges), tostring(tracker.duration), tostring(tracker.readyAt)))
    end,

    ["wgdebug"] = function(self, db)
        local tracker = cooldowns.wg
        NHA.Msg(string_format("Wild Growth: active=%s duration=%s readyAt=%s",
            tostring(state.wgActive), tostring(tracker.duration), tostring(tracker.readyAt)))
    end,

    ["debug"] = function(self, db)
        NHA.Msg("|cffffd700Restoration Druid Debug:|r")
        NHA.Msg(string_format("  talents: sotf=%s overgrowth=%s ns=%s efflo=%s",
            tostring(state.hasSOTFTalent), tostring(state.hasOvergrowthTalent),
            tostring(state.hasNSTalent), tostring(state.hasEffloTalent)))
        NHA.Msg(string_format("  dns: active=%s known=%s readyAt=%s",
            tostring(state.dnsActive), tostring(cooldowns.dns.known), tostring(cooldowns.dns.readyAt)))
        NHA.Msg(string_format("  efflo: active=%s expireIn=%.1f",
            tostring(state.effloActive), state.effloExpire > 0 and math.max(0, state.effloExpire - GetTime()) or 0))
        NHA.Msg(string_format("  lb: active=%s castlb=%s expiry=%s",
            tostring(state.lbActive), tostring(state.castlbActive), tostring(state.lbExpiry)))
    end,


}

-- =============================================================
-- Register with core
-- =============================================================
NHA.Perf.Attach(DruidResto, { "LB", "SOTF", "WG", "SM", "ENDSND", "ENDST" })
NHA:RegisterSpec("DRUID_RESTO", DruidResto)
