-- luacheck: push ignore 111 112 113

-- Owned wares have green names in vendor pin tooltips. Loads the real embedded
-- libraries, so the saved list only exists if the plugin declares it in its defaults.
-- Usage: lua5.1 tests/ownership.lua [test name, e.g. T5]

local function check(condition, message)
    if not condition then
        error(message, 2)
    end
end

local GREEN, WHITE = "0,1,0", "1,1,1"
local VENDOR_PIN = { map = 1, coord = 1234 }
local DECOR, ROOM = 1, 2

local function colour(r, g, b)
    return tostring(r) .. "," .. tostring(g) .. "," .. tostring(b)
end

-- A frame or tooltip that accepts any method, keeps its scripts and records its lines.
local function makeFrame(ctx, kind)
    local frame = { kind = kind, scripts = {}, events = {}, lines = {}, shown = false }
    local methods = {}
    function methods:RegisterEvent(event) self.events[event] = true end
    function methods:UnregisterEvent(event) self.events[event] = nil end
    function methods:SetScript(name, callback) self.scripts[name] = callback end
    function methods:HookScript() end
    function methods:SetText(text) self.text = text; self.lines = { { left = text } } end
    function methods:GetText() return self.text end
    function methods:ClearLines() self.lines = {} end
    function methods:AddLine(text, r, g, b)
        self.lines[#self.lines + 1] = { left = text, leftColour = colour(r, g, b) }
    end
    function methods:AddDoubleLine(left, right, r, g, b, r2, g2, b2)
        self.lines[#self.lines + 1] = { left = left, right = right,
            leftColour = colour(r, g, b), rightColour = colour(r2, g2, b2) }
    end
    function methods:Show()
        self.shown = true
        if self.kind == "GameTooltip" then ctx.shows = ctx.shows + 1 end
    end
    function methods:Hide() self.shown = false end
    function methods:IsShown() return self.shown end
    function methods:IsMouseOver() return false end
    function methods:HasFocus() return false end
    function methods:GetWidth() return 300 end
    function methods:GetHeight() return 200 end
    function methods:GetEffectiveScale() return 1 end
    setmetatable(frame, { __index = function(_, key)
        if methods[key] then return methods[key] end
        -- Method names are capitalised; an unset field must stay nil.
        if type(key) == "string" and key:match("^%u") and key ~= "Instructions" then
            return function() end
        end
    end })
    return frame
end

-- opts: vendor items, saved (saved variables table), loaded (addon name), decorIDs, roomIDs
local function load(opts)
    opts = opts or {}
    local ctx = {
        shows = 0, timers = {}, frames = {}, named = {}, reads = {}, searchers = 0, searches = 0,
        searchArgs = 0, registrations = 0, combat = false, owned = {}, totalOwned = 0,
    }

    _G.CreateFrame = function(kind, name, _, template)
        local frame = makeFrame(ctx, kind)
        if template == "SearchBoxTemplate" then
            frame.Instructions = makeFrame(ctx, "FontString")
            ctx.searchBox = frame
        end
        ctx.frames[#ctx.frames + 1] = frame
        if name then ctx.named[name] = frame end
        return frame
    end
    _G.GetRealmName = function() return "Realm" end
    _G.UnitName = function() return "Tester" end
    _G.UnitClass = function() return "Mage", "MAGE" end
    _G.UnitRace = function() return "Human", "Human" end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GetLocale = function() return "enUS" end
    _G.GetCurrentRegion = function() return 1 end
    _G.GetCurrentRegionName = function() return "US" end
    _G.securecallfunction = function(func, ...) return func(...) end

    _G.LibStub = nil
    assert(loadfile("Libs/LibStub/LibStub.lua"))()
    assert(loadfile("Libs/CallbackHandler-1.0/CallbackHandler-1.0.lua"))()
    assert(loadfile("Libs/AceDB-3.0/AceDB-3.0.lua"))()
    assert(loadfile("Libs/AceEvent-3.0/AceEvent-3.0.lua"))()
    _G.LibStub:NewLibrary("HereBeDragons-2.0", 1)
    ctx.frames = {} -- the libraries' own frames are not the plugin's

    _G.HandyNotesHomesteadDB = opts.saved
    _G.GameTooltip = makeFrame(ctx, "GameTooltip")
    _G.UIParent = { GetCenter = function() return 0 end, GetEffectiveScale = function() return 1 end }
    _G.WorldMapFrame = nil
    _G.C_AddOns = { IsAddOnLoaded = function(name)
        local loaded = name == opts.loaded
        return loaded, loaded
    end }
    _G.C_Texture = { GetAtlasInfo = function() return { file = 1 } end }
    _G.C_CurrencyInfo = {
        GetCoinTextureString = function(price) return tostring(price) .. "g" end,
        GetCurrencyInfo = function() return { name = "Token", iconFileID = 7 } end,
    }
    _G.C_Item = {
        GetItemInfo = function(id) return "Item " .. id end,
        DoesItemExistByID = function() return true end,
        GetItemIconByID = function() return nil end,
        GetItemNameByID = function() return nil end,
    }
    _G.Item = { CreateFromItemID = function() return { ContinueOnItemLoad = function() end } end }
    -- Map 13 is the continent above the vendor's zone, map 1.
    _G.C_Map = {
        GetMapInfo = function(mapID)
            if mapID == 13 then return { mapID = 13, mapType = 2, name = "Continent" } end
            return { mapID = mapID, mapType = 3, parentMapID = 13, name = "Zone" }
        end,
        GetMapRectOnMap = function() return 0.2, 0.4, 0.2, 0.4 end,
    }
    _G.Enum = {
        UIMapType = { World = 1, Continent = 2 },
        HousingCatalogEntryType = { Decor = DECOR, Room = ROOM },
    }
    _G.InCombatLockdown = function() return ctx.combat end
    _G.HandyNotes = {
        getXY = function(_, coord) return math.floor(coord / 10000) / 10000, (coord % 10000) / 10000 end,
        RegisterPluginDB = function(_, _, handler) ctx.handler = handler end,
    }
    _G.C_Timer = {
        After = function(_, callback) ctx.timers[#ctx.timers + 1] = callback end,
        NewTimer = function(_, callback)
            ctx.timers[#ctx.timers + 1] = callback
            return { Cancel = function() end }
        end,
        NewTicker = function() return { Cancel = function() end } end,
    }
    _G.ScrollBoxConstants = { NoScrollInterpolation = true }
    _G.BaseScrollBoxEvents = { OnScroll = "OnScroll" }
    _G.SearchBoxTemplate_OnTextChanged = function() end
    _G.SearchBoxTemplate_OnEditFocusLost = function() end

    -- ctx.owned[entryType][recordID] = { stored, redeemable, placed }
    ctx.owned = { [DECOR] = {}, [ROOM] = {} }
    -- Weak, so a searcher the plugin drops can be collected.
    ctx.liveSearchers = setmetatable({}, { __mode = "v" })
    ctx.catalog = {
        CreateCatalogSearcher = function()
            ctx.searchers = ctx.searchers + 1
            if ctx.searchError then error("search failed") end
            if ctx.searchNil then return nil end
            local searcher = { RunSearch = function(_, ...)
                ctx.searches = ctx.searches + 1
                ctx.searchArgs = ctx.searchArgs + select("#", ...)
                -- The game can answer inside the call; only an already registered frame hears it.
                local frame = ctx.answerInSearch and ctx.housingFrame()
                if frame then frame.scripts.OnEvent(frame, "HOUSING_STORAGE_UPDATED") end
            end }
            ctx.liveSearchers[1] = searcher
            return searcher
        end,
        GetCatalogEntryInfoByRecordID = function(entryType, recordID)
            ctx.reads[#ctx.reads + 1] = { entryType, recordID }
            if ctx.readError then error("read failed") end
            if ctx.readNil then return nil end
            if ctx.readPartial then return { totalNumStored = 1 } end
            local counts = ctx.owned[entryType] and ctx.owned[entryType][recordID] or {}
            return { totalNumStored = counts[1] or 0, remainingRedeemable = counts[2] or 0,
                totalNumPlaced = counts[3] or 0 }
        end,
        GetDecorTotalOwnedCount = function() return ctx.totalOwned end,
    }
    _G.C_HousingCatalog = ctx.catalog
    if opts.noCatalog then _G.C_HousingCatalog = nil end

    local items = opts.items or { { id = 101, price = 5 }, { id = 102, price = 6 } }
    local decorIDs, roomIDs = opts.decorIDs, opts.roomIDs or {}
    if not decorIDs then
        decorIDs = {}
        for _, item in ipairs(items) do decorIDs[item.id] = item.id + 1000 end
    end
    local ns = {
        Nodes = { [VENDOR_PIN.map] = { [VENDOR_PIN.coord] = 9001 } },
        Vendors = { [9001] = { name = "Test vendor", zone = "Zone", items = items } },
        DecorIDs = decorIDs,
        RoomIDs = roomIDs,
    }

    assert(loadfile("Locale/enUS.lua"))(nil, ns)
    assert(loadfile("HandyNotes_Homestead.lua"))(nil, ns)
    local login
    for _, frame in ipairs(ctx.frames) do
        if frame.events.PLAYER_LOGIN then login = frame end
    end
    check(login, "login event not registered")
    login.scripts.OnEvent(login, "PLAYER_LOGIN")

    ctx.pin = {
        GetCenter = function() return 0 end,
        GetTop = function() return 500 end,
        GetEffectiveScale = function() return 1 end,
        IsMouseOver = function() return false end,
    }

    function ctx.hover() ctx.handler.OnEnter(ctx.pin, VENDOR_PIN.map, VENDOR_PIN.coord) end
    function ctx.leave() ctx.handler.OnLeave(ctx.pin) end
    function ctx.hoverBadge()
        local _, nodes = ctx.handler:GetNodes2(13, false)
        local coord = next(nodes or {})
        check(coord, "no summary badge on the continent map")
        ctx.handler.OnEnter(ctx.pin, 13, coord)
    end
    function ctx.runTimers()
        local queued = ctx.timers
        ctx.timers = {}
        for _, callback in ipairs(queued) do callback() end
    end
    function ctx.housingFrame()
        for _, frame in ipairs(ctx.frames) do
            if frame.events.HOUSING_STORAGE_UPDATED then return frame end
        end
    end
    -- Delivers the event without running the queued refresh.
    function ctx.fireStorage()
        local frame = ctx.housingFrame()
        check(frame, "nothing is registered for HOUSING_STORAGE_UPDATED")
        frame.scripts.OnEvent(frame, "HOUSING_STORAGE_UPDATED")
    end
    function ctx.answer()
        ctx.fireStorage()
        ctx.runTimers()
    end
    -- Hover, let storage answer, and leave: later renders may read the catalog.
    function ctx.prime()
        ctx.hover()
        ctx.answer()
        ctx.leave()
        ctx.runTimers()
        ctx.reads = {}
    end
    function ctx.tooltip()
        local name = #items > 15 and "HandyNotesHomesteadWaresTooltip" or "HandyNotesHomesteadTooltip"
        check(ctx.named[name], "vendor tooltip was never created")
        return ctx.named[name]
    end
    function ctx.rows(itemID)
        local found = {}
        for _, line in ipairs(ctx.tooltip().lines) do
            if line.left == "Item " .. itemID then found[#found + 1] = line end
        end
        return found
    end
    function ctx.nameColour(itemID)
        local rows = ctx.rows(itemID)
        check(#rows > 0, "no row for item " .. itemID)
        return rows[1].leftColour
    end
    function ctx.saved(itemID)
        local db = _G.HandyNotesHomesteadDB
        return db and db.global and db.global.ownedItems and db.global.ownedItems[itemID]
    end
    return ctx
end

local function savedWith(itemID)
    return { global = { ownedItems = { [itemID] = true } } }
end

local function wares(count)
    local items = {}
    for index = 1, count do items[index] = { id = 500 + index, price = index } end
    return items
end

local tests = {}

function tests.T1()
    local ctx = load()
    check(ctx.searchers == 0, "a search ran at login")
    check(not ctx.housingFrame(), "the storage event is registered at login")
    ctx.hoverBadge()
    check(GameTooltip.lines[2] and GameTooltip.lines[2].left == "Vendors: 1", "the badge tooltip did not render")
    check(ctx.searchers == 0 and not ctx.housingFrame(), "a summary badge hover started a search")
    ctx.leave()
    ctx.hover()
    check(ctx.searchers == 1 and ctx.searches == 1, "the first vendor hover runs one search")
    check(ctx.searchArgs == 0, "the search takes no arguments")
    check(ctx.shows > 0 and #ctx.rows(101) == 1, "the tooltip draws before storage answers")
    collectgarbage()
    collectgarbage()
    check(ctx.liveSearchers[1], "the searcher was not held until the storage event")
    ctx.leave()
    ctx.hover()
    check(ctx.searchers == 1 and ctx.searches == 1, "a second hover searched again")
end

function tests.T2()
    for _, count in ipairs({ 2, 20 }) do
        local items = wares(count)
        local ctx = load({ items = items })
        ctx.owned[DECOR][1501] = { 1 }
        ctx.hover()
        ctx.timers = {}
        check(ctx.nameColour(501) == WHITE, "nothing is known to be owned before storage answers")
        local before = ctx.shows
        ctx.fireStorage()
        ctx.fireStorage()
        check(#ctx.timers == 1, "two storage events queue one refresh, got " .. #ctx.timers)
        ctx.runTimers()
        -- A long list is shown once per render after its width was measured on the first one.
        check(ctx.shows == before + 1, "the open tooltip redraws once, got " .. (ctx.shows - before))
        check(ctx.nameColour(501) == GREEN, "an owned ware is green")
        check(ctx.nameColour(502) == WHITE, "an unowned ware is white")
        check(ctx.rows(501)[1].rightColour == WHITE, "an owned ware's cost stays white")
        check(ctx.rows(502)[1].rightColour == WHITE, "an unowned ware's cost stays white")
        check(ctx.saved(501) == true, "an owned ware is saved")
        check(ctx.saved(502) == nil, "an unowned ware is not saved")
    end
    -- Each of the three counts is enough on its own.
    local ctx = load({ items = wares(3) })
    ctx.owned[DECOR][1501] = { 1, 0, 0 }
    ctx.owned[DECOR][1502] = { 0, 1, 0 }
    ctx.owned[DECOR][1503] = { 0, 0, 1 }
    ctx.hover()
    ctx.answer()
    for id = 501, 503 do
        check(ctx.nameColour(id) == GREEN, "stored, redeemable or placed counts as owned: " .. id)
    end
end

function tests.T3()
    local ctx = load()
    ctx.hover()
    ctx.leave()
    local before = ctx.shows
    ctx.answer()
    check(ctx.shows == before, "the event redrew a tooltip that was already left")
    ctx.owned[DECOR][1101] = { 1 }
    ctx.hover()
    check(ctx.nameColour(101) == GREEN, "the next hover is correct")

    ctx = load()
    ctx.hover()
    ctx.fireStorage()
    ctx.leave()
    before = ctx.shows
    ctx.runTimers()
    check(ctx.shows == before, "a queued refresh repainted after the pin was left")
end

function tests.T4()
    for _, count in ipairs({ 2, 20 }) do
        local items = wares(count)
        local ctx = load({ items = items, saved = savedWith(501) })
        ctx.hover()
        check(ctx.nameColour(501) == GREEN, "a saved ware is green on the first render")
        check(ctx.nameColour(502) == WHITE, "an unsaved ware is white")
        check(#ctx.reads == 0, "a saved ware needs no catalog read")
        ctx.leave()
        ctx.runTimers()
        ctx.answer()
        ctx.reads = {}
        ctx.hover()
        for _, read in ipairs(ctx.reads) do
            check(read[2] ~= 1501, "a saved ware was read from the catalog")
        end
    end

    -- A ware found owned survives a logout and reload.
    local ctx = load()
    ctx.owned[DECOR][1101] = { 1 }
    ctx.hover()
    ctx.answer()
    local db = _G.LibStub("AceDB-3.0")
    db.frame.scripts.OnEvent(db.frame, "PLAYER_LOGOUT")
    ctx = load({ saved = HandyNotesHomesteadDB })
    ctx.hover()
    check(ctx.nameColour(101) == GREEN, "green straight after a reload")
    check(#ctx.reads == 0, "no catalog read after a reload for a saved ware")
end

function tests.T5()
    local ctx = load({ saved = savedWith(102) })
    ctx.combat = true
    ctx.hover()
    check(ctx.searchers == 0 and not ctx.housingFrame(), "a combat hover started a search")
    check(ctx.nameColour(102) == GREEN, "a saved ware is green in combat")
    ctx.leave()
    ctx.hover()
    check(ctx.searchers == 0, "a second combat hover started a search")
    ctx.leave()
    ctx.combat = false
    ctx.hover()
    check(ctx.searchers == 1 and ctx.searches == 1, "the next hover out of combat searches")
    ctx.answer()
    ctx.leave()
    ctx.combat = true
    ctx.owned[DECOR][1101] = { 1 }
    ctx.hover()
    check(ctx.nameColour(101) == GREEN, "reads still run in combat once storage has answered")
end

function tests.T6()
    local ctx = load()
    ctx.totalOwned = 50
    ctx.owned[DECOR][1101] = { 1 }
    ctx.hover()
    ctx.leave()
    ctx.hover()
    check(#ctx.reads == 0, "the catalog was read before the storage event")
    check(ctx.nameColour(101) == WHITE, "nothing is green before the storage event")
    check(ctx.saved(101) == nil, "nothing is saved before the storage event")
    ctx.answer()
    check(ctx.nameColour(101) == GREEN, "the ware is read once storage answers")
end

function tests.T7()
    for _, count in ipairs({ 2, 20 }) do
        local ctx = load({ items = wares(count) })
        ctx.hover()
        ctx.answer()
        check(ctx.nameColour(501) == WHITE, "a count of 0 is white")
        check(ctx.saved(501) == nil, "a count of 0 saves nothing")
        ctx.leave()
        ctx.runTimers()
        ctx.owned[DECOR][1501] = { 0, 1 }
        ctx.hover()
        check(ctx.nameColour(501) == GREEN, "green on the next render once the count is 1, with no event")
        check(ctx.saved(501) == true, "the later positive is saved")
    end
end

local function twoRows(id, price)
    return { id = id, price = price, alternatives = { { currencies = { { id = 1, amount = 2 } } } } }
end

function tests.T8()
    for _, count in ipairs({ 1, 16 }) do
        local items = { twoRows(101, 5) }
        for index = 2, count do items[index] = { id = 100 + index, price = 1 } end
        local ctx = load({ items = items })
        ctx.prime()
        ctx.hover()
        check(#ctx.rows(101) == 2, "the ware draws two cost rows")
        local reads = 0
        for _, read in ipairs(ctx.reads) do
            if read[2] == 1101 then reads = reads + 1 end
        end
        check(reads == 1, "a ware on two rows is read once per render, got " .. reads)
    end
end

function tests.T9()
    for _, count in ipairs({ 2, 20 }) do
        local ctx = load({ items = wares(count), saved = savedWith(501) })
        ctx.prime()
        ctx.hover()
        check(ctx.nameColour(501) == GREEN, "a saved ware reading 0 stays green")
        check(ctx.saved(501) == true, "a saved ware reading 0 stays saved")
    end
end

function tests.T10()
    local ctx = load({
        items = { { id = 101, price = 1 }, { id = 102, price = 1 }, { id = 103, price = 1 } },
        decorIDs = { [103] = 1103 },
        roomIDs = { [101] = 41 },
    })
    ctx.totalOwned = 0
    ctx.owned[ROOM][41] = { 1 }
    ctx.owned[DECOR][1103] = { 1 }
    ctx.hover()
    ctx.answer()
    check(ctx.nameColour(101) == GREEN, "an owned room plan is green")
    check(ctx.saved(101) == true, "an owned room plan is saved")
    check(ctx.saved(103) == true, "owned decor is saved with a total owned count of 0")
    check(ctx.nameColour(102) == WHITE, "a ware with no catalog ID is white")
    local roomRead = false
    for _, read in ipairs(ctx.reads) do
        check(read[2] == 41 or read[2] == 1103, "a ware with no catalog ID was read: " .. tostring(read[2]))
        if read[2] == 41 then
            check(read[1] == ROOM, "a room plan is read with the room entry type")
            roomRead = true
        else
            check(read[1] == DECOR, "decor is read with the decor entry type")
        end
    end
    check(roomRead, "the room plan was not read")
end

local function savedStaysGreen(ctx, label)
    check(ctx.nameColour(102) == GREEN, label .. ": a saved ware is still green")
    check(ctx.nameColour(101) == WHITE, label .. ": an unsaved ware is white")
    check(ctx.saved(101) == nil, label .. ": nothing new is saved")
end

function tests.T11()
    local ctx = load({ noCatalog = true, saved = savedWith(102) })
    ctx.hover()
    savedStaysGreen(ctx, "no catalog namespace")
    check(not ctx.housingFrame(), "nothing is registered without the catalog")
    ctx.leave()
    _G.C_HousingCatalog = ctx.catalog
    ctx.hover()
    check(ctx.searchers == 1, "the hover after a missing namespace tries again")

    for _, failure in ipairs({ "searchError", "searchNil" }) do
        ctx = load({ saved = savedWith(102) })
        ctx[failure] = true
        ctx.hover()
        savedStaysGreen(ctx, failure)
        ctx.leave()
        ctx.hover()
        check(ctx.searchers == 1, failure .. ": no second attempt this session")
        -- A housing window elsewhere can still load the catalog.
        ctx.owned[DECOR][1101] = { 1 }
        ctx.answer()
        check(ctx.nameColour(101) == GREEN, failure .. ": a later event turns reads on")
    end

    for _, failure in ipairs({ "readError", "readNil", "readPartial" }) do
        ctx = load({ saved = savedWith(102) })
        ctx[failure] = true
        ctx.hover()
        ctx.answer()
        check(#ctx.reads > 0, failure .. ": the unsaved ware was never read")
        savedStaysGreen(ctx, failure)
    end
end

function tests.T12()
    for _, addon in ipairs({ "Homestead", "Homestead_DevBuild" }) do
        local ctx = load({ loaded = addon })
        if ctx.handler then ctx.hover() end
        check(ctx.searchers == 0 and ctx.searches == 0 and #ctx.reads == 0, addon .. ": a housing call ran")
        check(not ctx.housingFrame(), addon .. ": a housing event was registered")
        check(not ctx.handler, addon .. ": the plugin registered its pins")
        check(HandyNotesHomesteadDB == nil, addon .. ": saved data was written")
        check(#ctx.frames == 1, addon .. ": a frame was created after login")
    end
end

function tests.T13()
    local ctx = load({ items = wares(40) })
    -- A name that arrives late makes the next render measure the width again, which must not read.
    local nameLoaded = false
    _G.C_Item.GetItemInfo = function(id)
        if id ~= 540 or nameLoaded then return "Item " .. id end
    end
    ctx.hover()
    ctx.fireStorage()
    nameLoaded = true
    local function render(label, action)
        ctx.reads = {}
        action()
        check(#ctx.reads <= 15, label .. ": " .. #ctx.reads .. " reads in one render")
        local drawn = {}
        for _, line in ipairs(ctx.tooltip().lines) do
            local id = line.left and tonumber(line.left:match("^Item (%d+)$"))
            if id then drawn[id + 1000] = true end
        end
        for _, read in ipairs(ctx.reads) do
            check(drawn[read[2]], label .. ": read a ware that is not drawn")
        end
    end
    local function wheel(delta)
        local frame = ctx.tooltip()
        frame.scripts.OnMouseWheel(frame, delta)
    end
    render("after the storage event", ctx.runTimers)
    check(#ctx.reads == 15, "each of the 15 drawn wares is read, got " .. #ctx.reads)
    render("scrolled one row", function() wheel(-1) end)
    check(#ctx.rows(516) == 1, "the list scrolled")
    render("scrolled to the end", function() wheel(-100) end)
    check(#ctx.rows(540) == 1, "the list reached its end")
    render("searched", function()
        ctx.searchBox.text = "item 53"
        ctx.searchBox.scripts.OnTextChanged(ctx.searchBox)
        ctx.runTimers()
    end)
    check(#ctx.rows(540) == 0 and #ctx.rows(531) == 1, "the search narrowed the list")
    ctx.leave()
    ctx.runTimers()
    render("hovered again", ctx.hover)
end

function tests.T14()
    for _, count in ipairs({ 1, 16 }) do
        local items = { twoRows(101, 5) }
        for index = 2, count do items[index] = { id = 100 + index, price = 1 } end
        local ctx = load({ items = items })
        ctx.owned[DECOR][1101] = { 1 }
        ctx.hover()
        ctx.answer()
        local rows = ctx.rows(101)
        check(#rows == 2, "the ware draws two cost rows")
        for index, row in ipairs(rows) do
            check(row.leftColour == GREEN, "cost row " .. index .. " of an owned ware is green")
            check(row.rightColour == WHITE, "cost row " .. index .. " keeps a white cost")
        end

        -- A ware with nothing to pay is drawn as a name alone.
        items[1] = { id = 101 }
        ctx = load({ items = items })
        ctx.owned[DECOR][1101] = { 1 }
        ctx.hover()
        ctx.answer()
        rows = ctx.rows(101)
        check(#rows == 1 and not rows[1].right, "the ware with no cost draws its name alone")
        check(rows[1].leftColour == GREEN, "an owned ware with no cost is green")
    end
end

function tests.T15()
    local ctx = load()
    ctx.owned[DECOR][1101] = { 1 }
    ctx.answerInSearch = true
    ctx.hover()
    ctx.runTimers()
    check(ctx.searches == 1, "the hover ran the search")
    check(ctx.nameColour(101) == GREEN, "an answer arriving inside the search is not missed")
end

local names = {}
if arg[1] then
    names[1] = arg[1]
else
    for index = 1, 15 do names[index] = "T" .. index end
end

local failed = 0
for _, name in ipairs(names) do
    local ok, message = pcall(assert(tests[name], "no such test: " .. name))
    if not ok then
        failed = failed + 1
        print("FAIL: " .. name .. ": " .. tostring(message))
    end
end
if failed > 0 then os.exit(1) end
print("PASS: owned wares show green (" .. #names .. " tests)")

-- luacheck: pop
