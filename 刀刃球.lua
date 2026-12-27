-- Blackout District / 停电：重生 Mobile FPS Optimizer v4 (Game-Specific)
-- 针对浓雾/后处理/PBR/局部光/瞬态VFX/第一人称视角模型优化

local CONFIG = {
    SCAN_CHUNK = 180,
    QUEUE_BATCH = 120,
    CULL_BUDGET_SEC = 0.0025,

    -- 剔除距离
    CULL_VFX_DIST      = 55,
    CULL_LIGHT_DIST    = 50,
    CULL_SHADOW_DIST   = 80,
    CULL_BILLBOARD_DIST= 75,
    CULL_TEX_DIST      = 110,
    CULL_ANIM_DIST     = 100,
    CULL_CHAR_DETAIL   = 70,
    CULL_MATERIAL_DIST = 85,
    CULL_GEO_DIST      = 155,

    FOG_DIST           = 140,
    TARGET_FPS         = 60,
    COMPACT_INTERVAL   = 2.0,
    CAM_MOVE_EPS2      = 4.0, -- 2 studs^2

    -- 远景几何过滤：只处理中大型部件，避免子弹/碎屑入表
    GEO_MIN_SIZE       = 4.0,
}

-- ============ 开关状态 ============
local STATE = {
    MASTER        = true,
    ENGINE_LOW    = true,  -- 移动端引擎画质/分辨率/FFlag 降载
    GLOBAL_SHADOW = true,
    POST_FX       = true,  -- 后处理 + 大气雾 + 环境反射
    TERRAIN       = true,
    VFX           = true,
    LIGHT         = true,
    SHADOW        = true,
    BILLBOARD     = true,
    DECAL         = true,
    SURFACE       = true,  -- PBR 材质 + SurfaceAppearance
    CHAR_DETAIL   = true,
    FAR_HIDE      = true,  -- 远景几何 LocalTransparencyModifier 隐身
}

local TOGGLE_LABELS = {
    { key = "ENGINE_LOW",    label = "引擎低画质" },
    { key = "GLOBAL_SHADOW", label = "全局阴影" },
    { key = "POST_FX",       label = "后处理/雾" },
    { key = "TERRAIN",       label = "地形水面" },
    { key = "VFX",           label = "粒子/特效" },
    { key = "LIGHT",         label = "局部光源" },
    { key = "SHADOW",        label = "远处阴影" },
    { key = "BILLBOARD",     label = "名称/血条" },
    { key = "DECAL",         label = "贴花纹理" },
    { key = "SURFACE",       label = "PBR/材质" },
    { key = "CHAR_DETAIL",   label = "角色细节" },
    { key = "FAR_HIDE",      label = "远景隐身" },
}

-- ============ 服务 ============
local Lighting   = game:GetService("Lighting")
local RunService = game:GetService("RunService")
local Workspace  = game:GetService("Workspace")
local Players    = game:GetService("Players")
local UIS        = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer
local Camera = Workspace.CurrentCamera

-- ============ 类型表 ============
local VFX_TYPES = {
    ParticleEmitter = true, Smoke = true, Fire = true,
    Sparkles = true, Trail = true, Beam = true,
}
local LIGHT_TYPES = {
    PointLight = true, SpotLight = true, SurfaceLight = true,
}
local CHAR_DETAIL_TYPES = {
    Accessory = true, Shirt = true, Pants = true,
}
-- 移动端高开销材质（PBR/透明着色器），远处降级
local EXPENSIVE_MATERIALS = {
    [Enum.Material.Glass] = true,
    [Enum.Material.ForceField] = true,
    [Enum.Material.Metal] = true,
    [Enum.Material.CorrodedMetal] = true,
    [Enum.Material.DiamondPlate] = true,
    [Enum.Material.Foil] = true,
    [Enum.Material.Wood] = true,
    [Enum.Material.WoodPlanks] = true,
    [Enum.Material.Marble] = true,
    [Enum.Material.Granite] = true,
    [Enum.Material.Slate] = true,
    [Enum.Material.Concrete] = true,
    [Enum.Material.Brick] = true,
    [Enum.Material.Cobblestone] = true,
    [Enum.Material.Pebble] = true,
    [Enum.Material.Sandstone] = true,
    [Enum.Material.Basalt] = true,
    [Enum.Material.CrackedLava] = true,
    [Enum.Material.Limestone] = true,
    [Enum.Material.Pavement] = true,
    [Enum.Material.Rock] = true,
    [Enum.Material.Salt] = true,
    [Enum.Material.Glacier] = true,
    [Enum.Material.Ground] = true,
    [Enum.Material.Mud] = true,
    [Enum.Material.Snow] = true,
    [Enum.Material.Asphalt] = true,
    [Enum.Material.LeafyGrass] = true,
    [Enum.Material.Grass] = true,
}

-- ============ 原始状态缓存 ============
local origVFX        = {}
local origLight      = {}
local origLightShadow= {}
local origShadow     = {}
local origBillboard  = {}
local origAnimate    = {}
local origDisplayDist= {}
local origDecalTex   = {}
local origDecalT     = {}
local origSurfaceParent = {}
local origAccLTM     = {}
local origAccShadow  = {}
local origShirtTex   = {}
local origPantsTex   = {}
local origMaterial   = {}
local origLTM        = {}
local origLighting   = {
    GlobalShadows = nil,
    ShadowSoftness = nil,
    EnvironmentDiffuseScale = nil,
    EnvironmentSpecularScale = nil,
    FogStart = nil,
    FogEnd = nil,
    PostFx = {},
    Atmo = nil,
    AtmoProps = {},
    Terrain = nil,
    TerrainWater = {},
}
local origEngine = {
    qualitySaved = nil,
    qualityFRM = nil,
    targetFps = nil,
    postFxFlag = nil,
}

-- ============ 分类列表 ============
local vfxList       = {}
local lightList     = {}
local shadowList    = {}
local billboardList = {}
local charList      = {}
local decalList     = {}
local surfaceList   = {}
local materialList  = {}
local geoList       = {}
local accList       = {}
local shirtList     = {}
local pantsList     = {}

-- 防止重复注册（弱键，实例销毁自动释放）
local registered = setmetatable({}, {__mode = "k"})

local pendingQueue = {}
local queueHead    = 1
local connections  = {}
local running      = true
local lastCompact  = os.clock()

-- ============ 差异属性写入 ============
local propCache    = setmetatable({}, {__mode = "k"})
local propVerified = setmetatable({}, {__mode = "k"})

local function safeSet(inst, prop, value)
    local c = propCache[inst]
    if not c then c = {}; propCache[inst] = c end
    if c[prop] == value then return end
    c[prop] = value

    local v = propVerified[inst]
    if not v then v = {}; propVerified[inst] = v end
    if v[prop] then
        inst[prop] = value
    else
        local ok = pcall(function() inst[prop] = value end)
        if ok then v[prop] = true end
    end
