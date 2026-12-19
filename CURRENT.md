# Current Release

Mirrors the newest version section from [CHANGELOG.md](CHANGELOG.md) — what's actually
in the version you have installed, nothing older. For full release history, see
CHANGELOG.md instead; this file always describes exactly one version.

## [0.6.0](https://github.com/gvMasse/ValuTools/compare/v0.5.0...v0.6.0) (2026-12-19)

### ⚠ BREAKING CHANGES

* **debug:** remove every pure-debug slash command, add per-module debug checklist

### ✨ Features

* **ability-timeline:** show DBM and BigWigs break timers on the track ([bd3c2e4](https://github.com/gvMasse/ValuTools/commit/bd3c2e48bf4087c33d37d2fa51785be13701d09d))
* **alert-frames:** add forced grow direction for the Loot / Alert Frames mover ([1b06930](https://github.com/gvMasse/ValuTools/commit/1b0693079b5c4f3912c2a92eeb2c3bda840267ee))
* **aura-bars:** use our background color and keep spacing even ([e81ad84](https://github.com/gvMasse/ValuTools/commit/e81ad84a629c0020ac7fdfb9e7da4cfbe5c7cffd))
* **class-resources:** recolor the Holy Power bar while Divine Purpose is up ([eabddad](https://github.com/gvMasse/ValuTools/commit/eabddada7fa60dd79993f62cb307ead29dfa5e3c))
* **cooldown-manager:** hide Blizzard's expiring (pandemic) glow ([fe94bf3](https://github.com/gvMasse/ValuTools/commit/fe94bf312a986c380323999d633692678b02133e))
* **damage-meter:** add a Details-style damage meter on Blizzard's meter data ([210b3b7](https://github.com/gvMasse/ValuTools/commit/210b3b756456ec781f399b7eb7f4507dec26db2c))
* **damage-meter:** add a Details-style meter type picker and a header right-click menu ([5245294](https://github.com/gvMasse/ValuTools/commit/524529499918b1ab6d9ce530c712f3b394bdc40a))
* **damage-meter:** add fight time, death recap and header/footer text options ([fcce103](https://github.com/gvMasse/ValuTools/commit/fcce103a84896d704b8a5e376e3f1a7ddeb6bb95))
* **group-finder:** keep the role counts of your own listing up to date ([86a7893](https://github.com/gvMasse/ValuTools/commit/86a789313cde4058052d37d6aa5e81450a148999))
* **group-kicks:** add a name length option ([85888ac](https://github.com/gvMasse/ValuTools/commit/85888acec9bf5895b45907696ca0f8e6a8287943))
* **group-kicks:** list the group's interrupts with cooldown timers from the damage meter data ([ca02cb7](https://github.com/gvMasse/ValuTools/commit/ca02cb767233a8222330dca1af2211a7acb97abb))
* **lockouts:** add a per-character lockouts, vault and keystone panel (/vt saved) ([086300f](https://github.com/gvMasse/ValuTools/commit/086300f3ef4f7a10cde77aa1c72cd47eaa174725))
* **loot-council:** add a loot council client for RCLootCouncil and SimpleLootCouncil ([e335236](https://github.com/gvMasse/ValuTools/commit/e3352361793b515eadb6aafeeccce2cf1e626e2f))
* **loot-council:** add SimpleLootCouncil extras and test-mode awarding ([773c19f](https://github.com/gvMasse/ValuTools/commit/773c19f925d6b6190111f5cbaac2d01e520cb365))
* **loot-council:** reopen the window with /vt lc ([4a0d6bf](https://github.com/gvMasse/ValuTools/commit/4a0d6bfd2eef7cf923d3638e2dbc74f62846d9d5))
* move every slash command under /vt and add /vt help ([75cdce2](https://github.com/gvMasse/ValuTools/commit/75cdce29e6b4463c0780ebd1ecce55c742d494d9))
* **mplus-timer:** add a Mythic+ timer with movable blocks and a current pull overlay ([fefd1bb](https://github.com/gvMasse/ValuTools/commit/fefd1bb60b417c5b036f45d6e32e08c24b6e489a))
* **ping-indicator:** add a resizable ping icon for party/raid/target/focus/pet frames ([c47cb90](https://github.com/gvMasse/ValuTools/commit/c47cb9017576eef564237b6efbc5fd88cb9550fa))
* **sound-alerts:** add a spoken "Protection" alert on Blessing of Protection ([71d2b5d](https://github.com/gvMasse/ValuTools/commit/71d2b5d001cda391186ac745de05fc48438a2b67))
* **sound-alerts:** clean up the BigWigs queue pop timer ([e469422](https://github.com/gvMasse/ValuTools/commit/e469422c3e2f68d00c1d9c0cbe85018d96607bd3))
* **vendor-quick-buy:** buy vendor items without confirmation or in bulk ([f07066b](https://github.com/gvMasse/ValuTools/commit/f07066baa69ea16e4b735d42d9009c723c386898))

### 🐛 Bug Fixes

* **addon-tweaks:** remove fixes that WaypointUI, WindTools and ElvUI now handle ([d643725](https://github.com/gvMasse/ValuTools/commit/d64372594bc9c4bca2cac4674d0741f6123114d7))
* **addon-tweaks:** remove GameTooltip widget-set wrappers that tainted widget setup ([8ba0b0a](https://github.com/gvMasse/ValuTools/commit/8ba0b0a787fddfe0365c30a9c63b04f1272d3ad3))
* **blizzard-tweaks:** adapt nameplate hooks to ElvUI 16 ([f42a842](https://github.com/gvMasse/ValuTools/commit/f42a842da3ff0f64d31052a60fc6cc9601d69339))
* **buff-reminders:** keep the icon position and mover size in sync after reload ([2def8d1](https://github.com/gvMasse/ValuTools/commit/2def8d11353237f9bcb5fcaba01d4d74e371cb4d))
* **buff-reminders:** keep the same gap with the healer mana bar and align to screen pixels ([211283c](https://github.com/gvMasse/ValuTools/commit/211283c1f748426575cc0255abd4294250685d99))
* **buff-reminders:** make stat-requirement checks spec-based, not class-based ([0a7a1dc](https://github.com/gvMasse/ValuTools/commit/0a7a1dc610377498b0019146179a042cd24be49e))
* **buff-reminders:** stop needing spec resolution for uniform-stat classes ([6646789](https://github.com/gvMasse/ValuTools/commit/6646789d6635a59cdb2abf9b7225b0849ec8a7b0))
* **class-resources:** detect the Divine Purpose proc through the Cooldown Manager in combat ([0a923a1](https://github.com/gvMasse/ValuTools/commit/0a923a1a91a8f4a4a8d83c3770baf30625d2b5e3))
* **class-resources:** read the Divine Purpose proc from the Cooldown Manager ([2203fca](https://github.com/gvMasse/ValuTools/commit/2203fca44a1e8fd83f17da7b272f1e49598bc9a5))
* **detached-debuffs:** apply the duration font override on ElvUI 16 ([ab6754e](https://github.com/gvMasse/ValuTools/commit/ab6754e40cd8d39c27f032def246fc1eae7e01d0))
* **group-kicks:** align the mover with the list, use 0.1 size steps and add a tab icon ([54c74d5](https://github.com/gvMasse/ValuTools/commit/54c74d5d6a599f92adde9a9df5caea59fa70a2e6))
* **group-kicks:** avoid a degenerate gate bar at zero counts and compare plain counts ([19fc378](https://github.com/gvMasse/ValuTools/commit/19fc378a79dfad5e011813db95627067c05636de))
* **loot-roll-history:** stop wrapping Blizzard globals that taint the roll tooltips ([c666abf](https://github.com/gvMasse/ValuTools/commit/c666abf9f579e733abfc1450eda271a001f278f2))
* **ping-indicator:** add final diagnostic - PingManager may be structurally inaccessible ([5834b11](https://github.com/gvMasse/ValuTools/commit/5834b11ba366c7d377cd0449497b454d6fd58dec))
* **ping-indicator:** add one-time success confirmation for the PingManager hook ([776196d](https://github.com/gvMasse/ValuTools/commit/776196dcd64e52e7b43ef46b1b905f0df898ea96))
* **ping-indicator:** add player-frame support + a real diagnostic instead of guessing ([fe7a051](https://github.com/gvMasse/ValuTools/commit/fe7a051b1a2fdeb7f07f0cd8b8e62444832ee541))
* **ping-indicator:** confirm PingManager unreachable, remove dead retry loop ([3f45d4e](https://github.com/gvMasse/ValuTools/commit/3f45d4e7e699b63427391db190ca76a727514b83))
* **ping-indicator:** detect pings via UNIT_PING_PIN_ADDED, not PingManager hook ([150676e](https://github.com/gvMasse/ValuTools/commit/150676e8ee55801e6366f03ad0c636d2594b9367))
* **ping-indicator:** retry PingManager hook indefinitely instead of giving up ([cb41d43](https://github.com/gvMasse/ValuTools/commit/cb41d4354b448d4cb5360d90194571652f038d2b))
* **ping-indicator:** revert to PingManager hook - UNIT_PING_PIN_ADDED is registration-blocked ([18b4957](https://github.com/gvMasse/ValuTools/commit/18b4957d51d5781b9b88f7b30fba657124e21248))
* **ping-indicator:** surface event-registration/handler failures, restyle icon ([7acf8fc](https://github.com/gvMasse/ValuTools/commit/7acf8fc524069f3fdfc8537524368a7e86d38bec))
* **ping-indicator:** use Blizzard's ping atlas, not a spell icon; add hook diagnostic ([5128987](https://github.com/gvMasse/ValuTools/commit/5128987ab525960ce618162fff537a5395becf97))
* **release-guard:** hold unlocks the button instead of force-releasing ([7560913](https://github.com/gvMasse/ValuTools/commit/7560913d708abbeb70c222b2ff1e3dce140105a8))
* **release-guard:** unlock only while the modifier is held, re-lock on release ([427a803](https://github.com/gvMasse/ValuTools/commit/427a8035c44391f7eeb39d1ab3ec8639b574ca6f))
* **sound-alerts:** detect Bloodlust via debuff freshness, not a session baseline ([a38495f](https://github.com/gvMasse/ValuTools/commit/a38495f130da665f924b2b158d5c379086b537ef))
* **sound-alerts:** track the Bloodlust buff itself, not the lockout debuff ([e4bb578](https://github.com/gvMasse/ValuTools/commit/e4bb578c6f8944e3fcc23956fe8b061c8fb03461))
* **tags:** make name and marker tags work with secret names in instances ([20d8dd1](https://github.com/gvMasse/ValuTools/commit/20d8dd1c9747f95ee0f9cacd9b621cb0acb83b7d))

### ⚡ Performance

* **buff-reminders:** fix the aura throttle, scope events and use current APIs ([6f21879](https://github.com/gvMasse/ValuTools/commit/6f218795bd55eac83f4fe487df4bf19878ebc0f0))
* **cooldown-manager:** avoid a per-call table allocation in LayoutIconViewer ([cb76f79](https://github.com/gvMasse/ValuTools/commit/cb76f79f860c3bd923106dadd271da7edd8f9eb3))

### ♻️ Refactoring

* **api:** move modules onto C_* APIs via VT.API and scope unit events ([09f8e4c](https://github.com/gvMasse/ValuTools/commit/09f8e4c84df177278de0edf3d8c9c7e445571e35))
* **debug:** remove every pure-debug slash command, add per-module debug checklist ([571152e](https://github.com/gvMasse/ValuTools/commit/571152e96222e3d0fadb703e73d749f628a16ce1))
* **ping-indicator:** route diagnostic through the general debug mode, not a new toggle ([4fc4fd2](https://github.com/gvMasse/ValuTools/commit/4fc4fd2e19767d312168fd46d15822abb1c0c2f1))
* rewrite group kicks, vehicle bar paging and alert frame anchoring ([a0eb444](https://github.com/gvMasse/ValuTools/commit/a0eb444ff9a8df330ae3e78fe4840ab6093e6959))
* **vendor-quick-buy:** drop the item tint shown while a modifier is held ([b153bdd](https://github.com/gvMasse/ValuTools/commit/b153bddf938262bd9e89eac436e098b34aaf2e34))
