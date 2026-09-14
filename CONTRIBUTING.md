# Contributing

## Prerequisites

- WoW 12.x retail client with ElvUI installed
- Node.js 20+ with `npm install` run at repo root (sets up husky hooks)
- [luacheck](https://github.com/lunarmodules/luacheck) and [StyLua](https://github.com/JohnnyMorganz/StyLua)
  - macOS: `brew install luacheck stylua`
  - Windows: `winget install JohnnyMorganz.StyLua` for StyLua, and grab the standalone
    `luacheck.exe` from the [luacheck releases](https://github.com/lunarmodules/luacheck/releases)
    (drop it on your `PATH`) — this avoids installing Lua + LuaRocks + a C compiler.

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

### Windows note: commit from a shell that has `node` on PATH

The `commit-msg` hook runs commitlint via `node`. **Git Bash does not put a winget/MSI
Node install on its `PATH`**, so committing from Git Bash makes the hook fail to find
`node` and the commit is rejected. Commit from **PowerShell** (or Command Prompt) where
`node` resolves — the same applies to running `node`/`npm`/`stylua`/`luacheck` directly.
If a fresh shell still can't see a just-installed tool, open a new terminal so it picks up
the updated `PATH`.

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

After releasing, copy the newest version section from `CHANGELOG.md` into `CURRENT.md`
(replacing whatever was there) — `CURRENT.md` always describes exactly the one version
you have installed; `CHANGELOG.md` keeps the full history. This isn't automated yet, so
don't forget it as part of a release.

### Windows quirk: check `CHANGELOG.md` for a duplicated header after releasing

`@release-it/conventional-changelog` strips the old header from the existing file
before prepending the new entry by doing a plain string match against `os.EOL` from
the machine actually running the release. On Windows (`os.EOL` is `\r\n`) that match
can silently fail against this repo's LF-only `CHANGELOG.md`, leaving the entire old
`# Changelog\n\n...` header block duplicated partway down the file instead of stripped.
Confirmed live on the v0.5.0 release (run from Windows) - check for a second `# Changelog`
line (`grep -n "^# Changelog" CHANGELOG.md` should only ever print one match) after any
release and delete the duplicate block if you find one, regardless of which machine ran
the release.
