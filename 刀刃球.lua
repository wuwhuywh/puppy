-- [完整版] 顶部拖动空白 + 右上角缩小开关 + 白名单ZIndex修复 + 多队伍 + ESP(含距离) + 碰撞箱 + 自瞄
if getgenv().UnloadAim then getgenv().UnloadAim() end

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local CollectionService = game:GetService("CollectionService")
local Camera = workspace.CurrentCamera
local LP = Players.LocalPlayer

local Config = {
    Enabled = true, AimPart = "Head", WallCheck = true,
    ESP = false, ESPMaxDistance = 300, FOV = 150, BulletSpeed = 1000, Prediction = true,
    PredictMultiplier = 0.4, ShowTargetUI = true, TeamCheck = true,
    -- 碰撞箱
    Hitbox = false, HitboxPart = "Head", HitboxSize = 7,
}

-- ================= 队伍系统 Adapter =================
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

local function isTeammate(inst)
    local myId = getTeamId(LP)
    if not myId then return false end
    local targetId = getTeamId(inst)
    return targetId ~= nil and targetId == myId
end

-- ================= 白名单 =================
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
local isUnloaded, activeHighlights, ButtonRegistry, NPCCache = false, {}, {}, {}

-- ================= 碰撞箱缓存 & 逻辑（来自 puppy.lua） =================
local hitboxCache = {}

local function applyHitbox(part)
    if not Config.Hitbox or hitboxCache[part] then return end
    hitboxCache[part] = {
        Size = part.Size,
        Transparency = part.Transparency,
        CanCollide = part.CanCollide,
    }
    part.Size = Vector3.new(Config.HitboxSize, Config.HitboxSize, Config.HitboxSize)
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

-- ================= UI 构建 =================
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

local Panel = Instance.new("Frame")
Panel.Size = UDim2.new(0, 240, 0, 320)
Panel.Position = UDim2.new(1, -290, 0.2, 0)
Panel.BackgroundTransparency = 1
Panel.ClipsDescendants = false
Panel.ZIndex = 30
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
MinBtn.Position = UDim2.new(1, -34, 0, 2)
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

-- ================= 按钮注册表 =================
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

-- ================= 控件生成 =================
local currentLayoutOrder = 1
local function getNewOrder() currentLayoutOrder += 1 return currentLayoutOrder end

local function createToggle(labelText, initialValue, callback)
    local container = Instance.new("Frame")
    container.Size = UDim2.new(1, 0, 0, 30)
    container.BackgroundTransparency = 1
    container.LayoutOrder = getNewOrder()
    container.Parent = MainScroll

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
    registerButton(toggleBtn, function()
        state = not state
        local ti = TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
        TweenService:Create(toggleBtn, ti, {BackgroundColor3 = state and Color3.fromRGB(0, 170, 0) or Color3.fromRGB(60, 60, 60)}):Play()
        TweenService:Create(knob, ti, {Position = state and UDim2.new(0, 22, 0, 2) or UDim2.new(0, 2, 0, 2)}):Play()
        callback(state)
    end)
end

-- 面板顺序：透视 → 距离 → 预测 → 墙体 → 团队 → 准心锁 → 目标框 → 碰撞箱 → FOV → 瞄准部位 → 白名单
createToggle("透视 (ESP)", Config.ESP, function(v) Config.ESP = v end)

-- ESP 距离
local ESPDistContainer = Instance.new("Frame")
ESPDistContainer.Size = UDim2.new(1, 0, 0, 30)
ESPDistContainer.BackgroundTransparency = 1
ESPDistContainer.LayoutOrder = getNewOrder()
ESPDistContainer.Parent = MainScroll

local ESPDistLabel = Instance.new("TextLabel", ESPDistContainer)
ESPDistLabel.Size = UDim2.new(0, 120, 1, 0)
ESPDistLabel.BackgroundTransparency = 1
ESPDistLabel.Text = "ESP距离: " .. Config.ESPMaxDistance
ESPDistLabel.TextColor3 = Color3.fromRGB(230, 230, 230)
ESPDistLabel.TextXAlignment = Enum.TextXAlignment.Left
ESPDistLabel.Font = Enum.Font.GothamBold
ESPDistLabel.TextSize = 14

