local NHA = _G.NemHealerAlerts
if not NHA then return end

local string_format       = string.format
local GetTime             = GetTime
local issecretvalue       = NHA.issecretvalue

-- =============================================================
-- Spell / Aura IDs
-- =============================================================
local RENEWING_MIST_ID       = 119611   -- SpellID
local RENEWING_MIST_CAST_ID  = 115151   -- SpellID

local RISING_SUN_KICK_ID     = 107428   -- SpellID, the base kick
local RUSHING_WIND_KICK_ID   = 467307   -- SpellID, the talent that replaces the base kick

local THUNDER_FOCUS_TEA_ID         = 116680  -- SpellID
local TFT_BASE_CD_SEC              = 30.0

local state, cooldownSet, cooldowns

-- =============================================================
-- Talent Checks
-- =============================================================
local function ReadOverrideOf(spellID)
    local query = (C_Spell and C_Spell.GetOverrideSpell)
        or (C_SpellBook and C_SpellBook.FindSpellOverrideByID)
    if type(query) ~= "function" then return nil end
    local ok, overrideID = pcall(query, spellID, nil, true)
    if not ok or overrideID == nil or issecretvalue(overrideID) then return nil end
    return overrideID
end

-- A readable base override proves the base kick. A failed query cannot do so.
local function CheckRushingWindKickTalent()
    local override = ReadOverrideOf(RISING_SUN_KICK_ID)
    if override == RUSHING_WIND_KICK_ID then return true end
    if override == RISING_SUN_KICK_ID then return false end
    if NHA.IsKnownSpell(RUSHING_WIND_KICK_ID) == true then return true end
    return nil
end

-- =============================================================
-- Module State
-- =============================================================
state = {
    rmcapActive          = false,
    rmcapWasActive       = false,
    kickVariant          = nil,
    hasRushingWindKick   = nil,
    rskActive            = false,
    rskWasActive         = false,
    rwkActive            = false,
    rwkWasActive         = false,
    tftActive            = false,
    tftWasActive         = false,
    tftLastCastAt        = 0,
}

-- =============================================================
-- Thunder Focus Tea Cooldown
-- =============================================================
local function GetTFTCooldownDuration()
    return cooldowns and cooldowns.tft.duration or TFT_BASE_CD_SEC
end

-- A cast uses this suppression window only when the live cooldown cannot be read.
local KICK_BASE_CD_SEC = 10

local MONK_COOLDOWNS = {
    tft = {
        spellID = THUNDER_FOCUS_TEA_ID,
        duration = TFT_BASE_CD_SEC,
        mode = "charge-cap-multi",
    },
    rmcap = {
        spellID = RENEWING_MIST_CAST_ID,
        duration = 9,
        mode = "charge-cap",
    },
    -- One tracker for one logical cooldown. Which spell it points at is decided by the talent.
    kick = {
        spellID = RISING_SUN_KICK_ID,
        duration = KICK_BASE_CD_SEC,
        mode = "spell-ready",
    },
}

cooldownSet = NHA.CooldownTracker:CreateSet(MONK_COOLDOWNS)
cooldowns = cooldownSet.trackers
state.cooldowns = cooldowns

-- Points the one kick tracker at whichever kick the player actually has. The replacement is an
-- override, so its own ID can come back with no cooldown record at all; the base ID is kept as
-- the fallback start for exactly that case. Returns true when the axis changed hands.
local function ApplyKickVariant()
    local previous = state.kickVariant
    local tracker  = cooldowns.kick
    state.hasRushingWindKick = CheckRushingWindKickTalent()

    if state.hasRushingWindKick == true then
        state.kickVariant               = "rwk"
        tracker.cooldownSpellID         = RUSHING_WIND_KICK_ID
        tracker.fallbackCooldownSpellID = RISING_SUN_KICK_ID
    elseif state.hasRushingWindKick == false then
        state.kickVariant               = "rsk"
        tracker.cooldownSpellID         = RISING_SUN_KICK_ID
        tracker.fallbackCooldownSpellID = nil
    else
        state.kickVariant = nil
    end

    return state.kickVariant ~= previous

end

local function SeedCooldowns()
    NHA.CooldownTracker:SeedSet(cooldownSet)
end

