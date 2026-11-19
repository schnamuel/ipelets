label ="qr code"

about = [[Creates a qr code for a given url. Requires the package qrcode to be loaded.]]

function run(model)
    local url = model:getString("Enter url", "Create qr code", nil)
    if not url then return end
    if url:match("^%s*$") then return end
    local obj = ipe.Text(model.attributes, "\\qrcode{" .. url .. "}", model.ui:pos())
    obj:set("transformations", "affine")
    obj = ipe.Group({obj})
    obj:setText(url)
    model:creation("create qr code", obj)
    model:autoRunLatex()

end

shortcuts.ipelet_1_qrcode = "Ctrl+Alt+T"