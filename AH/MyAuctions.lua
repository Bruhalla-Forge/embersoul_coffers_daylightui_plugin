-- EmberSoul Coffers: your auctions (GPL-3.0, see Core.lua).
--
-- The engine behind three things. It draws nothing; the Expired view is in
-- AH/RulesTab.lua.
--   * The saved list of what each character has up, sold and expired.
--   * Repost next: one press posts one expired item that is back in your bags, at
--     the price its rule (or else DaylightUI) sets. Held items are passed over.
--   * A chat line when someone undercuts one of your auctions.
--
-- Expired. An auction that is gone from your list at its end time ran out, or sold
-- just before. Unless the game said it ran out it is marked `guess` until the mailbox
-- tells: a sale letter for it removes it, a returned one confirms it and tells how many
-- came back, as part of a stack may have sold. An entry counts as in your bags only once
-- the mailbox was read after its end and no letter of its own lies there; until then
-- what you carry is other stock. The letters read are saved, as they may be taken long
-- before the auction house tells that the auction is gone.
--
-- Cancelled. An auction you cancel while it is undercut goes on the expired list too, marked
-- `cancelled`: its item comes back in the mail and is there to be posted again. Other
-- cancelled ones don't.
--
-- Our own posts. The game's list is read again once you pause. Until it shows the new
-- auction, that post stands in for it. A post without an answer may have gone up all the
-- same: the list is read soon after it, and its item is passed over until that tells.
--
-- Undercut. Judged as DaylightUI's My auctions does: your other characters don't
-- count, nor do as many cheaper ones as its leeway setting lets pass. It uses every
-- search result, and a scan's lowest price where no recent result says more, and asks
-- DaylightUI's queue for the price of your own items (and of expired ones in your bags)
-- one at a time, while its window is open, no item is open to buy and you are not
-- selling or reposting.
--
-- Posting happens only inside the press (A.RepostNext, A.Repost). Timers and
-- events here only read and ask for prices.
--
-- Saved: chars[me].auctions = { at = when the game last listed them, letters = { count,
-- list }: mailCount and mail below, owed: the entries of `owed` below that aren't in
-- list, list = { { itemID, qty, buyout = price each,
-- status = "active" | "sold" | "expired", endsAt, key (gear with a random suffix),
-- guess }, ... } }. An expired one may also have waits (it ran out for sure, but its
-- letter wasn't seen yet), seen (when it was last known to be up), lies and pays (its returned letter, or a payment on its way
-- that may be for it, was in the mailbox: how many letters there were in all then),
-- cancelled (you took it down; endsAt is when), and
-- sent = { qty, per, each, key, at, endsAt }: a post of it without an answer. A sold one
-- has at = when that was first known, seen as above, and paid once its sale letters were read:
-- one for each buyer. An auction gone before its end that you didn't cancel was sold too.
--
-- API
--   A.Expired() -> rows, those in your bags first:
--       { itemID, key, name, icon, quality, qty, each = last price each, endsAt, guess,
--         inBags, away = why what you carry isn't it | nil, have, now = the price it would
--         go up at | nil, ready = now is recent enough to post at, hours, held = why not | nil,
--         price = D.Sell.Price's answer | nil, unsure = its last post had no answer yet,
--         cancelled = you took it down after it was undercut, entry }
--   A.ToRepost() -> the rows of A.Expired that can go up again: in your bags, not held by a rule
--   A.NextExpired() -> the row the next press would post | nil
--   A.RepostNext(), A.Repost(row) -> ok, words   straight from a click or key press
--       only. words is what this press said in chat, nil when it simply posted
--   A.State() -> { confirm = bool, busy = bool, text }: what the next press does, in words
--   A.Forget(row)   takes a row off the expired list
--   A.Active() -> { { auctionID | nil (just posted), itemID, key, qty, each, endsAt, undercut = price | nil }, ... }
--   A.GetCounts() -> { active, worth, undercut, sold, soldValue (after the cut), expired, inBags,
--       due = the part of soldValue whose letter wasn't read yet, checked = the game listed your
--       auctions this session, checkedAt = when it last did | nil, compared = how many of those up
--       were held against the prices of others, priced = how many of those up can be, as they
--       have a price, undercutNames = up to three item names,
--       undercutItems = how many different items }
--   A.Ending(hours) -> { count, mine, first = seconds, by = { { charKey, name, isMe, count, first,
--       itemID, at = when their list was read }, ... } }
--       The auctions of every character on this market that end in the next `hours`, you first.
--       itemID: the one that ends first. first is nil without any.
--   A.Ended() -> { count, by = { { charKey, name, isMe, count, itemID }, ... } }
--       What waits in their mail: auctions up when last seen whose time is over, expired ones
--       and sales. Only a visit to that character's mailbox after the end clears one (its last
--       visit: chars[key].mailAt); a sale's gold needs an hour to get there, so a visit before
--       that hides it only until then. Dropped after 30 days, as the mail is gone by then.
--   A.Find(auctionID) -> itemID, qty | nil
-- Signal: AuctionsChanged when any of it changed.

local ADDON, ns = ...
if ns.idle then return end

local A, D, Data = ns.Auctions, ns.D, ns.Data

local MAX_EXPIRED = 200       -- expired entries kept. The oldest guesses go first, then the oldest
local EXPIRED_LIFE = 31 * 86400   -- the mail returns an item for 30 days
local MAIL_LIFE = 30 * 86400  -- after that the mail is gone
local GOLD_DELAY = 3600       -- a sale's gold is sent this long after it
local END_SLACK = 120         -- seconds around an auction's end that count as its end
local PRICE_FRESH = 110       -- seconds before we check a price again: just under D.Sell.FRESH
local SCAN_NEWER = 30         -- seconds a scan must come after a search to count instead of it
local QUIET = 4               -- seconds without a press before background requests go out again
local REREAD = 1.5            -- seconds after a post without an answer that your auctions are read
local SENT_WAIT = 60          -- seconds a post may be missing from a list read after it
local POST_LIFE = 60          -- seconds, plus one a piece, after which a post has no answer coming
local CANCEL_WAIT = 5         -- seconds after a cancel that a list may still show the auction
local LETTER_SAME = 3600      -- seconds two reads of one letter's end may differ
local MAX_LETTERS = 200       -- letters remembered
local CHECK_GAP = 1.5         -- seconds between two price checks of our own
local CHECK_MAX = 20          -- items checked on our own in a visit
local ALERT_GAP = 30          -- seconds between two undercut lines
local ALERT_NAMES = 3         -- items named in one
local COUNT_NAMES = 3         -- undercut items named in A.GetCounts
local RESULT_MAX = 100        -- search results read for one item

