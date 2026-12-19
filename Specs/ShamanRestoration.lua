local NHA = _G.NemHealerAlerts
if not NHA then return end

local pairs, ipairs = pairs, ipairs
local string_format = string.format
local GetTime = GetTime
local UnitAffectingCombat = UnitAffectingCombat
local C_Spell = C_Spell
local C_ClassTalents = C_ClassTalents
local issecretvalue = NHA.issecretvalue

local RIPTIDE_ID = 61295 -- SpellID
local HEALING_STREAM_ID = 5394 -- SpellID
local STORMSTREAM_TALENT_R1_ID = 1267016 -- SpellID; reference only: Riptide 6% upgrade proc
local UNLEASH_LIFE_ID = 73685 -- SpellID
local NATURES_SWIFTNESS_ID = 378081 -- SpellID
local NATURES_SWIFTNESS_NODE_ID = 103620 -- TalentID
local NATURES_SWIFTNESS_ENTRY_ID = 127899 -- EntryID
local ANCESTRAL_SWIFTNESS_ID = 443454 -- SpellID
local HEALING_RAIN_ID = 73920 -- SpellID
local HEALING_RAIN_NODE_ID = 81040 -- TalentID
local HEALING_RAIN_ENTRY_ID = 101923 -- EntryID
local SURGING_TOTEM_ID = 444995 -- SpellID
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
    hasTotemic = false, hasFarseer = false, hasStormstream = false,
    rtWasActive = false, ulWasActive = false, nsWasActive = false, asWasActive = false, hrWasActive = false, stWasActive = false,
    nsCastLogEnabled = false,
    cooldowns = {},
}

local COOLDOWNS = {
    rt = { spellID = RIPTIDE_ID, duration = RIPTIDE_BASE_CD, chargeCapped = true },
    hst = { spellID = HEALING_STREAM_ID, duration = HST_BASE_CD, chargeCapped = true },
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
    { key="rt", spellID=RIPTIDE_ID, spellFallback="Riptide", textSpellFallback="RIPTIDE", label="%s", text="* %s *", defaultColor={r=.133,g=.827,b=.902}, hasTimer=false, yOffset=50, defaultSound="Shaman: Riptide", rank=1, priority=NHA.VOICE_PRIO_CRITICAL },
    { key="hst", spellID=HEALING_STREAM_ID, spellFallback="Healing Stream Totem", textSpellFallback="HEALING STREAM TOTEM", label="%s", text="* %s *", defaultColor={r=.231,g=.510,b=.965}, hasTimer=false, yOffset=25, defaultSound="Shaman: Healing Stream Totem", rank=2, priority=NHA.VOICE_PRIO_HIGH, noTest=true },
    { key="hstStorm", spellID=STORMSTREAM_TALENT_R1_ID, spellFallback="Stormstream Totem", textSpellFallback="STORMSTREAM TOTEM", label="%s", text="* %s *", defaultColor={r=.545,g=.361,b=.965}, hasTimer=false, yOffset=25, defaultSound="Shaman: Stormstream Totem", rank=3, priority=NHA.VOICE_PRIO_HIGH },
    { key="ul", spellID=UNLEASH_LIFE_ID, spellFallback="Unleash Life", textSpellFallback="UNLEASH LIFE", label="%s", text="* %s *", defaultColor={r=.133,g=.773,b=.369}, hasTimer=false, yOffset=0, defaultSound="Shaman: Unleash Life", rank=4, priority=NHA.VOICE_PRIO_HIGH },
    { key="ns", spellID=NATURES_SWIFTNESS_ID, spellFallback="Nature's Swiftness", textSpellFallback="NATURE'S SWIFTNESS", label="%s", text="* %s *", defaultColor={r=.796,g=1.000,b=.302}, hasTimer=false, yOffset=-25, defaultSound="Shaman: Nature's Swiftness", rank=7, priority=NHA.VOICE_PRIO_NORMAL, noTest=true },
    { key="as", spellID=ANCESTRAL_SWIFTNESS_ID, spellFallback="Ancestral Swiftness", textSpellFallback="ANCESTRAL SWIFTNESS", label="%s", text="* %s *", defaultColor={r=1.000,g=.624,b=.110}, hasTimer=false, yOffset=-25, defaultSound="Shaman: Ancestral Swiftness", rank=8, priority=NHA.VOICE_PRIO_NORMAL },
    { key="hr", spellID=HEALING_RAIN_ID, spellFallback="Healing Rain", textSpellFallback="HEALING RAIN", label="%s", text="* %s *", defaultColor={r=.102,g=.596,b=.945}, hasTimer=false, yOffset=-50, defaultSound="Shaman: Healing Rain", rank=5, priority=NHA.VOICE_PRIO_HIGH, noTest=true },
    { key="st", spellID=SURGING_TOTEM_ID, spellFallback="Surging Totem", textSpellFallback="SURGING TOTEM", label="%s", text="* %s *", defaultColor={r=.851,g=.251,b=.745}, hasTimer=false, yOffset=-50, defaultSound="Shaman: Surging Totem", rank=6, priority=NHA.VOICE_PRIO_HIGH },
}

