-- [移动端适配 + 性能优化整合版]
if getgenv().UnloadAim then getgenv().UnloadAim() end

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local Camera = workspace.CurrentCamera
local LP = Players.LocalPlayer

-- ============ 性能参数 ============
local CONFIG = {
    SCAN_CHUNK          = 500,   -- 分片扫描每片节点数
    NPC_EVENT_BATCH     = 0.3,   -- DescendantAdded 批量消费间隔
    NPC_REBUILD         = 1.0,   -- NPCCache 重建间隔
    ESP_INTERVAL        = 0.25,  -- ESP 循环间隔
    TARGET_UI_INTERVAL  = 0.15,  -- 目标框刷新
    WL_REFRESH_DELAY    = 0.1,   -- 白名单 UI 节流
}

local Config = {
    Enabled = true, AimPart = "Head", BodyLock = true, WallCheck = true,
    ESP = true, FOV = 150, BulletSpeed = 1000, Prediction = false,
    PredictMode = "distance",
    PredictMultiplier = 0.4, PredictMin = 0.4, PredictMax = 1.2,
    PredictDistanceScale = 250, PredictGravity = false, BulletGravity = 196,
    ShowTargetUI = false, TeamCheck = true, ShowSelfHP = true,
    ShowESPHealth = true, QuickInteract = true, NightVision = false,
    ESPDistance = 300, AimDistance = 300,
    Hitbox = true, HitboxPart = "Head", HitboxSize = Vector3.new(7, 7, 7),
}

-- ============ 分片扫描工具 ============
local function chunkedScan(root, visitor)
    local stack = { root }
    local count = 0
    while #stack > 0 and not isUnloaded do
        local node = table.remove(stack)
        local ok, children = pcall(function() return node:GetChildren() end)
        if ok then
            for _, child in ipairs(children) do
                table.insert(stack, child)
                visitor(child)
                count += 1
                if count >= CONFIG.SCAN_CHUNK then
                    count = 0
                    task.wait()
                end
            end
        end
    end
end

-- ============ 队伍系统 Adapter ============
local function asPlayer(inst)
    if not inst or typeof(inst) ~= "Instance" then return nil end
    if inst:IsA("Player") then return inst end
    if inst:IsA("Model") then return Players:GetPlayerFromCharacter(inst) end
    return nil
end

local TeamAdapters = {
    function(inst)
        local p = asPlayer(inst)
        if p and p.Team then return "RBLX:" .. p.Team.Name end
        return nil
    end,
    function(inst)
        local candidates = {}
        local p = asPlayer(inst)
        if p then table.insert(candidates, p) end
        if p and p.Character then table.insert(candidates, p.Character) end
        table.insert(candidates, inst)
        for _, obj in ipairs(candidates) do
            for _, key in ipairs({"TeamId","TeamID","teamId","Team","team"}) do
                local v = obj:GetAttribute(key)
                if v ~= nil then return "ATTR:" .. tostring(v) end
            end
        end
        return nil
    end,
    function(inst)
        local candidates = {}
        local p = asPlayer(inst)
        if p then table.insert(candidates, p) end
        if p and p.Character then table.insert(candidates, p.Character) end
        table.insert(candidates, inst)
        for _, obj in ipairs(candidates) do
            for _, tag in ipairs(CollectionService:GetTags(obj)) do
                local id = tag:match("^[Tt]eam[:%_%-](.+)$")
                if id then return "TAG:" .. id end
            end
        end
        return nil
    end,
}

local function getTeamId(inst)
    if not inst then return nil end
    for _, adapter in ipairs(TeamAdapters) do
        local ok, id = pcall(adapter, inst)
        if ok and id then return id end
    end
    return nil
end

local teamCache = setmetatable({}, {__mode = "k"})
local function isTeammate(inst)
    if not inst then return false end
    local now = os.clock()
    local c = teamCache[inst]
    if c and (now - c.t) < 0.5 then return c.result end
    local myId = getTeamId(LP)
    local result = false
    if myId then
        local targetId = getTeamId(inst)
        result = targetId ~= nil and targetId == myId
    end
    teamCache[inst] = {t = now, result = result}
    return result
end

-- ============ 存活判定（0.15s 缓存） ============
local aliveCache = setmetatable({}, {__mode = "k"})
local function isEntityAlive(model)
    if not model or not model.Parent then return false end
    local now = os.clock()
    local c = aliveCache[model]
    if c and (now - c.t) < 0.15 then return c.alive end

    local alive = true
    local hum = model:FindFirstChildOfClass("Humanoid")
    if not hum or hum.Health <= 0 then
        alive = false
    else
        local ok, state = pcall(function() return hum:GetState() end)
        if ok and state == Enum.HumanoidStateType.Dead then
            alive = false
        else
            local attrs = {model, hum}
            local hrp = model:FindFirstChild("HumanoidRootPart")
            if hrp then table.insert(attrs, hrp) end
            for _, obj in ipairs(attrs) do
                for _, k in ipairs({"Dead","IsDead","isDead","Killed","IsKilled","DBNO"}) do
                    if obj:GetAttribute(k) == true then alive = false; break end
                end
                if not alive then break end
                for _, k in ipairs({"Alive","IsAlive","isAlive"}) do
                    if obj:GetAttribute(k) == false then alive = false; break end
                end
                if not alive then break end
                for _, k in ipairs({"Health","HP","hp"}) do
                    local v = obj:GetAttribute(k)
                    if type(v) == "number" and v <= 0 then alive = false; break end
                end
                if not alive then break end
            end
            if alive then
                for _, tag in ipairs({"Dead","Corpse","Ragdoll","Killed"}) do
                    if CollectionService:HasTag(model, tag) then alive = false; break end
                end
            end
        end
    end

    aliveCache[model] = {t = now, alive = alive}
    return alive
end

-- ============ 白名单 ============
local Whitelist = setmetatable({}, {__mode = "k"})

local function resolveEntity(inst)
    if not inst or typeof(inst) ~= "Instance" then return nil end
    if inst:IsA("Player") then return inst end
    if inst:IsA("Model") then
        return Players:GetPlayerFromCharacter(inst) or inst
    end
    if inst:IsA("BasePart") then
        local model = inst:FindFirstAncestorOfClass("Model")
        if model then return Players:GetPlayerFromCharacter(model) or model end
    end
    return nil
end

local function getEntityName(inst)
    if not inst then return "?" end
    if typeof(inst) ~= "Instance" then return tostring(inst) end
    if inst:IsA("Player") then
        return (inst.DisplayName ~= "" and inst.DisplayName) or inst.Name
    end
    return inst.Name or tostring(inst)
end

local function isWhitelisted(inst)
    local ent = resolveEntity(inst)
    return ent ~= nil and Whitelist[ent] == true
end

local Connections = {}
local function addConnection(c) table.insert(Connections, c) end
local isUnloaded = false
local activeHighlights = {}      -- model -> Highlight（缓存，避免 FindFirstChild）
local espHealthBillboards = {}   -- model -> BillboardGui（缓存）
local ButtonRegistry = {}
local NPCCache = {}              -- 数组视图，外部遍历
local NPCSet = setmetatable({}, {__mode = "k"}) -- 集合视图

-- ============ 白名单 UI 节流 ============
local wlRefreshPending = false
local function requestWLRefresh()
    if wlRefreshPending then return end
    wlRefreshPending = true
    task.delay(CONFIG.WL_REFRESH_DELAY, function()
        wlRefreshPending = false
        if _G.__refreshWhitelistUI then _G.__refreshWhitelistUI() end
    end)
end

-- ============ ESP 血条清理（注册表版） ============
local function cleanupESPHealth()
    for model, bb in pairs(espHealthBillboards) do
        if bb and bb.Parent then bb:Destroy() end
        espHealthBillboards[model] = nil
    end
end

-- ============ 交互加速（事件驱动 + 分片首次扫描） ============
local function setInteractPrompt(prompt, enable)
    if enable then
        if prompt:GetAttribute("_QI_Hold") == nil then
            prompt:SetAttribute("_QI_Hold", prompt.HoldDuration)
            prompt:SetAttribute("_QI_LoS",  prompt.RequiresLineOfSight)
        end
        prompt.HoldDuration        = 0
        prompt.RequiresLineOfSight = false
    else
        local origHold = prompt:GetAttribute("_QI_Hold")
        if origHold ~= nil then
            prompt.HoldDuration        = origHold
            prompt.RequiresLineOfSight = prompt:GetAttribute("_QI_LoS") ~= false
            prompt:SetAttribute("_QI_Hold", nil)
            prompt:SetAttribute("_QI_LoS",  nil)
        end
    end
