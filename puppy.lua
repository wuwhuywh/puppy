-- [移动端适配版] 死亡清理 + 自定义死亡判定 + 顶部拖动 + 右侧顶部缩小开关 + 白名单修复 + 自身HP + ESP血条(可开关) + 透视类折叠 + 性能优化折叠(含移除尸体) + 部位切换 + 夜视(Fullbright) + 低画质 + 实例优化 + 粒子限制 + 极致土豆 + 快速交互
if getgenv().UnloadAim then getgenv().UnloadAim() end

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local Camera = workspace.CurrentCamera
local LP = Players.LocalPlayer

local Config = {
    Enabled = true, AimPart = "Head", BodyLock = true, WallCheck = true,
    ESP = false, FOV = 90, BulletSpeed = 1000, Prediction = true,
    PredictMultiplier = 0.4, ShowTargetUI = true, TeamCheck = true,
    ShowSelfHP = true,
    ShowESPHealth = true,
    Fullbright = false,
    LowVisuals = false,
    InstanceOptimizer = false,
    ParticleCap = false,
    UltraPotato = false,
    DelCorpses = false,
    FastInteract = false,
}

-- ================= 预构建哈希表 =================
local DEAD_VALUE_MAP = { Dead = true, dead = true, Corpse = true, corpse = true, ["0"] = true }
local DEAD_ATTR_MAP = {}
for _, k in ipairs({"Dead","IsDead","isDead","Killed","IsKilled","DBNO","IsDBNO",
                    "Corpse","IsCorpse","isCorpse","LifeState","lifeState","lifestate"}) do
    DEAD_ATTR_MAP[k] = true
end
local ALIVE_ATTR_MAP = {}
for _, k in ipairs({"Alive","IsAlive","isAlive","Living","IsLiving"}) do
    ALIVE_ATTR_MAP[k] = true
end
local HP_ATTR_MAP = {}
for _, k in ipairs({"Health","HP","hp","CurHealth","CurrentHealth"}) do
    HP_ATTR_MAP[k] = true
end
local DEAD_TAG_MAP = {}
for _, t in ipairs({"Dead","Corpse","Ragdoll","Killed","DBNO","Dying"}) do
    DEAD_TAG_MAP[t] = true
end

-- ================= 弱表缓存 =================
local entityRefs = setmetatable({}, {__mode = "k"})
local aliveCache = setmetatable({}, {__mode = "k"})
local playerCharCache = setmetatable({}, {__mode = "k"})
local teamIdCache = setmetatable({}, {__mode = "k"})
local espRefs = setmetatable({}, {__mode = "k"})
local boundDeath = setmetatable({}, {__mode = "k"})
local Whitelist = setmetatable({}, {__mode = "k"})

local Connections = {}
local function addConnection(c) table.insert(Connections, c) end
local isUnloaded, ButtonRegistry, NPCCache = false, {}, {}

addConnection(workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
    if workspace.CurrentCamera then Camera = workspace.CurrentCamera end
end))

-- ================= 实体部件引用缓存 =================
local function getRefs(model)
    local r = entityRefs[model]
    if r and r.hum and r.hum.Parent then
        return r
    end
    r = {
        head = model:FindFirstChild("Head"),
        upperTorso = model:FindFirstChild("UpperTorso"),
        torso = model:FindFirstChild("Torso"),
        hrp = model:FindFirstChild("HumanoidRootPart"),
        hum = model:FindFirstChildOfClass("Humanoid"),
    }
    entityRefs[model] = r
    return r
end

local function getPlayerFromChar(model)
    if not model then return nil end
    local c = playerCharCache[model]
    if c ~= nil then return c or nil end
    local p = Players:GetPlayerFromCharacter(model)
    playerCharCache[model] = p or false
    return p
end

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
        local p = asPlayer(inst)
        local candidates = { inst }
        if p then table.insert(candidates, p) end
        if p and p.Character then table.insert(candidates, p.Character) end
        for _, obj in ipairs(candidates) do
            for _, key in ipairs({"TeamId","TeamID","teamId","Team","team"}) do
                local v = obj:GetAttribute(key)
                if v ~= nil then return "ATTR:" .. tostring(v) end
            end
        end
        return nil
    end,
    function(inst)
        local p = asPlayer(inst)
        local candidates = { inst }
        if p then table.insert(candidates, p) end
        if p and p.Character then table.insert(candidates, p.Character) end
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

