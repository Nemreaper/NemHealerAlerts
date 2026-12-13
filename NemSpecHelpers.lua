local NHA = _G.NemHealerAlerts
if not NHA then return end

local issecretvalue = NHA.issecretvalue
local GetTime = GetTime
local debugprofilestop = debugprofilestop
local string_format = string.format

NHA.Talents = {}
local Talents = NHA.Talents

local function Number(value)
    if issecretvalue(value) or type(value) ~= "number" then return nil end
    return value
end

local function Field(source, name)
    if issecretvalue(source) or type(source) ~= "table" then return nil end
    local ok, value = pcall(function() return source[name] end)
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
