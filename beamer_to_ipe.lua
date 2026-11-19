label="beamer to ipe"

about= [[Decomposes a textbox consisting of text inside itemize or enumeration evironments into singular items.]]

V = ipe.Vector

skip = 8.0

link_color = "cyan1"

function ttb_skip(p, selection)
  local dy = { 0 }
  local ytarget = p:bbox(selection[1]):bottom() - skip
  for i = 2,#selection do
    local j = selection[i]
    dy[i] = ytarget - p:bbox(j):top()
    ytarget = ytarget - p:bbox(j):height() - skip
  end
  return dy
end

local styles = {"normal", "itemize", "enumerate"}

local function split_latex_all(input)
    local blocks = {}
    local types  = {}

    local pos = 1
    local len = #input

    -- Patterns
    local patterns = {
        itemize   = "\\begin%s*{%s*itemize%s*}",
        enumerate = "\\begin%s*{%s*enumerate%s*}",
        columns   = "\\begin%s*{%s*columns%s*}"
    }

    local end_patterns = {
        itemize   = "\\end%s*{%s*itemize%s*}",
        enumerate = "\\end%s*{%s*enumerate%s*}",
        columns   = "\\end%s*{%s*columns%s*}"
    }

    ---------------------------------------------------
    -- Utility: extract full environment (nested safe)
    ---------------------------------------------------
    local function extract_environment(start_pos, env)
        local pattern_begin = patterns[env]
        local pattern_end   = end_patterns[env]

        local p = start_pos
        local depth = 0

        while true do
            local next_begin = input:find(pattern_begin, p)
            local next_end   = input:find(pattern_end, p)

            if next_begin and (not next_end or next_begin < next_end) then
                depth = depth + 1
                p = next_begin + 1
            elseif next_end then
                depth = depth - 1
                if depth == 0 then
                    local _, end_pos = input:find(pattern_end, next_end)
                    return input:sub(start_pos, end_pos), end_pos + 1
                end
                p = next_end + 1
            else
                break
            end
        end

        return nil, nil
    end



    ----------------------------------------
    -- Split list environment into items
    ----------------------------------------
    -- blocks and types are assumed global (as in split_latex_all)
-- blocks and types are assumed global (as in split_latex_all)
local function split_list(env_text, list_type)
    
    local env = styles[list_type+1]
    local content = env_text:gsub("^" .. patterns[env], ""):gsub(end_patterns[env] .. "$", "")
    local counter = 0
    local function add_item(block)
        if block:match("^%s*$") then return end
        if list_type == 2 then
            block = "\\addtocounter{enumi}{" .. counter .. "}\n" .. block
            counter = counter + 1
        end
        table.insert(blocks, block)
        table.insert(types, list_type)
    end

    local pos = 1
    local len = #content
    local item_start = 1
    local depth = 0 -- track nested environments

    while pos <= len do
        -- look for the next LaTeX command
        -- print(content:sub(pos))
        local s, e, cmd = content:find("\\(%a+)", pos)
        if not s then break end

        if cmd == "begin" then
             depth = depth + 1
        elseif cmd == "end" then
            depth = depth - 1
        elseif cmd == "item" and depth == 0 then
            add_item(content:sub(item_start, s-1))
            item_start = s
        end

        pos = s + 1
    end

    add_item(content:sub(item_start))
end

    ----------------------------------------
    -- Main scanning loop
    ----------------------------------------
    while pos <= len do
        local next_positions = {}

        for name, pat in pairs(patterns) do
            local s = input:find(pat, pos)
            if s then
                table.insert(next_positions, {pos = s, env = name})
            end
        end

        table.sort(next_positions, function(a, b)
            return a.pos < b.pos
        end)

        local next_env = next_positions[1]

        -- No more environments → rest is normal text
        if not next_env then
            table.insert(blocks, input:sub(pos))
            table.insert(types, 0)
            break
        end

        -- Text before environment
        if next_env.pos > pos then
            table.insert(blocks, input:sub(pos, next_env.pos - 1))
            table.insert(types, 0)
        end

        -- Extract environment
        local env_block, next_pos =
            extract_environment(next_env.pos, next_env.env)

        if not env_block then return nil end

        if next_env.env == "itemize" then
            split_list(env_block, 1)

        elseif next_env.env == "enumerate" then
            split_list(env_block, 2)

        elseif next_env.env == "columns" then
            table.insert(blocks, env_block)
            table.insert(types, 3)
        end

        pos = next_pos
    end

    return blocks, types
end

local function split_columns_env_with_width(columns_env_string)
     local contents = {}
    local widths   = {}

    -- Remove outer columns environment
    local content = columns_env_string
        :gsub("^%s*\\begin%s*{%s*columns%s*}", "")
        :gsub("\\end%s*{%s*columns%s*}%s*$", "")

    local pattern_begin = "\\begin%s*{%s*column%s*}%s*%b{}"
    local pattern_end   = "\\end%s*{%s*column%s*}"

    local pos = 1
    local len = #content

    while pos <= len do
        local start_pos, begin_end = content:find(pattern_begin, pos)
        if not start_pos then
            if content:sub(pos):match("%S") then return nil end
            break
        end
        if content:sub(pos, start_pos-1):match("%S") then return nil end

        -- Default width
        local numeric_width = 0.5

        -- Extract width argument
        local begin_block = content:sub(start_pos, begin_end)
        local width_arg = begin_block:match("(%b{})$")

        if width_arg then
            width_arg = width_arg:sub(2, -2)                 -- remove { }
            width_arg = width_arg:match("^%s*(.-)%s*$")      -- trim

            local number_str = width_arg:match("^%d*%.?%d+")

            if number_str then
                local num = tonumber(number_str)
                if num then
                    numeric_width = num
                end
            end
        end

        local p = begin_end + 1
        local depth = 1

        while depth > 0 do
            local next_begin = content:find(pattern_begin, p)
            local next_end   = content:find(pattern_end, p)

            if next_begin and (not next_end or next_begin < next_end) then
                depth = depth + 1
                p = next_begin + 1
            elseif next_end then
                depth = depth - 1
                if depth == 0 then
                    local _, end_pos = content:find(pattern_end, next_end)

                    local inner = content:sub(begin_end + 1, next_end - 1)

                    table.insert(contents, inner)
                    table.insert(widths, numeric_width)

                    pos = end_pos + 1
                    break
                end
                p = next_end + 1
            else
                return nil
            end
        end
    end

    return contents, widths
