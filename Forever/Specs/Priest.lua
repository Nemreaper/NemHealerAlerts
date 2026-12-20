local NHA = _G.NemHealerAlerts
if not (NHA and NHA.Forever) then return end

local PRAYER_OF_MENDING = { 401859, 1240826, 1240827 }           -- SpellID ranks 1-3
local PENANCE           = { 402174, 1240720, 1240721, 1316995 }  -- SpellID ranks 1-4

-- Display values mirror Specs\PriestHoly.lua (Prayer of Mending) and Specs\PriestDiscipline.lua (Penance).
NHA.Forever.NewHealerSpec({
    key = "PRIEST_FOREVER", class = "PRIEST", specID = 1487, specName = "Forever Priest Healer",
    alerts = {
        {
            key = "pom", kind = "ready", name = "Prayer of Mending", ranks = PRAYER_OF_MENDING,
            node = 105851, entry = 130580, cooldown = 10,  -- TalentID, EntryID
            sound = "Priest: Prayer of Mending", priority = NHA.VOICE_PRIO_NORMAL, rank = 1, yOffset = 60,
            color = { r = 1.000, g = 0.961, b = 0.000 },  -- #FFF500
        },
        {
            key = "pen", kind = "ready", name = "Penance", ranks = PENANCE,
            node = 105834, entry = 130563, cooldown = 12,  -- TalentID, EntryID
            sound = "Priest: Penance", priority = NHA.VOICE_PRIO_NORMAL, rank = 3, yOffset = 0,
            color = { r = 0.055, g = 1.000, b = 0.973 },  -- #0EFFF8
        },
    },
})
