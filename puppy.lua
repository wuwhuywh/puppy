-- [合并版] AimAssist + 性能优化器
-- 死亡清理/自定义死亡判定/顶部拖动/缩小开关/白名单/自身HP/ESP血条/透视折叠
-- /部位切换/交互加速/夜视/距离控制/碰撞箱/预判/重力补偿
-- + 全量性能优化（全局阴影/后处理/地形/VFX/光源/远处阴影/Billboard/贴花/SurfaceAppearance/角色细节）
if getgenv().UnloadAim then getgenv().UnloadAim() end

local Players           = game:GetService("Players")
local RunService        = game:GetService("RunService")
local UserInputService  = game:GetService("UserInputService")
local TweenService      = game:GetService("TweenService")
local CollectionService = game:GetService("CollectionService")
local Lighting          = game:GetService("Lighting")
local Workspace         = workspace
local Camera            = Workspace.CurrentCamera
local LP                = Players.LocalPlayer

-- ================= AimAssist Config =================
local Config = {
    Enabled = true, AimPart = "Head", BodyLock = true, WallCheck = true,
    ESP = true, FOV = 150, BulletSpeed = 1000, Prediction = false,
    PredictMode = "distance",
    PredictMultiplier = 0.4,
    PredictMin = 0.4,
    PredictMax = 1.2,
    PredictDistanceScale = 250,
    PredictGravity = false,
    BulletGravity = 196,
    ShowTargetUI = false, TeamCheck = true,
    ShowSelfHP = true,
    ShowESPHealth = true,
    QuickInteract = true,
    NightVision = false,
    ESPDistance = 300,
    AimDistance = 300,
    Hitbox = false,
    HitboxPart = "Head",
    HitboxSize = Vector3.new(6, 6, 6),
}

-- ================= 性能优化 Config =================
local PERF = {
    SCAN_CHUNK       = 220,
    UPDATE_INTERVAL  = 0.8,
    QUEUE_BATCH      = 150,

    CULL_VFX_DIST    = 65,
    CULL_LIGHT_DIST  = 60,
    CULL_SHADOW_DIST = 85,
    CULL_ANIM_DIST   = 95,
    CULL_CHAR_DETAIL_DIST = 85,
    CULL_BILLBOARD_DIST = 75,
    CULL_TEX_DIST    = 125,
}
local PerfState = {
    MASTER        = true,
    GLOBAL_SHADOW = true,
    POST_FX       = true,
    TERRAIN       = true,
    VFX           = true,
    LIGHT         = true,
    SHADOW        = true,
    BILLBOARD     = true,
    DECAL         = true,
    SURFACE       = true,
    CHAR_DETAIL   = true,
}
local PERF_TOGGLE_ORDER = {
    "GLOBAL_SHADOW","POST_FX","TERRAIN","VFX","LIGHT",
    "SHADOW","BILLBOARD","DECAL","SURFACE","CHAR_DETAIL",
}
local PERF_LABELS = {
    MASTER        = "总开关",
    GLOBAL_SHADOW = "全局阴影",
    POST_FX       = "后处理特效",
    TERRAIN       = "地形装饰",
    VFX           = "粒子特效",
    LIGHT         = "局部光源",
    SHADOW        = "远处阴影",
    BILLBOARD     = "名称/血条",
    DECAL         = "贴花纹理",
    SURFACE       = "PBR 材质",
    CHAR_DETAIL   = "角色细节",
}

-- ================= 连接 / 状态 =================
local Connections = {}
local isUnloaded, activeHighlights, ButtonRegistry, NPCCache, unloadStarted
    = false, {}, {}, {}, false
local function addConnection(c) table.insert(Connections, c) end
local function safeSet(inst, prop, value) pcall(function() inst[prop] = value end) end
local function weak() return setmetatable({}, {__mode = "k"}) end

-- 优化器快照表（弱键，避免长对局膨胀）
local origVFX          = weak()
local origLight        = weak()
local origShadow       = weak()
local origBillboard    = weak()
local origAnimate      = weak()
local origDecalTex     = weak()
local origDecalT       = weak()
local origSurfaceParent= weak()
local origAccParent    = weak()

local origLighting = {
    GlobalShadows = nil,
    ShadowSoftness = nil,
    EnvironmentDiffuseScale = nil,
    EnvironmentSpecularScale = nil,
    FogEnd = nil,
    Brightness = nil,
    Ambient = nil,
    OutdoorAmbient = nil,
    ClockTime = nil,
    PostFx = weak(),
    Terrain = nil,
    TerrainWater = {},
}
local lightingSnapshotted = false
local nvCC = nil  -- NightVision ColorCorrectionEffect，统一排除

-- ================= 队伍 Adapter（原样） =================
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
local teamCache = weak()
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

-- ================= 存活判定 =================
local aliveCache = weak()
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

-- ================= 白名单 =================
local Whitelist = weak()
local function resolveEntity(inst)
    if not inst or typeof(inst) ~= "Instance" then return nil end
    if inst:IsA("Player") then return inst end
    if inst:IsA("Model") then return Players:GetPlayerFromCharacter(inst) or inst end
    if inst:IsA("BasePart") then
        local model = inst:FindFirstAncestorOfClass("Model")
        if model then return Players:GetPlayerFromCharacter(model) or model end
    end
    return nil
