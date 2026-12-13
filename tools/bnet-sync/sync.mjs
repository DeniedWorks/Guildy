#!/usr/bin/env node
// Fills Guildy's SavedVariables with the guild members' data from the Battle.net profile API
// (WoW Forever): statistics, equipment, reputation counts, dungeon kills, profession ranks and talent points.
// Run it with the game closed; the game reads the file at its next start.
//
//   node --env-file=<file with BATTLENET_CLIENT_ID/SECRET> sync.mjs --sv <path to Guildy.lua> [--dry-run]
//
// Records are written the way Guildy writes data it read in the game (src "seen" / "relay"), with
// the character's last login as timestamp: newer data read in the game keeps winning, and Guildy
// shares the rest with the guild as usual.
import { readFileSync, writeFileSync, copyFileSync, readdirSync, unlinkSync, existsSync, mkdirSync } from 'node:fs'
import { basename, dirname, join } from 'node:path'
import { execFileSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import { parse, serialize, LuaTable } from './lua.mjs'
import * as log from './log.mjs'
import { pvpRankValues, PVP_RANK, gearValues, statValues, professions, updateStats, updateProfessions, nameBridge, apiLocale, wantNames, localize, translate, BOOK_SKILLS, EN_PROFESSIONS, nameKey, slugOf, guildSlug, toBytes, fromBytes, gearRecord, updateGear, enchantTexts, craftItems, talentRecord, talentTrees, classSpecs, staticNamespaceOf, updateTalents, talentNames, knownTreeNames, CLASS_FILES } from './map.mjs'

const args = process.argv.slice(2)
const flag = name => args.includes(name)
const option = name => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : undefined }

const SV = option('--sv') ?? process.env.GUILDY_SV
const OUT = option('--out') // write the result there instead of the game file (works while WoW runs)
const DRY = flag('--dry-run') || !!OUT
const REGION = option('--region') ?? process.env.BATTLENET_REGION ?? 'eu'
const NAMESPACE = `profile-${process.env.BATTLENET_NAMESPACE_FAMILY ?? 'forever'}-${REGION}`
const CONCURRENCY = 6
const BACKUPS_KEPT = 7
const MIN_LEVEL = 10 // the API has no profile below level 10

function die(msg) {
  log.error(msg)
  process.exit(1)
}

if (!SV) die('Pfad zu Guildy.lua fehlt (--sv oder GUILDY_SV).')
const { BATTLENET_CLIENT_ID: ID, BATTLENET_CLIENT_SECRET: SECRET } = process.env
if (!ID || !SECRET) die('BATTLENET_CLIENT_ID / BATTLENET_CLIENT_SECRET fehlen (--env-file=...).')

function gameRunning() {
  if (process.platform !== 'win32') return false
  try {
    const list = execFileSync('tasklist', ['/FO', 'CSV', '/NH'], { encoding: 'utf8' })
    // Wow.exe, WowClassic.exe, Wow-64.exe ... but not helpers like WowVoiceProxy.exe
    return /^"wow(?!voice)[^"]*\.exe"/im.test(list)
  } catch { return false }
}
if (!DRY && gameRunning()) die('WoW läuft noch. Das Spiel überschreibt die Datei beim Beenden – erst schließen.')

// --- API ---------------------------------------------------------------------------------------
async function token() {
  const r = await fetch(`https://oauth.battle.net/token`, {
    method: 'POST',
    headers: { Authorization: 'Basic ' + Buffer.from(`${ID}:${SECRET}`).toString('base64'),
      'Content-Type': 'application/x-www-form-urlencoded' },
    body: 'grant_type=client_credentials',
  })
  if (!r.ok) die(`Battle.net-Token: HTTP ${r.status}`)
  return (await r.json()).access_token
}

let accessToken
let requests = 0
async function api(path, locale = 'en_US', namespace = NAMESPACE) {
  for (let attempt = 0; ; attempt++) {
    requests++
    const r = await fetch(`https://${REGION}.api.blizzard.com${path}?namespace=${namespace}&locale=${locale}`,
      { headers: { Authorization: `Bearer ${accessToken}` } })
    if (r.ok) return r.json()
    if (r.status === 404 || r.status === 403) return null
    if ((r.status === 429 || r.status >= 500) && attempt < 3) {
      const wait = Number(r.headers.get('retry-after')) * 1000 || 1000 * 2 ** attempt
      await new Promise(res => setTimeout(res, wait))
      continue
    }
    throw new Error(`HTTP ${r.status} ${path}`)
  }
}

