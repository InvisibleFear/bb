--[[ Blade Ball — full build v1.5.1
     Fixes over v1.5.0:
       - reusable tracer Part (was ~120 Instance.new/s → now 0 steady)
       - FireServer cooldown 0.085s (~12/s max, was 22/s)
       - Rayfield ScreenGui reparented to PlayerGui (Xeno sometimes drops CoreGui tweens)
     Executor: Xeno v1.3.65+
     Target: Roblox, Blade Ball ]]

-- ═══════════════════════════════════════════════════════════════════════════
-- SECTION 1 — AUTO-UPDATE
-- ═══════════════════════════════════════════════════════════════════════════

local SCRIPT_VERSION = "1.5.1"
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
    if not autoupdate_enabled then
        if not silent then warn("[bb] autoupdate disabled") end
        return false
    end
    local body, err = safe_http_get(MANIFEST_URL)
    if not body then
        if not silent then warn("[bb] manifest fetch failed:", err) end
        return false
    end
    local manifest = parse_manifest(body)
    local remote_ver, remote_url = manifest.version, manifest.url
    if not remote_ver or not remote_url then
        if not silent then warn("[bb] manifest malformed") end
        return false
    end
    if not version_gt(remote_ver, SCRIPT_VERSION) then
        if not silent then
            print("[bb] up to date (" .. SCRIPT_VERSION .. " vs " .. remote_ver .. ")")
        end
        return false
    end

    print("[bb] update:", SCRIPT_VERSION, "->", remote_ver)
    local script_body, serr = safe_http_get(remote_url)
    if not script_body then
        if not silent then warn("[bb] script fetch failed:", serr) end
        if readfile then
            local ok, cached = pcall(readfile, CACHE_FILE)
            if ok and cached and #cached > 0 then
                print("[bb] running cached build")
                local rok, rrun = pcall(loadstring(cached))
                if rok and rrun then pcall(rrun) end
                return rok
            end
        end
        return false
    end
    if writefile then pcall(writefile, CACHE_FILE, script_body) end
    local ok, run = pcall(loadstring(script_body))
    if ok and run then
        pcall(run)
        return true
    end
    warn("[bb] loadstring failed:", run)
    return false
end

if autoupdate_enabled then
    task.spawn(function()
        task.wait(1)
        local updated = check_update(true)
        if updated then return end
    end)
end

_G.bb_check_update   = check_update
_G.bb_set_autoupdate = function(v) autoupdate_enabled = v; write_cfg(v) end
_G.bb_autoupdate_on  = function() return autoupdate_enabled end

-- ═══════════════════════════════════════════════════════════════════════════
-- SECTION 2 — SERVICES + CONFIG
-- ═══════════════════════════════════════════════════════════════════════════

local Players           = game:GetService("Players")
local RunService        = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService  = game:GetService("UserInputService")
local CoreGuiService    = game:GetService("CoreGui")

local lp = Players.LocalPlayer

-- Xeno blocks direct CoreGui parent sometimes — fall back to PlayerGui
local CoreGui = CoreGuiService
local ok_cg = pcall(function()
    local t = Instance.new("Folder")
    t.Parent = CoreGuiService
    t:Destroy()
end)
if not ok_cg then CoreGui = lp:WaitForChild("PlayerGui") end

local function xeno_global(key, val)
    if Xeno and Xeno.SetGlobal then
        pcall(function() Xeno.SetGlobal(key, val) end)
    end
end

local cfg = {
    auto_parry      = true,
    parry_dist      = 16,
    parry_accuracy  = 100,
    auto_spam       = false,
    spam_rate       = 12,
    manual_spam_key = Enum.KeyCode.F,
    auto_ability    = false,
    ability_key     = Enum.KeyCode.Q,
    ball_esp        = true,
    ball_tracer     = true,
    player_esp      = false,
    esp_color       = Color3.fromRGB(168, 85, 247),
    walkspeed       = 16,
    jumppower       = 50,
    movement_on     = false,
    safe_clash      = true,
}
_G.bb_cfg = cfg

