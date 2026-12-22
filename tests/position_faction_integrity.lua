-- luacheck: push ignore 111 112 113

local mapID, npcID = 9999, 99909999
local first, second, orphan = 10001000, 10001001, 10001002
local otherID, other = 99909998, 10001003
local path = "fixture.lua"

local function restrictions(both)
    return { [mapID] = { [first] = "Alliance", [second] = both and "Horde" or nil } }
end

local function addLocations(vendor)
    local locations = { [first] = { subzone = "First Shrine", areaID = 11 }, [second] = { subzone = "Second Shrine" } }
    vendor.locationByPosition = { [mapID] = locations }
    return locations
end

local cases = {
    { "opposing positions", 0 },
    { "one unrestricted position", 0, function(vendor) vendor.factionByPosition = restrictions(false) end },
    { "conflict with vendor", 1, function(vendor) vendor.faction = "Alliance" end, "cannot be combined" },
    { "conflict with map", 1, function(vendor) vendor.factionByMap = { [mapID] = "Alliance" } end, "cannot be combined" },
    { "wrong faction value", 1, function(vendor) vendor.factionByPosition[mapID][first] = "Neutral" end, "expected Alliance or Horde" },
    { "orphan coordinate", 1, function(vendor) vendor.factionByPosition[mapID][orphan] = "Alliance" end, "is not a node for this vendor" },
    { "orphan map", 1, function(vendor) vendor.factionByPosition[1] = { [first] = "Alliance" } end, "does not hold two nodes for this vendor" },
    { "empty field", 1, function(vendor) vendor.factionByPosition = {} end, "factionByPosition is not a non-empty table" },
    { "empty bucket", 1, function(vendor) vendor.factionByPosition[mapID] = {} end, "factionByPosition[9999] is not a non-empty table" },
    { "matching faction values", 1, function(vendor) vendor.factionByPosition[mapID][second] = "Alliance" end, "matching factions for all nodes" },
    { "same-map matching unrestricted positions", 0, function(vendor) vendor.factionByPosition = nil end },
    { "same-map matching restricted positions", 0, function(vendor)
        vendor.factionByPosition = nil
        vendor.faction = "Alliance"
    end },
    { "both position labels", 0, addLocations },
    { "one position label", 0, function(vendor) addLocations(vendor)[second] = nil end },
    { "label on an unrestricted position", 0, function(vendor)
        addLocations(vendor)[first] = nil
        vendor.factionByPosition = restrictions(false)
    end },
    { "position labels without split factions", 0, function(vendor)
        addLocations(vendor)
        vendor.factionByPosition = nil
    end },
    { "position labels on the wrong map", 1, function(vendor)
        vendor.locationByPosition = { [1] = addLocations(vendor) }
    end, "is not a node for this vendor" },
    { "position labels with a shared subzone", 1, function(vendor)
        addLocations(vendor)
        vendor.subzone = "Shared Shrine"
    end, "that subzone would show on every map" },
    { "position labels with a shared area", 1, function(vendor)
        addLocations(vendor)
        vendor.areaID = 11
    end, "that subzone would show on every map" },
    { "label for a pin of another vendor", 1, function(vendor, data)
        data.Nodes[mapID][other] = otherID
        data.Vendors[otherID] = { name = "Other same-map vendor", zone = "Fixture", items = {} }
        addLocations(vendor)[other] = { subzone = "Other Shrine" }
    end, "is not a node for this vendor" },
    { "labels on a two-map vendor", 0, function(_, data)
        data.Vendors[267870].locationByPosition = { [2351] = { [10001000] = { subzone = "East Hall", areaID = 21 } } }
    end },
    { "labels on both pins of a two-map vendor", 0, function(_, data)
        data.Vendors[267870].locationByPosition = {
            [2351] = { [10001000] = { subzone = "East Hall" } },
            [2352] = { [10001000] = { subzone = "West Hall", areaID = 22 } },
        }
    end },
    { "label for a pin the two-map vendor lacks", 1, function(_, data)
        data.Vendors[267870].locationByPosition = { [2351] = { [20002000] = { subzone = "East Hall" } } }
    end, "is not a node for this vendor" },
    { "label on a map the two-map vendor lacks", 1, function(_, data)
        data.Vendors[267870].locationByPosition = { [2353] = { [10001000] = { subzone = "East Hall" } } }
    end, "is not a node for this vendor" },
    { "shared subzone on a two-map vendor", 1, function(_, data)
        data.Vendors[267870].subzone = "East Hall"
    end, "that subzone would show on every map" },
    { "zone on a two-map vendor", 1, function(_, data)
        data.Vendors[267870].zone = "Fixture"
    end, "zone is shared by pins on 2 maps" },
    { "zone on a labelled two-map vendor", 1, function(_, data)
        data.Vendors[267870].zone = "Fixture"
        data.Vendors[267870].locationByPosition = { [2351] = { [10001000] = { subzone = "East Hall" } } }
    end, "zone is shared by pins on 2 maps" },
    { "no zone on a same-map vendor", 1, function(vendor) vendor.zone = nil end, "zone is not a non-empty string" },
    { "no zone on a labelled same-map vendor", 1, function(vendor)
        addLocations(vendor)
        vendor.zone = nil
    end, "zone is not a non-empty string" },
    { "labels on a one-node vendor", 1, function(_, data)
        data.Nodes[mapID][other] = otherID
        data.Vendors[otherID] = { name = "Lone vendor", zone = "Fixture", items = {},
            locationByPosition = { [mapID] = { [other] = { subzone = "Lone Shrine" } } } }
    end, "fewer than two nodes" },
    { "orphan position label", 1, function(vendor)
        addLocations(vendor)[orphan] = { subzone = "Orphan Shrine" }
    end, "is not a node for this vendor" },
    { "position label missing subzone", 1, function(vendor)
        addLocations(vendor)[first].subzone = nil
    end, "subzone is not a non-empty string" },
    { "invalid position area", 1, function(vendor)
        addLocations(vendor)[first].areaID = 1.5
    end, "areaID is not a positive integer" },
    { "unknown position label field", 1, function(vendor)
        addLocations(vendor)[first].zone = "Fixture"
    end, "has unknown key zone" },
    { "empty position location field", 1, function(vendor)
        vendor.locationByPosition = {}
    end, "locationByPosition is not a non-empty table" },
    { "empty position location map", 1, function(vendor)
        vendor.locationByPosition = { [mapID] = {} }
    end, "locationByPosition[9999] is not a non-empty table" },
}