async function pool(items, worker) {
  let next = 0
  await Promise.all(Array.from({ length: Math.min(CONCURRENCY, items.length) }, async () => {
    while (next < items.length) {
      const item = items[next++]
      await worker(item)
    }
  }))
}

// --- run -------------------------------------------------------------------------------------
const text = readFileSync(SV, 'latin1')
const globals = parse(text)
const db = globals.get('GuildyDB')
if (!(db instanceof LuaTable) || !(db.get('guilds') instanceof LuaTable)) die('GuildyDB ohne Gilden – einmal mit Guildy einloggen.')
const own = new Set((db.get('ownChars') instanceof LuaTable ? db.get('ownChars').keys() : []).map(String))

// recipe books and specializations need the names Guildy saved in the client's language
const bridge = nameBridge(db)
// the equipment and talent trees in the client's language, so their texts can go into Guildy's caches
const CLIENT_LOCALE = typeof db.get('clientLocale') === 'string' ? db.get('clientLocale') : undefined
const PROF_LOCALE = apiLocale(bridge?.locale)
const started = Date.now()
log.title('Guildy · Battle.net-Abgleich')
log.row('Datei', SV)
log.row('Modus', DRY ? log.yellow('Probelauf – die Spieldatei bleibt unverändert') : 'schreibt in die Spieldatei')
log.row('Rezeptnamen', bridge ? `${bridge.locale} – Bücher und Spezialisierungen werden mitgeschrieben`
  : log.yellow('keine – einmal mit diesem Guildy einloggen, dann schreibt das Skript auch Bücher'))

// The profile API names recipes in English whatever locale is asked; its static recipe entries
// (/data/wow/recipe) honor the locale. Each recipe's name in the client's language is looked up once and
// kept in out/, since it never changes.
const NAMES_FILE = join(dirname(fileURLToPath(import.meta.url)), 'out', `recipe-names-${bridge?.locale ?? 'enUS'}.json`)
const recipeNames = new Map(existsSync(NAMES_FILE)
  ? Object.entries(JSON.parse(readFileSync(NAMES_FILE, 'utf8'))).map(([id, name]) => [Number(id), name]) : [])
const lookups = new Map()
let staticNamespace = null
let namesLooked = 0
function recipeName(id) {
  if (recipeNames.has(id)) return null
  if (!lookups.has(id)) {
    lookups.set(id, api(`/data/wow/recipe/${id}`, PROF_LOCALE, staticNamespace).then(body => {
      if (typeof body?.name === 'string') {
        recipeNames.set(id, body.name)
        namesLooked++
      }
    }))
  }
  return lookups.get(id)
}

// The item each recipe makes, for the names Guildy has to look for in the game: the item's use effect
// often bears the craft's name (bombs, target dummies, fireworks), and Guildy leaves that spell out.
// Kept in out/ like the names; 0 for a recipe that makes no item.
const ITEMS_FILE = join(dirname(NAMES_FILE), 'recipe-items.json')
const recipeItems = new Map(existsSync(ITEMS_FILE)
  ? Object.entries(JSON.parse(readFileSync(ITEMS_FILE, 'utf8'))).map(([id, item]) => [Number(id), item]) : [])
async function craftedItem(id) {
  if (!recipeItems.has(id) && staticNamespace) {
    const body = await api(`/data/wow/recipe/${id}`, PROF_LOCALE, staticNamespace)
    if (body) recipeItems.set(id, Number.isInteger(body.crafted_item?.id) ? body.crafted_item.id : 0)
  }
  return recipeItems.get(id) || null
}

// Each class's talent trees in tab order ([[specializationID, name], ...] from /data/wow/playable-class), in
// the client's language: the /specializations answer lists only the trees with points, and they are placed
// by ID. Looked up once per class and run, kept in out/ like the names.
const SPECS_LOCALE = apiLocale(CLIENT_LOCALE)
const SPECS_FILE = join(dirname(NAMES_FILE), `class-specs-${CLIENT_LOCALE ?? 'enUS'}.json`)
const classSpecCache = new Map(existsSync(SPECS_FILE)
  ? Object.entries(JSON.parse(readFileSync(SPECS_FILE, 'utf8'))).map(([id, specs]) => [Number(id), specs]) : [])