end
local function getEntityName(inst)
    if not inst then return "?" end
    if typeof(inst) ~= "Instance" then return tostring(inst) end
    if inst:IsA("Player") then return (inst.DisplayName ~= "" and inst.DisplayName) or inst.Name end
    return inst.Name or tostring(inst)
end
local function isWhitelisted(inst)
    local ent = resolveEntity(inst)
    return ent ~= nil and Whitelist[ent] == true
end

-- cleanupESPHealth 提前定义
local function cleanupESPHealth()
    for _, d in ipairs(Workspace:GetDescendants()) do
        if d:IsA("BillboardGui") and d.Name == "BrutalESPHealth" then d:Destroy() end
    end
end

-- ================= 交互加速 =================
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

-- 分帧扫描 + token：旧扫描在开关翻转后立刻让路，避免覆盖新状态；每 200 实例让出一次主线程
local sweepToken = 0
local function sweepInteract(enable)
    sweepToken += 1
    local myToken = sweepToken
    task.spawn(function()
        local stack = { Workspace }
        local count = 0
        while #stack > 0 and sweepToken == myToken and not isUnloaded do
            local node = table.remove(stack)
            local ok, children = pcall(function() return node:GetChildren() end)
            if ok then
                for _, child in ipairs(children) do
                    table.insert(stack, child)
                    if child:IsA("ProximityPrompt") then
                        setInteractPrompt(child, enable)
                    end
                    count += 1
                    if count >= 200 then
                        count = 0
                        task.wait()
                    end
                end
            end
        end
    end)
end
addConnection(Workspace.DescendantAdded:Connect(function(d)
    if Config.QuickInteract and d:IsA("ProximityPrompt") then
        task.defer(function() setInteractPrompt(d, true) end)
    end
end))
if Config.QuickInteract then task.defer(function() sweepInteract(true) end) end

-- ================= 碰撞箱 =================
local hitboxCache = weak()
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
-- [Fix] cleanupHitbox 加 part.Parent 检查 + pcall，避免已销毁 part 抛错
local function cleanupHitbox(part)
    local d = hitboxCache[part]
    if not d then return end
    if part.Parent then
        pcall(function()
            part.Size = d.Size
            part.Transparency = d.Transparency
            part.CanCollide = d.CanCollide
        end)
    end
    hitboxCache[part] = nil
end
-- [Fix] 先收集再遍历，避免遍历中删键
local function cleanupAllHitboxes()
    local parts = {}
    for part in pairs(hitboxCache) do table.insert(parts, part) end
    for _, part in ipairs(parts) do cleanupHitbox(part) end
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

-- ================= Light 快照 & 夜视 (统一入口) =================
local function snapshotLighting()
    if lightingSnapshotted then return end
    lightingSnapshotted = true
    origLighting.GlobalShadows            = Lighting.GlobalShadows
    origLighting.ShadowSoftness           = Lighting.ShadowSoftness
    origLighting.EnvironmentDiffuseScale  = Lighting.EnvironmentDiffuseScale
    origLighting.EnvironmentSpecularScale = Lighting.EnvironmentSpecularScale
    origLighting.FogEnd                   = Lighting.FogEnd
    origLighting.Brightness               = Lighting.Brightness
    origLighting.Ambient                  = Lighting.Ambient
    origLighting.OutdoorAmbient           = Lighting.OutdoorAmbient
    origLighting.ClockTime                = Lighting.ClockTime
    for _, inst in ipairs(Lighting:GetChildren()) do
        if inst:IsA("PostEffect") and inst ~= nvCC and origLighting.PostFx[inst] == nil then
            origLighting.PostFx[inst] = inst.Enabled
        end
    end
    local terrain = Workspace:FindFirstChildOfClass("Terrain")
    if terrain and origLighting.Terrain == nil then
        origLighting.Terrain = terrain
        origLighting.TerrainWater = {
            Decoration       = terrain.Decoration,
            WaterWaveSize    = terrain.WaterWaveSize,
            WaterWaveSpeed   = terrain.WaterWaveSpeed,
            WaterReflectance = terrain.WaterReflectance,
        }
    end
end

