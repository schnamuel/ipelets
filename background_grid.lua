label = "Background grid"
about = "Draws an editor-only grid over the automatic Background symbol."

-- Native gestures on these toolkits can change zoom without calling Lua.
local native_zoom = config.toolkit == "cocoa" or config.toolkit == "win" or config.toolkit == "htmljs"

local function grid_appearance(model, sheets)
    local style = prefs.canvas_style
    local saved = model.background_grid_appearance or {}
    local name = saved.color_name
    if name and not sheets:has("color", name) then name = nil end
    return {
        color_name = name,
        color = (name and sheets:find("color", name)) or style.grid_line_color
                or { r=0.3, g=0.3, b=0.3 },
        thin = saved.thin or style.thin_grid_line or 0.2,
        thick = saved.thick or style.thick_grid_line or 0.9,
    }
end

local function make_grid(frame, spacing, zoom, appearance)
    local style = prefs.canvas_style
    local step = spacing * (style.thin_step or 1)
    local thick_step = style.thick_step or 4
    if step <= 0 or thick_step <= 0 then return {} end

    local thin = appearance.thin / (2 * zoom)
    local thick = appearance.thick / (2 * zoom)
    local attributes = { pathmode="filled", fill=appearance.color, fillrule="wind" }
    local objects = {}

    local V = ipe.Vector
    local function rectangle(x0, y0, x1, y1)
        local a, b, c, d = V(x0, y0), V(x1, y0), V(x1, y1), V(x0, y1)
        return { type="curve", closed=true,
                 { type="segment", a, b }, { type="segment", b, c },
                 { type="segment", c, d } }
    end

    -- Filled rectangles preserve widths below Ipe's 0.001-point pen precision.
    local function add_lines(length, make_segment)
        local lines = {}
        for i = 0, math.ceil(length / step) - 1 do
            local half_width = i % thick_step == 0 and thick or thin
            if half_width > 0 then
                lines[#lines + 1] = make_segment(i * step, half_width)
            end
        end
        if #lines > 0 then objects[#objects + 1] = ipe.Path(attributes, lines) end
    end

    add_lines(frame.y, function(y, half_width)
        return rectangle(0, y - half_width, frame.x, y + half_width)
    end)
    add_lines(frame.x, function(x, half_width)
        return rectangle(x - half_width, 0, x + half_width, frame.y)
    end)
    return objects
end

local function uses_automatic_background(page)
    for _, layer in ipairs(page:layers()) do
        if layer == "BACKGROUND" then return false end
    end
    return true
end

local function refresh_grid(model)
    local state = model.background_grid
    local page = model:page()
    local original = model.doc:sheets()
    local spacing = model.snap.gridsize
    local zoom = model.ui:zoom()
    local display

    if spacing > 0 and zoom > 0 and uses_automatic_background(page) then
        local objects = make_grid(original:find("layout").framesize, spacing, zoom,
                                  grid_appearance(model, original))
        local background = original:find("symbol", "Background")
        if background then table.insert(objects, 1, background) end
        if #objects > 0 then
            local sheet = ipe.Sheet()
            sheet:add("symbol", "Background", ipe.Group(objects))
            display = original:clone()
            display:insert(1, sheet)
        end
    end

    model.ui:setPage(page, model.pno, model.vno, display or original)
    -- The canvas borrows the cascade. Hold it here until the canvas switches away.
    state.sheets = display
    state.spacing = spacing
    state.zoom = zoom
    model.ui:update()
end

local function refresh_after_zoom(model)
    local state = model.background_grid
    if state and state.zoom ~= model.ui:zoom() then refresh_grid(model) end
end

local function watch_zoom(model)
    local methods = _G.getmetatable(model.ui).__index
    local models = methods.background_grid_zoom_models
    if not models then
        models = _G.setmetatable({}, { __mode="kv" })
        methods.background_grid_zoom_models = models
        local set_zoom = methods.setZoom
        function methods:setZoom(zoom)
            set_zoom(self, zoom)
            local owner = models[self]
            if owner then refresh_after_zoom(owner) end
        end
    end
    models[model.ui] = model
end

local function start_zoom_timer(model, state)
    if not native_zoom then return end
    state.zoom_timer = ipeui.Timer(model, "background_grid_check_zoom")
    state.zoom_timer:setInterval(16)
    state.zoom_timer:start()
end

local function stop_zoom_timer(model)
    local state = model.background_grid
    if state and state.zoom_timer then state.zoom_timer:stop() end
end

local model_class = _G.MODEL
-- Ipe may re-execute this file when reloading ipelets.
if not model_class.background_grid_backup_runLatex then
    model_class.background_grid_backup_runLatex = model_class.runLatex
    function model_class:runLatex(...)
        local results = table.pack(self:background_grid_backup_runLatex(...))
        if results[1] and self.background_grid then
            -- A fresh cascade picks up recompiled text in stylesheet symbols.
            refresh_grid(self)
        end
        return table.unpack(results, 1, results.n)
    end
end

local function install_hooks(model)
    local set_page, set_snap = model.setPage, model.setSnap
    watch_zoom(model)
    if native_zoom then
        model.background_grid_check_zoom = refresh_after_zoom
        local close_event = model.closeEvent

        function model:closeEvent(...)
            local results = table.pack(close_event(self, ...))
            if self.okay_close or results[1] then stop_zoom_timer(self) end
            return table.unpack(results, 1, results.n)
        end
    end

    function model:setPage()
        set_page(self)
        if self.background_grid then refresh_grid(self) end
    end

    function model:setSnap()
        local state = self.background_grid
        if state and self.snap.grid_visible then
            -- The regular Grid Visible action switches back to the built-in grid.
            stop_zoom_timer(self)
            self.background_grid = nil
            self:setPage()
        end
        set_snap(self)
        state = self.background_grid
        if state and state.spacing ~= self.snap.gridsize then
            refresh_grid(self)
        end
    end

    model.background_grid_hooks = true
end

function run(model)
    local state = model.background_grid
    if state then
        stop_zoom_timer(model)
        model.background_grid = nil
        model.snap.grid_visible = state.native_visible
        model.ui:setActionState("grid_visible", state.native_visible)
        model:setSnap()
        model:setPage()
        model.ui:explain("Background grid off")
        return
    end

    if not model.background_grid_hooks then install_hooks(model) end
    model.background_grid = { native_visible=model.snap.grid_visible, spacing=model.snap.gridsize }
    model.snap.grid_visible = false
    model.ui:setActionState("grid_visible", false)
    model:setSnap()
    refresh_grid(model)
    start_zoom_timer(model, model.background_grid)
    model.ui:explain("Background grid on")
end

local function configure(model)
    local sheets = model.doc:sheets()
    local current = grid_appearance(model, sheets)
    local names = sheets:allNames("color")
    table.sort(names)
    local selected
    for i, name in ipairs(names) do
        if name == current.color_name then selected = i break end
    end

    local d = ipeui.Dialog(model.ui:win(), "Configure background grid")
    d:add("default_color", "checkbox", { label="Use default grid color", action=function(dialog)
        dialog:setEnabled("stylesheet_color", not dialog:get("default_color"))
    end }, 1, 1, 1, 2)
    d:add("stylesheet_label", "label", { label="Stylesheet colors" }, 2, 1)
    d:add("stylesheet_color", "combo", names, 2, 2)
    d:add("thin_label", "label", { label="Thin line width (px)" }, 3, 1)
    d:add("thin", "input", {}, 3, 2)
    d:add("thick_label", "label", { label="Thick line width (px)" }, 4, 1)
    d:add("thick", "input", {}, 4, 2)
    d:add("hint", "label", { label="A width of 0 hides those lines." }, 5, 1, 1, 2)

    local appearance
    d:addButton("apply", "&Apply", function(dialog)
        local thin, thick = tonumber(dialog:get("thin")), tonumber(dialog:get("thick"))
        if not (thin and thin >= 0 and thin < math.huge and thick and thick >= 0 and thick < math.huge) then
            dialog:set("hint", "Enter a finite, non-negative width for each line type.")
            return
        end
        local name
        if not dialog:get("default_color") then name = names[dialog:get("stylesheet_color")] end
        appearance = { color_name=name, thin=thin, thick=thick }
        dialog:accept(true)
    end)
    d:addButton("cancel", "&Cancel", "reject")
    d:set("default_color", selected == nil)
    d:setEnabled("default_color", #names > 0)
    d:setEnabled("stylesheet_color", selected ~= nil)
    if #names > 0 then d:set("stylesheet_color", selected or 1) end
    d:set("thin", tostring(current.thin))
    d:set("thick", tostring(current.thick))
    if not d:execute() or not appearance then return end

    model.background_grid_appearance = appearance
    if model.background_grid then refresh_grid(model) end
end

methods = {
    { label="Toggle background grid", run=run },
    { label="Configure background grid…", run=configure },
}
