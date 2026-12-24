local ADDON_NAME, ns = ...
local NHA = CreateFrame("Frame")
_G.NemHealerAlerts = NHA

local L = ns.L
NHA.L = L
local VOICE_CLIP_DURATIONS = ns.VoiceDurations or {}

-- =============================================================
-- Upvalues
-- =============================================================
local pairs, ipairs           = pairs, ipairs
local math_floor, math_max, math_min = math.floor, math.max, math.min
local string_format           = string.format
local CreateFrame             = CreateFrame
local GetTime                 = GetTime
local UnitClass               = UnitClass
local C_UnitAuras             = C_UnitAuras
local CopyTable               = CopyTable
local issecretvalue           = issecretvalue or function() return false end
local canaccessvalue          = rawget(_G, "canaccessvalue") or function() return true end
local geterrorhandler         = geterrorhandler
local UnitIsDeadOrGhost       = rawget(_G, "UnitIsDeadOrGhost")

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

-- Event-owned diagnostic trace. It uses cached state and the existing cooldown
-- result only, never another gameplay API read or a timer.
local function WildGrowthTraceActive()
    return NHADiag and NHADiag:IsActive() and NHA.activeModule
        and (NHA.activeModule.specID == 105 or NHA.activeModule.specID == 264)
end

local function WildGrowthTraceValue(value)
    if issecretvalue(value) then return "<secret>" end
    if value == nil then return "<nil>" end
    if not IsAccessible(value) then return "<unreadable>" end
    local kind = type(value)
    if kind == "string" or kind == "number" or kind == "boolean" then return tostring(value) end
    return "<" .. kind .. ">"
end

local function WildGrowthTrace(phase, format, ...)
    if not WildGrowthTraceActive() then return end
    local state = NHA.activeModule.state
    local key = NHA.activeModule.specID == 105 and "wg" or "hr"
    local tracker = state and state.cooldowns and state.cooldowns[key]
    if not tracker then return end
    local values = {}
    for i = 1, select("#", ...) do values[i] = WildGrowthTraceValue(select(i, ...)) end
    local detail = string_format(format, unpack(values))
    local CT = NHA.CooldownTracker
    pcall(NHADiag.Log, NHADiag, "heal-source",
        "trace=HEAL-SOURCE-20260914-2 key=%s phase=%s event=%s rev=%s ready=%s known=%s active=%s armed=%s source=%s deadline=%s %s",
        key, phase, WildGrowthTraceValue(CT and CT.event), WildGrowthTraceValue(CT and CT.revision),
        WildGrowthTraceValue(tracker.ready), WildGrowthTraceValue(tracker.known),
        WildGrowthTraceValue(state[key .. "Active"]), WildGrowthTraceValue(tracker.armedByCast),
        WildGrowthTraceValue(tracker.timingSource), WildGrowthTraceValue(tracker.readyAt), detail)
end

local function WildGrowthTraceEvent(phase, event, ...)
    if not WildGrowthTraceActive() then return end
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        local unit, _, spellID = ...
        WildGrowthTrace(phase, "unit=%s spellID=%s", unit, spellID)
    elseif event == "SPELL_UPDATE_COOLDOWN" then
        local spellID, baseSpellID, category, recovery, itemID = ...
        WildGrowthTrace(phase, "spellID=%s baseSpellID=%s category=%s recovery=%s itemID=%s",
            spellID, baseSpellID, category, recovery, itemID)
    elseif event == "SPELL_UPDATE_CHARGES" or event == "PLAYER_TARGET_CHANGED"
        or event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED"
        or event == "PLAYER_ENTERING_WORLD" or event == "SPELLS_CHANGED"
        or event == "PLAYER_DEAD" or event == "PLAYER_ALIVE" then
        WildGrowthTrace(phase, "source-event")
    end
end

local NHA_VERSION = "v12.1.30"

-- =============================================================
-- Error Isolation
-- =============================================================
local function SafeCall(label, func, ...)
    local ok, result = pcall(func, ...)
    if not ok then
        local message = string_format("Nem: Healer Alerts [%s]: %s", label, tostring(result))
        local handler = geterrorhandler and geterrorhandler()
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
-- Asset Paths
-- =============================================================
local NHA_FONTS  = "Interface\\AddOns\\NemHealerAlerts\\Fonts\\"
local NHA_MEDIA  = "Interface\\AddOns\\NemHealerAlerts\\Media\\"
-- Forever-only voice cues; retail never plays a sound from here.
local NHA_FOREVER_MEDIA = "Interface\\AddOns\\NemHealerAlerts\\Forever\\Media\\"

-- =============================================================
-- Class Detection
-- =============================================================
local activeClass = nil

local function GetActiveClass()
    local _, class = UnitClass("player")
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
    end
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

-- =============================================================
-- Class Theme Colors
-- =============================================================
local CLASS_THEME_DEFAULT = { r=0, g=0.8, b=1.0 }  -- #00CCFF

local function GetClassTheme()
    local cls = activeClass
    if not cls and UnitClass then
        local _, c = UnitClass("player")
        cls = c
    end
    if cls and C_ClassColor and C_ClassColor.GetClassColor then
        local col = C_ClassColor.GetClassColor(cls)
        if col then return col.r, col.g, col.b end
    end
    return CLASS_THEME_DEFAULT.r, CLASS_THEME_DEFAULT.g, CLASS_THEME_DEFAULT.b
end

-- =============================================================
-- LibSharedMedia
-- =============================================================
local LSM = LibStub and LibStub("LibSharedMedia-3.0", true)

-- =============================================================
-- Sounds
-- =============================================================
local BUNDLED_SOUNDS = {
    ["Bell"]                        = NHA_MEDIA .. "Bell.ogg",
    ["Bleeper"]                     = NHA_MEDIA .. "Bleeper.ogg",
    ["Drums"]                       = NHA_MEDIA .. "Drums.ogg",
    ["Heartbeat Single"]            = NHA_MEDIA .. "HeartbeatSingle.ogg",
    ["Lamp"]                        = NHA_MEDIA .. "Lamp.ogg",
    ["Metal Gear Spotted"]          = NHA_MEDIA .. "MetalGearSpotted.ogg",
    ["Oh No"]                       = NHA_MEDIA .. "OhNo.ogg",
    ["Ping"]                        = NHA_MEDIA .. "Ping.ogg",
    ["Redfox"]                      = NHA_MEDIA .. "Redfox.ogg",
    ["Robot Blip"]                  = NHA_MEDIA .. "RobotBlip.ogg",
    ["Sharp Punch"]                 = NHA_MEDIA .. "SharpPunch.ogg",
    ["Shotgun"]                     = NHA_MEDIA .. "Shotgun.ogg",
    ["Sonar"]                       = NHA_MEDIA .. "Sonar.ogg",
    ["Sonarr"]                      = NHA_MEDIA .. "Sonarr.ogg",
    ["Water Drop"]                  = NHA_MEDIA .. "WaterDrop.ogg",

    ["Druid: Abundance"]            = NHA_MEDIA .. "druid_resto_abundance.ogg",
    ["Druid: Efflorescence"]        = NHA_MEDIA .. "druid_resto_efflorescence.ogg",
    ["Druid: Lifebloom Expiring"]   = NHA_MEDIA .. "druid_resto_lifebloom_expiring.ogg",
    ["Druid: Lifebloom Missing"]    = NHA_MEDIA .. "druid_resto_lifebloom_missing.ogg",
    ["Druid: Nature's Swiftness"]   = NHA_MEDIA .. "druid_resto_natures_swiftness.ogg",
    ["Druid: Soul of the Forest"]   = NHA_MEDIA .. "druid_resto_sotf.ogg",
    ["Druid: Swiftmend"]            = NHA_MEDIA .. "druid_resto_swiftmend.ogg",
    ["Druid: Tree of Life"]         = NHA_MEDIA .. "druid_resto_tree_of_life.ogg",
    ["Druid: Wild Growth"]          = NHA_MEDIA .. "druid_resto_wild_growth.ogg",

    ["Monk: Enveloping Mist"]       = NHA_MEDIA .. "monk_mw_enveloping_mist.ogg",
    ["Monk: Renewing Mist"]         = NHA_MEDIA .. "monk_mw_renewing_mist.ogg",
    ["Monk: Rising Sun Kick"]       = NHA_MEDIA .. "monk_mw_rising_sun_kick.ogg",
    ["Monk: Rushing Wind Kick"]     = NHA_MEDIA .. "monk_mw_rushing_wind_kick.ogg",
    ["Monk: Thunder Focus Tea"]     = NHA_MEDIA .. "monk_mw_thunder_focus_tea.ogg",

    ["Priest: Benediction"]         = NHA_MEDIA .. "priest_holy_benediction.ogg",
    ["Priest: Entropic Rift"]       = NHA_MEDIA .. "priest_disc_entropic_rift.ogg",
    ["Priest: Mind Blast"]          = NHA_MEDIA .. "priest_disc_mind_blast.ogg",
    ["Priest: Penance"]             = NHA_MEDIA .. "priest_disc_penance.ogg",
    ["Priest: Power Word Shield"]   = NHA_MEDIA .. "priest_disc_power_word_shield.ogg",
    ["Priest: Prayer of Mending"]   = NHA_MEDIA .. "priest_holy_prayer_of_mending.ogg",
    ["Priest: Radiance"]            = NHA_MEDIA .. "priest_disc_radiance.ogg",
    ["Priest: Sanctify"]            = NHA_MEDIA .. "priest_holy_sanctify.ogg",
    ["Priest: Serenity"]            = NHA_MEDIA .. "priest_holy_serenity.ogg",
    ["Priest: Spread Atonement"]    = NHA_MEDIA .. "priest_disc_spread_atonement.ogg",
    ["Priest: Void Shield"]         = NHA_MEDIA .. "priest_disc_void_shield.ogg",

    ["Shaman: Ancestral Swiftness"]  = NHA_MEDIA .. "shaman_resto_ancestral_swiftness.ogg",
    ["Shaman: Downpour"]             = NHA_MEDIA .. "shaman_resto_downpour.ogg",
    ["Shaman: Earth Shield"]         = NHA_MEDIA .. "shaman_resto_earth_shield.ogg",
    ["Shaman: Healing Rain"]         = NHA_MEDIA .. "shaman_resto_healing_rain.ogg",
    ["Shaman: Healing Stream Totem"] = NHA_MEDIA .. "shaman_resto_healing_stream_totem.ogg",
    ["Shaman: Nature's Swiftness"]   = NHA_MEDIA .. "shaman_resto_natures_swiftness.ogg",
    ["Shaman: Riptide"]              = NHA_MEDIA .. "shaman_resto_riptide.ogg",
    ["Shaman: Stormstream Totem"]    = NHA_MEDIA .. "shaman_resto_stormstream_totem.ogg",
    ["Shaman: Surging Totem"]        = NHA_MEDIA .. "shaman_resto_surging_totem.ogg",
    ["Shaman: Unleash Life"]         = NHA_MEDIA .. "shaman_resto_unleash_life.ogg",
    ["Shaman: Water Shield"]         = NHA_MEDIA .. "shaman_resto_water_shield.ogg",

    ["Paladin: Beacon of Faith"]    = NHA_MEDIA .. "paladin_holy_beacon_of_faith.ogg",
    ["Paladin: Beacon of Light"]    = NHA_MEDIA .. "paladin_holy_beacon_of_light.ogg",
    ["Paladin: Beacon of Virtue"]   = NHA_MEDIA .. "paladin_holy_beacon_of_virtue.ogg",
    ["Paladin: Divine Toll"]        = NHA_MEDIA .. "paladin_holy_divine_toll.ogg",
    ["Paladin: Holy Armaments"]     = NHA_MEDIA .. "paladin_holy_holy_armaments.ogg",
    ["Paladin: Holy Prism"]         = NHA_MEDIA .. "paladin_holy_holy_prism.ogg",
    ["Paladin: Holy Shock"]         = NHA_MEDIA .. "paladin_holy_holy_shock.ogg",
    ["Paladin: Judgment"]           = NHA_MEDIA .. "paladin_holy_judgment.ogg",
    ["Paladin: Spend Holy Power"]   = NHA_MEDIA .. "paladin_holy_spend_holy_power.ogg",

    ["Evoker: Dream Breath"]        = NHA_MEDIA .. "evoker_pres_dream_breath.ogg",
    ["Evoker: Fire Breath"]         = NHA_MEDIA .. "evoker_pres_fire_breath.ogg",
    ["Evoker: Merithra's Blessing"] = NHA_MEDIA .. "evoker_pres_merithras_blessing.ogg",
    ["Evoker: Reversion"]           = NHA_MEDIA .. "evoker_pres_reversion.ogg",
    ["Evoker: Spend Essence"]       = NHA_MEDIA .. "evoker_pres_spend_essence.ogg",
    ["Evoker: Stasis"]              = NHA_MEDIA .. "evoker_pres_stasis.ogg",
    ["Evoker: Temporal Anomaly"]    = NHA_MEDIA .. "evoker_pres_temporal_anomaly.ogg",
    ["Evoker: Temporal Barrier"]    = NHA_MEDIA .. "evoker_pres_temporal_barrier.ogg",
    ["Evoker: Verdant Embrace"]     = NHA_MEDIA .. "evoker_pres_verdant_embrace.ogg",
}

if LSM then
    for name, path in pairs(BUNDLED_SOUNDS) do
        LSM:Register("sound", name, path)
    end
end

local function GetSoundPath(name)
    if not name then return BUNDLED_SOUNDS["Robot Blip"] end
    local override = L:GetSoundOverride(name)
    if override then return override end
    if BUNDLED_SOUNDS[name] then return BUNDLED_SOUNDS[name] end
    if LSM then
        local p = LSM:Fetch("sound", name)
        if type(p) == "string" then return p:gsub("/", "\\") end
    end
    return BUNDLED_SOUNDS["Robot Blip"]
end

local function IsTTSSound(name)
    return name:find("^%w+:") ~= nil
end

local CLASS_VOICE_PREFIX = {
    DRUID   = "Druid",
    EVOKER  = "Evoker",
    MONK    = "Monk",
    PALADIN = "Paladin",
    PRIEST  = "Priest",
    SHAMAN  = "Shaman",
}

local function GetActiveClassVoicePrefix()
    local mod = NHA.activeModule
    if not mod then return nil end
    return CLASS_VOICE_PREFIX[mod.class]
end

-- Class TTS sounds display as "<localized class>: <localized spell>" so the dropdown
-- follows the game client's language without a locale row per entry. The sound NAME is
-- unchanged; it stays the SavedVariables key.
local TTS_DISPLAY = {
    ["Druid: Abundance"]             = { class = "DRUID",   spellID = 207383 },
    ["Druid: Efflorescence"]         = { class = "DRUID",   spellID = 145205 },
    ["Druid: Nature's Swiftness"]    = { class = "DRUID",   spellID = 132158 },
    ["Druid: Soul of the Forest"]    = { class = "DRUID",   spellID = 114108 },
    ["Druid: Swiftmend"]             = { class = "DRUID",   spellID = 18562 },
    ["Druid: Wild Growth"]           = { class = "DRUID",   spellID = 48438 },
    ["Monk: Enveloping Mist"]        = { class = "MONK",    spellID = 124682 },
    ["Monk: Renewing Mist"]          = { class = "MONK",    spellID = 119611 },
    ["Monk: Rising Sun Kick"]        = { class = "MONK",    spellID = 107428 },
    ["Monk: Rushing Wind Kick"]      = { class = "MONK",    spellID = 467307 },
    ["Monk: Thunder Focus Tea"]      = { class = "MONK",    spellID = 116680 },
    ["Priest: Benediction"]          = { class = "PRIEST",  spellID = 1262763 },
    ["Priest: Entropic Rift"]        = { class = "PRIEST",  spellID = 447444 },
    ["Priest: Mind Blast"]           = { class = "PRIEST",  spellID = 8092 },
    ["Priest: Penance"]              = { class = "PRIEST",  spellID = 47540 },
    ["Priest: Power Word Shield"]    = { class = "PRIEST",  spellID = 17 },
    ["Priest: Prayer of Mending"]    = { class = "PRIEST",  spellID = 41635 },
    ["Priest: Radiance"]             = { class = "PRIEST",  spellID = 194509 },
    ["Priest: Sanctify"]             = { class = "PRIEST",  spellID = 34861 },
    ["Priest: Serenity"]             = { class = "PRIEST",  spellID = 2050 },
    ["Priest: Void Shield"]          = { class = "PRIEST",  spellID = 1253593 },
    ["Shaman: Ancestral Swiftness"]  = { class = "SHAMAN",  spellID = 443454 },
    ["Shaman: Downpour"]             = { class = "SHAMAN",  spellID = 462603 },
    ["Shaman: Earth Shield"]         = { class = "SHAMAN",  spellID = 974 },
    ["Shaman: Healing Stream Totem"] = { class = "SHAMAN",  spellID = 5394 },
    ["Shaman: Nature's Swiftness"]   = { class = "SHAMAN",  spellID = 378081 },
    ["Shaman: Riptide"]              = { class = "SHAMAN",  spellID = 61295 },
    ["Shaman: Stormstream Totem"]    = { class = "SHAMAN",  spellID = 1267016 },
    ["Shaman: Unleash Life"]         = { class = "SHAMAN",  spellID = 73685 },
    ["Shaman: Water Shield"]         = { class = "SHAMAN",  spellID = 52127 },
    ["Paladin: Beacon of Faith"]     = { class = "PALADIN", spellID = 156910 },
    ["Paladin: Beacon of Light"]     = { class = "PALADIN", spellID = 53563 },
    ["Paladin: Beacon of Virtue"]    = { class = "PALADIN", spellID = 200025 },
    ["Paladin: Divine Toll"]         = { class = "PALADIN", spellID = 375576 },
    -- Holy Armaments is deliberately absent: 432459 is named Holy Bulwark by the
    -- client, but the recorded cue says "Holy Armaments". The label must match the
    -- audio, so this entry stays hand-translated.
    ["Paladin: Holy Prism"]          = { class = "PALADIN", spellID = 114165 },
    ["Paladin: Holy Shock"]          = { class = "PALADIN", spellID = 20473 },
    ["Paladin: Judgment"]            = { class = "PALADIN", spellID = 275773 },
    ["Evoker: Dream Breath"]         = { class = "EVOKER",  spellID = 355936 },
    ["Evoker: Fire Breath"]          = { class = "EVOKER",  spellID = 357208 },
    ["Evoker: Merithra's Blessing"]  = { class = "EVOKER",  spellID = 1256581 },
    ["Evoker: Reversion"]            = { class = "EVOKER",  spellID = 366155 },
    ["Evoker: Stasis"]               = { class = "EVOKER",  spellID = 370537 },
    ["Evoker: Temporal Anomaly"]     = { class = "EVOKER",  spellID = 373861 },
    ["Evoker: Temporal Barrier"]     = { class = "EVOKER",  spellID = 1291636 },
    ["Evoker: Verdant Embrace"]      = { class = "EVOKER",  spellID = 360995 },
}

local ttsDisplayCache = {}

local function SoundDisplayName(name)
    if not name or name == "" then return L[name or ""] end
    local cached = ttsDisplayCache[name]
    if cached then return cached end
    local map = TTS_DISPLAY[name]
    if map and C_Spell and C_Spell.GetSpellInfo then
        local className = LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[map.class]
        local info = C_Spell.GetSpellInfo(map.spellID)
        local spellName
        if not issecretvalue(info) and info then
            local candidate = info.name
            if not issecretvalue(candidate) and candidate and candidate ~= "" then spellName = candidate end
        end
        if className and spellName then
            local built = className .. ": " .. spellName
            ttsDisplayCache[name] = built
            return built
        end
    end
    return L[name]
end

local function SoundNameOrder(a, b)
    local aTTS, bTTS = IsTTSSound(a), IsTTSSound(b)
    if aTTS ~= bTTS then return aTTS end
    return a < b
end

