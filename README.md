# SimpleItemExpand

Retail-style gear flyout for **TBC Classic Anniversary**.

Hold **Alt** and hover any equipment slot in the Character panel to open a flyout of equippable items.

## Features
- Alt+Hover equipment slots shows equippable items from **bags**
- Includes **bank** items when the bank is open
- **Click-to-equip** (out of combat)
- **Drag-and-drop** from the flyout (bags, bank when open, and paired ring/trinket entry)
- Ring/Trinket slots include the *other equipped* ring/trinket as a virtual entry
- Suppresses CharacterFrame slot tooltips while Alt is held (keeps the flyout unobstructed by the tooltip)

## Installation
1. Download the latest release ZIP from the **Releases** section.
2. Extract into:
   `World of Warcraft/_classic_/Interface/AddOns/`
3. Ensure the folder path is exactly:
   `AddOns/SimpleItemExpand/SimpleItemExpand.toc`
4. Reload:
   `/reload`

## Usage
- Open Character panel (`C`)
- Hold **Alt** and hover a gear slot
- Click an item in the flyout to equip (out of combat)

## Bug Reports / Requests
Please open a GitHub Issue and include:
- Your game version (TBC Classic Anniversary)
- Steps to reproduce
- Any Lua errors (enable with `/console scriptErrors 1`)
