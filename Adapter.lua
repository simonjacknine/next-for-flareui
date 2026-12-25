local addonName, NS = ...
local Tracker = {}
NS.Tracker = Tracker

local active, driver
local installed = setmetatable({}, {__mode="k"})
local EPSILON = 0.001

local function object(value)
    return NS.Readable(value) and type(value) == "table"
end

local function visible(frame)
    if not object(frame) or type(frame.IsVisible) ~= "function" then return false end
    local shown = frame:IsVisible()
    return NS.Readable(shown) and shown == true
end

local methods = {"RegisterCallback", "UnregisterCallback", "GetRows", "IsActive"}
local function host()
    local api = _G.FlareUI_QuestTrackerAPI
    if not object(api) or not NS.Integer(api.version, 1, 1) then return end
    for _, key in ipairs(methods) do
        if not NS.Readable(api[key]) or type(api[key]) ~= "function" then return end
    end
    return api
end

function Tracker.IsAvailable()
    local ok, api = pcall(host)
    return ok and api ~= nil
end

local function stop(state)
    if state and state.drag then
        state.drag = nil
        driver:SetScript("OnUpdate", nil)
    end
end

local function sync(state)
    if state == active and not state.combat and not InCombatLockdown() then
        state.ctx.SyncRows()
    end
end

-- Native moves have no per-position event. The sampler belongs to just
-- this gesture and activation, including when a release happens off-frame.
local function startDrag(frame)
    local state = active
    if not state or frame ~= state.holder or state.combat or InCombatLockdown() then return end
    local function step()
        if active ~= state or state.drag ~= step then return end
        if InCombatLockdown() or not visible(frame)
            or (IsMouseButtonDown and not IsMouseButtonDown()) then stop(state) end
        sync(state)
    end
    state.drag = step
    driver:SetScript("OnUpdate", step)
    sync(state)
end

local function stopDrag(frame)
    if active and active.holder == frame then
        stop(active)
        sync(active)
    end
end

local function events(state)
    driver = driver or CreateFrame("Frame", nil, UIParent)
    driver:SetScript("OnEvent", function() sync(state) end)
    driver:RegisterEvent("UI_SCALE_CHANGED")
    driver:RegisterEvent("DISPLAY_SIZE_CHANGED")
end

local function changed(frame)
    if active and active.watching[frame] then sync(active) end
end

local function scroll(view, value)
    local state = active
    if not state or not state.watching[view] or state.combat or InCombatLockdown() then return end
    state.scrolling, state.offset = view, value
    sync(state)
    state.offset = nil
end

-- FlareUI explicitly reserves its title lines for reading only. Observe
-- the tracker and its scroll frame, never the line or an item button.
local function watch(state, frame, kind)
    if not object(frame) or frame == UIParent then return end
    state.watching[frame] = true
    if installed[frame] then return end
    installed[frame] = true
    if type(frame.HookScript) == "function" then
        frame:HookScript("OnHide", kind == "holder" and stopDrag or changed)
        frame:HookScript("OnShow", changed)
        frame:HookScript("OnSizeChanged", changed)
        if kind == "view" then frame:HookScript("OnVerticalScroll", scroll) end
    end
    local function hook(name, fn)
        if type(hooksecurefunc) == "function" and type(frame[name]) == "function" then
            hooksecurefunc(frame, name, fn or changed)
        end
    end
    hook("SetPoint")
    hook("SetScale")
    if kind == "holder" then
        hook("StartMoving", startDrag)
        hook("StartSizing", startDrag)
        hook("StopMovingOrSizing", stopDrag)
    elseif kind == "view" then
        hook("SetScrollChild")
    end
end

-- A scroll event may arrive before the child frame reflects the offset.
-- Subtract movement already present in the measured coordinates.
local function bounds(state, view, child)
    if not visible(view) or not visible(child) or view:GetScrollChild() ~= child then return end
    local scale = NS.Scale(view)
    local top, bottom = view:GetTop(), view:GetBottom()
    if not scale or not NS.Number(top) or not NS.Number(bottom) or top <= bottom then return end
    local shift = 0
    if view.GetVerticalScroll then
        local offset = view:GetVerticalScroll()
        if state.scrolling == view and NS.Number(state.offset) then offset = state.offset end
        if not NS.Number(offset) then return end
        -- A resize can change the clip without moving the child. Only
        -- compensate for scrolling, including a reversal back to zero.
        if offset ~= 0 or state.scrolling == view then
            local childTop, childScale = child:GetTop(), NS.Scale(child)
            if not NS.Number(childTop) or not childScale then return end
            shift = (top + offset) * scale - childTop * childScale
            if math.abs(shift) <= EPSILON then state.scrolling = nil end
        end
    end
    return {top=top * scale, bottom=bottom * scale, shift=shift, child=child}
