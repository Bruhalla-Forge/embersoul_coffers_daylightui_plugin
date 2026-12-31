-- EmberSoul Coffers
-- Copyright (C) 2026 ExGadris
--
-- This program is free software: you can redistribute it and/or modify it
-- under the terms of the GNU General Public License as published by the Free
-- Software Foundation, either version 3 of the License, or (at your option)
-- any later version.
--
-- This program is distributed in the hope that it will be useful, but WITHOUT
-- ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
-- FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for
-- more details.
--
-- You should have received a copy of the GNU General Public License along
-- with this program (the LICENSE file). If not, see
-- <https://www.gnu.org/licenses/>.
--
-- Core: the pieces every other file uses.
--   * Start-up: registers with DaylightUI and works out whether we run at all
--     (ns.idle).
--   * ns.Print, the only way we write to chat.
--   * The event hub (ns.On / ns.Off) and our own signals (ns.Fire / ns.Listen).
--   * The fail-safe. ns.Part is one switchable piece of the plugin: an error in
--     it turns off that piece only. Everything else runs through ns.Guard: a
--     handler that keeps failing is dropped and the rest carries on.
--   * Settings (ns.Opt / ns.SetOpt), secret-value checks, the combat queue,
--     timers, work spread over frames, slash commands and the probe.

local ADDON, ns = ...

ns.ADDON = ADDON
ns.TITLE = "EmberSoul Coffers"
ns.MODULE = "EmberSoulCoffers"   -- our settings module in DaylightUI's profiles
ns.OLD_ADDON = "EmberSoul_Coffers"
ns.version = (C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(ADDON, "Version")) or "?"
ns.dead = false        -- true once the whole plugin was turned off for the session
ns.deadReason = nil
-- Why we do nothing, or nil when we run: "nodui" (DaylightUI missing, too old, or
-- it failed to take us), "off" (DaylightUI refused us and said so in chat) or
-- "old" (the old EmberSoul Coffers is loaded).
ns.idle = nil
ns.idleWhy = nil       -- the same as a sentence for the player

-- Module tables are made here, so any file can keep a local reference at load
-- time. Files add fields to these tables and never replace them.
for _, name in ipairs({ "Data", "Import", "Inv", "Prices", "Disenchant", "Recipes", "Cost", "Rules",
                        "Ledger", "Mail", "Shopping", "Charts", "Tooltip", "Sell", "Auctions", "Buy",
                        "RulesTab", "ShopTab", "Pane", "D", "Probe", "Window", "Maths", "Archive", "LedgerPage",
                        "Goal", "Kit", "Todo", "Side" }) do
    ns[name] = ns[name] or {}
end

