local NHA = _G.NemHealerAlerts
if not NHA then return end

local ipairs = ipairs
local function GetTime() return NHA.GetTime() end
local function issecretvalue(value) return NHA.issecretvalue(value) end
local AA = NHA.AuraAccess
local AURA_PRESENT, AURA_ABSENT, AURA_UNKNOWN = AA.PRESENT, AA.ABSENT, AA.UNKNOWN

-- =============================================================
-- Roster Unit Predicate
-- =============================================================
local ROSTER_UNITS = { player = true }
for i = 1, 4 do ROSTER_UNITS["party" .. i] = true end
for i = 1, 40 do ROSTER_UNITS["raid" .. i] = true end

function NHA.IsRosterUnit(unit)
    if issecretvalue(unit) or type(unit) ~= "string" then return false end
    return ROSTER_UNITS[unit] == true
end

-- =============================================================
-- Shared Group Aura & Holder Ledger
-- =============================================================
local DEFAULT_OWNED_FIELDS = { "sourceUnit" }
local DEFAULT_TIMED_FIELDS = { "expirationTime", "sourceUnit" }

local function ReadFiniteNumber(value)
    if issecretvalue(value) or type(value) ~= "number" then return nil end
    if value ~= value or value == math.huge or value == -math.huge then return nil end
    return value
end

-- Ownership must come from sourceUnit, never isFromPlayerOrPlayerPet.
local function IsOwnedAura(data)
    if type(data) ~= "table" then return false end
    return AA.IsOwnSource(data.sourceUnit) == true
end

local Ledger = {}
Ledger.__index = Ledger

function Ledger:GetPresence()
    return self._presenceTable[self._presenceKey]
end

function Ledger:SetPresence(value)
    self._presenceTable[self._presenceKey] = value
end

function Ledger:GetHolderGUID()
    return self._holderTable[self._holderKey]
end

function Ledger:SetHolderGUID(value)
    self._holderTable[self._holderKey] = value
end

function Ledger:ClearSent()
    self.sentGUID = nil
    self.sentSpellID = nil
    self.sentTarget = nil
end

function Ledger:RecordSent(castGUID, target, spellID)
    self:ClearSent()
    if issecretvalue(castGUID) or type(castGUID) ~= "string" then return end
    self.sentGUID = castGUID
    self.sentSpellID = spellID
    if not issecretvalue(target) and type(target) == "string" and target ~= "" then
        self.sentTarget = target
    end
end

function Ledger:TakeSentTarget(castGUID, spellID)
    local target
    if not issecretvalue(castGUID) and type(castGUID) == "string"
        and castGUID == self.sentGUID
        and (spellID == nil or self.sentSpellID == nil or spellID == self.sentSpellID) then
        target = self.sentTarget
    end
    self:ClearSent()
    return target
end

local function CheckOwnSpellOnUnit(unit, spellID, fields)
    local result, data = AA.GetAuraBySpellID(unit, spellID, fields, "HELPFUL|PLAYER")
    if result == AURA_ABSENT then return AURA_ABSENT, nil end
    if result ~= AURA_PRESENT then return AURA_UNKNOWN, nil end
    if IsOwnedAura(data) then return AURA_PRESENT, data end
    return AURA_UNKNOWN, nil
end

-- Aggregates across the group: PRESENT (with expiry when tracked, holder GUID, unit)
-- if any unit holds our owned aura; else UNKNOWN if any unit/scan is unreadable;
-- else ABSENT. Skips out-of-range/offline non-holders via AA.UnitScanDisposition
-- while keeping unreadable visibility/GUIDs and the last known holder fail-closed.
function Ledger:ScanGroup()
    local units = NHA:GetGroupUnits()
    if not units then return AURA_UNKNOWN, nil, nil, nil end
    local holderGUID = self:GetHolderGUID()
    local seen = {}
    local sawUnknown = false
    local now = self.bestByExpiry and GetTime() or nil
    local bestExpiry, bestGUID, bestUnit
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
                    local res, data = CheckOwnSpellOnUnit(unit, self.spellID, self.fields)
                    if res ~= AURA_PRESENT and self.alternateSpellID then
                        if res == AURA_UNKNOWN then sawUnknown = true end
                        res, data = CheckOwnSpellOnUnit(unit, self.alternateSpellID, self.fields)
                    end
                    if res == AURA_PRESENT then
                        local exp = self.trackExpiry and ReadFiniteNumber(data.expirationTime) or nil
                        if self.bestByExpiry then
                            if exp ~= nil and exp > now then
                                if bestExpiry == nil or exp > bestExpiry then
                                    bestExpiry, bestGUID, bestUnit = exp, guid, unit
                                end
                            else
                                sawUnknown = true
                            end
                        else
                            return AURA_PRESENT, exp, guid, unit
                        end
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
    if self.bestByExpiry and bestExpiry ~= nil then
        return AURA_PRESENT, bestExpiry, bestGUID, bestUnit
    end
    return (sawUnknown and AURA_UNKNOWN or AURA_ABSENT), nil, nil, nil
end

function Ledger:RecordState(presence, untilAt)
    self:SetPresence(presence)
    self.untilAt = untilAt
    if presence ~= AURA_PRESENT or not untilAt or self.armedFor == untilAt then return end
    if not self.expiryKey then return end
    local delay = untilAt - GetTime()
    if delay <= 0 then return end
    self.armedFor = untilAt
    local ledger = self
    NHA.DeferForModule(self.mod, self.expiryKey, delay, function()
        if ledger.untilAt ~= untilAt then return end
        if ledger.uncertain then
            ledger:SetPresence(nil)
        else
            ledger:SetPresence(AURA_ABSENT)
        end
        ledger.untilAt = nil
        ledger.armedFor = nil
        ledger.uncertain = false
        NHA.ScheduleEvaluate()
    end)
