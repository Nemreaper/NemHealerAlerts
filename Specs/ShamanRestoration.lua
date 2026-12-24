local NHA = _G.NemHealerAlerts
if not NHA then return end

local pairs, ipairs = pairs, ipairs
local string_format = string.format
local GetTime = GetTime
local UnitAffectingCombat = UnitAffectingCombat
local C_Spell = C_Spell
local C_ClassTalents = C_ClassTalents
local issecretvalue = NHA.issecretvalue
local AA = NHA.AuraAccess
local AURA_PRESENT, AURA_ABSENT, AURA_UNKNOWN = AA.PRESENT, AA.ABSENT, AA.UNKNOWN

local RIPTIDE_ID = 61295 -- SpellID
local HEALING_STREAM_ID = 5394 -- SpellID
local STORMSTREAM_TALENT_R1_ID = 1267016 -- SpellID; reference only: Riptide 6% upgrade proc
local STORMSTREAM_PROC_ID = 1267089 -- SpellID; MOD_MAX_CHARGES +1 on cat=1569
local UNLEASH_LIFE_ID = 73685 -- SpellID
local NATURES_SWIFTNESS_ID = 378081 -- SpellID
local NATURES_SWIFTNESS_NODE_ID = 103620 -- TalentID
local NATURES_SWIFTNESS_ENTRY_ID = 127899 -- EntryID
local ANCESTRAL_SWIFTNESS_ID = 443454 -- SpellID
local HEALING_RAIN_ID = 73920 -- SpellID
local HEALING_RAIN_NODE_ID = 81040 -- TalentID
local HEALING_RAIN_ENTRY_ID = 101923 -- EntryID
local SURGING_TOTEM_ID = 444995 -- SpellID
local DOWNPOUR_CAST_ID = 462603 -- SpellID; Downpour override/cast (NOT talent 462486)
local DOWNPOUR_NODE_ID = 103436 -- TalentID
local DOWNPOUR_ENTRY_ID = 127682 -- EntryID
local DOWNPOUR_TALENT_ID = 462486 -- SpellID; talent definition
local DOWNPOUR_WINDOW_SEC = 16
local EARTH_SHIELD_ID = 974 -- SpellID; Earth Shield cast & ally buff
local EARTH_SHIELD_SELF_AURA_ID = 383648 -- SpellID; Elemental Orbit self Earth Shield aura
local ELEMENTAL_ORBIT_NODE_ID = 103602 -- TalentID
local ELEMENTAL_ORBIT_ENTRY_ID = 127877 -- EntryID
local ELEMENTAL_ORBIT_SPELL_ID = 383010 -- SpellID
local WATER_SHIELD_ID = 52127 -- SpellID; Water Shield
local TOTEMIC_HERO_SPEC_ID = 54 -- HeroSpecID
local FARSEER_HERO_SPEC_ID = 56 -- HeroSpecID

local RIPTIDE_BASE_CD = 6 -- Untalented, unhasted fallback
local HST_BASE_CD = 30 -- Untalented, unhasted fallback
local UNLEASH_LIFE_BASE_CD = 20
local NATURES_SWIFTNESS_BASE_CD = 60 -- Untalented base
local ANCESTRAL_SWIFTNESS_BASE_CD = 30
local HEALING_RAIN_BASE_CD = 18
local SURGING_TOTEM_BASE_CD = 25

local state = {
    rtActive = false, hstActive = false, hstWasActive = false, hstStormActive = false, hstStormWasActive = false, ulActive = false, nsActive = false, asActive = false, hrActive = false, stActive = false,
    downpourActive = false, downpourWasActive = false, downpourExpire = 0, downpourConsumedOverride = false,
    esActive = false, esWasActive = false, esPresence = nil,
    esAlly = nil, esSelf = nil, esAllyHolder = nil, esSentGUID = nil, esSentTarget = nil,
    wsActive = false, wsWasActive = false, wsPresence = nil,
    hasTotemic = false, hasFarseer = false, hasStormstream = false,
    hasDownpourTalent = nil, hasEarthShield = nil, hasWaterShield = nil, hasElementalOrbit = nil,
    rtWasActive = false, ulWasActive = false, nsWasActive = false, asWasActive = false, hrWasActive = false, stWasActive = false,
    nsCastLogEnabled = false,
    cooldowns = {},
}

local COOLDOWNS = {
    rt = { spellID = RIPTIDE_ID, duration = RIPTIDE_BASE_CD, chargeCapped = true },
    hst = { spellID = HEALING_STREAM_ID, overrideSpellID = STORMSTREAM_PROC_ID, duration = HST_BASE_CD, chargeCapped = true },
    ul = { spellID = UNLEASH_LIFE_ID, duration = UNLEASH_LIFE_BASE_CD },
    ns = { spellID = NATURES_SWIFTNESS_ID, duration = NATURES_SWIFTNESS_BASE_CD },
    as = { spellID = ANCESTRAL_SWIFTNESS_ID, duration = ANCESTRAL_SWIFTNESS_BASE_CD },
    hr = { spellID = HEALING_RAIN_ID, duration = HEALING_RAIN_BASE_CD },
    -- Surging Totem overrides Healing Rain, so the client may report the cooldown's start on
    -- either ID; its length must never be learned from Healing Rain's shorter one.
    st = { spellID = SURGING_TOTEM_ID, fallbackCooldownSpellID = HEALING_RAIN_ID, fallbackDuration = SURGING_TOTEM_BASE_CD, duration = SURGING_TOTEM_BASE_CD },
}

