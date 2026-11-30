
label = "Save without timestamp"

about = [[ Saves the document without updating the timestamp to make merging easier. ]]

auto_export_directory = auto_export_directory or _G.export_directory

local function save_document(model, fname, format, options)
  -- The image-folder parameter was added after the published 7.3.1 beta.
  if format == "pdf" and model.imageFolder then
    return model.doc:save(fname, format, options, model:imageFolder())
  end
  return model.doc:save(fname, format, options)
end

function run(model)
  local fname = model.file_name

  if not fname then
    return model:action_save_as()
  end
  
  local fm = _G.formatFromFileName(fname)
  if not fm then
    model:warning("File not saved!",
		 "You must save as *.xml, *.ipe, or *.pdf")
    return
  end

  -- run Latex if format is not XML
  if fm ~= "xml" and not model:runLatex() then
    model.ui:explain("Latex error - file not saved")
    return
  end

  if not save_document(model, fname, fm, {}) or
     (model.persistFile and not model:persistFile(fname)) then
    model:warning("File not saved!", "Error saving the document")
    return
  end

  model:markAsUnmodified()
  if fm == "xml" and #prefs.auto_export > 0 and config.platform ~= "vscode" then
    model:auto_export(fname)
  end

  if config.platform ~= "vscode" then
    model.ui:explain("Saved document '" .. fname .. "'")
  end
  model.file_name = fname
  model:setCaption()
  model:updateRecentFiles(fname)
  return true
end 

-- function change_auto_export_directory(model) 
--   auto_export_directory = model:getString("Enter directory for auto export")
--   model.ui:explain("set auto export directory to " .. auto_export_directory)
-- end

-- methods = {
--    { label = "Save", run=save },
--    { label = "Change auto export directory", run=change_auto_export_directory },
-- }


--------------

shortcuts.ipelet_1_save_without_timestamps = shortcuts.save or shortcuts.ipelet_1_save_without_timestamps
shortcuts.save = nil


function _G.MODEL:auto_export(fname)
  local directory = auto_export_directory or _G.export_directory or "."
  if not self:runLatex() then
    self.ui:explain("Latex error - could not auto-export!")
  else
    for _, format  in ipairs(prefs.auto_export) do
      local ename = fname:gsub("%.[^./\\]+$", "." .. format)
      ename = directory:gsub("[/\\]+$", "") .. "/" .. ename:match("([^/\\]+)$")
      if format == "pdf" then
	if not save_document(self, ename, "pdf", { export=false }) then
	  self:warning("Auto-exporting failed",
		       "I could not export in PDF format to file '" .. ename .. "'.")
	end
      else
	self.ui:renderPage(self.doc, 1, 1,
			   format, ename, prefs.auto_export_resolution / 72.0,
			   true, false) -- transparent, nocrop
      end
      if self.persistFile and not self:persistFile(ename) then
	self:warning("Auto-exporting failed",
		     "I could not persist the exported file '" .. ename .. "'.")
      end
    end
  end
end
