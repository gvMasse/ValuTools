# Contributing

## Prerequisites

- WoW 12.x retail client with ElvUI installed
- Node.js 20+ (git hooks, commit linting, releases)
- [luacheck](https://github.com/lunarmodules/luacheck) and [StyLua](https://github.com/JohnnyMorganz/StyLua)
  - Windows: `winget install JohnnyMorganz.StyLua`, and the standalone `luacheck.exe` from the
    [luacheck releases](https://github.com/lunarmodules/luacheck/releases) on your `PATH`
  - macOS: `brew install luacheck stylua` (or `npm run setup`)

## Development setup

The repository root is the addon folder itself. Clone it straight into AddOns (or clone it
anywhere and symlink it there):

```bash
cd "World of Warcraft/_retail_/Interface/AddOns"
git clone https://github.com/gvMasse/ValuTools ElvUI_ValuTools
cd ElvUI_ValuTools
npm install   # installs husky, commitlint, release-it and wires up the git hooks
```

The folder must be named `ElvUI_ValuTools`. Read [CLAUDE.md](CLAUDE.md) before changing a module:
it records how each one works, the WoW 12.x secret-value rules, and approaches already proven not to work.

### Windows: commit from a shell that has `node` on PATH

The `commit-msg` hook runs commitlint through `node`. Git Bash may not see a winget/MSI Node install,
and the commit is then rejected. Commit from PowerShell (or open a new terminal after installing tools).

## Branch naming

```
feat/short-description
fix/short-description
refactor/short-description
chore/short-description
```

## Commit format

[Conventional Commits](https://www.conventionalcommits.org/), enforced by commitlint:

```
<type>(<optional-scope>): <description>

feat(damage-meter): add a header right-click menu
fix(cast-colors): repaint ElvUI's color when the kick comes back
chore: bump dependencies
```

Allowed types: `feat`, `fix`, `refactor`, `perf`, `style`, `docs`, `chore`, `test`, `revert`.
No `Co-Authored-By` trailers.

## Linting and formatting

```bash
npm run lint          # luacheck .
npm run format        # stylua .
npm run format:check  # stylua --check . (what CI runs)
```

The pre-commit hook runs both on staged `.lua` files; the Lint workflow runs them on every push.

## Testing

There is no automated test suite: test in game after every change.

1. `/reload`, then check for Lua errors. BugSack shows them live; they are also saved in
   `WTF/Account/<ACCOUNT>/SavedVariables/!BugGrabber.lua` after a reload or logout.
2. Turn on **Debug Mode** in ValuTools → Developer, and tick the modules you are testing under
   **Modules to Debug**. Diagnostics print to chat by themselves when something worth tracing happens.
   There are no debug slash commands.
3. Use the module's own preview where it has one: the Buff Reminders Test Mode, the Mythic+ Timer and
   Group Kicks Preview options, the Loot Council Test Window. Place frames with `/moveui`.
4. Many features only show their real behavior in restricted content (Mythic+, raid encounters, combat),
   where aura and unit data become secret. Test there before calling a change done.
   `/console addonChallengeModeRestrictionsForced 1` simulates a Mythic+ restriction anywhere (resets on reload).

`/vt help` lists the slash commands.

## Releasing

Releases run from GitHub: **Actions → Release → Run workflow**, choosing `patch`, `minor` or `major`.
The workflow:

1. bumps `package.json` and the TOC `## Version`,
2. writes the new section of `CHANGELOG.md` from the commits since the last tag, and copies it to
   `CURRENT.md` (`scripts/sync-current.mjs`, which also removes a duplicated changelog header),
3. commits, tags `vX.Y.Z` and creates the GitHub release,
4. builds `ElvUI_ValuTools-X.Y.Z.zip` with the BigWigs packager (only the addon files, see `.pkgmeta`)
   and attaches it to that release. That zip is what players download.

`main` only accepts pull requests. The workflow pushes its release commit with the "Release workflow"
deploy key (secret `RELEASE_DEPLOY_KEY`), and only deploy keys bypass that rule. So
`npm run release:patch|minor|major` can't push from your machine; `npm run release:dry` still shows
what would happen.
