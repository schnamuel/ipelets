label = "polygons"

function close_polygon(model)
    local p = model:page()
    local selection = model:selection()
    local final = p:clone()
    local changed = false
    for _, i in ipairs(selection) do
        if final[i]:type() == "path" then
            local shape = final[i]:shape()
            local open = false
            for _, curve in ipairs(shape) do
                if curve.type == "curve" and not curve.closed then curve.closed, open = true, true end
            end
            if open then
                final[i]:setShape(shape)
                final:invalidateBBox(i)
                changed = true
            end
        end
    end
    if not changed then return end
    local t = {label="close polygon", pno=model.pno, vno=model.vno, page=final}
    function t:redo(doc) self.page = doc:set(self.pno, self.page) end
    t.undo = t.redo
    model:register(t)
end

function reverse_arrows(model)
    local p = model:page()
    local paths = {}
    for _, i in ipairs(model:selection()) do
        if p[i]:type() == "path" and (p[i]:get("farrow") or p[i]:get("rarrow")) then
            paths[#paths+1] = i
        end
    end
    if #paths == 0 then return end
    local t = {label="reverse arrows", pno=model.pno, vno=model.vno}
    function t:redo(doc)
        local page = doc[self.pno]
        for _, i in ipairs(paths) do
            for _, property in ipairs({"arrow", "arrowsize", "arrowshape"}) do
                local f, r = "f" .. property, "r" .. property
                local forward, reverse = page[i]:get(f), page[i]:get(r)
                page:setAttribute(i, f, reverse)
                page:setAttribute(i, r, forward)
            end
        end
    end
    t.undo = t.redo
    model:register(t)
end

 methods = {
    { label = "close polygon", run = close_polygon},
    { label = "reverse arrows", run = reverse_arrows},
  }

  -------------------

shortcuts.ipelet_1_polygons = "Alt+C"
shortcuts.ipelet_2_polygons = "Ctrl+Alt+R"