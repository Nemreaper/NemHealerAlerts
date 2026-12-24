local NHA = _G.NemHealerAlerts
if not NHA then return end

local ipairs              = ipairs
local string_format       = string.format
local GetTime              = GetTime
local C_Spell              = C_Spell
local GetHaste             = GetHaste
local issecretvalue        = NHA.issecretvalue

-- =============================================================
-- Spell / Aura IDs
-- =============================================================
local BEACON_OF_LIGHT_ID   = 53563
local BEACON_OF_FAITH_ID   = 156910
local BEACON_OF_VIRTUE_ID  = 200025
local BEACON_OF_SAVIOR_ID  = 1244893
local ETERNAL_FLAME_ID     = 156322
local HOLY_SHOCK_ID        = 20473
local JUDGMENT_ID            = 275773
local JUDGMENT_AW_OVERRIDE_ID = 1241413 -- SpellID; Avenging Wrath Judgment override
local HAMMER_OF_WRATH_ID     = 24275    -- SpellID; Hammer of Wrath override during Avenging Wrath
local HOLY_PRISM_ID        = 114165
local DIVINE_TOLL_ID       = 375576
local SACRED_WEAPON_ID     = 432472   -- Holy Armaments — "Becomes Holy Bulwark after use"
local HOLY_BULWARK_ID      = 432459   -- SpellID, Holy Bulwark; ability granted by the Holy Armaments talent
local HOLY_ARMAMENTS_NODE_ID = 110257 -- NodeID
local BEACON_CHOICE_NODE_ID = 81554
local BEACON_OF_VIRTUE_ENTRY_ID = 102532
local BEACON_OF_FAITH_ENTRY_ID = 102533
local PRISM_TOLL_CHOICE_NODE_ID = 81496
local HOLY_PRISM_ENTRY_ID = 133480
local DIVINE_TOLL_ENTRY_ID = 102465
local LIGHTSMITH_HERO_SPEC_ID = 49

local HOLY_POWER_TYPE = (Enum and Enum.PowerType and Enum.PowerType.HolyPower) or 9

-- Base cooldowns used only as cast-driven suppression predictions (Seam C).
-- Never used to gate an alert as ready — that's what would reintroduce the
-- fail-open bug.
local VIRTUE_BASE_CD        = 15.0
local HOLY_SHOCK_BASE_CD    = 6.0
local JUDGMENT_BASE_CD      = 6.0
local HOLY_PRISM_BASE_CD    = 45.0
local DIVINE_TOLL_BASE_CD   = 45.0
local HOLY_SHOCK_SETTLE_DELAY = 0.1


local state
local PaladinHoly
local AH = NHA.AlertHelpers
local Perf = NHA.Perf
local Talents = NHA.Talents
local cooldownSet, cooldowns
local SeedCooldowns

-- =============================================================
-- Seam A — issecretvalue-guarded number reads
-- =============================================================
-- The old local SafeNum used pcall only; a secret value can pass through
-- pcall arithmetic in implementation-defined ways. Check issecretvalue
-- BEFORE attempting to read as a number, matching the core AlertHelpers.
-- SafeNum (NemHealerAlerts.lua:439-445). Every number read in this file
-- routes through this.
local function _toNumber(val)
    return val + 0
end

local function SafeNum(val, fallback)
    if issecretvalue(val) then return fallback end
    if val == nil then return fallback end
    local ok, result = pcall(_toNumber, val)
    if ok then return result end
    return fallback
end

-- Cooldown duration fields are polymorphic in 12.0.x: number,
-- DurationObject, or nil. The live API ledger's verified unwrap order is
-- total duration first, then end minus start. Secret results fail closed.
local function ReadDuration(raw, fallback)
    if issecretvalue(raw) then return fallback end
    if raw == nil then return fallback end
    if type(raw) == "number" then return raw end
    if type(raw) ~= "table" and type(raw) ~= "userdata" then return fallback end

    local okTotal, total = pcall(function() return raw:GetTotalDuration() end)
    total = okTotal and SafeNum(total, nil) or nil
    if total ~= nil then return total end

    local okEnd, endTime = pcall(function() return raw:GetEndTime() end)
    local okStart, startTime = pcall(function() return raw:GetStartTime() end)
    endTime = okEnd and SafeNum(endTime, nil) or nil
    startTime = okStart and SafeNum(startTime, nil) or nil
    if endTime ~= nil and startTime ~= nil then return endTime - startTime end
    return fallback
end

-- =============================================================
-- Seam B — tri-state aura scan (PRESENT / ABSENT / UNKNOWN)
-- =============================================================
-- Missing-buff alerts need a group-wide proven ABSENT; UNKNOWN holds the prior state.
local AA           = NHA.AuraAccess
local AURA_PRESENT = AA.PRESENT
local AURA_ABSENT  = AA.ABSENT
local AURA_UNKNOWN = AA.UNKNOWN

local AURA_FIELDS       = { "expirationTime" }
local AURA_FIELDS_OWNED = { "expirationTime", "sourceUnit" }

-- Ownership must come from sourceUnit, never isFromPlayerOrPlayerPet.
local function OwnershipState(data)
    if type(data) ~= "table" then return AURA_UNKNOWN end
    return AA.IsOwnSource(data.sourceUnit) and AURA_PRESENT or AURA_UNKNOWN
end

local function FindAuraOnUnit(unit, spellId, checkSource)
    local exists = AA.UnitPresence(unit)
    if exists == nil then return AURA_UNKNOWN, nil end
    if exists == false then return AURA_ABSENT, nil end

    local result, data = AA.GetAuraBySpellID(unit, spellId,
        checkSource and AURA_FIELDS_OWNED or AURA_FIELDS,
        checkSource and "HELPFUL|PLAYER" or nil)
    if result ~= AURA_PRESENT then return result, nil end
    if not checkSource then return AURA_PRESENT, data end

    local owned = OwnershipState(data)
    if owned == AURA_PRESENT then return AURA_PRESENT, data end
    return owned, nil
end

