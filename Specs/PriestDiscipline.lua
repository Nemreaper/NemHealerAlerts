local NHA = _G.NemHealerAlerts
if not NHA then return end

local issecretvalue = NHA.issecretvalue
local CT = NHA.CooldownTracker
local AH = NHA.AlertHelpers
local Perf = NHA.Perf

local VOID_SHIELD_ID = 1253593   -- SpellID
local PWS_ID = 17               -- SpellID
local PENANCE_ID = 47540        -- SpellID
local POWER_WORD_RADIANCE_ID = 194509 -- SpellID
local MIND_BLAST_ID = 8092       -- SpellID
local ENTROPIC_RIFT_ID = 447444  -- SpellID
local ENTROPIC_RIFT_DURATION = 8
local VOID_BLAST_IDS = { [450983] = true, [450404] = true, [450405] = true } -- SpellIDs; Void Blast overrides
local DARKENING_HORIZON_NODE = 94695   -- TalentID
local DARKENING_HORIZON_ENTRY = 125982 -- EntryID
local DARKENING_HORIZON_SPELL = 449912 -- SpellID; Void Blast extends Entropic Rift +1s up to +3s
local DARKENING_HORIZON_MAX_EXT = 3
local VOIDWEAVER_SUBTREE_ID = 18
local PWS_NORMAL_ICONS = { [135940] = true }

local cooldownSet = CT:CreateSet({
    pws = { spellID = PWS_ID, duration = 7.5 },
    pen = { spellID = PENANCE_ID, duration = 9, mode = "charge-cap-multi" },
    pwr = { spellID = POWER_WORD_RADIANCE_ID, duration = 18, mode = "charge-cap-multi" },
    mb = { spellID = MIND_BLAST_ID, duration = 28 },
})
local cooldowns = cooldownSet.trackers
local castKeys = {
    [PWS_ID] = "pws", [VOID_SHIELD_ID] = "pws", [PENANCE_ID] = "pen",
    [POWER_WORD_RADIANCE_ID] = "pwr", [MIND_BLAST_ID] = "mb",
}
local state = {
    vsActive = false, vsWasActive = false,
    pwsActive = false, pwsWasActive = false,
    penActive = false, penWasActive = false,
    pwrActive = false, pwrWasActive = false,
    mbActive = false, mbWasActive = false,
    riftActive = false, riftWasActive = false, riftProcPending = false, riftExpire = 0,
    riftExtensions = 0, hasDarkeningHorizon = nil,
    cooldowns = cooldowns,
}

-- The proven texture proxy distinguishes the upgrade without reading an aura.
-- A missing, failed, or protected read cannot mean that the proc was consumed.
local function CheckVoidShieldProc()
    if not (C_Spell and C_Spell.GetSpellTexture) then return nil end
    local ok, texture = pcall(C_Spell.GetSpellTexture, PWS_ID)
    if not ok or issecretvalue(texture) then return nil end
    if type(texture) ~= "number" and type(texture) ~= "string" then return nil end
    return not PWS_NORMAL_ICONS[texture]
end

local function RefreshTalents()
    local hero = NHA.Talents.ActiveHero()
    state.hasVoidweaverTalent = hero ~= nil and hero == VOIDWEAVER_SUBTREE_ID or nil
    if hero ~= nil and hero ~= VOIDWEAVER_SUBTREE_ID then state.hasVoidweaverTalent = false end
    state.hasDarkeningHorizon = NHA.Talents.Check(
        DARKENING_HORIZON_NODE, DARKENING_HORIZON_ENTRY, DARKENING_HORIZON_SPELL)
end

local VS_Y   =  30    -- Cast Void Shield (shares axis with PW:S — mutually exclusive)
local PWS_Y  =  30    -- Power Word: Shield (shares axis with Void Shield)
local PEN_Y  =   0    -- Penance (at its charge cap)
local PWR_Y  = -30    -- PW: Radiance (at its charge cap)
local MB_Y   = -60    -- Mind Blast (Voidweaver-gated)
local RIFT_Y = -90    -- Entropic Rift Active (Voidweaver)