end

function Ledger:RecordLive(presence, expiresAt, holderGUID)
    if presence == AURA_UNKNOWN then return false end
    self.uncertain = false
    if presence == AURA_PRESENT then
        self:SetHolderGUID(holderGUID or AA.HOLDER_UNKNOWN)
        local untilAt = (expiresAt and expiresAt > GetTime()) and expiresAt or nil
        self:RecordState(AURA_PRESENT, untilAt or self.untilAt)
    else
        self:SetHolderGUID(nil)
        self.armedFor = nil
        self:RecordState(AURA_ABSENT, nil)
    end
    return true
end

function Ledger:RecordHolderFromTarget(target)
    local holder = AA.ResolveGroupUnitGUIDByName(target) or AA.HOLDER_UNKNOWN
    self:SetHolderGUID(holder)
    return holder
end

function Ledger:RecordCast(castGUID, spellID, explicitTarget)
    self.uncertain = false
    local target = explicitTarget
    if target == nil then
        target = self:TakeSentTarget(castGUID, spellID)
    end
    local holder = self:RecordHolderFromTarget(target)
    local untilAt = self.duration and (GetTime() + self.duration) or nil
    self:RecordState(AURA_PRESENT, untilAt)
    return target, holder
end

function Ledger:OnOpaqueCast()
    local cur = self:GetPresence()
    if cur == AURA_PRESENT then
        self.uncertain = true
        self:SetHolderGUID(AA.HOLDER_UNKNOWN)
    elseif cur == AURA_ABSENT then
        self:SetPresence(nil)
    end
end

function Ledger:Reconcile(ignoreRestrictionGate)
    if not ignoreRestrictionGate and not AA.AllRestrictionsInactive() then
        return false, AURA_UNKNOWN, nil, nil, nil
    end
    local res, expiresAt, holderGUID, unit = self:ScanGroup()
    local recorded = self:RecordLive(res, expiresAt, holderGUID)
    return recorded, res, expiresAt, holderGUID, unit
end

function Ledger:QueryPresence()
    if AA.AllRestrictionsInactive() then
        local live, expiresAt, holderGUID = self:ScanGroup()
        if self:RecordLive(live, expiresAt, holderGUID) then return live end
    end
    return self:GetPresence() or AURA_UNKNOWN
end

-- Retire PRESENT when the last known holder leaves the group; fail closed when
-- roster GUIDs are unreadable rather than asserting PRESENT or ABSENT.
-- Returns retired (boolean), reason ("left" | "unknown" | nil).
function Ledger:OnRosterUpdate()
    local holderGUID = self:GetHolderGUID()
    if holderGUID == nil or holderGUID == AA.HOLDER_UNKNOWN then return false, nil end
    local inGroup = AA.IsGUIDInGroup(holderGUID)
    if inGroup == true then return false, nil end
    local reason = (inGroup == false) and "left" or "unknown"
    if inGroup == false then
        self:SetHolderGUID(nil)
    end
    if self:GetPresence() == AURA_PRESENT then
        self:SetPresence(nil)
        self.untilAt = nil
        self.armedFor = nil
        self.uncertain = false
    end
    return true, reason
end

function Ledger:Reset(preserveAbsent)
    if preserveAbsent and self:GetPresence() == AURA_ABSENT then
        self.untilAt = nil
        self.armedFor = nil
        self.uncertain = false
        self:SetHolderGUID(nil)
        self:ClearSent()
    else
        self:SetPresence(nil)
        self.untilAt = nil
        self.armedFor = nil
        self.uncertain = false
        self:SetHolderGUID(nil)
        self:ClearSent()
    end
end

NHA.GroupAuraLedger = {}

function NHA.GroupAuraLedger.CheckOwnUnitAura(unit, spellID, fields)
    local exists = AA.UnitPresence(unit)
    if exists == nil then return AURA_UNKNOWN, nil end
    if exists == false then return AURA_ABSENT, nil end
    return CheckOwnSpellOnUnit(unit, spellID, fields or DEFAULT_OWNED_FIELDS)
end

function NHA.GroupAuraLedger:New(mod, config)
    config = config or {}
    local trackExpiry = config.trackExpiry == true or config.duration ~= nil
    local obj = setmetatable({
        mod = mod,
        spellID = config.spellID,
        alternateSpellID = config.alternateSpellID,
        fields = config.fields or (trackExpiry and DEFAULT_TIMED_FIELDS or DEFAULT_OWNED_FIELDS),
        duration = config.duration,
        expiryKey = config.expiryKey,
        trackExpiry = trackExpiry,
        bestByExpiry = config.bestByExpiry == true,
        presence = nil,
        holderGUID = nil,
        untilAt = nil,
        armedFor = nil,
        uncertain = false,
        sentGUID = nil,
        sentSpellID = nil,
        sentTarget = nil,
    }, Ledger)
    obj._presenceTable = config.presenceTable or obj
    obj._presenceKey = config.presenceKey or "presence"
    obj._holderTable = config.holderTable or obj
    obj._holderKey = config.holderKey or "holderGUID"
    return obj
end