-- Aggregates across the group: PRESENT (with holder GUID) if any unit is PRESENT;
-- else UNKNOWN if any unit is UNKNOWN; else ABSENT. Skips out-of-range/offline
-- non-holder units with readable UnitIsVisible == false and readable GUID while
-- keeping unreadable visibility/GUIDs and the last known holder fail-closed.
local function AnyMemberHasAura(spellId, alternateSpellId, holderGUID)
    local units = NHA:GetGroupUnits()
    if not units then return AURA_UNKNOWN, nil end
    local seen = {}
    local sawUnknown = false
    for _, unit in ipairs(units) do
        local guid     = AA.SafeUnitGUID(unit)
        local canDedup = guid ~= nil
        if not canDedup or not seen[guid] then
            local exists = AA.UnitPresence(unit)
            if exists == nil then
                sawUnknown = true
            elseif exists == true then
                local disposition = AA.UnitScanDisposition(unit, guid, holderGUID)
                if disposition == "scan" then
                    local aState = FindAuraOnUnit(unit, spellId, true)
                    if aState == AURA_PRESENT then
                        return AURA_PRESENT, guid
                    elseif aState == AURA_UNKNOWN then
                        sawUnknown = true
                    end
                    if alternateSpellId then
                        local alternateState = FindAuraOnUnit(unit, alternateSpellId, true)
                        if alternateState == AURA_PRESENT then
                            return AURA_PRESENT, guid
                        elseif alternateState == AURA_UNKNOWN then
                            sawUnknown = true
                        end
                    end
                elseif disposition == "unknown" then
                    sawUnknown = true
                end
            end
            if canDedup then seen[guid] = true end
        end
    end
    return (sawUnknown and AURA_UNKNOWN or AURA_ABSENT), nil
end

-- =============================================================
-- Seam D — restriction-boundary beacon snapshot
-- =============================================================
-- May drive the missing-beacon alert: AGENTS.md seed-rule exception, David 2026-08-16.
local function ApplyBeaconResult(key, result, holderGUID)
    if result == AURA_PRESENT then
        state.beaconSnapshot[key] = AURA_PRESENT
        state.beaconHolder[key] = holderGUID or AA.HOLDER_UNKNOWN
    elseif result == AURA_ABSENT then
        state.beaconSnapshot[key] = AURA_ABSENT
        state.beaconHolder[key] = nil
    end
end

local function RecordBeacon(key, spellId, alternateSpellId)
    local result, holderGUID = AnyMemberHasAura(spellId, alternateSpellId, state.beaconHolder[key])
    ApplyBeaconResult(key, result, holderGUID)
end

local function SnapshotBeacons(db)
    if not db then return end
    if db.bolEnabled and not state.virtueTalented then
        RecordBeacon("bol", BEACON_OF_LIGHT_ID)
    end
    if db.faithEnabled and state.faithTalented then
        RecordBeacon("faith", BEACON_OF_FAITH_ID)
    end
end

-- Out-of-combat reconciliation keeps the snapshot current under combatOnly so an
-- ACTIVATING dispatch after combat flag flip preserves the last known presence.
local function ReconcileBeacons(db)
    if not AA.AllRestrictionsInactive() then return end
    SnapshotBeacons(db or NHA.db)
end

-- Live reads update the snapshot rather than wiping it so combat entry never loses truth.
local function BeaconPresence(key, spellId, alternateSpellId)
    if not AA.AllRestrictionsInactive() then
        return state.beaconSnapshot[key] or AURA_UNKNOWN
    end
    local live, holderGUID = AnyMemberHasAura(spellId, alternateSpellId, state.beaconHolder[key])
    if live ~= AURA_UNKNOWN then
        ApplyBeaconResult(key, live, holderGUID)
        return live
    end
    return state.beaconSnapshot[key] or AURA_UNKNOWN
end

local function ClearBeaconSent()
    state.beaconSentGUID = nil
    state.beaconSentSpellID = nil
    state.beaconSentTarget = nil
end

local function RecordBeaconSent(spellID, castGUID, target)
    ClearBeaconSent()
    if issecretvalue(castGUID) or type(castGUID) ~= "string" then return end
    state.beaconSentGUID = castGUID
    state.beaconSentSpellID = spellID
    if not issecretvalue(target) and type(target) == "string" and target ~= "" then
        state.beaconSentTarget = target
    end
end

local function TakeBeaconSentTarget(spellID, castGUID)
    local target
    if not issecretvalue(castGUID) and type(castGUID) == "string"
        and castGUID == state.beaconSentGUID
        and spellID == state.beaconSentSpellID then
        target = state.beaconSentTarget
    end
    ClearBeaconSent()
    return target
end

-- Own cast is the only beacon evidence 12.1 leaves once combat starts.
-- Resolve the cast target GUID when readable; otherwise store AA.HOLDER_UNKNOWN so an
-- out-of-range OOC scan fails closed instead of declaring a false ABSENT.
local function RecordBeaconCast(key, target)
    state.beaconSnapshot[key] = AURA_PRESENT
    state.beaconHolder[key] = AA.ResolveGroupUnitGUIDByName(target) or AA.HOLDER_UNKNOWN
end

-- Retire PRESENT when the last known holder leaves the group; fail closed to UNKNOWN
-- when roster GUIDs are unreadable rather than asserting PRESENT or ABSENT.
local function RetireMissingBeaconHolders()
    for key, holderGUID in pairs(state.beaconHolder) do
        if holderGUID ~= nil and holderGUID ~= AA.HOLDER_UNKNOWN then
            local inGroup = AA.IsGUIDInGroup(holderGUID)
            if inGroup == false then
                state.beaconHolder[key] = nil
                if state.beaconSnapshot[key] == AURA_PRESENT then
                    state.beaconSnapshot[key] = nil
                end
            elseif inGroup == nil then
                if state.beaconSnapshot[key] == AURA_PRESENT then
                    state.beaconSnapshot[key] = nil
                end
            end
        end
    end
end

-- SPELL_UPDATE_COOLDOWN fires after the engine commits the real cooldown.
-- This path captures haste, Quickened Invocation, cross-spell CDR, and free
-- resets that a cast-time constant cannot predict. GCD-sized values are an
-- ambiguous residue and must not replace a real suppression window.

-- =============================================================
-- Talent Detection
-- =============================================================
local function CheckHolyArmamentsTalent()
    local hero = Talents.ActiveHero()
    if hero == nil then return nil, nil, nil end
    if hero ~= LIGHTSMITH_HERO_SPEC_ID then return false, hero, LIGHTSMITH_HERO_SPEC_ID end
    return Talents.Check(HOLY_ARMAMENTS_NODE_ID, nil, SACRED_WEAPON_ID), hero, LIGHTSMITH_HERO_SPEC_ID
end

