local ws = game:GetService("Workspace")
local rs = game:GetService("RunService")
local uis = game:GetService("UserInputService")
local pps = game:GetService("ProximityPromptService")
local plrs = game:GetService("Players")
local lighting = game:GetService("Lighting")
local cg = game:GetService("CoreGui")

local cam = ws.CurrentCamera
local lplr = plrs.LocalPlayer

local toggles = {
    AimAssist = false,
    ESP = false,
    PlayerESP = false,
    Hitboxes = false,
    Fullbright = false,
    InstantInteract = false,
    DelCorpses = false,
    Speed = false,
    HealthBars = true,
    InfAmmo = false,
    -- 优化
    LowVisuals = false,
    InstanceOptimizer = false,
    ParticleCap = false,
    UltraPotato = false,
}

local cfg = {
    aimStrength = 0.5,
    fov = 60,
    targetPart = "Head",
    maxDist = 500,
    delCorpses = true,
    maxEsp = 10,
    espFill = Color3.fromRGB(255, 0, 0),
    espOutline = Color3.fromRGB(255, 255, 255),
    fillTrans = 0.5,
    outTrans = 0,
    scanRate = 0.5,
    speed = 16,
}

local hitboxCfg = {
    enabled = true,
    part = "Head",
    size = Vector3.new(2, 2, 2),
    show = true,
    color = BrickColor.new("Bright red"),
    trans = 0.7,
    refreshRate = 1
}

-- ===== 界面初始化 =====
local gui = Instance.new("ScreenGui")
gui.Name = "OmniMenu"
gui.Parent = cg
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.ResetOnSpawn = false

local main = Instance.new("Frame")
main.Name = "main"
main.Parent = gui
main.BackgroundColor3 = Color3.fromRGB(28, 28, 33)
main.BorderSizePixel = 0
main.Position = UDim2.new(0.05, 0, 0.2, 0)
main.Size = UDim2.new(0, 220, 0, 460)
main.Active = true
main.Draggable = true
main.ClipsDescendants = true

local mainCorner = Instance.new("UICorner")
mainCorner.CornerRadius = UDim.new(0, 10)
mainCorner.Parent = main

local mainStroke = Instance.new("UIStroke")
mainStroke.Color = Color3.fromRGB(60, 60, 72)
mainStroke.Thickness = 1
mainStroke.Transparency = 0.4
mainStroke.Parent = main

local title = Instance.new("TextLabel")
title.Parent = main
title.BackgroundColor3 = Color3.fromRGB(22, 22, 27)
title.Size = UDim2.new(1, 0, 0, 36)
title.Font = Enum.Font.GothamBold
title.Text = "  辅助菜单"
title.TextColor3 = Color3.fromRGB(235, 235, 240)
title.TextSize = 14
title.BorderSizePixel = 0
title.TextXAlignment = Enum.TextXAlignment.Left

local minBtn = Instance.new("TextButton")
minBtn.Parent = main
minBtn.BackgroundColor3 = Color3.fromRGB(60, 60, 72)
minBtn.Position = UDim2.new(1, -32, 0, 6)
minBtn.Size = UDim2.new(0, 24, 0, 24)
minBtn.Font = Enum.Font.GothamBold
minBtn.Text = "−"
minBtn.TextColor3 = Color3.fromRGB(235, 235, 240)
minBtn.TextSize = 16
minBtn.BorderSizePixel = 0
minBtn.AutoButtonColor = false
minBtn.ZIndex = 10

local minCorner = Instance.new("UICorner")
minCorner.CornerRadius = UDim.new(0, 6)
minCorner.Parent = minBtn

local scroll = Instance.new("ScrollingFrame")
scroll.Name = "Scroll"
scroll.Parent = main
scroll.BackgroundTransparency = 1
scroll.BorderSizePixel = 0
scroll.Position = UDim2.new(0, 0, 0, 42)
scroll.Size = UDim2.new(1, 0, 1, -46)
scroll.CanvasSize = UDim2.new(0, 0, 0, 0)
scroll.ScrollBarThickness = 3
scroll.ScrollBarImageColor3 = Color3.fromRGB(80, 80, 95)
scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y

local layout = Instance.new("UIListLayout")
layout.Parent = scroll
layout.Padding = UDim.new(0, 6)
layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
layout.SortOrder = Enum.SortOrder.LayoutOrder

local isMin = false
local origSize = main.Size

