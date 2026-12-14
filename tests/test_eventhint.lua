-- The guild's sign-up hint (Core/EventHint.lua): the sentence after Guildy's event lines in guild chat, set by
-- an officer for the whole guild
local T = ...
local ns = T.pureNs()
local H = ns.EventHint

local NOW = 1800000000
local OFFICERS = { ["alva abendrot"] = true, ["pell quellgrund"] = true }
local function IsOfficer(name) return OFFICERS[ns.Names.Key(name)] == true end
local OWN = "Sign up in the calendar."
local LINE = "[Guildy] New event: Raid – Thu 12/17, 20:00."

T.describe("Event sign-up hint", function()
  T.it("ends the line with Guildy's sentence while the guild set none", function()
    T.eq(H.Line(LINE, {}, OWN), LINE .. " " .. OWN)
    T.eq(H.Line(LINE, nil, OWN), LINE .. " " .. OWN)
    T.eq(H.Text({}), nil)
  end)

  T.it("takes the guild's sentence, or none", function()
    local guild = { eventHint = H.Build("Alva Abendrot", NOW, "Sign up in Discord.") }
    T.eq(H.Line(LINE, guild, OWN), LINE .. " Sign up in Discord.")
    guild.eventHint = H.Build("Alva Abendrot", NOW, "")
    T.eq(H.Line(LINE, guild, OWN), LINE)
    guild.eventHint = H.Build("Alva Abendrot", NOW, nil) -- back to Guildy's own
    T.eq(H.Line(LINE, guild, OWN), LINE .. " " .. OWN)
  end)

  T.it("cleans what is typed: one line, no chat codes, not too long", function()
    T.eq(H.Clean("  Sign up\nin  Discord.  "), "Sign up in Discord.")
    T.eq(H.Clean("|cffff0000red|r"), "cffff0000red r")
    T.eq(#H.Clean(string.rep("x", 200)), H.MAX)
    -- a letter cut at the end goes whole
    local cut = H.Clean(string.rep("x", H.MAX - 1) .. "ü")
    T.eq(cut, string.rep("x", H.MAX - 1))
    T.eq(H.Clean(42), nil)
  end)

  T.it("validates what comes from other players", function()
    T.eq(H.Validate(nil, NOW), nil)
    T.eq(H.Validate({ ts = "x", by = "Alva Abendrot" }, NOW), nil)
    T.eq(H.Validate({ ts = NOW }, NOW), nil, "no officer named")
    T.eq(H.Validate({ ts = NOW + 7200, by = "Alva Abendrot", t = "x" }, NOW), nil, "far in the future")
    T.eq(H.Validate({ ts = NOW, by = "Alva Abendrot", t = {} }, NOW), nil)
    T.eq(H.Validate({ ts = NOW, by = "Alva Abendrot", t = "a|cffffffffb" }, NOW).t, "a cffffffffb")
    T.eq(H.Validate({ ts = NOW, by = "Alva Abendrot" }, NOW).t, nil)
  end)

  T.it("takes the newest record of an officer only", function()
    local guild = {}
    T.eq(H.Apply(guild, H.Build("Mira Moor", NOW, "Discord"), NOW, IsOfficer), false, "not an officer")
    T.eq(guild.eventHint, nil)
    T.eq(H.Apply(guild, H.Build("Alva Abendrot", NOW, "Discord"), NOW, IsOfficer), true)
    T.eq(H.Text(guild), "Discord")
    T.eq(H.Apply(guild, H.Build("Pell Quellgrund", NOW - 10, "older"), NOW, IsOfficer), false)
    T.eq(H.Apply(guild, H.Build("Pell Quellgrund", NOW, "same time, larger name"), NOW, IsOfficer), true)
    T.eq(H.Apply(guild, H.Build("Alva Abendrot", NOW, "same time, smaller name"), NOW, IsOfficer), false)
    -- back to Guildy's own is a record too: the older custom one can't come back
    T.eq(H.Apply(guild, H.Build("Alva Abendrot", NOW + 5, nil), NOW, IsOfficer), true)
    T.eq(H.Text(guild), nil)
    T.eq(H.Apply(guild, H.Build("Pell Quellgrund", NOW + 1, "Discord"), NOW, IsOfficer), false)
    T.eq(H.Digest(guild), NOW + 5)
    T.eq(H.Digest({}), 0)
  end)
end)
