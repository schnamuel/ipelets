label = "Put marks in the front"

revertOriginal = _G.revertOriginal

function run(model, num)
    local p = model:page()
    local objects, marks = {}, {}
    for i, obj, sel, layer in p:objects() do
        local dest = objects
        if obj:get("markshape") ~= "undefined" and (num == 1 or sel) then dest = marks end
        dest[#dest+1] = {obj=obj:clone(), layer=layer, sel=sel, index=i}
    end
    if #marks == 0 or #objects == 0 or marks[1].index > objects[#objects].index then return end
    local t = {label=methods[num].label, pno=model.pno, vno=model.vno,
               original=p:clone(), undo=revertOriginal}
    function t:redo(doc)
        local page = doc[self.pno]
        local i = 0
        for _, list in ipairs({objects, marks}) do
            for _, entry in ipairs(list) do
                i = i+1
                page:replace(i, entry.obj)
                page:setLayerOf(i, entry.layer)
                page:setSelect(i, entry.sel)
            end
        end
    end
    model:register(t)
end

methods = {
    { label = "put all marks in the front"},
    { label = "put only marks in selection in front"},
  }

--------------------------
shortcuts.ipelet_1_put_marks_in_front = "Alt+Shift+F"
shortcuts.ipelet_2_put_marks_in_front = "Ctrl+Alt+Shift+F"