label = "change grid size"

about = [[
This ipelet adds shortcuts to change the gridsize.
]]

function get_gridsizes(model)
    local sheets = model.doc:sheets()
    local syms =  sheets:allNames("gridsize")
    local values = {}
    for _,sym in ipairs(syms) do
        values[#values + 1] = sheets:find("gridsize", sym)
    end
    table.sort(values)
    return values
end


function run(model, num)    
    model.ui:explain(methods[num].label)
    local gridsizes = get_gridsizes(model)
    if #gridsizes == 0 then return end
    local current = model.snap.gridsize
    if methods[num].next then
        model.snap.gridsize = gridsizes[1]
        for _, size in ipairs(gridsizes) do
            if size > current then model.snap.gridsize = size break end
        end
    else
        model.snap.gridsize = gridsizes[#gridsizes]
        for i = #gridsizes, 1, -1 do
            if gridsizes[i] < current then model.snap.gridsize = gridsizes[i] break end
        end
    end
    model.ui:setGridAngleSize(model.snap.gridsize, model.snap.anglesize)
    model:setSnap()
end 


methods = {
  { label = "increase grid size", next = true},
  { label = "decrease grid size", next = false},
}

---------------------------------------------------

shortcuts.ipelet_1_change_gridsize = "Up"
shortcuts.ipelet_2_change_gridsize = "Down"