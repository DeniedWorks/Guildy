-- The guild's sign-up hint between Guildy users in the stubbed client (tests/wow.lua): an officer sets it in
-- the Events tab and it goes out with one EVH message, it is taken from officers only, the newest wins, and a
-- summary that knows an older one is offered it once. Roster: Ran Fred (the player) and Makira Farron are
-- rank 1 "Offizier", Au Tsch rank 2 "Haifutter".
local T = ...

local clock = 1000
local now = 1700000000
local sent = {}
local officerOrders = { [1] = true, [2] = true } -- rank order (rank index + 1) whose flags allow officer chat

local function Setup(env)
  env.GetTime = function() return clock end
  env.GetServerTime = function() return now end
  env.C_ChatInfo.SendAddonMessage = function(_, text) sent[#sent + 1] = text end
  env.C_GuildInfo.GuildControlGetRankFlags = function(order) return { true, true, officerOrders[order] == true } end
end
local world = dofile(T.testsDir .. "/wow.lua")(T, { setup = Setup })
local env, ns, errors = world.env, world.ns, world.errors
local Fire, RunTimers = world.Fire, world.RunTimers
local P = ns.Protocol

local function SendAll()
  for _ = 1, 200 do
    if ns.Sync.Waiting() == 0 then return end
    clock = clock + 20
    ns.Sync.Pump()
  end
end

-- The messages of a kind sent since the last call
local function Messages(kind)
  SendAll()
  local assembler, found = P.NewAssembler(), {}
  for _, part in ipairs(sent) do
    local payload = P.AddPart(assembler, "x", part, 0)
    local envelope = payload and P.Decode(payload)
    if envelope and envelope.t == kind then found[#found + 1] = envelope.d end
  end
  sent = {}
  return found
end

local msg = 0
local function Receive(kind, data, sender)
  msg = msg + 1
  for _, part in ipairs(P.Chunk("h" .. msg, P.Encode(kind, data))) do
    Fire("CHAT_MSG_ADDON", "GUILDY", part, "GUILD", sender)
  end
end

T.describe("Event sign-up hint between Guildy users", function()
  Fire("ADDON_LOADED", "Guildy")
  Fire("PLAYER_LOGIN")
  Fire("GUILD_ROSTER_UPDATE")
  RunTimers()
  Messages("EVH")
  local L = ns.L

  T.it("lets officers set it in the Events tab and sends it with one EVH message", function()
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("events")
    local view = ns.UI.TabView("events")
    T.truthy(view.HintButton:IsShown(), "the button for officers")
    view.HintButton:GetScript("OnClick")(view.HintButton)
    local box = env.GuildyEventHintBox
    T.truthy(box and box:IsShown(), "the box opens")
    T.eq(box.Edit:GetText(), L.EV_SIGNUP, "Guildy's own sentence to start from")
    now = now + 10
    box.Edit:SetText("  Sign up in Discord.  ")
    box.Edit:GetScript("OnEnterPressed")(box.Edit)
    T.eq(box:IsShown(), false)
    T.eq(ns.EventHint.Text(ns.GuildData()), "Sign up in Discord.")
    local messages = Messages("EVH")
    T.eq(#messages, 1)
    T.eq({ messages[1].a.t, messages[1].a.by, messages[1].a.ts }, { "Sign up in Discord.", "Ran Fred", now })
    -- not an officer any more: no button
    officerOrders[2] = nil
    view:Refresh()
    T.eq(view.HintButton:IsShown(), false)
    officerOrders[2] = true
    view:Refresh()
    T.eq(errors, {})
  end)

  T.it("takes a newer hint from an officer only, whoever relays it", function()
    Receive("EVH", { a = { ts = now + 5, by = "Au Tsch", t = "Not an officer" } }, "Au-Tsch")
    T.eq(ns.EventHint.Text(ns.GuildData()), "Sign up in Discord.")
    Receive("EVH", { a = { ts = now - 5, by = "Makira Farron", t = "Older" } }, "Makira-Farron")
    T.eq(ns.EventHint.Text(ns.GuildData()), "Sign up in Discord.")
    now = now + 10
    Receive("EVH", { a = { ts = now, by = "Makira Farron", t = "" } }, "Au-Tsch") -- relayed
    T.eq(ns.EventHint.Text(ns.GuildData()), "")
    T.eq(errors, {})
  end)

  T.it("offers it to a summary that knows an older one, once", function()
    Messages("EVH")
    local mine = ns.EventHint.Digest(ns.GuildData())
    Receive("SUM", { d = {}, a = mine - 100 }, "Au-Tsch")
    RunTimers()
    local messages = Messages("EVH")
    T.eq(#messages, 1)
    T.eq(messages[1].a.ts, mine)
    Receive("SUM", { d = {}, a = mine - 100 }, "Au-Tsch")
    RunTimers()
    T.eq(#Messages("EVH"), 0, "the same pair again")
    Receive("SUM", { d = {}, a = mine }, "Makira-Farron")
    Receive("SUM", { d = {} }, "Makira-Farron") -- a Guildy before it
    RunTimers()
    T.eq(#Messages("EVH"), 0)
    -- and sends its own time in the summary
    ns.Sync.SendSummary()
    RunTimers()
    local summaries = Messages("SUM")
    T.truthy(#summaries >= 1, "summary sent")
    T.eq(summaries[1].a, mine)
    T.eq(errors, {})
  end)

  T.it("brings Guildy's own sentence back for the guild", function()
    now = now + 10
    ns.UI.EditEventHint()
    local box = env.GuildyEventHintBox
    T.eq(box.Edit:GetText(), "", "the guild's empty hint")
    box.Own:GetScript("OnClick")(box.Own)
    T.eq(ns.EventHint.Text(ns.GuildData()), nil)
    T.eq(ns.EventHint.Digest(ns.GuildData()), now)
    T.eq(#Messages("EVH"), 1)
    T.eq(errors, {})
  end)
end)