local cooldownSet = NHA.CooldownTracker:CreateSet(COOLDOWNS)
state.cooldowns = cooldownSet.trackers

local ALERTS = {
    { key="rt", spellID=RIPTIDE_ID, spellFallback="Riptide", textSpellFallback="RIPTIDE", label="%s", text="* %s *", defaultColor={r=.133,g=.827,b=.902}, hasTimer=false, yOffset=60, defaultSound="Shaman: Riptide", rank=1, priority=NHA.VOICE_PRIO_CRITICAL },
    { key="hst", spellID=HEALING_STREAM_ID, spellFallback="Healing Stream Totem", textSpellFallback="HEALING STREAM TOTEM", label="%s", text="* %s *", defaultColor={r=.420,g=.659,b=1.000}, hasTimer=false, yOffset=30, defaultSound="Shaman: Healing Stream Totem", rank=2, priority=NHA.VOICE_PRIO_HIGH, noTest=true },
    { key="hstStorm", spellID=STORMSTREAM_TALENT_R1_ID, spellFallback="Stormstream Totem", textSpellFallback="STORMSTREAM TOTEM", label="%s", text="* %s *", defaultColor={r=.706,g=.549,b=1.000}, hasTimer=false, yOffset=30, defaultSound="Shaman: Stormstream Totem", rank=3, priority=NHA.VOICE_PRIO_HIGH, trackerKey="hst" },
    { key="ul", spellID=UNLEASH_LIFE_ID, spellFallback="Unleash Life", textSpellFallback="UNLEASH LIFE", label="%s", text="* %s *", defaultColor={r=.133,g=.773,b=.369}, hasTimer=false, yOffset=0, defaultSound="Shaman: Unleash Life", rank=4, priority=NHA.VOICE_PRIO_NORMAL },
    { key="ns", spellID=NATURES_SWIFTNESS_ID, spellFallback="Nature's Swiftness", textSpellFallback="NATURE'S SWIFTNESS", label="%s", text="* %s *", defaultColor={r=.796,g=1.000,b=.302}, hasTimer=false, yOffset=-30, defaultSound="Shaman: Nature's Swiftness", rank=8, priority=NHA.VOICE_PRIO_HIGH, noTest=true },
    { key="as", spellID=ANCESTRAL_SWIFTNESS_ID, spellFallback="Ancestral Swiftness", textSpellFallback="ANCESTRAL SWIFTNESS", label="%s", text="* %s *", defaultColor={r=1.000,g=.624,b=.110}, hasTimer=false, yOffset=-30, defaultSound="Shaman: Ancestral Swiftness", rank=9, priority=NHA.VOICE_PRIO_HIGH },
    { key="hr", spellID=HEALING_RAIN_ID, spellFallback="Healing Rain", textSpellFallback="HEALING RAIN", label="%s", text="* %s *", defaultColor={r=.278,g=.710,b=1.000}, hasTimer=false, yOffset=-60, defaultSound="Shaman: Healing Rain", rank=6, priority=NHA.VOICE_PRIO_NORMAL, noTest=true },
    { key="st", spellID=SURGING_TOTEM_ID, spellFallback="Surging Totem", textSpellFallback="SURGING TOTEM", label="%s", text="* %s *", defaultColor={r=.961,g=.478,b=.878}, hasTimer=false, yOffset=-60, defaultSound="Shaman: Surging Totem", rank=7, priority=NHA.VOICE_PRIO_NORMAL },
    { key="downpour", spellID=DOWNPOUR_CAST_ID, spellFallback="Downpour", textSpellFallback="DOWNPOUR", label="%s", text="* %s *", defaultColor={r=.200,g=.750,b=1.000}, hasTimer=true, timerCycleSec=DOWNPOUR_WINDOW_SEC, yOffset=-90, defaultSound="Shaman: Downpour", rank=5, priority=NHA.VOICE_PRIO_NORMAL, pullMuteExempt=true },
    { key="es", spellID=EARTH_SHIELD_ID, spellFallback="Earth Shield", textSpellFallback="EARTH SHIELD", label="%s", text="* %s *", defaultColor={r=.400,g=.851,b=.400}, hasTimer=false, yOffset=-120, defaultSound="Shaman: Earth Shield", rank=10, priority=NHA.VOICE_PRIO_HIGH, pullMuteExempt=true },
    { key="ws", spellID=WATER_SHIELD_ID, spellFallback="Water Shield", textSpellFallback="WATER SHIELD", label="%s", text="* %s *", defaultColor={r=.251,g=.651,b=1.000}, hasTimer=false, yOffset=-150, defaultSound="Shaman: Water Shield", rank=11, priority=NHA.VOICE_PRIO_HIGH, pullMuteExempt=true },
}

