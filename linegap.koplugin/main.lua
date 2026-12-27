--[[
crengine takes a font's line height from FreeType, which includes the line gap
the font declares, and puts the whole gap above the glyphs. Wherever text sits
in a box whose height is not the font's (explicit line heights: table cells,
ruby, text-combine-upright), glyphs end up half the gap lower than CSS, which
leaves the gap out of the glyph box, would put them.

For a font that declares a gap, the plugin writes once a copy of each of its
files without the gap (cache/linegap), registers it under a hidden family name
and uses it in place of the font. Vertical text then gets the column spacing of
koreader-tategumi for a font without a gap. Horizontal text keeps the font's
line spacing, as in stock KOReader, through a unitless line-height on the root
elements equal to the font's line height with the gap; crengine multiplies it by
the line spacing percent, as it does the `normal` height. The rule has no
!important, so line heights set by the book still win.
]]

local DataStorage = require("datastorage")
local Event = require("ui/event")
local FT = require("ffi/freetype")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local cre = require("libs/libkoreader-cre")
local ffi = require("ffi")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")

local CACHE_DIR = DataStorage:getDataDir() .. "/cache/linegap"
local TWIN_SUFFIX = " (linegap)"

local function u16(s, i) local a, b = s:byte(i, i + 1); return a * 256 + b end
local function u32(s, i) return u16(s, i) * 65536 + u16(s, i + 2) end
local function p16(v) v = v % 65536; return string.char(math.floor(v / 256), v % 256) end
local function p32(v) v = v % 4294967296; return p16(math.floor(v / 65536)) .. p16(v) end
local function pad(n) return (4 - n % 4) % 4 end

