# bnet-sync

Fills Guildy's SavedVariables with the guild members' data from the Battle.net profile API
(WoW Forever, `profile-forever-eu`). Run it by hand on your own PC with the game closed. Guildy reads
the file at the next start. It is a personal tool and is not part of the addon package (`.pkgmeta`
ignores `tools/`).

## Running it

1. Copy `sync.example.cmd` to `sync.cmd`. Git ignores the copy.
2. In `sync.cmd`, set `ENV_FILE` to a file that holds `BATTLENET_CLIENT_ID` and
   `BATTLENET_CLIENT_SECRET`. Raidy's `.env.local` works. Also set `GUILDY_SV` to the account's
   `SavedVariables\Guildy.lua`.
3. Close WoW and double-click `sync.cmd`. Pass `--dry-run` to write the result to
   `%TEMP%\Guildy.bnet-dry-run.lua` instead of the game file.

`--out <file>` writes the result to that file and leaves the game file alone. This works while WoW
is running, but the result is based on the file as it was before the session: copying it over the
game file after logging out would lose what Guildy saved in that session. Run the script again
instead.

Without `--out`, the script stops if WoW is running, because the game overwrites the file when it exits. Before
writing, it saves a backup next to the file as `Guildy.lua.bnet-<time>.bak` and keeps the last 7.

## What it writes

The script reads every guild in GuildyDB. For each one it fetches the roster from the API: members
at level 10 or above are added, and lower levels are skipped because the API has no profile for
them. Your own characters (`ownChars`) are skipped. Each character costs 6 requests: profile,
`/achievements/statistics`, `/equipment`, `/professions`, `/specializations` and `/pvp-summary` (the
last two skipped quietly where the game version lacks them).

| Guildy | From the API |
|---|---|
| `stats.v`: Blizzard statistics (kills, deaths, quests, dungeon end bosses, reputation counts 931/1466/529/378/377, …) | `/achievements/statistics` |
| `stats.v`: equipment (item level, quality counts, quality per slot, the `Stats.GEAR` IDs) | `/equipment`, computed like `Stats.ReadGear`. Since about 2026-11-28 the answer leaves out the items' `level` for some characters; those levels are looked up in `/data/wow/item/{id}` (the game version's static namespace, else `static-classic1x`, whose level can be one or two off), cached in `out/item-levels.json`. An item whose level cannot be found is left out of the average; with none, the stored item level stays (never 0), and a run of the same login fills in one the record lacks |
| `stats.v[9800002]`: the PvP rank as rank + 1 (`Stats.PVP_RANK`, 1 = civilian .. 15 = rank 14); a run without it keeps the stored rank | `/pvp-summary` `honor_level`, which on Forever is the rank (Blizzard's inspect window and scoreboard read it so). The field is not documented: `pvp_rank`, `honor_rank` and `rank` are tried too, and when none holds a rank the script prints the response's fields once. The summary line says for how many characters a rank was found |
| `gear[nameKey]`: the gear item by item (item ID, enchant ID, item level, quality; race and gender for the model), `src = "api"` | `/equipment` and the profile; the suffix ID stays 0 (not found in the response), so each item also gets `st`, its stats as the response lists them (random suffix included) in the client's `ITEM_MOD_*_SHORT` keys, which Guildy takes for the worn item |
| `talents[nameKey]`: the talent points per tree (`trees = { p1, p2, p3 }`, tab order), `src = "api"`; `talentNames`: the trees' names per class in the client's language | `/specializations` (asked in `clientLocale`): the active (`is_active`) `specialization_groups[]` entry, its `specializations[]` `spent_points` (else the sum of `talents[].talent_rank`). Only trees with points are listed (live, 2026-11-13: a 7/31/0 druid gives 574 and 134, restoration is missing), so each is placed by `specialization.id` in the class's tab order from `/data/wow/playable-class/{classId}` (static namespace, one request per class, cached in `out/class-specs-<locale>.json`); a missing tree counts 0. Only when that list cannot be had are the trees placed by the names Guildy knows |
| `enchantText`: the enchant texts in the client's language, the part after the first ": " | `/equipment` `enchantments[].display_string`, asked in `clientLocale` |
| `craftItems`: what each recipe of the guild's books makes, for names the bridge turns into exactly one spell | the static recipe entries (`crafted_item`), cached in `out/recipe-items.json` |
| `profs[skillLine]`: rank and max | `/professions` |

Records look like data that Guildy itself read in the game. Statistics carry `src = "seen"`,
professions carry `src = "relay"`, and the timestamp is the character's last login. Data read in the
game after that login keeps winning, and Guildy shares everything with the guild as usual.

| `profs[skillLine].recipes`: the recipe book as spell IDs | `/professions` `known_recipes`, through the name bridge |
| `profs[skillLine].spec`: the specialization (`src = "api"`) | `/professions` `specialization` |

**Recipe books and specializations need the name bridge.** The API numbers recipes differently from
the game; the name is what both share. Guildy saves the names of every recipe it has seen, and of the
specializations, in the client's language (`GuildyDB.recipeNames`). It does so only once this script
has run (it sets `settings.recipeNames`), so the first run writes ranks, and the run after the next
login writes books too.

The profile API names recipes in English whatever locale is asked (found 2026-11-13: not one German
book matched). Its static recipe entries (`/data/wow/recipe/{id}`) do honor the locale, so the script
looks up each recipe's name in the client's language there, once: the names are kept in
`out/recipe-names-<locale>.json` (git ignores `out/`) and only new recipes are asked for. Checked on
2026-11-13: "Kräutergebackenes Ei" and "Magentafarbener Farbstoff" came back exactly as the game names
them, and one run took the guild from 66 books to 199. At the end the script says how many books it
could translate.

A recipe whose name Guildy has never seen in any book cannot be translated at first. The script hands
these names to Guildy (`GuildyDB.wantedNames`); at the next login Guildy looks for each among the
game's spells where crafts lie (IDs 1–60000 and Forever's own 1200000–1400000, a few thousand a frame)
and keeps every name that belongs to exactly one spell. Many crafts are named like their item's use
effect: "Große Kupferbombe" is both the craft (3937) and what the bomb casts (4065), and the same goes
for target dummies, fireworks and the like (2026-11-13: all nine names Lucky Striker's engineering
lacked). The script therefore hands over the item each recipe makes (`wantedNames.items`, from
`/data/wow/recipe/{id}` `crafted_item`, kept in `out/recipe-items.json`), and Guildy leaves that
item's use spell out of the candidates. A name still shared by several spells is left out rather than
guessed. The run after that login writes those books. (2026-11-13: 116 names handed over.)

