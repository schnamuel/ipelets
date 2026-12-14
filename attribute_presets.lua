label = "Attribute presets"
about = "Save the primary selection's drawing attributes to a numbered card and recall them later."

local V = ipe.Vector
local artwork_inset = V(12, 22)
local Presets = {}
Presets.__index = Presets

local properties = {
  "stroke", "fill", "pen", "opacity", "strokeopacity", "pathmode", "dashstyle",
  "farrow", "farrowshape", "farrowsize", "rarrow", "rarrowshape", "rarrowsize",
  "linecap", "linejoin", "fillrule", "tiling", "gradient", "strokegradient",
  "textsize", "textstyle", "labelstyle", "horizontalalignment", "verticalalignment",
  "symbolsize", "markshape",
}

local function same_value(a, b)
  if a == b then return true end
  return _G.type(a) == "table" and _G.type(b) == "table" and a.r == b.r and a.g == b.g and a.b == b.b
end

-- These attributes default to "normal" when absent from Ipe's toolbar settings.
local implicit_defaults = { labelstyle="normal", strokegradient="normal" }

local function matches_attributes(saved, current)
  for prop, value in pairs(saved) do
    local actual = current[prop]
    if actual == nil then actual = implicit_defaults[prop] end
    if not same_value(value, actual) then return false end
  end
  return true
end

local function get_attribute(object, prop)
  -- Some properties were added after Ipe 7.2.
  local ok, value = _G.pcall(object.get, object, prop)
  if ok and value ~= "undefined" then return value end
end

local function uses_gradient(object, prop, style)
  local name = get_attribute(object, prop)
  if not name or name == "normal" then return false end
  local map = style.map.gradient
  return style.sheets:has("gradient", (map and map[name]) or name)
end

local function unused_path_attributes(object, style)
  local mode = object:get("pathmode")
  local stroked, filled = mode ~= "filled", mode ~= "stroked"
  local forward, reverse = object:get("farrow"), object:get("rarrow")
  local arrows = forward or reverse
  local outline = stroked or arrows
  local fill_gradient = filled and uses_gradient(object, "gradient", style)
  local stroke_gradient = stroked and uses_gradient(object, "strokegradient", style)
  return {
    stroke = not stroked or (stroke_gradient and not arrows),
    dashstyle = not stroked, strokegradient = not stroked,
    pen = not outline, linecap = not outline, linejoin = not outline, strokeopacity = not outline,
    fill = not filled or (fill_gradient and not (arrows and mode == "filled")),
    fillrule = not filled, tiling = not filled or fill_gradient, gradient = not filled,
    opacity = not (filled or arrows),
    farrowshape = not forward, farrowsize = not forward,
    rarrowshape = not reverse, rarrowsize = not reverse,
  }
end

local function collect_attributes(object, attributes, mixed, style)
  local kind = object:type()
  if kind == "group" then
    for _, child in ipairs(object:elements()) do collect_attributes(child, attributes, mixed, style) end
    return
  end
  local minipage = kind == "text" and object:get("minipage")
  local unused = kind == "path" and unused_path_attributes(object, style) or {}
  for _, prop in ipairs(properties) do
    if not mixed[prop] and not unused[prop]
       and (prop ~= "textstyle" or minipage) and (prop ~= "labelstyle" or not minipage) then
      local value = get_attribute(object, prop)
      if value ~= nil then
        if attributes[prop] ~= nil and not same_value(attributes[prop], value) then
          attributes[prop], mixed[prop] = nil, true
        else
          attributes[prop] = value
        end
      end
    end
  end
end

local function saved_attributes(object, style)
  local attributes = {}
  collect_attributes(object, attributes, {}, style)
  attributes.pinned = object:get("pinned")
  return attributes
end

local function rendering()
  for _, ipelet in ipairs(_G.ipelets) do
    if ipelet.name == "overlap_picker" then return ipelet.card_rendering end
  end
end

function Presets:restore()
  local model = self.model
  if self.display then
    self.set_page(model.ui, model:page(), model.pno, model.vno, self.base_sheets)
    self.display = nil
    self.update(model.ui)
  end
  self.cards, self.sheets = {}, nil
  self.timer:stop()
end

