local addon_name, T = ...

local frame = CreateFrame("Frame", "BgStatCore", UIParent)

local in_bg           = false
local current_zone    = nil
local winner          = nil   -- PVP_MATCH_COMPLETE payload; nil while the match runs
local saved_match_ref = nil
local refresh_until   = 0

-- ============================================================================
-- Options that have nothing to drive on retail: no inspect scanner, no
-- nameplate badges (UnitName on a player unit is secret in PvP, so a nameplate
-- can't be joined to a scoreboard row), no live ranks, no killing-blow voice
-- lines (see "Killing blows" below).
-- ============================================================================
for _, key in ipairs({
    "spec_scan_enabled", "kb_sound_enabled", "disable_error_speech",
    "nameplates_header", "nameplate_friendly", "nameplate_enemy", "rank_scope",
}) do T.options.args[key] = nil end

-- ============================================================================
-- Identity. UnitName is SecretWhenUnitNameIdentityRestricted and UnitGUID is
-- SecretWhenUnitIdentityRestricted (12.1 UnitDocumentation.lua), so neither is
-- read inside a match. Both are cached at login; the per-character
-- SavedVariables copy covers a /reload in the middle of a BG.
-- ============================================================================
local my_name

function T.me() return my_name end

local function cache_identity()
    BgStatUI = BgStatUI or {}
    local name, guid = UnitName("player"), UnitGUID("player")
    if hasanysecretvalues(name, guid) then
        name, guid = BgStatUI.character, BgStatUI.guid
    end
    my_name, T.my_guid = name, guid
    BgStatUI.character, BgStatUI.guid = name, guid
end

-- ============================================================================
-- Killing blows: not tracked on retail. PARTY_KILL fires for every kill by a
-- raid member, and both GUIDs are secret for the whole match (verified
-- in-game 2026-10-02: 6 events, all secret, in a match with 2 own KBs), so
-- neither "was it mine" nor "who died" can be read. The KB count per match
-- still comes from the scoreboard.
-- ============================================================================

-- ============================================================================
-- BG lifecycle
-- ============================================================================
local function bg_state()
    local in_instance, instance_type = IsInInstance()
    if not in_instance or instance_type ~= "pvp" then return false, nil end
    local name = GetInstanceInfo()
    return true, name or "Unknown BG"
end

local function on_match_start(zone)
    in_bg, current_zone = true, zone
    winner, saved_match_ref, refresh_until = nil, nil, 0
    T.store.reset()
    DEFAULT_CHAT_FRAME:AddMessage(string.format(
        "|cff00d606BgStat:|r tracking %s", zone))
end

-- Leaving before the match completes saves nothing: the scoreboard never
-- left its secret state, so there are no numbers to record.
local function on_leave()
    if winner ~= nil and not saved_match_ref then
        DEFAULT_CHAT_FRAME:AddMessage(
            "|cff00d606BgStat:|r the scoreboard never unlocked -- match not saved")
    end
    in_bg, winner, saved_match_ref = false, nil, nil
end

-- Runs on every UPDATE_BATTLEFIELD_SCORE once the match is complete. The
-- first successful read saves the match; reads during the following 30s fold
-- late credits (win bonus, last-second HKs) into the saved rows.
local function snapshot()
    if not T.scoreboard.read() then return end

    if not saved_match_ref then
        local mine = T.store.get_player(T.me())
        T.history.save_current(current_zone, mine and mine.honor or 0, nil, winner)
        saved_match_ref = BgStatDB.matches[#BgStatDB.matches]
        refresh_until   = GetTime() + 30
        T.ui.show(1)
        C_Timer.After(1, function() T.report.send_end_of_match() end)
        return
    end

    if GetTime() > refresh_until then return end
    for name, p in pairs(T.store.get_all_players()) do
        local sp = saved_match_ref.players[name]
        if sp then
            sp.kills,  sp.deaths,  sp.honorable_kills = p.kills,  p.deaths,  p.honorable_kills
            sp.damage, sp.healing, sp.honor           = p.damage, p.healing, p.honor
        end
    end
    local mine = saved_match_ref.players[T.me()]
    if mine then saved_match_ref.honor_delta = mine.honor end
    T.ui.refresh_active()
end

frame:SetScript("OnEvent", function(self, event, ...)
    if event == "ADDON_LOADED" then
        if (...) == addon_name then
            T.history.init()
            T.options.init()
        end

    elseif event == "PLAYER_LOGIN" then
        cache_identity()

    elseif event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA" then
        local is_bg, zone = bg_state()
        if is_bg and not in_bg then on_match_start(zone)
        elseif not is_bg and in_bg then on_leave() end

    elseif event == "PVP_MATCH_COMPLETE" then
        if in_bg then
            winner = ...
            RequestBattlefieldScoreData()
        end

    elseif event == "ADDON_RESTRICTION_STATE_CHANGED" then
        -- The PvPMatch restriction ("active and incomplete PvP match") drops
        -- when the match completes. Ask for a fresh scoreboard the moment it
        -- does; the reply arrives as UPDATE_BATTLEFIELD_SCORE with plain values.
        local kind, state = ...
        if in_bg and winner ~= nil
           and kind  == Enum.AddOnRestrictionType.PvPMatch
           and state == Enum.AddOnRestrictionState.Inactive then
            RequestBattlefieldScoreData()
        end

    elseif event == "UPDATE_BATTLEFIELD_SCORE" then
        if in_bg and winner ~= nil then snapshot() end
    end
end)

for _, e in ipairs({
    "ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA",
    "PVP_MATCH_COMPLETE", "ADDON_RESTRICTION_STATE_CHANGED",
    "UPDATE_BATTLEFIELD_SCORE",
}) do frame:RegisterEvent(e) end

-- ==== DEBUG: killing blow recap probe (remove after diagnosis) ====
local OVERALL = Enum.DamageMeterSessionType.Overall

local function s(v)
    if issecretvalue(v) then return "<secret>" end
    return tostring(v)
end

local function dbg_log(line)
    BgStatUI.dbg = BgStatUI.dbg or {}
    table.insert(BgStatUI.dbg, line)
end

local function dbg_try(label, fn)
    local ok, err = pcall(fn)
    if not ok then dbg_log(label .. " ERROR: " .. s(err)) end
end

local function dbg_probe(label)
    local mine = saved_match_ref and saved_match_ref.players[T.me()]
    dbg_log(string.format("== %s %s in_bg=%s combat=%s scoreboard_kb=%s",
        label, date("%H:%M:%S"), tostring(in_bg), tostring(InCombatLockdown()),
        tostring(mine and mine.kills)))

    dbg_try("deaths", function()
        local sources = C_DamageMeter.GetCombatSessionFromType(
            OVERALL, Enum.DamageMeterType.Deaths).combatSources

        local with_overkill, without_overkill, no_events, oldest = 0, 0, 0, nil
        for _, src in ipairs(sources) do
            local events = C_DeathRecap.GetRecapEvents(src.deathRecapID)
            local kb = events and events[1]
            if not kb then
                no_events = no_events + 1
                if no_events <= 3 then
                    dbg_log(string.format("  no_events class=%s display=%s recap=%s has_events=%s",
                        s(src.classFilename), s(src.sourceDisplayType), s(src.deathRecapID),
                        s(C_DeathRecap.HasRecapEvents(src.deathRecapID))))
                end
            else
                if not oldest or kb.timestamp < oldest then oldest = kb.timestamp end
                if bit.band(kb.sourceFlags or 0, 0x1) ~= 0 then
                    if (kb.overkill or -1) >= 0 then
                        with_overkill = with_overkill + 1
                    else
                        without_overkill = without_overkill + 1
                    end
                    dbg_log(string.format(
                        "  kb victim=%s class=%s display=%s by=%s guid_mine=%s flags=%s event=%s spell=%s (%s) amount=%s overkill=%s age_sec=%d",
                        s(kb.destName), s(src.classFilename), s(src.sourceDisplayType),
                        s(kb.sourceName), tostring(kb.sourceGUID == T.my_guid),
                        s(kb.sourceFlags), s(kb.event), s(kb.spellName), s(kb.spellId),
                        s(kb.amount), s(kb.overkill), math.floor(time() - kb.timestamp)))
                end
            end
        end
        dbg_log(string.format(
            "deaths=%d no_events=%d mine_with_overkill=%d mine_without_overkill=%d oldest_death_age_sec=%s",
            #sources, no_events, with_overkill, without_overkill,
            tostring(oldest and math.floor(time() - oldest))))
    end)
end

local dbg_frame = CreateFrame("Frame")
dbg_frame:RegisterEvent("PVP_MATCH_COMPLETE")
dbg_frame:SetScript("OnEvent", function()
    C_Timer.NewTicker(5, function(ticker)
        if InCombatLockdown() or not saved_match_ref then return end
        ticker:Cancel()
        dbg_probe("auto")
    end, 12)
end)

local dbg_win
local function show_dbg(text)
    if not dbg_win then
        dbg_win = CreateFrame("Frame", nil, UIParent, "BasicFrameTemplateWithInset")
        dbg_win:SetSize(700, 400)
        dbg_win:SetPoint("CENTER")
        dbg_win:SetFrameStrata("DIALOG")
        local scroll = CreateFrame("ScrollFrame", nil, dbg_win, "UIPanelScrollFrameTemplate")
        scroll:SetPoint("TOPLEFT", 10, -30)
        scroll:SetPoint("BOTTOMRIGHT", -30, 10)
        local eb = CreateFrame("EditBox", nil, scroll)
        eb:SetMultiLine(true)
        eb:SetFontObject(ChatFontNormal)
        eb:SetWidth(650)
        eb:SetAutoFocus(false)
        eb:SetScript("OnEscapePressed", function() dbg_win:Hide() end)
        scroll:SetScrollChild(eb)
        dbg_win.eb = eb
    end
    dbg_win.eb:SetText(text)
    dbg_win:Show()
    dbg_win.eb:SetFocus()
    dbg_win.eb:HighlightText()
end

SLASH_BGSDBG1 = "/bgsdbg"
SlashCmdList.BGSDBG = function(msg)
    if msg == "clear" then BgStatUI.dbg = nil return end
    if msg == "probe" then dbg_probe("manual") end
    show_dbg(table.concat(BgStatUI.dbg or {}, "\n"))
end