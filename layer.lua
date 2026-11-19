function _G.MODEL:layeraction_delete(layer)
  local p = self:page()
  local fallback
  for _, name in ipairs(p:layers()) do
    if name ~= layer and not p:isLocked(name) then fallback = name break end
  end
  if not fallback then
    for view = 1, p:countViews() do
      if p:active(view) == layer then
        self:warning("Cannot delete layer '" .. layer .. "'.",
                     "There is no other unlocked layer for view " .. view .. ".")
        return
      end
    end
  end
  local t = {label="delete layer " .. layer, pno=self.pno, vno=self.vno,
             original=p:clone(), undo=_G.revertOriginal}
  function t:redo(doc)
    local page = doc[self.pno]
    for view = 1, page:countViews() do
      if page:active(view) == layer then
        page:setVisible(view, fallback, true)
        page:setActive(view, fallback)
      end
    end
    for i = #page, 1, -1 do
      if page:layerOf(i) == layer then page:remove(i) end
    end
    page:removeLayer(layer)
  end
  self:register(t)
end