end

local function primeCache(inst, prop, value)
    local c = propCache[inst]
    if not c then c = {}; propCache[inst] = c end
    c[prop] = value
end

local function clearPropCache()
    for inst in pairs(propCache) do propCache[inst] = nil end
end

local function clearCategoryCache(list)
    for i = 1, #list do
        local inst = list[i]
        if inst then propCache[inst] = nil end
    end
end

-- ============ 保护第一人称视角模型 / 本地角色 / 相机 ============
local function isProtected(inst)
    if not inst then return true end
    local char = LocalPlayer.Character
    if inst == Camera then return true end
    if char and (inst == char or inst:IsDescendantOf(char)) then return true end

    local node = inst
    for _ = 1, 5 do
        if not node then break end
        if node == Camera then return true end
        local n = node.Name:lower()
        if n:find("viewmodel", 1, true) or n:find("view_model", 1, true)
           or n == "viewmodel" or n == "fpsarms" or n == "arms" then
            return true
        end
        node = node.Parent
    end
    return false
end

-- ============ 瞬态对象过滤（子弹/弹壳/碎片等） ============
local function isTransientPart(part)
    local ok, size = pcall(function() return part.Size end)
    if ok and size then
        local mx = math.max(size.X, size.Y, size.Z)
        if mx < 1.2 then return true end
    end
    local n = part.Name:lower()
    if n:find("bullet", 1, true) or n:find("tracer", 1, true)
       or n:find("shell", 1, true) or n:find("casing", 1, true)
       or n:find("impact", 1, true) or n:find("debris", 1, true)
       or n:find("muzzle", 1, true) or n:find("flash", 1, true) then
        return true
    end
    return false
end

-- ============ 引擎级降载 ============
local function setFFlag(name, val)
    pcall(function()
        local s = settings()
        if s and s.Rendering then
            s.Rendering[name] = val
        end
    end)
    pcall(function()
        if setfflag then setfflag(name, tostring(val)) end
    end)
end

local function snapshotEngine()
    pcall(function()
        local us = UserSettings and UserSettings()
        local gs = us and us:GetService("UserGameSettings")
        if gs and origEngine.qualitySaved == nil then
            origEngine.qualitySaved = gs.SavedQualityLevel
        end
    end)
    pcall(function()
        local s = settings()
        if s and s.Rendering then
            if origEngine.qualityFRM == nil then
                origEngine.qualityFRM = s.Rendering.DFIntDebugFRMQualityLevelOverride
            end
            if origEngine.targetFps == nil then
                origEngine.targetFps = s.Rendering.DFIntTaskSchedulerTargetFps
            end
            if origEngine.postFxFlag == nil then
                origEngine.postFxFlag = s.Rendering.FFlagDisablePostFx
            end
        end
    end)
end

local function applyEngineLow(enabled)
    snapshotEngine()
    if enabled then
        pcall(function()
            local us = UserSettings and UserSettings()
            local gs = us and us:GetService("UserGameSettings")
            if gs then gs.SavedQualityLevel = Enum.SavedQualitySetting.QualityLevel1 end
        end)
        setFFlag("DFIntDebugFRMQualityLevelOverride", 1)
        setFFlag("FFlagDisablePostFx", true)
        setFFlag("DFIntTaskSchedulerTargetFps", CONFIG.TARGET_FPS)
        setFFlag("FIntRenderShadowIntensity", 0)
        setFFlag("FIntRenderLocalLightUpdatesMax", 1)
        setFFlag("FFlagRenderGuiAlwaysUseLOD", true)
    else
        pcall(function()
            local us = UserSettings and UserSettings()
            local gs = us and us:GetService("UserGameSettings")
            if gs and origEngine.qualitySaved ~= nil then
                gs.SavedQualityLevel = origEngine.qualitySaved
            end
        end)
        if origEngine.qualityFRM ~= nil then
            setFFlag("DFIntDebugFRMQualityLevelOverride", origEngine.qualityFRM)
        end
        if origEngine.targetFps ~= nil then
            setFFlag("DFIntTaskSchedulerTargetFps", origEngine.targetFps)
        end
        if origEngine.postFxFlag ~= nil then
            setFFlag("FFlagDisablePostFx", origEngine.postFxFlag)
        end
        setFFlag("FIntRenderShadowIntensity", 1)
        setFFlag("FIntRenderLocalLightUpdatesMax", 4)
    end
end

-- ============ Lighting / Atmosphere / PostFx / Terrain ============
local function snapshotLighting()
    if origLighting.GlobalShadows == nil then
        origLighting.GlobalShadows            = Lighting.GlobalShadows
        origLighting.ShadowSoftness           = Lighting.ShadowSoftness
        origLighting.EnvironmentDiffuseScale  = Lighting.EnvironmentDiffuseScale
        origLighting.EnvironmentSpecularScale = Lighting.EnvironmentSpecularScale
        origLighting.FogStart                 = Lighting.FogStart
        origLighting.FogEnd                   = Lighting.FogEnd
    end
    for _, inst in ipairs(Lighting:GetChildren()) do
        if inst:IsA("PostEffect") and origLighting.PostFx[inst] == nil then
            origLighting.PostFx[inst] = inst.Enabled
        end
    end
    if origLighting.Atmo == nil then
        local atmo = Lighting:FindFirstChildOfClass("Atmosphere")
        if atmo then
            origLighting.Atmo = atmo
            origLighting.AtmoProps = {
                Density = atmo.Density,
                Offset  = atmo.Offset,
                Glare   = atmo.Glare,
                Haze    = atmo.Haze,
            }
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

local function applyGlobalShadow(enabled)
    snapshotLighting()
    if enabled then
        safeSet(Lighting, "GlobalShadows", false)
        safeSet(Lighting, "ShadowSoftness", 0)
        safeSet(Lighting, "EnvironmentDiffuseScale", 0)
        safeSet(Lighting, "EnvironmentSpecularScale", 0)
    else
        safeSet(Lighting, "GlobalShadows", origLighting.GlobalShadows)
        safeSet(Lighting, "ShadowSoftness", origLighting.ShadowSoftness)
        safeSet(Lighting, "EnvironmentDiffuseScale", origLighting.EnvironmentDiffuseScale)
        safeSet(Lighting, "EnvironmentSpecularScale", origLighting.EnvironmentSpecularScale)
    end
end