end

local function sweepInteract(enable)
    chunkedScan(workspace, function(d)
        if d:IsA("ProximityPrompt") then
            setInteractPrompt(d, enable)
        end
    end)
end

addConnection(workspace.DescendantAdded:Connect(function(d)
    if Config.QuickInteract and d:IsA("ProximityPrompt") then
        task.defer(function() setInteractPrompt(d, true) end)
    end
end))

if Config.QuickInteract then
    task.defer(function() sweepInteract(true) end)
end

-- ============ 碰撞箱 ============
local hitboxCache = setmetatable({}, {__mode = "k"})

local function applyHitbox(part)
    if not Config.Hitbox or hitboxCache[part] then return end
    hitboxCache[part] = {
        Size = part.Size,
        Transparency = part.Transparency,
        CanCollide = part.CanCollide,
    }
    part.Size = Config.HitboxSize
    part.Transparency = 0.6
    part.CanCollide = false
end

local function cleanupHitbox(part)
    local d = hitboxCache[part]
    if not d then return end
    part.Size = d.Size
    part.Transparency = d.Transparency
    part.CanCollide = d.CanCollide
    hitboxCache[part] = nil
end

local function cleanupAllHitboxes()
    for part in pairs(hitboxCache) do
        cleanupHitbox(part)
    end
end

local function shouldSkipHitbox(model)
    if Players:GetPlayerFromCharacter(model) == LP then return true end
    if isWhitelisted(model) then return true end
    if Config.TeamCheck and isTeammate(model) then return true end
    return false
end

addConnection(LP.CharacterAdded:Connect(function(char)
    addConnection(char.DescendantRemoving:Connect(function(desc)
        if desc:IsA("BasePart") then cleanupHitbox(desc) end
    end))
end))

-- ============ 夜视 ============
local nvOriginals, nvCC = nil, nil

local function setNightVision(enable)
    if enable then
        if nvOriginals == nil then
            nvOriginals = {
                Brightness      = Lighting.Brightness,
                Ambient         = Lighting.Ambient,
                OutdoorAmbient  = Lighting.OutdoorAmbient,
                ClockTime       = Lighting.ClockTime,
                FogEnd          = Lighting.FogEnd,
                GlobalShadows   = Lighting.GlobalShadows,
            }
        end
        Lighting.Brightness     = 2
        Lighting.Ambient        = Color3.fromRGB(140, 140, 140)
        Lighting.OutdoorAmbient = Color3.fromRGB(140, 140, 140)
        Lighting.FogEnd         = math.max(Lighting.FogEnd, 1e6)
        Lighting.GlobalShadows  = false
        if not nvCC or not nvCC.Parent then
            nvCC = Instance.new("ColorCorrectionEffect")
            nvCC.Name = "NV_Brighten"
            nvCC.Brightness = 0.35
            nvCC.Contrast   = 0.15
            nvCC.Saturation = 0.1
            nvCC.Parent = Lighting
        end
        nvCC.Enabled = true
    else
        if nvOriginals then
            Lighting.Brightness     = nvOriginals.Brightness
            Lighting.Ambient        = nvOriginals.Ambient
            Lighting.OutdoorAmbient = nvOriginals.OutdoorAmbient
            Lighting.ClockTime      = nvOriginals.ClockTime
            Lighting.FogEnd         = nvOriginals.FogEnd
            Lighting.GlobalShadows  = nvOriginals.GlobalShadows
            nvOriginals = nil
        end
        if nvCC and nvCC.Parent then
            nvCC.Enabled = false
        end
    end
end

-- ============ UI 构建（与原文一致） ============
local ScreenGui = Instance.new("ScreenGui")
ScreenGui.Name = "AimAssistUI"
ScreenGui.ResetOnSpawn = false
ScreenGui.IgnoreGuiInset = true
ScreenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
local ok = pcall(function() ScreenGui.Parent = game:GetService("CoreGui") end)
if not ok then ScreenGui.Parent = LP:WaitForChild("PlayerGui") end

local FovCircle = Instance.new("Frame")
FovCircle.AnchorPoint = Vector2.new(0.5, 0.5)
FovCircle.Position = UDim2.new(0.5, 0, 0.5, 0)
FovCircle.Size = UDim2.fromOffset(Config.FOV * 2, Config.FOV * 2)
FovCircle.BackgroundTransparency = 1
FovCircle.Visible = Config.Enabled
FovCircle.Parent = ScreenGui
Instance.new("UICorner", FovCircle).CornerRadius = UDim.new(1, 0)
local FovStroke = Instance.new("UIStroke", FovCircle)
FovStroke.Color = Color3.fromRGB(0, 255, 255)
FovStroke.Thickness = 1.5
FovStroke.Transparency = 0.5

local function updateFovUI()
    FovCircle.Size = UDim2.fromOffset(Config.FOV * 2, Config.FOV * 2)
    FovCircle.Visible = Config.Enabled
end

local TargetFrame = Instance.new("Frame")
TargetFrame.Size = UDim2.new(0, 160, 0, 35)
TargetFrame.Position = UDim2.new(0.5, -80, 0.15, 0)
TargetFrame.BackgroundColor3 = Color3.fromRGB(20, 20, 20)
TargetFrame.BackgroundTransparency = 0.3
TargetFrame.BorderSizePixel = 0
TargetFrame.Visible = Config.ShowTargetUI
TargetFrame.ZIndex = 20
TargetFrame.Parent = ScreenGui
Instance.new("UICorner", TargetFrame).CornerRadius = UDim.new(0, 6)
local TF_Stroke = Instance.new("UIStroke", TargetFrame)
TF_Stroke.Color = Color3.fromRGB(0, 255, 255)
TF_Stroke.Thickness = 1.5

local TargetDisplay = Instance.new("TextLabel")
TargetDisplay.Size = UDim2.new(1, 0, 1, 0)
TargetDisplay.BackgroundTransparency = 1
TargetDisplay.TextColor3 = Color3.fromRGB(150, 150, 150)
TargetDisplay.Font = Enum.Font.GothamBold
TargetDisplay.TextSize = 14
TargetDisplay.Text = "当前瞄准: 无"
TargetDisplay.ZIndex = 21
TargetDisplay.Parent = TargetFrame

-- ============ 自身血量 HUD ============
local SelfHPFrame = Instance.new("Frame")
SelfHPFrame.Name = "SelfHPFrame"
SelfHPFrame.Size = UDim2.new(0, 220, 0, 40)
SelfHPFrame.Position = UDim2.new(0, 20, 1, -64)
SelfHPFrame.BackgroundColor3 = Color3.fromRGB(20, 20, 20)
SelfHPFrame.BackgroundTransparency = 0.3
SelfHPFrame.BorderSizePixel = 0
SelfHPFrame.Visible = Config.ShowSelfHP
SelfHPFrame.ZIndex = 40
SelfHPFrame.Parent = ScreenGui
Instance.new("UICorner", SelfHPFrame).CornerRadius = UDim.new(0, 8)
local SelfHPStroke = Instance.new("UIStroke", SelfHPFrame)
SelfHPStroke.Color = Color3.fromRGB(80, 80, 80)
SelfHPStroke.Thickness = 1

local SelfHPLabel = Instance.new("TextLabel")
SelfHPLabel.Size = UDim2.new(1, -20, 0, 14)
SelfHPLabel.Position = UDim2.new(0, 10, 0, 4)
SelfHPLabel.BackgroundTransparency = 1
SelfHPLabel.Text = "HP: -- / --"
SelfHPLabel.TextColor3 = Color3.new(1, 1, 1)
SelfHPLabel.TextStrokeTransparency = 0
SelfHPLabel.TextStrokeColor3 = Color3.new(0, 0, 0)
SelfHPLabel.Font = Enum.Font.GothamBold
SelfHPLabel.TextSize = 12
SelfHPLabel.TextXAlignment = Enum.TextXAlignment.Left
SelfHPLabel.ZIndex = 41
SelfHPLabel.Parent = SelfHPFrame