-- =============================================================
-- No aura reads
-- =============================================================
-- The omission is the design. On 12.1 every aura read on a party member is closed in combat, so
-- the Enveloping Mist alert asked the exact question combat refuses to answer and had gone quiet
-- whenever it mattered. Removing it took the Soothing Mist target tracking with it.
--
-- What is left reads spell cooldowns and charge counts, which combat does not close. Do not add
-- an aura read back into this spec.

-- =============================================================
-- Alert Definitions
-- =============================================================
-- The two kick rows share one y position on purpose: they are one cooldown wearing two names,
-- and exactly one of them can ever be lit, so they can never collide.
local KICK_Y  = 30
local TFT_Y   =  0
local RMCAP_Y = -30

local ALERTS = {
    {
        key          = "rwk",
        spellID      = RUSHING_WIND_KICK_ID,
        spellFallback = "Rushing Wind Kick",
        textSpellFallback = "RUSHING WIND KICK",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 0.600, g = 0.949, b = 0.780 },  -- #99F2C7
        hasTimer     = false,
        yOffset      = KICK_Y,
        defaultSound = "Monk: Rushing Wind Kick",
        rank         = 2,
        priority     = NHA.VOICE_PRIO_NORMAL,
        trackerKey   = "kick",
    },
    {
        key          = "rsk",
        spellID      = RISING_SUN_KICK_ID,
        spellFallback = "Rising Sun Kick",
        textSpellFallback = "RISING SUN KICK",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 1.000, g = 0.784, b = 0.365 },  -- #FFC85D
        hasTimer     = false,
        yOffset      = KICK_Y,
        defaultSound = "Monk: Rising Sun Kick",
        rank         = 3,
        priority     = NHA.VOICE_PRIO_NORMAL,
        trackerKey   = "kick",
        -- Test mode lights every alert at once, and these two share a line. Only the
        -- replacement is shown there, so the pair cannot draw on top of each other.
        noTest       = true,
    },
    {
        key          = "tft",
        spellID      = THUNDER_FOCUS_TEA_ID,
        spellFallback = "Thunder Focus Tea",
        textSpellFallback = "THUNDER FOCUS TEA",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 0.298, g = 0.749, b = 1.000 },  -- #4CBFFF
        hasTimer     = false,
        yOffset      = TFT_Y,
        defaultSound = "Monk: Thunder Focus Tea",
        rank         = 1,
        priority     = NHA.VOICE_PRIO_HIGH,
    },
    {
        key          = "rmcap",
        spellID      = RENEWING_MIST_ID,
        spellFallback = "Renewing Mist",
        textSpellFallback = "RENEWING MIST",
        label        = "%s",
        text         = "* %s *",
        defaultColor = { r = 0.000, g = 0.820, b = 1.000 },
        hasTimer     = false,
        yOffset      = RMCAP_Y,
        defaultSound = "Monk: Renewing Mist",
        rank         = 4,
        priority     = NHA.VOICE_PRIO_CRITICAL,
    },
}

-- =============================================================
-- Saved-Variable Defaults
-- =============================================================
local DEFAULTS = {
    rwkEnabled           = true,
    rwkSoundEnabled      = true,
    rwkSoundName         = "Monk: Rushing Wind Kick",
    rskEnabled           = true,
    rskSoundEnabled      = true,
    rskSoundName         = "Monk: Rising Sun Kick",
    tftEnabled           = true,
    tftSoundEnabled      = true,
    tftSoundName         = "Monk: Thunder Focus Tea",
    rmcapEnabled         = true,
    rmcapSoundEnabled    = true,
    rmcapSoundName       = "Monk: Renewing Mist",
    alertColors          = {
        rwk      = { r = 0.600, g = 0.949, b = 0.780 },  -- #99F2C7
        rsk      = { r = 1.000, g = 0.784, b = 0.365 },  -- #FFC85D
        tft      = { r = 0.298, g = 0.749, b = 1.000 },  -- #4CBFFF
        rmcap    = { r = 0.000, g = 0.820, b = 1.000 },
    },
}

-- =============================================================
-- Module Table
-- =============================================================
local MonkMW = {
    class     = "MONK",
    specIndex = 2,
    specID    = 270,
    specName  = "Mistweaver",
    alerts    = ALERTS,
    defaults  = DEFAULTS,
    state     = state,

    extraEvents = {
        "UNIT_SPELLCAST_SUCCEEDED",
        "SPELL_UPDATE_CHARGES",
        "SPELL_UPDATE_COOLDOWN",
        "SPELLS_CHANGED",
        "PLAYER_TALENT_UPDATE",
        "TRAIT_CONFIG_UPDATED",
    },
    unitEvents = { UNIT_SPELLCAST_SUCCEEDED = "player" },
}