local function applyPostFx(enabled)
    snapshotLighting()
    -- PostEffect
    for fx, orig in pairs(origLighting.PostFx) do
        if fx.Parent then
            safeSet(fx, "Enabled", enabled and false or orig)
        end
    end
    if enabled then
        for _, inst in ipairs(Lighting:GetChildren()) do
            if inst:IsA("PostEffect") then
                origLighting.PostFx[inst] = origLighting.PostFx[inst] or inst.Enabled
                safeSet(inst, "Enabled", false)
            end
        end
    end
    -- 雾 + 大气
    if enabled then
        local fs = math.min(origLighting.FogStart or 0, 30)
        local fe = math.min(origLighting.FogEnd or 1000, CONFIG.FOG_DIST)
        if fe <= fs then fe = fs + 60 end
        safeSet(Lighting, "FogStart", fs)
        safeSet(Lighting, "FogEnd", fe)
        local atmo = origLighting.Atmo
        if atmo and atmo.Parent then
            safeSet(atmo, "Density", math.min(origLighting.AtmoProps.Density or 0.3, 0.12))
            safeSet(atmo, "Haze", 0)
            safeSet(atmo, "Glare", 0)
        end
    else
        safeSet(Lighting, "FogStart", origLighting.FogStart)
        safeSet(Lighting, "FogEnd", origLighting.FogEnd)
        local atmo = origLighting.Atmo
        if atmo and atmo.Parent then
            for k, v in pairs(origLighting.AtmoProps) do
                safeSet(atmo, k, v)
            end
        end
    end
end

local function applyTerrain(enabled)
    snapshotLighting()
    local terrain = origLighting.Terrain or Workspace:FindFirstChildOfClass("Terrain")
    if not terrain then return end
    if enabled then
        safeSet(terrain, "Decoration", false)
        safeSet(terrain, "WaterWaveSize", 0)
        safeSet(terrain, "WaterWaveSpeed", 0)
        safeSet(terrain, "WaterReflectance", 0)
    else
        for k, v in pairs(origLighting.TerrainWater) do
            safeSet(terrain, k, v)
        end
    end
end

-- ============ 分类 ============
local function addUnique(list, inst)
    table.insert(list, inst)
end

local function classify(inst)
    if not inst or registered[inst] then return end
    if not inst.Parent then return end
    if isProtected(inst) then return end

    registered[inst] = true
    local c = inst.ClassName

    if VFX_TYPES[c] then
        if origVFX[inst] == nil then
            origVFX[inst] = inst.Enabled
            primeCache(inst, "Enabled", inst.Enabled)
            addUnique(vfxList, inst)
        end
    elseif LIGHT_TYPES[c] then
        if origLight[inst] == nil then
            origLight[inst] = inst.Enabled
            origLightShadow[inst] = inst.Shadows
            primeCache(inst, "Enabled", inst.Enabled)
            primeCache(inst, "Shadows", inst.Shadows)
            addUnique(lightList, inst)
        end
    elseif c == "BillboardGui" then
        if origBillboard[inst] == nil then
            origBillboard[inst] = inst.Enabled
            primeCache(inst, "Enabled", inst.Enabled)
            addUnique(billboardList, inst)
        end
    elseif c == "Decal" or c == "Texture" then
        if origDecalTex[inst] == nil then
            origDecalTex[inst] = inst.Texture
            origDecalT[inst]   = inst.Transparency
            primeCache(inst, "Texture", inst.Texture)
            primeCache(inst, "Transparency", inst.Transparency)
            addUnique(decalList, inst)
        end
    elseif c == "SurfaceAppearance" then
        if origSurfaceParent[inst] == nil and inst.Parent ~= nil then
            origSurfaceParent[inst] = inst.Parent
            addUnique(surfaceList, inst)
        end
    elseif c == "BasePart" then
        if isTransientPart(inst) then return end
        if inst.CastShadow and origShadow[inst] == nil then
            origShadow[inst] = true
            primeCache(inst, "CastShadow", true)
            addUnique(shadowList, inst)
        end
        -- PBR/高开销材质注册
        if EXPENSIVE_MATERIALS[inst.Material] and origMaterial[inst] == nil then
            origMaterial[inst] = inst.Material
            primeCache(inst, "Material", inst.Material)
            addUnique(materialList, inst)
        end
        -- 远景几何注册（只收中大型，避免子弹/碎屑膨胀）
        if origLTM[inst] == nil then
            local ok, size = pcall(function() return inst.Size end)
            if ok and size then
                local mx = math.max(size.X, size.Y, size.Z)
                if mx >= CONFIG.GEO_MIN_SIZE or inst:IsA("MeshPart") or inst:IsA("UnionOperation") then
                    origLTM[inst] = inst.LocalTransparencyModifier
                    primeCache(inst, "LocalTransparencyModifier", inst.LocalTransparencyModifier)
                    addUnique(geoList, inst)
                end
            end
        end
    elseif c == "LocalScript" and inst.Name == "Animate" then
        local hum = inst.Parent
        if hum and hum:IsA("Humanoid") then
            local model = hum.Parent
            if model and model:IsA("Model") and model ~= LocalPlayer.Character then
                if origAnimate[inst] == nil then
                    origAnimate[inst] = inst.Disabled
                    origDisplayDist[hum] = hum.DisplayDistanceType
                    primeCache(inst, "Disabled", inst.Disabled)
                    addUnique(charList, model)
                end
            end
        end
    elseif c == "Accessory" then
        if origAccParent[inst] == nil and inst.Parent ~= nil then
            origAccParent[inst] = inst.Parent
            local handle = inst:FindFirstChildWhichIsA("BasePart", true)
            if handle then
                origAccLTM[inst] = handle.LocalTransparencyModifier
                origAccShadow[inst] = handle.CastShadow
            end
            addUnique(accList, inst)
        end
    elseif c == "Shirt" then
        if origShirtTex[inst] == nil then
            origShirtTex[inst] = inst.ShirtTemplate
            primeCache(inst, "ShirtTemplate", inst.ShirtTemplate)
            addUnique(shirtList, inst)
        end
    elseif c == "Pants" then
        if origPantsTex[inst] == nil then
            origPantsTex[inst] = inst.PantsTemplate
            primeCache(inst, "PantsTemplate", inst.PantsTemplate)
            addUnique(pantsList, inst)
        end
    end
end

-- ============ 分片扫描 ============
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
                if count >= CONFIG.SCAN_CHUNK then
                    count = 0
                    task.wait()
                end
            end
        end
    end
end

-- ============ 剔除处理 ============
local function cullVFX(inst, cx, cy, cz)
    local parent = inst.Parent
    if not parent then return end
    local p
    if inst:IsA("Beam") or inst:IsA("Trail") then
        local a0 = inst.Attachment0
        if a0 then p = a0.WorldPosition
        elseif parent:IsA("BasePart") then p = parent.Position end
    elseif parent:IsA("BasePart") then
        p = parent.Position
    end
    if not p then return end
    local dx, dy, dz = p.X - cx, p.Y - cy, p.Z - cz
    local lim = CONFIG.CULL_VFX_DIST
    safeSet(inst, "Enabled", (dx*dx + dy*dy + dz*dz) <= lim*lim and (origVFX[inst] ~= false))
end