local SelfHPBg = Instance.new("Frame")
SelfHPBg.Size = UDim2.new(1, -20, 0, 12)
SelfHPBg.Position = UDim2.new(0, 10, 0, 22)
SelfHPBg.BackgroundColor3 = Color3.fromRGB(50, 50, 50)
SelfHPBg.BorderSizePixel = 0
SelfHPBg.ZIndex = 41
SelfHPBg.Parent = SelfHPFrame
Instance.new("UICorner", SelfHPBg).CornerRadius = UDim.new(1, 0)

local SelfHPFill = Instance.new("Frame")
SelfHPFill.Size = UDim2.new(1, 0, 1, 0)
SelfHPFill.BackgroundColor3 = Color3.fromRGB(0, 200, 0)
SelfHPFill.BorderSizePixel = 0
SelfHPFill.ZIndex = 42
SelfHPFill.Parent = SelfHPBg
Instance.new("UICorner", SelfHPFill).CornerRadius = UDim.new(1, 0)

task.spawn(function()
    while not isUnloaded do
        task.wait(0.1)
        if SelfHPFrame.Visible then
            local char = LP.Character
            local hum = char and char:FindFirstChildOfClass("Humanoid")
            if hum then
                local maxHP = math.max(hum.MaxHealth, 1)
                local hp = math.clamp(hum.Health, 0, maxHP)
                local ratio = hp / maxHP
                SelfHPFill.Size = UDim2.new(ratio, 0, 1, 0)
                SelfHPLabel.Text = string.format("HP: %d / %d", math.floor(hp), math.floor(maxHP))
                if ratio > 0.5 then
                    SelfHPFill.BackgroundColor3 = Color3.fromRGB(0, 200, 0)
                elseif ratio > 0.25 then
                    SelfHPFill.BackgroundColor3 = Color3.fromRGB(255, 200, 0)
                else
                    SelfHPFill.BackgroundColor3 = Color3.fromRGB(255, 50, 50)
                end
            else
                SelfHPFill.Size = UDim2.new(0, 0, 1, 0)
                SelfHPLabel.Text = "HP: -- / --"
            end
        end
    end
end)

local Panel = Instance.new("Frame")
Panel.Size = UDim2.new(0, 240, 0, 320)
Panel.Position = UDim2.new(1, -250, 0.15, 0)
Panel.BackgroundTransparency = 1
Panel.ClipsDescendants = false
Panel.Parent = ScreenGui

local BgFrame = Instance.new("Frame")
BgFrame.Size = UDim2.new(1, 0, 1, 0)
BgFrame.BackgroundColor3 = Color3.fromRGB(20, 20, 20)
BgFrame.BackgroundTransparency = 0.2
BgFrame.BorderSizePixel = 0
BgFrame.ZIndex = 1
BgFrame.Parent = Panel
Instance.new("UICorner", BgFrame).CornerRadius = UDim.new(0, 10)
local BgStroke = Instance.new("UIStroke", BgFrame)
BgStroke.Color = Color3.fromRGB(60, 60, 60)
BgStroke.Thickness = 1.5
BgStroke.Transparency = 0.5

local DragBar = Instance.new("Frame")
DragBar.Name = "DragBar"
DragBar.Size = UDim2.new(1, 0, 0, 28)
DragBar.Position = UDim2.new(0, 0, 0, 0)
DragBar.BackgroundTransparency = 1
DragBar.ZIndex = 5
DragBar.Parent = Panel

local DragHandle = Instance.new("Frame")
DragHandle.AnchorPoint = Vector2.new(0.5, 0.5)
DragHandle.Position = UDim2.new(0.5, 0, 0.5, 0)
DragHandle.Size = UDim2.new(0, 40, 0, 4)
DragHandle.BackgroundColor3 = Color3.fromRGB(100, 100, 100)
DragHandle.BackgroundTransparency = 0.3
DragHandle.BorderSizePixel = 0
DragHandle.ZIndex = 6
DragHandle.Parent = DragBar
Instance.new("UICorner", DragHandle).CornerRadius = UDim.new(1, 0)

local MainScroll = Instance.new("ScrollingFrame")
MainScroll.Size = UDim2.new(1, 0, 1, 0)
MainScroll.Position = UDim2.new(0, 0, 0, 0)
MainScroll.BackgroundTransparency = 1
MainScroll.BorderSizePixel = 0
MainScroll.ScrollBarThickness = 3
MainScroll.ScrollBarImageColor3 = Color3.fromRGB(100, 100, 100)
MainScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
MainScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
MainScroll.ZIndex = 2
MainScroll.Parent = Panel

local UIPadding = Instance.new("UIPadding", MainScroll)
UIPadding.PaddingTop = UDim.new(0, 34)
UIPadding.PaddingBottom = UDim.new(0, 12)
UIPadding.PaddingLeft = UDim.new(0, 10)
UIPadding.PaddingRight = UDim.new(0, 12)

local UIListLayout = Instance.new("UIListLayout", MainScroll)
UIListLayout.Padding = UDim.new(0, 8)
UIListLayout.SortOrder = Enum.SortOrder.LayoutOrder

local MinBtn = Instance.new("TextButton", Panel)
MinBtn.Size = UDim2.new(0, 30, 0, 30)
MinBtn.AnchorPoint = Vector2.new(0, 0)
MinBtn.Position = UDim2.new(1, 4, 0, 0)
MinBtn.BackgroundColor3 = Color3.fromRGB(40, 40, 40)
MinBtn.Text = "-"
MinBtn.TextColor3 = Color3.new(1, 1, 1)
MinBtn.TextSize = 18
MinBtn.Font = Enum.Font.GothamBold
MinBtn.AutoButtonColor = false
MinBtn.ZIndex = 10
Instance.new("UICorner", MinBtn).CornerRadius = UDim.new(1, 0)
local MinStroke = Instance.new("UIStroke", MinBtn)
MinStroke.Color = Color3.fromRGB(100, 100, 100)
MinStroke.Thickness = 1

local BallBtn = Instance.new("TextButton")
BallBtn.Size = UDim2.new(0, 45, 0, 45)
BallBtn.Position = Panel.Position
BallBtn.BackgroundColor3 = Color3.fromRGB(0, 150, 255)
BallBtn.Text = "UI"
BallBtn.TextColor3 = Color3.new(1, 1, 1)
BallBtn.TextSize = 14
BallBtn.Font = Enum.Font.GothamBold
BallBtn.AutoButtonColor = false
BallBtn.Visible = false
BallBtn.ZIndex = 10
BallBtn.Parent = ScreenGui
Instance.new("UICorner", BallBtn).CornerRadius = UDim.new(1, 0)

local NameBox

-- ============ 拖拽 ============
local dragging, dragStart, startPos, dragDistance = false, nil, nil, 0
local currentTouchedBtn, draggingGui = nil, nil

local function isPointInGui(gui, point)
    if not gui then return false end
    local cur = gui
    while cur and cur ~= ScreenGui do
        if cur:IsA("GuiObject") and not cur.Visible then return false end
        cur = cur.Parent
    end
    local pos, size = gui.AbsolutePosition, gui.AbsoluteSize
    return point.X >= pos.X and point.X <= pos.X + size.X
       and point.Y >= pos.Y and point.Y <= pos.Y + size.Y
end

addConnection(UserInputService.InputBegan:Connect(function(input)
    if input.UserInputType ~= Enum.UserInputType.MouseButton1
       and input.UserInputType ~= Enum.UserInputType.Touch then return end
    local point = input.Position
    if NameBox and isPointInGui(NameBox, point) then return end

    for _, data in ipairs(ButtonRegistry) do
        if isPointInGui(data.btn, point) then
            currentTouchedBtn = data
            dragging = true
            dragStart = point
            dragDistance = 0
            if data.btn == BallBtn then
                draggingGui = BallBtn
                startPos = BallBtn.Position
            else
                draggingGui = nil
            end
            return
        end
    end

    if isPointInGui(DragBar, point) then
        dragging = true; dragStart = point; dragDistance = 0
        draggingGui = Panel; currentTouchedBtn = nil
        startPos = Panel.Position
    elseif isPointInGui(TargetFrame, point) then
        dragging = true; dragStart = point; dragDistance = 0
        draggingGui = TargetFrame; currentTouchedBtn = nil
        startPos = TargetFrame.Position
    end
end))