local DEFAULTS = { rtEnabled=true, rtSoundEnabled=true, rtSoundName="Shaman: Riptide",
    hstEnabled=true, hstSoundEnabled=true, hstSoundName="Shaman: Healing Stream Totem", hstStormEnabled=true, hstStormSoundEnabled=true, hstStormSoundName="Shaman: Stormstream Totem", ulEnabled=true, ulSoundEnabled=true, ulSoundName="Shaman: Unleash Life",
    nsEnabled=false, nsSoundEnabled=true, nsSoundName="Shaman: Nature's Swiftness", asEnabled=true, asSoundEnabled=true, asSoundName="Shaman: Ancestral Swiftness",
    hrEnabled=false, hrSoundEnabled=true, hrSoundName="Shaman: Healing Rain", stEnabled=true, stSoundEnabled=true, stSoundName="Shaman: Surging Totem",
    downpourEnabled=true, downpourSoundEnabled=true, downpourSoundName="Shaman: Downpour", downpourTimerShown=true,
    esEnabled=true, esSoundEnabled=true, esSoundName="Shaman: Earth Shield",
    wsEnabled=true, wsSoundEnabled=true, wsSoundName="Shaman: Water Shield" }

local function ReadOverrideID(baseID)
    if not (C_Spell and C_Spell.GetOverrideSpell) then return nil end
    local ok, override = pcall(C_Spell.GetOverrideSpell, baseID)
    if not ok or issecretvalue(override) or type(override) ~= "number"
        or override <= 0 or override % 1 ~= 0 then
        return nil
    end
    return override
end

local function RefreshHeroFlags()
    -- Standalone talent: use the override-aware spellbook query, not a blanket
    -- IsPlayerSpell gate on hero replacements such as Surging Totem.
    state.hasUnleashLife = NHA.IsKnownSpell(UNLEASH_LIFE_ID)
    state.hasNaturesSwiftness = NHA.Talents.Check(
        NATURES_SWIFTNESS_NODE_ID, NATURES_SWIFTNESS_ENTRY_ID, NATURES_SWIFTNESS_ID)
    state.hasHealingRain = NHA.Talents.Check(
        HEALING_RAIN_NODE_ID, HEALING_RAIN_ENTRY_ID, HEALING_RAIN_ID)
    state.hasDownpourTalent = NHA.Talents.Check(
        DOWNPOUR_NODE_ID, DOWNPOUR_ENTRY_ID, DOWNPOUR_TALENT_ID)
    state.hasEarthShield = NHA.IsKnownSpell(EARTH_SHIELD_ID)
    state.hasWaterShield = NHA.IsKnownSpell(WATER_SHIELD_ID)
    state.hasElementalOrbit = NHA.Talents.Check(
        ELEMENTAL_ORBIT_NODE_ID, ELEMENTAL_ORBIT_ENTRY_ID, ELEMENTAL_ORBIT_SPELL_ID)
    local activeHero = NHA.Talents.ActiveHero()
    state.hasFarseer, state.hasTotemic = nil, nil
    if activeHero ~= nil then
        state.hasFarseer = activeHero == FARSEER_HERO_SPEC_ID
        state.hasTotemic = activeHero == TOTEMIC_HERO_SPEC_ID
    end
end

local function SyncStormstreamFlag()
    local overrideID = ReadOverrideID(HEALING_STREAM_ID)
    if overrideID == STORMSTREAM_PROC_ID then
        state.hasStormstream = true
        return
    end
    local maximum = state.cooldowns.hst.observedMaxCharges
    state.hasStormstream = nil
    if maximum ~= nil then state.hasStormstream = maximum >= 3 end
end

local AURA_FIELDS_OWNED = { "sourceUnit" }

local function OwnershipState(data)
    if type(data) ~= "table" then return AURA_UNKNOWN end
    return AA.IsOwnSource(data.sourceUnit) and AURA_PRESENT or AURA_UNKNOWN
end

local function FindOwnAuraOnUnit(unit, spellID)
    local exists = AA.UnitPresence(unit)
    if exists == nil then return AURA_UNKNOWN end
    if exists == false then return AURA_ABSENT end
    local result, data = AA.GetAuraBySpellID(unit, spellID, AURA_FIELDS_OWNED, "HELPFUL|PLAYER")
    if result ~= AURA_PRESENT then return result end
    return OwnershipState(data)
end

local function ClearESSent()
    state.esSentGUID = nil
    state.esSentTarget = nil
end

local function RecordESSent(castGUID, target)
    ClearESSent()
    if issecretvalue(castGUID) or type(castGUID) ~= "string" then return end
    state.esSentGUID = castGUID
    if not issecretvalue(target) and type(target) == "string" and target ~= "" then
        state.esSentTarget = target
    end
end

local function TakeESSentTarget(castGUID)
    local target
    if not issecretvalue(castGUID) and type(castGUID) == "string"
       and castGUID == state.esSentGUID then
        target = state.esSentTarget
    end
    ClearESSent()
    return target
end

local function ClassifyESTarget(target)
    if issecretvalue(target) or type(target) ~= "string" or target == "" then return nil end
    local ok, myName, myRealm = pcall(UnitName, "player")
    if not ok or issecretvalue(myName) or type(myName) ~= "string" or myName == "" then
        return nil
    end
    if issecretvalue(myRealm) then return nil end
    if target == myName then return "self" end
    if type(myRealm) == "string" and myRealm ~= "" and target == (myName .. "-" .. myRealm) then
        return "self"
    end
    local okR, realm = pcall(GetRealmName)
    if okR and not issecretvalue(realm) and type(realm) == "string" and realm ~= "" then
        local normalizedRealm = realm:gsub("%s+", "")
        if target == (myName .. "-" .. realm) or target == (myName .. "-" .. normalizedRealm) then
            return "self"
        end
    end
    return "ally"
end

