--!nocheck
--[[
    Nova ESP — Cold War (Player ESP only, stripped + hardened)
    Adapted by RYX
    PlaceId 13687899540

    Kept: boxes, skeleton, health bar, name/team/class/distance/weapon/stance text,
          tracers, chams, visibility check, distance/team filters.

    Removed: silent aim, ClientFire hook, recoil & sway hooks, ballistics trails,
             impact markers, ballistic preview, ShotDebug hook, all vehicle hooks,
             vehicle ESP, Lighting/Camera/character visuals.

    Hardening: UI parented to gethui (on Real this is RobloxGui, unreachable from
    game scripts), every instance we own is randomly named, WindUI's own ScreenGui
    is relocated and renamed, and protect_gui is attempted on all of it.

    Hardening pass 2:
      - PlayerGui fallback no longer appends a sibling ScreenGui. If no protected
        container is available we nest inside the best existing game ScreenGui
        (non-clipping preferred) and re-host if it dies, so the child count of
        PlayerGui never changes.
      - WindUI relocation is signal-driven instead of a 0.1s poll, so the root is
        renamed in the same frame it is parented.

    Everything here is read-only: no module requires, no writes outside the overlay.
]]

local cloneref = cloneref or clonereference or function(inst) return inst end

local Players = cloneref(game:GetService("Players"))
local Workspace = cloneref(game:GetService("Workspace"))
local RunService = cloneref(game:GetService("RunService"))
local Teams = cloneref(game:GetService("Teams"))
local UserInputService = cloneref(game:GetService("UserInputService"))
local HttpService = cloneref(game:GetService("HttpService"))
local CoreGui = cloneref(game:GetService("CoreGui"))

local LocalPlayer = Players.LocalPlayer
local HasLiveState = type(STATE) == "table" and type(STATE.onCleanup) == "function"

local Unloaded = false
local Connections = {}
local EspGui = nil
local ChamsFolder = nil
local Window = nil
local WindRoot = nil
local VisualState = {
    MenuModalBtn = nil,
    MenuWasOpen = false,
    SavedMouseBehavior = nil,
    SavedMouseIconEnabled = nil,
}

local function registerCleanup(fn)
    if HasLiveState then
        STATE.onCleanup(fn)
    end
end

local function connectSignal(signal, fn)
    if HasLiveState and type(STATE.connect) == "function" then
        return STATE.connect(signal, fn)
    end
    local conn = signal:Connect(fn)
    table.insert(Connections, conn)
    return conn
end

local function isAlive()
    if Unloaded then
        return false
    end
    if HasLiveState and type(STATE.alive) == "function" then
        return STATE.alive()
    end
    return true
end

local function runFullCleanup()
    if Unloaded then
        return
    end
    Unloaded = true

    for i = #Connections, 1, -1 do
        local c = Connections[i]
        Connections[i] = nil
        pcall(function() c:Disconnect() end)
    end

    if EspGui then
        pcall(function() EspGui:Destroy() end)
        EspGui = nil
    end
    if ChamsFolder then
        pcall(function() ChamsFolder:Destroy() end)
        ChamsFolder = nil
    end
    if Window then
        pcall(function() Window:Destroy() end)
        Window = nil
    end

    if type(getgenv) == "function" then
        getgenv().__GF_ESP_STATS = nil
        if getgenv().__GF_ESP_CLEANUP == runFullCleanup then
            getgenv().__GF_ESP_CLEANUP = nil
        end
    end
end

if type(getgenv) == "function" then
    if type(getgenv().__GF_ESP_CLEANUP) == "function" then
        pcall(getgenv().__GF_ESP_CLEANUP)
    end
    getgenv().__GF_ESP_CLEANUP = runFullCleanup
end

registerCleanup(runFullCleanup)

local ConfigPath = "Nova_ESP_Config.json"
local LegacyConfigPath = "GuerraFria_ESP_Config.json"
local Config = {
    Enabled = true,
    ShowEnemies = true,
    ShowAllies = false,
    ShowNeutral = false,
    IgnoreUnconscious = false,
    UseVisibilityCheck = false,
    MaxDistance = 1200,
    DistanceUnit = "Meters",

    ColorMode = "Enemy / Ally",
    HighlightUnconsciousColor = true,
    EnemyVisibleColor = Color3.fromRGB(255, 65, 65),
    EnemyOccludedColor = Color3.fromRGB(255, 165, 40),
    AllyColor = Color3.fromRGB(65, 175, 255),
    NeutralColor = Color3.fromRGB(220, 220, 220),
    UnconsciousColor = Color3.fromRGB(255, 220, 50),

    BoxMode = "Corners",
    BoxThickness = 2,
    BoxTransparency = 1,
    BoxOutline = true,
    BoxFill = false,
    BoxFillTransparency = 0.2,
    BoxUseCustomColor = false,
    BoxCustomColor = Color3.fromRGB(255, 255, 255),

    SkeletonEnabled = true,
    SkeletonThickness = 1.5,
    SkeletonTransparency = 1,
    SkeletonUseCustomColor = false,
    SkeletonCustomColor = Color3.fromRGB(255, 255, 255),

    HealthBarEnabled = true,
    HealthMode = "Torso",
    HealthBarWidth = 3,
    HealthTextEnabled = true,
    ShockBarEnabled = false,
    HealthFullColor = Color3.fromRGB(80, 235, 110),
    HealthMidColor = Color3.fromRGB(255, 200, 40),
    HealthLowColor = Color3.fromRGB(255, 55, 55),
    ShockColor = Color3.fromRGB(70, 200, 255),

    NameEnabled = true,
    TeamTagEnabled = true,
    UseDisplayName = false,
    DistanceEnabled = true,
    WeaponEnabled = true,
    ClassEnabled = true,
    StanceEnabled = true,
    TextSize = 13,
    TextFont = "Code",
    TextOutline = true,
    TextTransparency = 1,
    TextUseCustomColor = false,
    TextCustomColor = Color3.fromRGB(255, 255, 255),

    TracerEnabled = false,
    TracerOrigin = "Bottom",
    TracerTarget = "Feet",
    TracerThickness = 1.2,
    TracerTransparency = 0.85,
    TracerUseCustomColor = false,
    TracerCustomColor = Color3.fromRGB(255, 80, 80),

    ChamsEnabled = false,
    ChamsDepthMode = "AlwaysOnTop",
    ChamsFillTransparency = 0.65,
    ChamsOutlineTransparency = 0.15,
    ChamsUseCustomColor = false,
    ChamsFillColor = Color3.fromRGB(255, 65, 65),
    ChamsOutlineColor = Color3.fromRGB(255, 255, 255),

    PreviewEnabled = true,

    MenuKey = "Insert",
}

-- Snapshot of factory defaults, used by the Reset button.
local Defaults = {}
for k, v in pairs(Config) do
    if typeof(v) == "Color3" then
        Defaults[k] = { __c = true, v.R, v.G, v.B }
    else
        Defaults[k] = v
    end
end

local FontMap = {
    Code = Enum.Font.Code,
    Gotham = Enum.Font.GothamMedium,
    SourceSans = Enum.Font.SourceSansBold,
    RobotoMono = Enum.Font.RobotoMono,
}

local WidgetRegistry = {}

local function registerWidget(key, kind, obj)
    WidgetRegistry[key] = { kind = kind, obj = obj }
end

local function tableToColor(t, fallback)
    if type(t) == "table" and type(t.r) == "number" and type(t.g) == "number" and type(t.b) == "number" then
        return Color3.fromRGB(t.r, t.g, t.b)
    end
    return fallback
end

local function serializeConfig()
    local out = {}
    for k, v in pairs(Config) do
        if typeof(v) == "Color3" then
            out[k] = { __color3 = true, r = math.round(v.R * 255), g = math.round(v.G * 255), b = math.round(v.B * 255) }
        else
            out[k] = v
        end
    end
    return HttpService:JSONEncode(out)
end

local function pushConfigToWidgets()
    for k, entry in pairs(WidgetRegistry) do
        local val = Config[k]
        if val ~= nil and entry.obj then
            pcall(function()
                if entry.kind == "Toggle" or entry.kind == "Slider" then
                    entry.obj:Set(val)
                elseif entry.kind == "Dropdown" then
                    entry.obj:Select(val)
                elseif entry.kind == "Colorpicker" then
                    entry.obj:Set(val)
                elseif entry.kind == "Keybind" then
                    entry.obj:Set(val)
                end
            end)
        end
    end
    if Window and Config.MenuKey and Enum.KeyCode[Config.MenuKey] then
        pcall(function() Window:SetToggleKey(Enum.KeyCode[Config.MenuKey]) end)
    end
end

local function applyConfigFromJson(raw)
    local ok, decoded = pcall(function() return HttpService:JSONDecode(raw) end)
    if not ok or type(decoded) ~= "table" then
        return false, "Invalid JSON"
    end
    for k, v in pairs(decoded) do
        if Config[k] ~= nil then
            if type(v) == "table" and v.__color3 then
                Config[k] = tableToColor(v, Config[k])
            elseif typeof(Config[k]) == typeof(v) then
                Config[k] = v
            end
        end
    end
    pushConfigToWidgets()
    return true
end

local function resetToDefaults()
    for k, v in pairs(Defaults) do
        if type(v) == "table" and v.__c then
            Config[k] = Color3.new(v[1], v[2], v[3])
        else
            Config[k] = v
        end
    end
    pushConfigToWidgets()
    WindUI:Notify({ Title = "Nova ESP", Content = "Reset to defaults", Duration = 2 })
end

-- ==========================================================
-- PROTECTED UI PARENT + NAME MASKING
-- ==========================================================
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