addConnection(UserInputService.InputChanged:Connect(function(input)
    if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement
        or input.UserInputType == Enum.UserInputType.Touch) then
        local delta = input.Position - dragStart
        dragDistance = math.abs(delta.X) + math.abs(delta.Y)
        if draggingGui then
            draggingGui.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X,
                startPos.Y.Scale, startPos.Y.Offset + delta.Y)
        end
    end
end))

addConnection(UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType ~= Enum.UserInputType.MouseButton1
       and input.UserInputType ~= Enum.UserInputType.Touch then return end
    if dragging then
        dragging = false
        if dragDistance < 10 and currentTouchedBtn then
            currentTouchedBtn.callback()
        end
        currentTouchedBtn = nil
        draggingGui = nil
    end
end))

local function registerButton(btn, callback)
    btn.Active = false
    table.insert(ButtonRegistry, {btn = btn, callback = callback})
end

registerButton(MinBtn, function()
    Panel.Visible = false
    BallBtn.Visible = true
    BallBtn.Position = Panel.Position
end)

registerButton(BallBtn, function()
    BallBtn.Visible = false
    Panel.Visible = true
    Panel.Position = BallBtn.Position
end)

-- ============ 控件生成（与原文一致） ============
local currentLayoutOrder = 1
local function getNewOrder() currentLayoutOrder += 1 return currentLayoutOrder end

local function createToggle(labelText, initialValue, callback, parentOverride)
    local container = Instance.new("Frame")
    container.Size = UDim2.new(1, 0, 0, 30)
    container.BackgroundTransparency = 1
    container.LayoutOrder = getNewOrder()
    container.Parent = parentOverride or MainScroll

    local lbl = Instance.new("TextLabel", container)
    lbl.Size = UDim2.new(0, 150, 1, 0)
    lbl.BackgroundTransparency = 1
    lbl.Text = labelText
    lbl.TextColor3 = Color3.fromRGB(230, 230, 230)
    lbl.TextXAlignment = Enum.TextXAlignment.Left
    lbl.Font = Enum.Font.GothamBold
    lbl.TextSize = 14
    lbl.ZIndex = 2

    local toggleBtn = Instance.new("TextButton", container)
    toggleBtn.Size = UDim2.new(0, 44, 0, 24)
    toggleBtn.Position = UDim2.new(1, -48, 0.5, -12)
    toggleBtn.BackgroundColor3 = initialValue and Color3.fromRGB(0, 170, 0) or Color3.fromRGB(60, 60, 60)
    toggleBtn.Text = ""
    toggleBtn.AutoButtonColor = false
    toggleBtn.ZIndex = 2
    Instance.new("UICorner", toggleBtn).CornerRadius = UDim.new(1, 0)

    local knob = Instance.new("Frame", toggleBtn)
    knob.Size = UDim2.new(0, 20, 0, 20)
    knob.Position = initialValue and UDim2.new(0, 22, 0, 2) or UDim2.new(0, 2, 0, 2)
    knob.BackgroundColor3 = Color3.new(1, 1, 1)
    knob.ZIndex = 3
    Instance.new("UICorner", knob).CornerRadius = UDim.new(1, 0)

    local state = initialValue
    local function setVisual(v)
        local ti = TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
        TweenService:Create(toggleBtn, ti, {BackgroundColor3 = v and Color3.fromRGB(0, 170, 0) or Color3.fromRGB(60, 60, 60)}):Play()
        TweenService:Create(knob, ti, {Position = v and UDim2.new(0, 22, 0, 2) or UDim2.new(0, 2, 0, 2)}):Play()
    end

    registerButton(toggleBtn, function()
        state = not state
        setVisual(state)
        callback(state)
    end)

    return {
        btn = toggleBtn,
        set = function(v) state = v; setVisual(v) end,
        get = function() return state end,
    }
end

-- ============ 透视类折叠组 ============
local ESPGroupHeader = Instance.new("TextButton")
ESPGroupHeader.Size = UDim2.new(1, 0, 0, 28)
ESPGroupHeader.BackgroundColor3 = Color3.fromRGB(40, 40, 40)
ESPGroupHeader.Text = "▼  透视类"
ESPGroupHeader.TextColor3 = Color3.fromRGB(230, 230, 230)
ESPGroupHeader.TextSize = 13
ESPGroupHeader.Font = Enum.Font.GothamBold
ESPGroupHeader.TextXAlignment = Enum.TextXAlignment.Left
ESPGroupHeader.AutoButtonColor = false
ESPGroupHeader.LayoutOrder = getNewOrder()
ESPGroupHeader.Parent = MainScroll
Instance.new("UICorner", ESPGroupHeader).CornerRadius = UDim.new(0, 6)

local ESPGroupBody = Instance.new("Frame")
ESPGroupBody.Size = UDim2.new(1, 0, 0, 0)
ESPGroupBody.AutomaticSize = Enum.AutomaticSize.Y
ESPGroupBody.BackgroundColor3 = Color3.fromRGB(15, 15, 15)
ESPGroupBody.BorderSizePixel = 0
ESPGroupBody.LayoutOrder = getNewOrder()
ESPGroupBody.Parent = MainScroll
Instance.new("UICorner", ESPGroupBody).CornerRadius = UDim.new(0, 6)

local ESPGroupBodyLayout = Instance.new("UIListLayout", ESPGroupBody)
ESPGroupBodyLayout.Padding = UDim.new(0, 6)
ESPGroupBodyLayout.SortOrder = Enum.SortOrder.LayoutOrder

local ESPGroupBodyPadding = Instance.new("UIPadding", ESPGroupBody)
ESPGroupBodyPadding.PaddingTop = UDim.new(0, 8)
ESPGroupBodyPadding.PaddingBottom = UDim.new(0, 8)
ESPGroupBodyPadding.PaddingLeft = UDim.new(0, 8)
ESPGroupBodyPadding.PaddingRight = UDim.new(0, 8)

local espGroupExpanded = true
registerButton(ESPGroupHeader, function()
    espGroupExpanded = not espGroupExpanded
    ESPGroupBody.Visible = espGroupExpanded
    ESPGroupHeader.Text = espGroupExpanded and "▼  透视类" or "▶  透视类"
end)

createToggle("准心锁", Config.Enabled, function(v) Config.Enabled = v; updateFovUI() end)
createToggle("团队检测", Config.TeamCheck, function(v) Config.TeamCheck = v end)
createToggle("墙体检测", Config.WallCheck, function(v) Config.WallCheck = v end)
createToggle("透视 (ESP)", Config.ESP, function(v) Config.ESP = v end, ESPGroupBody)
createToggle("透视血条", Config.ShowESPHealth, function(v)
    Config.ShowESPHealth = v
    if not v then cleanupESPHealth() end
end, ESPGroupBody)
createToggle("自动预判", Config.Prediction, function(v) Config.Prediction = v end)
createToggle("重力预判", Config.PredictGravity, function(v) Config.PredictGravity = v end)
createToggle("显示目标框", Config.ShowTargetUI, function(v)
    Config.ShowTargetUI = v
    TargetFrame.Visible = v
end)
createToggle("显示自身血量", Config.ShowSelfHP, function(v)
    Config.ShowSelfHP = v
    SelfHPFrame.Visible = v
end)
createToggle("交互加速", Config.QuickInteract, function(v)
    Config.QuickInteract = v
    task.defer(function() sweepInteract(v) end)
end)
createToggle("夜视", Config.NightVision, function(v)
    Config.NightVision = v
    setNightVision(v)
end)

local hitboxToggle = createToggle("碰撞箱", Config.Hitbox, function(v)
    Config.Hitbox = v
    if not v then cleanupAllHitboxes() end
end)

-- ============ 碰撞箱大小控件 ============
local HitboxSizeContainer = Instance.new("Frame")
HitboxSizeContainer.Size = UDim2.new(1, 0, 0, 30)
HitboxSizeContainer.BackgroundTransparency = 1
HitboxSizeContainer.LayoutOrder = getNewOrder()
HitboxSizeContainer.Parent = MainScroll

local HitboxSizeLabel = Instance.new("TextLabel", HitboxSizeContainer)
HitboxSizeLabel.Size = UDim2.new(0, 120, 1, 0)
HitboxSizeLabel.BackgroundTransparency = 1
HitboxSizeLabel.Text = "碰撞箱大小: " .. math.floor(Config.HitboxSize.X)
HitboxSizeLabel.TextColor3 = Color3.fromRGB(230, 230, 230)
HitboxSizeLabel.TextXAlignment = Enum.TextXAlignment.Left
HitboxSizeLabel.Font = Enum.Font.GothamBold
HitboxSizeLabel.TextSize = 14

