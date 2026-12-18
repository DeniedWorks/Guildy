-- Load smoke test: loads every TOC file in order against permissive WoW stubs (any frame method
-- exists), fires the startup events, opens the window and every tab, and fails on any Lua error,
-- including errors reported through geterrorhandler (ns.SafeCall).
local T = ...

local world = dofile(T.testsDir .. "/wow.lua")(T)
local env, ns, errors = world.env, world.ns, world.errors
local Fire, RunTimers, SECRET = world.Fire, world.RunTimers, world.SECRET

T.describe("Widgets", function()
  T.it("defines every W.* helper the code uses", function()
    for _, file in ipairs(T.tocFiles()) do
      if file:match("^UI/") then
        for helper in T.readFile(T.addonDir .. "/" .. file):gmatch("W%.([A-Z]%w*)%(") do
          T.truthy(type(ns.Widgets[helper]) == "function", file .. " uses missing W." .. helper)
        end
      end
    end
  end)
end)

T.describe("Gamepad interface", function()
  -- In the gamepad interface the game hooks CreateFrame: every frame created with a parent makes it search
  -- the whole window it belongs to for buttons again. Guildy's tabs create thousands of frames: building
  -- the bank tab took 2.5 s (measured in game 2026-11-22). ns.CreateFrame attaches a plain frame after
  -- creating it, which the hook does not see.
  T.it("creates every frame through ns.CreateFrame", function()
    for _, file in ipairs(T.tocFiles()) do
      if file:match("^Core/") or file:match("^Game/") or file:match("^UI/") then
        local source = T.readFile(T.addonDir .. "/" .. file):gsub("%-%-[^\n]*", "")
        if file ~= "Core/Runtime.lua" then
          T.truthy(not source:find("[^%w_.]CreateFrame[%(,]"), file .. " calls CreateFrame directly")
        end
      end
    end
  end)

  T.it("keeps plain frames out of the game's hook while the gamepad interface is on", function()
    local saved, input = env.CreateFrame, env.InputUtil
    local parents = {}
    env.CreateFrame = function(kind, name, parent, template)
      parents[#parents + 1] = parent or "none"
      return saved(kind, name, parent, template)
    end
    local parent = saved("Frame")
    env.InputUtil = { IsGamepadUIEnabled = function() return true end }
    local plain = ns.CreateFrame("Button", nil, parent)
    local backdrop = ns.CreateFrame("Frame", nil, parent, "BackdropTemplate")
    local button = ns.CreateFrame("Button", nil, parent, "UIPanelButtonTemplate") -- its OnLoad needs no parent
    ns.CreateFrame("ScrollFrame", nil, parent, "UIPanelScrollFrameTemplate") -- a template may need its parent at once
    env.InputUtil = { IsGamepadUIEnabled = function() return false end }
    ns.CreateFrame("Button", nil, parent)
    T.eq(parents, { "none", "none", "none", parent, parent })
    T.eq({ plain:GetParent(), backdrop:GetParent(), button:GetParent() }, { parent, parent, parent })
    env.CreateFrame, env.InputUtil = saved, input
  end)
end)

T.describe("Secret values", function()
  T.it("checks a value for secret before comparing it", function()
    for _, file in ipairs(T.tocFiles()) do
      local source = T.readFile(T.addonDir .. "/" .. file)
      for name, other, checked in source:gmatch("([%w_.]+) [~=<>]=? (%S+) and not ns%.IsSecret%(([%w_.]+)%)") do
        T.truthy(other == "nil" or checked ~= name, file .. " compares " .. name .. " before checking it for secret")
      end
    end
  end)
end)

T.describe("Smoke", function()
  T.it("loads and starts", function()
    Fire("ADDON_LOADED", "Guildy")
    Fire("PLAYER_LOGIN")
    Fire("GUILD_ROSTER_UPDATE")
    RunTimers()
    T.eq(#ns.Roster.Members(), 3)
    T.eq(ns.GuildData().members["makira farron"].profs, {}) -- note "Heiler" mentions no profession
    T.eq(ns.GuildData().members["au tsch"].profs[393].src, "note")
    T.truthy(env.GuildyDB and env.GuildyDB.settings, "GuildyDB initialised")
    T.eq(errors, {})
  end)

  T.it("scans own skills", function()
    ns.TradeSkill.ScanSkills()
    local guild = ns.GuildData()
    T.eq(guild.members["ran fred"].profs[171].rank, 120)
    ns.TradeSkill.ScanOpen()
    ns.TradeSkill.Debug()
    -- recipe book of another member, opened through their profession link
    local linked = true
    env.C_TradeSkillUI = {
      GetAllRecipeIDs = function() return { 11, 12, 13 } end,
      GetRecipeInfo = function(id) return { learned = id ~= 13, icon = 5000 + id } end,
      GetBaseProfessionInfo = function() return { professionID = 171, professionName = "Alchimie", skillLevel = 99, maxSkillLevel = 150 } end,
      IsTradeSkillLinked = function() return linked, "Au-Tsch" end,
    }
    ns.TradeSkill.ScanOpen()
    T.eq(guild.members["au tsch"].profs[171].recipes, { 11, 12 })
    T.eq(guild.members["au tsch"].profs[171].src, "link")
    T.eq(ns.TradeSkill.RecipeIcon(11), 5011) -- the made item's icon, remembered from the open book
    T.eq(ns.TradeSkill.RecipeIcon(99), nil)
    T.eq(guild.members["ran fred"].profs[171].recipes, nil)
    -- the own skill levels (read on every skill-up) are the own character's, even while or after the
    -- book of another member was open (seen in game 2026-11-22: a member listed with the reader's alchemy)
    local auRank = guild.members["au tsch"].profs[171].rank
    ns.TradeSkill.ScanSkills()
    T.eq(guild.members["au tsch"].profs[171].rank, auRank)
    ns.TradeSkill.OnClose()
    ns.TradeSkill.ScanSkills()
    T.eq(guild.members["au tsch"].profs[171].rank, auRank)
    T.eq(guild.members["ran fred"].profs[171].rank, 120)
    -- own window again
    linked = false
    ns.TradeSkill.ScanOpen()
    T.eq(guild.members["ran fred"].profs[171].recipes, { 11, 12 })
    -- no IsTradeSkillLinked: a clicked link decides
    env.C_TradeSkillUI.IsTradeSkillLinked = nil
    ns.TradeSkill.OnLinkClicked("trade:Player-1-02:2259:171")
    env.C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionID = 171, skillLevel = 40, maxSkillLevel = 75 } end
    ns.TradeSkill.ScanOpen()
    T.eq(guild.members["makira farron"].profs[171].rank, 40)
    ns.TradeSkill.ProfDump()
    ns.TradeSkill.OnClose()
    -- A window opened by a link shows the book that was open before until the new one arrives. That
    -- book is nobody else's: not when it is another profession than the link asked for ...
    local au, makira = guild.members["au tsch"], guild.members["makira farron"]
    local book = { 21, 22, 23, 24, 25, 26, 27 }
    env.C_TradeSkillUI.GetAllRecipeIDs = function() return book end
    env.C_TradeSkillUI.GetRecipeInfo = function(id) return { learned = true, icon = 5000 + id } end
    env.C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionID = 197, skillLevel = 210, maxSkillLevel = 225 } end
    ns.TradeSkill.OnLinkClicked("trade:Player-1-02:2259:171") -- Makira's alchemy, the window still shows tailoring
    ns.TradeSkill.ScanOpen()
    T.eq(makira.profs[197], nil)
    T.eq(ns.TradeSkill.lastScan.stale, true)
    T.eq(makira.profs[171].rank, 40) -- what was known of her stays
    -- ... and not when it is, recipe for recipe, the book just read from another member
    ns.TradeSkill.OnClose()
    ns.TradeSkill.OnLinkClicked("trade:Player-1-03:3908:197") -- Au's tailoring: read
    ns.TradeSkill.ScanOpen()
    T.eq(au.profs[197].recipes, book)
    T.eq(ns.TradeSkill.lastScan.stale, nil)
    ns.TradeSkill.OnClose()
    ns.TradeSkill.OnLinkClicked("trade:Player-1-02:3908:197") -- Makira's tailoring: the window still shows Au's
    ns.TradeSkill.ScanOpen()
    T.eq(makira.profs[197], nil)
    T.eq(ns.TradeSkill.lastScan.stale, true)
    -- her own book arrives: read
    book = { 21, 22, 23, 24, 25, 26 }
    env.C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionID = 197, skillLevel = 180, maxSkillLevel = 225 } end
    ns.TradeSkill.ScanOpen()
    T.eq(makira.profs[197].rank, 180)
    T.eq(ns.TradeSkill.lastScan.stale, nil)
    -- the window names its owner, and it is not who the link was for: nothing is read
    ns.TradeSkill.OnClose()
    env.C_TradeSkillUI.IsTradeSkillLinked = function() return true, "Au-Tsch" end
    env.C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionID = 171, skillLevel = 77, maxSkillLevel = 150 } end
    ns.TradeSkill.OnLinkClicked("trade:Player-1-02:2259:171")
    ns.TradeSkill.ScanOpen()
    T.eq(makira.profs[171].rank, 40)
    T.eq(au.profs[171].rank, 99)
    T.truthy(tostring(ns.TradeSkill.lastScan.path):find("outside", 1, true), "not scanned")
    ns.TradeSkill.OnClose()
    -- wrong professions are thrown away by hand; nothing read or received before comes back
    local before = ns.Now()
    T.eq(ns.TradeSkill.Forget(ns.Roster.Find("Makira Farron")), true)
    T.eq(next(makira.profs), nil)
    T.eq(makira.profsCleared, before)
    T.eq(ns.Professions.Merge(makira, 197, ns.Professions.ValidateRecord({ ts = before, src = "relay", rank = 300, max = 300 }), {}), false)
    T.eq(ns.Professions.Merge(makira, 197, ns.Professions.ValidateRecord({ ts = before + 5, src = "relay", rank = 180, max = 225 }), {}), true)
    T.eq(makira.profs[197].rank, 180)
    makira.profs[197], makira.profsCleared = nil, nil
    T.eq(ns.TradeSkill.Forget({ key = "nobody here" }), false)
    env.C_TradeSkillUI = nil
    local opened
    env.SetItemRef = function(link) opened = link end
    ns.TradeSkill.Probe("Makira Farron Alchemie")
    T.eq(opened, "trade:Player-1-02:2259:171")
    local au = ns.Roster.Find("Au Tsch")
    T.eq(ns.TradeSkill.CanOpenBook(au), true)
    T.eq(ns.TradeSkill.CanOpenBook(ns.Roster.Find("Makira Farron")), false) -- offline
    T.eq(ns.TradeSkill.OpenBook(au, 197), true)
    T.eq(opened, "trade:Player-1-03:3908:197")
    env.SetItemRef = nil
    T.eq(errors, {})
  end)

  T.it("reads own specializations and cooldowns, infers others from their books", function()
    local guild = ns.GuildData()
    local saved = { env.GetProfessions, env.GetProfessionInfo, env.IsSpellKnown, env.C_Spell, env.C_Container,
      env.GetTradeSkillLine, env.GetNumTradeSkills, env.GetTradeSkillInfo, env.GetTradeSkillRecipeLink,
      env.GetTradeSkillCooldown, env.C_TradeSkillUI }
    local known = { [20222] = true, [17187] = true }
    env.GetProfessions = function() return 1 end
    env.GetProfessionInfo = function() return "Ingenieurskunst", nil, 230, 300, nil, nil, 202 end
    env.IsSpellKnown = function(id) return known[id] == true end
    env.C_Spell = {
      GetSpellName = function(id) return "Rezept " .. id end,
      GetSpellCooldown = function(id)
        if id == 17187 then return { startTime = 990, duration = 3600 } end
        return { startTime = 0, duration = 0 }
      end,
    }
    local now = ns.Now()
    -- the own specialization, from the game itself
    ns.TradeSkill.ScanSkills()
    local me = guild.members["ran fred"]
    T.eq(me.profs[202].spec, { id = 20222, src = "known", ts = now })
    -- the same answer again (every skill-up scans): no news, the record is not sent again
    env.GetServerTime = function() return now + 5 end
    ns.TradeSkill.ScanSkills()
    T.eq(me.profs[202].ts, now)
    T.eq(me.profs[202].spec.id, 20222)
    -- a client that answers with secret values cannot tell: nothing is stored, least of all "none"
    env.IsSpellKnown = function() return SECRET end
    ns.TradeSkill.ScanSkills()
    T.eq(me.profs[202].spec.id, 20222)
    env.IsSpellKnown = function(id) return known[id] == true end
    -- unlearned: the game says so, and it counts
    known[20222] = nil
    env.GetServerTime = function() return now + 10 end
    ns.TradeSkill.ScanSkills()
    T.eq(me.profs[202].spec, { id = 0, src = "known", ts = now + 10 })
    env.GetServerTime = function() return now end
    known[20222] = true
    -- cooldowns: Arcanite from the spell, the Salt Shaker from the bags
    env.C_Container = {
      GetContainerNumSlots = function(bag) return bag == 0 and 2 or 0 end,
      GetContainerItemID = function(bag, slot) return (bag == 0 and slot == 2) and 15846 or nil end,
      GetContainerItemCooldown = function() return 400, 7200 end,
    }
    -- crafts learned by an older version (mostly the global cooldown) are dropped once
    env.GuildyDB.cooldownSpells, env.GuildyDB.cooldownSpellsRev = { [7777] = 333 }, nil
    ns.GameCooldowns.Read()
    T.eq(env.GuildyDB.cooldownSpells, {})
    T.eq(guild.cooldowns["ran fred"].cd[17187], now + 3590)
    T.eq(guild.cooldowns["ran fred"].cd[19566], now + 6600)
    T.eq(guild.cooldowns["ran fred"].cd[18560], nil) -- not known: not listed
    -- the game hands out secret values at times (seen in game 2026-11-13): nothing is compared, the
    -- stored reading stays as it was
    local spellCooldown, itemCooldown = env.C_Spell.GetSpellCooldown, env.C_Container.GetContainerItemCooldown
    env.C_Spell.GetSpellCooldown = function() return { startTime = SECRET, duration = SECRET } end
    env.C_Container.GetContainerItemCooldown = function() return SECRET, SECRET end
    ns.GameCooldowns.Read()
    T.eq(guild.cooldowns["ran fred"].cd[17187], now + 3590)
    T.eq(guild.cooldowns["ran fred"].cd[19566], now + 6600)
    env.C_Spell.GetSpellCooldown, env.C_Container.GetContainerItemCooldown = spellCooldown, itemCooldown
    -- a cooldown begun before the client started: the game hands out a start that ran over 2^32 ms,
    -- 49.7 days in the future (seen in game 2026-11-13: "in 51 Tg." for Arcanite)
    local WRAP = 2 ^ 32 / 1000
    env.C_Spell.GetSpellCooldown = function(id)
      if id == 17187 then return { startTime = 1000 - 3600 + WRAP, duration = 47 * 3600 } end
      return { startTime = 0, duration = 0 }
    end
    env.C_Container.GetContainerItemCooldown = function() return 1000 - 600 + WRAP, 71 * 3600 end
    ns.GameCooldowns.Read()
    T.eq(guild.cooldowns["ran fred"].cd[17187], now + 46 * 3600) -- begun an hour ago, 47 h long
    T.eq(guild.cooldowns["ran fred"].cd[19566], now + 71 * 3600 - 600 - 1000 + 1000)
    env.C_Spell.GetSpellCooldown, env.C_Container.GetContainerItemCooldown = spellCooldown, itemCooldown
    ns.GameCooldowns.Read() -- back to the readings the steps below expect
    -- a craft with a cooldown in the own window is learned and counts even when the spell says nothing
    env.C_TradeSkillUI = { IsTradeSkillLinked = function() return false end }
    env.GetTradeSkillLine = function() return "Ingenieurskunst", 230, 300 end
    env.GetNumTradeSkills = function() return 1 end
    env.GetTradeSkillInfo = function() return "Gadget", "optimal" end
    env.GetTradeSkillRecipeLink = function() return "|cffffffff|Henchant:99999|h[Gadget]|h|r" end
    -- right after a cast the window reports the global cooldown for every recipe: none is learned
    -- (seen in game 2026-11-14: every enchant listed as a cooldown)
    env.GetTradeSkillCooldown = function() return 1.4 end
    ns.TradeSkill.ScanOpen()
    T.eq(env.GuildyDB.cooldownSpells[99999], nil)
    env.GetTradeSkillCooldown = function() return 600 end
    ns.TradeSkill.ScanOpen()
    T.eq(env.GuildyDB.cooldownSpells[99999], 202)
    ns.GameCooldowns.Read()
    T.eq(guild.cooldowns["ran fred"].cd[99999], now + 600)
    -- another member's book with a Goblin-only recipe: their specialization, inferred
    env.C_TradeSkillUI = nil
    local au = guild.members["au tsch"]
    au.profs[202] = { ts = now, src = "relay", rank = 210, recipes = { 1, 12760 } }
    ns.TradeSkill.InferAll()
    T.eq(au.profs[202].spec, { id = 20222, src = "book", ts = now })
    -- names for the script, in the client's language, only once the script asked for them
    env.GetLocale = function() return "deDE" end
    ns.TradeSkill.RememberNames()
    T.eq(env.GuildyDB.recipeNames, nil)
    env.GuildyDB.settings.recipeNames = true
    ns.TradeSkill.RememberNames()
    T.eq(env.GuildyDB.recipeNames.locale, "deDE")
    T.eq(env.GuildyDB.recipeNames.names[12760], "Rezept 12760")
    T.eq(env.GuildyDB.recipeNames.names[20222], "Rezept 20222") -- the specializations too
    -- names the script could not translate: Guildy looks for them among the game's spells and keeps
    -- each that belongs to exactly one spell
    local spellName = env.C_Spell.GetSpellName
    env.C_Spell.GetSpellName = function(id)
      if id == 100 or id == 200 then return "Doppelt" end
      if id == 1250000 then return "Forever-Rezept" end
      return spellName(id)
    end
    env.GuildyDB.wantedNames = { locale = "deDE", names = { "Rezept 4321", "Doppelt", "Forever-Rezept", "Gibt es nicht" } }
    ns.TradeSkill.SearchNames()
    RunTimers(80)
    local names = env.GuildyDB.recipeNames.names
    T.eq(names[4321], "Rezept 4321")
    T.eq(names[1250000], "Forever-Rezept") -- Forever's own spells lie far above the classic ones
    T.eq({ names[100], names[200] }, {}) -- two spells of that name: neither is taken
    T.eq(env.GuildyDB.wantedNames, nil) -- looked for once
    -- a craft named like its item's use effect (bombs, target dummies, fireworks): the script names
    -- the made item, and the item's own spell is no candidate
    env.C_Spell.GetSpellName = function(id)
      if id == 300 or id == 301 then return "Bombe" end
      if id == 400 or id == 401 or id == 402 then return "Dreifach" end
      return spellName(id)
    end
    local requested = {}
    env.C_Item = { RequestLoadItemDataByID = function(item) requested[#requested + 1] = item end,
      GetItemSpell = function(item)
        if item == 999 then return "Bombe", 301 end
        if item == 998 then return "Dreifach", 402 end
      end }
    env.GuildyDB.wantedNames = { locale = "deDE", names = { "Bombe", "Dreifach" }, items = { Bombe = 999, Dreifach = 998 } }
    ns.TradeSkill.SearchNames()
    RunTimers(80)
    T.eq(requested, { 999, 998 })
    T.eq(names[300], "Bombe")
    T.eq(names[301], nil)
    T.eq({ names[400], names[401], names[402] }, {}) -- still two left: neither is taken
    env.C_Item = nil
    env.C_Spell.GetSpellName = spellName
    -- what the client answers, for checking in the game
    env.SlashCmdList.GUILDY("cd")
    env.SlashCmdList.GUILDY("spec")
    env.GetProfessions, env.GetProfessionInfo, env.IsSpellKnown, env.C_Spell, env.C_Container,
      env.GetTradeSkillLine, env.GetNumTradeSkills, env.GetTradeSkillInfo, env.GetTradeSkillRecipeLink,
      env.GetTradeSkillCooldown, env.C_TradeSkillUI = unpack(saved, 1, 11)
    me.profs[202], au.profs[202] = nil, nil
    T.eq(errors, {})
  end)

  T.it("keeps fishing and cooking of a character without first aid (Forever's list has holes)", function()
    local guild = ns.GuildData()
    local saved = { env.GetProfessions, env.GetProfessionInfo }
    -- prof1, prof2, first aid (none), fishing, cooking
    env.GetProfessions = function() return 1, 2, nil, 4, 5 end
    local info = {
      [1] = { "Ingenieurskunst", 202 }, [2] = { "Bergbau", 186 }, [4] = { "Angeln", 356 }, [5] = { "Kochkunst", 185 },
    }
    env.GetProfessionInfo = function(i) return info[i][1], nil, 150, 225, nil, nil, info[i][2] end
    ns.TradeSkill.ScanSkills()
    local me = guild.members["ran fred"]
    T.truthy(me.profs[356], "fishing read")
    T.truthy(me.profs[185], "cooking read")
    T.truthy(me.profs[202], "engineering read")
    -- the next login scan must not take them for unlearned
    ns.TradeSkill.ScanSkills()
    T.truthy(me.profs[356] and me.profs[185], "still there")
    env.GetProfessions, env.GetProfessionInfo = saved[1], saved[2]
    me.profs[202], me.profs[186], me.profs[356], me.profs[185] = nil, nil, nil, nil
  end)

  T.it("shares specializations and cooldowns with the guild", function()
    local P, guild, now = ns.Protocol, ns.GuildData(), ns.Now()
    local function Receive(kind, data, sender, id)
      for _, part in ipairs(P.Chunk(id, P.Encode(kind, data))) do Fire("CHAT_MSG_ADDON", "GUILDY", part, "GUILD", sender) end
    end
    -- a member shares their own engineering with its specialization
    Receive("PROF", { m = "Makira Farron", p = { ["202"] = { ts = now, src = "self", rank = 220, max = 300,
      spec = { id = 20219, src = "known", ts = now } } } }, "Makira-Farron", "sp1")
    T.eq(guild.members["makira farron"].profs[202].spec, { id = 20219, src = "known", ts = now })
    -- a relayed book without a specialization: inferred on arrival (Au without his two other professions)
    local auProfs = guild.members["au tsch"].profs
    guild.members["au tsch"].profs = {}
    Receive("PROF", { m = "Au Tsch", p = { ["202"] = { ts = now, src = "relay", rank = 210, recipes = { 1, 12760 } } } },
      "Makira-Farron", "sp2")
    T.eq(guild.members["au tsch"].profs[202].spec, { id = 20222, src = "book", ts = now })
    -- a specialization of another profession is not taken
    Receive("PROF", { m = "Au Tsch", p = { ["164"] = { ts = now, src = "relay", rank = 210,
      spec = { id = 20222, src = "api", ts = now } } } }, "Makira-Farron", "sp3")
    T.eq(guild.members["au tsch"].profs[164].spec, nil)
    -- cooldowns of a member, and none of someone outside the guild
    Receive("CD", { m = "Makira Farron", c = { ts = now, cd = { { 17187, now + 600 } } } }, "Makira-Farron", "cd1")
    T.eq(guild.cooldowns["makira farron"], { ts = now, cd = { [17187] = now + 600 } })
    Receive("CD", { m = "Not In Guild", c = { ts = now, cd = { { 17187, now + 600 } } } }, "Makira-Farron", "cd2")
    T.eq(guild.cooldowns["not in guild"], nil)
    -- what Guildy sends: the digest in the summary, the own cooldowns, the specialization with the profession
    local sent = {}
    local encode = P.Encode
    P.Encode = function(kind, data, version)
      sent[kind] = data
      return encode(kind, data, version)
    end
    ns.Sync.SendSummary()
    T.eq(sent.SUM.c["makira farron"], now)
    guild.cooldowns["ran fred"] = { ts = now, cd = { [17187] = 0 } }
    ns.Sync.ShareCooldowns("ran fred")
    T.eq(sent.CD, { m = "Ran Fred", c = { ts = now, cd = { { 17187, 0 } } } })
    guild.members["ran fred"].profs[202] = { ts = now, src = "scan", rank = 230, max = 300, spec = { id = 20222, src = "known", ts = now } }
    ns.Sync.Share("ran fred")
    T.eq(sent.PROF.p["202"].spec, { id = 20222, src = "known", ts = now })
    -- nothing of the own cooldowns while sharing is off
    sent.CD = nil
    ns.Settings().share = false
    ns.Sync.ShareCooldowns("ran fred")
    T.eq(sent.CD, nil)
    ns.Settings().share = true
    -- two players on this account (Ran Fred and Au Tsch): the merged records both sent before are
    -- replaced by one per player, and both go out at once
    local db = ns.DB()
    local ownBefore, familiesBefore = db.ownChars, guild.families
    local merged = { "Au Tsch", "Ran Fred" }
    db.ownChars = { ["ran fred"] = true, ["au tsch"] = true }
    guild.families = { ["ran fred"] = { ts = 5, chars = merged }, ["au tsch"] = { ts = 6, chars = merged } }
    local fams = {}
    P.Encode = function(kind, data, version)
      if kind == "FAM" then fams[#fams + 1] = data end
      return encode(kind, data, version)
    end
    db.ownChars["au tsch"] = 2
    T.eq(ns.Sync.OwnPlayersChanged(), { "au tsch", "ran fred" })
    T.eq(guild.families["ran fred"].chars, { "Ran Fred" })
    T.eq(guild.families["au tsch"].chars, { "Au Tsch" })
    T.eq(#fams, 2)
    T.eq(#ns.Family.Of("ran fred", ns.Roster.Members(), guild.families, db.ownChars), 0)
    -- Au Tsch came along with a copied WTF folder: "Not mine" takes it out and replaces both records
    db.ownChars = { ["ran fred"] = true, ["au tsch"] = true }
    guild.families = { ["ran fred"] = { ts = 5, chars = merged }, ["au tsch"] = { ts = 6, chars = merged } }
    fams = {}
    T.eq(ns.Sync.Disown("au tsch"), { "au tsch", "ran fred" })
    T.eq(db.ownChars, { ["ran fred"] = true })
    T.eq(guild.families["ran fred"].chars, { "Ran Fred" })
    T.eq(guild.families["au tsch"].chars, { "Au Tsch" })
    T.eq(#fams, 2)
    T.eq(#ns.Family.Of("ran fred", ns.Roster.Members(), guild.families, db.ownChars), 0)
    T.eq(ns.Sync.Disown("au tsch"), {})
    db.ownChars, guild.families = ownBefore, familiesBefore
    P.Encode = encode
    guild.members["ran fred"].profs[202], guild.members["au tsch"].profs = nil, auProfs
    guild.members["makira farron"].profs[202] = nil
    guild.cooldowns["ran fred"], guild.cooldowns["makira farron"] = nil, nil
    T.eq(errors, {})
  end)

  T.it("opens the window on the chat tab and every tab", function()
    env.CommunitiesFrame:Show() -- J opens Blizzard's guild window
    T.truthy(ns.UI.IsShown(), "Guildy shows inside Blizzard's guild window")
    T.eq(ns.UI.Current(), "chat")
    for _, key in ipairs({ "members", "overview", "fame", "professions", "info", "ranks", "bank", "blacklist", "events", "chat" }) do
      ns.UI.SelectTab(key)
      T.eq(ns.UI.Current(), key)
    end
    ns.UI.FilterMembers({ classFile = "PALADIN" })
    T.eq(errors, {})
  end)

  T.it("shows the message of the day from GUILD_MOTD without the protected getter", function()
    -- C_GuildInfo.GetMOTD is protected on Forever and GetGuildRosterMOTD is gone (2026-11-22)
    local getMotd, called = env.C_GuildInfo.GetMOTD, 0
    env.C_GuildInfo.GetMOTD = function() called = called + 1 return "blocked" end
    Fire("GUILD_MOTD", "Raid tonight at 8")
    RunTimers()
    ns.UI.SelectTab("info")
    T.eq(ns.UI.TabView("info").Motd:GetText(), "Raid tonight at 8")
    T.eq(called, 0)
    -- kept for the next session (GUILD_MOTD may not come again after a /reload)
    T.eq(ns.GuildData().motd, "Raid tonight at 8")
    env.C_GuildInfo.GetMOTD = getMotd
    T.eq(errors, {})
  end)

  T.it("shows specializations and cooldowns on the professions tab, in the tooltip and on the page", function()
    local guild, now, L = ns.GuildData(), ns.Now(), ns.L
    local au = guild.members["au tsch"]
    local kept = au.profs
    au.profs = { [171] = { ts = now, src = "relay", rank = 290, max = 300, recipes = { 11, 17187 } } }
    guild.cooldowns = guild.cooldowns or {}
    guild.cooldowns["au tsch"] = { ts = now, cd = { [17187] = now + 7200 } }
    ns.UI.Show()
    ns.UI.SelectTab("professions")
    local view = ns.UI.TabView("professions")
    view.skill, view.memberKey = 171, "au tsch"
    view:Refresh()
    -- a cooldown someone shared: the craft and the time left, in the book panel
    local extra = view.BookBox.Extra:GetText() or ""
    T.truthy(extra:find(ns.TradeSkill.RecipeName(17187), 1, true), extra)
    T.truthy(extra:find(L.CD_LEFT:format(L.CD_H:format(2)), 1, true), extra)
    -- the book has the craft but nobody shared its cooldown: said so, not left empty
    guild.cooldowns["au tsch"] = nil
    view:RenderBook()
    T.truthy((view.BookBox.Extra:GetText() or ""):find(L.CD_UNKNOWN, 1, true), "unknown cooldown")
    -- a specialization: a tag after the name, its full name in the book, the rail's tooltip lists it
    au.profs[202] = { ts = now, src = "relay", rank = 230, max = 300, recipes = { 12760 }, spec = { id = 20222, src = "book", ts = now } }
    view.skill, view.memberKey = 202, "au tsch"
    view:Refresh()
    T.truthy((view.BookBox.Extra:GetText() or ""):find(ns.TradeSkill.RecipeName(20222), 1, true), "specialization named")
    local tagged
    for _, row in pairs(view.Members.rows) do
      if row.item and row.item.member and row.item.member.key == "au tsch" then
        tagged = (row.Name:GetText() or ""):find(L.SPEC_20222, 1, true) ~= nil
      end
    end
    T.eq(tagged, true)
    local railTip
    for _, row in pairs(view.Rail.rows) do
      if row.group and row.group.skillLine == 202 then
        row:GetScript("OnEnter")(row)
        railTip = true
      end
    end
    T.eq(railTip, true)
    -- nobody specialized: no tooltip at all
    au.profs[202].spec = nil
    view:Refresh()
    -- a list keeps room for its bar only while the bar shows (an empty strip stood right of the rail and
    -- the member list, seen in game 2026-11-13)
    local list, points, range = view.Members, {}, 0
    rawset(list, "SetPoint", function(_, point, x, y) points[point] = { x, y } end)
    rawset(list, "ScrollBar", env.CreateFrame("Frame"))
    rawset(list, "GetVerticalScrollRange", function() return range end)
    list.UpdateBar()
    T.eq(points.BOTTOMRIGHT, { -4, 4 })
    range = 200
    list.UpdateBar()
    T.eq(points.BOTTOMRIGHT, { -26, 4 })
    -- the member tooltip and the character page
    au.profs[202].spec = { id = 20222, src = "book", ts = now }
    guild.cooldowns["au tsch"] = { ts = now - 7200, cd = { [17187] = 0 } }
    -- the tooltip: Guildy's own panel at the mouse, with race, class and talent tree as icons; race and
    -- sex from the shared gear when the client has not seen the member
    guild.talents = guild.talents or {}
    guild.gear = guild.gear or {}
    local keptTalents, keptGear = guild.talents["au tsch"], guild.gear["au tsch"]
    guild.talents["au tsch"] = { ts = now, src = "self", trees = { 3, 18, 0 } }
    guild.gear["au tsch"] = { ts = now, src = "self", race = 8, sex = 2, items = {} }
    local spec = ns.UI.TalentSpec(ns.Roster.Find("Au Tsch"))
    T.eq(spec.icon, "Interface\\Icons\\" .. ns.UI.TREE_ICONS.ROGUE[2])
    T.eq(ns.UI.RaceInfo(ns.Roster.Find("Au Tsch")).icon, "Interface\\Icons\\Achievement_Character_Troll_Male")
    world.calls.texts = {}
    ns.UI.MemberTooltip(env.UIParent, ns.Roster.Find("Au Tsch"))
    local tip = ns.UI.MemberTip()
    T.truthy(tip:IsShown(), "member tooltip shown")
    T.truthy(tip:GetHeight() > 100, "member tooltip laid out")
    local said = table.concat(world.calls.texts, "\n")
    T.truthy(said:find(L.COOLDOWNS, 1, true), "cooldowns in the tooltip")
    T.truthy(said:find(L.PROFESSIONS, 1, true), "professions in the tooltip")
    env.GameTooltip:Hide()
    world.calls.texts = nil
    guild.talents["au tsch"], guild.gear["au tsch"] = keptTalents, keptGear
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    local named
    for _, row in ipairs(ns.UI.MemberPage().Profs.Rows) do
      if (row.Name:GetText() or ""):find(L.SPEC_20222, 1, true) then named = true end
    end
    T.eq(named, true) -- the page names the specialization after the profession
    -- the name column grows with the longest name, so "Ingenieurskunst  Goblin" is not cut off
    -- (seen in game 2026-11-13: "Ingenieurskunst Go...")
    local rows = ns.UI.MemberPage().Profs.Rows
    rawset(rows[1].Name, "GetStringWidth", function() return 170 end)
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    T.eq(rows[1].Name:GetWidth(), 174)
    T.eq(rows[2].Name:GetWidth(), 174) -- all rows alike, so the numbers stand in one column
    rawset(rows[1].Name, "GetStringWidth", function() return 400 end)
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    T.eq(rows[1].Name:GetWidth(), 200) -- never wider than that: the bar keeps its room
    -- the PvP rank: Blizzard's gold badge before the name, rank and title among the facts
    local hero = ns.UI.MemberPage().Hero
    local keptStats = au.stats
    au.stats = { ts = 1000, src = "seen", v = { [107] = 1, [ns.Stats.PVP_RANK] = 3 }, months = {} }
    local title = env.PVP_RANK_6_0
    env.PVP_RANK_6_0 = "Fußknecht"
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    T.truthy(hero.Name:GetText():find("|TInterface\\PvPRankBadges\\PvPRank02:22:22|t ", 1, true), "badge before the name")
    T.eq(hero.Facts.pvp.Value:GetText(), "(2) Fußknecht")
    T.eq(hero.Facts.pvp.Label:GetText(), L.CHAR_PVP_RANK)
    au.stats.v[ns.Stats.PVP_RANK] = 1 -- a civilian: no badge, the word for it
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    T.eq(hero.Name:GetText():find("PvPRankBadges", 1, true), nil)
    T.eq(hero.Facts.pvp.Value:GetText(), ns.UI.PvpRankTitle(0))
    au.stats.v[ns.Stats.PVP_RANK] = nil -- unknown: no row
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    T.eq(hero.Facts.pvp.Value:GetText(), "")
    au.stats, env.PVP_RANK_6_0 = keptStats, title
    au.profs, guild.cooldowns["au tsch"] = kept, nil
    ns.UI.Hide()
    T.eq(errors, {})
  end)

  T.it("fetches older chat lines when the player scrolls to the top, not on every render", function()
    local fetched = 0
    local box = env.CreateFrame("Frame")
    local pane = ns.UI.ChatPane(box, { onTop = function() fetched = fetched + 1 end })
    -- the client tells the timeline about every scroll change, also the one from emptying the frame
    local onScroll
    pane.Messages.SetOnScrollChangedCallback = function(_, fn) onScroll = fn end
    pane.Messages.Clear = function() if onScroll then onScroll() end end
    pane.Timeline = ns.ChatTimeline.Create(box, pane.Messages, { onTop = function() fetched = fetched + 1 end,
      label = tostring, short = tostring, latestText = tostring, statusText = {} })
    local lines = {}
    for i = 1, 50 do lines[i] = { sender = "Au Tsch", text = "hi " .. i, ts = 1700000000 + i } end
    pane:Render(lines, 1, 1, 1)
    pane:Render(lines, 1, 1, 1)
    T.eq(fetched, 0) -- more lines than fit: rendering alone fetches nothing
    pane.Timeline:Update() -- the player scrolled, and the view is at the top
    T.eq(fetched, 1)
    pane:Render({ lines[1], lines[2] }, 1, 1, 1)
    T.eq(fetched, 2) -- everything fits: fill the view
    T.eq(errors, {})
  end)

  T.it("shows the newest chat lines and more of them at the top", function()
    local before, beforeEnum = env.C_Club, env.Enum
    local messages, asked = {}, {}
    for i = 1, 250 do
      messages[i] = { messageId = { epoch = (1700000000 + i) * 1000000, position = i }, content = "line " .. i,
        author = { name = "Au-Tsch" } }
    end
    env.Enum = { ClubStreamType = { Guild = 1, Officer = 2 } }
    env.C_Club = {
      GetGuildClubId = function() return 7 end,
      GetStreams = function() return { { streamType = 1, streamId = 70 } } end,
      GetMessageRanges = function()
        return { { oldestMessageId = messages[1].messageId, newestMessageId = messages[#messages].messageId } }
      end,
      GetMessagesInRange = function(_, _, oldest, newest)
        asked[#asked + 1] = newest.position - oldest.position + 1
        local part = {}
        for i = oldest.position, newest.position do part[#part + 1] = messages[i] end
        return part
      end,
    }
    local Chat = ns.Chat
    local lines, more = Chat.History("officer", Chat.WINDOW)
    T.eq(#lines, 0) -- no officer stream
    lines, more = Chat.History("guild", Chat.WINDOW)
    T.eq({ #lines, lines[1].text, lines[#lines].text, more }, { 100, "line 151", "line 250", true })
    T.eq(asked, { 250 }) -- the first read looks at everything loaded
    -- a new line: only the window is asked for
    messages[251] = { messageId = { epoch = 1700000251 * 1000000, position = 251 }, content = "line 251",
      author = { name = "Ran-Fred" } }
    lines, more = Chat.History("guild", Chat.WINDOW)
    T.eq({ #lines, lines[1].text, lines[#lines].text, more }, { 101, "line 151", "line 251", true })
    T.eq(asked, { 250, 101 })
    -- the chat tab: scrolled to the top it shows a block more, then everything there is
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("chat")
    local view = ns.UI.TabView("chat")
    T.eq({ view.limit, view.more }, { 100, true })
    view.Timeline:Update() -- the player scrolled (the stub frame is always at its top)
    T.eq({ view.limit, view.more }, { 200, true })
    view.Timeline:Update()
    T.eq({ view.limit, view.more }, { 300, false })
    T.eq(#Chat.History("guild", view.limit), 251)
    -- a client that hands over the newest messages on their own is not asked for everything
    local reads = #asked
    env.C_Club.GetMessagesBefore = function(_, _, newest, count)
      local part = {}
      for i = math.max(1, newest.position - count + 1), newest.position do part[#part + 1] = messages[i] end
      return part
    end
    lines, more = Chat.History("guild", 150)
    T.eq({ #lines, lines[1].text, lines[#lines].text, more }, { 150, "line 102", "line 251", true })
    T.eq(#asked, reads)
    lines, more = Chat.History("guild", 400) -- more than there is: all of it
    T.eq({ #lines, more }, { 251, false })
    T.eq(#asked, reads)
    -- an answer that is not what was asked for (here: newest first) is not used
    env.C_Club.GetMessagesBefore = function() return { messages[251], messages[250] } end
    T.eq(#Chat.History("guild", 2), 2)
    T.eq(#asked, reads + 1)
    env.C_Club.GetMessagesBefore = nil
    -- without a limit (communities): everything, as before
    T.eq(#Chat.StreamLines(7, 70, "guild"), 251)
    ns.UI.SelectTab("members")
    ns.UI.SelectTab("chat")
    T.eq(view.limit, 100) -- opened again: the newest lines
    env.C_Club, env.Enum = before, beforeEnum
    ns.UI.SelectTab("chat")
    T.eq(errors, {})
  end)

  T.it("names chat lines written through the Discord integration like Blizzard does", function()
    local before, beforeEnum = env.C_Club, env.Enum
    local function Id(n) return { epoch = (1700000000 + n) * 1000000, position = n } end
    local messages = {
      -- the character the Discord user last played: named and clickable like a member
      { messageId = Id(1), content = "test aus discord", author = { memberId = 5,
        discordInfo = { fromDiscord = true, lastOnlineName = "Conoar", globalName = "conoar_dc", type = "Default" } } },
      -- no character known (or the guild shows Discord names): the Discord name, not "former member"
      { messageId = Id(2), content = "moin", author = { memberId = 6,
        discordInfo = { fromDiscord = true, lastOnlineName = "", globalName = "Jack Jasra", type = "Default" } } },
      { messageId = Id(3), content = "hi", author = { memberId = 7,
        discordInfo = { fromDiscord = true, lastOnlineName = "Conoar", globalName = "jj", type = "GlobalName" } } },
      { messageId = Id(4), content = "weg", author = { memberId = 8 } }, -- a member who left: as before
    }
    env.Enum = { ClubStreamType = { Guild = 1, Officer = 2 }, DiscordDisplayNameType = { Default = "Default", GlobalName = "GlobalName" } }
    env.C_Club = {
      GetGuildClubId = function() return 7 end,
      GetStreams = function() return { { streamType = 1, streamId = 70 } } end,
      GetMessageRanges = function() return { { oldestMessageId = Id(1), newestMessageId = Id(4) } } end,
      GetMessagesInRange = function() return messages end,
    }
    local lines = ns.Chat.StreamLines(7, 70, "guild")
    T.eq({ lines[1].sender, lines[1].unknown, lines[1].discord }, { "Conoar", nil, true })
    T.eq({ lines[2].sender, lines[2].unknown, lines[2].discord }, { "Jack Jasra", nil, true })
    T.eq({ lines[3].sender, lines[3].discord }, { "jj", true })
    T.eq({ lines[4].sender, lines[4].unknown }, { ns.L.UNKNOWN_SENDER, true })
    env.C_Club, env.Enum = before, beforeEnum
    T.eq(errors, {})
  end)

  T.it("never leaves the chat scrolled above its first line", function()
    local pane = ns.UI.ChatPane(env.CreateFrame("Frame"), {})
    local frame = pane.Messages
    local offset, atBottom = 0, 0
    frame.GetScrollOffset = function() return offset end
    frame.SetScrollOffset = function(_, value) offset = value end
    frame.ScrollToBottom = function() offset, atBottom = 0, atBottom + 1 end
    frame.GetNumVisibleLines = function() return 30 end
    local lines = {}
    for i = 1, 300 do lines[i] = { sender = "Au Tsch", text = "hi " .. i, ts = env.GetServerTime() - 400 + i } end
    pane:Render(lines, 1, 1, 1)
    offset = 250 -- the player scrolled far up
    pane:Render(lines, 1, 1, 1)
    T.eq(offset, 250) -- the reading position stays
    local newest = {}
    for i = 1, 100 do newest[i] = lines[200 + i] end
    pane:Render(newest, 1, 1, 1) -- far fewer lines now
    T.eq(offset, 71) -- 100 lines and a day line, a full view of 30 at the top
    pane:Render({ lines[1], lines[2] }, 1, 1, 1) -- everything fits
    T.eq(offset, 0)
    T.eq(errors, {})
  end)

  T.it("walks through every view for the reference screenshots", function()
    local taken = 0
    env.Screenshot = function() taken = taken + 1 end
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("overview")
    env.SlashCmdList.GUILDY("shots")
    RunTimers(1)
    T.eq(taken, #ns.UI.SHOTS)
    T.eq(ns.UI.fromTimer, nil)
    T.truthy(taken >= 19, "every tab, page and options tab")
    T.eq(ns.UI.Current(), "overview") -- back where it started
    T.eq(ns.UI.Options():IsShown(), false)
    env.Screenshot = nil
    env.SlashCmdList.GUILDY("shots backdrop") -- the plain sheet alone, on and off again
    env.SlashCmdList.GUILDY("shots backdrop")
    ns.UI.SelectTab("chat")
    T.eq(errors, {})
  end)

  T.it("shows every chosen title card, also one nobody holds yet", function()
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("fame")
    local view = ns.UI.TabView("fame")
    view.board:SetSize(1100, 520) -- a window with room for every card
    for _, page in ipairs(ns.Stats.PAGES) do
      view.page, view.mode = page.key, "home"
      view:Refresh()
      local chosen = ns.Settings().fameCards
      local titles = ns.Stats.Titles(page, type(chosen) == "table" and chosen[page.key] or nil)
      local shown = 0
      for _, card in ipairs(view.Cards) do if card:IsShown() then shown = shown + 1 end end
      T.eq(shown, math.min(#titles, #view.Cards), page.key)
    end
    view.page = ns.Stats.PAGES[1].key
    ns.UI.SelectTab("chat")
    T.eq(errors, {})
  end)

  T.it("marks the communities tab while a community has something new", function()
    local before, beforeUtil = env.C_Club, env.CommunitiesUtil
    local blizzardUnread = { [41] = true }
    env.C_Club = setmetatable({
      GetGuildClubId = function() return 7 end,
      GetSubscribedClubs = function() return { { clubId = 40, name = "Angler", clubType = 1 }, { clubId = 41, name = "Bastler", clubType = 1 } } end,
      FocusStream = function() return true end,
    }, { __index = function() return function() end end })
    env.CommunitiesUtil = { DoesCommunityHaveUnreadMessages = function(clubId) return blizzardUnread[clubId] or false end }
    local C = ns.Communities
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("chat")
    local dot = ns.UI.frame.CommunitiesTab.Dot
    -- 41 was unread at the login (Blizzard's mark), 40 gets a line now
    T.eq({ C.HasUnread(40), C.HasUnread(41), C.AnyUnread() }, { false, true, true })
    ns.UI.UpdateUnread()
    T.eq(dot:IsShown(), true)
    C.Focus(41, 1) -- shown in Guildy: read, whatever Blizzard's mark still says
    T.eq({ C.HasUnread(41), C.AnyUnread() }, { false, false })
    ns.UI.UpdateUnread()
    T.eq(dot:IsShown(), false)
    Fire("CLUB_MESSAGE_ADDED", 40, 1)
    T.eq({ C.Unread(40), C.HasUnread(40), dot:IsShown() }, { 1, true, true })
    C.Focus(40, 1)
    T.eq(C.AnyUnread(), false)
    C.Focus(nil)
    env.C_Club, env.CommunitiesUtil = before, beforeUtil
    T.eq(errors, {})
  end)

  -- In battlegrounds community names are secret strings (Warsong Gulch, 1.9.6: "attempt to index local
  -- 'text' (a secret string value)" from the sort): indexing one of these strings errors as in game
  T.it("lists communities whose names are secret", function()
    local before, isSecret = env.C_Club, env.issecretvalue
    local secrets = { ["Angler (secret)"] = true, ["ANG (secret)"] = true, ["Allgemein (secret)"] = true }
    env.issecretvalue = function(v) return (type(v) == "string" and secrets[v]) or isSecret(v) end
    local stringMeta = getmetatable("")
    local index = stringMeta.__index
    stringMeta.__index = function(text, key)
      if secrets[text] then error("attempt to index local 'text' (a secret string value)") end
      return index[key]
    end
    env.C_Club = setmetatable({
      GetGuildClubId = function() return 7 end,
      GetSubscribedClubs = function() return {
        { clubId = 40, name = "Angler (secret)", shortName = "ANG (secret)", clubType = 1, memberCount = 5 },
        { clubId = 41, name = "Bastler", clubType = 1 } } end,
      GetStreams = function() return { { streamId = 1, name = "Allgemein (secret)" } } end,
    }, { __index = function() return function() end end })
    local ok, err = pcall(function()
      local list = ns.Communities.List()
      T.eq(#list, 2)
      T.eq(list[2].shortName == nil or list[1].shortName == nil, true) -- the secret short name is left out
      T.eq(ns.Communities.Streams(40)[1].name, "Allgemein (secret)") -- shown as it is
      ns.Anon.Enable(true)
      T.eq(ns.Communities.List()[1].name, "?")
      ns.Anon.Enable(false)
      env.CommunitiesFrame:Show()
      ns.UI.SelectTab("communities")
      ns.UI.SelectTab("chat")
    end)
    stringMeta.__index = index
    env.C_Club, env.issecretvalue = before, isSecret
    ns.Anon.Enable(false)
    T.eq(err, nil)
    T.truthy(ok)
    T.eq(errors, {})
  end)

  -- In battlegrounds the club and stream ids are secret too (Warsong Gulch, 1.9.6: "attempted to index a
  -- table that cannot be indexed with secret keys" from the guild chat): no club stream is read then
  T.it("opens the chat while the club ids are secret", function()
    local before, isSecret = env.C_Club, env.issecretvalue
    local function Boom() error("secret value used") end
    local secretMeta = { __index = Boom, __eq = Boom, __lt = Boom, __le = Boom, __concat = Boom, __tostring = Boom }
    local secrets = {}
    local function Secret() local v = setmetatable({}, secretMeta); secrets[v] = true; return v end
    env.issecretvalue = function(v) return (type(v) == "table" and secrets[v] == true) or isSecret(v) end
    local guildClub, readWithSecret = Secret(), 0
    local function Check(clubId, streamId)
      if secrets[clubId] or secrets[streamId] then readWithSecret = readWithSecret + 1 end
    end
    env.C_Club = setmetatable({
      GetGuildClubId = function() return guildClub end,
      GetStreams = function() return { { streamId = Secret(), streamType = 1 }, { streamId = 2, streamType = Secret() } } end,
      GetSubscribedClubs = function() return { { clubId = Secret(), name = "Angler", clubType = 1 },
        { clubId = 40, name = "Bastler", clubType = Secret() } } end,
      GetMessageRanges = function(clubId, streamId) Check(clubId, streamId) return {} end,
      FocusStream = function(clubId, streamId) Check(clubId, streamId) return true end,
      RequestMoreMessagesBefore = function(clubId, streamId) Check(clubId, streamId) end,
    }, { __index = function() return function() end end })
    local ok, err = pcall(function()
      env.CommunitiesFrame:Show()
      ns.UI.SelectTab("chat")
      T.eq(#ns.Communities.List(), 0)
      ns.UI.SelectTab("communities")
      Fire("CLUB_MESSAGE_ADDED", Secret(), Secret())
      Fire("CLUB_MESSAGE_HISTORY_RECEIVED", Secret(), Secret())
      ns.UI.SelectTab("chat")
      RunTimers(1)
    end)
    env.C_Club, env.issecretvalue = before, isSecret
    T.eq(err, nil)
    T.truthy(ok)
    T.eq(readWithSecret, 0)
    T.eq(errors, {})
  end)

  -- The client says when its club reads turn secret (C_ChatInfo.InChatMessagingLockdown): Guildy reads
  -- none of them then, and the chat shows the lines captured since login
  T.it("leaves the club data alone during the chat messaging lockdown", function()
    local before, beforeInfo = env.C_Club, env.C_ChatInfo
    local reads = 0
    local function Read() reads = reads + 1 return {} end
    env.C_Club = setmetatable({
      GetGuildClubId = function() return 7 end,
      GetStreams = Read, GetSubscribedClubs = Read, GetClubMembers = Read, GetMessageRanges = Read,
      RequestMoreMessagesBefore = Read,
    }, { __index = function() return function() end end })
    env.C_ChatInfo = setmetatable({ InChatMessagingLockdown = function() return true end },
      { __index = beforeInfo or {} })
    -- J in a battleground opens Blizzard's own window, which shows the guild chat there
    env.CommunitiesFrame:Hide()
    env.CommunitiesFrame:Show()
    T.eq(ns.UI.IsShown(), false)
    T.truthy(ns.UI.ReturnTab():IsShown(), "Guildy tab on Blizzard's window")
    ns.UI.Show() -- its Guildy tab: Guildy for the rest
    ns.UI.SelectTab("chat")
    ns.UI.SelectTab("communities")
    T.eq(ns.Communities.Members(40), {})
    T.eq(ns.Chat.StreamLines(40, 1, "community"), nil)
    ns.UI.SelectTab("chat")
    T.eq(reads, 0)
    -- the chat column says the game hides the guild chat and opens Blizzard's window, which shows it
    local view = ns.UI.TabView("chat")
    T.eq(view.Locked:IsShown(), true)
    view.Locked.Button:GetScript("OnClick")(view.Locked.Button)
    T.eq(ns.UI.IsShown(), false)
    T.truthy(ns.UI.ReturnTab():IsShown(), "Guildy tab on Blizzard's window")
    ns.UI.Show()
    env.C_ChatInfo = beforeInfo
    view:RenderChat()
    T.eq(view.Locked:IsShown(), false) -- out of the battleground: Guildy's chat again
    env.C_Club, env.C_ChatInfo = before, beforeInfo
    T.eq(errors, {})
  end)

  -- Forever's PvP rank is the renown level of the rank points faction 2800 (Blizzard's PvP window)
  T.it("reads the own PvP rank and reads again when it changes", function()
    local before = env.C_MajorFactions
    local saved = { env.GetStatisticsCategoryList, env.GetCategoryNumAchievements, env.GetStatistic }
    env.GetStatisticsCategoryList = function() return { 21 } end
    env.GetCategoryNumAchievements = function() return 1 end
    env.GetStatistic = function() return "41", nil, 588 end
    local level = 2
    env.C_MajorFactions = { GetMajorFactionProgressionInfo = function(id)
      if id == 2800 then return { renownLevel = level, renownReputationEarned = 725, renownLevelThreshold = 750 } end
    end }
    T.eq(ns.GameStats.OwnPvpRank(), 2)
    T.eq(ns.GameStats.ReadOwn()[ns.Stats.PVP_RANK], 3)
    ns.GameStats.UpdateOwn()
    local me = ns.GuildData().members[ns.Names.Key(ns.PlayerName())]
    T.eq(ns.Stats.PvpRank(me.stats.v), 2)
    level = 4
    local serverTime = env.GetServerTime
    env.GetServerTime = function() return serverTime() + 60 end -- a minute later
    Fire("MAJOR_FACTION_RENOWN_LEVEL_CHANGED", 2800)
    Fire("MAJOR_FACTION_RENOWN_LEVEL_CHANGED", 2593) -- another faction: nothing
    RunTimers(1)
    env.GetServerTime = serverTime
    T.eq(ns.Stats.PvpRank(me.stats.v), 4)
    me.stats = nil -- the next tests read their own statistics
    level = 0
    T.eq(ns.GameStats.ReadOwn()[ns.Stats.PVP_RANK], 1) -- a civilian
    env.C_MajorFactions = nil
    T.eq(ns.GameStats.OwnPvpRank(), nil)
    env.C_MajorFactions = before
    env.GetStatisticsCategoryList, env.GetCategoryNumAchievements, env.GetStatistic = unpack(saved, 1, 3)
    T.eq(errors, {})
  end)

  -- After a /reload GetNormalizedRealmName gave "" (2026-11-20): Guildy made a guild "<name>@" of its
  -- own and showed the Hall of Fame empty. It now never makes a key without a realm, and moves such a
  -- guild into the real one.
  T.it("never keys the guild without a realm and moves a guild stored so into the real one", function()
    local normalized, realmName = env.GetNormalizedRealmName, env.GetRealmName
    local good = ns.GuildKey()
    local name = good:match("^(.*)@")
    -- since the game update of 2026-11-20 both give "" ("[] []" in game): the stored guild of that name
    env.GetNormalizedRealmName = function() return "" end
    env.GetRealmName = function() return "" end
    T.eq(ns.GuildKey(), good)
    -- another realm text: still the stored guild, no new empty one
    env.GetRealmName = function() return "Forever Realm-7" end
    T.eq(ns.GuildKey(), good)
    T.eq(ns.Realm(), "ForeverRealm7") -- the realm name as the normalized name writes it
    -- a guild not stored yet keys with the last realm known, kept across sessions
    local stored = ns.DB().guilds[good]
    ns.DB().guilds[good] = nil
    env.GetRealmName = function() return "" end
    T.eq(ns.GuildKey(), name .. "@ForeverRealm7")
    T.eq(ns.DB().lastRealm, "ForeverRealm7")
    -- a fresh install after the patch (no realm ever known): the server ID in the player's GUID
    local unitGuid, lastRealm = env.UnitGUID, ns.DB().lastRealm
    env.UnitGUID = function(unit) return unit == "player" and "Player-6855-00765A20" or nil end
    ns._ForgetRealm()
    ns.DB().lastRealm = nil
    T.eq(ns.GuildKey(), name .. "@6855")
    env.UnitGUID = function() return nil end
    T.eq(ns.GuildKey(), nil) -- nothing to key it with: no guild made
    env.UnitGUID, ns.DB().lastRealm = unitGuid, lastRealm
    ns.DB().guilds[good] = stored
    env.GetNormalizedRealmName, env.GetRealmName = normalized, realmName
    T.eq(ns.GuildKey(), good)
    T.eq(ns.DB().guilds[name .. "@ForeverRealm7"], nil) -- asking made nothing
    -- a guild stored without a realm: its statistics go into the real guild, newer values win
    local db = ns.DB()
    local real = ns.GuildData()
    real.members["au tsch"] = real.members["au tsch"] or { name = "Au Tsch" }
    real.members["au tsch"].stats = { ts = 1000, src = "seen", v = { [107] = 5 }, months = {} }
    db.guilds[name .. "@"] = { members = {
      ["au tsch"] = { name = "Au Tsch", stats = { ts = 2000, src = "relay", v = { [107] = 9, [ns.Stats.PVP_RANK] = 3 }, months = {} } },
      ["neu ling"] = { name = "Neu Ling", stats = { ts = 2000, src = "relay", v = { [107] = 1 }, months = {} } },
    } }
    T.eq(ns.GuildData(), real)
    T.eq(db.guilds[name .. "@"], nil)
    T.eq(real.members["au tsch"].stats.v[107], 9)
    T.eq(ns.Stats.PvpRank(real.members["au tsch"].stats.v), 2)
    T.eq(real.members["neu ling"].stats.v[107], 1)
    real.members["neu ling"] = nil
    T.eq(errors, {})
  end)

  -- Guilds are keyed by ruleset (one realm per ruleset on Forever, no realm name since build 71037): the
  -- guild stored by realm moves to name@ruleset whole, guilds of another ruleset stay
  T.it("keys the guild by ruleset and moves the guild stored by realm there", function()
    local db = ns.DB()
    local good = ns.GuildKey()
    local name = good:match("^(.*)@")
    local real = ns.GuildData()
    real.members["au tsch"] = real.members["au tsch"] or { name = "Au Tsch" }
    db.guilds[name .. "@ServerRealm9PvP"] = { members = { ["x y"] = { name = "X Y" } } }
    db.guilds[name .. "@"] = { members = { ["neu ling"] = { name = "Neu Ling",
      stats = { ts = 2000, src = "relay", v = { [107] = 1 }, months = {} } } } }
    local rules, enum = env.C_GameRules, env.Enum
    env.Enum = setmetatable({}, { __index = enum or {} })
    local active = {}
    env.Enum.GameRule = { HardcoreRuleset = 1, RPRuleset = 2, PvPRuleset = 3 }
    env.C_GameRules = { IsGameRuleActive = function(rule) return active[rule] == true end,
      IsHardcoreActive = function() return active[1] == true end }
    ns._ForgetRealm()
    T.eq(ns.Ruleset(), "PvE")
    T.eq(ns.GuildKey(), name .. "@PvE")
    T.eq(ns.GuildData(), real) -- the same table, renamed: nothing of it is lost
    T.eq(db.guilds[good], nil)
    T.eq(db.guilds[name .. "@"], nil)
    T.eq(real.members["neu ling"].stats.v[107], 1) -- the realmless one merged in
    T.truthy(db.guilds[name .. "@ServerRealm9PvP"], "a PvP guild of the same name stays")
    active[3] = true
    T.eq(ns.Ruleset(), "PvP")
    active[2] = true
    T.eq(ns.Ruleset(), "RPPvP")
    active[3] = nil
    T.eq(ns.Ruleset(), "RP")
    active[1] = true
    T.eq(ns.Ruleset(), "Hardcore")
    env.Enum.GameRule = {} -- a client without the ruleset rules: the realm keys the guild as before
    active = {}
    T.eq(ns.Ruleset(), nil)
    env.C_GameRules, env.Enum = rules, enum
    -- back as the other tests know it
    db.guilds[good], db.guilds[name .. "@PvE"] = real, nil
    db.guilds[name .. "@ServerRealm9PvP"], real.members["neu ling"] = nil, nil
    ns._ForgetRealm()
    T.eq(ns.GuildKey(), good)
    T.eq(errors, {})
  end)

  T.it("measures its own work with /guildy perf", function()
    local slash = env.SlashCmdList.GUILDY
    slash("perf") -- off: only says how to switch it on
    T.eq(env.GuildyDB.perfReport, nil)
    slash("perf on")
    T.eq(env.GuildyDB.settings.perf, true)
    ns.UI.SelectTab("members")
    ns.Fire("ROSTER")
    slash("perf")
    local report = table.concat(env.GuildyDB.perfReport, " / ")
    T.truthy(report:find("3 members, 2 online", 1, true), "the guild size in the head line")
    T.truthy(report:find("refresh members", 1, true), "the members tab measured")
    T.truthy(report:find("fire ROSTER", 1, true), "the roster event measured")
    slash("perf copy")
    slash("perf reset")
    slash("perf off")
    T.eq(env.GuildyDB.settings.perf, nil)
    T.eq(ns.Perf.on, false)
    ns.UI.SelectTab("chat")
    T.eq(errors, {})
  end)

  T.it("handles chat, links and sync messages", function()
    Fire("CHAT_MSG_GUILD", "hallo |Htrade:Player-1-03:3908:197|h[Schneiderei]|h", "Au-Tsch", "", "", "", "", 0, 0, "", 0, 1, "Player-1-03")
    Fire("CHAT_MSG_SYSTEM", "Xii Lightspark ist der Gilde beigetreten.")
    Fire("CHAT_MSG_SYSTEM", SECRET)
    Fire("CHAT_MSG_GUILD", SECRET, "Au-Tsch")
    Fire("CHAT_MSG_WHISPER", "hi", SECRET)
    Fire("CHAT_MSG_ADDON", "GUILDY", SECRET, "GUILD", "Au-Tsch")
    Fire("CHAT_MSG_WHISPER", "inv pls", "Xii-Lightspark")
    T.eq(#ns.Chat.History("guild"), 2)
    T.eq(ns.Chat.RecentWhispers()[1].name, "Xii Lightspark")
    T.truthy(ns.GuildData().members["au tsch"].profs[197], "link stored")
    local P = ns.Protocol
    local payload = P.Encode("PROF", { m = "Makira Farron", p = { ["171"] = { ts = 1800000000, rank = 100, recipes = { 1, 2 } } } })
    for _, part in ipairs(P.Chunk("x1", payload)) do Fire("CHAT_MSG_ADDON", "GUILDY", part, "GUILD", "Makira-Farron") end
    T.eq(ns.GuildData().members["makira farron"].profs[171].src, "self")
    T.eq(ns.Sync.UserVersion("Makira Farron"), "") -- any message marks a Guildy user (this one without version)
    for _, part in ipairs(P.Chunk("h1", P.Encode("HI", { q = true }, "0.1.0"))) do
      Fire("CHAT_MSG_ADDON", "GUILDY", part, "GUILD", "Au-Tsch")
    end
    T.eq(ns.Sync.UserVersion("Au Tsch"), "0.1.0")
    for _, part in ipairs(P.Chunk("h2", P.Encode("HI", {}))) do Fire("CHAT_MSG_ADDON", "GUILDY", part, "GUILD", "Xii-Lightspark") end
    T.eq(ns.Sync.UserVersion("Xii Lightspark"), "")
    -- a book read through a link is only taken from a Guildy that reads them right (1.6.0 on); what a
    -- member shares of themselves is taken from any version
    T.eq(ns.Sync.ReadsLinksRight("1.5.9"), false)
    T.eq(ns.Sync.ReadsLinksRight(""), false)
    T.eq(ns.Sync.ReadsLinksRight(nil), false)
    T.eq(ns.Sync.ReadsLinksRight("1.6.0"), true)
    T.eq(ns.Sync.ReadsLinksRight("2.0"), true)
    T.eq(ns.Sync.ReadsLinksRight("dev"), true)
    local function Book(id, version, rank)
      local book = P.Encode("PROF", { m = "Makira Farron", p = { ["164"] = { ts = 1800000000 + rank, src = "link", rank = rank } } }, version)
      for _, part in ipairs(P.Chunk(id, book)) do Fire("CHAT_MSG_ADDON", "GUILDY", part, "GUILD", "Au-Tsch") end
      local rec = ns.GuildData().members["makira farron"]
      return rec and rec.profs[164] and rec.profs[164].rank or nil
    end
    T.eq(Book("b1", "1.5.0", 111), nil)
    T.eq(Book("b2", "1.6.0", 122), 122)
    T.eq(Book("b3", "1.5.0", 133), 122)
    ns.GuildData().members["makira farron"].profs[164] = nil
    -- families: a Guildy user shares their characters in the guild
    local fam = P.Encode("FAM", { m = "Makira Farron", f = { ts = 1800000000, c = { "Makira Farron", "Au Tsch" } } })
    for _, part in ipairs(P.Chunk("f1", fam)) do Fire("CHAT_MSG_ADDON", "GUILDY", part, "GUILD", "Makira-Farron") end
    T.eq(ns.GuildData().families["makira farron"].chars, { "Makira Farron", "Au Tsch" })
    local makira = ns.Roster.Find("Makira Farron")
    T.truthy(makira, "Makira in the roster")
    T.eq(#ns.Family.Of(makira.key, ns.Roster.Members(), ns.GuildData().families, {}), 1)
    -- member since: another Guildy user knows since when Makira is in the guild
    local longAgo = ns.Tenure.Day(ns.Now()) - 100
    local joins = P.Encode("JOIN", { j = { { "Makira Farron", longAgo, 1 }, { "Not In Guild", longAgo, 1 }, "x" } })
    for _, part in ipairs(P.Chunk("j1", joins)) do Fire("CHAT_MSG_ADDON", "GUILDY", part, "GUILD", "Au-Tsch") end
    T.eq(ns.GuildData().joined["makira farron"], { d = longAgo, x = true })
    T.eq(ns.GuildData().joined["not in guild"], nil)
    T.eq({ makira.joinedDay, makira.joinedExact }, { longAgo, true })
    T.truthy(ns.Roster.TenureText(makira, true), "a date on the character page")
    ns.UI.ShowMember(makira) -- the character page with a family card
    -- "Wrong?" in the family heading opens the options where links get fixed
    local fix = ns.UI.MemberPage().Family.Fix
    T.truthy(fix:IsShown(), "Wrong? beside a family")
    fix:GetScript("OnClick")(fix)
    T.truthy(ns.UI.Options():IsShown(), "the options open from the family box")
    T.eq(ns.UI.Options().selected, fix.own and "members" or "faq")
    ns.UI.HideOptions()
    ns.UI.Hide()
    T.eq(ns.UI.IsShown(), false) -- closing closes Blizzard's window
    env.CommunitiesFrame:Show() -- comes back to the page within the session
    ns.UI.SelectTab("chat")
    -- members tab: twinks under their main, folded, without note, by rank and item level
    ns.UI.SelectTab("members")
    local mv = ns.UI.TabView("members")
    for _, setup in ipairs({ { noNote = true }, { noOfficerNote = true }, { fold = true, sort = "rank" }, { sort = "ilvl" }, { sort = "level" } }) do
      mv.noNote, mv.noOfficerNote, mv.fold = setup.noNote, setup.noOfficerNote, setup.fold
      mv.sort = setup.sort or "level"
      mv:Refresh()
    end
    -- the rank menu lists the ranks that have members; one of them leaves only its members
    T.truthy(#mv.ranks >= 1, "ranks for the menu")
    T.eq(mv.Headers.group, nil)
    mv:SetFilterValue("rankIndex", mv.ranks[1].index)
    for _, item in ipairs(mv.List.items or {}) do
      if item.m then T.eq(item.m.rankIndex, mv.ranks[1].index) end
    end
    mv:SetFilterValue("rankIndex", nil)
    -- a right-click hides a rank (the guild's "Alt" rank): everyone else stays, the button says "not Alt"
    local hiddenRank = mv.ranks[1]
    mv:SetFilterValue("rankIndex", hiddenRank.index)
    mv:ToggleHidden("rankIndex", "notRank", hiddenRank.index)
    T.eq(mv.filter.rankIndex, nil) -- hiding the one rank shown clears that filter
    local listed = 0
    for _, item in ipairs(mv.List.items or {}) do
      if item.m then listed = listed + 1; T.truthy(item.m.rankIndex ~= hiddenRank.index, "hidden rank listed") end
    end
    T.eq(mv.RankButton:GetText(), ns.L.FILTER_NOT:format(hiddenRank.name))
    T.truthy(listed < #ns.Roster.Members() or #mv.ranks == 1, "the hidden rank's members left")
    mv.RankButton:GetScript("OnClick")(mv.RankButton) -- the menu with the rank crossed out
    -- Escape closes it: the game hides the frames listed in UISpecialFrames
    local listedMenu
    for _, name in ipairs(env.UISpecialFrames) do listedMenu = listedMenu or name == "GuildyMenu" end
    T.truthy(listedMenu, "menu closes on Escape")
    T.eq(env.GuildyMenu:IsShown(), true)
    env.GuildyMenu:Hide()
    ns.Widgets.CloseMenu()
    mv:ToggleHidden("rankIndex", "notRank", hiddenRank.index) -- a second right-click shows it again
    T.eq(mv.filter.notRank, nil)
    T.eq(mv.RankButton:GetText(), ns.L.FILTER_RANK)
    ns.UI.SelectTab("chat")
    ns.UI.Show()
    ns.UI.SelectTab("members")
    local members = ns.UI.TabView("members")
    members.sort = "guildy"
    members:Refresh()
    ns.UI.SelectTab("professions")
    -- rail, members with filters, recipe book and the search results
    local profs = ns.UI.TabView("professions")
    T.eq(profs.skill, 171)
    T.eq(profs.memberKey, "au tsch") -- first member with recipes (online, highest skill) fills the book
    for _, filter in ipairs({ "online", "book", "all" }) do
      profs.filter = filter
      profs:Refresh()
    end
    profs.recipeQuery = "rezept 1"
    profs:RenderBook()
    profs.query = "rezept"
    profs:Refresh()
    profs.query = ""
    profs:Refresh()
    ns.UI.Hide()
    T.eq(ns.UI.IsShown(), false) -- closing closes Blizzard's window
    env.CommunitiesFrame:Show()
    T.eq(ns.UI.Current(), "professions") -- opening comes back to the last tab
    T.eq(ns.Settings().lastTab, nil) -- only within the session: a login or reload starts on chat
    T.eq(ns.Store.Init({ settings = { lastTab = "fame", famePage = "pvp" } }).settings.lastTab, nil)
    local A = ns.UI.Action
    T.eq(A.Invite("Xii Lightspark"), nil) -- no invite button in Blizzard's window
    local invite = env.CreateFrame("Button")
    invite.IsEnabled = function() return true end
    env.C_Club = { GetGuildClubId = function() return 7 end }
    rawset(env.CommunitiesFrame, "InviteButton", invite)
    rawset(env.CommunitiesFrame, "GetSelectedClubId", function() return 7 end)
    T.eq(A.Invite("Xii Lightspark").click, invite)
    T.eq(ns.UI.InviteAction().click, invite)
    ns.UI.ShowOverlay(env.UIParent, A.Invite("Xii Lightspark"))
    ns.UI.ShowBlizzard()
    T.eq(ns.UI.IsShown(), false) -- Blizzard's own window instead of Guildy
    T.truthy(ns.UI.ReturnTab():IsShown(), "Guildy tab on Blizzard's window")
    env.CommunitiesFrame:Hide()
    T.eq(ns.UI.ReturnTab():IsShown(), false)
    env.CommunitiesFrame:Show()
    T.truthy(ns.UI.IsShown(), "Guildy again next time")
    -- the communities side tab shows Blizzard's window; its Guildy tab comes back without closing it
    T.truthy(ns.UI.frame.CommunitiesTab, "communities side tab")
    ns.UI.ShowBlizzard()
    T.eq(ns.UI.IsShown(), false)
    ns.UI.Show()
    T.truthy(ns.UI.IsShown(), "back to Guildy from Blizzard's window")
    T.eq(ns.UI.ReturnTab():IsShown(), false)
    -- Options, General: J opens Blizzard's window, its Guildy tab brings Guildy back (GitHub issue #6)
    env.CommunitiesFrame:Hide()
    ns.Settings().blizzardWindow = true
    env.CommunitiesFrame:Show()
    T.eq(ns.UI.IsShown(), false)
    T.truthy(ns.UI.ReturnTab():IsShown(), "Guildy tab on Blizzard's window")
    ns.UI.Show()
    T.truthy(ns.UI.IsShown(), "Guildy through its tab")
    env.CommunitiesFrame:Hide()
    env.CommunitiesFrame:Show()
    T.eq(ns.UI.IsShown(), false) -- the next J is Blizzard's window again
    env.CommunitiesFrame:Hide()
    ns.Settings().blizzardWindow = nil
    env.CommunitiesFrame:Show()
    T.truthy(ns.UI.IsShown(), "Guildy with J once the option is off")
    -- Blizzard's window under Guildy's top left corner, a little lower: its close and minimize buttons
    -- stand above its top edge and, invisible, took clicks above Guildy's title bar (GitHub issue #5)
    local host, placed = env.CommunitiesFrame, nil
    rawset(host, "SetPoint", function(_, ...) placed = { ... } end)
    rawset(ns.UI.frame, "GetLeft", function() return 359 end)
    rawset(ns.UI.frame, "GetTop", function() return 928 end)
    ns.UI.PlaceHost()
    T.eq(placed, { "TOPLEFT", env.UIParent, "BOTTOMLEFT", 359, 928 - ns.UI.HOST_DROP })
    T.truthy(ns.UI.HOST_DROP > 3, "below the buttons' 3 units")
    rawset(host, "SetPoint", nil)
    rawset(ns.UI.frame, "GetLeft", nil)
    rawset(ns.UI.frame, "GetTop", nil)
    RunTimers()
    -- another addon (EnhanceQoL's Mover) puts Blizzard's window back elsewhere: placed once more, and
    -- what still sticks out takes no mouse until Blizzard's window closes (GitHub issue #5)
    local stray = { mouse = true }
    function stray:EnableMouse(on) self.mouse = on and true or false end
    function stray:IsMouseEnabled() return self.mouse end
    local holes, placings = ns.UI.Holes, 0
    rawset(ns.UI, "Holes", function() return { { frame = stray, name = "stray", rect = { 0, 0, 1, 1 } } } end)
    rawset(host, "SetPoint", function() placings = placings + 1 end)
    rawset(ns.UI.frame, "GetLeft", function() return 359 end)
    rawset(ns.UI.frame, "GetTop", function() return 928 end)
    ns.UI.PlaceHost()
    RunTimers()
    RunTimers()
    T.eq(placings, 2, "placed once more")
    T.eq(stray:IsMouseEnabled(), false, "the stray part takes no clicks")
    rawset(host, "SetPoint", nil)
    rawset(ns.UI.frame, "GetLeft", nil)
    rawset(ns.UI.frame, "GetTop", nil)
    rawset(ns.UI, "Holes", holes)
    env.CommunitiesFrame:Hide()
    T.eq(stray:IsMouseEnabled(), true, "its mouse back once the window closed")
    env.CommunitiesFrame:Show()
    RunTimers()
    -- the texts that name J name the player's own guild key (GitHub issue #6), in every language
    T.eq(ns.GuildWindowKey(), "J")
    rawset(env, "GetBindingKey", function(action) return action == "TOGGLEGUILDTAB" and "SHIFT-G" or nil end)
    rawset(env, "GetBindingText", function(key) return key == "SHIFT-G" and "Shift-G" or key end)
    T.eq(ns.WithGuildKey("J opens Blizzard's guild window"), "Shift-G opens Blizzard's guild window")
    T.eq(ns.WithGuildKey("J로 블리자드 길드 창 열기"), "Shift-G로 블리자드 길드 창 열기")
    T.eq(ns.WithGuildKey("Jaina, Joe"), "Jaina, Joe")
    for _, key in ipairs({ "OPEN_WITH_J", "OPTIONS_BLIZZARD_WINDOW", "OPTIONS_BLIZZARD_WINDOW_TIP", "OPTIONS_BANK_OPEN_TIP",
      "AWAY_PRESS_J_LOG", "AWAY_PRESS_J_MEMBER" }) do
      T.truthy(ns.WithGuildKey(ns.L[key]):find("Shift-G", 1, true), key .. " names the key")
    end
    rawset(env, "GetBindingKey", nil)
    rawset(env, "GetBindingText", nil)
    -- /guildy holes runs without a real screen (the stub frames have no size)
    ns.UI.PrintHoles()
    RunTimers()
    T.eq(errors, {})
  end)

  T.it("reads the whole club history and asks for older messages at the top", function()
    local saved, requested = env.C_Club, nil
    local function Id(n) return { epoch = (1800000000 + n) * 1000000, position = n } end
    local messages = {}
    for n = 1, 400 do
      messages[n] = { messageId = Id(n), content = "line " .. n, author = { name = "Au-Tsch", classID = 2 } }
    end
    env.C_Club = {
      GetGuildClubId = function() return 7 end,
      GetStreams = function() return { { streamId = 1, streamType = 1 } } end,
      -- newest range first, an old cached piece after it (the order seen in a real guild)
      GetMessageRanges = function()
        return { { oldestMessageId = Id(1), newestMessageId = Id(400) }, { oldestMessageId = Id(-50), newestMessageId = Id(-40) } }
      end,
      GetMessagesInRange = function(_, _, oldest) return oldest.position == 1 and messages or {} end,
      IsBeginningOfStream = function() return false end,
      RequestMoreMessagesBefore = function(_, _, before, count) requested = { before = before, count = count } end,
    }
    local lines = ns.Chat.History("guild")
    T.truthy(#lines >= 400, "all messages of the range")
    T.eq(lines[#lines].ts, 1800000400)
    T.truthy(ns.Chat.LoadOlder("guild"))
    T.eq(requested.before.position, 1)
    requested = nil
    ns.Chat.LoadOlder("guild")
    T.eq(requested, nil) -- one request at a time
    ns.Chat.OnHistoryReceived()
    env.C_Club.IsBeginningOfStream = function() return true end
    T.eq(ns.Chat.LoadOlder("guild"), false)
    -- "new since your last login": a reload keeps the mark of the session before
    local Chat = ns.Chat
    T.eq(Chat.InitSeen({}, 5000), nil)
    T.eq(Chat.InitSeen({ lastLogout = 1000, seenMark = 400 }, 5000), 1000)
    T.eq(Chat.InitSeen({ lastLogout = 4900, seenMark = 1000 }, 5000), 1000)
    local settings = {}
    Chat.OnLogout(settings, 1800000300)
    T.eq(Chat.InitSeen(settings, 1800009000), 1800000300)
    ns.UI.Show()
    ns.UI.SelectTab("chat")
    ns.UI.TabView("chat"):RenderChat() -- line 300 of 400 is the last seen one
    T.eq(Chat.HistoryState("guild"), "start")
    -- character page, member menu with ranks, back to the tab
    local member = ns.Roster.Members()[1]
    T.truthy(member, "a roster member")
    ns.UI.ShowMember(member)
    T.truthy(ns.UI.MemberPage(), "page built")
    ns.UI.MemberPage():Render()
    -- browsing: previous and next online member in the members list's order, offline skipped
    do
      local charPage = ns.UI.MemberPage()
      ns.UI.SelectTab("members")
      local view = ns.UI.TabView("members")
      view.query = nil
      view:SetFilter({}) -- (an earlier step left a filter)
      local online, offline = {}, nil
      for _, key in ipairs(ns.UI.memberOrder) do
        local m = ns.Roster.Find(key)
        if m.online then online[#online + 1] = m else offline = offline or m end
      end
      T.eq(#online, 2) -- the stub roster: two online, one offline
      ns.UI.ShowMember(online[1])
      T.eq(charPage.Next.target, online[2].key)
      T.eq(charPage.Prev.target, online[2].key) -- round at the ends
      T.eq(charPage.NavText:GetText(), ns.L.CHAR_NAV_POS:format(1, 2))
      -- the mouse stays on the button after the click: its tooltip follows the new target
      local isOwned, lines = env.GameTooltip.IsOwned, {}
      rawset(env.GameTooltip, "IsOwned", function(_, owner) return owner == charPage.Next end)
      local addLine = env.GameTooltip.AddLine
      rawset(env.GameTooltip, "AddLine", function(_, text) lines[#lines + 1] = text end)
      charPage.Next:GetScript("OnClick")(charPage.Next)
      T.eq(charPage.member.key, online[2].key)
      T.truthy(lines[1] and lines[1]:find(online[1].name, 1, true), "tooltip names the new target")
      rawset(env.GameTooltip, "IsOwned", isOwned)
      rawset(env.GameTooltip, "AddLine", addLine)
      T.eq(charPage.NavText:GetText(), ns.L.CHAR_NAV_POS:format(2, 2))
      T.eq(charPage.backTab, "members") -- browsing keeps the way back
      T.truthy(offline, "an offline member")
      ns.UI.ShowMember(offline)
      T.eq({ charPage.Prev.target, charPage.Next.target }, {})
      T.eq(charPage.NavText:GetText(), ns.L.CHAR_NAV_OFFLINE)
      ns.UI.ShowMember(member)
    end
    -- "Manage": pick members, then one secure click each, locked until the roster shows the change
    do
      local keptInfo = env.GetGuildInfo
      env.GetGuildInfo = function() return "Murloc Mafia", "GM", 0 end -- the guild master
      ns.UI.SelectTab("members")
      local view = ns.UI.TabView("members")
      view:SetManaging(true)
      T.truthy(view.ManageBar:IsShown(), "pick bar shown")
      local order = ns.UI.memberOrder
      view:TogglePick(order[1])
      view:TogglePick(order[#order], true) -- Shift: the whole range
      T.eq(#view:PickedKeys(), #order)
      T.eq(view.PickedText:GetText(), ns.L.PICKED_N:format(#order))
      view:TogglePick(order[#order]) -- a plain click takes one out again
      T.eq(#view:PickedKeys(), #order - 1)
      view:PickAll(false)
      T.eq(#view:PickedKeys(), 0)
      local ran, makira, au = ns.Roster.Find("Ran Fred"), ns.Roster.Find("Makira Farron"), ns.Roster.Find("Au Tsch")
      -- Ran Fred is the player, Au Tsch holds the lowest rank: only Makira can be demoted
      view:TogglePick(ran.key)
      view:TogglePick(makira.key)
      view:TogglePick(au.key)
      view:StartBatch("demote")
      local b, p = ns.UI.Batch()
      T.truthy(b and p:IsShown(), "batch dialog shown")
      T.eq(p.member, makira)
      -- the mouse on the button: Blizzard's /gdemote for this member, a click sends it
      for _, frame in ipairs({ p.Go, env.UIParent }) do
        rawset(frame, "GetEffectiveScale", function() return 1 end)
      end
      for k, v in pairs({ GetLeft = 100, GetBottom = 100, IsVisible = true, IsEnabled = true, GetWidth = 130, GetHeight = 22 }) do
        rawset(p.Go, k, function() return v end)
      end
      p.Go:GetScript("OnEnter")(p.Go)
      local overlay = env.GuildySecureOverlay
      T.eq(overlay:GetAttribute("macrotext"), "/gdemote " .. makira.name)
      overlay:GetScript("PostClick")(overlay, "LeftButton", false)
      T.truthy(b.waiting, "locked after the click")
      T.eq(p.Status:GetText(), ns.L.BATCH_WAITING)
      ns.Fire("ROSTER") -- no change yet: still the same member
      T.eq(p.member, makira)
      local keptRank = makira.rankIndex
      makira.rankIndex = keptRank + 1
      ns.Fire("ROSTER")
      makira.rankIndex = keptRank
      T.eq(p.member, nil) -- the change showed; nobody else can be demoted
      T.eq(p.Who:GetText(), ns.L.BATCH_DONE:format(1, 2))
      T.eq(view.managing, false) -- finished: the list leaves the mode
      p.Stop:GetScript("OnClick")(p.Stop)
      -- passing over a member
      ns.UI.RunBatch("promote", { au.key })
      b, p = ns.UI.Batch()
      T.eq(p.member, au)
      p.Skip:GetScript("OnClick")(p.Skip)
      T.eq(p.Who:GetText(), ns.L.BATCH_DONE:format(0, 1))
      p.Stop:GetScript("OnClick")(p.Stop)
      -- removing asks once, with the names
      view:SetManaging(true)
      view:TogglePick(ran.key)
      view:StartBatch("remove")
      T.truthy(env.GuildyConfirm:IsShown(), "asked before removing")
      env.GuildyConfirm:Hide()
      view:SetManaging(false)
      env.GetGuildInfo = keptInfo
      ns.UI.SelectTab("chat")
    end
    ns.UI.MemberMenu(member)
    ns.UI.CopyText(member.name)
    ns.UI.ConfirmRemove(member)
    -- one rank per click: the next rank up or down, never onto the player's own rank or below the lowest
    local low = { name = "Neu", rankIndex = 2 }
    T.eq(ns.Roster.NextRank(low, "promote"), nil)
    T.eq(ns.Roster.NextRank(low, "demote"), nil)
    local myInfo = env.GetGuildInfo
    env.GetGuildInfo = function() return "Murloc Mafia", "GM", 0 end
    T.eq(ns.Roster.NextRank(low, "promote"), "Offizier")
    T.eq(ns.Roster.NextRank({ name = "Neu", rankIndex = 1 }, "demote"), "Haifutter")
    env.GetGuildInfo = myInfo
    ns.UI.SelectTab("members")
    ns.UI.SelectTab("chat")
    -- without a guild: only the communities, back to chat on joining
    env.IsInGuild = function() return false end
    ns.Fire("GUILD")
    T.eq(ns.UI.Current(), "communities")
    ns.UI.SelectTab("members")
    T.eq(ns.UI.Current(), "communities")
    ns.UI.Hide()
    T.eq(ns.UI.IsShown(), false) -- closing closes Blizzard's window
    env.CommunitiesFrame:Show()
    T.eq(ns.UI.Current(), "communities")
    env.IsInGuild = function() return true end
    ns.Fire("GUILD")
    T.eq(ns.UI.Current(), "chat")
    Chat.InitSeen({}, 0)
    env.C_Club = saved
    T.eq(errors, {})
  end)
end)

T.describe("Harvest", function()
  T.it("shows the communities in Guildy: list, channels, chat, members, unread lines", function()
    local saved = env.C_Club
    local sent, focusedStream
    local function Id(n) return { epoch = (1800000000 + n) * 1000000, position = n } end
    env.C_Club = {
      GetGuildClubId = function() return 7 end,
      GetSubscribedClubs = function()
        return { { clubId = 7, name = "Murloc Mafia", clubType = 2 }, { clubId = 9, name = "Zander", clubType = 1 },
          { clubId = 8, name = "angler", clubType = 0 } }
      end,
      GetStreams = function(clubId)
        if clubId == 7 then return { { streamId = 1, streamType = 1 } } end
        return { { streamId = 3, name = "Off-Topic", sortOrder = 2 }, { streamId = 2, name = "General", sortOrder = 1 } }
      end,
      GetMessageRanges = function(clubId) return clubId == 7 and {} or { { oldestMessageId = Id(1), newestMessageId = Id(2) } } end,
      GetMessagesInRange = function()
        return { { messageId = Id(1), content = "hi", author = { name = "Ika-Forever", classID = 8 } },
          { messageId = Id(2), content = "yo", author = { name = "Bo" } } }
      end,
      IsBeginningOfStream = function() return true end,
      RequestMoreMessagesBefore = function() end,
      FocusStream = function(clubId, streamId) focusedStream = { clubId, streamId } return true end,
      UnfocusStream = function() focusedStream = nil end,
      SetClubPresenceSubscription = function() end,
      ClearClubPresenceSubscription = function() end,
      GetClubMembers = function() return { 1, 2, 3 } end,
      GetMemberInfo = function(_, id)
        return ({ { name = "Bo", presence = 3, level = 20 }, { name = "Ika-Forever", presence = 1, level = 33, classID = 8, zone = "Desolace" },
          { name = SECRET } })[id]
      end,
      SendMessage = function(clubId, streamId, text) sent = { clubId, streamId, text } end,
      GetInvitationsForSelf = function()
        return { { club = { clubId = 11, name = "Kodo-Zähmer" }, inviter = { name = "Bo" } }, { club = {} } }
      end,
      AcceptInvitation = function(clubId) sent = { "accept", clubId } end,
      DeclineInvitation = function(clubId) sent = { "decline", clubId } end,
      RedeemTicket = function() error("RedeemTicket is protected") end,
    }
    local C = ns.Communities
    local list = C.List()
    T.eq(#list, 2) -- not the guild
    T.eq(list[1].name, "angler")
    T.eq(C.Streams(9)[1].name, "General")
    local members = C.Members(9)
    T.eq(#members, 2) -- the secret name is left out
    T.eq(members[1].name, "Ika Forever") -- online first (names as in the guild chat)
    T.eq(members[1].online, true)
    T.eq(#C.History(9, 2), 2)
    -- a line in a community that is not shown counts as unread; a guild line does not
    T.eq(C.OnMessageAdded(9, 2), true)
    T.eq(C.OnMessageAdded(7, 1), false)
    T.eq(C.Unread(9), 1)
    -- the view: the first community selected and focused on its first channel
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("communities")
    T.eq(ns.UI.Current(), "communities")
    T.eq(focusedStream, { 8, 2 })
    local view = ns.UI.TabView("communities")
    view:Select(9)
    T.eq(focusedStream, { 9, 2 })
    T.eq(C.Unread(9), 0) -- seen now
    view:SelectStream(3)
    T.eq(focusedStream, { 9, 3 })
    view.Input:SetText("hallo")
    view.Input:GetScript("OnEnterPressed")(view.Input)
    T.eq(sent, { 9, 3, "hallo" })
    -- joining in Guildy: invitations and invite links
    local invites = C.Invitations()
    T.eq(#invites, 1) -- one without a club id is left out
    T.eq(invites[1].inviter, "Bo")
    -- invitations stand first in Guildy's list and open their own panel
    view:Render()
    T.eq(view.Clubs.rows[1].club.invite, true)
    view:SelectInvite(11)
    T.truthy(view.Invite:IsShown(), "invitation panel over the chat")
    T.eq(view.Input:IsShown(), false)
    -- its buttons click Blizzard's own Accept / Decline once Blizzard's window shows the invitation
    local accept, decline = {}, {}
    rawset(env.CommunitiesFrame, "InvitationFrame", { clubId = 11, AcceptButton = accept, DeclineButton = decline })
    rawset(env.CommunitiesFrame, "GetSelectedClubId", function() return 7 end)
    T.eq(ns.UI.Action.AnswerInvitation(11, true), nil) -- Blizzard still shows the guild
    rawset(env.CommunitiesFrame, "GetSelectedClubId", function() return 11 end)
    T.eq(ns.UI.Action.AnswerInvitation(11, true).click, accept)
    T.eq(ns.UI.Action.AnswerInvitation(11, false).click, decline)
    rawset(env.CommunitiesFrame, "GetSelectedClubId", function() return 7 end)
    rawset(env.CommunitiesFrame, "InvitationFrame", nil)
    view:Select(9)
    T.eq(view.Invite:IsShown(), false)
    T.eq(C.ParseTicket("|cffffd100|HclubTicket:AbC123|h[Join: Zander]|h|r"), "AbC123")
    T.eq(C.ParseTicket(" https://blizzard.com/invite/Xy9-z "), "Xy9-z")
    T.eq(C.ParseTicket("Qw3rT7"), "Qw3rT7")
    T.eq(C.ParseTicket("not a code"), nil)
    -- RedeemTicket is protected: Guildy writes the invite as a link into Blizzard's chat window instead
    local printed
    rawset(env.DEFAULT_CHAT_FRAME, "AddMessage", function(_, text) printed = text end)
    T.eq(C.Redeem("hallo welt"), "invalid")
    T.eq(C.Redeem("Qw3rT7"), "linked")
    T.truthy(printed:find("|HclubTicket:Qw3rT7|h", 1, true), "clickable invite link in the chat window")
    view:ShowJoin(true)
    T.truthy(view.Join:IsShown(), "join panel over the chat")
    T.eq(view.Input:IsShown(), false)
    view.Join.Link:SetText("|HclubTicket:Zz12|h[x]|h")
    view.Join.Link:GetScript("OnEnterPressed")(view.Join.Link)
    T.truthy(printed:find("|HclubTicket:Zz12|h", 1, true), "the field's link too")
    -- an invite link clicked in Guildy's chat goes the same way
    printed = nil
    view.Pane.Messages:GetScript("OnHyperlinkClick")(view.Pane.Messages, "clubTicket:Ab12", "[x]", "LeftButton")
    T.truthy(printed and printed:find("|HclubTicket:Ab12|h", 1, true), "chat link handed to Blizzard's chat")
    -- the mouse on a guild member's name and on other links: nothing breaks (the pick button needs
    -- Blizzard's guild list, which the test client lacks)
    local enter = view.Pane.Messages:GetScript("OnHyperlinkEnter")
    local someone = ns.Roster.Members()[1]
    enter(view.Pane.Messages, "player:" .. someone.name, "[" .. someone.name .. "]")
    enter(view.Pane.Messages, "player:Nobody", "[Nobody]")
    enter(view.Pane.Messages, "item:6948", "[x]")
    T.eq(errors, {})
    rawset(env.DEFAULT_CHAT_FRAME, "AddMessage", nil)
    view:Select(9)
    T.eq(view.Join:IsShown(), false) -- picking a community goes back to its chat
    T.truthy(#C.Debug() > 5, "/guildy communitydebug")
    -- an empty roster while in a guild (after leaving / joining a community) keeps the last one
    local before = #ns.Roster.Members()
    T.truthy(before > 0, "a roster to keep")
    local count = env.GetNumGuildMembers
    env.GetNumGuildMembers = function() return 0 end
    ns.Roster.Scan()
    T.eq(#ns.Roster.Members(), before)
    env.GetNumGuildMembers = count
    -- a scan that finds everyone as before redraws nothing (ROSTER waits), but still counts as a scan
    -- (ROSTER_SCAN: the days members were seen online); a member in another zone is a change
    local fired, scans = 0, 0
    ns.On("ROSTER", function() fired = fired + 1 end)
    ns.On("ROSTER_SCAN", function() scans = scans + 1 end)
    ns.Roster.Scan()
    fired, scans = 0, 0
    local kept = ns.Roster.Find("Au-Tsch")
    ns.Roster.Scan()
    T.eq({ fired, scans }, { 0, 1 })
    T.truthy(ns.Roster.Find("Au-Tsch") == kept, "the members stay the same tables")
    local info = env.GetGuildRosterInfo
    env.GetGuildRosterInfo = function(i)
      local r = { info(i) }
      if r[1] == "Au-Tsch" then r[6] = "Tanaris" end
      return unpack(r, 1, 17)
    end
    local ran = ns.Roster.Find("Ran-Fred")
    ns.Roster.Scan()
    T.eq({ fired, scans }, { 1, 2 })
    T.eq(ns.Roster.Find("Au-Tsch").zone, "Tanaris")
    -- (a guild of 958, 2026-11-23: a new table per member and scan was most of a scan's garbage) the
    -- members who did not change stay the same tables when another one changes
    T.truthy(ns.Roster.Find("Ran-Fred") == ran, "an unchanged member keeps its table")
    T.truthy(ns.Roster.Find("Au-Tsch") ~= kept, "a changed member gets a new table")
    env.GetGuildRosterInfo = info
    ns.Roster.Scan()
    T.eq(fired, 2)
    -- joins, leaves and promotions in the chat ask for the roster at most every few seconds, the last one
    -- still asked for at the end
    local requests = 0
    local request = env.C_GuildInfo.GuildRoster
    env.C_GuildInfo.GuildRoster = function() requests = requests + 1 end
    RunTimers() -- (what other parts asked for before)
    ns.Roster.Request(true)
    requests = 0
    for _ = 1, 3 do ns.Roster.RequestSoon() end
    T.eq(requests, 0)
    RunTimers()
    T.eq(requests, 1)
    env.C_GuildInfo.GuildRoster = request
    -- member since: the join the event log names is a date, everyone else is "since at least" today
    ns.Roster.Scan()
    local today = ns.Tenure.Day(ns.Now())
    local logged, others = ns.Roster.Find("Au-Tsch"), 0
    T.eq({ logged.joinedDay, logged.joinedExact }, { today - 1, true })
    T.eq(ns.GuildData().joined[logged.key], { d = today - 1, x = true })
    T.eq(ns.Roster.TenureText(logged), ns.L.SPAN_D:format(1))
    T.truthy(ns.Roster.TenureText(logged, true):find(ns.L.SPAN_D:format(1), 1, true))
    for _, m in ipairs(ns.Roster.Members()) do
      if not m.joinedExact then -- (Makira's date came from another Guildy user above)
        others = others + 1
        T.eq({ m.joinedDay, m.joinedExact }, { today })
        T.eq(ns.Roster.TenureText(m), ns.L.SPAN_MORE:format(ns.L.SPAN_TODAY))
        T.eq(ns.Roster.TenureText(m, true), ns.L.SINCE_AT_LEAST_TODAY) -- today needs no date beside it
      end
    end
    T.truthy(others > 0, "members without a join in the log")
    -- the founder has no join in the log: the oldest line that names them (here: promoting Au-Tsch a
    -- month ago) says they were in the guild since at least then
    local events, numEvents = env.GetGuildEventInfo, env.GetNumGuildEvents
    env.GetNumGuildEvents = function() return 2 end
    env.GetGuildEventInfo = function(i)
      if i == 1 then return "join", "Au-Tsch", nil, nil, 0, 0, 1, 0 end
      return "promote", "Ran-Fred", "Au-Tsch", "Officer", 0, 1, 0, 0
    end
    ns.Roster.Scan()
    local founder = ns.Roster.Find("Ran-Fred")
    T.truthy(founder.joinedDay < today - 25, "an older date from the log")
    T.eq(founder.joinedExact, nil) -- still "since at least"
    T.eq(logged.joinedExact, true) -- a join in the log is not moved by an older mention
    env.GetGuildEventInfo, env.GetNumGuildEvents = events, numEvents
    -- scans are as far apart as the guild is big: a hundred members barely wait, a guild of 958 (reported
    -- 2026-11-23: a scan and a redraw of the open list every 5 s) waits about 10 s, never longer
    T.eq(ns.Roster.ScanGap(100), 1.5)
    T.truthy(math.abs(ns.Roster.ScanGap(958) - 10) < 0.1)
    T.eq(ns.Roster.ScanGap(5000), 10)
    -- a join the event log names only now changes a kept member: still a change that redraws
    local numEvents, eventInfo = env.GetNumGuildEvents, env.GetGuildEventInfo
    env.GetNumGuildEvents = function() return 2 end
    env.GetGuildEventInfo = function(i)
      if i == 2 then return "join", "Ran-Fred", nil, nil, 0, 0, 4, 0 end
      return eventInfo(i)
    end
    local firedBefore = fired
    ns.Roster.Scan()
    T.eq(fired, firedBefore + 1)
    T.eq(ns.Roster.Find("Ran-Fred").joinedDaysAgo, 4)
    env.GetNumGuildEvents, env.GetGuildEventInfo = numEvents, eventInfo
    -- a request that brings nothing older ends the loading: no new request on every render
    local requests = 0
    env.C_Club.IsBeginningOfStream = function() return false end
    env.C_Club.RequestMoreMessagesBefore = function() requests = requests + 1 end
    T.eq(C.LoadOlder(9, 3), true)
    T.eq(C.HistoryState(9, 3), "loading")
    ns.Chat.OnHistoryReceived(9, 3)
    T.eq(C.LoadOlder(9, 3), false)
    T.eq(requests, 1)
    T.eq(C.HistoryState(9, 3), "start")
    env.C_Club.IsBeginningOfStream = function() return true end
    local created
    env.CommunitiesCreateCommunityDialog = function() created = true end
    view:ShowJoin(true)
    view.Join.Create:GetScript("OnClick")(view.Join.Create)
    T.truthy(created, "Blizzard's create dialog opened")
    env.CommunitiesCreateCommunityDialog = nil
    -- inviting: Blizzard's own list picks the community (secure click), its invite button invites
    env.C_Club.GetClubPrivileges = function() return { canSendInvitation = true } end
    view:Select(9)
    T.truthy(view.InviteSend:IsShown(), "invite button for those allowed to invite")
    local A, blizzardSelected = ns.UI.Action, 7
    local entries = { { clubId = 7, Click = function() end }, { clubId = 9, Click = function() end } }
    local inviteButton = { IsEnabled = function() return true end }
    rawset(env.CommunitiesFrame, "GetSelectedClubId", function() return blizzardSelected end)
    rawset(env.CommunitiesFrame, "InviteButton", inviteButton)
    rawset(env.CommunitiesFrame, "CommunitiesList", { ScrollBox = { ForEachFrame = function(_, fn)
      for _, entry in ipairs(entries) do fn(entry) end
    end } })
    T.eq(A.CommunityInvite(9), nil) -- Blizzard still shows the guild
    T.eq(A.SelectClub(9).click, entries[2])
    T.eq(A.SelectGuild(), nil) -- the guild is already selected there
    blizzardSelected = 9
    T.eq(A.CommunityInvite(9).click, inviteButton)
    T.eq(A.SelectClub(9), nil)
    T.eq(A.SelectGuild().click, entries[1]) -- the guild tabs pick the guild again
    -- right clicks go to Blizzard's own rows (its menus): the entry always, the member while it shows the club
    T.eq(A.ClubEntry(9).click, entries[2])
    local memberRow = { memberInfo = { guid = "Player-1-AB" }, Click = function() end }
    rawset(env.CommunitiesFrame, "MemberList", { ScrollBox = { ForEachFrame = function(_, fn) fn(memberRow) end } })
    T.eq(A.ClubMember(9, "Player-1-AB").click, memberRow)
    T.eq(A.ClubMember(8, "Player-1-AB"), nil)
    -- in battlegrounds every field of Blizzard's rows is secret (Warsong Gulch, 1.9.6: "attempt to compare
    -- field 'guid'"): no row then, and no comparison (both sides tables so a comparison reaches __eq)
    local secretMeta = { __eq = function() error("attempt to compare field 'guid' (a secret string value)") end }
    local secretGuid, otherGuid = setmetatable({}, secretMeta), setmetatable({}, secretMeta)
    local isSecret = env.issecretvalue
    env.issecretvalue = function(v) return v == SECRET or rawequal(v, secretGuid) end
    memberRow.memberInfo.guid = secretGuid
    T.eq(A.ClubMember(9, otherGuid), nil)
    local list = env.CreateFrame("Frame")
    list.ScrollBox = { ForEachFrame = function(_, fn) fn(memberRow) end }
    rawset(env.CommunitiesFrame, "MemberList", list)
    blizzardSelected = 7
    ns.UI.Notes.HoverLink(env.CommunitiesFrame, { guid = otherGuid }, function() end)
    T.eq(env.GuildyNotePick and env.GuildyNotePick:IsShown() or false, false)
    env.issecretvalue = isSecret
    -- a member row in Guildy: the pick button right-clicks Blizzard's row (its guild member menu) ...
    memberRow.memberInfo.guid = "Player-1-AB"
    local m = { guid = "Player-1-AB", name = "Au Tsch" }
    local owner = env.CreateFrame("Button")
    owner.member = m
    for key, value in pairs({ GetLeft = 100, GetBottom = 200, GetWidth = 300, GetHeight = 20, GetEffectiveScale = 1 }) do
      rawset(owner, key, function() return value end)
    end
    local parentScale = rawget(env.UIParent, "GetEffectiveScale")
    rawset(env.UIParent, "GetEffectiveScale", function() return 1 end)
    local got
    owner:SetScript("OnMouseUp", function(_, button) got = button end)
    ns.UI.Notes.HoverMember(owner, m)
    local pick = env.GuildyNotePick
    T.eq({ pick:IsShown(), pick:GetAttribute("type2"), pick:GetAttribute("clickbutton2") }, { true, "click", memberRow })
    pick:GetScript("PostClick")(pick, "RightButton", false)
    T.eq(got, nil)
    -- ... but not in the gamepad interface: Blizzard's list is off screen, and the game puts the menu
    -- beside it, empty at the screen's edge (seen in game 2026-11-22). Guildy's own menu opens instead.
    local input = env.InputUtil
    env.InputUtil = { IsGamepadUIEnabled = function() return true end }
    ns.UI.Notes.HoverMember(owner, m)
    T.eq({ pick:IsShown(), pick:GetAttribute("type2"), pick:GetAttribute("clickbutton2") }, { true, nil, nil })
    pick:GetScript("PostClick")(pick, "RightButton", false)
    T.eq(got, "RightButton")
    env.InputUtil = input
    rawset(env.UIParent, "GetEffectiveScale", parentScale)
    pick:Hide()
    blizzardSelected = 9
    rawset(env.CommunitiesFrame, "MemberList", nil)
    rawset(env.CommunitiesFrame, "CommunitiesList", nil)
    rawset(env.CommunitiesFrame, "InviteButton", nil)
    blizzardSelected = 7
    view:ShowJoin(false)
    ns.UI.SelectTab("chat")
    T.eq(focusedStream, { 7, 1 }) -- leaving the view unfocuses the channel, the guild chat focuses its own
    env.C_Club = saved
    T.eq(errors, {})
  end)

  -- CurseForge, Jayshua (2026-12-15): a community loaded slowly or not at all under Guildy
  T.it("loads a community's members and chat the way Blizzard's window does", function()
    local saved = env.C_Club
    local subscribed, ready, history = false, false, false
    local asked, membersAsked, reads = 0, {}, 0
    local function Id(n) return { epoch = (1800000000 + n) * 1000000, position = n } end
    env.C_Club = setmetatable({
      GetGuildClubId = function() return 7 end,
      GetSubscribedClubs = function() return { { clubId = 9, name = "Zander", clubType = 1 } } end,
      GetStreams = function() return { { streamId = 2, name = "General", sortOrder = 1 } } end,
      FocusStream = function() return true end,
      IsSubscribedToStream = function() return subscribed end,
      RequestMoreMessagesBefore = function() asked = asked + 1 end,
      GetMessageRanges = function() return history and { { oldestMessageId = Id(1), newestMessageId = Id(1) } } or {} end,
      GetMessagesInRange = function() return { { messageId = Id(1), content = "hi", author = { name = "Bo" } } } end,
      IsBeginningOfStream = function() return history end,
      FocusMembers = function(clubId) membersAsked[#membersAsked + 1] = clubId end,
      AreMembersReady = function() return ready end,
      GetClubMembers = function() reads = reads + 1 return ready and { 1 } or {} end,
      GetMemberInfo = function() return { name = "Bo", presence = 1, level = 20 } end,
    }, { __index = function() return function() end end })
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("overview")
    ns.UI.SelectTab("communities")
    local view = ns.UI.TabView("communities")
    -- the members are asked for once, and the count says they are on their way
    T.eq(membersAsked, { 9 })
    T.eq(view.Count:GetText(), ns.L.MODEL_LOADING)
    -- no messages are asked for before the client subscribed: an early request counted as "nothing older"
    T.eq(asked, 0)
    T.eq(ns.Communities.HistoryState(9, 2), "loading")
    subscribed = true
    Fire("CLUB_STREAM_SUBSCRIBED", 9, 2)
    T.eq(asked, 1)
    -- the history is drawn when it arrives, not with a timer seconds later
    local drawn = 0
    local render = view.RenderChat
    view.RenderChat = function(...) drawn = drawn + 1 return render(...) end
    history = true
    Fire("CLUB_MESSAGE_HISTORY_RECEIVED", 9, 2)
    T.eq(drawn, 1)
    view.RenderChat = render
    -- a burst of member events draws the members once; the guild's do nothing here
    ready, reads = true, 0
    RunTimers()
    reads = 0
    Fire("CLUB_MEMBERS_UPDATED", 9)
    for _ = 1, 50 do Fire("CLUB_MEMBER_PRESENCE_UPDATED", 9, 1, 1) end
    T.eq(reads, 0)
    RunTimers()
    T.eq(reads, 1)
    T.eq(view.Count:GetText(), ns.L.ONLINE_COUNT:format(1, 1))
    Fire("CLUB_MEMBER_PRESENCE_UPDATED", 7, 1, 1)
    RunTimers()
    T.eq(reads, 1)
    ns.UI.SelectTab("overview")
    env.C_Club = saved
    T.eq(errors, {})
  end)

  T.it("builds a queue of online, not yet read members", function()
    local now = 1700000000
    local members = {
      { key = "a", name = "A", online = true, guid = "G-A" },
      { key = "b", name = "B", online = false, guid = "G-B" },
      { key = "me", name = "Me", online = true, guid = "G-ME" },
    }
    local guild = { members = { a = { profs = { [171] = { ts = now - 10, recipes = { 1 } } } } },
      absent = { a = { [164] = now - 100 } } }
    local queue, total = ns.Harvest.BuildQueue(members, guild, now, function(m) return m.key == "me" end)
    T.eq(total, 1)
    T.eq(ns.Harvest.ServerId("Player-6949-0074341C"), "6949")
    -- order: members in the player's zone first, then those with the player's server id, then the rest;
    -- nobody is left out for their server id beforehand (it changes with the zone)
    local shards = {
      { key = "y", name = "Y", online = true, guid = "Player-6945-02", zone = "Dun Morogh" },
      { key = "x", name = "X", online = true, guid = "Player-6949-01", zone = "Dun Morogh" },
      { key = "z", name = "Z", online = true, guid = "Player-6950-03", zone = "Ironforge" },
    }
    local shardQueue, shardTotal = ns.Harvest.BuildQueue(shards, { members = {} }, now, function() return false end,
      "6949", nil, "Ironforge")
    T.eq(shardTotal, 3)
    -- own server id in the zone, own id elsewhere, other ids in the zone, the rest
    T.eq(shardQueue[1].member.key, "x")
    T.eq(shardQueue[#shardQueue].member.key, "y")
    local zoned = ns.Harvest.BuildQueue(shards, { members = {} }, now, function() return false end, "6949", nil, "Dun Morogh")
    T.eq(zoned[1].member.key, "x")
    T.eq(zoned[#zoned].member.key, "z")
    -- A is known to have alchemy (fresh): only primary professions besides it are tried, a second one may
    -- be missing; no secondary ones, and blacksmithing is known absent
    local primaries = 0
    for _, skillLine in ipairs(ns.Harvest.ORDER) do if ns.Professions.PRIMARY[skillLine] then primaries = primaries + 1 end end
    T.eq(#queue, primaries - 2)
    -- members who run Guildy share their recipes themselves: not read, only counted
    local _, userTotal, users = ns.Harvest.BuildQueue(members, guild, now, function(m) return m.key == "me" end, nil,
      function(m) return m.key == "a" end)
    T.eq(userTotal, 0)
    T.eq(users, 1)
    -- after /guildy scanreset fresh data counts as old: alchemy is read again
    guild.scanResetAt = now
    local again = ns.Harvest.BuildQueue(members, guild, now, function(m) return m.key == "me" end)
    T.eq(#again, primaries - 1)
    -- two known primary professions: only the known ones are read
    local two = { members = { a = { profs = { [171] = { rank = 100 }, [182] = { rank = 50 }, [185] = { src = "note" } } } } }
    local twoQueue = ns.Harvest.BuildQueue(members, two, now, function(m) return m.key == "me" end)
    T.eq(#twoQueue, 2) -- alchemy and cooking (herbalism has no book)
    T.eq(twoQueue[1].skillLine, 171)
    for _, entry in ipairs(queue) do T.eq(entry.member.key, "a") end
  end)

  T.it("runs through online members and stops", function()
    local opened = {}
    env.SetItemRef = function(link) opened[#opened + 1] = link end
    T.truthy(ns.Harvest.IsGuildyUser(ns.Roster.Find("Au Tsch")), "Au Tsch sent Guildy data earlier")
    local isUser = ns.Harvest.IsGuildyUser
    ns.Harvest.IsGuildyUser = function() return false end -- read Au Tsch anyway for this test
    ns.Harvest.log = { { result = "found", member = "Old" } }
    -- Guildy knows nothing about Au Tsch's professions here: every book profession is tried
    local auProfs = ns.GuildData().members["au tsch"].profs
    ns.GuildData().members["au tsch"].profs = {}
    -- sound effects are off while reading and come back afterwards
    local cvars = { Sound_EnableSFX = "1" }
    env.GetCVar = function(name) return cvars[name] end
    env.SetCVar = function(name, value) cvars[name] = value end
    ns.Harvest.Start()
    T.eq(cvars.Sound_EnableSFX, "0")
    T.eq(#ns.Harvest.log, 0) -- a new run starts with an empty log
    ns.Harvest.IsGuildyUser = isUser
    T.truthy(ns.Harvest.IsRunning(), "running")
    ns.UI.Show()
    ns.UI.SelectTab("professions") -- status column with progress bar while running
    -- in combat the run pauses and the status column says so; afterwards it goes on
    env.InCombatLockdown = function() return true end
    RunTimers(2)
    T.truthy(ns.Harvest.IsRunning(), "still running in combat")
    T.truthy(ns.Harvest.InCombatPause(), "paused in combat")
    T.eq(cvars.Sound_EnableSFX, "1") -- the game's sound is back during the combat pause
    T.truthy(env.GuildyDB.harvestSfx == nil, "nothing left to restore while paused")
    env.InCombatLockdown = function() return false end
    RunTimers(60)
    T.eq(ns.Harvest.IsRunning(), false)
    T.eq(cvars.Sound_EnableSFX, "1")
    T.eq(env.GuildyDB.harvestSfx, nil)
    -- cut off by a reload: given back at the next login
    env.GuildyDB.harvestSfx = "1"
    cvars.Sound_EnableSFX = "0"
    ns.Harvest.RestoreSound()
    T.eq(cvars.Sound_EnableSFX, "1")
    env.GetCVar, env.SetCVar = nil, nil
    ns.GuildData().members["au tsch"].profs = auProfs
    T.truthy(#opened > 0, "opened links")
    T.eq(ns.GuildData().absent["au tsch"], nil) -- no answer is not "absent"
    -- the run's first look got no answer: tried once more, then the member is skipped
    T.eq(ns.Harvest.log[2].result, "retry")
    T.eq(ns.Harvest.log[1].result, "silent")
    T.eq(#opened, 2)
    T.eq(opened[1], opened[2])
    -- no book was read in this run: the silence may be the server slowing down, so it is not remembered
    T.eq((ns.GuildData().silent or {})["au tsch"], nil)
    ns.GuildData().silent = { ["au tsch"] = ns.Now() }
    env.SlashCmdList.GUILDY("scanreset")
    T.eq(ns.GuildData().silent["au tsch"], nil)
    ns.TradeSkill.Debug()
    env.SetItemRef = nil
    ns.UI.SelectTab("professions")
    -- after the run the results can be closed: the recipe book comes back
    local profView = ns.UI.TabView("professions")
    T.truthy(profView.Status:IsShown(), "results shown after the run")
    profView.Status.Close:GetScript("OnClick")()
    T.eq(profView.Status:IsShown(), false)
    T.eq(errors, {})
  end)

  -- Reported 2026-12-15 (CurseForge, Empi3): after a run the results stood where the recipe book belongs,
  -- and a click on a member only marked the row
  T.it("gives the recipe book back when a member or a profession is clicked after a run", function()
    ns.UI.SelectTab("professions")
    local view = ns.UI.TabView("professions")
    local function Results()
      view.statusClosed = nil
      view:Refresh()
      T.truthy(view.Status:IsShown(), "results shown after the run")
    end
    local function MemberRow()
      for _, row in ipairs(view.Members.rows) do
        if row:IsShown() and row.item and row.item.member then return row end
      end
    end
    Results()
    local row = MemberRow()
    row:GetScript("OnMouseUp")(row, "LeftButton")
    T.eq(view.Status:IsShown(), false, "a member")
    T.truthy(view.BookBox:IsShown(), "the recipe book is back")
    T.eq(view.memberKey, row.item.member.key)
    Results()
    local prof = view.Rail.rows[1]
    prof:GetScript("OnMouseUp")(prof, "LeftButton")
    T.eq(view.Status:IsShown(), false, "a profession")
    T.truthy(view.BookBox:IsShown(), "the recipe book is back")
    -- the menu of a right click is no reason to close them
    Results()
    row = MemberRow()
    row:GetScript("OnMouseUp")(row, "RightButton")
    T.truthy(view.Status:IsShown(), "a right click leaves the results")
    -- while a run goes on its status stays, and its results show afterwards
    local isRunning, progress = ns.Harvest.IsRunning, ns.Harvest.Progress
    ns.Harvest.IsRunning = function() return true end
    ns.Harvest.Progress = function() return 1, 2, 1, 1, 4, 30 end
    row:GetScript("OnMouseUp")(row, "LeftButton")
    T.truthy(view.Status:IsShown(), "still reading")
    ns.Harvest.IsRunning, ns.Harvest.Progress = isRunning, progress
    view:Refresh()
    T.truthy(view.Status:IsShown(), "the results of the run")
    view.Status.Close:GetScript("OnClick")()
    T.eq(errors, {})
  end)
end)
T.describe("Hall of Fame", function()
  T.it("reads own and nearby statistics, merges shared ones and shows both views", function()
    env.GetStatisticsCategoryList = function() return { 128, 14821 } end
    env.GetCategoryNumAchievements = function(cat) return cat == 128 and 2 or 1 end
    env.GetStatistic = function(cat, i)
      if cat == 128 then return i == 1 and "1298" or "672 (Humanoid)", false, i == 1 and 107 or 1487 end
      return "2", false, 63570
    end
    env.GetAchievementInfo = function(id) return id, "Siege über Edwin van Cleef (Todesminen)" end
    env.GetCategoryInfo = function(id) return "Kategorie " .. id end
    env.GetInventoryItemLink = function(_, slot) if slot == 1 or slot == 16 then return "item" .. slot end end
    env.GetItemInfo = function(link) return "Item", link, link == "item16" and 4 or 2, link == "item16" and 40 or 30 end
    ns.GameStats.UpdateOwn()
    local me = ns.GuildData().members[ns.Names.Key(ns.PlayerName())]
    T.eq(me.stats.v[107], 1298)
    T.eq(me.stats.v[ns.Stats.GEAR.ILVL], 350)
    T.eq(me.stats.v[ns.Stats.GEAR.EPIC], 1)
    ns.GameStats.OnEquipmentChanged()
    -- only C_Item.GetItemInfo, item info not loaded at first: the last equipment stays, a retry reads it
    local getItemInfo, loaded, requested = env.GetItemInfo, false, 0
    env.GetItemInfo = nil
    env.GetInventoryItemID = function(_, slot) if slot == 1 or slot == 16 then return slot end end
    env.C_Item = { GetItemInfo = function(link) if loaded then return getItemInfo(link) end end,
      RequestLoadItemDataByID = function() requested = requested + 1 end }
    env.GetInventoryItemLink = function(_, slot) if slot == 1 or slot == 16 then return "item16" end end
    ns.GameStats.UpdateOwn()
    T.eq(me.stats.v[ns.Stats.GEAR.ILVL], 350)
    T.eq(requested, 2)
    loaded = true
    local serverTime = env.GetServerTime
    env.GetServerTime = function() return 1700000100 end
    RunTimers()
    env.GetServerTime = serverTime
    T.eq(me.stats.v[ns.Stats.GEAR.ILVL], 400)
    env.GetItemInfo, env.C_Item = getItemInfo, nil
    T.eq(me.stats.v[63570], 2)

    -- a guild member in the target: comparison
    local set
    env.SetAchievementComparisonUnit = function(unit) set = unit return true end
    env.ClearAchievementComparisonUnit = function() end
    env.GetComparisonStatistic = function(id) return id == 107 and "1077" or "--" end
    env.UnitExists = function() return true end
    env.UnitIsPlayer = function() return true end
    env.UnitIsUnit = function() return false end
    env.UnitIsConnected = function() return true end
    env.UnitName = function(unit) if unit == "target" then return "Au", "Tsch" end return "Ran", "Fred" end
    env.UnitGUID = function() return "Player-1-03" end
    Fire("PLAYER_TARGET_CHANGED")
    T.eq(set, "target")
    Fire("INSPECT_ACHIEVEMENT_READY", "Player-1-03")
    RunTimers(1)
    T.eq(ns.GuildData().members["au tsch"].stats.v[107], 1077)
    T.eq(ns.GuildData().members["au tsch"].stats.src, "seen")

    -- with inspect: the equipment is read right after the statistics and stored with them
    local inspected, cleared
    env.NotifyInspect = function(unit) inspected = unit end
    env.ClearInspectPlayer = function() cleared = true end
    local ownLink = env.GetInventoryItemLink
    env.GetInventoryItemLink = function(unit, slot)
      if unit == "target" and (slot == 1 or slot == 16) then return "item16" end
      return ownLink(unit, slot)
    end
    ns.GuildData().members["au tsch"].stats = nil
    ns.GameStats._ResetForTest()
    Fire("PLAYER_TARGET_CHANGED")
    T.eq(inspected, "target") -- the inspect goes out with the request
    Fire("INSPECT_ACHIEVEMENT_READY", "Player-1-03")
    RunTimers(1)
    T.eq(ns.GuildData().members["au tsch"].stats, nil) -- waits for the equipment
    Fire("INSPECT_READY", "Player-1-03")
    RunTimers(1)
    T.eq(ns.GuildData().members["au tsch"].stats.v[107], 1077)
    T.eq(ns.GuildData().members["au tsch"].stats.v[ns.Stats.GEAR.ILVL], 400)
    T.truthy(cleared)
    -- the PvP rank comes with the same inspect (INSPECT_HONOR_UPDATE, the seventh value), also after it
    local honorRank = 3
    env.GetInspectHonorData = function() return 0, 0, 0, 0, 120, 0, honorRank, 10, 750 end
    ns.GuildData().members["au tsch"].stats = nil
    ns.GameStats._ResetForTest()
    Fire("PLAYER_TARGET_CHANGED")
    Fire("INSPECT_ACHIEVEMENT_READY", "Player-1-03")
    RunTimers(1)
    Fire("INSPECT_HONOR_UPDATE")
    Fire("INSPECT_READY", "Player-1-03")
    RunTimers(1)
    T.eq(ns.Stats.PvpRank(ns.GuildData().members["au tsch"].stats.v), 3)
    honorRank = 5
    Fire("INSPECT_HONOR_UPDATE") -- after the inspect was stored: into the record
    T.eq(ns.Stats.PvpRank(ns.GuildData().members["au tsch"].stats.v), 5)
    env.GetInspectHonorData = nil
    -- the links arrive slot by slot: Guildy waits until they stop growing
    ns.GuildData().members["au tsch"].stats = nil
    ns.GameStats._ResetForTest()
    local arrived = 1
    env.GetInventoryItemLink = function(unit, slot)
      if unit == "target" and (slot == 1 or (slot == 16 and arrived > 1)) then return "item16" end
      return ownLink(unit, slot)
    end
    Fire("PLAYER_TARGET_CHANGED")
    Fire("INSPECT_ACHIEVEMENT_READY", "Player-1-03")
    RunTimers(1)
    Fire("INSPECT_READY", "Player-1-03")
    T.eq(ns.GuildData().members["au tsch"].stats, nil)
    arrived = 2
    RunTimers(3)
    T.eq(ns.GuildData().members["au tsch"].stats.v[ns.Stats.GEAR.EPIC], 2)
    env.GetInventoryItemLink = function(unit, slot)
      if unit == "target" and (slot == 1 or slot == 16) then return "item16" end
      return ownLink(unit, slot)
    end
    -- no inspect answer: the statistics are stored alone after the wait
    ns.GuildData().members["au tsch"].stats = nil
    ns.GameStats._ResetForTest()
    Fire("PLAYER_TARGET_CHANGED")
    Fire("INSPECT_ACHIEVEMENT_READY", "Player-1-03")
    RunTimers(1)
    RunTimers(1)
    T.eq(ns.GuildData().members["au tsch"].stats.v[107], 1077)
    T.eq(ns.GuildData().members["au tsch"].stats.v[ns.Stats.GEAR.ILVL], nil)
    -- the target is gone when the equipment arrives, a nameplate still shows the member
    ns.GuildData().members["au tsch"].stats = nil
    ns.GameStats._ResetForTest()
    Fire("PLAYER_TARGET_CHANGED")
    Fire("INSPECT_ACHIEVEMENT_READY", "Player-1-03")
    RunTimers(1)
    local guidOf = env.UnitGUID
    env.UnitGUID = function(unit) if unit == "nameplate7" then return "Player-1-03" end end
    env.GetInventoryItemLink = function(unit, slot)
      if unit == "nameplate7" and (slot == 1 or slot == 16) then return "item16" end
      return ownLink(unit, slot)
    end
    Fire("INSPECT_READY", "Player-1-03")
    RunTimers(1)
    T.eq(ns.GuildData().members["au tsch"].stats.v[ns.Stats.GEAR.ILVL], 400)
    env.UnitGUID = guidOf
    -- nobody shows the member when the equipment arrives: kept and read on the next look
    ns.GuildData().members["au tsch"].stats = nil
    ns.GameStats._ResetForTest()
    env.GetInventoryItemLink = function(unit, slot)
      if unit == "target" and (slot == 1 or slot == 16) then return "item16" end
      return ownLink(unit, slot)
    end
    Fire("PLAYER_TARGET_CHANGED")
    Fire("INSPECT_ACHIEVEMENT_READY", "Player-1-03")
    RunTimers(1)
    env.UnitGUID = function() return nil end
    Fire("INSPECT_READY", "Player-1-03")
    RunTimers(8)
    T.eq(ns.GuildData().members["au tsch"].stats.v[107], 1077)
    T.eq(ns.GuildData().members["au tsch"].stats.v[ns.Stats.GEAR.ILVL], nil)
    env.UnitGUID = guidOf
    Fire("PLAYER_TARGET_CHANGED")
    T.eq(ns.GuildData().members["au tsch"].stats.v[ns.Stats.GEAR.ILVL], 400)
    -- Blizzard's achievement frame does not get the comparison event while Guildy asks
    local events = { INSPECT_ACHIEVEMENT_READY = true }
    env.AchievementFrameComparison = {
      IsEventRegistered = function(_, e) return events[e] == true end,
      UnregisterEvent = function(_, e) events[e] = nil end,
      RegisterEvent = function(_, e) events[e] = true end,
    }
    ns.GuildData().members["au tsch"].stats = nil
    ns.GameStats._ResetForTest()
    Fire("PLAYER_TARGET_CHANGED")
    T.eq(events.INSPECT_ACHIEVEMENT_READY, nil)
    Fire("INSPECT_ACHIEVEMENT_READY", "Player-1-03")
    RunTimers(1)
    T.eq(events.INSPECT_ACHIEVEMENT_READY, true)
    Fire("INSPECT_READY", "Player-1-03")
    RunTimers(1)
    env.AchievementFrameComparison = nil
    -- statreset: a member read a moment ago is asked again right away
    set = nil
    Fire("PLAYER_TARGET_CHANGED")
    T.eq(set, nil)
    env.SlashCmdList.GUILDY("statreset")
    Fire("PLAYER_TARGET_CHANGED")
    T.eq(set, "target")
    Fire("INSPECT_ACHIEVEMENT_READY", "Player-1-03")
    RunTimers(1)
    Fire("INSPECT_READY", "Player-1-03")
    RunTimers(1)
    env.NotifyInspect, env.ClearInspectPlayer, env.GetInventoryItemLink = nil, nil, ownLink

    local testing = ns.GameStats.TESTING
    ns.GameStats.TESTING = false
    -- mouseover: ignored while switched off, read when on, safeguard mark cleared after the answer
    set = nil
    env.UnitName = function(unit) if unit == "mouseover" then return "Makira", "Farron" end return "Au", "Tsch" end
    env.UnitGUID = function() return "Player-1-04" end
    env.GetTime = (function(t) return function() t = t + 20 return t end end)(10000)
    T.eq(env.GuildyDB.settings.statMouseover, true) -- on by default since 1.0.1
    ns.GameStats.ToggleMouseover()
    Fire("UPDATE_MOUSEOVER_UNIT")
    T.eq(set, nil)
    ns.GameStats.ToggleMouseover()
    Fire("UPDATE_MOUSEOVER_UNIT")
    T.eq(set, "mouseover")
    T.eq(env.GuildyDB.mouseoverProbe, "Makira Farron")
    Fire("INSPECT_ACHIEVEMENT_READY", "Player-1-04")
    RunTimers(1)
    T.eq(env.GuildyDB.mouseoverProbe, nil)
    T.eq(ns.GuildData().members["makira farron"].stats.v[107], 1077)
    -- an answer that arrives in parts: the second read completes it
    ns.GuildData().members["au tsch"].stats = nil
    env.UnitName = function() return "Au", "Tsch" end
    env.UnitGUID = function() return "Player-1-03" end
    local reads = 0
    env.GetComparisonStatistic = function(id)
      if id == 107 then return reads > 0 and "500" or "--" end
      return id == 98 and "12" or "--"
    end
    set = nil
    Fire("PLAYER_TARGET_CHANGED")
    T.eq(set, "target")
    Fire("INSPECT_ACHIEVEMENT_READY", "Player-1-03")
    reads = 1
    RunTimers(1)
    T.eq(ns.GuildData().members["au tsch"].stats.v[107], 500)
    -- level 21 without creature kills: incomplete, not stored
    ns.GuildData().members["au tsch"].stats = nil
    ns.GameStats._ResetForTest()
    env.GetComparisonStatistic = function(id) return id == 98 and "12" or "--" end
    Fire("PLAYER_TARGET_CHANGED")
    Fire("INSPECT_ACHIEVEMENT_READY", "Player-1-03")
    RunTimers(1)
    T.eq(ns.GuildData().members["au tsch"].stats, nil)
    -- a mark left from the last session switches mouseover off again
    env.GuildyDB.mouseoverProbe = "Makira Farron"
    ns.GameStats.Start()
    T.eq(env.GuildyDB.settings.statMouseover, false)
    T.eq(env.GuildyDB.mouseoverProbe, nil)
    ns.GameStats.TESTING = testing

    -- a Guildy user shares their own statistics
    local P = ns.Protocol
    -- a record from far ahead would win every merge for good: refused
    local ahead = P.Encode("STAT", { m = "Makira Farron", s = { ts = ns.Now() + 86400, src = "self", v = { ["107"] = 99999 } } })
    local makira = ns.GuildData().members["makira farron"]
    local kills = makira and makira.stats and makira.stats.v[107]
    for _, part in ipairs(P.Chunk("s0", ahead)) do Fire("CHAT_MSG_ADDON", "GUILDY", part, "GUILD", "Makira-Farron") end
    T.eq(makira and makira.stats and makira.stats.v[107], kills)
    T.truthy(kills ~= 99999, "read nearby before")
    local base = ns.Now() + 10 -- newer than the reading nearby, within the five minutes allowed ahead
    local payload = P.Encode("STAT", { m = "Makira Farron", s = { ts = base, src = "self", v = { ["107"] = 4210 } } })
    for _, part in ipairs(P.Chunk("s1", payload)) do Fire("CHAT_MSG_ADDON", "GUILDY", part, "GUILD", "Makira-Farron") end
    T.eq(ns.GuildData().members["makira farron"].stats.v[107], 4210)

    env.SlashCmdList.GUILDY("statshow Makira Farron")
    env.SlashCmdList.GUILDY("statshow Niemand")
    env.SlashCmdList.GUILDY("statshow")
    ns.UI.Show()
    ns.UI.SelectTab("fame")
    local view = ns.UI.TabView("fame")
    T.truthy(view, "fame view built")
    -- PvP page: a member with honorable kills and duels gets a row (honorable kills, duels won : lost)
    local pvp = P.Encode("STAT", { m = "Makira Farron", s = { ts = base + 100, src = "self",
      v = { ["107"] = 4210, ["588"] = 41, ["319"] = 14, ["320"] = 13, ["839"] = 5 } } })
    for _, part in ipairs(P.Chunk("s2", pvp)) do Fire("CHAT_MSG_ADDON", "GUILDY", part, "GUILD", "Makira-Farron") end
    view.page, view.period = "pvp", "all"
    view:ShowHome()
    T.truthy(view.Pvp:IsShown(), "PvP table shown on the PvP page")
    T.truthy(view.Pvp.List.rows[1] and view.Pvp.List.rows[1]:IsShown(), "PvP row for Makira")
    T.eq(view.Pvp.List.rows[1].Cols.duels:GetText(), "14 : 13")
    T.eq(view.Pvp.List.rows[1].Cols.rate:GetText(), "52 %")
    T.eq(view.Pvp.List.rows[1].Cols.rank:GetText(), "|cff9a8f78–|r") -- no rank known
    -- the rank shared by the member's Guildy: number and the game's title for the player's faction
    local rankMsg = P.Encode("STAT", { m = "Makira Farron", s = { ts = base + 200, src = "self",
      v = { ["107"] = 4210, ["588"] = 41, ["319"] = 14, ["320"] = 13, ["839"] = 5, [tostring(ns.Stats.PVP_RANK)] = 4 } } })
    for _, part in ipairs(P.Chunk("s3", rankMsg)) do Fire("CHAT_MSG_ADDON", "GUILDY", part, "GUILD", "Makira-Farron") end
    local title = env.PVP_RANK_7_0
    env.PVP_RANK_7_0 = "Unteroffizier"
    view:ShowHome()
    -- the gold badge of Blizzard's battleground scoreboard, then the rank in brackets and the title
    view:ShowHome()
    T.eq(view.Pvp.List.rows[1].Cols.rank:GetText(), "|TInterface\\PvPRankBadges\\PvPRank03:20:20|t (3) Unteroffizier")
    env.PVP_RANK_7_0 = title
    -- a click on a member's row opens their character page, as the tooltip says
    local showMember, opened = ns.UI.ShowMember, nil
    ns.UI.ShowMember = function(m) opened = m end
    local pvpRow = view.Pvp.List.rows[1]
    pvpRow:GetScript("OnMouseUp")(pvpRow, "LeftButton")
    ns.UI.ShowMember = showMember
    T.eq(opened, pvpRow.member)
    T.truthy(opened, "the row knows its member")
    for _, page in ipairs(ns.Stats.PAGES) do
      view.page = page.key
      for _, period in ipairs({ "all", "month", "last" }) do
        view.period = period
        view:Refresh()
        view:ShowDetail(107)
        view:ShowDetail("bosses")
        view:ShowDetail(ns.Stats.GEAR.ILVL)
        view:ShowDetail("spent")
        view:ShowHome()
      end
    end
    -- statistics Forever miscounts carry the note about the Blizzard bug, whatever the period
    for _, period in ipairs({ "all", "month" }) do
      view.period = period
      view:ShowDetail(332)
      T.eq(view.BoardNote:GetText(), ns.L.FAME_NOTE_MISCOUNTED)
      view:ShowDetail(919)
      T.eq(view.BoardNote:GetText(), ns.L.FAME_NOTE_MISCOUNTED)
    end
    view.period = "all"
    view:ShowDetail(107)
    T.eq(view.BoardNote:GetText(), ns.L.FAME_NOTE_ALL)
    view:ShowHome()
    RunTimers()
    T.eq(errors, {})
  end)

  T.it("customizes the member list style in the options", function()
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("members")
    local members = ns.UI.TabView("members")
    local function Headers()
      local count = 0
      for _, row in ipairs(members.List.rows) do
        if row:IsShown() and row.Section:IsShown() then count = count + 1 end
      end
      return count
    end
    T.truthy(Headers() > 0, "sections by default")
    ns.UI.ToggleOptions()
    local options = ns.UI.Options()
    T.truthy(options and options:IsShown(), "options open")
    for _, key in ipairs({ "general", "chat", "members", "professions", "bank", "faq" }) do options:Select(key) end
    -- the Hall of Fame has no tab of its own any more: asked for, the options open where they were
    T.eq(options.Panels.fame, nil)
    ns.UI.ShowOptions("fame")
    T.eq(options.selected, "faq")
    -- members: twinks stand on their own; chat: no icons
    local lists = options.Panels.members
    local function Toggle(check, on)
      check:SetChecked(on)
      check:GetScript("OnClick")(check)
    end
    -- a twink standing on its own is still marked as one, and its tooltip names the main (an online alt
    -- whose main is offline read like anyone else, CurseForge 2026-12-14)
    local twink, main
    for _, m in ipairs(ns.Roster.Members()) do
      if m.online and not twink then twink = m elseif not m.online and not main then main = m end
    end
    T.truthy(twink and main, "an online and an offline member")
    local keptMains = ns.DB().myMains
    ns.DB().myMains = { [twink.key] = main.key }
    ns.Fire("FAMILY")
    Toggle(lists.Twinks, false)
    T.eq(ns.Settings().memberTwinks, false)
    local marked, plain
    for _, row in ipairs(members.List.rows) do
      if row:IsShown() and row.member then
        local text = row.Cells.name:GetText()
        T.eq(text:find("^      ") == nil, true)
        if row.member.key == twink.key then
          marked = text:find(ns.L.TWINK, 1, true) ~= nil
          world.calls.texts = {}
          row:GetScript("OnEnter")(row)
          T.truthy(table.concat(world.calls.texts, "\n"):find(ns.L.TWINK_OF:format(""):gsub("%s+$", ""), 1, true),
            "the tooltip names the main")
          env.GameTooltip:Hide()
          world.calls.texts = nil
        elseif row.member.key == main.key then
          -- the main is offline but its twink is not: the player counts as online
          plain = text:find(ns.L.TWINK, 1, true) == nil
            and row.Cells.lastOnline:GetText() == ns.L.ONLINE_ON_ALT
        end
      end
    end
    T.eq({ marked, plain }, { true, true })
    -- the Main column: an alt names its main there instead of the tag after its name, the main says so,
    -- and sorting by it puts a player's characters together (CurseForge, theAnton81)
    members:ToggleColumn("main")
    local cells, places = {}, {}
    members.sort, members.desc = "main", false
    members:Refresh()
    for i, row in ipairs(members.List.rows) do
      if row:IsShown() and row.member then
        cells[row.member.key] = row.Cells.main:GetText()
        places[row.member.key] = i
        if row.member.key == twink.key then
          T.eq(row.Cells.name:GetText():find(ns.L.TWINK .. "|r", 1, true), nil)
        end
      end
    end
    T.eq({ cells[twink.key], cells[main.key] }, { main.name, ns.L.COL_MAIN })
    T.eq(math.abs(places[twink.key] - places[main.key]), 1)
    members:LoadSort()
    members:ToggleColumn("main")
    Toggle(lists.Twinks, true)
    -- in sections, the main stands under Online with the online twink right under it; the header
    -- still counts characters online
    local section, under, onlineHeader, onlineCount = nil, nil, nil, 0
    for _, row in ipairs(members.List.rows) do
      if row:IsShown() and row.Section:IsShown() then
        local header = row.Section:GetText()
        section = header:find(ns.L.SECTION_ONLINE:match("^(.-)%%d"), 1, true) == 1
        if section then onlineHeader = header end
      elseif row:IsShown() and row.member then
        if section and row.member.online then onlineCount = onlineCount + 1 end
        if row.member.key == main.key then T.eq(section, true) end
        if row.member.key == twink.key then under = row.Cells.name:GetText():find("^      ") ~= nil end
      end
    end
    T.eq(under, true)
    T.eq(onlineHeader, ns.L.SECTION_ONLINE:format(onlineCount))
    -- online only keeps the main for its twink
    members:SetFilterValue("onlineOnly", true)
    local kept
    for _, row in ipairs(members.List.rows) do
      if row:IsShown() and row.member and row.member.key == main.key then kept = true end
    end
    T.eq(kept, true)
    members:SetFilterValue("onlineOnly", nil)
    -- the chat tab's online list names the main after the alt, and only there
    ns.UI.SelectTab("chat")
    local chat, behind = ns.UI.TabView("chat"), nil
    local suffix = ns.L.SEP .. ns.DisplayName(main.name)
    for _, row in ipairs(chat.List.rows) do
      if row:IsShown() and row.member then
        local text = row.Name:GetText() or ""
        if row.member.key == twink.key then behind = text:find(suffix, 1, true) ~= nil end
      end
    end
    T.eq(behind, true)
    -- the rank mark after the name, as in Blizzard's list; before it when switched off (Ran Fred is an officer)
    local function OfficerRow()
      chat:Refresh()
      for _, row in ipairs(chat.List.rows) do
        local text = row:IsShown() and row.member and row.Name:GetText()
        if text and text:find("UI-Group-AssistantIcon", 1, true) then return text end
      end
    end
    local after = OfficerRow() or ""
    T.truthy(after:find("AssistantIcon", 1, true) and not after:find("^|T"), "after the name by default: " .. after)
    ns.Settings().rankMarkRight = false
    T.truthy((OfficerRow() or ""):find("^|T"), "before the name, switched off")
    ns.Settings().rankMarkRight = nil
    ns.UI.SelectTab("members")
    Toggle(lists.Twinks, false)
    ns.DB().myMains = keptMains
    ns.Fire("FAMILY")
    Toggle(lists.Twinks, true)
    T.eq(ns.Settings().memberTwinks, nil)
    -- members: an empty note shows "no note", or nothing once that is switched off
    local function NoNoteCells()
      local n = 0
      for _, row in ipairs(members.List.rows) do
        if row:IsShown() and row.member and (row.Cells.note:GetText() or ""):find(ns.L.NO_NOTE_CELL, 1, true) then n = n + 1 end
      end
      return n
    end
    T.truthy(NoNoteCells() > 0, "a member without a note says so")
    Toggle(lists.NoNoteMark, false)
    T.eq(ns.Settings().memberNoNote, false)
    T.eq(NoNoteCells(), 0)
    Toggle(lists.NoNoteMark, true)
    T.eq(ns.Settings().memberNoNote, nil)
    T.truthy(NoNoteCells() > 0, "the mark is back")
    -- the chat's profession icons are opt-in: off until switched on
    local chatProfs = options.Panels.chat.ChatProfs
    ns.Settings().chatProfs = nil
    options.Panels.chat:Refresh()
    T.eq(chatProfs:GetChecked(), false)
    Toggle(chatProfs, true)
    T.eq(ns.Settings().chatProfs, true)
    ns.UI.SelectTab("chat")
    Toggle(chatProfs, false)
    T.eq(ns.Settings().chatProfs, nil)
    -- general: sharing the own characters' data
    local share = options.Panels.general.Share
    local shared = ns.Settings().share
    Toggle(share, false)
    T.eq(ns.Settings().share, false)
    Toggle(share, true)
    T.eq(ns.Settings().share, true)
    ns.Settings().share = shared
    -- professions: a cooldown craft unticked is left out of what Guildy shows, its reading stays
    local panel = options.Panels.professions
    panel:Refresh()
    local arcanite
    for _, check in ipairs(panel.CooldownChecks) do
      if check.spell == 17187 then arcanite = check end
    end
    T.truthy(arcanite, "Transmute: Arcanite in the list")
    T.eq(arcanite:GetChecked(), true)
    local me = ns.Roster.Find("Ran Fred")
    ns.GuildData().cooldowns = ns.GuildData().cooldowns or {}
    ns.GuildData().cooldowns["ran fred"] = { ts = ns.Now(), v = ns.Cooldowns.REV, cd = { [17187] = 0, [18560] = 0 } }
    local function Shows(spell)
      for _, entry in ipairs(ns.UI.CooldownsOf(me) or {}) do
        if entry.spell == spell then return true end
      end
      return false
    end
    T.eq(Shows(17187), true)
    Toggle(arcanite, false)
    T.eq(ns.Settings().hiddenCooldowns, { [17187] = true })
    T.eq(Shows(17187), false)
    T.truthy(ns.GuildData().cooldowns["ran fred"].cd[17187], "still read and shared")
    Toggle(arcanite, true)
    T.eq(ns.Settings().hiddenCooldowns, nil)
    T.eq(Shows(17187), true)
    -- every tooltip position draws a member's tooltip
    for _, mode in ipairs(ns.UI.TOOLTIP_ANCHORS) do
      ns.Settings().tooltipAnchor = mode
      T.eq(ns.UI.TooltipAnchor(), mode)
      ns.UI.MemberTooltip(members.List.rows[2], ns.Roster.Members()[1])
    end
    ns.Settings().tooltipAnchor = nil
    T.eq(ns.UI.TooltipAnchor(), "cursor")
    ns.UI.SelectTab("members")
    -- a click on a style card changes the list at once
    for _, card in ipairs(options.Panels.members.Cards) do
      card:GetScript("OnMouseUp")(card)
      T.eq(ns.Settings().memberStyle, card.style)
      T.eq(Headers() > 0, card.style == "sections")
    end
    ns.Settings().memberStyle = nil
    -- members: the characters of this account, sorted into players (two people sharing one account)
    local db = ns.DB()
    local ownBefore, familiesBefore = db.ownChars, ns.GuildData().families
    db.ownChars = { ["ran fred"] = true, ["au tsch"] = true }
    ns.GuildData().families = {}
    options:Select("members")
    local players = options.Panels.members.Players
    T.eq(#players.List.items, 2)
    local auRow
    for _, row in ipairs(players.List.rows) do
      if row:IsShown() and row.key == "au tsch" then auRow = row end
    end
    T.truthy(auRow, "a row for Au Tsch")
    local two = auRow.Player.buttons[2]
    two:GetScript("OnClick")(two)
    T.eq(db.ownChars["au tsch"], 2)
    T.eq(db.ownChars["ran fred"], true)
    T.eq(#ns.Family.Of("ran fred", ns.Roster.Members(), ns.GuildData().families, db.ownChars), 0)
    local one = auRow.Player.buttons[1]
    one:GetScript("OnClick")(one)
    T.eq(db.ownChars["au tsch"], true)
    db.ownChars, ns.GuildData().families = ownBefore, familiesBefore
    ns.Fire("FAMILY")
    -- the FAQ: questions with their answers, the wrong alt links first
    options:Select("faq")
    local faq = options.Panels.faq
    T.truthy(faq:IsShown(), "faq shown")
    T.truthy(#faq.Entries >= 4, "four questions or more")
    T.eq(faq.Entries[1].Question:GetText(), ns.L.FAQ_ALTS_WRONG_Q)
    ns.UI.ToggleOptions()
    T.eq(options:IsShown(), false)
    T.eq(errors, {})
  end)

  T.it("remembers the sort of the member list", function()
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("members")
    local view = ns.UI.TabView("members")
    local settings = ns.Settings()
    settings.memberSort = nil
    view:LoadSort()
    T.eq({ view.sort, view.desc }, { "level", true }) -- what Guildy ships
    -- a click on a heading sorts by it and keeps that, a second one turns it round
    view.Headers.name:GetScript("OnClick")(view.Headers.name)
    T.eq(settings.memberSort, { key = "name", desc = false })
    view.Headers.name:GetScript("OnClick")(view.Headers.name)
    T.eq(settings.memberSort, { key = "name", desc = true })
    -- the next session starts with it
    view.sort, view.desc = "level", true
    view:LoadSort()
    T.eq({ view.sort, view.desc }, { "name", true })
    -- a sort this Guildy does not know, or a column that cannot sort: level again
    settings.memberSort = { key = "nonsense", desc = false }
    view:LoadSort()
    T.eq({ view.sort, view.desc }, { "level", true })
    settings.memberSort = { key = "note", desc = false }
    view:LoadSort()
    T.eq(view.sort, "level")
    settings.memberSort = nil
    view:LoadSort()
    view:Refresh()
    T.eq(errors, {})
  end)

  T.it("remembers online only and folded twinks of the member list", function()
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("members")
    local view = ns.UI.TabView("members")
    local settings = ns.Settings()
    settings.memberOnline, settings.memberFold = nil, nil
    view:LoadSaved()
    T.eq({ view.filter.onlineOnly, view.fold }, { nil, nil }) -- what Guildy ships
    -- a tick keeps it
    view.OnlineCheck:SetChecked(true)
    view.OnlineCheck:GetScript("OnClick")(view.OnlineCheck)
    view.FoldCheck:SetChecked(true)
    view.FoldCheck:GetScript("OnClick")(view.FoldCheck)
    T.eq({ settings.memberOnline, settings.memberFold }, { true, true })
    -- the next session starts with both ticked
    view.filter, view.fold = {}, nil
    view.OnlineCheck:SetChecked(false)
    view.FoldCheck:SetChecked(false)
    view:LoadSaved()
    T.eq({ view.filter.onlineOnly, view.fold }, { true, true })
    T.eq({ view.OnlineCheck:GetChecked(), view.FoldCheck:GetChecked() }, { true, true })
    -- a drill-down from the overview shows its members, the kept choice stays for the next session
    view:SetFilter({ level = 60 })
    T.eq(view.filter.onlineOnly, nil)
    T.eq(settings.memberOnline, true)
    -- the toolbar's reset clears online only for good, folding is no filter and stays
    view:ResetFilters()
    T.eq({ settings.memberOnline, settings.memberFold }, { nil, true })
    -- unticked again: nothing kept
    view.FoldCheck:SetChecked(false)
    view.FoldCheck:GetScript("OnClick")(view.FoldCheck)
    T.eq(settings.memberFold, nil)
    -- "Reset all customizations" in the options clears both and the open list follows, sort included
    settings.memberOnline, settings.memberFold, settings.memberSort = true, true, { key = "name", desc = false }
    view:LoadSaved()
    T.eq({ view.filter.onlineOnly, view.fold, view.sort }, { true, true, "name" })
    ns.UI.ToggleOptions()
    local options = ns.UI.Options()
    options.Panels.general.ResetAll:GetScript("OnClick")(options.Panels.general.ResetAll)
    ns.UI.ToggleOptions()
    T.eq({ settings.memberOnline, settings.memberFold, settings.memberSort }, { nil, nil, nil })
    T.eq({ view.filter.onlineOnly, view.fold, view.sort, view.desc }, { nil, nil, "level", true })
    T.eq(view.OnlineCheck:GetChecked(), false)
    T.eq(errors, {})
  end)

  T.it("arranges the columns of the member list at their headings", function()
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("members")
    local view = ns.UI.TabView("members")
    local settings = ns.Settings()
    local function Shown()
      local keys = {}
      for _, column in ipairs(view.shown) do keys[#keys + 1] = column.key end
      return table.concat(keys, " ")
    end
    local all = Shown()
    T.truthy(all:find("^level name rank "), all)
    T.eq(view.AddColumn:IsShown(), false)
    -- "Customize": a handle over every heading, "Columns" in the place of "Reset"
    view.Edit:GetScript("OnClick")(view.Edit)
    T.eq(view.editing, true)
    T.eq(view.Edit:GetText(), ns.L.BOARD_DONE)
    T.eq(view.Tools.Presets:IsShown(), true)
    T.eq(view.Reset:IsShown(), false)
    T.eq(view.OnlineCheck:IsShown(), false) -- the filters make room for the line of help
    T.eq(view.Summary:GetText(), ns.L.MEMBERS_HINT)
    T.eq(view.AddColumn:IsShown(), true) -- "member since" only shows once it is added
    T.eq(view.Headers.joined:IsShown(), false)
    view:ToggleColumn("joined")
    T.eq(settings.memberColumns, { joined = true })
    T.eq(view.Headers.joined:IsShown(), true)
    T.truthy(Shown():find("joined", 1, true), Shown())
    T.eq(view.AddColumn:IsShown(), true) -- the class column is still to add
    T.eq(view.Headers.class:IsShown(), false)
    view:ToggleColumn("class")
    T.eq(settings.memberColumns, { joined = true, class = true })
    T.eq(view.Headers.class:IsShown(), true)
    T.truthy(Shown():find("name class rank ", 1, true), Shown())
    T.eq(view.AddColumn:IsShown(), true) -- the player's own notes are still to add
    view:ToggleColumn("myNote")
    T.eq(view.Headers.myNote:IsShown(), true)
    T.eq(view.AddColumn:IsShown(), true) -- the main is still to add
    view:ToggleColumn("main")
    T.truthy(Shown():find("name main class ", 1, true), Shown())
    T.eq(view.AddColumn:IsShown(), false) -- nothing is hidden: nothing to add
    view:ToggleColumn("main")
    view:ToggleColumn("myNote")
    view:ToggleColumn("class")
    view:ToggleColumn("joined")
    T.eq(settings.memberColumns, nil)
    T.eq(view.AddColumn:IsShown(), true)
    T.eq(view.Handles.rank:IsShown(), true)
    T.eq(view.Handles.level.Remove, false) -- level and name always stay
    T.eq(view.Handles.name.Remove, false)
    -- the x of a heading hides its column, the menu brings it back
    local remove = view.Handles.rank.Remove
    remove:GetScript("OnClick")(remove)
    T.eq(settings.memberColumns, { rank = false })
    T.eq(view.Headers.rank:IsShown(), false)
    T.eq(Shown():find("rank", 1, true), nil)
    T.eq(view.AddColumn:IsShown(), true)
    local items = view:ColumnItems()
    T.eq({ #items, items[1].isTitle, items[2].text, items[3].text, items[4].text, items[5].text, items[6].text },
      { 6, true, ns.L.COL_MAIN, ns.L.COL_CLASS, ns.L.COL_RANK, ns.L.COL_JOINED, ns.L.COL_MYNOTE })
    items[4].onClick()
    T.eq(view.AddColumn:IsShown(), true)
    T.eq(settings.memberColumns, nil)
    T.eq(view.Headers.rank:IsShown(), true)
    view:ToggleColumn("name") -- not one of those that can go
    T.eq(settings.memberColumns, nil)
    -- drag a heading: the list shows the columns as they will be, nothing is stored until the mouse lets go
    local x, down = 500, true
    env.GetCursorPosition = function() return x, 300 end
    env.IsMouseButtonDown = function() return down end
    local zone
    for _, column in ipairs(view.shown) do
      if column.key == "zone" then zone = column end
    end
    view:StartDrag("move", "rank")
    x = 500 + (zone.x + zone.width / 2 + 5) - (view.Headers.rank:GetWidth() / 2 + 229) -- its middle just past the zone's
    view:Track()
    T.eq(view.Marker:IsShown(), true)
    T.truthy(Shown():find("zone rank", 1, true), Shown())
    T.eq(settings.memberOrder, nil)
    down = false
    view:Track()
    T.eq(view.Marker:IsShown(), false)
    T.truthy(Shown():find("zone rank", 1, true), Shown())
    T.eq(type(settings.memberOrder), "table")
    T.eq(settings.memberWidths, nil)
    -- and back to where it was: the order is Guildy's own again and nothing is stored
    down, x = true, 500
    local rank
    for _, column in ipairs(view.shown) do
      if column.key == "rank" then rank = column end
    end
    local middle = rank.x + rank.width / 2
    view:StartDrag("move", "rank")
    x = 500 - middle -- to the left edge: before everything
    view:Track()
    T.truthy(Shown():find("^rank level name"), Shown())
    x = 500 - middle + 200 -- between the middles of the name and the item level
    view:Track()
    down = false
    view:Track()
    T.eq(Shown(), all)
    T.eq(settings.memberOrder, nil)
    -- drag the right edge of a heading: its width
    down, x = true, 500
    view:StartDrag("size", "rank")
    x = 540
    view:Track()
    T.eq(view.Headers.rank:GetWidth(), 140)
    T.eq(settings.memberWidths, nil)
    down = false
    view:Track()
    T.eq(settings.memberWidths, { rank = 140 })
    down, x = true, 500
    view:StartDrag("size", "rank")
    x = 100
    view:Track()
    down = false
    view:Track()
    T.eq(settings.memberWidths, { rank = ns.Columns.MIN_WIDTH })
    -- a drag that customizing ends with is taken back
    down, x = true, 500
    view:StartDrag("move", "zone")
    x = 0
    view:Track()
    view:SetEditing(false)
    T.eq(settings.memberOrder, nil)
    T.eq(Shown(), all)
    T.eq(view.Handles.rank:IsShown(), false)
    T.eq(view.Reset:IsShown(), true)
    T.eq(view.OnlineCheck:IsShown(), true)
    T.truthy(view.Summary:GetText() ~= ns.L.MEMBERS_HINT, "the count again")
    view:StartDrag("move", "zone") -- nothing to drag outside customizing
    view:Track()
    T.eq(settings.memberOrder, nil)
    -- "Restore defaults" under the presets: Guildy's columns
    settings.memberOrder, settings.memberColumns = { "note", "level" }, { zone = false }
    view:Refresh()
    T.truthy(Shown():find("^note level name"), Shown())
    view:ResetColumns()
    T.eq({ settings.memberOrder, settings.memberWidths, settings.memberColumns }, {})
    T.eq(Shown(), all)
    -- leaving the tab ends customizing
    view:SetEditing(true)
    ns.UI.SelectTab("chat")
    T.eq(view.editing, false)
    env.GetCursorPosition, env.IsMouseButtonDown = nil, nil
    T.eq(errors, {})
  end)

  T.it("changes a single tile or title card of a Hall of Fame page where it stands", function()
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("fame")
    local view = ns.UI.TabView("fame")
    local board = view.board
    local picker = ns.UI.FamePicker
    local settings = ns.Settings()
    board:SetSize(1100, 520)
    view.page, view.mode = "general", "home"
    view:Refresh()
    local page = ns.Stats.PAGES[1]
    local a, b = page.headline[1], page.headline[2]
    board:SetEditing(true)
    view:Refresh()
    -- a handle over every tile and title card that shows, none over the tables
    T.eq(#board:Parts("tiles"), #page.headline)
    T.eq(#board:Parts("cards"), ns.Stats.MAX_CARDS)
    T.eq(#board:Parts("gear"), 0)
    T.eq(board:Parts("tiles")[1]:IsShown(), true)
    T.eq(board:Parts("tiles")[1].Remove:IsShown(), true)
    -- every box under the same strip; both rows are full: no + on them
    T.eq(board.defs.tiles.Cover.Name:GetText(), ns.L.OPTIONS_KIND_TILES)
    T.eq(board.defs.gear.Cover.Name:GetText(), ns.L.FAME_GEAR)
    T.eq({ board.defs.tiles.Cover.Add:IsShown(), board.defs.cards.Cover.Add:IsShown(), board.defs.gear.Cover.Add:IsShown() },
      { false, false, false })
    T.eq(board.defs.tiles.Cover.Gear:IsShown(), false)
    T.eq(view.Fresh:GetText(), ns.L.BOARD_HINT)
    T.eq(picker.State(), nil)
    -- a click on the second tile: the list for that one, and only what the row does not show yet
    local x, y = 300, 300
    env.GetCursorPosition = function() return x, y end
    env.IsMouseButtonDown = function() return false end
    local handle = board:Parts("tiles")[2]
    handle:GetScript("OnMouseDown")(handle, "LeftButton")
    handle:GetScript("OnMouseUp")(handle, "LeftButton")
    board:Track() -- (the mouse let go without moving: the box stays, nothing is stored)
    local open, window = picker.State()
    T.eq({ open.page, open.kind, open.index }, { "general", "tiles", 2 })
    T.eq(window:IsShown(), true)
    T.eq(window.Title:GetText(), ns.UI.Fame.TileName(b))
    T.eq(settings.fameLayout, nil)
    T.eq(handle.Mark:IsShown(), true)
    T.eq(board:Parts("tiles")[1].Mark:IsShown(), false)
    local items = picker.Items()
    T.truthy(#items > 20, "every other statistic")
    for _, item in ipairs(items) do T.truthy(item.id ~= a and item.id ~= b, "not one that shows already") end
    -- an entry of the list takes the tile's place; the others stay where they are
    T.eq(#window.List.items, #items)
    local row = window.List.rows[1]
    local chosen = row.id
    row:GetScript("OnMouseUp")(row)
    T.eq(settings.fameTiles.general[2], chosen)
    T.eq(settings.fameTiles.general[1], a)
    T.eq(#settings.fameTiles.general, #page.headline)
    T.eq(view.Tiles[2].id, chosen) -- the tab shows it at once
    T.eq(picker.State(), nil)
    T.eq(window:IsShown(), false)
    -- dragging a tile moves its box and opens nothing
    handle:GetScript("OnMouseDown")(handle, "LeftButton")
    x = 340
    handle:GetScript("OnMouseUp")(handle, "LeftButton")
    board:Track()
    T.eq(picker.State(), nil)
    x = 300
    -- move the tile, the list stays with it; the ends of the row have nowhere to go
    view:EditPart("tiles", 2)
    picker.Move(-1)
    T.eq(settings.fameTiles.general[1], chosen)
    T.eq(settings.fameTiles.general[2], a)
    T.eq(picker.State().index, 1)
    T.eq(board:Parts("tiles")[1].Mark:IsShown(), true)
    picker.Move(-1)
    T.eq(settings.fameTiles.general[1], chosen)
    -- the search narrows the list
    window.Search:SetText("zzz no such statistic")
    window.Search:GetScript("OnTextChanged")(window.Search)
    T.eq(#picker.Items(), 0)
    window.Search:SetText("")
    window.Search:GetScript("OnTextChanged")(window.Search)
    T.eq(#picker.Items(), #items)
    -- take it away; a second click on the open tile closes its list
    picker.Remove()
    T.eq(#settings.fameTiles.general, #page.headline - 1)
    T.eq(settings.fameTiles.general[1], a)
    T.eq(picker.State(), nil)
    view:EditPart("tiles", 1)
    view:EditPart("tiles", 1)
    T.eq(picker.State(), nil)
    -- the button of the box adds one at the end, as long as the row has room
    local add = board.defs.tiles.Cover.Add
    T.eq(add:IsShown(), true)
    add:GetScript("OnClick")(add)
    T.eq(picker.State().index, nil)
    T.eq(window.Title:GetText(), ns.L.OPTIONS_TILES_MORE)
    T.eq(window.Left:IsShown(), false)
    picker.Choose(b)
    T.eq(settings.fameTiles.general[#page.headline], b)
    T.eq(picker.Full("general", "tiles"), true)
    view:EditPart("tiles", nil)
    T.eq(picker.State(), nil)
    -- a row keeps its last tile
    settings.fameTiles = { general = { b } }
    view:Refresh()
    T.eq(#board:Parts("tiles"), 1)
    T.eq(board:Parts("tiles")[1].Remove:IsShown(), false)
    view:EditPart("tiles", 1)
    picker.Remove()
    T.eq(settings.fameTiles.general, { b })
    picker.Hide()
    -- the x of a handle takes that one away without opening anything
    settings.fameTiles = { general = { a, b } }
    view:Refresh()
    local x2 = board:Parts("tiles")[2].Remove
    x2:GetScript("OnClick")(x2)
    T.eq(settings.fameTiles.general, { a })
    T.eq(picker.State(), nil)
    -- the title cards the same way, also with a title of another page
    view:EditPart("cards", 1)
    T.eq(window.Title:GetText(), ns.L["FAME_TITLE_" .. page.titles[1].key])
    picker.Choose("GOLD")
    T.eq(settings.fameCards.general[1], "GOLD")
    T.eq(settings.fameCards.general[2], page.titles[2].key)
    T.eq(view.Cards[1].stat, 328)
    picker.Choose("AUCTION") -- nothing is open: nothing happens
    T.eq(settings.fameCards.general[1], "GOLD")
    -- another page of the tab: a list open for this one closes
    view:EditPart("cards", 2)
    view.page = "pvp"
    view:Refresh()
    T.eq(picker.State(), nil)
    T.eq(settings.fameCards.pvp, nil)
    view.page = "general"
    view:Refresh()
    -- "Restore defaults" among the presets: tiles, title cards and boxes as Guildy ships them
    local preset = board.Presets
    T.eq(preset:IsShown(), true)
    ns.UI.FamePicker.Restore("general")
    T.eq({ settings.fameTiles, settings.fameCards }, {})
    view:Refresh()
    T.eq(view.Tiles[1].id, a)
    -- the list goes when customizing ends, and so do the handles
    view:EditPart("tiles", 3)
    board.Edit:GetScript("OnClick")(board.Edit)
    T.eq(board.editing, false)
    T.eq(picker.State(), nil)
    T.eq(#board:Parts("tiles"), 0)
    T.truthy(view.Fresh:GetText() ~= ns.L.BOARD_HINT, "the count of members again")
    board:SetEditing(true)
    view:Refresh()
    view:EditPart("cards", 1)
    ns.UI.SelectTab("chat")
    T.eq(picker.State(), nil)
    T.eq(board.editing, false)
    env.GetCursorPosition, env.IsMouseButtonDown = nil, nil
    T.eq(errors, {})
  end)

  T.it("shows the fun page: silly titles, the resident's dungeon and the badge table", function()
    env.CommunitiesFrame:Show()
    local guild, now = ns.GuildData(), env.GetServerTime()
    local ran, au = guild.members["ran fred"], guild.members["au tsch"]
    local keptRan, keptAu = ran.stats, au.stats
    -- Ran: falls and flight paths for two badges, 40 Shadowfang runs; Au: one badge, fire deaths
    ran.stats = { ts = now, src = "self", v = { [114] = 12, [349] = 550, [1092] = 40, [63570] = 3 }, months = {} }
    au.stats = { ts = now, src = "seen", v = { [115] = 6, [108] = 20 }, months = {} }
    ns.Fire("STATS")
    ns.UI.SelectTab("fame")
    local view = ns.UI.TabView("fame")
    view.board:SetSize(1100, 520)
    view.page, view.mode, view.period = "fun", "home", "all"
    view:Refresh()
    local L = ns.L
    T.eq(view.Cards[1].Title:GetText(), L.FAME_TITLE_CRISPY)
    T.truthy(view.Cards[1].Name:GetText():find("Au", 1, true), "Au is extra crispy")
    local resident = view.Cards[4]
    T.eq(resident.stat, "resident")
    T.truthy(resident.Name:GetText():find("Ran", 1, true), "Ran is the resident")
    -- the dungeon's name in place of the statistic's
    T.truthy(resident.Value:GetText():find("^40" .. L.SEP:gsub("%p", "%%%0")), resident.Value:GetText())
    T.eq(resident.Value:GetText():find(L.FAME_RESIDENT, 1, true), nil)
    -- its ranking, in this month too
    view:ShowDetail("resident")
    T.eq(view.BoardTitle:GetText(), L.FAME_RESIDENT)
    view.period = "month"
    view:Refresh()
    view.period = "all"
    view:ShowHome()
    -- the badge table: Ran with two badges before Au with one
    local items = view.Badges.List.items
    T.eq(#items, 2)
    T.eq(items[1].key, "ran fred")
    T.eq(items[2].key, "au tsch")
    T.truthy(view.Badges.hint(items[1]):find(L.BADGE_GRAVITY, 1, true), "the tooltip names the badges")
    T.truthy(view.Badges.hint(items[1]):find(L.BADGE_FLYER, 1, true), "both of them")
    -- the character page lists them as icons among the facts
    ns.UI.ShowMember(ns.Roster.Find("Ran Fred"))
    local fact = ns.UI.MemberPage().Hero.Facts.badges
    T.eq(fact.Label:GetText(), L.CHAR_BADGES)
    T.eq(fact.Value:GetText(), ns.UI.BadgeIcons(ns.Stats.Badges(ran.stats.v), 16))
    T.truthy(fact.Value:GetText():find("Spell_Magic_FeatherFall", 1, true), "the falling badge")
    fact:GetScript("OnEnter")(fact)
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    T.truthy(fact.Value:GetText():find("Spell_Fire_Fire", 1, true), "the fire badge")
    ran.stats, au.stats = keptRan, keptAu
    ns.Fire("STATS")
    ns.UI.Hide()
    T.eq(errors, {})
  end)

  T.it("keeps the boxes of every Hall of Fame page on a board of its own", function()
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("fame")
    local view = ns.UI.TabView("fame")
    local board = view.board
    board:SetSize(1100, 520)
    local function Placed()
      local keys = {}
      for key in pairs(board.placed) do keys[#keys + 1] = key end
      table.sort(keys)
      return table.concat(keys, " ")
    end
    -- each page as Guildy ships it
    local shipped = { general = "cards gear tiles", economy = "cards economy income spending tiles",
      dungeons = "cards dungeons tiles", reputation = "cards reputation tiles", pvp = "cards pvp tiles",
      fun = "badges cards tiles" }
    for _, page in ipairs(ns.Stats.PAGES) do
      view.page, view.mode = page.key, "home"
      view:Refresh()
      T.eq(Placed(), shipped[page.key], page.key)
      T.eq(board:Rows(), 12, page.key)
      T.eq(#ns.Grid.Clean(ns.UI.FAME_LAYOUTS[page.key], function(key) return board.defs[key] and board.defs[key].min end),
        #ns.UI.FAME_LAYOUTS[page.key], page.key)
    end
    T.eq(view.Badges:IsShown(), true)
    -- back to the PvP page for what follows
    view.page = "pvp"
    view:Refresh()
    T.eq(ns.Settings().fameLayout, nil)
    T.eq(view.Gear:IsShown(), false)
    T.eq(view.Pvp:IsShown(), true)
    -- the tiles fill their box side by side
    T.eq(view.TilesBox:GetWidth(), 1100)
    local tiles = #ns.Stats.PAGES[5].headline
    T.eq(math.floor(view.Tiles[1]:GetWidth() + 0.5), math.floor((1100 - 8 * (tiles - 1)) / tiles + 0.5))
    T.eq(view.Tiles[1]:GetHeight(), view.TilesBox:GetHeight())
    -- customizing the PvP page: the equipment table added below, the title cards taken away
    board:SetEditing(true)
    T.eq(board.Presets:IsShown(), true)
    T.eq(board:Insert("gear", board.AddBar.gap), true)
    T.eq(board.placed.gear, { k = "gear", x = 0, y = 12, w = 12, h = 6 })
    T.eq(view.Gear:IsShown(), true)
    board:Remove("cards")
    T.eq(Placed(), "gear pvp tiles")
    T.eq(board.placed.pvp.y, 2) -- what stood below moved up
    T.eq(view.CardsBox:IsShown(), false)
    local saved = ns.Settings().fameLayout
    T.eq(#saved.pvp, 3)
    T.eq(saved.general, nil)
    -- the other pages stand as they were
    view.page = "general"
    view:Refresh()
    T.eq(Placed(), shipped.general)
    T.eq(board.editing, true)
    -- all statistics are no place for boxes: customizing ends there, and its button goes
    view:ShowDetail(107)
    T.eq(board.editing, false)
    T.eq(board.Edit:IsShown(), false)
    T.eq(board:IsShown(), false)
    view:ShowHome()
    T.eq(board.Edit:IsShown(), true)
    T.eq(board:IsShown(), true)
    -- "Restore defaults" under the presets: the page as Guildy ships it, and nothing stored
    view.page = "pvp"
    view:Refresh()
    T.eq(Placed(), "gear pvp tiles")
    board:Preset(nil)
    T.eq(Placed(), shipped.pvp)
    T.eq(ns.Settings().fameLayout, nil)
    -- resetting everything in the options takes the layouts along
    ns.Settings().fameLayout = { general = { { k = "tiles", x = 0, y = 0, w = 12, h = 2 } } }
    ns.Settings().memberOrder, ns.Settings().memberWidths = { "note" }, { rank = 150 }
    view.page = "general"
    view:Refresh()
    T.eq(Placed(), "tiles")
    ns.UI.ShowOptions("general")
    local reset = ns.UI.Options().Panels.general.ResetAll
    reset:GetScript("OnClick")(reset)
    T.eq({ ns.Settings().fameLayout, ns.Settings().memberOrder, ns.Settings().memberWidths }, {})
    T.eq(Placed(), shipped.general)
    ns.UI.HideOptions()
    view.page = ns.Stats.PAGES[1].key
    view:Refresh()
    ns.UI.SelectTab("chat")
    T.eq(errors, {})
  end)
end)

T.describe("Made-up names for pictures", function()
  local REAL = { "Makira", "Farron", "Au Tsch", "Au-Tsch", "Ran Fred", "Ran-Fred", "Lightspark", "Murloc Mafia",
    "Mrglmrgl", "Discord", "hallo", "Haifutter" }

  -- every view the screenshot run shows, every member's page and tooltip
  local function ShowEverything()
    for _, shot in ipairs(ns.UI.SHOTS) do shot[2]() end
    ns.UI.SetShotPhase(nil) -- a run takes the endgame view back itself
    for _, m in ipairs(ns.Roster.Members()) do
      ns.UI.ShowMember(m)
      ns.UI.MemberTooltip(env.UIParent, m)
    end
    ns.UI.SelectTab("chat")
    ns.UI.HideOptions()
  end

  local function Leaks(texts)
    local found = {}
    for _, text in ipairs(texts) do
      -- the target of a chat link is not drawn (and has to stay real: a click whispers that player)
      text = text:gsub("|H[^|]*|h", "")
      for _, real in ipairs(REAL) do
        if text:find(real, 1, true) then found[#found + 1] = real .. " in: " .. text end
      end
    end
    return found
  end

  T.it("shows no real name, note, guild name or chat line anywhere", function()
    env.CommunitiesFrame:Show()
    Fire("CHAT_MSG_GUILD", "hallo zusammen", "Au-Tsch", "", "", "", "", 0, 0, "", 0, 1, "Player-1-03")
    -- the test itself is able to find them: with real names the same walk does show them
    world.calls.texts = {}
    ShowEverything()
    T.truthy(#Leaks(world.calls.texts) > 5, "real names found while they are shown")
    env.SlashCmdList.GUILDY("shots anon")
    T.eq(ns.Anon.on, true)
    world.calls.texts = {}
    ShowEverything()
    local shown = world.calls.texts
    world.calls.texts = nil
    T.truthy(#shown > 200, "the views were drawn")
    T.eq(table.concat(Leaks(shown), " ;; "), "")
    -- the PvP page gets sample values, on a copy: the stored statistics stay as they are
    local stored = { ts = 5, src = "self", v = { [107] = 12 }, months = {} }
    local sample
    for i = 1, 20 do
      sample = ns.Anon.Stats(stored, "member " .. i, 40)
      if sample ~= stored then break end
    end
    T.truthy(sample ~= stored and sample.v[588] > 0 and sample.v[107] == 12, "sample PvP values beside the real ones")
    T.eq(stored.v, { [107] = 12 })
    -- the same member has the same stand-in everywhere, and stays findable under the real name
    local makira = ns.Roster.Find("Makira Farron")
    T.truthy(makira and makira.name ~= "Makira Farron", "a made-up name")
    T.eq(makira.name, ns.Anon.Name("Makira-Farron"))
    T.eq(makira.fullName, "Makira-Farron")
    T.eq(errors, {})
  end)

  T.it("keeps nothing under a made-up name and gives the real names back", function()
    local guild = ns.GuildData()
    local before = 0
    for _ in pairs(guild.members) do before = before + 1 end
    local makira = ns.Roster.Find("Makira Farron")
    ns.Store.Member(guild, makira.name).profs[171] = { ts = 5, src = "relay" }
    local after = 0
    for _ in pairs(guild.members) do after = after + 1 end
    T.eq(after, before)
    env.SlashCmdList.GUILDY("shots anon")
    T.eq(ns.Anon.on, false)
    T.eq(ns.Roster.Find("Makira Farron").name, "Makira Farron")
    T.eq(ns.Anon.Name("Makira Farron"), "Makira Farron")
    T.eq(errors, {})
  end)
end)

T.describe("Activity in game", function()
  local function Today() return ns.Activity.Day(env.GetServerTime()) end

  T.it("marks the days members were seen online", function()
    local guild = ns.GuildData()
    guild.seenSince = nil
    for _, member in pairs(guild.members) do member.seen = nil end
    Fire("GUILD_ROSTER_UPDATE")
    RunTimers()
    T.eq(guild.seenSince, Today())
    T.eq(guild.members["ran fred"].seen, { [Today()] = true })
    T.eq(guild.members["makira farron"].seen, { [Today() - 3] = true }) -- last online 3 days and 2 hours ago
    T.eq(errors, {})
  end)

  T.it("marks nothing while names are made up for pictures", function()
    local guild = ns.GuildData()
    guild.seenSince = nil
    for _, member in pairs(guild.members) do member.seen = nil end
    env.SlashCmdList.GUILDY("shots anon")
    Fire("GUILD_ROSTER_UPDATE")
    RunTimers()
    T.eq(guild.seenSince, nil)
    T.eq(guild.members["ran fred"].seen, nil)
    env.SlashCmdList.GUILDY("shots anon")
    RunTimers()
    T.eq(ns.Anon.on, false)
    T.eq(errors, {})
  end)

  T.it("counts the days the own character was played", function()
    env.UnitName = function() return "Ran", "Fred" end
    env.GetStatisticsCategoryList = function() return { 128 } end
    env.GetCategoryNumAchievements = function() return 1 end
    env.GetStatistic = function() return "12", false, 107 end
    local serverTime = env.GetServerTime
    env.GuildyDB.ownDays = nil
    local before = ns.GuildData().members["ran fred"].stats
    if before then before.v[ns.Stats.DAYS] = nil end
    ns.GameStats.UpdateOwn()
    local stats = ns.GuildData().members["ran fred"].stats
    T.eq(stats.v[ns.Stats.DAYS], 1)
    ns.GameStats.UpdateOwn()
    T.eq(ns.GuildData().members["ran fred"].stats.v[ns.Stats.DAYS], 1) -- the same day
    env.GetServerTime = function() return serverTime() + 86400 end
    ns.GameStats.UpdateOwn()
    T.eq(ns.GuildData().members["ran fred"].stats.v[ns.Stats.DAYS], 2)
    env.GetServerTime = serverTime
    T.eq(errors, {})
  end)

  T.it("computes the activity of the guild and prints it on /guildy activity", function()
    local activity = ns.GameActivity.Get()
    local chars = 0
    for _, player in ipairs(activity.players) do chars = chars + #player.chars end
    T.eq(chars, #ns.Roster.Members())
    T.eq(#activity.month, #ns.Activity.MONTH_ROWS)
    T.eq(#activity.summary.buckets, 5)
    T.truthy(ns.GameActivity.Get() == activity, "kept until something changes")
    ns.Fire("STATS")
    T.truthy(ns.GameActivity.Get() ~= activity, "computed anew after new statistics")
    local printed
    rawset(env.DEFAULT_CHAT_FRAME, "AddMessage", function(_, text) printed = text end)
    env.SlashCmdList.GUILDY("activity")
    rawset(env.DEFAULT_CHAT_FRAME, "AddMessage", nil)
    T.truthy(printed and printed:find("[Guildy]", 1, true) and printed:find(ns.L.ACTIVITY_REPORT:match("^[^:]+"), 1, true), tostring(printed))
    T.eq(errors, {})
  end)
end)

T.describe("Overview phases", function()
  local function View()
    ns.UI.SelectTab("overview")
    return ns.UI.TabView("overview")
  end

  T.it("follows the guild until somebody chooses, then keeps the choice", function()
    local settings = ns.Settings()
    settings.overviewPhase = nil
    T.eq(ns.UI.OverviewPhase(), "level")
    local view = View()
    view:Refresh()
    T.eq(view.Level:IsShown(), true)
    T.eq(view.Endgame:IsShown(), false)
    local button = view.Phase.buttons[2]
    button:GetScript("OnClick")(button)
    T.eq(settings.overviewPhase, "endgame")
    T.eq(ns.UI.OverviewPhase(), "endgame")
    T.eq(view.Endgame:IsShown(), true)
    T.eq(view.Level:IsShown(), false)
    T.eq(errors, {})
  end)

  T.it("offers the same choice in the options, with automatic", function()
    local items = ns.UI.OverviewPhaseItems()
    T.eq(#items, 3)
    T.eq(items[3].checked, true) -- endgame, chosen on the switch
    items[1].onClick()
    T.eq(ns.Settings().overviewPhase, nil)
    T.eq(ns.UI.OverviewPhaseItems()[1].checked, true)
    items[2].onClick()
    T.eq(ns.Settings().overviewPhase, "level")
    T.eq(View().Level:IsShown(), true)
    T.eq(errors, {})
  end)

  T.it("shows the endgame view with and without statistics", function()
    ns.Settings().overviewPhase = "endgame"
    local view = View()
    view:Refresh()
    view:OnResize()
    T.truthy(view.EndgameView, "built")
    T.eq(errors, {})
    local guild, kept = ns.GuildData(), {}
    for key, member in pairs(guild.members) do
      kept[key] = member.stats
      member.stats = nil
    end
    ns.Fire("STATS")
    view:Refresh()
    T.eq(view.EndgameView.Pulse:GetText(), "–") -- nobody has a score
    for key, member in pairs(guild.members) do member.stats = kept[key] end
    ns.Fire("STATS")
    ns.Settings().overviewPhase = nil
    view:Refresh()
    T.eq(errors, {})
  end)
end)

T.describe("Members tab drill-downs of the endgame view", function()
  local function Listed(view)
    local keys = {}
    for _, item in ipairs(view.List.items) do
      if item.m then keys[#keys + 1] = item.m.key end
    end
    table.sort(keys)
    return keys
  end
  local function Prepare()
    local guild, now = ns.GuildData(), env.GetServerTime()
    local month = ns.Stats.MonthKey(now, ns.GameStats.Date)
    guild.members["ran fred"].stats = { ts = now, src = "self",
      v = { [107] = 5000, [932] = 30, [1095] = 30, [1098] = 2, [ns.Stats.GEAR.ILVL] = 579, [ns.Stats.GEAR.COUNT] = 16 },
      months = { [month] = { ts = now - 10 * 86400, v = { [107] = 1 } } } }
    ns.Fire("STATS")
    ns.UI.SelectTab("members")
    return ns.UI.TabView("members")
  end

  T.it("lists the players of an activity bar, sorted by the score", function()
    local view = Prepare()
    local score, _, detail = ns.GameActivity.ScoreOf("ran fred")
    T.truthy(score and score > 0, "a score")
    T.eq(detail.chars[1], "ran fred") -- how the score was made, for the character page
    local bucket = ns.Activity.Bucket(score)
    view:SetFilter({ scoreBucket = bucket })
    local listed = Listed(view)
    T.truthy(#listed >= 1)
    for _, key in ipairs(listed) do T.eq(ns.Activity.Bucket((ns.GameActivity.ScoreOf(key))), bucket, key) end
    T.eq(view.sort, "score")
    T.eq(view.desc, true)
    T.eq(view.hidden.score, false)
    T.truthy(view.DrillText:GetText():find(ns.L["SCORE_" .. bucket], 1, true), view.DrillText:GetText())
    view:SetFilter({ scoreBucket = bucket == 1 and 4 or 1 })
    T.eq(Listed(view), {})
    T.eq(errors, {})
  end)

  T.it("lists the members of an item level column and of a raid", function()
    local view = Prepare()
    view:SetFilter({ ilvl = 57 })
    T.eq(Listed(view), { "ran fred" })
    view:SetFilter({ ilvl = 58 })
    T.eq(Listed(view), {})
    view:SetFilter({ raidKill = "onyxia" })
    T.eq(Listed(view), { "ran fred" })
    view:SetFilter({ raidKill = "hyjal" })
    T.eq(Listed(view), {})
    view:SetFilter({})
    T.eq(#Listed(view), #ns.Roster.Members())
    T.eq(errors, {})
  end)

  T.it("names every filter in force above the list, and Show all clears them", function()
    local view = Prepare()
    T.eq(view.DrillBar:IsShown(), false)
    local top = view.listTop
    ns.UI.FilterMembers({ ilvl = 57, level = 60, activeDays = 30 })
    T.eq(view.DrillBar:IsShown(), true)
    local text = view.DrillText:GetText()
    T.truthy(text:find(ns.L.ILVL .. " 57", 1, true), text)
    T.truthy(text:find(ns.L.FILTER_LEVEL .. " 60", 1, true), text)
    T.truthy(text:find(ns.L.ACTIVE_IN .. " " .. ns.L.WINDOW_1M, 1, true), text)
    T.truthy(view.listTop < top, "the list moves down under the strip")
    view.DrillClear:GetScript("OnClick")(view.DrillClear)
    T.eq(view.DrillBar:IsShown(), false)
    T.eq(view.filter, {})
    T.eq(view.listTop, top)
    -- the toolbar's own filters show too: class, hidden ranks, online only, the search
    view:SetFilterValue("classFile", "ROGUE")
    T.eq(view.DrillBar:IsShown(), true)
    T.truthy(view.DrillText:GetText():find(ns.L.FILTER_ACTIVE:format(""), 1, true), view.DrillText:GetText())
    view:SetFilterValue("onlineOnly", true)
    T.truthy(view.DrillText:GetText():find(ns.L.ONLINE_ONLY, 1, true), view.DrillText:GetText())
    view.query = "ran"
    view:Refresh()
    T.truthy(view.DrillText:GetText():find('"ran"', 1, true), view.DrillText:GetText())
    view.DrillClear:GetScript("OnClick")(view.DrillClear)
    T.eq(view.DrillBar:IsShown(), false)
    T.eq(view.filter, {})
    T.eq(view.query, "")
    T.eq(errors, {})
  end)
end)

T.describe("Screenshot run and the endgame view", function()
  T.it("photographs the endgame view and leaves the chosen phase alone", function()
    T.eq(ns.UI.SHOTS[#ns.UI.SHOTS][1], "20-overview-endgame")
    for _, setting in ipairs({ false, "level" }) do
      ns.Settings().overviewPhase = setting or nil
      local phases = {}
      env.Screenshot = function() phases[#phases + 1] = ns.UI.OverviewPhase() end
      env.CommunitiesFrame:Show()
      ns.UI.SelectTab("overview")
      env.SlashCmdList.GUILDY("shots")
      RunTimers(1)
      T.eq(#phases, #ns.UI.SHOTS)
      T.eq(phases[3], "level")
      T.eq(phases[#phases], "endgame")
      T.eq(ns.Settings().overviewPhase, setting or nil)
      T.eq(ns.UI.OverviewPhase(), "level") -- the override is gone with the run
    end
    ns.Settings().overviewPhase = nil
    T.eq(errors, {})
  end)
end)

T.describe("Endgame view before the guild is level 60", function()
  T.it("says why the item levels and the raids are empty", function()
    ns.Settings().overviewPhase = "endgame"
    ns.UI.SelectTab("overview")
    local view = ns.UI.TabView("overview")
    view:Refresh()
    local endgame = view.EndgameView
    T.eq(endgame.IlvlEmpty:IsShown(), true)
    T.eq(endgame.IlvlEmpty:GetText(), ns.L.ENDGAME_NO_60) -- the test guild is level 16 to 21
    T.eq(endgame.RaidsEmpty:IsShown(), true)
    for _, block in ipairs(endgame.RaidBlocks) do T.eq(block:IsShown(), false) end
    ns.Settings().overviewPhase = nil
    view:Refresh()
    T.eq(errors, {})
  end)
end)

T.describe("Gear", function()
  T.it("runs the gear probes without errors", function()
    local printed, print = {}, ns.Print
    ns.Print = function(text) printed[#printed + 1] = tostring(text) end
    for _, command in ipairs({ "modeltest", "modeltest 1 2", "modeltest scene 4", "modeltest creature 5444", "craftprobe",
      "gearshow", "gearshow Au Tsch" }) do
      env.SlashCmdList.GUILDY(command)
    end
    RunTimers()
    ns.Print = print
    local all = table.concat(printed, "\n")
    T.truthy(all:find("SetCustomRace", 1, true), "modeltest names SetCustomRace")
    T.truthy(all:find("modeltest: DressUpModel has", 1, true), "lists the model's calls about race, display and files")
    T.truthy(all:find("modeltest: ModelScene actor has", 1, true), "lists the scene actor's calls")
    T.truthy(all:find("modeltest scene:", 1, true), "the scene test reports its steps")
    T.truthy(all:find("modeltest creature:", 1, true), "the creature test reports its steps")
    T.truthy(all:find("craftprobe:", 1, true), "craftprobe prints its count")
    T.truthy(all:find("gearshow", 1, true), "gearshow prints")
    T.eq(errors, {})
  end)

  T.it("takes the own body for the scene test when the target's values are secret", function()
    local printed, print = {}, ns.Print
    ns.Print = function(text) printed[#printed + 1] = tostring(text) end
    local exists, isPlayer = env.UnitExists, env.UnitIsPlayer
    env.UnitExists = function() return SECRET end
    env.UnitIsPlayer = function(unit) if unit == "target" then return SECRET end return true end
    env.SlashCmdList.GUILDY("modeltest scene 4")
    RunTimers()
    env.UnitExists, env.UnitIsPlayer, ns.Print = exists, isPlayer, print
    local all = table.concat(printed, "\n")
    T.truthy(all:find("SetModelByUnit(player, race 4)", 1, true), all)
    T.eq(errors, {})
  end)

  -- item links of the test: id -> { quality, item level, equip location }
  local ITEMS = { [1001] = { 3, 52, "INVTYPE_HEAD" }, [1004] = { 1, 1, "INVTYPE_BODY" }, [1005] = { 2, 48, "INVTYPE_CHEST" },
    [1016] = { 4, 60, "INVTYPE_WEAPON" }, [2001] = { 2, 40, "INVTYPE_HEAD" } }
  local function Link(id, enchant) return ("|cff0070dd|Hitem:%d:%d:0:0:0:0:0:0:60|h[X]|h|r"):format(id, enchant or 0) end
  local function GearStubs(unit, slots)
    local saved = { env.GetInventoryItemLink, env.GetInventoryItemID, env.GetItemInfo, env.UnitRace, env.GetItemInfoInstant }
    env.GetInventoryItemLink = function(u, slot) if u == unit and slots[slot] then return slots[slot] end end
    env.GetInventoryItemID = function(u, slot) if u == unit and slots[slot] then return ns.Gear.ParseLink(slots[slot]) end end
    env.GetItemInfo = function(link)
      local id = type(link) == "number" and link or ns.Gear.ParseLink(link)
      local it = id and ITEMS[id]
      if it then return "Item " .. id, link, it[1], it[2], 1, "Rüstung", "Stoff", 1, it[3], 134, 1, 4, 1, 2 end
    end
    env.GetItemInfoInstant = function(id) local it = ITEMS[id] if it then return id, "Rüstung", "Stoff", it[3] end end
    env.UnitRace = function() return "Gnom", "Gnome", 7 end
    return function()
      env.GetInventoryItemLink, env.GetInventoryItemID, env.GetItemInfo, env.UnitRace, env.GetItemInfoInstant = unpack(saved, 1, 5)
    end
  end
  local OWN = { [1] = Link(1001), [4] = Link(1004), [5] = Link(1005, 1887), [16] = Link(1016) }

  T.it("stores the own gear item by item", function()
    local restore = GearStubs("player", OWN)
    ns.GameStats.UpdateOwn()
    restore()
    local rec = ns.GuildData().gear["ran fred"]
    T.eq(rec.items[5], { id = 1005, e = 1887, s = 0, l = 48, q = 2 })
    T.eq(rec.items[4].id, 1004)
    T.eq(rec.src, "self")
    T.eq(rec.race, 7)
    T.eq(rec.sex, 3)
    T.eq(errors, {})
  end)

  T.it("refreshes unchanged own gear once a day, so it never ages out", function()
    local shared = {}
    local share = ns.Sync.ShareGear
    ns.Sync.ShareGear = function(key) shared[#shared + 1] = key end
    local restore = GearStubs("player", OWN)
    local rec = ns.GuildData().gear["ran fred"]
    -- read an hour ago, unchanged: left alone, not sent again
    rec.ts = ns.Now() - 3600
    ns.GameStats.UpdateOwn()
    T.eq(ns.GuildData().gear["ran fred"].ts, ns.Now() - 3600)
    T.eq(#shared, 0)
    -- read 70 days ago, unchanged (a member who logs in daily): the time moves up and it is sent once
    ns.GuildData().gear["ran fred"].ts = ns.Now() - 70 * 86400
    ns.GameStats.UpdateOwn()
    T.eq(ns.GuildData().gear["ran fred"].ts, ns.Now())
    T.eq(shared, { "ran fred" })
    T.truthy(ns.Gear.Digest(ns.GuildData().gear, ns.Now())["ran fred"], "offered to the guild again")
    ns.GameStats.UpdateOwn() -- the next read the same day sends nothing
    T.eq(#shared, 1)
    restore()
    ns.Sync.ShareGear = share
    T.eq(errors, {})
  end)

  T.it("shares the best item ever seen per slot beside the worn average", function()
    local G = ns.Stats.GEAR
    local serverTime = env.GetServerTime
    local now = ns.Now() + 10
    env.GetServerTime = function() return now end
    local restore = GearStubs("player", OWN)
    ns.GameStats.UpdateOwn()
    restore()
    local me = ns.GuildData().members["ran fred"]
    T.eq(me.stats.v[G.ILVL], 533) -- head 52, chest 48, weapon 60 (no shirt)
    T.eq(me.stats.v[G.BEST], 533)
    -- a resistance head worn now: the worn average drops, the compared level stays
    local resist = { [1] = Link(2001), [4] = OWN[4], [5] = OWN[5], [16] = OWN[16] }
    now = now + 60
    restore = GearStubs("player", resist)
    ns.GameStats.UpdateOwn()
    T.eq(me.stats.v[G.ILVL], 493)
    T.eq(me.stats.v[G.BEST], 533)
    T.eq(ns.Stats.GearLevel(me.stats.v), 533)
    -- months later the best head still counts
    now = now + 90 * 86400
    ns.GameStats.UpdateOwn()
    restore()
    T.eq(me.stats.v[G.BEST], 533)
    env.GetServerTime = serverTime
    T.eq(errors, {})
  end)

  T.it("stores the own gear at once when the reading has bonus IDs the stored record lacks", function()
    local shared = {}
    local share = ns.Sync.ShareGear
    ns.Sync.ShareGear = function(key) shared[#shared + 1] = key end
    -- the chest as the modern engine links it: its random suffix is bonus ID 6655
    local slots = {}
    for slot, link in pairs(OWN) do slots[slot] = link end
    slots[5] = "|cff1eff00|Hitem:1005:1887:::::::60::::1:6655:::::|h[X des Tigers]|h|r"
    local restore = GearStubs("player", slots)
    local before = ns.GuildData().gear["ran fred"]
    before.items[5].b = nil -- written by a Guildy that dropped the bonus IDs, an hour ago
    before.ts = ns.Now() - 3600
    ns.GameStats.UpdateOwn()
    local rec = ns.GuildData().gear["ran fred"]
    T.eq(rec.items[5].b, { 6655 })
    T.truthy(rec.ts > before.ts, "a new time, so the guild takes it")
    T.eq(shared, { "ran fred" })
    ns.GameStats.UpdateOwn() -- the same reading again: kept
    T.eq(#shared, 1)
    restore()
    ns.Sync.ShareGear = share
    T.eq(errors, {})
  end)

  T.it("stores nothing from a secret link", function()
    local before = ns.GuildData().gear["ran fred"]
    local slots = { [1] = Link(1001), [5] = SECRET }
    local restore = GearStubs("player", slots)
    env.GetInventoryItemID = function(u, slot) if u == "player" and slot == 1 then return 1001 end end
    ns.GameStats.UpdateOwn()
    restore()
    T.truthy(ns.GuildData().gear["ran fred"] == before, "own record unchanged")
    T.eq(ns.GuildData().gear["ran fred"].items[5].e, 1887)
    T.eq(errors, {})
  end)

  T.it("stores nothing for pictures", function()
    ns.GuildData().gear["ran fred"] = nil
    ns.Anon.Enable(true)
    local restore = GearStubs("player", OWN)
    ns.GameStats.UpdateOwn()
    ns.Anon.Enable(false)
    T.eq(ns.GuildData().gear["ran fred"], nil)
    ns.GameStats.UpdateOwn()
    restore()
    T.truthy(ns.GuildData().gear["ran fred"], "stored again without pictures")
    T.eq(errors, {})
  end)

  T.it("stores the gear of an inspected member", function()
    local restore = GearStubs("target", { [1] = Link(1001), [16] = Link(1016, 2500) })
    local saved = { env.SetAchievementComparisonUnit, env.ClearAchievementComparisonUnit, env.GetComparisonStatistic,
      env.UnitExists, env.UnitIsPlayer, env.UnitIsUnit, env.UnitIsConnected, env.UnitName, env.UnitGUID, env.NotifyInspect, env.ClearInspectPlayer }
    env.SetAchievementComparisonUnit = function() return true end
    env.ClearAchievementComparisonUnit = function() end
    env.GetComparisonStatistic = function(id) return id == 107 and "1077" or "--" end
    env.UnitExists = function() return true end
    env.UnitIsPlayer = function() return true end
    env.UnitIsUnit = function() return false end
    env.UnitIsConnected = function() return true end
    env.UnitName = function(unit) if unit == "target" then return "Au", "Tsch" end return "Ran", "Fred" end
    env.UnitGUID = function(unit) if unit == "target" then return "Player-1-03" end end
    env.NotifyInspect = function() end
    env.ClearInspectPlayer = function() end
    ns.GuildData().members["au tsch"].stats = nil
    ns.GameStats._ResetForTest()
    Fire("PLAYER_TARGET_CHANGED")
    Fire("INSPECT_ACHIEVEMENT_READY", "Player-1-03")
    RunTimers(1)
    Fire("INSPECT_READY", "Player-1-03")
    RunTimers(1)
    env.SetAchievementComparisonUnit, env.ClearAchievementComparisonUnit, env.GetComparisonStatistic, env.UnitExists,
      env.UnitIsPlayer, env.UnitIsUnit, env.UnitIsConnected, env.UnitName, env.UnitGUID, env.NotifyInspect,
      env.ClearInspectPlayer = unpack(saved, 1, 11)
    restore()
    local rec = ns.GuildData().gear["au tsch"]
    T.eq(rec.src, "seen")
    T.eq(rec.items[16], { id = 1016, e = 2500, s = 0, l = 60, q = 4 })
    T.eq(rec.race, 7)
    T.eq(errors, {})
  end)

  -- Forever's secret GUIDs throw when addon code compares them ("attempt to compare a secret string
  -- value", Game/Stats.lua in 1.8.1): every GUID here is a fresh secret whose comparison fails
  T.it("never compares a secret GUID while reading a member", function()
    local restore = GearStubs("target", { [1] = Link(1001), [16] = Link(1016, 2500) })
    local saved = { env.SetAchievementComparisonUnit, env.ClearAchievementComparisonUnit, env.GetComparisonStatistic,
      env.UnitExists, env.UnitIsPlayer, env.UnitIsUnit, env.UnitIsConnected, env.UnitName, env.UnitGUID, env.NotifyInspect,
      env.ClearInspectPlayer, env.issecretvalue }
    local secrets = {}
    local mt = { __eq = function() error("attempt to compare a secret string value") end,
      __lt = function() error("attempt to compare a secret string value") end }
    local function Secret() local s = setmetatable({}, mt); secrets[s] = true; return s end
    local isSecret = env.issecretvalue
    env.issecretvalue = function(v) return secrets[v] == true or isSecret(v) end
    env.SetAchievementComparisonUnit = function() return true end
    env.ClearAchievementComparisonUnit = function() end
    env.GetComparisonStatistic = function(id) return id == 107 and "1077" or "--" end
    env.UnitExists = function() return true end
    env.UnitIsPlayer = function() return true end
    env.UnitIsUnit = function() return false end
    env.UnitIsConnected = function() return true end
    env.UnitName = function(unit) if unit == "target" then return "Au", "Tsch" end return "Ran", "Fred" end
    env.UnitGUID = function() return Secret() end
    env.NotifyInspect = function() end
    env.ClearInspectPlayer = function() end
    ns.GuildData().members["au tsch"].stats = nil
    ns.GameStats._ResetForTest()
    Fire("PLAYER_TARGET_CHANGED")
    Fire("INSPECT_ACHIEVEMENT_READY", Secret())
    RunTimers(1)
    Fire("INSPECT_READY", Secret())
    RunTimers(1)
    ns.GameStats.FindUnitByGuid(Secret())
    env.SetAchievementComparisonUnit, env.ClearAchievementComparisonUnit, env.GetComparisonStatistic, env.UnitExists,
      env.UnitIsPlayer, env.UnitIsUnit, env.UnitIsConnected, env.UnitName, env.UnitGUID, env.NotifyInspect,
      env.ClearInspectPlayer, env.issecretvalue = unpack(saved, 1, 12)
    restore()
    T.eq(errors, {})
  end)

  -- InviteUnit is protected on Forever (ADDON_ACTION_FORBIDDEN): Guildy puts the command in the chat box
  T.it("invites to the group through the chat box, never by the protected call", function()
    local saved = { env.ChatFrame_OpenChat, env.InviteUnit, env.C_PartyInfo }
    local opened, called = {}, false
    env.ChatFrame_OpenChat = function(text) opened[#opened + 1] = text end
    env.InviteUnit = function() called = true end
    env.C_PartyInfo = { InviteUnit = function() called = true end }
    ns.Roster.GroupInvite({ name = "Au Tsch", fullName = "Au Tsch-Forever" })
    ns.Roster.GroupInvite({ name = "Leer" })
    env.ChatFrame_OpenChat, env.InviteUnit, env.C_PartyInfo = unpack(saved, 1, 3)
    T.eq(opened, { "/invite Au Tsch-Forever" })
    T.eq(called, false)
    T.eq(errors, {})
  end)

  T.it("learns the item a recipe makes", function()
    local restore = GearStubs("player", {})
    local saved = { env.GetTradeSkillLine, env.GetNumTradeSkills, env.GetTradeSkillInfo, env.GetTradeSkillRecipeLink, env.GetTradeSkillItemLink }
    env.GetTradeSkillLine = function() return "Alchemie", 120, 150 end
    env.GetNumTradeSkills = function() return 2 end
    env.GetTradeSkillInfo = function() return "Rezept", "optimal" end
    env.GetTradeSkillRecipeLink = function(i) return "|Henchant:" .. (77000 + i) .. "|h[R]|h" end
    env.GetTradeSkillItemLink = function(i) return i == 1 and Link(1005) or Link(4444) end
    ns.TradeSkill.ScanOpen()
    env.GetTradeSkillLine, env.GetNumTradeSkills, env.GetTradeSkillInfo, env.GetTradeSkillRecipeLink, env.GetTradeSkillItemLink = unpack(saved, 1, 5)
    restore()
    T.eq(env.GuildyDB.craftItems[77001], 1005)
    T.eq(env.GuildyDB.craftItems[77002], nil) -- item 4444 has no equip location
    T.eq(errors, {})
  end)

  T.it("prunes gear of members who left", function()
    ns.GuildData().gear["gone member"] = { ts = 1, src = "seen", items = {} }
    Fire("GUILD_ROSTER_UPDATE")
    RunTimers()
    T.eq(ns.GuildData().gear["gone member"], nil)
    T.truthy(ns.GuildData().gear["au tsch"], "members of the roster keep theirs")
    T.eq(errors, {})
  end)

  T.it("makes the enchant text from the tooltip", function()
    local restore = GearStubs("player", OWN) -- the item is loaded: its tooltip is read
    env.C_TooltipInfo = { GetHyperlink = function(link)
      if link:find("^item:1005:1887") then return { lines = { { leftText = "Item" }, { leftText = "|cff00ff00+4 Werte|r" }, { leftText = "Stoff" } } } end
      return { lines = { { leftText = "Item" }, { leftText = "Stoff" } } }
    end }
    T.eq(ns.GameGear.EnchantText(1005, 1887), "+4 Werte")
    T.eq(env.GuildyDB.enchantText.names[1887], "+4 Werte")
    env.C_TooltipInfo = nil
    T.eq(ns.GameGear.EnchantText(1005, 1887), "+4 Werte") -- from the cache
    T.eq(ns.GameGear.EnchantText(1005, 9999), nil)
    env.SlashCmdList.GUILDY("gearshow Au Tsch")
    restore()
    T.eq(errors, {})
  end)

  T.it("keeps for good only gear the game confirmed, at the level the game gives", function()
    local P, guild, G = ns.Protocol, ns.GuildData(), ns.Stats.GEAR
    local now = ns.Now()
    local function Receive(data, sender, id)
      for _, part in ipairs(P.Chunk(id, P.Encode("GEAR", data))) do Fire("CHAT_MSG_ADDON", "GUILDY", part, "GUILD", sender) end
    end
    local restore = GearStubs("player", OWN)
    ns.GameGear.ItemInfo(1001)
    ns.GameGear.ItemInfo(2001) -- loaded, as the warm-up does with the gear the guild shares
    local member = ns.Store.Member(guild, "Makira Farron")
    member.stats = { ts = now, src = "self", v = { [G.ILVL] = 999, [G.COUNT] = 1 }, months = {} }
    guild.gearBest = guild.gearBest or {}
    guild.gearBest["makira farron"] = nil
    -- Makira sends her own head, claiming level 999: it counts as worn now, at the game's 52, not for good
    Receive({ m = "Makira Farron", g = { ts = now + 1, src = "self", i = { "1:1001:0:0:999:4" } } }, "Makira-Farron", "b1")
    T.eq(guild.gearBest["makira farron"], nil)
    T.eq(member.stats.v[G.BEST], 520)
    T.eq(ns.Stats.GearLevel(member.stats.v), 520) -- not the 99.9 her record claims
    -- her next head replaces it
    Receive({ m = "Makira Farron", g = { ts = now + 2, src = "self", i = { "1:2001:0:0:40:2" } } }, "Makira-Farron", "b2")
    T.eq(member.stats.v[G.BEST], 400)
    -- someone else's inspect of the better head is kept for good
    Receive({ m = "Makira Farron", g = { ts = now + 3, src = "seen", i = { "1:1001:0:0:52:3" } } }, "Au-Tsch", "b3")
    T.truthy(guild.gearBest["makira farron"], "kept")
    Receive({ m = "Makira Farron", g = { ts = now + 4, src = "self", i = { "1:2001:0:0:40:2" } } }, "Makira-Farron", "b4")
    T.eq(member.stats.v[G.BEST], 520)
    -- an inspect she sends about herself counts as her own word
    guild.gearBest["makira farron"] = nil
    Receive({ m = "Makira Farron", g = { ts = now + 5, src = "seen", i = { "1:1001:0:0:52:3" } } }, "Makira-Farron", "b5")
    T.eq(guild.gearBest["makira farron"], nil)
    -- statistics claiming an item level without any gear to show for it count nowhere
    guild.gear["makira farron"], guild.gearBest["makira farron"] = nil, nil
    ns.GameGear.RefreshBest("makira farron")
    T.eq(member.stats.v[G.BEST], 0)
    T.eq(ns.Stats.GearLevel(member.stats.v), nil)
    guild.gear["makira farron"], member.stats = nil, nil -- the next test begins without them
    restore()
    T.eq(errors, {})
  end)

  T.it("shares gear with the guild", function()
    local P, guild, now = ns.Protocol, ns.GuildData(), ns.Now()
    local function Receive(kind, data, sender, id)
      for _, part in ipairs(P.Chunk(id, P.Encode(kind, data))) do Fire("CHAT_MSG_ADDON", "GUILDY", part, "GUILD", sender) end
    end
    Receive("GEAR", { m = "Makira Farron", g = { ts = now, src = "self", r = 4, x = 3, i = { "5:12345:1887:0:52:3" } } }, "Makira-Farron", "g1")
    T.eq(guild.gear["makira farron"].items[5].e, 1887)
    T.eq(guild.gear["makira farron"].src, "self")
    T.eq(guild.gear["makira farron"].race, 4)
    -- "self" from someone else is a relay
    Receive("GEAR", { m = "Makira Farron", g = { ts = now + 1, src = "self", i = { "5:12345:0:0:52:3" } } }, "Au-Tsch", "g2")
    T.eq(guild.gear["makira farron"].src, "relay")
    -- nobody outside the guild
    Receive("GEAR", { m = "Not In Guild", g = { ts = now, src = "seen", i = { "1:1:0:0:1:1" } } }, "Au-Tsch", "g3")
    T.eq(guild.gear["not in guild"], nil)
    -- a relayed copy of the own gear of the same time never replaces it
    local own = guild.gear["ran fred"]
    Receive("GEAR", { m = "Ran Fred", g = { ts = own.ts, src = "seen", i = { "1:1:0:0:1:1" } } }, "Au-Tsch", "g4")
    T.truthy(guild.gear["ran fred"] == own, "own record kept")
    -- what Guildy sends
    local sent = {}
    local encode = P.Encode
    P.Encode = function(kind, data, version)
      sent[kind] = data
      return encode(kind, data, version)
    end
    guild.gear["old member"] = { ts = now - 61 * 86400, src = "seen", items = {} }
    ns.Sync.SendSummary()
    T.eq(sent.SUM.g["makira farron"], now + 1)
    T.eq(sent.SUM.g["old member"], nil)
    guild.gear["old member"] = nil
    ns.Sync.ShareGear("ran fred")
    T.eq(sent.GEAR.m, "Ran Fred")
    T.truthy(#sent.GEAR.g.i > 0, "slot strings sent")
    sent.GEAR = nil
    ns.Settings().share = false
    ns.Sync.ShareGear("ran fred")
    T.eq(sent.GEAR, nil)
    ns.Settings().share = true
    -- a summary that knows older gear of Au: offered after a while (what was seen on the channel is not)
    guild.gear["au tsch"] = { ts = now + 5, src = "seen", items = { [1] = { id = 1, e = 0, s = 0, l = 1, q = 1 } } }
    Receive("SUM", { d = {}, g = { ["au tsch"] = now - 100, ["makira farron"] = now - 100 } }, "Makira-Farron", "g5")
    RunTimers()
    T.eq(sent.GEAR and sent.GEAR.m, "Au Tsch")
    P.Encode = encode
    T.eq(errors, {})
  end)

  T.it("relays others' gear and talents with bonus IDs, unique IDs, stored stats and spec unchanged", function()
    local P, guild, now = ns.Protocol, ns.GuildData(), ns.Now()
    local function Receive(kind, data, sender, id)
      for _, part in ipairs(P.Chunk(id, P.Encode(kind, data))) do Fire("CHAT_MSG_ADDON", "GUILDY", part, "GUILD", sender) end
    end
    local sent = {}
    local encode = P.Encode
    P.Encode = function(kind, data, version)
      sent[kind] = data
      return encode(kind, data, version)
    end
    -- A (Makira) sends her own gear and talents to B (this client)
    local items = { [5] = { id = 7484, e = 0, s = 0, l = 39, q = 2, b = { 6655, 1700 } },
      [6] = { id = 7485, e = 0, s = -17, u = 2752512, l = 39, q = 2 },
      [7] = { id = 7486, e = 0, s = 0, l = 39, q = 2, st = { ITEM_MOD_AGILITY_SHORT = 13 } } }
    local gearA = { ts = now + 50, src = "self", race = 4, sex = 3, items = items }
    local talA = { ts = now + 50, src = "self", trees = { 7, 31, 0 }, spec = 281 }
    Receive("GEAR", { m = "Makira Farron", g = ns.Gear.Wire(gearA), k = ns.Talents.Wire(talA) }, "Makira-Farron", "r1")
    T.eq(guild.gear["makira farron"].items, items)
    T.eq(guild.talents["makira farron"].spec, 281)
    -- B relays it to C (share off: only the own records wait for it)
    ns.Settings().share = false
    sent.GEAR = nil
    ns.Sync.ShareGear("makira farron")
    ns.Settings().share = true
    T.eq(sent.GEAR and sent.GEAR.m, "Makira Farron")
    -- C reads what B sent: the same items, the same item strings, the same spec
    local atC = ns.Gear.Validate(sent.GEAR.g, now + 50)
    T.eq(atC.items, items)
    for slot, item in pairs(items) do T.eq(ns.Gear.ItemString(atC.items[slot]), ns.Gear.ItemString(item)) end
    T.eq(ns.Talents.Validate(sent.GEAR.k, now + 50).spec, 281)
    -- records from bnet-sync and inspects are offered on a summary that names older ones
    guild.gear["au tsch"] = { ts = now + 60, src = "api", items = items }
    sent.GEAR = nil
    Receive("SUM", { d = {}, g = { ["au tsch"] = now - 100 } }, "Makira-Farron", "r2")
    RunTimers()
    T.eq(sent.GEAR and sent.GEAR.m, "Au Tsch")
    T.eq(ns.Gear.Validate(sent.GEAR.g, now + 60).items, items)
    -- an older "api" or "seen" record never replaces a newer own one of Makira
    Receive("GEAR", { m = "Makira Farron", g = { ts = now + 49, src = "api", i = { "1:1:0:0:1:1" } } }, "Au-Tsch", "r3")
    T.eq(guild.gear["makira farron"].items, items)
    -- an old record without bonus IDs gives way to a relayed one of the same time that has them
    local plain = { [5] = { id = 7484, e = 0, s = 0, l = 39, q = 2 } }
    guild.gear["au tsch"] = { ts = now + 70, src = "self", items = plain }
    Receive("GEAR", { m = "Au Tsch", g = { ts = now + 70, src = "self", i = { "5:7484:0:0:39:2" }, b = { "5:6655" } } },
      "Makira-Farron", "r4")
    T.eq(guild.gear["au tsch"].items[5].b, { 6655 })
    T.eq(guild.gear["au tsch"].src, "relay")
    P.Encode = encode
    T.eq(errors, {})
  end)

  T.it("answers a slice of a big guild's summary only for the members in that slice", function()
    local P, guild, now = ns.Protocol, ns.GuildData(), ns.Now()
    local function Receive(kind, data, sender, id)
      for _, part in ipairs(P.Chunk(id, P.Encode(kind, data))) do Fire("CHAT_MSG_ADDON", "GUILDY", part, "GUILD", sender) end
    end
    local gears = {}
    local encode = P.Encode
    P.Encode = function(kind, data, version)
      if kind == "GEAR" then gears[#gears + 1] = data.m end
      return encode(kind, data, version)
    end
    local items = { [5] = { id = 7484, e = 0, s = 0, l = 39, q = 2 } }
    guild.gear["au tsch"] = { ts = now + 300, src = "seen", items = items }
    guild.gear["makira farron"] = { ts = now + 300, src = "seen", items = items }
    -- slices in which the two fall apart
    local n = 2
    while P.SliceOf("au tsch", n) == P.SliceOf("makira farron", n) do n = n * 2 end
    -- Au names neither in Makira's slice: only that slice was asked about, so only Makira is offered
    Receive("SUM", { d = {}, g = {}, r = { P.SliceOf("makira farron", n), n } }, "Au-Tsch", "sl1")
    RunTimers()
    T.eq(gears, { "Makira Farron" })
    -- a summary without slice is the whole guild: Au is offered as well
    gears = {}
    guild.gear["au tsch"].ts = now + 301
    guild.gear["makira farron"].ts = now + 301
    Receive("SUM", { d = {}, g = {} }, "Au-Tsch", "sl2")
    RunTimers()
    table.sort(gears)
    -- the own gear too: it went out earlier in this run, but Au names none, so Au never got it
    T.eq(gears, { "Au Tsch", "Makira Farron", "Ran Fred" })
    P.Encode = encode
    T.eq(errors, {})
  end)
end)

T.describe("Character page", function()
  local L = ns.L
  local NAMES = { [2001] = "Visier des Zorns", [2005] = "Plattenrüstung", [2017] = "Buch der Weisheit" }
  local LOCS = { [2001] = "INVTYPE_HEAD", [2005] = "INVTYPE_CHEST", [2017] = "INVTYPE_HOLDABLE" }
  local function Stubs(loaded)
    local saved = { env.GetItemInfo, env.GetItemInfoInstant, env.C_Item }
    env.C_Item = nil
    env.GetItemInfo = function(link)
      if not loaded() then return nil end
      local id = type(link) == "number" and link or ns.Gear.ParseLink(link)
      if NAMES[id] then return NAMES[id], link, 2, 40, 30, "Rüstung", "Platte", 1, LOCS[id], 134, 1, 4, 4, 2 end
    end
    env.GetItemInfoInstant = function(id) if LOCS[id] then return id, "Rüstung", "Platte", LOCS[id] end end
    return function() env.GetItemInfo, env.GetItemInfoInstant, env.C_Item = unpack(saved, 1, 3) end
  end
  local function Row(page, slot)
    for _, row in ipairs(page.Gear.Rows) do if row.slot == slot then return row end end
  end
  local function Item(id, l, q, e) return { id = id, e = e or 0, s = 0, l = l, q = q or 2 } end

  T.it("shows the gear on the character page", function()
    local restore = Stubs(function() return true end)
    env.CommunitiesFrame:Show()
    ns.GuildData().gear["au tsch"] = { ts = ns.Now() - 3 * 86400, src = "seen", race = 7, sex = 3,
      items = { [1] = Item(2001, 42, 3), [5] = Item(2005, 40), [17] = Item(2017, 35) } }
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    local page = ns.UI.MemberPage()
    T.eq(#page.Gear.Rows, 17)
    T.eq(Row(page, 5).Enchant:GetText(), L.NO_ENCHANT)
    T.truthy(Row(page, 17).Enchant:GetText() ~= L.NO_ENCHANT, "a held book needs no enchantment")
    T.truthy(Row(page, 1).Enchant:GetText() ~= L.NO_ENCHANT, "the head is never flagged")
    T.eq(Row(page, 1).Name:GetText():find("Visier des Zorns", 1, true) ~= nil, true)
    T.eq(Row(page, 5).Level:GetText(), "40")
    T.truthy(page.Gear.Note:GetText():find("39", 1, true), "header names the average")
    T.truthy(page.Gear.Note:GetText():find(L.GEAR_UNENCHANTED:format(1), 1, true), "header counts the chest")
    T.truthy(page.Gear.Foot:GetText():find("3", 1, true), "how old the reading is")
    restore()
    T.eq(errors, {})
  end)

  T.it("shows an unknown gear list as one finished message, not bare slot names", function()
    ns.GuildData().gear["makira farron"] = nil
    ns.UI.ShowMember(ns.Roster.Find("Makira Farron"))
    local page = ns.UI.MemberPage()
    local gear = page.Gear
    for _, row in ipairs(gear.Rows) do T.eq(row:IsShown(), false) end
    T.eq(gear.Empty:IsShown(), true)
    T.eq(gear.Empty:GetText(), L.GEAR_EMPTY)
    T.eq(gear.EmptyHint:IsShown(), true)
    T.eq(gear.EmptyHint:GetText(), L.GEAR_EMPTY_HINT)
    T.eq(gear.Head:IsShown(), false)
    T.truthy(not gear.Note:IsShown() or gear.Note:GetText() == "", "no summary without gear")
    T.eq(gear.Foot:IsShown(), false)
    T.truthy(not L.GEAR_EMPTY_HINT:lower():find("bnet", 1, true) and not L.GEAR_EMPTY_HINT:find("Arsenal", 1, true),
      "the hint names no script")
    -- a member with a record keeps the slot rows, the empty slots too
    ns.GuildData().gear["makira farron"] = { ts = ns.Now(), src = "seen", items = { [1] = Item(2001, 42, 3) } }
    ns.UI.ShowMember(ns.Roster.Find("Makira Farron"))
    T.eq(gear.Empty:IsShown(), false)
    T.eq(gear.EmptyHint:IsShown(), false)
    T.eq(gear.Head:IsShown(), true)
    T.eq(gear.Foot:IsShown(), true)
    for _, row in ipairs(gear.Rows) do T.eq(row:IsShown(), true) end
    T.eq(Row(page, 5).Level:GetText(), "–")
    ns.GuildData().gear["makira farron"] = nil
    T.eq(errors, {})
  end)

  T.it("draws before item info is loaded", function()
    local loaded = false
    local restore = Stubs(function() return loaded end)
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    local page = ns.UI.MemberPage()
    T.eq(Row(page, 5).Name:GetText():find("…", 1, true) ~= nil, true)
    T.eq(Row(page, 5).Level:GetText(), "40") -- from the stored level
    loaded = true
    Fire("GET_ITEM_INFO_RECEIVED", 2005, true)
    RunTimers()
    T.eq(Row(page, 5).Name:GetText():find("Plattenrüstung", 1, true) ~= nil, true)
    restore()
    T.eq(errors, {})
  end)

  T.it("has no dungeon collection any more", function()
    T.eq(rawget(ns.UI.MemberPage(), "Dungeons"), nil)
  end)

  T.it("fits the smallest window", function()
    local page = ns.UI.MemberPage()
    page:SetSize(1130 - 22, 560 - 42) -- the content area of the smallest window (UI/Main.lua)
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    local shown = 0
    for _, row in ipairs(page.Gear.Rows) do
      if row:IsShown() then shown = shown + 1 end
      T.truthy(row:GetHeight() >= 18, "row height " .. row:GetHeight())
    end
    T.eq(shown, 17)
    T.truthy(ns.Gear.HEAD + 17 * page.Gear.Rows[1]:GetHeight() <= page.Gear:GetHeight(), "all rows inside the box")
    page:SetSize(100, 100)
    T.eq(errors, {})
  end)

  T.it("keeps the gear heading in one line in the smallest window, in German and Russian", function()
    local function Chars(text)
      local n = 0
      for _ in tostring(text):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gmatch("[^\128-\191]") do n = n + 1 end
      return n
    end
    for _, language in ipairs({ "deDE", "ruRU" }) do
      local w = dofile(T.testsDir .. "/wow.lua")(T, { setup = function(e)
        e.GuildyDB = { settings = { language = language } }
      end })
      w.Fire("ADDON_LOADED", "Guildy")
      w.Fire("PLAYER_LOGIN")
      w.Fire("GUILD_ROSTER_UPDATE")
      w.RunTimers()
      w.env.CommunitiesFrame:Show()
      local L = w.ns.L
      w.ns.UI.ShowMember(w.ns.Roster.Find("Au Tsch"))
      local page = w.ns.UI.MemberPage()
      local gear = page.Gear
      -- widths as the game's fonts write them: title 7.5 px, the small grey font 5.5 px a character
      local function Measure(text, per)
        rawset(text, "GetUnboundedStringWidth", function(self) return Chars(self:GetText()) * per end)
        rawset(text, "SetPoint", function(self, ...) self.at = { ... } end)
      end
      Measure(gear.Title, 7.5)
      Measure(gear.Note, 5.5)
      Measure(gear.Head, 5.5)
      page:SetSize(1130 - 22, 560 - 42)
      page:Render()
      -- the longest summary there is: average, ready mark and missing enchantments
      local summary = L.GEAR_AVG:format("38" .. L.DECIMAL_MARK .. "6") .. L.SEP .. L.GEAR_READY:format(40) .. L.SEP ..
        L.GEAR_UNENCHANTED:format(6)
      T.truthy(gear.Note:GetWidth() >= Chars(summary) * 5.5,
        language .. ": summary " .. Chars(summary) * 5.5 .. " in " .. gear.Note:GetWidth())
      local function Y(text) local at = text.at return at[#at] end
      T.truthy(Y(gear.Head) > -16, language .. ": the column label on the title line, " .. Y(gear.Head))
      T.truthy(Y(gear.Note) > -16, language .. ": the summary on the title line, " .. Y(gear.Note))
      T.eq(w.errors, {})
    end
  end)

  -- the gear rows of Au Tsch in a fresh world in language, the small font measured at 5.5 px a
  -- character; slot 1 a very long name with a very long enchantment, 5 a short one without, 17 a book
  local function GearWorld(language, pageW)
    local function Chars(text)
      local n = 0
      for _ in tostring(text):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gmatch("[^\128-\191]") do n = n + 1 end
      return n
    end
    local w = dofile(T.testsDir .. "/wow.lua")(T, { setup = function(e)
      e.GuildyDB = { settings = { language = language } }
    end })
    w.Fire("ADDON_LOADED", "Guildy")
    w.Fire("PLAYER_LOGIN")
    w.Fire("GUILD_ROSTER_UPDATE")
    w.RunTimers()
    w.env.CommunitiesFrame:Show()
    local names = { [2001] = "Schulterpolster des unerbittlichen Gladiators der Sturmwacht",
      [2005] = "Hemd", [2017] = "Buch der Weisheit" }
    w.env.C_Item = nil
    w.env.GetItemInfo = function(link)
      local id = type(link) == "number" and link or w.ns.Gear.ParseLink(link)
      if names[id] then return names[id], link, 2, 40, 30, "Rüstung", "Platte", 1, "INVTYPE_HEAD", 134, 1, 4, 4, 2 end
    end
    w.env.GetItemInfoInstant = function(id) if names[id] then return id, "Rüstung", "Platte", "INVTYPE_HEAD" end end
    w.ns.GameGear.EnchantText = function() return "Verzauberung: +15 Beweglichkeit und +10 Ausdauer der Bestie" end
    local guild = w.ns.GuildData()
    guild.gear = guild.gear or {}
    guild.gear["au tsch"] = { ts = w.ns.Now(), src = "seen", items = {
      [1] = { id = 2001, e = 1887, s = 0, l = 66, q = 4 }, [5] = { id = 2005, e = 0, s = 0, l = 40, q = 2 },
      [17] = { id = 2017, e = 0, s = 0, l = 35, q = 2 } } }
    w.ns.UI.ShowMember(w.ns.Roster.Find("Au Tsch"))
    local page = w.ns.UI.MemberPage()
    local gear = page.Gear
    local function Measure(text)
      rawset(text, "GetUnboundedStringWidth", function(self) return Chars(self:GetText()) * 5.5 end)
    end
    for _, row in ipairs(gear.Rows) do
      Measure(row.Name)
      Measure(row.Enchant)
      rawset(row.Enchant, "SetPoint", function(self, ...) self.at = { ... } end)
    end
    if rawget(gear, "EnchantRuler") then Measure(gear.EnchantRuler) end
    page:SetSize(pageW, 560 - 42)
    page:Render()
    local rows = {}
    for _, row in ipairs(gear.Rows) do rows[row.slot] = row end
    return w, rows, Chars
  end
  -- the left x of a row's enchantment (anchored at the row's left edge)
  local function EnchantX(row)
    local at = rawget(row.Enchant, "at")
    T.truthy(at and at[1] == "LEFT" and at[3] == "LEFT", "the enchantment anchored at the row's left edge")
    return at[4]
  end
  local NAME_X, LEVEL_W = 96 + 16 + 6, 28 + 8 -- where the name starts; the level number and its gap

  T.it("puts every enchantment in one column, names cut before it and the bar after it", function()
    for _, pageW in ipairs({ 1130 - 22, 1500, 2400 }) do
      local w, rows = GearWorld("deDE", pageW)
      local x = EnchantX(rows[1])
      for slot, row in pairs(rows) do
        T.eq(EnchantX(row), x, pageW .. ": slot " .. slot .. " starts its enchantment where the others do")
        local barLeft = row:GetWidth() - LEVEL_W - row.Track:GetWidth()
        if row.Enchant:IsShown() then
          T.truthy(NAME_X + row.Name:GetWidth() + 6 <= x, pageW .. ": slot " .. slot .. " name ends before the column")
        else
          T.truthy(NAME_X + row.Name:GetWidth() + 6 <= barLeft, pageW .. ": slot " .. slot .. " name ends before the bar")
        end
        T.truthy(x + row.Enchant:GetWidth() + 6 <= barLeft, pageW .. ": slot " .. slot .. " enchantment ends before the bar")
      end
      T.truthy(rows[1].Name:GetWidth() >= 140, pageW .. ": the name keeps its minimum")
      T.eq(rows[1].Enchant:IsShown(), true)
      T.eq(w.errors, {})
    end
  end)

  T.it("leaves the column blank for empty slots and slots that need no enchantment", function()
    local w, rows = GearWorld("deDE", 1500)
    local L = w.ns.L
    T.eq(rows[5].Enchant:GetText(), L.NO_ENCHANT)
    T.eq(rows[5].Enchant:IsShown(), true)
    for _, slot in ipairs({ 17, 2, 16 }) do
      T.truthy(not rows[slot].Enchant:IsShown() or (rows[slot].Enchant:GetText() or "") == "", "slot " .. slot .. " blank")
    end
    T.eq(w.errors, {})
  end)

  T.it("gives a row without enchantment text the empty column for its name, in the smallest window", function()
    local w, rows = GearWorld("deDE", 1130 - 22)
    local x = EnchantX(rows[1])
    local barLeft = rows[17]:GetWidth() - LEVEL_W - rows[17].Track:GetWidth()
    T.eq(rows[17].Enchant:IsShown(), false)
    T.eq(NAME_X + rows[17].Name:GetWidth() + 8, barLeft, "the book's name reaches up to the bar")
    T.eq(NAME_X + rows[1].Name:GetWidth() + 8, x, "the head with enchantment keeps the name column")
    T.eq(NAME_X + rows[5].Name:GetWidth() + 8, x, "the shirt with the missing mark keeps it too")
    T.eq(w.errors, {})
  end)

  T.it("fits the enchantment column in the smallest window with the longest texts, in German and Russian", function()
    for _, language in ipairs({ "deDE", "ruRU" }) do
      local w, rows, Chars = GearWorld(language, 1130 - 22)
      local L = w.ns.L
      local x = EnchantX(rows[1])
      for slot, row in pairs(rows) do
        local barLeft = row:GetWidth() - LEVEL_W - row.Track:GetWidth()
        T.truthy(NAME_X + row.Name:GetWidth() + 6 <= (row.Enchant:IsShown() and x or barLeft),
          language .. ": slot " .. slot .. " name before the column or, without enchantment, the bar")
        T.truthy(x + row.Enchant:GetWidth() + 6 <= barLeft, language .. ": slot " .. slot .. " enchantment before the bar")
        T.truthy(row.Track:GetWidth() >= 60, language .. ": the bar keeps its room")
        T.eq(row.Level:GetWidth(), 28)
      end
      T.truthy(rows[5].Enchant:GetWidth() >= Chars(L.NO_ENCHANT) * 5.5,
        language .. ": the missing mark whole, " .. Chars(L.NO_ENCHANT) * 5.5 .. " in " .. rows[5].Enchant:GetWidth())
      T.truthy(rows[1].Enchant:GetWidth() < Chars(rows[1].Enchant:GetText()) * 5.5, language .. ": the long enchantment cut")
      T.truthy(rows[1].Name:GetWidth() < Chars(rows[1].Name:GetText()) * 5.5, language .. ": the long name cut")
      T.eq(w.errors, {})
    end
  end)
end)

T.describe("Activity score on the character page", function()
  local L = ns.L
  -- the texts handed to widgets while the mouse enters the score tile (the score panel's)
  local function Tooltip(page)
    world.calls.texts = {}
    page.Tiles.score:GetScript("OnEnter")(page.Tiles.score)
    local texts = world.calls.texts
    world.calls.texts = nil
    return table.concat(texts, "\n")
  end
  local DAY0 = 20400
  local function Detail(fields)
    local detail = { rates = { kills = 120, honorKills = 4, quests = 14, raidBosses = 1, dungeonBosses = 3,
      dungeons = 1.5, battlegrounds = 2 }, presence = 2.5, chars = { "ran fred" }, fromDay = DAY0, toDay = DAY0 + 8 }
    for k, v in pairs(fields or {}) do detail[k] = v end
    return detail
  end
  -- the character page of Ran Fred with a score of score, parts and detail, the panel shown
  local function WithScore(score, parts, detail, fn)
    local old = ns.GameActivity.ScoreOf
    ns.GameActivity.ScoreOf = function() return score, parts, detail end
    local ok, err = pcall(function()
      ns.UI.ShowMember(ns.Roster.Find("Ran Fred"))
      local page = ns.UI.MemberPage()
      local text = Tooltip(page)
      fn(page.ScorePanel, page, text)
    end)
    ns.GameActivity.ScoreOf = old
    if not ok then error(err, 0) end
  end

  T.it("shows the score panel when the mouse enters the tile and hides it on leave", function()
    WithScore(60, { presence = 15, playing = 45 }, Detail(), function(panel, page)
      T.truthy(panel and panel:IsShown(), "shown on enter")
      page.Tiles.score:GetScript("OnLeave")(page.Tiles.score)
      T.truthy(not panel:IsShown(), "hidden on leave")
      page.Tiles.score:GetScript("OnEnter")(page.Tiles.score)
      page:Hide()
      T.truthy(not panel:IsShown(), "hidden with the page")
    end)
    T.eq(errors, {})
  end)

  T.it("writes weekly values as the tiles do: thousands marked, no 0,0, \"pro Woche\" once", function()
    local big = env.BreakUpLargeNumbers
    env.BreakUpLargeNumbers = function(n) return (tostring(n):reverse():gsub("(%d%d%d)", "%1."):reverse():gsub("^%.", "")) end
    local rates = { kills = 5474, honorKills = 4.6, quests = 436, raidBosses = 0, dungeonBosses = 7.3, dungeons = 19,
      battlegrounds = 0.04 }
    WithScore(84, { presence = 0, playing = 59 }, Detail({ rates = rates, presence = 3 }), function(_, _, text)
      local mark = L.DECIMAL_MARK
      T.truthy(text:find("5.474", 1, true), "thousands marked: " .. text)
      T.truthy(text:find("7" .. mark .. "3", 1, true), "a decimal below 10 stays")
      T.truthy(text:find("4" .. mark .. "6", 1, true), "honor kills keep their decimal")
      T.truthy(not text:find("0" .. mark .. "0", 1, true), "no 0,0")
      T.truthy(text:find("\n3\n", 1, true) or text:find("3 ", 1, true), "whole days without a decimal")
    end)
    env.BreakUpLargeNumbers = big
    local week = L.SCORE_PER_WEEK
    for _, key in ipairs({ "SCORE_ROW_DAYS", "SCORE_PRESENCE_EXPLAIN", "SCORE_PLAYING_EXPLAIN" }) do
      T.truthy(not L[key]:find(week, 1, true), key .. " repeats " .. week)
    end
    T.eq(errors, {})
  end)

  T.it("fills the two bars of the score panel to points over max", function()
    WithScore(50, { presence = 15, playing = 35 }, Detail(), function(panel)
      for name, share in pairs({ presence = 0.5, playing = 0.5 }) do
        local block = panel.Blocks[name]
        T.truthy(block:IsShown(), name .. " shown")
        local fill = block.Fill:GetWidth() / block.Track:GetWidth()
        T.truthy(math.abs(fill - share) < 0.01, name .. " fill " .. fill)
      end
      T.eq(panel.Blocks.group, nil)
    end)
    T.eq(errors, {})
  end)

  T.it("lists every source under playing, each with its share of the units", function()
    local rates = { kills = 1000, honorKills = 0, quests = 40, raidBosses = 0, dungeonBosses = 0, dungeons = 0,
      battlegrounds = 0 }
    WithScore(70, { presence = 30, playing = 40 }, Detail({ rates = rates }), function(panel, _, text)
      local block = panel.Blocks.playing
      T.eq(#block.Rows, 7)
      T.truthy(text:find(L.SCORE_PLAYING_EXPLAIN:format(70), 1, true), "the one-line explanation")
      for _, key in ipairs({ "SCORE_ROW_KILLS", "SCORE_ROW_HONOR", "SCORE_ROW_QUESTS", "SCORE_ROW_DUNGEONS",
        "SCORE_ROW_DUNGEON_BOSSES", "SCORE_ROW_RAID_BOSSES", "SCORE_ROW_BATTLEGROUNDS" }) do
        T.truthy(text:find(L[key], 1, true), key)
      end
      -- 1000 kills and 40 quests: the shares of the units, the rest none
      local total, by = ns.Activity.Units(rates)
      local kills = math.floor(by.kills / total * 100 + 0.5)
      T.eq(block.Rows[1].Share:GetText(), L.SCORE_SHARE:format(kills))
      T.eq(block.Rows[3].Share:GetText(), L.SCORE_SHARE:format(100 - kills))
      T.eq(block.Rows[2].Share:GetText(), "")
    end)
    T.eq(errors, {})
  end)

  T.it("explains the scaled score with its sum, only when scaled", function()
    local parts = { presence = 0, playing = 58.8 }
    WithScore(84, parts, Detail({ scaled = true, presence = false }), function(panel, _, text)
      T.truthy(panel.Notes.scaled:IsShown(), "the scaled note")
      local note = panel.Notes.scaled.Text:GetText()
      -- the points with one decimal, so the sum reads true
      T.eq(note, L.SCORE_NOTE_SCALED:format(7, "58" .. L.DECIMAL_MARK .. "8", 70, 84))
      T.truthy(text:find(L.SCORE_PRESENCE_UNCOUNTED, 1, true), "presence not counted yet")
    end)
    WithScore(60, { presence = 15, playing = 45 }, Detail(), function(panel)
      T.truthy(not panel.Notes.scaled:IsShown(), "no scaled note")
    end)
    T.eq(errors, {})
  end)

  T.it("explains a faded score, only when it faded", function()
    WithScore(47, { presence = 12, playing = 35 }, Detail({ fade = 0.78, away = 9 }), function(panel)
      T.truthy(panel.Notes.faded:IsShown(), "the fade note")
      T.eq(panel.Notes.faded.Text:GetText(), L.SCORE_NOTE_FADED:format(9, 3, 30, 78))
    end)
    WithScore(60, { presence = 15, playing = 45 }, Detail(), function(panel)
      T.truthy(not panel.Notes.faded:IsShown(), "no fade note")
    end)
    T.eq(errors, {})
  end)

  T.it("draws the score panel opaque", function()
    WithScore(60, { presence = 15, playing = 45 }, Detail(), function(panel)
      local _, _, _, alpha = panel:GetBackdropColor()
      T.eq(alpha, 1)
    end)
    T.eq(errors, {})
  end)

  T.it("sets the score panel apart from the page: brighter border, darker ground, a shadow", function()
    WithScore(60, { presence = 15, playing = 45 }, Detail(), function(panel, page)
      local pr, pg, pb = panel:GetBackdropBorderColor()
      local br, bg, bb = page.Gear:GetBackdropBorderColor()
      T.truthy(pr + pg + pb > (br + bg + bb) * 1.25, ("border %.2f vs page %.2f"):format(pr + pg + pb, br + bg + bb))
      local r, g, b = panel:GetBackdropColor()
      local gr, gg, gb = page.Gear:GetBackdropColor()
      T.truthy(r + g + b < gr + gg + gb, "darker ground than the page's boxes")
      T.truthy(panel.Shadow and panel.Shadow[1], "a shadow around the panel")
    end)
    T.eq(errors, {})
  end)

  T.it("grows the score panel with its notes", function()
    local heights = {}
    for i, fields in ipairs({ {}, { scaled = true, presence = false }, { scaled = true, presence = false, fade = 0.5, away = 16 } }) do
      WithScore(60, { presence = 0, playing = 45 }, Detail(fields), function(panel)
        heights[i] = panel:GetHeight()
      end)
    end
    T.truthy(heights[1] < heights[2] and heights[2] < heights[3], table.concat(heights, " < "))
    T.eq(errors, {})
  end)

  T.it("does not fail on a score without detail fields", function()
    WithScore(40, nil, {}, function(panel)
      T.truthy(panel:IsShown(), "shown")
      T.eq(panel.Value:GetText(), "40")
    end)
    T.eq(errors, {})
  end)

  T.it("fits the score panel on the smallest screen, in German and Russian", function()
    for _, language in ipairs({ "deDE", "ruRU" }) do
      local w = dofile(T.testsDir .. "/wow.lua")(T, { setup = function(e)
        e.GuildyDB = { settings = { language = language } }
      end })
      w.Fire("ADDON_LOADED", "Guildy")
      w.Fire("PLAYER_LOGIN")
      w.Fire("GUILD_ROSTER_UPDATE")
      w.RunTimers()
      w.env.CommunitiesFrame:Show()
      w.ns.GameActivity.ScoreOf = function()
        return 84, { presence = 0, playing = 58.8 },
          Detail({ scaled = true, presence = false, fade = 0.78, away = 9, chars = { "ran fred", "au tsch", "makira farron" } })
      end
      w.ns.UI.ShowMember(w.ns.Roster.Find("Ran Fred"))
      local page = w.ns.UI.MemberPage()
      page.Tiles.score:GetScript("OnEnter")(page.Tiles.score)
      local panel = page.ScorePanel
      T.truthy(panel:GetHeight() <= 540, language .. ": height " .. panel:GetHeight())
      T.eq(w.errors, {})
    end
  end)
  local function Reading(key)
    local now = env.GetServerTime()
    local month = ns.Stats.MonthKey(now, ns.GameStats.Date)
    ns.GuildData().members[key].stats = { ts = now, src = "seen",
      v = { [107] = 5000, [98] = 40, [932] = 30, [1095] = 30 },
      months = { [month] = { ts = now - 10 * 86400, v = { [107] = 1 } } } }
  end

  T.it("shows the activity score on the character page", function()
    Reading("ran fred")
    ns.Fire("STATS")
    local score = ns.GameActivity.ScoreOf("ran fred")
    T.truthy(score, "a score")
    ns.UI.ShowMember(ns.Roster.Find("Ran Fred"))
    local tile = ns.UI.MemberPage().Tiles.score
    T.eq(tile.Value:GetText(), tostring(score))
    T.eq(tile.Line:GetText(), L["SCORE_" .. ns.Activity.Bucket(score)])
    T.eq(errors, {})
  end)

  T.it("explains the score in its panel", function()
    local db = env.GuildyDB
    db.ownChars = db.ownChars or {}
    local had = db.ownChars["au tsch"]
    db.ownChars["au tsch"] = true -- a twink of the same account
    Reading("au tsch")
    ns.Fire("STATS")
    ns.UI.ShowMember(ns.Roster.Find("Ran Fred"))
    local page = ns.UI.MemberPage()
    local text = Tooltip(page)
    for _, part in ipairs({ "/ 30", "/ 70" }) do T.truthy(text:find(part, 1, true), "part " .. part) end
    T.truthy(not text:find("/ 45", 1, true) and not text:find("/ 25", 1, true), "no third part")
    T.truthy(page.ScorePanel.Window:GetText():find(L.SCORE_WINDOW:match("^[^%%]*"), 1, true), "the window line")
    T.truthy(page.ScorePanel.Window:GetText():find("(", 1, true), "the window's days")
    T.truthy(page.ScorePanel.PerPlayer:IsShown() and page.ScorePanel.PerPlayer:GetText() == L.SCORE_PER_PLAYER, "per player")
    T.truthy(text:find(L.SCORE_INTRO:format("Ran Fred"), 1, true), "the intro names the member")
    T.truthy(text:find("Ran Fred", 1, true) and text:find("Au Tsch", 1, true), "both characters named")
    -- pictures: no real names
    ns.Anon.Enable(true)
    Fire("GUILD_ROSTER_UPDATE")
    RunTimers()
    ns.UI.ShowMember(ns.Roster.Members()[1])
    text = Tooltip(page)
    T.truthy(not text:find("Au Tsch", 1, true) and not text:find("Ran Fred", 1, true), "no real names: " .. text)
    ns.Anon.Enable(false)
    Fire("GUILD_ROSTER_UPDATE")
    RunTimers()
    db.ownChars["au tsch"] = had
    ns.GuildData().members["au tsch"].stats = nil
    ns.Fire("STATS")
    T.eq(errors, {})
  end)

  T.it("shows no score as a dash", function()
    T.eq(ns.GameActivity.ScoreOf("au tsch"), nil) -- no reading since the test before
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    local page = ns.UI.MemberPage()
    T.eq(page.Tiles.score.Value:GetText(), "–")
    T.eq(page.Tiles.score.Line:GetText(), L.SCORE_5)
    Tooltip(page)
    local panel = page.ScorePanel
    T.eq(panel.Value:GetText(), "–")
    T.eq(panel.Label:GetText(), L.SCORE_5)
    T.truthy(panel.None:IsShown() and panel.None:GetText() == L.SCORE_NONE, "explains what a score needs")
    for name, block in pairs(panel.Blocks) do T.truthy(not block:IsShown(), "no block " .. name) end
    T.truthy(not panel.Marker:IsShown(), "no marker on the scale")
    T.truthy(not panel.Notes.scaled:IsShown() and not panel.Notes.faded:IsShown(), "no notes")
    T.truthy(not panel.Intro:IsShown() and not panel.Window:IsShown(), "nothing else")
    T.eq(errors, {})
  end)

  T.it("frames the model area with a gold border, inset from the card", function()
    ns.UI.ShowMember(ns.Roster.Find("Ran Fred"))
    local hero = ns.UI.MemberPage().Hero
    T.truthy(hero.ModelFrame and hero.ModelFrame:IsShown(), "a frame around the model")
    local r, g, b, a = hero.ModelFrame:GetBackdropBorderColor()
    T.truthy(a == 1 and r > 0.7 and g > 0.55, ("gold border %.2f %.2f %.2f %.2f"):format(r, g, b, a))
    T.truthy(hero.ModelFrame:GetFrameLevel() < hero.LevelRing:GetFrameLevel(), "the level ring lies over the frame")
    T.eq(errors, {})
  end)

  T.it("fits five tiles in the smallest window", function()
    local page = ns.UI.MemberPage()
    page:SetSize(1130 - 22, 560 - 42)
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    for _, key in ipairs({ "kills", "quests", "deaths", "gear", "score" }) do
      T.truthy(page.Tiles[key]:GetWidth() >= 150, key .. " " .. page.Tiles[key]:GetWidth())
    end
    page:SetSize(100, 100)
    T.eq(errors, {})
  end)
end)

T.describe("Upgrades from the guild on the character page", function()
  local L = ns.L
  local INFO = {
    [50001] = { "Gürtel des Rechtsprechers", 3, 58, 20 },
    [50002] = { "Schlichter Gürtel", 2, 48, 20 },
  }
  INFO[50011] = { "Kapuze des Sehers", 3, 58, 20, "INVTYPE_HEAD" }
  INFO[50012] = { "Schultern des Sehers", 3, 57, 20, "INVTYPE_SHOULDER" }
  INFO[50013] = { "Robe des Sehers", 3, 56, 20, "INVTYPE_CHEST" }
  INFO[50014] = { "Hose des Sehers", 3, 55, 20, "INVTYPE_LEGS" }
  INFO[50015] = { "Stiefel des Sehers", 3, 54, 20, "INVTYPE_FEET" }
  -- the pieces Au Tsch wears in these tests
  INFO[7000] = { "Alter Gürtel", 2, 46, 20 }
  INFO[7001] = { "Alte Kapuze", 2, 40, 20, "INVTYPE_HEAD" }
  local requested
  local function Stubs()
    local saved = { env.GetItemInfo, env.C_Item, env.C_TooltipInfo }
    requested = {}
    -- every piece has intellect (a weak profile of one piece: the same top stat, three levels more)
    env.C_Item = { RequestLoadItemDataByID = function(id) requested[#requested + 1] = id end,
      GetItemStats = function() return { ITEM_MOD_INTELLECT_SHORT = 5 } end }
    env.C_TooltipInfo = { GetItemByID = function(id) return INFO[id] and { lines = { { leftText = INFO[id][1] } } } end }
    env.GetItemInfo = function(item)
      local id = type(item) == "number" and item or ns.Gear.ParseLink(item)
      local it = INFO[id]
      if it then return it[1], "item:" .. id, it[2], it[3], it[4], "Rüstung", "Stoff", 1, it[5] or "INVTYPE_WAIST", 134, 1, 4, 1, 2 end
    end
    return function() env.GetItemInfo, env.C_Item, env.C_TooltipInfo = unpack(saved, 1, 3) end
  end
  local function Texts(box)
    local list = {}
    for _, row in ipairs(box.Rows) do
      if row:IsShown() then
        list[#list + 1] = row.Gain:GetText()
        list[#list + 1] = row.GainSub:GetText()
        for _, maker in ipairs(row.Makers) do if maker:IsShown() then list[#list + 1] = maker.Name:GetText() end end
      end
    end
    return table.concat(list, "\n")
  end

  T.it("names an empty slot as empty, with the whole level as the gain", function()
    local restore = Stubs()
    local guild = ns.GuildData()
    guild.gear["au tsch"] = { ts = ns.Now(), src = "seen", items = { [1] = { id = 7001, e = 0, s = 0, l = 40, q = 2 } } }
    guild.members["makira farron"].profs[197] = { ts = ns.Now(), src = "relay", rank = 250, max = 300, recipes = { 99001 } }
    env.GuildyDB.craftItems = { [99001] = 50001 }
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    local row = ns.UI.MemberPage().Upgrades.Rows[1]
    T.eq(row.Gain:GetText(), "+58")
    T.eq(row.GainSub:GetText(), L.UPGRADE_EMPTY)
    local text = Texts(ns.UI.MemberPage().Upgrades)
    T.truthy(not text:find(L.UPGRADE_GAIN:format(0, 58), 1, true), "no 0")
    T.truthy(not text:find(L.UPGRADE_GAIN:format("–", 58), 1, true), "no dash either")
    restore()
    guild.members["makira farron"].profs[197] = nil
    env.GuildyDB.craftItems = {}
    T.eq(errors, {})
  end)

  T.it("shows the gain big and the levels small under it", function()
    local restore = Stubs()
    local guild = ns.GuildData()
    guild.gear["au tsch"] = { ts = ns.Now(), src = "seen", items = { [6] = { id = 7000, e = 0, s = 0, l = 46, q = 2 } } }
    guild.members["makira farron"].profs[197] = { ts = ns.Now(), src = "relay", rank = 250, max = 300, recipes = { 99001 } }
    env.GuildyDB.craftItems = { [99001] = 50001 }
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    local box = ns.UI.MemberPage().Upgrades
    local row = box.Rows[1]
    T.eq(row.Gain:GetText(), "+12")
    T.eq(row.GainSub:GetText(), L.UPGRADE_GAIN:format("46", 58))
    T.eq(box.Note:GetText(), L.UPGRADES_COUNT:format(1))
    restore()
    guild.members["makira farron"].profs[197] = nil
    env.GuildyDB.craftItems = {}
    T.eq(errors, {})
  end)

  T.it("shows up to five pieces, each with its icon in a quality border; a maker click whispers", function()
    local restore = Stubs()
    local guild = ns.GuildData()
    local page = ns.UI.MemberPage()
    page:SetSize(1130 - 22, 760)
    guild.gear["au tsch"] = { ts = ns.Now(), src = "seen", items = { [6] = { id = 7000, e = 0, s = 0, l = 47, q = 2 } } }
    guild.members["makira farron"].profs[197] = { ts = ns.Now(), src = "relay", rank = 250, max = 300,
      recipes = { 99001, 99011, 99012, 99013, 99014, 99015 } }
    env.GuildyDB.craftItems = { [99001] = 50001, [99011] = 50011, [99012] = 50012, [99013] = 50013, [99014] = 50014,
      [99015] = 50015 }
    local box = page.Upgrades
    for _, row in ipairs(box.Rows) do
      rawset(row.Border, "SetColorTexture", function(self, r, g, b) self.color = { r, g, b } end)
    end
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    local shown = 0
    for _, row in ipairs(box.Rows) do if row:IsShown() then shown = shown + 1 end end
    T.eq(shown, 5)
    T.eq(box.Note:GetText(), L.UPGRADES_COUNT:format(5))
    local first = box.Rows[1]
    T.eq(first.Icon:IsShown(), true)
    T.eq(first.Border.color, { 0, 0.44, 0.87 }) -- rare
    T.truthy(first.Name:GetText():find("Kapuze des Sehers", 1, true), first.Name:GetText())
    T.truthy(first.Sub:GetText():find(L.UPGRADE_BY, 1, true), "the maker line: " .. first.Sub:GetText())
    -- the item tooltip on the icon, in Guildy's own tooltip
    local link
    local setLink = env.GuildyItemTooltip.SetHyperlink
    rawset(env.GuildyItemTooltip, "SetHyperlink", function(_, l) link = l end)
    first.Item:GetScript("OnEnter")(first.Item)
    rawset(env.GuildyItemTooltip, "SetHyperlink", setLink)
    T.eq(link, "item:50011")
    -- a click on the maker whispers them
    local whispered
    local whisper = ns.UI.Whisper
    ns.UI.Whisper = function(name) whispered = name end
    local maker = first.Makers[1]
    T.eq(maker:IsShown(), true)
    maker:GetScript("OnClick")(maker)
    ns.UI.Whisper = whisper
    T.eq(whispered, "Makira-Farron")
    for _, row in ipairs(box.Rows) do rawset(row.Border, "SetColorTexture", nil) end
    page:SetSize(100, 100)
    restore()
    guild.members["makira farron"].profs[197] = nil
    env.GuildyDB.craftItems = {}
    T.eq(errors, {})
  end)

  T.it("offers a better crafted piece and its maker", function()
    local restore = Stubs()
    local guild = ns.GuildData()
    guild.gear["au tsch"] = { ts = ns.Now(), src = "seen", items = { [6] = { id = 7000, e = 0, s = 0, l = 47, q = 2 } } }
    guild.members["makira farron"].profs[197] = { ts = ns.Now(), src = "relay", rank = 250, max = 300, recipes = { 99001 } }
    env.GuildyDB.craftItems = { [99001] = 50001 }
    ns.UI.MemberPage():SetSize(1130 - 22, 560 - 42)
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    local box = ns.UI.MemberPage().Upgrades
    local text = Texts(box)
    T.truthy(text:find(L.UPGRADE_GAIN:format(47, 58), 1, true), "gain shown: " .. text)
    T.truthy(text:find("Makira Farron", 1, true), "maker named")
    T.eq(box.Empty:IsShown(), false)
    -- pictures: the maker's real name is not drawn
    ns.Anon.Enable(true)
    Fire("GUILD_ROSTER_UPDATE")
    RunTimers()
    ns.UI.ShowMember(ns.Roster.Members()[3])
    T.truthy(not Texts(box):find("Makira Farron", 1, true), "no real name in pictures")
    ns.Anon.Enable(false)
    Fire("GUILD_ROSTER_UPDATE")
    RunTimers()
    ns.UI.MemberPage():SetSize(100, 100)
    restore()
    T.eq(errors, {})
  end)

  T.it("keeps a line with two long makers inside the box, at the smallest window and a wide one", function()
    local function Chars(text)
      local n = 0
      for _ in tostring(text):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gmatch("[^\128-\191]") do n = n + 1 end
      return n
    end
    for _, size in ipairs({ { 1130 - 22, 560 - 42 }, { 1870 - 22, 900 }, { 2560 - 22, 1000 } }) do
      local w = dofile(T.testsDir .. "/wow.lua")(T, {
        roster = {
          { "Ran-Fred", "Offizier", 1, 16, "Druide", "Sturmwind", "", "", true, 0, "DRUID", nil, nil, false, nil, nil, "Player-1-01" },
          { "Au-Tsch", "Haifutter", 2, 21, "Schurke", "Dämmerwald", "", "", true, 0, "ROGUE", nil, nil, false, nil, nil, "Player-1-03" },
          { "Elezabethiana-Blakemoore", "Haifutter", 2, 60, "Druide", "Orgrimmar", "", "", false, 0, "DRUID", nil, nil, false,
            nil, nil, "Player-1-04" },
          { "Haradrimmon-Flutbinderin", "Haifutter", 2, 60, "Schamane", "Orgrimmar", "", "", true, 0, "SHAMAN", nil, nil, false,
            nil, nil, "Player-1-05" },
        },
        setup = function(e)
          e.C_Item = { RequestLoadItemDataByID = function() end,
            GetItemStats = function() return { ITEM_MOD_AGILITY_SHORT = 5 } end }
          e.C_TooltipInfo = { GetItemByID = function(id) return { lines = { { leftText = "Item " .. id } } } end }
          e.GetItemInfo = function(item)
            local id = type(item) == "number" and item or tonumber(tostring(item):match("item:(%d+)"))
            if id == 50001 then return "Gürtel des Rechtsprechers", "item:50001", 3, 58, 20, "Rüstung", "Leder", 1, "INVTYPE_WAIST", 134, 1, 4, 2, 2 end
            if id == 7000 then return "Alter Gürtel", "item:7000", 2, 47, 20, "Rüstung", "Leder", 1, "INVTYPE_WAIST", 134, 1, 4, 2, 2 end
          end
        end })
      w.Fire("ADDON_LOADED", "Guildy")
      w.Fire("PLAYER_LOGIN")
      w.Fire("GUILD_ROSTER_UPDATE")
      w.RunTimers()
      w.env.CommunitiesFrame:Show()
      local guild = w.ns.GuildData()
      guild.gear = guild.gear or {}
      guild.gear["au tsch"] = { ts = w.ns.Now(), src = "seen", items = { [6] = { id = 7000, e = 0, s = 0, l = 47, q = 2 } } }
      for _, key in ipairs({ "elezabethiana blakemoore", "haradrimmon flutbinderin" }) do
        guild.members[key] = guild.members[key] or {}
        guild.members[key].profs = guild.members[key].profs or {}
        guild.members[key].profs[165] = { ts = w.ns.Now(), src = "relay", rank = 300, max = 300, recipes = { 99001 } }
      end
      w.env.GuildyDB.craftItems = { [99001] = 50001 }
      w.ns.UI.ShowMember(w.ns.Roster.Find("Au Tsch"))
      local page = w.ns.UI.MemberPage()
      local row = page.Upgrades.Rows[1]
      local texts = { row.Sub, row.Info, row.GainSub, row.Makers[1].Name, row.Makers[1].Info, row.Makers[2].Name, row.Makers[2].Info }
      for _, text in ipairs(texts) do
        rawset(text, "GetUnboundedStringWidth", function(self) return Chars(self:GetText()) * 5.5 end)
      end
      rawset(row.Gain, "GetUnboundedStringWidth", function(self) return Chars(self:GetText()) * 9 end)
      for _, part in ipairs({ row.Info, row.Makers[1], row.Makers[2] }) do
        rawset(part, "SetPoint", function(self, ...) rawset(self, "at", { ... }) end)
      end
      page:SetSize(size[1], size[2])
      page:Render()
      local where = size[1] .. " px"
      T.eq(row:IsShown(), true)
      local limit = row.lineStart + row.lineWidth
      T.truthy(limit <= page.Upgrades:GetWidth() - 24, where .. ": the line ends inside the box")
      for j, maker in ipairs(row.Makers) do
        T.eq(maker:IsShown(), true)
        local at = rawget(maker, "at")
        T.truthy(at[4] + maker:GetWidth() <= limit, ("%s: maker %d ends at %d of %d"):format(where, j, at[4] + maker:GetWidth(), limit))
        T.eq(maker.Name:GetWidth(), maker:GetWidth()) -- the click target is the name
      end
      local info = rawget(row.Info, "at")
      T.truthy(info[4] + row.Info:GetWidth() <= limit + 0.5, where .. ": the state ends inside the box")
      T.truthy(rawget(row.Makers[1], "at")[4] + row.Makers[1]:GetWidth() <= rawget(row.Makers[2], "at")[4], where .. ": the names do not overlap")
      T.eq(row.Makers[1].Info:GetText(), ", ")
      T.truthy(row.Info:GetText():find(w.ns.L.ONLINE, 1, true), where .. ": the online maker's state")
      local prof = w.ns.TradeSkill.Name(165)
      local _, count = row.Info:GetText():gsub(prof, "")
      T.truthy(count <= 1, where .. ": one profession at most")
      if size[1] > 2000 then T.eq(count, 1) end -- with room for it
      local whispered
      w.ns.UI.Whisper = function(name) whispered = name end
      row.Makers[2]:GetScript("OnClick")(row.Makers[2])
      T.eq(whispered, "Elezabethiana-Blakemoore") -- the online maker stands first
      T.eq(w.errors, {})
    end
  end)

  T.it("says when there is nothing to offer", function()
    local restore = Stubs()
    local box = ns.UI.MemberPage().Upgrades
    env.GuildyDB.craftItems = {}
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    T.eq(box.Empty:GetText(), L.UPGRADES_NO_DATA)
    T.eq(box.Empty:IsShown(), true)
    env.GuildyDB.craftItems = { [99001] = 50002 } -- level 48: not better by three
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    -- praise, not a fault: another member is named, the own page says "your"
    T.eq(box.Empty:GetText(), L.UPGRADES_NONE:format(ns.Roster.Find("Au Tsch").name))
    T.truthy(box.Empty:GetText():find("Au Tsch", 1, true), "the member is named")
    env.GuildyDB.craftItems = { [99001] = 50003 } -- not loaded yet: asked for
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    local asked = false
    for _, id in ipairs(requested) do if id == 50003 then asked = true end end
    T.truthy(asked, "item info requested")
    restore()
    ns.GuildData().members["makira farron"].profs[197] = nil
    env.GuildyDB.craftItems = {}
    T.eq(errors, {})
  end)

  local function Count(id)
    local n = 0
    for _, asked in ipairs(requested) do if asked == id then n = n + 1 end end
    return n
  end

  T.it("asks the game for an item once per session, however often the page draws", function()
    local restore = Stubs()
    local guild = ns.GuildData()
    guild.gear["au tsch"] = { ts = ns.Now(), src = "seen", items = { [6] = { id = 7000, e = 0, s = 0, l = 47, q = 2 } } }
    guild.members["makira farron"].profs[197] = { ts = ns.Now(), src = "relay", rank = 250, max = 300, recipes = { 99001 } }
    env.GuildyDB.craftItems = { [99001] = 50004 } -- never loads
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    T.eq(Count(50004), 1)
    -- the game answers for it, but it still has no info: the page draws again and asks nothing more
    Fire("GET_ITEM_INFO_RECEIVED", 50004, true)
    RunTimers()
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    ns.UI.MemberPage():Render()
    RunTimers()
    T.eq(Count(50004), 1)
    restore()
    guild.members["makira farron"].profs[197] = nil
    env.GuildyDB.craftItems = {}
    T.eq(errors, {})
  end)

  T.it("ignores failed item info and drops the craft whose item the game does not have", function()
    local restore = Stubs()
    local guild = ns.GuildData()
    guild.gear["au tsch"] = { ts = ns.Now(), src = "seen", items = { [6] = { id = 7000, e = 0, s = 0, l = 47, q = 2 } } }
    guild.members["makira farron"].profs[197] = { ts = ns.Now(), src = "relay", rank = 250, max = 300, recipes = { 99001 } }
    env.GuildyDB.craftItems = { [99001] = 50005 } -- an item bnet-sync knows and Forever does not
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    local redraws = 0
    ns.On("GEAR_INFO", function() redraws = redraws + 1 end)
    Fire("GET_ITEM_INFO_RECEIVED", 50005, false)
    RunTimers()
    T.eq(redraws, 0)
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    local box = ns.UI.MemberPage().Upgrades
    T.eq(box.Empty:GetText(), L.UPGRADES_NO_DATA) -- the only craft is gone: no data, not "nothing better"
    restore()
    guild.members["makira farron"].profs[197] = nil
    env.GuildyDB.craftItems = {}
    T.eq(errors, {})
  end)
end)

T.describe("The model on the character page", function()
  -- the page's scene hands out a watched player actor: SetModelByUnit calls as "unit:race"
  local function Watch(page)
    local calls = { unit = {}, tryOn = {}, undress = 0, actor = {} }
    local actor = {}
    function actor:SetModelByUnit(unit, _, _, _, _, _, race) calls.unit[#calls.unit + 1] = unit .. ":" .. tostring(race) return true end
    function actor:Undress() calls.undress = calls.undress + 1 end
    function actor:TryOn(item) calls.tryOn[#calls.tryOn + 1] = item end
    function actor:SetYaw(yaw) self.yaw = yaw end
    function actor:GetYaw() return self.yaw or 0 end
    -- asked for as "raceFile:sex": the scene has an actor per race, sized for that body
    rawset(page.Model, "GetPlayerActor", function(_, _, _, raceFile, sex)
      calls.actor[#calls.actor + 1] = tostring(raceFile) .. ":" .. tostring(sex)
      return actor
    end)
    return calls, actor
  end
  -- the units the game shows: sexes = { unit = UnitSex } for player units besides the viewer (sex 3);
  -- no unit shows a guild member
  local function Units(sexes, mine)
    local saved = { env.UnitGUID, env.UnitIsPlayer, env.UnitSex, env.UnitExists }
    env.UnitGUID = function() return nil end
    env.UnitExists = function(unit) return unit == "player" or sexes[unit] ~= nil end
    env.UnitIsPlayer = function(unit) return unit == "player" or sexes[unit] ~= nil end
    env.UnitSex = function(unit)
      if unit == "player" then return mine or 3 end
      return sexes[unit]
    end
    return function() env.UnitGUID, env.UnitIsPlayer, env.UnitSex, env.UnitExists = unpack(saved, 1, 4) end
  end
  local function Items() return { [1] = { id = 2001, e = 0, s = 0, l = 42, q = 3 }, [4] = { id = 38, e = 0, s = 0, l = 1, q = 1 } } end
  local DRESSED = { "item:2001:0:0:0:0:0:0", "item:38:0:0:0:0:0:0" }
  local function Shown(page, shown)
    T.eq(page.Model:IsShown(), shown)
    T.eq(page.Hero.Portrait:IsShown(), not shown)
    T.eq(page.Hero.ModelHint:IsShown(), false) -- only while the mouse is over the model
  end

  T.it("shows the drag and zoom hint only while the mouse is over the model, inside the model area", function()
    local page = ns.UI.MemberPage()
    Watch(page)
    local back = Units({})
    ns.UI.ShowMember(ns.Roster.Find("Ran Fred"))
    local hint = page.Hero.ModelHint
    T.eq(page.Model:IsShown(), true)
    T.eq(hint:IsShown(), false)
    page.Model:GetScript("OnEnter")(page.Model)
    T.eq(hint:IsShown(), true)
    page:Render() -- a redraw while hovering keeps it
    T.eq(hint:IsShown(), true)
    page.Model:GetScript("OnLeave")(page.Model)
    T.eq(hint:IsShown(), false)
    -- on a layer of the model area above the model, not between the model and the name
    T.truthy(rawget(page.Hero.HintLayer, "_parent") == page.Hero.ModelArea, "the hint layer hangs on the model area")
    back()
    T.eq(errors, {})
  end)

  T.it("shows the own character through the player unit, without a race", function()
    local page = ns.UI.MemberPage()
    local calls = Watch(page)
    local back = Units({})
    ns.UI.ShowMember(ns.Roster.Find("Ran Fred"))
    T.eq(calls.unit, { "player:nil" })
    T.eq(calls.actor, { "nil:nil" }) -- the game's own pick: the viewer's race and sex
    Shown(page, true)
    back()
    T.eq(errors, {})
  end)

  T.it("shows a member nearby through their unit, without a race", function()
    local page = ns.UI.MemberPage()
    local calls = Watch(page)
    local back = Units({ target = 2 })
    local race = env.UnitRace
    env.UnitRace = function(unit) if unit == "target" then return "Tauren", "Tauren", 6 end return race(unit) end
    env.UnitGUID = function(unit) if unit == "target" then return "Player-1-03" end end
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    T.eq(calls.unit, { "target:nil" })
    T.eq(calls.actor, { "Tauren:2" }) -- the actor sized for their race and sex, not the viewer's
    T.eq(calls.undress, 0)
    env.UnitRace = race
    Shown(page, true)
    back()
    T.eq(errors, {})
  end)

  T.it("empties the previous member's actor when the next member takes another race's actor", function()
    local page = ns.UI.MemberPage()
    local back = Units({})
    -- the scene holds an actor per race and sex, as the game's scene does; the actors note ClearModel
    local actors, active, cleared = {}, {}, {}
    rawset(page.Model, "GetPlayerActor", function(_, _, _, raceFile, sex)
      local tag = tostring(raceFile) .. ":" .. tostring(sex)
      if not actors[tag] then
        local actor = {}
        function actor:SetModelByUnit() return true end
        function actor:ClearModel() cleared[#cleared + 1] = tag end
        function actor:Undress() end
        function actor:TryOn() end
        function actor:SetYaw() end
        function actor:GetYaw() return 0 end
        actors[tag] = actor
        active[actor] = true
      end
      return actors[tag]
    end)
    rawset(page.Model, "EnumerateActiveActors", function() return next, active, nil end)
    ns.UI.ShowMember(ns.Roster.Find("Ran Fred"))
    ns.GuildData().gear["au tsch"] = { ts = ns.Now(), src = "seen", race = 8, sex = 3, items = Items() }
    cleared = {}
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    T.eq(cleared, { "nil:nil" }) -- the own body goes, the troll woman stays alone
    RunTimers(1)
    cleared = {}
    ns.UI.ShowMember(ns.Roster.Find("Ran Fred"))
    T.eq(cleared, { "Troll:3" })
    back()
    T.eq(errors, {})
  end)

  T.it("dresses a far member of the viewer's sex on the player unit with the member's race", function()
    local page = ns.UI.MemberPage()
    local calls = Watch(page)
    local back = Units({})
    ns.GuildData().gear["au tsch"] = { ts = ns.Now(), src = "seen", race = 8, sex = 3, items = Items() }
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    T.eq(calls.unit, { "player:8" }) -- the viewer's sex, the member's race
    T.eq(calls.actor, { "Troll:3" }) -- the actor sized for a troll woman, not for the viewer's race
    RunTimers(1)
    T.eq(calls.undress, 1)
    T.eq(calls.tryOn, DRESSED)
    Shown(page, true)
    back()
    T.eq(errors, {})
  end)

  T.it("stands a Skyborne, a race Guildy's list lacks, on the blood elf actor when the scene has none of its own", function()
    local page = ns.UI.MemberPage()
    local calls = Watch(page)
    local back = Units({})
    local saved = env.C_CreatureInfo
    env.C_CreatureInfo = { GetRaceInfo = function(id) if id == 90 then return { clientFileString = "Skyborne" } end end }
    local tags = {}
    rawset(page.Model, "GetActorByTag", function(_, tag) tags[#tags + 1] = tag return nil end)
    ns.GuildData().gear["au tsch"] = { ts = ns.Now(), src = "seen", race = 90, sex = 3, items = Items() }
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    T.eq(calls.unit, { "player:90" }) -- the body is still the member's own race
    T.eq(calls.actor, { "BloodElf:3" }) -- sized like a blood elf, never the viewer's actor
    T.eq(tags[1], "skyborne-female")
    -- a scene that has a Skyborne actor keeps it
    calls.actor = {}
    rawset(page.Model, "GetActorByTag", function(_, tag) if tag == "skyborne-female" then return {} end end)
    ns.GuildData().gear["au tsch"].ts = ns.Now() + 1
    ns.UI.ShowMember(ns.Roster.Find("Ran Fred"))
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    T.eq(calls.actor[#calls.actor], "Skyborne:3")
    env.C_CreatureInfo = saved
    back()
    T.eq(errors, {})
  end)

  T.it("keeps a dressed body unseen with a loading line until the client has its items, never in its underwear", function()
    local page = ns.UI.MemberPage()
    local calls = Watch(page)
    local back = Units({})
    local saved = env.C_Item
    local cached = { [38] = true }
    local fresh = { [1] = { id = 7001, e = 0, s = 0, l = 42, q = 3 }, [4] = { id = 38, e = 0, s = 0, l = 1, q = 1 } }
    env.C_Item = { IsItemDataCachedByID = function(id) return cached[id] == true end, RequestLoadItemDataByID = function() end }
    ns.UI.ShowMember(ns.Roster.Find("Ran Fred")) -- the own character shows first
    Shown(page, true)
    ns.GuildData().gear["au tsch"] = { ts = ns.Now() + 3, src = "seen", race = 8, sex = 3, items = fresh }
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    -- the donor's bare body is in the scene: unseen at once, though the model showed someone before
    T.eq(page.Model:GetAlpha(), 0)
    T.eq(page.Hero.WaitHint:IsShown(), true)
    T.eq(page.Hero.WaitHint:GetText(), ns.L.MODEL_LOADING)
    RunTimers(1) -- dressed, but item 7001 still loads
    T.eq(calls.undress, 1)
    T.eq(page.Model:GetAlpha(), 0)
    cached[7001] = true
    RunTimers(1)
    T.eq(calls.undress, 2) -- dressed once more in what came late
    T.eq(page.Model:GetAlpha(), 1)
    T.eq(page.Hero.WaitHint:IsShown(), false)
    Shown(page, true)
    env.C_Item = saved
    back()
    T.eq(errors, {})
  end)

  T.it("shows a dressed body after two seconds even when an item never loads", function()
    local page = ns.UI.MemberPage()
    Watch(page)
    local back = Units({})
    local saved = env.C_Item
    env.C_Item = { IsItemDataCachedByID = function() return false end, RequestLoadItemDataByID = function() end }
    ns.GuildData().gear["au tsch"] = { ts = ns.Now() + 5, src = "seen", race = 8, sex = 3,
      items = { [1] = { id = 7002, e = 0, s = 0, l = 42, q = 3 } } }
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    for _ = 1, 12 do RunTimers(1) end
    T.eq(page.Model:GetAlpha(), 1)
    Shown(page, true)
    env.C_Item = saved
    back()
    T.eq(errors, {})
  end)

  T.it("waits with the portrait for a player of the other sex, then dresses on them", function()
    local page = ns.UI.MemberPage()
    local calls = Watch(page)
    local sexes = {}
    local back = Units(sexes)
    ns.GuildData().gear["au tsch"] = { ts = ns.Now(), src = "seen", race = 8, sex = 2, items = Items() }
    ns.Fire("GEAR", "au tsch")
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    RunTimers(2)
    T.eq(calls.unit, {}) -- never the viewer's female body for a man
    Shown(page, false)
    sexes.target = 2 -- a man in the target
    Fire("PLAYER_TARGET_CHANGED")
    RunTimers(2)
    T.eq(calls.unit, { "target:8" })
    T.eq(calls.tryOn, DRESSED)
    Shown(page, true)
    -- the donor leaves: the dressed body stays, nothing is dressed again
    sexes.target = nil
    Fire("PLAYER_TARGET_CHANGED")
    RunTimers(2)
    page:Render()
    T.eq(#calls.unit, 1)
    Shown(page, true)
    -- the target also filled the pool (Game/ModelPool.lua): new gear without a donor goes on the pooled
    -- body, no portrait
    local body = ns.ModelPool.Get(8, 2)
    T.truthy(body ~= nil, "a pooled body for him")
    ns.GuildData().gear["au tsch"].ts = ns.Now() + 60
    page:Render()
    RunTimers(2)
    T.eq(#calls.unit, 1)
    T.eq(calls.undress, 1)
    T.eq(page.Model:IsShown(), false)
    T.eq(body.scene:IsShown(), true)
    T.eq(page.Hero.Portrait:IsShown(), false)
    T.eq(body.actor._log.tryOn, DRESSED)
    -- a donor again: the pooled body shows the same, nothing is loaded or dressed anew
    sexes.nameplate3 = 2
    Fire("NAME_PLATE_UNIT_ADDED", "nameplate3")
    RunTimers(2)
    page:Render()
    RunTimers(2)
    T.eq(calls.unit, { "target:8" })
    T.eq(body.actor._log.undress, 1)
    T.eq(body.scene:IsShown(), true)
    ns.UI.ShowMember(ns.Roster.Find("Ran Fred")) -- the body back to the pool
    T.truthy(rawget(body.scene, "_parent") == env.UIParent, "back in the pool")
    back()
    T.eq(errors, {})
  end)

  T.it("skips units whose sex is secret", function()
    local page = ns.UI.MemberPage()
    local calls = Watch(page)
    local back = Units({ target = SECRET, focus = SECRET }, SECRET)
    ns.GuildData().gear["au tsch"] = { ts = ns.Now(), src = "seen", race = 8, sex = 3, items = Items() }
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    RunTimers(2)
    T.eq(calls.unit, {})
    Shown(page, false)
    back()
    T.eq(errors, {})
  end)

  T.it("prefers a donor whose model is ready", function()
    local page = ns.UI.MemberPage()
    local calls = Watch(page)
    local back = Units({ target = 2, focus = 2 })
    env.IsUnitModelReadyForUI = function(unit) return unit == "focus" end
    ns.GuildData().gear["au tsch"] = { ts = ns.Now(), src = "seen", race = 8, sex = 2, items = Items() }
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    T.eq(calls.unit, { "focus:8" })
    env.IsUnitModelReadyForUI = nil
    back()
    T.eq(errors, {})
  end)

  T.it("dresses the model again only when what it shows changes", function()
    local page = ns.UI.MemberPage()
    local back = Units({})
    ns.GuildData().gear["au tsch"] = { ts = ns.Now(), src = "seen", race = 8, sex = 3, items = Items() }
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    RunTimers(1)
    local calls = Watch(page)
    page:Render() -- a roster update, a sync message: nothing about the model changed
    page:Render()
    RunTimers(2)
    T.eq(#calls.unit, 0)
    T.eq(calls.undress, 0)
    Shown(page, true)
    -- new gear arrives: dressed anew, once, and the model stays shown meanwhile
    local states = {}
    rawset(page.Model, "SetShown", function(self, v)
      states[#states + 1] = v and true or false
      if v then self:Show() else self:Hide() end
    end)
    ns.GuildData().gear["au tsch"].ts = ns.Now() + 60
    page:Render()
    page:Render()
    RunTimers(2)
    T.eq(#calls.unit, 1)
    T.eq(calls.undress, 1)
    for _, v in ipairs(states) do T.eq(v, true) end
    rawset(page.Model, "SetShown", nil)
    -- the own page renders again: not loaded again either
    ns.UI.ShowMember(ns.Roster.Find("Ran Fred"))
    calls = Watch(page)
    page:Render()
    T.eq(calls.unit, {})
    back()
    T.eq(errors, {})
  end)

  T.it("shows the portrait without a stored race or sex", function()
    local page = ns.UI.MemberPage()
    local calls = Watch(page)
    local back = Units({})
    ns.GuildData().gear["au tsch"] = { ts = ns.Now(), src = "seen", sex = 3, items = Items() }
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    RunTimers(2)
    T.eq(calls.unit, {})
    Shown(page, false)
    ns.GuildData().gear["au tsch"] = { ts = ns.Now(), src = "seen", race = 8, items = Items() }
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    RunTimers(2)
    T.eq(calls.unit, {})
    Shown(page, false)
    back()
    T.eq(errors, {})
  end)

  T.it("shows the portrait where the client has no model scene template", function()
    local fresh = dofile(T.testsDir .. "/wow.lua")(T, { setup = function(e)
      local create = e.CreateFrame
      e.CreateFrame = function(kind, name, parent, template)
        if template == "ModelSceneMixinTemplate" then error("unknown template") end
        return create(kind, name, parent, template)
      end
    end })
    fresh.Fire("ADDON_LOADED", "Guildy")
    fresh.Fire("PLAYER_LOGIN")
    fresh.Fire("GUILD_ROSTER_UPDATE")
    fresh.RunTimers()
    fresh.env.CommunitiesFrame:Show()
    fresh.ns.UI.ShowMember(fresh.ns.Roster.Find("Ran Fred"))
    local page = fresh.ns.UI.MemberPage()
    T.eq(page.Hero.Portrait:IsShown(), true)
    T.eq(page.Hero.ModelHint:IsShown(), false)
    T.eq(fresh.errors, {})
  end)

  T.it("turns and zooms the model", function()
    local page = ns.UI.MemberPage()
    local _, actor = Watch(page)
    local camera = page.Model:GetActiveCamera()
    local distance = 5
    rawset(camera, "GetZoomDistance", function() return distance end)
    rawset(camera, "SetZoomDistance", function(_, d) distance = d end)
    local back = Units({})
    ns.UI.ShowMember(ns.Roster.Find("Ran Fred"))
    page.Model:GetScript("OnMouseWheel")(page.Model, 1)
    T.truthy(math.abs(distance - 4.5) < 1e-9, tostring(distance))
    for _ = 1, 20 do page.Model:GetScript("OnMouseWheel")(page.Model, 1) end
    T.truthy(math.abs(distance - 1) < 1e-9, tostring(distance)) -- at most 0.8 closer
    local x = 100
    local cursor = env.GetCursorPosition
    env.GetCursorPosition = function() return x, 100 end
    page.Model:GetScript("OnMouseDown")(page.Model, "LeftButton")
    x = 150
    page.Model:GetScript("OnUpdate")(page.Model, 0.1)
    page.Model:GetScript("OnMouseUp")(page.Model, "LeftButton")
    env.GetCursorPosition = cursor
    T.truthy(math.abs(actor:GetYaw() - 0.5) < 1e-9, tostring(actor:GetYaw()))
    rawset(camera, "GetZoomDistance", nil)
    rawset(camera, "SetZoomDistance", nil)
    back()
    T.eq(errors, {})
  end)
end)

T.describe("The body pool for members of the other sex", function()
  local DRESSED = { "item:2001:0:0:0:0:0:0", "item:38:0:0:0:0:0:0" }
  local function Items() return { [1] = { id = 2001, e = 0, s = 0, l = 42, q = 3 }, [4] = { id = 38, e = 0, s = 0, l = 1, q = 1 } } end
  local function Row(name, guid) return { name, "Haifutter", 2, 30, "Schurke", "Dämmerwald", "", "", false, 0, "ROGUE", nil, nil, false, nil, nil, guid } end
  -- a fresh world with a viewer of sex mine and five members; sexes = { unit = UnitSex } for the player
  -- units the game shows besides the viewer. Gear: three women of races 8, 4, 7 and a man of race 3.
  local function World(mine)
    local sexes = {}
    local w = dofile(T.testsDir .. "/wow.lua")(T, { roster = {
      { "Ran-Fred", "Offizier", 1, 16, "Druide", "Sturmwind", "", "", true, 0, "DRUID", nil, nil, false, nil, nil, "Player-1-01" },
      Row("Makira-Farron", "Player-1-02"), Row("Au-Tsch", "Player-1-03"), Row("Zu-Lu", "Player-1-04"), Row("Bo-Ris", "Player-1-05"),
    } })
    local env = w.env
    env.UnitGUID = function() return nil end
    env.UnitIsPlayer = function(unit) return unit == "player" or sexes[unit] ~= nil end
    env.UnitSex = function(unit)
      if unit == "player" then return mine end
      return sexes[unit]
    end
    w.Fire("ADDON_LOADED", "Guildy")
    w.Fire("PLAYER_LOGIN")
    w.Fire("GUILD_ROSTER_UPDATE")
    w.RunTimers()
    local guild = w.ns.GuildData()
    guild.gear = guild.gear or {}
    local gear = guild.gear
    gear["au tsch"] = { ts = w.ns.Now(), src = "seen", race = 8, sex = 3, items = Items() }
    gear["makira farron"] = { ts = w.ns.Now(), src = "seen", race = 4, sex = 3, items = Items() }
    gear["zu lu"] = { ts = w.ns.Now(), src = "seen", race = 7, sex = 3, items = Items() }
    gear["bo ris"] = { ts = w.ns.Now(), src = "seen", race = 3, sex = 2, items = Items() }
    w.ns.Fire("GEAR")
    return w, sexes
  end
  -- counts roster walks and donor searches from here on
  local function Count(w)
    local n = { members = 0, donors = 0 }
    local members, find = w.ns.Roster.Members, w.ns.GameGear.FindDonor
    w.ns.Roster.Members = function(...) n.members = n.members + 1 return members(...) end
    w.ns.GameGear.FindDonor = function(...) n.donors = n.donors + 1 return find(...) end
    return n
  end
  local function Bodies(w)
    local found = {}
    for _, race in ipairs({ 1, 2, 3, 4, 5, 6, 7, 8, 10, 11 }) do
      for _, sex in ipairs({ 2, 3 }) do
        if w.ns.ModelPool.Get(race, sex) then found[#found + 1] = race .. ":" .. sex end
      end
    end
    return found
  end

  T.it("fills the pool from a woman's nameplate while the page is closed, for the guild's women only, two per event", function()
    local w, sexes = World(2)
    T.eq(w.env.CommunitiesFrame:IsShown(), false)
    sexes.nameplate1 = 3
    w.Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
    local first = Bodies(w)
    T.eq(#first, 2)
    for _, pair in ipairs(first) do T.truthy(pair == "8:3" or pair == "4:3" or pair == "7:3", pair) end
    w.RunTimers()
    T.eq(Bodies(w), { "4:3", "7:3", "8:3" }) -- the man (race 3) needs none: the viewer is one
    local body = w.ns.ModelPool.Get(8, 3)
    T.eq(body.actor._log.unit, { "nameplate1:8" })
    T.eq(body.actor._log.actor, { "Troll:3" }) -- the actor sized for her race and sex
    T.truthy(rawget(body.scene, "_parent") == w.env.UIParent, "hidden on the screen")
    T.eq(body.scene:IsShown(), false) -- ready: waits hidden (a shown model costs every frame)
    T.eq(body.scene:GetAlpha(), 0)
    T.eq(body.scene:IsMouseEnabled(), false)
    -- an event later builds nothing new
    w.Fire("PLAYER_TARGET_CHANGED")
    w.RunTimers()
    T.eq(#body.actor._log.unit, 1)
    T.eq(w.errors, {})
  end)

  T.it("shows the pooled body on the page with her items, no portrait, dressed once", function()
    local w, sexes = World(2)
    sexes.nameplate1 = 3
    w.Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
    w.RunTimers()
    sexes.nameplate1 = nil -- she walked on: no donor around
    w.env.CommunitiesFrame:Show()
    w.ns.UI.ShowMember(w.ns.Roster.Find("Au Tsch"))
    w.RunTimers()
    local page = w.ns.UI.MemberPage()
    local body = w.ns.ModelPool.Get(8, 3)
    T.truthy(rawget(body.scene, "_parent") == page.Hero.ModelArea, "the pooled scene in the model area")
    T.eq(body.scene:IsShown(), true)
    T.eq(body.scene:GetAlpha(), 1)
    T.eq(body.scene:IsMouseEnabled(), true)
    T.eq(page.Model:IsShown(), false)
    T.eq(page.Hero.Portrait:IsShown(), false)
    T.eq(page.Hero.WaitHint:IsShown(), false)
    T.eq(body.actor._log.unit, { "nameplate1:8" }) -- no new body
    T.eq(body.actor._log.undress, 1)
    T.eq(body.actor._log.tryOn, DRESSED)
    -- renders leave it alone
    page:Render()
    page:Render()
    w.RunTimers()
    T.eq(body.actor._log.undress, 1)
    -- drag and wheel on the scene that shows
    T.truthy(body.scene:GetScript("OnMouseWheel") and body.scene:GetScript("OnMouseDown"), "drag and wheel")
    page.Hero.ModelArea:SetSize(200, 200)
    body.scene:GetScript("OnMouseWheel")(body.scene, 1)
    T.eq(body.scene.zoom, 0.1)
    -- another member: the body goes back to the pool, hidden again
    w.ns.UI.ShowMember(w.ns.Roster.Find("Ran Fred"))
    T.truthy(rawget(body.scene, "_parent") == w.env.UIParent, "back on the screen, hidden")
    T.eq(body.scene:GetAlpha(), 0)
    T.eq(body.scene:IsMouseEnabled(), false)
    T.eq(page.Model:IsShown(), true)
    -- a second woman of that race takes the same body, dressed in her items
    w.ns.GuildData().gear["zu lu"].race = 8
    w.ns.UI.ShowMember(w.ns.Roster.Find("Zu Lu"))
    w.RunTimers()
    T.eq(body.actor._log.undress, 2)
    T.truthy(rawget(body.scene, "_parent") == page.Hero.ModelArea, "on the page again")
    T.eq(w.errors, {})
  end)

  T.it("hides a ready body in the pool and shows it on the page, the page's drag on it once", function()
    local w, sexes = World(2)
    sexes.nameplate1 = 3
    w.Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
    local first = w.ns.ModelPool.Get(4, 3)
    T.eq(first.scene:IsShown(), true) -- shown while the body loads
    w.RunTimers()
    T.eq(first.scene:IsShown(), false)
    local body = w.ns.ModelPool.Get(8, 3)
    T.eq(body.ready, true)
    T.eq(body.scene:IsShown(), false)
    -- on the page: shown, the template's OnUpdate with the page's drag hooked onto it
    sexes.nameplate1 = nil
    w.env.CommunitiesFrame:Show()
    w.ns.UI.ShowMember(w.ns.Roster.Find("Au Tsch"))
    w.RunTimers()
    T.eq(body.scene:IsShown(), true)
    local update = body.scene:GetScript("OnUpdate")
    rawset(body.scene, "_updates", 0)
    body.scene.dragX, body.scene.dragYaw, body.scene.yaw = 0, 0, 0
    w.env.GetCursorPosition = function() return 100, 0 end
    update(body.scene, 0.01)
    T.eq(rawget(body.scene, "_updates"), 1)
    T.truthy(body.scene.yaw ~= 0, "the page's drag turns the actor")
    body.scene.dragX = nil
    -- back to the pool: hidden; on the page once more: shown, the drag not hooked twice
    w.ns.UI.ShowMember(w.ns.Roster.Find("Ran Fred"))
    T.eq(body.scene:IsShown(), false)
    w.ns.UI.ShowMember(w.ns.Roster.Find("Au Tsch"))
    w.RunTimers()
    T.eq(body.scene:IsShown(), true)
    T.truthy(body.scene:GetScript("OnUpdate") == update, "the same script")
    T.eq(w.errors, {})
  end)

  T.it("/guildy cpu measures the game's number per phase and puts every hidden frame back", function()
    local w, sexes = World(2)
    sexes.nameplate1 = 3
    w.Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
    w.RunTimers()
    local body = w.ns.ModelPool.Get(8, 3)
    body.scene:Show() -- a parked body that shows (as before the pool hid them)
    local lines = {}
    rawset(w.env.DEFAULT_CHAT_FRAME, "AddMessage", function(_, text) lines[#lines + 1] = text end)
    -- no profiler on this client: says so
    w.env.SlashCmdList.GUILDY("cpu")
    T.truthy(lines[#lines]:find("no addon profiler", 1, true), lines[#lines])
    -- the game charges 0.3 ms a frame while bodies are parked, 0.1 without
    w.env.Enum = w.env.Enum or {}
    w.env.Enum.AddOnProfilerMetric = { LastTime = 3 }
    w.env.C_AddOnProfiler = { GetAddOnMetric = function(_, metric)
      T.eq(metric, 3)
      return body.scene:IsShown() and 0.3 or 0.1
    end }
    local named = w.env.CreateFrame("Frame", "GuildyProbeTestFrame", w.env.UIParent)
    named:Show()
    -- a forbidden frame of the game (the auras' cooldowns): even GetName raises an error
    local forbidden = w.env.CreateFrame("Cooldown")
    rawset(forbidden, "GetName", function() error("Attempt to access forbidden object") end)
    local list = { forbidden, named }
    w.env.EnumerateFrames = function(after)
      if after == nil then return list[1] end
      for i, f in ipairs(list) do if f == after then return list[i + 1] end end
    end
    w.env.SlashCmdList.GUILDY("cpu")
    local runner = w.ns.CpuProbe.Runner()
    for i = 1, 3 do
      local update = runner:GetScript("OnUpdate")
      if i == 2 then T.eq(body.scene:IsShown(), false) end
      if i == 3 then T.eq(named:IsShown(), false) end
      for _ = 1, 11 do update(runner, 0.5) end
    end
    T.eq(runner:GetScript("OnUpdate"), nil)
    T.eq(body.scene:IsShown(), true)
    T.eq(named:IsShown(), true)
    local report = table.concat(lines, "\n")
    T.truthy(report:find("as it is%s+0%.300 ms"), report)
    T.truthy(report:find("pool bodies hidden%s+0%.100 ms"), report)
    T.truthy(report:find("GuildyProbeTestFrame", 1, true), report)
    T.eq(w.errors, {})
  end)

  T.it("shows the portrait and a hint by the member's sex without donor or pooled body", function()
    local w = World(2)
    local L = w.ns.L
    w.env.CommunitiesFrame:Show()
    w.ns.UI.ShowMember(w.ns.Roster.Find("Au Tsch"))
    local page = w.ns.UI.MemberPage()
    T.eq(page.Hero.Portrait:IsShown(), true)
    T.eq(page.Hero.WaitHint:IsShown(), true)
    T.eq(page.Hero.WaitHint:GetText(), L.MODEL_WAIT_FEMALE)
    -- the own character next: no hint
    w.ns.UI.ShowMember(w.ns.Roster.Find("Ran Fred"))
    T.eq(page.Hero.WaitHint:IsShown(), false)
    -- no stored items: the gear box explains, no hint
    w.ns.GuildData().gear["makira farron"].items = {}
    w.ns.UI.ShowMember(w.ns.Roster.Find("Makira Farron"))
    T.eq(page.Hero.Portrait:IsShown(), true)
    T.eq(page.Hero.WaitHint:IsShown(), false)
    T.eq(w.errors, {})
    -- a woman looking at a man
    local w2 = World(3)
    w2.env.CommunitiesFrame:Show()
    w2.ns.UI.ShowMember(w2.ns.Roster.Find("Bo Ris"))
    local page2 = w2.ns.UI.MemberPage()
    T.eq(page2.Hero.Portrait:IsShown(), true)
    T.eq(page2.Hero.WaitHint:GetText(), w2.ns.L.MODEL_WAIT_MALE)
    T.eq(page2.Hero.WaitHint:IsShown(), true)
    T.eq(w2.errors, {})
  end)

  T.it("skips a secret sex and builds nothing in combat", function()
    local w, sexes = World(2)
    sexes.nameplate1 = w.SECRET
    w.Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
    w.RunTimers()
    T.eq(Bodies(w), {})
    sexes.nameplate1 = 3
    w.env.InCombatLockdown = function() return true end
    w.Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
    w.RunTimers()
    T.eq(Bodies(w), {})
    w.env.InCombatLockdown = function() return false end
    w.Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
    w.RunTimers()
    T.eq(#Bodies(w), 3)
    T.eq(w.errors, {})
  end)

  T.it("fills the pool from a brief mouseover while the page waits, and the figure shows", function()
    local w, sexes = World(2)
    w.env.CommunitiesFrame:Show()
    w.ns.UI.ShowMember(w.ns.Roster.Find("Au Tsch"))
    local page = w.ns.UI.MemberPage()
    T.eq(page.Hero.Portrait:IsShown(), true)
    sexes.mouseover = 3
    w.Fire("UPDATE_MOUSEOVER_UNIT")
    sexes.mouseover = nil -- gone before any timer runs: the body was built in the event itself
    w.RunTimers()
    T.truthy(w.ns.ModelPool.Get(8, 3) ~= nil, "a body for her")
    T.eq(page.Hero.Portrait:IsShown(), false)
    T.eq(page.Hero.WaitHint:IsShown(), false)
    -- she is gone, the page opens anew on her: the pooled body
    w.ns.UI.ShowMember(w.ns.Roster.Find("Ran Fred"))
    w.ns.UI.ShowMember(w.ns.Roster.Find("Au Tsch"))
    w.RunTimers()
    local body = w.ns.ModelPool.Get(8, 3)
    T.eq(body.scene:IsShown(), true)
    T.truthy(rawget(body.scene, "_parent") == page.Hero.ModelArea, "on the page")
    T.eq(body.actor._log.tryOn[#body.actor._log.tryOn], DRESSED[2])
    T.eq(w.errors, {})
  end)

  T.it("walks no roster and seeks no donor for player units in sight once every body is built", function()
    local w, sexes = World(2)
    sexes.nameplate1 = 3
    w.Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
    w.RunTimers()
    T.eq(Bodies(w), { "4:3", "7:3", "8:3" })
    local n = Count(w)
    for i = 1, 5 do
      w.Fire("NAME_PLATE_UNIT_ADDED", "nameplate" .. i)
      w.Fire("UPDATE_MOUSEOVER_UNIT")
      w.RunTimers()
    end
    T.eq(n, { members = 0, donors = 0 })
    T.eq(w.errors, {})
  end)

  T.it("watches player units only while members' gear needs a body, and again when new gear does", function()
    local w, sexes = World(3) -- a woman views: only the man (race 3) needs a body
    local gear = w.ns.GuildData().gear
    gear["bo ris"] = nil
    w.ns.Fire("GEAR", "bo ris")
    local n = Count(w)
    sexes.nameplate1 = 2
    w.Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
    w.RunTimers()
    T.eq(n, { members = 0, donors = 0 })
    T.eq(Bodies(w), {})
    gear["bo ris"] = { ts = w.ns.Now(), src = "seen", race = 3, sex = 2, items = Items() }
    w.ns.Fire("GEAR", "bo ris")
    w.Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
    w.RunTimers()
    T.eq(Bodies(w), { "3:2" })
    T.eq(w.errors, {})
  end)

  T.it("builds a body only from a player unit whose model is ready", function()
    local w, sexes = World(2)
    local ready = false
    w.env.IsUnitModelReadyForUI = function(unit) return unit == "player" or ready end
    sexes.nameplate1 = 3
    w.Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
    w.RunTimers()
    T.eq(Bodies(w), {})
    ready = true
    w.Fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
    w.RunTimers()
    T.eq(Bodies(w), { "4:3", "7:3", "8:3" })
    T.eq(w.errors, {})
  end)

  T.it("tells which bodies the pool holds", function()
    local w, sexes = World(2)
    local printed = {}
    w.ns.Print = function(text) printed[#printed + 1] = tostring(text) end
    w.env.SlashCmdList.GUILDY("modeltest pool")
    T.truthy(table.concat(printed, "\n"):find("modeltest pool: empty", 1, true), table.concat(printed, "\n"))
    sexes.target = 3
    w.Fire("PLAYER_TARGET_CHANGED")
    w.RunTimers()
    printed = {}
    w.env.SlashCmdList.GUILDY("modeltest pool")
    local all = table.concat(printed, "\n")
    T.truthy(all:find("modeltest pool: race 8 (Troll), sex 3", 1, true), all)
    T.truthy(all:find("modeltest pool: race 4 (NightElf), sex 3", 1, true), all)
    T.eq(w.errors, {})
  end)
end)

T.describe("The background behind the model", function()
  -- the atlases the client knows: name -> info
  local function Atlases(known)
    local saved = env.C_Texture
    env.C_Texture = { GetAtlasInfo = function(name) return known[name] end }
    return function() env.C_Texture = saved end
  end
  local function Info() return { width = 400, height = 300, file = 4242, leftTexCoord = 0, rightTexCoord = 0.5, topTexCoord = 0, bottomTexCoord = 1 } end
  local function Open()
    ns.GuildData().gear["au tsch"] = { ts = ns.Now(), src = "seen", race = 8, sex = 3, items = {} }
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    return ns.UI.MemberPage().Hero
  end

  T.it("takes the race atlas when the client has one", function()
    local back = Atlases({ ["dressingroom-background-troll"] = Info(), ["dressingroom-background-rogue"] = Info() })
    local hero = Open()
    T.eq(hero.Background.source, "race atlas")
    T.eq(hero.Background.name, "dressingroom-background-troll")
    T.eq(hero.BgPieces[1]:IsShown(), true)
    T.eq(hero.BgShade:IsShown(), true)
    back()
    T.eq(errors, {})
  end)

  T.it("takes the race's four tiles, else the class atlas, else the dark fill", function()
    local back = Atlases({ ["dressingroom-background-rogue"] = Info() })
    local hero = ns.UI.MemberPage().Hero
    rawset(hero.BgPieces[1], "SetTexture", function() return true end)
    hero = Open()
    T.eq(hero.Background.source, "race tiles")
    -- the classic art fades to black in its lowest 64 rows (seen in game): never drawn, so no dark band
    local coords
    rawset(hero.BgPieces[3], "SetTexCoord", function(_, ...) coords = { ... } end)
    hero.ModelArea:SetSize(375, 480)
    ns.UI.MemberPage().bgKey = nil
    ns.UI.MemberPage():RenderBackground(ns.Roster.Find("Au Tsch"))
    for i = 1, 4 do T.eq(hero.BgPieces[i]:IsShown(), true) end -- an area of the picture's shape shows every tile
    T.truthy(coords and coords[4] <= 0.5 + 1e-6, "bottom tiles cut at row 320: " .. tostring(coords and coords[4]))
    rawset(hero.BgPieces[3], "SetTexCoord", nil)
    rawset(hero.BgPieces[1], "SetTexture", nil)
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    T.eq(hero.Background.source, "class atlas")
    T.eq(hero.Background.name, "dressingroom-background-rogue")
    T.eq(hero.BgPieces[1]:IsShown(), true)
    T.eq(hero.BgPieces[2]:IsShown(), false)
    back()
    back = Atlases({})
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    T.eq(hero.Background.source, nil)
    for i = 1, 4 do T.eq(hero.BgPieces[i]:IsShown(), false) end
    T.eq(hero.BgShade:IsShown(), false)
    back()
    T.eq(errors, {})
  end)

  T.it("fills the model area, cropped to keep the picture's shape", function()
    local back = Atlases({ ["dressingroom-background-troll"] = Info() })
    local hero = Open()
    local piece = hero.BgPieces[1]
    local coords
    rawset(piece, "SetTexCoord", function(_, ...) coords = { ... } end)
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    -- a 400x300 picture: its middle part of the area's shape, in the atlas's left half
    local w, h = hero.ModelArea:GetWidth(), hero.ModelArea:GetHeight()
    local s = math.max(w / 400, h / 300)
    local vw, vh = w / s, h / s
    local want = { (400 - vw) / 2 / 400 * 0.5, (400 + vw) / 2 / 400 * 0.5, (300 - vh) / 2 / 300, (300 + vh) / 2 / 300 }
    for i = 1, 4 do T.truthy(math.abs(coords[i] - want[i]) < 1e-9, table.concat(coords, " ") .. " vs " .. table.concat(want, " ")) end
    T.truthy(vw < 400 or vh < 300, "cropped on one side")
    rawset(piece, "SetTexCoord", nil)
    back()
    T.eq(errors, {})
  end)

  T.it("fills the model area again after the window grew, with the race's tiles", function()
    local back = Atlases({})
    local page = ns.UI.MemberPage()
    local hero = page.Hero
    local coords = {}
    rawset(hero.BgPieces[1], "SetTexture", function() return true end)
    for i = 1, 4 do
      rawset(hero.BgPieces[i], "SetTexCoord", function(_, ...) coords[i] = { ... } end)
      rawset(hero.BgPieces[i], "SetPoint", function(self, ...) rawset(self, "at", { ... }) end)
    end
    -- as in the client during a size change: a width that only follows from anchors is not known yet
    -- (0); a width the page set itself is
    local area = hero.ModelArea
    local oldW = rawget(area, "_w")
    local pageW, pageH = page:GetWidth(), page:GetHeight()
    rawset(area, "_w", 0)
    page:SetSize(1108, 518)
    Open()
    local smallH = area:GetHeight()
    page:SetSize(1850, 980)
    local renders, Render = 0, page.Render
    rawset(page, "Render", function(...) renders = renders + 1 return Render(...) end)
    page:GetScript("OnSizeChanged")(page, 1850, 980)
    page:GetScript("OnSizeChanged")(page, 1850, 980)
    RunTimers()
    rawset(page, "Render", Render)
    T.eq(renders, 1, "a burst of size changes gives one render")
    local w, h = area:GetWidth(), area:GetHeight()
    T.eq(w, hero:GetWidth() - 18, "the model area spans the card between its insets")
    T.truthy(h > smallH, "the model area grew: " .. smallH .. " to " .. h)
    local shown, covered = 0, 0
    for i = 1, 4 do
      local piece = hero.BgPieces[i]
      if piece:IsShown() then
        shown = shown + 1
        for _, c in ipairs(coords[i]) do T.truthy(c >= -1e-9 and c <= 1 + 1e-9, "piece " .. i .. " tex coord " .. c) end
        local at = rawget(piece, "at")
        T.truthy(at[2] == area and at[4] >= -1e-6 and at[4] + piece:GetWidth() <= w + 1e-6
          and -at[5] >= -1e-6 and -at[5] + piece:GetHeight() <= h + 1e-6, "piece " .. i .. " inside the area")
        covered = covered + piece:GetWidth() * piece:GetHeight()
      end
    end
    T.truthy(shown > 0, "pieces shown")
    T.truthy(math.abs(covered - w * h) < 1e-3, "the pieces cover the area: " .. covered .. " of " .. w * h)
    T.eq(hero.BgShade:IsShown(), true)
    rawset(area, "_w", oldW)
    page:SetSize(pageW, pageH)
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    for i = 1, 4 do
      rawset(hero.BgPieces[i], "SetTexCoord", nil)
      rawset(hero.BgPieces[i], "SetPoint", nil)
    end
    rawset(hero.BgPieces[1], "SetTexture", nil)
    back()
    T.eq(errors, {})
  end)

  T.it("tells per race and class which background the client has", function()
    local back = Atlases({ ["dressingroom-background-druid"] = Info() })
    local printed, print = {}, ns.Print
    ns.Print = function(text) printed[#printed + 1] = tostring(text) end
    env.SlashCmdList.GUILDY("modeltest bg")
    ns.Print = print
    local all = table.concat(printed, "\n")
    T.truthy(all:find("modeltest bg: Troll", 1, true), all)
    T.truthy(all:find("modeltest bg: DRUID: class atlas yes", 1, true), all)
    back()
    T.eq(errors, {})
  end)
end)

T.describe("The hero card and the column on the character page", function()
  local L = ns.L
  -- records anchors and justification of a widget (the stubs keep neither)
  local function Spy(obj)
    rawset(obj, "SetPoint", function(self, ...) rawset(self, "at", { ... }) end)
    rawset(obj, "ClearAllPoints", function(self) rawset(self, "at", nil) end)
    rawset(obj, "SetJustifyH", function(self, j) rawset(self, "justify", j) end)
  end
  local function Unspy(obj)
    for _, key in ipairs({ "SetPoint", "ClearAllPoints", "SetJustifyH" }) do rawset(obj, key, nil) end
  end

  T.it("centres the name and the identity lines on the card", function()
    local page = ns.UI.MemberPage()
    local hero = page.Hero
    local lines = { hero.Name, hero.Ident, hero.Where }
    for _, text in ipairs(lines) do Spy(text) end
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    -- the name under the gold frame's bottom (its outset counts), the lines below on the card's top
    local at = rawget(hero.Name, "at")
    T.truthy(at and at[1] == "TOP" and at[2] == hero.ModelFrame and at[3] == "BOTTOM" and at[4] == 0, "the name under the frame")
    for i, text in ipairs(lines) do
      T.eq(rawget(text, "justify"), "CENTER")
      at = rawget(text, "at")
      if i > 1 then
        T.truthy(at and at[1] == "TOP" and at[2] == hero and at[3] == "TOP" and at[4] == 0, "line " .. i .. " on the card's axis")
      end
      Unspy(text)
    end
    T.eq(errors, {})
  end)

  T.it("leaves 10 to 12 px of air between the gold frame and the name", function()
    local page = ns.UI.MemberPage()
    local hero = page.Hero
    Spy(hero.Name)
    page:SetSize(1130 - 22, 560 - 42)
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    local at = rawget(hero.Name, "at")
    T.truthy(at and at[5] <= -10 and at[5] >= -12, "gap under the frame: " .. tostring(at and at[5]))
    -- the layout agrees: the name starts that far under the frame's outer bottom edge
    local fit = hero.layout
    local frameBottom = 9 + fit.model + 4
    T.truthy(fit.name - frameBottom >= 10 and fit.name - frameBottom <= 12, ("name at %s, frame ends at %d"):format(tostring(fit.name), frameBottom))
    Unspy(hero.Name)
    page:SetSize(100, 100)
    T.eq(errors, {})
  end)

  T.it("lists the facts as label and value, each only with a value", function()
    local hero = ns.UI.MemberPage().Hero
    local makira = ns.Roster.Find("Makira Farron") -- offline
    makira.joinedDay = ns.Tenure.Day(ns.Now()) - 400
    ns.UI.ShowMember(makira)
    T.eq(hero.Facts.since:IsShown(), true)
    T.eq(hero.Facts.since.Label:GetText(), L.MEMBER_SINCE)
    T.eq(hero.Facts.since.Value:GetText(), ns.Roster.TenureText(makira, true))
    T.eq(hero.Facts.last:IsShown(), true)
    T.eq(hero.Facts.last.Label:GetText(), L.LAST_ONLINE)
    T.eq(hero.Facts.last.Value:GetText(), ns.Roster.LastOnlineText(makira))
    T.eq(hero.Facts.guildy:IsShown(), false)
    T.truthy(not hero.Where:GetText():find(ns.Roster.LastOnlineText(makira), 1, true), "offline: nothing about it in the identity")
    makira.joinedDay = nil
    local au = ns.Roster.Find("Au Tsch") -- online, no join date
    au.joinedDay = nil
    ns.UI.ShowMember(au)
    T.eq(hero.Facts.since:IsShown(), false)
    T.eq(hero.Facts.last:IsShown(), false)
    T.truthy(hero.Where:GetText():find(L.ONLINE, 1, true), "online in the identity line")
    T.eq(errors, {})
  end)

  T.it("shows each note under its own heading, an empty one not at all", function()
    local hero = ns.UI.MemberPage().Hero
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch")) -- a note, no officer note
    T.eq(hero.NoteBlocks.note:IsShown(), true)
    T.eq(hero.NoteBlocks.note.Heading:GetText(), L.NOTE)
    T.eq(hero.NoteBlocks.note.Text:GetText(), "Kürsch")
    T.eq(hero.NoteBlocks.officer:IsShown(), false)
    ns.UI.ShowMember(ns.Roster.Find("Ran Fred")) -- neither
    T.eq(hero.NoteBlocks.note:IsShown(), false)
    T.eq(hero.NoteBlocks.officer:IsShown(), false)
    T.eq(errors, {})
  end)

  T.it("anchors the buttons and the officer row to the card's bottom", function()
    local hero = ns.UI.MemberPage().Hero
    local parts = { hero.Whisper, hero.Invite, hero.Remove, hero.OfficerLabel }
    for _, part in ipairs(parts) do Spy(part) end
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    local function At(part) return rawget(part, "at") or {} end
    local function Anchored(part, point, relative)
      local at = At(part)
      return at[1] == point and at[2] == hero and (relative == nil or at[3] == relative)
    end
    T.truthy(Anchored(hero.Whisper, "BOTTOMRIGHT", "BOTTOM"), "whisper on the card's bottom")
    T.truthy(Anchored(hero.Invite, "BOTTOMLEFT", "BOTTOM"), "invite on the card's bottom")
    T.truthy(Anchored(hero.Remove, "BOTTOMRIGHT", "BOTTOMRIGHT"), "remove at the bottom right")
    T.truthy(Anchored(hero.OfficerLabel, "BOTTOMLEFT"), "the officer label at the bottom left")
    T.truthy(At(hero.Whisper)[5] > At(hero.Remove)[5], "the officer row under the buttons")
    T.eq(hero.OfficerRule:IsShown(), true)
    for _, part in ipairs(parts) do Unspy(part) end
    T.eq(errors, {})
  end)

  T.it("fits the hero card in the smallest window with the longest texts, in German and Russian", function()
    for _, language in ipairs({ "deDE", "ruRU" }) do
      local w = dofile(T.testsDir .. "/wow.lua")(T, {
        roster = {
          { "Ran-Fred", "Offizier", 1, 16, "Druide", "Sturmwind", "", "", true, 0, "DRUID", nil, nil, false, nil, nil, "Player-1-01" },
          { "Makira-Farron", "Ehrenwerte Ält", 1, 60, "Paladin", "Die Höhlen des Wehklagens, Brachland",
            "Twink von Ranfred, Schneiderin", "Raidlead Mo und Mi, Ersatzheiler", false, 0, "PALADIN", nil, nil, false,
            nil, nil, "Player-1-02" },
        },
        setup = function(e)
          e.GuildyDB = { settings = { language = language } }
          e.GetPlayerInfoByGUID = function()
            return "PALADIN", "Paladin", language == "ruRU" and "Высшая эльфийка Ночного Колодца" or "Himmelsgeborene des Ordens", "NightElf", 3
          end
        end })
      w.Fire("ADDON_LOADED", "Guildy")
      w.Fire("PLAYER_LOGIN")
      w.Fire("GUILD_ROSTER_UPDATE")
      w.RunTimers()
      w.env.CommunitiesFrame:Show()
      local m = w.ns.Roster.Find("Makira Farron")
      m.joinedDay, m.joinedExact = w.ns.Tenure.Day(w.ns.Now()) - 700, false
      w.ns.UI.ShowMember(m)
      local page = w.ns.UI.MemberPage()
      page:SetSize(1130 - 22, 560 - 42)
      page:Render()
      local hero = page.Hero
      local fit = hero.layout
      T.eq(hero:GetHeight(), 560 - 42 - 30)
      T.truthy(hero.Facts.since:IsShown() and hero.Facts.last:IsShown(), language .. ": both facts")
      T.truthy(hero.NoteBlocks.note:IsShown() and hero.NoteBlocks.officer:IsShown(), language .. ": both notes")
      T.truthy(fit.content <= fit.buttons - 6, ("%s: content ends at %d, the buttons start at %d"):format(language, fit.content, fit.buttons))
      T.truthy(fit.model >= 140, language .. ": model area " .. fit.model)
      T.truthy(fit.model <= math.floor(hero:GetHeight() * 0.6), language .. ": model area at most 60 % " .. fit.model)
      T.eq(hero.ModelArea:GetHeight(), fit.model)
      T.eq(w.errors, {})
    end
  end)

  T.it("offers Edit notes on the page, says why Blizzard's panel can't open, and lists offline members", function()
    local cvars = {}
    local w = dofile(T.testsDir .. "/wow.lua")(T, {
      setup = function(e) e.SetCVar = function(name, value) cvars[name] = value end end })
    -- set before Blizzard_Communities loads: Blizzard's roster then lists offline members too
    T.eq(cvars.communitiesShowOffline, "1")
    w.Fire("ADDON_LOADED", "Guildy")
    w.Fire("PLAYER_LOGIN")
    w.Fire("GUILD_ROSTER_UPDATE")
    w.RunTimers()
    w.env.CommunitiesFrame:Show()
    local m
    for _, member in ipairs(w.ns.Roster.Members() or {}) do
      if member.guid and member ~= w.ns.Roster.Me() then m = member break end
    end
    T.truthy(m, "a member with a GUID")
    w.ns.UI.ShowMember(m)
    local hero = w.ns.UI.MemberPage().Hero
    T.truthy(hero.Notes:IsShown(), "Edit notes on the page")
    T.truthy(hero.OfficerRule:IsShown(), "under the hairline")
    T.truthy(not hero.OfficerLabel:IsShown(), "in place of the Officers label")
    -- no pick lay over the button (Blizzard's window shows no guild here): the click says why
    w.calls.texts = {}
    hero.Notes:GetScript("OnClick")(hero.Notes, "LeftButton")
    local said = table.concat(w.calls.texts, " | ")
    w.calls.texts = nil
    T.truthy(said:find(w.ns.L.NOTES_SELECT_GUILD, 1, true), "told: " .. said)
    -- /guildy notedebug with the taint lines
    w.env.issecurevariable = function() return false, "Guildy" end
    local lines = w.ns.UI.Notes.Debug()
    T.truthy(table.concat(lines, " "):find("tainted by Guildy", 1, true), "taint line")
    T.eq(w.errors, {})
  end)

  T.it("gives the professions only their rows and the upgrades the rest of the column", function()
    local page = ns.UI.MemberPage()
    page:SetSize(1130 - 22, 560 - 42)
    ns.UI.ShowMember(ns.Roster.Find("Au Tsch"))
    local profs, upgrades, family = page.Profs, page.Upgrades, page.Family
    local n = 0
    for _, row in ipairs(profs.Rows) do if row:IsShown() then n = n + 1 end end
    T.truthy(n > 0, "Au has professions")
    T.eq(profs:GetHeight(), 34 + n * 18)
    T.eq(profs.Rows[1]:GetHeight(), 18)
    local areaH = 560 - 42 - 30 - 78 - 8
    T.eq(family:GetHeight() + upgrades:GetHeight() + profs:GetHeight() + 2 * 8, areaH)
    local shown = 0
    for _, row in ipairs(upgrades.Rows) do if row:IsShown() then shown = shown + 1 end end
    T.truthy(30 + shown * 42 <= upgrades:GetHeight(), "the upgrade rows inside their box")
    page:SetSize(100, 100)
    T.eq(errors, {})
  end)
end)
