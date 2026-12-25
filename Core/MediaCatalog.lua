local ADDON_NAME, ns = ...
local NHA = _G.NemHealerAlerts
if not NHA then return end

local C = ns._core
local L = ns.L
local pairs, ipairs = pairs, ipairs
local function issecretvalue(value) return NHA.issecretvalue(value) end

-- =============================================================
-- Asset Paths
-- =============================================================
local NHA_FONTS  = "Interface\\AddOns\\NemHealerAlerts\\Fonts\\"
local NHA_MEDIA  = "Interface\\AddOns\\NemHealerAlerts\\Media\\"
-- Forever-only voice cues; retail never plays a sound from here.
local NHA_FOREVER_MEDIA = "Interface\\AddOns\\NemHealerAlerts\\Forever\\Media\\"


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

NHA._GetCurrentFontPath = GetCurrentFontPath
NHA._ResolveAvailableFontPath = ResolveAvailableFontPath
function NHA._ResetFontCacheForTest(opts)
    local snapshot = {
        restore = true,
        probeFS = fontProbeFS,
        pathUsable = fontPathUsable,
        probeObjects = fontProbeObjects,
        probeSerial = fontProbeSerial,
        cjkResolved = cjkFontResolved,
    }
    if type(opts) == "table" and opts.restore then
        fontProbeFS = opts.probeFS
        fontPathUsable = opts.pathUsable or {}
        fontProbeObjects = opts.probeObjects or {}
        fontProbeSerial = opts.probeSerial or 0
        cjkFontResolved = opts.cjkResolved or {}
        return snapshot
    end
    if type(opts) ~= "table" or opts.clearCache ~= false then
        fontPathUsable = {}
        cjkFontResolved = {}
    end
    if type(opts) ~= "table" or opts.resetObjects ~= false then
        fontProbeObjects = {}
        fontProbeSerial = 0
    end
    if type(opts) == "table" then
        if opts.probeFS ~= nil then
            fontProbeFS = opts.probeFS or nil
        end
    else
        fontProbeFS = nil
    end
    return snapshot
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


C.NHA_FONTS = NHA_FONTS
C.NHA_MEDIA = NHA_MEDIA
C.NHA_FOREVER_MEDIA = NHA_FOREVER_MEDIA
C.LSM = LSM
C.BUNDLED_SOUNDS = BUNDLED_SOUNDS
C.BUNDLED_FONTS = BUNDLED_FONTS
C.DEFAULT_FONT_NAME = DEFAULT_FONT_NAME
C.SOUND_NAMES = SOUND_NAMES
C.FONT_NAMES = FONT_NAMES
C.GetSoundPath = GetSoundPath
C.IsTTSSound = IsTTSSound
C.GetActiveClassVoicePrefix = GetActiveClassVoicePrefix
C.SoundDisplayName = SoundDisplayName
C.RefreshFontNames = RefreshFontNames
C.ResolveUIFont = ResolveUIFont
C.GetCurrentFontPath = GetCurrentFontPath
