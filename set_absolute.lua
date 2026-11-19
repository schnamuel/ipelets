label = "Set Absolute"

about = [[
Resolve symbolic colors and sizes on ungrouped objects throughout the document.
]]

local sizes = {{"verytiny",5},{"tiny", 5},{"scriptsize",7},{"footnote",8},{"small",9},{"normal",10},{"large",12},{"Large",14.4},{"LARGE",17.28},{"huge",20.74},{"Huge",24.88},{"largebf",12}}


function get_absolute_textsize(var)
    for _,size in ipairs(sizes) do
        if size[1] == var then 
            return size[2]
        end
    end
    return nil
end

local function resolve(sheets, obj, attr, kind)
    local name = obj:get(attr)
    if _G.type(name) ~= "string" or name == "undefined" then return false end
    if kind == "color" and (name == "black" or name == "white") then return false end
    if kind == "color" and name == "KITblack" then
        obj:set(attr, "black")
    elseif sheets:has(kind, name) then
        obj:set(attr, sheets:find(kind, name))
    else
        return false
    end
    return true
end

local function resolve_text(sheets, obj)
    local name = obj:get("textsize")
    local size = get_absolute_textsize(name)
    if not size then return false end
    if name == "largebf" then obj:setText("\\bf " .. obj:text()) end
    obj:set("textsize", sheets:find("textstretch", name) * size)
    return true
end

function run(model)
    local doc, sheets = model.doc, model.doc:sheets()
    local pages = {}
    local edited_text = false
    local kinds = {stroke="color", fill="color", pen="pen", farrowsize="arrowsize",
                   rarrowsize="arrowsize", symbolsize="symbolsize"}
    for pno, page in doc:pages() do
        local final = page:clone()
        local changed = false
        for i, obj in final:objects() do
            if obj:type() ~= "group" then
                local edited = false
                for attr, kind in pairs(kinds) do
                    if resolve(sheets, obj, attr, kind) then edited = true end
                end
                if obj:type() == "text" and resolve_text(sheets, obj) then
                    edited, edited_text = true, true
                end
                if edited then final:invalidateBBox(i); changed = true end
            end
        end
        if changed then pages[pno] = final end
    end
    if not _G.next(pages) then return end
    local t = {label=label, pno=model.pno, vno=model.vno}
    function t:redo(document)
        for pno, page in pairs(pages) do pages[pno] = document:set(pno, page) end
    end
    t.undo = t.redo
    model:register(t)
    if edited_text then model:autoRunLatex() end
end

-------------------

-- shortcuts.ipelet_1_set_absolute = "Ctrl+T"
-- shortcuts.absolute = nil