-- A solo Evaluate clears gameplay state on every pass; the talent re-probe is not gameplay.
local KEEP_ON_CLEAR = { talents = true }

-- =============================================================
-- ClearAllState
-- =============================================================
function MonkMW:ClearAllState()
    NHA.CancelModuleWork(self, KEEP_ON_CLEAR)
    state.rmcapWasActive = false
    state.rmcapActive       = false
    state.rskActive         = false
    state.rskWasActive      = false
    state.rwkActive         = false
    state.rwkWasActive      = false
    state.tftActive         = false
    state.tftWasActive      = false
    state.tftLastCastAt     = 0
    NHA.CooldownTracker:ResetSet(cooldownSet)
end

-- =============================================================
-- Evaluate
-- =============================================================
local function UpdateCooldown(key, enabled, tracker)
    local ready
    if enabled == true then ready = NHA.CooldownTracker:IsReady(tracker)
    elseif enabled == false then ready = false end
    NHA.AlertHelpers.UpdateReady(state, key, ready)
end

function MonkMW:Evaluate(db)
    NHA.Perf.Begin(state)
    local rskAvailable, rwkAvailable
    if state.kickVariant ~= nil then
        rskAvailable = state.kickVariant == "rsk"
        rwkAvailable = state.kickVariant == "rwk"
    end
    UpdateCooldown("rsk", db.rskEnabled and rskAvailable, cooldowns.kick)
    UpdateCooldown("rwk", db.rwkEnabled and rwkAvailable, cooldowns.kick)
    NHA.Perf.Mark(state, "KICK")
    UpdateCooldown("tft", db.tftEnabled, cooldowns.tft)
    NHA.Perf.Mark(state, "TFT")
    UpdateCooldown("rmcap", db.rmcapEnabled, cooldowns.rmcap)
    NHA.Perf.Mark(state, "END")
end

-- =============================================================
-- OnActivate
-- =============================================================
function MonkMW:OnActivate(db)
    NHA:ResolveAlertSpellNames(ALERTS, C_Spell, issecretvalue)
    self:ClearAllState()
    ApplyKickVariant()
    NHA.CooldownTracker:ActivateSet(cooldownSet)
    SeedCooldowns()
end

-- =============================================================
-- OnDeactivate
-- =============================================================
function MonkMW:OnDeactivate(db)
    NHA.CancelModuleWork(self)
    NHA.CooldownTracker:DeactivateSet(cooldownSet)
end

-- No OnRestrictionPhase: the restriction boundaries exist to rescue an aura read, and this spec
-- no longer performs one. Every alert here reads a cooldown or a charge count instead.

