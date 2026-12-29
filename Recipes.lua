-- EmberSoul Coffers: recipe memory and crafting costs (GPL-3.0, see Core.lua).
--
-- ns.Recipes remembers every character's professions and learned recipes
-- (chars[charKey].prof[skillLineID]); ns.Cost prices them.
--   * Skill levels: at login and when a skill changes.
--   * Recipes: read quietly whenever this character's own profession is open,
--     whoever's window shows it. Never a linked, guild or NPC view, and the
--     game's list filters are never changed.
--   * Only the logged-in character's entry is written.
--   * What vendors sell things for (db.vendor), read at merchants.
--   * What crafted items cost to make, added to the cost basis.
--
-- A saved profession: { name, icon, skill, max, spellID, craftUI, scannedAt,
--   scanSkill, needsRead, categories = { [id] = { name, parent, order } },
--   recipes = { [recipeID] = row } }
-- A row: { name, icon, cat, learned, fav, difficulty, out, qMin, qMax, enchant,
--   unpriceable, cdExpiry, reagents = { { ids = { itemID, ... }, qty }, ... } }
-- A reagent's ids are the items that will do for it. out is nil for an enchant.
--
-- ns.IsMe(charKey) -> bool
-- Recipes: Live, IsLive, NeedsRead, Characters, Professions, Get, List, Recipe,
--   Schematic, Name, FindByOutput, UsedIn, CooldownLeft, CraftableNow, ProfessionName.
-- Cost: VendorPrice, MerchantItems, BasePrice, CraftPrice, UnitPrice, Have,
--   CanMake, Recipe, Warm, Warming, FloorCost, SourceLabel, Newest.
-- A price's source is "ah", "vendor" or "craft". Prices are for one, in copper.
-- What a recipe costs and brings goes by the setting make.prices: "newest", the prices
-- DaylightUI's profession window comes with, or "usual". Cost.Recipe follows it, and so do the
-- profits in that window, so both show the same. A selling rule's floor and what an item you made
-- is remembered to have cost always go by the usual prices.
--
-- Signals: RecipesUpdated(charKey, skillLineID | nil), VendorPricesUpdated(),
-- CraftCostsChanged().

local ADDON, ns = ...
local Recipes, Cost = ns.Recipes, ns.Cost
local Data, Prices, Inv, D = ns.Data, ns.Prices, ns.Inv, ns.D
if ns.idle then return end

local floor, max = math.floor, math.max
local SCAN_PER_FRAME = 20
local SETTLE_DELAY = 0.3
local MADE_DEPTH = 3       -- a recipe's cost: a material you can make is followed this many crafts deep
local AFTER_RUN = 10       -- seconds after a run in which an item may still be its last one

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------

-- A plain number, or nil (secret values and other types drop out).
local function num(v)
    if ns.IsSecret(v) then return nil end
    if type(v) == "number" then return v end
    return nil
end

local function str(v)
    if ns.IsSecret(v) then return nil end
    if type(v) == "string" and v ~= "" then return v end
    return nil
end

local function isTrue(v)
    if ns.IsSecret(v) then return false end
    return v == true
end

-- pcall a C_TradeSkillUI function by name: ok, results... (ok false when absent).
local function tsCall(name, ...)
    local api = C_TradeSkillUI
    local fn = api and api[name]
    if type(fn) ~= "function" then return false end
    return pcall(fn, ...)
end

local function packN(...) return select("#", ...), { ... } end

local function countKeys(t)
    local n = 0
    if type(t) == "table" then for _ in pairs(t) do n = n + 1 end end
    return n
end

local function marketOK(c)
    local market = Data.MarketKey()
    return c.market == nil or market == nil or c.market == market
end

local function charTable(charKey)
    local db = Data.db
    if not db or type(db.chars) ~= "table" or not charKey then return nil end
    local c = db.chars[charKey]
    return type(c) == "table" and c or nil
end

-- This character's prof table; create = true makes it (only when we may write).
local function myProfs(create)
    if create and not Data.CanWrite() then create = false end
    local c = Data.Char(create)
    if not c then return nil end
    if type(c.prof) ~= "table" then
        if not create then return nil end
        c.prof = {}
    end
    return c.prof
end

-- True for the logged-in character.
function ns.IsMe(charKey)
    return charKey ~= nil and charKey == Data.CharKey()
end

---------------------------------------------------------------------------
-- Live trade skill state
---------------------------------------------------------------------------

local S = {
    open = false,          -- TRADE_SKILL_SHOW seen, TRADE_SKILL_CLOSE not yet
    foreign = false,       -- the open view is linked, guild or NPC
    live = nil,            -- skillLineID of this character's own open trade skill
    child = nil,           -- its child (expansion) professionID, for IsRecipeInSkillLine
    liveName = nil,
    ready = false,         -- data settled for `live`
    scan = nil,            -- ns.Spread handle
    token = 0,
    run = nil,             -- { recipeID, stopped = GetTime() | nil }: DaylightUI's craft run
    pendingScan = false,   -- the list changed during the run
    state = "idle",        -- "idle" | "waiting" | "scanning"
    lastScan = nil,        -- for the probe
    idKept = {},           -- for the probe: scanned lines kept though not on the skill bars
    lastCrafted = nil,     -- for the probe
}

local function isChanging()
    local ok, v = tsCall("IsDataSourceChanging")
    return ok and isTrue(v)
end

local function isForeign()
    local okL, linked = tsCall("IsTradeSkillLinked")
    if okL and isTrue(linked) then return true end
    local okG, guild = tsCall("IsTradeSkillGuild")
    if okG and isTrue(guild) then return true end
    local okN, npc = tsCall("IsNPCCrafting")
    if okN and isTrue(npc) then return true end
    return false
end

-- The open trade skill: skillLineID (the id GetProfessionInfo's 7th return
-- uses), its child id, its name.
local function liveInfo()
    local ok, info = tsCall("GetChildProfessionInfo")
    if not ok or type(info) ~= "table" or not num(info.professionID) or info.professionID == 0 then
        ok, info = tsCall("GetBaseProfessionInfo")
        if not ok or type(info) ~= "table" then return nil end
    end
    local child = num(info.professionID)
    local line = num(info.parentProfessionID) or child
    if not line or line == 0 then return nil end
    return line, child, str(info.parentProfessionName) or str(info.professionName)
end

