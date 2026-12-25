local _, ns = ...
local NHA = _G.NemHealerAlerts
if not NHA then return end

local C = ns._core
local L = ns.L
local pairs, ipairs = pairs, ipairs
local math_floor = math.floor
local CopyTable = CopyTable
local DEFAULT_FONT_NAME = C.DEFAULT_FONT_NAME

-- =============================================================
-- Saved-Variable Defaults
-- =============================================================
local CORE_DEFAULTS = {
    enabled              = true,
    combatOnly           = true,
    disableInTown        = false,
    voiceEnabled         = true,
    muteReadyOnPull      = true,
    muteVoiceInSoloWorld = false,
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


function NHA:RestoreDefaults()
    C.TeardownGameplayAudio()
    C.ClearDisplayWinner()
    local db  = self.db
    local mod = self.activeModule
    db.localeOverride = IsKnownLocale(db.localeOverride) and db.localeOverride or "auto"
    db.fontSize, db.fontName, db.fontOutline =
        CORE_DEFAULTS.fontSize, CORE_DEFAULTS.fontName, CORE_DEFAULTS.fontOutline
    db.flash, db.flashStyle = CORE_DEFAULTS.flash, CORE_DEFAULTS.flashStyle
    db.enabled, db.combatOnly = CORE_DEFAULTS.enabled, CORE_DEFAULTS.combatOnly
    db.disableInTown = CORE_DEFAULTS.disableInTown
    db.voiceEnabled, db.soundChannel = CORE_DEFAULTS.voiceEnabled, CORE_DEFAULTS.soundChannel
    db.muteReadyOnPull = CORE_DEFAULTS.muteReadyOnPull
    db.muteVoiceInSoloWorld = CORE_DEFAULTS.muteVoiceInSoloWorld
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
    C.ApplyFlashStyle()
    C.ApplyDisplaySettings()
    NHA.ScheduleEvaluate()
end


C.CORE_DEFAULTS = CORE_DEFAULTS
C.MergeDefaults = MergeDefaults
C.IsKnownLocale = IsKnownLocale
