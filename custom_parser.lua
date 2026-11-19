function _G.findIndex(array, target)
    for i, value in ipairs(array) do
        if value == target then
            return i
        end
    end
    return nil 
end

function _G.find_ipelet(name)
	for _, ipelet in pairs(_G.ipelets) do
	   if ipelet.name == name then
		  return(ipelet)
	   end
	end
 end

--functions for parsing the custom tag of objects

local function field_pattern(tag)
    return ":" .. tag:gsub("(%W)", "%%%1") .. "=(%b{})"
end

function _G.getCustomField(obj, tag)
    local value = (":" .. obj:getCustom()):match(field_pattern(tag))
    if value then return value:sub(2, -2) end
end

function _G.editCustom(obj, tag, content)
    local custom = obj:getCustom()
    if custom == "undefined" or custom == ":" then custom = "" end
    local field = content and (":" .. tag .. "={" .. content .. "}") or ""
    local result, count = (":" .. custom):gsub(field_pattern(tag), function() return field end, 1)
    if count == 0 then
        if not content then return end
        result = custom == "" and field or (result .. field)
    end
    result = result:sub(2)
    -- Older bindings require a nonempty string to clear a custom field.
    if result ~= "" then
        obj:setCustom(result)
    elseif not _G.pcall(obj.setCustom, obj, nil) then
        obj:setCustom(":")
    end
end

function _G.deleteCustomField(obj, tag)
    _G.editCustom(obj, tag, nil)
end

function _G.printTable(tbl)
    for key, value in pairs(tbl) do
        print(key, value)
    end
end