local NHA = _G.NemHealerAlerts
if not NHA then return end

local issecretvalue = NHA.issecretvalue
local canaccessvalue = NHA.canaccessvalue
local function GetTime() return NHA.GetTime() end
local debugprofilestop = debugprofilestop
local string_format = string.format
local pairs, ipairs = pairs, ipairs
local CopyTable = CopyTable

local function IndexField(tbl, key)
    return tbl[key]
end

local function IsAccessible(value)
    if issecretvalue(value) or value == nil then return false end
    local ok, accessible = pcall(canaccessvalue, value)
    return ok and accessible == true
end

-- =============================================================
-- Shared Spec Value, Override, Defaults, Cooldown & Talent Helpers
-- =============================================================
function NHA.SafeNum(value, fallback)
    if issecretvalue(value) or type(value) ~= "number" then return fallback end
    if value ~= value or value == math.huge or value == -math.huge then return fallback end
    return value
end

function NHA.ReadSpellOverride(spellID, allowSpellBookFallback)
    local query = C_Spell and C_Spell.GetOverrideSpell
    local ok, override
    if type(query) == "function" then
        ok, override = pcall(query, spellID)
    elseif allowSpellBookFallback and C_SpellBook and type(C_SpellBook.FindSpellOverrideByID) == "function" then
        ok, override = pcall(C_SpellBook.FindSpellOverrideByID, spellID)
    else
        return nil
    end
    if not ok or issecretvalue(override) or type(override) ~= "number"
        or override <= 0 or override % 1 ~= 0 then
        return nil
    end
    return override
end

function NHA.DeriveAlertDefaults(alerts, extra)
    local defaults = { alertColors = {} }
    for _, alert in ipairs(alerts or {}) do
        local key = alert.key
        if key then
            defaults[key .. "Enabled"] = true
            defaults[key .. "SoundEnabled"] = true
            if alert.defaultSound then
                defaults[key .. "SoundName"] = alert.defaultSound
            end
            if alert.hasTimer then
                defaults[key .. "TimerShown"] = true
            end
            if type(alert.defaultColor) == "table" then
                defaults.alertColors[key] = CopyTable(alert.defaultColor)
            end
        end
    end
    if type(extra) == "table" then
        for key, value in pairs(extra) do
            if key == "alertColors" and type(value) == "table" then
                for alertKey, color in pairs(value) do
                    defaults.alertColors[alertKey] = CopyTable(color)
                end
            else
                defaults[key] = value
            end
        end
    end
    return defaults
end

function NHA.EvalCooldown(db, key, tracker, available)
    if not db[key .. "Enabled"] or available == false then return false end
    if available == nil then return nil end
    return NHA.CooldownTracker:IsReady(tracker)
end

function NHA.DeferTalentRefresh(mod, callback, delay, key)
    NHA.DeferForModule(mod, key or "talents", delay or 0.5, callback)
end

NHA.Talents = {}
local Talents = NHA.Talents

local function Number(value)
    if issecretvalue(value) or type(value) ~= "number" then return nil end
    return value
end

local function Field(source, name)
    if issecretvalue(source) or type(source) ~= "table" then return nil end
    local ok, value = pcall(IndexField, source, name)
    if not ok or issecretvalue(value) then return nil end
    return value
end

local function ReadNode(nodeID)
    if not (C_ClassTalents and C_ClassTalents.GetActiveConfigID
        and C_Traits and C_Traits.GetNodeInfo) then return nil end
    local okConfig, configID = pcall(C_ClassTalents.GetActiveConfigID)
    configID = okConfig and Number(configID) or nil
    if configID == nil then return nil end
    local okNode, node = pcall(C_Traits.GetNodeInfo, configID, nodeID)
    if not okNode or issecretvalue(node) or type(node) ~= "table" then return nil end
    -- The client answers a moved, foreign, or unloaded node with a zeroed struct.
    if Number(Field(node, "ID")) ~= nodeID then return nil end
    return node
