label = "Toggle overlap picker"
about = "Choose between overlapping objects with a plain click in Select mode."

local V, identity = ipe.Vector, ipe.Matrix()
local white = { r=1, g=1, b=1 }
local accent = { r=0.227, g=0.463, b=0.941 }
local hover_fill = { r=0.925, g=0.945, b=0.984 }
local card_stroke = { r=0.59, g=0.65, b=0.75 }
local card_width, card_height, ring_margin = 80, 68, 14 -- screen pixels
local preset_card_gap, picker_card_gap, picker_inner_gap = 8, 12, 42 -- screen pixels
local card_corner_radius = 5
local minimum_preview_size = 20 -- screen pixels
local minimum_preview_stroke = 2
local preview_text_size = 20 -- screen pixels
local decoration_samples = 2
local hold_delay = 120 -- milliseconds
local pick_message = "Click or Enter to select, Space / Shift+Space to cycle, Esc to cancel"
local hold_message = "Hover or Space to choose, Shift+Space to go back, release to select"
local Tool = {}
Tool.__index = Tool

local function clamp(value, lower, upper)
  return math.max(lower, math.min(value, upper))
end

local function box(a, b)
  local rect = ipe.Rect()
  rect:add(a)
  rect:add(b)
  return rect
end

local function rectangle(a, b)
  local c, d = V(a.x, b.y), V(b.x, a.y)
  return { { type="curve", closed=true,
    { type="segment", a, c }, { type="segment", c, b }, { type="segment", b, d },
  } }
end

local function ellipse(center, radius)
  return { { type="ellipse", ipe.Matrix(radius, 0, 0, radius, center.x, center.y) } }
end

local function rounded_rectangle(a, b, radius)
  local l, r, btm, t = a.x, b.x, a.y, b.y
  local d = math.min(radius, (r - l) / 3, (t - btm) / 3)
  local function corner(x, y, from, to)
    return { type="arc", from, to, arc=ipe.Arc(ipe.Matrix(d, 0, 0, d, x, y), from, to) }
  end
  local p, q = V(l+d, btm), V(r-d, btm)
  local s, u = V(r, btm+d), V(r, t-d)
  local v, w = V(r-d, t), V(l+d, t)
  local x, y = V(l, t-d), V(l, btm+d)
  return { { type="curve", closed=true,
    { type="segment", p, q }, corner(r-d, btm+d, q, s),
    { type="segment", s, u }, corner(r-d, t-d, u, v),
    { type="segment", v, w }, corner(l+d, t-d, w, x),
    { type="segment", x, y }, corner(l+d, btm+d, y, p),
  } }
end

local label_samples = 3

local function render_label_pixels(ui, doc, zoom)
  local ok, bitmap = _G.pcall(ui.renderPage, ui, doc, 1, 1, "png", nil, zoom, true, true)
  if ok then return bitmap end

  -- Older Ipe releases render to a file. Read it through the same RGBA representation.
  local filename = _G.os.tmpname()
  ok, bitmap = _G.pcall(function()
    if ui:renderPage(doc, 1, 1, "png", filename, zoom, true, true) == false then return end
    local image = ipe.readImage(filename, "png")
    if not image then return end
    image:savePixels(filename)
    local file = assert(_G.io.open(filename, "rb"))
    local format, dimensions, channel_max, pixels = file:read("*l", "*l", "*l", "*a")
    file:close()
    if format ~= "PyRGBA" or channel_max ~= "255" then return end
    local w, h = dimensions:match("^(%d+)%s+(%d+)$")
    if not w then return end
    return { width=tonumber(w), height=tonumber(h), pixels=pixels }
  end)
  _G.os.remove(filename)
  if ok then return bitmap end
end

