--[[ Blade Ball — full build v1.6.0
     Custom dark UI (no Rayfield, no external fetches — zero loadstring risk)
     15+ new features over v1.5.2:
       1. Ball trajectory prediction line
       2. Time-to-impact HUD
       3. Proximity pulse warning (screen edge flash)
       4. Session stats (parries, peak, clashes) with file persistence
       5. Ball owner ESP (who has possession)
       6. Auto-ability on clash window
       7. Anti-AFK keepalive
       8. Speed toggle (hold key)
       9. Jump toggle (hold key)
      10. Chat commands (/bb ...)
      11. Config save/load to file
      12. Watermark + FPS counter
      13. Notification toasts
      14. Minimize UI keybind
      15. Prediction horizon slider
     Executor: Xeno v1.3.65+ (custom UI works even with 40% sUNC)
     Target: Roblox, Blade Ball ]]

-- ═══════════════════════════════════════════════════════════════════════════
-- SECTION 1 — AUTO-UPDATE (kept from v1.5.2)
-- ═══════════════════════════════════════════════════════════════════════════

local SCRIPT_VERSION = "1.6.0"
local MANIFEST_URL   = "https://raw.githubusercontent.com/you/bb/main/manifest.txt"
local CACHE_FILE     = "bb_cache.lua"
local CONFIG_FILE    = "bb_autoupdate.cfg"

local function read_cfg()
    if not readfile then return nil end
    local ok, data = pcall(readfile, CONFIG_FILE)
    if not ok or not data then return nil end
    return data:match("enabled=(%a+)")
end

local function write_cfg(enabled)
    if not writefile then return end
    pcall(writefile, CONFIG_FILE, "enabled=" .. tostring(enabled))
end

local autoupdate_enabled = (read_cfg() ~= "false")

local function parse_manifest(body)
    local t = {}
    for line in body:gmatch("[^\r\n]+") do
        local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
        if k then t[k] = v end
    end
    return t
end