local ESPMinusBtn = Instance.new("TextButton", ESPDistContainer)
ESPMinusBtn.Size = UDim2.new(0, 35, 0, 28)
ESPMinusBtn.Position = UDim2.new(1, -85, 0, 1)
ESPMinusBtn.BackgroundColor3 = Color3.fromRGB(60, 60, 60)
ESPMinusBtn.Text = "-"
ESPMinusBtn.TextColor3 = Color3.new(1, 1, 1)
ESPMinusBtn.TextSize = 20
ESPMinusBtn.Font = Enum.Font.GothamBold
Instance.new("UICorner", ESPMinusBtn).CornerRadius = UDim.new(0, 6)

local ESPPlusBtn = Instance.new("TextButton", ESPDistContainer)
ESPPlusBtn.Size = UDim2.new(0, 45, 0, 28)
ESPPlusBtn.Position = UDim2.new(1, -45, 0, 1)
ESPPlusBtn.BackgroundColor3 = Color3.fromRGB(60, 60, 60)
ESPPlusBtn.Text = "+"
ESPPlusBtn.TextColor3 = Color3.new(1, 1, 1)
ESPPlusBtn.TextSize = 20
ESPPlusBtn.Font = Enum.Font.GothamBold
Instance.new("UICorner", ESPPlusBtn).CornerRadius = UDim.new(0, 6)

registerButton(ESPMinusBtn, function()
    Config.ESPMaxDistance = math.max(50, Config.ESPMaxDistance - 50)
    ESPDistLabel.Text = "ESP距离: " .. Config.ESPMaxDistance
end)
registerButton(ESPPlusBtn, function()
    Config.ESPMaxDistance = math.min(5000, Config.ESPMaxDistance + 50)
    ESPDistLabel.Text = "ESP距离: " .. Config.ESPMaxDistance
end)

createToggle("自动预判", Config.Prediction, function(v) Config.Prediction = v end)
createToggle("墙体检测", Config.WallCheck, function(v) Config.WallCheck = v end)
createToggle("团队检测", Config.TeamCheck, function(v) Config.TeamCheck = v end)
createToggle("准心锁", Config.Enabled, function(v) Config.Enabled = v; updateFovUI() end)
createToggle("显示目标框", Config.ShowTargetUI, function(v)
    Config.ShowTargetUI = v
    TargetFrame.Visible = v
end)

-- ===== 碰撞箱 =====
createToggle("碰撞箱", Config.Hitbox, function(v)
    Config.Hitbox = v
    if not v then cleanupAllHitboxes() end
end)

-- 碰撞箱大小
local HitboxSizeContainer = Instance.new("Frame")
HitboxSizeContainer.Size = UDim2.new(1, 0, 0, 30)
HitboxSizeContainer.BackgroundTransparency = 1
HitboxSizeContainer.LayoutOrder = getNewOrder()
HitboxSizeContainer.Parent = MainScroll

local HitboxSizeLabel = Instance.new("TextLabel", HitboxSizeContainer)
HitboxSizeLabel.Size = UDim2.new(0, 120, 1, 0)
HitboxSizeLabel.BackgroundTransparency = 1
HitboxSizeLabel.Text = "碰撞箱大小: " .. Config.HitboxSize
HitboxSizeLabel.TextColor3 = Color3.fromRGB(230, 230, 230)
HitboxSizeLabel.TextXAlignment = Enum.TextXAlignment.Left
HitboxSizeLabel.Font = Enum.Font.GothamBold
HitboxSizeLabel.TextSize = 14

local HBMinusBtn = Instance.new("TextButton", HitboxSizeContainer)
HBMinusBtn.Size = UDim2.new(0, 35, 0, 28)
HBMinusBtn.Position = UDim2.new(1, -85, 0, 1)
HBMinusBtn.BackgroundColor3 = Color3.fromRGB(60, 60, 60)
HBMinusBtn.Text = "-"
HBMinusBtn.TextColor3 = Color3.new(1, 1, 1)
HBMinusBtn.TextSize = 20
HBMinusBtn.Font = Enum.Font.GothamBold
Instance.new("UICorner", HBMinusBtn).CornerRadius = UDim.new(0, 6)

local HBPlusBtn = Instance.new("TextButton", HitboxSizeContainer)
HBPlusBtn.Size = UDim2.new(0, 45, 0, 28)
HBPlusBtn.Position = UDim2.new(1, -45, 0, 1)
HBPlusBtn.BackgroundColor3 = Color3.fromRGB(60, 60, 60)
HBPlusBtn.Text = "+"
HBPlusBtn.TextColor3 = Color3.new(1, 1, 1)
HBPlusBtn.TextSize = 20
HBPlusBtn.Font = Enum.Font.GothamBold
Instance.new("UICorner", HBPlusBtn).CornerRadius = UDim.new(0, 6)

