-- Order Hall Export (Legion 7.x)
-- Snapshots order hall + artifact progress into OrderHallExportDB so the desktop
-- app can read it from WTF\Account\<ACCOUNT>\SavedVariables\OrderHallExport.lua.
-- WoW only writes SavedVariables to disk on /reload, logout or exit.

local ADDON_NAME = ...

local FOLLOWER_TYPE = LE_FOLLOWER_TYPE_GARRISON_7_0 or 4
local GARRISON_TYPE = LE_GARRISON_TYPE_7_0 or 3
local DB_VERSION = 1

local CURRENCIES = {
    1220, -- Order Resources
    1226, -- Nethershard
    1342, -- Legionfall War Supplies
    1508, -- Veiled Argunite
    1533, -- Wakening Essence
    1155, -- Ancient Mana
}

local RESEARCH_NOTE_ITEMS = {
    [139390] = true, -- Artifact Research Notes
}

-- sections whose data has been confirmed loaded by the server this session
local loaded = {}
-- sections whose event fired since the last snapshot (an empty list is then real)
local fresh = {}
local charKey

local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99OrderHallExport|r: " .. tostring(msg))
end

local function PassResults(ok, ...)
    if ok then return ... end
end

-- call an API that may be missing or error on this server build
local function SafeCall(fn, ...)
    if type(fn) ~= "function" then return nil end
    return PassResults(pcall(fn, ...))
end

local function ItemName(itemID)
    return (SafeCall(GetItemInfo, itemID)) or ("item:" .. itemID)
end

local function CurrencyName(currencyID)
    return (SafeCall(GetCurrencyInfo, currencyID)) or ("currency:" .. currencyID)
end

local function IsResearchNotes(name, itemID)
    if itemID and RESEARCH_NOTE_ITEMS[itemID] then return true end
    return type(name) == "string" and name:find("Research") ~= nil
end

---------------------------------------------------------------------------
-- Collectors: each returns a plain table (or nil when the API is missing)
---------------------------------------------------------------------------

local function CollectCurrencies()
    local out = {}
    for _, id in ipairs(CURRENCIES) do
        local name, amount, _, _, _, totalMax, isDiscovered = SafeCall(GetCurrencyInfo, id)
        if name and name ~= "" and (isDiscovered or (amount or 0) > 0) then
            tinsert(out, { id = id, name = name, amount = amount or 0, max = totalMax or 0 })
        end
    end
    return out
end

local function CollectRewards(rewards)
    local out = {}
    if type(rewards) ~= "table" then return out end
    for _, r in pairs(rewards) do
        local entry = { quantity = r.quantity or 1 }
        if r.currencyID == 0 then
            entry.name = "Gold"
            entry.quantity = floor((r.quantity or 0) / 10000)
        elseif r.currencyID then
            entry.currencyID = r.currencyID
            entry.name = CurrencyName(r.currencyID)
        elseif r.itemID then
            entry.itemID = r.itemID
            entry.name = ItemName(r.itemID)
        elseif r.followerXP then
            entry.name = "Champion XP"
            entry.quantity = r.followerXP
        else
            entry.name = r.title or "Unknown"
        end
        tinsert(out, entry)
    end
    return out
end

local function FollowerName(followerID)
    local info = SafeCall(C_Garrison.GetFollowerInfo, followerID)
    return info and info.name or nil
end

local function CollectMissions()
    local inProgress = SafeCall(C_Garrison.GetInProgressMissions, FOLLOWER_TYPE)
    local available = SafeCall(C_Garrison.GetAvailableMissions, FOLLOWER_TYPE)
    if not inProgress and not available then return nil end

    -- nil (not {}) for a list the server hasn't sent, so StoreSection keeps the old one
    local out = { inProgress = inProgress and {} or nil, available = available and {} or nil }
    for _, m in ipairs(inProgress or {}) do
        local followers = {}
        for _, fid in ipairs(m.followers or {}) do
            tinsert(followers, FollowerName(fid) or "?")
        end
        tinsert(out.inProgress, {
            id = m.missionID,
            name = m.name,
            level = m.level,
            secondsLeft = m.timeLeftSeconds or 0,
            durationSeconds = m.durationSeconds or 0,
            followers = followers,
            rewards = CollectRewards(m.rewards),
        })
    end
    for _, m in ipairs(available or {}) do
        tinsert(out.available, {
            id = m.missionID,
            name = m.name,
            level = m.level,
            durationSeconds = m.durationSeconds or 0,
            cost = m.cost or 0,
            isRare = m.isRare and true or false,
            rewards = CollectRewards(m.rewards),
        })
    end
    return out
