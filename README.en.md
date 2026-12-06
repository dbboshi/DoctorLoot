# DoctorLoot — Loot Browser for Mythic+ and Raids

[简体中文](README.md) | **English**

> World of Warcraft Retail · 12.1.5 (Interface 120105) · version 2.6.4

DoctorLoot turns the in-game **Encounter Journal** into a searchable, one-window loot table for the
current season. It reads loot lists straight from your game client, caches them locally, and lets you
filter the whole season's gear by specialization, slot and stat in a single click — without alt-tabbing
to a database website or expanding eight dungeons and three raids by hand.

It adds no new game mechanics. What it removes is a chore the base game never really solved: looking
things up while everyone else is already standing at the keystone. Everything comes from the client
itself — **no network requests, no external data packs, no stale database**. When your game knows an
item exists, DoctorLoot knows it too.

---

## What you'll actually experience

### "Which dungeon drops the haste piece I need?"

You're two haste pieces from a breakpoint and you have one key left tonight. Open `/dl`, go to the
**Stats** tab, check Haste, and the window fills with every haste item from the season's eight Mythic+
dungeons and three raids. Each row carries its dungeon and boss name, so you can choose the key you
actually want to run instead of gambling. The slot sidebar narrows it to trinkets if that is all you
are missing. In the base game the same question means opening the journal, expanding each boss one at
a time, and sorting the results in your head.

### "My other spec gets different loot from me"

You play a Druid — Guardian for Mythic+, Restoration for raids. The game's own "can equip" check treats
both as leather wearers, so it cannot tell you what the journal actually gives each of them. DoctorLoot
records the journal's loot list *for every spec* as a local bitmask. Switch the dropdown from Guardian
to Restoration and the whole window re-filters to a different set of items. You stop guessing whether a
trinket is worth a bonus roll for your healing spec, and you stop keeping a wiki tab open to answer it.

### "Someone looted what I need, and I almost missed it"

Right-click any item row to add it to your watchlist. When a party member loots a watched item,
DoctorLoot whispers them automatically asking for a trade, with a 60-second per-player cooldown so it
never turns into spam. You don't have to watch the loot feed mid-pull, and you don't have to type a
whisper five minutes later after forgetting who won it. Loot the item yourself and it drops off the
list automatically. The whole behavior can be switched off on the Watchlist tab.

### "Which items have I already spent a bonus roll on?"

Bonus rolls draw from a **pool**: one per dungeon or raid boss, each item rollable once, with the game
resetting the pool when it empties. The client does not show you that pool's state after you log out.
DoctorLoot does. Every item obtained from a bonus roll gets a small dice badge on its icon, and rows
show which items in the pool are already spent. Ctrl + right-click marks one manually if you missed the
result, and `/dl roll import` backfills the history from SimulationCraft. You stop spending currency
on a pool you have already emptied.

### "Where is this boss's tier piece?"

In 12.x, tier sets drop as **tokens**, not armor pieces — a currency-like item exchanged for a specific
slot, plus a material-type curio from the final boss. Because those items are not equipment, ordinary
loot browsers skip them entirely and the Stats tab shows nothing. DoctorLoot collects them on the Raid
tab, labels them "tier token", and infers armor type and slot from the name, so a row effectively reads
"this boss drops the hand token". You know what a boss is worth before you pull it.

### "Why is this boss list in the wrong order?"

Bosses appear in the order the Encounter Journal displays them, not sorted by internal encounter ID.
On raids where the two disagree, the list still matches what you see in game.

---

## Why this is different from looking it up online

- **Client-authoritative.** Data comes from the game you are running. No third-party database to go
  stale after a patch, no network call to fail while you are in a dungeon queue.
- **Instant filtering.** After the one-time scan caches the season, every filter is a local table
  lookup: no page loads, no spinners, no waiting on someone else's server.
- **One window, five views.** Stats, Dungeon, Raid, Watchlist and Settings share the same class/spec
  selection, so changing spec re-filters every view at once.
- **State you cannot otherwise see together.** Ownership checkmarks, bonus-roll dice badges and the
  source boss all sit on the same row as the item name.

Bottom line: DoctorLoot does not change how you play. It removes the part where you stop playing to
look things up.

---

## Features

### Three browsing tabs

| Tab | Contents |
| --- | --- |
| **Stats** | Filter by Crit / Haste / Mastery / Versatility across all instances — "I want to stack haste, which items can I farm?" |
| **Dungeon** | First entry "All Dungeons" filters the whole season at once; otherwise grouped by dungeon → boss with a slot sidebar |
| **Raid** | Grouped by raid → boss, in the same order as the Encounter Journal |

All three tabs share the **class / specialization** dropdowns in the top-right corner; changing them
re-filters immediately.

