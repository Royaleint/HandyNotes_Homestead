--[[
    HandyNotes_Homestead
    Housing decor vendor pins as a HandyNotes plugin, powered by Homestead's
    verified vendor data (see Data.lua, generated).

    Steps aside entirely when full Homestead is enabled: Homestead renders
    its own richer pins, and running both would double every vendor pin.
]]

local _, ns = ...
local L = ns.L

local HNH = {}
local db
local iconpath

-- The identifier HNH registers under with HandyNotes -- the same string
-- RegisterPluginDB, HandyNotes_NotifyUpdate, and (below) each pin's own
-- pluginName field all use to mean "this plugin".
local PLUGIN_NAME = "Homestead"

-- Homestead's vendor pins use this Blizzard atlas (PinFrameFactory).
-- Resolved to a file ID + texcoords at login because HandyNotes applies
-- icons via SetTexture only.
local VENDOR_ATLAS = "housing-decor-vendor_32"
-- Stock POI texture so pins never silently vanish if a patch renames the atlas.
local FALLBACK_ICON = "Interface\\MINIMAP\\TRACKING\\Banker"

local defaults = {
    profile = {
        icon_scale = 1.0,
        icon_alpha = 1.0,
        show_holiday_vendors = true,
        show_endeavor_vendors = true,
    },
    global = {
        -- itemID -> true for every ware ever read as owned. Only added to: a zero count can mean
        -- the housing catalog has not loaded, so it never proves an item is gone.
        ownedItems = {},
    },
}

-------------------------------------------------------------------------------
-- Icon
-------------------------------------------------------------------------------

local function ResolveIcon()
    local info = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(VENDOR_ATLAS)
    -- AtlasInfo carries either `file` (file ID) or `filename` (path);
    -- either works with SetTexture.
    local file = info and (info.file or info.filename)
    if not file then
        return FALLBACK_ICON
    end
    return {
        icon = file,
        tCoordLeft = info.leftTexCoord,
        tCoordRight = info.rightTexCoord,
        tCoordTop = info.topTexCoord,
        tCoordBottom = info.bottomTexCoord,
    }
end

-------------------------------------------------------------------------------
-- HandyNotes plugin handler
-------------------------------------------------------------------------------

-- HandyNotes draws pins at 12px x scale (screen-anchored via SetScalingLimits),
-- so these multiply that base: ~16px on the world map, slightly enlarged on the minimap.
local WORLD_PIN_SCALE = 1.35
local MINIMAP_PIN_SCALE = 1.15

-------------------------------------------------------------------------------
-- Continent-level nodes
--
-- The generated data keys nodes by each vendor's own zone map, so continent
-- maps have nothing to draw. Build one summary per zone at its rectangle center
-- when the continent is first viewed.
-------------------------------------------------------------------------------

local HBD
local continentNodes = {}
local worldNodes = {}
local summaryIconpath = FALLBACK_ICON
-- Midnight profession shop-sign vendors (npcID -> achievement ID). The pin stays hidden
-- until any character on the account has earned that profession's achievement.
local signVendorAchievements = {
    [243359] = 42788, -- Melaris: Alchemizing at Midnight
    [241451] = 42792, -- Eriden: Blacksmithing at Midnight
    [257914] = 42795, -- Quelis: Cooking at Midnight
    [243350] = 42787, -- Lyna: Enchanting at Midnight
    [241453] = 42798, -- Yatheon: Engineering at Midnight
    [258507] = 42797, -- Mowaia: Fishing at Midnight
    [256026] = 42793, -- Irodalmin: Herbalism at Midnight
    [243555] = 42796, -- Lelorian: Inscribing at Midnight
    [258480] = 42789, -- Amwa'ana: Jewelcrafting at Midnight
    [243531] = 42786, -- Zaralda: Leatherworking at Midnight
    [258540] = 42791, -- Hawli: Mining at Midnight
    [256009] = 42790, -- Rendron: Skinning at Midnight
    [243353] = 42794, -- Deynna: Tailoring at Midnight
}
local signAchievementIDs = {}
for _, achievementID in next, signVendorAchievements do
    signAchievementIDs[achievementID] = true
end
local signVendorLocked = {} -- npcID -> last verdict read
local signVerdictVersion = 0 -- bumped whenever a verdict changes
local professionVisibilityKey

-- Holiday and endeavor vendors show only while their holiday or endeavor is running.
-- The key names what is showing now; the applied key is what the cached counts were built for.
local timedVisibilityKey
local appliedTimedVisibilityKey
local activeHolidays -- nil until a calendar read succeeds, then the set of running holiday names
local pendingCombatRescan = false
local hasOpenedCalendarThisSession = false
local holidayTicker
local holidayEventByID = {} -- calendar event ID (as a string) -> holiday name
local activeTheme
local activeThemeKnown = false
local activeEndeavorTitle
local requestingInitiative = false
-- The last endeavor payload read, so repeat updates with nothing new skip the theme lookup.
local hasLastPayload = false
local lastPayloadID, lastPayloadTitle, lastPayloadDesc, lastPayloadRequired
local endeavorThemes = {}
local endeavorThemeNames = {}
local endeavorVendorNames = {}
local pendingTimedRedraw = false

-- Keep HNH's summary geography aligned with Homestead's established map rules.
-- These are display rules only; the generated vendor data remains unchanged.
local excludedContinents = { [572] = true, [1550] = true }
local continentMergesInto = { [905] = 619 }
local continentOverlaysOnParent = { [2537] = 13 }
local overlayZoneExclusions = {
    [2537] = {
        [2405] = true, [15958] = true, [2444] = true, [2694] = true, [2576] = true, [2413] = true,
        [2599] = true, [2512] = true, [2509] = true, -- Native child maps stay off the EK overlay.
    },
}
local continentZoneGroups = {
    [2537] = {
        { mapID = 2405, members = { 2405, 2599, 2444, 15958 } },
        { mapID = 2694, anchorMapIDs = { 2694, 2576, 2413 }, members = { 2694, 2576, 2413 } },
        { mapID = 2512, members = { 2512, 2509 } },
    },
}

local function DisplayContinent(continentMapID)
    return continentMergesInto[continentMapID] or continentOverlaysOnParent[continentMapID] or continentMapID
end

-- True only when the achievement is known to be unearned. A missing API or an unknown
-- answer keeps the pin. GetAchievementInfo's completed flag is account-wide.
local function ReadSignVendorLocked(npcID)
    local achievementID = signVendorAchievements[npcID]
    if not achievementID or not GetAchievementInfo then return false end
    local _, _, _, completed = GetAchievementInfo(achievementID)
    return completed == false
end

function HNH:IsProfessionVendorVisible(npcID)
    if not signVendorAchievements[npcID] then return true end
    local locked = signVendorLocked[npcID]
    if locked == nil then
        locked = ReadSignVendorLocked(npcID)
        signVendorLocked[npcID] = locked
    end
    return not locked
end

-- Rereads every sign vendor's verdict; true when any changed.
local function RefreshSignVendorVerdicts()
    local changed = false
    for npcID in next, signVendorAchievements do
        local locked = ReadSignVendorLocked(npcID)
        if locked ~= (signVendorLocked[npcID] or false) then changed = true end
        signVendorLocked[npcID] = locked
    end
    if changed then signVerdictVersion = signVerdictVersion + 1 end
    return changed
end

local function RefreshProfessionVisibilityCache()
    if signVerdictVersion == professionVisibilityKey and timedVisibilityKey == appliedTimedVisibilityKey then return end
    professionVisibilityKey = signVerdictVersion
    appliedTimedVisibilityKey = timedVisibilityKey
    continentNodes = {}
    worldNodes = {}
    ns.ZoneSummaryProjectionFailures = nil
end

local function ZoneContinent(zoneMapID)
    local info = C_Map.GetMapInfo(zoneMapID)
    while info and info.mapType and info.mapType > Enum.UIMapType.Continent do
        info = C_Map.GetMapInfo(info.parentMapID)
    end
    return (info and info.mapType == Enum.UIMapType.Continent) and info.mapID or nil
end

local function ZoneBelongsToView(zoneMapID, viewMapID)
    local continentMapID = ZoneContinent(zoneMapID)
    if not continentMapID then return false end
    if continentMapID == viewMapID then return true end
    if DisplayContinent(continentMapID) == viewMapID then
        local isParentOverlay = continentOverlaysOnParent[continentMapID] == viewMapID
        return not isParentOverlay
            or not (overlayZoneExclusions[continentMapID] and overlayZoneExclusions[continentMapID][zoneMapID])
    end
    return continentOverlaysOnParent[continentMapID] == viewMapID
        and not (overlayZoneExclusions[continentMapID] and overlayZoneExclusions[continentMapID][zoneMapID])
end

local function ProjectZoneCenterToMap(zoneMapID, continentMapID)
    if zoneMapID == continentMapID then return 0.5, 0.5, "same_map" end

    local currentMapID = zoneMapID
    local x, y = 0.5, 0.5
    local visited = {}
    local failureReason

    while currentMapID and currentMapID ~= continentMapID do
        if visited[currentMapID] then
            failureReason = "map_parent_cycle"
            break
        end
        visited[currentMapID] = true

        local info = C_Map.GetMapInfo(currentMapID)
        local parentMapID = info and info.parentMapID
        if not parentMapID then
            failureReason = "no_parent_path"
            break
        end

        local minX, maxX, minY, maxY = C_Map.GetMapRectOnMap(currentMapID, parentMapID)
        if minX == nil or maxX == nil or minY == nil or maxY == nil then
            failureReason = "map_rectangle_unavailable"
            break
        end
        if minX == maxX and minY == maxY then
            failureReason = "map_rectangle_degenerate"
            break
        end

        x = minX + ((maxX - minX) * x)
        y = minY + ((maxY - minY) * y)
        currentMapID = parentMapID
    end

    if currentMapID == continentMapID and x >= 0 and x < 1 and y >= 0 and y < 1 then
        return x, y, "rect_projection"
    end

    if HBD and HBD.TranslateZoneCoordinates then
        local fallbackX, fallbackY = HBD:TranslateZoneCoordinates(0.5, 0.5, zoneMapID, continentMapID)
        if fallbackX and fallbackY and fallbackX >= 0 and fallbackX < 1 and fallbackY >= 0 and fallbackY < 1 then
            return fallbackX, fallbackY, "hbd_fallback"
        end
    end

    return nil, nil, failureReason or "no_parent_path"
end

local function PackSummaryCoordinate(x, y)
    -- HandyNotes coords pack as XXXXYYYY (see getXY); x or y of 1.0 would overflow into the next field.
    if x < 0 or x >= 1 or y < 0 or y >= 1 then return nil end
    local packedX = math.floor(x * 10000 + 0.5)
    local packedY = math.floor(y * 10000 + 0.5)
    if packedX < 0 or packedX > 9999 or packedY < 0 or packedY > 9999 then return nil end
    return packedX, packedY
end

