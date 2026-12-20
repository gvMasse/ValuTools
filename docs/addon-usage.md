# Features we use from other addons

Large addons we keep on purpose instead of rebuilding, and exactly which of their features are in
use. This list is for the day one of them stops updating, a feature keeps breaking, or only a couple
of pieces are still used: then rebuild only the pieces that are missed, as our own code (never
copied: see CLAUDE.md Rules).

Size = a rough idea of a rebuild. Small: quick to write and keep alive. Large: a module of its own
that changes with patches or expansions. Line counts are the other addon's own code for that area.

---

## ElvUI_WindTools

Decision (2026-12-19): keep it. Its feature code is ~55,000 lines (skins alone ~18,000 in 350
files) and it keeps up with every patch. Checked against 4.25.

| Option area | What is used | Size of a rebuild |
|---|---|---|
| Item | Delete item: auto-fill the confirmation | Small |
| Item | Already Known: overlay on learnable items | Medium |
| Item | Fast Loot | Small |
| Item | Contacts in the mailbox | Medium |
| Item | Item level texts on bag items | Medium |
| Item | Turn In (auto quest accept / turn in) | Medium |
| Combat | Combat Alert (enter/leave combat) | Small |
| Combat | Quick Focus | Small |
| Maps | Super Tracker | Large |
| Maps | World Map | Large |
| Maps | Instance Difficulty | Small |
| Maps | Event Tracker (situational, mostly at expansion start; optional) | Large |
| Maps | Prey Hunt | Medium |
| Quest | Quest Tracker | Large |
| Social | Chat Link | Medium |
| Social | Chat Text | Large |
| Social | Friend List | Large |
| Announcement | Reset instances, keystone | Small |
| Tooltips | Every tab except Progression | Large |
| UnitFrames | Absorb | Medium |
| UnitFrames | Tags: some of them, not most (which ones to check in the profile) | Small each |
| Skins | Almost everything except the damage meter | Very large (moving target) |
| Misc | General tab | Medium |
| Misc | Move Frames | Medium |
| Misc | Mute | Small |
| Misc | LFG List | Medium |
| Advanced | Core and game fixes (other tabs unused) | Small |

Smallest pieces to take over first if needed: Quick Focus, Delete item auto-fill, Mute, Combat
Alert, Instance Difficulty, Fast Loot. Our WindTools workarounds live in AddonTweaks (see
CLAUDE.md); rebuilding a piece makes its workaround unnecessary.

---

## Plumber

Decision (2026-12-20): keep it. ~113,000 lines in all; the most important feature (Expansion
Summary) is ~21,000 on its own. Checked against 1.9.7. Module names are Plumber's files in
`Plumber/Modules`, to find the code again.

| Category | What is used | Plumber module | Size of a rebuild |
|---|---|---|---|
| Expansion Summary | The summary panel, with its extra custom panel (**most important**) | `ExpansionLandingPage/` | Very large |
| Chat | Chat channel options | `ChatOptions.lua` | Small |
| Collections | Tooltip: transmog ensembles | `GameTooltip_TransmogEnsemble.lua` | Medium |
| Collections | Transmog UI: pending changes | `TransmogRestorePending.lua` | Medium |
| Collections | WoW Anniversary | `WoWAnniversary.lua` | Small |
| Housing | Decor: everything except the clock | `Housing/` (~5,400) | Large |
| Instances | Auto-select the holiday dungeon | `HolidayDungeon.lua` | Small |
| Instances | Delves: auto-choose power | `DelvesAutomation.lua` | Small |
| Instances | Tooltip: chest keys | `GameTooltip_Key.lua` | Small |
| Inventory | Choice UI: item cost | `PlayerChoiceUI.lua` / `PlayerChoiceFrameToken.lua` | Medium |
| Inventory | Non-refundable purchase alert | `StaticPopup_Confirm.lua` | Small |
| Inventory | Tooltip: reputation tokens | `GameTooltip_ReputationItem*.lua` (data table to keep up) | Medium |
| Quests | Everything in the category | `Quest*.lua` and related | Medium |

The Expansion Summary is the reason to keep Plumber: it is most of the addon and tracks each
expansion's content. Everything else on the list is small to medium.
