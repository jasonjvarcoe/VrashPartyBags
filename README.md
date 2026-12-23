# VrashPartyBags

A small window that shows every group member's free bag slots and gold, so you know who's about to fill up before the next loot drop.

## Features

- **Group table** – Name, Gold and Slots for everyone in your party or raid, with names in class colors. Long names are shortened to keep the window slim.
- **Low-space colors** – Slots turn orange at 10 or fewer and red at 4 or fewer. Both are adjustable.
- **Weapon swap** – Two weapon sets, each with a Main Hand and Off Hand slot (for example a two-hander, and a one-hander with a shield). Drag weapons in, then press **Swap** to switch sets, even in combat. The set you're wearing is outlined in green.
- **Target by name** – Type a name and click **Target**, same as `/tar`.
- **Collapsible** – Click the **+/−** by the title to fold the group table away, or the one at the bottom to open weapon swap and target (closed by default).
- **Camera distance** – The **+** and **-** buttons raise or lower your max camera distance.
- **Settings** – Type `/vrash` to change thresholds, name length, gold sharing and more.
- **Movable** – Drag the window anywhere; it remembers its position. Lock it in settings.
- **Lightweight** – Updates are sent only when bags, gold or the group change.

## How it works

Each player needs the addon installed. Every copy shares its own free slots and gold with the group. Players without it are marked **no addon**.

Only regular bags are counted. Quivers, ammo pouches and other special bags are skipped.

## Commands

- `/vrash` – open settings
- `/vrashbags` – show or hide the window
- `/vrashbags print` – print the table to chat, with full names
- `/vrashbags sniff` – debug tool: records which addon messages your client receives (`sniff report`, `sniff clear`)

## Settings

| Setting | Default |
|---|---|
| Show window | On |
| Lock window position | Off |
| Show group table | On |
| Show weapon swap & target | Off |
| Share my gold with the group | On |
| Orange at or below | 10 slots |
| Red at or below | 4 slots |
| Max name length | 8 letters |

## Installation

1. Extract the download into `Interface/AddOns/`.
2. Check that the path is `Interface/AddOns/VrashPartyBags/VrashPartyBags.toc`, with no extra folder in between.
3. Log in, or `/reload` if you're already in game.

## Notes

- Your gold is visible to everyone in your group running the addon. Turn off **Share my gold** in `/vrash` to send only your free slots. Others will see a "-" for your gold.
- Typing in the target box, changing weapon sets, and opening or closing the swap & target section all wait until combat ends. The Target and Swap buttons themselves work in combat.
- Swapping to a two-hander puts your shield or off hand in your bags, so keep a slot free.
- Camera distance moves in steps of 0.3, from 1.0 to 2.6. Scroll out to use the new limit.
- If the addon shows as out of date, enable **Load out of date AddOns** on the character select screen.

## What's new in 0.8

- Weapon swap now uses two full sets (Main Hand + Off Hand), laid out as Set 1 – Swap – Set 2.
- Weapon swap and target moved into a collapsible section, closed by default.
- The group table can be collapsed too: click the **+/−** by the title.
- New `/vrash` settings window: lock the window, choose whether to share gold, and adjust slot colors and name length.
- Names longer than 8 letters are shortened with "..".
- "no addon" now sits in the Gold and Slots columns instead of after the name.

## Feedback

Report bugs or request features in the comments or issues. For Lua errors, paste the full error text.