registerButton(HBMinusBtn, function()
    Config.HitboxSize = math.max(2, Config.HitboxSize - 1)
    HitboxSizeLabel.Text = "碰撞箱大小: " .. Config.HitboxSize
    -- 已放大的碰撞箱需要重新应用新尺寸
    for part in pairs(hitboxCache) do
        part.Size = Vector3.new(Config.HitboxSize, Config.HitboxSize, Config.HitboxSize)
    end
end)
registerButton(HBPlusBtn, function()
    Config.HitboxSize = math.min(30, Config.HitboxSize + 1)
    HitboxSizeLabel.Text = "碰撞箱大小: " .. Config.HitboxSize
    for part in pairs(hitboxCache) do
        part.Size = Vector3.new(Config.HitboxSize, Config.HitboxSize, Config.HitboxSize)
    end
end)

-- 碰撞箱部位切换：Head / HumanoidRootPart
local HitboxPartContainer = Instance.new("Frame")
HitboxPartContainer.Size = UDim2.new(1, 0, 0, 30)
HitboxPartContainer.BackgroundTransparency = 1
HitboxPartContainer.LayoutOrder = getNewOrder()
HitboxPartContainer.Parent = MainScroll

local HitboxPartLabel = Instance.new("TextLabel", HitboxPartContainer)
HitboxPartLabel.Size = UDim2.new(0, 80, 1, 0)
HitboxPartLabel.BackgroundTransparency = 1
HitboxPartLabel.Text = "碰撞箱部位"
HitboxPartLabel.TextColor3 = Color3.fromRGB(230, 230, 230)
HitboxPartLabel.TextXAlignment = Enum.TextXAlignment.Left
HitboxPartLabel.Font = Enum.Font.GothamBold
HitboxPartLabel.TextSize = 14

local HitboxPartBtn = Instance.new("TextButton", HitboxPartContainer)
HitboxPartBtn.Size = UDim2.new(0, 130, 0, 24)
HitboxPartBtn.Position = UDim2.new(1, -130, 0.5, -12)
HitboxPartBtn.BackgroundColor3 = Color3.fromRGB(0, 150, 255)
HitboxPartBtn.Text = Config.HitboxPart
HitboxPartBtn.TextColor3 = Color3.new(1, 1, 1)
HitboxPartBtn.TextSize = 13
HitboxPartBtn.Font = Enum.Font.GothamBold
HitboxPartBtn.AutoButtonColor = false
Instance.new("UICorner", HitboxPartBtn).CornerRadius = UDim.new(0, 6)

local HitboxParts = {"Head", "HumanoidRootPart"}
registerButton(HitboxPartBtn, function()
    local idx = table.find(HitboxParts, Config.HitboxPart) or 1
    idx = idx % #HitboxParts + 1
    Config.HitboxPart = HitboxParts[idx]
    HitboxPartBtn.Text = Config.HitboxPart
    cleanupAllHitboxes() -- 切换部位时恢复所有已修改的部件
end)

-- FOV
local FovContainer = Instance.new("Frame")
FovContainer.Size = UDim2.new(1, 0, 0, 30)
FovContainer.BackgroundTransparency = 1
FovContainer.LayoutOrder = getNewOrder()
FovContainer.Parent = MainScroll

local FovLabel = Instance.new("TextLabel", FovContainer)
FovLabel.Size = UDim2.new(0, 80, 1, 0)
FovLabel.BackgroundTransparency = 1
FovLabel.Text = "FOV: " .. Config.FOV
FovLabel.TextColor3 = Color3.fromRGB(230, 230, 230)
FovLabel.TextXAlignment = Enum.TextXAlignment.Left
FovLabel.Font = Enum.Font.GothamBold
FovLabel.TextSize = 14

local MinusBtn = Instance.new("TextButton", FovContainer)
MinusBtn.Size = UDim2.new(0, 35, 0, 28)
MinusBtn.Position = UDim2.new(1, -85, 0, 1)
MinusBtn.BackgroundColor3 = Color3.fromRGB(60, 60, 60)
MinusBtn.Text = "-"
MinusBtn.TextColor3 = Color3.new(1, 1, 1)
MinusBtn.TextSize = 20
MinusBtn.Font = Enum.Font.GothamBold
Instance.new("UICorner", MinusBtn).CornerRadius = UDim.new(0, 6)

