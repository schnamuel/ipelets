label = "select_just_one"
about = "Select the highest-numbered object that matches a selection rectangle."

local mode = "select_just_one"
local identity = ipe.Matrix()
local Tool = {}
Tool.__index = Tool

local function boxshape(a, b)
  local c = ipe.Vector(a.x, b.y)
  local d = ipe.Vector(b.x, a.y)
  return { type = "curve", closed = true,
    { type = "segment", a, c },
    { type = "segment", c, b },
    { type = "segment", b, d },
  }
end

local function selection_bounds(object)
  -- Use the actual bounds, as in SelectTool, excluding spline control points.
  local bounds = ipe.Rect()
  object:addToBBox(bounds, identity, false)
  return bounds
end

function Tool:eligible(index)
  return self.page:visible(self.view, index)
    and not self.page:isLocked(self.page:layerOf(index))
end

function Tool:rectangleTarget()
  local rectangle = ipe.Rect()
  rectangle:add(self.start)
  rectangle:add(self.corner)
  local matches = self.corner.x < self.start.x and rectangle.intersects or rectangle.contains
  for index = #self.page, 1, -1 do
    if self:eligible(index) and matches(rectangle, selection_bounds(self.page[index])) then
      return index
    end
  end
end

function Tool:clickTargets(variant)
  local targets = {}
  for index = #self.page, 1, -1 do
    if self:eligible(index) then
      local object = self.page[index]
      local object_variant = variant and object:get("variant")
      if not object_variant or object_variant == "undefined" or object_variant == variant then
        local distance = self.page:distance(index, self.start, self.radius)
        if distance < self.radius then
          if object:type() == "reference" and distance < self.radius / 2 then
            distance = distance - self.radius
          end
          targets[#targets + 1] = { index = index, distance = distance }
        end
      end
    end
  end
  table.sort(targets, function(a, b)
    if a.distance == b.distance then return a.index > b.index end
    return a.distance < b.distance
  end)
  return targets
end

function Tool:previewClick()
  local candidate = self.targets[self.current]
  local shape = {}
  if candidate then
    local bounds = selection_bounds(self.page[candidate.index])
    if not bounds:isEmpty() then
      local padding = (3 / self.ui:zoom()) * ipe.Vector(1, 1)
      shape[1] = boxshape(bounds:bottomLeft() - padding, bounds:topRight() + padding)
    end
  end
  self.setShape(shape, 1)
  self.ui:update(false)
end

function Tool:mouseMove()
  self.corner = self.ui:unsnappedPos()
  if not self.dragging and (self.corner - self.start):sqLen() > 9 then
    self.dragging = true
    self.setShape({}, 1)
  end
  if self.dragging then
    self.setShape({ boxshape(self.start, self.corner) })
    self.ui:update(false)
  end
end

function Tool:mouseButton(_, _, press)
  if not press then
    local target
    if self.dragging then
      target = self:rectangleTarget()
    elseif self.targets[self.current] then
      target = self.targets[self.current].index
    end

    if not self.with_shift then
      self.page:deselectAll()
      if target then self.page:setSelect(target, 1) end
    elseif target then
      if self.page:select(target) then
        self.page:setSelect(target, nil)
        self.page:ensurePrimarySelection()
      else
        local primary = self.page:primarySelection()
        if primary then self.page:setSelect(primary, 2) end
        self.page:setSelect(target, 1)
      end
    end
  end
  self.ui:finishTool()
end

function Tool:key(text)
  if text == "\027" then
    self.ui:finishTool()
    return true
  elseif text == " " and not self.dragging and #self.targets > 0 then
    self.current = self.current % #self.targets + 1
    self:previewClick()
    return true
  end
  return false
end

local model_class = _G.MODEL

local snap_indicators = {
  { "snapvtx", "v" }, { "snapctl", "c" }, { "snapbd", "b" }, { "snapint", "x" },
  { "snapgrid", "+" }, { "snapangle", "r" }, { "snapcustom", "#" }, { "snapauto", "a" },
}

local function update_status_indicator(model)
  -- The snap field stays visible while Ipe displays or clears temporary messages.
  local flags = {}
  for index, indicator in ipairs(snap_indicators) do
    flags[index] = model.snap[indicator[1]] and indicator[2] or "-"
  end
  local text = table.concat(flags) .. " " .. model.snap.gridsize .. " " .. model.snap.anglesize
  if model.mode == mode then
    if config.toolkit == "qt" then
      text = "<b>[select just one]</b>&nbsp;&nbsp;|&nbsp;&nbsp;" .. text
    else
      text = "[select just one]  |  " .. text
    end
  end
  model.ui:setSnapIndicator(text)
end

if not model_class.startSelectJustOne then
  local start_mode_tool = model_class.startModeTool
  function model_class:startModeTool(modifiers)
    if self.mode == mode then
      self:startSelectJustOne(modifiers.shift)
    else
      start_mode_tool(self, modifiers)
    end
  end

  local action = model_class.action
  function model_class:action(name)
    local was_active = self.mode == mode
    action(self, name)
    if was_active and self.mode ~= mode then update_status_indicator(self) end
  end

  local set_snap = model_class.setSnap
  function model_class:setSnap()
    set_snap(self)
    if self.mode == mode then update_status_indicator(self) end
  end
end

function model_class:startSelectJustOne(with_shift)
  local tool = _G.setmetatable({
    ui = self.ui,
    page = self:page(),
    view = self.vno,
    with_shift = with_shift,
    start = self.ui:unsnappedPos(),
    radius = prefs.select_distance / self.ui:zoom(),
    current = 1,
  }, Tool)
  tool.targets = tool:clickTargets(self.attributes.variant)

  self.ui:shapeTool(tool)
  self.ui:setCursor("cross")
  tool.setColor(1, 0, 1)
  local radius, start = tool.radius, tool.start
  if radius > 0 then
    tool.setShape({ { type = "ellipse", ipe.Matrix(radius, 0, 0, radius, start.x, start.y) } })
  end
  tool:previewClick()
end

function run(model)
  local was_active = model.mode == mode
  model:action("mode_select")
  model.ui:setActionState("mode_select", true)
  if not was_active then
    model.mode = mode
    update_status_indicator(model)
  end
end

shortcuts.ipelet_1_select_just_one = "Shift+S"