end

local function has_real_content(str)
    if not str then return false end

    -- Remove whitespace (spaces, tabs, linebreaks)
    local cleaned = str:gsub("%s+", "")

    -- Remove \vspace{...}
    cleaned = cleaned:gsub("\\vspace%s*%b{}", "")

    -- Remove commands of the form \somethingSkip (case sensitive)
    cleaned = cleaned:gsub("\\%a-skip", "")

    -- If nothing remains → no real content
    if cleaned == "" then
        return false
    else
        return true
    end
end

function clean_string(input)
    local s = input
    local progress = true
    while progress do
        local start = s
        -- 1. Remove leading whitespace and line breaks
        s = s:gsub("^%s+", "")

        -- remove \pause
        s = s:gsub("\\pause", "")

        -- 2. Remove \vspace{"..."} commands
        s = s:gsub("\\vspace%s*%b{}", "")

        -- 3. Remove \"...skip commands
        s = s:gsub("\\%a-skip", "")

        -- 4. Replace multiple spaces with a single space
        -- s = s:gsub("%s%s%s+", " ")

        s = s:gsub("^[ \t]+", ""):gsub("\n[ \t]+", "\n")

        -- 5. Replace multiple line breaks with a single line break
        s = s:gsub("\n\n\n+", "\n\n")

        -- 6. Trim again to remove whitespace at start/end if needed
        s = s:gsub("^%s+", ""):gsub("%s+$", "")
        progress = (s ~= start)
    end

    return s
end

local function extract_link(string)
    local _,_, link = string:find("\\href{(.-)}{.-}")
    local result = string:gsub("\\href{.-}{(.-)}", "\\textcolor{" .. link_color .. "}{%1}")
    return result, link
end

function run(model)
    local p = model:page()
	local prim = p:primarySelection()
    if not prim then
        model.ui:explain("no selection")
        return
    end
    if p[prim]:type() ~= "text" then
        model.ui:explain("selection is not text")
        return
    end
    local obj = p[prim]
    local text = p[prim]:text()
    local width = obj:get("width")
    local top = p:bbox(prim):top()
    local left = p:bbox(prim):left()
    local strings, types = split_latex_all(text)
    if not strings then model:warning("Unclosed Beamer environment") return end
    local layer = p:layerOf(prim)
    local rows = {}
    local function text_object(part, style, pos, w)
        local text, link = extract_link(part)
        local obj = ipe.Text({textstyle=style, stroke="black", textsize="normal"}, text, pos, w)
        if link then
            obj = ipe.Group({obj})
            obj:setText(link)
        end
        return obj
    end
    for i, part in ipairs(strings) do
        if has_real_content(part) then
            part = clean_string(part)
            local row = {}
            if types[i] == 3 then
                local columns, widths = split_columns_env_with_width(part)
                if not columns or #columns == 0 then model:warning("Invalid Beamer columns") return end
                local x = left
                for j, column in ipairs(columns) do
                    local w = width * widths[j]
                    row[#row+1] = text_object(column, "normal", V(x,top-i), w)
                    x = x + w + skip
                end
            else
                row[1] = text_object(part, styles[types[i]+1], V(left,top-i), width)
            end
            rows[#rows+1] = row
        end
    end
    if #rows == 0 then return end

    -- Measure the new text before replacing the source. A LaTeX error leaves
    -- the drawing and its undo history intact.
    local measure = ipe.Document()
    measure:setProperties(model.doc:properties())
    measure:replaceSheets(model.doc:sheets():clone())
    local page = measure[1]
    local indices = {}
    for i, row in ipairs(rows) do
        page:insert(nil, ipe.Group(row), nil, page:active(1))
        indices[i] = i
    end
    if model.auto_latex then
        local ok, err = measure:runLatex(model.file_name)
        if not ok then model:warning("Cannot typeset the split text", err) return end
    end
    local dy = ttb_skip(page, indices)
    local final = p:clone()
    final:deselectAll()
    final:remove(prim)
    for i, row in ipairs(rows) do
        for _, element in ipairs(row) do
            final:insert(nil, element, 2, layer)
            final:transform(#final, ipe.Translation(V(0, dy[i])))
        end
    end
    final:ensurePrimarySelection()
    local t = {label="split Beamer text", pno=model.pno, vno=model.vno, page=final}
    function t:redo(doc) self.page = doc:set(self.pno, self.page) end
    t.undo = t.redo
    model:register(t)
    model:autoRunLatex()
end

-- methods = {
--     { label = "split itemize", run = split},
--   }


---------------------------------------------

shortcuts.ipelet_1_beamer_to_ipe = "Alt+X"