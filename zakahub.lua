--[[
============================================================
 ZakaHub VI  v5.1 (bản rà soát/sửa lỗi từ v5.0)
 - Gộp: UI tiếng Việt + auto quest + auto boss + auto săn biển
 - Không obfuscate, đọc được từng dòng
 - CHƯA kiểm thử trên Roblox thật (test bằng giả lập API Roblox)
 - Chạy: vào hẳn trong game -> Delta -> Import .lua -> Execute
============================================================
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")
local Lighting = game:GetService("Lighting")
local RS = game:GetService("ReplicatedStorage")

if not game:IsLoaded() then game.Loaded:Wait() end
local P = Players.LocalPlayer
while not P do
	task.wait(0.2)
	P = Players.LocalPlayer
end

local env = _G
if type(getgenv) == "function" then
	local ok, g = pcall(getgenv)
	if ok and type(g) == "table" then env = g end
end

do
	local old = env.ZakaHubController
	if type(old) == "table" and type(old.cleanup) == "function" then
		pcall(old.cleanup)
	end
end

--==========================================================
-- 1. TRẠNG THÁI
--==========================================================

local S = {
	alive = true,
	F = {
		Speed = false, Jump = false, Noclip = false, Bright = false,
		AFK = true, Attack = false,
		ESPEnemy = false, ESPBoss = false, ESPFruit = false,
		ESPChest = false, ESPEgg = false, ESPSea = false, ESPPlayer = false,
		Farm = false, BossFarm = false, SeaHunt = false,
		Chest = false, Fruit = false, Egg = false,
		QuestLoop = false, QuestUseLearned = true,
	},
	V = {
		Speed = 42, Jump = 95, Range = 300, Height = 4,
		AttackDelay = 0.12, QuestFarmTime = 45,
	},
	quest = { entry = nil, phase = "idle", timer = 0, index = 1, sea = 1 },
}

local connections = {}
local logs = {}
local errorCount = 0
local lastErrorMessage = {}
local espObjects = {}
local lootIndex = { Fruit = {}, Chest = {}, Egg = {} }
local learnedQuests = {}
local savedPosition = nil
local refreshQuestLabel = nil -- gán ở phần giao diện
local hookInstalled = false
local suppressLearn = 0
local questBusy = false
local hookRestore = nil

local function connect(signal, tag, fn)
	local ok, conn = pcall(function()
		return signal:Connect(function(...)
			if not S.alive then return end
			local okRun, err = pcall(fn, ...)
			if not okRun then
				warn("[Zaka] " .. tag .. ": " .. tostring(err))
			end
		end)
	end)
	if ok and conn then
		connections[#connections + 1] = conn
	end
	return conn
end

local function log(message, failed)
	if not S.alive then return end
	message = tostring(message)
	if failed then
		local now = os.clock()
		if lastErrorMessage[message] and now - lastErrorMessage[message] < 3 then
			return
		end
		lastErrorMessage[message] = now
		errorCount = errorCount + 1
		warn("[Zaka] " .. message)
	end
	logs[#logs + 1] = (failed and "[LỖI] " or "[+] ") .. message
	while #logs > 140 do
		table.remove(logs, 1)
	end
	if S.statusLabel then
		S.statusLabel.Text = "Nhật ký · " .. errorCount .. " lỗi · chạm để xem"
	end
	if S.logText then
		S.logText.Text = table.concat(logs, "\n")
	end
end

local function guard(tag, fn, ...)
	local ok, result = pcall(fn, ...)
	if not ok then
		log(tag .. ": " .. tostring(result), true)
	end
	return ok, result
end

--==========================================================
-- 2. NHÂN VẬT / TOẠ ĐỘ
--==========================================================

local function getChar()
	local c = P.Character
	if c and c.Parent then return c end
end

local function getHum()
	local c = getChar()
	if not c then return end
	return c:FindFirstChildOfClass("Humanoid")
end

local function getRoot()
	local c = getChar()
	if not c then return end
	return c:FindFirstChild("HumanoidRootPart") or c.PrimaryPart
end

local function aliveCheck(model)
	if not model or not model.Parent then return false end
	local hum = model:FindFirstChildOfClass("Humanoid")
	if not hum then return false end
	return hum.Health > 0
end

local function distance(a, b)
	if not a or not b then return math.huge end
	return (a - b).Magnitude
end

local function rootPosition()
	local r = getRoot()
	if r then return r.Position end
end

local function teleportTo(position)
	local r = getRoot()
	if not r or not position then return false end
	r.AssemblyLinearVelocity = Vector3.zero
	r.AssemblyAngularVelocity = Vector3.zero
	r.CFrame = CFrame.new(position) * (r.CFrame - r.CFrame.Position)
	return true
end

local function goNear(part, height)
	local r = getRoot()
	if not r or not part then return false end
	local target = part.Position
	local offset = height or S.V.Height
	local dest = target + Vector3.new(0, offset, 0)
	r.AssemblyLinearVelocity = Vector3.zero
	r.AssemblyAngularVelocity = Vector3.zero
	-- giữ nguyên hướng nhân vật, không snap về hướng mặc định
	r.CFrame = CFrame.new(dest) * (r.CFrame - r.CFrame.Position)
	return true
end

local function partOf(object)
	if not object then return end
	if object:IsA("BasePart") then return object end
	if object:IsA("Model") then
		return object:FindFirstChild("HumanoidRootPart")
			or object.PrimaryPart
			or object:FindFirstChildWhichIsA("BasePart", true)
	end
	return object:FindFirstChildWhichIsA("BasePart", true)
end

local function currentTool()
	local c = getChar()
	if not c then return end
	return c:FindFirstChildOfClass("Tool")
end

local function ensureTool()
	local tool = currentTool()
	if tool then return tool end
	local char = getChar()
	local backpack = P:FindFirstChildOfClass("Backpack")
	if not char or not backpack then return nil end
	local fallback = nil
	for _, item in ipairs(backpack:GetChildren()) do
		if item:IsA("Tool") then
			fallback = fallback or item
			local tip = string.lower(item.ToolTip or "")
			if tip == "melee" or tip == "sword" or string.lower(item.Name) == "combat" then
				fallback = item
				break
			end
		end
	end
	if fallback then
		pcall(function() fallback.Parent = char end)
		return currentTool() or fallback
	end
	return nil
end

local function attackOnce()
	local tool = ensureTool()
	if not tool then return false, "chưa cầm vũ khí (Backpack cũng không có Tool)" end
	local ok, err = pcall(function()
		tool:Activate()
	end)
	if not ok then return false, tostring(err) end
	return true
end

--==========================================================
-- 3. REMOTE / GAME API
--==========================================================

local function getRemotes()
	return RS:FindFirstChild("Remotes")
end

local function getComm()
	local remotes = getRemotes()
	if not remotes then return end
	local comm = remotes:FindFirstChild("CommF_")
	if comm and comm:IsA("RemoteFunction") then return comm end
	return nil
end

local function fireComm(...)
	local comm = getComm()
	if not comm then return false, "không thấy CommF_ trong ReplicatedStorage" end
	local first = select(1, ...)
	if first == "StartQuest" then suppressLearn = suppressLearn + 1 end
	local ok, result = pcall(function(...)
		return comm:InvokeServer(...)
	end, ...)
	if first == "StartQuest" then suppressLearn = math.max(0, suppressLearn - 1) end
	return ok, result
end

--==========================================================
-- 4. DANH SÁCH QUEST (ID có thể đổi theo bản game -> dùng mục HỌC)
--==========================================================

local QUESTS = {
	{ sea = 1, name = "BanditQuest1", id = 1, level = "1-9", enemy = { "Bandit" }, npc = { "Bandit" } },
	{ sea = 1, name = "MonkeyQuest1", id = 1, level = "10-14", enemy = { "Monkey" }, npc = { "Monkey" } },
	{ sea = 1, name = "JungleQuest1", id = 1, level = "15-19", enemy = { "Gorilla" }, npc = { "Gorilla" } },
	{ sea = 1, name = "PirateQuest1", id = 1, level = "20-29", enemy = { "Pirate" }, npc = { "Pirate" } },
	{ sea = 1, name = "BruteQuest1", id = 1, level = "30-39", enemy = { "Brute" }, npc = { "Brute" } },
	{ sea = 1, name = "SnowBanditQuest1", id = 1, level = "40-49", enemy = { "Snow Bandit", "SnowBandit" }, npc = { "Snow Bandit", "SnowBandit" } },
	{ sea = 1, name = "SnowmanQuest1", id = 1, level = "50-59", enemy = { "Snowman" }, npc = { "Snowman" } },
	{ sea = 1, name = "MarineQuest1", id = 1, level = "60-74", enemy = { "Marine" }, npc = { "Marine" } },
	{ sea = 1, name = "FishmanQuest1", id = 1, level = "75-89", enemy = { "Fishman" }, npc = { "Fishman" } },

	{ sea = 2, name = "SkyBanditQuest1", id = 1, level = "90-99", enemy = { "Sky Bandit", "SkyBandit" }, npc = { "Sky Bandit", "SkyBandit" } },
	{ sea = 2, name = "DarkMasterQuest1", id = 1, level = "100-119", enemy = { "Dark Master", "DarkMaster" }, npc = { "Dark Master", "DarkMaster" } },
	{ sea = 2, name = "PrisonerQuest1", id = 1, level = "120-134", enemy = { "Prisoner" }, npc = { "Prisoner" } },
	{ sea = 2, name = "MilitaryQuest1", id = 1, level = "135-149", enemy = { "Military", "Military Soldier" }, npc = { "Military" } },
	{ sea = 2, name = "DangerousPrisonerQuest1", id = 1, level = "150-174", enemy = { "Dangerous Prisoner" }, npc = { "Dangerous Prisoner" } },
	{ sea = 2, name = "MagmaQuest1", id = 1, level = "300-374", enemy = { "Magma Ninja", "Magma" }, npc = { "Magma Ninja", "Magma" } },

	{ sea = 3, name = "PirateQuest3", id = 1, level = "1500-1624", enemy = { "Pirate" }, npc = { "Pirate" } },
	{ sea = 3, name = "MarineQuest3", id = 1, level = "1625-1749", enemy = { "Marine" }, npc = { "Marine" } },
	{ sea = 3, name = "TurtleQuest1", id = 1, level = "2000-2124", enemy = { "Turtle" }, npc = { "Turtle" } },
	{ sea = 3, name = "HydraQuest1", id = 1, level = "2125-2249", enemy = { "Hydra" }, npc = { "Hydra" } },
	{ sea = 3, name = "HauntedQuest1", id = 1, level = "2250-2374", enemy = { "Haunted", "Zombie" }, npc = { "Haunted" } },
}

local SEA_KEYWORDS = {
	"sea beast", "seabeast", "terror shark", "leviathan", "hydra",
	"fishman lord", "shark", "sea_", "kraken", "ancient one",
}

local BOSS_KEYWORDS = {
	"greybeard", "saber expert", "ice admiral", "thunder god", "cursed captain",
	"soul reaper", "dough king", "cake prince", "longma", "kitsune", "yeti",
	"rip indra", "tide keeper", "darkbeard", "order", "cursed skeleton",
	"stoner", "hydra", "emporio iva", "don swan", "mr. 5", "miss valentine",
}

--==========================================================
-- 5. TÌM MỤC TIÊU
--==========================================================

local function lower(text)
	return string.lower(tostring(text or ""))
end

local function nameMatches(name, list)
	local n = lower(name)
	for _, keyword in ipairs(list) do
		if string.find(n, lower(keyword), 1, true) then
			return true
		end
	end
	return false
end

local function containers()
	local result = {}
	for _, name in ipairs({ "Enemies", "Bosses", "Mobs", "Monsters" }) do
		local folder = Workspace:FindFirstChild(name)
		if folder then result[#result + 1] = folder end
	end
	return result
end

local unitCache = {}

local function indexUnit(object)
	if not object or not object:IsA("Model") then return end
	local name = object.Name
	if nameMatches(name, SEA_KEYWORDS) or nameMatches(name, BOSS_KEYWORDS) then
		unitCache[object] = true
	end
end

local function collectUnits()
	local units, seen = {}, {}

	for _, folder in ipairs(containers()) do
		for _, object in ipairs(folder:GetChildren()) do
			if aliveCheck(object) then
				units[#units + 1] = object
				seen[object] = true
			end
		end
	end

	for object in pairs(unitCache) do
		if object.Parent and object:IsDescendantOf(Workspace) and not seen[object] then
			if aliveCheck(object) then
				units[#units + 1] = object
				seen[object] = true
			end
		elseif not object.Parent then
			unitCache[object] = nil
		end
	end

	for _, object in ipairs(Workspace:GetChildren()) do
		if object:IsA("Model") and not seen[object]
			and aliveCheck(object) and nameMatches(object.Name, SEA_KEYWORDS) then
			units[#units + 1] = object
			seen[object] = true
			unitCache[object] = true
		end
	end

	return units
end

local function nearestMatching(predicate, range)
	local myPos = rootPosition()
	if not myPos then return end
	local best, bestDistance = nil, range or S.V.Range
	for _, unit in ipairs(collectUnits()) do
		if predicate(unit) then
			local part = partOf(unit)
			if part then
				local d = distance(myPos, part.Position)
				if d < bestDistance then
					best, bestDistance = unit, d
				end
			end
		end
	end
	return best, bestDistance
end

local function nearestEnemy(filter, range)
	local list = (filter and #filter > 0) and filter or nil
	return nearestMatching(function(unit)
		if not list then return true end
		return nameMatches(unit.Name, list)
	end, range)
end

local function nearestBoss()
	return nearestMatching(function(unit)
		return nameMatches(unit.Name, BOSS_KEYWORDS)
	end)
end

local function nearestSea()
	return nearestMatching(function(unit)
		return nameMatches(unit.Name, SEA_KEYWORDS)
	end)
end

--==========================================================
-- 6. ESP
--==========================================================

local ESP_COLORS = {
	Enemy = Color3.fromRGB(255, 70, 70),
	Boss = Color3.fromRGB(255, 0, 200),
	Fruit = Color3.fromRGB(120, 255, 120),
	Chest = Color3.fromRGB(255, 200, 60),
	Egg = Color3.fromRGB(120, 200, 255),
	Sea = Color3.fromRGB(0, 220, 255),
	Player = Color3.fromRGB(255, 255, 255),
}

local function clearEspObject(unit)
	local entry = espObjects[unit]
	if not entry then return end
	espObjects[unit] = nil
	pcall(function()
		if entry.highlight then entry.highlight:Destroy() end
		if entry.billboard then entry.billboard:Destroy() end
	end)
end

local function clearAllEsp()
	for unit in pairs(espObjects) do
		clearEspObject(unit)
	end
	espObjects = {}
end

local function buildEsp(unit, color, label)
	if espObjects[unit] then return end
	local highlight = Instance.new("Highlight")
	highlight.Name = "ZakaESP"
	highlight.FillColor = color
	highlight.OutlineColor = color
	highlight.FillTransparency = 0.55
	highlight.OutlineTransparency = 0.1
	highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop

	local billboard
	local part = partOf(unit)
	if part then
		billboard = Instance.new("BillboardGui")
		billboard.Name = "ZakaESPText"
		billboard.Size = UDim2.new(0, 170, 0, 28)
		billboard.StudsOffset = Vector3.new(0, 3, 0)
		billboard.AlwaysOnTop = true
		billboard.Adornee = part
		local text = Instance.new("TextLabel")
		text.Size = UDim2.new(1, 0, 1, 0)
		text.BackgroundTransparency = 1
		text.TextColor3 = color
		text.TextStrokeTransparency = 0.3
		text.TextScaled = true
		text.Font = Enum.Font.GothamBold
		text.Text = label or unit.Name
		text.Parent = billboard
		billboard.Parent = unit
	end

	local ok = pcall(function()
		highlight.Parent = unit
	end)
	if not ok then
		pcall(function() highlight:Destroy() end)
		if billboard then pcall(function() billboard:Destroy() end) end
		return
	end
	espObjects[unit] = { highlight = highlight, billboard = billboard, text = billboard and billboard:FindFirstChildOfClass("TextLabel") }
end

local function updateEspLabel(unit)
	local entry = espObjects[unit]
	if not entry or not entry.text then return end
	local part = partOf(unit)
	local myPos = rootPosition()
	if part and myPos then
		entry.text.Text = string.format("%s  %.0fm", unit.Name, distance(myPos, part.Position))
	end
end

local function espTargets()
	local targets = {}
	local myPos = rootPosition()

	if S.F.ESPEnemy or S.F.ESPBoss or S.F.ESPSea then
		for _, unit in ipairs(collectUnits()) do
			local name = unit.Name
			local isSea = nameMatches(name, SEA_KEYWORDS)
			local isBoss = nameMatches(name, BOSS_KEYWORDS)
			if (S.F.ESPBoss and isBoss) then
				targets[#targets + 1] = { unit = unit, kind = "Boss" }
			elseif (S.F.ESPEnemy and not isSea and not isBoss) then
				targets[#targets + 1] = { unit = unit, kind = "Enemy" }
			elseif (S.F.ESPSea and isSea) then
				targets[#targets + 1] = { unit = unit, kind = "Sea" }
			end
		end
	end

	if S.F.ESPFruit or S.F.ESPChest or S.F.ESPEgg then
		for kind, store in pairs(lootIndex) do
			local flag = (kind == "Fruit" and S.F.ESPFruit) or (kind == "Chest" and S.F.ESPChest) or (kind == "Egg" and S.F.ESPEgg)
			if flag then
				for object in pairs(store) do
					if object.Parent then
						targets[#targets + 1] = { unit = object, kind = kind }
					else
						store[object] = nil
					end
				end
			end
		end
	end

	if S.F.ESPPlayer then
		for _, player in ipairs(Players:GetPlayers()) do
			if player ~= P and player.Character and aliveCheck(player.Character) then
				targets[#targets + 1] = { unit = player.Character, kind = "Player" }
			end
		end
	end

	-- giới hạn 40 mục gần nhất để không lag
	if myPos and #targets > 40 then
		for _, item in ipairs(targets) do
			local part = partOf(item.unit)
			item.dist = part and distance(myPos, part.Position) or math.huge
		end
		table.sort(targets, function(a, b) return a.dist < b.dist end)
		while #targets > 40 do table.remove(targets) end
	end

	return targets
end

local function syncEsp()
	local targets = espTargets()
	local keep = {}
	for _, item in ipairs(targets) do
		keep[item.unit] = true
		if not espObjects[item.unit] then
			buildEsp(item.unit, ESP_COLORS[item.kind] or Color3.new(1, 1, 1), item.unit.Name)
		end
		updateEspLabel(item.unit)
	end
	for unit in pairs(espObjects) do
		if not keep[unit] then
			clearEspObject(unit)
		end
	end
end

--==========================================================
-- 7. DỌN RÁC / QUÉT ĐỒ RƠI
--==========================================================

local function indexLoot(object)
	if not object or not object.Name then return end
	local name = lower(object.Name)
	if string.find(name, "fruit", 1, true) then
		lootIndex.Fruit[object] = true
	elseif string.find(name, "chest", 1, true) then
		lootIndex.Chest[object] = true
	elseif string.find(name, "egg", 1, true) then
		lootIndex.Egg[object] = true
	end
end

local function lootList(kind)
	local list = {}
	for object in pairs(lootIndex[kind] or {}) do
		if object.Parent and object:IsDescendantOf(Workspace) then
			list[#list + 1] = object
		else
			lootIndex[kind][object] = nil
		end
	end
	return list
end

local function nearestLoot(kind)
	local myPos = rootPosition()
	if not myPos then return end
	local best, bestDistance = nil, S.V.Range
	for _, object in ipairs(lootList(kind)) do
		local part = partOf(object)
		if part then
			local d = distance(myPos, part.Position)
			if d < bestDistance then
				best, bestDistance = object, d
			end
		end
	end
	return best
end

--==========================================================
-- 8. BẬT / TẮT TÍNH NĂNG
--==========================================================

local original = { speed = nil, jump = nil, lighting = nil, collisions = {} }

local EXCLUSIVE = { Farm = true, BossFarm = true, SeaHunt = true, QuestLoop = true, Chest = true, Fruit = true, Egg = true }

local function setFlag(key, value)
	if S.F[key] == value then return end
	S.F[key] = value
	if value and EXCLUSIVE[key] then
		for other in pairs(EXCLUSIVE) do
			if other ~= key and S.F[other] then
				S.F[other] = false
				if other == "QuestLoop" then S.quest.phase = "idle" end
			end
		end
	end

	if key == "Noclip" and not value then
		local char = getChar()
		if char then
			for _, part in ipairs(char:GetDescendants()) do
				if part:IsA("BasePart") and original.collisions[part] ~= nil then
					pcall(function() part.CanCollide = original.collisions[part] end)
					original.collisions[part] = nil
				end
			end
		end
	end

	if key == "QuestLoop" and not value then
		S.quest.phase = "idle"
	end

	if S.updateToggles then
		S.updateToggles()
	end
end

local function updateMovement()
	local hum = getHum()
	if not hum then return end
	if original.speed == nil and hum.WalkSpeed > 0 then original.speed = hum.WalkSpeed end
	if original.jump == nil then original.jump = hum.UseJumpPower and hum.JumpPower or hum.JumpHeight end
	if not original.speed then return end

	hum.WalkSpeed = S.F.Speed and S.V.Speed or original.speed
	if hum.UseJumpPower then
		hum.JumpPower = S.F.Jump and S.V.Jump or original.jump
	else
		-- JumpHeight tính bằng stud, không dùng thẳng số JumpPower (95)
		hum.JumpHeight = S.F.Jump and math.min(S.V.Jump, 50) or original.jump
	end
end

local function restoreMovement()
	local hum = getHum()
	if not hum then return end
	pcall(function()
		if original.speed then hum.WalkSpeed = original.speed end
		if original.jump then
			if hum.UseJumpPower then hum.JumpPower = original.jump else hum.JumpHeight = original.jump end
		end
	end)
	original.speed = nil
	original.jump = nil
end

local function updateBright()
	if S.F.Bright then
		if original.lighting == nil then
			original.lighting = {
				Brightness = Lighting.Brightness,
				ClockTime = Lighting.ClockTime,
				FogEnd = Lighting.FogEnd,
				Ambient = Lighting.Ambient,
			}
		end
		Lighting.Brightness = 3
		Lighting.ClockTime = 14
		Lighting.FogEnd = 100000
		Lighting.Ambient = Color3.fromRGB(180, 180, 180)
	elseif original.lighting then
		pcall(function()
			Lighting.Brightness = original.lighting.Brightness
			Lighting.ClockTime = original.lighting.ClockTime
			Lighting.FogEnd = original.lighting.FogEnd
			Lighting.Ambient = original.lighting.Ambient
		end)
		original.lighting = nil
	end
end

local function updateNoclip()
	if not S.F.Noclip then return end
	local char = getChar()
	if not char then return end
	for _, part in ipairs(char:GetDescendants()) do
		if part:IsA("BasePart") then
			if original.collisions[part] == nil then
				original.collisions[part] = part.CanCollide
			end
			part.CanCollide = false
		end
	end
end

--==========================================================
-- 9. FARM
--==========================================================

local lastAttack = 0
local farmTarget = nil

local function attackLoop(force)
	local now = os.clock()
	if not force and now - lastAttack < S.V.AttackDelay then return end
	lastAttack = now
	local ok, err = attackOnce()
	if not ok and err then
		log(err, true)
	end
end

local function farmStep()
	local target
	if S.F.QuestLoop and S.quest.phase == "farm" and S.quest.entry then
		target = nearestEnemy(S.quest.entry.enemy)
	elseif S.F.BossFarm then
		target = nearestBoss()
	elseif S.F.Farm then
		target = nearestEnemy(nil)
	end
	if not target then
		farmTarget = nil
		return
	end
	farmTarget = target
	local part = partOf(target)
	if part then
		goNear(part, S.V.Height)
		attackLoop(false)
	end
end

local function seaStep()
	local target = nearestSea()
	farmTarget = target
	if not target then return end
	local part = partOf(target)
	if part then
		goNear(part, S.V.Height + 4)
		attackLoop(false)
	end
end

local function lootStep()
	for _, kind in ipairs({ "Chest", "Fruit", "Egg" }) do
		if S.F[kind] then
			local target = nearestLoot(kind)
			local part = partOf(target)
			if part then
				goNear(part, 1)
			end
		end
	end
end

--==========================================================
-- 10. QUEST
--==========================================================

local function questsForSea(sea)
	local list = {}
	for _, quest in ipairs(QUESTS) do
		if quest.sea == sea then list[#list + 1] = quest end
	end
	return list
end

local function currentQuestEntry()
	if S.quest.entry then return S.quest.entry end
	local list = questsForSea(S.quest.sea)
	if #list == 0 then return nil end
	return list[math.min(S.quest.index, #list)]
end

local function inEnemyFolder(object)
	for _, name in ipairs({ "Enemies", "Bosses", "Mobs", "Monsters" }) do
		local folder = Workspace:FindFirstChild(name)
		if folder and object:IsDescendantOf(folder) then
			return true
		end
	end
	return false
end

local function findNpc(entry)
	if not entry then return nil end
	local names = entry.npc or {}
	local myPos = rootPosition()
	local best, bestDistance = nil, math.huge
	local fallback, fallbackDistance = nil, math.huge

	for _, object in ipairs(Workspace:GetDescendants()) do
		if object:IsA("Model") and nameMatches(object.Name, names) then
			local part = partOf(object)
			if part then
				local d = myPos and distance(myPos, part.Position) or 0
				if inEnemyFolder(object) then
					if d < fallbackDistance then
						fallback, fallbackDistance = object, d
					end
				elseif d < bestDistance then
					best, bestDistance = object, d
				end
			end
		end
	end

	if best then return best, bestDistance end
	return fallback, fallbackDistance
end

local function goToNpc(entry)
	local npc = findNpc(entry)
	if not npc then
		log("Không tìm thấy NPC cho quest " .. tostring(entry and entry.name), true)
		return false
	end
	local part = partOf(npc)
	if part then
		goNear(part, 3)
		log("Đã tới NPC: " .. npc.Name)
		return true
	end
end

local function questGuiVisible()
	local ok, visible = pcall(function()
		return P.PlayerGui.Main.Quest.Visible
	end)
	if ok then return visible end
	return nil -- không đọc được GUI
end

local function startQuest(entry)
	if not entry then return false, "chưa chọn quest" end
	local ok, result = fireComm("StartQuest", entry.name, entry.id)
	if not ok then
		log("Nhận quest lỗi: " .. tostring(result), true)
		return false
	end
	log("Đã gửi StartQuest " .. entry.name .. " (id " .. tostring(entry.id) .. ")")
	task.wait(0.3)
	local visible = questGuiVisible()
	S.quest.sawGui = visible == true
	if visible == false then
		log("Chưa thấy khung quest hiện lên: tên/id quest có thể sai hoặc chưa đủ level.", true)
	end
	S.quest.entry = entry
	S.quest.phase = "farm"
	S.quest.timer = os.clock()
	return true
end

local function claimQuest(entry)
	if not entry then return end
	local done = false
	-- Blox Fruits tự trả thưởng khi đủ số quái; ở đây chỉ thử bấm NPC.
	-- (Bản cũ gọi CommF_(tên quest, id) và coi như thành công dù server bỏ qua.)
	local npc = findNpc(entry)
	if npc then
		local part = partOf(npc)
		if part then goNear(part, 3) end
		for _, item in ipairs(npc:GetDescendants()) do
			if item:IsA("ClickDetector") then
				local okClick = pcall(function()
					if type(fireclickdetector) == "function" then
						fireclickdetector(item)
					else
						item:Play()
					end
					done = true
				end)
				if okClick then
					log("Đã bấm ClickDetector của " .. npc.Name)
				end
			elseif item:IsA("ProximityPrompt") then
				pcall(function()
					if type(fireproximityprompt) == "function" then
						fireproximityprompt(item)
						done = true
					end
				end)
			end
		end
	end

	if not done then
		log("Claim chưa ăn – hãy bấm nói chuyện với NPC 1 lần", true)
	end
	return done
end

local function questTick()
	if questBusy then return end
	questBusy = true
	local ok, err = pcall(function()
		local entry = currentQuestEntry()
		if not entry then
			log("Không có quest nào trong danh sách bảng", true)
			return
		end
		local phase = S.quest.phase

		if phase == "idle" or phase == "done" then
			goToNpc(entry)
			S.quest.phase = "travel"
			S.quest.timer = os.clock()
		elseif phase == "travel" then
			if os.clock() - (S.quest.timer or 0) > 0.4 then
				if not startQuest(entry) then
					-- lỗi remote: chờ rồi thử lại, không spam mỗi tick
					S.quest.phase = "wait"
					S.quest.timer = os.clock()
				end
			end
		elseif phase == "farm" then
			local visible = questGuiVisible()
			if visible == true then S.quest.sawGui = true end
			if S.quest.sawGui and visible == false then
				-- khung quest biến mất = đã xong, nhận lại đúng quest này
				log("Quest xong, nhận lại " .. entry.name)
				S.quest.sawGui = false
				S.quest.phase = "idle"
				return
			end
			local elapsed = os.clock() - (S.quest.timer or 0)
			if elapsed >= S.V.QuestFarmTime and not S.quest.sawGui then
				S.quest.phase = "claim"
				return
			end
			local target = nearestEnemy(entry.enemy, math.max(S.V.Range, 800))
			farmTarget = target
			if target then
				local part = partOf(target)
				if part then
					goNear(part, S.V.Height)
					attackLoop(false)
				end
			end
		elseif phase == "claim" then
			claimQuest(entry)
			-- không tự nhảy sang quest kế: level chưa chắc đủ, lặp quest hiện tại
			S.quest.phase = "wait"
			S.quest.timer = os.clock()
			if refreshQuestLabel then refreshQuestLabel() end
		elseif phase == "wait" then
			if os.clock() - (S.quest.timer or 0) > 1.5 then
				S.quest.phase = "idle"
			end
		end
	end)
	questBusy = false
	if not ok then log("Quest lỗi: " .. tostring(err), true) end
end

--==========================================================
-- 11. HỌC QUEST ID (hook remote khi mày nhận quest tay)
--==========================================================

local function recordLearned(name, id)
	if type(name) ~= "string" then return end
	for _, item in ipairs(learnedQuests) do
		if item.name == name and item.id == id then return end
	end
	learnedQuests[#learnedQuests + 1] = { name = name, id = id }
	local applied = false
	for _, quest in ipairs(QUESTS) do
		if quest.name == name then
			quest.id = id
			applied = true
		end
	end
	if S.quest.entry and S.quest.entry.name == name then
		S.quest.entry.id = id
		applied = true
	end
	log("Học được quest: " .. name .. " id " .. tostring(id) .. (applied and " (đã áp vào bảng)" or " (chưa có trong bảng quest)"))
	if refreshQuestLabel then refreshQuestLabel() end
end

local function installQuestHook()
	if hookInstalled then return true end
	local comm = getComm()
	if not comm then return false, "không thấy CommF_" end

	local executor = {}
	if type(getgenv) == "function" then
		local ok, g = pcall(getgenv)
		if ok and type(g) == "table" then executor = g end
	end
	local getrawmetatable_fn = executor.getrawmetatable or getrawmetatable
	local setreadonly_fn = executor.setreadonly or setreadonly
	local newcclosure_fn = executor.newcclosure or newcclosure
	local getnamecallmethod_fn = executor.getnamecallmethod or getnamecallmethod

	if type(getrawmetatable_fn) ~= "function" or type(newcclosure_fn) ~= "function" then
		return false, "executor không hỗ trợ hook (Delta bản mới thường có)"
	end

	local mt = getrawmetatable_fn(game)
	if not mt or type(mt.__namecall) ~= "function" then
		return false, "không lấy được __namecall"
	end
	local oldNamecall = mt.__namecall
	if type(setreadonly_fn) == "function" then pcall(setreadonly_fn, mt, false) end

	mt.__namecall = newcclosure_fn(function(self, ...)
		local method = type(getnamecallmethod_fn) == "function" and getnamecallmethod_fn() or nil
		if method == "InvokeServer" and self == comm and suppressLearn == 0 then
			local own = false
			if type(checkcaller) == "function" then
				local okCheck, result = pcall(checkcaller)
				own = okCheck and result == true
			end
			if not own then
				local args = { ... }
				if args[1] == "StartQuest" then
					pcall(recordLearned, args[2], args[3])
				end
			end
		end
		return oldNamecall(self, ...)
	end)

	if type(setreadonly_fn) == "function" then pcall(setreadonly_fn, mt, true) end

	hookInstalled = true
	hookRestore = function()
		hookInstalled = false
		pcall(function()
			if type(setreadonly_fn) == "function" then setreadonly_fn(mt, false) end
			mt.__namecall = oldNamecall
			if type(setreadonly_fn) == "function" then setreadonly_fn(mt, true) end
		end)
	end
	return true
end

--==========================================================
-- 12. QUÉT GAME (để biết tên thật trong bản đang chơi)
--==========================================================

local function scanRemotes()
	local remotes = getRemotes()
	if not remotes then
		log("Không thấy ReplicatedStorage.Remotes", true)
		return
	end
	local found = {}
	for _, item in ipairs(remotes:GetDescendants()) do
		if (item:IsA("RemoteFunction") or item:IsA("RemoteEvent")) and #found < 40 then
			found[#found + 1] = item.Name
		end
	end
	log("Remote (" .. #found .. "): " .. table.concat(found, ", "))
end

local function scanUnits()
	local seen, names = {}, {}
	for _, unit in ipairs(collectUnits()) do
		if not seen[unit.Name] then
			seen[unit.Name] = true
			names[#names + 1] = unit.Name
		end
	end
	table.sort(names)
	log("Quái/boss (" .. #names .. "): " .. table.concat(names, ", "))
end

local function scanNearby()
	local myPos = rootPosition()
	if not myPos then return end
	local names, seen = {}, {}
	local function consider(object)
		if seen[object] then return end
		seen[object] = true
		local part = partOf(object)
		if part and distance(myPos, part.Position) < 400 then
			names[#names + 1] = string.format("%s(%.0f)", object.Name, distance(myPos, part.Position))
		end
	end
	for _, unit in ipairs(collectUnits()) do consider(unit) end
	for _, object in ipairs(Workspace:GetChildren()) do
		if object:IsA("Model") then consider(object) end
	end
	log("Gần đây (" .. #names .. "): " .. table.concat(names, ", "))
end

--==========================================================
-- 13. GIAO DIỆN
--==========================================================

local function guiParent()
	local fn = env.gethui
	if type(fn) ~= "function" then
		local ok, g = pcall(function() return gethui end)
		if ok and type(g) == "function" then fn = g end
	end
	if type(fn) == "function" then
		local ok, result = pcall(fn)
		if ok and result then return result end
	end
	local ok, core = pcall(function()
		return game:GetService("CoreGui")
	end)
	if ok and core then return core end
	return P:WaitForChild("PlayerGui")
end

local function create(class, props, parent)
	local object = Instance.new(class)
	for key, value in pairs(props or {}) do
		object[key] = value
	end
	object.Parent = parent
	return object
end

local function round(frame, radius)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius or 10)
	corner.Parent = frame
end

local screen = create("ScreenGui", {
	Name = "ZakaHubVI",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 9999,
}, guiParent())

local root = create("Frame", {
	Name = "Root",
	Size = UDim2.new(0, 300, 0, 430),
	Position = UDim2.new(0, 12, 0, 80),
	BackgroundColor3 = Color3.fromRGB(20, 20, 26),
	BorderSizePixel = 0,
}, screen)
round(root, 14)

local scale = create("UIScale", { Scale = 1 }, root)

local titleBar = create("Frame", {
	Name = "Title",
	Size = UDim2.new(1, 0, 0, 40),
	BackgroundColor3 = Color3.fromRGB(30, 30, 40),
	BorderSizePixel = 0,
}, root)
round(titleBar, 14)

local titleLabel = create("TextLabel", {
	Size = UDim2.new(1, -80, 1, 0),
	Position = UDim2.new(0, 12, 0, 0),
	BackgroundTransparency = 1,
	Text = "ZakaHub v5.1",
	TextColor3 = Color3.fromRGB(240, 240, 255),
	TextXAlignment = Enum.TextXAlignment.Left,
	Font = Enum.Font.GothamBold,
	TextSize = 15,
}, titleBar)

local minimizeButton = create("TextButton", {
	Size = UDim2.new(0, 30, 0, 30),
	Position = UDim2.new(1, -68, 0, 5),
	BackgroundColor3 = Color3.fromRGB(45, 45, 58),
	Text = "—",
	TextColor3 = Color3.fromRGB(230, 230, 240),
	Font = Enum.Font.GothamBold,
	TextSize = 16,
	BorderSizePixel = 0,
}, titleBar)
round(minimizeButton, 8)

local closeButton = create("TextButton", {
	Size = UDim2.new(0, 30, 0, 30),
	Position = UDim2.new(1, -34, 0, 5),
	BackgroundColor3 = Color3.fromRGB(120, 35, 45),
	Text = "×",
	TextColor3 = Color3.fromRGB(255, 235, 235),
	Font = Enum.Font.GothamBold,
	TextSize = 18,
	BorderSizePixel = 0,
}, titleBar)
round(closeButton, 8)

local scroll = create("ScrollingFrame", {
	Name = "Body",
	Size = UDim2.new(1, -16, 1, -84),
	Position = UDim2.new(0, 8, 0, 46),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	ScrollBarThickness = 4,
	CanvasSize = UDim2.new(0, 0, 0, 0),
	ScrollBarImageColor3 = Color3.fromRGB(90, 90, 120),
}, root)

pcall(function()
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
end)

local listLayout = create("UIListLayout", {
	Padding = UDim.new(0, 6),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, scroll)

local statusBar = create("TextButton", {
	Name = "Status",
	Size = UDim2.new(1, -16, 0, 26),
	Position = UDim2.new(0, 8, 1, -32),
	BackgroundColor3 = Color3.fromRGB(28, 28, 38),
	Text = "Nhật ký · 0 lỗi · chạm để xem",
	TextColor3 = Color3.fromRGB(170, 170, 200),
	Font = Enum.Font.Gotham,
	TextSize = 12,
	BorderSizePixel = 0,
}, root)
round(statusBar, 8)
S.statusLabel = statusBar

local logPanel = create("ScrollingFrame", {
	Name = "Log",
	Size = UDim2.new(1, -16, 0, 150),
	Position = UDim2.new(0, 8, 1, -186),
	BackgroundColor3 = Color3.fromRGB(15, 15, 20),
	BorderSizePixel = 0,
	Visible = false,
	ScrollBarThickness = 4,
	CanvasSize = UDim2.new(0, 0, 0, 0),
}, root)
round(logPanel, 10)

local logText = create("TextLabel", {
	Size = UDim2.new(1, -12, 0, 0),
	Position = UDim2.new(0, 6, 0, 6),
	BackgroundTransparency = 1,
	Text = "",
	TextColor3 = Color3.fromRGB(200, 220, 255),
	Font = Enum.Font.Code,
	TextSize = 11,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextYAlignment = Enum.TextYAlignment.Top,
	TextWrapped = true,
	AutomaticSize = Enum.AutomaticSize.Y,
}, logPanel)
S.logText = logText
pcall(function() logPanel.AutomaticCanvasSize = Enum.AutomaticSize.Y end)

local reopen = create("TextButton", {
	Name = "Reopen",
	Size = UDim2.new(0, 52, 0, 52),
	Position = UDim2.new(0, 12, 0, 80),
	BackgroundColor3 = Color3.fromRGB(60, 90, 220),
	Text = "ZK",
	TextColor3 = Color3.fromRGB(255, 255, 255),
	Font = Enum.Font.GothamBold,
	TextSize = 18,
	Visible = false,
	BorderSizePixel = 0,
}, screen)
round(reopen, 26)

local toggles = {}

local function refreshToggles()
	for key, button in pairs(toggles) do
		if S.F[key] then
			button.Text = button:GetAttribute("Label") .. "  ·  BẬT"
			button.BackgroundColor3 = Color3.fromRGB(35, 110, 70)
			button.TextColor3 = Color3.fromRGB(220, 255, 230)
		else
			button.Text = button:GetAttribute("Label") .. "  ·  TẮT"
			button.BackgroundColor3 = Color3.fromRGB(38, 38, 50)
			button.TextColor3 = Color3.fromRGB(200, 200, 215)
		end
	end
end
S.updateToggles = refreshToggles

local order = 0
local function nextOrder()
	order = order + 1
	return order
end

local function addSection(text)
	create("TextLabel", {
		Size = UDim2.new(1, 0, 0, 24),
		BackgroundTransparency = 1,
		Text = "── " .. text .. " ──",
		TextColor3 = Color3.fromRGB(120, 160, 255),
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextXAlignment = Enum.TextXAlignment.Left,
		LayoutOrder = nextOrder(),
	}, scroll)
end

local function addButton(text, callback)
	local button = create("TextButton", {
		Size = UDim2.new(1, -4, 0, 34),
		BackgroundColor3 = Color3.fromRGB(45, 45, 60),
		Text = text,
		TextColor3 = Color3.fromRGB(230, 230, 245),
		Font = Enum.Font.Gotham,
		TextSize = 13,
		BorderSizePixel = 0,
		LayoutOrder = nextOrder(),
	}, scroll)
	round(button, 8)
	button.Activated:Connect(function()
		if not S.alive then return end
		local ok, err = pcall(callback)
		if not ok then log("Nút lỗi: " .. tostring(err), true) end
	end)
	return button
end

local function addToggle(label, key, callback)
	local button = create("TextButton", {
		Size = UDim2.new(1, -4, 0, 34),
		BackgroundColor3 = Color3.fromRGB(38, 38, 50),
		Text = label .. "  ·  TẮT",
		TextColor3 = Color3.fromRGB(200, 200, 215),
		Font = Enum.Font.Gotham,
		TextSize = 13,
		TextWrapped = true,
		BorderSizePixel = 0,
		LayoutOrder = nextOrder(),
	}, scroll)
	button:SetAttribute("Label", label)
	round(button, 8)
	toggles[key] = button
	button.Activated:Connect(function()
		if not S.alive then return end
		setFlag(key, not S.F[key])
		if callback then
			local ok, err = pcall(callback, S.F[key])
			if not ok then log("Toggle lỗi: " .. tostring(err), true) end
		end
	end)
	return button
end

local function addNumber(label, key, min, max)
	local row = create("Frame", {
		Size = UDim2.new(1, -4, 0, 34),
		BackgroundColor3 = Color3.fromRGB(38, 38, 50),
		BorderSizePixel = 0,
		LayoutOrder = nextOrder(),
	}, scroll)
	round(row, 8)

	create("TextLabel", {
		Size = UDim2.new(0.6, -8, 1, 0),
		Position = UDim2.new(0, 10, 0, 0),
		BackgroundTransparency = 1,
		Text = label,
		TextColor3 = Color3.fromRGB(215, 215, 235),
		Font = Enum.Font.Gotham,
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, row)

	local box = create("TextBox", {
		Size = UDim2.new(0.36, -8, 0, 24),
		Position = UDim2.new(0.62, 0, 0, 5),
		BackgroundColor3 = Color3.fromRGB(22, 22, 32),
		Text = tostring(S.V[key]),
		TextColor3 = Color3.fromRGB(255, 255, 255),
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		ClearTextOnFocus = false,
		BorderSizePixel = 0,
	}, row)
	round(box, 6)

	box.FocusLost:Connect(function()
		local value = tonumber(box.Text)
		if not value then
			box.Text = tostring(S.V[key])
			return
		end
		value = math.max(min, math.min(max, value))
		S.V[key] = value
		box.Text = tostring(value)
	end)
	return box
end

--==========================================================
-- 14. CÁC NÚT
--==========================================================

addSection("1. Nhân vật")

addToggle("Tốc độ chạy", "Speed")
addNumber("Tốc độ (16–300)", "Speed", 16, 300)
addToggle("Sức nhảy", "Jump")
addNumber("Nhảy (50–500)", "Jump", 50, 500)
addToggle("Xuyên vật thể (noclip)", "Noclip")
addToggle("Làm sáng cảnh", "Bright")
addToggle("Chống đứng yên", "AFK")

addButton("Lưu vị trí hiện tại", function()
	local position = rootPosition()
	if position then
		savedPosition = position
		log(string.format("Đã lưu vị trí: %.0f, %.0f, %.0f", position.X, position.Y, position.Z))
	else
		log("Chưa có nhân vật để lưu", true)
	end
end)

addButton("Quay về vị trí đã lưu", function()
	if not savedPosition then
		log("Chưa lưu vị trí nào", true)
		return
	end
	teleportTo(savedPosition)
end)

local teleportRow = create("Frame", {
	Size = UDim2.new(1, -4, 0, 34),
	BackgroundColor3 = Color3.fromRGB(38, 38, 50),
	BorderSizePixel = 0,
	LayoutOrder = nextOrder(),
}, scroll)
round(teleportRow, 8)

local teleportBox = create("TextBox", {
	Size = UDim2.new(0.62, -8, 0, 24),
	Position = UDim2.new(0, 8, 0, 5),
	BackgroundColor3 = Color3.fromRGB(22, 22, 32),
	PlaceholderText = "tên đảo / vật thể",
	Text = "",
	TextColor3 = Color3.fromRGB(255, 255, 255),
	PlaceholderColor3 = Color3.fromRGB(130, 130, 150),
	Font = Enum.Font.Gotham,
	TextSize = 12,
	ClearTextOnFocus = false,
	BorderSizePixel = 0,
}, teleportRow)
round(teleportBox, 6)

local teleportButton = create("TextButton", {
	Size = UDim2.new(0.34, -6, 0, 24),
	Position = UDim2.new(0.64, 0, 0, 5),
	BackgroundColor3 = Color3.fromRGB(60, 90, 220),
	Text = "Bay tới",
	TextColor3 = Color3.fromRGB(255, 255, 255),
	Font = Enum.Font.GothamBold,
	TextSize = 12,
	BorderSizePixel = 0,
}, teleportRow)
round(teleportButton, 6)

teleportButton.Activated:Connect(function()
	local keyword = lower(teleportBox.Text)
	if keyword == "" then
		log("Gõ tên đảo / vật thể trước đã", true)
		return
	end
	local myPos = rootPosition()
	local best, bestPart, bestDistance = nil, nil, math.huge
	for _, object in ipairs(Workspace:GetDescendants()) do
		if (object:IsA("Model") or object:IsA("BasePart")) and string.find(lower(object.Name), keyword, 1, true) then
			local part = partOf(object)
			if part then
				local d = myPos and distance(myPos, part.Position) or 0
				if d < bestDistance then
					best, bestPart, bestDistance = object, part, d
				end
			end
		end
	end
	if bestPart then
		teleportTo(bestPart.Position + Vector3.new(0, 5, 0))
		log(string.format("Đã bay tới: %s (cách %.0f stud)", best.Name, bestDistance))
	else
		log("Không thấy vật thể nào tên chứa: " .. teleportBox.Text, true)
	end
end)

addSection("2. ESP (nhìn xuyên tường)")

addToggle("ESP quái", "ESPEnemy")
addToggle("ESP boss", "ESPBoss")
addToggle("ESP trái", "ESPFruit")
addToggle("ESP rương", "ESPChest")
addToggle("ESP trứng", "ESPEgg")
addToggle("ESP sinh vật biển", "ESPSea")
addToggle("ESP người chơi", "ESPPlayer")

addButton("Xoá ESP + tắt các nút ESP", function()
	for _, key in ipairs({ "ESPEnemy", "ESPBoss", "ESPFruit", "ESPChest", "ESPEgg", "ESPSea", "ESPPlayer" }) do
		setFlag(key, false)
	end
	clearAllEsp()
	log("Đã xoá ESP")
end)

addSection("3. Auto farm")

addToggle("Farm quái gần nhất", "Farm")
addToggle("Farm boss", "BossFarm")
addToggle("Săn sự kiện biển", "SeaHunt")
addToggle("Đánh liên tục (fast attack)", "Attack")
addToggle("Tự bay tới rương", "Chest")
addToggle("Tự bay tới trái", "Fruit")
addToggle("Tự bay tới trứng", "Egg")
addNumber("Tầm quét (stud)", "Range", 50, 2000)
addNumber("Độ cao khi bay", "Height", 0, 30)
addNumber("Tốc độ đánh (giây)", "AttackDelay", 0.05, 2)

addSection("4. Nhiệm vụ (quest)")

local seaLabel = create("TextLabel", {
	Size = UDim2.new(1, -4, 0, 30),
	BackgroundColor3 = Color3.fromRGB(32, 32, 44),
	Text = "",
	TextColor3 = Color3.fromRGB(220, 230, 255),
	Font = Enum.Font.GothamBold,
	TextSize = 12,
	BorderSizePixel = 0,
	LayoutOrder = nextOrder(),
}, scroll)
round(seaLabel, 8)

refreshQuestLabel = function()
	local entry = currentQuestEntry()
	if not entry then
		seaLabel.Text = "Sea " .. S.quest.sea .. " · chưa có quest"
		return
	end
	seaLabel.Text = string.format("Sea %d · %s (id %s, lv %s)", S.quest.sea, entry.name, tostring(entry.id), tostring(entry.level))
end

addButton("Đổi Sea (1 → 2 → 3)", function()
	S.quest.sea = (S.quest.sea % 3) + 1
	S.quest.index = 1
	S.quest.entry = questsForSea(S.quest.sea)[1]
	refreshQuestLabel()
	log("Chọn Sea " .. S.quest.sea)
end)

addButton("Quest tiếp theo trong Sea", function()
	local list = questsForSea(S.quest.sea)
	if #list == 0 then return end
	S.quest.index = (S.quest.index % #list) + 1
	S.quest.entry = list[S.quest.index]
	refreshQuestLabel()
end)

addButton("Tới NPC quest", function()
	local entry = currentQuestEntry()
	if entry then goToNpc(entry) end
end)

addButton("Nhận quest ngay", function()
	startQuest(currentQuestEntry())
end)

addButton("Trả quest ngay (claim)", function()
	claimQuest(currentQuestEntry())
end)

addToggle("AUTO QUEST: nhận → farm đúng quái → trả → quest kế", "QuestLoop")
addNumber("Farm mỗi quest (giây)", "QuestFarmTime", 10, 300)

addButton("HỌC quest ID (bật rồi nhận quest tay 1 lần)", function()
	local ok, err = installQuestHook()
	if ok then
		log("Đã bật học quest: giờ vào game nhận quest bằng tay, nó sẽ ghi lại ID.")
	else
		log("Không hook được: " .. tostring(err), true)
	end
end)

addButton("Danh sách quest đã học", function()
	if #learnedQuests == 0 then
		log("Chưa học được quest nào")
		return
	end
	local parts = {}
	for _, item in ipairs(learnedQuests) do
		parts[#parts + 1] = item.name .. "=" .. tostring(item.id)
	end
	log("Đã học: " .. table.concat(parts, ", "))
end)

addSection("5. Quét game (để biết tên thật)")

addButton("Quét danh sách remote", scanRemotes)
addButton("Quét tên quái / boss", scanUnits)
addButton("Quét vật thể gần đây (400 stud)", scanNearby)

addSection("6. Hệ thống")

addButton("Tắt toàn bộ tính năng", function()
	for key in pairs(S.F) do
		setFlag(key, false)
	end
	clearAllEsp()
	restoreMovement()
	updateBright()
	log("Đã tắt hết và trả lại thuộc tính gốc.")
end)

addButton("Gỡ script (dọn sạch)", function()
	if S.cleanup then S.cleanup() end
end)

refreshQuestLabel()
refreshToggles()

--==========================================================
-- 15. KÉO MENU / THU NHỎ
--==========================================================

do
	local dragging, dragStart, startPosition

	titleBar.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			dragStart = input.Position
			startPosition = root.Position
		end
	end)

	connect(UIS.InputChanged, "Kéo menu", function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement
			or input.UserInputType == Enum.UserInputType.Touch) then
			local delta = input.Position - dragStart
			root.Position = UDim2.new(
				startPosition.X.Scale, startPosition.X.Offset + delta.X,
				startPosition.Y.Scale, startPosition.Y.Offset + delta.Y
			)
		end
	end)

	connect(UIS.InputEnded, "Thả menu", function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end)

	connect(UIS.WindowFocusReleased, "Dừng kéo", function()
		dragging = false
	end)
end

minimizeButton.Activated:Connect(function()
	root.Visible = false
	reopen.Visible = true
end)

reopen.Activated:Connect(function()
	root.Visible = true
	reopen.Visible = false
end)

closeButton.Activated:Connect(function()
	if S.cleanup then S.cleanup() end
end)

statusBar.Activated:Connect(function()
	logPanel.Visible = not logPanel.Visible
end)

logPanel:GetPropertyChangedSignal("AbsoluteCanvasSize"):Connect(function()
	-- giữ canvas theo nội dung
end)

--==========================================================
-- 16. QUÉT ĐỒ RƠI BAN ĐẦU + THEO DÕI
--==========================================================

task.spawn(function()
	for index, object in ipairs(Workspace:GetDescendants()) do
		if not S.alive then return end
		pcall(indexLoot, object)
		pcall(indexUnit, object)
		if index % 500 == 0 then task.wait() end
	end
	log("Đã quét xong đồ rơi ban đầu.")
end)

connect(Workspace.DescendantAdded, "Thêm vật thể", function(object)
	indexLoot(object)
	indexUnit(object)
end)

connect(Workspace.DescendantRemoving, "Bỏ vật thể", function(object)
	for _, store in pairs(lootIndex) do
		store[object] = nil
	end
end)

--==========================================================
-- 17. NHÂN VẬT / HỒI SINH
--==========================================================

local function bindCharacter(character)
	original.speed = nil
	original.jump = nil
	original.collisions = {}
	farmTarget = nil
	S.quest.phase = "idle"

	task.spawn(function()
		local rootPart = character:WaitForChild("HumanoidRootPart", 8)
		if rootPart and S.alive and character == P.Character then
			log("Đã nhận nhân vật, bắt đầu chạy.")
		end
	end)
end

connect(P.CharacterAdded, "Hồi sinh", function(character)
	bindCharacter(character)
end)

connect(P.CharacterRemoving, "Mất nhân vật", function()
	restoreMovement()
	clearAllEsp()
	farmTarget = nil
end)

if P.Character then bindCharacter(P.Character) end

connect(P.Idled, "Chống đứng yên", function()
	if not S.F.AFK then return end
	local ok = pcall(function()
		local VirtualUser = game:GetService("VirtualUser")
		VirtualUser:CaptureController()
		VirtualUser:ClickButton2(Vector2.new(0, 0))
	end)
	if not ok then
		setFlag("AFK", false)
		log("Máy chủ không cho chống đứng yên, đã tắt mục này.", true)
	end
end)

--==========================================================
-- 18. VÒNG LẶP CHÍNH
--==========================================================

local timerMove, timerEsp, timerFarm, timerQuest = 0, 0, 0, 0

connect(RunService.Heartbeat, "Vòng lặp", function(dt)
	timerMove = timerMove + dt
	timerEsp = timerEsp + dt
	timerFarm = timerFarm + dt
	timerQuest = timerQuest + dt

	if timerMove >= 0.1 then
		timerMove = timerMove % 0.1
		guard("Di chuyển", updateMovement)
		guard("Ánh sáng", updateBright)
		if S.F.Noclip then guard("Noclip", updateNoclip) end
	end

	if timerEsp >= 0.7 then
		timerEsp = timerEsp % 0.7
		if S.F.ESPEnemy or S.F.ESPBoss or S.F.ESPFruit or S.F.ESPChest
			or S.F.ESPEgg or S.F.ESPSea or S.F.ESPPlayer or next(espObjects) ~= nil then
			guard("ESP", syncEsp)
		end
		local camera = Workspace.CurrentCamera
		if camera and camera.ViewportSize then
			scale.Scale = math.max(0.55, math.min(1,
				(camera.ViewportSize.X - 24) / 320,
				(camera.ViewportSize.Y - 90) / 460
			))
		end
	end

	if timerFarm >= 0.2 then
		timerFarm = timerFarm % 0.2
		if S.F.Farm or S.F.BossFarm then
			guard("Farm", farmStep)
		end
		if S.F.SeaHunt then
			guard("Săn biển", seaStep)
		end
		if not S.F.Farm and not S.F.BossFarm then
			guard("Nhặt đồ", lootStep)
		end
	end

	-- đánh theo đúng AttackDelay (bản cũ bị chặn sàn 0.2s)
	if S.F.Attack and aliveCheck(getChar()) then
		guard("Đánh", attackLoop, false)
	elseif (S.F.Farm or S.F.BossFarm or S.F.SeaHunt or S.F.QuestLoop)
		and farmTarget and aliveCheck(farmTarget) then
		local part = partOf(farmTarget)
		local myPos = rootPosition()
		if part and myPos and distance(myPos, part.Position) < 30 then
			guard("Đánh", attackLoop, false)
		end
	end

	if timerQuest >= 0.5 then
		timerQuest = timerQuest % 0.5
		if S.F.QuestLoop then
			guard("Quest", questTick)
		end
	end
end)

--==========================================================
-- 19. DỌN SẠCH
--==========================================================

local function cleanup()
	if not S.alive then return end
	S.alive = false

	for _, conn in ipairs(connections) do
		pcall(function() conn:Disconnect() end)
	end
	connections = {}

	pcall(restoreMovement)
	pcall(function()
		for part, canCollide in pairs(original.collisions) do
			if part and part.Parent then part.CanCollide = canCollide end
		end
		original.collisions = {}
	end)
	pcall(function()
		if original.lighting then
			Lighting.Brightness = original.lighting.Brightness
			Lighting.ClockTime = original.lighting.ClockTime
			Lighting.FogEnd = original.lighting.FogEnd
			Lighting.Ambient = original.lighting.Ambient
		end
	end)
	pcall(clearAllEsp)
	pcall(function() screen:Destroy() end)
	if hookRestore then pcall(hookRestore) end

	if env.ZakaHubController and env.ZakaHubController.cleanup == cleanup then
		env.ZakaHubController = nil
	end
	warn("[Zaka] Đã gỡ script.")
end

S.cleanup = cleanup
env.ZakaHubController = { cleanup = cleanup }

--==========================================================
-- 20. KHỞI ĐỘNG
--==========================================================

refreshToggles()
refreshQuestLabel()

log("ZakaHub v5.1 đã chạy. Bấm nút dưới đáy menu để xem log.")
log("Quest: chọn Sea -> chọn quest -> bật AUTO QUEST.")
log("Lưu ý: bảng quest mẫu chưa chắc đúng tên/id của game; quest không ăn thì dùng HỌC quest.")
log("Nếu quest không ăn ID: bấm HỌC quest rồi nhận quest tay 1 lần.")
log("Chưa test trên Roblox thật – lỗi thì chụp dòng [LỖI] gửi mình.")