local open = false            -- the auction house, in whichever window
local live                    -- your auctions as the game listed them this session
local byID = {}               -- auctionID -> live row
local expired = {}            -- the saved entries with status "expired"
local loaded = false          -- expired was read from the saved list
local cancelled, sold = {}, {}   -- auctionID -> GetTime() when it was
local pulled = {}             -- auctionID -> the entry of an undercut auction you cancelled
local ranOut = {}             -- auctionID -> true
local errorAt = 0             -- GetTime() of the auction house's last refusal
local listedAt                -- time() of the last whole list
-- Our posts the game's list doesn't show yet: rows as in `live` without an auctionID,
-- with `at` and, for a post without an answer, `unsure` = its entry.
local sent = {}
-- Letters read: { kind, name, count, ends, at = first read, present, took, gone, used }.
-- kind: "expired", "removed" (cancelled, only while an entry may be waiting for one), "sale",
-- or "pending" for a sale whose gold comes with a later letter.
local mail = {}
local mailCount               -- letters waiting at the last read
local recordOf = {}           -- a letter of the last read -> its record in `mail`
-- Sold auctions, for their sale letters: { id, itemID, key, qty, paid, at = when first
-- known, seen = when it was last known to be up | nil, saved = its row in the saved list,
-- before this session's first list }.
local owed = {}

local checked = {}            -- itemID -> { at, failed }: our own price checks
local asking                  -- itemID being checked
local toCheck, checkCount, checkTicker = {}, 0, nil
local others = {}             -- "itemID" or "itemID:suffix" -> { lowest, tiers, own, at }
local scanned = {}            -- itemID -> { unit, at }: lowest price from a scan, until judged
local lastPress = -QUIET       -- GetTime() of the last press on Repost
local ahead = 0               -- checks a press may still lead to, for the presses after it

local confirming              -- the post the game wants a second press for
local posting                 -- the post on its way
local askedLow                -- { id = "key:unit" the player was warned about, at }
local judged = {}             -- auctionID -> true: its undercut was worked out this visit
local alerted, alertQueue, lastAlert = {}, {}, 0

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------

local function num(v)
    if ns.IsSecret(v) or v == nil then return nil end
    return tonumber(v)
end

local function changed() ns.Fire("AuctionsChanged") end

-- The price key: the item's ID, with the suffix number for "of the ..." gear.
local function keyOf(itemKey)
    local id = type(itemKey) == "table" and num(itemKey.itemID) or nil
    if not id then return nil end
    local suffix = num(itemKey.itemSuffix) or 0
    return suffix ~= 0 and string.format("%d:%d", id, suffix) or tostring(id), id
end

-- The suffix key of a row or a saved entry | nil for a plain item.
local function suffixKey(r)
    return r.key ~= tostring(r.itemID) and r.key or nil
end

-- An item's name without a suffix | nil: it was asked for, once.
local askedName = {}    -- itemID -> true: no answer yet, false: it came
local function plainName(itemID)
    local name = C_Item.GetItemNameByID(itemID)
    if not ns.IsSecret(name) and type(name) == "string" and name ~= "" then return name end
    if askedName[itemID] == nil then
        askedName[itemID] = true
        C_Item.RequestLoadItemDataByID(itemID)
    end
end

-- Fills in name (the suffix included), icon and quality from itemID and key.
local function look(row)
    local base, key = plainName(row.itemID), suffixKey(row)
    row.name = base and (key and D.Post.Name(key) or base) or "item " .. row.itemID
    row.icon = C_Item.GetItemIconByID(row.itemID)
    row.quality = C_Item.GetItemQualityByID(row.itemID)
    if ns.IsSecret(row.icon) then row.icon = nil end
    if ns.IsSecret(row.quality) then row.quality = nil end
    return row
end

---------------------------------------------------------------------------
-- The saved list
---------------------------------------------------------------------------

local function savedList()
    local c = Data.Char(false)
    local a = c and c.auctions
    if type(a) ~= "table" then return nil, nil end
    return type(a.list) == "table" and a.list or nil, a
end

-- The posts of an entry that ended without an answer, from an earlier session.
local function restoreSent(e)
    local s = e.sent
    if type(s) ~= "table" then return end
    local qty, per, each, at, endsAt = num(s.qty), num(s.per), num(s.each), num(s.at), num(s.endsAt)
    if not (qty and per and per > 0 and each and at and endsAt) then return end
    for _ = 1, math.min(qty / per, RESULT_MAX) do
        sent[#sent + 1] = { itemID = e.itemID, key = s.key or tostring(e.itemID), qty = per, each = each, status = "active",
            at = at, endsAt = endsAt, unsure = e }
    end
end

-- Notes a sold auction. r: its row, saved or from the list. seen: when it was last up, if
-- the row doesn't say.
local function owe(r, id, saved, seen)
    local s = { id = id, itemID = r.itemID, key = r.key, qty = r.qty, paid = r.paid, at = num(r.at) or time(),
        seen = num(r.seen) or seen, saved = saved }
    owed[#owed + 1] = s
    return s
end

local function load()
    expired, loaded, owed, pulled = {}, true, {}, {}
    local list, a = savedList()
    local letters = a and a.letters
    if type(letters) == "table" and type(letters.list) == "table" then mail, mailCount = letters.list, num(letters.count) end
    for i = #sent, 1, -1 do
        if sent[i].unsure then table.remove(sent, i) end
    end
    local now = time()
    for _, e in ipairs(list or {}) do
        if type(e) == "table" and e.status == "expired" and num(e.itemID) and (num(e.qty) or 0) > 0
                and not (num(e.endsAt) and now - e.endsAt > EXPIRED_LIFE) then
            expired[#expired + 1] = e
            restoreSent(e)
        elseif type(e) == "table" and e.status == "sold" and num(e.itemID) and num(e.qty) then
            owe(e, nil, e).at = num(e.at) or num(a.at) or now
        end
    end
    for _, s in ipairs(a and type(a.owed) == "table" and a.owed or {}) do
        if type(s) == "table" and num(s.itemID) and num(s.qty) then owe(s) end
    end
end

-- A sold auction from the list, or one that went as sold -> its entry in `owed`.
local function owedFor(r)
    for _, s in ipairs(owed) do
        if s.id == r.auctionID then return s end
    end
    -- The first list has no other way to tell that it is one of the saved rows.
    for _, s in ipairs(not live and owed or {}) do
        if s.saved and not s.id and s.itemID == r.itemID and s.qty == r.qty and suffixKey(s) == suffixKey(r) then
            s.id = r.auctionID
            return s
        end
    end
    local seen = listedAt
    if not live then
        local _, a = savedList()
        seen = a and num(a.at)
    end
    return owe(r, r.auctionID, nil, seen)
end

-- What still waits for a sale letter and has no row in the list | nil.
local function owedToSave()
    local out, now = {}, time()
    for _, s in ipairs(owed) do
        local listed = s.saved
        if live then listed = s.id and byID[s.id] end
        if not s.paid and not listed and now - s.at <= EXPIRED_LIFE then
            out[#out + 1] = { itemID = s.itemID, key = suffixKey(s), qty = s.qty, at = s.at, seen = s.seen }
        end
    end
    return #out > 0 and out or nil
end

-- Cancelled by you and not refused since: the list may still show it.
local function isCancelled(auctionID)
    local at = auctionID and cancelled[auctionID]
    return at ~= nil and errorAt < at
end

local function save()
    if not loaded or not Data.CanWrite() then return end
    local list, at = {}, listedAt
    if live then
        for _, r in ipairs(live) do
            if not isCancelled(r.auctionID) then
                local s = r.status == "sold" and owedFor(r)
                list[#list + 1] = { itemID = r.itemID, qty = r.qty, buyout = r.each, status = r.status, endsAt = r.endsAt,
                    key = suffixKey(r), paid = s and s.paid or nil, at = s and s.at or nil, seen = s and s.seen or nil }
            end
        end
    else
        -- The game hasn't listed your auctions yet: what was saved stands.
        local old, a = savedList()
        for _, e in ipairs(old or {}) do
            if type(e) == "table" and e.status ~= "expired" then list[#list + 1] = e end
        end
        at = a and a.at or time()
    end
    for _, e in ipairs(expired) do
        e.sent = nil
        list[#list + 1] = e
    end
    for _, p in ipairs(sent) do
        local e = p.unsure
        if e then
            e.sent = e.sent or { qty = 0, per = p.qty, each = p.each, key = p.key, at = p.at, endsAt = p.endsAt }
            e.sent.qty = e.sent.qty + p.qty
        end
    end
    Data.Char(true).auctions = { at = at, list = list, owed = owedToSave(),
        letters = #mail > 0 and { count = mailCount, list = mail } or nil }
end

local function addExpired(r, guess, seen)
    local e = { itemID = r.itemID, qty = r.qty, buyout = r.each or r.buyout, status = "expired",
        endsAt = r.endsAt and math.min(r.endsAt, time()), key = suffixKey(r),
        guess = guess or nil, waits = not guess or nil, seen = seen }
    expired[#expired + 1] = e
    if #expired <= MAX_EXPIRED then return e end
    for i, old in ipairs(expired) do
        if old.guess then
            table.remove(expired, i)
            return e
        end
    end
    table.remove(expired, 1)
    return e
end

-- An auction you cancelled is listed for another try when it was undercut.
local function pull(r)
    if not r.undercut or pulled[r.auctionID] then return end
    local e = addExpired(r, false, time())
    e.cancelled, e.endsAt = true, time()
    pulled[r.auctionID] = e
end

local function removeEntry(entry)
    for i = #expired, 1, -1 do
        if expired[i] == entry then return table.remove(expired, i) end
    end
end

-- n units of an entry went up again.
local function spend(e, n)
    e.qty = e.qty - math.min(e.qty, n)
    if e.qty <= 0 then removeEntry(e) end
end

-- Why an entry's units can't be in your bags, as far as the last look at the mailbox
-- tells | nil.
local MAILED = "it's still in your mail"
local MAY_HAVE_SOLD = "it may have sold: check your mail"
local CANCELLED = "Cancelled, in your mail"
local function awayWhy(e)
    local _, count, readAt, hidden = ns.Mail.Waiting()
    local why = e.guess and MAY_HAVE_SOLD or e.cancelled and CANCELLED or MAILED
    if num(e.endsAt) and (not readAt or readAt < e.endsAt) then return why end
    -- Letters past the ones the mailbox shows: its own may be among them.
    if hidden and (e.waits or e.guess) then return why end
    -- The same number as then: no letter left since they were read.
    if e.lies and e.lies == count then return e.cancelled and CANCELLED or MAILED end
    if e.pays and e.pays == count then return MAY_HAVE_SOLD end
end

-- Units posted elsewhere come off the expired list, oldest entries first: no more than
-- the bags now lack, and none that are still in the mail.
local function takeOff(itemID, key, qty)
    local listed = 0
    local function fits(e)
        return e.itemID == itemID and (e.key == nil or key == nil or e.key == key) and not awayWhy(e)
    end
    for _, e in ipairs(expired) do
        if fits(e) then listed = listed + e.qty end
    end
    qty = math.min(qty, listed - (key and D.Post.Most(key) or 0))
    local i = 1
    while qty > 0 and i <= #expired do
        local e = expired[i]
        if fits(e) then
            local n = math.min(qty, e.qty)
            qty, e.qty = qty - n, e.qty - n
        end
        if e.qty <= 0 then table.remove(expired, i) else i = i + 1 end
    end
end

---------------------------------------------------------------------------
-- What the mailbox says of the guesses
---------------------------------------------------------------------------

-- The kind of letter an entry's item comes back with.
local function returned(e) return e.cancelled and "removed" or "expired" end

-- Keeps the list in bounds: letters that left go first, then those not shown.
local function trimLetters()
    while #mail > MAX_LETTERS do
        local at, hidden
        for i, m in ipairs(mail) do
            if m.gone then at = i break end
            if not m.present then hidden = hidden or i end
        end
        table.remove(mail, at or hidden or 1)
    end
end

-- The letters of this read, told from the ones read before.
local function readLetters()
    local now = time()
    local _, count, _, hidden = ns.Mail.Waiting()
    mailCount, recordOf = count, {}
    for _, m in ipairs(mail) do m.present = false end
    local kinds = { sale = true, expired = true }
    for _, e in ipairs(expired) do kinds[returned(e)] = true end
    for _, l in ipairs(ns.Mail.Letters()) do
        if kinds[l.kind] and l.item then
            local count, known = l.count or 1, nil
            -- A sale is announced first; its gold comes with a letter of its own later.
            local kind = l.inv and l.inv.type == "seller_temp_invoice" and "pending" or l.kind
            for _, m in ipairs(mail) do
                if not m.present and not m.gone and m.kind == kind and m.name == l.item and m.count == count
                        and (not m.ends or not l.ends or math.abs(m.ends - l.ends) <= LETTER_SAME) then
                    -- Of several alike, one that was taken is the last to be still there.
                    known = known or m
                    if not m.took then
                        known = m
                        break
                    end
                end
            end
            if not known then
                known = { kind = kind, name = l.item, count = count, at = now }
                mail[#mail + 1] = known
            end
            known.ends, known.present = l.ends, true
            recordOf[l] = known
        end
    end
    for i = #mail, 1, -1 do
        local m = mail[i]
        -- With letters hidden, one that wasn't taken may only be out of sight.
        if not m.present and (m.took or not hidden) then m.gone = true end
        -- Nothing left to learn from it.
        if m.gone and (m.used or m.kind == "pending" or now - m.at > EXPIRED_LIFE) then table.remove(mail, i) end
    end
    trimLetters()
end

-- Whether every auction of an item we know of has the same suffix as r.
local function onlyOfItsKind(r)
    for _, list in ipairs({ expired, live or savedList() or {} }) do
        for _, o in ipairs(list) do
            if type(o) == "table" and o.itemID == r.itemID and suffixKey(o) ~= suffixKey(r) then return false end
        end
    end
    return true
end

-- -> fn(letter name): whether a letter that names this item may be for r. Gear with a
-- suffix is named in full there. UNVERIFIED: that it is. So the bare name will do too,
-- and any suffix while r's words aren't known, when no other suffix could be meant.
local function namedIn(r)
    local base, key = plainName(r.itemID), suffixKey(r)
    if not base then return function() return false end end
    if not key then return function(name) return name == base end end
    local full, sure = D.Post.Name(key)
    return function(name)
        if sure and name == full then return true end
        local loose = name == base or not sure and (name:sub(1, #base + 1) == base .. " " or name:sub(-#base) == base)
        return loose and onlyOfItsKind(r)
    end
end

-- Those of the letters that make up n together | nil.
local function makingUp(letters, n)
    local by, sums = { [0] = true }, { 0 }   -- a sum -> the letter that reached it first
    for _, m in ipairs(letters) do
        for i = 1, #sums do
            local sum = sums[i] + m.count
            if sum <= n and not by[sum] then
                by[sum] = m
                sums[#sums + 1] = sum
            end
        end
    end
    if not by[n] then return nil end
    local list = {}
    while n > 0 do
        list[#list + 1] = by[n]
        n = n - by[n].count
    end
    return list
end

-- The letters of a kind that make up n of r: one with just that many, else smaller
-- ones together -> list, how many they make up. r: an entry or a sold auction.
-- free(m): it may be taken.
local function lettersFor(kind, r, n, free)
    local named = namedIn(r)
    local list, sum, all, total = {}, 0, {}, 0
    for _, m in ipairs(mail) do
        if m.kind == kind and free(m) and named(m.name) then
            if m.count == n then return { m }, n end
            all[#all + 1], total = m, total + m.count
            if sum + m.count <= n then
                list[#list + 1] = m
                sum = sum + m.count
            end
        end
    end
    -- Enough of them, but the first ones don't add up: others may.
    local exact = sum < n and total >= n and makingUp(all, n)
    if exact then return exact, n end
    return list, sum
end

-- Whether a returned letter may be for an auction whose end passed since the last list.
local function forAnother(e, count)
    for _, r in ipairs(live or savedList() or {}) do
        if type(r) == "table" and r.status == "active" and r.itemID == e.itemID and suffixKey(r) == suffixKey(e)
                and r.qty == count and num(r.endsAt) and time() >= r.endsAt - END_SLACK then
            return true
        end
    end
    return false
end

-- A sale letter for the same item and amount means it sold, a returned one that it ran
-- out; a returned one with fewer, that the rest sold. Each letter speaks for one entry,
-- and not for one that was still up when the letter was read. Auctions known as sold
-- have the first claim to a sale letter. Several buyers of one auction make a letter each:
-- those count together, once each letter that fits an auction whole has gone to it.
-- -> true when something changed.
local function settleGuesses()
    local done = false
    local function use(list)
        for _, m in ipairs(list) do m.used = true end
    end
    local function exact(kind, r, free)
        local list = lettersFor(kind, r, r.qty, free)
        if #list ~= 1 or list[1].count ~= r.qty then return false end
        use(list)
        return true
    end
    -- Letters not spoken for that came after the entry was last seen up.
    local function freeFor(e)
        local from = num(e.seen) or 0
        return function(m) return not m.used and m.at >= from end
    end
    local function cameBack(e, qty)
        e.qty, e.guess, e.waits, done = qty, nil, nil, true
    end

    local function pay(s)
        s.paid, done = true, true
        if s.saved then s.saved.paid = true end
    end

    for _, s in ipairs(owed) do
        if not s.paid and exact("sale", s, function(m) return not m.used end) then pay(s) end
    end
    for _, field in ipairs({ "waits", "guess" }) do
        for i = #expired, 1, -1 do
            local e = expired[i]
            if e[field] and exact(returned(e), e, freeFor(e)) then cameBack(e, e.qty) end
        end
    end
    for i = #expired, 1, -1 do
        local e = expired[i]
        if e.guess or e.waits then
            local free, best = freeFor(e), nil
            local named = namedIn(e)
            for _, m in ipairs(mail) do
                if m.kind == returned(e) and free(m) and named(m.name) and m.count < e.qty
                        and (not best or m.count > best.count) and (e.cancelled or not forAnother(e, m.count)) then
                    best = m
                end
            end
            if best then
                use({ best })
                use((lettersFor("sale", e, e.qty - best.count, free)))
                cameBack(e, best.count)
            end
        end
    end
    for i = #expired, 1, -1 do
        local e = expired[i]
        if e.guess and exact("sale", e, freeFor(e)) then
            table.remove(expired, i)
            done = true
        end
    end
    for _, s in ipairs(owed) do
        if not s.paid then
            local list, sum = lettersFor("sale", s, s.qty, freeFor(s))
            if sum == s.qty then
                use(list)
                pay(s)
            end
        end
    end
    for i = #expired, 1, -1 do
        local e = expired[i]
        if e.guess then
            local list, sum = lettersFor("sale", e, e.qty, freeFor(e))
            if sum == e.qty then
                use(list)
                table.remove(expired, i)
                done = true
            end
        end
    end
    return done
end

-- Notes which entries have a letter lying in the mailbox, as of its last read.
local function placeLetters()
    if not mailCount then return end
    local taken = {}
    local function free(m) return m.present and not taken[m] end
    local function lying(kind, r)
        local list, sum = lettersFor(kind, r, r.qty, free)
        if sum ~= r.qty or kind ~= "pending" and #list ~= 1 then return nil end
        for _, m in ipairs(list) do taken[m] = true end
        return mailCount
    end
    for _, s in ipairs(owed) do
        if not s.paid then lying("pending", s) end
    end
    for i = #expired, 1, -1 do
        local e = expired[i]
        e.lies = lying(returned(e), e)
        e.pays = e.guess and lying("pending", e) or nil
    end
end

-- After a list: with no entry left to settle, the letters taken before it are for none of
-- the auctions still up. The first letters of a sale to several buyers wait for the rest.
local function dropLetters()
    for _, e in ipairs(expired) do
        if e.guess or e.waits then return end
    end
    local partOf = {}
    for _, s in ipairs(owed) do
        if not s.paid then partOf[#partOf + 1] = { named = namedIn(s), qty = s.qty, seen = num(s.seen) or 0 } end
    end
    local function isPart(m)
        for _, p in ipairs(m.kind == "sale" and not m.used and partOf or {}) do
            if m.count < p.qty and m.at >= p.seen and p.named(m.name) then return true end
        end
        return false
    end
    for i = #mail, 1, -1 do
        if mail[i].gone and not isPart(mail[i]) then table.remove(mail, i) end
    end
end

-- A name that came in may be the one in a letter read before.
ns.On("ITEM_DATA_LOAD_RESULT", function(_, itemID)
    itemID = num(itemID)
    if not itemID or not askedName[itemID] or not plainName(itemID) then return end
    askedName[itemID] = false
    ns.Debounce("auction names", 0.3, function()
        if loaded and settleGuesses() then
            placeLetters()
            save()
        end
        changed()
    end, "auction names")
end, "auction names")

---------------------------------------------------------------------------
-- Reading your auctions
---------------------------------------------------------------------------

-- An auction still up gives the price of one; a sold one's amount is the whole sale.
local function readOwned()
    local list, now = {}, time()
    for _, info in ipairs(C_AuctionHouse.GetOwnedAuctions() or {}) do
        local id, qty = num(info.auctionID), num(info.quantity)
        local key, itemID = keyOf(info.itemKey)
        if id and key and qty and qty > 0 then
            local amount, left = num(info.buyoutAmount), num(info.timeLeftSeconds)
            if amount and amount <= 0 then amount = nil end
            local isSold = num(info.status) == Enum.AuctionStatus.Sold
            list[#list + 1] = {
                auctionID = id, key = key, itemID = itemID, itemKey = info.itemKey, qty = qty,
                status = isSold and "sold" or "active", total = amount and (isSold and amount or amount * qty),
                each = amount and (isSold and math.floor(amount / qty) or amount),
                endsAt = not isSold and left and now + left or nil,
            }
        end
    end
    return list
end

-- The first list of a session against the saved one: what ran out or sold meanwhile. ->
-- the rows that were up then already, { [row] = true }.
local function compareWithSaved(list, now)
    local seen, known, early = {}, {}, {}
    local saved, a = savedList()
    local function id(r, each) return r.itemID .. "/" .. tostring(r.qty) .. "/" .. tostring(each) end
    for _, r in ipairs(list) do
        local k = id(r, r.each)
        seen[k] = seen[k] or {}
        table.insert(seen[k], r)
    end
    for _, e in ipairs(saved or {}) do
        if type(e) == "table" and e.status == "active" and num(e.itemID) and num(e.qty) then
            local k = id(e, e.buyout)
            local r = seen[k] and table.remove(seen[k], 1)
            if r then
                known[r] = true
            elseif num(e.endsAt) and now >= e.endsAt - END_SLACK then
                addExpired(e, true, a and num(a.at))
            elseif num(e.endsAt) then
                early[#early + 1] = e
            end
        end
    end
    -- Gone before its end: sold, unless it is listed as sold or part of it still stands.
    for _, e in ipairs(early) do
        local rest
        for _, r in ipairs(list) do
            if not known[r] and r.itemID == e.itemID and suffixKey(r) == suffixKey(e)
                    and (r.status == "sold" and r.qty == e.qty or r.status == "active" and r.each == e.buyout and r.qty < e.qty) then
                rest = r
                break
            end
        end
        if rest then known[rest] = true else owe(e, nil, nil, a and num(a.at)) end
    end
    return known
end

-- One of our own posts, shown by the list now.
local function claim(r)
    for i, p in ipairs(sent) do
        if p.itemID == r.itemID and p.each == r.each and r.qty <= p.qty then
            table.remove(sent, i)
            if p.unsure then
                spend(p.unsure, p.qty)
                ns.Print("%s x%d did go up at %s each.", look({ itemID = p.itemID, key = p.key }).name, p.qty, D.Money(p.each))
            end
            return true
        end
    end
    return false
end

-- Our posts the list doesn't show: a moment old they stand in for the auction, one
-- without an answer didn't go up, or went up and has ended since.
local function placeSent(list, now)
    for i = #sent, 1, -1 do
        local p = sent[i]
        local over = now >= p.endsAt - END_SLACK
        if over and not p.unsure then addExpired(p, true, p.at) end
        if over and p.unsure and p.qty >= p.unsure.qty then
            local e = p.unsure
            e.guess, e.waits, e.cancelled, e.endsAt, e.seen = true, nil, nil, math.min(p.endsAt, now), p.at
        end
        if over or p.unsure or now - p.at > SENT_WAIT then
            table.remove(sent, i)
        else
            list[#list + 1] = p
        end
    end
end

local function onOwned()
    if not open or not Data.ready then return end
    if not loaded then load() end
    -- More pages to come: a missing auction means nothing yet.
    if C_AuctionHouse.HasFullOwnedAuctionResults() == false then return end
    local list = readOwned()
    local now, new, known = time(), {}, {}
    for _, r in ipairs(list) do
        new[r.auctionID] = r
        local was = r.status == "active" and byID[r.auctionID]
        if was then r.undercut, r.compared = was.undercut, was.compared end
        if r.status == "sold" then
            owedFor(r)
        else
            -- Still up: the cancel was refused.
            local at, soldAt = cancelled[r.auctionID], sold[r.auctionID]
            if at and (errorAt >= at or GetTime() - at > CANCEL_WAIT) then
                cancelled[r.auctionID] = nil
                if pulled[r.auctionID] then removeEntry(pulled[r.auctionID]) end
                pulled[r.auctionID] = nil
            end
            if soldAt and GetTime() - soldAt > CANCEL_WAIT then sold[r.auctionID] = nil end
        end
    end
    if live then
        for id, old in pairs(byID) do
            if not new[id] then
                if old.status == "active" and not cancelled[id] then
                    if not sold[id] and (ranOut[id] or old.endsAt and now >= old.endsAt - END_SLACK) then
                        addExpired(old, not ranOut[id], listedAt)
                    elseif sold[id] or old.endsAt then
                        owedFor(old)   -- gone before its end
                    end
                elseif old.status == "active" and isCancelled(id) then
                    pull(old)
                end
                cancelled[id], sold[id], ranOut[id], pulled[id] = nil, nil, nil, nil
            end
        end
    else
        known = compareWithSaved(list, now)
    end
    for id, r in pairs(new) do
        if not byID[id] and not known[r] and not claim(r) and live and r.status == "active" then
            if posting and posting.itemID == r.itemID then
                posting.seen = posting.seen + r.qty   -- settled when the post ends
            else
                takeOff(r.itemID, r.key, r.qty)   -- posted from the Sell tab
            end
        end
    end
    placeSent(list, now)
    settleGuesses()
    placeLetters()
    dropLetters()
    listedAt = now
    live, byID = list, new
    save()
    A.PlanChecks()
    A.JudgeSoon()
    changed()
end

function A.Find(auctionID)
    local r = auctionID and byID[auctionID]
    if r then return r.itemID, r.qty end
end

ns.On("OWNED_AUCTIONS_UPDATED", onOwned, "your auctions")

ns.HookSecure(C_AuctionHouse, "CancelAuction", function(auctionID)
    auctionID = num(auctionID)
    if auctionID then cancelled[auctionID] = GetTime() end
end, "your auctions")
ns.On("AUCTION_HOUSE_SHOW_ERROR", function() errorAt = GetTime() end, "your auctions")
-- Also said when one of yours sells. UNVERIFIED (Tsold): seen by DaylightUI's author.
-- For a cancel of yours it may come without the auction's ID.
ns.On("AUCTION_CANCELED", function(_, auctionID)
    auctionID = num(auctionID)
    if auctionID and byID[auctionID] and not cancelled[auctionID] then
        sold[auctionID] = GetTime()
    elseif next(cancelled) then
        local one = auctionID and byID[auctionID]
        for _, r in ipairs(one and { one } or live or {}) do
            if isCancelled(r.auctionID) then pull(r) end
        end
        save()
        changed()
    end
end, "your auctions")
ns.On("AUCTION_HOUSE_AUCTIONS_EXPIRED", function(_, auctionID)
    auctionID = num(auctionID)
    if auctionID then ranOut[auctionID] = true end
end, "your auctions")

ns.Listen("LetterTaken", function(letter, took)
    local m = recordOf[letter]
    if m then m.took = took or nil end
end, "letters taken")

ns.Listen("MailChanged", function(isOpen)
    if not isOpen then
        for _, m in ipairs(mail) do
            if m.took then m.gone = true end
        end
        return
    end
    if not ns.Mail.IsReady() then return end
    if not loaded then load() end
    local had = #mail > 0
    readLetters()
    local settled = settleGuesses()
    placeLetters()
    if had or #mail > 0 or settled or #expired > 0 then save() end
    if settled or #expired > 0 then changed() end
end, "expired auctions and mail")

---------------------------------------------------------------------------
-- Lists for the pages
---------------------------------------------------------------------------

-- The bag lot an entry can be posted from -> key, how many | nil.
local function lotOf(e)
    if awayWhy(e) then return nil end
    if e.key then
        if not D.Post.Kind(e.key) then return nil end
        local have = D.Post.Most(e.key)
        return have > 0 and e.key or nil, have
    end
    local found = D.Post.Find(e.itemID)
    if found then return found.key, found.have end
end

-- Its last post had no answer and your auctions weren't read since.
local function isUnsure(entry)
    for _, p in ipairs(sent) do
        if p.unsure == entry then return true end
    end
    return false
end

local function rowOf(e)
    local row = look({ itemID = e.itemID, key = e.key, qty = e.qty, each = num(e.buyout), endsAt = num(e.endsAt),
        guess = e.guess == true, unsure = isUnsure(e), cancelled = e.cancelled == true, entry = e })
    local key, have = lotOf(e)
    row.key, row.have, row.inBags, row.away = key or e.key, have or 0, key ~= nil, awayWhy(e)
    if key then
        local p = D.Sell.Price(key)
        if p then
            row.price, row.now, row.ready, row.hours, row.held = p, p.unit or p.about, p.unit ~= nil, p.hours, p.held
        end
    end
    return row
end

function A.Expired()
    if not loaded and Data.ready then load() end
    local rows = {}
    for i, e in ipairs(expired) do
        rows[i] = rowOf(e)
        rows[i].at = i
    end
    table.sort(rows, function(a, b)
        if a.inBags ~= b.inBags then return a.inBags end
        if (a.held ~= nil) ~= (b.held ~= nil) then return a.held == nil end
        if (a.ready == true) ~= (b.ready == true) then return a.ready == true end
        if a.name ~= b.name then return a.name < b.name end
        return a.at < b.at
    end)
    return rows
end

function A.ToRepost()
    local out = {}
    for _, row in ipairs(A.Expired()) do
        if row.inBags and not row.held then out[#out + 1] = row end
    end
    return out
end

-- Why a press goes past this row | nil, and whether a new price check may change that.
local function skipWhy(row)
    if not row.inBags then
        return row.away == CANCELLED and "it was cancelled and is still in your mail" or row.away or "it isn't in your bags"
    end
    if row.unsure then return "its last post had no answer, and your auctions haven't been read since" end
    local p, c = row.price, checked[row.itemID]
    if not p then return "its price couldn't be worked out" end
    if p.held or p.reason == "none" then return p.why end
    if not p.unit and c and c.failed and GetTime() - c.at < PRICE_FRESH then return "its price couldn't be checked", true end
end

local function dropConfirm()
    confirming = nil
    D.Post.Forget()
end

-- The post waiting for its second press, while its item would still go up just so: a
-- rule changed since, or a new search, may say otherwise.
local function waitingConfirm()
    local p = confirming
    if not p then return nil end
    local now, listed = D.Sell.Price(p.key), false
    for _, e in ipairs(expired) do listed = listed or e == p.entry end
    if not listed or not D.Post.Waits() or awayWhy(p.entry) or GetTime() - p.pricedAt > D.Sell.FRESH
            or not now or now.unit ~= p.unit or (now.hours or 24) ~= p.hours then
        dropConfirm()
    end
    return confirming
end

-- -> the next row, and whether it is only there to have its price checked again.
local function nextRow()
    local again
    for _, row in ipairs(A.Expired()) do
        local why, retry = skipWhy(row)
        if not why then return row, false end
        if retry then again = again or row end
    end
    return again, again ~= nil
end

function A.NextExpired()
    local p = waitingConfirm()
    if p then return rowOf(p.entry) end
    return (nextRow())
end

function A.Forget(row)
    if type(row) == "table" and removeEntry(row.entry) then
        save()
        changed()
    end
end

-- The price that undercuts an auction, while it is up.
local function undercutNow(r)
    return not isCancelled(r.auctionID) and not (num(r.endsAt) and r.endsAt <= time()) and r.undercut or nil
end

function A.Active()
    local out = {}
    for _, r in ipairs(live or savedList() or {}) do
        if type(r) == "table" and r.status == "active" then
            out[#out + 1] = { auctionID = r.auctionID, itemID = r.itemID, key = r.key or tostring(r.itemID), qty = r.qty,
                each = r.each or r.buyout, endsAt = r.endsAt, undercut = undercutNow(r) }
        end
    end
    return out
end

-- Whether a sold auction's letter was read.
local function isPaid(r)
    if r.paid then return true end
    for _, s in ipairs(r.auctionID and owed or {}) do
        if s.id == r.auctionID then return s.paid == true end
    end
    return false
end

function A.GetCounts()
    if not loaded and Data.ready then load() end
    local n = { active = 0, worth = 0, undercut = 0, sold = 0, soldValue = 0, due = 0, expired = #expired, inBags = 0,
        checked = live ~= nil, checkedAt = live and listedAt or nil, compared = 0, priced = 0, undercutNames = {}, undercutItems = 0 }
    local named = {}
    for _, r in ipairs(live or savedList() or {}) do
        r = type(r) == "table" and r or {}   -- a damaged entry counts for nothing
        local each, qty = num(r.each or r.buyout) or 0, num(r.qty) or 0
        if r.status == "active" then
            n.active, n.worth = n.active + 1, n.worth + each * qty
            if each > 0 then n.priced = n.priced + 1 end
            if r.compared then n.compared = n.compared + 1 end
            if undercutNow(r) then
                n.undercut = n.undercut + 1
                if not named[r.key] then
                    named[r.key] = true
                    n.undercutItems = n.undercutItems + 1
                    if n.undercutItems <= COUNT_NAMES then
                        n.undercutNames[n.undercutItems] = look({ itemID = r.itemID, key = r.key }).name
                    end
                end
            end
        elseif r.status == "sold" then
            local value = math.floor((r.total or each * qty) * (1 - Data.Cut()))
            n.sold, n.soldValue = n.sold + 1, n.soldValue + value
            if not isPaid(r) then n.due = n.due + value end
        end
    end
    for _, e in ipairs(expired) do
        if lotOf(e) then n.inBags = n.inBags + 1 end
    end
    return n
end

-- A character's auctions, yours as the game last listed them -> list, when it was read, the
-- saved table | nil.
local function auctionsOf(e)
    local a = e.c and e.c.auctions
    a = type(a) == "table" and a or nil
    if e.isMe and live then return live, listedAt, a end
    return a and type(a.list) == "table" and a.list or {}, a and num(a.at), a
end

local function isUp(e, r)
    return type(r) == "table" and r.status == "active" and num(r.endsAt) ~= nil and not (e.isMe and isCancelled(r.auctionID))
end

function A.Ending(hours)
    local out, now = { count = 0, mine = 0, by = {} }, time()
    local till = now + (num(hours) or 1) * 3600
    for _, e in ipairs(Data.CharsOnMarket()) do
        local list, at = auctionsOf(e)
        local one = { charKey = e.charKey, name = e.name, isMe = e.isMe, count = 0, at = at }
        for _, r in ipairs(list) do
            if isUp(e, r) and r.endsAt > now and r.endsAt <= till then
                one.count = one.count + 1
                if not one.first or r.endsAt - now < one.first then one.first, one.itemID = r.endsAt - now, num(r.itemID) end
            end
        end
        if one.count > 0 then
            out.by[#out.by + 1] = one
            out.count = out.count + one.count
            if e.isMe then out.mine = one.count end
            out.first = math.min(out.first or one.first, one.first)
        end
    end
    return out
end

-- When a character last stood at a mailbox | nil: not known.
local function lastVisit(e)
    if e.isMe and ns.Mail.IsReady() then return time() end
    local c = e.c or {}
    local at, read = num(c.mailAt), type(c.mailWaiting) == "table" and num(c.mailWaiting.at) or nil
    return at and read and math.max(at, read) or at or read
end

function A.Ended()
    if not loaded and Data.ready then load() end
    local out, now = { count = 0, by = {} }, time()
    for _, e in ipairs(Data.CharsOnMarket()) do
        local list, at, a = auctionsOf(e)
        local visit = lastVisit(e)
        local one = { charKey = e.charKey, name = e.name, isMe = e.isMe, count = 0 }
        local function add(r)
            one.count = one.count + 1
            one.itemID = one.itemID or num(r.itemID)
        end
        local function waits(over, sure)
            if now - over > MAIL_LIFE then return false end
            return not visit or visit < over + (sure and 0 or END_SLACK)
        end
        local function ranOff(r)
            if r.cancelled then return end
            -- Without a guess or a wait its letter was seen.
            if waits(num(r.endsAt) or at or now, not r.guess and not r.waits) then add(r) end
        end
        local function sale(s)
            if s.paid then return end
            local since = num(s.at) or at or now
            -- After a visit that found the news of it, once the gold is there too.
            if waits(since, true) or now >= since + GOLD_DELAY and waits(since + GOLD_DELAY) then add(s) end
        end
        local mine = e.isMe and loaded
        for _, r in ipairs(list) do
            if isUp(e, r) then
                if r.endsAt <= now and waits(r.endsAt) then add(r) end
            elseif type(r) == "table" and not mine then
                if r.status == "expired" then ranOff(r) elseif r.status == "sold" then sale(r) end
            end
        end
        for _, r in ipairs(mine and expired or {}) do
            if not lotOf(r) then ranOff(r) end
        end
        for _, s in ipairs(mine and owed or a and type(a.owed) == "table" and a.owed or {}) do
            if type(s) == "table" then sale(s) end
        end
        if one.count > 0 then
            out.by[#out.by + 1] = one
            out.count = out.count + one.count
        end
    end
    return out
end

---------------------------------------------------------------------------
-- Price checks, through DaylightUI's queue, one at a time
---------------------------------------------------------------------------

local lookAhead

local function check(itemID)
    if asking or not D.Has("requests") then return false end
    asking = itemID
    local ok = D.Request({ itemID }, function(id, price, _, reason)
        if asking == id then asking = nil end
        if reason == "closed" or reason == "dropped" then return end
        checked[id] = { at = GetTime(), failed = price == nil and reason ~= "none" }
        lookAhead()
        A.JudgeSoon()
        changed()
    end, "price check")
    if not ok then asking = nil end
    return ok
end

local function fresh(itemID)
    local c = checked[itemID]
    return c ~= nil and GetTime() - c.at < PRICE_FRESH and c or nil
end

-- After a press: the price the next press needs. Rows found held on the way are passed.
lookAhead = function()
    if not open or posting or confirming or ahead <= 0 then return end
    local row, again = nextRow()
    if row and not again and not row.ready and check(row.itemID) then ahead = ahead - 1 end
end

-- Selling, buying and reposting need the line to themselves, and My auctions checks its
-- own. What you do in the game's own window can't be told, so nothing is asked then.
local function lineFree()
    local tab = D.Tab()
    return D.AuctionOpen() and not posting and GetTime() - lastPress >= QUIET
        and tab ~= "sell" and tab ~= "auctions" and not (tab == "buy" and D.Buy.Open())
end

local function stopChecks()
    if checkTicker then checkTicker:Cancel() end
    checkTicker = nil
end

local function checkNext()
    if not open or #toCheck == 0 then return stopChecks() end
    if asking or not lineFree() then return end
    local id = table.remove(toCheck, 1)
    if not fresh(id) then check(id) end
end

-- Once a visit: what you can repost, then your auctions, for undercuts.
local planned = {}
function A.PlanChecks()
    if not open or not D.Has("requests") then return end
    local function plan(itemID)
        if planned[itemID] or checkCount >= CHECK_MAX then return end
        planned[itemID] = true
        checkCount = checkCount + 1
        toCheck[#toCheck + 1] = itemID
    end
    for _, e in ipairs(expired) do
        if lotOf(e) then plan(e.itemID) end
    end
    if ns.Opt("alerts.undercut") ~= false or ns.Opt("todo.undercut") ~= false then
        for _, r in ipairs(live or {}) do
            if r.status == "active" and r.each then plan(r.itemID) end
        end
    end
    if #toCheck > 0 and not checkTicker then checkTicker = ns.NewTicker(CHECK_GAP, checkNext, nil, "price checks") end
end

---------------------------------------------------------------------------
-- Undercuts
---------------------------------------------------------------------------

-- What others ask, from the results the game holds: the lowest price and
-- { unit, qty } for each price. Units of yours and of your other characters are out;
-- `own` has the prices only they ask.
local function onCommodity(_, itemID)
    itemID = num(itemID)
    if not open or not itemID then return end
    local tiers, own, lowest = {}, {}, nil
    for i = 1, math.min(num(C_AuctionHouse.GetNumCommoditySearchResults(itemID)) or 0, RESULT_MAX) do
        local r = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
        local unit, qty = r and num(r.unitPrice), r and num(r.quantity)
        if unit and unit > 0 and qty then
            local yours = math.min(num(r.numOwnerItems) or 0, qty)
            local left = qty - yours
            -- One other seller at this price, and it is one of your characters.
            local sellers = (num(r.totalNumberOfOwners) or 1) - (yours > 0 and 1 or 0)
            if not ns.IsSecret(r.containsAccountItem) and r.containsAccountItem and sellers <= 1 then left = 0 end
            if left > 0 then
                tiers[#tiers + 1] = { unit = unit, qty = left }
                if not lowest or unit < lowest then lowest = unit end
            else
                own[unit] = true
            end
        end
    end
    others[tostring(itemID)] = { lowest = lowest, tiers = tiers, own = own, at = GetTime() }
    A.JudgeSoon()
end

local function onItem(_, itemKey)
    local _, itemID = keyOf(itemKey)
    if not open or not itemID then return end
    local found = {}
    for i = 1, math.min(num(C_AuctionHouse.GetNumItemSearchResults(itemKey)) or 0, RESULT_MAX) do
        local r = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
        local key = r and keyOf(r.itemKey)
        if key then
            local f = found[key] or { tiers = {}, own = {} }
            found[key] = f
            -- The price of one, however many the row holds.
            local unit, qty = num(r.buyoutAmount), math.max(1, num(r.quantity) or 1)
            local mine = ns.AnySecret(r.containsOwnerItem, r.containsAccountItem) or r.containsOwnerItem or r.containsAccountItem
            if unit and unit > 0 then
                if mine then
                    f.own[unit] = true
                else
                    f.tiers[#f.tiers + 1] = { unit = unit, qty = qty }
                    if not f.lowest or unit < f.lowest then f.lowest = unit end
                end
            end
        end
    end
    for key, f in pairs(found) do
        f.at = GetTime()
        others[key] = f
    end
    A.JudgeSoon()
end

ns.On("COMMODITY_SEARCH_RESULTS_UPDATED", onCommodity, "undercut check")
ns.On("ITEM_SEARCH_RESULTS_UPDATED", onItem, "undercut check")

-- A scan names only the lowest price, whoever asks it. A search's own lowest price
-- comes by here too, a moment after its results.
D.OnSeen(function(itemID, unit)
    if not open or not live then return end
    for _, r in ipairs(live) do
        if r.itemID == itemID and r.status == "active" then
            scanned[itemID] = { unit = unit, at = GetTime() }
            return A.JudgeSoon()
        end
    end
end, "undercut scan")

-- Prices you and your other characters ask for an item.
local function ownPrices(itemID)
    local set = {}
    for _, r in ipairs(live or {}) do
        if r.itemID == itemID and r.each then set[r.each] = true end
    end
    for _, e in ipairs(Data.CharsOnMarket()) do
        local a = not e.isMe and e.c and e.c.auctions
        for _, r in ipairs(type(a) == "table" and type(a.list) == "table" and a.list or {}) do
            if type(r) == "table" and r.itemID == itemID and r.buyout then set[r.buyout] = true end
        end
    end
    return set
end

-- -> the price that undercuts this auction, false (it doesn't), or nil (unknown).
local function undercutOf(r, leeway, theirs)
    local row = theirs[r.auctionID]
    if row and row.status == "few" then return false end
    local o, scan = others[r.key], scanned[r.itemID]
    if o and not (scan and scan.at - o.at > SCAN_NEWER) then
        if not o.lowest or o.lowest >= r.each then return false end
        local cheaper = 0
        for _, t in ipairs(o.tiers) do
            if t.unit < r.each then cheaper = cheaper + t.qty end
        end
        return cheaper > leeway and math.floor(o.lowest)
    end
    local seen = scan and scan.unit
    if not seen and row and row.status == "undercut" then return num(row.lowest) end
    if not seen or r.key ~= tostring(r.itemID) then return nil end
    if seen >= r.each then return false end
    -- How many are cheaper isn't known from a scan.
    if leeway > 0 or ownPrices(r.itemID)[seen] or o and o.own[seen] then return nil end
    return seen
end

local function sayAlerts()
    local list = {}
    for _, r in pairs(alertQueue) do
        if byID[r.auctionID] and r.undercut then list[#list + 1] = r end
    end
    alertQueue = {}
    if #list == 0 or not open or ns.Opt("alerts.undercut") == false then return end
    lastAlert = GetTime()
    if #list == 1 then
        local r = list[1]
        ns.Print("your %s is undercut: someone asks %s each, you ask %s.", look({ itemID = r.itemID, key = r.key }).name,
            D.Money(r.undercut), D.Money(r.each))
    elseif D.AuctionOpen() then
        ns.Print("%d of your auctions are undercut. My auctions shows which.", #list)
    else
        local names = {}
        for i, r in ipairs(list) do names[i] = look({ itemID = r.itemID, key = r.key }).name end
        table.sort(names)
        local more = #names - ALERT_NAMES
        ns.Print("%d of your auctions are undercut: %s%s.", #list, table.concat(names, ", ", 1, math.min(#names, ALERT_NAMES)),
            more > 0 and " and " .. more .. " more" or "")
    end
end

local function judge()
    if not live then return end
    local leeway, theirs = D.Post.Leeway(), {}
    for _, r in ipairs(D.Post.Rows()) do
        if r.auctionID and not r.isBid then theirs[r.auctionID] = r end
    end
    local any, moved, alerts = false, false, ns.Opt("alerts.undercut") ~= false
    for _, r in ipairs(live) do
        if r.status == "active" and r.each and r.auctionID and not cancelled[r.auctionID] then
            local price = undercutOf(r, leeway, theirs)
            if price ~= nil then
                moved = moved or (r.undercut or false) ~= price
                moved = moved or not r.compared
                r.undercut, r.compared, judged[r.auctionID] = price or nil, true, true
            end
            -- Again only when it got cheaper still.
            price = judged[r.auctionID] and r.undercut
            if alerts and price and (not alerted[r.key] or price < alerted[r.key]) then
                alerted[r.key] = price
                alertQueue[r.key] = r
                any = true
            end
        end
    end
    scanned = {}
    if any then
        ns.Debounce("undercut alert", math.max(2, ALERT_GAP - (GetTime() - lastAlert)), sayAlerts, "undercut alert")
    end
    if moved then changed() end
end

-- A moment later, so the search behind a scan's price and My auctions' own
-- answer are in.
function A.JudgeSoon()
    if live and open then ns.Debounce("undercut", 1, judge, "undercut check") end
end

ns.Listen("SettingsChanged", function(path)
    if path ~= "alerts" and path ~= "alerts.undercut" and path ~= "todo" and path ~= "todo.undercut" then return end
    A.PlanChecks()
    A.JudgeSoon()
end, "undercut setting")

---------------------------------------------------------------------------
-- Reposting: one press, one post
---------------------------------------------------------------------------

local WHY = {
    closed = "open the auction house first.",
    off = "reposting needs DaylightUI's auction house.",
    nobags = "it isn't in your bags anymore.",
    moved = "it moved in your bags. Press again.",
    count = "there are fewer in your bags than a moment ago. Press again.",
    unknown = "the game is still loading that item. Press again in a moment.",
    nothing = "nothing is waiting to be confirmed. Press again.",
}

-- Another request holds the auction house's line, so nothing was tried.
local BUSY = { busy = true, late = true, throttled = true }

-- Says it in chat and hands it back for the page's own line.
local function say(ok, fmt, ...)
    ns.Print(fmt, ...)
    return ok, string.format(fmt, ...)
end

local function failText(p, reason, detail)
    if BUSY[reason] then return say(false, "one moment, the auction house is busy. Press Repost again for %s.", p.name) end
    local text = type(detail) == "string" and detail ~= "" and detail or nil
    if text then return say(false, "%s wasn't posted: %s", p.name, text) end
    return say(false, "%s wasn't posted: %s", p.name, WHY[reason] or "the auction house refused it.")
end

-- Posts that ended without the game's word on them: they may have gone up.
local UNSURE = { timeout = true, closed = true, dropped = true }

-- n units of a post, until the game's list shows them. Gear makes an auction for each.
local function addSent(p, n, unsure)
    local per = p.kind == "item" and 1 or n
    for _ = 1, n / per do
        local r = { itemID = p.itemID, key = p.key, qty = per, each = p.unit, status = "active", at = time(),
            endsAt = time() + p.hours * 3600, unsure = unsure }
        sent[#sent + 1] = r
        if live and not unsure then live[#live + 1] = r end
    end
end

local function anyUnsure()
    for _, p in ipairs(sent) do
        if p.unsure then return true end
    end
    return false
end

-- The list again once you pause, or soon when an item waits for what it tells. A read
-- that fails is tried again while one waits.
local rereading   -- "quiet" | "soon" | nil
local function reread(soon)
    if rereading == "soon" then return end
    rereading = soon and "soon" or "quiet"
    ns.Debounce("auctions reread", soon and REREAD or QUIET, function()
        rereading = nil
        if not open then return end
        D.Post.Refresh(function(list)
            if not list and open and anyUnsure() then reread() end
        end)
    end, "your auctions again")
end

-- A press on Repost: what runs in the background waits, so the next press finds the line free.
local function pressed()
    lastPress, ahead = GetTime(), CHECK_MAX
    if rereading == "quiet" then reread() end
end

local function finished(p, ok, reason, detail)
    if posting == p then posting = nil end
    p.done = true
    local unsure = not ok and UNSURE[reason] == true
    local made = ok and p.qty or type(detail) == "table" and num(detail.made) or p.made
    if unsure then made = math.max(made, p.seen) end
    made = math.min(made, p.qty)
    if made > 0 then
        spend(p.entry, made)
        if made > p.seen then addSent(p, made - p.seen) end
        ns.Print("reposted %s x%d at %s each.", p.name, made, D.Money(p.unit))
    end
    if p.seen > made then takeOff(p.itemID, p.key, p.seen - made) end
    if unsure and made < p.qty then
        addSent(p, p.qty - made, p.entry)
        say(false, "no answer came for %s x%d, so it may be up already. Your auctions are read before it can be posted again.",
            p.name, p.qty - made)
    elseif made == 0 or not ok and reason ~= "stopped" then
        failText(made > 0 and { name = "the rest of " .. p.name } or p, reason, detail)
    end
    save()
    if made > 0 or unsure then reread(unsure) end
    lookAhead()
    changed()
end

-- Gear posted several at once: how many went up, should the rest fail.
ns.On("AUCTION_MULTISELL_UPDATE", function(_, made)
    if posting then posting.made = num(made) or posting.made end
end, "repost progress")

-- What a post or a confirm said at once.
local function answered(p, ok, reason, detail)
    if ok then
        -- Its end may have come during the call already.
        if not p.done then posting, p.sentAt = p, GetTime() end
        changed()
        return true
    elseif reason == "confirm" then
        confirming = p
        changed()
        return say(true, "the game asks you to confirm %s x%d at %s each. Press Repost again.", p.name, p.qty, D.Money(p.unit))
    end
    changed()
    if not p.done then return failText(p, reason, detail) end
    return false
end

-- Tries one row. again: also when its last price check failed. -> used, then what the
-- press said (used) or why the row is passed over.
local function tryRow(row, again)
    local why, retry = skipWhy(row)
    if why and not (again and retry) then
        if row.unsure then reread(true) end
        return false, why, retry
    end
    local p = row.price
    local unit = p.unit
    if not unit then
        if not (check(row.itemID) or asking) then return false, "its price couldn't be checked" end
        askedLow = nil
        return true, say(true, retry and "the price of %s couldn't be checked. Trying once more: press Repost again in a moment."
            or "checking the price of %s. Press Repost again in a moment.", row.name)
    end
    local qty = math.min(row.qty, D.Post.Most(row.key))
    if qty < 1 then return false, "it isn't in your bags" end
    local lowID = row.key .. ":" .. unit
    if p.low and not (askedLow and askedLow.id == lowID and GetTime() - askedLow.at <= D.Sell.FRESH) then
        askedLow = { id = lowID, at = GetTime() }
        return true, say(true, "%s x%d at %s each: %s Press Repost again to post it anyway.", row.name, qty, D.Money(unit),
            (p.low:gsub("%s*Click Post again[^%.]*%.?%s*$", "")))
    end
    local post = { entry = row.entry, itemID = row.itemID, key = row.key, name = row.name, qty = qty, unit = unit, seen = 0, made = 0,
        hours = p.hours or 24, kind = D.Post.Kind(row.key), pricedAt = GetTime() - (p.age or 0) }
    -- Restricted: this press's one call.
    local ok, reason, detail = D.Post.Send(row.key, qty, unit, post.hours, function(...)
        if not post.done then finished(post, ...) end
    end)
    if ok or not BUSY[reason] then askedLow = nil end   -- not tried: the answer stands
    return true, answered(post, ok, reason, detail)
end

-- -> nil when a post can start, else what stops it.
local function blocked()
    if not open then return "open the auction house to repost." end
    if not D.Has("post") or not D.Has("sell") then return WHY.off end
    if posting and GetTime() - posting.sentAt > POST_LIFE + posting.qty then finished(posting, false, "timeout") end
    if posting then return "the last one is still being posted. Press again in a moment." end
end

local function confirm()
    local p = confirming
    confirming = nil
    -- Restricted: this press's one call.
    local ok, reason, detail = D.Post.Confirm()
    if not ok and BUSY[reason] then confirming = p end
    return answered(p, ok, reason, detail)
end

-- One row, from its own button.
function A.Repost(row)
    local stop = blocked()
    if stop then return say(false, "%s", stop) end
    if type(row) ~= "table" then return false end
    pressed()
    local p = waitingConfirm()
    if p and p.entry == row.entry then return confirm() end
    dropConfirm()
    local used, a, b = tryRow(row, true)
    if used then return a, b end
    return say(false, "%s: %s.", row.name, a)
end

function A.RepostNext()
    local stop = blocked()
    if stop then return say(false, "%s", stop) end
    pressed()
    if waitingConfirm() then return confirm() end
    local rows = A.Expired()
    local passed, first, failed = 0, nil, nil
    for _, row in ipairs(rows) do
        if row.inBags then
            local used, a, b = tryRow(row)
            if used then return a, b end
            if b then failed = failed or row end
            passed = passed + 1
            first = first or (row.name .. ": " .. a .. ".")
        end
    end
    -- Nothing else to post: the one whose price check failed gets another.
    if failed then
        local used, a, b = tryRow(failed, true)
        if used then return a, b end
    end
    if passed == 1 then return say(false, "nothing to repost. %s", first) end
    if passed > 1 then return say(false, "nothing to repost: %d items are passed over. %s", passed, first) end
    if #rows > 0 then return say(false, "your expired items aren't in your bags. Collect your mail first.") end
    return say(false, "nothing to repost.")
end

function A.State()
    if waitingConfirm() then
        return { confirm = true, busy = false, text = string.format("Press again to confirm %s x%d at %s each.",
            confirming.name, confirming.qty, D.Money(confirming.unit)) }
    end
    if posting then return { confirm = false, busy = true, text = "Posting " .. posting.name .. "..." } end
    local row = A.NextExpired()
    local text
    if row then
        text = string.format("Next: %s x%d%s", row.name, math.min(row.qty, row.have),
            row.ready and " at " .. D.Money(row.now) .. " each" or "")
    elseif #expired == 0 then
        text = "Nothing has expired."
    elseif anyUnsure() then
        text = "The last post had no answer. Your auctions are being read to see if it went up."
    else
        text = "Nothing to repost: the rest is held by a rule or still in the mail."
    end
    return { confirm = false, busy = false, text = text }
end

ns.KeyButton("repostNext", function() A.RepostNext() end)

---------------------------------------------------------------------------
-- Opening, closing, login
---------------------------------------------------------------------------

local function visit(isOpen)
    open = isOpen
    stopChecks()
    toCheck, checkCount, planned, asking = {}, 0, {}, nil
    checked, others, scanned, judged, alerted, alertQueue = {}, {}, {}, {}, {}, {}
    if posting then finished(posting, false, "closed") end
    dropConfirm()
    askedLow, ahead = nil, 0
    changed()
end

ns.On("AUCTION_HOUSE_SHOW", function()
    if not open then visit(true) end
end, "your auctions open")
ns.On("AUCTION_HOUSE_CLOSED", function()
    if open then visit(false) end
end, "your auctions closed")
-- A post still on its way is saved as one without an answer.
ns.On("PLAYER_LOGOUT", function()
    if not posting then return end
    open = false
    finished(posting, false, "closed")
end, "your auctions logout")

ns.Listen("PlayerReady", function()
    load()
    changed()
end, "your auctions login")

-- An expired item came out of the mail, or went.
ns.Listen("InventoryChanged", function()
    if #expired == 0 then return end
    ns.Debounce("auctions bags", 0.5, function()
        A.PlanChecks()
        changed()
    end, "your auctions bags")
end, "your auctions bags")

---------------------------------------------------------------------------
-- Probe
---------------------------------------------------------------------------

ns.Probe.Register("auctions", function(add)
    local n = A.GetCounts()
    add("listed this session: %s; up %d worth %s, undercut %d, sold %d for %s, expired %d (%d in bags)", tostring(live ~= nil),
        n.active, D.Money(n.worth, { color = false }), n.undercut, n.sold, D.Money(n.soldValue, { color = false }),
        n.expired, n.inBags)
    for i, r in ipairs(live or {}) do
        if i > 8 then break end
        add("  %s %s x%d at %s, ends %s, others from %s", r.status, r.key, r.qty, tostring(r.each),
            r.endsAt and date("%m-%d %H:%M", r.endsAt) or "-", tostring(others[r.key] and others[r.key].lowest))
    end
    for i, row in ipairs(A.Expired()) do
        if i > 8 then break end
        add("  expired %s x%d%s, in bags %d, would post at %s for %s h, held: %s", tostring(row.key or row.itemID), row.qty,
            row.guess and " (guess)" or "", row.have, tostring(row.now), tostring(row.hours), tostring(row.held))
    end
    if open then add("whole list read: %s", tostring(C_AuctionHouse.HasFullOwnedAuctionResults())) end
    local soon, over = A.Ending(24), A.Ended()
    add("ending within a day %d, ended %d on %d characters; compared %d, last read %s", soon.count, over.count, #over.by,
        n.compared, n.checkedAt and date("%H:%M", n.checkedAt) or "never")
    add("price checks left: %d, leeway %d, %s", #toCheck, D.Post.Leeway(), A.State().text)
end)
