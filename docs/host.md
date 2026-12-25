# FlareUI quest tracker contract

NextFlareUI provides `tracker:flareui` through NextConnectAPI 1.0. This alpha targets WoW Forever 1.60.1.71619 (interface 16001). Connect handles login, late loading and activation. Core owns the secure buttons, combat hiding, focus marks, tooltips and clicks.

## Host versions

| Host | Evidence |
| --- | --- |
| [malkkav/FlareUI 7.0.17](https://github.com/malkkav/FlareUI/tree/3a79ac92fb6cd7a5e4875e156c3987490cdbfb26) | Primary source pin `3a79ac92fb6cd7a5e4875e156c3987490cdbfb26`. The [TOC](https://github.com/malkkav/FlareUI/blob/3a79ac92fb6cd7a5e4875e156c3987490cdbfb26/FlareUI.toc#L1-L3) declares 16001. Reviewed the [v1 contract](https://github.com/malkkav/FlareUI/blob/3a79ac92fb6cd7a5e4875e156c3987490cdbfb26/API.md#L9-L54), placement code, scrolling and Edit Mode. |
| [FlareUI 7.4.4](https://github.com/malkkav/FlareUI/blob/4744d5d00e232ff3a3a490b547efddda088bae56/Modules/ObjectiveTracker.lua#L2249-L2347) | Additional check of v1 row placement and callback behavior at `4744d5d00e232ff3a3a490b547efddda088bae56`. |
| Missing, incomplete or incompatible API | Wait for a compatible host. The runtime probe requires numeric version 1 plus all four public methods. |

## API and positioning

Register a private owner with `FlareUI_QuestTrackerAPI:RegisterCallback(owner, callback)`. Each [placement](https://github.com/malkkav/FlareUI/blob/3a79ac92fb6cd7a5e4875e156c3987490cdbfb26/Modules/ObjectiveTracker.lua#L2015-L2108) updates the same array and calls the listener. Re-read `:IsActive()` and `:GetRows()` synchronously. An empty list, hidden tracker or minimized list clears the overlay. On replacement or disable, retire the owner before calling `:UnregisterCallback(owner)`. Callbacks from retired owners have no effect.

The host supplies the square's corner relative to UIParent's bottom left, including spacing for the quest's own item button. For size `s`, `TOPRIGHT` gives center `(x - s/2, y - s/2)` and `TOPLEFT` gives `(x + s/2, y - s/2)`. Keep the published size and units. For example, `TOPRIGHT` at (175, 350) with size 22 becomes (164, 339). The descriptor uses the title frame level and medium strata.

- **Scrolling.** [FlareUI's vertical scroll handler](https://github.com/malkkav/FlareUI/blob/3a79ac92fb6cd7a5e4875e156c3987490cdbfb26/Modules/ObjectiveTracker.lua#L3746-L3763) places rows again. Observe its viewport and measure any scroll distance missing from the child's current position. Clip the full square to the screen and vertical viewport. FlareUI anchors two units above a title. A flush first title can move the compass down by up to those two units to fit.
- **Movement.** [FlareEditMode](https://github.com/malkkav/FlareUI/blob/3a79ac92fb6cd7a5e4875e156c3987490cdbfb26/Libs/FlareEditMode/FlareEditMode.lua#L148-L172) starts native movement on `FlareUI_ObjectiveTracker`. Between placements, follow displacement of the holder edge and title top. A plugin-owned update script runs only during native moving or sizing. It stops on release, stop, hide, replacement, disable or combat. The title frame stays read-only and receives no hooks.
- **Identity.** Up to 32 visible rows with native quest actions pass `HasTarget(questID, false)`. The host supplies no turn-in flag. Each read emits new descriptors containing only scalar values. Click validation checks the live API row, title frame, quest, visibility and geometry. Combat invalidates click state. Connect reads the current host list again on recovery.

## Verification

Run `python -m pytest -q tests/test_adapter.py` with pytest and Lupa's Lua 5.1 runtime. The tests simulate recycled rows, stale callbacks, motion, clipping, secret values and failures. Isolated upstream placement and API functions from both tags also ran against simulated frames during development. The holder name, title fields and scroll hierarchy are implementation details to recheck on upgrades.

Live rendering and taint safety remain unverified. In Forever, check both sides of the screen with and without quest items, rapid scroll reversals, Edit Mode drag and resize, UI scale changes, minimize and restore, and combat ending on another quest. Check focus, hover, clicks and blocked-action logs.
