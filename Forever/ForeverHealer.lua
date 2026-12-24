local NHA = _G.NemHealerAlerts
if not (NHA and NHA.ForeverGate) then return end

local issecretvalue = NHA.issecretvalue
local CT = NHA.CooldownTracker
local AH = NHA.AlertHelpers
local Perf = NHA.Perf
local IsKnownSpell = NHA.IsKnownSpell
local Gate = NHA.ForeverGate
local UnitClass = UnitClass
local string_format, string_upper = string.format, string.upper

local Forever = { Gate = Gate }
NHA.Forever = Forever

local modules = {}

-- The core labels class voices by retail spell IDs and falls back to the English key when the
-- client lacks that ID, as Forever does for most of them; the Forever rank-1 spell names it instead.
local function LabelVoice(class, sound, spellID)
    if not (sound and sound:find("^%a+: ")) then return end
    local className = LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[class]
    if not (C_Spell and C_Spell.GetSpellInfo) then return end
    local ok, info = pcall(C_Spell.GetSpellInfo, spellID)
    if not ok or issecretvalue(info) or type(info) ~= "table" then return end
    local okName, spellName = pcall(function() return info.name end)
    if not okName or issecretvalue(spellName) or type(spellName) ~= "string" or spellName == "" or not className then return end
    NHA.L:SetDefaultStrings({ [sound] = className .. ": " .. spellName })
end

-- The core frame sees SPELLS_CHANGED before the gate frame does, so a module's own
-- SPELLS_CHANGED also proves the book loaded.
local spellbookSeen = false

-- Rank lists keep the client's rank order, which is not ascending spell ID order.
-- Returns the highest known rank, false when no rank is known, nil when unreadable.
-- As in the gate, a spellbook "false" counts only once the book has loaded.
function Forever.KnownRank(rankIDs)
    local highest, unreadable = nil, false
    for _, spellID in ipairs(rankIDs) do
        local known = IsKnownSpell(spellID)
        if known == true then highest = spellID
        elseif known == nil then unreadable = true end
    end
    if highest then return highest end
    if unreadable or not (spellbookSeen or Gate.SpellsReady()) then return nil end
    return false
end

-- The core matches modules on class and specID only, so a closed or never-read gate parks
-- specID on false, which no spec read can equal.
function Forever.RefreshGates()
    local _, class = UnitClass("player")
    local open = Gate.IsHealer() == true
    local changed = false
    for _, mod in ipairs(modules) do
        local specID = (open and mod.class == class) and mod.foreverSpecID or false
        if mod.specID ~= specID then
            mod.specID = specID
            changed = true
        end
    end
    return changed
end

Gate.RegisterCallback(function()
    local changed = Forever.RefreshGates()
    local active = NHA.activeModule
    if active and active.RefreshTalents then active:RefreshTalents() end
    if not NHA.display then return end
    if changed and NHA.RefreshActiveSpec then
        NHA.RefreshActiveSpec()
    else
        NHA.ScheduleEvaluate()
    end
end)

local BASE_EVENTS = {
    "UNIT_SPELLCAST_SUCCEEDED", "SPELL_UPDATE_COOLDOWN", "LEARNED_SPELL_IN_SKILL_LINE",
}

local RANK_EVENTS = {
    SPELLS_CHANGED = true, PLAYER_ENTERING_WORLD = true, PLAYER_TALENT_UPDATE = true,
    TRAIT_CONFIG_UPDATED = true, LEARNED_SPELL_IN_SKILL_LINE = true,
}

local SEED_EVENTS = {
    SPELL_UPDATE_COOLDOWN = true, SPELLS_CHANGED = true, PLAYER_ENTERING_WORLD = true,
    PLAYER_TALENT_UPDATE = true, TRAIT_CONFIG_UPDATED = true, LEARNED_SPELL_IN_SKILL_LINE = true,
    PLAYER_REGEN_ENABLED = true,
}

