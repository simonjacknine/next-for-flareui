"""FlareUI 7.0.17 tracker API v1 and its read-only title frames."""
from pathlib import Path

import pytest
from lupa.lua51 import LuaRuntime

ROOT = Path(__file__).resolve().parents[1]

CLIENT_LUA = """
NS, calls, rows, blocked = {}, 0, {}, {}
combat, held = false, false
secret = setmetatable({}, {__index=function() error("secret read") end})
function issecretvalue(v) return rawequal(v, secret) or v == 999 end
function InCombatLockdown() return combat end
function IsMouseButtonDown() return held end
function hooksecurefunc(obj, name, cb)
    assert(not obj.readOnly and not combat)
    local f = assert(obj[name])
    obj[name] = function(...) f(...); cb(...) end
end
function CreateFrame(kind, name, parent, template)
    assert(kind=="Frame" and not template and not combat)
    driver = {events={}}
    function driver:SetScript(event, fn) self[event] = fn end
    function driver:RegisterEvent(event) self.events[event] = true end
    function driver:UnregisterAllEvents() self.events = {} end
    return driver
end
function frame(parent)
    local f = {parent=parent, hooks={}, scale=1, level=4, height=22, top=400, left=120}
    function f:GetParent() return self.parent end
    function f:IsVisible() return not self.hidden and (not self.parent or self.parent:IsVisible()) end
    function f:GetFrameLevel() return self.level end
    function f:GetFrameStrata() return "HIGH" end
    function f:GetEffectiveScale() return self.scale end
    function f:GetHeight() return self.height end
    function f:GetTop() return self.top end
    function f:GetBottom() return self.top - self.height end
    function f:GetLeft() return self.left end
    function f:GetRight() return self.left + 300 end
    function f:GetCenter() return self.x, self.y end
    function f:SetPoint() end
    function f:SetScale(scale) self.scale = scale end
    function f:StartMoving() end
    function f:StartSizing() end
    function f:StopMovingOrSizing() end
    function f:HookScript(name, fn)
        assert(not self.readOnly and not combat and not self.hooks[name])
        self.hooks[name] = fn
    end
    function f:fire(name, ...)
        if self.hooks[name] then self.hooks[name](self, ...) end
    end
    function f:hide() self.hidden = true; self:fire("OnHide") end
    function f:show() self.hidden = false; self:fire("OnShow") end
    return f
end
UIParent = frame()
UIParent.height = 800
function UIParent:GetWidth() return 1000 end
function layout()
    holder = frame(UIParent)
    holder.height = 200
    view = frame(holder)
    view.offset, view.height = 0, 100
    child = frame(view)
    view.child = child
    function view:GetScrollChild() return self.child end
    function view:GetVerticalScroll() return self.offset end
    function view:SetScrollChild(c) self.child = c end
    line = frame(child)
end
function sync()
    assert(not combat)
    calls = calls + 1
    rows = T.GetRows()
    return true
end
ctx = {SyncRows=sync,
    HasTarget=function(id, turnIn)
        assert(turnIn == false and not issecretvalue(id))
        return not blocked[id]
    end}
function start()
    assert(T.IsAvailable() == true)
    assert(T.OnEnable(ctx) == true)
    sync()
end
"""

HOST_LUA = """
function install()
    layout()
    FlareUI_ObjectiveTracker = holder
    holder.left = 178
    line.kind, line.questID, line.top, line.readOnly = "title", 17, 348, true
    raw = {{questID=17, line=line, point="TOPRIGHT", x=175, y=350, size=22, hasItem=false}}
    api = {version=1, active=true}
    FlareUI_QuestTrackerAPI = api
    function api:IsActive() return self.active end
    function api:GetRows() assert(self == api and not combat); return raw end
    function api:RegisterCallback(owner, fn)
        assert(not self.owner and type(fn) == "function" and not combat)
        self.owner, self.notify = owner, fn
    end
    function api:UnregisterCallback(owner)
        assert(owner == self.owner)
        self.owner, self.notify = nil, nil
    end
end
"""

