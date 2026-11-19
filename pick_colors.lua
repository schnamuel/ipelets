label = "pick colors"  

function pick_colors(model)
    local p = model:page()
    local prim = p:primarySelection()
    if not prim then
        model.ui:explain("no selection")
        return
    end
    local obj = p[prim]
    local a = model.attributes
    for _, attr in ipairs({"stroke", "fill"}) do
        local color = obj:get(attr)
        if color ~= "undefined" then a[attr] = color end
    end
     model.ui:setAttributes(model.doc:sheets(), a)
end

function swap_colors(model)
    local p = model:page()
    local selection = model:selection()
    local changes = {}
    for _, i in ipairs(selection) do
        local fill, stroke = p[i]:get("fill"), p[i]:get("stroke")
        if fill ~= "undefined" and stroke ~= "undefined" then
            changes[#changes+1] = {i=i, fill=fill, stroke=stroke}
        end
    end
    if #changes == 0 then return end
    local t = {label="swap colors", pno=model.pno, vno=model.vno}
    function t:redo(doc)
        for _, c in ipairs(changes) do
            doc[self.pno]:setAttribute(c.i, "fill", c.stroke)
            doc[self.pno]:setAttribute(c.i, "stroke", c.fill)
        end
    end
    function t:undo(doc)
        for _, c in ipairs(changes) do
            doc[self.pno]:setAttribute(c.i, "fill", c.fill)
            doc[self.pno]:setAttribute(c.i, "stroke", c.stroke)
        end
    end
    model:register(t)
 end

 methods = {
    { label = "pick colors", run = pick_colors},
    { label = "swap colors", run = swap_colors},
  }

shortcuts.ipelet_1_pick_colors= "Shift+Q"
shortcuts.ipelet_2_pick_colors= "Alt+Shift+C"