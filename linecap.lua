label = "Linecap"

about = [[ Provides a shortcut to toggle the linecap of paths between "normal" and "round". ]]

local function set_linecap(model, num)
    local page = model:page()
    local changes = {}
    for _, i in ipairs(model:selection()) do
        if page[i]:type() == "path" then
            local old = page[i]:get("linecap")
            local new = methods[num].linecap or (old == "normal" and "round" or "normal")
            if new ~= old then changes[#changes+1] = {i=i, old=old, new=new} end
        end
    end
    if #changes == 0 then return end
    local t = {label=methods[num].label, pno=model.pno, vno=model.vno}
    function t:undo(doc)
        for _, c in ipairs(changes) do doc[self.pno]:setAttribute(c.i, "linecap", c.old) end
    end
    function t:redo(doc)
        for _, c in ipairs(changes) do doc[self.pno]:setAttribute(c.i, "linecap", c.new) end
    end
    model:register(t)
end

methods = {
    { label = "toggle linecap", run = set_linecap},
    { label = "set linecap round", run = set_linecap, linecap = "round"},
    { label = "set linecap normal", run = set_linecap, linecap = "normal"},
}

shortcuts.ipelet_1_linecap = "Alt+Shift+L"
