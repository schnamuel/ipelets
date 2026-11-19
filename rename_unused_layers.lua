label = "Rename unused layers"

about = [[ An Ipelet that renames all layers from the current page that are not visible on any layer. ]]

function run(model)
    local p = model:page()
    local layers = p:layers()
    local occupied = {}
    for _, name in ipairs(layers) do occupied[name] = true end
    local changes = {}
    for _, name in ipairs(layers) do
        local used = false
        for view = 1, p:countViews() do
            if p:visible(view, name) then used = true break end
        end
        if not used and not name:match("^unused_") then
            local target = "unused_" .. name
            while occupied[target] do target = "unused_" .. target end
            occupied[target] = true
            changes[#changes + 1] = {name, target}
        end
    end
    if #changes == 0 then return end
    local t = {label=label, pno=model.pno, vno=model.vno}
    function t:redo(doc)
        for _, names in ipairs(changes) do doc[self.pno]:renameLayer(names[1], names[2]) end
    end
    function t:undo(doc)
        for _, names in ipairs(changes) do doc[self.pno]:renameLayer(names[2], names[1]) end
    end
    model:register(t)
    model.ui:explain(#changes .. " unused layers renamed")
end

------------------------------------
shortcuts.ipelet_1_rename_unused_layers = "Ctrl+Del"