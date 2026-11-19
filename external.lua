label = "External editor"

function run(model)
  local p = model:page()
  local prim = p:primarySelection()

  if prim == nil then model.ui:explain("no selection") return end

  if p[prim]:type() ~= "text" then
    model.ui:explain("selection is not text")
    return
  end
  if not prefs.external_editor then model:warning("No external editor configured") return end
  local original = p[prim]:text()
  local edited = original
  if model.externalEditor then
    -- Ipe's editor helper reads and writes one text field. There is no open
    -- dialog to close when the command is launched directly from its shortcut.
    local field = {
      get = function() return edited end,
      set = function(_, _, text) edited = text end,
      accept = function() end,
    }
    model:externalEditor(field, "text")
  else
    -- Earlier Ipe versions require a mapped dialog for the editor callback.
    local d = ipeui.Dialog(model.ui:win(), "Edit text in external editor")
    d:add("text", "text", {syntax="latex"}, 1, 1)
    d:set("text", original)
    _G.addEditorField(d, "text")
    d:addButton("ok", "&Apply", "accept")
    d:addButton("cancel", "&Cancel", "reject")
    if not d:execute() then return end
    edited = d:get("text")
  end
  if edited == original then return end
  local t = {label="edit text in external editor", primary=prim, pno=model.pno, vno=model.vno,
             object=p[prim]:clone()}
  t.object:setText(edited)
  function t:redo(doc)
    local page = doc[self.pno]
    local old = page[self.primary]:clone()
    page:replace(self.primary, self.object)
    self.object = old
  end
  t.undo = t.redo
  model:register(t)
  model:autoRunLatex()
end 

-- function _G.MODEL:action_edit()
--   local p = self:page()
--   local prim = p:primarySelection()
--   if not prim then self.ui:explain("no selection") return end
--   local obj = p[prim]
--   if obj:type() == "text" then
--     self:action_edit_text(prim, obj)
--   elseif obj:type() == "path" then
--     self:action_edit_path(prim, obj)
--   elseif obj:type() == "group" then
--     local t = 0
--     for i = 1,obj:count() do
--       if obj:elementType(i) == "text" then t = t + 1 end
--     end
--     if t == 1 then 
--       self:action_edit_group_text(prim, obj) 
--     else
--      self:saction_edit_group()
--     end
--   else
--     self:warning("Cannot edit " .. obj:type() .. " object",
-- 		 "Only text objects, path objects, and groups with text can be edited")
--   end
-- end

-----------------

shortcuts.ipelet_1_external = "Alt+Shift+E"