local function cullLight(inst, cx, cy, cz)
    local parent = inst.Parent
    if not parent or not parent:IsA("BasePart") then return end
    local p = parent.Position
    local dx, dy, dz = p.X - cx, p.Y - cy, p.Z - cz
    local lim = CONFIG.CULL_LIGHT_DIST
    local near = (dx*dx + dy*dy + dz*dz) <= lim*lim
    safeSet(inst, "Enabled", near and (origLight[inst] ~= false))
    -- 局部光阴影在移动端很贵，附近也强制关
    if STATE.LIGHT and inst.Shadows then
        safeSet(inst, "Shadows", false)
    elseif not STATE.LIGHT then
        safeSet(inst, "Shadows", origLightShadow[inst])
    end
end

local function cullShadow(part, cx, cy, cz)
    if not part.Parent then return end
    local p = part.Position
    local dx, dy, dz = p.X - cx, p.Y - cy, p.Z - cz
    local lim = CONFIG.CULL_SHADOW_DIST
    safeSet(part, "CastShadow", (dx*dx + dy*dy + dz*dz) <= lim*lim and (origShadow[part] ~= false))
end

local function cullBillboard(gui, cx, cy, cz)
    if not gui.Parent then return end
    local adorn = gui.Adornee or gui.Parent
    if not adorn or not adorn:IsA("BasePart") then return end
    local p = adorn.Position
    local dx, dy, dz = p.X - cx, p.Y - cy, p.Z - cz
    local lim = CONFIG.CULL_BILLBOARD_DIST
    safeSet(gui, "Enabled", (dx*dx + dy*dy + dz*dz) <= lim*lim and (origBillboard[gui] ~= false))
end

local function cullDecal(decal, cx, cy, cz)
    local parent = decal.Parent
    if not parent or not parent:IsA("BasePart") then return end
    local p = parent.Position
    local dx, dy, dz = p.X - cx, p.Y - cy, p.Z - cz
    local lim = CONFIG.CULL_TEX_DIST
    if (dx*dx + dy*dy + dz*dz) > lim*lim then
        if decal.Texture ~= "" then
            safeSet(decal, "Texture", "")
            safeSet(decal, "Transparency", 1)
        end
    else
        if decal.Texture == "" and origDecalTex[decal] then
            safeSet(decal, "Texture", origDecalTex[decal])
        end
        safeSet(decal, "Transparency", origDecalT[decal] or 0)
    end
end

local function cullSurface(sa, cx, cy, cz)
    local parent = sa.Parent
    local anchor = parent
    if not anchor then
        -- 恢复
        local orig = origSurfaceParent[sa]
        if orig and sa.Parent == nil then
            pcall(function() sa.Parent = orig end)
        end
        return
    end
    local pos
    if anchor:IsA("BasePart") then
        pos = anchor.Position
    elseif anchor:IsA("Model") and anchor.PrimaryPart then
        pos = anchor.PrimaryPart.Position
    end
    if not pos then return end
    local dx, dy, dz = pos.X - cx, pos.Y - cy, pos.Z - cz
    local lim = CONFIG.CULL_TEX_DIST
    if (dx*dx + dy*dy + dz*dz) > lim*lim then
        if sa.Parent ~= nil then
            origSurfaceParent[sa] = anchor
            pcall(function() sa.Parent = nil end)
        end
    else
        local orig = origSurfaceParent[sa]
        if orig and sa.Parent == nil then
            pcall(function() sa.Parent = orig end)
        end
    end
end

local function cullMaterial(part, cx, cy, cz)
    if not part.Parent then return end
    local p = part.Position
    local dx, dy, dz = p.X - cx, p.Y - cy, p.Z - cz
    local lim = CONFIG.CULL_MATERIAL_DIST
    if (dx*dx + dy*dy + dz*dz) > lim*lim then
        safeSet(part, "Material", Enum.Material.SmoothPlastic)
    else
        safeSet(part, "Material", origMaterial[part] or Enum.Material.SmoothPlastic)
    end
end

local function cullGeo(part, cx, cy, cz)
    if not part.Parent then return end
    local p = part.Position
    local dx, dy, dz = p.X - cx, p.Y - cy, p.Z - cz
    local lim = CONFIG.CULL_GEO_DIST
    local orig = origLTM[part] or 0
    if (dx*dx + dy*dy + dz*dz) > lim*lim then
        if orig == 0 then
            safeSet(part, "LocalTransparencyModifier", 1)
            safeSet(part, "CastShadow", false)
        end
    else
        safeSet(part, "LocalTransparencyModifier", orig)
        if origShadow[part] == false then
            -- 保持原阴影由 cullShadow 管，不冲突
        end
    end
end

local charCache = setmetatable({}, {__mode = "k"})
local function cullChar(model, cx, cy, cz)
    local c = charCache[model]
    if not c or not c.root or not c.root.Parent or not c.anim or not c.anim.Parent then
        local root = model:FindFirstChild("HumanoidRootPart") or model:FindFirstChild("Head")
        local hum  = model:FindFirstChildOfClass("Humanoid")
        local anim = hum and hum:FindFirstChild("Animate")
        c = { root = root, anim = anim, hum = hum }
        charCache[model] = c
    end
    if not c.root or not c.root:IsA("BasePart") then return end
    local p = c.root.Position
    local dx, dy, dz = p.X - cx, p.Y - cy, p.Z - cz
    local d2 = dx*dx + dy*dy + dz*dz
    local lim = CONFIG.CULL_ANIM_DIST
    local far = d2 > lim*lim
    if c.anim and c.anim:IsA("LocalScript") then
        safeSet(c.anim, "Disabled", far)
    end
    if c.hum and c.hum.Parent then
        local bLim = CONFIG.CULL_BILLBOARD_DIST
        local bFar = d2 > bLim*bLim
        if bFar then
            safeSet(c.hum, "DisplayDistanceType", Enum.HumanoidDisplayDistanceType.None)
        else
            safeSet(c.hum, "DisplayDistanceType", origDisplayDist[c.hum] or Enum.HumanoidDisplayDistanceType.Viewer)
        end
    end
end

local function cullAccessory(acc, cx, cy, cz)
    local parent = acc.Parent
    if not parent then return end
    local anchor = parent:IsA("Model") and (parent:FindFirstChild("HumanoidRootPart") or parent:FindFirstChild("Head")) or parent
    if not anchor or not anchor:IsA("BasePart") then return end
    local p = anchor.Position
    local dx, dy, dz = p.X - cx, p.Y - cy, p.Z - cz
    local lim = CONFIG.CULL_CHAR_DETAIL
    local far = (dx*dx + dy*dy + dz*dz) > lim*lim
    local handle = acc:FindFirstChildWhichIsA("BasePart", true)
    if handle then
        local orig = origAccLTM[acc] or 0
        if far then
            safeSet(handle, "LocalTransparencyModifier", 1)
            safeSet(handle, "CastShadow", false)
        else
            safeSet(handle, "LocalTransparencyModifier", orig)
            safeSet(handle, "CastShadow", origAccShadow[acc] ~= false)
        end
    end
end

