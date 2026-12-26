local _, ns = ...
local NHA = _G.NemHealerAlerts
if not NHA then return end

local C = ns._core
local L = ns.L
local VOICE_CLIP_DURATIONS = ns.VoiceDurations or {}
local pairs, ipairs = pairs, ipairs
local math_max, math_min = math.max, math.min
local function GetTime() return NHA.GetTime() end
local IsAccessible = C.IsAccessible
local SafeCall = NHA.SafeCall
local NHA_MEDIA = C.NHA_MEDIA
local NHA_FOREVER_MEDIA = C.NHA_FOREVER_MEDIA
local GetSoundPath = C.GetSoundPath
local coreState = C.coreState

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

local clipDurationCache = {}
local clipDurationLocale = nil

local function GetVoiceClipDuration(path, locale)
    local effectiveLocale = locale or (L.GetLocale and L:GetLocale()) or "enUS"
    if type(path) == "string" then
        if effectiveLocale ~= clipDurationLocale then
            wipe(clipDurationCache)
            clipDurationLocale = effectiveLocale
        end
        local cached = clipDurationCache[path]
        if cached ~= nil then return cached end
    end
    local dur
    if type(path) == "string" then
        local normalized = path:find("/", 1, true) and path:gsub("/", "\\") or path
        if normalized:find("\\", 1, true) and normalized:sub(1, #NHA_MEDIA) ~= NHA_MEDIA
            and normalized:sub(1, #NHA_FOREVER_MEDIA) ~= NHA_FOREVER_MEDIA then
            dur = VOICE_CUE_DURATION_GUESS
        end
    end
    if not dur then
        local filename = type(path) == "string" and path:match("([^/\\]+)$")
        local localized = VOICE_CLIP_DURATIONS[effectiveLocale]
        local english = VOICE_CLIP_DURATIONS.enUS or VOICE_CLIP_DURATIONS
        dur = (filename and localized and localized[filename])
            or (filename and english and english[filename])
            or (filename and EFFECT_DURATIONS[filename])
            or VOICE_CUE_DURATION_GUESS
    end
    if type(path) == "string" then
        clipDurationCache[path] = dur
    end
    return dur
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

local episodePool = {}
local episodePoolN = 0

local function AcquireEpisode()
    if episodePoolN > 0 then
        local ep = episodePool[episodePoolN]
        episodePool[episodePoolN] = nil
        episodePoolN = episodePoolN - 1
        return ep
    end
    return {}
end

local function ReleaseEpisode(episodes, key)
    local ep = episodes[key]
    if ep then
        episodes[key] = nil
        ep.pending = nil
        ep.announced = nil
        ep.pullMuted = nil
        ep.epoch = nil
        ep.actionable = nil
        episodePoolN = episodePoolN + 1
        episodePool[episodePoolN] = ep
    end
end

local function ReleaseAllEpisodes(episodes)
    for key in pairs(episodes) do
        ReleaseEpisode(episodes, key)
    end
end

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
    generation      = 0,
    _wakeGen        = nil,
    _wakeMod        = nil,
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

function VoiceCoord.IsSoloWorldMuted()
    local db = NHA.db
    if not db or db.muteVoiceInSoloWorld ~= true then return false end
    local inInstFn = rawget(_G, "IsInInstance")
    local inGrpFn = rawget(_G, "IsInGroup")
    local inRaidFn = rawget(_G, "IsInRaid")
    if type(inInstFn) ~= "function" or type(inGrpFn) ~= "function" or type(inRaidFn) ~= "function" then
        return false
    end
    local okInst, inInst = pcall(inInstFn)
    local okGrp, inGrp = pcall(inGrpFn)
    local okRaid, inRaid = pcall(inRaidFn)
    if not okInst or not okGrp or not okRaid then return false end
    return IsAccessible(inInst) and inInst == false
        and IsAccessible(inGrp) and inGrp == false
        and IsAccessible(inRaid) and inRaid == false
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
            local alreadyReady = mod.state[alert._activeKey or (key .. "Active")] == true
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
local function _moduleAllowsAlertSound(alertKey, alert)
    local mod = NHA.activeModule
    if not mod or not mod.CanPlayAlertSound then return true end
    local label = alert and alert._canPlayLabel
    if not label then
        label = "CanPlayAlertSound:" .. tostring(alertKey)
        if alert then alert._canPlayLabel = label end
    end
    local ok, allowed = SafeCall(label, mod.CanPlayAlertSound, mod, alertKey)
    if not ok then return false end
    return allowed ~= false
end

local function _moduleAlertSoundPlayed(alertKey, alert)
    local mod = NHA.activeModule
    if not mod or not mod.OnAlertSoundPlayed then return end
    local label = alert and alert._playedLabel
    if not label then
        label = "OnAlertSoundPlayed:" .. tostring(alertKey)
        if alert then alert._playedLabel = label end
    end
    SafeCall(label, mod.OnAlertSoundPlayed, mod, alertKey)
end

local function _playAlertSoundNow(db, alertKey, rank, alert)
    if not alert then
        local mod = NHA.activeModule
        alert = mod and mod._alertByKey and mod._alertByKey[alertKey]
    end
    local enabledKey = (alert and alert._soundEnabledKey) or (alertKey .. "SoundEnabled")
    local nameKey    = (alert and alert._soundNameKey) or (alertKey .. "SoundName")
    if not db[enabledKey] then
        if NHA.Diag then NHA.Diag:Log("snd", "%s suppressed (sound disabled)", tostring(alertKey)) end
        return false
    end
    if not _moduleAllowsAlertSound(alertKey, alert) then
        if NHA.Diag then NHA.Diag:Log("snd", "%s suppressed (audio epoch already announced)", tostring(alertKey)) end
        return false
    end
    local soundName = db[nameKey]
    local path = GetSoundPath(soundName)
    if not path then
        if NHA.Diag then NHA.Diag:Log("snd", "%s no path for '%s'", tostring(alertKey), tostring(soundName)) end
        return false
    end
    if NHA.Diag then NHA.Diag:Log("snd", "%s plays '%s'", tostring(alertKey), tostring(soundName)) end
    if _voiceIsCueName(soundName) and (db.voiceEnabled == false or VoiceCoord.IsSoloWorldMuted()) then return false end
    local played, deadline = _voiceTryPlay(path, alertKey, _voicePriorityFor(alertKey), rank)
    if played then _moduleAlertSoundPlayed(alertKey, alert) end
    return played, deadline
end

function NHA:PlayAlertSound(alertKey)
    local db = self.db
    if not db or not db.enabled or not self.activeModule or coreState.dead or coreState.testMode or coreState.exiting then return false end
    -- Record intent while evaluating; only the successful current result may dispatch.
    if voiceDefer.armed then
        voiceDefer.asked[alertKey] = true
        if NHA.Diag then NHA.Diag:Log("snd", "%s deferred (single alert mode)", tostring(alertKey)) end
        return
    end
    return _playAlertSoundNow(db, alertKey, nil)
end


local function CancelVoiceWake()
    if voiceDefer.wake then voiceDefer.wake:Cancel(); voiceDefer.wake = nil end
    voiceDefer.wakeAt = nil
    voiceDefer._wakeGen = nil
    voiceDefer._wakeMod = nil
    voiceDefer.generation = (voiceDefer.generation or 0) + 1
end

local function TeardownGameplayAudio()
    CancelVoiceWake()
    voiceDefer.allowed = false
    voiceDefer.tieBreakYielded = false
    ReleaseAllEpisodes(voiceDefer.episodes)
    wipe(voiceDefer.asked)
    wipe(voiceDefer.pullMuted)
    wipe(VoiceCoord.tieBreakYielded)
    _voiceStopCurrent()
end

NHA._voiceState = voice
NHA._coreState = coreState
NHA._voiceStopCurrent = _voiceStopCurrent
function NHA._ResetAudioAndCoreForTest(opts)
    local function copyShallow(src)
        local out = {}
        for k, v in pairs(src) do out[k] = v end
        return out
    end
    local function restoreInto(dst, src)
        for k in pairs(dst) do dst[k] = nil end
        for k, v in pairs(src) do dst[k] = v end
    end
    local function copyEpisodes(src)
        local out = {}
        for k, v in pairs(src) do
            out[k] = type(v) == "table" and copyShallow(v) or v
        end
        return out
    end
    local snapshot = {
        restore = true,
        voice = copyShallow(voice),
        perAlertLast = copyShallow(voice.perAlertLast),
        voiceDefer = copyShallow(voiceDefer),
        asked = copyShallow(voiceDefer.asked),
        episodes = copyEpisodes(voiceDefer.episodes),
        pullMuted = copyShallow(voiceDefer.pullMuted),
        reservations = copyShallow(VoiceCoord.reservations),
        tieBreakYielded = copyShallow(VoiceCoord.tieBreakYielded),
        coreState = copyShallow(coreState),
        evaluatePending = C.GetEvaluatePending(),
        evaluateGeneration = C.GetEvaluateGeneration(),
    }
    wipe(episodePool)
    episodePoolN = 0
    if type(opts) == "table" and opts.restore then
        restoreInto(voice, opts.voice or {})
        voice.perAlertLast = copyShallow(opts.perAlertLast or {})
        restoreInto(voiceDefer, opts.voiceDefer or {})
        voiceDefer.asked = copyShallow(opts.asked or {})
        voiceDefer.episodes = copyEpisodes(opts.episodes or {})
        voiceDefer.pullMuted = copyShallow(opts.pullMuted or {})
        restoreInto(VoiceCoord.reservations, opts.reservations or {})
        restoreInto(VoiceCoord.tieBreakYielded, opts.tieBreakYielded or {})
        restoreInto(coreState, opts.coreState or {})
        C.SetSchedulerState(opts.evaluatePending == true, opts.evaluateGeneration)
        return snapshot
    end
    CancelVoiceWake()
    if coreState.ownerWake then coreState.ownerWake:Cancel(); coreState.ownerWake = nil end
    voice.handle = nil
    voice.stopAttempted = false
    voice.priority = 0
    voice.rank = nil
    voice.expectedEnd = 0
    voice.lastEnd = 0
    voice.combatStart = 0
    voice.combatStartUsed = false
    wipe(voice.perAlertLast)
    voice.lastStart = nil
    voice.generation = 0
    voiceDefer.armed = false
    wipe(voiceDefer.asked)
    voiceDefer.lastWinner = nil
    wipe(voiceDefer.episodes)
    wipe(voiceDefer.pullMuted)
    voiceDefer.allowed = false
    voiceDefer.tieBreakYielded = false
    wipe(VoiceCoord.reservations)
    wipe(VoiceCoord.tieBreakYielded)
    coreState.dead = false
    coreState.lifeRecoveryPending = false
    coreState.exiting = false
    coreState.testMode = false
    coreState.testTicker = nil
    coreState.singleActive = false
    coreState.displayKey = nil
    coreState.ownerKey = nil
    coreState.suspendedUntil = nil
    NHA._ResetSchedulerForTest()
    return snapshot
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
            and mod.state[alert._activeKey or (key .. "Active")] == true
            and db[alert._enabledKey or (key .. "Enabled")]
            and db[alert._soundEnabledKey or (key .. "SoundEnabled")]
            and (not db.singleAlertMode or key == coreState.displayKey) then
            local soundName = db[alert._soundNameKey or (key .. "SoundName")]
            if GetSoundPath(soundName)
                and not (_voiceIsCueName(soundName) and (db.voiceEnabled == false or VoiceCoord.IsSoloWorldMuted()))
                and _moduleAllowsAlertSound(key, alert) then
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

local DrainPendingVoice

local function VoiceWakeCallback()
    if voiceDefer._wakeGen ~= voiceDefer.generation or NHA.activeModule ~= voiceDefer._wakeMod then return end
    DrainPendingVoice()
end

DrainPendingVoice = function()
    CancelVoiceWake()
    local db, mod = NHA.db, NHA.activeModule
    if not voiceDefer.allowed or not db or not db.enabled or not mod or coreState.dead or coreState.testMode then return end
    local earliest
    for _, alert in ipairs(_voiceOrderedAlerts(mod)) do
        local key, episode = alert.key, voiceDefer.episodes[alert.key]
        if episode and episode.pending and not episode.announced and episode.actionable
            and mod.state[alert._activeKey or (key .. "Active")] == true
            and db[alert._enabledKey or (key .. "Enabled")]
            and (not db.singleAlertMode or key == coreState.displayKey) then
            local played, deadline = _playAlertSoundNow(db, key, db.singleAlertMode and alert.rank or nil, alert)
            if played then episode.announced, episode.pending = true, false
            elseif deadline and (not earliest or deadline < earliest) then earliest = deadline end
        end
    end
    if earliest then
        voiceDefer._wakeGen = voiceDefer.generation
        voiceDefer._wakeMod = mod
        voiceDefer.wakeAt = earliest
        voiceDefer.wake = C_Timer.NewTimer(math_max(0, earliest - GetTime()), VoiceWakeCallback)
    end
end

local function FlushDeferredVoice(winnerKey, winnerRank)
    local db, mod = NHA.db, NHA.activeModule
    if not db or not mod then return end
    local episodes, asked, pullMuted = voiceDefer.episodes, voiceDefer.asked, voiceDefer.pullMuted
    for _, alert in ipairs(mod.alerts) do
        local key = alert.key
        local ready = mod.state[alert._evidenceKey or (key .. "Evidence")]
        local epoch
        if mod.GetAlertSoundEpoch then
            local ok, value = SafeCall("GetAlertSoundEpoch", mod.GetAlertSoundEpoch, mod, key)
            if ok and IsAccessible(value) and (type(value) == "number" or type(value) == "string") then epoch = value end
        end
        local prior = episodes[key]
        local newEpoch = prior and prior.epoch ~= epoch
        if newEpoch then
            ReleaseEpisode(episodes, key)
            pullMuted[key] = nil
        end
        if mod.state[alert._activeKey or (key .. "Active")] then ready = true end
        if not db[alert._enabledKey or (key .. "Enabled")] then ready = false end
        if ready == false then
            ReleaseEpisode(episodes, key)
            pullMuted[key] = nil
        else
            local episode = episodes[key]
            if ready == true and not episode then
                episode = AcquireEpisode()
                if pullMuted[key] and not newEpoch then
                    episode.pending = false
                    episode.announced = true
                    episode.pullMuted = true
                    episode.epoch = epoch
                    episode.actionable = nil
                    pullMuted[key] = nil
                else
                    episode.pending = newEpoch or db.singleAlertMode or asked[key] == true
                    episode.announced = nil
                    episode.pullMuted = nil
                    episode.epoch = epoch
                    episode.actionable = nil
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


C.VOICE_PRIO_LOW = VOICE_PRIO_LOW
C.VOICE_PRIO_NORMAL = VOICE_PRIO_NORMAL
C.VOICE_PRIO_HIGH = VOICE_PRIO_HIGH
C.VOICE_PRIO_CRITICAL = VOICE_PRIO_CRITICAL
C.voiceDefer = voiceDefer
C.CancelVoiceWake = CancelVoiceWake
C.TeardownGameplayAudio = TeardownGameplayAudio
C.DrainPendingVoice = DrainPendingVoice
C.FlushDeferredVoice = FlushDeferredVoice