end

-- A missing node/rank is unknown. A readable inactive rank or different choice is absent.
function Talents.Rank(nodeID, entryID)
    local node = ReadNode(nodeID)
    local rank = Number(Field(node, "activeRank"))
    if rank == nil or rank < 0 then return nil end
    if rank == 0 then return 0 end
    if entryID then
        local activeEntry = Field(node, "activeEntry")
        local activeID = Number(Field(activeEntry, "entryID"))
        if activeID == nil then return nil end
        if activeID ~= entryID then return 0 end
    end
    return rank
end

function Talents.Check(nodeID, entryID, spellID)
    local rank = Talents.Rank(nodeID, entryID)
    if rank ~= nil then return rank > 0 end
    if spellID then return NHA.IsKnownSpell(spellID) end
    return nil
end

function Talents.ActiveHero()
    if not (C_ClassTalents and C_ClassTalents.GetActiveHeroTalentSpec) then return nil end
    local ok, value = pcall(C_ClassTalents.GetActiveHeroTalentSpec)
    return ok and Number(value) or nil
end

NHA.Perf = {}
local Perf = NHA.Perf

local function RollFrame(perf)
    local now = GetTime()
    if now == perf.frameStamp then return end
    if perf.frameTotal > perf.spike.totalMs then
        perf.spike.totalMs = perf.frameTotal
        perf.spike.evalMs = perf.frameTotal
        perf.spike.atTime = perf.frameStamp
    end
    perf.frameStamp = now
    perf.frameTotal = 0
end

function Perf.Begin(state)
    local perf = state._perf
    if perf and perf.enabled then perf.blockTimer = debugprofilestop() end
end

function Perf.Mark(state, name)
    local perf = state._perf
    if not (perf and perf.enabled and perf.blockTimer) then return end
    local now = debugprofilestop()
    local elapsed = now - perf.blockTimer
    local block = perf.blocks[name]
    if not block then
        block = { calls = 0, totalMs = 0, maxMs = 0 }
        perf.blocks[name] = block
    end
    block.calls = block.calls + 1
    block.totalMs = block.totalMs + elapsed
    if elapsed > block.maxMs then block.maxMs = elapsed end
    perf.blockTimer = now
end

local function Report(mod, final)
    local perf = mod.state._perf
    if not perf or perf.calls == 0 then
        NHA.Msg("|cffffd700NHA Perf:|r " ..
            ((perf and perf.enabled) and "RUNNING — no samples yet" or "off (use /nha perf on)"))
        return
    end
    RollFrame(perf)
    local endMs = perf.stoppedMs or debugprofilestop()
    local elapsed = (endMs - perf.startMs) / 1000
    local rate = elapsed > 0 and perf.calls / elapsed or 0
    NHA.Msg(string_format(
        "|cffffd700NHA Perf %s:|r %.1fs, %d Eval (%.1f/s), avg=%.3fms max=%.3fms total=%.1fms",
        final and "FINAL" or (perf.enabled and "RUNNING" or "STOPPED"),
        elapsed, perf.calls, rate, perf.totalMs / perf.calls, perf.maxMs, perf.totalMs))
    if final then
        for _, name in ipairs(mod.perfBlockOrder) do
            local block = perf.blocks[name]
            if block and block.calls > 0 then
                NHA.Msg(string_format("  %-8s avg=%.3fms max=%.3fms total=%.1fms (%d calls)",
                    name, block.totalMs / block.calls, block.maxMs, block.totalMs, block.calls))
            end
        end
    end
    if perf.spike.totalMs > 0 then
        NHA.Msg(string_format("  worst frame: %.3fms (Eval=%.3f)",
            perf.spike.totalMs, perf.spike.evalMs))
    end
end