local function AnyMemberHasOwnEarthShield(holderGUID)
    local units = NHA:GetGroupUnits()
    if not units then return AURA_UNKNOWN, nil end
    local seen = {}
    local sawUnknown = false
    for _, unit in ipairs(units) do
        local guid = AA.SafeUnitGUID(unit)
        local canDedup = guid ~= nil
        if not canDedup or not seen[guid] then
            local exists = AA.UnitPresence(unit)
            if exists == nil then
                sawUnknown = true
            elseif exists == true then
                local disposition = AA.UnitScanDisposition(unit, guid, holderGUID)
                if disposition == "scan" then
                    local res = FindOwnAuraOnUnit(unit, EARTH_SHIELD_ID)
                    if res == AURA_PRESENT then
                        return AURA_PRESENT, guid
                    elseif res == AURA_UNKNOWN then
                        sawUnknown = true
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

local function RetireMissingEarthShieldHolder()
    local holderGUID = state.esAllyHolder
    if holderGUID == nil or holderGUID == AA.HOLDER_UNKNOWN then return end
    local inGroup = AA.IsGUIDInGroup(holderGUID)
    if inGroup == true then return end
    if inGroup == false then
        state.esAllyHolder = nil
    end
    if state.esAlly == AURA_PRESENT then
        state.esAlly = nil
    end
    if state.esPresence == AURA_PRESENT then
        if state.hasElementalOrbit == true or state.esSelf ~= AURA_PRESENT then
            state.esPresence = nil
        end
    end
end

local function ReadShieldSnapshots(ignoreRestrictionGate)
    if not ignoreRestrictionGate and not AA.AllRestrictionsInactive() then return end
    if NHA.SafeInCombat() ~= false then return end
    if state.hasEarthShield == true then
        local groupRes, holderGUID = AnyMemberHasOwnEarthShield(state.esAllyHolder)
        local selfRes = AA.GetAuraBySpellID("player", EARTH_SHIELD_SELF_AURA_ID)
        if groupRes == AURA_PRESENT then
            state.esAlly = AURA_PRESENT
            state.esAllyHolder = holderGUID or AA.HOLDER_UNKNOWN
        elseif groupRes == AURA_ABSENT then
            state.esAlly = AURA_ABSENT
            state.esAllyHolder = nil
        else
            state.esAlly = nil
        end
        state.esSelf = (selfRes ~= AURA_UNKNOWN) and selfRes or nil
        if state.hasElementalOrbit == true then
            if groupRes == AURA_PRESENT and selfRes == AURA_PRESENT then
                state.esPresence = AURA_PRESENT
            elseif groupRes == AURA_ABSENT or selfRes == AURA_ABSENT then
                state.esPresence = AURA_ABSENT
            end
        else
            if groupRes == AURA_PRESENT or selfRes == AURA_PRESENT then
                state.esPresence = AURA_PRESENT
            elseif groupRes == AURA_ABSENT and selfRes == AURA_ABSENT then
                state.esPresence = AURA_ABSENT
            end
        end
    end
    if state.hasWaterShield == true then
        local wsRes = AA.GetAuraBySpellID("player", WATER_SHIELD_ID)
        if wsRes == AURA_PRESENT or wsRes == AURA_ABSENT then
            state.wsPresence = wsRes
        end
    end
end

local function CheckDownpourReady()
    local hrOver = ReadOverrideID(HEALING_RAIN_ID)
    local stOver = ReadOverrideID(SURGING_TOTEM_ID)
    local overrideDownpour = (hrOver == DOWNPOUR_CAST_ID or stOver == DOWNPOUR_CAST_ID)
    if hrOver ~= nil and stOver ~= nil and not overrideDownpour then
        state.downpourConsumedOverride = false
    end
    if overrideDownpour then
        if state.downpourConsumedOverride then return false end
        return true
    end
    if state.downpourExpire > GetTime() then return true end
    if state.hasDownpourTalent == nil then return nil end
    if state.hasDownpourTalent == false then return false end
    -- Talent is known and no cast window is active: if both override reads are
    -- secret/unreadable, availability is UNKNOWN (nil), never false.
    if hrOver == nil and stOver == nil then return nil end
    return false
end

local function SeedCooldowns()
    NHA.CooldownTracker:SeedSet(cooldownSet)
    SyncStormstreamFlag()
end

local function CooldownReady(key)
    return NHA.CooldownTracker:IsReady(state.cooldowns[key])
end

local function SafeSpellName(spellID)
    if not C_Spell or not C_Spell.GetSpellName or issecretvalue(spellID) then return nil end
    local ok, name = pcall(C_Spell.GetSpellName, spellID)
    return ok and not issecretvalue(name) and name or nil
end

local ShamanResto = { class="SHAMAN", specIndex=3, specID=264, specName="Restoration", alerts=ALERTS, defaults=DEFAULTS, state=state,
    extraEvents={"UNIT_AURA", "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_SUCCEEDED", "SPELL_UPDATE_COOLDOWN", "SPELL_UPDATE_CHARGES", "PLAYER_REGEN_ENABLED", "SPELLS_CHANGED", "PLAYER_TALENT_UPDATE", "TRAIT_CONFIG_UPDATED", "PLAYER_SPECIALIZATION_CHANGED"},
    unitEvents={ UNIT_SPELLCAST_SENT = "player", UNIT_SPELLCAST_SUCCEEDED = "player" } }

