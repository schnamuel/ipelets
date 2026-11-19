label = "Minipage" 

local style_ordering = {"normal","item","subitem","subsubitem"}

function check_available_styles(model)
    local available = {}
    for _, name in ipairs(style_ordering) do
        if model.doc:sheets():has("textstyle", name) then available[#available+1] = name end
    end
    model.ui:explain("Available styles: " .. table.concat(available, ", "))
end

local function style_names(model)
    local sheets = model.doc:sheets()
    return sheets:allNames("textstyle")
end

local function mainWindow(model)
    if model.ui.win == nil then
       return model.ui
    else
       return model.ui:win()
    end
 end

local function ask_for_style(model)
    local dialog = ipeui.Dialog(mainWindow(model), "Select a style.")
    local styles = style_names(model)
    dialog:add("sty", "combo", styles, 1, 1, 1, 2)
    dialog:add("ok", "button", { label="&Ok", action="accept" }, 2, 2)
    dialog:add("cancel", "button", { label="&Cancel", action="reject" }, 2, 1)
    local r = dialog:execute()
    if not r then return end
    local style_name = styles[dialog:get("sty")]
    return style_name
 end


local function change_text_attribute(model, attr, value, description)
    local final = model:page():clone()
    local changed = false
    for _, i in ipairs(model:selection()) do
        local obj = final[i]
        if obj:type() == "text" and obj:get(attr) ~= "undefined" and obj:get(attr) ~= value then
            final:setAttribute(i, attr, value)
            changed = true
        end
    end
    if not changed then return end
    -- Changing text type also resets its style. Keep the whole edited page,
    -- including the typeset text retained on each side of undo.
    local t = {label=description, pno=model.pno, vno=model.vno, page=final}
    function t:redo(doc) self.page = doc:set(self.pno, self.page) end
    t.undo = t.redo
    model:register(t)
    model:autoRunLatex()
end

local function set_minipage(model, num)
    change_text_attribute(model, "minipage", num == 1, methods[num].label)
end

local function set_item(model)
    local name = ask_for_style(model)
    if name then change_text_attribute(model, "textstyle", name, "change text style") end
end

methods = {
    { label = "change labels to minipages", run = set_minipage},
    { label = "change minipages to labels", run = set_minipage},
    { label = "set style to item", run = set_item},
    { label = "update available styles", run = check_available_styles},
  }

------
shortcuts.ipelet_1_minipage = "Ctrl+M"
shortcuts.ipelet_2_minipage = "Ctrl+Alt+M"
shortcuts.ipelet_3_minipage = "Ctrl+Alt+I"