--[[
==========================================================
  ZakaHub VI  v6.1   (Blox Fruits / Roblox)
  - Khong obfuscate, doc duoc tung dong
  - Mobile (Delta / Arceus X / Zaka) + PC (Solara / Wave)
  - Moi tinh nang deu co the bat/tat rieng, go sach khi tat
  ----------------------------------------------------------
  CO GI MOI SO VOI v6:
   1. QUEST LOOP TRON VONG: bay toi NPC -> nhan -> farm dung
      ten quai -> BAY VE NPC TRA QUEST (claim) -> quest ke.
      (v6 truoc chi farm, khong quay ve tra)
   2. DI BO TUNG CHANG: thay vi nhay teleport, nhan vat
      MoveTo tung doan 40 studs, tu nhay khi vuong, tu go ket.
      Chon duoc: Di bo / Bay / Teleport cho moi tinh nang.
   3. ROUTE RUNNER: nap danh sach diem, no tu di lan luot
      tung diem (dao / NPC / quai), lap lai, co thoi gian dung.
   4. HOC QUEST ID: hook CommF_ -> nhan quest tay 1 lan ->
      no ghi lai ID that cua ban game dang choi.
==========================================================
]]

--====================== SERVICES ==========================
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")
local VirtualUser = game:GetService("VirtualUser")
local Workspace = game:GetService("Workspace")

local LP = Players.LocalPlayer

local function hud(msg, dur)
    dur = dur or 3
    pcall(function()
        StarterGui:SetCore("SendNotification", {
            Title = "ZakaHub VI",
            Text = tostring(msg),
            Duration = dur,
        })
    end)
end

--======================== STATE ===========================
local S = {
    ver        = "6.1",
    running     = true,
    moveMode    = "walk",   -- "walk" | "fly" | "tp"
    walkSpeed   = 55,
    stopDist    = 7,
    walkTimeout = 25,
    unstick     = true,     -- tu nhay / go ket khi di bo
    espRange    = 600,
    espMax      = 40,
    espNames    = true,
    attackRate  = 0.12,
    logLines    = {},
}

local FEAT = {}          -- danh sach tinh nang cho GUI
local Toggle = {}        -- trang thai bat/tat theo key
local Esp = { objs = {}, folder = nil }
local Quest = {
    state      = "IDLE",
    list       = {},     -- quest user chon
    idx        = 0,
    npcName    = nil,
    npcPos     = nil,
    mobName    = nil,
    amount     = 0,
    kills      = 0,
    learned    = {},     -- {id=..., num=...}
    learning   = false,
    loopOn     = false,
    retry      = 0,
}
local Route = { list = {}, running = false, loop = false, waitAt = 2, idx = 0 }
local Saved  = { pos = nil }

--======================== LOG =============================
local function log(msg, isErr)
    local line = string.format("[%s] %s", os.date("%H:%M:%S"), tostring(msg))
    table.insert(S.logLines, { text = line, err = isErr and true or false })
    while #S.logLines > 200 do table.remove(S.logLines, 1) end
    if isErr then warn(line) else print(line) end
    if _G.ZAKA_GUI and _G.ZAKA_GUI.refreshLog then
        pcall(_G.ZAKA_GUI.refreshLog, line, isErr)
    end
end

local lastErr, lastErrAt = nil, 0
local function logErr(msg)
    local now = os.clock()
    if lastErr == tostring(msg) and now - lastErrAt < 3 then return end
    lastErr, lastErrAt = tostring(msg), now
    log("LOI: " .. tostring(msg), true)
end

--======================== HELPERS =========================
local function safe(fn, ...)
    local ok, res = pcall(fn, ...)
    if not ok then logErr(res) end
    return ok, res
end

local function getChar()
    return LP and LP.Character
end

local function getRoot()
    local c = getChar()
    if not c then return nil end
    return c:FindFirstChild("HumanoidRootPart") or c:FindFirstChild("Torso") or c.PrimaryPart
end

local function getHum()
    local c = getChar()
    if not c then return nil end
    return c:FindFirstChildOfClass("Humanoid")
end

local function alive()
    local h = getHum()
    return h ~= nil and h.Health > 0
end

local function pos()
    local r = getRoot()
    return r and r.Position or nil
end

local function dist(a, b)
    if not a or not b then return math.huge end
    local dx, dy, dz = a.X - b.X, a.Y - b.Y, a.Z - b.Z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function nameOf(inst)
    return inst and inst.Name or "?"
end

local function getCharPart(plr)
    local c = plr and plr.Character
    if not c then return nil end
    return c:FindFirstChild("HumanoidRootPart") or c:FindFirstChild("Head")
end

local function isAliveMob(inst)
    if not inst or not inst.Parent then return false end
    local h = inst:FindFirstChildOfClass("Humanoid")
    if not h then return false end
    return h.Health > 0
end

local function setSpeed(v)
    local h = getHum()
    if h then h.WalkSpeed = v end
end

local function setJump(v)
    local h = getHum()
    if h then
        pcall(function() h.UseJumpPower = true end)
        h.JumpPower = v
    end
end

--======================== MOVEMENT ========================
-- Teleport thang (nhanh nhung de bi flag / roi khoi map)
local function tpTo(target)
    local c, r = getChar(), getRoot()
    if not c or not r then return false end
    local p = Vector3.new(target.X, target.Y + 3, target.Z)
    local ok = pcall(function()
        if c.PivotTo then
            c:PivotTo(CFrame.new(p))
        else
            r.CFrame = CFrame.new(p)
        end
    end)
    if not ok then
        ok = pcall(function() r.CFrame = CFrame.new(p) end)
    end
    return ok
end

-- Di bo tung chang: MoveTo tung doan 40 studs, tu nhay khi vuong
local function walkTo(target, stopDist, timeout)
    stopDist = stopDist or S.stopDist
    timeout = timeout or S.walkTimeout
    local t0 = os.clock()
    local lastPos = pos()
    local stuck = 0
    local hum = getHum()
    if not hum then return false end
    while os.clock() - t0 < timeout do
        if not S.running then return false end
        local r, h = getRoot(), getHum()
        if not r or not h then return false end
        local flat = Vector3.new(target.X, r.Position.Y, target.Z)
        local d = (flat - r.Position).Magnitude
        if d <= stopDist then
            pcall(function() h:MoveTo(r.Position) end)
            return true
        end
        local dir = (flat - r.Position).Unit
        local legLen = math.min(d, 40)
        local leg = r.Position + dir * legLen
        pcall(function() h:MoveTo(Vector3.new(leg.X, target.Y, leg.Z)) end)
        task.wait(0.22)
        local moved = dist(r.Position, lastPos or r.Position)
        if moved < 1.2 then
            stuck = stuck + 1
            pcall(function() h.Jump = true end)
            if stuck >= 3 then
                if S.unstick then
                    local up = r.Position + dir * 14 + Vector3.new(0, 5, 0)
                    pcall(function() r.CFrame = CFrame.new(up) end)
                end
                stuck = 0
            end
        else
            stuck = 0
        end
        lastPos = r.Position
    end
    return false
end

-- Di chuyen theo che do da chon: walk / fly / tp
local function gotoPoint(target, stopDist)
    stopDist = stopDist or S.stopDist
    if not target or not pos() then return false end
    local d = dist(pos(), target)
    if d <= stopDist then return true end
    if S.moveMode == "tp" then
        tpTo(target)
        task.wait(0.15)
        return dist(pos(), target) <= stopDist + 12
    elseif S.moveMode == "fly" then
        local r = getRoot()
        if not r then return false end
        local t0 = os.clock()
        while os.clock() - t0 < S.walkTimeout do
            local rr = getRoot()
            if not rr then return false end
            local dd = dist(rr.Position, target)
            if dd <= stopDist then return true end
            local dir = (target - rr.Position).Unit
            pcall(function() rr.CFrame = CFrame.new(rr.Position + dir * math.min(dd, 18)) end)
            task.wait(0.05)
        end
        return false
    end
    return walkTo(target, stopDist)
end

