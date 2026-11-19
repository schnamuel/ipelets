label = "layer sensitive grouping"

about = [[
This ipelet changes the group and ungroup operations of ipe to not change the layers of the objects
]]

local default = false

local function register_page(model, description, final)
    local t = {label=description, pno=model.pno, vno=model.vno, page=final}
    function t:redo(doc) self.page = doc:set(self.pno, self.page) end
    t.undo = t.redo
    model:register(t)
end

local function group_objects(model, link)
    local selection = model:selection()
    if #selection == 0 then model.ui:explain("no selection") return end
    if not _G.editCustom then model:warning("Grouping requires the custom_parser ipelet") return end
    local page = model:page():clone()
    local layer = page:layerOf(page:primarySelection())
    local elements = {}
    for _, i in ipairs(selection) do
        local obj = page[i]:clone()
        _G.editCustom(obj, "layer", page:layerOf(i))
        elements[#elements+1] = obj
    end
    local group = ipe.Group(elements)
    if link then group:setText(link) end
    for i = #selection, 1, -1 do page:remove(selection[i]) end
    page:insert(nil, group, 1, layer)
    register_page(model, link and "group and set link" or "group", page)
end

function group(model)
    group_objects(model)
end

function group_with_link(model, link)
    if default then return false end
    group_objects(model, link)
    return true
end

function ungroup(model)
    local p = model:page()
    local prim = p:primarySelection()
    if not prim or p[prim]:type() ~= "group" then
        model.ui:explain("primary selection is not a group")
        return
    end
    if not _G.getCustomField then model:warning("Ungrouping requires the custom_parser ipelet") return end
    local page = p:clone()
    local layer = page:layerOf(prim)
    local matrix = page[prim]:matrix()
    local elements = page[prim]:elements()
    page:deselectAll()
    page:remove(prim)
    local layers = {}
    for _, name in ipairs(page:layers()) do layers[name] = true end
    local missing, edited_text = 0, false
    for _, obj in ipairs(elements) do
        local name = _G.getCustomField(obj, "layer")
        _G.deleteCustomField(obj, "layer")
        if name and not layers[name] then missing = missing + 1 end
        if obj:type() == "text" then edited_text = true end
        page:insert(nil, obj, 2, layers[name] and name or layer)
        page:transform(#page, matrix)
    end
    page:ensurePrimarySelection()
    register_page(model, "ungroup", page)
    if missing > 0 then model.ui:explain(missing .. " elements used the group layer") end
    if edited_text then model:autoRunLatex() end
end

function toggle(model)
	default = not default
end

----------------------------------------------------------------------

methods = {
  { label = "group", run = group },
  { label = "ungroup", run = ungroup },
  { label = "toggle default grouping",  run = toggle}
}
----------------------------------------------------------------------

_G.MODEL.backup_group = _G.MODEL.backup_group or _G.MODEL.saction_group
_G.MODEL.backup_ungroup = _G.MODEL.backup_ungroup or _G.MODEL.saction_ungroup

function _G.MODEL:saction_group()
	if default then 
		_G.MODEL.backup_group(self)
	else 
		group(self)
	end
end

function _G.MODEL:saction_ungroup()
	if default then 
		_G.MODEL.backup_ungroup(self)
	else 
		ungroup(self)
	end
end

shortcuts.ipelet_3_layer_sensitive_grouping = "Ctrl+Alt+G"