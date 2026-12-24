local NHA = _G.NemHealerAlerts
if not NHA then return end

local issecretvalue = NHA.issecretvalue
local CT = NHA.CooldownTracker
local AH = NHA.AlertHelpers
local Perf = NHA.Perf
local Talents = NHA.Talents

local POM_ID = 41635             -- SpellID, alert label only
local POM_CAST_ID = 33076        -- SpellID
local HW_SERENITY_ID = 2050      -- SpellID
local HW_SANCTIFY_ID = 34861     -- SpellID
local SANCTIFY_NODE_ID = 82631   -- TalentID
local SANCTIFY_ENTRY_ID = 103766 -- EntryID
local ULTIMATE_SERENITY_NODE_ID = 82612
local ULTIMATE_SERENITY_ENTRY_ID = 103745
local ULTIMATE_SERENITY_SPELL_ID = 1246517
local FLASH_HEAL_ID = 2061       -- SpellID
local BENEDICTION_CAST_ID = 1262763 -- SpellID; override on Flash Heal while proc active

-- Cast durations suppress stale evidence while the client commits its update.
-- Only readable charge/cooldown evidence can establish readiness.
local cooldownSet = CT:CreateSet({
    pom = { spellID = POM_CAST_ID, duration = 12, mode = "charge-cap-multi" },
    serenity = { spellID = HW_SERENITY_ID, duration = 45, mode = "charge-cap-multi" },
    sanctify = { spellID = HW_SANCTIFY_ID, duration = 45, mode = "charge-cap-multi" },
})
local cooldowns = cooldownSet.trackers
local castKeys = {
    [POM_CAST_ID] = "pom", [HW_SERENITY_ID] = "serenity", [HW_SANCTIFY_ID] = "sanctify",
}
local state = {
    pomActive = false, pomWasActive = false,
    serenityActive = false, serenityWasActive = false,
    sanctifyActive = false, sanctifyWasActive = false,
    benedictionActive = false, benedictionWasActive = false,
    benedictionConsumedOverride = false,
    cooldowns = cooldowns,
}

local function CheckBenedictionOverride()
    if not (C_Spell and C_Spell.GetOverrideSpell) then return nil end
    local ok, override = pcall(C_Spell.GetOverrideSpell, FLASH_HEAL_ID)
    if not ok or issecretvalue(override) or type(override) ~= "number"
        or override <= 0 or override % 1 ~= 0 then
        return nil
    end
    if override ~= BENEDICTION_CAST_ID then
        state.benedictionConsumedOverride = false
        return false
    end
    if state.benedictionConsumedOverride then return false end
    return true
end

local POM_Y, SERENITY_Y, SANCTIFY_Y, BENEDICTION_Y = 60, 30, 0, -30

local ALERTS = {
    {
        key          = "pom",
        spellID      = POM_ID,
        spellFallback = "Prayer of Mending",
        textSpellFallback = "PRAYER OF MENDING",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 1.000, g = 0.961, b = 0.000 },  -- #FFF500
        hasTimer     = false,
        yOffset      = POM_Y,
        defaultSound = "Priest: Prayer of Mending",
        rank         = 1,
        priority     = NHA.VOICE_PRIO_NORMAL,
    },
    {
        key          = "serenity",
        spellID      = HW_SERENITY_ID,
        spellFallback = "Holy Word: Serenity",
        label        = "%s",
        text         = "* SERENITY *",
        defaultColor = { r = 0.000, g = 1.000, b = 0.878 },  -- #00FFE0
        hasTimer     = false,
        yOffset      = SERENITY_Y,
        defaultSound = "Priest: Serenity",
        rank         = 3,
        priority     = NHA.VOICE_PRIO_HIGH,
    },
    {
        key          = "sanctify",
        spellID      = HW_SANCTIFY_ID,
        spellFallback = "Holy Word: Sanctify",
        label        = "%s",
        text         = "* SANCTIFY *",
        defaultColor = { r = 1.000, g = 0.600, b = 0.000 },  -- #FF9900
        hasTimer     = false,
        yOffset      = SANCTIFY_Y,
        defaultSound = "Priest: Sanctify",
        rank         = 4,
        priority     = NHA.VOICE_PRIO_HIGH,
    },
    {
        key          = "benediction",
        spellID      = BENEDICTION_CAST_ID,
        spellFallback = "Benediction",
        textSpellFallback = "BENEDICTION",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 1.000, g = 0.851, b = 0.353 },  -- #FFD95A
        hasTimer     = false,
        yOffset      = BENEDICTION_Y,
        defaultSound = "Priest: Benediction",
        rank         = 2,
        priority     = NHA.VOICE_PRIO_NORMAL,
        pullMuteExempt = true,
    },
}

