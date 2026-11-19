label = "arcs"

function connect_marks(model)
    local p = model:page()
    local selection = model:selection()
    local prim = p:primarySelection()
    if not prim then
        model.ui:explain("no selection")
        return
    end
    if #selection ~= 2 then
        model.ui:explain("you need to select two marks")
        return
    end
    local sec = selection[1] == prim and selection[2] or selection[1]

    if p[prim]:type() ~= "reference" or p[sec]:type() ~= "reference" then
        model.ui:explain("you need to select two marks")
        return
    end

    local pos1 = p[prim]:matrix() * p[prim]:position()
    local pos2 = p[sec]:matrix() * p[sec]:position()
    local diff = pos1 - pos2
    local dist = diff:len() * 0.5
    if dist == 0 then model.ui:explain("The marks coincide") return end
    local mid = pos1 - (diff * 0.5)
    local m = ipe.Matrix(dist, 0, 0, dist, mid.x, mid.y) 
    local a = ipe.Arc(m, pos1, pos2)
    local curve = { type="curve", closed = false, {type="arc", pos1,pos2, arc=a} }
    local obj = ipe.Path(model.attributes, { curve } )
    model:creation("create arc", obj)
end

function flip_arc(model)
    local p = model:page()
    local prim = p:primarySelection()
    if not prim then
        model.ui:explain("no selection")
        return
    end

    if p[prim]:type() ~= "path" then
        model.ui:explain("selection is not an arc")
        return
    end

    local shape = p[prim]:shape()
    local curve = shape[1]
    if #shape ~= 1 or curve.type ~= "curve" or curve.closed or
       #curve ~= 1 or curve[1].type ~= "arc" then
        model.ui:explain("selection is not a single arc")
        return
    end
    local arc = curve[1].arc
    local a, b = arc:endpoints()
    curve[1] = {type="arc", b, a, arc=ipe.Arc(arc:matrix(), b, a)}
    local t = {label="flip arc", pno=model.pno, vno=model.vno, primary=prim,
               original=p[prim]:clone(), final=p[prim]:clone()}
    t.final:setShape(shape)
    function t:undo(doc) doc[self.pno]:replace(self.primary, self.original) end
    function t:redo(doc) doc[self.pno]:replace(self.primary, self.final) end
    model:register(t) 
end

methods = {
    { label = "connect marks with arc", run = connect_marks},
    { label = "flip arc", run = flip_arc},
  }


shortcuts.ipelet_1_arcs = "Alt+Q"
shortcuts.ipelet_2_arcs = "Ctrl+Alt+Q"