### Spec filtering (mirrors the Encounter Journal)

Spec eligibility is *not* guessed from armor type plus primary stat. That heuristic can never separate
specs that share a primary stat (Guardian and Feral are both Agility; all three Mage specs are Intellect).
Instead, the addon **records the journal's loot list for every spec**, packs the result into a bitmask
stored locally (`db.specLoot.bits`), and only does a table lookup at runtime — **the journal is never
touched while you play**.

As a consequence the list matches what the in-game journal shows for the selected spec. The flip side:
**specs that share a primary stat genuinely have identical loot lists, so seeing no change after
switching is expected.**

### Watchlist

- **Right-click** any item row to add or remove it from the watchlist;
- When a party member loots a watched item, DoctorLoot **whispers them automatically** asking for a trade
  (once per player per item per 60 seconds; can be switched off on the Watchlist tab);
- Looting a watched item yourself removes it from the list automatically;
- The watchlist is grouped and collapsible by dungeon, so you can see at a glance what is still missing.

### Bonus roll tracking

Bonus rolls are drawn **from a pool**: each Mythic+ dungeon and each raid boss has its own pool, every
item in a pool can be rolled once, and the game resets the pool when it is exhausted. DoctorLoot therefore
records *which items in the pool have already been obtained*:

- Recorded automatically the moment a roll resolves (only from the game's own `BONUS_ROLL_RESULT` event — nothing is guessed);
- Items obtained via a bonus roll get a **dice badge** in the bottom-left of the icon;
- **Ctrl + Right-click** to add or remove a record manually (for anything missed);
- With SimulationCraft installed, `/dl roll import` restores history from its saved variables.

### Extras

- Minimap button and AddonCompartment button (both can be hidden);
- Configurable **open/close hotkey** (single key or key combination);
- Checkmark on items you already own (on by default, toggleable in settings).

---

## Installation

1. Close the game;
2. Copy the whole `DoctorLoot` folder into:
   ```
   World of Warcraft\_retail_\Interface\AddOns\DoctorLoot\
   ```
   Make sure `DoctorLoot.toc` sits directly in that folder — **do not nest another folder with the same name**;
3. Start the game and confirm the addon is enabled in the AddOns list on the character screen.

No library dependencies.

---

## Usage

Type `/dl` in game to open the main window, or click the minimap button.

### Mouse

| Action | Effect |
| --- | --- |
| Hover | Full item tooltip (watch state, bonus-roll state, roll-mark hint) |
| **Shift + Left-click** | Insert the item link into chat |
| **Ctrl + Left-click** | Dress up (preview) |
| **Right-click** | Add to / remove from the watchlist |
| **Ctrl + Right-click** | Toggle the "obtained via bonus roll" mark |

### Interface language

Two buttons in the **top title bar**, immediately to the left of the class/spec selector, switch
between **中文 / EN** with one click, and it applies immediately - no reload (hover them for a
tooltip). The choice is stored per character; if you never pick one, the addon follows your game
client's language. Slash shortcuts: `/dl zh` and `/dl en`.

One boundary is worth spelling out: **the addon's own text** (tabs, labels, tooltips, settings, chat
output) follows this switch. **Item, dungeon and boss names** come from the game client and follow the
game's own language - on a Chinese client with the English UI, item names stay Chinese. That is not
laziness; the client only ships names in one language.

### Commands

| Command | Description |
| --- | --- |
| `/dl` | Open or close the main window |
| `/dl raid` | Jump straight to the Raid tab |
| `/dl watch` | Open the watchlist |
| `/dl settings` | Open the settings tab |
| `/dl reload` | Re-scan this season's loot data (dungeons + raids) |
| `/dl spec` | Rebuild the per-spec loot marks from the Encounter Journal |
| `/dl roll` | Print the bonus roll history |
| `/dl roll import` | Import bonus roll history from SimulationCraft |
| `/dl zh` | Switch the interface to Chinese |
| `/dl en` | Switch the interface to English |
| `/dl icon` | Show / hide the minimap button |
| `/dl test` | Test mode: prints detailed info for any loot event |
| `/dl debug` | Print instance lists, scan results and boss order (troubleshooting) |
| `/dl help` | Command help |

---

## About the data

- **Scope**: the current season's Mythic+ dungeons plus the current tier's raids. The dungeon list follows
  **the challenge-mode season table**, so a season rotation or a newly added dungeon is picked up automatically;
  the `SEASON_DUNGEONS` / `CURRENT_RAIDS` whitelists at the top of `Data.lua` only fix the display order and act
  as a fallback, and raids are additionally extended with any raid newer than the whitelist. When a patch adds
  an instance, one "Refresh loot data" is enough — no addon update required.