const specLookups = new Map()
function specsOfClass(classId) {
  if (classSpecCache.has(classId)) return Promise.resolve(classSpecCache.get(classId))
  if (!Number.isInteger(classId) || !staticNamespace) return Promise.resolve(null)
  if (!specLookups.has(classId)) {
    specLookups.set(classId, api(`/data/wow/playable-class/${classId}`, SPECS_LOCALE, staticNamespace)
      .then(body => {
        const specs = classSpecs(body)
        if (specs) classSpecCache.set(classId, specs)
        return specs
      }).catch(() => null))
  }
  return specLookups.get(classId)
}

// Item levels the /equipment answer leaves out (it does for some characters, seen 2026-12-08): looked up in
// the game version's static item data, else in Classic's (WoW Forever's own lacks many items; Classic's level
// can be one or two off, so it only stands in where the answer has none). Kept in out/, levels never change.
const LEVELS_FILE = join(dirname(NAMES_FILE), 'item-levels.json')
const itemLevels = new Map(existsSync(LEVELS_FILE)
  ? Object.entries(JSON.parse(readFileSync(LEVELS_FILE, 'utf8'))).map(([id, level]) => [Number(id), level]) : [])
const levelLookups = new Map()
let levelsLooked = 0
function itemLevel(id, namespace) {
  if (itemLevels.has(id)) return Promise.resolve(itemLevels.get(id))
  if (!levelLookups.has(id)) {
    levelLookups.set(id, (async () => {
      for (const ns of [namespace, `static-classic1x-${REGION}`]) {
        if (!ns) continue
        const level = (await api(`/data/wow/item/${id}`, 'en_US', ns).catch(() => null))?.level
        if (Number.isInteger(level) && level > 0) {
          itemLevels.set(id, level)
          levelsLooked++
          return level
        }
      }
      return null
    })())
  }
  return levelLookups.get(id)
}

// Gives each worn item without a level the looked-up one; true when any was missing
async function fillLevels(equipment) {
  const bare = (equipment?.equipped_items ?? []).filter(i => !((i?.level?.value ?? i?.item_level) > 0) && Number.isInteger(i?.item?.id))
  await Promise.all(bare.map(async i => {
    const level = await itemLevel(i.item.id, staticNamespaceOf(i.item))
    if (level) i.level = { value: level }
  }))
  return bare.length > 0
}

accessToken = await token()
const now = Math.floor(Date.now() / 1000)
const totals = { members: 0, added: 0, stats: 0, profs: 0, books: 0, partial: 0, left: 0, empty: [], bookCandidates: 0, gear: 0, talents: 0, ranks: 0, missing: [], failed: [], noLevel: [], filled: 0 }
const notes = [] // remarks found on the way, shown with the result
log.section('Gilden')
let rankShapeShown = false
const crafts = [] // [spellID, itemID] of the guild's books: what each recipe makes (GuildyDB.craftItems)
const unknownNames = new Map() // names no saved one matched -> a recipe ID: Guildy looks for them in the game

