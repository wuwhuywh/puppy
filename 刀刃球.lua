-- Blackout District / 停电：重生 Mobile Survival v7.0 (Monster VFX Killer)
-- 目标：只要可玩，怪物/技能特效全部压制，防 Boss 技能掉帧
-- 修复：safeSet 缓存假死；Highlight/Beam/Trail/Particle 全禁；技能特效部件本地隐身不删逻辑

local PERF = {
    SCAN_BUDGET         = 0.003,
    UPDATE_INTERVAL     = 0.15,
    QUEUE_BATCH         = 120,

    CULL_VFX_DIST       = 38,
    CULL_LIGHT_DIST     = 36,
    CULL_SHADOW_DIST    = 50,
    CULL_ANIM_DIST      = 55,
    CULL_CHAR_DETAIL    = 50,
    CULL_BILLBOARD_DIST = 50,
    CULL_TEX_DIST       = 80,

    CULL_BUDGET_SEC     = 0.0015,
    CULL_MATERIAL_DIST  = 50,
    CULL_GEO_DIST       = 95,
    FOG_DIST            = 88,
    TARGET_FPS          = 60, -- 手机发热严重可改 45
    COMPACT_INTERVAL    = 3.0,
    CAM_MOVE_EPS2       = 4.0,
    GEO_MIN_SIZE        = 4.0,

    MAX_SHADOW_PARTS    = 1500,
    MAX_GEO_PARTS       = 850,
    MAX_MATERIAL_PARTS  = 650,
    MAX_DECAL_PARTS     = 900,
}

local ULTRA_PERF = {
    BILLBOARD_DIST   = 26,
    DECAL_DIST       = 38,
    MATERIAL_DIST    = 30,
    GEO_DIST         = 62,
    ANIM_DIST        = 34,
    CHAR_DETAIL_DIST = 30,
    FOG_DIST         = 58,
}

local STATE = {
    MASTER        = true,
    ULTRA         = true,  -- 极致特效全禁（防怪卡）
    ENGINE_LOW    = true,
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
    FAR_HIDE      = true,
}