local PlusBtn = Instance.new("TextButton", FovContainer)
PlusBtn.Size = UDim2.new(0, 45, 0, 28)
PlusBtn.Position = UDim2.new(1, -45, 0, 1)
PlusBtn.BackgroundColor3 = Color3.fromRGB(60, 60, 60)
PlusBtn.Text = "+"
PlusBtn.TextColor3 = Color3.new(1, 1, 1)
PlusBtn.TextSize = 20
PlusBtn.Font = Enum.Font.GothamBold
Instance.new("UICorner", PlusBtn).CornerRadius = UDim.new(0, 6)

registerButton(MinusBtn, function()
    Config.FOV = math.max(20, Config.FOV - 20)
    FovLabel.Text = "FOV: " .. Config.FOV
    updateFovUI()
end)
registerButton(PlusBtn, function()
    Config.FOV = math.min(500, Config.FOV + 20)
    FovLabel.Text = "FOV: " .. Config.FOV
    updateFovUI()
end)

-- 瞄准部位：只保留 Head 和 Torso
local AimPartContainer = Instance.new("Frame")
AimPartContainer.Size = UDim2.new(1, 0, 0, 30)
AimPartContainer.BackgroundTransparency = 1
AimPartContainer.LayoutOrder = getNewOrder()
AimPartContainer.Parent = MainScroll

local AimPartLabel = Instance.new("TextLabel", AimPartContainer)
AimPartLabel.Size = UDim2.new(0, 80, 1, 0)
AimPartLabel.BackgroundTransparency = 1
AimPartLabel.Text = "瞄准部位"
AimPartLabel.TextColor3 = Color3.fromRGB(230, 230, 230)
AimPartLabel.TextXAlignment = Enum.TextXAlignment.Left
AimPartLabel.Font = Enum.Font.GothamBold
AimPartLabel.TextSize = 14

local AimPartBtn = Instance.new("TextButton", AimPartContainer)
AimPartBtn.Size = UDim2.new(0, 130, 0, 24)
AimPartBtn.Position = UDim2.new(1, -130, 0.5, -12)
AimPartBtn.BackgroundColor3 = Color3.fromRGB(0, 150, 255)
AimPartBtn.Text = Config.AimPart
AimPartBtn.TextColor3 = Color3.new(1, 1, 1)
AimPartBtn.TextSize = 13
AimPartBtn.Font = Enum.Font.GothamBold
AimPartBtn.AutoButtonColor = false
Instance.new("UICorner", AimPartBtn).CornerRadius = UDim.new(0, 6)

local AimParts = {"Head", "Torso"}
registerButton(AimPartBtn, function()
    local idx = table.find(AimParts, Config.AimPart) or 1
    idx = idx % #AimParts + 1
    Config.AimPart = AimParts[idx]
    AimPartBtn.Text = Config.AimPart
end)

local NameInputContainer = Instance.new("Frame")
NameInputContainer.Size = UDim2.new(1, 0, 0, 30)
NameInputContainer.BackgroundTransparency = 1
NameInputContainer.LayoutOrder = getNewOrder()
NameInputContainer.Parent = MainScroll

local NameBox = Instance.new("TextBox", NameInputContainer)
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

-- ================= 拖拽 & 点击 =================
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
    if isPointInGui(Panel, point) or isPointInGui(BallBtn, point)
       or isPointInGui(TargetFrame, point) or isPointInGui(MinBtn, point) then
        if isPointInGui(NameBox, point) then return end
        dragging = true
        dragStart = point
        dragDistance = 0
        currentTouchedBtn = nil
        if isPointInGui(MinBtn, point) then
            draggingGui = nil
        elseif isPointInGui(DragBar, point) then
            draggingGui = Panel
        elseif isPointInGui(BallBtn, point) then
            draggingGui = BallBtn
        elseif isPointInGui(TargetFrame, point) then
            draggingGui = TargetFrame
        else
            draggingGui = nil
        end
        if draggingGui then startPos = draggingGui.Position end
        for _, data in ipairs(ButtonRegistry) do
            if isPointInGui(data.btn, point) then
                currentTouchedBtn = data
                break
            end
        end
    end
