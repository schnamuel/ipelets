label = "manipulate colors"

function grayscale(color)
    local gray = 0.299 * color.r + 0.587 * color.g + 0.114 * color.b
    return {r=gray, g=gray, b=gray}
end

function invert_color(color)
    return {r=1-color.r, g=1-color.g, b=1-color.b}
end

local function recolor(sheets, obj, convert)
    if obj:type() == "group" then
        local elements = obj:elements()
        for i, element in ipairs(elements) do
            elements[i] = recolor(sheets, element, convert)
        end
        if obj.replace then
            for i, element in ipairs(elements) do obj:replace(i, element) end
            return obj
        end
        -- Older Ipe versions only provide a group constructor.
        local group = ipe.Group(elements)
        group:setMatrix(obj:matrix())
        for _, attr in ipairs({"pinned", "transformations", "decoration"}) do
            group:set(attr, obj:get(attr))
        end
        local clip = obj:clip()
        if clip then group:setClip(clip) end
        group:setText(obj:text())
        if obj:getCustom() ~= "undefined" then group:setCustom(obj:getCustom()) end
        return group
    end
    for _, attr in ipairs({"stroke", "fill"}) do
        local color = obj:get(attr)
        if color ~= "undefined" then obj:set(attr, convert(sheets:find("color", color))) end
    end
    return obj
end

function iterate(model,num)
    local selection = model:selection()
    if #selection == 0 then return end
    local p = model:page()
    local replacements = {}
    for _, i in ipairs(selection) do
        replacements[i] = recolor(model.doc:sheets(), p[i]:clone(), methods[num].color_function)
    end
    local t = {label=methods[num].label, pno=model.pno, vno=model.vno,
               original=p:clone(), undo=_G.revertOriginal}
    function t:redo(doc)
        for i, obj in pairs(replacements) do doc[self.pno]:replace(i, obj) end
    end
    model:register(t)
end

methods = {
    { label = "grayscale", run = iterate, color_function = grayscale},
    { label = "invert color", run = iterate, color_function = invert_color},
}