-- ═══════════════════════════════════════════════════════════════════════════
-- SECTION 3 — REMOTE + BALL RESOLUTION
-- ═══════════════════════════════════════════════════════════════════════════

local parry_remote

local function resolve_remote()
    parry_remote = nil
    local roots = {
        ReplicatedStorage:FindFirstChild("Remotes"),
        ReplicatedStorage:FindFirstChild("RemoteEvents"),
        ReplicatedStorage,
    }
    local candidates = {"Parry", "Block", "ParryRemote", "Swing", "ParryEvent", "BlockEvent"}
    for _, root in ipairs(roots) do
        if root then
            for _, name in ipairs(candidates) do
                local r = root:FindFirstChild(name, true)
                if r and r:IsA("RemoteEvent") then
                    parry_remote = r
                    break
                end
            end
        end
        if parry_remote then break end
    end
end
resolve_remote()

local ball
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
    task.wait(0.15)
    refresh_ball()
end)

task.spawn(function()
    while true do
        refresh_ball()
        if not parry_remote then resolve_remote() end
        task.wait(1)
    end
end)

local function char_root()
    local char = lp.Character
    return char and char:FindFirstChild("HumanoidRootPart")
end

-- ═══════════════════════════════════════════════════════════════════════════
-- SECTION 4 — TELEMETRY + CORE COMBAT LOOP
-- ═══════════════════════════════════════════════════════════════════════════

local telemetry = { speed = 0, peak = 0, dist = 0, dot = 0 }

local last_parry = 0
local function fire_parry()
    if not parry_remote then return end
    local now = tick()
    -- 0.085s → ~12 FireServer/s max, Blade Ball server ratelimit-safe
    if cfg.safe_clash and now - last_parry < 0.085 then return end
    last_parry = now
    pcall(function() parry_remote:FireServer() end)
end

local function in_parry_cone(root)
    if not ball or not ball.Parent then return false, 0, 0 end
    local delta = ball.Position - root.Position
    local dist  = delta.Magnitude
    local vel   = ball.AssemblyLinearVelocity
    local dot   = vel.Magnitude > 1 and vel:Dot(-delta.Unit) or 0
    return dist <= cfg.parry_dist and dot > 0, dist, dot
end

local function accuracy_gate(dot)
    if cfg.parry_accuracy >= 100 then return true end
    return dot >= (1 - (cfg.parry_accuracy / 100) * 2)
end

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
        telemetry.dot   = vel.Magnitude > 1 and vel:Dot(-delta.Unit) or 0
    end

    if cfg.auto_parry and parry_remote then
        local close, _, dot = in_parry_cone(root)
        if close and accuracy_gate(dot) then fire_parry() end
    end

    if cfg.auto_spam and parry_remote then
        spam_accum += dt
        if spam_accum >= (1 / cfg.spam_rate) then
            spam_accum = 0
            fire_parry()
        end
    end
end)

UserInputService.InputBegan:Connect(function(input, gp)
    if gp then return end
    if input.KeyCode == cfg.manual_spam_key then fire_parry() end
    if cfg.auto_ability and input.KeyCode == cfg.ability_key then
        local ability = ReplicatedStorage:FindFirstChild("Ability", true)
            or ReplicatedStorage:FindFirstChild("UseAbility", true)
        if ability and ability:IsA("RemoteEvent") then
            pcall(function() ability:FireServer() end)
        end
    end
end)

-- ═══════════════════════════════════════════════════════════════════════════
-- SECTION 5 — MOVEMENT
-- ═══════════════════════════════════════════════════════════════════════════

RunService.Heartbeat:Connect(function()
    local char = lp.Character
    if not char then return end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if not hum then return end
    if cfg.movement_on then
        hum.WalkSpeed = cfg.walkspeed
        hum.JumpPower = cfg.jumppower
    end
end)