@pytest.fixture
def lua():
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(CLIENT_LUA)
    lua.execute('setmetatable(_G, {__index=function(_, k) assert(k ~= "FlareUI_QuestTrackerAPI", "early host access") end})')
    for file in ("Common.lua", "Adapter.lua"):
        lua.execute('assert(loadstring(...))("NextFlareUI", NS)', (ROOT / file).read_text(), file)
    lua.execute("setmetatable(_G, nil); T = NS.Tracker")
    lua.execute(HOST_LUA)
    return lua


def test_api_is_optional_and_registers_only_on_enable(lua):
    lua.execute("""
        assert(T.IsAvailable() == false and T.OnEnable(ctx) == false)
        install()
        api.version = 2
        assert(T.IsAvailable() == false)
        api.version = 1
        assert(T.IsAvailable() == true and not api.owner)
        start()
        local id = rows[1].rowId
        assert(#rows == 1 and rows[1].questID == 17 and T.IsCurrent(id, 17) == true)
        assert(rows[1].x == 164 and rows[1].y == 339 and rows[1].size == 22)
        assert(rows[1].level == 4 and rows[1].strata == "MEDIUM")
        assert(not rows[1].line and not rows[1].point and not rows[1].hasItem)
        rows[1].x = 0
        assert(T.IsCurrent(id, 17) and T.GetRows()[1].x == 164 and raw[1].x == 175)
        local old = api.notify
        T.OnDisable()
        assert(not api.owner and #T.GetRows() == 0 and not T.IsCurrent(id, 17))
        start()
        local before = calls
        old({})
        assert(calls == before)
    """)


@pytest.mark.parametrize("failure", ["error('failure')", "return false"])
def test_failed_registration_releases_owner_and_disarms_callback(lua, failure):
    lua.execute("install(); function api:RegisterCallback(owner,fn) self.owner=owner; old=fn; " + failure + " end")
    lua.execute("""
        assert(T.OnEnable(ctx) == false and not api.owner)
        old(raw)
        assert(calls == 0 and #T.GetRows() == 0)
    """)


def test_api_replacement_and_combat_discard_stale_placements(lua):
    lua.execute("""
        install()
        start()
        local old, callback, oldHolder, id = api, api.notify, holder, rows[1].rowId
        install()
        assert(not T.IsCurrent(id, 17))
        sync()
        assert(not old.owner and api.owner)
        local before = calls
        callback({})
        oldHolder:SetPoint()
        assert(calls == before)
        held = true
        holder:StartMoving()
        local stale = driver.OnUpdate
        combat = true
        T.OnCombatStart()
        assert(not driver.OnUpdate and not T.IsCurrent(id, 17))
        line.questID, raw[1].questID = 22, 22
        before = calls
        api.notify(raw)
        holder:SetPoint()
        assert(calls == before)
        combat = false
        T.OnCombatEnd()
        sync()
        assert(rows[1].questID == 22 and not T.IsCurrent(id, 17))
        before = calls
        stale()
        assert(calls == before)
    """)


def test_reused_list_recycling_visibility_and_eligibility(lua):
    lua.execute("""
        install()
        start()
        local id = rows[1].rowId
        line.questID = 42
        assert(not T.IsCurrent(id, 17))
        raw[1].questID = 42
        raw[1].point, raw[1].x, raw[1].hasItem = "TOPLEFT", 506, true
        api.notify(raw)
        assert(rows[1].questID == 42 and rows[1].x == 517 and rows[1].y == 339)
        assert(not T.IsCurrent(id, 17) and T.IsCurrent(rows[1].rowId, 42))
        line.hidden = true
        assert(not T.IsCurrent(rows[1].rowId, 42))
        api.notify(raw)
        assert(#rows == 0)
        line.hidden = false
        blocked[42] = true
        T.OnTargetsChanged(); sync()
        assert(#rows == 0)
        blocked[42] = false
        T.OnTargetsChanged(); sync()
        assert(rows[1].questID == 42)
        holder:hide(); assert(#rows == 0)
        holder:show(); assert(#rows == 1)
        api.active = false
        api.notify(raw); assert(#rows == 0)
        api.active = true
        raw[1] = nil
        api.notify(raw); assert(#rows == 0)
    """)


