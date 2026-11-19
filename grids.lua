label = "Generate grid subgraphs"


local function key(x, y)
    return string.format("%.12g;%.12g", x, y)
end

local cartesian = {{1, 0}, {0, 1}}
local strong = {{1, 0}, {0, 1}, {1, 1}, {-1, 1}}

--computes the color the edge is assigned as the average of the marks it connects
local function getColor(sheets, color1, color2)
    local color1 = sheets:find("color", color1)
    local color2 = sheets:find("color", color2)
    return {r=(color1.r + color2.r)/2,g=(color1.g + color2.g)/2,b=(color1.b + color2.b)/2}
end

function run(model, num)
    local p = model:page()
    if not p:primarySelection() then model.ui:explain("no selection") return end
    local s = model:getString("Enter the distance between two horizontally or vertically adjacent vertices", "Create grid", model.snap.gridsize)
    if not s then return end
    local offset = tonumber(s)
    if not offset then 
        model:warning("Please enter a valid number.")
        return
    end

    if offset <= 0 then
        model:warning("Please enter a number larger than 0.")
        return
    end
    local sheets = model.doc:sheets()
    local marks = {}

    --add all marks in a table
    for _,i in ipairs(model:selection()) do
        if p[i]:type() == "reference" then
            local position = p[i]:matrix() * p[i]:position()
            
            -- if the marks have a fill color, e.g., they are fdisk, use this color. Otherwise use the stroke color
            local color = p[i]:get("fill")
            if color == "undefined" then color = p[i]:get("stroke") end
            if color ~= "undefined" then
                marks[key(position.x,position.y)] = {pos=position, color=color}
            end
        end
    end

    local edges = {}
    for _, mark in pairs(marks) do
        for _, step in ipairs(methods[num].neighbors) do
            local pos = mark.pos
            local other = marks[key(pos.x + step[1]*offset, pos.y + step[2]*offset)]
            if other then
                local curve = {type="curve", closed=false, {type="segment", other.pos, pos}}
                local edge = ipe.Path(model.attributes, {curve})
                edge:set("stroke", getColor(sheets, mark.color, other.color))
                edges[#edges+1] = edge
            end
        end
    end
    if #edges == 0 then return end
    local t = {label=methods[num].label, pno=model.pno, vno=model.vno,
               layer=p:layerOf(p:primarySelection())}
    function t:redo(doc)
        local page = doc[self.pno]
        for _, edge in ipairs(edges) do page:insert(nil, edge, nil, self.layer) end
    end
    function t:undo(doc)
        local page = doc[self.pno]
        for _ = 1, #edges do page:remove(#page) end
    end
    model:register(t)
end

methods = {
    { label = "generate induced strong grid subgraph", neighbors=strong},
    { label = "generate induced grid subgraph", neighbors=cartesian},
  }

--------------------------