end

local function CollectFollowers()
    local followers = SafeCall(C_Garrison.GetFollowers, FOLLOWER_TYPE)
    if not followers then return nil end
    local out = {}
    for _, f in ipairs(followers) do
        if f.isCollected then
            tinsert(out, {
                name = f.name,
                className = f.className,
                level = f.level,
                itemLevel = f.iLevel,
                quality = f.quality,
                isTroop = f.isTroop and true or false,
                status = f.status or "",
                durability = f.durability,
                maxDurability = f.maxDurability,
                missionSecondsLeft = f.status and SafeCall(C_Garrison.GetFollowerMissionTimeLeftSeconds, f.followerID) or nil,
            })
        end
    end
    return out
end

local function CollectWorkOrders()
    local ids = SafeCall(C_Garrison.GetLooseShipments, GARRISON_TYPE)
    if not ids then return nil end
    local now = time()
    local out = {}
    for _, containerID in ipairs(ids) do
        local name, _, capacity, ready, total, creationTime, duration, _, itemName, _, _, itemID =
            SafeCall(C_Garrison.GetLandingPageShipmentInfoByContainerID, containerID)
        if name then
            ready = ready or 0
            total = total or 0
            local currentLeft = 0
            if creationTime and duration and total > ready then
                currentLeft = math.max(0, creationTime + duration - now)
            end
            tinsert(out, {
                name = name,
                itemName = itemName,
                itemID = itemID,
                capacity = capacity or 0,
                ready = ready,
                total = total,
                durationSeconds = duration or 0,
                currentSecondsLeft = currentLeft,
                isResearchNotes = IsResearchNotes(name, itemID) or IsResearchNotes(itemName, itemID),
            })
        end
    end
    return out
end

local function GetTalentTree()
    local classID = select(3, UnitClass("player"))
    if C_Garrison.GetTalentTreeIDsByClassID and C_Garrison.GetTalentTreeInfoForID then
        local ids = SafeCall(C_Garrison.GetTalentTreeIDsByClassID, GARRISON_TYPE, classID)
        local treeID = ids and ids[1]
        if treeID then
            -- 7.2/7.3 signature is (garrType, treeID); some builds take just (treeID)
            local _, _, tree = SafeCall(C_Garrison.GetTalentTreeInfoForID, GARRISON_TYPE, treeID)
            if type(tree) ~= "table" then
                _, _, tree = SafeCall(C_Garrison.GetTalentTreeInfoForID, treeID)
            end
            if type(tree) == "table" then return tree end
        end
    end
    if C_Garrison.GetTalentTrees then
        -- 7.0/7.1: returns a list of trees, each a list of talents
        local _, _, trees = SafeCall(C_Garrison.GetTalentTrees, GARRISON_TYPE, classID)
        if type(trees) == "table" and type(trees[1]) == "table" then
            local flat = {}
            for _, tree in ipairs(trees) do
                for _, talent in ipairs(tree) do tinsert(flat, talent) end
            end
            return flat
        end
    end
    return nil
end

local function CollectTalents()
    local tree = GetTalentTree()
    if not tree then return nil end
    local now = time()
    local out = {}
    for _, t in ipairs(tree) do
        local secondsLeft = 0
        if t.isBeingResearched then
            secondsLeft = t.timeRemaining
            if not secondsLeft and t.researchStartTime and t.researchDuration then
                secondsLeft = t.researchStartTime + t.researchDuration - now
            end
            secondsLeft = math.max(0, secondsLeft or 0)
        end
        tinsert(out, {
            id = t.id,
            name = t.name,
            tier = (t.tier or 0) + 1,
            column = (t.uiOrder or 0) + 1,
            selected = t.selected and true or false,
            researched = (t.researched or t.selected) and true or false,
            isBeingResearched = t.isBeingResearched and true or false,
            secondsLeft = secondsLeft,
            researchDuration = t.researchDuration or 0,
        })
    end
    return out
