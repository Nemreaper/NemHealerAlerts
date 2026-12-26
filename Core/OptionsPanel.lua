local ADDON_NAME, ns = ...
local NHA = _G.NemHealerAlerts
if not NHA then return end

local C = ns._core
local L = ns.L
local ipairs = ipairs
local math_floor, math_max, math_min = math.floor, math.max, math.min
local string_format = string.format
local CreateFrame = CreateFrame

local NHA_VERSION = C.NHA_VERSION
local NHA_MEDIA = C.NHA_MEDIA
local LSM = C.LSM
local BUNDLED_FONTS = C.BUNDLED_FONTS
local DEFAULT_FONT_NAME = C.DEFAULT_FONT_NAME
local SOUND_NAMES = C.SOUND_NAMES
local FONT_NAMES = C.FONT_NAMES
local CORE_DEFAULTS = C.CORE_DEFAULTS
local coreState = C.coreState
local VOICE_PRIO_LOW = C.VOICE_PRIO_LOW
local VOICE_PRIO_NORMAL = C.VOICE_PRIO_NORMAL
local VOICE_PRIO_HIGH = C.VOICE_PRIO_HIGH
local VOICE_PRIO_CRITICAL = C.VOICE_PRIO_CRITICAL

local Msg = NHA.Msg
local ClampAlertOffset = NHA.ClampAlertOffset
local ScheduleEvaluate = NHA.ScheduleEvaluate
local Evaluate = NHA.Evaluate
local GetClassTheme = C.GetClassTheme
local GetSoundPath = C.GetSoundPath
local IsTTSSound = C.IsTTSSound
local GetActiveClassVoicePrefix = C.GetActiveClassVoicePrefix
local SoundDisplayName = C.SoundDisplayName
local RefreshFontNames = C.RefreshFontNames
local ResolveUIFont = C.ResolveUIFont
local GetCurrentFontPath = C.GetCurrentFontPath
local GetAlertString = C.GetAlertString
local IsFullyImplemented = C.IsFullyImplemented
local ApplyHudFont = C.ApplyHudFont
local ApplyDisplaySettings = C.ApplyDisplaySettings
local ApplyFlashStyle = C.ApplyFlashStyle
local ResetBreathCache = C.ResetBreathCache
local SetLockState = C.SetLockState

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
        local hasFocus = type(focusLabel) == "string" and focusLabel ~= ""
        local summaryText = hasFocus
            and string_format("%s · %dpx · %s · %s",
                db.fontName or DEFAULT_FONT_NAME,
                fontSize, OutlineDisplayText(), FlashDisplayText())
            or string_format("%s · %s · %dpx · %s · %s",
                L["Live HUD"], db.fontName or DEFAULT_FONT_NAME,
                fontSize, OutlineDisplayText(), FlashDisplayText())
        preview:Update({
            fontPath   = fp,
            fontSize   = fontSize,
            fontFlags  = fontFlags,
            flash      = db.flash and true or false,
            flashStyle = db.flashStyle or "pulse",
            unlocked   = coreState.unlocked and true or false,
            focusLabel = focusLabel,
            focusedRow = previewAlertKey or (previewLines[1] and previewLines[1].key),
            summary    = summaryText,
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
    NHA._swQuickSingle = swQuickSingle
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

    local disableTownLbl = WhiteRowLabel(bb, L["Disable in Town / Rest Areas"], -39)
    local swDisableTown = panel:ToggleSwitch(bb, {
        get = function() return db.disableInTown == true end,
        set = function(v)
            db.disableInTown = v and true or false
            ScheduleEvaluate()
        end,
    })
    swDisableTown:SetPoint("TOPRIGHT", bb, "TOPRIGHT", -8, -38)
    disableTownLbl:SetPoint("RIGHT", swDisableTown, "LEFT", -12, 0)
    disableTownLbl:SetJustifyH("LEFT")
    NHA.swDisableTown = swDisableTown

    local behH = behCard:FitHeight(64)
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

    local muteSoloLbl = WhiteRowLabel(ab, L["Mute Voice in Solo World"], -69)
    local swMuteSolo = panel:ToggleSwitch(ab, {
        get = function() return db.muteVoiceInSoloWorld == true end,
        set = function(v) db.muteVoiceInSoloWorld = v and true or false end,
    })
    swMuteSolo:SetPoint("TOPRIGHT", ab, "TOPRIGHT", -8, -69)
    muteSoloLbl:SetPoint("RIGHT", swMuteSolo, "LEFT", -12, 0)
    muteSoloLbl:SetJustifyH("LEFT")

    NHA.swVoice = swVoice
    NHA.swPullMute = swPullMute
    NHA.swMuteSolo = swMuteSolo

    local CHANNELS = {
        { text = L["Master"],   value = "Master" },
        { text = L["Music"],    value = "Music" },
        { text = L["Effects"],  value = "SFX" },
        { text = L["Ambience"], value = "Ambience" },
        { text = L["Dialog"],   value = "Dialog" },
    }
    WhiteRowLabel(ab, L["Output Channel"], -101)
    local chanDD = panel:FlatDropdown(ab, {
        width  = 220,
        height = 24,
        items  = CHANNELS,
        get    = function() return db.soundChannel or "Master" end,
        set    = function(v) db.soundChannel = v end,
    })
    chanDD:SetPoint("TOPLEFT", ab, "TOPLEFT", CTRL_X, -97)
    local audH = audCard:FitHeight(124)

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
                local uc = rawget(_G, "UnitClass")
                local cls
                if uc then cls = select(2, uc("player")) end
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
        swDisableTown:Refresh()
        swVoice:Refresh()
        swPullMute:Refresh()
        swMuteSolo:Refresh()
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