def test_drag_follows_holder_and_line_between_placements_without_row_hooks(lua):
    lua.execute("""
        install()
        start()
        local id = rows[1].rowId
        held = true
        holder:StartMoving()
        holder.left, line.top = 191, 359
        assert(not T.IsCurrent(id, 17))
        driver:OnUpdate()
        assert(rows[1].x == 177 and rows[1].y == 350)
        holder.left, line.top = 210, 363
        driver:OnUpdate()
        assert(rows[1].x == 196 and rows[1].y == 354)
        holder:StopMovingOrSizing()
        assert(not driver.OnUpdate)
        raw[1].x, raw[1].y = 207, 365
        api.notify(raw)
        assert(rows[1].x == 196 and rows[1].y == 354)
        holder:StartSizing()
        holder:hide()
        assert(not driver.OnUpdate and #rows == 0)
    """)


def test_scroll_and_scale_keep_api_units_and_clip_to_view_and_screen(lua):
    lua.execute("""
        install()
        start()
        local id = rows[1].rowId
        view.offset = 15
        view:fire("OnVerticalScroll", 15)
        assert(rows[1].y == 354 and T.IsCurrent(id, 17))
        child.top, line.top, raw[1].y = 415, 363, 365
        api.notify(raw)
        assert(rows[1].y == 354)
        view.offset, child.top = 0, 400
        line.top, raw[1].y = 300, 302
        api.notify(raw); assert(#rows == 0)
        line.top, raw[1].y = 407, 409
        api.notify(raw); assert(#rows == 0)
        line.top, raw[1].y = 348, 350
        api.notify(raw)
        view:SetScale(0.75)
        assert(#rows == 0)
        view:SetScale(1)
        assert(#rows == 1)
        raw[1].x = 14
        api.notify(raw); assert(#rows == 0)
        raw[1].x, raw[1].point = 987, "TOPLEFT"
        api.notify(raw); assert(#rows == 0)
        raw[1].point, raw[1].x = "TOPRIGHT", 175
        api.notify(raw)
        view:SetScrollChild(frame(view))
        assert(#rows == 0 and not T.IsCurrent(id, 17))
    """)


def test_invalid_fields_are_filtered_before_32_row_limit(lua):
    lua.execute("""
        install()
        start()
        for _, pair in ipairs({
            {"x", 0/0}, {"y", math.huge}, {"size", 7}, {"size", 65}, {"questID", 1.5},
            {"point", "bogus"}, {"x", secret}, {"size", secret}, {"questID", 999}, {"line", secret},
        }) do
            local field, bad = unpack(pair)
            local old = raw[1][field]
            raw[1][field] = bad
            api.notify(raw)
            assert(#rows == 0, field)
            raw[1][field] = old
        end
        raw[1] = secret
        for i=2,36 do
            local title = frame(child)
            title.questID, title.kind, title.readOnly, title.top = i, "title", true, 348
            raw[i] = {point="TOPLEFT", x=500, y=350, size=22, questID=i, line=title}
        end
        api.notify(raw)
        assert(#rows == 32 and rows[1].questID == 2 and rows[32].questID == 33)
        local seen = {}
        for _, row in ipairs(rows) do
            assert(not seen[row.rowId])
            seen[row.rowId] = true
        end
    """)


def test_failed_host_read_cannot_authorize_previous_row(lua):
    lua.execute("""
        install()
        start()
        local id = rows[1].rowId
        api.GetRows = function() error("tracker failed") end
        assert(not pcall(T.GetRows))
        assert(T.IsCurrent(id, 17) == false)
    """)


def test_view_hide_and_show_restore_rows_without_a_new_placement(lua):
    lua.execute("""
        install()
        start()
        view:hide()
        assert(#rows == 0)
        view:show()
        assert(#rows == 1)
        line.top, raw[1].y = 400, 402
        api.notify(raw)
        assert(rows[1].y == 389)
        line.top, raw[1].y = 401, 403
        api.notify(raw)
        assert(#rows == 0)
    """)


def test_flat_row_position_is_checked_before_click_even_if_callback_has_not_fired(lua):
    lua.execute("""
        install()
        FlareUI_ObjectiveTracker = nil
        line.parent = UIParent
        start()
        local id = rows[1].rowId
        line.left = 111
        assert(T.IsCurrent(id, 17) == false)
        raw[1].x = 166
        api.notify(raw)
        assert(rows[1].x == 155 and T.IsCurrent(id, 17) == true)
    """)
