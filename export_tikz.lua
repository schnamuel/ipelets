label = "Export TikZ Figure"
about = "Export the current Ipe view as a LaTeX command using the document's styles."

local io, os, pcall = _G.io, _G.os, _G.pcall
local open_file = ipe.openFile or io.open
local format = string.format
local concat = table.concat

-- Ipe writes a classic cross-reference table, even when its resources came
-- from a PDF with an xref stream. Use offsets and lengths, never delimiters
-- inside binary streams, to read its objects.
local function read_pdf(pdf)
    local xref = tonumber(pdf:match("startxref%s+(%d+)%s+%%%%EOF%s*$"))
    assert(xref, "Ipe did not write a PDF cross-reference table.")
    local count, first = pdf:match("^xref%s+0%s+(%d+)[^\n]*\n()", xref + 1)
    assert(count, "Unrecognized Ipe PDF cross-reference table.")
    local offsets, objects = {}, {}
    local row = first
    for id = 0, tonumber(count) - 1 do
        local offset, status, next_row = pdf:match("^(%d+) %d+ ([nf])[^\n]*\n()", row)
        assert(next_row, "Incomplete Ipe PDF cross-reference table.")
        if status == "n" then offsets[#offsets + 1] = { id, tonumber(offset) } end
        row = next_row
    end
    table.sort(offsets, function(a, b) return a[2] < b[2] end)
    local page
    for index, entry in ipairs(offsets) do
        local next_offset = offsets[index + 1] and offsets[index + 1][2] or xref
        local raw = pdf:sub(entry[2] + 1, next_offset)
        local body = assert(raw:match("^%d+ 0 obj%s+(.-)%s*endobj%s*$"),
                            "Incomplete object in Ipe PDF.")
        local dictionary, stream_start = body:match("^(.-)>>%s*stream\r?\n()")
        if stream_start then
            local length = assert(tonumber(dictionary:match("/Length%s+(%d+)%f[%D]")),
                                  "Missing stream length in Ipe PDF.")
            objects[entry[1]] = { dictionary = dictionary, data = body:sub(stream_start, stream_start + length - 1) }
        else
            objects[entry[1]] = { dictionary = body }
            if body:match("^<<%s*/Type%s+/Page%f[%W]") then page = body end
        end
    end
    assert(page, "Ipe excluded this page from PDF export. Check the NOPDF layer and page variant.")
    local contents = objects[tonumber(page:match("/Contents%s+(%d+) 0 R"))]
    assert(contents and contents.data, "Missing drawing commands in Ipe PDF.")
    return objects, page, contents.data
end

local function number(n)
    -- PDF, TikZ and xcolor use a decimal point regardless of the system locale.
    return (format("%.6f", n):gsub(",", "."):gsub("0+$", ""):gsub("%.$", ""):gsub("^%-0$", "0"))
end

local function bounds(page)
    local box = page:match("/CropBox%s*%[([^%]]+)%]") or page:match("/MediaBox%s*%[([^%]]+)%]")
    local values = {}
    for value in assert(box, "Missing page dimensions in Ipe PDF."):gmatch("%S+") do
        values[#values + 1] = assert(tonumber(value))
    end
    assert(#values == 4, "Invalid page dimensions in Ipe PDF.")
    -- A zero-height or zero-width crop box can occur for a single straight line.
    if values[3] <= values[1] then values[1], values[3] = values[1] - 1, values[1] + 1 end
    if values[4] <= values[2] then values[2], values[4] = values[2] - 1, values[2] + 1 end
    return values
end

local paint = {
    S = { draw = true }, s = { draw = true, close = true },
    f = { fill = true }, F = { fill = true }, ["f*"] = { fill = true, evenodd = true },
    B = { draw = true, fill = true }, ["B*"] = { draw = true, fill = true, evenodd = true },
    b = { draw = true, fill = true, close = true },
    ["b*"] = { draw = true, fill = true, close = true, evenodd = true },
}
local caps = { [0] = "butt", "round", "rect" }
local joins = { [0] = "miter", "round", "bevel" }

-- Ipe's page content uses numbers, names and numeric dash arrays as operands.
local function operations(content)
    local result, operands, first = {}, {}, 1
    local pos = 1
    while true do
        local start = content:find("%S", pos)
        if not start then break end
        local token, following = content:match("^([%[%]])()", start)
        if not token then token, following = content:match("^([^%s%[%]]+)()", start) end
        pos = following
        if tonumber(token) or token:match("^/") or token == "[" or token == "]" then
            operands[#operands + 1] = token
        else
            result[#result + 1] = { op = token, args = operands, first = first, last = following - 1 }
            operands, first = {}, following
        end
    end
    if #operands > 0 then return nil end
    return result
end

local label_dash = "[987654 123456 "

local function text_marker(object, labels)
    local id = #labels + 1
    labels[id] = object
    -- These three points encode the text origin and basis after Ipe applies
    -- group, symbol and view transforms. A private dash sequence carries the ID.
    local o, x, y = ipe.Vector(0, 0), ipe.Vector(16, 0), ipe.Vector(0, 16)
    local path = ipe.Path({ stroke = object:get("stroke"), opacity = object:get("opacity"),
        dashstyle = label_dash .. id .. "] 0", transformations = object:get("transformations") },
        { { type = "curve", closed = false, { type = "segment", o, x }, { type = "segment", x, y } } })
    path:setMatrix(object:matrix() * ipe.Translation(object:position()))
    return path
end

local function read_file(filename)
    local file = assert(open_file(filename, "rb"))
    local result, err = file:read("*a")
    file:close()
    return assert(result, err)
end

local function write_file(filename, content)
    local file = assert(open_file(filename, "wb"))
    local written, err = file:write(content)
    local closed, close_error = file:close()
    assert(written and closed, err or close_error)
end

local function marked_document(doc, pno, vno, filename)
    assert(doc:save(filename, "xml", {}), "Ipe could not serialize the drawing.")
    local labels = {}
    local xml = read_file(filename):gsub("(<symbol%s[^>]-) xform=\"yes\"", "%1")
    xml = xml:gsub("(<text%s[^>]*>)(.-)</text>", function(header, content)
        local text = assert(ipe.Object(header .. content .. "</text>"), "Could not read an Ipe label.")
        local marker = text_marker(text, labels):xml()
        local attributes = (header:match(' layer="[^"]*"') or "") .. (header:match(' variant="[^"]*"') or "")
        return marker:gsub("^<path", function() return "<path" .. attributes end)
    end)
    write_file(filename, xml)
    local copy = assert(ipe.Document(filename))
    local properties = copy:properties()
    local page = copy[pno]
    local variant = properties.variant ~= "undefined" and properties.variant or nil
    local title = page.title and page:title(variant) or (page.titles and page:titles().title)
    local headings = {}
    if properties.numberpages then
        local pages, views = #copy, page:countViews()
        local attributes, position = { stroke = "black", textsize = "normal",
            horizontalalignment = "right", verticalalignment = "bottom" }, ipe.Vector(0, 0)
        local text = views > 1 and (pno .. " - " .. vno) or tostring(pno)
        local style_xml = xml:match("<pagenumberstyle%s[^>]*>.-</pagenumberstyle>")
        if style_xml then
            local attrs, source = style_xml:match("^<pagenumberstyle%s(.-)>(.-)</pagenumberstyle>$")
            local obj = ipe.Object('<text type="label" ' .. attrs:gsub(' color=', ' stroke=') .. '>' .. source .. '</text>')
            if obj then
                attributes.stroke, attributes.textsize = obj:get("stroke"), obj:get("textsize")
                attributes.horizontalalignment = obj:get("horizontalalignment")
                attributes.verticalalignment = obj:get("verticalalignment")
                position, text = obj:position(), obj:text()
            end
        end
        text = format("\\def\\ipeNumber#1#2{#%d}\\setcounter{ipePage}{%d}\\setcounter{ipeView}{%d}\\setcounter{ipePages}{%d}" ..
            "\\setcounter{ipeViews}{%d}%s", views > 1 and 2 or 1, pno, vno, pages, views, text)
        headings[#headings + 1] = ipe.Text(attributes, text, position)
        properties.numberpages = false
        copy:setProperties(properties)
    end
    if title and title ~= "" then
        local attrs = (xml:match("<titlestyle%s(.-)/>") or 'pos="0 0"'):gsub(' color=', ' stroke=')
        local text = assert(ipe.Object('<text type="label" ' .. attrs .. '>\\PageTitle{' ..
            title:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;") .. '}</text>'))
        headings[#headings + 1] = text
        if page.setTitle then page:setTitle(variant, "", false) else page:setTitles({ title = "" }) end
    end
    if #headings > 0 then
        local layer = "ipe-tikz-headings"
        local used = {}
        for _, name in ipairs(page:layers()) do used[name] = true end
        while used[layer] do layer = layer .. "-" end
        page:addLayer(layer)
        page:setVisible(vno, layer, true)
        for index, object in ipairs(headings) do page:insert(index, text_marker(object, labels), nil, layer) end
    end
    return copy, labels
end

local vertical_anchors = { top = "top", bottom = "bottom", baseline = "base", vcenter = "center" }
local horizontal_anchors = { left = "left", right = "right", hcenter = "center" }
-- Ipe typesets labels with article's 10pt size table.
local article_sizes = {
    ["\\tiny"] = {5, 6}, ["\\scriptsize"] = {7, 8}, ["\\footnotesize"] = {8, 9.5},
    ["\\small"] = {9, 11}, ["\\normalsize"] = {10, 12}, ["\\large"] = {12, 14},
    ["\\Large"] = {14.4, 18}, ["\\LARGE"] = {17.28, 22}, ["\\huge"] = {20.74, 25},
    ["\\Huge"] = {24.88, 30},
}

local function label_tex(object, basis, state, sheets, color_name, box)
    local x, y = tonumber(basis[1][1]), tonumber(basis[1][2])
    local size = object:get("textsize")
    local stretch = 1
    -- Ipe only looks up text stretch for symbolic sizes. The Lua cascade
    -- returns numeric arguments unchanged, so a lookup at 12 would scale by 12.
    if _G.type(size) == "string" and size:match("^[A-Za-z]") then
        stretch = sheets:find("textstretch", size)
        size = sheets:find("textsize", size)
    end
    if _G.type(stretch) ~= "number" or stretch <= 0 then stretch = 1 end
    local a = (tonumber(basis[2][1]) - x) * stretch / 16
    local b = (tonumber(basis[2][2]) - y) * stretch / 16
    local c = (tonumber(basis[3][1]) - x) * stretch / 16
    local d = (tonumber(basis[3][2]) - y) * stretch / 16
    local matrix = concat({number(a), number(b), number(c), number(d)}, "}{")
    local h = horizontal_anchors[object:get("horizontalalignment")] or "left"
    local v = vertical_anchors[object:get("verticalalignment")] or "base"
    local kind = object:get("minipage") and "textstyle" or "labelstyle"
    local style = sheets:find(kind, object:get("textstyle"))
    local before, after = style:match("^(.-)%z(.*)$")
    before, after = before or style, after or ""
    if _G.type(size) == "number" then
        size = "\\fontsize{" .. number(size) .. "}{" .. number(1.2 * size) .. "bp}\\selectfont"
    elseif article_sizes[size] then
        local font = article_sizes[size]
        size = "\\fontsize{" .. number(font[1]) .. "}{" .. number(font[2]) .. "pt}\\selectfont"
    end
    local text = "\\normalfont" .. size .. "%\n" .. before .. object:text()
    if kind == "textstyle" then
        text = "\\begin{minipage}{" .. number(object:get("width") / stretch) .. "bp}" .. text .. "\n" ..
            after .. "\\end{minipage}%"
    else
        text = text .. after .. "%"
    end
    -- Place the TeX box with Ipe's matrix directly. A TikZ node would also
    -- apply the host document's every node and shape-specific styles.
    return { "\\begin{pgfscope}",
        "\\pgftransformcm{" .. matrix .. "}{\\pgfpoint{" .. number(x - box[1]) .. "bp}{" ..
            number(y - box[2]) .. "bp}}",
        "\\pgftext[" .. h .. "," .. v .. "]{%",
        "\\pgfsetfillopacity{" .. state.draw_opacity .. "}\\pgfsetstrokeopacity{" .. state.draw_opacity .. "}%",
        "\\color{" .. color_name(state.stroke) .. "}%",
        text:gsub("#", "##"), "}", "\\end{pgfscope}" }
end

local function copy_state(state)
    local copy = {}
    for key, value in pairs(state) do copy[key] = value end
    return copy
end

-- Translate a balanced scope only when every operation has a TikZ equivalent.
-- Ipe has already transformed the geometry and expanded its arrowheads,
-- symbols, splines and decorations into the exact paths used for PDF export.
local function tikz_scope(ops, first, last, initial, box, color_name, draw_label, special)
    local state = copy_state(initial)
    local lines, path, clip, basis = { "\\begin{scope}" }, {}, nil, {}
    local function point(x, y)
        return "(" .. number(tonumber(x) - box[1]) .. "," .. number(tonumber(y) - box[2]) .. ")"
    end
    local function add(line) lines[#lines + 1] = line end
    local function fill_with_resource(code, evenodd)
        add("\\begin{scope}")
        add(evenodd and "\\pgfseteorule" or "\\pgfsetnonzerorule")
        add("\\clip " .. concat(path, "\n  ") .. ";")
        add(special(nil, nil, state, code))
        add("\\end{scope}")
    end
    local index = first + 1
    while index < last do
        local op, args = ops[index].op, ops[index].args
        if op == "q" then
            local finish = ops[index].finish
            if #path > 0 then
                -- Older Ipe clips to its current path and then paints the gradient.
                local rule = ops[index + 1].op
                if finish ~= index + 5 or (rule ~= "W" and rule ~= "W*") or ops[index + 2].op ~= "n" or
                    ops[index + 3].op ~= "cm" or ops[index + 4].op ~= "sh" then return nil end
                fill_with_resource(concat(ops[index + 3].args, " ") .. " cm " ..
                    concat(ops[index + 4].args, " ") .. " sh", rule == "W*")
                path, basis = {}, {}
            else
                local child = tikz_scope(ops, index, finish, state, box, color_name, draw_label, special)
                if not child then child = { special(index, finish, state) } end
                for _, line in ipairs(child) do add(line) end
            end
            index = finish
        elseif op == "J" then
            state.cap = caps[tonumber(args[1])]
        elseif op == "j" then
            state.join = joins[tonumber(args[1])]
        elseif op == "w" then
            state.pen = args[1]
        elseif op == "M" then
            state.miter = args[1]
        elseif op == "g" or op == "G" or op == "rg" or op == "RG" then
            local rgb = args[2] and concat(args, ",") or concat({ args[1], args[1], args[1] }, ",")
            if op == "g" or op == "rg" then
                state.fill, state.fill_pattern, state.pattern_space = rgb, nil, nil
            else
                state.stroke = rgb
            end
        elseif op == "cs" and (args[1] == "/Pattern" or args[1] == "/PCS") then
            state.pattern_space = args[1]
        elseif op == "scn" and state.pattern_space then
            state.fill_pattern = state.pattern_space .. " cs " .. concat(args, " ") .. " scn"
        elseif op == "gs" then
            local alpha, suffix = (args[1] or ""):match("^/alpha(%d+)(s?)$")
            if alpha then
                state.draw_opacity = number(tonumber(alpha) / 1000)
                if suffix == "" then state.fill_opacity = state.draw_opacity end
            elseif args[1] and args[1]:match("^/SM%d+$") then
                state.soft_mask = args[1]
            else
                return nil
            end
        elseif op == "d" then
            if args[1] ~= "[" or args[#args - 1] ~= "]" then return nil end
            local dash = {}
            state.label = #args == 6 and args[2] == "987654" and args[3] == "123456" and tonumber(args[4])
            state.raw_dash = concat(args, " ")
            for i = 2, #args - 2 do
                dash[#dash + 1] = (i % 2 == 0 and "on " or "off ") .. args[i] .. "bp"
            end
            state.dash = dash[1] and concat(dash, " ") or nil
            state.phase = args[#args]
        elseif op == "m" then
            basis[#basis + 1] = args
            path[#path + 1] = point(args[1], args[2])
        elseif op == "l" then
            basis[#basis + 1] = args
            path[#path + 1] = "-- " .. point(args[1], args[2])
        elseif op == "c" then
            path[#path + 1] = ".. controls " .. point(args[1], args[2]) .. " and " ..
                point(args[3], args[4]) .. " .. " .. point(args[5], args[6])
        elseif op == "h" then
            path[#path + 1] = "-- cycle"
        elseif op == "W" or op == "W*" then
            clip = op
        elseif op == "n" then
            if clip then
                add(clip == "W*" and "\\pgfseteorule" or "\\pgfsetnonzerorule")
                add("\\clip " .. concat(path, "\n  ") .. ";")
            end
            path, basis, clip = {}, {}, nil
        elseif op == "S" and state.label and #basis == 3 then
            for _, line in ipairs(draw_label(state.label, basis, state)) do add(line) end
            path, basis = {}, {}
        elseif paint[op] then
            if clip or (state.soft_mask and (not state.fill_pattern or paint[op].draw)) then return nil end
            local mode, options = paint[op], {}
            options[#options + 1] = mode.evenodd and "even odd rule" or "nonzero rule"
            if mode.draw then
                options[#options + 1] = "draw=" .. color_name(state.stroke)
                options[#options + 1] = "line width=" .. state.pen .. "bp"
                options[#options + 1] = "line cap=" .. state.cap
                options[#options + 1] = "line join=" .. state.join
                options[#options + 1] = "miter limit=" .. state.miter
                options[#options + 1] = "draw opacity=" .. state.draw_opacity
                if state.dash then
                    options[#options + 1] = "dash pattern=" .. state.dash
                    options[#options + 1] = "dash phase=" .. state.phase .. "bp"
                else
                    options[#options + 1] = "solid"
                end
            end
            if mode.close then path[#path + 1] = "-- cycle" end
            local pattern = mode.fill and state.fill_pattern
            if pattern then
                local rectangle = concat({number(box[1]), number(box[2]), number(box[3] - box[1]),
                    number(box[4] - box[2])}, " ")
                fill_with_resource(rectangle .. " re f", mode.evenodd)
            elseif mode.fill then
                options[#options + 1] = "fill=" .. color_name(state.fill)
                options[#options + 1] = "fill opacity=" .. state.fill_opacity
            end
            if #path > 0 and (mode.draw or not pattern) then
                add("\\path[" .. concat(options, ",") .. "] " .. concat(path, "\n  ") .. ";")
            end
            path, basis = {}, {}
        else
            return nil
        end
        index = index + 1
    end
    if #path > 0 or clip then return nil end
    add("\\end{scope}")
    return lines
end

local function partition(content, box, color_name, draw_label, resource_name)
    local initial = {
        pen = "1", cap = "butt", join = "miter", miter = "10",
        stroke = "0,0,0", fill = "0,0,0", draw_opacity = "1", fill_opacity = "1",
    }
    local ops = assert(operations(content), "Incomplete drawing commands in Ipe PDF.")
    local stack = {}
    for i, item in ipairs(ops) do
        if item.op == "q" then
            stack[#stack + 1] = item
        elseif item.op == "Q" then
            local entry = assert(table.remove(stack), "Unbalanced graphics state in Ipe PDF.")
            entry.finish = i
        end
    end
    assert(#stack == 0, "Unbalanced graphics state in Ipe PDF.")
    local lines, resources = {}, {}
    local function special(first, last, state, code)
        local cap = state.cap == "round" and 1 or state.cap == "rect" and 2 or 0
        local join = state.join == "round" and 1 or state.join == "bevel" and 2 or 0
        local prefix = format("%d J %d j %s M %s w %s d %s RG %s rg ", cap, join, state.miter, state.pen,
            state.raw_dash or "[] 0", state.stroke:gsub(",", " "), state.fill:gsub(",", " "))
        if state.fill_pattern then prefix = prefix .. state.fill_pattern .. " " end
        if state.soft_mask then prefix = prefix .. state.soft_mask .. " gs " end
        if state.fill_opacity ~= "1" then prefix = prefix .. format("/alpha%03d gs ", math.floor(tonumber(state.fill_opacity) * 1000 + 0.5)) end
        if state.draw_opacity ~= state.fill_opacity then
            prefix = prefix .. format("/alpha%03ds gs ", math.floor(tonumber(state.draw_opacity) * 1000 + 0.5))
        end
        code = code or content:sub(ops[first].first, ops[last].last)
        assert(not code:find(label_dash, 1, true), "An Ipe label was mixed into an unsupported graphics operation.")
        resources[#resources + 1] = "q 1 0 0 1 " .. number(-box[1]) .. " " .. number(-box[2]) .. " cm " ..
            prefix .. code .. " Q"
        return "\\pgftext[left,bottom]{\\csname " .. resource_name .. #resources .. "\\endcsname}"
    end
    local index = 1
    while ops[index] and (ops[index].op == "J" or ops[index].op == "j") do
        local op, argument = ops[index].op, ops[index].args[1]
        if op == "J" then initial.cap = caps[tonumber(argument)] else initial.join = joins[tonumber(argument)] end
        index = index + 1
    end
    while index <= #ops do
        local finish = ops[index].finish
        assert(finish, "Unexpected unscoped drawing commands in Ipe PDF.")
        local block = tikz_scope(ops, index, finish, initial, box, color_name, draw_label, special)
        if not block then block = { special(index, finish, initial) } end
        for _, line in ipairs(block) do lines[#lines + 1] = line end
        index = finish + 1
    end
    return lines, resources
end

local function hex(data)
    return (data:gsub(".", function(byte) return format("%02X", byte:byte()) end))
end

local escapes = { n = "\n", r = "\r", t = "\t", b = "\b", f = "\f" }

-- Normalize PDF dictionaries into printable lines that LaTeX can copy
-- verbatim. Convert literal strings to hex strings so line endings and TeX's
-- treatment of tabs and trailing spaces cannot change their bytes.
local function pdf_tokens(source)
    local tokens, pos = {}, 1
    while pos <= #source do
        local char = source:sub(pos, pos)
        local token, following
        if char:match("%s") then
            following = pos + 1
        elseif char == "%" then
            following = source:find("[\r\n]", pos + 1) or #source + 1
        elseif char == "(" then
            local value, depth = {}, 1
            following = pos + 1
            while depth > 0 and following <= #source do
                local byte = source:sub(following, following)
                following = following + 1
                if byte == "\\" then
                    byte = source:sub(following, following)
                    following = following + 1
                    if byte:match("[0-7]") then
                        local rest = source:match("^[0-7]?[0-7]?", following)
                        value[#value + 1] = string.char(tonumber(byte .. rest, 8) % 256)
                        following = following + #rest
                    elseif byte == "\r" or byte == "\n" then
                        if byte == "\r" and source:sub(following, following) == "\n" then following = following + 1 end
                    else
                        value[#value + 1] = escapes[byte] or byte
                    end
                else
                    if byte == "(" then depth = depth + 1 elseif byte == ")" then depth = depth - 1 end
                    if byte == "\r" then
                        if source:sub(following, following) == "\n" then following = following + 1 end
                        byte = "\n"
                    end
                    if depth > 0 then value[#value + 1] = byte end
                end
            end
            assert(depth == 0, "Unclosed string in Ipe PDF.")
            token = "<" .. hex(concat(value)) .. ">"
        elseif char == "<" and source:sub(pos + 1, pos + 1) ~= "<" then
            local close = assert(source:find(">", pos + 1, true), "Unclosed hex string in Ipe PDF.")
            token, following = source:sub(pos, close):gsub("%s", ""), close + 1
        else
            token, following = source:match("^(<<)()", pos)
            if not token then token, following = source:match("^(>>)()", pos) end
            if not token then token, following = source:match("^([%[%]])()", pos) end
            if not token then token, following = source:match("^(/?[^%s/<>%[%]()%{}%%]+)()", pos) end
            assert(token, "Unrecognized token in Ipe PDF resources.")
            token = token:gsub("[^!-~]", function(byte) return "#" .. hex(byte) end)
        end
        if token then tokens[#tokens + 1] = token end
        pos = following
    end
    return tokens
end

local function value_end(tokens, first)
    local token = assert(tokens[first], "Incomplete dictionary in Ipe PDF.")
    if token == "[" or token == "<<" then
        local last = first + 1
        while tokens[last] ~= "]" and tokens[last] ~= ">>" do
            last = value_end(tokens, last) + 1
        end
        return last
    elseif tokens[first + 2] == "R" and tonumber(token) and tonumber(tokens[first + 1]) then
        return first + 2
    end
    return first
end

local function entries(tokens, start)
    local result, first = {}, (start or 1) + 1
    while tokens[first] and tokens[first] ~= ">>" do
        local last = value_end(tokens, first + 1)
        result[#result + 1] = { key = tokens[first], first = first + 1, last = last }
        first = last + 1
    end
    return result
end

local function tex_pdf(s)
    return (s:gsub("[%s%#%%\\{}]", function(char)
        if char:match("%s") then return "~" end
        if char == "#" then return "\\c_hash_str " end
        if char == "%" then return "\\c_percent_str " end
        if char == "\\" then return "\\c_backslash_str " end
        return char == "{" and "\\c_left_brace_str " or "\\c_right_brace_str "
    end))
end

-- Keep raster samples and PDF-driver resources inline. These are objects in
-- the host document's PDF output, never a separate image or PDF file.
local function inline_resources(objects, page, parts, prefix, box, width, height)
    local needed = {}
    for _, part in ipairs(parts) do
        for name in part:gmatch("/[^%s%[%]<>]+") do needed[name] = true end
    end
    local sources = {}
    local page_tokens = pdf_tokens(page)
    for _, entry in ipairs(entries(page_tokens)) do
        if entry.key == "/Resources" then
            sources[1] = "<<"
            for _, resource in ipairs(entries(page_tokens, entry.first)) do
                if resource.key ~= "/ProcSet" and page_tokens[resource.first] == "<<" then
                    local start = #sources
                    sources[start + 1], sources[start + 2] = resource.key, "<<"
                    for _, item in ipairs(entries(page_tokens, resource.first)) do
                        if needed[item.key] then
                            sources[#sources + 1] = item.key
                            for i = item.first, item.last do sources[#sources + 1] = page_tokens[i] end
                        end
                    end
                    if #sources > start + 2 then
                        sources[#sources + 1] = ">>"
                    else
                        sources[start + 1], sources[start + 2] = nil, nil
                    end
                elseif resource.key ~= "/ProcSet" then
                    sources[#sources + 1] = resource.key
                    for i = resource.first, resource.last do sources[#sources + 1] = page_tokens[i] end
                end
            end
            sources[#sources + 1] = ">>"
            break
        end
    end
    local function serialize(tokens, first, last)
        local values, i = {}, first or 1
        while i <= (last or #tokens) do
            if tokens[i + 2] == "R" and tokens[i + 1] == "0" and tonumber(tokens[i]) then
                values[#values + 1] = "\\pdf_object_ref:n{" .. prefix .. "Obj" .. tokens[i] .. "}"
                i = i + 3
            else
                values[#values + 1] = tex_pdf(tokens[i])
                i = i + 1
            end
        end
        return concat(values, "~")
    end
    local collected, declarations, definitions = {}, {}, {}
    local function collect(references)
        for i = 3, #references do
            if references[i] == "R" and references[i - 1] == "0" then
                local id = tonumber(references[i - 2])
                if id and not collected[id] then
                    local object = assert(objects[id], "Missing drawing resource in Ipe PDF.")
                    collected[id] = true
                    local tokens = pdf_tokens(object.dictionary)
                    collect(tokens)
                    if (box[1] ~= 0 or box[2] ~= 0) and object.dictionary:find("/PatternType", 1, true) then
                        for _, entry in ipairs(entries(tokens)) do
                            if entry.key == "/Matrix" then
                                -- PDF patterns use their form's default coordinate system.
                                local x, y = entry.first + 5, entry.first + 6
                                tokens[x] = number(tonumber(tokens[x]) - box[1])
                                tokens[y] = number(tonumber(tokens[y]) - box[2])
                            end
                        end
                    end
                    local name = "{" .. prefix .. "Obj" .. id .. "}"
                    local kind = object.data and "stream" or tokens[1] == "[" and "array" or "dict"
                    declarations[#declarations + 1] = "\\pdf_object_new:nn" .. name .. "{" .. kind .. "}"
                    local body
                    if object.data then
                        local attributes, filter = {}, "/Filter~[~/ASCIIHexDecode~]"
                        for _, entry in ipairs(entries(tokens)) do
                            local value = serialize(tokens, entry.first, entry.last)
                            if entry.key == "/Filter" or entry.key == "/DecodeParms" then
                                if tokens[entry.first] == "[" then
                                    value = serialize(tokens, entry.first + 1, entry.last - 1)
                                end
                                if entry.key == "/Filter" then
                                    filter = "/Filter~[~/ASCIIHexDecode~" .. value .. "~]"
                                else
                                    attributes[#attributes + 1] = "/DecodeParms~[~null~" .. value .. "~]"
                                end
                            elseif entry.key ~= "/Length" then
                                attributes[#attributes + 1] = tex_pdf(entry.key) .. "~" .. value
                            end
                        end
                        attributes[#attributes + 1] = filter .. "\\ipeExportStreamLength"
                        local payload = {}
                        for pos = 1, #object.data, 64 do
                            payload[#payload + 1] = hex(object.data:sub(pos, pos + 63)) .. "%\n"
                        end
                        body = "{" .. concat(attributes, "~%\n") .. "}{%\n" .. concat(payload) .. ">}"
                    else
                        assert(tokens[1] == "[" or tokens[1] == "<<", "Unsupported indirect Ipe drawing resource.")
                        body = serialize(tokens, 2, #tokens - 1)
                    end
                    definitions[#definitions + 1] = "\\pdf_object_write:nx" .. name .. "{%\n" .. body .. "}"
                end
            end
        end
    end
    collect(sources)
    local resources = serialize(sources, 2, #sources - 1)
    local output = {
        "% Inline bitmap samples and driver resources for Ipe's effects.",
        "\\RequirePackage{iftex}", "\\ExplSyntaxOn",
        -- xdvipdfmx discards a stream's Filter when Length is absent. It
        -- replaces the supplied Length and prepends its own compression filter.
        "\\ifXeTeX\\cs_set:Npn\\ipeExportStreamLength{~/Length~0}\\else",
        "\\cs_set:Npn\\ipeExportStreamLength{}\\fi",
        "\\cs_new_protected:cpn{" .. prefix .. "Objects}{%",
        concat(declarations, "\n"), concat(definitions, "\n"), "}",
    }
    local function put(line) output[#output + 1] = line end
    put("\\cs_new:cpn{" .. prefix .. "Resources}{" .. resources .. "}")
    for i, part in ipairs(parts) do
        local line_length = 0
        local code = tex_pdf(part):gsub("[^~]+~+", function(token)
            line_length = line_length + #token
            if line_length < 90 then return token end
            line_length = 0
            return token .. "%\n"
        end)
        put("\\cs_new:cpn{" .. prefix .. "Code" .. i .. "}{%\n" .. code .. "}")
    end
    put("\\ifXeTeX\\AtBeginDvi{%")
    put("\\use:c{" .. prefix .. "Objects}")
    for i in ipairs(parts) do
        put("\\special{pdf:bxobj~@" .. prefix .. i .. "~width~" .. width .. "bp~height~" .. height .. "bp}")
        put("\\special{pdf:put~@resources~<<~\\use:c{" .. prefix .. "Resources}~>>}")
        put("\\special{pdf:code~\\use:c{" .. prefix .. "Code" .. i .. "}}")
        put("\\special{pdf:exobj}")
    end
    put("}")
    for i in ipairs(parts) do
        put("\\cs_new_protected:cpn{" .. prefix .. i .. "}{\\hbox_to_wd:nn{" .. width .. "bp}{%")
        put("\\vrule~width~0pt~height~" .. height .. "bp~depth~0pt\\scan_stop:")
        put("\\special{pdf:uxobj~@" .. prefix .. i .. "}\\hfil}}")
    end
    put("\\else")
    put("\\ifLuaTeX")
    put("\\cs_set_eq:NN\\ipeExportSaveBox\\saveboxresource")
    put("\\cs_set_eq:NN\\ipeExportLastBox\\lastsavedboxresourceindex")
    put("\\cs_set_eq:NN\\ipeExportUseBox\\useboxresource")
    put("\\cs_set_protected:Npn\\ipeExportLiteral{\\pdfextension~literal~direct}")
    put("\\else")
    put("\\cs_set_eq:NN\\ipeExportSaveBox\\pdfxform")
    put("\\cs_set_eq:NN\\ipeExportLastBox\\pdflastxform")
    put("\\cs_set_eq:NN\\ipeExportUseBox\\pdfrefxform")
    put("\\cs_set_protected:Npn\\ipeExportLiteral{\\pdfliteral~direct}")
    put("\\fi")
    put("\\AtBeginDocument{%")
    put("\\group_begin:")
    put("\\ifLuaTeX\\pdfvariable~compresslevel=0\\else\\pdfcompresslevel=0\\fi\\scan_stop:")
    put("\\use:c{" .. prefix .. "Objects}")
    put("\\group_end:")
    for i in ipairs(parts) do
        put("\\hbox_set_to_wd:Nnn\\l_tmpa_box{" .. width .. "bp}{%")
        put("\\vrule~width~0pt~height~" .. height .. "bp~depth~0pt\\scan_stop:")
        put("\\ipeExportLiteral{\\use:c{" .. prefix .. "Code" .. i .. "}}\\hfil}")
        put("\\immediate\\ipeExportSaveBox~resources~{\\use:c{" .. prefix .. "Resources}}\\l_tmpa_box")
        put("\\cs_gset_protected:cpx{" .. prefix .. i .. "}{\\exp_not:N\\ipeExportUseBox\\int_eval:n{" ..
            "\\ipeExportLastBox}\\scan_stop:}")
    end
    put("}")
    put("\\fi")
    put("\\ExplSyntaxOff")
    return concat(output, "\n")
end

local function package_requirements(preamble)
    -- Preserve options and distinguish a control word from an escaped backslash.
    return (preamble:gsub("(\\+)([A-Za-z@]+)", function(backslashes, name)
        if #backslashes % 2 == 1 and name == "usepackage" then name = "RequirePackage" end
        return backslashes .. name
    end))
end

local function tex_references(source)
    -- Ignore control symbols (including escaped percent signs) and comments.
    source = source:gsub("\\[^A-Za-z@\r\n]", " "):gsub("%%[^\r\n]*", "")
    local commands, names = {}, {}
    for name in source:gmatch("\\([A-Za-z@]+)") do commands[name] = true end
    for name in source:gmatch("\\csname%s+([A-Za-z@]+)%s*\\endcsname") do commands[name] = true end
    for name in source:gmatch("[A-Za-z][A-Za-z0-9:_.%-]*") do names[name] = true end
    return commands, names
end

local function text_setup(doc, palette, include_preamble, figure_lines)
    local sheets = doc:sheets()
    local preamble = ""
    if include_preamble then
        preamble = package_requirements(sheets:find("preamble")) .. "\n" ..
            package_requirements(doc:properties().preamble or "")
    end
    local preamble_commands, preamble_names = tex_references(preamble)
    local commands, names = tex_references(preamble .. "\n" .. concat(figure_lines, "\n"))
    local load_palette = preamble_commands.ipedefinecolors
    local uses_preamble_colors = false
    local definitions = {}
    for _, name in ipairs(sheets:allNames("color")) do
        if load_palette or names[name] then
            local color = sheets:find("color", name)
            if _G.type(color) == "table" then
                uses_preamble_colors = uses_preamble_colors or preamble_names[name] == true
                definitions[#definitions + 1] = "\\definecolor{" .. name .. "}{rgb}{" ..
                    concat({number(color.r), number(color.g), number(color.b)}, ",") .. "}%"
            end
        end
    end
    local lines = {}
    if commands.PageTitle then lines[#lines + 1] = "\\providecommand{\\PageTitle}[1]{#1}" end
    if commands.ipesymbol then lines[#lines + 1] = "\\providecommand{\\ipesymbol}[4]{$\\bullet$}" end
    if preamble_commands.ipeVariant then
        lines[#lines + 1] = "\\providecommand{\\ipeVariant}{" .. (doc:properties().variant or "undefined") .. "}"
    end
    for _, counter in ipairs({ "ipePage", "ipeView", "ipePages", "ipeViews" }) do
        if names[counter] or commands["the" .. counter] or commands["c@" .. counter] then
            lines[#lines + 1] = "\\ifcsname c@" .. counter .. "\\endcsname\\else\\newcounter{" .. counter .. "}\\fi"
        end
    end
    if commands.ipefs then lines[#lines + 1] = "\\ifcsname ipefs\\endcsname\\else\\newdimen\\ipefs\\fi" end
    local has_palette = #definitions > 0
    if has_palette or load_palette then
        lines[#lines + 1] = "\\expandafter\\def\\csname " .. palette .. "\\endcsname{%"
        for _, definition in ipairs(definitions) do lines[#lines + 1] = definition end
        lines[#lines + 1] = "}"
    end
    if load_palette then
        lines[#lines + 1] = "\\let\\ipeExportSavedColorLoader\\ipedefinecolors"
        lines[#lines + 1] = "\\def\\ipeExportIgnoreColorLoader#1{}"
        lines[#lines + 1] = "\\def\\ipedefinecolors#1{\\RequirePackage[#1]{xcolor}\\csname " .. palette ..
            "\\endcsname\\let\\ipedefinecolors\\ipeExportIgnoreColorLoader}"
    end
    if preamble:match("%S") then lines[#lines + 1] = preamble end
    if load_palette then
        lines[#lines + 1] = "\\ipedefinecolors{}"
        lines[#lines + 1] = "\\let\\ipedefinecolors\\ipeExportSavedColorLoader"
    elseif uses_preamble_colors then
        lines[#lines + 1] = "\\RequirePackage{xcolor}"
        lines[#lines + 1] = "\\csname " .. palette .. "\\endcsname"
    end
    return concat(lines, "\n"), has_palette, commands.ipeVariant
end

local function export_tex(pdf, original_page, doc, labels, command, include_preamble)
    local objects, page, content = read_pdf(pdf)
    local box = bounds(original_page)
    local width, height = number(box[3] - box[1]), number(box[4] - box[2])
    local colors, definitions = {}, {}
    local function color_name(rgb)
        if not colors[rgb] then
            colors[rgb] = "ipeexportcolor" .. (#definitions + 1)
            definitions[#definitions + 1] = "\\definecolor{" .. colors[rgb] .. "}{rgb}{" .. rgb .. "}%"
        end
        return colors[rgb]
    end
    local sheets, has_labels = doc:sheets(), false
    local function draw_label(id, basis, state)
        has_labels = true
        local object = assert(labels[id], "Unknown Ipe text marker.")
        return label_tex(object, basis, state, sheets, color_name, box)
    end
    local name = "ipeExport" .. command .. "Graphic"
    local lines, resources = partition(content, box, color_name, draw_label, name)
    local output = { "% Exported from Ipe. Input in the preamble, then use \\" .. command .. "." }
    local palette = "ipeExport" .. command .. "Colors"
    local has_palette, has_variant
    if has_labels then
        local setup
        setup, has_palette, has_variant = text_setup(doc, palette, include_preamble, lines)
        if setup ~= "" then output[#output + 1] = setup end
    end
    output[#output + 1] = "\\RequirePackage{tikz}"
    if #resources > 0 then output[#output + 1] = inline_resources(objects, page, resources, name, box, width, height) end
    output[#output + 1] = "\\newcommand{\\" .. command .. "}{%"
    output[#output + 1] = "\\begingroup%"
    if has_palette then output[#output + 1] = "\\csname " .. palette .. "\\endcsname%" end
    if has_variant then
        output[#output + 1] = "\\def\\ipeVariant{" .. (doc:properties().variant or "undefined") .. "}%"
    end
    for _, definition in ipairs(definitions) do output[#output + 1] = definition end
    output[#output + 1] = "\\begin{tikzpicture}[x=1bp,y=1bp]%"
    local paper = "(0,0) rectangle (" .. width .. "," .. height .. ");"
    output[#output + 1] = "\\path[use as bounding box] " .. paper
    output[#output + 1] = "\\path[clip] " .. paper
    for _, line in ipairs(lines) do output[#output + 1] = line end
    output[#output + 1] = "\\end{tikzpicture}%"
    output[#output + 1] = "\\endgroup%"
    output[#output + 1] = "}\n"
    return concat(output, "\n")
end

local function ask_export_options(model)
    local name, include_preamble = "IpeFigure", true
    while true do
        local dialog = ipeui.Dialog(model.ui:win(), "Export TikZ Figure")
        dialog:add("label", "label", { label = "LaTeX command name (letters only)" }, 1, 1)
        dialog:add("command", "input", { select_all = true }, 2, 1)
        dialog:add("include_preamble", "checkbox", { label = "Include Ipe preamble" }, 3, 1)
        dialog:add("usage", "label",
            { label = "Use \\input{figure.tex} in the preamble, then call your command in the body." }, 4, 1)
        dialog:set("command", name)
        dialog:set("include_preamble", include_preamble)
        dialog:addButton("ok", "OK", "accept")
        dialog:addButton("cancel", "Cancel", "reject")
        dialog:setStretch("column", 1, 1)
        if not dialog:execute() then return nil end
        name = dialog:get("command")
        include_preamble = dialog:get("include_preamble")
        local command = name:match("^%s*\\?([A-Za-z]+)%s*$")
        if command then return command, include_preamble end
        model:warning("Invalid LaTeX command name", "Use letters A–Z only, optionally preceded by a backslash.")
    end
end

function run(model)
    local command, include_preamble = ask_export_options(model)
    if not command then return end
    local filename = ipeui.fileDialog(model.ui:win(), "save", "Export TikZ Figure",
        { "TeX (*.tex)", "*.tex" })
    if not filename then return end
    if not filename:lower():match("%.tex$") then filename = filename .. ".tex" end
    if ipe.fileExists(filename) and ipeui.messageBox(model.ui:win(), "question", "File already exists",
        "Replace " .. filename .. "?", "okcancel") ~= 1 then return end
    if not model:runLatex() then return end

    local temp, xml = os.tmpname(), os.tmpname()
    local ok, result = pcall(function()
        local flags = { export = true, nozip = true }
        -- 7.3.2 requires the external image folder. 7.2.30 ignores extra arguments.
        local image_folder = model.imageFolder and model:imageFolder() or ""
        local function render(doc)
            assert(doc:exportView(temp, "pdf", flags, model.pno, model.vno, image_folder),
                   "Ipe could not render the current view.")
            return read_file(temp)
        end
        local _, page = read_pdf(render(model.doc))
        local copy, labels = marked_document(model.doc, model.pno, model.vno, xml)
        return export_tex(render(copy), page, model.doc, labels, command, include_preamble)
    end)
    os.remove(temp)
    os.remove(xml)
    if not ok then
        model:warning("TikZ export failed", result)
        return
    end

    local file, err = open_file(filename, "wb")
    if file then
        local written, write_error = file:write(result)
        local closed, close_error = file:close()
        err = not written and write_error or not closed and close_error or nil
    end
    if err or (model.persistFile and not model:persistFile(filename)) then
        model:warning("TikZ export failed", err or ("Could not save " .. filename))
        return
    end
    model.ui:explain("Exported TikZ figure to " .. filename)
end