-- A solo Evaluate clears gameplay state on every pass; the talent re-probe is not gameplay.
local KEEP_ON_CLEAR = { talents = true }

function ShamanResto:ClearAllState()
    for _, alert in ipairs(ALERTS) do state[alert.key .. "Active"] = false end
    state.hstWasActive = false
    state.hstStormWasActive = false
    state.rtWasActive = false
    state.ulWasActive = false
    state.nsWasActive = false
    state.asWasActive = false
    state.hrWasActive = false
    state.stWasActive = false
    state.downpourWasActive = false
    state.downpourExpire = 0
    state.downpourConsumedOverride = false
    state.esWasActive = false
    state.wsWasActive = false
    ClearESSent()
    if NHA.CooldownTracker.preserveTrackers then
        if state.esPresence ~= AURA_ABSENT then state.esPresence = nil end
        if state.wsPresence ~= AURA_ABSENT then state.wsPresence = nil end
        if state.esAlly ~= AURA_ABSENT then state.esAlly = nil end
        if state.esSelf ~= AURA_ABSENT then state.esSelf = nil end
    else
        state.esPresence = nil
        state.wsPresence = nil
        state.esAlly = nil
        state.esSelf = nil
    end
    state.esAllyHolder = nil
    NHA.CancelModuleWork(self, KEEP_ON_CLEAR)
    -- Derived from preserved charge state: clearing it blanks the Stormstream alert post-rez.
    NHA.CooldownTracker:ResetSet(cooldownSet)
end

local function UpdateCooldown(key, enabled, trackerKey)
    local ready
    if enabled == true then ready = CooldownReady(trackerKey or key)
    elseif enabled == false then ready = false end
    NHA.AlertHelpers.UpdateReady(state, key, ready)
end

function ShamanResto:Evaluate(db)
    NHA.Perf.Begin(state)
    UpdateCooldown("rt", db.rtEnabled)
    local hstReady = CooldownReady("hst")
    SyncStormstreamFlag()
    local normalReady, stormReady = false, false
    if db.hstEnabled then
        if state.hasStormstream == nil then normalReady = nil
        elseif state.hasStormstream == false then normalReady = hstReady end
    end
    if db.hstStormEnabled then
        if state.hasStormstream == nil then stormReady = nil
        elseif state.hasStormstream == true then stormReady = hstReady end
    end
    NHA.AlertHelpers.UpdateReady(state, "hst", normalReady)
    NHA.AlertHelpers.UpdateReady(state, "hstStorm", stormReady)
    NHA.Perf.Mark(state, "CHARGES")
    UpdateCooldown("ul", db.ulEnabled and state.hasUnleashLife)
    local nsAvailable, hrAvailable
    if state.hasFarseer == true or state.hasNaturesSwiftness == false then
        nsAvailable = false
    elseif state.hasFarseer == false and state.hasNaturesSwiftness == true then
        nsAvailable = true
    end
    if state.hasTotemic == true or state.hasHealingRain == false then
        hrAvailable = false
    elseif state.hasTotemic == false and state.hasHealingRain == true then
        hrAvailable = true
    end
    UpdateCooldown("ns", db.nsEnabled and nsAvailable)
    UpdateCooldown("as", db.asEnabled and state.hasFarseer)
    UpdateCooldown("hr", db.hrEnabled and hrAvailable)
    UpdateCooldown("st", db.stEnabled and state.hasTotemic)
    local dpReady = false
    if db.downpourEnabled then dpReady = CheckDownpourReady() end
    NHA.AlertHelpers.UpdateReady(state, "downpour", dpReady)

    ReadShieldSnapshots()
    local esReady = false
    if db.esEnabled then
        if state.hasEarthShield == nil then esReady = nil
        elseif state.hasEarthShield == true then
            if state.esPresence == AURA_ABSENT then esReady = true
            elseif state.esPresence == AURA_PRESENT then esReady = false
            else esReady = nil end
        end
    end
    NHA.AlertHelpers.UpdateReady(state, "es", esReady)

    local wsReady = false
    if db.wsEnabled then
        if state.hasWaterShield == nil then wsReady = nil
        elseif state.hasWaterShield == true then
            if state.wsPresence == AURA_ABSENT then wsReady = true
            elseif state.wsPresence == AURA_PRESENT then wsReady = false
            else wsReady = nil end
        end
    end
    NHA.AlertHelpers.UpdateReady(state, "ws", wsReady)
    NHA.Perf.Mark(state, "COOLDOWNS")
end

function ShamanResto:OnActivate()
    NHA:ResolveAlertSpellNames(ALERTS, C_Spell, issecretvalue)
    RefreshHeroFlags()
    NHA.CooldownTracker:ActivateSet(cooldownSet)
    SeedCooldowns()
    ReadShieldSnapshots()
end

function ShamanResto:OnRestrictionPhase(phase)
    if phase == "ACTIVATING" then
        -- Must read inline without AllRestrictionsInactive(): ACTIVATING is the last dispatch where aura reads resolve.
        ReadShieldSnapshots(true)
        NHA.ScheduleEvaluate()
    elseif phase == "DEACTIVATED" then
        ReadShieldSnapshots(false)
        NHA.ScheduleEvaluate()
    end
end

function ShamanResto:OnDeactivate()
    NHA.CancelModuleWork(self)
    NHA.CooldownTracker:DeactivateSet(cooldownSet)
end

