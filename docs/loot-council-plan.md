# Loot Council module — plan (2026-12-17)

Status (2026-12-17, second pass): RCLC raider, council, lead (award, history, trade help) and
sync (settings + history over RCLCs) are written; SLC raider, council and a basic lead side are
written. Live tests (2026-12-28): the RCLC side works; nothing SLC has been tested yet. Roles wanted by the user: raider, council and lead.

Goal: one personal loot window inside ValuTools that works whether the raid lead runs
**RCLootCouncil (RCLC)** or **SimpleLootCouncil (SLC)**, so neither addon has to be installed.
Configured in ValuTools options, its own window when a session is running. A version
watcher reports when a lead or raider runs a protocol version newer than the one the
module was built against.

Read from: RCLootCouncil 3.26.4 (installed, `Interface/AddOns/RCLootCouncil`) and
SimpleLootCouncil 1.5.0 (`D:/blizzard/world of warcraft/addons_dev/SimpleLootCouncil`).

## Ground rules

- **No code copied** from either addon. SLC is "All rights reserved" (the EllesmereUI copy is
  licensed to EllesmereUI only). We read the wire formats to interoperate, nothing else.
- **Refuse to run** when `RCLootCouncil` or `SimpleLootCouncil` (or EllesmereUI's SLC edition)
  is loaded: both would answer the lead and send duplicate responses. Print one line saying so.
- Comms go quiet during encounter / M+ restrictions (`ADDON_RESTRICTION_STATE_CHANGED`,
  RCLC uses bits 0x6 = encounter + challenge mode). Queue "guaranteed" messages, send after.
- Never send a secret value (`hasanysecretvalues` check before encoding).

## Protocol 1: RCLootCouncil

Transport: AceComm-3.0, prefixes `RCLC` (main), `RCLCv` (version), `RCLCs` (manual sync).
Payload: `AceSerializer:Serialize(command, {args...})` -> `LibDeflate:CompressDeflate(level 3)`
-> `LibDeflate:EncodeForWoWAddonChannel`. Channel: RAID / PARTY / INSTANCE_CHAT; a message
to a cross-realm player is sent to the group as `"xrealm", targetName, command, args...`.
ElvUI ships AceComm only: **AceSerializer-3.0 and LibDeflate must be embedded** in ValuTools.

Players on the wire are GUIDs without the `Player-` prefix.

Lead ("masterLooter"): in group loot it is the group leader; with master loot, the master looter.
`StartHandleLoot` / `StopHandleLoot` from the lead say whether RCLC is active.

What a raider must handle (main prefix):

| Received | Meaning | We do |
|---|---|---|
| `mldb` | Lead's settings: buttons, responses, timeout, observe, requireNotes, outOfRaid… Keys are shortened (`\|1`=selfVote … `\|17`=autoGroupLoot, see RCLC `Classes/Data/MLDB.lua`). **Only values that differ from RCLC's defaults are sent.** | Expand keys, merge over a copy of RCLC's default buttons/responses (from `Core/Defaults.lua` of the target version). |
| `council` | Set of council GUIDs | Know if we vote (phase 3). |
| `lootTable` / `lt_add` | Items: `{ string = cleaned item string, isRoll, noAutopass, typeCode, owner, … }` | Wait for item cache, auto-pass, send `lootAck`, show the window. |
| `reroll` / `re_roll` | Re-ask (`re_roll` carries the GUID list of who must answer) | Re-show those items. |
| `session_end` | Session over | Close the window. |
| `playerInfoRequest` | | Reply `pI`: role, guild rank, enchanter, enchanting level, avg ilvl, specID. |
| `Rgear` | | Reply `gear` with equipped item strings. |
| `lootAck` (from others) | | Only used to notice a missing loot table. |
| `StartHandleLoot` / `StopHandleLoot` | | Track whether the lead uses RCLC. |

What a raider sends: `lootAck` (specID, ilvl, `{gear1, gear2, diff, response, roll}` per session),
`response` (session, `{response, note, roll, gear1, gear2, diff, ilvl, specID}`; response is a
button index, `"PASS"`, `"AUTOPASS"`, `"TIMEOUT"`, `"DISABLED"` or `"NOTINRAID"`), `pI`,
`MLdb_request` / `council_request` when 15 s pass without them.

Version prefix: RCLC sends `v` {version, tVersion} to the guild at login; clients with a
different version reply `r` {version, tVersion, modules}. The lead's version checker sends
`fr` and expects `f` {version, rank, …}. **We claim the RCLC version we target**, so the lead
sees us as up to date, and log every version we see.

Manual sync (`RCLCs`: syncR / syncNack / sync / syncAck) copies settings or history between two
players on request. Later phase.

## Protocol 2: SimpleLootCouncil

Transport: raw `C_ChatInfo.SendAddonMessage`, three lanes with their own prefixes:
`SLCc` (control: session commands), `SLCb` (bulk: bags, history, pull, config_offer, run_reply),
`SLCp` (presence: version, hello, spec, ping). Payload: `{ c = command, a = args }` ->
`C_EncodingUtil.SerializeCBOR` -> `CompressString(Deflate)` -> byte escaping (`\0`, `\1`) ->
frames of 255 bytes: kind byte `S` (single) or `C` (chunk, with message id / index header,
up to 254 chunks). Older clients use a Base64 "legacy" form. Every command has an authority
(`ml`, `council`, `any`) checked against the sender.

Sessions are "runs" with an id; run commands (`run_start`, `items_add`, `item_remove`,
`sweep`, `award`, `response`, `response_set`, `note`, `vote`, `run_end`, …) carry the run id,
and there is a recovery path (`run_request` / `run_reply` / `run_fill`) for late joiners.

SLC is far more complex than RCLC and changes often (protocol "minor" versions; `FIRST_CURRENT_MINOR = 41`).
Exact framing headers, run snapshot format and version handshake still need a full read
before building this side.

## Version watcher

- RCLC: listen to `RCLCv` `v`/`r`/`f` from guild and group, record name -> version.
- SLC: listen to `version` / `hello` on `SLCp`.
- If anyone runs a version above the one the module targets, print once per session:
  "RCLootCouncil 3.27.0 seen (built for 3.26.4) - check for protocol changes".
- An options page lists who runs what (like `/rc version`).
- Each protocol adapter stores `TARGET_VERSION`; updating means diffing the new release's
  comms/MLDB/defaults files against the notes in this file.

## Phases

1. **Core + RCLC raider client.** Shared item/session model, the personal window (one row per
   item, the lead's buttons, note, pass, auto-pass), lootAck/response/pI/gear, mldb, restriction
   queue, version claim and watcher, refusal when RCLC/SLC is loaded.
2. **SLC raider client** on the same window.
3. **Council voting view** (RCLC voting frame commands, SLC `vote`), if the user is on a council.
4. **Lead side** (start sessions, award): only if needed; it is most of both addons.
5. Manual sync (RCLC `RCLCs`, SLC `config_offer`).

## Testing

A raider client cannot be tested alone: it needs a lead running RCLC or SLC. Options: a second
account or a friend leading with RCLC `/rc test`, and an in-module "replay" that feeds a recorded
loot table through the decoder to check the window offline.

## Second pass (2026-12-17)

- Lead side, both protocols. Settings live in `lootCouncil.lead` with RCLC key names (buttons,
  responses, timeout, selfVote, multiVote, anonymousVoting, hideVotes, observe, rejectTrade, outOfRaid,
  autoGroupLoot, council, announceAward, sendHistory). Loot list (drop, own raid loot, RCLC "tradable"),
  Start / Add / End session, Award (right-click: Disenchant / Banking / Free), award announce, trade
  queue (2 h) with an "add to trade" prompt. The lead never passes group loot; it rolls Need.
- RCLC: mldb built against RCLC defaults with shortened keys, council as short GUIDs, lootTable /
  lt_add, offline_timer after 11 s, awarded, history (+ delete_history), session_end,
  MLdb_request / council_request / reconnect answers, trade_complete.
- RCLC sync (RCLCs): syncR -> syncAck / syncNack(type, reason) -> sync(type, data); types settings
  (an RCLC profile difference table, so imports start from RCLC defaults) and history (lootDB shape,
  merged by entry id). RCLC only accepts a sync while its sync window is open (/rc sync).
- SLC: framing, CBOR + Deflate, batch, run id stamping; hello / version / hello_digest /
  version_request; council (+config: responses, vote, noteMax, lootMaster) and council_sync_request;
  handling; run_start (plain and snapshot rows; deltas answered with a run_request), items_add,
  run_end, run_state, response, note, response_set, vote, award, unaward, item_remove. Lead:
  council broadcast, handling, run_start (timer clamped 30..180), items_add, award, run_end, plain
  run_start reply to run_request. Not done: rolls, sweep (no-answer marking), whispers, bags,
  BonusRoll coins, SLC history / config_offer sync, saved-run recovery deltas.

## Option parity (third pass, 2026-12-17: "match both addons 1:1")

Built in Modules/LootCouncilExtras.lua (plus hooks in Core / adapters / window), own code:
- Raider: auto pass trinkets (C_Item.GetItemSpecInfo vs my class's specs), weapons (equippable type +
  primary stat), shields, unknown appearances kept (autoPassTransmog / autoPassTransmogSource), hide in
  combat (minimizeInCombat), block trades during a session (blockTradesInVoting, CancelTrade), recent
  awards on candidate hover (moreInfo).
- Lead: usage always / ask / never (RCLC usage, SLC raid prompt; when both protocols could lead, Ask
  picks the protocol for the group, `LC.leadProtocol`, default `lead.protocol` first), button sets per item group
  (enabledButtons + typeButtons / typeResponses, sent in the mldb and as lootTable typeCode), whisper
  words per button + whisper answers ("help", "items", "<n> <word> [links]"; RCLC change_response,
  SLC whisper), editable award reasons (numAwardReasons / awardReasons with log flag), auto award and
  auto award BoE (first listed name present), award later (saved list on the Lead tab), ignore list,
  auto start (3 s after loot), auto end, sort items, announce items (announceText / announceItemString /
  channel), two award messages with channels and &p &i &r &l &n &o &m &s, random rolls (RCLC rrolls,
  SLC rolls) and roll requests (RCLC reset_rolls + reroll isRoll, SLC roll_ask; raiders answer with
  /roll -> roll / roll_own), print completed trades, SLC note length.
- History: prune after N days, attendance per boss kill (SLC encounter log / attendance), CSV and TSV
  export, filter on the History tab.
- Settings sync carries the rules in RCLC's key names (awardText as RCLC's 2-channel table, autoAwardTo as a
  name list), without the player's own preferences.

## Rule sets (2026-12-26, LootCouncilRules.lua)

How the addons store a sync themselves: RCLC writes the received keys into its current AceDB profile (profiles are
named and switched by hand); SLC has one set of settings, an accepted offer replaces its council and answers, and only
the council ranks are kept per guild. In both, raiders get the lead's rules live (mldb / council config) and don't save
them. Ours: named sets per protocol, one active each, received settings saved as a new set.

Manual checklist (needs a second player). All done except the SLC half, step 5 (2026-12-28):
1. After an update, both addons start with "My Rules" holding the old lead settings.
2. Edit a button with "Edit the Rules For" on one addon: the other addon's set doesn't change.
3. RCLC user (sync window open) sends settings: a new set appears, the active one is unchanged until "Yes".
4. Send an RCLC set to an RCLC user: buttons, council and award reasons match in their options.
5. SLC lead sends their config, and we send one back: council and answers match.
6. Window > Lead > Rule Set switches the set; it refuses while a session runs.
7. Sending an RCLC set prints "accepted", then "Sync done", and moves the player to Synced on the Sync tab.
8. Edit that set afterwards: the player moves to "Has an older version"; other group members stay under Not synced.

## SimpleLootCouncil extras (fourth pass, 2026-12-17)

Formats read from SLC 1.5.0 (Session.lua, StartRequest.lua, BagShare.lua, History.lua, BonusRoll.lua,
ConfigShare.lua, Attendance.lua, Trade.lua); code is ours.
- Answers' gear table (`g`): `tm` / `tb` (1.5.0) = tier pieces worn / in bags as bit masks (head 1, shoulder 2,
  chest 4, hands 8, legs 16), only for items of our class's set; `tierWorn` / `tierBags` in snapshot rows. Our
  window has no Tier column. New season: add its token and set ids to `TIER_SEASONS`. Numbers must be whole.