-- Filters of the game's list that hide learned recipes. They are the player's
-- (DaylightUI and the game's window share them), so they are only read: while one
-- is on, a scan adds and updates rows but never removes any.
local NARROW = { "GetOnlyShowMakeableRecipes", "GetOnlyShowSkillUpRecipes", "GetOnlyShowFirstCraftRecipes",
                 "AreAnyInventorySlotsFiltered", "AnyRecipeCategoriesFiltered" }
local function filtersNarrowed()
    local okL, learned = tsCall("GetShowLearned")
    if okL and not isTrue(learned) then return true end
    for _, name in ipairs(NARROW) do
        local ok, v = tsCall(name)
        if ok and isTrue(v) then return true end
    end
    local ok, text = tsCall("GetRecipeItemNameFilter")
    if ok and str(text) then return true end
    if C_PetJournal and type(C_PetJournal.GetNumPetSources) == "function" then
        local okN, n = pcall(C_PetJournal.GetNumPetSources)
        n = okN and num(n) or 0
        for i = 1, n do
            local okF, filtered = tsCall("IsRecipeSourceTypeFiltered", i)
            if okF and isTrue(filtered) then return true end
        end
    end
    return false
end

---------------------------------------------------------------------------
-- Skill bars (this character)
---------------------------------------------------------------------------

local BAR_FIELDS = { "name", "icon", "skill", "max", "spellID", "craftUI" }

local function professionIndices()
    if type(GetProfessions) ~= "function" then return nil end
    local n, t = packN(pcall(GetProfessions))
    if not t[1] then return nil end
    local out = {}
    for i = 2, n do
        local idx = num(t[i])
        if idx then out[#out + 1] = idx end
    end
    return out
end

-- One profession: { id, name, icon, skill, max, spellID, craftUI } or nil.
-- A secret value drops that field.
local function readProfession(index)
    if type(GetProfessionInfo) ~= "function" then return nil end
    local ok, name, icon, rank, maxRank, _, spellOffset, skillLine = pcall(GetProfessionInfo, index)
    if not ok then return nil end
    local id = num(skillLine)
    if not id or id == 0 then return nil end
    local e = { id = id, name = str(name), skill = num(rank), max = num(maxRank) }
    if not ns.IsSecret(icon) and (type(icon) == "number" or type(icon) == "string") then e.icon = icon end
    spellOffset = num(spellOffset)
    if spellOffset and C_SpellBook and type(C_SpellBook.GetSpellBookItemInfo) == "function"
        and Enum and Enum.SpellBookSpellBank then
        local okS, sb = pcall(C_SpellBook.GetSpellBookItemInfo, spellOffset + 1, Enum.SpellBookSpellBank.Player)
        if okS and type(sb) == "table" then e.spellID = num(sb.spellID) end
    end
    if e.spellID then
        local okC, can = tsCall("CanTradeSkillShowCraftingUI", e.spellID)
        if okC and not ns.IsSecret(can) and type(can) == "boolean" then e.craftUI = can end
    end
    return e
end

local function refreshSkillBars()
    if not Data.CanWrite() then return end
    local idx = professionIndices()
    if not idx then return end
    local profs = myProfs(true)
    if not profs then return end
    local seen, seenNames, readAll, changed = {}, {}, true, false
    for _, i in ipairs(idx) do
        local e = readProfession(i)
        if e and e.name then
            seen[e.id] = true
            seenNames[e.name] = true
            local p = profs[e.id]
            if type(p) ~= "table" then
                p = {}
                profs[e.id] = p
                changed = true
            end
            for _, k in ipairs(BAR_FIELDS) do
                local v = e[k]
                if v ~= nil and p[k] ~= v then
                    p[k] = v
                    changed = true
                end
            end
            -- The live, settled profession is re-scanned on every list update,
            -- so a skill-up while it is open needs no read at the next login.
            if e.id == S.live and S.ready and not S.foreign and p.scannedAt then
                p.scanSkill = p.skill
            end
        else
            readAll = false
        end
    end
    -- Abandoned professions go, but only when every profession read cleanly,
    -- and never the one that is open right now. A scanned entry whose name
    -- is still on the skill bars stays even when its id is not there: the
    -- scan's skill-line id may differ from GetProfessionInfo's, and dropping
    -- it would lose its saved recipes.
    if readAll and #idx > 0 then
        for id, p in pairs(profs) do
            if not seen[id] and id ~= S.live then
                local scanned = type(p) == "table" and type(p.recipes) == "table" and next(p.recipes) ~= nil
                    and p.scannedAt ~= nil
                if scanned and p.name and seenNames[p.name] then
                    S.idKept[id] = p.name
                else
                    profs[id] = nil
                    changed = true
                end
            end
        end
    end
    if changed then ns.Fire("RecipesUpdated", Data.CharKey(), nil) end
end

---------------------------------------------------------------------------
-- Recipe reads
---------------------------------------------------------------------------

local function readCategory(id, cats, depth)
    if not id or cats[id] or depth > 8 then return end
    local ok, info = tsCall("GetCategoryInfo", id)
    if not ok or type(info) ~= "table" then return end
    local parent = num(info.parentCategoryID)
    cats[id] = { name = str(info.name), parent = parent, order = num(info.uiOrder) }
    if parent and parent ~= id then readCategory(parent, cats, depth + 1) end
end

-- Slots the craft always consumes: Basic ones, plus any slot the schematic
-- marks required (a mandatory Modifying slot is priced at its cheapest
-- choice, like a basic one). Returns the reagent list and true when a
-- consumed slot cannot be priced from items (a currency slot, or no item
-- ids): the recipe's cost is then unknown rather than understated.
local function readReagents(slots)
    local out, unpriceable = {}, false
    if type(slots) ~= "table" then return out, unpriceable end
    local basic = (Enum and Enum.CraftingReagentType and Enum.CraftingReagentType.Basic) or 1
    local currency = (Enum and Enum.TradeskillSlotDataType and Enum.TradeskillSlotDataType.Currency) or 3
    for _, slot in ipairs(slots) do
        if type(slot) == "table" and (isTrue(slot.required) or num(slot.reagentType) == basic) then
            local ids = {}
            if type(slot.reagents) == "table" then
                for _, r in ipairs(slot.reagents) do
                    local id = type(r) == "table" and num(r.itemID)
                    if id and id > 0 then ids[#ids + 1] = id end
                end
            end
            local qty = num(slot.quantityRequired)
            if qty and qty > 0 then
                if num(slot.dataSlotType) == currency or #ids == 0 then
                    unpriceable = true
                else
                    out[#out + 1] = { ids = ids, qty = qty }
                end
            end
        end
    end
    return out, unpriceable
end

local function inSkillLine(id, line, child)
    local api = C_TradeSkillUI
    if not api or type(api.IsRecipeInSkillLine) ~= "function" then return true end
    if child then
        local ok, v = pcall(api.IsRecipeInSkillLine, id, child)
        if ok and isTrue(v) then return true end
    end
    if line and line ~= child then
        local ok, v = pcall(api.IsRecipeInSkillLine, id, line)
        if ok and isTrue(v) then return true end
    end
    return false
end

-- One learned recipe as a cache row, plus whether it is in the skill line.
-- nil when not learned or unreadable. anyone = true reads an unlearned recipe too,
-- with whatever the game gives: its name may be missing.
local function readRecipe(id, line, child, cats, anyone)
    local ok, info = tsCall("GetRecipeInfo", id)
    if not ok or type(info) ~= "table" then info = {} end
    local name = str(info.name)
    if not anyone and not (name and isTrue(info.learned)) then return nil end
    local row = { name = name, icon = num(info.icon), cat = num(info.categoryID), learned = true,
                  fav = isTrue(info.favorite) }
    local d = num(info.relativeDifficulty)
    if d then row.difficulty = d end
    local enchant = isTrue(info.isEnchantingRecipe)

    local okS, sch = tsCall("GetRecipeSchematic", id, false)
    if okS and type(sch) == "table" then
        local enchantType = (Enum and Enum.TradeskillRecipeType and Enum.TradeskillRecipeType.Enchant) or 3
        if num(sch.recipeType) == enchantType then enchant = true end
        row.icon = row.icon or num(sch.icon)
        row.name = row.name or str(sch.name)
        if not enchant then
            row.out = num(sch.outputItemID)
            local qMin = num(sch.quantityMin) or 1
            if qMin < 1 then qMin = 1 end
            local qMax = num(sch.quantityMax) or qMin
            if qMax < qMin then qMax = qMin end
            row.qMin, row.qMax = qMin, qMax
        end
        local reagents, unpriceable = readReagents(sch.reagentSlotSchematics)
        row.reagents = reagents
        if unpriceable then row.unpriceable = true end
    else
        row.reagents = {}
    end
    if enchant then
        row.enchant = true
        row.out = nil
    end

    -- seconds left, resets at midnight, charges, most charges
    local okC, cd, _, charges = tsCall("GetRecipeCooldown", id)
    if okC then
        cd, charges = num(cd), num(charges)
        if cd and cd > 0 and not (charges and charges > 0) then row.cdExpiry = time() + floor(cd + 0.5) end
    end

    if row.cat and cats then readCategory(row.cat, cats, 0) end
    return row, inSkillLine(id, line, child)
end

---------------------------------------------------------------------------
-- Scan
---------------------------------------------------------------------------

local function cancelScan()
    if S.scan then S.scan:Cancel() end
    S.scan = nil
    S.token = S.token + 1
end

local CD_TOLERANCE = 5 -- seconds; cdExpiry is time() + cooldown on every read

local function sameReagents(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    if #a ~= #b then return false end
    for i = 1, #a do
        local x, y = a[i], b[i]
        if type(x) ~= "table" or type(y) ~= "table" or x.qty ~= y.qty then return false end
        if type(x.ids) ~= "table" or type(y.ids) ~= "table" or #x.ids ~= #y.ids then return false end
        for j = 1, #x.ids do
            if x.ids[j] ~= y.ids[j] then return false end
        end
    end
    return true
end

local ROW_FIELDS = { "name", "icon", "cat", "fav", "difficulty", "out", "qMin", "qMax", "enchant", "unpriceable" }

local function sameRow(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for _, k in ipairs(ROW_FIELDS) do
        if a[k] ~= b[k] then return false end
    end
    if (a.cdExpiry == nil) ~= (b.cdExpiry == nil) then return false end
    if a.cdExpiry and math.abs(a.cdExpiry - b.cdExpiry) > CD_TOLERANCE then return false end
    return sameReagents(a.reagents, b.reagents)
end

-- True when a full scan found exactly what is saved already.
local function sameScan(p, rows, cats)
    if type(p.recipes) ~= "table" or type(p.categories) ~= "table" then return false end
    if countKeys(p.categories) ~= countKeys(cats) then return false end
    local n = 0
    for id, r in pairs(rows) do
        n = n + 1
        if not sameRow(r, p.recipes[id]) then return false end
    end
    return n == countKeys(p.recipes)
end

-- Puts a finished scan into this character's cache in one step. A full scan
-- that changed nothing only stamps scannedAt (no RecipesUpdated).
local function commit(line, rows, cats, merge)
    if not Data.CanWrite() then return end
    local profs = myProfs(true)
    if not profs then return end
    local p = profs[line]
    if type(p) ~= "table" then
        p = {}
        profs[line] = p
    end
    if not p.name then p.name = S.liveName end
    -- The rank this scan saw, for Recipes.NeedsRead; a recipe learned while the
    -- profession was closed is in now.
    p.scanSkill = p.skill
    p.needsRead = nil
    if merge then
        if type(p.recipes) ~= "table" then p.recipes = {} end
        if type(p.categories) ~= "table" then p.categories = {} end
        for id, r in pairs(rows) do p.recipes[id] = r end
        for id, c in pairs(cats) do p.categories[id] = c end
    else
        if sameScan(p, rows, cats) then
            p.scannedAt = time()
            return
        end
        p.recipes = rows
        p.categories = cats
    end
    p.scannedAt = time()
    ns.Fire("RecipesUpdated", Data.CharKey(), line)
end

-- Every recipe of the open profession, whatever the list's filters are, else the
-- filtered list. UNVERIFIED (T20): GetAllRecipeIDs isn't in the generated docs, but
-- DaylightUI reads its own list with it on this client.
-- -> ids, narrowed (some learned recipes may be missing) | nil
local function recipeIDs()
    local ok, ids = tsCall("GetAllRecipeIDs")
    if ok and type(ids) == "table" and #ids > 0 then return ids, false end
    ok, ids = tsCall("GetFilteredRecipeIDs")
    if ok and type(ids) == "table" then return ids, filtersNarrowed() end
    return nil
end

local function startScan()
    if not S.ready or not S.live or not Data.CanWrite() then
        S.state = "idle"
        return
    end
    local ids, narrowed = recipeIDs()
    if not ids then
        S.state = "idle"
        return
    end
    cancelScan()
    local token = S.token
    local line, child = S.live, S.child
    local list = {}
    for i = 1, #ids do
        local id = num(ids[i])
        if id then list[#list + 1] = id end
    end
    local inLine, other, cats = {}, {}, {}
    local stats = { at = time(), line = line, ids = #list, learned = 0, inLine = 0, narrowed = narrowed }
    S.state = "scanning"
    S.scan = ns.Spread(#list, SCAN_PER_FRAME, function(i)
        if token ~= S.token then return end
        local id = list[i]
        local row, isIn = readRecipe(id, line, child, cats)
        if row then
            stats.learned = stats.learned + 1
            if isIn then
                inLine[id] = row
                stats.inLine = stats.inLine + 1
            else
                other[id] = row
            end
        end
    end, function(handle)
        if token ~= S.token then return end
        S.scan = nil
        S.state = "idle"
        local rows = inLine
        -- If the skill-line check kept nothing, the ids do not match on this
        -- client: keep every learned recipe instead.
        if stats.inLine == 0 and stats.learned > 0 then
            rows = other
            stats.fallback = true
        end
        S.lastScan = stats
        -- An empty, filtered or partly failed read never wipes what we saved before.
        commit(line, rows, cats, narrowed or stats.learned == 0 or handle.errors > 0)
    end, "recipe scan")
end

local function closeLive()
    cancelScan()
    S.live, S.child, S.liveName, S.ready = nil, nil, nil, false
    S.state = "idle"
end

local function settle()
    if not S.open or isChanging() then return end
    if isForeign() then
        if S.live then closeLive() end
        S.foreign = true
        S.state = "idle"
        return
    end
    S.foreign = false
    local line, child, name = liveInfo()
    if not line then
        if S.live then closeLive() end
        S.state = "idle"
        return
    end
    if S.live ~= line then
        if S.live then closeLive() end
        S.live, S.ready = line, false
    end
    S.child = child
    local profs = myProfs(false)
    local p = profs and profs[line]
    S.liveName = (type(p) == "table" and p.name) or name
    if not S.ready then
        S.ready = true
        refreshSkillBars()
    end
    -- Each craft updates the list: while DaylightUI makes a run of them, wait for
    -- its end and scan once.
    if S.run and not S.run.stopped then
        S.pendingScan = true
        S.state = "idle"
        return
    end
    S.pendingScan = false
    startScan()
end

local function settleSoon()
    if not S.open then return end
    if S.state ~= "scanning" then S.state = "waiting" end
    ns.Debounce("recipes settle", SETTLE_DELAY, settle, "recipes settle")
end

ns.On("TRADE_SKILL_SHOW", function()
    S.open = true
    S.foreign = false
    settleSoon()
end, "recipes show")

local function onListUpdate()
    if not S.open or isChanging() then return end
    settleSoon()
end
ns.On("TRADE_SKILL_LIST_UPDATE", onListUpdate, "recipes list")
ns.On("TRADE_SKILL_DATA_SOURCE_CHANGED", onListUpdate, "recipes source")

-- Halfway through a switch a recipe can read as not learned: drop the scan. The
-- list update that follows starts a new one.
ns.On("TRADE_SKILL_DATA_SOURCE_CHANGING", function()
    cancelScan()
    S.state = "idle"
end, "recipes changing")

ns.On("TRADE_SKILL_CLOSE", function()
    S.open = false
    S.foreign = false
    S.pendingScan = false
    if S.run and not S.run.stopped then S.run.stopped = GetTime() end
    closeLive()
end, "recipes close")

-- DaylightUI's promised events. They never come when its window is off; then each
-- craft is followed by a scan, which saves nothing when nothing changed.
ns.me.On("CraftStarted", ns.Guard(function(recipeID)
    S.run = { recipeID = num(recipeID) }
end, "recipes run"))

ns.me.On("CraftStopped", ns.Guard(function()
    if S.run then S.run.stopped = GetTime() end
    if S.pendingScan then
        S.pendingScan = false
        settleSoon()
    end
end, "recipes after run"))

ns.On("SKILL_LINES_CHANGED", function()
    ns.Debounce("recipes skills", 1, refreshSkillBars, "recipes skills")
end, "recipes skills")

ns.Listen("PlayerReady", function() refreshSkillBars() end, "recipes ready")

---------------------------------------------------------------------------
-- Single-row updates: favourites and newly learned recipes
---------------------------------------------------------------------------

-- This character's cached row and skill line for a recipe.
local function myRow(recipeID)
    local profs = myProfs(false)
    if not profs then return nil end
    for line, p in pairs(profs) do
        if type(p) == "table" and type(p.recipes) == "table" and p.recipes[recipeID] then
            return p.recipes[recipeID], line
        end
    end
    return nil
end

ns.On("TRADE_SKILL_FAVORITES_CHANGED", function(_, isFavorite, recipeID)
    recipeID = num(recipeID)
    if not recipeID or not Data.CanWrite() then return end
    local row, line = myRow(recipeID)
    if not row then return end
    local fav = isTrue(isFavorite)
    if row.fav ~= fav then
        row.fav = fav
        ns.Fire("RecipesUpdated", Data.CharKey(), line)
    end
end, "recipes favourite")

ns.On("NEW_RECIPE_LEARNED", function(_, recipeID)
    recipeID = num(recipeID)
    if not recipeID or not Data.CanWrite() then return end
    -- Which profession: the game's answer, else the open one. Learned at a
    -- trainer with the profession closed, the row may not read; then the next
    -- scan picks it up.
    local line, child
    local ok, info = tsCall("GetProfessionInfoByRecipeID", recipeID)
    if ok and type(info) == "table" then
        child = num(info.professionID)
        line = num(info.parentProfessionID) or child
    end
    if not line or line == 0 then
        if not (S.ready and S.live) then return end
        line, child = S.live, S.child
    end
    local profs = myProfs(true)
    local p = profs and profs[line]
    if type(p) ~= "table" or type(p.recipes) ~= "table" then return end
    if type(p.categories) ~= "table" then p.categories = {} end
    local row, isIn = readRecipe(recipeID, line, child, p.categories)
    if not row or not isIn then
        if not (S.ready and S.live == line) then p.needsRead = true end
        return
    end
    p.recipes[recipeID] = row
    ns.Fire("RecipesUpdated", Data.CharKey(), line)
end, "recipes learned")

---------------------------------------------------------------------------
-- Index over this market's cached recipes (outputs and reagents)
---------------------------------------------------------------------------

local index = nil -- { out = { [itemID] = { entries } }, used = { [itemID] = n } }

local function getIndex()
    if index then return index end
    local out, usedSet, used = {}, {}, {}
    local db = Data.db
    if not db or type(db.chars) ~= "table" then return { out = out, used = used } end -- not cached
    do
        for charKey, c in pairs(db.chars) do
            if type(c) == "table" and type(c.prof) == "table" and marketOK(c) then
                for line, p in pairs(c.prof) do
                    if type(p) == "table" and type(p.recipes) == "table" then
                        for rid, row in pairs(p.recipes) do
                            if type(row) == "table" then
                                if row.out and not row.enchant then
                                    local list = out[row.out]
                                    if not list then
                                        list = {}
                                        out[row.out] = list
                                    end
                                    list[#list + 1] = { charKey = charKey, skillLineID = line, recipeID = rid, row = row }
                                end
                                if type(row.reagents) == "table" then
                                    for _, slot in ipairs(row.reagents) do
                                        if type(slot) == "table" and type(slot.ids) == "table" then
                                            for _, iid in ipairs(slot.ids) do
                                                local set = usedSet[iid]
                                                if not set then
                                                    set = {}
                                                    usedSet[iid] = set
                                                end
                                                if not set[rid] then
                                                    set[rid] = true
                                                    used[iid] = (used[iid] or 0) + 1
                                                end
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    index = { out = out, used = used }
    return index
end

---------------------------------------------------------------------------
-- Recipes API (read-only unless said)
---------------------------------------------------------------------------

function Recipes.Live()
    if not S.live then return nil end
    return { skillLineID = S.live, name = S.liveName, ready = S.ready }
end

function Recipes.IsLive(skillLineID)
    return S.ready and S.live ~= nil and S.live == skillLineID
end

-- Why this character's profession should be read again, or nil:
-- "new" (never saved), "learned" (a recipe learned while it was closed),
-- "rank" (its skill changed since the last read).
function Recipes.NeedsRead(skillLineID)
    local profs = myProfs(false)
    local p = profs and profs[skillLineID]
    if type(p) ~= "table" or not p.scannedAt then return "new" end
    if p.needsRead then return "learned" end
    if p.skill and p.scanSkill ~= p.skill then return "rank" end
    return nil
end

-- True when recipeID belongs to this character's live, settled trade skill.
local function isLiveRecipe(recipeID)
    if not S.ready or not S.live then return false end
    local profs = myProfs(false)
    local p = profs and profs[S.live]
    if type(p) == "table" and type(p.recipes) == "table" and p.recipes[recipeID] then return true end
    return inSkillLine(recipeID, S.live, S.child)
end

function Recipes.Characters()
    local out = {}
    local db = Data.db
    local me = Data.CharKey()
    local haveMe = false
    if db and type(db.chars) == "table" then
        for key, c in pairs(db.chars) do
            if type(c) == "table" and marketOK(c)
                and (key == me or (type(c.prof) == "table" and next(c.prof) ~= nil)) then
                out[#out + 1] = { charKey = key, name = c.name or key:match("^[^%-]+") or key,
                                  class = c.class, isMe = key == me }
                if key == me then haveMe = true end
            end
        end
    end
    if me and not haveMe then
        local m = Data.Me()
        out[#out + 1] = { charKey = me, name = m.name or me, class = m.classFile, isMe = true }
    end
    table.sort(out, function(a, b)
        if a.isMe ~= b.isMe then return a.isMe end
        if a.name ~= b.name then return tostring(a.name) < tostring(b.name) end
        return a.charKey < b.charKey
    end)
    return out
end

function Recipes.Professions(charKey)
    local out = {}
    local c = charTable(charKey)
    if not c or type(c.prof) ~= "table" then return out end
    for line, p in pairs(c.prof) do
        if type(p) == "table" then
            out[#out + 1] = { skillLineID = line, name = p.name, icon = p.icon, skill = p.skill, max = p.max,
                              spellID = p.spellID, craftUI = p.craftUI, scannedAt = p.scannedAt,
                              count = countKeys(p.recipes) }
        end
    end
    table.sort(out, function(a, b)
        local ca, cb = a.craftUI ~= false, b.craftUI ~= false
        if ca ~= cb then return ca end
        local na, nb = tostring(a.name or ""), tostring(b.name or "")
        if na ~= nb then return na < nb end
        return a.skillLineID < b.skillLineID
    end)
    return out
end

function Recipes.Get(charKey, skillLineID)
    local c = charTable(charKey)
    local p = c and type(c.prof) == "table" and c.prof[skillLineID]
    return type(p) == "table" and p or nil
end

function Recipes.List(charKey, skillLineID)
    local out = {}
    local p = Recipes.Get(charKey, skillLineID)
    if not p or type(p.recipes) ~= "table" then return out end
    local cats = type(p.categories) == "table" and p.categories or {}
    for rid, row in pairs(p.recipes) do
        if type(row) == "table" then
            local cat = row.cat and cats[row.cat]
            out[#out + 1] = { recipeID = rid, row = row,
                              catName = type(cat) == "table" and cat.name or nil,
                              catOrder = type(cat) == "table" and cat.order or nil }
        end
    end
    table.sort(out, function(a, b)
        local oa, ob = a.catOrder or 1e9, b.catOrder or 1e9
        if oa ~= ob then return oa < ob end
        local ca, cb = a.catName or "", b.catName or ""
        if ca ~= cb then return ca < cb end
        local na, nb = a.row.name or "", b.row.name or ""
        if na ~= nb then return na < nb end
        return a.recipeID < b.recipeID
    end)
    return out
end

function Recipes.Recipe(charKey, recipeID)
    recipeID = tonumber(recipeID)
    local c = charTable(charKey)
    if not recipeID or not c or type(c.prof) ~= "table" then return nil end
    for line, p in pairs(c.prof) do
        if type(p) == "table" and type(p.recipes) == "table" then
            local row = p.recipes[recipeID]
            if type(row) == "table" then return row, line end
        end
    end
    return nil
end

-- What one craft takes, read from the game now, so it also works for a recipe
-- nobody has saved yet; else as saved. Materials: { { itemID, ids, qty }, ... },
-- where ids are the items that will do and itemID is the first of them.
-- -> materials, info { name, icon, out, qMin, qMax, enchant, unpriceable } | nil
-- unpriceable: it also takes something that isn't an item.
function Recipes.Schematic(recipeID)
    recipeID = num(recipeID)
    if not recipeID then return nil end
    local saved = myRow(recipeID)
    if not saved then
        for charKey, c in pairs(Data.db and Data.db.chars or {}) do
            if type(c) == "table" and marketOK(c) then saved = Recipes.Recipe(charKey, recipeID) end
            if saved then break end
        end
    end
    local row = readRecipe(recipeID, nil, nil, nil, true)
    if #row.reagents == 0 or not row.name then row = saved or row end
    if not row.name and #row.reagents == 0 then return nil end
    local out = {}
    for _, slot in ipairs(type(row.reagents) == "table" and row.reagents or {}) do
        if type(slot) == "table" and type(slot.ids) == "table" and slot.ids[1] then
            out[#out + 1] = { itemID = slot.ids[1], ids = slot.ids, qty = slot.qty }
        end
    end
    return out, { name = row.name, icon = row.icon, out = row.out, qMin = row.qMin, qMax = row.qMax,
                  enchant = row.enchant, unpriceable = row.unpriceable }
end

-- A recipe's name: as any character saved it, this market's first, else the name of its
-- spell. nil when neither is known.
function Recipes.Name(recipeID)
    recipeID = num(recipeID)
    if not recipeID then return nil end
    local other
    for _, c in pairs(Data.db and Data.db.chars or {}) do
        for _, p in pairs(type(c) == "table" and type(c.prof) == "table" and c.prof or {}) do
            local row = type(p) == "table" and type(p.recipes) == "table" and p.recipes[recipeID]
            local name = type(row) == "table" and str(row.name)
            if name and marketOK(c) then return name end
            other = other or name or nil
        end
    end
    return other or str(C_Spell.GetSpellName(recipeID))
end

function Recipes.FindByOutput(itemID)
    local list = getIndex().out[tonumber(itemID) or 0]
    local out = {}
    if list then for i = 1, #list do out[i] = list[i] end end
    return out
end

function Recipes.UsedIn(itemID)
    return getIndex().used[tonumber(itemID) or 0] or 0
end

function Recipes.CooldownLeft(row)
    if type(row) ~= "table" or not row.cdExpiry then return nil end
    return max(0, row.cdExpiry - time())
end

function Recipes.CraftableNow(recipeID)
    recipeID = tonumber(recipeID)
    if not recipeID or not isLiveRecipe(recipeID) then return nil end
    local ok, n = tsCall("GetCraftableCount", recipeID)
    n = ok and num(n)
    if not n then return nil end
    return floor(n)
end

function Recipes.ProfessionName(skillLineID)
    if not skillLineID then return nil end
    if skillLineID == S.live and S.liveName then return S.liveName end
    local db = Data.db
    if not db or type(db.chars) ~= "table" then return nil end
    for _, c in pairs(db.chars) do
        local p = type(c) == "table" and type(c.prof) == "table" and c.prof[skillLineID]
        if type(p) == "table" and p.name then return p.name end
    end
    return nil
end

---------------------------------------------------------------------------
-- Vendor prices. Only what a vendor sells for gold and without limit: a limited
-- item can't be counted on.
---------------------------------------------------------------------------

local function merchantItemID(i)
    if type(GetMerchantItemID) == "function" then
        local ok, id = pcall(GetMerchantItemID, i)
        id = ok and num(id)
        if id and id > 0 then return id end
    end
    if type(GetMerchantItemLink) == "function" then
        local ok, link = pcall(GetMerchantItemLink, i)
        link = ok and str(link)
        local id = link and tonumber(link:match("item:(%d+)"))
        if id and id > 0 then return id end
    end
    return nil
end

-- What the open merchant sells for gold: { [itemID] = its name, or true while that loads },
-- and whether every item could be read. Limited items count while there are any left.
function Cost.MerchantItems()
    local out, whole = {}, true
    if type(GetMerchantNumItems) ~= "function" or not C_MerchantFrame
        or type(C_MerchantFrame.GetItemInfo) ~= "function" then return out, false end
    local okN, n = pcall(GetMerchantNumItems)
    n = okN and num(n) or 0
    for i = 1, n do
        local ok, info = pcall(C_MerchantFrame.GetItemInfo, i)
        local id = merchantItemID(i)
        if not ok or type(info) ~= "table" or not id then
            whole = false
        elseif not isTrue(info.hasExtendedCost) and not num(info.currencyID) and (num(info.price) or 0) > 0
            and num(info.numAvailable) ~= 0 then
            out[id] = str(info.name) or true
        end
    end
    return out, whole and n > 0
end

local function captureMerchant()
    if not Data.CanWrite() or type(GetMerchantNumItems) ~= "function"
        or not C_MerchantFrame or type(C_MerchantFrame.GetItemInfo) ~= "function" then return end
    local okN, n = pcall(GetMerchantNumItems)
    n = okN and num(n)
    if not n or n <= 0 then return end
    local db = Data.db
    local changed = false
    for i = 1, n do
        local ok, info = pcall(C_MerchantFrame.GetItemInfo, i)
        if ok and type(info) == "table" and not isTrue(info.hasExtendedCost) and not num(info.currencyID) then
            local price, stack = num(info.price), num(info.stackCount)
            local unlimited = (num(info.numAvailable) or 0) < 0   -- -1: no limit
            local id = unlimited and price and price > 0 and merchantItemID(i)
            if id then
                local each = floor(price / max(1, stack or 1))
                if each > 0 and db.vendor[id] ~= each then
                    db.vendor[id] = each
                    changed = true
                end
            end
        end
    end
    if changed then ns.Fire("VendorPricesUpdated") end
end

local function onMerchant()
    ns.Debounce("recipes vendor", 0.5, captureMerchant, "vendor prices")
end
ns.On("MERCHANT_SHOW", onMerchant, "vendor show")
ns.On("MERCHANT_UPDATE", onMerchant, "vendor update")

---------------------------------------------------------------------------
-- Cost model (ns.Cost)
---------------------------------------------------------------------------

local cache = { recipe = {}, rows = {}, est = {}, craft = {}, unit = {}, mats = {} }

local function dropCosts()
    cache.recipe, cache.rows, cache.est, cache.craft, cache.unit, cache.mats = {}, {}, {}, {}, {}, {}
    if cache.timer then cache.timer:Cancel() end
    cache.timer, cache.due = nil, nil
end

local function costsChanged()
    dropCosts()
    ns.Debounce("craft costs", 0.2, function() ns.Fire("CraftCostsChanged") end, "craft costs")
end

function Cost.VendorPrice(itemID)
    local db = Data.db
    local v = db and type(db.vendor) == "table" and db.vendor[tonumber(itemID) or 0]
    if type(v) == "number" and v > 0 then return v end
    return nil
end

local function usual(itemID)
    local v = Prices.GetUsual and Prices.GetUsual(itemID)
    v = num(v)
    if v and v > 0 then return floor(v) end
    return nil
end

-- Lower of the AH usual price and the vendor price; ties go to the vendor.
function Cost.BasePrice(itemID)
    itemID = tonumber(itemID)
    if not itemID then return nil end
    local ah = usual(itemID)
    local v = Cost.VendorPrice(itemID)
    if v and (not ah or v <= ah) then return v, "vendor" end
    if ah then return ah, "ah" end
    return nil
end

local function yieldOf(row)
    local qMin = tonumber(row.qMin) or 1
    local qMax = tonumber(row.qMax) or qMin
    local y = (qMin + qMax) / 2
    if y <= 0 then y = 1 end
    return y
end

-- Cheapest base price among a slot's interchangeable ids.
local function slotBase(slot)
    local best
    for _, id in ipairs(slot.ids) do
        local p = Cost.BasePrice(id)
        if p and (not best or p < best) then best = p end
    end
    return best
end

-- Cheapest craft price over every cached recipe making itemID, using base
-- prices only (one level deep). copper each, recipeID, charKey.
function Cost.CraftPrice(itemID)
    itemID = tonumber(itemID)
    if not itemID then return nil end
    local c = cache.craft[itemID]
    if c == nil then
        c = false
        for _, e in ipairs(Recipes.FindByOutput(itemID)) do
            local row = e.row
            if not row.enchant and not row.unpriceable and type(row.reagents) == "table" and #row.reagents > 0 then
                local sum, priced = 0, true
                for _, slot in ipairs(row.reagents) do
                    local p = type(slot) == "table" and type(slot.ids) == "table" and slotBase(slot)
                    if not p then
                        priced = false
                        break
                    end
                    sum = sum + p * (tonumber(slot.qty) or 1)
                end
                if priced then
                    local each = floor(sum / yieldOf(row))
                    if not c or each < c[1] then c = { each, e.recipeID, e.charKey } end
                end
            end
        end
        cache.craft[itemID] = c
    end
    if c then return c[1], c[2], c[3] end
    return nil
end

-- Min of base and craft price. Ties prefer vendor, then ah, then craft.
function Cost.UnitPrice(itemID)
    itemID = tonumber(itemID)
    if not itemID then return nil end
    local u = cache.unit[itemID]
    if u == nil then
        u = false
        local base, src = Cost.BasePrice(itemID)
        local craft = Cost.CraftPrice(itemID)
        if craft and (not base or craft < base) then
            u = { craft, "craft" }
        elseif base then
            u = { base, src }
        end
        cache.unit[itemID] = u
    end
    if u then return u[1], u[2] end
    return nil
end

local function wantsUsual() return ns.Opt("make.prices") == "usual" end

-- Where the newest prices come from, nil when the player chose the usual ones or DaylightUI
-- has none to give.
function Cost.Newest()
    if wantsUsual() then return nil end
    return D.CraftSource()
end

-- An item's price at the auction house, by the setting. The newest one gets old without a
-- signal, so the costs are worked out again when the first of the prices they were made with
-- does. Without a usual price it's the newest, in their window too.
local function listed(itemID)
    local often = wantsUsual() and usual(itemID)
    if often then return often end
    local copper, left = D.CraftPrice(itemID)
    local due = left and GetTime() + left + 1
    if due and (not cache.due or due < cache.due - 30) then   -- a scan sees them all within moments
        if cache.timer then cache.timer:Cancel() end
        cache.due, cache.timer = due, ns.NewTimer(max(left, 30) + 1, costsChanged, "craft costs prices got old")
    end
    return copper
end

-- What one item costs, the way DaylightUI's profession window counts: the lowest of the
-- auction house, a vendor and making it with another recipe of the same profession. making:
-- the items being priced by making them, so no recipe is followed in a circle.
-- -> copper, source | nil
local matPrice

local function madePrice(e, making, depth)
    local row = e.row
    if row.enchant or row.unpriceable or type(row.reagents) ~= "table" or #row.reagents == 0 then return nil end
    local sum = 0
    for _, slot in ipairs(row.reagents) do
        local best
        for _, id in ipairs(type(slot) == "table" and type(slot.ids) == "table" and slot.ids or {}) do
            local p = matPrice(id, e.charKey, e.skillLineID, making, depth)
            if p and (not best or p < best) then best = p end
        end
        if not best then return nil end
        sum = sum + best * (tonumber(slot.qty) or 1)
    end
    return floor(sum / yieldOf(row) + 0.5)
end

matPrice = function(itemID, charKey, line, making, depth)
    local key = next(making) == nil and charKey .. "|" .. line .. "|" .. itemID   -- on the way down a circle changes the answer
    local kept = key and cache.mats[key]
    if kept then return kept[1], kept[2] end
    local best, src = listed(itemID), "ah"
    local vendor = D.CraftVendor(itemID) or Cost.VendorPrice(itemID)
    if vendor and (not best or vendor <= best) then best, src = vendor, "vendor" end
    if depth < MADE_DEPTH and not making[itemID] then
        making[itemID] = true
        for _, e in ipairs(Recipes.FindByOutput(itemID)) do
            if e.charKey == charKey and e.skillLineID == line then
                local made = madePrice(e, making, depth + 1)
                if made and (not best or made < best) then best, src = made, "craft" end
            end
        end
        making[itemID] = nil
    end
    if not best then src = nil end
    if key then cache.mats[key] = { best, src } end
    return best, src
end

-- The cheapest priced id in a slot by price(itemID): itemID, unit, source (first id, nil,
-- nil when none is priced).
local function pickSlot(slot, price)
    local bestID, bestP, bestSrc
    for _, id in ipairs(slot.ids) do
        local p, src = price(id)
        if p and (not bestP or p < bestP) then bestID, bestP, bestSrc = id, p, src end
    end
    if bestID then return bestID, bestP, bestSrc end
    return slot.ids[1], nil, nil
end

-- Crafter's own count: this character live (bags + bank), an alt from its
-- saved inventory (bags + bank).
function Cost.Have(itemID, charKey)
    itemID = tonumber(itemID)
    if not itemID then return 0 end
    if not charKey or ns.IsMe(charKey) then
        if type(Inv.GetOwned) ~= "function" then return 0 end
        local _, d = Inv.GetOwned(itemID)
        if type(d) ~= "table" then return 0 end
        return (tonumber(d.bags) or 0) + (tonumber(d.bank) or 0)
    end
    local c = charTable(charKey)
    local inv = c and c.inv
    if type(inv) ~= "table" then return 0 end
    local n = 0
    if type(inv.bags) == "table" then n = n + (tonumber(inv.bags[itemID]) or 0) end
    if type(inv.bank) == "table" then n = n + (tonumber(inv.bank[itemID]) or 0) end
    return n
end

local function estimateCanMake(charKey, row)
    if row.unpriceable or type(row.reagents) ~= "table" or #row.reagents == 0 then return nil end
    local best
    for _, slot in ipairs(row.reagents) do
        if type(slot) == "table" and type(slot.ids) == "table" then
            local have = 0
            for _, id in ipairs(slot.ids) do have = have + Cost.Have(id, charKey) end
            local n = floor(have / max(1, tonumber(slot.qty) or 1))
            if not best or n < best then best = n end
        end
    end
    return best
end

-- n, estimated. Live (own character, profession open): GetCraftableCount.
-- Otherwise from the crafter's bags and bank ("~"). 0 while on cooldown.
function Cost.CanMake(charKey, recipeID)
    recipeID = tonumber(recipeID)
    local row = Recipes.Recipe(charKey, recipeID)
    if not row then return nil end
    local live = ns.IsMe(charKey) and isLiveRecipe(recipeID)
    local left = Recipes.CooldownLeft(row)
    if left and left > 0 then return 0, not live end
    if live then
        local n = Recipes.CraftableNow(recipeID)
        if n then return n, false end
    end
    return estimateCanMake(charKey, row), true
end

-- A material without a price there is taken at what it costs by the usual prices. kept: every
-- material is, for the cost that is remembered.
local function buildRecipe(charKey, recipeID, kept)
    local row, line = Recipes.Recipe(charKey, recipeID)
    if not row then return nil end
    local function price(id)
        if not kept then
            local p, src = matPrice(id, charKey, line, {}, 0)
            if p then return p, src end
        end
        return Cost.UnitPrice(id)
    end
    local t = { recipeID = recipeID, charKey = charKey, skillLineID = line, name = row.name,
                enchant = row.enchant and true or false, reagents = {}, unpriced = {} }
    -- A consumed slot we cannot price (currency, no item ids): cost unknown.
    local cost, priced = 0, not row.unpriceable
    if type(row.reagents) == "table" then
        for _, slot in ipairs(row.reagents) do
            if type(slot) == "table" and type(slot.ids) == "table" and #slot.ids > 0 then
                local qty = tonumber(slot.qty) or 1
                local id, unit, src = pickSlot(slot, price)
                local have = 0
                for _, iid in ipairs(slot.ids) do have = have + Cost.Have(iid, charKey) end
                local r = { itemID = id, ids = slot.ids, qty = qty, unit = unit, source = src,
                            total = unit and unit * qty or nil, have = have, need = qty }
                if r.total then
                    cost = cost + r.total
                else
                    priced = false
                    t.unpriced[#t.unpriced + 1] = id
                end
                t.reagents[#t.reagents + 1] = r
            end
        end
    end
    t.cost = priced and cost or nil
    t.yield = yieldOf(row)
    if row.out and not row.enchant then
        t.out = row.out
        local u = listed(row.out) or usual(row.out)
        if u then
            t.sell = floor(u * t.yield + 0.5)   -- their window rounds to the nearest copper
            t.cut = floor(t.sell * Data.Cut() + 0.5)
            t.net = t.sell - t.cut
        end
        t.perDay = Prices.GetPerDay(row.out)
    end
    if t.net and t.cost then
        t.profit = t.net - t.cost
        if t.cost > 0 then t.margin = t.profit / t.cost end
    end
    return t, row
end

-- The full cost of one craft, or nil for a recipe nobody saved:
--   { recipeID, charKey, skillLineID, name, enchant, out, yield, cost, sell, cut, net,
--     profit, margin, perDay, canMake, estimated, cdLeft, unpriced = { itemID, ... },
--     reagents = { { itemID, ids, qty, need, have, unit, source, total }, ... } }
-- cost is nil when a material has no price; sell, cut, net and profit are nil without
-- a price for the result. Kept until CraftCostsChanged; count scales `need`
-- only. Read-only: do not modify the result.
function Cost.Recipe(charKey, recipeID, count)
    recipeID = tonumber(recipeID)
    if not charKey or not recipeID then return nil end
    -- the auction house's share was measured since, the prices are others now, or it's another
    -- day: usual prices go by the days
    local cut, source, day, byUsual = Data.Cut(), D.CraftSource(), floor(time() / 86400), wantsUsual()
    if cache.cut ~= cut or cache.source ~= source or cache.day ~= day or cache.byUsual ~= byUsual then
        dropCosts()
        cache.cut, cache.source, cache.day, cache.byUsual = cut, source, day, byUsual
    end
    local key = charKey .. "#" .. recipeID
    local t = cache.recipe[key]
    if t == nil then
        local row
        t, row = buildRecipe(charKey, recipeID)
        t = t or false
        cache.recipe[key] = t
        if t then
            cache.rows[key] = row
            cache.est[key] = estimateCanMake(charKey, row)
        end
    end
    if not t then return nil end
    -- Time and live-count fields are refreshed on every call.
    local row = cache.rows[key]
    local live = ns.IsMe(charKey) and isLiveRecipe(recipeID)
    local left = Recipes.CooldownLeft(row)
    t.cdLeft = left
    if left and left > 0 then
        t.canMake, t.estimated = 0, not live
    else
        local n = live and Recipes.CraftableNow(recipeID) or nil
        if n then
            t.canMake, t.estimated = n, false
        else
            t.canMake, t.estimated = cache.est[key], true
        end
    end
    count = floor(tonumber(count) or 1)
    if count <= 1 then return t end
    local copy = {}
    for k, v in pairs(t) do copy[k] = v end
    copy.reagents = {}
    for i, r in ipairs(t.reagents) do
        local rc = {}
        for k, v in pairs(r) do rc[k] = v end
        rc.need = r.qty * count
        copy.reagents[i] = rc
    end
    return copy
end

-- Big professions: the first Cost.Recipe for every recipe of a skill line
-- is too much for one frame. Cost.Warm(charKey, skillLineID, onDone)
-- returns true when (nearly) all of them are in the cost cache, so a page
-- can build its list now. Otherwise it fills the cache over frames (once
-- per character and skill line, however often it is asked), returns false
-- and calls every onDone given meanwhile (each function once) when it is
-- finished; the page shows its loading state until then and asks again.
local WARM_INLINE = 40       -- fewer uncached recipes than this: build now
local WARM_PER_FRAME = 15
local warming = {}           -- "charKey|skillLineID" -> { waiters = { [fn] = true } }

function Cost.Warm(charKey, skillLineID, onDone)
    if not charKey or not skillLineID then return true end
    local wkey = tostring(charKey) .. "|" .. tostring(skillLineID)
    local job = warming[wkey]
    if not job then
        local todo = {}
        for _, e in ipairs(Recipes.List(charKey, skillLineID)) do
            local rid = tonumber(e.recipeID)
            if rid and cache.recipe[charKey .. "#" .. rid] == nil then todo[#todo + 1] = rid end
        end
        if #todo < WARM_INLINE then return true end
        job = { waiters = {} }
        warming[wkey] = job
        job.handle = ns.Spread(#todo, WARM_PER_FRAME, function(i)
            Cost.Recipe(charKey, todo[i])
        end, function()
            warming[wkey] = nil
            for fn in pairs(job.waiters) do ns.Call(fn, "craft cost warm done") end
        end, "craft cost warm")
    end
    if type(onDone) == "function" then job.waiters[onDone] = true end
    return false
end

-- True while Cost.Warm is filling the cache for this skill line.
function Cost.Warming(charKey, skillLineID)
    return warming[tostring(charKey) .. "|" .. tostring(skillLineID)] ~= nil
end

-- What one cost, for a selling rule's "cost" floor: what we paid or made it for
-- on average, else what crafting it costs now. -> copper, "basis" | "craft" | nil
function Cost.FloorCost(itemID)
    itemID = tonumber(itemID)
    if not itemID then return nil end
    local basis = Prices.GetCost and Prices.GetCost(itemID)
    basis = num(basis)
    if basis and basis > 0 then return basis, "basis" end
    local craft = Cost.CraftPrice(itemID)
    if craft then return craft, "craft" end
    return nil
end

local SOURCE_LABELS = { ah = "Auction house", vendor = "Vendor", craft = "Crafted" }
function Cost.SourceLabel(source, haveEnough)
    if haveEnough then return "Yours" end
    return source and SOURCE_LABELS[source] or nil
end

ns.Listen("PricesUpdated", costsChanged, "craft costs prices")
ns.Listen("VendorPricesUpdated", costsChanged, "craft costs vendor")
ns.Listen("InventoryChanged", costsChanged, "craft costs inventory")
ns.Listen("SettingsChanged", function(path)
    if path ~= "make.prices" then return end
    costsChanged()
    D.RepriceProfession()
end, "craft costs setting")
D.OnCraftPrices(costsChanged, "craft costs newest prices")

-- Usual prices in DaylightUI's profession window too, when that's the choice.
D.PriceProfession(function(itemID) return wantsUsual() and usual(itemID) or nil end)
local function reprice()
    if wantsUsual() then ns.Debounce("profession prices", 0.2, D.RepriceProfession, "profession prices") end
end
for _, signal in ipairs({ "PricesUpdated", "MarketChanged", "DataReady", "PlayerReady" }) do
    ns.Listen(signal, reprice, "profession prices")
end

local function recipesChanged()
    index = nil
    costsChanged()
end
ns.Listen("RecipesUpdated", recipesChanged, "craft costs recipes")
ns.Listen("MarketChanged", recipesChanged, "craft costs market")
ns.Listen("DataReady", recipesChanged, "craft costs data")
ns.Listen("PlayerReady", recipesChanged, "craft costs ready")
ns.Listen("CharForgotten", recipesChanged, "craft costs forgotten")

---------------------------------------------------------------------------
-- Crafted output to cost basis
---------------------------------------------------------------------------

local function keysOf(t, limit)
    local keys = {}
    for k in pairs(t) do
        if type(k) == "string" then keys[#keys + 1] = k end
    end
    table.sort(keys)
    if limit and #keys > limit then
        local n = #keys
        for i = n, limit + 1, -1 do keys[i] = nil end
        keys[#keys + 1] = "+" .. (n - limit)
    end
    return table.concat(keys, ",")
end

ns.On("TRADE_SKILL_ITEM_CRAFTED_RESULT", function(_, data)
    if type(data) ~= "table" then return end
    local itemID, qty = num(data.itemID), num(data.quantity)
    S.lastCrafted = { at = time(), keys = keysOf(data, 24), itemID = itemID, quantity = qty,
                      isEnchant = isTrue(data.isEnchant) }
    if not itemID or itemID <= 0 or not qty or qty <= 0 or isTrue(data.isEnchant) then return end
    if not Data.CanWrite() then return end
    local me = Data.CharKey()
    local recipeID
    -- The recipe being made, else the only one of ours that makes this item.
    local run = S.run
    if run and run.recipeID and (not run.stopped or GetTime() - run.stopped < AFTER_RUN) then
        local row = Recipes.Recipe(me, run.recipeID)
        if row and row.out == itemID then recipeID = run.recipeID end
    end
    if not recipeID then
        local found, many = nil, false
        for _, e in ipairs(Recipes.FindByOutput(itemID)) do
            if e.charKey == me then
                if found and found ~= e.recipeID then many = true end
                found = found or e.recipeID
            end
        end
        if not many then recipeID = found end
    end
    local t = recipeID and buildRecipe(me, recipeID, true)
    local cost = t and t.cost
    if not cost or cost <= 0 then return end
    Prices.AddCraftedCost(itemID, qty, cost)
end, "crafted cost")

---------------------------------------------------------------------------
-- Prices of everything a recipe makes or takes are kept
---------------------------------------------------------------------------

Data.AddKeepCheck(function(itemID)
    local idx = getIndex()
    return idx.out[itemID] ~= nil or idx.used[itemID] ~= nil
end)

---------------------------------------------------------------------------
-- Probe
---------------------------------------------------------------------------

ns.Probe.Register("recipes", function(add)
    local me = Data.CharKey()
    add("open: %s, line %s (%s), ready %s, someone else's %s, scan %s", tostring(S.open), tostring(S.live),
        tostring(S.liveName), tostring(S.ready), tostring(S.foreign), S.state)
    for _, i in ipairs(professionIndices() or {}) do
        local e = readProfession(i)
        if e then
            add("skill bar %s [%s]: %s/%s, spell %s, has a window %s", tostring(e.name), tostring(e.id),
                tostring(e.skill), tostring(e.max), tostring(e.spellID), tostring(e.craftUI))
        end
    end
    local sample
    for line, p in pairs(myProfs(false) or {}) do
        if type(p) == "table" then
            add("saved %s [%s]: %d recipes, read %s, read again: %s", tostring(p.name), tostring(line),
                countKeys(p.recipes), p.scannedAt and ((time() - p.scannedAt) .. " s ago") or "never",
                tostring(Recipes.NeedsRead(line) or "no"))
            if not sample and type(p.recipes) == "table" then sample = next(p.recipes) end
        end
    end
    local ls = S.lastScan
    if ls then
        add("last scan, line %s: %d ids, %d learned, %d in line%s%s", tostring(ls.line), ls.ids, ls.learned, ls.inLine,
            ls.narrowed and ", filtered list (merged)" or "", ls.fallback and ", line check kept none" or "")
    end
    for line, name in pairs(S.idKept) do
        add("kept %s [%s]: its id isn't on the skill bars, its name is", tostring(name), tostring(line))
    end
    add("GetAllRecipeIDs exists: %s (T20)", tostring(type(C_TradeSkillUI.GetAllRecipeIDs) == "function"))
    if sample then
        local live = readRecipe(sample, nil, nil, nil, true)
        add("recipe %d read now: %s, %d materials", sample, tostring(live.name), #live.reagents)
        local t = Cost.Recipe(me, sample)
        if t then
            add("  cost %s, sells for %s, profit %s, can make %s%s, materials without a price: %d", tostring(t.cost),
                tostring(t.sell), tostring(t.profit), tostring(t.canMake), t.estimated and " (estimate)" or "", #t.unpriced)
        end
    end
    local lc = S.lastCrafted
    add("last crafted: %s (T22)", lc and string.format("item %s x%s, enchant %s, fields %s", tostring(lc.itemID),
        tostring(lc.quantity), tostring(lc.isEnchant), lc.keys) or "nothing this session")
    add("vendor prices saved: %d", countKeys(Data.db and Data.db.vendor))
    add("profit goes by: %s prices%s", Cost.Newest() and "the newest" or "the usual",
        ns.Opt("make.prices") ~= "usual" and not Cost.Newest() and " (DaylightUI has none to give)" or "")
end)
