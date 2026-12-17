label = "Attribute presets"
about = "Save the primary selection's drawing attributes to a numbered card and recall them later."

local V = ipe.Vector
local artwork_inset = V(12, 22)
local Presets = {}
Presets.__index = Presets

-- Card rendering also lives in overlap_picker.lua so either ipelet can be installed alone.
local identity = ipe.Matrix()
local white = { r=1, g=1, b=1 }
local accent = { r=0.227, g=0.463, b=0.941 }
local hover_fill = { r=0.925, g=0.945, b=0.984 }
local card_stroke = { r=0.59, g=0.65, b=0.75 }
local card_width, card_height, card_margin, card_gap = 80, 68, 14, 8 -- screen pixels
local card_corner_radius = 5
local minimum_preview_size = 20 -- screen pixels
local minimum_preview_stroke = 2
local preview_text_size = 20 -- screen pixels
local decoration_samples = 2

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
  return text_excerpt(ui, object, candidate, style, center, available, pixel)
    or scaled_artwork(ui, object, candidate, style, center, available, pixel)
end

local function render_artwork_image(model, copy, available, pixel)
  local half = (pixel/2)*available
  return rasterize_artwork(model.ui, model.doc, model:page():viewMap(model.vno),
                           copy, box(-half, half), 1/pixel)
end

local function set_card_highlight(page, index, pixel, hovered, tinted)
  page:setAttribute(index, "fill", tinted and hover_fill or white)
  page:setAttribute(index, "stroke", (hovered or tinted) and accent or card_stroke)
  page:setAttribute(index, "pen", (hovered and 2.5 or 1)*pixel)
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

local function insert_card(page, layer, center, half, pixel, scale, shadows)
  local a, b = center - half, center + half
  local corner_radius = card_corner_radius*pixel
  for _, level in ipairs(shadows) do
    local spread = level.spread * pixel * scale
    local pad, down = V(spread, spread), V(0, -level.offset * pixel * scale)
    local shape = rounded_rectangle(a + down - pad, b + down + pad, corner_radius + spread)
    page:insert(nil, ipe.Path(level.style, shape), nil, layer)
  end
  local shape = rounded_rectangle(a, b, corner_radius)
  local body = ipe.Path({ pathmode="strokedfilled", fill=white, pen=pixel, stroke=card_stroke }, shape)
  page:insert(nil, body, nil, layer)
  return shape, box(a, b)
end

local card_rendering = {
  size=V(card_width, card_height), gap=card_gap, margin=card_margin,
  artwork_style=artwork_style, artwork_bounds=artwork_bounds, preview_copy=preview_copy,
  render_artwork_image=render_artwork_image,
  shadows=card_shadows, insert=insert_card, highlight=set_card_highlight, render_label=render_badge_label,
}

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

  local state = _G.setmetatable({ model=model, doc=model.doc, slots={}, cards={}, rendering=card_rendering,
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
