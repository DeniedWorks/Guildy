-- Rank marks at members' names in the chat tab's list and the members list (UI.RankMark): Blizzard's crown
-- for the guild master, the hollow one for officer ranks (the rank may read officer chat), none for others.
local T = ...

local flags = {}
local w = dofile(T.testsDir .. "/wow.lua")(T, {
  roster = {
    { "Ran-Fred", "Gildenmeister", 0, 60, "Druide", "Sturmwind", "", "", true, 0, "DRUID", nil, nil, false, nil, nil, "Player-1-01" },
    { "Makira-Farron", "Offizier", 1, 60, "Paladin", "Brachland", "", "", true, 0, "PALADIN", nil, nil, false,
      nil, nil, "Player-1-02" },
    { "Tolk-Farron", "Mitglied", 2, 60, "Krieger", "Brachland", "", "", true, 0, "WARRIOR", nil, nil, false,
      nil, nil, "Player-1-03" },
  },
  setup = function(env)
    env.GuildyDB = { settings = { language = "enUS" } }
    env.C_GuildInfo.GuildControlGetRankFlags = function(order) return flags[order] end
  end })
w.Fire("ADDON_LOADED", "Guildy")
w.Fire("PLAYER_LOGIN")
w.Fire("GUILD_ROSTER_UPDATE")
w.RunTimers()
local ns = w.ns

T.describe("Rank marks before names", function()
  T.it("crowns the guild master and marks ranks that read officer chat", function()
    flags[2] = { false, true, true }
    flags[3] = { false, true, false }
    ns.Roster.Scan()
    T.truthy(ns.UI.RankMark(0):find("UI-Group-LeaderIcon", 1, true), "guild master")
    T.truthy(ns.UI.RankMark(1):find("UI-Group-AssistantIcon", 1, true), "officer rank")
    T.eq(ns.UI.RankMark(2), "")
    T.eq(ns.UI.RankMark(nil), "")
  end)

  T.it("follows a change of rank rights at the next roster scan", function()
    flags[3] = { false, true, true }
    T.eq(ns.UI.RankMark(2), "", "kept until the next scan")
    ns.Roster.Scan()
    T.truthy(ns.UI.RankMark(2):find("UI-Group-AssistantIcon", 1, true), "after the scan")
  end)

  T.it("puts the mark after the name when the player wants the names in line", function()
    local crown = ns.UI.RankMark(0)
    T.eq(ns.UI.WithRankMark("Ran Fred", 0), "Ran Fred " .. crown:sub(1, -2), "after the name by default")
    ns.Settings().rankMarkRight = false
    T.eq(ns.UI.WithRankMark("Ran Fred", 0), crown .. "Ran Fred", "before the name, switched off")
    T.eq(ns.UI.WithRankMark("Tolk Farron", 5), "Tolk Farron", "no mark, nothing added")
    ns.Settings().rankMarkRight = nil
  end)

  T.it("counts the guild master and the rank below when the game gives no flags", function()
    flags = {}
    ns.Roster.Scan()
    T.truthy(ns.UI.RankMark(1) ~= "", "rank 1")
    T.eq(ns.UI.RankMark(2), "")
    T.eq(w.errors, {})
  end)
end)
