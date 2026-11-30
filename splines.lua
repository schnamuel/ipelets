label = "Spline Offset"

local V = ipe.Vector
local samples = 100

local epsilon = 1e-9
local tau = 2 * math.pi

-- Sample a parallel curve in page coordinates. Highlights need a fit finer
-- than the small overlap between the two strokes, even on a tight bend.
local function sample_span(piece, evaluate, steps, distance, tolerance)
    local function point_at(t)
        local point, tangent = evaluate(t)
        if tangent:sqLen() == 0 then return end
        tangent = tangent:normalized()
        return point + distance * tangent:orthogonal(), tangent
    end
    local function append(point, tangent)
        if point and (#piece == 0 or (point-piece[#piece]):len() > epsilon) then
            piece[#piece+1] = point
            piece.start_dir = piece.start_dir or tangent
            piece.end_dir = tangent
        end
    end
    local function refine(t, p, u, q, depth)
        local mid = (t+u)/2
        local m, tangent = point_at(mid)
        if not m or depth == 12 then return end
        local chord = ipe.Segment(p, q)
        local l = point_at((t+mid)/2)
        local r = point_at((mid+u)/2)
        if chord:distance(m) <= tolerance and (not l or chord:distance(l) <= tolerance)
            and (not r or chord:distance(r) <= tolerance) then return end
        refine(t, p, mid, m, depth+1)
        append(m, tangent)
        refine(mid, m, u, q, depth+1)
    end
    local previous
    for j = 0, steps do
        local t = j/steps
        local p, tangent = point_at(t)
        if tolerance and previous and p then refine((j-1)/steps, previous, t, p, 0) end
        append(p, tangent)
        previous = p
    end
end

local function finish_samples(piece, closed, tolerance)
    if closed and #piece > 1 and (piece[1]-piece[#piece]):len() <= epsilon then
        table.remove(piece)
    elseif not closed and tolerance and #piece >= 4 then
        -- Ipe's clamped spline uses its first and last control edges as cap
        -- directions. Put them on the exact tangents at the source endpoints.
        local n = #piece
        piece[2] = piece[1] + ((piece[2]-piece[1]) ^ piece.start_dir) * piece.start_dir
        piece[n-1] = piece[n] + ((piece[n-1]-piece[n]) ^ piece.end_dir) * piece.end_dir
    end
    if #piece >= 3 then return piece end
    if not closed and #piece == 2 then piece.type = "segment"; return piece end
end

local function spline_piece(segment, closed, distance, matrix, tolerance)
    local piece = {type=closed and "closedspline" or "spline"}
    local beziers = ipe.splineToBeziers(segment, closed)
    for _, b in ipairs(beziers) do
        local a, c1, c2, z = matrix*b[1], matrix*b[2], matrix*b[3], matrix*b[4]
        local curve = ipe.Bezier(a, c1, c2, z)
        local function evaluate(t)
            local u = 1-t
            local tangent = u*u*(c1-a) + 2*u*t*(c2-c1) + t*t*(z-c2)
            if tangent:sqLen() == 0 then
                if t == 0 then tangent = c2 ~= a and c2-a or z-a
                elseif t == 1 then tangent = c1 ~= z and z-c1 or z-a
                else tangent = curve:point(math.min(t+0.001, 1)) - curve:point(math.max(t-0.001, 0)) end
            end
            return curve:point(t), tangent
        end
        sample_span(piece, evaluate, math.max(2, math.ceil(samples/#beziers)), distance, tolerance)
    end
    return finish_samples(piece, closed, tolerance)
end

local function line_piece(p, q, distance)
    local direction = q - p
    if direction:len() <= epsilon then return end
    local shift = distance * direction:normalized():orthogonal()
    return {type="segment", p+shift, q+shift}
end

local function arc_piece(arc, matrix, distance, start, finish, tolerance)
    local m = matrix * arc:matrix()
    local axes = m:linear()
    local x, y = axes * V(1,0), axes * V(0,1)
    local det = x:orthogonal() ^ y
    if det == 0 then return nil, "The arc has a singular transformation." end
    local r, ry = x:len(), y:len()
    local first, last = arc:angles()
    local closed = arc:isEllipse()
    if math.abs(r-ry) <= r*1e-12 and math.abs(x ^ y) <= r*ry*1e-12 then
        local radius = r - (det > 0 and distance or -distance)
        if radius <= epsilon then return nil, "The offset collapses a circular arc. Use a smaller distance." end
        local scale = radius / r
        local circle = m * ipe.Matrix(scale, 0, 0, scale)
        if closed then return {type="ellipse", circle} end
        local offset = ipe.Arc(circle, first, last)
        local p, q = arc:endpoints()
        local a, b = offset:endpoints()
        -- Shared Ipe path vertices can be rounded slightly off the ellipse.
        return {type="arc", arc=offset, start + (a-matrix*p), finish + (b-matrix*q)}
    end

    -- A parallel curve of a noncircular ellipse is generally not an ellipse.
    local sweep = closed and tau or (last-first) % tau
    local steps = math.max(4, math.ceil(samples * sweep / tau))
    local piece = {type=closed and "closedspline" or "spline"}
    local function evaluate(t)
        local radial = ipe.Direction(first + sweep*t)
        local point = m * radial
        if t == 0 and start then point = start end
        if t == 1 and finish then point = finish end
        return point, axes * radial:orthogonal()
    end
    sample_span(piece, evaluate, steps, distance, tolerance)
    return finish_samples(piece, closed, tolerance)
end

local function intersections(a, i, b, j)
    local left = a.arc or ipe.Segment(a[i], a[i+1])
    local right = b.arc or ipe.Segment(b[j], b[j+1])
    if a.arc then return left:intersect(right) end
    if b.arc then return right:intersect(left) end
    return {left:intersects(right)}
end

-- Return the intersection nearest the original corner if two arcs cross twice.
local function crossing(a, i, b, j, corner)
    local hits = intersections(a, i, b, j)
    local best
    for _, pt in ipairs(hits) do
        if not best or (pt-corner):sqLen() < (best-corner):sqLen() then best = pt end
    end
    return best
end

local function span_length(edge, p, q)
    if not edge.arc then return (q-p):len() end
    if (p-q):len() <= epsilon then return 0 end
    local m = edge.arc:matrix():inverse()
    local sweep = ((m*q):angle() - (m*p):angle()) % tau
    return sweep * edge.radius
end

-- Trim the shortest loop first. For a closed contour the shorter route through
-- a crossing can pass through the start of the path.
local function find_loop(edges, closed)
    local order, length = {}, {[0]=0}
    for i, edge in ipairs(edges) do
        edge.index = i
        length[i] = length[i-1] + span_length(edge, edge[1], edge[2])
        order[i] = edge
    end
    local n = #edges
    table.sort(order, function(a, b) return a.box:left() < b.box:left() end)
    local best, cut
    local function consider(i, j, pt)
        local a, b = edges[i], edges[j]
        local tolerance = a.roundoff + b.roundoff + epsilon
        if j == i+1 and (pt-a[2]):len() <= tolerance then return end
        if closed and i == 1 and j == n and (pt-a[1]):len() <= tolerance then return end
        local forward = span_length(a, pt, a[2]) + length[j-1]-length[i] + span_length(b, b[1], pt)
        local around = span_length(b, pt, b[2]) + length[n]-length[j] + length[i-1] + span_length(a, a[1], pt)
        local wrap = closed and around < forward
        local size = wrap and around or forward
        if size > epsilon and (not best or size < best) then
            best, cut = size, {i=i, j=j, point=pt, wrap=wrap}
        end
    end
    for k, edge in ipairs(order) do
        for l = k+1, n do
            local other = order[l]
            if other.box:left() > edge.box:right() then break end
            local i, j = math.min(edge.index, other.index), math.max(edge.index, other.index)
            if (j > i+1 or edge.arc or other.arc) and edge.box:intersects(other.box) then
                for _, pt in ipairs(intersections(edge, 1, other, 1)) do consider(i, j, pt) end
            end
        end
    end
    return cut
end

local function contour_edges(subpath)
    local periodic = subpath.type == "closedspline"
    local pieces = periodic and {subpath} or subpath
    local closed = periodic or subpath.closed
    local edges = {}
    local function add(piece, p, q)
        if p == q then return end
        local box = piece.arc and piece.arc:bbox() or ipe.Rect()
        box:add(p)
        box:add(q)
        local edge = {p, q, source=piece, box=box, arc=piece.arc, roundoff=0}
        if edge.arc then
            local start, finish = edge.arc:endpoints()
            edge.roundoff = math.max((start-p):len(), (finish-q):len())
            edge.radius = (edge.arc:matrix():linear() * V(1,0)):len()
        end
        edges[#edges+1] = edge
    end
    for _, piece in ipairs(pieces) do
        for i = 1, #piece-1 do add(piece, piece[i], piece[i+1]) end
    end
    if closed and #edges > 0 then
        add(periodic and subpath or {type="segment"}, edges[#edges][2], edges[1][1])
    end

    return edges, closed
end

local function trim_inside(a, b, corner)
    -- Search from the adjoining ends. For sampled curves, trim the control
    -- polygon and use the same endpoint on both resulting Ipe segments.
    for i = #a-1, 1, -1 do
        for j = 1, #b-1 do
            if a == b and j >= i-1 then break end
            local pt = crossing(a, i, b, j, corner)
            if pt then
                local last = i
                local first = j+1
                if (pt-a[last]):len() <= epsilon then last = last-1 end
                if (pt-b[first]):len() <= epsilon then first = first+1 end
                if last < 1 or first > #b or (a == b and first >= last) then return false end
                for k = #a, last+1, -1 do a[k] = nil end
                a[last+1] = pt
                local remaining = #b-first+1
                table.move(b, first, #b, 2, b)
                for k = #b, remaining+2, -1 do b[k] = nil end
                b[1] = pt
                if a.arc then a.arc = ipe.Arc(a.arc:matrix(), a[1], pt) end
                if b.arc then b.arc = ipe.Arc(b.arc:matrix(), pt, b[#b]) end
                if a.type == "spline" and #a == 2 then a.type = "segment" end
                if b.type == "spline" and #b == 2 then b.type = "segment" end
                return true
            end
        end
    end
    return false
end

local function join(a, b, corner, distance)
    local p, q = a[#a], b[1]
    if distance == 0 or (p-q):len() <= epsilon * math.max(1, math.abs(distance)) then
        b[1] = p
        return
    end
    local u, v = (p-corner):normalized(), (q-corner):normalized()
    local turn = u:orthogonal() ^ v
    if math.abs(turn) <= epsilon and (u ^ v) > 0 then
        b[1] = p
    elseif (distance > 0 and turn or -turn) > epsilon then
        if not trim_inside(a, b, corner) then
            return nil, "The inner offset runs past a segment. Use a smaller distance."
        end
    else
        local m = ipe.Matrix(math.abs(distance), 0, 0, -distance, corner.x, corner.y)
        return {type="arc", arc=ipe.Arc(m, p, q), p, q}
    end
end

local function continues_line(a, b)
    if not a or a.type ~= "segment" or b.type ~= "segment" then return false end
    local u, v = (a[2]-a[1]):normalized(), (b[2]-b[1]):normalized()
    return (u-v):len() <= epsilon and (a[2]-b[1]):len() <= epsilon
end

local function offset_subpath(subpath, matrix, distance, force_closed, tolerance)
    if subpath.type == "closedspline" then return spline_piece(subpath, true, distance, matrix, tolerance) end
    if subpath.type == "ellipse" then return arc_piece(ipe.Arc(subpath[1]), matrix, distance, nil, nil, tolerance) end

    local pieces, starts = {}, {}
    local function append(piece, start)
        if not piece then return end
        if continues_line(pieces[#pieces], piece) then
            pieces[#pieces][2] = piece[2]
        else
            pieces[#pieces+1] = piece
            starts[#pieces] = start
        end
    end
    for _, seg in ipairs(subpath) do
        local start = matrix * seg[1]
        local piece, err
        if seg.type == "segment" then
            piece = line_piece(start, matrix * seg[2], distance)
        elseif seg.type == "arc" then
            piece, err = arc_piece(seg.arc, matrix, distance, start, matrix * seg[2], tolerance)
        else
            piece = spline_piece(seg, false, distance, matrix, tolerance)
        end
        if err then return nil, err end
        append(piece, start)
    end
    if #pieces == 0 then return end
    if subpath.closed then
        local last = subpath[#subpath]
        local p, q = matrix * last[#last], matrix * subpath[1][1]
        append(line_piece(p, q, distance), p)
        if #pieces > 1 and continues_line(pieces[#pieces], pieces[1]) then
            pieces[1][1] = pieces[#pieces][1]
            starts[1] = starts[#pieces]
            table.remove(pieces)
        end
    elseif force_closed and #pieces == 1 and pieces[1].type == "spline" then
        pieces[1].type = "closedspline"
        return pieces[1]
    end

    local curve = {type="curve", closed=subpath.closed or force_closed}
    for i, piece in ipairs(pieces) do
        curve[#curve+1] = piece
        local following = i % #pieces + 1
        if following ~= 1 or subpath.closed then
            local connector, err = join(piece, pieces[following], starts[following], distance)
            if err then return nil, err end
            if connector then curve[#curve+1] = connector end
        end
    end
    -- Ipe supplies the final straight edge of a closed curve implicitly.
    if subpath.closed and #curve > 1 and curve[#curve].type == "segment" then table.remove(curve) end
    return curve
end

-- Work on the same sampled polygons used for corner trimming. Split the
-- fitted spline at each cut so both branches interpolate their shared vertex.
local function trim_loops(result, source, matrix, force_closed)
    if result.type == "ellipse" then return result end
    local edges, closed = contour_edges(result)
    local cut = find_loop(edges, closed)
    if not cut then return result end

    -- A drawing can contain an intentional crossing. Keep the topology of
    -- such a source instead of cutting off one of its lobes.
    local original = offset_subpath(source, matrix, 0, force_closed)
    if original and original.type ~= "ellipse" and find_loop(contour_edges(original)) then
        return result
    end
    while cut do
        local i, j, pt = cut.i, cut.j, cut.point
        local before = cut.wrap and edges[j] or edges[i]
        local after = cut.wrap and edges[i] or edges[j]
        before[2], after[1] = pt, pt
        -- If the cut lands on an existing vertex, the first remaining edge
        -- after it still starts a new fitted spline.
        if after[1] == after[2] then
            local next_edge = edges[after.index % #edges + 1]
            next_edge.new_piece = true
        else
            after.new_piece = true
        end
        for _, e in ipairs({before, after}) do
            if e.arc and e[1] ~= e[2] then e.arc = ipe.Arc(e.arc:matrix(), e[1], e[2]) end
        end
        local kept = {}
        local function keep(first, last)
            for k = first, last do
                if edges[k][1] ~= edges[k][2] then kept[#kept+1] = edges[k] end
            end
        end
        if cut.wrap then
            keep(i, j)
        elseif closed then
            keep(j, #edges)
            keep(1, i)
        else
            keep(1, i)
            keep(j, #edges)
        end
        edges = kept
        cut = find_loop(edges, closed)
    end

    local curve = {type="curve", closed=closed}
    local previous
    for _, e in ipairs(edges) do
        if previous ~= e.source or e.new_piece then
            curve[#curve+1] = {type=e.source.type == "closedspline" and "spline" or e.source.type,
                arc=e.arc, e[1]}
        end
        local piece = curve[#curve]
        piece[#piece+1] = e[2]
        previous = e.source
    end
    for _, piece in ipairs(curve) do
        if piece.type == "spline" and #piece == 2 then piece.type = "segment" end
    end
    if closed and #curve > 1 and curve[#curve].type == "segment" then table.remove(curve) end
    return curve
end

local function absolute_number(text)
    if not text:find("%d") then return end
    -- Ipe's integer parser narrows long decimal integers before returning them.
    local integer = text:match("^%s*([+-]?%d+)%s*$")
    return tonumber(integer and (integer .. ".0") or text)
end

local function absolute_color(text)
    local r, g, b = text:match("^%s*#(%x%x)(%x%x)(%x%x)%s*$")
    if r then
        -- Ipe's replacement for Lua's tonumber only parses decimal values.
        local function channel(hex) return math.tointeger("0x" .. hex)/255 end
        return {r=channel(r), g=channel(g), b=channel(b)}
    end
    local channels = {}
    for token in text:gmatch("%S+") do
        local n = absolute_number(token)
        if not (n and n >= 0 and n <= 1) or #channels == 3 then return end
        channels[#channels+1] = n
    end
    if #channels == 1 then return {r=channels[1], g=channels[1], b=channels[1]} end
    if #channels == 3 then return {r=channels[1], g=channels[2], b=channels[3]} end
end

local function color_text(color)
    return string.format("%.14g %.14g %.14g", color.r, color.g, color.b)
end

local function highlight_options(model, sheets)
    local d = ipeui.Dialog(model.ui:win(), "Highlight Edge")
    local function add_choice(key, label, row, kind, current, format)
        local names = sheets:allNames(kind)
        table.sort(names)
        table.insert(names, 1, "Absolute")
        local selected = 1
        for i = 2, #names do
            if names[i] == current then selected = i end
        end
        local field = key .. "_value"
        -- Older Ipe versions treat numeric arguments to find as symbolic names.
        local preset_text = format(_G.type(current) == "number" and current or sheets:find(kind, current))
        names.action = function(dialog)
            local i = dialog:get(key)
            if i > 1 then
                preset_text = format(sheets:find(kind, names[i]))
                dialog:set(field, preset_text)
            end
        end
        local function edited(dialog)
            if dialog:get(key) > 1 and dialog:get(field) ~= preset_text then dialog:set(key, 1) end
        end
        d:add(key .. "_label", "label", {label=label}, row, 1)
        d:add(key, "combo", names, row, 2)
        d:add(field, "input", {select_all=true, action=edited}, row, 3)
        d:set(key, selected)
        d:set(field, preset_text)
        return function()
            local i = d:get(key)
            -- Some Ipe toolkits report text edits only when Apply is pressed.
            if i > 1 and d:get(field) == preset_text then return names[i] end
        end
    end
    local stroke_name = add_choice("stroke", "Stroke color", 1, "color",
        model.attributes.stroke, color_text)
    local pen_name = add_choice("pen", "Pen width (pt)", 2, "pen",
        model.attributes.pen, tostring)
    d:add("color_format", "label", {label="Color accepts RGB or gray values from 0 to 1, or #RRGGBB."}, 3, 1, 1, 3)
    d:addButton("ok", "&Apply", "accept")
    d:addButton("cancel", "&Cancel", "reject")
    if not d:execute() then return end

    local stroke = stroke_name()
    if not stroke then
        stroke = absolute_color(d:get("stroke_value"))
        if not stroke then
            model:warning("Enter three RGB values or one gray value from 0 to 1, or a color in #RRGGBB format.")
            return
        end
    end
    local pen = pen_name()
    if not pen then
        pen = absolute_number(d:get("pen_value"))
        -- Ipe stores pen widths in a 30-bit field in thousandths of a point.
        if not (pen and pen >= 0 and pen <= 0x3fffffff/1000) then
            model:warning("Enter a pen width between 0 and 1073741.823 points.")
            return
        end
        pen = math.floor(pen*1000 + 0.5)/1000
    end
    local attributes = {}
    for key, value in pairs(model.attributes) do attributes[key] = value end
    attributes.stroke, attributes.pen = stroke, pen
    attributes.strokegradient = "normal"
    attributes.pathmode = "stroked"
    attributes.farrow, attributes.rarrow = false, false
    return attributes
end

local function extend_ends(curve, length)
    if length == 0 or curve.type ~= "curve" or curve.closed then return end
    local function extend(start)
        local seg = start and curve[1] or curve[#curve]
        local i = start and 1 or #seg
        local p = seg[i]
        local direction
        if seg.arc then
            local a, b = seg.arc:angles()
            direction = seg.arc:matrix():linear() * ipe.Direction(start and a or b):orthogonal()
            if start then direction = -direction end
        else
            local step = start and 1 or -1
            for j = i+step, start and #seg or 1, step do
                direction = p - seg[j]
                if direction:sqLen() > 0 then break end
            end
        end
        local tip = p + length * direction:normalized()
        if seg.type == "segment" then seg[i] = tip
        elseif start then table.insert(curve, 1, {type="segment", tip, p})
        else curve[#curve+1] = {type="segment", p, tip} end
    end
    extend(true)
    extend(false)
end

-- Ipe applies the source layer's view transform and then respects the object's
-- transformation mode. Build the offset in those rendered page coordinates.
local function highlight_matrices(page, view, index, obj)
    local layers = page:layerMatrices(view)
    local source = obj:matrix()
    local layer = layers[page:layerOf(index)]
    if layer then source = layer * source end
    local mode = obj:get("transformations")
    if mode ~= "affine" then
        local origin = ipe.Translation(source:translation())
        local axis = source:linear() * V(1,0)
        source = mode == "rigid" and origin * ipe.Rotation(axis:angle()) or origin
    end
    return source, layers[page:active(view)]
end

local function run_offset(model, num)
    local page = model:page()
    local prim = page:primarySelection()
    if not prim or page[prim]:type() ~= "path" then
        model.ui:explain("Select a path to offset")
        return
    end
    local obj = page[prim]
    local distance, tolerance, target_layer
    local extension = 0
    local matrix = obj:matrix()
    local attributes = model.attributes
    if num == 3 then
        local sheets = model.doc:sheets()
        attributes = highlight_options(model, sheets)
        if not attributes then return end
        local mapped = page:viewMap(model.vno)
        local function pen_width(pen)
            for _, entry in ipairs(mapped) do
                if entry.kind == "pen" and entry.map == pen then
                    pen = entry.to
                    break
                end
            end
            return _G.type(pen) == "number" and pen or sheets:find("pen", pen)
        end
        local source_width = obj:get("pathmode") == "filled" and 0 or pen_width(obj:get("pen"))
        local highlight_width = pen_width(attributes.pen)
        local overlap = math.min(0.01, 0.01 * math.min(source_width, highlight_width))
        distance = (source_width + highlight_width)/2 - overlap
        tolerance = overlap > 0 and overlap/4 or 0.001

        local cap = obj:get("linecap")
        if cap == "normal" then cap = sheets:find("linecap") end
        attributes.linecap = cap
        if cap == "round" or cap == "square" then
            -- The cap projects half a pen width beyond the centerline. A wider
            -- highlight uses a flat cap so even a very short path can end flush.
            if highlight_width > source_width then attributes.linecap = "butt" end
            local projection = attributes.linecap == "butt" and 0 or highlight_width/2
            extension = source_width/2 - projection
        end
        matrix, target_layer = highlight_matrices(page, model.vno, prim, obj)
        if target_layer and target_layer:isSingular(0) then
            model:warning("Cannot place a highlight on a layer with a singular view transform.")
            return
        end
    else
        local str = model:getString("Enter distance")
        if not str or str:match("^%s*$") then return end
        distance = tonumber(str)
        if not distance or math.abs(distance) == math.huge then
            model:warning("Enter a finite distance in points")
            return
        end
    end
    local shape = {}
    if distance == 0 and num ~= 2 then
        if num == 3 then attributes.transformations = "affine" end
        local copy = ipe.Path(attributes, obj:shape())
        copy:setMatrix(target_layer and target_layer:inverse() * matrix or matrix)
        model:creation(methods[num].label, copy)
        return
    end
    for _, subpath in ipairs(obj:shape()) do
        local result, err = offset_subpath(subpath, matrix, distance, num == 2, tolerance)
        if err then model:warning("Cannot offset path", err) return end
        if result then
            result = trim_loops(result, subpath, matrix, num == 2)
            if #result > 0 then
                extend_ends(result, extension)
                shape[#shape+1] = result
            end
        end
    end
    if #shape == 0 then model.ui:explain("The path has no nonzero segments") return end
    local path = ipe.Path(attributes, shape)
    if target_layer then path:setMatrix(target_layer:inverse()) end
    model:creation(methods[num].label, path)
end

methods = {
    {label="offset spline", run=run_offset},
    {label="offset splinegon", run=run_offset},
    {label="highlight edge", run=run_offset},
}

shortcuts.ipelet_1_splines = "Alt+Shift+S"

local roundCorners = true

function toggleRoundCorners(model, num)
   roundCorners = not roundCorners
end


-- For each selected path, create the offset path for the given
-- distance.
function offset(model, dist, area)
   p = model:page()
   -- collect segments and build the paths, but do not add them to the
   -- model yet (this would confuse the loop)
   local paths = {}
   for i, obj, sel, layer in p:objects() do
      if sel and obj:type() == "path" then
	 for _, subPath in ipairs(obj:shape()) do
	    -- selected path found -> collect the segments
	    local segments = {}
	    local closed = subPath["closed"]
	    for _, seg in ipairs(subPath) do
	       if (seg["type"] == "segment") then
		  local p1 = obj:matrix() * seg[1]
		  local p2 = obj:matrix() * seg[2]
		  table.insert(segments, {p1, p2})
	       end
	    end
	    -- create the offset curve
	    local curve = offsetCurve(segments, dist, closed)
	    -- create the path
	    local path = nil
	    -- no area -> just add the path
	    if not area then 
	       path = ipe.Path(model.attributes, { curve })
	    end
	    -- area for a closed path -> composition with the original
	    -- curve
	    if area and closed then
	       local origCurve = { type="curve", closed=true }
	       addToCurve(origCurve, segments)
	       path = ipe.Path(model.attributes, { curve, origCurve })
	    end
	    -- area of open path -> concatenate original path with
	    -- offset path
	    if area and not closed then
	       segments[#segments + 1] = {segments[#segments][2], curve[#curve][2]}
	       reverseSegments(segments)
	       addToCurve(curve, segments)
	       curve["closed"] = true
	       path = ipe.Path(model.attributes, { curve })
	    end
	    paths[ #paths + 1 ] = path
	 end
      end
   end
   
   -- actually create paths with the collected curves
   for _, path in ipairs(paths) do
      model:creation("segment created", path)
   end
end

-- Add some segments to a given curve.
function addToCurve(curve, segments)
   for _, seg in ipairs(segments) do
      curve[#curve + 1] = { type="segment", seg[1], seg[2] }
   end
end

-- Reverses the order of a list of segments (and reverses each segment
-- itself).
function reverseSegments(segments)
   local i, j = 1, #segments

   while i < j do
      segments[i], segments[j] = segments[j], segments[i]
      i = i + 1
      j = j - 1
   end

   for _, seg in ipairs(segments) do
      seg[1], seg[2] = seg[2], seg[1]
   end
end

-- Return a curve at distance dist from that path described by the
-- list of points pairs in segments.
function offsetCurve(segs, dist, closed)
   -- add closing segment if curve is closed
   if closed then
      segs[#segs + 1] = {segs[#segs][2], segs[1][1]}
   end
   
   -- shift the segments
   local newSegs = shiftedSegments(segs, dist)

   -- create the curve from the shifted segments
   local curve = { type="curve", closed=closed }
   for i, seg in ipairs(newSegs) do
      -- nicely join consecutive segments
      local next = nextSegment(newSegs, i, closed)
      local arc = joinSegments(seg, next, segs[i][2], dist)
      
      -- add the current segment to the path but skip the first
      -- segment if the curve is closed
      if not (closed and i == 1) then
	 curve[#curve + 1] = { type="segment", seg[1], seg[2] }
      end

      -- create the connecting arc
      if arc then
	 curve[#curve + 1] = arc
      end
   end
   
   -- return the curve
   return curve
end

-- Return a new list of segments obtained by shifting each segment by
-- dist along its normal.
function shiftedSegments(segments, dist)
   local result = {}
   for i, seg in ipairs(segments) do
      local vec = seg[2] - seg[1]
      local norm = vec:orthogonal():normalized()
      result[i] = {seg[1] + dist*norm, seg[2] + dist*norm}
   end
   return result
end

-- Return the next segment after i in a list of segments (modulo is
-- closed is true).
function nextSegment(segments, i, closed)
   local next = segments[i+1]
   if not next and closed then
      next = segments[1]
   end
   return next
end

-- If seg1 and seg2 intersect, they are shortened such that the
-- endpoint of seg1 coincides with the endpoint of seg2.  Otherwise,
-- an arc (with given center and radius) joining the endpoint of seg1
-- with the startpoint of seg2 is returned.  The sign of radius
-- indicates whether the arc goes clockwise or counterclockwise.
function joinSegments(seg1, seg2, center, radius)
   -- return nil if one of the segments is nil
   if not seg1 or not seg2 then return nil end

   -- lengthen both segments if the tarnsition should be sharp
   if not roundCorners then
      local p1 = seg1[2]
      local p2 = seg1[1]
      local pDelta = p1 - p2
      local pNorm = pDelta:normalized()
      local newP1 =  p1 + pNorm * 500
      seg1[2] = newP1

      local q1 = seg2[1]
      local q2 = seg2[2]
      local qDelta = q1 - q2
      local qNorm = qDelta:normalized()
      local newQ1 =  q1 + qNorm * 500
      seg2[1] = newQ1
   end
   
   -- shorten to intersection (and stop if there is one)
   local intersection = shortenToIntersection(seg1, seg2)
   if intersection then return nil end
   
   -- create the arc
   local m1 = nil
   if radius > 0 then
      m1 = ipe.Matrix(radius, 0, 0, -radius)
   else
      m1 = ipe.Matrix(radius, 0, 0, radius)
   end
   local m2 = ipe.Translation(center)
   local myArc = ipe.Arc(m2*m1, seg2[1], seg1[2])
   return { type="arc", arc=myArc, seg1[2], seg2[1]}
end

-- Shorten the segments to their intersection (if exists) such that
-- the endpoint of seg1 coincides with the startpoint of seg2.  The
-- intersection is returned (nil if there is no intersection).
function shortenToIntersection(seg1, seg2)
   local intersection = nil
   -- create ipe segments
   seg1Ipe = ipe.Segment(seg1[1], seg1[2])
   seg2Ipe = ipe.Segment(seg2[1], seg2[2])
   intersection = seg1Ipe:intersects(seg2Ipe)
   if intersection then 
      -- shorten segments to meet at their intersection
      seg1[2] = intersection
      seg2[1] = intersection
   end
   return intersection
end

-- some debug output to figure out how arcs exactly work
function test(model, num)
   p = model:page()
   local write = _G.io.write
   local segments = {}
   for i, obj, sel, layer in p:objects() do
      if sel and obj:type() == "path" then
	 write("path:\n")
	 for _, subPath in ipairs(obj:shape()) do
	    write("subpath: ")
	    write(subPath["type"])
	    write("\n")
	    for _, seg in ipairs(subPath) do
	       write("segment: ")
	       write(seg["type"])
	       write("\n")
	       for key, val in pairs(seg) do
		  write(key)
		  write(" -> ")
		  print(val)
	       end
	       if seg["type"] == "arc" then
		  local arc = seg["arc"]
		  write("arc endpoints: ")
		  print(arc:endpoints())
		  write("arc matrix: ")
		  print(arc:matrix())
		  write("arc angles: ")
		  print(arc:angles())
	       end
	       write("\n")
	    end
	 end
      end
   end
end
