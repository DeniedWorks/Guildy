-- Guild events in the stubbed client (tests/wow.lua) with a calendar that behaves like the game's: the
-- list, opening an event, answering, creating, and the reminder 30 minutes before (locally, and once in
-- guild chat by the Guildy user with the smallest name key). The player is Ran Fred.
local T = ...

local nowT = { year = 2026, month = 12, monthDay = 4, hour = 19, minute = 0 }
local events = {}       -- the guild's events as the server has them
local openedIndex       -- the event the client holds open
local calls = {}        -- C_Calendar calls by name
local created           -- the event being made (CreateGuildSignUpEvent ... AddEvent)
local chat, printed, sent = {}, {}, {}
local calendarShown = false
local selectedIndex
local clock = 1000      -- GetTime()

local function Count(name) calls[name] = (calls[name] or 0) + 1 end

local function Setup(env)
  env.C_DateAndTime = { GetCurrentCalendarTime = function() return nowT end }
  env.GetTime = function() return clock end
  env.CanEditGuildEvent = function() return true end
  env.DEFAULT_CHAT_FRAME = { AddMessage = function(_, text) printed[#printed + 1] = text end }
  env.C_ChatInfo.SendChatMessage = function(text, kind, _, target)
    chat[#chat + 1] = { text = text, kind = kind, target = target }
  end
  env.C_ChatInfo.SendAddonMessage = function(_, text) sent[#sent + 1] = text end
  env.CalendarFrame = { IsShown = function() return calendarShown end }
  env.EventRegistry = { callbacks = {}, RegisterCallback = function(self, event, fn) self.callbacks[event] = fn end }
  env.CALENDAR_ERROR_EVENT_PASSED = "Dieses Ereignis ist vorbei."
  env.C_Calendar = {
    OpenCalendar = function() Count("OpenCalendar") end,
    SetAbsMonth = function() Count("SetAbsMonth") if env.onSetMonth then env.onSetMonth() end end,
    GetMonthInfo = function() return { month = 11, year = 2026 } end,
    GetNumGuildEvents = function() return #events end,
    GetGuildEventInfo = function(i)
      local e = events[i]
      return e and { eventID = i, year = e.y, month = e.m, monthDay = e.d, weekday = 1, hour = e.h, minute = e.mi,
        eventType = e.type or 4, title = e.title, calendarType = e.calendarType or "GUILD_EVENT", texture = 0,
        inviteStatus = e.status or 7, clubID = 1 }
    end,
    GetGuildEventSelectionInfo = function(i)
      local e = events[i]
      return e and { offsetMonth = 0, monthDay = e.d, eventIndex = i }
    end,
    OpenEvent = function(_, _, index)
      Count("OpenEvent")
      openedIndex = index
      return true
    end,
    GetEventInfo = function()
      local e = events[openedIndex]
      if not e then return nil end
      return { title = e.title, description = e.desc or "", creator = e.creator, eventType = e.type or 4,
        time = { year = e.y, month = e.m, monthDay = e.d, hour = e.h, minute = e.mi }, isLocked = e.locked or false,
        inviteStatus = e.status, inviteType = e.inviteType, calendarType = "GUILD_EVENT" }
    end,
    GetNumInvites = function() local e = events[openedIndex] return e and #(e.invites or {}) or 0 end,
    EventGetInvite = function(i) return events[openedIndex].invites[i] end,
    EventGetInviteResponseTime = function(i)
      local invite = events[openedIndex].invites[i]
      return invite and invite.answered or { year = 0, month = 0, monthDay = 0, hour = 0, minute = 0 }
    end,
    EventSignUp = function() Count("EventSignUp") events[openedIndex].status = 6 end,
    CanSendInvite = function() return not env.busy end,
    EventInvite = function(name) Count("EventInvite") events[openedIndex].guest = name end,
    EventAvailable = function() Count("EventAvailable") events[openedIndex].status = 1 end,
    EventTentative = function() Count("EventTentative") events[openedIndex].status = 8 end,
    EventDecline = function() Count("EventDecline") events[openedIndex].status = 2 end,
    RemoveEvent = function() Count("RemoveEvent") events[openedIndex].status = 7 end,
    EventGetStatusOptions = function()
      return { { status = 4, statusString = "NOPE_OUT" }, { status = 5, statusString = "NOPE_STANDBY" },
        { status = 8, statusString = "NOPE_TENTATIVE" }, { status = 3, statusString = "NOPE_CONFIRMED" } }
    end,
    EventSetInviteStatus = function(index, status)
      Count("SetInviteStatus")
      local e = events[openedIndex]
      local invite = e.invites and e.invites[index]
      if invite then invite.inviteStatus = status end
      if invite and invite.inviteIsMine then e.status = status end
    end,
    EventSetModerator = function(index) Count("SetModerator") events[openedIndex].invites[index].modStatus = "MODERATOR" end,
    EventClearModerator = function(index) Count("ClearModerator") events[openedIndex].invites[index].modStatus = nil end,
    EventRemoveInvite = function(index) Count("RemoveInvite") table.remove(events[openedIndex].invites, index) end,
    EventGetTextures = function() return {} end,
    CreateGuildSignUpEvent = function() created = {} end,
    EventSetTitle = function(title) created.title = title end,
    EventSetType = function(kind) created.type = kind end,
    EventSetDate = function(m, d, y) created.m, created.d, created.y = m, d, y end,
    EventSetTime = function(h, mi) created.h, created.mi = h, mi end,
    EventSetDescription = function(text) created.desc = text end,
    EventClearAutoApprove = function() Count("ClearAutoApprove") created.auto = false end,
    EventSetLocked = function() created.locked = true end,
    AddEvent = function() Count("AddEvent") end,
    EventCanEdit = function() return env.canEdit end,
    ContextMenuEventCanEdit = function() return env.canEdit end,
    ContextMenuEventCanRemove = function() if env.canRemove ~= nil then return env.canRemove end return env.canEdit end,
    EventClearLocked = function() created.locked = false end,
    UpdateEvent = function()
      Count("UpdateEvent")
      local e = events[openedIndex]
      e.title, e.type, e.y, e.m, e.d, e.h, e.mi, e.desc, e.locked = created.title, created.type, created.y, created.m,
        created.d, created.h, created.mi, created.desc, created.locked
    end,
    ContextMenuSelectEvent = function(_, _, index) selectedIndex = index end,
    ContextMenuEventRemove = function() Count("Remove") table.remove(events, selectedIndex) end,
  }
end

local world = dofile(T.testsDir .. "/wow.lua")(T, { setup = Setup })
local env, ns, errors = world.env, world.ns, world.errors
local Fire, RunTimers = world.Fire, world.RunTimers
local P, GE, E = ns.Protocol, ns.GameEvents, ns.Events

local function Event(title, h, mi, extra)
  local e = { title = title, y = 2026, m = 12, d = 4, h = h, mi = mi }
  for k, v in pairs(extra or {}) do e[k] = v end
  events[#events + 1] = e
  return e
end

local function Reset()
  events, calls, chat, printed, sent, openedIndex, created, calendarShown = {}, {}, {}, {}, {}, nil, nil, false
  nowT.hour, nowT.minute = 19, 0
  GE.Reset()
  env.GuildyDB.eventReminded = nil
  local guild = ns.GuildData()
  if guild then guild.eventRoles = nil end
end

local function Find(list, pattern)
  for _, entry in ipairs(list) do
    local text = type(entry) == "table" and entry.text or entry
    if text:find(pattern, 1, true) then return text end
  end
end

T.describe("Guild events", function()
  Fire("ADDON_LOADED", "Guildy")
  Fire("PLAYER_LOGIN")
  Fire("GUILD_ROSTER_UPDATE")
  RunTimers()

  T.it("lists the guild's events by start, reading the type in front of a title", function()
    Reset()
    Event("Angeln", 21, 0)
    Event("Schlachtzug: Geschmolzener Kern", 20, 0, { type = 4 })
    Event("Gildennews", 22, 0, { calendarType = "GUILD_ANNOUNCEMENT" })
    local list = GE.List()
    T.eq(#list, 3)
    T.eq(list[1].name, "Geschmolzener Kern")
    T.eq(list[1].kind, "raid")
    T.eq(list[2].kind, "other")
    T.eq(list[3].answerable, false)
    T.eq(list[1].answer, "open")
    T.eq(errors, {})
  end)

  T.it("shows who answered once the event is open", function()
    Reset()
    Event("Kern", 20, 0, { creator = "Makira Farron", invites = {
      { name = "Makira Farron", classFilename = "PRIEST", inviteStatus = 6, modStatus = "CREATOR" },
      { name = "Au Tsch", classFilename = "WARRIOR", inviteStatus = 8 },
      { name = "Ran Fred", classFilename = "MAGE", inviteStatus = 2, inviteIsMine = true },
    } })
    local item = GE.List()[1]
    T.eq(GE.Open(item), true)
    Fire("CALENDAR_OPEN_EVENT", "GUILD_EVENT")
    local detail = GE.Detail(item.key)
    T.eq(detail.counts, { yes = 1, maybe = 1, no = 1, open = 0 })
    T.eq(detail.creator, "Makira Farron")
    T.eq(GE.IsOpen(item.key), true)
    T.eq(errors, {})
  end)

  T.it("answers an event, opening it first when another one is open", function()
    Reset()
    Event("Kern", 20, 0)
    Event("Angeln", 21, 0)
    local list = GE.List()
    GE.Open(list[2])
    Fire("CALENDAR_OPEN_EVENT", "GUILD_EVENT")
    GE.Answer(list[1], "yes")
    T.eq(calls.EventSignUp, nil, "not on the wrong event")
    Fire("CALENDAR_OPEN_EVENT", "GUILD_EVENT")
    T.eq(calls.EventSignUp, 1)
    T.eq(events[1].status, 6)
    T.eq(events[2].status, nil)
    -- invited by name: "available"
    events[2].inviteType = 0
    GE.Open(GE.List()[2])
    Fire("CALENDAR_OPEN_EVENT", "GUILD_EVENT")
    GE.Answer(GE.List()[2], "yes")
    T.eq(calls.EventAvailable, 1)
    T.eq(errors, {})
  end)

  T.it("offers what Blizzard's calendar offers: sign up or tentative, then only withdraw", function()
    Reset()
    Event("Kern", 20, 0, { inviteType = 1, status = 7 })
    local item = GE.List()[1]
    GE.Open(item)
    Fire("CALENDAR_OPEN_EVENT", "GUILD_EVENT")
    T.eq(GE.Choices(item), { "yes", "maybe" })
    GE.Answer(item, "maybe")
    T.eq(events[1].status, 8)
    Fire("CALENDAR_UPDATE_INVITE_LIST")
    item = GE.List()[1]
    T.eq(item.answer, "maybe")
    T.eq(GE.Choices(item), { "remove" })
    GE.Answer(item, "remove")
    T.eq(calls.RemoveEvent, 1)
    T.eq(events[1].status, 7)
    Fire("CALENDAR_UPDATE_INVITE_LIST")
    T.eq(GE.Choices(GE.List()[1]), { "yes", "maybe" })
    -- invited by name: available, tentative, decline but the current answer
    events[1].inviteType, events[1].status = 0, 1
    Fire("CALENDAR_UPDATE_INVITE_LIST")
    T.eq(GE.Choices(GE.List()[1]), { "maybe", "no" })
    T.eq(errors, {})
  end)

  T.it("uses the list answer until the opened event supplies a status", function()
    Reset()
    local e = Event("Kern", 20, 0, { inviteType = 1 })
    local item = GE.List()[1]
    GE.Open(item)
    Fire("CALENDAR_OPEN_EVENT", "GUILD_EVENT")
    GE.Answer(item, "yes")
    T.eq(item.answer, "yes")
    T.eq(GE.Choices(item), { "remove" }, "the list status has not caught up with the answer")
    e.status = 7
    Fire("CALENDAR_UPDATE_INVITE_LIST")
    T.eq(GE.Choices(item), { "yes", "maybe" }, "an explicit calendar status takes precedence")
    T.eq(errors, {})
  end)

  T.it("lets who may edit set their own status and manage the others from a right-click", function()
    Reset()
    env.canEdit = true
    Event("Kern", 20, 0, { inviteType = 1, status = 3, creator = "Ran Fred", invites = {
      { name = "Ran Fred", classFilename = "MAGE", inviteStatus = 3, modStatus = "CREATOR", inviteIsMine = true },
      { name = "Au Tsch", classFilename = "WARRIOR", inviteStatus = 6 },
    } })
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("events")
    Fire("CALENDAR_OPEN_EVENT", "GUILD_EVENT")
    local item = GE.List()[1]
    T.eq(GE.Choices(item), { 4, 5, 8 }, "the calendar's statuses but the current one")
    GE.Answer(item, 8)
    T.eq(events[1].invites[1].inviteStatus, 8)
    Fire("CALENDAR_UPDATE_INVITE_LIST")
    T.eq(GE.Choices(GE.List()[1]), { 4, 5, 3 })
    -- the menu on Au Tsch: remove, moderator, the statuses, invite to the group
    local view = ns.UI.TabView("events")
    local au
    for _, invite in ipairs(GE.Detail(item.key).invites) do
      if invite.name == "Au Tsch" then au = invite end
    end
    view:NameMenu(env.UIParent, au)
    GE.SetStatus(item, au, 5)
    T.eq(events[1].invites[au.index].inviteStatus, 5)
    -- Warteposition gets a line of its own and a count in the top line
    Fire("CALENDAR_UPDATE_INVITE_LIST")
    local d = view.Detail
    local standby
    for _, row in ipairs(d.Rest) do
      if row:IsShown() and row:GetText():find("Warteposition", 1, true) then standby = row:GetText() end
    end
    T.truthy(standby and standby:find("Au Tsch", 1, true), "Au Tsch under Warteposition")
    T.truthy(d.TotalNo:GetText():find("1 Warteposition", 1, true))
    GE.SetModerator(item, au, true)
    T.eq(calls.SetModerator, 1)
    GE.RemoveInvite(item, au)
    T.eq(#events[1].invites, 1)
    ns.UI.SelectTab("chat")
    env.canEdit = nil
    T.eq(errors, {})
  end)

  T.it("opens nothing while Blizzard's calendar is shown", function()
    Reset()
    Event("Kern", 20, 0)
    calendarShown = true
    T.eq(GE.Open(GE.List()[1]), false)
    GE.Fill(true)
    RunTimers(2)
    GE.Fill(false)
    T.eq(calls.OpenEvent, nil)
    RunTimers(1) -- the timer still waiting ends the filling
    calendarShown = false
    GE.Fill(true)
    T.eq(calls.OpenEvent, 1)
    GE.Fill(false)
    RunTimers(2)
  end)

  -- the EVR claims sent since the last call
  local function Claims()
    for _ = 1, 50 do
      if ns.Sync.Waiting() == 0 then break end
      ns.Sync.Pump()
    end
    local assembler, found = P.NewAssembler(), {}
    for _, part in ipairs(sent) do
      local payload = P.AddPart(assembler, "x", part, 0)
      local envelope = payload and P.Decode(payload)
      if envelope and envelope.t == "EVR" then found[#found + 1] = envelope.d.k end
    end
    sent = {}
    return found
  end
  local msg = 0
  local function Receive(kind, data, sender)
    msg = msg + 1
    for _, part in ipairs(P.Chunk("e" .. msg, P.Encode(kind, data, "1.11.0"))) do
      Fire("CHAT_MSG_ADDON", "GUILDY", part, "GUILD", sender)
    end
  end
  local function KeyPress() GE.FlushGuild() end

  -- the EROL messages sent since the last call
  local function RoleMessages()
    for _ = 1, 50 do
      if ns.Sync.Waiting() == 0 then break end
      ns.Sync.Pump()
    end
    local assembler, found = P.NewAssembler(), {}
    for _, part in ipairs(sent) do
      local payload = P.AddPart(assembler, "x", part, 0)
      local envelope = payload and P.Decode(payload)
      if envelope and envelope.t == "EROL" then found[#found + 1] = envelope.d.e end
    end
    sent = {}
    return found
  end

  T.it("lets a member pick their role for an event and shares it with the guild", function()
    Reset()
    Event("Kern", 20, 0, { invites = {
      { name = "Ran Fred", classFilename = "DRUID", inviteStatus = 6, inviteIsMine = true },
      { name = "Au Tsch", classFilename = "ROGUE", inviteStatus = 6 },
      { name = "Makira Farron", classFilename = "PALADIN", inviteStatus = 6 },
    } })
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("events")
    Fire("CALENDAR_OPEN_EVENT", "GUILD_EVENT")
    local view = ns.UI.TabView("events")
    local d = view.Detail
    local item = GE.List()[1]
    sent = {}
    T.eq(d.Role:IsShown(), true, "signed up: the role button")
    T.truthy(d.Role:GetText():find("Auto", 1, true), d.Role:GetText())
    local function InColumn(role, name)
      for _, label in ipairs(d.Columns[role].Names) do
        if label:IsShown() and label.invite and label.invite.name == name then return true end
      end
      return false
    end
    T.eq(InColumn("tank", "Ran Fred"), false)
    -- the button's menu and the menu on a name: automatic and the three roles
    local W, menus = ns.Widgets, {}
    local openMenu = W.OpenMenu
    W.OpenMenu = function(_, list) menus[#menus + 1] = list end
    d.Role:GetScript("OnClick")(d.Role)
    if #menus == 0 then d.Role:GetScript("OnClick")(d.Role) end -- (the first click closed a menu still open)
    local au
    for _, label in ipairs(d.Columns.dps.Names) do
      if label:IsShown() and label.invite and label.invite.name == "Au Tsch" then au = label end
    end
    view:NameMenu(au, au.invite)
    W.OpenMenu = openMenu
    T.eq(#menus, 2)
    T.eq(#menus[1], 4)
    T.eq(menus[1][1].checked, true, "automatic")
    local roleTitle
    for _, entry in ipairs(menus[2]) do roleTitle = roleTitle or entry.text == ns.L.EV_MENU_ROLE end
    T.eq(roleTitle, true, "an officer sets the role of others in the name menu")
    menus[1][2].onClick() -- tank
    T.eq(InColumn("tank", "Ran Fred"), true)
    T.eq(GE.SetRole(item, "Ran Fred", "tank"), true, "again: a newer record")
    T.truthy(d.Role:GetText():find(ns.L.EV_PICK_TANK, 1, true), d.Role:GetText())
    local out = RoleMessages()
    T.eq(#out, 2)
    T.eq({ out[1][1].k, out[1][1].n, out[1][1].r, out[1][1].by }, { item.key, "Ran Fred", "tank", "Ran Fred" })
    -- the player holds an officer rank: they may set someone else's role too
    env.canEdit = false
    T.eq(GE.CanSetRole(item, "Au Tsch"), true)
    -- a member sets their own role, an officer someone else's, a member not someone else's
    Receive("EROL", { e = { { k = item.key, n = "Au Tsch", r = "heal", ts = ns.Now(), by = "Au Tsch" } } }, "Au Tsch")
    T.eq(GE.Role(item.key, "Au Tsch"), "heal")
    T.eq(InColumn("heal", "Au Tsch"), true)
    Receive("EROL", { e = { { k = item.key, n = "Makira Farron", r = "tank", ts = ns.Now(), by = "Au Tsch" } } }, "Au Tsch")
    T.eq(GE.Role(item.key, "Makira Farron"), nil, "not their own, not an officer")
    Receive("EROL", { e = { { k = item.key, n = "Au Tsch", r = "dps", ts = ns.Now() + 1, by = "Makira Farron" } } }, "Makira Farron")
    T.eq(GE.Role(item.key, "Au Tsch"), "dps", "an officer")
    -- the summary names them; one that lacks them gets them
    T.eq(ns.EventRoles.Digest(ns.GuildData()).n, 2)
    env.canEdit = nil
    ns.UI.SelectTab("chat")
    T.eq(errors, {})
  end)

  T.it("has a frame that sees every key press and passes it on", function()
    T.eq(GE.MakeCatcher(), true)
  end)

  T.it("reminds 30 minutes before and posts once in guild chat on the next key press", function()
    Reset()
    Event("Kern", 19, 30)
    GE.Tick()
    local line = Find(printed, "Kern beginnt in 30 Min.")
    T.truthy(line, "local line")
    T.truthy(line:find("|Haddon:Guildy:events|h", 1, true), "with the link to the tab")
    RunTimers(1) -- the wait before the claim
    T.eq(Claims(), { "Kern@" .. E.Stamp(2026, 12, 4, 19, 30) })
    RunTimers(1) -- the two seconds for other claims
    T.eq(#chat, 0, "not from a timer: the game blocks it")
    T.eq(GE.Queued(), 1)
    KeyPress()
    T.eq(chat[1].text, "[Guildy] Kern beginnt in 30 Min. (19:30). Anmelden im Kalender.")
    T.eq(chat[1].kind, "GUILD")
    KeyPress()
    T.eq(#chat, 1, "once")
    printed = {}
    GE.Tick()
    RunTimers()
    T.eq(#printed, 0, "once per character")
  end)

  T.it("stays quiet when a smaller name key claims the same reminder", function()
    Reset()
    Event("Tiefschlund", 19, 30)
    GE.Tick()
    RunTimers(1)
    T.eq(#Claims(), 1)
    Receive("EVR", { k = "Tiefschlund@" .. E.Stamp(2026, 12, 4, 19, 30) }, "Alva Abendrot")
    RunTimers(1)
    KeyPress()
    T.eq(#chat, 0)
  end)

  T.it("still posts when only a larger name key claims", function()
    Reset()
    Event("Tiefschlund 2", 19, 30)
    GE.Tick()
    RunTimers(1)
    Receive("EVR", { k = "Tiefschlund 2@" .. E.Stamp(2026, 12, 4, 19, 30) }, "Zora Zwielicht")
    RunTimers(1)
    KeyPress()
    T.eq(#chat, 1)
  end)

  T.it("does not post when the line shows up in guild chat before the key press", function()
    Reset()
    Event("Baden", 19, 30)
    GE.Tick()
    RunTimers()
    T.eq(GE.Queued(), 1)
    Fire("CHAT_MSG_GUILD", "[Guildy] Baden beginnt in 30 Min. (19:30). Anmelden im Kalender.", "Au Tsch-Forever")
    KeyPress()
    T.eq(#chat, 0)
  end)

  T.it("does not claim when someone claimed first", function()
    Reset()
    Event("Angeln", 19, 30)
    Receive("EVR", { k = "Angeln@" .. E.Stamp(2026, 12, 4, 19, 30) }, "Zora Zwielicht")
    GE.Tick()
    RunTimers()
    T.eq(Claims(), {})
    T.eq(GE.Queued(), 0)
  end)

  T.it("never reminds of a declined event, but still helps post it", function()
    Reset()
    Event("Kern", 19, 30, { status = 2 })
    GE.Tick()
    T.eq(Find(printed, "Kern"), nil)
    RunTimers()
    KeyPress()
    T.eq(#chat, 1)
  end)

  T.it("reminds once with the real minutes after a late login, without posting", function()
    Reset()
    Event("Spät", 19, 10)
    GE.Tick()
    T.truthy(Find(printed, "Spät beginnt in 10 Min."))
    RunTimers()
    T.eq(Claims(), {})
    T.eq(GE.Queued(), 0)
  end)

  T.it("does neither with both options off", function()
    Reset()
    Event("Ruhig", 19, 30)
    ns.Settings().eventRemind, ns.Settings().eventPost = false, false
    GE.Tick()
    RunTimers()
    T.eq(#printed, 0)
    T.eq(GE.Queued(), 0)
    ns.Settings().eventRemind, ns.Settings().eventPost = nil, nil
  end)

  T.it("creates a sign-up event, then announces it with a click of its own", function()
    Reset()
    local stamp = E.Stamp(2026, 12, 11, 20, 0)
    local done
    ns.On("EVENTS", function(kind, key) if kind == "created" then done = key end end)
    T.eq(GE.Create({ title = " Geschmolzener Kern ", kind = "raid", stamp = stamp, description = "Feuerwiderstand mitbringen",
      locked = true }), true)
    T.eq(calls.AddEvent, 1)
    T.eq(created.title, "Schlachtzug: Geschmolzener Kern") -- no dungeon pictures: "other" with the type in front
    T.eq(created.type, 4)
    T.eq({ created.y, created.m, created.d, created.h, created.mi }, { 2026, 12, 11, 20, 0 })
    T.eq(created.locked, true)
    T.eq(#chat, 0, "the Create click is used up by AddEvent")
    T.eq(done, nil, "created once the server has it")
    Event(created.title, 20, 0, { d = 11, type = 4 })
    Fire("CALENDAR_UPDATE_GUILD_EVENTS")
    T.eq(done, "Schlachtzug: Geschmolzener Kern@" .. stamp)
    local item = GE.Find(done)
    T.eq(GE.CanAnnounce(item), true)
    T.eq(GE.Announce(item), true)
    T.eq(GE.CanAnnounce(item), true, "still shown")
    T.eq(GE.AnnounceWait(item.key), 300)
    T.eq(GE.Announce(item), false, "not again within 5 minutes")
    T.eq(chat[1].text, "[Guildy] Neues Ereignis: Schlachtzug: Geschmolzener Kern – Fr 11.12., 20:00. Anmelden im Kalender.")
    T.eq(#chat, 1)
    -- the guild's sign-up hint takes the place of Guildy's sentence, or leaves it out (Core/EventHint.lua)
    local guild = ns.GuildData()
    guild.eventHint = ns.EventHint.Build("Ran Fred", ns.Now(), "Anmelden im Discord.")
    clock = clock + 301
    T.eq(GE.Announce(item), true)
    T.eq(chat[2].text, "[Guildy] Erinnerung: Schlachtzug: Geschmolzener Kern – Fr 11.12., 20:00. Anmelden im Discord.")
    guild.eventHint = ns.EventHint.Build("Ran Fred", ns.Now(), "")
    clock = clock + 301
    T.eq(GE.Announce(item), true)
    T.eq(chat[3].text, "[Guildy] Erinnerung: Schlachtzug: Geschmolzener Kern – Fr 11.12., 20:00.")
    guild.eventHint = nil
    -- the box in the form: queued once the server lists it, out on the next key press
    chat = {}
    GE.Create({ title = "Mit Ansage", kind = "meeting", stamp = stamp + 120, announce = true })
    Event("Mit Ansage", 22, 0, { d = 11, type = 3 })
    Fire("CALENDAR_UPDATE_GUILD_EVENTS")
    T.eq(#chat, 0)
    T.truthy(GE.AnnounceWait("Mit Ansage@" .. (stamp + 120)) > 0, "the queued post starts the wait")
    GE.FlushGuild()
    T.eq(chat[1].text, "[Guildy] Neues Ereignis: Mit Ansage – Fr 11.12., 22:00. Anmelden im Kalender.")
    T.eq(GE.List()[1].kind, "raid")
    -- the list changes without CALENDAR_UPDATE_GUILD_EVENTS: found by looking each second
    done = nil
    GE.Create({ title = "Still", kind = "meeting", stamp = stamp + 60 })
    Event("Still", 21, 0, { d = 11, type = 3 })
    RunTimers(1)
    T.eq(done, "Still@" .. (stamp + 60))
    T.eq(errors, {})
  end)

  T.it("posts an event again after 5 minutes, as a reminder, for whoever may edit it", function()
    Reset()
    env.canEdit = true
    Event("Kartenabend", 21, 0, { d = 12, type = 3 })
    Fire("CALENDAR_UPDATE_GUILD_EVENTS")
    local item = GE.List()[1]
    local line = "[Guildy] Erinnerung: Kartenabend – Sa 12.12., 21:00. Anmelden im Kalender."
    T.eq(GE.CanAnnounce(item), true, "not the creator, but may edit it")
    T.eq(GE.Announce(item), true)
    T.eq(chat[#chat].text, line)
    clock = clock + 299
    T.eq(GE.Announce(item), false)
    clock = clock + 1
    T.eq(GE.AnnounceWait(item.key), 0)
    T.eq(GE.Announce(item), true)
    T.eq(chat[#chat].text, line)
    T.eq(#chat, 2)
    clock = clock + 300
    env.canEdit = false
    T.eq(GE.CanAnnounce(item), false, "neither creator nor allowed to edit")
    T.eq(GE.Announce(item), false)
    env.canEdit = true
    -- started meanwhile: the tab's list still says it has not (nothing refreshes it at the start time)
    nowT.monthDay, nowT.hour, nowT.minute = 12, 21, 1
    T.eq(item.started, false)
    T.eq(GE.CanAnnounce(item), false, "started")
    T.eq(GE.Announce(item), false)
    nowT.monthDay = 4
    T.eq(errors, {})
  end)

  T.it("takes the old-style 1 from CanEditGuildEvent as allowed", function()
    env.CanEditGuildEvent = function() return 1 end
    T.eq(GE.CanCreate(), true)
    env.CanEditGuildEvent = function() return nil end
    T.eq(GE.CanCreate(), false)
    env.CanEditGuildEvent = function() return true end
  end)

  T.it("shows why creating failed", function()
    Reset()
    local failed
    ns.On("EVENTS", function(kind, text) if kind == "error" then failed = text end end)
    T.eq({ GE.Create({ title = "", kind = "other", stamp = E.Stamp(2026, 12, 11, 20, 0) }) }, { nil, "name" })
    T.eq({ GE.Create({ title = "Alt", kind = "other", stamp = E.Stamp(2026, 12, 4, 18, 0) }) }, { nil, "past" })
    T.eq(GE.Create({ title = "Neu", kind = "meeting", stamp = E.Stamp(2026, 12, 11, 20, 0) }), true)
    T.eq(created.type, 3)
    Fire("CALENDAR_UPDATE_ERROR", "CALENDAR_ERROR_EVENT_PASSED")
    T.eq(failed, "Dieses Ereignis ist vorbei.")
    T.eq(GE.Creating(), false)
  end)

  T.it("makes the Events tab glow while an event was not seen yet", function()
    Reset()
    env.GuildyDB.eventSeen = nil
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("chat")
    Event("Neu im Kalender", 21, 0)
    Event("Schon beantwortet", 21, 30, { status = 6 })
    T.eq(GE.Unseen(), 1)
    Fire("CALENDAR_UPDATE_GUILD_EVENTS")
    T.eq(ns.UI.tabFlash.events, true)
    ns.UI.SelectTab("events")
    T.eq(ns.UI.tabFlash.events, nil)
    T.eq(GE.Unseen(), 0)
    ns.UI.SelectTab("chat")
    Fire("CALENDAR_UPDATE_GUILD_EVENTS")
    T.eq(ns.UI.tabFlash.events, nil, "seen stays seen")
    Event("Noch eins", 22, 0)
    Fire("CALENDAR_UPDATE_GUILD_EVENTS")
    T.eq(ns.UI.tabFlash.events, true)
    ns.UI.SelectTab("events")
    ns.UI.SelectTab("chat")
    -- /guildy events glow: on at once, off once the tab is opened
    env.SlashCmdList.GUILDY("events glow")
    T.eq(ns.UI.tabFlash.events, true)
    ns.UI.SelectTab("events")
    T.eq(ns.UI.tabFlash.events, nil)
    ns.UI.SelectTab("chat")
    T.eq(errors, {})
  end)

  T.it("draws the tab with events, a picked event and the form", function()
    Reset()
    Event("Kern", 20, 0, { invites = { { name = "Au Tsch", classFilename = "WARRIOR", inviteStatus = 6 } } })
    Event("Gildennews", 22, 0, { calendarType = "GUILD_ANNOUNCEMENT" })
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("events")
    Fire("CALENDAR_OPEN_EVENT", "GUILD_EVENT")
    local view = ns.UI.TabView("events")
    T.eq(view.picked, GE.List()[1].key)
    view:Pick(GE.List()[2].key)
    view:OpenForm()
    view:MoveDate(3)
    view:Submit()
    view:CloseForm()
    ns.UI.ShowEvents(GE.List()[1].key)
    -- the announce button: shown to whoever may edit the event, greyed out for 5 minutes after a post
    env.canEdit = true
    view:RenderDetail()
    local announce, item = view.Detail.Announce, view:PickedItem()
    T.eq(announce:IsShown(), true)
    T.eq(announce:IsEnabled(), true)
    T.eq(GE.Announce(item), true)
    view:RenderDetail()
    T.eq(announce:IsShown(), true)
    T.eq(announce:IsEnabled(), false)
    clock = clock + 300
    RunTimers()
    T.eq(announce:IsEnabled(), true, "back on its own once the wait is over")
    events = {}
    Fire("CALENDAR_UPDATE_GUILD_EVENTS")
    ns.UI.SelectTab("chat")
    T.eq(errors, {})
  end)

  T.it("opens the picked event when the list arrives after the tab opened", function()
    Reset()
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("events")
    T.eq(calls.OpenEvent, nil, "nothing to open yet")
    Event("Spaeter da", 21, 0, { invites = { { name = "Au Tsch", classFilename = "WARRIOR", inviteStatus = 6 } } })
    Fire("CALENDAR_UPDATE_GUILD_EVENTS")
    T.truthy((calls.OpenEvent or 0) >= 1, "opened once it is listed")
    Fire("CALENDAR_OPEN_EVENT", "GUILD_EVENT")
    T.eq(GE.Detail(GE.List()[1].key).counts.yes, 1)
    ns.UI.SelectTab("chat")
    RunTimers(2)
    T.eq(errors, {})
  end)

  T.it("does not loop when the calendar reports its lists while an event opens", function()
    Reset()
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("events")
    Event("Schleife", 21, 0)
    -- like the game: switching the month fires the list events at once
    env.onSetMonth = function() Fire("CALENDAR_UPDATE_EVENT_LIST") Fire("CALENDAR_UPDATE_GUILD_EVENTS") end
    Fire("CALENDAR_UPDATE_GUILD_EVENTS")
    T.truthy((calls.OpenEvent or 0) >= 1 and calls.OpenEvent <= 3, "opened, not again and again: " .. tostring(calls.OpenEvent))
    env.onSetMonth = nil
    ns.UI.SelectTab("chat")
    RunTimers(2)
    T.eq(errors, {})
  end)

  T.it("edits an event in the form and saves it", function()
    Reset()
    env.canEdit = true
    Event("Kern", 20, 0, { desc = "alt", type = 3 })
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("events")
    Fire("CALENDAR_OPEN_EVENT", "GUILD_EVENT")
    local view = ns.UI.TabView("events")
    local f = view.Form
    T.eq(GE.CanEdit(view:PickedItem()), true)
    view:OpenForm(view:PickedItem())
    T.eq(f.Name:GetText(), "Kern")
    T.eq(f.Desc.EditBox:GetText(), "alt")
    T.eq(f.kind, "meeting")
    T.eq({ f.hour, f.minute }, { 20, 0 })
    -- the edit box keeps what is typed: set it the way a player would
    f.Name:SetText("Kern neu")
    f.hour = 21
    created = {}
    view:Submit()
    T.eq(calls.UpdateEvent, 1)
    T.eq(events[1].title, "Kern neu")
    T.eq(events[1].h, 21)
    T.eq(calls.AddEvent, nil, "no new event")
    Fire("CALENDAR_UPDATE_GUILD_EVENTS")
    T.eq(view.picked, "Kern neu@" .. E.Stamp(2026, 12, 4, 21, 0))
    T.eq(f:IsShown(), false)
    ns.UI.SelectTab("chat")
    env.canEdit = nil
    T.eq(errors, {})
  end)

  T.it("deletes an event after asking", function()
    Reset()
    env.canEdit = true
    Event("Weg", 20, 0)
    Event("Bleibt", 21, 0)
    local list = GE.List()
    T.eq(GE.Delete(list[1]), true)
    T.eq(calls.Remove, 1)
    T.eq(#events, 1)
    T.eq(events[1].title, "Bleibt")
    env.canEdit = nil
    T.eq(GE.CanEdit(GE.List()[1]), false)
    T.eq(errors, {})
  end)

  T.it("shows Delete without Edit where the calendar lets the player remove but not edit (guild master)", function()
    Reset()
    env.canEdit, env.canRemove = false, true
    Event("Spam", 20, 0)
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("events")
    local view = ns.UI.TabView("events")
    local item = view:PickedItem()
    T.eq(GE.CanEdit(item), false)
    T.eq(GE.CanRemove(item), true)
    T.eq(view.Detail.Edit:IsShown(), false)
    T.eq(view.Detail.Delete:IsShown(), true)
    T.eq(GE.Delete(item), true)
    T.eq(#events, 0)
    env.canEdit, env.canRemove = nil, nil
    ns.UI.SelectTab("chat")
    T.eq(errors, {})
  end)

  T.it("shows the signed-up in role columns and the rest in lines under them", function()
    Reset()
    Event("Kern", 20, 0, { invites = {
      { name = "Au Tsch", classFilename = "WARRIOR", inviteStatus = 6 },
      { name = "Makira Farron", classFilename = "MAGE", inviteStatus = 3 },
      { name = "Ran Fred", classFilename = "MAGE", inviteStatus = 8, inviteIsMine = true },
      { name = "Krag Fremd", classFilename = "ROGUE", inviteStatus = 2 },
    } })
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("events")
    Fire("CALENDAR_OPEN_EVENT", "GUILD_EVENT")
    local d = ns.UI.TabView("events").Detail
    T.eq(d.Total:GetText(), "2")
    T.truthy(d.TotalMaybe:GetText():find("1 vorläufig", 1, true))
    T.truthy(d.TotalNo:GetText():find("1 abgelehnt", 1, true))
    -- a mage is damage without talents known; the warrior's role is not known
    T.truthy(d.Columns.dps.Count:GetText():find("1", 1, true))
    T.truthy(d.Columns.tank.Count:GetText():find("0", 1, true))
    local lines = {}
    for _, line in ipairs(d.Rest) do
      if line:IsShown() then lines[#lines + 1] = line:GetText() end
    end
    T.eq(#lines, 3, "role unknown, tentative, declined")
    T.truthy(lines[1]:find("Au Tsch", 1, true))
    T.truthy(lines[2]:find("Ran Fred", 1, true))
    T.truthy(lines[3]:find("Krag Fremd", 1, true))
    ns.UI.SelectTab("chat")
    T.eq(errors, {})
  end)

  T.it("lists the signed-up in the order they answered, or A-Z after a click on a heading", function()
    Reset()
    local function At(h, mi) return { year = 2026, month = 12, monthDay = 3, hour = h, minute = mi } end
    Event("Kern", 20, 0, { invites = {
      { name = "Aa Erster", classFilename = "MAGE", inviteStatus = 6, answered = At(18, 30) },
      { name = "Yy Macher", classFilename = "MAGE", inviteStatus = 3, modStatus = "CREATOR" },
      { name = "Bb Ohne", classFilename = "MAGE", inviteStatus = 6 },
      { name = "Zz Frueh", classFilename = "MAGE", inviteStatus = 6, answered = At(9, 5) },
    } })
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("events")
    Fire("CALENDAR_OPEN_EVENT", "GUILD_EVENT")
    local d = ns.UI.TabView("events").Detail
    local col = d.Columns.dps
    local function Names()
      local list = {}
      for _, label in ipairs(col.Names) do
        if label:IsShown() and label.invite then list[#list + 1] = label.invite.name end
      end
      return table.concat(list, ", ")
    end
    T.eq(Names(), "Yy Macher, Zz Frueh, Aa Erster, Bb Ohne", "the creator, who answered first; no time last")
    T.truthy(col.Head:GetText():find("1-2-3", 1, true))
    -- the tooltip of a name says when they answered
    local lines, addLine = {}, env.GameTooltip.AddLine
    env.GameTooltip.AddLine = function(_, text) lines[#lines + 1] = text end
    col.Names[1]:GetScript("OnEnter")(col.Names[1])
    col.Names[2]:GetScript("OnEnter")(col.Names[2])
    env.GameTooltip.AddLine = addLine
    T.eq(lines[1], ns.L.EV_CREATED_IT)
    T.truthy(lines[2] and lines[2]:find("Do 03.12., 09:05", 1, true), tostring(lines[2]))
    col.Sort:GetScript("OnClick")(col.Sort)
    T.eq(ns.Settings().eventOrder, "name")
    T.eq(Names(), "Aa Erster, Bb Ohne, Yy Macher, Zz Frueh")
    T.truthy(col.Head:GetText():find("A-Z", 1, true))
    col.Sort:GetScript("OnClick")(col.Sort)
    T.eq(ns.Settings().eventOrder, nil)
    ns.UI.SelectTab("chat")
    T.eq(errors, {})
  end)

  T.it("picks a dungeon in the form and finds it again in the title", function()
    Reset()
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("events")
    local view = ns.UI.TabView("events")
    local f = view.Form
    view:OpenForm()
    f.Type.buttons[2]:GetScript("OnClick")(f.Type.buttons[2]) -- Dungeon
    T.eq(f.kind, "dungeon")
    T.eq(f.Picker:IsShown(), true)
    local names = {}
    for _, row in ipairs(f.PickList.items) do
      for _, dungeon in ipairs(row) do names[#names + 1] = dungeon.name end
    end
    T.truthy(#names > 0, "dungeons to pick")
    -- a click on a dungeon fills in the name
    local tile
    for _, row in pairs(f.PickList.rows) do
      for _, side in ipairs({ "Left", "Right" }) do
        if row[side].dungeon and row[side].dungeon.name == "Festung Krol'dok" then tile = row[side] end
      end
    end
    T.truthy(tile, "Festung Krol'dok in the picker")
    tile:GetScript("OnClick")(tile)
    T.eq(f.Name:GetText(), "Festung Krol'dok")
    T.eq(f.dungeon.key, "kroldok")
    f.Type.buttons[1]:GetScript("OnClick")(f.Type.buttons[1]) -- raid: the dungeon goes
    T.eq(f.dungeon, nil)
    f.Type.buttons[5]:GetScript("OnClick")(f.Type.buttons[5])
    T.eq(f.Picker:IsShown(), false)
    view:CloseForm()
    -- an event named after a dungeon shows as one, made by Guildy or in Blizzard's window
    Event("Festung Krol'dok Abend", 20, 0)
    Fire("CALENDAR_UPDATE_GUILD_EVENTS")
    local item = view:PickedItem()
    T.eq(item.kind, "dungeon")
    T.eq(item.dungeon.key, "kroldok")
    ns.UI.SelectTab("chat")
    T.eq(errors, {})
  end)

  -- the player's clock (date) so many hours from the realm's calendar (nowT)
  local function Clock(hours)
    local t = os.date("*t", os.time({ year = nowT.year, month = nowT.month, day = nowT.monthDay, hour = nowT.hour + hours,
      min = nowT.minute }))
    env.date = function(fmt, ts)
      if fmt == "*t" then return t end
      return os.date(fmt, ts)
    end
  end

  local function EventsView()
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("events")
    local view = ns.UI.TabView("events")
    view:Refresh()
    return view
  end

  local function Click(button)
    button:GetScript("OnClick")(button)
  end

  T.it("creates, reopens and edits a reviewed event independently of locking", function()
    Reset()
    env.canEdit = true
    local view = EventsView()
    view:OpenForm()
    local f = view.Form
    T.eq(f.Review:GetChecked(), false)
    f.Name:SetText("Kern")
    f.Review:SetChecked(true)
    f.Announce:SetChecked(false)
    f.Desc.EditBox:SetText(string.rep("a", 255))
    view:Submit()
    T.eq(calls.AddEvent, nil)
    T.eq(f.Error:GetText(), ns.L.EV_ERR_DESC)
    f.Desc.EditBox:SetText("Wasser")
    view:Submit()
    T.eq(calls.AddEvent, 1)
    T.eq(created.auto, false)
    T.eq(created.locked, nil)
    T.eq({ E.ReadDescription(created.desc) }, { "Wasser", true })
    local e = Event("Kern", created.h, created.mi, { d = created.d, desc = created.desc })
    Fire("CALENDAR_UPDATE_GUILD_EVENTS")
    Fire("CALENDAR_OPEN_EVENT", "GUILD_EVENT")
    T.eq(view.Detail.Review:IsShown(), true)
    T.eq(view.Detail.Total:GetText(), "0")
    view:OpenForm(view:PickedItem())
    T.eq(f.Desc.EditBox:GetText(), "Wasser")
    T.eq(f.Review:GetChecked(), true)
    f.Lock:SetChecked(true)
    view:Submit()
    Fire("CALENDAR_UPDATE_GUILD_EVENTS")
    Fire("CALENDAR_OPEN_EVENT", "GUILD_EVENT")
    T.eq({ E.ReadDescription(e.desc) }, { "Wasser", true })
    T.eq(GE.Choices(view:PickedItem()), {})
    T.eq(view.Detail.Invite:IsShown(), false)
    view:OpenForm(view:PickedItem())
    f.Review:SetChecked(false)
    f.Lock:SetChecked(false)
    view:Submit()
    Fire("CALENDAR_UPDATE_GUILD_EVENTS")
    Fire("CALENDAR_OPEN_EVENT", "GUILD_EVENT")
    T.eq(e.desc, "Wasser")
    T.eq(view.Detail.Review:IsShown(), false)
    T.eq(GE.Choices(view:PickedItem()), { "yes", "maybe" })
    env.canEdit = nil
    ns.UI.SelectTab("chat")
    T.eq(errors, {})
  end)

  T.it("signs up as pending, cannot confirm oneself, sees confirmation and can withdraw", function()
    Reset()
    env.canEdit = false
    local e = Event("Kern", 20, 0, { desc = E.Description("", true), inviteType = 1 })
    local view = EventsView()
    Fire("CALENDAR_OPEN_EVENT", "GUILD_EVENT")
    local item, d = view:PickedItem(), view.Detail
    Click(d.Buttons[1])
    T.eq(e.status, 6)
    e.invites = { { name = "Ran Fred", inviteStatus = 6, classFilename = "MAGE", inviteIsMine = true } }
    Fire("CALENDAR_UPDATE_INVITE_LIST")
    T.eq(d.Total:GetText(), "0")
    T.truthy(d.State:GetText():find(ns.L.EV_PENDING, 1, true))
    T.eq(d.Review.List.rows[1].Action:IsShown(), false)
    T.eq(d.Invite:IsShown(), false)
    T.eq(GE.Answer(item, 3), false)
    T.eq(GE.SetStatus(item, GE.Detail(item.key).invites[1], 3), false)
    T.eq(calls.SetInviteStatus, nil)
    e.invites[1].inviteStatus = 3 -- The agenda updates later.
    Fire("CALENDAR_UPDATE_INVITE_LIST")
    T.eq(d.Total:GetText(), "1")
    T.truthy(d.State:GetText():find(ns.L.EV_ST_CONFIRMED, 1, true))
    T.eq(GE.Choices(view:PickedItem()), { "remove" })
    Click(d.Buttons[1])
    e.invites = {}
    Fire("CALENDAR_UPDATE_INVITE_LIST")
    T.eq(d.Total:GetText(), "0")
    T.eq(GE.Choices(view:PickedItem()), { "yes", "maybe" })
    env.canEdit = nil
    ns.UI.SelectTab("chat")
    T.eq(errors, {})
  end)

  T.it("reviews a raid by sign-up time, confirms and moves to standby on calendar updates", function()
    Reset()
    env.canEdit = true
    local invites = { { name = "Zz First", classFilename = "MAGE", inviteStatus = 1, answered = nowT },
      { name = "Aa Maybe", inviteStatus = 8 } }
    for i = 1, 40 do invites[#invites + 1] = { name = "Mage " .. i, classFilename = "MAGE", inviteStatus = 6 } end
    Event("Kern", 20, 0, { desc = E.Description("", true), invites = invites })
    local view = EventsView()
    Fire("CALENDAR_OPEN_EVENT", "GUILD_EVENT")
    local item, d = view:PickedItem(), view.Detail
    local list = d.Review.List
    T.eq(#list.items, 42)
    T.eq(list.rows[1].Name.invite.name, "Zz First")
    T.eq(GE.Detail(item.key).counts.pending, 41)
    T.eq(list.rows[1].Action:IsShown(), true)
    Click(list.rows[1].Action)
    T.eq(invites[1].inviteStatus, 3)
    T.eq(d.Total:GetText(), "0", "waits for the server")
    Fire("CALENDAR_UPDATE_INVITE_LIST")
    T.eq(d.Total:GetText(), "1")
    T.eq(GE.Detail(item.key).counts.pending, 40)
    T.eq(list.items[41].name, "Zz First")
    T.eq(list.items[42].name, "Aa Maybe")
    list:SetHeight(1200)
    view:RenderDetail()
    Click(list.rows[41].Action)
    T.eq(invites[1].inviteStatus, 5)
    Fire("CALENDAR_UPDATE_INVITE_LIST")
    T.eq(d.Total:GetText(), "0")
    T.eq(list.rows[42].Action:IsShown(), false, "tentative is not a request")
    env.canEdit = nil
    ns.UI.SelectTab("chat")
    T.eq(errors, {})
  end)

  T.it("rechecks the open event, player, permission and status options on a confirmation click", function()
    Reset()
    env.canEdit = true
    local e = Event("Kern", 20, 0, { invites = { { name = "Au Tsch", inviteStatus = 6 } } })
    Event("Angeln", 21, 0, { invites = { { name = "Au Tsch", inviteStatus = 6 } } })
    local item = GE.List()[1]
    GE.Open(item)
    Fire("CALENDAR_OPEN_EVENT", "GUILD_EVENT")
    local invite = GE.Detail(item.key).invites[1]
    openedIndex = 2
    T.eq(GE.SetStatus(item, invite, 3), false)
    openedIndex = 1
    e.invites[1].name = "New Player"
    T.eq(GE.SetStatus(item, invite, 3), false)
    e.invites[1].name = "Au Tsch"
    T.eq(GE.SetStatus(item, invite, 1), false)
    env.canEdit = false
    T.eq(GE.SetStatus(item, invite, 3), false)
    env.canEdit = true
    nowT.hour = 20
    T.eq(GE.SetStatus(item, invite, 3), false)
    T.eq(calls.SetInviteStatus, nil)
    env.canEdit = nil
    T.eq(errors, {})
  end)

  T.it("whispers an online member and uses the calendar for a guest without changing either RSVP", function()
    Reset()
    env.canEdit = true
    local e = Event("Kern", 20, 0, { invites = {} })
    local view = EventsView()
    Fire("CALENDAR_OPEN_EVENT", "GUILD_EVENT")
    local item, d = view:PickedItem(), view.Detail
    T.eq(d.Invite:IsShown(), true)
    Click(d.Invite)
    local box = d.Invitation
    box.Edit:SetText("au-tsch")
    Click(box.Whisper)
    T.eq(#chat, 1)
    T.eq(chat[1], { kind = "WHISPER", target = "Au-Tsch", text = "[Guildy] Kern (2026-12-04 20:00) " .. ns.L.EV_INVITE_TEXT })
    T.eq({ GE.Invite(item, "Au Tsch") }, { nil, ns.L.EV_INVITE_RECENT })
    T.eq({ GE.Invite(item, "Makira Farron") }, { nil, ns.L.EV_INVITE_OFFLINE })
    T.eq(GE.Invite(item, "Ran Fred"), nil)
    T.eq(GE.Invite(item, "Au Tsch", true), nil)
    T.eq(GE.Invite(item, "Foo", true), nil)
    env.busy = true
    T.eq(GE.Invite(item, "Some One", true), nil)
    env.busy = nil
    T.eq(calls.EventInvite, nil)
    box.Edit:SetText("Some One")
    Click(box.Guest)
    T.eq(e.guest, "Some-One")
    T.eq(calls.EventInvite, 1)
    T.eq(#e.invites, 0)
    e.invites[1] = { name = "Some-One", inviteStatus = 0 }
    T.eq({ GE.Invite(item, "some one", true) }, { nil, ns.L.EV_INVITE_EXISTS })
    e.locked = true
    T.eq(GE.Invite(item, "New Person", true), nil)
    e.locked = false
    env.canEdit = false
    T.eq(GE.Invite(item, "New Person", true), nil)
    T.eq(calls.EventInvite, 1)
    T.eq(calls.SetInviteStatus, nil)
    T.eq(calls.EventSignUp, nil)
    env.canEdit = nil
    ns.UI.SelectTab("chat")
    T.eq(errors, {})
  end)

  T.it("links each personal invitation to the right event and never signs up on receipt", function()
    Reset()
    Event("Kern", 20, 0)
    Event("Kern", 21, 0)
    local list = GE.List()
    GE.MarkSeen(list)
    local first = "[Guildy] Kern (2026-12-04 20:00) You're invited!"
    Fire("CHAT_MSG_WHISPER", first, "Unknown Person")
    Fire("CHAT_MSG_WHISPER", world.SECRET, "Au-Tsch")
    T.eq(GE.Invited(list[1]), false)
    Fire("CHAT_MSG_WHISPER", first, "Au-Tsch")
    T.eq(GE.Invited(list[1]), true)
    T.eq(GE.Invited(list[2]), false)
    local link = Find(printed, GE.LINK):match("|H([^|]+)|h")
    Fire("CHAT_MSG_WHISPER", "[Guildy] Kern (2026-12-04 21:00) Einladung!", "Au-Tsch")
    T.eq(GE.Unseen(), 2)
    GE.reminded = list[2].key
    env.EventRegistry.callbacks.SetItemRef(nil, link)
    T.eq(ns.UI.TabView("events").picked, list[1].key)
    T.eq(calls.EventSignUp, nil)
    ns.UI.SelectTab("chat")
    GE.reminded = nil
    T.eq(errors, {})
  end)

  T.it("handles an invite that beats the calendar update and selects that event on the next J", function()
    Reset()
    env.CommunitiesFrame:Hide()
    Event("Earlier", 20, 0)
    Fire("CHAT_MSG_WHISPER", "[Guildy] Later (2026-12-04 21:00) Invitation!", "Au-Tsch")
    Event("Later", 21, 0)
    RunTimers(3)
    local key = GE.List()[2].key
    local link = Find(printed, GE.LINK):match("|H([^|]+)|h")
    env.EventRegistry.callbacks.SetItemRef(nil, link)
    T.eq(ns.UI.IsShown(), false)
    env.CommunitiesFrame:Show()
    T.eq(ns.UI.Current(), "events")
    T.eq(ns.UI.TabView("events").picked, key)
    T.eq(calls.EventSignUp, nil)
    ns.UI.SelectTab("chat")
    T.eq(errors, {})
  end)

  local function QueueReview(status)
    Reset()
    env.canEdit = true
    local invite = { name = "Au Tsch", inviteStatus = status }
    Event("Kern", 20, 0, { desc = E.Description("", true), invites = { invite } })
    Event("Other", 21, 0)
    Event("Not scanned", 22, 0)
    local view = EventsView()
    GE.Fill(false)
    RunTimers(1)
    local list = GE.List()
    view:Pick(list[1].key)
    Fire("CALENDAR_OPEN_EVENT", "GUILD_EVENT")
    GE.Open(list[2])
    Fire("CALENDAR_OPEN_EVENT", "GUILD_EVENT")
    Click(view.Detail.Review.List.rows[1].Action)
    T.eq(calls.SetInviteStatus, nil)
    T.eq(openedIndex, 1)
    return invite
  end

  T.it("confirms once when reopening the reviewed event takes more than three seconds", function()
    local invite = QueueReview(6)
    clock = clock + 5
    GE.Fill(true)
    T.eq(openedIndex, 1, "the background scan waits for the confirmation")
    Fire("CALENDAR_OPEN_EVENT", "GUILD_EVENT")
    T.eq(invite.inviteStatus, 3)
    RunTimers(1)
    T.eq(openedIndex, 3, "the background scan resumes")
    T.eq(calls.SetInviteStatus, 1)
    T.eq(Find(printed, ns.L.EV_ERR_STATUS), nil)
    ns.UI.SelectTab("chat")
    env.canEdit = nil
    T.eq(errors, {})
  end)

  T.it("reports a timed out standby click and ignores a late open", function()
    local invite = QueueReview(3)
    clock = clock + GE.ACTION_TIMEOUT
    RunTimers(1)
    T.truthy(Find(printed, ns.L.EV_ERR_STATUS))
    printed = {}
    Fire("CALENDAR_OPEN_EVENT", "GUILD_EVENT")
    T.eq(invite.inviteStatus, 3)
    T.eq(calls.SetInviteStatus, nil)
    T.eq(Find(printed, ns.L.EV_ERR_STATUS), nil)
    ns.UI.SelectTab("chat")
    env.canEdit = nil
    T.eq(errors, {})
  end)

  T.it("reports a superseded confirmation without applying it on a later open", function()
    local invite = QueueReview(6)
    local list = GE.List()
    GE.Open(list[2])
    T.truthy(Find(printed, ns.L.EV_ERR_STATUS))
    GE.Open(list[1])
    Fire("CALENDAR_OPEN_EVENT", "GUILD_EVENT")
    T.eq(calls.SetInviteStatus, nil)
    T.eq(invite.inviteStatus, 6)
    ns.UI.SelectTab("chat")
    env.canEdit = nil
    T.eq(errors, {})
  end)

  T.it("shows event times on the player's clock, with the server's behind", function()
    Reset()
    Clock(6)
    Event("Kern", 20, 0) -- Friday the 4th on the realm, Saturday 02:00 here
    local view = EventsView()
    local item = GE.List()[1]
    T.eq(item.key, "Kern@" .. E.Stamp(2026, 12, 4, 20, 0), "the key stays the realm's")
    local when = view.Detail.When:GetText()
    T.truthy(when:find("Sa 05.12.", 1, true), when)
    T.truthy(when:find("02:00 (Server Fr 04.12., 20:00)", 1, true), when)
    local day, sub
    for _, row in pairs(view.List.rows) do
      if row.item and row.item.key == item.key then day, sub = row.Day:GetText(), row.Sub:GetText() end
    end
    T.eq(tostring(day), "5")
    T.truthy(sub:find("02:00", 1, true), sub)
    -- the same day: the time alone
    Clock(1)
    view:Refresh()
    when = view.Detail.When:GetText()
    T.truthy(when:find("21:00 (Server 20:00)", 1, true), when)
    -- in the realm's time zone: only the time
    Clock(0)
    view:Refresh()
    when = view.Detail.When:GetText()
    T.truthy(when:find("Fr 04.12.  ·  20:00", 1, true), when)
    T.eq(when:find("Server", 1, true), nil)
    Clock(0)
    -- the date order the player picked in the options, with the menu there (UI/Options.lua)
    local items = ns.UI.DateStyleItems()
    T.eq(#items, 4)
    T.eq(items[1].checked, true)
    items[3].onClick() -- 04/12/2026
    T.eq(ns.Settings().dateStyle, "slash")
    T.truthy(view.Detail.When:GetText():find("Fr 04/12  ·  20:00", 1, true), view.Detail.When:GetText())
    items[4].onClick() -- 12/04/2026
    T.truthy(view.Detail.When:GetText():find("Fr 12/04  ·  20:00", 1, true), view.Detail.When:GetText())
    T.eq(ns.UI.DateStyleItems()[4].checked, true)
    items[1].onClick()
    T.eq(ns.Settings().dateStyle, nil)
    ns.UI.SelectTab("chat")
    T.eq(errors, {})
  end)

  T.it("stays on calendar time when the client has no calendar time to compare with", function()
    Reset()
    Clock(6)
    local dt = env.C_DateAndTime
    env.C_DateAndTime = nil
    T.eq(GE.Shift(), 0)
    env.C_DateAndTime = dt
    T.eq(GE.Shift(), 360)
    Clock(0)
  end)

  T.it("groups by the player's week", function()
    Reset()
    Clock(6)
    Event("Sonntag", 20, 0, { d = 6 }) -- Monday 02:00 here
    local view = EventsView()
    T.eq(view.List.items[1].header, ns.L.EV_GROUP_NEXT)
    Clock(0)
    view:Refresh()
    T.eq(view.List.items[1].header, ns.L.EV_GROUP_WEEK)
    ns.UI.SelectTab("chat")
    T.eq(errors, {})
  end)

  T.it("takes local time in the form and saves the realm's", function()
    Reset()
    Clock(2)
    local view = EventsView()
    local f = view.Form
    view:OpenForm()
    f.Name:SetText("Angeln")
    f.day, f.hour, f.minute = math.floor(E.Stamp(2026, 12, 12) / 1440), 1, 30
    view:FormChanged()
    T.truthy(f.Relative:GetText():find("Server Fr 11.12., 23:30", 1, true), f.Relative:GetText())
    view:Submit()
    T.eq({ created.m, created.d, created.h, created.mi }, { 12, 11, 23, 30 })
    GE.Reset()
    view:CloseForm()
    -- past is past on both clocks
    view:OpenForm()
    f.day, f.hour, f.minute = math.floor(E.Stamp(2026, 12, 4) / 1440), 20, 0 -- here it is 21:00
    view:FormChanged()
    T.truthy(f.Relative:GetText():find(ns.L.EV_ERR_PAST, 1, true))
    view:CloseForm()
    Clock(0)
    ns.UI.SelectTab("chat")
    T.eq(errors, {})
  end)

  T.it("keeps the event's time when editing", function()
    Reset()
    Clock(6)
    env.canEdit = true
    Event("Kern", 20, 0)
    local view = EventsView()
    local f = view.Form
    view:OpenForm(view:PickedItem())
    Fire("CALENDAR_OPEN_EVENT", "GUILD_EVENT")
    T.eq({ f.hour, f.minute }, { 2, 0 })
    created = {}
    view:Submit()
    T.eq({ created.m, created.d, created.h, created.mi }, { 12, 4, 20, 0 })
    GE.Reset()
    view:CloseForm()
    env.canEdit = nil
    Clock(0)
    ns.UI.SelectTab("chat")
    T.eq(errors, {})
  end)

  T.it("keeps guild chat on server time", function()
    Reset()
    Clock(6)
    Event("Baden", 19, 30)
    GE.Tick()
    RunTimers()
    KeyPress()
    T.truthy(chat[1] and chat[1].text:find("(19:30)", 1, true))
    Clock(0)
    T.eq(errors, {})
  end)
end)