local DEFAULTS = { rtEnabled=true, rtSoundEnabled=true, rtSoundName="Shaman: Riptide",
    hstEnabled=true, hstSoundEnabled=true, hstSoundName="Shaman: Healing Stream Totem", hstStormEnabled=true, hstStormSoundEnabled=true, hstStormSoundName="Shaman: Stormstream Totem", ulEnabled=true, ulSoundEnabled=true, ulSoundName="Shaman: Unleash Life",
    nsEnabled=true, nsSoundEnabled=true, nsSoundName="Shaman: Nature's Swiftness", asEnabled=true, asSoundEnabled=true, asSoundName="Shaman: Ancestral Swiftness",
    hrEnabled=true, hrSoundEnabled=true, hrSoundName="Shaman: Healing Rain", stEnabled=true, stSoundEnabled=true, stSoundName="Shaman: Surging Totem" }

local function RefreshHeroFlags()
    -- Standalone talent: use the override-aware spellbook query, not a blanket
    -- IsPlayerSpell gate on hero replacements such as Surging Totem.
    state.hasUnleashLife = NHA.IsKnownSpell(UNLEASH_LIFE_ID)
    state.hasNaturesSwiftness = NHA.Talents.Check(
        NATURES_SWIFTNESS_NODE_ID, NATURES_SWIFTNESS_ENTRY_ID, NATURES_SWIFTNESS_ID)
    state.hasHealingRain = NHA.Talents.Check(
        HEALING_RAIN_NODE_ID, HEALING_RAIN_ENTRY_ID, HEALING_RAIN_ID)
    local activeHero = NHA.Talents.ActiveHero()
    state.hasFarseer, state.hasTotemic = nil, nil
    if activeHero ~= nil then
        state.hasFarseer = activeHero == FARSEER_HERO_SPEC_ID
        state.hasTotemic = activeHero == TOTEMIC_HERO_SPEC_ID
    end
end

local function SyncStormstreamFlag()
    local maximum = state.cooldowns.hst.observedMaxCharges
    state.hasStormstream = nil
    if maximum ~= nil then state.hasStormstream = maximum >= 3 end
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
    extraEvents={"UNIT_SPELLCAST_SUCCEEDED", "SPELL_UPDATE_COOLDOWN", "SPELL_UPDATE_CHARGES", "PLAYER_REGEN_ENABLED", "SPELLS_CHANGED", "PLAYER_TALENT_UPDATE", "TRAIT_CONFIG_UPDATED", "PLAYER_SPECIALIZATION_CHANGED"},
    unitEvents={ UNIT_SPELLCAST_SUCCEEDED = "player" } }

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
    NHA.Perf.Mark(state, "COOLDOWNS")