function Presets:draw(source, zoom, pan, size)
  local model, cards = self.model, self.rendering
  local page = source:clone()
  local layer = page:addLayer()
  page:setVisible(model.vno, layer, true)
  page:setLocked(layer, true)
  page:setSnapping(layer, "never")

  if not self.sheets then
    local sheets, sheet = self.base_sheets:clone(), ipe.Sheet()
    self.shadows = cards.shadows(sheets, sheet)
    sheets:insert(1, sheet)
    self.sheets = sheets
  end

  local digits = {}
  for i = 1, 10 do
    local digit = i % 10
    if self.slots[digit] then digits[#digits + 1] = digit end
  end
  local count, pixel = #digits, 1/zoom
  local pitch = cards.size.x + cards.gap
  local scale = math.min(1, 0.94*size.x/(count*pitch - cards.gap),
                            0.9*size.y/(cards.size.y + cards.margin))
  local half = (pixel*scale/2) * cards.size
  local canvas_origin = pan - (pixel/2)*size
  local y = scale*(cards.margin + cards.size.y/2)
  local available = scale * (cards.size - artwork_inset)
  local unit = pixel*scale
  self.cards = {}
  for i, digit in ipairs(digits) do
    local slot = self.slots[digit]
    local screen_center = V(size.x/2 + scale*pitch*(i - (count + 1)/2), y)
    local center = canvas_origin + pixel*screen_center
    local shape, bounds = cards.insert(page, layer, center, half, pixel, scale, self.shadows)
    self.cards[digit] = { bounds=bounds, background=#page, hovered=false, matching=false }
    local artwork_center = center - V(0, 4*unit)
    local copy
    if slot.text_image then
      copy = slot.text_image:clone()
      copy:setMatrix(ipe.Matrix(unit, 0, 0, unit, artwork_center.x, artwork_center.y))
    else
      copy = cards.preview_copy(model.ui, slot.object, slot, slot.style, artwork_center, available, pixel)
    end
    local parts = { copy }
    if slot.label then
      local number = slot.label.art:clone()
      -- Anchor the bitmap to whole screen pixels before applying the view transform.
      local offset = screen_center + scale*V(7 - cards.size.x/2, cards.size.y/2 - 16)
      local baseline = canvas_origin + pixel*V(math.floor(offset.x + 0.5), math.floor(offset.y + 0.5))
      number:setMatrix(ipe.Matrix(unit, 0, 0, unit, baseline.x, baseline.y))
      parts[#parts + 1] = number
    end
    local clipped = ipe.Group(parts)
    clipped:setClip(shape)
    page:insert(nil, clipped, nil, layer)
  end

  self.set_page(model.ui, page, model.pno, model.vno, self.sheets)
  self.display, self.zoom, self.pan, self.size, self.count = page, zoom, pan, size, #source
  self.selection = {}
  for i, _, selected in source:objects() do
    if selected then self.selection[i] = selected end
  end
end

function Presets:card_at(pos)
  for digit, card in pairs(self.cards) do
    if card.bounds:contains(pos) then return digit end
  end
end

function Presets:highlight_cards()
  local model, zoom, pan, size = self.model, self.zoom, self.pan, self.size
  local center = V(size.x/2, -size.y/2)
  local pos = model.ui:unsnappedPos()
  if pos ~= self.last_mouse_pos then
    self.last_mouse_pos = pos
    -- Ipe keeps its last world position until the next mouse event.
    self.mouse_offset = center + zoom*(pos - pan)
  end
  local hovered = self:card_at(pan + (1/zoom)*(self.mouse_offset - center))
  local changed = false
  for digit, card in pairs(self.cards) do
    local is_hovered = digit == hovered
    local matching = matches_attributes(self.slots[digit].attributes, model.attributes)
    if card.hovered ~= is_hovered or card.matching ~= matching then
      self.rendering.highlight(self.display, card.background, 1/zoom, is_hovered, matching)
      card.hovered, card.matching, changed = is_hovered, matching, true
    end
  end
  return changed
end

function Presets:refresh(rebuild)
  if self.suspended or not _G.next(self.slots) then return end
  local model = self.model
  local ui, page = model.ui, model:page()
  local zoom, pan, size = ui:zoom(), ui:pan(), ui:canvasSize()
  if zoom <= 0 or size.x <= 0 or size.y <= 0 then return end
  if rebuild or not self.display or self.zoom ~= zoom or self.pan ~= pan or self.size ~= size
     or self.count ~= #page then
    self:draw(page, zoom, pan, size)
    self:highlight_cards()
    self.update(ui)
    return
  end
  local cards_changed, selection_changed = self:highlight_cards(), false
  if page:hasSelection() or _G.next(self.selection) then
    -- Native selection tools edit the document page directly.
    for i, _, selected in page:objects() do
      if selected ~= self.selection[i] then
        self.selection[i] = selected
        self.display:setSelect(i, selected)
        selection_changed = true
      end
    end
  end
  if cards_changed or selection_changed then self.update(ui, cards_changed) end
end

function Presets:recall(digit)
  local model, slot = self.model, self.slots[digit]
  local attributes = {}
  for prop, value in pairs(model.attributes) do attributes[prop] = value end
  for prop, value in pairs(slot.attributes) do attributes[prop] = value end
  model.attributes = attributes
  model.ui:setAttributes(model.doc:sheets(), attributes)
  self:refresh()
  model.ui:explain("Recalled attributes " .. digit)
end

local function watch_canvas(model)
  local methods = _G.getmetatable(model.ui).__index
  if not methods.attribute_preset_windows then
    local windows = _G.setmetatable({}, { __mode="kv" })
    methods.attribute_preset_windows = windows
    methods.attribute_preset_set_page, methods.attribute_preset_update = methods.setPage, methods.update
    local set_page, update = methods.setPage, methods.update

    function methods:setPage(page, pno, view, sheets)
      set_page(self, page, pno, view, sheets)
      local state = windows[self]
      if not state then return end
      local owner = state.model
      local picker = owner.overlap_picker_tool
      state.suspended = picker and page == picker.preview_page
      state.display = nil
      if state.suspended then return end
      state.base_sheets, state.sheets = sheets, nil
      if owner.doc ~= state.doc then
        state.doc, state.slots, state.cards = owner.doc, {}, {}
        state.timer:stop()
      end
    end

    function methods:update(...)
      local state = windows[self]
      local area = ...
      if state and (area == nil or area == true) and not state.suspended and _G.next(state.slots) then
        state:refresh(true)
      else
        return update(self, ...)
      end
    end
  end

  local state = _G.setmetatable({ model=model, doc=model.doc, slots={}, cards={}, rendering=rendering(),
      set_page=methods.attribute_preset_set_page, update=methods.attribute_preset_update,
      base_sheets=(model.background_grid and model.background_grid.sheets) or model.doc:sheets() }, Presets)
  model.attribute_presets = state
  methods.attribute_preset_windows[model.ui] = state
  state.timer = ipeui.Timer(state, "refresh")
  state.timer:setInterval(40)

  local mouse_button, close_event = model.mouseButtonAction, model.closeEvent
  function model:mouseButtonAction(button, modifiers)
    if not state.suspended and state.display and (button == 1 or button == 0x81 or button == 2) then
      local digit = state:card_at(self.ui:unsnappedPos())
      if digit then
        if button == 2 then
          state.slots[digit] = nil
          if _G.next(state.slots) then state:refresh(true) else state:restore() end
        else
          state:recall(digit)
        end
        return
      end
    end
    return mouse_button(self, button, modifiers)
  end

  function model:closeEvent(...)
    local result = table.pack(close_event(self, ...))
    if self.okay_close or result[1] then state.timer:stop() end
    return table.unpack(result, 1, result.n)
  end
  return state
end

methods = {}
local keys = {}
shortcut_fallbacks = shortcut_fallbacks or {}
for i = 1, 10 do
  local digit = tostring(i % 10)
  methods[i], methods[i + 10] = { label="Save preset " .. digit }, { label="Recall preset " .. digit }
  keys[i], keys[i + 10] = "Ctrl+Shift+" .. digit, digit
end

local model_class = _G.MODEL
if not model_class.attribute_presets_shortcuts then
  local init = model_class.init
  function model_class:init(...)
    self:attribute_presets_shortcuts()
    return init(self, ...)
  end
end

function model_class:attribute_presets_shortcuts()
  -- Customization files have all run before the first window installs its shortcuts.
  for i, key in ipairs(keys) do
    local action = "ipelet_" .. i .. "_attribute_presets"
    for name, shortcut in pairs(shortcuts) do
      if name ~= action and shortcut == key then
        shortcut_fallbacks[i], shortcuts[name] = name, nil
      end
    end
    shortcuts[action] = key
  end
end

function run(model, method)
  local state, digit = model.attribute_presets, method % 10
  if method > 10 then
    if state and state.slots[digit] then return state:recall(digit) end
    if shortcut_fallbacks[method] then return model:action(shortcut_fallbacks[method]) end
    return model.ui:explain("No attributes saved to " .. digit)
  end

  local page = model:page()
  local primary = page:primarySelection()
  if not primary then
    if shortcut_fallbacks[method] then return model:action(shortcut_fallbacks[method]) end
    return model.ui:explain("Select an object to save its attributes")
  end
  if not state then
    if not rendering() then return model.ui:explain("Attribute presets requires the overlap picker ipelet") end
    state = watch_canvas(model)
  end
  local object, cards = page[primary]:clone(), state.rendering
  local style = cards.artwork_style(model.doc:sheets():clone(), page, model.vno, model.doc)
  local extent, decorated = cards.artwork_bounds(object, style)
  if extent:isEmpty() then extent:add(V(0, 0)) end
  local slot = { object=object, attributes=saved_attributes(object, style), style=style,
                 bounds=extent, decorated=decorated,
                 label=cards.render_label(model.ui, tostring(digit)) }
  if object:type() == "text" then
    local pixel = 1/model.ui:zoom()
    local available = cards.size - artwork_inset
    local copy = cards.preview_copy(model.ui, object, slot, style, V(0, 0), available, pixel)
    slot.text_image = cards.render_artwork_image(model, copy, available, pixel)
  end
  state.slots[digit] = slot
  state.timer:start()
  state:refresh(true)
  model.ui:explain("Saved attributes " .. digit)
end
