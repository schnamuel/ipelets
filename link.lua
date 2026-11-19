label = "Link action"

about = "Assigns a link action to the objects and groups them if they are not already grouped."

function run(model)
    local sel = model:selection()
    local p = model:page()
    local prim = p:primarySelection()
    if not prim then model.ui:explain("no selection") return end
    local obj = p[prim]

    if obj:type() == "group" then
        model:saction_set_link_action()
        return
    end
    local link = model:getString("Enter link action")
    if not link or link:match("^%s*$") then return end

    -- Use this collection's layer-preserving grouping when it is active.
    for _, plugin in ipairs(_G.ipelets or {}) do
        if plugin.name == "layer_sensitive_grouping" and plugin.group_with_link and
           plugin.group_with_link(model, link) then return end
    end
    local elements = {}
    for _, i in ipairs(sel) do elements[#elements+1] = p[i] end
    local group = ipe.Group(elements)
    group:setText(link)
    local t = {label="group and set link", pno=model.pno, vno=model.vno,
               layer=p:active(model.vno), original=p:clone(), undo=_G.revertOriginal}
    function t:redo(doc)
        local page = doc[self.pno]
        for i = #sel, 1, -1 do page:remove(sel[i]) end
        page:insert(nil, group, 1, self.layer)
    end
    model:register(t)

end

----------------------------------------

shortcuts.ipelet_1_link = "Z"