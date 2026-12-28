local _, T = ...

-- ==== DEBUG: WoW Forever battleground API probe (remove after diagnosis) ====
-- Loaded only by BgStat_Forever.toc. Core_Retail.lua was written against the
-- 12.1 client; this records what the Forever client actually does at the
-- points that code depends on, so the port is confirmed instead of assumed:
--   * do PVP_MATCH_COMPLETE / ADDON_RESTRICTION_STATE_CHANGED exist and fire,
--     and what do they carry
--   * which fields C_PvP.GetScoreInfo returns, and when they stop being secret
--   * what the winner value is, and from where
-- Play one battleground to the end, then type /bgsprobe and copy the window.
-- /bgsprobe clear wipes the log. The log lives in BgStatUI (per character).

local MAX_LINES = 400

local function s(v)
    if issecretvalue and issecretvalue(v) then return "<secret>" end
    return tostring(v)
end

local function log(line)
    BgStatUI = BgStatUI or {}
    BgStatUI.forever_probe = BgStatUI.forever_probe or {}
    local t = BgStatUI.forever_probe
    if #t < MAX_LINES then
        t[#t + 1] = date("%H:%M:%S") .. " " .. line
    end
end

local function join(...)
    local out = {}
    for i = 1, select("#", ...) do out[i] = s((select(i, ...))) end
    return #out > 0 and table.concat(out, ", ") or "(nothing)"
end

local function report(label, ok, ...)
    if ok then
        log(label .. " = " .. join(...))
    else
        log(label .. " ERROR: " .. join(...))
    end
end

-- Runs fn, logs "label = <results>" or the error. Nothing here may throw.
local function try(label, fn)
    report(label, pcall(fn))
end

local function exists(path)
    local v = _G
    for key in path:gmatch("[^%.]+") do
        if type(v) ~= "table" then return "nil" end
        v = v[key]
    end
    return type(v)
end

local function in_pvp()
    local ok, inside, kind = pcall(IsInInstance)
    return ok and inside and kind == "pvp"
end

local function dump_row(label, row)
    if type(row) ~= "table" then
        log(label .. " = " .. s(row))
        return
    end
    local keys = {}
    for k in pairs(row) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    local out = {}
    for _, k in ipairs(keys) do out[#out + 1] = k .. "=" .. s(row[k]) end
    log(label .. " { " .. table.concat(out, ", ") .. " }")
end

local function dump_scoreboard(reason)
    log("-- scoreboard (" .. reason .. ")")
    try("GetBattlefieldWinner", function() return GetBattlefieldWinner() end)
    try("C_PvP.GetActiveMatchWinner", function() return C_PvP.GetActiveMatchWinner() end)
    try("C_PvP.GetActiveMatchState", function() return C_PvP.GetActiveMatchState() end)
    try("PvPMatch restriction active", function()
        return C_RestrictedActions.IsAddOnRestrictionActive(Enum.AddOnRestrictionType.PvPMatch)
    end)
    try("GetInstanceInfo", function() return GetInstanceInfo() end)
    try("GetNumBattlefieldScores", function() return GetNumBattlefieldScores() end)
    try("GetBattlefieldScore(1)", function() return GetBattlefieldScore(1) end)

    local ok, err = pcall(function()
        dump_row("GetScoreInfo(1)", C_PvP.GetScoreInfo(1))

        local my_guid = UnitGUID("player")
        log("UnitGUID(player) secret=" .. tostring(issecretvalue(my_guid))
            .. " UnitName(player)=" .. s(UnitName("player")))
        if issecretvalue(my_guid) then my_guid = T.my_guid end

        for i = 1, GetNumBattlefieldScores() do
            local row = C_PvP.GetScoreInfo(i)
            if row and not issecretvalue(row.guid) and row.guid == my_guid then
                dump_row("own row #" .. i, row)
                return
            end
        end
        log("own row not found (guids secret, or no match)")
    end)
    if not ok then log("GetScoreInfo ERROR: " .. s(err)) end
end

-- One line per state change instead of one per UPDATE_BATTLEFIELD_SCORE.
local last_state

local function score_state()
    local ok, state = pcall(function()
        local row = C_PvP.GetScoreInfo(1)
        local winner = GetBattlefieldWinner()
        return "kb_secret=" .. tostring(row and issecretvalue(row.killingBlows))
            .. " winner=" .. s(winner)
    end)
    return ok and state or "error"
end

local frame = CreateFrame("Frame")
local registered, refused = {}, {}

for _, e in ipairs({
    "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD",
    "PVP_MATCH_ACTIVE", "PVP_MATCH_COMPLETE", "PVP_MATCH_INACTIVE",
    "PVP_MATCH_STATE_CHANGED", "ADDON_RESTRICTION_STATE_CHANGED",
    "UPDATE_BATTLEFIELD_SCORE", "UPDATE_BATTLEFIELD_STATUS",
}) do
    local ok, accepted = pcall(frame.RegisterEvent, frame, e)
    if ok and accepted ~= false then
        registered[#registered + 1] = e
    else
        refused[#refused + 1] = e
    end
end

frame:SetScript("OnEvent", function(_, event, ...)
    if event == "PLAYER_LOGIN" then
        log("== login build=" .. join(GetBuildInfo())
            .. " WOW_PROJECT_ID=" .. tostring(WOW_PROJECT_ID)
            .. " WOW_PROJECT_CAMELOT=" .. tostring(WOW_PROJECT_CAMELOT)
            .. " is_retail=" .. tostring(T.is_retail))
        log("events registered: " .. table.concat(registered, " "))
        log("events refused: " .. (#refused > 0 and table.concat(refused, " ") or "(none)"))
        local apis = {}
        for _, path in ipairs({
            "C_PvP.GetScoreInfo", "GetNumBattlefieldScores", "GetBattlefieldScore",
            "RequestBattlefieldScoreData", "GetBattlefieldWinner",
            "C_PvP.GetActiveMatchWinner", "C_PvP.GetActiveMatchState",
            "C_RestrictedActions.IsAddOnRestrictionActive",
            "Enum.AddOnRestrictionType.PvPMatch", "Enum.AddOnRestrictionState.Inactive",
            "issecretvalue", "hasanysecretvalues",
            "C_ChatInfo.SendChatMessage", "C_CurrencyInfo.GetCurrencyInfo",
            "C_DamageMeter.GetCombatSessionFromType", "C_DeathRecap.GetRecapEvents",
        }) do apis[#apis + 1] = path .. ":" .. exists(path) end
        log("apis: " .. table.concat(apis, " "))
        return
    end

    if not in_pvp() then last_state = nil return end

    if event == "UPDATE_BATTLEFIELD_SCORE" then
        local state = score_state()
        if state == last_state then return end
        last_state = state
        log("UPDATE_BATTLEFIELD_SCORE " .. state)
        dump_scoreboard("state change")
        return
    end

    log(event .. " (" .. join(...) .. ")")

    if event == "PVP_MATCH_COMPLETE" or event == "PLAYER_ENTERING_WORLD" then
        dump_scoreboard(event)
        try("honor currency 1792", function()
            return C_CurrencyInfo.GetCurrencyInfo(1792).quantity
        end)
    end
end)

local win
local function show(text)
    if not win then
        win = CreateFrame("Frame", nil, UIParent, "BasicFrameTemplateWithInset")
        win:SetSize(800, 500)
        win:SetPoint("CENTER")
        win:SetFrameStrata("DIALOG")
        win:SetMovable(true)
        win:EnableMouse(true)
        win:RegisterForDrag("LeftButton")
        win:SetScript("OnDragStart", win.StartMoving)
        win:SetScript("OnDragStop", win.StopMovingOrSizing)
        local scroll = CreateFrame("ScrollFrame", nil, win, "UIPanelScrollFrameTemplate")
        scroll:SetPoint("TOPLEFT", 10, -30)
        scroll:SetPoint("BOTTOMRIGHT", -30, 10)
        local eb = CreateFrame("EditBox", nil, scroll)
        eb:SetMultiLine(true)
        eb:SetFontObject(ChatFontNormal)
        eb:SetWidth(760)
        eb:SetAutoFocus(false)
        eb:SetScript("OnEscapePressed", function() win:Hide() end)
        scroll:SetScrollChild(eb)
        win.eb = eb
    end
    win.eb:SetText(text)
    win:Show()
    win.eb:SetFocus()
    win.eb:HighlightText()
end

SLASH_BGSPROBE1 = "/bgsprobe"
SlashCmdList.BGSPROBE = function(msg)
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    if msg == "clear" then
        BgStatUI.forever_probe = nil
        return
    end
    if msg == "now" then dump_scoreboard("manual") end
    show(table.concat(BgStatUI.forever_probe or { "(empty)" }, "\n"))
end