A book that still lacks recipes after that is written without them, marked `partial = <how many
are missing>`: a name Guildy never saw, and one that stands for more spells than the book has of it
(Forever has a few crafts twice, "Strahlende Handschuhe" 16654 and 1257478), are left out rather than
guessed. Until 2026-12-13 a book that lacked more than three recipes was not written at all. A partial
book never replaces a list without the mark; a newer reading replaces a partial one, and the next run
completes it as soon as Guildy has seen the missing recipes once (checked 2026-11-13: 189 complete
and 49 partial books, 242 of 250 in the crafting professions). Only a book of which not one recipe
can be translated stays unwritten; the script lists those under "Hinweise". A book read in the game after the member's last login
is never replaced. Mining gets its smelting book; the API also lists Mining's own ranks among its
recipes, which no book in the game contains, so the script drops recipes named like their profession.
Herbalism, skinning and fishing get no list. Specializations follow the game's rules (`Core/Specs.lua`): the API replaces one
inferred from a book, but not one the game itself reported later; "no specialization" from the API
revokes one.

The API has gaps:

- It returns only part of the statistics, and none of the gold statistics. Stored values that the
  API leaves out are kept, and API values replace only the ones it returns.
- A recipe whose name Guildy has never seen cannot be translated; the book is written without it
  until Guildy has seen it once, in any member's book.
- A member whose first record comes from the API has no gold values until Guildy reads them in the
  game.

## Talent tree names

`tree-names.mjs` writes `Core/TalentTreeNames.lua`, which ships with the addon: each class's three
talent trees in tab order, their specialization IDs and their names in deDE, enUS, frFR, esES, ruRU, ptBR and
koKR, from `/data/wow/playable-class/{classId}` in the static namespace. Run it again when the game
version changes, with the new namespace:

```bash
node --env-file=<file with BATTLENET_CLIENT_ID/SECRET> tools/bnet-sync/tree-names.mjs [--namespace static-...-forever-eu]
```

## Tests

```bash
node --test "tools/bnet-sync/*.test.mjs"
```

`GUILDY_SV=<path to Guildy.lua>` adds a round trip of the real file.