local function RefreshTalentFlags()
    local function ReadTalent(field, nodeID, entryID, spellID)
        state[field] = Talents.Check(nodeID, entryID, spellID)
    end
    ReadTalent("faithTalented", BEACON_CHOICE_NODE_ID, BEACON_OF_FAITH_ENTRY_ID, BEACON_OF_FAITH_ID)
    ReadTalent("virtueTalented", BEACON_CHOICE_NODE_ID, BEACON_OF_VIRTUE_ENTRY_ID, BEACON_OF_VIRTUE_ID)
    ReadTalent("prismTalented", PRISM_TOLL_CHOICE_NODE_ID, HOLY_PRISM_ENTRY_ID, HOLY_PRISM_ID)
    ReadTalent("tollTalented", PRISM_TOLL_CHOICE_NODE_ID, DIVINE_TOLL_ENTRY_ID, DIVINE_TOLL_ID)
    state.armamentsTalented, state.activeHeroSpec, state.armamentsSubTreeID =
        CheckHolyArmamentsTalent()
    state.lightsmithActive = nil
    if state.activeHeroSpec ~= nil then
        state.lightsmithActive = state.activeHeroSpec == LIGHTSMITH_HERO_SPEC_ID
    end

end

local function ScheduleTalentRefresh(mod)
    NHA.DeferForModule(mod, "talents", 0.5, function()
        RefreshTalentFlags()
        SeedCooldowns()
        ReconcileBeacons()
        NHA.ScheduleEvaluate()
    end)
end

-- =============================================================
-- Module State
-- =============================================================
state = {
    beaconSnapshot      = {},
    beaconHolder        = {},
    beaconSentGUID      = nil,
    beaconSentSpellID   = nil,
    beaconSentTarget    = nil,
    bolActive           = false,
    bolWasActive        = false,
    faithActive         = false,
    faithWasActive      = false,
    virtueActive        = false,
    virtueWasActive     = false,
    faithTalented       = false,
    virtueTalented      = false,
    prismTalented       = false,
    tollTalented        = false,
    armamentsTalented   = false,
    lightsmithActive    = false,
    activeHeroSpec      = nil,
    armamentsSubTreeID  = nil,

    hsWasActive          = false,
    hsLastCastAt         = 0,
    -- Diagnostic-only event correlation for single-charge proc refunds.
    hsLogEnabled         = false,
    hsLogLastCastAt      = 0,
    hsLogChargeEvents    = 0,
    hsTraceEnabled       = false,
    judgmentActive       = false,
    judgmentWasActive    = false,
    judgmentLastCastAt    = 0,
    -- Diagnostic-only event correlation for cross-ability CDR investigation.
    judgmentLogEnabled    = false,
    judgmentLogLastCastAt = 0,
    judgmentLogEvents     = 0,
    hpPowerState          = { wasCapped = false },

    prismActive          = false,
    prismWasActive       = false,
    prismAudioArmed      = true,

    tollActive           = false,
    tollWasActive        = false,

    armamentsActive      = false,
    armamentsWasActive   = false,
}

local PALADIN_COOLDOWNS = {
    virtue = { spellID = BEACON_OF_VIRTUE_ID, duration = VIRTUE_BASE_CD },
    hs = { spellID = HOLY_SHOCK_ID, duration = HOLY_SHOCK_BASE_CD, mode = "charge-cap-multi" },
    judgment = { spellID = JUDGMENT_ID, overrideSpellID = JUDGMENT_AW_OVERRIDE_ID,
                 fallbackCooldownSpellID = HAMMER_OF_WRATH_ID, duration = JUDGMENT_BASE_CD },
    prism = { spellID = HOLY_PRISM_ID, duration = HOLY_PRISM_BASE_CD },
    toll = { spellID = DIVINE_TOLL_ID, duration = DIVINE_TOLL_BASE_CD },
    armaments = { spellID = SACRED_WEAPON_ID, duration = 0, mode = "charge-cap" },
}

cooldownSet = NHA.CooldownTracker:CreateSet(PALADIN_COOLDOWNS)
cooldowns = cooldownSet.trackers
state.cooldowns = cooldowns

SeedCooldowns = function()
    NHA.CooldownTracker:SeedSet(cooldownSet)
end

-- =============================================================
-- Alert Definitions
-- =============================================================
local BOL_Y        =  60
local FAITH_Y       =  30
local VIRTUE_Y      = FAITH_Y
local PRISM_TOLL_Y  =   0
local JUDGMENT_Y    = -30
local HOLY_SHOCK_Y  = -60
local HOLY_POWER_Y  = -90
local ARMAMENTS_Y   = -120