-- =============================================================
-- OnEvent
-- =============================================================
function MonkMW:OnEvent(db, event, ...)
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        local unit, _, spellID = ...
        if not issecretvalue(unit) and unit ~= "player" then return true, true end
        if issecretvalue(unit) or issecretvalue(spellID) then return true end
        -- The client can report the base or replacement ID for the shared kick cooldown.
        if spellID == RISING_SUN_KICK_ID or spellID == RUSHING_WIND_KICK_ID then
            NHA.CooldownTracker:Arm(cooldowns.kick)
            -- The real length only lands once the engine commits it, a frame or so later.
            NHA.DeferForModule(self, "kick-commit", 0.1, function()
                NHA.CooldownTracker:RefreshCooldown(cooldowns.kick)
                NHA.ScheduleEvaluate()
            end)
            NHA.ScheduleEvaluate()
        end
        if spellID == RENEWING_MIST_CAST_ID then
            NHA.CooldownTracker:Arm(cooldowns.rmcap)
            NHA.ScheduleEvaluate()
        end
        if spellID == THUNDER_FOCUS_TEA_ID then
            local now   = GetTime()
            local cdDur = GetTFTCooldownDuration()
            if state.tftLogEnabled then
                local prev = state.tftLogLastCastAt or 0
                if prev > 0 then
                    local gap   = now - prev
                    local delta = gap - (state.tftLogLastPredicted or cdDur)
                    NHA.Msg(string_format(
                        "|cffffd700TFT cast gap:|r %.3fs  (predicted %.2fs, real off by %+0.3fs)",
                        gap, state.tftLogLastPredicted or cdDur, delta))
                end
                state.tftLogLastCastAt    = now
                state.tftLogLastPredicted = cdDur
            end
            state.tftLastCastAt = now
            NHA.CooldownTracker:Arm(cooldowns.tft)
            NHA.ScheduleEvaluate()
        end
        return true
    end

    if event == "SPELL_UPDATE_CHARGES"
    or event == "SPELL_UPDATE_COOLDOWN" then
        SeedCooldowns()
        NHA.ScheduleEvaluate()
        return true
    end

    -- A hero talent swap or a loadout change can hand the axis to the other kick.
    if event == "SPELLS_CHANGED" then
        ApplyKickVariant()
        SeedCooldowns()
        NHA.ScheduleEvaluate()
        return false
    end

    if event == "PLAYER_REGEN_ENABLED" then
        state.tftActive         = false
        ApplyKickVariant()
        SeedCooldowns()
        NHA.ScheduleEvaluate()
        return false
    end

    if event == "PLAYER_REGEN_DISABLED" then
        NHA.ScheduleEvaluate()
        return false
    end

    if event == "PLAYER_TALENT_UPDATE"
    or event == "PLAYER_SPECIALIZATION_CHANGED"
    or event == "TRAIT_CONFIG_UPDATED" then
        -- The spellbook has not settled yet, so the axis is re-read once rather than believed now.
        state.hasRushingWindKick, state.kickVariant = nil, nil
        NHA.DeferForModule(self, "talents", 0.5, function()
            ApplyKickVariant()
            SeedCooldowns()
            NHA.ScheduleEvaluate()
        end)
        return false
    end

    if event == "PLAYER_ENTERING_WORLD" then
        ApplyKickVariant()
        SeedCooldowns()
        NHA.ScheduleEvaluate()
        return false
    end

    return false
end

-- =============================================================
-- Slash Commands
-- =============================================================
MonkMW.slashCommands = {
    ["tftlog"] = function(self, db)
        state.tftLogEnabled = not state.tftLogEnabled
        if state.tftLogEnabled then
            state.tftLogLastCastAt    = 0
            state.tftLogLastPredicted = 0
            NHA.Msg("|cff00ff00TFT cast-gap logging: ON|r — cast TFT twice on-ready to measure real CD vs predicted. /nha tftlog to stop.")
        else
            NHA.Msg("|cffffd700TFT cast-gap logging: OFF|r")
        end
    end,

    ["debug"] = function(self, db)
        NHA.Msg("|cffffd700Mistweaver Monk Debug:|r")
        NHA.Msg("  enabled: "          .. tostring(db.enabled))
        NHA.Msg("  tftEnabled: "       .. tostring(db.tftEnabled))
        NHA.Msg("  tftActive: "        .. tostring(state.tftActive))
        for _, key in ipairs({ "tft", "rmcap" }) do
            local tracker = cooldowns[key]
            NHA.Msg(key .. ": current=" .. tostring(tracker.currentCharges)
                .. " max=" .. tostring(tracker.maxCharges) .. " known=" .. tostring(tracker.known)
                .. " duration=" .. tostring(tracker.duration))
        end
        local kick = cooldowns.kick
        NHA.Msg("  kickVariant: "      .. tostring(state.kickVariant)
            .. "  (hasRushingWindKick=" .. tostring(state.hasRushingWindKick) .. ")")
        NHA.Msg("  overrideOf(107428): " .. tostring(ReadOverrideOf(RISING_SUN_KICK_ID)))
        NHA.Msg("  kickTracker: known=" .. tostring(kick.known)
            .. " cdSpell=" .. tostring(kick.cooldownSpellID)
            .. " duration=" .. tostring(kick.duration))
        if kick.known and kick.readyAt > 0 then
            NHA.Msg(string_format("  kickReadyIn: %.2fs", kick.readyAt - GetTime()))
        else
            NHA.Msg("  kickReadyIn: ready")
        end
        NHA.Msg("  rwkActive: "        .. tostring(state.rwkActive))
        NHA.Msg("  rskActive: "        .. tostring(state.rskActive))
    end,

}
NHA.Perf.Attach(MonkMW, { "KICK", "TFT", "END" })
NHA:RegisterSpec("MONK_MW", MonkMW)