local function getTeamIdCached(inst)
    local now = os.clock()
    local c = teamIdCache[inst]
    if c and now - c.time < 1.0 then return c.id end
    local id = getTeamId(inst)
    teamIdCache[inst] = { time = now, id = id }
    return id
end

local function isTeammate(inst)
    local myId = getTeamIdCached(LP)
    if not myId then return false end
    local targetId = getTeamIdCached(inst)
    return targetId ~= nil and targetId == myId
end

-- ================= 存活判定 =================
local function checkAliveSlow(model, hum)
    local ok, state = pcall(hum.GetState, hum)
    if ok and state == Enum.HumanoidStateType.Dead then return false end

    local attrs = model:GetAttributes()
    for k, v in pairs(attrs) do
        if DEAD_ATTR_MAP[k] then
            if v == true or (type(v) == "string" and DEAD_VALUE_MAP[v]) then return false end
        elseif ALIVE_ATTR_MAP[k] then
            if v == false then return false end
        elseif HP_ATTR_MAP[k] then
            if type(v) == "number" and v <= 0 then return false end
        end
    end
    attrs = hum:GetAttributes()
    for k, v in pairs(attrs) do
        if DEAD_ATTR_MAP[k] then
            if v == true or (type(v) == "string" and DEAD_VALUE_MAP[v]) then return false end
        elseif ALIVE_ATTR_MAP[k] then
            if v == false then return false end
        elseif HP_ATTR_MAP[k] then
            if type(v) == "number" and v <= 0 then return false end
        end
    end

    local tags = CollectionService:GetTags(model)
    for i = 1, #tags do
        if DEAD_TAG_MAP[tags[i]] then return false end
    end
    return true
end

local function isEntityAlive(model)
    if not model or not model.Parent then return false end
    local refs = getRefs(model)
    local hum = refs.hum
    if not hum then return false end
    if hum.Health <= 0 then
        aliveCache[model] = nil
        return false
    end
    local cache = aliveCache[model]
    local now = os.clock()
    if cache and now - cache.time < 0.15 then return cache.result end
    local result = checkAliveSlow(model, hum)
    aliveCache[model] = { time = now, result = result }
    return result
end

-- ================= 白名单 =================
local function resolveEntity(inst)
    if not inst or typeof(inst) ~= "Instance" then return nil end
    if inst:IsA("Player") then return inst end
    if inst:IsA("Model") then return getPlayerFromChar(inst) or inst end
    if inst:IsA("BasePart") then
        local model = inst:FindFirstAncestorOfClass("Model")
        if model then return getPlayerFromChar(model) or model end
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

-- ================= GlobalShadows 统一管理 =================
local globalShadowsOrig = nil

local function syncGlobalShadows()
    if Config.Fullbright or Config.LowVisuals then
        if globalShadowsOrig == nil then
            globalShadowsOrig = Lighting.GlobalShadows
        end
        Lighting.GlobalShadows = false
    elseif globalShadowsOrig ~= nil then
        Lighting.GlobalShadows = globalShadowsOrig
        globalShadowsOrig = nil
    end
end

-- ================= 夜视 (Fullbright) =================
local fullbrightOrig = nil

local function applyFullbright()
    if fullbrightOrig then return end
    fullbrightOrig = {
        Brightness = Lighting.Brightness,
        ClockTime = Lighting.ClockTime,
        FogEnd = Lighting.FogEnd,
        Ambient = Lighting.Ambient,
        OutdoorAmbient = Lighting.OutdoorAmbient,
    }
    pcall(function()
        Lighting.Brightness = 2
        Lighting.ClockTime = 14
        Lighting.FogEnd = 100000
        Lighting.Ambient = Color3.fromRGB(178, 178, 178)
        Lighting.OutdoorAmbient = Color3.fromRGB(178, 178, 178)
    end)
    syncGlobalShadows()
end

local function removeFullbright()
    if not fullbrightOrig then return end
    for k, v in pairs(fullbrightOrig) do
        pcall(function() Lighting[k] = v end)
    end
    fullbrightOrig = nil
    syncGlobalShadows()