-- Every setting and its default. They are saved in the player's DaylightUI
-- profile, in the module Options.lua registers.
ns.DEFAULTS = {
    tooltip = { on = true, advice = true, reason = true, ifSold = true, perDay = true, disenchant = true, materials = true,
                who = true, deposit = true, usedIn = true, usual = true, scan = true },   -- disenchant: also whether that is suggested
    advisor = { mode = "pct", pct = 20, fixed = 5000 },   -- how much the auction house must beat a vendor by
    alerts = { undercut = true, vendor = true },
    ah = { rules = true, shopping = true, buyInfo = true, scanAge = true, askLow = true, deals = 70 },   -- askLow: a second click for a low price; deals: % of the usual price, while DaylightUI has no Deal price
    side = { on = true, open = true, buy = "shopping", sell = "price", auctions = "today", days = 30 },   -- the window beside the auction house, and its view for each tab
    shop = { group = "where" },   -- "where" | "recipe" | "none"
    pane = { on = true, folded = false },
    ledger = { on = true, group = true, least = 0 },   -- group: loot, vendor sales and expenses that belong together on one line; least: hide smaller amounts, in copper
    open = { minimap = true, auction = true, bags = true, angle = 215 },   -- ways to open the window; angle: the minimap button's place
    make = { losses = true, now = false, busy = false, prices = "newest" },   -- filters on the What to make page; losses: hide what loses money; prices: "newest" (as DaylightUI's profession window) | "usual"
    view = { days = 14, ledger = "list", by = "day", prices = 30 },   -- days: the range Overview and Ledger share, 0 for all time
    todo = { undercut = true, expired = true, ending = true, ended = true, mail = true, scan = true, craft = true, deal = true,
             hours = 1, age = 2, unit = "days" },   -- what shows under "What to do now"; hours: ending soon; age and unit: old prices
    scanColor = { new = { 0.55, 0.85, 0.55 }, old = { 0.95, 0.55, 0.22 } },   -- the time since the last full scan: new right after one, old once prices are old (todo.age), mixed between
}

---------------------------------------------------------------------------
-- Chat
---------------------------------------------------------------------------

local PREFIX = "|cffF36A24EmberSoul|r |cff9461C2Coffers|r: "

-- ns.Print("text") or ns.Print("format %s", value). Keep messages short.
function ns.Print(msg, ...)
    if select("#", ...) > 0 then
        msg = string.format(tostring(msg), ...)
    end
    print(PREFIX .. tostring(msg))
end

---------------------------------------------------------------------------
-- Secret values (issecretvalue: FrameScriptDocumentation.lua)
---------------------------------------------------------------------------

function ns.IsSecret(v)
    return issecretvalue(v)
end

-- True if any of the arguments is secret.
function ns.AnySecret(...)
    for i = 1, select("#", ...) do
        if issecretvalue((select(i, ...))) then return true end
    end
    return false
end

---------------------------------------------------------------------------
-- Fail-safe: running our code without letting an error out
---------------------------------------------------------------------------

local MAX_ERRORS = 5     -- a handler is dropped at its fifth error
local tally = setmetatable({}, { __mode = "k" })  -- key (a name or a function) -> errors so far
local reported = {}      -- error text -> true once the game's error handler had it
local errorLog = {}      -- the newest errors, for the probe
local ERROR_LOG_MAX = 10

local function errorText(err)
    if issecretvalue(err) then return "an error with a hidden text" end
    return tostring(err)
end

-- xpcall's handler: runs while the failing call is still on the stack, so an
-- error addon such as BugSack gets the real stack. Each text is passed on once.
local function onError(err)
    local text = errorText(err)
    if not reported[text] then
        reported[text] = true
        pcall(geterrorhandler(), text)
    end
    return text
end

local function logError(label, text)
    errorLog[#errorLog + 1] = tostring(label) .. ": " .. text
    if #errorLog > ERROR_LOG_MAX then table.remove(errorLog, 1) end
end

-- Counts an engine error and, at the limit, says that the handler is dropped.
local function countError(key, label, text)
    logError(label, text)
    local n = (tally[key] or 0) + 1
    tally[key] = n
    if n == MAX_ERRORS then
        ns.Print("'%s' kept failing and is off until you /reload. Last error: %s", tostring(label), text)
    end
end

local function dropped(key)
    return (tally[key] or 0) >= MAX_ERRORS
end

local function finish(key, label, ok, ...)
    if ok then return true, ... end
    countError(key, label, (...))
    return false
end

-- Runs fn(...) once. -> true and its results, or false (failed, or dropped).
-- A restricted call made inside a click still runs inside that click.
local function attempt(key, label, fn, ...)
    if ns.dead or dropped(key) then return false end
    return finish(key, label, xpcall(fn, onError, ...))
end

local function results(ok, ...)
    if ok then return ... end
end

-- key: what the errors are counted under. Handlers sharing a `where` are
-- counted, and dropped, together; without one each function has its own count.
local function guard(fn, where, label)
    local key = where or fn
    label = where or label or "a handler"
    return function(...)
        return results(attempt(key, label, fn, ...))
    end
end

-- Wraps fn for use as a script, hook, event or timer callback of the engine.
-- Code that belongs to a part uses that part's Guard instead.
function ns.Guard(fn, where)
    return guard(fn, where)
end

-- Calls fn(...) now, guarded. Returns what fn returned, or nothing on an error.
function ns.Call(fn, where, ...)
    return results(attempt(where or fn, where or "a call", fn, ...))
end

---------------------------------------------------------------------------
-- Parts
---------------------------------------------------------------------------

local parts, partOrder = {}, {}

-- ns.Part(name, title) -> the part called name, made on first use. title is
-- how chat names it ("the Rules tab").
--   part.off, part.reason     whether and why it is off for this session
--   part.Guard(fn, where)     fn wrapped: does nothing once the part is off,
--                             and an error in it turns the part off
--   part.Finish(where, ok, ...)  the end of a pcall made by hand: its results, or
--                             the part goes off with the error
--   part:AddUndo(fn, noCombat)  a step that gives a piece back when the part
--                             goes off (noCombat: waits for the fight to end)
--   part:OnOff(fn)            fn(reason) runs after the undo steps; at once if
--                             the part is off already
--   part:Disable(reason, quiet)  turns it off. quiet: no chat line.
-- Signal PartOff(name) follows every Disable.
function ns.Part(name, title)
    local part = parts[name]
    if part then return part end
    part = { name = name, title = title or name, off = false }
    parts[name] = part
    partOrder[#partOrder + 1] = part
    local undo, offFns = {}, {}

    function part.Finish(where, ok, ...)
        if ok then return ... end
        local text = errorText((...))
        logError(where, text)
        part:Disable(tostring(where) .. ": " .. text)
    end

    function part.Guard(fn, where)
        where = where or name
        return function(...)
            if part.off or ns.dead then return end
            return part.Finish(where, xpcall(fn, onError, ...))
        end
    end

    function part:AddUndo(fn, noCombat)
        if part.off then
            if noCombat then ns.AfterCombat(fn, nil, name .. " undo", true) else pcall(fn) end
            return
        end
        undo[#undo + 1] = { fn = fn, noCombat = noCombat }
    end

    function part:OnOff(fn)
        if part.off then pcall(fn, part.reason) return end
        offFns[#offFns + 1] = fn
    end

    function part:Disable(reason, quiet)
        if part.off then return end
        part.off = true
        part.reason = tostring(reason or "unknown")
        local steps, after = undo, offFns
        undo, offFns = {}, {}
        for i = #steps, 1, -1 do
            if steps[i].noCombat then
                ns.AfterCombat(steps[i].fn, nil, name .. " undo", true)
            else
                local ok, err = pcall(steps[i].fn)
                if not ok then logError(name .. " undo", errorText(err)) end
            end
        end
        for i = 1, #after do
            local ok, err = pcall(after[i], part.reason)
            if not ok then logError(name .. " off", errorText(err)) end
        end
        if not quiet then
            ns.Print("%s is off until you /reload. Everything else still works. Reason: %s", part.title, part.reason)
        end
        ns.Fire("PartOff", name)
    end

    return part
end

---------------------------------------------------------------------------
-- Hooks on the game's functions
---------------------------------------------------------------------------

-- hooksecurefunc through the fail-safe. target may be nil for a global.
function ns.HookSecure(target, method, fn, where)
    local guarded = guard(fn, where, method)
    if target then
        hooksecurefunc(target, method, guarded)
    else
        hooksecurefunc(method, guarded)
    end
end

-- frame:HookScript through the fail-safe.
function ns.HookScript(frame, script, fn, where)
    frame:HookScript(script, guard(fn, where, script))
end

---------------------------------------------------------------------------
-- Combat queue
---------------------------------------------------------------------------

local combatQueue = {}   -- { fn, key, where, always }
local combatFrame = CreateFrame("Frame")

combatFrame:SetScript("OnEvent", function()
    combatFrame:UnregisterEvent("PLAYER_REGEN_ENABLED")
    local list = combatQueue
    combatQueue = {}
    for i = 1, #list do
        local job = list[i]
        if job.always then
            local ok, err = pcall(job.fn)
            if not ok then logError(job.where or "after combat", errorText(err)) end
        else
            attempt(job.where or job.key or job.fn, job.where or job.key or "after combat", job.fn)
        end
    end
end)

-- Runs fn now if out of combat, else when the fight ends. With a key, a newer
-- job replaces the queued one of the same key. Returns true if it ran now.
-- always (undo steps): it runs even when the whole plugin is off by then.
function ns.AfterCombat(fn, key, where, always)
    if not InCombatLockdown() then
        if always then
            local ok, err = pcall(fn)
            if not ok then logError(where or "after combat", errorText(err)) end
        else
            attempt(where or key or fn, where or key or "after combat", fn)
        end
        return true
    end
    if key then
        for i = 1, #combatQueue do
            if combatQueue[i].key == key then
                combatQueue[i].fn = fn
                return false
            end
        end
    end
    combatQueue[#combatQueue + 1] = { fn = fn, key = key, where = where, always = always }
    combatFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
    return false
end

---------------------------------------------------------------------------
-- Event hub. One frame; an event is registered only while someone listens.
-- Handlers are called fn(event, ...), guarded.
---------------------------------------------------------------------------

local eventFrame = CreateFrame("Frame")
local handlers = {}   -- event -> array of { fn, g }, copied on change so dispatch is safe

eventFrame:SetScript("OnEvent", function(_, event, ...)
    local list = handlers[event]
    if not list then return end
    for i = 1, #list do
        list[i].g(event, ...)
    end
end)

function ns.On(event, fn, where)
    if ns.dead then return false end
    local old = handlers[event]
    local new = {}
    if old then
        for i = 1, #old do
            if old[i].fn == fn then return true end
            new[i] = old[i]
        end
    end
    new[#new + 1] = { fn = fn, g = guard(fn, where, event) }
    handlers[event] = new
    if not old then
        local ok, err = pcall(eventFrame.RegisterEvent, eventFrame, event)
        if not ok then
            handlers[event] = nil
            ns.Print("could not listen to %s (%s).", tostring(event), errorText(err))
            return false
        end
    end
    return true
end

function ns.Off(event, fn)
    local old = handlers[event]
    if not old then return end
    local new = {}
    for i = 1, #old do
        if old[i].fn ~= fn then new[#new + 1] = old[i] end
    end
    if #new == 0 then
        handlers[event] = nil
        eventFrame:UnregisterEvent(event)
    else
        handlers[event] = new
    end
end

-- Runs fn once on the next event, then stops listening.
function ns.Once(event, fn, where)
    local wrapper
    wrapper = function(...)
        ns.Off(event, wrapper)
        fn(...)
    end
    return ns.On(event, wrapper, where)
end

---------------------------------------------------------------------------
-- Our own signals. Listeners are called fn(...) with the payload only, guarded.
---------------------------------------------------------------------------

local listeners = {}   -- signal -> array of { fn, g }

function ns.Listen(signal, fn, where)
    local old = listeners[signal]
    local new = {}
    if old then
        for i = 1, #old do
            if old[i].fn == fn then return end
            new[i] = old[i]
        end
    end
    new[#new + 1] = { fn = fn, g = guard(fn, where, signal) }
    listeners[signal] = new
end

function ns.Unlisten(signal, fn)
    local old = listeners[signal]
    if not old then return end
    local new = {}
    for i = 1, #old do
        if old[i].fn ~= fn then new[#new + 1] = old[i] end
    end
    listeners[signal] = (#new > 0) and new or nil
end

function ns.Fire(signal, ...)
    if ns.dead then return end
    local list = listeners[signal]
    if not list then return end
    for i = 1, #list do
        list[i].g(...)
    end
end

---------------------------------------------------------------------------
-- The whole plugin off for the session. Nothing calls this for an ordinary
-- error: those stop at a part or a handler.
---------------------------------------------------------------------------

function ns.Disable(reason)
    if ns.dead then return end
    for i = #partOrder, 1, -1 do
        partOrder[i]:Disable("the plugin is off", true)
    end
    ns.dead = true
    ns.deadReason = tostring(reason or "unknown")
    eventFrame:UnregisterAllEvents()
    ns.Print("is off until you /reload. Reason: %s", ns.deadReason)
end

---------------------------------------------------------------------------
-- Timers and spread work. All callbacks are guarded.
---------------------------------------------------------------------------

function ns.After(seconds, fn, where)
    C_Timer.After(seconds, guard(fn, where, "timer"))
end

-- Returns a handle with :Cancel().
function ns.NewTimer(seconds, fn, where)
    return C_Timer.NewTimer(seconds, guard(fn, where, "timer"))
end

-- Returns a handle with :Cancel(). iterations nil = forever. Use sparingly.
function ns.NewTicker(seconds, fn, iterations, where)
    return C_Timer.NewTicker(seconds, guard(fn, where, "ticker"), iterations)
end

local debounceTimers = {}
-- Runs fn once, `seconds` after the last call with the same key.
function ns.Debounce(key, seconds, fn, where)
    local old = debounceTimers[key]
    if old then old:Cancel() end
    debounceTimers[key] = C_Timer.NewTimer(seconds, guard(function()
        debounceTimers[key] = nil
        fn()
    end, where or tostring(key)))
end

-- Calls step(i) for i = 1..count, perFrame calls each frame, then done(handle).
-- Returns a handle with :Cancel(). A step that errors is skipped and counted
-- in handle.errors; done still runs, so it can check that number.
function ns.Spread(count, perFrame, step, done, where)
    local handle = { cancelled = false, errors = 0 }
    function handle:Cancel() self.cancelled = true end
    local key, label = where or step, where or "spread work"
    local i = 1
    local function tick()
        if handle.cancelled or ns.dead then return end
        local last = math.min(count, i + perFrame - 1)
        for k = i, last do
            if not attempt(key, label, step, k) then handle.errors = handle.errors + 1 end
            if handle.cancelled then return end
        end
        i = last + 1
        if i > count then
            handle.finished = true
            if done then attempt(done, label, done, handle) end
        else
            C_Timer.After(0, tick)
        end
    end
    C_Timer.After(0, tick)
    return handle
end

-- Like ns.Spread over a table's keys: step(key, value). Keys are collected
-- first, so step may set tbl[key] = nil safely.
function ns.SpreadPairs(tbl, perFrame, step, done, where)
    local keys = {}
    for k in pairs(tbl) do keys[#keys + 1] = k end
    return ns.Spread(#keys, perFrame, function(i)
        local k = keys[i]
        local v = tbl[k]
        if v ~= nil then step(k, v) end
    end, done, where)
end

---------------------------------------------------------------------------
-- Start-up: DaylightUI
---------------------------------------------------------------------------

local function start()
    local DUI = _G.DaylightUI
    local API = type(DUI) == "table" and DUI.API
    if type(API) ~= "table" or type(API.For) ~= "function" or type(DUI.RegisterPlugin) ~= "function" then
        return "nodui", "it needs DaylightUI 3.0.5 or newer. Update DaylightUI to use it."
    end
    ns.DUI, ns.API = DUI, API
    local ok, plugin = pcall(DUI.RegisterPlugin, DUI, ADDON, {
        needs = { 1, 32 },
        color = { 0.95, 0.42, 0.14 },
    })
    if not ok then
        return "nodui", "DaylightUI didn't take the plugin (" .. errorText(plugin) .. ")."
    end
    if type(plugin) == "table" and plugin.off then
        return "off", tostring(plugin.why or "DaylightUI has the plugin switched off.")
    end
    ns.me = API.For(ADDON)
    if C_AddOns.IsAddOnLoaded(ns.OLD_ADDON) then
        return "old", "the old EmberSoul Coffers is still on. Switch it off in the AddOns list, then /reload."
    end
    return nil
end

do
    local ok, idle, why = pcall(start)
    if not ok then idle, why = "nodui", errorText(idle) end
    ns.idle, ns.idleWhy = idle, why
end

---------------------------------------------------------------------------
-- Settings. path is dotted, as in "tooltip.usual".
---------------------------------------------------------------------------

local function defaultOf(path)
    local t = ns.DEFAULTS
    for key in string.gmatch(path, "[^%.]+") do
        if type(t) ~= "table" then return nil end
        t = t[key]
    end
    return t
end

-- What the profile holds. Until DaylightUI has enabled our module it answers a
-- saved false with the default, but a table keeps every false in it: so the
-- table around the setting is read then.
local function savedOpt(path)
    if not ns.me or type(ns.me.Get) ~= "function" then return nil end
    if not ns.API.IsModuleEnabled(ns.MODULE) then
        local parent, key = string.match(path, "^(.+)%.([^%.]+)$")
        local t = parent and ns.me.Get(ns.MODULE, parent)
        if type(t) == "table" then return t[key] end
    end
    return ns.me.Get(ns.MODULE, path)
end

-- The player's setting, or its default. Safe at any time, also while files load.
function ns.Opt(path)
    local v = savedOpt(path)
    if v == nil then v = defaultOf(path) end
    return v
end

-- Saves a setting in the player's profile. False before login. The signal
-- SettingsChanged(path, value) follows, from Options.lua.
function ns.SetOpt(path, value)
    if not ns.me or type(ns.me.Set) ~= "function" then return false end
    return ns.me.Set(ns.MODULE, path, value) == true
end

-- Opens our section of DaylightUI's options. page: "tooltips" | "auctions" |
-- "todo" | "professions" | "window" | "data", or nil for the first one.
function ns.OpenOptions(page)
    local open = ns.API and ns.API.OpenOptions
    local where = page and (ns.MODULE .. "." .. page) or ("plugin:" .. ADDON)
    if type(open) == "function" and open(where) then return true end
    ns.Print("the options can't open right now.")
    return false
end

-- Opens or closes the Coffers window when there is one, else the options.
function ns.ToggleMain()
    if ns.Window and type(ns.Window.Toggle) == "function" then return ns.Window.Toggle() end
    ns.OpenOptions()
end

---------------------------------------------------------------------------
-- Slash commands: /coffers, /cof when no other addon has it, /dui coffers
---------------------------------------------------------------------------

local slashCommands = {}   -- name -> { fn, help }
local slashOrder = {}      -- names in the order they were first registered

-- fn(rest) gets the text after the command's name. A later registration of
-- the same name replaces the earlier one, except for help and probe.
function ns.RegisterSlash(name, fn, help)
    name = string.lower(name)
    if (name == "help" or name == "probe") and slashCommands[name] then return false end
    if not slashCommands[name] then slashOrder[#slashOrder + 1] = name end
    slashCommands[name] = { fn = fn, help = help }
    return true
end

local function slashHelp()
    ns.Print("Commands:")
    for _, name in ipairs(slashOrder) do
        ns.Print("  /coffers %s - %s", name, slashCommands[name].help or "")
    end
end

local function runSlash(msg)
    local cmd, rest = string.match(msg or "", "^%s*(%S*)%s*(.-)%s*$")
    cmd = string.lower(cmd or "")
    -- help and probe work whatever state we are in, so they can be pasted back.
    if cmd == "help" or cmd == "probe" then return slashCommands[cmd].fn(rest) end
    if ns.idle then return ns.Print("does nothing right now: %s", ns.idleWhy or ns.idle) end
    if ns.dead then return ns.Print("is off until you /reload (%s).", ns.deadReason or "?") end
    if cmd == "" then return ns.Call(ns.ToggleMain, "slash") end
    local c = slashCommands[cmd]
    if not c then
        ns.Print("unknown command '%s'.", cmd)
        return slashHelp()
    end
    ns.Call(c.fn, "slash " .. cmd, rest)
end

-- Whether another addon answers to a command ("/COF"). Commands move from
-- SlashCmdList to hash_SlashCmdList once chat has read them.
local function slashTaken(word)
    if type(hash_SlashCmdList) == "table" and hash_SlashCmdList[word] then return true end
    for name in pairs(SlashCmdList) do
        local i = 1
        local tag = _G["SLASH_" .. tostring(name) .. i]
        while type(tag) == "string" do
            if string.upper(tag) == word then return true end
            i = i + 1
            tag = _G["SLASH_" .. tostring(name) .. i]
        end
    end
    return false
end

-- At login, when every addon that loads by itself has registered its own. The
-- old addon keeps /coffers while it is on.
ns.Once("PLAYER_LOGIN", function()
    if ns.idle == "old" then return end
    local free = not slashTaken("/COF")
    SLASH_EMBERSOULCOFFERSDAYLIGHT1 = "/coffers"
    if free then SLASH_EMBERSOULCOFFERSDAYLIGHT2 = "/cof" end
    SlashCmdList.EMBERSOULCOFFERSDAYLIGHT = runSlash
    if ns.idle == "nodui" then ns.Print("does nothing right now: %s", ns.idleWhy) end
end, "slash commands")

if not ns.idle then
    ns.me.RegisterCommand("coffers", runSlash, "/dui coffers - EmberSoul Coffers")
end

---------------------------------------------------------------------------
-- Probe: read-only facts to paste back from the game. A section that fails
-- prints its error and stops nothing.
---------------------------------------------------------------------------

local Probe = ns.Probe
local probeSections = {}   -- array of { name, fn }

-- fn(add): call add("text") or add("format %s", value) for each line.
function Probe.Register(name, fn)
    for i = 1, #probeSections do
        if probeSections[i].name == name then
            probeSections[i].fn = fn
            return
        end
    end
    probeSections[#probeSections + 1] = { name = name, fn = fn }
end

-- Runs every section, or only the one called `only`.
function Probe.Run(only)
    local build, buildNo, _, iface = GetBuildInfo()
    ns.Print("probe %s, client %s (%s), interface %s. Paste everything below.",
        ns.version, tostring(build), tostring(buildNo), tostring(iface))
    for _, section in ipairs(probeSections) do
        if not only or only == "" or only == section.name then
            local function add(text, ...)
                if select("#", ...) > 0 then
                    local ok, out = pcall(string.format, tostring(text), ...)
                    text = ok and out or tostring(text)
                end
                ns.Print("|cffFFB54A[%s]|r %s", section.name, tostring(text))
            end
            local ok, err = pcall(section.fn, add)
            if not ok then add("|cffE65B59probe error:|r %s", errorText(err)) end
        end
    end
    ns.Print("probe done.")
end

Probe.Register("core", function(add)
    local API = ns.API
    add("DaylightUI %s, plugin API %s.%s", tostring(ns.DUI and ns.DUI.VERSION),
        tostring(API and API.major), tostring(API and API.minor))
    add("idle: %s%s; whole plugin off: %s", tostring(ns.idle), ns.idleWhy and (" (" .. ns.idleWhy .. ")") or "",
        ns.dead and tostring(ns.deadReason) or "no")
    for _, part in ipairs(partOrder) do
        add("part %s: %s", part.name, part.off and ("OFF, " .. tostring(part.reason)) or "on")
    end
    add("in combat: %s; auction module loaded: %s", tostring(InCombatLockdown()),
        tostring((C_AddOns.IsAddOnLoaded("DaylightUI_AuctionHouse"))))
    if #errorLog == 0 then add("errors this session: none") end
    for _, line in ipairs(errorLog) do add("error: %s", line) end
end)

---------------------------------------------------------------------------
-- Built-in slash commands
---------------------------------------------------------------------------

ns.RegisterSlash("help", slashHelp, "this list")
ns.RegisterSlash("options", function() ns.OpenOptions() end, "open the options")
ns.RegisterSlash("list", function()
    local get = ns.Shopping.GetList
    local rows = type(get) == "function" and get() or nil
    if type(rows) ~= "table" or #rows == 0 then return ns.Print("your shopping list is empty.") end
    ns.Print("Shopping list:")
    for _, row in ipairs(rows) do
        ns.Print("  %s: %d to get, %d of %d owned%s", tostring(row.name or ("item " .. tostring(row.itemID))),
            row.missing or 0, row.have or 0, row.need or 0, row.vendor and " (from a vendor)" or "")
    end
end, "print the shopping list")
ns.RegisterSlash("probe", function(rest) Probe.Run(rest) end, "print facts to paste into a bug report")

---------------------------------------------------------------------------
-- Key bindings. Bindings.xml clicks these buttons by name.
---------------------------------------------------------------------------

local KEY_BUTTONS = {
    buyNext = "EmberSoulCoffersDaylightBuyNextButton",
    repostNext = "EmberSoulCoffersDaylightRepostNextButton",
    toggle = "EmberSoulCoffersDaylightToggleButton",
}
ns.KEY_BUTTONS = KEY_BUTTONS

BINDING_HEADER_EMBERSOULCOFFERSDAYLIGHT = ns.TITLE
_G["BINDING_NAME_CLICK " .. KEY_BUTTONS.buyNext .. ":LeftButton"] = "Open the next item on the shopping list"
_G["BINDING_NAME_CLICK " .. KEY_BUTTONS.repostNext .. ":LeftButton"] = "Repost next expired auction"
_G["BINDING_NAME_CLICK " .. KEY_BUTTONS.toggle .. ":LeftButton"] = "Open or close Coffers"

-- ns.KeyButton("buyNext" | "repostNext" | "toggle", onClick, part) makes the hidden
-- button a binding clicks. onClick(button, mouseButton) runs inside the key press.
-- part (optional): the part whose Guard runs it. Registered for the release
-- only, so one press is one click. UNVERIFIED (T10): that the game counts a
-- bound key's click as the click its auction calls ask for.
function ns.KeyButton(which, onClick, part)
    local name = assert(KEY_BUTTONS[which], "ns.KeyButton: unknown key")
    local b = _G[name]
    if not b then
        b = CreateFrame("Button", name, UIParent)
        b:RegisterForClicks("AnyUp")
        b:Hide()
    end
    b:SetScript("OnClick", (part and part.Guard or ns.Guard)(onClick, which .. " key"))
    return b
end
