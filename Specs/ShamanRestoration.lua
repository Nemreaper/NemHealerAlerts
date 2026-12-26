local NHA = _G.NemHealerAlerts
if not NHA then return end

local pairs, ipairs = pairs, ipairs
local string_format = string.format
local function GetTime() return NHA.GetTime() end
local C_Spell = C_Spell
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
    { key="ns", spellID=NATURES_SWIFTNESS_ID, spellFallback="Nature's Swiftness", textSpellFallback="NATURE'S SWIFTNESS", label="%s", text="* %s *", defaultColor={r=.796,g=1.000,b=.302}, hasTimer=false, yOffset=-30, defaultSound="Shaman: Nature's Swiftness", rank=8, priority=NHA.VOICE_PRIO_NORMAL, noTest=true },
    { key="as", spellID=ANCESTRAL_SWIFTNESS_ID, spellFallback="Ancestral Swiftness", textSpellFallback="ANCESTRAL SWIFTNESS", label="%s", text="* %s *", defaultColor={r=1.000,g=.624,b=.110}, hasTimer=false, yOffset=-30, defaultSound="Shaman: Ancestral Swiftness", rank=9, priority=NHA.VOICE_PRIO_NORMAL },
    { key="hr", spellID=HEALING_RAIN_ID, spellFallback="Healing Rain", textSpellFallback="HEALING RAIN", label="%s", text="* %s *", defaultColor={r=.278,g=.710,b=1.000}, hasTimer=false, yOffset=-60, defaultSound="Shaman: Healing Rain", rank=6, priority=NHA.VOICE_PRIO_NORMAL, noTest=true },
    { key="st", spellID=SURGING_TOTEM_ID, spellFallback="Surging Totem", textSpellFallback="SURGING TOTEM", label="%s", text="* %s *", defaultColor={r=.961,g=.478,b=.878}, hasTimer=false, yOffset=-60, defaultSound="Shaman: Surging Totem", rank=7, priority=NHA.VOICE_PRIO_NORMAL },
    { key="downpour", spellID=DOWNPOUR_CAST_ID, spellFallback="Downpour", textSpellFallback="DOWNPOUR", label="%s", text="* %s *", defaultColor={r=.200,g=.750,b=1.000}, hasTimer=true, timerCycleSec=DOWNPOUR_WINDOW_SEC, yOffset=-90, defaultSound="Shaman: Downpour", rank=5, priority=NHA.VOICE_PRIO_NORMAL, pullMuteExempt=true },
    { key="es", spellID=EARTH_SHIELD_ID, spellFallback="Earth Shield", textSpellFallback="EARTH SHIELD", label="%s", text="* %s *", defaultColor={r=.400,g=.851,b=.400}, hasTimer=false, yOffset=-120, defaultSound="Shaman: Earth Shield", rank=10, priority=NHA.VOICE_PRIO_NORMAL, pullMuteExempt=true },
    { key="ws", spellID=WATER_SHIELD_ID, spellFallback="Water Shield", textSpellFallback="WATER SHIELD", label="%s", text="* %s *", defaultColor={r=.251,g=.651,b=1.000}, hasTimer=false, yOffset=-150, defaultSound="Shaman: Water Shield", rank=11, priority=NHA.VOICE_PRIO_NORMAL, pullMuteExempt=true },
}

local DEFAULTS = NHA.DeriveAlertDefaults(ALERTS, {
    nsEnabled = false,
    hrEnabled = false,
})

local ReadOverrideID = NHA.ReadSpellOverride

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

local esLedger = NHA.GroupAuraLedger:New(nil, {
    spellID = EARTH_SHIELD_ID,
    presenceTable = state,
    presenceKey = "esAlly",
    holderTable = state,
    holderKey = "esAllyHolder",
})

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

local function RetireMissingEarthShieldHolder()
    if not esLedger:OnRosterUpdate() then return end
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
        local groupRes, _, holderGUID = esLedger:ScanGroup()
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
    traceKey="hr", traceSpellIDs={ [HEALING_RAIN_ID] = true },
    extraEvents={"UNIT_AURA", "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_SUCCEEDED", "SPELL_UPDATE_COOLDOWN", "SPELL_UPDATE_CHARGES", "PLAYER_REGEN_ENABLED", "SPELLS_CHANGED", "PLAYER_TALENT_UPDATE", "TRAIT_CONFIG_UPDATED", "PLAYER_SPECIALIZATION_CHANGED"},
    unitEvents={ UNIT_SPELLCAST_SENT = "player", UNIT_SPELLCAST_SUCCEEDED = "player" } }
