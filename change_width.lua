label = "Change Width"

local function boxshape(v1, v2)
    return { type="curve", closed=true;
         { type="segment"; v1, ipe.Vector(v1.x, v2.y) },
         { type="segment"; ipe.Vector(v1.x, v2.y), v2 },
         { type="segment"; v2, ipe.Vector(v2.x, v1.y) } }
end

local function isMinipage(obj)
  return obj:type() == "text" and obj:get("minipage")
end

local function bounds(obj)
  local box = ipe.Rect()
  obj:addToBBox(box, ipe.Matrix(), false)
  return box
end

local function horizontalScale(obj)
  local mode = obj:get("transformations")
  if mode == "translations" then return 1 end
  local axis = obj:matrix():linear() * ipe.Vector(1, 0)
  if mode == "rigid" then
    return math.abs(math.cos(axis:angle()))
  end
  return math.abs(axis.x)
end

CHANGEWIDTHTOOL = {}
CHANGEWIDTHTOOL.__index = CHANGEWIDTHTOOL

function CHANGEWIDTHTOOL:new(model, prim, selection)
  local page = model:page()
  local obj = page[prim]
  local tool = {}
  _G.setmetatable(tool, CHANGEWIDTHTOOL)
  tool.model = model
  tool.pos = obj:matrix() * obj:position()
  tool.wid = obj:get("width")
  tool.align = obj:get("horizontalalignment")
  tool.prim = prim
  tool.non_minipages = 0
  tool.previews = {}
  for _, i in ipairs(selection) do
    local paragraph = page[i]
    if isMinipage(paragraph) then
      local preview = { index = i, obj = paragraph:clone(), matrix = paragraph:matrix(),
        width = paragraph:get("width"), right = bounds(paragraph):topRight().x,
        scale = horizontalScale(paragraph) }
      tool.previews[#tool.previews + 1] = preview
      if i == prim then tool.primaryPreview = preview.obj end
    else
      tool.non_minipages = tool.non_minipages + 1
    end
  end
  tool.dir = tool.align == "right" and -1 or 1
  model.ui:shapeTool(tool)
  tool.setColor(1.0, 0, 1.0)
  tool:updatePreview()
  return tool
end

function CHANGEWIDTHTOOL:updatePreview()
  local shape = {}
  for _, preview in ipairs(self.previews) do
    local box = bounds(preview.obj)
    shape[#shape + 1] = boxshape(box:topRight(), box:bottomLeft())
  end
  self.setShape(shape)
  self.model.ui:update(false) -- update tool
end

function CHANGEWIDTHTOOL:resizePreviews()
  local w = self.model.ui:pos()
  local width = self.wid + self.dir * (w.x - self.v.x)
  if width <= 0 then return false end
  self.primaryPreview:set("width", width)
  if self.primaryPreview:get("width") <= 0 then return false end
  local right = bounds(self.primaryPreview):topRight().x
  for _, preview in ipairs(self.previews) do
    if preview.index ~= self.prim then
      -- Resize from the original left edge, then reposition centered or right-aligned text.
      local newWidth = preview.width
      if preview.scale > 1e-9 then
        newWidth = newWidth + (right - preview.right) / preview.scale
      end
      if newWidth <= 0 then return false end
      local obj = preview.obj
      obj:set("width", newWidth)
      if obj:get("width") <= 0 then return false end
      obj:setMatrix(preview.matrix)
      local dx = right - bounds(obj):topRight().x
      if math.abs(dx) > 1e-9 then
        obj:setMatrix(ipe.Translation(dx, 0) * preview.matrix)
      end
    end
  end
  return true
end

function CHANGEWIDTHTOOL:mouseButton(button, modifiers, press)
  if press then
    if not self.v then self.v = self.model.ui:pos() end
    if self.align == "hcenter" and self.v.x < self.pos.x then self.dir = -1 end
  else
    if not self.v then return end
    local valid = self:resizePreviews()
    self.model.ui:finishTool()
    if not valid then
      self.model:warning("The common right edge must leave every paragraph with a positive width.")
      return
    end
    local p = self.model:page()
    local final = p:clone()
    local changed = false
    for _, preview in ipairs(self.previews) do
      local obj = preview.obj
      if preview.width ~= obj:get("width") or preview.matrix ~= obj:matrix() then
        final:replace(preview.index, obj)
        changed = true
      end
    end
    if self.non_minipages > 0 then self.model:warning(self.non_minipages .. " non-minipage") end
    if changed then
      local t = {label="change minipage widths", pno=self.model.pno, vno=self.model.vno, page=final}
      function t:redo(doc) self.page = doc:set(self.pno, self.page) end
      t.undo = t.redo
      self.model:register(t)
      self.model:autoRunLatex()
    end
  end
end

function CHANGEWIDTHTOOL:mouseMove()
  if self.v and self:resizePreviews() then
    self:updatePreview()
  end
end

function CHANGEWIDTHTOOL:key(text, modifiers)
  if text == "\027" then
    self.model.ui:finishTool()
    return true
  else
    return false
  end
end

function run(model)
    local p = model:page()
    local prim = p:primarySelection()
    if not prim then
        model.ui:explain("no selection")
        return
    end

    if not isMinipage(p[prim]) then
        model.ui:explain("the primary selection is not a minipage")
        return
    end
    CHANGEWIDTHTOOL:new(model, prim, model:selection())
end 

--------------------------

shortcuts.ipelet_1_change_width = shortcuts.change_width or shortcuts.ipelet_1_change_width
shortcuts.change_width = nil