local function NudgeSummaryCoordinate(nodes, x, y)
    local packedX, packedY = PackSummaryCoordinate(x, y)
    if not packedX then return nil end
    while nodes[packedX * 10000 + packedY] do
        if packedY < 9999 then
            packedY = packedY + 1
        elseif packedX < 9999 then
            packedX = packedX + 1
        else
            return nil
        end
    end
    return packedX * 10000 + packedY
end

local function VendorShownAt(vendor, mapID, coord, faction)
    local nodeFaction
    if vendor.factionByPosition then
        local positions = vendor.factionByPosition[mapID]
        nodeFaction = positions and positions[coord]
    elseif vendor.factionByMap then
        nodeFaction = vendor.factionByMap[mapID]
    else
        nodeFaction = vendor.faction
    end
    return not nodeFaction or nodeFaction == faction
end

-- Hidden whenever the setting is off or the holiday or endeavor can't be confirmed as running.
local function TimedVendorShown(vendor)
    local kind = vendor.kind
    if kind == nil then return true end
    if kind == "event" then
        return db.profile.show_holiday_vendors and activeHolidays ~= nil and activeHolidays[vendor.event] == true or false
    elseif kind == "endeavor" then
        return db.profile.show_endeavor_vendors and activeThemeKnown and activeTheme ~= nil and activeTheme == vendor.theme or false
    end
    return false -- a kind this version doesn't know
end