-- Bay len / xuong (giu do cao)
local function flyStep(dy)
    local r = getRoot()
    if not r then return end
    pcall(function() r.CFrame = CFrame.new(r.Position + Vector3.new(0, dy, 0)) end)
end

--======================== ATTACK ==========================
local function equipWeapon(keyword)
    local c = getChar()
    if not c then return false end
    keyword = string.lower(keyword or "melee")
    local tool = c:FindFirstChildOfClass("Tool")
    if tool and string.find(string.lower(tool.Name), keyword, 1, true) then return true end
    local bp = LP:FindFirstChild("Backpack")
    if not bp then return false end
    for _, t in ipairs(bp:GetChildren()) do
        if t:IsA("Tool") and string.find(string.lower(t.Name), keyword, 1, true) then
            pcall(function() t.Parent = c end)
            task.wait(0.1)
            return true
        end
    end
    return false
end

local function attackOnce()
    local c = getChar()
    if not c then return end
    local tool = c:FindFirstChildOfClass("Tool")
    if tool then
        pcall(function() tool:Activate() end)
    else
        pcall(function() VirtualUser:ClickButton1(Vector2.new(0, 0)) end)
    end
end

--======================== ESP =============================
local function espFolder()
    if Esp.folder and Esp.folder.Parent then return Esp.folder end
    local parent
    if gethui then pcall(function() parent = gethui() end) end
    parent = parent or game:GetService("CoreGui")
    local f = Instance.new("Folder")
    f.Name = "ZakaHub_ESP"
    f.Parent = parent
    Esp.folder = f
    Esp.objs = {}
    return f
end

local function removeEsp(inst)
    local rec = Esp.objs[inst]
    if not rec then return end
    if rec.hl then pcall(function() rec.hl:Destroy() end) end
    if rec.bb then pcall(function() rec.bb:Destroy() end) end
    Esp.objs[inst] = nil
end

local function clearEsp()
    for inst in pairs(Esp.objs) do removeEsp(inst) end
    Esp.objs = {}
    if Esp.folder then pcall(function() Esp.folder:Destroy() end) end
    Esp.folder = nil
end

local ESP_COLORS = {
    enemy    = Color3.fromRGB(255, 70, 70),
    boss     = Color3.fromRGB(255, 140, 0),
    fruit    = Color3.fromRGB(120, 255, 120),
    chest    = Color3.fromRGB(255, 220, 60),
    egg      = Color3.fromRGB(160, 200, 255),
    seabest  = Color3.fromRGB(80, 200, 255),
    player   = Color3.fromRGB(230, 120, 255),
}

local function addEsp(inst, kind)
    if Esp.objs[inst] then return end
    local folder = espFolder()
    local col = ESP_COLORS[kind] or Color3.fromRGB(255, 255, 255)
    local hl = Instance.new("Highlight")
    hl.Name = "ZK_" .. kind
    hl.FillColor = col
    hl.OutlineColor = col
    hl.FillTransparency = 0.65
    hl.OutlineTransparency = 0
    hl.Adornee = inst
    hl.Parent = folder

    local bb
    if S.espNames then
        bb = Instance.new("BillboardGui")
        bb.Name = "ZK_name"
        bb.AlwaysOnTop = true
        bb.Size = UDim2.new(0, 160, 0, 34)
        bb.StudsOffset = Vector3.new(0, 3, 0)
        bb.Adornee = inst
        bb.Parent = folder
        local tl = Instance.new("TextLabel")
        tl.Name = "txt"
        tl.Size = UDim2.new(1, 0, 1, 0)
        tl.BackgroundTransparency = 1
        tl.TextScaled = true
        tl.Font = Enum.Font.GothamBold
        tl.TextColor3 = col
        tl.TextStrokeTransparency = 0.3
        tl.Text = inst.Name
        tl.Parent = bb
    end
    Esp.objs[inst] = { hl = hl, bb = bb, kind = kind }
end

-- Lay danh sach muc tieu theo loai
local function collectTargets(kind, rootPos, range)
    local out = {}
    if not rootPos then return out end
    local function isNpcLike(inst)
        return inst:FindFirstChildWhichIsA("ProximityPrompt", true) ~= nil
            or inst:FindFirstChildWhichIsA("ClickDetector", true) ~= nil
    end

    local function push(inst)
        -- NPC quest co prompt/click -> khong coi la quai de farm
        if (kind == "enemy" or kind == "boss" or kind == "seabest") and isNpcLike(inst) then return end
        local tp = inst:FindFirstChild("HumanoidRootPart") or inst:FindFirstChild("Head") or inst:FindFirstChild("Handle")
        if not tp then return end
        local d = dist(rootPos, tp.Position)
        if d <= range then table.insert(out, { inst = inst, d = d, p = tp.Position }) end
    end

    if kind == "player" then
        for _, pl in ipairs(Players:GetPlayers()) do
            if pl ~= LP and pl.Character then
                local h = pl.Character:FindFirstChildOfClass("Humanoid")
                if h and h.Health > 0 then push(pl.Character) end
            end
        end
        return out
    end

    local folders = {
        enemy   = { "Enemies", "Enemy" },
        boss    = { "Bosses", "Boss" },
        fruit   = { "Fruits", "Fruit" },
        chest   = { "Chests", "Chest" },
        egg     = { "Eggs", "Egg" },
        seabest = { "SeaBeasts", "SeaBeast" },
    }
    local names = {
        enemy   = { "Bandit", "Monkey", "Gorilla", "Pirate", "Brute", "Soldier", "Fishman", "Ninja", "Zombie", "Skeleton" },
        seabest = { "SeaBeast", "Sea Beast", "TerrorShark", "Terror Shark", "Leviathan", "Hydra" },
        boss    = { "Boss" },
    }

    for _, fname in ipairs(folders[kind] or {}) do
        local f = Workspace:FindFirstChild(fname, true)
        if f then
            for _, m in ipairs(f:GetChildren()) do
                if isAliveMob(m) then push(m) end
            end
        end
    end

    -- fallback: quet toan workspace theo ten
    local keys = names[kind]
    if keys then
        for _, obj in ipairs(Workspace:GetDescendants()) do
            if obj:IsA("Model") and obj ~= getChar() then
                local low = string.lower(obj.Name)
                for _, k in ipairs(keys) do
                    if string.find(low, string.lower(k), 1, true) then
                        if isAliveMob(obj) then push(obj) end
                        break
                    end
                end
            end
        end
    end
    return out
end

local function nearestTarget(kind, range)
    local list = collectTargets(kind, pos(), range or S.espRange)
    table.sort(list, function(a, b) return a.d < b.d end)
    return list[1] and list[1].inst or nil, list[1] and list[1].p or nil
end

-- Vong lap ESP: cap nhat 4 lan/giay
local function espTick()
    local kinds = { "enemy", "boss", "fruit", "chest", "egg", "seabest", "player" }
    local rp = pos()
    if not rp then return end

    local keep = {}
    for _, kind in ipairs(kinds) do
        if Toggle["esp_" .. kind] then
            local list = collectTargets(kind, rp, S.espRange)
            table.sort(list, function(a, b) return a.d < b.d end)
            for i, item in ipairs(list) do
                if i <= S.espMax then
                    if not Esp.objs[item.inst] then addEsp(item.inst, kind) end
                    keep[item.inst] = true
                    local rec = Esp.objs[item.inst]
                    if rec and rec.bb then
                        local tl = rec.bb:FindFirstChild("txt")
                        if tl then
                            tl.Text = string.format("%s [%d]", item.inst.Name, math.floor(item.d))
                        end
                    end
                end
            end
        end
    end
    for inst, rec in pairs(Esp.objs) do
        if not keep[inst] or not inst.Parent then removeEsp(inst) end
    end
end

--====================== REMOTES ===========================
local function commF()
    local rs = ReplicatedStorage:FindFirstChild("Remotes")
    local r = rs and rs:FindFirstChild("CommF_")
    return r
end

local function invoke(...)
    local r = commF()
    if not r then return false, "khong tim thay CommF_" end
    local args = { ... }
    local ok, res = pcall(function() return r:InvokeServer(unpack(args)) end)
    if not ok then return false, res end
    return true, res