local ALERTS = {
    {
        key          = "bol",
        spellID      = BEACON_OF_LIGHT_ID,
        spellFallback = "Beacon of Light",
        textSpellFallback = "BEACON OF LIGHT",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 1.000, g = 0.420, b = 0.722 },  -- #FF6BB8
        hasTimer     = false,
        yOffset      = BOL_Y,
        defaultSound = "Paladin: Beacon of Light",
        rank         = 2,
        priority     = NHA.VOICE_PRIO_HIGH,
        pullMuteExempt = true,
    },
    {
        key          = "faith",
        spellID      = BEACON_OF_FAITH_ID,
        spellFallback = "Beacon of Faith",
        textSpellFallback = "BEACON OF FAITH",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 0.000, g = 0.800, b = 1.000 },  -- #00CCFF
        hasTimer     = false,
        yOffset      = FAITH_Y,
        defaultSound = "Paladin: Beacon of Faith",
        rank         = 3,
        priority     = NHA.VOICE_PRIO_HIGH,
        pullMuteExempt = true,
    },
    {
        key          = "virtue",
        spellID      = BEACON_OF_VIRTUE_ID,
        spellFallback = "Beacon of Virtue",
        textSpellFallback = "BEACON OF VIRTUE",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 1.000, g = 0.722, b = 0.302 },  -- #FFB84D
        hasTimer     = false,
        yOffset      = VIRTUE_Y,
        defaultSound = "Paladin: Beacon of Virtue",
        noTest       = true,
        rank         = 4,
        priority     = NHA.VOICE_PRIO_NORMAL,
    },
    {
        key          = "hs",
        spellID      = HOLY_SHOCK_ID,
        spellFallback = "Holy Shock",
        textSpellFallback = "HOLY SHOCK",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 1.000, g = 0.486, b = 0.000 },  -- #FF7C00
        hasTimer     = false,
        yOffset      = HOLY_SHOCK_Y,
        defaultSound = "Paladin: Holy Shock",
        rank         = 5,
        priority     = NHA.VOICE_PRIO_NORMAL,
    },
    {
        key          = "judgment",
        spellID      = JUDGMENT_ID,
        spellFallback = "Judgment",
        textSpellFallback = "JUDGMENT",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 1.000, g = 0.902, b = 0.000 },
        hasTimer     = false,
        yOffset      = JUDGMENT_Y,
        defaultSound = "Paladin: Judgment",
        rank         = 6,
        priority     = NHA.VOICE_PRIO_NORMAL,
    },
    {
        key          = "hp",
        label        = "Holy Power Capped",
        text         = "* SPEND HOLY POWER *",
        defaultColor = { r = 1.000, g = 0.439, b = 0.439 },  -- #FF7070
        hasTimer     = false,
        yOffset      = HOLY_POWER_Y,
        defaultSound = "Paladin: Spend Holy Power",
        rank         = 1,
        priority     = NHA.VOICE_PRIO_CRITICAL,
        pullMuteExempt = true,
    },
    {
        key          = "prism",
        spellID      = HOLY_PRISM_ID,
        spellFallback = "Holy Prism",
        textSpellFallback = "HOLY PRISM",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 0.773, g = 0.545, b = 1.000 },  -- #C58BFF
        hasTimer     = false,
        yOffset      = PRISM_TOLL_Y,
        defaultSound = "Paladin: Holy Prism",
        rank         = 7,
        priority     = NHA.VOICE_PRIO_NORMAL,
    },
    {
        key          = "toll",
        spellID      = DIVINE_TOLL_ID,
        spellFallback = "Divine Toll",
        textSpellFallback = "DIVINE TOLL",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 0.424, g = 0.627, b = 1.000 },  -- #6CA0FF
        hasTimer     = false,
        yOffset      = PRISM_TOLL_Y,
        defaultSound = "Paladin: Divine Toll",
        noTest       = true,
        rank         = 8,
        priority     = NHA.VOICE_PRIO_HIGH,
    },
    {
        key          = "armaments",
        label        = "Holy Armaments",
        text         = "* HOLY ARMAMENTS *",
        defaultColor = { r = 0.580, g = 0.639, b = 0.722 },  -- #94A3B8
        hasTimer     = false,
        yOffset      = ARMAMENTS_Y,
        defaultSound = "Paladin: Holy Armaments",
        rank         = 9,
        priority     = NHA.VOICE_PRIO_HIGH,
    },
}

-- =============================================================
-- Saved-Variable Defaults
-- =============================================================
local DEFAULTS = {
    bolEnabled         = true,
    bolSoundEnabled    = true,
    bolSoundName       = "Paladin: Beacon of Light",
    faithEnabled       = true,
    faithSoundEnabled  = true,
    faithSoundName     = "Paladin: Beacon of Faith",
    virtueEnabled      = false,
    virtueSoundEnabled = true,
    virtueSoundName    = "Paladin: Beacon of Virtue",
    hsEnabled          = true,
    hsSoundEnabled     = true,
    hsSoundName        = "Paladin: Holy Shock",
    judgmentEnabled    = true,
    judgmentSoundEnabled = true,
    judgmentSoundName  = "Paladin: Judgment",
    hpEnabled          = true,
    hpSoundEnabled     = true,
    hpSoundName        = "Paladin: Spend Holy Power",

    prismEnabled       = true,
    prismSoundEnabled  = true,
    prismSoundName     = "Paladin: Holy Prism",

    tollEnabled            = true,
    tollSoundEnabled       = true,
    tollSoundName          = "Paladin: Divine Toll",
    armamentsEnabled       = true,
    armamentsSoundEnabled  = true,
    armamentsSoundName     = "Paladin: Holy Armaments",

    alertColors = {
        bol       = { r = 1.000, g = 0.420, b = 0.722 },  -- #FF6BB8
        faith     = { r = 0.000, g = 0.800, b = 1.000 },  -- #00CCFF
        virtue    = { r = 1.000, g = 0.722, b = 0.302 },  -- #FFB84D
        hs        = { r = 1.000, g = 0.486, b = 0.000 },  -- #FF7C00
        judgment  = { r = 1.000, g = 0.902, b = 0.000 },
        hp        = { r = 1.000, g = 0.439, b = 0.439 },  -- #FF7070
        prism     = { r = 0.773, g = 0.545, b = 1.000 },  -- #C58BFF
        toll      = { r = 0.424, g = 0.627, b = 1.000 },  -- #6CA0FF
        armaments = { r = 0.580, g = 0.639, b = 0.722 },  -- #94A3B8
    },
}

-- =============================================================
-- Module Table
-- =============================================================
PaladinHoly = {
    class     = "PALADIN",
    specIndex = 1,
    specID    = 65,
    specName  = "Holy",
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
        "UNIT_SPELLCAST_SENT",
        "UNIT_SPELLCAST_SUCCEEDED",
        -- Diagnostic-only: handled under the /nha hstrace gate and never evaluated.
        "SPELL_ACTIVATION_OVERLAY_GLOW_SHOW",
        "SPELL_ACTIVATION_OVERLAY_GLOW_HIDE",
    },
    unitEvents = {
        UNIT_POWER_FREQUENT = "player",
        UNIT_MAXPOWER = "player",
        UNIT_SPELLCAST_SENT = "player",
        UNIT_SPELLCAST_SUCCEEDED = "player",
    },
}

-- Holy Power controls whether Prism is a useful recommendation, but it does not begin a
-- new audio cycle. Only a confirmed Prism cast (or a full module reset) rearms the cue.
function PaladinHoly:GetAlertSoundEpoch(alertKey)
    if alertKey == "prism" then return state.prismLastCastAt or 0 end
end

function PaladinHoly:CanPlayAlertSound(alertKey)
    if alertKey == "prism" then return state.prismAudioArmed end
    return nil
end

function PaladinHoly:OnAlertSoundPlayed(alertKey)
    if alertKey == "prism" then state.prismAudioArmed = false end
end

-- A solo Evaluate clears gameplay state on every pass; the talent re-probe is not gameplay.
local KEEP_ON_CLEAR = { talents = true }