end

-- ================= 低画质 (LowVisuals) =================
local lowVisualsOrig = nil

local function applyLowVisuals()
    if lowVisualsOrig then return end
    lowVisualsOrig = { effects = {} }
    for _, v in ipairs(Lighting:GetChildren()) do
        if v:IsA("BlurEffect") or v:IsA("BloomEffect") or v:IsA("SunRaysEffect") then
            lowVisualsOrig.effects[v] = v.Enabled
            pcall(function() v.Enabled = false end)
        end
    end
    syncGlobalShadows()
end

local function removeLowVisuals()
    if not lowVisualsOrig then return end
    for v, enabled in pairs(lowVisualsOrig.effects) do
        if v and v.Parent then
            pcall(function() v.Enabled = enabled end)
        end
    end
    lowVisualsOrig = nil
    syncGlobalShadows()
end

-- ================= 实例优化 (InstanceOptimizer) =================
local optCache = setmetatable({}, {__mode = "k"})

local function optimizeInstance(v)
    if optCache[v] then return end
    local parent = v.Parent
    if parent and getPlayerFromChar(parent) then return end

    local isMesh = v:IsA("MeshPart") or v:IsA("UnionOperation")
    optCache[v] = {
        RenderFidelity = isMesh and v.RenderFidelity or nil,
        CollisionFidelity = isMesh and v.CollisionFidelity or nil,
        CanTouch = v.CanTouch,
        CanQuery = v.CanQuery,
    }
    if isMesh then
        pcall(function() v.RenderFidelity = Enum.RenderFidelity.Performance end)
        local isDebris = not v.Anchored
            and v.Size.Magnitude < 4
            and parent ~= nil
            and not parent:FindFirstChildOfClass("Humanoid")
            and not getPlayerFromChar(parent)
        if isDebris then
            pcall(function() v.CollisionFidelity = Enum.CollisionFidelity.Box end)
        end
    end
    if not v.Anchored then
        local sz = v.Size
        if sz.X < 1 and sz.Y < 1 and sz.Z < 1 then
            pcall(function()
                v.CanTouch = false
                v.CanQuery = false
            end)
        end
    end
end

local function restoreInstanceOptimizer()
    for v, orig in pairs(optCache) do
        if v and v.Parent then
            pcall(function()
                if orig.RenderFidelity then v.RenderFidelity = orig.RenderFidelity end
                if orig.CollisionFidelity then v.CollisionFidelity = orig.CollisionFidelity end
                if orig.CanTouch ~= nil then v.CanTouch = orig.CanTouch end
                if orig.CanQuery ~= nil then v.CanQuery = orig.CanQuery end
            end)
        end
    end
    optCache = setmetatable({}, {__mode = "k"})
end

local function applyInstanceOptimizerPass()
    for _, v in ipairs(workspace:GetDescendants()) do
        if v:IsA("MeshPart") or v:IsA("UnionOperation") or v:IsA("BasePart") then
            optimizeInstance(v)
        end
    end
end

-- ================= 粒子限制 (ParticleCap) =================
local cachedParticleRates = setmetatable({}, {__mode = "k"})

local function applyParticleCapToInstance(v)
    if v:IsA("ParticleEmitter") then
        if not cachedParticleRates[v] then
            cachedParticleRates[v] = v.Rate
        end
        pcall(function() v.Rate = 5 end)
    end
end

local function applyParticleCapPass()
    for _, v in ipairs(workspace:GetDescendants()) do
        applyParticleCapToInstance(v)
    end
end

local function restoreParticleCap()
    for v, rate in pairs(cachedParticleRates) do
        if v and v.Parent then
            pcall(function() v.Rate = rate end)
        end
    end
    cachedParticleRates = setmetatable({}, {__mode = "k"})
end

-- ================= 极致土豆 (UltraPotato) =================
local cachedTextures = setmetatable({}, {__mode = "k"})

local function applyUltraPotatoToInstance(v)
    if v:IsA("Texture") or v:IsA("Decal") then
        if not cachedTextures[v] then
            cachedTextures[v] = v.Texture
        end
        pcall(function() v.Texture = "" end)
    end
end

