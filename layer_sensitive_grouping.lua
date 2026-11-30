label = "layer sensitive grouping"

about = [[
This ipelet changes the group and ungroup operations of ipe to not change the layers of the objects
]]

local default = false

local function group_objects(model, link)
    local selection = model:selection()
    if #selection == 0 then model.ui:explain("no selection") return end
    if not _G.editCustom then model:warning("Grouping requires the custom_parser ipelet") return end
    local page = model:page()
    local layer = page:layerOf(page:primarySelection())
    local originals, elements = {}, {}
    for _, i in ipairs(selection) do
        local original = page[i]:clone()
        local original_layer = page:layerOf(i)
        originals[#originals+1] = {index=i, object=original, layer=original_layer}
        local obj = original:clone()
        _G.editCustom(obj, "layer", original_layer)
        elements[#elements+1] = obj
    end
    local group = ipe.Group(elements)
    if link then group:setText(link) end
    local t = {label=link and "group and set link" or "group", pno=model.pno, vno=model.vno}
    function t:redo(doc)
        local p = doc[self.pno]
        for i = #selection, 1, -1 do p:remove(selection[i]) end
        p:insert(nil, group, 1, layer)
    end
    function t:undo(doc)
        local p = doc[self.pno]
        p:remove(#p)
        for _, original in ipairs(originals) do
            p:insert(original.index, original.object, nil, original.layer)
        end
    end
    model:register(t)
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
    local group = p[prim]:clone()
    local layer = p:layerOf(prim)
    local matrix = group:matrix()
    local elements = group:elements()
    local layers = {}
    for _, name in ipairs(p:layers()) do layers[name] = true end
    local element_layers = {}
    local missing, edited_text = 0, false
    for i, obj in ipairs(elements) do
        local name = _G.getCustomField(obj, "layer")
        _G.deleteCustomField(obj, "layer")
        if name and not layers[name] then missing = missing + 1 end
        if obj:type() == "text" then edited_text = true end
        element_layers[i] = layers[name] and name or layer
        obj:setMatrix(matrix * obj:matrix())
    end
    local t = {label="ungroup", pno=model.pno, vno=model.vno}
    function t:redo(doc)
        local page = doc[self.pno]
        page:deselectAll()
        page:remove(prim)
        for i, obj in ipairs(elements) do
            page:insert(nil, obj, 2, element_layers[i])
        end
        page:ensurePrimarySelection()
    end
    function t:undo(doc)
        local page = doc[self.pno]
        for i = #elements, 1, -1 do
            -- Preserve text rendered by LaTeX after ungrouping.
            elements[i] = page[#page]:clone()
            page:remove(#page)
        end
        page:insert(prim, group, nil, layer)
    end
    model:register(t)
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