-- =============================================================
-- ClearAllState
-- =============================================================
function PaladinHoly:ClearAllState()
    NHA.CancelModuleWork(self, KEEP_ON_CLEAR)
    if NHA.CooldownTracker.preserveTrackers then
        for key, value in pairs(state.beaconSnapshot) do
            if value ~= AURA_ABSENT then state.beaconSnapshot[key] = nil end
        end
    else
        wipe(state.beaconSnapshot)
    end
    wipe(state.beaconHolder)
    ClearBeaconSent()
    state.bolActive           = false
    state.bolWasActive        = false
    state.faithActive         = false
    state.faithWasActive      = false
    state.virtueActive        = false
    state.virtueWasActive     = false
    state.virtueLastCastAt    = nil

    state.hsActive = false
    state.hsWasActive = false
    state.hsLastCastAt = 0
    state.hsLogLastCastAt = 0
    state.hsLogChargeEvents = 0
    state.hsTraceEnabled = false
    state.judgmentActive = false
    state.judgmentWasActive = false
    state.judgmentLastCastAt = 0
    state.judgmentLogLastCastAt = 0
    state.judgmentLogEvents = 0
    state.hpActive = false
    state.hpPowerState.current = nil
    state.hpPowerState.max = nil
    state.hpPowerState.wasCapped = false

    state.prismActive         = false
    state.prismWasActive      = false
    state.prismLastCastAt     = nil
    if not NHA.CooldownTracker.preserveTrackers then
        state.prismAudioArmed = true
    end

    state.tollActive          = false
    state.tollWasActive       = false
    state.tollLastCastAt      = nil

    state.armamentsActive             = false
    state.armamentsWasActive          = false
    NHA.CooldownTracker:ResetSet(cooldownSet)

end

-- =============================================================
-- Evaluate
-- =============================================================
local function CooldownReady(db, key, available)
    if not db[key .. "Enabled"] or available == false then return false end
    if available == nil then return nil end
    return NHA.CooldownTracker:IsReady(cooldowns[key])
end

local function BeaconReady(db, key, available, spellID)
    if not db[key .. "Enabled"] or available == false then return false end
    if available == nil then return nil end
    local presence = BeaconPresence(key, spellID)
    if presence == AURA_UNKNOWN then return nil end
    return presence == AURA_ABSENT
end

local function PowerGuarded(ready)
    if ready == false then return false end
    local current = state.hpPowerState.current
    if current == nil then return nil end
    if current > 2 then return false end
    return ready
end

function PaladinHoly:Evaluate(db)
    Perf.Begin(state)
    local lightAvailable
    if state.virtueTalented ~= nil then lightAvailable = not state.virtueTalented end
    AH.UpdateReady(state, "bol", BeaconReady(db, "bol", lightAvailable, BEACON_OF_LIGHT_ID))
    AH.UpdateReady(state, "faith", BeaconReady(db, "faith", state.faithTalented, BEACON_OF_FAITH_ID))
    AH.UpdateReady(state, "virtue", CooldownReady(db, "virtue", state.virtueTalented))
    Perf.Mark(state, "BEACONS")

    local holyShockReady = false
    if db.hsEnabled then holyShockReady = NHA.CooldownTracker:IsReady(cooldowns.hs) end
    AH.UpdateReady(state, "hs", holyShockReady)
    AH.UpdateReady(state, "judgment", CooldownReady(db, "judgment", true))

    state.hpPowerState.current = nil
    state.hpPowerState.max = nil
    if db.hpEnabled then
        state.hpActive = AH.EvalPowerCap(state.hpPowerState, HOLY_POWER_TYPE, "hp") == true
    else
        -- Prism and Toll still need resource evidence when its standalone alert is off.
        local cur, max = AH.ReadSafePower(HOLY_POWER_TYPE)
        state.hpPowerState.current = cur
        state.hpPowerState.max = max
        state.hpActive = false
        state.hpPowerState.wasCapped = false
    end
    Perf.Mark(state, "CORE")

    AH.UpdateReady(state, "prism", PowerGuarded(CooldownReady(db, "prism", state.prismTalented)))
    AH.UpdateReady(state, "toll", PowerGuarded(CooldownReady(db, "toll", state.tollTalented)))
    AH.UpdateReady(state, "armaments", CooldownReady(db, "armaments", state.armamentsTalented))
    Perf.Mark(state, "COOLDOWNS")
end

-- =============================================================
-- OnActivate
-- =============================================================
function PaladinHoly:OnActivate(db)
    state.prismAudioArmed = true
    NHA:ResolveAlertSpellNames(ALERTS, C_Spell, issecretvalue)
    RefreshTalentFlags()
    NHA.CooldownTracker:ActivateSet(cooldownSet)
    SeedCooldowns()
    ReconcileBeacons(db)
end

-- =============================================================
-- OnDeactivate
-- =============================================================
function PaladinHoly:OnDeactivate(db)
    NHA.CancelModuleWork(self)
    NHA.CooldownTracker:DeactivateSet(cooldownSet)
end

-- =============================================================
-- OnRestrictionPhase
-- =============================================================
-- Must snapshot inline: a timer would land after aura enforcement starts.
function PaladinHoly:OnRestrictionPhase(phase)
    if phase == "ACTIVATING" then
        SnapshotBeacons(NHA.db)
        NHA.ScheduleEvaluate()
    elseif phase == "DEACTIVATED" then
        ReconcileBeacons()
        NHA.ScheduleEvaluate()
    end
end

-- =============================================================
-- Holy Shock trace
-- =============================================================
-- Diagnostic-only: reads nothing into state and never refreshes or evaluates.
local HS_TRACE_REREADS = { 0, 0.05, HOLY_SHOCK_SETTLE_DELAY }

local function TraceValue(val)
    if issecretvalue(val) then return "secret" end
    if val == nil then return "nil" end
    local kind = type(val)
    if kind == "number" or kind == "boolean" or kind == "string" then return tostring(val) end
    local unwrapped = ReadDuration(val, nil)
    if unwrapped ~= nil then return tostring(unwrapped) end
    return "<" .. kind .. ">"
end

-- A protected field can throw on access, so the read itself is guarded, not just its value.
local function TraceField(source, key)
    if type(source) ~= "table" and type(source) ~= "userdata" then return "n/a" end
    local ok, val = pcall(function() return source[key] end)
    if not ok then return "error" end
    return TraceValue(val)
end

local function TraceCall(fn, ...)
    if not fn then return nil end
    local ok, result = pcall(fn, ...)
    if not ok then return nil end
    return result
end

-- Each accessor is fetched and called alone, so one bad method cannot hide the others.
local function TraceMethod(obj, method)
    if type(obj) ~= "table" and type(obj) ~= "userdata" then return "n/a" end
    local okField, fn = pcall(function() return obj[method] end)
    if not okField then return "error" end
    if issecretvalue(fn) then return "secret" end
    if fn == nil then return "n/a" end
    if type(fn) ~= "function" then return "n/a" end
    local okCall, val = pcall(fn, obj)
    if not okCall then return "error" end
    return TraceValue(val)