local function cullShirt(shirt, cx, cy, cz)
    local parent = shirt.Parent
    if not parent or not parent:IsA("Humanoid") then return end
    local model = parent.Parent
    local root = model and (model:FindFirstChild("HumanoidRootPart") or model:FindFirstChild("Head"))
    if not root or not root:IsA("BasePart") then return end
    local p = root.Position
    local dx, dy, dz = p.X - cx, p.Y - cy, p.Z - cz
    local lim = CONFIG.CULL_CHAR_DETAIL
    if (dx*dx + dy*dy + dz*dz) > lim*lim then
        safeSet(shirt, "ShirtTemplate", "")
    else
        safeSet(shirt, "ShirtTemplate", origShirtTex[shirt] or "")
    end
end

local function cullPants(pants, cx, cy, cz)
    local parent = pants.Parent
    if not parent or not parent:IsA("Humanoid") then return end
    local model = parent.Parent
    local root = model and (model:FindFirstChild("HumanoidRootPart") or model:FindFirstChild("Head"))
    if not root or not root:IsA("BasePart") then return end
    local p = root.Position
    local dx, dy, dz = p.X - cx, p.Y - cy, p.Z - cz
    local lim = CONFIG.CULL_CHAR_DETAIL
    if (dx*dx + dy*dy + dz*dz) > lim*lim then
        safeSet(pants, "PantsTemplate", "")
    else
        safeSet(pants, "PantsTemplate", origPantsTex[pants] or "")
    end
end

local cullTasks = {
    { vfxList,       "vfx",       cullVFX,       "VFX" },
    { lightList,     "light",     cullLight,     "LIGHT" },
    { shadowList,    "shadow",    cullShadow,    "SHADOW" },
    { billboardList, "billboard", cullBillboard, "BILLBOARD" },
    { decalList,     "decal",     cullDecal,     "DECAL" },
    { surfaceList,   "surface",   cullSurface,   "SURFACE" },
    { materialList,  "material",  cullMaterial,  "SURFACE" },
    { geoList,       "geo",       cullGeo,       "FAR_HIDE" },
    { charList,      "char",      cullChar,      "CHAR_DETAIL" },
    { accList,       "acc",       cullAccessory, "CHAR_DETAIL" },
    { shirtList,     "shirt",     cullShirt,     "CHAR_DETAIL" },
    { pantsList,     "pants",     cullPants,     "CHAR_DETAIL" },
}

local cullCursors = {}
for _, t in ipairs(cullTasks) do cullCursors[t[2]] = 1 end

local lastCamPos = nil
local lastCullCheck = 0

-- 列表压缩：删除已销毁实例，防止 FPS 瞬态对象越积越大
local function compactList(list)
    local n = #list
    if n == 0 then return end
    local w = 0
    for i = 1, n do
        local inst = list[i]
        if inst and inst.Parent ~= nil then
            w += 1
            list[w] = inst
        end
    end
    for i = w + 1, n do list[i] = nil end
end

local function compactAll()
    compactList(vfxList)
    compactList(lightList)
    compactList(shadowList)
    compactList(billboardList)
    compactList(decalList)
    compactList(surfaceList)
    compactList(materialList)
    compactList(geoList)
    compactList(charList)
    compactList(accList)
    compactList(shirtList)
    compactList(pantsList)
end

local function stepCull()
    if not running or not STATE.MASTER then return end
    if not Camera or not Camera.Parent then
        Camera = Workspace.CurrentCamera
        if not Camera then return end
    end
    local camPos = Camera.CFrame.Position
    local now = os.clock()

    -- 相机静止检测：省掉无意义遍历
    if lastCamPos then
        local dx, dy, dz = camPos.X - lastCamPos.X, camPos.Y - lastCamPos.Y, camPos.Z - lastCamPos.Z
        if (dx*dx + dy*dy + dz*dz) < CONFIG.CAM_MOVE_EPS2 and (now - lastCullCheck) < 0.25 then
            return
        end
    end
    lastCamPos = camPos
    lastCullCheck = now

    local cx, cy, cz = camPos.X, camPos.Y, camPos.Z
    local t0 = now
    local checks = 0

    for _, t in ipairs(cullTasks) do
        local list, key, handler, stateKey = t[1], t[2], t[3], t[4]
        if STATE[stateKey] then
            local n = #list
            if n > 0 then
                local i = cullCursors[key]
                while i <= n do
                    local inst = list[i]
                    if inst and inst.Parent then
                        handler(inst, cx, cy, cz)
                    end
                    i += 1
                    checks += 1
                    if checks >= 32 then
                        checks = 0
                        if os.clock() - t0 >= CONFIG.CULL_BUDGET_SEC then
                            cullCursors[key] = i
                            return
                        end
                    end
                end
                cullCursors[key] = 1
            end
        end
    end

    if now - lastCompact >= CONFIG.COMPACT_INTERVAL then
        lastCompact = now
        compactAll()
    end
end

-- ============ 队列处理 ============
local function processQueue()
    local tail = #pendingQueue
    if queueHead > tail then
        if tail > 0 then table.clear(pendingQueue) end
        queueHead = 1
        return
    end
    local n = math.min(tail - queueHead + 1, CONFIG.QUEUE_BATCH)
    for _ = 1, n do
        local inst = pendingQueue[queueHead]
        queueHead += 1
        if inst and inst.Parent then
            pcall(classify, inst)
        end
    end
    if queueHead > 1024 then
        local newLen = tail - queueHead + 1
        local nq = table.create(newLen)
        for i = queueHead, tail do
            nq[i - queueHead + 1] = pendingQueue[i]
        end
        pendingQueue = nq
        queueHead = 1
    end
end