esLedger.mod = ShamanResto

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
    esLedger:Reset(NHA.CooldownTracker.preserveTrackers == true)
    if NHA.CooldownTracker.preserveTrackers then
        if state.esPresence ~= AURA_ABSENT then state.esPresence = nil end
        if state.wsPresence ~= AURA_ABSENT then state.wsPresence = nil end
        if state.esSelf ~= AURA_ABSENT then state.esSelf = nil end
    else
        state.esPresence = nil
        state.wsPresence = nil
        state.esSelf = nil
    end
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

local function DeferredShieldRefresh()
    ReadShieldSnapshots()
    NHA.ScheduleEvaluate()
end

function ShamanResto:OnEvent(db, event, ...)
    if event == "UNIT_AURA" then
        local unit = ...
        if not NHA.IsRosterUnit(unit) then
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
                esLedger:RecordSent(castGUID, target, EARTH_SHIELD_ID)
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
                local target = esLedger:TakeSentTarget(castGUID, EARTH_SHIELD_ID)
                local kind = ClassifyESTarget(target)
                if kind == "self" then
                    state.esSelf = AURA_PRESENT
                    if state.hasElementalOrbit ~= true then
                        state.esAllyHolder = AA.SafeUnitGUID("player") or AA.HOLDER_UNKNOWN
                    end
                elseif kind == "ally" then
                    state.esAlly = AURA_PRESENT
                    esLedger:RecordHolderFromTarget(target)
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
        NHA.DeferTalentRefresh(self, function()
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

local SHAMAN_TRACKER_KEYS = { "rt", "hst", "ul", "ns", "as", "hr", "st" }
local HERO_IDS_LABEL = string_format("Hero IDs totemic=%d farseer=%d", TOTEMIC_HERO_SPEC_ID, FARSEER_HERO_SPEC_ID)

local function DumpWaveB2State()
    NHA.Msg(string_format("Stormstream: hasStormstream=%s hstStormActive=%s",
        tostring(state.hasStormstream), tostring(state.hstStormActive)))
    NHA.Msg(string_format("Downpour: talented=%s active=%s expire=%s consumed=%s",
        tostring(state.hasDownpourTalent), tostring(state.downpourActive),
        NHA.DiagDump.Format(state.downpourExpire > 0 and (state.downpourExpire - GetTime()) or 0),
        tostring(state.downpourConsumedOverride)))
    NHA.Msg(string_format("Shields: esKnown=%s orbit=%s esPresence=%s esActive=%s wsKnown=%s wsPresence=%s wsActive=%s",
        tostring(state.hasEarthShield), tostring(state.hasElementalOrbit), tostring(state.esPresence),
        tostring(state.esActive), tostring(state.hasWaterShield), tostring(state.wsPresence), tostring(state.wsActive)))
end

ShamanResto.slashCommands = {
    ["spelldump"] = function()
        NHA.DiagDump.DumpSpells("--- NHA Shaman spell dump ---", SPELL_DUMP, state.cooldowns, SHAMAN_TRACKER_KEYS, function()
            NHA.DiagDump.DumpHeroState(HERO_IDS_LABEL)
            DumpWaveB2State()
        end)
    end,
    ["debug"] = function()
        NHA.Msg("|cffffd700Restoration Shaman Debug:|r")
        NHA.DiagDump.DumpHeroState(HERO_IDS_LABEL)
        DumpWaveB2State()
        for _, key in ipairs(SHAMAN_TRACKER_KEYS) do NHA.DiagDump.DumpTracker(state.cooldowns, key) end
    end,
    ["nslog"] = function()
        state.nsCastLogEnabled = not state.nsCastLogEnabled
        NHA.Msg(state.nsCastLogEnabled and "NS cast logging: ON" or "NS cast logging: OFF")
    end,

}

NHA.Perf.Attach(ShamanResto, { "CHARGES", "COOLDOWNS" })
NHA:RegisterSpec("SHAMAN_RESTO", ShamanResto)
