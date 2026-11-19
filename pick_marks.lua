function _G.MODEL:pick_properties_reference(obj)
	local a = self.attributes
	local stroke = obj:get("stroke")
	if stroke ~= "undefined" then a.stroke = stroke end
	local fill = obj:get("fill")
	if fill ~= "undefined" then
        if _G.type(fill) == "table" and fill.r == 1 and fill.g == 1 and fill.b == 1 then
            fill = "white"
        end
		a.fill = fill
	end
	local pen = obj:get("pen")
	if pen ~= "undefined" then
		a.pen = pen
	end
	a.symbolsize = obj:get("symbolsize")
	local name = obj:get("markshape")
	if name ~= "undefined" then
		a.markshape = name
	end
end

function _G.apply_properties_reference(obj, a)
	if obj:get("markshape") ~= "undefined" then
        obj:set("markshape", a.markshape)
    end
    obj:set("stroke", a.stroke)
    obj:set("fill", a.fill)
    obj:set("pen", a.pen)
    obj:set("symbolsize", a.symbolsize)
end