end

-- This probe separates an absent API from a throwing or secret one; TraceCall cannot.
local function TraceChargeDuration()
    if not C_Spell or not C_Spell.GetSpellChargeDuration then return "absent", nil end
    local ok, result = pcall(C_Spell.GetSpellChargeDuration, HOLY_SHOCK_ID)
    if not ok then return "error", nil end
    if issecretvalue(result) then return "secret", nil end
    if result == nil then return "nil", nil end
    return "obj", result
end

local function HSTrace(phase)
    if not state.hsTraceEnabled then return end
    local diag = _G.NemDiagnostics
    if not diag or not diag:IsActive() then return end

    local charges = TraceCall(C_Spell and C_Spell.GetSpellCharges, HOLY_SHOCK_ID)
    local cd      = TraceCall(C_Spell and C_Spell.GetSpellCooldown, HOLY_SHOCK_ID)
    local chargeDurState, chargeDur = TraceChargeDuration()
    local tracker = cooldowns and cooldowns.hs

    local readyIn = "nil"
    if tracker and type(tracker.readyAt) == "number" then
        local remaining = tracker.readyAt - GetTime()
        if remaining < 0 then remaining = 0 end
        readyIn = string_format("%.3f", remaining)
    end

    diag:Log("hstrace",
        "%.3f %s | chg=%s/%s st=%s dur=%s mod=%s act=%s"
        .. " | cd st=%s dur=%s mod=%s act=%s"
        .. " | chgdur=%s tot=%s st=%s end=%s | haste=%s"
        .. " | trk=%s/%s dur=%s readyIn=%s | hsActive=%s",
        GetTime(), tostring(phase),
        TraceField(charges, "currentCharges"), TraceField(charges, "maxCharges"),
        TraceField(charges, "cooldownStartTime"), TraceField(charges, "cooldownDuration"),
        TraceField(charges, "chargeModRate"), TraceField(charges, "isActive"),
        TraceField(cd, "startTime"), TraceField(cd, "duration"),
        TraceField(cd, "modRate"), TraceField(cd, "isActive"),
        chargeDurState,
        TraceMethod(chargeDur, "GetTotalDuration"),
        TraceMethod(chargeDur, "GetStartTime"),
        TraceMethod(chargeDur, "GetEndTime"),
        TraceValue(TraceCall(GetHaste)),
        TraceValue(tracker and tracker.currentCharges),
        TraceValue(tracker and tracker.maxCharges),
        TraceValue(tracker and tracker.duration), readyIn,
        TraceValue(state.hsActive))
end

-- Every payload field is optional, so each is formatted rather than read into state.
local function HSTraceCooldownPayload(...)
    if not state.hsTraceEnabled then return end
    local diag = _G.NemDiagnostics
    if not diag or not diag:IsActive() then return end

    local spellID, baseSpellID, category, startRecoveryCategory, itemID = ...
    diag:Log("hstrace",
        "%.3f cooldown-payload | spellID=%s baseSpellID=%s category=%s"
        .. " startRecoveryCategory=%s itemID=%s",
        GetTime(),
        TraceValue(spellID), TraceValue(baseSpellID), TraceValue(category),
        TraceValue(startRecoveryCategory), TraceValue(itemID))
end

-- A refunded charge may glow under an override ID, so no payload is filtered out.
local function HSTraceGlow(phase, ...)
    if not state.hsTraceEnabled then return end
    local diag = _G.NemDiagnostics
    if not diag or not diag:IsActive() then return end

    local spellID = ...
    diag:Log("hstrace", "%.3f %s | spellID=%s", GetTime(), phase, TraceValue(spellID))
    HSTrace(phase)
end

-- One-shot rereads only, so a committed value that lands after the event is still captured.
local function ScheduleHSTraceRereads(tag)
    if not state.hsTraceEnabled then return end
    for _, delay in ipairs(HS_TRACE_REREADS) do
        NHA.DeferForModule(PaladinHoly, "trace-" .. tostring(tag) .. tostring(delay), delay, function()
            HSTrace(string_format("%s+%.2f", tostring(tag), delay))
        end)
    end
end

local ROSTER_UNITS = { player = true }
for i = 1, 4 do ROSTER_UNITS["party" .. i] = true end
for i = 1, 40 do ROSTER_UNITS["raid" .. i] = true end

local function DeferredBeaconRefresh()
    ReconcileBeacons()
    NHA.ScheduleEvaluate()
end

