-- The player's own notes on members (Core/MyNotes.lua) in the game: written in a small box, shown in the
-- members list, its search and on the character page, kept in GuildyDB only and never sent.
local T = ...

local function World()
  local sent = {}
  local w = dofile(T.testsDir .. "/wow.lua")(T, {
    roster = {
      { "Ran-Fred", "Offizier", 1, 60, "Druide", "Sturmwind", "", "", true, 0, "DRUID", nil, nil, false, nil, nil, "Player-1-01" },
      { "Makira-Farron", "Mitglied", 2, 60, "Paladin", "Brachland", "", "", true, 0, "PALADIN", nil, nil, false,
        nil, nil, "Player-1-02" },
    },
    setup = function(env)
      env.GuildyDB = { settings = { language = "enUS" } }
    end })
  local chat = w.env.C_ChatInfo
  chat.SendAddonMessage = function(_, text) sent[#sent + 1] = text end
  chat.SendChatMessage = function(text) sent[#sent + 1] = text end
  w.sent = sent
  w.Fire("ADDON_LOADED", "Guildy")
  w.Fire("PLAYER_LOGIN")
  w.Fire("GUILD_ROSTER_UPDATE")
  w.RunTimers()
  w.env.CommunitiesFrame:Show()
  return w
end

T.describe("Own notes on members", function()
  T.it("are written in a box, kept in GuildyDB only and shown in the members list", function()
    local w = World()
    local ns, env = w.ns, w.env
    local m = ns.Roster.Find("Makira Farron")
    ns.UI.SelectTab("members")
    local view = ns.UI.TabView("members")
    view:ToggleColumn("myNote")
    local before = #w.sent
    ns.UI.EditMyNote(m)
    local box = env.GuildyMyNoteBox
    T.truthy(box:IsShown(), "the box opens")
    T.eq(box.Edit:GetText(), "")
    box.Edit:SetText("  met in Strat, healer friend of Ran  ")
    box.Edit:GetScript("OnEnterPressed")(box.Edit)
    w.RunTimers()
    T.eq(box:IsShown(), false)
    T.eq(env.GuildyDB.myNotes, { [m.key] = "met in Strat, healer friend of Ran" })
    T.eq(#w.sent, before) -- nothing goes to anyone
    -- the members list: in its column and found by the search
    view:Refresh()
    T.eq(m.myNote, "met in Strat, healer friend of Ran")
    T.eq(#ns.Search.Members(ns.Roster.Members(), {}, "strat"), 1)
    -- opened again: the note to change; Escape leaves it as it was
    ns.UI.EditMyNote(m)
    T.eq(box.Edit:GetText(), "met in Strat, healer friend of Ran")
    box.Edit:SetText("")
    box.Edit:GetScript("OnEscapePressed")(box.Edit)
    T.eq(ns.MyNotes.Get(env.GuildyDB, m.key), "met in Strat, healer friend of Ran")
    -- an empty text removes it
    ns.UI.EditMyNote(m)
    box.Edit:SetText("   ")
    box.Edit:GetScript("OnEnterPressed")(box.Edit)
    T.eq(ns.MyNotes.Get(env.GuildyDB, m.key), nil)
    T.eq(w.errors, {})
  end)

  T.it("stand on the character page, a click there edits them", function()
    local w = World()
    local ns, env = w.ns, w.env
    local m = ns.Roster.Find("Makira Farron")
    ns.UI.ShowMember(m)
    local page = ns.UI.MemberPage()
    page:SetSize(1300, 800)
    page:Render()
    local block = page.Hero.NoteBlocks.mine
    T.truthy(block:IsShown(), "the hint to write one")
    T.truthy(block.Heading:GetText():find(ns.L.NOTE_CLICK_TO_WRITE, 1, true), block.Heading:GetText())
    block:GetScript("OnMouseUp")(block, "LeftButton")
    local box = env.GuildyMyNoteBox
    T.truthy(box:IsShown(), "the box opens")
    box.Edit:SetText("from the Discord")
    box.Edit:GetScript("OnEnterPressed")(box.Edit)
    w.RunTimers()
    T.eq(block.Heading:GetText(), ns.L.MY_NOTE)
    T.eq(block.Text:GetText(), "from the Discord")
    -- and in the member's tooltip
    ns.UI.MemberTooltip(page, m)
    T.eq(w.errors, {})
  end)
  T.it("set a member's main by hand, which the members list follows", function()
    local w = World()
    local ns, env = w.ns, w.env
    local alt = ns.Roster.Find("Makira Farron")
    ns.UI.SelectTab("members")
    local before = #w.sent
    ns.UI.EditMyMain(alt)
    local box = env.GuildyMyMainBox
    T.truthy(box:IsShown(), "the box opens")
    box.Edit:SetText("Nobody Here")
    box.Edit:GetScript("OnEnterPressed")(box.Edit)
    T.truthy(box:IsShown(), "an unknown name keeps it open")
    T.truthy(box.Hint:GetText():find("Nobody Here", 1, true), box.Hint:GetText())
    box.Edit:SetText("Ran Fred")
    box.Edit:GetScript("OnEnterPressed")(box.Edit)
    w.RunTimers()
    T.eq(box:IsShown(), false)
    T.eq(env.GuildyDB.myMains, { [alt.key] = ns.Roster.Find("Ran Fred").key })
    T.eq(ns.UI.TabView("members").Refresh ~= nil, true)
    ns.UI.TabView("members"):Refresh()
    T.eq(alt.mainKey, ns.Roster.Find("Ran Fred").key)
    T.eq(#w.sent, before, "nothing is sent")
    -- the menu now offers automatic again, which takes it back
    local entries = ns.UI.MyMainEntries(alt)
    T.eq(entries[2].text, ns.L.MY_MAIN_AUTO)
    entries[2].onClick()
    T.eq(env.GuildyDB.myMains, {})
    T.eq(ns.UI.MyMainEntries(alt)[2].text, ns.L.MY_MAIN_NONE)
    T.eq(w.errors, {})
  end)

  -- Asked for on CurseForge 2026-12-14 (theAnton81)
  T.it("complete the main's name while it is typed", function()
    local w = World()
    local ns, env = w.ns, w.env
    local alt = ns.Roster.Find("Makira Farron")
    ns.UI.EditMyMain(alt)
    local box = env.GuildyMyMainBox
    local edit = box.Edit
    local cursor, from, to
    edit.GetCursorPosition = function() return cursor end
    edit.SetCursorPosition = function(_, at) cursor = at end
    edit.HighlightText = function(_, a, b) from, to = a, b end
    -- the game has the letter in the box when OnChar comes
    local function Type(text, at)
      edit:SetText(text)
      cursor, from, to = at or #text, nil, nil
      edit:GetScript("OnChar")(edit, text:sub(-1))
    end
    Type("ra")
    T.eq(edit:GetText(), "ran Fred")
    T.eq({ from, to, cursor }, { 2, 8, 2 }, "the added part is marked, so the next letter replaces it")
    Type("ma")
    T.eq(edit:GetText(), "ma", "never the member itself")
    Type("ra", 1)
    T.eq(edit:GetText(), "ra", "not in the middle of the text")
    Type("ra")
    edit:GetScript("OnEnterPressed")(edit)
    w.RunTimers()
    T.eq(box:IsShown(), false)
    T.eq(env.GuildyDB.myMains, { [alt.key] = ns.Roster.Find("Ran Fred").key })
    T.eq(w.errors, {})
  end)
end)
