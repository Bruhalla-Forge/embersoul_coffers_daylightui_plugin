-- EmberSoul Coffers: packing old ledger entries (GPL-3.0, see Core.lua).
--
-- Turns a run of entries into one short text and back. A long text costs far less
-- memory and login time than the tables it stands for. This file knows nothing of
-- the ledger: an entry is a table with a time `t` and any other named fields that
-- hold a text, a number or true/false.
--
-- API
--   Archive.Works() -> bool   the game can pack, tried once on two small entries
--   Archive.Pack(entries, first, last) -> { from, to, n, s } | nil, why
--       from and to: the earliest and latest time in it. The text is read back and
--       every field of every entry compared before it is handed out.
--   Archive.Unpack(part) -> entries in the order they went in | nil, why
--
-- The text: base64 of deflated CBOR of { v = FORMAT, n = entries, cols = { [field] =
-- column } }. A column is one of
--   { d = values }            whole numbers, each less the one before (times)
--   { r = values }            numbers as they are
--   { w = words, i = places } the different values, and which one each entry has
--                             (0: the entry doesn't have the field)

local ADDON, ns = ...
if ns.idle then return end

local Archive = ns.Archive

local FORMAT = 1
local HUGE = math.huge
local floor, max, min = math.floor, math.max, math.min

---------------------------------------------------------------------------
-- The game's functions (C_EncodingUtil: EncodingUtilDocumentation.lua). Several of
-- them may return nothing, and any of them may raise an error.
---------------------------------------------------------------------------

local function run(name, ...)
    local util = C_EncodingUtil
    local fn = type(util) == "table" and util[name]
    if type(fn) ~= "function" then return nil, "this client has no " .. name end
    local ok, out = pcall(fn, ...)
    if not ok then return nil, name .. " failed" end
    if out == nil then return nil, name .. " gave nothing back" end
    return out
end

local function toText(value)
    local out, why = run("SerializeCBOR", value)
    if not out then return nil, why end
    out, why = run("CompressString", out, Enum.CompressionMethod.Deflate, Enum.CompressionLevel.OptimizeForSize)
    if not out then return nil, why end
    out, why = run("EncodeBase64", out)
    if type(out) ~= "string" or out == "" then return nil, why or "EncodeBase64 gave no text" end
    return out
end

local function fromText(text)
    local out, why = run("DecodeBase64", text)
    if not out then return nil, why end
    out, why = run("DecompressString", out, Enum.CompressionMethod.Deflate)
    if not out then return nil, why end
    out, why = run("DeserializeCBOR", out)
    if type(out) ~= "table" then return nil, why or "the text holds something else" end
    return out
end

---------------------------------------------------------------------------
-- Columns
---------------------------------------------------------------------------

local function isWhole(v)
    return type(v) == "number" and v == floor(v) and v > -HUGE and v < HUGE
end

-- One field of entries[first..last] -> a column.
local function packColumn(entries, first, last, field)
    local whole, numbers = true, true
    for i = first, last do
        local v = entries[i][field]
        if type(v) ~= "number" then
            whole, numbers = false, false
            break
        end
        if not isWhole(v) then whole = false end
    end
    local out = {}
    if whole and field == "t" then
        local before = 0
        for i = first, last do
            local v = entries[i][field]
            out[#out + 1] = v - before
            before = v
        end
        return { d = out }
    end
    if numbers and field == "c" then
        for i = first, last do out[#out + 1] = entries[i][field] end
        return { r = out }
    end
    local words, place = {}, {}
    for i = first, last do
        local v = entries[i][field]
        if v == nil then
            out[#out + 1] = 0
        else
            if not place[v] then
                words[#words + 1] = v
                place[v] = #words
            end
            out[#out + 1] = place[v]
        end
    end
    return { w = words, i = out }
end

-- Writes a column into the entries. False when it doesn't hold together.
local function unpackColumn(col, field, entries)
    if type(col) ~= "table" then return false end
    local n = #entries
    if type(col.d) == "table" then
        if #col.d ~= n then return false end
        local v = 0
        for i = 1, n do
            if type(col.d[i]) ~= "number" then return false end
            v = v + col.d[i]
            entries[i][field] = v
        end
        return true
    end
    if type(col.r) == "table" then
        if #col.r ~= n then return false end
        for i = 1, n do entries[i][field] = col.r[i] end
        return true
    end
    local words, places = col.w, col.i
    if type(words) ~= "table" or type(places) ~= "table" or #places ~= n then return false end
    for i = 1, n do
        local place = places[i]
        if place ~= 0 then
            local v = words[place]
            if v == nil then return false end
            entries[i][field] = v
        end
    end
    return true
end

local function same(a, b)
    for k, v in pairs(a) do
        if b[k] ~= v then return false end
    end
    for k in pairs(b) do
        if a[k] == nil then return false end
    end
    return true
end

---------------------------------------------------------------------------
-- Packing
---------------------------------------------------------------------------

-- The entries out of a text.
local function read(text)
    if type(text) ~= "string" then return nil, "there is no text" end
    local data, why = fromText(text)
    if not data then return nil, why end
    if data.v ~= FORMAT then return nil, "it was packed by another version" end
    if not isWhole(data.n) or data.n < 1 or type(data.cols) ~= "table" then return nil, "the text is damaged" end
    -- Before anything is made: the count has to be the times' own.
    local times = data.cols.t
    times = type(times) == "table" and (times.d or times.r or times.i)
    if type(times) ~= "table" or #times ~= data.n then return nil, "the text is damaged" end
    local entries = {}
    for i = 1, data.n do entries[i] = {} end
    for field, col in pairs(data.cols) do
        if not unpackColumn(col, field, entries) then return nil, "the text is damaged" end
    end
    return entries
end

function Archive.Pack(entries, first, last)
    if type(entries) ~= "table" or not isWhole(first) or not isWhole(last) or first < 1 or last < first then
        return nil, "nothing to pack"
    end
    local fields, from, to = {}, nil, nil
    for i = first, last do
        local e = entries[i]
        if type(e) ~= "table" or type(e.t) ~= "number" then return nil, "an entry has no time" end
        for k, v in pairs(e) do
            local kind = type(v)
            if type(k) ~= "string" or (kind ~= "string" and kind ~= "number" and kind ~= "boolean") or v ~= v then
                return nil, "an entry holds something that can't be packed"
            end
            fields[k] = true
        end
        from, to = min(from or e.t, e.t), max(to or e.t, e.t)
    end
    local cols = {}
    for field in pairs(fields) do cols[field] = packColumn(entries, first, last, field) end
    local n = last - first + 1
    local text, why = toText({ v = FORMAT, n = n, cols = cols })
    if not text then return nil, why end
    local back
    back, why = read(text)
    if not back then return nil, why end
    if #back ~= n then return nil, "it didn't read back the same" end
    for i = 1, n do
        if not same(entries[first + i - 1], back[i]) then return nil, "it didn't read back the same" end
    end
    return { from = from, to = to, n = n, s = text }
end

function Archive.Unpack(part)
    if type(part) ~= "table" then return nil, "there is nothing to unpack" end
    local entries, why = read(part.s)
    if not entries then return nil, why end
    if #entries ~= part.n then return nil, "the number of entries is wrong" end
    return entries
end

local works, worksWhy

function Archive.Works()
    if works == nil then
        local part, why = Archive.Pack({ { t = 1766500000, s = "loot", c = 1234567, d = "J\195\182rg" },
            { t = 1766400000, s = "repair", c = -5, q = 2.5, z = "Zone" } }, 1, 2)
        works, worksWhy = part ~= nil, why
    end
    return works, worksWhy
end