local ROSTER_UNITS = { player = true }
for i = 1, 4 do ROSTER_UNITS["party" .. i] = true end
for i = 1, 40 do ROSTER_UNITS["raid" .. i] = true end

local function DeferredShieldRefresh()
    ReadShieldSnapshots()
    NHA.ScheduleEvaluate()
end

function ShamanResto:OnEvent(db, event, ...)
    if event == "UNIT_AURA" then
        local unit = ...
        if issecretvalue(unit) then return true, true end
        if type(unit) ~= "string" or not ROSTER_UNITS[unit] then
            return true, true
        end
        if NHA.SafeInCombat() ~= false then return true, true end
        if not (self._deferredWork and self._deferredWork.auras) then
            NHA.DeferForModule(self, "auras", 0.1, DeferredShieldRefresh)
        end
        return true, nil, true
    end
    if event == "GROUP_ROSTER_UPDATE" then
        RetireMissingEarthShieldHolder()
        NHA.DeferForModule(self, "shield-roster", 0.2, DeferredShieldRefresh)
        return true
    end
    if event == "UNIT_SPELLCAST_SENT" then
        local unit, target, castGUID, spellID = ...
        if not issecretvalue(unit) and type(unit) == "string" and unit == "player" then
            if not issecretvalue(spellID) and type(spellID) == "number" and spellID == EARTH_SHIELD_ID then
                RecordESSent(castGUID, target)
            end
        end
        return true, true
    end
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        local unit, castGUID, spellID = ...
        if not issecretvalue(unit) and unit ~= "player" then return true, true end
        if issecretvalue(unit) or issecretvalue(spellID) then return true end
        if unit == "player" then
            local matchedKey
            for key, tracker in pairs(state.cooldowns) do
                if spellID == tracker.spellID
                    or (key == "hst" and spellID == STORMSTREAM_PROC_ID)
                    or ((key == "hr" or key == "st") and (spellID == HEALING_RAIN_ID or spellID == SURGING_TOTEM_ID)) then
                    matchedKey = key
                    NHA.CooldownTracker:Arm(tracker)
                end
            end
            if (spellID == HEALING_RAIN_ID or spellID == SURGING_TOTEM_ID) and state.hasDownpourTalent == true then
                state.downpourConsumedOverride = false
                state.downpourExpire = GetTime() + DOWNPOUR_WINDOW_SEC
                NHA.DeferForModule(self, "downpour-expiry", DOWNPOUR_WINDOW_SEC + 0.05, function()
                    NHA.ScheduleEvaluate()
                end)
            elseif spellID == DOWNPOUR_CAST_ID then
                state.downpourExpire = 0
                state.downpourConsumedOverride = true
            elseif spellID == EARTH_SHIELD_ID then
                local target = TakeESSentTarget(castGUID)
                local kind = ClassifyESTarget(target)
                if kind == "self" then
                    state.esSelf = AURA_PRESENT
                    if state.hasElementalOrbit ~= true then
                        state.esAllyHolder = AA.SafeUnitGUID("player") or AA.HOLDER_UNKNOWN
                    end
                elseif kind == "ally" then
                    state.esAlly = AURA_PRESENT
                    state.esAllyHolder = AA.ResolveGroupUnitGUIDByName(target) or AA.HOLDER_UNKNOWN
                else
                    if state.hasElementalOrbit == false
                        or state.esAlly == AURA_PRESENT
                        or state.esPresence == AURA_PRESENT then
                        state.esAllyHolder = AA.HOLDER_UNKNOWN
                    end
                end
                if state.hasElementalOrbit == true then
                    if state.esAlly == AURA_PRESENT and state.esSelf == AURA_PRESENT then
                        state.esPresence = AURA_PRESENT
                    elseif state.esAlly == AURA_ABSENT or state.esSelf == AURA_ABSENT then
                        state.esPresence = AURA_ABSENT
                    end
                elseif state.hasElementalOrbit == false then
                    state.esPresence = AURA_PRESENT
                elseif state.esAlly == AURA_PRESENT and state.esSelf == AURA_PRESENT then
                    state.esPresence = AURA_PRESENT
                end
            elseif spellID == WATER_SHIELD_ID then
                state.wsPresence = AURA_PRESENT
            end
            if state.nsCastLogEnabled then
                NHA.Msg(string_format("NS cast id=%s name=%s tracker=%s", tostring(spellID),
                    SafeSpellName(spellID) or "?", matchedKey or "none"))
            end
            NHA.ScheduleEvaluate()
        end
        return true
    end
    if event == "SPELL_UPDATE_COOLDOWN" or event == "SPELL_UPDATE_CHARGES"
       or event == "SPELLS_CHANGED" or event == "PLAYER_REGEN_ENABLED"
       or event == "PLAYER_ENTERING_WORLD" then
        if event == "SPELLS_CHANGED" or event == "PLAYER_ENTERING_WORLD" then RefreshHeroFlags() end
        SeedCooldowns()
        if event == "PLAYER_REGEN_ENABLED" or event == "PLAYER_ENTERING_WORLD" then
            ReadShieldSnapshots()
            NHA.DeferForModule(self, "shield-reconcile", 0.1, function()
                ReadShieldSnapshots()
                NHA.ScheduleEvaluate()
            end)
        end
        NHA.ScheduleEvaluate()
        return true
    end
    if event == "PLAYER_TALENT_UPDATE" or event == "TRAIT_CONFIG_UPDATED" or event == "PLAYER_SPECIALIZATION_CHANGED" then
        state.hasUnleashLife = nil
        state.hasNaturesSwiftness, state.hasHealingRain = nil, nil
        state.hasFarseer, state.hasTotemic = nil, nil
        state.hasDownpourTalent, state.hasEarthShield, state.hasWaterShield, state.hasElementalOrbit = nil, nil, nil, nil
        NHA.DeferForModule(self, "talents", 0.5, function()
            RefreshHeroFlags()
            SeedCooldowns()
            ReadShieldSnapshots()
            NHA.ScheduleEvaluate()
        end)
    end
    return false