end

local function fireRemote(remoteName, ...)
    local rs = ReplicatedStorage
    local r = rs:FindFirstChild(remoteName, true)
    if not r then return false end
    local args = { ... }
    local ok = pcall(function() r:FireServer(unpack(args)) end)
    return ok
end

--====================== QUEST DATA ========================
-- ID quest thay doi theo ban update. Dung bang nay lam goi y,
-- sai thi bat "Hoc quest ID" roi nhan quest bang tay 1 lan.
local QUEST_DB = {
    -- Sea 1
    { id = "BanditQuest1",       npc = "Bandit",        mob = "Bandit",        amount = 5,  sea = 1 },
    { id = "MonkeyQuest1",       npc = "Monkey",        mob = "Monkey",        amount = 6,  sea = 1 },
    { id = "GorillaQuest1",      npc = "Gorilla",       mob = "Gorilla",       amount = 7,  sea = 1 },
    { id = "PirateQuest1",       npc = "Pirate",        mob = "Pirate",        amount = 8,  sea = 1 },
    { id = "BruteQuest1",        npc = "Brute",         mob = "Brute",         amount = 9,  sea = 1 },
    { id = "SnowBanditQuest1",   npc = "Snow Bandit",   mob = "Snow Bandit",   amount = 10, sea = 1 },
    { id = "SnowmanQuest1",      npc = "Snowman",       mob = "Snowman",       amount = 11, sea = 1 },
    -- Sea 2
    { id = "Area1Quest",         npc = "Area 1",        mob = "Raider",        amount = 12, sea = 2 },
    { id = "Area2Quest",         npc = "Area 2",        mob = "Mercenary",     amount = 14, sea = 2 },
    { id = "MarineQuest2",       npc = "Marine",        mob = "Marine",        amount = 15, sea = 2 },
    { id = "SkyQuest",           npc = "Sky",           mob = "Sky Bandit",    amount = 16, sea = 2 },
    { id = "PrisonerQuest",      npc = "Prisoner",      mob = "Prisoner",      amount = 18, sea = 2 },
    -- Sea 3
    { id = "FishmanQuest",       npc = "Fishman",       mob = "Fishman",       amount = 20, sea = 3 },
    { id = "MagmaQuest",         npc = "Magma Ninja",   mob = "Magma Ninja",   amount = 22, sea = 3 },
    { id = "HauntedQuest1",      npc = "Haunted",       mob = "Zombie",        amount = 24, sea = 3 },
    { id = "IceQuest",           npc = "Ice",           mob = "Ice",           amount = 26, sea = 3 },
    { id = "CakeQuest",          npc = "Cake",          mob = "Cake",          amount = 28, sea = 3 },
}

local function findNpc(name)
    if not name or name == "" then return nil end
    local low = string.lower(name)
    local best, bestScore = nil, -1
    for _, obj in ipairs(Workspace:GetDescendants()) do
        if obj:IsA("Model") and string.find(string.lower(obj.Name), low, 1, true) then
            local score = 0
            if obj:FindFirstChildOfClass("Humanoid") then score = score + 1 end
            if obj:FindFirstChildWhichIsA("ProximityPrompt", true) then score = score + 2 end
            if obj:FindFirstChildWhichIsA("ClickDetector", true) then score = score + 2 end
            local root = obj:FindFirstChild("HumanoidRootPart") or obj:FindFirstChild("Head")
            if root and pos() then
                local d = dist(pos(), root.Position)
                if d < 400 then score = score + 1 end
            end
            if score > bestScore then best, bestScore = obj, score end
        end
    end
    if not best then return nil end
    return best, best:FindFirstChild("HumanoidRootPart") or best:FindFirstChild("Head")
end

--==================== LEARN QUEST ID ======================
-- Hook CommF_ de ghi lai ID quest khi ban nhan quest bang tay
local function startLearn()
    if Quest.learning then return end
    Quest.learning = true
    local r = commF()
    if not r then
        Quest.learning = false
        logErr("Khong thay CommF_ - khong hook duoc")
        return
    end
    if hookfunction then
        local old = r.InvokeServer
        local new
        new = hookfunction(old, function(self, ...)
            local args = { ... }
            if args[1] == "StartQuest" then
                table.insert(Quest.learned, { id = args[2], num = args[3] })
                log(string.format("Hoc duoc quest: %s  (so %s)", tostring(args[2]), tostring(args[3])))
                hud("Hoc quest: " .. tostring(args[2]))
            end
            return old(self, ...)
        end)
        Quest.learning = false
        if new then log("Dang hoc quest ID - nhan quest bang tay 1 lan") end
    else
        Quest.learning = false
        logErr("Executor khong ho tro hookfunction - dung bang co san + nhap tay")
    end
end

--====================== QUEST LOOP ========================
local function questPick(idx)
    local q = QUEST_DB[idx]
    return q
end

local function nextQuest()
    Quest.idx = Quest.idx + 1
    if Quest.idx > #Quest.list then Quest.idx = 1 end
    return Quest.list[Quest.idx]
end

local function claimQuest(npcModel)
    -- Thu lan luot nhieu cach
    local ok, res = invoke("CompleteQuest")
    if ok then return true, "CommF_:CompleteQuest" end
    local ok2 = invoke("ClaimQuest")
    if ok2 then return true, "CommF_:ClaimQuest" end
    if npcModel then
        local prompt = npcModel:FindFirstChildWhichIsA("ProximityPrompt", true)
        if prompt then
            pcall(function() prompt:InputHoldBegin(); prompt:InputHoldEnd() end)
            return true, "ProximityPrompt"
        end
        local cd = npcModel:FindFirstChildWhichIsA("ClickDetector", true)
        if cd then
            pcall(function() fireclickdetector(cd) end)
            pcall(function() cd:FireServer() end)
            return true, "ClickDetector"
        end
    end
    return false, "khong tra duoc (server khong nhan)"
end

local function expValue()
    local d = LP:FindFirstChild("Data")
    local e = d and d:FindFirstChild("Exp")
    return e and e.Value or nil
end

local function stopQuestLoop()
    Quest.loopOn = false
    Quest.state = "IDLE"
    log("Auto quest: DUNG")
end