-- ============ 恢复 / 重应用 ============
local function restoreCategory(key)
    if key == "VFX" then
        for inst, en in pairs(origVFX) do
            if inst.Parent then safeSet(inst, "Enabled", en) end
        end
        clearCategoryCache(vfxList)
    elseif key == "LIGHT" then
        for inst, en in pairs(origLight) do
            if inst.Parent then
                safeSet(inst, "Enabled", en)
                safeSet(inst, "Shadows", origLightShadow[inst])
            end
        end
        clearCategoryCache(lightList)
    elseif key == "SHADOW" then
        for part, cs in pairs(origShadow) do
            if part.Parent then safeSet(part, "CastShadow", cs) end
        end
        clearCategoryCache(shadowList)
    elseif key == "BILLBOARD" then
        for gui, en in pairs(origBillboard) do
            if gui.Parent then safeSet(gui, "Enabled", en) end
        end
        clearCategoryCache(billboardList)
    elseif key == "DECAL" then
        for decal, tex in pairs(origDecalTex) do
            if decal.Parent then
                if decal.Texture == "" and tex ~= "" then
                    safeSet(decal, "Texture", tex)
                end
                safeSet(decal, "Transparency", origDecalT[decal] or 0)
            end
        end
        clearCategoryCache(decalList)
    elseif key == "SURFACE" then
        for sa, parent in pairs(origSurfaceParent) do
            if sa and sa.Parent == nil then
                pcall(function() sa.Parent = parent end)
            end
        end
        for part, mat in pairs(origMaterial) do
            if part.Parent then safeSet(part, "Material", mat) end
        end
        clearCategoryCache(surfaceList)
        clearCategoryCache(materialList)
    elseif key == "CHAR_DETAIL" then
        for anim, disabled in pairs(origAnimate) do
            if anim.Parent then safeSet(anim, "Disabled", disabled) end
        end
        for hum, d in pairs(origDisplayDist) do
            if hum.Parent then safeSet(hum, "DisplayDistanceType", d) end
        end
        for acc in pairs(origAccParent) do
            local handle = acc and acc:FindFirstChildWhichIsA("BasePart", true)
            if handle then
                safeSet(handle, "LocalTransparencyModifier", origAccLTM[acc] or 0)
                safeSet(handle, "CastShadow", origAccShadow[acc] ~= false)
            end
        end
        for shirt, tex in pairs(origShirtTex) do
            if shirt.Parent then safeSet(shirt, "ShirtTemplate", tex) end
        end
        for pants, tex in pairs(origPantsTex) do
            if pants.Parent then safeSet(pants, "PantsTemplate", tex) end
        end
        clearCategoryCache(charList)
        clearCategoryCache(accList)
        clearCategoryCache(shirtList)
        clearCategoryCache(pantsList)
    elseif key == "FAR_HIDE" then
        for part, orig in pairs(origLTM) do
            if part.Parent then
                safeSet(part, "LocalTransparencyModifier", orig)
                if origShadow[part] then
                    safeSet(part, "CastShadow", origShadow[part])
                end
            end
        end
        clearCategoryCache(geoList)
    end
end

local function reapplyCategory(key)
    -- 清缓存后由 stepCull 重新写入
    if key == "VFX" then clearCategoryCache(vfxList)
    elseif key == "LIGHT" then clearCategoryCache(lightList)
    elseif key == "SHADOW" then clearCategoryCache(shadowList)
    elseif key == "BILLBOARD" then clearCategoryCache(billboardList)
    elseif key == "DECAL" then clearCategoryCache(decalList)
    elseif key == "SURFACE" then
        clearCategoryCache(surfaceList)
        clearCategoryCache(materialList)
    elseif key == "CHAR_DETAIL" then
        clearCategoryCache(charList)
        clearCategoryCache(accList)
        clearCategoryCache(shirtList)
        clearCategoryCache(pantsList)
    elseif key == "FAR_HIDE" then clearCategoryCache(geoList)
    end
end

local function setToggle(key, value)
    STATE[key] = value

    if key == "MASTER" then
        if value then
            applyEngineLow(STATE.ENGINE_LOW)
            applyGlobalShadow(STATE.GLOBAL_SHADOW)
            applyPostFx(STATE.POST_FX)
            applyTerrain(STATE.TERRAIN)
            for _, k in ipairs({"VFX","LIGHT","SHADOW","BILLBOARD","DECAL","SURFACE","CHAR_DETAIL","FAR_HIDE"}) do
                if STATE[k] then reapplyCategory(k) end
            end
        else
            applyEngineLow(false)
            applyGlobalShadow(false)
            applyPostFx(false)
            applyTerrain(false)
            for _, k in ipairs({"VFX","LIGHT","SHADOW","BILLBOARD","DECAL","SURFACE","CHAR_DETAIL","FAR_HIDE"}) do
                restoreCategory(k)
            end
        end
        return
    end

    if key == "ENGINE_LOW" then
        applyEngineLow(STATE.MASTER and value)
    elseif key == "GLOBAL_SHADOW" then
        applyGlobalShadow(STATE.MASTER and value)
    elseif key == "POST_FX" then
        applyPostFx(STATE.MASTER and value)
    elseif key == "TERRAIN" then
        applyTerrain(STATE.MASTER and value)
    else
        if not STATE.MASTER then return end
        if value then reapplyCategory(key) else restoreCategory(key) end
    end
end