local function GetProjectedNodes(viewMapID, faction, isWorld)
    RefreshProfessionVisibilityCache()
    local factionKey = faction or "Neutral"
    local viewCache = isWorld and worldNodes or continentNodes
    local cachedNodes = viewCache[viewMapID]
    if not cachedNodes then
        cachedNodes = {}
        viewCache[viewMapID] = cachedNodes
    end
    local nodes = cachedNodes[factionKey]
    if nodes then return nodes end

    nodes = {}
    cachedNodes[factionKey] = nodes
    -- Diagnostic record read by tests/; not a dead store.
    ns.ZoneSummaryProjectionFailures = ns.ZoneSummaryProjectionFailures or {}
    local viewFailures = ns.ZoneSummaryProjectionFailures[viewMapID]
    if not viewFailures then
        viewFailures = {}
        ns.ZoneSummaryProjectionFailures[viewMapID] = viewFailures
    end
    local failures = {}
    viewFailures[factionKey] = failures

    local zoneMapIDs = {}
    for zoneMapID in next, ns.Nodes do
        local info = C_Map.GetMapInfo(zoneMapID)
        local belongsToView
        if isWorld then
            local continentMapID = ZoneContinent(zoneMapID)
            belongsToView = continentMapID ~= nil and not excludedContinents[continentMapID]
        else
            belongsToView = ZoneBelongsToView(zoneMapID, viewMapID)
        end
        if info and info.mapType and info.mapType > Enum.UIMapType.Continent and belongsToView then
            zoneMapIDs[#zoneMapIDs + 1] = zoneMapID
        end
    end
    -- Sorted so collision nudging places summaries the same way every session.
    table.sort(zoneMapIDs)

    if isWorld then
        local continentVendors = {}
        for _, zoneMapID in ipairs(zoneMapIDs) do
            local continentMapID = DisplayContinent(ZoneContinent(zoneMapID))
            if continentMapID then
                local vendors = continentVendors[continentMapID]
                if not vendors then
                    vendors = {}
                    continentVendors[continentMapID] = vendors
                end
                for coord, npcID in next, ns.Nodes[zoneMapID] do
                    local vendor = ns.Vendors[npcID]
                    if vendor and HNH:IsProfessionVendorVisible(npcID)
                        and VendorShownAt(vendor, zoneMapID, coord, faction) and TimedVendorShown(vendor) then
                        vendors[npcID] = true
                    end
                end
            end
        end

        local continentMapIDs = {}
        for continentMapID in next, continentVendors do
            continentMapIDs[#continentMapIDs + 1] = continentMapID
        end
        table.sort(continentMapIDs)

        for _, continentMapID in ipairs(continentMapIDs) do
            local vendors = continentVendors[continentMapID]
            local vendorCount = 0
            for _ in next, vendors do
                vendorCount = vendorCount + 1
            end
            if vendorCount > 0 then
                local x, y, projectionReason = ProjectZoneCenterToMap(continentMapID, viewMapID)
                if not x or not y then
                    failures[continentMapID] = projectionReason
                else
                    local coord = NudgeSummaryCoordinate(nodes, x, y)
                    if not coord then
                        failures[continentMapID] = "Summary coordinate is outside map bounds"
                    else
                        nodes[coord] = {
                            kind = "continentSummary",
                            mapID = continentMapID,
                            vendorCount = vendorCount,
                        }
                    end
                end
            end
        end
    else
        local groupedZoneIDs = {}
        local groups = continentZoneGroups[viewMapID]
        if groups then
            for _, group in ipairs(groups) do
                local vendors = {}
                for _, zoneMapID in ipairs(group.members) do
                    groupedZoneIDs[zoneMapID] = true
                    for coord, npcID in next, ns.Nodes[zoneMapID] or {} do
                        local vendor = ns.Vendors[npcID]
                        if vendor and HNH:IsProfessionVendorVisible(npcID)
                            and VendorShownAt(vendor, zoneMapID, coord, faction) and TimedVendorShown(vendor) then
                            vendors[npcID] = true
                        end
                    end
                end
                local vendorCount = 0
                for _ in next, vendors do vendorCount = vendorCount + 1 end
                if vendorCount > 0 then
                    local x, y, projectionReason
                    local anchorMapIDs = group.anchorMapIDs or { group.mapID }
                    for _, anchorMapID in ipairs(anchorMapIDs) do
                        x, y, projectionReason = ProjectZoneCenterToMap(anchorMapID, viewMapID)
                        if x and y then break end
                    end
                    if not x or not y then
                        failures[group.mapID] = projectionReason
                    else
                        local coord = NudgeSummaryCoordinate(nodes, x, y)
                        if not coord then
                            failures[group.mapID] = "Summary coordinate is outside map bounds"
                        else
                            nodes[coord] = {
                                kind = "zoneSummary",
                                zoneMapID = group.mapID,
                                vendorCount = vendorCount,
                            }
                        end
                    end
                end
            end
        end
        for _, zoneMapID in ipairs(zoneMapIDs) do
            if not groupedZoneIDs[zoneMapID] then
            local vendors = {}
            for coord, npcID in next, ns.Nodes[zoneMapID] do
                local vendor = ns.Vendors[npcID]
                if vendor and HNH:IsProfessionVendorVisible(npcID)
                    and VendorShownAt(vendor, zoneMapID, coord, faction) and TimedVendorShown(vendor) then
                    vendors[npcID] = true
                end
            end
            local vendorCount = 0
            for _ in next, vendors do
                vendorCount = vendorCount + 1
            end

            if vendorCount > 0 then
                local x, y, projectionReason = ProjectZoneCenterToMap(zoneMapID, viewMapID)
                if not x or not y then
                    failures[zoneMapID] = projectionReason
                else
                    local coord = NudgeSummaryCoordinate(nodes, x, y)
                    if not coord then
                        failures[zoneMapID] = "Summary coordinate is outside map bounds"
                    else
                        nodes[coord] = {
                            kind = "zoneSummary",
                            zoneMapID = zoneMapID,
                            vendorCount = vendorCount,
                        }
                    end
                end
            end
            end
        end
    end
    return nodes
end

-------------------------------------------------------------------------------
-- Counted world/continent badges
-------------------------------------------------------------------------------

-- HandyNotes owns its pin frames and exposes no supported child-frame hook for
-- a count label. Use the same plain-frame/canvas approach as Homestead for
-- summaries, while leaving ordinary zone and minimap pins with HandyNotes.
local activeSummaryPins = {}
-- Badge frames are never freed, so cleared ones wait here to be reused.
local freeSummaryPins = {}

function HNH:GetSummaryVisualSizes(uiScale)
    uiScale = uiScale or (UIParent and UIParent.GetEffectiveScale and UIParent:GetEffectiveScale()) or 1
    local scaleCompensation = uiScale > 0 and (1 / uiScale) or 1
    local adjustedSize = math.floor((11 * scaleCompensation) + 0.5)
    local iconSize = math.floor((adjustedSize * 1.15) + 0.5)
    return adjustedSize, iconSize
end

function HNH:GetSummaryFrameLayering()
    -- Deliberately raised above the map's own pins; lowering this hides the badges under them.
    return "MEDIUM", 2024
end

function HNH:GetMinimapPinScale()
    return MINIMAP_PIN_SCALE
end

local function ClearSummaryPins()
    for index = #activeSummaryPins, 1, -1 do
        local frame = activeSummaryPins[index]
        frame:Hide()
        frame:ClearAllPoints()
        frame:SetParent(UIParent)
        frame.node = nil
        freeSummaryPins[#freeSummaryPins + 1] = frame
        activeSummaryPins[index] = nil
    end
end

local function PositionSummaryPin(frame, x, y)
    local canvas = WorldMapFrame and WorldMapFrame.GetCanvas and WorldMapFrame:GetCanvas()
    if not canvas then return false end
    local width, height = canvas:GetWidth(), canvas:GetHeight()
    if not width or not height or width <= 0 or height <= 0 then return false end
    local canvasScale = canvas:GetEffectiveScale() or 1
    local uiScale = UIParent:GetEffectiveScale() or 1
    -- Counter the canvas zoom so pins stay a constant screen size; SetPoint offsets are then in the pin's scaled units, hence the / scale.
    local scale = canvasScale > 0 and uiScale / canvasScale or 1
    frame:SetScale(scale)
    frame:ClearAllPoints()
    frame:SetPoint("CENTER", canvas, "TOPLEFT", (width * x) / scale, -(height * y) / scale)
    frame:Show()
    return true
end

function HNH:ShowSummaryTooltip(frame, node)
    local mapID = node.mapID or node.zoneMapID
    local mapInfo = C_Map.GetMapInfo(mapID)
    GameTooltip:SetOwner(frame, "ANCHOR_RIGHT")
    GameTooltip:SetText(mapInfo and mapInfo.name or L["Unknown"])
    GameTooltip:AddLine(string.format(L["Vendors: %d"], node.vendorCount))
    GameTooltip:AddLine(node.kind == "continentSummary" and L["Click to view continent"] or L["Click to view zone"])
    GameTooltip:Show()
end

-- A map change started from addon code in combat makes Blizzard's pin
-- acquisition run tainted and hit protected calls, so refuse it there.
local function OpenSummaryMap(node)
    if InCombatLockdown() then
        if UIErrorsFrame then
            UIErrorsFrame:AddMessage(ERR_NOT_IN_COMBAT or "You can't do that while in combat.", 1.0, 0.1, 0.1)
        end
        return
    end
    if WorldMapFrame and WorldMapFrame.SetMapID then
        WorldMapFrame:SetMapID(node.mapID or node.zoneMapID)
    end
end

local function RenderSummaryPins()
    ClearSummaryPins()
    if not WorldMapFrame or not WorldMapFrame.IsShown or not WorldMapFrame:IsShown() then return end
    local mapID = WorldMapFrame.GetMapID and WorldMapFrame:GetMapID()
    local mapInfo = mapID and C_Map.GetMapInfo(mapID)
    if not mapInfo or (mapInfo.mapType ~= Enum.UIMapType.World and mapInfo.mapType ~= Enum.UIMapType.Continent) then return end

    local nodes = GetProjectedNodes(mapID, UnitFactionGroup("player"), mapInfo.mapType == Enum.UIMapType.World)
    local adjustedSize, iconSize = HNH:GetSummaryVisualSizes()
    local fontSize = math.max(8, math.floor(adjustedSize * 0.46))
    local textOffset = math.max(1, math.floor(adjustedSize * 0.12))
    for coord, node in next, nodes do
        local x, y = HandyNotes:getXY(coord)
        local canvas = WorldMapFrame:GetCanvas()
        local frame = freeSummaryPins[#freeSummaryPins]
        if frame then
            freeSummaryPins[#freeSummaryPins] = nil
            frame:SetParent(canvas)
        else
            frame = CreateFrame("Frame", nil, canvas)
            frame:EnableMouse(true)
            frame.icon = frame:CreateTexture(nil, "ARTWORK")
            frame.icon:SetPoint("TOP", frame, "TOP", 0, 0)
            if type(summaryIconpath) == "table" then
                frame.icon:SetTexture(summaryIconpath.icon)
                frame.icon:SetTexCoord(summaryIconpath.tCoordLeft, summaryIconpath.tCoordRight, summaryIconpath.tCoordTop, summaryIconpath.tCoordBottom)
            else
                frame.icon:SetTexture(summaryIconpath)
            end
            frame.count = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal", 2)
            frame.count:SetTextColor(1, 1, 1)
            frame.count:SetShadowColor(0, 0, 0, 1)
            frame.count:SetShadowOffset(1, -1)
            -- Handlers read self.node; a pooled badge is reused for other nodes.
            frame:SetScript("OnEnter", function(self)
                if not self.node then return end
                HNH:ShowSummaryTooltip(self, self.node)
            end)
            frame:SetScript("OnLeave", function() GameTooltip:Hide() end)
            frame:SetScript("OnMouseUp", function(self, button)
                if not self.node then return end
                if button == "LeftButton" then OpenSummaryMap(self.node) end
            end)
        end
        frame.node = node
        local strata, frameLevel = HNH:GetSummaryFrameLayering()
        frame:SetFrameStrata(strata)
        frame:SetFrameLevel(frameLevel)
        frame:SetSize(adjustedSize, adjustedSize + fontSize + textOffset)
        frame.icon:SetSize(iconSize, iconSize)
        frame.count:ClearAllPoints()
        frame.count:SetPoint("TOP", frame.icon, "BOTTOM", 0, -textOffset)
        frame.count:SetText(tostring(node.vendorCount))
        local fontPath = frame.count:GetFont()
        frame.count:SetFont(fontPath, fontSize, "OUTLINE")
        activeSummaryPins[#activeSummaryPins + 1] = frame
        PositionSummaryPin(frame, x, y)
    end
end

local summaryMapProvider

local function RegisterSummaryMapProvider()
    if not WorldMapFrame or not WorldMapFrame.AddDataProvider or not CreateFromMixins or not MapCanvasDataProviderMixin then return end
    if summaryMapProvider then return end
    summaryMapProvider = CreateFromMixins(MapCanvasDataProviderMixin)
    function summaryMapProvider:OnMapChanged() RenderSummaryPins() end
    function summaryMapProvider:OnCanvasSizeChanged() RenderSummaryPins() end
    function summaryMapProvider:OnCanvasScaleChanged() RenderSummaryPins() end
    WorldMapFrame:AddDataProvider(summaryMapProvider)
end

-- Node lookup shared by tooltip and click handlers: zone nodes come from the
-- generated data, continent nodes from the projected cache.
local function NodeAt(uiMapID, coord, faction)
    RefreshProfessionVisibilityCache()
    local info = C_Map.GetMapInfo(uiMapID)
    if info and (info.mapType == Enum.UIMapType.Continent or info.mapType == Enum.UIMapType.World) then
        local viewCache = info.mapType == Enum.UIMapType.World and worldNodes or continentNodes
        local factionKey = faction or "Neutral"
        local cachedNodes = viewCache[uiMapID]
        local nodes = cachedNodes and cachedNodes[factionKey]
        return nodes and nodes[coord] or nil
    end
    local nodes = ns.Nodes[uiMapID]
    local npcID = nodes and nodes[coord]
    local vendor = ns.Vendors[npcID]
    if vendor and VendorShownAt(vendor, uiMapID, coord, faction) then
        return npcID
    end
end

do
    local playerFaction, pathScale, nodeMapID

    local function iter(nodes, prestate)
        if not nodes then return nil end
        local coord, node = next(nodes, prestate)
        while coord do
            if type(node) == "table" and (node.kind == "zoneSummary" or node.kind == "continentSummary") then
                return coord, nil, summaryIconpath, pathScale * db.profile.icon_scale, db.profile.icon_alpha
            end
            local vendor = ns.Vendors[node]
            if vendor and HNH:IsProfessionVendorVisible(node)
                and VendorShownAt(vendor, nodeMapID, coord, playerFaction) and TimedVendorShown(vendor) then
                return coord, nil, iconpath, pathScale * db.profile.icon_scale, db.profile.icon_alpha
            end
            coord, node = next(nodes, coord)
        end
        return nil
    end

    function HNH:GetNodes2(uiMapID, minimap)
        playerFaction = UnitFactionGroup("player")
        pathScale = minimap and MINIMAP_PIN_SCALE or WORLD_PIN_SCALE
        nodeMapID = uiMapID
        local nodes = ns.Nodes[uiMapID]
        if not minimap then
            local info = C_Map.GetMapInfo(uiMapID)
            -- The world map draws continent/world summaries through our own data provider; returning nodes here would draw them twice.
            if info and info.mapType == Enum.UIMapType.Continent then
                if WorldMapFrame and WorldMapFrame.GetCanvas then return iter, nil, nil end
                nodes = GetProjectedNodes(uiMapID, playerFaction, false)
            elseif info and info.mapType == Enum.UIMapType.World then
                if WorldMapFrame and WorldMapFrame.GetCanvas then return iter, nil, nil end
                nodes = GetProjectedNodes(uiMapID, playerFaction, true)
            end
        end
        return iter, nodes, nil
    end
end

-------------------------------------------------------------------------------
-- Tooltip
-------------------------------------------------------------------------------

local LONG_WARES_THRESHOLD = 15
local MAX_VISIBLE_WARE_ROWS = 15
local currentHover
local plainTooltip
local interactiveTooltip
local tooltipSearchBox
local tooltipSearchTimer
local tooltipSearchQuery = ""
local suppressTooltipSearchChanged = false
local mapHideHookInstalled = false

-- Returns (costs, complete) for an item: one text per payment option, each gold,
-- currency icons, and reagent item icons, with names as the fallback.
-- Currency and item lookups routinely return nil until the client has the data. Such a
-- result is marked incomplete and never cached, so a later render can fill it in.
-- Resolved strings are cached because the tooltip re-renders on every item load; uncached, large vendors go quadratic.
-- item.costCache: nil = not computed yet, false = no cost line, table = resolved cost texts.
-- false covers an item with nothing to pay and one whose cost is not known.
-- Grey, matching the location and "Items unknown" lines.
local OTHER_COST_TEXT = "|cFFB3B3B3" .. L["(other cost)"] .. "|r"

-- Calls visitor(bundle) for the item's primary bundle, then each alternative.
local function ForEachCostBundle(item, visitor)
    visitor(item)
    if item.alternatives then
        for _, bundle in ipairs(item.alternatives) do visitor(bundle) end
    end
end

-- One payment bundle: (text or nil, part count, degraded).
local function FormatBundle(item)
    local parts = {}
    -- Appended after the loops so the marker always lands last, even when an early lookup fails.
    local needsOtherCost = false
    -- Separate from needsOtherCost: an otherCost marker is safe to cache, a degraded lookup never is.
    local degraded = false

    if item.price and item.price > 0 then
        parts[#parts + 1] = C_CurrencyInfo.GetCoinTextureString(item.price)
    end
    if item.currencies then
        for _, currency in ipairs(item.currencies) do
            local info = C_CurrencyInfo.GetCurrencyInfo(currency.id)
            if info and info.iconFileID then
                parts[#parts + 1] = currency.amount .. " |T" .. info.iconFileID .. ":0:0|t"
            elseif info and info.name then
                parts[#parts + 1] = currency.amount .. " " .. info.name
            else
                -- Not loaded yet (normal, not rare): never show the raw ID; mark it and skip caching.
                needsOtherCost = true
                degraded = true
            end
        end
    end
    if item.items then
        for _, itemCost in ipairs(item.items) do
            local icon = C_Item.GetItemIconByID(itemCost.id)
            if icon then
                parts[#parts + 1] = itemCost.amount .. " |T" .. icon .. ":0:0|t"
            else
                local name = C_Item.GetItemNameByID(itemCost.id)
                if name then
                    parts[#parts + 1] = itemCost.amount .. " " .. name
                else
                    -- Not loaded yet (normal for unseen reagents): never show the raw ID; mark it and skip caching.
                    needsOtherCost = true
                    degraded = true
                end
            end
        end
    end
    -- Keep: an otherCost row's listed price is only part of its cost; without the marker the tooltip understates it.
    if item.otherCost then
        needsOtherCost = true
    end
    if needsOtherCost then
        parts[#parts + 1] = OTHER_COST_TEXT
    end

    return (#parts > 0) and table.concat(parts, " + ") or nil, #parts, degraded
end

local function FormatCostOptions(item)
    if item.costCache ~= nil then
        if item.costCache == false then return nil, true end
        return item.costCache, true
    end

    -- A cost the shipped data marks unresolved is left off, whatever payload
    -- it carries.
    if item.costStatus == "unresolved" then
        item.costCache = false
        return nil, true
    end

    local cost, _, degraded = FormatBundle(item)
    local texts = cost and { cost } or nil
    if item.alternatives and #item.alternatives > 0 then
        -- Each bundle is its own entry. If any option has nothing to show, the
        -- list would be incomplete, so the whole cost is left off.
        local complete = cost ~= nil
        for _, bundle in ipairs(item.alternatives) do
            local text, _, bundleDegraded = FormatBundle(bundle)
            degraded = degraded or bundleDegraded
            if text and texts then
                texts[#texts + 1] = text
            else
                complete = false
            end
        end
        if not complete then texts = nil end
    end

    if degraded then
        -- Don't memoize: complete == false keeps the hover pending so it re-renders once the data loads.
        return texts, false
    end
    item.costCache = texts or false
    return texts, true
end

local function BundleMatchesTooltipSearch(bundle)
    if bundle.currencies then
        for _, currency in ipairs(bundle.currencies) do
            local info = C_CurrencyInfo.GetCurrencyInfo(currency.id)
            if info and info.name and info.name:lower():find(tooltipSearchQuery, 1, true) then
                return true
            end
        end
    end
    if bundle.items then
        for _, itemCost in ipairs(bundle.items) do
            -- GetItemNameByID, not GetItemInfo, so the search never triggers
            -- item loads; it returns nil when uncached and the row simply
            -- doesn't match on reagent name yet.
            local name = C_Item.GetItemNameByID(itemCost.id)
            if name and name:lower():find(tooltipSearchQuery, 1, true) then
                return true
            end
        end
    end
    return false
end

-- Whether row `index` of an item's cost entries (as FormatCostOptions
-- returned them) matches the search. The name matches every row; a component
-- matches only the row that shows it. An unresolved cost shows no components,
-- so none of them are searched either.
local function RowMatchesTooltipSearch(item, itemName, texts, index)
    if tooltipSearchQuery == "" then return true end
    if itemName and itemName:lower():find(tooltipSearchQuery, 1, true) then
        return true
    end
    if item.costStatus == "unresolved" then return false end
    local alternatives = item.alternatives
    local bundle
    if texts and alternatives and #texts == #alternatives + 1 then
        bundle = index == 1 and item or alternatives[index - 1]
    elseif not (alternatives and #alternatives > 0) then
        bundle = item
    end
    return bundle ~= nil and BundleMatchesTooltipSearch(bundle)
end

local function ClientName(s)
    if type(s) == "string" and s ~= "" then return s end
end

-- Holiday names come from the data in English. The calendar's own title can't be read
-- safely (it may be a protected value), so translate the known names here.
local HOLIDAY_NAMES = {
    ["Hallow's End"] = L["Hallow's End"],
    ["Lunar Festival"] = L["Lunar Festival"],
}

local function AddVendorHeader(tooltip, token)
    local vendor = token.vendor
    tooltip:SetText(vendor.name)
    local mapInfo = C_Map.GetMapInfo(token.mapID)
    local zone = ClientName(mapInfo and mapInfo.name) or vendor.zone
    -- GetAreaInfo can return nil or "" despite its documentation; keep ClientName.
    local pinLocation = token.location
    local subzone = pinLocation and (pinLocation.areaID and C_Map.GetAreaInfo
        and ClientName(C_Map.GetAreaInfo(pinLocation.areaID)) or pinLocation.subzone)
    local location = (subzone and zone) and (subzone .. ", " .. zone) or subzone or zone
    if location then
        tooltip:AddLine(location, 0.7, 0.7, 0.7)
    end
    if vendor.kind == "event" then
        tooltip:AddLine(string.format(L["Holiday: %s"], HOLIDAY_NAMES[vendor.event] or vendor.event), 0.7, 0.7, 0.7)
    elseif vendor.kind == "endeavor" then
        -- The live title is already in the player's language; the theme name covers a payload without one.
        tooltip:AddLine(string.format(L["Endeavor: %s"], activeEndeavorTitle or vendor.theme), 0.7, 0.7, 0.7)
    end
end

local function GetPlainTooltip()
    if plainTooltip then return plainTooltip end
    plainTooltip = CreateFrame("GameTooltip", "HandyNotesHomesteadTooltip", UIParent, "GameTooltipTemplate")
    plainTooltip:SetFrameStrata("TOOLTIP")
    plainTooltip:SetClampedToScreen(true)
    return plainTooltip
end

local storageFrame
local storageSearcher -- held so the search is not collected before the game answers it
local storageAnswered = false

local function ReadTotalOwned(entryType, recordID)
    local info = C_HousingCatalog.GetCatalogEntryInfoByRecordID(entryType, recordID)
    return info and info.totalNumStored + info.remainingRedeemable + info.totalNumPlaced or 0
end

local function IsWareOwned(itemID)
    local ownedItems = db.global.ownedItems
    if ownedItems[itemID] then return true end
    if not storageAnswered then return false end
    local decorID = ns.DecorIDs[itemID]
    local recordID = decorID or ns.RoomIDs[itemID]
    if not recordID then return false end
    local entryType = decorID and Enum.HousingCatalogEntryType.Decor or Enum.HousingCatalogEntryType.Room
    local ok, count = pcall(ReadTotalOwned, entryType, recordID)
    if not ok or count <= 0 then return false end
    ownedItems[itemID] = true
    return true
end

-- Name colour of a ware: green when owned, else white.
local function WareColor(itemID)
    if IsWareOwned(itemID) then return 0, 1, 0 end
    return 1, 1, 1
end

local function RenderPlainTooltip(tooltip, token)
    local vendor = token.vendor
    tooltip:ClearLines()
    AddVendorHeader(tooltip, token)

    local pending = false
    if #vendor.items > 0 then
        tooltip:AddLine(" ")
        tooltip:AddLine(L["Items"] .. L[":"], 1, 0.82, 0)
        local matches = 0
        for _, item in ipairs(vendor.items) do
            local itemName = C_Item.GetItemInfo(item.id)
            if not itemName then pending = true end
            local costs, complete = FormatCostOptions(item)
            local r, g, b = WareColor(item.id)
            for i = 1, costs and #costs or 1 do
                if RowMatchesTooltipSearch(item, itemName, costs, i) then
                    matches = matches + 1
                    if not complete then pending = true end
                    if costs then
                        tooltip:AddDoubleLine(itemName or "...", costs[i], r, g, b, 1, 1, 1)
                    else
                        tooltip:AddLine(itemName or "...", r, g, b)
                    end
                end
            end
        end
        if matches == 0 then tooltip:AddLine(L["No results found"], 0.7, 0.7, 0.7) end
    else
        tooltip:AddLine(" ")
        tooltip:AddLine(L["Items unknown"], 0.7, 0.7, 0.7)
    end

    tooltip:Show()
    return pending
end

-- A GameTooltip, like the plain path, plus a scroll bar and search box in reserved padding.
-- GameTooltip_OnHide clears that padding, so it is re-applied on every render.
-- MinimalScrollBar's arrows are 17px wide, centred on an 8px track; size the column for the arrows.
local INTERACTIVE_RIGHT_PADDING = 24
local INTERACTIVE_BAR_INSET = 10
local INTERACTIVE_BOTTOM_PADDING = 26
local INTERACTIVE_MIN_WIDTH = 240
local syncingScrollBar = false
local AnchorInteractiveTooltip

local function ScrollMaximum(frame)
    return math.max(0, (frame.matchCount or 0) - MAX_VISIBLE_WARE_ROWS)
end

local function SyncScrollBar(frame)
    local bar = frame.scrollBar
    local maximum = ScrollMaximum(frame)
    if maximum == 0 then
        bar:Hide()
        return
    end
    bar:Show()
    -- Suppresses the bar's own OnScroll callback while we set its position.
    syncingScrollBar = true
    bar:SetVisibleExtentPercentage(MAX_VISIBLE_WARE_ROWS / frame.matchCount)
    bar:SetPanExtentPercentage(1 / maximum)
    bar:SetScrollPercentage(frame.scrollOffset / maximum, ScrollBoxConstants.NoScrollInterpolation)
    syncingScrollBar = false
end

-- Emits the header plus the matching wares from `first` (1-based match
-- index) for up to `limit` rows, with the plain tooltip's exact calls.
-- `everyWare` ignores the search query (the width-measuring pass) and leaves every
-- name white, so measuring reads no ownership. Returns
-- true if any drawn row's cost was incomplete (see FormatCostOptions).
local function AddInteractiveLines(frame, token, first, limit, everyWare)
    frame:ClearLines()
    AddVendorHeader(frame, token)
    frame:AddLine(" ")
    frame:AddLine(L["Items"] .. L[":"], 1, 0.82, 0)
    local matchIndex = 0
    local shown = 0
    local pending = false
    for _, item in ipairs(token.vendor.items) do
        local itemName = C_Item.GetItemInfo(item.id)
        local costs, complete = FormatCostOptions(item)
        local r, g, b
        for i = 1, costs and #costs or 1 do
            if everyWare or RowMatchesTooltipSearch(item, itemName, costs, i) then
                matchIndex = matchIndex + 1
                if matchIndex >= first and shown < limit then
                    shown = shown + 1
                    if not complete then pending = true end
                    if everyWare then
                        r, g, b = 1, 1, 1
                    elseif not r then
                        r, g, b = WareColor(item.id)
                    end
                    if costs then
                        frame:AddDoubleLine(itemName or "...", costs[i], r, g, b, 1, 1, 1)
                    else
                        frame:AddLine(itemName or "...", r, g, b)
                    end
                end
            end
        end
    end
    if matchIndex == 0 then frame:AddLine(L["No results found"], 0.7, 0.7, 0.7) end
    return pending
end

local function RenderInteractiveTooltip(token)
    local vendor = token.vendor
    local frame = interactiveTooltip
    local pending = false
    local matches = 0
    local resolved = 0
    for _, item in ipairs(vendor.items) do
        local itemName = C_Item.GetItemInfo(item.id)
        if itemName then resolved = resolved + 1 else pending = true end
        -- Count complete costs too: a reagent resolving late must also trigger a re-measure.
        local costs, costComplete = FormatCostOptions(item)
        if costComplete then resolved = resolved + 1 else pending = true end
        for i = 1, costs and #costs or 1 do
            if RowMatchesTooltipSearch(item, itemName, costs, i) then
                matches = matches + 1
            end
        end
    end
    frame.matchCount = matches
    frame.scrollOffset = math.min(frame.scrollOffset or 0, ScrollMaximum(frame))
    local scrollable = matches > MAX_VISIBLE_WARE_ROWS
    local rightPadding = scrollable and INTERACTIVE_RIGHT_PADDING or 0

    -- Width is measured for the hovered location from every ware (query ignored) and frozen, so
    -- scrolling or searching never resizes the tooltip under the cursor and closes it.
    if frame.measuredVendor ~= vendor or frame.measuredLocation ~= token.location or frame.measuredResolved ~= resolved then
        if AddInteractiveLines(frame, token, 1, math.huge, true) then pending = true end
        -- Reset the minimum before measuring or the previous vendor's width
        -- would floor this one's measurement.
        frame:SetMinimumWidth(INTERACTIVE_MIN_WIDTH)
        frame:SetPadding(rightPadding, INTERACTIVE_BOTTOM_PADDING)
        frame:Show()
        local width = frame:GetWidth()
        if width > 0 then
            frame.measuredWidth = math.max(INTERACTIVE_MIN_WIDTH, width)
            frame.measuredVendor = vendor
            frame.measuredLocation = token.location
            frame.measuredResolved = resolved
        else
            frame.measuredWidth = INTERACTIVE_MIN_WIDTH
            frame.measuredVendor = nil
        end
    end

    if AddInteractiveLines(frame, token, frame.scrollOffset + 1, MAX_VISIBLE_WARE_ROWS) then pending = true end
    frame:SetMinimumWidth(frame.measuredWidth)
    frame:SetPadding(rightPadding, INTERACTIVE_BOTTOM_PADDING)
    frame:Show()
    -- Anchor once per hover, and only once the height is non-zero (zero misreads as room
    -- below). Never re-anchor: a narrowing search would flip the tooltip out from under the cursor.
    if frame.anchorPin and frame:GetHeight() > 0 then
        AnchorInteractiveTooltip(frame, frame.anchorPin)
        frame.anchorPin = nil
    end
    SyncScrollBar(frame)
    return pending
end

-- Butts the tooltip edge-to-edge against the pin (a corner touch closes on the
-- crossing). Hangs down unless that would overhang the screen, where clamping would
-- slide it off the pin. The vertical test uses effective scale: pins sit on the scaled map canvas.
AnchorInteractiveTooltip = function(frame, pin)
    local flip = pin:GetCenter() > UIParent:GetCenter()
    local hangsDown = true
    local pinTop = pin:GetTop()
    if pinTop then
        local roomBelow = pinTop * pin:GetEffectiveScale()
        hangsDown = roomBelow >= frame:GetHeight() * frame:GetEffectiveScale()
    end
    frame:ClearAllPoints()
    if hangsDown then
        frame:SetPoint(flip and "TOPRIGHT" or "TOPLEFT", pin, flip and "TOPLEFT" or "TOPRIGHT", 0, 0)
    else
        frame:SetPoint(flip and "BOTTOMRIGHT" or "BOTTOMLEFT", pin, flip and "BOTTOMLEFT" or "BOTTOMRIGHT", 0, 0)
    end
end

local function CloseInteractiveTooltip()
    if not interactiveTooltip then return end
    if tooltipSearchTimer then tooltipSearchTimer:Cancel(); tooltipSearchTimer = nil end
    tooltipSearchQuery = ""
    if tooltipSearchBox then
        tooltipSearchBox:ClearFocus()
        tooltipSearchBox:Hide()
    end
    interactiveTooltip:Hide()
end

-- Unconditional teardown for the cases where the cursor is gone for good (the
-- map closed, the pin vanished) rather than merely crossing pin to tooltip.
local function CloseAllVendorTooltips()
    currentHover = nil
    if plainTooltip then plainTooltip:Hide() end
    CloseInteractiveTooltip()
end

-- Holding the scroll bar thumb fires OnScroll every frame; offsets are whole
-- rows, so most of those resolve to the offset already shown and must not
-- re-render.
local function SetInteractiveScrollOffset(offset)
    local frame = interactiveTooltip
    offset = math.max(0, math.min(ScrollMaximum(frame), offset))
    if offset == frame.scrollOffset then return end
    frame.scrollOffset = offset
    if currentHover and currentHover.kind == "interactive" then
        RenderInteractiveTooltip(currentHover)
    end
end

local function EnsureInteractiveTooltip()
    if interactiveTooltip then return interactiveTooltip end
    local frame = CreateFrame("GameTooltip", "HandyNotesHomesteadWaresTooltip", UIParent, "GameTooltipTemplate")
    frame:SetFrameStrata("TOOLTIP")
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:EnableMouseWheel(true)
    frame:EnableKeyboard(true)

    local bar = CreateFrame("EventFrame", nil, frame, "MinimalScrollBar")
    bar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -INTERACTIVE_BAR_INSET, -8)
    bar:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -INTERACTIVE_BAR_INSET, INTERACTIVE_BOTTOM_PADDING + 4)
    bar:Init(1, 1)
    bar:RegisterCallback(BaseScrollBoxEvents.OnScroll, function(_, percentage)
        -- SyncScrollBar's SetScrollPercentage re-fires OnScroll; ignore it so rounding can't feed back into the offset.
        if syncingScrollBar then return end
        SetInteractiveScrollOffset(math.floor(percentage * ScrollMaximum(frame) + 0.5))
    end, frame)
    frame.scrollBar = bar

    tooltipSearchBox = CreateFrame("EditBox", nil, frame, "SearchBoxTemplate")
    tooltipSearchBox:SetAutoFocus(false)
    tooltipSearchBox:SetMaxLetters(50)
    tooltipSearchBox:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 12, 6)
    tooltipSearchBox:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -12, 6)
    tooltipSearchBox:SetHeight(20)
    tooltipSearchBox.Instructions:SetText(L["Search"])
    tooltipSearchBox:SetScript("OnTextChanged", function(self)
        SearchBoxTemplate_OnTextChanged(self)
        if suppressTooltipSearchChanged then return end
        if tooltipSearchTimer then tooltipSearchTimer:Cancel() end
        local token = currentHover
        if not token then return end
        tooltipSearchTimer = C_Timer.NewTimer(0.3, function()
            tooltipSearchTimer = nil
            if currentHover ~= token or not interactiveTooltip:IsShown() then return end
            tooltipSearchQuery = (self:GetText():match("^%s*(.-)%s*$") or ""):lower()
            interactiveTooltip.scrollOffset = 0
            RenderInteractiveTooltip(token)
        end)
    end)
    tooltipSearchBox:SetScript("OnEscapePressed", function(self)
        if tooltipSearchTimer then tooltipSearchTimer:Cancel(); tooltipSearchTimer = nil end
        suppressTooltipSearchChanged = true
        self:SetText("")
        suppressTooltipSearchChanged = false
        tooltipSearchQuery = ""
        currentHover = nil
        CloseInteractiveTooltip()
    end)
    tooltipSearchBox:SetScript("OnEnterPressed", function(self)
        self:ClearFocus()
    end)
    -- Focus was holding the tooltip open (see HNH:OnLeave); when it goes and
    -- the cursor is no longer on the tooltip or its pin, close as a leave would.
    tooltipSearchBox:SetScript("OnEditFocusLost", function(self)
        SearchBoxTemplate_OnEditFocusLost(self)
        local token = currentHover
        if not token or token.kind ~= "interactive" or not interactiveTooltip:IsShown() then return end
        if interactiveTooltip:IsMouseOver() then return end
        if token.pin.IsMouseOver and token.pin:IsMouseOver() then return end
        currentHover = nil
        CloseInteractiveTooltip()
    end)
    frame:SetScript("OnMouseWheel", function(_, delta)
        SetInteractiveScrollOffset((frame.scrollOffset or 0) - delta)
    end)
    frame:SetScript("OnKeyDown", function(self, key)
        -- EnableKeyboard swallows every key; pass all but Escape through or movement and keybinds die.
        self:SetPropagateKeyboardInput(key ~= "ESCAPE")
        if key == "ESCAPE" then
            currentHover = nil
            CloseInteractiveTooltip()
        end
    end)
    frame:SetScript("OnLeave", function() HNH:OnLeave() end)
    interactiveTooltip = frame
    return frame
end

-- Coalesce item-load callbacks in the same frame: a large vendor can complete many loads at once, and repainting per item makes hover O(n^2).
local function QueueTooltipRefresh(token, render)
    if token.refreshQueued then return end
    token.refreshQueued = true
    C_Timer.After(0, function()
        token.refreshQueued = false
        if currentHover == token then render(token) end
    end)
end

-- Loads one item's data and queues a re-render only if the same hover is still active.
local function RequestItemLoad(itemID, token, render)
    Item:CreateFromItemID(itemID):ContinueOnItemLoad(function()
        if currentHover == token then QueueTooltipRefresh(token, render) end
    end)
end

-- Item counts read 0 until the housing catalog loads, and it does not load by itself. An
-- unfiltered search makes the game load it and send HOUSING_STORAGE_UPDATED. One attempt per session.
local function RequestHousingStorage()
    if storageFrame or not C_HousingCatalog or InCombatLockdown() then return end
    storageFrame = CreateFrame("Frame")
    storageFrame:SetScript("OnEvent", function()
        storageAnswered = true
        storageSearcher = nil
        if currentHover then QueueTooltipRefresh(currentHover, currentHover.render) end
    end)
    storageFrame:RegisterEvent("HOUSING_STORAGE_UPDATED")
    pcall(function()
        storageSearcher = C_HousingCatalog.CreateCatalogSearcher()
        storageSearcher:RunSearch()
    end)
end

local function RefreshVendorItems(token, render)
    token.render = render
    if not render(token) then return end
    for _, item in ipairs(token.vendor.items) do
        if not C_Item.GetItemInfo(item.id) and C_Item.DoesItemExistByID(item.id) then
            RequestItemLoad(item.id, token, render)
        end
        -- Reagent item-costs (item.items, in every payment option) need the
        -- same load request as the ware itself, or FormatCostOptions's degraded
        -- result never self-corrects.
        ForEachCostBundle(item, function(bundle)
            if bundle.items then
                for _, itemCost in ipairs(bundle.items) do
                    if not C_Item.GetItemIconByID(itemCost.id) and C_Item.DoesItemExistByID(itemCost.id) then
                        RequestItemLoad(itemCost.id, token, render)
                    end
                end
            end
        end)
    end
end

local function InstallMapHideHook()
    if mapHideHookInstalled or not WorldMapFrame or not WorldMapFrame.HookScript then return end
    mapHideHookInstalled = true
    WorldMapFrame:HookScript("OnHide", CloseAllVendorTooltips)
end

local function InstallPinHideHook(pin)
    if pin._hnhPinHideHooked or not pin.HookScript then return end
    pin._hnhPinHideHooked = true
    pin:HookScript("OnHide", function()
        if currentHover and currentHover.pin == pin then CloseAllVendorTooltips() end
    end)
end

function HNH:OnEnter(uiMapID, coord)
    local node = NodeAt(uiMapID, coord, UnitFactionGroup("player"))
    if not node then return end

    if type(node) == "table" and (node.kind == "zoneSummary" or node.kind == "continentSummary") then
        currentHover = nil
        CloseInteractiveTooltip()
        if plainTooltip then plainTooltip:Hide() end
        local summaryMapID = node.mapID or node.zoneMapID
        local summaryMap = C_Map.GetMapInfo(summaryMapID)
        local isContinent = node.kind == "continentSummary"
        local tooltip = GameTooltip
        tooltip:SetOwner(self, self:GetCenter() > UIParent:GetCenter() and "ANCHOR_LEFT" or "ANCHOR_RIGHT")
        tooltip:SetText(summaryMap and summaryMap.name or L["Unknown"])
        tooltip:AddLine(string.format(L["Vendors: %d"], node.vendorCount))
        tooltip:AddLine(isContinent and L["Click to view continent"] or L["Click to view zone"])
        tooltip:Show()
        return
    end

    local vendor = ns.Vendors[node]
    if not vendor or not HNH:IsProfessionVendorVisible(node) or not TimedVendorShown(vendor) then return end
    local pinLocation = vendor
    if vendor.locationByPosition then
        local locations = vendor.locationByPosition[uiMapID]
        pinLocation = locations and locations[coord]
    end
    local token = { pin = self, vendor = vendor, mapID = uiMapID, location = pinLocation }
    RequestHousingStorage()

    if #vendor.items > LONG_WARES_THRESHOLD then
        if plainTooltip then plainTooltip:Hide() end
        CloseInteractiveTooltip()
        local frame = EnsureInteractiveTooltip()
        InstallPinHideHook(self)
        InstallMapHideHook()
        token.kind = "interactive"
        currentHover = token
        tooltipSearchQuery = ""
        suppressTooltipSearchChanged = true
        tooltipSearchBox:SetText("")
        suppressTooltipSearchChanged = false
        frame.scrollOffset = 0
        tooltipSearchBox:Show()
        -- ANCHOR_LEFT/RIGHT would hang the tooltip off the pin's corner with
        -- only a corner touch, so the cursor leaves the pin into empty space
        -- and the crossing closes it. Own the pin for GameTooltip's lifecycle
        -- but butt the tooltip against the pin's edge so the cursor can cross.
        frame:SetOwner(self, "ANCHOR_NONE")
        frame:ClearAllPoints()
        local flip = self:GetCenter() > UIParent:GetCenter()
        frame:SetPoint(flip and "TOPRIGHT" or "TOPLEFT", self, flip and "TOPLEFT" or "TOPRIGHT", 0, 0)
        -- Re-anchored by room once the first render has given it a height.
        frame.anchorPin = self
        RefreshVendorItems(currentHover, RenderInteractiveTooltip)
    else
        CloseInteractiveTooltip()
        local plain = GetPlainTooltip()
        plain:SetOwner(self, self:GetCenter() > UIParent:GetCenter() and "ANCHOR_LEFT" or "ANCHOR_RIGHT")
        InstallPinHideHook(self)
        InstallMapHideHook()
        token.kind = "plain"
        currentHover = token
        RefreshVendorItems(token, function(hover) return RenderPlainTooltip(plain, hover) end)
    end
end

-- HandyNotes calls this as plugin.OnLeave(pin, uiMapID, coord), so it takes no
-- arguments of its own: leaving the pin hands off to the tooltip if the cursor
-- landed on it, and closes otherwise.
function HNH:OnLeave()
    local token = currentHover
    if not token then
        -- Summary badges use the shared GameTooltip and leave no hover token.
        GameTooltip:Hide()
        return
    end
    if token.kind == "plain" then
        CloseAllVendorTooltips()
        return
    end
    C_Timer.After(0, function()
        if currentHover ~= token then return end
        -- A search that narrows the list shrinks the tooltip, which can move
        -- the search box out from under a stationary cursor mid-typing. While
        -- the box has focus the tooltip stays; OnEditFocusLost re-checks.
        if tooltipSearchBox:HasFocus() then return end
        if interactiveTooltip:IsMouseOver() then return end
        if token.pin.IsMouseOver and token.pin:IsMouseOver() then return end
        currentHover = nil
        CloseInteractiveTooltip()
    end)
end

-- World-map pins only: HandyNotes never wires OnClick on minimap pins.
-- Fires on both mouse-down and mouse-up, hence the `down` filter.
function HNH:OnClick(button, down, uiMapID, coord)
    if button ~= "LeftButton" or down then return end
    local node = NodeAt(uiMapID, coord, UnitFactionGroup("player"))
    if not node then return end
    if type(node) == "table" and (node.kind == "zoneSummary" or node.kind == "continentSummary") then
        OpenSummaryMap(node)
        return
    end
    -- Some maps reject user waypoints.
    if C_Map.CanSetUserWaypointOnMap and not C_Map.CanSetUserWaypointOnMap(uiMapID) then
        return
    end
    local x, y = HandyNotes:getXY(coord)
    local mapPoint = UiMapPoint.CreateFromCoordinates(uiMapID, x, y)
    if not mapPoint then return end
    if C_Map.HasUserWaypoint and C_Map.HasUserWaypoint() then
        C_Map.ClearUserWaypoint()
    end
    C_Map.SetUserWaypoint(mapPoint)
    if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
        C_SuperTrack.SetSuperTrackedUserWaypoint(true)
    end
end

-------------------------------------------------------------------------------
-- Holiday and endeavor vendors
--
-- These vendors are only there while their holiday or neighborhood endeavor
-- is running, so their pins follow the calendar and the endeavor payload.
-- Anything that can't be confirmed as running stays hidden.
-------------------------------------------------------------------------------

local HOLIDAY_RECHECK_SECONDS = 14400 -- backstop only; calendar updates do the real work
local DIRECT_NPC_FIELDS = { "vendorNPCID", "vendorNpcID", "vendorID", "npcID" }

-- Holiday and endeavor rows ship in their own tables so an older copy of this
-- plugin never shows them. Fold them in once; never replace an existing row.
local function MergeTimedVendors()
    local timedVendors, timedNodes = ns.TimedVendors, ns.TimedNodes
    if type(timedVendors) ~= "table" or type(timedNodes) ~= "table" then return end
    for npcID, vendor in next, timedVendors do
        if ns.Vendors[npcID] == nil then
            ns.Vendors[npcID] = vendor
        end
    end
    for mapID, mapNodes in next, timedNodes do
        local nodes = ns.Nodes[mapID]
        if not nodes then
            nodes = {}
            ns.Nodes[mapID] = nodes
        end
        for coord, npcID in next, mapNodes do
            -- Only for a row merged above: a timed node must never add a pin to an ordinary vendor.
            if nodes[coord] == nil and ns.Vendors[npcID] == timedVendors[npcID] then
                nodes[coord] = npcID
            end
        end
    end
end

local function BuildTimedVendorLookups()
    local themes = type(ns.EndeavorThemes) == "table" and ns.EndeavorThemes or {}
    endeavorThemes = {
        ids = themes.ids or {},
        titles = themes.titles or {},
        keywords = themes.keywords or {},
        aliases = themes.aliases or {},
    }
    local seenThemes = {}
    for _, vendor in next, ns.Vendors do
        if vendor.kind == "event" and vendor.holidayIDs then
            for _, holidayID in ipairs(vendor.holidayIDs) do
                -- Calendar event IDs can arrive as numbers or strings.
                holidayEventByID[tostring(holidayID)] = vendor.event
            end
        elseif vendor.kind == "endeavor" and vendor.theme then
            if not seenThemes[vendor.theme] then
                seenThemes[vendor.theme] = true
                endeavorThemeNames[#endeavorThemeNames + 1] = vendor.theme
            end
            endeavorVendorNames[#endeavorVendorNames + 1] = { vendor.name:lower(), vendor.theme }
        end
    end
    -- Sorted so a text that names two themes resolves the same way every session.
    table.sort(endeavorThemeNames)
    table.sort(endeavorVendorNames, function(a, b) return a[1] < b[1] end)
end

local function HolidayTrackingOn()
    return db.profile.show_holiday_vendors and next(holidayEventByID) ~= nil
end

local function EndeavorTrackingOn()
    return db.profile.show_endeavor_vendors and #endeavorThemeNames > 0
end

-- Returns true only when what is shown changed; never redraws itself.
local function RecomputeTimedVisibility()
    local holidayPart
    if not db.profile.show_holiday_vendors then
        holidayPart = "off"
    elseif activeHolidays == nil then
        holidayPart = "unknown"
    else
        local names = {}
        for name in next, activeHolidays do
            names[#names + 1] = name
        end
        table.sort(names)
        holidayPart = table.concat(names, ",")
    end
    local endeavorPart
    if not db.profile.show_endeavor_vendors then
        endeavorPart = "off"
    elseif not activeThemeKnown then
        endeavorPart = "unknown"
    else
        endeavorPart = activeTheme or "none"
    end
    local nextKey = holidayPart .. "|" .. endeavorPart
    if nextKey == timedVisibilityKey then return false end
    timedVisibilityKey = nextKey
    return true
end

-- A redraw from addon code in combat taints the map's pin acquisition (see OpenSummaryMap), so wait for combat to end.
local function RedrawTimedVendors()
    if InCombatLockdown() then
        pendingTimedRedraw = true
        return
    end
    pendingTimedRedraw = false
    HNH:SendMessage("HandyNotes_NotifyUpdate", PLUGIN_NAME)
    RenderSummaryPins()
end

local function UpdateTimedVisibility()
    if RecomputeTimedVisibility() then RedrawTimedVendors() end
end

-- CalendarFrame is nil until the calendar addon loads on demand.
local function IsBlizzardCalendarShown()
    return CalendarFrame ~= nil and CalendarFrame:IsShown()
end

-- Points the viewed month at today, as the calendar window does when it opens. Never
-- while the window is open: the player may be paging it. True only if it moved the view.
local function ViewTodaysMonth(today)
    if C_Calendar and C_Calendar.SetAbsMonth and not IsBlizzardCalendarShown() then
        C_Calendar.SetAbsMonth(today.month, today.year)
        return true
    end
    return false
end

-- Returns the set of running holidays, or nil plus a reason when today can't be read.
local function ScanTodaysHolidays()
    if not C_Calendar or not C_Calendar.GetNumDayEvents or not C_Calendar.GetDayEvent then
        return nil
    end
    if not HolidayTrackingOn() then return nil end

    local today = C_DateAndTime and C_DateAndTime.GetCurrentCalendarTime and C_DateAndTime.GetCurrentCalendarTime()
    if not today then return nil end

    -- Day events are read from whichever month the calendar is viewing, which before
    -- the window is first opened is a fixed old month, not today. Move the view to
    -- today when it's safe, and otherwise keep the last answer rather than read another month.
    local movedView = false
    if C_Calendar.GetMonthInfo then
        local monthInfo = C_Calendar.GetMonthInfo()
        if monthInfo and (monthInfo.month ~= today.month or monthInfo.year ~= today.year) then
            movedView = ViewTodaysMonth(today)
            monthInfo = C_Calendar.GetMonthInfo()
        end
        if monthInfo and (monthInfo.month ~= today.month or monthInfo.year ~= today.year) then
            return nil, "viewed_month_mismatch"
        end
    end

    local numEvents = C_Calendar.GetNumDayEvents(0, today.monthDay)
    if not numEvents then return nil end
    -- Right after a move the month's events may not have loaded; an empty read then
    -- proves nothing, so wait for the next calendar update to confirm.
    if movedView and numEvents == 0 then return nil, "moved_unconfirmed" end

    local found = {}
    for index = 1, numEvents do
        local event = C_Calendar.GetDayEvent(0, today.monthDay, index)
        if event then
            -- In combat the event ID can be a protected value that can't be used as a
            -- key. Keep the last answer and read again once combat ends.
            if issecretvalue and issecretvalue(event.eventID) then
                return nil, "combat_secret"
            end
            local holidayName = holidayEventByID[tostring(event.eventID)]
            if holidayName then
                -- These two fields can be protected strings that throw when compared, so
                -- read them only for our own holidays, guarded. If the guard trips, the ID
                -- match alone counts as running. On the last day the event is ending, which reads as ended.
                local ok, isRunning = pcall(function()
                    return event.calendarType == "HOLIDAY" and event.sequenceType ~= "END"
                end)
                if not ok or isRunning then
                    found[holidayName] = true
                end
            end
        end
    end
    return found
end

local function RefreshHolidays()
    local result, unavailableReason = ScanTodaysHolidays()
    if result == nil then
        if unavailableReason == "combat_secret" then
            pendingCombatRescan = true
        end
        return
    end
    activeHolidays = result
    UpdateTimedVisibility()
end

local function StartHolidayTracking()
    if not HolidayTrackingOn() then return end
    -- Opening the calendar is a server request, and loading screens repeat, so once per session.
    -- The calendar window makes the same request when it opens, so an open window already has it.
    if not hasOpenedCalendarThisSession and C_Calendar and C_Calendar.OpenCalendar then
        hasOpenedCalendarThisSession = true
        if not IsBlizzardCalendarShown() then
            local today = C_DateAndTime and C_DateAndTime.GetCurrentCalendarTime and C_DateAndTime.GetCurrentCalendarTime()
            if today then ViewTodaysMonth(today) end
            C_Calendar.OpenCalendar()
        end
    end
    -- The calendar can take a moment to answer.
    C_Timer.After(2, function()
        RefreshHolidays()
        if not holidayTicker then
            holidayTicker = C_Timer.NewTicker(HOLIDAY_RECHECK_SECONDS, RefreshHolidays)
        end
    end)
end

local function ThemeFromNpcFields(source)
    for _, fieldName in ipairs(DIRECT_NPC_FIELDS) do
        local npcID = tonumber(source[fieldName])
        if npcID then
            local vendor = ns.Vendors[endeavorThemes.aliases[npcID] or npcID]
            if vendor and vendor.kind == "endeavor" then return vendor.theme end
        end
    end
end

local function ThemeFromText(text)
    if type(text) ~= "string" or text == "" then return nil end
    local lowered = text:lower()
    local compact = lowered:gsub("[^%a%d]", "")
    for _, theme in ipairs(endeavorThemeNames) do
        local loweredTheme = theme:lower()
        if lowered:find(loweredTheme, 1, true) then return theme end
        local compactTheme = loweredTheme:gsub("[^%a%d]", "")
        if compactTheme ~= "" and compact:find(compactTheme, 1, true) then return theme end
    end
    -- A keyword with a space matches the plain text; a one-word keyword matches with punctuation
    -- removed from both sides, so "sin'dorei" still finds "Sin'dorei" or "Sindorei".
    for _, entry in ipairs(endeavorThemes.keywords) do
        local token = entry.keyword
        local haystack = lowered
        if not token:find(" ", 1, true) then
            token = token:gsub("[^%a%d]", "")
            haystack = compact
        end
        if token ~= "" and haystack:find(token, 1, true) then return entry.theme end
    end
    for _, entry in ipairs(endeavorVendorNames) do
        if lowered:find(entry[1], 1, true) then return entry[2] end
    end
end

-- Returns theme, known. known is nil while the payload hasn't loaded (keep the last
-- answer), true with a nil theme when the neighborhood has no endeavor, false when unrecognized.
local function ResolveEndeavorTheme(info)
    if type(info) ~= "table" then return nil, false end
    if info.isLoaded ~= true then return nil, nil end

    -- The initiative ID is the same in every language, so it is tried first.
    local initiativeID = tonumber(info.initiativeID)
    local theme = initiativeID and endeavorThemes.ids[initiativeID]
        or type(info.title) == "string" and endeavorThemes.titles[info.title]
        or ThemeFromNpcFields(info)
        or type(info.vendor) == "table" and ThemeFromNpcFields(info.vendor)
        or ThemeFromText(info.description)
        or ThemeFromText(info.title)
    if theme then return theme, true end

    -- A neighborhood with no endeavor running answers with this empty loaded payload.
    if (initiativeID or 0) == 0 and (info.title == nil or info.title == "")
            and (tonumber(info.progressRequired) or 0) == 0 then
        return nil, true
    end
    return nil, false
end

local function RequestEndeavor()
    local api = C_NeighborhoodInitiative
    if not api or not api.RequestNeighborhoodInitiativeInfo or requestingInitiative then return end
    requestingInitiative = true
    pcall(api.RequestNeighborhoodInitiativeInfo)
    requestingInitiative = false
end

-- Reads the endeavor payload into state without redrawing.
local function ReadEndeavor()
    local api = C_NeighborhoodInitiative
    if not api or not api.GetNeighborhoodInitiativeInfo then return end
    local ok, info = pcall(api.GetNeighborhoodInitiativeInfo)
    if not ok or not info then return end
    -- The update event fires for every contribution; a payload with nothing new changes nothing.
    if type(info) == "table" and info.isLoaded == true and hasLastPayload and info.initiativeID == lastPayloadID
            and info.title == lastPayloadTitle and info.description == lastPayloadDesc
            and info.progressRequired == lastPayloadRequired then
        return
    end
    local theme, known = ResolveEndeavorTheme(info)
    if known == nil then return end
    activeTheme, activeThemeKnown = theme, known
    hasLastPayload = true
    lastPayloadID, lastPayloadTitle, lastPayloadDesc = info.initiativeID, info.title, info.description
    lastPayloadRequired = info.progressRequired
    activeEndeavorTitle = ClientName(info.title)
end

local function RefreshEndeavor()
    ReadEndeavor()
    UpdateTimedVisibility()
end

local function RequestAndRefreshEndeavor()
    if not EndeavorTrackingOn() then return end
    RequestEndeavor()
    RefreshEndeavor()
end

local function OnTimedVendorEvent(_, event, achievementID)
    if event == "ACHIEVEMENT_EARNED" then
        if type(achievementID) ~= "number" or signAchievementIDs[achievementID] then
            if RefreshSignVendorVerdicts() then RedrawTimedVendors() end
        end
    elseif event == "RECEIVED_ACHIEVEMENT_LIST" then
        -- Account achievement data can arrive after the first read.
        if RefreshSignVendorVerdicts() then RedrawTimedVendors() end
    elseif event == "NEIGHBORHOOD_INITIATIVE_UPDATED" then
        -- This event is the answer to a request. Requesting again here would loop, so only read.
        if EndeavorTrackingOn() then RefreshEndeavor() end
    elseif event == "CALENDAR_UPDATE_EVENT_LIST" then
        RefreshHolidays()
    elseif event == "PLAYER_ENTERING_WORLD" then
        StartHolidayTracking()
        RequestAndRefreshEndeavor()
        -- The endeavor payload can arrive a little after the loading screen.
        if EndeavorTrackingOn() then
            C_Timer.After(0.5, RequestAndRefreshEndeavor)
            C_Timer.After(2, RequestAndRefreshEndeavor)
        end
    elseif event == "PLAYER_REGEN_ENABLED" then
        if pendingCombatRescan then
            pendingCombatRescan = false
            RefreshHolidays()
        end
        -- After the rescan, which clears this flag when it redraws itself.
        if pendingTimedRedraw then RedrawTimedVendors() end
    end
end

local function StartTimedVendorTracking(eventFrame)
    -- The handler goes in before any event is registered.
    eventFrame:SetScript("OnEvent", OnTimedVendorEvent)
    eventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
    eventFrame:RegisterEvent("CALENDAR_UPDATE_EVENT_LIST")
    eventFrame:RegisterEvent("NEIGHBORHOOD_INITIATIVE_UPDATED")
    eventFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
    eventFrame:RegisterEvent("ACHIEVEMENT_EARNED")
    eventFrame:RegisterEvent("RECEIVED_ACHIEVEMENT_LIST")
    BuildTimedVendorLookups()
    if EndeavorTrackingOn() then
        RequestEndeavor()
        ReadEndeavor()
    end
    -- No redraw here: the login notify that follows draws the first state.
    RecomputeTimedVisibility()
end

-------------------------------------------------------------------------------
-- Options (HandyNotes renders this inside its own config panel)
-------------------------------------------------------------------------------

local options = {
    type = "group",
    name = "HandyNotes: Homestead",
    desc = L["Housing decor vendor pins"],
    get = function(info) return db.profile[info.arg] end,
    set = function(info, value)
        db.profile[info.arg] = value
        if value == true and info.arg == "show_holiday_vendors" then
            StartHolidayTracking()
        elseif value == true and info.arg == "show_endeavor_vendors" and EndeavorTrackingOn() then
            RequestEndeavor()
            ReadEndeavor()
        end
        if info.arg == "show_holiday_vendors" or info.arg == "show_endeavor_vendors" then
            -- Waits for combat to end like any other change to which timed vendors show.
            RecomputeTimedVisibility()
            RedrawTimedVendors()
            return
        end
        HNH:SendMessage("HandyNotes_NotifyUpdate", PLUGIN_NAME)
    end,
    args = {
        desc = {
            name = L["Housing decor vendor pins powered by Homestead's vendor data."],
            type = "description",
            order = 0,
        },
        icon_scale = {
            type = "range",
            name = L["Icon Scale"],
            desc = L["Sets the size of the vendor pins. 1 is normal size."],
            min = 0.25, max = 2, step = 0.01,
            arg = "icon_scale",
            order = 1,
        },
        icon_alpha = {
            type = "range",
            name = L["Opacity"],
            desc = L["How solid the vendor pins look. Lower values make them more see-through."],
            min = 0.1, max = 1, step = 0.01,
            arg = "icon_alpha",
            order = 2,
        },
        show_holiday_vendors = {
            type = "toggle",
            name = L["Holiday Vendors"],
            desc = L["Show holiday vendor pins only while their holiday is running."],
            arg = "show_holiday_vendors",
            order = 3,
        },
        show_endeavor_vendors = {
            type = "toggle",
            name = L["Endeavor Vendors"],
            desc = L["Show Endeavor vendor pins only while their Endeavor is running in your neighborhood."],
            arg = "show_endeavor_vendors",
            order = 4,
        },
    },
}

-------------------------------------------------------------------------------
-- Vendor pin layering
--
-- HandyNotes' pin template uses PIN_FRAME_LEVEL_AREA_POI, a one-level band shared
-- with Blizzard's area POIs, so which pin draws on top there is arbitrary. Vendor
-- pins are re-typed to PIN_FRAME_LEVEL_QUEST_PING, the lowest band above event area
-- POIs: over POIs, map links, vignettes and world quests; under tracked quests,
-- group members, waypoints and the corpse marker.
-- A vendor pin on a map link blocks the link's right-click travel; that cost is
-- accepted, so don't lower it, and don't raise it either (the only other Quest Ping
-- pin, the ping halo, takes no mouse input).
-- The template is shared by every plugin, so only this addon's own pins are re-typed
-- after HandyNotes places them.
-------------------------------------------------------------------------------

local VENDOR_PIN_FRAME_LEVEL_TYPE = "PIN_FRAME_LEVEL_QUEST_PING"

-- The frame level survives pool reuse, so this only needs to run after RefreshPlugin, not per frame.
local function RaiseVendorPins()
    if not WorldMapFrame or not WorldMapFrame.EnumeratePinsByTemplate then return end
    for pin in WorldMapFrame:EnumeratePinsByTemplate("HandyNotesWorldMapPinTemplate") do
        if pin.pluginName == PLUGIN_NAME and pin.UseFrameLevelType then
            -- UseFrameLevelType only records the band; ApplyFrameLevel is what moves the pin.
            pin:UseFrameLevelType(VENDOR_PIN_FRAME_LEVEL_TYPE)
            pin:ApplyFrameLevel()
            pin._hnhRaised = true
        elseif pin._hnhRaised then
            -- Pooled pins are shared across plugins and OnLoad sets the band only once, so undo our raise.
            pin:UseFrameLevelType("PIN_FRAME_LEVEL_AREA_POI")
            pin:ApplyFrameLevel()
            pin._hnhRaised = nil
        end
    end
end

-------------------------------------------------------------------------------
-- Pin size
--
-- 1px larger than HandyNotes' own default, so a vendor pin reads a little
-- more clearly against the surrounding map icons.
-------------------------------------------------------------------------------

local VENDOR_PIN_SIZE_BONUS = 1 -- extra pixels added to HandyNotes' own pin size

-- OnAcquired resets the size on every acquire, so this is safe only on HNH's own refresh.
local function GrowVendorPinSize()
    if not WorldMapFrame or not WorldMapFrame.EnumeratePinsByTemplate then return end
    for pin in WorldMapFrame:EnumeratePinsByTemplate("HandyNotesWorldMapPinTemplate") do
        if pin.pluginName == PLUGIN_NAME and pin.GetSize and pin.SetSize then
            local width, height = pin:GetSize()
            pin:SetSize(width + VENDOR_PIN_SIZE_BONUS, height + VENDOR_PIN_SIZE_BONUS)
        end
    end
end

-------------------------------------------------------------------------------
-- POI-proximity nudge
--
-- Shifts a vendor pin 2px off a nearby area POI or world event so the marker stays visible.
-- Other POI kinds (flight points, dungeon/delve entrances) each need their own availability/CVar check; left out on purpose.
-- POI positions come from C_AreaPoiInfo, not Blizzard's pins: provider order is undefined.
-- Runs on world and continent maps too, so summary pins get the dodge.
-------------------------------------------------------------------------------

-- Container pixels, not screen pixels: the on-screen distance grows with zoom.
local POI_NUDGE_THRESHOLD_PIXELS = 18
local POI_NUDGE_DISTANCE_PIXELS = 2

-- n == n rejects NaN, which would otherwise win the closest-POI check and pass the threshold.
local function IsFiniteNumber(n)
    return type(n) == "number" and n == n
end

local function InsertPoiCandidate(target, x, y)
    if IsFiniteNumber(x) and IsFiniteNumber(y) then
        target[#target + 1] = { x = x, y = y }
    end
end

local function GetPoiPositionsForMap(mapID)
    local positions = {}
    if not C_AreaPoiInfo then return positions end

    -- Area POIs and world events use separate list APIs; pcall so a missing one yields no candidates.
    local okPoi, poiIDs = pcall(C_AreaPoiInfo.GetAreaPOIForMap, mapID)
    if okPoi and poiIDs then
        for _, poiID in ipairs(poiIDs) do
            local info = C_AreaPoiInfo.GetAreaPOIInfo(mapID, poiID)
            if info and info.position then
                InsertPoiCandidate(positions, info.position.x, info.position.y)
            end
        end
    end

    local okEvent, eventIDs = pcall(C_AreaPoiInfo.GetEventsForMap, mapID)
    if okEvent and eventIDs then
        for _, eventID in ipairs(eventIDs) do
            local info = C_AreaPoiInfo.GetAreaPOIInfo(mapID, eventID)
            if info and info.position then
                InsertPoiCandidate(positions, info.position.x, info.position.y)
            end
        end
    end

    return positions
end

-- Returns the position moved 2px directly away from the closest POI within
-- the collision threshold, plus whether it actually moved. Unclamped and
-- doesn't touch the pin -- ApplyPinPlacementAdjustments below clamps once,
-- after the pin-separation pass has also had a chance to move the pin.
local function NudgeAwayFromClosestPoi(x, y, poiPositions, width, height)
    local closestPoi, closestDist
    for _, poi in ipairs(poiPositions) do
        local dx = (x - poi.x) * width
        local dy = (y - poi.y) * height
        local dist = math.sqrt(dx * dx + dy * dy)
        if not closestDist or dist < closestDist then
            closestDist = dist
            closestPoi = poi
        end
    end

    if not closestPoi or closestDist > POI_NUDGE_THRESHOLD_PIXELS then
        return x, y, false
    end

    local dirX, dirY
    if closestDist == 0 then
        dirX, dirY = 1, 0 -- coincident with the POI -- push right
    else
        dirX = ((x - closestPoi.x) * width) / closestDist
        dirY = ((y - closestPoi.y) * height) / closestDist
    end

    return x + (dirX * POI_NUDGE_DISTANCE_PIXELS) / width,
           y + (dirY * POI_NUDGE_DISTANCE_PIXELS) / height,
           true
end

-------------------------------------------------------------------------------
-- Pin self-avoidance
--
-- Pushes HNH's own vendor pins apart when two land within a few pixels of each other.
-------------------------------------------------------------------------------

local PIN_SEPARATION_MIN_PIXELS = 4 -- container pixels -- see the note above POI_NUDGE_THRESHOLD_PIXELS
local PIN_SEPARATION_MAX_PASSES = 3

-- Moves each pin of a too-close pair half the deficit. Multiple passes: fixing one pair
-- can push a pin into a third pin's range.
local function SeparateOwnPins(xs, ys, moved, count, width, height)
    for _ = 1, PIN_SEPARATION_MAX_PASSES do
        local movedAny = false
        for i = 1, count - 1 do
            for j = i + 1, count do
                local dx = (xs[i] - xs[j]) * width
                local dy = (ys[i] - ys[j]) * height
                local dist = math.sqrt(dx * dx + dy * dy)
                if dist < PIN_SEPARATION_MIN_PIXELS then
                    local dirIX, dirIY, dirJX, dirJY
                    -- Not reachable from our data, but keep it: dividing by a zero dist turns both positions into NaN, which the clamp does not catch.
                    if dist == 0 then
                        dirIX, dirIY = 1, 0
                        dirJX, dirJY = -1, 0
                    else
                        dirIX, dirIY = dx / dist, dy / dist
                        dirJX, dirJY = -dirIX, -dirIY
                    end
                    local halfDeficit = (PIN_SEPARATION_MIN_PIXELS - dist) / 2
                    xs[i] = xs[i] + (dirIX * halfDeficit) / width
                    ys[i] = ys[i] + (dirIY * halfDeficit) / height
                    xs[j] = xs[j] + (dirJX * halfDeficit) / width
                    ys[j] = ys[j] + (dirJY * halfDeficit) / height
                    moved[i] = true
                    moved[j] = true
                    movedAny = true
                end
            end
        end
        if not movedAny then break end
    end
end

-- Parallel scratch arrays, reused so a refresh allocates nothing per pin.
local pinScratchPins = {}
local pinScratchX = {}
local pinScratchY = {}
local pinScratchInset = {}
local pinScratchMoved = {}
local pinScratchCount = 0

-- Pins are re-acquired at their data coordinate on each HNH refresh, so this never drifts;
-- run it on any other plugin's refresh and pins move further every time.
-- Separation can move a pin back into POI range; accepted.
local function ApplyPinPlacementAdjustments()
    if not WorldMapFrame or not WorldMapFrame.GetMapID or not WorldMapFrame.GetCanvasContainer
            or not WorldMapFrame.EnumeratePinsByTemplate then
        return
    end

    local mapID = WorldMapFrame:GetMapID()
    if not mapID then return end

    local container = WorldMapFrame:GetCanvasContainer()
    if not container then return end

    local width, height = container:GetWidth(), container:GetHeight()
    if not width or not height or width <= 0 or height <= 0 then return end

    pinScratchCount = 0
    for pin in WorldMapFrame:EnumeratePinsByTemplate("HandyNotesWorldMapPinTemplate") do
        if pin.pluginName == PLUGIN_NAME and pin.GetPosition and pin.SetPosition then
            local x, y, insetIndex = pin:GetPosition()
            if IsFiniteNumber(x) and IsFiniteNumber(y) then
                local index = pinScratchCount + 1
                pinScratchCount = index
                pinScratchPins[index] = pin
                pinScratchX[index] = x
                pinScratchY[index] = y
                pinScratchInset[index] = insetIndex
                pinScratchMoved[index] = false
            end
        end
    end

    if pinScratchCount == 0 then return end -- before the POI query: most maps have none of our pins

    local poiPositions = GetPoiPositionsForMap(mapID)
    if #poiPositions > 0 then
        for index = 1, pinScratchCount do
            local x, y, moved = NudgeAwayFromClosestPoi(pinScratchX[index], pinScratchY[index], poiPositions, width, height)
            pinScratchX[index] = x
            pinScratchY[index] = y
            pinScratchMoved[index] = moved
        end
    end

    SeparateOwnPins(pinScratchX, pinScratchY, pinScratchMoved, pinScratchCount, width, height)

    for index = 1, pinScratchCount do
        if pinScratchMoved[index] then
            local x = math.min(math.max(pinScratchX[index], 0.01), 0.99)
            local y = math.min(math.max(pinScratchY[index], 0.01), 0.99)
            pinScratchPins[index]:SetPosition(x, y, pinScratchInset[index])
        end
    end
end

local vendorPinLayeringInstalled = false

local function InstallVendorPinLayering()
    if vendorPinLayeringInstalled or not HandyNotes.WorldMapDataProvider or not hooksecurefunc then return end
    vendorPinLayeringInstalled = true
    -- Hook every plugin's refresh: any plugin can pull a pin we raised out of the shared pool.
    hooksecurefunc(HandyNotes.WorldMapDataProvider, "RefreshPlugin", function(_, pluginName)
        RaiseVendorPins()
        -- Own refresh only: our pins are re-acquired just then, so running these on another
        -- plugin's refresh would move and grow already-adjusted pins again.
        if pluginName == PLUGIN_NAME then
            ApplyPinPlacementAdjustments()
            GrowVendorPinSize()
        end
    end)
end

-------------------------------------------------------------------------------
-- Registration
-------------------------------------------------------------------------------

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:SetScript("OnEvent", function(self)
    self:UnregisterEvent("PLAYER_LOGIN")

    -- Full no-op when Homestead (or its dev build) is enabled. At PLAYER_LOGIN
    -- every enabled addon has finished loading, so the check is reliable.
    -- Second return is the fully-loaded flag (first is loaded-or-loading).
    local _, homesteadLoaded = C_AddOns.IsAddOnLoaded("Homestead")
    local _, devBuildLoaded = C_AddOns.IsAddOnLoaded("Homestead_DevBuild")
    if homesteadLoaded or devBuildLoaded then return end

    MergeTimedVendors()
    db = LibStub("AceDB-3.0"):New("HandyNotesHomesteadDB", defaults, true)
    HBD = LibStub("HereBeDragons-2.0")
    iconpath = ResolveIcon()
    summaryIconpath = iconpath
    LibStub("AceEvent-3.0"):Embed(HNH)

    RegisterSummaryMapProvider()
    InstallVendorPinLayering()

    HandyNotes:RegisterPluginDB(PLUGIN_NAME, HNH, options)
    StartTimedVendorTracking(self)

    -- HandyNotes' own OnEnable pin sweep ran before this registration;
    -- without this notify, minimap pins would not appear until a zone change.
    HNH:SendMessage("HandyNotes_NotifyUpdate", PLUGIN_NAME)
end)
