label = "decoration respecting align"

revertOriginal = _G.revertOriginal

about = [[
This variation of the built-in align ipelet includes decorations and symbols in object bounds.
]]

V = ipe.Vector

skip = 8.0

----------------------------------------------------------------------
local function bbox(obj, matrix)
  local box = ipe.Rect()
  obj:addToBBox(box, matrix, false)
  return box
end

function decoration_names(model)
   local sheets = model.doc:sheets()
   local symbols = sheets:allNames("symbol")
   local res = {}
   for _, name in pairs(symbols) do
      if name:find("decoration/") == 1 then
	 res[#res + 1] = name
      end
   end
   return res
end

local function restrict_transform(matrix, transformations)
  if transformations == "translations" then
    return ipe.Translation(matrix:translation())
  elseif transformations == "rigid" then
    local coeff = matrix:elements()
    return ipe.Translation(matrix:translation()) * ipe.Rotation(V(coeff[1], coeff[2]):angle())
  end
  return matrix
end

local function object_bounds(sheets)
  local symbols, active = {}, {}
  local symbol_transforms

  local function symbol_definition(name)
    if symbols[name] == nil then
      symbols[name] = sheets:find("symbol", name) or false
    end
    return symbols[name]
  end

  local function symbol_transform(name)
    -- The cascade returns the symbol's object. The symbol wrapper's
    -- transformation restriction is available in the stylesheet XML.
    if not symbol_transforms then
      symbol_transforms = {}
      for i = 1, sheets:count() do
        for attrs in sheets:sheet(i):xml():gmatch("<symbol%s+([^>]+)>") do
          local key = attrs:match('^name="([^"]*)"')
          if key and symbol_transforms[key] == nil then
            symbol_transforms[key] = attrs:match('%s+transformations="([^"]*)"') or "affine"
          end
        end
      end
    end
    return symbol_transforms[name]
  end

  local function bounds(obj, parent)
    local kind = obj:type()
    if kind == "reference" then
      local name = obj:symbol()
      local symbol = symbol_definition(name)
      if not symbol or active[name] then return bbox(obj, parent) end

      local matrix = parent * obj:matrix() * ipe.Translation(obj:position())
      matrix = restrict_transform(matrix, obj:get("transformations"))
      matrix = restrict_transform(matrix, symbol_transform(name))
      local flags = name:match("%(([^()]*)%)$")
      if flags and flags:find("x", 1, true) then
        local size = sheets:find("symbolsize", obj:get("symbolsize"))
        matrix = matrix * ipe.Matrix(size, 0, 0, size, 0, 0)
      end

      active[name] = true
      local box = bounds(symbol, matrix)
      active[name] = nil
      return box
    elseif kind ~= "group" then
      return bbox(obj, parent)
    end

    local matrix = restrict_transform(parent * obj:matrix(), obj:get("transformations"))
    local box = ipe.Rect()
    for _, child in ipairs(obj:elements()) do
      box:add(bounds(child, matrix))
    end
    local clip = obj:clip()
    if clip and not box:isEmpty() then
      box:clipTo(bbox(ipe.Path({}, clip), matrix))
    end

    -- Ipe positions a group's decoration from its native content bounds
    -- and draws it outside the group's own clip.
    local name = obj:get("decoration")
    local symbol = name ~= "normal" and symbol_definition(name)
    if symbol and not active[name] then
      active[name] = true
      local template = bounds(symbol, ipe.Matrix())
      active[name] = nil
      local content = bbox(obj, parent)
      if not content:isEmpty() and not template:isEmpty() then
        box:add(V(content:left() + math.min(0, template:left() - 100),
                  content:bottom() + math.min(0, template:bottom() - 100)))
        box:add(V(content:right() + math.max(0, template:right() - 300),
                  content:top() + math.max(0, template:top() - 200)))
      end
    end
    return box
  end

  return function(obj) return bounds(obj, ipe.Matrix()) end
end

local function adjusted_boxes(model)
  local p = model:page()
  local bounds = object_bounds(model.doc:sheets())
  local boxes = {}
  for i, obj, sel in p:objects() do
    if sel then
      local box = bounds(obj)
      if box:isEmpty() then box = p:bbox(i) end
      boxes[i] = {box:top(), box:bottom(), box:left(), box:right()}
    end
  end
  return boxes
end

function get_baseline(p, prim, box)
  local pref = V(box[3], box[2])
  local pobj = p[prim]
  if pobj:type() == "text" then
    pref = pobj:matrix() * pobj:position() 
    return pref
  end

  if pobj:type() == "group" then
    local elements = pobj:elements()
    for _,obj in ipairs(elements) do
      if obj:type() == "text" then
        pref = pobj:matrix() * obj:matrix() * obj:position()
        return pref
      end
    end
  end
  return pref
end


function set_skip(model)
  local str = model:getString("Enter skip in points")
  if not str or str:match("^%s*$") then return end
  local s = tonumber(str)
  if not s then
    model:warning("Enter distance between consecutive objects in points")
    return
  end
  skip = s
  model.ui:explain("set skip distance to " .. skip .. " points")
end

----------------------------------------------------------------------

local function register_moves(model, description, moves)
  if not _G.next(moves) then return end
  local t = {label=description, pno=model.pno, vno=model.vno,
             original=model:page():clone(), undo=revertOriginal}
  function t:redo(doc)
    for i, move in pairs(moves) do doc[self.pno]:transform(i, move) end
  end
  model:register(t)
end

function simple_align(model, num)
  local p = model:page()
  if not p:hasSelection() then model.ui:explain("no selection") return end

  local pin = {}
  local selection = {}
  for i, obj, sel, lay in p:objects() do
    if sel == 2 then
      pin[obj:get("pinned")] = true
      selection[#selection + 1] = i
    end
  end
  if #selection == 0 then
     if (num >= 1 and num <= 7) then
	page_align(model, num)
     else
	model.ui:explain("nothing to align")
     end
     return
  end

  if (pin.fixed or
      pin.horizontal and methods[num].need_h or
      pin.vertical and methods[num].need_v) then
    model:warning("Cannot align objects",
		  "Some object is pinned and cannot be moved")
    return
  end

  local prim = p:primarySelection()
  local boxes = adjusted_boxes(model)
  local p_adjusted = boxes[prim]
  local pref = get_baseline(p, prim, p_adjusted)

  local moves = {}
  for _, i in ipairs(selection) do
    local box = boxes[i]
    local vx, vy = 0, 0
    if num == 1 then vy = p_adjusted[1] - box[1]
    elseif num == 2 then vy = p_adjusted[2] - box[2]
    elseif num == 3 then vx = p_adjusted[3] - box[3]
    elseif num == 4 then vx = p_adjusted[4] - box[4]
    elseif num == 8 then vy = pref.y - get_baseline(p, i, box).y
    else
      if num == 5 or num == 6 then vx = (p_adjusted[3]+p_adjusted[4]-box[3]-box[4])/2 end
      if num == 5 or num == 7 then vy = (p_adjusted[1]+p_adjusted[2]-box[1]-box[2])/2 end
    end
    if vx ~= 0 or vy ~= 0 then moves[i] = ipe.Translation(V(vx, vy)) end
  end
  register_moves(model, "align " .. methods[num].label, moves)
end

----------------------------------------------------------------------

function page_align(model, num)
   local p = model:page()
   if not p:hasSelection() then model.ui:explain("no selection") return end

   local pin = {}
   local selection = {}
   for i, obj, sel, lay in p:objects() do
      if sel then
	 pin[obj:get("pinned")] = true
	 selection[#selection + 1] = i
      end
   end
   if #selection == 0 then model.ui:explain("nothing to align") return end

   if (pin.fixed or
	  pin.horizontal and methods[num].need_h or
       pin.vertical and methods[num].need_v) then
      model:warning("Cannot align objects", "Some object is pinned and cannot be moved")
      return
   end

   local layout = model.doc:sheets():find("layout")
   local pref = -layout.origin
   local pbox = ipe.Rect()
   pbox:add(pref)
   pbox:add(pref + layout.papersize)

   local boxes = adjusted_boxes(model)
   local moves = {}
   for _, i in ipairs(selection) do
     local box = boxes[i]
     local vx, vy = 0, 0
     if num == 1 then vy = layout.framesize.y - box[1]
     elseif num == 2 then vy = -box[2]
     elseif num == 3 then vx = -box[3]
     elseif num == 4 then vx = layout.framesize.x - box[4]
     else
       if num == 5 or num == 6 then vx = (pbox:left()+pbox:right()-box[3]-box[4])/2 end
       if num == 5 or num == 7 then vy = (pbox:bottom()+pbox:top()-box[1]-box[2])/2 end
     end
     if vx ~= 0 or vy ~= 0 then moves[i] = ipe.Translation(V(vx, vy)) end
   end
   register_moves(model, "align " .. methods[num].label, moves)
end

----------------------------------------------------------------------

function sequence_align_setup(model, num, movement)
  local p = model:page()
  if not p:hasSelection() then model.ui:explain("no selection") return end

  local pin = {}
  for i, obj, sel, lay in p:objects() do
    if sel then pin[obj:get("pinned")] = true end
  end

  if pin.fixed or pin[movement] then
    model:warning("Cannot align objects",
		  "Some object is pinned and cannot be moved")
    return false
  end

  return true
end

----------------------------------------------------------------------

function ltr_skip(boxes, selection)
  local dx = { 0 }
  local xtarget = boxes[selection[1]][4] + skip
  for i = 2,#selection do
    local j = selection[i]
    local box = boxes[j]
    dx[i] = xtarget - box[3]
    xtarget = xtarget + box[4] - box[3] + skip
  end
  return dx
end

function ltr_equal_gaps(boxes, selection)
  local dx = { 0 }
  local total = 0.0
  for _,i in ipairs(selection) do 
    local box = boxes[i]
    total = total + box[4] - box[3]
  end
  local skip = (boxes[selection[#selection]][4]
	    - boxes[selection[1]][3] - total) / (#selection - 1)

  local xtarget = boxes[selection[1]][4] + skip
  for i = 2,#selection-1 do
    local j = selection[i]
    local box = boxes[j]
    dx[i] = xtarget - box[3]
    xtarget = xtarget + box[4] - box[3] + skip
  end
  dx[#selection] = 0
  return dx
end

function ltr_grid(boxes, selection, doc)
  local dx = { 0 }
  local total = 0.0
  for _,i in ipairs(selection) do 
    local box = boxes[i]
    total = total + box[4] - box[3]
  end
  local frame = doc:sheets():find("layout").framesize

  local skip = (frame.x - total) / (#selection + 1)

  local xtarget = skip
  for i = 1,#selection do
    local j = selection[i]
    local box = boxes[j]
    dx[i] = xtarget - box[3]
    xtarget = xtarget + box[4] - box[3] + skip
  end
  return dx
end

function ltr_centers(boxes, selection)
  local dx = { 0 }
  local front = boxes[selection[1]]
  local rear = boxes[selection[#selection]]
  local fcenter = (front[3] + front[4]) / 2
  local rcenter = (rear[3] + rear[4]) / 2
  local step = (rcenter - fcenter) / (#selection - 1)
  for i = 2,#selection-1 do
    local box = boxes[selection[i]]
    local center = (box[3] + box[4]) / 2
    dx[i] = (fcenter + (i-1) * step) - center
  end
  dx[#selection] = 0
  return dx
end

function ltr_left(boxes, selection)
  local dx = { 0 }
  local front = boxes[selection[1]]
  local rear = boxes[selection[#selection]]
  local fleft = front[3]
  local step = (rear[3] - fleft) / (#selection - 1)
  for i = 2,#selection-1 do
    local box = boxes[selection[i]]
    dx[i] = (fleft + (i-1) * step) - box[3]
  end
  dx[#selection] = 0
  return dx
end

function ltr_right(boxes, selection)
  local dx = { 0 }
  local front = boxes[selection[1]]
  local rear = boxes[selection[#selection]]
  local fright = front[4]
  local step = (rear[4] - fright) / (#selection - 1)
  for i = 2,#selection-1 do
    local box = boxes[selection[i]]
    dx[i] = (fright + (i-1) * step) - box[4]
  end
  dx[#selection] = 0
  return dx
end

function ltr(model, num)
  if not sequence_align_setup(model, num, "horizontal") then return end

  local selection = model:selection()
  local boxes = adjusted_boxes(model)
  table.sort(selection, function (a,b)
			  return (boxes[a][3] < boxes[b][3])
			end)

  if #selection == 1 or
    #selection == 2 and methods[num].compute ~= ltr_skip and methods[num].compute ~= ltr_grid then
    model.ui:explain("nothing to distribute")
    return
  end
  local dx = methods[num].compute(boxes, selection, model.doc)

  local moves = {}
  for i, objno in ipairs(selection) do
    if dx[i] ~= 0 then moves[objno] = ipe.Translation(V(dx[i], 0)) end
  end
  register_moves(model, methods[num].label, moves)
end

----------------------------------------------------------------------

function ttb_skip(boxes, selection)
  local dy = { 0 }
  local box = boxes[selection[1]]
  local ytarget = box[2] - skip
  for i = 2,#selection do
    local j = selection[i]
    box = boxes[selection[i]]
    dy[i] = ytarget - box[1]
    ytarget = ytarget - box[1] + box[2] - skip
  end
  return dy
end

function btt_skip(boxes, selection)
  local dy = ttb_skip(boxes, selection)
  local diff = dy[#selection]
  for i =1,#selection do
    dy[i] = dy[i]-diff
  end
  return dy
end

function ttb_equal_gaps(boxes, selection)
  local dy = { 0 }
  local total = 0.0
  for _,i in ipairs(selection) do 
    local box = boxes[i]
    total = total + box[1] - box[2]
   end
  local skip = (boxes[selection[1]][1]
	    - boxes[selection[#selection]][2]
	- total) / (#selection - 1)

  local ytarget = boxes[selection[1]][2] - skip
  for i = 2,#selection-1 do
    local j = selection[i]
    local box = boxes[j]
    dy[i] = ytarget - box[1]
    ytarget = ytarget - box[1] + box[2] - skip
  end
  dy[#selection] = 0
  return dy
end

function ttb_grid(boxes, selection, doc)
  local dy = {}
  local total = 0.0
  for _,i in ipairs(selection) do 
    local box = boxes[i]
    total = total + box[1] - box[2]
  end
  local frame = doc:sheets():find("layout").framesize

  local skip = (frame.y - total) / (#selection + 1)

  local ytarget = skip
  for k = 1,#selection do
    local i = #selection + 1 - k
    local j = selection[i]
    local box = boxes[j]
    dy[i] = ytarget - box[2]
    ytarget = ytarget + box[1] - box[2] + skip
  end
  return dy
end

function ttb_centers(boxes, selection)
  local dy = { 0 }
  local front = boxes[selection[1]]
  local rear = boxes[selection[#selection]]
  local fcenter = (front[1] + front[2]) / 2
  local rcenter = (rear[1] + rear[2]) / 2
  local step = (fcenter - rcenter) / (#selection - 1)
  for i = 2,#selection-1 do
    local box = boxes[selection[i]]
    local center = (box[1] + box[2]) / 2
    dy[i] = (fcenter - (i-1) * step) - center
  end
  dy[#selection] = 0
  return dy
end


function ttb_top(boxes, selection)
  local dy = { 0 }
  local front = boxes[selection[1]]
  local rear = boxes[selection[#selection]]
  local ftop = front[1]
  local step = (ftop - rear[1]) / (#selection - 1)
  for i = 2,#selection-1 do
    local box = boxes[selection[i]]
    dy[i] = (ftop - (i-1) * step) - box[1]
  end
  dy[#selection] = 0
  return dy
end

function ttb_bottom(boxes, selection)
  local dy = { 0 }
  local front = boxes[selection[1]]
  local rear = boxes[selection[#selection]]
  local fbottom = front[2]
  local step = (fbottom - rear[2]) / (#selection - 1)
  for i = 2,#selection-1 do
    local box = boxes[selection[i]]
    dy[i] = (fbottom - (i-1) * step) - box[2]
  end
  dy[#selection] = 0
  return dy
end

function ttb(model, num)
  if not sequence_align_setup(model, num, "vertical") then return end

  local selection = model:selection()
  local boxes = adjusted_boxes(model)
  table.sort(selection, function (a,b)
			  return (boxes[a][1] > boxes[b][1])
			end)

  if #selection == 1 or
    #selection == 2 and methods[num].compute ~= ttb_skip and methods[num].compute ~= ttb_grid and methods[num].compute ~= btt_skip then
    model.ui:explain("nothing to distribute")
    return
  end
  local dy = methods[num].compute(boxes, selection, model.doc)

  local moves = {}
  for i, objno in ipairs(selection) do
    if dy[i] ~= 0 then moves[objno] = ipe.Translation(V(0, dy[i])) end
  end
  register_moves(model, methods[num].label, moves)
end

----------------------------------------------------------------------

methods = {
  { label = "align top", run = simple_align, need_v = true },
  { label = "align bottom", run = simple_align, need_v = true },
  { label = "align left", run = simple_align, need_h = true },
  { label = "align right", run = simple_align, need_h = true },
  { label = "align center", run = simple_align, need_v = true, need_h = true },
  { label = "align H center", run = simple_align, need_h = true },
  { label = "align V center", run = simple_align, need_v = true },
  { label = "align baseline", run = simple_align, need_v = true },
  { label = "distribute left to right", run=ltr, compute = ltr_skip },
  { label = "distribute horizontally", run=ltr, compute = ltr_equal_gaps },
  { label = "distribute H centers evenly", run=ltr, compute = ltr_centers },
  { label = "distribute left sides evenly", run=ltr, compute = ltr_left },
  { label = "distribute right sides evenly", run=ltr, compute = ltr_right },
  { label = "distribute top to bottom", run=ttb, compute = ttb_skip },
  { label = "distribute vertically", run=ttb, compute = ttb_equal_gaps },
  { label = "distribute V centers evenly", run=ttb, compute = ttb_centers },
  { label = "distribute top sides evenly", run=ttb, compute = ttb_top }, 
  { label = "distribute bottom sides evenly", run=ttb, compute = ttb_bottom }, 
  { label = "set skip...", run = set_skip },
  { label = "distribute horizontally in grid", run=ltr, compute = ltr_grid },
  { label = "distribute vertically in grid", run=ttb, compute = ttb_grid },
  { label = "distribute bottom to top", run=ttb, compute = btt_skip },
}

----------------------------------------------------------------------

--remapping shortcuts to decoration_respecting_align instead
shortcuts.ipelet_1_align = nil --align top
shortcuts.ipelet_2_align = "Alt+Shift+B" --align bottom
shortcuts.ipelet_3_align = nil --align left
shortcuts.ipelet_4_align = "Alt+Shift+R" --align right
shortcuts.ipelet_5_align = nil
shortcuts.ipelet_6_align = nil
shortcuts.ipelet_7_align = nil
shortcuts.ipelet_10_align = "Ctrl+Alt+Shift+H" --distribute horizontally
shortcuts.ipelet_14_align = nil--distribute with skip
shortcuts.ipelet_15_align = "Ctrl+Alt+Shift+V" --distribute vertically

shortcuts.ipelet_1_decoration_respecting_align = "Shift+T" --align top
shortcuts.ipelet_2_decoration_respecting_align = "Shift+B" --align bottom
shortcuts.ipelet_3_decoration_respecting_align = "Shift+L" --align left
shortcuts.ipelet_4_decoration_respecting_align = "Shift+R" --align right
shortcuts.ipelet_5_decoration_respecting_align = "Shift+C" --align center
shortcuts.ipelet_6_decoration_respecting_align = "Shift+H" --align horizontally
shortcuts.ipelet_7_decoration_respecting_align = "Shift+V" --align vertically
shortcuts.ipelet_8_decoration_respecting_align = nil --align baseline
shortcuts.ipelet_10_decoration_respecting_align = "Alt+Shift+H" --distribute horizontally
shortcuts.ipelet_14_decoration_respecting_align = "Alt+Shift+T" --distribute with skip
shortcuts.ipelet_15_decoration_respecting_align = "Alt+Shift+V" --distribute vertically
shortcuts.ipelet_20_decoration_respecting_align = "Alt+Shift+G" --distribute horizontally on grid
shortcuts.ipelet_21_decoration_respecting_align = "Ctrl+Alt+Shift+G" --distribute vertically on grid
shortcuts.ipelet_22_decoration_respecting_align = "Ctrl+Alt+Shift+T" --distribute with skip from bottom to top