-- ============ 高对比度 2 列 GUI ============
local function buildGui()
    local parentGui
    pcall(function()
        parentGui = (gethui and gethui()) or game:GetService("CoreGui")
    end)
    if not parentGui then
        parentGui = LocalPlayer:WaitForChild("PlayerGui")
    end

    local old = parentGui:FindFirstChild("BlackoutOptGui_v4")
    if old then old:Destroy() end

    local gui = Instance.new("ScreenGui")
    gui.Name = "BlackoutOptGui_v4"
    gui.ResetOnSpawn = false
    gui.IgnoreGuiInset = true
    gui.DisplayOrder = 999999
    gui.Parent = parentGui

    local viewport = Workspace.CurrentCamera and Workspace.CurrentCamera.ViewportSize or Vector2.new(800, 450)

    -- 悬浮球
    local btn = Instance.new("TextButton")
    btn.Name = "FloatBtn"
    btn.Size = UDim2.new(0, 50, 0, 50)
    btn.Position = UDim2.new(1, -68, 0, 90)
    btn.BackgroundColor3 = Color3.fromRGB(38, 42, 58)
    btn.BackgroundTransparency = 0.05
    btn.BorderSizePixel = 0
    btn.Text = "⚡"
    btn.TextColor3 = Color3.fromRGB(255, 220, 80)
    btn.TextSize = 25
    btn.Font = Enum.Font.GothamBold
    btn.AutoButtonColor = true
    btn.ZIndex = 20
    btn.Parent = gui
    Instance.new("UICorner", btn).CornerRadius = UDim.new(1, 0)
    local btnStroke = Instance.new("UIStroke")
    btnStroke.Color = Color3.fromRGB(255, 220, 80)
    btnStroke.Thickness = 2
    btnStroke.Parent = btn

    -- 面板（2 列布局，移动端横屏高度更小）
    local panel = Instance.new("Frame")
    panel.Name = "Panel"
    panel.Size = UDim2.new(0, 228, 0, 0)
    panel.AutomaticSize = Enum.AutomaticSize.Y
    panel.Position = UDim2.new(1, -288, 0, 90)
    panel.BackgroundColor3 = Color3.fromRGB(30, 33, 46)
    panel.BackgroundTransparency = 0.04
    panel.BorderSizePixel = 0
    panel.Visible = false
    panel.ZIndex = 19
    panel.Parent = gui
    Instance.new("UICorner", panel).CornerRadius = UDim.new(0, 10)
    local panelStroke = Instance.new("UIStroke")
    panelStroke.Color = Color3.fromRGB(255, 220, 80)
    panelStroke.Thickness = 1.5
    panelStroke.Transparency = 0.2
    panelStroke.Parent = panel

    local pad = Instance.new("UIPadding", panel)
    pad.PaddingTop    = UDim.new(0, 8)
    pad.PaddingBottom = UDim.new(0, 8)
    pad.PaddingLeft   = UDim.new(0, 8)
    pad.PaddingRight  = UDim.new(0, 8)

    local rootLayout = Instance.new("UIListLayout", panel)
    rootLayout.SortOrder = Enum.SortOrder.LayoutOrder
    rootLayout.Padding = UDim.new(0, 5)

    -- 标题行
    local titleRow = Instance.new("Frame")
    titleRow.Size = UDim2.new(1, 0, 0, 26)
    titleRow.BackgroundTransparency = 1
    titleRow.LayoutOrder = 0
    titleRow.Parent = panel

    local title = Instance.new("TextLabel")
    title.Size = UDim2.new(1, -56, 1, 0)
    title.BackgroundTransparency = 1
    title.Text = "停电：重生 优化"
    title.TextColor3 = Color3.fromRGB(255, 220, 80)
    title.TextSize = 15
    title.Font = Enum.Font.GothamBold
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.Parent = titleRow

    local fpsLabel = Instance.new("TextLabel")
    fpsLabel.Size = UDim2.new(0, 52, 1, 0)
    fpsLabel.Position = UDim2.new(1, -52, 0, 0)
    fpsLabel.BackgroundTransparency = 1
    fpsLabel.Text = "FPS --"
    fpsLabel.TextColor3 = Color3.fromRGB(120, 235, 180)
    fpsLabel.TextSize = 11
    fpsLabel.Font = Enum.Font.GothamBold
    fpsLabel.TextXAlignment = Enum.TextXAlignment.Right
    fpsLabel.Parent = titleRow

    -- 2 列容器
    local grid = Instance.new("Frame")
    grid.Size = UDim2.new(1, 0, 0, 0)
    grid.AutomaticSize = Enum.AutomaticSize.Y
    grid.BackgroundTransparency = 1
    grid.LayoutOrder = 1
    grid.Parent = panel

    local gridLayout = Instance.new("UIGridLayout", grid)
    gridLayout.CellSize = UDim2.new(0.5, -3, 0, 30)
    gridLayout.CellPadding = UDim2.new(0, 6, 0, 5)
    gridLayout.SortOrder = Enum.SortOrder.LayoutOrder
    gridLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center

    local rowWidgets = {}

    local function makeToggleCell(order, key, label)
        local cell = Instance.new("TextButton")
        cell.Size = UDim2.new(1, 0, 1, 0)
        cell.BackgroundColor3 = Color3.fromRGB(52, 56, 74)
        cell.BorderSizePixel = 0
        cell.AutoButtonColor = true
        cell.Text = ""
        cell.LayoutOrder = order
        cell.Parent = grid
        Instance.new("UICorner", cell).CornerRadius = UDim.new(0, 6)

        local cellStroke = Instance.new("UIStroke")
        cellStroke.Color = Color3.fromRGB(95, 102, 130)
        cellStroke.Thickness = 1
        cellStroke.Transparency = 0.35
        cellStroke.Parent = cell

        local lbl = Instance.new("TextLabel")
        lbl.Size = UDim2.new(1, -34, 1, 0)
        lbl.Position = UDim2.new(0, 6, 0, 0)
        lbl.BackgroundTransparency = 1
        lbl.Text = label
        lbl.TextColor3 = Color3.fromRGB(245, 247, 255)
        lbl.TextSize = 12
        lbl.Font = Enum.Font.GothamBold
        lbl.TextXAlignment = Enum.TextXAlignment.Left
        lbl.Parent = cell

        local ind = Instance.new("Frame")
        ind.Size = UDim2.new(0, 26, 0, 14)
        ind.Position = UDim2.new(1, -30, 0.5, -7)
        ind.BackgroundColor3 = STATE[key] and Color3.fromRGB(90, 220, 130) or Color3.fromRGB(190, 78, 78)
        ind.BorderSizePixel = 0
        ind.Parent = cell
        Instance.new("UICorner", ind).CornerRadius = UDim.new(1, 0)

        local knob = Instance.new("Frame")
        knob.Size = UDim2.new(0, 10, 0, 10)
        knob.Position = STATE[key] and UDim2.new(1, -12, 0.5, -5) or UDim2.new(0, 2, 0.5, -5)
        knob.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
        knob.BorderSizePixel = 0
        knob.Parent = ind
        Instance.new("UICorner", knob).CornerRadius = UDim.new(1, 0)

        cell.Activated:Connect(function()
            local newVal = not STATE[key]
            setToggle(key, newVal)
            ind.BackgroundColor3 = newVal and Color3.fromRGB(90, 220, 130) or Color3.fromRGB(190, 78, 78)
            knob.Position = newVal and UDim2.new(1, -12, 0.5, -5) or UDim2.new(0, 2, 0.5, -5)
        end)

        rowWidgets[key] = { ind = ind, knob = knob }
        return cell
    end

    -- 总开关单独占满第一格
    local masterCell = makeToggleCell(1, "MASTER", "总开关")
    gridLayout.CellSize = UDim2.new(1, 0, 0, 30)
    masterCell.Size = UDim2.new(1, 0, 0, 30)
    -- 其余开关 2 列：用一个容器包
    gridLayout.CellSize = UDim2.new(0.5, -3, 0, 30)
    masterCell.LayoutOrder = 0
    -- 重新放：把 master 移出 grid 放标题下面？简单起见，保留 grid 全 2 列，master 占 2 格
    -- 用 size 覆盖 + LayoutOrder 即可，UIGridLayout 会按单列布局
    local subGrid = Instance.new("Frame")
    subGrid.Size = UDim2.new(1, 0, 0, 0)
    subGrid.AutomaticSize = Enum.AutomaticSize.Y
    subGrid.BackgroundTransparency = 1
    subGrid.LayoutOrder = 2
    subGrid.Parent = panel

    local subLayout = Instance.new("UIGridLayout", subGrid)
    subLayout.CellSize = UDim2.new(0.5, -3, 0, 30)
    subLayout.CellPadding = UDim2.new(0, 6, 0, 5)
    subLayout.SortOrder = Enum.SortOrder.LayoutOrder
    subLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center

    -- 简化：清空原 grid 内容，重建
    grid:Destroy()

    local function buildCell(order, key, label, parentGrid)
        local cell = Instance.new("TextButton")
        cell.Size = UDim2.new(1, 0, 1, 0)
        cell.BackgroundColor3 = Color3.fromRGB(52, 56, 74)
        cell.BorderSizePixel = 0
        cell.AutoButtonColor = true
        cell.Text = ""
        cell.LayoutOrder = order
        cell.Parent = parentGrid
        Instance.new("UICorner", cell).CornerRadius = UDim.new(0, 6)

        local cellStroke = Instance.new("UIStroke")
        cellStroke.Color = Color3.fromRGB(95, 102, 130)
        cellStroke.Thickness = 1
        cellStroke.Transparency = 0.35
        cellStroke.Parent = cell

        local lbl = Instance.new("TextLabel")
        lbl.Size = UDim2.new(1, -34, 1, 0)
        lbl.Position = UDim2.new(0, 6, 0, 0)
        lbl.BackgroundTransparency = 1
        lbl.Text = label
        lbl.TextColor3 = Color3.fromRGB(245, 247, 255)
        lbl.TextSize = 12
        lbl.Font = Enum.Font.GothamBold
        lbl.TextXAlignment = Enum.TextXAlignment.Left
        lbl.Parent = cell

        local ind = Instance.new("Frame")
        ind.Size = UDim2.new(0, 26, 0, 14)
        ind.Position = UDim2.new(1, -30, 0.5, -7)
        ind.BackgroundColor3 = STATE[key] and Color3.fromRGB(90, 220, 130) or Color3.fromRGB(190, 78, 78)
        ind.BorderSizePixel = 0
        ind.Parent = cell
        Instance.new("UICorner", ind).CornerRadius = UDim.new(1, 0)

        local knob = Instance.new("Frame")
        knob.Size = UDim2.new(0, 10, 0, 10)
        knob.Position = STATE[key] and UDim2.new(1, -12, 0.5, -5) or UDim2.new(0, 2, 0.5, -5)
        knob.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
        knob.BorderSizePixel = 0
        knob.Parent = ind
        Instance.new("UICorner", knob).CornerRadius = UDim.new(1, 0)

        cell.Activated:Connect(function()
            local newVal = not STATE[key]
            setToggle(key, newVal)
            ind.BackgroundColor3 = newVal and Color3.fromRGB(90, 220, 130) or Color3.fromRGB(190, 78, 78)
            knob.Position = newVal and UDim2.new(1, -12, 0.5, -5) or UDim2.new(0, 2, 0.5, -5)
        end)

        rowWidgets[key] = { ind = ind, knob = knob }
        return cell
    end

    -- 主开关
    local masterWrap = Instance.new("Frame")
    masterWrap.Size = UDim2.new(1, 0, 0, 30)
    masterWrap.BackgroundTransparency = 1
    masterWrap.LayoutOrder = 1
    masterWrap.Parent = panel
    local masterBtn = buildCell(1, "MASTER", "总开关", masterWrap)
    masterBtn.Size = UDim2.new(1, 0, 1, 0)

    -- 子开关 2 列
    for i, t in ipairs(TOGGLE_LABELS) do
        buildCell(i, t.key, t.label, subGrid)
    end

    -- 拖动 + 点击
    local dragging, dragInput, dragStart, startPos = false, nil, nil, nil
    local PANEL_W = 228
    local PANEL_GAP = 12

    local function clampPos(pos)
        local w = Workspace.CurrentCamera and Workspace.CurrentCamera.ViewportSize.X or viewport.X
        local h = Workspace.CurrentCamera and Workspace.CurrentCamera.ViewportSize.Y or viewport.Y
        local bx = pos.X.Offset
        local by = pos.Y.Offset
        bx = math.clamp(bx, 0, math.max(0, w - 52))
        by = math.clamp(by, 0, math.max(0, h - 52))
        return UDim2.new(0, bx, 0, by)
    end

    local function repositionPanel()
        if panel.Visible then
            local vw = Workspace.CurrentCamera and Workspace.CurrentCamera.ViewportSize.X or viewport.X
            local bx = btn.Position.X.Offset
            local by = btn.Position.Y.Offset
            local px = bx - PANEL_W - PANEL_GAP
            if px < 8 then px = math.clamp(bx + 58, 8, math.max(8, vw - PANEL_W - 8)) end
            local py = math.clamp(by, 8, math.max(8, (Workspace.CurrentCamera and Workspace.CurrentCamera.ViewportSize.Y or viewport.Y) - 260))
            panel.Position = UDim2.new(0, px, 0, py)
        end
    end

    btn.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.Touch
           or input.UserInputType == Enum.UserInputType.MouseButton1 then
            dragging = true
            dragStart = input.Position
            startPos = btn.Position
            input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then
                    dragging = false
                    local moved = math.abs(input.Position.X - dragStart.X) + math.abs(input.Position.Y - dragStart.Y)
                    if moved < 12 then
                        panel.Visible = not panel.Visible
                        repositionPanel()
                    end
                end
            end)
        end
    end)

    btn.InputChanged:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.Touch
           or input.UserInputType == Enum.UserInputType.MouseMovement then
            dragInput = input
        end
    end)

    UIS.InputChanged:Connect(function(input)
        if dragging and input == dragInput then
            local delta = input.Position - dragStart
            btn.Position = clampPos(UDim2.new(
                startPos.X.Scale, startPos.X.Offset + delta.X,
                startPos.Y.Scale, startPos.Y.Offset + delta.Y
            ))
            repositionPanel()
        end
    end)

    -- FPS 刷新
    local fpsAcc, fpsFrames = 0, 0
    table.insert(connections, RunService.RenderStepped:Connect(function(dt)
        fpsAcc += dt
        fpsFrames += 1
        if fpsAcc >= 0.5 then
            local fps = math.floor(fpsFrames / fpsAcc + 0.5)
            fpsLabel.Text = "FPS " .. fps
            fpsAcc = 0
            fpsFrames = 0
        end
    end))

    return gui