local SOUND_NAMES = {}
do
    for k in pairs(BUNDLED_SOUNDS) do SOUND_NAMES[#SOUND_NAMES+1] = k end
    table.sort(SOUND_NAMES, SoundNameOrder)
end

-- Forever-only voices register here so the retail sound list never shows them.
function NHA:RegisterBundledSound(name, relativePath)
    if type(name) ~= "string" or name == "" or type(relativePath) ~= "string" or relativePath == "" then
        return false
    end
    if BUNDLED_SOUNDS[name] then return true end
    local path = relativePath
    if not path:find("Interface\\", 1, true) then path = NHA_MEDIA .. path end
    BUNDLED_SOUNDS[name] = path
    if LSM then LSM:Register("sound", name, path) end
    SOUND_NAMES[#SOUND_NAMES+1] = name
    table.sort(SOUND_NAMES, SoundNameOrder)
    return true
end

-- =============================================================
-- Fonts
-- =============================================================
local BUNDLED_FONTS = {
    ["Accidental Presidency"]   = NHA_FONTS .. "Accidental Presidency.ttf",
    ["Action Man"]              = NHA_FONTS .. "ActionMan.ttf",
    ["Alba Super"]              = NHA_FONTS .. "ALBAS___.ttf",
    ["Arm Wrestler"]            = NHA_FONTS .. "ArmWrestler.ttf",
    ["Avant Garde LT Book"]     = NHA_FONTS .. "AvantGarde_LT_Book_Regular.ttf",
    ["Baars"]                   = NHA_FONTS .. "BAARS___.TTF",
    ["Blazed"]                  = NHA_FONTS .. "Blazed.ttf",
    ["Boris Black Bloxx"]       = NHA_FONTS .. "BorisBlackBloxx.ttf",
    ["Boris Black Bloxx Dirty"] = NHA_FONTS .. "BorisBlackBloxxDirty.ttf",
    ["Cabin"]                   = NHA_FONTS .. "Cabin-Regular.ttf",
    ["Celestia Medium Redux"]   = NHA_FONTS .. "CelestiaMediumRedux1.55.ttf",
    ["Century Gothic"]          = NHA_FONTS .. "centurygothic.ttf",
    ["Collegia"]                = NHA_FONTS .. "COLLEGIA.ttf",
    ["Continuum Medium"]        = NHA_FONTS .. "ContinuumMedium.ttf",
    ["DejaVu Sans"]             = NHA_FONTS .. "DejaVuSans.ttf",
    ["DejaVu Sans Bold"]        = NHA_FONTS .. "DejaVuSans-Bold.ttf",
    ["Die Die Die"]             = NHA_FONTS .. "DieDieDie.ttf",
    ["Diogenes"]                = NHA_FONTS .. "DIOGENES.ttf",
    ["Disko"]                   = NHA_FONTS .. "Disko.ttf",
    ["Expressway Bold"]         = NHA_FONTS .. "Expressway-Bold.ttf",
    ["Fraks"]                   = NHA_FONTS .. "FRAKS___.ttf",
    ["Gotham Narrow Ultra"]     = NHA_FONTS .. "GothamNarrow-Ultra.ttf",
    ["Homespun"]                = NHA_FONTS .. "Homespun.ttf",
    ["Impact"]                  = NHA_FONTS .. "impact.ttf",
    ["JetBrains Mono"]          = NHA_FONTS .. "JetBrainsMono-Regular.ttf",
    ["Liberation Sans"]         = NHA_FONTS .. "LiberationSans-Regular.ttf",
    ["Liberation Serif"]        = NHA_FONTS .. "LiberationSerif-Regular.ttf",
    ["Mystik Orbs"]             = NHA_FONTS .. "MystikOrbs.ttf",
    ["Nanum Gothic"]            = NHA_FONTS .. "NanumGothic-Regular.ttf",
    ["Nunito"]                  = NHA_FONTS .. "Nunito-Regular.ttf",
    ["Pokemon Solid"]           = NHA_FONTS .. "Pokemon Solid.ttf",
    ["Prototype"]               = NHA_FONTS .. "Prototype.ttf",
    ["PT Sans Narrow Bold"]     = NHA_FONTS .. "PTSansNarrow-Bold.ttf",
    ["Roboto Condensed Bold"]   = NHA_FONTS .. "RobotoCondensed-Bold.ttf",
    ["Rock Show Whiplash"]      = NHA_FONTS .. "Rock Show Whiplash.ttf",
    ["SF Diego Sans"]           = NHA_FONTS .. "SF Diego Sans.ttf",
    ["Solange"]                 = NHA_FONTS .. "Solange.ttf",
    ["Starcine"]                = NHA_FONTS .. "starcine.ttf",
    ["Trashco"]                 = NHA_FONTS .. "trashco.ttf",
    ["Ubuntu Condensed"]        = NHA_FONTS .. "Ubuntu-C.ttf",
    ["Ubuntu Light"]            = NHA_FONTS .. "Ubuntu-L.ttf",
    ["Verdana"]                 = NHA_FONTS .. "Verdana.ttf",
    ["Waltograph UI"]           = NHA_FONTS .. "waltographUI.ttf",
    ["X360"]                    = NHA_FONTS .. "X360.ttf",
    ["Yanone Kaffeesatz"]       = NHA_FONTS .. "YanoneKaffeesatz-Regular.ttf",
}
local DEFAULT_FONT_NAME = "Gotham Narrow Ultra"
local ALERT_FALLBACK_FONT_NAME = "Roboto Condensed Bold"
local UI_FONT_NAME = "Prototype"
local UI_FALLBACK_FONT_NAME = "PT Sans Narrow Bold"
-- All quarantined fonts were restored at David's direction on 2026-09-05.
-- Fritz Quadrata remains unavailable because its asset was not in that collection.
local REMOVED_FONTS = { ["Fritz Quadrata"] = true }

function NHA.MigrateRemovedFont(profile)
    if type(profile) ~= "table" or not REMOVED_FONTS[profile.fontName] then return false end
    profile.fontName = DEFAULT_FONT_NAME
    return true
end

if LSM then
    for name, path in pairs(BUNDLED_FONTS) do
        LSM:Register("font", name, path)
    end
end

-- SetFont has no glyph fallback; probe the client's CJK fonts so non-CJK clients render CJK too.
local CJK_LOCALES = { zhCN = true, zhTW = true, koKR = true }
local CYRILLIC_LOCALES = { ruRU = true }
-- Faces whose cmap carries no Cyrillic block. Measured per file; a ruRU client
-- selecting one of these would render tofu, so it is substituted. Every other
-- bundled face renders Cyrillic and the user's choice is honoured.
local NO_CYRILLIC_FONTS = {
    -- Restored faces measured against all 66 Russian letters, 2026-09-05.
    ["Accidental Presidency"] = true,
    ["Action Man"] = true,
    ["Alba Super"] = true,
    ["Arm Wrestler"] = true,
    ["Avant Garde LT Book"] = true,
    ["Baars"] = true,
    ["Blazed"] = true,
    ["Boris Black Bloxx"] = true,
    ["Boris Black Bloxx Dirty"] = true,
    ["Collegia"] = true,
    ["Continuum Medium"] = true,
    ["Die Die Die"] = true,
    ["Diogenes"] = true,
    ["Disko"] = true,
    ["Fraks"] = true,
    ["Mystik Orbs"] = true,
    ["Pokemon Solid"] = true,
    ["SF Diego Sans"] = true,
    ["Solange"] = true,
    ["Starcine"] = true,
    ["Trashco"] = true,
    ["Waltograph UI"] = true,
    ["Yanone Kaffeesatz"] = true,

    ["Cabin"] = true,
    ["Nanum Gothic"] = true,
    ["Prototype"] = true,
}
-- Faces whose cmap lacks the Latin-1 Supplement / Latin Extended-A accents these
-- locales require. Measured per file.
local LATIN_EXT_LOCALES = {
    deDE = true, frFR = true, esES = true, esMX = true, ptBR = true, itIT = true,
}
local NO_LATIN_EXT_FONTS = {
    -- Restored faces missing characters in the measured 58-accent set, 2026-09-05.
    ["Accidental Presidency"] = true,
    ["Action Man"] = true,
    ["Alba Super"] = true,
    ["Arm Wrestler"] = true,
    ["Die Die Die"] = true,
    ["Fraks"] = true,
    ["Mystik Orbs"] = true,
    ["SF Diego Sans"] = true,
    ["Trashco"] = true,

    ["Nanum Gothic"] = true,   -- 1/35
}
local CJK_FONT_CANDIDATES = {
    zhTW = { "Fonts\\ARKai_T.ttf", "Fonts\\bKAI00M.ttf", "Fonts\\ARHei.ttf", "Fonts\\bHEI00M.ttf", "Fonts\\ARKai_C.ttf" },
    zhCN = { "Fonts\\ARHei.ttf", "Fonts\\ARKai_C.ttf", "Fonts\\bHEI00M.ttf", "Fonts\\bKAI00M.ttf" },
    koKR = { "Fonts\\2002.ttf", "Fonts\\K_Pagetext.TTF", "Fonts\\bHEI00M.ttf" },
}
local cjkFontResolved, fontProbeFS, fontPathUsable = {}, nil, {}
local fontProbeObjects, fontProbeSerial = {}, 0
local function IsUsableFontPath(path)
    if type(path) ~= "string" or path == "" then return false end
    -- A failed startup probe can recover on a later display update.
    if fontPathUsable[path] then return true end
    if not UIParent or not UIParent.CreateFontString or not GameFontNormal
        or type(CreateFont) ~= "function" then return false end
    -- Cold faces can require Font attachment before ordinary FontStrings load them.
    -- Keep one object per path so retries stay bounded and never change another face.
    local ok, loaded = pcall(function()
        local font = fontProbeObjects[path]
        if not font then
            fontProbeSerial = fontProbeSerial + 1
            font = CreateFont(ADDON_NAME .. "FontProbe" .. fontProbeSerial)
            fontProbeObjects[path] = font
        end
        fontProbeFS = fontProbeFS or UIParent:CreateFontString(nil, "ARTWORK")
        -- A neutral attachment forces a retry even when the same Font failed before.
        fontProbeFS:SetFontObject(GameFontNormal)
        font:SetFont(path, 12, "")
        fontProbeFS:SetFontObject(font)
        return fontProbeFS:GetFont()
    end)
    -- Setter returns are unreliable on live 12.1. Verify the loaded path instead.
    fontPathUsable[path] = ok and type(loaded) == "string"
        and loaded:gsub("/", "\\"):lower() == path:gsub("/", "\\"):lower()
    return fontPathUsable[path]
end
local function ResolveCJKFont(locale)
    if cjkFontResolved[locale] ~= nil then return cjkFontResolved[locale] or nil end
    for _, path in ipairs(CJK_FONT_CANDIDATES[locale] or {}) do
        if IsUsableFontPath(path) then
            cjkFontResolved[locale] = path
            return path
        end
    end
    cjkFontResolved[locale] = false
    return nil
end
local function LocaleFontOverride()
    local loc = L.GetLocale and L:GetLocale()
    if CJK_LOCALES[loc] then return ResolveCJKFont(loc) or STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF" end
    return nil
end

local function IsCyrillicLocale()
    local loc = L.GetLocale and L:GetLocale()
    return CYRILLIC_LOCALES[loc] == true
end

local function IsLatinExtLocale()
    local loc = L.GetLocale and L:GetLocale()
    return LATIN_EXT_LOCALES[loc] == true
end

local function ResolveAvailableFontPath(name)
    local bundled = BUNDLED_FONTS[name]
    if bundled then return IsUsableFontPath(bundled) and bundled or nil end
    if LSM then
        local path = LSM:Fetch("font", name)
        if type(path) == "string" then
            path = path:gsub("/", "\\")
            if IsUsableFontPath(path) then return path end
        end
    end
    return nil
end

local function ResolveUIFont()
    local override = LocaleFontOverride()
    if override then return override end
    if IsCyrillicLocale() then return BUNDLED_FONTS[UI_FALLBACK_FONT_NAME] end
    return ResolveAvailableFontPath(UI_FONT_NAME) or BUNDLED_FONTS[UI_FALLBACK_FONT_NAME]
end

local function GetCurrentFontPath()
    local override = LocaleFontOverride()
    if override then return override end
    local db = NHA.db
    local name = db and db.fontName or DEFAULT_FONT_NAME
    if (IsCyrillicLocale() and NO_CYRILLIC_FONTS[name])
        or (IsLatinExtLocale() and NO_LATIN_EXT_FONTS[name]) then
        name = ALERT_FALLBACK_FONT_NAME
    end
    return ResolveAvailableFontPath(name) or BUNDLED_FONTS[ALERT_FALLBACK_FONT_NAME]
end

local FONT_NAMES = {}
local function RefreshFontNames()
    for index = #FONT_NAMES, 1, -1 do FONT_NAMES[index] = nil end
    local seen = {}
    for name in pairs(BUNDLED_FONTS) do
        seen[name] = true
        FONT_NAMES[#FONT_NAMES + 1] = name
    end
    if LSM and type(LSM.HashTable) == "function" then
        local mediaType = LSM.MediaType and LSM.MediaType.FONT or "font"
        local ok, sharedFonts = pcall(LSM.HashTable, LSM, mediaType)
        if ok and type(sharedFonts) == "table" then
            for name, path in pairs(sharedFonts) do
                if name ~= "Friz Quadrata TT" and type(path) == "string" and not seen[name] then
                    seen[name] = true
                    FONT_NAMES[#FONT_NAMES + 1] = name
                end
            end
        end
    end
    table.sort(FONT_NAMES)
end
RefreshFontNames()

-- =============================================================
-- Saved-Variable Defaults
-- =============================================================
local CORE_DEFAULTS = {
    enabled          = true,
    combatOnly       = true,
    voiceEnabled     = true,
    muteReadyOnPull  = true,
    flash            = true,
    flashStyle       = "pulse",
    fontSize         = 25,
    fontName         = DEFAULT_FONT_NAME,
    fontOutline      = "OUTLINE",
    x                = 0,
    y                = 180,
    point            = "CENTER",
    relativePoint    = "CENTER",
    relativeTo       = "UIParent",
    soundChannel     = "Master",
    localeOverride   = "auto",
    singleAlertMode  = false,
    alertOffsets     = {},
    ver              = 14,
}

local coreState = {
    unlocked       = false,
    testMode       = false,
    testTicker     = nil,
    -- Single Alert Mode. Both are written only by Evaluate; OnUpdate reads them.
    singleActive   = false,  -- the mode is on for the current live or preview pass
    displayKey     = nil,    -- the winning alert key, or nil when nothing qualifies
}

-- =============================================================
-- Utility
-- =============================================================
local function MergeDefaults(dst, src)
    for k, v in pairs(src) do
        if type(v) == "table" then
            if type(dst[k]) ~= "table" then dst[k] = {} end
            MergeDefaults(dst[k], v)
        elseif dst[k] == nil then
            dst[k] = v
        end
    end
end

local PROFILE_MAX_FIELDS = 1024
local PROFILE_MAX_STRING = 512
local PROFILE_POINTS = {
    TOPLEFT=true, TOP=true, TOPRIGHT=true, LEFT=true, CENTER=true,
    RIGHT=true, BOTTOMLEFT=true, BOTTOM=true, BOTTOMRIGHT=true,
}
local PROFILE_CHANNELS = { Master=true, Music=true, SFX=true, Ambience=true, Dialog=true }
local PROFILE_OUTLINES = { [""]=true, OUTLINE=true, THICKOUTLINE=true }
local PROFILE_FLASH_STYLES = { pulse=true, fade=true }

local function IsFiniteProfileNumber(value)
    return type(value) == "number" and value == value and value > -1000000 and value < 1000000
end

local function IsKnownLocale(locale)
    if locale == "auto" then return true end
    if L.IsRegisteredLocale and L:IsRegisteredLocale(locale) then return true end
    if not L.GetAvailableLocales then return false end
    for _, info in ipairs(L:GetAvailableLocales()) do
        if info.Key == locale then return true end
    end
    return false
end

local profileSchemaCache
local function GetProfileSchema()
    if profileSchemaCache then return profileSchemaCache.schema, profileSchemaCache.alertKeys end
    local schema, alertKeys = {}, {}
    for key, value in pairs(CORE_DEFAULTS) do schema[key] = type(value) end
    for _, mod in pairs(NHA.specModules) do
        for key, value in pairs(mod.defaults or {}) do schema[key] = type(value) end
        for _, alert in ipairs(mod.alerts or {}) do
            if alert.key then
                alertKeys[alert.key] = true
                schema[alert.key .. "Enabled"] = "boolean"
                schema[alert.key .. "SoundEnabled"] = "boolean"
                schema[alert.key .. "SoundName"] = "string"
                schema[alert.key .. "AlertText"] = "string"
            end
        end
    end
    schema.alertColors = "colors"
    schema.alertOffsets = "offsets"
    profileSchemaCache = { schema = schema, alertKeys = alertKeys }
    return schema, alertKeys
end

function NHA.SanitizeImportedProfile(input)
    if type(input) ~= "table" then return nil end
    local schema, alertKeys = GetProfileSchema()
    local clean, fieldCount = {}, 0

    for key, value in pairs(input) do
        fieldCount = fieldCount + 1
        if fieldCount > PROFILE_MAX_FIELDS or type(key) ~= "string" or #key > 100 then return nil end
        local expected = schema[key]
        if expected == "colors" then
            if type(value) ~= "table" then return nil end
            local colors, count = {}, 0
            for alertKey, color in pairs(value) do
                count = count + 1
                if count > 128 then return nil end
                if alertKeys[alertKey] then
                    if type(color) ~= "table" then return nil end
                    local r, g, b = color.r, color.g, color.b
                    if not IsFiniteProfileNumber(r) or not IsFiniteProfileNumber(g) or not IsFiniteProfileNumber(b)
                       or r < 0 or r > 1 or g < 0 or g > 1 or b < 0 or b > 1 then return nil end
                    colors[alertKey] = { r = r, g = g, b = b }
                end
            end
            clean.alertColors = colors
        elseif expected == "offsets" then
            if type(value) ~= "table" then return nil end
            local offsets, count = {}, 0
            for alertKey, offset in pairs(value) do
                count = count + 1
                if count > 128 then return nil end
                if alertKeys[alertKey] then
                    if not IsFiniteProfileNumber(offset)
                       or offset ~= math_floor(offset) or offset < -400 or offset > 400 then return nil end
                    offsets[alertKey] = offset
                end
            end
            clean.alertOffsets = offsets
        elseif expected then
            if type(value) ~= expected then return nil end
            if expected == "number" then
                if not IsFiniteProfileNumber(value) then return nil end
                if key == "fontSize" and (value < 1 or value > 100 or value ~= math_floor(value)) then return nil end
                if key == "ver" and (value < 0 or value > CORE_DEFAULTS.ver or value ~= math_floor(value)) then return nil end
            elseif expected == "string" then
                if #value > PROFILE_MAX_STRING or value:find("%z") then return nil end
                if (key == "point" or key == "relativePoint") and not PROFILE_POINTS[value] then return nil end
                if key == "relativeTo" and value ~= "UIParent" then return nil end
                if key == "soundChannel" and not PROFILE_CHANNELS[value] then return nil end
                if key == "fontOutline" and not PROFILE_OUTLINES[value] then return nil end
                if key == "flashStyle" and not PROFILE_FLASH_STYLES[value] then return nil end
                if key == "localeOverride" and not IsKnownLocale(value) then return nil end
            end
            clean[key] = value
        end
    end

    if clean.ver == nil then clean.ver = 0 end
    return clean
end

local function MergeRecoveredProfile(target, recovered)
    for key, value in pairs(recovered or {}) do
        if key == "alertColors" or key == "alertOffsets" then
            target[key] = target[key] or {}
            for alertKey, alertValue in pairs(value) do target[key][alertKey] = alertValue end
        elseif key ~= "ver" then
            target[key] = value
        end
    end
end

function NHA.RepairSavedProfile(input)
    if type(input) ~= "table" then return nil end
    local clean = NHA.SanitizeImportedProfile(input)
    if clean then return clean end

    local schema, alertKeys = GetProfileSchema()
    local recovered, recoveredVersion = {}, 0
    if input.ver ~= nil then
        local versionOnly = NHA.SanitizeImportedProfile({ ver = input.ver })
        if versionOnly then recoveredVersion = versionOnly.ver end
    end
    for key, expected in pairs(schema) do
        if expected ~= "colors" and expected ~= "offsets" and input[key] ~= nil then
            local partial = NHA.SanitizeImportedProfile({ [key] = input[key] })
            if partial then MergeRecoveredProfile(recovered, partial) end
        end
    end
    local inputColors = type(input.alertColors) == "table" and input.alertColors or {}
    local inputOffsets = type(input.alertOffsets) == "table" and input.alertOffsets or {}
    for alertKey in pairs(alertKeys) do
        if inputColors[alertKey] ~= nil then
            local partial = NHA.SanitizeImportedProfile({ alertColors = { [alertKey] = inputColors[alertKey] } })
            if partial then MergeRecoveredProfile(recovered, partial) end
        end
        if inputOffsets[alertKey] ~= nil then
            local partial = NHA.SanitizeImportedProfile({ alertOffsets = { [alertKey] = inputOffsets[alertKey] } })
            if partial then MergeRecoveredProfile(recovered, partial) end
        end
    end
    recovered.ver = recoveredVersion
    recovered.alertColors = recovered.alertColors or {}
    recovered.alertOffsets = recovered.alertOffsets or {}
    return recovered
end

local function ValidProfileName(name)
    return type(name) == "string" and name ~= "" and #name <= PROFILE_MAX_STRING and not name:find("%z")
end

function NHA.RepairSavedVariables(store, charKey, defaultName)
    store = type(store) == "table" and store or {}
    charKey = type(charKey) == "string" and charKey or "Player - Realm"
    defaultName = ValidProfileName(defaultName) and defaultName or "Default"
    local rawProfiles = type(store.profiles) == "table" and store.profiles or {}
    local rawKeys = type(store.profileKeys) == "table" and store.profileKeys or {}
    local profiles = {}

    local function RecoverProfile(name)
        if profiles[name] ~= nil or not ValidProfileName(name) or type(rawProfiles[name]) ~= "table" then return false end
        local profile = NHA.RepairSavedProfile(rawProfiles[name])
        if not profile then return false end
        MergeDefaults(profile, CORE_DEFAULTS)
        profiles[name] = profile
        return true
    end

    if not RecoverProfile(defaultName) then
        profiles[defaultName] = {}
        MergeDefaults(profiles[defaultName], CORE_DEFAULTS)
    end
    local requested = rawKeys[charKey]
    if ValidProfileName(requested) then RecoverProfile(requested) end
    for name in pairs(rawProfiles) do RecoverProfile(name) end

    local activeName = ValidProfileName(requested) and profiles[requested] and requested or defaultName
    local profileKeys = { [charKey] = activeName }
    for key, name in pairs(rawKeys) do
        if key ~= charKey and type(key) == "string" and #key <= PROFILE_MAX_STRING and not key:find("%z")
           and ValidProfileName(name) and profiles[name] then profileKeys[key] = name end
    end
    store.profiles = profiles
    store.profileKeys = profileKeys
    return store
end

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
NHA.issecretvalue = issecretvalue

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
-- Shared Cooldown Tracker
-- =============================================================
NHA.CooldownTracker = NHA.CooldownTracker or {}

do
    local CT = NHA.CooldownTracker
    local AMBIGUOUS_COOLDOWN_MAX = 2
    CT.activeSet, CT.wakeAt, CT.wakeGeneration = nil, nil, 0
    CT._cooldownScopeBuf = CT._cooldownScopeBuf or {}

    local function Number(value)
        if not IsAccessible(value) or type(value) ~= "number" then return nil end
        if value ~= value or value == math.huge or value == -math.huge then return nil end
        return value
    end

    local function Field(info, key)
        if not IsAccessible(info) then return nil end
        local ok, value = pcall(IndexField, info, key)
        if ok and IsAccessible(value) then return value end
        return nil
    end

    local function CallGetTotalDuration(value)
        return value:GetTotalDuration()
    end

    local function Duration(value)
        local number = Number(value)
        if number then return number end
        if not IsAccessible(value) then return nil end
        local ok, result = pcall(CallGetTotalDuration, value)
        if ok then return Number(result) end
        return nil
    end

    local function TrackerMatchesSpellID(tracker, value)
        return value and (value == tracker.spellID or value == tracker.cooldownSpellID
            or value == tracker.fallbackCooldownSpellID or value == tracker.overrideSpellID)
    end

    local function StaleDeferredObservation(tracker)
        return CT.deferredRevision and tracker.observedRevision
            and tracker.observedRevision > CT.deferredRevision
            and tracker.observedSpellID == (tracker.cooldownSpellID or tracker.spellID)
    end

    local function MarkObservation(tracker)
        tracker.observedRevision = CT.revision or 0
        tracker.observedSpellID = tracker.cooldownSpellID or tracker.spellID
    end

    local function SetReadyAt(tracker, readyAt)
        tracker.readyAt = readyAt
    end

    local function ResetTracker(tracker)
        tracker.duration = tracker.baseDuration
        tracker.readyAt, tracker.known, tracker.ready = 0, false, nil
        tracker.armedByCast, tracker.timingSource = false, nil
        tracker.currentCharges, tracker.maxCharges = nil, nil
        tracker.observedMaxCharges = nil
        tracker.cooldownObservation, tracker.cooldownIdentity = nil, nil
        tracker.qualifiedGcdIdentity, tracker.qualifiedGcdStart, tracker.qualifiedGcdDuration = nil, nil, nil
        tracker.sampled, tracker.sampleToken = false, nil
    end

    local function InvalidateWake()
        CT.wakeGeneration = CT.wakeGeneration + 1
        CT.wakeAt = nil
    end

    local function WakeRevision(tracker)
        if tracker.timingSource == "cooldown" then return tracker.cooldownRevision end
        return tracker.observedRevision
    end

    -- Only deadlines supplied by an observation/cast enter this finite queue.
    -- Expired deadlines never rearm themselves, even when the re-read is unknown.
    function CT:Reschedule(set)
        if not set or self.activeSet ~= set or self.suspended then return end
        local now, earliest = GetTime(), nil
        -- A different source channel must not cancel an already-due authorized read.
        if self.wakeAt and self.wakeAt <= now then
            for _, tracker in pairs(set.trackers) do
                if tracker.readyAt == self.wakeAt and self.wakeRevisions
                    and self.wakeRevisions[tracker] == WakeRevision(tracker) then return end
            end
        end
        for _, tracker in pairs(set.trackers) do
            if tracker.readyAt > now and (not earliest or tracker.readyAt < earliest) then
                earliest = tracker.readyAt
            end
        end
        if earliest == self.wakeAt then
            -- A fresh observation may retain this deadline (including qualified GCD),
            -- or another tracker may join it. Keep each deadline owner's reservation
            -- current without replacing the timer or borrowing another channel's revision.
            if earliest then
                for _, tracker in pairs(set.trackers) do
                    if tracker.readyAt == earliest then self.wakeRevisions[tracker] = WakeRevision(tracker) end
                end
            end
            return
        end
        InvalidateWake()
        self.wakeAt = earliest
        if not earliest then return end
        local generation = self.wakeGeneration
        local wakeRevs = self._wakeRevisionsBuf
        if wakeRevs then
            wipe(wakeRevs)
        else
            wakeRevs = {}
            self._wakeRevisionsBuf = wakeRevs
        end
        self.wakeRevisions = wakeRevs
        for _, tracker in pairs(set.trackers) do wakeRevs[tracker] = WakeRevision(tracker) end
        C_Timer.After(math_max(0, earliest - now) + 0.01, function()
            if self.activeSet ~= set or self.wakeGeneration ~= generation then return end
            self.wakeAt = nil
            for _, tracker in pairs(set.trackers) do
                if tracker.readyAt > 0 and tracker.readyAt <= GetTime() then self:Seed(tracker) end
            end
            if NHA.ScheduleEvaluate then NHA.ScheduleEvaluate() end
            self:Reschedule(set)
        end)
    end

    function CT:CreateSet(definitions)
        local set = { trackers = {} }
        for key, definition in pairs(definitions) do
            local mode = definition.mode or (definition.chargeCapped and "charge-cap" or "spell-ready")
            set.trackers[key] = {
                key = key, spellID = definition.spellID,
                cooldownSpellID = definition.cooldownSpellID,
                overrideSpellID = definition.overrideSpellID,
                fallbackCooldownSpellID = definition.fallbackCooldownSpellID,
                fallbackDuration = definition.fallbackDuration,
                baseDuration = definition.duration, duration = definition.duration,
                mode = mode,
                spellReady = mode == "spell-ready", readyAt = 0, known = false,
                armedByCast = false, set = set,
            }
        end
        return set
    end

    function CT:Suspend()
        self.suspended = true
        InvalidateWake()
    end

    function CT:ActivateSet(set)
        if self.activeSet ~= set then InvalidateWake() end
        self.activeSet = set
        self:Reschedule(set)
    end

    function CT:DeactivateSet(set)
        if self.activeSet ~= set then return end
        self.activeSet = nil
        InvalidateWake()
    end

    function CT:ResetSet(set)
        if self.preserveTrackers or not set then return end
        for _, tracker in pairs(set.trackers) do ResetTracker(tracker) end
        if self.activeSet == set then InvalidateWake() end
    end

    local function ReadCooldown(spellID)
        if not C_Spell or not C_Spell.GetSpellCooldown then return nil end
        local ok, info = pcall(C_Spell.GetSpellCooldown, spellID)
        if (spellID == 48438 or spellID == 73920) and WildGrowthTraceActive() then
            if ok and IsAccessible(info) then
                local function TraceField(key)
                    local fieldOK, value = pcall(IndexField, info, key)
                    if not fieldOK then return "<field-error>" end
                    return value
                end
                WildGrowthTrace("cooldown-read", "ok=%s enabled=%s active=%s gcd=%s start=%s duration=%s",
                    ok, TraceField("isEnabled"), TraceField("isActive"), TraceField("isOnGCD"),
                    TraceField("startTime"), TraceField("duration"))
            else
                WildGrowthTrace("cooldown-read", "ok=%s record=<unreadable>", ok)
            end
        end
        if not ok or not IsAccessible(info) then return nil end
        local enabled = Field(info, "isEnabled")
        if enabled == false then return false, 0, nil end
        if enabled ~= true then return nil end
        local start, duration = Number(Field(info, "startTime")), Duration(Field(info, "duration"))
        local gcdOK, rawGcd = pcall(IndexField, info, "isOnGCD")
        local gcdSecret = not gcdOK or issecretvalue(rawGcd)
        local gcd
        if not gcdSecret and rawGcd ~= nil then
            if IsAccessible(rawGcd) and type(rawGcd) == "boolean" then
                gcd = rawGcd
            else
                gcdSecret = true
            end
        end
        if CT.event == "SPELL_UPDATE_COOLDOWN" and CT.cooldownQualified ~= false then
            if gcd == true then return nil, start, duration, "gcd" end
            -- A qualified negative distinguishes a genuinely short cooldown from GCD.
            if gcd == false then
                if start and start > 0 and duration and duration > 0 then
                    return start + duration <= GetTime(), start + duration, duration
                end
            end
        end
        -- isActive is NeverSecret. False establishes no active cooldown. True alone
        -- cannot distinguish the GCD, whose isOnGCD flag is event-context dependent.
        if Field(info, "isActive") == false then return true, 0, nil end
        if start == nil or duration == nil then return nil end
        if start == 0 and duration == 0 then return true, 0, nil end
        if start <= 0 or duration <= 0 then return nil end
        if duration <= AMBIGUOUS_COOLDOWN_MAX then
            local kind = gcdSecret and "short-secret"
                or (gcd == true and "short-gcd")
                or (gcd == false and "short-nongcd")
                or "short"
            return nil, start, duration, kind
        end
        local deadline = start + duration
        return deadline <= GetTime(), deadline, duration
    end

    function CT:RefreshCooldown(tracker)
        if not tracker then return false end
        if StaleDeferredObservation(tracker) then return tracker.known end
        local timingSource = "cooldown"
        local identity = tracker.cooldownSpellID or tracker.spellID
        local ready, deadline, duration, evidence = ReadCooldown(identity)
        if evidence == "gcd" then
            -- GCD is continuity evidence, never an independent ability-ready proof.
            if tracker.armedByCast or tracker.cooldownIdentity ~= identity then return false end
            if deadline and deadline > 0 and duration and duration > 0 then
                tracker.qualifiedGcdIdentity = identity
                tracker.qualifiedGcdStart = deadline
                tracker.qualifiedGcdDuration = duration
            else
                tracker.qualifiedGcdIdentity, tracker.qualifiedGcdStart, tracker.qualifiedGcdDuration = nil, nil, nil
            end
            duration = nil
            if tracker.known and tracker.ready == true and tracker.timingSource == "cooldown" then
                ready, deadline = true, tracker.readyAt
            elseif tracker.timingSource == "cooldown" and tracker.readyAt > 0 then
                ready, deadline = tracker.readyAt <= GetTime(), tracker.readyAt
            else return false end
        elseif evidence == "short-gcd" or evidence == "short"
            or evidence == "short-nongcd" or evidence == "short-secret" then
            local shortStart, shortDur = deadline, duration
            duration = nil
            local matchesQualifiedGcd = (evidence == "short-gcd" or evidence == "short")
                and CT.event ~= "SPELL_UPDATE_COOLDOWN"
                and tracker.qualifiedGcdIdentity == identity
                and tracker.qualifiedGcdStart ~= nil
                and tracker.qualifiedGcdStart == shortStart
                and tracker.qualifiedGcdDuration == shortDur
            if matchesQualifiedGcd then
                if tracker.armedByCast or tracker.cooldownIdentity ~= identity then return false end
                if tracker.known and tracker.ready == true and tracker.timingSource == "cooldown" then
                    ready, deadline = true, tracker.readyAt
                elseif tracker.timingSource == "cooldown" and tracker.readyAt > 0 then
                    ready, deadline = tracker.readyAt <= GetTime(), tracker.readyAt
                else
                    return false
                end
            else
                tracker.qualifiedGcdIdentity, tracker.qualifiedGcdStart, tracker.qualifiedGcdDuration = nil, nil, nil
                if CT.event ~= "SPELL_UPDATE_COOLDOWN"
                    and not tracker.armedByCast
                    and tracker.cooldownIdentity == identity
                    and tracker.timingSource == "cooldown"
                    and tracker.readyAt > GetTime() then
                    -- Outside SPELL_UPDATE_COOLDOWN, isOnGCD is undocumented/absent (or unreadable/invalid);
                    -- preserve an active proven cooldown deadline without arming a new timer.
                    ready, deadline = false, tracker.readyAt
                else
                    -- Never emit ready = true and never arm a wake from an ambiguous short snapshot.
                    return false
                end
            end
        else
            tracker.qualifiedGcdIdentity, tracker.qualifiedGcdStart, tracker.qualifiedGcdDuration = nil, nil, nil
        end
        if tracker.fallbackCooldownSpellID and (ready == nil or ready == true) then
            local fallback, fallbackDeadline, fallbackDuration = ReadCooldown(tracker.fallbackCooldownSpellID)
            if fallback == false then
                if tracker.fallbackDuration and fallbackDuration and fallbackDeadline > 0 then
                    -- An alias can supply the cast start without sharing the spell's
                    -- duration. Its declared base only suppresses pending a fresh read.
                    local ownDuration = tracker.fallbackDuration
                    fallbackDeadline = fallbackDeadline - fallbackDuration + ownDuration
                    fallbackDuration = ownDuration
                    if fallbackDeadline <= GetTime() then return false end
                    timingSource = "estimate"
                end
                ready, deadline, duration = fallback, fallbackDeadline, fallbackDuration
            end
        end
        if ready == nil then return false end
        tracker.ready, tracker.known, tracker.armedByCast = ready, true, false
        tracker.cooldownIdentity = identity
        tracker.cooldownRevision = self.revision or 0
        tracker.timingSource = timingSource
        if duration then tracker.duration = duration end
        SetReadyAt(tracker, deadline)
        self:Reschedule(tracker.set)
        return true
    end

    function CT:RefreshCharges(tracker)
        if not tracker then return false end
        if StaleDeferredObservation(tracker) then return tracker.known end
        tracker.observedMaxCharges = nil
        if tracker.mode == "spell-ready" then return false end
        if not C_Spell or not C_Spell.GetSpellCharges then return false end
        local ok, info = pcall(C_Spell.GetSpellCharges, tracker.cooldownSpellID or tracker.spellID)
        if not ok or not IsAccessible(info) then return false end
        local maximum = Number(Field(info, "maxCharges"))
        if not maximum or maximum < 1 or maximum % 1 ~= 0 then return false end
        tracker.maxCharges = maximum
        tracker.observedMaxCharges = maximum
        -- A single charge has a separate cooldown/cast path. Never synthesize its cap.
        if maximum == 1 then return false, maximum end
        local curOK, rawCurrentVal = pcall(IndexField, info, "currentCharges")
        local currentIsSecret = curOK and (issecretvalue(rawCurrentVal)
            or (rawCurrentVal ~= nil and not IsAccessible(rawCurrentVal)))
        local rawCurrent = (curOK and IsAccessible(rawCurrentVal)) and rawCurrentVal or nil
        local active = Field(info, "isActive")
        local current = Number(rawCurrent)
        -- Only a genuinely secret/protected count may fall through to recharge activity.
        -- A readable nil, non-number, NaN, out-of-range, or non-integer count fails closed.
        if not currentIsSecret and (not current or current < 0
            or current > maximum or current % 1 ~= 0) then return false end
        local ready
        if current then
            if tracker.mode == "charge-ready" then ready = current >= 1
            else ready = current >= maximum end
        elseif type(active) == "boolean" then
            if tracker.mode ~= "charge-ready" or active == false then ready = not active end
        end
        tracker.currentCharges = current
        if ready == nil then return false end
        tracker.ready, tracker.known, tracker.armedByCast = ready, true, false
        tracker.timingSource = "charges"
        local start = Number(Field(info, "cooldownStartTime"))
        local duration = Duration(Field(info, "cooldownDuration"))
        if duration and duration > 0 then tracker.duration = duration end
        -- This is only a wake for a fresh read, never a synthetic charge increment.
        SetReadyAt(tracker, start and start > 0 and duration and duration > 0 and start + duration or 0)
        self:Reschedule(tracker.set)
        return true
    end

    -- IDs identify the ability family; categories can affect others without making
    -- their event-context GCD flag authoritative. Protected scope is not global proof.
    local function CooldownScope(tracker)
        local scope = CT.cooldownScope
        if not scope then return true, true end
        -- A readable nil spell ID documents a global update even with optional
        -- metadata. A protected spell ID does not establish that global scope.
        if not issecretvalue(scope[1]) and scope[1] == nil then return true, true end
        local id, base, category, recovery = Number(scope[1]), Number(scope[2]), Number(scope[3]), Number(scope[4])
        if TrackerMatchesSpellID(tracker, id) or TrackerMatchesSpellID(tracker, base) then return true, true end
        local allNil = true
        for i = 1, 5 do
            if issecretvalue(scope[i]) or scope[i] ~= nil then allNil = false end
        end
        if allNil then return true, true end
        if recovery == 133 then return true, true end
        -- Readable nil category fields mean absence, like the legacy zero.
        -- Every supplied identity must be a valid ID before proving exclusion.
        local noCategory = not issecretvalue(scope[3]) and (scope[3] == nil or category == 0)
        local noRecovery = not issecretvalue(scope[4]) and (scope[4] == nil or recovery == 0)
        local plainID = not issecretvalue(scope[1]) and (scope[1] == nil or (id and id >= 0 and id % 1 == 0))
        local plainBase = not issecretvalue(scope[2]) and (scope[2] == nil or (base and base >= 0 and base % 1 == 0))
        if plainID and plainBase and noCategory and noRecovery and (id or base) then return false, false end
        return true, false
    end

    function CT:Seed(tracker)
        if not tracker or self.suspended then return false end
        if self.event == "SPELL_UPDATE_COOLDOWN" then
            local relevant, qualified = CooldownScope(tracker)
            if tracker.spellID == 48438 or tracker.spellID == 73920 then
                WildGrowthTrace("scope", "relevant=%s qualified=%s", relevant, qualified)
            end
            if not relevant then return tracker.known end
            self.cooldownQualified = qualified
        end
        if StaleDeferredObservation(tracker) then return tracker.known end
        if self.event == "SPELL_UPDATE_CHARGES" and tracker.mode == "spell-ready" then return tracker.known end
        local cooldownOnly = self.event == "SPELL_UPDATE_COOLDOWN"
        if cooldownOnly and tracker.mode ~= "spell-ready" and not tracker.singleObserved then
            -- This channel cannot invalidate count/capacity. Retire any old max-one
            -- cooldown snapshot so a later capacity change cannot revive stale timing.
            tracker.cooldownObservation = nil
            return tracker.known
        end
        if self.eventToken and tracker.sampleToken == self.eventToken
            and tracker.observedSpellID == (tracker.cooldownSpellID or tracker.spellID) then return tracker.known end
        tracker.sampleToken, tracker.sampled = self.eventToken, true
        MarkObservation(tracker)
        local refreshed, maximum
        if cooldownOnly or tracker.mode == "spell-ready" then
            maximum = tracker.observedMaxCharges
        else
            refreshed, maximum = self:RefreshCharges(tracker)
            tracker.singleObserved = maximum == 1
            -- Leaving (or losing proof of) single capacity retires that regime's
            -- independent cooldown observation. An unchanged max-one charge event
            -- still retains it without rereading the cooldown channel.
            if not tracker.singleObserved then tracker.cooldownObservation = nil end
        end
        if refreshed then return true end
        if self.event == "SPELL_UPDATE_CHARGES" and maximum == 1 then
            local observation = tracker.cooldownObservation
            if observation and observation.identity == (tracker.cooldownSpellID or tracker.spellID) then
                tracker.ready, tracker.known = observation.ready, true
                tracker.readyAt, tracker.timingSource = observation.deadline, observation.source
                return true
            end
        elseif tracker.mode == "spell-ready" or maximum == 1 then
            if self:RefreshCooldown(tracker) then
                local obs = tracker._cooldownObservationBuf
                if not obs then
                    obs = {}
                    tracker._cooldownObservationBuf = obs
                end
                obs.identity = tracker.cooldownSpellID or tracker.spellID
                obs.ready = tracker.ready
                obs.deadline = tracker.readyAt
                obs.source = tracker.timingSource
                tracker.cooldownObservation = obs
                return true
            end
            tracker.cooldownObservation = nil
        end
        -- A new relevant UNKNOWN retires positive/deadline proof. Cast estimates only suppress.
        tracker.ready, tracker.known = nil, false
        tracker.qualifiedGcdIdentity, tracker.qualifiedGcdStart, tracker.qualifiedGcdDuration = nil, nil, nil
        if tracker.timingSource ~= "cast" and tracker.timingSource ~= "estimate" then
            tracker.readyAt, tracker.timingSource = 0, nil
        end
        return false
    end

    function CT:SeedSet(set)
        if not set then return false end
        local refreshed = false
        for _, tracker in pairs(set.trackers) do
            if self:Seed(tracker) then refreshed = true end
        end
        self:Reschedule(set)
        return refreshed
    end

    function CT:Arm(tracker, durationOverride)
        if not tracker then return false end
        local duration = durationOverride or tracker.duration or tracker.baseDuration
        tracker.ready, tracker.known = nil, false
        tracker.currentCharges = nil
        tracker.observedMaxCharges = nil
        tracker.cooldownObservation, tracker.cooldownIdentity = nil, nil
        tracker.qualifiedGcdIdentity, tracker.qualifiedGcdStart, tracker.qualifiedGcdDuration = nil, nil, nil
        -- A synchronous presentation pass must not resample the same-frame zero
        -- cooldown after a cast. Charge refunds still have their independent reader.
        tracker.sampled, tracker.sampleToken = tracker.mode == "spell-ready" or tracker.singleObserved, self.eventToken
        tracker.armedByCast, tracker.timingSource = true, "cast"
        MarkObservation(tracker)
        -- A cast invalidates stale cap evidence but never decrements a cached count.
        -- Fresh API reads (including immediate refunds) always win in IsReady.
        if type(duration) == "number" and duration > 0 then
            SetReadyAt(tracker, GetTime() + duration)
        else
            SetReadyAt(tracker, 0)
        end
        self:Reschedule(tracker.set)
        return true
    end

    function CT:IsReady(tracker)
        if not tracker then return nil end
        if self.evaluating and tracker.sampled
            and tracker.observedSpellID == (tracker.cooldownSpellID or tracker.spellID) then
            if tracker.ready ~= nil then return tracker.ready end
        elseif self:Seed(tracker) then return tracker.ready end
        local single = tracker.mode == "spell-ready" or tracker.singleObserved
        if single and tracker.readyAt > 0 then
            if tracker.timingSource == "cooldown" then
                -- An independently readable cooldown supplies its own expiry.
                tracker.ready = tracker.readyAt <= GetTime()
                tracker.known = true
                return tracker.ready
            elseif (tracker.timingSource == "cast" or tracker.timingSource == "estimate")
                and tracker.readyAt > GetTime() then
                -- Cast estimates can suppress, but cannot invent a ready transition.
                tracker.ready, tracker.known = false, true
                return false
            end
        end
        tracker.ready, tracker.known = nil, false
        return nil
    end

end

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

-- =============================================================
-- Sound Playback
-- =============================================================
local VOICE_PRIO_LOW      = 1
local VOICE_PRIO_NORMAL   = 2
local VOICE_PRIO_HIGH     = 3
local VOICE_PRIO_CRITICAL = 4
NHA.VOICE_PRIO_LOW      = VOICE_PRIO_LOW
NHA.VOICE_PRIO_NORMAL   = VOICE_PRIO_NORMAL
NHA.VOICE_PRIO_HIGH     = VOICE_PRIO_HIGH
NHA.VOICE_PRIO_CRITICAL = VOICE_PRIO_CRITICAL

local VOICE_START_INTERVAL      = 2.0
local VOICE_COOLDOWN_SECONDS    = 4.0
-- Unknown custom media owns a bounded conservative tail; its actual duration is not guaranteed.
local VOICE_CUE_DURATION_GUESS  = 5.0
-- Installed generic effects, decoded and rounded upward to milliseconds in the audio audit.
local EFFECT_DURATIONS = {
    ["Bell.ogg"]=0.648,
    ["Bleeper.ogg"]=0.301,
    ["Drums.ogg"]=0.563,
    ["HeartbeatSingle.ogg"]=0.999,
    ["Lamp.ogg"]=1.246,
    ["MetalGearSpotted.ogg"]=0.729,
    ["OhNo.ogg"]=1.520,
    ["Ping.ogg"]=0.439,
    ["Redfox.ogg"]=0.089,
    ["RobotBlip.ogg"]=0.680,
    ["SharpPunch.ogg"]=0.397,
    ["Shotgun.ogg"]=0.566,
    ["Sonar.ogg"]=2.247,
    ["Sonarr.ogg"]=0.643,
    ["WaterDrop.ogg"]=0.189,
}

local function GetVoiceClipDuration(path, locale)
    if type(path) == "string" then
        local normalized = path:gsub("/", "\\")
        if normalized:find("\\", 1, true) and normalized:sub(1, #NHA_MEDIA) ~= NHA_MEDIA
            and normalized:sub(1, #NHA_FOREVER_MEDIA) ~= NHA_FOREVER_MEDIA then
            return VOICE_CUE_DURATION_GUESS
        end
    end
    local filename = type(path) == "string" and path:match("([^/\\]+)$")
    locale = locale or (L.GetLocale and L:GetLocale()) or "enUS"
    local localized = VOICE_CLIP_DURATIONS[locale]
    local english = VOICE_CLIP_DURATIONS.enUS or VOICE_CLIP_DURATIONS
    return (filename and localized and localized[filename])
        or (filename and english and english[filename])
        or (filename and EFFECT_DURATIONS[filename])
        or VOICE_CUE_DURATION_GUESS
end
NHA.GetVoiceClipDuration = GetVoiceClipDuration
-- Visual rank never bypasses successful-start admission.

local voice = {
    handle          = nil,
    priority        = 0,
    rank            = nil,   -- Single Alert Mode: rank of the playing cue, else nil
    expectedEnd     = 0,
    lastEnd         = 0,
    combatStart     = 0,
    combatStartUsed = false,
    perAlertLast    = {},
    lastStart       = nil,
    generation      = 0,
}

-- Both modes defer requests until evaluation succeeds. Observed edges, pending intent,
-- visual ownership and successful announcements are separate; UNKNOWN never rearms speech.
local voiceDefer = {
    armed           = false,
    asked           = {},
    lastWinner      = nil,
    episodes        = {},
    pullMuted       = {},
    allowed         = false,
    tieBreakYielded = false,
}

-- E1 pull-mute + E14 cross-addon voice coordination grouped in one table to stay
-- well below Lua 5.1's 200 file-scope local variable ceiling.
local VoiceCoord = {
    PEERS = {
        { global = "NemPetAlerts",  precedence = 4 },
        { global = "NemTankAlerts", precedence = 3 },
        { global = "NemDPSAlerts",  precedence = 1 },
    },
    SELF_PRECEDENCE   = 2,
    MAX_RESERVE_SEC   = 15.0,
    TIEBREAK_DEFER_SEC = 0.05,
    CRITICAL_GAP_SEC  = 0.15,
    reservations      = {},
    tieBreakYielded   = {},
}

function VoiceCoord.PlainNumber(value)
    if not IsAccessible(value) or type(value) ~= "number" then return nil end
    if value ~= value or value == math.huge or value == -math.huge then return nil end
    return value
end

function VoiceCoord.ResolveTracker(mod, alert)
    local cooldowns = mod and mod.state and mod.state.cooldowns
    if type(cooldowns) ~= "table" or not alert then return nil end
    return cooldowns[alert.trackerKey or alert.key]
end

function VoiceCoord.IsPullMuteExempt(mod, alert, tracker)
    if not alert or alert.pullMuteExempt == true then return true end
    if not tracker then return true end
    if tracker.mode == "charge-cap" then return true end
    if tracker.mode == "charge-cap-multi" and tracker.observedMaxCharges and tracker.observedMaxCharges >= 2 then
        return true
    end
    return false
end

function VoiceCoord.IsTrackerProvenReadyPrePull(tracker, now)
    if not tracker then return false end
    if tracker.ready == true then return true end
    local single = tracker.mode == "spell-ready" or tracker.singleObserved
    if single and tracker.timingSource == "cooldown" and tracker.readyAt
        and tracker.readyAt > 0 and tracker.readyAt <= now then
        return true
    end
    return false
end

function VoiceCoord.CapturePullReadyState()
    wipe(voiceDefer.pullMuted)
    local db, mod = NHA.db, NHA.activeModule
    if not db or db.muteReadyOnPull == false or not mod or not mod.alerts or not mod.state then return end
    local now = VoiceCoord.PlainNumber(GetTime()) or 0
    for _, alert in ipairs(mod.alerts) do
        local key = alert.key
        local tracker = VoiceCoord.ResolveTracker(mod, alert)
        if not VoiceCoord.IsPullMuteExempt(mod, alert, tracker) then
            local alreadyReady = mod.state[key .. "Active"] == true
                or VoiceCoord.IsTrackerProvenReadyPrePull(tracker, now)
            if alreadyReady then
                voiceDefer.pullMuted[key] = true
                local ep = voiceDefer.episodes[key]
                if ep and not ep.announced then
                    ep.pending = false
                    ep.announced = true
                    ep.pullMuted = true
                end
            end
        end
    end
end

local _voicePrioCaches = setmetatable({}, { __mode = "k" })

local function _voiceTick()
    if voice.handle and GetTime() >= voice.expectedEnd then
        voice.lastEnd  = voice.expectedEnd
        voice.handle   = nil
        voice.priority = 0
        voice.rank     = nil
    end
end

local function _voiceStopCurrent()
    _voiceTick()
    local stopped = false
    if voice.handle then
        if voice.stopAttempted or not StopSound then return false end
        voice.stopAttempted = true
        local ok, result = pcall(StopSound, voice.handle)
        if not ok or (IsAccessible(result) and result == false) then return false end
        stopped = true
    end
    voice.lastEnd  = GetTime()
    -- A stopped clip no longer owns its tail. A clip with no stop handle still plays out.
    if stopped then voice.expectedEnd = voice.lastEnd end
    voice.handle   = nil
    voice.priority = 0
    voice.rank     = nil
end

local function _voiceIsCueName(name)
    return type(name) == "string" and name:find(":", 1, true) ~= nil
end

local function _voicePriorityFor(alertKey)
    local mod = NHA.activeModule
    if not mod or not mod.alerts then return VOICE_PRIO_NORMAL end
    local cache = _voicePrioCaches[mod]
    if not cache then
        cache = {}
        for _, a in ipairs(mod.alerts) do
            cache[a.key] = a.priority or VOICE_PRIO_NORMAL
        end
        _voicePrioCaches[mod] = cache
    end
    return cache[alertKey] or VOICE_PRIO_NORMAL
end

function NHA:OnVoiceCombatStart()
    voice.combatStart     = GetTime()
    voice.combatStartUsed = false
    VoiceCoord.CapturePullReadyState()
end

function NHA:OnVoiceCombatEnd()
    voice.combatStart     = 0
    voice.combatStartUsed = false
    wipe(voiceDefer.pullMuted)
end

function VoiceCoord.PeerDeferDeadline(now, myPriority, allowTieBreak)
    local activeDeadline, tieBreakDeadline
    for _, entry in ipairs(VoiceCoord.PEERS) do
        local peer = rawget(_G, entry.global)
        if IsAccessible(peer) and type(peer) == "table" then
            local method = rawget(peer, "GetManagedVoiceStateV1")
            if IsAccessible(method) and type(method) == "function" then
                local ok, pstate = pcall(method, peer)
                if ok and IsAccessible(pstate) and type(pstate) == "table"
                    and getmetatable(pstate) == nil then
                    local major = VoiceCoord.PlainNumber(rawget(pstate, "apiMajor"))
                    local active = rawget(pstate, "active")
                    local deadline = VoiceCoord.PlainNumber(rawget(pstate, "busyUntil"))
                    local generation = VoiceCoord.PlainNumber(rawget(pstate, "generation"))
                    if major == 1 and IsAccessible(active) and type(active) == "boolean"
                        and deadline and generation and generation % 1 == 0 then
                        if active then
                            local res = VoiceCoord.reservations[entry.global]
                            if not res or res.owner ~= peer or res.generation ~= generation then
                                res = {
                                    owner = peer,
                                    generation = generation,
                                    deadline = math_min(deadline, now + VoiceCoord.MAX_RESERVE_SEC),
                                }
                                VoiceCoord.reservations[entry.global] = res
                            end
                            local clamped = math_min(deadline, res.deadline)
                            if clamped > now and (not activeDeadline or clamped > activeDeadline) then
                                activeDeadline = clamped
                            end
                        elseif allowTieBreak then
                            local peerPending = VoiceCoord.PlainNumber(rawget(pstate, "pendingPriority"))
                            if peerPending and peerPending > 0 then
                                if peerPending > myPriority
                                    or (peerPending == myPriority and entry.precedence > VoiceCoord.SELF_PRECEDENCE) then
                                    local prev = VoiceCoord.tieBreakYielded[entry.global]
                                    if not (prev and prev.owner == peer and prev.generation == generation
                                        and prev.pending == peerPending) then
                                        VoiceCoord.tieBreakYielded[entry.global] = {
                                            owner = peer,
                                            generation = generation,
                                            pending = peerPending,
                                        }
                                        tieBreakDeadline = now + VoiceCoord.TIEBREAK_DEFER_SEC
                                    end
                                end
                            else
                                VoiceCoord.tieBreakYielded[entry.global] = nil
                            end
                        end
                    end
                end
            end
        end
    end
    if activeDeadline then return activeDeadline, "active" end
    if tieBreakDeadline then return tieBreakDeadline, "tiebreak" end
    return nil, nil
end

-- A successful start owns its clip tail even when the host returns no stop handle.
local function _voiceStart(path, alertKey, priority, rank, now, markWindow)
    local ok, willPlay, handle = pcall(PlaySoundFile, path, (NHA.db and NHA.db.soundChannel) or "Master")
    if not ok or not IsAccessible(willPlay) or willPlay ~= true then return false end
    local validHandle = IsAccessible(handle) and type(handle) == "number"
        and handle > 0 and handle < math.huge
    voice.handle      = validHandle and handle or nil
    voice.stopAttempted = false
    voice.priority    = priority
    voice.rank        = rank
    voice.expectedEnd = now + GetVoiceClipDuration(path)
    voice.perAlertLast[alertKey] = now
    voice.lastStart = now
    voice.generation = (voice.generation or 0) + 1
    voiceDefer.tieBreakYielded = false
    if markWindow then voice.combatStartUsed = true end
    return true
end

local function _voiceTryPlay(path, alertKey, priority, rank)
    local now = GetTime()
    _voiceTick()
    local deadline
    if priority == VOICE_PRIO_CRITICAL then
        deadline = (voice.expectedEnd and voice.expectedEnd > 0)
            and (voice.expectedEnd + VoiceCoord.CRITICAL_GAP_SEC) or 0
    else
        deadline = math_max(voice.expectedEnd,
            voice.lastStart and voice.lastStart + VOICE_START_INTERVAL or 0,
            voice.perAlertLast[alertKey] and voice.perAlertLast[alertKey] + VOICE_COOLDOWN_SECONDS or 0)
    end
    local peerDeadline, peerReason = VoiceCoord.PeerDeferDeadline(
        now, priority or VOICE_PRIO_NORMAL, not voiceDefer.tieBreakYielded)
    if peerReason == "active" and peerDeadline then
        deadline = math_max(deadline, peerDeadline)
    elseif peerReason == "tiebreak" and peerDeadline and now >= deadline then
        voiceDefer.tieBreakYielded = true
        return false, peerDeadline
    end
    if now < deadline then return false, deadline end
    return _voiceStart(path, alertKey, priority, rank, now, false)
end

-- Specs may opt one alert into a longer-lived playback gate. A nil result preserves the
-- normal core behavior; an explicit false suppresses both stacked requests and Single
-- Alert Mode handoffs. Errors fail closed so a broken gate cannot create an audio loop.
local function _moduleAllowsAlertSound(alertKey)
    local mod = NHA.activeModule
    if not mod or not mod.CanPlayAlertSound then return true end
    local ok, allowed = SafeCall(
        "CanPlayAlertSound:" .. tostring(alertKey), mod.CanPlayAlertSound, mod, alertKey)
    if not ok then return false end
    return allowed ~= false
end

local function _moduleAlertSoundPlayed(alertKey)
    local mod = NHA.activeModule
    if not mod or not mod.OnAlertSoundPlayed then return end
    SafeCall("OnAlertSoundPlayed:" .. tostring(alertKey), mod.OnAlertSoundPlayed, mod, alertKey)
end

local function _playAlertSoundNow(db, alertKey, rank)
    local enabledKey = alertKey .. "SoundEnabled"
    local nameKey    = alertKey .. "SoundName"
    if not db[enabledKey] then
        if NHADiag then NHADiag:Log("snd", "%s suppressed (sound disabled)", tostring(alertKey)) end
        return false
    end
    if not _moduleAllowsAlertSound(alertKey) then
        if NHADiag then NHADiag:Log("snd", "%s suppressed (audio epoch already announced)", tostring(alertKey)) end
        return false
    end
    local soundName = db[nameKey]
    local path = GetSoundPath(soundName)
    if not path then
        if NHADiag then NHADiag:Log("snd", "%s no path for '%s'", tostring(alertKey), tostring(soundName)) end
        return false
    end
    if NHADiag then NHADiag:Log("snd", "%s plays '%s'", tostring(alertKey), tostring(soundName)) end
    if _voiceIsCueName(soundName) and db.voiceEnabled == false then return false end
    local played, deadline = _voiceTryPlay(path, alertKey, _voicePriorityFor(alertKey), rank)
    if played then _moduleAlertSoundPlayed(alertKey) end
    return played, deadline
end

function NHA:PlayAlertSound(alertKey)
    local db = self.db
    if not db or not db.enabled or not self.activeModule or coreState.dead or coreState.testMode or coreState.exiting then return false end
    -- Record intent while evaluating; only the successful current result may dispatch.
    if voiceDefer.armed then
        voiceDefer.asked[alertKey] = true
        if NHADiag then NHADiag:Log("snd", "%s deferred (single alert mode)", tostring(alertKey)) end
        return
    end
    return _playAlertSoundNow(db, alertKey, nil)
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
            defaultY      = CORE_DEFAULTS.y,
            strata        = "DIALOG",
            fontPath      = ResolveUIFont(),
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
local DrainPendingVoice
local function ResolveDisplayWinner()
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
        if state[key .. "Active"] and db[key .. "Enabled"] then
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
        return heldKey, heldRank
    end
    -- Preview exclusions are explicit local facts, never uncertain gameplay evidence.
    if not coreState.testMode and incumbent and db[incumbent .. "Enabled"] and state[incumbent .. "Evidence"] == nil then
        if not coreState.suspendedUntil then
            coreState.ownerKey = incumbent
            coreState.suspendedUntil = GetTime() + 2
            local deadline, ownerMod = coreState.suspendedUntil, mod
            coreState.ownerWake = C_Timer.NewTimer(2, function()
                if NHA.activeModule ~= ownerMod or coreState.suspendedUntil ~= deadline then return end
                coreState.ownerWake = nil
                coreState.displayKey = ResolveDisplayWinner()
                if DrainPendingVoice then DrainPendingVoice() end
                if NHA._ArmDisplayOnUpdate then NHA._ArmDisplayOnUpdate() end
            end)
        end
        if GetTime() < coreState.suspendedUntil then return nil, nil end
    end
    if coreState.ownerWake then coreState.ownerWake:Cancel(); coreState.ownerWake = nil end
    coreState.ownerKey, coreState.suspendedUntil = bestKey, nil
    return bestKey, bestRank
end

local function CancelVoiceWake()
    if voiceDefer.wake then voiceDefer.wake:Cancel(); voiceDefer.wake = nil end
    voiceDefer.wakeAt = nil
    voiceDefer.generation = (voiceDefer.generation or 0) + 1
end

local function TeardownGameplayAudio()
    CancelVoiceWake()
    voiceDefer.allowed = false
    voiceDefer.tieBreakYielded = false
    wipe(voiceDefer.episodes)
    wipe(voiceDefer.asked)
    wipe(voiceDefer.pullMuted)
    wipe(VoiceCoord.tieBreakYielded)
    _voiceStopCurrent()
end

local _voiceOrderCaches = setmetatable({}, { __mode = "k" })

local function _voiceOrderedAlerts(mod)
    local ordered = _voiceOrderCaches[mod]
    if ordered then return ordered end
    local entries = {}
    for index, alert in ipairs(mod.alerts or {}) do
        entries[#entries + 1] = {
            alert = alert,
            priority = alert.priority or VOICE_PRIO_NORMAL,
            rank = alert.rank or (1000 + index),
            index = index,
        }
    end
    table.sort(entries, function(a, b)
        if a.priority ~= b.priority then return a.priority > b.priority end
        if a.rank ~= b.rank then return a.rank < b.rank end
        return a.index < b.index
    end)
    ordered = {}
    for i, entry in ipairs(entries) do ordered[i] = entry.alert end
    _voiceOrderCaches[mod] = ordered
    return ordered
end

function VoiceCoord.HighestPendingPriority()
    local db, mod = NHA.db, NHA.activeModule
    if not voiceDefer.allowed or not db or not db.enabled or not mod
        or coreState.dead or coreState.testMode or coreState.exiting then
        return 0
    end
    for _, alert in ipairs(_voiceOrderedAlerts(mod)) do
        local key, episode = alert.key, voiceDefer.episodes[alert.key]
        if episode and episode.pending and not episode.announced and episode.actionable
            and mod.state[key .. "Active"] == true and db[key .. "Enabled"]
            and db[key .. "SoundEnabled"]
            and (not db.singleAlertMode or key == coreState.displayKey) then
            local soundName = db[key .. "SoundName"]
            if GetSoundPath(soundName)
                and not (_voiceIsCueName(soundName) and db.voiceEnabled == false)
                and _moduleAllowsAlertSound(key) then
                return alert.priority or VOICE_PRIO_NORMAL
            end
        end
    end
    return 0
end

-- Optional, versioned, read-only voice state contract for 4-addon coordination.
function NHA:GetManagedVoiceStateV1()
    local now = VoiceCoord.PlainNumber(GetTime()) or 0
    _voiceTick()
    local expectedEnd = VoiceCoord.PlainNumber(voice.expectedEnd) or 0
    local lastStart = VoiceCoord.PlainNumber(voice.lastStart)
    local busyUntil = math_max(expectedEnd,
        lastStart and (lastStart + VOICE_START_INTERVAL) or 0)
    local active = busyUntil > now
    local currentPrio = active and (VoiceCoord.PlainNumber(voice.priority) or 0) or 0
    return {
        apiMajor        = 1,
        active          = active,
        busyUntil       = busyUntil,
        generation      = voice.generation or 0,
        priority        = currentPrio,
        pendingPriority = VoiceCoord.HighestPendingPriority(),
        addonKey        = "healer",
    }
end

DrainPendingVoice = function()
    CancelVoiceWake()
    local db, mod = NHA.db, NHA.activeModule
    if not voiceDefer.allowed or not db or not db.enabled or not mod or coreState.dead or coreState.testMode then return end
    local earliest
    for _, alert in ipairs(_voiceOrderedAlerts(mod)) do
        local key, episode = alert.key, voiceDefer.episodes[alert.key]
        if episode and episode.pending and not episode.announced and episode.actionable
            and mod.state[key .. "Active"] == true and db[key .. "Enabled"]
            and (not db.singleAlertMode or key == coreState.displayKey) then
            local played, deadline = _playAlertSoundNow(db, key, db.singleAlertMode and alert.rank or nil)
            if played then episode.announced, episode.pending = true, false
            elseif deadline and (not earliest or deadline < earliest) then earliest = deadline end
        end
    end
    if earliest then
        local generation = voiceDefer.generation
        voiceDefer.wakeAt = earliest
        voiceDefer.wake = C_Timer.NewTimer(math_max(0, earliest - GetTime()), function()
            if generation ~= voiceDefer.generation or NHA.activeModule ~= mod then return end
            DrainPendingVoice()
        end)
    end
end

local function FlushDeferredVoice(winnerKey, winnerRank)
    local db, mod = NHA.db, NHA.activeModule
    if not db or not mod then return end
    local episodes, asked, pullMuted = voiceDefer.episodes, voiceDefer.asked, voiceDefer.pullMuted
    for _, alert in ipairs(mod.alerts) do
        local key = alert.key
        local ready = mod.state[key .. "Evidence"]
        local epoch
        if mod.GetAlertSoundEpoch then
            local ok, value = SafeCall("GetAlertSoundEpoch", mod.GetAlertSoundEpoch, mod, key)
            if ok and IsAccessible(value) and (type(value) == "number" or type(value) == "string") then epoch = value end
        end
        local prior = episodes[key]
        local newEpoch = prior and prior.epoch ~= epoch
        if newEpoch then
            episodes[key] = nil
            pullMuted[key] = nil
        end
        if mod.state[key .. "Active"] then ready = true end
        if not db[key .. "Enabled"] then ready = false end
        if ready == false then
            episodes[key] = nil
            pullMuted[key] = nil
        else
            local episode = episodes[key]
            if ready == true and not episode then
                if pullMuted[key] and not newEpoch then
                    episode = { pending = false, announced = true, pullMuted = true, epoch = epoch }
                    pullMuted[key] = nil
                else
                    episode = { pending = newEpoch or db.singleAlertMode or asked[key] == true, epoch = epoch }
                end
                episodes[key] = episode
            end
            if episode then
                episode.actionable = ready == true
                if pullMuted[key] and ready == true and not newEpoch then
                    episode.pending = false
                    episode.announced = true
                    episode.pullMuted = true
                    pullMuted[key] = nil
                elseif asked[key] and not episode.announced then
                    episode.pending = true
                end
            end
        end
    end
    voiceDefer.lastWinner = winnerKey
    voiceDefer.tieBreakYielded = false
    wipe(asked)
    voiceDefer.allowed = true
    DrainPendingVoice()
end

-- Leaving the mode, combat, or the group must not strand a winner on screen.
local function ClearDisplayWinner()
    if coreState.ownerWake then coreState.ownerWake:Cancel(); coreState.ownerWake = nil end
    CancelVoiceWake()
    voiceDefer.allowed = false
    coreState.singleActive = false
    coreState.displayKey   = nil
    coreState.ownerKey, coreState.suspendedUntil = nil, nil
    voiceDefer.armed       = false
    voiceDefer.lastWinner  = nil
    for key in pairs(voiceDefer.asked) do voiceDefer.asked[key] = nil end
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

    local fp = GetCurrentFontPath()
    local fs = db.fontSize or 25
    local scale = fs / 25

    for i, alert in ipairs(mod.alerts) do
        local col = db.alertColors and db.alertColors[alert.key]
                    or alert.defaultColor
                    or { r=1, g=1, b=1 }

        local row = f.rowPool[i] or {}
        f.rowPool[i] = row
        local tier = alert.priority or VOICE_PRIO_NORMAL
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

    local fp = GetCurrentFontPath()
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
            local tier = row.tier or VOICE_PRIO_NORMAL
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
                activeTiers[VOICE_PRIO_NORMAL] = true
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

-- =============================================================
-- Evaluate
-- =============================================================
local function HideUnprovenAlerts()
    CancelVoiceWake()
    voiceDefer.allowed = false
    local mod = NHA.activeModule
    if mod and mod.state then
        for _, alert in ipairs(mod.alerts) do
            mod.state[alert.key .. "Active"] = false
            mod.state[alert.key .. "Evidence"] = nil
        end
    end
    if coreState.singleActive then coreState.displayKey = ResolveDisplayWinner() end
    voiceDefer.armed = false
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
        TeardownGameplayAudio()
        ClearDisplayWinner()
        if mod then
            NHA.CancelModuleWork(mod)
            if mod.ClearAllState then mod:ClearAllState() end
        end
        return
    end

    if not mod then ClearDisplayWinner(); return end

    local deadOK, dead = pcall(UnitIsDeadOrGhost, "player")
    if coreState.dead or not deadOK or not IsAccessible(dead) or dead ~= false then
        TeardownGameplayAudio()
        ClearDisplayWinner()
        for _, alert in ipairs(mod.alerts) do mod.state[alert.key .. "Active"] = false end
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
            mod.state[alert.key .. "Active"] = db[alert.key .. "Enabled"] and not alert.noTest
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
        TeardownGameplayAudio()
        ClearDisplayWinner()
        if mod.ClearAllState then mod:ClearAllState() end
        return
    end
    local inCombat = SafeInCombat()
    local suppressed = ReadVehicleOverrideOrPetBattle()
    if suppressed == false and inCombat ~= true then
        suppressed = ReadOOCMountOrTaxi()
    end
    if suppressed ~= false then
        TeardownGameplayAudio()
        ClearDisplayWinner()
        if mod.alerts and mod.state then
            for _, alert in ipairs(mod.alerts) do
                mod.state[alert.key .. "Active"] = false
                mod.state[alert.key .. "WasActive"] = false
                mod.state[alert.key .. "Evidence"] = nil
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
                mod.state[alert.key .. "Active"] = false
            end
        end
        return
    end

    local single = db.singleAlertMode and true or false
    voiceDefer.armed = true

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
    voiceDefer.armed = false

    if single then
        local winnerKey, winnerRank = ResolveDisplayWinner()
        coreState.singleActive = true
        coreState.displayKey   = winnerKey
        FlushDeferredVoice(winnerKey, winnerRank)
    else
        coreState.singleActive = false
        coreState.displayKey, coreState.ownerKey, coreState.suspendedUntil = nil, nil, nil
        FlushDeferredVoice(nil, nil)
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
    SPELL_DATA_LOAD_RESULT = true,
}

-- Replacing a key cancels its previous one-shot. Deactivation cancels all keys.
-- `keep` names keys that survive, for work that is not gameplay state.
function NHA.CancelModuleWork(mod, keep)
    local work = mod._deferredWork
    if not (keep and work) then
        mod._deferredWork = nil
        return
    end
    for key in pairs(work) do
        if not keep[key] then work[key] = nil end
    end
end

function NHA.DeferForModule(mod, key, delay, callback)
    mod._deferredWork = mod._deferredWork or {}
    local work, token = mod._deferredWork, {}
    local revision = NHA.CooldownTracker.revision or 0
    work[key] = token
    C_Timer.After(delay or 0, function()
        if NHA.activeModule ~= mod or mod._deferredWork ~= work or work[key] ~= token then return end
        work[key] = nil
        local CT = NHA.CooldownTracker
        local prior = CT.deferredRevision
        CT.deferredRevision = revision
        SafeCall("Deferred:" .. tostring(key), callback)
        CT.deferredRevision = prior
    end)
end

local function DeactivateCurrentModule()
    TeardownGameplayAudio()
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
        MergeDefaults(NHA.db, mod.defaults)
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
-- Init: Database
-- =============================================================
local function PlainOrEmpty(v)
    if type(v) ~= "string" then return nil end
    local isSecret = _G.issecretvalue
    if type(isSecret) == "function" then
        local ok, secret = pcall(isSecret, v)
        if not ok or secret then return nil end
    end
    return v
end

local function Plain(v)
    v = PlainOrEmpty(v)
    if v == nil or v == "" then return nil end
    return v
end

local function SafeKeyCall(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b = pcall(fn, ...)
    if not ok then return nil end
    return a, b
end

local function RegionalNames()
    local fn = _G.RegionalUniqueNamesEnabled
    if type(fn) ~= "function" then return false end
    local ok, enabled = pcall(fn)
    if not ok then return nil end
    local isSecret = _G.issecretvalue
    if type(isSecret) == "function" then
        local okSecret, secret = pcall(isSecret, enabled)
        if not okSecret or secret then return nil end
    end
    if type(enabled) ~= "boolean" then return nil end
    return enabled
end

local function EscapeLuaPattern(text)
    return (text:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1"))
end

-- Returns key, first, surname, mode. "session" means the identity is unresolved: the key
-- binds this session only and is never persisted, so it cannot diverge onto a legacy key.
-- An unreadable regional flag still tries the two-name form; only false means legacy.
local function ResolveCharKey()
    if RegionalNames() ~= false then
        local uFirst, uSurname = SafeKeyCall(_G.UnitNameUnmodified, "player")
        local first, surname = Plain(uFirst), Plain(uSurname)
        if first and surname then
            return first .. " " .. surname, first, surname, "regional"
        end
        local nFirst, nSurname = SafeKeyCall(UnitName, "player")
        local fbFirst, fbSurname = Plain(nFirst), Plain(nSurname)
        if fbFirst and fbSurname then
            return fbFirst .. " " .. fbSurname, fbFirst, fbSurname, "regional"
        end
        -- Never compose first name from one API call with surname from another.
        local fallbackFirst = first or fbFirst
        local realm = PlainOrEmpty((SafeKeyCall(GetRealmName))) or ""
        return (fallbackFirst or "?") .. " - " .. realm, fallbackFirst, nil, "session"
    end
    local name = Plain((SafeKeyCall(_G.UnitNameUnmodified, "player")))
        or Plain((SafeKeyCall(UnitName, "player")))
        or "?"
    local realm = PlainOrEmpty((SafeKeyCall(GetRealmName))) or "Realm"
    return name .. " - " .. realm, name, nil, "legacy"
end

-- A legacy "First - <realm>" key may have been shared by every same-first-name character.
-- The first two-name character to migrate claims it and the key is removed, so no second
-- character inherits the same mapping.
local function MigrateRegionalProfileKey(sv, newKey, first)
    if type(sv) ~= "table" or type(sv.profileKeys) ~= "table" then return end
    if sv.profileKeys[newKey] ~= nil then return end
    local hasProfiles = type(sv.profiles) == "table"
    local function ValidMigratedName(name)
        if not ValidProfileName(name) then return false end
        if hasProfiles then return type(sv.profiles[name]) == "table" end
        return true
    end
    local blankKey = first .. " - "
    local blankProfile = sv.profileKeys[blankKey]
    if ValidMigratedName(blankProfile) then
        sv.profileKeys[newKey] = blankProfile
        sv.profileKeys[blankKey] = nil
        return
    end
    local pattern = "^" .. EscapeLuaPattern(first) .. " %- .+"
    local matchKey, matchProfile
    local matchCount = 0
    for key, profileName in pairs(sv.profileKeys) do
        if type(key) == "string" and key:match(pattern) and ValidMigratedName(profileName) then
            matchCount = matchCount + 1
            matchKey, matchProfile = key, profileName
            if matchCount > 1 then return end
        end
    end
    if matchCount == 1 then
        sv.profileKeys[newKey] = matchProfile
        sv.profileKeys[matchKey] = nil
    end
end

-- Reads fall through to the saved mappings; writes stay in memory for this session only.
local function SessionProfileStore(sv)
    local keys = setmetatable({}, { __index = sv.profileKeys })
    return setmetatable({ profileKeys = keys }, { __index = sv, __newindex = sv })
end

function NHA:InitDatabase()
    local sv = type(NemHealerAlertsSV) == "table" and NemHealerAlertsSV or {}
    NemHealerAlertsSV = sv

    -- Preserve flat pre-profile saves by folding them into Default once.
    if not sv.profiles then
        if next(sv) ~= nil then
            local old = {}
            for k, v in pairs(sv) do old[k] = v; sv[k] = nil end
            sv.profiles = { Default = old }
        else
            sv.profiles = {}
        end
    end

    local charKey, firstName, surname, keyMode = ResolveCharKey()
    self.charKeyMode = keyMode
    if keyMode == "regional" and firstName and surname then
        MigrateRegionalProfileKey(sv, charKey, firstName)
    end
    local priorMapping = type(sv.profileKeys) == "table" and sv.profileKeys[charKey] or nil
    sv = NHA.RepairSavedVariables(sv, charKey, "Default")
    if keyMode == "session" and sv.profileKeys[charKey] ~= priorMapping then
        -- Repair synthesizes a mapping for its key; an unresolved identity must not keep one.
        sv.profileKeys[charKey] = nil
    end
    NemHealerAlertsSV = sv
    local UI = ns.UI
    local db
    if UI and UI.MakeProfileDB then
        UI.RestoreGothamFont(sv)
        local store = keyMode == "session" and SessionProfileStore(sv) or sv
        self.profiles = UI.MakeProfileDB(store, charKey, "Default")
        db = self.profiles:ActiveTable()
    else
        sv.profiles.Default = sv.profiles.Default or {}
        db = sv.profiles.Default
    end

    -- A malformed imported profile would otherwise error out of every login from here on.
    db.ver = tonumber(db.ver) or 0
    if type(db.alertColors) ~= "table" then db.alertColors = nil end

    if db.ver < 5 then
        local DISC_KEYS = {
            "atonEnabled", "atonSoundEnabled", "atonSoundName", "atonTimerShown",
            "vsEnabled",   "vsSoundEnabled",   "vsSoundName",   "vsGlowEnabled",
        }
        for _, k in ipairs(DISC_KEYS) do
            db[k] = nil
        end
        if db.alertColors then
            db.alertColors.aton = nil
            db.alertColors.vs   = nil
        end
        db.ver = 5
    end

    if (db.ver or 0) < 6 then
        db.glowEnabled        = nil
        db.empRegrowthEnabled = nil
        if db.alertColors then
            db.alertColors.sm = nil
        end
        db.ver = 6
    end

    if (db.ver or 0) < 7 then
        db.scale = nil
        db.ver = 7
    end

    if (db.ver or 0) < 8 then
        db.lbSoundName        = nil
        db.sotfSoundName      = nil
        db.wgSoundName        = nil
        db.abundanceSoundName = nil
        db.rmSoundName        = nil
        db.envSoundName       = nil
        db.vsSoundName        = nil
        db.atonSoundName      = nil
        db.pwsSoundName       = nil
        db.ver = 8
    end

    if (db.ver or 0) < 9 then
        db.lbTimerShown   = nil
        db.sotfTimerShown = nil
        db.ver = 9
    end

    if (db.ver or 0) < 10 then
        db.rtSoundName  = nil
        db.hstSoundName = nil
        db.ulSoundName  = nil
        db.ulbSoundName = nil
        db.ver = 10
    end

    if (db.ver or 0) < 11 then
        if db.rmcapSoundName == "Monk: Renewing Mist Capped" then
            db.rmcapSoundName = nil
        end
        db.rmEnabled          = nil
        db.rmSoundEnabled     = nil
        db.rmSoundName        = nil
        db.rmThresholdDungeon = nil
        db.rmThresholdRaid    = nil
        if db.alertColors then
            db.alertColors.rm = nil
        end
        db.ver = 11
    end

    -- Preservation Evoker visual pass: only a saved color still sitting on its old
    -- module default is cleared, so MergeDefaults refills it with the new one and a
    -- color the user actually picked survives untouched.
    if (db.ver or 0) < 12 then
        local RECOLORED = {
            essence  = { r = 0.373, g = 0.796, b = 1.000 },
            ve       = { r = 0.400, g = 0.898, b = 0.400 },
            merithra = { r = 1.000, g = 0.596, b = 0.859 },
            ta       = { r = 0.671, g = 0.616, b = 1.000 },
        }
        if db.alertColors then
            for key, old in pairs(RECOLORED) do
                local saved = db.alertColors[key]
                if type(saved) == "table"
                   and saved.r == old.r and saved.g == old.g and saved.b == old.b then
                    db.alertColors[key] = nil
                end
            end
        end
        db.ver = 12
    end

    -- The Mistweaver Enveloping Mist alert is gone: on 12.1 it read a party member's aura, which
    -- combat closes. Its saved keys are cleared so a stale enable flag cannot outlive the alert.
    if (db.ver or 0) < 13 then
        db.envEnabled      = nil
        db.envSoundEnabled = nil
        db.envSoundName    = nil
        db.envAlertText    = nil
        if db.alertColors then
            db.alertColors.env = nil
        end
        db.ver = 13
    end

    -- Raid-frame glow is gone. It depended on reading other players' auras, which combat
    -- closes on 12.1, so it was unreliable by construction. Its saved key is cleared.
    if (db.ver or 0) < 14 then
        db.cufGlowEnabled = nil
        db.ver = 14
    end

    NHA.MigrateRemovedFont(db)
    MergeDefaults(db, CORE_DEFAULTS)
    self.db = db

    local loc = db.localeOverride
    if not loc or loc == "auto" then loc = GetLocale() end
    L:ApplyLocale(loc)
end

-- =============================================================
-- Test Mode
-- =============================================================
function NHA:ToggleTest()
    -- Only starting needs a supported spec; stopping must always work or the ticker strands.
    if not coreState.testMode and not IsFullyImplemented() then return end
    if not coreState.testMode then
        -- A fresh user preview must not queue synthetic advice across death or
        -- uncertain life. This admission read never clears the authoritative latch.
        local ok, dead = pcall(UnitIsDeadOrGhost, "player")
        if coreState.dead or not ok or not IsAccessible(dead) or dead ~= false then return end
    end
    if not coreState.testMode and SafeInCombatLockdown() then
        Msg(L["Test mode is unavailable during combat."])
        return
    end
    TeardownGameplayAudio()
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
-- Options Panel (built on NemFramework / ns.UI)
-- =============================================================
function NHA:RestoreDefaults()
    TeardownGameplayAudio()
    ClearDisplayWinner()
    local db  = self.db
    local mod = self.activeModule
    db.localeOverride = IsKnownLocale(db.localeOverride) and db.localeOverride or "auto"
    db.fontSize, db.fontName, db.fontOutline =
        CORE_DEFAULTS.fontSize, CORE_DEFAULTS.fontName, CORE_DEFAULTS.fontOutline
    db.flash, db.flashStyle = CORE_DEFAULTS.flash, CORE_DEFAULTS.flashStyle
    db.enabled, db.combatOnly = CORE_DEFAULTS.enabled, CORE_DEFAULTS.combatOnly
    db.voiceEnabled, db.soundChannel = CORE_DEFAULTS.voiceEnabled, CORE_DEFAULTS.soundChannel
    db.muteReadyOnPull = CORE_DEFAULTS.muteReadyOnPull
    db.singleAlertMode = CORE_DEFAULTS.singleAlertMode
    -- localeOverride is deliberately kept: switching it needs a UI reload to redraw strings.
    db.x, db.y = CORE_DEFAULTS.x, CORE_DEFAULTS.y
    db.point, db.relativePoint, db.relativeTo =
        CORE_DEFAULTS.point, CORE_DEFAULTS.relativePoint, CORE_DEFAULTS.relativeTo
    if mod then
        if mod.defaults then
            for k in pairs(mod.defaults) do
                if k ~= "alertColors" then db[k] = nil end
            end
            MergeDefaults(db, mod.defaults)
        end
        if mod.alerts then
            db.alertColors  = db.alertColors  or {}
            db.alertOffsets = db.alertOffsets or {}
            local defColors = mod.defaults and mod.defaults.alertColors
            for _, alert in ipairs(mod.alerts) do
                db[alert.key .. "AlertText"] = nil
                db.alertOffsets[alert.key]   = nil
                local calibrated = (defColors and defColors[alert.key]) or alert.defaultColor or { r = 1, g = 1, b = 1 }
                db.alertColors[alert.key] = CopyTable(calibrated)
            end
        end
    end
    ApplyFlashStyle()
    ApplyDisplaySettings()
    ScheduleEvaluate()
end

function NHA:BuildOptionsPanel()
    local db = self.db
    local UI = ns.UI
    if not UI then return end

    local PAL = UI.PALETTE
    local panel = UI:CreatePanel({
        floating        = true,
        width           = 880,
        height          = 600,
        frameName       = ADDON_NAME .. "OptionsPanel",
        name            = "Nem: Healer Alerts",
        title           = "Nem: Healer Alerts",
        version         = NHA_VERSION,
        slashHint       = "/nha",
        logo            = NHA_MEDIA .. "logo",
        emblemFrame     = NHA_MEDIA .. "emblem-frame",
        emblemMark      = NHA_MEDIA .. "emblem-mark",
        description     = L["Healer alerts for procs, cooldowns, and missing buffs. Type /nha to open this panel."],
        stubDescription = L["Opens in a movable dark-slate window so Blizzard's Settings menu never covers your combat HUD while positioning or testing alerts."],
        openButtonText  = L["Open Configuration"],
        slashCommands   = {
            { "/nha",        L["Open options"] },
            { "/nha test",   L["Toggle test mode"] },
            { "/nha toggle", L["Toggle on/off"] },
            { "/nha reset",  L["Reset all settings"] },
        },
        theme           = GetClassTheme,
        uiFont          = ResolveUIFont,
    })
    NHA.uiPanel      = panel
    NHA.optionsPanel = panel.root
    panel:Register()
    NHA.optionsCategoryID = panel.categoryID

    local previewAlertKey = nil
    local function PlayPreviewCue(focusedKey)
        local mod = NHA.activeModule
        local k = focusedKey or previewAlertKey
        if not k and mod and mod.alerts then
            for _, alert in ipairs(mod.alerts) do
                if db[alert.key .. "Enabled"] ~= false then k = alert.key; break end
            end
            if not k and mod.alerts[1] then k = mod.alerts[1].key end
        end
        if not k then return end
        local soundName = db[k .. "SoundName"]
        if not soundName then return end
        local p = GetSoundPath(soundName)
        if p then PlaySoundFile(p, db.soundChannel or "Master") end
    end

    -- ============================================================
    -- Collapsible Live HUD Preview (Tactical Calibration Stage)
    -- ============================================================
    local preview = panel:CreateHudPreview({
        height               = 96,
        collapseText         = L["Collapse"],
        expandText           = L["Expand"],
        steadyText           = L["Steady Inspect"],
        resumeText           = L["Resume Pulse"],
        focusLabel           = L["Default Stack"],
        cueText              = L["Play Cue"],
        onPlayCue            = PlayPreviewCue,
        defaultCollapsedTabs = { [3] = true, [4] = true },
    })
    local previewTimers = {}
    if preview and preview.animFrame then
        for i = 1, 3 do
            local tfs = preview.animFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
            tfs:SetJustifyH("CENTER")
            tfs:SetShadowOffset(1, -1)
            tfs:SetTextColor(1.0, 0.820, 0.0, 1)
            tfs:Hide()
            previewTimers[i] = tfs
        end
        preview.timerLines = previewTimers
    end

    local OUTLINE_OPTS = {
        { text = L["None"],          value = "" },
        { text = L["Outline"],       value = "OUTLINE" },
        { text = L["Thick Outline"], value = "THICKOUTLINE" },
    }
    local function OutlineDisplayText()
        local v = db.fontOutline or "OUTLINE"
        for _, o in ipairs(OUTLINE_OPTS) do if o.value == v then return o.text end end
        return L["Outline"]
    end

    local FLASH_OPTS = {
        { text = L["Intense Pulse"], value = "pulse" },
        { text = L["Subtle Fade"],   value = "fade" },
        { text = L["Static"],        value = "static" },
    }
    local function CurrentFlashValue()
        return (not db.flash) and "static" or (db.flashStyle or "pulse")
    end
    local function FlashDisplayText()
        local v = CurrentFlashValue()
        for _, o in ipairs(FLASH_OPTS) do if o.value == v then return o.text end end
        return L["Intense Pulse"]
    end

    local function UpdatePreview()
        if not preview then return end
        local mod = NHA.activeModule
        local previewLines = {}
        local focusLabel = L["Default Stack"]
        if mod and mod.alerts then
            if previewAlertKey then
                for _, alert in ipairs(mod.alerts) do
                    if alert.key == previewAlertKey then
                        local savedText = db[alert.key .. "AlertText"]
                        local col = (db.alertColors and db.alertColors[alert.key])
                            or alert.defaultColor or { r = 1, g = 1, b = 1 }
                        focusLabel = L["Focus"] .. ": " .. GetAlertString(alert, "label")
                        previewLines[1] = {
                            key      = alert.key,
                            text     = (savedText and savedText ~= "") and savedText or GetAlertString(alert, "text"),
                            color    = col,
                            priority = alert.priority or VOICE_PRIO_NORMAL,
                            hasTimer = alert.hasTimer and true or false,
                            cycleSec = alert.timerCycleSec or 5.0,
                        }
                        break
                    end
                end
            end
            if #previewLines == 0 then
                local limit = db.singleAlertMode and 1 or 3
                for _, alert in ipairs(mod.alerts) do
                    if db[alert.key .. "Enabled"] ~= false then
                        local savedText = db[alert.key .. "AlertText"]
                        local col = (db.alertColors and db.alertColors[alert.key])
                            or alert.defaultColor or { r = 1, g = 1, b = 1 }
                        previewLines[#previewLines + 1] = {
                            key      = alert.key,
                            text     = (savedText and savedText ~= "") and savedText or GetAlertString(alert, "text"),
                            color    = col,
                            priority = alert.priority or VOICE_PRIO_NORMAL,
                            hasTimer = alert.hasTimer and true or false,
                            cycleSec = alert.timerCycleSec or 5.0,
                        }
                        if #previewLines >= limit then break end
                    end
                end
            end
        end
        local fp = GetCurrentFontPath()
        local fontSize = db.fontSize or 25
        local fontFlags = db.fontOutline or "OUTLINE"
        local yVal = db.y or CORE_DEFAULTS.y
        preview:Update({
            fontPath   = fp,
            fontSize   = fontSize,
            fontFlags  = fontFlags,
            flash      = db.flash and true or false,
            flashStyle = db.flashStyle or "pulse",
            unlocked   = coreState.unlocked and true or false,
            focusLabel = focusLabel,
            focusedRow = previewAlertKey or (previewLines[1] and previewLines[1].key),
            summary    = string_format("%s · %s · %dpx · %s · %s",
                L["Live HUD"], db.fontName or DEFAULT_FONT_NAME,
                fontSize, OutlineDisplayText(), FlashDisplayText()),
            anchorText = string_format("%s (%d, %s%d)",
                db.point or "CENTER", db.x or 0, yVal >= 0 and "+" or "", yVal),
            lines      = previewLines,
        })

        local count = math_min(3, #previewLines)
        local previewSize = math_max(11, math_min(24, fontSize))
        if count >= 3 then previewSize = math_min(previewSize, 16)
        elseif count == 2 then previewSize = math_min(previewSize, 20) end
        local timerSize = math_max(8, math_floor(previewSize * 0.62))
        for i = 1, 3 do
            local tfs = previewTimers[i]
            if tfs then
                local item = previewLines[i]
                if item and i <= count and item.hasTimer and db[item.key .. "TimerShown"] ~= false then
                    if fp then ApplyHudFont(tfs, fp, timerSize, fontFlags) end
                    tfs:SetTextColor(1.0, 0.820, 0.0, 1)
                    tfs:SetText(string_format("%.1fs", item.cycleSec * 0.6))
                    tfs:ClearAllPoints()
                    tfs:SetPoint("TOP", preview.lines[i], "BOTTOM", 0, -1)
                    tfs:Show()
                else
                    tfs:Hide()
                end
            end
        end
    end
    NHA.RefreshPreview = UpdatePreview

    -- ============================================================
    -- Sidebar Navigation (4 tabs) + Pinned Quick Toggles
    -- ============================================================
    local _, alertsT = panel:AddTab(L["Alerts"])
    local _, dispT   = panel:AddTab(L["Display"])
    local _, audT    = panel:AddTab(L["Audio"])
    local _, proT    = panel:AddTab(L["Profiles"])

    local function SetAddonEnabled(v)
        db.enabled = v and true or false
        if not db.enabled then
            local mod = NHA.activeModule
            if mod and mod.ClearAllState then mod:ClearAllState() end
            if NHA.display then NHA.display:SetAlpha(1) end
            if coreState.testMode then NHA:ToggleTest() end
        end
        ScheduleEvaluate()
        UpdatePreview()
    end

    local syncSingleToggles
    local refreshActiveOffsetBoxes

    local swQuickEnable = panel:AddQuickToggle({
        label = L["Enable Addon"],
        get   = function() return db.enabled end,
        set   = SetAddonEnabled,
    })
    local swQuickCombat = panel:AddQuickToggle({
        label = L["Combat Only"],
        get   = function() return db.combatOnly end,
        set   = function(v)
            db.combatOnly = v and true or false
            if NHA.ScheduleEvaluate then NHA.ScheduleEvaluate() end
        end,
    })
    local swQuickSingle = panel:AddQuickToggle({
        label = L["Single Alert Mode"],
        get   = function() return db.singleAlertMode end,
        set   = function(v)
            db.singleAlertMode = v and true or false
            if syncSingleToggles then syncSingleToggles() end
            if refreshActiveOffsetBoxes then refreshActiveOffsetBoxes() end
            ApplyDisplaySettings()
            if coreState.testMode then Evaluate()
            elseif NHA.ScheduleEvaluate then NHA.ScheduleEvaluate() end
            UpdatePreview()
        end,
    })
    syncSingleToggles = function()
        if swQuickSingle then swQuickSingle:Refresh() end
    end

    -- ============================================================
    -- Display Tab (Tab 2 — Bounded 560px Sparse Form)
    -- ============================================================
    local dispContent = dispT.content
    local typoCard = panel:Card(dispContent, {
        title    = L["HUD Typography"],
        subtitle = L["Gotham Narrow Ultra default"],
        maxWidth = 560,
    })
    typoCard:SetPoint("TOPLEFT", dispContent, "TOPLEFT", 0, 0)

    local tb = typoCard.body
    local function WhiteRowLabel(parent, text, y)
        local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        fs:SetPoint("TOPLEFT", parent, "TOPLEFT", 2, y)
        fs:SetText(text)
        fs:SetTextColor(1, 1, 1, 1)
        panel:Reface(fs, 12, "")
        return fs
    end

    -- R3-7: unified 264px column width giving 3-segment controls >= 10px side padding while aligning one crisp right edge
    local CTRL_X = 152
    local CTRL_W = 264

    -- Alert Font (Flat scrollable LSM preview dropdown)
    WhiteRowLabel(tb, L["Alert Font"], -6)
    local function GetFontItems()
        RefreshFontNames()
        local items = {}
        for _, name in ipairs(FONT_NAMES) do
            local path = BUNDLED_FONTS[name]
            if not path and LSM then
                local p = LSM:Fetch("font", name)
                if type(p) == "string" then path = p:gsub("/", "\\") end
            end
            items[#items + 1] = { text = name, value = name, font = path }
        end
        return items
    end
    local fontDD = panel:FlatDropdown(tb, {
        name      = "NemHealerAlertsFontDrop",
        width     = CTRL_W,
        height    = 24,
        menuWidth = CTRL_W,
        itemsFn   = GetFontItems,
        get       = function() return db.fontName or DEFAULT_FONT_NAME end,
        set       = function(n)
            db.fontName = n
            ApplyDisplaySettings()
            UpdatePreview()
        end,
    })
    fontDD:SetPoint("TOPLEFT", tb, "TOPLEFT", CTRL_X, -2)
    NHA.fontDropdown = fontDD

    -- Font Size (FillSlider)
    WhiteRowLabel(tb, L["Font Size"], -38)
    local fsSlider = panel:FillSlider(tb, {
        min   = 1, max = 100, step = 1, width = CTRL_W,
        get   = function() return db.fontSize or 25 end,
        set   = function(v) db.fontSize = v; ApplyDisplaySettings(); UpdatePreview() end,
    })
    fsSlider:SetPoint("TOPLEFT", tb, "TOPLEFT", CTRL_X, -34)

    -- Font Outline (SegmentedControl aligned cleanly to CTRL_W)
    WhiteRowLabel(tb, L["Font Outline"], -70)
    local segOutline = panel:SegmentedControl(tb, {
        width = CTRL_W, height = 24,
        items = OUTLINE_OPTS,
        get   = function() return db.fontOutline or "OUTLINE" end,
        set   = function(v) db.fontOutline = v; ApplyDisplaySettings(); UpdatePreview() end,
    })
    segOutline:SetPoint("TOPLEFT", tb, "TOPLEFT", CTRL_X, -66)

    -- Flash Style (SegmentedControl aligned cleanly to CTRL_W)
    WhiteRowLabel(tb, L["Flash Style"], -102)
    local segFlash = panel:SegmentedControl(tb, {
        width = CTRL_W, height = 24,
        items = FLASH_OPTS,
        get   = CurrentFlashValue,
        set   = function(v)
            if v == "static" then
                db.flash = false
                local f = NHA.display
                if f then
                    if f.flashGroup and f.flashGroup:IsPlaying() then f.flashGroup:Stop() end
                    ResetBreathCache(f)
                    f:SetAlpha(1)
                end
            else
                db.flash = true
                db.flashStyle = v
                ApplyFlashStyle()
            end
            UpdatePreview()
        end,
    })
    segFlash:SetPoint("TOPLEFT", tb, "TOPLEFT", CTRL_X, -98)
    local typoH = typoCard:FitHeight(124)

    -- Localization card (Single Alert Mode lives strictly in sidebar)
    local behCard = panel:Card(dispContent, {
        title    = L["Localization"],
        maxWidth = 560,
    })
    behCard:SetPoint("TOPLEFT", typoCard, "BOTTOMLEFT", 0, -10)

    local bb = behCard.body
    WhiteRowLabel(bb, L["Language"], -6)
    local function LangDisplayText()
        local ov = db.localeOverride
        if not ov or ov == "auto" then return L["Auto (client default)"] end
        return L:GetDisplayName(ov)
    end
    local langDD = panel:FlatDropdown(bb, {
        name    = "NemHealerAlertsLangDrop",
        width   = CTRL_W,
        height  = 24,
        getText = LangDisplayText,
        get     = function() return db.localeOverride or "auto" end,
        itemsFn = function()
            local items = {
                { text = L["Auto (client default)"], value = "auto" },
            }
            for _, info in ipairs(L:GetAvailableLocales()) do
                items[#items + 1] = { text = info.Name, value = info.Key }
            end
            return items
        end,
        set     = function(key)
            db.localeOverride = key
            ReloadUI()
        end,
    })
    langDD:SetPoint("TOPLEFT", bb, "TOPLEFT", CTRL_X, -2)
    local behH = behCard:FitHeight(28)
    dispT.scroll:SetContentHeight(typoH + behH + 20)

    -- ============================================================
    -- Audio Tab (Tab 3 — Bounded 560px Sparse Form)
    -- ============================================================
    local audContent = audT.content
    local audCard = panel:Card(audContent, {
        title    = L["Global Audio Settings"],
        maxWidth = 560,
    })
    audCard:SetPoint("TOPLEFT", audContent, "TOPLEFT", 0, 0)

    local ab = audCard.body
    local voiceLbl = WhiteRowLabel(ab, L["Enable Voice Alerts"], -5)
    local swVoice = panel:ToggleSwitch(ab, {
        get = function() return db.voiceEnabled end,
        set = function(v) db.voiceEnabled = v and true or false end,
    })
    swVoice:SetPoint("TOPRIGHT", ab, "TOPRIGHT", -8, -5)
    voiceLbl:SetPoint("RIGHT", swVoice, "LEFT", -12, 0)
    voiceLbl:SetJustifyH("LEFT")

    local pullMuteLbl = WhiteRowLabel(ab, L["Mute Already-Ready Spells on Pull"], -37)
    local swPullMute = panel:ToggleSwitch(ab, {
        get = function() return db.muteReadyOnPull ~= false end,
        set = function(v) db.muteReadyOnPull = v and true or false end,
    })
    swPullMute:SetPoint("TOPRIGHT", ab, "TOPRIGHT", -8, -37)
    pullMuteLbl:SetPoint("RIGHT", swPullMute, "LEFT", -12, 0)
    pullMuteLbl:SetJustifyH("LEFT")
    NHA.swVoice = swVoice
    NHA.swPullMute = swPullMute

    local CHANNELS = {
        { text = L["Master"],   value = "Master" },
        { text = L["Music"],    value = "Music" },
        { text = L["Effects"],  value = "SFX" },
        { text = L["Ambience"], value = "Ambience" },
        { text = L["Dialog"],   value = "Dialog" },
    }
    WhiteRowLabel(ab, L["Output Channel"], -69)
    local chanDD = panel:FlatDropdown(ab, {
        width  = 220,
        height = 24,
        items  = CHANNELS,
        get    = function() return db.soundChannel or "Master" end,
        set    = function(v) db.soundChannel = v end,
    })
    chanDD:SetPoint("TOPLEFT", ab, "TOPLEFT", CTRL_X, -65)
    local audH = audCard:FitHeight(92)

    -- M9 / P1: Stretch 4-column priority legend strips evenly across full card width with 16px left/right margins
    local prioCard = panel:Card(audContent, {
        title    = L["Voice Queue Priority Reference"],
        subtitle = L["Higher plays first · CRITICAL fast-path (+0.15s) · 2s/4s pacing"],
    })
    prioCard:SetPoint("TOPLEFT", audCard, "BOTTOMLEFT", 0, -10)
    prioCard:SetPoint("TOPRIGHT", audCard, "BOTTOMRIGHT", 0, -10)

    local pb = prioCard.body
    local TIERS = {
        { name = "CRITICAL (4)", desc = L["Fast-path (+0.15s)"], bar = { 0.94, 0.35, 0.35 }, title = { 1.0,  0.54, 0.54 } },
        { name = "HIGH (3)",     desc = L["Urgent / cooldowns"], bar = { 0.96, 0.68, 0.28 }, title = { 1.0,  0.76, 0.42 } },
        { name = "NORMAL (2)",   desc = L["Standard alerts"],    bar = { 0.72, 0.78, 0.88 }, title = { 0.88, 0.91, 0.96 } },
        { name = "LOW (1)",      desc = L["Maintenance"],        bar = { 0.44, 0.50, 0.60 }, title = { 0.58, 0.64, 0.72 } },
    }
    local tierCols = {}
    for i, tier in ipairs(TIERS) do
        tierCols[i] = panel:PriorityLegendStrip(pb, {
            name   = tier.name,
            desc   = tier.desc,
            bar    = tier.bar,
            title  = tier.title,
            height = 38,
        })
    end
    local function LayoutPriorityLegend()
        local pw = audContent and audContent.GetWidth and audContent:GetWidth() or 0
        local cw = prioCard and prioCard.GetWidth and prioCard:GetWidth() or 0
        local cardW = (cw and cw > 120) and cw or pw
        if pw and pw > 120 and math.abs(cw - pw) > 1 then
            cardW = pw
        end
        if not cardW or cardW < 120 then cardW = 560 end
        local innerW = math_max(120, cardW - 32) -- 16px left + 16px right card margins
        local padX = 4 -- card.body is inset 12px from card; +4px yields 16px card margins
        local gap = 8
        local tileW = math_floor((innerW - 3 * gap) / 4)
        for i, col in ipairs(tierCols) do
            local w = (i == 4) and (innerW - (tileW + gap) * 3) or tileW
            col:SetWidth(w)
            col:ClearAllPoints()
            col:SetPoint("TOPLEFT", pb, "TOPLEFT", padX + (i - 1) * (tileW + gap), 0)
        end
    end
    LayoutPriorityLegend()
    prioCard:HookScript("OnSizeChanged", LayoutPriorityLegend)
    prioCard:HookScript("OnShow", LayoutPriorityLegend)
    pb:SetScript("OnSizeChanged", LayoutPriorityLegend)
    if audContent.HookScript then
        audContent:HookScript("OnSizeChanged", LayoutPriorityLegend)
    end
    prioCard.tierCols = tierCols
    prioCard.LayoutPriorityLegend = LayoutPriorityLegend
    NHA.prioCard = prioCard
    local prioH = prioCard:FitHeight(38)
    audT.scroll:SetContentHeight(audH + prioH + 20)

    -- ============================================================
    -- Profiles Tab (Tab 4)
    -- ============================================================
    panel:BuildProfilesTab(proT, {
        mgr    = NHA.profiles,
        reload = ReloadUI,
        wrap   = function(active) return { _nha = true, v = NHA_VERSION, data = active } end,
        unwrap = function(p)
            if type(p) ~= "table" or p._nha ~= true or type(p.v) ~= "string"
               or type(p.data) ~= "table" then return nil end
            local clean = NHA.SanitizeImportedProfile(p.data)
            if clean then clean.ver = CORE_DEFAULTS.ver end
            return clean
        end,
        text = {
            profilesTitle        = L["Profiles"],
            importExportTitle    = L["Import / Export"],
            importExportSubtitle = L["Share or paste a Nem profile string"],
            importPlaceholder    = L["Paste a Nem profile string here to import, or click Export..."],
            current              = L["Current Profile"],
            new                  = L["New Profile"],
            newPlaceholder       = L["Profile name..."],
            selectPlaceholder    = L["Select…"],
            add                  = L["Add"],
            existing             = L["Existing Profiles"],
            copyFrom             = L["Copy From"],
            delete               = L["Delete a Profile"],
            export               = L["Export"],
            import               = L["Import"],
            copied               = L["Copied!"],
            exported             = L["Profile exported. Press Ctrl+C to copy."],
            imported             = L["Settings imported. Reloading UI..."],
            invalid              = L["That import string is not valid."],
            notMine              = L["That string is not a Nem: Healer Alerts profile."],
            confirmImport        = L["Overwrite the active profile with the imported settings?"],
            confirmCopy          = L["Overwrite the active profile with \"%s\"?"],
            confirmDelete        = L["Delete the profile \"%s\"?"],
        },
    })

    -- ============================================================
    -- Sound-trigger dropdown items (class TTS cues first, then generic tones)
    -- Retired orphan clips remain in BUNDLED_SOUNDS for legacy SavedVariables safety,
    -- but are filtered out of active selection dropdowns.
    -- ============================================================
    local RETIRED_SOUNDS = {
        ["Druid: Abundance"]         = true,
        ["Druid: Tree of Life"]      = true,
        ["Monk: Enveloping Mist"]    = true,
        ["Priest: Spread Atonement"] = true,
    }
    local function BuildSoundItems()
        local activePrefix = GetActiveClassVoicePrefix()
        local ttsMatch     = activePrefix and ("^" .. activePrefix .. ":") or nil
        local function ShowName(name)
            if RETIRED_SOUNDS[name] then return false end
            if IsTTSSound(name) then return ttsMatch and name:find(ttsMatch) ~= nil end
            return true
        end
        local hasTTS, hasGeneric = false, false
        for _, name in ipairs(SOUND_NAMES) do
            if ShowName(name) then
                if IsTTSSound(name) then hasTTS = true else hasGeneric = true end
            end
        end
        local showHeaders = hasTTS and hasGeneric
        local ttsHeader, genericHeader = false, false
        local items = {}
        for _, name in ipairs(SOUND_NAMES) do
            if ShowName(name) then
                if IsTTSSound(name) then
                    if showHeaders and not ttsHeader then
                        items[#items + 1] = { header = true, text = L["Class TTS"] }
                        ttsHeader = true
                    end
                else
                    if showHeaders and not genericHeader then
                        items[#items + 1] = { header = true, text = L["Generic"] }
                        genericHeader = true
                    end
                end
                items[#items + 1] = { text = SoundDisplayName(name), value = name }
            end
        end
        return items
    end
    NHA._BuildSoundItems = BuildSoundItems

    -- ============================================================
    -- Unsupported-Spec Gate (SW3 shared NemFramework card + dynamic Forever reason)
    -- ============================================================
    local gateCtrl = panel:CreateUnsupportedGate({
        width       = 460,
        height      = 210,
        emblemFrame = NHA_MEDIA .. "emblem-frame",
        emblemMark  = NHA_MEDIA .. "emblem-mark",
        title       = L["Spec Not Supported"],
        reason      = L["Only Healer Specs Supported"],
        getReason   = function()
            local fg = NHA.Forever and NHA.Forever.Gate
            if fg then
                local _, cls = UnitClass("player")
                local classInfo = cls and fg.CLASSES and fg.CLASSES[cls]
                if classInfo then
                    local st = fg.state
                    local last = fg.lastKnown
                    local reason = (st and st.reason) or (last and last.reason)
                    if reason == "below_level_10" then
                        return L["Forever Healer detection activates at level 10 when talent points are available."]
                    elseif reason == "no_points" or reason == "zero_points" then
                        return L["Spend talent points in a healing tree to activate Nem: Healer Alerts on WoW Forever."]
                    elseif reason == "tied" then
                        return L["Your healing talent tree is tied with a non-healing tree. Commit more points to healing to activate."]
                    elseif last and last.mainTabID and classInfo.names and classInfo.names[last.mainTabID] then
                        return string_format(
                            L["Current main talent tree: %s. Commit the most points to a healing tree to activate."],
                            classInfo.names[last.mainTabID])
                    end
                    return L["Commit the most talent points to a healing tree to activate on WoW Forever."]
                end
            end
            return L["Only Healer Specs Supported"]
        end,
    })

    local function ShowGate()
        if preview then preview.frame:Hide() end
        panel.body:Hide()
        panel.footerBar:Hide()
        panel:SetSpecBadge(nil)
        if gateCtrl then gateCtrl:Show() end
    end
    local function HideGate()
        if gateCtrl then gateCtrl:Hide() end
        if preview then preview.frame:Show() end
        panel.body:Show()
        panel.footerBar:Show()
        panel:SelectTab(panel.activeTab or 1)
    end

    -- ============================================================
    -- Dynamic Unified Alerts Workspace (per active spec, cached)
    -- ============================================================
    local PRIO_BADGES = {
        [VOICE_PRIO_CRITICAL] = { tag = "CRIT", bg = { 0.94, 0.27, 0.27, 0.16 }, color = { 1.0,  0.48, 0.48 }, border = { 0.94, 0.27, 0.27, 0.48 } },
        [VOICE_PRIO_HIGH]     = { tag = "HIGH", bg = { 0.96, 0.62, 0.04, 0.15 }, color = { 1.0,  0.75, 0.36 }, border = { 0.96, 0.62, 0.04, 0.45 } },
        [VOICE_PRIO_NORMAL]   = { tag = "NORM", bg = { 0.58, 0.64, 0.72, 0.14 }, color = { 0.80, 0.84, 0.90 }, border = { 0.58, 0.64, 0.72, 0.34 } },
        [VOICE_PRIO_LOW]      = { tag = "LOW",  bg = { 0.40, 0.45, 0.54, 0.12 }, color = { 0.58, 0.64, 0.72 }, border = { 0.40, 0.45, 0.54, 0.28 } },
    }
    local PRIO_VIS = { tag = "VIS", bg = { 0.38, 0.58, 0.88, 0.14 }, color = { 0.68, 0.80, 0.96 }, border = { 0.68, 0.80, 0.96, 0.40 } }

    local dynamicByModule = {}
    local visibleDynamic

    local function BuildDynamic(mod)
        local root = CreateFrame("Frame", nil, alertsT.content)
        root:SetPoint("TOPLEFT", alertsT.content, "TOPLEFT", 0, 0)
        root:SetPoint("TOPRIGHT", alertsT.content, "TOPRIGHT", 0, 0)

        local topOffset = 0
        local aoWidgets = {}
        if mod.BuildAlertOptions then
            local specCard = panel:Card(root, {
                title = L["Spec Options"],
            })
            specCard:SetPoint("TOPLEFT", root, "TOPLEFT", 0, 0)
            specCard:SetPoint("TOPRIGHT", root, "TOPRIGHT", 0, 0)
            local content = specCard.body
            local cursor  = { val = -4 }
            local function Track(w) aoWidgets[#aoWidgets + 1] = w; return w end
            local helpers = {
                alertOptionsBox = content,
                db              = db,
                Spacer = function(px) cursor.val = cursor.val - (px or 8) end,
                MakeToggle = function(labelText, getter, setter)
                    local lbl = content:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
                    lbl:SetPoint("TOPLEFT", content, "TOPLEFT", 2, cursor.val - 4)
                    lbl:SetJustifyH("LEFT")
                    panel:Reface(lbl, 12, ""); lbl:SetText(L[labelText]); lbl:SetTextColor(1, 1, 1, 1)
                    Track(lbl)
                    local sw = panel:ToggleSwitch(content, {
                        get = getter,
                        set = function(v)
                            setter(v and true or false)
                            if NHA.ScheduleEvaluate then NHA.ScheduleEvaluate() end
                        end,
                    })
                    sw:SetPoint("TOPRIGHT", content, "TOPRIGHT", -8, cursor.val - 3)
                    lbl:SetPoint("RIGHT", sw, "LEFT", -12, 0)
                    Track(sw)
                    sw._nhaLabel = lbl
                    cursor.val = cursor.val - 28
                    return sw
                end,
                MakeNumericInput = function(labelText, minVal, maxVal, getter, setter)
                    local lbl = content:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
                    lbl:SetPoint("TOPLEFT", 2, cursor.val - 4)
                    panel:Reface(lbl, 12, ""); lbl:SetText(L[labelText]); lbl:SetTextColor(1, 1, 1, 1)
                    Track(lbl)
                    local box = panel:FlatEditBox(content, {
                        width = 48, height = 22, maxLetters = 4, justify = "CENTER", whiteText = true,
                    })
                    box:SetPoint("TOPLEFT", content, "TOPLEFT", CTRL_X, cursor.val - 1)
                    box:SetText(tostring(getter())); box:SetCursorPosition(0)
                    box.Refresh = function()
                        box:SetText(tostring(getter()))
                        box:SetCursorPosition(0)
                    end
                    box:SetScript("OnEnterPressed", function(s) s:ClearFocus() end)
                    box:SetScript("OnEditFocusLost", function(s)
                        local v = tonumber(s:GetText())
                        if v then
                            v = math_max(minVal, math_min(maxVal, math_floor(v + 0.5)))
                            setter(v); s:SetText(tostring(v))
                        else
                            s:SetText(tostring(getter()))
                        end
                        s:SetCursorPosition(0)
                    end)
                    Track(box)
                    box._nhaLabel = lbl
                    cursor.val = cursor.val - 28
                    return box
                end,
            }
            mod:BuildAlertOptions(content, db, helpers)
            local cardH = specCard:FitHeight(math_max(28, -cursor.val))
            topOffset = cardH + 8
        end

        local alertsCard = panel:Card(root, {
            title     = L["Spec Alerts"],
            subtitle  = L["Visual & audio controls per alert"],
            padBottom = 12,
        })
        alertsCard:SetPoint("TOPLEFT", root, "TOPLEFT", 0, -topOffset)
        alertsCard:SetPoint("TOPRIGHT", root, "TOPRIGHT", 0, -topOffset)
        local listBody = alertsCard.body

        -- Toolbar: Search filter (M8 built-in search glyph + clear button) + Compact Rows + Mute All
        local toolbar = CreateFrame("Frame", nil, listBody)
        toolbar:SetHeight(24)
        toolbar:SetPoint("TOPLEFT", listBody, "TOPLEFT", 0, 0)
        toolbar:SetPoint("TOPRIGHT", listBody, "TOPRIGHT", 0, 0)

        local compactMode = false
        local filterText = ""
        local ReflowCards

        local searchBox = panel:CreateSearchBox(toolbar, {
            width       = 210,
            height      = 24,
            placeholder = L["Filter alerts..."],
            onTextChanged = function(_, txt)
                filterText = (txt or ""):lower():match("^%s*(.-)%s*$")
                if ReflowCards then ReflowCards() end
            end,
        })
        searchBox:SetPoint("LEFT", toolbar, "LEFT", 0, 0)

        local muteBtn = panel:FlatButton(toolbar, {
            text = L["Mute All"], width = 92, height = 24, fontSize = 11,
        })
        muteBtn:SetPoint("RIGHT", toolbar, "RIGHT", 0, 0)

        local compactBtn = panel:FlatButton(toolbar, {
            text = L["Compact Rows"], width = 104, height = 24, fontSize = 11,
            onClick = function(self)
                compactMode = not compactMode
                self:SetVariant(compactMode and "primary" or "default")
                if ReflowCards then ReflowCards() end
            end,
        })
        compactBtn:SetPoint("RIGHT", muteBtn, "LEFT", -6, 0)

        local listHost = CreateFrame("Frame", nil, listBody)
        listHost:SetPoint("TOPLEFT", toolbar, "BOTTOMLEFT", 0, -6)
        listHost:SetPoint("TOPRIGHT", toolbar, "BOTTOMRIGHT", 0, -6)

        local alertCards = {}
        local offsetRows = {}
        local soundWidgets = {}

        local function AllSoundAlertsMuted()
            local anySound = false
            for _, alert in ipairs(mod.alerts) do
                if alert.defaultSound and not alert.noSound then
                    anySound = true
                    if db[alert.key .. "SoundEnabled"] ~= false then return false end
                end
            end
            return anySound
        end

        local function RefreshMuteButton()
            local muted = AllSoundAlertsMuted()
            muteBtn:SetText(muted and L["Unmute All"] or L["Mute All"])
            muteBtn:SetVariant(muted and "primary" or "default")
        end

        muteBtn:SetScript("OnClick", function()
            local target = AllSoundAlertsMuted()
            for _, alert in ipairs(mod.alerts) do
                if alert.defaultSound and not alert.noSound then
                    db[alert.key .. "SoundEnabled"] = target
                end
            end
            for _, sw in ipairs(soundWidgets) do sw.refresh() end
            RefreshMuteButton()
        end)

        local function RefreshOffsetBoxes()
            local editable = not db.singleAlertMode
            local showRank = db.singleAlertMode == true
            for _, entry in ipairs(offsetRows) do
                local box = entry.box
                if box.SetLocked then
                    box:SetLocked(not editable)
                else
                    if box.SetEnabled then box:SetEnabled(editable) end
                    box:EnableMouse(editable)
                    if not editable then
                        box:ClearFocus()
                        local lc = PAL.TEXT_LOCKED or PAL.TEXT_SECONDARY
                        box:SetTextColorOverride(lc[1], lc[2], lc[3])
                    else
                        box:SetTextColorOverride(1, 1, 1)
                    end
                    box:SetAlpha(1)
                end
                entry.lockIcon:SetShown(not editable)
                entry.lockHit:SetShown(not editable)
                if entry.rankPill then entry.rankPill:SetShown(showRank) end
            end
        end

        local function GetFirstVisibleAlertKey()
            local firstShownKey
            for _, entry in ipairs(alertCards) do
                if entry.card and entry.card:IsShown() then
                    if not firstShownKey then firstShownKey = entry.alert.key end
                    if db[entry.alert.key .. "Enabled"] ~= false then
                        return entry.alert.key
                    end
                end
            end
            if firstShownKey then return firstShownKey end
            for _, alert in ipairs(mod.alerts) do
                if db[alert.key .. "Enabled"] ~= false then
                    return alert.key
                end
            end
            return mod.alerts[1] and mod.alerts[1].key or nil
        end

        local function RefreshPreviewRowSelection()
            for _, entry in ipairs(alertCards) do
                if entry.paintPreview then entry.paintPreview() end
            end
        end

        for alertIndex, alert in ipairs(mod.alerts) do
            local k = alert.key
            local function GetAlertColor()
                return (db.alertColors and db.alertColors[k])
                    or alert.defaultColor or { r = 1, g = 1, b = 1 }
            end

            local card = CreateFrame("Frame", nil, listHost,
                BackdropTemplateMixin and "BackdropTemplate" or nil)
            card:SetHeight(58)
            card:EnableMouse(true)
            if card.SetBackdrop then
                card:SetBackdrop({
                    bgFile = "Interface\\Buttons\\WHITE8x8",
                    edgeFile = "Interface\\Buttons\\WHITE8x8",
                    tile = false, edgeSize = 1,
                    insets = { left = 1, right = 1, top = 1, bottom = 1 },
                })
                card:SetBackdropColor(0, 0, 0, 0)
                card:SetBackdropBorderColor(0, 0, 0, 0)
            end
            panel:ApplyMachinedPlate(card, PAL.BG_RAISED)

            -- E5: Subtle left class wash + class inner border when clicked to preview in Live HUD
            local previewWash = card:CreateTexture(nil, "ARTWORK", nil, -1)
            previewWash:SetWidth(120)
            previewWash:SetPoint("TOPLEFT", card, "TOPLEFT", 4, -1)
            previewWash:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 4, 1)
            if previewWash.SetBlendMode then previewWash:SetBlendMode("ADD") end
            previewWash:Hide()
            card.previewWash = previewWash

            local rowHovered = false
            local function PaintRowPreview(r, g, b)
                if not r then r, g, b = panel.theme() end
                local t = UI.ComputeAccentTiers(r, g, b)
                local activePreviewKey = previewAlertKey or GetFirstVisibleAlertKey()
                local selected = (activePreviewKey == k)
                if selected then
                    if card.SetBackdropBorderColor then
                        card:SetBackdropBorderColor(t.lr, t.lg, t.lb, math_max(0.55, t.strokeAlpha * 0.85))
                    end
                    if previewWash.SetColorTexture then previewWash:SetColorTexture(1, 1, 1, 1) end
                    if previewWash.SetGradient and CreateColor then
                        previewWash:SetGradient("HORIZONTAL",
                            CreateColor(t.r, t.g, t.b, t.cardBleedA),
                            CreateColor(t.r, t.g, t.b, 0))
                    end
                    if previewWash.SetBlendMode then previewWash:SetBlendMode("ADD") end
                    previewWash:Show()
                else
                    previewWash:Hide()
                    if card.SetBackdropBorderColor then
                        if rowHovered then
                            card:SetBackdropBorderColor(1, 1, 1, 0.16)
                        else
                            card:SetBackdropBorderColor(0, 0, 0, 0)
                        end
                    end
                end
            end
            panel:TrackColor(PaintRowPreview)

            card:SetScript("OnEnter", function()
                rowHovered = true
                PaintRowPreview()
            end)
            card:SetScript("OnLeave", function()
                rowHovered = false
                PaintRowPreview()
            end)
            card:SetScript("OnMouseUp", function(_, button)
                if button and button ~= "LeftButton" then return end
                if previewAlertKey == k then
                    previewAlertKey = nil
                else
                    previewAlertKey = k
                end
                RefreshPreviewRowSelection()
                UpdatePreview()
            end)

            -- 3px solid left-edge HUD color bar (updates live on color picker change)
            local colorBar = card:CreateTexture(nil, "ARTWORK")
            colorBar:SetWidth(3)
            colorBar:SetPoint("TOPLEFT", card, "TOPLEFT", 1, -1)
            colorBar:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 1, 1)
            do
                local c0 = GetAlertColor()
                colorBar:SetColorTexture(c0.r, c0.g, c0.b, 1)
            end

            -- Line 1
            local line1 = CreateFrame("Frame", nil, card)
            line1:SetHeight(24)
            line1:SetPoint("TOPLEFT", card, "TOPLEFT", 10, -4)
            line1:SetPoint("TOPRIGHT", card, "TOPRIGHT", -8, -4)

            local eyeIcon = panel:KitIcon(line1, "eye", 13, "ARTWORK")
            eyeIcon:SetPoint("LEFT", line1, "LEFT", 0, 0)

            local function UpdateCardVisualState()
                local on = db[k .. "Enabled"] ~= false
                card:SetAlpha(on and 1 or 0.50)
                if on then
                    eyeIcon:SetVertexColor(0.86, 0.90, 0.96, 1)
                else
                    eyeIcon:SetVertexColor(PAL.TEXT_MUTED[1], PAL.TEXT_MUTED[2], PAL.TEXT_MUTED[3], 0.85)
                end
            end

            local enSwitch = panel:ToggleSwitch(line1, {
                width = 28, height = 15,
                get   = function() return db[k .. "Enabled"] ~= false end,
                set   = function(v)
                    db[k .. "Enabled"] = v and true or false
                    UpdateCardVisualState()
                    RefreshPreviewRowSelection()
                    if NHA.ScheduleEvaluate then NHA.ScheduleEvaluate() end
                    UpdatePreview()
                end,
            })
            enSwitch:SetPoint("LEFT", eyeIcon, "RIGHT", 5, 0)

            local eb -- forward-declared so live color picker updates Text: color immediately
            local swatch
            if db.alertColors and db.alertColors[k] then
                swatch = panel:ColorSwatch(line1, {
                    size = 11,
                    get  = function() return db.alertColors[k] end,
                    set  = function(r, g, b)
                        db.alertColors[k] = { r = r, g = g, b = b }
                        colorBar:SetColorTexture(r, g, b, 1)
                        if eb and eb.SetTextColorOverride then eb:SetTextColorOverride(r, g, b) end
                        local f = NHA.display
                        if f then
                            for _, row in ipairs(f.alertRows) do
                                if row.key == k then row.textFS:SetTextColor(r, g, b) end
                            end
                        end
                        UpdatePreview()
                    end,
                })
                swatch:SetPoint("LEFT", enSwitch, "RIGHT", 7, 0)
            end

            local lbl = line1:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            lbl:SetPoint("LEFT", swatch or enSwitch, "RIGHT", 7, 0)
            lbl:SetJustifyH("LEFT")
            lbl:SetText(GetAlertString(alert, "label"))
            lbl:SetTextColor(1, 1, 1, 1)
            panel:Reface(lbl, 12, "")

            -- M9: Standardized 18px priority chip (CRIT / HIGH / NORM / LOW / VIS)
            local pInfo = alert.noSound and PRIO_VIS
                or (PRIO_BADGES[alert.priority or VOICE_PRIO_NORMAL] or PRIO_BADGES[VOICE_PRIO_NORMAL])
            local prioBox = panel:PriorityChip(line1, pInfo)
            prioBox:SetPoint("LEFT", lbl, "RIGHT", 6, 0)

            -- M4: Single Alert Mode slot-rank pill (#1..#N) shown only when Single Alert Mode is ON
            local slotRank = alert.rank or alertIndex
            local rankPill = CreateFrame("Frame", nil, line1,
                BackdropTemplateMixin and "BackdropTemplate" or nil)
            rankPill:SetSize(26, 18)
            rankPill:SetPoint("LEFT", prioBox, "RIGHT", 4, 0)
            rankPill:EnableMouse(true)
            if rankPill.SetBackdrop then
                rankPill:SetBackdrop({
                    bgFile   = "Interface\\Buttons\\WHITE8x8",
                    edgeFile = "Interface\\Buttons\\WHITE8x8",
                    tile     = false, edgeSize = 1,
                    insets   = { left = 1, right = 1, top = 1, bottom = 1 },
                })
                rankPill:SetBackdropColor(PAL.BG_WELL[1], PAL.BG_WELL[2], PAL.BG_WELL[3], 0.85)
                rankPill:SetBackdropBorderColor(0.38, 0.72, 0.98, 0.45)
            end
            local rankFS = rankPill:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            rankFS:SetPoint("CENTER", 0, 0)
            rankFS:SetText("#" .. tostring(slotRank))
            rankFS:SetTextColor(0.75, 0.88, 1.0, 1)
            panel:Reface(rankFS, 10, "")
            rankPill.text = rankFS
            rankPill:SetScript("OnEnter", function(s)
                GameTooltip:SetOwner(s, "ANCHOR_RIGHT")
                GameTooltip:SetText(string_format(L["Single Alert Slot #%d"], slotRank), 1, 1, 1)
                GameTooltip:AddLine(string_format(
                    L["Slot order (#%d) — current alert holds the slot until resolved. Voice priority: %s."],
                    slotRank, pInfo.tag), 0.82, 0.86, 0.92, true)
                GameTooltip:Show()
            end)
            rankPill:SetScript("OnLeave", function() GameTooltip:Hide() end)
            rankPill:SetShown(db.singleAlertMode == true)

            -- Right side of Line 1 (anchored right-to-left)
            local rightAnchor
            local soundRefresh
            if alert.noSound or not alert.defaultSound then
                local silentTag = CreateFrame("Frame", nil, line1,
                    BackdropTemplateMixin and "BackdropTemplate" or nil)
                silentTag:SetSize(160, 22)
                silentTag:SetPoint("RIGHT", line1, "RIGHT", 0, 0)
                if silentTag.SetBackdrop then
                    silentTag:SetBackdrop({
                        bgFile = "Interface\\Buttons\\WHITE8x8",
                        edgeFile = "Interface\\Buttons\\WHITE8x8",
                        tile = false, edgeSize = 1,
                        insets = { left = 1, right = 1, top = 1, bottom = 1 },
                    })
                    silentTag:SetBackdropColor(PAL.BG_WELL[1], PAL.BG_WELL[2], PAL.BG_WELL[3], 0.70)
                    silentTag:SetBackdropBorderColor(PAL.BORDER_NEUTRAL[1], PAL.BORDER_NEUTRAL[2], PAL.BORDER_NEUTRAL[3], 0.10)
                end
                local sFS = silentTag:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
                sFS:SetPoint("CENTER", 0, 0)
                sFS:SetText(L["Visual-only · Silent"])
                sFS:SetTextColor(PAL.TEXT_SECONDARY[1], PAL.TEXT_SECONDARY[2], PAL.TEXT_SECONDARY[3], 1)
                panel:Reface(sFS, 10, "")
                rightAnchor = silentTag
            else
                local playBtn = panel:FlatButton(line1, {
                    icon     = "play-triangle",
                    iconSize = 10,
                    width    = 24,
                    height   = 24,
                    tooltip  = L["Play voice cue"],
                    onClick  = function()
                        local p = GetSoundPath(db[k .. "SoundName"])
                        if p then PlaySoundFile(p, db.soundChannel or "Master") end
                    end,
                })
                playBtn:SetPoint("RIGHT", line1, "RIGHT", 0, 0)

                local ddS = panel:FlatDropdown(line1, {
                    width     = 220,
                    height    = 22,
                    menuWidth = 250,
                    itemsFn   = BuildSoundItems,
                    get       = function() return db[k .. "SoundName"] end,
                    getText   = function() return SoundDisplayName(db[k .. "SoundName"]) end,
                    set       = function(v) db[k .. "SoundName"] = v end,
                })
                ddS:SetPoint("RIGHT", playBtn, "LEFT", -4, 0)

                local sfxSwitch
                local sfxIcon = panel:KitIcon(line1, "speaker", 13, "ARTWORK")

                local function SyncSoundState()
                    local on = db[k .. "SoundEnabled"] ~= false
                    ddS:SetAlpha(on and 1 or 0.40)
                    playBtn:SetAlpha(on and 1 or 0.45)
                    sfxIcon:SetCell(on and "speaker" or "speaker-muted")
                    if on then
                        sfxIcon:SetVertexColor(0.86, 0.90, 0.96, 1)
                    else
                        sfxIcon:SetVertexColor(PAL.TEXT_MUTED[1], PAL.TEXT_MUTED[2], PAL.TEXT_MUTED[3], 0.85)
                    end
                end

                sfxSwitch = panel:ToggleSwitch(line1, {
                    width = 26, height = 15,
                    get   = function() return db[k .. "SoundEnabled"] ~= false end,
                    set   = function(v)
                        db[k .. "SoundEnabled"] = v and true or false
                        SyncSoundState()
                        RefreshMuteButton()
                    end,
                })
                sfxSwitch:SetPoint("RIGHT", ddS, "LEFT", -6, 0)
                sfxIcon:SetPoint("RIGHT", sfxSwitch, "LEFT", -5, 0)
                SyncSoundState()

                soundRefresh = function()
                    sfxSwitch:Refresh()
                    ddS:Refresh()
                    SyncSoundState()
                end
                soundWidgets[#soundWidgets + 1] = { refresh = soundRefresh }
                rightAnchor = sfxIcon
            end

            -- Y-offset EditBox + lock glyph when Single Alert Mode is ON + "Y:" label
            local yb = panel:FlatEditBox(line1, {
                width = 44, height = 22, maxLetters = 5, justify = "CENTER", whiteText = true,
            })
            yb:SetPoint("RIGHT", rightAnchor, "LEFT", -10, 0)

            local lockIcon = panel:KitIcon(line1, "lock", 11, "OVERLAY")
            lockIcon:SetPoint("RIGHT", yb, "LEFT", -3, 0)
            local lockCol = PAL.TEXT_LOCKED or PAL.TEXT_SECONDARY
            lockIcon:SetVertexColor(lockCol[1], lockCol[2], lockCol[3], 1)
            lockIcon:Hide()

            local yLbl = line1:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            yLbl:SetPoint("RIGHT", yb, "LEFT", -17, 0)
            yLbl:SetText("Y:")
            yLbl:SetTextColor(PAL.TEXT_SECONDARY[1], PAL.TEXT_SECONDARY[2], PAL.TEXT_SECONDARY[3], 1)
            panel:Reface(yLbl, 10, "")

            -- Hover target covering locked Y: field + lock glyph so tooltip always fires while disabled
            local lockHit = CreateFrame("Frame", nil, line1)
            lockHit:SetPoint("TOPLEFT", lockIcon, "TOPLEFT", -2, 4)
            lockHit:SetPoint("BOTTOMRIGHT", yb, "BOTTOMRIGHT", 0, 0)
            lockHit:EnableMouse(true)
            lockHit:SetScript("OnEnter", function(s)
                GameTooltip:SetOwner(s, "ANCHOR_RIGHT")
                GameTooltip:SetText(L["Vertical Position"], 1, 1, 1)
                GameTooltip:AddLine(L["Locked while Single Alert Mode is enabled"], 1, 0.72, 0.30, true)
                GameTooltip:Show()
            end)
            lockHit:SetScript("OnLeave", function() GameTooltip:Hide() end)
            lockHit:Hide()

            offsetRows[#offsetRows + 1] = { box = yb, lockIcon = lockIcon, lockHit = lockHit, rankPill = rankPill }

            local function ShowSavedOffset(s)
                local savedY = db.alertOffsets and db.alertOffsets[k]
                s:SetText(tostring(savedY or alert.yOffset or 0))
                s:SetCursorPosition(0)
            end
            ShowSavedOffset(yb)

            yb:HookScript("OnEnter", function(s)
                GameTooltip:SetOwner(s, "ANCHOR_RIGHT")
                GameTooltip:SetText(L["Vertical Position"], 1, 1, 1)
                GameTooltip:AddLine(L["Height of this alert above or below the frame anchor. Blank restores the default."], nil, nil, nil, true)
                GameTooltip:Show()
            end)
            yb:HookScript("OnLeave", function() GameTooltip:Hide() end)
            yb:SetScript("OnEnterPressed", function(s) s:ClearFocus() end)
            yb:SetScript("OnEscapePressed", function(s) ShowSavedOffset(s); s:ClearFocus() end)
            yb:SetScript("OnEditFocusLost", function(s)
                local raw = s:GetText()
                db.alertOffsets = db.alertOffsets or {}
                if raw == "" then
                    db.alertOffsets[k] = nil
                else
                    local n = ClampAlertOffset(tonumber(raw))
                    if n == nil or n == (alert.yOffset or 0) then
                        db.alertOffsets[k] = nil
                    else
                        db.alertOffsets[k] = n
                    end
                end
                ShowSavedOffset(s)
                ApplyDisplaySettings()
            end)

            -- Line 2: Editable Text: input rendered in this alert's own HUD color (D1)
            local line2 = CreateFrame("Frame", nil, card)
            line2:SetHeight(22)
            line2:SetPoint("TOPLEFT", line1, "BOTTOMLEFT", 46, -3)
            line2:SetPoint("TOPRIGHT", line1, "BOTTOMRIGHT", 0, -3)

            local txtLbl = line2:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            txtLbl:SetPoint("LEFT", line2, "LEFT", 0, 0)
            txtLbl:SetText(L["Text:"])
            txtLbl:SetTextColor(PAL.TEXT_SECONDARY[1], PAL.TEXT_SECONDARY[2], PAL.TEXT_SECONDARY[3], 1)
            panel:Reface(txtLbl, 10, "")

            local resetBtn = panel:FlatButton(line2, {
                text = L["Reset"], width = 54, height = 20, fontSize = 10,
            })
            resetBtn:SetPoint("RIGHT", line2, "RIGHT", 0, 0)
            resetBtn:Hide()

            -- M3: Compact inline "Timer" toggle on Line 2 ONLY for hasTimer == true alert cards
            local timerSwitch, timerLbl
            if alert.hasTimer then
                timerSwitch = panel:ToggleSwitch(line2, {
                    width = 24, height = 14,
                    get   = function() return db[k .. "TimerShown"] ~= false end,
                    set   = function(v)
                        db[k .. "TimerShown"] = v and true or false
                        ApplyDisplaySettings()
                        if coreState.testMode then Evaluate() end
                        UpdatePreview()
                    end,
                })
                timerLbl = line2:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
                timerLbl:SetText(L["Timer"])
                timerLbl:SetTextColor(PAL.TEXT_SECONDARY[1], PAL.TEXT_SECONDARY[2], PAL.TEXT_SECONDARY[3], 1)
                panel:Reface(timerLbl, 10, "")
            end

            local initCol = GetAlertColor()
            eb = panel:FlatEditBox(line2, {
                height     = 20,
                maxLetters = 80,
                textColor  = { initCol.r, initCol.g, initCol.b },
            })
            eb:SetPoint("LEFT", txtLbl, "RIGHT", 6, 0)
            eb:SetPoint("RIGHT", line2, "RIGHT", 0, 0)

            local function SyncResetButton()
                local saved = db[k .. "AlertText"]
                local hasCustom = (saved ~= nil and saved ~= "")
                resetBtn:SetShown(hasCustom)
                eb:ClearAllPoints()
                eb:SetPoint("LEFT", txtLbl, "RIGHT", 6, 0)
                if timerSwitch and timerLbl then
                    timerSwitch:ClearAllPoints()
                    timerLbl:ClearAllPoints()
                    if hasCustom then
                        timerSwitch:SetPoint("RIGHT", resetBtn, "LEFT", -6, 0)
                    else
                        timerSwitch:SetPoint("RIGHT", line2, "RIGHT", 0, 0)
                    end
                    timerLbl:SetPoint("RIGHT", timerSwitch, "LEFT", -4, 0)
                    eb:SetPoint("RIGHT", timerLbl, "LEFT", -8, 0)
                elseif hasCustom then
                    eb:SetPoint("RIGHT", resetBtn, "LEFT", -6, 0)
                else
                    eb:SetPoint("RIGHT", line2, "RIGHT", 0, 0)
                end
            end

            local function RefreshTextBox()
                local saved = db[k .. "AlertText"]
                local curCol = GetAlertColor()
                colorBar:SetColorTexture(curCol.r, curCol.g, curCol.b, 1)
                eb:SetTextColorOverride(curCol.r, curCol.g, curCol.b)
                eb:SetText((saved and saved ~= "") and saved or GetAlertString(alert, "text"))
                eb:SetCursorPosition(0)
                SyncResetButton()
            end
            RefreshTextBox()

            resetBtn:SetScript("OnClick", function()
                db[k .. "AlertText"] = nil
                RefreshTextBox()
                ApplyDisplaySettings()
                UpdatePreview()
            end)

            eb:SetScript("OnEnterPressed", function(s) s:ClearFocus() end)
            eb:SetScript("OnEscapePressed", function(s) RefreshTextBox(); s:ClearFocus() end)
            eb:SetScript("OnEditFocusLost", function(s)
                local t = s:GetText()
                local defText = GetAlertString(alert, "text")
                if t == "" or t == defText then
                    db[k .. "AlertText"] = nil
                    s:SetText(defText)
                else
                    db[k .. "AlertText"] = t
                end
                s:SetCursorPosition(0)
                SyncResetButton()
                ApplyDisplaySettings()
                UpdatePreview()
            end)

            UpdateCardVisualState()

            alertCards[#alertCards + 1] = {
                card         = card,
                line2        = line2,
                alert        = alert,
                labelFS      = lbl,
                rankPill     = rankPill,
                timerSwitch  = timerSwitch,
                editBox      = eb,
                offsetBox    = yb,
                resetBtn     = resetBtn,
                paintPreview = PaintRowPreview,
                refresh = function()
                    lbl:SetText(GetAlertString(alert, "label"))
                    enSwitch:Refresh()
                    if swatch then swatch:Refresh() end
                    if timerSwitch then timerSwitch:Refresh() end
                    ShowSavedOffset(yb)
                    RefreshTextBox()
                    if soundRefresh then soundRefresh() end
                    UpdateCardVisualState()
                    PaintRowPreview()
                end,
            }
        end

        ReflowCards = function()
            local y = 0
            local cardH = compactMode and 33 or 58
            local rowGap = 4
            for _, entry in ipairs(alertCards) do
                local match = true
                if filterText ~= "" then
                    local lblLow = (GetAlertString(entry.alert, "label") or ""):lower()
                    local txtLow = (entry.editBox:GetText() or ""):lower()
                    match = (lblLow:find(filterText, 1, true) ~= nil)
                        or (txtLow:find(filterText, 1, true) ~= nil)
                end
                if match then
                    entry.card:SetHeight(cardH)
                    entry.line2:SetShown(not compactMode)
                    entry.card:ClearAllPoints()
                    entry.card:SetPoint("TOPLEFT", listHost, "TOPLEFT", 0, -y)
                    entry.card:SetPoint("TOPRIGHT", listHost, "TOPRIGHT", 0, -y)
                    if entry.card._plateFill then
                        entry.card._plateFill:SetColorTexture(PAL.BG_RAISED[1], PAL.BG_RAISED[2], PAL.BG_RAISED[3], PAL.BG_RAISED[4])
                    end
                    entry.card:Show()
                    y = y + cardH + rowGap
                else
                    entry.card:Hide()
                end
            end
            local listH = math_max(33, y > 0 and (y - rowGap) or 33)
            listHost:SetHeight(listH)
            local cardTotalH = alertsCard:FitHeight(24 + 6 + listH)
            local totalH = topOffset + cardTotalH + 8
            root:SetHeight(totalH)
            alertsT.scroll:SetContentHeight(totalH, true)
            RefreshPreviewRowSelection()
        end

        RefreshOffsetBoxes()
        RefreshMuteButton()
        ReflowCards()

        local group = {
            root               = root,
            alertOptions       = aoWidgets,
            alertCards         = alertCards,
            refreshOffsetBoxes = RefreshOffsetBoxes,
            refreshMuteButton  = RefreshMuteButton,
            reflow             = ReflowCards,
        }
        dynamicByModule[mod] = group
        NHA._dynamicByModule = dynamicByModule
        return group
    end

    local SPEC_BADGE_CLASS_NAMES = {
        DRUID   = "Druid",
        EVOKER  = "Evoker",
        MONK    = "Monk",
        PALADIN = "Paladin",
        PRIEST  = "Priest",
        SHAMAN  = "Shaman",
    }

    local function Rebuild()
        local mod = NHA.activeModule
        if not IsFullyImplemented() or not mod or not mod.alerts then
            if visibleDynamic then visibleDynamic.root:Hide() end
            visibleDynamic = nil
            refreshActiveOffsetBoxes = nil
            panel:SetTabBadge(1, nil)
            ShowGate()
            panel:RefreshTheme()
            return
        end
        HideGate()

        -- R4-2: Standardize top-right spec pill to "Spec Class" (e.g. "Holy Paladin" / "Holy Priest")
        local specBadgeText = mod.specName or ""
        local classDisplay = (LOCALIZED_CLASS_NAMES_MALE and mod.class and LOCALIZED_CLASS_NAMES_MALE[mod.class])
            or (mod.class and SPEC_BADGE_CLASS_NAMES[mod.class])
        if specBadgeText ~= "" and classDisplay and classDisplay ~= ""
            and not specBadgeText:find(classDisplay, 1, true) then
            specBadgeText = specBadgeText .. " " .. classDisplay
        end
        panel:SetSpecBadge(specBadgeText)
        panel:SetTabBadge(1, #mod.alerts)

        if swQuickEnable then swQuickEnable:Refresh() end
        if swQuickCombat then swQuickCombat:Refresh() end
        if syncSingleToggles then syncSingleToggles() end
        fontDD:Refresh()
        fsSlider:Refresh()
        segOutline:Refresh()
        segFlash:Refresh()
        langDD:Refresh()
        swVoice:Refresh()
        swPullMute:Refresh()
        chanDD:Refresh()
        panel:RefreshButtons()

        local group = dynamicByModule[mod] or BuildDynamic(mod)
        if visibleDynamic ~= group then
            if visibleDynamic then visibleDynamic.root:Hide() end
            previewAlertKey = nil
            group.root:Show()
            visibleDynamic = group
        end
        refreshActiveOffsetBoxes = group.refreshOffsetBoxes
        for _, widget in ipairs(group.alertOptions) do
            if widget.Refresh then widget:Refresh() end
        end
        for _, entry in ipairs(group.alertCards) do
            entry.refresh()
        end
        group.refreshOffsetBoxes()
        group.refreshMuteButton()
        group.reflow()
        UpdatePreview()
        panel:RefreshTheme()
    end

    panel.onShow = Rebuild
    NHA.RefreshOptionsPanel = function()
        if panel.root:IsShown() then Rebuild() end
    end

    -- ============================================================
    -- Footer Action Bar (Restore Defaults right-aligned, quiet tertiary)
    -- ============================================================
    panel:SetButtons({
        { text = L["Test"], variant = "primary",
          getText = function() return coreState.testMode and L["Stop Test"] or L["Test"] end,
          onClick = function() NHA:ToggleTest() end },
        { text = L["Unlock Frame"],
          getText = function() return coreState.unlocked and L["Lock Frame"] or L["Unlock Frame"] end,
          onClick = function() SetLockState(not coreState.unlocked) end },
        { text = L["Center Position"], onClick = function()
            db.x, db.y = CORE_DEFAULTS.x, CORE_DEFAULTS.y
            db.point, db.relativePoint, db.relativeTo =
                CORE_DEFAULTS.point, CORE_DEFAULTS.relativePoint, CORE_DEFAULTS.relativeTo
            ApplyDisplaySettings(); UpdatePreview(); Msg(L["Position centered."])
        end },
        { text = L["Restore Defaults"], variant = "danger", align = "right", onClick = function()
            panel:Confirm(L["Restore all settings to defaults?"], function()
                NHA:RestoreDefaults()
                if panel.root:IsShown() then Rebuild() end
                Msg(L["Defaults restored."])
            end)
        end },
    })
    NHA.testBtn    = panel.buttons[1]
    NHA.lockBtn    = panel.buttons[2]
    NHA.restoreBtn = panel.buttons[4]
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

    CreateDisplay()
    self:BuildOptionsPanel()
    self:InitCommands()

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
        TeardownGameplayAudio()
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
        TeardownGameplayAudio()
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
    WildGrowthTraceEvent("before", event, ...)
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
        local lifeOK, dead = pcall(UnitIsDeadOrGhost, "player")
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
            WildGrowthTrace("opaque-cast", "unit=%s spellID=%s retirement=all-trackers", unit, spellID)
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
    WildGrowthTraceEvent("after", event, ...)
    CT.event, CT.eventToken, CT.cooldownScope, CT.cooldownQualified = nil, nil, nil, nil
    if not ok then HideUnprovenAlerts(); error(result, 0) end
end)

-- Diagnostic-only cast stages use a separate frame. They never enter the
-- gameplay dispatcher, advance observation revisions, seed or arm a tracker.
NHA.CooldownTraceObserver = CreateFrame("Frame")
NHA.CooldownTraceObserver:SetScript("OnEvent", function(_, event, unit, _, spellID)
    if not WildGrowthTraceActive() or not IsAccessible(unit) or unit ~= "player" then return end
    WildGrowthTrace("cast-stage", "observedEvent=%s unit=%s spellID=%s", event, unit, spellID)
end)
for _, event in ipairs({"UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP",
    "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED"}) do
    NHA.CooldownTraceObserver:RegisterUnitEvent(event, "player")
end

-- =============================================================
-- Core Event Registration
-- =============================================================
-- Specs must seed inside the ACTIVATING dispatch, so this forwards rather than queues.
NHA.AuraAccess.RegisterRestrictionListener(function(phase, name, snapshot)
    local mod = NHA.activeModule
    if mod and type(mod.OnRestrictionPhase) == "function" then
        mod:OnRestrictionPhase(phase, name, snapshot)
    end
end)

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