minBtn.MouseButton1Click:Connect(function()
    isMin = not isMin
    if isMin then
        origSize = main.Size
        scroll.Visible = false
        title.Visible = false
        main.Size = UDim2.new(0, 36, 0, 36)
        minBtn.Position = UDim2.new(0, 6, 0, 6)
        minBtn.Text = "+"
        minBtn.BackgroundColor3 = Color3.fromRGB(60, 170, 90)
    else
        main.Size = origSize
        scroll.Visible = true
        title.Visible = true
        minBtn.Position = UDim2.new(1, -32, 0, 6)
        minBtn.Text = "−"
        minBtn.BackgroundColor3 = Color3.fromRGB(60, 60, 72)
    end
end)

-- 分组标题
local function createSection(name)
    local lbl = Instance.new("TextLabel")
    lbl.Parent = scroll
    lbl.BackgroundTransparency = 1
    lbl.Size = UDim2.new(0.9, 0, 0, 20)
    lbl.Font = Enum.Font.GothamBold
    lbl.Text = "  " .. name
    lbl.TextColor3 = Color3.fromRGB(130, 130, 145)
    lbl.TextSize = 11
    lbl.TextXAlignment = Enum.TextXAlignment.Left
    lbl.BorderSizePixel = 0
end

local function createToggle(name, key)
    local row = Instance.new("TextButton")
    row.Size = UDim2.new(0.9, 0, 0, 36)
    row.BackgroundColor3 = Color3.fromRGB(38, 38, 44)
    row.BorderSizePixel = 0
    row.Text = ""
    row.AutoButtonColor = false
    row.Parent = scroll
    local rc = Instance.new("UICorner")
    rc.CornerRadius = UDim.new(0, 8)
    rc.Parent = row

    local lbl = Instance.new("TextLabel")
    lbl.BackgroundTransparency = 1
    lbl.Position = UDim2.new(0, 12, 0, 0)
    lbl.Size = UDim2.new(1, -66, 1, 0)
    lbl.Font = Enum.Font.Gotham
    lbl.Text = name
    lbl.TextColor3 = Color3.fromRGB(235, 235, 240)
    lbl.TextSize = 13
    lbl.TextXAlignment = Enum.TextXAlignment.Left
    lbl.Parent = row

    local sw = Instance.new("Frame")
    sw.Size = UDim2.new(0, 40, 0, 20)
    sw.Position = UDim2.new(1, -52, 0.5, -10)
    sw.BackgroundColor3 = Color3.fromRGB(60, 60, 72)
    sw.BorderSizePixel = 0
    sw.Parent = row
    local swc = Instance.new("UICorner")
    swc.CornerRadius = UDim.new(1, 0)
    swc.Parent = sw

    local knob = Instance.new("Frame")
    knob.Size = UDim2.new(0, 16, 0, 16)
    knob.Position = UDim2.new(0, 2, 0.5, -8)
    knob.BackgroundColor3 = Color3.fromRGB(235, 235, 240)
    knob.BorderSizePixel = 0
    knob.Parent = sw
    local kc = Instance.new("UICorner")
    kc.CornerRadius = UDim.new(1, 0)
    kc.Parent = knob

    local function refresh()
        if toggles[key] then
            sw.BackgroundColor3 = Color3.fromRGB(60, 170, 90)
            knob.Position = UDim2.new(1, -18, 0.5, -8)
        else
            sw.BackgroundColor3 = Color3.fromRGB(60, 60, 72)
            knob.Position = UDim2.new(0, 2, 0.5, -8)
        end
    end
    refresh()

    row.MouseButton1Click:Connect(function()
        toggles[key] = not toggles[key]
        refresh()
        if key == "ESP" and not toggles.ESP then
            for _, v in ipairs(ws:GetDescendants()) do
                if v.Name == "NPCHighlight" then v:Destroy() end
            end
        end
    end)
end