local HBMinus = Instance.new("TextButton", HitboxSizeContainer)
HBMinus.Size = UDim2.new(0, 35, 0, 28)
HBMinus.Position = UDim2.new(1, -85, 0, 1)
HBMinus.BackgroundColor3 = Color3.fromRGB(60, 60, 60)
HBMinus.Text = "-"
HBMinus.TextColor3 = Color3.new(1, 1, 1)
HBMinus.TextSize = 20
HBMinus.Font = Enum.Font.GothamBold
Instance.new("UICorner", HBMinus).CornerRadius = UDim.new(0, 6)

local HBPlus = Instance.new("TextButton", HitboxSizeContainer)
HBPlus.Size = UDim2.new(0, 45, 0, 28)
HBPlus.Position = UDim2.new(1, -45, 0, 1)
HBPlus.BackgroundColor3 = Color3.fromRGB(60, 60, 60)
HBPlus.Text = "+"
HBPlus.TextColor3 = Color3.new(1, 1, 1)
HBPlus.TextSize = 20
HBPlus.Font = Enum.Font.GothamBold
Instance.new("UICorner", HBPlus).CornerRadius = UDim.new(0, 6)

local function setHitboxSize(newSize)
    newSize = math.clamp(math.floor(newSize), 1, 30)
    Config.HitboxSize = Vector3.new(newSize, newSize, newSize)
    HitboxSizeLabel.Text = "碰撞箱大小: " .. newSize
    if Config.Hitbox then
        cleanupAllHitboxes()
    end
end

registerButton(HBMinus, function() setHitboxSize(Config.HitboxSize.X - 1) end)
registerButton(HBPlus, function() setHitboxSize(Config.HitboxSize.X + 1) end)

addConnection(UserInputService.InputBegan:Connect(function(input, gpe)
    if gpe then return end
    if input.KeyCode == Enum.KeyCode.RightControl then
        local nv = not Config.Hitbox
        Config.Hitbox = nv
        hitboxToggle.set(nv)
        if not nv then cleanupAllHitboxes() end
        print("[Hitbox] " .. (nv and "ON" or "OFF"))
    end
end))

local AimPartBtn = Instance.new("TextButton")
AimPartBtn.Size = UDim2.new(1, 0, 0, 30)
AimPartBtn.BackgroundColor3 = Color3.fromRGB(60, 60, 60)
AimPartBtn.Text = "瞄准部位: 头"
AimPartBtn.TextColor3 = Color3.new(1, 1, 1)
AimPartBtn.TextSize = 14
AimPartBtn.Font = Enum.Font.GothamBold
AimPartBtn.LayoutOrder = getNewOrder()
AimPartBtn.Parent = MainScroll
Instance.new("UICorner", AimPartBtn).CornerRadius = UDim.new(0, 6)
registerButton(AimPartBtn, function()
    Config.AimPart = (Config.AimPart == "Head") and "Chest" or "Head"
    AimPartBtn.Text = "瞄准部位: " .. (Config.AimPart == "Head" and "头" or "胸")
end)

-- ============ R6/R15 Part 解析 ============
local function resolveAimPart(model)
    if not model then return nil end
    if Config.AimPart == "Chest" then
        return model:FindFirstChild("UpperTorso")
            or model:FindFirstChild("Torso")
            or model:FindFirstChild("HumanoidRootPart")
            or model:FindFirstChild("Head")
    else
        return model:FindFirstChild("Head")
            or model:FindFirstChild("UpperTorso")
            or model:FindFirstChild("Torso")
            or model:FindFirstChild("HumanoidRootPart")
    end
end

-- ============ 距离辅助（平方距离） ============
local function getEntityRootPos(model)
    local root = model:FindFirstChild("HumanoidRootPart") or model:FindFirstChild("Head")
    return root and root.Position
end

local function isWithinESPRange(model)
    local pos = getEntityRootPos(model)
    if not pos then return false end
    local cp = Camera.CFrame.Position
    local dx, dy, dz = pos.X - cp.X, pos.Y - cp.Y, pos.Z - cp.Z
    local dSq = dx*dx + dy*dy + dz*dz
    local r = Config.ESPDistance
    return dSq <= r * r
end

-- ============ FOV / ESP距离 / 自瞄距离 / 预判尺度 控件 ============
local function makeStepper(parent, labelPrefix, initialText, minusCb, plusCb)
    local container = Instance.new("Frame")
    container.Size = UDim2.new(1, 0, 0, 30)
    container.BackgroundTransparency = 1
    container.LayoutOrder = getNewOrder()
    container.Parent = parent

    local lbl = Instance.new("TextLabel", container)
    lbl.Size = UDim2.new(0, 140, 1, 0)
    lbl.BackgroundTransparency = 1
    lbl.Text = initialText
    lbl.TextColor3 = Color3.fromRGB(230, 230, 230)
    lbl.TextXAlignment = Enum.TextXAlignment.Left
    lbl.Font = Enum.Font.GothamBold
    lbl.TextSize = 14

    local minus = Instance.new("TextButton", container)
    minus.Size = UDim2.new(0, 35, 0, 28)
    minus.Position = UDim2.new(1, -85, 0, 1)
    minus.BackgroundColor3 = Color3.fromRGB(60, 60, 60)
    minus.Text = "-"
    minus.TextColor3 = Color3.new(1, 1, 1)
    minus.TextSize = 20
    minus.Font = Enum.Font.GothamBold
    Instance.new("UICorner", minus).CornerRadius = UDim.new(0, 6)

    local plus = Instance.new("TextButton", container)
    plus.Size = UDim2.new(0, 45, 0, 28)
    plus.Position = UDim2.new(1, -45, 0, 1)
    plus.BackgroundColor3 = Color3.fromRGB(60, 60, 60)
    plus.Text = "+"
    plus.TextColor3 = Color3.new(1, 1, 1)
    plus.TextSize = 20
    plus.Font = Enum.Font.GothamBold
    Instance.new("UICorner", plus).CornerRadius = UDim.new(0, 6)

    registerButton(minus, function() minusCb(lbl) end)
    registerButton(plus, function() plusCb(lbl) end)
    return lbl
end

makeStepper(MainScroll, "fov", "FOV: " .. Config.FOV, function(lbl)
    Config.FOV = math.max(20, Config.FOV - 20)
    lbl.Text = "FOV: " .. Config.FOV
    updateFovUI()
end, function(lbl)
    Config.FOV = math.min(500, Config.FOV + 20)
    lbl.Text = "FOV: " .. Config.FOV
    updateFovUI()
end)

makeStepper(MainScroll, "espd", "ESP距离: " .. Config.ESPDistance, function(lbl)
    Config.ESPDistance = math.max(100, Config.ESPDistance - 100)
    lbl.Text = "ESP距离: " .. Config.ESPDistance
end, function(lbl)
    Config.ESPDistance = math.min(5000, Config.ESPDistance + 100)
    lbl.Text = "ESP距离: " .. Config.ESPDistance
end)

makeStepper(MainScroll, "aimd", "自瞄距离: " .. Config.AimDistance, function(lbl)
    Config.AimDistance = math.max(50, Config.AimDistance - 50)
    lbl.Text = "自瞄距离: " .. Config.AimDistance
end, function(lbl)
    Config.AimDistance = math.min(2000, Config.AimDistance + 50)
    lbl.Text = "自瞄距离: " .. Config.AimDistance
end)

makeStepper(MainScroll, "pd", "预判距离尺度: " .. Config.PredictDistanceScale, function(lbl)
    Config.PredictDistanceScale = math.max(50, Config.PredictDistanceScale - 50)
    lbl.Text = "预判距离尺度: " .. Config.PredictDistanceScale
end, function(lbl)
    Config.PredictDistanceScale = math.min(2000, Config.PredictDistanceScale + 50)
    lbl.Text = "预判距离尺度: " .. Config.PredictDistanceScale
end)

-- ============ 白名单输入 ============
local NameInputContainer = Instance.new("Frame")
NameInputContainer.Size = UDim2.new(1, 0, 0, 30)
NameInputContainer.BackgroundTransparency = 1
NameInputContainer.LayoutOrder = getNewOrder()
NameInputContainer.Parent = MainScroll