- sweep: the lead sends `{s = indices, j = 1, na = names without addon}` 10 + 0.5 x items seconds after
  run_start / items_add; ANNOUNCED rows become NOTHING or NO_ADDON. Raiders apply it.
- tradeable: raiders whisper `{link}` to the lead for loot they can trade (RCLC: `tradable` / `n_t`
  to the group); the lead adds it to the loot list. Trade time is read from the bag tooltip
  (BIND_TRADE_TIME_REMAINING).
- start_request / start_ack: lead option councilQueue (off / request / start), sent in the council
  config as startRequests / councilMayStartRuns. A council member's Start Session sends the request.
- bags / bags_request: lead option shareCouncilBags (config councilBags). Tradeable bag items are pushed
  on BAG_UPDATE_DELAYED (digest-checked), others' bags show on the Lead tab.
- history `{e = row}`: our RCLC-shape entry converted both ways (sent when sendHistory is on).
- coin: our BONUS_ROLL_RESULT is sent; the lead logs everyone's coins as "Bonus Roll" history.
- delivered / undelivered: sent after we trade an award (trade queue entries keep ses + runId).
- pull: attendance per boss sent by the lead (short GUIDs), stored by raiders with recordAttendance.
- config_offer: council (members, ranks, guild) and / or answers. Sent from the Sync tab or the window's Rule Set
  menu; a received offer asks first, then becomes a rule set. In a group SLC only takes it from the lead, a raid
  assistant or a council member.
- Recovery: run_request is answered with a snapshot (snapshotVersion 1, own row only for non-council);
  our own lead run is saved in E.global (slcRun) and restored within an hour; run_reply full copies
  from other raiders are used when nothing else came; run_state with an unknown id triggers run_request.
  Not done: delta answers (run_start dl), run_help / run_fill split recovery, item_gone, award_retract,
  owed_again, queue_drop (all optional for a client that never holds a split run).

Test Window: the TestAdapter is `isTest`: LC:LeadsSession is true and LC:Award marks the item and
prints, so the award menu and "Awarded" display can be checked without sending anything.

Still not done: RCLC skins (the user keeps the ElvUI style), RCLC "more info raids" filter.