-- Install only after Evaluate and any spec-specific commands have been declared.
function Perf.Attach(mod, blockOrder)
    mod.perfBlockOrder = blockOrder or {}
    mod.slashCommands = mod.slashCommands or {}
    mod.slashCommands["perf on"] = function()
        local prior = mod.state._perf
        if prior and prior.enabled then
            NHA.Msg("|cffffd700NHA Perf:|r already on")
            return
        end
        local perf = {
            enabled = true, calls = 0, totalMs = 0, maxMs = 0,
            startMs = debugprofilestop(), blocks = {},
            frameStamp = GetTime(), frameTotal = 0,
            spike = { totalMs = 0, evalMs = 0, atTime = 0 },
            origEvaluate = mod.Evaluate,
        }
        mod.state._perf = perf
        mod.Evaluate = function(self, db)
            RollFrame(perf)
            local start = debugprofilestop()
            perf.origEvaluate(self, db)
            local elapsed = debugprofilestop() - start
            perf.calls = perf.calls + 1
            perf.totalMs = perf.totalMs + elapsed
            if elapsed > perf.maxMs then perf.maxMs = elapsed end
            perf.frameTotal = perf.frameTotal + elapsed
        end
        NHA.Msg("|cff00ff00NHA Perf: ENABLED|r — wraps on Evaluate. Run a pull, then /nha perf off")
    end
    mod.slashCommands["perf off"] = function()
        local perf = mod.state._perf
        if not (perf and perf.enabled) then
            NHA.Msg("|cffffd700NHA Perf:|r already off")
            return
        end
        mod.Evaluate = perf.origEvaluate
        perf.origEvaluate = nil
        perf.enabled = false
        perf.stoppedMs = debugprofilestop()
        Report(mod, true)
    end
    mod.slashCommands["perf"] = function() Report(mod, false) end
end