end

local SPELL_DUMP = {
    { name = "RIPTIDE_ID", id = RIPTIDE_ID, base = RIPTIDE_BASE_CD, charges = true },
    { name = "HEALING_STREAM_ID", id = HEALING_STREAM_ID, base = HST_BASE_CD, charges = true },
    { name = "STORMSTREAM_PROC_ID", id = STORMSTREAM_PROC_ID },
    { name = "UNLEASH_LIFE_ID", id = UNLEASH_LIFE_ID, base = UNLEASH_LIFE_BASE_CD },
    { name = "NATURES_SWIFTNESS_ID", id = NATURES_SWIFTNESS_ID, base = NATURES_SWIFTNESS_BASE_CD },
    { name = "ANCESTRAL_SWIFTNESS_ID", id = ANCESTRAL_SWIFTNESS_ID, base = ANCESTRAL_SWIFTNESS_BASE_CD },
    { name = "HEALING_RAIN_ID", id = HEALING_RAIN_ID, base = HEALING_RAIN_BASE_CD },
    { name = "SURGING_TOTEM_ID", id = SURGING_TOTEM_ID, cooldownSpellID = HEALING_RAIN_ID, base = SURGING_TOTEM_BASE_CD },
    { name = "DOWNPOUR_CAST_ID", id = DOWNPOUR_CAST_ID },
    { name = "EARTH_SHIELD_ID", id = EARTH_SHIELD_ID },
    { name = "WATER_SHIELD_ID", id = WATER_SHIELD_ID },
}

local function DumpSafeValue(value)
    if value == nil or issecretvalue(value) then return nil end
    return value
end

local function DumpField(object, field)
    if not object or issecretvalue(object) then return nil end
    local ok, value = pcall(function() return object[field] end)
    return ok and DumpSafeValue(value) or nil
end

local function DumpKnown(id)
    if not IsPlayerSpell then return nil end
    local ok, known = pcall(IsPlayerSpell, id)
    if not ok then return nil end
    return DumpSafeValue(known)
end

local function DumpDuration(value)
    value = DumpSafeValue(value)
    if value == nil then return nil end
    if type(value) == "table" then
        local methodOK, method = pcall(function() return value.GetTotalDuration end)
        if not methodOK or not method or issecretvalue(method) then return nil end
        local totalOK, total = pcall(method, value)
        if not totalOK then return nil end
        value = DumpSafeValue(total)
    end
    return type(value) == "number" and value or nil
end

local function DumpRemainingCooldown(entry)
    if not C_Spell then return nil end
    local getter = entry.charges and C_Spell.GetSpellCharges or C_Spell.GetSpellCooldown
    if not getter then return nil end
    local ok, info = pcall(getter, entry.cooldownSpellID or entry.id)
    if not ok or not info or issecretvalue(info) then return nil end
    local start = DumpSafeValue(DumpField(info, entry.charges and "cooldownStartTime" or "startTime"))
    local duration = DumpDuration(DumpField(info, entry.charges and "cooldownDuration" or "duration"))
    if start == nil or duration == nil then return nil end
    if start == 0 and duration == 0 then return 0 end
    return math.max(0, start + duration - GetTime())
end

local function DumpBaseCooldown(id)
    if not GetSpellBaseCooldown then return nil, nil end
    local ok, milliseconds = pcall(GetSpellBaseCooldown, id)
    milliseconds = ok and DumpSafeValue(milliseconds) or nil
    if type(milliseconds) ~= "number" then return nil, nil end
    return milliseconds / 1000, milliseconds
end

local function DumpFormat(value)
    if value == nil then return "?" end
    if type(value) == "number" then return string_format("%.1f", value) end
    return tostring(value)
end

local function DumpChargeState(id)
    if not C_Spell or not C_Spell.GetSpellCharges then
        NHA.Msg("  charges=unavailable")
        return
    end
    local ok, info = pcall(C_Spell.GetSpellCharges, id)
    local containerSecret = info ~= nil and issecretvalue(info)
    NHA.Msg(string_format("  charges container=%s secret=%s", ok and "present" or "error", tostring(containerSecret)))
    if not ok or not info or containerSecret then return end
    for _, field in ipairs({ "currentCharges", "maxCharges", "isActive", "cooldownStartTime", "cooldownDuration" }) do
        local fieldOK, value = pcall(function() return info[field] end)
        local fieldSecret = fieldOK and value ~= nil and issecretvalue(value)
        NHA.Msg(string_format("  charges.%s=%s secret=%s", field,
            DumpFormat(fieldOK and DumpSafeValue(value) or nil), tostring(fieldSecret)))
    end
end