local function createSlider(name, minV, maxV, def, cb)
    local row = Instance.new("Frame")
    row.Size = UDim2.new(0.9, 0, 0, 44)
    row.BackgroundColor3 = Color3.fromRGB(38, 38, 44)
    row.BorderSizePixel = 0
    row.Parent = scroll
    local rc = Instance.new("UICorner")
    rc.CornerRadius = UDim.new(0, 8)
    rc.Parent = row

    local lbl = Instance.new("TextLabel")
    lbl.BackgroundTransparency = 1
    lbl.Position = UDim2.new(0, 12, 0, 5)
    lbl.Size = UDim2.new(1, -70, 0, 16)
    lbl.Font = Enum.Font.Gotham
    lbl.Text = name
    lbl.TextColor3 = Color3.fromRGB(235, 235, 240)
    lbl.TextSize = 12
    lbl.TextXAlignment = Enum.TextXAlignment.Left
    lbl.Parent = row

    local valLbl = Instance.new("TextLabel")
    valLbl.BackgroundTransparency = 1
    valLbl.Position = UDim2.new(1, -60, 0, 5)
    valLbl.Size = UDim2.new(0, 48, 0, 16)
    valLbl.Font = Enum.Font.Gotham
    valLbl.Text = tostring(def)
    valLbl.TextColor3 = Color3.fromRGB(150, 150, 165)
    valLbl.TextSize = 12
    valLbl.TextXAlignment = Enum.TextXAlignment.Right
    valLbl.Parent = row

    local back = Instance.new("Frame")
    back.BackgroundColor3 = Color3.fromRGB(22, 22, 27)
    back.Position = UDim2.new(0, 12, 0, 30)
    back.Size = UDim2.new(1, -24, 0, 6)
    back.BorderSizePixel = 0
    back.Parent = row
    local bc = Instance.new("UICorner")
    bc.CornerRadius = UDim.new(1, 0)
    bc.Parent = back

    local fill = Instance.new("Frame")
    fill.BackgroundColor3 = Color3.fromRGB(60, 170, 90)
    fill.Size = UDim2.new((def - minV) / (maxV - minV), 0, 1, 0)
    fill.BorderSizePixel = 0
    fill.Parent = back
    local fc = Instance.new("UICorner")
    fc.CornerRadius = UDim.new(1, 0)
    fc.Parent = fill

    local dragging = false
    local function update(input)
        local pos = math.clamp((input.Position.X - back.AbsolutePosition.X) / back.AbsoluteSize.X, 0, 1)
        fill.Size = UDim2.new(pos, 0, 1, 0)
        local val = minV + (maxV - minV) * pos
        val = math.floor(val * 100) / 100
        valLbl.Text = tostring(val)
        if cb then cb(val) end
    end

    back.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            update(input)
        end
    end)

    uis.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end)

    uis.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
            update(input)
        end
    end)
end

-- ===== 菜单项 =====
createSection("常规")
createToggle("自瞄辅助", "AimAssist")
createToggle("NPC 透视", "ESP")
createToggle("玩家透视", "PlayerESP")
createToggle("大碰撞箱", "Hitboxes")
createToggle("全亮", "Fullbright")
createToggle("瞬间交互", "InstantInteract")
createToggle("清理尸体", "DelCorpses")
createToggle("移速修改", "Speed")
createToggle("血量显示", "HealthBars")
createToggle("无限子弹", "InfAmmo")

createSection("参数设置")
createSlider("自瞄强度", 0.01, 1.0, cfg.aimStrength, function(v) cfg.aimStrength = v end)
createSlider("视野范围", 10, 300, cfg.fov, function(v) cfg.fov = v end)
createSlider("碰撞箱尺寸", 1, 20, hitboxCfg.size.X, function(v) hitboxCfg.size = Vector3.new(v, v, v) end)
createSlider("行走速度", 1, 100, cfg.speed, function(v) cfg.speed = v end)

createSection("性能优化")
createToggle("低画质", "LowVisuals")
createToggle("实例优化", "InstanceOptimizer")
createToggle("粒子限制", "ParticleCap")
createToggle("极致土豆", "UltraPotato")

uis.InputBegan:Connect(function(input, gpe)
    if not gpe and input.KeyCode == Enum.KeyCode.RightControl then
        main.Visible = not main.Visible
    end
end)

-- ===== 移速修改 =====
local lastSpeed = false

uis.InputBegan:Connect(function(input, gpe)
    if input.KeyCode == Enum.KeyCode.LeftShift or input.KeyCode == Enum.KeyCode.RightShift then
        if toggles.Speed then
            local hum = lplr.Character and lplr.Character:FindFirstChildOfClass("Humanoid")
            if hum then hum.WalkSpeed = 16 end
        end
    end
end)

uis.InputEnded:Connect(function(input)
    if input.KeyCode == Enum.KeyCode.LeftShift or input.KeyCode == Enum.KeyCode.RightShift then
        if toggles.Speed then
            local hum = lplr.Character and lplr.Character:FindFirstChildOfClass("Humanoid")
            if hum then hum.WalkSpeed = cfg.speed end
        end
    end
end)

rs.Heartbeat:Connect(function()
    local char = lplr.Character
    if not char then return end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if not hum then return end

    if toggles.Speed ~= lastSpeed then
        lastSpeed = toggles.Speed
        if not toggles.Speed then
            hum.WalkSpeed = 16
        end
    end

    local shiftHeld = uis:IsKeyDown(Enum.KeyCode.LeftShift) or uis:IsKeyDown(Enum.KeyCode.RightShift)
    if toggles.Speed and not shiftHeld then
        hum.WalkSpeed = cfg.speed
    end
end)

-- ===== 瞬间交互 =====
local validTargets = {}

pps.PromptShown:Connect(function(prompt)
    if toggles.InstantInteract then
        prompt.HoldDuration = 0
    end
end)

