local ADDON_NAME, ns = ...
local NHA = CreateFrame("Frame")
_G.NemHealerAlerts = NHA

local L = ns.L
NHA.L = L

-- =============================================================
-- Upvalues
-- =============================================================
local pairs, ipairs           = pairs, ipairs
local math_floor, math_max = math.floor, math.max
local string_format           = string.format
local CreateFrame             = CreateFrame
local GetTime                 = GetTime
local CopyTable               = CopyTable
local issecretvalue           = issecretvalue or function() return false end
local canaccessvalue          = rawget(_G, "canaccessvalue") or function() return true end

NHA._realGetTime = GetTime
function NHA.GetTime() return GetTime() end
function NHA._SetClockForTest(fn) GetTime = fn or NHA._realGetTime end
NHA.UI = ns.UI

local C = {}
ns._core = C
local realSecretPredicate = issecretvalue
local realCanAccessPredicate = canaccessvalue
function C.SetSecretPredicate(secretFn, canAccessFn)
    issecretvalue = secretFn or realSecretPredicate
    canaccessvalue = canAccessFn or realCanAccessPredicate
end

local function IsAccessible(value)
    if issecretvalue(value) or value == nil then return false end
    local ok, accessible = pcall(canaccessvalue, value)
    return ok and accessible == true
end

local function IndexField(tbl, key)
    return tbl[key]
end