-- =============================================================
-- OnEvent
-- =============================================================
function PaladinHoly:OnEvent(db, event, ...)
    if event == "UNIT_AURA" then
        local unit = ...
        if issecretvalue(unit) then return true, true end
        if type(unit) ~= "string" or not ROSTER_UNITS[unit] then
            return true, true
        end
        if NHA.SafeInCombat() ~= false then return true, true end
        if not (self._deferredWork and self._deferredWork.auras) then
            NHA.DeferForModule(self, "auras", 0.1, DeferredBeaconRefresh)
        end
        return true, nil, true
    end

    if event == "GROUP_ROSTER_UPDATE" then
        RetireMissingBeaconHolders()
        NHA.DeferForModule(self, "roster", 0.2, DeferredBeaconRefresh)
        return true
    end

    if event == "PLAYER_TALENT_UPDATE"
    or event == "TRAIT_CONFIG_UPDATED"
    or event == "PLAYER_SPECIALIZATION_CHANGED" then
        RefreshTalentFlags()
        ScheduleTalentRefresh(self)
        NHA.ScheduleEvaluate()
        return true
    end

    if event == "UNIT_POWER_FREQUENT" or event == "UNIT_MAXPOWER" then
        local unit, powerToken = ...
        -- The second result explicitly excludes source projection; handled alone
        -- may still mean that a relevant event scheduled its own evaluation.
        if issecretvalue(unit) or issecretvalue(powerToken) then return true, true end
        if unit ~= "player" or powerToken == nil then return true, true end
        if powerToken ~= "HOLY_POWER" then return true, true end
        return false
    end

    if event == "SPELL_ACTIVATION_OVERLAY_GLOW_SHOW"
    or event == "SPELL_ACTIVATION_OVERLAY_GLOW_HIDE" then
        local phase = event == "SPELL_ACTIVATION_OVERLAY_GLOW_SHOW" and "glow-show" or "glow-hide"
        HSTraceGlow(phase, ...)
        ScheduleHSTraceRereads(phase)
        -- Returning true, true keeps this observation-only event out of the evaluation path.
        return true, true
    end

    if event == "SPELL_UPDATE_CHARGES" then
        HSTrace("charges-pre")
        SeedCooldowns()
        HSTrace("charges-post")
        ScheduleHSTraceRereads("charges")
        local now = GetTime()
        if state.hsLogEnabled and state.hsLogLastCastAt > 0 then
            local delta = now - state.hsLogLastCastAt
            -- Only associate the global, payload-free event with a very recent
            -- Holy Shock cast; later charge events may belong to any ability.
            if delta >= 0 and delta <= 1.0 then
                state.hsLogChargeEvents = state.hsLogChargeEvents + 1
                NHA.Msg(string_format(
                    "|cff66ccffHSLOG CHARGE|r %.3f  +%.3fs  event=%d",
                    now, delta, state.hsLogChargeEvents))
            end
        end
        NHA.ScheduleEvaluate()
        return false
    end

    if event == "SPELL_UPDATE_COOLDOWN" then
        HSTrace("cooldown-pre")
        HSTraceCooldownPayload(...)
        -- Cooldown events can also deliver a charge refund or recharge correction.
        SeedCooldowns()
        HSTrace("cooldown-post")
        NHA.ScheduleEvaluate()
        return true
    end

    if event == "UNIT_SPELLCAST_SENT" then
        local unit, target, castGUID, spellID = ...
        if not issecretvalue(unit) and type(unit) == "string" and unit == "player" then
            if not issecretvalue(spellID) and type(spellID) == "number"
                and (spellID == BEACON_OF_LIGHT_ID or spellID == BEACON_OF_FAITH_ID) then
                RecordBeaconSent(spellID, castGUID, target)
            end
        end
        return true, true
    end

    -- A successful cast invalidates stale positive evidence.
    -- Readable committed charge/cooldown state remains authoritative.
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        local unit, castGUID, spellID = ...
        if not issecretvalue(unit) and unit ~= "player" then return true, true end
        if issecretvalue(unit) or issecretvalue(spellID) then return true end
        local now = GetTime()
        if spellID == BEACON_OF_VIRTUE_ID then
            state.virtueLastCastAt = now
            NHA.CooldownTracker:Arm(cooldowns.virtue, VIRTUE_BASE_CD)
        elseif spellID == BEACON_OF_LIGHT_ID then
            RecordBeaconCast("bol", TakeBeaconSentTarget(BEACON_OF_LIGHT_ID, castGUID))
            NHA.ScheduleEvaluate()
        elseif spellID == BEACON_OF_FAITH_ID then
            RecordBeaconCast("faith", TakeBeaconSentTarget(BEACON_OF_FAITH_ID, castGUID))
            NHA.ScheduleEvaluate()
        elseif spellID == HOLY_SHOCK_ID then
            state.hsLastCastAt = now
            if state.hsLogEnabled then
                state.hsLogLastCastAt = now
                state.hsLogChargeEvents = 0
                NHA.Msg(string_format("|cff66ccffHSLOG CAST|r %.3f", now))
            end
            HSTrace("cast-pre-arm")
            -- Invalidate prior positive evidence. The shared reader accepts a committed refund.
            NHA.CooldownTracker:Arm(cooldowns.hs)
            HSTrace("cast-post-arm")
            NHA.DeferForModule(self, "holy-shock-settle", HOLY_SHOCK_SETTLE_DELAY + 0.01, function()
                -- One event-settling read captures a value committed after the cast callback.
                NHA.CooldownTracker:RefreshCharges(cooldowns.hs)
                HSTrace("guard-post")
                NHA.ScheduleEvaluate()
            end)
        elseif spellID == JUDGMENT_ID or spellID == JUDGMENT_AW_OVERRIDE_ID
            or spellID == HAMMER_OF_WRATH_ID then
            state.judgmentLastCastAt = now
            if state.judgmentLogEnabled then
                state.judgmentLogLastCastAt = now
                state.judgmentLogEvents = 0
                NHA.Msg(string_format("|cffffd700JLOG CAST|r %.3f", now))
            end
            NHA.CooldownTracker:Arm(cooldowns.judgment)
            NHA.DeferForModule(self, "judgment-settle", HOLY_SHOCK_SETTLE_DELAY + 0.01, function()
                NHA.CooldownTracker:RefreshCooldown(cooldowns.judgment)
                NHA.ScheduleEvaluate()
            end)
        elseif spellID == HOLY_PRISM_ID then
            state.prismLastCastAt = now
            state.prismAudioArmed = true
            NHA.CooldownTracker:Arm(cooldowns.prism)
        elseif spellID == DIVINE_TOLL_ID then
            state.tollLastCastAt = now
            NHA.CooldownTracker:Arm(cooldowns.toll)
        elseif spellID == SACRED_WEAPON_ID or spellID == HOLY_BULWARK_ID then
            NHA.CooldownTracker:Arm(cooldowns.armaments)
        end
        return false
    end

    if event == "PLAYER_REGEN_ENABLED" then
        -- Combat boundaries preserve presentation latches; only the readable
        -- cooldown and beacon snapshots are reconciled here.
        SeedCooldowns()
        ReconcileBeacons(db)
        return false
    end

    if event == "PLAYER_ENTERING_WORLD" then
        RefreshTalentFlags()
        SeedCooldowns()
        ReconcileBeacons(db)
        return false
    end

    if event == "SPELLS_CHANGED" then
        RefreshTalentFlags()
        SeedCooldowns()
        return false
    end

    return false
end