-- ===== NPC 透视 =====
local function applyEsp(model)
    if not toggles.ESP then return end
    local hl = model:FindFirstChild("NPCHighlight")
    if not hl then
        hl = Instance.new("Highlight")
        hl.Name = "NPCHighlight"
        hl.Parent = model
    end
    hl.FillColor = cfg.espFill
    hl.OutlineColor = cfg.espOutline
    hl.FillTransparency = cfg.fillTrans
    hl.OutlineTransparency = cfg.outTrans
    hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
end

-- ===== 玩家透视 =====
local function applyPlayerESP(state)
    for _, plr in ipairs(plrs:GetPlayers()) do
        if plr == lplr then continue end
        local char = plr.Character
        if not char then continue end
        local hl = char:FindFirstChild("PlayerHighlight")
        if state then
            if not hl then
                hl = Instance.new("Highlight")
                hl.Name = "PlayerHighlight"
                hl.FillColor = Color3.fromRGB(0, 120, 255)
                hl.OutlineColor = Color3.fromRGB(255, 255, 255)
                hl.FillTransparency = 0.5
                hl.OutlineTransparency = 0
                hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
                hl.Parent = char
            end
        else
            if hl then hl:Destroy() end
        end
    end
end

plrs.PlayerAdded:Connect(function(plr)
    plr.CharacterAdded:Connect(function(char)
        if not toggles.PlayerESP then return end
        task.wait(0.5)
        local hl = Instance.new("Highlight")
        hl.Name = "PlayerHighlight"
        hl.FillColor = Color3.fromRGB(0, 120, 255)
        hl.OutlineColor = Color3.fromRGB(255, 255, 255)
        hl.FillTransparency = 0.5
        hl.OutlineTransparency = 0
        hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
        hl.Parent = char
    end)
end)

local lastPlayerESP = false
rs.Heartbeat:Connect(function()
    if toggles.PlayerESP ~= lastPlayerESP then
        lastPlayerESP = toggles.PlayerESP
        applyPlayerESP(toggles.PlayerESP)
    end
end)

-- ===== 准星 =====
local crossX = Drawing.new("Line")
local crossY = Drawing.new("Line")
crossX.Visible, crossY.Visible = true, true
crossX.Thickness, crossY.Thickness = 2, 2
crossX.Color, crossY.Color = Color3.fromRGB(255, 255, 255), Color3.fromRGB(255, 255, 255)

