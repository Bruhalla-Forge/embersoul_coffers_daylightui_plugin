-- EmberSoul Coffers: watching the mail (GPL-3.0, see Core.lua).
--
-- Only listens: no letter is taken, sent, returned or deleted here. Whichever
-- window you use (DaylightUI's, the game's, another addon's) makes the same game
-- calls, and hooks behind those tell the ledger what is about to move:
--   * TakeInboxMoney and AutoLootMailItem: a letter's gold, by what kind of letter
--     it is (auction sale, outbid refund, from another player, from one of the player's
--     own characters, other);
--   * TakeInboxItem and AutoLootMailItem on a cash on delivery letter: the payment;
--   * SendMail: the gold sent and the postage.
-- An auction sale's invoice also shows the auction house's real cut.
--
-- Kinds: "sale", "bought", "expired", "removed" (canceled), "refund", "player",
-- "cod", "gm", "other".
--
-- Saved: chars[me].mailAt = when this character was last at a mailbox, written as it opens
-- and as it closes, so a look at an empty one counts too; chars[me].mailWaiting = { copper, count, at, hidden = true when the inbox
-- didn't show every letter }, and client.ahCutPct / client.ahCutMeasured once the cut was measured.
--
-- API
--   Mail.IsOpen(), Mail.IsReady() (the inbox was read this visit)
--   Mail.Waiting(charKey | nil) -> copper, letters, read at, hidden (some letters weren't
--       shown at that read); nil when never read
--   Mail.Letters() -> the letters of the last read, {} away from a mailbox. Each:
--       { index, sender, subject, money, cod, items, kind, item, count, ends, inv }. item (its
--       plain name) and count (auction letters) may be nil, as may ends: the time() the
--       letter runs out, right to about an hour. inv: an auction letter's invoice; type
--       "seller_temp_invoice" is a sale whose gold is still to come. Don't change them.
--   Mail.Summary() -> { shown, total, money, items, kinds = { [kind] = { n, money } } } | nil
--   Mail.CutText() -> "5% (measured)"
-- Signals: MailChanged(open) when the mailbox opens or closes and after each read.
-- LetterTaken(letter, took) as an auction letter of the last read is taken; took = false:
-- that failed.

local ADDON, ns = ...
if ns.idle then return end

local Mail, Ledger, Data = ns.Mail, ns.Ledger, ns.Data

local TAKE_TTL = 5         -- seconds a take's gold may need to arrive
local CONFIRM_TTL = 120    -- the same while the game asks you about a stranger

local open, ready = false, false
local letters              -- the last read's letters
local lettersShown         -- how many the inbox showed at that read
local summary
local ahSenders = {}       -- who auction letters came from this session
local lastTake             -- { tag, at, letter }
local lastTook             -- the auction letter taken last
local sending              -- { tag, confirm }: a letter on its way out
local postage              -- the postage of the letter being written, without its gold
local attached             -- the gold last put on it
local tagCount = 0
local lastInvoice, lastBooked   -- for the probe

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------

local function num(v)
    if ns.IsSecret(v) or v == nil then return nil end
    return tonumber(v)
end

local function str(v)
    if ns.IsSecret(v) or type(v) ~= "string" or v == "" then return nil end
    return v
end

local function flag(v)
    if ns.IsSecret(v) then return false end
    return v and true or false
end

local function coins(v) return math.max(0, math.floor(num(v) or 0)) end

-- A game function's results, or nothing when it is missing or errors.
local function results(ok, ...)
    if ok then return ... end
end
local function call(name, ...)
    local fn = _G[name]
    if type(fn) ~= "function" then return nil end
    return results(pcall(fn, ...))
end

local function newTag(kind)
    tagCount = tagCount + 1
    return kind .. tagCount
end

---------------------------------------------------------------------------
-- What a letter is
---------------------------------------------------------------------------

-- A pattern from one of the game's "...: %s" subjects, or nil.
local function subjectPattern(fmt)
    if type(fmt) ~= "string" or not fmt:find("%s", 1, true) then return nil end
    local p = fmt:gsub("([%^%$%(%)%.%[%]%*%+%-%?%%])", "%%%1")
    p = p:gsub("%%%%s", "(.+)")
    return "^" .. p .. "$"
end

-- UNVERIFIED (T28): these texts are not in our copy of the game's code; DaylightUI
-- uses the same names. A missing one only means letters are told by their invoice.
local SUBJECTS = {}
for _, e in ipairs({
    { "AUCTION_SOLD_MAIL_SUBJECT", "sale" }, { "AUCTION_WON_MAIL_SUBJECT", "bought" },
    { "AUCTION_EXPIRED_MAIL_SUBJECT", "expired" }, { "AUCTION_REMOVED_MAIL_SUBJECT", "removed" },
    { "AUCTION_OUTBID_MAIL_SUBJECT", "refund" },
}) do
    local p = subjectPattern(_G[e[1]])
    if p then SUBJECTS[#SUBJECTS + 1] = { p, e[2] } end
end

-- -> kind, item name, how many. A stack's subject ends in its amount: "Silk Cloth (20)".
-- UNVERIFIED (T28): that ending; without one the amount is nil.
local function subjectKind(subject)
    for _, e in ipairs(subject and SUBJECTS or {}) do
        local item = subject:match(e[1])
        if item then
            local name, count = item:match("^(.-)%s*%((%d+)%)$")
            if name and name ~= "" then return e[2], name, tonumber(count) end
            return e[2], item
        end
    end
end

-- One letter's header, or nil. sig finds it again: sender, subject and the hour
-- it runs out.
local function header(i)
    local _, _, sender, subject, money, cod, days, items, _, _, _, canReply, isGM, firstQty = call("GetInboxHeaderInfo", i)
    sender, subject, days = str(sender), str(subject), num(days)
    if not (sender or subject or days) then return nil end
    return {
        index = i, sender = sender, subject = subject, money = coins(money), cod = coins(cod), items = coins(items),
        ends = days and time() + math.floor(days * 86400) or nil, canReply = flag(canReply), isGM = flag(isGM), firstQty = num(firstQty),
        sig = tostring(sender) .. "|" .. tostring(subject) .. "|" .. (days and math.floor(days * 24) or "?"),
    }
end

-- An auction letter's invoice, or nil.
local function invoice(i)
    local kind, item, _, bid, _, deposit, cut, _, _, _, count = call("GetInboxInvoiceInfo", i)
    kind = str(kind)
    if not kind then return nil end
    local inv = { type = kind, item = str(item), bid = num(bid), deposit = num(deposit), cut = num(cut), count = num(count) }
    if kind == "seller" then lastInvoice = inv end
    return inv
end

-- -> kind, invoice, item name, how many by its subject
local function letterKind(h)
    if h.isGM then return "gm" end
    if h.cod > 0 then return "cod" end
    local inv = invoice(h.index)
    local kind, item, count = subjectKind(h.subject)
    if inv then
        if inv.type == "buyer" then
            kind = "bought"
        elseif inv.type == "seller" or inv.type == "seller_temp_invoice" then
            kind = "sale"
        end
        item = inv.item or item
    end
    if kind then
        if h.sender then ahSenders[h.sender] = true end
        return kind, inv, item, count
    end
    if h.canReply then return "player" end
    if h.money > 0 and h.sender and ahSenders[h.sender] then return "refund" end
    return "other"
end

---------------------------------------------------------------------------
-- Reading the inbox
---------------------------------------------------------------------------

local function saveWaiting()
    if not summary or not Data.CanWrite() then return end
    Data.Char(true).mailWaiting = { copper = summary.money, count = summary.total, at = time(),
        hidden = summary.shown < summary.total or nil }
end

-- A payment announced for a letter that is still there stays with it. Of several alike
-- it's only known which is which while none has left.
local function keepTags(before, after)
    local old, new = {}, {}
    for _, side in ipairs({ { before, old }, { after, new } }) do
        for _, l in ipairs(side[1] or {}) do
            if l.cod > 0 then
                local list = side[2][l.sig] or {}
                side[2][l.sig] = list
                list[#list + 1] = l
            end
        end
    end
    for sig, list in pairs(new) do
        for i, l in ipairs(old[sig] and #old[sig] == #list and list or {}) do l.codTag = old[sig][i].codTag end
    end
end

local function readInbox()
    local before = letters
    local shown, total = call("GetInboxNumItems")
    shown = coins(shown)
    total = math.max(shown, coins(total))
    letters, lettersShown = {}, shown
    summary = { shown = shown, total = total, money = 0, items = 0, kinds = {} }
    for i = 1, shown do
        local h = header(i)
        if h then
            local inv, item, count
            h.kind, inv, item, count = letterKind(h)
            h.inv, h.item, h.count = inv, item, inv and inv.count or count or h.firstQty
            letters[#letters + 1] = h
            summary.money, summary.items = summary.money + h.money, summary.items + h.items
            local k = summary.kinds[h.kind]
            if not k then
                k = { n = 0, money = 0 }
                summary.kinds[h.kind] = k
            end
            k.n, k.money = k.n + 1, k.money + h.money
        end
    end
    keepTags(before, letters)
    saveWaiting()
end

-- After every change, only the totals: the full read may come after the mailbox closed.
local function readTotals()
    if not summary then return end
    local shown, total = call("GetInboxNumItems")
    shown = coins(shown)
    local money = 0
    for i = 1, shown do
        local h = header(i)
        if h then money = money + h.money end
    end
    summary.money, summary.shown, summary.total = money, shown, math.max(shown, coins(total))
    saveWaiting()
end

-- One the auction house sent for an auction of yours; a purchase is not one.
local function isAuctionLetter(l) return l.kind == "sale" or l.kind == "expired" or l.kind == "removed" end

-- The letter as the last read had it: hooks run after the game's call, when its
-- gold may already read as gone. Several can look the same (three sales of one item
-- in an hour). While none has left the inbox since that read, the place in it tells
-- them apart; after that the next one alike whose gold wasn't taken (gold), or whose
-- cash on delivery wasn't announced (payment), is meant.
local function remembered(index, h, gold, payment)
    local inPlace = not h or coins((call("GetInboxNumItems"))) == lettersShown
    for _, l in ipairs(letters or {}) do
        local alike = not h or l.sender == h.sender and l.subject == h.subject
        if inPlace and l.index == index and alike then
            return not (gold and l.taken) and l or nil
        elseif not inPlace and l.sig == h.sig and l.index >= index and not (gold and l.taken)
                and not (l.took and isAuctionLetter(l))
                and not (payment and l.codTag and h.cod > 0) then
            return l
        end
    end
end

---------------------------------------------------------------------------
-- The auction house's cut
---------------------------------------------------------------------------

-- From a sale big enough to read a whole percent.
local function measureCut(inv)
    local bid, cut = inv.bid, inv.cut
    if not bid or not cut or bid < 2000 or cut <= 0 or cut >= bid then return end
    local exact = cut * 100 / bid
    local pct = math.floor(exact + 0.5)
    if math.abs(exact - pct) > 0.15 or pct < 1 or pct > 50 or not Data.CanWrite() then return end
    Data.db.client.ahCutPct, Data.db.client.ahCutMeasured = pct, true
end

function Mail.CutText()
    local measured = Data.db and Data.db.client.ahCutMeasured == true
    return string.format("%d%% (%s)", math.floor(Data.Cut() * 100 + 0.5), measured and "measured" or "estimated")
end

---------------------------------------------------------------------------
-- Gold and payments: telling the ledger
---------------------------------------------------------------------------

-- An item's ID by its name: your own auctions first, else what the game knows.
local function itemByName(name)
    if not name then return nil end
    local c = Data.Char(false)
    local list = c and type(c.auctions) == "table" and c.auctions.list
    for _, r in ipairs(type(list) == "table" and list or {}) do
        if type(r) == "table" and r.itemID and str(C_Item.GetItemNameByID(r.itemID)) == name then return r.itemID end
    end
    local ok, id = pcall(C_Item.GetItemInfoInstant, name)
    return ok and num(id) or nil
end

local function expectGold(h, was)
    local money = h.money > 0 and h.money or was and was.money or 0
    if money <= 0 or h.cod > 0 then return end
    local gone = h == was   -- only the last read knows it; its place may hold another letter
    local kind, inv, item
    if gone then kind, inv, item = was.kind, was.inv, was.item else kind, inv, item = letterKind(h) end
    if not gone and not inv and kind ~= "player" and kind ~= "gm" then
        -- UNVERIFIED (T28): some invoices may only be readable once the text was
        -- asked for. That marks the letter read, as taking from it does anyway.
        call("GetInboxText", h.index)
        kind, inv, item = letterKind(h)
    end
    if was and kind == "other" then kind, item = was.kind, was.item end
    local source, info = "mailOther", { detail = h.sender or h.subject }
    local own = (kind == "player" or kind == "other") and Data.OwnChar(h.sender)
    if kind == "sale" then
        if inv and inv.type == "seller" then measureCut(inv) end
        source, info = "ahSale", { detail = item, itemID = itemByName(item), qty = inv and inv.count or was and was.count or 1 }
    elseif own or kind == "player" then
        source, info = own and "mailOwn" or "mailPlayer", { detail = h.sender, dir = "in" }
    elseif kind == "refund" then
        source, info = "ahRefund", { detail = item or h.subject, itemID = itemByName(item) }
    end
    info.copper, info.ttl, info.tag = money, TAKE_TTL, newTag("take")
    lastTake = { tag = info.tag, at = GetTime(), letter = was }
    if was then was.taken = true end
    lastBooked = source .. " " .. money
    Ledger.Expect(source, info)
end

-- Taking the first item pays for the whole letter.
local function expectPayment(h, was)
    local cod = h.cod
    if cod <= 0 then
        if not was or was.cod <= 0 or was.codTag then return end
        cod = was.cod
    end
    local tag = was and was.codTag or newTag("cod")
    if was then was.codTag = tag end
    lastTake = { tag = tag, at = GetTime(), letter = was }
    lastBooked = "cash on delivery " .. cod
    if Ledger.Retime(tag, TAKE_TTL) then return end   -- announced already, not paid yet
    Ledger.Expect(Data.OwnChar(h.sender) and "mailOwn" or "mailPlayer",
        { copper = cod, dir = "out", detail = h.sender, ttl = TAKE_TTL, tag = tag })
end

-- After a take, by whoever made it. UNVERIFIED (T27): that the letter can still be
-- read then; the last read stands in when it can't.
local function taken(index, gold, payment)
    index = num(index)
    if not open or not index then return end
    local h = header(index)
    local was = remembered(index, h, gold, payment)
    h = h or was
    if not h then return end
    lastTook = was and isAuctionLetter(was) and was or nil
    if lastTook then
        was.took = true   -- one take empties it
        ns.Fire("LetterTaken", was, true)
    end
    if gold then expectGold(h, was) end
    if payment then expectPayment(h, was) end
end

if type(TakeInboxMoney) == "function" then
    ns.HookSecure(nil, "TakeInboxMoney", function(index) taken(index, true, false) end, "mail gold taken")
end
if type(TakeInboxItem) == "function" then
    ns.HookSecure(nil, "TakeInboxItem", function(index) taken(index, false, true) end, "mail item taken")
end
if type(AutoLootMailItem) == "function" then
    ns.HookSecure(nil, "AutoLootMailItem", function(index) taken(index, true, true) end, "mail letter taken")
end

---------------------------------------------------------------------------
-- Sending: gold and postage leave together
---------------------------------------------------------------------------

-- The gold on the letter, also when the game has already cleared it.
local function goldOn()
    local gold = coins((call("GetSendMailMoney")))
    return gold > 0 and gold or attached or 0
end

-- The game's price of a letter is its postage plus the gold on it. 0 = not known.
local function postageOf(gold)
    local price = coins((call("GetSendMailPrice")))
    return price > gold and price - gold or price
end

ns.On("MAIL_SEND_INFO_UPDATE", function()
    local price = postageOf(goldOn())
    if price > 0 then postage = price end
end, "mail postage")

if type(SetSendMailMoney) == "function" then
    ns.HookSecure(nil, "SetSendMailMoney", function(copper) attached = coins(copper) end, "mail gold attached")
end

if type(SendMail) == "function" then
    ns.HookSecure(nil, "SendMail", function(to)
        local gold = coins((call("GetSendMailCOD"))) == 0 and goldOn() or 0
        local price = postageOf(gold)
        if price == 0 then price = coins(postage) end
        local tag = newTag("send")
        sending = { tag = tag }
        lastBooked = string.format("sent %d, postage %d", gold, price)
        to = str(to)
        Ledger.Expect(gold <= 0 and "postage" or Data.OwnChar(to) and "mailOwn" or "mailPlayer", {
            copper = gold + price, fee = gold > 0 and price or nil, dir = "out", detail = to, tag = tag,
        })
    end, "mail sent")
end

ns.On("MAIL_SEND_SUCCESS", function()
    if sending then Ledger.Retime(sending.tag, TAKE_TTL) end
    sending, postage, attached = nil, nil, nil
end, "mail sent")

---------------------------------------------------------------------------
-- Takes and letters that fail, or wait for the game's own question box
---------------------------------------------------------------------------

ns.On("MAIL_FAILED", function()
    if sending then
        Ledger.Retime(sending.tag, 0)
        sending = nil
        return
    end
    if lastTook then
        lastTook.took = nil
        ns.Fire("LetterTaken", lastTook, false)
        lastTook = nil
    end
    if lastTake and GetTime() - lastTake.at <= CONFIRM_TTL then
        Ledger.Retime(lastTake.tag, 0)
        if lastTake.letter then lastTake.letter.taken, lastTake.letter.codTag = nil, nil end
        lastTake = nil
    end
end, "mail failed")

local function onValid(event, fn, where)
    if C_EventUtils.IsEventValid(event) then ns.On(event, fn, where) end
end

-- UNVERIFIED (T37): that addons hear these.
onValid("SECURE_TRANSFER_CONFIRM_TAKE_MAIL_MONEY", function()
    if lastTake then
        lastTake.confirm = true
        Ledger.Retime(lastTake.tag, CONFIRM_TTL)
    end
end, "mail question")
onValid("SECURE_TRANSFER_CONFIRM_SEND_MAIL", function()
    if sending then
        sending.confirm = true
        Ledger.Retime(sending.tag, CONFIRM_TTL)
    end
end, "mail question")

-- The game calls this as its box goes, on Accept and Cancel alike: after Accept
-- the gold moves within moments.
if type(SendMailFrame_EnableSendMailButton) == "function" then
    ns.HookSecure(nil, "SendMailFrame_EnableSendMailButton", function()
        for _, p in ipairs({ sending or false, lastTake or false }) do
            if p and p.confirm then
                p.confirm = nil
                Ledger.Retime(p.tag, TAKE_TTL)
            end
        end
    end, "mail question")
end

---------------------------------------------------------------------------
-- The mailbox
---------------------------------------------------------------------------

function Mail.IsOpen() return open end
function Mail.IsReady() return open and ready end
function Mail.Letters() return open and ready and letters or {} end
function Mail.Summary() return open and ready and summary or nil end

function Mail.Waiting(charKey)
    local key = charKey or Data.CharKey()
    if key and key == Data.CharKey() and open and ready then 
        return summary.money, summary.total, time(), summary.shown < summary.total
    end
    local c = Data.db and key and Data.db.chars[key]
    local w = type(c) == "table" and c.mailWaiting
    if type(w) ~= "table" then return nil end
    return coins(w.copper), coins(w.count), tonumber(w.at), w.hidden == true
end

local function saveVisit()
    if open and Data.CanWrite() then Data.Char(true).mailAt = time() end
end

ns.On("MAIL_SHOW", function()
    open, ready = true, false
    saveVisit()
    letters, summary, lastTake, lastTook, sending = nil, nil, nil, nil, nil
    ns.Fire("MailChanged", true)
end, "mailbox")

-- The first list is read at once, so a take right after it is known. Later ones
-- come in bursts and are read when they stop.
ns.On("MAIL_INBOX_UPDATE", function()
    if not open then return end
    if not ready then
        readInbox()
        ready = true
        return ns.Fire("MailChanged", true)
    end
    readTotals()
    ns.Debounce("mail inbox", 0.15, function()
        if not open then return end
        readInbox()
        ns.Fire("MailChanged", true)
    end, "mail inbox")
end, "mail inbox")

ns.On("MAIL_CLOSED", function()
    if not open then return end
    saveVisit()
    open, ready = false, false
    letters, sending = nil, nil
    ns.Fire("MailChanged", false)
end, "mailbox")

-- The game may not say that the mailbox closed when you log out at it.
ns.On("PLAYER_LOGOUT", saveVisit, "mailbox")

---------------------------------------------------------------------------
-- Probe
---------------------------------------------------------------------------

ns.Probe.Register("mail", function(add)
    local copper, count, at = Mail.Waiting()
    add("mailbox open: %s, inbox read: %s; waiting %s in %s letters, read %s", tostring(open), tostring(ready),
        tostring(copper), tostring(count), at and date("%Y-%m-%d %H:%M", at) or "never")
    local visit = Data.Char(false) and tonumber(Data.Char(false).mailAt)
    add("last visit: %s", visit and date("%Y-%m-%d %H:%M", visit) or "never")
    for _, h in ipairs(Mail.Letters()) do
        add("  %d %s: %d copper, cod %d, %d items, %s x%s%s", h.index, h.kind, h.money, h.cod, h.items,
            tostring(h.item), tostring(h.count), Data.OwnChar(h.sender) and ", from your own character" or "")
        if h.index >= 12 then break end
    end
    add("last told the ledger: %s; subjects known: %d of 5; cut %s", tostring(lastBooked), #SUBJECTS, Mail.CutText())
    local inv = lastInvoice
    add("last sale invoice: %s", inv and string.format("bid %s, deposit %s, cut %s, count %s", tostring(inv.bid),
        tostring(inv.deposit), tostring(inv.cut), tostring(inv.count)) or "none read")
end)