for (const guildKey of db.get('guilds').keys()) {
  const guild = db.get('guilds').get(guildKey)
  if (typeof guildKey !== 'string' || !(guild instanceof LuaTable)) continue
  const members = guild.table('members')
  const slugs = new Map()

  const roster = await api(`/data/wow/guild/${encodeURIComponent(guildSlug(guildKey))}/roster`)
  if (roster) {
    for (const { character: c } of roster.members ?? []) {
      if (!c?.name || (c.level ?? 0) < MIN_LEVEL) continue
      const name = [c.name, c.surname].filter(Boolean).join(' ')
      const key = nameKey(name)
      slugs.set(key, c.slug)
      if (!members.has(key) && !own.has(key)) {
        const m = new LuaTable()
        m.set('name', toBytes(name))
        m.set('profs', new LuaTable())
        members.set(key, m)
        totals.added++
      }
    }
  } else {
    notes.push(`${fromBytes(guildKey)}: kein Roster von der API, nur bekannte Mitglieder gelesen`)
  }

  const keys = members.keys().filter(k => typeof k === 'string' && !own.has(k))
  log.row(fromBytes(guildKey), keys.length, roster ? 'Mitglieder' : 'Mitglieder · kein Roster von der API')
  let read = 0
  if (keys.length) log.progress('lese', 0, keys.length)
  await pool(keys, async key => {
    const member = members.get(key)
    if (!(member instanceof LuaTable)) return
    const display = typeof member.get('name') === 'string' ? fromBytes(member.get('name')) : fromBytes(key)
    try { await readMember(key, member, display) } finally { log.progress('lese', ++read, keys.length) }
  })
  async function readMember(key, member, display) {
    const base = `/profile/wow/character/${encodeURIComponent(slugs.get(key) ?? slugOf(key))}`
    try {
      const profile = await api(base)
      if (!profile?.last_login_timestamp) { totals.missing.push(display); return }
      const ts = Math.min(now, Math.floor(profile.last_login_timestamp / 1000))
      // talent points per tree: one request more per character; an endpoint this game version lacks is skipped
      // the PvP rank: one request more, skipped quietly where the game version lacks it
      const [stats, equipment, profs, specs, pvp] = await Promise.all([
        api(`${base}/achievements/statistics`), api(`${base}/equipment`, apiLocale(CLIENT_LOCALE)), api(`${base}/professions`, PROF_LOCALE),
        api(`${base}/specializations`, apiLocale(CLIENT_LOCALE)).catch(() => null),
        api(`${base}/pvp-summary`).catch(() => null)])
      totals.members++
      if (specs) {
        staticNamespace ??= staticNamespaceOf(specs)
        const classId = profile.character_class?.id
        const classFile = CLASS_FILES[classId]
        const tabs = await specsOfClass(classId)
        // the names Guildy knows only stand in when the class's list could not be had
        const known = tabs ? null : knownTreeNames(db, classFile, CLIENT_LOCALE)
        if (updateTalents(guild, key, talentRecord(specs, ts, known, tabs))) totals.talents++
        const found = talentTrees(specs, known, tabs)
        if (found) talentNames(db, classFile, found.names, CLIENT_LOCALE)
      }
      const rank = pvpRankValues(pvp)
      if (rank[PVP_RANK]) totals.ranks++
      else if (pvp && !rankShapeShown) {
        // the field for the rank is not documented: show once what the response holds
        rankShapeShown = true
        notes.push(`/pvp-summary ohne erkannten Rang (${display}): ${Object.keys(pvp).filter(k => k !== '_links').join(', ')}`)
      }
      if (equipment && await fillLevels(equipment)) totals.filled++
      if (stats && updateStats(member, { ...statValues(stats), ...rank }, equipment ? gearValues(equipment) : {}, ts)) totals.stats++
      if (equipment) {
        // items whose level neither the answer nor the item data has: the item level stays as it was
        const worn = (equipment.equipped_items ?? []).filter(i => !['SHIRT', 'TABARD'].includes(i?.slot?.type))
        if (worn.length && worn.every(i => !((i.level?.value ?? i.item_level) > 0))) totals.noLevel.push(display)
        if (updateGear(guild, key, gearRecord(equipment, profile, ts))) totals.gear++
        enchantTexts(db, equipment, CLIENT_LOCALE)
      }
      if (profs) {
        const list = professions(profs)
        // the static namespace of this game version, from the profile's own links
        staticNamespace ??= JSON.stringify(profs).match(/data\/wow\/recipe\/\d+\?namespace=([\w.-]+)/)?.[1] ?? null
        for (const entry of list) {
          if (!entry.recipes) continue
          if (!bridge || !staticNamespace) {
            delete entry.recipes
            continue
          }
          await Promise.all(entry.recipes.map(r => recipeName(r.id)))
          const ids = entry.recipes.map(r => r.id)
          entry.recipes = localize(entry.recipes, recipeNames) ?? undefined
          // what each recipe makes, for every name that stands for exactly one spell of the game
          for (const [i, name] of (entry.recipes ?? []).entries()) {
            const spells = bridge.spells(name)
            if (spells.length !== 1) continue
            const item = await craftedItem(ids[i]).catch(() => null)
            if (item) crafts.push([spells[0], item])
          }
          if (!BOOK_SKILLS.has(entry.skillLine)) continue
          totals.bookCandidates++
          // missing: a recipe without a name in the client's language (null), an unknown name, or one
          // that stands for more spells than the book has of it
          entry.recipes?.forEach((name, i) => { if (name !== null && bridge.spells(name).length === 0) unknownNames.set(name, ids[i]) })
          const unknown = entry.recipes ? translate(entry.recipes, bridge).missing : 0
          if (unknown === 0) totals.books++
          else if (unknown < ids.length) {
            // written without the recipes it cannot translate, completed once Guildy has seen them
            totals.partial++
            totals.left += unknown
          } else totals.empty.push(`${display} (${EN_PROFESSIONS[entry.skillLine] ?? entry.skillLine}, ${ids.length} Rezepte)`)
        }
        if (updateProfessions(member, list, ts, bridge)) totals.profs++
      }
    } catch (e) {
      totals.failed.push(`${display} (${e.message})`)
    }
  }
}