- **When it scans**: every scan records the **addon version, game version and build number** it was taken with.
  After an addon update, a game patch or a first install, the data is re-scanned once at login (the old data is
  shown until the new scan lands, so the list is never empty). You can also force a resync with
  "Refresh loot data" in settings.
- **Language**: the scan result also records the **client language** it was captured in. Stored
  dungeon/boss/item names are a snapshot in that language, so logging in after a client language change
  triggers one automatic re-scan instead of showing a mix of two languages. What you see on screen is
  always fetched from the client in its current language; the stored names are only a fallback.
- **Saved variables**: loot data lives in the **account-wide** save (`DoctorLootSharedDB`) — any character scans
  once and every other character on the account reads the same pool, so nothing is duplicated per character.
  Roll-currency records, owned-item history, the watchlist and settings stay in the **per-character** save
  (`DoctorLootDB`) and never leak between characters.
- **Tier sets**: in 12.x, tier sets drop as **tokens** (currency-like "Venomwoven Idol" style items, plus the
  final boss's material-type curio), not as armor pieces. They are not equipment, so DoctorLoot collects them
  separately on the Raid tab and labels them "tier token", inferring armor type from the name prefix and slot
  from the suffix. Tokens themselves have no stats and never appear on the Stats tab. The **finished set pieces**
  you get in exchange (head/shoulder/chest/hands/legs, one set per class) are not listed in the Encounter
  Journal at all; DoctorLoot adds them by item ID under the boss that drops the matching token, so their
  stats are searchable on the Stats tab too. On the Raid tab each boss gets its own group header, then its real
  drops (tokens included), then these exchange-only pieces last — each piece carries a yellow "Tier · exchange"
  tag at the right end of its second line, so it is obvious at a glance, and no divider lines are used any more.
  Pieces are class-filtered, so only your current class's set is shown.
- **Boss order**: taken from the journal's enumeration index (the order the Encounter Journal displays),
  not from `journalEncounterID`.
- **Stats / item level**: a snapshot taken at scan time; anything not yet cached by the client is filled in
  after login. The client reports tier set pieces at their base item level (219); DoctorLoot converts them to
  the **Myth 6/6 (334)** values, so the tooltip preview and the Stats tab show max-level numbers.

---

## FAQ

**The list is empty, or only partially filled**
Run `/dl reload` to rebuild. If it is still wrong, run `/dl debug` — it prints how many bosses and items were
read per instance, plus the raid boss order. Include that output in an issue.

**Switching specs does not change the list**
If the specs share a primary stat (e.g. all three Mage specs), the journal itself has no difference — this is
expected. If they differ in primary stat and nothing changes, run `/dl spec` to rebuild the spec marks. When
the addon's own sanity checks decide the data is unreliable, it falls back to primary-stat inference and says
so in chat.

**Tier pieces show as "tier token" with no stats on the Raid tab**
The token itself has no stats; it only tells you which set slot that boss drops. Under the same boss
you will also find the **finished pieces** (named set armor, one per class) with real stats and item level —
those are searchable on the Stats tab as well.

**Data is wrong after a game patch**
Major patches change instance, boss and item IDs. Update the whitelists at the top of `Data.lua`, then run
`/dl reload`. There is a fallback: if the whitelist matches nothing, the addon reverts to enumerating the
current expansion instead of showing nothing at all.

---

## File layout

```
DoctorLoot/
├── DoctorLoot.toc        Addon manifest (load order)
├── Locale/enUS.lua       English strings (master table; missing keys fall back here)
├── Locale/zhCN.lua       Simplified Chinese strings
├── Locale/init.lua       Localization engine (runtime language switching)
├── Core.lua              Bootstrap, saved-variable defaults, slash commands, helpers
├── ItemDB.lua            Item stats, class/spec rules, pool compaction and caching
├── Data.lua              Journal scanning, scope whitelists, filtering, auto-fill
├── SpecLoot.lua          Per-spec loot marks copied from the Encounter Journal
├── UI.lua                Main frame, tabs, class/spec dropdowns, item rows
├── BrowseByStats.lua     Stats tab
├── BrowseByDungeon.lua   Dungeon tab
├── BrowseByRaid.lua      Raid tab (lazy loading + boss order)
├── Watchlist.lua         Watchlist
├── RollHistory.lua       Bonus roll pool tracking
├── LootMonitor.lua       Loot events and auto-whisper
├── MinimapButton.lua     Minimap button
├── Settings.lua          Settings tab
├── Locale/zhCN.lua       Simplified Chinese strings
└── CHANGELOG.md          Changelog (ignored by .gitignore, not tracked)
```

---

## Credits

Inspired by the discontinued **LifaMpLoop** addon; the data layer and UI were rewritten on top of it.

Author: 大饼博士 · <https://github.com/dbboshi/DoctorLoot>
 