NameBox = Instance.new("TextBox", NameInputContainer)
NameBox.Size = UDim2.new(1, -55, 1, 0)
NameBox.BackgroundColor3 = Color3.fromRGB(30, 30, 30)
NameBox.TextColor3 = Color3.new(1, 1, 1)
NameBox.PlaceholderText = "输入玩家/人机名"
NameBox.PlaceholderColor3 = Color3.fromRGB(150, 150, 150)
NameBox.Text = ""
NameBox.Font = Enum.Font.Gotham
NameBox.TextSize = 13
Instance.new("UICorner", NameBox).CornerRadius = UDim.new(0, 6)

local AddBtn = Instance.new("TextButton", NameInputContainer)
AddBtn.Size = UDim2.new(0, 50, 0, 30)
AddBtn.Position = UDim2.new(1, -50, 0, 0)
AddBtn.BackgroundColor3 = Color3.fromRGB(0, 150, 255)
AddBtn.Text = "添加"
AddBtn.TextColor3 = Color3.new(1, 1, 1)
AddBtn.TextSize = 13
AddBtn.Font = Enum.Font.GothamBold
Instance.new("UICorner", AddBtn).CornerRadius = UDim.new(0, 6)

local AimButtonsContainer = Instance.new("Frame")
AimButtonsContainer.Size = UDim2.new(1, 0, 0, 32)
AimButtonsContainer.BackgroundTransparency = 1
AimButtonsContainer.LayoutOrder = getNewOrder()
AimButtonsContainer.Parent = MainScroll

local AimAddBtn = Instance.new("TextButton", AimButtonsContainer)
AimAddBtn.Size = UDim2.new(0.5, -5, 1, 0)
AimAddBtn.BackgroundColor3 = Color3.fromRGB(0, 200, 0)
AimAddBtn.Text = "准心加白"
AimAddBtn.TextColor3 = Color3.new(1, 1, 1)
AimAddBtn.TextSize = 13
AimAddBtn.Font = Enum.Font.GothamBold
Instance.new("UICorner", AimAddBtn).CornerRadius = UDim.new(0, 6)

local AimRemoveBtn = Instance.new("TextButton", AimButtonsContainer)
AimRemoveBtn.Size = UDim2.new(0.5, -5, 1, 0)
AimRemoveBtn.Position = UDim2.new(0.5, 5, 0, 0)
AimRemoveBtn.BackgroundColor3 = Color3.fromRGB(200, 50, 50)
AimRemoveBtn.Text = "准心移除"
AimRemoveBtn.TextColor3 = Color3.new(1, 1, 1)
AimRemoveBtn.TextSize = 13
AimRemoveBtn.Font = Enum.Font.GothamBold
Instance.new("UICorner", AimRemoveBtn).CornerRadius = UDim.new(0, 6)

local WhitelistContainer = Instance.new("Frame")
WhitelistContainer.Size = UDim2.new(1, 0, 0, 0)
WhitelistContainer.AutomaticSize = Enum.AutomaticSize.Y
WhitelistContainer.BackgroundColor3 = Color3.fromRGB(15, 15, 15)
WhitelistContainer.BorderSizePixel = 0
WhitelistContainer.LayoutOrder = getNewOrder()
WhitelistContainer.ZIndex = 2
WhitelistContainer.Parent = MainScroll
Instance.new("UICorner", WhitelistContainer).CornerRadius = UDim.new(0, 6)

local WC_ListLayout = Instance.new("UIListLayout", WhitelistContainer)
WC_ListLayout.Padding = UDim.new(0, 4)
WC_ListLayout.SortOrder = Enum.SortOrder.LayoutOrder

local WC_Padding = Instance.new("UIPadding", WhitelistContainer)
WC_Padding.PaddingTop = UDim.new(0, 5)
WC_Padding.PaddingBottom = UDim.new(0, 5)
WC_Padding.PaddingLeft = UDim.new(0, 5)
WC_Padding.PaddingRight = UDim.new(0, 5)

local TeamStatusLabel = Instance.new("TextLabel")
TeamStatusLabel.Size = UDim2.new(1, 0, 0, 18)
TeamStatusLabel.BackgroundTransparency = 1
TeamStatusLabel.Text = "队伍系统: 检测中..."
TeamStatusLabel.TextColor3 = Color3.fromRGB(120, 120, 120)
TeamStatusLabel.Font = Enum.Font.Gotham
TeamStatusLabel.TextSize = 11
TeamStatusLabel.LayoutOrder = getNewOrder()
TeamStatusLabel.ZIndex = 3
TeamStatusLabel.Parent = MainScroll

-- ============ 白名单 UI 刷新（节流用） ============
local RefreshWhitelistUI  -- 前向声明
RefreshWhitelistUI = function()
    for _, child in ipairs(WhitelistContainer:GetChildren()) do
        if child:IsA("TextButton") or child:IsA("TextLabel") then child:Destroy() end
    end

    local entries = {}
    for inst, v in pairs(Whitelist) do
        if v and inst and inst.Parent then table.insert(entries, inst) end
    end
    table.sort(entries, function(a, b)
        return getEntityName(a):lower() < getEntityName(b):lower()
    end)

    if #entries == 0 then
        local emptyLabel = Instance.new("TextLabel", WhitelistContainer)
        emptyLabel.Size = UDim2.new(1, 0, 0, 25)
        emptyLabel.BackgroundTransparency = 1
        emptyLabel.Text = "无白名单记录"
        emptyLabel.TextColor3 = Color3.fromRGB(120, 120, 120)
        emptyLabel.TextSize = 12
        emptyLabel.Font = Enum.Font.Gotham
        emptyLabel.ZIndex = 3
        emptyLabel.Parent = WhitelistContainer
        return
    end

    for i, inst in ipairs(entries) do
        local label = getEntityName(inst)
        if not inst:IsA("Player") then label = label .. " [NPC]" end
        local item = Instance.new("TextButton", WhitelistContainer)
        item.Size = UDim2.new(1, 0, 0, 25)
        item.BackgroundColor3 = Color3.fromRGB(40, 40, 40)
        item.Text = label
        item.TextColor3 = Color3.new(1, 1, 1)
        item.TextSize = 12
        item.TextTruncate = Enum.TextTruncate.AtEnd
        item.Font = Enum.Font.Gotham
        item.LayoutOrder = i
        item.ZIndex = 3
        Instance.new("UICorner", item).CornerRadius = UDim.new(0, 4)
        item.MouseButton1Click:Connect(function()
            Whitelist[inst] = nil
            requestWLRefresh()
        end)
    end
end
_G.__refreshWhitelistUI = RefreshWhitelistUI

local function addWhitelist(inst)
    local ent = resolveEntity(inst)
    if not ent then return false end
    Whitelist[ent] = true
    requestWLRefresh()
    return true
end

local function removeWhitelist(inst)
    local ent = resolveEntity(inst)
    if not ent or not Whitelist[ent] then return false end
    Whitelist[ent] = nil
    requestWLRefresh()
    return true
end

local function findByName(name)
    name = string.lower(name)
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LP and (string.lower(p.Name) == name or string.lower(p.DisplayName) == name) then
            return p
        end
    end
    for _, npc in ipairs(NPCCache) do
        if npc and npc.Parent and string.lower(npc.Name) == name then return npc end
    end
    return nil
end

registerButton(AddBtn, function()
    local name = NameBox.Text
    if name == "" then return end
    local inst = findByName(name)
    if inst then
        if isWhitelisted(inst) then removeWhitelist(inst) else addWhitelist(inst) end
    end
    NameBox.Text = ""
end)

-- ============ 准心指向 ============
local function getTargetOnCrosshairIgnoreWalls()
    local lookVector = Camera.CFrame.LookVector
    local camPos = Camera.CFrame.Position
    local center = Camera.ViewportSize / 2
    local bestInst, bestDot = nil, 0.92
    local fallbackInst, fallbackDistSq = nil, Config.FOV * Config.FOV

    local function checkModel(model)
        if not isEntityAlive(model) then return end
        local p = Players:GetPlayerFromCharacter(model)
        if p == LP then return end
        if Config.TeamCheck and isTeammate(model) then return end
        local part = resolveAimPart(model)
        if not part then return end
        local direction = (part.Position - camPos).Unit
        local dot = direction:Dot(lookVector)
        if dot > bestDot then
            bestDot = dot
            bestInst = p or model
        end
        local sp, onScreen = Camera:WorldToViewportPoint(part.Position)
        if onScreen then
            local dx = sp.X - center.X
            local dy = sp.Y - center.Y
            local dSq = dx*dx + dy*dy
            if dSq < fallbackDistSq then
                fallbackDistSq = dSq
                fallbackInst = p or model
            end
        end
    end

    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LP and p.Character then checkModel(p.Character) end
    end
    for _, npc in ipairs(NPCCache) do
        if npc and npc.Parent then checkModel(npc) end
    end
    return bestInst or fallbackInst