local NAMECHARS = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
local function randomName(len)
    len = len or math.random(7, 12)
    local out = {}
    for i = 1, len do
        local idx = math.random(1, #NAMECHARS)
        out[i] = NAMECHARS:sub(idx, idx)
    end
    return table.concat(out)
end

local function protectGui(inst)
    if not inst then
        return
    end
    pcall(function()
        if type(protect_gui) == "function" then
            protect_gui(inst)
        end
    end)
    pcall(function()
        if type(syn) == "table" and type(syn.protect_gui) == "function" then
            syn.protect_gui(inst)
        end
    end)
end

-- Every ScreenGui we create or adopt. Used to keep the host scorer from
-- picking our own containers as a parent.
local OwnedGuis = {}

local function isOwnedGui(inst)
    return inst ~= nil and OwnedGuis[inst] == true
end

-- Host bookkeeping. Host.Instance is the container our overlay actually lives
-- in. PlayerGui is only ever used as a last resort, and even then we keep
-- trying to upgrade off it.
local Host = {
    Instance = nil,
    Conns = {},
}

local HostWaitConns = {}

local function isHostUsable()
    return Host.Instance ~= nil and Host.Instance.Parent ~= nil and Host.Instance ~= PlayerGui
end

local function clearHostConns()
    for i = #Host.Conns, 1, -1 do
        pcall(function() Host.Conns[i]:Disconnect() end)
        Host.Conns[i] = nil
    end
end

local function clearHostWaitConns()
    for i = #HostWaitConns, 1, -1 do
        pcall(function() HostWaitConns[i]:Disconnect() end)
        HostWaitConns[i] = nil
    end
end

local acquireHost

local function bindHost(host)
    if Host.Instance == host and host.Parent then
        return
    end
    clearHostConns()
    Host.Instance = host

    if EspGui then
        EspGui.Parent = host
    end
    if ChamsFolder then
        ChamsFolder.Parent = host
    end
    if WindRoot and WindRoot.Parent ~= host and host ~= PlayerGui then
        pcall(function() WindRoot.Parent = host end)
    end

    if host ~= PlayerGui then
        -- Host can die on respawn / map change. Fall back to re-picking.
        table.insert(Host.Conns, host.AncestryChanged:Connect(function(_, parent)
            if not parent and Host.Instance == host then
                Host.Instance = nil
                task.defer(acquireHost)
            end
        end))
    end
end

-- Prefer hosts that will not clip us, then high display order, then busy trees.
local function scoreHost(sg)
    if not sg.Parent or sg == EspGui or isOwnedGui(sg) then
        return -1
    end
    if not sg.Enabled then
        return -1
    end
    local score = 0
    if not sg.ClipsDescendants then
        score = score + 1000
    end
    score = score + math.clamp(sg.DisplayOrder, -100, 400)
    local okN, n = pcall(function() return #(sg:GetDescendants()) end)
    if okN then
        score = score + math.min(n, 400)
    end
    local okS, sz = pcall(function() return sg.AbsoluteSize end)
    if okS and sz and (sz.X * sz.Y) > 200000 then
        score = score + 150
    end
    return score
end

local function findBestHost()
    local best, bestScore = nil, -1
    local ok, kids = pcall(function() return PlayerGui:GetChildren() end)
    if not ok then
        return nil
    end
    for _, sg in ipairs(kids) do
        if sg:IsA("ScreenGui") then
            local s = scoreHost(sg)
            if s > bestScore then
                best, bestScore = sg, s
            end
        elseif sg:IsA("Folder") then
            local ok2, sub = pcall(function() return sg:GetChildren() end)
            if ok2 then
                for _, s2 in ipairs(sub) do
                    if s2:IsA("ScreenGui") then
                        local s = scoreHost(s2)
                        if s > bestScore then
                            best, bestScore = s2, s
                        end
                    end
                end
            end
        end
    end
    return best
end

acquireHost = function()
    if isHostUsable() then
        return
    end
    local host = findBestHost()
    if host then
        bindHost(host)
        return
    end
    if #HostWaitConns > 0 then
        return
    end

    local deadline = os.clock() + 20
    local function attempt()
        if isHostUsable() then
            clearHostWaitConns()
            return
        end
        local h = findBestHost()
        if h then
            clearHostWaitConns()
            bindHost(h)
            return
        end
        if os.clock() > deadline then
            clearHostWaitConns()
            if not isHostUsable() then
                bindHost(PlayerGui)
            end
        end
    end

    table.insert(HostWaitConns, PlayerGui.ChildAdded:Connect(function()
        task.defer(attempt)
    end))
    table.insert(HostWaitConns, PlayerGui.DescendantAdded:Connect(function()
        task.defer(attempt)
    end))
end

local UiParent = nil

do
    local resolved = nil
    if type(gethui) == "function" then
        local ok, ui = pcall(gethui)
        if ok and ui and ui.Parent then
            resolved = ui
        end
    end
    if not resolved then
        local ok, cg = pcall(function() return CoreGui end)
        if ok and cg and cg.Parent then
            resolved = cg
        end
    end
    if resolved then
        UiParent = resolved
    else
        -- No protected container: nest inside an existing game ScreenGui so
        -- PlayerGui:GetChildren() keeps its original length.
        UiParent = findBestHost()
    end
end

EspGui = Instance.new("ScreenGui")
EspGui.Name = randomName()
EspGui.IgnoreGuiInset = true
EspGui.ResetOnSpawn = false
EspGui.DisplayOrder = (UiParent and UiParent ~= PlayerGui) and 1000 or 0
EspGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
OwnedGuis[EspGui] = true

ChamsFolder = Instance.new("Folder")
ChamsFolder.Name = randomName()
OwnedGuis[ChamsFolder] = true

if UiParent then
    bindHost(UiParent)
else
    bindHost(PlayerGui)
end
if not isHostUsable() then
    acquireHost()
end

protectGui(EspGui)
protectGui(ChamsFolder)

-- ==========================================================
-- WINDUI ROOT ADOPTION (signal driven, no polling window)
-- ==========================================================
local WindState = {
    Seen = {},
    Conns = {},
    ArmedUntil = 0,
}

local function looksLikeWindUi(inst)
    if type(inst.Name) ~= "string" then
        return false
    end
    return string.find(string.lower(inst.Name), "windui", 1, true) ~= nil
end

local function adoptWindRoot(inst)
    if not inst or not inst:IsA("ScreenGui") then
        return
    end
    if isOwnedGui(inst) or WindState.Seen[inst] then
        return
    end
    if not looksLikeWindUi(inst) then
        -- Blind window: only accept unnamed strangers briefly, and only if the
        -- tree is small enough to not be a game HUD.
        if os.clock() > WindState.ArmedUntil then
            return
        end
        local ok, desc = pcall(function() return #(inst:GetDescendants()) end)
        if ok and desc > 60 then
            return
        end
    end

    WindState.Seen[inst] = true
    OwnedGuis[inst] = true

    -- Rename first, synchronously, before anything else touches it.
    pcall(function() inst.Name = randomName() end)
    protectGui(inst)

    if not WindRoot or not WindRoot.Parent then
        WindRoot = inst
    end

    if isHostUsable() and inst.Parent ~= Host.Instance then
        pcall(function() inst.Parent = Host.Instance end)
    end
end

local function windWatcher(inst)
    if inst and inst:IsA("ScreenGui") then
        adoptWindRoot(inst)
    end
end

local function installWindWatchers()
    for _, container in ipairs({ PlayerGui, CoreGui }) do
        if container then
            local ok1, c1 = pcall(function() return container.ChildAdded:Connect(windWatcher) end)
            if ok1 and c1 then
                table.insert(WindState.Conns, c1)
            end
            local ok2, c2 = pcall(function() return container.DescendantAdded:Connect(windWatcher) end)
            if ok2 and c2 then
                table.insert(WindState.Conns, c2)
            end
        end
    end
end

local function armWindWindow(seconds)
    WindState.ArmedUntil = os.clock() + (seconds or 10)
end

local function stopWindWatchers()
    for i = #WindState.Conns, 1, -1 do
        pcall(function() WindState.Conns[i]:Disconnect() end)
        WindState.Conns[i] = nil
    end
end

installWindWatchers()

-- Safety net: catches a root parented somewhere the signals above did not
-- cover, and retires the watchers once things settle.
task.spawn(function()
    local deadline = os.clock() + 8
    while os.clock() < deadline do
        if WindRoot and WindRoot.Parent then
            break
        end
        for _, container in ipairs({ PlayerGui, CoreGui }) do
            if container then
                local ok, kids = pcall(function() return container:GetChildren() end)
                if ok then
                    for _, inst in ipairs(kids) do
                        if inst:IsA("ScreenGui") and looksLikeWindUi(inst) then
                            adoptWindRoot(inst)
                        end
                    end
                end
            end
        end
        RunService.Heartbeat:Wait()
    end
    task.wait(1)
    stopWindWatchers()
end)

-- Helpers de criacao de GUI
local function newLineFrame(parent, zindex)
    local f = Instance.new("Frame")
    f.AnchorPoint = Vector2.new(0.5, 0.5)
    f.BorderSizePixel = 0
    f.Visible = false
    f.ZIndex = zindex or 2
    f.Parent = parent
    return f
end

local function newRectFrame(parent, zindex)
    local f = Instance.new("Frame")
    f.BorderSizePixel = 0
    f.Visible = false
    f.ZIndex = zindex or 2
    f.Parent = parent
    return f
end

local function newTextLabel(parent, zindex)
    local t = Instance.new("TextLabel")
    t.BackgroundTransparency = 1
    t.AnchorPoint = Vector2.new(0.5, 0)
    t.Size = UDim2.fromOffset(280, 22)
    t.TextColor3 = Color3.new(1, 1, 1)
    t.TextStrokeColor3 = Color3.new(0, 0, 0)
    t.TextStrokeTransparency = 0
    t.TextXAlignment = Enum.TextXAlignment.Center
    t.TextYAlignment = Enum.TextYAlignment.Top
    t.Visible = false
    t.ZIndex = zindex or 3
    t.Parent = parent
    return t
end

local function drawLine2D(frame, p1, p2, color, thickness, opacity)
    local dx = p2.X - p1.X
    local dy = p2.Y - p1.Y
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 0.5 then
        frame.Visible = false
        return
    end
    frame.Position = UDim2.fromOffset((p1.X + p2.X) * 0.5, (p1.Y + p2.Y) * 0.5)
    frame.Size = UDim2.fromOffset(len, math.max(thickness, 1))
    frame.Rotation = math.deg(math.atan2(dy, dx))
    frame.BackgroundColor3 = color
    frame.BackgroundTransparency = 1 - math.clamp(opacity, 0, 1)
    frame.Visible = true
end

local function clipAndProjectSegment(camera, p0, p1)
    local camCF = camera.CFrame
    local invCF = camCF:Inverse()
    local c0 = invCF * p0
    local c1 = invCF * p1
    local nearZ = -0.25

    if c0.Z > nearZ and c1.Z > nearZ then
        return nil, nil
    end

    if c0.Z > nearZ then
        local t = (nearZ - c0.Z) / (c1.Z - c0.Z)
        c0 = c0:Lerp(c1, t)
        p0 = camCF * c0
    elseif c1.Z > nearZ then
        local t = (nearZ - c1.Z) / (c0.Z - c1.Z)
        c1 = c1:Lerp(c0, t)
        p1 = camCF * c1
    end

    local v0 = camera:WorldToViewportPoint(p0)
    local v1 = camera:WorldToViewportPoint(p1)
    if v0.Z <= 0 or v1.Z <= 0 then
        return nil, nil
    end
    return Vector2.new(v0.X, v0.Y), Vector2.new(v1.X, v1.Y)
end

local LIMB_NAMES = { "Head", "Torso", "Left Arm", "Right Arm", "Left Leg", "Right Leg" }
local SKELETON_CONNS_COUNT = 8
local BOX_CORNER_LINES = 8
local BOX_3D_EDGES_COUNT = 12
local BOX_3D_EDGE_PAIRS = {
    { 1, 2 }, { 2, 3 }, { 3, 4 }, { 4, 1 },
    { 5, 6 }, { 6, 7 }, { 7, 8 }, { 8, 5 },
    { 1, 5 }, { 2, 6 }, { 3, 7 }, { 4, 8 },
}
local MAX_ACTIVE_CHAMS = 28

local PlayerCache = {}

local VisRayParams = RaycastParams.new()
VisRayParams.FilterType = Enum.RaycastFilterType.Exclude
VisRayParams.IgnoreWater = true

local TEAM_RAY_GROUPS = { NATO = "RayNATO", PACT = "RayPACT" }

local function resolveTeamRayGroup(teamName)
    return TEAM_RAY_GROUPS[teamName] or "RayNeutral"
end

local function isFiniteNum(n)
    return type(n) == "number" and n == n and math.abs(n) < 1e9
end

local function isFiniteVec3(v)
    return typeof(v) == "Vector3" and isFiniteNum(v.X) and isFiniteNum(v.Y) and isFiniteNum(v.Z)
end

local function resolvePlayerForCharacter(model)
    local plr = Players:FindFirstChild(model.Name)
    if plr and plr:IsA("Player") then
        return plr
    end
    local ok, found = pcall(Players.GetPlayerFromCharacter, Players, model)
    if ok and found then
        return found
    end
    return nil
end

local function refreshCharacterParts(entry)
    local model = entry.Model
    entry.Head = model:FindFirstChild("Head")
    entry.Torso = model:FindFirstChild("Torso")
    entry.LeftArm = model:FindFirstChild("Left Arm")
    entry.RightArm = model:FindFirstChild("Right Arm")
    entry.LeftLeg = model:FindFirstChild("Left Leg")
    entry.RightLeg = model:FindFirstChild("Right Leg")
    entry.RootPart = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
    entry.Humanoid = model:FindFirstChildOfClass("Humanoid")

    local cv = model:FindFirstChild("CharacterValues")
    entry.CharacterValues = cv
    if cv then
        entry.Unconscious = cv:FindFirstChild("Unconscious")
        entry.Shock = cv:FindFirstChild("Shock")
        entry.Stance = cv:FindFirstChild("Stance")
        entry.ClassType = cv:FindFirstChild("ClassType")
    else
        entry.Unconscious = nil
        entry.Shock = nil
        entry.Stance = nil
        entry.ClassType = nil
    end

    entry.Limbs = {
        Head = entry.Head,
        Torso = entry.Torso,
        ["Left Arm"] = entry.LeftArm,
        ["Right Arm"] = entry.RightArm,
        ["Left Leg"] = entry.LeftLeg,
        ["Right Leg"] = entry.RightLeg,
    }

    entry.LimbHealth = {}
    for _, name in ipairs(LIMB_NAMES) do
        local part = entry.Limbs[name]
        local h = part and part:FindFirstChild("Health")
        if h and h:IsA("NumberValue") then
            entry.LimbHealth[name] = h
        end
    end

    local tool = model:FindFirstChildWhichIsA("Tool")
    entry.WeaponName = tool and tool.Name or nil
end

local function isEntryDead(entry)
    local model = entry and entry.Model
    if not model or not model.Parent or not model:IsDescendantOf(Workspace) then
        return true
    end
    if model:GetAttribute("CorpseId") ~= nil or model:GetAttribute("Dead") == true or model:GetAttribute("CorpseTeam") ~= nil then
        return true
    end
    if model.Name:sub(-7) == "_Corpse" then
        return true
    end
    local hum = entry.Humanoid
    if hum then
        if hum.Health <= 0 or hum:GetState() == Enum.HumanoidStateType.Dead then
            return true
        end
    end
    local hh = entry.LimbHealth and entry.LimbHealth.Head
    if hh and hh.Value <= 0 then
        return true
    end
    local th = entry.LimbHealth and entry.LimbHealth.Torso
    if th and th.Value <= 0 then
        return true
    end
    return false
end

local function getCharacterHealth(entry)
    if isEntryDead(entry) then
        local hum = entry and entry.Humanoid
        local maxH = (hum and hum.MaxHealth > 0) and hum.MaxHealth or 150
        return 0, maxH
    end
    local mode = Config.HealthMode
    if mode == "Torso" then
        local h = entry.LimbHealth.Torso
        if h then
            local maxH = h:GetAttribute("MaxHealth") or 150
            return math.clamp(h.Value, 0, maxH), maxH
        end
    elseif mode == "Vital (Head+Torso)" then
        local hh = entry.LimbHealth.Head
        local th = entry.LimbHealth.Torso
        if hh and th then
            local hMax = hh:GetAttribute("MaxHealth") or 50
            local tMax = th:GetAttribute("MaxHealth") or 150
            if hh.Value <= 0 or th.Value <= 0 then
                return 0, hMax + tMax
            end
            return math.clamp(hh.Value + th.Value, 0, hMax + tMax), hMax + tMax
        end
    elseif mode == "Limbs Total" then
        local cur, maxSum, any = 0, 0, false
        for _, name in ipairs(LIMB_NAMES) do
            local h = entry.LimbHealth[name]
            if h then
                any = true
                local m = h:GetAttribute("MaxHealth") or 100
                cur += math.clamp(h.Value, 0, m)
                maxSum += m
            end
        end
        if any and maxSum > 0 then
            return cur, maxSum
        end
    end

    local th = entry.LimbHealth.Torso
    if th then
        local maxH = th:GetAttribute("MaxHealth") or 150
        return math.clamp(th.Value, 0, maxH), maxH
    end
    local hum = entry.Humanoid
    if hum and hum.MaxHealth > 0 then
        return math.clamp(hum.Health, 0, hum.MaxHealth), hum.MaxHealth
    end
    return 100, 100
end

local function getEquippedWeaponLabel(entry)
    if entry.WeaponName and entry.WeaponName ~= "" then
        return entry.WeaponName
    end
    local bodyGuns = entry.Model:GetAttribute("BodyGuns")
    if type(bodyGuns) == "string" and bodyGuns ~= "" then
        local first = bodyGuns:match("^([^:]+)")
        return first or bodyGuns
    end
    return "Unarmed"
end

local function createPlayerVisuals()
    local container = Instance.new("Folder")
    container.Name = randomName(5)
    container.Parent = EspGui

    local v = { Container = container }

    v.BoxOutlineFrame = newRectFrame(container, 1)
    v.BoxOutlineFrame.BackgroundTransparency = 1
    v.BoxOutlineStroke = Instance.new("UIStroke")
    v.BoxOutlineStroke.Color = Color3.new(0, 0, 0)
    v.BoxOutlineStroke.Thickness = 3
    v.BoxOutlineStroke.Parent = v.BoxOutlineFrame

    v.BoxFrame = newRectFrame(container, 2)
    v.BoxFrame.BackgroundTransparency = 1
    v.BoxStroke = Instance.new("UIStroke")
    v.BoxStroke.Color = Color3.new(1, 0, 0)
    v.BoxStroke.Thickness = 1.5
    v.BoxStroke.Parent = v.BoxFrame

    v.CornerOutlines = {}
    v.Corners = {}
    for i = 1, BOX_CORNER_LINES do
        v.CornerOutlines[i] = newLineFrame(container, 1)
        v.Corners[i] = newLineFrame(container, 2)
    end

    v.Box3DLines = {}
    for i = 1, BOX_3D_EDGES_COUNT do
        v.Box3DLines[i] = newLineFrame(container, 2)
    end

    v.Skeleton = {}
    for i = 1, SKELETON_CONNS_COUNT do
        v.Skeleton[i] = newLineFrame(container, 2)
    end

    v.HealthBg = newRectFrame(container, 1)
    v.HealthBg.BackgroundColor3 = Color3.fromRGB(12, 12, 12)
    v.HealthBg.BackgroundTransparency = 0.15

    v.HealthBar = newRectFrame(container, 2)
    v.ShockBar = newRectFrame(container, 2)
    v.HealthText = newTextLabel(container, 3)

    v.TopText = newTextLabel(container, 3)
    v.BottomText = newTextLabel(container, 3)

    v.Tracer = newLineFrame(container, 1)

    v.Highlight = Instance.new("Highlight")
    v.Highlight.Name = randomName(4)
    v.Highlight.Enabled = false
    v.Highlight.Parent = ChamsFolder

    return v
end

local function hidePlayerVisuals(v)
    v.BoxOutlineFrame.Visible = false
    v.BoxFrame.Visible = false
    for i = 1, BOX_CORNER_LINES do
        v.CornerOutlines[i].Visible = false
        v.Corners[i].Visible = false
    end
    for i = 1, BOX_3D_EDGES_COUNT do
        v.Box3DLines[i].Visible = false
    end
    for i = 1, SKELETON_CONNS_COUNT do
        v.Skeleton[i].Visible = false
    end
    v.HealthBg.Visible = false
    v.HealthBar.Visible = false
    v.ShockBar.Visible = false
    v.HealthText.Visible = false
    v.TopText.Visible = false
    v.BottomText.Visible = false
    v.Tracer.Visible = false
    if v.Highlight.Enabled then
        v.Highlight.Enabled = false
    end
end

local function destroyPlayerEntry(model)
    local entry = PlayerCache[model]
    if not entry then
        return
    end
    PlayerCache[model] = nil

    for _, c in ipairs(entry.Conns) do
        pcall(function() c:Disconnect() end)
    end

    pcall(function() entry.Visuals.Container:Destroy() end)
    pcall(function() entry.Visuals.Highlight:Destroy() end)
end

local function trackCharacter(model)
    if not model:IsA("Model") or PlayerCache[model] then
        return
    end
    local plr = resolvePlayerForCharacter(model)
    if plr == LocalPlayer or model.Name == LocalPlayer.Name then
        return
    end

    local entry = {
        Model = model,
        Player = plr,
        Conns = {},
        Visuals = createPlayerVisuals(),
        Limbs = {},
        LimbHealth = {},
        LastVisible = false,
        LastVisCheck = 0,
    }
    entry.Visuals.Highlight.Adornee = model
    refreshCharacterParts(entry)

    table.insert(entry.Conns, model.ChildAdded:Connect(function(child)
        if child:IsA("Tool") or child.Name == "CharacterValues" or child:IsA("BasePart") then
            task.defer(refreshCharacterParts, entry)
        end
    end))
    table.insert(entry.Conns, model.ChildRemoved:Connect(function(child)
        if child:IsA("Tool") then
            entry.WeaponName = nil
        end
    end))
    table.insert(entry.Conns, model.AncestryChanged:Connect(function(_, parent)
        if not parent then
            destroyPlayerEntry(model)
        end
    end))

    PlayerCache[model] = entry
end

local BoundFolders = {}

local function bindCharactersFolder(folder)
    if BoundFolders[folder] then
        return
    end
    BoundFolders[folder] = true

    for _, child in ipairs(folder:GetChildren()) do
        trackCharacter(child)
    end
    connectSignal(folder.ChildAdded, function(child)
        if isAlive() then
            trackCharacter(child)
        end
    end)
    connectSignal(folder.ChildRemoved, function(child)
        destroyPlayerEntry(child)
    end)
end

local existingChars = Workspace:FindFirstChild("Characters")
if existingChars then
    bindCharactersFolder(existingChars)
end
connectSignal(Workspace.ChildAdded, function(child)
    if not isAlive() then
        return
    end
    if child.Name == "Characters" and child:IsA("Folder") then
        bindCharactersFolder(child)
    end
end)

local function computeRigBox2D(camera, entry)
    local minX, minY = math.huge, math.huge
    local maxX, maxY = -math.huge, -math.huge
    local anyInFront = false

    for _, name in ipairs(LIMB_NAMES) do
        local part = entry.Limbs[name]
        if part and part:IsA("BasePart") and part.Parent then
            local cf = part.CFrame
            local hs = part.Size * 0.5
            for sx = -1, 1, 2 do
                for sy = -1, 1, 2 do
                    for sz = -1, 1, 2 do
                        local worldPt = cf:PointToWorldSpace(Vector3.new(hs.X * sx, hs.Y * sy, hs.Z * sz))
                        local vp = camera:WorldToViewportPoint(worldPt)
                        if vp.Z > 0 then
                            anyInFront = true
                            if vp.X < minX then minX = vp.X end
                            if vp.Y < minY then minY = vp.Y end
                            if vp.X > maxX then maxX = vp.X end
                            if vp.Y > maxY then maxY = vp.Y end
                        end
                    end
                end
            end
        end
    end

    if not anyInFront or minX == math.huge then
        return nil
    end

    local vpSize = camera.ViewportSize
    if maxX < -50 or maxY < -50 or minX > vpSize.X + 50 or minY > vpSize.Y + 50 then
        return nil
    end

    local w = math.max(maxX - minX, 4)
    local h = math.max(maxY - minY, 6)
    return minX, minY, w, h
end

local function computeRigCorners3D(entry)
    local basePart = entry.RootPart or entry.Torso
    if not basePart or not basePart.Parent then
        return nil
    end
    local cf = basePart.CFrame
    local invCF = cf:Inverse()
    local minX, minY, minZ = math.huge, math.huge, math.huge
    local maxX, maxY, maxZ = -math.huge, -math.huge, -math.huge
    local found = false

    for _, name in ipairs(LIMB_NAMES) do
        local part = entry.Limbs[name]
        if part and part:IsA("BasePart") and part.Parent then
            found = true
            local pcf = invCF * part.CFrame
            local hs = part.Size * 0.5
            for sx = -1, 1, 2 do
                for sy = -1, 1, 2 do
                    for sz = -1, 1, 2 do
                        local lp = pcf * Vector3.new(hs.X * sx, hs.Y * sy, hs.Z * sz)
                        if lp.X < minX then minX = lp.X end
                        if lp.Y < minY then minY = lp.Y end
                        if lp.Z < minZ then minZ = lp.Z end
                        if lp.X > maxX then maxX = lp.X end
                        if lp.Y > maxY then maxY = lp.Y end
                        if lp.Z > maxZ then maxZ = lp.Z end
                    end
                end
            end
        end
    end

    if not found or minX == math.huge then
        minX, maxX = -1.6, 1.6
        minY, maxY = -2.8, 2.5
        minZ, maxZ = -1.0, 1.0
    end

    return {
        cf * Vector3.new(minX, minY, minZ),
        cf * Vector3.new(maxX, minY, minZ),
        cf * Vector3.new(maxX, minY, maxZ),
        cf * Vector3.new(minX, minY, maxZ),
        cf * Vector3.new(minX, maxY, minZ),
        cf * Vector3.new(maxX, maxY, minZ),
        cf * Vector3.new(maxX, maxY, maxZ),
        cf * Vector3.new(minX, maxY, maxZ),
    }
end

local function getLocalTeamName()
    if LocalPlayer.Team then
        return LocalPlayer.Team.Name
    end
    local ch = LocalPlayer.Character
    local torso = ch and ch:FindFirstChild("Torso")
    if torso then
        local cg = torso.CollisionGroup
        if cg == "CharNATO" then return "NATO" end
        if cg == "CharPACT" then return "PACT" end
        if cg == "CharZombie" then return "Zombies" end
    end
    return "Neutral"
end

local function buildRayIgnoreList(extraCamera)
    local ignoreList = { Workspace:FindFirstChild("Ignore") }
    if extraCamera then
        table.insert(ignoreList, extraCamera)
    end
    local ch = LocalPlayer.Character
    if ch then
        table.insert(ignoreList, ch)
        local hum = ch:FindFirstChildOfClass("Humanoid")
        local seat = hum and hum.SeatPart
        if seat then
            local cur = seat.Parent
            while cur and cur ~= Workspace do
                if cur:GetAttribute("VehicleNetId") ~= nil then
                    table.insert(ignoreList, cur)
                    break
                end
                cur = cur.Parent
            end
        end
    end
    return ignoreList
end

local function isTransparentPassThrough(inst, targetModel)
    if not inst or not inst:IsA("BasePart") then
        return false
    end
    if targetModel and inst:IsDescendantOf(targetModel) then
        return false
    end
    if inst:FindFirstAncestorOfClass("Accessory") then
        return true
    end
    if inst.Transparency >= 0.92 then
        if not inst:FindFirstAncestor("Vehicles") then
            return true
        end
        if string.find(string.lower(inst.Name), "glass", 1, true) then
            return true
        end
    end
    if (not inst.CanCollide) and inst.Transparency >= 0.55 and not inst:FindFirstAncestor("Vehicles") then
        return true
    end
    return false
end

local function isPointVisibleWithRay(origin, targetPoint, targetModel, rayParams, baseIgnore)
    if not isFiniteVec3(origin) or not isFiniteVec3(targetPoint) then
        return false
    end
    pcall(function()
        rayParams.CollisionGroup = resolveTeamRayGroup(getLocalTeamName())
    end)
    local delta = targetPoint - origin
    local totalDist = delta.Magnitude
    if totalDist <= 1e-4 then
        return true
    end
    local dirUnit = delta / totalDist
    local curOrigin = origin
    local tempIgnore = baseIgnore
    local copied = false

    for _ = 1, 4 do
        rayParams.FilterDescendantsInstances = tempIgnore
        local remVec = targetPoint - curOrigin
        if remVec.Magnitude <= 0.15 or remVec:Dot(dirUnit) <= 0 then
            return true
        end
        local result = Workspace:Raycast(curOrigin, remVec, rayParams)
        if not result then
            return true
        end
        local hitInst = result.Instance
        if not hitInst then
            return true
        end
        if targetModel and hitInst:IsDescendantOf(targetModel) then
            return true
        end
        if isTransparentPassThrough(hitInst, targetModel) then
            if not copied then
                tempIgnore = table.clone(baseIgnore)
                copied = true
            end
            table.insert(tempIgnore, hitInst)
            curOrigin = result.Position + dirUnit * 0.05
        else
            return false
        end
    end
    return false
end

local function findVisiblePointOnPart(origin, targetPart, targetModel, rayParams, baseIgnore, fastMode)
    if not targetPart or not targetPart.Parent or not isFiniteVec3(targetPart.Position) then
        return nil
    end
    local cf = targetPart.CFrame
    local sz = targetPart.Size
    local hx = math.clamp(sz.X * 0.40, 0.06, 1.5)
    local hy = math.clamp(sz.Y * 0.40, 0.06, 1.5)
    local hz = math.clamp(sz.Z * 0.40, 0.06, 1.5)

    local centerPt = cf.Position
    if isPointVisibleWithRay(origin, centerPt, targetModel, rayParams, baseIgnore) then
        return centerPt
    end

    local pTop = cf * Vector3.new(0, hy, 0)
    if isPointVisibleWithRay(origin, pTop, targetModel, rayParams, baseIgnore) then
        return pTop
    end
    local pLeft = cf * Vector3.new(-hx, 0, 0)
    if isPointVisibleWithRay(origin, pLeft, targetModel, rayParams, baseIgnore) then
        return pLeft
    end
    local pRight = cf * Vector3.new(hx, 0, 0)
    if isPointVisibleWithRay(origin, pRight, targetModel, rayParams, baseIgnore) then
        return pRight
    end
    if fastMode then
        return nil
    end

    local pTopL = cf * Vector3.new(-hx * 0.72, hy * 0.82, 0)
    if isPointVisibleWithRay(origin, pTopL, targetModel, rayParams, baseIgnore) then
        return pTopL
    end
    local pTopR = cf * Vector3.new(hx * 0.72, hy * 0.82, 0)
    if isPointVisibleWithRay(origin, pTopR, targetModel, rayParams, baseIgnore) then
        return pTopR
    end
    local pBot = cf * Vector3.new(0, -hy * 0.85, 0)
    if isPointVisibleWithRay(origin, pBot, targetModel, rayParams, baseIgnore) then
        return pBot
    end
    local pFront = cf * Vector3.new(0, 0, -hz)
    if isPointVisibleWithRay(origin, pFront, targetModel, rayParams, baseIgnore) then
        return pFront
    end
    local pBack = cf * Vector3.new(0, 0, hz)
    if isPointVisibleWithRay(origin, pBack, targetModel, rayParams, baseIgnore) then
        return pBack
    end
    return nil
end

local function isPartVisible(camera, origin, entry, targetModel)
    if not entry then
        return false
    end
    local baseIgnore = buildRayIgnoreList(camera)
    if entry.Head and findVisiblePointOnPart(origin, entry.Head, targetModel, VisRayParams, baseIgnore, true) then
        return true
    end
    if entry.Torso and findVisiblePointOnPart(origin, entry.Torso, targetModel, VisRayParams, baseIgnore, true) then
        return true
    end
    return false
end

local function getEntryTeamInfo(entry, plr)
    if plr and plr.Team then
        return plr.Team.Name, plr.TeamColor and plr.TeamColor.Color or nil
    end
    local torso = entry.Torso
    if torso then
        local cg = torso.CollisionGroup
        if cg == "CharNATO" then return "NATO", Color3.fromRGB(0, 0, 255) end
        if cg == "CharPACT" then return "PACT", Color3.fromRGB(255, 0, 0) end
        if cg == "CharZombie" then return "Zombies", Color3.fromRGB(0, 255, 0) end
    end
    return "Neutral", nil
end

local function resolveTargetColor(teamColor, isAlly, isNeutral, isUnconscious, isVisible)
    if isUnconscious and Config.HighlightUnconsciousColor then
        return Config.UnconsciousColor
    end
    if Config.ColorMode == "Team Color (Auto)" then
        if teamColor then
            return teamColor
        end
        if isNeutral then
            return Config.NeutralColor
        end
    end
    if isNeutral then
        return Config.NeutralColor
    end
    if isAlly then
        return Config.AllyColor
    end
    if Config.UseVisibilityCheck then
        return isVisible and Config.EnemyVisibleColor or Config.EnemyOccludedColor
    end
    return Config.EnemyVisibleColor
end

local function getHealthBarColor(frac)
    if frac > 0.5 then
        local t = (frac - 0.5) * 2
        return Config.HealthMidColor:Lerp(Config.HealthFullColor, t)
    else
        local t = frac * 2
        return Config.HealthLowColor:Lerp(Config.HealthMidColor, t)
    end
end

local function formatDistance(studs)
    if Config.DistanceUnit == "Meters" then
        return string.format("%dm", math.round(studs * 0.28))
    end
    return string.format("%ds", math.round(studs))
end

local function updateESP()
    if not isAlive() then
        return
    end

    local camera = Workspace.CurrentCamera
    if not camera then
        return
    end

    local camPos = camera.CFrame.Position
    local refPos = camPos
    if LocalPlayer.Character and LocalPlayer.Character.PrimaryPart then
        refPos = LocalPlayer.Character.PrimaryPart.Position
    end

    local localTeamName = getLocalTeamName()
    local isLocalNeutral = (localTeamName == "Neutral")
    local fontEnum = FontMap[Config.TextFont] or Enum.Font.Code
    local now = os.clock()
    local statsTotal, statsDrawn, statsSample = 0, 0, nil
    local chamCandidates = {}

    for model, entry in pairs(PlayerCache) do
        statsTotal += 1
        local v = entry.Visuals
        if not Config.Enabled or not model.Parent then
            hidePlayerVisuals(v)
            continue
        end

        if not entry.Player then
            entry.Player = resolvePlayerForCharacter(model)
        end

        local root = entry.RootPart
        local torso = entry.Torso
        if not root or not root.Parent then
            refreshCharacterParts(entry)
            root = entry.RootPart
            torso = entry.Torso
        end

        if not root or not torso then
            hidePlayerVisuals(v)
            continue
        end

        local plr = entry.Player
        local targetTeamName, targetTeamColor = getEntryTeamInfo(entry, plr)
        local isNeutral = (targetTeamName == "Neutral")
        local isAlly = (not isLocalNeutral) and (not isNeutral) and (targetTeamName == localTeamName)

        if isNeutral and not Config.ShowNeutral then
            hidePlayerVisuals(v)
            continue
        elseif isAlly and not Config.ShowAllies then
            hidePlayerVisuals(v)
            continue
        elseif (not isAlly) and (not isNeutral) and not Config.ShowEnemies then
            hidePlayerVisuals(v)
            continue
        end

        local distStuds = (root.Position - refPos).Magnitude
        local distShow = (Config.DistanceUnit == "Meters") and (distStuds * 0.28) or distStuds
        if distShow > Config.MaxDistance then
            hidePlayerVisuals(v)
            continue
        end

        if isEntryDead(entry) then
            hidePlayerVisuals(v)
            continue
        end

        local isUnconscious = entry.Unconscious and entry.Unconscious.Value == true or false
        if isUnconscious and Config.IgnoreUnconscious then
            hidePlayerVisuals(v)
            continue
        end

        local curHp, maxHp = getCharacterHealth(entry)
        if curHp <= 0 and not isUnconscious then
            hidePlayerVisuals(v)
            continue
        end

        if Config.UseVisibilityCheck then
            if now - entry.LastVisCheck >= 0.065 then
                entry.LastVisCheck = now
                entry.LastVisible = isPartVisible(camera, camPos, entry, model)
            end
        else
            entry.LastVisible = true
        end

        local mainColor = resolveTargetColor(targetTeamColor, isAlly, isNeutral, isUnconscious, entry.LastVisible)

        if Config.ChamsEnabled then
            table.insert(chamCandidates, { entry = entry, dist = distStuds, color = mainColor })
        elseif v.Highlight.Enabled then
            v.Highlight.Enabled = false
        end

        local bx, by, bw, bh = computeRigBox2D(camera, entry)
        if not bx then
            v.BoxOutlineFrame.Visible = false
            v.BoxFrame.Visible = false
            for i = 1, BOX_CORNER_LINES do
                v.CornerOutlines[i].Visible = false
                v.Corners[i].Visible = false
            end
            for i = 1, BOX_3D_EDGES_COUNT do
                v.Box3DLines[i].Visible = false
            end
            for i = 1, SKELETON_CONNS_COUNT do
                v.Skeleton[i].Visible = false
            end
            v.HealthBg.Visible = false
            v.HealthBar.Visible = false
            v.ShockBar.Visible = false
            v.HealthText.Visible = false
            v.TopText.Visible = false
            v.BottomText.Visible = false
            v.Tracer.Visible = false
            continue
        end

        local boxColor = Config.BoxUseCustomColor and Config.BoxCustomColor or mainColor
        local boxGuiTransp = 1 - math.clamp(Config.BoxTransparency, 0, 1)

        if Config.BoxMode == "2D Full" then
            for i = 1, BOX_CORNER_LINES do
                v.CornerOutlines[i].Visible = false
                v.Corners[i].Visible = false
            end
            for i = 1, BOX_3D_EDGES_COUNT do
                v.Box3DLines[i].Visible = false
            end

            if Config.BoxOutline then
                v.BoxOutlineFrame.Position = UDim2.fromOffset(bx - 1, by - 1)
                v.BoxOutlineFrame.Size = UDim2.fromOffset(bw + 2, bh + 2)
                v.BoxOutlineStroke.Thickness = Config.BoxThickness + 1.5
                v.BoxOutlineStroke.Transparency = boxGuiTransp
                v.BoxOutlineFrame.Visible = true
            else
                v.BoxOutlineFrame.Visible = false
            end

            v.BoxFrame.Position = UDim2.fromOffset(bx, by)
            v.BoxFrame.Size = UDim2.fromOffset(bw, bh)
            v.BoxStroke.Color = boxColor
            v.BoxStroke.Thickness = Config.BoxThickness
            v.BoxStroke.Transparency = boxGuiTransp
            if Config.BoxFill then
                v.BoxFrame.BackgroundColor3 = boxColor
                v.BoxFrame.BackgroundTransparency = 1 - math.clamp(Config.BoxFillTransparency, 0, 1)
            else
                v.BoxFrame.BackgroundTransparency = 1
            end
            v.BoxFrame.Visible = true

        elseif Config.BoxMode == "Corners" then
            v.BoxOutlineFrame.Visible = false
            for i = 1, BOX_3D_EDGES_COUNT do
                v.Box3DLines[i].Visible = false
            end
            if Config.BoxFill then
                v.BoxFrame.Position = UDim2.fromOffset(bx, by)
                v.BoxFrame.Size = UDim2.fromOffset(bw, bh)
                v.BoxFrame.BackgroundColor3 = boxColor
                v.BoxFrame.BackgroundTransparency = 1 - math.clamp(Config.BoxFillTransparency, 0, 1)
                v.BoxStroke.Transparency = 1
                v.BoxFrame.Visible = true
            else
                v.BoxFrame.Visible = false
            end

            local cw = math.max(bw * 0.25, 3)
            local ch = math.max(bh * 0.20, 3)
            local segs = {
                { Vector2.new(bx, by), Vector2.new(bx + cw, by) },
                { Vector2.new(bx, by), Vector2.new(bx, by + ch) },
                { Vector2.new(bx + bw, by), Vector2.new(bx + bw - cw, by) },
                { Vector2.new(bx + bw, by), Vector2.new(bx + bw, by + ch) },
                { Vector2.new(bx, by + bh), Vector2.new(bx + cw, by + bh) },
                { Vector2.new(bx, by + bh), Vector2.new(bx, by + bh - ch) },
                { Vector2.new(bx + bw, by + bh), Vector2.new(bx + bw - cw, by + bh) },
                { Vector2.new(bx + bw, by + bh), Vector2.new(bx + bw, by + bh - ch) },
            }
            for i = 1, 8 do
                local p1, p2 = segs[i][1], segs[i][2]
                if Config.BoxOutline then
                    drawLine2D(v.CornerOutlines[i], p1, p2, Color3.new(0, 0, 0), Config.BoxThickness + 2, Config.BoxTransparency)
                else
                    v.CornerOutlines[i].Visible = false
                end
                drawLine2D(v.Corners[i], p1, p2, boxColor, Config.BoxThickness, Config.BoxTransparency)
            end
        elseif Config.BoxMode == "3D Box" then
            v.BoxOutlineFrame.Visible = false
            v.BoxFrame.Visible = false
            for i = 1, BOX_CORNER_LINES do
                v.CornerOutlines[i].Visible = false
                v.Corners[i].Visible = false
            end
            local corners3D = computeRigCorners3D(entry)
            if corners3D then
                for i = 1, BOX_3D_EDGES_COUNT do
                    local pair = BOX_3D_EDGE_PAIRS[i]
                    local a2, b2 = clipAndProjectSegment(camera, corners3D[pair[1]], corners3D[pair[2]])
                    if a2 and b2 then
                        drawLine2D(v.Box3DLines[i], a2, b2, boxColor, Config.BoxThickness, Config.BoxTransparency)
                    else
                        v.Box3DLines[i].Visible = false
                    end
                end
            else
                for i = 1, BOX_3D_EDGES_COUNT do
                    v.Box3DLines[i].Visible = false
                end
            end
        else
            v.BoxOutlineFrame.Visible = false
            v.BoxFrame.Visible = false
            for i = 1, BOX_CORNER_LINES do
                v.CornerOutlines[i].Visible = false
                v.Corners[i].Visible = false
            end
            for i = 1, BOX_3D_EDGES_COUNT do
                v.Box3DLines[i].Visible = false
            end
        end

        if Config.SkeletonEnabled and entry.Head and torso and entry.LeftArm and entry.RightArm and entry.LeftLeg and entry.RightLeg then
            local skelColor = Config.SkeletonUseCustomColor and Config.SkeletonCustomColor or mainColor
            local tcf, ts = torso.CFrame, torso.Size
            local headPt = entry.Head.Position
            local neckPt = tcf:PointToWorldSpace(Vector3.new(0, ts.Y * 0.45, 0))
            local pelvisPt = tcf:PointToWorldSpace(Vector3.new(0, -ts.Y * 0.45, 0))
            local lShPt = tcf:PointToWorldSpace(Vector3.new(-ts.X * 0.5, ts.Y * 0.35, 0))
            local rShPt = tcf:PointToWorldSpace(Vector3.new(ts.X * 0.5, ts.Y * 0.35, 0))
            local lHandPt = entry.LeftArm.CFrame:PointToWorldSpace(Vector3.new(0, -entry.LeftArm.Size.Y * 0.45, 0))
            local rHandPt = entry.RightArm.CFrame:PointToWorldSpace(Vector3.new(0, -entry.RightArm.Size.Y * 0.45, 0))
            local lFootPt = entry.LeftLeg.CFrame:PointToWorldSpace(Vector3.new(0, -entry.LeftLeg.Size.Y * 0.45, 0))
            local rFootPt = entry.RightLeg.CFrame:PointToWorldSpace(Vector3.new(0, -entry.RightLeg.Size.Y * 0.45, 0))

            local bonePairs = {
                { headPt, neckPt },
                { neckPt, pelvisPt },
                { lShPt, rShPt },
                { lShPt, lHandPt },
                { rShPt, rHandPt },
                { pelvisPt, lFootPt },
                { pelvisPt, rFootPt },
                { neckPt, torso.Position },
            }

            for i = 1, SKELETON_CONNS_COUNT do
                local a2 = camera:WorldToViewportPoint(bonePairs[i][1])
                local b2 = camera:WorldToViewportPoint(bonePairs[i][2])
                if a2.Z > 0 and b2.Z > 0 then
                    drawLine2D(v.Skeleton[i], Vector2.new(a2.X, a2.Y), Vector2.new(b2.X, b2.Y), skelColor, Config.SkeletonThickness, Config.SkeletonTransparency)
                else
                    v.Skeleton[i].Visible = false
                end
            end
        else
            for i = 1, SKELETON_CONNS_COUNT do
                v.Skeleton[i].Visible = false
            end
        end

        if Config.HealthBarEnabled then
            local frac = math.clamp(curHp / math.max(maxHp, 1), 0, 1)
            local barW = Config.HealthBarWidth
            local barX = bx - barW - 4
            local fillH = math.max(bh * frac, 1)

            v.HealthBg.Position = UDim2.fromOffset(barX - 1, by - 1)
            v.HealthBg.Size = UDim2.fromOffset(barW + 2, bh + 2)
            v.HealthBg.Visible = true

            v.HealthBar.Position = UDim2.fromOffset(barX, by + (bh - fillH))
            v.HealthBar.Size = UDim2.fromOffset(barW, fillH)
            v.HealthBar.BackgroundColor3 = getHealthBarColor(frac)
            v.HealthBar.Visible = true

            if Config.HealthTextEnabled and frac < 0.99 then
                v.HealthText.Text = tostring(math.round(curHp))
                v.HealthText.Position = UDim2.fromOffset(barX + barW * 0.5, by + (bh - fillH) - 13)
                v.HealthText.TextSize = math.max(Config.TextSize - 2, 10)
                v.HealthText.Font = fontEnum
                v.HealthText.TextStrokeTransparency = Config.TextOutline and 0 or 1
                v.HealthText.Visible = true
            else
                v.HealthText.Visible = false
            end

            if Config.ShockBarEnabled and entry.Shock then
                local shockFrac = math.clamp(entry.Shock.Value / 100, 0, 1)
                local shH = math.max(bh * shockFrac, 0)
                if shH > 0 then
                    v.ShockBar.Position = UDim2.fromOffset(barX - 4, by + (bh - shH))
                    v.ShockBar.Size = UDim2.fromOffset(2, shH)
                    v.ShockBar.BackgroundColor3 = Config.ShockColor
                    v.ShockBar.Visible = true
                else
                    v.ShockBar.Visible = false
                end
            else
                v.ShockBar.Visible = false
            end
        else
            v.HealthBg.Visible = false
            v.HealthBar.Visible = false
            v.ShockBar.Visible = false
            v.HealthText.Visible = false
        end

        local textColor = Config.TextUseCustomColor and Config.TextCustomColor or mainColor
        local textTransp = 1 - math.clamp(Config.TextTransparency, 0, 1)

        local topParts = {}
        if Config.TeamTagEnabled then
            if isAlly then
                table.insert(topParts, "[ALLY]")
            elseif not isNeutral then
                table.insert(topParts, "[" .. targetTeamName .. "]")
            end
        end
        if Config.NameEnabled then
            local display = (Config.UseDisplayName and plr) and plr.DisplayName or model.Name
            table.insert(topParts, display)
        end
        if Config.ClassEnabled and entry.ClassType and entry.ClassType.Value ~= "" then
            table.insert(topParts, "[" .. entry.ClassType.Value .. "]")
        end
        if isUnconscious then
            table.insert(topParts, "[DOWN]")
        end

        if #topParts > 0 then
            v.TopText.Text = table.concat(topParts, " ")
            v.TopText.Position = UDim2.fromOffset(bx + bw * 0.5, by - Config.TextSize - 7)
            v.TopText.TextSize = Config.TextSize
            v.TopText.Font = fontEnum
            v.TopText.TextColor3 = textColor
            v.TopText.TextTransparency = textTransp
            v.TopText.TextStrokeTransparency = Config.TextOutline and textTransp or 1
            v.TopText.Visible = true
        else
            v.TopText.Visible = false
        end

        local botParts = {}
        if Config.DistanceEnabled then
            table.insert(botParts, formatDistance(distStuds))
        end
        if Config.WeaponEnabled then
            table.insert(botParts, getEquippedWeaponLabel(entry))
        end
        if Config.StanceEnabled and entry.Stance and entry.Stance.Value ~= "" then
            table.insert(botParts, entry.Stance.Value)
        end

        if #botParts > 0 then
            v.BottomText.Text = table.concat(botParts, " | ")
            v.BottomText.Position = UDim2.fromOffset(bx + bw * 0.5, by + bh + 4)
            v.BottomText.TextSize = math.max(Config.TextSize - 1, 10)
            v.BottomText.Font = fontEnum
            v.BottomText.TextColor3 = textColor
            v.BottomText.TextTransparency = textTransp
            v.BottomText.TextStrokeTransparency = Config.TextOutline and textTransp or 1
            v.BottomText.Visible = true
        else
            v.BottomText.Visible = false
        end

        if Config.TracerEnabled then
            local vpSize = camera.ViewportSize
            local origin2D
            if Config.TracerOrigin == "Top" then
                origin2D = Vector2.new(vpSize.X * 0.5, 0)
            elseif Config.TracerOrigin == "Center" then
                origin2D = Vector2.new(vpSize.X * 0.5, vpSize.Y * 0.5)
            elseif Config.TracerOrigin == "Mouse" then
                origin2D = UserInputService:GetMouseLocation()
            else
                origin2D = Vector2.new(vpSize.X * 0.5, vpSize.Y)
            end

            local target2D
            if Config.TracerTarget == "Head" then
                target2D = Vector2.new(bx + bw * 0.5, by)
            elseif Config.TracerTarget == "Center" then
                target2D = Vector2.new(bx + bw * 0.5, by + bh * 0.5)
            else
                target2D = Vector2.new(bx + bw * 0.5, by + bh)
            end

            local tColor = Config.TracerUseCustomColor and Config.TracerCustomColor or mainColor
            drawLine2D(v.Tracer, origin2D, target2D, tColor, Config.TracerThickness, Config.TracerTransparency)
        else
            v.Tracer.Visible = false
        end

        statsDrawn += 1
        if not statsSample then
            statsSample = string.format("%s (%s, ally=%s) box=(%.0f,%.0f,%.0f,%.0f) hp=%.0f/%.0f",
                model.Name, targetTeamName, tostring(isAlly), bx, by, bw, bh, curHp, maxHp)
        end
    end

    if Config.ChamsEnabled and #chamCandidates > 0 then
        table.sort(chamCandidates, function(a, b) return a.dist < b.dist end)
        local depthMode = (Config.ChamsDepthMode == "Occluded")
            and Enum.HighlightDepthMode.Occluded
            or Enum.HighlightDepthMode.AlwaysOnTop
        for idx, item in ipairs(chamCandidates) do
            local h = item.entry.Visuals.Highlight
            if idx <= MAX_ACTIVE_CHAMS then
                h.FillColor = Config.ChamsUseCustomColor and Config.ChamsFillColor or item.color
                h.OutlineColor = Config.ChamsUseCustomColor and Config.ChamsOutlineColor or item.color
                h.FillTransparency = Config.ChamsFillTransparency
                h.OutlineTransparency = Config.ChamsOutlineTransparency
                h.DepthMode = depthMode
                if not h.Enabled then
                    h.Enabled = true
                end
            elseif h.Enabled then
                h.Enabled = false
            end
        end
    end

    if type(getgenv) == "function" then
        getgenv().__GF_ESP_STATS = {
            total = statsTotal,
            drawn = statsDrawn,
            localTeam = localTeamName,
            showAllies = Config.ShowAllies,
            sample = statsSample,
            updatedAt = now,
        }
    end
end

connectSignal(RunService.RenderStepped, updateESP)

-- Menu cursor handling
local function ensureMenuModalButton()
    if VisualState.MenuModalBtn and VisualState.MenuModalBtn.Parent then
        return VisualState.MenuModalBtn
    end
    local btn = Instance.new("TextButton")
    btn.Name = randomName(6)
    btn.Size = UDim2.fromOffset(0, 0)
    btn.Position = UDim2.fromOffset(0, 0)
    btn.BackgroundTransparency = 1
    btn.Text = ""
    btn.AutoButtonColor = false
    btn.Active = false
    btn.Selectable = false
    btn.Modal = false
    btn.Visible = false
    btn.ZIndex = 0
    btn.Parent = EspGui
    VisualState.MenuModalBtn = btn
    return btn
end

local function syncMenuCursor()
    local menuOpen = (not Unloaded) and (Window ~= nil) and (not Window.Closed)
    local btn = ensureMenuModalButton()

    if menuOpen then
        if not VisualState.MenuWasOpen then
            VisualState.SavedMouseBehavior = UserInputService.MouseBehavior
            VisualState.SavedMouseIconEnabled = UserInputService.MouseIconEnabled
            VisualState.MenuWasOpen = true
        end
        if btn then
            btn.Visible = true
            btn.Modal = true
        end
        UserInputService.MouseBehavior = Enum.MouseBehavior.Default
        UserInputService.MouseIconEnabled = true
    elseif VisualState.MenuWasOpen then
        VisualState.MenuWasOpen = false
        if btn then
            btn.Modal = false
            btn.Visible = false
        end
        if VisualState.SavedMouseBehavior ~= nil then
            pcall(function() UserInputService.MouseBehavior = VisualState.SavedMouseBehavior end)
            VisualState.SavedMouseBehavior = nil
        end
        if VisualState.SavedMouseIconEnabled ~= nil then
            pcall(function() UserInputService.MouseIconEnabled = VisualState.SavedMouseIconEnabled end)
            VisualState.SavedMouseIconEnabled = nil
        end
    end
    return menuOpen
end

-- ==========================================================
-- LIVE ESP PREVIEW PANEL
-- Pure GUI mock. No raycasts, no world reads, no hooks.
-- ==========================================================
local Preview = {
    Frame = nil,
    Viewport = nil,
    Body = {},
    BoxLines = {},
    GhostLines = {},
    Skel = {},
    Tracer = nil,
    HpBg = nil,
    HpFill = nil,
    HpText = nil,
    NameText = nil,
    InfoText = nil,
    Dragging = false,
    GrabOffset = Vector2.zero,
}

local function newPreviewLine(parent, z)
    local f = Instance.new("Frame")
    f.BorderSizePixel = 0
    f.AnchorPoint = Vector2.new(0.5, 0.5)
    f.Visible = false
    f.ZIndex = z
    f.Parent = parent
    return f
end

local function newPreviewRect(parent, z)
    local f = Instance.new("Frame")
    f.BorderSizePixel = 0
    f.ZIndex = z
    f.Parent = parent
    return f
end

local function buildPreview()
    local frame = Instance.new("Frame")
    frame.Name = randomName(7)
    frame.Size = UDim2.fromOffset(300, 380)
    frame.Position = UDim2.fromOffset(60, 130)
    frame.BackgroundColor3 = Color3.fromRGB(17, 18, 24)
    frame.BorderSizePixel = 0
    frame.Visible = false
    frame.ZIndex = 60
    frame.Parent = EspGui

    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, 10)
    corner.Parent = frame

    local stroke = Instance.new("UIStroke")
    stroke.Color = Color3.fromRGB(58, 62, 78)
    stroke.Thickness = 1
    stroke.Parent = frame

    local header = Instance.new("Frame")
    header.Name = randomName(5)
    header.Size = UDim2.new(1, 0, 0, 32)
    header.BackgroundColor3 = Color3.fromRGB(24, 26, 34)
    header.BackgroundTransparency = 0
    header.BorderSizePixel = 0
    header.ZIndex = 62
    header.Active = true
    header.Parent = frame
    local hCorner = Instance.new("UICorner")
    hCorner.CornerRadius = UDim.new(0, 10)
    hCorner.Parent = header

    local title = Instance.new("TextLabel")
    title.BackgroundTransparency = 1
    title.Size = UDim2.new(1, -16, 1, 0)
    title.Position = UDim2.fromOffset(12, 0)
    title.Font = Enum.Font.GothamMedium
    title.Text = "NOVA ESP PREVIEW"
    title.TextSize = 12
    title.TextColor3 = Color3.fromRGB(190, 196, 214)
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.ZIndex = 63
    title.Parent = header

    local hint = Instance.new("TextLabel")
    hint.BackgroundTransparency = 1
    hint.AnchorPoint = Vector2.new(1, 0.5)
    hint.Position = UDim2.new(1, -12, 0.5, 0)
    hint.Size = UDim2.fromOffset(80, 20)
    hint.Font = Enum.Font.Gotham
    hint.Text = "drag"
    hint.TextSize = 11
    hint.TextColor3 = Color3.fromRGB(110, 116, 134)
    hint.TextXAlignment = Enum.TextXAlignment.Right
    hint.ZIndex = 63
    hint.Parent = header

    local vp = Instance.new("Frame")
    vp.Name = randomName(5)
    vp.Position = UDim2.fromOffset(10, 40)
    vp.Size = UDim2.new(1, -20, 1, -50)
    vp.BackgroundColor3 = Color3.fromRGB(10, 11, 15)
    vp.BorderSizePixel = 0
    vp.ClipsDescendants = true
    vp.ZIndex = 61
    vp.Parent = frame
    local vCorner = Instance.new("UICorner")
    vCorner.CornerRadius = UDim.new(0, 6)
    vCorner.Parent = vp

    local vStroke = Instance.new("UIStroke")
    vStroke.Color = Color3.fromRGB(40, 43, 55)
    vStroke.Thickness = 1
    vStroke.Parent = vp

    Preview.Frame = frame
    Preview.Viewport = vp

    for i = 1, 8 do
        Preview.BoxLines[i] = newPreviewLine(vp, 70)
        Preview.GhostLines[i] = newPreviewLine(vp, 68)
        Preview.Skel[i] = newPreviewLine(vp, 72)
    end

    for _, key in ipairs({ "Head", "Torso", "LeftArm", "RightArm", "LeftLeg", "RightLeg" }) do
        local part = newPreviewRect(vp, 66)
        part.BackgroundColor3 = Color3.fromRGB(255, 65, 65)
        part.BackgroundTransparency = 0.7
        Preview.Body[key] = part
    end

    Preview.HpBg = newPreviewRect(vp, 69)
    Preview.HpBg.BackgroundColor3 = Color3.fromRGB(12, 12, 12)
    Preview.HpBg.BackgroundTransparency = 0.15

    Preview.HpFill = newPreviewRect(vp, 70)
    Preview.HpText = newTextLabel(vp, 74)
    Preview.HpText.TextSize = 11
    Preview.NameText = newTextLabel(vp, 74)
    Preview.InfoText = newTextLabel(vp, 74)
    Preview.Tracer = newPreviewLine(vp, 65)

    header.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            Preview.Dragging = true
            local ap = frame.AbsolutePosition
            Preview.GrabOffset = Vector2.new(input.Position.X - ap.X, input.Position.Y - ap.Y)
        end
    end)

    connectSignal(UserInputService.InputChanged, function(input)
        if not Preview.Dragging or not Preview.Frame then
            return
        end
        if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
            local p = Vector2.new(input.Position.X, input.Position.Y) - Preview.GrabOffset
            Preview.Frame.Position = UDim2.fromOffset(p.X, p.Y)
        end
    end)

    connectSignal(UserInputService.InputEnded, function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            Preview.Dragging = false
        end
    end)
end

local function resetPreviewPosition()
    if Preview.Frame then
        Preview.Frame.Position = UDim2.fromOffset(60, 130)
    end
end

local function updatePreview()
    local f = Preview.Frame
    local vp = Preview.Viewport
    if not f or not vp or not f.Visible then
        return
    end

    local size = vp.AbsoluteSize
    local w, h = size.X, size.Y
    if w < 40 or h < 60 then
        return
    end

    local cx = w * 0.5
    local bodyW = w * 0.20
    local headR = w * 0.070
    local headY = h * 0.10
    local torsoTop = headY + headR * 2 + 3
    local torsoBot = h * 0.50
    local footY = h * 0.88
    local shY = torsoTop + (torsoBot - torsoTop) * 0.12
    local armDrop = h * 0.22
    local halfArm = w * 0.050
    local halfLeg = w * 0.042
    local hipY = torsoBot

    local mainColor = Config.BoxUseCustomColor and Config.BoxCustomColor or Config.EnemyVisibleColor
    local textColor = Config.TextUseCustomColor and Config.TextCustomColor or Config.EnemyVisibleColor
    local boxOpacity = math.clamp(Config.BoxTransparency, 0, 1)

    -- body / chams
    local showBody = Config.ChamsEnabled
    local chamsColor = Config.ChamsUseCustomColor and Config.ChamsFillColor or mainColor
    local chamsTransp = math.clamp(Config.ChamsFillTransparency, 0, 1)

    local bodyLayout = {
        Head = { cx - headR, headY, headR * 2, headR * 2 },
        Torso = { cx - bodyW * 0.5, torsoTop, bodyW, torsoBot - torsoTop },
        LeftArm = { cx - bodyW * 0.5 - halfArm, shY, halfArm, armDrop },
        RightArm = { cx + bodyW * 0.5, shY, halfArm, armDrop },
        LeftLeg = { cx - bodyW * 0.28 - halfLeg, hipY, halfLeg, footY - hipY },
        RightLeg = { cx + bodyW * 0.28, hipY, halfLeg, footY - hipY },
    }

    for key, part in pairs(Preview.Body) do
        local l = bodyLayout[key]
        if l and showBody then
            part.Position = UDim2.fromOffset(l[1], l[2])
            part.Size = UDim2.fromOffset(l[3], l[4])
            part.BackgroundColor3 = chamsColor
            part.BackgroundTransparency = chamsTransp
            part.Visible = true
            if key == "Head" then
                if not part:FindFirstChildOfClass("UICorner") then
                    local c = Instance.new("UICorner")
                    c.CornerRadius = UDim.new(1, 0)
                    c.Parent = part
                end
            end
        else
            part.Visible = false
        end
    end

    -- box
    local pad = 7
    local bx = cx - bodyW * 0.5 - halfArm - pad
    local by = headY - pad
    local bw = (bodyW * 0.5 + halfArm + pad) * 2
    local bh = (footY + pad) - by

    local function segsFor(ox, oy, ow, oh, inset)
        local x1, y1 = ox + inset, oy + inset
        local x2, y2 = ox + ow - inset, oy + oh - inset
        local cw = math.max((x2 - x1) * 0.25, 4)
        local ch = math.max((y2 - y1) * 0.20, 4)
        return {
            { Vector2.new(x1, y1), Vector2.new(x1 + cw, y1) },
            { Vector2.new(x1, y1), Vector2.new(x1, y1 + ch) },
            { Vector2.new(x2, y1), Vector2.new(x2 - cw, y1) },
            { Vector2.new(x2, y1), Vector2.new(x2, y1 + ch) },
            { Vector2.new(x1, y2), Vector2.new(x1 + cw, y2) },
            { Vector2.new(x1, y2), Vector2.new(x1, y2 - ch) },
            { Vector2.new(x2, y2), Vector2.new(x2 - cw, y2) },
            { Vector2.new(x2, y2), Vector2.new(x2, y2 - ch) },
        }
    end

    local mode = Config.BoxMode
    for i = 1, 8 do
        Preview.BoxLines[i].Visible = false
        Preview.GhostLines[i].Visible = false
    end

    if mode == "Corners" or mode == "3D Box" then
        local segs = segsFor(bx, by, bw, bh, 0)
        for i = 1, 8 do
            local a, b = segs[i][1], segs[i][2]
            if Config.BoxOutline then
                drawLine2D(Preview.GhostLines[i], a + Vector2.new(1, 1), b + Vector2.new(1, 1), Color3.new(0, 0, 0), Config.BoxThickness + 2, boxOpacity)
            end
            drawLine2D(Preview.BoxLines[i], a, b, mainColor, Config.BoxThickness, boxOpacity)
        end
        if mode == "3D Box" then
            local gx, gy = bx - 10, by - 8
            local gsegs = segsFor(gx, gy, bw, bh, 0)
            for i = 1, 8 do
                drawLine2D(Preview.GhostLines[i], gsegs[i][1], gsegs[i][2], mainColor, Config.BoxThickness * 0.7, boxOpacity * 0.45)
            end
        end
    elseif mode == "2D Full" then
        local segs = segsFor(bx, by, bw, bh, 0)
        local full = {
            { Vector2.new(bx, by), Vector2.new(bx + bw, by) },
            { Vector2.new(bx + bw, by), Vector2.new(bx + bw, by + bh) },
            { Vector2.new(bx + bw, by + bh), Vector2.new(bx, by + bh) },
            { Vector2.new(bx, by + bh), Vector2.new(bx, by) },
        }
        for i = 1, 4 do
            local a, b = full[i][1], full[i][2]
            if Config.BoxOutline then
                drawLine2D(Preview.GhostLines[i], a + Vector2.new(1, 1), b + Vector2.new(1, 1), Color3.new(0, 0, 0), Config.BoxThickness + 2, boxOpacity)
            end
            drawLine2D(Preview.BoxLines[i], a, b, mainColor, Config.BoxThickness, boxOpacity)
        end
        for i = 5, 8 do
            local a, b = segs[i][1], segs[i][2]
            Preview.BoxLines[i].Visible = false
            Preview.GhostLines[i].Visible = false
        end
    end

    -- skeleton
    local headC = Vector2.new(cx, headY + headR)
    local neck = Vector2.new(cx, torsoTop)
    local pelvis = Vector2.new(cx, hipY)
    local lSh = Vector2.new(cx - bodyW * 0.5, shY)
    local rSh = Vector2.new(cx + bodyW * 0.5, shY)
    local lHand = Vector2.new(cx - bodyW * 0.5 - halfArm * 0.5, shY + armDrop)
    local rHand = Vector2.new(cx + bodyW * 0.5 + halfArm * 0.5, shY + armDrop)
    local lFoot = Vector2.new(cx - bodyW * 0.28 - halfLeg * 0.5, footY)
    local rFoot = Vector2.new(cx + bodyW * 0.28 + halfLeg * 0.5, footY)

    local bones = {
        { headC, neck }, { neck, pelvis }, { lSh, rSh }, { lSh, lHand },
        { rSh, rHand }, { pelvis, lFoot }, { pelvis, rFoot }, { neck, Vector2.new(cx, (torsoTop + hipY) * 0.5) },
    }

    if Config.SkeletonEnabled then
        local skelColor = Config.SkeletonUseCustomColor and Config.SkeletonCustomColor or mainColor
        for i = 1, 8 do
            drawLine2D(Preview.Skel[i], bones[i][1], bones[i][2], skelColor, Config.SkeletonThickness, Config.SkeletonTransparency)
        end
    else
        for i = 1, 8 do
            Preview.Skel[i].Visible = false
        end
    end

    -- health bar
    if Config.HealthBarEnabled then
        local frac = 0.68
        local barW = Config.HealthBarWidth
        local barX = bx - barW - 5
        local fillH = bh * frac
        Preview.HpBg.Position = UDim2.fromOffset(barX - 1, by - 1)
        Preview.HpBg.Size = UDim2.fromOffset(barW + 2, bh + 2)
        Preview.HpBg.Visible = true
        Preview.HpFill.Position = UDim2.fromOffset(barX, by + (bh - fillH))
        Preview.HpFill.Size = UDim2.fromOffset(barW, fillH)
        Preview.HpFill.BackgroundColor3 = getHealthBarColor(frac)
        Preview.HpFill.Visible = true
        if Config.HealthTextEnabled then
            Preview.HpText.Text = "102"
            Preview.HpText.Position = UDim2.fromOffset(barX + barW * 0.5, by + (bh - fillH) - 14)
            Preview.HpText.TextColor3 = getHealthBarColor(frac)
            Preview.HpText.Visible = true
        else
            Preview.HpText.Visible = false
        end
    else
        Preview.HpBg.Visible = false
        Preview.HpFill.Visible = false
        Preview.HpText.Visible = false
    end

    -- labels
    local topParts = {}
    if Config.TeamTagEnabled then
        table.insert(topParts, "[PACT]")
    end
    if Config.NameEnabled then
        table.insert(topParts, "Enemy")
    end
    if Config.ClassEnabled then
        table.insert(topParts, "[Assault]")
    end

    if #topParts > 0 then
        Preview.NameText.Text = table.concat(topParts, " ")
        Preview.NameText.Position = UDim2.fromOffset(cx, by - Config.TextSize - 8)
        Preview.NameText.TextSize = Config.TextSize
        Preview.NameText.Font = FontMap[Config.TextFont] or Enum.Font.Code
        Preview.NameText.TextColor3 = textColor
        Preview.NameText.TextTransparency = 1 - math.clamp(Config.TextTransparency, 0, 1)
        Preview.NameText.TextStrokeTransparency = Config.TextOutline and (1 - math.clamp(Config.TextTransparency, 0, 1)) or 1
        Preview.NameText.Visible = true
    else
        Preview.NameText.Visible = false
    end

    local botParts = {}
    if Config.DistanceEnabled then
        table.insert(botParts, "42m")
    end
    if Config.WeaponEnabled then
        table.insert(botParts, "AK-74")
    end
    if Config.StanceEnabled then
        table.insert(botParts, "Standing")
    end

    if #botParts > 0 then
        Preview.InfoText.Text = table.concat(botParts, " | ")
        Preview.InfoText.Position = UDim2.fromOffset(cx, by + bh + 4)
        Preview.InfoText.TextSize = math.max(Config.TextSize - 1, 10)
        Preview.InfoText.Font = FontMap[Config.TextFont] or Enum.Font.Code
        Preview.InfoText.TextColor3 = textColor
        Preview.InfoText.TextTransparency = 1 - math.clamp(Config.TextTransparency, 0, 1)
        Preview.InfoText.TextStrokeTransparency = Config.TextOutline and (1 - math.clamp(Config.TextTransparency, 0, 1)) or 1
        Preview.InfoText.Visible = true
    else
        Preview.InfoText.Visible = false
    end

    -- tracer
    if Config.TracerEnabled then
        local origin
        if Config.TracerOrigin == "Top" then
            origin = Vector2.new(w * 0.5, 0)
        elseif Config.TracerOrigin == "Center" then
            origin = Vector2.new(w * 0.5, h * 0.5)
        elseif Config.TracerOrigin == "Mouse" then
            origin = Vector2.new(w * 0.5, h * 0.5)
        else
            origin = Vector2.new(w * 0.5, h)
        end
        local target
        if Config.TracerTarget == "Head" then
            target = Vector2.new(cx, by)
        elseif Config.TracerTarget == "Center" then
            target = Vector2.new(cx, by + bh * 0.5)
        else
            target = Vector2.new(cx, by + bh)
        end
        local tColor = Config.TracerUseCustomColor and Config.TracerCustomColor or mainColor
        drawLine2D(Preview.Tracer, origin, target, tColor, Config.TracerThickness, Config.TracerTransparency)
    else
        Preview.Tracer.Visible = false
    end
end

buildPreview()

connectSignal(RunService.RenderStepped, function()
    if not isAlive() then
        return
    end
    local menuOpen = syncMenuCursor()
    if Preview.Frame then
        Preview.Frame.Visible = Config.PreviewEnabled and menuOpen
    end
    if Preview.Frame and Preview.Frame.Visible then
        updatePreview()
    end
end)

armWindWindow(10)
local WindUI = loadstring(game:HttpGet("https://github.com/Footagesus/WindUI/releases/latest/download/main.lua"))()

armWindWindow(1)
Window = WindUI:CreateWindow({
    Title = "Nova ESP",
    Icon = "eye",
    Author = "Adapted by RYX",
    Folder = "Data",
    Size = UDim2.fromOffset(620, 520),
    MinSize = Vector2.new(540, 420),
    MaxSize = Vector2.new(820, 680),
    Transparent = true,
    Theme = "Dark",
    Resizable = true,
    SideBarWidth = 168,
    ToggleKey = Enum.KeyCode[Config.MenuKey] or Enum.KeyCode.Insert,
    IgnoreAlerts = true,
    OpenButton = {
        Title = "Nova",
        Icon = "eye",
        OnlyMobile = false,
        Enabled = true,
        Draggable = true,
    },
})

-- WindUI can parent late; catch it once more and stop watching shortly after.
task.spawn(function()
    local deadline = os.clock() + 4
    while os.clock() < deadline do
        if WindRoot and WindRoot.Parent then
            break
        end
        task.wait(0.05)
    end
    stopWindWatchers()
end)

local function buildMenuUI()
    local TabGeneral = Window:Tab({ Title = "General", Icon = "eye" })
    local TabBox = Window:Tab({ Title = "Box", Icon = "square" })
    local TabSkeleton = Window:Tab({ Title = "Skeleton", Icon = "bone" })
    local TabInfo = Window:Tab({ Title = "Health & Info", Icon = "heart" })
    local TabTracers = Window:Tab({ Title = "Tracers", Icon = "crosshair" })
    local TabChams = Window:Tab({ Title = "Chams", Icon = "layers" })
    local TabColors = Window:Tab({ Title = "Colors", Icon = "palette" })
    local TabPreview = Window:Tab({ Title = "Preview", Icon = "monitor" })
    local TabConfig = Window:Tab({ Title = "Config", Icon = "settings" })

    local function addToggle(parent, key, title, onChange)
        local w = parent:Toggle({
            Title = title,
            Value = Config[key],
            Callback = function(val)
                Config[key] = val
                if onChange then onChange(val) end
            end,
        })
        registerWidget(key, "Toggle", w)
        return w
    end

    local function addSlider(parent, key, title, minV, maxV, step, onChange)
        local w = parent:Slider({
            Title = title,
            Value = { Min = minV, Max = maxV, Default = Config[key] },
            Step = step,
            Callback = function(val)
                Config[key] = val
                if onChange then onChange(val) end
            end,
        })
        registerWidget(key, "Slider", w)
        return w
    end

    local function addDropdown(parent, key, title, values, onChange)
        local w = parent:Dropdown({
            Title = title,
            Values = values,
            Value = Config[key],
            Callback = function(val)
                Config[key] = val
                if onChange then onChange(val) end
            end,
        })
        registerWidget(key, "Dropdown", w)
        return w
    end

    local function addColor(parent, key, title, onChange)
        local w = parent:Colorpicker({
            Title = title,
            Default = Config[key],
            Callback = function(col)
                Config[key] = col
                if onChange then onChange(col) end
            end,
        })
        registerWidget(key, "Colorpicker", w)
        return w
    end

    -- GENERAL -------------------------------------------------
    local SecMaster = TabGeneral:Section({ Title = "Master", Opened = true })
    addToggle(SecMaster, "Enabled", "ESP Enabled")

    local SecFilter = TabGeneral:Section({ Title = "Who To Draw", Opened = true })
    addToggle(SecFilter, "ShowEnemies", "Enemies")
    addToggle(SecFilter, "ShowAllies", "Allies")
    addToggle(SecFilter, "ShowNeutral", "Neutral")
    addToggle(SecFilter, "IgnoreUnconscious", "Ignore Downed")
    addToggle(SecFilter, "UseVisibilityCheck", "Visible Check")

    local SecRange = TabGeneral:Section({ Title = "Range", Opened = true })
    addSlider(SecRange, "MaxDistance", "Max Distance", 50, 3000, 25)
    addDropdown(SecRange, "DistanceUnit", "Unit", { "Meters", "Studs" })

    -- BOX -----------------------------------------------------
    local SecBoxStyle = TabBox:Section({ Title = "Style", Opened = true })
    addDropdown(SecBoxStyle, "BoxMode", "Box Style", { "Corners", "2D Full", "3D Box", "Off" })
    addSlider(SecBoxStyle, "BoxThickness", "Thickness", 0.5, 4, 0.5)
    addSlider(SecBoxStyle, "BoxTransparency", "Opacity", 0.1, 1, 0.05)
    addToggle(SecBoxStyle, "BoxOutline", "Outline")

    local SecBoxFill = TabBox:Section({ Title = "Fill", Opened = true })
    addToggle(SecBoxFill, "BoxFill", "Enable Fill")
    addSlider(SecBoxFill, "BoxFillTransparency", "Fill Opacity", 0.05, 0.8, 0.05)

    -- SKELETON ------------------------------------------------
    local SecSkel = TabSkeleton:Section({ Title = "Skeleton", Opened = true })
    addToggle(SecSkel, "SkeletonEnabled", "Enable")
    addSlider(SecSkel, "SkeletonThickness", "Thickness", 0.5, 4, 0.1)
    addSlider(SecSkel, "SkeletonTransparency", "Opacity", 0.1, 1, 0.05)

    -- HEALTH & INFO -------------------------------------------
    local SecHealth = TabInfo:Section({ Title = "Health Bar", Opened = true })
    addToggle(SecHealth, "HealthBarEnabled", "Enable")
    addDropdown(SecHealth, "HealthMode", "Health Mode", { "Torso", "Limbs Total", "Vital (Head+Torso)" })
    addSlider(SecHealth, "HealthBarWidth", "Bar Width", 2, 6, 1)
    addToggle(SecHealth, "HealthTextEnabled", "Health Text")
    addToggle(SecHealth, "ShockBarEnabled", "Shock Bar")

    local SecLabels = TabInfo:Section({ Title = "Labels", Opened = true })
    addToggle(SecLabels, "NameEnabled", "Name")
    addToggle(SecLabels, "TeamTagEnabled", "Team Tag")
    addToggle(SecLabels, "UseDisplayName", "Display Name")
    addToggle(SecLabels, "DistanceEnabled", "Distance")
    addToggle(SecLabels, "WeaponEnabled", "Weapon")
    addToggle(SecLabels, "ClassEnabled", "Class")
    addToggle(SecLabels, "StanceEnabled", "Stance")

    local SecTextStyle = TabInfo:Section({ Title = "Text Style", Opened = false })
    addSlider(SecTextStyle, "TextSize", "Text Size", 10, 20, 1)
    addDropdown(SecTextStyle, "TextFont", "Font", { "Code", "Gotham", "SourceSans", "RobotoMono" })
    addSlider(SecTextStyle, "TextTransparency", "Text Opacity", 0.1, 1, 0.05)
    addToggle(SecTextStyle, "TextOutline", "Text Outline")

    -- TRACERS -------------------------------------------------
    local SecTracer = TabTracers:Section({ Title = "Tracers", Opened = true })
    addToggle(SecTracer, "TracerEnabled", "Enable")
    addDropdown(SecTracer, "TracerOrigin", "Origin", { "Bottom", "Center", "Top", "Mouse" })
    addDropdown(SecTracer, "TracerTarget", "Target", { "Feet", "Center", "Head" })
    addSlider(SecTracer, "TracerThickness", "Thickness", 0.5, 4, 0.1)
    addSlider(SecTracer, "TracerTransparency", "Opacity", 0.1, 1, 0.05)

    -- CHAMS ---------------------------------------------------
    local SecChams = TabChams:Section({ Title = "Chams", Opened = true })
    addToggle(SecChams, "ChamsEnabled", "Enable")
    addDropdown(SecChams, "ChamsDepthMode", "Depth Mode", { "AlwaysOnTop", "Occluded" })
    addSlider(SecChams, "ChamsFillTransparency", "Fill Alpha", 0, 1, 0.05)
    addSlider(SecChams, "ChamsOutlineTransparency", "Outline Alpha", 0, 1, 0.05)

    -- COLORS --------------------------------------------------
    local SecTeamColors = TabColors:Section({ Title = "Team Colors", Opened = true })
    addDropdown(SecTeamColors, "ColorMode", "Color Mode", { "Enemy / Ally", "Team Color (Auto)" })
    addToggle(SecTeamColors, "HighlightUnconsciousColor", "Downed Highlight")
    addColor(SecTeamColors, "EnemyVisibleColor", "Enemy Visible")
    addColor(SecTeamColors, "EnemyOccludedColor", "Enemy Occluded")
    addColor(SecTeamColors, "AllyColor", "Ally")
    addColor(SecTeamColors, "NeutralColor", "Neutral")
    addColor(SecTeamColors, "UnconsciousColor", "Downed")

    local SecShapeColors = TabColors:Section({ Title = "Box & Skeleton", Opened = false })
    addToggle(SecShapeColors, "BoxUseCustomColor", "Custom Box")
    addColor(SecShapeColors, "BoxCustomColor", "Box Color")
    addToggle(SecShapeColors, "SkeletonUseCustomColor", "Custom Skeleton")
    addColor(SecShapeColors, "SkeletonCustomColor", "Skeleton Color")

    local SecTextColors = TabColors:Section({ Title = "Text & Tracer", Opened = false })
    addToggle(SecTextColors, "TextUseCustomColor", "Custom Text")
    addColor(SecTextColors, "TextCustomColor", "Text Color")
    addToggle(SecTextColors, "TracerUseCustomColor", "Custom Tracer")
    addColor(SecTextColors, "TracerCustomColor", "Tracer Color")

    local SecChamsColors = TabColors:Section({ Title = "Chams", Opened = false })
    addToggle(SecChamsColors, "ChamsUseCustomColor", "Custom Chams")
    addColor(SecChamsColors, "ChamsFillColor", "Chams Fill")
    addColor(SecChamsColors, "ChamsOutlineColor", "Chams Outline")

    local SecHpColors = TabColors:Section({ Title = "Health Bars", Opened = false })
    addColor(SecHpColors, "HealthFullColor", "Full HP")
    addColor(SecHpColors, "HealthMidColor", "Mid HP")
    addColor(SecHpColors, "HealthLowColor", "Low HP")
    addColor(SecHpColors, "ShockColor", "Shock")

    -- PREVIEW -------------------------------------------------
    local SecPrev = TabPreview:Section({ Title = "Preview Panel", Opened = true })
    addToggle(SecPrev, "PreviewEnabled", "Show Preview While Menu Is Open")
    SecPrev:Button({
        Title = "Reset Preview Position",
        Icon = "move",
        Callback = resetPreviewPosition,
    })
    SecPrev:Button({
        Title = "Center Preview",
        Icon = "crosshair",
        Callback = function()
            local cam = Workspace.CurrentCamera
            if cam and Preview.Frame then
                local vp = cam.ViewportSize
                Preview.Frame.Position = UDim2.fromOffset(
                    math.max((vp.X - 300) * 0.5, 20),
                    math.max((vp.Y - 380) * 0.5, 20)
                )
            end
        end,
    })

    -- CONFIG --------------------------------------------------
    local SecUI = TabConfig:Section({ Title = "Menu", Opened = true })
    local KeybindWidget = SecUI:Keybind({
        Title = "Menu Key",
        Value = Config.MenuKey,
        Callback = function() end,
    })
    registerWidget("MenuKey", "Keybind", KeybindWidget)
    pcall(function()
        local lbl = KeybindWidget.UIElements.Keybind.Frame.Frame.TextLabel
        connectSignal(lbl:GetPropertyChangedSignal("Text"), function()
            local txt = lbl.Text
            if type(txt) == "string" and txt ~= "" and txt ~= "..." then
                Config.MenuKey = txt
                if Window and Enum.KeyCode[txt] then
                    pcall(function() Window:SetToggleKey(Enum.KeyCode[txt]) end)
                end
            end
        end)
    end)

    local SecCfgFile = TabConfig:Section({ Title = "Configuration", Opened = true })

    SecCfgFile:Button({
        Title = "Save Config",
        Icon = "save",
        Callback = function()
            if type(writefile) ~= "function" then
                WindUI:Notify({ Title = "Error", Content = "writefile unavailable", Duration = 2.5 })
                return
            end
            local ok, err = pcall(writefile, ConfigPath, serializeConfig())
            WindUI:Notify({ Title = ok and "Saved" or "Error", Content = ok and ConfigPath or tostring(err), Duration = 2 })
        end,
    })

    SecCfgFile:Button({
        Title = "Load Config",
        Icon = "folder-open",
        Callback = function()
            if type(isfile) ~= "function" or type(readfile) ~= "function" then
                WindUI:Notify({ Title = "Error", Content = "readfile unavailable", Duration = 2.5 })
                return
            end
            if not isfile(ConfigPath) then
                WindUI:Notify({ Title = "Missing", Content = ConfigPath, Duration = 2 })
                return
            end
            local ok, msg = applyConfigFromJson(readfile(ConfigPath))
            WindUI:Notify({ Title = ok and "Loaded" or "Error", Content = ok and ConfigPath or tostring(msg), Duration = 2 })
        end,
    })

    SecCfgFile:Button({
        Title = "Reset to Defaults",
        Icon = "rotate-ccw",
        Color = Color3.fromRGB(70, 110, 210),
        Callback = resetToDefaults,
    })

    local SecDanger = TabConfig:Section({ Title = "Session", Opened = true })
    SecDanger:Button({
        Title = "Unload",
        Icon = "power",
        Color = Color3.fromRGB(220, 65, 65),
        Callback = function()
            runFullCleanup()
        end,
    })

    local SecCredit = TabConfig:Section({ Title = "Nova ESP — Adapted by RYX", Opened = false })
    SecCredit:Button({
        Title = "Nova ESP  |  Adapted by RYX",
        Icon = "user",
        Callback = function()
            WindUI:Notify({ Title = "Nova ESP", Content = "Adapted by RYX", Duration = 2.5 })
        end,
    })
end

buildMenuUI()

if type(isfile) == "function" and type(readfile) == "function" then
    if isfile(ConfigPath) then
        pcall(function()
            applyConfigFromJson(readfile(ConfigPath))
        end)
    elseif isfile(LegacyConfigPath) then
        pcall(function()
            applyConfigFromJson(readfile(LegacyConfigPath))
        end)
    end
end

pcall(function()
    Window:SelectTab(1)
end)

WindUI:Notify({
    Title = "Nova ESP",
    Content = "Adapted by RYX  |  Loaded (" .. tostring(Config.MenuKey) .. ")",
    Duration = 3,
})