local function applyUltraPotatoPass()
    for _, v in ipairs(workspace:GetDescendants()) do
        applyUltraPotatoToInstance(v)
    end
end

local function restoreUltraPotato()
    for v, tex in pairs(cachedTextures) do
        if v and v.Parent then
            pcall(function() v.Texture = tex end)
        end
    end
    cachedTextures = setmetatable({}, {__mode = "k"})
end

-- ================= 移除尸体 (DelCorpses) =================
local function cleanupCorpses()
    for _, obj in ipairs(workspace:GetChildren()) do
        if obj:IsA("Model") then
            if obj ~= LP.Character and not getPlayerFromChar(obj) then
                local hum = obj:FindFirstChildOfClass("Humanoid")
                if hum and hum.Health <= 0 then
                    pcall(function() obj:Destroy() end)
                end
            end
        end
    end
end

task.spawn(function()
    while not isUnloaded do
        task.wait(0.3)
        if Config.DelCorpses then
            cleanupCorpses()
        end
    end
end)

-- ================= 快速交互 =================
local promptBackup = setmetatable({}, {__mode = "k"})

local function setupPrompt(p)
    if promptBackup[p] == nil then
        promptBackup[p] = {
            HoldDuration = p.HoldDuration,
            RequiresLineOfSight = p.RequiresLineOfSight,
        }
    end
    pcall(function() p.HoldDuration = 0 end)
    pcall(function() p.RequiresLineOfSight = false end)
end

local function restorePrompt(p)
    local b = promptBackup[p]
    if b then
        pcall(function()
            p.HoldDuration = b.HoldDuration
            p.RequiresLineOfSight = b.RequiresLineOfSight
        end)
        promptBackup[p] = nil
    end
end

local function applyFastInteract()
    for _, d in ipairs(workspace:GetDescendants()) do
        if d:IsA("ProximityPrompt") then setupPrompt(d) end
    end
end

local function removeFastInteract()
    for p in pairs(promptBackup) do restorePrompt(p) end
    promptBackup = setmetatable({}, {__mode = "k"})
end

addConnection(workspace.DescendantAdded:Connect(function(d)
    if Config.ParticleCap then applyParticleCapToInstance(d) end
    if Config.UltraPotato then applyUltraPotatoToInstance(d) end
    if Config.FastInteract and d:IsA("ProximityPrompt") then setupPrompt(d) end
end))

task.spawn(function()
    while not isUnloaded do
        task.wait(5)
        if Config.InstanceOptimizer then
            applyInstanceOptimizerPass()
        end
    end
end)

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

-- ================= 自身血量 HUD =================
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

local lpChar = LP.Character
local lpHum = lpChar and lpChar:FindFirstChildOfClass("Humanoid")

addConnection(LP.CharacterAdded:Connect(function(char)
    lpChar = char
    lpHum = char:FindFirstChildOfClass("Humanoid")
    if not lpHum then
        task.spawn(function()
            lpHum = char:WaitForChild("Humanoid", 5)
        end)
    end
end))