local function startQuestLoop()
    if #Quest.list == 0 then
        for _, q in ipairs(QUEST_DB) do table.insert(Quest.list, q) end
    end
    if #Quest.list == 0 then logErr("Chua co quest nao trong danh sach"); return end
    if Quest.loopOn then return end
    Quest.loopOn = true
    Quest.idx = 0
    log("Auto quest: CHAY (vong: nhan -> farm -> ve NPC tra -> quest ke)")

    task.spawn(function()
        while Quest.loopOn and S.running do
            local q = nextQuest()
            if not q then break end

            -- 1) Tim NPC quest
            Quest.state = "TIM NPC"
            local npcModel, npcPart = findNpc(q.npc)
            if not (npcPart or Quest.npcPos) then
                logErr("Khong tim thay NPC " .. tostring(q.npc) .. " - bo qua")
                task.wait(1)
            else
                local npcPos = npcPart and npcPart.Position or Quest.npcPos
                Quest.npcPos = npcPos
                Quest.npcName = q.npc

                -- 2) Di toi NPC (di bo / bay / tp theo che do)
                Quest.state = "TOI NPC (" .. tostring(q.npc) .. ")"
                log("-> Toi NPC " .. tostring(q.npc) .. " [" .. S.moveMode .. "]")
                gotoPoint(npcPos, 10)

                -- 3) Nhan quest
                Quest.state = "NHAN QUEST"
                local expBefore = expValue()
                local ok = invoke("StartQuest", q.id, q.amount)
                if not ok then ok = invoke("StartQuest", q.id) end
                if not ok then
                    -- thu bam prompt/click tren NPC
                    if npcModel then
                        local prompt = npcModel:FindFirstChildWhichIsA("ProximityPrompt", true)
                        if prompt then pcall(function() prompt:InputHoldBegin(); prompt:InputHoldEnd() end) end
                        local cd = npcModel:FindFirstChildWhichIsA("ClickDetector", true)
                        if cd then pcall(function() fireclickdetector(cd) end) end
                    end
                end
                task.wait(1.2)

                -- 4) Farm dung ten quai
                Quest.state = "FARM " .. tostring(q.mob)
                Quest.mobName = q.mob
                Quest.amount = q.amount or 10
                Quest.kills = 0
                local farmStart = os.clock()
                local lastKillCheck = os.clock()

                while Quest.loopOn and S.running do
                    if os.clock() - farmStart > (Quest.amount * 25 + 60) then
                        logErr("Farm qua lau - di tra quest")
                        break
                    end
                    local target, tpos = nearestTarget("enemy", S.espRange)
                    -- uu tien dung ten quai cua quest
                    local list = collectTargets("enemy", pos(), S.espRange)
                    for _, it in ipairs(list) do
                        if string.find(string.lower(it.inst.Name), string.lower(Quest.mobName), 1, true) then
                            target, tpos = it.inst, it.p
                            break
                        end
                    end
                    if not target then
                        Quest.state = "TIM QUAI " .. tostring(Quest.mobName)
                        task.wait(0.8)
                        farmStart = farmStart + 0.4
                    else
                        local d = dist(pos(), tpos)
                        if d > 14 then
                            gotoPoint(tpos, 10)
                        else
                            attackOnce()
                        end
                        -- dem kill: quai chet / bien mat
                        if not target.Parent or not isAliveMob(target) then
                            Quest.kills = Quest.kills + 1
                            log(string.format("Kill %d/%d", Quest.kills, Quest.amount))
                            task.wait(0.2)
                            if Quest.kills >= Quest.amount then break end
                        end
                    end
                    task.wait(0.15)
                end

                -- 5) BAY VE NPC TRA QUEST
                if Quest.loopOn then
                    Quest.state = "VE NPC TRA"
                    log("<- Quay ve NPC " .. tostring(q.npc) .. " de tra quest [" .. S.moveMode .. "]")
                    local nm, np = findNpc(q.npc)
                    local back = (np and np.Position) or Quest.npcPos
                    if back then
                        gotoPoint(back, 9)
                        task.wait(0.4)
                    end

                    -- 6) Tra quest (thu 3 cach)
                    Quest.state = "TRA QUEST"
                    local expBefore2 = expValue()
                    local done, how = claimQuest(nm)
                    task.wait(1.2)
                    local expAfter = expValue()
                    if expAfter and expBefore2 and expAfter ~= expBefore2 then
                        log("Tra quest OK (" .. tostring(how) .. ") - exp tang")
                    elseif done then
                        log("Da gui tra quest (" .. tostring(how) .. ")")
                    else
                        logErr("Tra quest that bai - thu lai sau 3s")
                        task.wait(3)
                        claimQuest(nm)
                    end
                end
            end
            task.wait(0.6)
        end
        Quest.state = "IDLE"
    end)
end

