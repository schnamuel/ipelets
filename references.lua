 
local bg_layer = "background_references"
local no_references_layer = "no_references"

----------------------------------------------------------------------
-- adding objects before every run of latex ---------------------

-- Ipe re-executes this file when reloading ipelets.
if not _G.MODEL.references_backup_runLatex then
   _G.MODEL.references_backup_runLatex = _G.MODEL.runLatex
   function _G.MODEL:runLatex()
      refresh_references(self)
      return self:references_backup_runLatex()
   end
end

function is_presentation(model)
   local sheets = model.doc:sheets()
   for i=1,sheets:count() do
      local sheet = sheets:sheet(i)
      local name = sheet:name()
      if name ~= nil then
         if string.find(name, "presentation") then
            return true
         end
      end
   end
   return false
end

function refresh_references(model)
   local doc = model.doc
   local first = doc[1]
   local pages = {}
   if not page_has_layer(first, bg_layer) then
      if #doc == 1 or not is_presentation(model) then return end
      local page = first:clone()
      page:addLayer(bg_layer)
      make_layer_visible(page, bg_layer)
      pages[1] = page
   else
      local sources = {}
      for _, obj, _, layer in first:objects() do
         if layer == bg_layer then sources[#sources+1] = obj end
      end
      for i = 2, #doc do
         local original = doc[i]
         if not page_has_layer(original, no_references_layer) then
            local has_layer = page_has_layer(original, bg_layer)
            local active = false
            for view = 1, original:countViews() do
               if original:active(view) == bg_layer then active = true break end
            end
            -- A view's active layer must exist and remain editable.
            local wanted = #sources > 0 or active
            local matches = has_layer == wanted
            if has_layer and original:isLocked(bg_layer) == active then matches = false end
            local count = 0
            for _, obj, _, layer in original:objects() do
               if layer == bg_layer then
                  count = count + 1
                  if not sources[count] or obj:xml() ~= sources[count]:xml() then matches = false end
               end
            end
            if not matches or count ~= #sources then
               local page = original:clone()
               if has_layer then clear_layer(page, bg_layer) end
               if wanted then
                  if not has_layer then
                     page:addLayer(bg_layer)
                     make_layer_visible(page, bg_layer)
                  end
                  page:setLocked(bg_layer, not active)
                  for _, obj in ipairs(sources) do page:insert(nil, obj, nil, bg_layer) end
               else
                  page:removeLayer(bg_layer)
               end
               pages[i] = page
            end
         end
      end
   end
   if not _G.next(pages) then return end
   local t = {label="refresh reference layers", pno=model.pno, vno=model.vno}
   function t:redo(document)
      for i, page in pairs(pages) do pages[i] = document:set(i, page) end
   end
   t.undo = t.redo
   model:register(t)
end

-- make a layer visible on all views of a page
function make_layer_visible(p, layer)
   for i = 1, p:countViews() do
      p:setVisible(i, layer, true)
   end
end

-- remove all objects in a given layer
function clear_layer(p, layer)
   local i = 1
   while i <= #p do
      if p:layerOf(i) == layer then
	 p:remove(i)
      else
	 i = i + 1
      end
   end
end

-- returns true if and only if the page p contains the given layer
function page_has_layer(p, layer)
   for _, layer_ in ipairs(p:layers()) do
      if layer == layer_ then
	 return true
      end
   end
   return false
end

----------------------------------------------------------------------