end

registerButton(AimAddBtn, function()
    local t = getTargetOnCrosshairIgnoreWalls()
    if t and not isWhitelisted(t) then addWhitelist(t) end
end)

registerButton(AimRemoveBtn, function()
    local t = getTargetOnCrosshairIgnoreWalls()
    if t then removeWhitelist(t) end
end)

task.spawn(function()
    while not isUnloaded do
        task.wait(CONFIG.TARGET_UI_INTERVAL)
        if Config.ShowTargetUI then
            local inst = getTargetOnCrosshairIgnoreWalls()
            if inst then
                TargetDisplay.Text = "瞄准: " .. getEntityName(inst)
                if isWhitelisted(inst) then
                    TargetDisplay.TextColor3 = Color3.fromRGB(0, 255, 0)
                    TF_Stroke.Color = Color3.fromRGB(0, 255, 0)
                else
                    TargetDisplay.TextColor3 = Color3.fromRGB(255, 80, 80)
                    TF_Stroke.Color = Color3.fromRGB(255, 80, 80)
                end
            else
                TargetDisplay.Text = "瞄准: 无"
                TargetDisplay.TextColor3 = Color3.fromRGB(150, 150, 150)
                TF_Stroke.Color = Color3.fromRGB(60, 60, 60)
            end
        end
    end
end)

-- ============ ESP 清理（注册表版） ============
local function removeESP(model)
    if not model then return end
    local hl = activeHighlights[model]
    if hl then
        if hl.Parent then hl:Destroy() end
        activeHighlights[model] = nil
    end
    local bb = espHealthBillboards[model]
    if bb then
        if bb.Parent then bb:Destroy() end
        espHealthBillboards[model] = nil
    end
end

local UnloadBtn = Instance.new("TextButton", MainScroll)
UnloadBtn.Size = UDim2.new(1, 0, 0, 35)
UnloadBtn.BackgroundColor3 = Color3.fromRGB(200, 50, 50)
UnloadBtn.Text = "卸载脚本"
UnloadBtn.TextColor3 = Color3.new(1, 1, 1)
UnloadBtn.TextSize = 14
UnloadBtn.Font = Enum.Font.GothamBold
UnloadBtn.LayoutOrder = getNewOrder()
Instance.new("UICorner", UnloadBtn).CornerRadius = UDim.new(0, 6)

local function UnloadAim()
    isUnloaded = true
    Config.Enabled = false
    Config.ESP = false
    Config.Hitbox = false
    pcall(function() RunService:UnbindFromRenderStep("AimAssistAim") end)
    for model in pairs(activeHighlights) do removeESP(model) end
    activeHighlights = {}
    cleanupESPHealth()
    cleanupAllHitboxes()
    task.spawn(function() sweepInteract(false) end)
    setNightVision(false)
    if nvCC and nvCC.Parent then nvCC:Destroy() end
    nvCC = nil
    for _, conn in pairs(Connections) do pcall(function() conn:Disconnect() end) end
    Connections = {}
    for k in pairs(Whitelist) do Whitelist[k] = nil end
    if ScreenGui and ScreenGui.Parent then ScreenGui:Destroy() end
    getgenv().UnloadAim = nil
    _G.__refreshWhitelistUI = nil
    print("[AimAssist] 已卸载。")
end
registerButton(UnloadBtn, UnloadAim)
getgenv().UnloadAim = UnloadAim

-- ============ NPC 缓存（事件驱动 + 定期重建） ============
local function isNPC(model)
    if not model or not model.Parent then return false end
    if Players:GetPlayerFromCharacter(model) then return false end
    if not isEntityAlive(model) then return false end
    local ancestor = model:FindFirstAncestorOfClass("Model")
    while ancestor do
        if ancestor:FindFirstChildOfClass("Humanoid") then return false end
        ancestor = ancestor:FindFirstAncestorOfClass("Model")
    end
    return true
end

local function tryAddNPC(model)
    if NPCSet[model] then return end
    if isNPC(model) then
        NPCSet[model] = true
    end
end

local function rebuildNPCCache()
    table.clear(NPCCache)
    for m in pairs(NPCSet) do
        if m.Parent and isEntityAlive(m) then
            table.insert(NPCCache, m)
        else
            NPCSet[m] = nil
        end
    end
end

-- DescendantAdded 队列（批量消费）
local pendingNPCModelCheck = setmetatable({}, {__mode = "k"})
addConnection(workspace.DescendantAdded:Connect(function(inst)
    if inst:IsA("Model") then
        pendingNPCModelCheck[inst] = true
    elseif inst:IsA("Humanoid") then
        local model = inst.Parent
        if model and model:IsA("Model") then
            pendingNPCModelCheck[model] = true
        end
    end
end))

addConnection(workspace.DescendantRemoving:Connect(function(inst)
    if inst:IsA("Model") and NPCSet[inst] then
        NPCSet[inst] = nil
    end
end))

-- 批量消费 + 定期 rebuild
task.spawn(function()
    while not isUnloaded do
        task.wait(CONFIG.NPC_EVENT_BATCH)
        for model in pairs(pendingNPCModelCheck) do
            pendingNPCModelCheck[model] = nil
            if model.Parent then tryAddNPC(model) end
        end
    end
end)

task.spawn(function()
    while not isUnloaded do
        task.wait(CONFIG.NPC_REBUILD)
        rebuildNPCCache()
    end
end)

-- 初始 NPC 扫描（分片，避免阻塞）
task.defer(function()
    chunkedScan(workspace, function(inst)
        if inst:IsA("Model") then
            tryAddNPC(inst)
        end
    end)
    rebuildNPCCache()
end)

-- ============ 碰撞箱（独立循环，频率低） ============
task.spawn(function()
    while not isUnloaded do
        task.wait(1)
        if Config.Hitbox then
            local function handleModel(model)
                if not model or not model.Parent then return end
                local head = model:FindFirstChild(Config.HitboxPart)
                if not head then return end
                if shouldSkipHitbox(model) then
                    cleanupHitbox(head)
                else
                    applyHitbox(head)
                end
            end

            for _, p in ipairs(Players:GetPlayers()) do
                if p ~= LP and p.Character then handleModel(p.Character) end
            end
            for _, npc in ipairs(NPCCache) do
                handleModel(npc)
            end
        end
    end
end)

