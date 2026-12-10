
local BUILD = "phantom-1"
local SOURCE_URL = ""
local UI_REPO = "https://raw.githubusercontent.com/WhyWKey/linoria/main/ui-test/"

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")
local Lighting = game:GetService("Lighting")
local LocalPlayer = Players.LocalPlayer

local getgenv = (type(getgenv) == "function" and getgenv) or function() return _G end

local Compat = { has = {}, why = {} }
do
    local function fn(...)
        for index = 1, select("#", ...) do
            local value = select(index, ...)
            if type(value) == "function" then return value end
        end
        return nil
    end
    local function field(owner, key)
        if type(owner) ~= "table" and type(owner) ~= "userdata" then return nil end
        local ok, value = pcall(function() return owner[key] end)
        return ok and value or nil
    end

    Compat.request = fn(request, http_request, field(http, "request"), field(syn, "request"))
    Compat.getgc = fn(getgc, get_gc_objects)
    Compat.getupvalue = fn(field(debug, "getupvalue"), getupvalue)
    Compat.getupvalues = fn(field(debug, "getupvalues"), getupvalues)
    Compat.gethui = fn(gethui, get_hidden_gui, gethiddenui)
    Compat.setidentity = fn(setthreadidentity, setidentity, set_thread_identity, setthreadcontext)
    Compat.getidentity = fn(getthreadidentity, getidentity, get_thread_identity, getthreadcontext)
    Compat.customasset = fn(getcustomasset, getsynasset)
    Compat.getactors = fn(getactors, get_actors)
    Compat.run_on_actor = fn(run_on_actor, runonactor)
    Compat.actorthreads = fn(getactorthreads, get_actor_threads)
    Compat.run_on_thread = fn(run_on_thread, runonthread)
    Compat.deletedactors = fn(getdeletedactors, get_deleted_actors)
    Compat.actorstates = fn(getactorstates)
    Compat.cloneref = fn(cloneref) or function(object) return object end
    Compat.create_channel = fn(create_comm_channel)
    Compat.get_channel = fn(get_comm_channel)

    function Compat.httpGet(url)
        local ok, body = pcall(function() return game:HttpGet(url) end)
        if ok and type(body) == "string" then return body end
        if Compat.request then
            local sent, response = pcall(Compat.request, { Url = url, Method = "GET" })
            if sent and type(response) == "table" and type(response.Body) == "string" then return response.Body end
        end
        return nil, tostring(body)
    end

    function Compat.hui()
        if not Compat.gethui then return nil end
        local ok, container = pcall(Compat.gethui)
        if not ok or typeof(container) ~= "Instance" then return nil end
        local okLayer, layer = pcall(function() return container:IsA("LayerCollector") end)
        if okLayer and layer then return nil end
        local okRef, ref = pcall(Compat.cloneref, container)
        return okRef and ref or container
    end

    -- Volt's docs do not say whether LuaStateProxy:Execute forwards varargs, so arguments are inlined as literals
    local function inline(src, ...)
        local args = {}
        for index = 1, select("#", ...) do
            local value = select(index, ...)
            if type(value) == "string" then args[index] = string.format("%q", value)
            elseif type(value) == "number" or type(value) == "boolean" then args[index] = tostring(value)
            else error("cannot inline a " .. type(value) .. " argument", 0) end
        end
        if #args == 0 then return src end
        return "return (function(...)\n" .. src .. "\nend)(" .. table.concat(args, ", ") .. ")"
    end

    local function actorStates()
        local out = {}
        for _, state in ipairs(Compat.actorstates() or {}) do
            local ok, isActor = pcall(function() return state.IsActorState end)
            if not ok or isActor ~= false then out[#out + 1] = state end
        end
        return out
    end

    function Compat.actorSources()
        local sources = {}
        if Compat.actorthreads and Compat.run_on_thread then
            sources[#sources + 1] = { list = Compat.actorthreads, run = Compat.run_on_thread }
        end
        if Compat.getactors and Compat.run_on_actor then
            sources[#sources + 1] = { list = Compat.getactors, run = Compat.run_on_actor }
        end
        if Compat.deletedactors and (Compat.run_on_actor or Compat.run_on_thread) then
            sources[#sources + 1] = { list = Compat.deletedactors, run = function(target, ...)
                if typeof(target) == "Instance" or not Compat.run_on_thread then return Compat.run_on_actor(target, ...) end
                return Compat.run_on_thread(target, ...)
            end }
        end
        if Compat.actorstates then
            sources[#sources + 1] = { list = actorStates, run = function(state, src, ...) return state:Execute(inline(src, ...)) end }
        end
        return sources
    end

    local okId, name, version = pcall(function() return fn(identifyexecutor, getexecutorname)() end)
    Compat.name = okId and name ~= nil and tostring(name) or "unknown"
    Compat.version = okId and version ~= nil and tostring(version) or ""
    local lower = string.lower(Compat.name)
    local PROFILES = {
        potassium = {},
        volt = {},
        real = { huiIsRobloxGui = true, deletedActorsAreThreads = true },
    }
    for key, profile in pairs(PROFILES) do
        if string.find(lower, key, 1, true) then Compat.id, Compat.profile = key, profile break end
    end
    Compat.profile = Compat.profile or {}

    Compat.has.actors = #Compat.actorSources() > 0 and Compat.create_channel ~= nil and Compat.get_channel ~= nil
    Compat.why.actors = "needs getactors + run_on_actor (or getactorthreads + run_on_thread, or getactorstates) and create_comm_channel / get_comm_channel"
end

local __ok, __err = xpcall(function()

-- Anti-cheat traps (reported through a cached FireServer, so the NetworkClient.send hook cannot filter them):
-- never define shared.require outside the game's actor, never parent anything to ReplicatedFirst or TestService,
-- never move or delete Actors (the "lol" decoys respawn) or ReplicatedStorage.RemoteEvent.
do
    local function inGameVm()
        local ok, request = pcall(function() return getrenv().shared.require end)
        return ok and type(request) == "function"
    end
    local inActor = getgenv().PF_INACTOR
    getgenv().PF_INACTOR = nil
    if not inActor and not inGameVm() then
        local source = getgenv().PF_SOURCE
        if (type(source) ~= "string" or #source < 2000) and SOURCE_URL ~= "" then
            local body = Compat.httpGet(SOURCE_URL)
            if type(body) == "string" then source = body end
        end
        if type(source) ~= "string" or #source < 2000 then
            Compat.actorProblem = "Not inside the game's actor and no source to relaunch with. Start it with the loader (sets getgenv().PF_SOURCE) or fill in SOURCE_URL at the top of the file"
        elseif not Compat.has.actors then
            Compat.actorProblem = "Aster needs actor support, and " .. Compat.name .. " has none (" .. Compat.why.actors .. "). Game features will not work"
        else
            local probe = [=[
                local Channel = get_comm_channel(...)
                local ok, request = pcall(function() return getrenv().shared.require end)
                if ok and type(request) == "function" then Channel:Fire() end
            ]=]
            local found, checked = false, 0
            for _, entry in ipairs(Compat.actorSources()) do
                if found then break end
                local okList, actors = pcall(entry.list)
                if okList and type(actors) == "table" then
                    for _, actor in ipairs(actors) do
                        if found then break end
                        checked = checked + 1
                        local okChannel, index, channel = pcall(Compat.create_channel)
                        if okChannel and channel then
                            local run = entry.run
                            local function onReply()
                                if found then return end
                                found = true
                                pcall(run, actor, "getgenv().PF_INACTOR = true\n" .. source)
                            end
                            if not pcall(function() channel.Event:Connect(onReply) end) then
                                pcall(function() channel:connect(onReply) end)
                            end
                            pcall(run, actor, probe, index)
                        end
                    end
                end
            end
            local started = os.clock()
            while not found and checked > 0 and os.clock() - started < 5 do task.wait(0.1) end
            if found then
                print("[Aster] relaunched inside the game's actor")
                return
            end
            Compat.actorProblem = "No actor with the game's modules was found (" .. checked .. " actors checked on " .. Compat.name .. "). Game features will not work"
        end
        if Compat.actorProblem then warn("[Aster] " .. Compat.actorProblem) end
    end
end

if type(getgenv().PF_Connections) == "table" then
    for _, connection in ipairs(getgenv().PF_Connections) do pcall(function() connection:Disconnect() end) end
end
getgenv().PF_Connections = {}
if getgenv().Library and type(getgenv().Library.Unload) == "function" then
    pcall(function() getgenv().Library:Unload() end)
end

local Util = { warned = {}, cleanup = {} }

function Util.track(connection)
    table.insert(getgenv().PF_Connections, connection)
    return connection
end

function Util.onUnload(fn)
    table.insert(Util.cleanup, fn)
end

function Util.note(key, ...)
    if Util.warned[key] then return end
    Util.warned[key] = true
    warn("[Aster]", ...)
end

function Util.guard(label, fn, ...)
    local ok, problem = pcall(fn, ...)
    if not ok then Util.note(label .. tostring(problem), label .. ":", problem) end
    return ok
end

function Util.randomName()
    local letters = {}
    for index = 1, 10 do letters[index] = string.char(math.random(97, 122)) end
    return table.concat(letters)
end

function Util.lerp(a, b, t) return a + (b - a) * t end

function Util.lerpColor(a, b, t)
    return Color3.new(a.R + (b.R - a.R) * t, a.G + (b.G - a.G) * t, a.B + (b.B - a.B) * t)
end

Util.ease = {
    outCubic = function(t) return 1 - (1 - t) ^ 3 end,
    outQuint = function(t) return 1 - (1 - t) ^ 5 end,
    outExpo = function(t) return t >= 1 and 1 or 1 - 2 ^ (-10 * t) end,
    inCubic = function(t) return t * t * t end,
    inOutSine = function(t) return 0.5 - 0.5 * math.cos(math.pi * t) end,
    outBack = function(t)
        local c = 1.70158
        return 1 + (c + 1) * (t - 1) ^ 3 + c * (t - 1) ^ 2
    end,
}

-- 0 -> 1 envelope: quick fade in over `rise`, hold, eased fade out over the last `tail` share.
function Util.envelope(t, rise, tail)
    if t <= 0 or t >= 1 then return 0 end
    local fadeIn = rise > 0 and math.min(t / rise, 1) or 1
    local out = math.clamp((t - (1 - tail)) / tail, 0, 1)
    return fadeIn * (1 - out * out * out)
end

-- Scale punch: starts at 1 + amount, settles to 1 with a small overshoot.
function Util.punch(t, amount, length)
    local k = math.clamp(t / length, 0, 1)
    return 1 + amount * (1 - Util.ease.outBack(k))
end

function Util.typing()
    return UserInputService:GetFocusedTextBox() ~= nil
end

function Util.hook(owner, key, build)
    if type(owner) ~= "table" then return false end
    local original = owner[key]
    if type(original) ~= "function" then return false end
    local ok = pcall(function() owner[key] = build(original) end)
    if not ok then return false end
    Util.onUnload(function() pcall(function() owner[key] = original end) end)
    return true
end

local WHITE, BLACK = Color3.new(1, 1, 1), Color3.new(0, 0, 0)

local MIRRORS = { UI_REPO, "https://gcore.jsdelivr.net/gh/WhyWKey/linoria@main/ui-test/", "https://cdn.jsdelivr.net/gh/WhyWKey/linoria@main/ui-test/" }

local function loadRemote(path)
    if type(loadstring) ~= "function" then error("[Aster] this executor has no loadstring", 0) end
    local last
    for _, base in ipairs(MIRRORS) do
        local body, problem = Compat.httpGet(base .. path)
        if type(body) == "string" and #body > 64 and not string.find(body, "^%s*[<{]") then
            local chunk, reason = loadstring(body, "=" .. path)
            if chunk then return chunk() end
            last = reason
        else
            last = problem
        end
    end
    error("[Aster] could not load " .. path .. ": " .. tostring(last), 0)
end

local Library = loadRemote("library.lua")
local ThemeManager = loadRemote("addons/thememanager.lua")
local SaveManager = loadRemote("addons/savemanager.lua")

getgenv().Library = Library
local Flags, Elements = Library.Flags, Library.Elements
local LibWindow

local loader
pcall(function() loader = Library:Loader({ title = "Aster", game = "Phantom Forces", build = BUILD }) end)
local function stage(text, progress)
    if loader then pcall(loader.Stage, loader, text, progress) end
end
stage("loading modules", 0.2)

pcall(function()
    ThemeManager:SetLibrary(Library)
    ThemeManager:SetFolder("Aster")
    SaveManager:SetLibrary(Library)
    SaveManager:SetFolder("Aster")
end)

function Util.toSet(value)
    local out = {}
    if type(value) == "table" then
        for key, on in pairs(value) do
            if type(key) == "number" then out[on] = true elseif on then out[key] = true end
        end
    end
    return out
end

-- Linoria-style Options/Toggles over the Aster elements, so the game logic keeps reading flags unchanged
local Options, Toggles
do
    local custom, shims = {}, setmetatable({}, { __mode = "k" })

    local function controlOf(el)
        local cached = shims[el]
        if cached then return cached end
        local kind, opts = el.Kind, el.Opts
        local shim, mapSrc, map = { Type = kind, Multi = opts.multi == true }, nil, nil
        function shim:SetValue(value)
            if kind == "dropdown" then
                if opts.multi then
                    local set, list = Util.toSet(value), {}
                    for _, name in ipairs(el:Options()) do
                        if set[name] then list[#list + 1] = name end
                    end
                    return el:Set(list)
                elseif type(value) == "number" then
                    value = el:Options()[value]
                end
            end
            return el:Set(value)
        end
        function shim:OnChanged(fn)
            return el:OnChanged(function() fn(self.Value) end)
        end
        if kind == "dropdown" then
            -- Linoria semantics: swap the list only; SetOptions would reset the value and fire the callback
            function shim:SetValues(list)
                opts.options, opts.values, opts.items = list, nil, nil
                local open = el:IsOpen()
                if open then el:Close() end
                el:_paint()
                if open then el:Open() end
            end
        elseif kind == "color" then
            function shim:SetValueRGB(color, transparency)
                el:Set(color)
                if transparency ~= nil then el:SetAlpha(1 - transparency) end
            end
        elseif kind == "keybind" then
            function shim:GetState() return el:Active() end
        end
        setmetatable(shim, { __index = function(_, key)
            if key == "Value" then
                local value = el.Value
                if kind == "dropdown" and opts.multi then
                    if mapSrc ~= value then mapSrc, map = value, Util.toSet(value) end
                    return map
                elseif kind == "keybind" then
                    return value.key
                end
                return value
            elseif key == "Transparency" and kind == "color" then
                return 1 - el:Alpha()
            elseif key == "Mode" and kind == "keybind" then
                return el.Value.mode
            elseif key == "Values" and kind == "dropdown" then
                return el:Options()
            end
            return nil
        end })
        shims[el] = shim
        return shim
    end

    local function proxy(wantToggle)
        return setmetatable({}, {
            __index = function(_, name)
                local extra = custom[name]
                if extra ~= nil then return extra end
                local el = Elements[name]
                if not el or (el.Kind == "toggle") ~= wantToggle then return nil end
                return controlOf(el)
            end,
            __newindex = function(_, name, value) custom[name] = value end,
        })
    end
    Options, Toggles = proxy(false), proxy(true)

    function Util.flag(name, default)
        local value = Flags[name]
        if value == nil and custom[name] then value = custom[name].Value end
        if value == nil then return default end
        return value
    end
end
local flag = Util.flag

Library:OnUnload(function()
    for index = #Util.cleanup, 1, -1 do pcall(Util.cleanup[index]) end
    for _, connection in ipairs(getgenv().PF_Connections or {}) do
        pcall(function() connection:Disconnect() end)
    end
    getgenv().PF_Connections = {}
end)

function Util.opacity(name)
    local el = Elements[name]
    if el and el.Alpha then return el:Alpha() end
    return 1
end

function Util.alpha(name, default)
    local el = Elements[name]
    if el and el.Alpha then return 1 - el:Alpha() end
    return default or 0
end

function Util.set(name, fallback)
    return Util.toSet(flag(name, fallback))
end

function Util.keyActive(name)
    local el = Elements[name]
    if el and el.Active then return el:Active() == true end
    return true
end

function Util.menuOpen()
    return LibWindow ~= nil and LibWindow.Visible == true
end

local function notify(text, duration, kind)
    return Library:Notify({ source = "Aster", text = tostring(text), kind = kind, duration = duration })
end

function Util.notify(info)
    local text = tostring(info.Text or "")
    if info.Title then text = info.Title .. ": " .. text end
    local ok, note = pcall(notify, text, info.Duration or 5)
    return ok and note or nil
end

if Compat.actorProblem then pcall(notify, Compat.actorProblem, 15, "warn") end

stage("building menu", 0.4)
LibWindow = Library:Window({
    title = "Aster", folder = "Aster", key = "delete", game = "Phantom Forces",
    user = { id = LocalPlayer and LocalPlayer.UserId or 0, display = LocalPlayer and LocalPlayer.DisplayName or "", name = LocalPlayer and LocalPlayer.Name or "" },
})

local UI = { notify = notify }

do
    local wrapGroup

    local function keyOf(key)
        local ok, name = pcall(function() return key.Name end)
        if not (ok and type(name) == "string") then name = tostring(key or "None") end
        local lower = string.lower(name)
        local button = string.match(lower, "^mb(%d)$")
        if button then return "m" .. button end
        if lower == "none" then return "" end
        return name
    end

    local function truthy(value)
        return not (value == nil or value == false or value == 0 or value == "" or (type(value) == "table" and next(value) == nil))
    end

    local function dependsOn(conds)
        if not conds or #conds == 0 then return nil end
        if #conds == 1 and conds[1][2] == true then return conds[1][1] end
        return function()
            for _, cond in ipairs(conds) do
                local value, want = Flags[cond[1]], cond[2]
                local ok
                if type(want) == "function" then ok = want(value)
                elseif type(want) == "table" then ok = table.find(want, value) ~= nil
                elseif want == true then ok = truthy(value)
                elseif want == false then ok = not truthy(value)
                else ok = value == want end
                if not ok then return false end
            end
            return true
        end
    end

    -- row heights of the library's kinds (Kinds.*.height in library.lua) plus card/section chrome, for column balancing
    local SIZE = { line = 20, slider = 36, dropdown = 48, input = 48, search = 32, button = 32, card = 42, section = 28 }

    local function labelHeight(text)
        local lines = 0
        for line in string.gmatch(tostring(text) .. "\n", "(.-)\n") do lines = lines + math.max(1, math.ceil(#line / 44)) end
        return lines <= 1 and SIZE.line or lines * 14 + 6
    end

    -- library labels are one fixed 20px line cut off at the end; wrap the text and size the row to it
    local function fitLabel(el)
        local text = type(el) == "table" and el.TextLabel
        if typeof(text) ~= "Instance" then return end
        local height = SIZE.line
        rawset(el, "_height", function() return height end)
        local function fit()
            local tall = text.TextBounds.Y > SIZE.line - 4
            local want = tall and math.ceil(text.TextBounds.Y) + 6 or SIZE.line
            text.TextYAlignment = tall and Enum.TextYAlignment.Top or Enum.TextYAlignment.Center
            text.Position = UDim2.new(text.Position.X.Scale, text.Position.X.Offset, 0, tall and 3 or 0)
            text.Size = UDim2.new(text.Size.X.Scale, text.Size.X.Offset, 0, tall and want - 6 or SIZE.line)
            if want ~= height then
                height = want
                el:_relayout()
            end
        end
        pcall(function()
            text.TextWrapped, text.TextTruncate = true, Enum.TextTruncate.None
            Util.track(text:GetPropertyChangedSignal("TextBounds"):Connect(function() pcall(fit) end))
        end)
        pcall(fit)
    end

    local function caption(parent, text, props)
        local object = Instance.new("TextLabel")
        object.BackgroundTransparency, object.Font, object.TextSize, object.ZIndex = 1, Enum.Font.Gotham, 12, 2
        object.TextColor3, object.Text = Color3.fromRGB(150, 150, 160), tostring(text or "")
        for key, value in pairs(props) do object[key] = value end
        object.Parent = parent
        return object
    end

    -- the old Linoria Viewport on the library's Preview: drag to orbit, wheel to zoom, double click to reset, idle spin
    local function viewport(group, info)
        local handle = group:Preview({ kind = "custom", viewHeight = info.Height or 200, fov = info.FOV or 40 })
        if type(handle) ~= "table" or typeof(handle.World) ~= "Instance" then return nil end
        local view, cam = handle.Viewport, handle.Camera
        pcall(function()
            view.Active = true
            view.Ambient, view.LightColor, view.LightDirection = Color3.fromRGB(150, 150, 160), WHITE, Vector3.new(-1, -1, -0.6)
        end)
        local empty = caption(handle.Frame, info.EmptyText or "No model", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.new(1, -16, 0, 16), TextWrapped = true })
        local hint = info.Hint and caption(handle.Frame, info.Hint, { AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 8, 1, -5), Size = UDim2.new(1, -16, 0, 14), TextSize = 11, TextXAlignment = Enum.TextXAlignment.Left })
        local s = { yaw = 35, pitch = 15, dist = 10, fit = 10, min = 1, max = 30, center = Vector3.new(), spin = 0, last = -math.huge }
        local adapter = { Handle = handle, Frame = handle.Frame }

        local function apply()
            local yaw, pitch = math.rad(s.yaw), math.rad(s.pitch)
            local flat = math.cos(pitch) * s.dist
            cam.CFrame = CFrame.new(s.center + Vector3.new(math.sin(yaw) * flat, math.sin(pitch) * s.dist, math.cos(yaw) * flat), s.center)
        end
        local function fit(keep)
            local center, size
            pcall(function()
                if s.model:IsA("BasePart") then
                    center, size = s.model.Position, s.model.Size
                else
                    local frame
                    frame, size = s.model:GetBoundingBox()
                    center = frame.Position
                end
            end)
            local radius = math.max(size and size.Magnitude / 2 or 1, 0.05)
            local fitDist = radius / math.sin(math.rad(cam.FieldOfView) / 2) * 1.1
            local ratio = s.dist / s.fit
            s.center, s.fit = center or Vector3.new(), fitDist
            s.min, s.max = math.min(radius * 0.5, fitDist), fitDist * 3
            s.dist = keep and math.clamp(fitDist * ratio, s.min, s.max) or fitDist
            if not keep then s.yaw, s.pitch = 35, 15 end
            apply()
        end
        local function touched()
            s.last, s.spin = os.clock(), 0
            if hint then hint.Visible = false end
        end

        function adapter:SetModel(model, keep)
            local old = s.model
            if old ~= model then
                if old then pcall(function() old.Parent = s.oldParent end) end
                s.model, s.oldParent = nil, nil
                if typeof(model) == "Instance" then
                    local parent = model.Parent
                    if pcall(function() model.Parent = handle.World end) then s.model, s.oldParent = model, parent end
                end
            end
            empty.Visible = s.model == nil
            fit(keep and old ~= nil)
            return s.model
        end
        function adapter:SetEmptyText(text)
            empty.Text = type(text) == "string" and text or "No model"
        end

        Util.track(view.InputBegan:Connect(function(input)
            if input.UserInputType ~= Enum.UserInputType.MouseButton1 then return end
            local now = os.clock()
            touched()
            if s.click and now - s.click < 0.35 then
                s.click, s.drag = nil, nil
                fit(false)
                return
            end
            s.click, s.drag = now, input.Position
        end))
        Util.track(UserInputService.InputChanged:Connect(function(input)
            if not s.drag or input.UserInputType ~= Enum.UserInputType.MouseMovement then return end
            local pos = input.Position
            s.yaw = (s.yaw - (pos.X - s.drag.X) * 0.4) % 360
            s.pitch = math.clamp(s.pitch + (pos.Y - s.drag.Y) * 0.4, -80, 80)
            s.drag = pos
            touched()
            apply()
        end))
        Util.track(UserInputService.InputEnded:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 then s.drag = nil end
        end))
        Util.track(view.InputChanged:Connect(function(input)
            if input.UserInputType ~= Enum.UserInputType.MouseWheel or input.Position.Z == 0 then return end
            s.dist = math.clamp(s.dist * (0.88 ^ (input.Position.Z > 0 and 1 or -1)), s.min, s.max)
            touched()
            apply()
        end))
        Util.track(RunService.RenderStepped:Connect(function(dt)
            if not s.model or not Util.menuOpen() then return end
            local idle = info.AutoRotate and not s.drag and os.clock() - s.last >= 1.5 and handle.Element:IsShown()
            local target = idle and 24 or 0
            if target == 0 and s.spin == 0 then return end
            s.spin = s.spin + (target - s.spin) * math.min(1, dt * 2.5)
            if target == 0 and math.abs(s.spin) < 0.05 then
                s.spin = 0
                return
            end
            s.yaw = (s.yaw + s.spin * dt) % 360
            apply()
        end))
        return adapter
    end

    -- the old Linoria Gallery (cases -> skins) on the library's Tiles: a case opens in place, a skin toggles selection
    local function gallery(group, info, height)
        local s = { items = info.Items or {}, query = "" }
        local tiles
        local function tile(item)
            return { name = item.Name, sub = item.Subtitle, image = item.Image, color = item.Color, source = item,
                on = item.Children == nil and not item.back and item.Id ~= nil and item.Id == s.value }
        end
        local function level()
            local out = {}
            if s.query ~= "" then
                for _, case in ipairs(s.items) do
                    for _, skin in ipairs(case.Children or {}) do
                        if string.find(string.lower(tostring(skin.Name) .. " " .. tostring(skin.Id) .. " " .. tostring(case.Name)), s.query, 1, true) then out[#out + 1] = tile(skin) end
                    end
                end
            elseif s.case then
                out[1] = tile({ Name = "Back", Subtitle = "all cases", back = true })
                for _, skin in ipairs(s.case.Children or {}) do out[#out + 1] = tile(skin) end
            else
                for _, item in ipairs(s.items) do out[#out + 1] = tile(item) end
            end
            return out
        end
        local function refresh()
            if tiles then pcall(tiles.Refresh, tiles) end
        end
        if info.Search then
            group:Input({ placeholder = info.Placeholder or "Search...", callback = function(value)
                s.query = string.lower((string.gsub(tostring(value or ""), "^%s*(.-)%s*$", "%1")))
                refresh()
            end })
        end
        tiles = group:Tiles({ items = level, maxHeight = height, empty = info.EmptyText or "no items", click = function(entry)
            local item = entry.source
            if item.back then
                s.case = nil
            elseif item.Children then
                s.case = item
            else
                local on = s.value ~= item.Id
                s.value = on and item.Id or nil
                if info.Callback then info.Callback(item, {}, on) end
            end
            refresh()
        end })
        if type(tiles) ~= "table" then return nil end
        local adapter = { Tiles = tiles }
        function adapter:SetItems(items)
            s.items = type(items) == "table" and items or {}
            local open = s.case
            s.case = nil
            for _, item in ipairs(s.items) do
                if open and item.Children and item.Id == open.Id then s.case = item end
            end
            refresh()
        end
        function adapter:SetValue(value)
            if s.value == value then return end
            s.value = value
            refresh()
        end
        return adapter
    end

    local function wrapElement(object, ctx)
        local element = {}
        function element:SetText(text)
            pcall(function() object:SetText(text) end)
        end
        function element:Colorpicker(info)
            local pick = { flag = info.Flag, default = info.Default or WHITE }
            if type(info.Alpha) == "number" then pick.alpha = 1 - info.Alpha else pick.opaque = true end
            if ctx and ctx.label then
                pcall(function() object:Destroy() end)
                pick.name, pick.depends = ctx.text, ctx.depends
                object = ctx.group:Color(pick)
                ctx.label = false
            else
                object:Color(pick)
            end
            return element
        end
        function element:Settings(name, width)
            local popup = object:Settings({ title = name, width = width or 230 })
            return wrapGroup(popup, function() end, nil)
        end
        function element:Keybind(info)
            object:Keybind({
                flag = info.Flag, default = keyOf(info.Default), mode = string.lower(info.Mode or "Toggle"),
                sync = info.Sync == true, hud = info.Name,
            })
            return element
        end
        return element
    end

    function wrapGroup(group, bump, conds)
        local wrapped = {}
        local function opts(info, extra)
            extra.name, extra.flag, extra.tip, extra.callback = info.Name, info.Flag, info.Tooltip, info.Callback
            extra.depends = dependsOn(conds)
            return extra
        end

        function wrapped:Toggle(info)
            bump(SIZE.line)
            return wrapElement(group:Toggle(opts(info, { default = info.Default == true })))
        end
        function wrapped:Slider(info)
            bump(SIZE.slider)
            local step = type(info.Decimals) == "number" and info.Decimals > 0 and info.Decimals or 1
            group:Slider(opts(info, {
                min = info.Min, max = info.Max, step = step, unit = info.Suffix,
                default = math.clamp(info.Default or info.Min, info.Min, info.Max),
            }))
        end
        function wrapped:Dropdown(info)
            bump(SIZE.dropdown)
            group:Dropdown(opts(info, { options = info.Items, default = info.Default, multi = info.Multi == true }))
        end
        function wrapped:Label(info)
            bump(labelHeight(info.Name))
            local extra = opts(info, { muted = info.Muted == true })
            extra.flag, extra.callback = nil, nil
            local object = group:Label(extra)
            fitLabel(object)
            return wrapElement(object, { label = true, text = info.Name, group = group, depends = extra.depends })
        end
        function wrapped:Button(info)
            bump(SIZE.button)
            group:Button(opts(info, {}))
        end
        function wrapped:Input(info)
            bump(SIZE.input)
            group:Input(opts(info, { default = info.Default or "", placeholder = info.Placeholder or "" }))
        end
        function wrapped:Viewport(info)
            local ok, adapter = pcall(viewport, group, info)
            if not ok then Util.note("ui-viewport", "3D preview:", adapter) end
            if not (ok and adapter) then return nil end
            bump(4 + (info.Height or 200) + 8)
            return adapter
        end
        function wrapped:Gallery(info)
            local height = math.max(120, (info.Height or 236) - (info.Search and SIZE.search or 0))
            local ok, adapter = pcall(gallery, group, info, height)
            if not ok then Util.note("ui-gallery", "case gallery:", adapter) end
            if not (ok and adapter) then return nil end
            bump((info.Search and SIZE.search or 0) + 4 + height + 8)
            return adapter
        end
        -- a collapsible sub-section inside the card (library Section kind)
        function wrapped:Section(info)
            bump(SIZE.section)
            return wrapGroup(group:Section({ name = info.Name, open = info.Open ~= false }), bump, conds)
        end
        function wrapped:Depends(list, build)
            local merged = {}
            for _, cond in ipairs(conds or {}) do merged[#merged + 1] = cond end
            for _, cond in ipairs(list) do merged[#merged + 1] = cond end
            local target = wrapGroup(group, bump, merged)
            build(target)
            return target
        end
        return wrapped
    end

    local function surface(page)
        local load = { 0, 0 }
        -- Column 1 / 2 pins a card left / right; anything else goes to the shorter column
        local function pick(column)
            if column == 1 or column == 2 then return column end
            if load[1] ~= load[2] then return load[1] < load[2] and 1 or 2 end
            return 1
        end
        local function bumper(side)
            return function(height) load[side] = load[side] + height end
        end
        local state = {}
        function state:Section(info)
            local side = pick(info.Column)
            load[side] = load[side] + SIZE.card
            local card = page:Card({ name = info.Name, side = side == 1 and "left" or "right" })
            return wrapGroup(card, bumper(side), nil)
        end
        function state:MultiSection(info)
            local side = pick(info.Column)
            load[side] = load[side] + SIZE.card + SIZE.section * #info.Sections
            local card = page:Card({ name = info.Name, side = side == 1 and "left" or "right" })
            local sections = {}
            for index, name in ipairs(info.Sections) do
                sections[index] = wrapGroup(card:Section({ name = name, open = true }), bumper(side), nil)
            end
            return table.unpack(sections)
        end
        return state
    end

    -- UI.page(tab, icon):Pages({ { "Page" }, { "Page", { "Sub", ... } } }): a plain page returns its surface; a page with
    -- subtabs gets a Strip and returns { Build = fn }, whose fn(sub, surface) fills each subtab inside Page:Variants
    function UI.page(name, icon)
        local tab = LibWindow:Tab({ name = name, icon = icon })
        local wrapper = { tab = tab }
        function wrapper:Pages(list)
            local pages = {}
            for _, entry in ipairs(list) do
                local page = tab:Page({ name = entry[1] })
                if entry[2] then
                    local items = {}
                    for index, sub in ipairs(entry[2]) do items[index] = { k = sub, label = sub } end
                    local strip = page:Strip({ items = items, small = true, save = false })
                    pages[entry[1]] = { Build = function(_, build)
                        -- the library only logs a Variants error; name the subtab so a broken builder is easy to find
                        page:Variants(strip, function(sub, variant)
                            Util.guard(string.format("menu %s > %s > %s", name, entry[1], tostring(sub)), function() build(sub, surface(variant)) end)
                        end)
                    end }
                else
                    pages[entry[1]] = surface(page)
                end
            end
            return pages
        end
        return wrapper
    end
end

print("[Aster] build " .. BUILD)

local Game = { ready = false, mods = {}, via = {}, missing = {}, frame = 0, accel = Vector3.new(0, -196.2, 0), hooked = {} }

local REQUIRED = { "ReplicationInterface", "CharacterInterface", "CameraInterface" }
local OPTIONAL = { "PublicSettings", "NetworkClient", "HudCrosshairsInterface", "HudDamageInterface", "BulletInterface", "PlayerStatusEvents", "ContentInterface",
    "CharacterObject", "ActiveLoadoutUtils", "PlayerDataClientInterface", "PlayerDataUtils", "SkinCaseUtils", "FirearmObject", "MeleeObject", "GrenadeObject",
    "HudScreenGui", "PlayerSettingsInterface", "WeaponUtils", "ContentUtils", "RoundSystemClientEvents", "CharacterConfig", "ActionBindInterface",
    "HudScopeInterface", "ReplicationObject", "ThirdPersonObject", "GameClock" }

function Game.load()
    Game.ready, Game.mods, Game.via, Game.missing = false, {}, {}, {}
    local requireFn
    pcall(function() requireFn = getrenv().shared.require end)

    local scripts = {}
    if type(getloadedmodules) == "function" then
        pcall(function()
            for _, module in ipairs(getloadedmodules()) do
                if not scripts[module.Name] then scripts[module.Name] = module end
            end
        end)
    end

    local function fetch(name)
        if type(requireFn) == "function" then
            local ok, module = pcall(requireFn, name)
            if ok and type(module) == "table" then return module, "shared.require" end
        end
        local script = scripts[name]
        if script then
            local ok, module = pcall(require, script)
            if ok and type(module) == "table" then return module, "module script" end
        end
        return nil
    end

    for _, list in ipairs({ REQUIRED, OPTIONAL }) do
        for _, name in ipairs(list) do
            Game.mods[name], Game.via[name] = fetch(name)
        end
    end

    local gaps = false
    for _, name in ipairs(REQUIRED) do if not Game.mods[name] then gaps = true end end
    -- full getgc rescans back off 30, 60, 120 ... 480 s; Reload core resets them
    local scanNow, scanGap = os.clock(), Game.scanGap or 15
    if gaps and Compat.getgc and scanNow - (Game.scanAt or -math.huge) >= scanGap then
        Game.scanAt, Game.scanGap = scanNow, math.min(scanGap * 2, 480)
        pcall(function()
            for _, value in ipairs(Compat.getgc(true)) do
                if type(value) == "table" then
                    if not Game.mods.ReplicationInterface and rawget(value, "operateOnAllEntries") and rawget(value, "getEntry") then
                        Game.mods.ReplicationInterface, Game.via.ReplicationInterface = value, "gc"
                    elseif not Game.mods.CharacterInterface and rawget(value, "getCharacterObject") and rawget(value, "isAlive") then
                        Game.mods.CharacterInterface, Game.via.CharacterInterface = value, "gc"
                    elseif not Game.mods.CameraInterface and rawget(value, "getActiveCamera") and rawget(value, "setCameraType") then
                        Game.mods.CameraInterface, Game.via.CameraInterface = value, "gc"
                    elseif not Game.mods.PublicSettings and rawget(value, "bulletAcceleration") then
                        Game.mods.PublicSettings, Game.via.PublicSettings = value, "gc"
                    end
                end
            end
        end)
    end

    for _, name in ipairs(REQUIRED) do
        if not Game.mods[name] then table.insert(Game.missing, name) end
    end
    Game.ready = #Game.missing == 0

    local settings = Game.mods.PublicSettings
    if settings and typeof(settings.bulletAcceleration) == "Vector3" then Game.accel = settings.bulletAcceleration end

    if Game.ready then
        local vias, list = {}, {}
        for _, name in ipairs(REQUIRED) do vias[Game.via[name]] = true end
        for via in pairs(vias) do table.insert(list, via) end
        table.sort(list)
        Game.summary = "loaded (" .. table.concat(list, ", ") .. ")"
    else
        Game.summary = "missing " .. table.concat(Game.missing, ", ")
        Util.note("core", "Core modules not found:", table.concat(Game.missing, ", "), "| executor:", Compat.name)
    end
end

function Game.camera()
    return Workspace.CurrentCamera
end

local Stretch = { base = nil, written = nil, eye = nil }

local function sameFrame(a, b)
    return a.Position == b.Position and a.LookVector == b.LookVector and a.UpVector == b.UpVector and a.RightVector == b.RightVector
end

-- Third person: `eye` is the game's first-person frame, `written` the pulled-back frame we put on the camera this frame
Game.tp = { eye = nil, written = nil, active = false, hidden = {}, scanAt = 0, buildAt = 0, scopeWas = false }

function Game.tp.eyeFor(frame)
    local tp = Game.tp
    if tp.written and tp.eye and sameFrame(frame, tp.written) then return tp.eye end
    return frame
end

function Stretch.cf(cam)
    return Stretch.base or cam.CFrame
end

function Stretch.restore(cam)
    local base, written = Stretch.base, Stretch.written
    Stretch.base, Stretch.written, Stretch.eye = nil, nil, nil
    if base and written and cam then
        pcall(function()
            if sameFrame(cam.CFrame, written) then cam.CFrame = base end
        end)
    end
end

function Stretch.apply(cam)
    Stretch.restore(cam)
    if not cam or not flag("world_stretch", false) then return end
    pcall(function()
        local sx, sy = math.clamp(flag("world_stretch_x", 0.75), 0.3, 1.27), math.clamp(flag("world_stretch_y", 1), 0.3, 1.2)
        if math.abs(sx - 1) < 1e-3 and math.abs(sy - 1) < 1e-3 then return end
        local base = cam.CFrame
        cam.CFrame = base * CFrame.new(0, 0, 0, sx, 0, 0, 0, sy, 0, 0, 0, 1)
        Stretch.base, Stretch.written = base, cam.CFrame
        Stretch.eye = Game.tp.eyeFor(base)
    end)
end

function Game.eye(cam)
    if Stretch.eye then return Stretch.eye end
    return Game.tp.eyeFor(cam.CFrame)
end

Game.mapSnap = setmetatable({}, { __mode = "k" })

function Game.isGlass(part)
    if not flag("vis_ignore_glass", true) then return false end
    local ok, glass = pcall(function()
        local snap = Game.mapSnap[part]
        local material = snap and snap.Material or part.Material
        local transparency = snap and snap.Transparency or part.Transparency
        if material == Enum.Material.Glass then return true end
        local name = string.lower(part.Name)
        return transparency > 0 and (string.find(name, "glass", 1, true) ~= nil or string.find(name, "window", 1, true) ~= nil)
    end)
    return ok and glass == true
end

function Game.skipHit(part)
    local ok, skip = pcall(function() return part.CanCollide == false or part.Transparency >= 1 end)
    if ok and skip then return true end
    return Game.isGlass(part)
end

function Game.cast(origin, vector, params, skip)
    skip = skip or Game.skipHit
    local from, remaining = origin, vector
    for _ = 1, 16 do
        local hit = Workspace:Raycast(from, remaining, params)
        if not hit then return nil end
        local instance = hit.Instance
        if instance == nil or not skip(instance) then return hit end
        local rest = remaining - (hit.Position - from)
        local length = rest.Magnitude
        if length < 0.05 then return nil end
        from = hit.Position + rest * (0.02 / length)
        remaining = rest - rest * (0.02 / length)
    end
    return nil
end

function Game.gameCamera()
    local interface = Game.mods.CameraInterface
    if not interface then return nil end
    local ok, object = pcall(interface.getActiveCamera, "MainCamera", true)
    if ok and type(object) == "table" and object.setLookVector then return object end
    return nil
end

function Game.localAlive()
    local interface = Game.mods.CharacterInterface
    if not interface then return false end
    local ok, alive = pcall(interface.isAlive)
    return ok and alive == true
end

local weaponFrame, weaponCache = -1, nil
function Game.weapon()
    if weaponFrame == Game.frame then return weaponCache end
    weaponFrame, weaponCache = Game.frame, nil
    local interface = Game.mods.CharacterInterface
    if interface and Game.localAlive() then
        local ok, weapon = pcall(function()
            local character = interface.getCharacterObject()
            local controller = character and character:getWeaponController()
            return controller and controller:getActiveWeapon()
        end)
        if ok and type(weapon) == "table" then weaponCache = weapon end
    end
    return weaponCache
end

function Game.stat(weapon, name)
    if type(weapon) ~= "table" or type(weapon.getWeaponStat) ~= "function" then return nil end
    local ok, value = pcall(weapon.getWeaponStat, weapon, name)
    if ok then return value end
    return nil
end

function Game.aiming(weapon)
    if type(weapon) ~= "table" or type(weapon.isAiming) ~= "function" then return false end
    local ok, state = pcall(weapon.isAiming, weapon)
    return ok and state == true
end

function Game.aimProgress(weapon)
    local character = type(weapon) == "table" and weapon._characterObject
    if type(character) ~= "table" then
        local interface = Game.mods.CharacterInterface
        local ok, object = pcall(function() return interface and interface.getCharacterObject() end)
        character = ok and object
    end
    if type(character) == "table" and type(character.getSpring) == "function" then
        local ok, value = pcall(function() return character:getSpring("masteraimspring").p end)
        if ok and type(value) == "number" and value == value then return math.clamp(value, 0, 1) end
    end
    return Game.aiming(weapon) and 1 or 0
end

function Game.zoom(weapon)
    if type(weapon) ~= "table" or type(weapon.getActiveAimStats) ~= "function" then return nil end
    local ok, stats = pcall(weapon.getActiveAimStats, weapon)
    if not ok or type(stats) ~= "table" then return nil end
    local total, found = 1, false
    for _, stat in ipairs(stats) do
        local magnify, aimed = type(stat.sightmagspring) == "table" and stat.sightmagspring.p, type(stat.sightaimspring) == "table" and stat.sightaimspring.p
        local zoom = stat.zoom
        if stat.blackscope and type(aimed) == "number" and aimed <= (stat.scopebegin or 0.9) and type(stat.prezoom) == "number" then zoom = stat.prezoom end
        if type(zoom) == "number" and zoom > 0 and type(magnify) == "number" then
            total = total * zoom ^ math.clamp(magnify, 0, 1)
            found = true
        end
    end
    if not found then return nil end
    return math.max(total, 1)
end

function Game.cameraZoom()
    local camera = Game.gameCamera()
    local spring = camera and camera._magSpring
    local value = type(spring) == "table" and spring.p
    if type(value) ~= "number" then return 1 end
    return math.max(math.exp(value), 1)
end

function Game.canFire(weapon)
    if type(weapon) ~= "table" or type(weapon.canFire) ~= "function" then return true end
    local ok, state = pcall(weapon.canFire, weapon)
    return ok and state and true or false
end

function Game.isFirearm(weapon)
    return type(Game.stat(weapon, "bulletspeed")) == "number"
end

function Game.fireMode(weapon)
    if type(weapon) ~= "table" then return nil end
    local ok, mode = pcall(function()
        if type(weapon.getFiremode) == "function" then return weapon:getFiremode() end
        local modes = Game.stat(weapon, "firemodes")
        return type(modes) == "table" and modes[weapon._firemodeIndex or 1] or nil
    end)
    if not ok or mode == nil then return nil end
    if mode == true then return "auto" end
    if mode == 1 or mode == "SINGLE" or mode == "DOUBLE" or mode == "BINARY" then return "semi" end
    if mode == "SWITCH" or (type(mode) == "number" and mode > 1) then return "burst" end
    return nil
end

local CLASS_BY_TYPE = {
    PISTOL = "pistol", PISTOLS = "pistol", REVOLVER = "pistol", REVOLVERS = "pistol",
    SMG = "smg", PDW = "smg", ["MACHINE PISTOL"] = "smg", ["MACHINE PISTOLS"] = "smg",
    ASSAULT = "rifle", ["ASSAULT RIFLE"] = "rifle", CARBINE = "rifle", BATTLE = "rifle", ["BATTLE RIFLE"] = "rifle",
    LMG = "lmg", SNIPER = "sniper", ["SNIPER RIFLE"] = "sniper", DMR = "sniper", SHOTGUN = "shotgun",
}

local CLASS_BY_NAME = {
    G18 = "smg", MP5K = "smg", MP7 = "smg", MP10 = "smg", P90 = "smg", UMP45 = "smg", MAC10 = "smg", ["KRISS VECTOR"] = "smg", VECTOR = "smg",
    M9 = "pistol", M1911 = "pistol", ["DESERT EAGLE"] = "pistol", DEAGLE = "pistol",
    M4A1 = "rifle", AK47 = "rifle", AK12 = "rifle", M16A3 = "rifle", SCAR = "rifle", G36 = "rifle",
    M249 = "lmg", MG42 = "lmg", RPK = "lmg",
    AWM = "sniper", INTERVENTION = "sniper", DRAGUNOV = "sniper", M14 = "sniper", MK11 = "sniper",
    REMINGTON870 = "shotgun", M1014 = "shotgun", SPAS12 = "shotgun", ["MODEL 870"] = "shotgun",
}

local classCache = setmetatable({}, { __mode = "k" })

function Game.weaponClass(weapon)
    if type(weapon) ~= "table" then return nil end
    local cached = classCache[weapon]
    if cached ~= nil then return cached or nil end
    local class
    if Game.isFirearm(weapon) then
        local name = type(weapon.weaponName) == "string" and weapon.weaponName:upper() or nil
        class = name and CLASS_BY_NAME[name]
        if not class then
            local kind = Game.stat(weapon, "type")
            if kind == nil and type(weapon.getWeaponType) == "function" then
                local ok, value = pcall(weapon.getWeaponType, weapon)
                if ok then kind = value end
            end
            class = type(kind) == "string" and CLASS_BY_TYPE[kind:upper()] or nil
        end
    end
    classCache[weapon] = class or false
    return class
end

function Game.time()
    local network = Game.mods.NetworkClient
    if type(network) == "table" and type(network.getTime) == "function" then
        local ok, value = pcall(network.getTime, network)
        if ok and type(value) == "number" then return value end
    end
    return os.clock()
end

function Game.rootPart()
    local interface = Game.mods.CharacterInterface
    if not (interface and Game.localAlive()) then return nil end
    local ok, root = pcall(function() return interface.getCharacterObject():getRootPart() end)
    if ok and typeof(root) == "Instance" then return root end
    return nil
end

function Game.isEnemy(entry, player)
    local ok, enemy = pcall(entry.isEnemy, entry)
    if ok and type(enemy) == "boolean" then return enemy end
    return player.TeamColor ~= LocalPlayer.TeamColor
end

function Game.hookNetwork()
    local network = Game.mods.NetworkClient
    if Game.hooked.network or type(network) ~= "table" then return end
    Game.hooked.network = Util.hook(network, "send", function(original)
        return function(self, method, ...)
            if method == "debug" or method == "flaguser" then return nil end
            if Game.filterSend and Game.filterSend(method, ...) then return nil end
            if method == "newbullets" and Game.onNewBullets then
                local _, packet = ...
                pcall(Game.onNewBullets, packet)
            end
            if method == "bullethit" and Game.onBulletHit then
                local _, player, position, part = ...
                pcall(Game.onBulletHit, player, position, part)
            end
            if method == "stab" and Game.tp.stab then pcall(Game.tp.stab) end
            return original(self, method, ...)
        end
    end)
end

-- Camera effects: the springs are analytic (assigning .p re-seeds them), so each one is swapped for a still stub for the
-- duration of the game's step and swapped back; they keep integrating underneath and toggling off is seamless.
function Game.hookCamera()
    if Game.hooked.camera then return end
    local object = Game.gameCamera()
    local class = object and getmetatable(object)
    if type(class) ~= "table" or type(rawget(class, "step")) ~= "function" then return end
    local stubs = { sway = { p = 0 }, shake = { p = Vector3.zero }, tilt = { v = Vector3.zero } }
    -- reused every frame; the camera step does not re-enter itself
    local saved = {}
    local function finish(ok, ...)
        local self, character = saved.self, saved.character
        self._swaySpring, self._suppressionSpring, self._damageSpring, self._accelSpring = saved[1], saved[2], saved[3], saved[4]
        if character then character._speed = saved.speed end
        saved.self, saved.character, saved[1], saved[2], saved[3], saved[4] = nil, nil, nil, nil, nil, nil
        if not ok then error((...), 0) end
        return ...
    end
    Game.hooked.camera = Util.hook(class, "step", function(original)
        return function(self, ...)
            local bob, sway, shake, tilt = flag("cam_nobob", false), flag("cam_noscopesway", false), flag("cam_noshake", false), flag("cam_notilt", false)
            if not (bob or sway or shake or tilt) or type(self) ~= "table" then return original(self, ...) end
            local character
            local interface = bob and Game.mods.CharacterInterface
            if type(interface) == "table" then
                local ok, object = pcall(interface.getCharacterObject)
                if ok and type(object) == "table" and type(object._speed) == "number" then character = object end
            end
            -- _speed also drives parkour, sprint and walk sway (CharacterObject), so it is put back right after the step
            saved.self, saved.character, saved.speed = self, character, character and character._speed
            saved[1], saved[2], saved[3], saved[4] = self._swaySpring, self._suppressionSpring, self._damageSpring, self._accelSpring
            if character then character._speed = 0 end
            if sway then self._swaySpring = stubs.sway end
            if shake then self._suppressionSpring, self._damageSpring = stubs.shake, stubs.shake end
            if tilt then self._accelSpring = stubs.tilt end
            return finish(pcall(original, self, ...))
        end
    end)
end

-- before the core loads a missing hook only means "not yet"; called again whenever the core (re)loads
function Game.checkNetwork()
    if not Game.ready or Game.hooked.network or Util.warned.netclient then return end
    Util.note("netclient", "NetworkClient send hook not installed: flaguser filter inactive, silent aim disabled")
    pcall(function() UI.notify("NetworkClient not hooked - flaguser filter inactive, silent aim disabled", 6) end)
end

Game.load()
Game.hookNetwork()
Game.checkNetwork()

local Entities = { list = {}, byPlayer = {}, frame = -1 }

local PART_NAMES = { "Head", "Torso", "Left Arm", "Right Arm", "Left Leg", "Right Leg" }

local PART_SIZES = {
    Head = Vector3.new(2, 1, 1), Torso = Vector3.new(2, 2, 1),
    ["Left Arm"] = Vector3.new(1, 2, 1), ["Right Arm"] = Vector3.new(1, 2, 1),
    ["Left Leg"] = Vector3.new(1, 2, 1), ["Right Leg"] = Vector3.new(1, 2, 1),
}

local Visible

local HIST_WINDOW, HIST_STEP, MAX_TRACK_SPEED = 0.3, 0.03, 60

function Entities.track(record, position, now)
    local hist = record.hist
    if not hist then
        hist = { head = 1, tail = 0 }
        record.hist = hist
    end
    local last = hist[hist.tail]
    if last and (now < last.t or (position - last.p).Magnitude > 20) then
        record.hist = nil
        record.vel = nil
        return Entities.track(record, position, now)
    end
    if not last or now - last.t >= HIST_STEP then
        hist.tail = hist.tail + 1
        hist[hist.tail] = { t = now, p = position }
    end
    while hist.tail - hist.head > 1 and now - hist[hist.head].t > HIST_WINDOW do
        hist[hist.head] = nil
        hist.head = hist.head + 1
    end
    local first, newest = hist[hist.head], hist[hist.tail]
    local span = newest.t - first.t
    if span >= 0.08 and span <= HIST_WINDOW * 1.5 then
        local velocity = (newest.p - first.p) / span
        if velocity.Magnitude > MAX_TRACK_SPEED then velocity = velocity.Unit * MAX_TRACK_SPEED end
        record.vel = velocity
    else
        record.vel = nil
    end
end

function Entities.live(entry)
    local okAlive, alive = pcall(entry.isAlive, entry)
    if not (okAlive and alive) then return false end
    if type(entry.isReady) == "function" then
        local okReady, ready = pcall(entry.isReady, entry)
        if okReady and not ready then return false end
    end
    return true
end

function Entities.parked(position)
    if position == Vector3.zero then return true end
    local now = os.clock()
    if Entities.floor == nil or now - (Entities.floorAt or 0) > 5 then
        Entities.floorAt = now
        local ok, floor = pcall(function() return Workspace.FallenPartsDestroyHeight end)
        Entities.floor = ok and type(floor) == "number" and floor or false
    end
    return Entities.floor and position.Y < Entities.floor or false
end

function Entities.update()
    if Entities.frame == Game.frame then return Entities.list end
    Entities.frame = Game.frame
    local list = {}
    Entities.list = list
    for _, record in pairs(Entities.byPlayer) do record.seen = false end
    local interface = Game.mods.ReplicationInterface
    if not interface then return list end

    pcall(interface.operateOnAllEntries, function(player, entry)
        if player == LocalPlayer or type(entry) ~= "table" then return end
        if not Entities.live(entry) then return end
        local object = entry._thirdPersonObject
        if not object then return end
        local okHash, hash = pcall(object.getCharacterHash, object)
        if not (okHash and type(hash) == "table") then return end
        local torso, head = hash.Torso, hash.Head
        if not (torso and head) then return end

        local rendered = torso:IsDescendantOf(Workspace)
        local position
        if rendered then
            local torsoPosition, headPosition = torso.Position, head.Position
            if torsoPosition ~= torsoPosition or headPosition ~= headPosition then return end
            if (headPosition - torsoPosition).Magnitude > 8 then return end
            position = torsoPosition
        else
            local okPosition, value = pcall(entry.getPosition, entry)
            if not (okPosition and typeof(value) == "Vector3" and value == value) then return end
            position = value
        end
        if Entities.parked(position) then return end

        local health, maxHealth = 100, 100
        local okHealth, current, maximum = pcall(entry.getHealth, entry)
        if okHealth and type(current) == "number" then health, maxHealth = current, maximum or 100 end

        local record = Entities.byPlayer[player]
        if not record then
            record = { player = player, name = player.Name }
            Entities.byPlayer[player] = record
        end
        record.seen = true
        record.entry, record.hash, record.torso, record.head, record.object = entry, hash, torso, head, object
        record.rendered, record.pos = rendered, position
        record.enemy = Game.isEnemy(entry, player)
        record.health, record.maxHealth = health, maxHealth

        local spring = entry._velspring
        local velocity = spring and spring.p
        record.velocity = typeof(velocity) == "Vector3" and velocity or Vector3.zero
        Entities.track(record, position, os.clock())

        record.weaponName, record.weaponObject = nil, nil
        if rendered then
            pcall(function()
                local weapon = entry:getWeaponObject()
                record.weaponName = weapon and weapon.weaponName
                record.weaponObject = weapon
            end)
        end
        local okModel, model = pcall(object.getCharacterModel, object)
        record.model = (typeof(object._characterModel) == "Instance" and object._characterModel) or (okModel and typeof(model) == "Instance" and model) or torso.Parent
        if record.model then Visible.bodies[record.model] = true end

        list[#list + 1] = record
    end)

    for player, record in pairs(Entities.byPlayer) do
        if not record.seen then
            record.gone = record.gone or os.clock()
            if os.clock() - record.gone > 5 then Entities.byPlayer[player] = nil end
        else
            record.gone = nil
        end
    end
    return list
end

Visible = { cache = setmetatable({}, { __mode = "k" }), bodies = setmetatable({}, { __mode = "k" }), nextFilter = 0, budget = 0 }
Visible.params = RaycastParams.new()
Visible.params.FilterType = Enum.RaycastFilterType.Exclude
pcall(function() Visible.params.RespectCanCollide = true end)
pcall(function() Visible.params.IgnoreWater = true end)
Visible.espParams = RaycastParams.new()
Visible.espParams.FilterType = Enum.RaycastFilterType.Exclude
pcall(function() Visible.espParams.RespectCanCollide = true end)
pcall(function() Visible.espParams.IgnoreWater = true end)
Visible.exitParams = RaycastParams.new()
Visible.exitParams.FilterType = Enum.RaycastFilterType.Include
pcall(function() Visible.exitParams.IgnoreWater = true end)

function Visible.refresh(now)
    Visible.budget = 48
    if now < Visible.nextFilter then return end
    Visible.nextFilter = now + 1
    local list = {}
    local function add(instance)
        if typeof(instance) == "Instance" then list[#list + 1] = instance end
    end
    add(Game.camera())
    for _, name in ipairs({ "Ignore", "Players", "Roots" }) do add(Workspace:FindFirstChild(name)) end
    local root = Game.rootPart()
    if root then add(root.Parent) end
    pcall(function() add(LocalPlayer.Character) end)
    Visible.espParams.FilterDescendantsInstances = table.clone(list)
    add(Workspace.Terrain)
    Visible.params.FilterDescendantsInstances = list
end

function Visible.skip(part)
    return Game.skipHit(part) or Visible.bodies[part.Parent] ~= nil
end

function Visible.check(part, origin, now)
    local cached = Visible.cache[part]
    if cached and now - cached[1] < 0.06 then return cached[2] end
    local hit = Game.cast(origin, (part.Position - origin) * 0.998, Visible.params, Visible.skip)
    local result = hit == nil
    if cached then
        cached[1], cached[2] = now, result
    else
        Visible.cache[part] = { now, result }
    end
    return result
end

function Visible.exit(position, unit, instance)
    local ok, size = pcall(function() return instance.Size.Magnitude end)
    if not ok or type(size) ~= "number" then return nil end
    Visible.exitParams.FilterDescendantsInstances = { instance }
    return Workspace:Raycast(position + unit * size, -unit * size, Visible.exitParams)
end

function Visible.trace(origin, point, depth, params)
    params = params or Visible.params
    local vector = (point - origin) * 0.998
    local length = vector.Magnitude
    if length < 0.05 then return 0, 0 end
    local unit = vector / length
    local from, remaining = origin, vector
    local left, total, walls, seen = depth or 0, 0, 0, {}
    for _ = 1, 12 do
        local hit = Workspace:Raycast(from, remaining, params)
        if not hit then return total, walls end
        local instance = hit.Instance
        if instance == nil or (not seen[instance] and not Visible.skip(instance)) then
            if instance ~= nil then seen[instance] = true end
            walls = walls + 1
            if not depth then return nil end
            local exit = instance ~= nil and Visible.exit(hit.Position, unit, instance)
            if exit then
                local thickness = unit:Dot(exit.Position - hit.Position)
                total = total + thickness
                left = left - thickness
                if left < 0 then return nil end
            end
        end
        local rest = remaining - (hit.Position - from)
        local restLength = rest.Magnitude
        if restLength < 0.05 then return total, walls end
        from = hit.Position + rest * (0.02 / restLength)
        remaining = rest - rest * (0.02 / restLength)
    end
    return nil
end

local VIS_ORDER = { "Head", "Torso", "Right Leg", "Left Arm", "Left Leg", "Right Arm" }

function Visible.entity(record, origin, now, interval)
    local cached = record.visCache
    if cached and (cached.frame == Game.frame or now - cached.at < interval) then return cached.value end
    local value = false
    if record.rendered then
        for index = 1, math.clamp(math.floor(flag("vis_rays", 3)), 1, #VIS_ORDER) do
            local part = record.hash[VIS_ORDER[index]]
            if part and part.Parent and Visible.trace(origin, part.Position, nil, Visible.espParams) then
                value = true
                break
            end
        end
    end
    if cached then
        cached.at, cached.frame, cached.value = now, Game.frame, value
    else
        record.visCache = { at = now, frame = Game.frame, value = value }
    end
    return value
end

local Draw = { all = {}, hasApi = (type(Drawing) == "table" or type(Drawing) == "userdata") }
local SINK = setmetatable({}, { __newindex = function() end })

function Draw.wrap(object)
    local shadow, bound = {}, {}
    return setmetatable({}, {
        __index = function(_, key)
            local value = object[key]
            if type(value) ~= "function" then return value end
            local fn = bound[key]
            if not fn then
                fn = function(_, ...) return value(object, ...) end
                bound[key] = fn
            end
            return fn
        end,
        __newindex = function(_, key, value)
            if value ~= nil and shadow[key] == value then return end
            object[key] = value
            shadow[key] = value
        end,
    })
end

function Draw.new(kind, props)
    if not Draw.hasApi then return SINK end
    local ok, object = pcall(Drawing.new, kind)
    if not ok or not object then return SINK end
    object = Draw.wrap(object)
    for key, value in pairs(props or {}) do pcall(function() object[key] = value end) end
    Draw.all[object] = true
    return object
end

function Draw.remove(object)
    if not object or object == SINK then return end
    Draw.all[object] = nil
    pcall(function() object:Remove() end)
end

function Draw.text(size, zindex)
    return Draw.new("Text", { Size = size or 13, Font = 2, Center = true, Outline = true, OutlineColor = BLACK, ZIndex = zindex or 8, Visible = false })
end

Util.onUnload(function()
    for object in pairs(Draw.all) do pcall(function() object:Remove() end) end
    Draw.all = {}
end)

local Icons = {
    data = {}, ratio = {}, asset = {}, busy = {}, retry = {}, bound = setmetatable({}, { __mode = "k" }),
    folder = "Aster/PhantomForces/icons", prefix = "csgo_v1_", cooldown = 30, dataOk = true, colorOk = true,
}

local WEAPON_ICON = {
    AK47 = "ak47", AK12 = "ak47", AK74 = "ak47", AKS74U = "ak47", AN94 = "ak47", ASVAL = "galilar", VAL = "galilar",
    M4 = "m4a1", M4A1 = "m4a1", M16 = "m4a1", M16A3 = "m4a1", M16A4 = "m4a1", HK416 = "m4a1_silencer", SCARL = "m4a1", SCAR = "m4a1",
    SCARH = "scar20", G36 = "sg556", G36C = "sg556", AUG = "aug", AUGA3 = "aug", FAL = "galilar", FAL5000 = "galilar", L85A2 = "famas", L85 = "famas",
    MP5 = "mp5sd", MP5K = "mp7", MP7 = "mp7", MP10 = "mac10", MAC10 = "mac10", UMP45 = "ump45", UMP = "ump45", P90 = "p90",
    VECTOR = "mp9", KRISSVECTOR = "mp9", BIZON = "bizon", PPSH = "bizon", MP9 = "mp9", TEC9 = "tec9",
    G18 = "glock", G17 = "glock", GLOCK = "glock", GLOCK17 = "glock", GLOCK18 = "glock", M9 = "p2000", M1911 = "p250", P226 = "usp_silencer", USP = "usp_silencer",
    FN57 = "fiveseven", FIVESEVEN = "fiveseven", DEAGLE = "deagle", DESERTEAGLE = "deagle", PYTHON = "revolver", REVOLVER = "revolver", M29 = "revolver", MAGNUM = "revolver",
    REMINGTON870 = "nova", MODEL870 = "nova", R870 = "nova", ["870"] = "nova", KSG12 = "xm1014", KSG = "xm1014", SAIGA12 = "xm1014", M1014 = "xm1014",
    SPAS12 = "mag7", DBS = "sawedoff", DB = "sawedoff", SAWEDOFF = "sawedoff",
    INTERVENTION = "awp", AWM = "awp", M98B = "awp", BARRETT = "awp", M82 = "awp", M700 = "ssg08", MOSIN = "ssg08", MOSINNAGANT = "ssg08", M24 = "ssg08",
    DRAGUNOV = "g3sg1", SVD = "g3sg1", MK11 = "g3sg1", M14 = "g3sg1", SKS = "g3sg1",
    M249 = "m249", RPK = "negev", MG42 = "negev", MG36 = "negev", PKM = "negev", M60 = "negev",
    TASER = "taser", C4 = "c4",
}

local CLASS_ICON = {
    pistol = "class_pistol", smg = "class_smg", rifle = "class_rifle", sniper = "class_sniper", shotgun = "class_shotgun", lmg = "class_lmg",
}

function Icons.norm(name)
    return (tostring(name):upper():gsub("[^%w]", ""))
end

function Icons.weaponKey(name, weapon)
    if type(name) ~= "string" or name == "" then return nil end
    local norm = Icons.norm(name)
    local key = WEAPON_ICON[norm]
    if key then return key end
    if norm:find("KNIFE", 1, true) or norm:find("KARAMBIT", 1, true) or norm:find("MACHETE", 1, true) then return "knife" end
    local class = CLASS_BY_NAME[name:upper()] or CLASS_BY_NAME[norm]
    if not class and weapon then class = Game.weaponClass(weapon) end
    return class and CLASS_ICON[class] or nil
end

function Icons.grenadeKey(name)
    local norm = type(name) == "string" and Icons.norm(name) or ""
    if norm:find("FLASH", 1, true) then return "flashbang" end
    if norm:find("SMOKE", 1, true) then return "smokegrenade" end
    if norm:find("MOLOTOV", 1, true) or norm:find("INCEN", 1, true) then return "molotov" end
    if norm:find("STUN", 1, true) or norm:find("IMPACT", 1, true) or norm:find("DECOY", 1, true) then return "decoy" end
    return "hegrenade"
end

function Icons.valid(data)
    return type(data) == "string" and #data > 64 and string.sub(data, 2, 4) == "PNG"
end

local function beUint(data, at)
    local a, b, c, d = string.byte(data, at, at + 3)
    return ((a * 256 + b) * 256 + c) * 256 + d
end

function Icons.warn(reason)
    if Icons.warned then return end
    Icons.warned = true
    warn("[Aster] icons: " .. reason)
end

function Icons.labelMode()
    if Icons.labels == nil then Icons.labels = Compat.customasset ~= nil and type(writefile) == "function" end
    return Icons.labels
end

function Icons.fetch(url)
    local ok, body = pcall(function() return game:HttpGet(url) end)
    if ok and Icons.valid(body) then return body end
    local send = Compat.request
    if send then
        local sent, response = pcall(send, { Url = url, Method = "GET" })
        local data = sent and type(response) == "table" and response.Body
        if Icons.valid(data) then return data end
    end
    return nil
end

function Icons.ensureFolder()
    if type(makefolder) ~= "function" then return end
    local built = ""
    for part in string.gmatch(Icons.folder, "[^/]+") do
        built = built == "" and part or (built .. "/" .. part)
        local exists = false
        if type(isfolder) == "function" then pcall(function() exists = isfolder(built) == true end) end
        if not exists then pcall(makefolder, built) end
    end
end

function Icons.container()
    if Icons.gui and Icons.gui.Parent then return Icons.gui end
    if Compat.setidentity then pcall(Compat.setidentity, 7) end
    local parents = {}
    pcall(function() parents[#parents + 1] = Compat.cloneref(game:GetService("CoreGui")) end)
    pcall(function() local hui = Compat.hui() if hui then parents[#parents + 1] = hui end end)
    for _, parent in ipairs(parents) do
        local gui
        local ok = pcall(function()
            gui = Instance.new("ScreenGui")
            gui.Name = Util.randomName()
            gui.DisplayOrder = 9
            gui.IgnoreGuiInset = true
            gui.ResetOnSpawn = false
            gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
            gui.Parent = parent
        end)
        if ok and gui and gui.Parent then
            Icons.gui = gui
            return gui
        end
        if gui then pcall(function() gui:Destroy() end) end
    end
    Icons.warn("no gui container for icon images")
    return nil
end

function Icons.store(key, data, asset)
    local width, height = beUint(data, 17), beUint(data, 21)
    if width < 1 or height < 1 then return false end
    Icons.data[key], Icons.ratio[key], Icons.asset[key] = data, width / height, asset
    return true
end

function Icons.load(key)
    local file = key .. ".png"
    local path = Icons.folder .. "/" .. Icons.prefix .. file
    local labels = Icons.labelMode()
    local body, cached
    if type(isfile) == "function" and type(readfile) == "function" then
        local ok, data = pcall(function() return isfile(path) and readfile(path) or nil end)
        if ok and Icons.valid(data) then body, cached = data, true end
    end
    if not body then
        body = Icons.fetch(UI_REPO .. "icons/" .. file)
        if not body then
            Icons.warn("download failed for " .. file)
            return false
        end
    end
    local asset
    if labels then
        if not cached then
            Icons.ensureFolder()
            local ok, err = pcall(writefile, path, body)
            if not ok then
                Icons.warn("write failed (" .. tostring(err) .. ")")
                return false
            end
        end
        local ok, result = pcall(Compat.customasset, path)
        if not (ok and type(result) == "string" and result ~= "") then
            Icons.warn("getcustomasset failed (" .. tostring(result) .. ")")
            return false
        end
        asset = result
    end
    return Icons.store(key, body, asset)
end

function Icons.get(key)
    if type(key) ~= "string" then return nil end
    local data = Icons.data[key]
    if data then return data, Icons.ratio[key] end
    if Icons.busy[key] or (Icons.retry[key] and os.clock() < Icons.retry[key]) then return nil end
    Icons.busy[key] = true
    task.spawn(function()
        local ok, loaded = pcall(Icons.load, key)
        if not ok then Icons.warn("load error (" .. tostring(loaded) .. ")") end
        Icons.busy[key] = nil
        if not (ok and loaded) then Icons.retry[key] = os.clock() + Icons.cooldown end
    end)
    local ready = Icons.data[key]
    if ready then return ready, Icons.ratio[key] end
    return nil
end

local function setData(object, data) object.Data = data end
local function setColor(object, color) object.Color = color end

function Icons.place(image, key, cx, cy, maxW, maxH, color, alpha)
    if image == SINK or not Icons.dataOk then return false end
    local data, ratio = Icons.get(key)
    if not data then return false end
    local isLabel = type(image) == "table" and rawget(image, "_label") ~= nil
    if Icons.bound[image] ~= key then
        local payload = isLabel and Icons.asset[key] or data
        if not payload then return false end
        local bound
        if isLabel then bound = pcall(rawget(image, "_bind"), payload) else bound = pcall(setData, image, payload) end
        if not bound then
            Icons.warn(isLabel and "image label rejected the asset" or "Drawing Image has no Data support")
            Icons.dataOk = false
            return false
        end
        Icons.bound[image] = key
    end
    local height = math.floor(math.min(maxH, maxW / ratio) + 0.5)
    local width = math.floor(height * ratio + 0.5)
    image.Size = Vector2.new(width, height)
    image.Position = Vector2.new(math.floor(cx - width / 2 + 0.5), math.floor(cy - height / 2 + 0.5))
    if Icons.colorOk and not pcall(setColor, image, color) then Icons.colorOk = false end
    image.Transparency, image.Visible = alpha or 1, true
    return true
end

function Icons.label(zindex)
    local gui = Icons.container()
    if not gui then return nil end
    local label
    local ok = pcall(function()
        label = Instance.new("ImageLabel")
        label.Name = Util.randomName()
        label.BackgroundTransparency = 1
        label.BorderSizePixel = 0
        label.ScaleType = Enum.ScaleType.Fit
        label.ZIndex = zindex
        label.Visible = false
        label.Parent = gui
    end)
    if not (ok and label) then return nil end
    local proxy = {}
    local apply = {
        Visible = function(value) label.Visible = value end,
        Color = function(value) label.ImageColor3 = value end,
        Transparency = function(value) label.ImageTransparency = 1 - value end,
        Size = function(value) label.Size = UDim2.new(0, value.X, 0, value.Y) end,
        Position = function(value) label.Position = UDim2.new(0, value.X, 0, value.Y) end,
        ZIndex = function(value) label.ZIndex = value end,
    }
    rawset(proxy, "_label", label)
    rawset(proxy, "_bind", function(asset) label.Image = asset end)
    rawset(proxy, "Remove", function() pcall(function() label:Destroy() end) end)
    local shadow = {}
    return setmetatable(proxy, { __newindex = function(_, prop, value)
        local set = apply[prop]
        if not set or (value ~= nil and shadow[prop] == value) then return end
        if pcall(set, value) then shadow[prop] = value end
    end })
end

function Draw.image(zindex)
    zindex = zindex or 8
    if Icons.labelMode() then
        local proxy = Icons.label(zindex)
        if proxy then
            Draw.all[proxy] = true
            return proxy
        end
    end
    return Draw.new("Image", { Transparency = 1, ZIndex = zindex, Visible = false })
end

Util.onUnload(function()
    if Icons.gui then pcall(function() Icons.gui:Destroy() end) end
    Icons.gui = nil
end)

function Draw.project(cam, position)
    local point = cam:WorldToViewportPoint(position)
    return Vector2.new(point.X, point.Y), point.Z > 0, point.Z
end

local Barrel = { valid = false, paramsAt = 0 }

function Barrel.refreshParams(now)
    if Barrel.params and now < Barrel.paramsAt then return end
    Barrel.paramsAt = now + 1
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    pcall(function() params.RespectCanCollide = true end)
    pcall(function() params.IgnoreWater = true end)
    local list = {}
    local function add(instance)
        if typeof(instance) == "Instance" then list[#list + 1] = instance end
    end
    add(Game.camera())
    add(Workspace:FindFirstChild("Ignore"))
    add(Workspace.Terrain)
    local root = Game.rootPart()
    if root then
        local model = root.Parent
        add(model)
        add(model and model.Parent ~= Workspace and model.Parent)
    end
    pcall(function() add(LocalPlayer.Character) end)
    params.FilterDescendantsInstances = list
    Barrel.params = params
end

function Barrel.target(fire, look, distance, speed)
    local origin = fire
    local aim = Game.cast(origin, look * 2000, Barrel.params)
    local reach = distance
    if aim then
        local hitDistance = (aim.Position - origin).Magnitude
        if hitDistance > 3 then reach = math.min(hitDistance, distance) end
    end
    local flight = reach / math.max(speed or 2000, 1)
    local drop = Game.accel * (0.5 * flight * flight)
    return origin + look * reach + drop
end

function Barrel.update(cam, gameCam, weapon, now)
    Barrel.valid, Barrel.offset = false, nil
    if not (cam and gameCam and weapon and type(weapon.getBarrelCFrame) == "function") then return end
    local ok, frame = pcall(weapon.getBarrelCFrame, weapon)
    if not (ok and typeof(frame) == "CFrame") then return end
    local muzzle, look = frame.Position, frame.LookVector
    if muzzle ~= muzzle or look ~= look then return end
    Barrel.refreshParams(now)
    local fire = muzzle
    local okBase, base = pcall(gameCam.getBaseCFrame, gameCam)
    if okBase and typeof(base) == "CFrame" then
        local from = base.Position
        local hit = Game.cast(from, muzzle - from, Barrel.params)
        if hit and (hit.Position - from).Magnitude > 0.5 then fire = hit.Position + hit.Normal * 0.01 end
    end
    Barrel.fire, Barrel.look = fire, look
    Barrel.weapon, Barrel.aiming = weapon, Game.aiming(weapon)
    local okAngles, angles = pcall(gameCam.getAngles, gameCam)
    if okAngles and typeof(angles) == "Vector3" then
        local pitch = math.atan2(look.Y, math.sqrt(look.X * look.X + look.Z * look.Z))
        local yaw = math.atan2(-look.X, -look.Z)
        Barrel.offset = Vector3.new(pitch - angles.X, (yaw - angles.Y + math.pi) % (math.pi * 2) - math.pi, 0)
    end
    local speed = Game.stat(weapon, "bulletspeed")
    Barrel.hit = Barrel.target(fire, look, flag("barrel_distance", 300), speed)
    local muzzlePoint, muzzleFront = Draw.project(cam, muzzle)
    Barrel.muzzle2d = muzzleFront and muzzlePoint or nil
    local hitPoint, hitFront = Draw.project(cam, Barrel.hit)
    Barrel.hit2d = hitFront and hitPoint or nil
    Barrel.progress = Game.aimProgress(weapon)
    Barrel.weight = Barrel.blend(Barrel.progress, flag("legit_barrel_ads", 0.9))
    Barrel.valid = true
end

function Barrel.smooth(x)
    x = math.clamp(x, 0, 1)
    return x * x * (3 - 2 * x)
end

function Barrel.blend(progress, threshold)
    if threshold <= 0 then return 1 end
    local hip = 1 - Barrel.smooth((progress - 0.02) / 0.1)
    local top = threshold + (1 - threshold) * 0.75
    local scoped = top - threshold > 1e-3 and Barrel.smooth((progress - threshold) / (top - threshold)) or (progress >= threshold and 1 or 0)
    return math.max(hip, scoped)
end

function Barrel.mix(eye, camLook)
    local weight = Barrel.valid and Barrel.weight or 0
    if weight >= 1 then return Barrel.fire, Barrel.look end
    if weight <= 0 then return eye, nil end
    local look = camLook + (Barrel.look - camLook) * weight
    return eye + (Barrel.fire - eye) * weight, look.Magnitude > 1e-3 and look.Unit or Barrel.look
end

function Barrel.center(mode, center)
    local weight = Barrel.valid and Barrel.weight or 0
    local point = mode == "Muzzle" and Barrel.muzzle2d or Barrel.hit2d
    if weight <= 0 or not point then return center end
    if weight >= 1 then return point end
    return center + (point - center) * weight
end

function Barrel.point(mode, center)
    if not Barrel.valid then return center end
    if Game.aiming(Game.weapon()) then return center end
    if mode == "Muzzle" then return Barrel.muzzle2d or center end
    return Barrel.hit2d or center
end

local ESP = { objects = {}, seen = {}, enemy = {}, team = {}, S = {}, chams = {}, lastPrint = 0 }

function ESP.smoothHealth(o, target, now)
    local shown, last = o.hpShown, o.hpAt
    o.hpAt = now
    -- New object, long gap (respawn, back on screen) or setting off: snap.
    if not shown or not last or now - last > 0.5 or not flag("esp_hp_smooth", true) then
        o.hpShown = target
        return target
    end
    -- Damage drains quickly, healing fills slower, both frame-rate independent.
    local rate = target < shown and 14 or 6
    shown = shown + (target - shown) * (1 - math.exp(-(now - last) * rate))
    if math.abs(shown - target) < 0.002 then shown = target end
    o.hpShown = shown
    return shown
end
local FONT_IDS = { Plex = 2, UI = 0, System = 1, Monospace = 3 }
local STRIPS = 8
local DARK = Color3.fromRGB(20, 20, 20)
local STUDS_TO_M = 0.28

local JOINTS = {
    head = { "Head", Vector3.new(0, 0, 0) },
    neck = { "Torso", Vector3.new(0, 1, 0) }, pelvis = { "Torso", Vector3.new(0, -1, 0) },
    lShoulder = { "Left Arm", Vector3.new(0, 0.85, 0) }, lElbow = { "Left Arm", Vector3.new(0, 0, 0) }, lHand = { "Left Arm", Vector3.new(0, -0.9, 0) },
    rShoulder = { "Right Arm", Vector3.new(0, 0.85, 0) }, rElbow = { "Right Arm", Vector3.new(0, 0, 0) }, rHand = { "Right Arm", Vector3.new(0, -0.9, 0) },
    lHip = { "Left Leg", Vector3.new(0, 0.85, 0) }, lKnee = { "Left Leg", Vector3.new(0, 0, 0) }, lFoot = { "Left Leg", Vector3.new(0, -0.95, 0) },
    rHip = { "Right Leg", Vector3.new(0, 0.85, 0) }, rKnee = { "Right Leg", Vector3.new(0, 0, 0) }, rFoot = { "Right Leg", Vector3.new(0, -0.95, 0) },
}
local BONES = {
    { "head", "neck" }, { "neck", "pelvis" },
    { "neck", "lShoulder" }, { "lShoulder", "lElbow" }, { "lElbow", "lHand" },
    { "neck", "rShoulder" }, { "rShoulder", "rElbow" }, { "rElbow", "rHand" },
    { "pelvis", "lHip" }, { "lHip", "lKnee" }, { "lKnee", "lFoot" },
    { "pelvis", "rHip" }, { "rHip", "rKnee" }, { "rKnee", "rFoot" },
}
local JOINT_DOTS = { "neck", "pelvis", "lShoulder", "lElbow", "lHand", "rShoulder", "rElbow", "rHand", "lHip", "lKnee", "lFoot", "rHip", "rKnee", "rFoot" }
local CAP_POINTS = { "head", table.unpack(JOINT_DOTS) }
local NEAR_PLANE = 0.1
local BOUND_PARTS = { "Head", "Torso", "Left Leg", "Right Leg" }
local BOUND_SIDES, BOUND_LIFTS = { -2, 2 }, { Vector3.new(0, -1, 0), Vector3.new(0, 1, 0) }
local STATIC_CORNERS, PART_CORNERS = {}, {}
for _, sx in ipairs({ -1, 1 }) do
    for _, sy in ipairs({ -1, 1 }) do
        for _, sz in ipairs({ -1, 1 }) do
            STATIC_CORNERS[#STATIC_CORNERS + 1] = Vector3.new(2 * sx, 2.5 * sy, 1.25 * sz)
            for name, size in pairs(PART_SIZES) do
                local half = size * 0.5
                PART_CORNERS[name] = PART_CORNERS[name] or {}
                table.insert(PART_CORNERS[name], Vector3.new(half.X * sx, half.Y * sy, half.Z * sz))
            end
        end
    end
end
local CORNER_SEGMENTS = { { 0, 0, 1, 0 }, { 0, 0, 0, 1 }, { 1, 0, -1, 0 }, { 1, 0, 0, 1 }, { 0, 1, 1, 0 }, { 0, 1, 0, -1 }, { 1, 1, -1, 0 }, { 1, 1, 0, -1 } }

function ESP.bonePoints(hash, points)
    local head, torso = hash.Head, hash.Torso
    if not (head and torso and head.Parent and torso.Parent) then return nil end
    local center = torso.Position
    if points then
        for name in pairs(points) do points[name] = nil end
    else
        points = {}
    end
    for name, joint in pairs(JOINTS) do
        local part = hash[joint[1]]
        if part and part.Parent and (part.Position - center).Magnitude < 10 then
            points[name] = part.CFrame:PointToWorldSpace(joint[2])
        end
    end
    return points
end

function ESP.clip(cam, a, b)
    local frame = Stretch.cf(cam)
    local da, db = -frame:PointToObjectSpace(a).Z, -frame:PointToObjectSpace(b).Z
    if da < NEAR_PLANE and db < NEAR_PLANE then return nil end
    if da < NEAR_PLANE then a = a + (b - a) * ((NEAR_PLANE - da) / (db - da))
    elseif db < NEAR_PLANE then b = a + (b - a) * ((NEAR_PLANE - da) / (db - da)) end
    return a, b
end

local function widen(cam, world, minX, minY, maxX, maxY)
    local point = cam:WorldToViewportPoint(world)
    if not (point.Z > 0) then return minX, minY, maxX, maxY, true end
    local px, py = point.X, point.Y
    if px < minX then minX = px end
    if px > maxX then maxX = px end
    if py < minY then minY = py end
    if py > maxY then maxY = py end
    return minX, minY, maxX, maxY, false
end

function ESP.bounds(cam, record, static)
    local minX, minY, maxX, maxY = math.huge, math.huge, -math.huge, -math.huge
    local behind, back = false, false
    local center = record.torso.Position
    if static then
        local look = record.torso.CFrame.LookVector
        local frame = CFrame.new(center + Vector3.new(0, -0.5, 0)) * CFrame.Angles(0, math.atan2(-look.X, -look.Z), 0)
        for _, corner in ipairs(STATIC_CORNERS) do
            minX, minY, maxX, maxY, back = widen(cam, frame:PointToWorldSpace(corner), minX, minY, maxX, maxY)
            behind = behind or back
        end
    else
        for _, name in ipairs(BOUND_PARTS) do
            local part = record.hash[name]
            if part and part.Parent and (part.Position - center).Magnitude < 10 then
                local frame = part.CFrame
                for _, corner in ipairs(PART_CORNERS[name]) do
                    minX, minY, maxX, maxY, back = widen(cam, frame:PointToWorldSpace(corner), minX, minY, maxX, maxY)
                    behind = behind or back
                end
            end
        end
        local right = record.torso.CFrame.RightVector
        for _, side in ipairs(BOUND_SIDES) do
            local edge = center + right * side
            for _, lift in ipairs(BOUND_LIFTS) do
                minX, minY, maxX, maxY, back = widen(cam, edge + lift, minX, minY, maxX, maxY)
                behind = behind or back
            end
        end
    end
    if behind or minX == math.huge then return nil end
    return math.floor(minX), math.floor(minY), math.floor(maxX - minX), math.floor(maxY - minY)
end

function ESP.readTeam(prefix, c)
    local function r(name, default) return flag(prefix .. name, default) end
    local function color(name, default) return r(name, default), Util.opacity(prefix .. name) end
    c.enabled, c.maxdist = r("on", false), r("dist", 1500)
    c.box = r("box", false)
    c.boxColor, c.boxA = color("box_color", WHITE)
    c.fill = r("fill", false)
    c.fillColor = r("fill_color", WHITE)
    c.fillA = 1 - Util.alpha(prefix .. "fill_color", 0.85)
    c.name = r("name", false)
    c.nameColor, c.nameA = color("name_color", WHITE)
    c.hp, c.hpLow, c.hpFull = r("hp", false), r("hp_low", WHITE), r("hp_full", WHITE)
    c.hpNum = r("hp_num", false)
    c.hpNumColor, c.hpNumA = color("hp_num_color", WHITE)
    c.dist = r("show_dist", false)
    c.distColor, c.distA = color("show_dist_color", WHITE)
    c.weapon = r("weapon", false)
    c.weaponColor, c.weaponA = color("weapon_color", WHITE)
    c.skeleton = r("skeleton", false)
    c.skeletonColor, c.skeletonA = color("skeleton_color", WHITE)
    c.dot = r("dot", false)
    c.dotColor, c.dotA = color("dot_color", WHITE)
    c.tracer = r("tracer", false)
    c.tracerColor, c.tracerA = color("tracer_color", WHITE)
    c.view = r("view", false)
    c.viewColor, c.viewA = color("view_color", WHITE)
    c.oov = r("oov", false)
    c.oovColor, c.oovA = color("oov_color", WHITE)
    c.chams = r("chams", false)
    c.chamVis, c.chamVisT = r("cham_vis", WHITE), Util.alpha(prefix .. "cham_vis", 0.5)
    c.chamHid, c.chamHidT = r("cham_hid", WHITE), Util.alpha(prefix .. "cham_hid", 0.5)
    c.hl = r("hl", false)
    c.hlFill, c.hlFillT = r("hl_fill", WHITE), Util.alpha(prefix .. "hl_fill", 0.5)
    c.hlLine, c.hlLineT = r("hl_line", WHITE), Util.alpha(prefix .. "hl_line", 0)
    c.hlSight = r("hl_sight", false)
    c.hlHidFill, c.hlHidFillT = r("hl_hid_fill", WHITE), Util.alpha(prefix .. "hl_hid_fill", 0.5)
    c.hlHidLine, c.hlHidLineT = r("hl_hid_line", WHITE), Util.alpha(prefix .. "hl_hid_line", 0)
end

function ESP.readSettings()
    local S = ESP.S
    S.font = FONT_IDS[flag("esp_font", "Plex")] or 2
    S.size = flag("esp_text", 13)
    S.boxStyle = flag("esp_box_style", "Corners")
    S.static = flag("esp_box_mode", "Static") == "Static"
    S.outline = flag("esp_outline", true)
    S.gradient = flag("esp_fill_gradient", true)
    S.fill2 = flag("esp_fill_color2", DARK)
    S.hpMid = flag("esp_hp_mid", Color3.fromRGB(255, 210, 60))
    S.hpSide = flag("esp_hp_side", "Left")
    S.tracerOrigin = flag("esp_tracer_origin", "Bottom")
    S.tracerThick = flag("esp_tracer_thick", 1)
    S.skelThick = flag("esp_skel_thick", 1)
    S.skelOutline, S.skelJoints = flag("esp_skeleton_outline", true), flag("esp_skeleton_joints", false)
    S.case = flag("esp_case", "Normal")
    S.weaponDisplay = flag("esp_weapon_display", "Text")
    S.visOverride = flag("esp_vis", false)
    S.visColor, S.occColor = flag("esp_vis_color", Color3.fromRGB(80, 255, 120)), flag("esp_occ_color", Color3.fromRGB(255, 80, 80))
    S.chamMode = flag("cham_mode", "Through walls")
    S.chamGrow, S.chamGlowSize = flag("cham_grow", 0.1), flag("cham_glow_size", 1.75)
    S.chamGlow, S.chamRound = flag("cham_glow", false), flag("cham_round_head", true)
    S.chamHead = flag("cham_head_size", 1.15)
    S.chamGear = flag("chams_remove_gear", true)
    S.hlDepth = flag("hl_depth", "Always on top") == "Occluded" and Enum.HighlightDepthMode.Occluded or Enum.HighlightDepthMode.AlwaysOnTop
    S.hlCap = math.clamp(math.floor(tonumber(flag("hl_cap", 20)) or 20), 1, 28)
    S.hlEnemyFirst = flag("hl_enemy_first", true)
    S.oovSize, S.oovRadius = flag("oov_size", 14), flag("oov_radius", 40)
    S.viewLen = flag("esp_view_len", 8)
end

function ESP.make()
    local o = { all = {}, strips = {}, corners = {}, cornerEdges = {}, bones = {}, boneEdges = {}, capEdges = {}, capFills = {}, hidden = false,
        on = {}, points = {}, depth = {}, screen = {}, front = {}, gradColors = {} }
    local function add(drawing) o.all[#o.all + 1] = drawing return drawing end
    local function line(thick, z, color) return add(Draw.new("Line", { Thickness = thick, ZIndex = z, Color = color, Visible = false })) end
    local function square(filled, z, color) return add(Draw.new("Square", { Thickness = 1, Filled = filled, ZIndex = z, Color = color, Visible = false })) end
    local function text() return add(Draw.text(13, 8)) end

    o.fill = square(true, 1)
    for index = 1, STRIPS do o.strips[index] = square(true, 1) end
    o.outer, o.box, o.inner = square(false, 2, DARK), square(false, 3), square(false, 2, DARK)
    for index = 1, 8 do
        o.cornerEdges[index] = line(3, 2, BLACK)
        o.corners[index] = line(1, 3)
    end
    o.hpBack, o.hpBar = square(true, 4, Color3.fromRGB(10, 10, 10)), square(true, 5)
    o.hpText, o.name, o.dist, o.weapon = text(), text(), text(), text()
    o.weaponIcon = add(Draw.image(8))
    for index = 1, #BONES do
        o.boneEdges[index] = line(3, 2, BLACK)
        o.bones[index] = line(1, 3)
    end
    for index = 1, #CAP_POINTS do
        o.capEdges[index] = add(Draw.new("Circle", { Filled = true, NumSides = 14, ZIndex = 2, Color = BLACK, Visible = false }))
        o.capFills[index] = add(Draw.new("Circle", { Filled = true, NumSides = 14, ZIndex = 3, Visible = false }))
    end
    o.dotEdge = add(Draw.new("Circle", { Filled = false, NumSides = 16, Thickness = 1, Color = BLACK, ZIndex = 6, Visible = false }))
    o.dot = add(Draw.new("Circle", { Filled = true, NumSides = 16, ZIndex = 7, Visible = false }))
    o.tracer, o.view = line(1, 3), line(1, 3)
    o.arrowEdge = add(Draw.new("Triangle", { Filled = false, Thickness = 1, Color = BLACK, ZIndex = 5, Visible = false }))
    o.arrow = add(Draw.new("Triangle", { Filled = true, ZIndex = 6, Visible = false }))
    return o
end

function ESP.hide(o)
    if o.hidden then return end
    o.hidden, o.arrowOnly = true, false
    for _, drawing in ipairs(o.all) do drawing.Visible = false end
end

function ESP.destroy(o)
    for _, drawing in ipairs(o.all) do Draw.remove(drawing) end
    o.all = {}
end

local function caseText(mode, text)
    if mode == "lower" then return string.lower(text) end
    if mode == "UPPER" then return string.upper(text) end
    return text
end

local function setLine(on, drawing, from, to, color, alpha, thick)
    drawing.From, drawing.To, drawing.Color, drawing.Transparency = from, to, color, alpha
    if thick then drawing.Thickness = thick end
    on[drawing] = true
end

local function espTint(S, visible, base)
    return S.visOverride and (visible and S.visColor or S.occColor) or base
end

local Chams = { objs = {}, pool = {}, container = nil }
local CHAM_PARTS = { "Head", "Torso", "Left Arm", "Right Arm", "Left Leg", "Right Leg" }

function Chams.identity()
    if Compat.setidentity then pcall(Compat.setidentity, 7) end
end

function Chams.getContainer()
    if Chams.container and Chams.container.Parent then return Chams.container end
    Chams.identity()
    local parents = {}
    pcall(function() parents[#parents + 1] = Compat.cloneref(game:GetService("CoreGui")) end)
    pcall(function() local hui = Compat.hui() if hui then parents[#parents + 1] = hui end end)
    for _, parent in ipairs(parents) do
        local gui
        local ok = pcall(function()
            gui = Instance.new("ScreenGui")
            gui.Name = Util.randomName()
            gui.DisplayOrder = 9
            gui.IgnoreGuiInset = true
            gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
            gui.Parent = parent
        end)
        if ok and gui and gui.Parent then
            Chams.container = gui
            return gui
        end
        if gui then pcall(function() gui:Destroy() end) end
    end
    local folder = Instance.new("Folder")
    folder.Name = Util.randomName()
    if pcall(function() folder.Parent = Workspace.CurrentCamera end) and folder.Parent then
        Chams.container = folder
        return folder
    end
    return nil
end

function Chams.roundClass()
    if Chams.round == nil then
        local ok, probe = pcall(Instance.new, "CylinderHandleAdornment")
        if ok and probe then
            pcall(function() probe:Destroy() end)
            Chams.round = "CylinderHandleAdornment"
        else
            Chams.round = "SphereHandleAdornment"
        end
    end
    return Chams.round
end

function Chams.acquire(round)
    local class = round and Chams.roundClass() or "BoxHandleAdornment"
    local list = Chams.pool[class]
    local adornment = list and table.remove(list)
    if adornment then return adornment end
    local container = Chams.getContainer()
    if not container then return nil end
    Chams.identity()
    local ok, created = pcall(Instance.new, class)
    if not (ok and created) then return nil end
    created.Name = Util.randomName()
    created.AdornCullingMode = Enum.AdornCullingMode.Never
    if class == "CylinderHandleAdornment" then
        created.CFrame = CFrame.new(Vector3.zero, Vector3.new(0, 90, 0))
    end
    created.Parent = container
    return created
end

function Chams.release(adornment)
    if not adornment then return end
    pcall(function()
        adornment.Visible = false
        adornment.Adornee = nil
    end)
    local class = adornment.ClassName
    Chams.pool[class] = Chams.pool[class] or {}
    table.insert(Chams.pool[class], adornment)
end

function Chams.dropSlot(slot)
    for _, adornment in pairs(slot.layers) do Chams.release(adornment) end
    slot.layers, slot.sig = {}, nil
end

function Chams.restoreGear(entry)
    if not entry.gear then return end
    for part, original in pairs(entry.gear) do pcall(function() part.Transparency = original end) end
    entry.gear = nil
end

function Chams.stripGear(entry, rec, now)
    if now < (entry.gearAt or 0) then return end
    entry.gearAt = now + 0.5
    local weaponModel = rec.object and rec.object._weaponModel
    local body = {}
    for _, part in pairs(rec.hash) do body[part] = true end
    local gear = entry.gear or {}
    entry.gear = gear
    local ok, list = pcall(rec.model.GetDescendants, rec.model)
    if not (ok and type(list) == "table") then return end
    for _, part in ipairs(list) do
        if not body[part] and gear[part] == nil and part:IsA("BasePart") and not (weaponModel and part:IsDescendantOf(weaponModel)) then
            local okRead, original = pcall(function() return part.Transparency end)
            if okRead and type(original) == "number" then
                gear[part] = original
                pcall(function() part.Transparency = 1 end)
            end
        end
    end
end

function Chams.remove(player)
    local entry = Chams.objs[player]
    if not entry then return end
    Chams.restoreGear(entry)
    for _, slot in pairs(entry.parts) do Chams.dropSlot(slot) end
    Chams.objs[player] = nil
    Chams.hlDrop(player)
end

function Chams.hide(entry)
    Chams.restoreGear(entry)
    if entry.hidden then return end
    entry.hidden = true
    for _, slot in pairs(entry.parts) do
        slot.sig = nil
        for _, adornment in pairs(slot.layers) do adornment.Visible = false end
    end
end

function Chams.build(slot)
    local behind, visible = Chams.acquire(slot.round), Chams.acquire(slot.round)
    if not (behind and visible) then
        Chams.release(behind)
        Chams.release(visible)
        return false
    end
    behind.AlwaysOnTop, behind.ZIndex = true, 1
    visible.AlwaysOnTop, visible.ZIndex = false, -1
    slot.layers = { behind = behind, visible = visible }
    return true
end

function Chams.headDimensions()
    local size = PART_SIZES.Head
    return size.X / 2 - 0.4, size.Y
end

function Chams.style(slot, part, name, cfg, S)
    local layers = slot.layers
    local grow = S.chamGrow
    for _, adornment in pairs(layers) do adornment.Adornee = part end
    if slot.round then
        local radius, height = Chams.headDimensions()
        radius, height = radius * S.chamHead, height * S.chamHead
        if layers.behind.ClassName == "SphereHandleAdornment" then
            radius, height = math.max(radius, height / 2), height
            layers.behind.Radius, layers.visible.Radius = radius, radius + grow / 2
        else
            layers.behind.Radius, layers.behind.Height = radius, height
            layers.visible.Radius, layers.visible.Height = radius + grow / 2, height + grow
        end
    else
        local size = typeof(part.Size) == "Vector3" and part.Size or PART_SIZES[name]
        if math.min(size.X, size.Y, size.Z) < 0.05 then size = PART_SIZES[name] end
        layers.behind.Size = size
        layers.visible.Size = size + Vector3.new(grow, grow, grow)
    end
    layers.behind.Color3, layers.behind.Transparency = cfg.chamHid, cfg.chamHidT
    layers.behind.Visible = S.chamMode == "Through walls"
    layers.visible.Color3, layers.visible.Transparency, layers.visible.Visible = cfg.chamVis, cfg.chamVisT, true
    layers.visible.AlwaysOnTop = false
    if S.chamGlow == true then
        pcall(function()
            local strength = math.max(tonumber(S.chamGlowSize) or 1, 1)
            layers.visible.Color3 = cfg.chamVis:Lerp(Color3.new(1, 1, 1), math.clamp((strength - 1) / 3, 0, 0.5))
            layers.visible.Transparency = cfg.chamVisT / strength
            layers.visible.AlwaysOnTop = S.chamMode == "Through walls"
        end)
    end
end

function Chams.shown()
    for _, entry in pairs(Chams.objs) do
        if not entry.hidden then return true end
    end
    return false
end

function Chams.signature(cfg, S)
    return table.concat({
        tostring(cfg.chamVis), cfg.chamVisT, tostring(cfg.chamHid), cfg.chamHidT,
        S.chamMode, S.chamGrow, tostring(S.chamGlow), S.chamGlowSize, tostring(S.chamRound), S.chamHead,
    }, "|")
end

-- One Highlight per player, nearest first, capped: Roblox draws about 31 at once, shared with the game's
-- dropped-gun Highlights and the viewmodel shader. The game reports any Highlight added under a body model
-- (ThirdPersonObject DescendantAdded), so these live in our own folder and reach the model only through Adornee.
Chams.hl = { byPlayer = {}, pool = {}, allowed = {}, order = {}, frame = 0, any = false, home = nil }

function Chams.hlNearer(a, b)
    if a.hlRank ~= b.hlRank then return a.hlRank < b.hlRank end
    return a.hlDist < b.hlDist
end

function Chams.hlKill(slot)
    local light = slot.inst
    if light then pcall(function() light:Destroy() end) end
    for field in pairs(slot) do slot[field] = nil end
end

function Chams.hlHome()
    local H = Chams.hl
    if H.home and H.home.Parent then return H.home end
    -- Highlights left in a lost folder never draw again, so start the pool over
    for _, slot in pairs(H.byPlayer) do Chams.hlKill(slot) end
    for _, slot in ipairs(H.pool) do Chams.hlKill(slot) end
    H.pool = {}
    if H.home then pcall(function() H.home:Destroy() end) end
    H.home = nil
    Chams.identity()
    local parents = {}
    pcall(function() local hui = Compat.hui() if hui then parents[#parents + 1] = hui end end)
    pcall(function() parents[#parents + 1] = Compat.cloneref(game:GetService("CoreGui")) end)
    pcall(function() if Workspace.CurrentCamera then parents[#parents + 1] = Workspace.CurrentCamera end end)
    for _, parent in ipairs(parents) do
        local folder = Instance.new("Folder")
        folder.Name = Util.randomName()
        if pcall(function() folder.Parent = parent end) and folder.Parent then
            H.home = folder
            return folder
        end
        pcall(function() folder:Destroy() end)
    end
    return nil
end

function Chams.hlPlan(records, origin)
    local H, S = Chams.hl, ESP.S
    H.frame = H.frame + 1
    local allowed, order = H.allowed, H.order
    for player in pairs(allowed) do allowed[player] = nil end
    for index = #order, 1, -1 do order[index] = nil end
    H.any = (ESP.enemy.enabled and ESP.enemy.hl) or (ESP.team.enabled and ESP.team.hl) or false
    if not H.any then return end
    if not Chams.hlHome() then return end
    for _, rec in ipairs(records) do
        local team = rec.enemy and ESP.enemy or ESP.team
        if team.enabled and team.hl and rec.rendered and rec.model and rec.model.Parent ~= nil then
            local dist = (rec.pos - origin).Magnitude
            if dist <= team.maxdist then
                rec.hlDist, rec.hlRank = dist, (S.hlEnemyFirst and not rec.enemy) and 1 or 0
                order[#order + 1] = rec
            end
        end
    end
    table.sort(order, Chams.hlNearer)
    for index = 1, math.min(#order, S.hlCap) do allowed[order[index].player] = true end
end

-- writes only what changed; a new Highlight gets every property before Parent
function Chams.hlSet(slot, model, fill, fillT, line, lineT, depth)
    local home = Chams.hl.home
    local light = slot.inst
    if light and light.Parent ~= home then
        -- hlKill wipes every field; keep this frame's stamp or hlFinish drops the replacement straight away
        local frame = slot.frame
        Chams.hlKill(slot)
        slot.frame, light = frame, nil
    end
    if not light then
        if not home then return end
        Chams.identity()
        local ok, made = pcall(Instance.new, "Highlight")
        if not (ok and made) then return end
        made.Name = Util.randomName()
        made.Adornee, made.DepthMode = model, depth
        made.FillColor, made.FillTransparency = fill, fillT
        made.OutlineColor, made.OutlineTransparency = line, lineT
        made.Enabled = true
        made.Parent = home
        slot.inst, slot.model, slot.depth, slot.on = made, model, depth, true
        slot.fill, slot.fillT, slot.line, slot.lineT = fill, fillT, line, lineT
        return
    end
    if slot.model ~= model then light.Adornee, slot.model = model, model end
    if slot.depth ~= depth then light.DepthMode, slot.depth = depth, depth end
    if slot.fill ~= fill then light.FillColor, slot.fill = fill, fill end
    if slot.fillT ~= fillT then light.FillTransparency, slot.fillT = fillT, fillT end
    if slot.line ~= line then light.OutlineColor, slot.line = line, line end
    if slot.lineT ~= lineT then light.OutlineTransparency, slot.lineT = lineT, lineT end
    if not slot.on then light.Enabled, slot.on = true, true end
end

function Chams.hlApply(rec, cfg, S, origin, now)
    local H = Chams.hl
    if not (cfg and cfg.hl and H.allowed[rec.player]) then return end
    local slot = H.byPlayer[rec.player]
    if not slot then
        slot = table.remove(H.pool) or {}
        H.byPlayer[rec.player] = slot
    end
    slot.frame = H.frame
    local visible = true
    if cfg.hlSight then visible = Visible.entity(rec, origin, now, flag("vis_interval", 100) / 1000) end
    if visible then
        Chams.hlSet(slot, rec.model, cfg.hlFill, cfg.hlFillT, cfg.hlLine, cfg.hlLineT, S.hlDepth)
    else
        Chams.hlSet(slot, rec.model, cfg.hlHidFill, cfg.hlHidFillT, cfg.hlHidLine, cfg.hlHidLineT, S.hlDepth)
    end
end

function Chams.hlDrop(player)
    local H = Chams.hl
    local slot = H.byPlayer[player]
    if not slot then return end
    H.byPlayer[player] = nil
    local light = slot.inst
    if not (light and H.home and light.Parent == H.home) then
        Chams.hlKill(slot)
        return
    end
    -- Adornee cleared too, so a slot never stays on a corpse model
    pcall(function()
        light.Enabled = false
        light.Adornee = nil
    end)
    slot.on, slot.model, slot.frame = false, nil, nil
    H.pool[#H.pool + 1] = slot
end

-- after the record loop: frees left, dead, unrendered and over-cap players, and keeps the instance count within the cap
function Chams.hlFinish()
    local H = Chams.hl
    if not H.any then
        Chams.hlClear()
        return
    end
    local kept = 0
    for player, slot in pairs(H.byPlayer) do
        if slot.frame ~= H.frame then Chams.hlDrop(player) else kept = kept + 1 end
    end
    local pool = H.pool
    while #pool > 0 and #pool + kept > ESP.S.hlCap do Chams.hlKill(table.remove(pool)) end
end

function Chams.hlClear()
    local H = Chams.hl
    if not (H.home or next(H.byPlayer) or #H.pool > 0) then return end
    for _, slot in pairs(H.byPlayer) do Chams.hlKill(slot) end
    for _, slot in ipairs(H.pool) do Chams.hlKill(slot) end
    H.byPlayer, H.pool = {}, {}
    for player in pairs(H.allowed) do H.allowed[player] = nil end
    local home = H.home
    H.home = nil
    if home then pcall(function() home:Destroy() end) end
end

function Chams.update(rec, cfg, S)
    local entry = Chams.objs[rec.player]
    local want = cfg and cfg.chams and rec.rendered and rec.model and rec.model.Parent ~= nil
    if not want then
        if entry then Chams.hide(entry) end
        return
    end
    if not entry then
        entry = { parts = {} }
        Chams.objs[rec.player] = entry
    end
    entry.hidden = false
    if S.chamGear then
        Chams.stripGear(entry, rec, os.clock())
    else
        Chams.restoreGear(entry)
    end
    local sig = cfg.chamSig or Chams.signature(cfg, S)
    Chams.identity()
    for _, name in ipairs(CHAM_PARTS) do
        local part = rec.hash[name]
        local slot = entry.parts[name]
        if not (part and part.Parent) then
            if slot then
                Chams.dropSlot(slot)
                entry.parts[name] = nil
            end
        else
            local round = name == "Head" and S.chamRound
            if slot and slot.round ~= round then
                Chams.dropSlot(slot)
                entry.parts[name] = nil
                slot = nil
            end
            if not slot then
                slot = { round = round, layers = {} }
                entry.parts[name] = slot
            end
            local built = slot.layers.visible
            if built and not (built.Parent and slot.layers.behind.Parent) then slot.layers, slot.sig = {}, nil end
            if not slot.layers.visible and not Chams.build(slot) then return end
            if slot.adornee ~= part or slot.sig ~= sig then
                slot.adornee, slot.sig = part, sig
                Chams.style(slot, part, name, cfg, S)
            else
                local layers = slot.layers
                if layers.visible.Adornee ~= part then layers.visible.Adornee = part end
                if layers.behind.Adornee ~= part then layers.behind.Adornee = part end
            end
        end
    end
end

function ESP.draw(cam, o, rec, cfg, S, now, origin, visible, dist, viewport, center)
    local x, y, w, h = ESP.bounds(cam, rec, S.static)
    local onScreen = x and (x + w > 0 and x < viewport.X and y + h > 0 and y < viewport.Y)

    if not onScreen then
        local showArrow = cfg.oov
        if showArrow then
            o.hidden = false
            local rel = Stretch.cf(cam):PointToObjectSpace(rec.pos)
            local flat = Vector2.new(rel.X, rel.Z)
            if flat.Magnitude < 0.001 then flat = Vector2.new(0, 1) end
            local direction = flat.Unit
            local radius = (S.oovRadius / 100) * math.min(viewport.X, viewport.Y) * 0.5
            local size = S.oovSize
            local tip = center + direction * radius
            local side = Vector2.new(-direction.Y, direction.X)
            local base = tip - direction * size * 1.3
            local a, b, c = tip, base + side * size * 0.6, base - side * size * 0.6
            local color = S.visOverride and (visible and S.visColor or S.occColor) or cfg.oovColor
            o.arrow.PointA, o.arrow.PointB, o.arrow.PointC = a, b, c
            o.arrow.Color, o.arrow.Transparency, o.arrow.Visible = color, cfg.oovA, true
            o.arrowEdge.PointA, o.arrowEdge.PointB, o.arrowEdge.PointC = a, b, c
            o.arrowEdge.Transparency, o.arrowEdge.Visible = cfg.oovA, S.outline
            if not o.arrowOnly then
                o.arrowOnly = true
                for _, drawing in ipairs(o.all) do
                    if drawing ~= o.arrow and drawing ~= o.arrowEdge then drawing.Visible = false end
                end
            end
        else
            ESP.hide(o)
        end
        return
    end

    o.hidden, o.arrowOnly = false, false
    local on = o.on

    if o.sig ~= S.font * 100 + S.size then
        o.sig = S.font * 100 + S.size
        for _, t in ipairs({ o.hpText, o.name, o.dist, o.weapon }) do t.Font, t.Size = S.font, S.size end
    end

    if cfg.fill then
        if S.gradient then
            local colors = o.gradColors
            if o.gradFrom ~= cfg.fillColor or o.gradTo ~= S.fill2 then
                o.gradFrom, o.gradTo = cfg.fillColor, S.fill2
                for index = 1, STRIPS do colors[index] = Util.lerpColor(cfg.fillColor, S.fill2, (index - 0.5) / STRIPS) end
            end
            local stripH = h / STRIPS
            for index = 1, STRIPS do
                local strip = o.strips[index]
                strip.Position = Vector2.new(x, y + math.floor((index - 1) * stripH))
                strip.Size = Vector2.new(w, math.ceil(stripH))
                strip.Color = colors[index]
                strip.Transparency = cfg.fillA
                on[strip] = true
            end
        else
            o.fill.Position, o.fill.Size = Vector2.new(x, y), Vector2.new(w, h)
            o.fill.Color, o.fill.Transparency = cfg.fillColor, cfg.fillA
            on[o.fill] = true
        end
    end

    local boxColor = espTint(S, visible, cfg.boxColor)
    local full = cfg.box and S.boxStyle == "Full"
    local corners = cfg.box and S.boxStyle ~= "Full"
    if full then
        o.box.Position, o.box.Size, o.box.Color, o.box.Transparency = Vector2.new(x, y), Vector2.new(w, h), boxColor, cfg.boxA
        o.outer.Position, o.outer.Size = Vector2.new(x - 1, y - 1), Vector2.new(w + 2, h + 2)
        o.inner.Position, o.inner.Size = Vector2.new(x + 1, y + 1), Vector2.new(w - 2, h - 2)
        on[o.box] = true
        if S.outline then on[o.outer], on[o.inner] = true, true end
    end
    if corners then
        local len = math.max(4, math.floor(w * 0.28))
        local lenV = math.max(4, math.floor(h * 0.2))
        for index, segment in ipairs(CORNER_SEGMENTS) do
            local fx, fy = x + w * segment[1], y + h * segment[2]
            local from, to = Vector2.new(fx, fy), Vector2.new(fx + len * segment[3], fy + lenV * segment[4])
            if S.outline then
                o.cornerEdges[index].From, o.cornerEdges[index].To = from, to
                on[o.cornerEdges[index]] = true
            end
            setLine(on, o.corners[index], from, to, boxColor, cfg.boxA, 1)
        end
    end

    if cfg.hp or cfg.hpNum then
        local frac = ESP.smoothHealth(o, math.clamp(rec.health / math.max(rec.maxHealth, 1), 0, 1), now)
        local left = S.hpSide == "Left"
        local barX = left and (x - 6) or (x + w + 3)
        local barH = math.max(1, math.floor(h * frac))
        if cfg.hp then
            local color
            if frac > 0.5 then color = Util.lerpColor(S.hpMid, cfg.hpFull, (frac - 0.5) * 2)
            else color = Util.lerpColor(cfg.hpLow, S.hpMid, frac * 2) end
            o.hpBack.Position, o.hpBack.Size = Vector2.new(barX - 1, y - 1), Vector2.new(5, h + 2)
            o.hpBar.Position, o.hpBar.Size = Vector2.new(barX, y + h - barH), Vector2.new(3, barH)
            o.hpBar.Color, o.hpBar.Transparency = color, 1
            on[o.hpBack], on[o.hpBar] = true, true
        end
        if cfg.hpNum then
            local textX = left and (barX - 11) or (barX + 14)
            o.hpText.Text = tostring(math.floor(rec.health + 0.5))
            local lowest = math.max(y - 2, y + h - S.size)
            o.hpText.Position = Vector2.new(textX, math.clamp(y + h - barH - math.floor(S.size / 2), y - 2, lowest))
            o.hpText.Color, o.hpText.Transparency = cfg.hpNumColor, cfg.hpNumA
            on[o.hpText] = true
        end
    end

    if cfg.name then
        if o.nameFrom ~= rec.name or o.nameCase ~= S.case then
            o.nameFrom, o.nameCase = rec.name, S.case
            o.nameText = caseText(S.case, string.sub(rec.name, 1, 30))
        end
        o.name.Text = o.nameText
        o.name.Position = Vector2.new(x + w / 2, y - S.size - 3)
        o.name.Color, o.name.Transparency = cfg.nameColor, cfg.nameA
        on[o.name] = true
    end
    local lineY = y + h + 2
    if cfg.dist then
        local meters = math.floor(dist * STUDS_TO_M)
        if o.distFrom ~= meters or o.distCase ~= S.case then
            o.distFrom, o.distCase = meters, S.case
            o.distText = caseText(S.case, meters .. "m")
        end
        o.dist.Text = o.distText
        o.dist.Position = Vector2.new(x + w / 2, lineY)
        o.dist.Color, o.dist.Transparency = cfg.distColor, cfg.distA
        on[o.dist] = true
        lineY = lineY + S.size + 1
    end
    if cfg.weapon and rec.weaponName then
        local mode = S.weaponDisplay
        local icon = false
        if mode ~= "Text" then
            local top = mode == "Both" and lineY + S.size + 1 or lineY
            icon = Icons.place(o.weaponIcon, Icons.weaponKey(rec.weaponName, rec.weaponObject), x + w / 2, top + 7, 60, 13, cfg.weaponColor, cfg.weaponA)
            if icon then on[o.weaponIcon] = true end
        end
        if mode ~= "Icon" or not icon then
            o.weapon.Text = caseText(S.case, tostring(rec.weaponName))
            o.weapon.Position = Vector2.new(x + w / 2, lineY)
            o.weapon.Color, o.weapon.Transparency = cfg.weaponColor, cfg.weaponA
            on[o.weapon] = true
        end
    end

    if cfg.skeleton then
        local points = ESP.bonePoints(rec.hash, o.points)
        if points then
            local color = espTint(S, visible, cfg.skeletonColor)
            local frame = Stretch.cf(cam)
            local depth, screen, front = o.depth, o.screen, o.front
            for name in pairs(screen) do screen[name], front[name], depth[name] = nil, nil, nil end
            for name, world in pairs(points) do depth[name] = -frame:PointToObjectSpace(world).Z end
            for index, bone in ipairs(BONES) do
                local first, second = bone[1], bone[2]
                local a, b = points[first], points[second]
                if a and b then
                    local da, db = depth[first], depth[second]
                    local pa, pb
                    if da < NEAR_PLANE or db < NEAR_PLANE then
                        local ca, cb = ESP.clip(cam, a, b)
                        if ca then pa, pb = Draw.project(cam, ca), Draw.project(cam, cb) end
                    else
                        if not screen[first] then screen[first], front[first] = Draw.project(cam, a) end
                        if not screen[second] then screen[second], front[second] = Draw.project(cam, b) end
                        pa, pb = screen[first], screen[second]
                    end
                    if pa then
                        if S.skelOutline then setLine(on, o.boneEdges[index], pa, pb, BLACK, cfg.skeletonA, S.skelThick + 2) end
                        setLine(on, o.bones[index], pa, pb, color, cfg.skeletonA, S.skelThick)
                    end
                end
            end
            local fillRadius = S.skelJoints and S.skelThick + 0.75 or S.skelThick / 2
            if S.skelOutline or S.skelJoints or S.skelThick >= 2 then
                for index, name in ipairs(CAP_POINTS) do
                    local world = points[name]
                    if world then
                        if not screen[name] then screen[name], front[name] = Draw.project(cam, world) end
                        if front[name] then
                            local point = screen[name]
                            if S.skelOutline then
                                local edge = o.capEdges[index]
                                edge.Position, edge.Radius, edge.Transparency = point, fillRadius + 1, cfg.skeletonA
                                on[edge] = true
                            end
                            local fill = o.capFills[index]
                            fill.Position, fill.Radius, fill.Color, fill.Transparency = point, fillRadius, color, cfg.skeletonA
                            on[fill] = true
                        end
                    end
                end
            end
        end
    end

    local headPoint, headFront = Draw.project(cam, rec.head.Position)
    if cfg.dot and headFront then
        local radius = math.clamp(h * 0.09, 2, 12)
        o.dot.Position, o.dot.Radius, o.dot.Color, o.dot.Transparency = headPoint, radius, espTint(S, visible, cfg.dotColor), cfg.dotA
        o.dotEdge.Position, o.dotEdge.Radius = headPoint, radius
        on[o.dot] = true
        if S.outline then on[o.dotEdge] = true end
    end
    if cfg.view and headFront then
        local tip, tipFront = Draw.project(cam, rec.head.Position + rec.head.CFrame.LookVector * S.viewLen)
        if tipFront then setLine(on, o.view, headPoint, tip, espTint(S, visible, cfg.viewColor), cfg.viewA, 1) end
    end

    if cfg.tracer then
        local from
        if S.tracerOrigin == "Center" then from = center
        elseif S.tracerOrigin == "Top" then from = Vector2.new(viewport.X / 2, 0)
        elseif S.tracerOrigin == "Mouse" then from = UserInputService:GetMouseLocation()
        else from = Vector2.new(viewport.X / 2, viewport.Y) end
        setLine(on, o.tracer, from, Vector2.new(x + w / 2, y + h), espTint(S, visible, cfg.tracerColor), cfg.tracerA, S.tracerThick)
    end

    for _, drawing in ipairs(o.all) do
        if on[drawing] then
            on[drawing] = nil
            drawing.Visible = true
        else
            drawing.Visible = false
        end
    end
end

function ESP.chams(rec, cfg, S)
    local ok, problem = pcall(Chams.update, rec, cfg, S)
    if not ok then Util.note("cham:" .. tostring(problem), "chams (" .. tostring(rec.name) .. "):", problem) end
end

function ESP.processRecord(cam, rec, now, origin, viewport, center)
    local S = ESP.S
    local cfg = rec.enemy and ESP.enemy or ESP.team
    local o = ESP.objects[rec.player]
    if not o then
        o = ESP.make()
        ESP.objects[rec.player] = o
    end
    ESP.seen[rec.player] = true
    o.lastSeen = now

    local dist = (rec.pos - origin).Magnitude
    if not cfg.enabled or dist > cfg.maxdist then
        ESP.hide(o)
        ESP.chams(rec, nil, S)
        return
    end
    local visible = false
    if rec.rendered and S.visOverride then
        visible = Visible.entity(rec, origin, now, flag("vis_interval", 100) / 1000)
    end
    ESP.chams(rec, cfg, S)
    Util.guard("hlchams", Chams.hlApply, rec, cfg, S, origin, now)
    ESP.draw(cam, o, rec, cfg, S, now, origin, visible, dist, viewport, center)
end

function ESP.step(cam, now, records)
    ESP.readSettings()
    ESP.readTeam("esp_enemy_", ESP.enemy)
    ESP.readTeam("esp_team_", ESP.team)
    for _, cfg in ipairs({ ESP.enemy, ESP.team }) do
        local ok, sig = pcall(Chams.signature, cfg, ESP.S)
        cfg.chamSig = ok and sig or nil
    end
    local origin = Game.eye(cam).Position
    Util.guard("hlchams", Chams.hlPlan, records, origin)
    local viewport = cam.ViewportSize
    local center = viewport / 2
    local seen = ESP.seen
    for player in pairs(seen) do seen[player] = nil end
    for _, rec in ipairs(records) do
        local ok, problem = pcall(ESP.processRecord, cam, rec, now, origin, viewport, center)
        if not ok then
            local o = ESP.objects[rec.player]
            if o then ESP.hide(o) end
            Util.note("esp:" .. tostring(problem), "esp (" .. tostring(rec.name) .. "):", problem)
        end
    end
    for player, o in pairs(ESP.objects) do
        if not ESP.seen[player] then
            ESP.hide(o)
            Chams.remove(player)
            if now - (o.lastSeen or 0) > 1.5 then
                ESP.destroy(o)
                ESP.objects[player] = nil
            end
        end
    end
    Util.guard("hlchams", Chams.hlFinish)
end

function ESP.clear()
    for _, o in pairs(ESP.objects) do ESP.hide(o) end
    for player in pairs(Chams.objs) do Chams.remove(player) end
    Chams.hlClear()
end

Util.onUnload(function()
    for _, o in pairs(ESP.objects) do ESP.destroy(o) end
    ESP.objects = {}
    for player in pairs(Chams.objs) do Chams.remove(player) end
    Chams.hlClear()
    for _, list in pairs(Chams.pool) do
        for _, adornment in ipairs(list) do pcall(function() adornment:Destroy() end) end
    end
    Chams.pool = {}
    if Chams.container then pcall(function() Chams.container:Destroy() end) end
end)

local Items = { drops = {}, grenades = {}, texts = {}, images = {}, nextScan = 0 }

function Items.scan(now)
    if now < Items.nextScan then return end
    Items.nextScan = now + 0.25
    local ignore = Workspace:FindFirstChild("Ignore")
    local drops, grenades = {}, {}
    if ignore then
        local gunDrop = ignore:FindFirstChild("GunDrop")
        if gunDrop then
            for _, child in ipairs(gunDrop:GetChildren()) do
                if #drops < 60 then drops[#drops + 1] = child end
            end
        end

        local misc = ignore:FindFirstChild("Misc")
        if misc then
            for _, child in ipairs(misc:GetChildren()) do
                if child.Name == "Trigger" and child:IsA("BasePart") and child:FindFirstChild("Ticking") then
                    grenades[#grenades + 1] = child
                end
            end
        end
    end
    Items.drops, Items.grenades = drops, grenades
end

function Items.position(instance)
    local ok, position = pcall(function()
        if instance:IsA("Model") then return instance:GetPivot().Position end
        return instance.Position
    end)
    if ok and typeof(position) == "Vector3" then return position end
    return nil
end

function Items.step(cam, now)
    local used = 0
    if flag("item_drops", false) then
        Items.scan(now)
        local origin = Game.eye(cam).Position
        local color, alpha, maxDistance = flag("item_drops_color", WHITE), Util.opacity("item_drops_color"), flag("item_dist", 300)
        local display = flag("item_drops_display", "Text")
        for _, instance in ipairs(Items.drops) do
            local position = instance.Parent and Items.position(instance)
            local distance = position and (position - origin).Magnitude
            if distance and distance <= maxDistance then
                local point, front = Draw.project(cam, position)
                if front then
                    used = used + 1
                    local text = Items.texts[used]
                    if not text then
                        text = Draw.text(13, 7)
                        Items.texts[used] = text
                    end
                    local image = Items.images[used]
                    if not image then
                        image = Draw.image(7)
                        Items.images[used] = image
                    end
                    local size = ESP.S.size or 13
                    local mode = display
                    local icon = false
                    if mode ~= "Text" then
                        icon = Icons.place(image, Icons.weaponKey(tostring(instance.Name)), point.X, point.Y, 60, 13, color, alpha)
                    end
                    if not icon then image.Visible = false end
                    local meters = math.floor(distance * STUDS_TO_M) .. "m"
                    text.Font, text.Size = ESP.S.font or 2, size
                    text.Text = mode == "Text" and (tostring(instance.Name) .. " " .. meters) or (icon and mode == "Icon" and meters) or (tostring(instance.Name) .. " " .. meters)
                    text.Position = Vector2.new(point.X, point.Y + (icon and 8 or 0))
                    text.Color, text.Transparency, text.Visible = color, alpha, true
                end
            end
        end
    end
    for index = used + 1, #Items.texts do Items.texts[index].Visible = false end
    for index = used + 1, #Items.images do Items.images[index].Visible = false end
end

local World = { orig = {}, sky = nil, ownSky = nil, atmos = nil, ownAtmos = false, fx = {}, fov = {}, clouds = {}, weather = { cells = {} }, hour = nil, hue = 0, angle = 0 }

local SKY_FACES = { "SkyboxUp", "SkyboxDn", "SkyboxFt", "SkyboxBk", "SkyboxLf", "SkyboxRt" }
local SKY_PRESETS = {
    ["Afternoon"] = { "162001926", "161998893", "162001897", "162001887", "162001904", "162001919" },
    ["Aesthetic Mountains"] = { "15470207755", "15470151245", "15470200128", "15470198023", "15470202648", "15470204862" },
    ["Better Night"] = { "15470303050", "15470291746", "15470294431", "15470289121", "15470297162", "15470299887" },
    ["Blue Space"] = { "367149078", "367147970", "366731193", "366731024", "366731613", "366731514" },
    ["Cloudy"] = { "246480504", "246480523", "246480105", "246480323", "246480549", "246480565" },
    ["Dawn"] = { "323478865", "323481190", "323480314", "323479840", "323480786", "323480131" },
    ["Dusk"] = { "9778106496", "9778110864", "9778101192", "9778108979", "9778103329", "9778104889" },
    ["Earth"] = { "15753304473", "15753362674", "15753305823", "15753305495", "15753310707", "15753304774" },
    ["Ethereal"] = { "16823395515", "16823388586", "16823390254", "16823386986", "16823392344", "16823394120" },
    ["Galaxy"] = { "2049518578", "2049519279", "2049519882", "2049520382", "2049522478", "2049521207" },
    ["Heaven"] = { "7951703855", "7951706908", "7951694757", "7951826533", "7951697216", "7951700251" },
    ["Hell"] = { "11730857150", "11730842997", "11730849615", "11730840088", "11730852920", "11730855491" },
    ["Jungle"] = { "525546479", "525544628", "525548536", "525546178", "525550171", "525545319" },
    ["Lunar Night"] = { "187712111", "187712428", "187712836", "187713366", "187713755", "187714525" },
    ["Milkyway"] = { "137817405681365", "108406529909981", "104400530594543", "129876530632297", "73372229972523", "87408857415924" },
    ["Mountains"] = { "48015387", "48015300", "368388290", "368385273", "368390615", "368385190" },
    ["Nebula"] = { "171448889", "171448902", "171448848", "171448875", "171448933", "171448925" },
    ["Night"] = { "12064131", "12064152", "12064121", "12064107", "12063984", "12064115" },
    ["Ocean Sky"] = { "11854708161", "11854687121", "11854693863", "11854686548", "11854696162", "11854698541" },
    ["Pink Clouds"] = { "271077958", "271077243", "271042556", "271042516", "271042310", "271042467" },
    ["Purple Night"] = { "5084576400", "5260653793", "5260817288", "5260808177", "5260800833", "5260811073" },
    ["Red Dusk"] = { "136208328681929", "123407860042117", "132624761762466", "85146619291315", "102069641249982", "136526747107728" },
    ["Redshift"] = { "401664936", "401664862", "401664960", "401664839", "401664881", "401664901" },
    ["Saturn"] = { "1898736761", "1898727189", "1898722814", "1898724755", "1898729298", "1898741025" },
    ["Solid Black"] = { "2013298", "2013298", "2013298", "2013298", "2013298", "2013298" },
    ["Space"] = { "155441905", "155441905", "155441905", "155441905", "155441905", "155441905" },
    ["Storm"] = { "171410789", "171410792", "171410775", "171410784", "171410807", "171410798" },
    ["Sunset"] = { "264907379", "264907909", "264909420", "264908339", "264909758", "264908886" },
    ["Underworld"] = { "171561009", "171561019", "171560968", "171560994", "171561065", "171561026" },
    ["Winter"] = { "155674931", "155674246", "155657609", "155657655", "155657671", "155657619" },
}
local SKY_ORDER = { "Afternoon", "Aesthetic Mountains", "Better Night", "Blue Space", "Cloudy", "Dawn", "Dusk", "Earth", "Ethereal", "Galaxy", "Heaven", "Hell", "Jungle", "Lunar Night", "Milkyway", "Mountains", "Nebula", "Night", "Ocean Sky", "Pink Clouds", "Purple Night", "Red Dusk", "Redshift", "Saturn", "Solid Black", "Space", "Storm", "Sunset", "Underworld", "Winter" }
local SKY_MODELS = {
    ["Sunless Blue Sky"] = "591067775",
    ["Sky-Realistic"] = "10256505900",
    ["Classic Roblox Sky"] = "339406852",
    ["Old Roblox Sky"] = "8539737017",
    ["Clouds Skybox"] = "3146864089",
    ["Realistic Skybox"] = "8238531417",
    ["Tropical Sunset"] = "169210648",
    ["Flaming Sunset (Jegabert)"] = "415691475",
    ["Sunset Skybox"] = "3017752195",
    ["Pink Sky"] = "12635340429",
    ["Nebula / Pink Galaxy"] = "13581482229",
    ["Starry Night"] = "911025794",
    ["Sparkling Night Sky"] = "10610570551",
    ["Epic Night Skybox"] = "143962526",
    ["Moon Night Sky"] = "15536138513",
    ["Dark Forest Sky"] = "18618123674",
    ["Realistic Space Skybox"] = "136402262",
    ["Space Sky (2011)"] = "61320635",
    ["Space Sky HD"] = "16262385808",
    ["Dark Storm Sky"] = "5098791091",
    ["Dark Green Sky"] = "566612745",
    ["Anime Sky Cloud Aesthetic"] = "118492785282531",
}
local SKY_MODEL_ORDER = { "Sunless Blue Sky", "Sky-Realistic", "Classic Roblox Sky", "Old Roblox Sky", "Clouds Skybox", "Realistic Skybox", "Tropical Sunset", "Flaming Sunset (Jegabert)", "Sunset Skybox", "Pink Sky", "Nebula / Pink Galaxy", "Starry Night", "Sparkling Night Sky", "Epic Night Skybox", "Moon Night Sky", "Dark Forest Sky", "Realistic Space Skybox", "Space Sky (2011)", "Space Sky HD", "Dark Storm Sky", "Dark Green Sky", "Anime Sky Cloud Aesthetic" }
local SKY_CHOICES = {}
for index, name in ipairs(SKY_ORDER) do SKY_CHOICES[index] = name end
for _, name in ipairs(SKY_MODEL_ORDER) do SKY_CHOICES[#SKY_CHOICES + 1] = name end
for _, name in ipairs({ "Custom", "Custom faces", "Single image", "Saved set", "Store asset" }) do SKY_CHOICES[#SKY_CHOICES + 1] = name end
local SKY_EXTRA = { "SunTextureId", "MoonTextureId", "StarCount", "SunAngularSize", "MoonAngularSize", "CelestialBodiesShown" }
local MODEL_LIGHT = {
    Atmosphere = { "Density", "Offset", "Color", "Decay", "Glare", "Haze" },
    BloomEffect = { "Intensity", "Size", "Threshold" },
    ColorCorrectionEffect = { "TintColor", "Saturation", "Contrast", "Brightness" },
    SunRaysEffect = { "Intensity", "Spread" },
}
local MODEL_FX = { BloomEffect = "model_bloom", ColorCorrectionEffect = "model_cc", SunRaysEffect = "model_rays" }
local ATMOS_PRESETS = {
    ["Clear Day"] = { 0.3, 0.25, { 199, 199, 199 }, { 106, 112, 125 }, 0, 0 },
    ["Hazy Afternoon"] = { 0.107, 0.143, { 138, 139, 166 }, { 250, 235, 235 }, 0.89, 0.36 },
    ["Golden Sunset"] = { 0.45, 0.28, { 255, 180, 130 }, { 130, 80, 50 }, 0.25, 1.4 },
    ["Moonlit Night"] = { 0.38, 0.3, { 90, 100, 140 }, { 40, 40, 70 }, 0, 1.4 },
    ["Neon Dream"] = { 0.25, 0.3, { 255, 200, 220 }, { 240, 150, 190 }, 1.5, 1 },
    ["Storm Front"] = { 0.55, 0, { 150, 155, 165 }, { 70, 75, 85 }, 0, 3 },
    ["Deep Space"] = { 0.12, 1, { 30, 30, 50 }, { 10, 10, 25 }, 0, 0 },
}
local ATMOS_ORDER = { "Clear Day", "Hazy Afternoon", "Golden Sunset", "Moonlit Night", "Neon Dream", "Storm Front", "Deep Space" }

local CELL = 28
local SMOKE = "rbxasset://textures/particles/smoke_main.dds"
local SPARK = "rbxasset://textures/particles/sparkles_main.dds"
local SNOW_WHITE = Color3.fromRGB(255, 255, 255)
local WEATHER = {
    Snow = { layers = {
        { texture = SMOKE, color = SNOW_WHITE, alpha = 0.15, count = 90, speed = { 6, 10 }, size = { 0.35, 0.25 }, spread = 0.4, spin = true },
        { texture = SPARK, color = SNOW_WHITE, alpha = 0.35, count = 25, speed = { 5, 8 }, size = { 0.2, 0.15 }, spread = 0.6, spin = true },
    } },
    Rain = { layers = {
        { texture = SMOKE, color = Color3.fromRGB(190, 205, 230), alpha = 0.35, count = 170, speed = { 70, 90 }, size = { 0.12, 0.1 }, spread = 0.05, parallel = true },
    } },
    Blizzard = { layers = {
        { texture = SMOKE, color = SNOW_WHITE, alpha = 0.1, count = 220, speed = { 18, 28 }, size = { 0.3, 0.2 }, spread = 0.8, spin = true, wind = 1.5, push = 6 },
        { texture = SMOKE, color = Color3.fromRGB(235, 240, 250), alpha = 0.75, count = 14, speed = { 14, 22 }, size = { 3, 5 }, spread = 1, spin = true, wind = 1.5, push = 6 },
    } },
    Ash = { layers = {
        { texture = SMOKE, color = Color3.fromRGB(120, 120, 120), alpha = 0.3, count = 60, speed = { 2, 4 }, size = { 0.3, 0.2 }, spread = 0.8, spin = true, wind = 1.5 },
        { texture = SMOKE, color = Color3.fromRGB(60, 60, 60), alpha = 0.5, count = 20, speed = { 1.5, 3 }, size = { 0.5, 0.3 }, spread = 1, spin = true, wind = 1.5 },
    } },
    Leaves = { layers = {
        { texture = SMOKE, color = Color3.fromRGB(190, 120, 40), alpha = 0.1, count = 16, speed = { 3, 5 }, size = { 0.55, 0.4 }, spread = 1.2, spin = true, wind = 1.6 },
        { texture = SMOKE, color = Color3.fromRGB(120, 150, 50), alpha = 0.1, count = 10, speed = { 3, 5 }, size = { 0.5, 0.35 }, spread = 1.2, spin = true, wind = 1.6 },
    } },
    Petals = { layers = {
        { texture = SMOKE, color = Color3.fromRGB(255, 170, 200), alpha = 0.1, count = 24, speed = { 2, 3.5 }, size = { 0.4, 0.3 }, spread = 1, spin = true, wind = 1.4 },
    } },
    Fireflies = { maxH = 9, layers = {
        { texture = SPARK, color = Color3.fromRGB(200, 255, 100), alpha = 0.1, count = 7, speed = { 0.6, 1.4 }, size = { 0.35, 0.25 }, spread = 1.5, life = { 5, 7 }, light = 1, wind = 0.3 },
    } },
    Sandstorm = { layers = {
        { texture = SMOKE, color = Color3.fromRGB(205, 170, 110), alpha = 0.55, count = 150, speed = { 3, 6 }, size = { 2.5, 3.5 }, spread = 1, spin = true, wind = 1, push = 22 },
        { texture = SMOKE, color = Color3.fromRGB(180, 145, 90), alpha = 0.3, count = 120, speed = { 2, 5 }, size = { 0.4, 0.3 }, spread = 1, wind = 1, push = 26 },
    } },
    Embers = { rise = true, layers = {
        { texture = SPARK, color = Color3.fromRGB(255, 130, 40), alpha = 0.05, count = 28, speed = { 3, 7 }, size = { 0.25, 0.1 }, spread = 25, life = { 2.5, 4 }, light = 1, accel = 2, wind = 0.8 },
    } },
    ['Fog bank'] = { maxH = 6, layers = {
        { texture = SMOKE, color = Color3.fromRGB(205, 210, 215), alpha = 0.88, count = 6, speed = { 0.2, 0.5 }, size = { 14, 20 }, spread = 1, spin = true, life = { 8, 10 }, wind = 0.4 },
    } },
}
local WEATHER_NAMES = { "Snow", "Rain", "Blizzard", "Ash", "Leaves", "Petals", "Fireflies", "Sandstorm", "Embers", "Fog bank" }

local function propGet(object, prop)
    local ok, value = pcall(function() return object[prop] end)
    if ok then return value end
    return nil
end

local function propSet(object, prop, value)
    pcall(function() object[prop] = value end)
end

local want = {}
local function put(object, prop, value)
    if not object then return end
    want[object] = want[object] or {}
    want[object][prop] = value
end
local function on(name) return Flags[name] end
local function val(name) return Flags[name] end

local function assign(object, prop, value)
    if object[prop] ~= value then object[prop] = value end
end

local function effect(key, class, enabled)
    local object = World.fx[key]
    if not (object and object.Parent) then
        if not enabled then return nil end
        object = Instance.new(class)
        object.Name = Util.randomName()
        object.Parent = Lighting
        World.fx[key] = object
    end
    assign(object, "Enabled", enabled)
    return object
end

local function tune(key, class, flagName, set)
    local enabled = on(flagName) == true
    local object = effect(key, class, enabled)
    if object and enabled then set(object) end
end

local SKY_FIELDS = { "world_sky_f_up", "world_sky_f_dn", "world_sky_f_ft", "world_sky_f_bk", "world_sky_f_lf", "world_sky_f_rt" }
World.skyTex, World.hidden = {}, {}

function World.parseAsset(text)
    local s = tostring(text or ""):match("^%s*(.-)%s*$")
    if s == "" then return nil end
    local lower = s:lower()
    local number = lower:match("^rbxassetid://(%d+)")
    if number then return "rbxassetid://" .. number end
    if lower:match("^rbx%a*://") then return s end
    if lower:match("^https?://") then
        number = lower:match("[?&]id=(%d+)") or lower:match("/library/(%d+)") or lower:match("/catalog/(%d+)") or lower:match("/asset/(%d+)") or lower:match("/(%d%d%d+)")
    else
        number = lower:match("^%D*(%d+)%D*$")
    end
    if number then return "rbxassetid://" .. number end
    return nil
end

function World.expandIds(text)
    local ids, count = {}, 0
    for token in string.gmatch(tostring(text or ""), "[^%s,;|]+") do
        count = count + 1
        ids[count] = World.parseAsset(token) or false
    end
    if count == 1 then
        if not ids[1] then return nil end
        return { ids[1], ids[1], ids[1], ids[1], ids[1], ids[1] }
    end
    if count ~= 6 then return nil end
    for index = 1, 6 do if not ids[index] then ids[index] = nil end end
    return ids
end

function World.savedSets()
    local sets, names, direct = {}, {}, {}
    for entry in string.gmatch(tostring(val("world_sky_saved") or ""), "[^;]+") do
        local name, list, mark = entry:match("^([^|]+)|([^|]+)|?([^|]*)$")
        local ids = name and World.expandIds(list)
        if ids and not sets[name] then
            sets[name], direct[name] = ids, mark == "tex"
            names[#names + 1] = name
        end
    end
    return sets, names, direct
end

function World.setLine(name, ids, direct)
    return name .. "|" .. table.concat(ids, ",") .. (direct and "|tex" or "")
end

function World.skyIds()
    local choice = val("world_sky_box")
    if choice == "Custom" then
        return World.expandIds(val("world_sky_custom")), true
    elseif choice == "Custom faces" then
        local ids, any = {}, false
        for index, flagName in ipairs(SKY_FIELDS) do
            ids[index] = World.parseAsset(val(flagName))
            any = any or ids[index] ~= nil
        end
        return any and ids or nil, true
    elseif choice == "Single image" then
        local id = World.parseAsset(val("world_sky_single"))
        return id and { id, id, id, id, id, id } or nil, true
    elseif choice == "Saved set" then
        local sets, _, direct = World.savedSets()
        local name = val("world_sky_saved_pick")
        return sets[name], not direct[name]
    end
    if choice == "Store asset" or SKY_MODELS[choice] then
        local modelId = World.modelId(choice)
        local entry = modelId and World.skyModel(modelId)
        if entry then return entry.faces, false, entry end
        local hold = World.skyHold
        if hold then return hold.ids, hold.custom, hold.entry end
        return World.gameFaces(), false
    end
    local preset = SKY_PRESETS[choice]
    if not preset then return nil end
    local ids = {}
    for index = 1, 6 do ids[index] = "rbxassetid://" .. preset[index] end
    return ids, false
end

function World.notify(text)
    pcall(function() UI.notify(text, 6) end)
end

World.models, World.modelJobs = {}, {}

function World.skyNote(id, text, duration)
    Util.notify({ Title = "Skybox", Text = text, Duration = duration or 6, Id = "sky_asset_" .. tostring(id) })
end

function World.skyDebug(text)
    if on("world_sky_debug") or on("misc_debug_kills") then print("[Aster sky] " .. text) end
end

function World.fetchAsset(url)
    local loaders = {
        { "GetObjects", function() return game:GetObjects(url) end },
        { "LoadLocalAsset", function() return game:GetService("InsertService"):LoadLocalAsset(url) end },
    }
    if type(getobjects) == "function" then
        loaders[3] = { "getobjects", function() return getobjects(url) end }
    end
    local reasons = {}
    for _, loader in ipairs(loaders) do
        local ok, result = pcall(loader[2])
        if ok and result ~= nil and propGet(result, "ClassName") ~= nil then result = { result } end
        if ok and type(result) == "table" and result[1] ~= nil then return result, loader[1] end
        local reason = ok and "empty" or tostring(result):gsub("^.-:%d+: ", "")
        reasons[#reasons + 1] = loader[1] .. " " .. reason:sub(1, 60)
    end
    return nil, table.concat(reasons, "; ")
end

function World.assetId(text)
    local s = tostring(text or ""):lower()
    local number = s:match("/asset/(%d+)") or s:match("/library/(%d+)") or s:match("/catalog/(%d+)") or s:match("[?&]id=(%d+)")
    if not number then
        local url = World.parseAsset(s)
        number = url and url:match("^rbxassetid://(%d+)$")
    end
    return number
end

function World.storeId()
    local text = tostring(val("world_sky_asset") or "")
    if text ~= World.assetText then World.assetText, World.assetAt = text, os.clock() end
    if World.storePick == nil and os.clock() - World.assetAt >= 1 then World.storePick = World.assetId(text) end
    return World.storePick
end

function World.modelId(choice)
    if choice == "Store asset" then return World.storeId() end
    return SKY_MODELS[choice]
end

function World.findIn(objects, class)
    for _, object in ipairs(objects) do
        if propGet(object, "ClassName") == class then return object end
        local ok, list = pcall(function() return object:GetDescendants() end)
        if ok and type(list) == "table" then
            for _, child in ipairs(list) do
                if propGet(child, "ClassName") == class then return child end
            end
        end
    end
    return nil
end

function World.loadModel(id)
    local started = os.clock()
    local objects, how = World.fetchAsset("rbxassetid://" .. id)
    local loaded = objects ~= nil
    objects = objects or {}
    local sky, entry, why = World.findIn(objects, "Sky"), nil, nil
    local decal = not sky and (World.findIn(objects, "Decal") or World.findIn(objects, "Texture"))
    local image = decal and propGet(decal, "Texture")
    if sky then
        entry = { id = id, faces = {}, props = {}, light = {}, kinds = {} }
        for index, face in ipairs(SKY_FACES) do
            local texture = propGet(sky, face)
            if type(texture) == "string" and texture ~= "" then entry.faces[index] = texture end
        end
        for _, prop in ipairs(SKY_EXTRA) do entry.props[prop] = propGet(sky, prop) end
        for class, props in pairs(MODEL_LIGHT) do
            local object = World.findIn(objects, class)
            if object and (class == "Atmosphere" or propGet(object, "Enabled") ~= false) then
                local copy = {}
                for _, prop in ipairs(props) do copy[prop] = propGet(object, prop) end
                entry.light[class] = copy
                entry.kinds[#entry.kinds + 1] = (class:gsub("Effect$", ""))
            end
        end
        table.sort(entry.kinds)
    elseif type(image) == "string" and image ~= "" then
        entry = { id = id, faces = { image, image, image, image, image, image }, props = {}, light = {}, kinds = {}, single = true }
    elseif not loaded then
        why = "download failed (" .. how .. ")"
    else
        local classes = {}
        for index = 1, math.min(#objects, 3) do classes[index] = tostring(propGet(objects[index], "ClassName")) end
        why = "no Sky or Decal inside (" .. table.concat(classes, ", ") .. ")"
    end
    for _, object in ipairs(objects) do pcall(function() object:Destroy() end) end
    local found = entry and (entry.single and "Decal image " .. image or "Sky " .. #entry.kinds .. " extras") or why
    World.skyDebug(string.format("asset %s loader=%s found=%s (%.2fs)", id, loaded and how or "none", found, os.clock() - started))
    return entry, why
end

function World.loadSky(id)
    if World.modelJobs[id] then return end
    World.modelJobs[id], World.models[id] = true, nil
    World.skyNote(id, "Loading sky " .. id .. "…", 30)
    task.spawn(function()
        local ok, entry, why = pcall(World.loadModel, id)
        if not ok then entry, why = nil, tostring(entry) end
        World.models[id], World.modelJobs[id] = entry or false, nil
        if not entry then
            World.skyNote(id, "Could not load sky " .. id .. ": " .. tostring(why) .. "; keeping the current sky", 8)
        elseif #entry.kinds > 0 and not on("world_sky_asset_light") then
            World.skyNote(id, "Loaded sky " .. id .. "; it also has " .. table.concat(entry.kinds, ", ") .. "; turn on Apply model lighting to use it", 6)
        else
            World.skyNote(id, "Loaded sky " .. id .. (entry.single and " (one image on all faces)" or ""), 4)
        end
    end)
end

function World.skyModel(id)
    if World.models[id] == nil then World.loadSky(id) end
    local entry = World.models[id]
    return type(entry) == "table" and entry or nil
end

function World.gameFaces()
    for child in pairs(World.hidden) do
        local ids, any = {}, false
        for index, face in ipairs(SKY_FACES) do
            local texture = propGet(child, face)
            if type(texture) == "string" and texture ~= "" then ids[index], any = texture, true end
        end
        if any then return ids end
    end
    return nil
end

function World.modelLight()
    local entry = World.shownEntry
    if not (entry and on("world_skybox") and on("world_sky_asset_light")) then return nil end
    return entry.light
end

function World.applyAsset()
    local id = World.assetId(val("world_sky_asset"))
    if not id then
        World.notify("Skybox: paste an asset id or a create.roblox.com/store/asset link")
        return
    end
    World.storePick = id
    if World.models[id] == false then World.models[id] = nil end
    pcall(function() Options.world_sky_box:SetValue("Store asset") end)
    pcall(function() Toggles.world_skybox:SetValue(true) end)
    if World.modelJobs[id] then
        World.skyNote(id, "Still loading sky " .. id .. "…", 30)
    elseif World.models[id] then
        World.skyNote(id, "Applied sky " .. id, 3)
    end
    World.skyModel(id)
end

function World.saveAsset()
    local id = World.modelId(val("world_sky_box")) or World.assetId(val("world_sky_asset"))
    if not id then
        World.notify("Skybox: pick a store sky or paste an asset id first")
        return
    end
    local entry = World.models[id]
    if type(entry) ~= "table" then
        if entry == false then World.models[id] = nil end
        World.loadSky(id)
        entry = World.models[id]
    end
    if type(entry) ~= "table" then
        if World.modelJobs[id] then World.skyNote(id, "Loading sky " .. id .. "…; press Save again once it has loaded", 30) end
        return
    end
    local list, count = {}, 0
    for index = 1, 6 do
        list[index] = entry.faces[index]
        if list[index] then count = count + 1 end
    end
    if count ~= 6 then
        World.notify("Skybox: asset " .. id .. " has empty faces and cannot be saved")
        return
    end
    local ok, info = pcall(function() return game:GetService("MarketplaceService"):GetProductInfo(tonumber(id)) end)
    local name = ok and type(info) == "table" and type(info.Name) == "string" and info.Name or nil
    if not name then
        for label, modelId in pairs(SKY_MODELS) do if modelId == id then name = label end end
    end
    World.storeSet(name or ("Asset " .. id), list, true)
end

function World.atmosPreset()
    local preset = ATMOS_PRESETS[val("world_atmos_preset")]
    if not preset then return end
    local density, offset, colour, decay, glare, haze = table.unpack(preset)
    pcall(function()
        Options.world_atmos_density:SetValue(density)
        Options.world_atmos_offset:SetValue(offset)
        Toggles.world_atmos_offset_on:SetValue(true)
        Options.world_atmos_color:SetValueRGB(Color3.fromRGB(colour[1], colour[2], colour[3]))
        Options.world_atmos_decay:SetValueRGB(Color3.fromRGB(decay[1], decay[2], decay[3]))
        Options.world_atmos_glare:SetValue(glare)
        Options.world_atmos_haze:SetValue(haze)
        Toggles.world_atmos:SetValue(true)
    end)
end

function World.skyJob(url)
    local final = url
    if on("world_sky_resolve") ~= false and url:match("^rbxassetid://%d+$") then
        local objects, how = World.fetchAsset(url)
        objects = objects or {}
        local decal = World.findIn(objects, "Decal") or World.findIn(objects, "Texture")
        local texture = decal and propGet(decal, "Texture")
        if type(texture) == "string" and texture ~= "" then final = texture end
        for _, object in ipairs(objects) do pcall(function() object:Destroy() end) end
        World.skyDebug("face " .. url .. " loader=" .. (objects[1] and how or "none") .. " image=" .. final)
    end
    World.skyTex[url] = final
    local failed = false
    local ok, service = pcall(game.GetService, game, "ContentProvider")
    if ok and service then
        pcall(function()
            service:PreloadAsync({ final }, function(_, status)
                local text = tostring(status)
                if text:find("Failure", 1, true) or text:find("TimedOut", 1, true) then failed = true end
            end)
        end)
    end
    if failed then World.notify("Skybox: failed to load " .. url .. (final ~= url and " (decal " .. final .. ")" or "")) end
end

function World.skyTexture(url)
    local entry = World.skyTex[url]
    if entry == nil then
        World.skyTex[url] = false
        task.spawn(World.skyJob, url)
        entry = World.skyTex[url]
    end
    return entry or url
end

function World.refreshSaved()
    local option = Options.world_sky_saved_pick
    if not (option and type(option.SetValues) == "function") then return end
    local _, names = World.savedSets()
    if #names == 0 then names[1] = "None" end
    local current = option.Value
    pcall(option.SetValues, option, names)
    if current and table.find(names, current) then pcall(option.SetValue, option, current) end
end

function World.saveSky()
    local name = tostring(val("world_sky_save_name") or ""):gsub("[|;,]", "_"):match("^%s*(.-)%s*$")
    local ids, custom = World.skyIds()
    local list = {}
    for index = 1, 6 do list[index] = ids and ids[index] end
    if name == "" or #list ~= 6 then
        World.notify(name == "" and "Skybox: type a name first" or "Skybox: all six faces need an id to save")
        return
    end
    World.storeSet(name, list, not custom)
end

function World.storeSet(name, list, direct)
    name = tostring(name):gsub("[|;,]", "_"):match("^%s*(.-)%s*$")
    local sets, names, marks = World.savedSets()
    sets[name], marks[name] = list, direct == true
    if not table.find(names, name) then names[#names + 1] = name end
    local parts = {}
    for _, entry in ipairs(names) do parts[#parts + 1] = World.setLine(entry, sets[entry], marks[entry]) end
    Options.world_sky_saved:SetValue(table.concat(parts, ";"))
    World.refreshSaved()
    pcall(function() Options.world_sky_saved_pick:SetValue(name) end)
    World.notify("Skybox: saved " .. name)
end

function World.deleteSky()
    local name = val("world_sky_saved_pick")
    local sets, names, marks = World.savedSets()
    if not sets[name] then return end
    local parts = {}
    for _, entry in ipairs(names) do
        if entry ~= name then parts[#parts + 1] = World.setLine(entry, sets[entry], marks[entry]) end
    end
    Options.world_sky_saved:SetValue(table.concat(parts, ";"))
    World.refreshSaved()
end

function World.showHidden()
    for child in pairs(World.hidden) do
        if propGet(child, "Parent") == nil then propSet(child, "Parent", Lighting) end
    end
    World.hidden = {}
end

function World.stepSky(dt)
    local skyOn = on("world_skybox") == true
    World.shownEntry = nil
    local raw = val("world_sky_saved") or ""
    if raw ~= World.savedRaw then
        World.savedRaw = raw
        World.refreshSaved()
    end
    local own = World.ownSky
    if own and (not skyOn or own.Parent ~= Lighting) then
        want[own], World.orig[own] = nil, nil
        pcall(function() own:Destroy() end)
        World.ownSky, own = nil, nil
    end
    local sky
    if skyOn then
        if not own then
            local ok, created = pcall(Instance.new, "Sky")
            if ok and created then
                created.Name = Util.randomName()
                pcall(function() created.Parent = Lighting end)
                World.ownSky, own = created, created
            end
        end
        sky = own
        if not World.skyWatch then
            World.skyWatch = true
            pcall(function() Util.track(Lighting.ChildAdded:Connect(function() World.skyDirty = true end)) end)
        end
        local clock = os.clock()
        if World.skyDirty ~= false or clock >= (World.skyScanAt or 0) then
            World.skyDirty, World.skyScanAt = false, clock + 1
            for _, child in ipairs(Lighting:GetChildren()) do
                if child ~= own and propGet(child, "ClassName") == "Sky" then World.hidden[child] = true end
            end
        end
        for child in pairs(World.hidden) do
            if propGet(child, "Parent") ~= nil then propSet(child, "Parent", nil) end
        end
        local ids, custom, entry = World.skyIds()
        if sky and ids then
            World.skyHold = { ids = ids, custom = custom, entry = entry }
            World.shownEntry = entry
            for index, face in ipairs(SKY_FACES) do
                local url = ids[index]
                put(sky, face, url and (custom and World.skyTexture(url) or url) or "")
            end
            if entry then
                for prop, value in pairs(entry.props) do put(sky, prop, value) end
            end
        end
    else
        World.showHidden()
        local found = Lighting:FindFirstChildOfClass("Sky")
        if on("world_nosky") then
            if found then
                World.sky = found
                pcall(function() found.Parent = nil end)
            end
        else
            if World.sky and not World.sky.Parent then
                pcall(function() World.sky.Parent = Lighting end)
                found = World.sky
            end
            sky = found
        end
    end
    if not sky then return end
    if on("world_sky_objects") then
        put(sky, "StarCount", val("world_sky_stars"))
        put(sky, "SunAngularSize", val("world_sky_sun"))
        put(sky, "MoonAngularSize", val("world_sky_moon"))
        put(sky, "CelestialBodiesShown", val("world_sky_bodies") ~= false)
    end
    if on("world_sky_spin") then
        World.angle = (World.angle + val("world_sky_spin_speed") * dt) % 360
        put(sky, "SkyboxOrientation", Vector3.new(0, World.angle, 0))
    end
end

function World.cloudObject(enabled)
    local state = World.clouds
    if enabled then
        if not (state.object and state.object.Parent) then
            local terrain
            pcall(function() terrain = Workspace:FindFirstChildOfClass("Terrain") end)
            if not terrain then return nil end
            local existing = terrain:FindFirstChildOfClass("Clouds")
            if existing then
                state.object, state.created = existing, false
            else
                local ok, created = pcall(Instance.new, "Clouds")
                if not (ok and created) then return nil end
                created.Parent = terrain
                state.object, state.created = created, true
            end
        end
        return state.object
    end
    if state.object then
        if state.created then
            want[state.object], World.orig[state.object] = nil, nil
            pcall(function() state.object:Destroy() end)
        end
        state.object = nil
    end
    return nil
end

World.mapLight = { list = nil, cursor = 1, added = {}, sig = nil, map = nil, conn = nil }

function World.mapSpec()
    if not on("world_map") then return nil end
    local neon = on("world_map_neon") == true
    local material = neon and "Neon" or val("world_map_mat")
    if material == "Default" then material = nil end
    local k = 0
    if on("world_map_tint_on") or neon then
        k = val("world_map_tint_k") or 0
        if neon then k = math.max(k, 0.6) end
    end
    local trans = on("world_map_trans_on") and val("world_map_trans") or 0
    local refl = on("world_map_refl_on") and val("world_map_refl") or nil
    if not (material or k > 0 or trans > 0 or refl) then return nil end
    local tint = val("world_map_tint") or Color3.new(1, 1, 1)
    return { tint = tint, k = k, material = material, trans = trans, refl = refl,
        sig = string.format("%s|%s|%.3f|%.3f|%s", tostring(tint), tostring(material), k, trans, tostring(refl)) }
end

function World.mapPart(part, spec)
    local isPart = false
    pcall(function() isPart = part:IsA("BasePart") end)
    if not isPart then return end
    local snap = Game.mapSnap[part]
    if spec and not snap then
        snap = { Color = propGet(part, "Color"), Material = propGet(part, "Material"), Transparency = propGet(part, "Transparency"), Reflectance = propGet(part, "Reflectance"), CanCollide = propGet(part, "CanCollide") }
        if snap.Color == nil or snap.Transparency == nil then return end
        Game.mapSnap[part] = snap
    end
    if not snap then return end
    local color, material, transparency, reflectance = snap.Color, snap.Material, snap.Transparency, snap.Reflectance
    if spec then
        if spec.k > 0 then color = Util.lerpColor(snap.Color, spec.tint, spec.k) end
        if spec.material then
            local ok, enum = pcall(function() return Enum.Material[spec.material] end)
            if ok and enum then material = enum end
        end
        if spec.trans > 0 and snap.CanCollide == true then transparency = math.max(snap.Transparency, spec.trans) end
        if spec.refl then reflectance = spec.refl end
    else
        Game.mapSnap[part] = nil
    end
    if propGet(part, "Color") ~= color then propSet(part, "Color", color) end
    if material ~= nil and propGet(part, "Material") ~= material then propSet(part, "Material", material) end
    if propGet(part, "Transparency") ~= transparency then propSet(part, "Transparency", transparency) end
    if reflectance ~= nil and propGet(part, "Reflectance") ~= reflectance then propSet(part, "Reflectance", reflectance) end
end

function World.mapUnhook()
    local state = World.mapLight
    if state.conn then pcall(function() state.conn:Disconnect() end) end
    state.conn, state.added = nil, {}
end

function World.stepMap()
    local state = World.mapLight
    local spec = World.mapSpec()
    local map = Workspace:FindFirstChild("Map")
    if map ~= state.map then
        World.mapUnhook()
        state.map, state.sig = map, nil
    end
    if spec and map and not state.conn then
        local ok, conn = pcall(function()
            return map.DescendantAdded:Connect(function(object)
                if #state.added < 5000 then state.added[#state.added + 1] = object end
            end)
        end)
        if ok and conn then state.conn = conn end
    elseif not spec and state.conn then
        World.mapUnhook()
    end
    local sig = spec and map and spec.sig or (not spec and next(Game.mapSnap) and "restore") or nil
    if sig ~= state.sig then
        state.sig, state.cursor, state.list = sig, 1, nil
        if sig == "restore" then
            state.list = {}
            for part in pairs(Game.mapSnap) do state.list[#state.list + 1] = part end
        elseif sig then
            local ok, all = pcall(function() return map:GetDescendants() end)
            state.list = ok and all or {}
        end
    end
    if not sig then return end
    local budget = 300
    while budget > 0 and #state.added > 0 do
        World.mapPart(table.remove(state.added), spec)
        budget = budget - 1
    end
    local list = state.list
    while list and budget > 0 and state.cursor <= #list do
        World.mapPart(list[state.cursor], spec)
        state.cursor, budget = state.cursor + 1, budget - 1
    end
end

function World.dropMap()
    World.mapUnhook()
    local state = World.mapLight
    state.list, state.sig, state.map = nil, nil, nil
    for part in pairs(Game.mapSnap) do World.mapPart(part, nil) end
end

World.lightState = { list = nil, cursor = 1, added = {}, sig = nil, map = nil, conn = nil }
Game.lightSnap = setmetatable({}, { __mode = "k" })

function World.lightSpec()
    if not on("world_lights") then return nil end
    local spec = {
        bright = val("world_lights_bright") or 1, range = val("world_lights_range") or 1, angle = val("world_lights_angle") or 1,
        k = on("world_lights_tint_on") and (val("world_lights_tint_k") or 0) or 0, tint = val("world_lights_tint") or Color3.new(1, 1, 1),
        noShadow = on("world_lights_noshadow") == true, off = on("world_lights_off") == true,
    }
    spec.sig = string.format("%.3f|%.3f|%.3f|%.3f|%s|%s|%s", spec.bright, spec.range, spec.angle, spec.k, tostring(spec.tint), tostring(spec.noShadow), tostring(spec.off))
    return spec
end

function World.mapLightObject(object, spec)
    local isLight = false
    pcall(function() isLight = object:IsA("Light") end)
    if not isLight then return end
    local snap = Game.lightSnap[object]
    if spec and not snap then
        snap = { Brightness = propGet(object, "Brightness"), Range = propGet(object, "Range"), Angle = propGet(object, "Angle"), Color = propGet(object, "Color"), Shadows = propGet(object, "Shadows"), Enabled = propGet(object, "Enabled") }
        if snap.Brightness == nil then return end
        Game.lightSnap[object] = snap
    end
    if not snap then return end
    local want = { Brightness = snap.Brightness, Range = snap.Range, Angle = snap.Angle, Color = snap.Color, Shadows = snap.Shadows, Enabled = snap.Enabled }
    if spec then
        want.Brightness = snap.Brightness * spec.bright
        if snap.Range then want.Range = math.max(0, snap.Range * spec.range) end
        if snap.Angle then want.Angle = math.clamp(snap.Angle * spec.angle, 1, 180) end
        if snap.Color and spec.k > 0 then want.Color = Util.lerpColor(snap.Color, spec.tint, spec.k) end
        if spec.noShadow and snap.Shadows ~= nil then want.Shadows = false end
        if spec.off then want.Enabled = false end
    else
        Game.lightSnap[object] = nil
    end
    for prop, value in pairs(want) do
        if value ~= nil and propGet(object, prop) ~= value then propSet(object, prop, value) end
    end
end

function World.lightUnhook()
    local state = World.lightState
    if state.conn then pcall(function() state.conn:Disconnect() end) end
    state.conn, state.added = nil, {}
end

function World.stepLights()
    local state = World.lightState
    local spec = World.lightSpec()
    local map = Workspace:FindFirstChild("Map")
    if map ~= state.map then
        World.lightUnhook()
        state.map, state.sig = map, nil
    end
    if spec and map and not state.conn then
        local ok, conn = pcall(function()
            return map.DescendantAdded:Connect(function(object)
                if #state.added < 5000 then state.added[#state.added + 1] = object end
            end)
        end)
        if ok and conn then state.conn = conn end
    elseif not spec and state.conn then
        World.lightUnhook()
    end
    local sig = spec and map and spec.sig or (not spec and next(Game.lightSnap) and "restore") or nil
    if sig ~= state.sig then
        state.sig, state.cursor, state.list = sig, 1, nil
        if sig == "restore" then
            state.list = {}
            for object in pairs(Game.lightSnap) do state.list[#state.list + 1] = object end
        elseif sig then
            local ok, all = pcall(function() return map:GetDescendants() end)
            state.list = ok and all or {}
        end
    end
    if not sig then return end
    local budget = 300
    while budget > 0 and #state.added > 0 do
        World.mapLightObject(table.remove(state.added), spec)
        budget = budget - 1
    end
    local list = state.list
    while list and budget > 0 and state.cursor <= #list do
        World.mapLightObject(list[state.cursor], spec)
        state.cursor, budget = state.cursor + 1, budget - 1
    end
end

function World.dropLights()
    World.lightUnhook()
    local state = World.lightState
    state.list, state.sig, state.map = nil, nil, nil
    for object in pairs(Game.lightSnap) do World.mapLightObject(object, nil) end
end

local DynSky = {
    names = { "Aurora", "Galaxy drift", "Synthwave sunset", "Storm", "Nebula", "Starfield" },
    radius = 1800, height = 900, panels = 10, starCap = 60, angle = 0,
    objects = {}, beams = {}, curtains = {}, bolt = {}, boltBeams = {}, flashAt = -math.huge, boltAt = 0, shootAt = 0, waveAt = 0,
    clouds = "rbxassetid://5176277457", galaxy = "rbxassetid://1120738433", nebula = "rbxassetid://171448889", flare = "rbxassetid://8983307836",
    twinkle = NumberSequence.new({
        NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.1, 0.2), NumberSequenceKeypoint.new(0.3, 0.65), NumberSequenceKeypoint.new(0.5, 0.1),
        NumberSequenceKeypoint.new(0.7, 0.7), NumberSequenceKeypoint.new(0.9, 0.25), NumberSequenceKeypoint.new(1, 1),
    }),
}

local function rgb(r, g, b) return Color3.fromRGB(r, g, b) end

function DynSky.rand(low, high) return low + (high - low) * math.random() end

DynSky.presets = {
    Aurora = {
        dome = { tex = DynSky.clouds, low = rgb(10, 45, 45), high = rgb(25, 12, 60), alpha = 0.5, speed = 0.05, length = 900 },
        curtains = { rgb(60, 255, 170), rgb(80, 190, 255), rgb(190, 90, 255) },
        stars = { rate = 30, size = 4, color = rgb(220, 240, 255) }, shoot = 0.6, spin = 0.004,
        light = { atmos = { rgb(80, 150, 140), rgb(120, 90, 170) }, decay = rgb(20, 40, 60), density = 0.32, haze = 1, glare = 0, shift = rgb(110, 255, 200),
            cc = { rgb(225, 255, 240), 0.12, 0.06, -0.02 }, bloom = { 0.7, 32, 0.85 } },
    },
    ["Galaxy drift"] = {
        dome = { tex = DynSky.galaxy, low = rgb(70, 35, 120), high = rgb(20, 20, 70), alpha = 0.45, speed = 0.04, length = 1400 },
        stars = { rate = 45, size = 5, color = rgb(230, 220, 255) }, shoot = 1, spin = 0.012, dust = { color = rgb(190, 150, 255), rate = 6 },
        light = { atmos = { rgb(120, 100, 170), rgb(90, 80, 160) }, decay = rgb(40, 30, 70), density = 0.3, haze = 1.5, glare = 0, shift = rgb(170, 120, 255),
            cc = { rgb(220, 210, 255), 0.15, 0.05, 0 }, bloom = { 0.7, 30, 0.85 } },
    },
    ["Synthwave sunset"] = {
        dome = { tex = "", low = rgb(255, 90, 150), high = rgb(60, 20, 120), alpha = 0.35, speed = 0, length = 1 },
        sun = { rgb(255, 230, 120), rgb(255, 70, 160) },
        stars = { rate = 12, size = 3.5, color = rgb(255, 200, 240) }, shoot = 0.5, spin = 0,
        light = { atmos = { rgb(255, 140, 170), rgb(255, 120, 200) }, decay = rgb(110, 40, 120), density = 0.35, haze = 2, glare = 1, shift = rgb(255, 120, 200),
            cc = { rgb(255, 220, 235), 0.25, 0.15, 0 }, bloom = { 1, 36, 0.8 } },
    },
    Storm = {
        dome = { tex = DynSky.clouds, low = rgb(40, 42, 48), high = rgb(18, 20, 26), alpha = 0.55, speed = 0.25, length = 700 },
        bolts = true, shoot = 0, spin = 0.01, dust = { color = rgb(150, 155, 165), rate = 10 },
        light = { atmos = { rgb(110, 115, 125), rgb(90, 95, 110) }, decay = rgb(40, 42, 50), density = 0.5, haze = 3, glare = 0, shift = rgb(70, 75, 90),
            cc = { rgb(210, 215, 230), -0.35, 0.1, -0.05 }, bloom = { 0.3, 24, 0.95 } },
    },
    Nebula = {
        dome = { tex = DynSky.nebula, low = rgb(120, 60, 200), high = rgb(255, 90, 180), alpha = 0.5, speed = 0.03, length = 1800 },
        stars = { rate = 35, size = 4.5, color = rgb(255, 225, 250) }, shoot = 0.4, spin = 0.008, dust = { color = rgb(255, 140, 220), rate = 5 },
        light = { atmos = { rgb(170, 110, 200), rgb(110, 120, 220) }, decay = rgb(60, 30, 90), density = 0.32, haze = 1.5, glare = 0, shift = rgb(220, 120, 255),
            cc = { rgb(235, 215, 255), 0.2, 0.05, 0 }, bloom = { 0.8, 30, 0.85 } },
    },
    Starfield = {
        dome = { tex = "", low = rgb(5, 8, 20), high = rgb(0, 0, 8), alpha = 0.55, speed = 0, length = 1 },
        stars = { rate = 60, size = 4.5, color = rgb(235, 240, 255) }, shoot = 2, spin = 0.006,
        light = { atmos = { rgb(60, 70, 110), rgb(50, 60, 100) }, decay = rgb(10, 12, 30), density = 0.25, haze = 0.5, glare = 0, shift = rgb(120, 140, 255),
            cc = { rgb(215, 225, 255), -0.05, 0.05, -0.03 }, bloom = { 0.5, 28, 0.9 } },
    },
}

function DynSky.tinted(color, tint)
    return Color3.new(color.R * tint.R, color.G * tint.G, color.B * tint.B)
end

DynSky.cfgKeys = { "preset", "speed", "int", "stars", "shoot", "tint" }

function DynSky.settings()
    local cfg = DynSky.cfg or {}
    DynSky.cfg = cfg
    cfg.preset, cfg.speed, cfg.int = val("world_dsky_preset") or "Aurora", val("world_dsky_speed") or 1, val("world_dsky_int") or 1
    cfg.stars, cfg.shoot, cfg.tint = val("world_dsky_stars") or 1, val("world_dsky_shoot") or 6, val("world_dsky_tint") or WHITE
    return cfg
end

function DynSky.same(cfg)
    local sig = DynSky.sig
    if not sig then return false end
    for _, key in ipairs(DynSky.cfgKeys) do
        if sig[key] ~= cfg[key] then return false end
    end
    return true
end

function DynSky.make(class, props, parent)
    local rate = class == "ParticleEmitter" and props.Rate or 0
    if rate > 0 then props.Rate = 0 end
    local object = Instance.new(class)
    object.Name = Util.randomName()
    for key, value in pairs(props) do object[key] = value end
    object.Parent = parent
    DynSky.objects[#DynSky.objects + 1] = object
    if rate > 0 then
        DynSky.streams = DynSky.streams or {}
        DynSky.streams[#DynSky.streams + 1] = { emitter = object, rate = rate, acc = 1 }
    end
    return object
end

function DynSky.drop()
    for index = #DynSky.objects, 1, -1 do pcall(DynSky.objects[index].Destroy, DynSky.objects[index]) end
    DynSky.objects, DynSky.beams, DynSky.curtains, DynSky.bolt, DynSky.boltBeams, DynSky.streams = {}, {}, {}, {}, {}, {}
    DynSky.root, DynSky.dust, DynSky.shooter, DynSky.shootPoint, DynSky.sig, DynSky.def, DynSky.boltLit = nil, nil, nil, nil, nil, nil, nil
    DynSky.flashAt = -math.huge
end

function DynSky.solid(props)
    local base = { Anchored = true, CanCollide = false, CanQuery = false, CanTouch = false, CastShadow = false, Transparency = 1 }
    for key, value in pairs(props) do base[key] = value end
    return base
end

function DynSky.beam(a, b, width, props)
    local base = { Attachment0 = a, Attachment1 = b, FaceCamera = true, Width0 = width, Width1 = width, LightEmission = 0.4, LightInfluence = 0, Segments = 1 }
    for key, value in pairs(props) do base[key] = value end
    local beam = DynSky.make("Beam", base, DynSky.root)
    DynSky.beams[#DynSky.beams + 1] = beam
    return beam
end

function DynSky.point(position)
    return DynSky.make("Attachment", { Position = position }, DynSky.root)
end

function DynSky.build(cam, cfg, def)
    local origin = cam.CFrame.Position
    local R, H, tint, k = DynSky.radius, DynSky.height, cfg.tint, cfg.int
    DynSky.root = DynSky.make("Part", DynSky.solid({ Shape = Enum.PartType.Ball, Size = Vector3.new(R, R, R), CFrame = CFrame.new(origin) }), cam)
    DynSky.def = def
    local dome = def.dome
    local fade = NumberSequence.new(math.clamp(1 - dome.alpha * k, 0, 1))
    local wall = { Texture = dome.tex, TextureLength = dome.length, TextureSpeed = dome.speed * cfg.speed, TextureMode = Enum.TextureMode.Wrap,
        Color = ColorSequence.new(DynSky.tinted(dome.low, tint), DynSky.tinted(dome.high, tint)), Transparency = fade }
    local step = math.pi * 2 / DynSky.panels
    local width = 2 * math.pi * R / DynSky.panels * 1.12
    for index = 1, DynSky.panels do
        local angle = (index - 0.5) * step
        local x, z = math.cos(angle) * R, math.sin(angle) * R
        DynSky.beam(DynSky.point(Vector3.new(x, -R * 0.15, z)), DynSky.point(Vector3.new(x, H, z)), width, wall)
    end
    DynSky.beam(DynSky.point(Vector3.new(-R, H, 0)), DynSky.point(Vector3.new(R, H, 0)), 2 * R, {
        Texture = dome.tex, TextureLength = dome.length, TextureSpeed = dome.speed * cfg.speed, TextureMode = Enum.TextureMode.Wrap,
        Color = ColorSequence.new(DynSky.tinted(dome.high, tint)), Transparency = fade,
    })
    if def.curtains then
        local colors = {}
        for index, color in ipairs(def.curtains) do colors[index] = ColorSequenceKeypoint.new((index - 1) / (#def.curtains - 1), DynSky.tinted(color, tint)) end
        local veil = math.clamp(1 - 0.6 * k, 0, 1)
        for index = 1, 4 do
            local angle = index * 0.9 - 2.2
            local function at(spread) return Vector3.new(math.sin(angle + spread) * 1200, 380 + index * 25, -math.cos(angle + spread) * 1200) end
            DynSky.curtains[index] = DynSky.beam(DynSky.point(at(-0.35)), DynSky.point(at(0.35)), 320 * math.min(k, 1.5), {
                Texture = SMOKE, TextureMode = Enum.TextureMode.Stretch, TextureLength = 1, TextureSpeed = 0.2 * cfg.speed, Segments = 30, LightEmission = 1,
                Color = ColorSequence.new(colors),
                Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.25, veil), NumberSequenceKeypoint.new(0.75, veil), NumberSequenceKeypoint.new(1, 1) }),
            })
        end
    end
    if def.sun then
        DynSky.beam(DynSky.point(Vector3.new(0, 40, -R * 0.9)), DynSky.point(Vector3.new(0, 560, -R * 0.9)), 520, {
            Texture = DynSky.flare, TextureMode = Enum.TextureMode.Stretch, TextureLength = 1, LightEmission = 1,
            Color = ColorSequence.new(DynSky.tinted(def.sun[2], tint), DynSky.tinted(def.sun[1], tint)), Transparency = NumberSequence.new(math.clamp(1 - 0.85 * k, 0, 1)),
        })
    end
    if def.stars and cfg.stars > 0 then
        local stars = DynSky.make("ParticleEmitter", {
            Texture = SPARK, LightEmission = 1, LightInfluence = 0, LockedToPart = true, Speed = NumberRange.new(0), Lifetime = NumberRange.new(5, 9),
            Rate = math.min(DynSky.starCap, def.stars.rate * cfg.stars), Size = NumberSequence.new(def.stars.size), Rotation = NumberRange.new(0, 360),
            Color = ColorSequence.new(DynSky.tinted(def.stars.color, tint)), Transparency = DynSky.twinkle, EmissionDirection = Enum.NormalId.Top,
        }, DynSky.root)
        propSet(stars, "Shape", Enum.ParticleEmitterShape.Sphere)
        propSet(stars, "ShapeStyle", Enum.ParticleEmitterShapeStyle.Surface)
        propSet(stars, "ShapePartial", 0.5)
    end
    if (def.shoot or 0) > 0 and cfg.shoot > 0 then
        DynSky.shootPoint = DynSky.point(Vector3.new(0, H * 0.7, 0))
        DynSky.shooter = DynSky.make("ParticleEmitter", {
            Texture = SPARK, LightEmission = 1, LightInfluence = 0, Rate = 0, Speed = NumberRange.new(450, 650), Lifetime = NumberRange.new(0.5, 0.9),
            EmissionDirection = Enum.NormalId.Front, Orientation = Enum.ParticleOrientation.VelocityParallel,
            Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 7), NumberSequenceKeypoint.new(1, 0) }), Color = ColorSequence.new(DynSky.tinted(WHITE, tint)),
        }, DynSky.shootPoint)
        propSet(DynSky.shooter, "Squash", NumberSequence.new(-3))
    end
    if def.bolts then
        local glow = DynSky.tinted(rgb(170, 190, 255), tint)
        for index = 1, 10 do DynSky.bolt[index] = DynSky.point(Vector3.zero) end
        for index = 1, 9 do
            local list = DynSky.boltBeams
            list[#list + 1] = DynSky.beam(DynSky.bolt[index], DynSky.bolt[index + 1], 26, { Color = ColorSequence.new(glow), LightEmission = 1, Enabled = false, Transparency = NumberSequence.new(0.35) })
            list[#list + 1] = DynSky.beam(DynSky.bolt[index], DynSky.bolt[index + 1], 8, { Color = ColorSequence.new(WHITE), LightEmission = 1, Enabled = false, Transparency = NumberSequence.new(0) })
        end
    end
    if def.dust then
        DynSky.dust = DynSky.make("Part", DynSky.solid({ Size = Vector3.new(200, 80, 200), CFrame = CFrame.new(origin) }), cam)
        DynSky.make("ParticleEmitter", {
            Texture = SPARK, LightEmission = 0.5, LightInfluence = 0, LockedToPart = false, Rate = def.dust.rate * math.max(cfg.stars, 0.25),
            Speed = NumberRange.new(0.5, 2), SpreadAngle = Vector2.new(180, 180), Lifetime = NumberRange.new(4, 7), Size = NumberSequence.new(0.15),
            Color = ColorSequence.new(DynSky.tinted(def.dust.color, tint)), Transparency = DynSky.twinkle,
        }, DynSky.dust)
    end
end

function DynSky.strike(now, cfg)
    local rand = DynSky.rand
    local center = Vector3.new(rand(-1, 1), 0, rand(-1, 1))
    center = (center.Magnitude > 1e-3 and center.Unit or Vector3.new(1, 0, 0)) * rand(700, 1300)
    local top, bottom = center + Vector3.new(0, 700, 0), center + Vector3.new(rand(-150, 150), 120, rand(-150, 150))
    for index, point in ipairs(DynSky.bolt) do
        local k = (index - 1) / (#DynSky.bolt - 1)
        local jitter = (index == 1 or index == #DynSky.bolt) and 0 or 60
        point.Position = top + (bottom - top) * k + Vector3.new(rand(-jitter, jitter), 0, rand(-jitter, jitter))
    end
    DynSky.flashAt = now
    DynSky.boltAt = now + (3 + math.random() * 9) / math.max(cfg.speed, 0.1)
end

function DynSky.flashLevel(now)
    local t = now - DynSky.flashAt
    if t < 0 or t > 0.6 then return 0 end
    if t < 0.08 then return 1 end
    if t < 0.16 then return 0.3 end
    if t < 0.24 then return 0.9 end
    return 0.9 * (1 - (t - 0.24) / 0.36)
end

function DynSky.step(cam, now, dt)
    if not on("world_dsky") then
        if DynSky.root then DynSky.drop() end
        return
    end
    local cfg = DynSky.settings()
    local def = DynSky.presets[cfg.preset]
    if not def then return end
    if not (DynSky.root and DynSky.root.Parent) or not DynSky.same(cfg) then
        DynSky.drop()
        DynSky.build(cam, cfg, def)
        DynSky.sig = table.clone(cfg)
        DynSky.boltAt = now + 1.5
        DynSky.shootAt = now + 1
    end
    local origin = cam.CFrame.Position
    DynSky.angle = (DynSky.angle + (def.spin or 0) * cfg.speed * dt) % (math.pi * 2)
    DynSky.root.CFrame = CFrame.new(origin) * CFrame.Angles(0, DynSky.angle, 0)
    if DynSky.dust then DynSky.dust.CFrame = CFrame.new(origin) end
    for _, stream in ipairs(DynSky.streams or {}) do
        stream.acc = stream.acc + stream.rate * dt
        if stream.acc >= 1 then
            local count = math.floor(stream.acc)
            stream.acc = stream.acc - count
            pcall(stream.emitter.Emit, stream.emitter, math.min(count, 40))
        end
    end
    if #DynSky.curtains > 0 and now >= DynSky.waveAt then
        DynSky.waveAt = now + 0.1
        for index, curtain in ipairs(DynSky.curtains) do
            local phase = now * 0.4 * cfg.speed + index * 1.7
            curtain.CurveSize0, curtain.CurveSize1 = 160 * math.sin(phase), 160 * math.cos(phase * 0.8)
        end
    end
    if DynSky.shooter and now >= DynSky.shootAt then
        local rand = DynSky.rand
        DynSky.shootAt = now + 60 / math.max(cfg.shoot * (def.shoot or 0), 0.01) * (0.5 + math.random())
        local spot = Vector3.new(rand(-900, 900), rand(450, 750), rand(-900, 900))
        DynSky.shootPoint.CFrame = CFrame.new(spot, spot + Vector3.new(rand(-1, 1), -rand(0.15, 0.4), rand(-1, 1)))
        pcall(DynSky.shooter.Emit, DynSky.shooter, 1)
    end
    if def.bolts then
        if now >= DynSky.boltAt then DynSky.strike(now, cfg) end
        local lit = now - DynSky.flashAt <= 0.35
        if lit ~= DynSky.boltLit then
            DynSky.boltLit = lit
            for _, beam in ipairs(DynSky.boltBeams) do beam.Enabled = lit end
        end
    end
end

function DynSky.light(atmos, now)
    if not on("world_dsky") then return end
    local def = DynSky.presets[val("world_dsky_preset")]
    if not def then return end
    local spec, k, tint = def.light, math.clamp(val("world_dsky_int") or 1, 0, 2), val("world_dsky_tint") or WHITE
    local wave = 0.5 + 0.5 * math.sin(math.floor(now * 10) / 10 * (val("world_dsky_speed") or 1) * 0.35)
    if atmos then
        put(atmos, "Color", DynSky.tinted(Util.lerpColor(spec.atmos[1], spec.atmos[2], wave), tint))
        put(atmos, "Decay", DynSky.tinted(spec.decay, tint))
        put(atmos, "Density", spec.density * math.min(k, 1.3))
        put(atmos, "Haze", spec.haze * k)
        put(atmos, "Glare", spec.glare * k)
    end
    put(Lighting, "ColorShift_Top", DynSky.tinted(Util.lerpColor(BLACK, spec.shift, math.clamp(0.6 * k, 0, 1)), tint))
end

function DynSky.flashLight(now)
    local k = DynSky.root and DynSky.def and DynSky.def.bolts and DynSky.flashLevel(now) or 0
    if k <= 0 then return end
    local base, wanted = World.orig[Lighting], want[Lighting]
    local function from(prop, fallback)
        if wanted and wanted[prop] ~= nil then return wanted[prop] end
        if base and base[prop] ~= nil then return base[prop] end
        local value = propGet(Lighting, prop)
        return type(value) == "number" and value or fallback
    end
    local strength = math.clamp(val("world_dsky_int") or 1, 0, 2)
    put(Lighting, "ExposureCompensation", from("ExposureCompensation", 0) + 1.4 * k * strength)
    put(Lighting, "Brightness", from("Brightness", 1) + 1.5 * k * strength)
end

function DynSky.post(now)
    local def = on("world_dsky") and DynSky.presets[val("world_dsky_preset")] or nil
    local cc = effect("dsky_cc", "ColorCorrectionEffect", def ~= nil)
    local bloom = effect("dsky_bloom", "BloomEffect", def ~= nil)
    if not (def and cc and bloom) then return end
    local spec, k, tint = def.light, math.clamp(val("world_dsky_int") or 1, 0, 2), val("world_dsky_tint") or WHITE
    local flash = DynSky.root and def.bolts and DynSky.flashLevel(now) or 0
    assign(cc, "TintColor", DynSky.tinted(Util.lerpColor(WHITE, spec.cc[1], math.min(k, 1.5)), tint))
    assign(cc, "Saturation", spec.cc[2] * k)
    assign(cc, "Contrast", spec.cc[3] * k)
    assign(cc, "Brightness", spec.cc[4] * k + 0.25 * flash)
    assign(bloom, "Intensity", spec.bloom[1] * k)
    assign(bloom, "Size", spec.bloom[2])
    assign(bloom, "Threshold", spec.bloom[3])
end

function World.apply(dt, now)
    for _, props in pairs(want) do
        for prop in pairs(props) do props[prop] = nil end
    end

    local light = World.modelLight()
    local needAtmos = on("world_atmos") or (light and light.Atmosphere) ~= nil or on("world_dsky")
    local atmos = World.atmos
    if not (atmos and atmos.Parent) then
        atmos = Lighting:FindFirstChildOfClass("Atmosphere")
        World.atmos = atmos
    end
    if needAtmos and not atmos then
        local ok, created = pcall(Instance.new, "Atmosphere")
        if ok and created then
            pcall(function() created.Parent = Lighting end)
            World.atmos, World.ownAtmos, atmos = created, true, created
        end
    end

    DynSky.light(atmos, now)
    if on("world_time") then put(Lighting, "ClockTime", val("world_time_v")) end
    if on("world_cycle") then
        World.hour = ((World.hour or propGet(Lighting, "ClockTime") or 12) + val("world_cycle_speed") * dt) % 24
        put(Lighting, "ClockTime", World.hour)
    else
        World.hour = nil
    end
    if on("world_lat") then put(Lighting, "GeographicLatitude", val("world_lat_v")) end
    if on("world_ambient") then
        put(Lighting, "Ambient", val("world_ambient_in"))
        put(Lighting, "OutdoorAmbient", val("world_ambient_out"))
    end
    if on("world_shift") then
        put(Lighting, "ColorShift_Top", val("world_shift_top"))
        put(Lighting, "ColorShift_Bottom", val("world_shift_bottom"))
    end
    if on("world_env") then
        put(Lighting, "EnvironmentDiffuseScale", val("world_env_diffuse"))
        put(Lighting, "EnvironmentSpecularScale", val("world_env_specular"))
    end
    if on("world_fog") then
        put(Lighting, "FogStart", val("world_fog_start"))
        put(Lighting, "FogEnd", math.max(val("world_fog_end"), val("world_fog_start") + 1))
        put(Lighting, "FogColor", val("world_fog_color"))
    end
    if on("world_fog_grad") then
        local wave = (math.sin(now * val("world_fog_grad_speed")) + 1) * 0.5
        put(Lighting, "FogColor", Util.lerpColor(val("world_fog_color"), val("world_fog_color2"), wave))
    end
    if on("world_bright") then put(Lighting, "Brightness", val("world_bright_v")) end
    if on("world_exposure") then put(Lighting, "ExposureCompensation", val("world_exposure_v")) end
    if light and light.Atmosphere and atmos then
        for prop, value in pairs(light.Atmosphere) do put(atmos, prop, value) end
    end
    if on("world_atmos") and atmos then
        put(atmos, "Density", val("world_atmos_density"))
        if on("world_atmos_offset_on") then put(atmos, "Offset", val("world_atmos_offset")) end
        put(atmos, "Color", val("world_atmos_color"))
        put(atmos, "Decay", val("world_atmos_decay"))
        put(atmos, "Glare", val("world_atmos_glare"))
        put(atmos, "Haze", val("world_atmos_haze"))
    end
    if on("world_sky") then
        local preset = val("world_sky_preset")
        if preset == "Night" then
            put(Lighting, "ClockTime", 0)
            if atmos then put(atmos, "Color", Color3.fromRGB(60, 70, 110)); put(atmos, "Decay", Color3.fromRGB(10, 12, 30)) end
        elseif preset == "Sunset" then
            put(Lighting, "ClockTime", 18.2)
            if atmos then put(atmos, "Color", Color3.fromRGB(255, 160, 100)); put(atmos, "Decay", Color3.fromRGB(120, 60, 90)) end
        elseif preset == "Overcast" then
            put(Lighting, "ClockTime", 12)
            if atmos then put(atmos, "Color", Color3.fromRGB(170, 175, 185)); put(atmos, "Density", 0.55) end
        elseif preset == "Dusk" then
            put(Lighting, "ClockTime", 19.5)
            if atmos then put(atmos, "Color", Color3.fromRGB(140, 110, 200)); put(atmos, "Decay", Color3.fromRGB(40, 30, 80)) end
        end
    end
    if on("world_map_shadow") then
        put(Lighting, "GlobalShadows", on("world_map_shadow_on") ~= false)
        put(Lighting, "ShadowSoftness", val("world_map_soft"))
    end
    if on("world_noshadow") then put(Lighting, "GlobalShadows", false) end
    if on("world_nofog") then put(Lighting, "FogEnd", 1e9); put(Lighting, "FogStart", 1e9 - 1) end
    if on("world_fullbright") then
        put(Lighting, "Brightness", 2)
        put(Lighting, "ClockTime", 14)
        put(Lighting, "Ambient", Color3.new(1, 1, 1))
        put(Lighting, "OutdoorAmbient", Color3.new(1, 1, 1))
        put(Lighting, "GlobalShadows", false)
        put(Lighting, "FogEnd", 1e9)
        put(Lighting, "FogStart", 1e9 - 1)
    end
    if on("world_rainbow") then
        World.hue = (World.hue + val("world_rainbow_speed") * dt) % 1
        local colour = Color3.fromHSV(World.hue, val("world_rainbow_sat"), 1)
        local targets = Util.set("world_rainbow_targets", {})
        if targets.Ambient then
            put(Lighting, "Ambient", colour)
            put(Lighting, "OutdoorAmbient", colour)
        end
        if targets.Fog then put(Lighting, "FogColor", colour) end
        if targets["Colour shift"] then put(Lighting, "ColorShift_Top", colour) end
        if targets.Atmosphere and atmos then put(atmos, "Color", colour) end
    end
    DynSky.flashLight(now)

    Util.guard("sky", World.stepSky, dt)
    Util.guard("map-light", World.stepMap)
    Util.guard("map-lights", World.stepLights)
    local clouds = World.cloudObject(on("world_clouds") == true)
    if clouds then
        put(clouds, "Enabled", true)
        put(clouds, "Cover", val("world_clouds_cover"))
        put(clouds, "Density", val("world_clouds_density"))
        put(clouds, "Color", val("world_clouds_color"))
    end

    for object, props in pairs(want) do
        World.orig[object] = World.orig[object] or {}
        for prop, value in pairs(props) do
            if World.orig[object][prop] == nil then World.orig[object][prop] = propGet(object, prop) end
            if propGet(object, prop) ~= value then propSet(object, prop, value) end
        end
    end
    for object, saved in pairs(World.orig) do
        for prop, old in pairs(saved) do
            if not (want[object] and want[object][prop] ~= nil) then
                if old ~= nil then propSet(object, prop, old) end
                saved[prop] = nil
            end
        end
        if next(saved) == nil then World.orig[object] = nil end
    end

    if not needAtmos and World.ownAtmos and World.atmos then
        pcall(function() World.atmos:Destroy() end)
        want[World.atmos], World.orig[World.atmos] = nil, nil
        World.atmos, World.ownAtmos = nil, false
    end

    tune("cc", "ColorCorrectionEffect", "world_cc", function(object)
        assign(object, "TintColor", val("world_cc_tint"))
        assign(object, "Saturation", val("world_cc_sat"))
        assign(object, "Contrast", val("world_cc_con"))
        assign(object, "Brightness", val("world_cc_bri"))
    end)
    pcall(function()
        local glowBloom = on("cham_glow") == true and on("cham_bloom") == true and Chams.shown()
        local worldBloom = on("world_bloom") == true
        local bloom = effect("bloom", "BloomEffect", worldBloom or glowBloom)
        if bloom then
            local prefix = worldBloom and "world_bloom_" or "cham_bloom_"
            assign(bloom, "Intensity", val(prefix .. "i"))
            assign(bloom, "Size", val(prefix .. "s"))
            assign(bloom, "Threshold", val(prefix .. "t"))
        end
    end)
    tune("rays", "SunRaysEffect", "world_rays", function(object)
        assign(object, "Intensity", val("world_rays_i"))
        assign(object, "Spread", val("world_rays_s"))
    end)
    tune("dof", "DepthOfFieldEffect", "world_dof", function(object)
        assign(object, "FocusDistance", val("world_dof_focus"))
        assign(object, "InFocusRadius", val("world_dof_radius"))
        assign(object, "NearIntensity", val("world_dof_near"))
        assign(object, "FarIntensity", val("world_dof_far"))
    end)
    tune("blur", "BlurEffect", "world_blur", function(object)
        assign(object, "Size", val("world_blur_size"))
    end)
    DynSky.post(now)
    Util.guard("grade", World.Grade.step)
    for class, key in pairs(MODEL_FX) do
        local props = light and light[class]
        local object = effect(key, class, props ~= nil)
        if object and props then
            for prop, value in pairs(props) do
                if propGet(object, prop) ~= value then propSet(object, prop, value) end
            end
        end
    end
end

-- Colour grading (cc/grade.lua; HLSL strings generated from cc/*.hlsl by cc/embed.js, edit those and re-merge).
World.Grade = { sent = {}, p = {}, shader = nil, shown = false, failed = nil, told = false, kick = { tint = WHITE, chroma = 0, edge = 0, at = -math.huge } }

World.Grade.VERTEX = [==[
// Full-screen triangle, verbatim from the Potassium Shader docs (Gaussian Blur example).
struct VSOut { float4 pos : SV_POSITION; float2 uv : TEXCOORD0; };
VSOut main(uint id : SV_VertexID)
{
    VSOut o;
    o.uv  = float2((id << 1) & 2, id & 2);
    o.pos = float4(o.uv * float2(2, -2) + float2(-1, 1), 0, 1);
    return o;
}
]==]

World.Grade.PIXEL = [==[
// Aster colour grade, one full-screen pass over the Potassium scene passthrough (t0/s0).
// The backbuffer is display-referred 8-bit, so "filmic" here is a roll-off and S-curve, not HDR tonemapping.
Texture2D    Scene  : register(t0);
SamplerState Linear : register(s0);

cbuffer Params : register(b0)
{
    float  time;
    float2 resolution;
    float2 mouse;
};

cbuffer User : register(b1)
{
    float  exposure;
    float  contrast;
    float  saturation;
    float  vibrance;
    float  temperature;
    float  tint;
    float  filmic;
    float  intensity;
    float3 lift;
    float  vignette;
    float3 gamma;
    float  grain;
    float3 gain;
    float  sharpen;
    float3 shadowTint;
    float  splitShadow;
    float3 highTint;
    float  splitHigh;
    float  chroma;
    float  splitBalance;
    // hit/kill pulse (Feedback.Pulse), folded in because a second shader would only see the ungraded frame
    float3 pulseTint;
    float  pulseChroma;
    float  pulseEdge;
};

static const float3 LUMA = float3(0.2126, 0.7152, 0.0722);

float hash12(float2 p)
{
    float3 p3 = frac(float3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return frac((p3.x + p3.y) * p3.z);
}

float4 main(float4 pos : SV_POSITION, float2 uv : TEXCOORD0) : SV_TARGET
{
    float2 texel = 1.0 / max(resolution, 1.0);
    float2 d = uv - 0.5;
    // pulse split in px at the screen edge; part of the source so intensity does not fade it
    float2 kick = d * 2.0 * pulseChroma * texel;
    float3 source = Scene.SampleLevel(Linear, uv, 0).rgb;
    [branch] if (pulseChroma > 0.0005)
    {
        source.r = Scene.SampleLevel(Linear, uv + kick, 0).r;
        source.b = Scene.SampleLevel(Linear, uv - kick, 0).b;
    }
    float3 col = source;

    [branch] if (chroma > 0.0005)
    {
        float2 shift = d * chroma * 0.012 + kick;
        col.r = Scene.SampleLevel(Linear, uv + shift, 0).r;
        col.b = Scene.SampleLevel(Linear, uv - shift, 0).b;
    }

    [branch] if (sharpen > 0.0005)
    {
        float3 blur = Scene.SampleLevel(Linear, uv + float2(texel.x, 0.0), 0).rgb
                    + Scene.SampleLevel(Linear, uv - float2(texel.x, 0.0), 0).rgb
                    + Scene.SampleLevel(Linear, uv + float2(0.0, texel.y), 0).rgb
                    + Scene.SampleLevel(Linear, uv - float2(0.0, texel.y), 0).rgb;
        // luma-only detail so sharpening never adds colour fringes; clamped against halos
        float detail = dot(source - blur * 0.25, LUMA);
        col += clamp(detail * sharpen * 2.0, -0.08, 0.08);
    }

    // exposure and white balance in linear light
    float3 lin = pow(saturate(col), 2.2);
    float ev = exp2(exposure);
    lin *= ev;
    float3 wb = float3(1.0 + 0.25 * temperature + 0.05 * tint, 1.0 - 0.15 * tint, 1.0 - 0.25 * temperature + 0.05 * tint);
    lin *= wb / dot(wb, LUMA);
    // extended Reinhard with white = exposure gain: identity at 0 EV, rolls highlights off instead of clipping above it
    float white = max(ev, 1.0);
    float3 rolled = lin * (1.0 + lin / (white * white)) / (1.0 + lin);
    lin = lerp(lin, rolled, saturate(filmic));
    col = pow(saturate(lin), 1.0 / 2.2);

    // lift / gamma / gain
    col = gain * col + lift * (1.0 - col);
    col = pow(max(col, 0.0), 1.0 / max(gamma, 0.05));

    col = (col - 0.46) * contrast + 0.46;
    float3 curve = col * col * (3.0 - 2.0 * col);
    col = lerp(col, curve, 0.35 * saturate(filmic) * step(0.0, col) * step(col, 1.0));

    float lum = dot(col, LUMA);
    float w = smoothstep(0.1, 0.9, lum + splitBalance);
    float shadowW = (1.0 - w) * saturate(lum * 4.0);
    float highW = w * saturate((1.0 - lum) * 4.0);
    col += (shadowTint - dot(shadowTint, LUMA)) * splitShadow * shadowW;
    col += (highTint - dot(highTint, LUMA)) * splitHigh * highW;

    lum = dot(col, LUMA);
    float spread = max(col.r, max(col.g, col.b)) - min(col.r, min(col.g, col.b));
    col = lerp(lum.xxx, col, saturation * (1.0 + vibrance * (1.0 - saturate(spread))));

    float aspect = resolution.x / max(resolution.y, 1.0);
    float2 centred = d * float2(aspect, 1.0);
    col *= 1.0 - vignette * smoothstep(0.3, 1.1, length(centred));

    // mono grain at 24 steps a second, strongest in the midtones
    float frame = floor(frac(time * 0.375) * 64.0);
    float noise = hash12(pos.xy + frame * float2(37.0, 17.0)) - 0.5;
    lum = saturate(dot(col, LUMA));
    col += noise * grain * 0.15 * (1.0 - abs(lum * 2.0 - 1.0) * 0.6);

    col = lerp(source, col, saturate(intensity));
    float rim = length(centred) * 2.0 / sqrt(aspect * aspect + 1.0);
    col = lerp(col, pulseTint, saturate(smoothstep(0.45, 1.0, rim) * pulseEdge));
    col += (hash12(pos.xy + 71.3) - 0.5) / 255.0;
    return float4(saturate(col), 1.0);
}
]==]

-- Neutral values; a preset only lists what it changes
World.Grade.NEUTRAL = {
    exposure = 0, contrast = 1, saturation = 1, vibrance = 0, temperature = 0, tint = 0, filmic = 0,
    vignette = 0, grain = 0, sharpen = 0, chroma = 0,
    lift = Vector3.new(0, 0, 0), gamma = Vector3.new(1, 1, 1), gain = Vector3.new(1, 1, 1),
    shadowTint = WHITE, splitShadow = 0, highTint = WHITE, splitHigh = 0, splitBalance = 0,
}

World.Grade.ORDER = { "None", "Cinematic", "Vibrant", "Arctic", "Golden hour", "Noir", "Vintage", "Neon", "Clean" }
World.Grade.PRESETS = {
    None = {},
    Cinematic = {
        contrast = 1.1, saturation = 0.92, vibrance = 0.12, temperature = 0.03, filmic = 1,
        lift = Vector3.new(0, 0.005, 0.012), gain = Vector3.new(1.02, 1, 0.97),
        shadowTint = Color3.fromRGB(0, 140, 155), splitShadow = 0.22, highTint = Color3.fromRGB(255, 155, 75), splitHigh = 0.16, splitBalance = 0.05,
        vignette = 0.28, grain = 0.035, sharpen = 0.1,
    },
    Vibrant = {
        exposure = 0.05, contrast = 1.06, saturation = 1.12, vibrance = 0.35, filmic = 0.5,
        vignette = 0.12, sharpen = 0.2,
    },
    Arctic = {
        exposure = 0.08, contrast = 1.05, saturation = 0.85, temperature = -0.35, tint = -0.03, filmic = 0.6,
        lift = Vector3.new(0, 0.01, 0.025),
        shadowTint = Color3.fromRGB(40, 90, 190), splitShadow = 0.18, highTint = Color3.fromRGB(190, 230, 255), splitHigh = 0.1,
        vignette = 0.2, sharpen = 0.1,
    },
    ["Golden hour"] = {
        exposure = 0.05, contrast = 1.04, saturation = 1.05, vibrance = 0.15, temperature = 0.4, tint = 0.04, filmic = 0.8,
        gain = Vector3.new(1.04, 1, 0.92),
        shadowTint = Color3.fromRGB(115, 75, 155), splitShadow = 0.1, highTint = Color3.fromRGB(255, 190, 90), splitHigh = 0.25,
        vignette = 0.25, grain = 0.02,
    },
    Noir = {
        exposure = -0.05, contrast = 1.3, saturation = 0, vibrance = 0, filmic = 1,
        gamma = Vector3.new(0.95, 0.95, 0.95),
        vignette = 0.45, grain = 0.08, sharpen = 0.15,
    },
    Vintage = {
        contrast = 0.92, saturation = 0.78, temperature = 0.18, filmic = 0.4,
        lift = Vector3.new(0.06, 0.05, 0.04), gamma = Vector3.new(1.03, 1, 0.97), gain = Vector3.new(0.97, 0.95, 0.88),
        shadowTint = Color3.fromRGB(75, 130, 115), splitShadow = 0.12, highTint = Color3.fromRGB(255, 205, 140), splitHigh = 0.15,
        vignette = 0.35, grain = 0.12, chroma = 0.15,
    },
    Neon = {
        contrast = 1.12, saturation = 1.15, vibrance = 0.4, temperature = -0.1, tint = 0.12, filmic = 0.7,
        shadowTint = Color3.fromRGB(65, 25, 205), splitShadow = 0.3, highTint = Color3.fromRGB(25, 230, 255), splitHigh = 0.22,
        vignette = 0.3, chroma = 0.35,
    },
    Clean = {
        contrast = 1.03, saturation = 1.02, vibrance = 0.1, filmic = 0.3,
        sharpen = 0.45,
    },
}

function World.Grade.chroma(colour)
    if typeof(colour) ~= "Color3" then return Vector3.new(0, 0, 0) end
    local lum = colour.R * 0.2126 + colour.G * 0.7152 + colour.B * 0.0722
    return Vector3.new(colour.R - lum, colour.G - lum, colour.B - lum)
end

function World.Grade.build()
    local Grade = World.Grade
    local base, p = Grade.PRESETS[val("world_grade_preset")] or Grade.PRESETS.None, Grade.p
    for key, neutral in pairs(Grade.NEUTRAL) do
        local value = base[key]
        if value == nil then value = neutral end
        p[key] = value
    end
    -- the sliders are offsets on top of the preset, so 0 always means "the preset as it is"
    if on("world_grade_tone") == true then
        p.exposure = p.exposure + (val("world_grade_exposure") or 0)
        p.contrast = math.max(p.contrast + (val("world_grade_contrast") or 0), 0)
        p.saturation = math.max(p.saturation + (val("world_grade_saturation") or 0), 0)
        p.vibrance = math.clamp(p.vibrance + (val("world_grade_vibrance") or 0), -1, 1)
        p.temperature = math.clamp(p.temperature + (val("world_grade_temperature") or 0), -1, 1)
        p.tint = math.clamp(p.tint + (val("world_grade_tint") or 0), -1, 1)
        p.filmic = math.clamp(p.filmic + (val("world_grade_filmic") or 0), 0, 1)
    end
    if on("world_grade_lens") == true then
        p.vignette = math.clamp(p.vignette + (val("world_grade_vignette") or 0), 0, 1)
        p.grain = math.clamp(p.grain + (val("world_grade_grain") or 0), 0, 1)
        p.sharpen = math.clamp(p.sharpen + (val("world_grade_sharpen") or 0), 0, 1)
        p.chroma = math.clamp(p.chroma + (val("world_grade_chroma") or 0), 0, 1)
    end
    if on("world_grade_lgg") == true then
        local lift, gamma, gain = val("world_grade_lift") or 0, val("world_grade_gamma") or 1, val("world_grade_gain") or 1
        p.lift = p.lift + Vector3.new(lift, lift, lift) + Grade.chroma(val("world_grade_lift_c")) * 0.1
        p.gamma = p.gamma * gamma * (Vector3.new(1, 1, 1) + Grade.chroma(val("world_grade_gamma_c")) * 0.4)
        p.gain = p.gain * gain * (Vector3.new(1, 1, 1) + Grade.chroma(val("world_grade_gain_c")) * 0.4)
    end
    if on("world_grade_split") == true then
        p.shadowTint, p.splitShadow = val("world_grade_split_sc") or WHITE, val("world_grade_split_s") or 0
        p.highTint, p.splitHigh = val("world_grade_split_hc") or WHITE, val("world_grade_split_h") or 0
        p.splitBalance = val("world_grade_split_bal") or 0
    end
    p.intensity = math.clamp(val("world_grade_amount") or 1, 0, 1)
    -- written by Feedback.Pulse.step each frame; a stale kick (pulse no longer stepped) counts as no pulse
    local kick = Grade.kick
    local live = os.clock() - kick.at < 0.25
    p.pulseTint, p.pulseChroma, p.pulseEdge = kick.tint, live and kick.chroma or 0, live and kick.edge or 0
    return p
end

function World.Grade.ensure()
    local Grade = World.Grade
    if Grade.shader then return Grade.shader end
    if Grade.failed then return nil end
    if Compat.id ~= "potassium" or not Draw.hasApi then
        Grade.failed = Compat.name .. " has no HLSL shader support (Potassium only)"
        return nil
    end
    local ok, shader = pcall(Drawing.new, "Shader")
    if not ok or not shader then
        Grade.failed = "Drawing.new(\"Shader\") failed: " .. tostring(shader)
        return nil
    end
    local built, problem = pcall(function()
        shader.Vertex = Grade.VERTEX
        shader.Pixel = Grade.PIXEL
        shader:Create()
    end)
    if not built then
        pcall(function() shader:Remove() end)
        Grade.failed = "the grading shader did not compile: " .. tostring(problem)
        return nil
    end
    -- the docs' examples never set Visible; set it anyway in case Shader inherits Base's Visible = false
    pcall(function() shader.Visible = true end)
    -- lowest of the three scene shaders (grade 1, pulse 2, viewmodel 3); the docs do not say ZIndex orders shaders
    pcall(function() shader.ZIndex = 1 end)
    Grade.shader, Grade.shown, Grade.sent = shader, true, {}
    return shader
end

function World.Grade.release()
    local Grade = World.Grade
    if not Grade.shader then return end
    pcall(function() Grade.shader:Remove() end)
    Grade.shader, Grade.shown, Grade.sent = nil, false, {}
end

function World.Grade.push(shader, p)
    local sent = World.Grade.sent
    for key, value in pairs(p) do
        if sent[key] ~= value then
            sent[key] = value
            local ok, problem = pcall(shader.Set, shader, key, value)
            -- docs say "vector" maps to 3 floats; Vector3 may not count, but a number array always does
            if not ok and typeof(value) == "Vector3" then ok = pcall(shader.Set, shader, key, { value.X, value.Y, value.Z }) end
            if not ok then Util.note("grade-set-" .. key, "colour grade uniform " .. key .. ":", problem) end
        end
    end
end

-- Roblox ColorCorrectionEffect can only do exposure, contrast, saturation and a darkening tint
function World.Grade.approx(cc, p)
    local k = p.intensity
    assign(cc, "Brightness", (2 ^ p.exposure - 1) * 0.2 * k)
    assign(cc, "Contrast", (p.contrast - 1 + 0.08 * p.filmic) * k)
    assign(cc, "Saturation", (p.saturation * (1 + 0.5 * p.vibrance) - 1) * k)
    local r = (1 + 0.25 * p.temperature + 0.05 * p.tint) * p.gain.X
    local g = (1 - 0.15 * p.tint) * p.gain.Y
    local b = (1 - 0.25 * p.temperature + 0.05 * p.tint) * p.gain.Z
    local top = math.max(r, g, b, 1e-3)
    assign(cc, "TintColor", Util.lerpColor(WHITE, Color3.new(r / top, g / top, b / top), k))
end

function World.Grade.step()
    local Grade = World.Grade
    if on("world_grade") ~= true then
        Grade.release()
        effect("grade", "ColorCorrectionEffect", false)
        return
    end
    local shader = Grade.ensure()
    local useCc = shader == nil and on("world_grade_fallback") ~= false
    if not shader and not Grade.told then
        Grade.told = true
        Util.notify({ Title = "Colour grading", Text = tostring(Grade.failed) .. (useCc and "; using Roblox colour correction instead" or ""), Duration = 6 })
    end
    local cc = effect("grade", "ColorCorrectionEffect", useCc)
    if not (shader or useCc) then return end
    local p = Grade.build()
    if shader then
        local show = p.intensity > 0 and not (on("world_grade_menu") == true and Util.menuOpen())
        if show ~= Grade.shown then
            Grade.shown = show
            pcall(function() shader.Visible = show end)
        end
        if show then Grade.push(shader, p) end
    elseif cc then
        World.Grade.approx(cc, p)
    end
end

Util.onUnload(World.Grade.release)

function World.dropWeather()
    local state = World.weather
    for _, cell in pairs(state.cells) do pcall(function() cell.part:Destroy() end) end
    state.cells, state.preset, state.sig, state.mode = {}, nil, nil, nil
end

function World.scanBounds(map)
    local ok, list = pcall(function() return map:GetDescendants() end)
    if not (ok and type(list) == "table") then return nil end
    local minX, minZ, maxX, maxZ, top = math.huge, math.huge, -math.huge, -math.huge, -math.huge
    for _, object in ipairs(list) do
        local okPart, isPart = pcall(function() return object:IsA("BasePart") end)
        if okPart and isPart then
            local okRead, position, size = pcall(function() return object.Position, object.Size end)
            if okRead and typeof(position) == "Vector3" and typeof(size) == "Vector3" then
                local reach = math.max(size.X, size.Z) / 2
                minX, maxX = math.min(minX, position.X - reach), math.max(maxX, position.X + reach)
                minZ, maxZ = math.min(minZ, position.Z - reach), math.max(maxZ, position.Z + reach)
                top = math.max(top, position.Y + size.Y / 2)
            end
        end
    end
    if maxX - minX <= 1 or maxZ - minZ <= 1 then return nil end
    return { x = minX, z = minZ, w = maxX - minX, d = maxZ - minZ, top = top }
end

function World.mapBounds(now)
    local state = World.weather
    if state.boundsAt and now < state.boundsAt then return state.bounds end
    state.boundsAt = now + 3
    local map = Workspace:FindFirstChild("Map")
    if not map then
        state.bounds, state.scanned = nil, nil
        return nil
    end
    if type(map.GetBoundingBox) == "function" then
        local ok, frame, size = pcall(map.GetBoundingBox, map)
        if ok and typeof(frame) == "CFrame" and typeof(size) == "Vector3" and size.X > 1 and size.Z > 1 then
            local center = frame.Position
            state.bounds = { x = center.X - size.X / 2, z = center.Z - size.Z / 2, w = size.X, d = size.Z, top = center.Y + size.Y / 2 }
            return state.bounds
        end
    end
    if state.scanned ~= map then
        state.bounds = World.scanBounds(map)
        state.scanned = state.bounds and map or nil
    end
    return state.bounds
end

function World.buildCell(cam, def, gx, gz, size, x, z)
    local part = Instance.new("Part")
    part.Name = Util.randomName()
    part.Anchored, part.CanCollide, part.CanQuery, part.CanTouch = true, false, false, false
    part.Transparency = 1
    part.Size = Vector3.new(size, 0.5, size)
    part.Position = Vector3.new(x, 0, z)
    local cell = { part = part, emitters = {}, gx = gx, gz = gz, nextAt = 0, open = false, x = x, z = z, size = size, ground = 0, camY = 0 }
    for _, layer in ipairs(def.layers) do
        local emitter = Instance.new("ParticleEmitter")
        emitter.Texture = layer.texture
        if layer.spin then
            emitter.Rotation = NumberRange.new(0, 360)
            emitter.RotSpeed = NumberRange.new(-40, 40)
        end
        emitter.Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 1),
            NumberSequenceKeypoint.new(0.15, layer.alpha),
            NumberSequenceKeypoint.new(0.85, layer.alpha),
            NumberSequenceKeypoint.new(1, 1),
        })
        emitter.LightEmission = layer.light or 0
        emitter.LockedToPart = false
        emitter.EmissionDirection = def.rise and Enum.NormalId.Top or Enum.NormalId.Bottom
        if layer.parallel then emitter.Orientation = Enum.ParticleOrientation.VelocityParallel end
        emitter.Enabled = false
        emitter.Parent = part
        cell.emitters[#cell.emitters + 1] = { object = emitter, layer = layer }
    end
    cell.parented = pcall(function() part.Parent = cam end)
    if not cell.parented then cell.parented = pcall(function() part.Parent = Workspace end) end
    return cell
end

function World.scanCell(cell, camY, top)
    cell.camY = camY
    if top then
        local hit = Game.cast(Vector3.new(cell.x, top + 5, cell.z), Vector3.new(0, -(top + 1000), 0), Visible.params)
        if not hit then
            cell.open, cell.ground = false, camY
            return
        end
        cell.ground = hit.Position.Y
        cell.open = true
        return
    end
    local origin = Vector3.new(cell.x, camY + 3, cell.z)
    cell.open = Game.cast(origin, Vector3.new(0, 400, 0), Visible.params) == nil
    if not cell.open then return end
    local down = Game.cast(origin, Vector3.new(0, -400, 0), Visible.params)
    cell.ground = down and down.Position.Y or camY - 40
end

function World.shapeCell(cell, def, cfg, sig)
    cell.sig, cell.dirty = sig, false
    for _, entry in ipairs(cell.emitters) do entry.object.Enabled = cell.open and not cell.cleared end
    if not cell.open then return end
    local span = math.clamp(cell.camY + cfg.height - cell.ground, 6, 90)
    if def.maxH then span = math.min(span, def.maxH) end
    cell.part.Position = Vector3.new(cell.x, def.rise and cell.ground + 0.5 or cell.ground + span, cell.z)
    local radians = math.rad(cfg.windDir)
    for _, entry in ipairs(cell.emitters) do
        local emitter, layer = entry.object, entry.layer
        local slow, fast = layer.speed[1] * cfg.speed, layer.speed[2] * cfg.speed
        local lifeLo, lifeHi
        if layer.life then
            lifeLo, lifeHi = layer.life[1], layer.life[2]
        else
            lifeHi = math.clamp(span / fast, 0.25, 14)
            lifeLo = lifeHi * 0.8
        end
        local push = cfg.wind * (layer.wind or 1) + (layer.push or 0)
        emitter.Lifetime = NumberRange.new(lifeLo, lifeHi)
        emitter.Rate = layer.count * cfg.density * (cell.size / CELL) ^ 2 / ((lifeLo + lifeHi) * 0.5)
        emitter.Speed = NumberRange.new(slow, fast)
        emitter.Size = NumberSequence.new(layer.size[1] * cfg.size, layer.size[2] * cfg.size)
        emitter.SpreadAngle = Vector2.new(layer.spread, layer.spread)
        emitter.Color = ColorSequence.new(cfg.custom and cfg.color or layer.color)
        emitter.Acceleration = Vector3.new(math.sin(radians) * push, layer.accel or 0, math.cos(radians) * push)
    end
end

function World.stepWeather(cam, now)
    local state = World.weather
    if not on("world_weather") then
        if next(state.cells) then World.dropWeather() end
        return
    end
    local preset = val("world_weather_preset")
    local def = WEATHER[preset]
    if not def then return end
    if state.preset ~= preset then
        World.dropWeather()
        state.preset = preset
    end
    local density, speed, size, wind = val("world_weather_amount"), val("world_weather_speed"), val("world_weather_size"), val("world_weather_wind")
    local windDir, height, custom, color = val("world_weather_wind_dir"), val("world_weather_height"), on("world_weather_custom") == true, val("world_weather_color")
    local cfg = state.cfg
    if not (cfg and cfg.density == density and cfg.speed == speed and cfg.size == size and cfg.wind == wind and cfg.windDir == windDir
        and cfg.height == height and cfg.custom == custom and cfg.color == color) then
        cfg = { density = density, speed = speed, size = size, wind = wind, windDir = windDir, height = height, custom = custom, color = color }
        state.cfg, state.cfgSig = cfg, table.concat({ cfg.density, cfg.speed, cfg.size, cfg.wind, cfg.windDir, cfg.height, tostring(cfg.custom), tostring(cfg.color) }, "|")
    end
    local sig = state.cfgSig
    local position = cam.CFrame.Position
    local plan, mode = nil, "near"
    local cover = on("world_weather_map") == true
    local bounds = cover and World.mapBounds(now)
    if cover and not bounds then
        if next(state.cells) then World.dropWeather() end
        return
    end
    local gx0, gz0 = math.floor(position.X / CELL), math.floor(position.Z / CELL)
    local range = math.clamp(math.floor(val("world_weather_range") or 2), 1, 3)
    local cap = bounds and math.clamp(math.floor(val("world_weather_map_cap") or 100), 16, 400)
    if bounds and state.planFor == bounds and state.planCap == cap then
        plan, mode = state.plan, state.planMode
    elseif not bounds and state.planFor == false and state.planGx == gx0 and state.planGz == gz0 and state.planRange == range then
        plan, mode = state.plan, state.planMode
    elseif bounds then
        local size = math.max(CELL, math.sqrt(bounds.w * bounds.d / cap))
        local nx, nz = math.ceil(bounds.w / size), math.ceil(bounds.d / size)
        while nx * nz > cap do
            size = size * 1.05
            nx, nz = math.ceil(bounds.w / size), math.ceil(bounds.d / size)
        end
        mode, plan = table.concat({ "map", nx, nz, math.floor(size * 100) }, ":"), {}
        for gx = 0, nx - 1 do
            for gz = 0, nz - 1 do
                plan[#plan + 1] = { key = gx .. ":" .. gz, gx = gx, gz = gz, size = size, x = bounds.x + (gx + 0.5) * size, z = bounds.z + (gz + 0.5) * size, every = 1.5, stagger = (gx * 7 + gz * 3) % 11 * 0.1 }
            end
        end
        state.plan, state.planMode, state.planFor, state.planCap = plan, mode, bounds, cap
    else
        plan = {}
        for dx = -range, range do
            for dz = -range, range do
                if dx * dx + dz * dz <= (range + 0.5) * (range + 0.5) then
                    local gx, gz = gx0 + dx, gz0 + dz
                    plan[#plan + 1] = { key = gx .. ":" .. gz, gx = gx, gz = gz, size = CELL, x = (gx + 0.5) * CELL, z = (gz + 0.5) * CELL, every = 0.35, stagger = ((dx * 7 + dz * 3) % 5) * 0.06 }
                end
            end
        end
        state.plan, state.planMode, state.planFor, state.planGx, state.planGz, state.planRange = plan, mode, false, gx0, gz0, range
    end
    if state.mode ~= mode then
        World.dropWeather()
        state.preset, state.mode = preset, mode
    end
    local clearRadius = math.clamp(val("world_weather_clear_radius") or 40, 0, 150)
    local keep, scans = {}, 0
    for _, item in ipairs(plan) do
        local key = item.key
        keep[key] = true
        local cell = state.cells[key]
        if cell and cell.parented and not cell.part.Parent then
            pcall(function() cell.part:Destroy() end)
            cell = nil
        end
        if not cell then
            cell = World.buildCell(cam, def, item.gx, item.gz, item.size, item.x, item.z)
            state.cells[key] = cell
        end
        if now >= cell.nextAt and scans < 8 then
            scans = scans + 1
            cell.nextAt = now + item.every + item.stagger
            local open, ground, camY = cell.open, cell.ground, cell.camY
            World.scanCell(cell, position.Y, bounds and bounds.top)
            if cell.open ~= open or cell.ground ~= ground or cell.camY ~= camY then cell.dirty = true end
        end
        if cell.dirty or cell.sig ~= sig then World.shapeCell(cell, def, cfg, sig) end
        local cleared = false
        if bounds and clearRadius > 0 then
            local half = cell.size / 2
            local dx = math.max(math.abs(position.X - cell.x) - half, 0)
            local dz = math.max(math.abs(position.Z - cell.z) - half, 0)
            cleared = dx * dx + dz * dz < clearRadius * clearRadius
        end
        if cell.cleared ~= cleared then
            cell.cleared = cleared
            if cell.open then
                for _, entry in ipairs(cell.emitters) do entry.object.Enabled = not cleared end
            end
        end
    end
    for key, cell in pairs(state.cells) do
        if not keep[key] then
            pcall(function() cell.part:Destroy() end)
            state.cells[key] = nil
        end
    end
end

function World.stepFov(dt)
    local state = World.fov
    local camera = Game.gameCamera()
    if flag("world_fov", false) and camera then
        local numeric = type(camera._baseFov) == "number"
        if state.object ~= camera then state.object, state.orig, state.blend = camera, numeric and camera._baseFov or nil, 0 end
        local tanHalf = math.tan(math.rad(flag("world_fov_v", 90)) / 2)
        if flag("world_fov_dyn", false) then
            local weapon = Game.weapon()
            local target = (weapon and Game.aiming(weapon)) and 1 or 0
            state.blend = state.blend + (target - state.blend) * (1 - math.exp(-dt * flag("world_fov_speed", 10)))
            local scopedTan = math.tan(math.rad(flag("world_fov_ads", 60)) / 2)
            tanHalf = math.exp(Util.lerp(math.log(tanHalf), math.log(scopedTan), state.blend))
        end
        local magnify = camera._magSpring
        local zoom = type(magnify) == "table" and magnify.p
        local mult = flag("world_fov_mult", 1)
        state.final = math.clamp(math.deg(2 * math.atan(tanHalf * math.exp(-(type(zoom) == "number" and zoom or 0) * mult))), 5, 150)
        if type(zoom) == "number" then tanHalf = tanHalf * math.exp(zoom * (1 - mult)) end
        if numeric then camera._baseFov = math.clamp(math.deg(2 * math.atan(tanHalf)), 5, 150) end
    else
        state.final = nil
        if state.object then
            if state.orig and type(state.object._baseFov) == "number" then state.object._baseFov = state.orig end
            state.object, state.orig = nil, nil
        end
    end
end

World.cross = { lines = {}, edges = {}, dot = Draw.new("Circle", { Filled = true, NumSides = 12, Radius = 1.5, ZIndex = 10, Visible = false }), angle = 0 }
for index = 1, 4 do
    World.cross.edges[index] = Draw.new("Line", { ZIndex = 9, Color = BLACK, Visible = false })
    World.cross.lines[index] = Draw.new("Line", { ZIndex = 10, Visible = false })
end

World.gameCross = {}

function World.gameCrossFrame()
    local state = World.gameCross
    if state.frame and propGet(state.frame, "Parent") then return state.frame end
    local hud = Game.mods.HudScreenGui
    local ok, frame = pcall(function()
        local gui = (hud and hud.getScreenGui()) or LocalPlayer:FindFirstChildOfClass("PlayerGui"):FindFirstChild("HudScreenGui")
        return gui:FindFirstChild("Main"):FindFirstChild("DisplayCrosshairs")
    end)
    state.frame = (ok and typeof(frame) == "Instance") and frame or nil
    return state.frame
end

function World.showGameCross()
    local frame = World.gameCross.hidden
    World.gameCross.hidden = nil
    if not frame then return end
    local enabled = true
    local settings = Game.mods.PlayerSettingsInterface
    if settings and type(settings.getValue) == "function" then
        local ok, value = pcall(settings.getValue, "togglecrosshairs")
        enabled = not (ok and value == false)
    end
    propSet(frame, "Visible", enabled and (not Game.mods.CharacterInterface or Game.localAlive()))
end

function World.hideGameCross(active)
    if not active then return World.showGameCross() end
    local frame = World.gameCrossFrame()
    if frame and propGet(frame, "Visible") then
        World.gameCross.hidden = frame
        propSet(frame, "Visible", false)
    end
end

function World.stepCrosshair(center, now, dt)
    local cross = World.cross
    local shown = flag("cross_on", false)
    Util.guard("gamecross", World.hideGameCross, shown and flag("cross_hide_game", false))
    if not shown then
        for index = 1, 4 do cross.lines[index].Visible, cross.edges[index].Visible = false, false end
        cross.dot.Visible = false
        return
    end
    local color, alpha = flag("cross_color", WHITE), Util.opacity("cross_color")
    local length, thick, gap = flag("cross_len", 8), flag("cross_thick", 2), flag("cross_gap", 5)
    local outline = flag("cross_outline", true)
    local whole = math.max(1, math.floor(thick + 0.5))
    local shift = whole % 2 == 1 and 0.5 or 0
    center = Vector2.new(math.floor(center.X + 0.5) + shift, math.floor(center.Y + 0.5) + shift)
    if flag("cross_pulse", false) then gap = gap + flag("cross_pulse_range", 8) * (math.sin(now * flag("cross_pulse_speed", 3)) + 1) * 0.5 end
    local near = math.floor(gap + 0.5) - shift
    local far = near + math.max(1, math.floor(length + 0.5))
    if flag("cross_spin", false) then
        cross.angle = (cross.angle + math.rad(flag("cross_spin_speed", 90)) * dt) % (math.pi * 2)
    else
        cross.angle = 0
    end
    local cos, sin = math.cos(cross.angle), math.sin(cross.angle)
    local directions = { Vector2.new(cos, sin), Vector2.new(-sin, cos), Vector2.new(-cos, -sin), Vector2.new(sin, -cos) }
    local tee = flag("cross_t", false)
    for index = 1, 4 do
        local drawn = not (tee and index == 4)
        if drawn then
            local direction = directions[index]
            if outline then
                local edge = cross.edges[index]
                edge.From, edge.To = center + direction * (near - 1), center + direction * (far + 1)
                edge.Thickness = whole + 2
            end
            local line = cross.lines[index]
            line.From, line.To = center + direction * near, center + direction * far
            line.Color, line.Transparency, line.Thickness = color, alpha, whole
        end
        cross.edges[index].Visible, cross.lines[index].Visible = drawn and outline, drawn
    end
    local dot = flag("cross_dot", false)
    if dot then
        cross.dot.Radius = whole % 2 == 1 and 1.5 or 2
        cross.dot.Position, cross.dot.Color, cross.dot.Transparency = center, color, alpha
    end
    cross.dot.Visible = dot
end

Util.onUnload(function()
    local state = World.fov
    if state.object and state.orig and type(state.object._baseFov) == "number" then state.object._baseFov = state.orig end
    for object, saved in pairs(World.orig) do
        for prop, old in pairs(saved) do propSet(object, prop, old) end
    end
    World.orig = {}
    World.showGameCross()
    World.dropMap()
    World.dropLights()
    World.showHidden()
    if World.sky and not World.sky.Parent then pcall(function() World.sky.Parent = Lighting end) end
    if World.ownSky then pcall(function() World.ownSky:Destroy() end) end
    World.cloudObject(false)
    World.dropWeather()
    DynSky.drop()
    for _, object in pairs(World.fx) do pcall(function() object:Destroy() end) end
    World.fx = {}
    if World.ownAtmos and World.atmos then pcall(function() World.atmos:Destroy() end) end
end)

local Tracers = {
    list = {}, fade = 0.5, fx = {}, particle = {},
    particleNames = { "Comet", "Plasma", "Smoke ribbon", "Frost", "Railgun", "Laser", "Ion bolt", "Tracer round", "Neon streak", "Void" },
    caps = { records = 20, enemy = 12, emitters = 32, rate = 120, life = 2.5, burst = 40, beams = 360, rays = 160, builds = 6, queue = 48 },
    owner = setmetatable({}, { __mode = "k" }), queue = {}, rays = 0, minSize = 0.3,
    fire = "rbxasset://textures/particles/fire_main.dds", ice = Color3.fromRGB(190, 235, 255),
    ring = "rbxassetid://5857851812", flare = "rbxassetid://8983307836", bolt = "rbxassetid://5833323391",
}

function Tracers.presets()
    if Tracers.table then return Tracers.table end
    local mode = Enum.TextureMode
    local function sequence(value) return NumberSequence.new(value) end
    local function thinStyle(id)
        return {
            Alpha = 0, Texture = id, Brightness = 1.5, Transparency = sequence(0), LightEmission = 1, LightInfluence = 0,
            Segments = 1, TextureLength = 3, TextureMode = mode.Wrap, TextureSpeed = 1,
            Width0 = 0.12, Width1 = 0.12, FaceCamera = true,
        }
    end
    Tracers.table = {
        Beam = thinStyle("rbxassetid://12781852245"),
        Bolt = thinStyle("rbxassetid://446111271"),
        Trail = thinStyle("rbxassetid://6419989824"),
        Zigzag = thinStyle("rbxassetid://1274380363"),
        Heartrate = thinStyle("rbxassetid://5830549480"),
        Chain = thinStyle("rbxassetid://9632168658"),
        Glitch = thinStyle("rbxassetid://8089467613"),
        Swirl = thinStyle("rbxassetid://5638168605"),
        Obelus = {
            Alpha = 0.45, Texture = "rbxassetid://2382169232", Brightness = 1.5, Transparency = sequence(0.45), LightEmission = 1, LightInfluence = 0,
            Segments = 1, TextureLength = 5, TextureMode = mode.Stretch, TextureSpeed = 0, Width0 = 0.3, Width1 = 0.3, FaceCamera = true,
        },
        Lightning = {
            Alpha = 0.45, Texture = "rbxassetid://7151778302", Brightness = 1.5, Transparency = sequence(0.45), LightEmission = 1, LightInfluence = 0,
            Segments = 10, TextureLength = 1, TextureMode = mode.Stretch, TextureSpeed = 1, Width0 = 1.2, Width1 = 1.2, FaceCamera = true,
        },
        DNA = {
            Alpha = 0.45, Texture = "rbxassetid://7071778278", Brightness = 1.5, Transparency = sequence(0.45), LightEmission = 1, LightInfluence = 0,
            Segments = 1, TextureLength = 12, TextureMode = mode.Wrap, TextureSpeed = 1, Width0 = 0.6, Width1 = 0.6, FaceCamera = true,
        },
    }
    return Tracers.table
end

Tracers.pool = { Beam = {}, Attachment = {}, cap = 240 }

function Tracers.take(class)
    local list = Tracers.pool[class]
    local object = list[#list]
    if object then
        list[#list] = nil
        return object
    end
    object = Instance.new(class)
    object.Name = Util.randomName()
    return object
end

function Tracers.park(object)
    local list = Tracers.pool[object.ClassName]
    if list and #list < Tracers.pool.cap then
        pcall(function()
            if object.ClassName == "Beam" then object.Attachment0, object.Attachment1, object.Enabled = nil, nil, false end
            object.Parent = nil
        end)
        list[#list + 1] = object
    else
        pcall(object.Destroy, object)
    end
end

-- A pooled beam keeps whatever the last tracer gave it, so every property spawn relies on is reset here.
function Tracers.resetBeam(beam)
    beam.Enabled, beam.CurveSize0, beam.CurveSize1, beam.Segments = true, 0, 0, 1
    beam.Texture, beam.TextureSpeed, beam.TextureLength = "", 1, 1
    propSet(beam, "ZOffset", 0)
    propSet(beam, "Brightness", 1)
end

function Tracers.drop(record)
    for _, beam in ipairs(record.beams) do Tracers.park(beam) end
    for _, point in ipairs(record.points) do Tracers.park(point) end
    record.beams, record.points = {}, {}
end

Util.onUnload(function()
    for _, class in ipairs({ "Beam", "Attachment" }) do
        for _, object in ipairs(Tracers.pool[class]) do pcall(object.Destroy, object) end
        Tracers.pool[class] = {}
    end
    -- Other unload hooks still drop records after this one; destroy those instead of pooling.
    Tracers.pool.cap = 0
end)

function Tracers.measure(path)
    local cumulative, total = { 0 }, 0
    for index = 2, #path do
        total = total + (path[index] - path[index - 1]).Magnitude
        cumulative[index] = total
    end
    local chord = path[#path] - path[1]
    local deviation = 0
    if chord.Magnitude > 1e-3 then
        local direction = chord.Unit
        for index = 2, #path - 1 do
            local relative = path[index] - path[1]
            deviation = math.max(deviation, (relative - direction * relative:Dot(direction)).Magnitude)
        end
    end
    return cumulative, total, deviation
end

function Tracers.nodes(path, cumulative, total, count)
    local nodes, cursor = { path[1] }, 2
    for step = 1, count - 1 do
        local length = total * step / count
        while cursor < #path and cumulative[cursor] < length do cursor = cursor + 1 end
        local span = cumulative[cursor] - cumulative[cursor - 1]
        local k = span > 1e-6 and math.clamp((length - cumulative[cursor - 1]) / span, 0, 1) or 0
        nodes[#nodes + 1] = path[cursor - 1] + (path[cursor] - path[cursor - 1]) * k
    end
    nodes[#nodes + 1] = path[#path]
    return nodes
end

function Tracers.spawn(path, color, hit, speed, mine)
    local presets = Tracers.presets()
    local name = flag("trace_texture", "Lightning")
    if Tracers.particle[name] then return Tracers.spawnFx(name, path, color, hit, speed, mine) end
    local preset = presets[name] or presets.Lightning
    local scale = flag("trace_width", 1)
    local terrain = Workspace.Terrain
    local stretch = preset.TextureMode == Enum.TextureMode.Stretch
    local cumulative, total, deviation = Tracers.measure(path)
    local count = 1
    if deviation > (stretch and 2 or 0.6) then count = math.clamp(math.ceil(total / 25), 6, 12) end
    local nodes = Tracers.nodes(path, cumulative, total, count)

    local glow = flag("trace_glow", false)
    local strength = glow and math.clamp(flag("trace_glow_strength", 4), 0, 10) or 0
    local layer = glow and strength > 0
    local gradient = flag("trace_gradient", false)
    local rainbow = gradient and flag("trace_rainbow", false)
    local start = flag("trace_grad_start", Color3.fromRGB(255, 94, 94))
    local finish = flag("trace_grad_end", Color3.fromRGB(94, 160, 255))
    local fade = gradient and math.clamp(flag("trace_grad_fade", 0), 0, 1) or 0
    local glowColor = flag("trace_glow_color", Color3.fromRGB(255, 255, 255))
    local glowSame = flag("trace_glow_same", true)
    local taper = math.clamp(flag("trace_taper", 0.6), 0, 1)
    local travel = flag("trace_travel", true) and math.clamp(total / math.max(type(speed) == "number" and speed or 0, 300), 0.04, 0.6) or 0

    local function colorAt(t)
        if rainbow then return Color3.fromHSV((t * 0.8) % 1, 0.85, 1) end
        if not gradient then return color end
        return Color3.new(start.R + (finish.R - start.R) * t, start.G + (finish.G - start.G) * t, start.B + (finish.B - start.B) * t)
    end
    local function colorRange(t0, t1)
        if not gradient then return ColorSequence.new(color) end
        if not rainbow then return ColorSequence.new(colorAt(t0), colorAt(t1)) end
        local steps = count == 1 and 8 or 3
        local keys = {}
        for step = 0, steps do keys[#keys + 1] = ColorSequenceKeypoint.new(step / steps, colorAt(t0 + (t1 - t0) * step / steps)) end
        return ColorSequence.new(keys)
    end
    -- t = 0 is the muzzle, t = 1 the hit: thin and faint at the muzzle, full at the head.
    local function widthAt(t) return 1 - taper * 0.75 * (1 - t) end
    local function alphaAt(base, t) return base + (1 - base) * math.clamp(fade * t + taper * 0.55 * (1 - t), 0, 1) end
    local function transparency(a0, a1)
        if count > 1 then return NumberSequence.new(a0, a1) end
        -- One straight segment: shape the ramp with a mid key so the tail falls off softly.
        return NumberSequence.new({ NumberSequenceKeypoint.new(0, a0), NumberSequenceKeypoint.new(0.35, a0 + (a1 - a0) * 0.75), NumberSequenceKeypoint.new(1, a1) })
    end

    local ctx = { path = path, cumulative = cumulative, total = total, chord = path[#path] - path[1] }
    if ctx.chord.Magnitude < 1e-6 then ctx.chord = Vector3.new(0, 0, -1) end
    local segment = total / count
    local record = { beams = {}, points = {}, parts = {}, segs = {}, born = os.clock(), travel = travel, ctx = ctx }
    local ok = pcall(function()
        local function point(position, ahead)
            local attachment = Tracers.take("Attachment")
            attachment.Parent = terrain
            attachment.WorldCFrame = (count > 1 or travel > 0) and Tracers.frame(position, ahead) or CFrame.new(position)
            record.points[#record.points + 1] = attachment
            return attachment
        end
        local tiles = math.max(1, math.floor(segment / preset.TextureLength + 0.5))
        for index = 1, count do
            local t0, t1 = (index - 1) / count, index / count
            local ahead = nodes[index + 1] - nodes[index]
            local base = point(nodes[index], ahead)
            local tip = point(travel > 0 and nodes[index] or nodes[index + 1], ahead)
            local reach = ahead.Magnitude / 3
            local seg = { tip = tip, t0 = t0, t1 = t1, open = travel > 0, beams = {}, reach = reach }
            local function place(beam)
                beam.Attachment0, beam.Attachment1 = base, tip
                if count > 1 then
                    beam.CurveSize0, beam.CurveSize1 = travel > 0 and 0 or reach, travel > 0 and 0 or -reach
                    beam.Segments = math.max(preset.Segments, 4)
                end
                beam.Parent = terrain
                record.beams[#record.beams + 1] = beam
                seg.beams[#seg.beams + 1] = beam
            end
            local w0, w1 = widthAt(t0), widthAt(t1)
            local a0, a1 = alphaAt(preset.Alpha, t0), alphaAt(preset.Alpha, t1)
            local sequence = colorRange(t0, t1)
            if layer then
                local g = 0.9 - 0.06 * strength
                local g0, g1 = alphaAt(g, t0), alphaAt(g, t1)
                local halo = Tracers.take("Beam")
                Tracers.resetBeam(halo)
                local spread = 1.5 + 0.15 * strength
                halo.LightEmission, halo.LightInfluence, halo.FaceCamera = 1, 0, true
                halo.Segments = preset.Segments
                halo.Width0, halo.Width1 = preset.Width0 * scale * spread * w0, preset.Width1 * scale * spread * w1
                halo.Transparency = transparency(g0, g1)
                halo.Color = glowSame and sequence or ColorSequence.new(glowColor)
                propSet(halo, "Brightness", preset.Brightness)
                propSet(halo, "ZOffset", -0.05)
                place(halo)
                record.parts[#record.parts + 1] = { beam = halo, a0 = g0, a1 = g1, w0 = halo.Width0, w1 = halo.Width1, t = t0, mid = count == 1 }
                -- Thin hot core so glow reads as light, not as a wider coloured stripe.
                local core = Tracers.take("Beam")
                Tracers.resetBeam(core)
                core.LightEmission, core.LightInfluence, core.FaceCamera, core.Segments = 1, 0, true, preset.Segments
                core.Width0, core.Width1 = preset.Width0 * scale * 0.3 * w0, preset.Width1 * scale * 0.3 * w1
                core.Transparency = transparency(a0, a1)
                core.Color = ColorSequence.new(Util.lerpColor(colorAt(t0), WHITE, 0.7), Util.lerpColor(colorAt(t1), WHITE, 0.7))
                propSet(core, "Brightness", preset.Brightness * 2)
                propSet(core, "ZOffset", 0.05)
                place(core)
                record.parts[#record.parts + 1] = { beam = core, a0 = a0, a1 = a1, w0 = core.Width0, w1 = core.Width1, t = t0, mid = count == 1 }
            end
            local beam = Tracers.take("Beam")
            Tracers.resetBeam(beam)
            for prop, value in pairs(preset) do
                if prop == "Width0" then value = value * scale * w0 end
                if prop == "Width1" then value = value * scale * w1 end
                if prop == "Brightness" and glow then value = value * (1 + 0.2 * strength) end
                if prop ~= "Alpha" and prop ~= "Transparency" then beam[prop] = value end
            end
            if count > 1 and not stretch then beam.TextureLength = segment / tiles end
            beam.Transparency = transparency(a0, a1)
            beam.Color = sequence
            place(beam)
            record.parts[#record.parts + 1] = { beam = beam, a0 = a0, a1 = a1, w0 = beam.Width0, w1 = beam.Width1, t = t0, mid = count == 1 }
            record.segs[index] = seg
        end
    end)
    if not ok then
        Tracers.drop(record)
        return false
    end
    local used = #record.beams
    for _, other in ipairs(Tracers.list) do used = used + #other.beams end
    while #Tracers.list > 0 and (#Tracers.list >= 40 or used > 360) do
        local oldest = table.remove(Tracers.list, 1)
        used = used - #oldest.beams
        Tracers.drop(oldest)
    end
    Tracers.list[#Tracers.list + 1] = record
    return true
end

function Tracers.trajectory(origin, position, velocity, acceleration, life, segments)
    local flight = math.clamp(type(life) == "number" and life or 2, 0.1, 5)
    segments = segments or 47
    local step = math.max(0.04, flight / segments)
    local path = { origin }
    local previous, hit, cast = position, nil, nil
    local time = 0
    while time < flight - 1e-6 do
        time = math.min(time + step, flight)
        Tracers.rays = Tracers.rays - 1
        local point = position + velocity * time + acceleration * (0.5 * time * time)
        local result = Game.cast(previous, point - previous, Barrel.params)
        if result then
            path[#path + 1] = result.Position
            hit, cast = result.Position, result
            break
        end
        path[#path + 1] = point
        previous = point
    end
    return path, hit, cast, time
end

Tracers.solved = setmetatable({}, { __mode = "k" })

function Tracers.solve(info, mine)
    local shot = Tracers.solved[info]
    if shot then return shot end
    local position, velocity = info.position, info.velocity
    if typeof(position) ~= "Vector3" or typeof(velocity) ~= "Vector3" or velocity.Magnitude < 1e-3 then return nil end
    local origin = Tracers.origin(info, mine)
    if typeof(origin) ~= "Vector3" then return nil end
    local acceleration = typeof(info.acceleration) == "Vector3" and info.acceleration or Game.accel
    local life, segments = info.life, nil
    if not mine then
        if Tracers.rays <= 0 then return nil end
        local settings = Game.mods.PublicSettings
        local limit = settings and type(settings.bulletLifeTime) == "number" and settings.bulletLifeTime or 2
        life, segments = math.min(type(life) == "number" and life or limit, limit), 16
    end
    Barrel.refreshParams(os.clock())
    local path, hit, cast, time = Tracers.trajectory(origin, position, velocity, acceleration, life, segments)
    shot = { origin = origin, path = path, hit = hit, cast = cast, time = time, speed = velocity.Magnitude }
    Tracers.solved[info] = shot
    return shot
end

function Tracers.hideBeam(bullet)
    local beams = type(bullet._beamObject) == "table" and bullet._beamObject.beams
    if type(beams) ~= "table" then return end
    for _, beam in pairs(beams) do propSet(beam, "Enabled", false) end
end

function Tracers.isTeam(info)
    local ok, list = pcall(Entities.update)
    if not (ok and type(list) == "table") then return false end
    local extra = type(info.extra) == "table" and info.extra
    for _, key in ipairs({ "player", "owner", "shooter" }) do
        local record = extra and typeof(extra[key]) == "Instance" and Entities.byPlayer[extra[key]]
        if record then return record.enemy == false end
    end
    local at = typeof(info.visualorigin) == "Vector3" and info.visualorigin or info.position
    local best, nearest = nil, 12
    for _, rec in ipairs(list) do
        local head = rec.head and rec.rendered and rec.head.Position or rec.pos
        local distance = math.min((rec.pos - at).Magnitude, (head - at).Magnitude)
        if distance < nearest then best, nearest = rec, distance end
    end
    return best ~= nil and best.enemy == false
end

function Tracers.origin(info, mine)
    if typeof(info.traceOrigin) == "Vector3" then return info.traceOrigin end
    local origin = info.visualorigin
    if not mine then return typeof(origin) == "Vector3" and origin or info.position end
    local extra = type(info.extra) == "table" and info.extra
    for _, weapon in ipairs({ extra and extra.firearmObject or false, Barrel.weapon or false }) do
        if type(weapon) == "table" and type(weapon.getBarrelCFrame) == "function" then
            local ok, frame = pcall(weapon.getBarrelCFrame, weapon)
            if ok and typeof(frame) == "CFrame" and frame.Position == frame.Position then return frame.Position end
        end
    end
    return typeof(origin) == "Vector3" and origin or info.position
end

function Tracers.fromBullet(info, mine)
    local color
    if mine then
        if not flag("trace_on", false) then return false end
        color = flag("trace_color", Color3.fromRGB(255, 94, 94))
    elseif Tracers.isTeam(info) then
        if not flag("trace_team_on", false) then return false end
        color = flag("trace_team_color", Color3.fromRGB(90, 220, 130))
    else
        if not flag("trace_enemy_on", false) then return false end
        color = flag("trace_enemy_color", Color3.fromRGB(94, 160, 255))
    end
    if Tracers.particle[flag("trace_texture", "Lightning")] and not Tracers.room(mine, os.clock()) then return false end
    local shot = Tracers.solve(info, mine)
    if not shot then return false end
    local path = shot.path
    if #path < 2 or (path[#path] - shot.origin).Magnitude < 0.5 then return false end
    return Tracers.spawn(path, color, shot.hit, shot.speed, mine)
end

function Tracers.enqueue(info, bullet, mine)
    if not (flag("trace_on", false) or flag("trace_enemy_on", false) or flag("trace_team_on", false) or flag("impact_on", false)) then return end
    local queue = Tracers.queue
    if #queue >= Tracers.caps.queue then
        local drop = 1
        for index, item in ipairs(queue) do
            if not item.mine then
                drop = index
                break
            end
        end
        table.remove(queue, drop)
    end
    queue[#queue + 1] = {
        info = { position = info.position, velocity = info.velocity, acceleration = info.acceleration, life = info.life, visualorigin = info.visualorigin, extra = info.extra,
            traceOrigin = mine and Tracers.origin(info, true) or nil },
        bullet = bullet, mine = mine, at = os.clock(),
    }
end

function Tracers.drain(now)
    local queue = Tracers.queue
    if #queue == 0 then return end
    Tracers.rays = Tracers.caps.rays
    for _ = 1, Tracers.caps.builds do
        if #queue == 0 then break end
        local pick = 1
        for index, item in ipairs(queue) do
            if item.mine then
                pick = index
                break
            end
        end
        local item = table.remove(queue, pick)
        local late = now - item.at
        if item.mine or late < 0.5 then
            pcall(function()
                if Tracers.fromBullet(item.info, item.mine) and flag("trace_hide_beam", true) then Tracers.hideBeam(item.bullet) end
            end)
            if Tracers.onShot then pcall(Tracers.onShot, item.info, item.mine, late) end
        end
    end
end

function Tracers.settled(rec, now)
    return now >= (rec.quietAt or 0)
end

function Tracers.room(mine, now)
    local enemy, oldest = 0, nil
    for _, rec in ipairs(Tracers.fx) do
        if not rec.mine then
            enemy = enemy + 1
            oldest = oldest or rec
        end
    end
    if mine or enemy < Tracers.caps.enemy then return true end
    return now - oldest.born >= (oldest.travel or 0) + 0.3
end

-- Moves each segment's tip along the real path so the tracer is drawn out at bullet speed.
function Tracers.advance(record, age)
    local u, open = math.clamp(age / record.travel, 0, 1), false
    for _, seg in ipairs(record.segs) do
        if seg.open and u > seg.t0 then
            local position, direction = Tracers.at(record.ctx, math.min(u, seg.t1))
            seg.tip.WorldCFrame = Tracers.frame(position, direction)
            seg.open = u < seg.t1
            if #record.segs > 1 then
                local k = math.clamp((u - seg.t0) / (seg.t1 - seg.t0), 0, 1)
                for _, beam in ipairs(seg.beams) do beam.CurveSize0, beam.CurveSize1 = seg.reach * k, -seg.reach * k end
            end
        end
        open = open or seg.open
    end
    if not open then record.travel = 0 end
end

function Tracers.step(now)
    local life = flag("trace_time", 4)
    local length = math.clamp(flag("trace_fade_time", 0.6), 0.1, 2)
    for index = #Tracers.list, 1, -1 do
        local record = Tracers.list[index]
        local age = now - record.born
        if age >= life + length then
            Tracers.drop(record)
            table.remove(Tracers.list, index)
        else
            if record.travel > 0 then Tracers.advance(record, age) end
            if age > life then
                -- The muzzle end dissolves first and the fade runs toward the hit point.
                for _, part in ipairs(record.parts) do
                    local k = math.clamp((age - life - part.t * 0.35 * length) / (0.65 * length), 0, 1)
                    local e = Util.ease.inOutSine(k)
                    local shrink = 1 - 0.7 * e
                    local beam = part.beam
                    local a0, a1 = part.a0 + (1 - part.a0) * e, part.a1 + (1 - part.a1) * e
                    if part.mid then
                        beam.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, a0), NumberSequenceKeypoint.new(0.35, a0 + (a1 - a0) * 0.75), NumberSequenceKeypoint.new(1, a1) })
                    else
                        beam.Transparency = NumberSequence.new(a0, a1)
                    end
                    beam.Width0, beam.Width1 = part.w0 * shrink, part.w1 * shrink
                end
            end
        end
    end
    local active = flag("trace_on", false) or flag("trace_enemy_on", false) or flag("trace_team_on", false)
    for index = #Tracers.fx, 1, -1 do
        local rec = Tracers.fx[index]
        local age = now - rec.born
        if not active or (age >= rec.life and Tracers.settled(rec, now)) then
            Tracers.dropFx(rec)
            table.remove(Tracers.fx, index)
        else
            for slot = #rec.ticks, 1, -1 do
                local ok, done = pcall(rec.ticks[slot], age)
                if not ok then Util.note("tracer fx tick" .. tostring(done), "tracer fx:", done) end
                if not ok or done == true then table.remove(rec.ticks, slot) end
            end
        end
    end
end

function Tracers.make(rec, class, props, parent)
    local object = Instance.new(class)
    object.Name = Util.randomName()
    rec.objects[#rec.objects + 1] = object
    for key, value in pairs(props) do object[key] = value end
    object.Parent = parent or rec.holder
    return object
end

function Tracers.dropFx(rec)
    for index = #rec.objects, 1, -1 do
        local object = rec.objects[index]
        pcall(object.Destroy, object)
        rec.objects[index] = nil
    end
    rec.ticks = {}
end

function Tracers.solid(frame, size)
    return {
        Anchored = true, CanCollide = false, CanQuery = false, CanTouch = false, CastShadow = false,
        Transparency = 1, Size = size or Vector3.new(0.2, 0.2, 0.2), CFrame = frame,
    }
end

function Tracers.curve(...)
    local values, keys = { ... }, {}
    for index = 1, #values, 2 do keys[#keys + 1] = NumberSequenceKeypoint.new(values[index], values[index + 1]) end
    return NumberSequence.new(keys)
end

function Tracers.frame(position, ahead)
    if ahead and ahead.Magnitude > 1e-4 then return CFrame.new(position, position + ahead) * CFrame.Angles(0, math.pi / 2, 0) end
    return CFrame.new(position)
end

function Tracers.point(rec, position, ahead)
    local point = Tracers.make(rec, "Attachment", {})
    point.WorldCFrame = Tracers.frame(position, ahead)
    return point
end

function Tracers.nodePoints(rec, ctx)
    local points, nodes = {}, ctx.nodes
    for index, position in ipairs(nodes) do
        points[index] = Tracers.point(rec, position, nodes[math.min(index + 1, #nodes)] - nodes[math.max(index - 1, 1)])
    end
    return points
end

function Tracers.distScale(position)
    local camera = propGet(Workspace, "CurrentCamera")
    local frame = camera and propGet(camera, "CFrame")
    if typeof(frame) ~= "CFrame" or typeof(position) ~= "Vector3" then return 1 end
    return math.clamp((position - frame.Position).Magnitude / 35, 1, 6)
end

function Tracers.sized(size, k, floor)
    if type(size) == "number" then size = NumberSequence.new(size) end
    local keys = typeof(size) == "NumberSequence" and size.Keypoints
    if type(keys) ~= "table" or #keys == 0 then return size end
    floor = (floor or Tracers.minSize) * k
    local out = {}
    local function value(key) return key.Time < 0.7 and math.max(key.Value * k, floor) or key.Value * k end
    for index, key in ipairs(keys) do
        local previous = keys[index - 1]
        if previous and previous.Time < 0.7 and key.Time > 0.7 then
            local span = key.Time - previous.Time
            local at = previous.Value + (key.Value - previous.Value) * (0.7 - previous.Time) / span
            out[#out + 1] = NumberSequenceKeypoint.new(0.7, math.max(at * k, floor), 0)
        end
        out[#out + 1] = NumberSequenceKeypoint.new(key.Time, value(key), (key.Envelope or 0) * k)
    end
    return NumberSequence.new(out)
end

function Tracers.emitter(rec, parent, props)
    local caps = Tracers.caps
    if rec.emitters >= caps.emitters then return nil end
    rec.emitters = rec.emitters + 1
    local base = {
        Texture = SPARK, LightEmission = 1, LightInfluence = 0, Rate = 0, Enabled = false, SpreadAngle = Vector2.new(180, 180),
        Rotation = NumberRange.new(0, 360), Transparency = Tracers.curve(0, 0, 1, 1),
    }
    for key, value in pairs(props) do base[key] = value end
    local rate = math.min(base.Rate, caps.rate)
    base.Rate = 0
    local life = base.Lifetime
    if life == nil or life.Max > caps.life then base.Lifetime = NumberRange.new(math.min(life and life.Min or 1, caps.life), caps.life) end
    if base.Lifetime.Max < 0.25 then base.Lifetime = NumberRange.new(math.max(base.Lifetime.Min, 0.15), 0.25) end
    if base.Size ~= nil then base.Size = Tracers.sized(base.Size, rec.sizeScale or 1) end
    local emitter = Tracers.make(rec, "ParticleEmitter", base, parent)
    if rec.bright ~= 1 then propSet(emitter, "Brightness", rec.bright) end
    Tracers.owner[emitter] = { rec = rec, life = base.Lifetime.Max }
    if rate > 0 then Tracers.stream(rec, emitter, rate) end
    return emitter
end

function Tracers.burst(emitter, count)
    if not emitter or not (count > 0) then return end
    local amount = math.min(math.max(1, math.floor(count + 0.5)), Tracers.caps.burst)
    if pcall(emitter.Emit, emitter, amount) then
        local own = Tracers.owner[emitter]
        if own then own.rec.quietAt = math.max(own.rec.quietAt or 0, os.clock() + own.life) end
    end
end

function Tracers.stream(rec, emitter, rate)
    local acc, last = 1, nil
    rec.ticks[#rec.ticks + 1] = function(age)
        if emitter.Parent == nil then return true end
        if emitter.Enabled then
            acc = acc + rate * (age - (last or age))
            if acc >= 1 then
                local count = math.floor(acc)
                acc = acc - count
                Tracers.burst(emitter, count)
            end
        end
        last = age
        return false
    end
end

function Tracers.perNode(rec, ctx, points, build)
    local list, scale = {}, rec.sizeScale
    for index, point in ipairs(points) do
        rec.sizeScale = ctx.scales and ctx.scales[index] or scale
        list[index] = Tracers.emitter(rec, point, build(ctx.t[index], index)) or false
    end
    rec.sizeScale = scale
    return list
end

function Tracers.sweep(rec, ctx, list, count)
    local fired, total = 0, #ctx.nodes
    rec.ticks[#rec.ticks + 1] = function(age)
        while fired < total and age >= ctx.travel * ctx.t[fired + 1] do
            fired = fired + 1
            Tracers.burst(list[fired] or nil, count)
        end
        return fired >= total
    end
end

function Tracers.at(ctx, u)
    local path, cumulative = ctx.path, ctx.cumulative
    local length = math.clamp(u, 0, 1) * ctx.total
    local cursor = 2
    while cursor < #path and cumulative[cursor] < length do cursor = cursor + 1 end
    local from, to = path[cursor - 1], path[cursor]
    local span = cumulative[cursor] - cumulative[cursor - 1]
    local k = span > 1e-6 and math.clamp((length - cumulative[cursor - 1]) / span, 0, 1) or 0
    local direction = to - from
    if direction.Magnitude < 1e-6 then direction = ctx.chord end
    return from + direction * k, direction.Unit
end

function Tracers.runner(rec, ctx, width, arrive)
    local part = Tracers.make(rec, "Part", Tracers.solid(CFrame.new(ctx.path[1])))
    local top = Tracers.make(rec, "Attachment", { Position = Vector3.new(0, width / 2, 0) }, part)
    local bottom = Tracers.make(rec, "Attachment", { Position = Vector3.new(0, -width / 2, 0) }, part)
    rec.ticks[#rec.ticks + 1] = function(age)
        local u = math.clamp(age / ctx.travel, 0, 1)
        part.CFrame = CFrame.new((Tracers.at(ctx, u)))
        if u >= 1 and arrive then arrive() end
        return u >= 1
    end
    return part, top, bottom
end

function Tracers.core(rec, ctx, points, width, alpha, tint)
    local list = {}
    for index = 1, #points - 1 do
        local beam = Tracers.make(rec, "Beam", {
            Attachment0 = points[index], Attachment1 = points[index + 1], FaceCamera = true, LightEmission = 1, LightInfluence = 0, Segments = 1,
            Width0 = width, Width1 = width, Transparency = NumberSequence.new(alpha),
            Color = ColorSequence.new(tint(ctx.colorAt(ctx.t[index])), tint(ctx.colorAt(ctx.t[index + 1]))),
        })
        propSet(beam, "Brightness", 2 * rec.bright)
        list[#list + 1] = beam
        rec.beams = rec.beams + 1
    end
    return list
end

function Tracers.fadeOut(rec, list, alpha, from, length)
    rec.ticks[#rec.ticks + 1] = function(age)
        local k = math.clamp((age - from) / length, 0, 1)
        if k > 0 then
            local value = NumberSequence.new(alpha + (1 - alpha) * k)
            for _, beam in ipairs(list) do propSet(beam, "Transparency", value) end
        end
        return k >= 1
    end
end

function Tracers.impact(rec, ctx, specs)
    if not ctx.hit then return end
    local point = Tracers.make(rec, "Part", Tracers.solid(CFrame.new(ctx.hit), Vector3.new(0.05, 0.05, 0.05)))
    local list, scale = {}, rec.sizeScale
    rec.sizeScale = Tracers.distScale(ctx.hit)
    for _, spec in ipairs(specs) do list[#list + 1] = { emitter = Tracers.emitter(rec, point, spec.props), count = spec.count } end
    rec.sizeScale = scale
    rec.ticks[#rec.ticks + 1] = function(age)
        if age < ctx.travel then return false end
        for _, item in ipairs(list) do Tracers.burst(item.emitter, item.count * ctx.density) end
        return true
    end
end

function Tracers.spawnFx(name, path, color, hit, speed, mine)
    local camera = propGet(Workspace, "CurrentCamera")
    if not camera then return false end
    local cumulative, total = Tracers.measure(path)
    if total < 1 then return false end
    local nodes = Tracers.nodes(path, cumulative, total, mine == false and 1 or math.clamp(math.ceil(total / 16), 3, 11))
    local gradient = flag("trace_gradient", false)
    local rainbow = gradient and flag("trace_rainbow", false)
    local start = flag("trace_grad_start", Color3.fromRGB(255, 94, 94))
    local finish = flag("trace_grad_end", Color3.fromRGB(94, 160, 255))
    local ctx = {
        path = path, cumulative = cumulative, total = total, nodes = nodes, t = {}, color = color, chord = path[#path] - path[1],
        hit = flag("trace_fx_impact", true) and hit or nil,
        travel = math.clamp(total / math.max(type(speed) == "number" and speed or 0, 300), 0.03, 1.2),
        keep = math.clamp(flag("trace_time", 4), 0.5, 10), density = math.clamp(flag("trace_fx_density", 1), 0.25, 3),
        scale = math.clamp(flag("trace_width", 1), 0.2, 3), psize = math.clamp(flag("trace_fx_size", 1), 0.25, 3),
        fade = gradient and math.clamp(flag("trace_grad_fade", 0), 0, 1) or 0,
    }
    if ctx.chord.Magnitude < 1e-6 then ctx.chord = Vector3.new(0, 0, -1) end
    ctx.scales = {}
    for index = 1, #nodes do
        ctx.t[index] = (index - 1) / (#nodes - 1)
        ctx.scales[index] = Tracers.distScale(nodes[index])
    end
    function ctx.colorAt(t)
        if rainbow then return Color3.fromHSV((t * 0.8) % 1, 0.85, 1) end
        if gradient then return Util.lerpColor(start, finish, t) end
        return color
    end
    local glow = flag("trace_glow", false)
    local rec = { objects = {}, ticks = {}, emitters = 0, beams = 0, born = os.clock(), bright = glow and 1 + 0.2 * math.clamp(flag("trace_glow_strength", 4), 0, 10) or 1,
        mine = mine ~= false, travel = ctx.travel, sizeScale = Tracers.distScale(path[math.ceil(#path / 2)]) }
    local build = rec.mine and Tracers.particle[name] or Tracers.cheap
    local ok = Util.guard("tracer fx " .. name, function()
        rec.holder = Tracers.make(rec, "Part", Tracers.solid(CFrame.new()), camera)
        rec.life = ctx.travel + build(rec, ctx) + 0.2
    end)
    if not ok then
        Tracers.dropFx(rec)
        return false
    end
    Tracers.evict(rec)
    Tracers.fx[#Tracers.fx + 1] = rec
    return true
end

function Tracers.evict(rec)
    local list, caps = Tracers.fx, Tracers.caps
    local beams, enemy = rec.beams, rec.mine and 0 or 1
    for _, other in ipairs(list) do
        beams = beams + other.beams
        if not other.mine then enemy = enemy + 1 end
    end
    local function over() return #list >= caps.records or beams > caps.beams or enemy > caps.enemy end
    while #list > 0 and over() do
        local pick
        for index, other in ipairs(list) do
            if not other.mine then
                pick = index
                break
            end
        end
        pick = pick or 1
        local oldest = table.remove(list, pick)
        beams = beams - oldest.beams
        if not oldest.mine then enemy = enemy - 1 end
        Tracers.dropFx(oldest)
    end
end

function Tracers.cheap(rec, ctx)
    local _, finish = Tracers.streak(rec, ctx, 0.2 * ctx.scale, 0.25, Tracers.plain, { hold = math.min(ctx.keep, 1), fade = 0.3 })
    Tracers.impact(rec, ctx, { { count = 6, props = {
        Lifetime = NumberRange.new(0.25, 0.4), Speed = NumberRange.new(6, 14), Drag = 2, Acceleration = Vector3.new(0, -40, 0),
        Size = Tracers.curve(0, 0.35 * ctx.psize, 1, 0), Color = ColorSequence.new(WHITE, ctx.color), Orientation = Enum.ParticleOrientation.VelocityParallel,
    } } })
    return finish
end

function Tracers.plain(color)
    return color
end

function Tracers.whiten(amount)
    return function(color) return Util.lerpColor(color, WHITE, amount) end
end

function Tracers.streak(rec, ctx, width, alpha, tint, opts)
    opts = opts or {}
    local nodes, list = ctx.nodes, {}
    for index = 1, #nodes - 1 do
        local ahead = nodes[index + 1] - nodes[index]
        local t0, t1 = ctx.t[index], ctx.t[index + 1]
        local a0, a1 = alpha + (1 - alpha) * ctx.fade * t0, alpha + (1 - alpha) * ctx.fade * t1
        local base = Tracers.point(rec, nodes[index], ahead)
        local tip = Tracers.point(rec, opts.instant and nodes[index + 1] or nodes[index], ahead)
        local beam = Tracers.make(rec, "Beam", {
            Attachment0 = base, Attachment1 = tip, FaceCamera = true, LightEmission = opts.emission or 1, LightInfluence = 0, Segments = 1,
            Width0 = width, Width1 = width, Transparency = NumberSequence.new(a0, a1), Color = ColorSequence.new(tint(ctx.colorAt(t0)), tint(ctx.colorAt(t1))),
        })
        propSet(beam, "Brightness", (opts.bright or 2) * rec.bright)
        if opts.z then propSet(beam, "ZOffset", opts.z) end
        rec.beams = rec.beams + 1
        list[index] = { beam = beam, tip = tip, t0 = t0, t1 = t1, a0 = a0, a1 = a1, open = not opts.instant }
    end
    if not opts.instant then
        rec.ticks[#rec.ticks + 1] = function(age)
            local u, open = math.clamp(age / ctx.travel, 0, 1), false
            for _, seg in ipairs(list) do
                if seg.open and u > seg.t0 then
                    local position, direction = Tracers.at(ctx, math.min(u, seg.t1))
                    seg.tip.WorldCFrame = Tracers.frame(position, direction)
                    seg.open = u < seg.t1
                end
                open = open or seg.open
            end
            return not open
        end
    end
    local from, length = ctx.travel + (opts.hold or ctx.keep), opts.fade or 0.4
    rec.ticks[#rec.ticks + 1] = function(age)
        local k = math.clamp((age - from) / length, 0, 1)
        if k > 0 then
            for _, seg in ipairs(list) do seg.beam.Transparency = NumberSequence.new(seg.a0 + (1 - seg.a0) * k, seg.a1 + (1 - seg.a1) * k) end
        end
        return k >= 1
    end
    return list, from + length - ctx.travel
end

function Tracers.reveal(rec, ctx, list, alpha)
    local shown = 0
    for _, beam in ipairs(list) do beam.Transparency = NumberSequence.new(1) end
    rec.ticks[#rec.ticks + 1] = function(age)
        while shown < #list and age >= ctx.travel * ctx.t[shown + 1] do
            shown = shown + 1
            list[shown].Transparency = NumberSequence.new(alpha)
        end
        return shown >= #list
    end
end

Tracers.particle.Comet = function(rec, ctx)
    local s, p = ctx.scale, ctx.psize
    local linger = { hold = ctx.keep * 0.6, fade = 0.6 }
    local _, finish = Tracers.streak(rec, ctx, 0.35 * s, 0.6, Tracers.plain, linger)
    Tracers.streak(rec, ctx, 0.08 * s, 0, Tracers.whiten(0.6), { hold = linger.hold, fade = linger.fade, bright = 3 })
    local head
    local part, top, bottom = Tracers.runner(rec, ctx, 0.45 * s, function() if head then head.Enabled = false end end)
    Tracers.make(rec, "Trail", {
        Attachment0 = top, Attachment1 = bottom, FaceCamera = true, LightEmission = 1, LightInfluence = 0, Lifetime = math.clamp(ctx.travel * 0.35, 0.05, 0.3),
        Color = ColorSequence.new(Util.lerpColor(ctx.colorAt(1), WHITE, 0.5), ctx.colorAt(0)), Transparency = NumberSequence.new(0, 1), WidthScale = NumberSequence.new(1, 0.1),
    }, part)
    Tracers.make(rec, "PointLight", { Color = ctx.color, Brightness = 2 * rec.bright, Range = 10 }, part)
    head = Tracers.emitter(rec, part, {
        Rate = 120, Enabled = true, Lifetime = NumberRange.new(0.25, 0.5), Speed = NumberRange.new(0.5, 2.5),
        Size = Tracers.curve(0, 0.45 * p, 1, 0), Color = ColorSequence.new(WHITE, ctx.colorAt(0)),
    })
    local tail = Tracers.perNode(rec, ctx, Tracers.nodePoints(rec, ctx), function(t)
        return {
            Lifetime = NumberRange.new(0.4, 0.9), Speed = NumberRange.new(1, 3), Acceleration = Vector3.new(0, -4, 0),
            Size = Tracers.curve(0, 0.25 * p, 1, 0), Color = ColorSequence.new(WHITE, ctx.colorAt(t)),
        }
    end)
    Tracers.sweep(rec, ctx, tail, 4 * ctx.density)
    Tracers.impact(rec, ctx, {
        { count = 1, props = { Texture = Tracers.flare, Lifetime = NumberRange.new(0.15, 0.2), Speed = NumberRange.new(0, 0), Size = Tracers.curve(0, 2.5 * p, 1, 0), Color = ColorSequence.new(WHITE, ctx.colorAt(1)) } },
        { count = 18, props = { Lifetime = NumberRange.new(0.3, 0.7), Speed = NumberRange.new(8, 18), Drag = 4, Size = Tracers.curve(0, 0.4 * p, 1, 0), Color = ColorSequence.new(WHITE, ctx.colorAt(1)) } },
    })
    return math.max(finish, 1)
end

Tracers.particle.Plasma = function(rec, ctx)
    local s, p = ctx.scale, ctx.psize
    local hold = math.max(ctx.keep, 1)
    local points = Tracers.nodePoints(rec, ctx)
    local _, finish = Tracers.streak(rec, ctx, 0.08 * s, 0, Tracers.whiten(0.75), { hold = hold, bright = 3 })
    local inner = Tracers.core(rec, ctx, points, 0.2 * s, 0.2, Tracers.whiten(0.4))
    local outer = Tracers.core(rec, ctx, points, 0.75 * s, 0.55, Tracers.plain)
    Tracers.reveal(rec, ctx, inner, 0.2)
    Tracers.reveal(rec, ctx, outer, 0.55)
    local sparks = Tracers.perNode(rec, ctx, points, function(t)
        return {
            Orientation = Enum.ParticleOrientation.VelocityParallel, Lifetime = NumberRange.new(0.08, 0.22), Speed = NumberRange.new(6, 14),
            Size = Tracers.curve(0, 0.15 * p, 1, 0), Color = ColorSequence.new(WHITE, ctx.colorAt(t)),
        }
    end)
    Tracers.sweep(rec, ctx, sparks, 6 * ctx.density)
    local step, settle = -1, ctx.travel + 0.45
    rec.ticks[#rec.ticks + 1] = function(age)
        local frame = math.floor(age / 0.05)
        if frame == step then return false end
        step = frame
        local spread = age < settle and 0.45 * s or 0
        for index = 2, #points - 1 do
            local offset = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * (2 * spread)
            points[index].WorldPosition = ctx.nodes[index] + offset
            if spread > 0 and frame % 3 == 0 and age >= ctx.travel * ctx.t[index] then Tracers.burst(sparks[index] or nil, 2 * ctx.density) end
        end
        return age >= settle
    end
    Tracers.fadeOut(rec, inner, 0.2, ctx.travel + hold, 0.4)
    Tracers.fadeOut(rec, outer, 0.55, ctx.travel + hold, 0.4)
    Tracers.impact(rec, ctx, {
        { count = 1, props = { Lifetime = NumberRange.new(0.25, 0.3), Speed = NumberRange.new(0, 0), Size = Tracers.curve(0, 3 * p, 1, 0), Color = ColorSequence.new(WHITE, ctx.colorAt(1)) } },
        { count = 16, props = { Orientation = Enum.ParticleOrientation.VelocityParallel, Lifetime = NumberRange.new(0.1, 0.3), Speed = NumberRange.new(10, 22), Size = Tracers.curve(0, 0.2 * p, 1, 0), Color = ColorSequence.new(WHITE, ctx.colorAt(1)) } },
    })
    return finish
end

Tracers.particle["Smoke ribbon"] = function(rec, ctx)
    local s, p = ctx.scale, ctx.psize
    local function soft(t) return Util.lerpColor(ctx.colorAt(t), WHITE, 0.3) end
    Tracers.streak(rec, ctx, 0.07 * s, 0.15, Tracers.whiten(0.5), { hold = math.min(ctx.keep, 0.5), fade = 0.5 })
    local part, top, bottom = Tracers.runner(rec, ctx, 0.5 * s)
    Tracers.make(rec, "Trail", {
        Attachment0 = top, Attachment1 = bottom, FaceCamera = true, Texture = SMOKE, TextureMode = Enum.TextureMode.Stretch, LightEmission = 0.2, LightInfluence = 0.5,
        Lifetime = ctx.keep, Color = ColorSequence.new(soft(1), soft(0)), Transparency = Tracers.curve(0, 0.35, 0.7, 0.6, 1, 1), WidthScale = NumberSequence.new(1, 3),
    }, part)
    local puffs = Tracers.perNode(rec, ctx, Tracers.nodePoints(rec, ctx), function(t)
        return {
            Texture = SMOKE, LightEmission = 0.15, LightInfluence = 0.6, Lifetime = NumberRange.new(1.4, 2.4), Speed = NumberRange.new(0.2, 0.6),
            RotSpeed = NumberRange.new(-30, 30), Size = Tracers.curve(0, 0.5 * p, 1, 2.6 * p), Transparency = Tracers.curve(0, 0.55, 1, 1),
            Color = ColorSequence.new(soft(t)),
        }
    end)
    Tracers.sweep(rec, ctx, puffs, 2 * ctx.density)
    Tracers.impact(rec, ctx, {
        { count = 6, props = { Texture = SMOKE, LightEmission = 0.15, LightInfluence = 0.6, Lifetime = NumberRange.new(1.2, 2), Speed = NumberRange.new(2, 5), Drag = 2, Size = Tracers.curve(0, 1 * p, 1, 4 * p), Transparency = Tracers.curve(0, 0.4, 1, 1), Color = ColorSequence.new(soft(1)) } },
        { count = 8, props = { Lifetime = NumberRange.new(0.2, 0.5), Speed = NumberRange.new(6, 14), Size = Tracers.curve(0, 0.2 * p, 1, 0), Color = ColorSequence.new(WHITE, ctx.colorAt(1)) } },
    })
    return math.max(ctx.keep, 2.4)
end

Tracers.particle.Frost = function(rec, ctx)
    local s, p = ctx.scale, ctx.psize
    local function icy(amount) return function(c) return Util.lerpColor(c, Tracers.ice, amount) end end
    local _, finish = Tracers.streak(rec, ctx, 0.45 * s, 0.6, icy(0.4), { z = -0.05 })
    Tracers.streak(rec, ctx, 0.1 * s, 0.05, icy(0.7), { bright = 2.5 })
    local crystals = Tracers.perNode(rec, ctx, Tracers.nodePoints(rec, ctx), function(t)
        return {
            Lifetime = NumberRange.new(1, 1.8), Speed = NumberRange.new(0.2, 1), Drag = 1.5, Acceleration = Vector3.new(0, -2.5, 0), RotSpeed = NumberRange.new(-20, 20),
            Size = Tracers.curve(0, 0.22 * p, 1, 0.05 * p), Color = ColorSequence.new(Util.lerpColor(ctx.colorAt(t), Tracers.ice, 0.5), WHITE),
        }
    end)
    Tracers.sweep(rec, ctx, crystals, 5 * ctx.density)
    Tracers.impact(rec, ctx, {
        { count = 6, props = { Texture = SMOKE, LightEmission = 0.3, Lifetime = NumberRange.new(0.8, 1.4), Speed = NumberRange.new(1, 3), Drag = 1, Size = Tracers.curve(0, 1 * p, 1, 4 * p), Transparency = Tracers.curve(0, 0.4, 1, 1), Color = ColorSequence.new(Tracers.ice, WHITE) } },
        { count = 16, props = { Orientation = Enum.ParticleOrientation.VelocityParallel, Lifetime = NumberRange.new(0.4, 0.9), Speed = NumberRange.new(6, 14), Acceleration = Vector3.new(0, -20, 0), Size = Tracers.curve(0, 0.25 * p, 1, 0), Color = ColorSequence.new(WHITE, Tracers.ice) } },
    })
    return math.max(finish, 1.8)
end

Tracers.particle.Railgun = function(rec, ctx)
    local s, p = ctx.scale, ctx.psize
    local linger = { hold = ctx.keep, fade = 0.8 }
    local _, finish = Tracers.streak(rec, ctx, 0.6 * s, 0.45, Tracers.plain, { hold = linger.hold, fade = linger.fade, z = -0.05 })
    Tracers.streak(rec, ctx, 0.14 * s, 0, Tracers.whiten(0.75), { hold = linger.hold, fade = linger.fade, bright = 3 })
    local rings = Tracers.perNode(rec, ctx, Tracers.nodePoints(rec, ctx), function(t)
        return {
            Texture = Tracers.ring, EmissionDirection = Enum.NormalId.Right, SpreadAngle = Vector2.new(0, 0), Speed = NumberRange.new(0.6, 1.2), Drag = 1.5,
            Orientation = Enum.ParticleOrientation.VelocityPerpendicular, Lifetime = NumberRange.new(0.9, 1.6), RotSpeed = NumberRange.new(90, 180),
            Size = Tracers.curve(0, 0.3 * p, 0.3, 0.8 * p, 1, 1.1 * p), Transparency = Tracers.curve(0, 0.1, 1, 1),
            Color = ColorSequence.new(Util.lerpColor(ctx.colorAt(t), WHITE, 0.4), ctx.colorAt(t)),
        }
    end)
    Tracers.sweep(rec, ctx, rings, 2 * ctx.density)
    Tracers.impact(rec, ctx, {
        { count = 1, props = { Texture = Tracers.flare, Lifetime = NumberRange.new(0.2, 0.3), Speed = NumberRange.new(0, 0), Size = Tracers.curve(0, 3.5 * p, 1, 0), Color = ColorSequence.new(WHITE, ctx.colorAt(1)) } },
        { count = 3, props = { Texture = Tracers.ring, Lifetime = NumberRange.new(0.4, 0.7), Speed = NumberRange.new(0, 0), Size = Tracers.curve(0, 0.4 * p, 1, 3 * p), Transparency = Tracers.curve(0, 0.1, 1, 1), Color = ColorSequence.new(ctx.colorAt(1)) } },
        { count = 20, props = { Orientation = Enum.ParticleOrientation.VelocityParallel, Lifetime = NumberRange.new(0.2, 0.5), Speed = NumberRange.new(12, 26), Drag = 3, Size = Tracers.curve(0, 0.2 * p, 1, 0), Color = ColorSequence.new(WHITE, ctx.colorAt(1)) } },
    })
    return math.max(finish, 1.8)
end

Tracers.particle.Laser = function(rec, ctx)
    local s, p = ctx.scale, ctx.psize
    ctx.travel = 0.03
    local linger = { instant = true, hold = ctx.keep, fade = 0.25 }
    local _, finish = Tracers.streak(rec, ctx, 0.24 * s, 0.82, Tracers.plain, { instant = true, hold = linger.hold, fade = linger.fade, z = -0.05 })
    Tracers.streak(rec, ctx, 0.05 * s, 0, Tracers.plain, { instant = true, hold = linger.hold, fade = linger.fade, bright = 4 })
    Tracers.streak(rec, ctx, 0.02 * s, 0, Tracers.whiten(0.85), { instant = true, hold = linger.hold, fade = linger.fade, bright = 4 })
    local shimmer = Tracers.perNode(rec, ctx, Tracers.nodePoints(rec, ctx), function(t)
        return {
            Texture = SMOKE, LightEmission = 0.4, Lifetime = NumberRange.new(0.6, 1.2), Speed = NumberRange.new(0.2, 0.6), Acceleration = Vector3.new(0, 1.5, 0),
            RotSpeed = NumberRange.new(-40, 40), Size = Tracers.curve(0, 0.15 * p, 1, 0.6 * p), Transparency = Tracers.curve(0, 0.85, 1, 1),
            Color = ColorSequence.new(Util.lerpColor(ctx.colorAt(t), WHITE, 0.5)),
        }
    end)
    Tracers.sweep(rec, ctx, shimmer, 2 * ctx.density)
    local again, stop = 0.35, ctx.travel + ctx.keep
    rec.ticks[#rec.ticks + 1] = function(age)
        if age >= again and age < stop then
            again = age + 0.35
            for _, emitter in ipairs(shimmer) do Tracers.burst(emitter or nil, ctx.density) end
        end
        return age >= stop
    end
    Tracers.impact(rec, ctx, {
        { count = 1, props = { Texture = Tracers.flare, Lifetime = NumberRange.new(0.2, 0.3), Speed = NumberRange.new(0, 0), Size = Tracers.curve(0, 1.6 * p, 1, 0.8 * p), Color = ColorSequence.new(WHITE, ctx.colorAt(1)) } },
        { count = 14, props = { Orientation = Enum.ParticleOrientation.VelocityParallel, Lifetime = NumberRange.new(0.15, 0.4), Speed = NumberRange.new(8, 18), Acceleration = Vector3.new(0, -30, 0), Size = Tracers.curve(0, 0.15 * p, 1, 0), Color = ColorSequence.new(WHITE, ctx.colorAt(1)) } },
    })
    return math.max(finish, 1.2)
end

Tracers.particle["Ion bolt"] = function(rec, ctx)
    local s, p = ctx.scale, ctx.psize
    local stop = ctx.travel + ctx.keep
    local points = Tracers.nodePoints(rec, ctx)
    local _, finish = Tracers.streak(rec, ctx, 0.05 * s, 0.4, Tracers.whiten(0.5))
    local bolt = Tracers.core(rec, ctx, points, 0.14 * s, 0, Tracers.whiten(0.5))
    local halo = Tracers.core(rec, ctx, points, 0.5 * s, 0.6, Tracers.plain)
    Tracers.reveal(rec, ctx, bolt, 0)
    Tracers.reveal(rec, ctx, halo, 0.6)
    local sparks = Tracers.perNode(rec, ctx, points, function(t)
        return {
            Orientation = Enum.ParticleOrientation.VelocityParallel, Lifetime = NumberRange.new(0.08, 0.25), Speed = NumberRange.new(8, 16),
            Size = Tracers.curve(0, 0.14 * p, 1, 0), Color = ColorSequence.new(WHITE, ctx.colorAt(t)),
        }
    end)
    Tracers.sweep(rec, ctx, sparks, 4 * ctx.density)
    local flicker = {}
    for index = 2, #points - 1, 3 do
        local emitter = Tracers.emitter(rec, points[index], {
            Texture = Tracers.bolt, Lifetime = NumberRange.new(0.06, 0.14), Speed = NumberRange.new(0, 0),
            Size = Tracers.curve(0, 1.1 * p, 1, 0.5 * p), Color = ColorSequence.new(WHITE, ctx.colorAt(ctx.t[index])),
        })
        if emitter then flicker[#flicker + 1] = { emitter = emitter, at = ctx.travel * ctx.t[index] } end
    end
    local step = -1
    rec.ticks[#rec.ticks + 1] = function(age)
        local frame = math.floor(age / 0.06)
        if frame == step then return false end
        step = frame
        for index = 2, #points - 1 do
            local offset = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * (1.2 * s)
            points[index].WorldPosition = ctx.nodes[index] + offset
        end
        if frame % 2 == 0 then
            for _, item in ipairs(flicker) do
                if age >= item.at then Tracers.burst(item.emitter, 1) end
            end
        end
        return age >= stop
    end
    Tracers.fadeOut(rec, bolt, 0, stop, 0.4)
    Tracers.fadeOut(rec, halo, 0.6, stop, 0.4)
    Tracers.impact(rec, ctx, {
        { count = 3, props = { Texture = Tracers.bolt, Lifetime = NumberRange.new(0.1, 0.25), Speed = NumberRange.new(0, 0), Size = Tracers.curve(0, 1.8 * p, 1, 0.6 * p), Color = ColorSequence.new(WHITE, ctx.colorAt(1)) } },
        { count = 18, props = { Orientation = Enum.ParticleOrientation.VelocityParallel, Lifetime = NumberRange.new(0.1, 0.3), Speed = NumberRange.new(10, 22), Size = Tracers.curve(0, 0.16 * p, 1, 0), Color = ColorSequence.new(WHITE, ctx.colorAt(1)) } },
    })
    return math.max(ctx.keep + 0.4, finish)
end

Tracers.particle["Tracer round"] = function(rec, ctx)
    local s, p = ctx.scale, ctx.psize
    local hot = Util.lerpColor(ctx.color, Color3.fromRGB(255, 190, 90), 0.35)
    local haze = math.min(ctx.keep, 2.5)
    local _, finish = Tracers.streak(rec, ctx, 0.06 * s, 0.55, Tracers.whiten(0.3), { hold = math.min(ctx.keep, 0.25), fade = 0.35 })
    local part, top, bottom = Tracers.runner(rec, ctx, 0.16 * s)
    local slug = Tracers.make(rec, "Trail", {
        Attachment0 = top, Attachment1 = bottom, FaceCamera = true, LightEmission = 1, LightInfluence = 0, Lifetime = math.clamp(ctx.travel * 0.12, 0.03, 0.08),
        Color = ColorSequence.new(WHITE, hot), Transparency = NumberSequence.new(0, 0.6), WidthScale = NumberSequence.new(1, 0.4),
    }, part)
    propSet(slug, "Brightness", 3 * rec.bright)
    Tracers.make(rec, "Trail", {
        Attachment0 = top, Attachment1 = bottom, FaceCamera = true, Texture = SMOKE, TextureMode = Enum.TextureMode.Stretch, LightEmission = 0.1, LightInfluence = 0.7,
        Lifetime = haze, Color = ColorSequence.new(Util.lerpColor(ctx.colorAt(0), Color3.fromRGB(150, 150, 150), 0.75)),
        Transparency = Tracers.curve(0, 0.75, 1, 1), WidthScale = NumberSequence.new(0.6, 2.5),
    }, part)
    Tracers.make(rec, "PointLight", { Color = hot, Brightness = 2 * rec.bright, Range = 6 }, part)
    local shed = Tracers.perNode(rec, ctx, Tracers.nodePoints(rec, ctx), function()
        return {
            Orientation = Enum.ParticleOrientation.VelocityParallel, Lifetime = NumberRange.new(0.1, 0.25), Speed = NumberRange.new(2, 6), Drag = 3,
            Size = Tracers.curve(0, 0.08 * p, 1, 0), Color = ColorSequence.new(WHITE, hot),
        }
    end)
    Tracers.sweep(rec, ctx, shed, 1.5 * ctx.density)
    Tracers.impact(rec, ctx, {
        { count = 14, props = { Orientation = Enum.ParticleOrientation.VelocityParallel, Lifetime = NumberRange.new(0.15, 0.4), Speed = NumberRange.new(8, 18), Acceleration = Vector3.new(0, -40, 0), Size = Tracers.curve(0, 0.14 * p, 1, 0), Color = ColorSequence.new(WHITE, hot) } },
        { count = 4, props = { Texture = SMOKE, LightEmission = 0, LightInfluence = 1, Lifetime = NumberRange.new(0.8, 1.4), Speed = NumberRange.new(1, 3), Drag = 2, Size = Tracers.curve(0, 0.4 * p, 1, 1.8 * p), Transparency = Tracers.curve(0, 0.55, 1, 1), Color = ColorSequence.new(Color3.fromRGB(170, 165, 155)) } },
    })
    return math.max(finish, haze, 1)
end

Tracers.particle["Neon streak"] = function(rec, ctx)
    local s, p = ctx.scale, ctx.psize
    local _, finish = Tracers.streak(rec, ctx, 1.4 * s, 0.82, Tracers.plain, { fade = 0.9, z = -0.1 })
    Tracers.streak(rec, ctx, 0.6 * s, 0.35, Tracers.plain, { fade = 0.9, z = -0.05 })
    Tracers.streak(rec, ctx, 0.22 * s, 0, Tracers.whiten(0.55), { fade = 0.9, bright = 3 })
    local motes = Tracers.perNode(rec, ctx, Tracers.nodePoints(rec, ctx), function(t)
        return {
            Texture = Tracers.flare, Lifetime = NumberRange.new(0.4, 0.8), Speed = NumberRange.new(0.2, 0.8), Drag = 2,
            Size = Tracers.curve(0, 0.5 * p, 1, 0), Transparency = Tracers.curve(0, 0.4, 1, 1), Color = ColorSequence.new(ctx.colorAt(t)),
        }
    end)
    Tracers.sweep(rec, ctx, motes, 2 * ctx.density)
    Tracers.impact(rec, ctx, {
        { count = 1, props = { Texture = Tracers.flare, Lifetime = NumberRange.new(0.25, 0.35), Speed = NumberRange.new(0, 0), Size = Tracers.curve(0, 3 * p, 1, 0), Transparency = Tracers.curve(0, 0.2, 1, 1), Color = ColorSequence.new(ctx.colorAt(1)) } },
        { count = 12, props = { Lifetime = NumberRange.new(0.3, 0.6), Speed = NumberRange.new(6, 14), Drag = 4, Size = Tracers.curve(0, 0.3 * p, 1, 0), Color = ColorSequence.new(WHITE, ctx.colorAt(1)) } },
    })
    return finish
end

Tracers.particle.Void = function(rec, ctx)
    local s, p = ctx.scale, ctx.psize
    local purple = Color3.fromRGB(150, 60, 255)
    local function edge(c) return Util.lerpColor(c, purple, 0.6) end
    local _, finish = Tracers.streak(rec, ctx, 0.7 * s, 0.55, edge, { fade = 0.6, z = -0.05 })
    Tracers.streak(rec, ctx, 0.3 * s, 0, function(c) return Util.lerpColor(c, BLACK, 0.92) end, { fade = 0.6, emission = 0, bright = 1 })
    local wisps = Tracers.perNode(rec, ctx, Tracers.nodePoints(rec, ctx), function(t)
        return {
            Lifetime = NumberRange.new(0.6, 1.2), Speed = NumberRange.new(0.8, 2), Drag = 2, RotSpeed = NumberRange.new(-90, 90),
            Size = Tracers.curve(0, 0.25 * p, 1, 0), Color = ColorSequence.new(edge(ctx.colorAt(t)), Util.lerpColor(purple, BLACK, 0.6)),
        }
    end)
    Tracers.sweep(rec, ctx, wisps, 4 * ctx.density)
    Tracers.impact(rec, ctx, {
        { count = 3, props = { Texture = SMOKE, LightEmission = 0, LightInfluence = 0, Lifetime = NumberRange.new(0.4, 0.6), Speed = NumberRange.new(0, 0.5), Size = Tracers.curve(0, 2.5 * p, 1, 0), Transparency = Tracers.curve(0, 0.2, 1, 1), Color = ColorSequence.new(Util.lerpColor(purple, BLACK, 0.85)) } },
        { count = 16, props = { Lifetime = NumberRange.new(0.3, 0.7), Speed = NumberRange.new(6, 14), Drag = 4, Size = Tracers.curve(0, 0.25 * p, 1, 0), Color = ColorSequence.new(WHITE, edge(ctx.colorAt(1))) } },
    })
    return math.max(finish, 1.4)
end

Util.onUnload(function()
    for _, record in ipairs(Tracers.list) do Tracers.drop(record) end
    Tracers.list = {}
    for _, rec in ipairs(Tracers.fx) do Tracers.dropFx(rec) end
    Tracers.fx, Tracers.queue = {}, {}
end)

local Impacts = {
    list = {}, cap = 30, build = {},
    names = { "Spark burst", "Dust puff", "Glow ring", "Neon crater", "Electric arc", "Ember splash", "Ice shatter", "Portal ripple", "Hologram marker", "Ink splat",
        "Shock decal", "Plasma scorch", "Gold coins", "Pixel shatter", "Lightning strike", "Smoke column", "Neon splash" },
    ring = "rbxassetid://5857851812", bolt = "rbxassetid://5833323391", shard = "rbxassetid://6772766413", dust = "rbxassetid://14302399641",
    heart = "rbxassetid://5857851618", flare = "rbxassetid://8983307836",
}

function Impacts.run(rec, age)
    for slot = #rec.ticks, 1, -1 do
        local ok, done = pcall(rec.ticks[slot], age)
        if not ok then Util.note("fx tick" .. tostring(done), "fx tick:", done) end
        if not ok or done == true then table.remove(rec.ticks, slot) end
    end
end

function Impacts.surface(position, normal)
    local up = normal.Unit
    local ref = math.abs(up.Y) > 0.95 and Vector3.new(1, 0, 0) or Vector3.new(0, 1, 0)
    local right = up:Cross(ref).Unit
    local back = right:Cross(up)
    return CFrame.new(position.X, position.Y, position.Z, right.X, up.X, back.X, right.Y, up.Y, back.Y, right.Z, up.Z, back.Z)
end

function Impacts.onBody(instance)
    local ok, body = pcall(function()
        local parent = instance.Parent
        return Visible.bodies[parent] or (parent and Visible.bodies[parent.Parent]) or false
    end)
    return ok and body == true
end

function Impacts.normal(shot)
    local path = shot.path
    local direction = path[#path] - path[math.max(#path - 1, 1)]
    direction = direction.Magnitude > 1e-4 and direction.Unit or Vector3.new(0, -1, 0)
    local normal = shot.cast and propGet(shot.cast, "Normal")
    if typeof(normal) ~= "Vector3" or normal.Magnitude < 1e-3 then
        local probe = Game.cast(shot.hit - direction * 0.5, direction, Barrel.params)
        normal = probe and propGet(probe, "Normal")
    end
    if typeof(normal) ~= "Vector3" or normal.Magnitude < 1e-3 then normal = -direction end
    return normal.Unit, direction
end

function Impacts.fromBullet(info, mine, late)
    if not flag("impact_on", false) then return false end
    if not mine and not (flag("impact_enemy", false) and not Tracers.isTeam(info)) then return false end
    local shot = Tracers.solve(info, mine)
    if not (shot and shot.hit) then return false end
    local instance = shot.cast and propGet(shot.cast, "Instance")
    if instance and Impacts.onBody(instance) then return false end
    local normal, direction = Impacts.normal(shot)
    return Impacts.add(shot.hit, normal, direction, math.clamp((shot.time or 0) - (late or 0), 0, 2))
end

Tracers.onShot = Impacts.fromBullet

function Impacts.add(position, normal, direction, delay)
    local chosen, names = Util.set("impact_list", { "Spark burst" }), {}
    for _, name in ipairs(Impacts.names) do
        if chosen[name] then names[#names + 1] = name end
    end
    if #names == 0 then return false end
    local cap = math.clamp(math.floor(flag("impact_max", Impacts.cap)), 1, Impacts.cap)
    while #Impacts.list > cap do Tracers.dropFx(table.remove(Impacts.list, 1)) end
    if #Impacts.list == cap then
        local oldest = Impacts.list[1]
        if oldest.built and not Tracers.settled(oldest, os.clock()) then return false end
        Tracers.dropFx(table.remove(Impacts.list, 1))
    end
    local rec = { objects = {}, ticks = {}, emitters = 0, bright = 1, at = os.clock() + delay, names = names, pos = position, normal = normal, direction = direction }
    Impacts.list[#Impacts.list + 1] = rec
    if delay <= 0 then Impacts.spawn(rec) end
    return true
end

function Impacts.spawn(rec)
    rec.built, rec.born, rec.life = true, os.clock(), 0
    local camera = propGet(Workspace, "CurrentCamera")
    if not camera then return end
    rec.sizeScale = Tracers.distScale(rec.pos)
    local up = flag("impact_align", true) and rec.normal or Vector3.new(0, 1, 0)
    local ctx = {
        frame = Impacts.surface(rec.pos, up), up = up, direction = rec.direction,
        color = flag("impact_color", Color3.fromRGB(120, 200, 255)), alpha = Util.alpha("impact_color", 0),
        size = math.clamp(flag("impact_size", 1), 0.25, 3), life = math.clamp(flag("impact_time", 1.2), 0.2, 5),
        density = math.clamp(flag("impact_density", 1), 0.25, 3),
    }
    local ok = Util.guard("impact", function()
        rec.holder = Tracers.make(rec, "Part", Tracers.solid(ctx.frame), camera)
        for _, name in ipairs(rec.names) do
            rec.life = math.max(rec.life, Impacts.build[name](rec, ctx) or ctx.life)
        end
    end)
    if not ok then
        Tracers.dropFx(rec)
        rec.life = 0
    end
end

function Impacts.step(now)
    if #Impacts.list == 0 then return end
    if not flag("impact_on", false) then return Impacts.clear() end
    for index = #Impacts.list, 1, -1 do
        local rec = Impacts.list[index]
        if not rec.built and now >= rec.at then Impacts.spawn(rec) end
        if rec.built then
            local age = now - rec.born
            if age >= rec.life and Tracers.settled(rec, now) then
                Tracers.dropFx(rec)
                table.remove(Impacts.list, index)
            else
                Impacts.run(rec, age)
            end
        end
    end
end

function Impacts.clear()
    for _, rec in ipairs(Impacts.list) do Tracers.dropFx(rec) end
    Impacts.list = {}
end

Util.onUnload(Impacts.clear)

function Impacts.preload()
    local list, seen = {}, {}
    local function add(id)
        if type(id) == "string" and id:find("^rbxassetid://") and not seen[id] then
            seen[id] = true
            list[#list + 1] = id
        end
    end
    for _, id in ipairs({ Tracers.ring, Tracers.flare, Tracers.bolt, Impacts.ring, Impacts.bolt, Impacts.shard, Impacts.dust, Impacts.heart, Impacts.flare, DynSky.flare, DynSky.clouds, DynSky.galaxy, DynSky.nebula }) do add(id) end
    for _, preset in pairs(Tracers.presets()) do add(preset.Texture) end
    local ok, provider = pcall(game.GetService, game, "ContentProvider")
    if ok and provider then pcall(provider.PreloadAsync, provider, list) end
end

task.spawn(function() pcall(Impacts.preload) end)

function Impacts.adorn(rec, class, props, parent)
    local base = { Adornee = parent or rec.holder, AlwaysOnTop = false, ZIndex = 0, AdornCullingMode = Enum.AdornCullingMode.Never }
    for key, value in pairs(props) do base[key] = value end
    return Tracers.make(rec, class, base, parent)
end

function Impacts.disc(rec, radius, color, alpha, inner, lift)
    local disc = Impacts.adorn(rec, "CylinderHandleAdornment", {
        Radius = radius, Height = 0.05, Color3 = color, Transparency = alpha,
        CFrame = CFrame.new(0, lift or 0.02, 0) * CFrame.Angles(math.pi / 2, 0, 0),
    })
    if inner then propSet(disc, "InnerRadius", inner) end
    return disc
end

function Impacts.fade(rec, list, from, length)
    rec.ticks[#rec.ticks + 1] = function(age)
        local k = math.clamp((age - from) / length, 0, 1)
        if k > 0 then
            for _, item in ipairs(list) do item[1].Transparency = item[2] + (1 - item[2]) * k end
        end
        return k >= 1
    end
end

function Impacts.emit(rec, ctx, count, props)
    local emitter = Tracers.emitter(rec, rec.holder, props)
    Tracers.burst(emitter, count * ctx.density)
    return emitter
end

function Impacts.spray(spread, props)
    props.EmissionDirection, props.SpreadAngle = Enum.NormalId.Top, Vector2.new(spread, spread)
    return props
end

Impacts.build["Neon crater"] = function(rec, ctx)
    local s, a = ctx.size, ctx.alpha
    local pitAlpha, glowAlpha = math.max(a, 0.1), math.max(a, 0.7)
    local pit = Impacts.disc(rec, 0.45 * s, Util.lerpColor(ctx.color, BLACK, 0.85), pitAlpha, nil, 0.02)
    local rim = Impacts.disc(rec, 0.62 * s, ctx.color, a, 0.45 * s, 0.03)
    local glow = Impacts.disc(rec, 0.95 * s, ctx.color, glowAlpha, 0.62 * s, 0.025)
    local hold = ctx.life * 0.6
    rec.ticks[#rec.ticks + 1] = function(age)
        local k = math.clamp((age - hold) / (ctx.life - hold), 0, 1)
        local pulse = 0.5 + 0.5 * math.sin(age * 12)
        rim.Transparency = a + (1 - a) * (k + (1 - k) * 0.3 * pulse)
        glow.Transparency = glowAlpha + (1 - glowAlpha) * math.max(k, 0.5 * pulse)
        pit.Transparency = pitAlpha + (1 - pitAlpha) * k
        return age >= ctx.life
    end
    Impacts.emit(rec, ctx, 10, Impacts.spray(35, {
        Lifetime = NumberRange.new(0.6, 1.2), Speed = NumberRange.new(1 * s, 3 * s), Acceleration = Vector3.new(0, 4, 0), Drag = 1,
        Size = Tracers.curve(0, 0.18 * s, 1, 0), Color = ColorSequence.new(WHITE, ctx.color),
    }))
    return ctx.life
end

Impacts.build["Electric arc"] = function(rec, ctx)
    local s, a = ctx.size, ctx.alpha
    local chains, bolts = {}, {}
    for arc = 1, 4 do
        local chain = {}
        for index = 1, 4 do chain[index] = Tracers.make(rec, "Attachment", {}) end
        for index = 1, 3 do
            bolts[#bolts + 1] = Tracers.make(rec, "Beam", {
                Attachment0 = chain[index], Attachment1 = chain[index + 1], FaceCamera = true, LightEmission = 1, LightInfluence = 0, Segments = 1,
                Width0 = 0.09 * s, Width1 = 0.05 * s, Color = ColorSequence.new(WHITE, ctx.color), Transparency = NumberSequence.new(a),
            })
        end
        chains[arc] = chain
    end
    local function layout()
        for _, chain in ipairs(chains) do
            local angle, reach = math.random() * math.pi * 2, (0.6 + math.random() * 1.2) * s
            local finish = Vector3.new(math.cos(angle) * reach, 0.05, math.sin(angle) * reach)
            for index, point in ipairs(chain) do
                local t = (index - 1) / (#chain - 1)
                local jitter = Vector3.zero
                if index > 1 and index < #chain then jitter = Vector3.new(math.random() - 0.5, math.random() * 0.8, math.random() - 0.5) * (0.6 * s) end
                point.Position = finish * t + jitter + Vector3.new(0, 0.05, 0)
            end
        end
    end
    layout()
    local stop, step = math.min(ctx.life, 0.6), 0
    rec.ticks[#rec.ticks + 1] = function(age)
        local frame = math.floor(age / 0.05)
        if frame ~= step then
            step = frame
            layout()
        end
        local k = math.clamp((age - stop * 0.5) / (stop * 0.5), 0, 1)
        local value = NumberSequence.new(a + (1 - a) * k)
        for _, beam in ipairs(bolts) do beam.Transparency = value end
        return age >= stop
    end
    Impacts.emit(rec, ctx, 4, { Texture = Impacts.bolt, Lifetime = NumberRange.new(0.1, 0.25), Speed = NumberRange.new(0, 0), Size = Tracers.curve(0, 1.2 * s, 1, 0.4 * s), Color = ColorSequence.new(ctx.color) })
    Impacts.emit(rec, ctx, 14, Impacts.spray(80, {
        Orientation = Enum.ParticleOrientation.VelocityParallel, Lifetime = NumberRange.new(0.1, 0.3), Speed = NumberRange.new(8 * s, 18 * s),
        Size = Tracers.curve(0, 0.12 * s, 1, 0), Color = ColorSequence.new(WHITE, ctx.color),
    }))
    return stop + 0.3
end

Impacts.build["Ember splash"] = function(rec, ctx)
    local s = ctx.size
    local hot = Color3.fromRGB(255, 140, 40)
    local tint = Util.lerpColor(hot, ctx.color, 0.4)
    Impacts.emit(rec, ctx, 5, Impacts.spray(40, { Texture = Tracers.fire, Lifetime = NumberRange.new(0.2, 0.4), Speed = NumberRange.new(1, 3), Size = Tracers.curve(0, 1.1 * s, 1, 0), Color = ColorSequence.new(hot, ctx.color) }))
    Impacts.emit(rec, ctx, 18, Impacts.spray(55, {
        Lifetime = NumberRange.new(0.8, 1.8), Speed = NumberRange.new(6 * s, 14 * s), Drag = 1.5, Acceleration = Vector3.new(0, -24, 0),
        Size = Tracers.curve(0, 0.16 * s, 0.7, 0.1 * s, 1, 0),
        Color = ColorSequence.new({ ColorSequenceKeypoint.new(0, WHITE), ColorSequenceKeypoint.new(0.3, tint), ColorSequenceKeypoint.new(1, Color3.fromRGB(90, 20, 10)) }),
    }))
    local light = Tracers.make(rec, "PointLight", { Color = tint, Brightness = 3, Range = 6 * s })
    rec.ticks[#rec.ticks + 1] = function(age)
        local k = math.clamp(age / 0.5, 0, 1)
        light.Brightness = 3 * (1 - k) * (0.7 + 0.3 * math.random())
        return k >= 1
    end
    return 1.8
end

Impacts.build["Ice shatter"] = function(rec, ctx)
    local s, a = ctx.size, ctx.alpha
    local tint = Util.lerpColor(ctx.color, Tracers.ice, 0.6)
    local frostAlpha = math.max(a, 0.35)
    local frost = Impacts.disc(rec, 0.75 * s, tint, frostAlpha, nil, 0.02)
    local list = { { frost, frostAlpha } }
    local crystals = {}
    for index = 1, 5 do
        local angle = index / 5 * math.pi * 2 + math.random() * 0.6
        local reach = (0.15 + math.random() * 0.4) * s
        local crystal = Impacts.adorn(rec, "BoxHandleAdornment", {
            Size = Vector3.new(0.12, 0.05, 0.12) * s, Color3 = Util.lerpColor(tint, WHITE, 0.3), Transparency = math.max(a, 0.15),
            CFrame = CFrame.new(math.cos(angle) * reach, 0.1 * s, math.sin(angle) * reach) * CFrame.Angles(math.random() - 0.5, angle, math.random() - 0.5),
        })
        crystals[index] = { crystal, (0.35 + math.random() * 0.35) * s }
        list[#list + 1] = { crystal, math.max(a, 0.15) }
    end
    rec.ticks[#rec.ticks + 1] = function(age)
        local k = math.clamp(age / 0.12, 0, 1)
        for _, item in ipairs(crystals) do item[1].Size = Vector3.new(0.12 * s, 0.05 * s + item[2] * k, 0.12 * s) end
        return k >= 1
    end
    Impacts.fade(rec, list, ctx.life * 0.5, ctx.life * 0.5)
    Impacts.emit(rec, ctx, 16, Impacts.spray(65, {
        Texture = Impacts.shard, Lifetime = NumberRange.new(0.5, 1), Speed = NumberRange.new(8 * s, 18 * s), Acceleration = Vector3.new(0, -60, 0),
        RotSpeed = NumberRange.new(-360, 360), Size = Tracers.curve(0, 0.25 * s, 1, 0.1 * s), Color = ColorSequence.new(tint, WHITE),
    }))
    Impacts.emit(rec, ctx, 4, Impacts.spray(70, {
        Texture = SMOKE, LightEmission = 0.3, Lifetime = NumberRange.new(0.8, 1.4), Speed = NumberRange.new(1, 3), Drag = 1,
        Size = Tracers.curve(0, 0.6 * s, 1, 2.4 * s), Transparency = Tracers.curve(0, 0.5, 1, 1), Color = ColorSequence.new(Tracers.ice, WHITE),
    }))
    return math.max(ctx.life, 1.4)
end

Impacts.build["Portal ripple"] = function(rec, ctx)
    local s, a = ctx.size, ctx.alpha
    local rings = {}
    for index = 1, 3 do
        rings[index] = Impacts.disc(rec, 0.1, index == 2 and Util.lerpColor(ctx.color, WHITE, 0.5) or ctx.color, 1, 0.08, 0.03 + index * 0.005)
    end
    local coreAlpha = math.max(a, 0.25)
    local core = Impacts.disc(rec, 0.9 * s, Util.lerpColor(ctx.color, BLACK, 0.6), coreAlpha, nil, 0.02)
    rec.ticks[#rec.ticks + 1] = function(age)
        for index, ring in ipairs(rings) do
            local k = math.clamp((age - (index - 1) * ctx.life * 0.18) / (ctx.life * 0.64), 0, 1)
            local radius = 0.1 + 2.2 * s * k
            ring.Radius = radius
            propSet(ring, "InnerRadius", radius * 0.88)
            ring.Transparency = (k <= 0 or k >= 1) and 1 or a + (1 - a) * k
        end
        local k = math.clamp(age / ctx.life, 0, 1)
        core.Radius = 0.9 * s * (1 - k * k)
        core.Transparency = coreAlpha + (1 - coreAlpha) * k
        return k >= 1
    end
    Impacts.emit(rec, ctx, 3, {
        Texture = Impacts.ring, Lifetime = NumberRange.new(0.4, 0.8), Speed = NumberRange.new(0, 0), RotSpeed = NumberRange.new(200, 400),
        Size = Tracers.curve(0, 0.2 * s, 1, 1.8 * s), Transparency = Tracers.curve(0, 0.2, 1, 1), Color = ColorSequence.new(ctx.color, WHITE),
    })
    return ctx.life
end

Impacts.build["Hologram marker"] = function(rec, ctx)
    local s, a = ctx.size, ctx.alpha
    local function at(age)
        local spin = age * 3
        return ctx.frame * CFrame.new(0, (0.9 + 0.08 * math.sin(age * 4)) * s, 0) * CFrame.Angles(spin * 0.7, spin, 0)
    end
    local cube = Tracers.make(rec, "Part", Tracers.solid(at(0), Vector3.new(0.6, 0.6, 0.6) * s))
    local box = Tracers.make(rec, "SelectionBox", { Adornee = cube, LineThickness = 0.025 * s, Color3 = ctx.color, Transparency = a, SurfaceColor3 = ctx.color, SurfaceTransparency = 0.85 }, cube)
    local inner = Impacts.adorn(rec, "BoxHandleAdornment", { Size = Vector3.new(0.25, 0.25, 0.25) * s, Color3 = WHITE, Transparency = math.max(a, 0.5) }, cube)
    local stem = Impacts.adorn(rec, "CylinderHandleAdornment", { Radius = 0.02 * s, Height = 0.9 * s, Color3 = ctx.color, Transparency = math.max(a, 0.4), CFrame = CFrame.new(0, 0.45 * s, 0) * CFrame.Angles(math.pi / 2, 0, 0) })
    local base = Impacts.disc(rec, 0.35 * s, ctx.color, math.max(a, 0.5), 0.3 * s, 0.03)
    local list = { { box, a }, { inner, math.max(a, 0.5) }, { stem, math.max(a, 0.4) }, { base, math.max(a, 0.5) } }
    rec.ticks[#rec.ticks + 1] = function(age)
        cube.CFrame = at(age)
        local k = math.clamp((age - ctx.life * 0.6) / (ctx.life * 0.4), 0, 1)
        box.SurfaceTransparency = 0.85 + 0.15 * k
        return age >= ctx.life
    end
    Impacts.fade(rec, list, ctx.life * 0.6, ctx.life * 0.4)
    return ctx.life
end

Impacts.build["Ink splat"] = function(rec, ctx)
    local s, a = ctx.size, ctx.alpha
    local ink = Util.lerpColor(ctx.color, BLACK, 0.25)
    local blots = {}
    for index = 1, 6 do
        local angle, reach = math.random() * math.pi * 2, index == 1 and 0 or (0.3 + math.random() * 0.7) * s
        local blot = Impacts.adorn(rec, "CylinderHandleAdornment", {
            Radius = 0.05, Height = 0.03, Color3 = ink, Transparency = a,
            CFrame = CFrame.new(math.cos(angle) * reach, 0.02 + index * 0.002, math.sin(angle) * reach) * CFrame.Angles(math.pi / 2, 0, 0),
        })
        blots[index] = { blot, index == 1 and 0.7 * s or (0.12 + math.random() * 0.25) * s }
    end
    rec.ticks[#rec.ticks + 1] = function(age)
        local grow = 1 - (1 - math.clamp(age / 0.12, 0, 1)) ^ 2
        local k = math.clamp((age - ctx.life * 0.7) / (ctx.life * 0.3), 0, 1)
        for _, item in ipairs(blots) do
            item[1].Radius = math.max(0.05, item[2] * grow)
            item[1].Transparency = a + (1 - a) * k
        end
        return age >= ctx.life
    end
    Impacts.emit(rec, ctx, 14, Impacts.spray(60, {
        LightEmission = 0, LightInfluence = 1, Lifetime = NumberRange.new(0.3, 0.6), Speed = NumberRange.new(6 * s, 12 * s), Acceleration = Vector3.new(0, -50, 0),
        Size = Tracers.curve(0, 0.15 * s, 1, 0.05 * s), Transparency = Tracers.curve(0, a, 1, 1), Color = ColorSequence.new(ink),
    }))
    return ctx.life
end

function Impacts.toss(rec, ctx, items, gravity)
    rec.ticks[#rec.ticks + 1] = function(age)
        local k = math.clamp((age - ctx.life * 0.7) / (ctx.life * 0.3), 0, 1)
        for _, item in ipairs(items) do
            local t = math.min(age, item.land)
            local y = math.max(item.v.Y * t - 0.5 * gravity * t * t, item.floor)
            item.object.CFrame = CFrame.new(item.v.X * t, y, item.v.Z * t) * CFrame.Angles(t * item.spin, t * item.spin * 0.6, 0)
            item.object.Transparency = item.alpha + (1 - item.alpha) * k
        end
        return age >= ctx.life
    end
end

function Impacts.flight(spread, rise, gravity, s)
    local angle, out = math.random() * math.pi * 2, (spread[1] + math.random() * (spread[2] - spread[1])) * s
    local up = (rise[1] + math.random() * (rise[2] - rise[1])) * s
    return Vector3.new(math.cos(angle) * out, up, math.sin(angle) * out), 2 * up / gravity
end

Impacts.build["Shock decal"] = function(rec, ctx)
    local s, a = ctx.size, ctx.alpha
    local darkAlpha = math.max(a, 0.2)
    local dark = Impacts.disc(rec, 0.35 * s, Util.lerpColor(ctx.color, BLACK, 0.8), darkAlpha, nil, 0.02)
    local ring = Impacts.disc(rec, 0.9 * s, ctx.color, a, 0.78 * s, 0.03)
    local list, cracks = { { dark, darkAlpha }, { ring, a } }, {}
    for index = 1, 7 do
        local crack = Impacts.adorn(rec, "BoxHandleAdornment", { Size = Vector3.new(0.04 * s, 0.02, 0.05), Color3 = Util.lerpColor(ctx.color, WHITE, 0.4), Transparency = a })
        cracks[index] = { crack, index / 7 * math.pi * 2 + (math.random() - 0.5) * 0.5, (0.7 + math.random() * 0.9) * s }
        list[#list + 1] = { crack, a }
    end
    rec.ticks[#rec.ticks + 1] = function(age)
        local grow = 1 - (1 - math.clamp(age / 0.1, 0, 1)) ^ 2
        for _, item in ipairs(cracks) do
            local length = math.max(item[3] * grow, 0.05)
            item[1].Size = Vector3.new(0.04 * s, 0.02, length)
            item[1].CFrame = CFrame.Angles(0, item[2], 0) * CFrame.new(0, 0.03, -length / 2)
        end
        return grow >= 1
    end
    Impacts.fade(rec, list, ctx.life * 0.6, ctx.life * 0.4)
    Impacts.emit(rec, ctx, 1, { Texture = Impacts.bolt, Lifetime = NumberRange.new(0.1, 0.2), Speed = NumberRange.new(0, 0), Size = Tracers.curve(0, 1.4 * s, 1, 0.4 * s), Color = ColorSequence.new(WHITE, ctx.color) })
    Impacts.emit(rec, ctx, 10, Impacts.spray(75, {
        Orientation = Enum.ParticleOrientation.VelocityParallel, Lifetime = NumberRange.new(0.15, 0.35), Speed = NumberRange.new(8 * s, 16 * s), Drag = 2,
        Size = Tracers.curve(0, 0.12 * s, 1, 0), Color = ColorSequence.new(WHITE, ctx.color),
    }))
    return ctx.life
end

Impacts.build["Plasma scorch"] = function(rec, ctx)
    local s, a = ctx.size, ctx.alpha
    local hot, ember = Util.lerpColor(ctx.color, WHITE, 0.4), Color3.fromRGB(120, 30, 10)
    local scorchAlpha = math.max(a, 0.25)
    local scorch = Impacts.disc(rec, 0.8 * s, Util.lerpColor(ctx.color, BLACK, 0.9), scorchAlpha, nil, 0.02)
    local rim = Impacts.disc(rec, 0.55 * s, hot, a, 0.4 * s, 0.03)
    local light = Tracers.make(rec, "PointLight", { Color = ctx.color, Brightness = 3, Range = 7 * s })
    rec.ticks[#rec.ticks + 1] = function(age)
        local k = math.clamp(age / ctx.life, 0, 1)
        rim.Color3 = Util.lerpColor(hot, ember, math.min(k * 1.5, 1))
        rim.Transparency = a + (1 - a) * k
        scorch.Transparency = scorchAlpha + (1 - scorchAlpha) * math.clamp((k - 0.6) / 0.4, 0, 1)
        light.Brightness = 3 * (1 - k)
        return k >= 1
    end
    Impacts.emit(rec, ctx, 6, Impacts.spray(25, {
        Texture = Tracers.fire, Lifetime = NumberRange.new(0.4, 0.8), Speed = NumberRange.new(1 * s, 3 * s), Acceleration = Vector3.new(0, 4, 0),
        Size = Tracers.curve(0, 0.8 * s, 1, 0), Transparency = Tracers.curve(0, 0.2, 1, 1), Color = ColorSequence.new(hot, ctx.color),
    }))
    Impacts.emit(rec, ctx, 10, Impacts.spray(60, {
        Lifetime = NumberRange.new(0.3, 0.7), Speed = NumberRange.new(5 * s, 11 * s), Drag = 2, Acceleration = Vector3.new(0, -20, 0),
        Size = Tracers.curve(0, 0.14 * s, 1, 0), Color = ColorSequence.new(WHITE, ctx.color),
    }))
    return ctx.life
end

Impacts.build["Gold coins"] = function(rec, ctx)
    local s, a = ctx.size, ctx.alpha
    local gold = Util.lerpColor(Color3.fromRGB(255, 200, 50), ctx.color, 0.15)
    local gravity, coins = 30 * s, {}
    for index = 1, 8 do
        local v, land = Impacts.flight({ 2, 5 }, { 7, 12 }, gravity, s)
        local coin = Impacts.adorn(rec, "CylinderHandleAdornment", { Radius = 0.16 * s, Height = 0.04 * s, Color3 = Util.lerpColor(gold, WHITE, math.random() * 0.3), Transparency = a })
        coins[index] = { object = coin, v = v, land = land, floor = 0.05, spin = 6 + math.random() * 10, alpha = a }
    end
    Impacts.toss(rec, ctx, coins, gravity)
    Impacts.emit(rec, ctx, 12, Impacts.spray(60, {
        Texture = SPARK, Lifetime = NumberRange.new(0.4, 0.9), Speed = NumberRange.new(3 * s, 8 * s), Drag = 2,
        Size = Tracers.curve(0, 0.3 * s, 1, 0), Color = ColorSequence.new(WHITE, gold),
    }))
    return ctx.life
end

Impacts.build["Pixel shatter"] = function(rec, ctx)
    local s, a = ctx.size, ctx.alpha
    local gravity, cubes = 40 * s, {}
    for index = 1, 12 do
        local v, land = Impacts.flight({ 3, 7 }, { 3, 8 }, gravity, s)
        local shade = index % 3 == 0 and Util.lerpColor(ctx.color, WHITE, 0.5) or (index % 3 == 1 and ctx.color or Util.lerpColor(ctx.color, BLACK, 0.35))
        local size = (0.12 + math.random() * 0.1) * s
        local cube = Impacts.adorn(rec, "BoxHandleAdornment", { Size = Vector3.new(size, size, size), Color3 = shade, Transparency = a })
        cubes[index] = { object = cube, v = v, land = land, floor = size / 2, spin = 4 + math.random() * 8, alpha = a }
    end
    Impacts.toss(rec, ctx, cubes, gravity)
    Impacts.emit(rec, ctx, 1, { Lifetime = NumberRange.new(0.08, 0.12), Speed = NumberRange.new(0, 0), Size = Tracers.curve(0, 1.2 * s, 1, 0), Color = ColorSequence.new(WHITE, ctx.color) })
    return ctx.life
end

Impacts.build["Lightning strike"] = function(rec, ctx)
    local s, a = ctx.size, ctx.alpha
    local top, glowAlpha = rec.pos + Vector3.new(0, 14 * s, 0), math.max(a, 0.6)
    local points, bolts, glows = {}, {}, {}
    for index = 1, 7 do points[index] = Tracers.make(rec, "Attachment", {}) end
    for index = 1, 6 do
        bolts[index] = Tracers.make(rec, "Beam", {
            Attachment0 = points[index], Attachment1 = points[index + 1], FaceCamera = true, LightEmission = 1, LightInfluence = 0, Segments = 1,
            Width0 = 0.18 * s, Width1 = 0.12 * s, Color = ColorSequence.new(WHITE, Util.lerpColor(ctx.color, WHITE, 0.4)), Transparency = NumberSequence.new(a),
        })
        glows[index] = Tracers.make(rec, "Beam", {
            Attachment0 = points[index], Attachment1 = points[index + 1], FaceCamera = true, LightEmission = 1, LightInfluence = 0, Segments = 1,
            Width0 = 0.8 * s, Width1 = 0.6 * s, Color = ColorSequence.new(ctx.color), Transparency = NumberSequence.new(glowAlpha),
        })
    end
    local function layout()
        for index, point in ipairs(points) do
            local jitter = (index == 1 or index == #points) and Vector3.zero or Vector3.new(math.random() - 0.5, 0, math.random() - 0.5) * (1.6 * s)
            point.WorldCFrame = CFrame.new(top + (rec.pos - top) * ((index - 1) / (#points - 1)) + jitter)
        end
    end
    layout()
    local light = Tracers.make(rec, "PointLight", { Color = Util.lerpColor(ctx.color, WHITE, 0.5), Brightness = 6, Range = 14 * s })
    local stop, step = math.min(ctx.life, 0.5), 0
    rec.ticks[#rec.ticks + 1] = function(age)
        local frame = math.floor(age / 0.05)
        if frame ~= step then
            step = frame
            layout()
        end
        local k = math.clamp(age / stop, 0, 1)
        local flicker = frame % 2 == 0 and 0 or 0.25
        local core, glow = NumberSequence.new(math.min(1, a + (1 - a) * k + flicker)), NumberSequence.new(glowAlpha + (1 - glowAlpha) * k)
        for index = 1, #bolts do bolts[index].Transparency, glows[index].Transparency = core, glow end
        light.Brightness = 6 * (1 - k)
        return k >= 1
    end
    Impacts.emit(rec, ctx, 2, { Texture = Impacts.bolt, Lifetime = NumberRange.new(0.1, 0.25), Speed = NumberRange.new(0, 0), Size = Tracers.curve(0, 2 * s, 1, 0.6 * s), Color = ColorSequence.new(WHITE, ctx.color) })
    Impacts.emit(rec, ctx, 18, Impacts.spray(70, {
        Orientation = Enum.ParticleOrientation.VelocityParallel, Lifetime = NumberRange.new(0.2, 0.5), Speed = NumberRange.new(10 * s, 22 * s), Acceleration = Vector3.new(0, -40, 0),
        Size = Tracers.curve(0, 0.14 * s, 1, 0), Color = ColorSequence.new(WHITE, ctx.color),
    }))
    Impacts.emit(rec, ctx, 4, Impacts.spray(80, {
        Texture = SMOKE, LightEmission = 0, LightInfluence = 1, Lifetime = NumberRange.new(0.6, 1.2), Speed = NumberRange.new(2 * s, 4 * s), Drag = 2,
        Size = Tracers.curve(0, 0.6 * s, 1, 2.4 * s), Transparency = Tracers.curve(0, 0.5, 1, 1), Color = ColorSequence.new(Color3.fromRGB(150, 150, 160)),
    }))
    return math.max(stop + 0.3, 0.8)
end

Impacts.build["Smoke column"] = function(rec, ctx)
    local s = ctx.size
    local tint = Util.lerpColor(ctx.color, Color3.fromRGB(120, 120, 125), 0.7)
    local plume = Tracers.emitter(rec, rec.holder, {
        Texture = SMOKE, LightEmission = 0, LightInfluence = 1, EmissionDirection = Enum.NormalId.Top, SpreadAngle = Vector2.new(12, 12),
        Lifetime = NumberRange.new(1.6, 2.4), Speed = NumberRange.new(3 * s, 5 * s), Acceleration = Vector3.new(0, 3 * s, 0), Drag = 0.6,
        RotSpeed = NumberRange.new(-25, 25), Size = Tracers.curve(0, 0.6 * s, 1, 3 * s), Transparency = Tracers.curve(0, math.max(0.4, ctx.alpha), 0.6, 0.7, 1, 1),
        Color = ColorSequence.new(tint),
    })
    local again, stop = 0, ctx.life * 0.6
    rec.ticks[#rec.ticks + 1] = function(age)
        if age >= again and age < stop then
            again = age + 0.12
            Tracers.burst(plume, 2 * ctx.density)
        end
        return age >= stop
    end
    Impacts.emit(rec, ctx, 6, Impacts.spray(85, {
        Texture = SMOKE, LightEmission = 0, LightInfluence = 1, Lifetime = NumberRange.new(0.6, 1.2), Speed = NumberRange.new(2 * s, 4 * s), Drag = 3,
        Size = Tracers.curve(0, 0.4 * s, 1, 1.8 * s), Transparency = Tracers.curve(0, 0.5, 1, 1), Color = ColorSequence.new(tint),
    }))
    return stop + 2.4
end

Impacts.build["Neon splash"] = function(rec, ctx)
    local s, a = ctx.size, ctx.alpha
    local glowAlpha = math.max(a, 0.35)
    local puddle = Impacts.disc(rec, 0.1, ctx.color, glowAlpha, nil, 0.02)
    local ring = Impacts.disc(rec, 0.1, Util.lerpColor(ctx.color, WHITE, 0.5), a, 0.08, 0.03)
    rec.ticks[#rec.ticks + 1] = function(age)
        local grow = 1 - (1 - math.clamp(age / 0.15, 0, 1)) ^ 2
        local wave = math.clamp(age / (ctx.life * 0.5), 0, 1)
        local k = math.clamp((age - ctx.life * 0.6) / (ctx.life * 0.4), 0, 1)
        puddle.Radius = math.max(0.1, 0.9 * s * grow)
        puddle.Transparency = glowAlpha + (1 - glowAlpha) * k
        local radius = 0.1 + 1.8 * s * (1 - (1 - wave) ^ 2)
        ring.Radius = radius
        propSet(ring, "InnerRadius", radius * 0.85)
        ring.Transparency = a + (1 - a) * wave
        return age >= ctx.life
    end
    Impacts.emit(rec, ctx, 1, { Texture = Impacts.flare, Lifetime = NumberRange.new(0.15, 0.25), Speed = NumberRange.new(0, 0), Size = Tracers.curve(0, 1.8 * s, 1, 0), Color = ColorSequence.new(WHITE, ctx.color) })
    Impacts.emit(rec, ctx, 20, Impacts.spray(35, {
        Orientation = Enum.ParticleOrientation.VelocityParallel, Lifetime = NumberRange.new(0.3, 0.7), Speed = NumberRange.new(8 * s, 14 * s), Acceleration = Vector3.new(0, -40, 0),
        Size = Tracers.curve(0, 0.16 * s, 1, 0.05 * s), Color = ColorSequence.new(Util.lerpColor(ctx.color, WHITE, 0.4), ctx.color),
    }))
    return ctx.life
end

-- Flat on the surface: VelocityPerpendicular particles with a tiny speed along the hit normal.
function Impacts.flat(props)
    props.EmissionDirection, props.SpreadAngle = Enum.NormalId.Top, Vector2.new(0, 0)
    props.Orientation, props.Speed, props.LockedToPart = Enum.ParticleOrientation.VelocityPerpendicular, NumberRange.new(0.01, 0.01), true
    return props
end

-- Short flash light, capped so a spray of shots never stacks dozens of PointLights.
Impacts.lights = {}

function Impacts.flash(rec, color, brightness, range, length)
    local now, live = os.clock(), 0
    for index = #Impacts.lights, 1, -1 do
        if Impacts.lights[index] > now then live = live + 1 else table.remove(Impacts.lights, index) end
    end
    if live >= 6 then return end
    Impacts.lights[#Impacts.lights + 1] = now + length
    local light = Tracers.make(rec, "PointLight", { Color = color, Brightness = brightness, Range = range, Shadows = false })
    rec.ticks[#rec.ticks + 1] = function(age)
        local k = math.clamp(age / length, 0, 1)
        light.Brightness = brightness * (1 - Util.ease.outCubic(k))
        return k >= 1
    end
end

Impacts.build["Spark burst"] = function(rec, ctx)
    local s = ctx.size
    local hot = Util.lerpColor(ctx.color, WHITE, 0.5)
    Impacts.emit(rec, ctx, 1, { Texture = Impacts.flare, Lifetime = NumberRange.new(0.08, 0.1), Speed = NumberRange.new(0, 0), Size = Tracers.curve(0, 0.8 * s, 0.2, 2 * s, 1, 0), Transparency = Tracers.curve(0, 0, 1, 1), Color = ColorSequence.new(WHITE, ctx.color) })
    Impacts.emit(rec, ctx, 1, Impacts.flat({
        Texture = Impacts.ring, Lifetime = NumberRange.new(0.22, 0.26), Size = Tracers.curve(0, 0.2 * s, 0.4, 1.3 * s, 1, 1.6 * s),
        Transparency = Tracers.curve(0, math.max(0.15, ctx.alpha), 1, 1), Color = ColorSequence.new(hot, ctx.color),
    }))
    Impacts.emit(rec, ctx, 22, Impacts.spray(65, {
        Orientation = Enum.ParticleOrientation.VelocityParallel, Lifetime = NumberRange.new(0.18, 0.5), Speed = NumberRange.new(12 * s, 30 * s), Drag = 4,
        Acceleration = Vector3.new(0, -45, 0), Size = Tracers.curve(0, 0.13 * s, 0.3, 0.1 * s, 1, 0), Transparency = Tracers.curve(0, 0, 0.7, 0.15, 1, 1),
        Color = ColorSequence.new({ ColorSequenceKeypoint.new(0, WHITE), ColorSequenceKeypoint.new(0.3, hot), ColorSequenceKeypoint.new(1, ctx.color) }),
    }))
    Impacts.emit(rec, ctx, 6, Impacts.spray(50, {
        Lifetime = NumberRange.new(0.5, 0.9), Speed = NumberRange.new(2 * s, 5 * s), Drag = 2, Acceleration = Vector3.new(0, -8, 0),
        Size = Tracers.curve(0, 0.07 * s, 1, 0), Transparency = Tracers.curve(0, 0.15, 1, 1), Color = ColorSequence.new(hot, ctx.color),
    }))
    Impacts.flash(rec, ctx.color, 2.5, 6 * s, 0.15)
    return 0.9
end

-- Soft textured rings lying on the surface, two staggered waves and a short glow,
-- replacing the hard-edged cylinder discs.
Impacts.build["Glow ring"] = function(rec, ctx)
    local s, a = ctx.size, math.max(ctx.alpha, 0.05)
    local span = math.clamp(ctx.life, 0.3, 2)
    local wave = Impacts.emit(rec, ctx, 1, Impacts.flat({
        Texture = Impacts.ring, Lifetime = NumberRange.new(span * 0.6, span * 0.6), Size = Tracers.curve(0, 0.3 * s, 0.35, 2 * s, 1, 2.6 * s),
        Transparency = Tracers.curve(0, a, 0.5, a + (1 - a) * 0.35, 1, 1), Color = ColorSequence.new(Util.lerpColor(ctx.color, WHITE, 0.35), ctx.color),
    }))
    local second = false
    rec.ticks[#rec.ticks + 1] = function(age)
        if not second and age >= span * 0.12 then
            second = true
            Tracers.burst(wave, 1)
        end
        return second
    end
    Impacts.emit(rec, ctx, 1, Impacts.flat({
        Texture = Impacts.flare, Lifetime = NumberRange.new(span * 0.5, span * 0.5), Size = Tracers.curve(0, 1.6 * s, 0.3, 1.2 * s, 1, 0.4 * s),
        Transparency = Tracers.curve(0, math.max(a, 0.35), 1, 1), Color = ColorSequence.new(ctx.color),
    }))
    Impacts.emit(rec, ctx, 1, { Texture = Impacts.flare, Lifetime = NumberRange.new(0.12, 0.15), Speed = NumberRange.new(0, 0), Size = Tracers.curve(0, 1.4 * s, 1, 0), Transparency = Tracers.curve(0, 0.2, 1, 1), Color = ColorSequence.new(WHITE, ctx.color) })
    Impacts.flash(rec, ctx.color, 1.5, 5 * s, 0.25)
    return span
end

Impacts.build["Dust puff"] = function(rec, ctx)
    local s = ctx.size
    local tint = Util.lerpColor(ctx.color, Color3.fromRGB(170, 160, 145), 0.65)
    local a = math.max(0.45, ctx.alpha)
    Impacts.emit(rec, ctx, 7, Impacts.spray(55, {
        Texture = SMOKE, LightEmission = 0, LightInfluence = 1, Lifetime = NumberRange.new(0.9, 1.7), Speed = NumberRange.new(2 * s, 5 * s), Drag = 4,
        RotSpeed = NumberRange.new(-30, 30), Acceleration = Vector3.new(0, 0.8, 0), Size = Tracers.curve(0, 0.4 * s, 0.25, 1.7 * s, 1, 2.8 * s),
        Transparency = Tracers.curve(0, 1, 0.08, a, 0.5, a + (1 - a) * 0.4, 1, 1), Color = ColorSequence.new(tint),
    }))
    Impacts.emit(rec, ctx, 12, Impacts.spray(80, {
        Texture = Impacts.dust, LightEmission = 0.3, LightInfluence = 0.7, Lifetime = NumberRange.new(0.6, 1.2), Speed = NumberRange.new(3 * s, 9 * s), Drag = 2,
        Acceleration = Vector3.new(0, -14, 0), Size = Tracers.curve(0, 0.12 * s, 1, 0.04 * s), Transparency = Tracers.curve(0, 0, 0.7, 0.2, 1, 1), Color = ColorSequence.new(tint, ctx.color),
    }))
    return 1.7
end

local Nades = { list = {}, known = {}, lines = {}, badges = {}, fade = setmetatable({}, { __mode = "k" }), hooked = false, scanAt = -math.huge, predAt = -math.huge }

local function hermite(t0, p0, v0, t1, p1, v1, t)
    if t0 == t1 then return p1 end
    local span = t1 - t0
    local a, b = (t - t0) / span, (t1 - t) / span
    return b * b * (b + 3 * a) * p0 + span * b * b * a * v0 - span * b * a * a * v1 + a * a * (a + 3 * b) * p1
end

local function graphDamage(graph, distance)
    for index = 1, #graph do
        local node = graph[index]
        if distance < node.distance then
            local previous = graph[index - 1]
            if not previous then return node.damage end
            local fraction = (distance - previous.distance) / (node.distance - previous.distance)
            return (1 - fraction) * previous.damage + fraction * node.damage
        end
    end
    return graph[#graph].damage
end

function Nades.data(name)
    local cached = Nades.known[name]
    if cached ~= nil then return cached or nil end
    local content = Game.mods.ContentInterface
    local data
    if content and type(content.getWeaponData) == "function" then
        local ok, value = pcall(content.getWeaponData, name)
        if ok and type(value) == "table" then data = value end
    end
    Nades.known[name] = data or false
    return data
end

function Nades.sample(nodes, t)
    local count = #nodes
    if t <= nodes[1].t then return nodes[1].p end
    for index = 1, count - 1 do
        local a, b = nodes[index], nodes[index + 1]
        if t < b.t then return hermite(a.t, a.p, a.v, b.t, b.p, b.v, t) end
    end
    return nodes[count].p
end

function Nades.onThrow(player, name, nodes, fuse)
    if type(nodes) ~= "table" or #nodes == 0 or type(fuse) ~= "number" or typeof(nodes[1].p) ~= "Vector3" then return end
    local own = player == LocalPlayer
    if not own and player.TeamColor == LocalPlayer.TeamColor then return end
    local ping = 0
    pcall(function() ping = Game.mods.NetworkClient.getPing() end)
    local boom = fuse - ping / 2
    local first, limit = nodes[1].t, math.min(boom, nodes[#nodes].t)
    local points = {}
    local t = first
    while t < limit and #points < 90 do
        points[#points + 1] = Nades.sample(nodes, t)
        t = t + 0.1
    end
    points[#points + 1] = Nades.sample(nodes, math.max(limit, first))
    if #Nades.list >= 24 then table.remove(Nades.list, 1) end
    Nades.list[#Nades.list + 1] = {
        player = player, name = name, nodes = nodes, own = own, data = Nades.data(name),
        recv = Game.time(), boom = boom, first = first, points = points, land = points[#points],
    }
end

function Nades.scanHandlers(fn)
    if type(fn) ~= "function" then return nil end
    local values = {}
    local getter = Compat.getupvalues
    if type(getter) == "function" then
        local ok, list = pcall(getter, fn)
        if ok and type(list) == "table" then
            for _, value in pairs(list) do values[#values + 1] = value end
        end
    end
    if Compat.getupvalue then
        for index = 1, 40 do
            local ok, a, b = pcall(Compat.getupvalue, fn, index)
            if not ok or (a == nil and b == nil) then break end
            values[#values + 1] = type(b) == "table" and b or a
        end
    end
    for _, value in ipairs(values) do
        if type(value) == "table" and type(rawget(value, "newgrenade")) == "function" then return value end
    end
    return nil
end

function Nades.findHandlers()
    local network = Game.mods.NetworkClient
    if type(network) ~= "table" then return nil end
    local found = Nades.scanHandlers(network.receive) or Nades.scanHandlers(network.fireReady)
    if found then return found end
    local now = os.clock()
    if Compat.getgc and now - Nades.scanAt >= 30 then
        Nades.scanAt = now
        pcall(function()
            for _, value in ipairs(Compat.getgc(true)) do
                if type(value) == "table" and type(rawget(value, "newgrenade")) == "function" and type(rawget(value, "ping")) == "function" then
                    found = value
                    return
                end
            end
        end)
    end
    return found
end

function Nades.hook()
    if Nades.hooked then return end
    local handlers = Nades.findHandlers()
    if not handlers then return end
    local original = rawget(handlers, "newgrenade")
    handlers.newgrenade = function(player, name, nodes, windows, fuse, ...)
        pcall(Nades.onThrow, player, name, nodes, fuse)
        return original(player, name, nodes, windows, fuse, ...)
    end
    Nades.hooked = true
    Util.onUnload(function()
        pcall(function() handlers.newgrenade = original end)
        Nades.hooked = false
    end)
end

function Nades.mapParams()
    local map = Workspace:FindFirstChild("Map")
    if not map then Nades.params = nil return nil end
    local cached = Nades.params
    if cached and cached.FilterDescendantsInstances[1] == map then return cached end
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Include
    pcall(function() params.RespectCanCollide = true end)
    pcall(function() params.IgnoreWater = true end)
    params.FilterDescendantsInstances = { map }
    Nades.params = params
    return params
end

function Nades.damage(data, land, origin, cache, now)
    local graph = data and data.damageGraph
    if type(graph) ~= "table" or #graph == 0 then return nil end
    local radius = graph[#graph].distance
    local distance = (origin - land).Magnitude
    if distance >= radius then return 0, radius end
    if now - (cache.losAt or -1) > 0.15 then
        cache.losAt = now
        local params = Nades.mapParams()
        cache.blocked = params ~= nil and Workspace:Raycast(land, origin - land, params) ~= nil
    end
    if cache.blocked then return 0, radius end
    return graphDamage(graph, distance), radius
end

function Nades.line(cam, a, b, color, alpha, thick)
    local from, fromFront = Draw.project(cam, a)
    local to, toFront = Draw.project(cam, b)
    if not (fromFront and toFront) then return end
    Nades.lineUsed = Nades.lineUsed + 1
    local line = Nades.lines[Nades.lineUsed]
    if not line then
        line = Draw.new("Line", { ZIndex = 5, Visible = false })
        Nades.lines[Nades.lineUsed] = line
    end
    line.From, line.To, line.Color, line.Thickness, line.Transparency, line.Visible = from, to, color, thick, alpha, true
end

function Nades.ring(cam, center, radius, color, alpha)
    local segments = 28
    local previous
    for index = 0, segments do
        local angle = index / segments * math.pi * 2
        local point = center + Vector3.new(math.cos(angle) * radius, 0.15, math.sin(angle) * radius)
        if previous then Nades.line(cam, previous, point, color, alpha, 1) end
        previous = point
    end
end

Nades.predKey = {}

function Nades.badge()
    local grey = Color3.fromRGB(170, 172, 178)
    return {
        disc = Draw.new("Circle", { Filled = true, Radius = 20, NumSides = 32, Color = Color3.fromRGB(12, 12, 14), Transparency = 0.85, ZIndex = 6, Visible = false }),
        rim = Draw.new("Circle", { Filled = false, Radius = 20, NumSides = 32, Thickness = 1, Color = Color3.fromRGB(60, 60, 66), Transparency = 1, ZIndex = 7, Visible = false }),
        body = Draw.new("Circle", { Filled = true, Radius = 5, NumSides = 20, Color = grey, Transparency = 1, ZIndex = 8, Visible = false }),
        top = Draw.new("Square", { Filled = true, Size = Vector2.new(4, 3), Color = grey, Transparency = 1, ZIndex = 8, Visible = false }),
        lever = Draw.new("Square", { Filled = true, Size = Vector2.new(6, 2), Color = grey, Transparency = 1, ZIndex = 8, Visible = false }),
        icon = Draw.image(8),
        text = Draw.text(11, 9),
        back = Draw.new("Square", { Filled = true, Size = Vector2.new(24, 3), Color = Color3.fromRGB(40, 40, 44), Transparency = 1, ZIndex = 8, Visible = false }),
        bar = Draw.new("Square", { Filled = true, Size = Vector2.new(24, 3), Transparency = 1, ZIndex = 9, Visible = false }),
    }
end

local BADGE_R = 19

function Nades.fit(badge, text, top, bottom)
    local key = text .. "|" .. top .. "|" .. bottom
    if badge.fitKey == key then return badge.fitSize end
    local reach = math.max(math.abs(top), math.abs(bottom))
    local allowed = 2 * math.sqrt(math.max(BADGE_R * BADGE_R - reach * reach, 0)) - 2
    local size = 11
    while size > 7 do
        badge.text.Size = size
        local ok, bounds = pcall(function() return badge.text.TextBounds end)
        local width = ok and typeof(bounds) == "Vector2" and bounds.X > 0 and bounds.X or #text * size * 0.56
        if width <= allowed then break end
        size = size - 1
    end
    badge.text.Size = size
    badge.fitKey, badge.fitSize = key, size
    return size
end

function Nades.ease(key, target)
    local now = os.clock()
    local state = Nades.fade[key]
    if not state then
        state = { t = target, at = now }
        Nades.fade[key] = state
    end
    local dt = math.clamp(now - state.at, 0, 0.1)
    state.at = now
    state.t = state.t + (target - state.t) * math.min(1, dt * 8)
    return state.t
end

function Nades.label(cam, position, info)
    local point, front = Draw.project(cam, position)
    if not front then return end
    Nades.badgeUsed = Nades.badgeUsed + 1
    local badge = Nades.badges[Nades.badgeUsed]
    if not badge then
        badge = Nades.badge()
        Nades.badges[Nades.badgeUsed] = badge
    end
    local x, y = point.X, point.Y
    local t = Nades.ease(info.key or badge, info.threat or 0)
    local style = Nades.style(info.verdict, info.fallback, t)
    badge.disc.Position, badge.disc.Color, badge.disc.Transparency, badge.disc.Visible = point, style.disc, style.opacity, true
    badge.rim.Color = style.rim
    badge.rim.Position, badge.rim.Visible = point, true
    if Icons.place(badge.icon, info.icon or "hegrenade", x, y - 9, 16, 14, style.icon, 1) then
        badge.body.Visible, badge.top.Visible, badge.lever.Visible = false, false, false
    else
        badge.icon.Visible = false
        badge.body.Color, badge.top.Color, badge.lever.Color = style.icon, style.icon, style.icon
        badge.body.Position, badge.body.Visible = Vector2.new(x, y - 8), true
        badge.top.Position, badge.top.Visible = Vector2.new(x - 2, y - 15), true
        badge.lever.Position, badge.lever.Visible = Vector2.new(x - 1, y - 17), true
    end
    local hasBar = info.frac ~= nil
    if info.text then
        local top = hasBar and -1 or 1
        local size = Nades.fit(badge, info.text, top, top + 11)
        badge.text.Text, badge.text.Position, badge.text.Color, badge.text.Visible = info.text, Vector2.new(x, y + top + (11 - size) / 2), style.text, true
    else
        badge.text.Visible = false
    end
    if hasBar then
        local width = math.max(math.floor(24 * math.clamp(info.frac, 0, 1) + 0.5), 1)
        badge.back.Position, badge.back.Color, badge.back.Visible = Vector2.new(x - 12, y + 12), style.back, true
        badge.bar.Position, badge.bar.Size, badge.bar.Color, badge.bar.Visible = Vector2.new(x - 12, y + 12), Vector2.new(width, 3), style.bar, true
    else
        badge.back.Visible, badge.bar.Visible = false, false
    end
end

function Nades.hideBadge(badge)
    for _, object in pairs(badge) do
        if typeof(object) ~= "string" and typeof(object) ~= "number" then object.Visible = false end
    end
end

function Nades.style(verdict, fallback, t)
    local danger = flag("nade_danger_color", Color3.fromRGB(255, 60, 60))
    local mix = Util.lerpColor
    return {
        icon = mix(Color3.fromRGB(170, 172, 178), Color3.fromRGB(235, 235, 235), t),
        disc = mix(Color3.fromRGB(12, 12, 14), danger, t),
        opacity = 0.85 + 0.1 * t,
        rim = mix(Color3.fromRGB(60, 60, 66), Color3.fromRGB(255, 140, 140), t),
        text = WHITE,
        bar = mix(verdict and Color3.fromRGB(255, 60, 60) or fallback, Color3.fromRGB(120, 10, 10), t),
        back = mix(Color3.fromRGB(40, 40, 44), Color3.fromRGB(200, 70, 70), t),
    }
end

function Nades.verdict(damage)
    if damage == nil then return nil end
    if damage <= 0 then return "Safe", flag("nade_safe_color", Color3.fromRGB(90, 255, 130)) end
    local shown = math.floor(damage + 0.5)
    local label = shown >= 100 and "LETHAL" or "-" .. shown .. " hp"
    return label, Util.lerpColor(flag("nade_ring_color", Color3.fromRGB(255, 220, 60)), flag("nade_ring_lethal_color", Color3.fromRGB(255, 60, 60)), math.clamp(damage / 100, 0, 1))
end

function Nades.simulate(origin, velocity, gravity, elasticity, friction, duration)
    local params = Nades.mapParams()
    local step = 0.05
    local points, bounces = { origin }, {}
    local position, speed = origin, velocity
    local elapsed = 0
    while elapsed < duration and #points < 130 do
        local move = speed * step + gravity * (0.5 * step * step)
        local hit = params and Game.cast(position, move, params)
        if hit then
            local used = step * math.clamp((hit.Position - position).Magnitude / math.max(move.Magnitude, 1e-6), 0, 1)
            speed = speed + gravity * used
            position = hit.Position + hit.Normal * 0.05
            local along = hit.Normal * speed:Dot(hit.Normal)
            speed = (speed - along) * (1 - friction) - along * elasticity + gravity * (step - used)
            points[#points + 1] = position
            bounces[#bounces + 1] = position
            if #bounces > 5 or speed.Magnitude < 2 then break end
        else
            position = position + move
            speed = speed + gravity * step
            points[#points + 1] = position
        end
        elapsed = elapsed + step
    end
    return points, bounces
end

function Nades.throwState(weapon)
    local gameCam = Game.gameCamera()
    local root = Game.rootPart()
    if not (gameCam and root and weapon._mainPart) then return nil end
    local speed = Game.stat(weapon, "throwspeed")
    if type(speed) ~= "number" then return nil end
    local ok, frame, base, mainPosition = pcall(function()
        return gameCam:getCFrame(), gameCam:getBaseCFrame().Position, weapon._mainPart.CFrame.Position
    end)
    if not (ok and typeof(frame) == "CFrame") then return nil end
    local aim = (frame * CFrame.Angles(math.rad(Game.stat(weapon, "throwangle") or 0), 0, 0)).LookVector
    local okVelocity, rootVelocity = pcall(function() return root.AssemblyLinearVelocity end)
    if not (okVelocity and typeof(rootVelocity) == "Vector3") then
        okVelocity, rootVelocity = pcall(function() return root.Velocity end)
    end
    if not (okVelocity and typeof(rootVelocity) == "Vector3") then rootVelocity = Vector3.zero end
    local start = mainPosition
    local params = Nades.mapParams()
    local hit = params and Workspace:Raycast(base, mainPosition - base, params)
    if hit then start = hit.Position + hit.Normal * 0.01 end
    return start, aim * speed + rootVelocity
end

function Nades.predict(cam, now, origin)
    local weapon = Game.weapon()
    local held, armed = false, false
    if flag("nade_predict", false) and weapon and type(weapon.getWeaponType) == "function" then
        local ok, kind = pcall(weapon.getWeaponType, weapon)
        held = ok and kind == "Grenade" and type(weapon.isEquipped) == "function" and weapon:isEquipped() == true
        if held then
            local okArmed, state = pcall(weapon.isState, weapon, "armed")
            armed = okArmed and state == true
            if not armed and not flag("nade_predict_pre", false) then held = false end
        end
    end
    if not held then
        Nades.pred = nil
        return
    end
    local pred = Nades.pred
    if not pred or pred.weapon ~= weapon or pred.armed ~= armed or now - Nades.predAt > 0.05 then
        Nades.predAt = now
        local start, velocity = Nades.throwState(weapon)
        if not start then
            Nades.pred = nil
            return
        end
        local duration = Game.stat(weapon, "fusetime") or 5
        if armed and type(weapon._fuseTime) == "number" then duration = math.max(weapon._fuseTime - Game.time(), 0.1) end
        local gravity = typeof(weapon._acceleration) == "Vector3" and weapon._acceleration or Vector3.new(0, -80, 0)
        local points, bounces = Nades.simulate(start, velocity, gravity, weapon._bounceElasticity or 0.2, weapon._frictionConstant or 0.08, duration)
        pred = { weapon = weapon, points = points, bounces = bounces, land = points[#points], duration = duration, armed = armed, cache = pred and pred.cache or {} }
        Nades.pred = pred
    end
    local color = flag("nade_predict_color", Color3.fromRGB(120, 200, 255))
    local alpha = armed and 1 or 0.45
    for index = 1, #pred.points - 1 do Nades.line(cam, pred.points[index], pred.points[index + 1], color, alpha, 1.5) end
    if flag("nade_predict_bounce", true) then
        for _, point in ipairs(pred.bounces) do Nades.ring(cam, point, 0.8, color, alpha) end
    end
    local data = weapon._weaponData or weapon.weaponData
    local damage = Nades.damage(data, pred.land, origin, pred.cache, now)
    local verdict, verdictColor = Nades.verdict(damage)
    local radius = data and type(data.damageGraph) == "table" and #data.damageGraph > 0 and data.damageGraph[#data.damageGraph].distance
    Nades.ring(cam, pred.land, 1.5, color, alpha)
    if radius and flag("nade_ring", true) then Nades.ring(cam, pred.land, radius, verdictColor or color, 0.6 * alpha) end
    local left = armed and type(weapon._fuseTime) == "number" and math.max(weapon._fuseTime - Game.time(), 0) or pred.duration
    local total = math.max(Game.stat(weapon, "fusetime") or pred.duration, 0.1)
    local show = verdict and flag("nade_dmg", true)
    Nades.label(cam, pred.land, {
        text = show and verdict or nil, verdict = show and verdict or nil, fallback = color, key = Nades.predKey, icon = Icons.grenadeKey(weapon.weaponName),
        threat = show and damage and math.clamp(damage / 100, 0, 1) or 0, frac = left / total,
    })
end

function Nades.step(cam, now)
    Nades.lineUsed, Nades.badgeUsed = 0, 0
    if flag("nade_on", false) then
        local ownOn, enemyOn = flag("nade_own", true), flag("nade_enemy", true)
        local maxDistance = flag("nade_dist", 400)
        local ownColor, enemyColor = flag("nade_own_color", Color3.fromRGB(120, 255, 170)), flag("nade_enemy_color", Color3.fromRGB(255, 90, 60))
        local root = Game.rootPart()
        local camPosition = Game.eye(cam).Position
        local origin = root and root.Position or camPosition
        local time = Game.time()
        for index = #Nades.list, 1, -1 do
            local record = Nades.list[index]
            local elapsed = time - record.recv
            local remaining = record.boom - elapsed
            if remaining < -0.3 then
                table.remove(Nades.list, index)
            elseif (record.own and ownOn) or (not record.own and enemyOn) then
                local position = Nades.sample(record.nodes, math.max(elapsed, record.first))
                if (position - camPosition).Magnitude <= maxDistance then
                    local color = record.own and ownColor or enemyColor
                    if flag("nade_path", true) then
                        local from = math.max(1, math.floor((elapsed - record.first) / 0.1) + 1)
                        local last = position
                        for pointIndex = from, #record.points do
                            Nades.line(cam, last, record.points[pointIndex], color, 0.9, 1.5)
                            last = record.points[pointIndex]
                        end
                    end
                    record.cache = record.cache or {}
                    local damage, radius = Nades.damage(record.data, record.land, origin, record.cache, now)
                    local verdict, verdictColor = Nades.verdict(damage)
                    if radius and flag("nade_ring", true) then Nades.ring(cam, record.land, radius, verdictColor or color, 0.7) end
                    local show = verdict and flag("nade_dmg", true)
                    Nades.label(cam, position, {
                        text = show and verdict or nil, verdict = show and verdict or nil, fallback = color, key = record, icon = Icons.grenadeKey(record.name),
                        threat = show and damage and math.clamp(damage / 100, 0, 1) or 0,
                        frac = flag("nade_timer", true) and math.max(remaining, 0) / math.max(record.boom, 0.1) or nil,
                    })
                end
            end
        end
        if not Nades.hooked then
            Items.scan(now)
            for _, instance in ipairs(Items.grenades) do
                local position = instance.Parent and Items.position(instance)
                if position and (position - camPosition).Magnitude <= maxDistance then
                    Nades.label(cam, position, { text = math.floor((position - camPosition).Magnitude * STUDS_TO_M) .. "m", fallback = enemyColor, key = instance })
                end
            end
        end
    end
    local root = Game.rootPart()
    Nades.predict(cam, now, root and root.Position or Game.eye(cam).Position)
    for index = Nades.lineUsed + 1, #Nades.lines do Nades.lines[index].Visible = false end
    for index = Nades.badgeUsed + 1, #Nades.badges do Nades.hideBadge(Nades.badges[index]) end
end

local Feedback = { at = -10, head = false, numbers = {}, texts = {}, spiral = 0, hooked = {} }

local HIT_SOUNDS = {
    ["Gamesense"] = "rbxassetid://4817809188",
    ["CSGO"] = "rbxassetid://5764885315",
    ["Click"] = "rbxassetid://1347140027",
    ["Hitmarker"] = "rbxassetid://1129547534",
    ["Minecraft"] = "rbxassetid://4018616850",
    ["Neverlose"] = "rbxassetid://6607204501",
    ["Rust"] = "rbxassetid://5043539486",
    ["TF2"] = "rbxassetid://8255306220",
    ["Windows"] = "rbxassetid://9066167010",
    ["Alt Hitmarker"] = "rbxassetid://287062939",
    ["Alt Killshot"] = { "rbxassetid://898398768", "rbxassetid://898398730", "rbxassetid://898398743" },
    ["Alt Headshot kill"] = { "rbxassetid://898398768", "rbxassetid://898398785", "rbxassetid://898398795", "rbxassetid://898398809", "rbxassetid://898398817", "rbxassetid://898398837" },
    ["Skeet (alt, clean)"] = "rbxassetid://83717596220569",
    ["Fatality"] = "rbxassetid://6607142036",
    ["Bameware"] = "rbxassetid://92614567965693",
    ["Bubble Pop"] = "rbxassetid://119697580657161",
    ["Metal Tick"] = "rbxassetid://16480551554",
    ["Bell"] = "rbxassetid://9126073001",
    ["CoD Hitmarker"] = "rbxassetid://160432334",
    ["Minecraft XP"] = "rbxassetid://101023147710668",
    ["Laser Zap"] = "rbxassetid://8952019380",
    ["Glass"] = "rbxassetid://113127656562744",
    ["Bass Hit"] = "rbxassetid://6374192318",
    ["osu!"] = "rbxassetid://7149255551",
    ["Electronic Ping"] = "rbxassetid://12221990",
    ["Crowbar"] = "rbxassetid://546410481",
    ["Kill Confirm (Warzone)"] = "rbxassetid://129006786473373",
    ["Overwatch Elimination"] = "rbxassetid://18410060814",
    ["Level Up"] = "rbxassetid://860861713",
    ["Celeste Level Up"] = "rbxassetid://127199850989931",
    ["Orchestral Hit"] = "rbxassetid://1844567848",
    ["Vine Boom"] = "rbxassetid://140367458608473",
    ["Mario Coin"] = "rbxassetid://203620899",
    ["Roblox Coin"] = "rbxassetid://127645268874265",
    ["Roblox UI Stinger"] = "rbxassetid://15675043410",
    ["Classic Victory"] = "rbxassetid://12222253",
    ["Steam Achievement"] = "rbxassetid://78959439349986",
    ["Xbox Achievement"] = "rbxassetid://114852766717197",
    ["Among Us Kill"] = "rbxassetid://5700183626",
    ["ULTRAKILL Coin"] = "rbxassetid://136124980150792",
    ["Headshot Ding"] = "rbxassetid://118799613600209",
    ["Headshot Ding (short)"] = "rbxassetid://137096881472307",
    ["Apex Shield Break"] = "rbxassetid://110698656704091",
    ["Fortnite Shield Crack"] = "rbxassetid://140073271098075",
    ["Fortnite Headshot"] = "rbxassetid://2513174484",
    ["Rust Headshot"] = "rbxassetid://4764109000",
    ["TF2 Default"] = "rbxassetid://3455144981",
    ["TF2 Note"] = "rbxassetid://3466988045",
    ["TF2 Beepo"] = "rbxassetid://3466987025",
    ["TF2 Retro"] = "rbxassetid://3466984142",
    ["Quake 3"] = "rbxassetid://18518730335",
    ["Quake (alt)"] = "rbxassetid://4868633804",
    ["Halo Plasma Hit"] = "rbxassetid://128012593895616",
    ["Halo Shield Pop"] = "rbxassetid://86717349989793",
    ["Bubble Pop (soft)"] = "rbxassetid://132948338000932",
    ["Roblox Bubble"] = "rbxassetid://17208204604",
    ["Soft Click"] = "rbxassetid://16480568821",
    ["8-Bit Blip"] = "rbxassetid://16480580213",
    ["Synth Blip"] = "rbxassetid://9125397583",
    ["8-Bit Hit"] = "rbxassetid://109598434966968",
    ["Katana Slash"] = "rbxassetid://140180249061198",
    ["Anime Slice"] = "rbxassetid://81776525964742",
    ["Punch"] = "rbxassetid://109316755832781",
    ["Glass Tink"] = "rbxassetid://9114618736",
    ["Water Drop"] = "rbxassetid://403292408",
    ["Minecraft Bow Ding"] = "rbxassetid://135478009117226",
    ["XP Orb Hit"] = "rbxassetid://15181891182",
    ["MW Hitmarker"] = "rbxassetid://138832207290954",
    ["Quake Hitmarker"] = "rbxassetid://1455817260",
    ["L4D2 Ding"] = "rbxassetid://97641752127312",
    ["Case Tick"] = "rbxassetid://134329097481839",
    ["Valorant Prime"] = "rbxassetid://18329331565",
    ["Valorant Reaver"] = "rbxassetid://18339080128",
    ["Apex Knock"] = "rbxassetid://93205253060872",
    ["Apex Kill"] = "rbxassetid://121098554975978",
    ["Fortnite Elim"] = "rbxassetid://4578268588",
    ["Quake Impressive"] = "rbxassetid://119653725017052",
    ["UT Excellent"] = "rbxassetid://109636227907658",
    ["UT Headshot"] = "rbxassetid://117061855740552",
    ["Halo Infinite Kill"] = "rbxassetid://18921249379",
    ["TF2 Domination"] = "rbxassetid://3759232123",
    ["TF2 Kill"] = "rbxassetid://124543461907751",
    ["Minecraft Orb"] = "rbxassetid://118671160608385",
    ["Minecraft Level Up"] = "rbxassetid://6647877129",
    ["Minecraft Hurt"] = "rbxassetid://535690488",
    ["8-Bit Explosion"] = "rbxassetid://298553078",
    ["Retro Pop Explosion"] = "rbxassetid://89770340622391",
    ["8-Bit Death"] = "rbxassetid://120320778004569",
    ["Sword Slash"] = "rbxassetid://140277245983305",
    ["MLG Airhorn"] = "rbxassetid://678089961",
    ["Record Scratch"] = "rbxassetid://9118086936",
    ["Bruh"] = "rbxassetid://140007222940724",
    ["Oof (Official)"] = "rbxassetid://79348298352567",
    ["Ka-ching"] = "rbxassetid://7112275565",
    ["Coins Ka-ching"] = "rbxassetid://1210852193",
    ["Gong"] = "rbxassetid://17798541626",
    ["Cute Gong"] = "rbxassetid://124380386119700",
    ["Warzone Elim"] = "rbxassetid://76988259513359",
    ["Overwatch 2 Kill"] = "rbxassetid://79327164938465",
    ["Killer7 Crit"] = "rbxassetid://72735383475864",
}
local HIT_SOUND_ORDER = { "Gamesense", "CSGO", "Click", "Hitmarker", "Minecraft", "Neverlose", "Rust", "TF2", "Windows", "Alt Hitmarker", "Alt Killshot", "Alt Headshot kill", "Skeet (alt, clean)", "Fatality", "Bameware", "Bubble Pop", "Metal Tick", "Bell", "CoD Hitmarker", "Minecraft XP", "Laser Zap", "Glass", "Bass Hit", "osu!", "Electronic Ping", "Crowbar",
    "Headshot Ding", "Headshot Ding (short)", "Apex Shield Break", "Fortnite Shield Crack", "Fortnite Headshot", "Rust Headshot", "TF2 Default", "TF2 Note", "TF2 Beepo", "TF2 Retro", "Quake 3", "Quake (alt)", "Halo Plasma Hit", "Halo Shield Pop", "Bubble Pop (soft)", "Roblox Bubble",
    "Soft Click", "8-Bit Blip", "Synth Blip", "8-Bit Hit", "Katana Slash", "Anime Slice", "Punch", "Glass Tink", "Water Drop", "Minecraft Bow Ding", "XP Orb Hit", "MW Hitmarker", "Quake Hitmarker", "L4D2 Ding", "Case Tick", "Custom" }
local KILL_SOUND_ORDER = { "Gamesense", "CSGO", "Click", "Hitmarker", "Minecraft", "Neverlose", "Rust", "TF2", "Windows", "Alt Hitmarker", "Alt Killshot", "Alt Headshot kill", "Kill Confirm (Warzone)", "Overwatch Elimination", "Level Up", "Celeste Level Up", "Orchestral Hit", "Vine Boom", "Mario Coin", "Roblox Coin", "Roblox UI Stinger", "Classic Victory", "Steam Achievement", "Xbox Achievement", "Among Us Kill", "ULTRAKILL Coin",
    "Valorant Prime", "Valorant Reaver", "Apex Knock", "Apex Kill", "Fortnite Elim", "Quake Impressive", "UT Excellent", "UT Headshot", "Halo Infinite Kill", "TF2 Domination", "TF2 Kill", "Minecraft Orb", "Minecraft Level Up", "Minecraft Hurt", "8-Bit Explosion",
    "Retro Pop Explosion", "8-Bit Death", "Sword Slash", "MLG Airhorn", "Record Scratch", "Bruh", "Oof (Official)", "Ka-ching", "Coins Ka-ching", "Gong", "Cute Gong", "Warzone Elim", "Overwatch 2 Kill", "Killer7 Crit", "Custom" }

local STREAK_SETS = {
    ["Valorant"] = { [1] = "7968068093", [2] = "7968069420", [3] = "7968071357", [4] = "7968072764", [5] = "7968074794" },
    ["Dota 2"] = { [1] = "140397943730865", [2] = "118926358887065", [3] = "140467520845555", [4] = "106862934557764", [5] = "101642576209921", [6] = "76056711922637", [7] = "82677534875089", [8] = "125621554040822", [9] = "80101615094724", [10] = "98999628638541", [11] = "109593039762499" },
    ["DotA Killstreak"] = { [1] = "93254093525275", [2] = "116907610084760", [3] = "110678298850636", [4] = "92723765069002", [5] = "125662494668382", [6] = "77212563363943", [7] = "111246371044303" },
    ["Unreal Tournament Multi-kill"] = { [2] = "937894293", [3] = "937890819", [4] = "937895810", [5] = "938073601", [6] = "938076502", [7] = "938072543" },
    ["Unreal Tournament 1-5"] = { [1] = "109636227907658", [2] = "937894293", [3] = "6410923021", [4] = "937890819", [5] = "938076502" },
    ["Kill Announcer 1-8"] = { [1] = "6042277821", [2] = "6042278260", [3] = "6042278776", [4] = "6042279307", [5] = "6042279740", [6] = "6042280097", [7] = "6042280481", [8] = "6042280887" },
    ["Unreal Tournament Spree"] = { [5] = "937898383", [10] = "937900118", [15] = "937902490", [20] = "937904734", [25] = "6410918897", [30] = "937906049" },
    ["Halo Reach Medals"] = { [5] = "79144706198435", [7] = "138109270661636", [10] = "101472665916770", [15] = "110655042933470", [20] = "139742166528829" },
    ["Call of Duty"] = { [3] = "132189707", [25] = "109945056933427" },
    ["Pitched tick"] = { [1] = "16480579910" },
}
local STREAK_SPREE = { ["Unreal Tournament Spree"] = true, ["Halo Reach Medals"] = true, ["Call of Duty"] = true }
local STREAK_SET_ORDER = { "None", "Valorant", "Dota 2", "DotA Killstreak", "Unreal Tournament Multi-kill", "Unreal Tournament 1-5", "Kill Announcer 1-8", "Unreal Tournament Spree", "Halo Reach Medals", "Call of Duty", "Pitched tick", "Pitched tick (use kill sound)" }
local STREAK_PITCH = { 1, 1.122, 1.26, 1.335, 1.498 }
local KILLCAM_SOUND = "rbxassetid://9125397583"

function Feedback.play(name, volume, pitch, customFlag, maxLength)
    local entry
    if name == "Custom" then entry = customFlag and World.parseAsset(flag(customFlag, "")) else entry = HIT_SOUNDS[name] end
    if type(entry) == "table" then entry = entry[math.random(#entry)] end
    if not entry then return false end
    Feedback.sound(entry, volume, pitch, maxLength)
    return true
end

function Feedback.sound(asset, volume, pitch, maxLength)
    pcall(function()
        local sound = Instance.new("Sound")
        sound.SoundId, sound.Volume, sound.PlaybackSpeed = asset, volume, pitch
        sound.Parent = game:GetService("SoundService")
        sound:Play()
        game:GetService("Debris"):AddItem(sound, 8)
        if type(maxLength) == "number" and maxLength > 0 then
            task.delay(maxLength, function() pcall(function() sound:Stop(); sound:Destroy() end) end)
        end
    end)
end

function Feedback.preview(kind, fallback)
    if not Feedback.play(flag(kind .. "_id", fallback), flag(kind .. "_vol", 1.5), flag(kind .. "_pitch", 1), kind .. "_custom", flag(kind .. "_max", 0)) then
        World.notify("Sound: type a sound id or link in Custom sound id first")
    end
end

function Feedback.onHit(isHead)
    Feedback.at, Feedback.head = os.clock(), isHead
    Feedback.addMark(Feedback.at, isHead)
    if flag("hit_snd", false) then
        local name = flag("hit_snd_id", "Gamesense")
        if isHead and flag("hit_snd_head", false) then name = flag("hit_snd_head_id", "Alt Headshot kill") end
        Feedback.play(name, flag("hit_snd_vol", 1.5), flag("hit_snd_pitch", 1), "hit_snd_custom", flag("hit_snd_max", 0.6))
    end
end

local Killcam = { cards = {}, LENGTH = 5 }

function Killcam.start(victim, now)
    if not flag("killcam_notify", true) then return "killcam off" end
    if not Game.localAlive() then return "killcam skipped (we are dead)" end
    local name = tostring(victim.Name)
    local note = Util.notify({
        Title = "Killcam", Text = name .. " is watching you", Duration = Killcam.LENGTH, Icon = "eye", Progress = true,
        Id = "killcam_" .. tostring(victim.UserId or name), Sound = flag("killcam_sound", false) and KILLCAM_SOUND or nil,
    })
    Killcam.cards[victim] = { at = now, note = note }
    return note and "killcam" or "killcam (text notify)"
end

function Killcam.close(victim)
    local card = Killcam.cards[victim]
    if not card then return end
    Killcam.cards[victim] = nil
    if card.note then pcall(function() card.note:Close() end) end
end

function Killcam.clear()
    for victim in pairs(Killcam.cards) do Killcam.close(victim) end
end

function Killcam.step(now)
    if next(Killcam.cards) == nil then return end
    if not flag("killcam_notify", true) or not Game.localAlive() then return Killcam.clear() end
    for victim, card in pairs(Killcam.cards) do
        if now - card.at >= Killcam.LENGTH or (card.note and card.note.Closing) then Killcam.close(victim) end
    end
end

pcall(function() Util.track(Players.PlayerRemoving:Connect(function(player) Killcam.close(player) end)) end)
Util.onUnload(Killcam.clear)

local Streak = { count = 0, total = 0, last = -math.huge, shownAt = -math.huge, BURST = 12 }
Streak.labels = { "Kill", "Double kill", "Triple kill", "Quadra kill", "Penta kill" }
Streak.styles = { "Valorant bars", "Overwatch", "Minimal", "Arcade" }

function Streak.label(count, style)
    if count == 5 and style == "Valorant bars" then return "Ace" end
    return Streak.labels[count] or ("x" .. count)
end

function Streak.soundFor(set, count, total)
    local ids = STREAK_SETS[set]
    if not ids then return nil end
    if STREAK_SPREE[set] then
        if ids[total] then return ids[total] end
        local top = 0
        for at in pairs(ids) do top = math.max(top, at) end
        return total > top and total % 5 == 0 and ids[top] or nil
    end
    for at = math.min(count, 40), 1, -1 do
        if ids[at] then return ids[at] end
    end
    return nil
end

function Streak.playSound(count, total)
    local set = flag("streak_snd_set", "Valorant")
    local volume = flag("streak_snd_vol", 1.5)
    local speed = STREAK_PITCH[math.clamp(count, 1, #STREAK_PITCH)]
    if set == "Pitched tick (use kill sound)" then
        return Feedback.play(flag("kill_snd_id", "Alt Killshot"), volume, flag("kill_snd_pitch", 1) * speed, "kill_snd_custom", flag("kill_snd_max", 2.5))
    end
    local id = Streak.soundFor(set, count, total)
    if not id then return false end
    Feedback.sound("rbxassetid://" .. id, volume, set == "Pitched tick" and speed or 1)
    return true
end

function Streak.onKill(now)
    if not flag("streak_on", false) then return false end
    if now - Streak.last > flag("streak_window", 4) then Streak.count = 0 end
    Streak.count, Streak.total, Streak.last = Streak.count + 1, Streak.total + 1, now
    Streak.show(Streak.count, Streak.total, now)
    local every = math.floor(flag("streak_milestone_every", 5))
    if flag("streak_milestone", false) and every >= 1 and Streak.total % every == 0 then
        Util.notify({ Title = "Kill streak", Text = Streak.total .. " kills without dying", Icon = "flame", Duration = 4, Id = "streak_milestone" })
    end
    return Streak.playSound(Streak.count, Streak.total) and flag("streak_mute_kill", true)
end

function Streak.died()
    Streak.total = 0
    if flag("streak_reset_death", true) then Streak.count, Streak.last = 0, -math.huge end
end

function Streak.test()
    if not flag("streak_on", false) then return World.notify("Kill streak: turn it on first") end
    Streak.onKill(os.clock())
end

function Streak.make(class, parent, props)
    local object = Instance.new(class)
    for key, value in pairs(props) do object[key] = value end
    object.Parent = parent
    return object
end

function Streak.container()
    if Compat.setidentity then pcall(Compat.setidentity, 7) end
    local parents = {}
    pcall(function() parents[#parents + 1] = Compat.cloneref(game:GetService("CoreGui")) end)
    pcall(function() local hui = Compat.hui() if hui then parents[#parents + 1] = hui end end)
    for _, parent in ipairs(parents) do
        local gui
        local ok = pcall(function()
            gui = Instance.new("ScreenGui")
            gui.Name = Util.randomName()
            gui.DisplayOrder = 20
            gui.IgnoreGuiInset = true
            gui.ResetOnSpawn = false
            gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
            gui.Parent = parent
        end)
        if ok and gui and gui.Parent then return gui end
        if gui then pcall(function() gui:Destroy() end) end
    end
    return nil
end

function Streak.build()
    local ui = Streak.ui
    if ui and ui.gui.Parent then return ui end
    Streak.destroy()
    local gui = Streak.container()
    if not gui then return nil end
    local make, centre = Streak.make, Vector2.new(0.5, 0.5)
    ui = { gui = gui, bars = {}, burst = {} }
    ui.root = make("Frame", gui, { AnchorPoint = centre, BackgroundTransparency = 1, Visible = false })
    ui.ring = make("Frame", ui.root, { AnchorPoint = centre, BackgroundTransparency = 1, Visible = false, ZIndex = 2 })
    make("UICorner", ui.ring, { CornerRadius = UDim.new(0.5, 0) })
    ui.ringStroke = make("UIStroke", ui.ring, { Thickness = 3, ApplyStrokeMode = Enum.ApplyStrokeMode.Border })
    for index = 1, Streak.BURST do
        local dot = make("Frame", ui.root, { AnchorPoint = centre, BorderSizePixel = 0, Visible = false, ZIndex = 2 })
        make("UICorner", dot, { CornerRadius = UDim.new(0.5, 0) })
        ui.burst[index] = dot
    end
    for index = 1, 5 do ui.bars[index] = make("Frame", ui.root, { AnchorPoint = centre, BorderSizePixel = 0, Visible = false, ZIndex = 3 }) end
    ui.number = make("TextLabel", ui.root, { AnchorPoint = centre, BackgroundTransparency = 1, Font = Enum.Font.GothamBlack, Text = "", TextColor3 = WHITE, ZIndex = 4 })
    ui.numberStroke = make("UIStroke", ui.number, { Thickness = 2 })
    ui.label = make("TextLabel", ui.root, { AnchorPoint = centre, BackgroundTransparency = 1, Font = Enum.Font.GothamBold, Text = "", TextColor3 = WHITE, ZIndex = 4 })
    ui.labelStroke = make("UIStroke", ui.label, { Thickness = 1.5, Color = BLACK })
    ui.total = make("TextLabel", ui.root, { AnchorPoint = centre, BackgroundTransparency = 1, Font = Enum.Font.GothamMedium, Text = "", TextColor3 = WHITE, ZIndex = 4 })
    make("UIStroke", ui.total, { Thickness = 1, Color = BLACK, Transparency = 0.3 })
    Streak.ui = ui
    return ui
end

function Streak.show(count, total, now)
    local ui = Streak.build()
    if not ui then return end
    ui.count, ui.kills, ui.style, ui.live = count, total, flag("streak_style", "Valorant bars"), true
    assign(ui.number, "Text", tostring(count))
    assign(ui.label, "Text", string.upper(Streak.label(count, ui.style)))
    assign(ui.total, "Text", "STREAK " .. total)
    Streak.shownAt = now
    Streak.paint(ui, 0, now)
end

function Streak.paint(ui, t, now)
    local style, count, s = ui.style, ui.count, flag("streak_scale", 1)
    local life = math.max(flag("streak_time", 2.2), 0.5)
    local fade = math.clamp((t - (life - 0.35)) / 0.35, 0, 1)
    local color = Util.lerpColor(flag("streak_color", Color3.fromRGB(255, 80, 90)), flag("streak_color2", Color3.fromRGB(255, 200, 70)), math.clamp((count - 1) / 4, 0, 1))
    if style == "Arcade" then color = Color3.fromHSV((now * 0.5 + count * 0.13) % 1, 0.65, 1) end
    local kick = math.clamp(1 - t / 0.2, 0, 1)
    local pop = style == "Minimal" and 1 or 1 + ((style == "Arcade" and 0.7 or 0.3) + 0.06 * math.min(count, 5)) * kick * kick
    local width = 320 * s
    local cx, cy = width / 2, 44 * s
    local bars = style == "Valorant bars"
    local labelY = (bars and 108 or 94) * s
    assign(ui.root, "Size", UDim2.fromOffset(width, 150 * s))
    assign(ui.root, "Position", UDim2.new(0.5, 0, flag("streak_y", 0.72), 0))
    assign(ui.root, "Visible", true)
    assign(ui.number, "Position", UDim2.fromOffset(cx, cy))
    assign(ui.number, "Size", UDim2.fromOffset(width, 80 * s))
    assign(ui.number, "TextSize", math.floor(58 * s * pop + 0.5))
    assign(ui.number, "TextColor3", Util.lerpColor(WHITE, color, 0.3))
    assign(ui.number, "TextTransparency", fade)
    assign(ui.numberStroke, "Color", color)
    assign(ui.numberStroke, "Thickness", (1 + math.min(count, 6) * 0.6) * s)
    assign(ui.numberStroke, "Transparency", 0.15 + 0.85 * fade)
    assign(ui.label, "Position", UDim2.fromOffset(cx, labelY))
    assign(ui.label, "Size", UDim2.fromOffset(width, 28 * s))
    assign(ui.label, "TextSize", math.floor(22 * s * (1 + 0.4 * (pop - 1)) + 0.5))
    assign(ui.label, "TextColor3", color)
    assign(ui.label, "TextTransparency", fade)
    assign(ui.labelStroke, "Transparency", 0.4 + 0.6 * fade)
    assign(ui.total, "Visible", flag("streak_total", true) and ui.kills >= 2)
    assign(ui.total, "Position", UDim2.fromOffset(cx, labelY + 24 * s))
    assign(ui.total, "Size", UDim2.fromOffset(width, 18 * s))
    assign(ui.total, "TextSize", math.floor(14 * s + 0.5))
    assign(ui.total, "TextTransparency", 0.15 + 0.85 * fade)
    for index, bar in ipairs(ui.bars) do
        assign(bar, "Visible", bars)
        if bars then
            local lit = index <= count
            local grow = index == math.min(count, 5) and pop or 1
            assign(bar, "Position", UDim2.fromOffset(cx + (index - 3) * 34 * s, 88 * s))
            assign(bar, "Size", UDim2.fromOffset(28 * s * grow, 5 * s * grow))
            assign(bar, "BackgroundColor3", lit and color or WHITE)
            assign(bar, "BackgroundTransparency", lit and fade or 0.75 + 0.25 * fade)
        end
    end
    local ringT = t / 0.5
    local ringOn = (style == "Overwatch" or style == "Arcade" or (bars and count >= 3)) and ringT < 1
    assign(ui.ring, "Visible", ringOn)
    if ringOn then
        local size = (50 + 150 * (1 - (1 - ringT) ^ 2)) * s * (1 + 0.12 * math.min(count, 5))
        assign(ui.ring, "Position", UDim2.fromOffset(cx, cy))
        assign(ui.ring, "Size", UDim2.fromOffset(size, size))
        assign(ui.ringStroke, "Color", color)
        assign(ui.ringStroke, "Thickness", (2 + math.min(count, 5)) * s * (1 - ringT))
        assign(ui.ringStroke, "Transparency", ringT)
    end
    local burstT = t / 0.6
    local dots = burstT < 1 and style ~= "Minimal" and (style == "Arcade" or count >= 3) and math.min(Streak.BURST, 4 + 2 * count) or 0
    for index, dot in ipairs(ui.burst) do
        local shown = index <= dots
        assign(dot, "Visible", shown)
        if shown then
            local angle = index / dots * math.pi * 2 + count
            local ease = 1 - (1 - burstT) ^ 3
            local reach = (24 + (90 + 8 * math.min(count, 8)) * ease) * s
            local size = math.max(1, 7 * s * (1 - burstT))
            assign(dot, "Position", UDim2.fromOffset(cx + math.cos(angle) * reach, cy + math.sin(angle) * reach * 0.7))
            assign(dot, "Size", UDim2.fromOffset(size, size))
            assign(dot, "BackgroundColor3", color)
            assign(dot, "BackgroundTransparency", burstT)
        end
    end
end

function Streak.step(now)
    if not flag("streak_on", false) then
        if Streak.ui or Streak.count ~= 0 or Streak.total ~= 0 then Streak.clear() end
        return
    end
    local ui = Streak.ui
    if not (ui and ui.live) then return end
    local t = now - Streak.shownAt
    if t >= math.max(flag("streak_time", 2.2), 0.5) or not ui.gui.Parent then
        ui.live = false
        assign(ui.root, "Visible", false)
        return
    end
    Streak.paint(ui, t, now)
end

function Streak.destroy()
    local ui = Streak.ui
    Streak.ui = nil
    if ui then pcall(function() ui.gui:Destroy() end) end
end

function Streak.clear()
    Streak.count, Streak.total, Streak.last = 0, 0, -math.huge
    Streak.destroy()
end
Util.onUnload(Streak.clear)

Feedback.kills = {}

function Feedback.noteKill(victim, now)
    local record = Entities.byPlayer[victim]
    local kill = { victim = victim, at = now, model = record and record.model, pos = record and record.pos }
    pcall(function()
        local entry = Game.mods.ReplicationInterface.getEntry(victim)
        local object = entry and entry._thirdPersonObject
        local model = object and object._characterModel
        if typeof(model) == "Instance" then kill.model = model end
        if typeof(kill.pos) ~= "Vector3" and entry then
            local position = entry:getPosition()
            if typeof(position) == "Vector3" then kill.pos = position end
        end
    end)
    if #Feedback.kills >= 12 then table.remove(Feedback.kills, 1) end
    Feedback.kills[#Feedback.kills + 1] = kill
end

function Feedback.identity()
    if Compat.getidentity then
        local ok, level = pcall(Compat.getidentity)
        if ok then return level end
    end
    return "?"
end

function Feedback.capture(info)
    if type(info) ~= "table" then return nil end
    local event = { victim = info.victim, attacker = info.attacker, forced = info.forced == true, weapon = info.weaponIndex, at = os.clock() }
    if flag("misc_debug_kills", false) then event.thread = Feedback.identity() end
    if event.attacker == LocalPlayer and event.victim ~= nil and event.victim ~= LocalPlayer then Feedback.noteKill(event.victim, event.at) end
    return event
end

function Feedback.onOwnKill(victim, info)
    local now = info.at or os.clock()
    local fired = {}
    Feedback.markKill(now)
    if flag("kill_fx", false) then fired[#fired + 1] = "kill effects" end
    fired[#fired + 1] = info.forced and "killcam skipped (forced)" or Killcam.start(victim, now)
    local muted = false
    if flag("streak_on", false) then
        muted = Streak.onKill(now)
        fired[#fired + 1] = "streak " .. Streak.count .. "/" .. Streak.total
    end
    if flag("kill_snd", false) then
        if muted then
            fired[#fired + 1] = "kill sound muted by streak"
        else
            Feedback.play(flag("kill_snd_id", "Alt Killshot"), flag("kill_snd_vol", 1.5), flag("kill_snd_pitch", 1), "kill_snd_custom", flag("kill_snd_max", 2.5))
            fired[#fired + 1] = "kill sound"
        end
    end
    return table.concat(fired, ", ")
end

function Feedback.onKill(info)
    if type(info) ~= "table" then return end
    local result = "not ours"
    if info.victim == LocalPlayer then
        Killcam.clear()
        Streak.died()
        result = "our death: killcam cleared, streak reset"
    elseif info.attacker == LocalPlayer and info.victim ~= nil then
        result = Feedback.onOwnKill(info.victim, info)
    end
    if flag("misc_debug_kills", false) then
        local function name(player) return player == nil and "nil" or tostring(type(player) ~= "string" and player.Name or player) end
        print(string.format("[Aster kills] victim=%s attacker=%s forced=%s weapon=%s thread=%s delay=%.3fs -> %s", name(info.victim), name(info.attacker),
            tostring(info.forced), tostring(info.weapon), tostring(info.thread), os.clock() - (info.at or os.clock()), result ~= "" and result or "nothing enabled"))
    end
end

-- Screen pulse on hit / kill (shaders/pulse.lua; HLSL generated by shaders/embed.js). Rides in the grade pass while it is on.
Feedback.Pulse = { shader = nil, failed = nil, told = false, sent = {}, shown = false, at = -math.huge, len = 0.4, peak = 0, tint = WHITE, chroma = 0 }

Feedback.Pulse.VERTEX = [[
// Fullscreen triangle over the shader's own rect, as in the Potassium blur example.
// uv is 0..1 across the rect with (0,0) at the top left.
struct VSOut { float4 pos : SV_POSITION; float2 uv : TEXCOORD0; };

VSOut main(uint id : SV_VertexID)
{
    VSOut o;
    o.uv  = float2((id << 1) & 2, id & 2);
    o.pos = float4(o.uv * float2(2, -2) + float2(-1, 1), 0, 1);
    return o;
}
]]

Feedback.Pulse.PIXEL = [[
// Screen pulse on hit / kill: radial chromatic split plus a tinted edge flash.
// Full window (Size left unset), so uv 0..1 is the whole frame and `resolution` is its size.

Texture2D    Scene  : register(t0);
SamplerState Linear : register(s0);

cbuffer Params : register(b0)
{
    float  time;
    float2 resolution;
    float2 mouse;
};

cbuffer User : register(b1)
{
    float3 tint;
    float  amount;
    float  chroma;
    float  edge;
};

float4 main(float4 pos : SV_POSITION, float2 uv : TEXCOORD0) : SV_TARGET
{
    float2 d = uv - 0.5;
    // chroma is the split in pixels at the screen edge
    float2 k = d * 2.0 * chroma * amount / max(resolution, float2(1.0, 1.0));
    float3 c;
    c.r = Scene.SampleLevel(Linear, uv + k, 0).r;
    c.g = Scene.SampleLevel(Linear, uv, 0).g;
    c.b = Scene.SampleLevel(Linear, uv - k, 0).b;

    float aspect = resolution.x / max(resolution.y, 1.0);
    float r   = length(d * float2(aspect, 1.0)) * 2.0 / sqrt(aspect * aspect + 1.0);
    float vig = smoothstep(0.45, 1.0, r) * edge * amount;
    c = lerp(c, tint, saturate(vig));
    return float4(c, 1.0);
}
]]

function Feedback.Pulse.ensure()
    local P = Feedback.Pulse
    if P.shader then return P.shader end
    if P.failed then return nil end
    if Compat.id ~= "potassium" or not Draw.hasApi then
        P.failed = Compat.name .. " has no HLSL shader support (Potassium only)"
        return nil
    end
    local ok, shader = pcall(Drawing.new, "Shader")
    if not ok or not shader then
        P.failed = "Drawing.new(\"Shader\") failed: " .. tostring(shader)
        return nil
    end
    local built, problem = pcall(function()
        shader.Vertex = P.VERTEX
        shader.Pixel = P.PIXEL
        shader:Create()
    end)
    if not built then
        pcall(function() shader:Remove() end)
        P.failed = "the pulse shader did not compile: " .. tostring(problem)
        return nil
    end
    pcall(function() shader.Visible = false end)
    pcall(function() shader.ZIndex = 2 end)
    P.shader, P.shown, P.sent = shader, false, {}
    return shader
end

function Feedback.Pulse.release()
    local P = Feedback.Pulse
    if P.shader then pcall(function() P.shader:Remove() end) end
    P.shader, P.shown, P.sent, P.at = nil, false, {}, -math.huge
end

function Feedback.Pulse.fire(kind)
    local P = Feedback.Pulse
    if on("fx_pulse_" .. kind) ~= true then return end
    local strength = val("fx_pulse_" .. kind .. "_str") or 0.6
    -- a hit never cuts a running kill pulse short
    local now = os.clock()
    local left = P.peak * math.max(1 - (now - P.at) / P.len, 0)
    if strength < left then return end
    P.at, P.peak = now, strength
    P.len = math.max(val("fx_pulse_" .. kind .. "_time") or 0.4, 0.05)
    P.tint = val("fx_pulse_" .. kind .. "_color") or WHITE
    P.chroma = val("fx_pulse_" .. kind .. "_chroma") or 0
end

function Feedback.Pulse.put(key, value)
    local P = Feedback.Pulse
    if P.sent[key] == value then return end
    P.sent[key] = value
    local ok, problem = pcall(P.shader.Set, P.shader, key, value)
    if not ok then Util.note("pulse-set-" .. key, "screen pulse uniform " .. key .. ":", problem) end
end

function Feedback.Pulse.step(now)
    local P = Feedback.Pulse
    local kick, grade = World.Grade.kick, World.Grade
    if on("fx_pulse_kill") ~= true and on("fx_pulse_hit") ~= true then
        kick.at = -math.huge
        if P.shader then P.release() end
        return
    end
    local t = (now - P.at) / P.len
    local show = t >= 0 and t < 1
    local amount = show and math.floor(P.peak * (1 - t) * (1 - t) * 200 + 0.5) / 200 or 0
    -- Passthrough only sees the raw game frame, so a separate pulse shader would wipe the grade behind it:
    -- while the grade is on screen, the pulse rides along in the grade pass instead
    kick.at, kick.tint, kick.chroma, kick.edge = now, P.tint, P.chroma * amount, 0.6 * amount
    if grade.shader and grade.shown then
        if P.shown then
            P.shown = false
            pcall(function() P.shader.Visible = false end)
        end
        return
    end
    local shader = P.ensure()
    if not shader then
        if not P.told then
            P.told = true
            pcall(function() UI.notify("Screen pulse: " .. tostring(P.failed), 6) end)
        end
        return
    end
    if show then
        P.put("amount", amount)
        P.put("tint", P.tint)
        P.put("chroma", P.chroma)
        P.put("edge", 0.6)
    end
    if show ~= P.shown then
        P.shown = show
        pcall(function() shader.Visible = show end)
    end
end

Util.hook(Feedback, "onHit", function(original)
    return function(...)
        Util.guard("pulse", Feedback.Pulse.fire, "hit")
        return original(...)
    end
end)
Util.hook(Feedback, "onOwnKill", function(original)
    return function(...)
        Util.guard("pulse", Feedback.Pulse.fire, "kill")
        return original(...)
    end
end)
Util.onUnload(Feedback.Pulse.release)

Feedback.queue, Feedback.hits = {}, {}

function Feedback.push(queue, cap, fn, capture, ...)
    if #queue >= cap then table.remove(queue, 1) end
    if capture then
        queue[#queue + 1] = { fn = fn, args = { n = 1, capture(...) } }
    else
        queue[#queue + 1] = { fn = fn, args = table.pack(...) }
    end
end

function Feedback.defer(fn, capture, ...)
    Feedback.push(Feedback.queue, 64, fn, capture, ...)
end

function Feedback.deferHit(fn, ...)
    Feedback.push(Feedback.hits, 32, fn, nil, ...)
end

function Feedback.run(name)
    local queue = Feedback[name]
    if #queue == 0 then return end
    Feedback[name] = {}
    for _, item in ipairs(queue) do Util.guard("pf-event", item.fn, table.unpack(item.args, 1, item.args.n)) end
end

function Feedback.drain()
    Feedback.run("queue")
    Feedback.run("hits")
end

function Feedback.listen(key, event, fn, capture)
    if Feedback.hooked[key] or type(event) ~= "table" or type(event.connect) ~= "function" then return end
    local ok, connection = pcall(function()
        return event:connect(function(...) pcall(Feedback.defer, fn, capture, ...) end)
    end)
    if not ok then return end
    Feedback.hooked[key] = true
    Util.onUnload(function()
        pcall(function() connection:Disconnect() end)
        Feedback.hooked[key] = nil
    end)
end

function Feedback.addNumber(position, part, damage, big)
    if typeof(position) ~= "Vector3" or type(damage) ~= "number" then return end
    local shown = damage
    if shown > 99 and shown < 100 then shown = 99 elseif shown > 0 and shown < 1 then shown = 1 else shown = math.floor(shown + 0.5) end
    local color
    if part == "Head" then color = flag("dmg_head", Color3.fromRGB(255, 102, 102))
    elseif part == "Torso" then color = flag("dmg_torso", Color3.fromRGB(255, 150, 0))
    else color = flag("dmg_limb", Color3.fromRGB(255, 255, 0)) end
    Feedback.spiral = Feedback.spiral + 1
    local angle = 2.399963229728653 * Feedback.spiral
    if #Feedback.numbers >= 24 then table.remove(Feedback.numbers, 1) end
    Feedback.numbers[#Feedback.numbers + 1] = {
        pos = position, text = tostring(shown), color = color, born = os.clock(),
        dx = math.cos(angle) * 22, big = big == true,
    }
end

function Feedback.hook()
    local mods = Game.mods
    if not Feedback.hooked.marker and mods.HudCrosshairsInterface then
        Feedback.hooked.marker = Util.hook(mods.HudCrosshairsInterface, "fireHitmarker", function(original)
            return function(isHead, ...)
                pcall(Feedback.onHit, isHead == true)
                if flag("hit_hide_game", false) then return nil end
                return original(isHead, ...)
            end
        end)
    end
    if not Feedback.hooked.damage and mods.HudDamageInterface then
        Feedback.hooked.damage = Util.hook(mods.HudDamageInterface, "createDamageRangeEffect", function(original)
            return function(position, part, damage, big, ...)
                if flag("dmg_on", false) then
                    pcall(Feedback.addNumber, position, part, damage, big)
                    return nil
                end
                return original(position, part, damage, big, ...)
            end
        end)
    end
    if not Feedback.hooked.bullets and mods.BulletInterface then
        Feedback.hooked.bullets = Util.hook(mods.BulletInterface, "newBullet", function(original)
            return function(info, ...)
                local bullet = original(info, ...)
                if bullet and type(info) == "table" then
                    local mine = type(info.extra) == "table" and info.extra.firearmObject ~= nil
                    pcall(Tracers.enqueue, info, bullet, mine)
                end
                return bullet
            end
        end)
    end
    local events = mods.PlayerStatusEvents or {}
    Feedback.listen("kills", events.onPlayerDied, Feedback.onKill, Feedback.capture)
    Feedback.listen("spawns", events.onPlayerSpawned, Killcam.close)
    Feedback.listen("rounds", (mods.RoundSystemClientEvents or {}).onRoundEnded, Killcam.clear)
end

Feedback.marks, Feedback.slots, Feedback.cfg = {}, {}, {}
Feedback.styles = { "Classic X", "Tapered X", "Rotated plus", "Circle ring", "Diamond", "Brackets", "Dot" }
Feedback.anims = { "None", "Expand", "Shrink", "Spin", "Pulse", "Punch" }
Feedback.corners = { Vector2.new(-1, -1), Vector2.new(1, -1), Vector2.new(-1, 1), Vector2.new(1, 1) }
Feedback.diagonals = { Vector2.new(-1, -1).Unit, Vector2.new(1, -1).Unit, Vector2.new(-1, 1).Unit, Vector2.new(1, 1).Unit }
Feedback.axes = { Vector2.new(1, 0), Vector2.new(0, 1), Vector2.new(-1, 0), Vector2.new(0, -1) }

function Feedback.addMark(now, isHead)
    local hit = Feedback.lastHit
    if #Feedback.marks >= 6 then table.remove(Feedback.marks, 1) end
    local mark = { at = now, head = isHead == true, kill = false, pos = hit and now - hit.at < 0.3 and hit.pos or nil }
    Feedback.marks[#Feedback.marks + 1] = mark
    return mark
end

function Feedback.noteHit(position, now)
    if typeof(position) ~= "Vector3" then return end
    Feedback.lastHit = { pos = position, at = now }
    local mark = Feedback.marks[#Feedback.marks]
    if mark and not mark.pos and now - mark.at < 0.3 then mark.pos = position end
end

function Feedback.markKill(now)
    if not (flag("hit_marker_kill", false) or flag("hit_marker_skull", false)) then return end
    local mark = Feedback.marks[#Feedback.marks]
    if not (mark and now - mark.at < 0.5) then mark = Feedback.addMark(now, false) end
    mark.kill, mark.at = true, now
end

function Feedback.slot(index)
    local slot = Feedback.slots[index]
    if slot then return slot end
    slot = { lines = {}, edges = {}, glows = {}, all = {}, on = {}, live = false }
    local function add(kind, props)
        props.Visible = false
        local drawing = Draw.new(kind, props)
        slot.all[#slot.all + 1] = drawing
        return drawing
    end
    for line = 1, 8 do
        slot.glows[line] = add("Line", { Thickness = 5, ZIndex = 10 })
        slot.edges[line] = add("Line", { Thickness = 3, Color = BLACK, ZIndex = 11 })
        slot.lines[line] = add("Line", { Thickness = 1, ZIndex = 12 })
    end
    slot.ringGlow = add("Circle", { Filled = false, NumSides = 48, ZIndex = 10 })
    slot.ringEdge = add("Circle", { Filled = false, NumSides = 48, Color = BLACK, ZIndex = 11 })
    slot.ring = add("Circle", { Filled = false, NumSides = 48, ZIndex = 12 })
    slot.halo = add("Circle", { Filled = false, NumSides = 48, ZIndex = 10 })
    slot.jaw = add("Square", { Filled = true, ZIndex = 12 })
    slot.eyes = { add("Circle", { Filled = true, NumSides = 16, Color = BLACK, ZIndex = 13 }), add("Circle", { Filled = true, NumSides = 16, Color = BLACK, ZIndex = 13 }) }
    Feedback.slots[index] = slot
    return slot
end

function Feedback.drawMark(slot, at, mark, progress, cfg)
    local ease = Util.ease
    local on, used = slot.on, 0
    local age = progress * (cfg.lifeNow or cfg.duration)
    local scale, spin, gap = 1, 0, cfg.gap
    local anim = cfg.anim
    if anim == "Expand" then
        gap = gap + 6 * ease.outCubic(progress)
        scale = Util.punch(age, 0.18, 0.12)
    elseif anim == "Shrink" then
        scale = 1 + 0.7 * (1 - ease.outExpo(math.min(progress * 1.6, 1)))
    elseif anim == "Spin" then
        spin = ease.outCubic(progress) * math.pi / 2
        scale = Util.punch(age, 0.18, 0.12)
    elseif anim == "Pulse" then
        scale = 1 + 0.28 * math.sin(math.min(progress * 3, 1) * math.pi) * (1 - progress)
    elseif anim == "Punch" then
        scale = Util.punch(age, 0.55, 0.22)
    end
    local killed = mark.kill and cfg.kill
    if killed then scale = scale * cfg.killScale * Util.punch(age, 0.35, 0.25) end
    local size, thick = cfg.size * scale, cfg.thick
    gap = gap * scale
    local color, opacity = cfg.color, cfg.opacity
    if killed then color, opacity = cfg.killColor, cfg.killOpacity elseif mark.head then color, opacity = cfg.headColor, cfg.headOpacity end
    -- Hot-white attack that settles into the marker colour.
    color = Util.lerpColor(WHITE, color, math.clamp(age / 0.08, 0, 1))
    local alpha = Util.envelope(progress, 0.03, 0.45) * opacity
    local glowA, edgeA = cfg.glow and alpha * 0.22 or 0, alpha * 0.55
    local cos, sin = math.cos(spin), math.sin(spin)
    local function seg(x0, y0, x1, y1, width)
        used = used + 1
        width = width or thick
        local from = Vector2.new(at.X + x0 * cos - y0 * sin, at.Y + x0 * sin + y0 * cos)
        local to = Vector2.new(at.X + x1 * cos - y1 * sin, at.Y + x1 * sin + y1 * cos)
        local line = slot.lines[used]
        line.From, line.To, line.Color, line.Thickness, line.Transparency = from, to, color, width, alpha
        on[line] = true
        if cfg.outline then
            local edge = slot.edges[used]
            edge.From, edge.To, edge.Thickness, edge.Transparency = from, to, width + 2, edgeA
            on[edge] = true
        end
        if glowA > 0 then
            local glow = slot.glows[used]
            glow.From, glow.To, glow.Color, glow.Thickness, glow.Transparency = from, to, color, width + 5, glowA
            on[glow] = true
        end
    end
    local function circle(centre, radius, filled)
        local ring = slot.ring
        ring.Position, ring.Radius, ring.Filled, ring.Color, ring.Thickness, ring.Transparency = centre, radius, filled, color, thick, alpha
        on[ring] = true
        if cfg.outline then
            local edge = slot.ringEdge
            edge.Position, edge.Radius, edge.Thickness, edge.Transparency = centre, filled and radius + 1 or radius, filled and 2 or thick + 2, edgeA
            on[edge] = true
        end
        if glowA > 0 then
            local glow = slot.ringGlow
            glow.Position, glow.Radius, glow.Color, glow.Thickness, glow.Transparency = centre, radius + (filled and 2 or 0), color, thick + 5, glowA
            on[glow] = true
        end
    end
    if cfg.ring and (killed or mark.head) then
        local k = ease.outCubic(math.min(progress * 1.4, 1))
        local halo = slot.halo
        halo.Position, halo.Radius, halo.Color = at, (gap + size) * (0.8 + 1.2 * k), color
        halo.Thickness, halo.Transparency = math.max(1, (killed and 3 or 2) * (1 - k)), alpha * 0.8 * (1 - k)
        on[halo] = true
    end
    local style = (mark.kill and cfg.skull) and "Skull" or cfg.style
    if style == "Skull" then
        local r = math.max(size * 0.75, 4)
        circle(Vector2.new(at.X, at.Y - r * 0.2), r, true)
        local jaw = slot.jaw
        jaw.Position, jaw.Size, jaw.Color, jaw.Transparency = Vector2.new(at.X - r * 0.55, at.Y + r * 0.35), Vector2.new(r * 1.1, r * 0.75), color, alpha
        on[jaw] = true
        for side, eye in ipairs(slot.eyes) do
            eye.Position, eye.Radius, eye.Transparency = Vector2.new(at.X + (side == 1 and -1 or 1) * r * 0.38, at.Y - r * 0.2), r * 0.27, alpha
            on[eye] = true
        end
    elseif style == "Circle ring" then
        circle(at, gap + size * 0.6, false)
    elseif style == "Dot" then
        circle(at, math.max(2, size * 0.35), true)
    elseif style == "Diamond" then
        local r = gap + size
        seg(r, 0, 0, r)
        seg(0, r, -r, 0)
        seg(-r, 0, 0, -r)
        seg(0, -r, r, 0)
    elseif style == "Brackets" then
        local h, arm = gap + size, math.max(size * 0.6, 3)
        for _, corner in ipairs(Feedback.corners) do
            seg(corner.X * h, corner.Y * h, corner.X * (h - arm), corner.Y * h)
            seg(corner.X * h, corner.Y * h, corner.X * h, corner.Y * (h - arm))
        end
    elseif style == "Tapered X" then
        -- Drawing lines have no taper, so each arm is a thick inner half and a thinner outer half.
        local mid = gap + size * 0.45
        for _, direction in ipairs(Feedback.diagonals) do
            seg(direction.X * gap, direction.Y * gap, direction.X * mid, direction.Y * mid, thick + 1)
            seg(direction.X * mid, direction.Y * mid, direction.X * (gap + size), direction.Y * (gap + size), math.max(1, thick))
        end
    else
        local reach = gap + size
        for _, direction in ipairs(style == "Rotated plus" and Feedback.axes or Feedback.diagonals) do
            seg(direction.X * gap, direction.Y * gap, direction.X * reach, direction.Y * reach)
        end
    end
end

function Feedback.stepMarks(cam, center, now)
    local marks = Feedback.marks
    while #marks > 0 and now - marks[1].at > 4 do table.remove(marks, 1) end
    if #marks > 0 and flag("hit_marker", false) then
        local cfg = Feedback.cfg
        cfg.duration = flag("hit_marker_time", 0.4)
        cfg.size, cfg.thick, cfg.gap = flag("hit_marker_size", 9), flag("hit_marker_thick", 1), flag("hit_marker_gap", 3)
        cfg.style, cfg.anim, cfg.outline = flag("hit_marker_style", "Classic X"), flag("hit_marker_anim", "Expand"), flag("hit_marker_outline", true)
        cfg.glow, cfg.ring = flag("hit_marker_glow", true), flag("hit_marker_ring", true)
        cfg.color, cfg.opacity = flag("hit_marker_color", WHITE), Util.opacity("hit_marker_color")
        cfg.headColor, cfg.headOpacity = flag("hit_marker_head", WHITE), Util.opacity("hit_marker_head")
        cfg.kill, cfg.skull, cfg.killScale = flag("hit_marker_kill", false), flag("hit_marker_skull", false), flag("hit_marker_kill_size", 1.5)
        cfg.killColor, cfg.killOpacity = flag("hit_marker_kill_color", WHITE), Util.opacity("hit_marker_kill_color")
        local world, drawn = flag("hit_marker_3d", false), 0
        for index = #marks, 1, -1 do
            local mark = marks[index]
            local life = cfg.duration * ((mark.kill and (cfg.kill or cfg.skull)) and 1.5 or 1)
            local age = now - mark.at
            if age >= 0 and age < life and drawn < 6 then
                local at, show = center, index == #marks
                if world and mark.pos then
                    local point, front = Draw.project(cam, mark.pos)
                    at, show = point, front
                end
                if show then
                    drawn = drawn + 1
                    cfg.lifeNow = life
                    Feedback.drawMark(Feedback.slot(drawn), at, mark, age / life, cfg)
                end
            end
        end
    end
    for _, slot in ipairs(Feedback.slots) do
        local on = slot.on
        local any = next(on) ~= nil
        if slot.live or any then
            for _, drawing in ipairs(slot.all) do drawing.Visible = on[drawing] == true end
            for drawing in pairs(on) do on[drawing] = nil end
            slot.live = any
        end
    end
end

-- Volt documents Text.OutlineOpacity, Potassium does not: probe once and remember.
function Feedback.outlineFade(text, alpha)
    if Feedback.outlineOpacity == false then return end
    local ok = pcall(function() text.OutlineOpacity = alpha end)
    if Feedback.outlineOpacity == nil then Feedback.outlineOpacity = ok end
end

function Feedback.step(cam, center, now)
    Feedback.stepMarks(cam, center, now)
    local ease = Util.ease
    local life, rise, size = flag("dmg_time", 1.1), flag("dmg_rise", 60), flag("dmg_size", 16)
    local used = 0
    for index = #Feedback.numbers, 1, -1 do
        local number = Feedback.numbers[index]
        local age = now - number.born
        local t = age / life
        if t >= 1 then
            table.remove(Feedback.numbers, index)
        else
            local point, front = Draw.project(cam, number.pos)
            if front then
                used = used + 1
                local text = Feedback.texts[used]
                if not text then
                    text = Draw.text(16, 9)
                    Feedback.texts[used] = text
                end
                local base = number.big and size * 1.4 or size
                local lift = ease.outQuint(math.min(t * 1.4, 1))
                local alpha = Util.envelope(t, 0.04, 0.35)
                text.Text = number.text
                text.Size = math.floor(base * Util.punch(age, number.big and 0.7 or 0.45, 0.22) + 0.5)
                text.Position = Vector2.new(point.X + number.dx * ease.outCubic(math.min(t * 1.2, 1)), point.Y - rise * lift)
                text.Color = Util.lerpColor(WHITE, number.color, math.clamp(age / 0.12, 0, 1))
                text.Transparency, text.Visible = alpha, true
                Feedback.outlineFade(text, alpha * 0.85)
            end
        end
    end
    for index = used + 1, #Feedback.texts do Feedback.texts[index].Visible = false end
end

local HitCham = { list = {}, cap = 12 }

function HitCham.victim(player)
    local record = Entities.byPlayer[player]
    if record and record.enemy == false then return nil end
    if record and type(record.hash) == "table" and record.rendered then return record.hash end
    local ok, hash = pcall(function()
        local entry = Game.mods.ReplicationInterface.getEntry(player)
        local object = entry and entry._thirdPersonObject
        return object and object:getCharacterHash()
    end)
    if ok and type(hash) == "table" then return hash end
    return nil
end

function HitCham.frameOf(part)
    local ok, frame = pcall(function() return part.CFrame end)
    if ok and typeof(frame) == "CFrame" then return frame end
    local okPosition, position = pcall(function() return part.Position end)
    if okPosition and typeof(position) == "Vector3" then return CFrame.new(position) end
    return nil
end

function HitCham.sizeOf(part, name)
    local ok, size = pcall(function() return part.Size end)
    if not (ok and typeof(size) == "Vector3") or math.min(size.X, size.Y, size.Z) < 0.05 then size = PART_SIZES[name] or Vector3.new(1, 1, 1) end
    return size
end

function HitCham.shape(rec, slot, round, grow, color, alpha, zindex)
    local class = round and Chams.roundClass() or "BoxHandleAdornment"
    local layer = { base = alpha, class = class }
    local props = { Adornee = slot.holder, AlwaysOnTop = rec.top, ZIndex = zindex, Color3 = color, Transparency = alpha, AdornCullingMode = Enum.AdornCullingMode.Never }
    if class == "BoxHandleAdornment" then
        layer.size = slot.size + Vector3.new(grow, grow, grow)
        props.Size = layer.size
    else
        local radius, height = Chams.headDimensions()
        if class == "SphereHandleAdornment" then radius = math.max(radius, height / 2) end
        layer.radius, layer.height = radius + grow / 2, height + grow
        props.Radius = layer.radius
        if class == "CylinderHandleAdornment" then props.Height, props.CFrame = layer.height, CFrame.new(Vector3.zero, Vector3.new(0, 90, 0)) end
    end
    layer.object = Tracers.make(rec, class, props, slot.holder)
    slot.layers[#slot.layers + 1] = layer
end

function HitCham.wire(rec, slot, color, alpha)
    local surface = 1 - (1 - alpha) * 0.15
    local layer = { base = alpha, class = "SelectionBox", surface = surface }
    layer.object = Tracers.make(rec, "SelectionBox", { Adornee = slot.holder, LineThickness = 0.04, Color3 = color, Transparency = alpha, SurfaceColor3 = color, SurfaceTransparency = surface }, slot.holder)
    slot.layers[#slot.layers + 1] = layer
end

function HitCham.curve(style, k)
    local ease = Util.ease
    if style == "Pop" then
        -- Swells out with an overshoot, fade holds then drops.
        return k ^ 1.6, 1 + 0.22 * ease.outBack(math.min(k * 2.5, 1))
    elseif style == "Pulse" then
        local wave = 0.5 - 0.5 * math.cos(k * math.pi * 6)
        return k + (1 - k) * 0.55 * wave * (1 - k), 1 + 0.05 * wave * (1 - k)
    end
    return ease.inOutSine(k), 1 + 0.04 * (1 - ease.outCubic(k))
end

function HitCham.paint(rec, fade, scale)
    fade, scale = math.floor(fade * 30 + 0.5) / 30, math.floor(scale * 60 + 0.5) / 60
    if fade == rec.fadeShown and scale == rec.scale then return end
    rec.fadeShown = fade
    local resize = scale ~= rec.scale
    for _, slot in ipairs(rec.slots) do
        for _, layer in ipairs(slot.layers) do
            local object = layer.object
            object.Transparency = layer.base + (1 - layer.base) * fade
            if layer.surface then object.SurfaceTransparency = layer.surface + (1 - layer.surface) * fade end
            if resize then
                if layer.size then
                    object.Size = layer.size * scale
                elseif layer.radius then
                    object.Radius = layer.radius * scale
                    if layer.class == "CylinderHandleAdornment" then object.Height = layer.height * scale end
                else
                    slot.holder.Size = slot.size * scale
                end
            end
        end
    end
    rec.scale = scale
end

function HitCham.follow(rec)
    for _, slot in ipairs(rec.slots) do
        local ok, alive = pcall(function() return slot.part.Parent ~= nil end)
        local frame = ok and alive and HitCham.frameOf(slot.part)
        if frame then slot.holder.CFrame = frame end
    end
end

function HitCham.onHit(player, position, partName)
    if player == nil or player == LocalPlayer or not flag("hit_cham_on", false) then return end
    local hash = HitCham.victim(player)
    local camera = propGet(Workspace, "CurrentCamera")
    if not (hash and camera) then return end
    local hitName = type(partName) == "string" and hash[partName] and partName or "Torso"
    local names = flag("hit_cham_part", false) and { hitName } or CHAM_PARTS
    local look = flag("hit_cham_look", "Solid")
    local color, alpha = flag("hit_cham_color", Color3.fromRGB(255, 70, 110)), Util.alpha("hit_cham_color", 0.35)
    local outline = flag("hit_cham_outline", false)
    local rec = {
        objects = {}, ticks = {}, slots = {}, emitters = 0, bright = 1, born = os.clock(), scale = 1, player = player,
        life = math.clamp(flag("hit_cham_time", 0.8), 0.1, 5), fade = flag("hit_cham_fade", "Linear"),
        follow = flag("hit_cham_follow", false), top = flag("hit_cham_top", true),
    }
    rec.span = rec.life
    local ok = Util.guard("hit chams", function()
        rec.root = Tracers.make(rec, "Part", Tracers.solid(CFrame.new()), camera)
        rec.holder = rec.root
        for _, name in ipairs(names) do
            local part = hash[name]
            local frame = part and HitCham.frameOf(part)
            if frame then
                local slot = { part = part, size = HitCham.sizeOf(part, name), layers = {} }
                slot.holder = Tracers.make(rec, "Part", Tracers.solid(frame, slot.size), rec.root)
                rec.slots[#rec.slots + 1] = slot
                if name == hitName then rec.hit = slot end
                local round = name == "Head"
                if look == "Wireframe" then
                    HitCham.wire(rec, slot, color, alpha)
                elseif look == "Glow" then
                    HitCham.shape(rec, slot, round, 0, Util.lerpColor(color, WHITE, 0.35), alpha * 0.6, 3)
                    HitCham.shape(rec, slot, round, 0.35, color, 0.75 + 0.25 * alpha, 1)
                else
                    HitCham.shape(rec, slot, round, 0, color, alpha, 3)
                end
                if outline then HitCham.shape(rec, slot, round, 0.14, flag("hit_cham_outline_color", WHITE), Util.alpha("hit_cham_outline_color", 0.4), 2) end
            end
        end
    end)
    if not ok or #rec.slots == 0 then
        Tracers.dropFx(rec)
        return
    end
    local cap = math.clamp(math.floor(flag("hit_cham_max", HitCham.cap)), 1, HitCham.cap)
    while #HitCham.list >= cap do Tracers.dropFx(table.remove(HitCham.list, 1)) end
    HitCham.list[#HitCham.list + 1] = rec
end

function HitCham.step(now)
    if #HitCham.list == 0 then return end
    if not flag("hit_cham_on", false) then return HitCham.clear() end
    for index = #HitCham.list, 1, -1 do
        local rec = HitCham.list[index]
        local age = now - rec.born
        if age >= rec.span then
            Tracers.dropFx(rec)
            table.remove(HitCham.list, index)
        else
            if rec.follow then HitCham.follow(rec) end
            HitCham.paint(rec, HitCham.curve(rec.fade, math.clamp(age / rec.life, 0, 1)))
            Impacts.run(rec, age)
        end
    end
end

function HitCham.clear()
    for _, rec in ipairs(HitCham.list) do Tracers.dropFx(rec) end
    HitCham.list = {}
end

Util.onUnload(HitCham.clear)

local HitFx = {
    list = {}, cap = 16, build = {},
    names = { "Sparks", "Shards", "Glow burst", "Electric", "Hearts", "Smoke", "Blood mist", "Crit star", "Shockring", "Pixel burst", "Feathers", "Confetti pop", "Damage flash", "Spark fountain" },
    legacy = { "Sparks", "Shards", "Glow burst", "Electric", "Hearts", "Smoke" },
}

if not table.find(HitFx.names, "Ripple") then table.insert(HitFx.names, (table.find(HitFx.names, "Shockring") or #HitFx.names) + 1, "Ripple") end

function HitFx.emit(rec, ctx, count, props)
    local life = props.Lifetime
    if life then props.Lifetime = NumberRange.new(life.Min * ctx.time, life.Max * ctx.time) end
    local emitter = Tracers.emitter(rec, rec.holder, props)
    Tracers.burst(emitter, count * ctx.amount)
    return emitter
end

function HitFx.repeats(rec, ctx, emitter, count, times, every)
    local fired = 1
    rec.ticks[#rec.ticks + 1] = function(age)
        while fired < times and age >= fired * every do
            fired = fired + 1
            Tracers.burst(emitter, count * ctx.amount)
        end
        return fired >= times
    end
end

HitFx.build.Shards = function(rec, ctx)
    local s = ctx.size
    HitFx.emit(rec, ctx, 10, {
        Texture = Impacts.shard, Lifetime = NumberRange.new(0.4, 0.8), Speed = NumberRange.new(5 * s, 12 * s), Acceleration = Vector3.new(0, -40, 0),
        RotSpeed = NumberRange.new(-300, 300), Size = Tracers.curve(0, 0.3 * s, 1, 0.1 * s), Color = ColorSequence.new(Util.lerpColor(ctx.color, WHITE, 0.4), ctx.color),
    })
    return 0.9
end

HitFx.build.Electric = function(rec, ctx)
    local s = ctx.size
    local emitter = HitFx.emit(rec, ctx, 3, {
        Texture = Impacts.bolt, Lifetime = NumberRange.new(0.08, 0.18), Speed = NumberRange.new(0, 0), Size = Tracers.curve(0, 1.2 * s, 1, 0.6 * s),
        Color = ColorSequence.new(WHITE, ctx.color),
    })
    HitFx.repeats(rec, ctx, emitter, 3, 5, 0.06)
    return 0.5
end

HitFx.build.Hearts = function(rec, ctx)
    local s = ctx.size
    HitFx.emit(rec, ctx, 6, {
        Texture = Impacts.heart, Lifetime = NumberRange.new(0.8, 1.4), Speed = NumberRange.new(2 * s, 4 * s), Drag = 1, Acceleration = Vector3.new(0, 3, 0),
        Rotation = NumberRange.new(-20, 20), Size = Tracers.curve(0, 0.35 * s, 0.5, 0.5 * s, 1, 0), Color = ColorSequence.new(Util.lerpColor(ctx.color, Color3.fromRGB(255, 90, 150), 0.5)),
    })
    return 1.5
end

HitFx.build.Smoke = function(rec, ctx)
    local s = ctx.size
    HitFx.emit(rec, ctx, 5, {
        Texture = SMOKE, LightEmission = 0.1, LightInfluence = 0.8, Lifetime = NumberRange.new(0.8, 1.4), Speed = NumberRange.new(1 * s, 2.5 * s), Drag = 1,
        RotSpeed = NumberRange.new(-30, 30), Size = Tracers.curve(0, 0.6 * s, 1, 2.2 * s), Transparency = Tracers.curve(0, math.max(0.4, ctx.alpha), 1, 1),
        Color = ColorSequence.new(Util.lerpColor(ctx.color, WHITE, 0.6)),
    })
    return 1.5
end

HitFx.build["Blood mist"] = function(rec, ctx)
    local s = ctx.size
    local blood = Util.lerpColor(Color3.fromRGB(170, 20, 30), ctx.color, 0.25)
    HitFx.emit(rec, ctx, 6, {
        Texture = SMOKE, LightEmission = 0, LightInfluence = 1, Lifetime = NumberRange.new(0.5, 0.9), Speed = NumberRange.new(1 * s, 3 * s), Drag = 3,
        RotSpeed = NumberRange.new(-40, 40), Size = Tracers.curve(0, 0.5 * s, 1, 2.4 * s), Transparency = Tracers.curve(0, math.max(0.35, ctx.alpha), 1, 1),
        Color = ColorSequence.new(blood, Util.lerpColor(blood, BLACK, 0.4)),
    })
    HitFx.emit(rec, ctx, 14, {
        LightEmission = 0, LightInfluence = 1, Lifetime = NumberRange.new(0.4, 0.8), Speed = NumberRange.new(4 * s, 9 * s), Drag = 1, Acceleration = Vector3.new(0, -45, 0),
        Size = Tracers.curve(0, 0.12 * s, 1, 0.06 * s), Color = ColorSequence.new(blood),
    })
    return 1
end

HitFx.build["Pixel burst"] = function(rec, ctx)
    local s, a = ctx.size, ctx.alpha
    local pieces = {}
    for index = 1, 10 do
        local direction = Vector3.new(math.random() - 0.5, math.random() * 0.8 - 0.1, math.random() - 0.5)
        direction = direction.Magnitude > 1e-3 and direction.Unit or Vector3.new(0, 1, 0)
        local size = (0.1 + math.random() * 0.08) * s
        local shade = index % 2 == 0 and Util.lerpColor(ctx.color, WHITE, 0.45) or ctx.color
        pieces[index] = { object = Impacts.adorn(rec, "BoxHandleAdornment", { Size = Vector3.new(size, size, size), Color3 = shade, Transparency = a, AlwaysOnTop = true, ZIndex = 2 }), v = direction * ((6 + math.random() * 6) * s) }
    end
    local life = 0.7 * ctx.time
    rec.ticks[#rec.ticks + 1] = function(age)
        local k = math.clamp(age / life, 0, 1)
        for _, piece in ipairs(pieces) do
            local v = piece.v
            piece.object.CFrame = CFrame.new(v.X * age, v.Y * age - 14 * age * age, v.Z * age)
            piece.object.Transparency = a + (1 - a) * k * k
        end
        return k >= 1
    end
    return life
end

HitFx.build.Feathers = function(rec, ctx)
    local s = ctx.size
    HitFx.emit(rec, ctx, 8, {
        Texture = Impacts.shard, LightEmission = 0.2, LightInfluence = 0.8, Lifetime = NumberRange.new(1, 1.8), Speed = NumberRange.new(3 * s, 6 * s), Drag = 3,
        Acceleration = Vector3.new(0, -2, 0), RotSpeed = NumberRange.new(-120, 120), Size = Tracers.curve(0, 0.35 * s, 1, 0.25 * s), Transparency = Tracers.curve(0, ctx.alpha, 0.7, ctx.alpha, 1, 1),
        Color = ColorSequence.new(Util.lerpColor(ctx.color, WHITE, 0.75)),
    })
    return 1.8
end

HitFx.build["Confetti pop"] = function(rec, ctx)
    local s = ctx.size
    local hue = Color3.toHSV(ctx.color)
    for index = 0, 3 do
        HitFx.emit(rec, ctx, 7, {
            Texture = Impacts.shard, EmissionDirection = Enum.NormalId.Top, SpreadAngle = Vector2.new(50, 50), Lifetime = NumberRange.new(0.8, 1.4),
            Speed = NumberRange.new(8 * s, 16 * s), Drag = 2, Acceleration = Vector3.new(0, -25, 0), RotSpeed = NumberRange.new(-400, 400),
            Size = Tracers.curve(0, 0.18 * s, 1, 0.14 * s), Color = ColorSequence.new(Color3.fromHSV((hue + index * 0.25) % 1, 0.75, 1)),
        })
    end
    return 1.4
end

HitFx.build["Spark fountain"] = function(rec, ctx)
    local s = ctx.size
    local emitter = HitFx.emit(rec, ctx, 6, {
        Orientation = Enum.ParticleOrientation.VelocityParallel, EmissionDirection = Enum.NormalId.Top, SpreadAngle = Vector2.new(18, 18),
        Lifetime = NumberRange.new(0.4, 0.8), Speed = NumberRange.new(14 * s, 22 * s), Acceleration = Vector3.new(0, -50, 0),
        Size = Tracers.curve(0, 0.14 * s, 1, 0), Color = ColorSequence.new(WHITE, ctx.color),
    })
    HitFx.repeats(rec, ctx, emitter, 6, 8, 0.05)
    return 1.2
end

HitFx.build.Sparks = function(rec, ctx)
    local s = ctx.size
    local hot = Util.lerpColor(ctx.color, WHITE, 0.55)
    HitFx.emit(rec, ctx, 1, {
        Texture = Impacts.flare, Lifetime = NumberRange.new(0.09, 0.12), Speed = NumberRange.new(0, 0),
        Size = Tracers.curve(0, 0.6 * s, 0.25, 1.3 * s, 1, 0), Transparency = Tracers.curve(0, 0.1, 1, 1), Color = ColorSequence.new(WHITE, ctx.color),
    })
    HitFx.emit(rec, ctx, 16, {
        Orientation = Enum.ParticleOrientation.VelocityParallel, Lifetime = NumberRange.new(0.18, 0.42), Speed = NumberRange.new(10 * s, 22 * s), Drag = 5,
        Acceleration = Vector3.new(0, -35, 0), Size = Tracers.curve(0, 0.12 * s, 0.2, 0.09 * s, 1, 0), Transparency = Tracers.curve(0, 0, 0.6, 0.1, 1, 1),
        Color = ColorSequence.new({ ColorSequenceKeypoint.new(0, WHITE), ColorSequenceKeypoint.new(0.35, hot), ColorSequenceKeypoint.new(1, ctx.color) }),
    })
    HitFx.emit(rec, ctx, 5, {
        Lifetime = NumberRange.new(0.4, 0.7), Speed = NumberRange.new(2 * s, 5 * s), Drag = 3, Acceleration = Vector3.new(0, -6, 0),
        Size = Tracers.curve(0, 0.08 * s, 1, 0), Transparency = Tracers.curve(0, 0.2, 1, 1), Color = ColorSequence.new(hot, ctx.color),
    })
    return 0.7
end

HitFx.build["Glow burst"] = function(rec, ctx)
    local s = ctx.size
    local a = math.max(0.15, ctx.alpha)
    -- Fast white core over a slower, wider colour halo.
    HitFx.emit(rec, ctx, 1, {
        Texture = Impacts.flare, Lifetime = NumberRange.new(0.12, 0.14), Speed = NumberRange.new(0, 0),
        Size = Tracers.curve(0, 0.4 * s, 0.2, 1.6 * s, 1, 0.2 * s), Transparency = Tracers.curve(0, 0, 1, 1), Color = ColorSequence.new(WHITE),
    })
    HitFx.emit(rec, ctx, 1, {
        Texture = Impacts.flare, Lifetime = NumberRange.new(0.32, 0.38), Speed = NumberRange.new(0, 0), Rotation = NumberRange.new(0, 360),
        Size = Tracers.curve(0, 0.8 * s, 0.15, 3 * s, 0.5, 3.4 * s, 1, 3.6 * s), Transparency = Tracers.curve(0, a, 0.3, a + 0.15, 1, 1),
        Color = ColorSequence.new(Util.lerpColor(ctx.color, WHITE, 0.3), ctx.color),
    })
    return 0.45
end

HitFx.build["Crit star"] = function(rec, ctx)
    local s = ctx.size
    local gold = Util.lerpColor(ctx.color, Color3.fromRGB(255, 215, 80), 0.5)
    for _, turn in ipairs({ 0, 45 }) do
        HitFx.emit(rec, ctx, 1, {
            Texture = Impacts.flare, Lifetime = NumberRange.new(0.34, 0.38), Speed = NumberRange.new(0, 0), Rotation = NumberRange.new(turn, turn), RotSpeed = NumberRange.new(120, 120),
            Size = Tracers.curve(0, 0.3 * s, 0.12, 3.4 * s, 0.4, 2.6 * s, 1, 0), Transparency = Tracers.curve(0, math.max(0.05, ctx.alpha), 0.5, 0.3, 1, 1),
            Color = ColorSequence.new(WHITE, gold),
        })
    end
    HitFx.emit(rec, ctx, 10, {
        Orientation = Enum.ParticleOrientation.VelocityParallel, Lifetime = NumberRange.new(0.15, 0.32), Speed = NumberRange.new(16 * s, 26 * s), Drag = 6,
        Size = Tracers.curve(0, 0.18 * s, 1, 0), Transparency = Tracers.curve(0, 0, 0.7, 0.2, 1, 1), Color = ColorSequence.new(WHITE, gold),
    })
    return 0.5
end

-- Camera-facing soft ring textures instead of hard-edged cylinder adornments.
HitFx.build.Shockring = function(rec, ctx)
    local s, a = ctx.size, math.max(0.05, ctx.alpha)
    HitFx.emit(rec, ctx, 1, {
        Texture = Impacts.ring, Lifetime = NumberRange.new(0.32, 0.36), Speed = NumberRange.new(0, 0), Rotation = NumberRange.new(0, 0),
        Size = Tracers.curve(0, 0.3 * s, 0.25, 2.4 * s, 0.6, 3.3 * s, 1, 3.6 * s), Transparency = Tracers.curve(0, a, 0.4, a + 0.2, 1, 1), Color = ColorSequence.new(ctx.color),
    })
    HitFx.emit(rec, ctx, 1, {
        Texture = Impacts.ring, Lifetime = NumberRange.new(0.22, 0.25), Speed = NumberRange.new(0, 0), Rotation = NumberRange.new(0, 0),
        Size = Tracers.curve(0, 0.2 * s, 0.3, 1.5 * s, 1, 2 * s), Transparency = Tracers.curve(0, 0, 1, 1), Color = ColorSequence.new(Util.lerpColor(ctx.color, WHITE, 0.6)),
    })
    HitFx.emit(rec, ctx, 1, {
        Texture = Impacts.flare, Lifetime = NumberRange.new(0.1, 0.12), Speed = NumberRange.new(0, 0),
        Size = Tracers.curve(0, 0.6 * s, 1, 1.2 * s), Transparency = Tracers.curve(0, 0.2, 1, 1), Color = ColorSequence.new(WHITE, ctx.color),
    })
    return 0.45
end

HitFx.build.Ripple = function(rec, ctx)
    local s, a = ctx.size, math.max(0.1, ctx.alpha)
    local emitter = HitFx.emit(rec, ctx, 1, {
        Texture = Impacts.ring, Lifetime = NumberRange.new(0.45, 0.5), Speed = NumberRange.new(0, 0), Rotation = NumberRange.new(0, 0),
        Size = Tracers.curve(0, 0.2 * s, 0.5, 2.2 * s, 1, 2.8 * s), Transparency = Tracers.curve(0, a, 0.5, a + 0.25, 1, 1),
        Color = ColorSequence.new(Util.lerpColor(ctx.color, WHITE, 0.35), ctx.color),
    })
    HitFx.repeats(rec, ctx, emitter, 1, 3, 0.09)
    HitFx.emit(rec, ctx, 1, {
        Texture = Impacts.flare, Lifetime = NumberRange.new(0.25, 0.3), Speed = NumberRange.new(0, 0),
        Size = Tracers.curve(0, 1.4 * s, 1, 0.3 * s), Transparency = Tracers.curve(0, 0.45, 1, 1), Color = ColorSequence.new(ctx.color),
    })
    return 0.75
end

-- Tinted, softly growing body flash instead of an opaque white box that snaps off.
HitFx.build["Damage flash"] = function(rec, ctx)
    local flashes = {}
    local tint = Util.lerpColor(ctx.color, WHITE, 0.55)
    for _, name in ipairs(CHAM_PARTS) do
        local part = ctx.hash[name]
        local frame = part and HitCham.frameOf(part)
        if frame then
            local size = HitCham.sizeOf(part, name)
            local holder = Tracers.make(rec, "Part", Tracers.solid(frame, size))
            local box = Impacts.adorn(rec, "BoxHandleAdornment", { Adornee = holder, Size = size, Color3 = tint, Transparency = 0.35, AlwaysOnTop = true, ZIndex = 4 }, holder)
            flashes[#flashes + 1] = { part = part, holder = holder, box = box, size = size }
        end
    end
    local life = 0.32 * ctx.time
    rec.ticks[#rec.ticks + 1] = function(age)
        local k = math.clamp(age / life, 0, 1)
        local eased = Util.ease.outCubic(k)
        local grow = 0.04 + 0.16 * eased
        local color = Util.lerpColor(tint, ctx.color, eased)
        for _, flash in ipairs(flashes) do
            local frame = HitCham.frameOf(flash.part)
            if frame then flash.holder.CFrame = frame end
            flash.box.Size = flash.size + Vector3.new(grow, grow, grow)
            flash.box.Color3 = color
            flash.box.Transparency = 0.35 + 0.65 * Util.ease.inCubic(k)
        end
        return k >= 1
    end
    return life
end

function HitFx.onHit(player, position, partName)
    if player == nil or player == LocalPlayer or not flag("hit_fx_on", false) then return end
    local head = partName == "Head"
    if flag("hit_fx_head", false) and not head then return end
    local chosen, names = Util.set("hit_fx_list", { "Sparks", "Glow burst" }), {}
    for _, name in ipairs(HitFx.names) do
        if chosen[name] then names[#names + 1] = name end
    end
    if #names == 0 then return end
    local hash = HitCham.victim(player)
    local camera = propGet(Workspace, "CurrentCamera")
    if not (hash and camera) then return end
    local hitName = type(partName) == "string" and hash[partName] and partName or "Torso"
    local centre = flag("hit_fx_at", "Hit point") == "Body centre"
    local anchor = centre and (hash.Torso or hash[hitName]) or hash[hitName]
    local frame = anchor and HitCham.frameOf(anchor)
    local spot = (not centre and typeof(position) == "Vector3") and position or (frame and frame.Position)
    if not spot then return end
    local ctx = {
        color = flag("hit_fx_color", Color3.fromRGB(255, 120, 80)), alpha = Util.alpha("hit_fx_color", 0), size = math.clamp(flag("hit_fx_size", 1), 0.25, 3),
        amount = math.clamp(flag("hit_fx_amount", 1), 0.25, 3), time = math.clamp(flag("hit_fx_time", 1), 0.3, 2.5), hash = hash, camera = camera, pos = spot, head = head,
    }
    local now = os.clock()
    local cap = math.clamp(math.floor(flag("hit_fx_max", 12)), 1, HitFx.cap)
    while #HitFx.list > cap do Tracers.dropFx(table.remove(HitFx.list, 1)) end
    if #HitFx.list == cap and not Tracers.settled(HitFx.list[1], now) then return end
    local rec = { objects = {}, ticks = {}, emitters = 0, bright = 1, born = now, life = 0, sizeScale = Tracers.distScale(spot) }
    local ok = Util.guard("hit fx", function()
        rec.holder = Tracers.make(rec, "Part", Tracers.solid(CFrame.new(spot)), camera)
        for _, name in ipairs(names) do
            rec.life = math.max(rec.life, (HitFx.build[name](rec, ctx) or 1) * ctx.time)
        end
    end)
    if not ok then
        Tracers.dropFx(rec)
        return
    end
    while #HitFx.list >= cap do Tracers.dropFx(table.remove(HitFx.list, 1)) end
    HitFx.list[#HitFx.list + 1] = rec
end

function HitFx.migrate()
    HitFx.pending = false
    local old = Util.set("hit_cham_fx", {})
    if next(old) == nil then return end
    if not flag("hit_fx_on", false) and Options.hit_fx_list and Toggles.hit_fx_on then
        local list = {}
        for _, name in ipairs(HitFx.legacy) do
            if old[name] then list[name] = true end
        end
        Options.hit_fx_list:SetValue(list)
        if Options.hit_fx_amount then Options.hit_fx_amount:SetValue(math.clamp(flag("hit_cham_fx_amount", 1), 0.25, 3)) end
        if Options.hit_fx_color then pcall(Options.hit_fx_color.SetValueRGB, Options.hit_fx_color, flag("hit_cham_color", Color3.fromRGB(255, 70, 110)), 0) end
        Toggles.hit_fx_on:SetValue(flag("hit_cham_on", false))
    end
    Options.hit_cham_fx:SetValue({})
end

function HitFx.step(now)
    if HitFx.pending then HitFx.migrate() end
    if #HitFx.list == 0 then return end
    if not flag("hit_fx_on", false) then return HitFx.clear() end
    for index = #HitFx.list, 1, -1 do
        local rec = HitFx.list[index]
        local age = now - rec.born
        if age >= rec.life and Tracers.settled(rec, now) then
            Tracers.dropFx(rec)
            table.remove(HitFx.list, index)
        else
            Impacts.run(rec, age)
        end
    end
end

function HitFx.clear()
    for _, rec in ipairs(HitFx.list) do Tracers.dropFx(rec) end
    HitFx.list = {}
end

Util.onUnload(HitFx.clear)

function Game.onBulletHit(player, position, partName)
    Feedback.noteHit(position, os.clock())
    if flag("hit_cham_on", false) or flag("hit_fx_on", false) then Feedback.deferHit(Game.buildHit, player, position, partName) end
end

function Game.buildHit(player, position, partName)
    Util.guard("hit chams", HitCham.onHit, player, position, partName)
    Util.guard("hit fx", HitFx.onHit, player, position, partName)
end

local Legit = { target = nil, record = nil, part = nil, switchAt = 0, reactUntil = 0, moved = false, radius = 0, zoom = 1, L = {}, pressAt = -1e9, snapTime = 0.12, last = {} }
local GROUPS = { Head = { "Head" }, Torso = { "Torso" }, Arms = { "Left Arm", "Right Arm" }, Legs = { "Left Leg", "Right Leg" } }
local GROUP_ORDER = { "Head", "Torso", "Arms", "Legs" }

Legit.circle = Draw.new("Circle", { Thickness = 1, NumSides = 64, Filled = false, Visible = false, ZIndex = 5 })
Legit.circleFill = Draw.new("Circle", { NumSides = 64, Filled = true, Visible = false, ZIndex = 4 })
Legit.snapline = Draw.new("Line", { Thickness = 1, Visible = false, ZIndex = 6 })

local INSET = 0.8
local POINT_OFFSETS = {
    Head = { { 0, 0, 0 }, { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 }, { 0, 0, -1 } },
    Torso = { { 0, 0, 0 }, { 1, 1, 0 }, { -1, 1, 0 }, { 1, -1, 0 }, { -1, -1, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 1, 0, 0 }, { -1, 0, 0 } },
    Limb = { { 0, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 } },
}

local Aim = { opts = {} }
local Silent = { tickets = {}, rollAt = -1, pass = true, opts = {}, dots = {}, radius = 0, zoom = 1 }

function Aim.depth(weapon, safety)
    local depth = Game.stat(weapon, "penetrationdepth")
    if type(depth) == "number" and depth > 0 then return depth * safety end
    return nil
end

function Aim.velocity(record)
    return record.vel or record.velocity
end

function Aim.intercept(origin, position, velocity, speed, weapon)
    local bulletAccel = Game.stat(weapon, "bulletaccel")
    if type(bulletAccel) ~= "number" then bulletAccel = 0 end
    local time = (position - origin).Magnitude / speed
    local hit, aim, direction = position, position, nil
    for _ = 1, 8 do
        hit = position + velocity * time
        local accel = Game.accel
        if direction and bulletAccel ~= 0 then accel = accel + direction * bulletAccel end
        aim = hit - accel * (0.5 * time * time)
        local vector = aim - origin
        local length = vector.Magnitude
        if length < 1e-3 then break end
        direction = vector / length
        time = length / speed
    end
    return hit, aim, time
end

function Aim.rotate(vector, from, to)
    local axis = from:Cross(to)
    local sin, cos = axis.Magnitude, from:Dot(to)
    if sin < 1e-6 then return cos > 0 and vector or to end
    local k = axis / sin
    return (vector * cos + k:Cross(vector) * sin + k * (k:Dot(vector) * (1 - cos))).Unit
end

function Aim.offsets(name)
    if name == "Head" or name == "Torso" then return POINT_OFFSETS[name] end
    return POINT_OFFSETS.Limb
end

function Aim.gather(record, cam, center, radius, opts)
    if radius then
        local point, front, depth = Draw.project(cam, record.torso.Position)
        if not front then return nil end
        local pixels = (cam.ViewportSize.Y / 2) / math.tan(math.rad(cam.FieldOfView) / 2)
        if (point - center).Magnitude > radius + 4 * pixels / math.max(depth, 1) then return nil end
    end
    local list = {}
    local count = opts.multi and opts.max or 1
    for _, group in ipairs(GROUP_ORDER) do
        if opts.parts[group] then
            local penalty = (opts.choice ~= "Closest" and group ~= opts.choice) and 1e5 or 0
            for _, name in ipairs(GROUPS[group]) do
                local part = record.hash[name]
                if part and part.Parent then
                    local offsets = Aim.offsets(name)
                    local half = PART_SIZES[name] * (0.5 * (opts.scale or 1) * INSET)
                    for index = 1, math.min(count, #offsets) do
                        local offset = offsets[index]
                        local position = part.Position
                        if index > 1 then
                            position = part.CFrame:PointToWorldSpace(Vector3.new(offset[1] * half.X, offset[2] * half.Y, offset[3] * half.Z))
                        end
                        local point, front = Draw.project(cam, position)
                        local screen = front and (point - center).Magnitude or 1e5
                        if (radius == nil and front) or screen <= (radius or 0) then
                            list[#list + 1] = { pos = position, screen = screen, group = group, part = part, index = index, key = screen + penalty + index * 0.001 }
                        end
                    end
                end
            end
        end
    end
    return list
end

local function byKey(a, b) return a.key < b.key end

function Aim.cell(v)
    return string.format("%d,%d,%d", math.floor(v.X * 10 + 0.5), math.floor(v.Y * 10 + 0.5), math.floor(v.Z * 10 + 0.5))
end

function Aim.trace(record, cand, eye, origin, depth)
    local memo = record.aimVis
    if not memo or memo.frame ~= Game.frame then
        memo = { frame = Game.frame }
        record.aimVis = memo
    end
    local key = Aim.cell(cand.pos) .. "|" .. Aim.cell(eye)
    if depth then key = key .. "|" .. Aim.cell(origin) .. "|" .. depth end
    local entry = memo[key]
    if entry then return true, entry.thickness, entry.walls end
    if Visible.budget <= 0 then return false end
    Visible.budget = Visible.budget - 1
    local thickness, walls = Visible.trace(eye, cand.pos)
    if not thickness and depth then
        thickness, walls = Visible.trace(origin, cand.pos, depth)
        if thickness then walls = math.max(walls, 1) end
    end
    memo[key] = { thickness = thickness, walls = walls }
    return true, thickness, walls
end

function Aim.remember(record, cand)
    local last = record.aimLast or {}
    record.aimLast = last
    last.at, last.part, last.mode, last.thickness = os.clock(), cand and cand.part, cand and cand.mode, cand and cand.thickness
    return cand
end

function Aim.recall(record, list)
    local last = record.aimLast
    if not (last and last.mode and os.clock() - last.at <= 0.1) then return nil end
    for _, cand in ipairs(list) do
        if cand.part == last.part then
            cand.mode, cand.thickness = last.mode, last.thickness
            return cand
        end
    end
    return nil
end

function Aim.select(record, cam, origin, center, radius, opts)
    local list = Aim.gather(record, cam, center, radius, opts)
    if not list or #list == 0 then return nil end
    table.sort(list, byKey)
    if not opts.visible then
        list[1].mode = "open"
        return list[1]
    end
    local eye = opts.eye or origin
    local fallback
    for _, cand in ipairs(list) do
        local known, thickness, walls = Aim.trace(record, cand, eye, origin, opts.depth)
        if not known then return fallback or Aim.recall(record, list) end
        if thickness then
            cand.thickness = thickness
            if walls == 0 then
                cand.mode = "visible"
                return Aim.remember(record, cand)
            end
            if not fallback then
                cand.mode = "pen"
                fallback = cand
            end
        end
    end
    return Aim.remember(record, fallback)
end

function Silent.acquire(origin, weapon)
    local cam = Game.camera()
    if not cam then return nil end
    local temporary = Stretch.base == nil
    if temporary then Stretch.apply(cam) end
    local ok, record, cand = pcall(Silent.select, cam, origin, weapon)
    if temporary then Stretch.restore(cam) end
    if not ok then Util.note("silentacq", "acquire:", record); return nil end
    return record, cand
end

function Silent.select(cam, origin, weapon)
    local L = Legit.L
    Visible.budget = 48
    local opts = Silent.opts
    opts.eye = Game.eye(cam).Position
    opts.visible, opts.parts, opts.choice = L.silentVisible, L.silentParts, L.silentChoice
    opts.multi, opts.scale, opts.max = L.silentMulti, L.silentMultiScale, L.silentMultiMax
    opts.depth = L.silentWallbang and Aim.depth(weapon, L.silentSafety) or nil
    local center = Silent.fovCenter(cam.ViewportSize / 2)
    local bestRecord, bestCand
    for _, record in ipairs(Entities.list) do
        if record.rendered and (record.enemy or not L.silentTeam) and (record.torso.Position - origin).Magnitude <= L.silentDist then
            local cand = Aim.select(record, cam, origin, center, Silent.radius, opts)
            if cand and (not bestCand or cand.screen < bestCand.screen) then bestRecord, bestCand = record, cand end
        end
    end
    return bestRecord, bestCand
end

function Silent.rewrite(info)
    local L = Legit.L
    local extra = type(info) == "table" and info.extra
    if type(extra) ~= "table" or extra.firearmObject == nil or extra.bulletTicket == nil then return end
    if not (L.silent and Game.ready) or Util.menuOpen() then return end
    local velocity, origin = info.velocity, info.position
    if typeof(velocity) ~= "Vector3" or typeof(origin) ~= "Vector3" then return end
    local now = os.clock()
    if now - Silent.rollAt > 0.05 then
        Silent.rollAt = now
        Silent.pass = math.random() * 100 < L.silentChance
    end
    if not Silent.pass then return end
    local speed = velocity.Magnitude
    if speed < 1 then return end
    local weapon = extra.firearmObject
    local record, cand = Silent.acquire(origin, weapon)
    if not record then return end
    Silent.shot = { record = record, cand = cand, at = now }
    local aim, time = cand.pos, (cand.pos - origin).Magnitude / speed
    if L.silentPred then
        local _
        _, aim, time = Aim.intercept(origin, cand.pos, Aim.velocity(record), speed, weapon)
    end
    local settings = Game.mods.PublicSettings
    if time > (settings and settings.bulletLifeTime or 2) then return end
    local vector = aim - origin
    if vector.Magnitude < 0.01 then return end
    local direction, old = vector.Unit, velocity / speed
    local reference
    local okFrame, frame = pcall(weapon.getBarrelCFrame, weapon)
    if okFrame and typeof(frame) == "CFrame" then reference = frame.LookVector end
    if reference and (old - reference).Magnitude < 0.6 then direction = Aim.rotate(old, reference, direction) end
    info.velocity = direction * speed
    local bulletAccel = Game.stat(weapon, "bulletaccel")
    if type(bulletAccel) == "number" and bulletAccel ~= 0 and typeof(info.acceleration) == "Vector3" then
        info.acceleration = info.acceleration + (direction - old) * bulletAccel
    end
    Silent.tickets[extra.bulletTicket] = { dir = direction, at = now }
end

function Silent.patch(packet)
    local tickets = Silent.tickets
    if next(tickets) == nil or type(packet) ~= "table" or type(packet.bullets) ~= "table" then return end
    for _, bullet in ipairs(packet.bullets) do
        local entry = tickets[bullet[2]]
        if entry then
            bullet[1] = entry.dir
            tickets[bullet[2]] = nil
        end
    end
    local now = os.clock()
    for ticket, entry in pairs(tickets) do
        if now - entry.at > 5 then tickets[ticket] = nil end
    end
end
Game.onNewBullets = Silent.patch

function Silent.hook()
    if Silent.hooked or not Game.mods.BulletInterface then return end
    Silent.hooked = Util.hook(Game.mods.BulletInterface, "newBullet", function(original)
        return function(info, ...)
            if Legit.L.silent then pcall(Silent.rewrite, info) end
            return original(info, ...)
        end
    end)
end

-- without the send hook the newbullets packet is not patched and flaguser reports go out unfiltered.
-- Until the core has loaded the hook is only not ready yet (L.silent stays gated on it), so only a loaded core
-- without the hook forces the toggle off; deferred, because the library fires Changed(true) after this callback.
function Silent.requireHook(value)
    if not value or Game.hooked.network or not Game.ready then return end
    task.defer(function()
        if Game.hooked.network or not Game.ready or flag("legit_silent", false) ~= true then return end
        if Toggles.legit_silent then Toggles.legit_silent:SetValue(false) end
        UI.notify("Silent aim needs the NetworkClient send hook (flaguser filter) and stays off; try Reload core", 6, "warn")
    end)
end

Silent.ring = Draw.new("Circle", { Thickness = 1, NumSides = 64, Filled = false, Visible = false, ZIndex = 5 })
Silent.ringFill = Draw.new("Circle", { NumSides = 64, Filled = true, Visible = false, ZIndex = 4 })

function Silent.fovCenter(screen)
    local L = Legit.L
    return L.silentFovBarrel and Barrel.center(L.silentFovAttach, screen) or screen
end

function Silent.step(dt, cam, weapon, screen)
    local L = Legit.L
    if L.silent then Silent.hook() end
    local center = Silent.fovCenter(screen)
    Legit.scaleRadius(Silent, dt, weapon, cam, L.silentFov, L.silentFovDynamic, L.silentFovZoom, L.silentFovSpeed)
    local shot = Silent.shot
    local locked = shot and os.clock() - shot.at < 0.35
    Legit.paintFov(Silent.ring, Silent.ringFill, center, Silent.radius, L.silent and L.silentFovDraw, locked, "legit_silent_fov", Color3.fromRGB(255, 200, 80))
    local shown = 0
    if L.silent and L.silentShowPoints and shot and os.clock() - shot.at < 1.5 and shot.record.rendered then
        for _, point in ipairs(Aim.gather(shot.record, cam, center, nil, Silent.opts) or {}) do
            if shown >= 27 then break end
            shown = shown + 1
            local dot = Silent.dots[shown]
            if not dot then
                dot = Draw.new("Circle", { NumSides = 10, Radius = 2, Filled = true, ZIndex = 23, Visible = false })
                Silent.dots[shown] = dot
            end
            dot.Position = Draw.project(cam, point.pos)
            dot.Color = point.pos == shot.cand.pos and L.silentPointColor or WHITE
            dot.Visible = true
        end
    end
    for index = shown + 1, #Silent.dots do Silent.dots[index].Visible = false end
end

function Legit.read()
    local L = Legit.L
    L.aim = flag("legit_aim", false)
    L.visible, L.ads, L.shooting = flag("legit_visible", true), flag("legit_ads", false), flag("legit_shooting", false)
    L.smooth, L.speed = flag("legit_smooth", 12), flag("legit_speed", 420)
    L.maxdist, L.deadzone = flag("legit_dist", 600), flag("legit_deadzone", 2)
    L.parts = Util.set("legit_parts", { Head = true, Torso = true })
    L.choice, L.targetBy = flag("legit_priority", "Closest"), flag("legit_target_by", "Crosshair")
    L.sticky, L.switch, L.react = flag("legit_sticky", true), flag("legit_switch", 120), flag("legit_react", 60)
    L.drop, L.move = flag("legit_drop", true), flag("legit_move", true)
    L.strength, L.maxLead = flag("legit_strength", 1), flag("legit_maxlead", 14)
    L.noise, L.noiseSpeed = flag("legit_noise", 0.25), flag("legit_noise_speed", 1.4)
    L.fovRadius, L.fovDynamic = flag("legit_fov", 120), flag("legit_fov_dynamic", false)
    L.fovZoom, L.fovSpeed = flag("legit_fov_zoom", 1), flag("legit_fov_speed", 10)
    L.teamCheck = flag("legit_team_check", true)
    L.barrel = flag("legit_barrel", true)
    L.fovBarrel, L.fovAttach = flag("legit_fov_barrel", false), flag("legit_fov_attach", "Aim hit")
    L.multi, L.multiScale, L.multiMax = flag("legit_multi", false), flag("legit_multi_scale", 60) / 100, math.floor(flag("legit_multi_max", 5))
    L.showPoints, L.pointColor = flag("legit_multi_show", false), flag("legit_multi_color", Color3.fromRGB(120, 255, 170))
    L.wallbang, L.safety = flag("legit_wallbang", false), flag("legit_pen_safety", 90) / 100
    L.pred, L.predShow, L.predAim, L.predAll = flag("legit_pred", false), flag("legit_pred_show", true), flag("legit_pred_aim", false), flag("legit_pred_all", false)
    L.predColor, L.predOutline = flag("legit_pred_color", Color3.fromRGB(255, 40, 40)), flag("legit_pred_outline", true)
    L.predAlpha, L.predOutlineColor, L.predOutlineAlpha = Util.opacity("legit_pred_color"), flag("legit_pred_outline_color", BLACK), Util.opacity("legit_pred_outline_color")
    L.predSize, L.predDrop = flag("legit_pred_size", 6), flag("legit_pred_drop", true)
    L.silent, L.silentFov, L.silentChance = flag("legit_silent", false) and Game.hooked.network == true, flag("legit_silent_fov", 90), flag("legit_silent_chance", 100)
    L.silentVisible = flag("legit_silent_visible", true)
    L.silentParts = Util.set("legit_silent_parts", { Head = true, Torso = true })
    L.silentChoice = flag("legit_silent_priority", "Closest")
    L.silentTeam, L.silentDist = flag("legit_silent_team", true), flag("legit_silent_dist", 600)
    L.silentMulti, L.silentMultiScale, L.silentMultiMax = flag("legit_silent_multi", false), flag("legit_silent_multi_scale", 60) / 100, math.floor(flag("legit_silent_multi_max", 5))
    L.silentShowPoints, L.silentPointColor = flag("legit_silent_multi_show", false), flag("legit_silent_multi_color", Color3.fromRGB(120, 255, 170))
    L.silentWallbang, L.silentSafety = flag("legit_silent_wallbang", false), flag("legit_silent_pen_safety", 90) / 100
    L.silentPred = flag("legit_silent_pred", false)
    L.silentFovDraw, L.silentFovBarrel, L.silentFovAttach = flag("legit_silent_fov_draw", true), flag("legit_silent_fov_barrel", false), flag("legit_silent_fov_attach", "Aim hit")
    L.silentFovDynamic, L.silentFovZoom, L.silentFovSpeed = flag("legit_silent_fov_dynamic", false), flag("legit_silent_fov_zoom", 1), flag("legit_silent_fov_speed", 10)
    local opts = Aim.opts
    opts.visible, opts.parts, opts.choice = L.visible, L.parts, L.choice
    opts.multi, opts.scale, opts.max = L.multi, L.multiScale, L.multiMax

    L.semi = false
    if flag("legit_semi", false) and Util.keyActive("legit_semi_key") and not Util.menuOpen() and not Util.typing() then
        local weapon = Game.weapon()
        if weapon and Game.isFirearm(weapon) and Game.fireMode(weapon) == "semi" then
            L.semi = true
            L.smooth, L.fovRadius = flag("legit_semi_smooth", 6), flag("legit_semi_fov", 90)
            L.parts, L.choice = Util.set("legit_semi_parts", { Head = true }), flag("legit_semi_priority", "Head")
            L.onfire = flag("legit_semi_onfire", false)
            opts.parts, opts.choice = L.parts, L.choice
        end
    end
end

function Legit.scaleRadius(state, dt, weapon, cam, radius, dynamic, scale, speed)
    local ratio = 1
    if dynamic and weapon then
        ratio = Game.zoom(weapon) or Game.cameraZoom()
        if ratio <= 1.001 and Game.aiming(weapon) then
            local gameCam = Game.gameCamera()
            local base = gameCam and gameCam._baseFov
            if type(base) == "number" and cam.FieldOfView > 1 then ratio = math.max(base / cam.FieldOfView, 1) end
        end
    end
    state.zoom = state.zoom + (ratio - state.zoom) * (1 - math.exp(-dt * speed))
    if dynamic then
        local limit = math.max(radius, cam.ViewportSize.Y * 0.5)
        radius = math.min(radius * math.min(state.zoom ^ scale, 4), limit)
    end
    state.radius = radius
end

function Legit.stepRadius(dt, weapon, cam)
    local L = Legit.L
    Legit.scaleRadius(Legit, dt, weapon, cam, L.fovRadius, L.fovDynamic, L.fovZoom, L.fovSpeed)
end

function Legit.lead(origin, position, velocity, weapon)
    local L = Legit.L
    local speed = Game.stat(weapon, "bulletspeed")
    if type(speed) ~= "number" or speed <= 1 then return position end
    local time = (position - origin).Magnitude / speed
    local aim = position
    for _ = 1, 3 do
        local move = Vector3.zero
        if L.move then
            move = velocity * time * L.strength
            if move.Magnitude > L.maxLead then move = move.Unit * L.maxLead end
        end
        local drop = Vector3.zero
        if L.drop then drop = -0.5 * Game.accel * time * time * L.strength end
        aim = position + move + drop
        time = (aim - origin).Magnitude / speed
    end
    return aim
end

Legit.order = {}

function Legit.nearer(a, b) return a.aimScreen < b.aimScreen end

function Legit.choose(records, cam, origin, center, now)
    local L = Legit.L
    local order = Legit.order
    for index = #order, 1, -1 do order[index] = nil end
    for _, record in ipairs(records) do
        if record.rendered and (record.enemy or not L.teamCheck) then
            local distance = (record.torso.Position - origin).Magnitude
            if distance <= L.maxdist then
                local point, front = Draw.project(cam, record.torso.Position)
                record.aimDist, record.aimScreen = distance, front and (point - center).Magnitude or math.huge
                order[#order + 1] = record
            end
        end
    end
    table.sort(order, Legit.nearer)
    local bestRecord, bestCand, bestScore
    for _, record in ipairs(order) do
        local cand = Aim.select(record, cam, origin, center, Legit.radius, Aim.opts)
        if cand then
            local score = cand.screen
            if L.targetBy == "Distance" then score = record.aimDist
            elseif L.targetBy == "Lowest health" then score = record.health * 1000 + cand.screen end
            if not bestScore or score < bestScore then bestRecord, bestCand, bestScore = record, cand, score end
        end
    end
    return bestRecord, bestCand
end

function Legit.turn(gameCam, origin, aimPoint, dt, now, cam, barrelLook, instant)
    local L = Legit.L
    local direction = aimPoint - origin
    if direction.Magnitude < 0.01 then return false end
    direction = direction.Unit

    local targetPitch = math.atan2(direction.Y, math.sqrt(direction.X * direction.X + direction.Z * direction.Z))
    local targetYaw = math.atan2(-direction.X, -direction.Z)
    if L.noise > 0 then
        targetPitch = targetPitch + math.rad(L.noise) * math.noise(now * L.noiseSpeed, 11.3) * 2
        targetYaw = targetYaw + math.rad(L.noise) * math.noise(now * L.noiseSpeed, 47.9) * 2
    end

    local look = barrelLook or gameCam:getLookVector()
    if typeof(look) ~= "Vector3" then return false end
    local currentPitch = math.atan2(look.Y, math.sqrt(look.X * look.X + look.Z * look.Z))
    local currentYaw = math.atan2(-look.X, -look.Z)
    local deltaPitch = targetPitch - currentPitch
    local deltaYaw = (targetYaw - currentYaw + math.pi) % (math.pi * 2) - math.pi

    local pixels = (cam.ViewportSize.Y / 2) / math.tan(math.rad(cam.FieldOfView) / 2)
    if math.sqrt(deltaPitch * deltaPitch + deltaYaw * deltaYaw) * pixels < L.deadzone then return false end

    local alpha = instant and 1 or 1 - math.exp(-dt * 60 / math.max(L.smooth, 1))
    local stepPitch, stepYaw = deltaPitch * alpha, deltaYaw * alpha
    local cap = math.rad(L.speed) * dt
    local size = math.sqrt(stepPitch * stepPitch + stepYaw * stepYaw)
    if not instant and size > cap and size > 0 then
        stepPitch, stepYaw = stepPitch * cap / size, stepYaw * cap / size
    end

    local base = gameCam:getAngles()
    if typeof(base) ~= "Vector3" then return false end
    local pitch, yaw = base.X + stepPitch, base.Y + stepYaw
    local cosPitch = math.cos(pitch)
    gameCam:setLookVector(Vector3.new(-cosPitch * math.sin(yaw), math.sin(pitch), -cosPitch * math.cos(yaw)))
    return true
end

function Legit.paintFov(circle, fill, center, radius, show, locked, prefix, base)
    circle.Visible = show
    if not show then
        fill.Visible = false
        return
    end
    local color = flag(prefix .. "_color", base)
    if locked and flag(prefix .. "_lock", true) then color = flag(prefix .. "_lock_color", color) end
    circle.Position, circle.Radius, circle.Color = center, radius, color
    circle.Thickness = flag(prefix .. "_thick", 1)
    local filled = flag(prefix .. "_fill", false)
    fill.Visible = filled
    if filled then
        fill.Position, fill.Radius = center, radius
        fill.Color = flag(prefix .. "_fill_color", base)
        fill.Transparency = 1 - Util.alpha(prefix .. "_fill_color", 0.9)
    end
end

function Legit.drawFov(center)
    local L = Legit.L
    Legit.paintFov(Legit.circle, Legit.circleFill, center, Legit.radius, flag("legit_fov_draw", true) and (L.aim or L.semi), Legit.target, "legit_fov", WHITE)
end

Legit.slots, Legit.dots = {}, {}

function Legit.slot(index)
    local slot = Legit.slots[index]
    if slot then return slot end
    slot = {
        outline = Draw.new("Circle", { NumSides = 24, Filled = true, Color = BLACK, ZIndex = 20, Visible = false }),
        dot = Draw.new("Circle", { NumSides = 24, Filled = true, ZIndex = 21, Visible = false }),
    }
    Legit.slots[index] = slot
    return slot
end

function Legit.hideSlot(slot)
    slot.outline.Visible, slot.dot.Visible = false, false
end

function Legit.drawSlot(slot, cam, record, cand, speed, weapon)
    local L = Legit.L
    local hit, aim = Aim.intercept(Legit.origin, cand.pos, Aim.velocity(record), speed, weapon)
    local point, front = Draw.project(cam, L.predDrop and aim or hit)
    if not front then
        Legit.hideSlot(slot)
        return
    end
    local size = L.predSize
    local outline = slot.outline
    outline.Position, outline.Radius, outline.Visible = point, size + 1.5, L.predOutline
    outline.Color, outline.Transparency = L.predOutlineColor, L.predOutlineAlpha * L.predAlpha
    slot.dot.Position, slot.dot.Radius, slot.dot.Color, slot.dot.Transparency, slot.dot.Visible = point, size, L.predColor, L.predAlpha, true
end

function Legit.stepPredict(cam, center, records)
    local L = Legit.L
    local used = 0
    local weapon = Game.weapon()
    local speed = weapon and Game.stat(weapon, "bulletspeed")
    if L.pred and L.predShow and type(speed) == "number" and speed > 1 and Legit.origin then
        local origin = Legit.origin
        if L.predAll then
            Visible.budget = math.max(Visible.budget, 16)
            for _, record in ipairs(records) do
                if used >= 8 then break end
                if record.rendered and (record.enemy or not L.teamCheck) and (record.torso.Position - origin).Magnitude <= L.maxdist then
                    local cand = Aim.select(record, cam, origin, center, Legit.radius, Aim.opts)
                    if cand then
                        used = used + 1
                        Legit.drawSlot(Legit.slot(used), cam, record, cand, speed, weapon)
                    end
                end
            end
        else
            local record, cand = Legit.record, Legit.cand
            if not cand then record, cand = Legit.choose(records, cam, origin, center, os.clock()) end
            if record and cand then
                used = 1
                Legit.drawSlot(Legit.slot(1), cam, record, cand, speed, weapon)
            end
        end
    end
    for index = used + 1, #Legit.slots do Legit.hideSlot(Legit.slots[index]) end
end

function Legit.stepPoints(cam, center)
    local L = Legit.L
    local shown = 0
    if L.showPoints and Legit.cand and Legit.record then
        local list = Aim.gather(Legit.record, cam, center, nil, Aim.opts) or {}
        for _, cand in ipairs(list) do
            if shown >= 27 then break end
            shown = shown + 1
            local dot = Legit.dots[shown]
            if not dot then
                dot = Draw.new("Circle", { NumSides = 10, Radius = 2, Filled = true, ZIndex = 23, Visible = false })
                Legit.dots[shown] = dot
            end
            dot.Position = Draw.project(cam, cand.pos)
            dot.Color = cand.pos == Legit.cand.pos and L.pointColor or WHITE
            dot.Visible = true
        end
    end
    for index = shown + 1, #Legit.dots do Legit.dots[index].Visible = false end
end

function Legit.runAim(dt, cam, now, records, center, weapon, origin, barrelLook)
    local L = Legit.L
    local active = L.semi or (L.aim and Util.keyActive("legit_aim_key") and not Util.menuOpen() and not Util.typing())
    if not (active and weapon and Game.isFirearm(weapon)) then Legit.target = nil return end
    if L.ads and not Game.aiming(weapon) then Legit.target = nil return end
    local snap = L.semi and L.onfire
    if snap then
        if now - Legit.pressAt > Legit.snapTime then Legit.target = nil return end
        if Legit.snapDone then return end
    elseif L.shooting and not UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then
        Legit.target = nil
        return
    end

    local gameCam = Game.gameCamera()
    if not gameCam then return end

    local record, cand
    if Legit.target and L.sticky then
        local held = Entities.byPlayer[Legit.target]
        if held and held.seen and held.rendered and (held.enemy or not L.teamCheck) then
            record = held
            cand = Aim.select(held, cam, origin, center, nil, Aim.opts)
            Legit.record = held
            if not cand then return end
        else
            Legit.target = nil
        end
    end
    if not record then
        record, cand = Legit.choose(records, cam, origin, center, now)
        if not record then Legit.target = nil return end
    end

    if Legit.target ~= record.player then
        if Legit.target and now - Legit.switchAt < L.switch / 1000 then return end
        Legit.target = record.player
        Legit.switchAt = now
        Legit.reactUntil = now + L.react / 1000
    end
    Legit.part, Legit.record, Legit.cand = cand.part, record, cand

    if flag("legit_snapline", false) then
        local point, front = Draw.project(cam, cand.pos)
        if front then
            Legit.snapline.From, Legit.snapline.To = center, point
            Legit.snapline.Color = flag("legit_snapline_color", WHITE)
            Legit.snapShown = true
        end
    end
    if now < Legit.reactUntil and not snap then return end
    local aimPoint
    local speed = Game.stat(weapon, "bulletspeed")
    if L.pred and L.predAim and type(speed) == "number" and speed > 1 then
        local _, compensated = Aim.intercept(origin, cand.pos, Aim.velocity(record), speed, weapon)
        aimPoint = compensated
    end
    aimPoint = aimPoint or Legit.lead(origin, cand.pos, Aim.velocity(record), weapon)
    if snap then Legit.snapDone = true end
    Legit.moved = Legit.turn(gameCam, origin, aimPoint, dt, now, cam, barrelLook, snap)
end

function Legit.onPress()
    if Util.menuOpen() or Util.typing() then return end
    local L, last = Legit.L, Legit.last
    Legit.pressAt, Legit.snapDone = os.clock(), false
    if not (L.semi and L.onfire and last.cam) then return end
    Legit.target = nil
    Legit.runAim(0, last.cam, Legit.pressAt, last.records, last.center, last.weapon, last.origin, last.barrelLook)
    if Legit.snapShown then Legit.snapline.Visible = true end
end

Util.track(UserInputService.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 then Util.guard("snap", Legit.onPress) end
end))

function Legit.stepAim(dt, cam, now, records, screen)
    local L = Legit.L
    Legit.moved, Legit.cand = false, nil
    local center = L.fovBarrel and Barrel.center(L.fovAttach, screen) or screen
    local weapon = Game.weapon()
    Legit.stepRadius(dt, weapon, cam)
    Legit.drawFov(center)
    Legit.snapShown = false
    Silent.step(dt, cam, weapon, screen)
    Aim.opts.depth = L.wallbang and weapon and Aim.depth(weapon, L.safety) or nil
    local eye = Game.eye(cam)
    local origin, barrelLook = eye.Position, nil
    Aim.opts.eye = eye.Position
    if L.barrel then
        local gameCam = Game.gameCamera()
        local camLook = gameCam and gameCam:getLookVector()
        if typeof(camLook) ~= "Vector3" then camLook = eye.LookVector end
        origin, barrelLook = Barrel.mix(eye.Position, camLook)
    end
    Legit.origin = origin
    local last = Legit.last
    last.cam, last.records, last.center, last.weapon, last.origin, last.barrelLook = cam, records, center, weapon, origin, barrelLook
    local ok, problem = pcall(Legit.runAim, dt, cam, now, records, center, weapon, origin, barrelLook)
    Legit.snapline.Visible = ok and Legit.snapShown
    if not ok then error(problem, 0) end
    Legit.stepPredict(cam, center, records)
    Legit.stepPoints(cam, center)
end

local Recoil = { key = nil, last = Vector3.zero, shown = Vector3.zero }

function Legit.stepRecoil(now)
    local gameCam = Game.gameCamera()
    if not gameCam then return end
    local offset = Vector3.zero
    local body, head = gameCam._cameraBodySprings, gameCam._cameraHeadSprings
    local useBarrel = flag("rcs_barrel", true) and Barrel.valid and Barrel.offset ~= nil
    local key1, key2
    if useBarrel then
        offset, key1, key2 = Barrel.offset, Barrel.weapon, Barrel.aiming
    else
        pcall(function()
            if body then offset = offset + body:getP() end
            if head then offset = offset + head:getP() end
        end)
        key1, key2 = body, head
    end
    Recoil.shown = offset
    local delta = offset - Recoil.last
    Recoil.last = offset
    local reset = Recoil.barrel ~= useBarrel or Recoil.key1 ~= key1 or Recoil.key2 ~= key2 or delta.Magnitude > math.rad(20)
    Recoil.barrel, Recoil.key1, Recoil.key2 = useBarrel, key1, key2
    if reset then return end

    if not (flag("rcs_on", false) and Util.keyActive("rcs_key")) or Util.menuOpen() or Legit.moved then return end
    local weapon = Game.weapon()
    if not (weapon and Game.isFirearm(weapon)) then return end
    if not flag("rcs_hip", true) and not Game.aiming(weapon) then return end

    local vertical, horizontal = flag("rcs_v", 70) / 100, flag("rcs_h", 40) / 100
    local variation = flag("rcs_human", 10) / 100
    if variation > 0 then
        local factor = 1 - variation * (math.noise(now * 1.7, 31.4) + 1) * 0.5
        vertical, horizontal = vertical * factor, horizontal * factor
    end
    local base = gameCam:getAngles()
    if typeof(base) ~= "Vector3" then return end
    local pitch, yaw = base.X - delta.X * vertical, base.Y - delta.Y * horizontal
    local cosPitch = math.cos(pitch)
    gameCam:setLookVector(Vector3.new(-cosPitch * math.sin(yaw), math.sin(pitch), -cosPitch * math.cos(yaw)))
end

local Trigger = { onSince = nil, releaseAt = 0, nextAt = 0, down = false }

function Trigger.release()
    if Trigger.down then
        Trigger.down = false
        pcall(function() if mouse1release then mouse1release() end end)
    end
end
Util.onUnload(Trigger.release)

function Legit.rayBox(origin, direction, cframe, size, maxDistance)
    local o, d = cframe:PointToObjectSpace(origin), cframe:VectorToObjectSpace(direction)
    local tmin, tmax = 0, maxDistance
    for _, axis in ipairs({ "X", "Y", "Z" }) do
        local oa, da, ha = o[axis], d[axis], size[axis] * 0.5
        if math.abs(da) < 1e-6 then
            if math.abs(oa) > ha then return false end
        else
            local t1, t2 = (-ha - oa) / da, (ha - oa) / da
            if t1 > t2 then t1, t2 = t2, t1 end
            if t1 > tmin then tmin = t1 end
            if t2 < tmax then tmax = t2 end
            if tmin > tmax then return false end
        end
    end
    return true
end

function Legit.stepTrigger(cam, now, records)
    if Trigger.down and now >= Trigger.releaseAt then
        Trigger.release()
        Trigger.nextAt = now + flag("trig_cool", 90) / 1000
    end
    local active = flag("trig_on", false) and Util.keyActive("trig_key") and not Util.menuOpen() and not Util.typing()
    if not active or type(mouse1press) ~= "function" then
        Trigger.onSince = nil
        if not active then Trigger.release() end
        return
    end
    local weapon = Game.weapon()
    if not (weapon and Game.isFirearm(weapon)) then Trigger.onSince = nil return end
    if flag("trig_ads", false) and not Game.aiming(weapon) then Trigger.onSince = nil return end

    local eye = Game.eye(cam)
    local origin, direction = eye.Position, eye.LookVector
    if flag("legit_barrel", true) and Barrel.valid then origin, direction = Barrel.fire, Barrel.look end
    local maxDistance, scale = flag("trig_dist", 400), flag("trig_scale", 1)
    local groups, wantVisible = Util.set("trig_parts", { Head = true, Torso = true }), flag("trig_visible", true)
    local teamCheck = flag("legit_team_check", true)

    local onTarget = false
    for _, record in ipairs(records) do
        if record.rendered and (record.enemy or not teamCheck) then
            for groupName in pairs(groups) do
                for _, partName in ipairs(GROUPS[groupName] or {}) do
                    local part = record.hash[partName]
                    if part and part.Parent and PART_SIZES[partName]
                        and Legit.rayBox(origin, direction, part.CFrame, PART_SIZES[partName] * scale, maxDistance)
                        and (not wantVisible or Visible.check(part, eye.Position, now)) then
                        onTarget = true
                    end
                end
            end
        end
        if onTarget then break end
    end

    if not onTarget then Trigger.onSince = nil return end
    Trigger.onSince = Trigger.onSince or now
    if Trigger.down or now < Trigger.nextAt then return end
    if now - Trigger.onSince < flag("trig_delay", 40) / 1000 then return end
    if not Game.canFire(weapon) then return end
    Trigger.down = true
    Trigger.releaseAt = now + flag("trig_hold", 70) / 1000
    pcall(mouse1press)
end

-- Legitbot > Others > Calibrate runtime.

-- A click course drawn with Drawing over a full-screen modal button (Drawing cannot swallow clicks). It measures how you
-- move the mouse and maps that onto the aim assist flags. Screen pixels on the overlay are the same pixels Legit.turn
-- works in, converted with its own linear angle * (vh / 2) / tan(fov / 2) scale at the hipfire FOV.
Legit.Calib = {
    session = nil, undo = nil, label = nil, lastProfile = nil,
    -- one round of trial specs; a plan repeats the round, each copy shuffled by the session's seeded Random.
    -- reach and size are shares of the screen's short side (reach = cursor distance, or the Lissajous amplitude for
    -- moving targets; size = target radius), life is the timeout in seconds
    ROUND = {
        { kind = "static", reach = { 0.08, 0.2 }, size = { 0.022, 0.034 }, life = 2.6 },
        { kind = "flick", reach = { 0.42, 0.66 }, size = { 0.011, 0.017 }, life = 2.2 },
        { kind = "static", reach = { 0.24, 0.4 }, size = { 0.015, 0.024 }, life = 2.8 },
        { kind = "flick", reach = { 0.36, 0.56 }, size = { 0.013, 0.02 }, life = 2.4 },
        { kind = "moving", reach = { 0.26, 0.36 }, size = { 0.024, 0.03 }, life = 5 },
    },
    PLANS = { quick = 3, full = 5 },
    -- y/x frequency ratios for the Lissajous paths; none is 1, so the figure never collapses into a line
    RATIOS = { 3 / 2, 4 / 3, 3 / 4, 5 / 4 },
    COUNTDOWN = 3, PAUSE = { 0.35, 0.9 }, Z = 60,
    -- measurement: low-pass time constant (s); onset gate (px/s and share of peak); slowest move that counts (px/s);
    -- shortest start distance (x radius); shortest chord (px); settle and jitter radii (x radius); capture radius and
    -- shortest tracking span (s) for moving targets; lag search in LAG_STEP s steps; log-linear fit minimums
    LOWPASS = 0.02, GATE_PX = 45, GATE_SHARE = 0.12, MOVE_MIN = 120, MIN_REACH = 3, MIN_CHORD = 20, SETTLE = 1.5, NEAR = 2,
    CAPTURE = 1.5, TRACK_MIN = 0.8, LAG_STEP = 0.01, LAG_STEPS = 40, FIT_MIN = 5, FIT_SPAN = 0.05, FIT_R2 = 0.6,
    -- statistics: values each stat needs (default 4), list size from which Tukey fences apply, minimum noise terms and
    -- hits, and the fastest onset that still counts as a reaction (s)
    LEAST = { reaction = 4, trackOn = 2, lag = 2, tauFlick = 3, settleFlick = 3 }, FENCE_AT = 6, NOISE_MIN = 60, HITS_MIN = 4, REACT_MIN = 0.1,
    -- muted while the course runs, put back on close
    MUTE = { "legit_aim", "legit_silent", "trig_on", "legit_semi", "wmod_autosemi" },
    ROWS = {
        { "legit_smooth", "Smoothing", "" },
        { "legit_semi_smooth", "Semi smoothing", "" },
        { "legit_speed", "Max turn speed", " deg/s" },
        { "legit_react", "Reaction delay", " ms" },
        { "legit_switch", "Switch delay", " ms" },
        { "legit_noise", "Wobble", " deg" },
        { "legit_deadzone", "Deadzone", " px" },
    },
    OPTS = {
        { id = "fov", label = "FOV", key = Enum.KeyCode.One, rows = { { "legit_fov", "FOV radius", " px" }, { "legit_semi_fov", "Semi FOV", " px" } } },
        { id = "silent", label = "Silent hit chance", key = Enum.KeyCode.Two, rows = { { "legit_silent_chance", "Silent hit chance", "%" } } },
        { id = "trig", label = "Trigger delay", key = Enum.KeyCode.Three, rows = { { "trig_delay", "Trigger delay", " ms" } } },
    },
    -- profile string keys (legit_calib_profile), in write order
    FIELDS = { { "rt", "reaction" }, { "sw", "reactionHi" }, { "acq", "acquire" }, { "tau", "tau" }, { "tauf", "tauFlick" },
        { "vp", "vpeak" }, { "jit", "jitter" }, { "st", "settle" }, { "stf", "settleFlick" }, { "stt", "settleTime" }, { "ov", "over" },
        { "bow", "bow" }, { "err", "clickErr" }, { "lag", "clickLag" }, { "acc", "accuracy" }, { "trk", "trackOn" }, { "tlag", "lag" },
        { "fov", "fov" }, { "vh", "vh" } },
    DIM = Color3.fromRGB(150, 150, 160), GOOD = Color3.fromRGB(110, 220, 140), BAD = Color3.fromRGB(255, 90, 90), BG = Color3.fromRGB(18, 18, 22),
}

function Legit.Calib.dist(ax, ay, bx, by)
    return math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by))
end

function Legit.Calib.quantile(list, q)
    local n = list and #list or 0
    if n == 0 then return nil end
    local s = table.clone(list)
    table.sort(s)
    local h = (n - 1) * q
    local below = math.floor(h)
    local f = h - below
    if f <= 0 then return s[below + 1] end
    return s[below + 1] * (1 - f) + s[below + 2] * f
end

function Legit.Calib.fmt(value)
    if type(value) ~= "number" then return "?" end
    local text = string.format("%.1f", value)
    return string.sub(text, -2) == ".0" and string.sub(text, 1, -3) or text
end

function Legit.Calib.accent()
    local ok, color = pcall(function() return Library.Theme:Get("accent") end)
    return ok and typeof(color) == "Color3" and color or Color3.fromRGB(120, 160, 255)
end

function Legit.Calib.view()
    local cam = Workspace.CurrentCamera
    local size = cam and cam.ViewportSize
    if typeof(size) == "Vector2" and size.X > 0 and size.Y > 0 then return size.X, size.Y end
    return 1920, 1080
end

-- the FOV Legit.turn will read from the live camera at hipfire: Aster's FOV changer when it is on, else the game's base FOV
function Legit.Calib.hipFov()
    if flag("world_fov", false) then return flag("world_fov_v", 90) end
    local gameCam = Game.gameCamera()
    if gameCam and type(gameCam._baseFov) == "number" then return gameCam._baseFov end
    local cam = Workspace.CurrentCamera
    return cam and cam.FieldOfView or 70
end

-- the plan's rounds, each a Fisher-Yates shuffle of ROUND drawn from the session's Random, as one list of specs
function Legit.Calib.queue(rounds, rng)
    local list = {}
    for _ = 1, rounds do
        local round = table.clone(Legit.Calib.ROUND)
        for i = #round, 2, -1 do
            local j = rng:NextInteger(1, i)
            round[i], round[j] = round[j], round[i]
        end
        table.move(round, 1, #round, #list + 1, list)
    end
    return list
end

function Legit.Calib.pick(rng, range)
    return range[1] + rng:NextNumber() * (range[2] - range[1])
end

-- the circle of the wanted distance around the cursor is cut into 36 arcs; arcs whose point lies in the safe area
-- are candidates and one is drawn at random. With none open (cursor in a corner) the distance shrinks by a fifth
function Legit.Calib.place(spec, rng, cx, cy, vw, vh)
    local C = Legit.Calib
    local unit = math.min(vw, vh)
    local r = math.max(8, math.floor(unit * C.pick(rng, spec.size) + 0.5))
    local x0, y0, x1, y1 = r + 24, r + 72, math.max(r + 24, vw - r - 24), math.max(r + 72, vh - r - 24)
    local want = unit * C.pick(rng, spec.reach)
    for _ = 1, 8 do
        local open = {}
        for arc = 0, 35 do
            local x, y = cx + math.cos(arc * math.pi / 18) * want, cy + math.sin(arc * math.pi / 18) * want
            if x >= x0 and x <= x1 and y >= y0 and y <= y1 then open[#open + 1] = arc end
        end
        if #open > 0 then
            local angle = (open[rng:NextInteger(1, #open)] + rng:NextNumber() - 0.5) * math.pi / 18
            local x, y = math.clamp(cx + math.cos(angle) * want, x0, x1), math.clamp(cy + math.sin(angle) * want, y0, y1)
            return math.floor(x + 0.5), math.floor(y + 0.5), r
        end
        want = want * 0.8
    end
    return math.floor(vw / 2 + 0.5), math.floor(vh / 2 + 0.5), r
end

-- a moving target rides x = cx + ax sin(wx t + px), y = cy + ay sin(wy t + py) around the screen centre, the
-- amplitudes cut to the safe area. 0.07-0.11 Hz on x gives peak speeds up to ~350 px/s on x and ~400 px/s on y at 1080p
function Legit.Calib.curve(spec, rng, vw, vh)
    local C = Legit.Calib
    local unit = math.min(vw, vh)
    local r = math.max(8, math.floor(unit * C.pick(rng, spec.size) + 0.5))
    local amp = unit * C.pick(rng, spec.reach)
    local wx = math.pi * 2 * C.pick(rng, { 0.07, 0.11 })
    return r, {
        cx = vw / 2, cy = vh / 2 + 24,
        ax = math.max(0, math.min(amp * 1.3, vw / 2 - r - 24)), ay = math.max(0, math.min(amp, vh / 2 - r - 48)),
        wx = wx, wy = wx * C.RATIOS[rng:NextInteger(1, #C.RATIOS)],
        px = rng:NextNumber() * math.pi * 2, py = rng:NextNumber() * math.pi * 2,
    }
end

-- target centre and velocity at trial time t
function Legit.Calib.targetAt(trial, t)
    local c = trial.motion
    if not c then return trial.x, trial.y, 0, 0 end
    local u, v = c.wx * t + c.px, c.wy * t + c.py
    return c.cx + c.ax * math.sin(u), c.cy + c.ay * math.sin(v), c.ax * c.wx * math.cos(u), c.ay * c.wy * math.cos(v)
end

-- per-sample velocity (backward difference) and its zero-phase low-pass: an exponential filter run forward and then
-- backward, alpha taken from each interval's own dt so uneven frame times do not skew it
function Legit.Calib.velocity(s)
    local n = #s
    local vx, vy = { 0 }, { 0 }
    for i = 2, n do
        local dt = s[i][1] - s[i - 1][1]
        if dt > 1e-4 then
            vx[i], vy[i] = (s[i][2] - s[i - 1][2]) / dt, (s[i][3] - s[i - 1][3]) / dt
        else
            vx[i], vy[i] = vx[i - 1], vy[i - 1]
        end
    end
    vx[1], vy[1] = vx[2] or 0, vy[2] or 0
    local lx, ly = table.clone(vx), table.clone(vy)
    for _, run in ipairs({ { 2, n, 1 }, { n - 1, 1, -1 } }) do
        for i = run[1], run[2], run[3] do
            local j = i - run[3]
            local a = 1 - math.exp(-math.abs(s[i][1] - s[j][1]) / Legit.Calib.LOWPASS)
            lx[i], ly[i] = lx[j] + (lx[i] - lx[j]) * a, ly[j] + (ly[i] - ly[j]) * a
        end
    end
    return vx, vy, lx, ly
end

-- share of white position noise the high-pass (raw - low-pass velocity) keeps at a steady frame time dt: the filter is
-- linear and time-invariant, so one unit impulse through Legit.Calib.velocity gives it exactly (~0.78 at 60 fps, ~0.46 at 30)
function Legit.Calib.hpGain(dt)
    local half = math.min(2000, math.ceil(15 * Legit.Calib.LOWPASS / dt) + 5)
    local s = {}
    for i = 1, 2 * half + 1 do s[i] = { (i - 1) * dt, i == half + 1 and 1 or 0, 0 } end
    local vx, _, lx = Legit.Calib.velocity(s)
    local sum = 0
    for i = 2, #s do sum = sum + (vx[i] - lx[i]) * (vx[i] - lx[i]) * dt * dt end
    return math.clamp(math.sqrt(sum / 2), 0.3, 1)
end

-- least-squares line through (t, ln error); error ~ exp(-t / tau) gives tau = -1 / slope. nil without FIT_MIN points
-- over FIT_SPAN s, a falling slope and R^2 >= FIT_R2
function Legit.Calib.decay(ts, logs)
    local C, n = Legit.Calib, #ts
    if n < C.FIT_MIN or ts[n] - ts[1] < C.FIT_SPAN then return nil end
    local mt, ml = 0, 0
    for i = 1, n do mt, ml = mt + ts[i] / n, ml + logs[i] / n end
    local stt, stl, sll = 0, 0, 0
    for i = 1, n do
        local dt, dl = ts[i] - mt, logs[i] - ml
        stt, stl, sll = stt + dt * dt, stl + dt * dl, sll + dl * dl
    end
    if stt <= 0 or sll <= 0 or stl >= 0 then return nil end
    if stl * stl / (stt * sll) < C.FIT_R2 then return nil end
    return -stt / stl
end

-- one trial -> raw numbers (seconds and px). samples are { t, x, y } from the moment the target appeared
function Legit.Calib.measure(trial)
    local C, s = Legit.Calib, trial.samples
    local n = #s
    if n < 8 then return nil end
    local vx, vy, lx, ly = C.velocity(s)
    local m = { noise = {} }
    -- hand noise: the high-pass velocity (raw minus low-pass) while near the target. White position noise of sigma
    -- per axis gives a backward-difference variance of 2 sigma^2 / dt^2 per axis, so h^2 dt^2 / 2 is a 2-axis px^2 term
    for i = 2, n do
        local dt = s[i][1] - s[i - 1][1]
        local x, y = C.targetAt(trial, s[i][1])
        if dt > 1e-4 and C.dist(s[i][2], s[i][3], x, y) <= C.NEAR * trial.r then
            local hx, hy = vx[i] - lx[i], vy[i] - ly[i]
            m.noise[#m.noise + 1] = (hx * hx + hy * hy) * dt * dt / 2
        end
    end
    if trial.motion then
        C.track(trial, s, m)
    else
        C.reach(trial, s, lx, ly, m)
    end
    return m
end

-- a reach to a fixed target, on the approach speed (low-passed velocity along the start -> target direction)
function Legit.Calib.reach(trial, s, lx, ly, m)
    local C, n = Legit.Calib, #s
    local tx, ty, r = trial.x, trial.y, trial.r
    local d0 = C.dist(s[1][2], s[1][3], tx, ty)
    if d0 < C.MIN_REACH * r then return end
    local ux, uy = (tx - s[1][2]) / d0, (ty - s[1][3]) / d0
    local speed, peak, top = {}, 0, nil
    for i = 1, n do
        speed[i] = lx[i] * ux + ly[i] * uy
        if speed[i] > peak then peak, top = speed[i], i end
    end
    if not top or peak < C.MOVE_MIN then return end
    m.vpeak = peak
    -- onset: walk back from the peak while the speed stays over the gate, then interpolate the gate crossing
    local gate = math.max(C.GATE_PX, C.GATE_SHARE * peak)
    local k = top
    while k > 1 and speed[k - 1] >= gate do k = k - 1 end
    local onset = s[k][1]
    if k > 1 then
        local a, b = speed[k - 1], speed[k]
        onset = s[k - 1][1] + (s[k][1] - s[k - 1][1]) * math.clamp((gate - a) / math.max(b - a, 1e-6), 0, 1)
    end
    m.reaction = onset
    local function miss(i) return C.dist(s[i][2], s[i][3], tx, ty) end
    -- the primary submovement ends on the first frame after the peak that falls under the gate or speeds up again
    local stop = n
    for i = top + 1, n - 1 do
        if speed[i] < gate or speed[i + 1] > speed[i] then stop = i break end
    end
    m.settle = miss(stop)
    local ox, oy = s[k][2], s[k][3]
    -- curvature: widest perpendicular deviation from the onset -> primary-end chord, over the chord length
    local cx, cy = s[stop][2] - ox, s[stop][3] - oy
    local chord = math.sqrt(cx * cx + cy * cy)
    if chord >= C.MIN_CHORD then
        local widest = 0
        for i = k, stop do widest = math.max(widest, math.abs((s[i][2] - ox) * cy - (s[i][3] - oy) * cx) / chord) end
        m.bow = widest / chord
    end
    -- overshoot: furthest signed travel along onset -> target past the target, % of that distance (negative = short)
    local ax, ay = tx - ox, ty - oy
    local base = math.sqrt(ax * ax + ay * ay)
    if base >= C.MIN_CHORD then
        local far = -math.huge
        for i = k, n do far = math.max(far, ((s[i][2] - ox) * ax + (s[i][3] - oy) * ay) / base) end
        m.over = (far - base) / base * 100
    end
    for i = k, n do
        if miss(i) <= r then m.acquire = s[i][1] break end
    end
    -- settle time: from onset to the start of the final run of frames within SETTLE radii
    local last = n
    while last >= k and miss(last) <= C.SETTLE * r do last = last - 1 end
    if last < n and last >= k then m.settleTime = s[last + 1][1] - onset end
    -- homing time constant: log-linear fit of the remaining error from the peak until the cursor is on the target
    local ts, logs = {}, {}
    for i = top, n do
        local e = miss(i)
        if e <= r then break end
        ts[#ts + 1], logs[#logs + 1] = s[i][1], math.log(e)
    end
    m.tau = C.decay(ts, logs)
end

-- tracking: from the first frame within CAPTURE radii, the time-weighted share on target, and the lag as the delay
-- that best lines the cursor up with the target's own path (least summed squared distance over LAG_STEPS delays)
function Legit.Calib.track(trial, s, m)
    local C, n = Legit.Calib, #s
    local from
    for i = 1, n do
        local x, y = C.targetAt(trial, s[i][1])
        if C.dist(s[i][2], s[i][3], x, y) <= C.CAPTURE * trial.r then from = i break end
    end
    if not from or s[n][1] - s[from][1] < C.TRACK_MIN then return end
    local on, total = 0, 0
    for i = from + 1, n do
        local x, y = C.targetAt(trial, s[i][1])
        local dt = s[i][1] - s[i - 1][1]
        total = total + dt
        if C.dist(s[i][2], s[i][3], x, y) <= trial.r then on = on + dt end
    end
    if total > 0 then m.trackOn = on / total end
    local best, bestSum = 0, math.huge
    for step = 0, C.LAG_STEPS do
        local delay, sum = step * C.LAG_STEP, 0
        for i = from, n do
            local x, y = C.targetAt(trial, s[i][1] - delay)
            sum = sum + (s[i][2] - x) * (s[i][2] - x) + (s[i][3] - y) * (s[i][3] - y)
        end
        if sum < bestSum then best, bestSum = delay, sum end
    end
    m.lag = best
end

-- median and IQR; from FENCE_AT values on, values outside the 1.5 IQR Tukey fences are dropped first. nil with
-- fewer than `least` values (before or after the fences)
function Legit.Calib.robust(list, least)
    local C = Legit.Calib
    if #list < least then return nil end
    local q1, q3 = C.quantile(list, 0.25), C.quantile(list, 0.75)
    local kept = list
    if #list >= C.FENCE_AT then
        local lo, hi = q1 - 1.5 * (q3 - q1), q3 + 1.5 * (q3 - q1)
        kept = {}
        for _, value in ipairs(list) do
            if value >= lo and value <= hi then kept[#kept + 1] = value end
        end
        if #kept < least then return nil end
        q1, q3 = C.quantile(kept, 0.25), C.quantile(kept, 0.75)
    end
    return { median = C.quantile(kept, 0.5), iqr = q3 - q1, n = #kept }
end

-- trials -> profile; each stat is summarised by Legit.Calib.robust and stays nil (not mapped) without enough data
function Legit.Calib.analyse(S)
    local C = Legit.Calib
    local p = { plan = S.plan, seed = S.seed, trials = #S.trials, hits = 0, shots = 0, fov = S.fov, vh = S.vh }
    local bins, noise, steps = {}, {}, {}
    local function bin(name, value)
        if type(value) ~= "number" or value ~= value then return end
        bins[name] = bins[name] or {}
        table.insert(bins[name], value)
    end
    for _, trial in ipairs(S.trials) do
        p.shots = p.shots + trial.shots
        for i = 2, #trial.samples do
            local dt = trial.samples[i][1] - trial.samples[i - 1][1]
            if dt > 1e-4 then steps[#steps + 1] = dt end
        end
        if trial.hit then p.hits = p.hits + 1 end
        local m = C.measure(trial)
        if m then
            table.move(m.noise, 1, #m.noise, #noise + 1, noise)
            if trial.motion then
                bin("trackOn", m.trackOn)
                bin("lag", m.lag)
            else
                -- an onset faster than REACT_MIN is anticipation, not a reaction to the target
                if m.reaction and m.reaction >= C.REACT_MIN then bin("reaction", m.reaction) end
                for _, name in ipairs({ "acquire", "vpeak", "over", "bow", "settle", "settleTime", "tau" }) do bin(name, m[name]) end
                if trial.kind == "flick" then
                    bin("tauFlick", m.tau)
                    bin("settleFlick", m.settle)
                end
            end
        end
        if trial.hit and not trial.motion then
            bin("clickErr", trial.clickErr)
            bin("clickLag", trial.clickLag)
        end
    end
    local sum = {}
    for name, list in pairs(bins) do sum[name] = C.robust(list, C.LEAST[name] or 4) end
    local function median(name, scale) return sum[name] and sum[name].median * (scale or 1) or nil end
    -- median plus IQR: the usual value and its spread, for limits that should rarely clip
    local function upper(name, scale) return sum[name] and (sum[name].median + sum[name].iqr) * (scale or 1) or nil end
    p.reaction, p.acquire, p.settleTime = median("reaction", 1000), median("acquire", 1000), median("settleTime", 1000)
    -- switch delay: half an IQR above the median, a slow but ordinary reaction
    p.reactionHi = sum.reaction and (sum.reaction.median + sum.reaction.iqr / 2) * 1000 or nil
    p.vpeak, p.over, p.bow, p.tau, p.tauFlick = median("vpeak"), median("over"), median("bow"), median("tau"), median("tauFlick")
    p.settle, p.settleFlick = upper("settle"), upper("settleFlick")
    p.clickErr, p.clickLag = median("clickErr"), median("clickLag", 1000)
    p.trackOn, p.lag = median("trackOn"), median("lag")
    -- hand jitter: RMS of the noise terms with the largest tenth trimmed (small corrective moves, not tremor), divided by
    -- the high-pass gain at the median frame time. The trim is left as a deliberate low bias
    if #noise >= C.NOISE_MIN then
        table.sort(noise)
        local keep, total = math.max(1, math.floor(#noise * 0.9)), 0
        for i = 1, keep do total = total + noise[i] end
        p.jitter = math.sqrt(total / keep) / C.hpGain(C.quantile(steps, 0.5) or 1 / 60)
    end
    p.accuracy = p.shots > 0 and p.hits / p.shots or nil
    p.reacts = bins.reaction and #bins.reaction or 0
    p.sufficient = sum.reaction ~= nil and p.hits >= C.HITS_MIN
    return p
end

-- clamp and round to the live slider so the preview shows exactly what Apply writes
function Legit.Calib.snap(name, value)
    local el = Elements[name]
    local opts = el and el.Opts
    local lo, hi = opts and tonumber(opts.min), opts and tonumber(opts.max)
    if not (lo and hi) then return value end
    local step = tonumber(opts.step)
    step = step and step > 0 and step or 1
    value = math.clamp(lo + math.round((math.clamp(value, lo, hi) - lo) / step) * step, lo, hi)
    -- as many decimals as the step has, so 3 x 0.1 is written as 0.3
    local places = #(string.match(tostring(step), "%.(%d+)") or "")
    return tonumber(string.format("%." .. places .. "f", value))
end

-- profile -> { flag = value } for the flags this course can set; nil when there is not enough data
function Legit.Calib.values(S)
    local C, p = Legit.Calib, S.profile
    if not (p and p.sufficient) then return nil end
    -- Legit.turn turns an angle into px as angle * pixels (no tan), so px -> deg is linear here too
    local pixels = (p.vh / 2) / math.tan(math.rad(p.fov) / 2)
    local function deg(px) return math.deg(px / pixels) end
    local out = {}
    local function put(name, value, lo, hi)
        if type(value) == "number" and value == value then out[name] = C.snap(name, math.clamp(value, lo, hi)) end
    end
    -- Legit.turn: alpha = 1 - exp(-dt * 60 / smooth), a time constant of smooth / 60 s
    put("legit_smooth", p.tau and 60 * p.tau, 1, 60)
    put("legit_semi_smooth", (p.tauFlick and 60 * p.tauFlick) or (p.tau and 42 * p.tau), 1, 60)
    -- the cap should only bind on the ballistic part, so a little under the measured peak
    put("legit_speed", p.vpeak and deg(p.vpeak) * 0.9, 30, 1440)
    -- legit_react starts when Aster locks, usually after you have already seen the enemy: only a share of it
    put("legit_react", p.reaction and p.reaction * S.share / 100, 0, 400)
    put("legit_switch", p.reactionHi, 0, 500)
    -- jitter is a two-axis RMS (sqrt 2 x the per-axis sigma); Legit.turn's wobble is rad(noise) * 2 * math.noise per axis,
    -- RMS about 0.4 x legit_noise on each
    put("legit_noise", p.jitter and deg(p.jitter) / math.sqrt(2) / 0.4, 0, 3)
    put("legit_deadzone", p.clickErr, 0, 30)
    if S.opts.fov then
        put("legit_fov", p.settle and 1.15 * p.settle, 10, 800)
        put("legit_semi_fov", p.settleFlick and 1.15 * p.settleFlick, 10, 800)
    end
    if S.opts.silent then put("legit_silent_chance", p.accuracy and 100 * p.accuracy, 1, 100) end
    if S.opts.trig then put("trig_delay", p.clickLag, 0, 300) end
    return out
end

-- left column of the result card, by group: label, profile field, unit, display scale
Legit.Calib.METRICS = {
    { "Reaction", { { "Reaction time", "reaction", " ms" }, { "Time to target", "acquire", " ms" }, { "Click delay", "clickLag", " ms" } } },
    { "Movement", { { "Peak speed", "vpeak", " px/s" }, { "Overshoot", "over", "%" }, { "Path bend", "bow", "%", 100 }, { "Settle time", "settleTime", " ms" } } },
    { "Precision", { { "Hit rate", "accuracy", "%", 100 }, { "Click offset", "clickErr", " px" }, { "Hand jitter", "jitter", " px" } } },
    { "Tracking", { { "Time on target", "trackOn", "%", 100 }, { "Lag", "lag", " ms", 1000 } } },
}

-- { label, text } rows; a group heading is { NAME } and only appears when the group has a value
function Legit.Calib.metrics(p)
    local rows = {}
    for _, group in ipairs(Legit.Calib.METRICS) do
        local first = #rows + 1
        for _, spec in ipairs(group[2]) do
            local value = p[spec[2]]
            if value ~= nil then rows[#rows + 1] = { spec[1], Legit.Calib.fmt(value * (spec[4] or 1)) .. spec[3] } end
        end
        if #rows >= first then table.insert(rows, first, { string.upper(group[1]) }) end
    end
    return rows
end

function Legit.Calib.encode(p)
    local ok, at = pcall(os.date, "%Y-%m-%d %H:%M")
    local parts = { "v=2", "at=" .. (ok and type(at) == "string" and at or "?"), "plan=" .. tostring(p.plan), "seed=" .. tostring(p.seed), "hit=" .. p.hits .. "/" .. p.trials }
    for _, field in ipairs(Legit.Calib.FIELDS) do
        local value = p[field[2]]
        if type(value) == "number" then parts[#parts + 1] = field[1] .. "=" .. string.format("%.4g", value) end
    end
    return table.concat(parts, ";")
end

function Legit.Calib.decode(text)
    local out = {}
    for key, value in string.gmatch(tostring(text or ""), "([%w_]+)=([^;]*)") do out[key] = value end
    return out
end

function Legit.Calib.describe(text)
    local d = Legit.Calib.decode(text)
    if not d.at then return "Last course: not run yet" end
    local react = tonumber(d.rt)
    return string.format("Last course: %s, %s hit%s", d.at, tostring(d.hit), react and (", " .. math.floor(react + 0.5) .. " ms reaction") or "")
end

function Legit.Calib.refresh()
    local C = Legit.Calib
    if not C.label then return end
    local text = C.session and "Last course: running" or C.describe(C.lastProfile or flag("legit_calib_profile", ""))
    pcall(C.label.SetText, C.label, text)
end

-- a config load replaces the saved profile; show that one
function Legit.Calib.onProfile()
    Legit.Calib.lastProfile = nil
    Legit.Calib.refresh()
end

function Legit.Calib.set(name, value)
    local option = Options[name] or Toggles[name]
    if option then pcall(option.SetValue, option, value) end
end

-- the same parent order Icons.container uses
function Legit.Calib.sink()
    if Compat.setidentity then pcall(Compat.setidentity, 7) end
    local parents = {}
    pcall(function() parents[#parents + 1] = Compat.cloneref(game:GetService("CoreGui")) end)
    pcall(function() local hui = Compat.hui() if hui then parents[#parents + 1] = hui end end)
    for _, parent in ipairs(parents) do
        local gui
        local ok = pcall(function()
            gui = Instance.new("ScreenGui")
            gui.Name, gui.DisplayOrder, gui.IgnoreGuiInset, gui.ResetOnSpawn = Util.randomName(), 120, true, false
            -- Modal frees the cursor and the button eats every click, so nothing reaches the game or the menu
            local button = Instance.new("TextButton")
            button.Name, button.Text, button.AutoButtonColor, button.BorderSizePixel = Util.randomName(), "", false, 0
            button.Active, button.Modal, button.Size = true, true, UDim2.fromScale(1, 1)
            button.BackgroundColor3, button.BackgroundTransparency = BLACK, 0.55
            button.Parent = gui
            gui.Parent = parent
        end)
        if ok and gui and gui.Parent then return gui end
        if gui then pcall(function() gui:Destroy() end) end
    end
    return nil
end

function Legit.Calib.add(list, kind, props)
    props.ZIndex = props.ZIndex or Legit.Calib.Z
    local object = Draw.new(kind, props)
    list[#list + 1] = object
    return object
end

function Legit.Calib.text(list, x, y, value, color, size, center)
    return Legit.Calib.add(list, "Text", { Text = value, Position = Vector2.new(x, y), Color = color or WHITE, Size = size or 14, Font = 2,
        Center = center == true, Outline = true, OutlineColor = BLACK, Visible = true, ZIndex = Legit.Calib.Z + 2 })
end

function Legit.Calib.box(list, x, y, w, h, color, filled, alpha)
    return Legit.Calib.add(list, "Square", { Position = Vector2.new(x, y), Size = Vector2.new(w, h), Color = color, Filled = filled == true,
        Thickness = 1, Transparency = alpha or 1, Visible = true, ZIndex = Legit.Calib.Z + 1 })
end

-- a clickable rect drawn into `list`; S.buttons is what a click is tested against
function Legit.Calib.button(S, list, x, y, w, h, label, fn, enabled)
    local C = Legit.Calib
    local color = enabled == false and C.DIM or C.accent()
    C.box(list, x, y, w, h, C.BG, true, 0.95)
    C.box(list, x, y, w, h, color, false)
    C.text(list, x + w / 2, y + h / 2 - 7, label, enabled == false and C.DIM or WHITE, 14, true)
    if enabled ~= false then S.buttons[#S.buttons + 1] = { x = x, y = y, w = w, h = h, fn = fn } end
end

function Legit.Calib.press(S, x, y)
    for _, b in ipairs(S.buttons) do
        if x >= b.x and x <= b.x + b.w and y >= b.y and y <= b.y + b.h then
            b.fn()
            return true
        end
    end
    return false
end

function Legit.Calib.start(plan)
    local C = Legit.Calib
    local rounds = C.PLANS[plan]
    if not rounds then return end
    if C.session then return UI.notify("Calibrate: a course is already running", 4, "warn") end
    if not Draw.hasApi then return UI.notify("Calibrate needs the Drawing API, which this executor does not have", 5, "warn") end
    -- deployed, a click would also reach the gun and you could be shot mid-course
    if Game.localAlive() then return UI.notify("Calibrate only runs while you are not deployed (menu, lobby or spectating)", 5, "warn") end
    local ok, problem = pcall(C.open, plan, rounds)
    if not ok then
        Util.note("calib-open" .. tostring(problem), "calibrate:", problem)
        C.close(true, true)
        UI.notify("Calibrate could not start: " .. tostring(problem), 5, "warn")
    end
end

function Legit.Calib.open(plan, rounds)
    local C = Legit.Calib
    local vw, vh = C.view()
    local seed = (os.time() * 7919 + math.floor(os.clock() * 1000)) % 2147483647
    local rng = Random.new(seed)
    local S = {
        plan = plan, seed = seed, rng = rng, queue = C.queue(rounds, rng), trials = {}, index = 0, hits = 0,
        conns = {}, draw = {}, card = {}, pings = {}, buttons = {}, muted = {}, phase = nil, at = 0,
        fov = C.hipFov(), vw = vw, vh = vh, share = math.clamp(flag("legit_calib_share", 60), 0, 100), opts = { fov = false, silent = false, trig = false },
        icon = UserInputService.MouseIconEnabled, behavior = UserInputService.MouseBehavior,
    }
    C.session = S
    S.gui = C.sink()
    if not S.gui then error("no gui container for the click sink", 0) end
    for _, name in ipairs(C.MUTE) do
        local toggle = Toggles[name]
        if toggle and toggle.Value == true then
            S.muted[#S.muted + 1] = name
            C.set(name, false)
        end
    end
    S.window = Util.menuOpen()
    if S.window then LibWindow:Toggle(false) end

    local accent = C.accent()
    S.title = C.text(S.draw, vw / 2, 18, "", WHITE, 16, true)
    S.hint = C.text(S.draw, vw / 2, 40, "Aim and click like you would in a match. Esc stops the course", C.DIM, 13, true)
    S.count = C.text(S.draw, vw / 2, vh / 2 - 30, tostring(C.COUNTDOWN), WHITE, 56, true)
    S.fill = C.add(S.draw, "Circle", { NumSides = 48, Filled = true, Color = accent, Transparency = 0.85, Visible = false })
    S.edge = C.add(S.draw, "Circle", { NumSides = 48, Filled = false, Thickness = 2, Color = WHITE, Transparency = 0.8, Visible = false, ZIndex = C.Z + 1 })
    S.dot = C.add(S.draw, "Circle", { NumSides = 16, Filled = true, Color = C.BG, Radius = 3, Visible = false, ZIndex = C.Z + 1 })
    S.cancelDraw = {}
    C.button(S, S.cancelDraw, vw - 106, 12, 90, 26, "Cancel", function() C.cancel() end)
    C.go(S, "count", os.clock())

    S.conns[#S.conns + 1] = UserInputService.InputBegan:Connect(function(input) Util.guard("calib-input", C.input, input) end)
    S.conns[#S.conns + 1] = RunService.RenderStepped:Connect(function()
        local ok, problem = pcall(C.frame)
        if not ok then
            Util.note("calib-frame" .. tostring(problem), "calibrate:", problem)
            C.close(true, true)
            UI.notify("Calibrate stopped: " .. tostring(problem), 5, "warn")
        end
    end)
    for _, conn in ipairs(S.conns) do Util.track(conn) end
    C.status(S)
    C.refresh()
end

function Legit.Calib.status(S)
    local total = #S.queue
    S.title.Text = string.format("[%s]  %d of %d  |  hits: %d", S.plan, math.min(S.index, total), total, S.hits)
end

function Legit.Calib.ping(S, x, y, color)
    local ring = Draw.new("Circle", { NumSides = 32, Filled = false, Thickness = 2, Color = color, Position = Vector2.new(x, y), Radius = 6, Visible = true, ZIndex = Legit.Calib.Z + 3 })
    S.pings[#S.pings + 1] = { object = ring, born = os.clock() }
end

function Legit.Calib.stepPings(S, now)
    for index = #S.pings, 1, -1 do
        local entry = S.pings[index]
        local k = (now - entry.born) / 0.35
        if k >= 1 then
            Draw.remove(entry.object)
            table.remove(S.pings, index)
        else
            entry.object.Radius, entry.object.Transparency = 6 + 22 * Util.ease.outCubic(k), 1 - k
        end
    end
end

function Legit.Calib.showTarget(S, trial)
    local at = Vector2.new(trial.x, trial.y)
    S.fill.Position, S.fill.Radius, S.fill.Visible = at, trial.r, true
    S.edge.Position, S.edge.Radius, S.edge.Visible = at, trial.r, true
    S.dot.Position, S.dot.Radius, S.dot.Visible = at, math.max(2, trial.r * 0.2), true
end

function Legit.Calib.hideTarget(S)
    S.fill.Visible, S.edge.Visible, S.dot.Visible = false, false, false
end

function Legit.Calib.spawn(S, now)
    local C = Legit.Calib
    S.index = S.index + 1
    local spec = S.queue[S.index]
    local mouse = UserInputService:GetMouseLocation()
    local vw, vh = C.view()
    local trial = { kind = spec.kind, life = spec.life, t0 = now, hit = false, shots = 0, samples = { { 0, mouse.X, mouse.Y } } }
    if spec.kind == "moving" then
        trial.r, trial.motion = C.curve(spec, S.rng, vw, vh)
        trial.x, trial.y = C.targetAt(trial, 0)
    else
        trial.x, trial.y, trial.r = C.place(spec, S.rng, mouse.X, mouse.Y, vw, vh)
    end
    S.trial = trial
    C.showTarget(S, trial)
    C.status(S)
end

function Legit.Calib.sample(S, now)
    local C, trial = Legit.Calib, S.trial
    local t = now - trial.t0
    local mouse = UserInputService:GetMouseLocation()
    trial.samples[#trial.samples + 1] = { t, mouse.X, mouse.Y }
    if trial.motion then
        trial.x, trial.y = C.targetAt(trial, t)
        C.showTarget(S, trial)
    end
    -- reach-to-click delay counts from the last time the cursor came onto the target
    if C.dist(mouse.X, mouse.Y, trial.x, trial.y) <= trial.r then
        trial.enteredAt = trial.enteredAt or t
    else
        trial.enteredAt = nil
    end
    if t >= trial.life then C.advance(S, now) end
end

function Legit.Calib.click(S, x, y)
    local C, trial = Legit.Calib, S.trial
    if not trial then return end
    trial.shots = trial.shots + 1
    local offset = C.dist(x, y, trial.x, trial.y)
    if offset > trial.r then
        C.ping(S, x, y, C.BAD)
        return
    end
    local t = os.clock() - trial.t0
    trial.hit, trial.clickErr, trial.clickLag = true, offset, trial.enteredAt and math.max(0, t - trial.enteredAt) or 0
    S.hits = S.hits + 1
    C.ping(S, trial.x, trial.y, C.GOOD)
    C.advance(S, os.clock())
end

-- the trial's exit: keep it, clear the target
function Legit.Calib.store(S)
    S.trials[#S.trials + 1] = S.trial
    S.trial = nil
    Legit.Calib.hideTarget(S)
    Legit.Calib.status(S)
end

function Legit.Calib.advance(S, now)
    Legit.Calib.go(S, S.index >= #S.queue and "result" or "gap", now)
end

function Legit.Calib.finish(S)
    local C = Legit.Calib
    S.title.Visible, S.hint.Visible, S.count.Visible = false, false, false
    for _, object in ipairs(S.cancelDraw) do Draw.remove(object) end
    S.cancelDraw = {}
    S.profile = C.analyse(S)
    C.lastProfile = C.encode(S.profile)
    C.paint(S)
    C.refresh()
end

-- count -> gap -> trial -> gap ... -> result. Legit.Calib.go runs exit/enter on a switch, Legit.Calib.frame runs tick
Legit.Calib.PHASES = {
    count = {
        enter = function(S, now) S.at = now + Legit.Calib.COUNTDOWN end,
        tick = function(S, now)
            local left = S.at - now
            if left > 0 then S.count.Text = tostring(math.ceil(left)) else Legit.Calib.go(S, "gap", now) end
        end,
        exit = function(S) S.count.Visible = false end,
    },
    gap = {
        enter = function(S, now) S.at = now + Legit.Calib.pick(S.rng, Legit.Calib.PAUSE) end,
        tick = function(S, now) if now >= S.at then Legit.Calib.go(S, "trial", now) end end,
    },
    trial = {
        enter = function(S, now) Legit.Calib.spawn(S, now) end,
        tick = function(S, now) Legit.Calib.sample(S, now) end,
        exit = function(S) Legit.Calib.store(S) end,
    },
    result = { enter = function(S) Legit.Calib.finish(S) end },
}

function Legit.Calib.go(S, name, now)
    local from, to = Legit.Calib.PHASES[S.phase], Legit.Calib.PHASES[name]
    if from and from.exit then from.exit(S, now) end
    S.phase = name
    if to.enter then to.enter(S, now) end
end

-- the result card; rebuilt whenever an opt-in or the reaction share changes
function Legit.Calib.paint(S)
    local C = Legit.Calib
    for _, object in ipairs(S.card) do Draw.remove(object) end
    S.card, S.buttons = {}, {}
    local list, p = S.card, S.profile
    local values = C.values(S)
    local metrics = C.metrics(p)
    local ROW, W = 18, 560
    -- right column at most: core rows, 3 opt-ins with their 4 rows, the share row and two gaps
    local rows = math.max(#metrics, #C.ROWS + 9)
    local H = 88 + rows * ROW + 56
    local vw, vh = C.view()
    local x0, y0 = math.floor((vw - W) / 2), math.floor((vh - H) / 2)
    local accent = C.accent()
    C.box(list, x0, y0, W, H, C.BG, true, 0.96)
    C.box(list, x0, y0, W, H, accent, false)
    C.text(list, x0 + 16, y0 + 12, "COURSE DONE", C.DIM, 12)
    C.text(list, x0 + 16, y0 + 30, string.format("%d / %d targets hit (%s run)", p.hits, p.trials, S.plan), WHITE, 16)
    C.text(list, x0 + 16, y0 + 62, "MEASURED", C.DIM, 12)
    C.text(list, x0 + 260, y0 + 62, values and "FLAG CHANGES (now -> new)" or "TOO LITTLE DATA", values and C.DIM or C.BAD, 12)
    for index, row in ipairs(metrics) do
        local y = y0 + 80 + (index - 1) * ROW
        if row[2] == nil then
            C.text(list, x0 + 16, y + 2, row[1], accent, 12)
        else
            C.text(list, x0 + 24, y, row[1], C.DIM, 14)
            C.text(list, x0 + 140, y, row[2], WHITE, 14)
        end
    end

    local x1, y = x0 + 260, y0 + 80
    local function change(spec, on)
        local new = values and values[spec[1]]
        if new == nil and on then return end
        local old = flag(spec[1])
        local text = C.fmt(old) .. " -> " .. (new ~= nil and C.fmt(new) or "-") .. spec[3]
        C.text(list, x1 + (on == nil and 0 or 22), y, spec[2], C.DIM, 14)
        C.text(list, x1 + 140, y, text, on == false and C.DIM or (new ~= nil and new ~= old and C.GOOD or WHITE), 14)
        y = y + ROW
    end
    if values then
        for _, spec in ipairs(C.ROWS) do
            if values[spec[1]] ~= nil then change(spec) end
        end
        y = y + 6
        for index, opt in ipairs(C.OPTS) do
            local on = S.opts[opt.id]
            local toggle = function() C.toggleOpt(S, opt.id) end
            C.box(list, x1, y + 2, 13, 13, on and accent or C.DIM, on, 1)
            S.buttons[#S.buttons + 1] = { x = x1, y = y, w = 140, h = ROW, fn = toggle }
            C.text(list, x1 + 22, y, index .. "  " .. opt.label, on and WHITE or C.DIM, 14)
            y = y + ROW
            if on then
                for _, spec in ipairs(opt.rows) do change(spec, true) end
            end
        end
        y = y + 6
        C.text(list, x1, y, "Reaction share", C.DIM, 14)
        C.text(list, x1 + 140, y, C.fmt(S.share) .. "%", WHITE, 14)
        C.button(S, list, x1 + 200, y - 1, 22, 18, "-", function() C.shift(S, -5) end)
        C.button(S, list, x1 + 228, y - 1, 22, 18, "+", function() C.shift(S, 5) end)
    else
        C.text(list, x1, y, string.format("Needs %d hits and %d timed reaches", C.HITS_MIN, C.LEAST.reaction), C.DIM, 14)
        C.text(list, x1, y + ROW, string.format("(got %d and %d). No changes to apply", p.hits, p.reacts), C.DIM, 14)
        C.text(list, x1, y + ROW * 2, "Start moving after a target shows", C.DIM, 14)
    end

    local by = y0 + H - 40
    C.text(list, x0 + 16, by + 6, values and "[Enter] apply  [Esc] drop  [1-3] extras  [L/R] share" or "[Esc] close", C.DIM, 12)
    C.button(S, list, x0 + W - 216, by, 96, 26, "Apply", function() C.apply(S) end, values ~= nil)
    C.button(S, list, x0 + W - 112, by, 96, 26, "Discard", function() C.discard() end)
end

function Legit.Calib.toggleOpt(S, id)
    S.opts[id] = not S.opts[id]
    Legit.Calib.paint(S)
end

function Legit.Calib.shift(S, delta)
    S.share = math.clamp(S.share + delta, 0, 100)
    Legit.Calib.set("legit_calib_share", S.share)
    Legit.Calib.paint(S)
end

function Legit.Calib.input(input)
    local C, S = Legit.Calib, Legit.Calib.session
    if not S then return end
    local key = input.KeyCode
    if input.UserInputType == Enum.UserInputType.MouseButton1 then
        local mouse = UserInputService:GetMouseLocation()
        if C.press(S, mouse.X, mouse.Y) then return end
        if S.phase == "trial" then C.click(S, mouse.X, mouse.Y) end
    elseif key == Enum.KeyCode.Escape then
        if S.phase == "result" then C.discard() else C.cancel() end
    elseif S.phase == "result" then
        if key == Enum.KeyCode.Return or key == Enum.KeyCode.KeypadEnter then
            C.apply(S)
        elseif key == Enum.KeyCode.Left or key == Enum.KeyCode.Right then
            C.shift(S, key == Enum.KeyCode.Left and -5 or 5)
        else
            for _, opt in ipairs(C.OPTS) do
                if key == opt.key then C.toggleOpt(S, opt.id) end
            end
        end
    end
end

function Legit.Calib.frame()
    local C, S = Legit.Calib, Legit.Calib.session
    if not S then return end
    local now = os.clock()
    UserInputService.MouseBehavior = Enum.MouseBehavior.Default
    UserInputService.MouseIconEnabled = true
    if Util.menuOpen() then LibWindow:Toggle(false) end
    if Game.localAlive() then return C.cancel("you deployed") end
    C.stepPings(S, now)
    local phase = C.PHASES[S.phase]
    if phase and phase.tick then phase.tick(S, now) end
end

-- `flags` puts the muted features back, `window` reopens the menu if the course closed it
function Legit.Calib.close(flags, window)
    local C = Legit.Calib
    local S = C.session
    if not S then return end
    C.session = nil
    for _, conn in ipairs(S.conns) do pcall(function() conn:Disconnect() end) end
    for _, list in ipairs({ S.draw, S.card, S.cancelDraw or {} }) do
        for _, object in ipairs(list) do Draw.remove(object) end
    end
    for _, entry in ipairs(S.pings) do Draw.remove(entry.object) end
    if S.gui then pcall(function() S.gui:Destroy() end) end
    pcall(function()
        UserInputService.MouseIconEnabled = S.icon
        UserInputService.MouseBehavior = S.behavior
    end)
    if flags then
        for _, name in ipairs(S.muted) do C.set(name, true) end
    end
    if window and S.window then pcall(function() LibWindow:Toggle(true) end) end
    C.refresh()
end

function Legit.Calib.cancel(why)
    Legit.Calib.close(true, true)
    UI.notify("Calibrate cancelled" .. (why and (": " .. why) or ""), 4)
end

function Legit.Calib.discard()
    Legit.Calib.close(true, true)
    UI.notify("Calibrate: closed, settings untouched", 4)
end

function Legit.Calib.apply(S)
    local C = Legit.Calib
    local values = S.phase == "result" and C.values(S)
    if not values then return end
    local before = { legit_calib_profile = flag("legit_calib_profile", "") }
    for name in pairs(values) do before[name] = flag(name) end
    -- muted features come back first so the written values land on a settled menu
    C.close(true, true)
    local count = 0
    for name, value in pairs(values) do
        C.set(name, value)
        count = count + 1
    end
    C.set("legit_calib_profile", C.encode(S.profile))
    C.undo = before
    C.refresh()
    UI.notify("Calibrate: " .. count .. " aim settings applied. Undo last apply puts them back", 5)
end

function Legit.Calib.revert()
    local C = Legit.Calib
    if not C.undo then return UI.notify("Calibrate: nothing to undo", 4, "warn") end
    local count = 0
    for name, old in pairs(C.undo) do
        if old ~= nil then
            C.set(name, old)
            count = count + 1
        end
    end
    C.undo = nil
    C.refresh()
    UI.notify("Calibrate: " .. count .. " settings put back", 4)
end

Util.onUnload(function()
    Legit.Calib.close(true, false)
    Legit.Calib.label = nil
end)

-- Weapons > Other > Auto semi runtime. Needs "GameClock" in OPTIONAL.
-- While the fire button is held on a semi weapon, re-presses through the weapon's own shoot(false) + shoot(true), the
-- same calls processInputUp/Down make. Every round still goes through fireRound, so the game's gate (_nextShot,
-- _disableUntil, the chamber state) decides when it leaves; this only picks a press cadence at or below the legal rate.
Trigger.semi = { weapon = nil, held = false, last = 0, roll = 0 }

-- "semi", "burst" or nil when this weapon and fire mode must be left alone
function Trigger.semi.kind(weapon)
    local ok, mode = pcall(weapon.getFiremode, weapon)
    if not ok then return nil end
    -- burstcam keeps _burst across a release and loosefiring ignores the release, so a press pair does not re-arm
    if Game.stat(weapon, "burstcam") or Game.stat(weapon, "loosefiring") then return nil end
    local kind
    if mode == 1 or mode == "SINGLE" or mode == "DOUBLE" then
        kind = "semi"
    elseif type(mode) == "number" and mode > 1 and flag("wmod_autosemi_burst", false) and not Game.stat(weapon, "burstlock") then
        kind = "burst"
    else
        -- true (auto, including the mode Force full auto adds), BINARY (fires on release: double shots), SWITCH
        return nil
    end
    if flag("wmod_autosemi_only", true) then
        -- the data before Weapons mods, so the auto mode Force full auto appends does not count
        local orig = Game.wmods and Game.wmods.pristine[weapon._weaponData]
        local modes = orig and orig.firemodes or Game.stat(weapon, "firemodes")
        if type(modes) ~= "table" or table.find(modes, true) then return nil end
    end
    return kind
end

-- seconds between presses the game itself allows (FirearmObject.fireRound)
function Trigger.semi.spacing(weapon, kind)
    local rate
    if Game.aiming(weapon) then
        local ok, aimed = pcall(weapon.getActiveAimStat, weapon, "aimedfirerate")
        if ok and type(aimed) == "number" and aimed > 0 then rate = aimed end
    end
    if not rate then
        local ok, value = pcall(weapon.getFirerate, weapon)
        if ok and type(value) == "number" and value > 0 then rate = value end
    end
    if not rate then return nil end
    local shot, mode = 60 / rate, weapon:getFiremode()
    local cap = Game.stat(weapon, "firecap")
    -- after the last round of a press fireRound waits 60 / firecap instead, except in mode 1
    local rest = type(cap) == "number" and cap > 0 and mode ~= 1 and math.max(shot, 60 / cap) or shot
    if kind == "burst" then return (mode - 1) * shot + rest end
    return rest
end

function Trigger.semi.ready(weapon)
    if not (type(weapon._magCount) == "number" and weapon._magCount > 0) then return false end
    local ok, busy = pcall(function() return weapon:isReloading() or weapon:isEquipping() end)
    if not ok or busy then return false end
    -- also holds bolt and pump actions (mode 1) until the next round is chambered
    local okState, chambered = pcall(weapon.isState, weapon, "chambered")
    if not (okState and chambered) then return false end
    local clock = Game.mods.GameClock
    if type(clock) == "table" and type(clock.getTime) == "function" then
        -- _nextShot and _disableUntil are GameClock time, not os.clock
        local okTime, time = pcall(clock.getTime)
        if okTime and type(time) == "number" and (time < (tonumber(weapon._nextShot) or 0) or time < (tonumber(weapon._disableUntil) or 0)) then return false end
    end
    return true
end

-- the "Shoot Weapon" action follows a rebound fire key; mouse 1 is the fallback
function Trigger.semi.holding()
    local binds = Game.mods.ActionBindInterface
    if type(binds) == "table" and type(binds.isInputActionDown) == "function" then
        local ok, down = pcall(binds.isInputActionDown, "Shoot Weapon")
        if ok and type(down) == "boolean" then return down end
    end
    return UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1)
end

function Trigger.semi.press(weapon)
    if type(weapon.shoot) == "function" then
        pcall(weapon.shoot, weapon, false)
        pcall(weapon.shoot, weapon, true)
    elseif type(mouse1release) == "function" and type(mouse1press) == "function" then
        -- the button is physically held, so the synthetic release is pressed again at once
        pcall(mouse1release)
        pcall(mouse1press)
    end
end

function Trigger.semi.reset()
    Trigger.semi.weapon, Trigger.semi.held = nil, false
end

function Legit.stepAutoSemi(now)
    local S = Trigger.semi
    if not flag("wmod_autosemi", false) or Util.menuOpen() or Util.typing() then return S.reset() end
    local weapon = Game.weapon()
    if not (weapon and Game.isFirearm(weapon)) then return S.reset() end
    if weapon ~= S.weapon then S.weapon, S.held = weapon, false end
    local held = S.holding()
    -- the triggerbot's own mouse1press reads as a hold; one trigger tap must stay one shot unless asked for
    if held and Trigger.down and not flag("wmod_autosemi_trig", false) then held = false end
    if not held then
        S.held = false
        return
    end
    if not S.held then
        -- the first shot of a hold is the player's own press
        S.held, S.last, S.roll = true, now, math.random()
        return
    end
    local kind = S.kind(weapon)
    if not kind then return end
    local base = S.spacing(weapon, kind)
    if not base then return end
    -- the cap stretches the legal interval; jitter only ever adds delay
    local cap = math.clamp(flag("wmod_autosemi_cap", 100), 25, 100) / 100
    local jitter = math.clamp(flag("wmod_autosemi_jitter", 10), 0, 30) / 100
    if now - S.last < base / cap + base * jitter * S.roll then return end
    if not S.ready(weapon) then return end
    S.press(weapon)
    S.last, S.roll = now, math.random()
end

Util.onUnload(Trigger.semi.reset)

function Game.camoDatabase()
    if Game.camoDb then return Game.camoDb end
    local ok, database = pcall(function()
        local storage = game:GetService("ReplicatedStorage")
        local content = storage:FindFirstChild("Content")
        local production = content and content:FindFirstChild("ProductionContent")
        local module = production and production:FindFirstChild("CamoDatabase")
        return module and require(module)
    end)
    if ok and type(database) == "table" and next(database) ~= nil then Game.camoDb = database end
    return Game.camoDb
end

function Game.contentFolders(name)
    local found = {}
    pcall(function()
        local root = game:GetService("ReplicatedStorage"):FindFirstChild("Content")
        for _, folder in ipairs({ "ProductionContent", "TestContent" }) do
            local holder = root and root:FindFirstChild(folder)
            local database = holder and holder:FindFirstChild(name)
            if database then found[#found + 1] = database end
        end
    end)
    return found
end

local Knife = { classes = { "ONE HAND BLADE", "TWO HAND BLADE", "ONE HAND BLUNT", "TWO HAND BLUNT" } }

function Knife.list()
    local content = Game.mods.ContentInterface
    if not (content and type(content.getWeaponListFromClass) == "function") then return {} end
    local seen, names = {}, {}
    for _, class in ipairs(Knife.classes) do
        local ok, list = pcall(content.getWeaponListFromClass, class)
        if ok and type(list) == "table" then
            for _, name in ipairs(list) do
                if type(name) == "string" and not seen[name] then
                    seen[name] = true
                    names[#names + 1] = name
                end
            end
        end
    end
    table.sort(names)
    if #names > 0 then Knife.set = seen end
    return names
end

function Knife.isKnife(name)
    if not Knife.set then Knife.list() end
    return Knife.set ~= nil and Knife.set[name] == true
end

function Knife.valid(name)
    local content = Game.mods.ContentInterface
    if not (content and type(name) == "string") then return false end
    local okModel, model = pcall(content.getWeaponModel, name)
    local okData, data = pcall(content.getWeaponData, name)
    return okModel and typeof(model) == "Instance" and okData and type(data) == "table"
end

function Knife.skinNames()
    local names = {}
    local database = Game.camoDatabase()
    if database then
        for name in pairs(database) do
            if type(name) == "string" then names[#names + 1] = name end
        end
    end
    table.sort(names)
    return names
end

function Knife.items()
    local items = { "Default" }
    for _, name in ipairs(Knife.list()) do items[#items + 1] = name end
    return items
end

function Knife.skinItems()
    local items = { "Default", "None" }
    for _, name in ipairs(Knife.skinNames()) do items[#items + 1] = name end
    return items
end

function Knife.camo(name, skin)
    if skin == "None" then return {} end
    local sets = Game.mods.SkinCaseUtils
    if sets and type(sets.getSkinDataset) == "function" then
        local ok, data = pcall(sets.getSkinDataset, skin)
        if not (ok and type(data) == "table") then return nil end
    end
    local content = Game.mods.ContentInterface
    local okSlots, slots = pcall(content.getCamoSlots, name)
    if not (okSlots and type(slots) == "table") then return nil end
    local camo = {}
    for _, tag in pairs(slots) do camo[tag] = { Name = skin } end
    return camo
end

function Knife.ownLoadout(loadout)
    local utils, data = Game.mods.ActiveLoadoutUtils, Game.mods.PlayerDataClientInterface
    if not (utils and data) then return true end
    local ok, current = pcall(function() return utils.getActiveLoadoutData(data.getPlayerData()) end)
    return not ok or current == loadout
end

function Knife.swap(loadout)
    if not flag("misc_knife_on", false) or type(loadout) ~= "table" then return nil end
    local choice, skin = flag("misc_knife", "Default"), flag("misc_knife_skin", "Default")
    if choice == "Default" and skin == "Default" then return nil end
    if not Knife.ownLoadout(loadout) then return nil end
    local real = type(loadout.Knife) == "table" and loadout.Knife or nil
    local name = choice ~= "Default" and choice or (real and real.Name)
    if not Knife.valid(name) then return nil end
    local knife = {}
    if real then
        for key, value in pairs(real) do knife[key] = value end
    end
    knife.Name = name
    if choice ~= "Default" then knife.Attachments = {} end
    local own = Knife.override and Knife.override(name, knife.Camo)
    if own then
        knife.Camo = own
    elseif skin ~= "Default" then
        local camo = Knife.camo(name, skin)
        if camo then knife.Camo = camo end
    end
    local copy = {}
    for key, value in pairs(loadout) do copy[key] = value end
    copy.Knife = knife
    return copy
end

function Knife.filterSend(method, slot, name)
    if method ~= "changeWeapon" and method ~= "equipWeaponLoadout" then return false end
    if not flag("misc_knife_unlock", false) or not Knife.isKnife(name) then return false end
    local interface, owns = Game.mods.PlayerDataClientInterface, Knife.realOwns
    if not (interface and owns) then return false end
    local ok, owned = pcall(function() return owns(interface.getPlayerData(), name) end)
    return ok and not owned
end

Game.filterSend = Knife.filterSend

function Knife.syncUI()
    local names = Knife.list()
    if #names == 0 then return false end
    for flagName, items in pairs({ misc_knife = Knife.items(), misc_knife_skin = Knife.skinItems() }) do
        local option = Options[flagName]
        if option and type(option.SetValues) == "function" then
            local current = option.Value
            pcall(option.SetValues, option, items)
            if current and table.find(items, current) then pcall(option.SetValue, option, current) end
        end
    end
    Knife.synced = true
    return true
end

function Knife.hook()
    local spawner = Game.mods.CharacterObject
    if not Game.hooked.knifeSpawn and type(spawner) == "table" then
        Game.hooked.knifeSpawn = Util.hook(spawner, "new", function(original)
            return function(root, direction, loadout, ...)
                local ok, swapped = pcall(Knife.swap, loadout)
                if ok and swapped then loadout = swapped end
                return original(root, direction, loadout, ...)
            end
        end)
    end
    local data = Game.mods.PlayerDataUtils
    if not Game.hooked.knifeOwn and type(data) == "table" then
        Game.hooked.knifeOwn = Util.hook(data, "ownsWeapon", function(original)
            Knife.realOwns = original
            return function(playerData, name, ...)
                if flag("misc_knife_unlock", false) and Knife.isKnife(name) then return true end
                return original(playerData, name, ...)
            end
        end)
    end
    if not Knife.synced then Knife.syncUI() end
end

local Local = { recs = setmetatable({}, { __mode = "k" }), textures = {}, names = {}, idle = { specs = {}, rm = {} }, cats = { "arm", "glove", "cloth", "gun" } }

Local.materials = { "ForceField", "Plastic", "SmoothPlastic", "Neon", "Glass", "Metal", "Foil", "DiamondPlate", "CorrodedMetal", "Ice", "Glacier", "Marble", "Granite", "Wood", "Fabric", "Leather", "Rubber", "Sand", "Concrete", "Slate" }

for _, entry in ipairs({
    { "None", "" }, { "Webbed", "rbxassetid://2179243880" }, { "Pixelated", "rbxassetid://140652787" }, { "Swirl", "rbxassetid://8133639623" },
    { "Shield", "rbxassetid://361073795" }, { "Bubbles", "rbxassetid://1461576423" }, { "Matrix", "rbxassetid://10713189068" },
    { "Honeycomb", "rbxassetid://179898251" }, { "Clouds", "rbxassetid://5176277457" }, { "Galaxy", "rbxassetid://1120738433" },
    { "Stars", "rbxassetid://598201818" }, { "Wires", "rbxassetid://14127933" }, { "Camo", "rbxassetid://3280937154" },
    { "Hexagon", "rbxassetid://6175083785" }, { "Particles", "rbxassetid://1133822388" }, { "Triangular", "rbxassetid://4504368932" },
    { "Wall", "rbxassetid://4271279" }, { "Scanning", "rbxassetid://5843010904" },
}) do
    Local.names[#Local.names + 1] = entry[1]
    Local.textures[entry[1]] = entry[2]
end

function Local.kindOf(object)
    local function is(class)
        local ok, result = pcall(function() return object:IsA(class) end)
        return ok and result == true
    end
    if is("MeshPart") then return "mesh" end
    if is("UnionOperation") then return "union" end
    if is("BasePart") then return "part" end
    if is("SpecialMesh") then return "smesh" end
    if is("Texture") or is("Decal") then return "decal" end
    return nil
end

function Local.armCategory(object, model)
    local node = object
    for _ = 1, 12 do
        if not node or node == model then break end
        local name = propGet(node, "Name")
        if name == "Sleeves" then return "cloth" end
        if name == "SkinTone" then return "arm" end
        node = propGet(node, "Parent")
    end
    return "glove"
end

Local.glassWords = { "glass", "lens", "reticle", "window", "screen", "hologram", "holo", "reflector", "crosshair" }
Local.sightWords = { "sight", "optic", "scope", "acog", "holo", "reflex", "thermal", "attachment" }

function Local.hasWord(name, words)
    if type(name) ~= "string" then return false end
    name = string.lower(name)
    for _, word in ipairs(words) do
        if string.find(name, word, 1, true) then return true end
    end
    return false
end

function Local.isGlass(object, model)
    if Local.hasWord(propGet(object, "Name"), Local.glassWords) then return true end
    if propGet(object, "Material") == Enum.Material.Glass then return true end
    local okKids, kids = pcall(function() return object:GetChildren() end)
    if okKids and type(kids) == "table" then
        for _, kid in ipairs(kids) do
            local okGui, gui = pcall(function() return kid:IsA("SurfaceGui") end)
            if okGui and gui then return true end
        end
    end
    local alpha = propGet(object, "Transparency")
    if type(alpha) == "number" and alpha >= 0.05 and alpha <= 0.99 then
        local node = propGet(object, "Parent")
        for _ = 1, 12 do
            if not node or node == model then break end
            if Local.hasWord(propGet(node, "Name"), Local.sightWords) then return true end
            node = propGet(node, "Parent")
        end
    end
    return false
end

function Local.isAperture(object)
    local name = propGet(object, "Name")
    if type(name) == "string" and string.sub(name, 1, 12) == "BlurAperture" then return true end
    local ok, inner, outer = pcall(function() return object:FindFirstChild("I1"), object:FindFirstChild("O1") end)
    if not (ok and inner and outer) then return false end
    local okBone, bone = pcall(function() return inner:IsA("Bone") end)
    return okBone and bone == true
end

function Local.apertures(weapon)
    local list = {}
    local components = weapon._activeComponents
    if type(components) ~= "table" then return list end
    for _, component in pairs(components) do
        local lens = type(component) == "table" and component._aperturelens
        local model = type(lens) == "table" and lens.model
        if model then list[#list + 1] = model end
    end
    return list
end

function Local.build(model, kind)
    local items = {}
    local ok, list = pcall(function() return model:GetDescendants() end)
    if not (ok and type(list) == "table") then return items end
    for _, object in ipairs(list) do
        local class = Local.kindOf(object)
        if class then
            local item = { inst = object, kind = class, cat = kind == "weapon" and "gun" or Local.armCategory(object, model) }
            if class == "decal" and item.cat == "gun" then
                local parent = propGet(object, "Parent")
                local parentName = propGet(parent, "Name")
                item.keep = type(parentName) == "string" and string.find(string.lower(parentName), "sight", 1, true) ~= nil
                if not item.keep and parent and parent ~= model then
                    local okPart, isPart = pcall(function() return parent:IsA("BasePart") end)
                    item.keep = okPart and isPart and Local.isGlass(parent, model) or false
                end
            elseif item.cat == "gun" and class == "mesh" and Local.isAperture(object) then
                item.aperture = true
            elseif item.cat == "gun" and (class == "part" or class == "mesh" or class == "union") and object ~= model and Local.isGlass(object, model) then
                item.glass = true
            end
            items[#items + 1] = item
        end
    end
    return items
end

function Local.snapshot(item)
    local object, orig = item.inst, {}
    if item.kind == "smesh" then
        orig.TextureId, orig.VertexColor = propGet(object, "TextureId"), propGet(object, "VertexColor")
        return orig
    end
    orig.Transparency = propGet(object, "Transparency")
    if type(orig.Transparency) ~= "number" then return nil end
    if item.kind == "decal" then return orig end
    orig.Material, orig.Color, orig.Reflectance = propGet(object, "Material"), propGet(object, "Color"), propGet(object, "Reflectance")
    if orig.Color == nil then return nil end
    if item.kind == "mesh" then orig.TextureID = propGet(object, "TextureID") end
    if item.kind == "union" then orig.UsePartColor = propGet(object, "UsePartColor") end
    return orig
end

function Local.setIf(object, prop, value)
    if value ~= nil and propGet(object, prop) ~= value then propSet(object, prop, value) end
end

function Local.writeTransparency(item, want, current)
    if want == nil or current == want then return end
    if want >= 1 or current < 1 or item.wrote == 1 then
        propSet(item.inst, "Transparency", want)
        item.wrote = want
    end
end

function Local.restoreItem(item)
    local object, orig = item.inst, item.orig
    item.orig = nil
    if not orig then return end
    if item.kind == "smesh" then
        Local.setIf(object, "TextureId", orig.TextureId)
        Local.setIf(object, "VertexColor", orig.VertexColor)
    else
        if item.wrote ~= nil and propGet(object, "Transparency") == item.wrote then propSet(object, "Transparency", orig.Transparency) end
        if item.kind ~= "decal" then
            Local.setIf(object, "Material", orig.Material)
            Local.setIf(object, "Color", orig.Color)
            Local.setIf(object, "Reflectance", orig.Reflectance)
            Local.setIf(object, "TextureID", orig.TextureID)
            Local.setIf(object, "UsePartColor", orig.UsePartColor)
        end
    end
    item.wrote = nil
end

function Local.applyItem(item, spec, hide, noglass, glassOff, interiorOff)
    if (item.glass or item.aperture) and not hide then
        local off
        if item.aperture then off = interiorOff else off = glassOff or (spec and noglass) end
        if not off then
            if item.orig then Local.restoreItem(item) end
            return
        end
        if item.orig == nil then item.orig = Local.snapshot(item) or false end
        local current = propGet(item.inst, "Transparency")
        if item.orig and type(current) == "number" then Local.writeTransparency(item, 1, current) end
        return
    end
    if not (hide or spec) then
        if item.orig then Local.restoreItem(item) end
        return
    end
    if item.orig == nil then item.orig = Local.snapshot(item) or false end
    local orig, object = item.orig, item.inst
    if not orig then return end
    if item.kind == "smesh" then
        if spec then
            Local.setIf(object, "TextureId", spec.texture)
            Local.setIf(object, "VertexColor", spec.vertex)
        end
        return
    end
    local current = propGet(object, "Transparency")
    if type(current) ~= "number" then return end
    if orig.Transparency >= 1 and current < 1 and item.wrote == nil then orig.Transparency = current end
    if item.kind == "decal" then
        if hide or not item.keep then Local.writeTransparency(item, 1, current) end
        return
    end
    if hide then
        Local.writeTransparency(item, 1, current)
        return
    end
    Local.setIf(object, "Material", spec.material)
    Local.setIf(object, "Color", spec.color)
    Local.setIf(object, "Reflectance", spec.refl)
    if item.kind == "mesh" then Local.setIf(object, "TextureID", spec.texture) end
    if item.kind == "union" then Local.setIf(object, "UsePartColor", true) end
    Local.writeTransparency(item, orig.Transparency < 1 and spec.alpha or nil, current)
end

function Local.spec(cat)
    local base = "local_" .. cat
    if not on(base) then return nil end
    local color = val(base .. "_color") or WHITE
    local materialName = val(base .. "_mat") or "ForceField"
    local okMaterial, material = pcall(function() return Enum.Material[materialName] end)
    if not (okMaterial and material) then return nil end
    local texture = ""
    if materialName == "ForceField" then texture = Local.textures[val(base .. "_tex") or "None"] or "" end
    return {
        color = color, alpha = Util.alpha(base .. "_color", 0), material = material, texture = texture,
        refl = val(base .. "_refl") or 0, vertex = Vector3.new(color.R, color.G, color.B),
    }
end

function Local.settings()
    local state = { specs = {}, any = false, rm = {
        armLeft = on("local_rm_larm") == true, armRight = on("local_rm_rarm") == true,
        clothLeft = on("local_rm_lsleeve") == true, clothRight = on("local_rm_rsleeve") == true,
        glove = on("local_rm_gloves") == true, gun = on("local_rm_gun") == true,
    } }
    state.noglass = on("local_gun_noglass") == true
    state.glassOff = on("local_noglass") == true
    state.interiorOff = on("local_noaperture") == true
    if state.glassOff or state.interiorOff then state.any = true end
    for _, cat in ipairs(Local.cats) do
        local spec = Local.spec(cat)
        state.specs[cat] = spec
        if spec then state.any = true end
    end
    for _, hidden in pairs(state.rm) do
        if hidden then state.any = true end
    end
    return state
end

function Local.styleRec(rec, state)
    for _, item in ipairs(rec.items) do
        local cat = item.cat
        local hide = state.rm[(cat == "glove" or cat == "gun") and cat or cat .. (rec.side or "")]
        Local.applyItem(item, state.specs[cat], hide, state.noglass, state.glassOff, state.interiorOff)
    end
end

function Local.track(model, kind, side, now)
    if not model then return end
    local rec = Local.recs[model]
    if not rec then
        rec = { kind = kind, side = side, items = Local.build(model, kind) }
        Local.recs[model] = rec
    end
    rec.seen = now
end

function Local.collect(now)
    local interface = Game.mods.CharacterInterface
    if not (interface and Game.localAlive()) then return end
    local ok, character = pcall(interface.getCharacterObject)
    if not (ok and type(character) == "table") then return end
    if type(character.getArmModels) == "function" then
        local okArms, left, right = pcall(character.getArmModels, character)
        if okArms then
            Local.track(left, "arm", "Left", now)
            Local.track(right, "arm", "Right", now)
        end
    end
    local weapon = Game.weapon()
    if weapon then
        local okModel, model = pcall(function() return weapon._weaponModel or weapon:getWeaponModel() end)
        if okModel then Local.track(model, "weapon", nil, now) end
    end
end

function Local.refresh(now)
    local state = Local.settings()
    if not state.any and next(Local.recs) == nil then return end
    if state.any then Local.collect(now) end
    for model, rec in pairs(Local.recs) do
        if not state.any or now - rec.seen > 20 then
            Local.styleRec(rec, Local.idle)
            Local.recs[model] = nil
        else
            Local.styleRec(rec, state)
        end
    end
end

function Local.offset(weapon)
    if not on("local_vm") then return end
    local x, y, z = flag("local_vm_x", 0), flag("local_vm_y", 0), flag("local_vm_z", 0)
    local pitch, yaw, roll = flag("local_vm_pitch", 0), flag("local_vm_yaw", 0), flag("local_vm_roll", 0)
    if x == 0 and y == 0 and z == 0 and pitch == 0 and yaw == 0 and roll == 0 then return end
    local main, character = weapon._mainWeld, weapon._characterObject
    local cam = Game.camera()
    if not (main and character and cam) then return end
    local scale = 1
    if flag("local_vm_aim", false) and type(weapon._aimArmSpring) == "table" and type(weapon._aimArmSpring.p) == "number" then
        scale = 1 - math.clamp(weapon._aimArmSpring.p, 0, 1)
    end
    local base = main.C0
    local root = character:getRootPart().CFrame
    local relative = root:Inverse() * Stretch.cf(cam)
    local axes = CFrame.new(relative.Position):Inverse() * relative
    local spin = axes * CFrame.Angles(math.rad(pitch) * scale, math.rad(yaw) * scale, math.rad(roll) * scale) * axes:Inverse()
    local pivot = CFrame.new(base.Position)
    local shift = CFrame.new(axes * Vector3.new(x * scale, y * scale, -z * scale))
    local change = shift * pivot * spin * pivot:Inverse()
    main.C0 = change * base
    local apertures = Local.apertures(weapon)
    if #apertures > 0 then
        local carry = root * change * root:Inverse()
        for _, aperture in ipairs(apertures) do
            local at = propGet(aperture, "CFrame")
            if typeof(at) == "CFrame" then propSet(aperture, "CFrame", carry * at) end
        end
    end
    local left, right = character:getArmWelds()
    if left then left.C0 = change * left.C0 end
    if right then right.C0 = change * right.C0 end
end

function Local.afterStep(weapon)
    Local.hooked = true
    pcall(Local.offset, weapon)
    Local.refresh(os.clock())
end

function Local.hook()
    for _, name in ipairs({ "FirearmObject", "MeleeObject", "GrenadeObject" }) do
        local key, owner = "step" .. name, Game.mods[name]
        if owner and not Game.hooked[key] then
            Game.hooked[key] = Util.hook(owner, "step", function(original)
                return function(self, ...)
                    local a, b = original(self, ...)
                    Util.guard("localvis", Local.afterStep, self)
                    return a, b
                end
            end)
        end
    end
end

function Local.step(now)
    if Local.hooked then
        Local.hooked = false
        return
    end
    Local.refresh(now)
end

Util.onUnload(function()
    for model, rec in pairs(Local.recs) do
        Local.styleRec(rec, Local.idle)
        Local.recs[model] = nil
    end
end)

-- Viewmodel shader chams (shaders/viewmodel.lua; HLSL strings generated from shaders/hlsl by shaders/embed.js, edit those and re-merge).
-- The weapon and arm models each get a Highlight in a flat key colour; a Potassium Shader over the viewmodel's screen rect
-- reads the frame behind it (t0), finds the key pixels and repaints them per layer.
Local.Shader = { shader = nil, failed = nil, told = false, sent = {}, rect = {}, lights = {}, home = nil, shown = false,
    -- reused every frame: step() runs per frame while a layer is on
    cfg = { gun = {}, arm = {} }, found = { gun = {}, arm = {} }, box = {}, anchors = {}, used = {} }

Local.Shader.VERTEX = [[
// Fullscreen triangle over the shader's own rect, as in the Potassium blur example.
// uv is 0..1 across the rect with (0,0) at the top left.
struct VSOut { float4 pos : SV_POSITION; float2 uv : TEXCOORD0; };

VSOut main(uint id : SV_VertexID)
{
    VSOut o;
    o.uv  = float2((id << 1) & 2, id & 2);
    o.pos = float4(o.uv * float2(2, -2) + float2(-1, 1), 0, 1);
    return o;
}
]]

Local.Shader.PIXEL = [[
// Viewmodel shader chams.
// The weapon and the arms are filled by Highlights in two flat key colours. This pass finds
// those keys in the scene copy (t0) and repaints them; every other pixel is passed through,
// so the output is opaque and does not depend on the overlay's blend state.
// Modes: 0 off, 1 Gradient, 2 Hologram, 3 Energy, 4 Rim glow, 5 Chromatic, 6 Bevel.

#define RING   8
#define RIM_PX 3.0

Texture2D    Scene  : register(t0);
SamplerState Linear : register(s0);

cbuffer Params : register(b0)
{
    float  time;
    float2 resolution;
    float2 mouse;
};

cbuffer User : register(b1)
{
    float3 gunKey;
    float  tolerance;
    float3 armKey;
    float  gunSpeed;
    float2 rectMin;
    float2 rectSize;
    float3 gunA;
    int    gunMode;
    float3 gunB;
    float  gunShade;
    float2 gunAnchor;
    float  gunGlow;
    float  armSpeed;
    float3 armA;
    int    armMode;
    float3 armB;
    float  armShade;
    float2 armAnchor;
    float  armGlow;
};

static const float2 DIRS[RING] =
{
    float2( 1.0,     0.0), float2( 0.7071,  0.7071), float2(0.0,  1.0), float2(-0.7071,  0.7071),
    float2(-1.0,     0.0), float2(-0.7071, -0.7071), float2(0.0, -1.0), float2( 0.7071, -0.7071)
};

float keyed(float3 c, float3 key)
{
    float3 d = abs(c - key);
    return 1.0 - smoothstep(tolerance * 0.5, tolerance, max(d.r, max(d.g, d.b)));
}

float2 masksAt(float2 uv)
{
    float3 c = Scene.SampleLevel(Linear, uv, 0).rgb;
    return float2(gunMode > 0 ? keyed(c, gunKey) : 0.0, armMode > 0 ? keyed(c, armKey) : 0.0);
}

float hash21(float2 p)
{
    p = frac(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return frac(p.x * p.y);
}

float vnoise(float2 p)
{
    float2 i = floor(p);
    float2 f = frac(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    float a = hash21(i);
    float b = hash21(i + float2(1.0, 0.0));
    float c = hash21(i + float2(0.0, 1.0));
    float d = hash21(i + float2(1.0, 1.0));
    return lerp(lerp(a, b, u.x), lerp(c, d, u.x), u.y);
}

float fbm(float2 p)
{
    float sum = 0.0;
    float amp = 0.5;
    [unroll]
    for (int i = 0; i < 4; i++)
    {
        sum += amp * vnoise(p);
        p = p * 2.03 + 17.1;
        amp *= 0.5;
    }
    return sum;
}

// s: screen px, p: px relative to the layer's projected origin (patterns follow the gun),
// edge: 0 deep inside the silhouette, about 0.5 on its border, n: pseudo-normal.
float3 styleColor(int mode, float3 a, float3 b, float t, float2 s, float2 p, float edge, float3 n, float shade)
{
    float3 c = a;
    if (mode == 1)
    {
        c = lerp(a, b, 0.5 + 0.5 * sin(dot(p, float2(0.009, 0.006)) - t * 2.0));
    }
    else if (mode == 2)
    {
        float scan  = 0.6 + 0.4 * step(0.5, frac(s.y * 0.25));
        float band  = pow(max(0.0, sin(s.y * 0.01 - t * 3.0)), 24.0);
        float flick = 0.88 + 0.12 * hash21(float2(floor(t * 15.0), 3.1));
        c = lerp(a, b, saturate(edge * 2.0)) * scan * flick + b * band * 0.8;
    }
    else if (mode == 3)
    {
        float2 q  = p * 0.012;
        float  n1 = fbm(q + float2(t * 0.35, -t * 0.25));
        float  n2 = fbm(q * 1.7 + n1 * 1.5 - float2(t * 0.2, 0.0));
        float  vein = pow(saturate(1.0 - abs(n2 * 2.0 - 1.0) * 3.0), 3.0);
        c = a * (0.25 + 0.5 * n1) + b * vein * 1.5;
    }
    else if (mode == 4)
    {
        float rim = pow(saturate(edge * 2.0), 1.5);
        c = lerp(a * 0.2, b * (1.2 + 0.25 * sin(t * 3.0)), rim);
    }
    else if (mode == 5)
    {
        c = lerp(a, b, 0.5 + 0.5 * sin(p.x * 0.01 - t * 2.0));
    }
    else if (mode == 6)
    {
        shade = 1.0;
    }

    float3 L    = normalize(float3(-0.45, -0.6, 0.65));
    float  lit  = 0.45 + 0.75 * saturate(dot(n, L));
    float  spec = pow(saturate(reflect(-L, n).z), 24.0);
    return lerp(c, c * lit + b * spec * 0.6, shade);
}

// Soft halo outside the silhouette: share of keyed pixels on two rings of the glow radius.
float haloAt(float2 uv, float2 px, float radius, int layer)
{
    float sum = 0.0;
    [unroll]
    for (int i = 0; i < RING; i++)
    {
        float2 far  = masksAt(uv + DIRS[i] * radius * px);
        float2 near = masksAt(uv + DIRS[i] * radius * 0.5 * px);
        sum += (layer == 0 ? far.x : far.y) * 0.4 + (layer == 0 ? near.x : near.y) * 0.6;
    }
    return pow(saturate(sum / RING), 0.7);
}

float4 main(float4 pos : SV_POSITION, float2 uv : TEXCOORD0) : SV_TARGET
{
    float3 scene = Scene.SampleLevel(Linear, uv, 0).rgb;
    float2 px = 1.0 / max(rectSize, float2(1.0, 1.0));
    float2 s  = rectMin + uv * rectSize;
    float2 m  = float2(gunMode > 0 ? keyed(scene, gunKey) : 0.0, armMode > 0 ? keyed(scene, armKey) : 0.0);
    float  covered = saturate(m.x + m.y);
    float3 outC = scene;

    if (covered > 0.001)
    {
        float2 inside = 0.0;
        float2 gGrad  = 0.0;
        float2 aGrad  = 0.0;
        [unroll]
        for (int i = 0; i < RING; i++)
        {
            float2 r = masksAt(uv + DIRS[i] * RIM_PX * px);
            inside += r;
            gGrad  += DIRS[i] * r.x;
            aGrad  += DIRS[i] * r.y;
        }
        float2 edge = 1.0 - inside / RING;
        float3 gCol = styleColor(gunMode, gunA, gunB, time * gunSpeed, s, s - gunAnchor, edge.x, normalize(float3(-gGrad * 1.2, 1.0)), gunShade);
        float3 aCol = styleColor(armMode, armA, armB, time * armSpeed, s, s - armAnchor, edge.y, normalize(float3(-aGrad * 1.2, 1.0)), armShade);
        float3 paint = (gCol * m.x + aCol * m.y) / max(m.x + m.y, 0.001);

        // never let the key colour itself show through a partly covered channel
        float3 under = lerp(scene, paint * 0.15, covered);
        float3 cover = covered.xxx;
        int mode = m.x >= m.y ? gunMode : armMode;
        if (mode == 5)
        {
            float  t   = time * (m.x >= m.y ? gunSpeed : armSpeed);
            float2 off = float2(cos(t), sin(t * 0.7)) * (2.5 + 1.5 * sin(t * 2.0)) * px;
            float2 mr  = masksAt(uv + off);
            float2 mb  = masksAt(uv - off);
            cover = float3(saturate(mr.x + mr.y), covered, saturate(mb.x + mb.y));
        }
        outC = under * (1.0 - cover) + paint * cover;
    }

    if (covered < 0.999)
    {
        float3 glow = 0.0;
        if (gunMode > 0 && gunGlow > 0.5) glow += gunA * haloAt(uv, px, gunGlow, 0);
        if (armMode > 0 && armGlow > 0.5) glow += armA * haloAt(uv, px, armGlow, 1);
        outC += glow * (1.0 - covered);
    }

    return float4(outC, 1.0);
}
]]

Local.Shader.STYLES = { "Gradient", "Hologram", "Energy", "Rim glow", "Chromatic", "Bevel" }
Local.Shader.MODE = { Gradient = 1, Hologram = 2, Energy = 3, ["Rim glow"] = 4, Chromatic = 5, Bevel = 6 }
-- odd values so the rest of the frame almost never matches them
Local.Shader.KEYS = { gun = Color3.fromRGB(253, 2, 251), arm = Color3.fromRGB(2, 253, 7) }
Local.Shader.CATS = { "gun", "arm" }
Local.Shader.FALLBACK = { gun = { "gun" }, arm = { "arm", "glove", "cloth" } }

-- flag and uniform names of one layer, built once
function Local.Shader.names(cat)
    local base = "local_" .. cat .. "_sh"
    return {
        on = base, style = base .. "_style", a = base .. "_a", b = base .. "_b", speed = base .. "_speed", shade = base .. "_shade", glow = base .. "_glow",
        Mode = cat .. "Mode", A = cat .. "A", B = cat .. "B", Speed = cat .. "Speed", Shade = cat .. "Shade", Glow = cat .. "Glow", Anchor = cat .. "Anchor",
    }
end
Local.Shader.NAMES = { gun = Local.Shader.names("gun"), arm = Local.Shader.names("arm") }

-- the returned table is reused by the next call for the same cat
function Local.Shader.layer(cat)
    local S = Local.Shader
    local names = S.NAMES[cat]
    if on(names.on) ~= true then return nil end
    local cfg = S.cfg[cat]
    cfg.mode = S.MODE[val(names.style)] or 1
    cfg.a, cfg.b = val(names.a) or WHITE, val(names.b) or WHITE
    cfg.speed, cfg.shade, cfg.glow = val(names.speed) or 1, val(names.shade) or 0.6, val(names.glow) or 0
    return cfg
end

function Local.Shader.ensure()
    local S = Local.Shader
    if S.shader then return S.shader end
    if S.failed then return nil end
    if Compat.id ~= "potassium" or not Draw.hasApi then
        S.failed = Compat.name .. " has no HLSL shader support (Potassium only)"
        return nil
    end
    local ok, shader = pcall(Drawing.new, "Shader")
    if not ok or not shader then
        S.failed = "Drawing.new(\"Shader\") failed: " .. tostring(shader)
        return nil
    end
    local built, problem = pcall(function()
        shader.Vertex = S.VERTEX
        shader.Pixel = S.PIXEL
        shader:Create()
        shader:Set("tolerance", 0.08)
    end)
    if not built then
        pcall(function() shader:Remove() end)
        S.failed = "the viewmodel shader did not compile: " .. tostring(problem)
        return nil
    end
    pcall(function() shader.Visible = false end)
    -- above the grade (1) and pulse (2): if ZIndex orders shaders, the chams win inside this rect (see SHADERS.md 6a)
    pcall(function() shader.ZIndex = 3 end)
    S.shader, S.shown, S.sent, S.rect = shader, false, {}, {}
    return shader
end

function Local.Shader.light(model, key)
    local S = Local.Shader
    local light = S.lights[model]
    if light and light.Parent then return light end
    if not (S.home and S.home.Parent) then
        local cam = Game.camera()
        if not cam then return nil end
        S.home = Instance.new("Folder")
        S.home.Name = Util.randomName()
        S.home.Parent = cam
    end
    light = Instance.new("Highlight")
    light.Name = Util.randomName()
    light.FillColor, light.FillTransparency = key, 0
    light.OutlineTransparency = 1
    light.DepthMode = Enum.HighlightDepthMode.Occluded
    light.Enabled = false
    light.Adornee = model
    light.Parent = S.home
    S.lights[model] = light
    return light
end

-- Highlights are only on while the shader is visible: a bare key colour on screen is worse than no chams
function Local.Shader.hide()
    local S = Local.Shader
    for _, light in pairs(S.lights) do pcall(function() light.Enabled = false end) end
    if S.shader and S.shown then
        S.shown = false
        pcall(function() S.shader.Visible = false end)
    end
end

function Local.Shader.release()
    local S = Local.Shader
    for _, light in pairs(S.lights) do pcall(function() light:Destroy() end) end
    S.lights = {}
    if S.home then pcall(function() S.home:Destroy() end) end
    S.home = nil
    if S.shader then pcall(function() S.shader:Remove() end) end
    S.shader, S.shown, S.sent, S.rect = nil, false, {}, {}
    table.clear(S.used)
end

function Local.Shader.weaponModel(weapon)
    return weapon._weaponModel or weapon:getWeaponModel()
end

-- weapon model and both arm models; split by owner, so it survives the game's random names (CharacterObject.new renames the arms)
function Local.Shader.models(gun, arm)
    local found = Local.Shader.found
    table.clear(found.gun)
    table.clear(found.arm)
    local interface = Game.mods.CharacterInterface
    if not interface then return found end
    local ok, character = pcall(interface.getCharacterObject)
    if not (ok and type(character) == "table") then return found end
    if arm and type(character.getArmModels) == "function" then
        local okArms, left, right = pcall(character.getArmModels, character)
        if okArms then
            if typeof(left) == "Instance" then found.arm[#found.arm + 1] = left end
            if typeof(right) == "Instance" then found.arm[#found.arm + 1] = right end
        end
    end
    local weapon = gun and Game.weapon()
    if weapon then
        local aim = weapon._aimArmSpring
        local aiming = type(aim) == "table" and type(aim.p) == "number" and aim.p > 0.5
        if not (aiming and on("local_gun_sh_aim") ~= false) then
            local okModel, model = pcall(Local.Shader.weaponModel, weapon)
            if okModel and typeof(model) == "Instance" and model.Parent then found.gun[1] = model end
        end
    end
    return found
end

-- grows `box` { minX, minY, maxX, maxY } by a model's screen rect and returns its screen centre;
-- nil when the box cannot be read or a corner is behind the camera
function Local.Shader.project(cam, model, box)
    local ok, cf, size = pcall(model.GetBoundingBox, model)
    if not ok then return nil end
    local half = size / 2
    for sx = -1, 1, 2 do
        for sy = -1, 1, 2 do
            for sz = -1, 1, 2 do
                local point = cam:WorldToViewportPoint(cf * Vector3.new(half.X * sx, half.Y * sy, half.Z * sz))
                if point.Z <= 0.05 then return nil end
                box[1], box[2] = math.min(box[1], point.X), math.min(box[2], point.Y)
                box[3], box[4] = math.max(box[3], point.X), math.max(box[4], point.Y)
            end
        end
    end
    local centre = cam:WorldToViewportPoint(cf.Position)
    return Vector2.new(centre.X, centre.Y)
end

function Local.Shader.put(key, value)
    local S = Local.Shader
    if S.sent[key] == value then return end
    S.sent[key] = value
    local ok, problem = pcall(S.shader.Set, S.shader, key, value)
    if not ok then Util.note("vmshader-set-" .. key, "viewmodel shader uniform " .. key .. ":", problem) end
end

function Local.Shader.step(cam)
    local S = Local.Shader
    local gun, arm = S.layer("gun"), S.layer("arm")
    if not (gun or arm) then
        if S.shader or next(S.lights) then S.release() end
        return
    end
    local shader = S.ensure()
    if not shader then
        if not S.told then
            S.told = true
            local fallback = on("local_sh_fallback") ~= false
            pcall(function() UI.notify("Shader chams: " .. tostring(S.failed) .. (fallback and "; using classic chams instead" or ""), 6) end)
        end
        return
    end
    -- third person hides the viewmodel at the first-person eye
    if not Game.localAlive() or (Game.tp.active and flag("cam_tp_hidevm", true)) then return S.hide() end

    local found = S.models(gun ~= nil, arm ~= nil)
    local viewport = cam.ViewportSize
    local box, full, anchors, used = S.box, false, S.anchors, S.used
    box[1], box[2], box[3], box[4] = math.huge, math.huge, -math.huge, -math.huge
    table.clear(anchors)
    table.clear(used)
    for _, cat in ipairs(S.CATS) do
        for _, model in ipairs(found[cat]) do
            local centre = S.project(cam, model, box)
            if not centre then full = true end
            anchors[cat] = anchors[cat] or centre
            local light = S.light(model, S.KEYS[cat])
            if light then used[light] = true end
        end
    end
    if not next(used) then return S.hide() end

    local pad = math.max(gun and gun.glow or 0, arm and arm.glow or 0) + 6
    local x0, y0, x1, y1 = 0, 0, viewport.X, viewport.Y
    if not full and box[1] <= box[3] then
        x0, y0 = math.max(math.floor(box[1] - pad), 0), math.max(math.floor(box[2] - pad), 0)
        x1, y1 = math.min(math.ceil(box[3] + pad), viewport.X), math.min(math.ceil(box[4] + pad), viewport.Y)
    end
    if x1 - x0 < 2 or y1 - y0 < 2 then return S.hide() end

    local position, size = Vector2.new(x0, y0), Vector2.new(x1 - x0, y1 - y0)
    if S.rect.position ~= position then S.rect.position = position pcall(function() shader.Position = position end) end
    if S.rect.size ~= size then S.rect.size = size pcall(function() shader.Size = size end) end
    S.put("rectMin", position)
    S.put("rectSize", size)
    S.put("tolerance", val("local_sh_tol") or 0.08)
    S.put("gunKey", S.KEYS.gun)
    S.put("armKey", S.KEYS.arm)
    for _, cat in ipairs(S.CATS) do
        local cfg, names = arm, S.NAMES[cat]
        if cat == "gun" then cfg = gun end
        S.put(names.Mode, cfg and #found[cat] > 0 and cfg.mode or 0)
        if cfg then
            S.put(names.A, cfg.a)
            S.put(names.B, cfg.b)
            S.put(names.Speed, cfg.speed)
            S.put(names.Shade, cfg.shade)
            S.put(names.Glow, cfg.glow)
            S.put(names.Anchor, anchors[cat] or position)
        end
    end

    for model, light in pairs(S.lights) do
        local want = used[light] == true
        if light.Enabled ~= want then pcall(function() light.Enabled = want end) end
        if not model.Parent and not want then
            pcall(function() light:Destroy() end)
            S.lights[model] = nil
        end
    end
    if not S.shown then
        S.shown = true
        pcall(function() shader.Visible = true end)
    end
end

-- Without shader support, an enabled shader layer drives the classic ForceField chams in its first colour,
-- unless that category already has its own classic chams
function Local.Shader.fallback(state)
    local S = Local.Shader
    if not S.failed or on("local_sh_fallback") == false then return end
    for cat, cats in pairs(S.FALLBACK) do
        local cfg = S.layer(cat)
        if cfg then
            for _, name in ipairs(cats) do
                if not state.specs[name] then
                    state.specs[name] = { color = cfg.a, alpha = 0, material = Enum.Material.ForceField, texture = "", refl = 0, vertex = Vector3.new(cfg.a.R, cfg.a.G, cfg.a.B) }
                    state.any = true
                end
            end
        end
    end
end

Local.Shader.settings = Local.Shader.settings or Local.settings
function Local.settings()
    local state = Local.Shader.settings()
    Local.Shader.fallback(state)
    return state
end

Util.onUnload(Local.Shader.release)

-- Player > Movement runtime (MOVEMENT.md). No top-level locals: everything hangs off Local.move.

-- PF reads every tuning value live from CharacterConfig.casualMovementConfig[normal|stamina] at use time,
-- so writing those fields changes stamina costs, cooldowns and slide feel with no hook at all
Local.move = {
    cfg = nil, orig = nil, floor = nil, sig = nil, mods = {}, s = { kinds = {} },
    leap = nil, leapDone = -math.huge, keyWas = false, recover = false, latch = false, vaultSeen = nil, wrapped = nil,
    keyRaw = nil, keyPF = nil, KEYS = nil, bindKey = nil, bindAt = -math.huge, bindHit = false,
    MODES = { "normal", "stamina" },
    KINDS = { "Slide", "Dive", "Jump", "Vault" },
    COSTS = { standSlideStamina = true, jumpSlideStamina = true, jumpDiveStamina = true, slideStamina = true, diveStamina = true },
    COOLDOWNS = {
        slidePreCooldown = "Slide", slideCooldown = "Slide",
        divePreCooldown = "Dive", diveCooldown = "Dive",
        jumpCooldown = "Jump", maxJumpCooldown = "Jump",
    },
    SLIDE = { slideInitVelocity = "speed", slideDeceleration = "friction", proneSlideDeceleration = "friction" },
    -- CharacterObject.parkour: `if Time - u203._lastVaultTime < 0.3 then return end` (a literal, not a config field)
    VAULT = 0.3,
    -- game actions a Leapslide key can shadow; the game's own handler is wrapped only while the keys match
    STANCE_ACTIONS = { "Lower Stance", "Slide" },
    MOUSE = { m1 = "MouseButton1", m2 = "MouseButton2", m3 = "MouseButton3", mb1 = "MouseButton1", mb2 = "MouseButton2", mb3 = "MouseButton3" },
}

-- Game.mods first, then the actor's shared.require read-only (the same path Game.load takes)
function Local.move.mod(name)
    local M = Local.move
    if type(Game.mods[name]) == "table" then return Game.mods[name] end
    if M.mods[name] then return M.mods[name] end
    local ok, req = pcall(function() return getrenv().shared.require end)
    if ok and type(req) == "function" then
        local okMod, mod = pcall(req, name)
        if okMod and type(mod) == "table" then M.mods[name] = mod end
    end
    return M.mods[name]
end

function Local.move.config()
    local M = Local.move
    if M.cfg then return M.cfg end
    local cfg = M.mod("CharacterConfig")
    if cfg and type(cfg.casualMovementConfig) == "table" then M.cfg = cfg end
    return M.cfg
end

function Local.move.snapshot(cfg)
    local M = Local.move
    if M.orig then return end
    local orig, floor = {}, {}
    for _, mode in ipairs(M.MODES) do
        local src = cfg.casualMovementConfig[mode]
        orig[mode] = {}
        for _, list in ipairs({ M.COSTS, M.COOLDOWNS, M.SLIDE }) do
            for key in pairs(list) do
                if type(src[key]) == "number" then orig[mode][key] = src[key] end
            end
        end
    end
    -- lowest value any shipped table uses: adrenalineMovementConfig is never read by the client, it only documents what the game allows
    for key in pairs(M.COOLDOWNS) do
        for _, group in ipairs({ orig, cfg.adrenalineMovementConfig or {} }) do
            for _, mode in ipairs(M.MODES) do
                local value = group[mode] and group[mode][key]
                if type(value) == "number" and (floor[key] == nil or value < floor[key]) then floor[key] = value end
            end
        end
    end
    M.orig, M.floor = orig, floor
end

-- fills Local.move.s in place: step runs every frame, so nothing here builds a table
function Local.move.settings()
    local M = Local.move
    local s, kinds = M.s, M.s.kinds
    local cdOn = flag("misc_move_cd_on", false)
    local slideOn = flag("misc_move_slide_on", false)
    s.stamina = flag("misc_move_stamina", false)
    s.cd = cdOn and math.clamp(flag("misc_move_cd", 50) / 100, 0, 1) or 0
    s.safe = flag("misc_move_cd_safe", false)
    s.speed = slideOn and flag("misc_move_slide_speed", 1) or 1
    s.friction = slideOn and flag("misc_move_slide_friction", 1) or 1
    for _, kind in ipairs(M.KINDS) do kinds[kind] = false end
    local picked = cdOn and flag("misc_move_cd_kinds", M.KINDS)
    if type(picked) == "table" then
        for key, on in pairs(picked) do
            if type(key) == "number" then kinds[on] = true elseif on then kinds[key] = true end
        end
    end
    return s
end

-- true when anything the config writes depend on changed since the last call; M.sig keeps those values
function Local.move.dirty(s)
    local M = Local.move
    local last, kinds = M.sig, s.kinds
    if last and last.stamina == s.stamina and last.cd == s.cd and last.safe == s.safe and last.speed == s.speed
        and last.friction == s.friction and last.Slide == kinds.Slide and last.Dive == kinds.Dive and last.Jump == kinds.Jump then
        return false
    end
    last = last or {}
    last.stamina, last.cd, last.safe, last.speed, last.friction = s.stamina, s.cd, s.safe, s.speed, s.friction
    last.Slide, last.Dive, last.Jump = kinds.Slide, kinds.Dive, kinds.Jump
    M.sig = last
    return true
end

function Local.move.want(key, value, s)
    local M = Local.move
    if M.COSTS[key] and s.stamina then return 0 end
    local kind = M.COOLDOWNS[key]
    if kind then
        if s.cd <= 0 or not s.kinds[kind] then return value end
        local cut = value * (1 - s.cd)
        if s.safe then cut = math.min(value, math.max(cut, M.floor[key] or value)) end
        return cut
    end
    local slide = M.SLIDE[key]
    if slide == "speed" then return value * s.speed end
    if slide == "friction" then return value * s.friction end
    return value
end

function Local.move.write(s)
    local M = Local.move
    local casual = M.cfg.casualMovementConfig
    for _, mode in ipairs(M.MODES) do
        local target = casual[mode]
        for key, value in pairs(M.orig[mode]) do
            local want = s and M.want(key, value, s) or value
            if target[key] ~= want then pcall(function() target[key] = want end) end
        end
    end
end

function Local.move.restore()
    local M = Local.move
    if M.cfg and M.orig then M.write(nil) end
end

-- value the game would read right now (honours the player's "Toggle Stamina Movement" setting)
function Local.move.value(key, default)
    local cfg = Local.move.config()
    if not cfg then return default end
    local settings, stamina = Game.mods.PlayerSettingsInterface, false
    if settings and type(settings.getValue) == "function" then
        local ok, on = pcall(settings.getValue, "togglestaminamovement")
        stamina = ok and on == true
    end
    local value = cfg.casualMovementConfig[stamina and "stamina" or "normal"][key]
    if type(value) ~= "number" then return default end
    return value
end

function Local.move.character()
    local interface = Game.mods.CharacterInterface
    if not (interface and Game.localAlive()) then return nil end
    local ok, character = pcall(interface.getCharacterObject)
    if ok and type(character) == "table" then return character end
    return nil
end

-- runs the game's own handler, past our wrapper: the chain's own Slide must not be swallowed as a Leapslide key press
function Local.move.act(c, name, ...)
    local actions = rawget(c, "_onKeyDownActions")
    local fn = type(actions) == "table" and actions[name]
    if type(fn) ~= "function" then return nil end
    for _, entry in ipairs(Local.move.wrapped and Local.move.wrapped.list or {}) do
        if entry.tbl == actions and entry.name == name and entry.wrapper == fn then fn = entry.original end
    end
    return fn(...)
end

function Local.move.forward(c)
    local ok, dir = pcall(c.getInputDirection, c)
    return ok and typeof(dir) == "Vector3" and dir.Z < -0.5
end

-- Leapslide key in PF's naming (exact KeyCode.Name / "MouseButtonN"), or nil when unbound. The library stores keys
-- lowercased ("c", "leftcontrol", "m2") and isInputAction compares exactly, so map back to the enum's own spelling
function Local.move.keyName()
    local M = Local.move
    local option = Options.misc_move_leap_key
    local value = option and option.Value
    if value == M.keyRaw then return M.keyPF end
    local name = typeof(value) == "EnumItem" and value.Name or value
    if type(name) ~= "string" or name == "" or string.lower(name) == "none" then
        name = nil
    else
        if not M.KEYS then
            M.KEYS = {}
            for _, item in ipairs(Enum.KeyCode:GetEnumItems()) do M.KEYS[string.lower(item.Name)] = item.Name end
        end
        local lower = string.lower(name)
        name = M.MOUSE[lower] or M.KEYS[lower] or name
    end
    M.keyRaw, M.keyPF = value, name
    return name
end

-- is this key bound to a stance action (or the given one) in the player's own binds? ActionBindInterface reads PlayerData keyboardBinds
function Local.move.bound(key, only)
    local binds = key and Local.move.mod("ActionBindInterface")
    if not (binds and type(binds.isInputAction) == "function") then return false end
    for _, action in ipairs(Local.move.STANCE_ACTIONS) do
        if only == nil or only == action then
            local ok, hit = pcall(binds.isInputAction, key, action)
            if ok and hit then return true end
        end
    end
    return false
end

-- bound(key) for the per-frame path: binds only change from PF's settings menu, so re-ask on a key change or every 0.5 s
function Local.move.boundCached(key, now)
    local M = Local.move
    if key ~= M.bindKey or now - M.bindAt >= 0.5 then
        M.bindKey, M.bindAt, M.bindHit = key, now, M.bound(key)
    end
    return M.bindHit
end

-- the Dive handler's body (CharacterObject.lua:523-550) for when step 1 already dropped the sprint flag
function Local.move.diveDirect(c)
    c.dived = true
    -- the dive branch of setMovementMode reads _sprinting (CharacterObject.lua:1290); the stance drop just cleared it
    c._sprinting = true
    c:setMovementMode("prone", true)
    task.delay(Local.move.value("divePreCooldown", 0.6), function()
        c.sprintDisabled = false
        if c:isSprinting() then c:setSprint(true) end
        task.wait(Local.move.value("diveCooldown", 1.1))
        c.dived = false
    end)
end

-- the Slide handler's body without its getSlideCondition gate (CharacterObject.lua:475-502)
function Local.move.slideDirect(c)
    c.dived = true
    c:setMovementMode("crouch", true)
    task.delay(Local.move.value("slidePreCooldown", 0.2), function()
        c.sprintDisabled = false
        task.wait(Local.move.value("slideCooldown", 0.9))
        c.dived = false
    end)
end

-- Leapslide: lower stance -> dive -> slide. Each step returns "ok" (next), "wait" (retry next frame until
-- gap + window runs out) or "fail" (abort). `gap` is the ms flag measured from the previous step; `default` its value.
Local.move.LEAP = {
    { id = "lower", optional = "misc_move_leap_lower", run = function(c, st)
        st.lowered = true
        c:setMovementMode("crouch")
        return "ok"
    end },
    { id = "dive", gap = "misc_move_leap_gap1", default = 50, run = function(c, st)
        if c.dived then return "wait" end
        -- the dive impulse only fires while Velocity.y > -5 (CharacterObject.lua:1290)
        if c._rootPart.Velocity.Y <= -5 then return "fail" end
        if st.lowered then Local.move.diveDirect(c) else Local.move.act(c, "Dive", Game.time()) end
        return c.dived and c:getMovementMode() == "prone" and "ok" or "fail"
    end },
    { id = "slide", gap = "misc_move_leap_gap2", default = 0, run = function(c)
        -- airborne with no jump in the last jumpSlideSlideWindow, setMovementMode would only crouch (CharacterObject.lua:1388-1424)
        if c._humanoid:GetState() == Enum.HumanoidStateType.Freefall then return "wait" end
        local ready = c:getSlideCondition()
        if not ready and not flag("misc_move_leap_force", true) then return "wait" end
        -- the dive's own lockout (divePre + dive cooldown) would block this slide; the chain needs it now
        c.dived = false
        if ready then Local.move.act(c, "Slide", Game.time()) else Local.move.slideDirect(c) end
        return c._sliding == true and "ok" or "fail"
    end },
}

function Local.move.canLeap(c)
    return not Local.move.leap and c:isSprinting() and not c.dived
end

function Local.move.startLeap(now)
    Local.move.leap = { i = 1, since = now }
    Local.move.recover, Local.move.latch = false, false
end

function Local.move.stepLeap(c, now)
    local M = Local.move
    local st = M.leap
    if not st then return end
    local window = flag("misc_move_leap_window", 800) / 1000
    while st.i <= #M.LEAP do
        local step = M.LEAP[st.i]
        if step.optional and not flag(step.optional, true) then
            st.i = st.i + 1
        else
            local gap = step.gap and flag(step.gap, step.default) / 1000 or 0
            if now - st.since < gap then return end
            local result = step.run(c, st, now)
            if result == "ok" then
                st.i, st.since = st.i + 1, now
            elseif result == "fail" or now - st.since > gap + window then
                M.leap, M.leapDone = nil, now
                return
            else
                return
            end
        end
    end
    M.leap, M.leapDone, M.recover = nil, now, true
end

-- quick recover: a sprint press while holding forward right after a leapslide stands up at once and keeps sprinting
function Local.move.recoverNow(c)
    local M = Local.move
    if not (M.recover and flag("misc_move_leap_recover", true) and M.forward(c)) then return end
    if not c:isSprinting() then c:setSprint(true) end
    if not c:isSprinting() then return end
    -- setSprint already sets stand; these springs are what make it feel slow (s = 8)
    for _, name in ipairs({ "_headheightspring", "_crouchspring", "_pronespring" }) do
        local spring = c[name]
        if type(spring) == "table" and type(spring.t) == "number" then spring.p, spring.v = spring.t, 0 end
    end
    M.recover, M.latch = false, true
end

function Local.move.wrapOne(c, list, name, build)
    local tbl = rawget(c, list)
    local original = type(tbl) == "table" and tbl[name]
    if type(original) ~= "function" then return end
    local wrapper = build(original)
    tbl[name] = wrapper
    table.insert(Local.move.wrapped.list, { tbl = tbl, name = name, original = original, wrapper = wrapper })
end

-- wraps the character's own key-action closures (the table InputEvents.onKeyDown dispatches through), per character
function Local.move.wrap(c)
    local M = Local.move
    if M.wrapped and M.wrapped.char == c then return end
    M.unwrap()
    M.wrapped = { char = c, list = {} }
    for _, action in ipairs(M.STANCE_ACTIONS) do
        M.wrapOne(c, "_onKeyDownActions", action, function(original)
            return function(...)
                local key = M.keyName()
                -- mid-leap the stance drop has cleared sprint, so a press that is not sprinting is the player's own crouch
                if flag("misc_move_leap", false) and (M.canLeap(c) or (M.leap and c:isSprinting())) and M.bound(key, action) then
                    if not M.leap then M.startLeap(os.clock()) end
                    return nil
                end
                return original(...)
            end
        end)
    end
    M.wrapOne(c, "_onKeyDownActions", "Sprint Hold", function(original)
        return function(...)
            local a, b = original(...)
            Util.guard("quick recover", M.recoverNow, c)
            return a, b
        end
    end)
    M.wrapOne(c, "_onKeyUpActions", "Sprint Hold", function(original)
        return function(...)
            if M.latch and M.forward(c) then return nil end
            M.latch = false
            return original(...)
        end
    end)
end

function Local.move.unwrap()
    local M = Local.move
    if not M.wrapped then return end
    for _, entry in ipairs(M.wrapped.list) do
        if entry.tbl[entry.name] == entry.wrapper then entry.tbl[entry.name] = entry.original end
    end
    M.wrapped, M.latch, M.recover = nil, false, false
end

function Local.move.stepKeys(c, now)
    local M = Local.move
    local key = M.keyName()
    local held = key ~= nil and not Util.typing() and not Util.menuOpen() and Util.keyActive("misc_move_leap_key")
    local pressed = held and not M.keyWas
    M.keyWas = held
    -- a key the game binds to a stance action is handled inside the wrapped handler instead
    if M.wrapped and M.boundCached(key, now) then pressed = false end
    local again = held and flag("misc_move_leap_repeat", false) and now - M.leapDone >= flag("misc_move_leap_rest", 0) / 1000
    if (pressed or again) and M.canLeap(c) then M.startLeap(now) end
    if M.latch and not M.forward(c) then
        M.latch = false
        local binds = M.mod("ActionBindInterface")
        local ok, down = pcall(function() return binds.isInputActionDown("Sprint Hold") end)
        if not (ok and down) then c:setSprint(false) end
    end
    if M.recover and c:getMovementMode() == "stand" then M.recover = false end
end

function Local.move.step(now)
    local M = Local.move
    local s = M.settings()
    local active = s.stamina or s.cd > 0 or s.speed ~= 1 or s.friction ~= 1
    -- only the config writes need CharacterConfig; with nothing written yet there is nothing to restore either
    local cfg = (active or M.orig) and M.config()
    if cfg and M.dirty(s) then
        if active then
            M.snapshot(cfg)
            M.write(s)
        else
            M.restore()
        end
    end
    if not (active or M.wrapped or M.leap or flag("misc_move_leap", false)) then return end

    local c = M.character()
    if not c then
        M.leap, M.vaultSeen = nil, nil
        M.unwrap()
        return
    end
    if s.stamina and type(c._stamina0) == "number" and c._stamina0 < 1 then c._stamina0 = 1 end
    if s.cd > 0 and s.kinds.Vault and not s.safe then
        local at = c._lastVaultTime
        if type(at) == "number" and at > 0 and at ~= M.vaultSeen then
            M.vaultSeen = at - M.VAULT * s.cd
            c._lastVaultTime = M.vaultSeen
        end
    end
    if flag("misc_move_leap", false) then
        M.wrap(c)
        M.stepKeys(c, now)
        M.stepLeap(c, now)
    else
        M.leap = nil
        M.unwrap()
    end
end

Util.onUnload(function()
    Local.move.leap = nil
    Local.move.unwrap()
    Local.move.restore()
end)

local Skins = {
    store = { weapons = {}, presets = {} }, file = "Aster/PhantomForces/skins.json", slots = { "Slot1", "Slot2" },
    list = {}, classOf = {}, slot = "Slot1", syncing = false, dirty = false, keepView = false, buildAt = 0, hintAt = -math.huge, ready = false, sigs = {},
    retryFirst = 3, retryCap = 30, retryMax = 6,
    emptyText = "Pick a weapon", presetModes = { "Selected weapon", "All owned weapons", "All" },
}

Skins.classes = { "ASSAULT RIFLE", "BATTLE RIFLE", "CARBINE", "DMR", "LMG", "PDW", "SHOTGUN", "SNIPER RIFLE", "PISTOLS", "REVOLVERS", "MACHINE PISTOLS", "OTHER",
    "ONE HAND BLADE", "ONE HAND BLUNT", "TWO HAND BLADE", "TWO HAND BLUNT" }

Skins.ranges = {
    TextureProperties = { Transparency = { 0, 1 }, Emissivity = { 0, 100 }, Rotation = { 0, 360 }, StudsPerTileU = { 0.1, 10 }, StudsPerTileV = { 0.1, 10 }, OffsetStudsU = { 0, 30 }, OffsetStudsV = { 0, 30 } },
    BrickProperties = { Reflectance = { 0, 1 } },
}

Skins.rarity = {
    [0] = { "Default", Color3.fromRGB(85, 85, 85) }, { "Common", Color3.fromRGB(25, 50, 100) }, { "Uncommon", Color3.fromRGB(75, 50, 100) },
    { "Rare", Color3.fromRGB(150, 50, 150) }, { "Very Rare", Color3.fromRGB(150, 25, 25) }, { "Legendary", Color3.fromRGB(200, 150, 25) },
}

Skins.sliders = {
    { flag = "skin_emissivity", group = "TextureProperties", key = "Emissivity", name = "Emissivity", default = 1, decimals = 0.1, tip = "Multiplies the texture colour; above 1 makes it glow" },
    { flag = "skin_rotation", group = "TextureProperties", key = "Rotation", name = "Rotation", default = 0, decimals = 1, suffix = " deg" },
    { flag = "skin_studs_u", group = "TextureProperties", key = "StudsPerTileU", name = "Studs per tile U", default = 1, decimals = 0.01 },
    { flag = "skin_studs_v", group = "TextureProperties", key = "StudsPerTileV", name = "Studs per tile V", default = 1, decimals = 0.01 },
    { flag = "skin_offset_u", group = "TextureProperties", key = "OffsetStudsU", name = "Offset U", default = 0, decimals = 0.01 },
    { flag = "skin_offset_v", group = "TextureProperties", key = "OffsetStudsV", name = "Offset V", default = 0, decimals = 0.01 },
    { flag = "skin_reflectance", group = "BrickProperties", key = "Reflectance", name = "Reflectance", default = 0, decimals = 0.01 },
}

Skins.community = {
    { "Easy Neon Snowflakes", { Name = "Snowflakes*", BrickProperties = { Material = "Neon", Color = { 0, 170, 255 } } } },
    { "Colour-changing (Japan*)", { Name = "Waves 1*", TextureProperties = { Transparency = 0.2 }, BrickProperties = { Material = "Neon", Color = { 255, 0, 0 } } },
        { Name = "Waves 1*", TextureProperties = { Transparency = 0.2 }, BrickProperties = { Material = "Neon", Color = { 0, 255, 255 } } } },
    { "Groza Labyrinth 1.25", { Name = "Labyrinth", TextureProperties = { StudsPerTileU = 1.25, StudsPerTileV = 1.25 } } },
    { "Forcefield minimal tile", { Name = "Gold*", TextureProperties = { Color = { 0, 255, 255 }, StudsPerTileU = 0.1, StudsPerTileV = 0.1, Transparency = 1 }, BrickProperties = { Material = "ForceField", Color = { 0, 255, 255 } } } },
    { "Translucent forcefield 0.8", { Name = "Gold*", TextureProperties = { Transparency = 0.8 }, BrickProperties = { Material = "ForceField", Color = { 255, 255, 255 } } } },
    { "Glowing neon", { Name = "Gold*", TextureProperties = { Transparency = 1 }, BrickProperties = { Material = "Neon", Color = { 255, 0, 191 } } } },
    { "Forcefield black/green", { Name = "Gold*", BrickProperties = { Material = "ForceField", Color = { 0, 0, 0 } } }, { Name = "Gold*", BrickProperties = { Material = "ForceField", Color = { 0, 255, 0 } } } },
    { "Forcefield black/red", { Name = "Gold*", BrickProperties = { Material = "ForceField", Color = { 0, 0, 0 } } }, { Name = "Gold*", BrickProperties = { Material = "ForceField", Color = { 255, 0, 0 } } } },
    { "Sniper pink/toothpaste", { Name = "Gold*", BrickProperties = { Material = "ForceField", Color = { 255, 102, 204 } } }, { Name = "Gold*", BrickProperties = { Material = "ForceField", Color = { 0, 255, 255 } } } },
    { "Black and purple", { Name = "Gold*", BrickProperties = { Material = "SmoothPlastic", Color = { 17, 17, 17 } } }, { Name = "Gold*", BrickProperties = { Material = "Neon", Color = { 98, 37, 209 } } } },
    { "Dimensionless tint", { Name = "Dimensionless*", TextureProperties = { Color = { 255, 80, 80 } } } },
    { "Black glass", { Name = "Gold*", TextureProperties = { Transparency = 1 }, BrickProperties = { Material = "Glass", Color = { 0, 0, 0 } } } },
    { "Reflective chrome", { Name = "Gold*", BrickProperties = { Material = "SmoothPlastic", Color = { 200, 200, 200 }, Reflectance = 0.6 } },
        { Name = "Gold*", BrickProperties = { Material = "SmoothPlastic", Color = { 60, 60, 60 }, Reflectance = 0.6 } } },
}

function Skins.copy(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for key, item in pairs(value) do out[key] = Skins.copy(item) end
    return out
end

function Skins.dataset(name)
    if type(name) ~= "string" or name == "" then return nil end
    local sets = Game.mods.SkinCaseUtils
    if sets and type(sets.getSkinDataset) == "function" then
        local ok, data = pcall(sets.getSkinDataset, name)
        return ok and type(data) == "table" and data or nil
    end
    local database = Game.camoDatabase()
    local data = database and database[name]
    return type(data) == "table" and data or nil
end

function Skins.toRGB(color)
    if typeof(color) == "Color3" then
        return { math.floor(color.R * 255 + 0.5), math.floor(color.G * 255 + 0.5), math.floor(color.B * 255 + 0.5) }
    end
    if type(color) ~= "table" then return nil end
    local r, g, b = tonumber(color[1] or color.r or color.R), tonumber(color[2] or color.g or color.G), tonumber(color[3] or color.b or color.B)
    if not (r and g and b) then return nil end
    local function byte(value) return math.clamp(math.floor(value + 0.5), 0, 255) end
    return { byte(r), byte(g), byte(b) }
end

function Skins.toColor3(rgb)
    return Color3.fromRGB(rgb[1], rgb[2], rgb[3])
end

function Skins.materials()
    if Skins.materialList then return Skins.materialList end
    local list = {}
    pcall(function()
        for _, item in ipairs(Enum.Material:GetEnumItems()) do
            if item.Name ~= "Air" and item.Name ~= "Water" then list[#list + 1] = item.Name end
        end
    end)
    if #list == 0 then
        for index, name in ipairs(Local.materials) do list[index] = name end
    end
    table.sort(list)
    Skins.materialList, Skins.materialSet = list, Util.toSet(list)
    return list
end

function Skins.materialName(value)
    if typeof(value) == "EnumItem" then value = value.Name end
    if type(value) ~= "string" then return nil end
    Skins.materials()
    return Skins.materialSet[value] and value or nil
end

function Skins.cleanSlot(raw)
    if type(raw) ~= "table" or type(raw.Name) ~= "string" or raw.Name == "" then return nil end
    local slot = { Name = raw.Name }
    for group, ranges in pairs(Skins.ranges) do
        local source, out = raw[group], {}
        if type(source) == "table" then
            for key, range in pairs(ranges) do
                local value = tonumber(source[key])
                if value and value == value then out[key] = math.clamp(value, range[1], range[2]) end
            end
            out.Color = Skins.toRGB(source.Color)
            if group == "BrickProperties" then out.Material = Skins.materialName(source.Material) end
        end
        if next(out) ~= nil then slot[group] = out end
    end
    return slot
end

function Skins.cleanCamo(raw)
    if type(raw) ~= "table" then return nil end
    local camo, any = {}, false
    for _, tag in ipairs(Skins.slots) do
        local slot = Skins.cleanSlot(raw[tag])
        if slot then camo[tag], any = slot, true end
    end
    return any and camo or nil
end

function Skins.cleanEntries(map)
    local out = {}
    if type(map) ~= "table" then return out end
    for name, camo in pairs(map) do
        if type(name) == "string" then out[name] = Skins.cleanCamo(camo) end
    end
    return out
end

function Skins.toCamoSlot(slot)
    if type(slot) ~= "table" or not Skins.dataset(slot.Name) then return nil end
    local out = { Name = slot.Name }
    for group in pairs(Skins.ranges) do
        local source = slot[group]
        if type(source) == "table" then
            local copy = {}
            for key, value in pairs(source) do copy[key] = value end
            if type(source.Color) == "table" then copy.Color = Skins.toColor3(source.Color) end
            out[group] = copy
        end
    end
    return out
end

function Skins.merge(name, camo)
    local entry = type(name) == "string" and Skins.store.weapons[name]
    if type(entry) ~= "table" then return nil end
    local merged, changed = {}, false
    if type(camo) == "table" then
        for tag, slot in pairs(camo) do merged[tag] = slot end
    end
    for _, tag in ipairs(Skins.slots) do
        local slot = Skins.toCamoSlot(entry[tag])
        if slot then merged[tag], changed = slot, true end
    end
    return changed and merged or nil
end

function Skins.camoFor(name, camo)
    if not flag("skin_on", true) then return nil end
    return Skins.merge(name, camo)
end

Knife.override = Skins.camoFor

function Skins.playerData()
    local data = Game.mods.PlayerDataClientInterface
    if not (data and type(data.getPlayerData) == "function") then return nil end
    local ok, pd = pcall(data.getPlayerData)
    return ok and type(pd) == "table" and pd or nil
end

function Skins.loadout(pd)
    local utils = Game.mods.ActiveLoadoutUtils
    if not (pd and utils and type(utils.getActiveLoadoutData) == "function") then return nil end
    local ok, loadout = pcall(utils.getActiveLoadoutData, pd)
    return ok and type(loadout) == "table" and loadout or nil
end

function Skins.owns(pd, name, equipped, owns)
    if equipped[name] then return true end
    if Knife.isKnife(name) then
        if flag("misc_knife_unlock", false) then return true end
        if flag("misc_knife_on", false) and flag("misc_knife", "Default") == name then return true end
    end
    if not owns then return false end
    local ok, owned = pcall(owns, pd, name)
    return ok and owned == true
end

function Skins.scan()
    local content = Game.mods.ContentInterface
    if not (content and type(content.getWeaponListFromClass) == "function") then return false end
    local pd = Skins.playerData()
    local utils = Game.mods.PlayerDataUtils
    local owns = Knife.realOwns or (utils and utils.ownsWeapon)
    if not (pd and type(owns) == "function") then owns = nil end
    local equipped = {}
    for _, slot in pairs(Skins.loadout(pd) or {}) do
        if type(slot) == "table" and type(slot.Name) == "string" then equipped[slot.Name] = true end
    end
    local list, classOf = {}, {}
    for _, class in ipairs(Skins.classes) do
        local ok, names = pcall(content.getWeaponListFromClass, class)
        if ok and type(names) == "table" then
            for _, name in ipairs(names) do
                if type(name) == "string" and not classOf[name] and Skins.owns(pd, name, equipped, owns) then
                    classOf[name] = class
                    list[#list + 1] = name
                end
            end
        end
    end
    table.sort(list)
    Skins.list, Skins.classOf, Skins.ready = list, classOf, owns ~= nil
    return Skins.ready
end

function Skins.filtered()
    local class = flag("skin_class", "All")
    local query = string.lower(tostring(flag("skin_search", "") or ""))
    local out = {}
    for _, name in ipairs(Skins.list) do
        local inClass = class == "All" or Skins.classOf[name] == class or (class == "Skinned" and Skins.store.weapons[name] ~= nil)
        if inClass and (query == "" or string.find(string.lower(name), query, 1, true)) then out[#out + 1] = name end
    end
    return out
end

function Skins.setValues(option, list)
    local sig = table.concat(list, "\0")
    if Skins.sigs[option] == sig then return false end
    Skins.sigs[option] = sig
    pcall(option.SetValues, option, list)
    return true
end

function Skins.weaponItems()
    local items = Skins.filtered()
    if #items == 0 then items[1] = Skins.ready and "None" or "Loading..." end
    return items
end

function Skins.syncWeapons()
    Skins.scan()
    local option = Options.skin_weapon
    if not (option and type(option.SetValues) == "function") then return end
    local items = Skins.weaponItems()
    Skins.setValues(option, items)
    local pick = Skins.classOf[option.Value] and option.Value or (Skins.classOf[items[1]] and items[1]) or nil
    if pick and pick ~= option.Value then pcall(option.SetValue, option, pick) end
    if pick and pick ~= Skins.selected then Skins.select(pick) end
    Skins.syncPresets()
end

function Skins.follow()
    local option = Options.skin_weapon
    local value = option and option.Value
    if type(value) == "string" and value ~= Skins.selected and Skins.classOf[value] then Skins.select(value) end
end

function Skins.show(name)
    local option = Options.skin_weapon
    if option and not table.find(option.Values or {}, name) then
        if Options.skin_class then pcall(Options.skin_class.SetValue, Options.skin_class, "All") end
        if Options.skin_search then pcall(Options.skin_search.SetValue, Options.skin_search, "") end
        Skins.syncWeapons()
    end
    if option then pcall(option.SetValue, option, name) end
    if Skins.selected ~= name then Skins.select(name) end
end

function Skins.image(id)
    if id == nil or id == "" then return nil end
    id = tostring(id)
    if id:match("^%d+$") then return "rbxassetid://" .. id end
    return id
end

function Skins.galleryItems()
    local database = Game.camoDatabase()
    if not database then return {} end
    local byCase, order = {}, {}
    for name in pairs(database) do
        local data = type(name) == "string" and Skins.dataset(name)
        if data then
            local case = type(data.Case) == "string" and data.Case or "Other"
            if not byCase[case] then
                byCase[case] = {}
                order[#order + 1] = case
            end
            local rarity = Skins.rarity[tonumber(data.Rarity) or 0] or Skins.rarity[0]
            table.insert(byCase[case], {
                Id = name, Name = type(data.DisplayName) == "string" and data.DisplayName or name, Image = Skins.image(data.TextureId),
                Color = rarity[2], Subtitle = rarity[1] .. " / " .. case, rank = tonumber(data.Rarity) or 0,
            })
        end
    end
    table.sort(order)
    local sets, items = Game.mods.SkinCaseUtils, {}
    for _, case in ipairs(order) do
        local skins = byCase[case]
        table.sort(skins, function(a, b)
            if a.rank ~= b.rank then return a.rank > b.rank end
            return a.Name < b.Name
        end)
        local info
        if sets and type(sets.getCaseDataset) == "function" then
            local ok, data = pcall(sets.getCaseDataset, case)
            if ok and type(data) == "table" then info = data end
        end
        local tier = info and tonumber(info.Tier)
        items[#items + 1] = {
            Id = "case:" .. case, Name = case, Children = skins, Image = Skins.image(info and info.CaseImg) or skins[1].Image,
            Color = tier and Skins.rarity[tier] and Skins.rarity[tier][2] or nil, Subtitle = (tier and "Tier " .. tier .. " / " or "") .. #skins .. " skins",
        }
    end
    return items
end

function Skins.syncCases()
    local items = Skins.galleryItems()
    Skins.cases = items
    if Skins.gallery then
        local parts = {}
        for _, case in ipairs(items) do
            parts[#parts + 1] = case.Id .. "|" .. tostring(case.Image) .. "|" .. tostring(case.Subtitle)
            for _, skin in ipairs(case.Children) do parts[#parts + 1] = skin.Id .. "|" .. tostring(skin.Image) .. "|" .. skin.Subtitle end
        end
        local sig = table.concat(parts, "\0")
        if Skins.casesSig ~= sig then
            Skins.casesSig = sig
            pcall(Skins.gallery.SetItems, Skins.gallery, items)
        end
    elseif Options.skin_case and type(Options.skin_case.SetValues) == "function" then
        local names = {}
        for _, case in ipairs(items) do names[#names + 1] = case.Name end
        if #names == 0 then names[1] = "None" end
        Skins.setValues(Options.skin_case, names)
        Skins.syncCaseSkins()
    end
    return #items > 0
end

function Skins.syncCaseSkins()
    local option = Options.skin_pick
    if not (option and type(option.SetValues) == "function") then return end
    local names, case = { "None" }, flag("skin_case", nil)
    for _, folder in ipairs(Skins.cases or {}) do
        if folder.Name == case then
            for _, skin in ipairs(folder.Children) do names[#names + 1] = skin.Id end
        end
    end
    Skins.setValues(option, names)
end

function Skins.base(name)
    local pd = Skins.playerData()
    local base, loadout = { Attachments = {} }, Skins.loadout(pd) or {}
    for _, key in ipairs({ "Primary", "Secondary", "Knife" }) do
        local slot = loadout[key]
        if type(slot) == "table" and slot.Name == name then
            if type(slot.Attachments) == "table" then base.Attachments = slot.Attachments end
            if type(slot.Camo) == "table" then base.Camo = slot.Camo end
            break
        end
    end
    pcall(function()
        local settings = pd.settings
        if not base.Camo then
            for _, byWeapon in pairs(settings.gunloadoutdata or {}) do
                local past = type(byWeapon) == "table" and byWeapon[name]
                if type(past) == "table" then
                    if type(past.Attachments) == "table" then base.Attachments = past.Attachments end
                    if type(past.Camo) == "table" then base.Camo = past.Camo end
                    break
                end
            end
        end
        local att = settings.attloadoutdata and settings.attloadoutdata[name]
        if type(att) == "table" then base.AttData = att end
    end)
    return base
end

function Skins.findModel(name)
    local content = Game.mods.ContentInterface
    if content and type(content.getWeaponModel) == "function" then
        local ok, model = pcall(content.getWeaponModel, name)
        if ok and typeof(model) == "Instance" then return model end
    end
    if content and type(content.getWeaponEntry) == "function" then
        local ok, entry = pcall(content.getWeaponEntry, name)
        if ok and type(entry) == "table" and typeof(entry.weaponModel) == "Instance" then return entry.weaponModel end
    end
    local ok, model = pcall(function()
        for _, database in ipairs(Game.contentFolders("WeaponDatabase")) do
            local classes = { Skins.classOf[name] and database:FindFirstChild(Skins.classOf[name]) }
            for _, class in ipairs(database:GetChildren()) do classes[#classes + 1] = class end
            for _, class in ipairs(classes) do
                local weapon = class:FindFirstChild(name)
                local hit = weapon and weapon:FindFirstChild(name .. " Main")
                if hit then return hit end
            end
        end
    end)
    return ok and typeof(model) == "Instance" and model or nil
end

function Skins.clone(source)
    local ok, copy = pcall(function()
        local was = source.Archivable
        source.Archivable = true
        local result = source:Clone()
        source.Archivable = was
        return result
    end)
    return ok and typeof(copy) == "Instance" and copy or nil
end

function Skins.buildModel(name)
    local content, utils = Game.mods.ContentInterface, Game.mods.WeaponUtils
    if type(name) ~= "string" then return nil, Skins.emptyText end
    if not content then return nil, "Game content not loaded yet" end
    local base = Skins.base(name)
    local camo = Skins.merge(name, base.Camo) or base.Camo
    local model, problem
    if utils and type(utils.constructWeapon) == "function" and not Knife.isKnife(name) then
        local ok, built = pcall(function()
            local compiler = Game.mods.ContentUtils
            local data
            if compiler and type(compiler.compileWeaponData) == "function" then
                data = compiler.compileWeaponData({ weaponName = name, weaponAttachments = base.Attachments })
            else
                data = content.getWeaponData(name)
            end
            if type(data) ~= "table" then error("no weapon data") end
            return utils.constructWeapon(name, data, base.Attachments, camo, base.AttData)
        end)
        if ok and typeof(built) == "Instance" then
            model = built
        else
            problem = ok and "constructWeapon returned nothing" or tostring(built)
            Util.note("skins-construct-" .. name, "skin changer: constructWeapon failed for " .. name .. ", previewing the bare model:", problem)
        end
    end
    if not model then
        local source = Skins.findModel(name)
        if not source then return nil, "Model not found: " .. name, problem end
        model = Skins.clone(source)
        if not model then return nil, "Model could not be copied: " .. name, problem end
        pcall(function()
            local nodes = model:FindFirstChild("MenuNodes")
            if nodes then nodes:Destroy() end
        end)
        if camo and utils and type(utils.textureModel) == "function" then pcall(utils.textureModel, model, camo) end
    end
    local okList, list = pcall(function() return model:GetDescendants() end)
    for _, object in ipairs(okList and list or {}) do
        pcall(function()
            if object:IsA("BasePart") then
                object.Anchored = true
                if object.Transparency == 1 and object.Name ~= "Trigger" then object:Destroy() end
            end
        end)
    end
    return model
end

function Skins.step(now)
    if Skins.saveAt and now >= Skins.saveAt then
        Skins.saveAt = nil
        Skins.save()
    end
    Skins.follow()
    Skins.recheck(now)
    if not Skins.dirty or now < Skins.buildAt then return end
    Skins.dirty = false
    if not Skins.viewport then return end
    Skins.buildAt = now + 0.15
    local name = Skins.selected
    local ok, model, reason, problem = pcall(Skins.buildModel, name)
    if not ok then model, reason, problem = nil, "Preview failed: " .. tostring(name), model end
    if typeof(model) ~= "Instance" then model = nil end
    if not model and name then
        Util.note("skins-preview-" .. name, "skin changer: " .. tostring(reason) .. (problem and " (" .. tostring(problem) .. ")" or ""))
        Skins.failed(name, now)
    else
        Skins.fail = nil
    end
    Skins.setEmpty(not model and reason or Skins.emptyText)
    local old = Skins.shown
    Skins.shown = model
    pcall(Skins.viewport.SetModel, Skins.viewport, model, Skins.keepView)
    Skins.keepView = true
    if old and old ~= model then pcall(function() old:Destroy() end) end
end

function Skins.retryKey(name)
    return table.concat({ name, tostring(Skins.classOf[name]), tostring(Skins.ready), tostring(Game.camoDatabase() ~= nil), tostring(#Game.contentFolders("WeaponDatabase")),
        tostring(Game.mods.ContentInterface ~= nil), tostring(Game.mods.WeaponUtils ~= nil) }, "|")
end

function Skins.failed(name, now)
    local fail = Skins.fail
    if not (fail and fail.name == name) then
        fail = { name = name, tries = 0, delay = Skins.retryFirst }
        Skins.fail = fail
    end
    fail.tries = fail.tries + 1
    fail.key, fail.checkAt, fail.retryAt = Skins.retryKey(name), now + 1, now + fail.delay
    fail.delay = math.min(fail.delay * 2, Skins.retryCap)
end

function Skins.recheck(now)
    local fail = Skins.fail
    if not fail or Skins.dirty or now < fail.checkAt then return end
    fail.checkAt = now + 1
    if Skins.retryKey(fail.name) ~= fail.key then
        fail.tries, fail.delay = 0, Skins.retryFirst
        Skins.dirty = true
    elseif fail.tries < Skins.retryMax and now >= fail.retryAt then
        Skins.dirty = true
    end
end

function Skins.setEmpty(text)
    local view = Skins.viewport
    if not view then return end
    if type(view.SetEmptyText) == "function" then
        pcall(view.SetEmptyText, view, text)
        return
    end
    if not (Skins.emptyLabel and propGet(Skins.emptyLabel, "Parent")) then
        Skins.emptyLabel = nil
        pcall(function()
            for _, child in ipairs(view.Frame:GetChildren()) do
                if child:IsA("TextLabel") and child.Text == Skins.emptyText then
                    Skins.emptyLabel = child
                    break
                end
            end
        end)
    end
    local label = Skins.emptyLabel
    if label and label.Text ~= text then pcall(function() label.Text = text end) end
end

function Skins.entry(create)
    local name = Skins.selected
    if not name then return nil end
    local entry = Skins.store.weapons[name]
    if not entry and create then
        entry = {}
        Skins.store.weapons[name] = entry
    end
    return entry
end

function Skins.current()
    local entry = Skins.entry(false)
    return entry and entry[Skins.slot] or nil
end

function Skins.changed()
    Skins.dirty = true
    Skins.saveAt = os.clock() + 1
    local entry = Skins.entry(false)
    if entry and next(entry) == nil then Skins.store.weapons[Skins.selected] = nil end
end

function Skins.select(name)
    if type(name) ~= "string" or not Skins.classOf[name] then name = nil end
    if name ~= Skins.selected then Skins.keepView, Skins.buildAt = false, 0 end
    Skins.selected = name
    Skins.dirty = true
    Skins.syncControls()
    Skins.syncPresets()
end

function Skins.setSlot(label)
    Skins.slot = label == "Slot 2" and "Slot2" or "Slot1"
    Skins.syncControls()
end

function Skins.hint(text)
    local now = os.clock()
    if now - Skins.hintAt < 3 then return end
    Skins.hintAt = now
    World.notify(text)
end

function Skins.setSkin(skin, on)
    if not Skins.selected then
        Skins.hint("Skin changer: pick a weapon first")
    elseif on and not Skins.dataset(skin) then
        Skins.hint("Skin changer: unknown skin " .. tostring(skin))
    elseif on then
        Skins.entry(true)[Skins.slot] = { Name = skin }
        Skins.changed()
    else
        local entry = Skins.entry(false)
        if entry and entry[Skins.slot] and entry[Skins.slot].Name == skin then
            entry[Skins.slot] = nil
            Skins.changed()
        end
    end
    Skins.syncControls()
end

function Skins.edit(group, key, value)
    if Skins.syncing then return end
    local slot = Skins.current()
    if not slot then
        Skins.hint("Skin changer: pick a skin for this slot in Cases first")
        return
    end
    slot[group] = slot[group] or {}
    slot[group][key] = value
    Skins.entry(false)[Skins.slot] = Skins.cleanSlot(slot)
    Skins.changed()
    Skins.status()
end

function Skins.effective()
    local slot = Skins.current() or {}
    local data = Skins.dataset(slot.Name) or {}
    local tex, brick = slot.TextureProperties or {}, slot.BrickProperties or {}
    local texPreset = type(data.TexturePreset) == "table" and data.TexturePreset or {}
    local brickPreset = type(data.BrickPreset) == "table" and data.BrickPreset or {}
    local values = {}
    for _, spec in ipairs(Skins.sliders) do
        local preset = spec.group == "TextureProperties" and texPreset or brickPreset
        local fallback = spec.key == "StudsPerTileV" and texPreset.StudsPerTileU or preset[spec.key]
        local custom = (spec.group == "TextureProperties" and tex or brick)[spec.key]
        local range = Skins.ranges[spec.group][spec.key]
        values[spec.flag] = math.clamp(tonumber(custom) or tonumber(fallback) or spec.default, range[1], range[2])
    end
    values.texColor = tex.Color and Skins.toColor3(tex.Color) or (typeof(texPreset.Color) == "Color3" and texPreset.Color) or WHITE
    values.texAlpha = math.clamp(tonumber(tex.Transparency) or tonumber(texPreset.Transparency) or 0, 0, 1)
    values.brickColor = brick.Color and Skins.toColor3(brick.Color) or (typeof(brickPreset.Color) == "Color3" and brickPreset.Color) or Color3.fromRGB(163, 162, 165)
    values.material = brick.Material or Skins.materialName(brickPreset.Material) or "SmoothPlastic"
    return values
end

function Skins.status()
    if not Skins.label then return end
    local slot = Skins.current()
    local text = (Skins.slot == "Slot2" and "Slot 2: " or "Slot 1: ") .. (slot and slot.Name or "no skin")
    if slot and (slot.TextureProperties or slot.BrickProperties) then text = text .. " (customised)" end
    Skins.label:SetText(text)
end

function Skins.syncControls()
    Skins.syncing = true
    pcall(function()
        local values = Skins.effective()
        for _, spec in ipairs(Skins.sliders) do
            local option = Options[spec.flag]
            if option then option:SetValue(values[spec.flag]) end
        end
        if Options.skin_tex_color then Options.skin_tex_color:SetValueRGB(values.texColor, values.texAlpha) end
        if Options.skin_brick_color then Options.skin_brick_color:SetValueRGB(values.brickColor) end
        if Options.skin_material then Options.skin_material:SetValue(values.material) end
        local slot = Skins.current()
        if Skins.gallery then
            Skins.gallery:SetValue(slot and slot.Name or nil)
        elseif Options.skin_pick then
            local name = slot and slot.Name
            local case = name and (Skins.dataset(name) or {}).Case
            if type(case) == "string" and Options.skin_case then
                Options.skin_case:SetValue(case)
                Skins.syncCaseSkins()
            end
            Options.skin_pick:SetValue(name or "None")
        end
    end)
    Skins.syncing = false
    Skins.status()
end

function Skins.resetWeapon()
    if not Skins.selected then return end
    Skins.store.weapons[Skins.selected] = nil
    Skins.dirty, Skins.saveAt = true, os.clock() + 1
    Skins.syncControls()
end

function Skins.resetSlot()
    local slot = Skins.current()
    if not slot then return end
    Skins.entry(false)[Skins.slot] = { Name = slot.Name }
    Skins.changed()
    Skins.syncControls()
end

function Skins.copySlot()
    local slot = Skins.current()
    if not slot then return end
    Skins.entry(false)[Skins.slot == "Slot1" and "Slot2" or "Slot1"] = Skins.copy(slot)
    Skins.changed()
    World.notify("Skin changer: copied to " .. (Skins.slot == "Slot1" and "Slot 2" or "Slot 1"))
end

function Skins.blueprints()
    if Skins.bp then return Skins.bp end
    local content = Game.mods.ContentInterface
    local list = {}
    if content and type(content.getAllBlueprints) == "function" and type(content.getBlueprintData) == "function" then
        local ok, ids = pcall(content.getAllBlueprints)
        for _, id in ipairs(ok and type(ids) == "table" and ids or {}) do
            local okData, blueprint = pcall(content.getBlueprintData, id)
            local camo = okData and type(blueprint) == "table" and Skins.cleanCamo(blueprint.weaponCamo)
            if camo then
                list[#list + 1] = { name = tostring(blueprint.itemName or id), weapon = tostring(blueprint.weaponName or "?"), camo = camo }
            end
        end
    end
    if #list > 0 then Skins.bp = list end
    return list
end

function Skins.presets(source)
    local found = { list = {}, byName = {}, weaponOf = {} }
    local query = string.lower(tostring(flag("skin_preset_search", "") or ""):match("^%s*(.-)%s*$"))
    local function add(label, camo, weapon)
        if found.byName[label] then return end
        if query ~= "" and not (string.find(string.lower(label), query, 1, true) or (weapon and string.find(string.lower(weapon), query, 1, true))) then return end
        found.byName[label], found.weaponOf[label] = camo, weapon
        found.list[#found.list + 1] = label
    end
    if source == "Community" then
        for _, preset in ipairs(Skins.community) do
            local camo = Skins.cleanCamo({ Slot1 = preset[2], Slot2 = preset[3] or preset[2] })
            if camo then add(preset[1], camo) end
        end
        return found
    end
    if source == "Blueprints" then
        local mode = flag("skin_preset_weapon", "Selected weapon")
        for _, blueprint in ipairs(Skins.blueprints()) do
            local weapon = blueprint.weapon
            if mode == "Selected weapon" then
                if weapon == Skins.selected then add(blueprint.name, blueprint.camo, weapon) end
            elseif mode == "All" or Skins.classOf[weapon] then
                add(weapon .. " \226\128\147 " .. blueprint.name, blueprint.camo, weapon)
            end
        end
    else
        for name, camo in pairs(Skins.store.presets) do add(name, camo) end
    end
    table.sort(found.list)
    return found
end

function Skins.syncPresets()
    local option = Options.skin_preset
    if not (option and type(option.SetValues) == "function") then return end
    local items = Skins.presets(flag("skin_preset_src", "Community")).list
    local list = {}
    for index, name in ipairs(items) do list[index] = name end
    if #list == 0 then list[1] = "None" end
    Skins.setValues(option, list)
    if not table.find(list, option.Value) then pcall(option.SetValue, option, list[1]) end
end

function Skins.applyPreset()
    local name = flag("skin_preset", nil)
    local found = Skins.presets(flag("skin_preset_src", "Community"))
    local camo, weapon = found.byName[name], found.weaponOf[name]
    if not camo then return Skins.hint("Skin changer: pick a preset first") end
    if weapon and weapon ~= Skins.selected then
        if not Skins.classOf[weapon] then return World.notify("Skin changer: you do not own " .. weapon .. ", blueprint not applied") end
        Skins.show(weapon)
    end
    if not Skins.selected then return Skins.hint("Skin changer: pick a weapon first") end
    local entry, applied, skipped = Skins.entry(true), 0, {}
    for _, tag in ipairs(Skins.slots) do
        local slot = camo[tag]
        if slot and Skins.dataset(slot.Name) then
            entry[tag] = Skins.copy(slot)
            applied = applied + 1
        elseif slot then
            skipped[#skipped + 1] = slot.Name
        end
    end
    if applied > 0 then
        for _, tag in ipairs(Skins.slots) do
            if not camo[tag] then entry[tag] = nil end
        end
    end
    Skins.changed()
    Skins.syncControls()
    if #skipped > 0 then World.notify("Skin changer: skipped unknown skin " .. table.concat(skipped, ", ")) end
    return applied
end

function Skins.savePreset()
    local name = tostring(flag("skin_preset_name", "") or ""):match("^%s*(.-)%s*$")
    local entry = Skins.entry(false)
    if name == "" then return Skins.hint("Skin changer: type a preset name first") end
    if not entry then return Skins.hint("Skin changer: this weapon has no skin to save") end
    Skins.store.presets[name] = Skins.copy(entry)
    Skins.save()
    if Options.skin_preset_search then pcall(Options.skin_preset_search.SetValue, Options.skin_preset_search, "") end
    if Options.skin_preset_src then Options.skin_preset_src:SetValue("Saved") end
    Skins.syncPresets()
    pcall(function() Options.skin_preset:SetValue(name) end)
    World.notify("Skin changer: saved preset " .. name)
end

function Skins.deletePreset()
    if flag("skin_preset_src", "Community") ~= "Saved" then return Skins.hint("Skin changer: only saved presets can be deleted") end
    local name = flag("skin_preset", nil)
    if not Skins.store.presets[name] then return end
    Skins.store.presets[name] = nil
    Skins.save()
    Skins.syncPresets()
end

function Skins.canSave()
    if Skins.writable == nil then
        Skins.writable = type(writefile) == "function"
        if not Skins.writable then Util.note("skins-nosave", "skin changer: no writefile in this executor, skins are not saved") end
    end
    return Skins.writable
end

function Skins.save()
    if not Skins.canSave() then return end
    local ok, text = pcall(function()
        return game:GetService("HttpService"):JSONEncode({ version = 1, weapons = Skins.store.weapons, presets = Skins.store.presets })
    end)
    if ok and type(text) == "string" then Util.guard("skins-save", writefile, Skins.file, text) end
end

function Skins.load()
    if type(readfile) ~= "function" then return false end
    if type(isfile) == "function" then
        local okHas, has = pcall(isfile, Skins.file)
        if not (okHas and has) then return false end
    end
    local ok, data = pcall(function() return game:GetService("HttpService"):JSONDecode(readfile(Skins.file)) end)
    if not (ok and type(data) == "table") then return false end
    Skins.store.weapons = Skins.cleanEntries(data.weapons)
    Skins.store.presets = Skins.cleanEntries(data.presets)
    return true
end

function Skins.refresh()
    local cases = Skins.syncCases()
    Skins.syncWeapons()
    Skins.syncPresets()
    Skins.synced = cases and Skins.ready
    return Skins.synced
end

function Skins.hook()
    for _, spec in ipairs({ { "FirearmObject", "skinFire" }, { "MeleeObject", "skinMelee" } }) do
        local owner, key = Game.mods[spec[1]], spec[2]
        if type(owner) == "table" and not Game.hooked[key] then
            Game.hooked[key] = Util.hook(owner, "new", function(original)
                if key == "skinFire" then
                    return function(character, index, name, attachments, camo, ...)
                        local ok, swapped = pcall(Skins.camoFor, name, camo)
                        if ok and swapped then camo = swapped end
                        return original(character, index, name, attachments, camo, ...)
                    end
                end
                return function(character, index, name, camo, ...)
                    local ok, swapped = pcall(Skins.camoFor, name, camo)
                    if ok and swapped then camo = swapped end
                    return original(character, index, name, camo, ...)
                end
            end)
        end
    end
    if not Skins.synced then Skins.refresh() end
end

Skins.load()

Util.onUnload(function()
    if Skins.saveAt then Skins.save() end
    Skins.saveAt = nil
    if Skins.shown then pcall(function() Skins.shown:Destroy() end) end
    Skins.shown = nil
end)

-- Weapon mods: one global profile for every firearm.
-- compileWeaponData can hand back the shared base table (no attachments), so each weapon built by FirearmObject.new
-- gets a shallow copy and every managed key is rewritten from the original whenever a setting changes.
Game.wmods = {
    live = setmetatable({}, { __mode = "k" }), pristine = setmetatable({}, { __mode = "k" }), aim = setmetatable({}, { __mode = "k" }),
    building = false, sig = nil, stepAt = 0,
    KEYS = { "hipfirespread", "choke", "xbias", "ybias", "equipspeed", "unequipspeed", "equiptime", "unequiptime", "unaimspeed", "unmagnifyspeed",
        "restrictedads", "proneonly", "swingmod", "aimswingmod", "nomuzzleeffects", "crossexpansion", "straightpull", "firemodes", "firecap", "burstfirerate", "animations" },
    -- FirearmStats copies these from the data at construction, so they are modded on the aim stat objects instead
    AIM_KEYS = { "aimspeed", "unaimspeed", "magnifyspeed", "unmagnifyspeed", "firerate", "aimedfirerate" },
    -- applied only after the aim stats exist, otherwise the copy above would carry the scaled value into them
    LATE = { unaimspeed = true, unmagnifyspeed = true },
}

do
    local W = Game.wmods

    function W.factors()
        local beh, risky = flag("wmod_beh", false), flag("wmod_risky", false)
        return {
            spread = beh and math.clamp(flag("wmod_spread", 100), 0, 100) / 100 or 1,
            equip = beh and math.clamp(flag("wmod_equip", 100), 100, 200) / 100 or 1,
            aim = beh and math.clamp(flag("wmod_aim", 100), 100, 300) / 100 or 1,
            noads = beh and flag("wmod_noadsrestrict", false),
            noswing = flag("wmod_noswing", false),
            noflash = flag("wmod_noflash", false),
            bloom = math.clamp(flag("wmod_crossbloom", 100), 0, 100) / 100,
            straight = flag("wmod_straightpull", false),
            auto = risky and flag("wmod_auto", false),
            fire = risky and math.clamp(flag("wmod_firerate", 100), 100, 115) / 100 or 1,
            reload = risky and math.clamp(flag("wmod_reload", 100), 100, 130) / 100 or 1,
        }
    end

    function W.signature(f)
        return string.format("%.3f|%.3f|%.3f|%s|%s|%s|%.3f|%s|%s|%.3f|%.3f", f.spread, f.equip, f.aim, tostring(f.noads), tostring(f.noswing),
            tostring(f.noflash), f.bloom, tostring(f.straight), tostring(f.auto), f.fire, f.reload)
    end

    -- idempotent: every managed key starts again from the original, so a weapon whose `choke` was nil goes back to nil
    function W.apply(copy, f, late)
        local orig = W.pristine[copy]
        if not orig then return end
        for _, key in ipairs(W.KEYS) do
            if late or not W.LATE[key] then copy[key] = orig[key] end
        end
        local function scale(key, k)
            if k ~= 1 and (late or not W.LATE[key]) and type(orig[key]) == "number" then copy[key] = orig[key] * k end
        end
        scale("hipfirespread", f.spread)
        if f.spread ~= 1 then
            -- one knob for the pellet/cone spread whichever base formula the weapon uses (crosssize also sizes the HUD, so it is left alone)
            copy.choke = true
            copy.xbias = (tonumber(orig.xbias) or 1) * f.spread
            copy.ybias = (tonumber(orig.ybias) or 1) * f.spread
        end
        scale("equipspeed", f.equip)
        scale("unequipspeed", f.equip)
        scale("equiptime", 1 / f.equip)
        scale("unequiptime", 1 / f.equip)
        scale("unaimspeed", f.aim)
        scale("unmagnifyspeed", f.aim)
        if f.noads then
            if orig.restrictedads then copy.restrictedads = false end
            if orig.proneonly then copy.proneonly = false end
        end
        if f.noswing then copy.swingmod, copy.aimswingmod = 0, 0 end
        if f.noflash then copy.nomuzzleeffects = true end
        scale("crossexpansion", f.bloom)
        if f.straight then copy.straightpull = true end
        if f.auto and type(orig.firemodes) == "table" and not table.find(orig.firemodes, true) then
            local modes = table.clone(orig.firemodes)
            modes[#modes + 1] = true
            copy.firemodes = modes
        end
        scale("firecap", f.fire)
        scale("burstfirerate", f.fire)
        if (f.fire ~= 1 or f.reload ~= 1) and type(orig.animations) == "table" then
            -- lower timescale = shorter animation; onfire also caps the fire rate (_effectiveAnimationFirerate, read at build)
            local anims = table.clone(orig.animations)
            for name, entry in pairs(orig.animations) do
                local k = 1
                if type(name) == "string" and string.find(string.lower(name), "reload", 1, true) then
                    k = f.reload
                elseif name == orig.onfireanim or name == orig.onfireaimedanim then
                    k = f.fire
                end
                if k ~= 1 and type(entry) == "table" then
                    local scaled = table.clone(entry)
                    scaled.timescale = (tonumber(entry.timescale) or 0.5) / k
                    anims[name] = scaled
                end
            end
            copy.animations = anims
        end
    end

    function W.applyAim(object, f)
        local modes = object._weaponData and object._weaponData.firemodes
        for _, stat in ipairs(type(object._activeAimStats) == "table" and object._activeAimStats or {}) do
            local saved = W.aim[stat]
            if not saved then
                saved = {}
                for _, key in ipairs(W.AIM_KEYS) do saved[key] = stat[key] end
                W.aim[stat] = saved
            end
            for _, key in ipairs(W.AIM_KEYS) do stat[key] = saved[key] end
            for _, key in ipairs({ "aimspeed", "unaimspeed", "magnifyspeed", "unmagnifyspeed" }) do
                if f.aim ~= 1 and type(saved[key]) == "number" then stat[key] = saved[key] * f.aim end
            end
            if f.fire ~= 1 and type(saved.aimedfirerate) == "number" then stat.aimedfirerate = saved.aimedfirerate * f.fire end
            local rates = saved.firerate
            if type(rates) == "number" then
                if f.fire ~= 1 then stat.firerate = rates * f.fire end
            elseif type(rates) == "table" then
                -- variable fire rate is indexed by fire mode, so a forced auto mode needs an entry too
                local out, top = {}, 0
                for index, rate in pairs(rates) do
                    out[index] = type(rate) == "number" and rate * f.fire or rate
                    if type(rate) == "number" then top = math.max(top, rate * f.fire) end
                end
                if type(modes) == "table" then
                    for index = 1, #modes do
                        if out[index] == nil and top > 0 then out[index] = top end
                    end
                end
                stat.firerate = out
            end
        end
        if type(modes) == "table" and modes[object._firemodeIndex] == nil then
            object._firemodeIndex = 1
            pcall(object.updateFiremodeStability, object)
        end
    end

    function W.adopt(object)
        local copy = type(object) == "table" and object._weaponData
        if not (copy and W.pristine[copy]) then return end
        W.live[object] = copy
        local f = W.factors()
        W.apply(copy, f, true)
        W.applyAim(object, f)
    end

    function W.refresh(f)
        for object, copy in pairs(W.live) do
            pcall(W.apply, copy, f, true)
            pcall(W.applyAim, object, f)
        end
    end

    function W.recoil(original)
        return function(self, ...)
            if not flag("wmod_recoil", false) then return original(self, ...) end
            local all = math.clamp(flag("wmod_recoil_all", 100), 0, 100) / 100
            local swapped = {}
            -- a scaled applyImpulse on each receiver for this one call only: the loadout menu's RecoilSprings stay untouched
            local function scale(target, k, camera)
                if type(target) ~= "table" or k == 1 or rawget(target, "applyImpulse") ~= nil then return end
                local base = target.applyImpulse
                if type(base) ~= "function" then return end
                if camera then
                    rawset(target, "applyImpulse", function(object, m, ...) return base(object, (m or 1) * k, ...) end)
                else
                    rawset(target, "applyImpulse", function(object, cf, m, ...) return base(object, cf, (m or 1) * k, ...) end)
                end
                swapped[#swapped + 1] = target
            end
            scale(self._translationSprings, all * math.clamp(flag("wmod_recoil_disp", 100), 0, 100) / 100)
            scale(self._rotationSprings, all * math.clamp(flag("wmod_recoil_rot", 100), 0, 100) / 100)
            scale(Game.gameCamera(), all * math.clamp(flag("wmod_recoil_cam", 100), 0, 100) / 100, true)
            local result = table.pack(pcall(original, self, ...))
            for _, target in ipairs(swapped) do rawset(target, "applyImpulse", nil) end
            if not result[1] then error(result[2], 0) end
            return table.unpack(result, 2, result.n)
        end
    end

    local STYLES = {
        ["In-And-Out"] = function(phase, amp) return CFrame.new(0, 0, amp * math.sin(phase)) * CFrame.Angles(amp * 0.15 * math.sin(phase), 0, 0) end,
        ["Side-To-Side"] = function(phase, amp) return CFrame.new(amp * math.sin(phase / 2), 0, 0) * CFrame.Angles(0, 0, -amp * 0.1 * math.sin(phase / 2)) end,
        ["Figure-8"] = function(phase, amp) return CFrame.new(amp * math.sin(phase / 2), amp * 0.5 * math.sin(phase), 0) end,
        ["Bounce"] = function(phase, amp) return CFrame.new(0, -amp * 0.6 * math.abs(math.sin(phase)), 0) end,
    }

    function W.customSway(object)
        local character = object._characterObject
        local distance, speed = character:getWalkValues()
        local rate = math.clamp(flag("wmod_cws_speed", 100), 25, 300) / 100
        local amp = math.clamp(flag("wmod_cws_amount", 0.1), 0, 1)
        local phase
        if flag("wmod_cws_vel", true) then
            -- one cycle per ~5 studs walked, amplitude follows how fast you move
            phase = (tonumber(distance) or 0) * 2 * math.pi / 5 * rate
            local walk = type(character._baseWalkSpeed) == "number" and character._baseWalkSpeed > 0 and character._baseWalkSpeed or 14
            amp = amp * math.clamp((tonumber(speed) or 0) / walk, 0, 1)
        else
            phase = os.clock() * 2 * math.pi * 1.6 * rate
        end
        if flag("wmod_cws_aimfade", true) then amp = amp * (1 - Game.aimProgress(object)) end
        local style = STYLES[flag("wmod_cws_style", "In-And-Out")] or STYLES["In-And-Out"]
        return style(phase, amp)
    end

    function W.hook()
        local mods, hooked = Game.mods, Game.hooked
        local fire = mods.FirearmObject
        if type(mods.ContentUtils) == "table" and not hooked.wmodCompile then
            hooked.wmodCompile = Util.hook(mods.ContentUtils, "compileWeaponData", function(original)
                return function(...)
                    local data = original(...)
                    -- only the compile inside our own FirearmObject.new: skin previews and the third-person bodies get the original
                    if W.building ~= true or type(data) ~= "table" then return data end
                    W.building = "done"
                    local copy = table.clone(data)
                    W.pristine[copy] = data
                    pcall(W.apply, copy, W.factors(), false)
                    return copy
                end
            end)
        end
        if type(fire) ~= "table" then return end
        if not hooked.wmodNew then
            hooked.wmodNew = Util.hook(fire, "new", function(original)
                return function(...)
                    W.building = true
                    local result = table.pack(pcall(original, ...))
                    W.building = false
                    if not result[1] then error(result[2], 0) end
                    pcall(W.adopt, result[2])
                    return table.unpack(result, 2, result.n)
                end
            end)
        end
        if not hooked.wmodRecoil then hooked.wmodRecoil = Util.hook(fire, "impulseSprings", W.recoil) end
        if not hooked.wmodWalk then
            hooked.wmodWalk = Util.hook(fire, "computeWalkSway", function(original)
                return function(self, ...)
                    if flag("wmod_nowalksway", false) then return CFrame.identity end
                    if flag("wmod_cws", false) then
                        local ok, frame = pcall(W.customSway, self)
                        if ok and typeof(frame) == "CFrame" then return frame end
                    end
                    return original(self, ...)
                end
            end)
        end
        if not hooked.wmodGun then
            hooked.wmodGun = Util.hook(fire, "computeGunSway", function(original)
                return function(self, ...)
                    if flag("wmod_nogunsway", false) then return CFrame.identity end
                    return original(self, ...)
                end
            end)
        end
        for _, spec in ipairs({ { "MeleeObject", "walkSway", "wmod_nowalksway" }, { "MeleeObject", "meleeSway", "wmod_nogunsway" },
            { "GrenadeObject", "walkSway", "wmod_nowalksway" }, { "GrenadeObject", "modelSway", "wmod_nogunsway" } }) do
            local owner, key = mods[spec[1]], "wmod" .. spec[1] .. spec[2]
            if type(owner) == "table" and not hooked[key] then
                hooked[key] = Util.hook(owner, spec[2], function(original)
                    return function(self, ...)
                        if flag("wmod_sway_all", false) and flag(spec[3], false) then return CFrame.identity end
                        return original(self, ...)
                    end
                end)
            end
        end
    end

    function W.step(now)
        if now < W.stepAt then return end
        W.stepAt = now + 0.25
        local f = W.factors()
        local sig = W.signature(f)
        if sig ~= W.sig then
            W.sig = sig
            W.refresh(f)
        end
        if W.label then
            local weapon = Game.weapon()
            local text = "Weapon: none"
            if weapon and Game.isFirearm(weapon) then
                text = "Weapon: " .. tostring(weapon.weaponName) .. (W.live[weapon] and " (modded)" or " (built before load, respawn)")
            end
            if W.labelText ~= text then W.labelText = text; W.label:SetText(text) end
        end
    end

    Util.onUnload(function()
        for object, copy in pairs(W.live) do
            local orig = W.pristine[copy]
            if orig then
                pcall(function()
                    object._weaponData, object.weaponData = orig, orig
                    for _, stat in ipairs(object._activeAimStats or {}) do
                        local saved = W.aim[stat]
                        if saved then
                            for _, key in ipairs(W.AIM_KEYS) do stat[key] = saved[key] end
                        end
                    end
                    if type(orig.firemodes) == "table" and orig.firemodes[object._firemodeIndex] == nil then
                        object._firemodeIndex = 1
                        pcall(object.updateFiremodeStability, object)
                    end
                end)
            end
            W.live[object] = nil
        end
    end)
end

local Watch = {
    log = {}, seen = {}, skip = {}, conns = {}, cap = 200, shown = 8, period = 5, nilEvery = 3, gen = 0, on = false, notifyAt = -math.huge, file = "Aster/PhantomForces/watch_log.txt",
    scripts = { ModuleScript = true, LocalScript = true, Script = true },
    databases = { "WeaponDatabase", "AttachmentDatabase" },
    idleText = "No new scripts or modules since the baseline", offText = "Off: turn on to take a baseline and log new scripts",
}

function Watch.path(object)
    local ok, full = pcall(function() return object:GetFullName() end)
    if ok and type(full) == "string" then return full end
    local names, node = {}, object
    while node and #names < 32 do
        table.insert(names, 1, tostring(propGet(node, "Name")))
        node = propGet(node, "Parent")
    end
    return table.concat(names, ".")
end

function Watch.digest(text)
    local hash = 5381
    for index = 1, #text do hash = (hash * 33 + string.byte(text, index)) % 4294967296 end
    return string.format("%08x", math.floor(hash))
end

function Watch.hash(object)
    if type(getscripthash) == "function" then
        local ok, hash = pcall(getscripthash, object)
        if ok and hash ~= nil then return tostring(hash) end
    end
    if type(getscriptbytecode) == "function" then
        local ok, code = pcall(getscriptbytecode, object)
        if ok and type(code) == "string" and code ~= "" then return Watch.digest(code) .. "/" .. #code end
    end
    return nil
end

function Watch.stamp()
    local ok, text = pcall(os.date, "%H:%M:%S")
    return ok and type(text) == "string" and text or string.format("%.1f", os.clock())
end

function Watch.short(name)
    if #name > 48 then return "..." .. string.sub(name, -45) end
    return name
end

function Watch.render()
    if not Watch.label then return end
    local lines = {}
    for index = math.max(1, #Watch.log - Watch.shown + 1), #Watch.log do
        local entry = Watch.log[index]
        lines[#lines + 1] = entry.time .. " " .. entry.class .. " " .. Watch.short(entry.name)
    end
    Watch.label:SetText(#lines > 0 and table.concat(lines, "\n") or (Watch.on and Watch.idleText or Watch.offText))
end

function Watch.check(object, via)
    if Watch.seen[object] then return end
    Watch.seen[object] = true
    local class = tostring(propGet(object, "ClassName") or "?")
    local parent = propGet(object, "Parent")
    local entry = { time = Watch.stamp(), class = class, name = Watch.path(object), parent = parent and Watch.path(parent) or "nil", via = via, hash = Watch.scripts[class] and Watch.hash(object) or nil }
    entry.line = string.format("%s %s %s (parent %s, via %s)%s", entry.time, class, entry.name, entry.parent, via, entry.hash and " hash " .. entry.hash or "")
    table.insert(Watch.log, entry)
    if #Watch.log > Watch.cap then table.remove(Watch.log, 1) end
    if flag("misc_watch_print", false) then print("[Aster watch] " .. entry.line) end
    local now = os.clock()
    if flag("misc_watch_notify", true) and now >= Watch.notifyAt then
        Watch.notifyAt = now + 1
        World.notify("Script watcher: new " .. class .. " " .. Watch.short(entry.name))
    end
    Watch.render()
end

function Watch.children(object)
    local ok, list = pcall(function() return object:GetChildren() end)
    return ok and type(list) == "table" and list or {}
end

function Watch.each(fn, skipNil)
    for _, source in ipairs({ { "getloadedmodules", getloadedmodules }, { "getrunningscripts", getrunningscripts }, { "getnilinstances", not skipNil and getnilinstances } }) do
        local ok, list = false, nil
        if type(source[2]) == "function" then ok, list = pcall(source[2]) end
        for _, object in ipairs(ok and type(list) == "table" and list or {}) do
            if typeof(object) == "Instance" and not Watch.seen[object] and not Watch.skip[object] then
                if Watch.scripts[propGet(object, "ClassName")] then fn(object, source[1]) else Watch.skip[object] = true end
            end
        end
    end
    for _, name in ipairs(Watch.databases) do
        for _, database in ipairs(Game.contentFolders(name)) do
            for _, child in ipairs(Watch.children(database)) do
                if not Watch.seen[child] then fn(child, name) end
                for _, entry in ipairs(Watch.children(child)) do
                    if not Watch.seen[entry] then fn(entry, name) end
                end
            end
        end
    end
end

function Watch.listen(root, classes, via)
    if not root then return nil end
    local ok, connection = pcall(function()
        return root.DescendantAdded:Connect(function(object)
            if classes[object.ClassName] then Watch.check(object, via) end
        end)
    end)
    if not (ok and connection) then return nil end
    Watch.conns[#Watch.conns + 1] = connection
    return connection
end

function Watch.watchCharacter(character)
    if Watch.charConn then pcall(function() Watch.charConn:Disconnect() end) end
    Watch.charConn = nil
    if character then Watch.charConn = Watch.listen(character, Watch.scripts, "Character") end
end

function Watch.schedule(gen, count)
    task.delay(Watch.period, function()
        if Watch.gen ~= gen or not Watch.on then return end
        count = (count or 0) + 1
        Util.guard("watch", Watch.each, Watch.check, count % Watch.nilEvery ~= 0)
        Watch.schedule(gen, count)
    end)
end

function Watch.start()
    Watch.stop()
    Watch.on, Watch.gen = true, Watch.gen + 1
    Watch.seen, Watch.skip = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
    Util.guard("watch-baseline", Watch.each, function(object) Watch.seen[object] = true end)
    local function service(name)
        local ok, found = pcall(function() return game:GetService(name) end)
        return ok and found or nil
    end
    local function child(name)
        local ok, found = pcall(function() return LocalPlayer:FindFirstChild(name) or LocalPlayer:FindFirstChildOfClass(name) end)
        return ok and found or nil
    end
    Watch.listen(service("ReplicatedStorage"), Watch.scripts, "ReplicatedStorage")
    Watch.listen(service("ReplicatedFirst"), Watch.scripts, "ReplicatedFirst")
    Watch.listen(child("PlayerScripts"), Watch.scripts, "PlayerScripts")
    Watch.listen(child("PlayerGui"), Watch.scripts, "PlayerGui")
    Watch.watchCharacter(propGet(LocalPlayer, "Character"))
    pcall(function()
        Watch.conns[#Watch.conns + 1] = LocalPlayer.CharacterAdded:Connect(function(character) Watch.watchCharacter(character) end)
    end)
    Watch.schedule(Watch.gen)
    Watch.render()
end

function Watch.stop()
    Watch.on, Watch.gen = false, Watch.gen + 1
    for _, connection in ipairs(Watch.conns) do pcall(function() connection:Disconnect() end) end
    Watch.conns, Watch.charConn = {}, nil
    Watch.seen, Watch.skip = {}, {}
end

function Watch.set(value)
    if value then Watch.start() else Watch.stop() end
    Watch.render()
end

function Watch.dump()
    local lines, count = { "Aster script watcher dump " .. Watch.stamp(), "", "Loaded modules:" }, 0
    if type(getloadedmodules) == "function" then
        local ok, list = pcall(getloadedmodules)
        for _, module in ipairs(ok and type(list) == "table" and list or {}) do
            count = count + 1
            lines[#lines + 1] = Watch.path(module) .. (propGet(module, "Parent") and "" or " (nil parent)")
        end
    else
        lines[#lines + 1] = "getloadedmodules is not available in this executor"
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Watch log:"
    for _, entry in ipairs(Watch.log) do lines[#lines + 1] = entry.line end
    local ok, problem = pcall(function() writefile(Watch.file, table.concat(lines, "\n")) end)
    World.notify(ok and "Wrote " .. count .. " modules to " .. Watch.file or "Dump failed: " .. tostring(problem))
end

Util.onUnload(Watch.stop)

local Corpse = { recs = setmetatable({}, { __mode = "k" }), owned = setmetatable({}, { __mode = "k" }), held = setmetatable({}, { __mode = "k" }), bodyNames = {}, lifetime = 30, matchRange = 10, scanAt = 0 }

for _, name in ipairs(PART_NAMES) do Corpse.bodyNames[name] = true end

function Corpse.container()
    local cached = Corpse.folder
    if cached and propGet(cached, "Parent") then return cached end
    Corpse.folder, Corpse.connected = nil, nil
    local ignore = Workspace:FindFirstChild("Ignore")
    local folder = ignore and ignore:FindFirstChild("DeadBody")
    if not folder then return nil end
    Corpse.folder = folder
    return folder
end

function Corpse.kindOf(model)
    local torso = model:FindFirstChild("Torso")
    local position = torso and propGet(torso, "Position")
    if typeof(position) ~= "Vector3" then return "enemy" end
    local best, kind = Corpse.matchRange, "enemy"
    for _, record in pairs(Entities.byPlayer) do
        if typeof(record.pos) == "Vector3" then
            local distance = (record.pos - position).Magnitude
            if distance < best then best, kind = distance, record.enemy == false and "team" or "enemy" end
        end
    end
    if typeof(Corpse.localPos) == "Vector3" and (Corpse.localPos - position).Magnitude < best then kind = "local" end
    return kind
end

function Corpse.add(model, now)
    if Corpse.recs[model] or not on("chams_dead") or propGet(model, "Parent") == nil then return end
    local items = Local.build(model, "weapon")
    for _, item in ipairs(items) do
        local node = item.inst
        for _ = 1, 12 do
            local parent = propGet(node, "Parent")
            if not parent or parent == model then break end
            node = parent
        end
        item.extra = not Corpse.bodyNames[propGet(node, "Name")]
    end
    Corpse.recs[model] = { items = items, kind = Corpse.kindOf(model), born = now, sig = nil }
end

Corpse.kindFlags = {
    { kind = "enemy", on = "chams_dead_enemy", color = "chams_dead_enemy_color" },
    { kind = "team", on = "chams_dead_team", color = "chams_dead_team_color" },
    { kind = "local", on = "chams_dead_local", color = "chams_dead_local_color" },
}

function Corpse.state()
    local last = Corpse.last
    local materialName, texture, refl = val("chams_dead_mat") or "ForceField", val("chams_dead_tex") or "None", val("chams_dead_refl") or 0
    local hide, fade = on("chams_dead_hide") == true, val("chams_dead_fade") or 0
    local same = last and last.materialName == materialName and last.texture == texture and last.refl == refl and last.hide == hide and last.fade == fade
    if same then
        for _, spec in ipairs(Corpse.kindFlags) do
            local entry = last.kinds[spec.kind]
            if entry.enabled ~= (on(spec.on) == true) or entry.color ~= (val(spec.color) or WHITE) or entry.alpha ~= Util.alpha(spec.color, 0) then
                same = false
                break
            end
        end
    end
    if same then return last end
    local state = { materialName = materialName, texture = texture, refl = refl, hide = hide, fade = fade, kinds = {}, sig = (last and last.sig or 0) + 1 }
    for _, spec in ipairs(Corpse.kindFlags) do
        state.kinds[spec.kind] = { enabled = on(spec.on) == true, color = val(spec.color) or WHITE, alpha = Util.alpha(spec.color, 0) }
    end
    Corpse.last = state
    local okMaterial, material = pcall(function() return Enum.Material[state.materialName] end)
    state.material = okMaterial and material or nil
    state.textureId = state.materialName == "ForceField" and Local.textures[state.texture] or ""
    return state
end

function Corpse.style(rec, state, now)
    local entry = state.kinds[rec.kind]
    local spec
    if entry.enabled and state.material then
        local alpha = entry.alpha
        if state.fade > 0 then
            local fadeStart = Corpse.lifetime - state.fade
            local age = now - rec.born
            if age > fadeStart then alpha = alpha + (1 - alpha) * math.clamp((age - fadeStart) / state.fade, 0, 1) end
        end
        spec = { color = entry.color, alpha = alpha, material = state.material, texture = state.textureId, refl = state.refl,
            vertex = Vector3.new(entry.color.R, entry.color.G, entry.color.B) }
    end
    for _, item in ipairs(rec.items) do
        Local.applyItem(item, spec, spec and state.hide and item.extra)
    end
end

function Corpse.restoreAll()
    for model, rec in pairs(Corpse.recs) do
        if Corpse.owned[model] then
            Corpse.held[model] = rec
        else
            for _, item in ipairs(rec.items) do Local.applyItem(item, nil, nil) end
        end
        Corpse.recs[model] = nil
    end
end

function Corpse.release(model)
    Corpse.owned[model] = nil
    local held, rec = Corpse.held[model], Corpse.recs[model]
    Corpse.held[model] = nil
    if held then
        for _, item in ipairs(held.items) do Local.applyItem(item, nil, nil) end
    end
    if rec then rec.sig = nil end
end

function Corpse.step(now)
    if not on("chams_dead") then
        if next(Corpse.recs) then Corpse.restoreAll() end
        return
    end
    local root = Game.rootPart()
    if root then Corpse.localPos = propGet(root, "Position") end
    local folder = Corpse.container()
    if folder and not Corpse.connected then
        Corpse.connected = true
        pcall(function()
            Util.track(folder.ChildAdded:Connect(function(child) Util.guard("corpseadd", Corpse.add, child, os.clock()) end))
        end)
    end
    if folder and now >= Corpse.scanAt then
        Corpse.scanAt = now + 1
        local ok, children = pcall(folder.GetChildren, folder)
        if ok and type(children) == "table" then
            for _, child in ipairs(children) do Corpse.add(child, now) end
        end
    end
    if next(Corpse.recs) == nil then return end
    local state = Corpse.state()
    for model, rec in pairs(Corpse.recs) do
        if propGet(model, "Parent") == nil then
            Corpse.recs[model] = nil
        elseif Corpse.owned[model] then
            rec.sig = nil
        elseif rec.sig ~= state.sig or (state.fade > 0 and now - rec.born > Corpse.lifetime - state.fade) then
            rec.sig = state.sig
            Corpse.style(rec, state, now)
        end
    end
end

Util.onUnload(Corpse.restoreAll)

local KillFx = {
    events = {}, pending = {}, kept = {}, fired = setmetatable({}, { __mode = "k" }), maxEvents = 6, fx = {}, window = 2, near = 6,
    names = { "Dissolve", "Lightning", "Shockwave", "Sparks", "Pillar", "Screen flash", "Soul rip", "Pixelate", "Glitch", "Tombstone", "Blackout ring", "Firework", "Crystallize", "Holo-scan", "Anime slash" },
    glow = "rbxasset://textures/particles/sparkles_main.dds",
    corpseNames = { "Zero-G float", "Ascend", "Ragdoll launch", "Black hole", "Disintegrate", "Ghost", "Freeze", "Confetti",
        "Melt", "Spaghettify", "Balloon", "Orbit", "Glass shatter", "Magnetize", "Puppet", "Time freeze", "Implode", "Vaporize" },
    movers = { ["Zero-G float"] = true, Ascend = true, ["Ragdoll launch"] = true, ["Black hole"] = true, Melt = true, Spaghettify = true, Balloon = true,
        Orbit = true, ["Glass shatter"] = true, Magnetize = true, Puppet = true, ["Time freeze"] = true, Implode = true },
    settle = 5, ice = Color3.fromRGB(170, 220, 255),
}

local function fxRand(low, high) return low + (high - low) * math.random() end

function KillFx.make(ev, class, props, parent)
    local object = Instance.new(class)
    object.Name = Util.randomName()
    ev.group[#ev.group + 1] = object
    for key, value in pairs(props) do object[key] = value end
    object.Parent = parent or ev.root
    return object
end

function KillFx.anchor(ev, pos, size)
    return KillFx.make(ev, "Part", {
        Anchored = true, CanCollide = false, CanQuery = false, CanTouch = false, CastShadow = false,
        Transparency = 1, Size = size or Vector3.new(1, 1, 1), Position = pos,
    })
end

function KillFx.beam(ev, parent, a0, a1, color, width0, width1)
    return KillFx.make(ev, "Beam", {
        Attachment0 = a0, Attachment1 = a1, Color = ColorSequence.new(color), LightEmission = 1, LightInfluence = 0,
        FaceCamera = true, Segments = 1, Width0 = width0, Width1 = width1, Transparency = NumberSequence.new(0),
    }, parent)
end

function KillFx.emitter(ev, parent, props)
    local base = {
        Texture = KillFx.glow, LightEmission = 1, LightInfluence = 0, Rate = 0, Enabled = false,
        Rotation = NumberRange.new(0, 360), Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) }),
    }
    for key, value in pairs(props) do base[key] = value end
    local rate = base.Rate
    base.Rate = 0
    if base.Size ~= nil then base.Size = Tracers.sized(base.Size, ev.sizeScale or 1) end
    local emitter = KillFx.make(ev, "ParticleEmitter", base, parent)
    local group, life = ev.group, base.Lifetime
    group.life = math.max(group.life or 0, life and life.Max or 1)
    group.emitters = group.emitters or {}
    group.emitters[#group.emitters + 1] = emitter
    if rate > 0 then
        ev.streams = ev.streams or {}
        ev.streams[#ev.streams + 1] = { emitter = emitter, rate = rate, acc = 1 }
    end
    return emitter
end

function KillFx.shrink(size)
    return NumberSequence.new({ NumberSequenceKeypoint.new(0, size), NumberSequenceKeypoint.new(1, 0) })
end

function KillFx.ground(pos)
    local okCast, hit = pcall(Game.cast, pos + Vector3.new(0, 3, 0), Vector3.new(0, -60, 0), Visible.params)
    if okCast and hit and typeof(hit.Position) == "Vector3" then return hit.Position end
    return pos
end

function KillFx.jag(from, to, count, spread)
    local delta = to - from
    local axis = math.abs(delta.Unit.Y) > 0.98 and Vector3.new(1, 0, 0) or Vector3.new(0, 1, 0)
    local side = delta:Cross(axis).Unit
    local up = delta:Cross(side).Unit
    local points = { from }
    for index = 1, count - 1 do
        points[#points + 1] = from + delta * (index / count) + side * fxRand(-spread, spread) + up * fxRand(-spread, spread)
    end
    points[#points + 1] = to
    return points
end

KillFx.fx.Lightning = {
    start = function(ev, corpse, pos, opts)
        local top = pos + Vector3.new(fxRand(-8, 8), fxRand(60, 80), fxRand(-8, 8))
        local holder = KillFx.anchor(ev, pos)
        local chains = { { from = top, to = pos, count = 12, spread = 4.5, width = 0.9 * opts.int, taper = 0.5 } }
        for _ = 1, math.random(1, 2) do
            local origin = top + (pos - top) * fxRand(0.3, 0.8)
            local heading = Vector3.new(fxRand(-1, 1), fxRand(-1.2, -0.2), fxRand(-1, 1)).Unit
            chains[#chains + 1] = { from = origin, to = origin + heading * fxRand(12, 22), count = 4, spread = 1.5, width = 0.5 * opts.int, taper = 0.8 }
        end
        local beams = {}
        for _, chain in ipairs(chains) do
            chain.points = {}
            for index = 1, chain.count + 1 do chain.points[index] = KillFx.make(ev, "Attachment", {}, holder) end
            for index = 1, chain.count do
                local w0 = chain.width * (1 - chain.taper * (index - 1) / chain.count)
                local w1 = chain.width * (1 - chain.taper * index / chain.count)
                beams[#beams + 1] = KillFx.beam(ev, holder, chain.points[index], chain.points[index + 1], opts.color, w0, w1)
                beams[#beams + 1] = KillFx.beam(ev, holder, chain.points[index], chain.points[index + 1], WHITE, w0 * 0.4, w1 * 0.4)
            end
        end
        local function reshape()
            for _, chain in ipairs(chains) do
                local points = KillFx.jag(chain.from, chain.to, chain.count, chain.spread)
                for index, attachment in ipairs(chain.points) do attachment.WorldPosition = points[index] end
            end
        end
        reshape()
        local light = KillFx.make(ev, "PointLight", { Color = opts.color, Brightness = 8 * opts.int, Range = 30 }, holder)
        local frame, shown = 0, 0
        ev.ticks[#ev.ticks + 1] = function(t)
            local step = math.floor(t / 0.06)
            if step ~= frame and step < 4 then
                frame = step
                reshape()
            end
            local fade = math.clamp((t - 0.24) / 0.36, 0, 1)
            if fade ~= shown then
                shown = fade
                for _, beam in ipairs(beams) do beam.Transparency = NumberSequence.new(fade) end
            end
            light.Brightness = 8 * opts.int * math.max(0, 1 - t / 0.35)
            return t >= 0.6
        end
    end,
}

KillFx.fx.Dissolve = {
    start = function(ev, corpse, pos, opts)
        local ok, list = pcall(function() return corpse:GetDescendants() end)
        if not (ok and type(list) == "table") then return end
        local parts, decals, byPart, low, high = {}, {}, {}, math.huge, -math.huge
        for _, object in ipairs(list) do
            local kind = Local.kindOf(object)
            local base = propGet(object, "Transparency")
            if type(base) == "number" then
                if kind == "decal" then
                    decals[#decals + 1] = { inst = object, base = base }
                elseif kind then
                    local at = propGet(object, "Position")
                    if base < 1 and typeof(at) == "Vector3" then
                        local item = { inst = object, base = base, y = at.Y, alpha = -1, material = propGet(object, "Material"), color = propGet(object, "Color") }
                        parts[#parts + 1], byPart[object] = item, item
                        low, high = math.min(low, at.Y), math.max(high, at.Y)
                    end
                end
            end
        end
        if #parts == 0 then return end
        Corpse.owned[corpse] = true
        local span = math.max(high - low, 0.01)
        for _, item in ipairs(parts) do item.key = (item.y - low) / span * 0.55 + math.random() * 0.25 end
        for _, item in ipairs(decals) do
            local owner = byPart[propGet(item.inst, "Parent")]
            item.key = owner and owner.key or 0.4
        end
        local rate = math.max(2, math.floor(10 * opts.int))
        local finished, restored = false, false
        local function restore()
            if restored then return end
            restored = true
            for _, item in ipairs(parts) do
                Local.setIf(item.inst, "Material", item.material)
                Local.setIf(item.inst, "Color", item.color)
                Local.setIf(item.inst, "Transparency", item.base)
            end
            for _, item in ipairs(decals) do Local.setIf(item.inst, "Transparency", item.base) end
            Corpse.release(corpse)
        end
        ev.undo[#ev.undo + 1] = function()
            if not finished then restore() end
        end
        ev.ticks[#ev.ticks + 1] = function(t)
            if finished then return true end
            if propGet(corpse, "Parent") == nil then
                finished, restored = true, true
                Corpse.release(corpse)
                return true
            end
            local progress = t / opts.dur
            for _, item in ipairs(parts) do
                local alpha = math.clamp((progress - item.key) / 0.2, 0, 1)
                if alpha ~= item.alpha then
                    item.alpha = alpha
                    local object = item.inst
                    if alpha > 0 then
                        if not item.glow then
                            item.glow = true
                            propSet(object, "Material", Enum.Material.Neon)
                            item.emitter = KillFx.emitter(ev, object, {
                                Rate = rate, Enabled = true, Lifetime = NumberRange.new(0.6, 1.3), Speed = NumberRange.new(1, 4),
                                Acceleration = Vector3.new(0, 6, 0), EmissionDirection = Enum.NormalId.Top, SpreadAngle = Vector2.new(40, 40),
                                Size = KillFx.shrink(0.35), Color = ColorSequence.new(opts.color2, opts.color),
                            })
                        end
                        propSet(object, "Color", Util.lerpColor(opts.color2, opts.color, alpha))
                    end
                    propSet(object, "Transparency", item.base + (1 - item.base) * alpha)
                    if alpha >= 1 and item.emitter then propSet(item.emitter, "Enabled", false) end
                end
            end
            for _, item in ipairs(decals) do
                propSet(item.inst, "Transparency", item.base + (1 - item.base) * math.clamp((progress - item.key) / 0.2, 0, 1))
            end
            if progress >= 1.05 then
                finished = true
                KillFx.keep(corpse, restore)
            end
            return finished
        end
    end,
}

KillFx.emitted = setmetatable({}, { __mode = "k" })

function KillFx.burst(emitter, count)
    if not emitter or not (count > 0) then return end
    if pcall(emitter.Emit, emitter, math.max(1, math.floor(count + 0.5))) then KillFx.emitted[emitter] = os.clock() end
end

if not table.find(KillFx.names, "Halo") then table.insert(KillFx.names, (table.find(KillFx.names, "Pillar") or #KillFx.names) + 1, "Halo") end

-- World-sized emitters: KillFx.emitter scales Size by camera distance, which is right for
-- sparks but would blow a 60 stud ground ring up to the particle size cap.
function KillFx.worldEmitter(ev, parent, props)
    local scale = ev.sizeScale
    ev.sizeScale = 1
    local emitter = KillFx.emitter(ev, parent, props)
    ev.sizeScale = scale
    return emitter
end

-- Ring texture lying flat on the anchor's XZ plane.
function KillFx.groundRing(ev, holder, props)
    props.Texture = props.Texture or Impacts.ring
    props.EmissionDirection, props.SpreadAngle, props.LockedToPart = Enum.NormalId.Top, Vector2.new(0, 0), true
    props.Orientation, props.Speed, props.Rotation = Enum.ParticleOrientation.VelocityPerpendicular, NumberRange.new(0.01, 0.01), NumberRange.new(0, 360)
    return KillFx.worldEmitter(ev, holder, props)
end

function KillFx.fadeLight(ev, holder, color, brightness, range, length)
    local light = KillFx.make(ev, "PointLight", { Color = color, Brightness = brightness, Range = range, Shadows = false }, holder)
    ev.ticks[#ev.ticks + 1] = function(t)
        local k = math.clamp(t / length, 0, 1)
        light.Brightness = brightness * (1 - Util.ease.outCubic(k))
        return k >= 1
    end
end

-- Two soft ground rings, a quick upward flare and a dust kick; no hard polygon or neon ball.
KillFx.fx.Shockwave = {
    start = function(ev, corpse, pos, opts)
        local ground = KillFx.ground(pos)
        local holder = KillFx.anchor(ev, ground + Vector3.new(0, 0.15, 0), Vector3.new(0.2, 0.2, 0.2))
        local reach = 2 * 26 * (0.7 + 0.3 * opts.int)
        local hot = Util.lerpColor(opts.color, WHITE, 0.45)
        local wave = KillFx.groundRing(ev, holder, {
            Lifetime = NumberRange.new(0.85, 0.85), Size = Tracers.curve(0, 2, 0.3, reach * 0.62, 0.6, reach * 0.88, 1, reach),
            Transparency = Tracers.curve(0, 0, 0.45, 0.35, 1, 1), Color = ColorSequence.new(hot, opts.color),
        })
        local inner = KillFx.groundRing(ev, holder, {
            Lifetime = NumberRange.new(0.55, 0.55), Size = Tracers.curve(0, 1, 0.4, reach * 0.38, 1, reach * 0.5),
            Transparency = Tracers.curve(0, 0.15, 1, 1), Color = ColorSequence.new(WHITE, opts.color2),
        })
        local glow = KillFx.groundRing(ev, holder, {
            Texture = Impacts.flare, Lifetime = NumberRange.new(0.5, 0.5), Size = Tracers.curve(0, 4, 0.25, reach * 0.35, 1, reach * 0.4),
            Transparency = Tracers.curve(0, 0.3, 1, 1), Color = ColorSequence.new(opts.color),
        })
        local flare = KillFx.emitter(ev, holder, {
            Texture = Impacts.flare, Lifetime = NumberRange.new(0.25, 0.25), Speed = NumberRange.new(0, 0),
            Size = Tracers.curve(0, 2, 0.2, 7 * math.sqrt(opts.int), 1, 0), Transparency = Tracers.curve(0, 0, 1, 1), Color = ColorSequence.new(WHITE, opts.color),
        })
        local dust = KillFx.worldEmitter(ev, holder, {
            Texture = SMOKE, LightEmission = 0.2, LightInfluence = 0.8, EmissionDirection = Enum.NormalId.Top, SpreadAngle = Vector2.new(85, 85),
            Lifetime = NumberRange.new(0.6, 1.1), Speed = NumberRange.new(14, 24), Drag = 5, Size = Tracers.curve(0, 1, 1, 4),
            Transparency = Tracers.curve(0, 0.55, 1, 1), Color = ColorSequence.new(Util.lerpColor(opts.color, Color3.fromRGB(180, 175, 165), 0.6)),
        })
        KillFx.burst(wave, 1)
        KillFx.burst(inner, 1)
        KillFx.burst(glow, 1)
        KillFx.burst(flare, 1)
        KillFx.burst(dust, 14 * opts.int)
        KillFx.fadeLight(ev, holder, opts.color, 4 * opts.int, 24, 0.5)
        local echoed = false
        ev.ticks[#ev.ticks + 1] = function(t)
            if not echoed and t >= 0.12 then
                echoed = true
                KillFx.burst(wave, 1)
            end
            return t >= 1
        end
    end,
}

KillFx.fx.Sparks = {
    start = function(ev, corpse, pos, opts)
        local holder = KillFx.anchor(ev, pos)
        local hot = Util.lerpColor(opts.color, WHITE, 0.5)
        local flash = KillFx.emitter(ev, holder, {
            Texture = Impacts.flare, Lifetime = NumberRange.new(0.15, 0.15), Speed = NumberRange.new(0, 0),
            Size = Tracers.curve(0, 2, 0.2, 6, 1, 0), Transparency = Tracers.curve(0, 0, 1, 1), Color = ColorSequence.new(WHITE, opts.color),
        })
        local streaks = KillFx.emitter(ev, holder, {
            Speed = NumberRange.new(28, 60), SpreadAngle = Vector2.new(180, 180), Lifetime = NumberRange.new(0.35, 0.9), Drag = 3,
            Acceleration = Vector3.new(0, -60, 0), Orientation = Enum.ParticleOrientation.VelocityParallel,
            Size = Tracers.curve(0, 0.32, 0.3, 0.24, 1, 0), Transparency = Tracers.curve(0, 0, 0.7, 0.15, 1, 1),
            Color = ColorSequence.new({ ColorSequenceKeypoint.new(0, WHITE), ColorSequenceKeypoint.new(0.25, hot), ColorSequenceKeypoint.new(0.7, opts.color), ColorSequenceKeypoint.new(1, opts.color2) }),
        })
        local embers = KillFx.emitter(ev, holder, {
            Speed = NumberRange.new(4, 10), SpreadAngle = Vector2.new(180, 180), Lifetime = NumberRange.new(0.9, 1.6), Drag = 2,
            Acceleration = Vector3.new(0, 3, 0), Size = Tracers.curve(0, 0.22, 1, 0), Transparency = Tracers.curve(0, 0.1, 0.6, 0.3, 1, 1),
            Color = ColorSequence.new(hot, opts.color2),
        })
        KillFx.burst(flash, 1)
        KillFx.burst(streaks, 40 * opts.int)
        KillFx.burst(embers, 14 * opts.int)
        KillFx.fadeLight(ev, holder, opts.color, 5 * opts.int, 16, 0.3)
        ev.ticks[#ev.ticks + 1] = function(t) return t >= 1.6 end
    end,
}

-- Light column from Beams: bright core and soft halo that shoot up, then thin out and fade
-- top-down, replacing the opaque 120 stud neon cylinder.
KillFx.fx.Pillar = {
    start = function(ev, corpse, pos, opts)
        local ground = KillFx.ground(pos)
        local holder = KillFx.anchor(ev, ground, Vector3.new(0.2, 0.2, 0.2))
        local bottom = KillFx.make(ev, "Attachment", {}, holder)
        local top = KillFx.make(ev, "Attachment", {}, holder)
        local width = 3 * math.sqrt(opts.int)
        local core = KillFx.beam(ev, holder, bottom, top, WHITE, width * 0.35, width * 0.2)
        local halo = KillFx.beam(ev, holder, bottom, top, opts.color, width * 1.6, width * 1.1)
        halo.Color = ColorSequence.new(opts.color, opts.color2)
        propSet(halo, "Texture", Impacts.flare)
        propSet(halo, "TextureMode", Enum.TextureMode.Stretch)
        propSet(core, "Brightness", 3)
        local base = KillFx.groundRing(ev, holder, {
            Lifetime = NumberRange.new(0.7, 0.7), Size = Tracers.curve(0, 1, 0.3, width * 4, 1, width * 5),
            Transparency = Tracers.curve(0, 0.1, 1, 1), Color = ColorSequence.new(WHITE, opts.color),
        })
        KillFx.burst(base, 1)
        local motes = KillFx.emitter(ev, holder, {
            Rate = math.floor(22 * opts.int), Enabled = true, Lifetime = NumberRange.new(0.9, 1.8), Speed = NumberRange.new(8, 18),
            EmissionDirection = Enum.NormalId.Top, SpreadAngle = Vector2.new(12, 12), Drag = 0.5,
            Size = Tracers.curve(0, 0.3, 1, 0), Transparency = Tracers.curve(0, 0.1, 1, 1), Color = ColorSequence.new(WHITE, opts.color),
        })
        KillFx.fadeLight(ev, holder, opts.color, 6 * opts.int, 30, opts.dur)
        local height = 90
        ev.ticks[#ev.ticks + 1] = function(t)
            local k = math.clamp(t / opts.dur, 0, 1)
            local rise = Util.ease.outExpo(math.min(t / 0.25, 1))
            local thin = 1 - 0.75 * Util.ease.inCubic(k)
            top.WorldPosition = ground + Vector3.new(0, height * rise, 0)
            core.Width0, core.Width1 = width * 0.35 * thin, width * 0.2 * thin
            halo.Width0, halo.Width1 = width * 1.6 * thin, width * 1.1 * thin
            -- Top fades first, so the column appears to drain back into the ground.
            local f = Util.ease.inOutSine(k)
            core.Transparency = Tracers.curve(0, f, 0.6, math.min(1, f + 0.3), 1, 1)
            halo.Transparency = Tracers.curve(0, 0.35 + 0.65 * f, 0.5, math.min(1, 0.55 + 0.65 * f), 1, 1)
            if k > 0.7 then propSet(motes, "Enabled", false) end
            return k >= 1
        end
    end,
}

-- Edge-weighted tint (two UIGradients) with a hot attack and eased fall-off instead of a flat
-- full-screen wash that dims the crosshair.
KillFx.fx["Screen flash"] = {
    start = function(ev, corpse, pos, opts)
        local camera = ev.root
        local eye = camera and propGet(camera, "CFrame")
        if eye and (eye.Position - pos).Magnitude > opts.flashDist then return end
        local gui = Chams.getContainer()
        if not gui then return end
        local tint = Util.lerpColor(opts.color, WHITE, 0.35)
        local edges = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(0.28, 0.85), NumberSequenceKeypoint.new(0.72, 0.85), NumberSequenceKeypoint.new(1, 0) })
        local frames = {}
        for _, turn in ipairs({ 0, 90 }) do
            local frame = KillFx.make(ev, "Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = tint, BackgroundTransparency = 1, BorderSizePixel = 0, ZIndex = 1000 }, gui)
            KillFx.make(ev, "UIGradient", { Rotation = turn, Transparency = edges }, frame)
            frames[#frames + 1] = frame
        end
        local length = 0.45
        ev.ticks[#ev.ticks + 1] = function(t)
            local k = math.clamp(t / length, 0, 1)
            local level = math.min(t / 0.04, 1) * (1 - Util.ease.outCubic(k))
            local color = Util.lerpColor(WHITE, tint, math.min(t / 0.1, 1))
            for _, frame in ipairs(frames) do
                frame.BackgroundTransparency = 1 - 0.55 * level
                frame.BackgroundColor3 = color
            end
            return k >= 1
        end
    end,
}

-- New: a halo ring rises off the body and opens up, with drifting motes and a soft glow.
KillFx.fx.Halo = {
    start = function(ev, corpse, pos, opts)
        local holder = KillFx.anchor(ev, pos + Vector3.new(0, 1.5, 0), Vector3.new(0.2, 0.2, 0.2))
        local ring = KillFx.groundRing(ev, holder, {
            Lifetime = NumberRange.new(1.4, 1.4), Size = Tracers.curve(0, 1, 0.25, 3, 1, 5.5),
            Transparency = Tracers.curve(0, 1, 0.1, 0.05, 0.6, 0.3, 1, 1), Color = ColorSequence.new(WHITE, opts.color),
        })
        local glow = KillFx.emitter(ev, holder, {
            Texture = Impacts.flare, Lifetime = NumberRange.new(1, 1), Speed = NumberRange.new(0, 0), LockedToPart = true,
            Size = Tracers.curve(0, 1, 0.3, 4, 1, 2), Transparency = Tracers.curve(0, 0.5, 1, 1), Color = ColorSequence.new(opts.color),
        })
        local motes = KillFx.emitter(ev, holder, {
            Speed = NumberRange.new(1, 3), SpreadAngle = Vector2.new(180, 180), Lifetime = NumberRange.new(1, 1.8), Drag = 1,
            Acceleration = Vector3.new(0, 5, 0), Size = Tracers.curve(0, 0.25, 1, 0), Transparency = Tracers.curve(0, 0.2, 1, 1),
            Color = ColorSequence.new(WHITE, opts.color2),
        })
        KillFx.burst(ring, 1)
        KillFx.burst(glow, 1)
        KillFx.burst(motes, 18 * opts.int)
        KillFx.fadeLight(ev, holder, opts.color, 3 * opts.int, 14, 1.4)
        local from = holder.Position
        ev.ticks[#ev.ticks + 1] = function(t)
            local k = math.clamp(t / 1.4, 0, 1)
            holder.Position = from + Vector3.new(0, 3.5 * Util.ease.outCubic(k), 0)
            return k >= 1
        end
    end,
}

function KillFx.modifier(object)
    local value = propGet(object, "LocalTransparencyModifier")
    return type(value) == "number" and value or 0
end

function KillFx.body(ev, corpse)
    ev.bodies = ev.bodies or {}
    local body = ev.bodies[corpse]
    if body then return body end
    body = { parts = {}, decals = {}, groups = {}, open = 0, anchored = false, fade = 0 }
    ev.bodies[corpse] = body
    local ok, list = pcall(function() return corpse:GetDescendants() end)
    if not (ok and type(list) == "table") then return body end
    local byInst = {}
    for _, object in ipairs(list) do
        local kind = Local.kindOf(object)
        if kind and kind ~= "decal" and kind ~= "smesh" then
            local frame = propGet(object, "CFrame")
            if typeof(frame) ~= "CFrame" then
                local at = propGet(object, "Position")
                frame = typeof(at) == "Vector3" and CFrame.new(at) or nil
            end
            if frame then
                local top = object
                for _ = 1, 12 do
                    local parent = propGet(top, "Parent")
                    if not parent or parent == corpse then break end
                    top = parent
                end
                local group = body.groups[top]
                if not group then
                    group = { cf = frame, frame = frame }
                    body.groups[top] = group
                end
                local item = {
                    inst = object, cf = frame, at = frame, group = group, offset = group.cf:Inverse() * frame, top = top == object, name = propGet(object, "Name"),
                    anchored = propGet(object, "Anchored") == true, ltm = KillFx.modifier(object), alpha = propGet(object, "Transparency"), color = propGet(object, "Color"),
                    size = propGet(object, "Size"), fade = 0, sink = 0,
                }
                body.parts[#body.parts + 1], byInst[object] = item, item
            end
        end
    end
    for _, object in ipairs(list) do
        if Local.kindOf(object) == "decal" then
            body.decals[#body.decals + 1] = { inst = object, ltm = KillFx.modifier(object), owner = byInst[propGet(object, "Parent")] }
        end
    end
    body.unhide = function()
        for _, item in ipairs(body.parts) do
            propSet(item.inst, "LocalTransparencyModifier", item.ltm)
            if item.sized then
                item.sized = nil
                propSet(item.inst, "Size", item.size)
            end
        end
        for _, item in ipairs(body.decals) do propSet(item.inst, "LocalTransparencyModifier", item.ltm) end
    end
    ev.undo[#ev.undo + 1] = function()
        if body.open <= 0 then return end
        body.open = 0
        local settled = os.clock() >= ev.settle
        for _, item in ipairs(body.parts) do
            if body.anchored then
                propSet(item.inst, "CFrame", item.cf)
                propSet(item.inst, "Anchored", item.anchored or settled)
            end
        end
        body.unhide()
    end
    return body
end

function KillFx.pose(body, transform)
    if not body.anchored then
        body.anchored = true
        for _, item in ipairs(body.parts) do propSet(item.inst, "Anchored", true) end
    end
    for _, item in ipairs(body.parts) do
        item.at = transform(item)
        propSet(item.inst, "CFrame", item.at)
    end
end

function KillFx.rigid(body, pivot, target, turn)
    local move = CFrame.new(target) * turn * CFrame.new(-pivot)
    body.center = target
    KillFx.pose(body, function(item) return move * item.cf end)
end

function KillFx.resize(item, size)
    if typeof(item.size) ~= "Vector3" or size == item.sized then return end
    item.sized = size
    propSet(item.inst, "Size", size)
end

function KillFx.paint(body)
    for _, item in ipairs(body.parts) do
        local alpha = math.max(item.ltm, body.fade, item.fade, item.sink)
        if alpha ~= item.shown then
            item.shown = alpha
            propSet(item.inst, "LocalTransparencyModifier", alpha)
        end
    end
    for _, item in ipairs(body.decals) do
        local owner = item.owner
        local alpha = math.max(item.ltm, body.fade, owner and math.max(owner.fade, owner.sink) or 0)
        if alpha ~= item.shown then
            item.shown = alpha
            propSet(item.inst, "LocalTransparencyModifier", alpha)
        end
    end
end

function KillFx.drive(ev, corpse, body, length, tail, step)
    body.open = body.open + 1
    local closed = false
    local function close(keep)
        if closed then return end
        closed = true
        body.open = body.open - 1
        if keep and body.open <= 0 and not body.kept then
            body.kept = true
            KillFx.keep(corpse, body.unhide)
        end
    end
    ev.ticks[#ev.ticks + 1] = function(t)
        if propGet(corpse, "Parent") == nil then
            close(false)
            return true
        end
        local progress = math.clamp(t / length, 0, 1)
        if not closed then
            step(t, progress)
            if progress >= 1 then close(true) end
        end
        return t >= length + tail
    end
end

KillFx.fx["Zero-G float"] = {
    start = function(ev, corpse, pos, opts)
        local body = KillFx.body(ev, corpse)
        if #body.parts == 0 then return end
        local drift = Vector3.new(fxRand(-1.5, 1.5), 0, fxRand(-1.5, 1.5))
        local spin = Vector3.new(fxRand(-0.6, 0.6), fxRand(-0.8, 0.8), fxRand(-0.6, 0.6))
        local holder = KillFx.anchor(ev, pos, Vector3.new(3, 4, 2))
        local motes = KillFx.emitter(ev, holder, {
            Rate = math.floor(6 * opts.cint), Enabled = true, Lifetime = NumberRange.new(1.5, 2.5), Speed = NumberRange.new(0.2, 0.8),
            SpreadAngle = Vector2.new(180, 180), Acceleration = Vector3.new(0, 1.5, 0), Size = KillFx.shrink(0.25), Color = ColorSequence.new(opts.color2, opts.color),
        })
        KillFx.drive(ev, corpse, body, opts.cdur, 0.5, function(t, progress)
            local lift = Vector3.new(0, opts.height * (1 - (1 - progress) ^ 2) + 0.3 * math.sin(t * 2), 0) + drift * progress
            KillFx.rigid(body, pos, pos + lift, CFrame.Angles(spin.X * t, spin.Y * t, spin.Z * t))
            holder.CFrame = CFrame.new(pos + lift)
            body.fade = math.clamp((progress - 0.7) / 0.3, 0, 1)
            KillFx.paint(body)
            if progress >= 1 then motes.Enabled = false end
        end)
    end,
}

KillFx.fx.Ascend = {
    start = function(ev, corpse, pos, opts)
        local body = KillFx.body(ev, corpse)
        if #body.parts == 0 then return end
        local base = KillFx.anchor(ev, pos)
        local sky = KillFx.anchor(ev, pos + Vector3.new(0, 80, 0))
        local column = KillFx.beam(ev, base, KillFx.make(ev, "Attachment", {}, base), KillFx.make(ev, "Attachment", {}, sky), opts.color2, 0, 0)
        local halo = KillFx.anchor(ev, pos, Vector3.new(4, 0.2, 4))
        local ring = KillFx.emitter(ev, halo, {
            Rate = math.floor(14 * opts.cint), Enabled = true, Lifetime = NumberRange.new(0.8, 1.4), Speed = NumberRange.new(2, 4),
            EmissionDirection = Enum.NormalId.Top, SpreadAngle = Vector2.new(5, 5), Size = KillFx.shrink(0.4), Color = ColorSequence.new(WHITE, opts.color),
        })
        local light = KillFx.make(ev, "PointLight", { Color = opts.color2, Brightness = 0, Range = 18 }, halo)
        local width = 3.5 * math.sqrt(opts.cint)
        KillFx.drive(ev, corpse, body, opts.cdur, 1.4, function(t, progress)
            local target = pos + Vector3.new(0, opts.height * progress ^ 1.6, 0)
            KillFx.rigid(body, pos, target, CFrame.Angles(0, t * 1.2, 0))
            halo.CFrame = CFrame.new(target)
            body.fade = math.clamp((progress - 0.65) / 0.35, 0, 1)
            KillFx.paint(body)
            local glow = math.clamp(t / 0.3, 0, 1) * (1 - math.clamp((progress - 0.8) / 0.2, 0, 1))
            column.Width0, column.Width1 = width * glow, width * glow
            column.Transparency = NumberSequence.new(1 - 0.6 * glow, 1)
            light.Brightness = 3 * glow
            if progress >= 1 then ring.Enabled = false end
        end)
    end,
}

KillFx.fx["Ragdoll launch"] = {
    start = function(ev, corpse, pos, opts)
        local body = KillFx.body(ev, corpse)
        if #body.parts == 0 then return end
        local eye = ev.root and propGet(ev.root, "CFrame")
        local away = typeof(eye) == "CFrame" and pos - eye.Position or Vector3.new(fxRand(-1, 1), 0, fxRand(-1, 1))
        away = Vector3.new(away.X, 0, away.Z)
        away = away.Magnitude > 1e-3 and away.Unit or Vector3.new(1, 0, 0)
        local gravity = 60
        local velocity = away * (14 + 6 * opts.cint) + Vector3.new(0, math.sqrt(2 * gravity * opts.height * 1.5), 0)
        local tumble = Vector3.new(fxRand(4, 8), fxRand(-3, 3), fxRand(3, 6))
        local dust = KillFx.emitter(ev, KillFx.anchor(ev, pos), {
            Texture = SMOKE, LightEmission = 0.2, LightInfluence = 0.6, Lifetime = NumberRange.new(0.8, 1.4), Speed = NumberRange.new(4, 9),
            SpreadAngle = Vector2.new(180, 30), Drag = 3, Size = NumberSequence.new(1, 3), Transparency = NumberSequence.new(0.4, 1), Color = ColorSequence.new(opts.color2),
        })
        KillFx.burst(dust, 12 * opts.cint)
        local streak = KillFx.anchor(ev, pos)
        local sparks = KillFx.emitter(ev, streak, {
            Rate = math.floor(30 * opts.cint), Enabled = true, Lifetime = NumberRange.new(0.3, 0.6), Speed = NumberRange.new(0.5, 2),
            SpreadAngle = Vector2.new(180, 180), Size = KillFx.shrink(0.3), Color = ColorSequence.new(opts.color, opts.color2),
        })
        KillFx.drive(ev, corpse, body, opts.cdur, 0.7, function(t, progress)
            local target = pos + velocity * t + Vector3.new(0, -0.5 * gravity * t * t, 0)
            KillFx.rigid(body, pos, target, CFrame.Angles(tumble.X * t, tumble.Y * t, tumble.Z * t))
            streak.CFrame = CFrame.new(target)
            body.fade = math.clamp((progress - 0.7) / 0.3, 0, 1)
            KillFx.paint(body)
            if progress >= 1 then sparks.Enabled = false end
        end)
    end,
}

KillFx.fx["Black hole"] = {
    start = function(ev, corpse, pos, opts)
        local body = KillFx.body(ev, corpse)
        if #body.parts == 0 then return end
        local center = pos + Vector3.new(0, 3, 0)
        local core = KillFx.make(ev, "Part", {
            Anchored = true, CanCollide = false, CanQuery = false, CanTouch = false, CastShadow = false, Shape = Enum.PartType.Ball,
            Material = Enum.Material.Neon, Color = BLACK, Transparency = 0, Size = Vector3.new(0.2, 0.2, 0.2), Position = center,
        })
        local holder = KillFx.anchor(ev, center, Vector3.new(10, 10, 10))
        local pull = KillFx.emitter(ev, holder, {
            Rate = math.floor(40 * opts.cint), Enabled = true, Lifetime = NumberRange.new(0.45, 0.55), Speed = NumberRange.new(9, 11),
            Size = KillFx.shrink(0.35), Color = ColorSequence.new(opts.color2, opts.color),
        })
        propSet(pull, "Shape", Enum.ParticleEmitterShape.Sphere)
        propSet(pull, "ShapeStyle", Enum.ParticleEmitterShapeStyle.Surface)
        propSet(pull, "ShapeInOut", Enum.ParticleEmitterShapeInOut.Inward)
        local blast = KillFx.emitter(ev, holder, {
            Lifetime = NumberRange.new(0.4, 0.9), Speed = NumberRange.new(20, 40), SpreadAngle = Vector2.new(180, 180), Drag = 3,
            Size = KillFx.shrink(0.5), Color = ColorSequence.new(WHITE, opts.color),
        })
        local count, points, beams = 16, {}, {}
        for index = 1, count do points[index] = KillFx.make(ev, "Attachment", {}, holder) end
        for index = 1, count do beams[index] = KillFx.beam(ev, holder, points[index], points[index % count + 1], opts.color, 0.4, 0.4) end
        local groups = {}
        for _, group in pairs(body.groups) do
            local start = group.cf.Position
            group.from = start - center
            group.turn = CFrame.new(-start) * group.cf
            group.delay = fxRand(0, 0.35)
            group.dir = math.random() < 0.5 and -1 or 1
            groups[#groups + 1] = group
        end
        local burst = false
        KillFx.drive(ev, corpse, body, opts.cdur, 1, function(t, progress)
            local pullK = math.clamp(progress / 0.85, 0, 1)
            for _, group in ipairs(groups) do
                local k = math.clamp((pullK - group.delay) / (1 - group.delay), 0, 1) ^ 2
                local spot = center + CFrame.Angles(0, k * math.pi * 3 * group.dir, 0) * (group.from * (1 - k))
                group.frame = CFrame.new(spot) * CFrame.Angles(k * 6, k * 9, 0) * group.turn
                group.sink = math.clamp((k - 0.75) / 0.25, 0, 1)
            end
            body.center = center
            KillFx.pose(body, function(item)
                item.sink = item.group.sink
                return item.group.frame * item.offset
            end)
            KillFx.paint(body)
            local grow = math.clamp(t / 0.4, 0, 1) * (1 - math.clamp((progress - 0.9) / 0.1, 0, 1))
            local size = 0.2 + 2.2 * grow * (1 + 0.08 * math.sin(t * 20))
            core.Size = Vector3.new(size, size, size)
            local radius = 4.5 * grow
            for index = 1, count do
                local angle = (index - 1) / count * math.pi * 2 + t * 4
                points[index].WorldPosition = center + Vector3.new(math.cos(angle) * radius, 0.15 * math.sin(angle * 2 + t * 6), math.sin(angle) * radius)
            end
            if progress >= 0.9 and not burst then
                burst = true
                pull.Enabled = false
                KillFx.burst(blast, 30 * opts.cint)
            end
        end)
    end,
}

KillFx.fx.Disintegrate = {
    start = function(ev, corpse, pos, opts)
        local body = KillFx.body(ev, corpse)
        local list = {}
        for _, item in ipairs(body.parts) do
            if type(item.alpha) == "number" and item.alpha < 1 then list[#list + 1] = item end
        end
        if #list == 0 then return end
        table.sort(list, function(a, b) return a.cf.Position.Y > b.cf.Position.Y end)
        local holder = KillFx.anchor(ev, pos)
        local wind = Vector3.new(fxRand(-1, 1), 0, fxRand(-1, 1))
        wind = (wind.Magnitude > 1e-3 and wind.Unit or Vector3.new(1, 0, 0)) * 6 + Vector3.new(0, 3, 0)
        for index, item in ipairs(list) do
            item.key = (index - 1) / #list * 0.6
            if index <= 12 then
                item.point = KillFx.make(ev, "Attachment", {}, holder)
                item.dust = KillFx.emitter(ev, item.point, {
                    Lifetime = NumberRange.new(0.8, 1.6), Speed = NumberRange.new(1, 4), SpreadAngle = Vector2.new(180, 180), Acceleration = wind, Drag = 0.5,
                    Size = KillFx.shrink(0.3), Color = ColorSequence.new(typeof(item.color) == "Color3" and item.color or opts.color, opts.color),
                })
            end
        end
        KillFx.drive(ev, corpse, body, opts.cdur, 1.6, function(t, progress)
            for _, item in ipairs(list) do
                local k = math.clamp((progress - item.key) / 0.4, 0, 1)
                if k > 0 and not item.burst then
                    item.burst = true
                    if item.point then
                        item.point.WorldPosition = item.at.Position
                        KillFx.burst(item.dust, 14 * opts.cint)
                    end
                end
                item.fade = k
            end
            KillFx.paint(body)
        end)
    end,
}

KillFx.fx.Ghost = {
    start = function(ev, corpse, pos, opts)
        local body = KillFx.body(ev, corpse)
        local ghosts, seen = {}, {}
        for _, item in ipairs(body.parts) do
            local size = PART_SIZES[item.name]
            if size and item.top and not seen[item.name] then
                seen[item.name] = true
                ghosts[#ghosts + 1] = { size = size, cf = item.cf, part = KillFx.make(ev, "Part", {
                    Anchored = true, CanCollide = false, CanQuery = false, CanTouch = false, CastShadow = false,
                    Material = Enum.Material.ForceField, Color = opts.color, Transparency = 0, Size = size, CFrame = item.cf,
                }) }
            end
        end
        if #ghosts == 0 then return end
        local holder = KillFx.anchor(ev, pos, Vector3.new(2, 3, 1))
        local wisps = KillFx.emitter(ev, holder, {
            Rate = math.floor(10 * opts.cint), Enabled = true, Lifetime = NumberRange.new(0.8, 1.5), Speed = NumberRange.new(0.5, 1.5),
            EmissionDirection = Enum.NormalId.Bottom, Size = KillFx.shrink(0.3), Color = ColorSequence.new(opts.color2, opts.color),
        })
        local rise = math.max(4, opts.height * 0.6)
        ev.ticks[#ev.ticks + 1] = function(t)
            local progress = math.clamp(t / opts.cdur, 0, 1)
            local lift = Vector3.new(0.4 * math.sin(t * 3), rise * (1 - (1 - progress) ^ 2), 0)
            local stand = math.clamp(progress * 3, 0, 1)
            for _, ghost in ipairs(ghosts) do
                local spot = ghost.cf.Position
                local upright = CFrame.new(spot.X, pos.Y + (spot.Y - pos.Y) * (1 - stand), spot.Z)
                ghost.part.CFrame = CFrame.new(lift) * upright * CFrame.new(-spot) * ghost.cf
                ghost.part.Size = ghost.size * (1 + 0.25 * progress)
                ghost.part.Transparency = 0.15 + 0.85 * progress ^ 1.5
            end
            holder.CFrame = CFrame.new(pos + lift)
            if progress >= 0.8 then wisps.Enabled = false end
            return t >= opts.cdur + 0.6
        end
    end,
}

KillFx.fx.Freeze = {
    start = function(ev, corpse, pos, opts)
        local body = KillFx.body(ev, corpse)
        local list = {}
        for _, item in ipairs(body.parts) do
            if type(item.alpha) == "number" and item.alpha < 1 and typeof(item.color) == "Color3" then
                list[#list + 1] = { inst = item.inst, color = item.color, material = propGet(item.inst, "Material"), refl = propGet(item.inst, "Reflectance") }
            end
        end
        if #list == 0 then return end
        Corpse.owned[corpse] = true
        local finished, restored = false, false
        local function thaw()
            if restored then return end
            restored = true
            for _, item in ipairs(list) do
                Local.setIf(item.inst, "Material", item.material)
                Local.setIf(item.inst, "Color", item.color)
                Local.setIf(item.inst, "Reflectance", item.refl)
            end
            Corpse.release(corpse)
        end
        ev.undo[#ev.undo + 1] = function()
            if not finished then thaw() end
        end
        local holder = KillFx.anchor(ev, pos, Vector3.new(3, 5, 2))
        local frost = KillFx.emitter(ev, holder, {
            Rate = math.floor(10 * opts.cint), Enabled = true, Lifetime = NumberRange.new(1, 1.8), Speed = NumberRange.new(0.3, 1.2),
            SpreadAngle = Vector2.new(180, 180), Acceleration = Vector3.new(0, -2, 0), Size = KillFx.shrink(0.3), Color = ColorSequence.new(WHITE, KillFx.ice),
        })
        local mist = KillFx.emitter(ev, holder, {
            Texture = SMOKE, LightEmission = 0.3, Lifetime = NumberRange.new(1, 1.6), Speed = NumberRange.new(1, 3), SpreadAngle = Vector2.new(180, 180),
            Size = NumberSequence.new(1.5, 4), Transparency = NumberSequence.new(0.5, 1), Color = ColorSequence.new(KillFx.ice),
        })
        KillFx.burst(mist, 8 * opts.cint)
        KillFx.burst(frost, 20 * opts.cint)
        local shown = -1
        ev.ticks[#ev.ticks + 1] = function(t)
            if propGet(corpse, "Parent") == nil then
                finished, restored = true, true
                Corpse.release(corpse)
                return true
            end
            local k = math.clamp(t / 0.4, 0, 1)
            if k ~= shown and not finished then
                shown = k
                for _, item in ipairs(list) do
                    propSet(item.inst, "Material", Enum.Material.Ice)
                    propSet(item.inst, "Reflectance", 0.25)
                    propSet(item.inst, "Color", Util.lerpColor(item.color, KillFx.ice, k))
                end
            end
            holder.CFrame = CFrame.new(body.center or pos)
            if t >= opts.cdur and not finished then
                frost.Enabled = false
                finished = true
                KillFx.keep(corpse, thaw)
            end
            return t >= opts.cdur + 1.8
        end
    end,
}

KillFx.fx.Confetti = {
    start = function(ev, corpse, pos, opts)
        local holder = KillFx.anchor(ev, pos + Vector3.new(0, 1, 0))
        local colors = { opts.color, opts.color2, Color3.fromRGB(255, 90, 160), Color3.fromRGB(255, 220, 60), Color3.fromRGB(90, 230, 120), Color3.fromRGB(80, 160, 255) }
        local per = math.floor(math.min(25, 12 * opts.cint))
        for _, color in ipairs(colors) do
            local emitter = KillFx.emitter(ev, holder, {
                Lifetime = NumberRange.new(1.8, 3), Speed = NumberRange.new(18, 32), EmissionDirection = Enum.NormalId.Top, SpreadAngle = Vector2.new(55, 55),
                Acceleration = Vector3.new(0, -22, 0), Drag = 1.5, RotSpeed = NumberRange.new(-360, 360), Size = NumberSequence.new(0.22),
                Color = ColorSequence.new(color), Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(0.85, 0), NumberSequenceKeypoint.new(1, 1) }),
            })
            KillFx.burst(emitter, per)
        end
        ev.ticks[#ev.ticks + 1] = function(t) return t >= 3.2 end
    end,
}

function KillFx.copies(ev, body, props)
    local list, seen = {}, {}
    for _, item in ipairs(body.parts) do
        local size = PART_SIZES[item.name]
        if size and item.top and not seen[item.name] then
            seen[item.name] = true
            local base = { Anchored = true, CanCollide = false, CanQuery = false, CanTouch = false, CastShadow = false, Size = size, CFrame = item.cf }
            for key, value in pairs(props) do base[key] = value end
            list[#list + 1] = { size = size, cf = item.cf, turn = CFrame.new(-item.cf.Position) * item.cf, part = KillFx.make(ev, "Part", base) }
        end
    end
    return list
end

function KillFx.visible(body)
    local list = {}
    for _, item in ipairs(body.parts) do
        if type(item.alpha) == "number" and item.alpha < 1 then list[#list + 1] = item end
    end
    return list
end

function KillFx.solid(props)
    local base = { Anchored = true, CanCollide = false, CanQuery = false, CanTouch = false, CastShadow = false }
    for key, value in pairs(props) do base[key] = value end
    return base
end

KillFx.fx["Soul rip"] = {
    start = function(ev, corpse, pos, opts)
        local souls = KillFx.copies(ev, KillFx.body(ev, corpse), { Material = Enum.Material.ForceField, Color = opts.color2, Transparency = 0.1 })
        if #souls == 0 then return end
        local core = KillFx.anchor(ev, pos, Vector3.new(2, 3, 1))
        local base = KillFx.anchor(ev, pos)
        local tether = KillFx.beam(ev, base, KillFx.make(ev, "Attachment", {}, base), KillFx.make(ev, "Attachment", {}, core), opts.color, 0.6 * opts.int, 0.1)
        local wisps = KillFx.emitter(ev, core, {
            Rate = math.floor(16 * opts.int), Enabled = true, Lifetime = NumberRange.new(0.4, 0.9), Speed = NumberRange.new(0.5, 2),
            SpreadAngle = Vector2.new(180, 180), Size = KillFx.shrink(0.35), Color = ColorSequence.new(opts.color2, opts.color),
        })
        local length = 1.6
        ev.ticks[#ev.ticks + 1] = function(t)
            local eye = propGet(ev.root, "CFrame")
            local target = typeof(eye) == "CFrame" and eye.Position + eye.LookVector * 3 - Vector3.new(0, 1, 0) or pos + Vector3.new(0, 12, 0)
            local rise = math.clamp(t / 0.45, 0, 1)
            local pull = math.clamp((t - 0.45) / (length - 0.45), 0, 1) ^ 2
            local lifted = pos + Vector3.new(0, 3 * (1 - (1 - rise) ^ 2), 0)
            local center = lifted + (target - lifted) * pull
            local scale = 1 - 0.85 * pull
            for _, soul in ipairs(souls) do
                soul.part.CFrame = CFrame.new(center + (soul.cf.Position - pos) * scale) * soul.turn
                soul.part.Size = soul.size * scale
                soul.part.Transparency = 0.1 + 0.9 * pull ^ 1.5
            end
            core.CFrame = CFrame.new(center)
            tether.Transparency = NumberSequence.new(math.clamp(0.2 + pull, 0, 1))
            if t >= length then wisps.Enabled = false end
            return t >= length + 0.6
        end
    end,
}

KillFx.fx.Pixelate = {
    start = function(ev, corpse, pos, opts)
        local body = KillFx.body(ev, corpse)
        local sources = KillFx.visible(body)
        if #sources == 0 then return end
        local cap = math.floor(math.clamp(36 * opts.int, 12, 64))
        local per, cubes = math.max(1, math.floor(cap / #sources)), {}
        for _, item in ipairs(sources) do
            local size = PART_SIZES[item.name] or propGet(item.inst, "Size")
            if typeof(size) ~= "Vector3" then size = Vector3.new(1, 1, 1) end
            local color = typeof(item.color) == "Color3" and item.color or opts.color
            for _ = 1, per do
                if #cubes >= cap then break end
                local at = item.cf:PointToWorldSpace(Vector3.new(fxRand(-0.5, 0.5) * size.X, fxRand(-0.5, 0.5) * size.Y, fxRand(-0.5, 0.5) * size.Z))
                local away = at - pos
                away = away.Magnitude > 1e-3 and away.Unit or Vector3.new(0, 1, 0)
                local edge = fxRand(0.25, 0.45)
                cubes[#cubes + 1] = {
                    at = at, vel = away * fxRand(6, 14) * opts.int + Vector3.new(0, fxRand(6, 12), 0), spin = Vector3.new(fxRand(-8, 8), fxRand(-8, 8), 0), edge = edge,
                    part = KillFx.make(ev, "Part", KillFx.solid({ Material = Enum.Material.SmoothPlastic, Color = Util.lerpColor(color, opts.color, math.random() * 0.5), Size = Vector3.new(edge, edge, edge), CFrame = CFrame.new(at) })),
                }
            end
        end
        KillFx.drive(ev, corpse, body, 1.6, 0.1, function(t, progress)
            body.fade = 1
            KillFx.paint(body)
            for _, cube in ipairs(cubes) do
                local spot = cube.at + cube.vel * t + Vector3.new(0, -20 * t * t, 0)
                cube.part.CFrame = CFrame.new(spot) * CFrame.Angles(cube.spin.X * t, cube.spin.Y * t, 0)
                cube.part.Transparency = progress ^ 2
            end
        end)
    end,
}

KillFx.fx.Glitch = {
    start = function(ev, corpse, pos, opts)
        local body = KillFx.body(ev, corpse)
        local layers = {}
        for index, tint in ipairs({ Color3.fromRGB(255, 40, 60), Color3.fromRGB(40, 255, 120), Color3.fromRGB(60, 120, 255) }) do
            local copies = KillFx.copies(ev, body, { Material = Enum.Material.Neon, Color = tint, Transparency = 0.45 })
            if #copies == 0 then return end
            layers[index] = copies
        end
        local frame = -1
        KillFx.drive(ev, corpse, body, 0.9, 0.1, function(t, progress)
            local step = math.floor(t / 0.05)
            if step == frame and progress < 1 then return end
            frame = step
            local spread = 0.6 * opts.int * (1 - progress * 0.5)
            for index, copies in ipairs(layers) do
                local shift = Vector3.new(fxRand(-spread, spread) + (index - 2) * 0.25 * opts.int, fxRand(-spread, spread) * 0.4, fxRand(-spread, spread))
                local gone = progress >= 1 or (progress > 0.6 and math.random() < progress)
                for _, copy in ipairs(copies) do
                    copy.part.CFrame = CFrame.new(shift) * copy.cf
                    copy.part.Transparency = gone and 1 or 0.45 + 0.4 * progress
                end
            end
            body.fade = (progress > 0.7 or math.random() < 0.5) and 1 or 0
            KillFx.paint(body)
        end)
    end,
}

KillFx.fx.Tombstone = {
    start = function(ev, corpse, pos, opts)
        local ground = KillFx.ground(pos)
        local eye = propGet(ev.root, "CFrame")
        local face = typeof(eye) == "CFrame" and Vector3.new(eye.Position.X - ground.X, 0, eye.Position.Z - ground.Z) or Vector3.new(0, 0, 1)
        face = face.Magnitude > 1e-3 and face.Unit or Vector3.new(0, 0, 1)
        local spot = ground - face * 1.4
        local base = CFrame.new(spot, spot + face)
        local stone = Color3.fromRGB(120, 124, 132)
        local slab = KillFx.make(ev, "Part", KillFx.solid({ Material = Enum.Material.Slate, Color = stone, Size = Vector3.new(2.2, 3, 0.5), CFrame = base }))
        local cap = KillFx.make(ev, "Part", KillFx.solid({ Material = Enum.Material.Slate, Color = stone, Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.5, 2.2, 2.2), CFrame = base }))
        local gui = KillFx.make(ev, "SurfaceGui", { Face = Enum.NormalId.Front, LightInfluence = 0, CanvasSize = Vector2.new(220, 300) }, slab)
        local name = tostring(propGet(LocalPlayer, "DisplayName") or propGet(LocalPlayer, "Name") or "")
        KillFx.make(ev, "TextLabel", {
            Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "R.I.P.\n" .. name, TextScaled = true, Font = Enum.Font.GothamBold,
            TextColor3 = opts.color2, TextStrokeTransparency = 0.4, TextStrokeColor3 = opts.color,
        }, gui)
        local dust = KillFx.emitter(ev, KillFx.anchor(ev, spot), {
            Texture = SMOKE, LightEmission = 0.2, LightInfluence = 0.6, Lifetime = NumberRange.new(0.6, 1.2), Speed = NumberRange.new(2, 5),
            SpreadAngle = Vector2.new(180, 20), Drag = 3, Size = NumberSequence.new(0.8, 2), Transparency = NumberSequence.new(0.5, 1), Color = ColorSequence.new(stone),
        })
        KillFx.burst(dust, 10 * opts.int)
        local hold = math.max(1.5, opts.dur)
        ev.ticks[#ev.ticks + 1] = function(t)
            local rise = math.clamp(t / 0.35, 0, 1)
            local lift = -3.4 * (1 - rise) + 0.35 * math.sin(rise * math.pi)
            if t > hold then lift = lift - 3.4 * math.clamp((t - hold) / 0.5, 0, 1) end
            slab.CFrame = base * CFrame.new(0, 1.5 + lift, 0)
            cap.CFrame = base * CFrame.new(0, 3 + lift, 0) * CFrame.Angles(0, math.pi / 2, 0)
            return t >= hold + 0.6
        end
    end,
}

KillFx.fx["Blackout ring"] = {
    start = function(ev, corpse, pos, opts)
        local ground = KillFx.ground(pos)
        local holder = KillFx.anchor(ev, ground)
        local count, points, dark, rim = 32, {}, {}, {}
        for index = 1, count do points[index] = KillFx.make(ev, "Attachment", {}, holder) end
        for index = 1, count do
            dark[index] = KillFx.beam(ev, holder, points[index], points[index % count + 1], BLACK, 3, 3)
            dark[index].LightEmission = 0
            rim[index] = KillFx.beam(ev, holder, points[index], points[index % count + 1], opts.color, 0.3, 0.3)
        end
        local shell = KillFx.make(ev, "Part", KillFx.solid({ Shape = Enum.PartType.Ball, Material = Enum.Material.SmoothPlastic, Color = BLACK, Transparency = 0.3, Size = Vector3.new(2, 2, 2), Position = pos }))
        local eye = propGet(ev.root, "CFrame")
        local grade = nil
        if not (typeof(eye) == "CFrame" and (eye.Position - pos).Magnitude > opts.flashDist) then
            grade = KillFx.make(ev, "ColorCorrectionEffect", { Saturation = 0, Contrast = 0, Brightness = 0, TintColor = WHITE }, ev.root)
        end
        local reach, length = 40 * (0.7 + 0.3 * opts.int), 1.1
        ev.ticks[#ev.ticks + 1] = function(t)
            local progress = math.clamp(t / length, 0, 1)
            local radius = Util.lerp(2, reach, 1 - (1 - progress) ^ 2)
            local fade = NumberSequence.new(progress)
            local width = 0.5 + 4 * opts.int * (1 - progress)
            for index = 1, count do
                local angle = (index - 1) / count * math.pi * 2
                points[index].WorldPosition = ground + Vector3.new(math.cos(angle) * radius, 0.3, math.sin(angle) * radius)
                dark[index].Width0, dark[index].Width1, dark[index].Transparency = width, width, fade
                rim[index].Transparency = fade
            end
            local across = Util.lerp(2, 14, progress)
            shell.Size, shell.Transparency = Vector3.new(across, across, across), Util.lerp(0.3, 1, progress)
            if grade then
                local pulse = math.sin(math.pi * progress) * math.min(opts.int, 1.2)
                grade.Saturation, grade.Contrast, grade.Brightness = -0.85 * pulse, 0.25 * pulse, -0.12 * pulse
                grade.TintColor = Util.lerpColor(WHITE, Color3.fromRGB(200, 200, 215), pulse)
            end
            return progress >= 1
        end
    end,
}

KillFx.fx.Firework = {
    start = function(ev, corpse, pos, opts)
        local rockets = {}
        for index = 1, math.clamp(math.floor(3 * opts.int + 0.5), 2, 6) do
            local holder = KillFx.anchor(ev, pos)
            rockets[index] = {
                holder = holder, delay = (index - 1) * 0.18, height = fxRand(22, 34), drift = Vector3.new(fxRand(-6, 6), 0, fxRand(-6, 6)),
                trail = KillFx.emitter(ev, holder, {
                    Rate = 40, Enabled = true, Lifetime = NumberRange.new(0.3, 0.6), Speed = NumberRange.new(0.5, 2), SpreadAngle = Vector2.new(20, 20),
                    EmissionDirection = Enum.NormalId.Bottom, Size = KillFx.shrink(0.4), Color = ColorSequence.new(WHITE, opts.color2),
                }),
                burst = KillFx.emitter(ev, holder, {
                    Lifetime = NumberRange.new(0.8, 1.4), Speed = NumberRange.new(20, 34), SpreadAngle = Vector2.new(180, 180), Drag = 2.5,
                    Acceleration = Vector3.new(0, -12, 0), Size = KillFx.shrink(0.55), Color = ColorSequence.new(index % 2 == 1 and opts.color or opts.color2, WHITE),
                }),
                light = KillFx.make(ev, "PointLight", { Color = opts.color, Brightness = 0, Range = 40 }, holder),
            }
        end
        local flight = 0.7
        ev.ticks[#ev.ticks + 1] = function(t)
            for _, rocket in ipairs(rockets) do
                local age = t - rocket.delay
                if age > 0 then
                    local k = math.clamp(age / flight, 0, 1)
                    if not rocket.popped then
                        rocket.holder.CFrame = CFrame.new(pos + Vector3.new(0, rocket.height * (1 - (1 - k) ^ 2), 0) + rocket.drift * k)
                        if k >= 1 then
                            rocket.popped = true
                            rocket.trail.Enabled = false
                            KillFx.burst(rocket.burst, math.min(80, 50 * opts.int))
                        end
                    else
                        rocket.light.Brightness = 6 * opts.int * math.max(0, 1 - (age - flight) / 0.5)
                    end
                end
            end
            return t >= 3
        end
    end,
}

KillFx.fx.Crystallize = {
    start = function(ev, corpse, pos, opts)
        local body = KillFx.body(ev, corpse)
        local list = {}
        for _, item in ipairs(KillFx.visible(body)) do
            if typeof(item.color) == "Color3" then
                list[#list + 1] = { inst = item.inst, at = item.cf.Position, color = item.color, material = propGet(item.inst, "Material"), refl = propGet(item.inst, "Reflectance") }
            end
        end
        if #list == 0 then return end
        Corpse.owned[corpse] = true
        local finished, restored, shattered = false, false, false
        local function restore()
            if restored then return end
            restored = true
            for _, item in ipairs(list) do
                Local.setIf(item.inst, "Material", item.material)
                Local.setIf(item.inst, "Color", item.color)
                Local.setIf(item.inst, "Reflectance", item.refl)
            end
            Corpse.release(corpse)
        end
        ev.undo[#ev.undo + 1] = function()
            if not finished then restore() end
        end
        local crystal = Util.lerpColor(opts.color2, opts.color, 0.35)
        local holder = KillFx.anchor(ev, pos, Vector3.new(3, 5, 2))
        local glints = KillFx.emitter(ev, holder, {
            Rate = math.floor(12 * opts.int), Enabled = true, Lifetime = NumberRange.new(0.3, 0.7), Speed = NumberRange.new(0.2, 1),
            SpreadAngle = Vector2.new(180, 180), Size = KillFx.shrink(0.35), Color = ColorSequence.new(WHITE, crystal),
        })
        local shards, length = {}, math.max(1.4, opts.dur * 0.7)
        local shatterAt, shown = length * 0.55, -1
        KillFx.drive(ev, corpse, body, length, 0.2, function(t, progress)
            local k = math.clamp(t / 0.35, 0, 1)
            if k ~= shown then
                shown = k
                for _, item in ipairs(list) do
                    propSet(item.inst, "Material", Enum.Material.Glass)
                    propSet(item.inst, "Reflectance", 0.6)
                    propSet(item.inst, "Color", Util.lerpColor(item.color, crystal, k))
                end
            end
            if t >= shatterAt and not shattered then
                shattered = true
                body.fade = 1
                glints.Enabled = false
                for index = 1, math.floor(math.clamp(18 * opts.int, 8, 30)) do
                    local from = list[(index - 1) % #list + 1].at + Vector3.new(fxRand(-0.6, 0.6), fxRand(-0.8, 0.8), fxRand(-0.6, 0.6))
                    local away = from - pos
                    away = away.Magnitude > 1e-3 and away.Unit or Vector3.new(0, 1, 0)
                    shards[index] = {
                        at = from, vel = away * fxRand(8, 16) + Vector3.new(0, fxRand(4, 10), 0), spin = Vector3.new(fxRand(-10, 10), fxRand(-10, 10), fxRand(-10, 10)),
                        part = KillFx.make(ev, "Part", KillFx.solid({ Material = Enum.Material.Glass, Color = crystal, Reflectance = 0.5, Transparency = 0.2,
                            Size = Vector3.new(fxRand(0.15, 0.35), fxRand(0.5, 1.1), fxRand(0.15, 0.35)), CFrame = CFrame.new(from) })),
                    }
                end
            end
            if shattered then
                local age = t - shatterAt
                local fade = math.clamp(age / (length - shatterAt), 0, 1)
                for _, shard in ipairs(shards) do
                    shard.part.CFrame = CFrame.new(shard.at + shard.vel * age + Vector3.new(0, -25 * age * age, 0)) * CFrame.Angles(shard.spin.X * age, shard.spin.Y * age, shard.spin.Z * age)
                    shard.part.Transparency = 0.2 + 0.8 * fade
                end
            end
            KillFx.paint(body)
            if progress >= 1 and not finished then
                finished = true
                KillFx.keep(corpse, restore)
            end
        end)
    end,
}

KillFx.fx["Holo-scan"] = {
    start = function(ev, corpse, pos, opts)
        local body = KillFx.body(ev, corpse)
        local list = KillFx.visible(body)
        if #list == 0 then return end
        local low, high = math.huge, -math.huge
        for _, item in ipairs(list) do
            local y = item.cf.Position.Y
            low, high = math.min(low, y), math.max(high, y)
        end
        low, high = low - 1.2, high + 1.2
        local plane = KillFx.make(ev, "Part", KillFx.solid({ Material = Enum.Material.Neon, Color = opts.color, Transparency = 0.35, Size = Vector3.new(5, 0.06, 5), CFrame = CFrame.new(pos.X, high, pos.Z) }))
        KillFx.make(ev, "SelectionBox", { Adornee = plane, Color3 = opts.color2, LineThickness = 0.03, SurfaceTransparency = 1 }, plane)
        local motes = KillFx.emitter(ev, plane, {
            Rate = math.floor(30 * opts.int), Enabled = true, Lifetime = NumberRange.new(0.4, 0.8), Speed = NumberRange.new(0.5, 1.5),
            SpreadAngle = Vector2.new(180, 180), Size = KillFx.shrink(0.2), Color = ColorSequence.new(opts.color2, opts.color),
        })
        KillFx.drive(ev, corpse, body, math.max(1.2, opts.dur * 0.8), 0.3, function(t, progress)
            local y
            if progress < 0.4 then
                y = high + (low - high) * (progress / 0.4)
            else
                y = low + (high - low) * ((progress - 0.4) / 0.6)
                for _, item in ipairs(list) do item.fade = math.clamp((y - item.cf.Position.Y) / 0.8, 0, 1) end
            end
            plane.CFrame = CFrame.new(pos.X, y, pos.Z)
            if progress >= 1 then
                plane.Transparency = 1
                motes.Enabled = false
                for _, item in ipairs(list) do item.fade = 1 end
            end
            KillFx.paint(body)
        end)
    end,
}

KillFx.fx["Anime slash"] = {
    start = function(ev, corpse, pos, opts)
        local camera = ev.root
        local eye = propGet(camera, "CFrame")
        if typeof(eye) == "CFrame" and (eye.Position - pos).Magnitude > opts.flashDist then return end
        local gui = Chams.getContainer()
        if not gui then return end
        local okPoint, point = pcall(camera.WorldToViewportPoint, camera, pos)
        if not (okPoint and typeof(point) == "Vector3" and point.Z > 0) then return end
        local angle = fxRand(-35, 35)
        local flash = KillFx.make(ev, "Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = WHITE, BackgroundTransparency = 0.25, BorderSizePixel = 0, ZIndex = 1000 }, gui)
        local slashes = {}
        for index, color in ipairs({ opts.color, WHITE }) do
            slashes[index] = KillFx.make(ev, "Frame", {
                AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(point.X, point.Y), Size = UDim2.fromOffset(0, 0), Rotation = angle,
                BackgroundColor3 = color, BackgroundTransparency = 0, BorderSizePixel = 0, ZIndex = 1000 + index,
            }, gui)
        end
        local length = 900 * math.clamp(opts.int, 0.5, 1.5)
        ev.ticks[#ev.ticks + 1] = function(t)
            local reach = math.clamp(t / 0.08, 0, 1)
            local thin = math.clamp((t - 0.12) / 0.25, 0, 1)
            for index, slash in ipairs(slashes) do
                slash.Size = UDim2.fromOffset(length * reach, (index == 1 and 22 or 8) * (1 - thin))
                slash.BackgroundTransparency = index == 1 and 0.3 + 0.7 * thin or thin
            end
            flash.BackgroundTransparency = 0.25 + 0.75 * math.clamp(t / 0.18, 0, 1)
            return t >= 0.4
        end
    end,
}

function KillFx.skin(ev, corpse, items)
    local list = {}
    for _, item in ipairs(items) do
        if typeof(item.color) == "Color3" then
            list[#list + 1] = { inst = item.inst, color = item.color, material = propGet(item.inst, "Material"), refl = propGet(item.inst, "Reflectance") }
        end
    end
    if #list == 0 then return nil end
    Corpse.owned[corpse] = true
    local skin = { list = list, finished = false, restored = false }
    function skin.restore()
        if skin.restored then return end
        skin.restored = true
        for _, entry in ipairs(list) do
            Local.setIf(entry.inst, "Material", entry.material)
            Local.setIf(entry.inst, "Color", entry.color)
            Local.setIf(entry.inst, "Reflectance", entry.refl)
        end
        Corpse.release(corpse)
    end
    function skin.paint(material, refl, color, k)
        if k == skin.shown then return end
        skin.shown = k
        for _, entry in ipairs(list) do
            propSet(entry.inst, "Material", material)
            propSet(entry.inst, "Reflectance", refl)
            propSet(entry.inst, "Color", Util.lerpColor(entry.color, color(entry.color), k))
        end
    end
    function skin.finish()
        if skin.finished then return end
        skin.finished = true
        KillFx.keep(corpse, skin.restore)
    end
    ev.undo[#ev.undo + 1] = function()
        if not skin.finished then skin.restore() end
    end
    return skin
end

function KillFx.groupList(body)
    local list = {}
    for top, group in pairs(body.groups) do
        local start = group.cf.Position
        group.start, group.turn, group.name = start, CFrame.new(-start) * group.cf, propGet(top, "Name")
        list[#list + 1] = group
    end
    table.sort(list, function(a, b) return a.start.Y > b.start.Y end)
    return list
end

function KillFx.posed(body)
    KillFx.pose(body, function(item) return item.group.frame * item.offset end)
end

function KillFx.flat(vector, fallback)
    local level = Vector3.new(vector.X, 0, vector.Z)
    return level.Magnitude > 1e-3 and level.Unit or fallback
end

function KillFx.noise(ev, holder, id, volume)
    return KillFx.make(ev, "Sound", { SoundId = id, Volume = volume }, holder)
end

KillFx.fx.Melt = {
    start = function(ev, corpse, pos, opts)
        local body = KillFx.body(ev, corpse)
        if #body.parts == 0 then return end
        local ground = KillFx.ground(pos)
        local hot = Util.lerpColor(opts.color, Color3.fromRGB(255, 140, 50), 0.5)
        local flat = CFrame.new(ground + Vector3.new(0, 0.04, 0)) * CFrame.Angles(0, 0, math.pi / 2)
        local puddle = KillFx.make(ev, "Part", KillFx.solid({
            Shape = Enum.PartType.Cylinder, Material = Enum.Material.Neon, Color = hot, Transparency = 0.2, Size = Vector3.new(0.08, 0.2, 0.2), CFrame = flat,
        }))
        local light = KillFx.make(ev, "PointLight", { Color = hot, Brightness = 0, Range = 12 }, puddle)
        local steam = KillFx.emitter(ev, puddle, {
            Texture = SMOKE, LightEmission = 0.4, Rate = math.floor(10 * opts.cint), Enabled = true, Lifetime = NumberRange.new(0.8, 1.6), Speed = NumberRange.new(1, 3),
            EmissionDirection = Enum.NormalId.Right, SpreadAngle = Vector2.new(25, 25), Size = NumberSequence.new(0.6, 2), Transparency = NumberSequence.new(0.6, 1), Color = ColorSequence.new(hot),
        })
        local drips = KillFx.emitter(ev, puddle, {
            Rate = math.floor(16 * opts.cint), Enabled = true, Lifetime = NumberRange.new(0.3, 0.7), Speed = NumberRange.new(1, 3),
            EmissionDirection = Enum.NormalId.Right, SpreadAngle = Vector2.new(60, 60), Acceleration = Vector3.new(0, -12, 0), Size = KillFx.shrink(0.2), Color = ColorSequence.new(WHITE, hot),
        })
        local floor = ground.Y - 0.6
        KillFx.drive(ev, corpse, body, opts.cdur, 0.4, function(t, progress)
            local k = progress ^ 1.4
            KillFx.pose(body, function(item)
                local at = item.cf.Position
                item.sink = math.clamp((k - 0.55) / 0.4, 0, 1)
                local spread = Vector3.new(at.X - pos.X, 0, at.Z - pos.Z) * (0.5 * k)
                return CFrame.new(spread + Vector3.new(0, (floor - at.Y) * k, 0)) * item.cf
            end)
            KillFx.paint(body)
            local wide = math.clamp(progress / 0.5, 0, 1) * (1 - math.clamp((progress - 0.85) / 0.15, 0, 1))
            local across = 0.2 + 5.5 * (1 - (1 - wide) ^ 2)
            puddle.Size = Vector3.new(0.08, across, across)
            puddle.Transparency = 0.2 + 0.8 * (1 - wide)
            light.Brightness = 2.5 * wide
            if progress >= 0.85 then steam.Enabled, drips.Enabled = false, false end
        end)
    end,
}

KillFx.fx.Spaghettify = {
    start = function(ev, corpse, pos, opts)
        local body = KillFx.body(ev, corpse)
        if #body.parts == 0 then return end
        local side = KillFx.flat(Vector3.new(fxRand(-1, 1), 0, fxRand(-1, 1)), Vector3.new(1, 0, 0))
        local point = pos + side * (4 + opts.height * 0.4) + Vector3.new(0, 2.5, 0)
        local core = KillFx.make(ev, "Part", KillFx.solid({
            Shape = Enum.PartType.Ball, Material = Enum.Material.Neon, Color = BLACK, Transparency = 0, Size = Vector3.new(0.2, 0.2, 0.2), Position = point,
        }))
        local swirl = KillFx.emitter(ev, KillFx.anchor(ev, point, Vector3.new(5, 5, 5)), {
            Rate = math.floor(30 * opts.cint), Enabled = true, Lifetime = NumberRange.new(0.35, 0.45), Speed = NumberRange.new(9, 11),
            Size = KillFx.shrink(0.25), Color = ColorSequence.new(opts.color2, opts.color),
        })
        propSet(swirl, "Shape", Enum.ParticleEmitterShape.Sphere)
        propSet(swirl, "ShapeStyle", Enum.ParticleEmitterShapeStyle.Surface)
        propSet(swirl, "ShapeInOut", Enum.ParticleEmitterShapeInOut.Inward)
        for _, item in ipairs(body.parts) do
            local from = item.cf.Position
            item.delay = math.clamp((from - point).Magnitude / 40, 0, 0.3)
            item.aim = (point - from).Magnitude > 0.05 and CFrame.new(Vector3.zero, point - from) or CFrame.new()
        end
        KillFx.drive(ev, corpse, body, opts.cdur, 0.4, function(t, progress)
            KillFx.pose(body, function(item)
                local k = math.clamp((progress - item.delay) / (1 - item.delay), 0, 1) ^ 2
                local from = item.cf.Position
                local spot = from + (point - from) * k
                local thin = math.max(0.08, 1 - 0.85 * k)
                if item.size then KillFx.resize(item, Vector3.new(item.size.X * thin, item.size.Y * thin, item.size.Z * (1 + 7 * k * (1 - k) * 2))) end
                item.sink = math.clamp(1 - (1 - k) / 0.2, 0, 1)
                if k < 0.15 then return CFrame.new(spot - from) * item.cf end
                return CFrame.new(spot) * item.aim
            end)
            KillFx.paint(body)
            local size = 0.2 + 1.4 * math.clamp(t / 0.4, 0, 1) * (1 - math.clamp((progress - 0.9) / 0.1, 0, 1))
            core.Size = Vector3.new(size, size, size)
            if progress >= 0.9 then swirl.Enabled = false end
        end)
    end,
}

KillFx.fx.Balloon = {
    start = function(ev, corpse, pos, opts)
        local body = KillFx.body(ev, corpse)
        if #body.parts == 0 then return end
        local holder = KillFx.anchor(ev, pos, Vector3.new(3, 4, 2))
        local burst = KillFx.emitter(ev, holder, {
            Lifetime = NumberRange.new(0.3, 0.7), Speed = NumberRange.new(18, 30), SpreadAngle = Vector2.new(180, 180), Drag = 4,
            Size = KillFx.shrink(0.45), Color = ColorSequence.new(opts.color, opts.color2),
        })
        local pop = KillFx.noise(ev, holder, HIT_SOUNDS["Bubble Pop"], 1.2)
        local phase, popped = fxRand(0, math.pi * 2), false
        KillFx.drive(ev, corpse, body, opts.cdur, 0.6, function(t, progress)
            local swell = math.clamp(progress / 0.6, 0, 1)
            local wobble = progress > 0.7 and 0.12 * math.sin(t * 45) * (progress - 0.7) / 0.3 or 0
            local grow = 1 + 0.9 * (1 - (1 - swell) ^ 2) + wobble
            local rise = opts.height * math.clamp((progress - 0.2) / 0.8, 0, 1) ^ 1.5
            local center = pos + Vector3.new(0.6 * math.sin(t * 1.7 + phase), rise, 0.6 * math.cos(t * 1.3 + phase))
            body.center = center
            KillFx.pose(body, function(item)
                if item.size then KillFx.resize(item, item.size * grow) end
                local at = item.cf.Position
                return CFrame.new(center + (at - pos) * grow - at) * item.cf
            end)
            holder.CFrame = CFrame.new(center)
            if progress >= 0.92 and not popped then
                popped = true
                body.fade = 1
                KillFx.burst(burst, 40 * opts.cint)
                pcall(pop.Play, pop)
            end
            KillFx.paint(body)
        end)
    end,
}

KillFx.fx.Orbit = {
    start = function(ev, corpse, pos, opts)
        local body = KillFx.body(ev, corpse)
        if #body.parts == 0 then return end
        local core, limbs = nil, {}
        for _, group in ipairs(KillFx.groupList(body)) do
            if group.name == "Torso" and not core then core = group else limbs[#limbs + 1] = group end
        end
        local base = core and core.start or pos
        for index, group in ipairs(limbs) do
            group.angle = (index - 1) / math.max(#limbs, 1) * math.pi * 2
            group.radius = 3 + fxRand(0, 1.2)
            group.tilt = fxRand(-0.4, 0.4)
            group.spin = Vector3.new(fxRand(-3, 3), fxRand(-3, 3), fxRand(-3, 3))
        end
        local holder = KillFx.anchor(ev, base, Vector3.new(6, 2, 6))
        local trail = KillFx.emitter(ev, holder, {
            Rate = math.floor(24 * opts.cint), Enabled = true, Lifetime = NumberRange.new(0.5, 1), Speed = NumberRange.new(0.2, 0.8),
            SpreadAngle = Vector2.new(180, 180), Size = KillFx.shrink(0.25), Color = ColorSequence.new(opts.color2, opts.color),
        })
        propSet(trail, "Shape", Enum.ParticleEmitterShape.Cylinder)
        propSet(trail, "ShapeStyle", Enum.ParticleEmitterShapeStyle.Surface)
        local rise = math.min(opts.height * 0.3, 3)
        KillFx.drive(ev, corpse, body, opts.cdur, 0.5, function(t, progress)
            local free = math.clamp(progress / 0.2, 0, 1)
            free = free * free * (3 - 2 * free)
            local center = base + Vector3.new(0, rise * (1 - (1 - progress) ^ 2), 0)
            body.center = center
            if core then core.frame = CFrame.new(center) * CFrame.Angles(0, t * 0.8 * free, 0) * core.turn end
            for _, group in ipairs(limbs) do
                local angle = group.angle + t * 2.4 * (1 + progress)
                local ring = center + Vector3.new(math.cos(angle) * group.radius, math.sin(angle * 2) * group.tilt * group.radius, math.sin(angle) * group.radius)
                local spot = group.start + (ring - group.start) * free
                group.frame = CFrame.new(spot) * CFrame.Angles(group.spin.X * t * free, group.spin.Y * t * free, group.spin.Z * t * free) * group.turn
            end
            KillFx.posed(body)
            holder.CFrame = CFrame.new(center)
            body.fade = math.clamp(1 - (1 - progress) / 0.2, 0, 1)
            KillFx.paint(body)
            if progress >= 0.85 then trail.Enabled = false end
        end)
    end,
}

KillFx.fx["Glass shatter"] = {
    start = function(ev, corpse, pos, opts)
        local body = KillFx.body(ev, corpse)
        local skin = KillFx.skin(ev, corpse, KillFx.visible(body))
        if not skin then return end
        local glass = Util.lerpColor(opts.color2, KillFx.ice, 0.5)
        local floor = KillFx.ground(pos).Y + 0.3
        local holder = KillFx.anchor(ev, pos, Vector3.new(3, 4, 2))
        local chips = KillFx.emitter(ev, holder, {
            Lifetime = NumberRange.new(0.5, 1), Speed = NumberRange.new(6, 14), SpreadAngle = Vector2.new(180, 180), Acceleration = Vector3.new(0, -30, 0),
            RotSpeed = NumberRange.new(-360, 360), Size = KillFx.shrink(0.25), Color = ColorSequence.new(WHITE, glass),
        })
        local tink = KillFx.noise(ev, holder, HIT_SOUNDS["Glass Tink"], 1.2)
        local groups = KillFx.groupList(body)
        for _, group in ipairs(groups) do
            local away = KillFx.flat(group.start - pos, KillFx.flat(Vector3.new(fxRand(-1, 1), 0, fxRand(-1, 1)), Vector3.new(1, 0, 0)))
            group.vel = away * fxRand(2, 5) + Vector3.new(0, fxRand(1, 4), 0)
            group.spin = Vector3.new(fxRand(-6, 6), fxRand(-6, 6), fxRand(-6, 6))
        end
        local hold, cracked = math.min(0.5, opts.cdur * 0.2), false
        KillFx.drive(ev, corpse, body, opts.cdur, 0.6, function(t, progress)
            skin.paint(Enum.Material.Glass, 0.4, function() return glass end, math.clamp(t / 0.3, 0, 1))
            local age = t - hold
            if age >= 0 and not cracked then
                cracked = true
                KillFx.burst(chips, 24 * opts.cint)
                pcall(tink.Play, tink)
            end
            for _, group in ipairs(groups) do
                local spot, turn = group.start, 0
                if age > 0 then
                    spot = spot + group.vel * age + Vector3.new(0, -30 * age * age, 0)
                    if spot.Y < floor then spot = Vector3.new(spot.X, floor, spot.Z) end
                    turn = math.min(age, 0.6)
                end
                group.frame = CFrame.new(spot) * CFrame.Angles(group.spin.X * turn, group.spin.Y * turn, group.spin.Z * turn) * group.turn
            end
            KillFx.posed(body)
            body.fade = math.clamp((progress - 0.75) / 0.25, 0, 1)
            KillFx.paint(body)
            if progress >= 1 then skin.finish() end
        end)
    end,
}

KillFx.fx.Magnetize = {
    start = function(ev, corpse, pos, opts)
        local body = KillFx.body(ev, corpse)
        if #body.parts == 0 then return end
        local groups = KillFx.groupList(body)
        local center, cell = pos + Vector3.new(0, 1.5, 0), 0.9
        local side = math.max(1, math.ceil((#groups) ^ (1 / 3) - 1e-9))
        local middle = Vector3.new(side - 1, side - 1, side - 1) * 0.5
        for index, group in ipairs(groups) do
            local slot = index - 1
            group.slot = center + (Vector3.new(slot % side, math.floor(slot / side) % side, math.floor(slot / (side * side))) - middle) * cell
            group.delay = (index - 1) / #groups * 0.3
        end
        local box = KillFx.anchor(ev, center, Vector3.new(side * cell + 0.2, side * cell + 0.2, side * cell + 0.2))
        local outline = KillFx.make(ev, "SelectionBox", { Adornee = box, Color3 = opts.color, LineThickness = 0.05, SurfaceTransparency = 1, Transparency = 1 }, box)
        local sparks = KillFx.emitter(ev, box, {
            Lifetime = NumberRange.new(0.2, 0.5), Speed = NumberRange.new(6, 12), SpreadAngle = Vector2.new(180, 180), Size = KillFx.shrink(0.25), Color = ColorSequence.new(WHITE, opts.color),
        })
        local dust = KillFx.emitter(ev, box, {
            Lifetime = NumberRange.new(0.6, 1.2), Speed = NumberRange.new(1, 3), SpreadAngle = Vector2.new(180, 180), Acceleration = Vector3.new(0, 3, 0),
            Size = KillFx.shrink(0.3), Color = ColorSequence.new(opts.color2, opts.color),
        })
        local snapped, dissolving = false, false
        KillFx.drive(ev, corpse, body, opts.cdur, 0.5, function(t, progress)
            local pull = math.clamp(progress / 0.45, 0, 1)
            for _, group in ipairs(groups) do
                local k = math.clamp((pull - group.delay) / (1 - group.delay), 0, 1) ^ 3
                if k >= 1 then
                    local shake = progress < 0.6 and Vector3.new(fxRand(-0.04, 0.04), fxRand(-0.04, 0.04), fxRand(-0.04, 0.04)) or Vector3.zero
                    group.frame = CFrame.new(group.slot + shake)
                    group.locked = true
                else
                    group.frame = CFrame.new(group.start + (group.slot - group.start) * k) * CFrame.Angles(k * 4, k * 6, 0) * group.turn
                end
            end
            KillFx.pose(body, function(item)
                if item.top and item.size then KillFx.resize(item, item.group.locked and Vector3.new(cell, cell, cell) or item.size) end
                return item.group.frame * (item.top and item.group.locked and CFrame.new() or item.offset)
            end)
            if pull >= 1 and not snapped then
                snapped = true
                outline.Transparency = 0
                KillFx.burst(sparks, 30 * opts.cint)
            end
            if progress >= 0.6 then
                if not dissolving then
                    dissolving = true
                    KillFx.burst(dust, 30 * opts.cint)
                end
                body.fade = math.clamp((progress - 0.6) / 0.35, 0, 1)
                outline.Transparency = body.fade
            end
            KillFx.paint(body)
        end)
    end,
}

KillFx.fx.Puppet = {
    start = function(ev, corpse, pos, opts)
        local body = KillFx.body(ev, corpse)
        if #body.parts == 0 then return end
        local groups = KillFx.groupList(body)
        local floor = KillFx.ground(pos).Y
        local lift = math.max(3, opts.height * 0.5)
        local holder = KillFx.anchor(ev, pos + Vector3.new(0, lift + 14, 0))
        local strings = {}
        for index, group in ipairs(groups) do
            group.phase = fxRand(0, math.pi * 2)
            if index <= 5 then
                local hook = KillFx.make(ev, "Attachment", {}, holder)
                hook.WorldPosition = Vector3.new(group.start.X, pos.Y + lift + 14, group.start.Z)
                local tie = KillFx.make(ev, "Attachment", {}, holder)
                tie.WorldPosition = group.start
                strings[#strings + 1] = { group = group, tie = tie, beam = KillFx.beam(ev, holder, hook, tie, WHITE, 0.05, 0.05) }
            end
        end
        local snap = KillFx.emitter(ev, holder, {
            Lifetime = NumberRange.new(0.3, 0.6), Speed = NumberRange.new(4, 8), SpreadAngle = Vector2.new(180, 180), Size = KillFx.shrink(0.2), Color = ColorSequence.new(WHITE, opts.color),
        })
        local hang, cut, landed = 0.6, false, false
        KillFx.drive(ev, corpse, body, opts.cdur, 0.4, function(t, progress)
            local height
            if progress < hang then
                local x = progress / hang * 3
                local step = math.min(math.floor(x), 2)
                local jerk = math.clamp((x - step) * 4, 0, 1) ^ 0.5
                height = lift * (step + jerk) / 3
            else
                if not cut then
                    cut = true
                    for _, line in ipairs(strings) do line.beam.Transparency = NumberSequence.new(1) end
                    holder.CFrame = CFrame.new((body.center or pos) + Vector3.new(0, lift, 0))
                    KillFx.burst(snap, 12 * opts.cint)
                end
                local age = (progress - hang) * opts.cdur
                height = math.max(0, lift - 30 * age * age)
                landed = landed or height <= 0
            end
            local dangle = landed and 0 or math.min(1, height)
            for _, group in ipairs(groups) do
                local swing = 0.35 * math.sin(t * 6 + group.phase) * dangle
                local spot = group.start + Vector3.new(swing, height, 0.6 * swing)
                if spot.Y < floor then spot = Vector3.new(spot.X, floor, spot.Z) end
                group.frame = CFrame.new(spot) * CFrame.Angles(swing * 0.6, 0, swing) * group.turn
            end
            body.center = pos + Vector3.new(0, height, 0)
            KillFx.posed(body)
            if not cut then
                for _, line in ipairs(strings) do line.tie.WorldPosition = line.group.frame.Position end
            end
            body.fade = math.clamp((progress - 0.85) / 0.15, 0, 1)
            KillFx.paint(body)
        end)
    end,
}

KillFx.fx["Time freeze"] = {
    start = function(ev, corpse, pos, opts)
        local body = KillFx.body(ev, corpse)
        local skin = KillFx.skin(ev, corpse, KillFx.visible(body))
        if not skin then return end
        local center = pos + Vector3.new(0, 1, 0)
        local eye = propGet(ev.root, "CFrame")
        local face = KillFx.flat(typeof(eye) == "CFrame" and eye.Position - center or Vector3.new(0, 0, 1), Vector3.new(0, 0, 1))
        local dial = CFrame.new(center, center + face)
        local holder = KillFx.anchor(ev, center)
        holder.CFrame = dial
        local count, radius, points, ring = 24, 3.2, {}, {}
        for index = 1, count do
            local angle = (index - 1) / count * math.pi * 2
            points[index] = KillFx.make(ev, "Attachment", {}, holder)
            points[index].WorldPosition = dial * Vector3.new(math.cos(angle) * radius, math.sin(angle) * radius, 0)
        end
        for index = 1, count do ring[index] = KillFx.beam(ev, holder, points[index], points[index % count + 1], opts.color2, 0.12, 0.12) end
        local hub = KillFx.make(ev, "Attachment", {}, holder)
        hub.WorldPosition = center
        local long, short = KillFx.make(ev, "Attachment", {}, holder), KillFx.make(ev, "Attachment", {}, holder)
        local hands = { KillFx.beam(ev, holder, hub, long, opts.color, 0.14, 0.06), KillFx.beam(ev, holder, hub, short, opts.color, 0.2, 0.1) }
        local runner = KillFx.make(ev, "Attachment", {}, holder)
        local motes = KillFx.emitter(ev, runner, {
            Rate = math.floor(60 * opts.cint), Enabled = true, Lifetime = NumberRange.new(0.8, 1.2), Speed = NumberRange.new(0, 0.2),
            Size = KillFx.shrink(0.3), Color = ColorSequence.new(WHITE, opts.color2),
        })
        local function gray(color)
            local level = 0.3 * color.R + 0.59 * color.G + 0.11 * color.B
            return Util.lerpColor(Color3.new(level, level, level), Color3.fromRGB(160, 160, 168), 0.4)
        end
        local length, frozen = math.max(1.5, opts.cdur), false
        KillFx.drive(ev, corpse, body, length, 0.6, function(t, progress)
            if not frozen then
                frozen = true
                KillFx.pose(body, function(item) return item.cf end)
            end
            skin.paint(Enum.Material.Marble, 0, gray, math.clamp(t / 0.4, 0, 1))
            local stop = math.min(t, 0.5)
            local spin = stop * (1 - stop) * 40
            long.WorldPosition = dial * Vector3.new(math.sin(spin) * radius * 0.85, math.cos(spin) * radius * 0.85, 0)
            short.WorldPosition = dial * Vector3.new(math.sin(spin / 12) * radius * 0.5, math.cos(spin / 12) * radius * 0.5, 0)
            local sweep = t * 5
            runner.WorldPosition = dial * Vector3.new(math.cos(sweep) * radius, math.sin(sweep) * radius, 0)
            local fade = NumberSequence.new(math.clamp((progress - 0.75) / 0.25, 0, 1))
            for _, beam in ipairs(ring) do beam.Transparency = fade end
            for _, beam in ipairs(hands) do beam.Transparency = fade end
            if progress >= 0.75 then motes.Enabled = false end
            if progress >= 1 then skin.finish() end
        end)
    end,
}

KillFx.fx.Implode = {
    start = function(ev, corpse, pos, opts)
        local body = KillFx.body(ev, corpse)
        if #body.parts == 0 then return end
        local center = pos + Vector3.new(0, 1, 0)
        local flash = KillFx.make(ev, "Part", KillFx.solid({
            Shape = Enum.PartType.Ball, Material = Enum.Material.Neon, Color = opts.color2, Transparency = 1, Size = Vector3.new(0.2, 0.2, 0.2), Position = center,
        }))
        local holder = KillFx.anchor(ev, center, Vector3.new(8, 8, 8))
        local pull = KillFx.emitter(ev, holder, {
            Rate = math.floor(30 * opts.cint), Enabled = true, Lifetime = NumberRange.new(0.35, 0.45), Speed = NumberRange.new(9, 11),
            Size = KillFx.shrink(0.3), Color = ColorSequence.new(opts.color2, opts.color),
        })
        propSet(pull, "Shape", Enum.ParticleEmitterShape.Sphere)
        propSet(pull, "ShapeStyle", Enum.ParticleEmitterShapeStyle.Surface)
        propSet(pull, "ShapeInOut", Enum.ParticleEmitterShapeInOut.Inward)
        local blast = KillFx.emitter(ev, holder, {
            Lifetime = NumberRange.new(0.3, 0.7), Speed = NumberRange.new(25, 45), SpreadAngle = Vector2.new(180, 180), Drag = 4, Size = KillFx.shrink(0.5), Color = ColorSequence.new(WHITE, opts.color),
        })
        local length, popped = math.max(0.8, opts.cdur * 0.5), false
        KillFx.drive(ev, corpse, body, length, 0.6, function(t, progress)
            local tremble = progress < 0.35 and 0.06 * math.sin(t * 70) or 0
            local k = math.clamp((progress - 0.35) / 0.45, 0, 1) ^ 3
            KillFx.pose(body, function(item)
                local at = item.cf.Position
                if item.size then KillFx.resize(item, item.size * (1 - 0.9 * k)) end
                item.sink = math.clamp((k - 0.7) / 0.3, 0, 1)
                return CFrame.new(center + (at - center) * (1 - k + tremble) - at) * item.cf
            end)
            if progress >= 0.8 and not popped then
                popped = true
                body.fade = 1
                pull.Enabled = false
                flash.Transparency = 0
                KillFx.burst(blast, 40 * opts.cint)
            end
            if popped then
                local age = math.clamp((progress - 0.8) / 0.2, 0, 1)
                local size = 0.2 + 3.5 * age
                flash.Size = Vector3.new(size, size, size)
                flash.Transparency = age
            end
            KillFx.paint(body)
        end)
    end,
}

KillFx.fx.Vaporize = {
    start = function(ev, corpse, pos, opts)
        local body = KillFx.body(ev, corpse)
        local list = KillFx.visible(body)
        if #list == 0 then return end
        local haze = KillFx.copies(ev, body, { Material = Enum.Material.Glass, Color = WHITE, Transparency = 0.75, Reflectance = 0 })
        local holder = KillFx.anchor(ev, pos, Vector3.new(3, 4, 2))
        local heat = KillFx.emitter(ev, holder, {
            Texture = SMOKE, LightEmission = 0.1, Rate = math.floor(14 * opts.cint), Enabled = true, Lifetime = NumberRange.new(0.8, 1.4), Speed = NumberRange.new(2, 4),
            EmissionDirection = Enum.NormalId.Top, SpreadAngle = Vector2.new(15, 15), Size = NumberSequence.new(1, 3), Transparency = NumberSequence.new(0.85, 1), Color = ColorSequence.new(WHITE),
        })
        local embers = KillFx.emitter(ev, holder, {
            Lifetime = NumberRange.new(0.6, 1.2), Speed = NumberRange.new(2, 6), SpreadAngle = Vector2.new(180, 180), Acceleration = Vector3.new(0, 6, 0),
            Size = KillFx.shrink(0.25), Color = ColorSequence.new(Color3.fromRGB(255, 200, 120), opts.color),
        })
        for _, item in ipairs(list) do item.key = 0.5 + fxRand(0, 0.15) end
        local flashed = false
        KillFx.drive(ev, corpse, body, opts.cdur, 1, function(t, progress)
            local shimmer = math.clamp(progress / 0.2, 0, 1)
            for _, copy in ipairs(haze) do
                local wave = Vector3.new(0.05 * math.sin(t * 31 + copy.cf.Position.Y), 0.04 * math.sin(t * 23), 0.05 * math.cos(t * 27))
                copy.part.CFrame = CFrame.new(wave) * copy.cf
                copy.part.Size = copy.size * (1 + 0.06 * shimmer)
                copy.part.Transparency = 0.75 + 0.25 * math.clamp((progress - 0.6) / 0.35, 0, 1)
            end
            if progress >= 0.5 and not flashed then
                flashed = true
                KillFx.burst(embers, 30 * opts.cint)
            end
            for _, item in ipairs(list) do item.fade = math.clamp((progress - item.key) / 0.25, 0, 1) end
            if progress >= 0.9 then heat.Enabled = false end
            KillFx.paint(body)
        end)
    end,
}

function KillFx.settings()
    return {
        color = val("kill_fx_color") or Color3.fromRGB(102, 204, 255), color2 = val("kill_fx_color2") or WHITE,
        int = val("kill_fx_int") or 1, dur = math.max(0.5, val("kill_fx_dur") or 2.5), flashDist = val("kill_fx_flash_dist") or 150,
        list = Util.set("kill_fx_list", { "Dissolve", "Lightning" }),
        corpse = Util.set("kill_fx_corpse", {}), cdur = math.max(0.5, val("kill_fx_corpse_dur") or 3), cint = val("kill_fx_corpse_int") or 1,
        height = val("kill_fx_corpse_height") or 10,
    }
end

function KillFx.free(group)
    for index = #group, 1, -1 do
        local object = group[index]
        pcall(object.Destroy, object)
        group[index] = nil
    end
end

function KillFx.destroy(ev)
    for _, undo in ipairs(ev.undo) do Util.guard("killfx undo", undo) end
    for _, group in ipairs(ev.groups) do KillFx.free(group) end
    ev.groups, ev.ticks, ev.undo = {}, {}, {}
end

function KillFx.run(ev, name, fn, ...)
    local group, first = {}, #ev.ticks + 1
    ev.group = group
    ev.groups[#ev.groups + 1] = group
    Util.guard("killfx " .. name, fn, ev, ...)
    for slot = first, #ev.ticks do ev.ticks[slot] = { fn = ev.ticks[slot], group = group } end
    group.pending = #ev.ticks - first + 1
end

function KillFx.retire(ev, group, now)
    local last
    for _, emitter in ipairs(group.emitters or {}) do
        propSet(emitter, "Enabled", false)
        last = math.max(last or -math.huge, KillFx.emitted[emitter] or -math.huge)
    end
    local at = last and last + (group.life or 0)
    if at and at > now then
        ev.lingering[#ev.lingering + 1] = { group = group, at = at }
    else
        KillFx.free(group)
    end
end

function KillFx.flow(ev, age)
    local dt = age - (ev.age or age)
    ev.age = age
    local streams = ev.streams
    for index = #streams, 1, -1 do
        local stream = streams[index]
        local emitter = stream.emitter
        if propGet(emitter, "Parent") == nil then
            table.remove(streams, index)
        elseif propGet(emitter, "Enabled") then
            stream.acc = stream.acc + stream.rate * dt
            if stream.acc >= 1 then
                local count = math.floor(stream.acc)
                stream.acc = stream.acc - count
                KillFx.burst(emitter, math.min(count, 40))
            end
        end
    end
end

function KillFx.keep(corpse, restore)
    KillFx.kept[#KillFx.kept + 1] = { corpse = corpse, restore = restore }
end

function KillFx.prune()
    for index = #KillFx.kept, 1, -1 do
        local entry = KillFx.kept[index]
        if propGet(entry.corpse, "Parent") == nil then
            Corpse.release(entry.corpse)
            table.remove(KillFx.kept, index)
        end
    end
end

function KillFx.clear()
    for _, ev in ipairs(KillFx.events) do KillFx.destroy(ev) end
    for _, entry in ipairs(KillFx.kept) do Util.guard("killfx restore", entry.restore) end
    KillFx.events, KillFx.pending, KillFx.seeded, KillFx.kept = {}, {}, false, {}
end

function KillFx.queue(child, now)
    if not on("kill_fx") or KillFx.fired[child] then return end
    KillFx.fired[child] = true
    KillFx.pending[child] = now
end

function KillFx.anchorOf(model)
    for _, name in ipairs({ "Torso", "Head" }) do
        local ok, part = pcall(model.FindFirstChild, model, name)
        local at = ok and part and propGet(part, "Position")
        if typeof(at) == "Vector3" then return at end
    end
    return nil
end

function KillFx.modelKill(model)
    for index, kill in ipairs(Feedback.kills) do
        if kill.model ~= nil and kill.model == model then return index end
    end
    return nil
end

function KillFx.closest(kill, model, distance)
    for other in pairs(KillFx.pending) do
        if other ~= model and not KillFx.modelKill(other) then
            local at = KillFx.anchorOf(other)
            if at and (kill.pos - at).Magnitude < distance then return false end
        end
    end
    return true
end

function KillFx.claim(model, pos, now)
    local kills = Feedback.kills
    for index = #kills, 1, -1 do
        if now - kills[index].at > KillFx.window then table.remove(kills, index) end
    end
    local best = KillFx.modelKill(model)
    if not best and pos then
        local bestDistance = KillFx.near
        for index, kill in ipairs(kills) do
            if kill.model == nil and typeof(kill.pos) == "Vector3" then
                local distance = (kill.pos - pos).Magnitude
                if distance < bestDistance and KillFx.closest(kill, model, distance) then best, bestDistance = index, distance end
            end
        end
    end
    if not best then return false end
    table.remove(kills, best)
    return true
end

function KillFx.launch(model, pos, now, born)
    local opts = KillFx.settings()
    local root = propGet(Workspace, "CurrentCamera")
    if not root then return end
    while #KillFx.events >= KillFx.maxEvents do KillFx.destroy(table.remove(KillFx.events, 1)) end
    local ev = { born = now, groups = {}, ticks = {}, undo = {}, root = root, limit = math.max(opts.dur, opts.cdur) + 4, settle = (born or now) + KillFx.settle,
        streams = {}, lingering = {}, sizeScale = Tracers.distScale(pos) }
    KillFx.events[#KillFx.events + 1] = ev
    for _, name in ipairs(KillFx.names) do
        if opts.list[name] then KillFx.run(ev, name, KillFx.fx[name].start, model, pos, opts) end
    end
    local moved = false
    for _, name in ipairs(KillFx.corpseNames) do
        if opts.corpse[name] and not (moved and KillFx.movers[name]) then
            moved = moved or KillFx.movers[name] == true
            KillFx.run(ev, name, KillFx.fx[name].start, model, pos, opts)
        end
    end
    local id = on("kill_fx_sound") and tostring(val("kill_fx_sound_id") or "") or ""
    if id:match("%S") then
        KillFx.run(ev, "sound", function()
            local holder = KillFx.anchor(ev, pos)
            local sound = KillFx.make(ev, "Sound", { SoundId = id:match("^%d+$") and "rbxassetid://" .. id or id, Volume = 1 }, holder)
            pcall(sound.Play, sound)
            ev.ticks[#ev.ticks + 1] = function(t) return t >= 3 end
        end)
    end
end

function KillFx.step(now)
    if not on("kill_fx") then
        if next(KillFx.events) or next(KillFx.pending) or KillFx.seeded or next(KillFx.kept) then KillFx.clear() end
        return
    end
    if next(KillFx.kept) then KillFx.prune() end
    local root = Game.rootPart()
    if root then Corpse.localPos = propGet(root, "Position") end
    local folder = Corpse.container()
    if folder and folder ~= KillFx.watching then
        KillFx.watching = folder
        pcall(function()
            Util.track(folder.ChildAdded:Connect(function(child) Util.guard("killfxadd", KillFx.queue, child, os.clock()) end))
        end)
    end
    if folder and not KillFx.seeded then
        KillFx.seeded = true
        local ok, children = pcall(folder.GetChildren, folder)
        if ok and type(children) == "table" then
            for _, child in ipairs(children) do KillFx.fired[child] = true end
        end
    end
    for model, born in pairs(KillFx.pending) do
        local pos = KillFx.anchorOf(model)
        if propGet(model, "Parent") == nil or now - born > KillFx.window then
            KillFx.pending[model] = nil
        elseif pos and KillFx.claim(model, pos, now) then
            KillFx.pending[model] = nil
            Util.guard("killfx launch", KillFx.launch, model, pos, now, born)
        end
    end
    local events = KillFx.events
    for index = #events, 1, -1 do
        local ev = events[index]
        local age, ticks = now - ev.born, ev.ticks
        for slot = #ticks, 1, -1 do
            local entry = ticks[slot]
            ev.group = entry.group
            local ok, finished = pcall(entry.fn, age)
            if not ok then Util.note("killfx tick" .. tostring(finished), "killfx:", finished) end
            if not ok or finished == true then
                table.remove(ticks, slot)
                local group = entry.group
                group.pending = (group.pending or 1) - 1
                if group.pending <= 0 then KillFx.retire(ev, group, now) end
            end
        end
        if next(ev.streams) then KillFx.flow(ev, age) end
        local lingering = ev.lingering
        for slot = #lingering, 1, -1 do
            if now >= lingering[slot].at then
                KillFx.free(lingering[slot].group)
                table.remove(lingering, slot)
            end
        end
        if (#ticks == 0 and #lingering == 0) or age > ev.limit then
            KillFx.destroy(ev)
            table.remove(events, index)
        end
    end
end

Util.onUnload(KillFx.clear)

-- Category (tab) > page > subtab (Strip + Variants); Combat > Legitbot > Aimbot is the first page created, so the window opens on it
local Pages = {
    Combat = UI.page("Combat", "combat"):Pages({ { "Legitbot", { "Aimbot", "Silent Aim", "Trigger & Recoil", "Others" } }, { "Ragebot" }, { "Weapons" } }),
    Visuals = UI.page("Visuals", "visuals"):Pages({ { "ESP", { "Enemies", "Teammates", "Items & Grenades" } }, { "Self", { "Viewmodel", "Crosshair" } }, { "Feedback", { "Hits", "Kills", "Bullets" } } }),
    World = UI.page("World", "atmosphere"):Pages({ { "Environment", { "Lighting", "Fog & Atmosphere", "Weather" } }, { "Sky", { "Skybox", "Custom Sky" } }, { "Post-processing" } }),
    Player = UI.page("Player", "players"):Pages({ { "Movement" }, { "Camera" } }),
    Misc = UI.page("Misc", "misc"):Pages({ { "Skins", { "Weapon Skins", "Knife" } }, { "Tools" } }),
}
local Status = {}

do
    local function pickColor(popup, label, flagName, default, alpha)
        popup:Label({ Name = label }):Colorpicker({ Name = label, Flag = flagName, Default = default, Alpha = alpha or 0 })
    end

    Pages.Combat.Legitbot:Build(function(sub, Page)
        if sub == "Aimbot" then
            local Master = Page:Section({ Name = "Aimbot", Column = 1 })
            Master:Toggle({ Name = "Enabled", Flag = "legit_aim", Tooltip = "Turns your view toward the target through the game's camera while the key is held" }):Keybind({ Name = "Aim key", Flag = "legit_aim_key", Default = "MB2", Mode = "Hold" })
            local Semi = Master:Toggle({ Name = "Semi-auto aim", Flag = "legit_semi", Tooltip = "A second aim key that only works while the equipped weapon is set to semi (single shot); it uses its own FOV, smoothing and hitboxes and overrides the normal key. Other aim settings are shared" }):Keybind({ Name = "Semi-auto key", Flag = "legit_semi_key", Default = "MB2", Mode = "Hold" }):Settings("Semi-auto aim", 230)
            Semi:Slider({ Name = "Semi FOV", Flag = "legit_semi_fov", Min = 10, Max = 800, Default = 90, Decimals = 1, Suffix = " px" })
            Semi:Slider({ Name = "Semi smoothing", Flag = "legit_semi_smooth", Min = 1, Max = 60, Default = 6, Decimals = 1 })
            Semi:Dropdown({ Name = "Semi hitbox priority", Flag = "legit_semi_priority", Items = { "Closest", "Head", "Torso" }, Default = "Head" })
            Semi:Dropdown({ Name = "Semi hitboxes", Flag = "legit_semi_parts", Items = { "Head", "Torso", "Arms", "Legs" }, Multi = true, Default = { "Head" } })
            Semi:Toggle({ Name = "Snap on shot", Flag = "legit_semi_onfire", Tooltip = "Does nothing until you press mouse 1, then snaps onto the target once for that shot (no smoothing or reaction delay)" })
            Master:Toggle({ Name = "Team check", Flag = "legit_team_check", Default = true, Tooltip = "Only enemies are targeted (shared with the triggerbot)" })
            Master:Toggle({ Name = "Visible check", Flag = "legit_visible", Default = true, Tooltip = "Only aims at points with a clear line from the barrel, multi-ray, ignoring glass, non-solid parts and other players" })
            Master:Toggle({ Name = "Only while aiming", Flag = "legit_ads" })
            Master:Toggle({ Name = "Only while shooting", Flag = "legit_shooting" })
            Master:Dropdown({ Name = "Target priority", Flag = "legit_target_by", Items = { "Crosshair", "Distance", "Lowest health" }, Default = "Crosshair" })
            Master:Dropdown({ Name = "Hitbox priority", Flag = "legit_priority", Items = { "Closest", "Head", "Torso" }, Default = "Closest", Tooltip = "Closest picks the part nearest the crosshair; Head/Torso prefer that part when it qualifies" })
            Master:Dropdown({ Name = "Hitboxes", Flag = "legit_parts", Items = { "Head", "Torso", "Arms", "Legs" }, Multi = true, Default = { "Head", "Torso" } })

            local Acc = Page:Section({ Name = "Accuracy", Column = 1 })
            local Multi = Acc:Toggle({ Name = "Multipoint", Flag = "legit_multi", Tooltip = "Tests several points per hitbox and aims at the best visible one nearest the crosshair" }):Settings("Multipoint", 230)
            Multi:Slider({ Name = "Multipoint scale", Flag = "legit_multi_scale", Min = 10, Max = 100, Default = 60, Decimals = 1, Suffix = "%", Tooltip = "How far from the hitbox centre the extra points sit" })
            Multi:Slider({ Name = "Max points", Flag = "legit_multi_max", Min = 1, Max = 9, Default = 5, Decimals = 1, Tooltip = "Points tested per body part (head up to 7, torso up to 9, limbs up to 3)" })
            Multi:Toggle({ Name = "Show points", Flag = "legit_multi_show", Tooltip = "Small dots on the target's tested points" })
            pickColor(Multi, "Chosen point", "legit_multi_color", Color3.fromRGB(120, 255, 170))
            local Wall = Acc:Toggle({ Name = "Wallbang", Flag = "legit_wallbang", Tooltip = "Also targets players behind walls that the equipped weapon can shoot through, using the game's own penetration rule (entry to exit thickness summed against penetration depth)" }):Settings("Wallbang", 230)
            Wall:Slider({ Name = "Penetration safety", Flag = "legit_pen_safety", Min = 50, Max = 100, Default = 90, Decimals = 1, Suffix = "%", Tooltip = "Share of the weapon's penetration depth the walls may use" })
            local FromBarrel = Acc:Toggle({ Name = "Aim from barrel", Flag = "legit_barrel", Default = true, Tooltip = "Uses the weapon's bullet origin and direction (as the game computes them) for visibility, prediction and aiming; the camera is still the only thing that moves" }):Settings("Aim from barrel", 230)
            FromBarrel:Slider({ Name = "Scoped-in threshold", Flag = "legit_barrel_ads", Min = 0, Max = 1, Default = 0.9, Decimals = 0.01, Tooltip = "While aiming down sights the camera is used until the aim-in reaches this point, then it blends to the barrel; hip fire stays on the barrel. Also moves the FOV circles and the prediction dot. 0 = always the barrel" })
            local Pred = Acc:Toggle({ Name = "Bullet prediction", Flag = "legit_pred", Tooltip = "Solves where the bullet meets the target from its speed, drop and the target's tracked velocity" }):Settings("Bullet prediction", 230)
            Pred:Toggle({ Name = "Show prediction dot", Flag = "legit_pred_show", Default = true })
            Pred:Toggle({ Name = "Drop compensation", Flag = "legit_pred_drop", Default = true, Tooltip = "Like the game's Ballistics Tracker: the dot sits where to aim so the bullet's fall lands it on the target; off shows only the lead" })
            pickColor(Pred, "Dot", "legit_pred_color", Color3.fromRGB(255, 40, 40))
            Pred:Slider({ Name = "Dot size", Flag = "legit_pred_size", Min = 1, Max = 12, Default = 6, Decimals = 0.1, Suffix = " px" })
            Pred:Toggle({ Name = "Dot outline", Flag = "legit_pred_outline", Default = true }):Colorpicker({ Name = "Outline", Flag = "legit_pred_outline_color", Default = BLACK, Alpha = 0 })
            Pred:Toggle({ Name = "All enemies in FOV", Flag = "legit_pred_all", Tooltip = "Draws the dot for every enemy inside the FOV instead of only the aim target" })
            Pred:Toggle({ Name = "Aim at prediction", Flag = "legit_pred_aim", Tooltip = "Aims at the solved intercept point (full lead and drop) instead of the strength-limited lead below" })
            Acc:Toggle({ Name = "Bullet drop", Flag = "legit_drop", Default = true, Tooltip = "Aims higher by the fall of the bullet, from the weapon's bullet speed and the game's gravity" })
            Acc:Toggle({ Name = "Moving targets", Flag = "legit_move", Default = true, Tooltip = "Leads the target by its speed times the bullet's travel time" })
            Acc:Slider({ Name = "Lead strength", Flag = "legit_strength", Min = 0, Max = 1.5, Default = 1, Decimals = 0.01 })
            Acc:Slider({ Name = "Max lead", Flag = "legit_maxlead", Min = 0, Max = 40, Default = 14, Decimals = 0.1, Suffix = " studs" })

            local Smooth = Page:Section({ Name = "Humanize", Column = 2 })
            Smooth:Slider({ Name = "Smoothing", Flag = "legit_smooth", Min = 1, Max = 60, Default = 12, Decimals = 1, Tooltip = "Higher is slower and looks more natural" })
            Smooth:Slider({ Name = "Max turn speed", Flag = "legit_speed", Min = 30, Max = 1440, Default = 420, Decimals = 1, Suffix = " deg/s" })
            Smooth:Slider({ Name = "Deadzone", Flag = "legit_deadzone", Min = 0, Max = 30, Default = 2, Decimals = 1, Suffix = " px", Tooltip = "No movement when the target is this close to the crosshair" })
            Smooth:Slider({ Name = "Wobble", Flag = "legit_noise", Min = 0, Max = 3, Default = 0.25, Decimals = 0.01, Suffix = " deg", Tooltip = "Small random drift on the aim point" })
            Smooth:Slider({ Name = "Wobble speed", Flag = "legit_noise_speed", Min = 0.2, Max = 6, Default = 1.4, Decimals = 0.1 })
            Smooth:Slider({ Name = "Reaction delay", Flag = "legit_react", Min = 0, Max = 400, Default = 60, Decimals = 1, Suffix = " ms" })
            Smooth:Toggle({ Name = "Sticky target", Flag = "legit_sticky", Default = true, Tooltip = "Stays on the locked player until you release the key or they die" })
            Smooth:Slider({ Name = "Switch delay", Flag = "legit_switch", Min = 0, Max = 500, Default = 120, Decimals = 1, Suffix = " ms", Tooltip = "Minimum time between target changes" })

            local Fov = Page:Section({ Name = "FOV", Column = 2 })
            Fov:Slider({ Name = "Radius", Flag = "legit_fov", Min = 10, Max = 800, Default = 120, Decimals = 1, Suffix = " px" })
            Fov:Slider({ Name = "Max distance", Flag = "legit_dist", Min = 50, Max = 1500, Default = 600, Decimals = 1, Suffix = " studs" })
            local Circle = Fov:Toggle({ Name = "Draw FOV circle", Flag = "legit_fov_draw", Default = true }):Colorpicker({ Name = "Circle", Flag = "legit_fov_color", Default = WHITE, Alpha = 0 }):Settings("FOV circle", 200)
            Circle:Slider({ Name = "Thickness", Flag = "legit_fov_thick", Min = 1, Max = 4, Default = 1, Decimals = 0.1, Suffix = " px" })
            Fov:Toggle({ Name = "Filled", Flag = "legit_fov_fill" }):Colorpicker({ Name = "Fill", Flag = "legit_fov_fill_color", Default = WHITE, Alpha = 0.92 })
            Fov:Toggle({ Name = "Locked colour", Flag = "legit_fov_lock", Default = true, Tooltip = "The circle changes colour while a target is held" }):Colorpicker({ Name = "Locked", Flag = "legit_fov_lock_color", Default = Color3.fromRGB(255, 80, 80), Alpha = 0 })
            local Dynamic = Fov:Toggle({ Name = "Dynamic radius", Flag = "legit_fov_dynamic", Tooltip = "The radius grows while scoped: Radius x (unscoped FOV / current FOV) ^ scale, up to 4x or half the screen height, so the circle keeps the same angular coverage as the view zooms in" }):Settings("Dynamic radius", 230)
            Dynamic:Slider({ Name = "Zoom FOV scale", Flag = "legit_fov_zoom", Min = 0, Max = 2, Default = 1, Decimals = 0.01, Suffix = "x", Tooltip = "Exponent on the zoom ratio; 1 keeps the angular coverage, 0 ignores zoom" })
            Dynamic:Slider({ Name = "Blend speed", Flag = "legit_fov_speed", Min = 2, Max = 30, Default = 10, Decimals = 0.1 })
            local Barrel = Fov:Toggle({ Name = "Attach to barrel", Flag = "legit_fov_barrel", Tooltip = "Centres the circle on the weapon barrel instead of the screen centre" }):Settings("Attach to barrel", 230)
            Barrel:Dropdown({ Name = "Attach point", Flag = "legit_fov_attach", Items = { "Aim hit", "Muzzle" }, Default = "Aim hit", Tooltip = "Aim hit is where the barrel is pointing; Muzzle is the barrel tip" })
            Barrel:Slider({ Name = "Barrel distance", Flag = "barrel_distance", Min = 50, Max = 1000, Default = 300, Decimals = 1, Suffix = " studs", Tooltip = "Convergence distance of the Aim hit point along the barrel" })
            Fov:Toggle({ Name = "Target line", Flag = "legit_snapline", Tooltip = "A line from the crosshair to the aimed body part" }):Colorpicker({ Name = "Line", Flag = "legit_snapline_color", Default = Color3.fromRGB(255, 80, 80), Alpha = 0 })
        elseif sub == "Silent Aim" then
            local SilBox = Page:Section({ Name = "Silent Aim", Column = 1 })
            SilBox:Toggle({ Name = "Enabled (risky)", Flag = "legit_silent", Callback = Silent.requireHook, Tooltip = "Redirects your own bullets (client bullet and the newbullets packet) at the target without moving the camera or weapon. Risk: the server sees shots that do not match your view direction" })
            SilBox:Slider({ Name = "Hit chance", Flag = "legit_silent_chance", Min = 1, Max = 100, Default = 100, Decimals = 1, Suffix = "%", Tooltip = "Chance that a shot is redirected" })
            SilBox:Toggle({ Name = "Team check", Flag = "legit_silent_team", Default = true, Tooltip = "Only enemies are targeted" })
            SilBox:Toggle({ Name = "Visible check", Flag = "legit_silent_visible", Default = true, Tooltip = "Only redirects to points with a clear line from the barrel, or walls the weapon can shoot through when wallbang is on" })
            SilBox:Dropdown({ Name = "Hitbox priority", Flag = "legit_silent_priority", Items = { "Closest", "Head", "Torso" }, Default = "Closest", Tooltip = "Closest picks the part nearest the crosshair; Head/Torso prefer that part when it qualifies" })
            SilBox:Dropdown({ Name = "Hitboxes", Flag = "legit_silent_parts", Items = { "Head", "Torso", "Arms", "Legs" }, Multi = true, Default = { "Head", "Torso" } })
            SilBox:Slider({ Name = "Max distance", Flag = "legit_silent_dist", Min = 50, Max = 1500, Default = 600, Decimals = 1, Suffix = " studs" })

            local SilAcc = Page:Section({ Name = "Accuracy", Column = 2 })
            local SilMulti = SilAcc:Toggle({ Name = "Multipoint", Flag = "legit_silent_multi", Tooltip = "Tests several points per hitbox and redirects to the best visible one nearest the crosshair" }):Settings("Multipoint", 230)
            SilMulti:Slider({ Name = "Multipoint scale", Flag = "legit_silent_multi_scale", Min = 10, Max = 100, Default = 60, Decimals = 1, Suffix = "%", Tooltip = "How far from the hitbox centre the extra points sit" })
            SilMulti:Slider({ Name = "Max points", Flag = "legit_silent_multi_max", Min = 1, Max = 9, Default = 5, Decimals = 1, Tooltip = "Points tested per body part (head up to 7, torso up to 9, limbs up to 3)" })
            SilMulti:Toggle({ Name = "Show points", Flag = "legit_silent_multi_show", Tooltip = "Small dots on the points tested for your last redirected shot" })
            pickColor(SilMulti, "Chosen point", "legit_silent_multi_color", Color3.fromRGB(120, 255, 170))
            local SilWall = SilAcc:Toggle({ Name = "Wallbang", Flag = "legit_silent_wallbang", Tooltip = "Also redirects to players behind walls that the equipped weapon can shoot through" }):Settings("Wallbang", 230)
            SilWall:Slider({ Name = "Penetration safety", Flag = "legit_silent_pen_safety", Min = 50, Max = 100, Default = 90, Decimals = 1, Suffix = "%", Tooltip = "Share of the weapon's penetration depth the walls may use" })
            SilAcc:Toggle({ Name = "Bullet prediction", Flag = "legit_silent_pred", Tooltip = "Leads the target and compensates drop from bullet speed and the target's tracked velocity; off aims straight at the point" })

            local SilFov = Page:Section({ Name = "FOV", Column = 2 })
            SilFov:Slider({ Name = "Radius", Flag = "legit_silent_fov", Min = 5, Max = 600, Default = 90, Decimals = 1, Suffix = " px", Tooltip = "Radius around the silent FOV centre (screen centre, or the barrel when attached) where a target can be redirected to" })
            local SilCircle = SilFov:Toggle({ Name = "Draw FOV circle", Flag = "legit_silent_fov_draw", Default = true }):Colorpicker({ Name = "Circle", Flag = "legit_silent_fov_color", Default = Color3.fromRGB(255, 200, 80), Alpha = 0 }):Settings("FOV circle", 200)
            SilCircle:Slider({ Name = "Thickness", Flag = "legit_silent_fov_thick", Min = 1, Max = 4, Default = 1, Decimals = 0.1, Suffix = " px" })
            SilFov:Toggle({ Name = "Filled", Flag = "legit_silent_fov_fill" }):Colorpicker({ Name = "Fill", Flag = "legit_silent_fov_fill_color", Default = Color3.fromRGB(255, 200, 80), Alpha = 0.92 })
            SilFov:Toggle({ Name = "Locked colour", Flag = "legit_silent_fov_lock", Default = true, Tooltip = "The circle changes colour briefly after a redirected shot" }):Colorpicker({ Name = "Locked", Flag = "legit_silent_fov_lock_color", Default = Color3.fromRGB(255, 80, 80), Alpha = 0 })
            local SilDynamic = SilFov:Toggle({ Name = "Dynamic radius", Flag = "legit_silent_fov_dynamic", Tooltip = "The radius grows while scoped: Silent FOV x (unscoped FOV / current FOV) ^ scale, up to 4x or half the screen height" }):Settings("Dynamic radius", 230)
            SilDynamic:Slider({ Name = "Zoom FOV scale", Flag = "legit_silent_fov_zoom", Min = 0, Max = 2, Default = 1, Decimals = 0.01, Suffix = "x", Tooltip = "Exponent on the zoom ratio; 1 keeps the angular coverage, 0 ignores zoom" })
            SilDynamic:Slider({ Name = "Blend speed", Flag = "legit_silent_fov_speed", Min = 2, Max = 30, Default = 10, Decimals = 0.1 })
            local SilBarrel = SilFov:Toggle({ Name = "Attach to barrel", Flag = "legit_silent_fov_barrel", Tooltip = "Centres the circle and the silent target search on the weapon barrel instead of the screen centre" }):Settings("Attach to barrel", 230)
            SilBarrel:Dropdown({ Name = "Attach point", Flag = "legit_silent_fov_attach", Items = { "Aim hit", "Muzzle" }, Default = "Aim hit", Tooltip = "Aim hit is where the barrel is pointing (distance from Aimbot > FOV > Attach to barrel); Muzzle is the barrel tip" })
        elseif sub == "Trigger & Recoil" then
            local TriggerBox = Page:Section({ Name = "Triggerbot", Column = 1 })
            TriggerBox:Toggle({ Name = "Enabled", Flag = "trig_on", Tooltip = "Fires when the crosshair is on an enemy hitbox" }):Keybind({ Name = "Trigger key", Flag = "trig_key", Default = "None", Mode = "Always" })
            TriggerBox:Toggle({ Name = "Visible only", Flag = "trig_visible", Default = true })
            TriggerBox:Toggle({ Name = "Only while aiming", Flag = "trig_ads" })
            TriggerBox:Dropdown({ Name = "Hitboxes", Flag = "trig_parts", Items = { "Head", "Torso", "Arms", "Legs" }, Multi = true, Default = { "Head", "Torso" } })
            TriggerBox:Slider({ Name = "Hitbox size", Flag = "trig_scale", Min = 0.4, Max = 1.6, Default = 1, Decimals = 0.01, Suffix = "x" })
            TriggerBox:Slider({ Name = "Max distance", Flag = "trig_dist", Min = 50, Max = 1500, Default = 400, Decimals = 1, Suffix = " studs" })
            TriggerBox:Slider({ Name = "Delay", Flag = "trig_delay", Min = 0, Max = 300, Default = 40, Decimals = 1, Suffix = " ms", Tooltip = "How long the crosshair must stay on the target before firing" })
            TriggerBox:Slider({ Name = "Hold", Flag = "trig_hold", Min = 20, Max = 500, Default = 70, Decimals = 1, Suffix = " ms", Tooltip = "How long the button stays down; longer holds fire more shots on automatics" })
            TriggerBox:Slider({ Name = "Cooldown", Flag = "trig_cool", Min = 0, Max = 500, Default = 90, Decimals = 1, Suffix = " ms" })

            local RcsBox = Page:Section({ Name = "Recoil Control", Column = 2 })
            RcsBox:Toggle({ Name = "Enabled", Flag = "rcs_on", Tooltip = "Cancels the recoil of each shot by tracking where the barrel points relative to your view" }):Keybind({ Name = "Recoil key", Flag = "rcs_key", Default = "None", Mode = "Always" })
            RcsBox:Toggle({ Name = "Use barrel direction", Flag = "rcs_barrel", Default = true, Tooltip = "Compensates the barrel's own recoil, shake and sway; off falls back to the camera recoil springs only" })
            RcsBox:Slider({ Name = "Vertical control", Flag = "rcs_v", Min = 0, Max = 100, Default = 70, Decimals = 1, Suffix = "%" })
            RcsBox:Slider({ Name = "Horizontal control", Flag = "rcs_h", Min = 0, Max = 100, Default = 40, Decimals = 1, Suffix = "%" })
            RcsBox:Toggle({ Name = "Hipfire too", Flag = "rcs_hip", Default = true, Tooltip = "Off: only controls recoil while aiming down sights" })
            RcsBox:Slider({ Name = "Variation", Flag = "rcs_human", Min = 0, Max = 40, Default = 10, Decimals = 1, Suffix = "%", Tooltip = "Varies the strength over time so the spray does not look machine perfect" })
        else
            local Vis = Page:Section({ Name = "Visibility", Column = 1 })
            Vis:Toggle({ Name = "Ignore glass", Flag = "vis_ignore_glass", Default = true, Tooltip = "Bullets pass through glass, so visibility checks, aimbot, triggerbot and grenade prediction see through it" })
            Vis:Slider({ Name = "Rays per player", Flag = "vis_rays", Min = 1, Max = 6, Default = 3, Decimals = 1, Tooltip = "Body parts traced for ESP visible/hidden colours; stops at the first clear one" })
            Vis:Slider({ Name = "Check interval", Flag = "vis_interval", Min = 20, Max = 400, Default = 100, Decimals = 1, Suffix = " ms", Tooltip = "How long an ESP visibility result is reused" })
            Vis:Label({ Name = "Shared by the aimbot, triggerbot, ESP and grenade prediction", Muted = true })

            local Info = Page:Section({ Name = "Status", Column = 2 })
            Status.core = Info:Label({ Name = "Core: " .. tostring(Game.summary) })
            Status.weapon = Info:Label({ Name = "Weapon: none" })
            Status.target = Info:Label({ Name = "Target: none" })
            Status.recoil = Info:Label({ Name = "Recoil: 0.0 / 0.0" })
            Info:Button({ Name = "Reload core", Callback = function()
                Game.scanAt, Game.scanGap = nil, nil
                Game.load()
                Game.hookNetwork()
                Game.checkNetwork()
                Feedback.hook()
                Nades.hook()
                Silent.requireHook(flag("legit_silent", false))
                Status.core:SetText("Core: " .. tostring(Game.summary))
                pcall(function() UI.notify("Core " .. tostring(Game.summary), 4) end)
            end })

            do
                local Calib = Page:Section({ Name = "Calibrate", Column = 1 })
                Calib:Label({ Name = "Click a short target course and Aster tunes aim assist to how you move. Only runs while you are not deployed", Muted = true })
                Calib:Button({ Name = "Quick course", Tooltip = "15 targets, about 40 s", Callback = function() Util.guard("calib", Legit.Calib.start, "quick") end })
                Calib:Button({ Name = "Full course", Tooltip = "25 targets, about a minute; steadier numbers", Callback = function() Util.guard("calib", Legit.Calib.start, "full") end })
                Calib:Slider({ Name = "Reaction share", Flag = "legit_calib_share", Min = 0, Max = 100, Default = 60, Decimals = 1, Suffix = "%", Tooltip = "Share of your measured reaction time used as Reaction delay. Aster's delay starts when it locks, usually after you have already seen the enemy, so the full value feels late" })
                Legit.Calib.label = Calib:Label({ Name = "Last course: not run yet" })
                Calib:Button({ Name = "Undo last apply", Tooltip = "Puts back every setting the last Apply changed", Callback = function() Util.guard("calib-undo", Legit.Calib.revert) end })
                -- the raw measurements of the last applied course: saved with the config, never shown
                Calib:Input({ Name = "Calibration profile", Flag = "legit_calib_profile", Placeholder = "", Callback = function() Util.guard("calib-profile", Legit.Calib.onProfile) end })
                pcall(function() Elements.legit_calib_profile:SetVisible(false) end)
                Legit.Calib.refresh()
            end
        end
    end)
end

do
    Pages.Combat.Ragebot:Section({ Name = "Ragebot", Column = 1 }):Label({ Name = "Coming soon", Muted = true })
end

do
    local Sub = Pages.Combat.Weapons
    local note = "Applies to every firearm; weapons built before Aster loaded change after a respawn"

    local Recoil = Sub:Section({ Name = "Recoil", Column = 1 })
    Recoil:Toggle({ Name = "Enabled", Flag = "wmod_recoil", Tooltip = "Scales each shot's recoil kick. Stacks with Legitbot > Recoil control, which then only cancels what is left of the camera recoil. A perfectly flat spray is easy to spot" })
    Recoil:Depends({ { "wmod_recoil", true } }, function(box)
        box:Slider({ Name = "Overall", Flag = "wmod_recoil_all", Min = 0, Max = 100, Default = 100, Decimals = 1, Suffix = "%" })
        box:Slider({ Name = "Camera", Flag = "wmod_recoil_cam", Min = 0, Max = 100, Default = 100, Decimals = 1, Suffix = "%", Tooltip = "How far the view kicks" })
        box:Slider({ Name = "Rotation", Flag = "wmod_recoil_rot", Min = 0, Max = 100, Default = 100, Decimals = 1, Suffix = "%", Tooltip = "How far the gun tilts; this moves where bullets go" })
        box:Slider({ Name = "Displacement", Flag = "wmod_recoil_disp", Min = 0, Max = 100, Default = 100, Decimals = 1, Suffix = "%", Tooltip = "How far the gun is pushed back and up" })
    end)

    local Beh = Sub:Section({ Name = "Handling", Column = 1 })
    Beh:Toggle({ Name = "Enabled", Flag = "wmod_beh", Tooltip = note })
    Beh:Depends({ { "wmod_beh", true } }, function(box)
        box:Slider({ Name = "Spread amount", Flag = "wmod_spread", Min = 0, Max = 100, Default = 100, Decimals = 1, Suffix = "%", Tooltip = "Hipfire bloom and the pellet cone. Shotguns near 0% fire like slugs, which spectators can notice" })
        box:Slider({ Name = "Equip speed", Flag = "wmod_equip", Min = 100, Max = 200, Default = 100, Decimals = 1, Suffix = "%", Tooltip = "Faster draw and holster. The server sees when you equip and may time it against your first shot" })
        box:Slider({ Name = "Aim speed", Flag = "wmod_aim", Min = 100, Max = 300, Default = 100, Decimals = 1, Suffix = "%", Tooltip = "Faster aim in and out, for every sight" })
        box:Toggle({ Name = "No ADS restrictions", Flag = "wmod_noadsrestrict", Tooltip = "Aim weapons that normally need you crouched, prone or braced from any stance" })
    end)

    local Move = Sub:Section({ Name = "Sway", Column = 2 })
    Move:Toggle({ Name = "Disable walk sway", Flag = "wmod_nowalksway", Tooltip = "The gun stops bobbing while you walk" })
    Move:Toggle({ Name = "Disable gun sway", Flag = "wmod_nogunsway", Tooltip = "The gun stops drifting while you stand still" })
    Move:Toggle({ Name = "Disable gun swing", Flag = "wmod_noswing", Tooltip = "The gun stops lagging behind when you turn" })
    Move:Toggle({ Name = "Also melee & grenades", Flag = "wmod_sway_all", Tooltip = "Walk sway and gun sway above also apply to knives and grenades" })
    Move:Depends({ { "wmod_nowalksway", false } }, function(box)
        local Cws = box:Toggle({ Name = "Custom walk sway", Flag = "wmod_cws", Tooltip = "Replaces the gun's walking motion with one of these styles" }):Settings("Custom walk sway", 230)
        Cws:Dropdown({ Name = "Style", Flag = "wmod_cws_style", Items = { "In-And-Out", "Side-To-Side", "Figure-8", "Bounce" }, Default = "In-And-Out" })
        Cws:Toggle({ Name = "Velocity based", Flag = "wmod_cws_vel", Default = true, Tooltip = "Follows your steps and speed; off sways on a timer even when standing" })
        Cws:Slider({ Name = "Sway speed", Flag = "wmod_cws_speed", Min = 25, Max = 300, Default = 100, Decimals = 1, Suffix = "%" })
        Cws:Slider({ Name = "Sway amount", Flag = "wmod_cws_amount", Min = 0, Max = 1, Default = 0.1, Decimals = 0.01, Suffix = " studs" })
        Cws:Toggle({ Name = "Fade when aiming", Flag = "wmod_cws_aimfade", Default = true })
    end)

    local Extra = Sub:Section({ Name = "Other", Column = 2 })
    Extra:Toggle({ Name = "No muzzle flash", Flag = "wmod_noflash", Tooltip = "Removes your own muzzle flash and light" })
    Extra:Slider({ Name = "Crosshair bloom", Flag = "wmod_crossbloom", Min = 0, Max = 100, Default = 100, Decimals = 1, Suffix = "%", Tooltip = "How much the game's crosshair opens while firing; display only" })
    Extra:Toggle({ Name = "No unscope on bolt", Flag = "wmod_straightpull", Tooltip = "Bolt and pump weapons stay aimed while cycling" })
    do
        local AutoSemi = Extra:Toggle({ Name = "Auto semi", Flag = "wmod_autosemi", Tooltip = "Holding fire on a semi-auto weapon keeps firing at the weapon's own semi rate, through the game's normal shot path; fire mode and weapon data are untouched. The safer alternative to Force full auto. On pistols a cap of 60-80% looks human" }):Settings("Auto semi", 230)
        AutoSemi:Slider({ Name = "Rate cap", Flag = "wmod_autosemi_cap", Min = 25, Max = 100, Default = 100, Decimals = 1, Suffix = "%", Tooltip = "% of the weapon's max semi rate. Many pistols allow 10+ shots a second; 60-80% is a believable click speed" })
        AutoSemi:Slider({ Name = "Jitter", Flag = "wmod_autosemi_jitter", Min = 0, Max = 30, Default = 10, Decimals = 1, Suffix = "%", Tooltip = "Random extra delay between shots, so the spacing is not machine regular. Never shortens the interval" })
        AutoSemi:Toggle({ Name = "Semi-only weapons", Flag = "wmod_autosemi_only", Default = true, Tooltip = "Only weapons that have no auto mode in their original data. Off: selective-fire rifles left on semi get it too" })
        AutoSemi:Toggle({ Name = "Burst weapons", Flag = "wmod_autosemi_burst", Tooltip = "Also repeats bursts on burst modes, at the game's own burst spacing" })
        AutoSemi:Toggle({ Name = "With triggerbot", Flag = "wmod_autosemi_trig", Tooltip = "Off: a triggerbot shot stays one shot. On: the trigger's hold fires semi weapons repeatedly; raise Trigger > Hold for that" })
    end
    local Risky = Extra:Toggle({ Name = "Risky mods", Flag = "wmod_risky", Tooltip = "The server knows these weapons' real fire rate and reload time and can compare your shots and reloads against them. Test on an alt account" }):Settings("Risky mods", 230)
    Risky:Slider({ Name = "Fire rate", Flag = "wmod_firerate", Min = 100, Max = 115, Default = 100, Decimals = 1, Suffix = "%", Tooltip = "Capped at 115%. Every shot carries a server timestamp, so a higher rate is the most likely thing to be checked" })
    Risky:Slider({ Name = "Reload speed", Flag = "wmod_reload", Min = 100, Max = 130, Default = 100, Decimals = 1, Suffix = "%", Tooltip = "Capped at 130%. Speeds up the reload animation only; the server still tracks your ammo and when the reload is sent" })
    Risky:Toggle({ Name = "Force full auto", Flag = "wmod_auto", Tooltip = "Adds an auto fire mode to weapons without one; switch to it with the fire mode key. The server sees your fire mode and shot spacing, so full auto on a semi-only weapon is visible to it. Each shot still uses the weapon's own fire rate" })

    local Info = Sub:Section({ Name = "Status", Column = 2 })
    Game.wmods.label = Info:Label({ Name = "Weapon: none" })
    Info:Label({ Name = "Changes apply live, except the fire-rate cap set by the firing animation, which updates on the next spawn", Muted = true })
end

do
    -- MOVEMENT.md
    local Move = Pages.Player.Movement
    local Mv = Move:Section({ Name = "Movement", Column = 1 })
    Mv:Toggle({ Name = "Infinite stamina", Flag = "misc_move_stamina", Tooltip = "Slides, dives and jump-slides cost no stamina and the bar stays full. Only matters with Toggle Stamina Movement on in the game's settings; turn that on to get its shorter slide cooldown and bigger stand-slide boost with no limit" })
    local Leap = Mv:Toggle({ Name = "Leapslide", Flag = "misc_move_leap", Tooltip = "While sprinting, the key drops your stance, dives, then slides on landing. If the key is the one the game uses for crouch or slide, it does only Leapslide while you sprint and the game's crouch otherwise" })
        :Keybind({ Name = "Leapslide key", Flag = "misc_move_leap_key", Default = "C", Mode = "Hold" })
        :Settings("Leapslide", 230)
    Leap:Toggle({ Name = "Lower stance first", Flag = "misc_move_leap_lower", Default = true, Tooltip = "Crouches before the dive. Off: dives straight from the sprint" })
    Leap:Slider({ Name = "Stance to dive", Flag = "misc_move_leap_gap1", Min = 0, Max = 300, Default = 50, Decimals = 1, Suffix = " ms" })
    Leap:Slider({ Name = "Dive to slide", Flag = "misc_move_leap_gap2", Min = 0, Max = 600, Default = 0, Decimals = 1, Suffix = " ms", Tooltip = "Extra wait after the dive. The slide always waits for landing, because the game will not slide in mid-air" })
    Leap:Slider({ Name = "Step window", Flag = "misc_move_leap_window", Min = 100, Max = 1500, Default = 800, Decimals = 1, Suffix = " ms", Tooltip = "How long a step may wait (dive cooldown, landing) before the sequence gives up" })
    Leap:Toggle({ Name = "Force slide", Flag = "misc_move_leap_force", Default = true, Tooltip = "By landing, your speed is usually below what the game needs to start a slide; this starts it anyway" })
    Leap:Toggle({ Name = "Quick recover", Flag = "misc_move_leap_recover", Default = true, Tooltip = "After a leapslide, one press of sprint while holding forward stands you up at once and keeps you sprinting until you let go of forward" })
    Leap:Toggle({ Name = "Repeat while held", Flag = "misc_move_leap_repeat", Tooltip = "Runs again whenever you are sprinting and the cooldown allows it" })
    Leap:Slider({ Name = "Repeat delay", Flag = "misc_move_leap_rest", Min = 0, Max = 1000, Default = 0, Decimals = 1, Suffix = " ms" })
    Mv:Toggle({ Name = "Slide tuning", Flag = "misc_move_slide_on", Tooltip = "Changes the game's own slide numbers. The game caps slide speed at 70 studs/s" })
    Mv:Depends({ { "misc_move_slide_on", true } }, function(box)
        box:Slider({ Name = "Slide speed", Flag = "misc_move_slide_speed", Min = 1, Max = 2, Default = 1, Decimals = 0.01, Suffix = "x", Tooltip = "Initial slide speed. The game's fastest mode uses about 1.09x; higher is more likely to be pulled back by the server" })
        box:Slider({ Name = "Slide friction", Flag = "misc_move_slide_friction", Min = 0.25, Max = 1.5, Default = 1, Decimals = 0.01, Suffix = "x", Tooltip = "Lower slides longer, higher stops sooner" })
    end)

    local Cd = Move:Section({ Name = "Cooldowns", Column = 2 })
    Cd:Toggle({ Name = "Reduce cooldowns", Flag = "misc_move_cd_on", Tooltip = "Shortens the lockouts between slides, dives and jumps (and the vault limit) so movement can be chained" })
    Cd:Depends({ { "misc_move_cd_on", true } }, function(box)
        box:Slider({ Name = "Cooldown reduction", Flag = "misc_move_cd", Min = 0, Max = 100, Default = 50, Decimals = 1, Suffix = "%", Tooltip = "100% removes the cooldown entirely (vault included) unless Stay within game limits is on. Above about 65% the chain is faster than anything the game ships" })
        box:Dropdown({ Name = "Cooldowns", Flag = "misc_move_cd_kinds", Items = { "Slide", "Dive", "Jump", "Vault" }, Multi = true, Default = { "Slide", "Dive", "Jump", "Vault" } })
        box:Toggle({ Name = "Stay within game limits", Flag = "misc_move_cd_safe", Tooltip = "Never goes below the shortest cooldown the game itself uses in any movement mode (adrenaline) and leaves vault alone. Off is riskier: dives under 1.4 s apart or slides under ~0.5 s apart cannot happen in the real game, and the replay the server can request from you records them for review" })
    end)

    local Cam = Pages.Player.Camera
    local Camera = Cam:Section({ Name = "View", Column = 1 })
    local Tp = Camera:Toggle({ Name = "Third person", Flag = "cam_tp", Tooltip = "Pulls the view back behind your character. Aim, visibility and the server's camera position still use your first-person eye" })
        :Keybind({ Name = "Third person key", Flag = "cam_tp_key", Default = "None", Mode = "Toggle", Sync = true })
        :Settings("Third person", 230)
    Tp:Slider({ Name = "Distance", Flag = "cam_tp_dist", Min = 2, Max = 20, Default = 8, Decimals = 0.1, Suffix = " studs" })
    Tp:Slider({ Name = "Height offset", Flag = "cam_tp_up", Min = -2, Max = 4, Default = 0.5, Decimals = 0.05, Suffix = " studs" })
    Tp:Slider({ Name = "Side offset", Flag = "cam_tp_side", Min = -4, Max = 4, Default = 0, Decimals = 0.05, Suffix = " studs" })
    Tp:Toggle({ Name = "Wall collision", Flag = "cam_tp_collide", Default = true, Tooltip = "Pulls the camera in front of walls; parts you can walk through or cannot see are ignored" })
    Tp:Slider({ Name = "Minimum distance", Flag = "cam_tp_min", Min = 0, Max = 8, Default = 3, Decimals = 0.1, Suffix = " studs", Tooltip = "When a wall leaves less room than this, the view stays first person" })
    Tp:Toggle({ Name = "Keep while aiming", Flag = "cam_tp_ads", Tooltip = "Off: aiming down sights returns to first person. On: stays third person and hides the scope overlay" })
    Tp:Toggle({ Name = "Show body", Flag = "cam_tp_body", Default = true, Tooltip = "Builds a local copy of your character with your loadout weapon. Only you see it" })
    Tp:Toggle({ Name = "Hide viewmodel", Flag = "cam_tp_hidevm", Default = true })
    local FovSet = Camera:Toggle({ Name = "Field of view", Flag = "world_fov", Tooltip = "Sets the game camera's base FOV; aiming zoom stays relative to it" }):Settings("Field of view", 230)
    Camera:Depends({ { "world_fov", true } }, function(box)
        box:Slider({ Name = "FOV", Flag = "world_fov_v", Min = 60, Max = 120, Default = 90, Decimals = 1, Suffix = " deg" })
    end)
    FovSet:Toggle({ Name = "Dynamic scope FOV", Flag = "world_fov_dyn", Tooltip = "Blends smoothly from the FOV above to the scoped FOV below while you aim" })
    FovSet:Slider({ Name = "Scoped FOV", Flag = "world_fov_ads", Min = 20, Max = 120, Default = 60, Decimals = 1, Suffix = " deg" })
    FovSet:Slider({ Name = "Blend speed", Flag = "world_fov_speed", Min = 2, Max = 30, Default = 10, Decimals = 0.1 })
    FovSet:Slider({ Name = "Scope zoom multiplier", Flag = "world_fov_mult", Min = 0.5, Max = 3, Default = 1, Decimals = 0.01, Suffix = "x", Tooltip = "Scales the game's own scope zoom; 1 leaves it unchanged" })
    local StretchSet = Camera:Toggle({ Name = "Stretch resolution", Flag = "world_stretch", Tooltip = "Scales the rendered image sideways or vertically; aim maths keep using the real camera" }):Settings("Stretch resolution", 230)
    StretchSet:Slider({ Name = "Stretch X", Flag = "world_stretch_x", Min = 0.3, Max = 1.27, Default = 0.75, Decimals = 0.01, Suffix = "x", Tooltip = "Below 1 gives the classic 4:3 stretched look" })
    StretchSet:Slider({ Name = "Stretch Y", Flag = "world_stretch_y", Min = 0.3, Max = 1.2, Default = 1, Decimals = 0.01, Suffix = "x" })

    local Rm = Cam:Section({ Name = "Removals", Column = 2 })
    Rm:Toggle({ Name = "Camera bob", Flag = "cam_nobob", Tooltip = "Removes the walking head bob from the view and the viewmodel; aim and recoil are unchanged" })
    Rm:Toggle({ Name = "Scope sway", Flag = "cam_noscopesway", Tooltip = "Removes the sniper breathing sway from the view" })
    Rm:Toggle({ Name = "Screen shake", Flag = "cam_noshake", Tooltip = "Removes the suppression and hit flinch shake" })
    Rm:Toggle({ Name = "Acceleration tilt", Flag = "cam_notilt", Tooltip = "Removes the view tilt when you start, stop or turn while moving" })
    Rm:Toggle({ Name = "Scope overlay", Flag = "cam_noscope", Tooltip = "Hides the black scope frame of sniper scopes. Also keeps the camera out of the game's direct look mode while scoped" })
end

do
    Pages.Misc.Skins:Build(function(sub, Page)
        if sub == "Weapon Skins" then
            local Pick = Page:Section({ Name = "Weapon", Column = 1, Icon = "swords" })
            Skins.scan()
            local classItems = { "All", "Skinned" }
            for _, class in ipairs(Skins.classes) do classItems[#classItems + 1] = class end
            Pick:Toggle({ Name = "Enabled", Flag = "skin_on", Default = true, Tooltip = "Builds your own first-person weapons with the skins set here. Client side only: nothing is sent, other players see your real skins" })
            Pick:Dropdown({ Name = "Class", Flag = "skin_class", Items = classItems, Default = "All", Callback = function() Skins.syncWeapons() end })
            Pick:Input({ Name = "Search weapon", Flag = "skin_search", Placeholder = "name filter", Callback = function() Skins.syncWeapons() end })
            local weapons = Skins.weaponItems()
            Pick:Dropdown({ Name = "Weapon", Flag = "skin_weapon", Items = weapons, Default = weapons[1], Searchable = true, Tooltip = "Weapons you own, plus knives from the Knife subtab", Callback = function(value) Skins.select(value) end })
            Skins.viewport = Pick:Viewport({ Flag = "skin_view", Height = 210, Clone = false, FOV = 40, AutoRotate = true, Hint = "Drag to rotate, wheel to zoom", EmptyText = Skins.emptyText })
            if not Skins.viewport then Pick:Label({ Name = "3D weapon preview is not available in this UI" }) end
            Pick:Dropdown({ Name = "Slot", Flag = "skin_slot", Items = { "Slot 1", "Slot 2" }, Default = "Slot 1", Callback = function(value) Skins.setSlot(value) end })
            Pick:Button({ Name = "Reset weapon", Callback = function() Skins.resetWeapon() end })
            Pick:Button({ Name = "Refresh weapons and skins", Callback = function()
                Skins.synced, Skins.bp = false, nil
                Skins.refresh()
            end })
            Pick:Label({ Name = "Applies on your next spawn; needs First Person Camo on in the game's settings", Muted = true })

            local Edit = Page:Section({ Name = "Customize", Column = 2, Icon = "palette" })
            Skins.label = Edit:Label({ Name = "Slot 1: no skin" })
            Edit:Label({ Name = "Texture colour" }):Colorpicker({ Name = "Texture colour", Flag = "skin_tex_color", Default = WHITE, Alpha = 0 })
            for _, spec in ipairs(Skins.sliders) do
                local range = Skins.ranges[spec.group][spec.key]
                if spec.group == "BrickProperties" then
                    Edit:Label({ Name = "Brick colour" }):Colorpicker({ Name = "Brick colour", Flag = "skin_brick_color", Default = Color3.fromRGB(163, 162, 165) })
                    Edit:Dropdown({ Name = "Material", Flag = "skin_material", Items = Skins.materials(), Default = "SmoothPlastic", Callback = function(value) Skins.edit("BrickProperties", "Material", value) end })
                end
                Edit:Slider({ Name = spec.name, Flag = spec.flag, Min = range[1], Max = range[2], Default = spec.default, Decimals = spec.decimals, Suffix = spec.suffix, Tooltip = spec.tip,
                    Callback = function(value) Skins.edit(spec.group, spec.key, value) end })
            end
            Edit:Button({ Name = "Reset slot settings", Callback = function() Skins.resetSlot() end })
            Edit:Button({ Name = "Copy to other slot", Callback = function() Skins.copySlot() end })
            Skins.syncing = true
            for flagName, group in pairs({ skin_tex_color = "TextureProperties", skin_brick_color = "BrickProperties" }) do
                local option = Options[flagName]
                if option then
                    option:OnChanged(function()
                        Skins.edit(group, "Color", Skins.toRGB(option.Value))
                        if group == "TextureProperties" then Skins.edit(group, "Transparency", Util.alpha(flagName, 0)) end
                    end)
                end
            end
            Skins.syncing = false

            local Presets = Page:Section({ Name = "Presets", Column = 2, Icon = "layers" })
            Presets:Dropdown({ Name = "Source", Flag = "skin_preset_src", Items = { "Community", "Blueprints", "Saved" }, Default = "Community", Tooltip = "Community: reddit looks. Blueprints: the game's weapon blueprints (skin only, no attachments). Saved: your own", Callback = function() Skins.syncPresets() end })
            Presets:Dropdown({ Name = "Blueprint weapons", Flag = "skin_preset_weapon", Items = Skins.presetModes, Default = Skins.presetModes[1], Tooltip = "Which weapons' blueprints are listed. Applying a blueprint for another owned weapon switches to that weapon", Callback = function() Skins.syncPresets() end })
            Presets:Input({ Name = "Search presets", Flag = "skin_preset_search", Placeholder = "preset or weapon name", Callback = function() Skins.syncPresets() end })
            Presets:Dropdown({ Name = "Preset", Flag = "skin_preset", Items = { "None" }, Default = "None", Searchable = true })
            Presets:Button({ Name = "Apply preset", Callback = function() Skins.applyPreset() end })
            Presets:Input({ Name = "Preset name", Flag = "skin_preset_name", Placeholder = "name for this weapon's skin" })
            Presets:Button({ Name = "Save as preset", Callback = function() Skins.savePreset() end })
            Presets:Button({ Name = "Delete preset", Callback = function() Skins.deletePreset() end })

            local Cases = Page:Section({ Name = "Cases", Column = 3, Icon = "package" })
            Skins.gallery = Cases:Gallery({ Flag = "skin_cases", Height = 430, TileSize = 64, Search = true, Placeholder = "Search cases / skins...", Title = "Cases", Items = Skins.galleryItems(),
                Callback = function(item, _, selected) Skins.setSkin(item.Id, selected) end })
            if not Skins.gallery then
                Cases:Label({ Name = "Case gallery is not available in this UI; use the lists below" })
                Cases:Dropdown({ Name = "Case", Flag = "skin_case", Items = { "None" }, Default = "None", Searchable = true, Callback = function() Skins.syncCaseSkins() end })
                Cases:Dropdown({ Name = "Skin", Flag = "skin_pick", Items = { "None" }, Default = "None", Searchable = true, Callback = function(value)
                    if Skins.syncing then return end
                    local slot = Skins.current()
                    if value == "None" or value == nil then
                        if slot then Skins.setSkin(slot.Name, false) end
                    else
                        Skins.setSkin(value, true)
                    end
                end })
            end
            Cases:Label({ Name = "Click a skin to apply it to the slot, click it again to remove it", Muted = true })
            Skins.refresh()
            Skins.select(Options.skin_weapon and Options.skin_weapon.Value)
        else
            local Kn = Page:Section({ Name = "Knife", Column = 1 })
            Kn:Toggle({ Name = "Use selected knife", Flag = "misc_knife_on", Tooltip = "Spawns you with the knife and skin below. Client side only: the server still has your real knife, no loadout packet is sent", Callback = function() Skins.syncWeapons() end })
            Kn:Dropdown({ Name = "Knife", Flag = "misc_knife", Items = Knife.items(), Default = "Default", Tooltip = "Every melee weapon in the game's content; Default keeps your equipped knife", Callback = function() Skins.syncWeapons() end })
            Kn:Dropdown({ Name = "Knife skin", Flag = "misc_knife_skin", Items = Knife.skinItems(), Default = "Default", Tooltip = "Default keeps your knife's own skin, None strips it" })
            Kn:Label({ Name = "Applies on your next spawn", Muted = true })

            local Own = Page:Section({ Name = "Ownership", Column = 2 })
            Own:Toggle({ Name = "Unlock all knives", Flag = "misc_knife_unlock", Tooltip = "The loadout menu treats every knife as owned. Equipping an unowned knife there stays local: the packet that would tell the server is dropped", Callback = function() Skins.syncWeapons() end })
            Own:Button({ Name = "Refresh knife list", Callback = function()
                Knife.synced = false
                Knife.syncUI()
            end })
        end
    end)

    local Tools = Pages.Misc.Tools
    local Wt = Tools:Section({ Name = "Script Watcher", Column = 1 })
    Wt:Toggle({ Name = "Enabled", Flag = "misc_watch", Tooltip = "Logs client scripts, modules and weapon/attachment database entries the game adds after you turn this on. Read only: nothing found is run, changed or removed", Callback = function(value) Watch.set(value) end })
    Wt:Toggle({ Name = "Notify", Flag = "misc_watch_notify", Default = true, Tooltip = "Shows a notification for each new item (at most one per second)" })
    Wt:Toggle({ Name = "Print to console", Flag = "misc_watch_print", Tooltip = "Prints every new item with its parent and script hash" })
    Wt:Button({ Name = "Dump loaded modules", Callback = function() Watch.dump() end })
    Watch.label = Wt:Label({ Name = Watch.offText })
    Watch.render()

    local Dbg = Tools:Section({ Name = "Debug", Column = 2 })
    Dbg:Toggle({ Name = "Log kill events", Flag = "misc_debug_kills", Tooltip = "Prints one line per death event to the console (F9): victim, attacker, forced, the game thread identity and which kill features fired" })
    Dbg:Toggle({ Name = "Log sky loads", Flag = "world_sky_debug", Tooltip = "Prints which loader fetched each sky asset and what was inside it to the console (F9)" })
    Dbg:Button({ Name = "Print arm assets", Callback = function()
        local lines, cap = {}, 200
        local function add(text)
            if #lines < cap then lines[#lines + 1] = text elseif #lines == cap then lines[cap + 1] = "... (truncated)" end
        end
        local function tree(object, depth, maxDepth)
            local okKids, kids = pcall(function() return object:GetChildren() end)
            if not (okKids and type(kids) == "table") then return end
            for _, child in ipairs(kids) do
                local okName, text = pcall(function() return string.rep("  ", depth) .. tostring(child.Name) .. " [" .. tostring(child.ClassName) .. "]" end)
                add(okName and text or string.rep("  ", depth) .. "?")
                if depth < maxDepth then tree(child, depth + 1, maxDepth) end
            end
        end
        add("== ReplicatedStorage.Character (depth 3) ==")
        pcall(function()
            local folder = game:GetService("ReplicatedStorage"):FindFirstChild("Character")
            if folder then tree(folder, 1, 3) else add("  (not found)") end
        end)
        add("== Current viewmodel arms ==")
        pcall(function()
            local interface = Game.mods.CharacterInterface
            local character = interface and interface.getCharacterObject()
            local left, right = character.getArmModels(character)
            for label, model in pairs({ Left = left, Right = right }) do
                if model then
                    add(label .. ": " .. tostring(model.Name) .. " [" .. tostring(model.ClassName) .. "]")
                    for _, object in ipairs(model:GetDescendants()) do add("  " .. tostring(object.Name) .. " [" .. tostring(object.ClassName) .. "]") end
                end
            end
            if not (left or right) then add("  (no arm models)") end
        end)
        print(table.concat(lines, "\n"))
    end })
end

do
    local function pickColor(popup, label, flagName, default, alpha)
        popup:Label({ Name = label }):Colorpicker({ Name = label, Flag = flagName, Default = default, Alpha = alpha or 0 })
    end

    Pages.Visuals.Self:Build(function(sub, Page)
        if sub == "Viewmodel" then
            local Chams = Page:Section({ Name = "Viewmodel Chams", Column = 1 })
            local function chams(label, cat, tooltip, tint)
                local base = "local_" .. cat
                local popup = Chams:Toggle({ Name = label, Flag = base, Tooltip = tooltip }):Colorpicker({ Name = label, Flag = base .. "_color", Default = tint, Alpha = 0 }):Settings(label, 230)
                popup:Dropdown({ Name = "Material", Flag = base .. "_mat", Items = Local.materials, Default = "ForceField" })
                popup:Dropdown({ Name = "Texture", Flag = base .. "_tex", Items = Local.names, Default = "None", Tooltip = "Pattern drawn by the ForceField material" })
                popup:Slider({ Name = "Reflectance", Flag = base .. "_refl", Min = 0, Max = 1, Default = 0, Decimals = 0.01 })
                if cat == "gun" then popup:Toggle({ Name = "Hide scope glass", Flag = "local_gun_noglass", Default = true, Tooltip = "Makes sight lenses fully clear; they are never recoloured either way" }) end
            end
            chams("Arms", "arm", "First-person skin parts of your arms (SkinTone)", Color3.fromRGB(255, 120, 160))
            chams("Gloves", "glove", "First-person arm parts that are neither sleeve nor skin: gloves and accessories", Color3.fromRGB(120, 200, 255))
            chams("Sleeves", "cloth", "First-person sleeves", Color3.fromRGB(170, 120, 255))
            chams("Gun", "gun", "The weapon in your hands: every part of the viewmodel weapon", Color3.fromRGB(120, 255, 170))
            do
                local Shade = Page:Section({ Name = "Shader Chams", Column = 1 })
                local function layer(label, cat, tooltip, style, a, b)
                    local base = "local_" .. cat .. "_sh"
                    local popup = Shade:Toggle({ Name = label, Flag = base, Tooltip = tooltip }):Settings(label, 240)
                    popup:Dropdown({ Name = "Style", Flag = base .. "_style", Items = Local.Shader.STYLES, Default = style })
                    pickColor(popup, "Colour", base .. "_a", a)
                    pickColor(popup, "Colour 2", base .. "_b", b)
                    popup:Slider({ Name = "Speed", Flag = base .. "_speed", Min = 0, Max = 5, Default = 1, Decimals = 0.05 })
                    popup:Slider({ Name = "Shading", Flag = base .. "_shade", Min = 0, Max = 1, Default = 0.6, Decimals = 0.01, Tooltip = "Fake lighting from the silhouette's edges; Bevel always uses full shading" })
                    popup:Slider({ Name = "Glow", Flag = base .. "_glow", Min = 0, Max = 24, Default = 8, Decimals = 1, Suffix = " px", Tooltip = "Halo outside the silhouette in Colour; 0 turns it off" })
                    if cat == "gun" then popup:Toggle({ Name = "Hide while aiming", Flag = "local_gun_sh_aim", Default = true, Tooltip = "The mask would also cover the scope lens" }) end
                end
                layer("Gun shader", "gun", "Screen-space shader on the weapon in your hands (Potassium only)", "Hologram", Color3.fromRGB(120, 255, 170), Color3.fromRGB(40, 140, 255))
                layer("Arm shader", "arm", "Screen-space shader on your first-person arms, gloves and sleeves (Potassium only)", "Energy", Color3.fromRGB(255, 120, 160), Color3.fromRGB(255, 220, 120))
                Shade:Slider({ Name = "Key tolerance", Flag = "local_sh_tol", Min = 0.02, Max = 0.4, Default = 0.08, Decimals = 0.01, Tooltip = "Raise it if colour correction or bloom leaves bare magenta or green pixels on the viewmodel; lower it if other things on screen get painted" })
                Shade:Toggle({ Name = "Classic fallback", Flag = "local_sh_fallback", Default = true, Tooltip = "Without shader support, an enabled shader layer uses ForceField chams in its first colour instead" })
            end

            local Remove = Page:Section({ Name = "Remove", Column = 2 })
            Remove:Toggle({ Name = "Left arm", Flag = "local_rm_larm", Tooltip = "Hides the left arm's skin; sleeve and glove stay" })
            Remove:Toggle({ Name = "Right arm", Flag = "local_rm_rarm", Tooltip = "Hides the right arm's skin; sleeve and glove stay" })
            Remove:Toggle({ Name = "Left sleeve", Flag = "local_rm_lsleeve" })
            Remove:Toggle({ Name = "Right sleeve", Flag = "local_rm_rsleeve" })
            Remove:Toggle({ Name = "Gloves", Flag = "local_rm_gloves", Tooltip = "Both hands' gloves and accessories" })
            Remove:Toggle({ Name = "Gun", Flag = "local_rm_gun", Tooltip = "Hides the viewmodel weapon" })
            Remove:Toggle({ Name = "Scope glass", Flag = "local_noglass", Tooltip = "Hides sight lenses and glass on the weapon in your hands, with or without gun chams; reticles stay visible" })
            Remove:Toggle({ Name = "Scope interior", Flag = "local_noaperture", Tooltip = "Hides the dark eyepiece shadow some magnified scopes draw over the lens (ACOG, C79, VCOG style); the reticle stays" })

            local Changer = Page:Section({ Name = "Offset", Column = 2 })
            local Offset = Changer:Toggle({ Name = "Enabled", Flag = "local_vm", Tooltip = "Moves and tilts the weapon and arms after the game positions them; bullets and your aim are not affected" }):Settings("Viewmodel offset", 230)
            Offset:Slider({ Name = "X (right)", Flag = "local_vm_x", Min = -2, Max = 2, Default = 0, Decimals = 0.01, Suffix = " studs" })
            Offset:Slider({ Name = "Y (up)", Flag = "local_vm_y", Min = -2, Max = 2, Default = 0, Decimals = 0.01, Suffix = " studs" })
            Offset:Slider({ Name = "Z (forward)", Flag = "local_vm_z", Min = -2, Max = 2, Default = 0, Decimals = 0.01, Suffix = " studs" })
            Offset:Slider({ Name = "Pitch", Flag = "local_vm_pitch", Min = -180, Max = 180, Default = 0, Decimals = 1, Suffix = " deg" })
            Offset:Slider({ Name = "Yaw", Flag = "local_vm_yaw", Min = -180, Max = 180, Default = 0, Decimals = 1, Suffix = " deg" })
            Offset:Slider({ Name = "Roll", Flag = "local_vm_roll", Min = -180, Max = 180, Default = 0, Decimals = 1, Suffix = " deg" })
            Changer:Depends({ { "local_vm", true } }, function(box)
                box:Toggle({ Name = "Fade out while aiming", Flag = "local_vm_aim", Tooltip = "The offset shrinks to nothing as you aim down sights" })
            end)
        else
            local Cross = Page:Section({ Name = "Crosshair", Column = 1 })
            local Ch = Cross:Toggle({ Name = "Enabled", Flag = "cross_on" }):Colorpicker({ Name = "Crosshair", Flag = "cross_color", Default = Color3.fromRGB(120, 255, 170), Alpha = 0 }):Settings("Crosshair", 230)
            Ch:Toggle({ Name = "Attach to barrel", Flag = "cross_barrel", Tooltip = "Draws the crosshair at the weapon barrel instead of the screen centre" })
            Ch:Dropdown({ Name = "Attach point", Flag = "cross_barrel_pt", Items = { "Aim hit", "Muzzle" }, Default = "Aim hit", Tooltip = "Aim hit is where the barrel is pointing; Muzzle is the barrel tip" })
            Cross:Toggle({ Name = "Hide game crosshair", Flag = "cross_hide_game", Tooltip = "Hides Phantom Forces' own hipfire crosshair while the custom crosshair is on; it comes back when either is turned off" })
            Cross:Toggle({ Name = "Outline", Flag = "cross_outline", Default = true })
            Cross:Toggle({ Name = "Centre dot", Flag = "cross_dot" })
            Cross:Toggle({ Name = "T style", Flag = "cross_t", Tooltip = "Leaves out the top arm" })

            local Motion = Page:Section({ Name = "Motion", Column = 1 })
            local Spin = Motion:Toggle({ Name = "Spin", Flag = "cross_spin" }):Settings("Spin", 200)
            Spin:Slider({ Name = "Spin speed", Flag = "cross_spin_speed", Min = -360, Max = 360, Default = 90, Decimals = 1, Suffix = " deg/s" })
            local Pulse = Motion:Toggle({ Name = "Pulse gap", Flag = "cross_pulse" }):Settings("Pulse gap", 230)
            Pulse:Slider({ Name = "Pulse range", Flag = "cross_pulse_range", Min = 0, Max = 30, Default = 8, Decimals = 1, Suffix = " px" })
            Pulse:Slider({ Name = "Pulse speed", Flag = "cross_pulse_speed", Min = 0.2, Max = 10, Default = 3, Decimals = 0.1 })

            local Shape = Page:Section({ Name = "Shape", Column = 2 })
            Shape:Slider({ Name = "Length", Flag = "cross_len", Min = 1, Max = 40, Default = 8, Decimals = 1, Suffix = " px" })
            Shape:Slider({ Name = "Thickness", Flag = "cross_thick", Min = 1, Max = 6, Default = 2, Decimals = 1, Suffix = " px" })
            Shape:Slider({ Name = "Gap", Flag = "cross_gap", Min = 0, Max = 30, Default = 5, Decimals = 1, Suffix = " px" })
        end
    end)
end

do
    local function pickColor(popup, label, flagName, default, alpha)
        popup:Label({ Name = label }):Colorpicker({ Name = label, Flag = flagName, Default = default, Alpha = alpha or 0 })
    end

    local function buildTeam(sub, prefix, label, tint, hidden, shared)
        local function key(name) return prefix .. name end
        local Main = sub:Section({ Name = "Player ESP", Column = 1 })
        local Models = sub:Section({ Name = "Colored Models", Column = 2 })
        local Marks = sub:Section({ Name = "Indicators", Column = 2 })
        local On = Main:Toggle({ Name = "Enabled", Flag = key("on"), Tooltip = "Master switch for " .. string.lower(label) .. " ESP" }):Settings("Range", 230)
        On:Slider({ Name = "Max distance", Flag = key("dist"), Min = 50, Max = 3000, Default = 1500, Decimals = 1, Suffix = " studs", Tooltip = "Players further away are not drawn" })

        local Box = Main:Toggle({ Name = "Boxes", Flag = key("box") }):Colorpicker({ Name = "Box", Flag = key("box_color"), Default = tint, Alpha = 0 }):Settings("Boxes", 230)
        Box:Toggle({ Name = "Filled", Flag = key("fill") }):Colorpicker({ Name = "Fill", Flag = key("fill_color"), Default = tint, Alpha = 0.85 })
        if shared then
            Box:Dropdown({ Name = "Box style", Flag = "esp_box_style", Items = { "Corners", "Full" }, Default = "Corners" })
            Box:Dropdown({ Name = "Box mode", Flag = "esp_box_mode", Items = { "Static", "Dynamic" }, Default = "Static", Tooltip = "Static is a fixed size box; Dynamic wraps the body parts" })
            Box:Toggle({ Name = "Gradient fill", Flag = "esp_fill_gradient", Default = true, Tooltip = "Blends the fill into the second colour toward the feet" })
            pickColor(Box, "Fill end", "esp_fill_color2", Color3.fromRGB(20, 20, 20))
            Box:Toggle({ Name = "Outlines", Flag = "esp_outline", Default = true, Tooltip = "Dark outline on the box, dot and arrows" })
        end

        local Name = Main:Toggle({ Name = "Names", Flag = key("name") }):Colorpicker({ Name = "Name", Flag = key("name_color"), Default = WHITE, Alpha = 0 })
        if shared then
            Name = Name:Settings("Names", 230)
            Name:Dropdown({ Name = "Font", Flag = "esp_font", Items = { "Plex", "UI", "System", "Monospace" }, Default = "Plex" })
            Name:Slider({ Name = "Size", Flag = "esp_text", Min = 10, Max = 20, Default = 13, Decimals = 1, Suffix = " px" })
            Name:Dropdown({ Name = "Text case", Flag = "esp_case", Items = { "Normal", "lower", "UPPER" }, Default = "Normal" })
        end

        local Hp = Main:Toggle({ Name = "Health", Flag = key("hp") }):Colorpicker({ Name = "Low health", Flag = key("hp_low"), Default = Color3.fromRGB(255, 60, 60), Alpha = 0 }):Colorpicker({ Name = "Full health", Flag = key("hp_full"), Default = Color3.fromRGB(80, 255, 120), Alpha = 0 }):Settings("Health", 230)
        Hp:Toggle({ Name = "Health number", Flag = key("hp_num") }):Colorpicker({ Name = "Number", Flag = key("hp_num_color"), Default = WHITE, Alpha = 0 })
        if shared then
            Hp:Dropdown({ Name = "Health bar side", Flag = "esp_hp_side", Items = { "Left", "Right" }, Default = "Left" })
            Hp:Toggle({ Name = "Smooth health bar", Flag = "esp_hp_smooth", Default = true })
            pickColor(Hp, "Mid health", "esp_hp_mid", Color3.fromRGB(255, 210, 60))
        end

        Main:Toggle({ Name = "Distance", Flag = key("show_dist") }):Colorpicker({ Name = "Distance", Flag = key("show_dist_color"), Default = Color3.fromRGB(190, 190, 205), Alpha = 0 })
        local Weapon = Main:Toggle({ Name = "Weapon", Flag = key("weapon") }):Colorpicker({ Name = "Weapon", Flag = key("weapon_color"), Default = Color3.fromRGB(205, 205, 215), Alpha = 0 })
        if shared then Weapon:Settings("Weapon", 200):Dropdown({ Name = "Weapon display", Flag = "esp_weapon_display", Items = { "Text", "Icon", "Both" }, Default = "Text", Tooltip = "Icon draws the weapon's silhouette (downloaded on first use) and falls back to text until it loads" }) end
        if shared then
            Main:Toggle({ Name = "Colour by visibility", Flag = "esp_vis", Tooltip = "Box, skeleton, snapline, dot, view line and arrows switch between these two colours by line of sight" }):Colorpicker({ Name = "Visible", Flag = "esp_vis_color", Default = Color3.fromRGB(80, 255, 120), Alpha = 0 }):Colorpicker({ Name = "Behind walls", Flag = "esp_occ_color", Default = Color3.fromRGB(255, 80, 80), Alpha = 0 })
        end

        local Cham = Models:Toggle({ Name = "Chams", Flag = key("chams"), Tooltip = "Adornment chams on each body part" }):Colorpicker({ Name = "Visible", Flag = key("cham_vis"), Default = tint, Alpha = 0.5 }):Colorpicker({ Name = "Behind walls", Flag = key("cham_hid"), Default = hidden, Alpha = 0.5 })
        if shared then
            Cham = Cham:Settings("Chams", 230)
            Cham:Dropdown({ Name = "Mode", Flag = "cham_mode", Items = { "Through walls", "Visible only" }, Default = "Through walls", Tooltip = "Through walls switches between the two colours by line of sight" })
            Cham:Slider({ Name = "Thickness", Flag = "cham_grow", Min = 0, Max = 1, Default = 0.1, Decimals = 0.01, Suffix = " studs" })
            Cham:Toggle({ Name = "Glow", Flag = "cham_glow", Tooltip = "Draws the visible layer on top, brighter and more opaque, so bloom picks it up" })
            Cham:Depends({ { "cham_glow", true } }, function(box)
                box:Slider({ Name = "Glow strength", Flag = "cham_glow_size", Min = 1, Max = 2.5, Default = 1.75, Decimals = 0.01 })
            end)
            Cham:Toggle({ Name = "Bloom", Flag = "cham_bloom", Default = true, Tooltip = "Drives a bloom effect while the glow is on; the World bloom settings win if that is enabled" })
            Cham:Depends({ { "cham_bloom", true } }, function(box)
                box:Slider({ Name = "Bloom intensity", Flag = "cham_bloom_i", Min = 0, Max = 3, Default = 0.4, Decimals = 0.01 })
                box:Slider({ Name = "Bloom size", Flag = "cham_bloom_s", Min = 0, Max = 56, Default = 24, Decimals = 0.1 })
                box:Slider({ Name = "Bloom threshold", Flag = "cham_bloom_t", Min = 0, Max = 2, Default = 0.95, Decimals = 0.01 })
            end)
            Cham:Slider({ Name = "Head size", Flag = "cham_head_size", Min = 0.8, Max = 1.6, Default = 1.15, Decimals = 0.01 })
            Cham:Toggle({ Name = "Round head", Flag = "cham_round_head", Default = true })
            Cham:Toggle({ Name = "Remove armor/gear", Flag = "chams_remove_gear", Default = true, Tooltip = "Hides helmets, armor and other cosmetics on players with chams so the body is covered cleanly; restored when chams stop" })
        end
        do
            local Hl = Models:Toggle({ Name = "Highlight chams", Flag = key("hl"), Tooltip = "Roblox Highlight on the whole model, gear and gun included. Works with or without the adornment chams above" })
                :Colorpicker({ Name = "Fill", Flag = key("hl_fill"), Default = tint, Alpha = 0.5 })
                :Colorpicker({ Name = "Outline", Flag = key("hl_line"), Default = WHITE, Alpha = 0 })
                :Settings("Highlight chams", 230)
            Hl:Toggle({ Name = "Colour by line of sight", Flag = key("hl_sight"), Tooltip = "Players behind walls use the colours below, from the shared visibility check" })
            Hl:Depends({ { key("hl_sight"), true } }, function(box)
                pickColor(box, "Fill behind walls", key("hl_hid_fill"), hidden, 0.5)
                pickColor(box, "Outline behind walls", key("hl_hid_line"), WHITE)
            end)
            if shared then
                Hl:Dropdown({ Name = "Depth", Flag = "hl_depth", Items = { "Always on top", "Occluded" }, Default = "Always on top", Tooltip = "Occluded only draws the parts you can see" })
                Hl:Slider({ Name = "Player cap", Flag = "hl_cap", Min = 1, Max = 28, Default = 20, Decimals = 1, Tooltip = "Most players highlighted at once, nearest first. Roblox draws about 31 Highlights; dropped guns and viewmodel shader chams use some" })
                Hl:Toggle({ Name = "Enemies first", Flag = "hl_enemy_first", Default = true, Tooltip = "Enemies get highlights before teammates when the cap is reached" })
            end
        end
        local Skel = Models:Toggle({ Name = "Skeleton", Flag = key("skeleton") }):Colorpicker({ Name = "Skeleton", Flag = key("skeleton_color"), Default = WHITE, Alpha = 0 })
        if shared then
            Skel = Skel:Settings("Skeleton", 200)
            Skel:Slider({ Name = "Skeleton thickness", Flag = "esp_skel_thick", Min = 1, Max = 4, Default = 1, Decimals = 0.1, Suffix = " px" })
            Skel:Toggle({ Name = "Outline", Flag = "esp_skeleton_outline", Default = true, Tooltip = "Thin dark line under the bones" })
            Skel:Toggle({ Name = "Joint dots", Flag = "esp_skeleton_joints", Tooltip = "Dots at the shoulders, elbows, hands, hips, knees and feet" })
        end
        Models:Toggle({ Name = "Head dot", Flag = key("dot") }):Colorpicker({ Name = "Head dot", Flag = key("dot_color"), Default = tint, Alpha = 0 })

        local Trace = Marks:Toggle({ Name = "Snaplines", Flag = key("tracer"), Tooltip = "Line from the screen to the player's feet" }):Colorpicker({ Name = "Snapline", Flag = key("tracer_color"), Default = tint, Alpha = 0 })
        if shared then
            Trace = Trace:Settings("Snaplines", 200)
            Trace:Dropdown({ Name = "Snapline origin", Flag = "esp_tracer_origin", Items = { "Bottom", "Center", "Top", "Mouse" }, Default = "Bottom" })
            Trace:Slider({ Name = "Snapline thickness", Flag = "esp_tracer_thick", Min = 1, Max = 4, Default = 1, Decimals = 0.1, Suffix = " px" })
        end
        local View = Marks:Toggle({ Name = "View direction", Flag = key("view"), Tooltip = "Where the player is looking, drawn from the head" }):Colorpicker({ Name = "View", Flag = key("view_color"), Default = Color3.fromRGB(255, 220, 60), Alpha = 0 })
        if shared then View:Settings("View direction", 200):Slider({ Name = "View line length", Flag = "esp_view_len", Min = 2, Max = 30, Default = 8, Decimals = 0.1, Suffix = " studs" }) end
        local Arrow = Marks:Toggle({ Name = "Arrows", Flag = key("oov"), Tooltip = "Arrows pointing at players you cannot see on screen" }):Colorpicker({ Name = "Arrow", Flag = key("oov_color"), Default = tint, Alpha = 0 })
        if shared then
            Arrow = Arrow:Settings("Arrows", 230)
            Arrow:Slider({ Name = "Arrow size", Flag = "oov_size", Min = 8, Max = 32, Default = 14, Decimals = 1, Suffix = " px" })
            Arrow:Slider({ Name = "Arrow distance", Flag = "oov_radius", Min = 5, Max = 100, Default = 40, Decimals = 1, Suffix = "%", Tooltip = "Distance from the screen centre; 100 is the edge" })
        end
    end

    Pages.Visuals.ESP:Build(function(sub, Page)
        if sub == "Enemies" then
            buildTeam(Page, "esp_enemy_", "Enemy", Color3.fromRGB(255, 70, 90), Color3.fromRGB(170, 60, 255), true)
        elseif sub == "Teammates" then
            buildTeam(Page, "esp_team_", "Teammate", Color3.fromRGB(90, 220, 130), Color3.fromRGB(60, 150, 255))
        else
            local Nades = Page:Section({ Name = "Grenades", Column = 1 })
            local Warn = Nades:Toggle({ Name = "Grenade warning", Flag = "nade_on", Tooltip = "Tracks enemy grenades and your own from the game's throw event" }):Settings("Grenade warning", 230)
            Nades:Depends({ { "nade_on", true } }, function(box)
                box:Toggle({ Name = "Enemy grenades", Flag = "nade_enemy", Default = true }):Colorpicker({ Name = "Enemy", Flag = "nade_enemy_color", Default = Color3.fromRGB(255, 90, 60), Alpha = 0 })
                box:Toggle({ Name = "My grenades", Flag = "nade_own", Default = true }):Colorpicker({ Name = "Mine", Flag = "nade_own_color", Default = Color3.fromRGB(120, 255, 170), Alpha = 0 })
            end)
            pickColor(Warn, "Blast ring", "nade_ring_color", Color3.fromRGB(255, 220, 60))
            pickColor(Warn, "Blast ring (lethal)", "nade_ring_lethal_color", Color3.fromRGB(255, 60, 60))
            Warn:Toggle({ Name = "Fuse timer", Flag = "nade_timer", Default = true })
            Warn:Toggle({ Name = "Flight path", Flag = "nade_path", Default = true, Tooltip = "The path from the server's replicated grenade nodes, up to the blast" })
            Warn:Slider({ Name = "Max distance", Flag = "nade_dist", Min = 50, Max = 1500, Default = 400, Decimals = 1, Suffix = " studs" })
            local Blast = Nades:Toggle({ Name = "Damage estimate", Flag = "nade_dmg", Default = true, Tooltip = "Torso damage to you at the blast point from the grenade's damage graph, 0 behind map cover" }):Colorpicker({ Name = "Safe", Flag = "nade_safe_color", Default = Color3.fromRGB(90, 255, 130), Alpha = 0 }):Colorpicker({ Name = "Danger", Flag = "nade_danger_color", Default = Color3.fromRGB(255, 60, 60), Alpha = 0 }):Settings("Damage estimate", 200)
            Blast:Toggle({ Name = "Blast radius ring", Flag = "nade_ring", Default = true, Tooltip = "Ground ring at the damage range of the grenade" })
            local Pred = Nades:Toggle({ Name = "Predict throw", Flag = "nade_predict", Tooltip = "While the pin is pulled, draws the predicted path, landing and fuse left" }):Colorpicker({ Name = "Path", Flag = "nade_predict_color", Default = Color3.fromRGB(120, 200, 255), Alpha = 0 }):Settings("Throw predictor", 200)
            Pred:Toggle({ Name = "Show before pin pull", Flag = "nade_predict_pre", Tooltip = "Dimmer preview while the pin is still in" })
            Pred:Toggle({ Name = "Bounce markers", Flag = "nade_predict_bounce", Default = true })

            local Drops = Page:Section({ Name = "Dropped Items", Column = 2 })
            local Item = Drops:Toggle({ Name = "Enabled", Flag = "item_drops" }):Colorpicker({ Name = "Weapons", Flag = "item_drops_color", Default = Color3.fromRGB(255, 190, 60), Alpha = 0 }):Settings("Dropped items", 230)
            Drops:Dropdown({ Name = "Display", Flag = "item_drops_display", Items = { "Text", "Icon", "Both" }, Default = "Text", Tooltip = "Icon draws the weapon silhouette, with the distance under it" })
            Item:Slider({ Name = "Max distance", Flag = "item_dist", Min = 20, Max = 1500, Default = 300, Decimals = 1, Suffix = " studs" })
        end
    end)
end

do
    local function pickColor(popup, label, flagName, default, alpha)
        popup:Label({ Name = label }):Colorpicker({ Name = label, Flag = flagName, Default = default, Alpha = alpha or 0 })
    end

    Pages.World.Environment:Build(function(sub, Page)
        if sub == "Lighting" then
            local Light = Page:Section({ Name = "Lighting", Column = 1 })
            local Time = Light:Toggle({ Name = "Time of day", Flag = "world_time" }):Settings("Time of day", 230)
            Time:Slider({ Name = "Clock time", Flag = "world_time_v", Min = 0, Max = 24, Default = 14, Decimals = 0.1, Suffix = " h" })
            Time:Toggle({ Name = "Day / night cycle", Flag = "world_cycle", Tooltip = "Runs the clock continuously from the current time" })
            Time:Slider({ Name = "Cycle speed", Flag = "world_cycle_speed", Min = 0.05, Max = 6, Default = 0.5, Decimals = 0.05, Suffix = " h/s" })
            Light:Toggle({ Name = "Sun latitude", Flag = "world_lat", Tooltip = "Tilts the sun's path across the sky" }):Settings("Sun latitude", 230):Slider({ Name = "Latitude", Flag = "world_lat_v", Min = -80, Max = 80, Default = 20, Decimals = 1, Suffix = " deg" })
            Light:Toggle({ Name = "Brightness", Flag = "world_bright" }):Settings("Brightness", 230):Slider({ Name = "Brightness value", Flag = "world_bright_v", Min = 0, Max = 10, Default = 2, Decimals = 0.1 })
            Light:Toggle({ Name = "Exposure", Flag = "world_exposure" }):Settings("Exposure", 230):Slider({ Name = "Exposure value", Flag = "world_exposure_v", Min = -3, Max = 3, Default = 0, Decimals = 0.1 })
            Light:Toggle({ Name = "Ambient", Flag = "world_ambient" }):Colorpicker({ Name = "Indoor", Flag = "world_ambient_in", Default = Color3.fromRGB(150, 150, 170), Alpha = 0 }):Colorpicker({ Name = "Outdoor", Flag = "world_ambient_out", Default = Color3.fromRGB(170, 170, 190), Alpha = 0 })
            Light:Toggle({ Name = "Colour shift", Flag = "world_shift", Tooltip = "Tints the light that hits surfaces facing the sky (top) and the ground (bottom)" }):Colorpicker({ Name = "Top", Flag = "world_shift_top", Default = Color3.fromRGB(255, 170, 90), Alpha = 0 }):Colorpicker({ Name = "Bottom", Flag = "world_shift_bottom", Default = Color3.fromRGB(60, 80, 140), Alpha = 0 })
            local EnvLight = Light:Toggle({ Name = "Environment light", Flag = "world_env" }):Settings("Environment light", 230)
            EnvLight:Slider({ Name = "Diffuse", Flag = "world_env_diffuse", Min = 0, Max = 1, Default = 1, Decimals = 0.01 })
            EnvLight:Slider({ Name = "Specular", Flag = "world_env_specular", Min = 0, Max = 1, Default = 1, Decimals = 0.01 })

            local MapLight = Page:Section({ Name = "Map Lighting", Column = 2 })
            local MapShadow = MapLight:Toggle({ Name = "Map shadows", Flag = "world_map_shadow", Tooltip = "Global shadows and how soft they are; No shadows / Full bright still win" }):Settings("Map shadows", 230)
            MapShadow:Toggle({ Name = "Shadows enabled", Flag = "world_map_shadow_on", Default = true })
            MapShadow:Slider({ Name = "Shadow softness", Flag = "world_map_soft", Min = 0, Max = 1, Default = 0.2, Decimals = 0.01 })
            local MapSurf = MapLight:Toggle({ Name = "Map surfaces", Flag = "world_map", Tooltip = "Recolours and restyles the map's parts; collision and sizes are never touched" }):Settings("Map surfaces", 240)
            MapSurf:Toggle({ Name = "Colour tint", Flag = "world_map_tint_on" })
            pickColor(MapSurf, "Tint", "world_map_tint", Color3.fromRGB(120, 170, 255))
            MapSurf:Slider({ Name = "Tint strength", Flag = "world_map_tint_k", Min = 0, Max = 1, Default = 0.5, Decimals = 0.01 })
            MapSurf:Dropdown({ Name = "Material", Flag = "world_map_mat", Items = { "Default", "SmoothPlastic", "Plastic", "Metal", "Neon", "Glass", "ForceField" }, Default = "Default" })
            MapSurf:Toggle({ Name = "Neon map", Flag = "world_map_neon", Tooltip = "Neon material with the tint (at least 60% strength)" })
            MapSurf:Toggle({ Name = "Transparency", Flag = "world_map_trans_on", Tooltip = "Only affects solid parts; walls still block shots and movement" })
            MapSurf:Slider({ Name = "Map transparency", Flag = "world_map_trans", Min = 0, Max = 0.9, Default = 0.3, Decimals = 0.01 })
            MapSurf:Toggle({ Name = "Reflectance", Flag = "world_map_refl_on" })
            MapSurf:Slider({ Name = "Map reflectance", Flag = "world_map_refl", Min = 0, Max = 1, Default = 0.3, Decimals = 0.01 })
            local MapLamps = MapLight:Toggle({ Name = "Map lights", Flag = "world_lights", Tooltip = "Scales the map's own point, spot and surface lights; originals come back when off" }):Settings("Map lights", 240)
            MapLamps:Slider({ Name = "Brightness", Flag = "world_lights_bright", Min = 0, Max = 2, Default = 1, Decimals = 0.01, Suffix = "x" })
            MapLamps:Slider({ Name = "Range", Flag = "world_lights_range", Min = 0, Max = 2, Default = 1, Decimals = 0.01, Suffix = "x" })
            MapLamps:Slider({ Name = "Spot angle", Flag = "world_lights_angle", Min = 0.1, Max = 1.5, Default = 1, Decimals = 0.01, Suffix = "x" })
            MapLamps:Toggle({ Name = "Light colour", Flag = "world_lights_tint_on" })
            pickColor(MapLamps, "Colour", "world_lights_tint", Color3.fromRGB(255, 170, 90))
            MapLamps:Slider({ Name = "Colour strength", Flag = "world_lights_tint_k", Min = 0, Max = 1, Default = 0.5, Decimals = 0.01 })
            MapLamps:Toggle({ Name = "No light shadows", Flag = "world_lights_noshadow" })
            MapLamps:Toggle({ Name = "Disable lights", Flag = "world_lights_off" })

            local Quick = Page:Section({ Name = "Overrides", Column = 2 })
            Quick:Toggle({ Name = "Full bright", Flag = "world_fullbright", Tooltip = "Overrides lighting values while on" })
            Quick:Toggle({ Name = "No shadows", Flag = "world_noshadow" })
            Quick:Toggle({ Name = "No fog", Flag = "world_nofog" })
            Quick:Toggle({ Name = "Remove sky", Flag = "world_nosky" })
        elseif sub == "Fog & Atmosphere" then
            local Atmo = Page:Section({ Name = "Fog & Atmosphere", Column = 1 })
            local Fog = Atmo:Toggle({ Name = "Custom fog", Flag = "world_fog" }):Colorpicker({ Name = "Fog", Flag = "world_fog_color", Default = Color3.fromRGB(180, 190, 210), Alpha = 0 }):Settings("Custom fog", 230)
            Fog:Slider({ Name = "Fog start", Flag = "world_fog_start", Min = 0, Max = 2000, Default = 0, Decimals = 1, Suffix = " studs" })
            Fog:Slider({ Name = "Fog end", Flag = "world_fog_end", Min = 10, Max = 5000, Default = 1500, Decimals = 1, Suffix = " studs" })
            local FogGrad = Atmo:Toggle({ Name = "Fog gradient", Flag = "world_fog_grad", Tooltip = "Fades the fog colour between the fog colour above and this one" }):Colorpicker({ Name = "Second fog", Flag = "world_fog_color2", Default = Color3.fromRGB(120, 70, 190), Alpha = 0 }):Settings("Fog gradient", 230)
            FogGrad:Slider({ Name = "Gradient speed", Flag = "world_fog_grad_speed", Min = 0.1, Max = 6, Default = 1, Decimals = 0.1 })
            local Atmos = Atmo:Toggle({ Name = "Atmosphere", Flag = "world_atmos" }):Settings("Atmosphere", 230)
            pickColor(Atmos, "Colour", "world_atmos_color", Color3.fromRGB(199, 199, 199))
            pickColor(Atmos, "Decay", "world_atmos_decay", Color3.fromRGB(106, 112, 125))
            Atmos:Slider({ Name = "Density", Flag = "world_atmos_density", Min = 0, Max = 1, Default = 0.3, Decimals = 0.01 })
            Atmos:Slider({ Name = "Glare", Flag = "world_atmos_glare", Min = 0, Max = 10, Default = 0, Decimals = 0.01 })
            Atmos:Slider({ Name = "Haze", Flag = "world_atmos_haze", Min = 0, Max = 10, Default = 0, Decimals = 0.01 })
            Atmos:Toggle({ Name = "Override offset", Flag = "world_atmos_offset_on", Tooltip = "Off keeps the map's own offset" })
            Atmos:Slider({ Name = "Offset", Flag = "world_atmos_offset", Min = 0, Max = 1, Default = 0, Decimals = 0.01 })
            local Rb = Atmo:Toggle({ Name = "Colour cycle", Flag = "world_rainbow", Tooltip = "Cycles the chosen colours through the rainbow" }):Settings("Colour cycle", 230)
            Rb:Dropdown({ Name = "Applies to", Flag = "world_rainbow_targets", Items = { "Ambient", "Fog", "Colour shift", "Atmosphere" }, Multi = true, Default = { "Ambient" } })
            Rb:Slider({ Name = "Speed", Flag = "world_rainbow_speed", Min = 0.01, Max = 1, Default = 0.1, Decimals = 0.01 })
            Rb:Slider({ Name = "Saturation", Flag = "world_rainbow_sat", Min = 0, Max = 1, Default = 0.7, Decimals = 0.01 })

            local Preset = Page:Section({ Name = "Presets", Column = 2 })
            Preset:Dropdown({ Name = "Atmosphere", Flag = "world_atmos_preset", Items = ATMOS_ORDER, Default = ATMOS_ORDER[1], Tooltip = "Apply copies the preset into the Atmosphere settings and turns it on" })
            Preset:Button({ Name = "Apply atmosphere", Callback = function() Util.guard("atmos-preset", World.atmosPreset) end })
            Preset:Toggle({ Name = "Mood", Flag = "world_sky", Tooltip = "Sets the time of day and atmosphere colours together" }):Settings("Mood preset", 200):Dropdown({ Name = "Preset", Flag = "world_sky_preset", Items = { "Night", "Sunset", "Overcast", "Dusk" }, Default = "Night" })
        else
            local Wx = Page:Section({ Name = "Weather", Column = 1 })
            Wx:Toggle({ Name = "Enabled", Flag = "world_weather", Tooltip = "Particles follow you in map-anchored cells and only fall where the sky is open above; Cover whole map replaces that with cells over the whole map" })
            Wx:Depends({ { "world_weather", true } }, function(box)
                box:Dropdown({ Name = "Type", Flag = "world_weather_preset", Items = WEATHER_NAMES, Default = "Snow" })
                box:Slider({ Name = "Density", Flag = "world_weather_amount", Min = 0.1, Max = 3, Default = 1, Decimals = 0.05 })
                box:Slider({ Name = "Speed", Flag = "world_weather_speed", Min = 0.2, Max = 3, Default = 1, Decimals = 0.05 })
                box:Slider({ Name = "Particle size", Flag = "world_weather_size", Min = 0.3, Max = 3, Default = 1, Decimals = 0.05 })
                box:Toggle({ Name = "Custom colour", Flag = "world_weather_custom", Tooltip = "Overrides the colour each weather type comes with" }):Colorpicker({ Name = "Weather", Flag = "world_weather_color", Default = WHITE })
            end)

            local Cover = Page:Section({ Name = "Coverage", Column = 2 })
            local mapGear = Cover:Toggle({ Name = "Cover whole map", Flag = "world_weather_map", Tooltip = "Weather over the whole map only; the cells that follow you are switched off and come back when this is off. Cells grow so the count stays under the cap" }):Settings("Whole map", 200)
            mapGear:Slider({ Name = "Max cells", Flag = "world_weather_map_cap", Min = 16, Max = 400, Default = 100, Decimals = 1, Tooltip = "More cells = finer roof detection but more emitters" })
            mapGear:Slider({ Name = "Clear radius around player", Flag = "world_weather_clear_radius", Min = 0, Max = 150, Default = 40, Decimals = 1, Suffix = " studs", Tooltip = "Cells this close to you stay empty so nothing falls on or above you; 0 = off" })
            Cover:Slider({ Name = "Range", Flag = "world_weather_range", Min = 1, Max = 3, Default = 2, Decimals = 1, Suffix = " cells", Tooltip = "Rings of 28 stud cells around you; unused while Cover whole map is on" })
            Cover:Slider({ Name = "Spawn height", Flag = "world_weather_height", Min = 10, Max = 80, Default = 35, Decimals = 1, Suffix = " studs" })

            local Wind = Page:Section({ Name = "Wind", Column = 2 })
            Wind:Slider({ Name = "Strength", Flag = "world_weather_wind", Min = 0, Max = 30, Default = 4, Decimals = 0.1 })
            Wind:Slider({ Name = "Direction", Flag = "world_weather_wind_dir", Min = 0, Max = 360, Default = 0, Decimals = 1, Suffix = " deg" })
        end
    end)

    Pages.World.Sky:Build(function(sub, Page)
        if sub == "Skybox" then
            local Box = Page:Section({ Name = "Skybox", Column = 1 })
            local Skybox = Box:Toggle({ Name = "Custom skybox", Flag = "world_skybox", Tooltip = "Replaces the sky textures; the original sky comes back when this is off" }):Settings("Custom skybox", 230)
            Box:Depends({ { "world_skybox", true } }, function(sky)
                sky:Dropdown({ Name = "Skybox", Flag = "world_sky_box", Items = SKY_CHOICES, Default = SKY_CHOICES[1], Searchable = true })
            end)
            Skybox:Toggle({ Name = "Rotate skybox", Flag = "world_sky_spin" })
            Skybox:Slider({ Name = "Rotation speed", Flag = "world_sky_spin_speed", Min = -60, Max = 60, Default = 6, Decimals = 0.1, Suffix = " deg/s" })
            local Clouds = Box:Toggle({ Name = "Clouds", Flag = "world_clouds" }):Colorpicker({ Name = "Clouds", Flag = "world_clouds_color", Default = WHITE, Alpha = 0 }):Settings("Clouds", 230)
            Clouds:Slider({ Name = "Cover", Flag = "world_clouds_cover", Min = 0, Max = 1, Default = 0.6, Decimals = 0.01 })
            Clouds:Slider({ Name = "Density", Flag = "world_clouds_density", Min = 0, Max = 1, Default = 0.6, Decimals = 0.01 })
            local Sky = Box:Toggle({ Name = "Sun, moon and stars", Flag = "world_sky_objects" }):Settings("Sun, moon and stars", 230)
            Sky:Slider({ Name = "Stars", Flag = "world_sky_stars", Min = 0, Max = 5000, Default = 3000, Decimals = 1 })
            Sky:Slider({ Name = "Sun size", Flag = "world_sky_sun", Min = 0, Max = 60, Default = 21, Decimals = 1, Suffix = " deg" })
            Sky:Slider({ Name = "Moon size", Flag = "world_sky_moon", Min = 0, Max = 60, Default = 11, Decimals = 1, Suffix = " deg" })
            Sky:Toggle({ Name = "Show sun and moon", Flag = "world_sky_bodies", Default = true })

            local Dyn = Page:Section({ Name = "Dynamic Sky", Column = 2 })
            local DynSet = Dyn:Toggle({ Name = "Enabled", Flag = "world_dsky", Tooltip = "Animated sky layers around the camera on top of any skybox, with slow atmosphere, colour and bloom changes; everything is undone when off" }):Settings("Dynamic sky", 230)
            DynSet:Slider({ Name = "Speed", Flag = "world_dsky_speed", Min = 0.1, Max = 4, Default = 1, Decimals = 0.05 })
            DynSet:Slider({ Name = "Intensity", Flag = "world_dsky_int", Min = 0.1, Max = 2, Default = 1, Decimals = 0.05 })
            DynSet:Slider({ Name = "Star density", Flag = "world_dsky_stars", Min = 0, Max = 3, Default = 1, Decimals = 0.05 })
            DynSet:Slider({ Name = "Shooting stars", Flag = "world_dsky_shoot", Min = 0, Max = 30, Default = 6, Decimals = 1, Suffix = " /min" })
            pickColor(DynSet, "Colour tint", "world_dsky_tint", WHITE)
            Dyn:Dropdown({ Name = "Preset", Flag = "world_dsky_preset", Items = DynSky.names, Default = "Aurora" })
        else
            local Own = Page:Section({ Name = "Custom IDs", Column = 1 })
            Own:Toggle({ Name = "Resolve decal ids", Flag = "world_sky_resolve", Default = true, Tooltip = "Decal ids are not image ids; this looks up the image inside the decal (needs GetObjects)" })
            Own:Input({ Name = "Custom ids (1 or 6)", Flag = "world_sky_custom", Placeholder = "1 or 6 ids: up down front back left right" })
            Own:Input({ Name = "Single image (all faces)", Flag = "world_sky_single", Placeholder = "id, rbxassetid:// or roblox.com link" })

            local Faces = Page:Section({ Name = "Faces", Column = 1 })
            Faces:Input({ Name = "Up", Flag = "world_sky_f_up", Placeholder = "id or link" })
            Faces:Input({ Name = "Down", Flag = "world_sky_f_dn", Placeholder = "id or link" })
            Faces:Input({ Name = "Front", Flag = "world_sky_f_ft", Placeholder = "id or link" })
            Faces:Input({ Name = "Back", Flag = "world_sky_f_bk", Placeholder = "id or link" })
            Faces:Input({ Name = "Left", Flag = "world_sky_f_lf", Placeholder = "id or link" })
            Faces:Input({ Name = "Right", Flag = "world_sky_f_rt", Placeholder = "id or link" })

            local Asset = Page:Section({ Name = "Skybox Asset", Column = 2 })
            Asset:Input({ Name = "Asset ID / store link", Flag = "world_sky_asset", Placeholder = "id or create.roblox.com/store/asset/<id>" })
            Asset:Button({ Name = "Apply", Callback = function() Util.guard("sky-asset", World.applyAsset) end })
            Asset:Toggle({ Name = "Apply model lighting", Flag = "world_sky_asset_light", Tooltip = "Also uses the Atmosphere, Bloom, Colour correction and Sun rays inside the sky model; they are undone when this or the skybox is off" })
            Asset:Button({ Name = "Save", Callback = function() task.spawn(Util.guard, "sky-asset-save", World.saveAsset) end })

            local Saved = Page:Section({ Name = "Saved Skyboxes", Column = 2 })
            Saved:Input({ Name = "Name", Flag = "world_sky_save_name", Placeholder = "name for the current skybox" })
            Saved:Button({ Name = "Save current skybox", Callback = function() Util.guard("sky-save", World.saveSky) end })
            Saved:Dropdown({ Name = "Saved set", Flag = "world_sky_saved_pick", Items = { "None" }, Default = "None" })
            Saved:Button({ Name = "Delete selected", Callback = function() Util.guard("sky-delete", World.deleteSky) end })
            Saved:Input({ Name = "Stored sets", Flag = "world_sky_saved", Placeholder = "name|6 ids; ..." })
        end
    end)

    local Post = Pages.World["Post-processing"]
    do
        local Grading = Post:Section({ Name = "Colour Grading", Column = 1 })
        local gradeOpts = Grading:Toggle({ Name = "Enabled", Flag = "world_grade", Tooltip = "Full-screen HLSL grade on Potassium; elsewhere it falls back to Roblox colour correction or does nothing" }):Settings("Colour grading", 240)
        gradeOpts:Toggle({ Name = "Roblox fallback", Flag = "world_grade_fallback", Default = true, Tooltip = "Without shader support, approximates exposure, contrast, saturation and white balance with a ColorCorrectionEffect" })
        gradeOpts:Toggle({ Name = "Hide while menu is open", Flag = "world_grade_menu", Tooltip = "The shader also grades Roblox GUI, this menu included" })
        Grading:Dropdown({ Name = "Preset", Flag = "world_grade_preset", Items = World.Grade.ORDER, Default = "Cinematic" })
        Grading:Slider({ Name = "Intensity", Flag = "world_grade_amount", Min = 0, Max = 1, Default = 1, Decimals = 0.01 })

        local Tone = Grading:Toggle({ Name = "Tone", Flag = "world_grade_tone", Tooltip = "Offsets on top of the preset; 0 keeps the preset as it is" }):Settings("Tone", 240)
        Tone:Slider({ Name = "Exposure", Flag = "world_grade_exposure", Min = -2, Max = 2, Default = 0, Decimals = 0.05, Suffix = " EV" })
        Tone:Slider({ Name = "Contrast", Flag = "world_grade_contrast", Min = -0.5, Max = 0.5, Default = 0, Decimals = 0.01 })
        Tone:Slider({ Name = "Saturation", Flag = "world_grade_saturation", Min = -1, Max = 1, Default = 0, Decimals = 0.01 })
        Tone:Slider({ Name = "Vibrance", Flag = "world_grade_vibrance", Min = -1, Max = 1, Default = 0, Decimals = 0.01, Tooltip = "Saturation that favours dull colours and spares skin and already vivid ones" })
        Tone:Slider({ Name = "Temperature", Flag = "world_grade_temperature", Min = -1, Max = 1, Default = 0, Decimals = 0.01, Tooltip = "Negative is cooler, positive is warmer" })
        Tone:Slider({ Name = "Tint", Flag = "world_grade_tint", Min = -1, Max = 1, Default = 0, Decimals = 0.01, Tooltip = "Negative is green, positive is magenta" })
        Tone:Slider({ Name = "Filmic curve", Flag = "world_grade_filmic", Min = -1, Max = 1, Default = 0, Decimals = 0.01, Tooltip = "Soft highlight roll-off and S-curve" })

        local Lens = Grading:Toggle({ Name = "Lens", Flag = "world_grade_lens", Tooltip = "Offsets on top of the preset; shader only" }):Settings("Lens", 230)
        Lens:Slider({ Name = "Vignette", Flag = "world_grade_vignette", Min = -1, Max = 1, Default = 0, Decimals = 0.01 })
        Lens:Slider({ Name = "Film grain", Flag = "world_grade_grain", Min = -1, Max = 1, Default = 0, Decimals = 0.01 })
        Lens:Slider({ Name = "Sharpen", Flag = "world_grade_sharpen", Min = -1, Max = 1, Default = 0, Decimals = 0.01 })
        Lens:Slider({ Name = "Chromatic aberration", Flag = "world_grade_chroma", Min = -1, Max = 1, Default = 0, Decimals = 0.01 })

        local Wheels = Grading:Toggle({ Name = "Lift / gamma / gain", Flag = "world_grade_lgg", Tooltip = "Shadows, midtones and highlights; a colour pushes that range towards it, white is neutral. Shader only, except gain" }):Settings("Lift / gamma / gain", 240)
        Wheels:Slider({ Name = "Lift", Flag = "world_grade_lift", Min = -0.2, Max = 0.2, Default = 0, Decimals = 0.005 })
        pickColor(Wheels, "Lift colour", "world_grade_lift_c", WHITE)
        Wheels:Slider({ Name = "Gamma", Flag = "world_grade_gamma", Min = 0.5, Max = 2, Default = 1, Decimals = 0.01 })
        pickColor(Wheels, "Gamma colour", "world_grade_gamma_c", WHITE)
        Wheels:Slider({ Name = "Gain", Flag = "world_grade_gain", Min = 0.5, Max = 1.5, Default = 1, Decimals = 0.01 })
        pickColor(Wheels, "Gain colour", "world_grade_gain_c", WHITE)

        local Split = Grading:Toggle({ Name = "Custom split tone", Flag = "world_grade_split", Tooltip = "Replaces the preset's shadow and highlight colours; shader only" }):Settings("Split tone", 240)
        pickColor(Split, "Shadows", "world_grade_split_sc", Color3.fromRGB(0, 140, 155))
        Split:Slider({ Name = "Shadow strength", Flag = "world_grade_split_s", Min = 0, Max = 1, Default = 0.25, Decimals = 0.01 })
        pickColor(Split, "Highlights", "world_grade_split_hc", Color3.fromRGB(255, 155, 75))
        Split:Slider({ Name = "Highlight strength", Flag = "world_grade_split_h", Min = 0, Max = 1, Default = 0.2, Decimals = 0.01 })
        Split:Slider({ Name = "Balance", Flag = "world_grade_split_bal", Min = -0.5, Max = 0.5, Default = 0, Decimals = 0.01, Tooltip = "Negative gives the shadow colour more of the image" })
    end

    local Effects = Post:Section({ Name = "Effects", Column = 2 })
    local Cc = Effects:Toggle({ Name = "Colour correction", Flag = "world_cc" }):Colorpicker({ Name = "Tint", Flag = "world_cc_tint", Default = WHITE, Alpha = 0 }):Settings("Colour correction", 230)
    Cc:Slider({ Name = "Saturation", Flag = "world_cc_sat", Min = -1, Max = 1, Default = 0, Decimals = 0.01 })
    Cc:Slider({ Name = "Contrast", Flag = "world_cc_con", Min = -1, Max = 1, Default = 0, Decimals = 0.01 })
    Cc:Slider({ Name = "Brightness", Flag = "world_cc_bri", Min = -1, Max = 1, Default = 0, Decimals = 0.01 })
    local Bl = Effects:Toggle({ Name = "Bloom", Flag = "world_bloom" }):Settings("Bloom", 230)
    Bl:Slider({ Name = "Intensity", Flag = "world_bloom_i", Min = 0, Max = 3, Default = 0.4, Decimals = 0.01 })
    Bl:Slider({ Name = "Size", Flag = "world_bloom_s", Min = 0, Max = 56, Default = 24, Decimals = 0.1 })
    Bl:Slider({ Name = "Threshold", Flag = "world_bloom_t", Min = 0, Max = 2, Default = 0.95, Decimals = 0.01 })
    local Rays = Effects:Toggle({ Name = "Sun rays", Flag = "world_rays" }):Settings("Sun rays", 230)
    Rays:Slider({ Name = "Ray intensity", Flag = "world_rays_i", Min = 0, Max = 1, Default = 0.25, Decimals = 0.01 })
    Rays:Slider({ Name = "Ray spread", Flag = "world_rays_s", Min = 0, Max = 1, Default = 1, Decimals = 0.01 })
    local Dof = Effects:Toggle({ Name = "Depth of field", Flag = "world_dof" }):Settings("Depth of field", 230)
    Dof:Slider({ Name = "Focus distance", Flag = "world_dof_focus", Min = 0, Max = 500, Default = 50, Decimals = 1, Suffix = " studs" })
    Dof:Slider({ Name = "In focus radius", Flag = "world_dof_radius", Min = 0, Max = 200, Default = 30, Decimals = 1, Suffix = " studs" })
    Dof:Slider({ Name = "Near blur", Flag = "world_dof_near", Min = 0, Max = 1, Default = 0.5, Decimals = 0.01 })
    Dof:Slider({ Name = "Far blur", Flag = "world_dof_far", Min = 0, Max = 1, Default = 0.5, Decimals = 0.01 })
    Effects:Toggle({ Name = "Screen blur", Flag = "world_blur" }):Settings("Screen blur", 200):Slider({ Name = "Blur size", Flag = "world_blur_size", Min = 0, Max = 56, Default = 8, Decimals = 0.1 })
end

do
    local function pickColor(popup, label, flagName, default, alpha)
        popup:Label({ Name = label }):Colorpicker({ Name = label, Flag = flagName, Default = default, Alpha = alpha or 0 })
    end

    local function hidden(flagName, kind, value, values)
        local option = { Type = kind, Value = value, Values = values, Multi = type(value) == "table" }
        function option:SetValue(new)
            if kind == "Dropdown" then
                local out = {}
                for key, on in pairs(Util.toSet(new)) do
                    if on and table.find(values, key) then out[key] = true end
                end
                self.Value = out
            else
                self.Value = tonumber(new) or self.Value
            end
            if self.Changed then pcall(self.Changed, self.Value) end
        end
        function option:OnChanged(fn) self.Changed = fn end
        Options[flagName] = option
        return option
    end

    Pages.Visuals.Feedback:Build(function(sub, Page)
        if sub == "Hits" then
            local Marker = Page:Section({ Name = "Hit Marker", Column = 1 })
            local MarkerMore = Marker:Toggle({ Name = "Enabled", Flag = "hit_marker", Tooltip = "Drawn at the crosshair whenever the game registers one of your hits" }):Colorpicker({ Name = "Marker", Flag = "hit_marker_color", Default = WHITE, Alpha = 0 }):Colorpicker({ Name = "Headshot", Flag = "hit_marker_head", Default = Color3.fromRGB(255, 70, 70), Alpha = 0 }):Settings("Hit marker", 240)
            Marker:Dropdown({ Name = "Style", Flag = "hit_marker_style", Items = Feedback.styles, Default = "Classic X" })
            Marker:Slider({ Name = "Size", Flag = "hit_marker_size", Min = 4, Max = 24, Default = 9, Decimals = 1, Suffix = " px" })
            Marker:Toggle({ Name = "Kill marker", Flag = "hit_marker_kill", Tooltip = "Bigger marker in its own colour when the hit kills" }):Colorpicker({ Name = "Kill", Flag = "hit_marker_kill_color", Default = Color3.fromRGB(255, 190, 60), Alpha = 0 })
            Marker:Toggle({ Name = "3D at hit position", Flag = "hit_marker_3d", Tooltip = "Draws each marker where the bullet hit the player instead of at the crosshair" })
            Marker:Toggle({ Name = "Hide game marker", Flag = "hit_hide_game" })
            MarkerMore:Dropdown({ Name = "Animation", Flag = "hit_marker_anim", Items = Feedback.anims, Default = "Expand" })
            MarkerMore:Slider({ Name = "Duration", Flag = "hit_marker_time", Min = 0.1, Max = 1.2, Default = 0.4, Decimals = 0.01, Suffix = " s" })
            MarkerMore:Slider({ Name = "Thickness", Flag = "hit_marker_thick", Min = 1, Max = 5, Default = 1, Decimals = 1, Suffix = " px" })
            MarkerMore:Slider({ Name = "Gap", Flag = "hit_marker_gap", Min = 0, Max = 20, Default = 3, Decimals = 1, Suffix = " px" })
            MarkerMore:Toggle({ Name = "Outline", Flag = "hit_marker_outline", Default = true })
            MarkerMore:Toggle({ Name = "Glow", Flag = "hit_marker_glow", Default = true, Tooltip = "Soft wide pass under each stroke" })
            MarkerMore:Toggle({ Name = "Headshot and kill ring", Flag = "hit_marker_ring", Default = true })
            MarkerMore:Depends({ { "hit_marker_kill", true } }, function(box)
                box:Slider({ Name = "Kill marker size", Flag = "hit_marker_kill_size", Min = 1, Max = 3, Default = 1.5, Decimals = 0.05, Suffix = "x" })
            end)
            MarkerMore:Toggle({ Name = "Skull on kill", Flag = "hit_marker_skull", Tooltip = "Replaces the marker with a skull when the hit kills" })

            local Hc = Page:Section({ Name = "Hit Chams", Column = 1 })
            local HcMore = Hc:Toggle({ Name = "Enabled", Flag = "hit_cham_on", Tooltip = "Flashes a local copy of the body you hit, built from adornments. Only your own bullet hits on enemies" }):Colorpicker({ Name = "Hit cham", Flag = "hit_cham_color", Default = Color3.fromRGB(255, 70, 110), Alpha = 0.35 }):Settings("Hit chams", 240)
            Hc:Dropdown({ Name = "Look", Flag = "hit_cham_look", Items = { "Solid", "Glow", "Wireframe" }, Default = "Solid" })
            Hc:Slider({ Name = "Duration", Flag = "hit_cham_time", Min = 0.1, Max = 3, Default = 0.8, Decimals = 0.05, Suffix = " s" })
            Hc:Toggle({ Name = "Hit part only", Flag = "hit_cham_part", Tooltip = "Only the body part the bullet hit instead of the whole body" })
            HcMore:Dropdown({ Name = "Fade style", Flag = "hit_cham_fade", Items = { "Linear", "Pop", "Pulse" }, Default = "Linear" })
            HcMore:Toggle({ Name = "Follow player", Flag = "hit_cham_follow", Tooltip = "Off keeps the pose from the moment of the hit; on moves with the player while it fades" })
            HcMore:Toggle({ Name = "Always on top", Flag = "hit_cham_top", Default = true })
            HcMore:Toggle({ Name = "Outline", Flag = "hit_cham_outline", Tooltip = "A second, slightly larger layer around each part" })
            HcMore:Depends({ { "hit_cham_outline", true } }, function(box)
                pickColor(box, "Outline colour", "hit_cham_outline_color", WHITE, 0.4)
            end)
            HcMore:Slider({ Name = "Max at once", Flag = "hit_cham_max", Min = 1, Max = 12, Default = 12, Decimals = 1, Tooltip = "The oldest cham is removed first" })
            hidden("hit_cham_fx", "Dropdown", {}, HitFx.legacy):OnChanged(function(value)
                if next(value) ~= nil then HitFx.pending = true end
            end)
            hidden("hit_cham_fx_amount", "Slider", 1)

            local Dmg = Page:Section({ Name = "Damage Numbers", Column = 1 })
            local DmgMore = Dmg:Toggle({ Name = "Enabled", Flag = "dmg_on", Tooltip = "Replaces the game's floating numbers; the game's Damage Numbers setting must be on. Colours: head, torso, limbs" }):Colorpicker({ Name = "Head", Flag = "dmg_head", Default = Color3.fromRGB(255, 102, 102) }):Colorpicker({ Name = "Torso", Flag = "dmg_torso", Default = Color3.fromRGB(255, 150, 0) }):Colorpicker({ Name = "Limbs", Flag = "dmg_limb", Default = Color3.fromRGB(255, 255, 0) }):Settings("Damage numbers", 200)
            Dmg:Slider({ Name = "Size", Flag = "dmg_size", Min = 8, Max = 32, Default = 16, Decimals = 1, Suffix = " px" })
            DmgMore:Slider({ Name = "Rise", Flag = "dmg_rise", Min = 10, Max = 150, Default = 60, Decimals = 1, Suffix = " px" })
            DmgMore:Slider({ Name = "Duration", Flag = "dmg_time", Min = 0.4, Max = 3, Default = 1.1, Decimals = 0.01, Suffix = " s" })

            local HitSnd = Page:Section({ Name = "Hit Sound", Column = 2 })
            local HitSndMore = HitSnd:Toggle({ Name = "Enabled", Flag = "hit_snd" }):Settings("Hit sound", 230)
            HitSnd:Dropdown({ Name = "Sound", Flag = "hit_snd_id", Items = HIT_SOUND_ORDER, Default = "Gamesense", Searchable = true })
            HitSnd:Slider({ Name = "Volume", Flag = "hit_snd_vol", Min = 0.1, Max = 5, Default = 1.5, Decimals = 0.01 })
            HitSnd:Toggle({ Name = "Separate headshot sound", Flag = "hit_snd_head" })
            HitSnd:Depends({ { "hit_snd_head", true } }, function(box)
                box:Dropdown({ Name = "Headshot sound", Flag = "hit_snd_head_id", Items = HIT_SOUND_ORDER, Default = "Alt Headshot kill", Searchable = true })
            end)
            HitSnd:Button({ Name = "Preview", Callback = function() Util.guard("hit-preview", Feedback.preview, "hit_snd", "Gamesense") end })
            HitSndMore:Slider({ Name = "Pitch", Flag = "hit_snd_pitch", Min = 0.5, Max = 2, Default = 1, Decimals = 0.01 })
            HitSndMore:Slider({ Name = "Max length", Flag = "hit_snd_max", Min = 0, Max = 3, Default = 0.6, Decimals = 0.05, Suffix = " s", Tooltip = "Stops long sounds (Glass Tink is about 4 s) after this long; 0 plays the whole sound" })
            HitSndMore:Input({ Name = "Custom sound id", Flag = "hit_snd_custom", Placeholder = "id or link, used when Sound is Custom" })

            local HitEffects = Page:Section({ Name = "Hit Effects", Column = 2 })
            local HfMore = HitEffects:Toggle({ Name = "Enabled", Flag = "hit_fx_on", Tooltip = "Local particle effects where your bullets hit enemies, separate from hit chams" }):Colorpicker({ Name = "Hit effect", Flag = "hit_fx_color", Default = Color3.fromRGB(255, 120, 80), Alpha = 0 }):Settings("Hit effects", 240)
            HitEffects:Dropdown({ Name = "Effects", Flag = "hit_fx_list", Items = HitFx.names, Multi = true, Default = { "Sparks", "Glow burst" }, Tooltip = "Pick several to layer them" })
            HitEffects:Slider({ Name = "Size", Flag = "hit_fx_size", Min = 0.25, Max = 3, Default = 1, Decimals = 0.05, Suffix = "x" })
            HitEffects:Toggle({ Name = "Headshots only", Flag = "hit_fx_head" })
            HfMore:Slider({ Name = "Amount", Flag = "hit_fx_amount", Min = 0.25, Max = 3, Default = 1, Decimals = 0.05, Suffix = "x" })
            HfMore:Slider({ Name = "Lifetime", Flag = "hit_fx_time", Min = 0.3, Max = 2.5, Default = 1, Decimals = 0.05, Suffix = "x" })
            HfMore:Dropdown({ Name = "Position", Flag = "hit_fx_at", Items = { "Hit point", "Body centre" }, Default = "Hit point" })
            HfMore:Slider({ Name = "Max at once", Flag = "hit_fx_max", Min = 1, Max = 16, Default = 12, Decimals = 1, Tooltip = "The oldest effect is removed first" })
        elseif sub == "Kills" then
            local Kill = Page:Section({ Name = "Kill Effects", Column = 1 })
            local Fx = Kill:Toggle({ Name = "Enabled", Flag = "kill_fx", Tooltip = "Plays local effects on the corpse of players you kill (from the game's death event). Visual only, nothing is sent to the server" }):Settings("Kill effects", 260)
            Fx:Dropdown({ Name = "Effects", Flag = "kill_fx_list", Items = KillFx.names, Multi = true, Default = { "Dissolve", "Lightning" } })
            pickColor(Fx, "Colour", "kill_fx_color", Color3.fromRGB(102, 204, 255))
            pickColor(Fx, "Secondary", "kill_fx_color2", Color3.fromRGB(235, 248, 255))
            Fx:Slider({ Name = "Intensity", Flag = "kill_fx_int", Min = 0.3, Max = 3, Default = 1, Decimals = 0.1 })
            Fx:Slider({ Name = "Duration", Flag = "kill_fx_dur", Min = 0.5, Max = 6, Default = 2.5, Decimals = 0.1, Suffix = " s", Tooltip = "Length of Dissolve, Pillar, Tombstone, Crystallize and Holo-scan" })
            Fx:Slider({ Name = "Screen flash only near", Flag = "kill_fx_flash_dist", Min = 20, Max = 500, Default = 150, Decimals = 1, Suffix = " studs" })
            Fx:Toggle({ Name = "Play sound", Flag = "kill_fx_sound" })
            Fx:Depends({ { "kill_fx_sound", true } }, function(box)
                box:Input({ Name = "Sound id", Flag = "kill_fx_sound_id", Placeholder = "rbxassetid or number" })
            end)
            Kill:Dropdown({ Name = "Corpse effects", Flag = "kill_fx_corpse", Items = KillFx.corpseNames, Multi = true, Tooltip = "Act on the body itself, locally. Only one movement effect (everything except Disintegrate, Ghost, Freeze, Confetti and Vaporize) runs per corpse: the first one in this list" })
            Kill:Slider({ Name = "Corpse effect time", Flag = "kill_fx_corpse_dur", Min = 1, Max = 8, Default = 3, Decimals = 0.1, Suffix = " s" })
            Kill:Slider({ Name = "Corpse particles", Flag = "kill_fx_corpse_int", Min = 0.3, Max = 3, Default = 1, Decimals = 0.1 })
            Kill:Slider({ Name = "Float height", Flag = "kill_fx_corpse_height", Min = 2, Max = 30, Default = 10, Decimals = 1, Suffix = " studs", Tooltip = "How high Zero-G float, Ascend, Ghost, Ragdoll launch, Balloon and Puppet carry the body" })

            local Dead = Page:Section({ Name = "Corpse Chams", Column = 1 })
            local Cham = Dead:Toggle({ Name = "Enabled", Flag = "chams_dead", Tooltip = "Restyles the ragdoll left behind when a player dies by changing its material, colour and transparency. The game removes corpses after about 30 seconds" }):Settings("Corpse chams", 260)
            Dead:Toggle({ Name = "Enemy corpses", Flag = "chams_dead_enemy", Default = true, Tooltip = "Corpses whose owner could not be matched count as enemy" }):Colorpicker({ Name = "Enemy", Flag = "chams_dead_enemy_color", Default = Color3.fromRGB(255, 70, 90), Alpha = 0 })
            Dead:Toggle({ Name = "Team corpses", Flag = "chams_dead_team" }):Colorpicker({ Name = "Team", Flag = "chams_dead_team_color", Default = Color3.fromRGB(90, 220, 130), Alpha = 0 })
            Dead:Toggle({ Name = "My corpse", Flag = "chams_dead_local" }):Colorpicker({ Name = "Mine", Flag = "chams_dead_local_color", Default = Color3.fromRGB(120, 200, 255), Alpha = 0 })
            Cham:Dropdown({ Name = "Material", Flag = "chams_dead_mat", Items = Local.materials, Default = "ForceField" })
            Cham:Dropdown({ Name = "Texture", Flag = "chams_dead_tex", Items = Local.names, Default = "None", Tooltip = "Pattern drawn by the ForceField material" })
            Cham:Slider({ Name = "Reflectance", Flag = "chams_dead_refl", Min = 0, Max = 1, Default = 0, Decimals = 0.01 })
            Cham:Toggle({ Name = "Hide clothing/accessories", Flag = "chams_dead_hide", Tooltip = "Hides everything on the corpse except the six body parts" })
            Cham:Slider({ Name = "Fade out time", Flag = "chams_dead_fade", Min = 0, Max = 15, Default = 0, Decimals = 0.1, Suffix = " s", Tooltip = "Fades the corpse out over the last seconds before the game removes it; 0 is off" })

            local Notice = Page:Section({ Name = "Other", Column = 1 })
            Notice:Toggle({ Name = "Killcam notice", Flag = "killcam_notify", Default = true, Tooltip = "Estimate: the player you kill watches you on their killcam for up to 5 s, but they may skip it after 0.5 s and the game does not tell us. Closes early when they respawn, you die, they leave or the round ends" })
            Notice:Toggle({ Name = "Notice sound", Flag = "killcam_sound" })
            do
            local Pulse = Notice
                local function pulse(label, kind, tooltip, color, strength, time, chroma)
                    local base = "fx_pulse_" .. kind
                    local popup = Pulse:Toggle({ Name = label, Flag = base, Tooltip = tooltip }):Settings(label, 230)
                    pickColor(popup, "Edge colour", base .. "_color", color)
                    popup:Slider({ Name = "Strength", Flag = base .. "_str", Min = 0.05, Max = 1, Default = strength, Decimals = 0.01 })
                    popup:Slider({ Name = "Duration", Flag = base .. "_time", Min = 0.05, Max = 1.5, Default = time, Decimals = 0.05, Suffix = " s" })
                    popup:Slider({ Name = "Colour split", Flag = base .. "_chroma", Min = 0, Max = 24, Default = chroma, Decimals = 1, Suffix = " px", Tooltip = "Chromatic aberration at the screen edge" })
                end
                pulse("Kill pulse", "kill", "Colour split and edge flash on your kills (Potassium only)", Color3.fromRGB(255, 60, 60), 0.7, 0.45, 10)
                pulse("Hit pulse", "hit", "A smaller pulse on every hit (Potassium only)", WHITE, 0.25, 0.15, 3)
            end

            local KillSnd = Page:Section({ Name = "Kill Sound", Column = 2 })
            local KillSndMore = KillSnd:Toggle({ Name = "Enabled", Flag = "kill_snd", Tooltip = "Plays when you kill a player (from the game's death event)" }):Settings("Kill sound", 230)
            KillSnd:Dropdown({ Name = "Sound", Flag = "kill_snd_id", Items = KILL_SOUND_ORDER, Default = "Alt Killshot", Searchable = true })
            KillSnd:Slider({ Name = "Volume", Flag = "kill_snd_vol", Min = 0.1, Max = 5, Default = 1.5, Decimals = 0.01 })
            KillSnd:Button({ Name = "Preview", Callback = function() Util.guard("kill-preview", Feedback.preview, "kill_snd", "Alt Killshot") end })
            KillSndMore:Slider({ Name = "Pitch", Flag = "kill_snd_pitch", Min = 0.5, Max = 2, Default = 1, Decimals = 0.01 })
            KillSndMore:Slider({ Name = "Max length", Flag = "kill_snd_max", Min = 0, Max = 6, Default = 2.5, Decimals = 0.05, Suffix = " s", Tooltip = "Stops long sounds (Killer7 Crit is about 5 s) after this long; 0 plays the whole sound" })
            KillSndMore:Input({ Name = "Custom sound id", Flag = "kill_snd_custom", Placeholder = "id or link, used when Sound is Custom" })

            local Run = Page:Section({ Name = "Kill Streak", Column = 2 })
            local RunMore = Run:Toggle({ Name = "Enabled", Flag = "streak_on", Tooltip = "Banner and announcer for kills in quick succession: each kill within the window of the previous one raises the count" }):Colorpicker({ Name = "Streak", Flag = "streak_color", Default = Color3.fromRGB(255, 80, 90), Alpha = 0 }):Colorpicker({ Name = "Peak", Flag = "streak_color2", Default = Color3.fromRGB(255, 200, 70), Alpha = 0 }):Settings("Kill streak", 250)
            Run:Dropdown({ Name = "Style", Flag = "streak_style", Items = Streak.styles, Default = "Valorant bars" })
            Run:Slider({ Name = "Window", Flag = "streak_window", Min = 1, Max = 15, Default = 4, Decimals = 0.1, Suffix = " s", Tooltip = "Longest gap between two kills that still continues the streak" })
            local Sounds = Run:Section({ Name = "Sounds" })
            Sounds:Dropdown({ Name = "Sound set", Flag = "streak_snd_set", Items = STREAK_SET_ORDER, Default = "Valorant", Searchable = true, Tooltip = "Counts past the end of a set repeat its last line. Spree sets (UT Spree, Halo, CoD) follow kills since your last death and only play on their thresholds" })
            Sounds:Slider({ Name = "Volume", Flag = "streak_snd_vol", Min = 0.1, Max = 5, Default = 1.5, Decimals = 0.01 })
            Sounds:Toggle({ Name = "Mute kill sound", Flag = "streak_mute_kill", Default = true, Tooltip = "Skips the normal kill sound when a streak sound plays for that kill" })
            Run:Button({ Name = "Test streak", Callback = function() Util.guard("streak-test", Streak.test) end })
            RunMore:Toggle({ Name = "Reset on death", Flag = "streak_reset_death", Default = true })
            RunMore:Slider({ Name = "Scale", Flag = "streak_scale", Min = 0.5, Max = 2, Default = 1, Decimals = 0.05, Suffix = "x" })
            RunMore:Slider({ Name = "Position Y", Flag = "streak_y", Min = 0.1, Max = 0.95, Default = 0.72, Decimals = 0.01, Tooltip = "Fraction of the screen height" })
            RunMore:Slider({ Name = "Duration", Flag = "streak_time", Min = 0.5, Max = 5, Default = 2.2, Decimals = 0.1, Suffix = " s" })
            RunMore:Toggle({ Name = "Show total streak", Flag = "streak_total", Default = true, Tooltip = "Kills since your last death, under the banner" })
            RunMore:Toggle({ Name = "Milestone notifications", Flag = "streak_milestone" })
            RunMore:Depends({ { "streak_milestone", true } }, function(box)
                box:Slider({ Name = "Milestone every", Flag = "streak_milestone_every", Min = 2, Max = 25, Default = 5, Decimals = 1, Suffix = " kills" })
            end)
        else
            local Trace = Page:Section({ Name = "Bullet Tracers", Column = 1 })
            Trace:Toggle({ Name = "Own bullets", Flag = "trace_on", Tooltip = "Draws a tracer from your barrel to where the shot lands" }):Colorpicker({ Name = "Tracer", Flag = "trace_color", Default = Color3.fromRGB(255, 94, 94) })
            Trace:Toggle({ Name = "Enemy bullets", Flag = "trace_enemy_on" }):Colorpicker({ Name = "Tracer", Flag = "trace_enemy_color", Default = Color3.fromRGB(94, 160, 255) })
            Trace:Toggle({ Name = "Team bullets", Flag = "trace_team_on" }):Colorpicker({ Name = "Tracer", Flag = "trace_team_color", Default = Color3.fromRGB(90, 220, 130) })
            local traceItems = { "Obelus", "Lightning", "DNA", "Beam", "Bolt", "Trail", "Zigzag", "Heartrate", "Chain", "Glitch", "Swirl" }
            for _, name in ipairs(Tracers.particleNames) do traceItems[#traceItems + 1] = name end
            Trace:Dropdown({ Name = "Texture", Flag = "trace_texture", Items = traceItems, Default = "Lightning", Tooltip = "Comet to Void are particle tracers that follow the bullet's real path" })
            Trace:Slider({ Name = "Lifetime", Flag = "trace_time", Min = 0.5, Max = 10, Default = 4, Decimals = 0.1, Suffix = " s" })
            Trace:Slider({ Name = "Width", Flag = "trace_width", Min = 0.2, Max = 3, Default = 1, Decimals = 0.1, Suffix = "x" })
            Trace:Toggle({ Name = "Hide game beam", Flag = "trace_hide_beam", Default = true, Tooltip = "Turns off the game's own tracer beam on bullets that get a custom tracer" })
            Trace:Toggle({ Name = "Travel animation", Flag = "trace_travel", Default = true, Tooltip = "Draws the tracer out at bullet speed" })
            Trace:Slider({ Name = "Taper", Flag = "trace_taper", Min = 0, Max = 1, Default = 0.6, Decimals = 0.01, Tooltip = "Thinner and fainter toward the muzzle" })
            Trace:Slider({ Name = "Fade time", Flag = "trace_fade_time", Min = 0.1, Max = 2, Default = 0.6, Decimals = 0.05, Suffix = " s" })

            local Style = Page:Section({ Name = "Tracer Style", Column = 2 })
            local Glow = Style:Toggle({ Name = "Glow", Flag = "trace_glow", Tooltip = "Full-bright beam plus a wider additive halo behind it" }):Settings("Tracer glow", 230)
            Glow:Slider({ Name = "Glow strength", Flag = "trace_glow_strength", Min = 0, Max = 10, Default = 4, Decimals = 0.1 })
            Glow:Toggle({ Name = "Glow uses tracer colour", Flag = "trace_glow_same", Default = true })
            Glow:Depends({ { "trace_glow_same", false } }, function(box)
                box:Label({ Name = "Glow colour" }):Colorpicker({ Name = "Glow colour", Flag = "trace_glow_color", Default = Color3.fromRGB(255, 255, 255) })
            end)
            local Grad = Style:Toggle({ Name = "Gradient", Flag = "trace_gradient", Tooltip = "Colours the tracer from start to end along its whole length, replacing the single tracer colour" }):Settings("Tracer gradient", 230)
            Grad:Label({ Name = "Gradient start" }):Colorpicker({ Name = "Gradient start", Flag = "trace_grad_start", Default = Color3.fromRGB(255, 94, 94) })
            Grad:Label({ Name = "Gradient end" }):Colorpicker({ Name = "Gradient end", Flag = "trace_grad_end", Default = Color3.fromRGB(94, 160, 255) })
            Grad:Slider({ Name = "Gradient fade", Flag = "trace_grad_fade", Min = 0, Max = 1, Default = 0, Decimals = 0.01, Tooltip = "Fades the tracer toward its far end" })
            Grad:Toggle({ Name = "Rainbow", Flag = "trace_rainbow", Tooltip = "Cycles hue along the tracer instead of the two colours" })
            Style:Depends({ { "trace_texture", Tracers.particleNames } }, function(box)
                box:Slider({ Name = "Particle size", Flag = "trace_fx_size", Min = 0.25, Max = 3, Default = 1, Decimals = 0.05, Suffix = "x", Tooltip = "Particle tracers only; Tracer width sets their core beam" })
                box:Slider({ Name = "Particle density", Flag = "trace_fx_density", Min = 0.25, Max = 3, Default = 1, Decimals = 0.05, Suffix = "x", Tooltip = "Particle tracers only" })
                box:Toggle({ Name = "Particle impact burst", Flag = "trace_fx_impact", Default = true, Tooltip = "Particle tracers burst where the bullet hits" })
            end)

            local Imp = Page:Section({ Name = "Bullet Impacts", Column = 2 })
            local ImpMore = Imp:Toggle({ Name = "Enabled", Flag = "impact_on", Tooltip = "Local effects where your bullets hit the world, at the same hit point the tracers use" }):Colorpicker({ Name = "Impact", Flag = "impact_color", Default = Color3.fromRGB(120, 200, 255), Alpha = 0 }):Settings("Bullet impacts", 240)
            Imp:Toggle({ Name = "Enemy bullets too", Flag = "impact_enemy", Tooltip = "Same bullets the enemy tracers use; teammates are skipped" })
            Imp:Dropdown({ Name = "Effects", Flag = "impact_list", Items = Impacts.names, Multi = true, Default = { "Spark burst", "Glow ring" }, Tooltip = "Pick several to layer them" })
            Imp:Slider({ Name = "Size", Flag = "impact_size", Min = 0.25, Max = 3, Default = 1, Decimals = 0.05, Suffix = "x" })
            Imp:Slider({ Name = "Lifetime", Flag = "impact_time", Min = 0.2, Max = 5, Default = 1.2, Decimals = 0.05, Suffix = " s" })
            ImpMore:Slider({ Name = "Particle density", Flag = "impact_density", Min = 0.25, Max = 3, Default = 1, Decimals = 0.05, Suffix = "x" })
            ImpMore:Toggle({ Name = "Surface aligned", Flag = "impact_align", Default = true, Tooltip = "Lays the effect on the surface using the hit normal; off keeps it flat" })
            ImpMore:Slider({ Name = "Max at once", Flag = "impact_max", Min = 1, Max = 30, Default = 30, Decimals = 1, Tooltip = "The oldest impact is removed first" })
        end
    end)
end

do
    stage("building settings", 0.85)
    SaveManager:IgnoreThemeSettings()
    local skinIndexes = { "skin_class", "skin_search", "skin_weapon", "skin_slot", "skin_tex_color", "skin_brick_color", "skin_material",
        "skin_preset_src", "skin_preset", "skin_preset_name", "skin_preset_search", "skin_preset_weapon", "skin_case", "skin_pick", "skin_view", "skin_cases" }
    for _, spec in ipairs(Skins.sliders) do skinIndexes[#skinIndexes + 1] = spec.flag end
    SaveManager:SetIgnoreIndexes(skinIndexes)
    local settings = LibWindow:Builtins({})
    -- phantom.lua had no panic key; the built-in one would only announce "everything disabled"
    pcall(function() settings.PanicKey:Destroy() end)
    local menu = settings.Cards and settings.Cards.menu
    if menu then
        menu:Toggle({ name = "Hide game cursor", flag = "menu_hide_cursor", default = true, tip = "Hides the game's mouse icon while the menu and its cursor are shown" })
        local armed
        menu:Button({ name = "Unload Aster", tip = "Double click to unload", callback = function(button)
            local now = os.clock()
            if armed and now - armed <= 0.5 then
                armed = nil
                Library:Unload()
                return
            end
            armed = now
            button:SetText("Are you sure?")
            task.delay(0.5, function()
                if armed == now then
                    armed = nil
                    pcall(button.SetText, button, "Unload Aster")
                end
            end)
        end })
    end
    pcall(function() ThemeManager:ApplyToTab(settings.Tab) end)
    pcall(function() SaveManager:BuildConfigSection(settings.Tab) end)
end

-- the library never frees the mouse and PF locks it to the centre: port the old library's modal button and cursor
do
    local BIND = "AsterMenuMouse"
    local saved, open = {}, false
    local modal = Instance.new("TextButton")
    modal.Name, modal.Text, modal.AutoButtonColor, modal.BackgroundTransparency, modal.Size = "Modal", "", false, 1, UDim2.fromOffset(0, 0)
    modal.Modal = true
    pcall(function() modal.Parent = LibWindow.Frame end)
    local arrows = {}
    pcall(function()
        for index, size in ipairs({ 19, 17 }) do
            local arrow = Instance.new("ImageLabel")
            arrow.Name, arrow.Image, arrow.BackgroundTransparency, arrow.Rotation = "Cursor", "http://www.roblox.com/asset/?id=4292970642", 1, -45
            arrow.Size, arrow.ZIndex, arrow.ImageColor3, arrow.Visible = UDim2.fromOffset(size, size), 99 + index, BLACK, false
            arrow.Parent = Library.Gui.Toast
            arrows[index] = arrow
        end
    end)
    local function step()
        UserInputService.MouseBehavior = Enum.MouseBehavior.Default
        UserInputService.MouseIconEnabled = not flag("menu_hide_cursor", true) and saved.icon or false
        local pos = UserInputService:GetMouseLocation()
        local at = UDim2.fromOffset(pos.X, pos.Y - 1)
        if arrows[2] then
            arrows[2].ImageColor3 = Library.Theme:Get("accent")
            arrows[2].Position, arrows[1].Position = at, at - UDim2.fromOffset(1, 1)
        end
    end
    local function sync(visible)
        visible = visible == true and not Library.Unloaded
        if visible == open then return end
        open = visible
        if visible then
            saved.behavior, saved.icon = UserInputService.MouseBehavior, UserInputService.MouseIconEnabled
            pcall(function() RunService:BindToRenderStep(BIND, Enum.RenderPriority.Last.Value + 1, function() pcall(step) end) end)
        else
            pcall(function() RunService:UnbindFromRenderStep(BIND) end)
            pcall(function()
                UserInputService.MouseIconEnabled = saved.icon
                UserInputService.MouseBehavior = saved.behavior
            end)
        end
        for _, arrow in ipairs(arrows) do pcall(function() arrow.Visible = visible end) end
    end
    Util.track(LibWindow.Toggled:Connect(sync))
    Util.onUnload(function()
        sync(false)
        pcall(function() modal:Destroy() end)
        for _, arrow in ipairs(arrows) do pcall(function() arrow:Destroy() end) end
    end)
    sync(Util.menuOpen())
end

local Loop = { last = os.clock(), labelAt = 0, retryAt = 0, retryDelay = 3, hookAt = 0, frames = 0, fpsAt = os.clock(), fps = 60 }

function Loop.step()
    Game.frame = Game.frame + 1
    local now = os.clock()
    local dt = math.clamp(now - Loop.last, 1 / 240, 0.1)
    Loop.last = now
    Loop.frames = Loop.frames + 1
    if now - Loop.fpsAt >= 0.5 then
        Loop.fps = math.floor(Loop.frames / (now - Loop.fpsAt))
        Loop.frames, Loop.fpsAt = 0, now
    end

    local cam = Game.camera()
    if not cam then return end
    Visible.refresh(now)
    local center = cam.ViewportSize / 2

    Util.guard("world", World.apply, dt, now)
    Util.guard("weather", World.stepWeather, cam, now)
    Util.guard("dsky", DynSky.step, cam, now, dt)

    if not Game.ready then
        Barrel.valid = false
        Util.guard("crosshair", World.stepCrosshair, center, now, dt)
        if now - Loop.retryAt > Loop.retryDelay then
            Loop.retryAt = now
            Loop.retryDelay = math.min(Loop.retryDelay * 2, 30)
            Game.load()
            Game.hookNetwork()
            Game.checkNetwork()
            if Game.ready then
                -- a config autoloaded before the core gets its silent aim check now
                Silent.requireHook(flag("legit_silent", false))
                if Status.core then Status.core:SetText("Core: " .. tostring(Game.summary)) end
                pcall(function() UI.notify("Core " .. tostring(Game.summary), 4) end)
            end
        end
        Legit.circle.Visible, Legit.circleFill.Visible = false, false
        Silent.ring.Visible, Silent.ringFill.Visible = false, false
        ESP.clear()
        Util.guard("items", Items.step, cam, now)
        Util.guard("pf-events", Feedback.drain)
        Util.guard("feedback", Feedback.step, cam, center, now)
        Util.guard("bulletfx", Tracers.drain, now)
        Util.guard("tracers", Tracers.step, now)
        Util.guard("impacts", Impacts.step, now)
        Util.guard("hitchams", HitCham.step, now)
        Util.guard("hitfx", HitFx.step, now)
        Util.guard("nades", Nades.step, cam, now)
        Util.guard("streak", Streak.step, now)
        return
    end

    if now - Loop.hookAt > 3 then
        Loop.hookAt = now
        Util.guard("hooks", Feedback.hook)
        Util.guard("nadehook", Nades.hook)
        Util.guard("knifehook", Knife.hook)
        Util.guard("localhook", Local.hook)
        Util.guard("skinhook", Skins.hook)
        Util.guard("wmodhook", Game.wmods.hook)
        Util.guard("camhook", Game.hookCamera)
        Util.guard("scopehook", Game.tp.hookScope)
    end
    Util.guard("pf-events", Feedback.drain)

    local records = Entities.update()
    Util.guard("fov", World.stepFov, dt)
    Legit.read()
    local gameCam = Game.gameCamera()
    Util.guard("barrel", Barrel.update, cam, gameCam, Game.weapon(), now)
    local crossAt = center
    if flag("cross_barrel", false) then crossAt = Barrel.point(flag("cross_barrel_pt", "Aim hit"), center) end
    Util.guard("crosshair", World.stepCrosshair, crossAt, now, dt)
    Util.guard("aim", Legit.stepAim, dt, cam, now, records, center)
    Util.guard("recoil", Legit.stepRecoil, now)
    Util.guard("trigger", Legit.stepTrigger, cam, now, records)
    Util.guard("autosemi", Legit.stepAutoSemi, now)
    Util.guard("esp", ESP.step, cam, now, records)
    Util.guard("items", Items.step, cam, now)
    Util.guard("feedback", Feedback.step, cam, center, now)
    Util.guard("bulletfx", Tracers.drain, now)
    Util.guard("tracers", Tracers.step, now)
    Util.guard("impacts", Impacts.step, now)
    Util.guard("hitchams", HitCham.step, now)
    Util.guard("hitfx", HitFx.step, now)
    Util.guard("nades", Nades.step, cam, now)
    Util.guard("localvis", Local.step, now)
    Util.guard("thirdperson", Game.tp.step, now, dt)
    Util.guard("movement", Local.move.step, now)
    Util.guard("vmshader", Local.Shader.step, cam)
    Util.guard("pulse", Feedback.Pulse.step, now)
    Util.guard("corpse", Corpse.step, now)
    Util.guard("killfx", KillFx.step, now)
    Util.guard("killcam", Killcam.step, now)
    Util.guard("streak", Streak.step, now)
    Util.guard("skins", Skins.step, now)
    Util.guard("wmods", Game.wmods.step, now)

    if now - Loop.labelAt > 0.2 then
        Loop.labelAt = now
        local weapon = Game.weapon()
        local text = "Weapon: " .. tostring(weapon and weapon.weaponName or "none")
        local speed = Game.stat(weapon, "bulletspeed")
        if type(speed) == "number" then text = text .. " | " .. math.floor(speed) .. " studs/s" end
        if Status.weapon and Loop.weaponText ~= text then Loop.weaponText = text; Status.weapon:SetText(text) end
        text = "Target: none"
        if Legit.target and Legit.record then
            text = string.format("Target: %s | %d hp | %dm", Legit.record.name, math.floor(Legit.record.health), math.floor((Legit.record.torso.Position - Game.eye(cam).Position).Magnitude * STUDS_TO_M))
        end
        if Status.target and Loop.targetText ~= text then Loop.targetText = text; Status.target:SetText(text) end
        text = string.format("Recoil: %.1f / %.1f deg", math.deg(Recoil.shown.X), math.deg(Recoil.shown.Y))
        if Status.recoil and Loop.recoilText ~= text then Loop.recoilText = text; Status.recoil:SetText(text) end
    end
end

Nades.hook()

local function loopFrame()
    local cam = Game.camera()
    -- third person goes on the game's frame, stretch on top of it
    Stretch.restore(cam)
    Util.guard("thirdperson", Game.tp.pass, cam)
    Stretch.apply(cam)
    local ok, problem = pcall(Loop.step)
    if not ok then Util.note("loop" .. tostring(problem), "frame:", problem) end
    Stretch.restore(Game.camera())
end

local HookChain = {}

function HookChain.add(object, id, priority, fn)
    local chain = rawget(object, "__hookchain")
    if not chain then
        chain = { list = {}, orig = rawget(object, "postStep") }
        chain.wrapper = function(self, dt)
            local orig = chain.orig
            local a, b = nil, nil
            if orig then a, b = orig(self, dt) end
            -- add/remove replace chain.list rather than mutate it, so this iterates a stable list without copying
            for _, entry in ipairs(chain.list) do pcall(entry.fn, self, dt) end
            return a, b
        end
        local set, problem = pcall(function() object.postStep = chain.wrapper end)
        if not set then return false, problem end
        rawset(object, "__hookchain", chain)
    end
    local list = table.clone(chain.list)
    for index, entry in ipairs(list) do
        if entry.id == id then table.remove(list, index) break end
    end
    table.insert(list, { id = id, priority = priority, fn = fn })
    table.sort(list, function(a, b) return a.priority < b.priority end)
    chain.list = list
    return true
end

function HookChain.has(object, id)
    local chain = rawget(object, "__hookchain")
    if not chain then return false end
    for _, entry in ipairs(chain.list) do
        if entry.id == id then return true end
    end
    return false
end

function HookChain.remove(object, id)
    local chain = rawget(object, "__hookchain")
    if not chain then return end
    local list = table.clone(chain.list)
    for index, entry in ipairs(list) do
        if entry.id == id then table.remove(list, index) break end
    end
    chain.list = list
    if #list == 0 and rawget(object, "postStep") == chain.wrapper then
        pcall(function() object.postStep = chain.orig end)
        rawset(object, "__hookchain", nil)
    end
end

local LateCam = { object = nil, gen = 0, calls = 0, hookedAt = 0, fovWritten = nil, fovGame = nil, sigCam = nil, sigConn = nil, writing = false }

function LateCam.wanted()
    return World.fov.final ~= nil or flag("world_stretch", false) or flag("cam_tp", false)
end

function LateCam.fovTarget()
    local want = World.fov.final
    return want
end

function LateCam.unwatch()
    local conn = LateCam.sigConn
    LateCam.sigCam, LateCam.sigConn = nil, nil
    if conn then pcall(function() conn:Disconnect() end) end
end

function LateCam.watch(cam)
    if LateCam.sigCam == cam and LateCam.sigConn then return end
    LateCam.unwatch()
    if not cam then return end
    local ok, conn = pcall(function()
        return cam:GetPropertyChangedSignal("FieldOfView"):Connect(function()
            if LateCam.writing or LateCam.sigCam ~= cam then return end
            local want = LateCam.fovTarget()
            if not want or math.abs(cam.FieldOfView - want) <= 0.01 then return end
            LateCam.fovGame = cam.FieldOfView
            LateCam.writing = true
            pcall(function() cam.FieldOfView = want end)
            LateCam.writing = false
            LateCam.fovWritten = want
        end)
    end)
    if ok and conn then LateCam.sigCam, LateCam.sigConn = cam, conn end
end

function LateCam.pass()
    local cam = Game.camera()
    if not cam then return end
    local want = LateCam.fovTarget()
    if want then LateCam.watch(cam) else LateCam.unwatch() end
    if want then
        if cam.FieldOfView ~= LateCam.fovWritten then LateCam.fovGame = cam.FieldOfView end
        if cam.FieldOfView ~= want then
            LateCam.writing = true
            cam.FieldOfView = want
            LateCam.writing = false
        end
        LateCam.fovWritten = want
    elseif LateCam.fovWritten then
        if not World.fov.final and LateCam.fovGame and cam.FieldOfView == LateCam.fovWritten then cam.FieldOfView = LateCam.fovGame end
        LateCam.fovWritten = nil
    end
    if Stretch.written and Stretch.base and flag("world_stretch", false) and sameFrame(cam.CFrame, Stretch.written) then return end
    Util.guard("thirdperson", Game.tp.pass, cam)
    Stretch.apply(cam)
end

function LateCam.detach()
    LateCam.gen = LateCam.gen + 1
    local object = LateCam.object
    LateCam.object = nil
    if object then HookChain.remove(object, "latecam") end
end

function LateCam.attach(now)
    if not Game.mods.CameraInterface then
        Util.note("camera-interface", "camera: CameraInterface unavailable, FOV/stretch use render-step fallback only")
        return
    end
    local object = Game.gameCamera()
    if not object then return end
    if LateCam.object == object and HookChain.has(object, "latecam") then
        if LateCam.calls == 0 and LateCam.wanted() and now - LateCam.hookedAt > 3 and Game.localAlive() then
            Util.note("camera-hookdead", "camera: postStep hook never called by the game, using render-step fallback")
        end
        return
    end
    if LateCam.object and LateCam.object ~= object then HookChain.remove(LateCam.object, "latecam") end
    local gen = LateCam.gen + 1
    LateCam.gen = gen
    local function hook()
        if LateCam.gen == gen then
            LateCam.calls = LateCam.calls + 1
            Util.guard("latecam", LateCam.pass)
        end
    end
    local set, problem = HookChain.add(object, "latecam", 20, hook)
    if not set then
        Util.note("camera-set", "camera: cannot hook postStep (" .. tostring(problem) .. "), using render-step fallback")
        return
    end
    if LateCam.object ~= object then LateCam.calls, LateCam.hookedAt = 0, now end
    LateCam.object = object
end

function LateCam.fallback()
    if LateCam.wanted() then LateCam.attach(os.clock()) elseif LateCam.object then LateCam.detach() end
    Util.guard("latecam", LateCam.pass)
end

-- Third person: a translation-only pull-back of the game's first-person frame, written in the camera post pass before
-- stretch. Game.eye keeps the first-person frame, so aim, visibility and nade maths never see the offset.
do
    local tp = Game.tp
    tp.hidden = setmetatable({}, { __mode = "k" })

    local function clipSkip(part)
        local ok, skip = pcall(function() return part.CanCollide == false or part.Transparency >= 1 end)
        return ok and skip == true
    end

    function tp.wanted()
        if not (flag("cam_tp", false) and Game.localAlive() and Game.gameCamera()) then return false end
        return flag("cam_tp_ads", false) or not Game.aiming(Game.weapon())
    end

    function tp.pass(cam)
        if not cam then return end
        if tp.written and sameFrame(cam.CFrame, tp.written) then return end
        tp.written, tp.eye, tp.active = nil, nil, false
        if not tp.wanted() then return end
        local eye = cam.CFrame
        local offset = Vector3.new(flag("cam_tp_side", 0), flag("cam_tp_up", 0.5), math.clamp(flag("cam_tp_dist", 8), 2, 20))
        local length = offset.Magnitude
        local free = length
        if flag("cam_tp_collide", true) then
            local hit = Game.cast(eye.Position, eye:VectorToWorldSpace(offset), Visible.espParams, clipSkip)
            if hit then free = math.max((hit.Position - eye.Position).Magnitude - 0.4, 0) end
        end
        -- too close to a wall: stay first person this frame (viewmodel, scope and body follow tp.active)
        -- a 0 minimum would otherwise give "third person" with no offset, hiding the viewmodel at the eye
        if free < 0.5 or (free < length and free <= flag("cam_tp_min", 3)) then return end
        cam.CFrame = eye * CFrame.new(offset * (free / length))
        tp.eye, tp.written, tp.active = eye, cam.CFrame, true
    end

    function tp.restore(cam)
        local eye, written = tp.eye, tp.written
        tp.written = nil
        if cam and eye and written then
            pcall(function() if sameFrame(cam.CFrame, written) then cam.CFrame = eye end end)
        end
    end

    function tp.unhide()
        for part, original in pairs(tp.hidden) do
            pcall(function() part.LocalTransparencyModifier = original end)
        end
        tp.hidden = setmetatable({}, { __mode = "k" })
        tp.scanAt = 0
    end

    -- LocalTransparencyModifier, not hideModel(): that writes Transparency and fights the scope logic and viewmodel chams
    function tp.hideView(now)
        if not (tp.active and flag("cam_tp_hidevm", true)) then
            if next(tp.hidden) then tp.unhide() end
            return
        end
        -- a newly equipped gun is rescanned every frame for a moment so it never shows for a whole scan period
        local weapon = Game.weapon()
        if weapon ~= tp.scanWeapon then tp.scanWeapon, tp.burstUntil = weapon, now + 0.3 end
        if now < tp.scanAt and now >= (tp.burstUntil or 0) then return end
        tp.scanAt = now + 0.25
        local cam = Game.camera()
        local ok, children = pcall(function() return cam:GetChildren() end)
        for _, child in ipairs(ok and children or {}) do
            if child.ClassName == "Model" then
                for _, part in ipairs(child:GetDescendants()) do
                    if part:IsA("BasePart") then
                        if tp.hidden[part] == nil then
                            local okRead, original = pcall(function() return part.LocalTransparencyModifier end)
                            tp.hidden[part] = okRead and type(original) == "number" and original or 0
                        end
                        pcall(function() part.LocalTransparencyModifier = 1 end)
                    end
                end
            end
        end
    end

    function tp.scopeSuppressed()
        return flag("cam_noscope", false) or (tp.active and flag("cam_tp_ads", false))
    end

    -- setScope(false) also keeps the camera out of direct look mode (HudScopeInterface), which only matters with that game setting on
    function tp.hookScope()
        local hud = Game.mods.HudScopeInterface
        if Game.hooked.scope or type(hud) ~= "table" then return end
        Game.hooked.scope = Util.hook(hud, "setScope", function(original)
            tp.setScopeRaw = original
            return function(visible, ...)
                tp.scopeState = { visible, ... }
                if visible and tp.scopeSuppressed() then return original(false) end
                return original(visible, ...)
            end
        end)
    end

    function tp.syncScope(force)
        local suppressed = not force and tp.scopeSuppressed()
        if suppressed == tp.scopeWas then return end
        tp.scopeWas = suppressed
        local state = tp.scopeState
        if state and state[1] and tp.setScopeRaw then
            if suppressed then pcall(tp.setScopeRaw, false) else pcall(tp.setScopeRaw, true, state[2]) end
        end
    end

    function tp.destroyBody()
        local body, object = tp.body, tp.object
        tp.body, tp.object, tp.owner, tp.weaponIndex, tp.weaponName = nil, nil, nil, nil, nil
        tp.bodyPos, tp.bodyVel, tp.bodyAccel, tp.stance, tp.sprint, tp.aim = nil, nil, nil, nil, nil, nil
        if object then pcall(function() object:despawn() end) end
        if body then
            pcall(function() body:unqueueWelds() end)
            pcall(function()
                local model = body:popCharacterModel()
                if model then model:Destroy() end
            end)
            pcall(function() body:Destroy() end)
        end
        if object then pcall(function() object:Destroy() end) end
    end

    -- Preferred body: a real ReplicationObject spawned with the active loadout, so it holds the weapon. It is never
    -- registered in ReplicationInterface, so the game's and Aster's player loops do not see it.
    function tp.buildBody(character)
        local position = character:getRealRootPart().Position
        local okReal, object = pcall(function()
            local loadouts, data = Game.mods.ActiveLoadoutUtils, Game.mods.PlayerDataClientInterface
            -- RO.new only builds its springs and smoother for a player other than LocalPlayer; the real player is put
            -- back afterwards for the outfit and team folder
            local stand = { Name = LocalPlayer.Name, TeamColor = LocalPlayer.TeamColor }
            function stand:GetPropertyChangedSignal(name) return LocalPlayer:GetPropertyChangedSignal(name) end
            local made = Game.mods.ReplicationObject.new(stand)
            made._player = LocalPlayer
            made:spawn(position, loadouts.getActiveLoadoutData(data.getPlayerData()))
            return made
        end)
        local body = okReal and type(object) == "table" and object._thirdPersonObject or nil
        if not body then
            if okReal and type(object) == "table" then pcall(function() object:Destroy() end) end
            Util.note("tp-real", "third person: loadout body failed (" .. tostring(okReal and "no model" or object) .. "), using a body without a weapon")
            object = nil
            local stub = {
                getActiveWeaponIndex = function() return 1 end,
                getWeaponObjects = function() return {} end,
                getWeaponObject = function() return nil end,
                isEnemy = function() return false end,
                _posspring = { p = position },
            }
            local okStub, made = pcall(Game.mods.ThirdPersonObject.new, LocalPlayer, position, stub)
            if not (okStub and type(made) == "table") then
                Util.note("tp-stub", "third person: body unavailable:", made)
                return
            end
            body = made
            pcall(function() body._equipSpring.p, body._equipSpring.t = 1, 1 end)
        end
        -- the root sits in workspace.Roots, which other code scans; the model alone is enough to render
        pcall(function() body._rootPart.Parent = nil end)
        pcall(function()
            body._leftFoot.makesound = false
            body._rightFoot.makesound = false
        end)
        tp.body, tp.object, tp.owner = body, object, character
    end

    function tp.mirrorWeapon(object, body, weapon)
        if type(weapon) ~= "table" or type(weapon.weaponIndex) ~= "number" then return end
        local index, name = weapon.weaponIndex, weapon.weaponName
        if index == tp.weaponIndex and name == tp.weaponName then return end
        tp.weaponIndex, tp.weaponName = index, name
        local registry = object._activeWeaponRegistry
        local entry = type(registry) == "table" and registry[index]
        -- a picked-up weapon: rebuild the slot like the game's swapweapon handler
        if index <= 3 and type(name) == "string" and not (type(entry) == "table" and entry.weaponName == name) then
            pcall(object.swapWeapon, object, index, { weaponName = name, weaponAttachments = weapon.weaponAttachments, weaponCamo = weapon.weaponCamo })
        end
        pcall(object.setActiveIndex, object, index)
        task.spawn(pcall, body.equip, body, index)
    end

    function tp.stab()
        if tp.body and tp.active then tp.body:stab() end
    end

    function tp.stepBody(now, dt)
        local character
        if flag("cam_tp", false) and flag("cam_tp_body", true) and Game.localAlive() then
            local interface = Game.mods.CharacterInterface
            local ok, object = pcall(function() return interface.getCharacterObject() end)
            if ok and type(object) == "table" then character = object end
        end
        if tp.owner and tp.owner ~= character then tp.destroyBody() end
        if not character then return end
        if not tp.body then
            if now < tp.buildAt then return end
            tp.buildAt = now + 3
            local ok, problem = pcall(tp.buildBody, character)
            if not ok then Util.note("tp-build", "third person body:", problem) end
            if not tp.body then return end
        end
        local body, object = tp.body, tp.object
        local ok, problem = pcall(function()
            local position = character:getRealRootPart().Position
            local velocity, accel = Vector3.zero, Vector3.zero
            if tp.bodyPos then
                local raw = (position - tp.bodyPos) / dt
                if raw.Magnitude > 60 then raw = raw.Unit * 60 end
                velocity = tp.bodyVel + (raw - tp.bodyVel) * (1 - math.exp(-dt * 20))
                local change = (velocity - tp.bodyVel) / dt
                if change.Magnitude > 200 then change = change.Unit * 200 end
                accel = tp.bodyAccel + (change - tp.bodyAccel) * (1 - math.exp(-dt * 10))
            end
            tp.bodyPos, tp.bodyVel, tp.bodyAccel = position, velocity, accel
            local mode = character:getMovementMode()
            if mode ~= tp.stance then tp.stance = mode; body:setStance(mode) end
            local sprint = character:isSprinting() == true
            if sprint ~= tp.sprint then tp.sprint = sprint; body:setSprint(sprint) end
            local weapon = Game.weapon()
            local aim = Game.aiming(weapon)
            if aim ~= tp.aim then tp.aim = aim; body:setAim(aim) end
            if object then
                tp.mirrorWeapon(object, body, weapon)
                object._posspring.t, object._posspring.p = position, position
            end
            local camera = Game.gameCamera()
            local angles = camera and camera:getAngles()
            if typeof(angles) ~= "Vector3" then
                local pitch, yaw = Game.eye(Game.camera()):ToOrientation()
                angles = Vector3.new(pitch, yaw, 0)
            end
            -- the TPO clears canRenderWeapon at the end of every step
            body.canRenderWeapon = true
            body:setCharacterRender(tp.active)
            body:step(tp.active, CFrame.new(position) * CFrame.Angles(0, body:getBaseAngle(), 0), velocity, angles, angles, accel, dt)
        end)
        if not ok then
            Util.note("tp-step" .. tostring(problem), "third person body step:", problem)
            tp.destroyBody()
            tp.buildAt = now + 10
        end
    end

    function tp.step(now, dt)
        tp.hideView(now)
        tp.syncScope()
        tp.stepBody(now, dt)
    end

    Util.onUnload(function()
        tp.destroyBody()
        tp.unhide()
        tp.syncScope(true)
        tp.restore(Game.camera())
        tp.active = false
    end)
end

local LOOP_BIND = Util.randomName()
local okCameraPriority, cameraPriority = pcall(function() return Enum.RenderPriority.Camera.Value end)
if okCameraPriority and type(cameraPriority) == "number" and pcall(function() RunService:BindToRenderStep(LOOP_BIND, cameraPriority + 2, loopFrame) end) then
    Util.onUnload(function() pcall(function() RunService:UnbindFromRenderStep(LOOP_BIND) end) end)
else
    Util.track(RunService.RenderStepped:Connect(loopFrame))
end

do
    local late = LateCam.fallback
    local function early()
        local cam = Game.camera()
        Stretch.restore(cam)
        Game.tp.restore(cam)
    end
    local lateName, earlyName = Util.randomName(), Util.randomName()
    local okLast, last = pcall(function() return Enum.RenderPriority.Last.Value end)
    local okFirst, first = pcall(function() return Enum.RenderPriority.First.Value end)
    if okLast and type(last) == "number" and pcall(function() RunService:BindToRenderStep(lateName, last + 10, late) end) then
        Util.onUnload(function() pcall(function() RunService:UnbindFromRenderStep(lateName) end) end)
    else
        Util.track(RunService.RenderStepped:Connect(late))
    end
    if okFirst and type(first) == "number" and pcall(function() RunService:BindToRenderStep(earlyName, first, early) end) then
        Util.onUnload(function() pcall(function() RunService:UnbindFromRenderStep(earlyName) end) end)
    end
    Util.onUnload(function()
        LateCam.detach()
        LateCam.unwatch()
        local cam = Game.camera()
        if cam and LateCam.fovWritten and LateCam.fovGame and cam.FieldOfView == LateCam.fovWritten then pcall(function() cam.FieldOfView = LateCam.fovGame end) end
        LateCam.fovWritten = nil
        Stretch.restore(cam)
    end)
end

if loader then pcall(function() loader:Done() end) end
pcall(function() SaveManager:LoadAutoloadConfig() end)
UI.notify("Loaded | core " .. tostring(Game.summary) .. " | press Delete to toggle the menu", 5, "ok")

end, debug.traceback)
if not __ok then
    warn("[Aster] FAILED:\n" .. tostring(__err))
end