local function label_image(bitmap, baseline, ink_hex, opacity)
  if not bitmap or #bitmap.pixels ~= 4*bitmap.width*bitmap.height then return end
  local left, right, top, bottom = bitmap.width, -1, bitmap.height, -1
  local pixels, stride = bitmap.pixels, 4*bitmap.width
  for y = 0, bitmap.height - 1 do
    for x = 0, bitmap.width - 1 do
      if pixels:byte(y*stride + x*4 + 4) > 0 then
        left, right = math.min(left, x), math.max(right, x)
        top, bottom = math.min(top, y), math.max(bottom, y)
      end
    end
  end
  if right < left then return end

  -- Average coverage before passing screen-sized pixels to Ipe's bitmap painter.
  -- Use the text baseline as the vertical grid origin for every part of the label.
  local x0, x1 = math.floor(left/label_samples), math.ceil((right + 1)/label_samples)
  local y0 = math.floor((top - baseline)/label_samples)
  local y1 = math.ceil((bottom + 1 - baseline)/label_samples)
  local data = {}
  for y = y0, y1 - 1 do
    local source_y = baseline + y*label_samples
    for x = x0, x1 - 1 do
      local source_x = x*label_samples
      local coverage = 0
      for sy = math.max(top, source_y), math.min(bottom, source_y + label_samples - 1) do
        for sx = math.max(left, source_x), math.min(right, source_x + label_samples - 1) do
          coverage = coverage + pixels:byte(sy*stride + sx*4 + 4)
        end
      end
      local alpha = math.floor(coverage*opacity/(label_samples*label_samples) + 0.5)
      data[#data + 1] = string.format("%02x", alpha) .. ink_hex
    end
  end
  local width, height = x1 - x0, y1 - y0
  local xml = string.format([[<ipeselection>
<bitmap id="1" width="%d" height="%d" length="%d" ColorSpace="DeviceRGBAlpha">
%s
</bitmap><image rect="0 0 %d %d" bitmap="1"/></ipeselection>]],
                           width, height, #data*4, table.concat(data), width, height)
  local objects = ipe.Object(xml)
  return objects and objects[1], width, -y1, -y0
end

local function render_raster_label(ui, text, zoom, ink_hex, opacity)
  -- An untypeset label uses Ipe's screen font, with no LaTeX or document resources.
  local doc = ipe.Document()
  local sheet = assert(ipe.Sheet(nil, '<ipestyle><layout paper="320 20" origin="0 0" frame="320 20"/></ipestyle>'))
  doc:sheets():insert(1, sheet)
  local page = doc[1]
  local baseline = math.floor(14*zoom + 0.5)
  local objects, width, base, top = {}, 0, math.huge, -math.huge
  local first = 1
  while first <= #text do
    -- Ipe's screen font displays up to 30 bytes per label. Keep UTF-8 characters intact.
    local last = math.min(first + 29, #text)
    while last > first and last < #text and text:byte(last + 1) >= 128 and text:byte(last + 1) < 192 do
      last = last - 1
    end
    local part = ipe.Text({ stroke="black" }, text:sub(first, last), V(3, 6))
    if #page == 0 then page:insert(nil, part, nil, page:active(1)) else page:replace(1, part) end
    local bitmap = render_label_pixels(ui, doc, zoom)
    local image, advance, lower, upper = label_image(bitmap, baseline, ink_hex, opacity)
    if image then
      image:setMatrix(ipe.Translation(V(width, lower)))
      objects[#objects + 1] = image
      width = width + advance + 1
      base, top = math.min(base, lower), math.max(top, upper)
    end
    first = last + 1
  end
  if #objects > 0 then return { art=ipe.Group(objects), width=width - 1, bottom=base, top=top } end
end

local function render_badge_label(ui, text)
  return render_raster_label(ui, text, 4, "293d5e", 1)
end

local function bounds(object)
  local box = ipe.Rect()
  object:addToBBox(box, identity, false)
  return box
end

local function restrict_matrix(matrix, mode)
  if mode == "translations" or mode == "rigid" then
    local origin = matrix * V(0, 0)
    local translation = ipe.Translation(origin)
    if mode == "rigid" then
      return translation * ipe.Rotation((matrix * V(1, 0) - origin):angle())
    end
    return translation
  end
  return matrix
end

local function symbol_modes(style)
  if not style.symbol_modes then
    -- The symbol lookup returns its object. The stylesheet tag carries its transform mode.
    local modes = {}
    for i = style.sheets:count(), 1, -1 do
      for tag in style.sheets:sheet(i):xml(false):gmatch("<symbol%s+([^>]+)>") do
        local name = tag:match('^name="([^"]+)"')
        if name then modes[name] = tag:match(' transformations="([^"]+)"') or "affine" end
      end
    end
    style.symbol_modes = modes
  end
  return style.symbol_modes
end

local function mapped(style, kind, value)
  local mapping = style.map[kind]
  return (mapping and mapping[value]) or value
end

local function measure(style, kind, value)
  local resolved = mapped(style, kind, value)
  return tonumber(resolved) or tonumber(style.sheets:find(kind, resolved)) or 0
end

local function pen_width(style, value, symbol_pen)
  if value == "sym-pen" then return symbol_pen end
  return measure(style, "pen", value)
end

local function reference_body(object, parent, style)
  local name = object:symbol()
  local displayed = mapped(style, "symbol", name)
  if style.active_symbols[displayed] then return end
  local body = style.sheets:find("symbol", displayed)
  if not body then return end
  local flags = name:match("%(([^()]*)%)$") or ""
  local transform = parent * object:matrix() * ipe.Translation(object:position())
  transform = restrict_matrix(transform, object:get("transformations"))
  transform = restrict_matrix(transform, symbol_modes(style)[name])
  local size = flags:find("x", 1, true) and measure(style, "symbolsize", object:get("symbolsize")) or 1
  return body, transform * ipe.Matrix(size, 0, 0, size, 0, 0), flags, displayed
end

local function adapted_extent(low, high, pivot, offset)
  if high < pivot then return low - offset, high - offset end
  if low >= pivot then return low + offset, high + offset end
  return math.min(low - offset, pivot + offset), math.max(high + offset, pivot - offset)
end

-- Measure the symbol's artwork separately from the snap points used for selection.
local function painted_bounds(object, parent, style, symbol_pen)
  local result, decorated = ipe.Rect(), false
  local kind = object:type()
  if kind == "reference" then
    local symbol, transform, flags, displayed = reference_body(object, parent, style)
    if symbol then
      local pen = flags:find("p", 1, true) and pen_width(style, object:get("pen"), symbol_pen) or symbol_pen
      style.active_symbols[displayed] = true
      result, decorated = painted_bounds(symbol, transform, style, pen)
      style.active_symbols[displayed] = nil
    end
  elseif kind == "group" then
    local transform = restrict_matrix(parent * object:matrix(), object:get("transformations"))
    for _, child in ipairs(object:elements()) do
      local extent, child_decorated = painted_bounds(child, transform, style, symbol_pen)
      result:add(extent)
      decorated = decorated or child_decorated
    end
    local clip = object:clip()
    if clip then
      local clip_box = ipe.Rect()
      ipe.Path({}, clip):addToBBox(clip_box, transform, false)
      result:clipTo(clip_box)
    end
    local decoration = object:get("decoration")
    if decoration and decoration ~= "normal" and not style.active_symbols[decoration] then
      local symbol = style.sheets:find("symbol", decoration)
      if symbol then
        local base = ipe.Rect()
        object:addToBBox(base, parent, false)
        if not base:isEmpty() then
          style.active_symbols[decoration] = true
          local frame = painted_bounds(symbol, identity, style, symbol_pen)
          style.active_symbols[decoration] = nil
          if not frame:isEmpty() then
            -- Ipe's decoration painter keeps the parent matrix's translation.
            local center = 0.5 * (base:bottomLeft() + base:topRight()) + parent*V(0, 0)
            local l, r = adapted_extent(frame:left(), frame:right(), 200, (base:width() - 200)/2)
            local b, t = adapted_extent(frame:bottom(), frame:top(), 150, (base:height() - 100)/2)
            result:add(box(center + V(l - 200, b - 150), center + V(r - 200, t - 150)))
            decorated = true
          end
        end
      end
    end
  else
    object:addToBBox(result, parent, false)
    if kind == "path" and not result:isEmpty() then
      local pen = pen_width(style, object:get("pen"), symbol_pen)
      local join = object:get("linejoin")
      if join == "normal" then join = style.sheets:find("linejoin") end
      local cap = object:get("linecap")
      if cap == "normal" then cap = style.sheets:find("linecap") end
      -- Cairo's miter limit is ten half-widths. Square caps can extend in both axes.
      local padding = object:get("pathmode") ~= "filled"
                      and pen * (join == "miter" and 5 or cap == "square" and 0.71 or 0.5) or 0
      for _, arrow in ipairs({ "farrow", "rarrow" }) do
        if object:get(arrow) then
          local name = object:get(arrow .. "shape")
          local symbol = style.sheets:find("symbol", name)
          if symbol and not style.active_symbols[name] then
            local size = measure(style, "arrowsize", object:get(arrow .. "size"))
            style.active_symbols[name] = true
            local head = painted_bounds(symbol, ipe.Matrix(size, 0, 0, size, 0, 0), style, pen)
            style.active_symbols[name] = nil
            if not head:isEmpty() then
              local x = math.max(math.abs(head:left()), math.abs(head:right()))
              local y = math.max(math.abs(head:bottom()), math.abs(head:top()))
              padding = math.max(padding, size + pen/2, V(x, y):len())
            end
          end
        end
      end
      local pad = V(padding, padding)
      result = box(result:bottomLeft() - pad, result:topRight() + pad)
    end
  end
  return result, decorated
end

local function circle_extent(extent, fallback)
  if extent:isEmpty() then return { center=fallback, radius=0 } end
  local a, b = extent:bottomLeft(), extent:topRight()
  return { center=0.5*(a + b), radius=0.5*(b - a):len() }
end

local function selectable(page, view, index)
  return page:visible(view, index) and not page:isLocked(page:layerOf(index))
end

local function click_targets(model, pos, radius)
  local targets = {}
  local page, view = model:page(), model.vno
  local variant = model.attributes.variant
  for index = #page, 1, -1 do
    if selectable(page, view, index) then
      local object_variant = variant and page[index]:get("variant")
      if (not object_variant or object_variant == "undefined" or object_variant == variant)
         and page:distance(index, pos, radius) < radius then
        targets[#targets + 1] = index
      end
    end
  end
  return targets
end

local function canvas_sheets(model)
  return (model.background_grid and model.background_grid.sheets) or model.doc:sheets()
end

local function configure_picker_canvas(model)
  local flags = {}
  for _, mode in ipairs(model.snapmodes) do flags[mode] = false end
  model.ui:setSnap(flags)
  model.ui:setFifiVisible(false)
  -- Pretty display suppresses Ipe's text bounding boxes and anchor markers.
  model.ui:setPretty(true)
end

local function symbol_color(value, attributes)
  if value == "sym-stroke" then return attributes.stroke end
  if value == "sym-fill" then return attributes.fill end
  return value
end

local function scale_length(value, scale)
  if value > 0 then return math.max(0.001, value * scale) end
  return value
end

local function scale_dashes(copy, style, scale)
  local dash = mapped(style, "dashstyle", copy:get("dashstyle"))
  if dash:sub(1, 1) ~= "[" then dash = style.sheets:find("dashstyle", dash) end
  local lengths, offset = dash:match("^%[([^]]*)%]%s*(.*)$")
  if not lengths or not lengths:find("%d") then return end
  local parts = {}
  for length in lengths:gmatch("%S+") do
    parts[#parts + 1] = string.format("%.6f", tonumber(length) * scale)
  end
  copy:set("dashstyle", string.format("[%s] %.6f", table.concat(parts, " "), (tonumber(offset) or 0) * scale))
end

-- Resolve restrictions in document space before applying any card scaling.
-- Pens, arrows, and dashes use absolute lengths in Ipe's painter.
local function card_artwork(object, parent, relative, style, metrics, attributes)
  local kind = object:type()
  if kind == "reference" then
    local body, transform, flags, displayed = reference_body(object, parent, style)
    if not body then return ipe.Group({}) end
    local colors = {
      stroke=flags:find("s", 1, true) and symbol_color(object:get("stroke"), attributes) or attributes.stroke,
      fill=flags:find("f", 1, true) and symbol_color(object:get("fill"), attributes) or attributes.fill,
      pen=flags:find("p", 1, true) and pen_width(style, object:get("pen"), attributes.pen) or attributes.pen,
    }
    style.active_symbols[displayed] = true
    local copy = card_artwork(body, transform, relative, style, metrics, colors)
    style.active_symbols[displayed] = nil
    return copy
  end

  local anchor = kind == "text" and object:position() or V(0, 0)
  local transform = restrict_matrix(parent * object:matrix() * ipe.Translation(anchor),
                                    object:get("transformations"))
  if kind == "group" then
    local clip, children = object:clip(), {}
    local singular = transform:isSingular(0)
    if singular and clip then return ipe.Group({}) end
    local child_basis = singular and relative or transform:inverse()
    for _, child in ipairs(object:elements()) do
      children[#children + 1] = card_artwork(child, transform, child_basis, style, metrics, attributes)
    end
    local group = ipe.Group(children)
    if not singular then group:setMatrix(relative * transform) end
    if clip then group:setClip(clip) end
    local decoration = object:get("decoration")
    if decoration and decoration ~= "normal" then group:set("decoration", decoration) end
    return group
  end

  local copy = object:clone()
  copy:set("transformations", "affine")
  copy:setMatrix(relative * transform * ipe.Translation(-anchor))
  if kind == "path" or kind == "text" then
    local stroke = copy:get("stroke")
    if stroke == "sym-stroke" or stroke == "sym-fill" then
      copy:set("stroke", symbol_color(stroke, attributes))
    end
  end
  if kind == "path" then
    local fill = copy:get("fill")
    if fill == "sym-stroke" or fill == "sym-fill" then copy:set("fill", symbol_color(fill, attributes)) end
    local scale = metrics.scale
    local pen = pen_width(style, copy:get("pen"), attributes.pen)
    if pen > 0 then copy:set("pen", math.max(metrics.min_pen, scale_length(pen, scale))) end
    scale_dashes(copy, style, scale)
    for _, arrow in ipairs({ "farrow", "rarrow" }) do
      if copy:get(arrow) then
        local prop = arrow .. "size"
        copy:set(prop, scale_length(measure(style, "arrowsize", copy:get(prop)), scale))
      end
    end
  end
  return copy
end

local function rasterize_artwork(ui, doc, view_map, object, region, zoom)
  local shape = rectangle(region:bottomLeft(), region:topRight())
  local clipped = ipe.Group({ object })
  clipped:setClip(shape)
  local page = ipe.Page()
  page:setViewMap(1, view_map)
  page:insert(nil, clipped, nil, page:active(1))
  -- The hidden BBOX layer keeps the raster centered on the requested region.
  page:addLayer("BBOX")
  page:setVisible(1, "BBOX", false)
  page:insert(nil, ipe.Path({ pathmode="filled", pen=0 }, shape), nil, "BBOX")

  local pno = #doc + 1
  local filename = _G.os.tmpname()
  -- Render with the original document's LaTeX resources. The renderer omits text guides.
  doc:append(page)
  local ok, bitmap = _G.pcall(function()
    if ui:renderPage(doc, pno, 1, "png", filename, zoom, true, false) ~= false then
      return ipe.readImage(filename, "png")
    end
  end)
  doc:remove(pno)
  _G.os.remove(filename)
  if not ok or not bitmap then return end

  local info = bitmap:info()
  local image_half = 0.5*V(info.width, info.height)
  return ipe.Image(box(-image_half, image_half), bitmap)
end

local function scaled_artwork(ui, object, candidate, style, center, available, pixel)
  local bounds = candidate.bounds
  local fit = math.min(available.x / bounds:width(), available.y / bounds:height())
  if not candidate.screen_scale then
    local preferred = candidate.excerpt and candidate.excerpt.scale or 1/pixel
    if not candidate.excerpt then
      local longest = math.max(bounds:width(), bounds:height())
      if longest > 0 then preferred = math.max(preferred, minimum_preview_size/longest) end
    end
    candidate.screen_scale = math.min(preferred, fit)
  end
  -- Keep the opening size in screen space. A window resize can reduce the available space.
  local screen_scale = math.min(candidate.screen_scale, fit)
  if candidate.decorated and ui and style.doc and screen_scale > 0 then
    if candidate.decoration_scale ~= screen_scale then
      -- Ipe lays out decorations in document coordinates. Apply card scaling through the render zoom.
      local margin = (1/screen_scale)*V(1, 1)
      local region = box(bounds:bottomLeft() - margin, bounds:topRight() + margin)
      candidate.decorated_image = rasterize_artwork(ui, style.doc, style.view_map, object,
                                                    region, screen_scale*decoration_samples)
      candidate.decoration_scale = screen_scale
    end
    if candidate.decorated_image then
      local copy = candidate.decorated_image:clone()
      local unit = pixel/decoration_samples
      copy:setMatrix(ipe.Matrix(unit, 0, 0, unit, center.x, center.y))
      return copy
    end
  end
  local scale = pixel * screen_scale
  if candidate.art_scale ~= scale or candidate.art_pixel ~= pixel then
    local metrics = { scale=scale, min_pen=minimum_preview_stroke * pixel }
    candidate.art = card_artwork(object, identity, identity, style, metrics,
                                 { stroke="black", fill="white", pen=1 })
    candidate.art_scale, candidate.art_pixel = scale, pixel
  end
  local midpoint = 0.5 * (bounds:bottomLeft() + bounds:topRight())
  local copy = ipe.Group({ candidate.art })
  copy:setMatrix(ipe.Translation(center - scale * midpoint) * ipe.Matrix(scale, 0, 0, scale, 0, 0))
  return copy
end

local latex_font_sizes = {
  ["\\tiny"]=5, ["\\scriptsize"]=7, ["\\footnotesize"]=8, ["\\small"]=9, ["\\normalsize"]=10,
  ["\\large"]=12, ["\\Large"]=14.4, ["\\LARGE"]=17.28, ["\\huge"]=20.74, ["\\Huge"]=24.88,
}

local function crop_excerpt(excerpt, center, available, pixel)
  local extent, scale = excerpt.bounds, excerpt.scale*pixel
  local half = (pixel/2) * V(math.min(available.x, excerpt.size.x), math.min(available.y, excerpt.size.y))
  local top_left = center + V(-half.x, half.y)
  local copy = excerpt.art:clone()
  copy:setMatrix(ipe.Translation(top_left - scale*extent:topLeft()) * ipe.Matrix(scale, 0, 0, scale, 0, 0))
  local cropped = ipe.Group({ copy })
  cropped:setClip(rectangle(center - half, center + half))
  return cropped
end

local function untypeset_preview(ui, object, style)
  local line = object:text():match("^[^\r\n]*")
  local zero = V(0, 0)
  if not line:match("%S") then return ipe.Group({}), box(zero, zero), preview_text_size end
  if #line > 30 then
    local last = 27
    while line:byte(last + 1) >= 128 and line:byte(last + 1) < 192 do last = last - 1 end
    line = line:sub(1, last) .. "..."
  end
  local color = mapped(style, "color", object:get("stroke"))
  if _G.type(color) == "string" then color = style.sheets:find("color", color) end
  local ink_hex = color and string.format("%02x%02x%02x", math.floor(255*color.r + 0.5),
                           math.floor(255*color.g + 0.5), math.floor(255*color.b + 0.5)) or "000000"
  local opacity = mapped(style, "opacity", object:get("opacity"))
  opacity = tonumber(opacity) or style.sheets:find("opacity", opacity) or 1
  -- Ipe's 9-point screen font ignores object scaling. Render it at the desired size.
  local label = ui and render_raster_label(ui, line, preview_text_size*label_samples/9, ink_hex, opacity)
  if label then return label.art, bounds(label.art), preview_text_size end

  local copy = ipe.Text({ stroke=object:get("stroke"), opacity=object:get("opacity") }, line, zero)
  local width = 5*(_G.utf8.len(line) or #line)
  return copy, box(V(0, -2), V(width, 10)), 9
end

local function text_excerpt(ui, object, candidate, style, center, available, pixel)
  if object:type() ~= "text" then return end
  if not candidate.excerpt then
    local copy = object:clone()
    copy:setMatrix(identity)
    copy:set("transformations", "affine")
    local extent = bounds(copy)
    local name = mapped(style, "textsize", object:get("textsize"))
    local size = tonumber(name) or style.sheets:find("textsize", name)
    local stretch = _G.type(name) == "string" and measure(style, "textstretch", name) or 1
    local font = (tonumber(size) or latex_font_sizes[size] or 10) * (stretch > 0 and stretch or 1)
    -- Ipe writes the height attribute only when text has been typeset.
    local untypeset = not object:xml():match('^<text[^>]*%sheight="')
    if untypeset then
      copy, extent, font = untypeset_preview(ui, object, style)
    end
    local scale = preview_text_size / math.max(font, 1)
    candidate.excerpt = { art=copy, bounds=extent, scale=scale, untypeset=untypeset,
                          size=scale * V(extent:width(), extent:height()) }
  end
  local excerpt = candidate.excerpt
  candidate.excerpt_cropped = excerpt.size.x > available.x or excerpt.size.y > available.y
  if excerpt.untypeset and excerpt.size.x == 0 then return excerpt.art:clone() end
  if candidate.excerpt_cropped or excerpt.untypeset then
    return crop_excerpt(excerpt, center, available, pixel)
  end
end

local function preview_copy(ui, object, candidate, style, center, available, pixel)
  -- Older attribute presets call the shared renderer without a UI argument.
  if pixel == nil then
    object, candidate, style, center, available, pixel = ui, object, candidate, style, center, available
    ui = nil
  end
  return text_excerpt(ui, object, candidate, style, center, available, pixel)
    or scaled_artwork(ui, object, candidate, style, center, available, pixel)
end

local function render_artwork_image(model, copy, available, pixel)
  local half = (pixel/2)*available
  return rasterize_artwork(model.ui, model.doc, model:page():viewMap(model.vno),
                           copy, box(-half, half), 1/pixel)
end

function Tool:cardAtPointer(pos)
  for i, card in ipairs(self.cards) do
    if (pos - card.center):sqLen() <= card.radius^2 then return i end
  end
end

function Tool:cardsOverlap(area)
  for _, card in ipairs(self.cards) do
    local x = card.center.x - clamp(card.center.x, area:left(), area:right())
    local y = card.center.y - clamp(card.center.y, area:bottom(), area:top())
    if x*x + y*y <= card.radius^2 then return true end
  end
  return false
end

function Tool:badgeLabel(text)
  local label = self.badge_labels[text]
  if label == nil then
    label = render_badge_label(self.ui, text) or false
    self.badge_labels[text] = label
  end
  return label
end

local function badge_size(label)
  return V(label.width + 16, label.top - label.bottom + 10)
end

function Tool:makeBadge(label, center, half, scale)
  local pixel = self.pixel
  local shape = rounded_rectangle(center - half, center + half, 5*pixel)
  local body = ipe.Path({ pathmode="strokedfilled", fill=white, stroke=accent, pen=0.8*pixel }, shape)
  local text = label.art:clone()
  local midpoint = 0.5 * V(label.width, label.top + label.bottom)
  local origin = center - scale*midpoint
  if scale == pixel then
    local corner = self.viewport:bottomLeft()
    local offset = (1/pixel) * (origin - corner)
    origin = corner + pixel * V(math.floor(offset.x + 0.5), math.floor(offset.y + 0.5))
  end
  text:setMatrix(ipe.Translation(origin) * ipe.Matrix(scale, 0, 0, scale, 0, 0))
  return ipe.Group({ body, text })
end

function Tool:contextPreview(hovered)
  local card = self.cards[hovered]
  local pixel, source, halo = self.pixel, card.circle.center, card.circle.radius
  local index = self.targets[hovered]
  local objects = {}
  local delta = card.center - source
  local distance = delta:len()
  if distance > card.radius + halo then
    local edge = card.center - (card.radius/distance)*delta
    local rim = source + (halo/distance)*delta
    local leader = { pathmode="stroked", stroke=accent, pen=1.2*pixel,
                     dashstyle=string.format("[%.4f %.4f] 0", 4*pixel, 3*pixel) }
    objects[#objects + 1] = ipe.Path(leader, { { type="curve", closed=false,
                                                { type="segment", edge, rim } } })
  end
  objects[#objects + 1] = self.page[index]
  objects[#objects + 1] = ipe.Path({ stroke=accent, pen=1.3*pixel }, ellipse(source, halo))

  local ahead = hovered - 1
  local label = self:badgeLabel(tostring(ahead) .. " IN FRONT")
  if not label then return ipe.Group(objects) end
  local viewport = self.viewport
  local half = (pixel/2) * badge_size(label)
  local offset = halo + 5*pixel
  local bx = clamp(source.x, viewport:left() + half.x, viewport:right() - half.x)
  local by = clamp(source.y, viewport:bottom() + half.y, viewport:top() - half.y)
  local x, y = offset + half.x, offset + half.y
  for _, center in ipairs({ V(bx, source.y - y), V(bx, source.y + y),
                            V(source.x + x, by), V(source.x - x, by) }) do
    local area = box(center - half, center + half)
    if viewport:contains(area) and not self:cardsOverlap(area) then
      objects[#objects + 1] = self:makeBadge(label, center, half, pixel)
      break
    end
  end
  return ipe.Group(objects)
end

function Tool:layerPreview(hovered)
  local layer = self.page:layerOf(self.targets[hovered])
  local label = self:badgeLabel(layer)
  if not label then return ipe.Group({}) end

  local card, viewport, pixel = self.cards[hovered], self.viewport, self.pixel
  local size = badge_size(label)
  local scale = math.min(pixel, viewport:width()/size.x, viewport:height()/size.y)
  local half = (scale/2) * size
  local x = clamp(card.center.x, viewport:left() + half.x, viewport:right() - half.x)
  local y = clamp(card.center.y, viewport:bottom() + half.y, viewport:top() - half.y)
  local dx, dy = 6*pixel + half.x, 6*pixel + half.y
  local below, above = V(x, card.bounds:bottom() - dy), V(x, card.bounds:top() + dy)
  local left, right = V(card.bounds:left() - dx, y), V(card.bounds:right() + dx, y)
  local on_right = card.center.x > self.start.x
  -- A long label can align with the card's edge to leave the center of the ring visible.
  local aligned = on_right and card.bounds:left() + half.x or card.bounds:right() - half.x
  aligned = clamp(aligned, viewport:left() + half.x, viewport:right() - half.x)
  if card.center.y > self.start.y then below, above = above, below end
  if on_right then left, right = right, left end
  local halo = V(card.circle.radius, card.circle.radius)
  local original = box(card.circle.center - halo, card.circle.center + halo)
  for _, center in ipairs({ below, V(aligned, below.y), left, above, V(aligned, above.y), right }) do
    local area = box(center - half, center + half)
    if viewport:contains(area) and not original:intersects(area) and not self:cardsOverlap(area) then
      return self:makeBadge(label, center, half, scale)
    end
  end
  y = clamp(below.y, viewport:bottom() + half.y, viewport:top() - half.y)
  return self:makeBadge(label, V(x, y), half, scale)
end

function Tool:expandedExcerpt(hovered, layer_badge)
  local candidate, card = self.candidates[hovered], self.cards[hovered]
  if not candidate.excerpt_cropped then return ipe.Group({}) end

  local excerpt, pixel, viewport = candidate.excerpt, self.pixel, self.viewport
  local badge = bounds(layer_badge)
  local padding, gap = 10, 8*pixel
  local room = (1/pixel) * V(viewport:width() - 2*gap, viewport:height() - 2*gap)
  local card_area = self.card_art_size
  for _, limit in ipairs({ V(300, 126), V(174, 76) }) do
    local available = V(math.min(excerpt.size.x, limit.x, room.x - 2*padding),
                        math.min(excerpt.size.y, limit.y, room.y - 2*padding))
    if available.x > 0 and available.y > 0
       and (available.x > card_area.x or available.y > card_area.y) then
      local half = (pixel/2) * (available + V(2*padding, 2*padding))
      local x = clamp(card.center.x, viewport:left() + gap + half.x, viewport:right() - gap - half.x)
      local y = clamp(card.center.y, viewport:bottom() + gap + half.y, viewport:top() - gap - half.y)
      local above = V(x, card.bounds:top() + gap + half.y)
      local below = V(x, card.bounds:bottom() - gap - half.y)
      local right = V(card.bounds:right() + gap + half.x, y)
      local left = V(card.bounds:left() - gap - half.x, y)
      if card.center.y < self.start.y then above, below = below, above end
      if card.center.x < self.start.x then right, left = left, right end
      for _, center in ipairs({ above, right, left, below }) do
        local area = box(center - half, center + half)
        if viewport:contains(area) and not self:cardsOverlap(area)
           and (badge:isEmpty() or not badge:intersects(area)) then
          local body = ipe.Path({ pathmode="strokedfilled", fill=white, stroke=accent, pen=pixel },
                                rounded_rectangle(area:bottomLeft(), area:topRight(), 6*pixel))
          return ipe.Group({ body, crop_excerpt(excerpt, center, available, pixel) })
        end
      end
    end
  end
  return ipe.Group({})
end

local function set_card_highlight(page, index, pixel, hovered, tinted)
  page:setAttribute(index, "fill", tinted and hover_fill or white)
  page:setAttribute(index, "stroke", (hovered or tinted) and accent or card_stroke)
  page:setAttribute(index, "pen", (hovered and 2.5 or 1)*pixel)
end

function Tool:highlightCard(hovered)
  if hovered == self.hovered_card then return end
  local page = self.preview_page
  if self.hovered_card then
    local index = self.cards[self.hovered_card].background
    set_card_highlight(page, index, self.pixel)
  end
  self.hovered_card = hovered
  local message = self.holding_left and hold_message or pick_message
  if hovered then
    local index = self.cards[hovered].background
    set_card_highlight(page, index, self.pixel, true, true)
    page:replace(self.context, self:contextPreview(hovered))
    local layer_badge = self:layerPreview(hovered)
    page:replace(self.layer_preview, layer_badge)
    page:replace(self.excerpt_preview, self:expandedExcerpt(hovered, layer_badge))
    self.ui:explain(string.format("%d in front. %s", hovered - 1, message), 0)
  else
    page:replace(self.context, ipe.Group({}))
    page:replace(self.layer_preview, ipe.Group({}))
    page:replace(self.excerpt_preview, ipe.Group({}))
    self.ui:explain(message, 0)
  end
  self.ui:update()
end

local function add_opacity(sheets, sheet, name, value)
  while sheets:has("opacity", name) do name = name .. "-" end
  sheet:add("opacity", name, value)
  return name
end

local function artwork_style(sheets, page, view, doc)
  local style = { sheets=sheets, map={}, active_symbols={}, view_map=page:viewMap(view), doc=doc }
  for _, entry in ipairs(style.view_map) do
    local mapping = style.map[entry.kind] or {}
    mapping[entry.map] = entry.to
    style.map[entry.kind] = mapping
  end
  return style
end

local function artwork_bounds(object, style)
  local extent, decorated = painted_bounds(object, identity, style, 1)
  return extent:isEmpty() and bounds(object) or extent, decorated
end

function Tool:measureCandidates()
  local style = artwork_style(canvas_sheets(self.model), self.page, self.view, self.model.doc)
  self.candidates, self.art_style = {}, style
  for i, index in ipairs(self.targets) do
    local extent, decorated = artwork_bounds(self.page[index], style)
    local circle = circle_extent(extent, self.start)
    if extent:isEmpty() then extent = box(self.start, self.start) end
    self.candidates[i] = { bounds=extent, circle=circle, decorated=decorated }
  end
end

local function card_shadows(sheets, sheet)
  local levels = { { spread=3, offset=3, opacity=0.04 },
                   { spread=2, offset=2.5, opacity=0.055 },
                   { spread=0.5, offset=2, opacity=0.085 } }
  for i, level in ipairs(levels) do
    level.style = { pathmode="filled", fill={ r=0.14, g=0.20, b=0.30 },
                    opacity=add_opacity(sheets, sheet, "overlap-picker-shadow-" .. i, level.opacity) }
  end
  return levels
end

local function insert_card(page, layer, center, half, pixel, scale, shadows, circular)
  local a, b = center - half, center + half
  local corner_radius = card_corner_radius*pixel
  for _, level in ipairs(shadows) do
    local spread = level.spread * pixel * scale
    local pad, down = V(spread, spread), V(0, -level.offset * pixel * scale)
    local shape = circular and ellipse(center + down, half.x + spread)
      or rounded_rectangle(a + down - pad, b + down + pad, corner_radius + spread)
    page:insert(nil, ipe.Path(level.style, shape), nil, layer)
  end
  local shape = circular and ellipse(center, half.x) or rounded_rectangle(a, b, corner_radius)
  local body = ipe.Path({ pathmode="strokedfilled", fill=white, pen=pixel, stroke=card_stroke }, shape)
  page:insert(nil, body, nil, layer)
  return shape, box(a, b)
end

-- Shared with the attribute presets ipelet.
card_rendering = {
  size=V(card_width, card_height), gap=preset_card_gap, margin=ring_margin,
  artwork_style=artwork_style, artwork_bounds=artwork_bounds, preview_copy=preview_copy,
  render_artwork_image=render_artwork_image,
  shadows=card_shadows, insert=insert_card, highlight=set_card_highlight, render_label=render_badge_label,
}

function Tool:setPreviewSheets(grid_sheets)
  local sheets = (grid_sheets or self.model.doc:sheets()):clone()
  local sheet = ipe.Sheet()
  local opacity = add_opacity(sheets, sheet, "overlap-picker-veil", 0.58)
  self.veil = { pathmode="filled", fill=white, opacity=opacity }
  self.shadow_levels = card_shadows(sheets, sheet)
  sheets:insert(1, sheet)
  self.ui:setPage(self.preview_page, self.model.pno, self.view, sheets)
  self.preview_sheets, self.grid_sheets = sheets, grid_sheets
end

local function circular_card_ring(count)
  local half = card_width/2
  local step = 2*math.pi/count
  -- The neighboring centers are a chord apart. Keep room inside small rings as well.
  local radius = math.max(half + picker_inner_gap, (card_width + picker_card_gap)/(2*math.sin(step/2)))
  local ring = {}
  local extent = V(0, 0)
  for i = 1, count do
    local angle = (i - 1)*step
    local offset = radius * V(math.sin(angle), math.cos(angle))
    ring[i] = offset
    extent = V(math.max(extent.x, math.abs(offset.x) + half),
               math.max(extent.y, math.abs(offset.y) + half))
  end
  return ring, extent
end

function Tool:layoutPicker(center, zoom, canvas_size)
  local pixel = 1 / zoom
  local size = pixel * canvas_size
  if not self.ring then
    self.ring, self.ring_extent = circular_card_ring(#self.targets)
  end
  local extent = self.ring_extent
  local room = V(canvas_size.x/2 - math.min(ring_margin, canvas_size.x/4),
                 canvas_size.y/2 - math.min(ring_margin, canvas_size.y/4))
  local scale = math.min(1, room.x/extent.x, room.y/extent.y)
  local radius = pixel*scale*card_width/2
  local half = V(radius, radius)
  -- Fit rectangular artwork within the circle, leaving a small margin for strokes.
  local art_size = scale*(card_width - 12)/math.sqrt(2)
  local available = V(art_size, art_size)
  self.pixel, self.card_art_size = pixel, available
  self.viewport = box(center - 0.5 * size, center + 0.5 * size)
  local page, layer = self.preview_page, self.preview_layer
  for i = #page, self.first_overlay, -1 do page:remove(i) end
  page:insert(nil, ipe.Path(self.veil, rectangle(center - size, center + size)), nil, layer)
  -- Reserve one slot above the veil and beneath every card for the changing hover artwork.
  page:insert(nil, ipe.Group({}), nil, layer)
  self.context = #page

  self.cards = {}
  self.hovered_card = nil
  for i, index in ipairs(self.targets) do
    local candidate = self.candidates[i]
    local origin = self.start + (pixel*scale)*self.ring[i]
    local shape, card_bounds = insert_card(page, layer, origin, half, pixel, scale, self.shadow_levels, true)
    local extent = candidate.circle
    local circle = { center=extent.center, radius=math.max(22*pixel, extent.radius + 6*pixel) }
    self.cards[i] = { bounds=card_bounds, center=origin, circle=circle, background=#page,
                      radius=radius }
    local object = self.page[index]
    local copy = preview_copy(self.ui, object, candidate, self.art_style, origin, available, pixel)
    local clipped = ipe.Group({ copy })
    clipped:setClip(shape)
    page:insert(nil, clipped, nil, layer)
  end
  page:insert(nil, ipe.Group({}), nil, layer)
  self.layer_preview = #page
  page:insert(nil, ipe.Group({}), nil, layer)
  self.excerpt_preview = #page
end

function Tool:refreshView(pos)
  if self.model.overlap_picker_tool ~= self or not self.preview_page then return end
  local ui = self.ui
  local center, zoom, size = ui:pan(), ui:zoom(), ui:canvasSize()
  if size.x <= 0 or size.y <= 0 or zoom <= 0 then return end
  if pos then
    local delta = zoom * (pos - center)
    self.pointer = V(delta.x, -delta.y) + 0.5*size
  end
  local grid = self.model.background_grid
  local grid_sheets, grid_zoom = grid and grid.sheets, grid and grid.zoom
  local moved = center ~= self.center or zoom ~= self.zoom or size ~= self.canvas_size
  local grid_changed = grid ~= self.grid or grid_zoom ~= self.grid_zoom or grid_sheets ~= self.grid_sheets
  if not moved and not grid_changed then return end
  self.center, self.zoom, self.canvas_size = center, zoom, size
  self.grid, self.grid_zoom = grid, grid_zoom

  if not self.preview_sheets or grid_sheets ~= self.grid_sheets then
    self:setPreviewSheets(grid_sheets)
  elseif grid_changed then
    -- The background grid can reinstall the document page when its zoom changes.
    ui:setPage(self.preview_page, self.model.pno, self.view, self.preview_sheets)
  end
  if moved then
    self:layoutPicker(center, zoom, size)
    if self.active_card then
      self:highlightCard(self.active_card)
    elseif self.pointer then
      -- The canvas keeps its last world position until the next mouse event.
      local delta = self.pointer - 0.5*size
      self.pointer_card = self:cardAtPointer(center + (1/zoom)*V(delta.x, -delta.y))
      self:highlightCard(self.pointer_card)
      if not self.hovered_card then ui:explain(pick_message, 0) end
    end
  end
  ui:update()
end

function Tool:showPicker()
  self:measureCandidates()
  self.badge_labels = {}
  local page = self.page:clone()
  local layer = page:addLayer()
  page:setVisible(self.view, layer, true)
  -- The canvas borrows both objects. Keep them alive until finish restores the page.
  self.preview_page, self.preview_layer, self.first_overlay = page, layer, #page + 1
  self.setShape({})
  configure_picker_canvas(self.model)
  self:refreshView(self.ui:unsnappedPos())
  -- Native gestures and window resizes can change the viewport without a Lua action.
  self.view_timer = ipeui.Timer(self, "refreshView")
  self.view_timer:setInterval(24)
  self.view_timer:start()
end

function Tool:stopHoldTimer()
  if self.hold_timer then
    self.hold_timer:stop()
    self.hold_timer = nil
  end
end

function Tool:previewHold()
  if self.model.overlap_picker_tool ~= self or not self.holding_left or self.dragging then return end
  self:stopHoldTimer()
  if not self.preview_page then self:showPicker() end
end

function Tool:hidePicker()
  if not self.preview_page then return end
  self.view_timer:stop()
  local model = self.model
  self.ui:setPage(model:page(), model.pno, model.vno, canvas_sheets(model))
  self.ui:setSnap(model.snap)
  self.ui:setFifiVisible(true)
  self.ui:setPretty(self.ui:actionState("pretty_display"))
  self.preview_page, self.preview_sheets, self.view_timer = nil, nil, nil
  self.cards, self.hovered_card = nil, nil
end

function Tool:finish()
  self:stopHoldTimer()
  self:hidePicker()
  self.model.overlap_picker_tool = nil
  self.ui:finishTool()
end

function Tool:mouseMove()
  local ui = self.ui
  local pos = ui:unsnappedPos()
  if self.holding_left and not self.preview_page then
    local offset = ui:zoom() * (pos - ui:pan())
    if not self.dragging and (offset - self.press_offset):sqLen() > self.drag_distance^2 then
      self.dragging = true
      self:stopHoldTimer()
      ui:explain("Drag to select objects", 0)
    end
    if self.dragging then
      self.corner = pos
      self.setShape(rectangle(self.start, pos))
      ui:update(false)
    end
  end
  if self.preview_page then
    self:refreshView(pos)
    if not self.cards then return end
    local card = self:cardAtPointer(pos)
    if self.active_card then
      -- A card takes focus on entry. Space can keep cycling with the pointer still on it.
      if card and card ~= self.pointer_card then
        self.active_card = card
        self:highlightCard(card)
      end
    else
      self:highlightCard(card)
    end
    self.pointer_card = card
  end
end

function Tool:selectRectangle()
  local area = ipe.Rect()
  area:add(self.start)
  area:add(self.corner)
  local matches = self.corner.x < self.start.x and area.intersects or area.contains
  self.page:deselectAll()
  for index, object in self.page:objects() do
    if selectable(self.page, self.view, index) and matches(area, bounds(object)) then
      self.page:setSelect(index, 2)
    end
  end
  self.page:ensurePrimarySelection()
end

function Tool:selectCard(card)
  if card then
    self.page:deselectAll()
    self.page:setSelect(self.targets[card], 1)
  end
  self:finish()
end

function Tool:mouseButton(button, _, press)
  if press then
    if button == 2 then self:finish() end
    return
  end
  if button ~= 1 and button ~= 0x81 then return end
  if not self.holding_left then
    local pos = self.ui:unsnappedPos()
    self:refreshView(pos)
    return self:selectCard(self.cards and self:cardAtPointer(pos))
  end
  if not self.preview_page then self:mouseMove() end
  self.holding_left = false
  self:stopHoldTimer()
  if self.dragging then
    self:selectRectangle()
    self:finish()
  elseif self.preview_page then
    self:selectCard(self.active_card)
  else
    self.active_card = nil
    self:showPicker()
  end
end

function Tool:key(text, modifiers)
  if text == "\027" then
    self:finish()
    return true
  end
  if self.preview_page and not self.holding_left
     and (text == "\r" or text == "\n" or text == "\003"
          or text == "Enter" or text == "Return" or text == "KP_Enter") then
    if self.hovered_card then self:selectCard(self.hovered_card) end
    return true
  end
  if (text == " " or text == "space") and not self.dragging
     and (self.holding_left or self.preview_page) then
    local step = modifiers.shift and -1 or 1
    local current = self.active_card or self.hovered_card
    if current then
      self.active_card = (current - 1 + step) % #self.targets + 1
    else
      self.active_card = step == 1 and 1 or #self.targets
    end
    if self.holding_left then self:previewHold() end
    if self.cards then self:highlightCard(self.active_card) end
    return true
  end
  return false
end

local function install(model)
  if model.overlap_picker_installed then return end
  local start, stop, set_page, wheel_zoom = model.startModeTool, model.action_stop,
                                            model.setPage, model.wheel_zoom
  local action, close_event = model.action, model.closeEvent

  function model:action(name)
    local tool = self.overlap_picker_tool
    if not (tool and tool.preview_page) then return action(self, name) end
    action(self, name)
    -- Display and snap actions can run while a tool is active.
    if self.overlap_picker_tool == tool then
      configure_picker_canvas(self)
      tool:refreshView()
    end
  end

  function model:startModeTool(modifiers)
    if self.overlap_picker_enabled and self.mode == "select" and not modifiers.shift then
      local ui = self.ui
      local pos, zoom = ui:unsnappedPos(), ui:zoom()
      local radius = prefs.select_distance / zoom
      local targets = click_targets(self, pos, radius)
      if #targets > 1 then
        local tool = _G.setmetatable({ model=self, ui=ui, page=self:page(),
          view=self.vno, start=pos, targets=targets, holding_left=true,
          press_offset=zoom*(pos - ui:pan()), drag_distance=3*zoom, active_card=1 }, Tool)
        self.overlap_picker_tool = tool
        ui:shapeTool(tool)
        ui:setCursor("cross")
        tool.setColor(1, 0, 1)
        tool.setShape(ellipse(pos, radius))
        tool.hold_timer = ipeui.Timer(tool, "previewHold")
        tool.hold_timer:setInterval(hold_delay)
        tool.hold_timer:setSingleShot(true)
        tool.hold_timer:start()
        return
      end
    end
    return start(self, modifiers)
  end

  function model:action_stop()
    local tool = self.overlap_picker_tool
    if tool then return tool:finish() end
    return stop(self)
  end

  function model:setPage()
    local tool = self.overlap_picker_tool
    if tool then tool:finish() end
    return set_page(self)
  end

  function model:wheel_zoom(...)
    local tool = self.overlap_picker_tool
    if not (tool and tool.preview_page) then return wheel_zoom(self, ...) end
    wheel_zoom(self, ...)
    if self.overlap_picker_tool == tool then tool:refreshView() end
  end

  function model:closeEvent(...)
    local result = table.pack(close_event(self, ...))
    local tool = self.overlap_picker_tool
    if tool and (self.okay_close or result[1]) then
      tool:stopHoldTimer()
      if tool.view_timer then tool.view_timer:stop() end
    end
    return table.unpack(result, 1, result.n)
  end

  model.overlap_picker_enabled = true
  model.overlap_picker_installed = true
end

local model_class = _G.MODEL
if not model_class.overlap_picker_install then
  local init = model_class.init
  function model_class:init(...)
    init(self, ...)
    self:overlap_picker_install()
  end
end
model_class.overlap_picker_install = install

function run(model)
  install(model)
  model.overlap_picker_enabled = not model.overlap_picker_enabled
  if model.overlap_picker_enabled then
    model:action("mode_select")
    model.ui:setActionState("mode_select", true)
    model.ui:explain("Overlap picker on")
  else
    model.ui:explain("Overlap picker off")
  end
end
