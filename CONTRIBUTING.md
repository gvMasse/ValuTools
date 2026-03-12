# Contributing

## Prerequisites

- WoW 12.x retail client with ElvUI installed
- [luacheck](https://github.com/lunarmodules/luacheck) — `brew install luacheck`
- Node.js 20+ with `npm install` run at repo root (sets up husky hooks)

## Development setup

```bash
git clone https://github.com/<you>/ElvUI_ValuTools
cd ElvUI_ValuTools
npm install
```

Symlink or copy the repo into your WoW AddOns directory:

```
_retail_/Interface/AddOns/ElvUI_ValuTools -> /path/to/repo
```

## Branch naming

```
feat/short-description
fix/short-description
refactor/short-description
chore/short-description
```

## Commit format

This project enforces [Conventional Commits](https://www.conventionalcommits.org/) via commitlint.

```
<type>(<optional-scope>): <description>

feat(ability-timeline): add support icon column layout
fix(cooldown-manager): correct swipe anchor on bar frames
refactor(private-auras): simplify slot chain logic
chore: bump dependencies
```

Allowed types: `feat`, `fix`, `refactor`, `perf`, `style`, `docs`, `chore`, `test`, `revert`

## Linting

```bash
npm run lint        # run luacheck on all Lua files
```

The pre-commit hook runs luacheck automatically on staged `.lua` files.

## Testing

Test in-game after every change. Key diagnostics:

| Command | What it checks |
|---|---|
| `/vttimeline` | Ability Timeline track + support icons |
| `/vtnameplates` | Friendly Nameplates state |
| `/vtvehicle` | Vehicle Bar button state |

Check for BugSack / Lua errors after loading and during gameplay.

## Releasing

Releases are managed by maintainers via:

```bash
npm run release:patch   # 0.2.0 → 0.2.1
npm run release:minor   # 0.2.0 → 0.3.0
npm run release:major   # 0.2.0 → 1.0.0
```

This bumps `package.json`, updates `CHANGELOG.md`, updates the TOC version, commits, and tags.