-- def: key, class, specID (Forever starter spec), specName, alerts, plus optional hooks.
-- alert: key, kind ("ready" or "custom"), name, ranks (client rank order), node, entry,
--   cooldown (ready only), sound, color, savedColor, priority, rank, yOffset, and for custom
--   alerts optional spellID / label / text / textSpellFallback.
-- hooks: extraEvents, OnActivate(ctx), OnCast(ctx, key, spellID), OnOpaqueCast(ctx),
--   OnEvent(ctx, db, event, ...), Evaluate(ctx, db, healer), OnClear(ctx),
--   OnRestrictionPhase(ctx, phase), Debug(ctx).
function Forever.NewHealerSpec(def)
    local alerts, definitions, rankLists, castKeys, blockOrder = {}, {}, {}, {}, {}
    local readyAlerts, byKey = {}, {}
    local defaults = { alertColors = {} }
    for index, spec in ipairs(def.alerts) do
        local key = spec.key
        if not (spec.node and spec.entry and spec.ranks) then
            error(("Forever alert %q needs node, entry and ranks"):format(tostring(key)), 2)
        end
        local upper = NHA._UpperUTF8 or string_upper
        local alert = {
            key = key, spellID = spec.spellID or spec.ranks[1],
            spellFallback = spec.name, textSpellFallback = spec.textSpellFallback or upper(spec.name),
            label = spec.label or "%s", text = spec.text or "* %s *",
            defaultColor = spec.color, hasTimer = false,
            inlineTimerField = spec.inlineTimerField,
            yOffset = spec.yOffset, defaultSound = spec.sound,
            rank = spec.rank, priority = spec.priority,
            pullMuteExempt = spec.pullMuteExempt,
        }
        alerts[index] = alert
        byKey[key] = spec
        defaults[key .. "Enabled"] = spec.defaultEnabled ~= false
        defaults[key .. "SoundEnabled"] = spec.defaultSoundEnabled ~= false
        defaults[key .. "SoundName"] = spec.sound
        LabelVoice(def.class, spec.sound, spec.ranks[1])
        defaults.alertColors[key] = spec.savedColor or spec.color
        rankLists[key] = spec.ranks
        for _, spellID in ipairs(spec.ranks) do castKeys[spellID] = key end
        if spec.kind == "ready" then
            definitions[key] = { spellID = spec.ranks[1], duration = spec.cooldown }
            readyAlerts[#readyAlerts + 1] = key
        end
        blockOrder[#blockOrder + 1] = key
        Gate.WatchTalent(def.class, spec.node, spec.entry, spec.ranks)
    end

    local cooldownSet = CT:CreateSet(definitions)
    local cooldowns = cooldownSet.trackers
    local state = { cooldowns = cooldowns, rankIDs = {}, talented = {} }

    local extraEvents = {}
    for _, event in ipairs(BASE_EVENTS) do extraEvents[#extraEvents + 1] = event end
    for _, event in ipairs(def.extraEvents or {}) do extraEvents[#extraEvents + 1] = event end

    local unitEvents = { UNIT_SPELLCAST_SUCCEEDED = "player" }
    for event, unit in pairs(def.unitEvents or {}) do unitEvents[event] = unit end

    local mod = {
        class = def.class, specID = false, foreverSpecID = def.specID, specName = def.specName,
        ranks = rankLists, alerts = alerts, defaults = defaults, state = state,
        extraEvents = extraEvents, unitEvents = unitEvents, isForever = true,
    }

    local ctx = { mod = mod, state = state, cooldowns = cooldowns, alerts = byKey }

    -- true / false / nil from cached talent and rank state; no API read happens here.
    function ctx.SpellReady(key)
        local talented = state.talented[key]
        if talented ~= true then return talented end
        local spellID = state.rankIDs[key]
        if spellID == nil then return nil end
        if spellID == false then return false end
        if not cooldowns[key] then return true end
        return CT:IsReady(cooldowns[key])
    end

    function ctx.Update(key, ready)
        return AH.UpdateReady(state, key, ready)
    end

    local function RefreshRanks()
        for key, ranks in pairs(rankLists) do
            local spellID = Forever.KnownRank(ranks)
            state.rankIDs[key] = spellID
            if spellID and cooldowns[key] then cooldowns[key].spellID = spellID end
        end
    end

    function mod:RefreshTalents()
        for key, spec in pairs(byKey) do state.talented[key] = Gate.TalentTaken(spec.node) end
    end

    function mod:ClearAllState()
        NHA.CancelModuleWork(self)
        for _, alert in ipairs(alerts) do
            state[alert.key .. "Active"] = false
            state[alert.key .. "WasActive"] = false
            state[alert.key .. "Evidence"] = nil
        end
        if def.OnClear then def.OnClear(ctx) end
        CT:ResetSet(cooldownSet)
    end

    function mod:Evaluate(db)
        Perf.Begin(state)
        local healer = Gate.IsHealer() == true
        if def.Evaluate then def.Evaluate(ctx, db, healer) end
        for _, key in ipairs(readyAlerts) do
            local ready = false
            if healer and db[key .. "Enabled"] then
                if def.SuppressReady and def.SuppressReady(ctx, db, healer, key) then
                    ready = false
                else
                    ready = ctx.SpellReady(key)
                end
            end
            AH.UpdateReady(state, key, ready)
            Perf.Mark(state, key)
        end
    end

    local function RefreshVoiceLabels()
        for _, spec in pairs(byKey) do
            LabelVoice(def.class, spec.sound, spec.ranks[1])
        end
    end

    mod.RefreshVoiceLabels = RefreshVoiceLabels

    function mod:OnActivate()
        NHA:ResolveAlertSpellNames(alerts, C_Spell, issecretvalue)
        RefreshVoiceLabels()
        RefreshRanks()
        self:RefreshTalents()
        CT:ActivateSet(cooldownSet)
        CT:SeedSet(cooldownSet)
        if def.OnActivate then def.OnActivate(ctx) end
    end

    function mod:OnDeactivate()
        NHA.CancelModuleWork(self)
        CT:DeactivateSet(cooldownSet)
    end

    function mod:OnRestrictionPhase(phase)
        if def.OnRestrictionPhase then def.OnRestrictionPhase(ctx, phase) end
    end

    function mod:OnEvent(db, event, ...)
        if event == "UNIT_SPELLCAST_SUCCEEDED" then
            local unit, castGUID, spellID = ...
            if issecretvalue(unit) then return true end
            if unit ~= "player" then return true, true end
            if issecretvalue(spellID) then
                if def.OnOpaqueCast then def.OnOpaqueCast(ctx) end
                return true
            end
            local key = castKeys[spellID]
            if key then
                if cooldowns[key] then
                    CT:Arm(cooldowns[key])
                    NHA.DeferForModule(self, "cast-settle", 0.11, function()
                        CT:SeedSet(cooldownSet)
                        NHA.ScheduleEvaluate()
                    end)
                end
                if def.OnCast then def.OnCast(ctx, key, spellID, castGUID) end
                NHA.ScheduleEvaluate()
            end
            return true
        end
        if event == "SPELLS_CHANGED" then
            spellbookSeen = true
            RefreshVoiceLabels()
        end
        if event == "SPELL_DATA_LOAD_RESULT" then
            RefreshVoiceLabels()
            return true
        end
        if def.OnEvent then
            local handled, ignored, deferred = def.OnEvent(ctx, db, event, ...)
            if handled then return true, ignored, deferred end
        end
        if RANK_EVENTS[event] then RefreshRanks() end
        if SEED_EVENTS[event] then
            CT:SeedSet(cooldownSet)
            NHA.ScheduleEvaluate()
            return true
        end
        return false
    end

    mod.slashCommands = {
        ["debug"] = function()
            local last = Gate.lastKnown
            NHA.Msg(string_format("|cffffd700%s Forever Debug:|r healer=%s main=%s read=%s",
                def.class, tostring(Gate.IsHealer()), tostring(last and last.mainTabID),
                tostring(Gate.state and Gate.state.reason)))
            for _, alert in ipairs(alerts) do
                local key = alert.key
                local tracker = cooldowns[key]
                NHA.Msg(string_format("  %s: talent=%s rank=%s active=%s known=%s ready=%s",
                    key, tostring(state.talented[key]), tostring(state.rankIDs[key]),
                    tostring(state[key .. "Active"]), tostring(tracker and tracker.known),
                    tostring(tracker and tracker.ready)))
            end
            if def.Debug then def.Debug(ctx) end
        end,
    }
    Perf.Attach(mod, blockOrder)
    NHA:RegisterSpec(def.key, mod)
    modules[#modules + 1] = mod
    return mod, ctx
end

local function FormatPoints(points, meta, classInfo)
    if not points then return "unreadable (" .. tostring(meta and meta.reason) .. ")" end
    local parts = {}
    for _, tabID in ipairs(classInfo.order) do
        parts[#parts + 1] = string_format("%s=%s", classInfo.names[tabID], tostring(points[tabID]))
    end
    return table.concat(parts, "  ")
end

-- With the gate closed no module is active, so its /nha debug never runs; the core readout
-- would show nothing about why the healer was not detected.
function Forever.DebugGate()
    local last = Gate.lastKnown
    NHA.Msg(string_format("|cffffd700Forever gate:|r healer=%s main=%s read=%s",
        tostring(Gate.IsHealer()), tostring(last and last.mainTabID),
        tostring(Gate.state and Gate.state.reason)))
    local ok, d = pcall(Gate.Diagnose)
    if not ok or type(d) ~= "table" then
        NHA.Msg("  diagnose failed: " .. tostring(d))
        return
    end
    local decision = d.decision or {}
    NHA.Msg(string_format("  class=%s config=%s (%s) tree=%s populated=%s staged=%s unspent=%s",
        tostring(d.class), tostring(d.configID), tostring(d.configSource), tostring(d.treeID),
        tostring(d.populated), tostring(d.staged), tostring(d.unspent)))
    NHA.Msg(string_format("  now: healer=%s main=%s read=%s",
        tostring(decision.isHealer), tostring(decision.mainTabID), tostring(decision.reason)))
    local classInfo = d.class and Gate.CLASSES[d.class]
    if classInfo and d.configID then
        NHA.Msg("  points (currency): " .. FormatPoints(d.byCurrency, d.currencyMeta, classInfo))
        NHA.Msg("  points (nodes): " .. FormatPoints(d.byNodes, d.nodeMeta, classInfo)
            .. "  unreadable=" .. tostring(d.nodeMeta and d.nodeMeta.unreadable))
    end
end

local coreRunDebug = NHA.RunDebug
function NHA:RunDebug(...)
    coreRunDebug(self, ...)
    if not self.activeModule then Forever.DebugGate() end
end
