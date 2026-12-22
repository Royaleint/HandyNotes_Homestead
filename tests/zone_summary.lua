-- luacheck: push ignore 111 112 113

local function check(condition, message)
    if not condition then
        error(message, 2)
    end
end

local function countNodes(nodes)
    local count = 0
    for _ in pairs(nodes) do
        count = count + 1
    end
    return count
end

local realData = {}
assert(loadfile("Data.lua"))("HandyNotes_Homestead", realData)
check(countNodes(realData.Nodes) > 0, "Data.lua smoke check found no zone nodes")
check(countNodes(realData.Vendors) > 0, "Data.lua smoke check found no vendors")

local activeRestores = {}

local function restoreAll()
    for index = #activeRestores, 1, -1 do
        activeRestores[index]()
    end
end

local function loadRuntime(addons, faction, summaryAtlasAvailable, runtimeData, runtimeFixture, rectangleProvider, hbdTranslation, signAchievementEarned, itemNames, currencyNames, itemIcons, pins, poiMocks)
    local registered
    local registeredOptions
    local frame
    local factionState = { value = faction }
    local tooltip = { lines = {}, owner = nil, scripts = {}, hookInstallations = 0 }
    local waypoint = { set = 0, clear = 0, superTrack = 0 }
    local mapSelection
    -- `pins` (optional) is kept by reference so a test can mutate it after loadRuntime returns.
    -- Left nil, WorldMapDataProvider/hooksecurefunc stay unmocked so the layering hook isn't
    -- installed and other tests' exact hookInstallations counts hold.
    local pinLayeringEnabled = pins ~= nil
    local pinList = pins or {}
    -- POI-nudge test control. `poiMocks` is optional; its POI fields require `pins`:
    --   mapID            -- returned by WorldMapFrame:GetMapID()
    --   width, height    -- returned by the canvas container's GetWidth/GetHeight
    --   areaPoiIDs       -- list returned by C_AreaPoiInfo.GetAreaPOIForMap
    --   eventPoiIDs      -- list returned by C_AreaPoiInfo.GetEventsForMap
    --   poiPositions     -- { [id] = {x=,y=} } consulted by GetAreaPOIInfo
    --   areaPoiThrows / eventPoiThrows -- make that list call error()
    --   noApi            -- omit C_AreaPoiInfo entirely (API absent)
    --   noMapID / noContainer -- omit the matching WorldMapFrame method
    --   summaryBadges    -- build real summary badge frames (works without `pins`)
    --   provider         -- set by the mock to the registered summary map provider
    -- Left nil, WorldMapFrame gets no GetMapID/GetCanvasContainer and C_AreaPoiInfo is left untouched,
    -- so ApplyPoiNudge's guards no-op.
    local rectangleCalls = 0
    local rectangleOrder = {}
    local itemCached = true
    local itemLoadCallbacks = {}
    local itemLoadCallbacksByID = {}
    local editBoxes = {}
    local timers = {}
    local createdFrames = {}
    local hookInstallations = 0
    local libStubCalls = 0
    -- Dedicated counter for hooksecurefunc installs specifically -- distinct
    -- from hookInstallations (which also counts HookScript installs, e.g.
    -- the unrelated pin-hide/map-hide tooltip-teardown hooks OnEnter
    -- installs), so a test can prove the RefreshPlugin hook installs exactly
    -- once without an ordinary OnEnter call spuriously bumping the count.
    local hookSecureFuncInstalls = 0
    local fixture = runtimeFixture or {
        [900] = { mapID = 900, mapType = 2 },
        [101] = { mapID = 101, mapType = 3, parentMapID = 900, name = "Alpha" },
        [102] = { mapID = 102, mapType = 3, parentMapID = 900, name = "Bravo" },
        [103] = { mapID = 103, mapType = 3, parentMapID = 900, name = "Charlie" },
    }
    local mapApi = {
        GetMapInfo = function(mapID) return fixture[mapID] end,
        GetMapRectOnMap = function(zoneMapID, continentMapID)
            rectangleCalls = rectangleCalls + 1
            rectangleOrder[#rectangleOrder + 1] = zoneMapID
            if rectangleProvider then
                return rectangleProvider(zoneMapID, continentMapID)
            end
            if continentMapID ~= 900 or zoneMapID == 103 then return nil end
            return 0.1, 0.2, 0.99985, 0.99995
        end,
        CanSetUserWaypointOnMap = function() return true end,
        HasUserWaypoint = function() return false end,
        ClearUserWaypoint = function() waypoint.clear = waypoint.clear + 1 end,
        SetUserWaypoint = function() waypoint.set = waypoint.set + 1 end,
    }
    local data = runtimeData or {
        Nodes = {
            [101] = { [10001000] = 1, [20002000] = 1, [30003000] = 2 },
            [102] = { [40004000] = 3, [50005000] = 4 },
            [103] = { [60006000] = 5 },
            [900] = { [70007000] = 6 },
        },
        Vendors = {
            [1] = { name = "Alliance vendor", zone = "Zone One", faction = "Alliance", items = { { id = 1 } } },
            [2] = { name = "Neutral vendor", items = {} },
            [3] = { name = "Horde vendor", faction = "Horde", items = {} },
            [4] = { name = "Second neutral vendor", items = {} },
            [5] = { name = "Omitted vendor", items = {} },
            [6] = { name = "Invalid continent vendor", items = {} },
        },
    }
    local globalNames = {
        "Enum", "next", "pairs", "C_Map", "C_Texture", "C_AddOns", "UnitFactionGroup", "CreateFrame",
        "GameTooltip", "UIParent", "WorldMapFrame", "UiMapPoint", "C_SuperTrack", "C_CurrencyInfo",
        "C_Item", "Item", "C_Timer", "HandyNotes", "LibStub", "GetAchievementInfo",
        "hooksecurefunc", "C_AreaPoiInfo", "CreateFromMixins", "MapCanvasDataProviderMixin",
        "InCombatLockdown", "UIErrorsFrame", "ERR_NOT_IN_COMBAT",
        "C_Calendar", "C_DateAndTime", "C_NeighborhoodInitiative", "CalendarFrame", "issecretvalue",
    }
    local originalGlobals = {}
    for index = 1, #globalNames do
        local name = globalNames[index]
        originalGlobals[name] = _G[name]
    end
    local restored
    local function restore()
        if restored then return end
        restored = true
        for index = 1, #globalNames do
            local name = globalNames[index]
            _G[name] = originalGlobals[name]
        end
    end
    activeRestores[#activeRestores + 1] = restore
    local nativeNext = next
    local nativePairs = pairs
    local forcedZoneOrder = { 102, 101, 103, 900 }
    local function fixtureNext(table, key)
        if table ~= data.Nodes or runtimeData then return nativeNext(table, key) end
        local index = 0
        if key then
            for position, zoneMapID in ipairs(forcedZoneOrder) do
                if zoneMapID == key then
                    index = position
                    break
                end
            end
        end
        local zoneMapID = forcedZoneOrder[index + 1]
        return zoneMapID, zoneMapID and table[zoneMapID]
    end
    local function fixturePairs(table)
        if table == data.Nodes then return fixtureNext, table, nil end
        return nativePairs(table)
    end

    _G.Enum = { UIMapType = { World = 1, Continent = 2 } }
    _G.next = fixtureNext
    _G.pairs = fixturePairs
    _G.C_Map = mapApi
    _G.C_Texture = {
        GetAtlasInfo = function(atlas)
            if atlas == "housing-decor-vendor_32" then
                return {
                    file = 54321,
                    leftTexCoord = 0.11,
                    rightTexCoord = 0.89,
                    topTexCoord = 0.21,
                    bottomTexCoord = 0.79,
                }
            end
            if atlas == "FlightMaster" and summaryAtlasAvailable ~= false then
                return {
                    file = 12345,
                    leftTexCoord = 0.1,
                    rightTexCoord = 0.9,
                    topTexCoord = 0.2,
                    bottomTexCoord = 0.8,
                }
            end
        end,
    }
    _G.C_AddOns = { IsAddOnLoaded = function(name) return false, addons[name] end }
    _G.UnitFactionGroup = function() return factionState.value end
    -- Only the sign achievements are read; the flag is the account-wide completed answer.
    _G.GetAchievementInfo = function(id) return id, "Achievement", 10, signAchievementEarned == true end
    _G.CreateFrame = function(frameType, name, parent, template)
        frame = { frameType = frameType, name = name, parent = parent, template = template, scripts = {}, lines = {}, fontStrings = {} }
        createdFrames[#createdFrames + 1] = frame
        function frame:GetCenter() return 0 end
        function frame:RegisterEvent() end
        function frame:UnregisterEvent() end
        function frame:SetScript(scriptName, callback) self.scripts[scriptName] = callback end
        function frame:HookScript(scriptName, callback)
            hookInstallations = hookInstallations + 1
            self.hookInstallations = (self.hookInstallations or 0) + 1
            self.scripts[scriptName] = callback
        end
        function frame:SetFrameStrata(strata) self.strata = strata end
        function frame:SetParent(newParent) self.parent = newParent end
        function frame:SetClampedToScreen(value) self.clamped = value end
        function frame:EnableMouse(value) self.mouseEnabled = value end
        function frame:EnableMouseWheel(value) self.mouseWheelEnabled = value end
        function frame:EnableKeyboard(value) self.keyboardEnabled = value end
        function frame:SetPropagateKeyboardInput(value)
            self.propagateCalls = self.propagateCalls or {}
            self.propagateCalls[#self.propagateCalls + 1] = value
            self.propagateKeyboardInput = value
        end
        function frame:SetPoint(...) self.points = self.points or {}; self.points[#self.points + 1] = { ... } end
        function frame:ClearAllPoints() self.points = {} end
        function frame:SetWidth(value) self.width = value end
        function frame:SetHeight(value) self.height = value end
        function frame:SetSize(width, height) self.width = width; self.height = height end
        -- A shown tooltip has a real width; 0 is the "rect not valid yet" case tests set explicitly.
        function frame:GetWidth() return self.width or (frameType == "GameTooltip" and 300) or 0 end
        -- A shown tooltip has a real height; 0 is the "rect not valid yet" case tests set explicitly.
        function frame:GetHeight() return self.height or (frameType == "GameTooltip" and 300) or 0 end
        function frame:GetTop() return self.top end
        function frame:GetEffectiveScale() return self.effectiveScale or 1 end
        function frame:Show() self.shown = true; if self.scripts.OnShow then self.scripts.OnShow(self) end end
        function frame:Hide() self.shown = false; if self.scripts.OnHide then self.scripts.OnHide(self) end end
        function frame:IsShown() return self.shown end
        function frame:IsMouseOver() return self.mouseOver end
        function frame:SetOwner(owner) self.owner = owner end
        function frame:GetOwner() return self.owner end
        function frame:ClearLines() self.lines = {}; self.clearCalls = (self.clearCalls or 0) + 1 end
        function frame:SetText(text) self.lines = { text } end
        function frame:AddLine(text) self.lines[#self.lines + 1] = text end
        function frame:AddDoubleLine(left, right) self.lines[#self.lines + 1] = left .. right end
        function frame:SetScrollChild(child) self.scrollChild = child end
        function frame:SetVerticalScroll(value) self.verticalScroll = value end
        function frame:GetVerticalScroll() return self.verticalScroll or 0 end
        function frame:GetVerticalScrollRange() return self.verticalScrollRange or 0 end
        function frame:SetPadding(right, bottom) self.padding = { right = right, bottom = bottom } end
        function frame:SetMinimumWidth(width) self.minimumWidth = width end
        if template == "MinimalScrollBar" then
            function frame:Init(visibleExtent, panExtent)
                self.visibleExtent = visibleExtent; self.panExtent = panExtent; self.scrollPercentage = 0
            end
            function frame:SetVisibleExtentPercentage(value) self.visibleExtent = value end
            function frame:SetPanExtentPercentage(value) self.panExtent = value end
            function frame:RegisterCallback(event, callback, owner) self.callbacks = self.callbacks or {}; self.callbacks[event] = { callback, owner } end
            -- Like Blizzard's ScrollBarMixin, every SetScrollPercentage fires OnScroll.
            function frame:SetScrollPercentage(value)
                self.scrollPercentage = value
                self.scrollSets = (self.scrollSets or 0) + 1
                local entry = self.callbacks and self.callbacks.OnScroll
                if entry then entry[1](entry[2], value) end
            end
        end
        function frame:CreateFontString()
            local line = { shown = false }
            self.fontStrings[#self.fontStrings + 1] = line
            line.SetPoint = function(...) line.point = { ... } end
            line.ClearAllPoints = function() line.point = nil end
            line.SetText = function(_, text) line.text = text end
            line.Show = function() line.shown = true end
            line.Hide = function() line.shown = false end
            return line
        end
        if frameType == "EditBox" then
            editBoxes[#editBoxes + 1] = frame
            function frame:SetAutoFocus() end
            frame.Instructions = { SetText = function(instructions, text) instructions.text = text end }
            function frame:SetMaxLetters() end
            function frame:SetText(text)
                self.text = text
                if self.scripts.OnTextChanged then self.scripts.OnTextChanged(self) end
            end
            function frame:GetText() return self.text or "" end
            function frame:HasFocus() return self.focused end
            function frame:ClearFocus()
                -- Like the client: focus-lost fires only if the box had focus.
                if not self.focused then return end
                self.focused = nil
                if self.scripts.OnEditFocusLost then self.scripts.OnEditFocusLost(self) end
            end
        end
        return frame
    end
    _G.GameTooltip = tooltip
    _G.BaseScrollBoxEvents = { OnScroll = "OnScroll" }
    _G.ScrollBoxConstants = { NoScrollInterpolation = true }
    _G.SearchBoxTemplate_OnTextChanged = function(box) box.templateTextChanged = (box.templateTextChanged or 0) + 1 end
    _G.SearchBoxTemplate_OnEditFocusLost = function(box) box.templateFocusLost = (box.templateFocusLost or 0) + 1 end
    function tooltip:SetOwner(owner) self.owner = owner end
    function tooltip:IsOwned(owner) return self.owner == owner end
    function tooltip:SetText(text) self.lines = { text } end
    function tooltip:AddLine(text) self.lines[#self.lines + 1] = text end
    function tooltip:AddDoubleLine(left, right) self.lines[#self.lines + 1] = left .. right end
    function tooltip:Show() end
    function tooltip:Hide() self.owner = nil end
    function tooltip:HookScript(name, callback)
        hookInstallations = hookInstallations + 1
        self.hookInstallations = self.hookInstallations + 1
        self.scripts[name] = callback
    end
    function tooltip:IsMouseOver() return self.mouseOver end
    _G.UIParent = { GetCenter = function() return 0 end }
    _G.WorldMapFrame = {
        scripts = {},
        SetMapID = function(_, mapID) mapSelection = mapID end,
        HookScript = function(worldMap, scriptName, callback)
            hookInstallations = hookInstallations + 1
            worldMap.scripts[scriptName] = callback
        end,
    }
    if pinLayeringEnabled then
        -- Iterates `pinList` LIVE (reads it fresh each call, not a snapshot)
        -- so a test can append/mutate pins between two RefreshPlugin calls.
        _G.WorldMapFrame.EnumeratePinsByTemplate = function(_, template)
            local list = template == "HandyNotesWorldMapPinTemplate" and pinList or {}
            local index = 0
            return function()
                index = index + 1
                return list[index]
            end
        end
        if poiMocks then
            if not poiMocks.noMapID then
                _G.WorldMapFrame.GetMapID = function() return poiMocks.mapID end
            end
            if not poiMocks.noContainer then
                _G.WorldMapFrame.GetCanvasContainer = function()
                    return {
                        GetWidth = function() return poiMocks.width end,
                        GetHeight = function() return poiMocks.height end,
                    }
                end
            end
            if not poiMocks.noApi then
                _G.C_AreaPoiInfo = {
                    GetAreaPOIForMap = function()
                        if poiMocks.areaPoiThrows then error("test: area POI list broke") end
                        return poiMocks.areaPoiIDs or {}
                    end,
                    GetEventsForMap = function()
                        if poiMocks.eventPoiThrows then error("test: event POI list broke") end
                        return poiMocks.eventPoiIDs or {}
                    end,
                    GetAreaPOIInfo = function(_, id)
                        local pos = poiMocks.poiPositions and poiMocks.poiPositions[id]
                        return pos and { position = pos } or nil
                    end,
                }
            end
        end
    end
    if poiMocks and poiMocks.summaryBadges then
        -- Lets RegisterSummaryMapProvider and RenderSummaryPins build real badge frames; the provider is handed back on poiMocks.provider.
        local baseCreateFrame = _G.CreateFrame
        _G.CreateFrame = function(...)
            local badge = baseCreateFrame(...)
            function badge:SetFrameLevel() end
            function badge:SetScale() end
            function badge:CreateTexture()
                return { SetPoint = function() end, SetSize = function() end, SetTexture = function() end, SetTexCoord = function() end }
            end
            local baseFontString = badge.CreateFontString
            function badge:CreateFontString(...)
                local line = baseFontString(self, ...)
                line.GetFont = function() return "font" end
                line.SetFont = function() end
                line.SetTextColor = function() end
                line.SetShadowColor = function() end
                line.SetShadowOffset = function() end
                return line
            end
            return badge
        end
        local canvas = { GetWidth = function() return 1000 end, GetHeight = function() return 1000 end, GetEffectiveScale = function() return 1 end }
        _G.CreateFromMixins = function() return {} end
        _G.MapCanvasDataProviderMixin = {}
        _G.UIParent.GetEffectiveScale = function() return 1 end
        _G.WorldMapFrame.IsShown = function() return true end
        _G.WorldMapFrame.GetCanvas = function() return canvas end
        _G.WorldMapFrame.AddDataProvider = function(_, provider) poiMocks.provider = provider end
    end
    _G.InCombatLockdown = function() return false end
    _G.UiMapPoint = { CreateFromCoordinates = function(_, x, y) return { x = x, y = y } end }
    _G.C_SuperTrack = { SetSuperTrackedUserWaypoint = function() waypoint.superTrack = waypoint.superTrack + 1 end }
    _G.C_CurrencyInfo = {
        GetCoinTextureString = function(price) return tostring(price) end,
        GetCurrencyInfo = function(currencyID)
            local name = currencyNames and currencyNames[currencyID]
            return name and { name = name } or nil
        end,
    }
    _G.C_Item = {
        GetItemInfo = function(itemID)
            if not itemCached then return nil end
            return itemNames and itemNames[itemID] or "Cached item"
        end,
        DoesItemExistByID = function() return true end,
        -- Gated on itemCached like GetItemInfo: a cold client cache resolves neither icon nor name for any item.
        -- A missing itemIcons/itemNames entry models one item still loading while itemCached is true.
        GetItemIconByID = function(itemID)
            if not itemCached then return nil end
            return itemIcons and itemIcons[itemID]
        end,
        GetItemNameByID = function(itemID)
            if not itemCached then return nil end
            return itemNames and itemNames[itemID]
        end,
    }
    _G.C_Timer = {
        After = function(_, callback) callback() end,
        NewTimer = function(_, callback)
            local timer = { cancelled = false }
            function timer:Cancel() self.cancelled = true end
            timers[#timers + 1] = { timer = timer, callback = callback }
            return timer
        end,
    }
    _G.Item = {
        CreateFromItemID = function(_, itemID)
            return {
                ContinueOnItemLoad = function(_, callback)
                    itemLoadCallbacks[#itemLoadCallbacks + 1] = callback
                    -- Keyed alongside the existing positional list so a test
                    -- can fire a specific item's (ware OR reagent) load
                    -- callback by id, not just by call order.
                    itemLoadCallbacksByID[itemID] = callback
                end,
            }
        end,
    }
    _G.HandyNotes = {
        RegisterPluginDB = function(_, _, handler, options) registered = handler; registeredOptions = options end,
        getXY = function(_, coord) return math.floor(coord / 10000) / 10000, (coord % 10000) / 10000 end,
    }
    if pinLayeringEnabled then
        _G.HandyNotes.WorldMapDataProvider = { RefreshPlugin = function() end }
        -- Wraps tbl[name] so calling it also runs hookFn afterward -- close
        -- enough to real hooksecurefunc for a single hook on RefreshPlugin,
        -- which is all this file installs. Counts toward the SAME
        -- hookInstallations total as HookScript above, so the existing
        -- no-op-path assertions (hookInstallations == 0 when Homestead is
        -- loaded) also catch a hook installed on the wrong side of that
        -- guard.
        _G.hooksecurefunc = function(tbl, name, hookFn)
            hookInstallations = hookInstallations + 1
            hookSecureFuncInstalls = hookSecureFuncInstalls + 1
            local original = tbl[name]
            tbl[name] = function(...)
                if original then original(...) end
                hookFn(...)
            end
        end
    end
    _G.LibStub = function(name)
        libStubCalls = libStubCalls + 1
        if name == "AceDB-3.0" then
            -- Missing keys take the plugin's defaults, as AceDB would.
            return { New = function(_, _, defaults)
                local profile = { icon_scale = 1, icon_alpha = 1 }
                for key, value in pairs(defaults and defaults.profile or {}) do
                    if profile[key] == nil then profile[key] = value end
                end
                return { profile = profile, global = { ownedItems = {} } }
            end }
        end
        if name == "HereBeDragons-2.0" then
            return { TranslateZoneCoordinates = function(_, x, y, sourceMapID, targetMapID)
                if hbdTranslation then
                    return hbdTranslation(x, y, sourceMapID, targetMapID)
                end
                return nil
            end }
        end
        return { Embed = function(_, target) target.SendMessage = function() end end }
    end

    assert(loadfile("Locale/enUS.lua"))("HandyNotes_Homestead", data)
    assert(loadfile("HandyNotes_Homestead.lua"))("HandyNotes_Homestead", data)
    if frame then frame.scripts.OnEvent(frame) end
    return registered, tooltip, waypoint, function() return mapSelection end, function(value) factionState.value = value end,
        function() return rectangleCalls, rectangleOrder end, forcedZoneOrder, restore, data,
        function(value) itemCached = value end, itemLoadCallbacks, editBoxes, timers, createdFrames,
        function() return hookInstallations end, function() return libStubCalls end, itemLoadCallbacksByID,
        function() return hookSecureFuncInstalls end, function() return registeredOptions end
end

local function collect(handler, mapID, minimap)
    local iter, state, control = handler:GetNodes2(mapID, minimap)
    local nodes = {}
    while true do
        local coord, _, icon = iter(state, control)
        if not coord then return nodes end
        nodes[coord] = { record = state[coord], icon = icon }
        control = coord
    end
end

local function checkSummaryRecords(nodes)
    for coord, node in pairs(nodes) do
        local record = node.record
        local kind = type(record) == "table" and record.kind or type(record)
        check(kind == "zoneSummary", "summary at " .. coord .. " expected kind zoneSummary, got " .. tostring(kind))
        check(type(record.zoneMapID) == "number" and type(record.vendorCount) == "number", "summary at " .. coord .. " expected numeric zoneMapID and vendorCount, got " .. tostring(record.zoneMapID) .. " and " .. tostring(record.vendorCount))
    end
end

local function checkSummaryAt(nodes, coord, zoneMapID, vendorCount)
    local node = nodes[coord]
    local record = node and node.record
    check(node, "summary at " .. coord .. " expected zone " .. zoneMapID .. ", got nil")
    check(type(record) == "table", "summary at " .. coord .. " expected table, got " .. type(record))
    check(record.zoneMapID == zoneMapID and record.vendorCount == vendorCount, "summary at " .. coord .. " expected zone/count " .. zoneMapID .. "/" .. vendorCount .. ", got " .. tostring(record.zoneMapID) .. "/" .. tostring(record.vendorCount))
    return node
end

-- Runtime-client coverage only: Retail's actual GetMapRectOnMap returns need
-- live-client verification. The stable rectangles below exercise every shipped key.
local function buildCurrentDataProjectionFixture(data)
    local fixture = { [900] = { mapID = 900, mapType = 2, name = "Fixture continent" } }
    local mapIDs = {}
    for mapID in pairs(data.Nodes) do
        mapIDs[#mapIDs + 1] = mapID
    end
    table.sort(mapIDs)
    for _, mapID in ipairs(mapIDs) do
        fixture[mapID] = { mapID = mapID, mapType = 3, parentMapID = 900, name = "Fixture zone " .. mapID }
    end

    local indexByMapID = {}
    for index, mapID in ipairs(mapIDs) do
        indexByMapID[mapID] = index
    end
    local function rectangleForMap(zoneMapID, continentMapID)
        local index = continentMapID == 900 and indexByMapID[zoneMapID]
        if not index then return nil end
        local column = (index - 1) % 10
        local row = math.floor((index - 1) / 10)
        return column / 10 + 0.01, column / 10 + 0.02, row / 10 + 0.01, row / 10 + 0.02
    end
    return fixture, mapIDs, rectangleForMap
end

-- The per-node faction rule, stated independently of the plugin.
local function expectedShownAt(vendor, mapID, coord, faction)
    local nodeFaction
    if vendor.factionByPosition then
        local positions = vendor.factionByPosition[mapID] or {}
        nodeFaction = positions[coord]
    elseif vendor.factionByMap then
        nodeFaction = vendor.factionByMap[mapID]
    else
        nodeFaction = vendor.faction
    end
    return not nodeFaction or nodeFaction == faction
end

local function runCurrentDataProjectionCoverage()
    local data = { Nodes = realData.Nodes, Vendors = realData.Vendors }
    local fixture, mapIDs, rectangleForMap = buildCurrentDataProjectionFixture(data)
    local handler, _, _, _, setFaction, rectangleStats = loadRuntime({}, "Alliance", nil, data, fixture, rectangleForMap)
    local factionRuns = {
        { key = "Alliance", value = "Alliance" },
        { key = "Horde", value = "Horde" },
        { key = "Neutral", value = nil },
    }
    local knownFactions = { Alliance = true, Horde = true, Neutral = true }
    for _, vendor in pairs(data.Vendors) do
        if vendor.faction and not knownFactions[vendor.faction] then
            knownFactions[vendor.faction] = true
            factionRuns[#factionRuns + 1] = { key = vendor.faction, value = vendor.faction }
        end
    end

    for _, faction in ipairs(factionRuns) do
        setFaction(faction.value)
        local summaries = collect(handler, 900, false)
        local emitted = {}
        for _, node in pairs(summaries) do
            local record = node.record
            if type(record) == "table" and record.kind == "zoneSummary" then
                emitted[record.zoneMapID] = true
            end
        end
        local failures = data.ZoneSummaryProjectionFailures and data.ZoneSummaryProjectionFailures[900]
        failures = failures and failures[faction.key] or {}
        for _, mapID in ipairs(mapIDs) do
            local eligible = false
            for coord, npcID in pairs(data.Nodes[mapID]) do
                local vendor = data.Vendors[npcID]
                if vendor and expectedShownAt(vendor, mapID, coord, faction.value) then
                    eligible = true
                    break
                end
            end
            if eligible then
                local failure = failures[mapID]
                check(emitted[mapID] or (type(failure) == "string" and #failure > 0), "current-data " .. faction.key .. " zone " .. mapID .. " must emit a summary or a projection failure")
            end
        end
    end

    -- The garrison trading posts: the badge each faction gets from the shipped pins and faction rules.
    for _, case in ipairs({
        { faction = "Horde", shown = 525, count = 10, hidden = 582 },
        { faction = "Alliance", shown = 582, count = 4, hidden = 525 },
    }) do
        setFaction(case.faction)
        local counts = {}
        for _, node in pairs(collect(handler, 900, false)) do
            local record = node.record
            if type(record) == "table" and record.kind == "zoneSummary" then counts[record.zoneMapID] = record.vendorCount end
        end
        check(counts[case.shown] == case.count, case.faction .. " badge for map " .. case.shown .. " must count " .. case.count .. ", got " .. tostring(counts[case.shown]))
        check(counts[case.hidden] == nil, case.faction .. " must get no badge for map " .. case.hidden)
    end

    local _, rectangleOrder = rectangleStats()
    local visited = {}
    for _, mapID in ipairs(rectangleOrder) do
        visited[mapID] = true
    end
    local missing = {}
    for _, mapID in ipairs(mapIDs) do
        if not visited[mapID] then
            missing[#missing + 1] = mapID
        end
    end
    check(#missing == 0, "current-data rectangle seam did not visit map IDs: " .. table.concat(missing, ","))
end

local function runNestedProjectionRegression()
    local data = {
        Nodes = {
            [101] = { [10001000] = 1 },
        },
        Vendors = {
            [1] = { name = "Nested vendor", items = {} },
        },
    }
    local fixture = {
        [900] = { mapID = 900, mapType = 2, name = "Fixture continent" },
        [910] = { mapID = 910, mapType = 3, parentMapID = 900, name = "Fixture sub-continent" },
        [101] = { mapID = 101, mapType = 3, parentMapID = 910, name = "Nested zone" },
    }
    local function adjacentRectangles(sourceMapID, targetMapID)
        if sourceMapID == 101 and targetMapID == 910 then
            return 0.2, 0.4, 0.3, 0.5
        end
        if sourceMapID == 910 and targetMapID == 900 then
            return 0.1, 0.3, 0.2, 0.4
        end
        return nil
    end
    local handler, _, _, _, _, rectangleStats = loadRuntime({}, "Alliance", nil, data, fixture, adjacentRectangles)
    local summaries = collect(handler, 900, false)
    checkSummaryAt(summaries, 16002800, 101, 1)
    local calls, order = rectangleStats()
    check(calls == 2 and order[1] == 101 and order[2] == 910, "nested projection must walk adjacent map parents instead of requesting a direct zone-to-continent rectangle")
end

local function runHBDProjectionFallback()
    local data = {
        Nodes = { [101] = { [10001000] = 1 } },
        Vendors = { [1] = { name = "Fallback vendor", items = {} } },
    }
    local fixture = {
        [900] = { mapID = 900, mapType = 2, name = "Fixture continent" },
        [910] = { mapID = 910, mapType = 3, parentMapID = 900, name = "Fallback sub-continent" },
        [101] = { mapID = 101, mapType = 3, parentMapID = 910, name = "Fallback zone" },
    }
    local function hbdTranslation(_, _, sourceMapID, targetMapID)
        if sourceMapID == 101 and targetMapID == 900 then return 0.6, 0.7 end
    end
    local handler = loadRuntime({}, "Alliance", nil, data, fixture, function() return nil end, hbdTranslation)
    local summaries = collect(handler, 900, false)
    checkSummaryAt(summaries, 60007000, 101, 1)
end

local function runWorldProjectionRegression()
    local data = {
        Nodes = {
            [101] = { [10001000] = 1 },
            [102] = { [20002000] = 2 },
        },
        Vendors = {
            [1] = { name = "World-map vendor one", items = {} },
            [2] = { name = "World-map vendor two", items = {} },
        },
    }
    local fixture = {
        [800] = { mapID = 800, mapType = 1, name = "Fixture world" },
        [900] = { mapID = 900, mapType = 2, parentMapID = 800, name = "Fixture continent" },
        [101] = { mapID = 101, mapType = 3, parentMapID = 900, name = "World-map zone" },
        [102] = { mapID = 102, mapType = 3, parentMapID = 900, name = "Second world-map zone" },
    }
    local function adjacentRectangles(sourceMapID, targetMapID)
        if sourceMapID == 900 and targetMapID == 800 then
            return 0.1, 0.3, 0.2, 0.4
        end
        return nil
    end
    local handler, tooltip, _, selectedMap = loadRuntime({}, "Alliance", nil, data, fixture, adjacentRectangles)
    local summaries = collect(handler, 800, false)
    check(countNodes(summaries) == 1, "world map must emit one consolidated summary per continent")
    local worldSummary = summaries[20003000] and summaries[20003000].record
    check(worldSummary and worldSummary.kind == "continentSummary", "world map must emit a continentSummary record")
    check(worldSummary.mapID == 900 and worldSummary.vendorCount == 2, "world continent summary must identify the continent and aggregate its visible vendors")
    local pin = { GetCenter = function() return 0 end }
    handler.OnEnter(pin, 800, 20003000)
    check(tooltip.lines[1] == "Fixture continent" and tooltip.lines[2] == "Vendors: 2" and tooltip.lines[3] == "Click to view continent", "world continent summary tooltip must identify the continent and aggregate count")
    handler.OnClick(pin, "LeftButton", false, 800, 20003000)
    check(selectedMap() == 900, "world continent summary click must open the continent map")
end

-- A vendor with a node on two maps carries a faction per map; each pin and summary follows its own node's map.
local function runFactionByMap()
    local data = {
        Nodes = { [101] = { [10001000] = 7 }, [102] = { [20002000] = 7 } },
        Vendors = { [7] = { name = "Two-map vendor", items = {}, factionByMap = { [101] = "Horde", [102] = "Alliance" } } },
    }
    local fixture = {
        [800] = { mapID = 800, mapType = 1, name = "Fixture world" },
        [900] = { mapID = 900, mapType = 2, parentMapID = 800, name = "Fixture continent" },
        [101] = { mapID = 101, mapType = 3, parentMapID = 900, name = "Horde map" },
        [102] = { mapID = 102, mapType = 3, parentMapID = 900, name = "Alliance map" },
    }
    local function rectangles(sourceMapID, targetMapID)
        if sourceMapID == 101 and targetMapID == 900 then return 0.1, 0.3, 0.2, 0.4 end
        if sourceMapID == 102 and targetMapID == 900 then return 0.5, 0.7, 0.6, 0.8 end
        if sourceMapID == 900 and targetMapID == 800 then return 0.1, 0.3, 0.2, 0.4 end
        return nil
    end
    local handler, _, _, _, setFaction = loadRuntime({}, "Alliance", nil, data, fixture, rectangles)
    local coordOn = { [101] = 10001000, [102] = 20002000 }
    local function summaries(mapID, kind)
        local found = {}
        for _, node in pairs(collect(handler, mapID, false)) do
            local record = node.record
            if type(record) == "table" and record.kind == kind then
                found[#found + 1] = record
            end
        end
        return found
    end
    for _, case in ipairs({ { faction = "Alliance", shown = 102, hidden = 101 }, { faction = "Horde", shown = 101, hidden = 102 } }) do
        setFaction(case.faction)
        for _, minimap in ipairs({ false, true }) do
            check(collect(handler, case.shown, minimap)[coordOn[case.shown]], case.faction .. " must see the two-map vendor on map " .. case.shown)
            check(not collect(handler, case.hidden, minimap)[coordOn[case.hidden]], case.faction .. " must not see the two-map vendor on map " .. case.hidden)
        end
        local zones = summaries(900, "zoneSummary")
        check(#zones == 1 and zones[1].zoneMapID == case.shown and zones[1].vendorCount == 1, case.faction .. " continent must summarize only its own map")
        local world = summaries(800, "continentSummary")
        check(#world == 1 and world[1].vendorCount == 1, case.faction .. " world summary must count the two-map vendor once")
    end
    for _, faction in ipairs({ "Neutral", "none" }) do
        setFaction(faction ~= "none" and faction or nil)
        check(not collect(handler, 101, false)[10001000] and not collect(handler, 102, false)[20002000], faction .. " must not see the two-map vendor on either map")
        check(#summaries(900, "zoneSummary") == 0 and #summaries(800, "continentSummary") == 0, faction .. " must get no summary")
    end
end

-- Badges count the vendors a character can use in each zone. A neutral vendor in two cities,
-- with a label for each pin and no zone of its own, counts once in each city's badge and once in the world badge.
local function runLabelledTwoMapSummary()
    local data = {
        Nodes = { [101] = { [10001000] = 1, [20002000] = 2, [30003000] = 3 }, [102] = { [10001000] = 3, [20002000] = 4 } },
        Vendors = {
            [1] = { name = "Horde seller", zone = "Horde map", faction = "Horde", items = {} },
            [2] = { name = "Another Horde seller", zone = "Horde map", faction = "Horde", items = {} },
            [3] = { name = "Neutral in two cities", items = {}, locationByPosition = {
                [101] = { [30003000] = { subzone = "East Gate" } },
                [102] = { [10001000] = { subzone = "West Gate", areaID = 77 } },
            } },
            [4] = { name = "Alliance seller", zone = "Alliance map", faction = "Alliance", items = {} },
        },
    }
    local fixture = {
        [800] = { mapID = 800, mapType = 1, name = "Fixture world" },
        [900] = { mapID = 900, mapType = 2, parentMapID = 800, name = "Fixture continent" },
        [101] = { mapID = 101, mapType = 3, parentMapID = 900, name = "Horde map" },
        [102] = { mapID = 102, mapType = 3, parentMapID = 900, name = "Alliance map" },
    }
    local function rectangles(sourceMapID, targetMapID)
        if sourceMapID == 101 and targetMapID == 900 then return 0.1, 0.3, 0.2, 0.4 end
        if sourceMapID == 102 and targetMapID == 900 then return 0.5, 0.7, 0.6, 0.8 end
        if sourceMapID == 900 and targetMapID == 800 then return 0.1, 0.3, 0.2, 0.4 end
        return nil
    end
    local handler, _, _, _, setFaction = loadRuntime({}, "Alliance", nil, data, fixture, rectangles)
    local function counts(mapID, kind, idField)
        local found = {}
        for _, node in pairs(collect(handler, mapID, false)) do
            local record = node.record
            if type(record) == "table" and record.kind == kind then
                found[record[idField] or 0] = record.vendorCount
            end
        end
        return found
    end
    for _, case in ipairs({
        { faction = "Horde", zones = { [101] = 3, [102] = 1 }, world = 3 },
        { faction = "Alliance", zones = { [101] = 1, [102] = 2 }, world = 2 },
    }) do
        setFaction(case.faction)
        local zones = counts(900, "zoneSummary", "zoneMapID")
        for zoneMapID, expected in pairs(case.zones) do
            check(zones[zoneMapID] == expected, case.faction .. " badge for map " .. zoneMapID .. " must count " .. expected .. ", got " .. tostring(zones[zoneMapID]))
        end
        local world = counts(800, "continentSummary", "mapID")
        local total = 0
        for _, count in pairs(world) do total = total + count end
        check(total == case.world, case.faction .. " world badge must count " .. case.world .. ", got " .. total)
    end
end

-- The grouped continent loop must test each member node against its own map: group 2405 holds 2405 and 2599, so a group-level lookup would misread 2599's entry.
local function runFactionByMapGrouped()
    local data = {
        Nodes = {
            [2405] = { [10001000] = 1, [10002000] = 2, [10003000] = 3 },
            [2599] = { [20001000] = 1, [20002000] = 2, [20003000] = 3, [20004000] = 4, [20005000] = 4 },
        },
        Vendors = {
            [1] = { name = "Alliance entry on 2599 only", items = {}, factionByMap = { [2599] = "Alliance" } },
            [2] = { name = "Horde on 2405, Alliance on 2599", items = {}, factionByMap = { [2405] = "Horde", [2599] = "Alliance" } },
            [3] = { name = "Horde on both", items = {}, factionByMap = { [2405] = "Horde", [2599] = "Horde" } },
            [4] = { name = "Both sides in Val", items = {},
                factionByPosition = { [2599] = { [20004000] = "Alliance", [20005000] = "Horde" } } },
        },
    }
    local fixture = {
        [2537] = { mapID = 2537, mapType = 2, name = "Quel'Thalas" },
        [2405] = { mapID = 2405, mapType = 3, parentMapID = 2537, name = "Voidstorm" },
        [2599] = { mapID = 2599, mapType = 3, parentMapID = 2537, name = "Val" },
    }
    local function rectangles(sourceMapID, targetMapID)
        if targetMapID == 2537 and sourceMapID == 2405 then return 0.2, 0.4, 0.3, 0.5 end
        if targetMapID == 2537 and sourceMapID == 2599 then return 0.6, 0.8, 0.7, 0.9 end
        return nil
    end
    local handler, _, _, _, setFaction = loadRuntime({}, "Alliance", nil, data, fixture, rectangles)
    local expected = {
        { faction = "Alliance", count = 3 },
        { faction = "Horde", count = 4 },
        { faction = "Neutral", count = 1 },
    }
    for _, case in ipairs(expected) do
        setFaction(case.faction)
        local found, total = nil, 0
        for _, node in pairs(collect(handler, 2537, false)) do
            local record = node.record
            if type(record) == "table" and record.kind == "zoneSummary" then
                total = total + 1
                if record.zoneMapID == 2405 then found = record end
            end
        end
        check(total == 1 and found, case.faction .. " grouped continent view must emit exactly one summary, for group 2405")
        check(found.vendorCount == case.count, case.faction .. " grouped zone must count each eligible vendor once")
    end
end

-- An addon-initiated map change in combat taints Blizzard's pin acquisition, so both summary click paths must refuse it and say why.
local function runSummaryCombatGuard()
    local data = {
        Nodes = { [101] = { [10001000] = 1 } },
        Vendors = { [1] = { name = "Combat guard vendor", items = {} } },
    }
    local fixture = {
        [800] = { mapID = 800, mapType = 1, name = "Fixture world" },
        [900] = { mapID = 900, mapType = 2, parentMapID = 800, name = "Fixture continent" },
        [101] = { mapID = 101, mapType = 3, parentMapID = 900, name = "Guard zone" },
    }
    local function adjacentRectangles(sourceMapID, targetMapID)
        if sourceMapID == 900 and targetMapID == 800 then return 0.1, 0.3, 0.2, 0.4 end
        return nil
    end
    local poiMocks = { mapID = 800, width = 1000, height = 1000, summaryBadges = true }
    local r = { loadRuntime({}, "Alliance", nil, data, fixture, adjacentRectangles, nil, nil, nil, nil, nil, {}, poiMocks) }
    local handler, selectedMap, createdFrames = r[1], r[4], r[14]
    check(poiMocks.provider, "summary map provider must register for the badge path")
    poiMocks.provider:OnMapChanged()
    local badge
    for _, created in ipairs(createdFrames) do
        if created.scripts.OnMouseUp then badge = created end
    end
    check(badge, "world map must render a summary badge with an OnMouseUp handler")

    local inCombat = true
    local messages = {}
    _G.InCombatLockdown = function() return inCombat end
    _G.ERR_NOT_IN_COMBAT = "Combat error text"
    _G.UIErrorsFrame = { AddMessage = function(_, text, red, green, blue) messages[#messages + 1] = { text = text, red = red, green = green, blue = blue } end }

    badge.scripts.OnMouseUp(badge, "LeftButton")
    check(selectedMap() == nil, "badge click in combat must not change the map")
    check(#messages == 1 and messages[1].text == "Combat error text" and messages[1].red == 1.0 and messages[1].green == 0.1 and messages[1].blue == 0.1, "badge click in combat must show the red combat error")
    handler:OnClick("LeftButton", false, 800, 20003000)
    check(selectedMap() == nil, "summary OnClick in combat must not change the map")
    check(#messages == 2 and messages[2].text == "Combat error text", "summary OnClick in combat must show the combat error")
    check(r[3].set == 0, "summary OnClick in combat must return before the waypoint code")

    _G.ERR_NOT_IN_COMBAT = nil
    handler:OnClick("LeftButton", false, 800, 20003000)
    check(messages[3] and messages[3].text == "You can't do that while in combat.", "missing ERR_NOT_IN_COMBAT must fall back to plain English")
    _G.UIErrorsFrame = nil
    badge.scripts.OnMouseUp(badge, "LeftButton")
    check(selectedMap() == nil, "combat guard must still hold without UIErrorsFrame")

    inCombat = false
    badge.scripts.OnMouseUp(badge, "RightButton")
    check(selectedMap() == nil, "badge non-left click must not change the map")
    badge.scripts.OnMouseUp(badge, "LeftButton")
    check(selectedMap() == 900, "badge click out of combat must open the continent map")
    handler:OnClick("LeftButton", false, 800, 20003000)
    check(selectedMap() == 900 and #messages == 3, "summary OnClick out of combat must open the map without an error")
    r[8]()
end

-- Summary badges are pooled, so repeat rebuilds must not create new frames and a reused badge must act on its new node.
local function runSummaryBadgePool()
    local data = {
        Nodes = {
            [101] = { [10001000] = 1 },
            [102] = { [20002000] = 2 },
            [201] = { [30003000] = 3 },
        },
        Vendors = {
            [1] = { name = "Pool vendor one", items = {} },
            [2] = { name = "Pool vendor two", items = {} },
            [3] = { name = "Pool vendor three", items = {} },
        },
    }
    local fixture = {
        [800] = { mapID = 800, mapType = 1, name = "Pool world" },
        [900] = { mapID = 900, mapType = 2, parentMapID = 800, name = "Pool continent A" },
        [901] = { mapID = 901, mapType = 2, parentMapID = 800, name = "Pool continent B" },
        [101] = { mapID = 101, mapType = 3, parentMapID = 900, name = "Pool zone one" },
        [102] = { mapID = 102, mapType = 3, parentMapID = 900, name = "Pool zone two" },
        [201] = { mapID = 201, mapType = 3, parentMapID = 901, name = "Pool zone three" },
    }
    local function rectangles(sourceMapID, targetMapID)
        if targetMapID == 800 and (sourceMapID == 900 or sourceMapID == 901) then
            return sourceMapID == 900 and 0.1 or 0.5, sourceMapID == 900 and 0.3 or 0.7, 0.2, 0.4
        end
        if targetMapID == 900 and (sourceMapID == 101 or sourceMapID == 102) then return 0.1, 0.2, 0.99985, 0.99995 end
        if targetMapID == 901 and sourceMapID == 201 then return 0.1, 0.2, 0.99985, 0.99995 end
        return nil
    end
    local poiMocks = { mapID = 800, width = 1000, height = 1000, summaryBadges = true }
    local r = { loadRuntime({}, "Alliance", nil, data, fixture, rectangles, nil, nil, nil, nil, nil, {}, poiMocks) }
    local tooltip, selectedMap, createdFrames = r[2], r[4], r[14]
    local provider = poiMocks.provider
    check(provider, "summary map provider must register for the badge pool test")

    local function badgeCount()
        local count = 0
        for _, created in ipairs(createdFrames) do
            if created.scripts.OnMouseUp then count = count + 1 end
        end
        return count
    end
    -- Returns the tooltip title and click target of every shown badge, keyed by title.
    local function shownBadges()
        local shown = {}
        for _, created in ipairs(createdFrames) do
            if created.scripts.OnMouseUp and created.shown then
                created.scripts.OnEnter(created)
                local title = tooltip.lines[1]
                check(created.parent ~= _G.UIParent, "a shown badge must be parented to the canvas, not UIParent")
                created.scripts.OnMouseUp(created, "LeftButton")
                shown[title] = selectedMap()
            end
        end
        return shown
    end
    local function showsExactly(expected, message)
        local shown = shownBadges()
        local shownCount, expectedCount = 0, 0
        for title, target in pairs(shown) do
            shownCount = shownCount + 1
            check(expected[title] == target, message .. ": unexpected badge " .. tostring(title) .. " opening " .. tostring(target))
        end
        for _ in pairs(expected) do expectedCount = expectedCount + 1 end
        check(shownCount == expectedCount, message .. ": expected " .. expectedCount .. " shown badges, got " .. shownCount)
    end

    provider:OnMapChanged()
    showsExactly({ ["Pool continent A"] = 900, ["Pool continent B"] = 901 }, "world map")
    check(badgeCount() == 2, "world map must create two badges, got " .. badgeCount())

    poiMocks.mapID = 900
    provider:OnMapChanged()
    showsExactly({ ["Pool zone one"] = 101, ["Pool zone two"] = 102 }, "continent A after a map change")
    check(badgeCount() == 2, "a map change must reuse the pooled badges, got " .. badgeCount())

    poiMocks.mapID = 901
    provider:OnMapChanged()
    showsExactly({ ["Pool zone three"] = 201 }, "continent B after a map change")
    check(badgeCount() == 2, "a smaller badge set must leave the extra pooled badge unused, got " .. badgeCount())

    poiMocks.mapID = 900
    for _ = 1, 25 do
        provider:OnMapChanged()
        provider:OnCanvasScaleChanged()
        provider:OnCanvasSizeChanged()
    end
    showsExactly({ ["Pool zone one"] = 101, ["Pool zone two"] = 102 }, "continent A after repeat rebuilds")
    check(badgeCount() == 2, "repeat rebuilds must not create badge frames, got " .. badgeCount())
end

local function runHomesteadGeographyRegression()
    local data = {
        Nodes = {
            [101] = { [10001000] = 1 },
            [102] = { [20002000] = 2 },
            [103] = { [30003000] = 3 },
            [2405] = { [40004000] = 4 },
            [2599] = { [50005000] = 5 },
            [2444] = { [60006000] = 6 },
            [2694] = { [70007000] = 7 },
            [2576] = { [80008000] = 8 },
            [2512] = { [90009000] = 9 },
            [2509] = { [10001000] = 10 },
        },
        Vendors = {
            [1] = { name = "Broken Isles vendor", items = {} },
            [2] = { name = "Argus vendor", items = {} },
            [3] = { name = "Quel'Thalas vendor", items = {} },
            [4] = { name = "Voidstorm vendor", items = {} },
            [5] = { name = "Val vendor", items = {} },
            [6] = { name = "Slayer's Rise vendor", items = {} },
            [7] = { name = "Harandar vendor", items = {} },
            [8] = { name = "The Den vendor", items = {} },
            [9] = { name = "Coiled Isle vendor", items = {} },
            [10] = { name = "Vault vendor", items = {} },
        },
    }
    local fixture = {
        [800] = { mapID = 800, mapType = 1, name = "Fixture world" },
        [619] = { mapID = 619, mapType = 2, parentMapID = 800, name = "Broken Isles" },
        [905] = { mapID = 905, mapType = 2, parentMapID = 800, name = "Argus" },
        [13] = { mapID = 13, mapType = 2, parentMapID = 800, name = "Eastern Kingdoms" },
        [2537] = { mapID = 2537, mapType = 2, parentMapID = 13, name = "Quel'Thalas" },
        [101] = { mapID = 101, mapType = 3, parentMapID = 619, name = "Broken Isles zone" },
        [102] = { mapID = 102, mapType = 3, parentMapID = 905, name = "Argus zone" },
        [103] = { mapID = 103, mapType = 3, parentMapID = 2537, name = "Quel'Thalas zone" },
        [2405] = { mapID = 2405, mapType = 3, parentMapID = 2537, name = "Voidstorm" },
        [2599] = { mapID = 2599, mapType = 3, parentMapID = 2537, name = "Val" },
        [2444] = { mapID = 2444, mapType = 3, parentMapID = 2537, name = "Slayer's Rise" },
        [2694] = { mapID = 2694, mapType = 3, parentMapID = 2537, name = "Harandar" },
        [2576] = { mapID = 2576, mapType = 3, parentMapID = 2537, name = "The Den" },
        [2512] = { mapID = 2512, mapType = 3, parentMapID = 2537, name = "The Coiled Isle" },
        [2509] = { mapID = 2509, mapType = 3, parentMapID = 2512, name = "Vault of Atal'Utek" },
    }
    local function adjacentRectangles(sourceMapID, targetMapID)
        if targetMapID == 800 and sourceMapID == 619 then return 0.1, 0.3, 0.2, 0.4 end
        if targetMapID == 800 and sourceMapID == 13 then return 0.5, 0.7, 0.6, 0.8 end
        if targetMapID == 619 and sourceMapID == 101 then return 0.1, 0.3, 0.2, 0.4 end
        if targetMapID == 13 and sourceMapID == 2537 then return 0.1, 0.3, 0.2, 0.4 end
        if targetMapID == 2537 and sourceMapID == 103 then return 0.5, 0.7, 0.6, 0.8 end
        if targetMapID == 2537 and sourceMapID == 2405 then return 0.2, 0.4, 0.3, 0.5 end
        if targetMapID == 2537 and sourceMapID == 2599 then return 0.6, 0.8, 0.7, 0.9 end
        if targetMapID == 2537 and sourceMapID == 2444 then return 0.3, 0.5, 0.4, 0.6 end
        if targetMapID == 2537 and sourceMapID == 2576 then return 0.8, 0.9, 0.3, 0.5 end
        if targetMapID == 2537 and sourceMapID == 2576 then return 0.75, 0.9, 0.2, 0.35 end
        if targetMapID == 2537 and sourceMapID == 2413 then return 0.75, 0.9, 0.2, 0.35 end
        if targetMapID == 2537 and sourceMapID == 2512 then return 0.65, 0.8, 0.45, 0.6 end
        if targetMapID == 2512 and sourceMapID == 2509 then return 0.5, 0.7, 0.5, 0.7 end
    end
    local handler = loadRuntime({}, "Alliance", nil, data, fixture, adjacentRectangles)
    local world = collect(handler, 800, false)
    check(countNodes(world) == 2, "world geography must consolidate Argus into Broken Isles and Quel'Thalas into Eastern Kingdoms")
    check(world[20003000] and world[20003000].record.vendorCount == 2, "world Broken Isles summary must include Argus vendors")
    local easternWorldSummary
    for _, node in pairs(world) do
        if node.record.mapID == 13 then easternWorldSummary = node.record end
    end
    local worldMapIDs = {}
    for _, node in pairs(world) do worldMapIDs[#worldMapIDs + 1] = tostring(node.record.mapID) end
    check(easternWorldSummary, "world Eastern Kingdoms summary must include Quel'Thalas vendors: " .. table.concat(worldMapIDs, ","))
    local easternKingdoms = collect(handler, 13, false)
    local easternZoneSummary
    for _, node in pairs(easternKingdoms) do
        if node.record.zoneMapID == 103 then easternZoneSummary = node.record end
    end
    check(countNodes(easternKingdoms) == 1 and easternZoneSummary, "Eastern Kingdoms view must show the Quel'Thalas overlay zone")
    local quelThalas = collect(handler, 2537, false)
    local voidstormSummary
    for _, node in pairs(quelThalas) do
        if node.record.zoneMapID == 2405 then voidstormSummary = node.record end
    end
    check(voidstormSummary, "Quel'Thalas map must retain its native Voidstorm zone summary")
    check(countNodes(quelThalas) == 4, "Quel'Thalas map must consolidate the Midnight sub-zone clusters")
    local voidstormCount = 0
    local harandarCount = 0
    for _, node in pairs(quelThalas) do
        if node.record.zoneMapID == 2405 then voidstormCount = node.record.vendorCount end
        if node.record.zoneMapID == 2694 then harandarCount = node.record.vendorCount end
    end
    check(voidstormCount == 3 and harandarCount == 2, "Quel'Thalas cluster badges must aggregate Voidstorm/Val/Slayer's Rise and Harandar/The Den")
    local coiledCount = 0
    for _, node in pairs(quelThalas) do
        if node.record.zoneMapID == 2512 then coiledCount = node.record.vendorCount end
    end
    check(coiledCount == 2, "The Coiled Isle badge must include the Vault of Atal'Utek child map, got " .. tostring(coiledCount))
end

local function findCreatedFrame(createdFrames, name)
    for _, created in ipairs(createdFrames) do
        if created.name == name then return created end
    end
end

local function runFactionByPosition()
    local data = {
        Nodes = {
            [101] = { [10001000] = 7, [10001001] = 7 },
            [102] = { [20002000] = 8, [20002001] = 8 },
            [103] = { [30003000] = 9, [30003001] = 9 },
        },
        Vendors = {
            [7] = { name = "Faction-specific positions", items = {},
                factionByPosition = { [101] = { [10001000] = "Alliance", [10001001] = "Horde" } } },
            [8] = { name = "Restricted and unrestricted positions", items = {},
                factionByPosition = { [102] = { [20002000] = "Alliance" } } },
            [9] = { name = "Two unrestricted positions", items = {} },
        },
    }
    local fixture = {
        [800] = { mapID = 800, mapType = 1, name = "Fixture world" },
        [900] = { mapID = 900, mapType = 2, parentMapID = 800, name = "Fixture continent" },
        [101] = { mapID = 101, mapType = 3, parentMapID = 900, name = "Faction zone" },
        [102] = { mapID = 102, mapType = 3, parentMapID = 900, name = "Mixed zone" },
        [103] = { mapID = 103, mapType = 3, parentMapID = 900, name = "Unrestricted zone" },
    }
    local function rectangles(sourceMapID, targetMapID)
        if targetMapID == 800 and sourceMapID == 900 then return 0.1, 0.3, 0.2, 0.4 end
        if targetMapID == 900 then
            if sourceMapID == 101 then return 0.1, 0.3, 0.2, 0.4 end
            if sourceMapID == 102 then return 0.4, 0.6, 0.5, 0.7 end
            if sourceMapID == 103 then return 0.7, 0.9, 0.2, 0.4 end
        end
    end
    local handler, _, waypoint, _, setFaction, _, _, restore, _, _, _, _, _, createdFrames =
        loadRuntime({}, "Alliance", nil, data, fixture, rectangles)
    local cases = {
        { faction = "Alliance", first = 10001000, bothMixed = true, total = 3 },
        { faction = "Horde", first = 10001001, bothMixed = false, total = 3 },
        { faction = "Neutral", bothMixed = false, total = 2 },
    }
    for _, case in ipairs(cases) do
        setFaction(case.faction)
        for _, minimap in ipairs({ false, true }) do
            local opposing = collect(handler, 101, minimap)
            check(case.first and countNodes(opposing) == 1 and opposing[case.first]
                or not case.first and countNodes(opposing) == 0, case.faction .. " saw the wrong faction-specific position")
            local mixed = collect(handler, 102, minimap)
            check(mixed[20002001] and (mixed[20002000] ~= nil) == case.bothMixed,
                case.faction .. " did not preserve the unrestricted position")
            check(countNodes(collect(handler, 103, minimap)) == 2, case.faction .. " must see both unrestricted pins")
        end
        local continent = collect(handler, 900, false)
        check(countNodes(continent) == case.total, case.faction .. " got the wrong number of zone summaries")
        if case.first then checkSummaryAt(continent, 20003000, 101, 1) end
        checkSummaryAt(continent, 50006000, 102, 1)
        checkSummaryAt(continent, 80003000, 103, 1)
        local world = collect(handler, 800, false)
        local record = world[20003000] and world[20003000].record
        check(countNodes(world) == 1 and record and record.kind == "continentSummary"
            and record.vendorCount == case.total, case.faction .. " world summary must count each eligible vendor once")
    end

    setFaction("Alliance")
    local pin = _G.CreateFrame("Button")
    handler.OnEnter(pin, 101, 10001001)
    handler.OnClick(pin, "LeftButton", false, 101, 10001001)
    check(not findCreatedFrame(createdFrames, "HandyNotesHomesteadTooltip") and waypoint.set == 0,
        "an ineligible position must not open a tooltip or set a waypoint")
    handler.OnEnter(pin, 101, 10001000)
    handler.OnClick(pin, "LeftButton", false, 101, 10001000)
    local tooltip = findCreatedFrame(createdFrames, "HandyNotesHomesteadTooltip")
    check(tooltip and tooltip.shown and waypoint.set == 1, "the eligible position must retain tooltip and waypoint behavior")
    restore()
end

local function visibleFrameText(frame)
    local lines = {}
    for _, line in ipairs(frame.lines or {}) do lines[#lines + 1] = line end
    for _, line in ipairs(frame.fontStrings) do
        if line.shown and line.text then lines[#lines + 1] = line.text end
    end
    if frame.content then
        for _, line in ipairs(frame.content.fontStrings) do
            if line.shown and line.text then lines[#lines + 1] = line.text end
        end
    end
    return table.concat(lines, "\n")
end

local function runVendorTooltipSearch()
    local shortItems = {}
    for itemID = 1, 15 do shortItems[#shortItems + 1] = { id = itemID } end
    local shortData = {
        Nodes = { [101] = { [10001000] = 1 } },
        Vendors = { [1] = { name = "Short vendor", items = shortItems } },
    }
    local shortRuntime = { loadRuntime({}, "Alliance", nil, shortData) }
    local shortHandler, sharedTooltip, _, _, _, _, _, shortRestore, _, _, _, shortEditBoxes, _, shortFrames, shortHookCount = unpack(shortRuntime)
    local shortPin = _G.CreateFrame("Button")
    shortHandler.OnEnter(shortPin, 101, 10001000)
    local plainTooltip = findCreatedFrame(shortFrames, "HandyNotesHomesteadTooltip")
    check(plainTooltip and plainTooltip.frameType == "GameTooltip" and plainTooltip.template == "GameTooltipTemplate",
        "15 wares must use HNH's dedicated plain GameTooltip")
    check(plainTooltip.owner == shortPin and plainTooltip.strata == "TOOLTIP" and plainTooltip.clamped,
        "plain tooltip must be tooltip-strata, clamped, and owned by its pin")
    check(#shortEditBoxes == 0 and not findCreatedFrame(shortFrames, "HandyNotesHomesteadWaresTooltip"),
        "plain path must not create the interactive frame or search box")
    check(not string.find(table.concat(plainTooltip.lines, "\n"), "Search", 1, true),
        "plain tooltip must not render search controls")
    check(sharedTooltip.hookInstallations == 0 and shortHookCount() == 2,
        "plain path must install exactly its pin-hide and map-hide teardown hooks, and none on the shared GameTooltip")
    shortHandler.OnLeave(shortPin, 101, 10001000)
    check(not plainTooltip.shown, "plain tooltip must hide as soon as its pin is left")

    shortHandler.OnEnter(shortPin, 101, 10001000)
    check(plainTooltip.shown, "re-hovering a short vendor must reopen the plain tooltip")
    check(shortPin.scripts.OnHide, "plain path must hook its pin's OnHide")
    shortPin.scripts.OnHide(shortPin)
    check(not plainTooltip.shown, "hiding a short vendor's pin must hide the plain tooltip")
    plainTooltip.shown = true
    shortHandler.OnLeave(shortPin, 101, 10001000)
    check(plainTooltip.shown, "hiding the pin must clear the hover token, leaving OnLeave nothing to close")

    shortHandler.OnEnter(shortPin, 101, 10001000)
    check(_G.WorldMapFrame.scripts.OnHide, "plain path must hook the world map's OnHide")
    _G.WorldMapFrame.scripts.OnHide(_G.WorldMapFrame)
    check(not plainTooltip.shown, "hiding the map must hide the plain tooltip")
    check(shortHookCount() == 2, "plain-path teardown hooks must install once, not once per hover")
    shortRestore()

    local longItems = {}
    for itemID = 1, 16 do
        longItems[#longItems + 1] = { id = itemID, currencies = { { id = itemID == 1 and 100 or 200, amount = itemID } } }
    end
    local data = {
        Nodes = { [101] = { [10001000] = 1, [20002000] = 2, [30003000] = 3, [40004000] = 4 } },
        Vendors = {
            [1] = {
                name = "Search vendor",
                items = longItems,
            },
            [2] = { name = "Retarget vendor", items = longItems },
            [3] = { name = "Short retarget vendor", items = shortItems },
            [4] = { name = "Forty ware vendor", items = {} },
        },
    }
    local itemNames = { [1] = "Crystal Vase", [2] = "Weathered Banner" }
    for itemID = 3, 40 do itemNames[itemID] = "Ware " .. itemID end
    for itemID = 1, 40 do data.Vendors[4].items[#data.Vendors[4].items + 1] = { id = itemID } end
    local currencyNames = { [100] = "Trader's Tender", [200] = "Honor" }
    local runtime = {
        loadRuntime({}, "Alliance", nil, data, nil, nil, nil, nil, itemNames, currencyNames),
    }
    local handler, tooltip, _, _, _, _, _, restore, _, setItemCached, itemLoadCallbacks, editBoxes, timers, createdFrames, hookCount = unpack(runtime)
    local pin = _G.CreateFrame("Button")
    handler.OnEnter(pin, 101, 10001000)
    check(hookCount() == 2, "the first long hover must install exactly its pin-hide and map-hide teardown hooks")
    local interactive = findCreatedFrame(createdFrames, "HandyNotesHomesteadWaresTooltip")
    check(interactive and interactive.frameType == "GameTooltip" and interactive.template == "GameTooltipTemplate"
        and interactive.mouseEnabled, "16 wares must use HNH's own GameTooltip so it looks like the plain one")
    check(interactive.owner == pin, "interactive tooltip must be owned by its pin")
    local anchor = interactive.points and interactive.points[1]
    check(anchor and anchor[1] == "TOPLEFT" and anchor[2] == pin and anchor[3] == "TOPRIGHT",
        "interactive tooltip must butt against the pin's edge so the cursor can cross onto it")
    check(#interactive.points == 1 and interactive.anchorPin == nil,
        "the anchor is decided once, after the first render, not on every render")
    check(interactive.strata == "TOOLTIP" and interactive.clamped and interactive.shown,
        "interactive frame must be tooltip-strata, clamped, and visible")
    local scrolling
    for _, created in ipairs(createdFrames) do
        if created.frameType == "ScrollFrame" then scrolling = created end
    end
    check(not scrolling, "interactive tooltip must render a window of tooltip lines, not a scroll frame")
    local scrollBar = interactive.scrollBar
    check(scrollBar and scrollBar.template == "MinimalScrollBar" and scrollBar.parent == interactive,
        "interactive tooltip must carry a MinimalScrollBar")
    check(scrollBar.shown and interactive.padding and interactive.padding.right > 0 and interactive.padding.bottom > 0,
        "a scrollable list must show the bar and reserve tooltip padding for bar and search box")
    check(interactive.minimumWidth and interactive.minimumWidth > 0, "interactive tooltip must pin a minimum width")
    check(#editBoxes == 1, "interactive path must create one reusable search input")
    check(tooltip.hookInstallations == 0, "interactive path must not hook the shared GameTooltip")

    local searchBox = editBoxes[1]
    check(searchBox.parent == interactive and searchBox.points[1][3] == "BOTTOMLEFT",
        "search input must stay at the bottom of the interactive frame")
    check(string.find(visibleFrameText(interactive), "Search vendor", 1, true),
        "interactive tooltip must render its vendor header")
    check(searchBox.template == "SearchBoxTemplate" and searchBox.Instructions.text == "Search",
        "search box must be Blizzard's SearchBoxTemplate with HNH's placeholder")
    check(string.find(visibleFrameText(interactive), "Items:", 1, true),
        "interactive tooltip must render the same Items: header as the plain tooltip")
    check(pin.scripts.OnHide, "interactive tooltip must close when its pin hides")
    interactive.scripts.OnMouseWheel(interactive, -1)
    check(interactive.scrollOffset == 1 and string.find(visibleFrameText(interactive), "Ware 16", 1, true),
        "a 16-item vendor must show ware 16 after scrolling to the end")
    check(scrollBar.scrollPercentage == 1, "wheel scrolling must move the scroll bar thumb")
    -- Width is measured from one full-list render per vendor (2 ClearLines on
    -- the first render), then frozen: each wheel tick is a single window render
    -- that re-applies the measured width rather than re-measuring.
    check(interactive.clearCalls == 3, "first render measures once; a wheel tick renders once, got " .. tostring(interactive.clearCalls))
    interactive.width = 333
    interactive.scripts.OnMouseWheel(interactive, -1)
    check(interactive.clearCalls == 3 and interactive.scrollOffset == 1,
        "a wheel tick already at the end must not re-render")
    local setsBefore = scrollBar.scrollSets
    scrollBar:SetScrollPercentage(0)
    check(interactive.scrollOffset == 0 and string.find(visibleFrameText(interactive), "Ware 1", 1, true)
        and scrollBar.scrollSets == setsBefore + 2,
        "dragging the scroll bar must re-render the window once (the nested OnScroll from the bar sync is a no-op)")
    check(interactive.clearCalls == 4 and interactive.minimumWidth == 300,
        "scrolling must reuse the width measured at open, not re-measure")
    -- Holding the thumb fires OnScroll every frame at the same percentage.
    for _ = 1, 30 do scrollBar:SetScrollPercentage(0) end
    check(interactive.clearCalls == 4 and interactive.scrollOffset == 0,
        "an OnScroll that resolves to the current row offset must not re-render")
    interactive.scripts.OnMouseWheel(interactive, 1)
    check(interactive.clearCalls == 4, "a wheel tick already at the top must not re-render")
    check(interactive.padding.right >= 24,
        "right padding must fit MinimalScrollBar's 17px stepper arrows, not just its 8px track")

    interactive.mouseOver = true
    handler.OnLeave(pin, 101, 10001000)
    check(interactive.shown, "pin leave must keep the frame open while the cursor crosses onto it")
    interactive.mouseOver = nil
    -- A narrowing search shrinks the tooltip away from a stationary cursor;
    -- focus in the search box must hold it open until focus is gone.
    searchBox.focused = true
    interactive.scripts.OnLeave(interactive)
    check(interactive.shown and searchBox.focused, "a focused search box must hold the tooltip open through a leave")
    searchBox:ClearFocus()
    check(not interactive.shown and searchBox.templateFocusLost == 1,
        "losing search focus off the tooltip must close it via the template's own focus-lost handler")
    handler.OnEnter(pin, 101, 10001000)
    searchBox.focused = true
    interactive.mouseOver = true
    searchBox:ClearFocus()
    check(interactive.shown, "losing search focus while still over the tooltip must leave it open")
    interactive.mouseOver = nil
    check(interactive.scripts.OnLeave, "interactive frame must close when its own cursor leaves")
    searchBox.focused = nil
    interactive.scripts.OnLeave(interactive)
    check(not interactive.shown and not searchBox.focused,
        "interactive frame leave without search focus must close the frame")

    handler.OnEnter(pin, 101, 10001000)
    searchBox.focused = true
    pin.scripts.OnHide(pin)
    check(not interactive.shown and not searchBox.focused,
        "hiding the pin must close the frame and clear search focus")

    handler.OnEnter(pin, 101, 10001000)
    searchBox.focused = true
    local retargetPin = _G.CreateFrame("Button")
    handler.OnEnter(retargetPin, 101, 20002000)
    check(interactive.shown and not searchBox.focused,
        "re-targeting must clear search focus before reusing the frame")

    searchBox.focused = true
    WorldMapFrame.scripts.OnHide(WorldMapFrame)
    check(not interactive.shown and not searchBox.focused,
        "hiding the map must close the frame and clear search focus")

    handler.OnEnter(pin, 101, 10001000)
    searchBox.focused = true
    handler.OnEnter(_G.CreateFrame("Button"), 101, 30003000)
    check(not interactive.shown and not searchBox.focused,
        "opening a short vendor must close the long frame and clear search focus")

    handler.OnEnter(pin, 101, 10001000)
    searchBox.focused = nil
    check(interactive.scripts.OnKeyDown, "interactive frame must receive keys without search focus")
    check(interactive.keyboardEnabled == true, "interactive frame must take keyboard input from creation")
    searchBox:SetText("weathered")
    interactive.scripts.OnKeyDown(interactive, "A")
    local calls = interactive.propagateCalls
    check(interactive.shown and calls[#calls] == true,
        "an ordinary key must pass through to the game and leave the tooltip open")
    interactive.scripts.OnKeyDown(interactive, "ESCAPE")
    calls = interactive.propagateCalls
    check(not interactive.shown and calls[#calls] == false,
        "frame-level Escape must consume the key and close the tooltip")

    handler.OnEnter(pin, 101, 10001000)
    searchBox.focused = true
    searchBox.scripts.OnEscapePressed(searchBox)
    check(not interactive.shown and not searchBox.focused, "search-box Escape must close the frame and drop focus")

    handler.OnEnter(pin, 101, 10001000)
    searchBox.focused = true
    interactive.mouseOver = true -- the cursor is on the box when Enter is pressed
    searchBox.scripts.OnEnterPressed(searchBox)
    check(not searchBox.focused and interactive.shown, "Enter must drop search focus and keep the tooltip open")

    searchBox:SetText("trad")
    searchBox:SetText("tender")
    check(searchBox.templateTextChanged and searchBox.templateTextChanged >= 2,
        "search box text changes must still run SearchBoxTemplate's own handler (icon/clear button)")
    check(#timers == 3 and timers[2].timer.cancelled, "vendor tooltip search must debounce obsolete queries")
    timers[3].callback()
    local tenderLines = visibleFrameText(interactive)
    check(string.find(tenderLines, "Crystal Vase", 1, true), "currency query must retain the matching ware")
    check(not string.find(tenderLines, "Weathered Banner", 1, true), "currency query must exclude non-matching wares")

    searchBox:SetText("weathered")
    timers[4].callback()
    local itemLines = visibleFrameText(interactive)
    check(string.find(itemLines, "Weathered Banner", 1, true), "item-name query must retain the matching ware")
    check(not string.find(itemLines, "Crystal Vase", 1, true), "item-name query must exclude non-matching wares")

    searchBox:SetText("missing")
    timers[5].callback()
    check(string.find(visibleFrameText(interactive), "No results found", 1, true),
        "no-match query must report the empty result")
    check(not scrollBar.shown and interactive.padding.right == 0,
        "a list that fits must hide the scroll bar and drop its padding")

    handler.OnEnter(retargetPin, 101, 20002000)
    check(interactive.shown and string.find(visibleFrameText(interactive), "Retarget vendor", 1, true),
        "entering another pin must retarget the reusable interactive frame")
    check(searchBox.text == "", "re-opening or retargeting must clear the search text")
    local fortyPin = _G.CreateFrame("Button")
    handler.OnEnter(fortyPin, 101, 40004000)
    for _ = 1, 40 do interactive.scripts.OnMouseWheel(interactive, -1) end
    check(interactive.scrollOffset == 25 and string.find(visibleFrameText(interactive), "Ware 40", 1, true),
        "a 40-item vendor must show ware 40 after scrolling to the end")

    -- A pin low on the screen: hanging ~300px down from its top would overhang
    -- the screen and clamping would slide the tooltip off the pin. It must
    -- rise from the pin's bottom instead, in screen pixels (canvas pins are scaled).
    local lowPin = _G.CreateFrame("Button")
    -- 400 pin units at scale 0.5 = 200 screen px: unscaled it would (wrongly) look like room for 300.
    lowPin.top = 400; lowPin.effectiveScale = 0.5
    interactive.height = 300
    handler.OnEnter(lowPin, 101, 40004000)
    anchor = interactive.points[1]
    check(#interactive.points == 1 and anchor[1] == "BOTTOMLEFT" and anchor[2] == lowPin and anchor[3] == "BOTTOMRIGHT",
        "a pin without room below (in screen pixels, pin scale applied) must anchor the tooltip rising from its bottom")
    -- 350 screen px of room for a 300-unit tooltip that is drawn at scale 1.2 = 360 px: still no room.
    lowPin.top = 350; lowPin.effectiveScale = 1
    interactive.effectiveScale = 1.2
    handler.OnEnter(lowPin, 101, 40004000)
    check(interactive.points[1][1] == "BOTTOMLEFT", "the tooltip's own scale must count toward the height it needs")
    interactive.effectiveScale = 1
    handler.OnEnter(lowPin, 101, 40004000)
    check(interactive.points[1][1] == "TOPLEFT", "a pin with room below hangs the tooltip down from its top edge")
    -- Height not valid on the first render: hold the anchor decision for a later render, do not re-anchor after.
    lowPin.top = 400; lowPin.effectiveScale = 0.5
    interactive.height = 0
    handler.OnEnter(lowPin, 101, 40004000)
    check(interactive.anchorPin == lowPin and interactive.points[1][1] == "TOPLEFT",
        "a zero height must not decide the anchor; the pin is held for a later render")
    interactive.height = 300
    interactive.scripts.OnMouseWheel(interactive, -1)
    check(interactive.anchorPin == nil and interactive.points[1][1] == "BOTTOMLEFT",
        "the first render with a usable height anchors by room")
    interactive.scripts.OnMouseWheel(interactive, -1)
    check(#interactive.points == 1, "later renders must not re-anchor")

    -- Width measure: query-independent and keyed on resolved names.
    interactive.width = 333
    handler.OnEnter(retargetPin, 101, 20002000)
    check(interactive.minimumWidth == 333, "a fresh vendor hover re-measures the width")
    local clears = interactive.clearCalls
    searchBox:SetText("nothing-matches")
    timers[#timers].callback()
    check(string.find(visibleFrameText(interactive), "No results found", 1, true)
        and interactive.minimumWidth == 333 and interactive.clearCalls == clears + 1,
        "a search must neither re-measure nor narrow the frozen width")
    interactive.width = 0
    handler.OnEnter(fortyPin, 101, 40004000)
    check(interactive.minimumWidth == 240 and interactive.measuredVendor == nil,
        "a zero width measurement must not be frozen; the next render measures again")
    interactive.width = 400
    interactive.scripts.OnMouseWheel(interactive, -1)
    check(interactive.minimumWidth == 400, "after a zero measurement the next render re-measures")

    -- Cold names plus a query typed mid-load: the re-measure when names arrive
    -- must render every ware, not the matches, or a narrow width is frozen.
    interactive.width = nil
    interactive.GetWidth = function(self)
        local chars = 0
        for _, line in ipairs(self.lines) do chars = chars + #line end
        return 200 + chars
    end
    handler.OnEnter(retargetPin, 101, 20002000)
    handler.OnEnter(fortyPin, 101, 40004000)
    local fullWidth = interactive.minimumWidth
    setItemCached(false)
    handler.OnEnter(retargetPin, 101, 20002000)
    local loadsBefore = #itemLoadCallbacks
    handler.OnEnter(fortyPin, 101, 40004000)
    check(#itemLoadCallbacks == loadsBefore + 40, "a cold 40-ware hover registers one load callback per ware")
    check(interactive.minimumWidth < fullWidth, "unresolved names measure narrower than the real names")
    searchBox:SetText("ware 4")
    timers[#timers].callback()
    setItemCached(true)
    clears = interactive.clearCalls
    itemLoadCallbacks[loadsBefore + 1]()
    check(interactive.clearCalls == clears + 2 and interactive.minimumWidth == fullWidth,
        "names arriving mid-search must re-measure once from every ware, ignoring the query")
    itemLoadCallbacks[loadsBefore + 2]()
    check(interactive.clearCalls == clears + 3, "a further load callback with no new names must not re-measure")
    WorldMapFrame.scripts.OnHide(WorldMapFrame)
    check(not interactive.shown, "hiding the map must close the interactive frame")
    check(hookCount() == 6,
        "the interactive path must install one pin-hide hook per hovered pin (pin, retarget, the short-vendor pin, forty, low) plus the single shared map-hide hook")
    restore()
end

-- Item-based costs (reagents such as Spare Parts, Polished Pet Charms) render like Homestead: a resolved icon,
-- a resolved name fallback, or "(other cost)", never the raw item ID. Tooltip search also matches the reagent's name.

-- Finds the first frame line whose text starts with `prefix` (exact-match
-- helper, not a substring find, so a stray appended marker is caught).
local function findLine(frame, prefix)
    for _, line in ipairs(frame.lines) do
        if type(line) == "string" and line:sub(1, #prefix) == prefix then
            return line
        end
    end
end

local function runVendorCostRender()
    local wareIcon = { id = 500, price = 12345, currencies = { { id = 3392, amount = 25 } }, items = { { id = 777, amount = 3 } } }
    local wareName = { id = 501, price = 100, items = { { id = 778, amount = 3 } } }
    local wareUnknown = { id = 502, price = 100, items = { { id = 779, amount = 3 } } }
    local wareOtherCost = { id = 503, otherCost = true }
    local wareNoReagent = { id = 504, price = 50 }
    local items = { wareIcon, wareName, wareUnknown, wareOtherCost, wareNoReagent }
    -- Padding pushes the vendor past LONG_WARES_THRESHOLD so the interactive
    -- tooltip (with its search box) renders, not the plain path.
    for itemID = 600, 615 do items[#items + 1] = { id = itemID, price = 1 } end

    local data = {
        Nodes = { [101] = { [10001000] = 1 } },
        Vendors = { [1] = { name = "Cost render vendor", items = items } },
    }
    local itemNames = {
        [500] = "Ware Icon", [501] = "Ware Name", [502] = "Ware Unknown",
        [503] = "Ware Other Cost", [504] = "Ware No Reagent",
        [778] = "Polished Pet Charm",
    }
    local itemIcons = { [777] = 4242 }
    local currencyNames = { [3392] = "Trader's Tender" }
    local handler, _, _, _, _, _, _, restore, _, _, _, editBoxes, timers, createdFrames =
        loadRuntime({}, "Alliance", nil, data, nil, nil, nil, nil, itemNames, currencyNames, itemIcons)
    local pin = _G.CreateFrame("Button")
    handler.OnEnter(pin, 101, 10001000)
    local interactive = findCreatedFrame(createdFrames, "HandyNotesHomesteadWaresTooltip")
    check(interactive, "cost-render vendor must use the interactive tooltip")

    -- (a)/(e): a resolved icon renders "<amount> |T<icon>:0:0|t"; ordering
    -- is gold, then currency, then item, joined by " + " — and nothing
    -- trails it (exact match, not a substring find, so a stray appended
    -- marker would be caught).
    local iconLine = findLine(interactive, "Ware Icon")
    check(iconLine == "Ware Icon12345 + 25 Trader's Tender + 3 |T4242:0:0|t",
        "resolved-icon cost must render gold + currency + item in that order and nothing else, got " .. tostring(iconLine))

    -- (b): no icon but a resolved name -> "<amount> <name>".
    local nameLine = findLine(interactive, "Ware Name")
    check(nameLine == "Ware Name100 + 3 Polished Pet Charm",
        "an unresolved icon with a resolved name must render the reagent's name, got " .. tostring(nameLine))

    -- (c): neither icon nor name -> the honest marker, never the raw item ID.
    local unknownLine = findLine(interactive, "Ware Unknown")
    check(unknownLine == "Ware Unknown100 + |cFFB3B3B3(other cost)|r",
        "a reagent with neither icon nor name must fall back to the other-cost marker, got " .. tostring(unknownLine))
    check(not (unknownLine and string.find(unknownLine, "779", 1, true)), "the raw reagent item ID must never reach the tooltip")

    -- (d): a namedCosts-only row (otherCost, no price/currencies/items) still renders the marker.
    local otherCostLine = findLine(interactive, "Ware Other Cost")
    check(otherCostLine == "Ware Other Cost|cFFB3B3B3(other cost)|r",
        "an otherCost-only row must still render the other-cost marker, got " .. tostring(otherCostLine))

    -- (f): reagent-name search keeps a ware carrying that reagent and hides
    -- a ware with no reagent cost at all.
    local searchBox = editBoxes[1]
    searchBox:SetText("polished")
    timers[#timers].callback()
    local searched = visibleFrameText(interactive)
    check(string.find(searched, "Ware Name", 1, true), "reagent-name search must keep a ware carrying that reagent")
    check(not string.find(searched, "Ware No Reagent", 1, true), "reagent-name search must hide a ware with no matching reagent")

    restore()
end

-- A reagent cost degraded on first render (no icon, no name) must not freeze: it requests the item data and
-- self-corrects once it resolves, like the ware-name path. Plain-tooltip coverage.
local function runVendorCostRenderColdToWarm()
    local ware = { id = 900, price = 50, items = { { id = 779, amount = 3 } } }
    local itemIcons = {}
    local data = {
        Nodes = { [101] = { [10001000] = 1 } },
        Vendors = { [1] = { name = "Cold reagent vendor", items = { ware } } },
    }
    local itemNames = { [900] = "Cold Ware" }
    local handler, _, _, _, _, _, _, restore, _, _, itemLoadCallbacks, _, _, createdFrames, _, _, itemLoadCallbacksByID =
        loadRuntime({}, "Alliance", nil, data, nil, nil, nil, nil, itemNames, nil, itemIcons)

    local pin = _G.CreateFrame("Button")
    handler.OnEnter(pin, 101, 10001000)
    local plainTooltip = findCreatedFrame(createdFrames, "HandyNotesHomesteadTooltip")
    check(plainTooltip, "single-ware cost-render vendor must use the plain tooltip")
    local coldLine = findLine(plainTooltip, "Cold Ware")
    check(coldLine == "Cold Ware50 + |cFFB3B3B3(other cost)|r",
        "a cold reagent must render the marker on first hover, got " .. tostring(coldLine))
    check(itemLoadCallbacksByID[779],
        "a load must be requested for the cold reagent (A2) — none was recorded")

    -- Warm the reagent up (as if its data just arrived) and fire its
    -- recorded load callback exactly the way RequestItemLoad's
    -- ContinueOnItemLoad handler would.
    itemIcons[779] = 4242
    local loadsBefore = #itemLoadCallbacks
    itemLoadCallbacksByID[779]()
    check(#itemLoadCallbacks == loadsBefore, "firing an existing load callback must not register a new one")
    local warmLine = findLine(plainTooltip, "Cold Ware")
    check(warmLine == "Cold Ware50 + 3 |T4242:0:0|t",
        "a resolved reagent must self-correct on the triggered re-render instead of staying frozen, got " .. tostring(warmLine))
    check(type(ware.costCache) == "table" and #ware.costCache == 1 and ware.costCache[1] == "50 + 3 |T4242:0:0|t",
        "a fully resolved cost must now be memoized, got " .. tostring(ware.costCache))

    restore()
end

-- Same scenario on the interactive path: a reagent resolving after the width was measured must trigger a
-- re-measure, not keep the narrower frozen width.
local function runVendorCostRenderInteractiveRemeasure()
    local coldWare = { id = 900, price = 50, items = { { id = 779, amount = 3 } } }
    local items = { coldWare }
    for itemID = 700, 715 do items[#items + 1] = { id = itemID, price = 1 } end
    local itemIcons = {}
    local data = {
        Nodes = { [101] = { [10001000] = 1 } },
        Vendors = { [1] = { name = "Cold reagent interactive vendor", items = items } },
    }
    local itemNames = { [900] = "Cold Ware" }
    local handler, _, _, _, _, _, _, restore, _, _, _, _, _, createdFrames, _, _, itemLoadCallbacksByID =
        loadRuntime({}, "Alliance", nil, data, nil, nil, nil, nil, itemNames, nil, itemIcons)

    local pin = _G.CreateFrame("Button")
    handler.OnEnter(pin, 101, 10001000)
    local interactive = findCreatedFrame(createdFrames, "HandyNotesHomesteadWaresTooltip")
    check(interactive, "17-item vendor must use the interactive tooltip")
    local measuredBefore = interactive.minimumWidth
    check(itemLoadCallbacksByID[779],
        "a load must be requested for the cold reagent on the interactive path")

    -- Resolve the reagent (would widen the rendered cost column) and fire
    -- its callback; a bumped mock width proves whether a re-measure ran.
    itemIcons[779] = 4242
    interactive.width = measuredBefore + 500
    itemLoadCallbacksByID[779]()
    check(interactive.minimumWidth == measuredBefore + 500,
        "a reagent resolving after the width was measured must trigger a re-measure, got " .. tostring(interactive.minimumWidth))

    restore()
end

-- The location line prefers the client's area and map names and falls back to the shipped English text.
local function runVendorLocationLine()
    local function wares(count)
        local items = {}
        for itemID = 1, count do items[#items + 1] = { id = itemID, price = 1 } end
        return items
    end
    local data = {
        Nodes = {
            [101] = { [10001000] = 1, [20002000] = 2, [30003000] = 3, [40004000] = 4,
                [50005000] = 6, [50005001] = 6, [60006000] = 7, [60006001] = 7 },
            [84] = { [10001000] = 5, [30003000] = 8, [40004000] = 9 },
            [85] = { [20002000] = 5, [30003000] = 8, [40004000] = 9 },
            [86] = { [30003000] = 8, [40004000] = 9 },
        },
        Vendors = {
            [1] = { name = "Vendor P", zone = "Old Zone", subzone = "Old Inn", areaID = 501, items = wares(2) },
            [2] = { name = "Vendor Q", zone = "Old Zone", subzone = "Old Inn", areaID = 501, items = wares(16) },
            [3] = { name = "Vendor R", zone = "Old Zone", subzone = "Old Inn", items = wares(2) },
            [4] = { name = "Vendor S", zone = "Old Zone", items = wares(2) },
            [5] = { name = "Two-city vendor", zone = "Stormwind City", items = wares(2),
                factionByMap = { [84] = "Alliance", [85] = "Horde" } },
            [6] = { name = "Two shrines", zone = "Old Zone", items = { { id = 33 } },
                factionByPosition = { [101] = { [50005000] = "Alliance", [50005001] = "Horde" } },
                locationByPosition = { [101] = {
                    [50005000] = { subzone = "Alliance Shrine", areaID = 501 },
                    [50005001] = { subzone = "Horde Shrine" },
                } } },
            [7] = { name = "One known shrine", zone = "Old Zone", items = wares(16),
                factionByPosition = { [101] = { [60006000] = "Alliance", [60006001] = "Horde" } },
                locationByPosition = { [101] = { [60006000] = { subzone = "Alliance Shrine", areaID = 501 } } } },
            [8] = { name = "Three cities", items = wares(2),
                locationByPosition = {
                    [84] = { [30003000] = { subzone = "Embassy", areaID = 502 } },
                    [85] = { [30003000] = { subzone = "Gates" } },
                } },
            [9] = { name = "Three cities, many wares", items = wares(16),
                locationByPosition = {
                    [84] = { [40004000] = { subzone = "Embassy", areaID = 502 } },
                    [85] = { [40004000] = { subzone = "Gates" } },
                } },
        },
    }
    local handler, _, _, _, setFaction, _, _, restore, _, setItemCached, _, _, _, createdFrames, _, _, callbacks =
        loadRuntime({}, "Alliance", nil, data)
    local areaNames = { [501] = "Neue Taverne" }
    local areaCalls = 0
    _G.C_Map.GetAreaInfo = function(areaID)
        areaCalls = areaCalls + 1
        return areaNames[areaID]
    end
    local mapInfo = _G.C_Map.GetMapInfo
    local pin = _G.CreateFrame("Button")

    handler.OnEnter(pin, 101, 10001000)
    local plain = findCreatedFrame(createdFrames, "HandyNotesHomesteadTooltip")
    check(plain, "a short vendor must use the plain tooltip")
    check(plain.lines[2] == "Neue Taverne, Alpha",
        "plain tooltip must show the client area and map names, got " .. tostring(plain.lines[2]))

    handler.OnEnter(pin, 101, 20002000)
    local interactive = findCreatedFrame(createdFrames, "HandyNotesHomesteadWaresTooltip")
    check(interactive and interactive.lines[2] == "Neue Taverne, Alpha",
        "interactive tooltip must show the client area and map names, got " .. tostring(interactive and interactive.lines[2]))

    for _, missing in ipairs({ false, "" }) do
        areaNames[501] = missing or nil
        handler.OnEnter(pin, 101, 10001000)
        check(plain.lines[2] == "Old Inn, Alpha",
            "an empty area name must fall back to the English subzone, got " .. tostring(plain.lines[2]))
    end
    areaNames[501] = "Neue Taverne"

    local alpha = mapInfo(101)
    for _, missing in ipairs({ false, "" }) do
        _G.C_Map.GetMapInfo = function(mapID)
            if mapID == 101 then return { mapID = 101, name = missing or nil } end
            return mapInfo(mapID)
        end
        handler.OnEnter(pin, 101, 10001000)
        check(plain.lines[2] == "Neue Taverne, Old Zone",
            "an empty map name must fall back to the English zone, got " .. tostring(plain.lines[2]))
    end
    _G.C_Map.GetMapInfo = mapInfo
    check(mapInfo(101) == alpha, "map fixture must be restored")

    areaCalls = 0
    handler.OnEnter(pin, 101, 30003000)
    check(areaCalls == 0 and plain.lines[2] == "Old Inn, Alpha",
        "a vendor without an areaID must not query area names, got " .. areaCalls .. " calls and " .. tostring(plain.lines[2]))

    handler.OnEnter(pin, 101, 40004000)
    check(plain.lines[2] == "Alpha", "a vendor without a subzone must show the map name, got " .. tostring(plain.lines[2]))

    setItemCached(false)
    handler.OnEnter(pin, 101, 50005000)
    check(plain.lines[2] == "Neue Taverne, Alpha", "the first shrine must use its client area name")
    local previousLoad = callbacks[33]
    setFaction("Horde")
    handler.OnEnter(pin, 101, 50005001)
    check(plain.lines[2] == "Horde Shrine, Alpha", "switching positions must show the alternate shrine's label")
    setItemCached(true)
    previousLoad()
    callbacks[33]()
    check(plain.lines[2] == "Horde Shrine, Alpha", "item-load refresh must keep the current hovered shrine")

    setFaction("Alliance")
    areaNames[501] = ""
    handler.OnEnter(pin, 101, 60006000)
    check(interactive.lines[2] == "Alliance Shrine, Alpha", "an empty area name must fall back to that position's label")
    setFaction("Horde")
    handler.OnEnter(pin, 101, 60006001)
    check(interactive.lines[2] == "Alpha", "a position with no shrine label must show only the map")
    interactive.scripts.OnMouseWheel(interactive, -1)
    check(interactive.scrollOffset == 1 and interactive.lines[2] == "Alpha",
        "scrolling must retain the alternate position's map-only location")

    setFaction("Alliance")
    areaNames[501] = "Neue Taverne"
    handler.OnEnter(pin, 101, 20002000)
    interactive.scripts.OnMouseWheel(interactive, -1)
    check(interactive.scrollOffset == 1 and interactive.lines[2] == "Neue Taverne, Alpha",
        "the location line must survive a scroll re-render, got " .. tostring(interactive.lines[2]))

    _G.C_Map.GetAreaInfo = nil
    handler.OnEnter(pin, 101, 20002000)
    check(interactive.lines[2] == "Old Inn, Alpha",
        "a client without the area API must fall back to the English subzone, got " .. tostring(interactive.lines[2]))

    local cityNames = { [84] = "Hurlevent", [85] = "Orgrimmar" }
    _G.C_Map.GetMapInfo = function(mapID)
        if cityNames[mapID] then return { mapID = mapID, mapType = 3, name = cityNames[mapID] } end
        return mapInfo(mapID)
    end
    handler.OnEnter(pin, 84, 10001000)
    check(plain.lines[2] == "Hurlevent", "the shared vendor tooltip must use the Alliance pin's city name")
    setFaction("Horde")
    handler.OnEnter(pin, 85, 20002000)
    check(plain.lines[2] == "Orgrimmar", "the shared vendor tooltip must use the Horde pin's city name")

    -- A vendor in several cities labels the pin under the cursor. It has no shared zone,
    -- and the city without a label shows its map name alone, never another pin's area.
    cityNames[86] = "Darnassus"
    areaNames[502] = "Botschaft"
    _G.C_Map.GetAreaInfo = function(areaID) return areaNames[areaID] end
    handler.OnEnter(pin, 84, 30003000)
    check(plain.lines[2] == "Botschaft, Hurlevent", "the first city must show its client area name, got " .. tostring(plain.lines[2]))
    handler.OnEnter(pin, 85, 30003000)
    check(plain.lines[2] == "Gates, Orgrimmar", "the second city must show its English label, got " .. tostring(plain.lines[2]))
    handler.OnEnter(pin, 86, 30003000)
    check(plain.lines[2] == "Darnassus", "a city without a label must show its map name only, got " .. tostring(plain.lines[2]))
    handler.OnEnter(pin, 84, 30003000)
    check(plain.lines[2] == "Botschaft, Hurlevent", "returning to the first city must show its label again, got " .. tostring(plain.lines[2]))

    handler.OnEnter(pin, 85, 40004000)
    check(interactive.lines[2] == "Gates, Orgrimmar", "the interactive tooltip must label the hovered city, got " .. tostring(interactive.lines[2]))
    interactive.scripts.OnMouseWheel(interactive, -1)
    check(interactive.scrollOffset == 1 and interactive.lines[2] == "Gates, Orgrimmar",
        "scrolling must keep the hovered city's label, got " .. tostring(interactive.lines[2]))
    handler.OnEnter(pin, 86, 40004000)
    interactive.scripts.OnMouseWheel(interactive, -1)
    check(interactive.scrollOffset == 1 and interactive.lines[2] == "Darnassus",
        "scrolling on a city without a label must keep its map name only, got " .. tostring(interactive.lines[2]))

    setItemCached(false)
    handler.OnEnter(pin, 84, 30003000)
    local staleLoad = callbacks[1]
    handler.OnEnter(pin, 86, 30003000)
    local waiting = table.concat(plain.lines, "|")
    check(plain.lines[2] == "Darnassus" and not waiting:find("Cached item", 1, true), "wares must still be loading, got " .. waiting)
    setItemCached(true)
    staleLoad()
    check(table.concat(plain.lines, "|") == waiting, "a load for the city no longer hovered must not repaint, got " .. table.concat(plain.lines, "|"))
    callbacks[1]()
    check(plain.lines[2] == "Darnassus" and table.concat(plain.lines, "|"):find("Cached item1", 1, true),
        "late item data must repaint the hovered city with its wares, got " .. table.concat(plain.lines, "|"))

    -- With no map name from the client, a vendor in several cities has no zone to fall back on.
    local namedMapInfo = _G.C_Map.GetMapInfo
    for _, blank in ipairs({ false, "" }) do
        _G.C_Map.GetMapInfo = function(mapID) return { mapID = mapID, mapType = 3, name = blank or nil } end
        handler.OnEnter(pin, 84, 30003000)
        check(plain.lines[2] == "Botschaft", "a labelled city without a map name must show the area alone, got " .. tostring(plain.lines[2]))
        handler.OnEnter(pin, 85, 30003000)
        check(plain.lines[2] == "Gates", "a labelled city without a map name must show the English label alone, got " .. tostring(plain.lines[2]))
        handler.OnEnter(pin, 86, 30003000)
        check(plain.lines[1] == "Three cities" and plain.lines[2] == " " and plain.lines[3] == "Items:",
            "an unlabelled city without a map name must show no location line, got " .. tostring(plain.lines[2]))
        -- A vendor in one place still falls back to its English zone.
        handler.OnEnter(pin, 101, 30003000)
        check(plain.lines[2] == "Old Inn, Old Zone", "a one-map vendor must fall back to its English zone, got " .. tostring(plain.lines[2]))
        handler.OnEnter(pin, 101, 40004000)
        check(plain.lines[2] == "Old Zone", "a one-map vendor without a subzone must fall back to its English zone, got " .. tostring(plain.lines[2]))
    end
    _G.C_Map.GetMapInfo = namedMapInfo

    restore()
end

-- Vendor pins are raised to the Quest Ping frame-level band so they always draw over Blizzard's area and event POI pins.
-- Named-field wrapper over loadRuntime's positional returns; hand-counted destructuring silently grabs the wrong slot.
local function loadPinRuntime(pins)
    local r = { loadRuntime({}, "Alliance", nil, nil, nil, nil, nil, nil, nil, nil, nil, pins) }
    return {
        handler = r[1], tooltip = r[2], waypoint = r[3], mapSelection = r[4], setFaction = r[5],
        rectangleStats = r[6], forcedZoneOrder = r[7], restore = r[8], data = r[9],
        setItemCached = r[10], itemLoadCallbacks = r[11], editBoxes = r[12], timers = r[13],
        createdFrames = r[14], hookCount = r[15], libStubCalls = r[16], itemLoadCallbacksByID = r[17],
        hookSecureFuncInstalls = r[18],
    }
end

-- Same as loadPinRuntime, also passing poiMocks (positional slot 13).
local function loadNudgeRuntime(pins, poiMocks)
    local r = { loadRuntime({}, "Alliance", nil, nil, nil, nil, nil, nil, nil, nil, nil, pins, poiMocks) }
    return {
        handler = r[1], tooltip = r[2], waypoint = r[3], mapSelection = r[4], setFaction = r[5],
        rectangleStats = r[6], forcedZoneOrder = r[7], restore = r[8], data = r[9],
        setItemCached = r[10], itemLoadCallbacks = r[11], editBoxes = r[12], timers = r[13],
        createdFrames = r[14], hookCount = r[15], libStubCalls = r[16], itemLoadCallbacksByID = r[17],
        hookSecureFuncInstalls = r[18],
    }
end

-- 12x12 matches HandyNotes' own OnAcquired default (12 * icon_scale * scale,
-- both 1 by default) -- see runVendorPinSize.
local function makePin(pluginName, hnhRaised)
    local pin = { pluginName = pluginName, _hnhRaised = hnhRaised, applyCalls = 0, width = 12, height = 12, setSizeCalls = 0 }
    function pin:UseFrameLevelType(levelType)
        self.levelType = levelType
    end
    function pin:ApplyFrameLevel()
        self.applyCalls = self.applyCalls + 1
    end
    function pin:GetSize()
        return self.width, self.height
    end
    function pin:SetSize(width, height)
        self.width, self.height = width, height
        self.setSizeCalls = self.setSizeCalls + 1
    end
    return pin
end

-- Same as makePin, plus normalized-coordinate GetPosition/SetPosition so it
-- can also stand in for a pin ApplyPoiNudge acts on.
local function makeNudgePin(pluginName, x, y)
    local pin = makePin(pluginName)
    pin.x, pin.y = x, y
    pin.setPositionCalls = 0
    function pin:GetPosition()
        return self.x, self.y, self.insetIndex
    end
    function pin:SetPosition(newX, newY, insetIndex)
        self.x, self.y, self.insetIndex = newX, newY, insetIndex
        self.setPositionCalls = self.setPositionCalls + 1
    end
    return pin
end

local function runVendorPinLayering()
    local PLUGIN_NAME = "Homestead"

    -- (a) a RefreshPlugin("Homestead") call raises HNH's own pin to the
    -- Quest Ping band exactly once and leaves another plugin's pin untouched.
    do
        local pins = {}
        local rt = loadPinRuntime(pins)
        local hnhPin = makePin(PLUGIN_NAME)
        local otherPin = makePin("OtherPlugin")
        pins[#pins + 1] = hnhPin
        pins[#pins + 1] = otherPin
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        check(hnhPin.levelType == "PIN_FRAME_LEVEL_QUEST_PING" and hnhPin.applyCalls == 1,
            "HNH's own pin must be raised to the Quest Ping frame-level band exactly once per refresh")
        check(hnhPin._hnhRaised == true, "a raised pin must be marked so a later plugin-reassignment can be detected")
        check(otherPin.levelType == nil and otherPin.applyCalls == 0,
            "a pin belonging to a different plugin must never be touched")
        rt.restore()
    end

    -- (b) The reset branch must run on EVERY plugin's RefreshPlugin, not only HNH's own: a pin we raised and
    -- HandyNotes then reassigned must reset to AREA_POI on that plugin's refresh.
    -- A pin still owned by HNH stays at Quest Ping (RaiseVendorPins re-checks pluginName every call).
    do
        local pins = {}
        local rt = loadPinRuntime(pins)
        local reassignedPin = makePin(PLUGIN_NAME)
        local stillOursPin = makePin(PLUGIN_NAME)
        pins[#pins + 1] = reassignedPin
        pins[#pins + 1] = stillOursPin
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        check(reassignedPin.levelType == "PIN_FRAME_LEVEL_QUEST_PING" and stillOursPin.levelType == "PIN_FRAME_LEVEL_QUEST_PING",
            "setup: both pins must be raised on HNH's first refresh")

        reassignedPin.pluginName = "OtherPlugin" -- HandyNotes reassigned it from its pool
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, "OtherPlugin")
        check(reassignedPin.levelType == "PIN_FRAME_LEVEL_AREA_POI" and reassignedPin.applyCalls == 2 and reassignedPin._hnhRaised == nil,
            "a pin reassigned to a different plugin must be reset on THAT plugin's own refresh, without waiting for an HNH refresh")
        check(stillOursPin.levelType == "PIN_FRAME_LEVEL_QUEST_PING",
            "a pin still owned by HNH must remain at the Quest Ping band after a different plugin's refresh")
        rt.restore()
    end

    -- (c) a pin HNH previously raised, later reassigned by HandyNotes to a
    -- different plugin (pin pooling), must be reset to HandyNotes' own
    -- default frame level the next time HNH's OWN RefreshPlugin sweep runs
    -- -- or it would keep HNH's frame level forever, wrong for whichever
    -- plugin now actually owns it.
    do
        local pins = {}
        local rt = loadPinRuntime(pins)
        local pooledPin = makePin(PLUGIN_NAME)
        pins[#pins + 1] = pooledPin
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        check(pooledPin.levelType == "PIN_FRAME_LEVEL_QUEST_PING" and pooledPin.applyCalls == 1,
            "setup: the pin must be raised on its first refresh")
        pooledPin.pluginName = "OtherPlugin" -- HandyNotes reassigned it from its pool
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        check(pooledPin.levelType == "PIN_FRAME_LEVEL_AREA_POI" and pooledPin.applyCalls == 2,
            "a pin reassigned away from HNH must be reset to HandyNotes' own default frame level")
        check(pooledPin._hnhRaised == nil, "a reset pin must no longer be marked as HNH-raised")
        rt.restore()
    end

    -- (d) the hook installs exactly once at login, never again from
    -- repeated GetNodes2/OnEnter cycles. Uses the DEDICATED
    -- hookSecureFuncInstalls counter, not the general hookInstallations one
    -- -- OnEnter/OnLeave legitimately install their own unrelated
    -- pin-hide/map-hide HookScript hooks, which must not be mistaken for a
    -- second RefreshPlugin-hook install.
    do
        local pins = {}
        local rt = loadPinRuntime(pins)
        check(rt.hookSecureFuncInstalls() == 1,
            "loading with the pin-layering mocks present must install the RefreshPlugin hook exactly once")
        collect(rt.handler, 101, false)
        collect(rt.handler, 101, true)
        local pin = { GetCenter = function() return 0 end }
        rt.handler.OnEnter(pin, 101, 10001000)
        rt.handler.OnLeave(pin, 101, 10001000)
        check(rt.hookSecureFuncInstalls() == 1,
            "the pin-layering hook must install once at login, never per GetNodes2/OnEnter call")
        rt.restore()
    end
end

local function approxEqual(a, b)
    return math.abs(a - b) < 0.0001
end

-- Shift a vendor pin 2px directly away from the closest Blizzard POI within 18px, on HNH's own RefreshPlugin only.
-- A 1000x1000 mock container makes 0.001 normalized == 1px, so expected offsets are easy to hand-check.
local function runPoiNudge()
    local PLUGIN_NAME = "Homestead"
    local poiAtCenter = { mapID = 101, width = 1000, height = 1000, areaPoiIDs = { 1 }, poiPositions = { [1] = { x = 0.5, y = 0.5 } } }

    -- (a) a pin diagonally within 18px of a POI moves 2px directly away,
    -- checked on both axes.
    do
        local pins = {}
        local rt = loadNudgeRuntime(pins, poiAtCenter)
        local pin = makeNudgePin(PLUGIN_NAME, 0.51, 0.51) -- 10px, 10px from the POI -> dist ~14.14px
        pins[#pins + 1] = pin
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        check(pin.setPositionCalls == 1, "a pin within the collision threshold must be nudged exactly once")
        check(pin.x > 0.51 and pin.y > 0.51, "the nudge must move the pin further away on BOTH axes, got x=" .. tostring(pin.x) .. " y=" .. tostring(pin.y))
        check(approxEqual(pin.x, 0.51141421) and approxEqual(pin.y, 0.51141421),
            "the nudge must be exactly 2px along the away unit vector, got x=" .. tostring(pin.x) .. " y=" .. tostring(pin.y))
        rt.restore()
    end

    -- (b) a pin farther than 18px from every POI is left untouched.
    do
        local pins = {}
        local rt = loadNudgeRuntime(pins, poiAtCenter)
        local pin = makeNudgePin(PLUGIN_NAME, 0.53, 0.5) -- 30px from the POI
        pins[#pins + 1] = pin
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        check(pin.setPositionCalls == 0, "a pin outside the collision threshold must not be nudged")
        check(pin.x == 0.53 and pin.y == 0.5, "an unnudged pin's coordinates must be untouched")
        rt.restore()
    end

    -- (c) a pin exactly coincident with a POI (zero distance) pushes right
    -- rather than dividing by zero.
    do
        local pins = {}
        local rt = loadNudgeRuntime(pins, poiAtCenter)
        local pin = makeNudgePin(PLUGIN_NAME, 0.5, 0.5)
        pins[#pins + 1] = pin
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        check(pin.setPositionCalls == 1, "a coincident pin must still be nudged")
        check(approxEqual(pin.x, 0.502) and approxEqual(pin.y, 0.5),
            "a coincident pin must be pushed 2px right, got x=" .. tostring(pin.x) .. " y=" .. tostring(pin.y))
        rt.restore()
    end

    -- (d) drift guard: a DIFFERENT plugin's RefreshPlugin must not nudge
    -- HNH's own pin, even though it's within range of a POI -- or every
    -- other plugin's refresh would push it another 2px away, forever.
    do
        local pins = {}
        local rt = loadNudgeRuntime(pins, poiAtCenter)
        local pin = makeNudgePin(PLUGIN_NAME, 0.51, 0.51)
        pins[#pins + 1] = pin
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, "OtherPlugin")
        check(pin.setPositionCalls == 0, "another plugin's refresh must never nudge HNH's own pins")
        check(pin.x == 0.51 and pin.y == 0.51, "HNH's pin must be untouched by another plugin's refresh")
        rt.restore()
    end

    -- (e) a missing or throwing POI API must degrade to no nudge and no
    -- error -- never abort the refresh.
    do
        local pins = {}
        local rt = loadNudgeRuntime(pins, { mapID = 101, width = 1000, height = 1000, noApi = true })
        local pin = makeNudgePin(PLUGIN_NAME, 0.51, 0.51)
        pins[#pins + 1] = pin
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        check(pin.setPositionCalls == 0, "an absent POI API must result in no nudge")
        rt.restore()
    end
    do
        local pins = {}
        local rt = loadNudgeRuntime(pins, { mapID = 101, width = 1000, height = 1000, areaPoiThrows = true, eventPoiThrows = true, areaPoiIDs = { 1 }, poiPositions = { [1] = { x = 0.5, y = 0.5 } } })
        local pin = makeNudgePin(PLUGIN_NAME, 0.51, 0.51)
        pins[#pins + 1] = pin
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        check(pin.setPositionCalls == 0, "a throwing POI list API must result in no nudge, not an aborted refresh")
        rt.restore()
    end

    -- (f) event POIs (C_AreaPoiInfo.GetEventsForMap) are dodge candidates
    -- too, not only regular area POIs.
    do
        local pins = {}
        local rt = loadNudgeRuntime(pins, { mapID = 101, width = 1000, height = 1000, eventPoiIDs = { 7 }, poiPositions = { [7] = { x = 0.5, y = 0.5 } } })
        local pin = makeNudgePin(PLUGIN_NAME, 0.51, 0.51)
        pins[#pins + 1] = pin
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        check(pin.setPositionCalls == 1, "an event POI must count as a nudge candidate the same as a regular area POI")
        rt.restore()
    end

    -- Closest-POI selection: two POIs within range, with the FARTHER one
    -- listed FIRST -- proves the nearest-POI loop actually compares
    -- distances instead of just keeping whichever candidate came first.
    -- The far POI is directly above the pin (would nudge it further up,
    -- leaving X untouched); the near POI is directly right of it (would
    -- nudge it further left). Only the near one may move X.
    do
        local pins = {}
        local rt = loadNudgeRuntime(pins, {
            mapID = 101, width = 1000, height = 1000,
            areaPoiIDs = { 1, 2 }, -- far POI listed first
            poiPositions = {
                [1] = { x = 0.5, y = 0.485 }, -- 15px away (farther)
                [2] = { x = 0.505, y = 0.5 }, -- 5px away (nearer)
            },
        })
        local pin = makeNudgePin(PLUGIN_NAME, 0.5, 0.5)
        pins[#pins + 1] = pin
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        check(pin.setPositionCalls == 1, "a pin within range of either POI must be nudged")
        check(approxEqual(pin.x, 0.498) and approxEqual(pin.y, 0.5),
            "the nudge must move the pin away from the NEARER poi (listed second), got x=" .. tostring(pin.x) .. " y=" .. tostring(pin.y))
        rt.restore()
    end

    -- The [0.01, 0.99] clamp: a pin already at the map's edge, near a POI,
    -- must not be nudged past the clamp bound.
    do
        local pins = {}
        local rt = loadNudgeRuntime(pins, { mapID = 101, width = 1000, height = 1000, areaPoiIDs = { 1 }, poiPositions = { [1] = { x = 0.001, y = 0.5 } } })
        local pin = makeNudgePin(PLUGIN_NAME, 0.005, 0.5) -- 4px right of the POI -- nudge would push it to x < 0.01 unclamped
        pins[#pins + 1] = pin
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        check(pin.setPositionCalls == 1, "a near-edge pin within range must still be nudged")
        check(pin.x >= 0.01, "the nudge must never push a pin's X below the 0.01 clamp, got " .. tostring(pin.x))
        rt.restore()
    end

    -- The [0.01, 0.99] clamp, Y axis -- a mirror of the X case above (the
    -- clamp is applied identically on both axes; a one-axis test wouldn't
    -- catch an axis-swap or copy-paste slip in the other line).
    do
        local pins = {}
        local rt = loadNudgeRuntime(pins, { mapID = 101, width = 1000, height = 1000, areaPoiIDs = { 1 }, poiPositions = { [1] = { x = 0.5, y = 0.001 } } })
        local pin = makeNudgePin(PLUGIN_NAME, 0.5, 0.005) -- 4px below the POI -- nudge would push it to y < 0.01 unclamped
        pins[#pins + 1] = pin
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        check(pin.setPositionCalls == 1, "a near-edge pin within range must still be nudged")
        check(pin.y >= 0.01, "the nudge must never push a pin's Y below the 0.01 clamp, got " .. tostring(pin.y))
        rt.restore()
    end

    -- insetIndex passthrough: GetPosition's third return must survive to
    -- SetPosition unchanged, or an inset-map pin would be silently promoted
    -- to a global map coordinate.
    do
        local pins = {}
        local rt = loadNudgeRuntime(pins, poiAtCenter)
        local pin = makeNudgePin(PLUGIN_NAME, 0.51, 0.51)
        pin.insetIndex = 3
        pins[#pins + 1] = pin
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        check(pin.setPositionCalls == 1, "setup: the pin must have been nudged")
        check(pin.insetIndex == 3, "insetIndex must pass through SetPosition unchanged, got " .. tostring(pin.insetIndex))
        rt.restore()
    end

    -- Non-finite position collection guard: a pin whose GetPosition returns
    -- NaN must be skipped entirely -- never nudged, never separated, never
    -- written back -- rather than propagating a NaN into the scratch arrays.
    do
        local pins = {}
        local rt = loadNudgeRuntime(pins, poiAtCenter)
        local pin = makeNudgePin(PLUGIN_NAME, 0 / 0, 0.5) -- 0/0 is NaN in Lua
        pins[#pins + 1] = pin
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        check(pin.setPositionCalls == 0, "a pin with a NaN position must never be written back")
        rt.restore()
    end
end

-- Pin self-avoidance: HNH's own pins pushed apart from each other, independent of the POI nudge above.
-- Same 1000x1000 container (0.001 == 1px).
local function runPinSeparation()
    local PLUGIN_NAME = "Homestead"
    local noPoi = { mapID = 101, width = 1000, height = 1000 }

    -- (g) two pins 1px apart end up 4px apart, each having moved ~1.5px
    -- along the axis between them.
    do
        local pins = {}
        local rt = loadNudgeRuntime(pins, noPoi)
        local pinA = makeNudgePin(PLUGIN_NAME, 0.5, 0.5)
        local pinB = makeNudgePin(PLUGIN_NAME, 0.501, 0.5) -- 1px away
        pins[#pins + 1] = pinA
        pins[#pins + 1] = pinB
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        check(pinA.setPositionCalls == 1 and pinB.setPositionCalls == 1, "both pins in a too-close pair must be written back exactly once")
        check(approxEqual(pinA.x, 0.4985) and approxEqual(pinB.x, 0.5025),
            "each pin must move ~1.5px away along the connecting axis, got A.x=" .. tostring(pinA.x) .. " B.x=" .. tostring(pinB.x))
        check(approxEqual(pinA.y, 0.5) and approxEqual(pinB.y, 0.5), "separation along a purely horizontal pair must not touch Y")
        check(approxEqual((pinB.x - pinA.x) * 1000, 4), "the pair must end up exactly 4px apart")
        rt.restore()
    end

    -- (h) two EXACTLY coincident pins separate to 4px apart in opposite
    -- directions. HNH's own data can never actually produce this (see the
    -- comment on SeparateOwnPins) -- it's the divide-by-zero guard -- so the
    -- direction is a fixed pair, not derived from anything about either pin:
    -- the first pin of the pair moves right, the second moves left.
    do
        local pins = {}
        local rt = loadNudgeRuntime(pins, noPoi)
        local pinA = makeNudgePin(PLUGIN_NAME, 0.5, 0.5)
        local pinB = makeNudgePin(PLUGIN_NAME, 0.5, 0.5)
        pins[#pins + 1] = pinA
        pins[#pins + 1] = pinB
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        check(pinA.setPositionCalls == 1 and pinB.setPositionCalls == 1, "both coincident pins must be nudged")
        check(approxEqual(pinA.x, 0.502) and approxEqual(pinA.y, 0.5),
            "the first pin of a coincident pair must move right, got x=" .. tostring(pinA.x) .. " y=" .. tostring(pinA.y))
        check(approxEqual(pinB.x, 0.498) and approxEqual(pinB.y, 0.5),
            "the second pin of a coincident pair must move left, got x=" .. tostring(pinB.x) .. " y=" .. tostring(pinB.y))
        check(approxEqual((pinA.x - pinB.x) * 1000, 4), "a coincident pair must end up exactly 4px apart")
        rt.restore()
    end

    -- (i) three pins all within 2px of each other and each other must all
    -- end up at least 4px apart, within the 3-pass bound.
    do
        local pins = {}
        local rt = loadNudgeRuntime(pins, noPoi)
        local pinA = makeNudgePin(PLUGIN_NAME, 0.5, 0.5)
        local pinB = makeNudgePin(PLUGIN_NAME, 0.501, 0.5) -- 1px from A
        local pinC = makeNudgePin(PLUGIN_NAME, 0.5, 0.501) -- 1px from A, 1.41px from B
        pins[#pins + 1] = pinA
        pins[#pins + 1] = pinB
        pins[#pins + 1] = pinC
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        local function pxDist(p1, p2)
            return math.sqrt(((p1.x - p2.x) * 1000) ^ 2 + ((p1.y - p2.y) * 1000) ^ 2)
        end
        check(pxDist(pinA, pinB) >= 3.9, "A-B must end up ~4px apart, got " .. tostring(pxDist(pinA, pinB)))
        check(pxDist(pinA, pinC) >= 3.9, "A-C must end up ~4px apart, got " .. tostring(pxDist(pinA, pinC)))
        check(pxDist(pinB, pinC) >= 3.9, "B-C must end up ~4px apart, got " .. tostring(pxDist(pinB, pinC)))
        rt.restore()
    end

    -- (j) pins already 10px apart are left completely untouched.
    do
        local pins = {}
        local rt = loadNudgeRuntime(pins, noPoi)
        local pinA = makeNudgePin(PLUGIN_NAME, 0.5, 0.5)
        local pinB = makeNudgePin(PLUGIN_NAME, 0.51, 0.5) -- 10px away
        pins[#pins + 1] = pinA
        pins[#pins + 1] = pinB
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        check(pinA.setPositionCalls == 0 and pinB.setPositionCalls == 0, "pins already far enough apart must not be nudged")
        check(pinA.x == 0.5 and pinB.x == 0.51, "untouched pins' coordinates must be exact")
        rt.restore()
    end

    -- (k) drift guard for the combined pass: another plugin's refresh must
    -- not run pin-separation on HNH's own pins either.
    do
        local pins = {}
        local rt = loadNudgeRuntime(pins, noPoi)
        local pinA = makeNudgePin(PLUGIN_NAME, 0.5, 0.5)
        local pinB = makeNudgePin(PLUGIN_NAME, 0.501, 0.5) -- 1px away -- would separate on HNH's own refresh
        pins[#pins + 1] = pinA
        pins[#pins + 1] = pinB
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, "OtherPlugin")
        check(pinA.setPositionCalls == 0 and pinB.setPositionCalls == 0, "another plugin's refresh must never run pin-separation on HNH's own pins")
        rt.restore()
    end

    -- Inner foreign-plugin guard (a DIFFERENT guard from (k) above): a pin
    -- belonging to ANOTHER plugin, sitting within POI range AND within 4px
    -- of one of ours, must never be moved by either mechanism. (k) proves
    -- OUR pins don't move on SOMEONE ELSE's refresh (the outer pluginName
    -- gate in the hook); this proves THEIR pins don't move on OUR OWN
    -- refresh (the inner pluginName filter inside
    -- ApplyPinPlacementAdjustments' own pin collection). Checked across two
    -- of our own refreshes, not just one.
    do
        local pins = {}
        local rt = loadNudgeRuntime(pins, {
            mapID = 101, width = 1000, height = 1000,
            areaPoiIDs = { 1 }, poiPositions = { [1] = { x = 0.5, y = 0.5 } },
        })
        local ourPin = makeNudgePin(PLUGIN_NAME, 0.5, 0.5)
        local foreignPin = makeNudgePin("OtherPlugin", 0.5005, 0.5) -- within POI range AND within 4px of ourPin
        pins[#pins + 1] = ourPin
        pins[#pins + 1] = foreignPin
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        check(foreignPin.setPositionCalls == 0, "a foreign plugin's pin must never be moved by our own placement adjustments")
        check(foreignPin.x == 0.5005 and foreignPin.y == 0.5, "a foreign plugin's pin's coordinates must be completely untouched")
        rt.restore()
    end

    -- PIN_SEPARATION_MAX_PASSES is load-bearing on a dense cluster: five
    -- pins 0.5px apart don't fully spread out in a single pass (a 3-pin
    -- fixture converges in one pass and can't tell 1 from 3 apart -- this
    -- is why (i) above didn't already cover it). Expected values below are
    -- computed by running the shipped algorithm itself (constants and
    -- pairwise loop copied verbatim) against this exact fixture: 1 pass
    -- leaves the closest pair at 0.296875px; the shipped 3-pass cap reaches
    -- 2.878418px -- clearly better, though still short of the full 4px on a
    -- cluster this dense, matching the softened header comment above.
    do
        local pins = {}
        local rt = loadNudgeRuntime(pins, { mapID = 101, width = 1000, height = 1000 })
        for i = 1, 5 do
            local pin = makeNudgePin(PLUGIN_NAME, 0.5 + (i - 1) * 0.0005, 0.5) -- 0.5px spacing
            pins[#pins + 1] = pin
        end
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        local closest = math.huge
        for i = 1, #pins - 1 do
            for j = i + 1, #pins do
                local d = math.sqrt(((pins[i].x - pins[j].x) * 1000) ^ 2 + ((pins[i].y - pins[j].y) * 1000) ^ 2)
                if d < closest then closest = d end
            end
        end
        check(approxEqual(closest, 2.878418), "a 5-pin dense cluster must converge to the 3-pass result (2.878418px), got " .. tostring(closest) .. "px")
        check(closest > 0.296875 + 0.01, "the 3-pass result must clearly beat what a single pass alone achieves (0.296875px)")
        rt.restore()
    end

    -- The per-call reset of the moved-flag scratch array: a stale `true`
    -- left by a PREVIOUS refresh (module-level arrays persist across calls
    -- within one loaded session) must not cause a pointless SetPosition on
    -- a LATER refresh where nothing actually needs to move.
    do
        local pins = {}
        local mocks = { mapID = 101, width = 1000, height = 1000, areaPoiIDs = { 1 }, poiPositions = { [1] = { x = 0.5, y = 0.5 } } }
        local rt = loadNudgeRuntime(pins, mocks)
        local pin = makeNudgePin(PLUGIN_NAME, 0.51, 0.51) -- within 18px of the POI
        pins[#pins + 1] = pin
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        check(pin.setPositionCalls == 1, "setup: the pin must be nudged on the first refresh")

        -- Second refresh: no POI left to dodge, still the only pin (so no
        -- separation either). HandyNotes always re-acquires with the
        -- ORIGINAL data coordinate on a real refresh -- model that by
        -- resetting the mock pin's position by hand before the call.
        mocks.areaPoiIDs, mocks.poiPositions = nil, nil
        pin.x, pin.y = 0.51, 0.51
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        check(pin.setPositionCalls == 1,
            "a refresh where nothing moves must not re-write the pin, even if a stale moved-flag from the previous refresh were left set")
        rt.restore()
    end
end

-- Our own world-map pins are 1px larger than HandyNotes' default.
local function runVendorPinSize()
    local PLUGIN_NAME = "Homestead"

    -- our own refresh grows a 12x12 pin (HandyNotes' own OnAcquired
    -- default) to 13x13.
    do
        local pins = {}
        local rt = loadPinRuntime(pins)
        local pin = makePin(PLUGIN_NAME)
        pins[#pins + 1] = pin
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        check(pin.width == 13 and pin.height == 13,
            "our own refresh must grow a pin from 12x12 to 13x13, got " .. tostring(pin.width) .. "x" .. tostring(pin.height))
        rt.restore()
    end

    -- a foreign plugin's pin, present during our own refresh, is untouched.
    do
        local pins = {}
        local rt = loadPinRuntime(pins)
        local ourPin = makePin(PLUGIN_NAME)
        local foreignPin = makePin("OtherPlugin")
        pins[#pins + 1] = ourPin
        pins[#pins + 1] = foreignPin
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        check(ourPin.width == 13 and ourPin.height == 13, "our own pin must still grow")
        check(foreignPin.width == 12 and foreignPin.height == 12, "a foreign plugin's pin must never be resized")
        check(foreignPin.setSizeCalls == 0, "a foreign plugin's pin must never have SetSize called on it")
        rt.restore()
    end

    -- a second, foreign plugin's refresh does not grow ours again.
    do
        local pins = {}
        local rt = loadPinRuntime(pins)
        local pin = makePin(PLUGIN_NAME)
        pins[#pins + 1] = pin
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        check(pin.width == 13 and pin.height == 13, "setup: our pin must be 13x13 after our own refresh")
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, "OtherPlugin")
        check(pin.width == 13 and pin.height == 13, "another plugin's refresh must never grow our pin again")
        rt.restore()
    end

    -- a re-acquire (HandyNotes:OnAcquired resets the size to 12x12 on
    -- every acquire, modeled here by resetting the mock by hand) followed
    -- by our next refresh must land at 13x13 again, not stack to 14x14.
    do
        local pins = {}
        local rt = loadPinRuntime(pins)
        local pin = makePin(PLUGIN_NAME)
        pins[#pins + 1] = pin
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        check(pin.width == 13 and pin.height == 13, "setup: the first refresh must grow the pin to 13x13")
        pin.width, pin.height = 12, 12 -- HandyNotes re-acquired the pin, resetting its size
        HandyNotes.WorldMapDataProvider.RefreshPlugin(HandyNotes.WorldMapDataProvider, PLUGIN_NAME)
        check(pin.width == 13 and pin.height == 13,
            "a re-acquired pin must grow to 13x13 again, not stack to 14x14, got " .. tostring(pin.width) .. "x" .. tostring(pin.height))
        rt.restore()
    end
end

-- A holiday vendor counts in a continent summary only while its pin would show; with the
-- holiday unknown, not running, or both settings off, every count equals a build without it.
local function runTimedVendorCounts()
    local function makeData(withTimed)
        local data = {
            Nodes = { [101] = { [10001000] = 1 } },
            Vendors = { [1] = { name = "Ordinary vendor", zone = "Zone One", items = {} } },
        }
        if withTimed then
            data.TimedNodes = { [101] = { [20002000] = 2 } }
            data.TimedVendors = {
                [2] = { name = "Holiday vendor", zone = "Zone One", items = {}, kind = "event", event = "Hallow's End", holidayIDs = { 324 } },
            }
        end
        return data
    end
    local function zoneCount(handler)
        for _, node in pairs(collect(handler, 900, false)) do
            if type(node.record) == "table" and node.record.zoneMapID == 101 then return node.record.vendorCount end
        end
        return 0
    end

    local plain = { loadRuntime({}, "Alliance", nil, makeData(false)) }
    local baseline = zoneCount(plain[1])
    plain[8]()
    check(baseline == 1, "timed count baseline expected 1, got " .. tostring(baseline))

    local r = { loadRuntime({}, "Alliance", nil, makeData(true)) }
    local handler, registrationFrame, options = r[1], r[14][1], r[19]()
    local events = {}
    _G.C_DateAndTime = { GetCurrentCalendarTime = function() return { month = 10, year = 2026, monthDay = 25 } end }
    _G.C_Calendar = {
        GetMonthInfo = function() return { month = 10, year = 2026 } end,
        GetNumDayEvents = function() return #events end,
        GetDayEvent = function(_, _, index) return events[index] end,
    }
    local function calendarUpdate(dayEvents)
        events = dayEvents
        registrationFrame.scripts.OnEvent(registrationFrame, "CALENDAR_UPDATE_EVENT_LIST")
    end
    local hallowsEnd = { { eventID = 324, calendarType = "HOLIDAY", sequenceType = "ONGOING" } }

    check(zoneCount(handler) == baseline, "unknown holiday state must leave the count at the baseline")
    check(not collect(handler, 101, false)[20002000], "unknown holiday state must hide the zone pin")
    calendarUpdate(hallowsEnd)
    check(zoneCount(handler) == baseline + 1, "a running holiday must add its vendor to the count")
    check(collect(handler, 101, false)[20002000], "a running holiday must show the zone pin")
    calendarUpdate({})
    check(zoneCount(handler) == baseline, "the count must drop back once the calendar reports no holiday")
    calendarUpdate(hallowsEnd)
    options.set({ arg = "show_holiday_vendors" }, false)
    options.set({ arg = "show_endeavor_vendors" }, false)
    check(zoneCount(handler) == baseline, "both settings off must leave the count at the baseline while the holiday runs")
    calendarUpdate(hallowsEnd)
    check(zoneCount(handler) == baseline and not collect(handler, 101, false)[20002000], "a calendar update while off must not show the vendor")
    r[8]()
end

local function run()
    local standalone = { loadRuntime({}, "Alliance") }
    check(standalone[1], "standalone registration did not capture a plugin handler")
    check(standalone[2].hookInstallations == 0,
        "standalone load must not install shared-tooltip hooks")
    standalone[8]()
    -- Every LibStub call in the file sits past the login guard, so a zero call
    -- count is what actually separates the no-op path from a live load; the
    -- checks run before the registration check so a disabled guard trips them.
    -- `{}` for `pins` (12th arg) opts into the pin-layering mocks (see
    -- loadRuntime) so hookInstallations would actually catch
    -- InstallVendorPinLayering running on the wrong side of this guard --
    -- without opting in, hooksecurefunc stays undefined and the hook install
    -- would already no-op on its own guard, proving nothing about ordering.
    local homestead = { loadRuntime({ Homestead = true }, "Alliance", nil, nil, nil, nil, nil, nil, nil, nil, nil, {}) }
    check(homestead[2].hookInstallations == 0 and homestead[15]() == 0 and homestead[16]() == 0,
        "Homestead-enabled path installed a hook or initialized its libraries past its login listener")
    check(not homestead[1], "Homestead-enabled path registered the plugin")
    homestead[8]()
    local devBuild = { loadRuntime({ Homestead_DevBuild = true }, "Alliance", nil, nil, nil, nil, nil, nil, nil, nil, nil, {}) }
    check(devBuild[2].hookInstallations == 0 and devBuild[15]() == 0 and devBuild[16]() == 0,
        "Homestead_DevBuild-enabled path installed a hook or initialized its libraries past its login listener")
    check(not devBuild[1], "Homestead_DevBuild-enabled path registered the plugin")
    devBuild[8]()

    local handler, tooltip, waypoint, selectedMap, setFaction, rectangleStats, forcedZoneOrder, _, data, setItemCached, itemLoadCallbacks, _, _, createdFrames = loadRuntime({}, "Alliance")
    local adjustedSize, iconSize = handler:GetSummaryVisualSizes(1)
    check(adjustedSize == 11 and iconSize == 13, "summary badge must use slightly enlarged Homestead-sized world icon geometry")
    local strata, frameLevel = handler:GetSummaryFrameLayering()
    check(strata == "MEDIUM" and frameLevel == 2024, "summary badge must render above Blizzard Area POIs")
    check(handler:GetMinimapPinScale() == 1.15, "minimap vendor pins must use the enlarged scale")
    check(not handler:IsProfessionVendorVisible(256026), "Irodalmin must be hidden until the account earns Herbalism at Midnight")
    local herbalismRuntime = { loadRuntime({}, "Alliance", nil, nil, nil, nil, nil, true) }
    check(herbalismRuntime[1]:IsProfessionVendorVisible(256026), "Irodalmin must be visible once the account earns Herbalism at Midnight")
    herbalismRuntime[8]()
    check(forcedZoneOrder[1] == 102 and forcedZoneOrder[2] == 101, "collision fixture must enumerate zones out of sorted order")
    local zoneNodes = collect(handler, 101, false)
    local zoneVendor = zoneNodes[10001000]
    check(zoneVendor and type(zoneVendor.record) == "number", "zone vendor at 10001000 expected numeric record, got " .. tostring(zoneVendor and zoneVendor.record))
    local pin = { GetCenter = function() return 0 end }
    handler.OnEnter(pin, 101, 10001000)
    local plainTooltip = findCreatedFrame(createdFrames, "HandyNotesHomesteadTooltip")
    check(plainTooltip and plainTooltip.lines[1] == "Alliance vendor" and plainTooltip.lines[4] == "Items:" and plainTooltip.lines[5] == "Cached item",
        "numeric vendor OnEnter must retain its dedicated plain wares tooltip path")

    local summaries = collect(handler, 900, false)
    check(countNodes(summaries) == 2, "continent must emit one summary for each rectangle-projectable eligible zone")
    checkSummaryRecords(summaries)
    local firstBuildCalls, firstBuildOrder = rectangleStats()
    check(firstBuildCalls == 3 and firstBuildOrder[1] == 101 and firstBuildOrder[2] == 102 and firstBuildOrder[3] == 103, "summary builder must sort zone IDs before collision nudging")
    local first = checkSummaryAt(summaries, 15009999, 101, 2)
    checkSummaryAt(summaries, 15019999, 102, 1)
    check(type(first.icon) == "table" and first.icon.icon == 54321 and first.icon.tCoordLeft == 0.11 and first.icon.tCoordRight == 0.89 and first.icon.tCoordTop == 0.21 and first.icon.tCoordBottom == 0.79, "summary must use the resolved housing-decor-vendor atlas payload")
    check(first.icon.icon == zoneVendor.icon.icon and first.icon.tCoordLeft == zoneVendor.icon.tCoordLeft and first.icon.tCoordRight == zoneVendor.icon.tCoordRight and first.icon.tCoordTop == zoneVendor.icon.tCoordTop and first.icon.tCoordBottom == zoneVendor.icon.tCoordBottom, "summary must use the same vendor icon as normal HNH pins")
    local fallbackRuntime = { loadRuntime({}, "Alliance", false) }
    local fallbackSummary = checkSummaryAt(collect(fallbackRuntime[1], 900, false), 15009999, 101, 2)
    check(fallbackSummary.icon.icon == 54321, "summary must continue using the vendor atlas when the removed summary atlas is unavailable")
    fallbackRuntime[8]()
    check(countNodes(collect(handler, 900, false)) == 2, "same-faction continent request must retain summaries")
    local repeatedBuildCalls = rectangleStats()
    check(repeatedBuildCalls == firstBuildCalls, "same-faction continent request must reuse its cached summary build")

    setFaction("Horde")
    local hordeSummaries = collect(handler, 900, false)
    checkSummaryRecords(hordeSummaries)
    local hordeBuildCalls, hordeBuildOrder = rectangleStats()
    check(hordeBuildCalls == firstBuildCalls * 2 and hordeBuildOrder[4] == 101 and hordeBuildOrder[5] == 102 and hordeBuildOrder[6] == 103, "new faction must build a separate sorted summary cache")
    checkSummaryAt(hordeSummaries, 15009999, 101, 1)
    checkSummaryAt(hordeSummaries, 15019999, 102, 2)
    setFaction("Alliance")
    local restoredAllianceSummaries = collect(handler, 900, false)
    checkSummaryAt(restoredAllianceSummaries, 15009999, 101, 2)
    checkSummaryAt(restoredAllianceSummaries, 15019999, 102, 1)
    local restoredAllianceBuildCalls = rectangleStats()
    check(restoredAllianceBuildCalls == hordeBuildCalls, "switching back must reuse the existing Alliance cache entry")
    setFaction(nil)
    local nilFactionSummaries = collect(handler, 900, false)
    checkSummaryRecords(nilFactionSummaries)
    local nilFactionBuildCalls = rectangleStats()
    check(nilFactionBuildCalls == hordeBuildCalls + firstBuildCalls, "nil faction must build a stable normalized cache entry")
    check(countNodes(collect(handler, 900, false)) == countNodes(nilFactionSummaries), "repeated nil-faction request must retain summary counts")
    local repeatedNilFactionBuildCalls = rectangleStats()
    check(repeatedNilFactionBuildCalls == nilFactionBuildCalls, "repeated nil-faction request must reuse its normalized cache entry")
    local failures = data.ZoneSummaryProjectionFailures
    local continentFailures = failures and failures[900]
    check(type(continentFailures and continentFailures.Alliance and continentFailures.Alliance[103]) == "string", "Alliance projection failure must remain cached")
    check(type(continentFailures and continentFailures.Horde and continentFailures.Horde[103]) == "string", "Horde projection failure must remain cached")
    check(type(continentFailures and continentFailures.Neutral and continentFailures.Neutral[103]) == "string", "nil-faction projection failure must remain cached")

    setFaction("Alliance")
    handler.OnEnter(pin, 900, 15009999)
    check(#tooltip.lines == 3 and tooltip.lines[1] == "Alpha" and tooltip.lines[2] == "Vendors: 2", "summary tooltip must contain only the zone and vendor count")
    check(type(tooltip.lines[3]) == "string" and string.find(string.lower(tooltip.lines[3]), "click"), "summary tooltip must include a click instruction")
    check(not string.find(table.concat(tooltip.lines, "\n"), "Alliance vendor") and not string.find(table.concat(tooltip.lines, "\n"), "Items", 1, true) and not string.find(table.concat(tooltip.lines, "\n"), "Cached item"), "summary tooltip must not render vendor wares or item lines")
    check(tooltip.owner == pin, "summary hover must own the shared tooltip")
    handler.OnLeave(pin, 900, 15009999)
    check(tooltip.owner == nil, "leaving a summary badge must hide the shared tooltip")
    setItemCached(false)
    handler.OnEnter(pin, 101, 10001000)
    check(#itemLoadCallbacks == 1, "uncached vendor tooltip must retain its item-load callback")
    handler.OnEnter(pin, 900, 15009999)
    local summaryTooltip = table.concat(tooltip.lines, "\n")
    itemLoadCallbacks[1]()
    check(table.concat(tooltip.lines, "\n") == summaryTooltip, "stale vendor item-load callback must not replace the summary tooltip")
    handler:OnClick("LeftButton", false, 900, 15009999)
    check(selectedMap() == 101, "summary click must navigate to its zone")
    check(waypoint.set == 0 and waypoint.clear == 0 and waypoint.superTrack == 0, "summary click must not set, clear, or super-track a waypoint")

    handler:OnClick("LeftButton", false, 101, 10001000)
    check(waypoint.set == 1 and waypoint.superTrack == 1, "vendor click must retain waypoint and super-tracking behavior")
    local minimapNodes = collect(handler, 900, true)
    local minimapNative = minimapNodes[70007000]
    check(minimapNative and type(minimapNative.record) == "number", "minimap native node at 70007000 expected numeric record, got " .. tostring(minimapNative and minimapNative.record))
    for coord, node in pairs(minimapNodes) do
        check(type(node.record) ~= "table" or node.record.kind ~= "zoneSummary", "minimap node at " .. coord .. " must not be a synthesized zoneSummary")
    end
    runCurrentDataProjectionCoverage()
    runNestedProjectionRegression()
    runHBDProjectionFallback()
    runWorldProjectionRegression()
    runFactionByPosition()
    runFactionByMap()
    runLabelledTwoMapSummary()
    runFactionByMapGrouped()
    runHomesteadGeographyRegression()
    runSummaryCombatGuard()
    runSummaryBadgePool()
    runVendorTooltipSearch()
    runVendorCostRender()
    runVendorCostRenderColdToWarm()
    runVendorCostRenderInteractiveRemeasure()
    runVendorLocationLine()
    runVendorPinLayering()
    runPoiNudge()
    runPinSeparation()
    runVendorPinSize()
    runTimedVendorCounts()
end

local ok, err = xpcall(run, debug.traceback)
restoreAll()
if not ok then error(err, 0) end

print("zone summary harness: PASS")
-- luacheck: pop