-- =============================================================
-- Saved-Variable Defaults
-- =============================================================
local DEFAULTS = {
    pomEnabled            = true,
    pomSoundEnabled       = true,
    pomSoundName          = "Priest: Prayer of Mending",
    serenityEnabled       = true,
    serenitySoundEnabled  = true,
    serenitySoundName     = "Priest: Serenity",
    sanctifyEnabled       = true,
    sanctifySoundEnabled  = true,
    sanctifySoundName     = "Priest: Sanctify",
    benedictionEnabled      = true,
    benedictionSoundEnabled = true,
    benedictionSoundName    = "Priest: Benediction",
    alertColors           = {
        pom         = { r = 1.000, g = 0.961, b = 0.000 },  -- #FFF500
        serenity    = { r = 0.000, g = 1.000, b = 0.878 },  -- #00FFE0
        sanctify    = { r = 1.000, g = 0.600, b = 0.000 },  -- #FF9900
        benediction = { r = 1.000, g = 0.851, b = 0.353 },  -- #FFD95A
    },
}

local PriestHoly = {
    class = "PRIEST", specIndex = 2, specID = 257, specName = "Holy",
    alerts = ALERTS, defaults = DEFAULTS, state = state,
    extraEvents = {
        "UNIT_AURA", "UNIT_SPELLCAST_SUCCEEDED", "SPELL_UPDATE_COOLDOWN",
        "SPELL_UPDATE_CHARGES", "SPELLS_CHANGED",
    },
    unitEvents = { UNIT_AURA = "player", UNIT_SPELLCAST_SUCCEEDED = "player" },
}

-- A solo Evaluate clears gameplay state on every pass; the talent re-probe is not gameplay.
local KEEP_ON_CLEAR = { talents = true }

local function RefreshTalents()
    -- A replacement is a spell-availability rule, independent of charge capacity.
    state.hasUltimateSerenity = Talents.Check(ULTIMATE_SERENITY_NODE_ID,
        ULTIMATE_SERENITY_ENTRY_ID, ULTIMATE_SERENITY_SPELL_ID)
    state.hasSanctify = Talents.Check(SANCTIFY_NODE_ID, SANCTIFY_ENTRY_ID, HW_SANCTIFY_ID)
end

function PriestHoly:ClearAllState()
    NHA.CancelModuleWork(self, KEEP_ON_CLEAR)
    for _, alert in ipairs(ALERTS) do
        state[alert.key .. "Active"] = false
        state[alert.key .. "WasActive"] = false
    end
    state.benedictionConsumedOverride = false
    CT:ResetSet(cooldownSet)
end

function PriestHoly:Evaluate(db)
    Perf.Begin(state)
    for _, alert in ipairs(ALERTS) do
        local key = alert.key
        local ready = false
        if db[key .. "Enabled"] then
            if key == "sanctify" then
                if state.hasUltimateSerenity == true or state.hasSanctify == false then
                    ready = false
                elseif state.hasUltimateSerenity == false and state.hasSanctify == true then
                    ready = CT:IsReady(cooldowns[key])
                else
                    ready = nil
                end
            elseif key == "benediction" then
                ready = CheckBenedictionOverride()
            else
                ready = CT:IsReady(cooldowns[key])
            end
        end
        AH.UpdateReady(state, key, ready)
        Perf.Mark(state, key)
    end
