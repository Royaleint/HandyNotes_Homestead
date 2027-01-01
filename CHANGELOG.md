# Changelog

All notable changes to HandyNotes: Homestead are documented here.
Format: [Keep a Changelog](https://keepachangelog.com/). The release workflow
extracts the `## [X.Y.Z] - YYYY-MM-DD` section matching the pushed tag, so the
entry for a version must exist before its tag is pushed.

To cut a release: RENAME the `## [Unreleased]` heading to `## [X.Y.Z] - date`
(then start a fresh Unreleased section above it). Do NOT add the version
heading below the Unreleased content: extraction takes everything between the
version heading and the next VERSION heading (`## [Unreleased]` does not stop
it, so always keep Unreleased ABOVE the released sections), and appending below
ships an EMPTY changelog to CurseForge/Wago/GitHub on a green CI run.

## [Unreleased]

## [1.6.1] - 2027-01-01

### Added

- New pins for T.J. Jinglepocket in Ironforge and Max Copperpinch in Orgrimmar, shown during the Feast of Winter Veil.

### Changed

- Updated vendor data from Homestead 2.22.0.

## [1.6.0] - 2026-12-21

### Added

- The names of decor and room plans you've already collected now show in green in vendor tooltips.

## [1.5.2] - 2026-12-13

### Added

- New pins for Tai'tasi and Pyxni Pennypocket in Frostwall, Second Chair Pawdo in Stormwind City and Orgrimmar, Lord Candren in Stormwind City, and Zuronar in Naigtal.
- Naynar and Telemancer Astrandis each list three more decor items.

### Changed

- Updated vendor data from Homestead 2.20.1.
- The plugin is now called "HandyNotes: Homestead" in the HandyNotes plugin list. Your settings are kept.
- The Icon Scale and Opacity settings now explain what moving the slider does.

### Fixed

- Tooltips for several vendors with pins in more than one place now show the area name for the pin you hover.
- Corrected the spelling of Jaquilina Dramet's name.

### Removed

- Removed Krixel Pinchwhistle's pin from Lunarfall.

## [1.5.1] - 2026-12-01

### Changed

- Updated vendor data from Homestead 2.20.0 for Retail 12.1.7.

### Fixed

- Jaluu the Generous now appears at the Shrine of Seven Stars for Alliance and the Shrine of Two Moons for Horde. His tooltip shows the shrine name at each pin.
- Bobadormu, Kiatke and Churbro now show pins only in the city for your faction during their respective Timewalking events.

## [1.5.0] - 2026-11-26

### Added

- Pins for eleven more Midnight profession shop-sign vendors in Silvermoon
  City and The Den.

### Changed

- The thirteen profession shop-sign vendors now appear only once your
  account has earned that profession's Midnight achievement, the same as in
  Homestead. Pins that showed before may be hidden until you have it.
- Vendor data updated from Homestead 2.19.0.
- Dennia Silvertongue, Tuuran, Gabbi and the Hara'ti Representative list
  more decor.
- Corrected two of Caspian's prices, and Taifa's Beguiling Memories of the
  Sea now shows its price.
- Corrected pins and location names for several vendors.

### Removed

- Pins for Materialist Ophinell and Valadar Starsong.

## [1.4.0] - 2026-11-10

### Added

- Items you can buy more than one way now list each price in the vendor
  tooltip, like the Hearthlight Armillary from The Last Architect.
- The Last Architect has an Alliance pin in Founder's Point.

### Changed

- Vendor data updated from Homestead 2.17.0.
- Celestine of the Harvest's pin is now at her usual spot in Ohn'ahran
  Plains. She follows the Dreamsurge between Dragon Isles zones, so she may
  be elsewhere, and the pin does not follow her.
- Quartermaster Ozorg's pin is now in Acherus: The Ebon Hold.
- Corrected the location names for a dozen vendors.

## [1.3.1] - 2026-11-03

### Added

- Vendor pins for Victor Esquivias in Boralus, Samia Inkling in The Waking
  Shores and the Amani Representative in Silvermoon City.

### Changed

- Vendor data updated from Homestead 2.16.0, with corrections to some
  vendor prices and item listings.

### Removed

- Dyezertauren in Razorwind Shores, who has only been seen on the test realm.

## [1.3.0] - 2026-10-22

### Added

- Holiday vendor pins for Hallow's End and the Lunar Festival. Each shows
  only while its holiday is running, and the tooltip names the holiday.
- Neighborhood endeavor vendor pins in Founder's Point and Razorwind Shores,
  covering 12 vendors across 10 endeavor themes. A vendor shows only while its
  endeavor is running in your neighborhood, and the tooltip names the
  endeavor.
- Two new options, "Holiday vendors" and "Endeavor vendors". Both are on by
  default, and each turns off its kind of pin.

### Changed

- Vendor data refreshed from Homestead 2.14.2.

### Fixed

- Corrected some vendor prices and one pin location.

## [1.2.2] - 2026-10-17

### Added

- New vendor pins for Rotha (The Common, Razorwind Shores), Jolli
  Maxiboom (Razorwind Shores) and Holly Twinklebright (Founder's Point).
- Unquestionably Griftah now has a pin in both Razorwind Shores and
  Founder's Point. Each pin shows only to the faction of that
  neighborhood, the same as every other neighborhood vendor.

### Changed

- Vendor data refreshed from Homestead 2.14.1.

### Fixed

- "Yen" Malone's pin in Razorwind Shores was moved to its correct spot.

## [1.2.1] - 2026-10-13

### Changed

- Vendor data refreshed from Homestead 2.14.0. This adds the decor vendors
  new in patch 12.1.5 (in the Shadowlands, Draenor, Argus, Dalaran,
  Drustvar, Vol'dun, Stormwind and Silvermoon City) and corrects some
  prices.

## [1.2.0] - 2026-10-09

### Added

- The addon's tooltip and options text is now translated into ten client
  languages: German, Spanish (Spain), Spanish (Mexico), French, Italian,
  Korean, Brazilian Portuguese, Russian, Simplified Chinese and Traditional
  Chinese.

### Changed

- The vendor's location in tooltips, the zone and, where the vendor has a
  known area, the subzone, now shows in your game's language using the
  game's own place names. If no translation is available, the English text
  is shown as before.
- Some tooltip and option labels now use the game's own wording.
- Vendor data refreshed from Homestead 2.12.0.

### Fixed

- World map summary badges are now reused instead of being rebuilt every
  time you change maps, zoom or resize the map, so the addon no longer piles
  up map frames over a long play session.
- Corrected 54 vendor currency prices across 20 vendors that were still
  showing older, higher amounts in currencies such as Order Resources, War
  Resources, Honor, Elemental Overflow and Resonance Crystals.
- Samantha Buckley now appears on the Ruins of Gilneas zone map instead of
  the Ruins of Gilneas City map.
- Three vendor pins in the Hall of the Guardian, Arcantina and Silvermoon
  City were moved to their correct spot.

## [1.1.3] - 2026-09-29

### Fixed

- Clicking a zone or continent map pin on the world map during combat no
  longer causes a lua error. Now, in combat clicking will show "You can't do
  that while in combat" error message. Out of combat function is unchanged.

## [1.1.2] - 2026-09-27

### Changed

- Vendor data refreshed from Homestead 2.11.0.

### Fixed

- Corrected 41 vendor prices for patch 12.1, mostly at Draenor and
  Undermine vendors.
- 9 items were missing from vendors in Arcantina, Silvermoon City and the
  Vaults of Atal'Utek. They now appear in those vendors' tooltips.

## [1.1.1] - 2026-09-14

### Fixed

- Reduced the performance cost of vendor tooltips while item names and
  prices are still loading. The difference is largest on vendors with
  many wares.

## [1.1.0] - 2026-09-02

### Added

- Vendor tooltips now show item prices, with coin and currency icons.
- Items paid for with another item now show that item's amount and icon
  in the tooltip. A price the game has not loaded yet shows as
  "(other cost)" and fills in on its own.
- Vendors with more than 15 wares now show a scrollable tooltip with a
  search box, so you can find a specific item without scanning the
  whole list. Search matches item, currency and reagent names.
- On the world map, vendor pins now draw above Blizzard's points of
  interest, map links and world quest markers instead of disappearing
  behind them, and they step clear of each other so neighbouring
  vendors stay individually clickable. Pins are one pixel larger.
- Continent and world maps now show a badge on each zone or continent
  that has vendors, with the number of vendors on it. Click one to zoom
  to that map.
- Irodalmin now shows on the map only if you know Herbalism.

### Changed

- Vendor data refreshed from Homestead 2.10.1.

### Fixed

- The Disguised Decor Duel Vendor's twelve items were listing the wrong
  currency and amounts. They now show their Voidlight Marl prices.
- A second Shadow-Sage Brakoss pin in Stormshield that should not have
  been there is gone.

### Known issues

- A vendor pin sitting directly on top of one of Blizzard's
  zone-transition markers blocks that marker's right-click navigation.

## [1.0.0] - 2026-08-12

- Initial release: housing decor vendor map pins with vendor wares in
  tooltips, powered by Homestead.