local function ReadPlainBool(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, value = pcall(fn, ...)
    if not ok or not IsAccessible(value) or type(value) ~= "boolean" then return nil end
    return value
end

local function ReadPlainNumber(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, value = pcall(fn, ...)
    if not ok or not IsAccessible(value) or type(value) ~= "number" then return nil end
    if value ~= value or value == math.huge or value == -math.huge then return nil end
    return value
end

-- Tri-state player combat reader: true (in combat), false (proven out of combat),
-- or nil (unreadable/error). Aura paths must require explicit false.
local function SafeInCombat()
    return ReadPlainBool(rawget(_G, "UnitAffectingCombat"), "player")
end
NHA.SafeInCombat = SafeInCombat

-- Tri-state group readers: true, false, or nil (unreadable/error).
local function SafeInGroup()
    return ReadPlainBool(rawget(_G, "IsInGroup"))
end

function NHA.IsActiveDelve()
    local partyInfo = rawget(_G, "C_PartyInfo")
    if not IsAccessible(partyInfo) or type(partyInfo) ~= "table" then return false end
    local fn = rawget(partyInfo, "IsDelveInProgress")
    if not IsAccessible(fn) or type(fn) ~= "function" then return false end
    local ok, active = pcall(fn)
    if not ok or not IsAccessible(active) or type(active) ~= "boolean" then return false end
    return active == true
end

local function SafeInRaid()
    return ReadPlainBool(rawget(_G, "IsInRaid"))
end

local function SafeNumGroupMembers()
    local count = ReadPlainNumber(rawget(_G, "GetNumGroupMembers"))
    if count == nil or count < 0 or count % 1 ~= 0 then return nil end
    return count
end

local function SafeInCombatLockdown()
    local fn = rawget(_G, "InCombatLockdown")
    if type(fn) ~= "function" then return false end
    return ReadPlainBool(fn) ~= false
end

-- Tri-state special-context readers: true (suppressed), false (proven clear),
-- or nil (available API threw or returned unreadable/secret -> fail closed).
local function ReadVehicleOverrideOrPetBattle()
    local sawUnknown = false
    local hasVehicleFn = rawget(_G, "UnitHasVehicleUI")
    if type(hasVehicleFn) == "function" then
        local hasVehicle = ReadPlainBool(hasVehicleFn, "player")
        if hasVehicle == true then return true end
        if hasVehicle == nil then sawUnknown = true end
    end
    local actionBar = rawget(_G, "C_ActionBar")
    if type(actionBar) == "table" and type(actionBar.HasOverrideActionBar) == "function" then
        local hasOverride = ReadPlainBool(actionBar.HasOverrideActionBar)
        if hasOverride == true then return true end
        if hasOverride == nil then sawUnknown = true end
    end
    local petBattles = rawget(_G, "C_PetBattles")
    if type(petBattles) == "table" and type(petBattles.IsInBattle) == "function" then
        local inPetBattle = ReadPlainBool(petBattles.IsInBattle)
        if inPetBattle == true then return true end
        if inPetBattle == nil then sawUnknown = true end
    end
    if sawUnknown then return nil end
    return false
end

local function ReadOOCMountOrTaxi()
    local sawUnknown = false
    local isMountedFn = rawget(_G, "IsMounted")
    if type(isMountedFn) == "function" then
        local mounted = ReadPlainBool(isMountedFn)
        if mounted == true then return true end
        if mounted == nil then sawUnknown = true end
    end
    local onTaxiFn = rawget(_G, "UnitOnTaxi")
    if type(onTaxiFn) == "function" then
        local onTaxi = ReadPlainBool(onTaxiFn, "player")
        if onTaxi == true then return true end
        if onTaxi == nil then sawUnknown = true end
    end
    if sawUnknown then return nil end
    return false
end

-- Source-tagged diagnostics handle; nil until the shared collector registers us at login.
local NHADiag

local NHA_VERSION = "v12.1.33"
C.NHA_VERSION = NHA_VERSION
C.IsAccessible = IsAccessible
C.IndexField = IndexField

-- =============================================================
-- Error Isolation
-- =============================================================
local function SafeCall(label, func, ...)
    local ok, result = pcall(func, ...)
    if not ok then
        local message = string_format("Nem: Healer Alerts [%s]: %s", label, tostring(result))
        local getErr = rawget(_G, "geterrorhandler")
        local handler = type(getErr) == "function" and getErr()
        if handler then pcall(handler, message) end
    end
    return ok, result
end
NHA.SafeCall = SafeCall

-- Complete Unicode uppercase map for 2-byte UTF-8 sequences:
-- Latin-1 Supplement (U+0080..U+00FF), Latin Extended-A (U+0100..U+017F),
-- Latin Extended-B (U+0180..U+024F), and Basic Cyrillic (U+0430..U+044F, U+0451).
local UPPER_UTF8_2BYTE = {
    -- Latin-1 Supplement (33)
    ["\194\181"] = "\206\156", ["\195\159"] = "\083\083", ["\195\160"] = "\195\128", ["\195\161"] = "\195\129",
    ["\195\162"] = "\195\130", ["\195\163"] = "\195\131", ["\195\164"] = "\195\132", ["\195\165"] = "\195\133",
    ["\195\166"] = "\195\134", ["\195\167"] = "\195\135", ["\195\168"] = "\195\136", ["\195\169"] = "\195\137",
    ["\195\170"] = "\195\138", ["\195\171"] = "\195\139", ["\195\172"] = "\195\140", ["\195\173"] = "\195\141",
    ["\195\174"] = "\195\142", ["\195\175"] = "\195\143", ["\195\176"] = "\195\144", ["\195\177"] = "\195\145",
    ["\195\178"] = "\195\146", ["\195\179"] = "\195\147", ["\195\180"] = "\195\148", ["\195\181"] = "\195\149",
    ["\195\182"] = "\195\150", ["\195\184"] = "\195\152", ["\195\185"] = "\195\153", ["\195\186"] = "\195\154",
    ["\195\187"] = "\195\155", ["\195\188"] = "\195\156", ["\195\189"] = "\195\157", ["\195\190"] = "\195\158",
    ["\195\191"] = "\197\184",
    -- Latin Extended-A (64)
    ["\196\129"] = "\196\128", ["\196\131"] = "\196\130", ["\196\133"] = "\196\132", ["\196\135"] = "\196\134",
    ["\196\137"] = "\196\136", ["\196\139"] = "\196\138", ["\196\141"] = "\196\140", ["\196\143"] = "\196\142",
    ["\196\145"] = "\196\144", ["\196\147"] = "\196\146", ["\196\149"] = "\196\148", ["\196\151"] = "\196\150",
    ["\196\153"] = "\196\152", ["\196\155"] = "\196\154", ["\196\157"] = "\196\156", ["\196\159"] = "\196\158",
    ["\196\161"] = "\196\160", ["\196\163"] = "\196\162", ["\196\165"] = "\196\164", ["\196\167"] = "\196\166",
    ["\196\169"] = "\196\168", ["\196\171"] = "\196\170", ["\196\173"] = "\196\172", ["\196\175"] = "\196\174",
    ["\196\177"] = "\073",     ["\196\179"] = "\196\178", ["\196\181"] = "\196\180", ["\196\183"] = "\196\182",
    ["\196\186"] = "\196\185", ["\196\188"] = "\196\187", ["\196\190"] = "\196\189", ["\197\128"] = "\196\191",
    ["\197\130"] = "\197\129", ["\197\132"] = "\197\131", ["\197\134"] = "\197\133", ["\197\136"] = "\197\135",
    ["\197\137"] = "\202\188\078", ["\197\139"] = "\197\138", ["\197\141"] = "\197\140", ["\197\143"] = "\197\142",
    ["\197\145"] = "\197\144", ["\197\147"] = "\197\146", ["\197\149"] = "\197\148", ["\197\151"] = "\197\150",
    ["\197\153"] = "\197\152", ["\197\155"] = "\197\154", ["\197\157"] = "\197\156", ["\197\159"] = "\197\158",
    ["\197\161"] = "\197\160", ["\197\163"] = "\197\162", ["\197\165"] = "\197\164", ["\197\167"] = "\197\166",
    ["\197\169"] = "\197\168", ["\197\171"] = "\197\170", ["\197\173"] = "\197\172", ["\197\175"] = "\197\174",
    ["\197\177"] = "\197\176", ["\197\179"] = "\197\178", ["\197\181"] = "\197\180", ["\197\183"] = "\197\182",
    ["\197\186"] = "\197\185", ["\197\188"] = "\197\187", ["\197\190"] = "\197\189", ["\197\191"] = "\083",
    -- Latin Extended-B (88)
    ["\198\128"] = "\201\131", ["\198\131"] = "\198\130", ["\198\133"] = "\198\132", ["\198\136"] = "\198\135",
    ["\198\140"] = "\198\139", ["\198\146"] = "\198\145", ["\198\149"] = "\199\182", ["\198\153"] = "\198\152",
    ["\198\154"] = "\200\189", ["\198\155"] = "\234\159\156", ["\198\158"] = "\200\160", ["\198\161"] = "\198\160", ["\198\163"] = "\198\162",
    ["\198\165"] = "\198\164", ["\198\168"] = "\198\167", ["\198\173"] = "\198\172", ["\198\176"] = "\198\175",
    ["\198\180"] = "\198\179", ["\198\182"] = "\198\181", ["\198\185"] = "\198\184", ["\198\189"] = "\198\188",
    ["\198\191"] = "\199\183", ["\199\133"] = "\199\132", ["\199\134"] = "\199\132", ["\199\136"] = "\199\135",
    ["\199\137"] = "\199\135", ["\199\139"] = "\199\138", ["\199\140"] = "\199\138", ["\199\142"] = "\199\141",
    ["\199\144"] = "\199\143", ["\199\146"] = "\199\145", ["\199\148"] = "\199\147", ["\199\150"] = "\199\149",
    ["\199\152"] = "\199\151", ["\199\154"] = "\199\153", ["\199\156"] = "\199\155", ["\199\157"] = "\198\142",
    ["\199\159"] = "\199\158", ["\199\161"] = "\199\160", ["\199\163"] = "\199\162", ["\199\165"] = "\199\164",
    ["\199\167"] = "\199\166", ["\199\169"] = "\199\168", ["\199\171"] = "\199\170", ["\199\173"] = "\199\172",
    ["\199\175"] = "\199\174", ["\199\176"] = "\074\204\140", ["\199\178"] = "\199\177", ["\199\179"] = "\199\177",
    ["\199\181"] = "\199\180", ["\199\185"] = "\199\184", ["\199\187"] = "\199\186", ["\199\189"] = "\199\188",
    ["\199\191"] = "\199\190", ["\200\129"] = "\200\128", ["\200\131"] = "\200\130", ["\200\133"] = "\200\132",
    ["\200\135"] = "\200\134", ["\200\137"] = "\200\136", ["\200\139"] = "\200\138", ["\200\141"] = "\200\140",
    ["\200\143"] = "\200\142", ["\200\145"] = "\200\144", ["\200\147"] = "\200\146", ["\200\149"] = "\200\148",
    ["\200\151"] = "\200\150", ["\200\153"] = "\200\152", ["\200\155"] = "\200\154", ["\200\157"] = "\200\156",
    ["\200\159"] = "\200\158", ["\200\163"] = "\200\162", ["\200\165"] = "\200\164", ["\200\167"] = "\200\166",
    ["\200\169"] = "\200\168", ["\200\171"] = "\200\170", ["\200\173"] = "\200\172", ["\200\175"] = "\200\174",
    ["\200\177"] = "\200\176", ["\200\179"] = "\200\178", ["\200\188"] = "\200\187", ["\200\191"] = "\226\177\190",
    ["\201\128"] = "\226\177\191", ["\201\130"] = "\201\129", ["\201\135"] = "\201\134", ["\201\137"] = "\201\136",
    ["\201\139"] = "\201\138", ["\201\141"] = "\201\140", ["\201\143"] = "\201\142",
    -- Basic Cyrillic (33)
    ["\208\176"] = "\208\144", ["\208\177"] = "\208\145", ["\208\178"] = "\208\146", ["\208\179"] = "\208\147",
    ["\208\180"] = "\208\148", ["\208\181"] = "\208\149", ["\208\182"] = "\208\150", ["\208\183"] = "\208\151",
    ["\208\184"] = "\208\152", ["\208\185"] = "\208\153", ["\208\186"] = "\208\154", ["\208\187"] = "\208\155",
    ["\208\188"] = "\208\156", ["\208\189"] = "\208\157", ["\208\190"] = "\208\158", ["\208\191"] = "\208\159",
    ["\209\128"] = "\208\160", ["\209\129"] = "\208\161", ["\209\130"] = "\208\162", ["\209\131"] = "\208\163",
    ["\209\132"] = "\208\164", ["\209\133"] = "\208\165", ["\209\134"] = "\208\166", ["\209\135"] = "\208\167",
    ["\209\136"] = "\208\168", ["\209\137"] = "\208\169", ["\209\138"] = "\208\170", ["\209\139"] = "\208\171",
    ["\209\140"] = "\208\172", ["\209\141"] = "\208\173", ["\209\142"] = "\208\174", ["\209\143"] = "\208\175",
    ["\209\145"] = "\208\129",
}

local function UpperUTF8(s)
    if type(s) ~= "string" or s == "" then return s end
    local sbyte, schar, ssub = string.byte, string.char, string.sub
    local out = {}
    local i, len = 1, #s
    while i <= len do
        local b1 = sbyte(s, i)
        if b1 == 0x7C and i < len then
            -- Preserve WoW escape sequences (|cAARRGGBB, |r, ||) intact.
            local b2 = sbyte(s, i + 1)
            if b2 == 0x63 and i + 9 <= len and ssub(s, i + 2, i + 9):match("^[0-9a-fA-F]+$") then
                out[#out + 1] = ssub(s, i, i + 9)
                i = i + 10
            elseif b2 == 0x72 or b2 == 0x7C then
                out[#out + 1] = ssub(s, i, i + 1)
                i = i + 2
            else
                out[#out + 1] = "|"
                i = i + 1
            end
        elseif b1 >= 0x61 and b1 <= 0x7A then
            out[#out + 1] = schar(b1 - 32)
            i = i + 1
        elseif b1 >= 0xC2 and b1 <= 0xDF and i < len then
            local seq = ssub(s, i, i + 1)
            out[#out + 1] = UPPER_UTF8_2BYTE[seq] or seq
            i = i + 2
        elseif b1 >= 0xE0 and b1 <= 0xEF and i + 2 <= len then
            out[#out + 1] = ssub(s, i, i + 2)
            i = i + 3
        elseif b1 >= 0xF0 and b1 <= 0xF4 and i + 3 <= len then
            out[#out + 1] = ssub(s, i, i + 3)
            i = i + 4
        else
            out[#out + 1] = ssub(s, i, i)
            i = i + 1
        end
    end
    return table.concat(out)
end
NHA._UpperUTF8 = UpperUTF8

local function GetAlertString(alert, field)
    if alert.spellName and alert[field]:find("%s", 1, true) then
        local value = alert.spellLookupFailed and L:GetDefaultString(alert[field]) or L[alert[field]]
        local name = alert.spellName
        if field == "label" and (alert.spellLookupFailed or L:GetLocale() == "enUS") then
            name = alert.spellFallback
        end
        if field == "text" and (alert.spellLookupFailed or L:GetLocale() == "enUS") and alert.textSpellFallback then
            name = alert.textSpellFallback
        elseif field == "text" then
            name = UpperUTF8(name)
        end
        return string_format(value, name)
    end
    return L[alert[field]]
end

local function ColorText(hex, text)
    return "|c" .. hex .. text .. "|r"
end

function NHA:ResolveAlertSpellNames(alerts, spellAPI, isSecret, skipRequest)
    local checkSecret = isSecret or issecretvalue
    local pendingSpellIDs
    for _, alert in ipairs(alerts) do
        if alert.spellID then
            local name
            if spellAPI and spellAPI.GetSpellInfo then
                local ok, info = pcall(spellAPI.GetSpellInfo, alert.spellID)
                if ok and not checkSecret(info) and type(info) == "table" then
                    local okName, candidate = pcall(IndexField, info, "name")
                    if okName and not checkSecret(candidate) and type(candidate) == "string" and candidate ~= "" then
                        name = candidate
                    end
                end
            end
            alert.spellLookupFailed = name == nil
            alert.spellName = name or alert.spellFallback
            if alert.spellLookupFailed and not skipRequest then
                pendingSpellIDs = pendingSpellIDs or {}
                pendingSpellIDs[alert.spellID] = true
            end
        end
    end
    if pendingSpellIDs then
        self._pendingSpellNameIDs = self._pendingSpellNameIDs or {}
        local requestLoad = spellAPI and spellAPI.RequestLoadSpellData
        for spellID in pairs(pendingSpellIDs) do
            self._pendingSpellNameIDs[spellID] = true
            if type(requestLoad) == "function" then
                pcall(requestLoad, spellID)
            end
        end
    end
end

-- =============================================================
-- Class Detection
-- =============================================================
local activeClass = nil

local function GetActiveClass()
    local uc = rawget(_G, "UnitClass")
    if not uc then return nil end
    local _, class = uc("player")
    return class
end


-- =============================================================
-- Spec Module Registry
-- =============================================================
NHA.specModules     = {}
NHA.activeModule    = nil
NHA.activeModuleKey = nil

local SPEC_CONTRACT = { "class", "specID", "specName", "alerts", "defaults", "state", "Evaluate" }
local registeredAlertKeys = {}

function NHA:RegisterSpec(key, mod)
    for _, field in ipairs(SPEC_CONTRACT) do
        if mod[field] == nil then
            error(("NHA spec %q is missing required field/method %q"):format(tostring(key), field), 2)
        end
    end
    local seenAlertKeys = {}
    local alertByKey = {}
    for _, alert in ipairs(mod.alerts) do
        local alertKey = alert and alert.key
        if type(alertKey) ~= "string" or alertKey == "" then
            error(("NHA spec %q has an invalid alert key"):format(tostring(key)), 2)
        end
        if seenAlertKeys[alertKey] then
            error(("NHA spec %q has duplicate alert key %q"):format(tostring(key), alertKey), 2)
        end
        if registeredAlertKeys[alertKey] then
            error(("NHA spec %q reuses alert key %q from %q")
                :format(tostring(key), alertKey, registeredAlertKeys[alertKey]), 2)
        end
        seenAlertKeys[alertKey] = true
        alert._activeKey       = alertKey .. "Active"
        alert._enabledKey      = alertKey .. "Enabled"
        alert._evidenceKey     = alertKey .. "Evidence"
        alert._wasActiveKey    = alertKey .. "WasActive"
        alert._soundEnabledKey = alertKey .. "SoundEnabled"
        alert._soundNameKey    = alertKey .. "SoundName"
        alertByKey[alertKey]   = alert
    end
    mod._alertByKey = alertByKey
    for alertKey in pairs(seenAlertKeys) do registeredAlertKeys[alertKey] = key end
    self.specModules[key] = mod
end

local function FindActiveModule(allowCache)
    if not activeClass then return nil, nil end
    local currentSpecID = NHA.GetSpecID(allowCache)
    if not currentSpecID then return nil, nil end
    for key, mod in pairs(NHA.specModules) do
        if mod.class == activeClass and mod.specID == currentSpecID then
            return key, mod, currentSpecID
        end
    end
    return nil, nil, currentSpecID
end

local function IsFullyImplemented()
    return NHA.activeModule ~= nil
end
C.GetAlertString = GetAlertString
C.IsFullyImplemented = IsFullyImplemented

-- =============================================================
-- Class Theme Colors
-- =============================================================
local CLASS_THEME_DEFAULT = { r=0, g=0.8, b=1.0 }  -- #00CCFF

local function GetClassTheme()
    local cls = activeClass
    local uc = rawget(_G, "UnitClass")
    if not cls and uc then
        local _, c = uc("player")
        cls = c
    end
    if cls and C_ClassColor and C_ClassColor.GetClassColor then
        local col = C_ClassColor.GetClassColor(cls)
        if col then return col.r, col.g, col.b end
    end
    return CLASS_THEME_DEFAULT.r, CLASS_THEME_DEFAULT.g, CLASS_THEME_DEFAULT.b
end
C.GetClassTheme = GetClassTheme

local coreState = {
    unlocked       = false,
    testMode       = false,
    testTicker     = nil,
    -- Single Alert Mode. Both are written only by Evaluate; OnUpdate reads them.
    singleActive   = false,  -- the mode is on for the current live or preview pass
    displayKey     = nil,    -- the winning alert key, or nil when nothing qualifies
}
C.coreState = coreState

local function Msg(text)
    -- Mirrored so /nha debug output lands in diagnostics as well as chat.
    if NHADiag then NHADiag:Log("nha", "%s", tostring(text)) end
    if DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage(
            "|cff66ccffNem: Healer Alerts:|r " .. tostring(text))
    end
end

local function CmdLine(command, description)
    return "  " .. ColorText("ffffd700", command) .. "  —  " .. description
end

local function AliasCmdLine(command)
    return "  " .. string_format(L["(All commands also work with %s)"], ColorText("ffffd700", command))
end

local function ResolveRelativeFrame(db)
    if db.relativeTo and db.relativeTo ~= "UIParent" then
        return _G[db.relativeTo] or UIParent
    end
    return UIParent
end

NHA.Msg           = Msg
function NHA.issecretvalue(value) return issecretvalue(value) end
function NHA.canaccessvalue(value) return canaccessvalue(value) end

local function IsKnownSpell(spellID)
    if C_SpellBook and C_SpellBook.IsSpellKnownOrInSpellBook then
        local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player
        local ok, known = pcall(C_SpellBook.IsSpellKnownOrInSpellBook, spellID, bank, true)
        if ok and IsAccessible(known) then return known == true end
    end
    if IsPlayerSpell then
        local ok, known = pcall(IsPlayerSpell, spellID)
        if ok and IsAccessible(known) then return known == true end
    end
    return nil
end

local function AnyKnownSpell(spellIDs)
    local sawFalse, sawUnreadable = false, false
    for _, spellID in ipairs(spellIDs) do
        local known = IsKnownSpell(spellID)
        if known == true then return true end
        if known == false then sawFalse = true else sawUnreadable = true end
    end
    if sawFalse and not sawUnreadable then return false end
    return nil
end

NHA.IsKnownSpell = IsKnownSpell
NHA.AnyKnownSpell = AnyKnownSpell

-- =============================================================
-- Alert Helpers
-- =============================================================
NHA.AlertHelpers = NHA.AlertHelpers or {}
do
    local AH = NHA.AlertHelpers
    function AH.UpdateReady(state, key, ready, soundKey)
        state[key .. "Evidence"] = ready
        state[key .. "Active"] = ready == true
        if ready ~= nil then
            if ready and not state[key .. "WasActive"] then
                NHA:PlayAlertSound(soundKey or key)
            end
            state[key .. "WasActive"] = ready
        end
        return ready
    end
    local SAFE_POWER_TYPES = { [4]=true, [5]=true, [7]=true, [9]=true, [12]=true, [16]=true, [19]=true }

    local function _readNumber(v) return v + 0 end
    local function SafeNum(val, fallback)
        if not IsAccessible(val) then return fallback end
        local ok, result = pcall(_readNumber, val)
        if ok then return result end
        return fallback
    end

    function AH.ReadSafePower(powerTypeIndex)
        if not SAFE_POWER_TYPES[powerTypeIndex] or not UnitPower or not UnitPowerMax then return nil, nil end
        if C_Secrets and C_Secrets.GetPowerTypeSecrecy
           and Enum and Enum.SecrecyLevel and Enum.SecrecyLevel.NeverSecret ~= nil then
            local ok, secrecy = pcall(C_Secrets.GetPowerTypeSecrecy, powerTypeIndex)
            if not ok or not IsAccessible(secrecy)
               or secrecy ~= Enum.SecrecyLevel.NeverSecret then return nil, nil end
        end
        if C_Secrets and C_Secrets.ShouldUnitPowerBeSecret then
            local ok, secret = pcall(C_Secrets.ShouldUnitPowerBeSecret, "player", powerTypeIndex)
            if not ok or not IsAccessible(secret) or secret == true then return nil, nil end
        end
        if C_Secrets and C_Secrets.ShouldUnitPowerMaxBeSecret then
            local ok, secret = pcall(C_Secrets.ShouldUnitPowerMaxBeSecret, "player", powerTypeIndex)
            if not ok or not IsAccessible(secret) or secret == true then return nil, nil end
        end
        local okC, rawCur = pcall(UnitPower, "player", powerTypeIndex)
        local okM, rawMax = pcall(UnitPowerMax, "player", powerTypeIndex)
        if not okC or not okM then return nil, nil end
        local cur = SafeNum(rawCur, nil)
        local max = SafeNum(rawMax, nil)
        if cur == nil or max == nil or max < 1 then return nil, nil end
        return cur, max
    end

    function AH.EvalPowerCap(stateSlot, powerTypeIndex, soundKey)
        local modState = NHA.activeModule and NHA.activeModule.state
        if modState then modState[soundKey .. "Evidence"] = nil end
        stateSlot.current, stateSlot.max = nil, nil
        local cur, max = AH.ReadSafePower(powerTypeIndex)
        if cur == nil or max == nil then return false end
        local isCapped = (cur >= max)
        if modState then modState[soundKey .. "Evidence"] = isCapped end
        if isCapped and not stateSlot.wasCapped then
            NHA:PlayAlertSound(soundKey)
        end
        stateSlot.current   = cur
        stateSlot.max       = max
        stateSlot.wasCapped = isCapped
        return isCapped
    end
end

-- =============================================================
-- Cached Group Unit List
-- =============================================================
local groupUnitsCache = {}
local groupUnitsDirty = true
local groupUnitsInRaid, groupUnitsInGroup, groupUnitsCount = nil, nil, nil

local function InvalidateGroupUnitsCache()
    groupUnitsDirty = true
end

-- Returns the authoritative roster list, or nil when raid/group classification
-- or member count is unreadable (fail closed; never aggregate absence over a partial set).
local function GetGroupUnits()
    local inRaid = SafeInRaid()
    local inGroup = SafeInGroup()
    if inRaid == nil or inGroup == nil then
        groupUnitsDirty = true
        return nil
    end
    local count = 0
    if inRaid or inGroup then
        count = SafeNumGroupMembers()
        if count == nil or count < 1 then
            groupUnitsDirty = true
            return nil
        end
    end
    if not groupUnitsDirty
        and groupUnitsInRaid == inRaid
        and groupUnitsInGroup == inGroup
        and groupUnitsCount == count then
        return groupUnitsCache
    end
    groupUnitsDirty = false
    groupUnitsInRaid, groupUnitsInGroup, groupUnitsCount = inRaid, inGroup, count
    wipe(groupUnitsCache)
    groupUnitsCache[1] = "player"
    if inRaid then
        for i = 1, count do
            groupUnitsCache[#groupUnitsCache+1] = "raid"..i
        end
    elseif inGroup then
        for i = 1, count - 1 do
            groupUnitsCache[#groupUnitsCache+1] = "party"..i
        end
    end
    return groupUnitsCache
end

NHA.GetGroupUnits = GetGroupUnits

-- An unreadable GUID would collapse every such unit onto one shared cache key.
function NHA.GetGroupCacheKey(unit)
    return NHA.AuraAccess.SafeUnitGUID(unit) or unit
end

-- =============================================================
-- Spec Helpers
-- =============================================================
-- C_SpecializationInfo is the 12.x home; the globals persist only as a legacy fallback.
local function SpecIndex()
    if C_SpecializationInfo and C_SpecializationInfo.GetSpecialization then
        local ok, idx = pcall(C_SpecializationInfo.GetSpecialization)
        if ok and not issecretvalue(idx) and idx ~= nil then return idx end
    end
    if type(GetSpecialization) ~= "function" then return nil end
    local ok, idx = pcall(GetSpecialization)
    if ok and not issecretvalue(idx) and idx ~= nil then return idx end
    return nil
end

local function SpecIDForIndex(idx)
    if C_SpecializationInfo and C_SpecializationInfo.GetSpecializationInfo then
        local ok, specID = pcall(C_SpecializationInfo.GetSpecializationInfo, idx)
        if ok and not issecretvalue(specID) and specID then return specID end
    end
    if type(GetSpecializationInfo) ~= "function" then return nil end
    local ok, specID = pcall(GetSpecializationInfo, idx)
    if ok and not issecretvalue(specID) and specID then return specID end
    return nil
end

local specIDCache, specReadDegraded = nil, false

function NHA.GetSpecID(allowCache)
    local idx = SpecIndex()
    if not idx then
        if not specReadDegraded then
            specReadDegraded = true
            if NHADiag then NHADiag:Log("spec", "GetSpecID index unavailable; cached=%s", tostring(specIDCache)) end
        end
        if allowCache ~= false then return specIDCache end
        return nil
    end

    local specID = SpecIDForIndex(idx)
    if specID then
        specIDCache = specID
        if specReadDegraded then
            specReadDegraded = false
            if NHADiag then NHADiag:Log("spec", "GetSpecID live read recovered (%s)", tostring(specID)) end
        end
        return specID
    end

    for i = 1, 4 do
        local sID = SpecIDForIndex(i)
        if sID then
            for _, mod in pairs(NHA.specModules) do
                if mod.class == activeClass and mod.specID == sID then
                    if SpecIndex() == i then
                        specIDCache = sID
                        specReadDegraded = false
                        return sID
                    end
                end
            end
        end
    end

    if not specReadDegraded then
        specReadDegraded = true
        if NHADiag then NHADiag:Log("spec", "GetSpecID live read unavailable; cached=%s", tostring(specIDCache)) end
    end
    if allowCache ~= false then return specIDCache end
    return nil
end

-- =============================================================
-- Forward-declare Evaluate
-- =============================================================
local Evaluate

-- =============================================================
-- ScheduleEvaluate
-- =============================================================
local evaluatePending = false
local evaluateGeneration = 0
local dispatching = false
local dispatchEvalRequested = false
local dispatchEvalDelay = nil

local function ScheduleEvaluate(delay)
    if dispatching then
        if not dispatchEvalRequested then
            dispatchEvalRequested = true
            dispatchEvalDelay = delay
        elseif delay == nil or (dispatchEvalDelay ~= nil and delay < dispatchEvalDelay) then
            dispatchEvalDelay = delay
        end
        return
    end
    if evaluatePending then return end
    evaluatePending = true
    local generation = evaluateGeneration
    C_Timer.After(delay or 0, function()
        if evaluateGeneration ~= generation then return end
        evaluatePending = false
        Evaluate()
    end)
end

NHA.ScheduleEvaluate = ScheduleEvaluate

function NHA._ResetSchedulerForTest()
    evaluatePending = false
    evaluateGeneration = evaluateGeneration + 1
end

function C.GetEvaluatePending() return evaluatePending end
function C.GetEvaluateGeneration() return evaluateGeneration end
function C.SetSchedulerState(pending, gen)
    evaluatePending = pending
    if gen ~= nil then evaluateGeneration = gen end
end

-- =============================================================
-- Display Frame
-- =============================================================
local function ResetBreathCache(f)
    if not f then return end
    f._breathMask = nil
    f._breathStyle = nil
    f._breathPlaying = nil
    f._breathShown = nil
end

local function CreateDisplay()
    local db = NHA.db
    local UI = ns.UI

    local f = CreateFrame("Frame", "NemHealerAlertsFrame", UIParent,
        BackdropTemplateMixin and "BackdropTemplate" or nil)
    f:SetSize(900, 240)
    f:SetPoint(db.point or "CENTER", ResolveRelativeFrame(db),
               db.relativePoint or "CENTER", db.x or 0, db.y or 180)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(false)

    local mover
    if UI and UI.CreateMoverFrame then
        mover = UI.CreateMoverFrame(f, {
            name          = "NemHealerAlertsMoverFrame",
            target        = f,
            frameParent   = f,
            title         = L["Alert frame unlocked. Drag to reposition."],
            width         = 900,
            height        = 240,
            minHeight     = 80,
            defaultY      = C.CORE_DEFAULTS.y,
            strata        = "DIALOG",
            fontPath      = C.ResolveUIFont(),
            theme         = GetClassTheme,
            snapThreshold = 3,
            minY          = -400,
            maxY          = 400,
            canDrag       = function() return coreState.unlocked end,
            onDragStop    = function(point, relativeToName, relativePoint, x, y)
                NHA.db.point         = point
                NHA.db.relativeTo    = relativeToName or "UIParent"
                NHA.db.relativePoint = relativePoint
                NHA.db.x             = x
                NHA.db.y             = y
                if NHA.RefreshPreview then NHA.RefreshPreview() end
            end,
        })
    else
        mover = CreateFrame("Frame", "NemHealerAlertsMoverFrame", f,
            BackdropTemplateMixin and "BackdropTemplate" or nil)
        mover:SetAllPoints(f)
        mover:Hide()
    end
    NHA.mover = mover

    local breathGroup
    if UI and UI.CreateBreathingTierGroup then
        breathGroup = UI.CreateBreathingTierGroup(f, {
            flashStyle = db.flashStyle or "pulse",
            enabled    = db.flash ~= false,
            autoPlay   = false,
        })
        f.breathGroup = breathGroup
        f.flashGroup = {
            IsPlaying = function()
                for id = 1, 4 do
                    local t = breathGroup.tiers[id]
                    if t and t.ag and t.ag.IsPlaying and t.ag:IsPlaying() then return true end
                end
                return false
            end,
            Play = function()
                ResetBreathCache(f)
                breathGroup:Play()
            end,
            Stop = function()
                ResetBreathCache(f)
                breathGroup:Stop()
            end,
        }
    else
        local ag = f:CreateAnimationGroup()
        ag:SetLooping("REPEAT")
        local a1 = ag:CreateAnimation("Alpha")
        a1:SetFromAlpha(1); a1:SetToAlpha(0.15); a1:SetDuration(0.45); a1:SetOrder(1)
        local a2 = ag:CreateAnimation("Alpha")
        a2:SetFromAlpha(0.15); a2:SetToAlpha(1); a2:SetDuration(0.45); a2:SetOrder(2)
        f.flashGroup = ag
        f.flashAnims = { a1, a2 }
    end

    if f.SetBackdrop then
        f:SetBackdrop({
            edgeFile = "Interface\\Buttons\\WHITE8x8",
            edgeSize = 1,
        })
        local br, bg, bb = GetClassTheme()
        f:SetBackdropBorderColor(br, bg, bb, 0)
        f.hasBorder = true
    end

    f._activeTiers = { false, false, false, false }
    ResetBreathCache(f)
    f:SetScript("OnHide", ResetBreathCache)
    f:SetScript("OnShow", ResetBreathCache)
    f.alertRows  = {}

    NHA.display = f
end

-- =============================================================
-- Alert Y resolution
--
-- Offsets are stored unscaled, in the same units as the spec files, because
-- ApplyDisplaySettings multiplies by fontSize/25 at apply time. Storing pre-scaled
-- numbers would make a saved position drift whenever the font size changed.
-- =============================================================
local ALERT_OFFSET_LIMIT = 400
local COLLAPSED_ALERT_Y = 0

local function ClampAlertOffset(v)
    if type(v) ~= "number" then return nil end
    if v ~= v or v == math.huge or v == -math.huge then return nil end
    v = math_floor(v + 0.5)
    if v >  ALERT_OFFSET_LIMIT then return  ALERT_OFFSET_LIMIT end
    if v < -ALERT_OFFSET_LIMIT then return -ALERT_OFFSET_LIMIT end
    return v
end
NHA.ClampAlertOffset = ClampAlertOffset

-- Three-way precedence: Single Alert Mode collapse > saved per-alert override > spec default.
local function ResolveAlertY(alert)
    local db = NHA.db
    if not db then return alert.yOffset or 0 end
    if db.singleAlertMode then return COLLAPSED_ALERT_Y end
    local saved = db.alertOffsets and db.alertOffsets[alert.key]
    return saved or alert.yOffset or 0
end
NHA.ResolveAlertY = ResolveAlertY

-- The timer keeps its -20 relationship to whatever base the alert resolved to, so moving
-- an alert never leaves its countdown behind. A spec-authored timerYOffset still wins,
-- but only while the user has not moved that alert themselves.
local function ResolveTimerY(alert)
    local db = NHA.db
    if db and db.singleAlertMode then return COLLAPSED_ALERT_Y - 20 end
    local saved = db and db.alertOffsets and db.alertOffsets[alert.key]
    if saved then return saved - 20 end
    return alert.timerYOffset or ((alert.yOffset or 0) - 20)
end
NHA.ResolveTimerY = ResolveTimerY

-- =============================================================
-- Single Alert Mode — winner selection
--
-- Runs in the core, once per Evaluate, over the Active flags the spec just wrote. It is
-- deliberately not a per-spec function: duplicating it into seven modules would desync
-- from the Enabled checkboxes and force every future alert to be registered twice.
-- =============================================================
local ResolveDisplayWinner

local function OwnerWakeCallback()
    if NHA.activeModule ~= coreState._ownerMod or coreState.suspendedUntil ~= coreState._ownerDeadline then return end
    coreState.ownerWake = nil
    coreState._ownerMod = nil
    coreState._ownerDeadline = nil
    coreState.displayKey = ResolveDisplayWinner()
    if C.DrainPendingVoice then C.DrainPendingVoice() end
    if NHA._ArmDisplayOnUpdate then NHA._ArmDisplayOnUpdate() end
end

ResolveDisplayWinner = function()
    local db  = NHA.db
    local mod = NHA.activeModule
    if not db or not mod or not mod.alerts or not mod.state then return nil, nil end

    local state     = mod.state
    local incumbent = coreState.ownerKey or coreState.displayKey
    local bestKey, bestRank
    local heldKey, heldRank
    for index, alert in ipairs(mod.alerts) do
        local key = alert.key
        -- Both conditions matter: some specs set Active regardless of the enable
        -- checkbox, and a disabled alert must never occupy or block the slot.
        if state[alert._activeKey or (key .. "Active")] and db[alert._enabledKey or (key .. "Enabled")] then
            -- A missing rank is a spec bug. Declaration order is the emergency tiebreak,
            -- offset past every authored rank so it can never outrank a real one.
            local rank = alert.rank or (1000 + index)
            if not bestRank or rank < bestRank then
                bestKey, bestRank = key, rank
            end
            if key == incumbent then
                heldKey, heldRank = key, rank
            end
        end
    end
    -- The slot is non-preemptive: whoever holds it keeps it until the alert resolves.
    -- Rank decides who takes the slot next, never who may interrupt the alert the player
    -- is currently acting on. A better-ranked alert that arrives mid-hold waits its turn,
    -- and that includes rank 1 -- David's call, 2026-08-21, after live testing showed
    -- Penance repeatedly stealing the slot from an uncast Mind Blast.
    if heldKey then
        if coreState.ownerWake then coreState.ownerWake:Cancel(); coreState.ownerWake = nil end
        coreState.ownerKey, coreState.suspendedUntil = heldKey, nil
        coreState._ownerMod, coreState._ownerDeadline = nil, nil
        return heldKey, heldRank
    end
    -- Preview exclusions are explicit local facts, never uncertain gameplay evidence.
    local incAlert = incumbent and mod._alertByKey and mod._alertByKey[incumbent]
    local incEnabledKey = incAlert and incAlert._enabledKey or (incumbent and (incumbent .. "Enabled"))
    local incEvidenceKey = incAlert and incAlert._evidenceKey or (incumbent and (incumbent .. "Evidence"))
    if not coreState.testMode and incumbent and db[incEnabledKey] and state[incEvidenceKey] == nil then
        if not coreState.suspendedUntil then
            coreState.ownerKey = incumbent
            coreState.suspendedUntil = GetTime() + 2
            coreState._ownerMod = mod
            coreState._ownerDeadline = coreState.suspendedUntil
            coreState.ownerWake = C_Timer.NewTimer(2, OwnerWakeCallback)
        end
        if GetTime() < coreState.suspendedUntil then return nil, nil end
    end
    if coreState.ownerWake then coreState.ownerWake:Cancel(); coreState.ownerWake = nil end
    coreState.ownerKey, coreState.suspendedUntil = bestKey, nil
    coreState._ownerMod, coreState._ownerDeadline = nil, nil
    return bestKey, bestRank
end

-- Leaving the mode, combat, or the group must not strand a winner on screen.
local function ClearDisplayWinner()
    if coreState.ownerWake then coreState.ownerWake:Cancel(); coreState.ownerWake = nil end
    C.CancelVoiceWake()
    C.voiceDefer.allowed = false
    coreState.singleActive = false
    coreState.displayKey   = nil
    coreState.ownerKey, coreState.suspendedUntil = nil, nil
    coreState._ownerMod, coreState._ownerDeadline = nil, nil
    C.voiceDefer.armed       = false
    C.voiceDefer.lastWinner  = nil
    for key in pairs(C.voiceDefer.asked) do C.voiceDefer.asked[key] = nil end
end

-- The framework's FontFamily keeps locale glyph fallbacks that a bare SetFont drops.
local function ApplyHudFont(fontString, path, size, flags)
    local UI = ns.UI
    if UI and UI.ApplyFont then
        UI.ApplyFont(fontString, path, size, flags)
    else
        fontString:SetFont(path, size, flags)
    end
end

NHA._defaultTimerThresholds = {
    { 2.0, 0.667, 1.0,   0.0 },
    { 1.0, 1.0,   0.816, 0.0 },
    { 0,   1.0,   0.4,   0.0 },
}

-- Matches IEEE-754 %.1f round-half-to-even without allocating a string:
-- 16x and 4x are exact exponent shifts, and (2n+1) - 16x is exact across every
-- half-tenth boundary by Sterbenz's lemma, avoiding binary64 rounding in x * 10.
function NHA._TimerTenthBucket(remaining)
    local n = math_floor(remaining * 10)
    local d = (2 * n + 1) - remaining * 16
    local b = remaining * 4
    if b > d then
        return n + 1
    elseif b < d then
        return n
    elseif n % 2 == 1 then
        return n + 1
    end
    return n
end

function NHA._HideRowImmediate(row)
    if not row then return end
    if row.frame then
        if ns.UI and ns.UI.DissolveFrame then
            ns.UI.DissolveFrame(row.frame, { immediate = true })
        else
            row.frame:Hide()
        end
    end
    if row.textFS then row.textFS:Hide() end
    if row.timerFS then row.timerFS:Hide() end
    row._lastRenderedText = nil
    row._lastTenth = nil
    row._lastColorIdx = nil
    row._lastInlineTenth = nil
    row._textShown = false
    row._timerShown = false
    row._frameMaybeShown = false
end

local function BuildAlertRows()
    local f   = NHA.display
    local db  = NHA.db
    local mod = NHA.activeModule
    if not f or not db or not mod then return end

    for _, row in ipairs(f.alertRows) do
        NHA._HideRowImmediate(row)
    end
    ResetBreathCache(f)
    wipe(f.alertRows)
    f.rowPool = f.rowPool or {}

    local fp = C.GetCurrentFontPath()
    local fs = db.fontSize or 25
    local scale = fs / 25

    for i, alert in ipairs(mod.alerts) do
        local col = db.alertColors and db.alertColors[alert.key]
                    or alert.defaultColor
                    or { r=1, g=1, b=1 }

        local row = f.rowPool[i] or {}
        f.rowPool[i] = row
        local tier = alert.priority or NHA.VOICE_PRIO_NORMAL
        local rowFrame = row.frame or CreateFrame("Frame", nil, f)
        row.frame = rowFrame
        if f.breathGroup then
            f.breathGroup:AttachRow(rowFrame, tier)
        end
        rowFrame:ClearAllPoints()
        rowFrame:SetAllPoints(f)
        rowFrame:Hide()

        local textFS = row.textFS or rowFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
        if textFS.SetParent and (not textFS.GetParent or textFS:GetParent() ~= rowFrame) then
            textFS:SetParent(rowFrame)
        end
        row.textFS = textFS
        textFS:ClearAllPoints()
        ApplyHudFont(textFS, fp, fs, db.fontOutline or "OUTLINE")
        textFS:SetTextColor(col.r, col.g, col.b)
        local customText = db[alert.key .. "AlertText"]
        local baseText = (customText and customText ~= "") and customText or GetAlertString(alert, "text")
        textFS:SetText(baseText)
        textFS:SetJustifyH("CENTER")
        textFS:SetShadowOffset(2, -2)
        textFS:SetPoint("CENTER", f, "CENTER", 0, ResolveAlertY(alert) * scale)
        textFS:Hide()

        local timerFS = nil
        if alert.hasTimer then
            timerFS = row.pooledTimerFS or rowFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
            if timerFS.SetParent and (not timerFS.GetParent or timerFS:GetParent() ~= rowFrame) then
                timerFS:SetParent(rowFrame)
            end
            row.pooledTimerFS = timerFS
            timerFS:ClearAllPoints()
            ApplyHudFont(timerFS, fp, math_floor(fs * 0.68), db.fontOutline or "OUTLINE")
            timerFS:SetTextColor(1.0, 0.820, 0.0)
            timerFS:SetJustifyH("CENTER")
            timerFS:SetShadowOffset(1, -1)
            timerFS:SetPoint("CENTER", f, "CENTER", 0, ResolveTimerY(alert) * scale)
            timerFS:Hide()
        end

        row.tier = tier
        row.baseText = baseText
        row._lastRenderedText = baseText
        row._lastTenth = nil
        row._lastColorIdx = nil
        row._lastInlineTenth = nil
        row._textShown = false
        row._timerShown = false
        row._frameMaybeShown = false
        row.activeKey     = alert.key .. "Active"
        row.enabledKey    = alert.key .. "Enabled"
        row.timerShownKey = alert.key .. "TimerShown"
        row.expireKey     = alert.key .. "Expire"
        row.timeModKey    = alert.key .. "TimeMod"
        row.timerFS, row.key, row.alert = timerFS, alert.key, alert
        if not row._dissolveOpts then
            row._dissolveOpts = {
                onFinished = function()
                    if row.textFS then row.textFS:Hide() end
                    if row.timerFS then row.timerFS:Hide() end
                    row._textShown = false
                    row._timerShown = false
                    row._frameMaybeShown = false
                end,
            }
        end
        f.alertRows[i] = row
    end
end

local FLASH_STYLES = {
    pulse = { from = 1, to = 0.15, dur = 0.45 },
    fade  = { from = 1, to = 0.60, dur = 0.80 },
}

local function ApplyFlashStyle()
    local f = NHA.display
    if not f then return end
    if f.breathGroup then
        f.breathGroup:Configure((NHA.db and NHA.db.flashStyle) or "pulse",
            not NHA.db or NHA.db.flash ~= false)
        ResetBreathCache(f)
        return
    end
    if not f.flashAnims then return end
    local s = FLASH_STYLES[(NHA.db and NHA.db.flashStyle) or "pulse"] or FLASH_STYLES.pulse
    local a1, a2 = f.flashAnims[1], f.flashAnims[2]
    local playing = f.flashGroup:IsPlaying()
    if playing then f.flashGroup:Stop() end
    a1:SetFromAlpha(s.from); a1:SetToAlpha(s.to);   a1:SetDuration(s.dur)
    a2:SetFromAlpha(s.to);   a2:SetToAlpha(s.from); a2:SetDuration(s.dur)
    if playing then f.flashGroup:Play() end
end

-- =============================================================
-- ApplyDisplaySettings
-- =============================================================
local function ApplyDisplaySettings()
    local db = NHA.db
    local f  = NHA.display
    if not f or not db then return end

    f:ClearAllPoints()
    f:SetPoint(db.point or "CENTER", ResolveRelativeFrame(db),
               db.relativePoint or "CENTER", db.x or 0, db.y or 180)
    if NHA.mover and NHA.mover.RefreshCoords then NHA.mover:RefreshCoords() end

    local fp = C.GetCurrentFontPath()
    local fs = db.fontSize or 25
    local scale = fs / 25

    for _, row in ipairs(f.alertRows) do
        local col = db.alertColors and db.alertColors[row.key]
                    or row.alert.defaultColor
                    or { r=1, g=1, b=1 }
        ApplyHudFont(row.textFS, fp, fs, db.fontOutline or "OUTLINE")
        row.textFS:SetTextColor(col.r, col.g, col.b)
        local customText = db[row.key .. "AlertText"]
        local baseText = (customText and customText ~= "") and customText or GetAlertString(row.alert, "text")
        row.baseText = baseText
        row._lastRenderedText = baseText
        row._lastTenth = nil
        row._lastColorIdx = nil
        row._lastInlineTenth = nil
        row.textFS:SetText(baseText)
        row.textFS:ClearAllPoints()
        row.textFS:SetPoint("CENTER", f, "CENTER", 0, ResolveAlertY(row.alert) * scale)
        if row.timerFS then
            ApplyHudFont(row.timerFS, fp, math_floor(fs * 0.68), db.fontOutline or "OUTLINE")
            row.timerFS:ClearAllPoints()
            row.timerFS:SetPoint("CENTER", f, "CENTER", 0, ResolveTimerY(row.alert) * scale)
        end
    end

    ApplyFlashStyle()
end

-- Internal seam, matching NHA._ArmDisplayOnUpdate: lets the layout be re-applied without
-- a spec reactivation so the collapse geometry can be asserted.
NHA._ApplyDisplaySettings = ApplyDisplaySettings

-- =============================================================
-- OnUpdate
-- =============================================================
local ArmOnUpdate  -- forward decl

local function OnUpdateBody(f)
    local db  = NHA.db
    local mod = NHA.activeModule
    local UI  = ns.UI
    if not db or not mod then
        for _, row in ipairs(f.alertRows) do
            NHA._HideRowImmediate(row)
        end
        if f.flashGroup then f.flashGroup:Stop() end
        ResetBreathCache(f)
        f:SetAlpha(1)
        f:SetScript("OnUpdate", nil)
        f._onUpdateArmed = false
        return
    end

    local mstate  = mod.state
    local anyActive = false
    local now = GetTime()
    local activeTiers = f._activeTiers
    if not activeTiers then
        activeTiers = { false, false, false, false }
        f._activeTiers = activeTiers
    else
        activeTiers[1], activeTiers[2], activeTiers[3], activeTiers[4] = false, false, false, false
    end

    -- Single Alert Mode: Evaluate already chose the winner. This loop only presents it.
    -- Ranking here would be state discovery on a per-frame script, which is forbidden.
    local single = coreState.singleActive
    local winner = coreState.displayKey
    local rows = f.alertRows
    local uiRise = UI and UI.RiseFrame
    local uiDissolve = UI and UI.DissolveFrame
    local uiIsDissolving = UI and UI.IsFrameDissolving

    for idx = 1, #rows do
        local row        = rows[idx]
        local key        = row.key
        local activeKey  = row.activeKey or (key .. "Active")
        local isActive   = mstate[activeKey]
        local enabledKey = row.enabledKey or (key .. "Enabled")
        local isEnabled  = db[enabledKey]
        local isShown    = false

        if single then
            -- The winner came from Evaluate, but Evaluate does not run on every path that
            -- can invalidate it: PLAYER_DEAD clears the spec's state and returns without
            -- scheduling one, and the per-alert checkbox writes db[key .. "Enabled"] with no
            -- re-evaluation. Re-proving active-and-enabled is presentation, not discovery --
            -- it is the same proof the stacked branch below already demands every frame.
            isShown = (key == winner) and isActive and isEnabled or false
        elseif isActive and isEnabled then
            -- Flash tracks what is actually visible, not merely what is active: an
            -- alert the user disabled must not pulse an empty frame.
            isShown = true
        end

        if isShown then
            anyActive = true
            local tier = row.tier or 2
            if tier == 1 or tier == 2 or tier == 3 or tier == 4 then
                activeTiers[tier] = true
            elseif tier == "LOW" then
                activeTiers[1] = true
            elseif tier == "NORMAL" or tier == "NORM" then
                activeTiers[2] = true
            elseif tier == "HIGH" then
                activeTiers[3] = true
            elseif tier == "CRITICAL" or tier == "CRIT" then
                activeTiers[4] = true
            else
                activeTiers[2] = true
            end
            local baseText = row.baseText or ""
            local hasInlineTimer = false
            if row.alert and row.alert.inlineTimerField and not row.timerFS and not coreState.testMode then
                local expire = mstate[row.alert.inlineTimerField]
                if type(expire) == "number" and expire > now then
                    hasInlineTimer = true
                    local remaining = expire - now
                    local inlineTenth = NHA._TimerTenthBucket(remaining)
                    if row._lastInlineTenth ~= inlineTenth or row._lastRenderedText == nil then
                        local renderedText = string_format("%s (%.1fs)", baseText, remaining)
                        if row._lastRenderedText ~= renderedText then
                            row.textFS:SetText(renderedText)
                            row._lastRenderedText = renderedText
                        end
                        row._lastInlineTenth = inlineTenth
                    end
                end
            end
            if not hasInlineTimer then
                row._lastInlineTenth = nil
                if row._lastRenderedText ~= baseText then
                    row.textFS:SetText(baseText)
                    row._lastRenderedText = baseText
                end
            end
            if not row._textShown then
                row.textFS:Show()
                row._textShown = true
            end
            if row.frame then
                row._frameMaybeShown = true
                if uiRise then
                    if not row.frame:IsShown() or (uiIsDissolving and uiIsDissolving(row.frame)) then
                        uiRise(row.frame)
                    end
                elseif not row.frame:IsShown() then
                    row.frame:Show()
                end
            end
        else
            if row.frame and uiDissolve then
                if row._frameMaybeShown then
                    if row.frame:IsShown() then
                        if not uiIsDissolving(row.frame) then
                            local dissolveOpts = row._dissolveOpts
                            if not dissolveOpts then
                                dissolveOpts = {
                                    onFinished = function()
                                        if row.textFS then row.textFS:Hide() end
                                        if row.timerFS then row.timerFS:Hide() end
                                        row._textShown = false
                                        row._timerShown = false
                                        row._frameMaybeShown = false
                                    end,
                                }
                                row._dissolveOpts = dissolveOpts
                            end
                            uiDissolve(row.frame, dissolveOpts)
                        end
                    else
                        row._frameMaybeShown = false
                        if row._textShown then
                            row.textFS:Hide()
                            row._textShown = false
                        end
                    end
                elseif row._textShown then
                    row.textFS:Hide()
                    row._textShown = false
                end
            else
                if row.frame and row._frameMaybeShown then
                    row.frame:Hide()
                    row._frameMaybeShown = false
                end
                if row._textShown then
                    row.textFS:Hide()
                    row._textShown = false
                end
            end
        end

        if row.timerFS then
            local timerShownKey = row.timerShownKey or (key .. "TimerShown")
            local expireKey     = row.expireKey or (key .. "Expire")
            local timeModKey    = row.timeModKey or (key .. "TimeMod")

            if isShown and db[timerShownKey]
               and not coreState.testMode then
                local expire  = mstate[expireKey] or 0
                local timeMod = mstate[timeModKey] or 1
                local remaining = (expire - now) / timeMod
                if remaining > 0 then
                    local tenth = NHA._TimerTenthBucket(remaining)
                    if row._lastTenth ~= tenth then
                        row.timerFS:SetText(string_format("%.1fs", remaining))
                        row._lastTenth = tenth
                    end
                    local thresholds = row.alert.timerThresholds or NHA._defaultTimerThresholds
                    local colorIdx
                    for i = 1, #thresholds do
                        if remaining > thresholds[i][1] then
                            colorIdx = i
                            break
                        end
                    end
                    if colorIdx and row._lastColorIdx ~= colorIdx then
                        local t = thresholds[colorIdx]
                        row.timerFS:SetTextColor(t[2], t[3], t[4])
                        row._lastColorIdx = colorIdx
                    end
                    if not row._timerShown then
                        row.timerFS:Show()
                        row._timerShown = true
                    end
                elseif row._timerShown ~= false then
                    row.timerFS:Hide()
                    row._timerShown = false
                end
            elseif not coreState.testMode and row._timerShown ~= false then
                if not (row.frame and uiIsDissolving and uiIsDissolving(row.frame)) then
                    row.timerFS:Hide()
                    row._timerShown = false
                end
            end
        end
    end

    if anyActive and db.flash then
        if f.breathGroup then
            local tierMask = (activeTiers[1] and 1 or 0)
                           + (activeTiers[2] and 2 or 0)
                           + (activeTiers[3] and 4 or 0)
                           + (activeTiers[4] and 8 or 0)
            local breathStyle = db.flashStyle or "pulse"
            local displayShown = f.IsShown and (f:IsShown() and true or false) or false
            if f._breathPlaying ~= true
                or f._breathMask ~= tierMask
                or f._breathStyle ~= breathStyle
                or f._breathShown ~= displayShown then
                if f.breathGroup.Configure
                    and (not f.breathGroup.GetFlashStyle or f.breathGroup:GetFlashStyle() ~= breathStyle) then
                    f.breathGroup:Configure(breathStyle, true)
                end
                f.breathGroup:SyncActiveTiers(activeTiers)
                f.breathGroup:Play()
                f._breathMask = tierMask
                f._breathStyle = breathStyle
                f._breathPlaying = true
                f._breathShown = displayShown
            end
        elseif not f.flashGroup:IsPlaying() then
            f.flashGroup:Play()
        end
    else
        if f.breathGroup then
            if f._breathPlaying ~= false then
                f.breathGroup:Stop()
                f._breathMask = 0
                f._breathStyle = nil
                f._breathPlaying = false
                f._breathShown = f.IsShown and (f:IsShown() and true or false) or false
            end
        elseif f.flashGroup:IsPlaying() then
            f.flashGroup:Stop()
        end
        f:SetAlpha(1)
    end

    if not anyActive and not coreState.testMode then
        f:SetScript("OnUpdate", nil)
        f._onUpdateArmed = false
    end
end

ArmOnUpdate = function()
    local f = NHA.display
    if not f or f._onUpdateArmed then return end
    f._onUpdateArmed = true
    f:SetScript("OnUpdate", OnUpdateBody)
end

NHA._ArmDisplayOnUpdate = ArmOnUpdate

local function SetupOnUpdate()
    ArmOnUpdate()
end
C.ResetBreathCache = ResetBreathCache
C.ClearDisplayWinner = ClearDisplayWinner
C.ApplyHudFont = ApplyHudFont
C.ApplyDisplaySettings = ApplyDisplaySettings
C.ApplyFlashStyle = ApplyFlashStyle

-- =============================================================
-- Evaluate
-- =============================================================
local function HideUnprovenAlerts()
    C.CancelVoiceWake()
    C.voiceDefer.allowed = false
    local mod = NHA.activeModule
    if mod and mod.state then
        for _, alert in ipairs(mod.alerts) do
            mod.state[alert._activeKey or (alert.key .. "Active")] = false
            mod.state[alert._evidenceKey or (alert.key .. "Evidence")] = nil
        end
    end
    if coreState.singleActive then coreState.displayKey = ResolveDisplayWinner() end
    C.voiceDefer.armed = false
    if NHA.display then
        for _, row in ipairs(NHA.display.alertRows) do
            NHA._HideRowImmediate(row)
        end
        ResetBreathCache(NHA.display)
    end
end

function NHA._evaluateBody()
    local db  = NHA.db
    local mod = NHA.activeModule
    if not db or not db.enabled then
        C.TeardownGameplayAudio()
        ClearDisplayWinner()
        if mod then
            NHA.CancelModuleWork(mod)
            if mod.ClearAllState then mod:ClearAllState() end
        end
        return
    end

    if not mod then ClearDisplayWinner(); return end

    local deadOK, dead = pcall(rawget(_G, "UnitIsDeadOrGhost"), "player")
    if coreState.dead or not deadOK or not IsAccessible(dead) or dead ~= false then
        C.TeardownGameplayAudio()
        ClearDisplayWinner()
        for _, alert in ipairs(mod.alerts) do mod.state[alert._activeKey or (alert.key .. "Active")] = false end
        if NHA.display then
            for _, row in ipairs(NHA.display.alertRows) do
                NHA._HideRowImmediate(row)
            end
            ResetBreathCache(NHA.display)
        end
        return
    end

    if coreState.testMode then
        for _, alert in ipairs(mod.alerts) do
            mod.state[alert._activeKey or (alert.key .. "Active")] = db[alert._enabledKey or (alert.key .. "Enabled")] and not alert.noTest
        end
        -- Preview uses the same slot selection as live alerts, without playing voice cues.
        if db.singleAlertMode then
            coreState.singleActive = true
            coreState.displayKey = ResolveDisplayWinner()
        else
            ClearDisplayWinner()
        end
        local f   = NHA.display
        local now = GetTime()
        if f then
            for _, row in ipairs(f.alertRows) do
                if row.timerFS then
                    local alert = row.alert
                    local shown = mod.state[row.activeKey or (row.key .. "Active")]
                        and db[row.timerShownKey or (row.key .. "TimerShown")]
                        and (not coreState.singleActive or row.key == coreState.displayKey)
                    if shown then
                        local cycle = alert.timerCycleSec or 5.0
                        local remaining = cycle - (now % cycle)
                        row.timerFS:SetText(string_format("%.1fs", remaining))
                        local thresholds = alert.timerThresholds or NHA._defaultTimerThresholds
                        for i = 1, #thresholds do
                            if remaining > thresholds[i][1] then
                                local t = thresholds[i]
                                row.timerFS:SetTextColor(t[2], t[3], t[4])
                                break
                            end
                        end
                        row._lastTenth = nil
                        row._lastColorIdx = nil
                        row.timerFS:Show()
                        row._timerShown = true
                    else
                        row._lastTenth = nil
                        row._lastColorIdx = nil
                        row.timerFS:Hide()
                        row._timerShown = false
                    end
                end
            end
        end
        if NHA._ArmDisplayOnUpdate then NHA._ArmDisplayOnUpdate() end
        return
    end

    if SafeInGroup() ~= true and not NHA.IsActiveDelve() then
        C.TeardownGameplayAudio()
        ClearDisplayWinner()
        if mod.ClearAllState then mod:ClearAllState() end
        return
    end
    local inCombat = SafeInCombat()
    local suppressed = ReadVehicleOverrideOrPetBattle()
    if suppressed == false and db.disableInTown == true and ReadPlainBool(rawget(_G, "IsResting")) == true then
        suppressed = true
    end
    if suppressed == false and inCombat ~= true then
        suppressed = ReadOOCMountOrTaxi()
    end
    if suppressed ~= false then
        C.TeardownGameplayAudio()
        ClearDisplayWinner()
        if mod.alerts and mod.state then
            for _, alert in ipairs(mod.alerts) do
                mod.state[alert._activeKey or (alert.key .. "Active")] = false
                mod.state[alert._wasActiveKey or (alert.key .. "WasActive")] = false
                mod.state[alert._evidenceKey or (alert.key .. "Evidence")] = nil
            end
        end
        if NHA.display then
            for _, row in ipairs(NHA.display.alertRows) do
                NHA._HideRowImmediate(row)
            end
            ResetBreathCache(NHA.display)
        end
        return
    end
    if db.combatOnly ~= false and inCombat ~= true then
        -- Preserve readiness latches while hiding out-of-combat alerts.
        ClearDisplayWinner()
        if mod.alerts and mod.state then
            for _, alert in ipairs(mod.alerts) do
                mod.state[alert._activeKey or (alert.key .. "Active")] = false
            end
        end
        return
    end

    local single = db.singleAlertMode and true or false
    C.voiceDefer.armed = true

    local evalLabel = mod._evaluateLabel
    if not evalLabel then
        evalLabel = "Evaluate:" .. (mod.specName or mod.key or "?")
        mod._evaluateLabel = evalLabel
    end
    NHA.CooldownTracker.evaluating = true
    local ok = SafeCall(evalLabel, mod.Evaluate, mod, db)
    NHA.CooldownTracker.evaluating = false
    if not ok then HideUnprovenAlerts(); return end

    -- Disarm before anything else can call PlayAlertSound, even if Evaluate errored.
    C.voiceDefer.armed = false

    if single then
        local winnerKey, winnerRank = ResolveDisplayWinner()
        coreState.singleActive = true
        coreState.displayKey   = winnerKey
        C.FlushDeferredVoice(winnerKey, winnerRank)
    else
        coreState.singleActive = false
        coreState.displayKey, coreState.ownerKey, coreState.suspendedUntil = nil, nil, nil
        C.FlushDeferredVoice(nil, nil)
    end

    if NHA._ArmDisplayOnUpdate then NHA._ArmDisplayOnUpdate() end
end

Evaluate = function()
    evaluatePending = false
    evaluateGeneration = evaluateGeneration + 1
    if coreState.exiting then HideUnprovenAlerts(); return end
    local evaluated = SafeCall("Evaluate", NHA._evaluateBody)
    if not evaluated then HideUnprovenAlerts() end
end

NHA.Evaluate = function() Evaluate() end

-- =============================================================
-- Lock / Unlock
-- =============================================================
local function SetLockState(unlocked)
    coreState.unlocked = unlocked
    local f = NHA.display
    if f then
        if f.hasBorder then
            local br, bg, bb = GetClassTheme()
            f:SetBackdropBorderColor(br, bg, bb, unlocked and 0.75 or 0)
        end
    end
    if NHA.mover then
        if unlocked then
            if NHA.mover.RefreshTheme then NHA.mover:RefreshTheme() end
            if NHA.mover.RefreshCoords then NHA.mover:RefreshCoords() end
        end
        NHA.mover:SetShown(unlocked)
    end
    if NHA.lockBtn then
        NHA.lockBtn:SetText(unlocked and L["Lock Frame"] or L["Unlock Frame"])
    end
    if NHA.RefreshPreview then NHA.RefreshPreview() end
    Msg(unlocked
        and string_format(L["Frame %s — drag to reposition."], ColorText("ff00ff00", L["unlocked"]))
         or string_format(L["Frame %s."], ColorText("ffff4444", L["locked"])))
end
C.SetLockState = SetLockState

-- =============================================================
-- Module Activation / Deactivation
-- =============================================================
local registeredExtraEvents = {}
local coreEvents = {
    ADDON_LOADED = true,
    PLAYER_LOGIN = true,
    PLAYER_ENTERING_WORLD = true,
    PLAYER_SPECIALIZATION_CHANGED = true,
    PLAYER_TALENT_UPDATE = true,
    TRAIT_CONFIG_UPDATED = true,
    PLAYER_TARGET_CHANGED = true,
    PLAYER_FOCUS_CHANGED = true,
    GROUP_ROSTER_UPDATE = true,
    PLAYER_REGEN_DISABLED = true,
    PLAYER_REGEN_ENABLED = true,
    PLAYER_DEAD = true,
    PLAYER_ALIVE = true,
    SPELLS_CHANGED = true,
    UNIT_ENTERED_VEHICLE = true,
    UNIT_EXITED_VEHICLE = true,
    UPDATE_OVERRIDE_ACTIONBAR = true,
    PLAYER_MOUNT_DISPLAY_CHANGED = true,
    PLAYER_CONTROL_LOST = true,
    PLAYER_CONTROL_GAINED = true,
    ZONE_CHANGED_NEW_AREA = true,
    PLAYER_UPDATE_RESTING = true,
    SPELL_DATA_LOAD_RESULT = true,
}

-- Replacing a key cancels its previous one-shot. Deactivation cancels all keys.
-- `keep` names keys that survive, for work that is not gameplay state.
function NHA.CancelModuleWork(mod, keep)
    local work = mod._deferredWork
    if not work then return end
    if not keep then
        for _, slot in pairs(work) do
            if type(slot) == "table" then
                slot.pending = false
                slot.callback = nil
                slot.generation = (slot.generation or 0) + 1
            end
        end
        mod._deferredWork = nil
        return
    end
    for key, slot in pairs(work) do
        if not keep[key] then
            if type(slot) == "table" then
                slot.pending = false
                slot.callback = nil
                slot.generation = (slot.generation or 0) + 1
            end
            work[key] = nil
        end
    end
end

local function MakeDeferredRunner(mod, slot, gen)
    return function()
        local work = mod._deferredWork
        if NHA.activeModule ~= mod or not work or work[slot.key] ~= slot
            or not slot.pending or slot.generation ~= gen then
            return
        end
        slot.pending = false
        work[slot.key] = nil
        local cb = slot.callback
        local revision = slot.revision
        slot.callback = nil
        local CT = NHA.CooldownTracker
        local prior = CT.deferredRevision
        CT.deferredRevision = revision
        SafeCall(slot.label, cb)
        CT.deferredRevision = prior
    end
end

function NHA.DeferForModule(mod, key, delay, callback)
    local work = mod._deferredWork
    if not work then
        work = {}
        mod._deferredWork = work
    end
    local slots = mod._deferredSlots
    if not slots then
        slots = {}
        mod._deferredSlots = slots
    end
    local slot = slots[key]
    if not slot then
        slot = {
            key = key,
            label = "Deferred:" .. tostring(key),
            pending = false,
            generation = 0,
            runner = nil,
            runnerGen = -1,
            callback = nil,
            revision = 0,
        }
        slots[key] = slot
    elseif slot.pending or work[key] ~= nil then
        -- A prior timer for this key is still in flight; bump generation so the
        -- un-cancellable C_Timer.After callback cannot fire early for this replacement.
        slot.generation = slot.generation + 1
    end
    slot.pending = true
    slot.callback = callback
    slot.revision = NHA.CooldownTracker.revision or 0
    work[key] = slot
    if slot.runnerGen ~= slot.generation or not slot.runner then
        slot.runnerGen = slot.generation
        slot.runner = MakeDeferredRunner(mod, slot, slot.generation)
    end
    C_Timer.After(delay or 0, slot.runner)
end

local function DeactivateCurrentModule()
    C.TeardownGameplayAudio()
    local mod = NHA.activeModule
    if not mod then return end

    NHA.CancelModuleWork(mod)
    NHA.CooldownTracker:DeactivateSet(NHA.CooldownTracker.activeSet)
    if NHA.display then
        local f = NHA.display
        for _, row in ipairs(f.alertRows) do
            NHA._HideRowImmediate(row)
        end
        f:SetScript("OnUpdate", nil)
        if f.flashGroup then f.flashGroup:Stop() end
        ResetBreathCache(f)
        f._onUpdateArmed = false
        f:SetAlpha(1)
    end
    ClearDisplayWinner()
    if mod.OnDeactivate then SafeCall("OnDeactivate", mod.OnDeactivate, mod, NHA.db) end
    if mod.ClearAllState then SafeCall("Deactivate.ClearAllState", mod.ClearAllState, mod) end

    for _, ev in ipairs(registeredExtraEvents) do
        NHA:UnregisterEvent(ev)
    end
    wipe(registeredExtraEvents)

    NHA.activeModule    = nil
    NHA.activeModuleKey = nil
end

local function ActivateModule(key, mod)
    DeactivateCurrentModule()

    NHA.activeModule    = mod
    NHA.activeModuleKey = key

    if mod.defaults then
        C.MergeDefaults(NHA.db, mod.defaults)
    end

    NHA.db.alertColors = NHA.db.alertColors or {}
    for _, alert in ipairs(mod.alerts) do
        if not NHA.db.alertColors[alert.key] then
            NHA.db.alertColors[alert.key] = CopyTable(alert.defaultColor
                or { r=1, g=1, b=1 })
        end
    end

    if mod.extraEvents then
        local unitEvents = mod.unitEvents or {}
        for _, ev in ipairs(mod.extraEvents) do
            if not coreEvents[ev] then
                registeredExtraEvents[#registeredExtraEvents+1] = ev
                if unitEvents[ev] then
                    NHA:RegisterUnitEvent(ev, unitEvents[ev])
                else
                    NHA:RegisterEvent(ev)
                end
            end
        end
    end

    if mod.OnActivate then mod:OnActivate(NHA.db) end

    BuildAlertRows()
    SetupOnUpdate()
    ApplyDisplaySettings()
    Evaluate()
end

local function StartLiveSpecRefresh()
    local newKey, newMod = FindActiveModule(false)
    if newKey and newMod then
        if newKey ~= NHA.activeModuleKey then ActivateModule(newKey, newMod) end
    else
        DeactivateCurrentModule()
        if coreState.testMode then NHA:ToggleTest() end
    end
    -- If the spec is not yet readable, SPELLS_CHANGED/talent events retry it.
    if NHA.RefreshOptionsPanel then NHA:RefreshOptionsPanel() end
    ScheduleEvaluate()
end
NHA.RefreshActiveSpec = StartLiveSpecRefresh

-- =============================================================
-- Test Mode
-- =============================================================
function NHA:ToggleTest()
    -- Only starting needs a supported spec; stopping must always work or the ticker strands.
    if not coreState.testMode and not IsFullyImplemented() then return end
    if not coreState.testMode then
        -- A fresh user preview must not queue synthetic advice across death or
        -- uncertain life. This admission read never clears the authoritative latch.
        local ok, dead = pcall(rawget(_G, "UnitIsDeadOrGhost"), "player")
        if coreState.dead or not ok or not IsAccessible(dead) or dead ~= false then return end
    end
    if not coreState.testMode and SafeInCombatLockdown() then
        Msg(L["Test mode is unavailable during combat."])
        return
    end
    C.TeardownGameplayAudio()
    coreState.testMode = not coreState.testMode
    ClearDisplayWinner()
    if coreState.testMode then
        -- Refresh existing rows before previewing, including any stale startup font.
        ApplyDisplaySettings()
        if not coreState.testTicker then
            -- lint:allow: user-started test mode; cancels on exit
            coreState.testTicker = C_Timer.NewTicker(0.1, Evaluate)
        end
    else
        if coreState.testTicker then coreState.testTicker:Cancel(); coreState.testTicker = nil end
        local mod = self.activeModule
        if mod then
            for _, alert in ipairs(mod.alerts) do
                mod.state[alert.key .. "Active"] = false
            end
        end
        local f = self.display
        if f then
            for _, row in ipairs(f.alertRows) do
                NHA._HideRowImmediate(row)
            end
            f:SetAlpha(1)
            if f.flashGroup:IsPlaying() then f.flashGroup:Stop() end
            ResetBreathCache(f)
        end
    end
    if NHA.testBtn then
        NHA.testBtn:SetText(coreState.testMode and L["Stop Test"] or L["Test"])
    end
    Evaluate()
    if NHA.RefreshPreview then NHA.RefreshPreview() end
end

-- =============================================================
-- Init: Slash Commands
-- =============================================================
function NHA:InitCommands()
    local function HandleNHACommand(input)
        input = (input or ""):lower():match("^%s*(.-)%s*$")

        local NEEDS_SUPPORT = {
            on=true, off=true, toggle=true, test=true,
            lock=true, unlock=true, reset=true,
        }
        if NEEDS_SUPPORT[input] and not IsFullyImplemented() then
            Msg(L["Your current spec is not supported."])
            return
        end

        local mod = self.activeModule
        if mod and mod.slashCommands and mod.slashCommands[input] then
            mod.slashCommands[input](mod, self.db)
            return
        end

        if input == "on" then
            self.db.enabled = true
            Evaluate()
            Msg(string_format(L["Addon %s."], ColorText("ff00ff41", L["enabled"])))
            return
        end

        if input == "off" then
            self.db.enabled = false
            if mod and mod.ClearAllState then mod:ClearAllState() end
            if NHA.display then NHA.display:SetAlpha(1) end
            if coreState.testMode then NHA:ToggleTest() end
            Evaluate()
            Msg(string_format(L["Addon %s."], ColorText("ffff4040", L["disabled"])))
            return
        end

        if input == "toggle" then
            if self.db.enabled then
                self.db.enabled = false
                if mod and mod.ClearAllState then mod:ClearAllState() end
                if NHA.display then NHA.display:SetAlpha(1) end
                if coreState.testMode then NHA:ToggleTest() end
                Msg(string_format(L["Addon %s."], ColorText("ffff4040", L["disabled"])))
            else
                self.db.enabled = true
                Msg(string_format(L["Addon %s."], ColorText("ff00ff41", L["enabled"])))
            end
            Evaluate()
            return
        end

        if input == "test" then
            if not self.db.enabled then
                Msg(L["Addon is disabled. Use |cffffd700/nha on|r first."])
                return
            end
            NHA:ToggleTest()
            Msg(coreState.testMode
                and string_format(L["Test mode %s."], ColorText("ff00ff41", L["on"]))
                 or string_format(L["Test mode %s."], ColorText("ffff4040", L["off"])))
            return
        end

        if input == "status" then
            local enabledStr = self.db.enabled
                and L["|cff00ff41Enabled|r"] or L["|cffff4040Disabled|r"]
            local testStr = coreState.testMode
                and L["|cffffff00On|r"] or L["Off"]
            local classStr = activeClass or L["Unknown"]
            Msg(string_format(L["Status: %s  |  Test Mode: %s  |  Class: %s"],
                enabledStr, testStr, classStr))
            return
        end

        if input == "help" then
            Msg(L["|cffffd700Nem: Healer Alerts — Commands:|r"])
            Msg(CmdLine("/nha", L["Open options"]))
            Msg(CmdLine("/nha on", L["Enable addon"]))
            Msg(CmdLine("/nha off", L["Disable addon"]))
            Msg(CmdLine("/nha toggle", L["Toggle on/off"]))
            Msg(CmdLine("/nha test", L["Toggle test mode"]))
            Msg(CmdLine("/nha status", L["Show current status"]))
            Msg(CmdLine("/nha reset", L["Reset all settings"]))
            Msg(CmdLine("/nha resettext", L["Clear custom alert text"]))
            Msg(CmdLine("/nha version", L["Show addon version"]))
            Msg(CmdLine("/nha help", L["Show this list"]))
            Msg(AliasCmdLine("/healeralerts"))
            if mod and mod.slashCommands then
                for cmd, _ in pairs(mod.slashCommands) do
                    Msg("  |cffffd700/nha " .. cmd .. "|r" .. L["  —  (spec-specific)"])
                end
            end
            return
        end

        if input == "version" then
            Msg("Nem: Healer Alerts " .. NHA_VERSION)
            return
        end

        if input == "reset" then
            local function doReset()
                NHA:RestoreDefaults()
                if NHA.RefreshOptionsPanel then NHA.RefreshOptionsPanel() end
                Msg(L["Defaults restored."])
            end
            if NHA.uiPanel then
                NHA.uiPanel:Confirm(L["Restore all settings to defaults?"], doReset)
            else
                doReset()
            end
            return
        end

        if input == "resettext" then
            local function doClear()
                local n = NHA:ClearAlertTextOverrides()
                if NHA.RefreshOptionsPanel then NHA.RefreshOptionsPanel() end
                Msg(string_format(L["Custom alert text cleared: %s"], n))
            end
            if NHA.uiPanel then
                NHA.uiPanel:Confirm(L["Clear custom alert text in all profiles?"], doClear)
            else
                doClear()
            end
            return
        end

        if input == "unlock" then SetLockState(true);  return end
        if input == "lock"   then SetLockState(false); return end

        if input == "debug" then
            -- Force a session on so the readout is captured, then show it for copying.
            if NemDiagnostics then
                if not NemDiagnostics:IsActive() then NemDiagnostics:Start("debug") end
                NemDiagnostics:Mark("/nha debug")
            end
            NHA:RunDebug()
            if NemDiagnostics then NemDiagnostics:Show() end
            return
        end

        if NHA.uiPanel then
            if SafeInCombatLockdown() then
                Msg(L["Can't open options during combat."])
                return
            end
            NHA.uiPanel:Open()
        end
    end

    SLASH_NEMHEALERALERTS1 = "/nha"
    SLASH_NEMHEALERALERTS2 = "/healeralerts"
    SlashCmdList.NEMHEALERALERTS = HandleNHACommand

    if AddonCompartmentFrame then
        AddonCompartmentFrame:RegisterAddon({
            text = "Nem: Healer Alerts", notCheckable = true,
            func = function()
                if SafeInCombatLockdown() then
                    Msg(L["Can't open options during combat."])
                elseif NHA.uiPanel then
                    NHA.uiPanel:Open()
                end
            end,
        })
    end
end

-- =============================================================
-- Debug Command
-- =============================================================
local function _dbgClassLine(activeCls, modKey, enabled)
    Msg("class=" .. tostring(activeCls)
        .. "  module=" .. tostring(modKey)
        .. "  enabled=" .. tostring(enabled))
end
local function _dbgGroupLine()
    local inGroup, inRaid, members = SafeInGroup(), SafeInRaid(), SafeNumGroupMembers()
    Msg("inGroup=" .. tostring(inGroup == nil and "unknown" or inGroup)
        .. "  inRaid=" .. tostring(inRaid == nil and "unknown" or inRaid)
        .. "  members=" .. tostring(members == nil and "unknown" or members))
end
function NHA:RunDebug()
    local db  = self.db
    local mod = self.activeModule
    local ok, err

    Msg("--- NemHealerAlerts Debug ---")

    ok, err = pcall(_dbgClassLine, activeClass, self.activeModuleKey, db and db.enabled)
    if not ok then Msg("ERROR(1): " .. tostring(err)) end

    ok, err = pcall(_dbgGroupLine)
    if not ok then Msg("ERROR(2): " .. tostring(err)) end

    if mod and mod.Debug then
        mod:Debug(db)
    end
end

-- Custom alert text is saved per profile as "<alertKey>AlertText" and masks the
-- localized default, so a stale override silently hides a translation problem.
-- RestoreDefaults only reaches the active spec in the active profile; this walks
-- every profile so a locale can be checked against true defaults.
function NHA:ClearAlertTextOverrides()
    local sv = NemHealerAlertsSV
    if type(sv) ~= "table" or type(sv.profiles) ~= "table" then return 0 end
    local cleared = 0
    for _, profile in pairs(sv.profiles) do
        if type(profile) == "table" then
            for key in pairs(profile) do
                if type(key) == "string" and key:match("AlertText$") then
                    profile[key] = nil
                    cleared = cleared + 1
                end
            end
        end
    end
    return cleared
end

-- Per-alert Y offsets are saved per profile in `alertOffsets` and mask the spec ladder.
-- RestoreDefaults only reaches the active spec in the active profile; this walks every
-- profile so a layout can be reset wholesale.
function NHA:ClearAlertOffsets()
    local sv = NemHealerAlertsSV
    if type(sv) ~= "table" or type(sv.profiles) ~= "table" then return 0 end
    local cleared = 0
    for _, profile in pairs(sv.profiles) do
        if type(profile) == "table" and type(profile.alertOffsets) == "table" then
            for key in pairs(profile.alertOffsets) do
                profile.alertOffsets[key] = nil
                cleared = cleared + 1
            end
        end
    end
    return cleared
end

-- =============================================================
-- PLAYER_LOGIN
-- =============================================================
local function WriteDiagnosticSnapshot(diag)
    local mod = NHA.activeModule
    diag:Log("snap", "spec=%s id=%s", tostring(NHA.activeModuleKey or "none"),
        tostring(mod and mod.specID or 0))
    if not mod or not mod.alerts then return end

    local shown = {}
    local rows = NHA.display and NHA.display.alertRows
    local UI = ns.UI
    for _, row in ipairs(rows or {}) do
        local dissolving = row.frame and UI and UI.IsFrameDissolving and UI.IsFrameDissolving(row.frame)
        shown[row.key] = (not dissolving) and row.textFS and row.textFS:IsShown() or false
    end

    local state = mod.state or {}
    local trackers = state.cooldowns or {}
    local now = GetTime()
    for _, alert in ipairs(mod.alerts) do
        local key = alert.key
        local tracker = trackers[alert.trackerKey or key]
        local active = state[key .. "Active"]
        local readyIn = "-"
        if tracker and type(tracker.readyAt) == "number" then
            readyIn = tracker.readyAt == 0 and "0"
                or string_format("%.1f", math_max(0, tracker.readyAt - now))
        end
        diag:Log("snap", "%s shown=%s active=%s available=%s known=%s armed=%s readyIn=%s duration=%s mode=%s charges=%s/%s",
            key,
            tostring(shown[key] or false),
            tostring(active or false),
            tostring(NHA.db and NHA.db[key .. "Enabled"] ~= false),
            tracker and tostring(tracker.known) or tostring(active ~= nil),
            tostring(tracker and tracker.armedByCast or false),
            readyIn,
            tostring(tracker and tracker.duration or "-"),
            tostring(tracker and (tracker.mode or "spell-ready") or "rule"),
            tostring(tracker and tracker.currentCharges or "-"),
            tostring(tracker and tracker.maxCharges or "-"))
    end
end

function NHA:OnLogin()
    if not self.db or self.charKeyMode == "session" then
        self:InitDatabase()
    end
    activeClass = GetActiveClass()

    -- Published on NHA so spec modules can log through the same source tag.
    if NemDiagnostics then
        NHADiag  = NemDiagnostics:RegisterSource("NemHealerAlerts", NHA_VERSION, "nha")
        NHA.Diag = NHADiag
        if NemDiagnostics.RegisterAlertSnapshotProvider then
            NemDiagnostics:RegisterAlertSnapshotProvider("NemHealerAlerts", WriteDiagnosticSnapshot)
        end
    end

    if not self.display then CreateDisplay() end
    if not self.uiPanel then self:BuildOptionsPanel() end
    if not self._commandsInitialized then
        self._commandsInitialized = true
        self:InitCommands()
    end

    local key, mod = FindActiveModule()
    if key and mod then
        ActivateModule(key, mod)
    end
    ApplyDisplaySettings()
end

-- =============================================================
-- Event Handler
-- =============================================================
local function HandleEvent(self, event, ...)
    if event == "PLAYER_LOGOUT" then
        coreState.exiting = true
        self.CooldownTracker:Suspend()
        if self.activeModule then NHA.CancelModuleWork(self.activeModule) end
        if coreState.testMode or coreState.testTicker then self:ToggleTest() end
        C.TeardownGameplayAudio()
        ClearDisplayWinner()
        HideUnprovenAlerts()
        return
    end
    if coreState.exiting then return end
    if event == "ADDON_LOADED" then
        local addonName = ...
        if addonName == ADDON_NAME then
            self:InitDatabase()
        end
        return
    end

    if event == "PLAYER_LOGIN" then
        self:OnLogin()
        return
    end

    if event == "SPELL_DATA_LOAD_RESULT" then
        local spellID, success = ...
        local activeMod = self.activeModule
        if activeMod and activeMod.RefreshVoiceLabels and IsAccessible(success) and success == true then
            activeMod.RefreshVoiceLabels()
        end
        if IsAccessible(spellID) and type(spellID) == "number"
           and self._pendingSpellNameIDs and self._pendingSpellNameIDs[spellID] then
            self._pendingSpellNameIDs[spellID] = nil
            if IsAccessible(success) and success == true then
                if activeMod and activeMod.alerts then
                    local changed = false
                    for _, alert in ipairs(activeMod.alerts) do
                        if alert.spellID == spellID and alert.spellLookupFailed then
                            local prev = alert.spellName
                            self:ResolveAlertSpellNames({ alert }, C_Spell, issecretvalue, true)
                            if not alert.spellLookupFailed and alert.spellName ~= prev then
                                changed = true
                            end
                        end
                    end
                    if changed then
                        ApplyDisplaySettings()
                        if self.RefreshOptionsPanel then self:RefreshOptionsPanel() end
                    end
                end
            end
        end
        return true
    end

    -- Above the activeModule guard: the controller runs with no spec loaded.
    if event == "ADDON_RESTRICTION_STATE_CHANGED" then
        local restrictionType, state = ...
        self.AuraAccess.OnRestrictionStateChanged(restrictionType, state)
        return
    end

    if event == "PLAYER_ENTERING_WORLD" then
        self.AuraAccess.SyncBuild()
        self.AuraAccess.RefreshRestrictions()
    end

    local mod = self.activeModule
    local db  = self.db

    if event == "PLAYER_SPECIALIZATION_CHANGED" then
        local unit = ...
        if unit ~= nil and (not IsAccessible(unit) or unit ~= "player") then return true end
        StartLiveSpecRefresh()
        return
    end

    if event == "PLAYER_TALENT_UPDATE"
    or event == "TRAIT_CONFIG_UPDATED" then
        local newKey, newMod = FindActiveModule(false)
        if newKey ~= self.activeModuleKey then
            if newKey and newMod then
                ActivateModule(newKey, newMod)
            else
                DeactivateCurrentModule()
                if coreState.testMode then self:ToggleTest() end
                local f = self.display
                if f then
                    for _, row in ipairs(f.alertRows) do
                        NHA._HideRowImmediate(row)
                    end
                    f:SetAlpha(1)
                    if f.flashGroup:IsPlaying() then f.flashGroup:Stop() end
                    ResetBreathCache(f)
                end
            end
            if self.RefreshOptionsPanel then self:RefreshOptionsPanel() end
        else
            if mod and mod.OnEvent then
                mod:OnEvent(db, event, ...)
            end
        end
        return
    end

    if event == "PLAYER_REGEN_ENABLED" and (specReadDegraded or not self.activeModule) then
        StartLiveSpecRefresh()
    elseif event == "SPELLS_CHANGED" and specReadDegraded then
        StartLiveSpecRefresh()
    end

    mod, db = self.activeModule, self.db
    if not mod then return end
    if coreState.dead and event ~= "PLAYER_DEAD" and event ~= "PLAYER_ALIVE" then return true end

    if event == "UNIT_ENTERED_VEHICLE" or event == "UNIT_EXITED_VEHICLE" then
        local unit = ...
        if unit ~= nil and (not IsAccessible(unit) or unit ~= "player") then return true end
        return
    end

    if event == "UPDATE_OVERRIDE_ACTIONBAR"
    or event == "PLAYER_MOUNT_DISPLAY_CHANGED"
    or event == "PLAYER_CONTROL_LOST"
    or event == "PLAYER_CONTROL_GAINED"
    or event == "ZONE_CHANGED_NEW_AREA"
    or event == "PET_BATTLE_OPENING_START"
    or event == "PET_BATTLE_OVER" then
        return
    end

    if event == "PLAYER_ENTERING_WORLD" then
        InvalidateGroupUnitsCache()
        ApplyDisplaySettings()
        if mod.OnEvent then mod:OnEvent(db, event, ...) end
        return
    end

    if event == "PLAYER_TARGET_CHANGED"
    or event == "PLAYER_FOCUS_CHANGED"
    or event == "GROUP_ROSTER_UPDATE" then
        InvalidateGroupUnitsCache()
        if mod.OnEvent then mod:OnEvent(db, event, ...) end
        return
    end

    if event == "PLAYER_DEAD" then
        coreState.dead = true
        self.CooldownTracker:Suspend()
        NHA.CancelModuleWork(mod)
        if coreState.testMode or coreState.testTicker then self:ToggleTest() end
        C.TeardownGameplayAudio()
        ClearDisplayWinner()
        local CT = self.CooldownTracker
        -- Restore the prior value, not false: a throw or nesting must not strand the flag.
        local priorPreserve = CT.preserveTrackers
        -- Dying does not remove the HoTs we cast, so the own-cast clock is left alone.
        CT.preserveTrackers = true
        local cleared, clearErr = pcall(function()
            if mod.ClearAllState then mod:ClearAllState() end
        end)
        CT.preserveTrackers = priorPreserve
        if not cleared then error(clearErr, 0) end
        return
    end
    if event == "PLAYER_ALIVE" then
        -- Life authority is reconciled by the outer event boundary, even without a module.
        return
    end

    if event == "PLAYER_REGEN_DISABLED" then
        if coreState.testMode or coreState.testTicker then self:ToggleTest() end
        self:OnVoiceCombatStart()
    elseif event == "PLAYER_REGEN_ENABLED" then
        self:OnVoiceCombatEnd()
    end

    if mod.OnEvent then
        local _, ignored, deferred = mod:OnEvent(db, event, ...)
        return ignored or deferred
    end
end

NHA:SetScript("OnEvent", function(self, event, ...)
    local CT = self.CooldownTracker
    CT.revision = (CT.revision or 0) + 1
    CT.event, CT.eventToken = event, CT.revision
    if event == "SPELL_UPDATE_COOLDOWN" then
        local buf = CT._cooldownScopeBuf
        if not buf then
            buf = {}
            CT._cooldownScopeBuf = buf
        end
        buf[1], buf[2], buf[3], buf[4], buf[5] = ...
        CT.cooldownScope = buf
    else
        CT.cooldownScope = nil
    end
    CT.cooldownQualified = nil
    if NHA._TraceSourceEvent then NHA._TraceSourceEvent("before", event, ...) end
    -- Life events belong to the core, not to the currently available specialization.
    -- After an uncertain ALIVE event, only a subsequent readable source-event life
    -- observation can reopen work; neither a timer nor an old death latch decides it.
    if event == "PLAYER_DEAD" then
        coreState.dead, coreState.lifeRecoveryPending = true, false
        CT:Suspend()
    elseif event == "PLAYER_ALIVE" then
        coreState.lifeRecoveryPending = true
    end
    if coreState.lifeRecoveryPending and not coreState.exiting and event ~= "PLAYER_LOGOUT" then
        local lifeOK, dead = pcall(rawget(_G, "UnitIsDeadOrGhost"), "player")
        if lifeOK and IsAccessible(dead) and dead == false then
            coreState.dead, coreState.lifeRecoveryPending = false, false
            CT.suspended = false
            local priorEvent = CT.event
            CT.event = "PLAYER_ALIVE"
            CT:SeedSet(CT.activeSet)
            CT.event = priorEvent
        else
            coreState.dead = true
            CT:Suspend()
        end
    end
    local set = CT.activeSet
    if set and event == "UNIT_SPELLCAST_SUCCEEDED" then
        local unit, _, spellID = ...
        if IsAccessible(unit) and unit == "player" and not IsAccessible(spellID) then
            if NHA._TraceSourceDetail then
                NHA._TraceSourceDetail("opaque-cast", "unit=%s spellID=%s retirement=all-trackers", unit, spellID)
            end
            for _, tracker in pairs(set.trackers) do
                tracker.ready, tracker.known, tracker.readyAt = nil, false, 0
                tracker.timingSource, tracker.currentCharges, tracker.observedMaxCharges = nil, nil, nil
                tracker.cooldownObservation, tracker.cooldownIdentity = nil, nil
                tracker.qualifiedGcdIdentity, tracker.qualifiedGcdStart, tracker.qualifiedGcdDuration = nil, nil, nil
                tracker.sampled = true
            end
            CT:Reschedule(set)
        end
    end
    if set and (event == "SPELL_UPDATE_COOLDOWN" or event == "SPELL_UPDATE_CHARGES"
        or event == "SPELLS_CHANGED" or event == "PLAYER_ENTERING_WORLD"
        or event == "PLAYER_REGEN_ENABLED" or event == "PLAYER_ALIVE") then
        CT:SeedSet(set)
    end
    local priorDispatching = dispatching
    local priorRequested, priorDelay = dispatchEvalRequested, dispatchEvalDelay
    dispatching = true
    dispatchEvalRequested, dispatchEvalDelay = false, nil
    local ok, result = pcall(HandleEvent, self, event, ...)
    local evalRequested, evalDelay = dispatchEvalRequested, dispatchEvalDelay
    dispatching = priorDispatching
    dispatchEvalRequested, dispatchEvalDelay = priorRequested, priorDelay
    -- Commit the source-qualified projection in this dispatch, before an already
    -- queued audio/owner callback can consume the previous Active/Evidence revision.
    -- Spec modules that explicitly coalesce/defer an event (e.g. 0.1s raid UNIT_AURA)
    -- return truthy via HandleEvent so Evaluate() runs on the coalesced callback
    -- under its own observation-revision guard.
    if ok then
        if not result and self.activeModule and self.db and event ~= "ADDON_LOADED" and event ~= "PLAYER_LOGIN" then
            Evaluate()
            if evalRequested and evalDelay and evalDelay > 0 then
                ScheduleEvaluate(evalDelay)
            end
        elseif evalRequested then
            ScheduleEvaluate(evalDelay)
        end
    end
    if NHA._TraceSourceEvent then NHA._TraceSourceEvent("after", event, ...) end
    CT.event, CT.eventToken, CT.cooldownScope, CT.cooldownQualified = nil, nil, nil, nil
    if not ok then HideUnprovenAlerts(); error(result, 0) end
end)

-- Diagnostic-only cast stages use a separate frame. They never enter the
-- gameplay dispatcher, advance observation revisions, seed or arm a tracker.
NHA.CooldownTraceObserver = CreateFrame("Frame")
NHA.CooldownTraceObserver:SetScript("OnEvent", function(_, event, unit, _, spellID)
    if not (NHA._TraceSourceActive and NHA._TraceSourceActive()) or not IsAccessible(unit) or unit ~= "player" then return end
    NHA._TraceSourceDetail("cast-stage", "observedEvent=%s unit=%s spellID=%s", event, unit, spellID)
end)
for _, event in ipairs({"UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP",
    "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED"}) do
    NHA.CooldownTraceObserver:RegisterUnitEvent(event, "player")
end

-- =============================================================
-- Core Event Registration
-- =============================================================
NHA:RegisterEvent("ADDON_LOADED")
NHA:RegisterEvent("PLAYER_LOGIN")
NHA:RegisterEvent("PLAYER_LOGOUT")
NHA:RegisterEvent("PLAYER_ENTERING_WORLD")
NHA:RegisterUnitEvent("PLAYER_SPECIALIZATION_CHANGED", "player")
NHA:RegisterEvent("PLAYER_TALENT_UPDATE")
NHA:RegisterEvent("TRAIT_CONFIG_UPDATED")
NHA:RegisterEvent("PLAYER_TARGET_CHANGED")
NHA:RegisterEvent("PLAYER_FOCUS_CHANGED")
NHA:RegisterEvent("GROUP_ROSTER_UPDATE")
NHA:RegisterEvent("PLAYER_REGEN_DISABLED")
NHA:RegisterEvent("PLAYER_REGEN_ENABLED")
NHA:RegisterEvent("SPELLS_CHANGED")
NHA:RegisterEvent("PLAYER_DEAD")
NHA:RegisterEvent("PLAYER_ALIVE")
pcall(NHA.RegisterUnitEvent, NHA, "UNIT_ENTERED_VEHICLE", "player")
pcall(NHA.RegisterUnitEvent, NHA, "UNIT_EXITED_VEHICLE", "player")
pcall(NHA.RegisterEvent, NHA, "UPDATE_OVERRIDE_ACTIONBAR")
pcall(NHA.RegisterEvent, NHA, "PLAYER_MOUNT_DISPLAY_CHANGED")
pcall(NHA.RegisterEvent, NHA, "PLAYER_CONTROL_LOST")
pcall(NHA.RegisterEvent, NHA, "PLAYER_CONTROL_GAINED")
pcall(NHA.RegisterEvent, NHA, "ZONE_CHANGED_NEW_AREA")
pcall(NHA.RegisterEvent, NHA, "PLAYER_UPDATE_RESTING")
pcall(NHA.RegisterEvent, NHA, "ACTIVE_DELVE_DATA_UPDATE")
pcall(NHA.RegisterEvent, NHA, "WALK_IN_DATA_UPDATE")
pcall(NHA.RegisterEvent, NHA, "SCENARIO_COMPLETED")
local petBattlesAPI = rawget(_G, "C_PetBattles")
if type(petBattlesAPI) == "table" and type(petBattlesAPI.IsInBattle) == "function" then
    pcall(NHA.RegisterEvent, NHA, "PET_BATTLE_OPENING_START")
    pcall(NHA.RegisterEvent, NHA, "PET_BATTLE_OVER")
end
pcall(NHA.RegisterEvent, NHA, "SPELL_DATA_LOAD_RESULT")
-- pcall: the .toc still lists pre-12.1 interfaces, where this event is unknown.
pcall(NHA.RegisterEvent, NHA, "ADDON_RESTRICTION_STATE_CHANGED")