-- ═══════════════════════════════════════════════════════════════════════════
-- SECTION 6 — ESP + REUSABLE TRACER
-- ═══════════════════════════════════════════════════════════════════════════

local esp_folder = Instance.new("Folder")
esp_folder.Name   = "bb_esp"
esp_folder.Parent = CoreGui

local function make_esp(player)
    if player == lp then return end
    local function add(char)
        local head = char:FindFirstChild("Head")
        if not head then return end
        if head:FindFirstChild("bb_" .. player.Name) then return end
        local bb = Instance.new("BillboardGui")
        bb.Name        = "bb_" .. player.Name
        bb.Size        = UDim2.new(0, 120, 0, 34)
        bb.StudsOffset = Vector3.new(0, 2.4, 0)
        bb.AlwaysOnTop = true
        bb.Parent      = head
        local label = Instance.new("TextLabel")
        label.Size                   = UDim2.new(1, 0, 1, 0)
        label.BackgroundTransparency = 1
        label.Text                   = player.Name
        label.TextColor3             = cfg.esp_color
        label.TextStrokeTransparency = 0.2
        label.TextSize               = 12
        label.Font                   = Enum.Font.GothamBold
        label.Parent                 = bb
    end
    if player.Character then add(player.Character) end
    player.CharacterAdded:Connect(add)
end

Players.PlayerAdded:Connect(function(p) if cfg.player_esp then make_esp(p) end end)

-- reusable tracer Part — created once, CFrame-only updates after
local tracer_part = nil

local function get_tracer()
    if tracer_part and tracer_part.Parent then return tracer_part end
    local p = Instance.new("Part")
    p.Name         = "bb_t"
    p.Anchored     = true
    p.CanCollide   = false
    p.CanQuery     = false
    p.CanTouch     = false
    p.CastShadow   = false
    p.Massless     = true
    p.Locked       = true
    p.Material     = Enum.Material.Neon
    p.Transparency = 1
    p.Size         = Vector3.new(0.08, 0.08, 0.1)
    p.Parent       = workspace
    tracer_part    = p
    return p
end

RunService.Heartbeat:Connect(function()
    if not cfg.ball_tracer or not ball or not ball.Parent then
        if tracer_part then tracer_part.Transparency = 1 end
        return
    end
    local root = char_root()
    if not root then
        if tracer_part then tracer_part.Transparency = 1 end
        return
    end
    local origin, target = root.Position, ball.Position
    local dist = (target - origin).Magnitude
    if dist > 120 or dist < 0.5 then
        if tracer_part then tracer_part.Transparency = 1 end
        return
    end
    local p = get_tracer()
    p.Color        = cfg.esp_color
    p.Transparency = 0.35
    p.Size         = Vector3.new(0.08, 0.08, dist)
    p.CFrame       = CFrame.lookAt(origin, target) * CFrame.new(0, 0, -dist / 2)
end)

-- ═══════════════════════════════════════════════════════════════════════════
-- SECTION 7 — RAYFIELD GUI
-- ═══════════════════════════════════════════════════════════════════════════

local ok_ray, Rayfield = pcall(function()
    return loadstring(game:HttpGet("https://sirius.menu/rayfield"))()
end)
if not ok_ray or not Rayfield then
    warn("[bb] Rayfield load failed — running headless. Tune _G.bb_cfg from console.")
    return
end

local Window = Rayfield:CreateWindow({
    Name = "blade ball // xeno build",
    LoadingTitle = "loading bench...",
    LoadingSubtitle = "v" .. SCRIPT_VERSION,
    ConfigurationSaving = { Enabled = false },
    KeySystem = false,
})

-- if Rayfield landed in CoreGui, move to PlayerGui so Xeno keeps its tweens alive
task.wait(0.25)
for _, gui in ipairs(CoreGuiService:GetChildren()) do
    if gui:IsA("ScreenGui")
        and (gui.Name:lower():find("rayfield") or gui.Name:lower():find("ray")) then
        pcall(function() gui.Parent = lp:WaitForChild("PlayerGui") end)
        break
    end