end))

addConnection(UserInputService.InputChanged:Connect(function(input)
    if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement
        or input.UserInputType == Enum.UserInputType.Touch) then
        local delta = input.Position - dragStart
        dragDistance = math.abs(delta.X) + math.abs(delta.Y)
        if draggingGui then
            local viewport = Camera.ViewportSize
            local startAbsX = startPos.X.Scale * viewport.X + startPos.X.Offset
            local startAbsY = startPos.Y.Scale * viewport.Y + startPos.Y.Offset
            local newX = startAbsX + delta.X
            local newY = startAbsY + delta.Y
            local size = draggingGui.AbsoluteSize
            newX = math.clamp(newX, -size.X + 40, viewport.X - 40)
            newY = math.clamp(newY, -size.Y + 40, viewport.Y - 40)
            draggingGui.Position = UDim2.new(0, newX, 0, newY)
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

-- ================= 白名单 UI =================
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

local function RefreshWhitelistUI()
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
            RefreshWhitelistUI()
            cleanupAllHitboxes() -- 白名单变化时恢复碰撞箱，避免误伤
        end)
    end
end

local function addWhitelist(inst)
    local ent = resolveEntity(inst)
    if not ent then return false end
    Whitelist[ent] = true
    RefreshWhitelistUI()
    return true
end

local function removeWhitelist(inst)
    local ent = resolveEntity(inst)
    if not ent or not Whitelist[ent] then return false end
    Whitelist[ent] = nil
    RefreshWhitelistUI()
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

-- ================= 准心指向 =================
local function getTargetOnCrosshairIgnoreWalls()
    local lookVector = Camera.CFrame.LookVector
    local camPos = Camera.CFrame.Position
    local center = Camera.ViewportSize / 2
    local bestInst, bestDot = nil, 0.92
    local fallbackInst, fallbackDist = nil, Config.FOV

    local function checkModel(model)
        local hum = model:FindFirstChildOfClass("Humanoid")
        if not hum or hum.Health <= 0 then return end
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
            local d = (Vector2.new(sp.X, sp.Y) - center).Magnitude
            if d < fallbackDist then
                fallbackDist = d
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
        task.wait(0.1)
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

-- ================= 卸载 =================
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
    cleanupAllHitboxes()
    for _, hl in pairs(activeHighlights) do
        if hl and hl.Parent then pcall(function() hl:Destroy() end) end
    end
    activeHighlights = {}
    for _, conn in pairs(Connections) do pcall(function() conn:Disconnect() end) end
    Connections = {}
    for k in pairs(Whitelist) do Whitelist[k] = nil end
    if ScreenGui and ScreenGui.Parent then ScreenGui:Destroy() end
    getgenv().UnloadAim = nil
    print("[AimAssist] 已卸载。")
end
registerButton(UnloadBtn, UnloadAim)
getgenv().UnloadAim = UnloadAim

-- ================= NPC 扫描 =================
task.spawn(function()
    while not isUnloaded do
        local newCache, seen = {}, {}
        local function tryAdd(obj)
            if not obj or seen[obj] or obj == LP.Character then return end
            seen[obj] = true
            if obj:IsA("Model") then
                local hum = obj:FindFirstChildOfClass("Humanoid")
                if hum and hum.Health > 0 and not Players:GetPlayerFromCharacter(obj) then
                    table.insert(newCache, obj)
                end
            end
        end
        for _, child in ipairs(workspace:GetChildren()) do
            tryAdd(child)
            if child:IsA("Folder") or child:IsA("Model") then
                for _, sub in ipairs(child:GetChildren()) do
                    tryAdd(sub)
                    if sub:IsA("Folder") then
                        for _, sub2 in ipairs(sub:GetChildren()) do
                            tryAdd(sub2)
                        end
                    end
                end
            end
        end
        for _, tagged in ipairs(CollectionService:GetTagged("NPC")) do
            tryAdd(tagged)
        end
        NPCCache = newCache
        task.wait(2)
    end
end)

-- ================= 碰撞箱循环（来自 puppy.lua） =================
task.spawn(function()
    while not isUnloaded do
        task.wait(0.5)
        if Config.Hitbox then
            for _, obj in ipairs(workspace:GetDescendants()) do
                if obj:IsA("Model") and obj:FindFirstChildOfClass("Humanoid") then
                    local part = obj:FindFirstChild(Config.HitboxPart)
                    if part then
                        if shouldSkipHitbox(obj) then
                            cleanupHitbox(part)
                        else
                            applyHitbox(part)
                        end
                    end
                end
            end
        else
            cleanupAllHitboxes()
        end
    end
end)

