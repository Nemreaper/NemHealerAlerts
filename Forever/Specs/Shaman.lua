local NHA = _G.NemHealerAlerts
if not (NHA and NHA.Forever) then return end

local RIPTIDE = { 408521, 1239242, 1239243 }  -- SpellID ranks 1-3

-- Display values mirror Specs\ShamanRestoration.lua.
NHA.Forever.NewHealerSpec({
    key = "SHAMAN_FOREVER", class = "SHAMAN", specID = 1489, specName = "Forever Shaman Healer",
    alerts = {
        {
            key = "rt", kind = "ready", name = "Riptide", ranks = RIPTIDE,
            node = 104724, entry = 129384, cooldown = 8,  -- TalentID, EntryID; Dec 15 Forever tuning (was 12s)
            sound = "Shaman: Riptide", priority = NHA.VOICE_PRIO_CRITICAL, rank = 1, yOffset = 50,
            color = { r = 0.133, g = 0.827, b = 0.902 },  -- #22D3E6
        },
    },
})