local ALERTS = {
    {
        key          = "vs",
        spellID      = VOID_SHIELD_ID,
        spellFallback = "Void Shield",
        textSpellFallback = "VOID SHIELD",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 0.816, g = 0.502, b = 1.000 },  -- #D080FF calibrated void purple
        hasTimer     = false,
        yOffset      = VS_Y,
        defaultSound = "Priest: Void Shield",
        rank         = 1,
        priority     = NHA.VOICE_PRIO_NORMAL,
        pullMuteExempt = true,
    },
    {
        key          = "pws",
        spellID      = PWS_ID,
        spellFallback = "Power Word: Shield",
        textSpellFallback = "POWER WORD: SHIELD",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 1.000, g = 1.000, b = 1.000 },  -- White (Priest class color)
        hasTimer     = false,
        yOffset      = PWS_Y,
        defaultSound = "Priest: Power Word Shield",
        rank         = 2,
        priority     = NHA.VOICE_PRIO_NORMAL,
        noTest       = true,  -- shares Void Shield's axis; hidden in test mode so they don't overlap
    },
    {
        key          = "pen",
        spellID      = PENANCE_ID,
        spellFallback = "Penance",
        textSpellFallback = "PENANCE",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 0.055, g = 1.000, b = 0.973 },  -- #0EFFF8
        hasTimer     = false,
        yOffset      = PEN_Y,
        defaultSound = "Priest: Penance",
        rank         = 3,
        priority     = NHA.VOICE_PRIO_NORMAL,
    },
    {
        key          = "pwr",
        spellID      = POWER_WORD_RADIANCE_ID,
        spellFallback = "Power Word: Radiance",
        textSpellFallback = "POWER WORD: RADIANCE",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 1.000, g = 0.855, b = 0.224 },  -- #FFDA39
        hasTimer     = false,
        yOffset      = PWR_Y,
        defaultSound = "Priest: Radiance",
        rank         = 4,
        priority     = NHA.VOICE_PRIO_NORMAL,
    },
    {
        key          = "mb",
        spellID      = MIND_BLAST_ID,
        spellFallback = "Mind Blast",
        textSpellFallback = "MIND BLAST",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 0.745, g = 0.580, b = 1.000 },  -- #BE94FF
        hasTimer     = false,
        yOffset      = MB_Y,
        defaultSound = "Priest: Mind Blast",
        rank         = 5,
        priority     = NHA.VOICE_PRIO_NORMAL,
    },
    {
        key          = "rift",
        spellID      = ENTROPIC_RIFT_ID,
        spellFallback = "Entropic Rift",
        label        = "%s Active",
        text         = "* RIFT OPEN *",
        defaultColor = { r = 0.702, g = 0.533, b = 1.000 },  -- #B388FF
        hasTimer     = true,
        inlineTimerField = "riftExpire",
        timerCycleSec = ENTROPIC_RIFT_DURATION,
        yOffset      = RIFT_Y,
        defaultSound = "Priest: Entropic Rift",
        rank         = 6,
        priority     = NHA.VOICE_PRIO_LOW,
        pullMuteExempt = true,
    },
}

-- =============================================================
-- Saved-Variable Defaults
-- =============================================================
local DEFAULTS = {
    vsEnabled            = true,
    vsSoundEnabled       = true,
    vsSoundName          = "Priest: Void Shield",
    pwsEnabled           = true,
    pwsSoundEnabled      = true,
    pwsSoundName         = "Priest: Power Word Shield",
    penEnabled           = true,
    penSoundEnabled      = true,
    penSoundName         = "Priest: Penance",
    pwrEnabled           = true,
    pwrSoundEnabled      = true,
    pwrSoundName         = "Priest: Radiance",
    mbEnabled            = true,
    mbSoundEnabled       = true,
    mbSoundName          = "Priest: Mind Blast",
    riftEnabled          = true,
    riftSoundEnabled     = false,
    riftSoundName        = "Priest: Entropic Rift",
    riftTimerShown       = true,
    alertColors          = {
        vs   = { r = 0.816, g = 0.502, b = 1.000 },  -- #D080FF
        pws  = { r = 1.000, g = 1.000, b = 1.000 },
        pen  = { r = 0.055, g = 1.000, b = 0.973 },  -- #0EFFF8
        pwr  = { r = 1.000, g = 0.855, b = 0.224 },  -- #FFDA39
        mb   = { r = 0.745, g = 0.580, b = 1.000 },  -- #BE94FF
        rift = { r = 0.702, g = 0.533, b = 1.000 },  -- #B388FF
    },
}

local PriestDisc = {
    class = "PRIEST", specIndex = 1, specID = 256, specName = "Discipline",
    alerts = ALERTS, defaults = DEFAULTS, state = state,
    extraEvents = {
        "UNIT_AURA", "UNIT_SPELLCAST_SUCCEEDED", "SPELL_UPDATE_COOLDOWN",
        "SPELL_UPDATE_CHARGES", "SPELLS_CHANGED",
    },
    unitEvents = { UNIT_AURA = "player", UNIT_SPELLCAST_SUCCEEDED = "player" },
}

-- A solo Evaluate clears gameplay state on every pass; the talent re-probe is not gameplay.
local KEEP_ON_CLEAR = { talents = true }

function PriestDisc:ClearAllState()
    NHA.CancelModuleWork(self, KEEP_ON_CLEAR)
    for _, alert in ipairs(ALERTS) do
        state[alert.key .. "Active"] = false
        state[alert.key .. "WasActive"] = false
    end
    state.riftProcPending = false
    state.riftExpire = 0
    state.riftExtensions = 0
    CT:ResetSet(cooldownSet)
end

