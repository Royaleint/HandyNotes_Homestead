-- English strings. Other locale files override these keys for their client.
local _, ns = ...

local L = {}
ns.L = L

L["Vendors: %d"] = "Vendors: %d"
L["Click to view zone"] = "Click to view zone"
L["Click to view continent"] = "Click to view continent"
L["(other cost)"] = "(other cost)"
-- Joins alternative ways to pay ("30 coupons or 500 gold").
L["or"] = "or"
L["Items unknown"] = "Items unknown"
L["Housing decor vendor pins"] = "Housing decor vendor pins"
L["Housing decor vendor pins powered by Homestead's vendor data."] = "Housing decor vendor pins powered by Homestead's vendor data."
L["Icon Scale"] = "Icon Scale"
L["Sets the size of the vendor pins. 1 is normal size."] = "Sets the size of the vendor pins. 1 is normal size."
L["How solid the vendor pins look. Lower values make them more see-through."] = "How solid the vendor pins look. Lower values make them more see-through."

L["Holiday Vendors"] = "Holiday Vendors"
L["Show holiday vendor pins only while their holiday is running."] = "Show holiday vendor pins only while their holiday is running."
L["Endeavor Vendors"] = "Endeavor Vendors"
L["Show Endeavor vendor pins only while their Endeavor is running in your neighborhood."] = "Show Endeavor vendor pins only while their Endeavor is running in your neighborhood."
L["Holiday: %s"] = "Holiday: %s"
L["Endeavor: %s"] = "Endeavor: %s"
L["Hallow's End"] = "Hallow's End"
L["Lunar Festival"] = "Lunar Festival"

-- The client's own text; the literal is only a fallback.
-- Keep each on one line in exactly this form: the locale check parses it.
L["Search"] = SEARCH or "Search"
L["No results found"] = QUEST_LOG_NO_RESULTS or "No results found"
L["Items"] = ITEMS or "Items"
L[":"] = HEADER_COLON or ":"
L["Unknown"] = UNKNOWN or "Unknown"
L["Opacity"] = OPACITY or "Opacity"