local function runFixture(mutate)
    local data = {
        DecorIDs = {},
        RoomIDs = {},
        Nodes = {
            [2351] = { [10001000] = 267870 },
            [2352] = { [10001000] = 267870 },
            [mapID] = { [first] = npcID, [second] = npcID },
        },
        Vendors = {
            [267870] = { name = "Legacy two-map vendor", items = {},
                factionByMap = { [2351] = "Horde", [2352] = "Alliance" } },
            [npcID] = { name = "Same-map vendor", zone = "Fixture", items = {}, factionByPosition = restrictions(true) },
        },
    }
    if mutate then mutate(data.Vendors[npcID], data) end
    local output, exitSignal = {}, {}
    local env = setmetatable({
        arg = { path },
        print = function(line) output[#output + 1] = line end,
        os = { exit = function(code)
            exitSignal.code = code
            error(exitSignal, 0)
        end },
        io = { open = function(candidate)
            assert(candidate == path)
            return { read = function() return "--[[\nSource: Homestead v1.0.0\n]]" end, close = function() end }
        end },
        loadfile = function(candidate)
            assert(candidate == path)
            return function(_, namespace)
                for key, value in pairs(data) do namespace[key] = value end
            end
        end,
    }, { __index = _G })
    local check = setfenv(assert(loadfile("tests/data_integrity.lua")), env)
    local ok, result = pcall(check)
    assert(not ok and result == exitSignal, "integrity check did not report an exit code " .. tostring(result))
    return exitSignal.code, table.concat(output, "\n")
end

for _, case in ipairs(cases) do
    local label, expectedCode, mutate, diagnostic = unpack(case)
    local code, output = runFixture(mutate)
    assert(code == expectedCode, label .. " exited incorrectly\n" .. output)
    assert(not diagnostic or output:find(diagnostic, 1, true), label .. " lacked its diagnostic\n" .. output)
end
print(("PASS: %d position faction and location integrity fixtures"):format(#cases))

-- luacheck: pop
