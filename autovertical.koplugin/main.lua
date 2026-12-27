--[[
koreader-tategumi keeps "Vertical reading" per book, outside the settings that
"Save document settings as default" stores, and resetting a book's settings
turns it off. This plugin turns it on for Japanese EPUBs whose settings are new
(never opened, or reset), before the first render, from the OPF metadata: the
first dc:language must be Japanese and the spine must not declare
left-to-right page progression (horizontal Japanese books do). Once a book has
been read, its setting is left to the user.
]]

local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")

local function extract(reader, path)
    local data = reader:extractToMemory(path)
    if data then return data end
    path = path:lower()
    for entry in reader:iterate() do
        if entry.mode == "file" and entry.path:lower() == path then
            return reader:extractToMemory(entry.path)
        end
    end
end

local function readOPF(file)
    local ok, Archiver = pcall(require, "ffi/archiver")
    if not ok then return end
    local reader = Archiver.Reader:new()
    if not reader:open(file) then return end
    local container = extract(reader, "META-INF/container.xml")
    local path = container and container:match("full%-path%s*=%s*[\"']([^\"']+)")
    local opf = path and extract(reader, path)
    reader:close()
    return opf
end

local function isVerticalJapanese(opf)
    opf = opf:gsub("<!%-%-.-%-%->", "")
    local lang = opf:match("<[%w_.-]*:?language%f[%s>][^>]*>%s*([^<%s]+)")
        or opf:match("<[%w_.-]*:?package%s[^>]-xml:lang%s*=%s*[\"']([^\"']+)")
    lang = lang and lang:lower()
    if not lang or not (lang == "ja" or lang:match("^ja[-_]") or lang == "jpn") then
        return false
    end
    local ppd = opf:match("<[%w_.-]*:?spine%s[^>]-page%-progression%-direction%s*=%s*[\"'](%a+)")
    return not (ppd and ppd:lower() == "ltr")
end

local AutoVertical = WidgetContainer:extend{
    name = "autovertical",
    is_doc_only = true,
}

-- Sent after the plugins are created and before the reader modules read the
-- book's settings. percent_finished is saved whenever a book is closed and
-- dropped when its settings are reset.
function AutoVertical:onDocSettingsLoad(doc_settings, document)
    local file = document and document.file
    if not file or not file:lower():match("%.epub3?$") then return end
    if doc_settings:has("percent_finished") or doc_settings:has("vertical_reading") then return end
    local ok, opf = pcall(readOPF, file)
    if not ok then
        logger.warn("autovertical:", opf)
    elseif opf and isVerticalJapanese(opf) then
        doc_settings:makeTrue("vertical_reading")
        logger.info("autovertical: vertical reading on for", file)
    end
end

return AutoVertical