end

function ShamanResto:OnActivate()
    NHA:ResolveAlertSpellNames(ALERTS, C_Spell, issecretvalue)
    RefreshHeroFlags()
    NHA.CooldownTracker:ActivateSet(cooldownSet)
    SeedCooldowns()
end

function ShamanResto:OnDeactivate()
    NHA.CancelModuleWork(self)
    NHA.CooldownTracker:DeactivateSet(cooldownSet)
end

function ShamanResto:OnEvent(db, event, ...)
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        local unit, _, spellID = ...
        if not issecretvalue(unit) and unit ~= "player" then return true, true end
        if issecretvalue(unit) or issecretvalue(spellID) then return true end
        if unit == "player" then
            local matchedKey
            for key, tracker in pairs(state.cooldowns) do
                if spellID == tracker.spellID or ((key == "hr" or key == "st") and (spellID == HEALING_RAIN_ID or spellID == SURGING_TOTEM_ID)) then
                    matchedKey = key
                    NHA.CooldownTracker:Arm(tracker)
                end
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
        NHA.ScheduleEvaluate()
        return true
    end
    if event == "PLAYER_TALENT_UPDATE" or event == "TRAIT_CONFIG_UPDATED" or event == "PLAYER_SPECIALIZATION_CHANGED" then
        state.hasUnleashLife = nil
        state.hasNaturesSwiftness, state.hasHealingRain = nil, nil
        state.hasFarseer, state.hasTotemic = nil, nil
        NHA.DeferForModule(self, "talents", 0.5, function()
            RefreshHeroFlags()
            SeedCooldowns()
            NHA.ScheduleEvaluate()
        end)
    end
    return false
end

local SPELL_DUMP = {
    { name = "RIPTIDE_ID", id = RIPTIDE_ID, base = RIPTIDE_BASE_CD, charges = true },
    { name = "HEALING_STREAM_ID", id = HEALING_STREAM_ID, base = HST_BASE_CD, charges = true },
    { name = "UNLEASH_LIFE_ID", id = UNLEASH_LIFE_ID, base = UNLEASH_LIFE_BASE_CD },
    { name = "NATURES_SWIFTNESS_ID", id = NATURES_SWIFTNESS_ID, base = NATURES_SWIFTNESS_BASE_CD },
    { name = "ANCESTRAL_SWIFTNESS_ID", id = ANCESTRAL_SWIFTNESS_ID, base = ANCESTRAL_SWIFTNESS_BASE_CD },
    { name = "HEALING_RAIN_ID", id = HEALING_RAIN_ID, base = HEALING_RAIN_BASE_CD },
    { name = "SURGING_TOTEM_ID", id = SURGING_TOTEM_ID, cooldownSpellID = HEALING_RAIN_ID, base = SURGING_TOTEM_BASE_CD },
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

ShamanResto.slashCommands = {
    ["spelldump"] = function()
        NHA.Msg("--- NHA Shaman spell dump ---")
        local combatOK, inCombat = pcall(UnitAffectingCombat, "player")
        if combatOK and DumpSafeValue(inCombat) then NHA.Msg("Combat=YES; rerun out of combat") end
        for _, entry in ipairs(SPELL_DUMP) do DumpSpell(entry) end
        DumpHeroState()
        for _, key in ipairs({ "rt", "hst", "ul", "ns", "as", "hr", "st" }) do DumpCooldownTracker(key) end
    end,
    ["nslog"] = function()
        state.nsCastLogEnabled = not state.nsCastLogEnabled
        NHA.Msg(state.nsCastLogEnabled and "NS cast logging: ON" or "NS cast logging: OFF")
    end,

}

NHA.Perf.Attach(ShamanResto, { "CHARGES", "COOLDOWNS" })
NHA:RegisterSpec("SHAMAN_RESTO", ShamanResto)
