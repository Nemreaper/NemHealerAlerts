local NHA = _G.NemHealerAlerts
if not (NHA and NHA.Forever) then return end

local SWIFTMEND   = { 18562 }                     -- SpellID
local WILD_GROWTH = { 408120, 1238214, 1238215 }  -- SpellID ranks 1-3

-- Display values mirror Specs\DruidRestoration.lua; Swiftmend outranks Wild Growth there too.
NHA.Forever.NewHealerSpec({
    key = "DRUID_FOREVER", class = "DRUID", specID = 1484, specName = "Forever Druid Healer",
    alerts = {
        {
            key = "swiftmend", kind = "ready", name = "Swiftmend", ranks = SWIFTMEND,
            node = 104912, entry = 129572, cooldown = 15,  -- TalentID, EntryID
            sound = "Druid: Swiftmend", priority = NHA.VOICE_PRIO_HIGH, rank = 3, yOffset = 0,
            color = { r = 0.282, g = 0.396, b = 0.510 },       -- #485F82
            savedColor = { r = 0.439, g = 0.580, b = 0.722 },  -- #7094B8
        },
        {
            key = "wg", kind = "ready", name = "Wild Growth", ranks = WILD_GROWTH,
            node = 104910, entry = 129570, cooldown = 6,   -- TalentID, EntryID
            sound = "Druid: Wild Growth", priority = NHA.VOICE_PRIO_LOW, rank = 6, yOffset = -25,
            color = { r = 0.651, g = 0.886, b = 0.180 },       -- #A6E22E
            savedColor = { r = 0.714, g = 1.0, b = 0.0 },      -- #B6FF00
        },
    },
})