end

-- ============ 初始化 ============
local function init()
    snapshotLighting()
    snapshotEngine()

    applyEngineLow(STATE.MASTER and STATE.ENGINE_LOW)
    applyGlobalShadow(STATE.MASTER and STATE.GLOBAL_SHADOW)
    applyPostFx(STATE.MASTER and STATE.POST_FX)
    applyTerrain(STATE.MASTER and STATE.TERRAIN)

    chunkedScan(Workspace)
    chunkedScan(Lighting)

    -- 首次同步建立剔除状态
    if Camera then
        local p = Camera.CFrame.Position
        local cx, cy, cz = p.X, p.Y, p.Z
        for _, t in ipairs(cullTasks) do
            local list, handler, stateKey = t[1], t[3], t[4]
            if STATE[stateKey] then
                for i = 1, #list do
                    pcall(handler, list[i], cx, cy, cz)
                end
            end
            cullCursors[t[2]] = 1
        end
    end

    table.insert(connections, Workspace.DescendantAdded:Connect(function(inst)
        if #pendingQueue - queueHead + 1 < 3000 then
            table.insert(pendingQueue, inst)
        end
    end))

    table.insert(connections, RunService.Heartbeat:Connect(function()
        processQueue()
        stepCull()
    end))

    local gui = buildGui()

    _G.BlackoutOptimizerStop = function()
        running = false
        setToggle("MASTER", false)
        for _, conn in ipairs(connections) do
            pcall(function() conn:Disconnect() end)
        end
        table.clear(connections)
        table.clear(pendingQueue)
        queueHead = 1
        if gui then pcall(function() gui:Destroy() end) end
    end
end

init()