task.spawn(function()
    while not isUnloaded do
        task.wait(0.1)
        if SelfHPFrame.Visible then
            if not lpHum or not lpHum.Parent then
                lpChar = LP.Character
                lpHum = lpChar and lpChar:FindFirstChildOfClass("Humanoid")
            end
            if lpHum then
                local maxHP = math.max(lpHum.MaxHealth, 1)
                local hp = math.clamp(lpHum.Health, 0, maxHP)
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

-- ================= 控件生成 =================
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
    local function setState(newState)
        newState = newState and true or false
        if state == newState then return end
        state = newState
        local ti = TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
        TweenService:Create(toggleBtn, ti, {BackgroundColor3 = state and Color3.fromRGB(0, 170, 0) or Color3.fromRGB(60, 60, 60)}):Play()
        TweenService:Create(knob, ti, {Position = state and UDim2.new(0, 22, 0, 2) or UDim2.new(0, 2, 0, 2)}):Play()
        callback(state)
    end

    registerButton(toggleBtn, function()
        setState(not state)
    end)
    return setState
end

-- ================= 折叠组通用构造 =================
local function createGroup(titleText)
    local header = Instance.new("TextButton")
    header.Size = UDim2.new(1, 0, 0, 28)
    header.BackgroundColor3 = Color3.fromRGB(40, 40, 40)
    header.Text = "▼  " .. titleText
    header.TextColor3 = Color3.fromRGB(230, 230, 230)
    header.TextSize = 13
    header.Font = Enum.Font.GothamBold
    header.TextXAlignment = Enum.TextXAlignment.Left
    header.AutoButtonColor = false
    header.LayoutOrder = getNewOrder()
    header.Parent = MainScroll
    Instance.new("UICorner", header).CornerRadius = UDim.new(0, 6)

    local body = Instance.new("Frame")
    body.Size = UDim2.new(1, 0, 0, 0)
    body.AutomaticSize = Enum.AutomaticSize.Y
    body.BackgroundColor3 = Color3.fromRGB(15, 15, 15)
    body.BorderSizePixel = 0
    body.LayoutOrder = getNewOrder()
    body.Parent = MainScroll
    Instance.new("UICorner", body).CornerRadius = UDim.new(0, 6)

    local bodyLayout = Instance.new("UIListLayout", body)
    bodyLayout.Padding = UDim.new(0, 6)
    bodyLayout.SortOrder = Enum.SortOrder.LayoutOrder

    local bodyPadding = Instance.new("UIPadding", body)
    bodyPadding.PaddingTop = UDim.new(0, 8)
    bodyPadding.PaddingBottom = UDim.new(0, 8)
    bodyPadding.PaddingLeft = UDim.new(0, 8)
    bodyPadding.PaddingRight = UDim.new(0, 8)

    local expanded = true
    registerButton(header, function()
        expanded = not expanded
        body.Visible = expanded
        header.Text = (expanded and "▼  " or "▶  ") .. titleText
    end)

    return body
end

-- ================= 透视类折叠组 =================
local ESPGroupBody = createGroup("透视类")

createToggle("准心锁", Config.Enabled, function(v) Config.Enabled = v; updateFovUI() end)
createToggle("团队检测", Config.TeamCheck, function(v) Config.TeamCheck = v end)
createToggle("墙体检测", Config.WallCheck, function(v) Config.WallCheck = v end)
createToggle("透视 (ESP)", Config.ESP, function(v) Config.ESP = v end, ESPGroupBody)
createToggle("透视血条", Config.ShowESPHealth, function(v) Config.ShowESPHealth = v end, ESPGroupBody)
createToggle("自动预判", Config.Prediction, function(v) Config.Prediction = v end)
createToggle("显示目标框", Config.ShowTargetUI, function(v)
    Config.ShowTargetUI = v
    TargetFrame.Visible = v
end)
createToggle("显示自身血量", Config.ShowSelfHP, function(v)
    Config.ShowSelfHP = v
    SelfHPFrame.Visible = v
end)

createToggle("夜视", Config.Fullbright, function(v)
    Config.Fullbright = v
    if v then applyFullbright() else removeFullbright() end
end)

-- ================= 性能优化折叠组 =================
local PerfGroupBody = createGroup("性能优化")

createToggle("低画质", Config.LowVisuals, function(v)
    Config.LowVisuals = v
    if v then applyLowVisuals() else removeLowVisuals() end
end, PerfGroupBody)

createToggle("实例优化", Config.InstanceOptimizer, function(v)
    Config.InstanceOptimizer = v
    if v then
        applyInstanceOptimizerPass()
    else
        restoreInstanceOptimizer()
    end
end, PerfGroupBody)

createToggle("粒子限制", Config.ParticleCap, function(v)
    Config.ParticleCap = v
    if v then
        applyParticleCapPass()
    else
        restoreParticleCap()
    end
end, PerfGroupBody)

createToggle("极致土豆", Config.UltraPotato, function(v)
    Config.UltraPotato = v
    if v then
        applyUltraPotatoPass()
    else
        restoreUltraPotato()
    end
end, PerfGroupBody)

createToggle("移除尸体", Config.DelCorpses, function(v)
    Config.DelCorpses = v
end, PerfGroupBody)

createToggle("快速交互", Config.FastInteract, function(v)
    Config.FastInteract = v
    if v then applyFastInteract() else removeFastInteract() end
end)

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

-- ================= 部位解析 =================
local function resolveAimPartFromRefs(refs)
    if Config.AimPart == "Chest" then
        local p = refs.upperTorso
        if p and p.Parent then return p end
        p = refs.torso
        if p and p.Parent then return p end
        p = refs.hrp
        if p and p.Parent then return p end
        p = refs.head
        if p and p.Parent then return p end
    else
        local p = refs.head
        if p and p.Parent then return p end
        p = refs.upperTorso
        if p and p.Parent then return p end
        p = refs.torso
        if p and p.Parent then return p end
        p = refs.hrp
        if p and p.Parent then return p end
    end
    return nil
end

-- ================= 统一过滤 =================
local function passesBasicFilter(model)
    if not isEntityAlive(model) then return false end
    local p = getPlayerFromChar(model)
    if p == LP then return false end
    if Config.TeamCheck and isTeammate(model) then return false end
    return true
end

local function passesAimFilter(model)
    if not passesBasicFilter(model) then return false end
    if isWhitelisted(model) then return false end
    return true
end

-- ================= FOV 控件 =================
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

-- ================= 白名单输入 =================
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

-- ================= 白名单 UI 刷新 =================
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
        if not passesBasicFilter(model) then return end
        local refs = getRefs(model)
        local part = resolveAimPartFromRefs(refs)
        if not part then return end
        local direction = (part.Position - camPos).Unit
        local dot = direction:Dot(lookVector)
        if dot > bestDot then
            bestDot = dot
            bestInst = getPlayerFromChar(model) or model
        end
        local sp, onScreen = Camera:WorldToViewportPoint(part.Position)
        if onScreen then
            local d = (Vector2.new(sp.X, sp.Y) - center).Magnitude
            if d < fallbackDist then
                fallbackDist = d
                fallbackInst = getPlayerFromChar(model) or model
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

-- ================= ESP 清理 =================
local function removeESP(model)
    if not model then return end
    local er = espRefs[model]
    if er then
        if er.hl and er.hl.Parent then er.hl:Destroy() end
        if er.billboard and er.billboard.Parent then er.billboard:Destroy() end
        espRefs[model] = nil
    end
end

local function cleanupESPHealth()
    for _, er in pairs(espRefs) do
        if er.billboard and er.billboard.Parent then er.billboard:Destroy() end
        er.billboard = nil
        er.fill = nil
        er.text = nil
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
    Config.DelCorpses = false
    pcall(function() RunService:UnbindFromRenderStep("AimAssistAim") end)

    for model, er in pairs(espRefs) do
        if er.hl and er.hl.Parent then er.hl:Destroy() end
        if er.billboard and er.billboard.Parent then er.billboard:Destroy() end
    end
    espRefs = setmetatable({}, {__mode = "k"})

    Config.Fullbright = false
    Config.LowVisuals = false
    removeFullbright()
    removeLowVisuals()
    syncGlobalShadows()

    restoreInstanceOptimizer()
    restoreParticleCap()
    restoreUltraPotato()
    removeFastInteract()

    for _, conn in ipairs(Connections) do pcall(function() conn:Disconnect() end) end
    Connections = {}
    for k in pairs(Whitelist) do Whitelist[k] = nil end
    if ScreenGui and ScreenGui.Parent then ScreenGui:Destroy() end
    getgenv().UnloadAim = nil
    print("[AimAssist] 已卸载。")
end
registerButton(UnloadBtn, UnloadAim)
getgenv().UnloadAim = UnloadAim

-- ================= NPC 增量扫描 =================
local npcSet = setmetatable({}, {__mode = "k"})

local function tryAddNPC(model)
    if not model:IsA("Model") then return end
    if model == LP.Character then return end
    if getPlayerFromChar(model) then return end
    if not model:FindFirstChildOfClass("Humanoid") then return end
    local anc = model:FindFirstAncestorOfClass("Model")
    while anc do
        if anc:FindFirstChildOfClass("Humanoid") then return end
        anc = anc:FindFirstAncestorOfClass("Model")
    end
    npcSet[model] = true
end

for _, d in ipairs(workspace:GetDescendants()) do tryAddNPC(d) end
addConnection(workspace.DescendantAdded:Connect(tryAddNPC))

task.spawn(function()
    while not isUnloaded do
        task.wait(0.5)
        local newCache = {}
        for m in pairs(npcSet) do
            if m.Parent and isEntityAlive(m) then
                table.insert(newCache, m)
            else
                npcSet[m] = nil
            end
        end
        NPCCache = newCache
    end
end)

-- ================= 死亡事件驱动清理 =================
local function bindDeathCleanup(model, hum)
    if boundDeath[model] == hum then return end
    boundDeath[model] = hum
    local diedConn = hum.Died:Connect(function()
        task.defer(function()
            removeESP(model)
        end)
    end)
    local ancConn = model.AncestryChanged:Connect(function(_, parent)
        if not parent then
            task.defer(function() removeESP(model) end)
        end
    end)
    addConnection(diedConn)
    addConnection(ancConn)
end

-- ================= ESP =================
local function applyESPHealth(model, isWhite, refs, er)
    local head = refs.head or refs.hrp
    local hum = refs.hum
    if not head or not head.Parent or not hum then return end

    local bb = er.billboard
    if not bb or not bb.Parent then
        bb = Instance.new("BillboardGui")
        bb.Name = "BrutalESPHealth"
        bb.Size = UDim2.new(0, 80, 0, 14)
        bb.StudsOffset = Vector3.new(0, 2.2, 0)
        bb.AlwaysOnTop = true
        bb.Adornee = head
        bb.MaxDistance = math.huge
        bb.Parent = head
        er.billboard = bb

        local bg = Instance.new("Frame")
        bg.Name = "Bg"
        bg.Size = UDim2.new(1, 0, 0, 8)
        bg.BackgroundColor3 = Color3.fromRGB(30, 30, 30)
        bg.BorderSizePixel = 0
        bg.Parent = bb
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
        er.fill = fill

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
        text.Parent = bb
        er.text = text
    end

    local fill = er.fill
    local text = er.text
    if not fill or not fill.Parent or not text or not text.Parent then
        er.billboard = nil
        er.fill = nil
        er.text = nil
        return
    end

    local maxHP = math.max(hum.MaxHealth, 1)
    local hp = math.clamp(hum.Health, 0, maxHP)
    local ratio = hp / maxHP
    fill.Size = UDim2.new(ratio, 0, 1, 0)

    if isWhite or (Config.TeamCheck and isTeammate(model)) then
        fill.BackgroundColor3 = Color3.fromRGB(0, 255, 0)
    else
        local p = getPlayerFromChar(model)
        if p then
            fill.BackgroundColor3 = Color3.fromRGB(255, 50, 50)
        else
            fill.BackgroundColor3 = Color3.fromRGB(255, 165, 0)
        end
    end

    text.Text = string.format("%d/%d", math.floor(hp), math.floor(maxHP))
end

local function applyESP(model, isWhite)
    if not model or not model.Parent then removeESP(model); return end
    local refs = getRefs(model)
    local hum = refs.hum
    if not hum or hum.Health <= 0 then removeESP(model); return end

    bindDeathCleanup(model, hum)

    local er = espRefs[model]
    if not er then
        er = {}
        espRefs[model] = er
    end

    local hl = er.hl
    if not hl or not hl.Parent then
        hl = Instance.new("Highlight")
        hl.Name = "BrutalESP"
        hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
        hl.Parent = model
        er.hl = hl
    end

    local isTeam = Config.TeamCheck and isTeammate(model)
    if isWhite or isTeam then
        hl.FillColor = Color3.fromRGB(0, 255, 0)
        hl.OutlineColor = Color3.fromRGB(0, 255, 0)
    else
        local p = getPlayerFromChar(model)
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

    if Config.ShowESPHealth then
        applyESPHealth(model, isWhite, refs, er)
    end
end

local lastESPState = Config.ESP
local lastShowHealthState = Config.ShowESPHealth

task.spawn(function()
    while not isUnloaded do
        task.wait(0.2)
        local nowESP = Config.ESP
        local nowShowHealth = Config.ShowESPHealth

        if nowESP then
            local seen = {}
            for _, p in ipairs(Players:GetPlayers()) do
                if p ~= LP and p.Character and isEntityAlive(p.Character) then
                    seen[p.Character] = true
                    applyESP(p.Character, isWhitelisted(p))
                end
            end
            for _, npc in ipairs(NPCCache) do
                if npc and npc.Parent and isEntityAlive(npc) then
                    seen[npc] = true
                    applyESP(npc, isWhitelisted(npc))
                end
            end
            local toClean = {}
            for model in pairs(espRefs) do
                if not seen[model] or not isEntityAlive(model) then
                    table.insert(toClean, model)
                end
            end
            for _, m in ipairs(toClean) do removeESP(m) end
        end

        if lastESPState and not nowESP then
            for model in pairs(espRefs) do removeESP(model) end
        end

        if lastShowHealthState and not nowShowHealth then
            cleanupESPHealth()
        end

        lastESPState = nowESP
        lastShowHealthState = nowShowHealth
    end
end)

-- ================= 自瞄 =================
local candidatesBuf = {}
local function compareDist(a, b) return a.dist < b.dist end
local raycastParams = RaycastParams.new()
raycastParams.FilterType = Enum.RaycastFilterType.Exclude
raycastParams.IgnoreWater = true

local function getClosestToCrosshair()
    local candidates = candidatesBuf
    table.clear(candidates)

    local center = Camera.ViewportSize / 2
    local camPos = Camera.CFrame.Position

    local function consider(model)
        if not passesAimFilter(model) then return end
        local refs = getRefs(model)
        local hum = refs.hum
        local part = resolveAimPartFromRefs(refs)
        if not (hum and hum.Health > 0 and part) then return end
        local sp, onScreen = Camera:WorldToViewportPoint(part.Position)
        if not onScreen then return end
        local d = (Vector2.new(sp.X, sp.Y) - center).Magnitude
        if d >= Config.FOV then return end
        table.insert(candidates, {model = model, part = part, dist = d})
    end

    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LP and p.Character then consider(p.Character) end
    end
    for _, npc in ipairs(NPCCache) do
        if npc and npc.Parent then consider(npc) end
    end

    if #candidates == 0 then return nil, nil end
    if #candidates > 1 then
        table.sort(candidates, compareDist)
    end

    local checked = 0
    for _, c in ipairs(candidates) do
        checked += 1
        if checked > 6 then break end
        local blocked = false
        if Config.WallCheck then
            local filter = { c.model }
            if LP.Character then table.insert(filter, LP.Character) end
            raycastParams.FilterDescendantsInstances = filter
            if workspace:Raycast(camPos, c.part.Position - camPos, raycastParams) then
                blocked = true
            end
        end
        if not blocked then
            local refs = getRefs(c.model)
            local hrp = refs.hrp
            local predicted = c.part.Position
            if Config.Prediction and hrp and hrp.Parent then
                local t = (c.part.Position - camPos).Magnitude / Config.BulletSpeed
                predicted = c.part.Position + hrp.AssemblyLinearVelocity * t * Config.PredictMultiplier
            end
            return c.part, predicted
        end
    end
    return nil, nil
end

RunService:BindToRenderStep("AimAssistAim", Enum.RenderPriority.Camera.Value + 2, function()
    if isUnloaded or not Config.Enabled then return end
    local target, aimPos = getClosestToCrosshair()
    if not (target and aimPos) then return end
    local lpRefs = lpChar and getRefs(lpChar)
    local hrp = lpRefs and lpRefs.hrp
    if not hrp or not hrp.Parent then return end
    Camera.CFrame = CFrame.lookAt(Camera.CFrame.Position, aimPos)
    if Config.BodyLock then
        local cur = hrp.Position
        hrp.CFrame = CFrame.lookAt(cur, Vector3.new(aimPos.X, cur.Y, aimPos.Z))
    end
end)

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

task.defer(function()
    task.wait(1)
    if isUnloaded then return end
    for _, d in ipairs(workspace:GetDescendants()) do
        if d:IsA("BillboardGui") and d.Name == "BrutalESPHealth" then
            d:Destroy()
        elseif d:IsA("Highlight") and d.Name == "BrutalESP" then
            d:Destroy()
        end
    end
end)

updateFovUI()
RefreshWhitelistUI()
print("[移动端适配版·折叠组(透视类/性能优化含移除尸体)·Fullbright·FastInteract] 已注入。")