-- 统一派生 Lighting：NightVision 与优化器 GlobalShadow 都改 GlobalShadows/FogEnd，走此函数
local function refreshGlobalLighting()
    snapshotLighting()
    local wantNoShadows = (PerfState.MASTER and PerfState.GLOBAL_SHADOW) or Config.NightVision
    safeSet(Lighting, "GlobalShadows", (not wantNoShadows) and origLighting.GlobalShadows or false)

    -- FogEnd：夜视抬高到极大，优化器压低到 140；两者都开时取「优化器」优先级
    local baseFog = origLighting.FogEnd
    if baseFog == nil then baseFog = 1000 end
    local fogEnd = baseFog
    if Config.NightVision then
        fogEnd = math.max(fogEnd, 1e6)
    end
    if PerfState.MASTER and PerfState.GLOBAL_SHADOW then
        fogEnd = math.min(fogEnd, 140)
    end
    safeSet(Lighting, "FogEnd", fogEnd)

    -- 夜视独有：Brightness / Ambient / OutdoorAmbient
    if Config.NightVision then
        safeSet(Lighting, "Brightness",     2)
        safeSet(Lighting, "Ambient",        Color3.fromRGB(140, 140, 140))
        safeSet(Lighting, "OutdoorAmbient", Color3.fromRGB(140, 140, 140))
    else
        safeSet(Lighting, "Brightness",     origLighting.Brightness)
        safeSet(Lighting, "Ambient",        origLighting.Ambient)
        safeSet(Lighting, "OutdoorAmbient", origLighting.OutdoorAmbient)
    end

    -- 优化器其它 Lighting 改动
    if PerfState.MASTER and PerfState.GLOBAL_SHADOW then
        safeSet(Lighting, "ShadowSoftness", 0)
        safeSet(Lighting, "EnvironmentDiffuseScale", 0)
        safeSet(Lighting, "EnvironmentSpecularScale", 0)
    else
        safeSet(Lighting, "ShadowSoftness", origLighting.ShadowSoftness)
        safeSet(Lighting, "EnvironmentDiffuseScale", origLighting.EnvironmentDiffuseScale)
        safeSet(Lighting, "EnvironmentSpecularScale", origLighting.EnvironmentSpecularScale)
    end
end

local function setNightVision(enable)
    Config.NightVision = enable
    refreshGlobalLighting()
    if enable then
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
        if nvCC and nvCC.Parent then nvCC.Enabled = false end
    end
end

-- ================= PostFX / Terrain (排除 nvCC) =================
local function applyPostFx(enabled)
    snapshotLighting()
    for fx, orig in pairs(origLighting.PostFx) do
        if fx.Parent and fx ~= nvCC then
            safeSet(fx, "Enabled", enabled and false or orig)
        end
    end
    if enabled then
        for _, inst in ipairs(Lighting:GetChildren()) do
            if inst:IsA("PostEffect") and inst ~= nvCC then
                if origLighting.PostFx[inst] == nil then
                    origLighting.PostFx[inst] = inst.Enabled
                end
                safeSet(inst, "Enabled", false)
            end
        end
    end
end

local function applyTerrain(enabled)
    snapshotLighting()
    local terrain = origLighting.Terrain or Workspace:FindFirstChildOfClass("Terrain")
    if not terrain then return end
    if enabled then
        safeSet(terrain, "Decoration",       false)
        safeSet(terrain, "WaterWaveSize",    0)
        safeSet(terrain, "WaterWaveSpeed",   0)
        safeSet(terrain, "WaterReflectance", 0)
    else
        for k, v in pairs(origLighting.TerrainWater) do
            safeSet(terrain, k, v)
        end
    end
end

-- ================= 优化器分类 =================
local VFX_TYPES        = { ParticleEmitter=true, Smoke=true, Fire=true, Sparkles=true, Trail=true, Beam=true }
local LIGHT_TYPES      = { PointLight=true, SpotLight=true, SurfaceLight=true }
local CHAR_DETAIL_TYPES= { Accessory=true, Shirt=true, Pants=true }

local vfxList, lightList, shadowList, billboardList
local charList, decalList, surfaceList, accList
vfxList, lightList, shadowList, billboardList = {}, {}, {}, {}
charList, decalList, surfaceList, accList      = {}, {}, {}, {}

local pendingQueue = {}
local running = true