local function checksum(s)
    s = s .. string.rep("\0", pad(#s))
    local sum = 0
    for i = 1, #s, 4 do sum = (sum + u32(s, i)) % 4294967296 end
    return sum
end

local function utf16be(s)
    local out = {}
    for ch in s:gmatch("[%z\1-\127\192-\247][\128-\191]*") do
        local n = #ch - 1
        local c = n == 0 and ch:byte(1) or ch:byte(1) % 2 ^ (6 - n)
        for i = 2, n + 1 do c = c * 64 + ch:byte(i) % 64 end
        if c >= 0x10000 then
            c = c - 0x10000
            out[#out + 1] = p16(0xD800 + math.floor(c / 1024)) .. p16(0xDC00 + c % 1024)
        else
            out[#out + 1] = p16(c)
        end
    end
    return table.concat(out)
end

local function zeroAt(t, offset) return t:sub(1, offset) .. p16(0) .. t:sub(offset + 3) end

-- The name table with the family names (IDs 1, 16, 21) replaced by `family`.
local function renamed(t, family)
    local count, strings = u16(t, 3), u16(t, 5)
    local records, data, ids, size = {}, {}, {}, 0
    local function add(platform, encoding, lang, id, str)
        records[#records + 1] = { platform, encoding, lang, id, #str, size }
        data[#data + 1] = str
        size = size + #str
    end
    for i = 0, count - 1 do
        local r = 7 + 12 * i
        local id = u16(t, r + 6)
        if id == 1 or id == 16 or id == 21 then
            ids[id] = true
        else
            local len, off = u16(t, r + 8), u16(t, r + 10)
            add(u16(t, r), u16(t, r + 2), u16(t, r + 4), id, t:sub(strings + off + 1, strings + off + len))
        end
    end
    local name = utf16be(family)
    for _, id in ipairs({ 1, 16, 21 }) do
        if ids[id] then add(3, 1, 0x409, id, name) end
    end
    table.sort(records, function(x, y)
        for k = 1, 4 do
            if x[k] ~= y[k] then return x[k] < y[k] end
        end
        return false
    end)
    local out = { p16(0), p16(#records), p16(6 + 12 * #records) }
    for _, r in ipairs(records) do
        for k = 1, 6 do out[#out + 1] = p16(r[k]) end
    end
    return table.concat(out) .. table.concat(data)
end

-- Writes face `index` of font file `src` to `dst` as a single font, with the
-- line gap removed and the family renamed.
local function writeTwin(src, index, dst, family)
    local f = assert(io.open(src, "rb"))
    local dir = 0
    if f:read(4) == "ttcf" then
        f:seek("set", 12 + 4 * index)
        dir = u32(f:read(4), 1)
    end
    f:seek("set", dir)
    local header = f:read(12)
    local n = u16(header, 5)
    local entries = f:read(16 * n)
    local tables = {}
    for i = 0, n - 1 do
        local e = 16 * i + 1
        local t = { tag = entries:sub(e, e + 3), sum = u32(entries, e + 4),
                    offset = u32(entries, e + 8), length = u32(entries, e + 12) }
        if t.tag == "hhea" or t.tag == "OS/2" or t.tag == "name" then
            f:seek("set", t.offset)
            local data = f:read(t.length)
            if t.tag == "hhea" then
                data = zeroAt(data, 8)
            elseif t.tag == "OS/2" then
                if #data >= 74 then data = zeroAt(data, 72) end
            else
                data = renamed(data, family)
            end
            t.data, t.length, t.sum = data, #data, checksum(data)
        end
        tables[i + 1] = t
    end
    local selector = 0
    while 2 ^ (selector + 1) <= n do selector = selector + 1 end
    local range = 16 * 2 ^ selector
    local out = { header:sub(1, 4), p16(n), p16(range), p16(selector), p16(16 * n - range) }
    local pos = 12 + 16 * n
    for _, t in ipairs(tables) do
        out[#out + 1] = t.tag .. p32(t.sum) .. p32(pos) .. p32(t.length)
        pos = pos + t.length + pad(t.length)
    end
    local tmp = dst .. ".part"
    local o = assert(io.open(tmp, "wb"))
    o:write(table.concat(out))
    for _, t in ipairs(tables) do
        if t.data then
            o:write(t.data)
        else
            f:seek("set", t.offset)
            local left = t.length
            while left > 0 do
                local chunk = f:read(math.min(left, 262144))
                o:write(chunk)
                left = left - #chunk
            end
        end
        o:write(string.rep("\0", pad(t.length)))
    end
    o:close()
    f:close()
    assert(os.rename(tmp, dst))
end

-- Line height in em, or false when the font declares no gap.
local line_heights = {}
local function lineHeight(face_name)
    if line_heights[face_name] == nil then
        line_heights[face_name] = false
        local ok, err = pcall(function()
            local file, index = cre.getFontFaceFilenameAndFaceIndex(face_name)
            if not file then return end
            local size = FT.newFaceSize(file, 64, index)
            local face = size.face
            local content = tonumber(face.ascender) - tonumber(face.descender)
            if tonumber(face.height) > content and content > 0 then
                line_heights[face_name] = tonumber(face.height) / tonumber(face.units_per_EM)
            end
            size:done()
        end)
        if not ok then logger.warn("linegap:", face_name, err) end
    end
    return line_heights[face_name]
end

-- Twin of each font with a gap (false if none), and the reverse.
local twins, originals = {}, {}

local getFontFaces = cre.getFontFaces
cre.getFontFaces = function()
    local faces = {}
    for _, face in ipairs(getFontFaces()) do
        if not originals[face] then faces[#faces + 1] = face end
    end
    return faces
end

local function twinOf(face_name)
    if twins[face_name] ~= nil then return twins[face_name] end
    twins[face_name] = false
    if not lineHeight(face_name) then return false end
    local ok, err = pcall(function()
        local files, seen = {}, {}
        for _, style in ipairs({ { false, false }, { true, false }, { false, true }, { true, true } }) do
            local file, index = cre.getFontFaceFilenameAndFaceIndex(face_name, style[1], style[2])
            if file and not seen[file .. "|" .. index] then
                seen[file .. "|" .. index] = true
                files[#files + 1] = { file, index }
            end
        end
        local before = {}
        for _, face in ipairs(getFontFaces()) do before[face] = true end
        util.makePath(CACHE_DIR)
        for _, src in ipairs(files) do
            local file, index = src[1], src[2]
            local attr = assert(lfs.attributes(file))
            local prefix = string.format("%s-%d-", (file:match("[^/]+$"):gsub("%.[^.]*$", "")), index)
            local dst = string.format("%s/%s%d-%d.%s", CACHE_DIR, prefix, attr.size,
                attr.modification, file:match("%.([^./]+)$") or "ttf")
            if not lfs.attributes(dst) then
                for entry in lfs.dir(CACHE_DIR) do
                    if entry:sub(1, #prefix) == prefix then os.remove(CACHE_DIR .. "/" .. entry) end
                end
                local size = FT.newFaceSize(file, 16, index)
                local family = ffi.string(size.face.family_name) .. TWIN_SUFFIX
                size:done()
                writeTwin(file, index, dst, family)
            end
            cre.registerFont(dst)
        end
        -- As KOReader does after registering fonts: real faces at 400 and 700.
        cre.regularizeRegisteredFontsWeights()
        for _, face in ipairs(getFontFaces()) do
            if not before[face] then
                twins[face_name], originals[face] = face, face_name
            end
        end
    end)
    if not ok then logger.warn("linegap:", face_name, err) end
    return twins[face_name]
end

local LineGap = WidgetContainer:extend{
    name = "linegap",
    is_doc_only = true,
}

function LineGap:css()
    if self.vertical or not (self.face and twins[self.face]) then return "" end
    return string.format("\nhtml, body { line-height: %.6f; }\n", lineHeight(self.face))
end

function LineGap:reapply()
    local css = self:css()
    if self.styled and css ~= self.applied then
        self.applied = css
        self.ui.document._document:setStyleSheet(self.stylesheet, (self.appended or "") .. css)
        return true
    end
end

function LineGap:isVertical()
    return self.ui.doc_settings:isTrue("vertical_reading") or self.content_vertical or false
end

-- Hooks go on the document instance: plugins are created after the document,
-- but before the reader modules apply the book's settings, so the first
-- render already uses the corrected font and line height.
function LineGap:init()
    local doc = self.ui.document
    if not doc or doc.provider ~= "crengine" then return end
    local plugin = self

    local setStyleSheet = doc.setStyleSheet
    doc.setStyleSheet = function(this, file, appended)
        plugin.styled = true
        plugin.stylesheet, plugin.appended = file, appended
        plugin.vertical = plugin:isVertical()
        plugin.applied = plugin:css()
        return setStyleSheet(this, file, (appended or "") .. plugin.applied)
    end

    local setFontFace = doc.setFontFace
    doc.setFontFace = function(this, face, ...)
        plugin.face = face or plugin.face
        local ret = setFontFace(this, face and twinOf(face) or face, ...)
        plugin:reapply()
        return ret
    end

    local getFontFace = doc.getFontFace
    doc.getFontFace = function(this)
        local face = getFontFace(this)
        return originals[face] or face
    end
end

-- Books written in vertical text are only known to be vertical once rendered.
function LineGap:onReaderReady()
    local doc = self.ui.document
    if self.vertical or not doc.hasVerticalContent then return end
    if doc:hasVerticalContent() then
        self.content_vertical = true
        self.vertical = true
        if self:reapply() then
            self.ui:handleEvent(Event:new("UpdatePos"))
        end
    end
end

return LineGap