end

local function CollectArtifact(previous)
    local out = previous or {}
    local itemID, _, name, _, totalXP, pointsSpent, _, _, _, _, _, _, tier =
        SafeCall(C_ArtifactUI.GetEquippedArtifactInfo)
    if itemID and name then
        out.itemID = itemID
        out.name = name
        out.unspentPower = totalXP or 0
        out.pointsSpent = pointsSpent or 0
        out.tier = tier or 1

        -- how many traits the unspent power can buy, and progress toward the next
        local xp, rank, buyable = totalXP or 0, pointsSpent or 0, 0
        local cost = SafeCall(C_ArtifactUI.GetCostForPointAtRank, rank, tier or 1)
        while cost and cost > 0 and xp >= cost do
            xp = xp - cost
            rank = rank + 1
            buyable = buyable + 1
            cost = SafeCall(C_ArtifactUI.GetCostForPointAtRank, rank, tier or 1)
        end
        out.traitsAvailable = buyable
        out.powerTowardNext = xp
        out.powerForNext = cost or 0
    end

    -- artifact knowledge is only reliably reported while the artifact UI is open,
    -- so keep the last good value instead of overwriting it with 0
    local knowledge = SafeCall(C_ArtifactUI.GetArtifactKnowledgeLevel)
    if knowledge and knowledge > 0 then
        out.knowledgeLevel = knowledge
        out.knowledgeMultiplier = SafeCall(C_ArtifactUI.GetArtifactKnowledgeMultiplier)
    end
    out.researchNotesInBags = GetItemCount(139390, true) or 0
    return out
end

---------------------------------------------------------------------------
-- Snapshot
---------------------------------------------------------------------------

-- Replace a section only when the server actually gave us data. The garrison APIs
-- return empty lists while the order hall is still loading, so an empty list only
-- counts if its event fired since the last snapshot.
local function StoreSection(char, key, items, freshKey)
    if items == nil then return end
    local old = char[key]
    local isEmpty = next(items) == nil
    if isEmpty and not (freshKey and fresh[freshKey]) and old and old.items and next(old.items) ~= nil then
        return
    end
    char[key] = { capturedAt = time(), items = items }
end

local function HasTalentProgress(talents)
    for _, t in ipairs(talents or {}) do
        if t.selected or t.researched or t.isBeingResearched then return true end
    end
    return false
end

-- Taken at login, by /ohx and at logout; WoW writes the result to disk on logout.
-- atLogout: the server data may already be torn down, so never accept empty lists.
local function Snapshot(atLogout)
    if atLogout then wipe(fresh) end
    if not charKey then return end
    local db = OrderHallExportDB
    local char = db.characters[charKey] or {}
    db.characters[charKey] = char

    local _, classFile = UnitClass("player")
    char.name = UnitName("player")
    char.realm = GetRealmName()
    char.class = classFile
    char.level = UnitLevel("player")
    char.gold = floor(GetMoney() / 10000)
    char.updatedAt = time()

    local currencies = CollectCurrencies()
    if next(currencies) ~= nil or not atLogout then char.currencies = currencies end
    char.artifact = CollectArtifact(char.artifact)
    char.artifact.capturedAt = time()

    StoreSection(char, "workOrders", CollectWorkOrders(), "shipments")

    local followers = CollectFollowers()
    StoreSection(char, "followers", followers, "followers")
    if followers and next(followers) ~= nil then loaded.followers = true end

    -- The tree layout is client data and exists right away; which talents you picked
    -- or are researching only arrives from the server later. Don't let a bare layout
    -- replace a tree that has your progress in it.
    local talents = CollectTalents()
    if talents and HasTalentProgress(talents) then
        loaded.talentProgress = true
        StoreSection(char, "talents", talents, nil)
    elseif talents and not (char.talents and HasTalentProgress(char.talents.items)) then
        StoreSection(char, "talents", talents, nil)
    end

    local missions = CollectMissions()
    if missions then
        StoreSection(char, "missions", missions.inProgress, "missions")
        StoreSection(char, "availableMissions", missions.available, "missions")
    end
    wipe(fresh)