end

function PriestHoly:OnActivate()
    NHA:ResolveAlertSpellNames(ALERTS, C_Spell, issecretvalue)
    RefreshTalents()
    CT:ActivateSet(cooldownSet)
    CT:SeedSet(cooldownSet)
end

function PriestHoly:OnDeactivate()
    NHA.CancelModuleWork(self)
    CT:DeactivateSet(cooldownSet)
end

local function DeferredScheduleEvaluate()
    NHA.ScheduleEvaluate()
end

function PriestHoly:OnEvent(db, event, ...)
    if event == "UNIT_AURA" then
        local unit = ...
        -- Registered for "player" only; a secret unit token is still player.
        if not issecretvalue(unit) and unit ~= "player" then return true, true end
        if not (self._deferredWork and self._deferredWork.auras) then
            NHA.DeferForModule(self, "auras", 0.1, DeferredScheduleEvaluate)
        end
        return true, nil, true
    end

    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        local unit, _, spellID = ...
        if not issecretvalue(unit) and unit ~= "player" then return true, true end
        if issecretvalue(unit) or issecretvalue(spellID) then return true end
        local key = castKeys[spellID]
        if key then
            CT:Arm(cooldowns[key])
            NHA.ScheduleEvaluate()
            NHA.DeferForModule(self, "cast-settle", 0.11, function()
                CT:SeedSet(cooldownSet)
                NHA.ScheduleEvaluate()
            end)
        elseif spellID == BENEDICTION_CAST_ID then
            state.benedictionConsumedOverride = true
            NHA.ScheduleEvaluate()
            NHA.DeferForModule(self, "benediction-settle", 0.11, function()
                NHA.ScheduleEvaluate()
            end)
        end
        return true
    end

    if event == "PLAYER_ENTERING_WORLD" or event == "PLAYER_TALENT_UPDATE"
        or event == "PLAYER_SPECIALIZATION_CHANGED" or event == "TRAIT_CONFIG_UPDATED"
        or event == "SPELLS_CHANGED" then
        RefreshTalents()
        CT:SeedSet(cooldownSet)
        NHA.DeferForModule(self, "talents", 0.5, function()
            RefreshTalents()
            CT:SeedSet(cooldownSet)
            NHA.ScheduleEvaluate()
        end)
        NHA.ScheduleEvaluate()
        return true
    end

    if event == "SPELL_UPDATE_COOLDOWN" or event == "SPELL_UPDATE_CHARGES"
        or event == "PLAYER_REGEN_ENABLED" then
        CT:SeedSet(cooldownSet)
        NHA.ScheduleEvaluate()
        return true
    end
    return false
end

PriestHoly.slashCommands = {
    ["debug"] = function()
        NHA.Msg("|cffffd700Holy Priest Debug:|r")
        NHA.Msg("  Ultimate Serenity: " .. tostring(state.hasUltimateSerenity))
        for _, alert in ipairs(ALERTS) do
            local tracker = cooldowns[alert.key]
            if alert.key == "benediction" then
                NHA.Msg(string.format("  benediction: active=%s override=%s consumed=%s",
                    tostring(state.benedictionActive), tostring(CheckBenedictionOverride()),
                    tostring(state.benedictionConsumedOverride)))
            elseif tracker then
                NHA.Msg(string.format("  %s: active=%s known=%s charges=%s/%s",
                    alert.key, tostring(state[alert.key .. "Active"]), tostring(tracker.known),
                    tostring(tracker.currentCharges), tostring(tracker.maxCharges)))
            else
                NHA.Msg(string.format("  %s: active=%s tracker=none",
                    alert.key, tostring(state[alert.key .. "Active"])))
            end
        end
    end,
}
Perf.Attach(PriestHoly, { "pom", "serenity", "sanctify", "benediction" })
NHA:RegisterSpec("PRIEST_HOLY", PriestHoly)
