# ElvUI_ValuTools

Quality-of-life tools for [ElvUI](https://github.com/tukui-org/ElvUI) by Valu.
Requires **ElvUI** and **World of Warcraft 12.x** (Retail).

---
REDACTED

## Features

| Module | Description |
|---|---|
| **Global Style** | Shared border/background color, font, outline, shadow, and texture applied to all ValuTools frames |
| **Class Resources** | Custom class resource bar with per-resource colors, icon size, and label positioning |
| **Detachable Debuffs** | Move the player debuff list to a freely positioned frame |
| **Detachable Portraits** | Detach player and target portraits into resizable, repositionable frames |
| **Custom Backgrounds** | Freely placed background panels with configurable size, color, border, and strata |
| **Vehicle Bar** | Custom action bar that appears when entering a vehicle or override bar state |
| **Cooldown Manager** | Square icons, centered rows, custom text positioning, and Tracked Bar skinning for Blizzard's Cooldown Manager |
| **Ability Timeline** | Custom ElvUI-styled encounter ability timeline with configurable icon size, text, and track geometry |
| **Sound Alerts** | Play custom sounds on ready checks and group queue pops; preset or custom sound kit IDs |
| **Friendly Nameplates** | Name-only nameplates for friendly players and NPCs; configurable font, class colors, and instance context |
| **Private Auras** | Reposition private aura icons to a freely placed ElvUI mover with configurable size, direction, and display options |
| **Hide WQ Popups** | Suppress the world quest auto-tracking popup and banner when entering a WQ area |
| **Hide Event Toasts** | Suppress ElvUI's EventToastManagerFrame popups (level-up, XP milestones, quest banners, etc.) |
| **Boss Banner Hider** | Hide the animated boss-defeated banner after kills |
| **Loot Roll History Hider** | Auto-close the loot roll history frame that appears after boss fights |

---

## Requirements

- [ElvUI](https://github.com/tukui-org/ElvUI) (latest)
- World of Warcraft 12.x Retail

---

## Installation

1. Download or clone this repository into your `Interface/AddOns/` folder:
   ```
   Interface/AddOns/ElvUI_ValuTools/
   ```
2. Ensure the folder is named exactly `ElvUI_ValuTools`.
3. Reload the game (`/reload`) or restart the WoW client.
4. Configure each module in **ElvUI → Plugins → ValuTools**.

---

## Configuration

All settings are accessible via the ElvUI options panel:

```
/ec  →  Plugins  →  ValuTools
```

Each module can be toggled independently. Frames that use the ElvUI mover system
can be repositioned by unlocking ElvUI movers (`/moveui`).

---

## Development

### Prerequisites

- **Node.js** ≥ 18 (for git hooks and commit linting)
- **luacheck** + **stylua** — install via Homebrew (macOS):
  ```sh
  brew install luacheck stylua
  ```

### Setup

```sh
npm install   # installs husky, commitlint, release-it and wires up git hooks
npm run setup # installs luacheck + stylua via Homebrew (macOS only)
```

### Linting

```sh
npm run lint
```

Runs `luacheck` over all Lua files using the project's `.luacheckrc`.

### Formatting

```sh
npm run format        # format all Lua files in-place
npm run format:check  # check formatting without modifying files (used in CI)
```

Formatting is driven by `stylua.toml` (Lua 5.1 syntax, Unix line endings).

### Commit format

This project follows [Conventional Commits](https://www.conventionalcommits.org/):

```
<type>(<scope>): <short description>

[optional body]
```

**Allowed types:** `feat` · `fix` · `refactor` · `perf` · `style` · `docs` · `chore` · `test` · `revert`

**Examples:**
```
feat(ability-timeline): add support icons beside ability icon
fix(cooldown-manager): skin bar viewer texts on frame acquire
chore: update luacheck globals for C_UnitAuras
```

The `commit-msg` hook enforces this format on every commit.

---

## License

All rights reserved — personal project, not open for redistribution.