-- =============================================================
-- Slash Commands
-- =============================================================
PaladinHoly.slashCommands = {
    ["hstrace"] = function(self, db)
        state.hsTraceEnabled = not state.hsTraceEnabled
        local diag = _G.NemDiagnostics
        if state.hsTraceEnabled then
            if diag then
                if not diag:IsActive() then diag:Start("hstrace") end
                diag:Mark("Holy Shock trace ON")
            end
        elseif diag then
            diag:Mark("Holy Shock trace OFF")
            diag:Stop()
            diag:Show()
        end
        NHA.Msg("|cffffd700Holy Shock trace:|r " ..
            (state.hsTraceEnabled and "|cff00ff00ON|r" or "|cffff4040OFF|r"))
    end,

    ["hslog"] = function(self, db)
        state.hsLogEnabled = not state.hsLogEnabled
        state.hsLogLastCastAt = 0
        state.hsLogChargeEvents = 0
        NHA.Msg("|cffffd700Holy Shock event log:|r " ..
            (state.hsLogEnabled and "|cff00ff00ON|r" or "|cffff4040OFF|r"))
    end,

    ["judgmentlog"] = function(self, db)
        state.judgmentLogEnabled = not state.judgmentLogEnabled
        state.judgmentLogLastCastAt = 0
        state.judgmentLogEvents = 0
        NHA.Msg("|cffffd700Judgment event log:|r " ..
            (state.judgmentLogEnabled and "|cff00ff00ON|r" or "|cffff4040OFF|r"))
    end,

    ["debug"] = function(self, db)
        NHA.Msg("|cffffd700Holy Paladin Debug:|r")
        NHA.Msg("  enabled: "         .. tostring(db.enabled))
        NHA.Msg("  bolEnabled: "      .. tostring(db.bolEnabled))
        NHA.Msg("  faithEnabled: "    .. tostring(db.faithEnabled))
        NHA.Msg("  virtueEnabled: "   .. tostring(db.virtueEnabled))
        NHA.Msg("  inCombat: "        .. tostring(NHA.SafeInCombat()))
        NHA.Msg("  bolActive: "       .. tostring(state.bolActive))
        NHA.Msg("  faithActive: "     .. tostring(state.faithActive))
        NHA.Msg("  virtueActive: "    .. tostring(state.virtueActive))
        NHA.Msg("  faithTalented: "   .. tostring(state.faithTalented))
        NHA.Msg("  virtueTalented: "  .. tostring(state.virtueTalented))
        NHA.Msg("  virtueKnown: " .. tostring(cooldowns.virtue.known))
        NHA.Msg("  virtueReadyAt: " .. tostring(cooldowns.virtue.readyAt))
        NHA.Msg("  virtueReady: " .. tostring(NHA.CooldownTracker:IsReady(cooldowns.virtue)))
        NHA.Msg("  hsActive: " .. tostring(state.hsActive))
        NHA.Msg("  hsCurrent: " .. tostring(cooldowns.hs.currentCharges))
        NHA.Msg("  hsMax: " .. tostring(cooldowns.hs.maxCharges))
        NHA.Msg("  hsKnown: " .. tostring(cooldowns.hs.known))
        NHA.Msg("  hsReadyAt: " .. tostring(cooldowns.hs.readyAt))
        NHA.Msg("  judgmentActive: "  .. tostring(state.judgmentActive))
        NHA.Msg("  judgmentCurrent: " .. tostring(cooldowns.judgment.currentCharges))
        NHA.Msg("  judgmentMax: "     .. tostring(cooldowns.judgment.maxCharges))
        NHA.Msg("  judgmentKnown: " .. tostring(cooldowns.judgment.known))
        NHA.Msg("  judgmentReadyAt: " .. tostring(cooldowns.judgment.readyAt))
        NHA.Msg("  judgmentRemaining: " .. tostring(cooldowns.judgment.readyAt - GetTime()))
        NHA.Msg("  hpActive: "        .. tostring(state.hpActive))
        NHA.Msg("  hpCurrent: "       .. tostring(state.hpPowerState.current))
        NHA.Msg("  hpMax: "           .. tostring(state.hpPowerState.max))
        NHA.Msg("  prismActive: "     .. tostring(state.prismActive))
        NHA.Msg("  prismTalented: "   .. tostring(state.prismTalented))
        NHA.Msg("  prismKnown: " .. tostring(cooldowns.prism.known))
        NHA.Msg("  prismReadyAt: " .. tostring(cooldowns.prism.readyAt))
        NHA.Msg("  tollActive: "      .. tostring(state.tollActive))
        NHA.Msg("  tollTalented: "    .. tostring(state.tollTalented))
        NHA.Msg("  tollKnown: " .. tostring(cooldowns.toll.known))
        NHA.Msg("  tollReadyAt: " .. tostring(cooldowns.toll.readyAt))
        NHA.Msg("  activeHeroSpec: " .. tostring(state.activeHeroSpec))
        NHA.Msg("  armamentsSubTreeID: " .. tostring(state.armamentsSubTreeID))
        NHA.Msg("  armamentsTalented: " .. tostring(state.armamentsTalented))
        NHA.Msg("  armamentsActive: " .. tostring(state.armamentsActive))
        NHA.Msg("  armamentsCurrent: " .. tostring(cooldowns.armaments.currentCharges))
        NHA.Msg("  armamentsMax: " .. tostring(cooldowns.armaments.maxCharges))
        NHA.Msg("  lightsmithActive: " .. tostring(state.lightsmithActive))
        NHA.Msg("  virtueGroupAuraState(53563): " ..
            tostring(AnyMemberHasAura(BEACON_OF_LIGHT_ID)))

        local function CountAuraOnGroup(spellId)
            local units = NHA:GetGroupUnits()
            if not units then return "unknown (unreadable roster)" end
            local count, unknown = 0, 0
            local seen  = {}
            for _, unit in ipairs(units) do
                local guid     = AA.SafeUnitGUID(unit)
                local canDedup = guid ~= nil
                if not canDedup or not seen[guid] then
                    local aState = FindAuraOnUnit(unit, spellId, true)
                    if aState == AURA_PRESENT then
                        count = count + 1
                    elseif aState == AURA_UNKNOWN then
                        unknown = unknown + 1
                    end
                    if canDedup then seen[guid] = true end
                end
            end
            return tostring(count) .. (unknown > 0 and (" + " .. tostring(unknown) .. " unknown") or "")
        end
        NHA.Msg("  group with Beacon of Light: "  .. CountAuraOnGroup(BEACON_OF_LIGHT_ID))
        NHA.Msg("  group with Beacon of Faith: "  .. CountAuraOnGroup(BEACON_OF_FAITH_ID))
        NHA.Msg("  group with Beacon of Savior: " .. CountAuraOnGroup(BEACON_OF_SAVIOR_ID))
        NHA.Msg("  group with Eternal Flame: "    .. CountAuraOnGroup(ETERNAL_FLAME_ID))
    end,


}

-- =============================================================
-- Register
-- =============================================================
Perf.Attach(PaladinHoly, { "BEACONS", "CORE", "COOLDOWNS" })
NHA:RegisterSpec("PALADIN_HOLY", PaladinHoly)