end

-- ── combat ────────────────────────────────────────────────────────────────
local Combat = Window:CreateTab("Combat", 4483362458)
Combat:CreateToggle({
    Name = "Auto Parry", CurrentValue = cfg.auto_parry,
    Callback = function(v) cfg.auto_parry = v end,
})
Combat:CreateSlider({
    Name = "Parry Distance", Range = {4, 40}, Increment = 1, Suffix = " studs",
    CurrentValue = cfg.parry_dist, Callback = function(v) cfg.parry_dist = v end,
})
Combat:CreateSlider({
    Name = "Parry Accuracy", Range = {0, 100}, Increment = 5, Suffix = "%",
    CurrentValue = cfg.parry_accuracy, Callback = function(v) cfg.parry_accuracy = v end,
})
Combat:CreateToggle({
    Name = "Auto Spam", CurrentValue = cfg.auto_spam,
    Callback = function(v) cfg.auto_spam = v end,
})
Combat:CreateSlider({
    Name = "Spam Rate", Range = {1, 20}, Increment = 1, Suffix = "/s",
    CurrentValue = cfg.spam_rate, Callback = function(v) cfg.spam_rate = v end,
})
Combat:CreateButton({
    Name = "Parry Now", Callback = function() fire_parry() end,
})
Combat:CreateToggle({
    Name = "Safe Clash (cooldown guard)", CurrentValue = cfg.safe_clash,
    Callback = function(v) cfg.safe_clash = v end,
})

-- ── visuals ───────────────────────────────────────────────────────────────
local Visuals = Window:CreateTab("Visuals", 4483362458)
Visuals:CreateToggle({
    Name = "Ball Tracer", CurrentValue = cfg.ball_tracer,
    Callback = function(v)
        cfg.ball_tracer = v
        if not v and tracer_part then tracer_part.Transparency = 1 end
    end,
})
Visuals:CreateToggle({
    Name = "Player ESP", CurrentValue = cfg.player_esp,
    Callback = function(v)
        cfg.player_esp = v
        if v then
            for _, p in ipairs(Players:GetPlayers()) do make_esp(p) end
        else
            for _, c in ipairs(esp_folder:GetChildren()) do c:Destroy() end
        end
    end,
})
Visuals:CreateColorPicker({
    Name = "ESP Color", Color = cfg.esp_color,
    Callback = function(c) cfg.esp_color = c end,
})

-- ── movement ──────────────────────────────────────────────────────────────
local Movement = Window:CreateTab("Movement", 4483362458)
Movement:CreateToggle({
    Name = "Enable Movement Mods", CurrentValue = cfg.movement_on,
    Callback = function(v) cfg.movement_on = v end,
})
Movement:CreateSlider({
    Name = "WalkSpeed", Range = {16, 200}, Increment = 1,
    CurrentValue = cfg.walkspeed, Callback = function(v) cfg.walkspeed = v end,
})
Movement:CreateSlider({
    Name = "JumpPower", Range = {50, 300}, Increment = 5,
    CurrentValue = cfg.jumppower, Callback = function(v) cfg.jumppower = v end,
})