local function classify(inst)
    local c = inst.ClassName
    if VFX_TYPES[c] then
        if origVFX[inst] == nil then
            origVFX[inst] = inst.Enabled
            table.insert(vfxList, inst)
        end
    elseif LIGHT_TYPES[c] then
        if origLight[inst] == nil then
            origLight[inst] = inst.Enabled
            table.insert(lightList, inst)
        end
    elseif c == "BillboardGui" then
        if origBillboard[inst] == nil then
            origBillboard[inst] = inst.Enabled
            table.insert(billboardList, inst)
        end
    elseif c == "Decal" or c == "Texture" then
        if origDecalTex[inst] == nil then
            origDecalTex[inst] = inst.Texture
            origDecalT[inst]   = inst.Transparency
            table.insert(decalList, inst)
        end
    elseif c == "SurfaceAppearance" then
        if origSurfaceParent[inst] == nil and inst.Parent ~= nil then
            origSurfaceParent[inst] = inst.Parent
            table.insert(surfaceList, inst)
        end
    elseif c == "BasePart" then
        if inst.CastShadow and origShadow[inst] == nil then
            origShadow[inst] = true
            table.insert(shadowList, inst)
        end
    elseif c == "LocalScript" and inst.Name == "Animate" then
        local hum = inst.Parent
        if hum and hum:IsA("Humanoid") then
            local model = hum.Parent
            if model and model:IsA("Model") and model ~= LP.Character then
                if origAnimate[inst] == nil then
                    origAnimate[inst] = inst.Disabled
                    table.insert(charList, model)
                end
            end
        end
    elseif CHAR_DETAIL_TYPES[c] then
        if origAccParent[inst] == nil and inst.Parent ~= nil then
            -- [Fix #1] 本地玩家的 Accessory/Shirt/Pants 不记录，否则 reapply 会把 Parent 置 nil 扒掉自己衣服
            local lpChar = LP.Character
            if not (lpChar and inst:IsDescendantOf(lpChar)) then
                origAccParent[inst] = inst.Parent
                table.insert(accList, inst)
            end
        end
    end
end

local function chunkedScan(root)
    local stack = { root }
    local count = 0
    while #stack > 0 and running do
        local node = table.remove(stack)
        local ok, children = pcall(function() return node:GetChildren() end)
        if ok then
            for _, child in ipairs(children) do
                table.insert(stack, child)
                classify(child)
                count += 1
                if count >= PERF.SCAN_CHUNK then
                    count = 0
                    task.wait()
                end
            end
        end
    end
end

local function updateCulling()
    if not running then return end
    if not Camera or not Camera.Parent then
        Camera = Workspace.CurrentCamera
        if not Camera then return end
    end
    local camPos = Camera.CFrame.Position

    if PerfState.MASTER and PerfState.VFX then
        for _, inst in ipairs(vfxList) do
            if inst.Parent then
                local ok, pos = pcall(function()
                    if inst:IsA("Beam") or inst:IsA("Trail") then
                        return inst.Attachment0 and inst.Attachment0.WorldPosition or inst.Parent.Position
                    end
                    return inst.Parent.Position
                end)
                if ok and pos then
                    local d = (pos - camPos).Magnitude
                    safeSet(inst, "Enabled", d <= PERF.CULL_VFX_DIST and (origVFX[inst] ~= false))
                end
            end
        end
    end

    if PerfState.MASTER and PerfState.LIGHT then
        -- [Fix #2] PointLight/SpotLight/SurfaceLight 常挂 Attachment/Model，inst.Parent 无 .Position
        -- 原代码直接 inst.Parent.Position 抛错，会让整轮 updateCulling 在 LIGHT 阶段中断，
        -- 导致后续 SHADOW/BILLBOARD/DECAL/CHAR_DETAIL 全部失效。按 Parent 类型取位，取不到就跳过。
        for _, inst in ipairs(lightList) do
            if inst.Parent then
                local p = inst.Parent
                local pos
                if p:IsA("BasePart") or p:IsA("Attachment") then
                    pos = p.Position
                elseif p:IsA("Model") then
                    local prim = p.PrimaryPart or p:FindFirstChildWhichIsA("BasePart")
                    pos = prim and prim.Position
                end
                if pos then
                    local d = (pos - camPos).Magnitude
                    safeSet(inst, "Enabled", d <= PERF.CULL_LIGHT_DIST and (origLight[inst] ~= false))
                end
            end
        end
    end

    if PerfState.MASTER and PerfState.SHADOW then
        for _, part in ipairs(shadowList) do
            if part.Parent then
                local d = (part.Position - camPos).Magnitude
                safeSet(part, "CastShadow", d <= PERF.CULL_SHADOW_DIST and (origShadow[part] ~= false))
            end
        end
    end

    if PerfState.MASTER and PerfState.BILLBOARD then
        for _, gui in ipairs(billboardList) do
            if gui.Parent then
                local adornee = gui.Adornee or gui.Parent
                if adornee and adornee:IsA("BasePart") then
                    local d = (adornee.Position - camPos).Magnitude
                    safeSet(gui, "Enabled", d <= PERF.CULL_BILLBOARD_DIST and (origBillboard[gui] ~= false))
                end
            end
        end
    end

    if PerfState.MASTER and PerfState.DECAL then
        for _, decal in ipairs(decalList) do
            local parent = decal.Parent
            if parent and parent:IsA("BasePart") then
                local d = (parent.Position - camPos).Magnitude
                if d > PERF.CULL_TEX_DIST then
                    if decal.Texture ~= "" then
                        safeSet(decal, "Texture", "")
                        safeSet(decal, "Transparency", 1)
                    end
                else
                    if origDecalTex[decal] and decal.Texture ~= origDecalTex[decal] then
                        safeSet(decal, "Texture", origDecalTex[decal])
                    end
                    safeSet(decal, "Transparency", origDecalT[decal] or 0)
                end
            end
        end
    end

    if PerfState.MASTER and PerfState.CHAR_DETAIL then
        local seen = {}
        for _, model in ipairs(charList) do
            if model.Parent and not seen[model] then
                seen[model] = true
                local root = model:FindFirstChild("HumanoidRootPart") or model:FindFirstChild("Head")
                if root and root:IsA("BasePart") then
                    local d = (root.Position - camPos).Magnitude
                    local hum = model:FindFirstChildOfClass("Humanoid")
                    if hum then
                        local anim = hum:FindFirstChild("Animate")
                        if anim and anim:IsA("LocalScript") then
                            safeSet(anim, "Disabled", d > PERF.CULL_ANIM_DIST)
                        end
                    end
                end
            end
        end
    end
end

local function processQueue()
    if #pendingQueue == 0 then return end
    local n = math.min(#pendingQueue, PERF.QUEUE_BATCH)
    for _ = 1, n do
        -- O(1) 末尾弹出，顺序无影响
        local inst = table.remove(pendingQueue)
        if inst and inst.Parent then pcall(classify, inst) end
    end
end

-- 分类撤销 / 重应用
local function restoreCategory(key)
    if key == "VFX" then
        for inst, en in pairs(origVFX) do if inst.Parent then safeSet(inst, "Enabled", en) end end
    elseif key == "LIGHT" then
        for inst, en in pairs(origLight) do if inst.Parent then safeSet(inst, "Enabled", en) end end
    elseif key == "SHADOW" then
        for part, cs in pairs(origShadow) do if part.Parent then safeSet(part, "CastShadow", cs) end end
    elseif key == "BILLBOARD" then
        for gui, en in pairs(origBillboard) do if gui.Parent then safeSet(gui, "Enabled", en) end end
    elseif key == "DECAL" then
        for decal, tex in pairs(origDecalTex) do
            if decal.Parent then
                safeSet(decal, "Texture", tex)
                safeSet(decal, "Transparency", origDecalT[decal] or 0)
            end
        end
    elseif key == "SURFACE" then
        for sa, parent in pairs(origSurfaceParent) do
            if sa and parent then pcall(function() sa.Parent = parent end) end
        end
    elseif key == "CHAR_DETAIL" then
        for anim, disabled in pairs(origAnimate) do
            if anim.Parent then safeSet(anim, "Disabled", disabled) end
        end
        for acc, parent in pairs(origAccParent) do
            if acc and parent then pcall(function() acc.Parent = parent end) end
        end
    end
end

local function reapplyCategory(key)
    if key == "VFX" then
        for inst in pairs(origVFX) do if inst.Parent then safeSet(inst, "Enabled", false) end end
    elseif key == "LIGHT" then
        for inst in pairs(origLight) do if inst.Parent then safeSet(inst, "Enabled", false) end end
    elseif key == "SHADOW" then
        for part in pairs(origShadow) do if part.Parent then safeSet(part, "CastShadow", false) end end
    elseif key == "BILLBOARD" then
        for gui in pairs(origBillboard) do if gui.Parent then safeSet(gui, "Enabled", false) end end
    elseif key == "DECAL" then
        for decal in pairs(origDecalTex) do
            if decal.Parent then
                safeSet(decal, "Texture", "")
                safeSet(decal, "Transparency", 1)
            end
        end
    elseif key == "SURFACE" then
        for sa, parent in pairs(origSurfaceParent) do
            if sa and parent then pcall(function() sa.Parent = nil end) end
        end
    elseif key == "CHAR_DETAIL" then
        for anim in pairs(origAnimate) do if anim.Parent then safeSet(anim, "Disabled", true) end end
        for acc, parent in pairs(origAccParent) do
            if acc and parent then pcall(function() acc.Parent = nil end) end
        end
    end
end

local function setPerf(key, value)
    PerfState[key] = value
    if key == "MASTER" then
        if value then
            refreshGlobalLighting()
            applyPostFx(PerfState.POST_FX)
            applyTerrain(PerfState.TERRAIN)
            for _, k in ipairs({"VFX","LIGHT","SHADOW","BILLBOARD","DECAL","SURFACE","CHAR_DETAIL"}) do
                if PerfState[k] then reapplyCategory(k) else restoreCategory(k) end
            end
        else
            refreshGlobalLighting()
            applyPostFx(false)
            applyTerrain(false)
            for _, k in ipairs({"VFX","LIGHT","SHADOW","BILLBOARD","DECAL","SURFACE","CHAR_DETAIL"}) do
                restoreCategory(k)
            end
        end
        return
    end
    if key == "GLOBAL_SHADOW" then
        refreshGlobalLighting()
    elseif key == "POST_FX" then
        applyPostFx(PerfState.MASTER and value)
    elseif key == "TERRAIN" then
        applyTerrain(PerfState.MASTER and value)
    else
        if not PerfState.MASTER then return end
        if value then reapplyCategory(key) else restoreCategory(key) end
    end
end

-- ================= UI 构建 =================
local ScreenGui = Instance.new("ScreenGui")
ScreenGui.Name = "AimAssistUI"
ScreenGui.ResetOnSpawn = false
ScreenGui.IgnoreGuiInset = true
ScreenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
local ok = pcall(function() ScreenGui.Parent = (gethui and gethui()) or game:GetService("CoreGui") end)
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

-- 自身血量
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
UIPadding.PaddingTop    = UDim.new(0, 34)
UIPadding.PaddingBottom = UDim.new(0, 12)
UIPadding.PaddingLeft   = UDim.new(0, 10)
UIPadding.PaddingRight  = UDim.new(0, 12)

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

-- ================= 折叠组：透视类 =================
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
    sweepInteract(v)
end)
createToggle("夜视", Config.NightVision, function(v)
    setNightVision(v)
end)

local hitboxToggle = createToggle("碰撞箱", Config.Hitbox, function(v)
    Config.Hitbox = v
    if not v then cleanupAllHitboxes() end
end)

-- ================= 碰撞箱大小 =================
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

-- [Fix] 直接更新已缓存 part.Size，不再 cleanup（消除 1s 闪烁）
local function setHitboxSize(newSize)
    newSize = math.clamp(math.floor(newSize), 1, 30)
    Config.HitboxSize = Vector3.new(newSize, newSize, newSize)
    HitboxSizeLabel.Text = "碰撞箱大小: " .. newSize
    if Config.Hitbox then
        for part in pairs(hitboxCache) do
            if part.Parent then
                pcall(function() part.Size = Config.HitboxSize end)
            end
        end
    end
end
registerButton(HBMinus, function() setHitboxSize(Config.HitboxSize.X - 1) end)
registerButton(HBPlus,  function() setHitboxSize(Config.HitboxSize.X + 1) end)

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

-- ================= R6/R15 Part 解析 =================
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

local function getEntityRootPos(model)
    local root = model:FindFirstChild("HumanoidRootPart") or model:FindFirstChild("Head")
    return root and root.Position
end
local function isWithinESPRange(model)
    -- [Fix #6] 死亡/切图瞬间 Camera 失效会让 Camera.CFrame.Position 抛错，中断当次 ESP 循环
    if not Camera or not Camera.Parent then
        Camera = Workspace.CurrentCamera
        if not Camera then return false end
    end
    local pos = getEntityRootPos(model)
    if not pos then return false end
    return (Camera.CFrame.Position - pos).Magnitude <= Config.ESPDistance
end

-- ================= FOV / ESP距离 / 自瞄距离 / 预判尺度 控件 =================
local function makeStepper(labelText, getValue, setValue, step, fmt)
    local C = Instance.new("Frame")
    C.Size = UDim2.new(1, 0, 0, 30)
    C.BackgroundTransparency = 1
    C.LayoutOrder = getNewOrder()
    C.Parent = MainScroll
    local L = Instance.new("TextLabel", C)
    L.Size = UDim2.new(0, 140, 1, 0)
    L.BackgroundTransparency = 1
    L.Text = fmt(getValue())
    L.TextColor3 = Color3.fromRGB(230, 230, 230)
    L.TextXAlignment = Enum.TextXAlignment.Left
    L.Font = Enum.Font.GothamBold
    L.TextSize = 14
    local M = Instance.new("TextButton", C)
    M.Size = UDim2.new(0, 35, 0, 28)
    M.Position = UDim2.new(1, -85, 0, 1)
    M.BackgroundColor3 = Color3.fromRGB(60, 60, 60)
    M.Text = "-"
    M.TextColor3 = Color3.new(1, 1, 1)
    M.TextSize = 20
    M.Font = Enum.Font.GothamBold
    Instance.new("UICorner", M).CornerRadius = UDim.new(0, 6)
    local P = Instance.new("TextButton", C)
    P.Size = UDim2.new(0, 45, 0, 28)
    P.Position = UDim2.new(1, -45, 0, 1)
    P.BackgroundColor3 = Color3.fromRGB(60, 60, 60)
    P.Text = "+"
    P.TextColor3 = Color3.new(1, 1, 1)
    P.TextSize = 20
    P.Font = Enum.Font.GothamBold
    Instance.new("UICorner", P).CornerRadius = UDim.new(0, 6)
    registerButton(M, function()
        setValue(getValue() - step)
        L.Text = fmt(getValue())
    end)
    registerButton(P, function()
        setValue(getValue() + step)
        L.Text = fmt(getValue())
    end)
    return L
end

makeStepper("FOV", function() return Config.FOV end,
    function(v) Config.FOV = math.clamp(v, 20, 500); updateFovUI() end,
    20, function(v) return "FOV: " .. v end)

makeStepper("ESP距离", function() return Config.ESPDistance end,
    function(v) Config.ESPDistance = math.clamp(v, 100, 5000) end,
    100, function(v) return "ESP距离: " .. v end)

makeStepper("自瞄距离", function() return Config.AimDistance end,
    function(v) Config.AimDistance = math.clamp(v, 50, 2000) end,
    50, function(v) return "自瞄距离: " .. v end)

makeStepper("预判距离尺度", function() return Config.PredictDistanceScale end,
    function(v) Config.PredictDistanceScale = math.clamp(v, 50, 2000) end,
    50, function(v) return "预判距离尺度: " .. v end)

-- ================= 白名单 UI =================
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

-- ================= 性能优化折叠组 =================
local PerfGroupHeader = Instance.new("TextButton")
PerfGroupHeader.Size = UDim2.new(1, 0, 0, 28)
PerfGroupHeader.BackgroundColor3 = Color3.fromRGB(40, 40, 40)
PerfGroupHeader.Text = "▼  性能优化"
PerfGroupHeader.TextColor3 = Color3.fromRGB(230, 230, 230)
PerfGroupHeader.TextSize = 13
PerfGroupHeader.Font = Enum.Font.GothamBold
PerfGroupHeader.TextXAlignment = Enum.TextXAlignment.Left
PerfGroupHeader.AutoButtonColor = false
PerfGroupHeader.LayoutOrder = getNewOrder()
PerfGroupHeader.Parent = MainScroll
Instance.new("UICorner", PerfGroupHeader).CornerRadius = UDim.new(0, 6)

local PerfGroupBody = Instance.new("Frame")
PerfGroupBody.Size = UDim2.new(1, 0, 0, 0)
PerfGroupBody.AutomaticSize = Enum.AutomaticSize.Y
PerfGroupBody.BackgroundColor3 = Color3.fromRGB(15, 15, 15)
PerfGroupBody.BorderSizePixel = 0
PerfGroupBody.LayoutOrder = getNewOrder()
PerfGroupBody.Parent = MainScroll
Instance.new("UICorner", PerfGroupBody).CornerRadius = UDim.new(0, 6)
local PerfGroupBodyLayout = Instance.new("UIListLayout", PerfGroupBody)
PerfGroupBodyLayout.Padding = UDim.new(0, 6)
PerfGroupBodyLayout.SortOrder = Enum.SortOrder.LayoutOrder
local PerfGroupBodyPadding = Instance.new("UIPadding", PerfGroupBody)
PerfGroupBodyPadding.PaddingTop = UDim.new(0, 8)
PerfGroupBodyPadding.PaddingBottom = UDim.new(0, 8)
PerfGroupBodyPadding.PaddingLeft = UDim.new(0, 8)
PerfGroupBodyPadding.PaddingRight = UDim.new(0, 8)

local perfGroupExpanded = false
PerfGroupBody.Visible = false
PerfGroupHeader.Text = "▶  性能优化"
registerButton(PerfGroupHeader, function()
    perfGroupExpanded = not perfGroupExpanded
    PerfGroupBody.Visible = perfGroupExpanded
    PerfGroupHeader.Text = perfGroupExpanded and "▼  性能优化" or "▶  性能优化"
end)

createToggle(PERF_LABELS.MASTER, PerfState.MASTER, function(v) setPerf("MASTER", v) end, PerfGroupBody)
for _, key in ipairs(PERF_TOGGLE_ORDER) do
    createToggle(PERF_LABELS[key], PerfState[key], function(v) setPerf(key, v) end, PerfGroupBody)
end

-- ================= ESP 清理 =================
local function removeESP(model)
    if not model then return end
    if activeHighlights[model] then
        if activeHighlights[model].Parent then activeHighlights[model]:Destroy() end
        activeHighlights[model] = nil
    end
    local hl = model:FindFirstChild("BrutalESP")
    if hl then hl:Destroy() end
    for _, d in ipairs(model:GetDescendants()) do
        if d:IsA("BillboardGui") and d.Name == "BrutalESPHealth" then d:Destroy() end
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
    -- [Fix #4] 幂等守卫：连点卸载或外部重复调用 getgenv().UnloadAim() 会二次操作已销毁 ScreenGui
    if unloadStarted then return end
    unloadStarted = true
    isUnloaded = true
    running = false
    Config.Enabled = false
    Config.ESP = false
    Config.Hitbox = false
    pcall(function() RunService:UnbindFromRenderStep("AimAssistAim") end)
    for model in pairs(activeHighlights) do removeESP(model) end
    activeHighlights = {}
    cleanupESPHealth()
    cleanupAllHitboxes()
    sweepInteract(false)
    -- 恢复性能优化
    pcall(function() setPerf("MASTER", false) end)
    setNightVision(false)
    if nvCC and nvCC.Parent then nvCC:Destroy() end
    nvCC = nil
    for _, conn in pairs(Connections) do pcall(function() conn:Disconnect() end) end
    Connections = {}
    for k in pairs(Whitelist) do Whitelist[k] = nil end
    if ScreenGui and ScreenGui.Parent then ScreenGui:Destroy() end
    getgenv().UnloadAim = nil
    print("[AimAssist] 已卸载。")
end
registerButton(UnloadBtn, UnloadAim)
getgenv().UnloadAim = UnloadAim

-- ================= NPC 扫描 + 碰撞箱（1s） =================
task.spawn(function()
    while not isUnloaded do
        task.wait(1)
        local newCache = {}
        for _, obj in ipairs(Workspace:GetDescendants()) do
            if obj:IsA("Model") and obj ~= LP.Character then
                if isEntityAlive(obj) and not Players:GetPlayerFromCharacter(obj) then
                    local ancestorModel = obj:FindFirstAncestorOfClass("Model")
                    local nested = false
                    while ancestorModel do
                        if ancestorModel:FindFirstChildOfClass("Humanoid") then
                            nested = true; break
                        end
                        ancestorModel = ancestorModel:FindFirstAncestorOfClass("Model")
                    end
                    if not nested then table.insert(newCache, obj) end
                end
            end
        end
        NPCCache = newCache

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
            for _, npc in ipairs(NPCCache) do handleModel(npc) end
        end
    end
end)

-- ================= ESP =================
local function applyESPHealth(model, isWhite)
    if not Config.ShowESPHealth then return end
    if not isEntityAlive(model) then return end
    local head = model:FindFirstChild("Head") or model:FindFirstChild("HumanoidRootPart")
    local hum = model:FindFirstChildOfClass("Humanoid")
    if not (head and hum) then return end

    local billboard = head:FindFirstChild("BrutalESPHealth")
    if not billboard then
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
    end
    local bg = billboard:FindFirstChild("Bg")
    local fill = bg and bg:FindFirstChild("Fill")
    local text = billboard:FindFirstChild("HPText")
    if not (bg and fill and text) then return end
    local maxHP = math.max(hum.MaxHealth, 1)
    local hp = math.clamp(hum.Health, 0, maxHP)
    fill.Size = UDim2.new(hp / maxHP, 0, 1, 0)
    if isWhite or (Config.TeamCheck and isTeammate(model)) then
        fill.BackgroundColor3 = Color3.fromRGB(0, 255, 0)
    else
        local p = Players:GetPlayerFromCharacter(model)
        if p then fill.BackgroundColor3 = Color3.fromRGB(255, 50, 50)
        else fill.BackgroundColor3 = Color3.fromRGB(255, 165, 0) end
    end
    text.Text = string.format("%d/%d", math.floor(hp), math.floor(maxHP))
end

local function applyESP(model, isWhite)
    if not model or not model.Parent then removeESP(model); return end
    if not isEntityAlive(model) then removeESP(model); return end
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
    hl.FillTransparency = 0.72
    hl.OutlineTransparency = 0.1
    applyESPHealth(model, isWhite)
end

task.spawn(function()
    while not isUnloaded do
        task.wait(0.2)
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
                if not seen[model] or not isEntityAlive(model) then removeESP(model) end
            end
        else
            for model in pairs(activeHighlights) do removeESP(model) end
        end
    end
end)

-- ================= 预判计算 =================
local function computePrediction(part, hrp)
    local src = Camera.CFrame.Position
    local tgt = part.Position
    if not src or not tgt then return tgt end
    local vel = Vector3.zero
    if hrp then vel = hrp.AssemblyLinearVelocity
    elseif part:IsA("BasePart") then vel = part.AssemblyLinearVelocity end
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
        if not g or g == 0 then g = Workspace.Gravity end
        predicted = predicted + Vector3.new(0, 0.5 * g * travelTime * travelTime, 0)
    end
    return predicted
end

-- ================= 自瞄 =================
local aimRayParams = RaycastParams.new()
aimRayParams.FilterType = Enum.RaycastFilterType.Exclude
aimRayParams.IgnoreWater = true

local function getClosestToCrosshair()
    local center = Camera.ViewportSize / 2
    local closestPart, predictedPos = nil, nil
    local shortestDist = Config.FOV
    local camPos = Camera.CFrame.Position

    local function checkTarget(model, isWhite)
        if isWhite or not model then return end
        if not isEntityAlive(model) then return end
        if Config.TeamCheck and isTeammate(model) then return end
        local hum = model:FindFirstChildOfClass("Humanoid")
        local part = resolveAimPart(model)
        local hrp = model:FindFirstChild("HumanoidRootPart")
        if not (hum and hum.Health > 0 and part) then return end
        if (camPos - part.Position).Magnitude > Config.AimDistance then return end
        local screenPos, onScreen = Camera:WorldToViewportPoint(part.Position)
        if not onScreen then return end
        local dist = (Vector2.new(screenPos.X, screenPos.Y) - center).Magnitude
        if dist >= shortestDist then return end
        if Config.WallCheck then
            aimRayParams.FilterDescendantsInstances = {LP.Character, model}
            if Workspace:Raycast(camPos, part.Position - camPos, aimRayParams) then return end
        end
        shortestDist = dist
        closestPart = part
        if Config.Prediction then
            predictedPos = computePrediction(part, hrp)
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

-- ================= 优化器初始化 + 扫描（后台跑，不阻塞 UI） =================
task.spawn(function()
    -- 后台 chunkedScan
    chunkedScan(Workspace)
    chunkedScan(Lighting)

    -- DescendantAdded 监听
    addConnection(Workspace.DescendantAdded:Connect(function(inst)
        if #pendingQueue < 4000 then table.insert(pendingQueue, inst) end
    end))

    -- 初始状态应用
    snapshotLighting()
    refreshGlobalLighting()
    applyPostFx(PerfState.MASTER and PerfState.POST_FX)
    applyTerrain(PerfState.MASTER and PerfState.TERRAIN)

    -- 初始剔除
    task.defer(updateCulling)

    -- Heartbeat：队列处理 + 定时剔除
    local acc = 0
    addConnection(RunService.Heartbeat:Connect(function(dt)
        if isUnloaded then return end
        acc += dt
        processQueue()
        if acc >= PERF.UPDATE_INTERVAL then
            acc = 0
            task.spawn(updateCulling)
        end
    end))
end)

-- ================= 队伍状态检测 =================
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
print("[合并版] 已注入。")