end

local function RequestGarrisonData()
    SafeCall(C_Garrison.RequestLandingPageShipmentInfo)
    if C_Garrison.RequestClassSpecCategoryInfo then
        SafeCall(C_Garrison.RequestClassSpecCategoryInfo, FOLLOWER_TYPE)
    end
end

-- Which sections the server has delivered *this session* (data saved by an earlier
-- session doesn't count); work orders only arrive after RequestLandingPageShipmentInfo.
local function CaptureStatus(char)
    local function count(key)
        return char[key] and char[key].items and #char[key].items or 0
    end
    local function researching()
        for _, t in ipairs(char.talents and char.talents.items or {}) do
            if t.isBeingResearched then return "ok (researching " .. tostring(t.name) .. ")" end
        end
        return "ok (nothing researching)"
    end
    local artifact = char.artifact or {}
    return {
        workOrders = loaded.shipments and format("ok (%d)", count("workOrders")) or "waiting for server",
        champions = loaded.followers and format("ok (%d)", count("followers")) or "waiting for server",
        missions = (loaded.missions or loaded.followers) and format("ok (%d running)", count("missions")) or "waiting for server",
        research = loaded.talentProgress and researching() or "waiting for server",
        artifact = artifact.name and "ok" or "no artifact equipped",
        knowledge = loaded.knowledge and ("ok (" .. artifact.knowledgeLevel .. ")")
            or (artifact.knowledgeLevel and ("old value " .. artifact.knowledgeLevel)) or "unknown",
    }
end

local function IsComplete(status)
    for _, s in pairs(status) do
        if s == "waiting for server" then return false end
    end
    return true
end

-- Reads Artifact Knowledge by briefly "opening" the equipped artifact without
-- showing its window, since the API only answers while an artifact is open.
local function ReadKnowledgeQuietly()
    if InCombatLockdown() or not C_ArtifactUI or not SocketInventoryItem then return end
    if ArtifactFrame and ArtifactFrame:IsShown() then return end
    if not GetInventoryItemID("player", INVSLOT_MAINHAND or 16) then return end

    local function Store(knowledge)
        local char = charKey and OrderHallExportDB.characters[charKey]
        if char and knowledge and knowledge > 0 then
            loaded.knowledge = true
            char.artifact = char.artifact or {}
            char.artifact.knowledgeLevel = knowledge
            char.artifact.knowledgeMultiplier = SafeCall(C_ArtifactUI.GetArtifactKnowledgeMultiplier)
        end
    end

    -- UIParent opens the artifact window on ARTIFACT_UPDATE; mute it meanwhile
    local muted = UIParent:IsEventRegistered("ARTIFACT_UPDATE")
    if muted then UIParent:UnregisterEvent("ARTIFACT_UPDATE") end
    SafeCall(SocketInventoryItem, INVSLOT_MAINHAND or 16)
    Store(SafeCall(C_ArtifactUI.GetArtifactKnowledgeLevel))

    C_Timer.After(0.5, function()
        Store(SafeCall(C_ArtifactUI.GetArtifactKnowledgeLevel))
        SafeCall(C_ArtifactUI.Clear)
        if muted then UIParent:RegisterEvent("ARTIFACT_UPDATE") end
        if ArtifactFrame and ArtifactFrame:IsShown() then HideUIPanel(ArtifactFrame) end
    end)
end

-- After login/reload, keep asking and snapshotting until every section has data.
-- Talent progress can take minutes to arrive, hence the long limit (100 x 3s).
local loginTicker
local knowledgeTried = false

local function StartLoginCapture()
    if loginTicker then return end
    local tries = 0
    loginTicker = C_Timer.NewTicker(3, function()
        tries = tries + 1
        if not loaded.shipments then RequestGarrisonData() end
        Snapshot()
        local char = OrderHallExportDB.characters[charKey]
        -- knowledge changes when notes are used, so read it fresh every session
        if not knowledgeTried and tries >= 2 and not InCombatLockdown() then
            knowledgeTried = true
            ReadKnowledgeQuietly()
        end
        char.captureStatus = CaptureStatus(char)
        if IsComplete(char.captureStatus) or tries >= 100 then
            loginTicker:Cancel()
        end
    end)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local LOADED_BY_EVENT = {
    GARRISON_LANDINGPAGE_SHIPMENTS = "shipments",
    GARRISON_SHIPMENT_RECEIVED = "shipments",
    GARRISON_FOLLOWER_LIST_UPDATE = "followers",
    GARRISON_MISSION_LIST_UPDATE = "missions",
    GARRISON_MISSION_STARTED = "missions",
    GARRISON_MISSION_FINISHED = "missions",
    GARRISON_MISSION_COMPLETE_RESPONSE = "missions",
    GARRISON_TALENT_UPDATE = "talents",
    GARRISON_TALENT_COMPLETE = "talents",
}

local frame = CreateFrame("Frame")

frame:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= ADDON_NAME then return end
        OrderHallExportDB = OrderHallExportDB or {}
        OrderHallExportDB.version = DB_VERSION
        OrderHallExportDB.characters = OrderHallExportDB.characters or {}
        return
    end

    if event == "PLAYER_LOGIN" then
        charKey = GetRealmName() .. "-" .. UnitName("player")
        return
    end

    -- fires on login and /reload (and later loading screens, which StartLoginCapture ignores)
    if event == "PLAYER_ENTERING_WORLD" then
        RequestGarrisonData()
        StartLoginCapture()
        return
    end

    -- catch what changed during the session, just before WoW writes the file
    if event == "PLAYER_LOGOUT" then
        pcall(Snapshot, true)
        return
    end

    -- garrison events only tell the snapshots that the server's data has arrived
    local section = LOADED_BY_EVENT[event]
    if section then
        loaded[section] = true
        fresh[section] = true
    end
    if event == "GARRISON_SHIPMENT_RECEIVED" or event == "GARRISON_UPDATE" then
        SafeCall(C_Garrison.RequestLandingPageShipmentInfo)
    end
end)

