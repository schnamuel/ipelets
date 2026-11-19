label = "annotate"


local function pdf_info(file)
    local quoted
    if config.platform == "win" then
        quoted = '"' .. file .. '"'
    else
        quoted = "'" .. file:gsub("'", "'\\''") .. "'"
    end
    local handle = _G.io.popen("pdfinfo -box " .. quoted)
    if not handle then return end
    local output = handle:read("*a")
    if not handle:close() then return end
    local pages = tonumber(output:match("Pages:%s*(%d+)"))
    local w, h = output:match("Page%s+size:%s*([%d.]+)%s+x%s+([%d.]+)%s+pts")
    return pages, tonumber(w), tonumber(h)
end

function set_attributes(model)
    model.snap.grid_visible = false
    model.snap.snapgrid = false
    model.snap.snapauto =true
    model.snap.pretty_display=true
    model.ui:setActionState("grid_visible", false)
    model.ui:setActionState("snapgrid", false)
    model.ui:setActionState("snapauto", true)
    model.ui:setActionState("pretty_display", true)
    model:setSnap()
    local a = model.attributes
    if model.doc:sheets():has("color", "signalblue1") then a.stroke = "signalblue1" end
    a.pen = "ultrafat"
    a.textsize = "footnote"
    model.ui:setAttributes(model.doc:sheets(), a)
    model.ui:update()
    model:setPage()
end

function annotate(model)
    local filter_save = {"PDF (*.pdf)", "*.pdf" }
    local file,_ = ipeui.fileDialog(nil, "open", "Choose the file to annotate", filter_save, nil, nil, 1)

    if file == nil then return end

    if config.platform == "win" then
        file = file:gsub("\\", "/")
    end

    local count, width, height = pdf_info(file)
    if not count or count < 1 or not width or not height then
        model:warning("Cannot annotate PDF", "pdfinfo could not read the page count and dimensions.")
        return
    end
    local layout = string.format([[<ipestyle name="annotate"><preamble>\usepackage{graphicx}</preamble><textstyle name="normal" begin="\flushleft{}" end=""/><layout paper="%g %g" origin="200 0" frame="%g %g" crop="no"/></ipestyle>]], width+400, height, width, height)
    local sheets = model.doc:sheets():clone()
    sheets:insert(1, assert(ipe.Sheet(nil, layout)))
    local pages = {}
    for i = 1, count do
        local page = ipe.Page()
        page:addLayer("pdf")
        page:setVisible(1, "pdf", true)
        page:setLocked("pdf", true)
        local graphic = string.format("\\includegraphics[page=%d]{%s}", i, file)
        page:insert(nil, ipe.Text({}, graphic, ipe.Vector(0,0)), nil, "pdf")
        pages[i] = page
    end

    local last = #model.doc
    local replace_last = #model.doc[last] == 0 and
        model.doc[last]:xml("ipepage") == ipe.Page():xml("ipepage")
    local first_append = replace_last and 2 or 1
    local t = {label="annotate PDF", pno=model.pno, vno0=model.vno, vno1=model.vno,
               sheets=sheets, style_sheets_changed=true}
    if replace_last and model.pno == last then t.vno1 = 1 end
    function t:redo(doc)
        self.sheets = doc:replaceSheets(self.sheets)
        if replace_last then pages[1] = doc:set(last, pages[1]) end
        for i = first_append, count do doc:append(pages[i]) end
        model.vno = self.vno1
    end
    function t:undo(doc)
        for i = count, first_append, -1 do pages[i] = doc:remove(#doc) end
        if replace_last then pages[1] = doc:set(last, pages[1]) end
        self.sheets = doc:replaceSheets(self.sheets)
    end
    model:register(t)
    set_attributes(model)
    model:autoRunLatex()
    model:action_fit_page()
end

function change_directory(model)
    local filter_save = {"PDF (*.pdf)", "*.pdf" }
    local file,_ = ipeui.fileDialog(nil, "open", "Choose the adjusted file", filter_save, nil, nil, 1)
    if file == nil then return end
    if config.platform == "win" then file = file:gsub("\\", "/") end
    local pages = {}
    for pno, page in model.doc:pages() do
        for i, obj, _, layer in page:objects() do
            if layer == "pdf" and obj:type() == "text" then
                local before = obj:text()
                local prefix = before:match("^(\\includegraphics%[page=%d+%])%b{}$")
                if prefix then
                    local after = prefix .. "{" .. file .. "}"
                    if after ~= before then
                        pages[pno] = pages[pno] or page:clone()
                        pages[pno][i]:setText(after)
                        pages[pno]:invalidateBBox(i)
                    end
                end
            end
        end
    end
    if not _G.next(pages) then return end
    local t = {label="change annotated PDF", pno=model.pno, vno=model.vno}
    function t:redo(doc)
        for pno, page in pairs(pages) do pages[pno] = doc:set(pno, page) end
    end
    t.undo = t.redo
    model:register(t)
    model:autoRunLatex()
end

methods = {
    { label = "annotate new document", run=annotate},
    { label = "set annotate attributes", run=set_attributes},
    { label ="adjust directory", run=change_directory}
  }

shortcuts.ipelet_1_annotate = "Ctrl+Alt+O"
shortcuts.ipelet_2_annotate = "Ctrl+Alt+Shift+O"