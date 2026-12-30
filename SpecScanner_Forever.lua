local _, T = ...

local mod = {}
T.spec_scanner = mod

-- Forever's scoreboard has no spec (talentSpec is the class name), so the
-- spec is the talent tree with the most points, read through inspect.
-- spec_tab holds the tree index (1-3), as on Anniversary.
T.spec_name = function(class_token, tab)
    local list = T.spec_names[class_token]
    return list and list[tab]
end

-- Forever keeps a class's three talent trees side by side in one C_Traits
-- tree. Node posX bands seen in-game (2026-12-28, hunter/paladin/warrior):
-- 1020-2820, 5020-6820, 9080-10880.
local function tree_of(pos_x)
    if pos_x < 4000 then return 1 end
    if pos_x < 8000 then return 2 end
    return 3
end

local function dominant_tree(config_id)
    local config = C_Traits.GetConfigInfo(config_id)
    local points = { 0, 0, 0 }
    for _, node_id in ipairs(C_Traits.GetTreeNodes(config.treeIDs[1])) do
        local node = C_Traits.GetNodeInfo(config_id, node_id)
        local tab = tree_of(node.posX)
        points[tab] = points[tab] + node.activeRank
    end

    local best_tab, best_points = nil, 0
    for tab = 1, 3 do
        if points[tab] > best_points then
            best_tab, best_points = tab, points[tab]
        end
    end
    return best_tab
end

local detected = {}   -- guid -> tree index, for this match
local last_try = {}   -- guid -> GetTime() of the last NotifyInspect
local pending_guid
local ticker

local RETRY_COOLDOWN = 10
local SCAN_INTERVAL  = 2

local function tick()
    pending_guid = nil
    for i = 1, GetNumGroupMembers() do
        local unit = "raid" .. i
        local guid = UnitGUID(unit)
        if guid and not detected[guid] and CanInspect(unit)
           and GetTime() - (last_try[guid] or 0) > RETRY_COOLDOWN then
            last_try[guid] = GetTime()
            pending_guid = guid
            NotifyInspect(unit)
            return
        end
    end
end

-- Other sources inspect players too, so only the event for our own request
-- is read: the inspect data belongs to whoever was inspected last.
local frame = CreateFrame("Frame")
frame:RegisterEvent("INSPECT_READY")
frame:SetScript("OnEvent", function(_, _, guid)
    if guid ~= pending_guid then return end
    pending_guid = nil
    detected[guid] = dominant_tree(Constants.TraitConsts.INSPECT_TRAIT_CONFIG_ID)
    ClearInspectPlayer()
end)

function mod.start()
    mod.stop()
    wipe(detected)
    wipe(last_try)
    pending_guid = nil
    detected[T.my_guid] = dominant_tree(C_ClassTalents.GetActiveConfigID())
    ticker = C_Timer.NewTicker(SCAN_INTERVAL, tick)
end

function mod.stop()
    if ticker then
        ticker:Cancel()
        ticker = nil
    end
end

function mod.get_spec(guid) return detected[guid] end