local T = ...
local ns = T.pureNs()
local News = ns.News

local NOW = 1800000000 -- a multiple of 600: NOW - 1 is the last second of a loot bucket
local DAY = 86400

local function Count(book)
  local n = 0
  for _ in pairs(book) do n = n + 1 end
  return n
end

local function Only(book)
  local _, entry = next(book)
  return entry
end

local function Loot(fields)
  local entry = { k = "loot", p = "Alva Abendrot", at = NOW, i = 19019, q = 4, z = "Geschmolzener Kern",
    w = { "Pell Quellgrund" } }
  for key, value in pairs(fields or {}) do entry[key] = value end
  return entry
end

T.describe("News store", function()
  T.it("keeps one loot entry for a drop seen by two users across a bucket boundary", function()
    local book = {}
    T.truthy(News.Add(book, Loot({ at = NOW - 1, q = 5 }), NOW), "first add")
    local _, changed = News.Add(book, Loot({ at = NOW + 2, q = 5, w = { "Ylva Sturmwind" } }), NOW + 2)
    T.eq(changed, true)
    T.eq(Count(book), 1)
    local entry = Only(book)
    T.eq(entry.at, NOW - 1)
    T.eq(entry.w, { "Pell Quellgrund", "Ylva Sturmwind" })
    local _, again = News.Add(book, Loot({ at = NOW + 3, q = 5, w = { "ylva sturmwind" } }), NOW + 3)
    T.eq(again, false)
    T.eq(Count(book), 1)
  end)

  T.it("keeps two drops of the same item eleven minutes apart", function()
    local book = {}
    News.Add(book, Loot({ at = NOW }), NOW + 700)
    News.Add(book, Loot({ at = NOW + 660 }), NOW + 700)
    T.eq(Count(book), 2)
  end)

  T.it("keeps legacy once per member and day, level once per member", function()
    local book = {}
    News.Add(book, { k = "legacy", p = "Alva Abendrot", at = NOW + 10, i = 61504 }, NOW + 100)
    News.Add(book, { k = "legacy", p = "Alva Abendrot", at = NOW + 50, i = 61504, w = { "Pell Quellgrund" } }, NOW + 100)
    T.eq(Count(book), 1)
    News.Add(book, { k = "level", p = "Alva Abendrot", at = NOW - 7 * DAY, i = 60 }, NOW)
    News.Add(book, { k = "level", p = "Alva Abendrot", at = NOW, i = 60 }, NOW)
    T.eq(Count(book), 2)
  end)

  T.it("drops what it cannot trust", function()
    local bad = {
      Loot({ k = "toy" }), Loot({ at = NOW + 3601 }), Loot({ at = NOW - 31 * DAY }), Loot({ p = "Alva |cffAbendrot" }),
      Loot({ p = string.rep("a", 65) }), Loot({ q = 3 }), Loot({ i = 0 }), Loot({ i = 1.5 }), Loot({ z = "Kern|r" }),
      { k = "level", p = "Alva Abendrot", at = NOW, i = 300 }, Loot({ p = 42 }), Loot({ at = "x" }), "nope",
    }
    for n, entry in ipairs(bad) do
      local book = {}
      T.eq(News.Add(book, entry, NOW), nil, "bad entry " .. n)
      T.eq(Count(book), 0, "bad entry " .. n)
    end
    local book = {}
    T.truthy(News.Add(book, Loot({ q = 2, m = true }), NOW), "a green mount stays")
    local many = {}
    for n = 1, 10 do many[n] = "Zeuge Nummer" .. string.char(64 + n) end
    local entry = News.Add({}, Loot({ w = many }), NOW)
    T.eq(#entry.w, 5)
    T.eq(entry.w[1], many[1])
  end)

  T.it("looks at 2000 entries of a list and keeps 400", function()
    local list = {}
    for n = 1, 5000 do list[n] = Loot({ i = n, at = NOW - n }) end
    local book = {}
    T.eq(News.Apply(book, list, NOW), true)
    T.eq(Count(book), 400)
    T.eq(News.Apply(book, "nope", NOW), false)
  end)

  T.it("prunes to 30 days and 400 entries, oldest first", function()
    local book = {}
    for n = 1, 410 do News.Add(book, Loot({ i = n, at = NOW - n * 60 }), NOW) end
    T.eq(Count(book), 400)
    local oldest = math.huge
    for _, entry in pairs(book) do oldest = math.min(oldest, entry.at) end
    T.eq(oldest, NOW - 400 * 60)
    local old = {}
    News.Add(old, Loot({ at = NOW - 29 * DAY }), NOW)
    News.Prune(old, NOW + 2 * DAY)
    T.eq(Count(old), 0)
  end)

  T.it("changes the digest when a witness is merged; Ahead and Differs as the blacklist", function()
    local book = {}
    News.Add(book, Loot(), NOW)
    local before = News.Digest(book)
    News.Add(book, Loot({ w = { "Ylva Sturmwind" } }), NOW)
    local after = News.Digest(book)
    T.eq(after.n, 1)
    T.eq(after.m, NOW)
    T.eq(News.Differs(before, after), true)
    T.eq(News.Differs(after, { n = after.n, m = after.m, s = after.s }), false)
    T.eq(News.Differs(after, nil), true)
    T.eq(News.Ahead({ n = 2, m = 5, s = 1 }, { n = 1, m = 5, s = 9 }), true)
    T.eq(News.Ahead({ n = 1, m = 4, s = 0 }, { n = 9, m = 5, s = 0 }), false)
    T.eq(News.Digest(nil), { n = 0, m = 0, s = 0, z = 0 })
  end)

  T.it("bridges the raids' names across languages: Onyxia by its known ID, the Barrow Deeps by any one name", function()
    local book = {}
    News.Add(book, Loot({ i = 101, at = NOW, z = "Onyxia's Lair" }), NOW + 3600)
    News.Add(book, Loot({ i = 102, at = NOW + 600, z = "Onyxias Hort" }), NOW + 3600)
    News.Add(book, Loot({ i = 103, at = NOW + 1200, z = "The Barrow Deeps" }), NOW + 3600)
    News.Add(book, Loot({ i = 104, at = NOW + 1800, z = "Die Tiefengrabhügel" }), NOW + 3600)
    T.eq(News.Repair(book), 2) -- (the Barrow Deeps wait for an ID)
    T.eq(News.Repair(book, nil, { ["Die Tiefengrabhügel"] = 2950 }), 2)
    local byItem = {}
    for _, e in pairs(book) do byItem[e.i] = e.zi end
    T.eq(byItem, { [101] = 249, [102] = 249, [103] = 2950, [104] = 2950 })
  end)

  T.it("offers a store with more instance IDs to one that is otherwise the same, not to an older version", function()
    local book = {}
    News.Add(book, Loot({ z = "Molten Core" }), NOW)
    local old = News.Digest(book)
    T.eq(old.z, 0)
    News.Repair(book, nil, { ["Molten Core"] = 409 })
    local repaired = News.Digest(book)
    T.eq({ repaired.n, repaired.m, repaired.s, repaired.z }, { old.n, old.m, old.s, 1 })
    T.eq(News.Differs(repaired, old), true)
    T.eq(News.Ahead(repaired, old), true)
    T.eq(News.Ahead(old, repaired), false)
    -- a Guildy before it sends no z: nothing to offer when the rest is the same
    T.eq(News.Differs(repaired, { n = old.n, m = old.m, s = old.s }), false)
    -- otherwise the times decide, as before
    T.eq(News.Ahead({ n = 1, m = 4, s = 0, z = 9 }, { n = 9, m = 5, s = 0, z = 0 }), false)
  end)

  T.it("wires 20 entries a message and takes them back", function()
    local book = {}
    for n = 1, 45 do News.Add(book, Loot({ i = n, at = NOW - n }), NOW) end
    local wire = News.Wire(book)
    T.eq(#wire, 3)
    T.eq({ #wire[1], #wire[2], #wire[3] }, { 20, 20, 5 })
    local copy = {}
    for _, list in ipairs(wire) do News.Apply(copy, list, NOW) end
    T.eq(News.Digest(copy), News.Digest(book))
  end)

  T.it("counts distinct witnesses", function()
    local book = {}
    News.Add(book, Loot({ w = { "Pell Quellgrund" } }), NOW)
    News.Add(book, Loot({ i = 2, w = { "pell quellgrund", "Ylva Sturmwind" } }), NOW)
    T.eq(News.SharedBy(book), 2)
  end)

  T.it("lists entries newest first", function()
    local book = {}
    News.Add(book, Loot({ i = 1, at = NOW - 100 }), NOW)
    News.Add(book, Loot({ i = 2, at = NOW }), NOW)
    local list = News.Sorted(book)
    T.eq({ list[1].i, list[2].i }, { 2, 1 })
  end)
end)

local F = { item = "%s bekommt Beute: %s.", multiple = "%s erhält Beute: %sx%d.", self = "Ihr erhaltet Beute: %s.",
  selfMultiple = "Ihr erhaltet Beute: %sx%d." }
local EPIC = "|cffa335ee|Hitem:19019::::::::60:::::|h[Donnerzorn]|h|r"

T.describe("News loot lines", function()
  T.it("reads another member's loot", function()
    T.eq(News.ParseLoot("Alva Abendrot bekommt Beute: " .. EPIC .. ".", F),
      { self = false, name = "Alva Abendrot", link = EPIC, count = 1 })
  end)

  T.it("reads a stack", function()
    local loot = News.ParseLoot("Alva Abendrot erhält Beute: " .. EPIC .. "x4.", F)
    T.eq(loot.count, 4)
    T.eq(loot.link, EPIC)
    T.eq(loot.name, "Alva Abendrot")
  end)

  T.it("reads own loot with and without the final period", function()
    local want = { self = true, link = EPIC, count = 1 }
    T.eq(News.ParseLoot("Ihr erhaltet Beute: " .. EPIC, F), want)
    T.eq(News.ParseLoot("Ihr erhaltet Beute: " .. EPIC .. ".", F), want)
    local bare = { self = "Ihr erhaltet Beute: %s", selfMultiple = "Ihr erhaltet Beute: %sx%d" }
    T.eq(News.ParseLoot("Ihr erhaltet Beute: " .. EPIC .. ".", bare), want)
    T.eq(News.ParseLoot("Ihr erhaltet Beute: " .. EPIC .. "x2", bare).count, 2)
  end)

  T.it("takes a format with numbered arguments", function()
    local loot = News.ParseLoot(EPIC .. " für Alva Abendrot.", { item = "%2$s für %1$s." })
    T.eq(loot.name, "Alva Abendrot")
    T.eq(loot.link, EPIC)
  end)

  T.it("ignores other lines", function()
    T.eq(News.ParseLoot("Euer Anteil an der Beute ist 2 Silber.", F), nil)
    T.eq(News.ParseLoot(nil, F), nil)
    T.eq(News.ParseLoot("Alva Abendrot bekommt Beute: " .. EPIC .. ".", {}), nil)
  end)

  T.it("reads item ID, quality and name from the link", function()
    T.eq({ News.LinkInfo(EPIC) }, { 19019, 4, "Donnerzorn" })
    T.eq(select(2, News.LinkInfo("|cFFFF8000|Hitem:17182::::::::60:::::|h[Sulfuras]|h|r")), 5)
    T.eq({ News.LinkInfo("|Hitem:2589::::|h[Leinenstoff]|h") }, { 2589, nil, "Leinenstoff" })
    T.eq(News.LinkInfo("x"), nil)
    T.eq(News.LinkInfo(nil), nil)
  end)
end)

local function Day(at) return math.floor(at / DAY) end
local EVENING = NOW + 20 * 3600 -- 20:00 of NOW's day (NOW is midnight UTC)

local function Raid(book, start, qualities, witnesses)
  for n, q in ipairs(qualities) do
    News.Add(book, Loot({ i = 100 + n, q = q, at = start + (n - 1) * 1200, w = { witnesses[(n - 1) % #witnesses + 1] } }),
      start + 6 * 3600)
  end
end

local function Kinds(rows)
  local list = {}
  for n, row in ipairs(rows) do list[n] = row.row end
  return list
end

T.describe("News feed", function()
  T.it("folds a raid evening into one block", function()
    local book = {}
    Raid(book, EVENING, { 4, 4, 4, 4, 4, 5 }, { "Pell Quellgrund", "Ylva Sturmwind", "Hanno Glutpfad" })
    local rows = News.Feed(News.Sorted(book), {}, "all", Day)
    T.eq(Kinds(rows), { "day", "block", "item", "item", "item", "item", "item", "item", "seen" })
    T.eq(rows[2].z, "Geschmolzener Kern")
    T.eq({ rows[2].q4, rows[2].q5, rows[2].mounts }, { 5, 1, 0 })
    T.eq({ rows[2].first, rows[2].last }, { EVENING, EVENING + 5 * 1200 })
    T.eq(rows[3].e.q, 5)
    T.eq(rows[9].w, { "Hanno Glutpfad", "Ylva Sturmwind", "Pell Quellgrund" })
  end)

  T.it("folds drops of one raid named in two languages into one block by its instance ID", function()
    local book = {}
    News.Add(book, Loot({ i = 101, at = EVENING, z = "Geschmolzener Kern", zi = 409 }), EVENING + 3600)
    News.Add(book, Loot({ i = 102, at = EVENING + 600, z = "Molten Core", zi = 409 }), EVENING + 3600)
    -- an older version's entry, with the name only: found through the other entries' name and ID
    News.Add(book, Loot({ i = 103, at = EVENING + 1200, z = "Molten Core" }), EVENING + 3600)
    local rows = News.Feed(News.Sorted(book), {}, "all", Day)
    T.eq(Kinds(rows), { "day", "block", "item", "item", "item", "seen" })
    T.eq(rows[2].zi, 409)
    -- a drop alone carries the ID too, for its name in the player's language
    local alone = {}
    News.Add(alone, Loot({ at = EVENING, z = "Molten Core", zi = 409 }), EVENING + 60)
    T.eq(News.Feed(News.Sorted(alone), {}, "all", Day)[2].zi, 409)
  end)

  T.it("repairs older entries with a name only, through other entries and the player's language", function()
    local book = {}
    News.Add(book, Loot({ i = 101, at = EVENING, z = "Molten Core", zi = 409 }), EVENING + 3600)
    News.Add(book, Loot({ i = 102, at = EVENING + 600, z = "Molten Core" }), EVENING + 3600)
    News.Add(book, Loot({ i = 103, at = EVENING + 1200, z = "Geschmolzener Kern" }), EVENING + 3600)
    News.Add(book, Loot({ i = 104, at = EVENING + 1800, z = "Stratholme" }), EVENING + 3600)
    local function German(id) return id == 409 and "Geschmolzener Kern" or nil end
    T.eq(News.Repair(book, German), 2)
    local byItem = {}
    for _, e in pairs(book) do byItem[e.i] = e.zi or false end
    T.eq(byItem, { [101] = 409, [102] = 409, [103] = 409, [104] = false })
    -- kept: nothing left to do the second time
    T.eq(News.Repair(book, German), 0)
    -- the game's names of the player's language find the rest; IDs from entries go first
    T.eq(News.Repair(book, German, { ["Stratholme"] = 329, ["Molten Core"] = 1 }), 1)
    for _, e in pairs(book) do if e.i == 104 then T.eq(e.zi, 329) end end
  end)

  T.it("keeps an instance ID from the wire and fills it in on a merge", function()
    local book = {}
    News.Add(book, Loot({ at = NOW }), NOW)
    T.eq(Only(book).zi, nil)
    News.Add(book, Loot({ at = NOW + 5, zi = 409, w = { "Ylva Sturmwind" } }), NOW + 5)
    T.eq(Only(book).zi, 409)
    local other = {}
    News.Add(other, Loot({ zi = 1.5 }), NOW)
    T.eq(Only(other).zi, nil)
  end)

  T.it("starts a new block after four hours, not before", function()
    local function Blocks(gap)
      local book, blocks = {}, 0
      Raid(book, EVENING, { 4, 4 }, { "Pell Quellgrund" })
      Raid(book, EVENING + 1200 + gap, { 4, 4 }, { "Pell Quellgrund" })
      for _, row in ipairs(News.Feed(News.Sorted(book), {}, "all", Day)) do
        if row.row == "block" then blocks = blocks + 1 end
      end
      return blocks
    end
    T.eq(Blocks(4 * 3600 - 60), 1)
    T.eq(Blocks(4 * 3600 + 60), 2)
  end)

  T.it("keeps raids that run at the same time apart, by the people who looted and saw the drops", function()
    -- two groups in one raid and a third in another, their drops interleaved (seen 2026-12-14)
    local book = {}
    local function Drop(i, at, z, zi, p, w)
      News.Add(book, Loot({ i = i, at = at, z = z, zi = zi, p = p, w = w }), EVENING + 6 * 3600)
    end
    local HY, BD = "Hyjalgipfel", "Die Tiefengrabhügel"
    Drop(1, EVENING, HY, 2100, "Zera Tops", { "Wuzuw Goldencog" })
    Drop(2, EVENING + 600, BD, 2200, "Fat Toni", { "Ariane Lalatoya" })
    Drop(3, EVENING + 1200, HY, 2100, "Ran Fred", { "Ran Fred" })
    Drop(4, EVENING + 1800, HY, 2100, "Eoy Goldcog", { "Wuzuw Goldencog" })
    Drop(5, EVENING + 2400, BD, 2200, "Ariane Lalatoya", { "Fat Toni" })
    Drop(6, EVENING + 3000, HY, 2100, "Au Tsch", { "Ran Fred", "Fontgomery Burns" })
    Drop(7, EVENING + 3600, BD, 2200, "Ivy Poisen", { "Ariane Lalatoya" })
    Drop(8, EVENING + 4200, HY, 2100, "Ran Fred", { "Fontgomery Burns" })
    local rows = News.Feed(News.Sorted(book), {}, "all", Day)
    T.eq(Kinds(rows), { "day", "block", "item", "item", "item", "seen", "block", "item", "item", "item", "seen",
      "block", "item", "item", "seen" })
    local items, block = {}, nil
    for _, row in ipairs(rows) do
      if row.row == "block" then
        block = { z = row.z }
        items[#items + 1] = block
      elseif row.row == "item" then
        block[#block + 1] = row.e.i
      end
    end
    T.eq(items, { { z = HY, 8, 6, 3 }, { z = BD, 7, 5, 2 }, { z = HY, 4, 1 } })
    T.eq({ rows[2].first, rows[2].last }, { EVENING + 1200, EVENING + 4200 })
  end)

  T.it("folds drops nobody shared a name for by place and time, as before", function()
    local book = {}
    News.Add(book, Loot({ i = 1, at = EVENING, p = "Alva Abendrot", w = {} }), EVENING + 3600)
    News.Add(book, Loot({ i = 2, at = EVENING + 600, p = "Pell Quellgrund", w = {} }), EVENING + 3600)
    T.eq(Kinds(News.Feed(News.Sorted(book), {}, "all", Day)), { "day", "block", "item", "item" })
  end)

  T.it("keeps a single drop as its own row", function()
    local book = {}
    News.Add(book, Loot({ at = EVENING }), EVENING)
    T.eq(Kinds(News.Feed(News.Sorted(book), {}, "all", Day)), { "day", "entry" })
  end)

  T.it("mixes guild log lines and news by time, with day headers", function()
    local book = {}
    News.Add(book, { k = "level", p = "Alva Abendrot", at = EVENING, i = 60 }, EVENING)
    local log = { { kind = "join", text = "Pell Quellgrund ist der Gilde beigetreten.", at = EVENING - DAY } }
    local rows = News.Feed(News.Sorted(book), log, "all", Day)
    T.eq(Kinds(rows), { "day", "entry", "day", "log" })
    T.eq(rows[1].day, Day(EVENING))
    T.eq(rows[3].day, Day(EVENING - DAY))
    T.eq(rows[4].line, log[1])
  end)

  T.it("filters, with day headers only above rows that remain", function()
    local book = {}
    Raid(book, EVENING, { 4, 5 }, { "Pell Quellgrund" })
    News.Add(book, Loot({ i = 7, at = EVENING - 3 * DAY }), EVENING)
    News.Add(book, { k = "legacy", p = "Alva Abendrot", at = EVENING - DAY, i = 61504 }, EVENING)
    News.Add(book, { k = "level", p = "Alva Abendrot", at = EVENING - 2 * DAY, i = 60 }, EVENING)
    local log = { { kind = "quit", text = "weg", at = EVENING - 4 * DAY } }
    local entries = News.Sorted(book)
    T.eq(Kinds(News.Feed(entries, log, "loot", Day)), { "day", "block", "item", "item", "seen", "day", "entry" })
    T.eq(Kinds(News.Feed(entries, log, "guild", Day)), { "day", "log" })
    local legacy = News.Feed(entries, log, "legacy", Day)
    T.eq(Kinds(legacy), { "day", "entry" })
    T.eq(legacy[2].e.k, "legacy")
    T.eq(News.Feed(entries, log, "level", Day)[2].e.k, "level")
  end)

  T.it("counts per filter", function()
    local book = {}
    News.Add(book, Loot({ i = 1 }), NOW)
    News.Add(book, Loot({ i = 2 }), NOW)
    News.Add(book, { k = "legacy", p = "Alva Abendrot", at = NOW, i = 61504 }, NOW)
    News.Add(book, { k = "level", p = "Alva Abendrot", at = NOW, i = 60 }, NOW)
    local log = { { kind = "join", at = 1 }, { kind = "quit", at = 2 }, { kind = "promote", at = 3 } }
    T.eq(News.Counts(News.Sorted(book), log), { all = 7, loot = 2, legacy = 1, level = 1, guild = 3 })
  end)

  T.it("gives no rows for nothing", function()
    T.eq(News.Feed({}, {}, "all", Day), {})
  end)
end)

T.describe("News after review", function()
  T.it("ends a block without a seen row when nobody shared their name", function()
    local book = {}
    News.Add(book, Loot({ i = 1, at = NOW, w = {} }), NOW)
    News.Add(book, Loot({ i = 2, at = NOW + 60, w = {} }), NOW + 60)
    local rows = News.Feed(News.Sorted(book), {}, "all", function(at) return math.floor(at / DAY) end)
    T.eq(Kinds(rows), { "day", "block", "item", "item" })
  end)

  T.it("reads the quality of a link with a named color", function()
    T.eq({ News.LinkInfo("|cnIQ4:|Hitem:19019::::|h[Donnerzorn]|h|r") }, { 19019, 4, "Donnerzorn" })
  end)
end)