local function DumpSpell(entry)
    local name = SafeSpellName(entry.id)
    local known = DumpKnown(entry.id)
    local observed, observedMs = DumpBaseCooldown(entry.id)
    local remaining = DumpRemainingCooldown(entry)
    local marker = ""
    if entry.base then
        if observed == nil then
            marker = " UNKNOWN"
        elseif math.abs(observed - entry.base) > 0.1 then
            marker = " MISMATCH"
        end
    end
    NHA.Msg(string_format("%s %d name=%s", entry.name, entry.id, name or "nil"))
    NHA.Msg(string_format("  known=%s assumed=%s obs=%s/%sms rem=%s%s", DumpFormat(known),
        DumpFormat(entry.base), DumpFormat(observed), DumpFormat(observedMs), DumpFormat(remaining), marker))
    if entry.charges then DumpChargeState(entry.id) end
end

local function DumpCooldownTracker(key)
    local tracker = state.cooldowns[key]
    local now = GetTime()
    local timeReady = tracker.known and now >= tracker.readyAt
    local ready = CooldownReady(key)
    NHA.Msg(string_format("Tracker %s known=%s duration=%s readyAtDelta=%s timeReady=%s ready=%s", key,
        tostring(tracker.known), DumpFormat(tracker.duration), DumpFormat(tracker.readyAt - now),
        tostring(timeReady), tostring(ready)))
    if not tracker.spellReady or not C_Spell or not C_Spell.GetSpellCooldown then return end
    local ok, info = pcall(C_Spell.GetSpellCooldown, tracker.cooldownSpellID or tracker.spellID)
    local containerSecret = info ~= nil and issecretvalue(info)
    NHA.Msg(string_format("  live container=%s secret=%s", ok and "present" or "error", tostring(containerSecret)))
    if not ok or not info or containerSecret then return end
    local startOK, start = pcall(function() return info.startTime end)
    local durationOK, duration = pcall(function() return info.duration end)
    local startSecret = startOK and start ~= nil and issecretvalue(start)
    local durationSecret = durationOK and duration ~= nil and issecretvalue(duration)
    NHA.Msg(string_format("  live start=%s secret=%s duration=%s secret=%s",
        DumpFormat(startOK and DumpSafeValue(start) or nil), tostring(startSecret),
        DumpFormat(durationOK and DumpDuration(duration) or nil), tostring(durationSecret)))
end

local function DumpHeroState()
    local activeHero, configID
    if C_ClassTalents then
        if C_ClassTalents.GetActiveHeroTalentSpec then
            local ok, value = pcall(C_ClassTalents.GetActiveHeroTalentSpec)
            if ok then activeHero = DumpSafeValue(value) end
        end
        if C_ClassTalents.GetActiveConfigID then
            local ok, value = pcall(C_ClassTalents.GetActiveConfigID)
            if ok then configID = DumpSafeValue(value) end
        end
    end
    NHA.Msg(string_format("Hero active=%s config=%s", DumpFormat(activeHero), DumpFormat(configID)))
    NHA.Msg(string_format("Hero IDs totemic=%d farseer=%d", TOTEMIC_HERO_SPEC_ID, FARSEER_HERO_SPEC_ID))
end

local function DumpWaveB2State()
    NHA.Msg(string_format("Stormstream: hasStormstream=%s hstStormActive=%s",
        tostring(state.hasStormstream), tostring(state.hstStormActive)))
    NHA.Msg(string_format("Downpour: talented=%s active=%s expire=%s consumed=%s",
        tostring(state.hasDownpourTalent), tostring(state.downpourActive),
        DumpFormat(state.downpourExpire > 0 and (state.downpourExpire - GetTime()) or 0),
        tostring(state.downpourConsumedOverride)))
    NHA.Msg(string_format("Shields: esKnown=%s orbit=%s esPresence=%s esActive=%s wsKnown=%s wsPresence=%s wsActive=%s",
        tostring(state.hasEarthShield), tostring(state.hasElementalOrbit), tostring(state.esPresence),
        tostring(state.esActive), tostring(state.hasWaterShield), tostring(state.wsPresence), tostring(state.wsActive)))
end

ShamanResto.slashCommands = {
    ["spelldump"] = function()
        NHA.Msg("--- NHA Shaman spell dump ---")
        local combatOK, inCombat = pcall(UnitAffectingCombat, "player")
        if combatOK and DumpSafeValue(inCombat) then NHA.Msg("Combat=YES; rerun out of combat") end
        for _, entry in ipairs(SPELL_DUMP) do DumpSpell(entry) end
        DumpHeroState()
        DumpWaveB2State()
        for _, key in ipairs({ "rt", "hst", "ul", "ns", "as", "hr", "st" }) do DumpCooldownTracker(key) end
    end,
    ["debug"] = function()
        NHA.Msg("|cffffd700Restoration Shaman Debug:|r")
        DumpHeroState()
        DumpWaveB2State()
        for _, key in ipairs({ "rt", "hst", "ul", "ns", "as", "hr", "st" }) do DumpCooldownTracker(key) end
    end,
    ["nslog"] = function()
        state.nsCastLogEnabled = not state.nsCastLogEnabled
        NHA.Msg(state.nsCastLogEnabled and "NS cast logging: ON" or "NS cast logging: OFF")
    end,

}

NHA.Perf.Attach(ShamanResto, { "CHARGES", "COOLDOWNS" })
NHA:RegisterSpec("SHAMAN_RESTO", ShamanResto)