-- 角色移除时清理碰撞箱，防止残留
addConnection(LP.CharacterAdded:Connect(function(char)
    addConnection(char.DescendantRemoving:Connect(function(desc)
        if desc:IsA("BasePart") then cleanupHitbox(desc) end
    end))
end))

-- ================= ESP（含距离过滤） =================
local function isWithinESPDistance(model)
    if Config.ESPMaxDistance <= 0 then return true end
    local lpChar = LP.Character
    local myRoot = lpChar and lpChar:FindFirstChild("HumanoidRootPart")
    if not myRoot then return true end
    local targetRoot = model:FindFirstChild("HumanoidRootPart") or model:FindFirstChild("Head")
    if not targetRoot then return true end
    return (myRoot.Position - targetRoot.Position).Magnitude <= Config.ESPMaxDistance
end

local function removeESP(model)
    local hl = model and model:FindFirstChild("BrutalESP")
    if hl and hl.Parent then pcall(function() hl:Destroy() end) end
    if model then activeHighlights[model] = nil end
end

local function applyESP(model, isWhite)
    if not model or not model.Parent then return end
    if not isWithinESPDistance(model) then
        removeESP(model)
        return
    end
    local hl = model:FindFirstChild("BrutalESP")
    if not hl then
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
    hl.FillTransparency = 0.5
    hl.OutlineTransparency = 0
end

task.spawn(function()
    while not isUnloaded do
        task.wait(0.5)
        if Config.ESP then
            for _, p in ipairs(Players:GetPlayers()) do
                if p ~= LP and p.Character then applyESP(p.Character, isWhitelisted(p)) end
            end
            for _, npc in ipairs(NPCCache) do
                if npc and npc.Parent then applyESP(npc, isWhitelisted(npc)) end
            end
        else
            for _, hl in pairs(activeHighlights) do
                if hl and hl.Parent then pcall(function() hl:Destroy() end) end
            end
            activeHighlights = {}
        end
    end
end)

-- ================= 自瞄 =================
local function getClosestToCrosshair()
    local center = Camera.ViewportSize / 2
    local closestPart, predictedPos = nil, nil
    local shortestDist = Config.FOV

    local function checkTarget(model, isWhite)
        if isWhite or not model then return end
        if Config.TeamCheck and isTeammate(model) then return end
        local hum = model:FindFirstChildOfClass("Humanoid")
        local part = resolveAimPart(model)
        local hrp = model:FindFirstChild("HumanoidRootPart")
        if not (hum and hum.Health > 0 and part) then return end

        local screenPos, onScreen = Camera:WorldToViewportPoint(part.Position)
        if not onScreen then return end
        local dist = (Vector2.new(screenPos.X, screenPos.Y) - center).Magnitude
        if dist >= shortestDist then return end

        local visible = true
        if Config.WallCheck then
            local rp = RaycastParams.new()
            local filter = {model}
            if LP.Character then table.insert(filter, LP.Character) end
            rp.FilterDescendantsInstances = filter
            rp.FilterType = Enum.RaycastFilterType.Exclude
            rp.IgnoreWater = true
            if workspace:Raycast(Camera.CFrame.Position, part.Position - Camera.CFrame.Position, rp) then
                visible = false
            end
        end
        if not visible then return end

        shortestDist = dist
        closestPart = part
        if Config.Prediction and hrp then
            local travelTime = (part.Position - Camera.CFrame.Position).Magnitude / Config.BulletSpeed
            predictedPos = part.Position + hrp.AssemblyLinearVelocity * travelTime * Config.PredictMultiplier
        else
            predictedPos = part.Position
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

addConnection(RunService.RenderStepped:Connect(function()
    if isUnloaded or not Config.Enabled then return end
    local target, aimPos = getClosestToCrosshair()
    local hrp = LP.Character and LP.Character:FindFirstChild("HumanoidRootPart")
    if not (target and aimPos and hrp) then return end
    Camera.CFrame = CFrame.lookAt(Camera.CFrame.Position, aimPos)
end))

-- ================= 启动 =================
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
print("[右上角缩小版] 已注入。")