--====================== ROUTE RUNNER ======================
local function routeAddCurrent(name)
    local p = pos()
    if not p then return end
    table.insert(Route.list, {
        name = name or ("Diem " .. (#Route.list + 1)),
        pos = Vector3.new(p.X, p.Y, p.Z),
        wait = Route.waitAt,
    })
    log(string.format("Them diem %d: %s", #Route.list, name or ""))
end

local function routeAddName(name)
    local m, part = findNpc(name)
    if not part then logErr("Khong thay vat the ten " .. tostring(name)); return end
    table.insert(Route.list, { name = name, pos = part.Position, wait = Route.waitAt })
    log("Them diem: " .. tostring(name))
end

local function routeClear()
    Route.list = {}
    Route.idx = 0
    log("Da xoa route")
end

local function routeStop()
    Route.running = false
    log("Route: DUNG")
end

local function routeStart()
    if #Route.list == 0 then logErr("Route rong - them diem truoc"); return end
    if Route.running then return end
    Route.running = true
    log("Route: CHAY " .. #Route.list .. " diem [" .. S.moveMode .. "]")
    task.spawn(function()
        repeat
            for i, wp in ipairs(Route.list) do
                if not Route.running or not S.running then break end
                Route.idx = i
                log(string.format("Route %d/%d: %s", i, #Route.list, wp.name))
                gotoPoint(wp.pos, 8)
                local t0 = os.clock()
                while Route.running and os.clock() - t0 < (wp.wait or 2) do task.wait(0.2) end
            end
        until not Route.loop or not Route.running or not S.running
        Route.running = false
        log("Route: xong")
    end)
end

--====================== MISC FEATURES =====================
local noclipOn = false
local function noclipLoop()
    while S.running and noclipOn do
        local c = getChar()
        if c then
            for _, p in ipairs(c:GetDescendants()) do
                if p:IsA("BasePart") and p.CanCollide then p.CanCollide = false end
            end
        end
        task.wait(0.25)
    end
end

local function setNoclip(on)
    noclipOn = on
    if on then
        task.spawn(noclipLoop)
    else
        local c = getChar()
        if c then
            for _, p in ipairs(c:GetDescendants()) do
                if p:IsA("BasePart") then p.CanCollide = true end
            end
        end
    end
end

local lightBackup = nil
local function setFullBright(on)
    if on then
        if not lightBackup then
            lightBackup = {
                Brightness = Lighting.Brightness,
                Ambient = Lighting.Ambient,
                OutdoorAmbient = Lighting.OutdoorAmbient,
                FogEnd = Lighting.FogEnd,
                ClockTime = Lighting.ClockTime,
            }
        end
        Lighting.Brightness = 3
        Lighting.Ambient = Color3.fromRGB(180, 180, 180)
        Lighting.OutdoorAmbient = Color3.fromRGB(180, 180, 180)
        Lighting.FogEnd = 1e6
        Lighting.ClockTime = 14
    elseif lightBackup then
        Lighting.Brightness = lightBackup.Brightness
        Lighting.Ambient = lightBackup.Ambient
        Lighting.OutdoorAmbient = lightBackup.OutdoorAmbient
        Lighting.FogEnd = lightBackup.FogEnd
        Lighting.ClockTime = lightBackup.ClockTime
        lightBackup = nil
    end
end

local function antiAfk()
    local ok = pcall(function()
        LP.Idled:Connect(function()
            pcall(function() VirtualUser:CaptureController() end)
            pcall(function() VirtualUser:ClickButton2(Vector2.new()) end)
        end)
    end)
    if ok then log("Anti-AFK: bat") else logErr("Anti-AFK khong gan duoc") end
end

local function serverHop()
    local http = game:GetService("HttpService")
    local ok, res = pcall(function()
        return game:HttpGet("https://games.roblox.com/v1/games/" .. tostring(game.PlaceId) .. "/servers/Public?sortOrder=Asc&limit=100")
    end)
    if not ok then logErr("Khong lay duoc danh sach server"); return end
    local dec = pcall(function() return http:JSONDecode(res) end)
    local data = dec and http:JSONDecode(res) or nil
    if data and data.data then
        for _, srv in ipairs(data.data) do
            if srv.playing < srv.maxPlayers and srv.id ~= game.JobId then
                pcall(function()
                    game:GetService("TeleportService"):TeleportToPlaceInstance(game.PlaceId, srv.id, LP)
                end)
                log("Dang chuyen server...")
                return
            end
        end
    end
    logErr("Khong tim thay server trong")
end

local function chatSpam(text, times)
    times = times or 3
    task.spawn(function()
        for i = 1, times do
            if not S.running then break end
            pcall(function()
                local ev = ReplicatedStorage:FindFirstChild("DefaultChatSystemChatEvents")
                local say = ev and ev:FindFirstChild("SayMessageRequest")
                if say then say:FireServer(text, "All") end
            end)
            task.wait(1)
        end
    end)
end

local function scanRemotes()
    local rs = ReplicatedStorage
    local names = {}
    for _, obj in ipairs(rs:GetDescendants()) do
        if obj:IsA("RemoteEvent") or obj:IsA("RemoteFunction") then
            table.insert(names, obj.Name)
        end
    end
    log("Remote (" .. #names .. "): " .. table.concat(names, ", "))
end

local function scanMobs()
    local names = {}
    local seen = {}
    for _, obj in ipairs(Workspace:GetDescendants()) do
        if obj:IsA("Model") and obj:FindFirstChildOfClass("Humanoid") then
            if not seen[obj.Name] then
                seen[obj.Name] = true
                table.insert(names, obj.Name)
            end
        end
    end
    table.sort(names)
    log("Quai/NPC (" .. #names .. "): " .. table.concat(names, ", "))
end

local function scanNearby()
    local p = pos()
    if not p then return end
    local out = {}
    for _, obj in ipairs(Workspace:GetDescendants()) do
        if obj:IsA("Model") then
            local part = obj:FindFirstChild("HumanoidRootPart") or obj:FindFirstChild("Head")
            if part then
                local d = dist(p, part.Position)
                if d < 150 then table.insert(out, string.format("%s(%dm)", obj.Name, math.floor(d))) end
            end
        end
    end
    log("Gan day: " .. table.concat(out, ", "))
end


--==================== FEATURE REGISTRY ====================
local function feat(cat, key, label, kind, default, run)
    table.insert(FEAT, { cat = cat, key = key, label = label, kind = kind, default = default, run = run })
end

-- ---------- Farm loop dung chung ----------
local function farmLoop(key, kind, range)
    task.spawn(function()
        while S.running and Toggle[key] do
            local t, p = nearestTarget(kind, range or S.espRange)
            if t and p then
                local r = getRoot()
                if r and dist(r.Position, p) > 12 then
                    gotoPoint(p, 8)
                else
                    attackOnce()
                end
            else
                task.wait(0.6)
            end
            task.wait(S.attackRate)
        end
    end)
end

-- ---------- NHAN VAT ----------
feat("NHAN VAT", "speed", "Toc do chay", "number", 55, function(v) setSpeed(tonumber(v) or 55) end)
feat("NHAN VAT", "jump", "Suc nhay", "number", 120, function(v) setJump(tonumber(v) or 120) end)
feat("NHAN VAT", "noclip", "Xuyen vat the (noclip)", "toggle", false, function(on) setNoclip(on) end)
feat("NHAN VAT", "bright", "Lam sang map", "toggle", false, function(on) setFullBright(on) end)
feat("NHAN VAT", "infjump", "Nhay vo han", "toggle", false, function(on)
    if not on then return end
    task.spawn(function()
        while S.running and Toggle["infjump"] do
            local h = getHum()
            if h then pcall(function() h.Jump = true end) end
            task.wait(0.1)
        end
    end)
end)
feat("NHAN VAT", "flyup", "Bay len 20 stud", "button", nil, function() flyStep(20) end)
feat("NHAN VAT", "flydown", "Ha xuong 20 stud", "button", nil, function() flyStep(-20) end)
feat("NHAN VAT", "savepos", "Luu vi tri hien tai", "button", nil, function()
    Saved.pos = pos(); log("Da luu vi tri")
end)
feat("NHAN VAT", "backpos", "Quay ve vi tri da luu", "button", nil, function()
    if Saved.pos then gotoPoint(Saved.pos, 5) else logErr("Chua luu vi tri") end
end)
feat("NHAN VAT", "tpname", "Bay toi theo ten (go ten vao o duoi)", "text", "", function(v)
    local _, part = findNpc(v)
    if part then gotoPoint(part.Position, 8) else logErr("Khong thay: " .. tostring(v)) end
end)
feat("NHAN VAT", "tpcoord", "Bay toi toa do x,y,z", "text", "", function(v)
    local x, y, z = string.match(tostring(v), "([%d%.%-]+)[,%s]+([%d%.%-]+)[,%s]+([%d%.%-]+)")
    if x then gotoPoint(Vector3.new(tonumber(x), tonumber(y), tonumber(z)), 5)
    else logErr("Sai cu phap, vi du: 100,20,300") end
end)

-- ---------- DI CHUYEN ----------
feat("DI CHUYEN", "mode_walk", "Che do: DI BO tung chang", "button", nil, function()
    S.moveMode = "walk"; log("Che do di chuyen: DI BO (khong teleport)")
end)
feat("DI CHUYEN", "mode_fly", "Che do: BAY", "button", nil, function()
    S.moveMode = "fly"; log("Che do di chuyen: BAY")
end)
feat("DI CHUYEN", "mode_tp", "Che do: TELEPORT", "button", nil, function()
    S.moveMode = "tp"; log("Che do di chuyen: TELEPORT")
end)
feat("DI CHUYEN", "walkspeed2", "Toc do di bo (studs/s)", "number", 55, function(v)
    S.walkSpeed = tonumber(v) or 55
    setSpeed(S.walkSpeed)
end)
feat("DI CHUYEN", "unstick", "Tu nhay / go ket khi di bo", "toggle", true, function(on) S.unstick = on end)

-- ---------- ESP ----------
feat("ESP", "esp_enemy", "ESP quai", "toggle", false, nil)
feat("ESP", "esp_boss", "ESP boss", "toggle", false, nil)
feat("ESP", "esp_fruit", "ESP trai", "toggle", false, nil)
feat("ESP", "esp_chest", "ESP ruong", "toggle", false, nil)
feat("ESP", "esp_egg", "ESP trung", "toggle", false, nil)
feat("ESP", "esp_seabest", "ESP sinh vat bien", "toggle", false, nil)
feat("ESP", "esp_player", "ESP nguoi choi", "toggle", false, nil)
feat("ESP", "esprange", "Tam ESP", "number", 600, function(v) S.espRange = tonumber(v) or 600 end)
feat("ESP", "espmax", "So muc ESP toi da", "number", 40, function(v) S.espMax = tonumber(v) or 40 end)
feat("ESP", "espclear", "Xoa ESP + tat het nut ESP", "button", nil, function()
    for _, k in ipairs({ "esp_enemy", "esp_boss", "esp_fruit", "esp_chest", "esp_egg", "esp_seabest", "esp_player" }) do
        Toggle[k] = false
    end
    clearEsp(); log("Da xoa ESP")
    if _G.ZAKA_GUI then pcall(_G.ZAKA_GUI.redraw) end
end)

-- ---------- FARM ----------
feat("FARM", "farm", "Farm quai gan nhat", "toggle", false, function(on)
    if on then farmLoop("farm", "enemy") end
end)
feat("FARM", "farmboss", "Farm boss", "toggle", false, function(on)
    if on then farmLoop("farmboss", "boss") end
end)
feat("FARM", "seabest", "San sinh vat bien", "toggle", false, function(on)
    if on then farmLoop("seabest", "seabest") end
end)
feat("FARM", "chestsniper", "Bay toi ruong", "toggle", false, function(on)
    if on then farmLoop("chestsniper", "chest") end
end)
feat("FARM", "fruitsniper", "Bay toi trai", "toggle", false, function(on)
    if on then farmLoop("fruitsniper", "fruit") end
end)
feat("FARM", "eggsniper", "Bay toi trung", "toggle", false, function(on)
    if on then farmLoop("eggsniper", "egg") end
end)
feat("FARM", "bounty", "San nguoi choi (bounty)", "toggle", false, function(on)
    if on then farmLoop("bounty", "player") end
end)
feat("FARM", "fastatk", "Fast attack", "toggle", false, function(on)
    if not on then return end
    task.spawn(function()
        while S.running and Toggle["fastatk"] do
            attackOnce(); task.wait(0.05)
        end
    end)
end)
feat("FARM", "kaura", "Kill aura (danh quanh minh)", "toggle", false, function(on)
    if not on then return end
    task.spawn(function()
        while S.running and Toggle["kaura"] do
            local list = collectTargets("enemy", pos(), 25)
            for _, it in ipairs(list) do
                if it and it.inst then attackOnce() end
            end
            task.wait(0.08)
        end
    end)
end)
feat("FARM", "mastery", "Auto mastery (dung yen danh)", "toggle", false, function(on)
    if on then farmLoop("mastery", "enemy", 20) end
end)
feat("FARM", "elitehunter", "Elite Hunter (nhan quest)", "button", nil, function()
    local ok, res = invoke("StartQuest", "EliteHunter", 1)
    log("Elite Hunter: " .. tostring(ok) .. " / " .. tostring(res))
end)
feat("FARM", "saber", "Farm Saber Expert", "button", nil, function()
    local _, p = findNpc("Saber Expert")
    if p then gotoPoint(p.Position, 10); log("Toi Saber Expert") else logErr("Khong thay Saber Expert") end
end)

-- ---------- QUEST ----------
feat("QUEST", "queston", "AUTO QUEST (nhan -> farm -> ve tra)", "toggle", false, function(on)
    if on then startQuestLoop() else stopQuestLoop() end
end)
feat("QUEST", "queststatus", "Xem trang thai quest", "button", nil, function()
    log(string.format("Quest: %s | quest %d/%d | kill %d/%d | mob %s",
        Quest.state, Quest.idx, #Quest.list, Quest.kills, Quest.amount, tostring(Quest.mobName)))
end)
feat("QUEST", "learnid", "Hoc quest ID (nhan quest tay 1 lan)", "button", nil, function()
    startLearn()
end)
feat("QUEST", "showlearned", "Xem ID da hoc", "button", nil, function()
    if #Quest.learned == 0 then log("Chua hoc duoc ID nao") return end
    for i, q in ipairs(Quest.learned) do
        log(string.format("%d. %s (so %s)", i, tostring(q.id), tostring(q.num)))
    end
end)
feat("QUEST", "claimnow", "Tra quest ngay (ve NPC)", "button", nil, function()
    local nm = Quest.npcName and findNpc(Quest.npcName) or nil
    if Quest.npcPos then gotoPoint(Quest.npcPos, 9) end
    local ok, how = claimQuest(nm)
    log("Tra quest: " .. tostring(ok) .. " (" .. tostring(how) .. ")")
end)
feat("QUEST", "tonpc", "Bay toi NPC quest (go ten)", "text", "", function(v)
    local _, p = findNpc(v)
    if p then gotoPoint(p.Position, 9) else logErr("Khong thay NPC: " .. tostring(v)) end
end)
feat("QUEST", "addquest", "Them quest: id|tenquai|soLuong", "text", "", function(v)
    local id, mob, amt = string.match(tostring(v), "([^|]+)|([^|]+)|?(%d*)")
    if id and mob then
        table.insert(Quest.list, { id = id, npc = mob, mob = mob, amount = tonumber(amt) or 10 })
        log("Da them quest " .. id)
    else
        logErr("Cu phap: BanditQuest1|Bandit|5")
    end
end)

-- ---------- ROUTE ----------
feat("ROUTE", "routeadd", "Them diem dang dung", "button", nil, function() routeAddCurrent() end)
feat("ROUTE", "routeaddname", "Them diem theo ten", "text", "", function(v) routeAddName(v) end)
feat("ROUTE", "routelist", "Xem danh sach diem", "button", nil, function()
    if #Route.list == 0 then log("Route rong") return end
    for i, wp in ipairs(Route.list) do
        log(string.format("%d. %s (%.0f, %.0f, %.0f)", i, wp.name, wp.pos.X, wp.pos.Y, wp.pos.Z))
    end
end)
feat("ROUTE", "routeclear", "Xoa route", "button", nil, function() routeClear() end)
feat("ROUTE", "routeon", "CHAY ROUTE (di tung diem)", "toggle", false, function(on)
    if on then routeStart() else routeStop() end
end)
feat("ROUTE", "routeloop", "Lap lai route", "toggle", false, function(on) Route.loop = on end)
feat("ROUTE", "routewait", "Dung lai moi diem (giay)", "number", 2, function(v) Route.waitAt = tonumber(v) or 2 end)

-- ---------- CHIEN DAU ----------
feat("CHIEN DAU", "aimbot", "Aimbot (khoa camera vao muc tieu)", "toggle", false, function(on)
    if not on then return end
    task.spawn(function()
        local cam = Workspace.CurrentCamera
        while S.running and Toggle["aimbot"] do
            local t = nearestTarget("enemy", S.espRange)
            if t then
                local head = t:FindFirstChild("Head") or t:FindFirstChild("HumanoidRootPart")
                if head and cam then
                    pcall(function()
                        cam.CFrame = CFrame.new(cam.CFrame.Position, head.Position)
                    end)
                end
            end
            task.wait(0.05)
        end
    end)
end)
feat("CHIEN DAU", "aimname", "Chi aim quai ten...", "text", "", function(v)
    local list = collectTargets("enemy", pos(), S.espRange)
    for _, it in ipairs(list) do
        if string.find(string.lower(it.inst.Name), string.lower(v), 1, true) then
            gotoPoint(it.p, 10); log("Toi " .. it.inst.Name); return
        end
    end
    logErr("Khong thay quai ten " .. tostring(v))
end)
feat("CHIEN DAU", "equip", "Trang bi vu khi (ten)", "text", "Sword", function(v)
    if equipWeapon(v) then log("Da trang bi " .. tostring(v)) else logErr("Khong co " .. tostring(v)) end
end)
feat("CHIEN DAU", "ken", "Auto Ken (tu do don)", "toggle", false, function(on)
    if on then log("Ken: " .. tostring(invoke("Ken"))) end
end)
feat("CHIEN DAU", "buso", "Auto Buso (haki vu trang)", "toggle", false, function(on)
    if on then log("Buso: " .. tostring(invoke("Buso"))) end
end)
feat("CHIEN DAU", "skill", "Spam skill (Z X C V)", "toggle", false, function(on)
    if not on then return end
    task.spawn(function()
        while S.running and Toggle["skill"] do
            for _, k in ipairs({ "z", "x", "c", "v" }) do
                pcall(function() VirtualUser:KeyPress(k) end)
                task.wait(0.1)
            end
            task.wait(0.2)
        end
    end)
end)

-- ---------- TIEN TRINH ----------
feat("TIEN TRINH", "geppo", "Mua Geppo", "button", nil, function() log("Geppo: " .. tostring(invoke("BuyHaki", "Geppo"))) end)
feat("TIEN TRINH", "busomua", "Mua Buso", "button", nil, function() log("Buso: " .. tostring(invoke("BuyHaki", "Buso"))) end)
feat("TIEN TRINH", "soru", "Mua Soru", "button", nil, function() log("Soru: " .. tostring(invoke("BuyHaki", "Soru"))) end)
feat("TIEN TRINH", "kenmua", "Mua Ken", "button", nil, function() log("Ken: " .. tostring(invoke("BuyHaki", "Ken"))) end)
feat("TIEN TRINH", "superhuman", "Hoc Superhuman", "button", nil, function() log("SH: " .. tostring(invoke("BlackbeardReward", "Superhuman", "1"))) end)
feat("TIEN TRINH", "buyfruit", "Mua trai random (Cousin)", "button", nil, function() log("Mua trai: " .. tostring(invoke("Cousin", "Buy"))) end)
feat("TIEN TRINH", "storefruit", "Cat trai vao kho", "button", nil, function() log("Cat trai: " .. tostring(invoke("StoreFruit", "Store"))) end)
feat("TIEN TRINH", "equipfruit", "Trang bi trai (ten)", "text", "", function(v)
    log("Trang bi: " .. tostring(invoke("EquipFruit", v)))
end)
feat("TIEN TRINH", "awaken", "Thu thuc tinh trai", "button", nil, function() log("Awaken: " .. tostring(invoke("AwakenFruit"))) end)

-- ---------- TELEPORT ----------
local TP_LIST = {
    { "Fruit Dealer", "Blox Fruit Dealer" },
    { "Sword Dealer", "Sword Dealer" },
    { "Gun Dealer", "Gun Dealer" },
    { "Haki", "Haki" },
    { "Blacksmith", "Blacksmith" },
    { "Cake Prince", "Cake Prince" },
    { "Dough King", "Dough King" },
    { "Kitsune", "Kitsune" },
}
for _, item in ipairs(TP_LIST) do
    feat("TELEPORT", "tp_" .. item[1], "Toi " .. item[1], "button", nil, function()
        local _, p = findNpc(item[2])
        if p then gotoPoint(p.Position, 8); log("Toi " .. item[1]) else logErr("Khong thay " .. item[1]) end
    end)
end
feat("TELEPORT", "rejoin", "Vao lai server", "button", nil, function()
    pcall(function() game:GetService("TeleportService"):Teleport(game.PlaceId, LP) end)
end)
feat("TELEPORT", "hop", "Doi server (hop)", "button", nil, function() serverHop() end)

-- ---------- TIEN ICH ----------
feat("TIEN ICH", "chatter", "Spam chat (noi dung)", "text", "hello", function(v)
    chatSpam(v, 3)
end)
feat("TIEN ICH", "scanremote", "Quet ten remote", "button", nil, function() scanRemotes() end)
feat("TIEN ICH", "scanmob", "Quet ten quai / NPC", "button", nil, function() scanMobs() end)
feat("TIEN ICH", "scannear", "Quet vat the gan day", "button", nil, function() scanNearby() end)
feat("TIEN ICH", "clearall", "Tat toan bo tinh nang", "button", nil, function()
    for k in pairs(Toggle) do Toggle[k] = false end
    clearEsp()
    stopQuestLoop()
    S.running = true
    log("Da tat het tinh nang")
    if _G.ZAKA_GUI then pcall(_G.ZAKA_GUI.redraw) end
end)
feat("TIEN ICH", "unload", "GO SCRIPT (don sach)", "button", nil, function()
    S.running = false
    Toggle = {}
    clearEsp()
    noclipOn = false
    setFullBright(false)
    local c = getChar()
    if c then
        local h = c:FindFirstChildOfClass("Humanoid")
        if h then h.WalkSpeed = 16; h.JumpPower = 50 end
        for _, p in ipairs(c:GetDescendants()) do
            if p:IsA("BasePart") then p.CanCollide = true end
        end
    end
    if _G.ZAKA_GUI and _G.ZAKA_GUI.gui then pcall(function() _G.ZAKA_GUI.gui:Destroy() end) end
    log("Da go script")
end)


--========================= GUI ============================
local GUI = { gui = nil, body = nil, scroll = nil, rows = {}, status = nil, logPanel = nil }
_G.ZAKA_GUI = GUI

local function new(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props or {}) do
        pcall(function() o[k] = v end)
    end
    if parent then pcall(function() o.Parent = parent end) end
    return o
end

local function corner(parent, r)
    new("UICorner", { CornerRadius = UDim.new(0, r or 8) }, parent)
end

local function dragBar(bar, target)
    local dragging, startPos, startInput
    bar.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            startInput = input.Position
            startPos = target.Position
        end
    end)
    bar.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
            local delta = input.Position - startInput
            target.Position = UDim2.new(
                startPos.X.Scale, startPos.X.Offset + delta.X,
                startPos.Y.Scale, startPos.Y.Offset + delta.Y
            )
        end
    end)
    UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end)
end

local function buildGUI()
    local parent
    if gethui then pcall(function() parent = gethui() end) end
    if not parent then
        pcall(function() parent = game:GetService("CoreGui") end)
    end
    if not parent then parent = LP:WaitForChild("PlayerGui") end

    local sg = new("ScreenGui", {
        Name = "ZakaHubVI",
        ResetOnSpawn = false,
        ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
        IgnoreGuiInset = true,
    }, parent)

    local root = new("Frame", {
        Name = "Main",
        Size = UDim2.new(0, 330, 0, 440),
        Position = UDim2.new(0, 8, 0, 80),
        BackgroundColor3 = Color3.fromRGB(20, 20, 26),
        BorderSizePixel = 0,
        Active = true,
    }, sg)
    corner(root, 14)

    local scale = new("UIScale", {}, root)
    local function fit()
        local vp = Workspace.CurrentCamera and Workspace.CurrentCamera.ViewportSize or Vector2.new(400, 800)
        local s = math.min(1, math.max(0.62, vp.X / 380))
        scale.Scale = s
    end
    fit()
    pcall(function() Workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(fit) end)

    local header = new("Frame", {
        Name = "Header",
        Size = UDim2.new(1, 0, 0, 40),
        BackgroundColor3 = Color3.fromRGB(30, 30, 40),
        BorderSizePixel = 0,
    }, root)
    corner(header, 14)

    new("TextLabel", {
        Name = "Title",
        Size = UDim2.new(1, -90, 1, 0),
        Position = UDim2.new(0, 12, 0, 0),
        BackgroundTransparency = 1,
        Text = "ZakaHub VI  v" .. S.ver,
        TextColor3 = Color3.fromRGB(235, 235, 245),
        TextXAlignment = Enum.TextXAlignment.Left,
        Font = Enum.Font.GothamBold,
        TextSize = 15,
    }, header)

    local minBtn = new("TextButton", {
        Name = "Min",
        Size = UDim2.new(0, 34, 0, 28),
        Position = UDim2.new(1, -40, 0, 6),
        BackgroundColor3 = Color3.fromRGB(60, 60, 75),
        Text = "ZK",
        TextColor3 = Color3.fromRGB(255, 255, 255),
        Font = Enum.Font.GothamBold,
        TextSize = 12,
        BorderSizePixel = 0,
    }, header)
    corner(minBtn, 8)

    local body = new("Frame", {
        Name = "Body",
        Size = UDim2.new(1, 0, 1, -92),
        Position = UDim2.new(0, 0, 0, 46),
        BackgroundTransparency = 1,
    }, root)
    GUI.body = body

    local search = new("TextBox", {
        Name = "Search",
        Size = UDim2.new(1, -16, 0, 30),
        Position = UDim2.new(0, 8, 0, 0),
        BackgroundColor3 = Color3.fromRGB(35, 35, 46),
        PlaceholderText = "Tim tinh nang... (vd: quest, esp, boss)",
        Text = "",
        TextColor3 = Color3.fromRGB(235, 235, 245),
        PlaceholderColor3 = Color3.fromRGB(140, 140, 160),
        Font = Enum.Font.Gotham,
        TextSize = 13,
        ClearTextOnFocus = false,
        BorderSizePixel = 0,
    }, body)
    corner(search, 8)

    local scroll = new("ScrollingFrame", {
        Name = "List",
        Size = UDim2.new(1, -16, 1, -76),
        Position = UDim2.new(0, 8, 0, 36),
        BackgroundTransparency = 1,
        ScrollBarThickness = 5,
        CanvasSize = UDim2.new(0, 0, 0, 0),
        BorderSizePixel = 0,
    }, body)
    GUI.scroll = scroll
    new("UIListLayout", {
        SortOrder = Enum.SortOrder.LayoutOrder,
        Padding = UDim.new(0, 4),
    }, scroll)

    -- dong trang thai duoi cung
    local status = new("TextLabel", {
        Name = "Status",
        Size = UDim2.new(1, -16, 0, 30),
        Position = UDim2.new(0, 8, 1, -36),
        BackgroundColor3 = Color3.fromRGB(28, 28, 36),
        Text = "San sang",
        TextColor3 = Color3.fromRGB(180, 220, 255),
        TextXAlignment = Enum.TextXAlignment.Left,
        Font = Enum.Font.Gotham,
        TextSize = 12,
        BorderSizePixel = 0,
    }, body)
    corner(status, 8)
    GUI.status = status

    -- panel log
    local logPanel = new("ScrollingFrame", {
        Name = "Log",
        Size = UDim2.new(1, -16, 0, 150),
        Position = UDim2.new(0, 8, 1, -192),
        BackgroundColor3 = Color3.fromRGB(14, 14, 18),
        BorderSizePixel = 0,
        Visible = false,
        ScrollBarThickness = 4,
        CanvasSize = UDim2.new(0, 0, 0, 0),
    }, body)
    corner(logPanel, 8)
    GUI.logPanel = logPanel

    local logText = new("TextLabel", {
        Name = "Txt",
        Size = UDim2.new(1, -10, 1, 0),
        Position = UDim2.new(0, 5, 0, 0),
        BackgroundTransparency = 1,
        Text = "",
        TextColor3 = Color3.fromRGB(210, 210, 220),
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top,
        Font = Enum.Font.Code,
        TextSize = 11,
        TextWrapped = true,
    }, logPanel)

    local logBtn = new("TextButton", {
        Name = "LogBtn",
        Size = UDim2.new(0, 70, 0, 24),
        Position = UDim2.new(1, -78, 1, -38),
        BackgroundColor3 = Color3.fromRGB(45, 45, 58),
        Text = "LOG",
        TextColor3 = Color3.fromRGB(220, 220, 230),
        Font = Enum.Font.GothamBold,
        TextSize = 11,
        BorderSizePixel = 0,
    }, body)
    corner(logBtn, 7)
    logBtn.MouseButton1Click:Connect(function()
        logPanel.Visible = not logPanel.Visible
    end)

    -- log line: cap nhat
    function GUI.refreshLog(line, isErr)
        local keep = {}
        for _, l in ipairs(S.logLines) do table.insert(keep, l.text) end
        while #keep > 30 do table.remove(keep, 1) end
        logText.Text = table.concat(keep, "\n")
        logPanel.CanvasSize = UDim2.new(0, 0, 0, math.max(0, #keep * 14))
        status.Text = line
        status.TextColor3 = isErr and Color3.fromRGB(255, 130, 130) or Color3.fromRGB(180, 220, 255)
    end

    -- tao hang cho tung tinh nang
    local order = 0
    local lastCat = nil
    for _, f in ipairs(FEAT) do
        if f.cat ~= lastCat then
            lastCat = f.cat
            order = order + 1
            local cat = new("TextLabel", {
                Name = "CAT_" .. f.cat,
                Size = UDim2.new(1, 0, 0, 22),
                BackgroundTransparency = 1,
                Text = "— " .. f.cat .. " —",
                TextColor3 = Color3.fromRGB(120, 200, 255),
                TextXAlignment = Enum.TextXAlignment.Left,
                Font = Enum.Font.GothamBold,
                TextSize = 12,
                LayoutOrder = order,
            }, scroll)
        end
        order = order + 1
        local row = new("Frame", {
            Name = "ROW_" .. tostring(f.key),
            Size = UDim2.new(1, -4, 0, 34),
            BackgroundColor3 = Color3.fromRGB(30, 30, 40),
            BorderSizePixel = 0,
            LayoutOrder = order,
        }, scroll)
        corner(row, 8)

        new("TextLabel", {
            Name = "Name",
            Size = UDim2.new(1, -96, 1, 0),
            Position = UDim2.new(0, 8, 0, 0),
            BackgroundTransparency = 1,
            Text = f.label,
            TextColor3 = Color3.fromRGB(225, 225, 235),
            TextXAlignment = Enum.TextXAlignment.Left,
            Font = Enum.Font.Gotham,
            TextSize = 12,
            TextWrapped = true,
        }, row)

        if f.kind == "toggle" then
            Toggle[f.key] = f.default or false
            local btn = new("TextButton", {
                Name = "Btn",
                Size = UDim2.new(0, 64, 0, 24),
                Position = UDim2.new(1, -70, 0, 5),
                BackgroundColor3 = Color3.fromRGB(70, 70, 85),
                Text = "TAT",
                TextColor3 = Color3.fromRGB(230, 230, 240),
                Font = Enum.Font.GothamBold,
                TextSize = 11,
                BorderSizePixel = 0,
            }, row)
            corner(btn, 7)
            local function paint()
                local on = Toggle[f.key]
                btn.Text = on and "BAT" or "TAT"
                btn.BackgroundColor3 = on and Color3.fromRGB(40, 170, 110) or Color3.fromRGB(70, 70, 85)
            end
            paint()
            btn.MouseButton1Click:Connect(function()
                Toggle[f.key] = not Toggle[f.key]
                paint()
                if f.run then pcall(f.run, Toggle[f.key]) end
                log((Toggle[f.key] and "BAT: " or "TAT: ") .. f.label)
            end)
            f._paint = paint

        elseif f.kind == "number" or f.kind == "text" then
            local box = new("TextBox", {
                Name = "Box",
                Size = UDim2.new(0, 82, 0, 26),
                Position = UDim2.new(1, -88, 0, 4),
                BackgroundColor3 = Color3.fromRGB(45, 45, 58),
                Text = tostring(f.default or ""),
                TextColor3 = Color3.fromRGB(240, 240, 250),
                Font = Enum.Font.Gotham,
                TextSize = 12,
                ClearTextOnFocus = false,
                BorderSizePixel = 0,
            }, row)
            corner(box, 7)
            box.FocusLost:Connect(function()
                if f.run then pcall(f.run, box.Text) end
            end)

        else -- button
            local btn = new("TextButton", {
                Name = "Btn",
                Size = UDim2.new(0, 64, 0, 24),
                Position = UDim2.new(1, -70, 0, 5),
                BackgroundColor3 = Color3.fromRGB(55, 95, 160),
                Text = "CHAY",
                TextColor3 = Color3.fromRGB(255, 255, 255),
                Font = Enum.Font.GothamBold,
                TextSize = 11,
                BorderSizePixel = 0,
            }, row)
            corner(btn, 7)
            btn.MouseButton1Click:Connect(function()
                if f.run then pcall(f.run, nil) end
            end)
        end

        table.insert(GUI.rows, { feat = f, row = row })
    end

    GUI.redraw = function()
        for _, item in ipairs(GUI.rows) do
            if item.feat._paint then pcall(item.feat._paint) end
        end
    end

    -- tim kiem
    search:GetPropertyChangedSignal("Text"):Connect(function()
        local q = string.lower(search.Text)
        local lastVisibleCat = nil
        for _, item in ipairs(GUI.rows) do
            local show = (q == "" or string.find(string.lower(item.feat.label), q, 1, true) ~= nil)
            item.row.Visible = show
        end
        for _, ch in ipairs(scroll:GetChildren()) do
            if string.sub(ch.Name, 1, 4) == "CAT_" then ch.Visible = (q == "") end
        end
        scroll.CanvasSize = UDim2.new(0, 0, 0, #FEAT * 38 + 40)
    end)

    scroll.CanvasSize = UDim2.new(0, 0, 0, #FEAT * 38 + 40)

    -- thu nho
    local mini = false
    minBtn.MouseButton1Click:Connect(function()
        mini = not mini
        body.Visible = not mini
        root.Size = mini and UDim2.new(0, 180, 0, 40) or UDim2.new(0, 330, 0, 440)
    end)

    dragBar(header, root)

    GUI.gui = sg
    log("ZakaHub VI v" .. S.ver .. " san sang. Che do di chuyen: " .. S.moveMode)
    return sg
end

--====================== MAIN LOOP ========================
local function boot()
    buildGUI()

    -- ESP + trang thai
    task.spawn(function()
        local t = 0
        while S.running do
            task.wait(0.25)
            if not S.running then break end
            local okE, errE = pcall(espTick)
            if not okE then logErr(errE) end
            t = t + 0.25
            if t >= 1 then
                t = 0
                if GUI.status then
                    local p = pos()
                    local txt = string.format("[%s] Quest: %s | kill %d/%d | quai: %s",
                        S.moveMode:upper(), Quest.state, Quest.kills, Quest.amount, tostring(Quest.mobName or "-"))
                    if p then
                        txt = txt .. string.format(" | %.0f,%.0f,%.0f", p.X, p.Y, p.Z)
                    end
                    GUI.status.Text = txt
                end
            end
        end
    end)

    -- auto re-apply speed neu can
    task.spawn(function()
        while S.running do
            task.wait(2)
            if Toggle["noclip"] then pcall(function() setNoclip(true) end) end
        end
    end)
end

pcall(boot)
log("ZakaHub VI v" .. S.ver .. " da nap. Menu goc trai tren, keo bang thanh tieu de, bam ZK de thu nho.")