-- =============================================================
-- Shared Diagnostic Spell Dumper
-- =============================================================
NHA.DiagDump = {}
do
    local DD = NHA.DiagDump

    local function SafeValue(value)
        if value == nil or issecretvalue(value) then return nil end
        return value
    end
    DD.SafeValue = SafeValue

    local function DumpField(object, field)
        if not object or issecretvalue(object) then return nil end
        local ok, value = pcall(IndexField, object, field)
        return ok and SafeValue(value) or nil
    end
    DD.Field = DumpField

    local function DumpFormat(value)
        if value == nil then return "?" end
        if type(value) == "number" then return string_format("%.1f", value) end
        return tostring(value)
    end
    DD.Format = DumpFormat

    local function SafeSpellName(spellID)
        if not C_Spell or not C_Spell.GetSpellName or issecretvalue(spellID) then return nil end
        local ok, name = pcall(C_Spell.GetSpellName, spellID)
        return ok and not issecretvalue(name) and name or nil
    end

    local function DumpKnown(id)
        if not IsPlayerSpell then return nil end
        local ok, known = pcall(IsPlayerSpell, id)
        if not ok then return nil end
        return SafeValue(known)
    end

    local function DumpDuration(value)
        value = SafeValue(value)
        if value == nil then return nil end
        if type(value) == "table" then
            local methodOK, method = pcall(IndexField, value, "GetTotalDuration")
            if not methodOK or not method or issecretvalue(method) then return nil end
            local totalOK, total = pcall(method, value)
            if not totalOK then return nil end
            value = SafeValue(total)
        end
        return type(value) == "number" and value or nil
    end

    local function DumpRemainingCooldown(entry)
        if not C_Spell then return nil end
        local getter = entry.charges and C_Spell.GetSpellCharges or C_Spell.GetSpellCooldown
        if not getter then return nil end
        local ok, info = pcall(getter, entry.cooldownSpellID or entry.id)
        if not ok or not info or issecretvalue(info) then return nil end
        local start = SafeValue(DumpField(info, entry.charges and "cooldownStartTime" or "startTime"))
        local duration = DumpDuration(DumpField(info, entry.charges and "cooldownDuration" or "duration"))
        if start == nil or duration == nil then return nil end
        if start == 0 and duration == 0 then return 0 end
        return math.max(0, start + duration - GetTime())
    end

    local function DumpBaseCooldown(id)
        if not GetSpellBaseCooldown then return nil, nil end
        local ok, milliseconds = pcall(GetSpellBaseCooldown, id)
        milliseconds = ok and SafeValue(milliseconds) or nil
        if type(milliseconds) ~= "number" then return nil, nil end
        return milliseconds / 1000, milliseconds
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
            local fieldOK, value = pcall(IndexField, info, field)
            local fieldSecret = fieldOK and value ~= nil and issecretvalue(value)
            NHA.Msg(string_format("  charges.%s=%s secret=%s", field,
                DumpFormat(fieldOK and SafeValue(value) or nil), tostring(fieldSecret)))
        end
    end

    function DD.DumpSpell(entry)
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

    function DD.DumpTracker(trackers, key)
        local tracker = trackers and trackers[key]
        if not tracker then return end
        local now = GetTime()
        local timeReady = tracker.known and now >= tracker.readyAt
        local ready = NHA.CooldownTracker:IsReady(tracker)
        NHA.Msg(string_format("Tracker %s known=%s duration=%s readyAtDelta=%s timeReady=%s ready=%s", key,
            tostring(tracker.known), DumpFormat(tracker.duration), DumpFormat(tracker.readyAt - now),
            tostring(timeReady), tostring(ready)))
        if not tracker.spellReady or not C_Spell or not C_Spell.GetSpellCooldown then return end
        local ok, info = pcall(C_Spell.GetSpellCooldown, tracker.cooldownSpellID or tracker.spellID)
        local containerSecret = info ~= nil and issecretvalue(info)
        NHA.Msg(string_format("  live container=%s secret=%s", ok and "present" or "error", tostring(containerSecret)))
        if not ok or not info or containerSecret then return end
        local startOK, start = pcall(IndexField, info, "startTime")
        local durationOK, duration = pcall(IndexField, info, "duration")
        local startSecret = startOK and start ~= nil and issecretvalue(start)
        local durationSecret = durationOK and duration ~= nil and issecretvalue(duration)
        NHA.Msg(string_format("  live start=%s secret=%s duration=%s secret=%s",
            DumpFormat(startOK and SafeValue(start) or nil), tostring(startSecret),
            DumpFormat(durationOK and DumpDuration(duration) or nil), tostring(durationSecret)))
    end

    function DD.DumpHeroState(heroLabels)
        local activeHero, configID
        if C_ClassTalents then
            if C_ClassTalents.GetActiveHeroTalentSpec then
                local ok, value = pcall(C_ClassTalents.GetActiveHeroTalentSpec)
                if ok then activeHero = SafeValue(value) end
            end
            if C_ClassTalents.GetActiveConfigID then
                local ok, value = pcall(C_ClassTalents.GetActiveConfigID)
                if ok then configID = SafeValue(value) end
            end
        end
        NHA.Msg(string_format("Hero active=%s config=%s", DumpFormat(activeHero), DumpFormat(configID)))
        if heroLabels then NHA.Msg(heroLabels) end
    end

    function DD.DumpSpells(header, entries, trackers, trackerKeys, extraFn)
        NHA.Msg(header)
        local combatOK, inCombat = pcall(UnitAffectingCombat, "player")
        if combatOK and SafeValue(inCombat) then NHA.Msg("Combat=YES; rerun out of combat") end
        for _, entry in ipairs(entries or {}) do DD.DumpSpell(entry) end
        if extraFn then extraFn() end
        for _, key in ipairs(trackerKeys or {}) do DD.DumpTracker(trackers, key) end
    end
end