end

local function detach(state)
    stop(state)
    local api, owner = state.api, state.owner
    state.api, state.owner, state.holder, state.slots = nil, nil, nil, nil
    state.watching, state.origins = {}, {}
    if api then pcall(api.UnregisterCallback, api, owner) end
end

local function attach(state, api)
    local owner = {}
    local function onRows()
        local current = active
        if not current or current.owner ~= owner or host() ~= api then return end
        -- The host reuses its array. Sample the newly placed rows immediately.
        current.origins = {}
        sync(current)
    end
    local ok, result = pcall(api.RegisterCallback, api, owner, onRows)
    if not ok or not NS.Readable(result) or result == false or active ~= state then
        pcall(api.UnregisterCallback, api, owner)
        return false
    end
    state.api, state.owner = api, owner
    return true
end

function Tracker.OnEnable(ctx)
    local api = host()
    if not api or InCombatLockdown() or type(ctx.HasTarget) ~= "function" then return false end
    local state = {ctx=ctx, watching={}, origins={}}
    active = state
    if not attach(state, api) then active = nil; return false end
    events(state)
    return true
end

function Tracker.OnDisable()
    local state = active
    active = nil
    if state then detach(state) end
    if driver then
        driver:UnregisterAllEvents()
        driver:SetScript("OnEvent", nil)
    end
end

function Tracker.OnCombatStart()
    if active then
        active.combat, active.slots, active.scrolling = true, nil, nil
        stop(active)
    end
end

function Tracker.OnCombatEnd()
    if active then active.combat = nil end
end

function Tracker.OnTargetsChanged()
    if active then active.slots = nil end
end

-- v1 publishes the corner in UIParent units with the item gap included.
-- The two axes below move that corner to the center of the square.
local points = {
    TOPRIGHT={-1,-1}, TOPLEFT={1,-1}, TOP={0,-1}, RIGHT={-1,0}, CENTER={0,0},
    LEFT={1,0}, BOTTOMRIGHT={-1,1}, BOTTOMLEFT={1,1}, BOTTOM={0,1},
}

local function viewport(state, line, areas)
    local child = line.GetParent and line:GetParent()
    if not object(child) or child == UIParent or not child.GetParent then return end
    local view = child:GetParent()
    if not object(view) or not view.GetScrollChild then return end
    if state.holder and view.GetParent and view:GetParent() ~= state.holder then return false end
    if areas[view] == nil then
        if areas.observe then watch(state, view, "view") end
        areas[view] = bounds(state, view, child) or false
    end
    local area = areas[view]
    return area and area.child == child and area or false
end

