local _, ns = ...
local NHA = _G.NemHealerAlerts
if not NHA then return end

local C = ns._core
local pairs, ipairs = pairs, ipairs
local C_UnitAuras = C_UnitAuras
local IndexField = C.IndexField
local SafeCall = NHA.SafeCall
local SafeInCombat = NHA.SafeInCombat
local function issecretvalue(value) return NHA.issecretvalue(value) end

-- =============================================================
-- Aura Access
-- =============================================================
NHA.AuraAccess = NHA.AuraAccess or {}
do
    local AA = NHA.AuraAccess

    AA.PRESENT = "PRESENT"
    AA.ABSENT  = "ABSENT"
    AA.UNKNOWN = "UNKNOWN"

    -- Map and Chat are restriction types but sit outside the documented aura union.
    local RELEVANT_RESTRICTIONS = { "Combat", "Encounter", "ChallengeMode", "PvPMatch" }

    local caps

    local function IsFunc(tbl, name)
        if type(tbl) ~= "table" then return false end
        local ok, value = pcall(IndexField, tbl, name)
        return ok and type(value) == "function"
    end

    local function EnumNumber(enumName, field)
        if type(Enum) ~= "table" then return nil end
        local ok, value = pcall(function() return Enum[enumName][field] end)
        if not ok or type(value) ~= "number" then return nil end
        return value
    end

    local function Detect()
        local c = {}
        c.shouldSpellAuraBeSecret = IsFunc(C_Secrets, "ShouldSpellAuraBeSecret")
        c.getSpellAuraSecrecy     = IsFunc(C_Secrets, "GetSpellAuraSecrecy")
        c.shouldAurasBeSecret     = IsFunc(C_Secrets, "ShouldAurasBeSecret")
        c.getRestrictionState     = IsFunc(C_RestrictedActions, "GetAddOnRestrictionState")
        c.getUnitAuraBySpellID    = IsFunc(C_UnitAuras, "GetUnitAuraBySpellID")
        c.getUnitAuras            = IsFunc(C_UnitAuras, "GetUnitAuras")

        c.alwaysSecret    = EnumNumber("SecrecyLevel", "AlwaysSecret")
        c.stateInactive   = EnumNumber("AddOnRestrictionState", "Inactive")
        c.stateActivating = EnumNumber("AddOnRestrictionState", "Activating")
        c.stateActive     = EnumNumber("AddOnRestrictionState", "Active")

        c.restrictionTypes = {}
        local allTypes = true
        for _, name in ipairs(RELEVANT_RESTRICTIONS) do
            local value = EnumNumber("AddOnRestrictionType", name)
            c.restrictionTypes[name] = value
            if value == nil then allTypes = false end
        end

        -- Three readable types out of four cannot prove the union is inactive.
        c.restrictionUsable = c.getRestrictionState and allTypes
                              and c.stateInactive ~= nil
                              and c.stateActivating ~= nil
                              and c.stateActive ~= nil
        c.unitGateUsable    = type(UnitExists) == "function"
                              and type(UnitIsVisible) == "function"

        if not (c.getUnitAuraBySpellID and c.unitGateUsable) then
            c.branch = "unavailable"
        elseif c.shouldSpellAuraBeSecret then
            c.branch = "oracle"
        elseif c.restrictionUsable then
            c.branch = "restriction"
        else
            c.branch = "unavailable"
        end
        return c
    end

    local function Caps()
        if not caps then caps = Detect() end
        return caps
    end
    AA.Caps = Caps
    function AA.Branch() return Caps().branch end

    -- Unused in production; the suites install and remove members between cases.
    function AA.InvalidateCapabilities() caps = nil end

    AA._realSecretPredicate = NHA.issecretvalue
    AA._realCanAccessPredicate = NHA.canaccessvalue
    function AA.SetSecretPredicateForTest(secretFn, canAccessFn)
        C.SetSecretPredicate(secretFn, canAccessFn)
    end

    local observed = {}
    local observedBuild

    local function BuildSignature()
        if type(GetBuildInfo) ~= "function" then return nil end
        local ok, version, build = pcall(GetBuildInfo)
        if not ok or issecretvalue(version) or issecretvalue(build) then return nil end
        return tostring(version) .. "/" .. tostring(build)
    end

    function AA.SyncBuild()
        local signature = BuildSignature()
        -- An unreadable signature discards rather than holding proof under an unknown build.
        if signature == nil or signature ~= observedBuild then
            observed      = {}
            observedBuild = signature
        end
        return observedBuild
    end

    function AA.HasObservation(spellID) return observed[spellID] == true end

    function AA.ObservationCount()
        local count = 0
        for _ in pairs(observed) do count = count + 1 end
        return count
    end

    -- The accessor also returns nil for units that are not visible, so both gates run.
    -- Only a readable boolean decides; any other type is unreadable, not truthy.
    local function ReadUnitBool(fn, unit)
        local ok, value = pcall(fn, unit)
        if not ok or issecretvalue(value) or type(value) ~= "boolean" then return nil end
        return value
    end

    local function UnitQueryable(unit)
        if type(unit) ~= "string" or unit == "" then return false end
        if not Caps().unitGateUsable then return false end
        if ReadUnitBool(UnitExists, unit) ~= true then return false end
        if ReadUnitBool(UnitIsVisible, unit) ~= true then return false end
        return true
    end
    AA.UnitQueryable = UnitQueryable

    -- Tri-state so a readable "no such unit" stays distinguishable from an unreadable one.
    function AA.UnitPresence(unit)
        if type(unit) ~= "string" or unit == "" then return false end
        return ReadUnitBool(UnitExists, unit)
    end

    -- Tri-state so a readable "not visible" stays distinguishable from an unreadable one.
    function AA.UnitVisible(unit)
        if type(unit) ~= "string" or unit == "" then return false end
        return ReadUnitBool(UnitIsVisible, unit)
    end

    -- nil means "cannot dedup on this unit"; it is never returned as a usable key.
    function AA.SafeUnitGUID(unit)
        local ok, guid = pcall(UnitGUID, unit)
        if not ok or issecretvalue(guid) or type(guid) ~= "string" or guid == "" then
            return nil
        end
        return guid
    end

    -- Sentinel stored when PRESENT is known (e.g. own cast) but the holder GUID could not be resolved.
    -- Prevents skipping out-of-range units until a readable scan or full visible roster resolves it.
    local HOLDER_UNKNOWN = {}
    AA.HOLDER_UNKNOWN = HOLDER_UNKNOWN

    -- Group-scan disposition for an existing roster unit:
    --   "scan"    = readable UnitIsVisible == true
    --   "skip"    = readable UnitIsVisible == false AND readable unitGUID ~= lastHolderGUID
    --               (never skips when lastHolderGUID is AA.HOLDER_UNKNOWN)
    --   "unknown" = unreadable visibility, OR readable UnitIsVisible == false with unreadable GUID,
    --               unresolved cast holder (AA.HOLDER_UNKNOWN), or matching lastHolderGUID
    function AA.UnitScanDisposition(unit, unitGUID, lastHolderGUID)
        local visible = AA.UnitVisible(unit)
        if visible == true then return "scan" end
        if visible == false then
            if lastHolderGUID == HOLDER_UNKNOWN then
                return "unknown"
            end
            if not issecretvalue(unitGUID) and type(unitGUID) == "string" and unitGUID ~= "" then
                if lastHolderGUID == nil then
                    return "skip"
                end
                if not issecretvalue(lastHolderGUID) and type(lastHolderGUID) == "string"
                    and unitGUID ~= lastHolderGUID then
                    return "skip"
                end
            end
        end
        return "unknown"
    end

    -- Matches a UNIT_SPELLCAST_SENT target name against the current roster and returns
    -- that unit's readable GUID, or nil when unreadable, unmatched, or ambiguous.
    function AA.ResolveGroupUnitGUIDByName(targetName)
        if issecretvalue(targetName) or type(targetName) ~= "string" or targetName == "" then
            return nil
        end
        local units = NHA:GetGroupUnits()
        if not units then return nil end
        local okRealm, myRealm = pcall(GetRealmName)
        if not okRealm or issecretvalue(myRealm) or type(myRealm) ~= "string" or myRealm == "" then
            myRealm = nil
        end
        local normalizedMyRealm = myRealm and myRealm:gsub("%s+", "") or nil
        local matchedGUID
        for _, unit in ipairs(units) do
            if AA.UnitPresence(unit) == true then
                local okName, name, realm = pcall(UnitName, unit)
                if okName and not issecretvalue(name) and not issecretvalue(realm)
                    and type(name) == "string" and name ~= "" then
                    local matched = (targetName == name)
                    if not matched and type(realm) == "string" and realm ~= "" then
                        local normRealm = realm:gsub("%s+", "")
                        matched = (targetName == (name .. "-" .. realm))
                            or (targetName == (name .. "-" .. normRealm))
                    elseif not matched and (realm == nil or realm == "") and myRealm then
                        matched = (targetName == (name .. "-" .. myRealm))
                            or (targetName == (name .. "-" .. normalizedMyRealm))
                    end
                    if matched then
                        local guid = AA.SafeUnitGUID(unit)
                        if guid == nil then return nil end
                        if matchedGUID == nil then
                            matchedGUID = guid
                        elseif matchedGUID ~= guid then
                            return nil
                        end
                    end
                end
            end
        end
        return matchedGUID
    end

    -- Tri-state roster membership check for a stored holder GUID:
    --   true  = a unit in the current roster has a matching readable GUID
    --   false = roster and every existing unit's GUID are readable, and none matched
    --   nil   = roster unreadable, or any existing unit's existence/GUID is unreadable
    function AA.IsGUIDInGroup(targetGUID)
        if issecretvalue(targetGUID) or type(targetGUID) ~= "string" or targetGUID == "" then
            return nil
        end
        local units = NHA:GetGroupUnits()
        if not units then return nil end
        local sawUnreadable = false
        for _, unit in ipairs(units) do
            local exists = AA.UnitPresence(unit)
            if exists == nil then
                sawUnreadable = true
            elseif exists == true then
                local guid = AA.SafeUnitGUID(unit)
                if guid == nil then
                    sawUnreadable = true
                elseif guid == targetGUID then
                    return true
                end
            end
        end
        if sawUnreadable then return nil end
        return false
    end

    local snapshot = {}

    -- IsAddOnRestrictionActive reports false all through the state-change dispatch.
    local function ReadRestriction(name)
        local c = Caps()
        local typeValue = c.restrictionTypes[name]
        if not c.getRestrictionState or typeValue == nil then return nil end
        local ok, state = pcall(C_RestrictedActions.GetAddOnRestrictionState, typeValue)
        if not ok or issecretvalue(state) or type(state) ~= "number" then return nil end
        return state
    end
    AA.ReadRestriction = ReadRestriction

    function AA.RefreshRestrictions()
        for _, name in ipairs(RELEVANT_RESTRICTIONS) do
            snapshot[name] = ReadRestriction(name)
        end
        return snapshot
    end
    function AA.Snapshot() return snapshot end

    local function CountActiveExcept(exceptName)
        local c = Caps()
        if not c.restrictionUsable then return nil end
        local active = 0
        for _, name in ipairs(RELEVANT_RESTRICTIONS) do
            if name ~= exceptName then
                local state = ReadRestriction(name)
                if state == nil then return nil end   -- unreadable is not inactive
                if state ~= c.stateInactive then active = active + 1 end
            end
        end
        return active
    end

    local function AllRestrictionsInactive()
        return CountActiveExcept(nil) == 0
    end
    AA.AllRestrictionsInactive = AllRestrictionsInactive

    local listeners = {}

    function AA.RegisterRestrictionListener(fn)
        if type(fn) ~= "function" then return false end
        listeners[#listeners + 1] = fn
        return true
    end
    function AA.ClearRestrictionListeners() listeners = {} end

    local function Notify(phase, name)
        for _, fn in ipairs(listeners) do
            SafeCall("AuraAccess:" .. phase, fn, phase, name, snapshot)
        end
    end

    function AA.OnRestrictionStateChanged(restrictionType, state)
        local c = Caps()
        AA.RefreshRestrictions()

        local name
        for _, candidate in ipairs(RELEVANT_RESTRICTIONS) do
            if c.restrictionTypes[candidate] == restrictionType then name = candidate end
        end
        if not name then return end

        if issecretvalue(state) or type(state) ~= "number" then return end
        snapshot[name] = state

        if state == c.stateActivating then
            -- Must seed inside this dispatch; a timer would land after enforcement.
            if CountActiveExcept(name) == 0 then Notify("ACTIVATING", name) end
        elseif state == c.stateInactive then
            if AllRestrictionsInactive() then Notify("DEACTIVATED", name) end
        end
    end

    local function NotAlwaysSecret(spellID)
        local c = Caps()
        if c.getSpellAuraSecrecy and c.alwaysSecret ~= nil then
            local ok, level = pcall(C_Secrets.GetSpellAuraSecrecy, spellID)
            if ok and not issecretvalue(level) and type(level) == "number" then
                return level ~= c.alwaysSecret
            end
        end
        return observed[spellID] == true   -- a same-build read is the only other proof
    end

    local function AurasGenerallySecret()
        if not Caps().shouldAurasBeSecret then return false end
        local ok, secret = pcall(C_Secrets.ShouldAurasBeSecret)
        if not ok or issecretvalue(secret) then return true end   -- unreadable vetoes
        if type(secret) ~= "boolean" then return true end          -- only a plain false clears
        return secret == true
    end

    local function NilMeansAbsent(unit, spellID)
        local c = Caps()
        if not UnitQueryable(unit) then return false end

        if c.branch == "oracle" then
            local ok, secret = pcall(C_Secrets.ShouldSpellAuraBeSecret, spellID)
            if not ok or issecretvalue(secret) then return false end
            return secret == false
        end

        if c.branch == "restriction" then
            return NotAlwaysSecret(spellID)
                   and AllRestrictionsInactive()
                   and not AurasGenerallySecret()
        end

        return false   -- dual-absent or partial: nil is never absence
    end

    -- Only scalars project; a nested table could carry secret values out of the seam.
    local function ReadField(aura, field)
        local ok, value = pcall(IndexField, aura, field)
        if not ok or issecretvalue(value) then return false end
        local kind = type(value)
        if kind ~= "nil" and kind ~= "boolean" and kind ~= "number" and kind ~= "string" then
            return false
        end
        return true, value
    end

    -- A packed array of plain strings only; map keys and gaps are errors, not presence-only.
    local function ValidFieldList(fields)
        local count, seen = #fields, 0
        for key in pairs(fields) do
            if type(key) ~= "number" or key % 1 ~= 0 or key < 1 or key > count then return false end
            seen = seen + 1
        end
        if seen ~= count then return false end
        for index = 1, count do
            local field = fields[index]
            if issecretvalue(field) or type(field) ~= "string" then return false end
        end
        return true
    end

    -- Callers get a fresh table of only what they asked for; raw AuraData never escapes.
    local function Sanitize(aura, fields)
        local out = {}
        for index = 1, #fields do
            local field = fields[index]
            local ok, value = ReadField(aura, field)
            if not ok then return nil end
            out[field] = value
        end
        return out
    end

    -- Ownership must come from sourceUnit, never isFromPlayerOrPlayerPet (which is
    -- true for any player character, including co-healers).
    function AA.IsOwnSource(sourceUnit)
        if issecretvalue(sourceUnit) or type(sourceUnit) ~= "string" or sourceUnit == "" then
            return false
        end
        if sourceUnit == "player" then return true end
        local unitIsUnit = rawget(_G, "UnitIsUnit")
        if type(unitIsUnit) == "function" then
            local ok, same = pcall(unitIsUnit, "player", sourceUnit)
            if ok and not issecretvalue(same) and same == true then
                return true
            end
        end
        return false
    end

    function AA.GetAuraBySpellID(unit, spellID, fields, filter)
        if SafeInCombat() ~= false then return AA.UNKNOWN end
        local c = Caps()
        if not c.getUnitAuraBySpellID then return AA.UNKNOWN end
        if type(unit) ~= "string" or unit == "" then return AA.UNKNOWN end
        if type(spellID) ~= "number" or spellID <= 0 then return AA.UNKNOWN end
        if fields ~= nil and (type(fields) ~= "table" or not ValidFieldList(fields)) then
            return AA.UNKNOWN
        end
        if filter ~= nil and (issecretvalue(filter) or type(filter) ~= "string" or filter == "") then
            return AA.UNKNOWN
        end

        -- Out-of-combat filtered scan prevents a co-healer's matching buff from
        -- shadowing ours when GetUnitAuraBySpellID returns only the first instance.
        if filter and c.getUnitAuras then
            local okList, list = pcall(C_UnitAuras.GetUnitAuras, unit, filter)
            if okList and not issecretvalue(list) and type(list) == "table" then
                for i = 1, #list do
                    local entry = list[i]
                    if not issecretvalue(entry) and type(entry) == "table" then
                        local okID, entrySpellID = ReadField(entry, "spellId")
                        if okID and entrySpellID == spellID then
                            observed[spellID] = true
                            if fields == nil or #fields == 0 then return AA.PRESENT end
                            local data = Sanitize(entry, fields)
                            if data == nil then return AA.UNKNOWN end
                            return AA.PRESENT, data
                        end
                    end
                end
            end
        end

        local ok, aura = pcall(C_UnitAuras.GetUnitAuraBySpellID, unit, spellID)
        if not ok or issecretvalue(aura) then return AA.UNKNOWN end

        if aura ~= nil then
            if type(aura) ~= "table" then return AA.UNKNOWN end
            observed[spellID] = true   -- container readability alone disproves AlwaysSecret
            if fields == nil or #fields == 0 then return AA.PRESENT end
            local data = Sanitize(aura, fields)
            if data == nil then return AA.UNKNOWN end
            return AA.PRESENT, data
        end

        if NilMeansAbsent(unit, spellID) then return AA.ABSENT end
        return AA.UNKNOWN
    end

    AA.SyncBuild()
end

-- Specs must seed inside the ACTIVATING dispatch, so this forwards rather than queues.
NHA.AuraAccess.RegisterRestrictionListener(function(phase, name, snapshot)
    local mod = NHA.activeModule
    if mod and type(mod.OnRestrictionPhase) == "function" then
        mod:OnRestrictionPhase(phase, name, snapshot)
    end
end)