-- =============================================================
-- Module-Driven Event-Owned Source Trace (Decoupled from Core)
-- =============================================================
-- Specs opt in by declaring mod.traceKey and mod.traceSpellIDs.
-- Uses cached state and already-returned cooldown records only, never extra API reads.
do
    local function SourceTraceActive()
        local diag = NHA.Diag
        local mod = NHA.activeModule
        return diag and diag:IsActive() and mod and mod.traceKey ~= nil
    end

    local function TraceValue(value)
        if issecretvalue(value) then return "<secret>" end
        if value == nil then return "<nil>" end
        if not IsAccessible(value) then return "<unreadable>" end
        local kind = type(value)
        if kind == "string" or kind == "number" or kind == "boolean" then return tostring(value) end
        return "<" .. kind .. ">"
    end

    local function TraceDetail(phase, fmt, ...)
        if not SourceTraceActive() then return end
        local mod = NHA.activeModule
        local state = mod.state
        local key = mod.traceKey
        local tracker = state and state.cooldowns and state.cooldowns[key]
        if not tracker then return end
        local values = {}
        for i = 1, select("#", ...) do values[i] = TraceValue(select(i, ...)) end
        local detail = string_format(fmt, unpack(values))
        local CT = NHA.CooldownTracker
        pcall(NHA.Diag.Log, NHA.Diag, "heal-source",
            "trace=HEAL-SOURCE-20260914-2 key=%s phase=%s event=%s rev=%s ready=%s known=%s active=%s armed=%s source=%s deadline=%s %s",
            key, phase, TraceValue(CT and CT.event), TraceValue(CT and CT.revision),
            TraceValue(tracker.ready), TraceValue(tracker.known),
            TraceValue(state[key .. "Active"]), TraceValue(tracker.armedByCast),
            TraceValue(tracker.timingSource), TraceValue(tracker.readyAt), detail)
    end

    local function TraceEvent(phase, event, ...)
        if not SourceTraceActive() then return end
        if event == "UNIT_SPELLCAST_SUCCEEDED" then
            local unit, _, spellID = ...
            TraceDetail(phase, "unit=%s spellID=%s", unit, spellID)
        elseif event == "SPELL_UPDATE_COOLDOWN" then
            local spellID, baseSpellID, category, recovery, itemID = ...
            TraceDetail(phase, "spellID=%s baseSpellID=%s category=%s recovery=%s itemID=%s",
                spellID, baseSpellID, category, recovery, itemID)
        elseif event == "SPELL_UPDATE_CHARGES" or event == "PLAYER_TARGET_CHANGED"
            or event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED"
            or event == "PLAYER_ENTERING_WORLD" or event == "SPELLS_CHANGED"
            or event == "PLAYER_DEAD" or event == "PLAYER_ALIVE" then
            TraceDetail(phase, "source-event")
        end
    end

    NHA._TraceSourceActive = SourceTraceActive
    NHA._TraceSourceDetail = TraceDetail
    NHA._TraceSourceEvent = TraceEvent

    if NHA.CooldownTracker and NHA.CooldownTracker.SetTraceHook then
        NHA.CooldownTracker.SetTraceHook(function(kind, spellID, a, b)
            if not SourceTraceActive() then return end
            local mod = NHA.activeModule
            local traceIDs = mod and mod.traceSpellIDs
            if not (traceIDs and traceIDs[spellID]) then return end
            if kind == "cooldown-read" then
                local ok, info = a, b
                if ok and IsAccessible(info) then
                    local function ReadTraceField(fieldName)
                        local fieldOK, val = pcall(IndexField, info, fieldName)
                        if not fieldOK then return "<field-error>" end
                        return val
                    end
                    TraceDetail("cooldown-read", "ok=%s enabled=%s active=%s gcd=%s start=%s duration=%s",
                        ok, ReadTraceField("isEnabled"), ReadTraceField("isActive"), ReadTraceField("isOnGCD"),
                        ReadTraceField("startTime"), ReadTraceField("duration"))
                else
                    TraceDetail("cooldown-read", "ok=%s record=<unreadable>", ok)
                end
            elseif kind == "scope" then
                TraceDetail("scope", "relevant=%s qualified=%s", a, b)
            end
        end)
    end
end