craftItems(db, crafts)
const enchants = db.get('enchantText')?.get?.('names')?.keys?.().length ?? 0

log.section('Ergebnis', `${totals.members} Charaktere · ${requests} Anfragen · ${log.duration(Date.now() - started)}`)
log.row('Statistiken & Ausrüstung', totals.stats, 'aktualisiert')
log.row('Ausrüstung Stück für Stück', totals.gear, 'Charaktere')
if (totals.filled) log.row('Item-Level nachgeschlagen', totals.filled, `Charaktere, deren Ausrüstung ohne Level kam · ${levelsLooked} Gegenstände neu`)
log.row('Berufe', totals.profs, 'aktualisiert')
log.row('Talente', totals.talents, 'aktualisiert')
log.row('PvP-Rang', totals.ranks, `von ${totals.members} gefunden`)
log.row('Neu aus dem Roster', totals.added)
log.row('Verzauberungstexte', enchants)
log.row('Rezepte mit Gegenstand', new Set(crafts.map(c => c[0])).size)

if (bridge) {
  log.section('Rezeptbücher', `${namesLooked} Rezeptnamen neu nachgeschlagen`)
  log.row('vollständig', totals.books, `von ${totals.bookCandidates}`)
  log.row('ohne unbekannte Rezepte', totals.partial, `${totals.left} Rezepte ausgelassen · vollständig, sobald Guildy sie im Spiel kennt`)
}
// from the next login on Guildy saves the names this needs, and looks for those it never saw
const madeItems = new Map()
await pool([...unknownNames], async ([name, id]) => {
  const item = await craftedItem(id).catch(() => null)
  if (item) madeItems.set(name, item)
})
mkdirSync(dirname(NAMES_FILE), { recursive: true })
if (itemLevels.size) writeFileSync(LEVELS_FILE, JSON.stringify(Object.fromEntries(itemLevels)))
if (classSpecCache.size) writeFileSync(SPECS_FILE, JSON.stringify(Object.fromEntries(classSpecCache)))
if (bridge) {
  writeFileSync(NAMES_FILE, JSON.stringify(Object.fromEntries(recipeNames)))
  writeFileSync(ITEMS_FILE, JSON.stringify(Object.fromEntries(recipeItems)))
}
wantNames(db, [...unknownNames.keys()], bridge?.locale, madeItems)
if (bridge && unknownNames.size) log.row('unbekannte Rezeptnamen', unknownNames.size, 'Guildy sucht sie beim nächsten Login, der Lauf danach schreibt die Bücher')

if (totals.missing.length || totals.noLevel.length || totals.failed.length || totals.empty.length || notes.length) {
  log.section('Hinweise')
  log.warn('Kein API-Profil (umbenannt, gelöscht oder privat)', totals.missing)
  log.warn('Ausrüstung ohne Item-Level, auch nicht nachschlagbar – Item-Level bleibt wie es war', totals.noLevel)
  log.warn('Buch leer – kein Rezept übersetzbar', totals.empty)
  for (const line of notes) log.note(line)
  log.fail('Fehlgeschlagen', totals.failed)
}
const out = serialize(globals)
if (DRY) {
  const target = OUT ?? join(process.env.TEMP ?? dirname(SV), 'Guildy.bnet-dry-run.lua')
  writeFileSync(target, out, 'latin1')
  log.done('Probelauf fertig – Spieldatei nicht geändert.', `Ergebnis    ${target}`)
} else {
  if (gameRunning()) die('WoW wurde während des Laufs gestartet – nichts geschrieben.')
  const stamp = new Date().toISOString().replace(/[-:]/g, '').replace('T', '-').slice(0, 15)
  const backup = `${SV}.bnet-${stamp}.bak`
  copyFileSync(SV, backup)
  const prefix = `${basename(SV)}.bnet-`
  const old = readdirSync(dirname(SV)).filter(f => f.startsWith(prefix) && f.endsWith('.bak')).sort()
  for (const f of old.slice(0, Math.max(0, old.length - BACKUPS_KEPT))) unlinkSync(join(dirname(SV), f))
  writeFileSync(SV, out, 'latin1')
  log.done('Geschrieben.', `Sicherung   ${backup}`)
}