-- GetRows holds the last placement while Edit Mode drags the holder.
-- Follow only the subsequent displacement, preserving the host's chosen
-- side, item spacing and scale. The next placement resets the reference.
local function position(state, row, index, signs, areas)
    local line, holder = row.line, state.holder
    local left, top, area, level
    if holder then
        local edge = signs[1] < 0 and holder.GetLeft or holder.GetRight
        if edge then
            local x, scale = edge(holder), NS.Scale(holder)
            if not NS.Number(x) or not scale then return end
            left = x * scale
        end
    end
    if line ~= nil then
        if not object(line) then return end
        area = viewport(state, line, areas)
        if area == false or (holder and not area) then return end
        if not visible(line) or not NS.Readable(line.questID) or not NS.Readable(line.kind) then return end
        if line.kind ~= nil and line.kind ~= "title" then return end
        if (line.kind or line.questID ~= nil) and line.questID ~= row.questID then return end
        if line.GetFrameLevel then level = line:GetFrameLevel() end
        if line.GetTop then
            local y, scale = line:GetTop(), NS.Scale(line)
            if not NS.Number(y) or not scale then return end
            top = y * scale
        end
        if not holder and line.GetLeft then
            local x, scale = line:GetLeft(), NS.Scale(line)
            if not NS.Number(x) or not scale then return end
            left = x * scale
        end
    elseif holder then return end
    if not NS.Readable(level) then return end
    if level == nil then level = 3 end
    if not NS.Integer(level, 0, 10000) then return end

    local x, y = row.x, row.y
    local ref = state.origins[index]
    if ref and ref.line == line and ref.id == row.questID and ref.point == row.point
        and ref.x == x and ref.y == y then
        if left and ref.left then x = x + (left - ref.left) end
        if top and ref.top then y = y + (top - ref.top) end
    elseif areas.observe then
        state.origins[index] = {line=line, id=row.questID, point=row.point, x=x, y=y, left=left, top=top}
    end
    local half = row.size / 2
    x, y = x + signs[1] * half, y + signs[2] * half
    if area then
        y = y + area.shift
        if y - half < area.bottom - EPSILON then return end
        if y + half > area.top + EPSILON then
            -- FlareUI anchors two units above a title, including a flush
            -- first title. Fit it to the edge only if that title is in view.
            if not top or top + area.shift > area.top + EPSILON
                or y + half > area.top + 2 + EPSILON then return end
            y = area.top - half
        end
    end
    if not NS.InBounds(x, y, row.size) then return end
    return {rowId="flareui:" .. index, questID=row.questID, x=x, y=y,
        size=row.size, level=level, strata="MEDIUM"}
end

local function measure(state, row, index, areas)
    if not object(row) or not NS.Integer(row.questID) or not NS.Readable(row.line)
        or not NS.Number(row.x) or not NS.Number(row.y) or not NS.Number(row.size)
        or row.size < 8 or row.size > 64 or not NS.Readable(row.point) then return end
    local signs = points[row.point]
    if signs and state.ctx.HasTarget(row.questID, false) then
        return position(state, row, index, signs, areas)
    end
end

local function showing(state)
    local shown = state.api:IsActive()
    return NS.Readable(shown) and shown == true and (not state.holder or visible(state.holder))
end

function Tracker.GetRows()
    local state = active
    if not state or state.combat or InCombatLockdown() then return {} end
    state.slots = nil
    local api = host()
    if api ~= state.api then
        detach(state)
        if api and not attach(state, api) then error("FlareUI registration failed") end
    end
    if not api then return {} end
    local holder = _G.FlareUI_ObjectiveTracker
    if not NS.Readable(holder) then return {} end
    if holder ~= state.holder then
        stop(state)
        state.holder, state.origins = holder, {}
    end
    state.watching = {}
    watch(state, holder, "holder")
    if not showing(state) then stop(state); return {} end
    local source = api:GetRows()
    if not object(source) then error("Invalid FlareUI rows") end
    local slots, rows, areas = {}, {}, {observe=true}
    for i, raw in ipairs(source) do
        local row = measure(state, raw, i, areas)
        if row then
            rows[#rows + 1] = row
            slots[row.rowId] = {index=i, line=raw.line, point=raw.point, questID=row.questID,
                x=row.x, y=row.y, level=row.level, size=row.size, strata=row.strata}
            if #rows == 32 then break end
        end
    end
    if state ~= active or state.api ~= api then return {} end
    state.slots = slots
    return rows
end

local function same(a, b)
    return b ~= nil and a.questID == b.questID and a.level == b.level
        and a.strata == b.strata and a.size == b.size
        and math.abs(a.x - b.x) <= EPSILON and math.abs(a.y - b.y) <= EPSILON
end

local function current(rowId, questID)
    local state = active
    if not state or state.combat or InCombatLockdown() or not state.slots
        or host() ~= state.api or _G.FlareUI_ObjectiveTracker ~= state.holder then return false end
    local slot = state.slots[rowId]
    if not slot or slot.questID ~= questID or not showing(state) then return false end
    local source = state.api:GetRows()
    if not object(source) then return false end
    local raw = source[slot.index]
    local row = measure(state, raw, slot.index, {})
    return same(slot, row) and raw.line == slot.line and raw.point == slot.point
end

function Tracker.IsCurrent(rowId, questID)
    if not NS.Readable(rowId) or not NS.Integer(questID) then return false end
    local ok, result = pcall(current, rowId, questID)
    return ok and result == true
end
