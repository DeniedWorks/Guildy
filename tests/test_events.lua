local T = ...
local ns = T.pureNs()
local E = ns.Events

local LABELS = { raid = "Schlachtzug", dungeon = "Dungeon", pvp = "PvP", meeting = "Treffen", other = "Sonstiges" }
local DAYS = { "Mo", "Di", "Mi", "Do", "Fr", "Sa", "So" }

T.describe("Events", function()
  T.it("turns a calendar time into minutes and back", function()
    for _, t in ipairs({ { 2026, 11, 22, 20, 0 }, { 2028, 2, 29, 0, 5 }, { 2026, 12, 31, 23, 55 }, { 2027, 1, 1, 0, 0 } }) do
      local stamp = E.Stamp(t[1], t[2], t[3], t[4], t[5])
      T.eq({ E.Civil(stamp) }, t)
    end
    T.eq(E.Stamp(2027, 1, 1, 0, 0) - E.Stamp(2026, 12, 31, 23, 55), 5)
    T.eq(E.Stamp(2028, 3, 1, 0, 0) - E.Stamp(2028, 2, 28, 0, 0), 2 * 1440)
  end)

  T.it("knows the weekday, Monday first", function()
    T.eq(E.Weekday(E.Stamp(2026, 11, 22, 12, 0)), 7) -- a Sunday
    T.eq(E.Weekday(E.Stamp(2026, 11, 23, 0, 0)), 1)
    T.eq(E.Weekday(E.Stamp(2026, 12, 4, 20, 0)), 5)
  end)

  T.it("groups by calendar week, also over the new year", function()
    local now = E.Stamp(2026, 12, 30, 18, 0) -- a Wednesday
    T.eq(E.Group(E.Stamp(2027, 1, 3, 20, 0), now), "week") -- Sunday of the same week
    T.eq(E.Group(E.Stamp(2027, 1, 4, 20, 0), now), "next")
    T.eq(E.Group(E.Stamp(2027, 1, 11, 20, 0), now), "later")
    local sunday = E.Stamp(2026, 11, 22, 21, 0)
    T.eq(E.Group(E.Stamp(2026, 11, 23, 20, 0), sunday), "next")
  end)

  T.it("sorts the calendar's states into four answers", function()
    local expected = { [0] = "open", "yes", "no", "yes", "no", "maybe", "yes", "open", "maybe" }
    for status = 0, 8 do T.eq(E.Answer(status), expected[status], "status " .. status) end
    T.eq(E.Answer(nil), "open")
    T.eq(E.Counts({ { answer = "yes" }, { answer = "yes" }, { answer = "no" }, { answer = "maybe" }, { answer = "open" } }),
      { yes = 2, maybe = 1, no = 1, open = 1 })
  end)

  T.it("keeps an opt-in confirmation notice separate from the description", function()
    for _, text in ipairs({ "", "Be ready\nat the gate", "  Привіт  ", "ordinary [Guildy: Confirmation required]" }) do
      T.eq({ E.ReadDescription(E.Description(text, true)) }, { text, true })
      T.eq({ E.ReadDescription(E.Description(text, false)) }, { text, false })
    end
    local room = E.DESC_MAX - #E.Description("a", true) + 1
    T.eq(#E.Description(string.rep("a", room), true), E.DESC_MAX)
    T.eq(E.Description(string.rep("a", room) .. "b", true), nil)
    T.eq(E.Description(string.rep("a", E.DESC_MAX), false), string.rep("a", E.DESC_MAX))
  end)

  T.it("writes the short marker and recognizes either marker only as the entire first line", function()
    T.eq(E.Description("", true), "[Guildy:R]")
    T.eq(E.Description("Raid", true), "[Guildy:R]\nRaid")
    for _, marker in ipairs({ "[Guildy:R]", "[Guildy: Confirmation required]" }) do
      T.eq({ E.ReadDescription(marker) }, { "", true })
      local text, review = E.ReadDescription(marker .. "\nRaid\nBring water")
      T.eq({ text, review }, { "Raid\nBring water", true })
      T.eq(E.Description(text, review), "[Guildy:R]\nRaid\nBring water")
      for _, ordinary in ipairs({ marker .. " Raid", "Raid\n" .. marker }) do
        T.eq({ E.ReadDescription(ordinary) }, { ordinary, false })
      end
    end
  end)

  T.it("counts UTF-8 letters including the confirmation notice and newline", function()
    local room = E.DESC_MAX - #E.Description("", true) - 1
    T.eq(room, 244)
    for _, letter in ipairs({ "Ж", "한", "🌙" }) do
      local text = string.rep(letter, room)
      T.eq({ E.ReadDescription(E.Description(text, true)) }, { text, true })
      T.eq(E.Description(text .. letter, true), nil)
    end
  end)

  T.it("counts only confirmed players toward a reviewed roster", function()
    local invites = {}
    for status = 0, 8 do invites[#invites + 1] = { status = status, answer = E.Answer(status) } end
    T.eq(E.Counts(invites, true), { yes = 1, pending = 2, maybe = 2, no = 2, open = 2 })
    T.eq(E.Counts(invites, false), { yes = 3, maybe = 2, no = 2, open = 2 })
  end)

  T.it("is due 30 minutes before the start, until it starts", function()
    local start = E.Stamp(2026, 12, 4, 20, 0)
    T.eq(E.Due(start, start - 31), nil)
    T.eq(E.Due(start, start - 30), 30)
    T.eq(E.Due(start, start - 1), 1)
    T.eq(E.Due(start, start), nil)
    T.eq(E.Due(start, start + 5), nil)
  end)

  T.it("lets only the smallest name key post", function()
    local claims = E.NewClaims()
    T.eq(E.ShouldPost(claims, "k", "mira"), true)
    E.AddClaim(claims, "k", "zora")
    T.eq(E.ShouldPost(claims, "k", "mira"), true)
    E.AddClaim(claims, "k", "mira")
    T.eq(E.ShouldPost(claims, "k", "mira"), true)
    E.AddClaim(claims, "k", "alva")
    T.eq(E.ShouldPost(claims, "k", "mira"), false)
    T.eq(E.Claimed(claims, "k"), true)
    T.eq(E.Claimed(claims, "other"), false)
  end)

  T.it("waits nothing for the creator and 3 to 20 seconds for others", function()
    T.eq(E.Wait(true, 0.7), 0)
    T.eq(E.Wait(false, 0), 3)
    T.eq(E.Wait(false, 1), 20)
  end)

  T.it("checks the form", function()
    local now = E.Stamp(2026, 11, 22, 18, 0)
    T.eq({ E.Validate("", now + 60, now) }, { nil, "name" })
    T.eq({ E.Validate("   ", now + 60, now) }, { nil, "name" })
    T.eq({ E.Validate("Geschmolzener Kern", now - 5, now) }, { nil, "past" })
    T.eq({ E.Validate("Geschmolzener Kern", now + 60, now) }, { true })
  end)

  T.it("puts the type in front of the title and reads it back", function()
    T.eq(E.TypedTitle("raid", "Geschmolzener Kern", LABELS), "Schlachtzug: Geschmolzener Kern")
    T.eq(E.TypedTitle("meeting", "Gildentreffen", LABELS), "Gildentreffen")
    T.eq({ E.ParseTitle("Schlachtzug: Geschmolzener Kern", LABELS) }, { "raid", "Geschmolzener Kern" })
    T.eq({ E.ParseTitle("Dungeon: Tiefschlund", LABELS) }, { "dungeon", "Tiefschlund" })
    T.eq({ E.ParseTitle("Angeln am See", LABELS) }, { nil, "Angeln am See" })
  end)

  T.it("writes dates and times short", function()
    T.eq(E.ShortDate(E.Stamp(2026, 12, 4, 20, 0), DAYS), "Fr 04.12.")
    T.eq(E.ShortDate(E.Stamp(2026, 12, 4, 20, 0), DAYS, "slash"), "Fr 04/12")
    T.eq(E.ShortDate(E.Stamp(2026, 12, 4, 20, 0), DAYS, "us"), "Fr 12/04")
    local key = function(name) return name end
    local list = { { name = "b", at = 20 }, { name = "a" }, { name = "c", at = 10 } }
    local function Names(sorted) local out = {} for i, x in ipairs(sorted) do out[i] = x.name end return table.concat(out) end
    T.eq(Names(E.Sorted(list, "signup", key)), "cba")
    T.eq(Names(E.Sorted(list, "name", key)), "abc")
    T.eq(Names(list), "bac", "the list itself stays")
    local withCreator = { { name = "b", at = 20 }, { name = "z", mod = "CREATOR" }, { name = "a" } }
    T.eq(Names(E.Sorted(withCreator, "signup", key)), "zba", "the creator first, no time last")
    T.eq(E.ResponseStamp({ year = 0, month = 0, monthDay = 0, hour = 0, minute = 0 }), nil)
    T.eq(E.ResponseStamp({ year = 2026, month = 12, monthDay = 4, hour = 20, minute = 0 }), E.Stamp(2026, 12, 4, 20, 0))
    T.eq(E.Clock(20, 0), "20:00")
    T.eq(E.Clock(7, 5), "07:05")
    T.eq(E.Key("Kern", 12), "Kern@12")
  end)

  T.it("knows how far the local clock is from the calendar, in quarter hours", function()
    local cal = E.Stamp(2026, 12, 4, 20, 0)
    T.eq(E.Shift(cal, cal), 0)
    T.eq(E.Shift(E.Stamp(2026, 12, 4, 21, 1), cal), 60, "the two clocks read a minute apart")
    T.eq(E.Shift(E.Stamp(2026, 12, 4, 13, 59), cal), -360)
    T.eq(E.Shift(E.Stamp(2026, 12, 5, 1, 45), cal), 345, "Nepal: quarter hours, the next day")
    T.eq(E.Shift(E.Stamp(2026, 12, 9, 20, 0), cal), 0, "no two zones are days apart")
  end)

  T.it("knows the role from the talent spec, or the class when it has damage specs only", function()
    T.eq(E.RoleOf("WARRIOR_TANK", "WARRIOR"), "tank")
    T.eq(E.RoleOf("DRUID_BEAR", "DRUID"), "tank")
    T.eq(E.RoleOf("PRIEST_HEAL", "PRIEST"), "heal")
    T.eq(E.RoleOf("SHAMAN_RESTO", "SHAMAN"), "heal")
    T.eq(E.RoleOf("DRUID_CAT", "DRUID"), "dps")
    T.eq(E.RoleOf("PRIEST_SHADOW", "PRIEST"), "dps")
    T.eq(E.RoleOf(nil, "MAGE"), "dps")
    T.eq(E.RoleOf(nil, "PALADIN"), nil)
  end)

  T.it("maps the five types to Blizzard's numbers", function()
    T.eq(E.EnumOf("raid"), 0)
    T.eq(E.EnumOf("other"), 4)
    T.eq(E.TypeOf(2), "pvp")
    T.eq(E.TypeOf(5), "dungeon") -- the old heroic dungeon type
    T.eq(E.TypeOf(99), "other")
  end)
end)
