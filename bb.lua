--[[ Blade Ball — minimal autoparry with BAC token bypass
     No UI, no ESP, no notifications.
     Requires full sUNC executor (Wave, Delta, AWP). Xeno 40% sUNC fails on hookfunction.
     Toggle: K key
     Prints to console: [autoparry] ready / ON / OFF ]]

-- ═══ 1. HOOK BYPASS (debug.info + getfenv) ═══
do
    local ok = pcall(function()
        local old_dinfo
        old_dinfo = hookfunction(getrenv().debug.info, function(f, t)
            if type(f) == "function" then return "[C]" end
            if f == 4 and t == "s" then return "ReplicatedStorage.Controllers.SwordsController " end
            return old_dinfo(f, t)
        end)
        local old_gfenv
        old_gfenv = hookfunction(getrenv().getfenv, function(l)
            if l ~= nil and type(l) == "number" and l >= 1 and l <= 10 then
                return old_gfenv(10)
            end
            return old_gfenv(l)
        end)
    end)
    if not ok then warn("[autoparry] hook bypass FAILED — executor lacks hookfunction") end
end

-- ═══ 2. STATE ═══
local Players           = game:GetService("Players")
local RunService        = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService  = game:GetService("UserInputService")

local lp = Players.LocalPlayer
local enabled = false
local ready = false

local keyTable, transformFn, netModule, remoteId, parryHash, parryRemote

-- ═══ 3. UPValue EXTRACTION ═══
task.spawn(function()
    local ok, err = pcall(function()
        local Controllers = ReplicatedStorage:WaitForChild("Controllers", 15)
        if not Controllers then warn("[autoparry] Controllers not found"); return end

        local SC
        for _, c in ipairs(Controllers:GetChildren()) do
            if c.Name:sub(1, 16) == "SwordsController" then SC = c; break end
        end
        if not SC then warn("[autoparry] SwordsController not found"); return end

        local PRY = SC:WaitForChild("PRY", 15)
        if not PRY then warn("[autoparry] PRY not found"); return end

        local ParryFunction = require(PRY)
        local getupvals = debug.getupvalues or getupvalues
        if not getupvals then warn("[autoparry] no getupvalues"); return end

        local ups = getupvals(ParryFunction)
        if not ups or #ups < 8 then warn("[autoparry] upvalue count mismatch:", #ups or 0); return end

        keyTable    = ups[3]
        transformFn = ups[4]
        netModule   = ups[6]
        remoteId    = ups[7]
        parryHash   = ups[8]

        local rok = pcall(function() parryRemote = netModule:RemoteEvent(remoteId) end)
        if not rok or not parryRemote then warn("[autoparry] remote resolve failed"); return end

        ready = true
        warn("[autoparry] ready — press K")
    end)
    if not ok then warn("[autoparry] init error:", tostring(err)) end
end)

-- ═══ 4. TOKEN GENERATION ═══
local function build_token(currentKey)
    local tok, transformed = pcall(transformFn, currentKey, "TIME")
    if not tok or not transformed then
        tok, transformed = pcall(transformFn, currentKey)
        if not tok or not transformed then return nil end
    end

    local serverTime = workspace:GetServerTimeNow() * 100
    local timeStr = tostring(math.floor(serverTime))
    local tc = {}
    for i = 1, #timeStr do
        local ki = (i - 1) % #transformed + 1
        local kb = string.byte(transformed, ki)
        local tb = (string.byte(timeStr, i) + i) % bit32.bxor(31, 287)
        tc[i] = string.char(bit32.bxor(tb, kb))
    end
    return table.concat(tc)
end

-- ═══ 5. FIRE PARRY ═══
local function get_ball()
    local balls = workspace:FindFirstChild("Balls")
    if not balls then return nil end
    for _, b in ipairs(balls:GetChildren()) do
        if b:GetAttribute("realBall") then return b end
    end
end

local function fire_parry()
    if not ready or not parryRemote or not keyTable then return false end

    local keyIndex = keyTable[3]
    local currentKey = keyTable[1] and keyTable[1][keyIndex]
    if not currentKey then return false end

    local token = build_token(currentKey)
    if not token then return false end

    local cam = workspace.CurrentCamera
    local char = lp.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    if not hrp or not cam then return false end

    local ball = get_ball()
    local curveCFrame = hrp.CFrame
    local screenPositions = {}
    if ball then
        local sp = cam:WorldToScreenPoint(ball.Position)
        screenPositions[1] = Vector2.new(sp.X, sp.Y)
    end
    local mouseLocation = UserInputService:GetMouseLocation()

    pcall(function()
        parryRemote:FireServer(
            parryHash,
            currentKey,
            token,
            0.5,
            curveCFrame,
            screenPositions,
            mouseLocation,
            false
        )
    end)
    return true
end

-- ═══ 6. TRIGGER LOOP ═══
local lastFire = 0
local rampStart = tick()

RunService.PreSimulation:Connect(function()
    if not enabled or not ready then return end

    -- 5s ramp-up after enable, then 5-15s at 30% rate
    local el = tick() - rampStart
    if el < 5 then return end
    if el < 15 and math.random() > 0.3 then return end

    local ball = get_ball()
    local char = lp.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    if not ball or not hrp then return end

    if ball:GetAttribute("target") ~= lp.Name then return end

    local zoomies = ball:FindFirstChild("zoomies")
    if not zoomies or not zoomies:IsA("BodyVelocity") then return end

    local speed = zoomies.VectorVelocity.Magnitude
    if speed < 1 then return end

    local dist = (hrp.Position - ball.Position).Magnitude
    if dist / speed > 0.55 then return end

    local now = tick()
    local next_delay = 0.14 + math.random() * 0.06  -- 140-200ms jitter
    if now - lastFire < next_delay then return end
    lastFire = now

    fire_parry()
end)

-- ═══ 7. TOGGLE ═══
UserInputService.InputBegan:Connect(function(input, gp)
    if gp then return end
    if input.KeyCode == Enum.KeyCode.K then
        enabled = not enabled
        rampStart = tick()
        print("[autoparry]", enabled and "ON" or "OFF")
    end
end)

print("[autoparry] loaded — press K to toggle. waiting for PRY module...")