-- ============ ESP ============
local function applyESPHealth(model, isWhite)
    if not Config.ShowESPHealth then return end
    if not isEntityAlive(model) then return end
    local head = model:FindFirstChild("Head") or model:FindFirstChild("HumanoidRootPart")
    local hum = model:FindFirstChildOfClass("Humanoid")
    if not (head and hum) then return end

    local billboard = espHealthBillboards[model]
    if not billboard or not billboard.Parent then
        billboard = Instance.new("BillboardGui")
        billboard.Name = "BrutalESPHealth"
        billboard.Size = UDim2.new(0, 80, 0, 14)
        billboard.StudsOffset = Vector3.new(0, 2.2, 0)
        billboard.AlwaysOnTop = true
        billboard.Adornee = head
        billboard.MaxDistance = math.huge
        billboard.Parent = head

        local bg = Instance.new("Frame")
        bg.Name = "Bg"
        bg.Size = UDim2.new(1, 0, 0, 8)
        bg.BackgroundColor3 = Color3.fromRGB(30, 30, 30)
        bg.BorderSizePixel = 0
        bg.Parent = billboard
        Instance.new("UICorner", bg).CornerRadius = UDim.new(1, 0)
        local stroke = Instance.new("UIStroke", bg)
        stroke.Color = Color3.fromRGB(0, 0, 0)
        stroke.Thickness = 1

        local fill = Instance.new("Frame")
        fill.Name = "Fill"
        fill.Size = UDim2.new(1, 0, 1, 0)
        fill.BackgroundColor3 = Color3.fromRGB(0, 255, 0)
        fill.BorderSizePixel = 0
        fill.Parent = bg
        Instance.new("UICorner", fill).CornerRadius = UDim.new(1, 0)

        local text = Instance.new("TextLabel")
        text.Name = "HPText"
        text.Size = UDim2.new(1, 0, 0, 12)
        text.Position = UDim2.new(0, 0, 0, 8)
        text.BackgroundTransparency = 1
        text.TextColor3 = Color3.new(1, 1, 1)
        text.TextStrokeTransparency = 0
        text.TextStrokeColor3 = Color3.new(0, 0, 0)
        text.Font = Enum.Font.GothamBold
        text.TextSize = 11
        text.Parent = billboard

        espHealthBillboards[model] = billboard
    end

    local bg = billboard:FindFirstChild("Bg")
    local fill = bg and bg:FindFirstChild("Fill")
    local text = billboard:FindFirstChild("HPText")
    if not (bg and fill and text) then return end

    local maxHP = math.max(hum.MaxHealth, 1)
    local hp = math.clamp(hum.Health, 0, maxHP)
    local ratio = hp / maxHP
    fill.Size = UDim2.new(ratio, 0, 1, 0)

    if isWhite or (Config.TeamCheck and isTeammate(model)) then
        fill.BackgroundColor3 = Color3.fromRGB(0, 255, 0)
    else
        local p = Players:GetPlayerFromCharacter(model)
        if p then
            fill.BackgroundColor3 = Color3.fromRGB(255, 50, 50)
        else
            fill.BackgroundColor3 = Color3.fromRGB(255, 165, 0)
        end
    end

    text.Text = string.format("%d/%d", math.floor(hp), math.floor(maxHP))
end

local function applyESP(model, isWhite)
    if not model or not model.Parent or not isEntityAlive(model) then
        removeESP(model)
        return
    end
    local hl = activeHighlights[model]
    if not hl or not hl.Parent then
        hl = Instance.new("Highlight")
        hl.Name = "BrutalESP"
        hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
        hl.Parent = model
        activeHighlights[model] = hl
    end
    local isTeam = Config.TeamCheck and isTeammate(model)
    if isWhite or isTeam then
        hl.FillColor = Color3.fromRGB(0, 255, 0)
        hl.OutlineColor = Color3.fromRGB(0, 255, 0)
    else
        local p = Players:GetPlayerFromCharacter(model)
        if p then
            hl.FillColor = Color3.fromRGB(255, 0, 0)
            hl.OutlineColor = Color3.new(1, 1, 1)
        else
            hl.FillColor = Color3.fromRGB(255, 165, 0)
            hl.OutlineColor = Color3.new(1, 1, 1)
        end
    end
    hl.FillTransparency = 0.72
    hl.OutlineTransparency = 0.1
    applyESPHealth(model, isWhite)
end

task.spawn(function()
    while not isUnloaded do
        task.wait(CONFIG.ESP_INTERVAL)
        if Config.ESP then
            local seen = {}
            for _, p in ipairs(Players:GetPlayers()) do
                if p ~= LP and p.Character and isEntityAlive(p.Character) and isWithinESPRange(p.Character) then
                    seen[p.Character] = true
                    applyESP(p.Character, isWhitelisted(p))
                end
            end
            for _, npc in ipairs(NPCCache) do
                if npc and npc.Parent and isEntityAlive(npc) and isWithinESPRange(npc) then
                    seen[npc] = true
                    applyESP(npc, isWhitelisted(npc))
                end
            end
            for model in pairs(activeHighlights) do
                if not seen[model] or not isEntityAlive(model) then
                    removeESP(model)
                end
            end
        else
            for model in pairs(activeHighlights) do removeESP(model) end
        end
    end
end)

-- ============ 预判计算 ============
local function computePrediction(part, hrp)
    local src = Camera.CFrame.Position
    local tgt = part.Position
    if not src or not tgt then return tgt end

    local vel = Vector3.zero
    if hrp then
        vel = hrp.AssemblyLinearVelocity
    elseif part:IsA("BasePart") then
        vel = part.AssemblyLinearVelocity
    end

    local dist = (tgt - src).Magnitude
    if dist < 1e-3 then return tgt end
    local travelTime = dist / math.max(Config.BulletSpeed, 1)

    local mult
    if Config.PredictMode == "distance" then
        local t = math.clamp(dist / math.max(Config.PredictDistanceScale, 1), 0, 1)
        mult = Config.PredictMin + (Config.PredictMax - Config.PredictMin) * t
    else
        mult = Config.PredictMultiplier
    end

    local predicted = tgt + vel * travelTime * mult
    if Config.PredictGravity then
        local g = Config.BulletGravity
        if not g or g == 0 then g = workspace.Gravity end
        predicted = predicted + Vector3.new(0, 0.5 * g * travelTime * travelTime, 0)
    end
    return predicted
end

-- ============ 自瞄（平方距离 + filter 表复用） ============
local aimRayFilter = {}
local aimRayParams = RaycastParams.new()
aimRayParams.FilterType = Enum.RaycastFilterType.Exclude
aimRayParams.IgnoreWater = true
aimRayParams.FilterDescendantsInstances = aimRayFilter

local function getClosestToCrosshair()
    local center = Camera.ViewportSize / 2
    local centerX, centerY = center.X, center.Y
    local shortestDistSq = Config.FOV * Config.FOV
    local aimDistSq = Config.AimDistance * Config.AimDistance
    local camPos = Camera.CFrame.Position
    local closestPart, predictedPos = nil, nil

    local function checkTarget(model, isWhite)
        if isWhite or not model then return end
        if not isEntityAlive(model) then return end
        if Config.TeamCheck and isTeammate(model) then return end
        local hum = model:FindFirstChildOfClass("Humanoid")
        local part = resolveAimPart(model)
        local hrp = model:FindFirstChild("HumanoidRootPart")
        if not (hum and hum.Health > 0 and part) then return end

        local ppos = part.Position
        local dx = camPos.X - ppos.X
        local dy = camPos.Y - ppos.Y
        local dz = camPos.Z - ppos.Z
        if dx*dx + dy*dy + dz*dz > aimDistSq then return end

        local screenPos, onScreen = Camera:WorldToViewportPoint(ppos)
        if not onScreen then return end
        local sdx = screenPos.X - centerX
        local sdy = screenPos.Y - centerY
        local distSq = sdx*sdx + sdy*sdy
        if distSq >= shortestDistSq then return end

        if Config.WallCheck then
            aimRayFilter[1] = LP.Character
            aimRayFilter[2] = model
            if workspace:Raycast(camPos, ppos - camPos, aimRayParams) then
                return
            end
        end

        shortestDistSq = distSq
        closestPart = part
        if Config.Prediction then
            predictedPos = computePrediction(part, hrp)
        else
            predictedPos = ppos
        end
    end

    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LP and p.Character then checkTarget(p.Character, isWhitelisted(p)) end
    end
    for _, npc in ipairs(NPCCache) do
        if npc and npc.Parent then checkTarget(npc, isWhitelisted(npc)) end
    end
    return closestPart, predictedPos
end

RunService:BindToRenderStep("AimAssistAim", Enum.RenderPriority.Camera.Value + 2, function()
    if isUnloaded or not Config.Enabled then return end
    local target, aimPos = getClosestToCrosshair()
    local hrp = LP.Character and LP.Character:FindFirstChild("HumanoidRootPart")
    if not (target and aimPos and hrp) then return end
    Camera.CFrame = CFrame.lookAt(Camera.CFrame.Position, aimPos)
    if Config.BodyLock then
        local cur = hrp.Position
        hrp.CFrame = CFrame.lookAt(cur, Vector3.new(aimPos.X, cur.Y, aimPos.Z))
    end
end)

-- ============ 启动 ============
task.defer(function()
    task.wait(2)
    local id = getTeamId(LP)
    if id then
        local kind = id:match("^([^:]+):") or "?"
        TeamStatusLabel.Text = "队伍系统: " .. kind
    else
        TeamStatusLabel.Text = "队伍系统: 未检测到"
    end
    print("[AimAssist] 队伍系统:", id or "无")
end)

updateFovUI()
RefreshWhitelistUI()
print("[性能优化版] 已注入。")
