label = "enumerate"

local enum_types = {"enumerate_roman", "enumerate_arabic", "enumerate_alph"}

function find_type(name)
    for i,enum_name in ipairs(enum_types) do
        if name == enum_name then return i end
    end
    return nil
end

local function remove_counter(s)
    return s:gsub("^\\addtocounter{enumi}%s*{.-}", ""):gsub("^%s*\\item%s*", "")
end

function run(model)
    local p = model:page()
    local final = p:clone()
    local changed = false
    for _, name in ipairs(enum_types) do
        local objects = {}
        for i, obj in p:objects() do
            if obj:type() == "text" and obj:get("textstyle") == name then
                objects[#objects+1] = i
            end
        end
        table.sort(objects, function(a, b)
            local x, y = p:bbox(a), p:bbox(b)
            if x:top() ~= y:top() then return x:top() > y:top() end
            if x:left() ~= y:left() then return x:left() < y:left() end
            return a < b
        end)
        for j, i in ipairs(objects) do
            local before = p[i]:text()
            local after = "\\addtocounter{enumi}{" .. (j-1) .. "}\\item " .. remove_counter(before)
            if before ~= after then
                final[i]:setText(after)
                final:invalidateBBox(i)
                changed = true
            end
        end
    end
    if not changed then return end
    local t = {label=label, pno=model.pno, vno=model.vno, page=final}
    function t:redo(doc) self.page = doc:set(self.pno, self.page) end
    t.undo = t.redo
    model:register(t)
    model:autoRunLatex()
end


----------------------------------------
shortcuts.ipelet_1_enumerate = "Shift+F5"