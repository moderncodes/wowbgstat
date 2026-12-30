local _, T = ...

-- Flavor switch. Retail (Midnight, 12.x) hides live combat data from addons,
-- so BgStat_Mainline.toc loads Scoreboard_Retail.lua + Core_Retail.lua in place
-- of CombatLog / Scoreboard / SpecScanner / Nameplates / Core.
--
-- WoW Forever (1.60.x, game type "camelot") is built on the 12.1.5 engine and
-- carries the same addon restrictions, so BgStat_Forever.toc loads the same
-- files plus SpecScanner_Forever.lua (its scoreboard has no spec), and
-- Forever counts as retail here. Its project id is its own
-- (WOW_PROJECT_CAMELOT = 18), not WOW_PROJECT_MAINLINE.
-- Sources: https://warcraft.wiki.gg/wiki/TOC_format (camelot/forever game type),
--   github.com/ericosg/wow-forever-addons kb/01-forever-essentials.md (id 18,
--   observed on builds 71091 and 71619).
T.is_forever = (WOW_PROJECT_CAMELOT ~= nil and WOW_PROJECT_ID == WOW_PROJECT_CAMELOT)
T.is_retail  = (WOW_PROJECT_ID == WOW_PROJECT_MAINLINE) or T.is_forever

-- Own character name. Every module goes through this one accessor so retail
-- can serve a cached copy (see Core_Retail.lua) instead of calling UnitName
-- inside a PvP match.
function T.me() return UnitName("player") end

local res = "Interface\\AddOns\\BgStat\\Res\\"

-- KB sounds. One picked at random per killing blow.
T.kb_sounds = {
    res.."BarelyFelt.mp3",    res.."CorpseRun.mp3",  res.."Deleted.mp3",
    res.."Deprioritized.mp3", res.."ForFree.mp3",    res.."KillLogged.mp3",
    res.."ResTimer.mp3",      res.."SitDown.mp3",    res.."ThePile.mp3",
}

-- Killing-blow voice lines. Set false here (or via /bgstat config) to
-- silence them without touching the rest of the addon.
T.kb_sound_enabled = true

T.bg_zones = {
    ["Warsong Gulch"]    = "WSG",
    ["Arathi Basin"]     = "AB",
    ["Alterac Valley"]   = "AV",
    ["Eye of the Storm"] = "EotS",
    -- Retail-only maps. Unlisted zones fall back to their full name.
    ["Twin Peaks"]             = "TP",
    ["The Battle for Gilneas"] = "BfG",
    ["Silvershard Mines"]      = "SSM",
    ["Temple of Kotmogu"]      = "ToK",
    ["Deepwind Gorge"]         = "DWG",
    ["Seething Shore"]         = "SS",
    ["Deephaul Ravine"]        = "DHR",
    ["Isle of Conquest"]       = "IoC",
    ["Wintergrasp"]            = "WG",
    ["Ashran"]                 = "Ashran",
}

T.max_history           = 100
T.send_to_chat_cooldown = 60
-- Spec auto-scanner toggle. Set to false here to disable scanning entirely.
T.spec_scan_enabled = true

-- When true, BgStat disables WoW's "I'm out of range" / "I'm too far away"
-- voice lines (the Sound_EnableErrorSpeech CVar) on addon load and never
-- re-enables it. This affects ALL sources of error speech, not just inspect:
-- your own out-of-range casts, follow attempts, trade attempts, etc.
T.disable_error_speech = true

-- Nameplate rank badges.
T.nameplate_friendly = false   -- WoW's friendly nameplates are off by default
T.nameplate_enemy    = true

-- "global"  = rank every player in the BG together
-- "faction" = rank each team separately
T.rank_scope = "global"

-- Class -> talent tree index -> tree name. Shared by the spec scanners.
T.spec_names = {
    DRUID   = { "Balance",       "Feral",         "Restoration" },
    HUNTER  = { "Beast Mastery", "Marksmanship",  "Survival"    },
    MAGE    = { "Arcane",        "Fire",          "Frost"       },
    PALADIN = { "Holy",          "Protection",    "Retribution" },
    PRIEST  = { "Discipline",    "Holy",          "Shadow"      },
    ROGUE   = { "Assassination", "Combat",        "Subtlety"    },
    SHAMAN  = { "Elemental",     "Enhancement",   "Restoration" },
    WARLOCK = { "Affliction",    "Demonology",    "Destruction" },
    WARRIOR = { "Arms",          "Fury",          "Protection"  },
}