local function refreshTargets()
    if not (toggles.ESP or toggles.HealthBars) then return end
    local tTargets = {}
    local inRange = {}
    local pPos = cam.CFrame.Position

    if lplr.Character and lplr.Character:FindFirstChild("HumanoidRootPart") then
        pPos = lplr.Character.HumanoidRootPart.Position
    end

    for _, obj in ipairs(ws:GetChildren()) do
        if not obj:IsA("Model") then continue end
        if plrs:GetPlayerFromCharacter(obj) then continue end

        local root = obj.PrimaryPart or obj:FindFirstChild("HumanoidRootPart")
        local objPos = root and root.Position
        local dist = objPos and (objPos - pPos).Magnitude or math.huge

        if dist > cfg.maxDist then
            local old = obj:FindFirstChild("NPCHighlight")
            if old then old:Destroy() end
            continue
        end

        local hum = obj:FindFirstChildOfClass("Humanoid")
        if hum then
            if toggles.DelCorpses and hum.Health <= 0 then continue end

            local part = obj:FindFirstChild(cfg.targetPart)
            if hum.Health > 0 and part and not obj:FindFirstChild("REVIVE") then
                inRange[#inRange + 1] = {model = obj, dist = dist}
            else
                local old = obj:FindFirstChild("NPCHighlight")
                if old then old:Destroy() end
            end
        end
    end

    table.sort(inRange, function(a, b) return a.dist < b.dist end)

    for i, data in ipairs(inRange) do
        tTargets[#tTargets + 1] = data.model
        if i <= cfg.maxEsp then
            applyEsp(data.model)
        else
            local old = data.model:FindFirstChild("NPCHighlight")
            if old then old:Destroy() end
        end
    end
    validTargets = tTargets
end

-- ===== 尸体清理循环 =====
task.spawn(function()
    while true do
        if toggles.DelCorpses then
            for _, obj in ipairs(ws:GetChildren()) do
                if obj:IsA("Model") then
                    local hum = obj:FindFirstChildOfClass("Humanoid")
                    if hum and hum.Health <= 0 then
                        obj:Destroy()
                    end
                end
            end
        end
        task.wait(0.1)
    end
end)

-- ===== 目标扫描循环 =====
task.spawn(function()
    while true do
        refreshTargets()
        task.wait(cfg.scanRate)
    end
end)

-- ===== 自瞄 =====
rs.RenderStepped:Connect(function(dt)
    local center = Vector2.new(cam.ViewportSize.X / 2, cam.ViewportSize.Y / 2)

    crossX.From = Vector2.new(center.X - 10, center.Y)
    crossX.To = Vector2.new(center.X + 10, center.Y)
    crossY.From = Vector2.new(center.X, center.Y - 10)
    crossY.To = Vector2.new(center.X, center.Y + 10)

    if not toggles.AimAssist then
        crossX.Color, crossY.Color = Color3.fromRGB(255, 255, 255), Color3.fromRGB(255, 255, 255)
        return
    end

    local bestTorso = nil
    local shortest = cfg.fov
    local ignore = { lplr.Character }

    for _, npc in ipairs(validTargets) do
        ignore[#ignore + 1] = npc
    end

    for _, npc in ipairs(validTargets) do
        local torso = npc:FindFirstChild(cfg.targetPart)
        if torso then
            local sPos, onScreen = cam:WorldToViewportPoint(torso.Position)
            if onScreen then
                local dist = (Vector2.new(sPos.X, sPos.Y) - center).Magnitude
                if dist < shortest then
                    local obscuring = cam:GetPartsObscuringTarget({ torso.Position }, ignore)
                    local blocked = false
                    for _, part in ipairs(obscuring) do
                        local parent = part.Parent
                        local parentName = parent and parent.Name:lower() or ""
                        local isDoor = parentName:find("wooden door") or part.Name:lower():find("door")
                        if isDoor then continue end

                        local isGui = false
                        local guiCheck = part.Parent
                        while guiCheck and guiCheck ~= ws do
                            if guiCheck:IsA("GuiObject") or guiCheck:IsA("BasePlayerGui") or guiCheck:IsA("ScreenGui") then
                                isGui = true
                                break
                            end
                            guiCheck = guiCheck.Parent
                        end
                        if isGui then continue end

                        local ancestor = part.Parent
                        local inRoom = false
                        while ancestor and ancestor ~= ws do
                            local n = ancestor.Name:lower()
                            if ancestor:IsA("Model") and (n:find("room") or n:find("start") or n:find("bossfight")) then
                                inRoom = true
                                break
                            end
                            ancestor = ancestor.Parent
                        end

                        if inRoom then
                            blocked = true
                            break
                        end
                    end
                    if not blocked then
                        bestTorso = torso
                        shortest = dist
                    end
                end
            end
        end
    end

    if bestTorso then
        crossX.Color, crossY.Color = Color3.fromRGB(255, 0, 0), Color3.fromRGB(255, 0, 0)
        local root = bestTorso.Parent and bestTorso.Parent:FindFirstChild("HumanoidRootPart")
        local vel = root and root.AssemblyLinearVelocity or Vector3.zero
        local pingComp = 0.055
        local predictedPos = bestTorso.Position + vel * pingComp

        local sPos = cam:WorldToViewportPoint(predictedPos)
        local dx = sPos.X - center.X
        local dy = sPos.Y - center.Y
        local dist2D = math.sqrt(dx * dx + dy * dy)

        if dist2D > 0.5 then
            local distScale = math.clamp(dist2D / 80, 0.65, 1.0)
            local strength = cfg.aimStrength * distScale

            if mousemoverel and not uis.TouchEnabled then
                mousemoverel(dx * strength, dy * strength)
            else
                local lerpAlpha = math.clamp(strength * dt * 18, 0, 0.5)
                local targetCF = CFrame.new(cam.CFrame.Position, predictedPos)
                cam.CFrame = cam.CFrame:Lerp(targetCF, lerpAlpha)
            end
        end
    else
        crossX.Color, crossY.Color = Color3.fromRGB(255, 255, 255), Color3.fromRGB(255, 255, 255)
    end
end)

-- ===== 碰撞箱 =====
task.spawn(function()
    while true do
        for _, obj in ipairs(ws:GetChildren()) do
            if plrs:GetPlayerFromCharacter(obj) then continue end
            if obj:IsA("Model") then
                local hum = obj:FindFirstChildOfClass("Humanoid")
                local tPart = obj:FindFirstChild(hitboxCfg.part)

                if tPart then
                    if toggles.Hitboxes and hum and hum.Health > 0 then
                        if not tPart:GetAttribute("OrigSize") then
                            tPart:SetAttribute("OrigSize", tPart.Size)
                            tPart:SetAttribute("OrigTrans", tPart.Transparency)
                            tPart:SetAttribute("OrigColor", tPart.BrickColor.Name)
                        end
                        if tPart.Size ~= hitboxCfg.size then
                            tPart.Size = hitboxCfg.size
                            tPart.CanCollide = false
                            tPart.Massless = true
                            if hitboxCfg.show then
                                tPart.Transparency = hitboxCfg.trans
                                tPart.BrickColor = hitboxCfg.color
                            end
                        end
                    elseif not toggles.Hitboxes then
                        if tPart:GetAttribute("OrigSize") and tPart.Size ~= tPart:GetAttribute("OrigSize") then
                            tPart.Size = tPart:GetAttribute("OrigSize")
                            tPart.Transparency = tPart:GetAttribute("OrigTrans")
                            tPart.BrickColor = BrickColor.new(tPart:GetAttribute("OrigColor"))
                        end
                    end
                end
            end
        end
        task.wait(hitboxCfg.refreshRate)
    end
end)

-- ===== 全亮 =====
lighting.Changed:Connect(function()
    if not toggles.Fullbright then return end
    lighting.Brightness = 2
    lighting.ClockTime = 14
    lighting.FogEnd = 100000
    lighting.GlobalShadows = false
    lighting.Ambient = Color3.fromRGB(178, 178, 178)
    lighting.OutdoorAmbient = Color3.fromRGB(178, 178, 178)
end)

-- ===== AI 状态禁用 =====
task.spawn(function()
    local bannedStates = {
        Enum.HumanoidStateType.Climbing,
        Enum.HumanoidStateType.Swimming,
        Enum.HumanoidStateType.FallingDown,
        Enum.HumanoidStateType.Ragdoll
    }
    while true do
        task.wait(2)
        local i = 0
        for _, obj in ipairs(ws:GetDescendants()) do
            if obj:IsA("Humanoid") and not plrs:GetPlayerFromCharacter(obj.Parent) then
                if obj.Health > 0 then
                    for _, state in ipairs(bannedStates) do
                        obj:SetStateEnabled(state, false)
                    end
                end
            end
            i += 1
            if i % 50 == 0 then task.wait() end
        end
    end
end)

-- ===== 低画质 =====
local lastLowVisuals = false
local function applyLowVisuals(state)
    lighting.GlobalShadows = not state
    for _, v in ipairs(lighting:GetChildren()) do
        if v:IsA("BlurEffect") or v:IsA("BloomEffect") or v:IsA("SunRaysEffect") then
            v.Enabled = not state
        end
    end
end

rs.Heartbeat:Connect(function()
    if toggles.LowVisuals ~= lastLowVisuals then
        lastLowVisuals = toggles.LowVisuals
        applyLowVisuals(toggles.LowVisuals)
    end
end)

-- ===== 实例优化 =====
task.spawn(function()
    while true do
        task.wait(5)
        if not toggles.InstanceOptimizer then continue end
        local i = 0
        for _, v in ipairs(ws:GetDescendants()) do
            if v:IsA("MeshPart") or v:IsA("UnionOperation") then
                v.RenderFidelity = Enum.RenderFidelity.Performance
                local isDebris = not v.Anchored
                    and v.Size.Magnitude < 4
                    and not v.Parent:FindFirstChildOfClass("Humanoid")
                    and not plrs:GetPlayerFromCharacter(v.Parent)
                if isDebris then
                    v.CollisionFidelity = Enum.CollisionFidelity.Box
                end
            end
            if v:IsA("BasePart") and not v.Anchored then
                local sz = v.Size
                if sz.X < 1 and sz.Y < 1 and sz.Z < 1 then
                    v.CanTouch = false
                    v.CanQuery = false
                end
            end
            i += 1
            if i % 100 == 0 then task.wait() end
        end
    end
end)

-- ===== 粒子限制 =====
local cachedRates = setmetatable({}, {__mode = "k"})

local function applyParticleCap(state)
    for _, v in ipairs(ws:GetDescendants()) do
        if v:IsA("ParticleEmitter") then
            if state then
                cachedRates[v] = v.Rate
                v.Rate = 5
            else
                if cachedRates[v] then
                    v.Rate = cachedRates[v]
                    cachedRates[v] = nil
                end
            end
        end
    end
end

local lastParticleCap = false
rs.Heartbeat:Connect(function()
    if toggles.ParticleCap ~= lastParticleCap then
        lastParticleCap = toggles.ParticleCap
        applyParticleCap(toggles.ParticleCap)
    end
end)

-- ===== 极致土豆 =====
local cachedTextures = setmetatable({}, {__mode = "k"})

local function applyUltraPotato(state)
    for _, v in ipairs(ws:GetDescendants()) do
        if v:IsA("Texture") or v:IsA("Decal") then
            if state then
                cachedTextures[v] = v.Texture
                v.Texture = ""
            else
                if cachedTextures[v] then
                    v.Texture = cachedTextures[v]
                    cachedTextures[v] = nil
                end
            end
        end
    end
end

local lastUltraPotato = false
rs.Heartbeat:Connect(function()
    if toggles.UltraPotato ~= lastUltraPotato then
        lastUltraPotato = toggles.UltraPotato
        applyUltraPotato(toggles.UltraPotato)
    end
end)

-- ===== 血量显示 =====
local hpDrawings = {}
local selfHpBg, selfHpFill, selfHpText

if Drawing then
    selfHpBg = Drawing.new("Square")
    selfHpBg.Filled = true
    selfHpBg.Color = Color3.fromRGB(20, 20, 20)
    selfHpBg.Transparency = 0.4

    selfHpFill = Drawing.new("Square")
    selfHpFill.Filled = true

    selfHpText = Drawing.new("Text")
    selfHpText.Size = 14
    selfHpText.Center = true
    selfHpText.Outline = true
    selfHpText.OutlineColor = Color3.fromRGB(0, 0, 0)
end

local function hpColor(ratio)
    if ratio > 0.6 then
        return Color3.fromRGB(60, 200, 90)
    elseif ratio > 0.3 then
        return Color3.fromRGB(240, 200, 60)
    else
        return Color3.fromRGB(230, 60, 60)
    end
end

local function hpHideSelf()
    if selfHpBg then selfHpBg.Visible = false end
    if selfHpFill then selfHpFill.Visible = false end
    if selfHpText then selfHpText.Visible = false end
end

local function hpClearAll()
    for npc, bar in pairs(hpDrawings) do
        bar.bg:Remove()
        bar.fill:Remove()
        bar.label:Remove()
        hpDrawings[npc] = nil
    end
    hpHideSelf()
end

local function hpUpdate()
    if not Drawing then return end

    -- ESP 目标血条
    local seen = {}
    for _, npc in ipairs(validTargets) do
        seen[npc] = true
        local hum = npc:FindFirstChildOfClass("Humanoid")
        local root = npc.PrimaryPart or npc:FindFirstChild("HumanoidRootPart")
        if hum and root then
            local headPos = root.Position + Vector3.new(0, hum.HipHeight + 2.2, 0)
            local sp, onScreen = cam:WorldToViewportPoint(headPos)

            local bar = hpDrawings[npc]
            if onScreen then
                if not bar then
                    bar = {
                        bg    = Drawing.new("Square"),
                        fill  = Drawing.new("Square"),
                        label = Drawing.new("Text"),
                    }
                    bar.bg.Filled = true
                    bar.bg.Color = Color3.fromRGB(20, 20, 20)
                    bar.bg.Transparency = 0.35
                    bar.fill.Filled = true
                    bar.label.Size = 12
                    bar.label.Center = true
                    bar.label.Outline = true
                    bar.label.OutlineColor = Color3.fromRGB(0, 0, 0)
                    hpDrawings[npc] = bar
                end

                local ratio = math.clamp(hum.Health / math.max(hum.MaxHealth, 1), 0, 1)
                local barW, barH = 70, 6
                local pos = Vector2.new(sp.X - barW / 2, sp.Y)

                bar.bg.Visible = true
                bar.bg.Position = pos
                bar.bg.Size = Vector2.new(barW, barH)

                bar.fill.Visible = true
                bar.fill.Position = pos
                bar.fill.Size = Vector2.new(barW * ratio, barH)
                bar.fill.Color = hpColor(ratio)

                bar.label.Visible = true
                bar.label.Position = Vector2.new(sp.X, sp.Y - 18)
                bar.label.Text = string.format("%d / %d", math.floor(hum.Health), math.floor(hum.MaxHealth))
                bar.label.Color = hpColor(ratio)
            elseif bar then
                bar.bg.Visible = false
                bar.fill.Visible = false
                bar.label.Visible = false
            end
        end
    end

    for npc, bar in pairs(hpDrawings) do
        if not seen[npc] then
            bar.bg:Remove()
            bar.fill:Remove()
            bar.label:Remove()
            hpDrawings[npc] = nil
        end
    end

    -- 自身 HP HUD
    local char = lplr.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if not hum then
        hpHideSelf()
        return
    end

    local vp = cam.ViewportSize
    local barW, barH = 240, 14
    local pos = Vector2.new(vp.X / 2 - barW / 2, vp.Y - 84)
    local ratio = math.clamp(hum.Health / math.max(hum.MaxHealth, 1), 0, 1)
    local color = hpColor(ratio)

    selfHpBg.Visible = true
    selfHpBg.Position = pos
    selfHpBg.Size = Vector2.new(barW, barH)

    selfHpFill.Visible = true
    selfHpFill.Position = pos
    selfHpFill.Size = Vector2.new(barW * ratio, barH)
    selfHpFill.Color = color

    selfHpText.Visible = true
    selfHpText.Position = Vector2.new(vp.X / 2, vp.Y - 106)
    selfHpText.Text = string.format("生命  %d / %d", math.floor(hum.Health), math.floor(hum.MaxHealth))
    selfHpText.Color = color
end

local lastHealthBars = true
rs.RenderStepped:Connect(function()
    if toggles.HealthBars ~= lastHealthBars then
        lastHealthBars = toggles.HealthBars
        if not toggles.HealthBars then
            hpClearAll()
            return
        end
    end
    if toggles.HealthBars then
        hpUpdate()
    end
end)

-- ===== 无限子弹 =====
local function isAmmoName(n)
    n = tostring(n):lower()
    return n:find("ammo") or n:find("bullet") or n:find("clip")
        or n:find("mag") or n:find("round") or n:find("shot")
        or n:find("reserve")
end

local function refillAmmo(container)
    if not container or not container.Parent then return end
    for _, d in ipairs(container:GetDescendants()) do
        if d:IsA("IntValue") or d:IsA("NumberValue") or d:IsA("IntConstrainedValue") then
            if isAmmoName(d.Name) then
                local maxVal = d:GetAttribute("MaxAmmo") or d:GetAttribute("Max") or 999
                if type(maxVal) ~= "number" then maxVal = 999 end
                if d.Value < maxVal then d.Value = maxVal end
            end
        end
    end
    for _, attr in ipairs(container:GetAttributes()) do
        if isAmmoName(attr) then
            local cur = container:GetAttribute(attr)
            if type(cur) == "number" and cur < 999 then
                container:SetAttribute(attr, 999)
            end
        end
    end
end

task.spawn(function()
    while true do
        if toggles.InfAmmo then
            if lplr.Character then
                for _, c in ipairs(lplr.Character:GetChildren()) do
                    if c:IsA("Tool") then refillAmmo(c) end
                end
            end
            for _, attr in ipairs(lplr:GetAttributes()) do
                if isAmmoName(attr) then
                    local cur = lplr:GetAttribute(attr)
                    if type(cur) == "number" and cur < 999 then
                        lplr:SetAttribute(attr, 999)
                    end
                end
            end
            for _, obj in ipairs(ws:GetChildren()) do
                if obj:IsA("Tool") then refillAmmo(obj) end
            end
        end
        task.wait(0.05)
    end
end)

do
    if getrawmetatable and hookmetamethod and newcclosure then
        local mt = getrawmetatable(game)
        local oldNamecall = mt.__namecall
        setreadonly(mt, false)
        mt.__namecall = newcclosure(function(self, ...)
            local method = getnamecallmethod()
            if method == "FireServer" and typeof(self) == "Instance" and self:IsA("RemoteEvent") then
                local args = {...}
                local hasNum = false
                for _, v in ipairs(args) do
                    if type(v) == "number" then hasNum = true break end
                end
                if toggles.InfAmmo and hasNum then
                    local path = self.Name
                    local p = self.Parent
                    for _ = 1, 3 do
                        if not p or p == ws then break end
                        path = p.Name .. "." .. path
                        p = p.Parent
                    end
                    local matched = isAmmoName(self.Name) or (self.Parent and isAmmoName(self.Parent.Name))
                    print(string.format("[无限子弹] %s %s args=%s",
                        matched and "命中" or "候选", path,
                        tostring(args[1]) .. (#args > 1 and ("," .. tostring(args[2])) or "")))
                end
                if toggles.InfAmmo and (isAmmoName(self.Name) or (self.Parent and isAmmoName(self.Parent.Name))) then
                    for i, v in ipairs(args) do
                        if type(v) == "number" and v > 0 and v <= 100 then
                            args[i] = 999
                            break
                        end
                    end
                    return oldNamecall(self, table.unpack(args))
                end
            end
            return oldNamecall(self, ...)
        end)
        setreadonly(mt, true)
    else
        warn("[无限子弹] 执行器缺少 getrawmetatable / hookmetamethod / newcclosure，仅轮询覆盖生效")
    end
end

-- ===== F1 深度清理 =====
uis.InputBegan:Connect(function(input, gpe)
    if gpe then return end
    if input.KeyCode == Enum.KeyCode.F1 then
        local cleaned = 0
        local i = 0
        for _, v in ipairs(ws:GetChildren()) do
            if v:IsA("BasePart") and not v.Anchored and not plrs:GetPlayerFromCharacter(v.Parent) then
                v:Destroy()
                cleaned += 1
            end
            i += 1
            if i % 50 == 0 then task.wait() end
        end
        applyParticleCap(true)
        lastParticleCap = true
        toggles.ParticleCap = true
        print("深度清理完成，已移除 " .. cleaned .. " 个部件")
    end
end)