local TOGGLE_LABELS = {
    { key = "ULTRA",         label = "极致特效全禁" },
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

local Lighting   = game:GetService("Lighting")
local RunService = game:GetService("RunService")
local Workspace  = game:GetService("Workspace")
local Players    = game:GetService("Players")
local UIS        = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")

local LocalPlayer = Players.LocalPlayer
local Camera = Workspace.CurrentCamera

local VFX_TYPES = {
    ParticleEmitter = true, Smoke = true, Fire = true,
    Sparkles = true, Trail = true, Beam = true,
    Highlight = true,
}
local LIGHT_TYPES = {
    PointLight = true, SpotLight = true, SurfaceLight = true,
}
local INSTANT_VFX_TYPES = {
    ParticleEmitter = true, Smoke = true, Fire = true,
    Sparkles = true, Trail = true, Beam = true,
    Highlight = true,
}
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

-- 只匹配明确的特效名，避免误伤普通白墙之类
local FX_KEYWORDS = {
    "effect", "vfx", "particle", "skill", "ability", "magic", "spell",
    "explosion", "shockwave", "portal", "aura", "slash", "flame", "fire",
    "burn", "poison", "heal", "shield", "buff", "summon", "ultimate",
    "muzzle", "tracer", "projectile", "bullet", "fireball", "lightning",
    "thunder", "smoke", "debris", "impact", "trail", "beam", "warning",
    "telegraph", "hitbox", "damage", "castfx", "skillfx", "fx_", "_fx",
}

local function weak() return setmetatable({}, {__mode = "k"}) end

local origVFX            = weak()
local origRate           = weak()
local origLight          = weak()
local origLightShadow    = weak()
local origShadow         = weak()
local origBillboard      = weak()
local origAnimate        = weak()
local origDisplayDist    = weak()
local origDecalTex       = weak()
local origDecalT         = weak()
local origAccLTM         = weak()
local accHandleCache     = weak()
local origShirtTex       = weak()
local origPantsTex       = weak()
local origMaterial       = weak()
local origLTM            = weak()
local propCache          = weak()
local humanoidModelCache = weak()

local origLighting = {
    GlobalShadows            = nil,
    ShadowSoftness           = nil,
    EnvironmentDiffuseScale  = nil,
    EnvironmentSpecularScale = nil,
    FogStart                 = nil,
    FogEnd                   = nil,
    Brightness               = nil,
    Ambient                  = nil,
    OutdoorAmbient           = nil,
    PostFx                   = weak(),
    Clouds                   = weak(),
    Atmo                     = nil,
    AtmoProps                = {},
    Terrain                  = nil,
    TerrainWater             = {},
}
local lightingSnapshotted = false

local origEngine = {
    qualitySaved = nil,
    qualityFRM   = nil,
    targetFps    = nil,
    postFxFlag   = nil,
    guiLodFlag   = nil,
}

local vfxList       = {}
local lightList     = {}
local shadowList    = {}
local billboardList = {}
local charList      = {}
local decalList     = {}
local materialList  = {}
local geoList       = {}
local accList       = {}
local shirtList     = {}
local pantsList     = {}

local registered = weak()
local pendingQueue = {}
local queueHead    = 1
local connections  = {}
local running      = true
local lastCompact  = os.clock()
local activeGui    = nil

-- 修复缓存假死：读真实属性后再决定是否写入
local function safeSet(inst, prop, value)
    if typeof(inst) ~= "Instance" then return end
    local ok, cur = pcall(function() return inst[prop] end)
    if not ok then return end
    if cur == value then return end
    pcall(function() inst[prop] = value end)
end

local function primeCache() end

local function clearCategoryCache(list)
    for i = 1, #list do
        local inst = list[i]
        if inst then propCache[inst] = nil end
    end
end

local function isFxName(name)
    if type(name) ~= "string" then return false end
    local n = name:lower()
    for _, kw in ipairs(FX_KEYWORDS) do
        if n:find(kw, 1, true) then return true end
    end
    return false
end

local function isFxAncestry(inst, levels)
    local node = inst
    for _ = 1, levels or 2 do
        if not node or node == Workspace then break end
        if isFxName(node.Name) then return true end
        node = node.Parent
    end
    return false
end

local function isUnderHumanoidModel(inst)
    local node = inst.Parent
    for _ = 1, 3 do
        if not node or node == Workspace then return false end
        if node:IsA("Model") then
            local cached = humanoidModelCache[node]
            if cached == nil then
                cached = node:FindFirstChildOfClass("Humanoid") ~= nil
                humanoidModelCache[node] = cached
            end
            if cached then return true end
        end
        node = node.Parent
    end
    return false
end

local function isProtected(inst)
    if typeof(inst) ~= "Instance" or inst == Camera then return true end

    local char = LocalPlayer.Character
    if char then
        local ok, isDesc = pcall(function() return inst == char or inst:IsDescendantOf(char) end)
        if ok and isDesc then return true end
    end

    local node = inst
    for _ = 1, 5 do
        if typeof(node) ~= "Instance" then break end
        if node == Camera then return true end
        local name = node.Name
        if type(name) == "string" then
            local n = name:lower()
            if n:find("viewmodel", 1, true) or n:find("view_model", 1, true)
               or n == "viewmodel" or n == "fpsarms" or n == "arms" then
                return true
            end
        end
        node = node.Parent
        if not node then break end
    end
    return false
end

local function isTransientPart(part)
    local size = part.Size
    if typeof(size) == "Vector3" then
        if math.max(size.X, size.Y, size.Z) < 1.3 then return true end
    end
    local rawName = part.Name
    if type(rawName) == "string" then
        local n = rawName:lower()
        if n:find("bullet", 1, true) or n:find("tracer", 1, true)
           or n:find("shell", 1, true) or n:find("casing", 1, true)
           or n:find("impact", 1, true) or n:find("debris", 1, true)
           or n:find("muzzle", 1, true) or n:find("flash", 1, true)
           or n:find("projectile", 1, true) or n:find("particle", 1, true)
           or n:find("effect", 1, true) or n:find("vfx", 1, true) then
            return true
        end
    end
    return false
end

-- 即时关特效
local function forceDisableVfx(inst)
    local c = inst.ClassName
    if c == "ParticleEmitter" then
        if inst.Enabled then inst.Enabled = false end
        if inst.Rate ~= 0 then inst.Rate = 0 end
    elseif c == "Highlight" or c == "Beam" or c == "Trail"
        or c == "Smoke" or c == "Fire" or c == "Sparkles" then
        if inst.Enabled then inst.Enabled = false end
    end
end

local function recordAndDisableVfx(inst)
    if origVFX[inst] == nil then
        local ok, v = pcall(function() return inst.Enabled end)
        if not ok then return end
        origVFX[inst] = v
    end
    if inst.ClassName == "ParticleEmitter" and origRate[inst] == nil then
        local ok, r = pcall(function() return inst.Rate end)
        if ok then origRate[inst] = r end
    end
    if STATE.MASTER and STATE.VFX and STATE.ULTRA then
        pcall(function() forceDisableVfx(inst) end)
    end
end

local function recordAndDisableLight(inst)
    if origLight[inst] == nil then
        local ok1, en = pcall(function() return inst.Enabled end)
        if not ok1 then return end
        origLight[inst] = en
        local ok2, sh = pcall(function() return inst.Shadows end)
        origLightShadow[inst] = ok2 and sh or false
    end
    if STATE.MASTER and STATE.LIGHT and STATE.ULTRA then
        if inst.Enabled then inst.Enabled = false end
        if inst.Shadows then inst.Shadows = false end
    end
end

local function setFFlag(name, val)
    pcall(function()
        local s = settings()
        if s and s.Rendering then s.Rendering[name] = val end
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
            if origEngine.qualityFRM == nil then origEngine.qualityFRM = s.Rendering.DFIntDebugFRMQualityLevelOverride end
            if origEngine.targetFps == nil then origEngine.targetFps = s.Rendering.DFIntTaskSchedulerTargetFps end
            if origEngine.postFxFlag == nil then origEngine.postFxFlag = s.Rendering.FFlagDisablePostFx end
            if origEngine.guiLodFlag == nil then origEngine.guiLodFlag = s.Rendering.FFlagRenderGuiAlwaysUseLOD end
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
        setFFlag("DFIntTaskSchedulerTargetFps", PERF.TARGET_FPS)
        setFFlag("FIntRenderShadowIntensity", 0)
        setFFlag("FIntRenderLocalLightUpdatesMax", 1)
        setFFlag("FFlagRenderGuiAlwaysUseLOD", false)
    else
        pcall(function()
            local us = UserSettings and UserSettings()
            local gs = us and us:GetService("UserGameSettings")
            if gs and origEngine.qualitySaved ~= nil then gs.SavedQualityLevel = origEngine.qualitySaved end
        end)
        if origEngine.qualityFRM ~= nil then setFFlag("DFIntDebugFRMQualityLevelOverride", origEngine.qualityFRM) end
        if origEngine.targetFps ~= nil then setFFlag("DFIntTaskSchedulerTargetFps", origEngine.targetFps) end
        if origEngine.postFxFlag ~= nil then setFFlag("FFlagDisablePostFx", origEngine.postFxFlag) end
        if origEngine.guiLodFlag ~= nil then setFFlag("FFlagRenderGuiAlwaysUseLOD", origEngine.guiLodFlag) end
        setFFlag("FIntRenderShadowIntensity", 1)
        setFFlag("FIntRenderLocalLightUpdatesMax", 4)
    end
end

local function snapshotLighting()
    if lightingSnapshotted then return end
    lightingSnapshotted = true
    origLighting.GlobalShadows            = Lighting.GlobalShadows
    origLighting.ShadowSoftness           = Lighting.ShadowSoftness
    origLighting.EnvironmentDiffuseScale  = Lighting.EnvironmentDiffuseScale
    origLighting.EnvironmentSpecularScale = Lighting.EnvironmentSpecularScale
    origLighting.FogStart                 = Lighting.FogStart
    origLighting.FogEnd                   = Lighting.FogEnd
    origLighting.Brightness               = Lighting.Brightness
    origLighting.Ambient                  = Lighting.Ambient
    origLighting.OutdoorAmbient           = Lighting.OutdoorAmbient

    for _, inst in ipairs(Lighting:GetChildren()) do
        if inst:IsA("PostEffect") and origLighting.PostFx[inst] == nil then
            origLighting.PostFx[inst] = inst.Enabled
        elseif inst:IsA("Clouds") then
            origLighting.Clouds[inst] = inst.Enabled
        end
    end
    if origLighting.Atmo == nil then
        local atmo = Lighting:FindFirstChildOfClass("Atmosphere")
        if atmo then
            origLighting.Atmo = atmo
            origLighting.AtmoProps = {
                Density = atmo.Density, Offset = atmo.Offset,
                Glare = atmo.Glare, Haze = atmo.Haze,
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

local function refreshGlobalLighting()
    snapshotLighting()
    local wantNoShadows = STATE.MASTER and STATE.GLOBAL_SHADOW
    safeSet(Lighting, "GlobalShadows", (not wantNoShadows) and origLighting.GlobalShadows or false)

    local baseFog = origLighting.FogEnd or 1000
    local fogLim = (STATE.ULTRA and ULTRA_PERF.FOG_DIST) or PERF.FOG_DIST
    local fogEnd = wantNoShadows and math.min(baseFog, fogLim) or baseFog
    safeSet(Lighting, "FogEnd", fogEnd)

    if wantNoShadows then
        safeSet(Lighting, "ShadowSoftness", 0)
        safeSet(Lighting, "EnvironmentDiffuseScale", 0)
        safeSet(Lighting, "EnvironmentSpecularScale", 0)
        safeSet(Lighting, "FogStart", math.min(origLighting.FogStart or 0, 22))
    else
        safeSet(Lighting, "ShadowSoftness", origLighting.ShadowSoftness)
        safeSet(Lighting, "EnvironmentDiffuseScale", origLighting.EnvironmentDiffuseScale)
        safeSet(Lighting, "EnvironmentSpecularScale", origLighting.EnvironmentSpecularScale)
        safeSet(Lighting, "FogStart", origLighting.FogStart)
    end
end

local function applyPostFx(enabled)
    snapshotLighting()
    for fx, orig in pairs(origLighting.PostFx) do
        if typeof(fx) == "Instance" and fx.Parent then
            safeSet(fx, "Enabled", enabled and false or orig)
        end
    end
    for clouds, en in pairs(origLighting.Clouds) do
        if typeof(clouds) == "Instance" and clouds.Parent then
            safeSet(clouds, "Enabled", enabled and false or en)
        end
    end

    if enabled then
        for _, inst in ipairs(Lighting:GetChildren()) do
            if inst:IsA("PostEffect") then
                origLighting.PostFx[inst] = origLighting.PostFx[inst] or inst.Enabled
                safeSet(inst, "Enabled", false)
            end
        end
        local atmo = origLighting.Atmo
        if atmo and atmo.Parent then
            if STATE.ULTRA then
                safeSet(atmo, "Density", 0.01)
                safeSet(atmo, "Offset", 0)
                safeSet(atmo, "Haze", 0)
                safeSet(atmo, "Glare", 0)
            else
                safeSet(atmo, "Density", math.min(origLighting.AtmoProps.Density or 0.3, 0.12))
                safeSet(atmo, "Haze", 0)
                safeSet(atmo, "Glare", 0)
            end
        end
    else
        local atmo = origLighting.Atmo
        if atmo and atmo.Parent then
            for k, v in pairs(origLighting.AtmoProps) do safeSet(atmo, k, v) end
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
        for k, v in pairs(origLighting.TerrainWater) do safeSet(terrain, k, v) end
    end
end

local function hideEffectPart(part)
    if not STATE.MASTER or not STATE.VFX or not STATE.ULTRA then return end
    if isProtected(part) then return end
    local trans = part.Transparency
    local underActor = isUnderHumanoidModel(part)
    local fxPart = (trans ~= nil and trans > 0.05)
        or isFxName(part.Name)
        or isFxAncestry(part, 2)
    if underActor then
        -- 敌人本体不隐藏，只处理其透明特效/配件
        if not (trans and trans > 0.05) then return end
    end
    if not fxPart then return end

    if origLTM[part] == nil then
        local ok, l = pcall(function() return part.LocalTransparencyModifier end)
        if ok then origLTM[part] = l end
    end
    if part.LocalTransparencyModifier ~= 1 then
        part.LocalTransparencyModifier = 1
    end
    if part.CastShadow then part.CastShadow = false end
    if part.Material == Enum.Material.ForceField then
        part.Material = Enum.Material.SmoothPlastic
    end
    if #geoList < PERF.MAX_GEO_PARTS then
        table.insert(geoList, part)
    end
end

local function classify(inst)
    if typeof(inst) ~= "Instance" or registered[inst] then return end
    local parent = inst.Parent
    if typeof(parent) ~= "Instance" then return end

    local c = inst.ClassName
    if type(c) ~= "string" or isProtected(inst) then return end

    registered[inst] = true

    if VFX_TYPES[c] then
        if origVFX[inst] == nil then
            recordAndDisableVfx(inst)
            table.insert(vfxList, inst)
        end
    elseif LIGHT_TYPES[c] then
        if origLight[inst] == nil then
            recordAndDisableLight(inst)
            table.insert(lightList, inst)
        end
    elseif c == "BillboardGui" then
        if origBillboard[inst] == nil then
            local ok, v = pcall(function() return inst.Enabled end)
            if not ok then return end
            origBillboard[inst] = v
            if STATE.MASTER and STATE.BILLBOARD and STATE.ULTRA
               and (isFxName(inst.Name) or isFxAncestry(inst, 2)) then
                inst.Enabled = false
            end
            table.insert(billboardList, inst)
        end
    elseif c == "Decal" or c == "Texture" then
        if origDecalTex[inst] == nil and #decalList < PERF.MAX_DECAL_PARTS then
            local ok1, tex = pcall(function() return inst.Texture end)
            local ok2, tr  = pcall(function() return inst.Transparency end)
            if not ok1 then return end
            origDecalTex[inst] = tex
            origDecalT[inst]   = ok2 and tr or 0
            table.insert(decalList, inst)
        end
    elseif inst:IsA("BasePart") then
        if isTransientPart(inst) then
            hideEffectPart(inst)
            return
        end
        hideEffectPart(inst)

        if inst.CastShadow and origShadow[inst] == nil and #shadowList < PERF.MAX_SHADOW_PARTS then
            origShadow[inst] = true
            table.insert(shadowList, inst)
        end
        local mat = inst.Material
        if EXPENSIVE_MATERIALS[mat] and origMaterial[inst] == nil and #materialList < PERF.MAX_MATERIAL_PARTS then
            origMaterial[inst] = mat
            table.insert(materialList, inst)
        end
        if origLTM[inst] == nil and #geoList < PERF.MAX_GEO_PARTS then
            local size = inst.Size
            local mx = math.max(size.X, size.Y, size.Z)
            if mx >= PERF.GEO_MIN_SIZE or c == "MeshPart" or c == "UnionOperation" then
                -- 带 Humanoid 的怪本体不放进远隐列表，避免看不见怪
                if not isUnderHumanoidModel(inst) then
                    local okL, ltm = pcall(function() return inst.LocalTransparencyModifier end)
                    if okL then
                        origLTM[inst] = ltm
                        table.insert(geoList, inst)
                    end
                end
            end
        end
        if c == "MeshPart" then
            pcall(function()
                if inst.RenderFidelity ~= Enum.RenderFidelity.Performance then
                    inst.RenderFidelity = Enum.RenderFidelity.Performance
                end
            end)
        end
    elseif c == "LocalScript" and inst.Name == "Animate" then
        local model = parent
        if model:IsA("Model") and model ~= LocalPlayer.Character then
            local hum = model:FindFirstChildOfClass("Humanoid")
            if hum and origAnimate[inst] == nil then
                local okD, dis = pcall(function() return inst.Disabled end)
                if okD then
                    origAnimate[inst] = dis
                    origDisplayDist[hum] = hum.DisplayDistanceType
                    table.insert(charList, model)
                end
            end
        end
    elseif c == "Accessory" then
        if origAccLTM[inst] == nil and parent ~= nil then
            local handle = inst:FindFirstChildWhichIsA("BasePart", true)
            origAccLTM[inst] = handle and handle.LocalTransparencyModifier or 0
            accHandleCache[inst] = handle
            table.insert(accList, inst)
        end
    elseif c == "Shirt" then
        if origShirtTex[inst] == nil then
            local ok, tex = pcall(function() return inst.ShirtTemplate end)
            if not ok then return end
            origShirtTex[inst] = tex
            table.insert(shirtList, inst)
        end
    elseif c == "Pants" then
        if origPantsTex[inst] == nil then
            local ok, tex = pcall(function() return inst.PantsTemplate end)
            if not ok then return end
            origPantsTex[inst] = tex
            table.insert(pantsList, inst)
        end
    end
end

local function chunkedScan(root)
    if typeof(root) ~= "Instance" then return end
    local stack = { root }
    local count = 0
    local t0 = os.clock()
    while #stack > 0 and running do
        local node = table.remove(stack)
        if typeof(node) == "Instance" then
            local ok, children = pcall(function() return node:GetChildren() end)
            if ok and children then
                for _, child in ipairs(children) do
                    if typeof(child) == "Instance" then
                        table.insert(stack, child)
                        classify(child)
                        count += 1
                        if count >= 32 then
                            count = 0
                            if os.clock() - t0 >= PERF.SCAN_BUDGET then
                                t0 = os.clock()
                                task.wait()
                            end
                        end
                    end
                end
            end
        end
    end
end

local function cullVFX(inst, cx, cy, cz)
    if not inst.Parent then return end
    local c = inst.ClassName
    if STATE.ULTRA then
        -- 极致模式：不按距离，直接全局关死
        forceDisableVfx(inst)
        return
    end
    local p
    if c == "Highlight" then
        safeSet(inst, "Enabled", origVFX[inst] ~= false)
        return
    end
    if c == "Beam" or c == "Trail" then
        local a0 = inst.Attachment0
        if a0 then p = a0.WorldPosition end
        if not p then
            local parent = inst.Parent
            if parent and parent:IsA("Attachment") then p = parent.WorldPosition
            elseif parent and parent:IsA("BasePart") then p = parent.Position end
        end
    else
        local parent = inst.Parent
        if parent then
            if parent:IsA("BasePart") then p = parent.Position
            elseif parent:IsA("Attachment") then p = parent.WorldPosition end
        end
    end
    if not p then
        safeSet(inst, "Enabled", origVFX[inst] ~= false)
        return
    end
    local dx, dy, dz = p.X - cx, p.Y - cy, p.Z - cz
    local lim = PERF.CULL_VFX_DIST
    local keep = (dx*dx + dy*dy + dz*dz) <= lim*lim
    safeSet(inst, "Enabled", keep and (origVFX[inst] ~= false))
    if c == "ParticleEmitter" and origRate[inst] ~= nil then
        safeSet(inst, "Rate", keep and origRate[inst] or 0)
    end
end

local function cullLight(inst, cx, cy, cz)
    if not inst.Parent then return end
    if STATE.ULTRA then
        if inst.Enabled then inst.Enabled = false end
        if inst.Shadows then inst.Shadows = false end
        return
    end
    local parent = inst.Parent
    if not parent or not parent:IsA("BasePart") then return end
    local p = parent.Position
    local dx, dy, dz = p.X - cx, p.Y - cy, p.Z - cz
    local lim = PERF.CULL_LIGHT_DIST
    local near = (dx*dx + dy*dy + dz*dz) <= lim*lim
    safeSet(inst, "Enabled", near and (origLight[inst] ~= false))
    safeSet(inst, "Shadows", false)
end

local function cullShadow(part, cx, cy, cz)
    if not part.Parent then return end
    if STATE.ULTRA then
        if part.CastShadow then part.CastShadow = false end
        return
    end
    local p = part.Position
    local dx, dy, dz = p.X - cx, p.Y - cy, p.Z - cz
    local lim = PERF.CULL_SHADOW_DIST
    safeSet(part, "CastShadow", (dx*dx + dy*dy + dz*dz) <= lim*lim and (origShadow[part] ~= false))
end

local function cullBillboard(gui, cx, cy, cz)
    if not gui.Parent then return end
    if STATE.ULTRA and (isFxName(gui.Name) or isFxAncestry(gui, 2)) then
        if gui.Enabled then gui.Enabled = false end
        return
    end
    local adorn = gui.Adornee or gui.Parent
    if not adorn or not adorn:IsA("BasePart") then return end
    local p = adorn.Position
    local dx, dy, dz = p.X - cx, p.Y - cy, p.Z - cz
    local lim = (STATE.ULTRA and ULTRA_PERF.BILLBOARD_DIST) or PERF.CULL_BILLBOARD_DIST
    safeSet(gui, "Enabled", (dx*dx + dy*dy + dz*dz) <= lim*lim and (origBillboard[gui] ~= false))
end

local function cullDecal(decal, cx, cy, cz)
    local parent = decal.Parent
    if not parent or not parent:IsA("BasePart") then return end
    local p = parent.Position
    local dx, dy, dz = p.X - cx, p.Y - cy, p.Z - cz
    local lim = (STATE.ULTRA and ULTRA_PERF.DECAL_DIST) or PERF.CULL_TEX_DIST
    if (dx*dx + dy*dy + dz*dz) > lim*lim then
        if decal.Texture ~= "" then
            safeSet(decal, "Texture", "")
            safeSet(decal, "Transparency", 1)
        end
    else
        if origDecalTex[decal] ~= nil and decal.Texture ~= origDecalTex[decal] then
            safeSet(decal, "Texture", origDecalTex[decal])
        end
        safeSet(decal, "Transparency", origDecalT[decal] or 0)
    end
end

local function cullMaterial(part, cx, cy, cz)
    if not part.Parent then return end
    local p = part.Position
    local dx, dy, dz = p.X - cx, p.Y - cy, p.Z - cz
    local lim = (STATE.ULTRA and ULTRA_PERF.MATERIAL_DIST) or PERF.CULL_MATERIAL_DIST
    local far = (dx*dx + dy*dy + dz*dz) > lim*lim
    if STATE.ULTRA and origMaterial[part] == Enum.Material.ForceField then
        safeSet(part, "Material", Enum.Material.SmoothPlastic)
    elseif far then
        safeSet(part, "Material", Enum.Material.SmoothPlastic)
    else
        safeSet(part, "Material", origMaterial[part] or Enum.Material.SmoothPlastic)
    end
end

local function cullGeo(part, cx, cy, cz)
    if not part.Parent then return end
    local p = part.Position
    local dx, dy, dz = p.X - cx, p.Y - cy, p.Z - cz
    local lim = (STATE.ULTRA and ULTRA_PERF.GEO_DIST) or PERF.CULL_GEO_DIST
    local orig = origLTM[part] or 0
    if (dx*dx + dy*dy + dz*dz) > lim*lim then
        if orig == 0 and part.LocalTransparencyModifier ~= 1 then
            safeSet(part, "LocalTransparencyModifier", 1)
        end
    else
        if orig ~= 0 or part.LocalTransparencyModifier ~= orig then
            safeSet(part, "LocalTransparencyModifier", orig)
        end
    end
end

local charCache = weak()
local function cullChar(model, cx, cy, cz)
    if typeof(model) ~= "Instance" or not model.Parent then return end
    local c = charCache[model]
    if not c or not c.root or not c.root.Parent or not c.anim or not c.anim.Parent then
        local root = model:FindFirstChild("HumanoidRootPart") or model:FindFirstChild("Head")
        local hum  = model:FindFirstChildOfClass("Humanoid")
        local anim = model:FindFirstChild("Animate")
        c = { root = root, anim = anim, hum = hum }
        charCache[model] = c
    end
    if not c.root or not c.root:IsA("BasePart") then return end
    local p = c.root.Position
    local dx, dy, dz = p.X - cx, p.Y - cy, p.Z - cz
    local d2 = dx*dx + dy*dy + dz*dz
    local lim = (STATE.ULTRA and ULTRA_PERF.ANIM_DIST) or PERF.CULL_ANIM_DIST
    local far = d2 > lim*lim
    if c.anim and c.anim:IsA("LocalScript") then
        local origDis = origAnimate[c.anim]
        safeSet(c.anim, "Disabled", far or (origDis == true))
    end
    if c.hum and c.hum.Parent then
        local bLim = (STATE.ULTRA and ULTRA_PERF.BILLBOARD_DIST) or PERF.CULL_BILLBOARD_DIST
        if d2 > bLim*bLim then
            safeSet(c.hum, "DisplayDistanceType", Enum.HumanoidDisplayDistanceType.None)
        else
            safeSet(c.hum, "DisplayDistanceType", origDisplayDist[c.hum] or Enum.HumanoidDisplayDistanceType.Viewer)
        end
    end
end

local function cullAccessory(acc, cx, cy, cz)
    local parent = acc.Parent
    if not parent then return end
    local anchor
    if parent:IsA("Model") then
        anchor = parent:FindFirstChild("HumanoidRootPart") or parent:FindFirstChild("Head")
    elseif parent:IsA("BasePart") then
        anchor = parent
    end
    if not anchor or not anchor:IsA("BasePart") then return end
    local p = anchor.Position
    local dx, dy, dz = p.X - cx, p.Y - cy, p.Z - cz
    local lim = (STATE.ULTRA and ULTRA_PERF.CHAR_DETAIL_DIST) or PERF.CULL_CHAR_DETAIL
    local far = (dx*dx + dy*dy + dz*dz) > lim*lim
    local handle = accHandleCache[acc] or acc:FindFirstChildWhichIsA("BasePart", true)
    if handle then
        accHandleCache[acc] = handle
        local orig = origAccLTM[acc] or 0
        safeSet(handle, "LocalTransparencyModifier", far and 1 or orig)
    end
end

local function cullShirt(shirt, cx, cy, cz)
    local parent = shirt.Parent
    if not parent or not parent:IsA("Model") then return end
    local root = parent:FindFirstChild("HumanoidRootPart") or parent:FindFirstChild("Head")
    if not root or not root:IsA("BasePart") then return end
    local p = root.Position
    local dx, dy, dz = p.X - cx, p.Y - cy, p.Z - cz
    local lim = (STATE.ULTRA and ULTRA_PERF.CHAR_DETAIL_DIST) or PERF.CULL_CHAR_DETAIL
    if (dx*dx + dy*dy + dz*dz) > lim*lim then
        safeSet(shirt, "ShirtTemplate", "")
    else
        safeSet(shirt, "ShirtTemplate", origShirtTex[shirt] or "")
    end
end

local function cullPants(pants, cx, cy, cz)
    local parent = pants.Parent
    if not parent or not parent:IsA("Model") then return end
    local root = parent:FindFirstChild("HumanoidRootPart") or parent:FindFirstChild("Head")
    if not root or not root:IsA("BasePart") then return end
    local p = root.Position
    local dx, dy, dz = p.X - cx, p.Y - cy, p.Z - cz
    local lim = (STATE.ULTRA and ULTRA_PERF.CHAR_DETAIL_DIST) or PERF.CULL_CHAR_DETAIL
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

local function compactList(list)
    local n = #list
    if n == 0 then return end
    local w = 0
    for i = 1, n do
        local inst = list[i]
        if typeof(inst) == "Instance" and inst.Parent ~= nil then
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

    if lastCamPos then
        local dx, dy, dz = camPos.X - lastCamPos.X, camPos.Y - lastCamPos.Y, camPos.Z - lastCamPos.Z
        if (dx*dx + dy*dy + dz*dz) < PERF.CAM_MOVE_EPS2 and (now - lastCullCheck) < PERF.UPDATE_INTERVAL then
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
                    if checks >= 16 then
                        checks = 0
                        if os.clock() - t0 >= PERF.CULL_BUDGET_SEC then
                            cullCursors[key] = i
                            return
                        end
                    end
                end
                cullCursors[key] = 1
            end
        end
    end

    if now - lastCompact >= PERF.COMPACT_INTERVAL then
        lastCompact = now
        compactAll()
    end
end

local function processQueue()
    local tail = #pendingQueue
    if queueHead > tail then
        if tail > 0 then table.clear(pendingQueue) end
        queueHead = 1
        return
    end
    local n = math.min(tail - queueHead + 1, PERF.QUEUE_BATCH)
    for _ = 1, n do
        local inst = pendingQueue[queueHead]
        queueHead += 1
        if typeof(inst) == "Instance" and inst.Parent then
            classify(inst)
        end
    end
    if queueHead > 1024 then
        local newLen = math.max(0, tail - queueHead + 1)
        local nq = table.create(newLen)
        for i = queueHead, tail do nq[i - queueHead + 1] = pendingQueue[i] end
        pendingQueue = nq
        queueHead = 1
    end
end

local function restoreCategory(key)
    if key == "VFX" then
        for inst, en in pairs(origVFX) do
            if typeof(inst) == "Instance" and inst.Parent then
                safeSet(inst, "Enabled", en)
                if origRate[inst] ~= nil then safeSet(inst, "Rate", origRate[inst]) end
            end
        end
        clearCategoryCache(vfxList)
    elseif key == "LIGHT" then
        for inst, en in pairs(origLight) do
            if typeof(inst) == "Instance" and inst.Parent then
                safeSet(inst, "Enabled", en)
                safeSet(inst, "Shadows", origLightShadow[inst])
            end
        end
        clearCategoryCache(lightList)
    elseif key == "SHADOW" then
        for part, cs in pairs(origShadow) do
            if typeof(part) == "Instance" and part.Parent then safeSet(part, "CastShadow", cs) end
        end
        clearCategoryCache(shadowList)
    elseif key == "BILLBOARD" then
        for gui, en in pairs(origBillboard) do
            if typeof(gui) == "Instance" and gui.Parent then safeSet(gui, "Enabled", en) end
        end
        clearCategoryCache(billboardList)
    elseif key == "DECAL" then
        for decal, tex in pairs(origDecalTex) do
            if typeof(decal) == "Instance" and decal.Parent then
                safeSet(decal, "Texture", tex)
                safeSet(decal, "Transparency", origDecalT[decal] or 0)
            end
        end
        clearCategoryCache(decalList)
    elseif key == "SURFACE" then
        for part, mat in pairs(origMaterial) do
            if typeof(part) == "Instance" and part.Parent then safeSet(part, "Material", mat) end
        end
        clearCategoryCache(materialList)
    elseif key == "CHAR_DETAIL" then
        for anim, disabled in pairs(origAnimate) do
            if typeof(anim) == "Instance" and anim.Parent then safeSet(anim, "Disabled", disabled) end
        end
        for hum, d in pairs(origDisplayDist) do
            if typeof(hum) == "Instance" and hum.Parent then safeSet(hum, "DisplayDistanceType", d) end
        end
        for acc, ltm in pairs(origAccLTM) do
            local handle = accHandleCache[acc] or (typeof(acc) == "Instance" and acc:FindFirstChildWhichIsA("BasePart", true))
            if handle then safeSet(handle, "LocalTransparencyModifier", ltm or 0) end
        end
        for shirt, tex in pairs(origShirtTex) do
            if typeof(shirt) == "Instance" and shirt.Parent then safeSet(shirt, "ShirtTemplate", tex) end
        end
        for pants, tex in pairs(origPantsTex) do
            if typeof(pants) == "Instance" and pants.Parent then safeSet(pants, "PantsTemplate", tex) end
        end
        clearCategoryCache(charList)
        clearCategoryCache(accList)
        clearCategoryCache(shirtList)
        clearCategoryCache(pantsList)
    elseif key == "FAR_HIDE" then
        for part, orig in pairs(origLTM) do
            if typeof(part) == "Instance" and part.Parent then
                safeSet(part, "LocalTransparencyModifier", orig)
            end
        end
        clearCategoryCache(geoList)
    end
end

local function reapplyCategory(key)
    if key == "VFX" then clearCategoryCache(vfxList)
    elseif key == "LIGHT" then clearCategoryCache(lightList)
    elseif key == "SHADOW" then clearCategoryCache(shadowList)
    elseif key == "BILLBOARD" then clearCategoryCache(billboardList)
    elseif key == "DECAL" then clearCategoryCache(decalList)
    elseif key == "SURFACE" then clearCategoryCache(materialList)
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
            refreshGlobalLighting()
            applyPostFx(STATE.POST_FX)
            applyTerrain(STATE.TERRAIN)
            for _, k in ipairs({"VFX","LIGHT","SHADOW","BILLBOARD","DECAL","SURFACE","CHAR_DETAIL","FAR_HIDE"}) do
                if STATE[k] then reapplyCategory(k) end
            end
        else
            applyEngineLow(false)
            refreshGlobalLighting()
            applyPostFx(false)
            applyTerrain(false)
            for _, k in ipairs({"VFX","LIGHT","SHADOW","BILLBOARD","DECAL","SURFACE","CHAR_DETAIL","FAR_HIDE"}) do
                restoreCategory(k)
            end
        end
        return
    end

    if key == "ENGINE_LOW" then applyEngineLow(STATE.MASTER and value)
    elseif key == "GLOBAL_SHADOW" then refreshGlobalLighting()
    elseif key == "POST_FX" then applyPostFx(STATE.MASTER and value)
    elseif key == "TERRAIN" then applyTerrain(STATE.MASTER and value)
    elseif key == "ULTRA" then
        lastCamPos = nil
        if STATE.MASTER then
            for _, k in ipairs({"VFX","LIGHT","SHADOW","BILLBOARD","DECAL","SURFACE","CHAR_DETAIL","FAR_HIDE"}) do
                if STATE[k] then reapplyCategory(k) end
            end
            refreshGlobalLighting()
            applyPostFx(STATE.POST_FX)
        end
    else
        if not STATE.MASTER then return end
        if value then reapplyCategory(key) else restoreCategory(key) end
    end
end

local function unloadAll()
    if not running and _G.BlackoutOptimizerUnloaded then return end
    running = false
    STATE.MASTER = false

    pcall(function()
        applyEngineLow(false)
        refreshGlobalLighting()
        applyPostFx(false)
        applyTerrain(false)
        for _, k in ipairs({"VFX","LIGHT","SHADOW","BILLBOARD","DECAL","SURFACE","CHAR_DETAIL","FAR_HIDE"}) do
            pcall(restoreCategory, k)
        end
    end)

    for i = 1, #connections do
        local conn = connections[i]
        if conn then pcall(function() conn:Disconnect() end) end
    end
    table.clear(connections)
    table.clear(pendingQueue)
    queueHead = 1
    table.clear(vfxList)
    table.clear(lightList)
    table.clear(shadowList)
    table.clear(billboardList)
    table.clear(decalList)
    table.clear(materialList)
    table.clear(geoList)
    table.clear(charList)
    table.clear(accList)
    table.clear(shirtList)
    table.clear(pantsList)

    if activeGui then
        pcall(function() activeGui:Destroy() end)
        activeGui = nil
    end

    _G.BlackoutOptimizerStop = nil
    _G.BlackoutOptimizerUnload = nil
    _G.BlackoutOptimizerUnloaded = true
end

local function buildGui()
    local parentGui
    pcall(function()
        if gethui then parentGui = gethui() end
    end)
    if not parentGui then
        pcall(function() parentGui = game:GetService("CoreGui") end)
    end
    if not parentGui then
        parentGui = LocalPlayer:WaitForChild("PlayerGui")
    end

    local gui = Instance.new("ScreenGui")
    gui.Name = "BlackoutOptGui_v7"
    gui.ResetOnSpawn = false
    gui.IgnoreGuiInset = false
    pcall(function()
        gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
    end)
    gui.DisplayOrder = 999999
    gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    gui.Parent = parentGui
    activeGui = gui

    local btn = Instance.new("TextButton")
    btn.Name = "FloatBtn"
    btn.Size = UDim2.new(0, 56, 0, 56)
    btn.Position = UDim2.new(1, -72, 0, 96)
    btn.BackgroundColor3 = Color3.fromRGB(35, 39, 55)
    btn.BackgroundTransparency = 0
    btn.BorderSizePixel = 0
    btn.Text = "⚡"
    btn.TextColor3 = Color3.fromRGB(255, 220, 80)
    btn.TextSize = 26
    btn.Font = Enum.Font.GothamBold
    btn.AutoButtonColor = true
    btn.ZIndex = 30
    btn.Parent = gui
    Instance.new("UICorner", btn).CornerRadius = UDim.new(1, 0)

    local btnStrokeOuter = Instance.new("UIStroke")
    btnStrokeOuter.Color = Color3.fromRGB(0, 0, 0)
    btnStrokeOuter.Thickness = 4
    btnStrokeOuter.Transparency = 0.2
    btnStrokeOuter.Parent = btn

    local btnStroke = Instance.new("UIStroke")
    btnStroke.Color = Color3.fromRGB(255, 220, 80)
    btnStroke.Thickness = 2
    btnStroke.Parent = btn

    local PANEL_W = 250
    local PANEL_H = 300

    local panel = Instance.new("Frame")
    panel.Name = "Panel"
    panel.Size = UDim2.new(0, PANEL_W, 0, PANEL_H)
    panel.BackgroundColor3 = Color3.fromRGB(26, 29, 42)
    panel.BackgroundTransparency = 0
    panel.BorderSizePixel = 0
    panel.Visible = false
    panel.ZIndex = 25
    panel.Parent = gui
    Instance.new("UICorner", panel).CornerRadius = UDim.new(0, 10)

    local panelBlack = Instance.new("UIStroke")
    panelBlack.Color = Color3.fromRGB(0, 0, 0)
    panelBlack.Thickness = 4
    panelBlack.Transparency = 0.15
    panelBlack.Parent = panel

    local panelStroke = Instance.new("UIStroke")
    panelStroke.Color = Color3.fromRGB(255, 220, 80)
    panelStroke.Thickness = 1.8
    panelStroke.Transparency = 0
    panelStroke.Parent = panel

    local pad = Instance.new("UIPadding", panel)
    pad.PaddingTop    = UDim.new(0, 6)
    pad.PaddingBottom = UDim.new(0, 6)
    pad.PaddingLeft   = UDim.new(0, 6)
    pad.PaddingRight  = UDim.new(0, 6)

    local rootLayout = Instance.new("UIListLayout", panel)
    rootLayout.SortOrder = Enum.SortOrder.LayoutOrder
    rootLayout.Padding = UDim.new(0, 4)

    local titleRow = Instance.new("Frame")
    titleRow.Size = UDim2.new(1, 0, 0, 22)
    titleRow.BackgroundTransparency = 1
    titleRow.LayoutOrder = 0
    titleRow.Parent = panel

    local title = Instance.new("TextLabel")
    title.Size = UDim2.new(1, -56, 1, 0)
    title.BackgroundTransparency = 1
    title.Text = "停电：重生 生存优化"
    title.TextColor3 = Color3.fromRGB(255, 220, 80)
    title.TextSize = 14
    title.Font = Enum.Font.GothamBold
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.Parent = titleRow

    local fpsLabel = Instance.new("TextLabel")
    fpsLabel.Size = UDim2.new(0, 56, 1, 0)
    fpsLabel.Position = UDim2.new(1, -56, 0, 0)
    fpsLabel.BackgroundTransparency = 1
    fpsLabel.Text = "FPS --"
    fpsLabel.TextColor3 = Color3.fromRGB(120, 255, 180)
    fpsLabel.TextSize = 11
    fpsLabel.Font = Enum.Font.GothamBold
    fpsLabel.TextXAlignment = Enum.TextXAlignment.Right
    fpsLabel.Parent = titleRow

    local function buildCell(order, key, label, parentObj, isMaster)
        local cell = Instance.new("TextButton")
        cell.Size = UDim2.new(1, 0, 1, 0)
        cell.BackgroundColor3 = isMaster and Color3.fromRGB(64, 72, 100) or Color3.fromRGB(52, 58, 82)
        cell.BackgroundTransparency = 0
        cell.BorderSizePixel = 0
        cell.AutoButtonColor = true
        cell.Text = ""
        cell.LayoutOrder = order
        cell.ZIndex = 26
        cell.Parent = parentObj
        Instance.new("UICorner", cell).CornerRadius = UDim.new(0, 5)

        local stroke = Instance.new("UIStroke")
        stroke.Color = Color3.fromRGB(130, 140, 180)
        stroke.Thickness = 1
        stroke.Transparency = 0.1
        stroke.Parent = cell

        local lbl = Instance.new("TextLabel")
        lbl.Size = UDim2.new(1, -34, 1, 0)
        lbl.Position = UDim2.new(0, 6, 0, 0)
        lbl.BackgroundTransparency = 1
        lbl.Text = label
        lbl.TextColor3 = Color3.fromRGB(255, 255, 255)
        lbl.TextSize = isMaster and 13 or 12
        lbl.Font = Enum.Font.GothamBold
        lbl.TextXAlignment = Enum.TextXAlignment.Left
        lbl.ZIndex = 27
        lbl.Parent = cell

        local ind = Instance.new("Frame")
        ind.Size = UDim2.new(0, 26, 0, 14)
        ind.Position = UDim2.new(1, -30, 0.5, -7)
        ind.BackgroundColor3 = STATE[key] and Color3.fromRGB(75, 220, 120) or Color3.fromRGB(210, 70, 70)
        ind.BorderSizePixel = 0
        ind.ZIndex = 27
        ind.Parent = cell
        Instance.new("UICorner", ind).CornerRadius = UDim.new(1, 0)

        local knob = Instance.new("Frame")
        knob.Size = UDim2.new(0, 10, 0, 10)
        knob.Position = STATE[key] and UDim2.new(1, -12, 0.5, -5) or UDim2.new(0, 2, 0.5, -5)
        knob.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
        knob.BorderSizePixel = 0
        knob.ZIndex = 28
        knob.Parent = ind
        Instance.new("UICorner", knob).CornerRadius = UDim.new(1, 0)

        cell.Activated:Connect(function()
            local newVal = not STATE[key]
            setToggle(key, newVal)
            ind.BackgroundColor3 = newVal and Color3.fromRGB(75, 220, 120) or Color3.fromRGB(210, 70, 70)
            knob.Position = newVal and UDim2.new(1, -12, 0.5, -5) or UDim2.new(0, 2, 0.5, -5)
        end)

        return cell
    end

    local masterWrap = Instance.new("Frame")
    masterWrap.Size = UDim2.new(1, 0, 0, 26)
    masterWrap.BackgroundTransparency = 1
    masterWrap.LayoutOrder = 1
    masterWrap.Parent = panel
    buildCell(1, "MASTER", "总开关", masterWrap, true)

    local subGrid = Instance.new("Frame")
    subGrid.Size = UDim2.new(1, 0, 0, 199)
    subGrid.BackgroundTransparency = 1
    subGrid.LayoutOrder = 2
    subGrid.Parent = panel

    local subLayout = Instance.new("UIGridLayout", subGrid)
    subLayout.CellSize = UDim2.new(0.5, -3, 0, 25)
    subLayout.CellPadding = UDim2.new(0, 6, 0, 4)
    subLayout.SortOrder = Enum.SortOrder.LayoutOrder
    subLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center

    for i, t in ipairs(TOGGLE_LABELS) do
        buildCell(i, t.key, t.label, subGrid, false)
    end

    local unloadBtn = Instance.new("TextButton")
    unloadBtn.Name = "UnloadBtn"
    unloadBtn.Size = UDim2.new(1, 0, 0, 26)
    unloadBtn.BackgroundColor3 = Color3.fromRGB(140, 45, 55)
    unloadBtn.BackgroundTransparency = 0
    unloadBtn.BorderSizePixel = 0
    unloadBtn.AutoButtonColor = true
    unloadBtn.Text = "卸载脚本 / 完全恢复"
    unloadBtn.TextColor3 = Color3.fromRGB(255, 240, 240)
    unloadBtn.TextSize = 12
    unloadBtn.Font = Enum.Font.GothamBold
    unloadBtn.LayoutOrder = 3
    unloadBtn.ZIndex = 26
    unloadBtn.Parent = panel
    Instance.new("UICorner", unloadBtn).CornerRadius = UDim.new(0, 5)

    local unloadStroke = Instance.new("UIStroke")
    unloadStroke.Color = Color3.fromRGB(255, 130, 130)
    unloadStroke.Thickness = 1.2
    unloadStroke.Transparency = 0.1
    unloadStroke.Parent = unloadBtn

    unloadBtn.Activated:Connect(unloadAll)

    local dragging, dragInput, dragStart, startBtnPos = false, nil, nil, nil

    local function getViewport()
        local cam = Workspace.CurrentCamera
        return cam and cam.ViewportSize or Vector2.new(900, 420)
    end

    local function getSafeInset()
        local top = 0
        pcall(function()
            local a = GuiService:GetGuiInset()
            top = a.Y
        end)
        return top
    end

    local function repositionPanel()
        if not panel.Visible then return end
        local view = getViewport()
        local insetTop = getSafeInset()
        local absX = btn.AbsolutePosition.X
        local absY = btn.AbsolutePosition.Y
        local px = absX - PANEL_W - 10
        if px < 8 then
            px = math.clamp(absX + 62, 8, math.max(8, view.X - PANEL_W - 8))
        end
        local py = math.clamp(absY, insetTop + 8, math.max(insetTop + 8, view.Y - PANEL_H - 8))
        panel.Position = UDim2.new(0, px, 0, py)
    end

    btn.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.Touch
           or input.UserInputType == Enum.UserInputType.MouseButton1 then
            dragging = true
            dragStart = input.Position
            startBtnPos = btn.AbsolutePosition
            local conn
            conn = input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End
                   or input.UserInputState == Enum.UserInputState.Cancel then
                    dragging = false
                    if conn then conn:Disconnect() end
                    local moved = math.abs(input.Position.X - dragStart.X)
                                + math.abs(input.Position.Y - dragStart.Y)
                    if moved < 16 then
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

    table.insert(connections, UIS.InputChanged:Connect(function(input)
        if dragging and input == dragInput then
            local delta = input.Position - dragStart
            local view = getViewport()
            local insetTop = getSafeInset()
            local nx = math.clamp(startBtnPos.X + delta.X, 8, math.max(8, view.X - 64))
            local ny = math.clamp(startBtnPos.Y + delta.Y, insetTop + 8, math.max(insetTop + 8, view.Y - 64))
            btn.Position = UDim2.new(0, nx, 0, ny)
            repositionPanel()
        end
    end))

    local fpsAcc, fpsFrames = 0, 0
    table.insert(connections, RunService.RenderStepped:Connect(function(dt)
        fpsAcc += dt
        fpsFrames += 1
        if fpsAcc >= 1.0 then
            local fps = math.floor(fpsFrames / fpsAcc + 0.5)
            fpsLabel.Text = "FPS " .. fps
            fpsAcc = 0
            fpsFrames = 0
        end
    end))

    return gui
end

local function onDescendantAdded(inst)
    if typeof(inst) ~= "Instance" then return end
    local c = inst.ClassName
    if type(c) ~= "string" then return end

    if INSTANT_VFX_TYPES[c] then
        if isProtected(inst) or registered[inst] then return end
        registered[inst] = true
        recordAndDisableVfx(inst)
        table.insert(vfxList, inst)
        return
    end

    if LIGHT_TYPES[c] then
        if isProtected(inst) or registered[inst] then return end
        registered[inst] = true
        recordAndDisableLight(inst)
        table.insert(lightList, inst)
        return
    end

    if #pendingQueue - queueHead + 1 < 1800 then
        table.insert(pendingQueue, inst)
    end
end

local function init()
    snapshotLighting()
    snapshotEngine()

    applyEngineLow(STATE.MASTER and STATE.ENGINE_LOW)
    refreshGlobalLighting()
    applyPostFx(STATE.MASTER and STATE.POST_FX)
    applyTerrain(STATE.MASTER and STATE.TERRAIN)

    chunkedScan(Workspace)
    chunkedScan(Lighting)

    Camera = Workspace.CurrentCamera
    if Camera then
        local p = Camera.CFrame.Position
        local cx, cy, cz = p.X, p.Y, p.Z
        for _, t in ipairs(cullTasks) do
            local list, handler, stateKey = t[1], t[3], t[4]
            if STATE[stateKey] then
                for i = 1, #list do
                    local inst = list[i]
                    if inst and inst.Parent then
                        pcall(handler, inst, cx, cy, cz)
                    end
                end
            end
            cullCursors[t[2]] = 1
        end
    end

    table.insert(connections, Workspace.DescendantAdded:Connect(onDescendantAdded))

    table.insert(connections, RunService.Heartbeat:Connect(function()
        processQueue()
        stepCull()
    end))

    table.insert(connections, LocalPlayer.CharacterAdded:Connect(function()
        Camera = Workspace.CurrentCamera
    end))

    buildGui()

    _G.BlackoutOptimizerUnloaded = false
    _G.BlackoutOptimizerUnload = unloadAll
    _G.BlackoutOptimizerStop = unloadAll
end

init()
