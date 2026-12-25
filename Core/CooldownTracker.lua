local _, ns = ...
local NHA = _G.NemHealerAlerts
if not NHA then return end

local C = ns._core
local pairs = pairs
local math_max = math.max
local function GetTime() return NHA.GetTime() end
local function issecretvalue(value) return NHA.issecretvalue(value) end
local IsAccessible = C.IsAccessible
local IndexField = C.IndexField

-- =============================================================
-- Shared Cooldown Tracker
-- =============================================================
NHA.CooldownTracker = NHA.CooldownTracker or {}

do
    local CT = NHA.CooldownTracker
    local AMBIGUOUS_COOLDOWN_MAX = 2
    CT.activeSet, CT.wakeAt, CT.wakeGeneration = nil, nil, 0
    CT._cooldownScopeBuf = CT._cooldownScopeBuf or {}

    local traceHook
    function CT.SetTraceHook(fn)
        traceHook = type(fn) == "function" and fn or nil
    end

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
        if traceHook then
            traceHook("cooldown-read", spellID, ok, info)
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
            if traceHook then
                traceHook("scope", tracker.spellID, relevant, qualified)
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