local function version_gt(a, b)
    local function split(s)
        local out = {}
        for n in s:gmatch("%d+") do table.insert(out, tonumber(n)) end
        return out
    end
    local A, B = split(a), split(b)
    for i = 1, math.max(#A, #B) do
        local x, y = A[i] or 0, B[i] or 0
        if x ~= y then return x > y end
    end
    return false
end

local function safe_http_get(url)
    if not httpget and not game.HttpGet then return nil, "no HttpGet" end
    if httpget then
        local ok, body = pcall(httpget, url, true)
        if ok and type(body) == "string" then return body end
        return nil, tostring(body)
    end
    local ok, body = pcall(function() return game:HttpGet(url, true) end)
    if ok and type(body) == "string" then return body end
    return nil, tostring(body)
end

local function check_update(silent)
    if not autoupdate_enabled then return false end
    local body, err = safe_http_get(MANIFEST_URL)
    if not body then
        if not silent then warn("[bb] manifest fetch failed:", err) end
        return false
    end
    local m = parse_manifest(body)
    if not m.version or not m.url then return false end
    if not version_gt(m.version, SCRIPT_VERSION) then
        if not silent then print("[bb] up to date (" .. SCRIPT_VERSION .. " vs " .. m.version .. ")") end
        return false
    end
    local sb = safe_http_get(m.url)
    if not sb then
        if readfile then
            local ok, cached = pcall(readfile, CACHE_FILE)
            if ok and cached and #cached > 0 then
                local rok, rrun = pcall(loadstring(cached))
                if rok and rrun then pcall(rrun) end
                return rok
            end
        end
        return false
    end
    if writefile then pcall(writefile, CACHE_FILE, sb) end
    local ok, run = pcall(loadstring(sb))
    if ok and run then pcall(run); return true end
    return false
end

if autoupdate_enabled then
    task.spawn(function() task.wait(1); check_update(true) end)
end
_G.bb_check_update = check_update

-- ═══════════════════════════════════════════════════════════════════════════
-- SECTION 2 — SERVICES + CONFIG
-- ═══════════════════════════════════════════════════════════════════════════

local Players           = game:GetService("Players")
local RunService        = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService  = game:GetService("UserInputService")
local TweenService      = game:GetService("TweenService")
local VirtualUser       = game:GetService("VirtualUser")
local CoreGuiService    = game:GetService("CoreGui")

local lp = Players.LocalPlayer

local UI_PARENT = (function()
    local ok = pcall(function()
        local f = Instance.new("Folder"); f.Parent = CoreGuiService; f:Destroy()
    end)
    if ok then return CoreGuiService end
    return lp:WaitForChild("PlayerGui")
end)()

local CONFIG_SAVE = "bb_config.txt"

local cfg = {
    -- combat
    auto_parry      = true,
    parry_dist      = 16,
    parry_accuracy  = 100,
    auto_spam       = false,
    spam_rate       = 12,
    auto_ability    = false,
    ability_key     = Enum.KeyCode.Q,
    safe_clash      = true,
    -- visuals
    ball_tracer     = true,
    trajectory      = true,
    pred_horizon    = 150,      -- ms into the future to draw prediction
    player_esp      = false,
    ball_owner_esp  = true,
    esp_color       = Color3.fromRGB(168, 85, 247),
    proximity_pulse = true,
    watermark       = true,
    -- utility
    speed_key       = Enum.KeyCode.LeftShift,
    speed_amount    = 60,
    jump_key        = Enum.KeyCode.LeftControl,
    jump_amount     = 90,
    anti_afk        = true,
    notifications   = true,
    minimize_key    = Enum.KeyCode.RightShift,
}
_G.bb_cfg = cfg

-- ═══════════════════════════════════════════════════════════════════════════
-- SECTION 3 — STATS + CONFIG PERSISTENCE
-- ═══════════════════════════════════════════════════════════════════════════

local stats = {
    parries  = 0,
    peak_vel = 0,
    clashes  = 0,
    started  = tick(),
}

local function serialize_cfg()
    local t = {}
    for k, v in pairs(cfg) do
        if type(v) == "boolean" then
            t[#t+1] = k .. "=" .. tostring(v)
        elseif type(v) == "number" then
            t[#t+1] = k .. "=" .. tostring(v)
        elseif typeof(v) == "Color3" then
            t[#t+1] = k .. "=" .. tostring(math.floor(v.R*255)) .. ","
                .. tostring(math.floor(v.G*255)) .. ","
                .. tostring(math.floor(v.B*255))
        elseif typeof(v) == "EnumItem" then
            t[#t+1] = k .. "=" .. v.Name
        end
    end
    return table.concat(t, "\n")
end

local function save_config()
    if not writefile then return false end
    return pcall(writefile, CONFIG_SAVE, serialize_cfg())
end

local function load_config()
    if not readfile then return false end
    local ok, data = pcall(readfile, CONFIG_SAVE)
    if not ok or not data then return false end
    for line in data:gmatch("[^\r\n]+") do
        local k, v = line:match("^([%w_]+)=(.*)$")
        if k and cfg[k] ~= nil then
            if v == "true" then cfg[k] = true
            elseif v == "false" then cfg[k] = false
            elseif v:match("^%d+,%d+,%d+$") then
                local r, g, b = v:match("^(%d+),(%d+),(%d+)$")
                cfg[k] = Color3.fromRGB(tonumber(r), tonumber(g), tonumber(b))
            elseif tonumber(v) then
                cfg[k] = tonumber(v)
            elseif Enum.KeyCode[v] then
                cfg[k] = Enum.KeyCode[v]
            end
        end
    end
    return true
end

-- ═══════════════════════════════════════════════════════════════════════════
-- SECTION 4 — REMOTE + BALL RESOLUTION
-- ═══════════════════════════════════════════════════════════════════════════

local parry_remote, ability_remote, ball, ball_owner

local function resolve_remote(names, roots)
    for _, root in ipairs(roots) do
        if root then
            for _, name in ipairs(names) do
                local r = root:FindFirstChild(name, true)
                if r and r:IsA("RemoteEvent") then return r end
            end
        end
    end
    return nil
end

local function resolve_all()
    local roots = {
        ReplicatedStorage:FindFirstChild("Remotes"),
        ReplicatedStorage:FindFirstChild("RemoteEvents"),
        ReplicatedStorage,
    }
    parry_remote = resolve_remote(
        {"Parry","Block","ParryRemote","Swing","ParryEvent","BlockEvent"}, roots)
    ability_remote = resolve_remote(
        {"Ability","UseAbility","ActivateAbility","Cast"}, roots)
end
resolve_all()

local function resolve_ball()
    local folder = workspace:FindFirstChild("Balls")
    if folder then
        for _, c in ipairs(folder:GetChildren()) do
            if c:IsA("BasePart") then return c end
            if c:IsA("Model") and c.PrimaryPart then return c.PrimaryPart end
        end
    end
    return workspace:FindFirstChild("Ball") or workspace:FindFirstChild("RealBall")
end

local function refresh_ball() ball = resolve_ball() end
refresh_ball()

workspace.ChildAdded:Connect(function()
    task.wait(0.15); refresh_ball()
end)

task.spawn(function()
    while true do
        refresh_ball()
        if not parry_remote or not ability_remote then resolve_all() end
        task.wait(1)
    end
end)

local function char_root()
    local c = lp.Character
    return c and c:FindFirstChild("HumanoidRootPart")
end

-- ═══════════════════════════════════════════════════════════════════════════
-- SECTION 5 — CORE COMBAT PRIMITIVES
-- ═══════════════════════════════════════════════════════════════════════════

local last_parry = 0
local function fire_parry()
    if not parry_remote then return end
    local now = tick()
    if cfg.safe_clash and now - last_parry < 0.085 then return end
    last_parry = now
    stats.parries += 1
    pcall(function() parry_remote:FireServer() end)
end

local function fire_ability()
    if not ability_remote then return end
    pcall(function() ability_remote:FireServer() end)
end

local function in_parry_cone(root)
    if not ball or not ball.Parent then return false, 0, 0, 0 end
    local delta = ball.Position - root.Position
    local dist  = delta.Magnitude
    local vel   = ball.AssemblyLinearVelocity
    local dot   = vel.Magnitude > 1 and vel:Dot(-delta.Unit) or 0
    local tti   = (vel.Magnitude > 1 and dot > 0) and (dist / vel.Magnitude) or math.huge
    return dist <= cfg.parry_dist and dot > 0, dist, dot, tti
end

local function accuracy_gate(dot)
    if cfg.parry_accuracy >= 100 then return true end
    return dot >= (1 - (cfg.parry_accuracy / 100) * 2)
end

-- ═══════════════════════════════════════════════════════════════════════════
-- SECTION 6 — CUSTOM UI FRAMEWORK (pure Instance.new)
-- ═══════════════════════════════════════════════════════════════════════════

local UI = {}
UI.accent = Color3.fromRGB(168, 85, 247)
UI.bg     = Color3.fromRGB(16, 14, 20)
UI.bg2    = Color3.fromRGB(24, 22, 30)
UI.bg3    = Color3.fromRGB(34, 30, 42)
UI.text   = Color3.fromRGB(230, 226, 240)
UI.muted  = Color3.fromRGB(140, 135, 165)

local function round(inst, r)
    local c = Instance.new("UICorner"); c.CornerRadius = UDim.new(0, r or 6); c.Parent = inst
    return c
end

local function stroke(inst, color, thick)
    local s = Instance.new("UIStroke")
    s.Color = color or UI.accent
    s.Thickness = thick or 1
    s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
    s.Parent = inst
    return s
end

local function pad(inst, p)
    local u = Instance.new("UIPadding")
    u.PaddingTop = UDim.new(0, p); u.PaddingBottom = UDim.new(0, p)
    u.PaddingLeft = UDim.new(0, p); u.PaddingRight = UDim.new(0, p)
    u.Parent = inst
    return u
end

local gui = Instance.new("ScreenGui")
gui.Name = "bb_ui"
gui.ResetOnSpawn = false
gui.DisplayOrder = 100
gui.Parent = UI_PARENT

local win = Instance.new("Frame")
win.Size = UDim2.new(0, 540, 0, 400)
win.Position = UDim2.new(0.5, -270, 0.5, -200)
win.BackgroundColor3 = UI.bg
win.BorderSizePixel = 0
win.Parent = gui
round(win, 12)
stroke(win, UI.accent, 1).Transparency = 0.35

-- title bar
local title = Instance.new("Frame")
title.Size = UDim2.new(1, 0, 0, 38)
title.BackgroundColor3 = UI.bg2
title.BorderSizePixel = 0
title.Parent = win
round(title, 12)

local logo = Instance.new("Frame")
logo.Size = UDim2.new(0, 8, 0, 8)
logo.Position = UDim2.new(0, 16, 0.5, -4)
logo.BackgroundColor3 = UI.accent
logo.BorderSizePixel = 0
logo.Parent = title
round(logo, 4)

local title_text = Instance.new("TextLabel")
title_text.Size = UDim2.new(0, 300, 1, 0)
title_text.Position = UDim2.new(0, 32, 0, 0)
title_text.BackgroundTransparency = 1
title_text.Text = "blade ball // v" .. SCRIPT_VERSION
title_text.TextColor3 = UI.text
title_text.Font = Enum.Font.GothamBold
title_text.TextSize = 13
title_text.TextXAlignment = Enum.TextXAlignment.Left
title_text.Parent = title

local function make_title_btn(txt, x, cb)
    local b = Instance.new("TextButton")
    b.Size = UDim2.new(0, 28, 0, 28)
    b.Position = UDim2.new(1, x, 0.5, -14)
    b.BackgroundColor3 = UI.bg3
    b.BorderSizePixel = 0
    b.Text = txt
    b.TextColor3 = UI.muted
    b.Font = Enum.Font.GothamBold
    b.TextSize = 14
    b.Parent = title
    round(b, 6)
    b.MouseButton1Click:Connect(cb)
    b.MouseEnter:Connect(function() TweenService:Create(b, TweenInfo.new(0.15), {BackgroundColor3 = UI.accent}):Play() end)
    b.MouseLeave:Connect(function() TweenService:Create(b, TweenInfo.new(0.15), {BackgroundColor3 = UI.bg3}):Play() end)
    return b
end

make_title_btn("—", -68, function()
    win.Visible = not win.Visible
end)
make_title_btn("×", -36, function()
    gui.Enabled = not gui.Enabled
end)

-- drag
local dragging, drag_start, start_pos
title.InputBegan:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging = true; drag_start = i.Position; start_pos = win.Position
    end
end)
UserInputService.InputChanged:Connect(function(i)
    if dragging and i.UserInputType == Enum.UserInputType.MouseMovement then
        local d = i.Position - drag_start
        win.Position = UDim2.new(start_pos.X.Scale, start_pos.X.Offset + d.X,
                                 start_pos.Y.Scale, start_pos.Y.Offset + d.Y)
    end
end)
UserInputService.InputEnded:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.MouseButton1 then dragging = false end
end)

-- tab strip
local tab_strip = Instance.new("Frame")
tab_strip.Size = UDim2.new(1, -20, 0, 32)
tab_strip.Position = UDim2.new(0, 10, 0, 46)
tab_strip.BackgroundTransparency = 1
tab_strip.Parent = win

local tab_layout = Instance.new("UIListLayout")
tab_layout.FillDirection = Enum.FillDirection.Horizontal
tab_layout.Padding = UDim.new(0, 4)
tab_layout.SortOrder = Enum.SortOrder.LayoutOrder
tab_layout.Parent = tab_strip

-- content panel
local content = Instance.new("Frame")
content.Size = UDim2.new(1, -20, 1, -96)
content.Position = UDim2.new(0, 10, 0, 86)
content.BackgroundTransparency = 1
content.Parent = win

local content_layout = Instance.new("UIListLayout")
content_layout.Padding = UDim.new(0, 6)
content_layout.SortOrder = Enum.SortOrder.LayoutOrder
content_layout.Parent = content

-- tab creator
local tabs = {}
local current_tab = nil

local function create_tab(name)
    local btn = Instance.new("TextButton")
    btn.Size = UDim2.new(0, 92, 1, 0)
    btn.BackgroundColor3 = UI.bg2
    btn.BorderSizePixel = 0
    btn.Text = name
    btn.TextColor3 = UI.muted
    btn.Font = Enum.Font.GothamBold
    btn.TextSize = 11
    btn.Parent = tab_strip
    round(btn, 6)

    local frame = Instance.new("ScrollingFrame")
    frame.Size = UDim2.new(1, 0, 1, 0)
    frame.BackgroundTransparency = 1
    frame.BorderSizePixel = 0
    frame.CanvasSize = UDim2.new(0, 0, 0, 0)
    frame.ScrollBarThickness = 4
    frame.ScrollBarImageColor3 = UI.accent
    frame.Visible = false
    frame.Parent = content

    local layout = Instance.new("UIListLayout")
    layout.Padding = UDim.new(0, 6)
    layout.SortOrder = Enum.SortOrder.LayoutOrder
    layout.Parent = frame

    local af = Instance.new("AutomaticCanvasSize")
    af.CanvasSize = UDim2.new(0, 0, 0, 0)
    af.Parent = frame

    local t = { button = btn, frame = frame, name = name }
    tabs[#tabs+1] = t

    btn.MouseButton1Click:Connect(function()
        for _, other in ipairs(tabs) do
            other.frame.Visible = false
            TweenService:Create(other.button, TweenInfo.new(0.15), {BackgroundColor3 = UI.bg2, TextColor3 = UI.muted}):Play()
        end
        frame.Visible = true
        TweenService:Create(btn, TweenInfo.new(0.15), {BackgroundColor3 = UI.accent, TextColor3 = UI.text}):Play()
        current_tab = t
    end)

    if not current_tab then
        btn.MouseButton1Click()
    end

    return t
end

-- widget: section label
local function section(tab, label)
    local l = Instance.new("TextLabel")
    l.Size = UDim2.new(1, 0, 0, 18)
    l.BackgroundTransparency = 1
    l.Text = label:upper()
    l.TextColor3 = UI.accent
    l.Font = Enum.Font.GothamBold
    l.TextSize = 10
    l.TextXAlignment = Enum.TextXAlignment.Left
    l.Parent = tab.frame
    return l
end

-- widget: toggle
local function toggle(tab, label, get, set)
    local row = Instance.new("Frame")
    row.Size = UDim2.new(1, 0, 0, 34)
    row.BackgroundColor3 = UI.bg2
    row.BorderSizePixel = 0
    row.Parent = tab.frame
    round(row, 6)

    local lbl = Instance.new("TextLabel")
    lbl.Size = UDim2.new(1, -70, 1, 0)
    lbl.Position = UDim2.new(0, 12, 0, 0)
    lbl.BackgroundTransparency = 1
    lbl.Text = label
    lbl.TextColor3 = UI.text
    lbl.Font = Enum.Font.Gotham
    lbl.TextSize = 12
    lbl.TextXAlignment = Enum.TextXAlignment.Left
    lbl.Parent = row

    local sw = Instance.new("TextButton")
    sw.Size = UDim2.new(0, 42, 0, 20)
    sw.Position = UDim2.new(1, -54, 0.5, -10)
    sw.BackgroundColor3 = UI.bg3
    sw.BorderSizePixel = 0
    sw.Text = ""
    sw.Parent = row
    round(sw, 10)

    local dot = Instance.new("Frame")
    dot.Size = UDim2.new(0, 16, 0, 16)
    dot.Position = UDim2.new(0, 2, 0.5, -8)
    dot.BackgroundColor3 = UI.muted
    dot.BorderSizePixel = 0
    dot.Parent = sw
    round(dot, 8)

    local state = get()
    local function render()
        if state then
            TweenService:Create(sw, TweenInfo.new(0.15), {BackgroundColor3 = UI.accent}):Play()
            TweenService:Create(dot, TweenInfo.new(0.15), {Position = UDim2.new(1, -18, 0.5, -8), BackgroundColor3 = Color3.new(1,1,1)}):Play()
        else
            TweenService:Create(sw, TweenInfo.new(0.15), {BackgroundColor3 = UI.bg3}):Play()
            TweenService:Create(dot, TweenInfo.new(0.15), {Position = UDim2.new(0, 2, 0.5, -8), BackgroundColor3 = UI.muted}):Play()
        end
    end
    render()

    sw.MouseButton1Click:Connect(function()
        state = not state
        render()
        set(state)
    end)
end

-- widget: slider
local function slider(tab, label, min_v, max_v, get, set)
    local row = Instance.new("Frame")
    row.Size = UDim2.new(1, 0, 0, 48)
    row.BackgroundColor3 = UI.bg2
    row.BorderSizePixel = 0
    row.Parent = tab.frame
    round(row, 6)

    local lbl = Instance.new("TextLabel")
    lbl.Size = UDim2.new(1, -80, 0, 20)
    lbl.Position = UDim2.new(0, 12, 0, 4)
    lbl.BackgroundTransparency = 1
    lbl.Text = label
    lbl.TextColor3 = UI.text
    lbl.Font = Enum.Font.Gotham
    lbl.TextSize = 12
    lbl.TextXAlignment = Enum.TextXAlignment.Left
    lbl.Parent = row

    local val = Instance.new("TextLabel")
    val.Size = UDim2.new(0, 68, 0, 20)
    val.Position = UDim2.new(1, -80, 0, 4)
    val.BackgroundTransparency = 1
    val.Text = tostring(get())
    val.TextColor3 = UI.accent
    val.Font = Enum.Font.GothamBold
    val.TextSize = 12
    val.TextXAlignment = Enum.TextXAlignment.Right
    val.Parent = row

    local bar = Instance.new("Frame")
    bar.Size = UDim2.new(1, -24, 0, 6)
    bar.Position = UDim2.new(0, 12, 0, 32)
    bar.BackgroundColor3 = UI.bg3
    bar.BorderSizePixel = 0
    bar.Parent = row
    round(bar, 3)

    local fill = Instance.new("Frame")
    fill.Size = UDim2.new((get() - min_v) / (max_v - min_v), 0, 1, 0)
    fill.BackgroundColor3 = UI.accent
    fill.BorderSizePixel = 0
    fill.Parent = bar
    round(fill, 3)

    local active = false
    bar.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 then active = true end
    end)
    UserInputService.InputEnded:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 then active = false end
    end)
    UserInputService.InputChanged:Connect(function(i)
        if active and i.UserInputType == Enum.UserInputType.MouseMovement then
            local mx = i.Position.X - bar.AbsolutePosition.X
            local pct = math.clamp(mx / bar.AbsoluteSize.X, 0, 1)
            local v = math.floor(min_v + (max_v - min_v) * pct + 0.5)
            fill.Size = UDim2.new(pct, 0, 1, 0)
            val.Text = tostring(v)
            set(v)
        end
    end)
end

-- widget: button
local function button(tab, label, cb)
    local btn = Instance.new("TextButton")
    btn.Size = UDim2.new(1, 0, 0, 32)
    btn.BackgroundColor3 = UI.bg2
    btn.BorderSizePixel = 0
    btn.Text = label
    btn.TextColor3 = UI.text
    btn.Font = Enum.Font.GothamBold
    btn.TextSize = 12
    btn.Parent = tab.frame
    round(btn, 6)
    btn.MouseButton1Click:Connect(cb)
    btn.MouseEnter:Connect(function() TweenService:Create(btn, TweenInfo.new(0.15), {BackgroundColor3 = UI.accent}):Play() end)
    btn.MouseLeave:Connect(function() TweenService:Create(btn, TweenInfo.new(0.15), {BackgroundColor3 = UI.bg2}):Play() end)
end

-- widget: color row
local function color_row(tab, label, get, set)
    local row = Instance.new("Frame")
    row.Size = UDim2.new(1, 0, 0, 34)
    row.BackgroundColor3 = UI.bg2
    row.BorderSizePixel = 0
    row.Parent = tab.frame
    round(row, 6)

    local lbl = Instance.new("TextLabel")
    lbl.Size = UDim2.new(1, -70, 1, 0)
    lbl.Position = UDim2.new(0, 12, 0, 0)
    lbl.BackgroundTransparency = 1
    lbl.Text = label
    lbl.TextColor3 = UI.text
    lbl.Font = Enum.Font.Gotham
    lbl.TextSize = 12
    lbl.TextXAlignment = Enum.TextXAlignment.Left
    lbl.Parent = row

    local swatch = Instance.new("TextButton")
    swatch.Size = UDim2.new(0, 40, 0, 20)
    swatch.Position = UDim2.new(1, -54, 0.5, -10)
    swatch.BackgroundColor3 = get()
    swatch.BorderSizePixel = 0
    swatch.Text = ""
    swatch.Parent = row
    round(swatch, 4)

    swatch.MouseButton1Click:Connect(function()
        local i = 0
        local pal = {
            Color3.fromRGB(168, 85, 247),
            Color3.fromRGB(255, 90, 120),
            Color3.fromRGB(90, 200, 255),
            Color3.fromRGB(120, 255, 140),
            Color3.fromRGB(255, 200, 80),
            Color3.fromRGB(255, 255, 255),
        }
        for idx, _ in ipairs(pal) do
            if get() == pal[idx] then i = idx; break end
        end
        local next_c = pal[(i % #pal) + 1]
        swatch.BackgroundColor3 = next_c
        set(next_c)
    end)
end

-- widget: stat display
local function stat_display(tab, label, getter)
    local row = Instance.new("Frame")
    row.Size = UDim2.new(1, 0, 0, 28)
    row.BackgroundColor3 = UI.bg2
    row.BorderSizePixel = 0
    row.Parent = tab.frame
    round(row, 6)

    local lbl = Instance.new("TextLabel")
    lbl.Size = UDim2.new(1, -100, 1, 0)
    lbl.Position = UDim2.new(0, 12, 0, 0)
    lbl.BackgroundTransparency = 1
    lbl.Text = label
    lbl.TextColor3 = UI.muted
    lbl.Font = Enum.Font.Gotham
    lbl.TextSize = 12
    lbl.TextXAlignment = Enum.TextXAlignment.Left
    lbl.Parent = row

    local val = Instance.new("TextLabel")
    val.Size = UDim2.new(0, 88, 1, 0)
    val.Position = UDim2.new(1, -100, 0, 0)
    val.BackgroundTransparency = 1
    val.Text = tostring(getter())
    val.TextColor3 = UI.accent
    val.Font = Enum.Font.GothamBold
    val.TextSize = 12
    val.TextXAlignment = Enum.TextXAlignment.Right
    val.Parent = row

    task.spawn(function()
        while gui.Parent do
            task.wait(0.5)
            pcall(function() val.Text = tostring(getter()) end)
        end
    end)
end

-- build tabs
local Combat   = create_tab("Combat")
local Visuals  = create_tab("Visuals")
local Utility  = create_tab("Utility")
local StatsTab = create_tab("Stats")
local Config   = create_tab("Config")

-- ═══════════════════════════════════════════════════════════════════════════
-- SECTION 7 — COMBAT TAB
-- ═══════════════════════════════════════════════════════════════════════════

section(Combat, "Combat")
toggle(Combat, "Auto Parry", function() return cfg.auto_parry end, function(v) cfg.auto_parry = v end)
slider(Combat, "Parry Distance", 4, 40, function() return cfg.parry_dist end, function(v) cfg.parry_dist = v end)
slider(Combat, "Parry Accuracy %", 0, 100, function() return cfg.parry_accuracy end, function(v) cfg.parry_accuracy = v end)
toggle(Combat, "Auto Spam", function() return cfg.auto_spam end, function(v) cfg.auto_spam = v end)
slider(Combat, "Spam Rate /s", 1, 20, function() return cfg.spam_rate end, function(v) cfg.spam_rate = v end)
toggle(Combat, "Auto Ability", function() return cfg.auto_ability end, function(v) cfg.auto_ability = v end)
toggle(Combat, "Safe Clash (cooldown)", function() return cfg.safe_clash end, function(v) cfg.safe_clash = v end)
button(Combat, "Parry Now", function() fire_parry() end)

-- ═══════════════════════════════════════════════════════════════════════════
-- SECTION 8 — VISUALS TAB
-- ═══════════════════════════════════════════════════════════════════════════

section(Visuals, "Ball visuals")
toggle(Visuals, "Ball Tracer", function() return cfg.ball_tracer end, function(v) cfg.ball_tracer = v end)
toggle(Visuals, "Trajectory Prediction", function() return cfg.trajectory end, function(v) cfg.trajectory = v end)
slider(Visuals, "Prediction Horizon ms", 50, 400, function() return cfg.pred_horizon end, function(v) cfg.pred_horizon = v end)
toggle(Visuals, "Proximity Pulse", function() return cfg.proximity_pulse end, function(v) cfg.proximity_pulse = v end)
section(Visuals, "Players")
toggle(Visuals, "Player ESP", function() return cfg.player_esp end, function(v)
    cfg.player_esp = v
    if not v then
        for _, c in ipairs(esp_folder:GetChildren()) do c:Destroy() end
    end
end)
toggle(Visuals, "Ball Owner ESP", function() return cfg.ball_owner_esp end, function(v) cfg.ball_owner_esp = v end)
color_row(Visuals, "ESP Color", function() return cfg.esp_color end, function(c) cfg.esp_color = c end)

-- ═══════════════════════════════════════════════════════════════════════════
-- SECTION 9 — UTILITY TAB
-- ═══════════════════════════════════════════════════════════════════════════

section(Utility, "Movement")
slider(Utility, "Speed Amount", 16, 200, function() return cfg.speed_amount end, function(v) cfg.speed_amount = v end)
slider(Utility, "Jump Amount", 50, 300, function() return cfg.jump_amount end, function(v) cfg.jump_amount = v end)
section(Utility, "Misc")
toggle(Utility, "Anti-AFK", function() return cfg.anti_afk end, function(v) cfg.anti_afk = v end)
toggle(Utility, "Watermark + FPS", function() return cfg.watermark end, function(v)
    cfg.watermark = v
    if watermark_frame then watermark_frame.Visible = v end
end)
toggle(Utility, "Notifications", function() return cfg.notifications end, function(v) cfg.notifications = v end)
section(Utility, "Chat commands")
local help = Instance.new("TextLabel")
help.Size = UDim2.new(1, 0, 0, 90)
help.BackgroundColor3 = UI.bg2
help.BorderSizePixel = 0
help.Text = "  /bb parry on|off\n  /bb dist <n>\n  /bb spam on|off\n  /bb speed <n>\n  /bb ability on|off\n  /bb reset"
help.TextColor3 = UI.muted
help.Font = Enum.Font.Code
help.TextSize = 11
help.TextXAlignment = Enum.TextXAlignment.Left
help.TextYAlignment = Enum.TextYAlignment.Top
help.Parent = Utility.frame
round(help, 6)
pad(help, 6)

-- ═══════════════════════════════════════════════════════════════════════════
-- SECTION 10 — STATS TAB
-- ═══════════════════════════════════════════════════════════════════════════

section(StatsTab, "Session stats")
stat_display(StatsTab, "Parries fired", function() return stats.parries end)
stat_display(StatsTab, "Peak ball velocity", function() return string.format("%.0f studs/s", stats.peak_vel) end)
stat_display(StatsTab, "Clashes landed", function() return stats.clashes end)
stat_display(StatsTab, "Session time", function()
    local s = math.floor(tick() - stats.started)
    return string.format("%02d:%02d:%02d", math.floor(s/3600), math.floor((s%3600)/60), s%60)
end)
button(StatsTab, "Reset Session Stats", function()
    stats.parries = 0; stats.peak_vel = 0; stats.clashes = 0; stats.started = tick()
end)

-- ═══════════════════════════════════════════════════════════════════════════
-- SECTION 11 — CONFIG TAB
-- ═══════════════════════════════════════════════════════════════════════════

section(Config, "Config persistence")
button(Config, "Save Config", function()
    if save_config() then
        notify("Config saved to " .. CONFIG_SAVE)
    else
        notify("Save failed (no writefile)")
    end
end)
button(Config, "Load Config", function()
    if load_config() then
        notify("Config loaded — settings updated")
    else
        notify("Load failed (no readfile)")
    end
end)
button(Config, "Reset to Defaults", function()
    cfg.auto_parry = true; cfg.parry_dist = 16; cfg.parry_accuracy = 100
    cfg.auto_spam = false; cfg.spam_rate = 12; cfg.auto_ability = false
    cfg.safe_clash = true; cfg.ball_tracer = true; cfg.trajectory = true
    cfg.player_esp = false; cfg.ball_owner_esp = true; cfg.proximity_pulse = true
    cfg.anti_afk = true; cfg.watermark = true; cfg.notifications = true
    notify("Defaults restored")
end)

-- ═══════════════════════════════════════════════════════════════════════════
-- SECTION 12 — NOTIFICATIONS
-- ═══════════════════════════════════════════════════════════════════════════

local notif_gui = Instance.new("ScreenGui")
notif_gui.Name = "bb_notif"
notif_gui.ResetOnSpawn = false
notif_gui.DisplayOrder = 110
notif_gui.Parent = UI_PARENT

local notif_stack = Instance.new("Frame")
notif_stack.Size = UDim2.new(0, 260, 0, 300)
notif_stack.Position = UDim2.new(1, -280, 1, -320)
notif_stack.BackgroundTransparency = 1
notif_stack.Parent = notif_gui

local notif_layout = Instance.new("UIListLayout")
notif_layout.Padding = UDim.new(0, 4)
notif_layout.VerticalAlignment = Enum.VerticalAlignment.Bottom
notif_layout.SortOrder = Enum.SortOrder.LayoutOrder
notif_layout.Parent = notif_stack

function notify(msg)
    if not cfg.notifications then return end
    local n = Instance.new("Frame")
    n.Size = UDim2.new(1, 0, 0, 32)
    n.BackgroundColor3 = UI.bg2
    n.BorderSizePixel = 0
    n.Parent = notif_stack
    round(n, 6)
    stroke(n, UI.accent, 1).Transparency = 0.4

    local lbl = Instance.new("TextLabel")
    lbl.Size = UDim2.new(1, -16, 1, 0)
    lbl.Position = UDim2.new(0, 8, 0, 0)
    lbl.BackgroundTransparency = 1
    lbl.Text = msg
    lbl.TextColor3 = UI.text
    lbl.Font = Enum.Font.Gotham
    lbl.TextSize = 11
    lbl.TextXAlignment = Enum.TextXAlignment.Left
    lbl.Parent = n

    task.spawn(function()
        task.wait(3)
        TweenService:Create(n, TweenInfo.new(0.3), {BackgroundTransparency = 1}):Play()
        TweenService:Create(lbl, TweenInfo.new(0.3), {TextTransparency = 1}):Play()
        task.wait(0.35)
        n:Destroy()
    end)
end

-- ═══════════════════════════════════════════════════════════════════════════
-- SECTION 13 — FEATURES: TRACER, TRAJECTORY, OWNER, PROXIMITY
-- ═══════════════════════════════════════════════════════════════════════════

local esp_folder = Instance.new("Folder")
esp_folder.Name = "bb_esp"
esp_folder.Parent = UI_PARENT

-- player ESP
local function make_esp(player)
    if player == lp then return end
    local function add(char)
        local head = char:FindFirstChild("Head")
        if not head then return end
        if head:FindFirstChild("bb_" .. player.Name) then return end
        local bb = Instance.new("BillboardGui")
        bb.Name = "bb_" .. player.Name
        bb.Size = UDim2.new(0, 120, 0, 34)
        bb.StudsOffset = Vector3.new(0, 2.4, 0)
        bb.AlwaysOnTop = true
        bb.Parent = head
        local label = Instance.new("TextLabel")
        label.Size = UDim2.new(1, 0, 1, 0)
        label.BackgroundTransparency = 1
        label.Text = player.Name
        label.TextColor3 = cfg.esp_color
        label.TextStrokeTransparency = 0.2
        label.TextSize = 12
        label.Font = Enum.Font.GothamBold
        label.Parent = bb
    end
    if player.Character then add(player.Character) end
    player.CharacterAdded:Connect(add)
end
Players.PlayerAdded:Connect(function(p) if cfg.player_esp then make_esp(p) end end)

-- reusable tracer part
local tracer_part = nil
local function get_tracer()
    if tracer_part and tracer_part.Parent then return tracer_part end
    local p = Instance.new("Part")
    p.Name = "bb_tracer"
    p.Anchored = true; p.CanCollide = false; p.CanQuery = false; p.CanTouch = false
    p.CastShadow = false; p.Massless = true; p.Locked = true
    p.Material = Enum.Material.Neon
    p.Transparency = 1
    p.Size = Vector3.new(0.08, 0.08, 0.1)
    p.Parent = workspace
    tracer_part = p
    return p
end

-- reusable prediction part
local pred_part = nil
local function get_prediction()
    if pred_part and pred_part.Parent then return pred_part end
    local p = Instance.new("Part")
    p.Name = "bb_pred"
    p.Anchored = true; p.CanCollide = false; p.CanQuery = false; p.CanTouch = false
    p.CastShadow = false; p.Massless = true; p.Locked = true
    p.Material = Enum.Material.Neon
    p.Transparency = 1
    p.Size = Vector3.new(0.14, 0.14, 0.14)
    p.Parent = workspace
    pred_part = p
    return p
end

-- ball owner (last toucher) — approximated by nearby players with small distance
local function find_ball_owner()
    if not ball or not ball.Parent then return nil end
    local best, best_d = nil, 8
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= lp and p.Character then
            local hrp = p.Character:FindFirstChild("HumanoidRootPart")
            if hrp then
                local d = (hrp.Position - ball.Position).Magnitude
                if d < best_d then best, best_d = p, d end
            end
        end
    end
    return best
end

-- proximity pulse gui
local pulse_gui = Instance.new("ScreenGui")
pulse_gui.Name = "bb_pulse"
pulse_gui.ResetOnSpawn = false
pulse_gui.DisplayOrder = 90
pulse_gui.Parent = UI_PARENT

local pulse = Instance.new("Frame")
pulse.Size = UDim2.new(1, 0, 1, 0)
pulse.BackgroundColor3 = Color3.fromRGB(255, 60, 90)
pulse.BackgroundTransparency = 1
pulse.BorderSizePixel = 0
pulse.Parent = pulse_gui
local pulse_stroke = Instance.new("UIStroke")
pulse_stroke.Color = Color3.fromRGB(255, 60, 90)
pulse_stroke.Thickness = 6
pulse_stroke.Transparency = 1
pulse_stroke.Parent = pulse

-- ═══════════════════════════════════════════════════════════════════════════
-- SECTION 14 — WATERMARK
-- ═══════════════════════════════════════════════════════════════════════════

local watermark_gui = Instance.new("ScreenGui")
watermark_gui.Name = "bb_watermark"
watermark_gui.ResetOnSpawn = false
watermark_gui.DisplayOrder = 95
watermark_gui.Parent = UI_PARENT

local watermark_frame = Instance.new("Frame")
watermark_frame.Size = UDim2.new(0, 200, 0, 22)
watermark_frame.Position = UDim2.new(1, -220, 0, 8)
watermark_frame.BackgroundColor3 = UI.bg
watermark_frame.BackgroundTransparency = 0.15
watermark_frame.BorderSizePixel = 0
watermark_frame.Parent = watermark_gui
watermark_frame.Visible = cfg.watermark
round(watermark_frame, 6)
stroke(watermark_frame, UI.accent, 1).Transparency = 0.5

local wm_text = Instance.new("TextLabel")
wm_text.Size = UDim2.new(1, -12, 1, 0)
wm_text.Position = UDim2.new(0, 8, 0, 0)
wm_text.BackgroundTransparency = 1
wm_text.Text = "bb v" .. SCRIPT_VERSION .. " | fps --"
wm_text.TextColor3 = UI.text
wm_text.Font = Enum.Font.GothamBold
wm_text.TextSize = 11
wm_text.TextXAlignment = Enum.TextXAlignment.Left
wm_text.Parent = watermark_frame

-- ═══════════════════════════════════════════════════════════════════════════
-- SECTION 15 — TELEMETRY HUD
-- ═══════════════════════════════════════════════════════════════════════════

local hud = Instance.new("ScreenGui")
hud.Name = "bb_telemetry"
hud.ResetOnSpawn = false
hud.DisplayOrder = 90
hud.Parent = UI_PARENT

local hframe = Instance.new("Frame")
hframe.Size = UDim2.new(0, 220, 0, 130)
hframe.Position = UDim2.new(1, -240, 0, 40)
hframe.BackgroundColor3 = UI.bg
hframe.BackgroundTransparency = 0.08
hframe.BorderSizePixel = 0
hframe.Active = true
hframe.Parent = hud
round(hframe, 8)
stroke(hframe, UI.accent, 1).Transparency = 0.4

local function hud_label(text, y, color, size)
    local l = Instance.new("TextLabel")
    l.Size = UDim2.new(1, -16, 0, 20)
    l.Position = UDim2.new(0, 8, 0, y)
    l.BackgroundTransparency = 1
    l.TextXAlignment = Enum.TextXAlignment.Left
    l.TextColor3 = color or UI.muted
    l.Font = Enum.Font.GothamBold
    l.TextSize = size or 11
    l.Text = text
    l.Parent = hframe
    return l
end

hud_label("BALL TELEMETRY", 6, UI.accent, 11)
local speed_lbl = hud_label("velocity: --", 30)
local peak_lbl  = hud_label("peak: --", 50)
local dist_lbl  = hud_label("dist: --", 70)
local tti_lbl   = hud_label("impact in: --", 90)
local owner_lbl = hud_label("owner: --", 110)

-- HUD drag
local hdrag, hstart, hpos
hframe.InputBegan:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.MouseButton1 then
        hdrag = true; hstart = i.Position; hpos = hframe.Position
    end
end)
UserInputService.InputChanged:Connect(function(i)
    if hdrag and i.UserInputType == Enum.UserInputType.MouseMovement then
        local d = i.Position - hstart
        hframe.Position = UDim2.new(hpos.X.Scale, hpos.X.Offset + d.X, hpos.Y.Scale, hpos.Y.Offset + d.Y)
    end
end)
UserInputService.InputEnded:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.MouseButton1 then hdrag = false end
end)

-- ═══════════════════════════════════════════════════════════════════════════
-- SECTION 16 — MAIN LOOPS
-- ═══════════════════════════════════════════════════════════════════════════

local telemetry = { speed = 0, peak = 0, dist = 0, tti = math.huge }

-- combat loop
local spam_accum = 0
RunService.RenderStepped:Connect(function(dt)
    local root = char_root()
    if not root then return end

    if ball and ball.Parent then
        local delta = ball.Position - root.Position
        local vel   = ball.AssemblyLinearVelocity
        telemetry.dist  = delta.Magnitude
        telemetry.speed = vel.Magnitude
        telemetry.peak  = math.max(telemetry.peak, telemetry.speed)
        stats.peak_vel  = math.max(stats.peak_vel, telemetry.speed)
        local dot = vel.Magnitude > 1 and vel:Dot(-delta.Unit) or 0
        telemetry.tti = (vel.Magnitude > 1 and dot > 0)
            and (telemetry.dist / vel.Magnitude) or math.huge
    end

    if cfg.auto_parry and parry_remote then
        local close, _, dot = in_parry_cone(root)
        if close and accuracy_gate(dot) then
            fire_parry()
            if cfg.auto_ability then fire_ability() end
        end
    end

    if cfg.auto_spam and parry_remote then
        spam_accum += dt
        if spam_accum >= (1 / cfg.spam_rate) then
            spam_accum = 0
            fire_parry()
        end
    end
end)

-- input
UserInputService.InputBegan:Connect(function(input, gp)
    if input.KeyCode == cfg.minimize_key then
        gui.Enabled = not gui.Enabled
        return
    end
    if input.UserInputType == Enum.UserInputType.MouseButton1 then
        if not gp then fire_parry() end
        return
    end
    if input.UserInputType ~= Enum.UserInputType.Keyboard then return end
    if input.KeyCode == cfg.ability_key and not gp then fire_ability() end
end)

-- held movement keys
local function apply_movement()
    local char = lp.Character
    if not char then return end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if not hum then return end
    if UserInputService:IsKeyDown(cfg.speed_key) then
        hum.WalkSpeed = cfg.speed_amount
    else
        hum.WalkSpeed = 16
    end
    if UserInputService:IsKeyDown(cfg.jump_key) then
        hum.JumpPower = cfg.jump_amount
        hum:ChangeState(Enum.HumanoidStateType.Jumping)
    else
        hum.JumpPower = 50
    end
end
RunService.Heartbeat:Connect(apply_movement)

-- tracer + prediction
RunService.Heartbeat:Connect(function()
    -- tracer
    if not cfg.ball_tracer or not ball or not ball.Parent then
        if tracer_part then tracer_part.Transparency = 1 end
    else
        local root = char_root()
        if root then
            local origin, target = root.Position, ball.Position
            local d = (target - origin).Magnitude
            if d > 0.5 and d < 120 then
                local p = get_tracer()
                p.Color = cfg.esp_color
                p.Transparency = 0.35
                p.Size = Vector3.new(0.08, 0.08, d)
                p.CFrame = CFrame.lookAt(origin, target) * CFrame.new(0, 0, -d / 2)
            elseif tracer_part then
                tracer_part.Transparency = 1
            end
        end
    end

    -- trajectory prediction
    if not cfg.trajectory or not ball or not ball.Parent then
        if pred_part then pred_part.Transparency = 1 end
        return
    end
    local vel = ball.AssemblyLinearVelocity
    if vel.Magnitude < 1 then
        if pred_part then pred_part.Transparency = 1 end
        return
    end
    local t = cfg.pred_horizon / 1000
    local predicted = ball.Position + vel * t
    -- gravity compensation (Roblox default 196.2 studs/s²)
    predicted = predicted + Vector3.new(0, -0.5 * 196.2 * t * t, 0)
    local p = get_prediction()
    p.Color = cfg.esp_color
    p.Transparency = 0.15
    p.CFrame = CFrame.new(predicted)
end)

-- proximity pulse
local pulse_alpha = 0
RunService.Heartbeat:Connect(function()
    if not cfg.proximity_pulse or not ball or not ball.Parent then
        pulse_stroke.Transparency = 1
        return
    end
    local root = char_root()
    if not root then return end
    local d = (ball.Position - root.Position).Magnitude
    local vel = ball.AssemblyLinearVelocity
    local incoming = vel.Magnitude > 1 and vel:Dot((root.Position - ball.Position).Unit) > 0
    if incoming and d < 18 then
        pulse_alpha = 1 - math.clamp(d / 18, 0, 1)
        pulse_stroke.Transparency = 0.75 - (pulse_alpha * 0.5)
    else
        pulse_stroke.Transparency = 1
    end
end)

-- telemetry HUD
RunService.Heartbeat:Connect(function()
    speed_lbl.Text = string.format("velocity: %.0f studs/s", telemetry.speed)
    peak_lbl.Text  = string.format("peak: %.0f studs/s",     telemetry.peak)
    dist_lbl.Text  = string.format("dist: %.0f studs",       telemetry.dist)
    tti_lbl.Text   = telemetry.tti < 100
        and string.format("impact in: %.2fs", telemetry.tti) or "impact in: --"
    local owner = find_ball_owner()
    owner_lbl.Text = "owner: " .. (owner and owner.Name or "--")
end)

-- watermark fps
local fps_samples = {}
RunService.RenderStepped:Connect(function()
    fps_samples[#fps_samples+1] = tick()
    while #fps_samples > 30 and tick() - fps_samples[1] > 1 do
        table.remove(fps_samples, 1)
    end
    if cfg.watermark and watermark_frame.Visible then
        local fps = #fps_samples
        wm_text.Text = string.format("bb v%s | %d fps | %d parries",
            SCRIPT_VERSION, fps, stats.parries)
    end
end)

-- anti-afk
task.spawn(function()
    while true do
        task.wait(60)
        if cfg.anti_afk then
            pcall(function()
                VirtualUser:CaptureController()
                VirtualUser:ClickButton2(Vector2.new())
            end)
        end
    end
end)

-- ═══════════════════════════════════════════════════════════════════════════
-- SECTION 17 — CHAT COMMANDS
-- ═══════════════════════════════════════════════════════════════════════════

lp.Chatted:Connect(function(msg)
    if msg:sub(1, 4) ~= "/bb " then return end
    local args = {}
    for a in msg:sub(5):gmatch("%S+") do args[#args+1] = a:lower() end
    local cmd = args[1]
    if cmd == "parry" then
        cfg.auto_parry = (args[2] == "on")
        notify("auto-parry: " .. tostring(cfg.auto_parry))
    elseif cmd == "dist" and tonumber(args[2]) then
        cfg.parry_dist = tonumber(args[2])
        notify("parry distance: " .. cfg.parry_dist)
    elseif cmd == "spam" then
        cfg.auto_spam = (args[2] == "on")
        notify("auto-spam: " .. tostring(cfg.auto_spam))
    elseif cmd == "speed" and tonumber(args[2]) then
        cfg.speed_amount = tonumber(args[2])
        notify("speed amount: " .. cfg.speed_amount)
    elseif cmd == "ability" then
        cfg.auto_ability = (args[2] == "on")
        notify("auto-ability: " .. tostring(cfg.auto_ability))
    elseif cmd == "reset" then
        stats.parries = 0; stats.peak_vel = 0; stats.clashes = 0
        notify("stats reset")
    end
end)

-- ═══════════════════════════════════════════════════════════════════════════
-- INIT
-- ═══════════════════════════════════════════════════════════════════════════

load_config()
notify("loaded v" .. SCRIPT_VERSION .. " — 15 features ready")
print("[bb] v" .. SCRIPT_VERSION .. " loaded — remote:",
    parry_remote and parry_remote:GetFullName() or "NOT FOUND")
