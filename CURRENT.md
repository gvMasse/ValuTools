# Current Release

Mirrors the newest version section from [CHANGELOG.md](CHANGELOG.md) — what's actually
in the version you have installed, nothing older. For full release history, see
CHANGELOG.md instead; this file always describes exactly one version.

## [0.7.0](https://github.com/gvMasse/ValuTools/compare/v0.6.0...v0.7.0) (2026-12-29)

### ✨ Features

* **blizzardtweaks:** add an option to hide the spec change cast bar ([9491507](https://github.com/gvMasse/ValuTools/commit/94915071aafbd47b83fcac5ec5b0e62ec69f3713))
* **blizzardtweaks:** show the achievement window bars flat ([afe163e](https://github.com/gvMasse/ValuTools/commit/afe163e962200b145dc36d99e08184506ca2d253))
* **cooldownmanager:** edit tracked spells and layouts from the options ([e16151f](https://github.com/gvMasse/ValuTools/commit/e16151fe0a0c9b2aceca2250be61a5779ea84e7a))
* **editmode:** add movers for Edit Mode elements and layout options ([e669c9f](https://github.com/gvMasse/ValuTools/commit/e669c9fa9b6f5998244c1cd3f8d356440269e5e3))
* **lockouts:** order the character columns with arrows and shorten key names ([d0df75b](https://github.com/gvMasse/ValuTools/commit/d0df75b8475d5e4de23e6ae062ffd90018dca91f))
* **lootcouncil:** add named rule sets per addon ([#3](https://github.com/gvMasse/ValuTools/issues/3)) ([7d6067c](https://github.com/gvMasse/ValuTools/commit/7d6067c9aefc013185039d53d15025f8181c4d32))
* **lootcouncil:** confirm finished syncs and list who has a rule set ([#6](https://github.com/gvMasse/ValuTools/issues/6)) ([b5a3fa5](https://github.com/gvMasse/ValuTools/commit/b5a3fa57cf34e9c74f0e8eb0aa222b18ee25352c))
* **lootcouncil:** let the lead pick the protocol for the group ([9980b28](https://github.com/gvMasse/ValuTools/commit/9980b282691bb907226f24206a1d4b8c117781e2))
* **lootcouncil:** support SimpleLootCouncil 1.5.0 and RCLootCouncil 3.26.4 ([26d9f15](https://github.com/gvMasse/ValuTools/commit/26d9f1562db8e451981c6c5b87bb995bc4902bcb))
* **options:** sort Misc by subject and fix the info panel and vendor cursor ([#7](https://github.com/gvMasse/ValuTools/issues/7)) ([d1a1bd3](https://github.com/gvMasse/ValuTools/commit/d1a1bd3be783b1c9581ae7f855ada4599bec4005))
* **ping-indicator:** remove the module ([#5](https://github.com/gvMasse/ValuTools/issues/5)) ([6d6786c](https://github.com/gvMasse/ValuTools/commit/6d6786c9380e2fa06e0855d4e77bc997b29a5d3f))
* **unitframes:** choose the info panel position per frame ([#11](https://github.com/gvMasse/ValuTools/issues/11)) ([995529d](https://github.com/gvMasse/ValuTools/commit/995529de8324cadbba3df5aa2e7d194452963c74))
* **unitframes:** use our own ready check icons ([#4](https://github.com/gvMasse/ValuTools/issues/4)) ([7ddf652](https://github.com/gvMasse/ValuTools/commit/7ddf652d030b5456725f48f8d2c1f712f7d04d4a))

### 🐛 Bug Fixes

* **cooldownmanager:** show only our border on tracked bar icons ([294b171](https://github.com/gvMasse/ValuTools/commit/294b1710d9924c939af8d1fd0e94c4b9323b6c6f))
* **friendly-nameplates:** center name-only NPC names and follow the 12.1 changes ([#8](https://github.com/gvMasse/ValuTools/issues/8)) ([e65ef47](https://github.com/gvMasse/ValuTools/commit/e65ef47d7bf819d3040d90f577a39ed4cb93b2fa))
* **ready-check:** draw the icons above everything else on the frame ([#10](https://github.com/gvMasse/ValuTools/issues/10)) ([2bf3abb](https://github.com/gvMasse/ValuTools/commit/2bf3abb4314f2c7c36cea2a3fb7d6136a6ee1d46))
* **release:** sync CURRENT.md before the release commit instead of after it ([97073e7](https://github.com/gvMasse/ValuTools/commit/97073e7c70e2e940c366b722e837c92e5e043202))
* **vehiclebar:** show override bar icons on action pages past 18 ([5a5cca4](https://github.com/gvMasse/ValuTools/commit/5a5cca45407696660dacd726689b3f67918c97fc))

### ♻️ Refactoring

* **buffreminders:** remove /vt bufftest, the Test Mode option does the same ([c655d7d](https://github.com/gvMasse/ValuTools/commit/c655d7df8f5b638c9763b690c9ec2d3c78acb259))
* **cooldownmanagerskin:** rename the CooldownManagerCenter module ([c503d00](https://github.com/gvMasse/ValuTools/commit/c503d003bc05ffc411506c4d27e58df905d736ca))