-- ── settings ──────────────────────────────────────────────────────────────
local Settings = Window:CreateTab("Settings", 4483362458)
Settings:CreateKeybind({
    Name = "Manual Spam Key", CurrentKeybind = "F", HoldToInteract = false,
    Callback = function(key)
        local ok, kc = pcall(function() return Enum.KeyCode[key] end)
        if ok then cfg.manual_spam_key = kc end
    end,
})
Settings:CreateKeybind({
    Name = "Ability Key", CurrentKeybind = "Q", HoldToInteract = false,
    Callback = function(key)
        local ok, kc = pcall(function() return Enum.KeyCode[key] end)
        if ok then cfg.ability_key = kc end
    end,
})
Settings:CreateButton({
    Name = "Re-resolve Remote",
    Callback = function()
        resolve_remote()
        Rayfield:Notify({
            Title = "Remote",
            Content = parry_remote and parry_remote:GetFullName() or "not found",
            Duration = 4,
        })
    end,
})
Settings:CreateButton({
    Name = "Check for Updates",
    Callback = function()
        local updated = _G.bb_check_update and _G.bb_check_update(false)
        Rayfield:Notify({
            Title = "Updates",
            Content = updated and "new build loaded" or "already latest",
            Duration = 3,
        })
    end,
})
Settings:CreateToggle({
    Name = "Auto-Update on Launch",
    CurrentValue = _G.bb_autoupdate_on and _G.bb_autoupdate_on() or true,
    Callback = function(v) if _G.bb_set_autoupdate then _G.bb_set_autoupdate(v) end end,
})
Settings:CreateButton({
    Name = "Xeno Global Sync",
    Callback = function()
        xeno_global("bb_cfg", cfg)
        Rayfield:Notify({ Title = "Xeno", Content = "config pushed", Duration = 3 })
    end,
})

-- ═══════════════════════════════════════════════════════════════════════════
-- SECTION 8 — TELEMETRY HUD
-- ═══════════════════════════════════════════════════════════════════════════

local hud = Instance.new("ScreenGui")
hud.Name         = "bb_telemetry"
hud.ResetOnSpawn = false
hud.Parent       = CoreGui

local frame = Instance.new("Frame")
frame.Size                   = UDim2.new(0, 220, 0, 92)
frame.Position               = UDim2.new(1, -240, 0, 22)
frame.BackgroundColor3       = Color3.fromRGB(15, 12, 22)
frame.BackgroundTransparency = 0.08
frame.BorderSizePixel        = 0
frame.Active                 = true
frame.Parent                 = hud
Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 7)

local stroke = Instance.new("UIStroke")
stroke.Color     = Color3.fromRGB(168, 85, 247)
stroke.Thickness = 1
stroke.Parent    = frame

local function make_label(text, y, color, size)
    local l = Instance.new("TextLabel")
    l.Size                   = UDim2.new(1, -16, 0, 18)
    l.Position               = UDim2.new(0, 8, 0, y)
    l.BackgroundTransparency = 1
    l.TextXAlignment         = Enum.TextXAlignment.Left
    l.TextColor3             = color
    l.Font                   = Enum.Font.GothamBold
    l.TextSize               = size or 11
    l.Text                   = text
    l.Parent                 = frame
    return l
end

make_label("BALL TELEMETRY", 6, Color3.fromRGB(235, 215, 255), 11)
local speed_lbl = make_label("VELOCITY: 0", 28, Color3.fromRGB(150, 135, 180))
local peak_lbl  = make_label("PEAK: 0",     48, Color3.fromRGB(150, 135, 180))
local dist_lbl  = make_label("DIST: 0",     68, Color3.fromRGB(150, 135, 180))

RunService.Heartbeat:Connect(function()
    speed_lbl.Text = string.format("VELOCITY: %.0f studs/s", telemetry.speed)
    peak_lbl.Text  = string.format("PEAK: %.0f studs/s",     telemetry.peak)
    dist_lbl.Text  = string.format("DIST: %.0f studs",       telemetry.dist)
end)

-- HUD drag
local dragging, drag_start, start_pos
frame.InputBegan:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging   = true
        drag_start = i.Position
        start_pos  = frame.Position
    end
end)
UserInputService.InputChanged:Connect(function(i)
    if dragging and i.UserInputType == Enum.UserInputType.MouseMovement then
        local d = i.Position - drag_start
        frame.Position = UDim2.new(
            start_pos.X.Scale, start_pos.X.Offset + d.X,
            start_pos.Y.Scale, start_pos.Y.Offset + d.Y)
    end
end)
UserInputService.InputEnded:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.MouseButton1 then dragging = false end
end)

print("[bb] loaded v" .. SCRIPT_VERSION ..
      " — remote:", parry_remote and parry_remote:GetFullName() or "NOT FOUND")