function PriestDisc:Evaluate(db)
    Perf.Begin(state)
    local pwsReady = CT:IsReady(cooldowns.pws)
    local proc = false
    if pwsReady == true then
        proc = CheckVoidShieldProc()
    elseif pwsReady == nil then
        proc = nil
    end
    local vsReady = false
    if db.vsEnabled then vsReady = proc end
    AH.UpdateReady(state, "vs", vsReady)

    local shieldReady = false
    if db.pwsEnabled then
        if pwsReady == nil or (pwsReady == true and proc == nil) then
            shieldReady = nil
        else
            shieldReady = pwsReady == true and proc == false
        end
    end
    AH.UpdateReady(state, "pws", shieldReady)
    Perf.Mark(state, "SHIELD")

    for _, key in ipairs({ "pen", "pwr", "mb" }) do
        local ready = false
        if db[key .. "Enabled"] then
            if key == "mb" and state.hasVoidweaverTalent ~= true then
                if state.hasVoidweaverTalent == nil then ready = nil end
            else
                ready = CT:IsReady(cooldowns[key])
            end
        end
        AH.UpdateReady(state, key, ready)
    end
    Perf.Mark(state, "COOLDOWNS")

    if state.riftProcPending and GetTime() >= state.riftExpire then
        state.riftProcPending = false
    end
    local riftReady = false
    if db.riftEnabled then
        if state.hasVoidweaverTalent == nil then
            riftReady = nil
        else
            riftReady = state.hasVoidweaverTalent and state.riftProcPending
        end
    end
    AH.UpdateReady(state, "rift", riftReady)
    Perf.Mark(state, "RIFT")
end

function PriestDisc:OnActivate()
    NHA:ResolveAlertSpellNames(ALERTS, C_Spell, issecretvalue)
    RefreshTalents()
    CT:ActivateSet(cooldownSet)
    CT:SeedSet(cooldownSet)
end

function PriestDisc:OnDeactivate()
    NHA.CancelModuleWork(self)
    CT:DeactivateSet(cooldownSet)
end

local function DeferredScheduleEvaluate()
    NHA.ScheduleEvaluate()
end

function PriestDisc:OnEvent(db, event, ...)
    if event == "UNIT_AURA" then
        local unit = ...
        -- Registered for "player" only; a secret unit token is still player.
        if not issecretvalue(unit) and unit ~= "player" then return true, true end
        if not (self._deferredWork and self._deferredWork["texture-settle"]) then
            NHA.DeferForModule(self, "texture-settle", 0.1, DeferredScheduleEvaluate)
        end
        return true, nil, true
    end
    if event == "GROUP_ROSTER_UPDATE" then return true end

    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        local unit, _, spellID = ...
        if not issecretvalue(unit) and unit ~= "player" then return true, true end
        if issecretvalue(unit) or issecretvalue(spellID) then return true end
        local key = castKeys[spellID]
        if key then
            -- This records an observed cast, never a presentation/proc transition.
            CT:Arm(cooldowns[key])
            NHA.ScheduleEvaluate()
            NHA.DeferForModule(self, "cast-settle", 0.11, function()
                CT:SeedSet(cooldownSet)
                NHA.ScheduleEvaluate()
            end)
        end
        if spellID == MIND_BLAST_ID and state.hasVoidweaverTalent == true then
            state.riftProcPending = true
            state.riftExtensions = 0
            state.riftExpire = GetTime() + ENTROPIC_RIFT_DURATION
            NHA.DeferForModule(self, "rift-expiry", ENTROPIC_RIFT_DURATION + 0.05, function()
                NHA.ScheduleEvaluate()
            end)
        elseif VOID_BLAST_IDS[spellID] and state.riftProcPending
            and state.hasDarkeningHorizon == true
            and state.riftExtensions < DARKENING_HORIZON_MAX_EXT
            and state.riftExpire > GetTime() then
            state.riftExtensions = state.riftExtensions + 1
            state.riftExpire = state.riftExpire + 1
            local remaining = state.riftExpire - GetTime()
            if remaining > 0 then
                NHA.DeferForModule(self, "rift-expiry", remaining + 0.05, function()
                    NHA.ScheduleEvaluate()
                end)
            end
            NHA.ScheduleEvaluate()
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

PriestDisc.slashCommands = {
    ["debug"] = function()
        NHA.Msg("|cffffd700Discipline Priest Debug:|r")
        NHA.Msg("  Voidweaver: " .. tostring(state.hasVoidweaverTalent))
        NHA.Msg("  Void Shield proxy: " .. tostring(CheckVoidShieldProc()))
        for key, tracker in pairs(cooldowns) do
            NHA.Msg(string.format("  %s: active=%s known=%s charges=%s/%s",
                key, tostring(state[key .. "Active"]), tostring(tracker.known),
                tostring(tracker.currentCharges), tostring(tracker.maxCharges)))
        end
        NHA.Msg("  Rift cast expiry: " .. tostring(state.riftExpire)
            .. ", extensions: " .. tostring(state.riftExtensions)
            .. ", Darkening Horizon: " .. tostring(state.hasDarkeningHorizon))
    end,
}
Perf.Attach(PriestDisc, { "SHIELD", "COOLDOWNS", "RIFT" })
NHA:RegisterSpec("PRIEST_DISC", PriestDisc)