for _, e in ipairs({
    "ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "PLAYER_LOGOUT",
    "GARRISON_UPDATE", "GARRISON_LANDINGPAGE_SHIPMENTS", "GARRISON_SHIPMENT_RECEIVED",
    "GARRISON_FOLLOWER_LIST_UPDATE", "GARRISON_MISSION_LIST_UPDATE",
    "GARRISON_MISSION_STARTED", "GARRISON_MISSION_FINISHED",
    "GARRISON_MISSION_COMPLETE_RESPONSE",
    "GARRISON_TALENT_UPDATE", "GARRISON_TALENT_COMPLETE",
}) do
    pcall(frame.RegisterEvent, frame, e)
end

---------------------------------------------------------------------------
-- Slash command
---------------------------------------------------------------------------

local function FormatTime(seconds)
    seconds = math.max(0, floor(seconds or 0))
    if seconds == 0 then return "ready" end
    local h, m = floor(seconds / 3600), floor(seconds % 3600 / 60)
    if h >= 24 then return format("%dd %dh", floor(h / 24), h % 24) end
    return format("%dh %02dm", h, m)
end

SLASH_ORDERHALLEXPORT1 = "/ohx"
SlashCmdList.ORDERHALLEXPORT = function()
    Snapshot()
    local char = OrderHallExportDB.characters[charKey]
    local wo = char.workOrders and char.workOrders.items or {}
    Print(format("Snapshot saved for %s (%d work orders, %d missions running).",
        charKey, #wo, char.missions and #char.missions.items or 0))
    for _, w in ipairs(wo) do
        Print(format("  %s: %d/%d ready, next in %s", w.name, w.ready, w.total, FormatTime(w.currentSecondsLeft)))
    end
    char.captureStatus = CaptureStatus(char)
    for _, key in ipairs({ "workOrders", "champions", "missions", "research", "artifact", "knowledge" }) do
        Print(format("  %s: %s", key, char.captureStatus[key]))
    end
    if not IsComplete(char.captureStatus) then
        Print("Some data hasn't arrived yet; opening the order hall map (the class hall button) usually triggers it.")
    end
    Print("WoW writes it to disk on /reload, logout or exit.")
end
