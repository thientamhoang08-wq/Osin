--[[ ==========================================================================
	ZakaHub v6.2  ·  Blox Fruits + Steal An Egg  (mobile / PC)
	Kết hợp v6.0 (giao diện/tính năng) + v6.1 (di chuyển/route/ESP tên)
	Loader: getgenv().Key = "ZAKA2026" rồi loadstring main.lua
	Không obfuscate - đọc được từng dòng - sửa được từng chỗ
	UI tiếng Việt, tự co giãn, kéo được, thu nhỏ về nút ZK
	========================================================================== ]]

-- Kiểm tra key (loader đặt getgenv().Key trước khi chạy)
do
	local supplied = ""
	pcall(function() supplied = tostring(getgenv().Key or "") end)
	if supplied ~= "ZAKA2026" then
		warn("[ZakaHub] Sai key. Dùng: getgenv().Key = \"ZAKA2026\"")
		return
	end
	pcall(function()
		if type(getgenv().ZakaHubCleanup) == "function" then getgenv().ZakaHubCleanup() end
	end)
end

local env = (getfenv and getfenv()) or _G

local function tryService(name)
	local ok, service = pcall(function() return game:GetService(name) end)
	if ok then return service end
	return nil
end

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")
local P = Players.LocalPlayer

local UserInputService = tryService("UserInputService")
local TweenService = tryService("TweenService")
local VirtualUser = tryService("VirtualUser")
local TeleportService = tryService("TeleportService")
local HttpService = tryService("HttpService")
local CoreGui = tryService("CoreGui")
local StarterGui = tryService("StarterGui")

--==========================================================================
-- 1. TRẠNG THÁI
--==========================================================================

local S = {
	F = {},              -- cờ bật/tắt từng tính năng
	N = {                -- các ô số
		Speed = 16,
		Jump = 50,
		FlySpeed = 60,
		Range = 700,
		Height = 4,
		AttackDelay = 0.12,
		AuraRange = 30,
		QuestFarmTime = 240,
		ESPDist = 2500,
		AimRange = 300,
		KenRange = 30,
	},
	quest = { sea = 1, index = 1, entry = nil },
	saved = nil,
	flyY = nil,
	alive = true,
	errors = 0,
	lastError = "",
	lastErrorAt = 0,
	startedAt = os.clock(),
	moveMode = "tp", -- walk | fly | tp (cho NPC/route/loot xa)
	route = {},
	questBusy = false,
	selfInvoke = false,
	hookInstalled = false,
	kenActiveUntil = 0,
	busoDone = false,
}

local original = { Lighting = nil, Collide = {} }
local combat = { module = nil, tried = false, shakerStopped = false }
local gui = { logText = nil, statusLabel = nil, root = nil, screen = nil, logPanel = nil }
local learnedQuests = {}
local earlyConnections = {}
local lastLogLines = {}

local function now()
	return os.clock()
end

local function log(message, isError)
	message = tostring(message)
	local t = now()
	if isError then
		if message == S.lastError and (t - S.lastErrorAt) < 3 then
			return
		end
		S.lastError = message
		S.lastErrorAt = t
		S.errors = S.errors + 1
	end
	local stamp = string.format("[%s] %s", os.date("%H:%M:%S"), message)
	lastLogLines[#lastLogLines + 1] = stamp
	if #lastLogLines > 120 then
		table.remove(lastLogLines, 1)
	end
	if gui.logText then
		local startIndex = math.max(1, #lastLogLines - 40)
		local chunk = {}
		for i = startIndex, #lastLogLines do
			chunk[#chunk + 1] = lastLogLines[i]
		end
		gui.logText.Text = table.concat(chunk, "\n")
	end
	if gui.statusLabel then
		gui.statusLabel.Text = string.format("Nhật ký · %d lỗi · chạm để xem", S.errors)
	end
end

local function notify(text)
	if StarterGui then
		pcall(function()
			StarterGui:SetCore("SendNotification", { Title = "ZakaHub v6.2", Text = text, Duration = 3 })
		end)
	end
end

--==========================================================================
-- 2. TIỆN ÍCH
--==========================================================================

local function lower(text)
	return string.lower(tostring(text or ""))
end

local function contains(text, keyword)
	if keyword == nil or keyword == "" then return false end
	return string.find(lower(text), lower(keyword), 1, true) ~= nil
end

local function getChar()
	local character = P.Character
	if character and character.Parent then return character end
	return nil
end

local function getHum()
	local character = getChar()
	if not character then return nil end
	return character:FindFirstChildOfClass("Humanoid")
end

local function getRoot()
	local character = getChar()
	if not character then return nil end
	local root = character:FindFirstChild("HumanoidRootPart")
	if root then return root end
	if character.PrimaryPart then return character.PrimaryPart end
	return character:FindFirstChildWhichIsA("BasePart", true)
end

local function partOf(object)
	if not object then return nil end
	if object:IsA("BasePart") then return object end
	if object:IsA("Model") then
		local root = object:FindFirstChild("HumanoidRootPart")
		if root then return root end
		if object.PrimaryPart then return object.PrimaryPart end
		return object:FindFirstChildWhichIsA("BasePart", true)
	end
	return nil
end

local function distanceTo(object)
	local root = getRoot()
	local part = partOf(object)
	if not root or not part then return math.huge end
	return (root.Position - part.Position).Magnitude
end

local function healthOf(model)
	local hum = model:FindFirstChildOfClass("Humanoid")
	if hum then return hum.Health, hum.MaxHealth end
	return 0, 0
end

local function teleportTo(position, lookAt)
	local root = getRoot()
	if not root or not position then return false end
	pcall(function()
		if lookAt then
			root.CFrame = CFrame.new(position, Vector3.new(lookAt.X, position.Y, lookAt.Z))
		else
			root.CFrame = CFrame.new(position)
		end
		root.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
	end)
	return true
end

-- Di chuyển tới điểm xa theo chế độ: walk (từng chặng) / fly / tp
local function gotoPoint(target, stopDist)
	stopDist = stopDist or 8
	local root = getRoot()
	if not root or not target then return false end
	if (root.Position - target).Magnitude <= stopDist then return true end
	if S.moveMode == "walk" then
		local t0, lastPos, stuck = now(), root.Position, 0
		while now() - t0 < 25 and S.alive do
			local r, h = getRoot(), getHum()
			if not r or not h then return false end
			local flat = Vector3.new(target.X, r.Position.Y, target.Z)
			local d = (flat - r.Position).Magnitude
			if d <= stopDist then pcall(function() h:MoveTo(r.Position) end) return true end
			local dir = (flat - r.Position).Unit
			local leg = r.Position + dir * math.min(d, 40)
			pcall(function() h:MoveTo(Vector3.new(leg.X, target.Y, leg.Z)) end)
			task.wait(0.22)
			if (r.Position - lastPos).Magnitude < 1.2 then
				stuck = stuck + 1
				pcall(function() h.Jump = true end)
				if stuck >= 3 then
					teleportTo(r.Position + dir * 14 + Vector3.new(0, 5, 0))
					stuck = 0
				end
			else stuck = 0 end
			lastPos = r.Position
		end
		return false
	elseif S.moveMode == "fly" then
		local t0 = now()
		while now() - t0 < 25 and S.alive do
			local r = getRoot()
			if not r then return false end
			local d = (target - r.Position).Magnitude
			if d <= stopDist then return true end
			local dir = (target - r.Position).Unit
			teleportTo(r.Position + dir * math.min(d, 18), target)
			task.wait(0.05)
		end
		return false
	end
	teleportTo(target + Vector3.new(0, 3, 0))
	task.wait(0.15)
	local r2 = getRoot()
	return r2 ~= nil and (r2.Position - target).Magnitude <= stopDist + 12
end

local function isPlayerCharacter(model)
	if not model then return false end
	local ok, player = pcall(function() return Players:GetPlayerFromCharacter(model) end)
	return ok and player ~= nil
end

--==========================================================================
-- 3. REMOTE / GAME API  (Blox Fruits dùng CommF_)
--==========================================================================

local function remoteFolder()
	local remotes = RS:FindFirstChild("Remotes")
	return remotes
end

local function commF()
	local remotes = remoteFolder()
	if not remotes then return nil end
	return remotes:FindFirstChild("CommF_")
end

local function invoke(...)
	local remote = commF()
	if not remote then
		log("Không thấy CommF_ (vào đúng game trước đã)", true)
		return nil
	end
	local ok, result = pcall(function(...)
		return remote:InvokeServer(...)
	end, ...)
	if not ok then
		log("Remote lỗi: " .. tostring(result), true)
		return nil
	end
	return result
end

local function fireRemote(remoteName, ...)
	local remotes = remoteFolder()
	if not remotes then return end
	local remote = remotes:FindFirstChild(remoteName)
	if not remote then return end
	pcall(function(...)
		if remote:IsA("RemoteEvent") or remote.ClassName == "RemoteEvent" then
			remote:FireServer(...)
		else
			remote:InvokeServer(...)
		end
	end, ...)
end

--==========================================================================
-- 4. DỮ LIỆU GAME: QUEST / BOSS / NPC
--==========================================================================

-- ID quest đổi theo bản update -> dùng nút "HỌC quest ID" để lấy ID thật.
-- Tên quest theo dạng game dùng: StartQuest("JungleQuest", 1/2).
-- Bảng này là gợi ý theo Sea; sai bản update thì dùng nút HỌC quest ID,
-- ID học được sẽ tự áp vào quest đang chọn.
local QUESTS = {
	[1] = {
		{ name = "Bandit", id = "BanditQuest1", level = 1, req = 1, mob = "Bandit", npc = "Bandit" },
		{ name = "Monkey", id = "JungleQuest", level = 1, req = 15, mob = "Monkey", npc = "Jungle" },
		{ name = "Gorilla", id = "JungleQuest", level = 2, req = 20, mob = "Gorilla", npc = "Jungle" },
		{ name = "Pirate", id = "BuggyQuest1", level = 1, req = 30, mob = "Pirate", npc = "Buggy" },
		{ name = "Brute", id = "BuggyQuest1", level = 2, req = 40, mob = "Brute", npc = "Buggy" },
		{ name = "Desert Bandit", id = "DesertQuest", level = 1, req = 60, mob = "Desert Bandit", npc = "Desert" },
		{ name = "Desert Officer", id = "DesertQuest", level = 2, req = 75, mob = "Desert Officer", npc = "Desert" },
		{ name = "Snow Bandit", id = "SnowQuest", level = 1, req = 90, mob = "Snow Bandit", npc = "Snow" },
		{ name = "Snowman", id = "SnowQuest", level = 2, req = 105, mob = "Snowman", npc = "Snow" },
		{ name = "Chief Petty Officer", id = "MarineQuest2", level = 1, req = 120, mob = "Chief Petty Officer", npc = "Marine" },
		{ name = "Sky Bandit", id = "SkyQuest1", level = 1, req = 150, mob = "Sky Bandit", npc = "Sky" },
		{ name = "Dark Master", id = "SkyQuest1", level = 2, req = 175, mob = "Dark Master", npc = "Sky" },
		{ name = "Prisoner", id = "PrisonerQuest", level = 1, req = 190, mob = "Prisoner", npc = "Prisoner" },
		{ name = "Dangerous Prisoner", id = "PrisonerQuest", level = 2, req = 210, mob = "Dangerous Prisoner", npc = "Prisoner" },
		{ name = "Toga Warrior", id = "ColosseumQuest", level = 1, req = 250, mob = "Toga Warrior", npc = "Colosseum" },
		{ name = "Gladiator", id = "ColosseumQuest", level = 2, req = 275, mob = "Gladiator", npc = "Colosseum" },
		{ name = "Military Soldier", id = "MagmaQuest", level = 1, req = 300, mob = "Military Soldier", npc = "Magma" },
		{ name = "Military Spy", id = "MagmaQuest", level = 2, req = 325, mob = "Military Spy", npc = "Magma" },
		{ name = "Fishman Warrior", id = "FishmanQuest", level = 1, req = 375, mob = "Fishman Warrior", npc = "Fishman" },
		{ name = "Fishman Lord", id = "FishmanQuest", level = 2, req = 400, mob = "Fishman Lord", npc = "Fishman" },
		{ name = "Sky Warrior", id = "SkyQuest2", level = 1, req = 450, mob = "Sky Warrior", npc = "Sky" },
		{ name = "God", id = "SkyQuest2", level = 2, req = 475, mob = "God", npc = "Sky" },
	},
	[2] = {
		{ name = "Raider", id = "Area1Quest", level = 1, req = 700, mob = "Raider", npc = "Area 1" },
		{ name = "Mercenary", id = "Area1Quest", level = 2, req = 725, mob = "Mercenary", npc = "Area 1" },
		{ name = "Swan Pirate", id = "Area2Quest", level = 1, req = 750, mob = "Swan Pirate", npc = "Area 2" },
		{ name = "Factory Staff", id = "Area2Quest", level = 2, req = 775, mob = "Factory Staff", npc = "Area 2" },
		{ name = "Marine Captain", id = "MarineQuest3", level = 1, req = 800, mob = "Marine Captain", npc = "Marine" },
		{ name = "Zombie", id = "ZombieQuest", level = 1, req = 850, mob = "Zombie", npc = "Zombie" },
		{ name = "Vampire", id = "ZombieQuest", level = 2, req = 875, mob = "Vampire", npc = "Zombie" },
		{ name = "Snow Trooper", id = "SnowMountainQuest", level = 1, req = 900, mob = "Snow Trooper", npc = "Snow" },
		{ name = "Winter Warrior", id = "SnowMountainQuest", level = 2, req = 925, mob = "Winter Warrior", npc = "Snow" },
		{ name = "Lab Subordinate", id = "HotAndColdQuest", level = 1, req = 950, mob = "Lab Subordinate", npc = "Lab" },
		{ name = "Horned Warrior", id = "HotAndColdQuest", level = 2, req = 975, mob = "Horned Warrior", npc = "Horned" },
		{ name = "Ship Deckhand", id = "CursedShipQuest", level = 1, req = 1250, mob = "Ship Deckhand", npc = "Ship" },
		{ name = "Ship Engineer", id = "CursedShipQuest", level = 2, req = 1275, mob = "Ship Engineer", npc = "Ship" },
		{ name = "Water Fighter", id = "IceCreamQuest", level = 1, req = 1300, mob = "Water Fighter", npc = "Ice Cream" },
		{ name = "Citizen", id = "IceCreamQuest", level = 2, req = 1325, mob = "Citizen", npc = "Ice Cream" },
	},
	[3] = {
		{ name = "Pirate Millionaire", id = "PirateMillionaireQuest", level = 1, req = 1500, mob = "Pirate Millionaire", npc = "Millionaire" },
		{ name = "Dragon Crew Warrior", id = "DragonQuest", level = 1, req = 1525, mob = "Dragon Crew Warrior", npc = "Dragon" },
		{ name = "Dragon Crew Archer", id = "DragonQuest", level = 2, req = 1575, mob = "Dragon Crew Archer", npc = "Dragon" },
		{ name = "Female Islander", id = "IslanderQuest", level = 1, req = 1600, mob = "Female Islander", npc = "Islander" },
		{ name = "Giant Islander", id = "IslanderQuest", level = 2, req = 1625, mob = "Giant Islander", npc = "Islander" },
		{ name = "Marine Commodore", id = "MarineQuest4", level = 1, req = 1650, mob = "Marine Commodore", npc = "Marine" },
		{ name = "Marine Rear Admiral", id = "MarineQuest4", level = 2, req = 1675, mob = "Marine Rear Admiral", npc = "Marine" },
		{ name = "Fishman Raider", id = "FishmanQuest3", level = 1, req = 1700, mob = "Fishman Raider", npc = "Fishman" },
		{ name = "Fishman Captain", id = "FishmanQuest3", level = 2, req = 1725, mob = "Fishman Captain", npc = "Fishman" },
		{ name = "Forest Pirate", id = "ForestQuest", level = 1, req = 1750, mob = "Forest Pirate", npc = "Forest" },
		{ name = "Mythological Pirate", id = "ForestQuest", level = 2, req = 1775, mob = "Mythological Pirate", npc = "Forest" },
		{ name = "Jungle Pirate", id = "JunglePirateQuest", level = 1, req = 1800, mob = "Jungle Pirate", npc = "Jungle" },
		{ name = "Musketeer Pirate", id = "JunglePirateQuest", level = 2, req = 1825, mob = "Musketeer Pirate", npc = "Jungle" },
		{ name = "Reborn Skeleton", id = "HauntedQuest1", level = 1, req = 1975, mob = "Reborn Skeleton", npc = "Haunted" },
		{ name = "Living Zombie", id = "HauntedQuest1", level = 2, req = 2000, mob = "Living Zombie", npc = "Haunted" },
		{ name = "Demonic Soul", id = "HauntedQuest2", level = 1, req = 2025, mob = "Demonic Soul", npc = "Haunted" },
		{ name = "Posessed Mummy", id = "HauntedQuest2", level = 2, req = 2050, mob = "Posessed Mummy", npc = "Haunted" },
		{ name = "Peanut Scout", id = "NutsIslandQuest", level = 1, req = 2075, mob = "Peanut Scout", npc = "Peanut" },
		{ name = "Candy Rebel", id = "IceCreamIslandQuest", level = 1, req = 2300, mob = "Candy Rebel", npc = "Candy" },
		{ name = "Cursed Skeleton", id = "CursedSkeletonQuest", level = 1, req = 2425, mob = "Cursed Skeleton", npc = "Cursed" },
	},
}

local BOSSES = {
	[1] = { "Gorilla King", "Bobby", "The Saw", "Yeti", "Pirate Lord", "Thunder God", "Ice Admiral", "Greybeard", "Saber Expert", "Soul Reaper" },
	[2] = { "Cursed Captain", "Darkbeard", "Diamond", "Rip_Indra", "Order", "Dough King", "Cake Prince", "Sea Beast" },
	[3] = { "Stone", "Hydra Leader", "Kitsune", "Longma", "Tide Keeper", "Elite Pirate", "Leviathan", "Terror Shark", "Sea Beast", "Dough King", "Cake Prince", "Soul Reaper", "Darkbeard", "Rip_Indra" },
}

local SEA_KEYWORDS = {
	"sea beast", "seabeast", "terror shark", "leviathan", "hydra", "fishman lord",
	"shark", "sea_", "kraken", "isle", "sailor",
}

local NPC_QUICK = {
	{ label = "Trái ác quỷ (Fruit Dealer)", keyword = "Blox Fruit Dealer" },
	{ label = "Kiếm (Sword Dealer)", keyword = "Sword Dealer" },
	{ label = "Súng (Gun Dealer)", keyword = "Gun Dealer" },
	{ label = "Haki (Haki Teacher)", keyword = "Haki" },
	{ label = "Rèn (Blacksmith)", keyword = "Blacksmith" },
	{ label = "Ability Master", keyword = "Ability" },
	{ label = "Cousin (mua trái random)", keyword = "Cousin" },
}

local function questsForSea(sea)
	return QUESTS[sea] or QUESTS[1]
end

local function currentQuest()
	if S.quest.entry then return S.quest.entry end
	local list = questsForSea(S.quest.sea)
	S.quest.index = math.min(S.quest.index, #list)
	S.quest.index = math.max(S.quest.index, 1)
	S.quest.entry = list[S.quest.index]
	return S.quest.entry
end

--==========================================================================
-- 5. QUÉT MỤC TIÊU (quái / boss / đồ rơi)
--==========================================================================

local units = {}
local unitsAt = 0
local UNIT_REFRESH = 0.8

local function scanUnitsNow()
	local list, seen = {}, {}
	local myCharacter = getChar()
	local function push(model, fromRoot)
		if model == myCharacter or seen[model] then return end
		if isPlayerCharacter(model) then return end
		-- NPC giao quest đứng thẳng trong Workspace: có prompt/click thì bỏ qua
		if fromRoot and (model:FindFirstChildWhichIsA("ProximityPrompt", true)
			or model:FindFirstChildWhichIsA("ClickDetector", true)) then return end
		local hum = model:FindFirstChildOfClass("Humanoid")
		if not hum or hum.Health <= 0 then return end
		local root = model:FindFirstChild("HumanoidRootPart")
		if not root then return end
		seen[model] = true
		list[#list + 1] = { model = model, hum = hum, root = root, name = model.Name }
	end
	local enemies = Workspace:FindFirstChild("Enemies")
	local bosses = Workspace:FindFirstChild("Bosses")
	if enemies or bosses then
		for _, folder in ipairs({ enemies, bosses }) do
			if folder then
				for _, child in ipairs(folder:GetChildren()) do
					if child:IsA("Model") then push(child, false) end
				end
			end
		end
		for _, child in ipairs(Workspace:GetChildren()) do
			if child:IsA("Model") then push(child, true) end
		end
	else
		for _, object in ipairs(Workspace:GetDescendants()) do
			if object:IsA("Model") then push(object, true) end
		end
	end
	units = list
	unitsAt = now()
	return list
end

local function getUnits()
	if (now() - unitsAt) > UNIT_REFRESH then
		return scanUnitsNow()
	end
	return units
end

local function nearestUnit(keyword, maxDistance, includePlayers)
	local root = getRoot()
	if not root then return nil end
	maxDistance = maxDistance or S.N.Range
	local best, bestDistance = nil, math.huge
	for _, unit in ipairs(getUnits()) do
		local okName = (keyword == nil) or contains(unit.name, keyword)
		if okName and unit.model.Parent and unit.hum and unit.hum.Health > 0 then
			local skipPlayer = (not includePlayers) and isPlayerCharacter(unit.model)
			if not skipPlayer then
				local d = (root.Position - unit.root.Position).Magnitude
				if d <= maxDistance and d < bestDistance then
					best, bestDistance = unit, d
				end
			end
		end
	end
	if best then
		best.distance = bestDistance
	end
	return best
end

local function nearestLoot(keyword, maxDistance)
	local root = getRoot()
	if not root then return nil end
	maxDistance = maxDistance or S.N.Range
	local best, bestDistance, bestPart = nil, math.huge, nil
	for _, object in ipairs(Workspace:GetDescendants()) do
		if object:IsA("Model") or object:IsA("BasePart") then
			if contains(object.Name, keyword) then
				local part = partOf(object)
				if part then
					local d = (root.Position - part.Position).Magnitude
					if d <= maxDistance and d < bestDistance then
						best, bestDistance, bestPart = object, d, part
					end
				end
			end
		end
	end
	if best then
		return best, bestDistance, bestPart
	end
	return nil
end

--==========================================================================
-- 6. ESP
--==========================================================================

local espList = {}
local espGroups = {
	ESPEnemy = { keyword = nil, folderOnly = true, color = Color3.fromRGB(255, 90, 90) },
	ESPBoss  = { keyword = nil, boss = true, color = Color3.fromRGB(255, 40, 160) },
	ESPFruit = { loot = "fruit", color = Color3.fromRGB(120, 255, 140) },
	ESPChest = { loot = "chest", color = Color3.fromRGB(255, 210, 90) },
	ESPEgg   = { loot = "egg", color = Color3.fromRGB(200, 160, 255) },
	ESPSea   = { sea = true, color = Color3.fromRGB(90, 220, 255) },
	ESPPlayer = { players = true, color = Color3.fromRGB(120, 190, 255) },
}

local function clearEsp()
	for model, rec in pairs(espList) do
		pcall(function() rec.hl:Destroy() end)
		if rec.bb then pcall(function() rec.bb:Destroy() end) end
	end
	espList = {}
end

local function addEsp(model, color)
	if not model or espList[model] then return end
	local ok, rec = pcall(function()
		local h = Instance.new("Highlight")
		h.Name = "ZakaESP"
		h.Adornee = model
		h.FillColor = color
		h.OutlineColor = color
		h.FillTransparency = 0.55
		h.OutlineTransparency = 0.1
		h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
		h.Parent = model
		local bb = Instance.new("BillboardGui")
		bb.Name = "ZakaESPName"
		bb.AlwaysOnTop = true
		bb.Size = UDim2.new(0, 160, 0, 30)
		bb.StudsOffset = Vector3.new(0, 3, 0)
		bb.Adornee = model
		bb.Parent = model
		local tl = Instance.new("TextLabel")
		tl.Name = "txt"
		tl.Size = UDim2.new(1, 0, 1, 0)
		tl.BackgroundTransparency = 1
		tl.TextScaled = true
		tl.Font = Enum.Font.GothamBold
		tl.TextColor3 = color
		tl.TextStrokeTransparency = 0.3
		tl.Text = model.Name
		tl.Parent = bb
		return { hl = h, bb = bb, label = tl }
	end)
	if ok and rec then espList[model] = rec end
end

local function refreshEsp()
	local any = false
	for key in pairs(espGroups) do
		if S.F[key] then any = true break end
	end
	if not any then
		if next(espList) then clearEsp() end
		return
	end

	local wanted = {}

	if S.F.ESPEnemy or S.F.ESPBoss then
		for _, unit in ipairs(getUnits()) do
			local isPlayer = isPlayerCharacter(unit.model)
			if not isPlayer then
				local name = lower(unit.name)
				local isBoss = string.find(name, "boss", 1, true) ~= nil
				for _, bossName in ipairs(BOSSES[S.quest.sea] or {}) do
					if contains(name, lower(bossName)) then isBoss = true break end
				end
				if S.F.ESPEnemy and not isBoss then
					wanted[unit.model] = espGroups.ESPEnemy.color
				elseif S.F.ESPBoss and isBoss then
					wanted[unit.model] = espGroups.ESPBoss.color
				end
			end
		end
	end

	if S.F.ESPFruit or S.F.ESPChest or S.F.ESPEgg then
		local root = getRoot()
		local candidates = {}
		for _, object in ipairs(Workspace:GetDescendants()) do
			if object:IsA("Model") or object:IsA("BasePart") then
				local name = lower(object.Name)
				local color = nil
				if S.F.ESPChest and string.find(name, "chest", 1, true) then color = espGroups.ESPChest.color
				elseif S.F.ESPFruit and string.find(name, "fruit", 1, true) then color = espGroups.ESPFruit.color
				elseif S.F.ESPEgg and string.find(name, "egg", 1, true) then color = espGroups.ESPEgg.color end
				-- bỏ vật thể con trùng tên với cha để không chồng ESP
				if color and object.Parent and contains(object.Parent.Name, object.Name) then color = nil end
				if color and root then
					local part = partOf(object)
					if part then
						local d = (root.Position - part.Position).Magnitude
						if d <= S.N.ESPDist then candidates[#candidates + 1] = { object = object, color = color, d = d } end
					end
				end
			end
		end
		table.sort(candidates, function(a, b) return a.d < b.d end)
		for i, item in ipairs(candidates) do
			if i > 40 then break end
			wanted[item.object] = item.color
		end
	end

	if S.F.ESPSea then
		for _, unit in ipairs(getUnits()) do
			for _, keyword in ipairs(SEA_KEYWORDS) do
				if contains(unit.name, keyword) then
					wanted[unit.model] = espGroups.ESPSea.color
					break
				end
			end
		end
	end

	if S.F.ESPPlayer then
		for _, player in ipairs(Players:GetPlayers()) do
			if player ~= P and player.Character then
				wanted[player.Character] = espGroups.ESPPlayer.color
			end
		end
	end

	for model, rec in pairs(espList) do
		if not wanted[model] or not model.Parent then
			pcall(function() rec.hl:Destroy() end)
			if rec.bb then pcall(function() rec.bb:Destroy() end) end
			espList[model] = nil
		end
	end
	local rootNow = getRoot()
	for model, color in pairs(wanted) do
		addEsp(model, color)
		local rec = espList[model]
		if rec and rec.label and rootNow then
			local part = partOf(model)
			if part then
				rec.label.Text = string.format("%s [%d]", model.Name, math.floor((rootNow.Position - part.Position).Magnitude))
			end
		end
	end
end

--==========================================================================
-- 7. CHIẾN ĐẤU
--==========================================================================

local function getCombatModule()
	if combat.tried then return combat.module end
	combat.tried = true
	local ok, module = pcall(function()
		local playerScripts = P:FindFirstChild("PlayerScripts")
		local framework = playerScripts and playerScripts:FindFirstChild("CombatFramework")
		if framework then return require(framework) end
		return nil
	end)
	if ok and module then
		combat.module = module
	end
	return combat.module
end

local function stopCameraShake()
	if combat.shakerStopped then return end
	combat.shakerStopped = true
	pcall(function()
		local util = RS:FindFirstChild("Util")
		local shaker = util and util:FindFirstChild("CameraShaker")
		if shaker then
			require(shaker):Stop()
		end
	end)
end

local function equipWeapon()
	local character = getChar()
	local hum = getHum()
	if not character or not hum then return nil end
	local keyword = S.weaponKeyword or ""
	local held = character:FindFirstChildWhichIsA("Tool")
	if held and (keyword == "" or contains(held.Name, keyword)) then
		return held
	end
	local backpack = P:FindFirstChild("Backpack") or P:FindFirstChildOfClass("Backpack")
	if not backpack then return held end
	local best = nil
	for _, item in ipairs(backpack:GetChildren()) do
		if item:IsA("Tool") then
			if keyword == "" or contains(item.Name, keyword) then
				best = item
				break
			end
		end
	end
	if best then
		pcall(function() hum:EquipTool(best) end)
		return best
	end
	return held
end

local function attackOnce()
	local character = getChar()
	if not character then return false end
	local tool = character:FindFirstChildWhichIsA("Tool")
	if not tool then
		tool = equipWeapon()
	end
	if not tool then return false end
	local ok = pcall(function() tool:Activate() end)
	return ok
end

--==========================================================================
-- 8. NHÂN VẬT: TỐC ĐỘ / NHẢY / BAY / NOCLIP / SÁNG / AFK
--==========================================================================

local movement = { walk = 16, jump = 50 }
local flyBody = nil
local noclipped = {}

local function saveLighting()
	if original.Lighting then return end
	original.Lighting = {
		Brightness = Lighting.Brightness,
		ClockTime = Lighting.ClockTime,
		FogEnd = Lighting.FogEnd,
		Ambient = Lighting.Ambient,
		OutdoorAmbient = Lighting.OutdoorAmbient,
		GlobalShadows = Lighting.GlobalShadows,
	}
end

local function applyBright()
	saveLighting()
	if S.F.Bright then
		pcall(function()
			Lighting.Brightness = 3
			Lighting.ClockTime = 12
			Lighting.FogEnd = 100000
			Lighting.Ambient = Color3.fromRGB(180, 180, 180)
			Lighting.OutdoorAmbient = Color3.fromRGB(180, 180, 180)
		end)
	elseif original.Lighting then
		pcall(function()
			Lighting.Brightness = original.Lighting.Brightness
			Lighting.ClockTime = original.Lighting.ClockTime
			Lighting.FogEnd = original.Lighting.FogEnd
			Lighting.Ambient = original.Lighting.Ambient
			Lighting.OutdoorAmbient = original.Lighting.OutdoorAmbient
		end)
	end
end

local function applyFpsBoost()
	saveLighting()
	if S.F.FpsBoost then
		pcall(function()
			Lighting.GlobalShadows = false
			Lighting.FogEnd = 400
			Lighting.FogStart = 200
		end)
	elseif original.Lighting then
		pcall(function()
			Lighting.GlobalShadows = original.Lighting.GlobalShadows
			Lighting.FogEnd = original.Lighting.FogEnd
		end)
	end
end

local function applyNoclip()
	local character = getChar()
	if not character then return end
	for _, part in ipairs(character:GetChildren()) do
		if part:IsA("BasePart") then
			if S.F.Noclip then
				if noclipped[part] == nil then noclipped[part] = part.CanCollide end
				part.CanCollide = false
			else
				if noclipped[part] ~= nil then
					part.CanCollide = noclipped[part]
					noclipped[part] = nil
				end
			end
		end
	end
	if not S.F.Noclip and next(noclipped) ~= nil then
		for part, value in pairs(noclipped) do
			pcall(function() part.CanCollide = value end)
		end
		noclipped = {}
	end
end

local function applyFly()
	local root = getRoot()
	local hum = getHum()
	if not root or not hum then return end
	if S.F.Fly then
		if not flyBody or flyBody.Parent ~= root then
			local ok, body = pcall(function()
				local bv = Instance.new("BodyVelocity")
				bv.Name = "ZakaFly"
				bv.MaxForce = Vector3.new(1e5, 1e5, 1e5)
				bv.P = 4000
				bv.Parent = root
				return bv
			end)
			if ok then flyBody = body end
		end
		if flyBody then
			if S.flyY == nil then S.flyY = root.Position.Y end
			local direction = hum.MoveDirection or Vector3.new(0, 0, 0)
			local vertical = (S.flyY - root.Position.Y) * 5
			vertical = math.clamp(vertical, -S.N.FlySpeed, S.N.FlySpeed)
			pcall(function()
				flyBody.Velocity = direction * S.N.FlySpeed + Vector3.new(0, vertical, 0)
			end)
		end
	else
		if flyBody then
			pcall(function() flyBody:Destroy() end)
			flyBody = nil
		end
		S.flyY = nil
	end
end

local function applyMovement()
	local hum = getHum()
	if not hum then return end
	if S.F.Speed then hum.WalkSpeed = S.N.Speed end
	if S.F.Jump then
		pcall(function()
			if hum.UseJumpPower then hum.JumpPower = S.N.Jump
			else hum.JumpHeight = S.N.Jump / 6 end
		end)
	end
end

-- chống đứng yên
pcall(function()
	if P and P.Idled then
		earlyConnections[#earlyConnections + 1] = P.Idled:Connect(function()
			if not S.F.AFK then return end
			if VirtualUser then
				pcall(function()
					VirtualUser:CaptureController()
					VirtualUser:ClickButton2(Vector2.new(0, 0))
				end)
			end
		end)
	end
end)

-- nhảy vô hạn
pcall(function()
	if UserInputService and UserInputService.JumpRequest then
		earlyConnections[#earlyConnections + 1] = UserInputService.JumpRequest:Connect(function()
			if not S.F.InfJump then return end
			local hum = getHum()
			if hum then
				pcall(function() hum:ChangeState(Enum.HumanoidStateType.Jumping) end)
			end
		end)
	end
end)

--==========================================================================
-- 9. QUEST
--==========================================================================

local function findNpc(entry)
	if not entry then return nil end
	local keyword = entry.npc or entry.name
	local root = getRoot()
	if not root then return nil end
	local best, bestScore, bestDistance = nil, -1, math.huge
	for _, object in ipairs(Workspace:GetDescendants()) do
		if object:IsA("Model") and contains(object.Name, keyword) and not isPlayerCharacter(object) then
			local isEnemy = false
			for _, unit in ipairs(getUnits()) do
				if unit.model == object then isEnemy = true break end
			end
			if not isEnemy then
				local part = partOf(object)
				if part then
					local score = 0
					if object:FindFirstChildOfClass("Humanoid") then score = score + 1 end
					if object:FindFirstChildWhichIsA("ProximityPrompt", true) then score = score + 2 end
					if object:FindFirstChildWhichIsA("ClickDetector", true) then score = score + 2 end
					local d = (root.Position - part.Position).Magnitude
					if score > bestScore or (score == bestScore and d < bestDistance) then
						best, bestScore, bestDistance = part, score, d
					end
				end
			end
		end
	end
	return best
end

local function goToNpc(entry)
	local part = findNpc(entry)
	if not part then
		log("Không tìm thấy NPC: " .. tostring(entry and (entry.npc or entry.name) or "?"), true)
		return false
	end
	gotoPoint(part.Position, 9)
	log("Đã tới NPC: " .. tostring(entry.name))
	return true
end

local function questFrameVisible()
	local ok, visible = pcall(function()
		local gui = P:FindFirstChild("PlayerGui")
		local main = gui and gui:FindFirstChild("Main")
		local quest = main and main:FindFirstChild("Quest")
		return quest ~= nil and quest.Visible
	end)
	return ok and visible == true
end

local function startQuest(entry)
	if not entry then return nil end
	S.selfInvoke = true
	local result = invoke("StartQuest", entry.id, entry.level)
	S.selfInvoke = false
	log(string.format("Nhận quest %s (id %s, số %s) -> %s", entry.name, entry.id, tostring(entry.level), tostring(result)))
	return result
end

local function clickNpcPrompts(entry)
	local part = findNpc(entry)
	if not part then return end
	local model = part.Parent
	if not model then return end
	pcall(function()
		for _, child in ipairs(model:GetDescendants()) do
			if child.ClassName == "ProximityPrompt" then
				child:InputHoldBegin()
				task.wait(0.2)
				child:InputHoldEnd()
			elseif child.ClassName == "ClickDetector" and fireclickdetector then
				fireclickdetector(child)
			end
		end
	end)
end

local function claimQuest(entry)
	-- Blox Fruits tự trả thưởng khi đủ quái; về NPC + bấm prompt để nhận lại
	if not entry then return end
	goToNpc(entry)
	clickNpcPrompts(entry)
	log("Đã về NPC " .. entry.name .. " (thưởng quest game tự trả khi đủ quái)")
end

-- học ID quest thật bằng cách hook remote (cài 1 lần, không đệ quy, áp vào quest đang chọn)
local function installQuestHook()
	if S.hookInstalled then
		log("Đã bật HỌC quest rồi - nhận quest bằng tay 1 lần")
		return true
	end
	local remote = commF()
	if not remote then log("Không thấy CommF_ để hook", true) return false end
	local hookFn = nil
	pcall(function() hookFn = (getgenv and getgenv().hookfunction) or hookfunction end)
	if type(hookFn) ~= "function" then
		log("Executor này không có hookfunction", true)
		return false
	end
	local original
	local okHook, err = pcall(function()
		original = hookFn(remote.InvokeServer, function(self, ...)
			local args = { ... }
			if not S.selfInvoke and args[1] == "StartQuest" and type(args[2]) == "string" then
				learnedQuests[#learnedQuests + 1] = { id = args[2], level = args[3] }
				local entry = currentQuest()
				if entry then
					entry.id = args[2]
					if type(args[3]) == "number" then entry.level = args[3] end
					if S.updateQuestLabel then S.updateQuestLabel() end
				end
				log("Học + áp ID quest: " .. tostring(args[2]) .. " (số " .. tostring(args[3]) .. ")")
			end
			return original(self, ...)
		end)
	end)
	if not okHook or type(original) ~= "function" then
		log("Hook lỗi: " .. tostring(err), true)
		return false
	end
	S.hookInstalled = true
	log("Đã bật HỌC quest - giờ nhận quest bằng tay 1 lần")
	return true
end

--==========================================================================
-- 10. AUTO FARM
--==========================================================================

local farm = {
	attackAt = 0,
	questState = "idle",
	questSeen = false,
	questAt = 0,
	lastTarget = nil,
}

local function engage(unit, height)
	if not unit then return nil end
	local root = getRoot()
	if not root then return nil end
	local hover = unit.root.Position + Vector3.new(0, height or S.N.Height, 0)
	local d = (root.Position - hover).Magnitude
	if d > 10 then
		teleportTo(hover, unit.root.Position)
		return unit
	end
	-- giữ vị trí trên đầu quái và quay mặt về quái khi đánh
	teleportTo(hover, unit.root.Position)
	if (now() - farm.attackAt) >= S.N.AttackDelay then
		farm.attackAt = now()
		equipWeapon()
		attackOnce()
	end
	return unit
end

local function stepFarmNearest()
	local target = nearestUnit(nil, S.N.Range)
	if not target then
		if farm.lastTarget then
			log("Hết quái trong tầm quét")
			farm.lastTarget = nil
		end
		return
	end
	if farm.lastTarget ~= target.name then
		farm.lastTarget = target.name
		log("Farm: " .. target.name)
	end
	engage(target)
end

local function stepBossFarm()
	local bossName = S.bossName
	local target = bossName and nearestUnit(bossName, S.N.Range)
	if not target then
		target = nearestUnit("boss", S.N.Range)
	end
	if not target then
		for _, name in ipairs(BOSSES[S.quest.sea] or {}) do
			target = nearestUnit(name, S.N.Range)
			if target then break end
		end
	end
	if not target then
		if farm.lastTarget then
			log("Không thấy boss trong tầm - chờ hồi sinh")
			farm.lastTarget = nil
		end
		return
	end
	if farm.lastTarget ~= target.name then
		farm.lastTarget = target.name
		log("Boss farm: " .. target.name)
	end
	engage(target, S.N.Height + 2)
end

local function stepSeaHunt()
	local target = nil
	for _, keyword in ipairs(SEA_KEYWORDS) do
		target = nearestUnit(keyword, S.N.Range)
		if target then break end
	end
	if not target then
		if farm.lastTarget then
			log("Không thấy sinh vật biển trong tầm")
			farm.lastTarget = nil
		end
		return
	end
	if farm.lastTarget ~= target.name then
		farm.lastTarget = target.name
		log("Săn biển: " .. target.name)
	end
	engage(target, S.N.Height + 4)
end

local function stepLoot(keyword, label)
	local object, _, part = nearestLoot(keyword, S.N.Range)
	if not part then return end
	local root = getRoot()
	if not root then return end
	local d = (root.Position - part.Position).Magnitude
	if d > 8 then
		teleportTo(part.Position + Vector3.new(0, S.N.Height, 0))
	elseif (now() - farm.attackAt) >= 0.4 then
		farm.attackAt = now()
		attackOnce()
	end
end

local function stepQuestLoop()
	local entry = currentQuest()
	if not entry or S.questBusy then return end
	local t = now()
	if farm.questState == "idle" or farm.questState == "accept" then
		S.questBusy = true
		task.spawn(function()
			goToNpc(entry)
			startQuest(entry)
			task.wait(1.2)
			farm.questSeen = questFrameVisible()
			if not farm.questSeen then clickNpcPrompts(entry) task.wait(0.8) farm.questSeen = questFrameVisible() end
			farm.questState = "farm"
			farm.questAt = now()
			log(farm.questSeen and ("Đang làm quest " .. entry.name) or ("Chưa thấy khung quest " .. entry.name .. " - vẫn farm đúng quái, thử nhận lại sau"))
			S.questBusy = false
		end)
		return
	end
	-- farm: chỉ đánh đúng quái của quest, không đánh quái bất kỳ
	local target = nearestUnit(entry.mob, math.max(S.N.Range, 800))
	if target then engage(target) end
	local elapsed = t - farm.questAt
	if farm.questSeen and elapsed > 10 and not questFrameVisible() then
		log("Khung quest đã mất (xong quest) - nhận lại " .. entry.name)
		farm.questState = "accept"
	elseif not farm.questSeen and elapsed > 20 then
		farm.questState = "accept"
	elseif elapsed >= S.N.QuestFarmTime then
		log("Quest quá lâu - về NPC nhận lại " .. entry.name .. " (không tự nhảy quest)")
		farm.questState = "accept"
	end
end

local function stepFarm()
	if getHum() and getHum().Health <= 0 then return end
	-- một chế độ farm tại một thời điểm, theo thứ tự ưu tiên
	if S.F.QuestLoop then stepQuestLoop()
	elseif S.F.Farm then stepFarmNearest()
	elseif S.F.BossFarm then stepBossFarm()
	elseif S.F.SeaHunt then stepSeaHunt()
	elseif S.F.Chest then stepLoot("chest", "rương")
	elseif S.F.Fruit then stepLoot("fruit", "trái")
	elseif S.F.Egg then stepLoot("egg", "trứng")
	elseif S.F.Drop then stepLoot("drops", "đồ rơi") end
end

--==========================================================================
-- 11. TIẾN TRÌNH: HAKI / TRÁI / VŨ KHÍ
--==========================================================================

local function learnHaki(kind)
	local result = invoke("BuyHaki", kind)
	log(string.format("Mua %s -> %s", kind, tostring(result)))
	return result
end

local function buyRandomFruit()
	local result = invoke("Cousin", "Buy")
	log("Mua trái random (Cousin) -> " .. tostring(result))
	return result
end

local function storeFruits()
	local backpack = P:FindFirstChild("Backpack") or P:FindFirstChildOfClass("Backpack")
	if not backpack then
		log("Không thấy Backpack", true)
		return
	end
	local count = 0
	for _, item in ipairs(backpack:GetChildren()) do
		if item:IsA("Tool") and (contains(item.Name, "fruit")) then
			local result = invoke("StoreFruit", item.Name)
			log("Cất " .. item.Name .. " -> " .. tostring(result))
			count = count + 1
		end
	end
	if count == 0 then
		log("Không có trái nào trong balo")
	end
end

local function equipFruit()
	local backpack = P:FindFirstChild("Backpack") or P:FindFirstChildOfClass("Backpack")
	local hum = getHum()
	if not backpack or not hum then return end
	for _, item in ipairs(backpack:GetChildren()) do
		if item:IsA("Tool") and (contains(item.Name, "fruit")) then
			pcall(function() hum:EquipTool(item) end)
			log("Đã trang bị: " .. item.Name)
			return
		end
	end
	log("Không thấy trái trong balo", true)
end

local function tryAwaken()
	local attempts = {
		{ "AwakenFruit" },
		{ "AwakenFruit", "" },
		{ "BlackbeardReward", "AwakenFruit", "1" },
	}
	for _, args in ipairs(attempts) do
		local result = invoke(table.unpack(args))
		if result ~= nil then
			log("Thức tỉnh thử " .. args[1] .. " -> " .. tostring(result))
		end
	end
end

--==========================================================================
-- 12. DỊCH CHUYỂN / TIỆN ÍCH
--==========================================================================

local function teleportByKeyword(keyword)
	if keyword == nil or keyword == "" then
		log("Gõ tên trước đã", true)
		return false
	end
	local root = getRoot()
	if not root then return false end
	local best, bestDistance, bestPart = nil, math.huge, nil
	for _, object in ipairs(Workspace:GetDescendants()) do
		if (object:IsA("Model") or object:IsA("BasePart")) and contains(object.Name, keyword) then
			local part = partOf(object)
			if part then
				local d = (root.Position - part.Position).Magnitude
				if d < bestDistance then
					best, bestDistance, bestPart = object, d, part
				end
			end
		end
	end
	if not bestPart then
		log("Không thấy gì tên chứa: " .. keyword, true)
		return false
	end
	teleportTo(bestPart.Position + Vector3.new(0, 5, 0))
	log("Bay tới: " .. best.Name)
	return true
end

local function serverHop()
	if not TeleportService then
		log("Máy này không cho đổi server", true)
		return
	end
	local ok, err = pcall(function()
		local success, response = pcall(function()
			return game:HttpGet("https://games.roblox.com/v1/games/" .. tostring(game.PlaceId) .. "/servers/Public?sortOrder=Asc&limit=100")
		end)
		if not success or not response then
			error("Không lấy được danh sách server")
		end
		local data = HttpService:JSONDecode(response)
		local list = data and data.data or {}
		for _, server in ipairs(list) do
			if server.id and server.id ~= game.JobId and server.playing < server.maxPlayers then
				TeleportService:TeleportToPlaceInstance(game.PlaceId, server.id, P)
				return
			end
		end
		error("Không tìm được server trống")
	end)
	if not ok then
		log("Đổi server lỗi: " .. tostring(err), true)
	end
end

local function rejoin()
	if not TeleportService then
		log("Máy này không cho rejoin", true)
		return
	end
	pcall(function()
		TeleportService:Teleport(game.PlaceId, P)
	end)
end

--==========================================================================
-- 13. NÚT QUÉT GAME
--==========================================================================

local function scanRemotes()
	local remotes = remoteFolder()
	if not remotes then
		log("Không thấy folder Remotes", true)
		return
	end
	local names = {}
	for _, child in ipairs(remotes:GetChildren()) do
		names[#names + 1] = child.Name
	end
	log("Remote (" .. #names .. "): " .. table.concat(names, ", "))
end

local function scanUnits()
	local list = scanUnitsNow()
	if #list == 0 then
		log("Không thấy quái/boss nào (đang ở ngoài vùng farm?)", true)
		return
	end
	local parts = {}
	for i = 1, math.min(#list, 25) do
		parts[#parts + 1] = list[i].name
	end
	log("Đơn vị (" .. #list .. "): " .. table.concat(parts, " | "))
end

local function scanNearby()
	local root = getRoot()
	if not root then return end
	local counter = {}
	for _, object in ipairs(Workspace:GetDescendants()) do
		local part = nil
		if object:IsA("Model") then
			part = partOf(object)
		elseif object:IsA("BasePart") then
			part = object
		end
		if part then
			local d = (root.Position - part.Position).Magnitude
			if d <= 400 then
				local name = object.Name
				counter[name] = (counter[name] or 0) + 1
			end
		end
	end
	local keys = {}
	for name in pairs(counter) do
		keys[#keys + 1] = name
	end
	table.sort(keys)
	log("Gần đây (" .. #keys .. " tên): " .. table.concat(keys, ", ", 1, math.min(#keys, 30)))
end

local function scanLootNow()
	local found = {}
	for _, keyword in ipairs({ "chest", "fruit", "egg" }) do
		local object, d = nearestLoot(keyword, 99999)
		if object then
			found[#found + 1] = string.format("%s (%.0f stud)", object.Name, d)
		end
	end
	if #found == 0 then
		log("Không thấy rương/trái/trứng nào trong map")
	else
		log("Đồ rơi: " .. table.concat(found, " | "))
	end
end


--==========================================================================
-- 13.5 MỞ RỘNG: AIMBOT / PARRY / MASTERY / SNIPER
--==========================================================================

local extra = { kenAt = 0, busoAt = 0, storeAt = 0, aimAt = 0, infoAt = 0 }
local refreshToggles

local function lookAt(part)
	local camera = Workspace.CurrentCamera
	if not camera or not part then return end
	pcall(function()
		camera.CFrame = CFrame.new(camera.CFrame.Position, part.Position)
	end)
end

local function aimbotTick()
	local keyword = (S.aimKeyword ~= nil and S.aimKeyword ~= "") and S.aimKeyword or nil
	local target = nearestUnit(keyword, S.N.AimRange, true)
	if not target then return end
	lookAt(target.root)
	if S.F.AimbotShoot and (now() - extra.aimAt) >= S.N.AttackDelay then
		extra.aimAt = now()
		attackOnce()
	end
end

local function kenTick()
	if now() < S.kenActiveUntil then return end
	if not nearestUnit(nil, S.N.KenRange) then return end
	S.kenActiveUntil = now() + 6
	invoke("Ken")
end

local function busoTick()
	if S.busoDone then return end
	S.busoDone = true
	invoke("Buso")
end

local function masteryTick()
	if not nearestUnit(nil, S.N.AuraRange) then return end
	if (now() - farm.attackAt) >= S.N.AttackDelay then
		farm.attackAt = now()
		attackOnce()
	end
end

local function sniperTick(keyword)
	local object, d, part = nearestLoot(keyword, 999999)
	if not part then return end
	if d > 8 then
		teleportTo(part.Position + Vector3.new(0, S.N.Height, 0))
	end
end

local function autoStoreTick()
	if (now() - extra.storeAt) < 25 then return end
	extra.storeAt = now()
	local backpack = P:FindFirstChild("Backpack") or P:FindFirstChildOfClass("Backpack")
	if not backpack then return end
	for _, item in ipairs(backpack:GetChildren()) do
		if item:IsA("Tool") and (contains(item.Name, "fruit")) then
			local result = invoke("StoreFruit", item.Name)
			log("Auto cất " .. item.Name .. " -> " .. tostring(result))
		end
	end
end

local function cycleBoss()
	local list = BOSSES[S.quest.sea] or {}
	if #list == 0 then return end
	S.bossIndex = ((S.bossIndex or 0) % #list) + 1
	S.bossName = list[S.bossIndex]
	log("Boss chọn: " .. S.bossName)
end

local function eliteHunter()
	S.quest.sea = 3
	teleportByKeyword("Elite Hunter")
	S.bossName = "Elite Pirate"
	S.F.BossFarm = true
	refreshToggles()
	log("Auto Elite Hunter: đã tới NPC Elite Hunter, bật farm Elite Pirate (bấm nhận quest tay nếu game bắt)")
end

local function saberFarm()
	S.bossName = "Saber Expert"
	S.F.BossFarm = true
	refreshToggles()
	log("Farm Saber Expert: bật farm boss - Saber rơi ra phải bấm nhặt tay")
end

local function enableAntiKick()
	local hookFn = nil
	local ok, fn = pcall(function() return getgenv and getgenv().hookfunction end)
	if ok and type(fn) == "function" then hookFn = fn end
	if not hookFn then
		local ok2, fn2 = pcall(function() return hookfunction end)
		if ok2 and type(fn2) == "function" then hookFn = fn2 end
	end
	if not hookFn then
		log("Executor này không có hookfunction - không bật được anti-kick", true)
		return
	end
	local okHook, err = pcall(function()
		hookFn(P.Kick, function() end)
	end)
	if okHook then
		log("Đã bật anti-kick")
	else
		log("Anti-kick lỗi: " .. tostring(err), true)
	end
end

local function infoText()
	local root = getRoot()
	local coords = "?"
	if root then
		coords = string.format("%.0f, %.0f, %.0f", root.Position.X, root.Position.Y, root.Position.Z)
	end
	local enemies = 0
	for _, unit in ipairs(getUnits()) do
		if not isPlayerCharacter(unit.model) then
			enemies = enemies + 1
		end
	end
	local minutes = math.floor((now() - S.startedAt) / 60)
	return string.format("Toạ độ %s  ·  %d quái  ·  %d phút", coords, enemies, minutes)
end


local function stepPvp()
	local target = nearestUnit(nil, S.N.Range, true)
	if not target then return end
	if isPlayerCharacter(target.model) then
		engage(target)
	end
end

local chatState = { at = 0 }

local function chatSpamTick()
	if S.chatMessage == nil or S.chatMessage == "" then return end
	if (now() - chatState.at) < 3 then return end
	chatState.at = now()
	pcall(function()
		local events = RS:FindFirstChild("DefaultChatSystemChatEvents")
		local remote = events and events:FindFirstChild("SayMessageRequest")
		if remote then
			remote:FireServer(S.chatMessage, "All")
		end
	end)
end

local function teleportRaid(name)
	if teleportByKeyword(name) then
		log("Đã tới " .. name .. " - bấm nhận raid tay 1 lần nếu game bắt")
	end
end

-- Route runner (từ v6.1): đi lần lượt các điểm đã lưu
local function runRoute()
	if #S.route == 0 then log("Route trống - thêm điểm trước", true) return end
	task.spawn(function()
		repeat
			for i, point in ipairs(S.route) do
				if not S.F.Route or not S.alive then break end
				log(string.format("Route %d/%d", i, #S.route))
				gotoPoint(point, 8)
				task.wait(1)
			end
		until not S.F.RouteLoop or not S.F.Route or not S.alive
		if S.F.Route then S.F.Route = false refreshToggles() end
		log("Route xong")
	end)
end

--==========================================================================
-- 14. GIAO DIỆN
--==========================================================================

local function guiParent()
	local fn = nil
	local ok, gethuiFn = pcall(function() return gethui end)
	if ok and type(gethuiFn) == "function" then fn = gethuiFn end
	if not fn then
		local ok2, envGet = pcall(function() return getgenv and getgenv().gethui end)
		if ok2 and type(envGet) == "function" then fn = envGet end
	end
	if fn then
		local ok3, result = pcall(fn)
		if ok3 and result then return result end
	end
	if CoreGui then return CoreGui end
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
	return corner
end

local screen = create("ScreenGui", {
	Name = "ZakaHubV6",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 9999,
}, guiParent())
gui.screen = screen

local root = create("Frame", {
	Name = "Root",
	Size = UDim2.new(0, 310, 0, 470),
	Position = UDim2.new(0, 12, 0, 70),
	BackgroundColor3 = Color3.fromRGB(18, 18, 24),
	BorderSizePixel = 0,
}, screen)
round(root, 14)
gui.root = root

local uiScale = create("UIScale", { Scale = 1 }, root)

local titleBar = create("Frame", {
	Name = "Title",
	Size = UDim2.new(1, 0, 0, 42),
	BackgroundColor3 = Color3.fromRGB(28, 28, 38),
	BorderSizePixel = 0,
}, root)
round(titleBar, 14)

create("TextLabel", {
	Size = UDim2.new(1, -96, 1, 0),
	Position = UDim2.new(0, 12, 0, 0),
	BackgroundTransparency = 1,
	Text = "ZakaHub v6.2",
	TextColor3 = Color3.fromRGB(240, 240, 255),
	TextXAlignment = Enum.TextXAlignment.Left,
	Font = Enum.Font.GothamBold,
	TextSize = 15,
}, titleBar)

local minimizeButton = create("TextButton", {
	Size = UDim2.new(0, 30, 0, 30),
	Position = UDim2.new(1, -70, 0, 6),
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
	Position = UDim2.new(1, -36, 0, 6),
	BackgroundColor3 = Color3.fromRGB(120, 35, 45),
	Text = "x",
	TextColor3 = Color3.fromRGB(255, 235, 235),
	Font = Enum.Font.GothamBold,
	TextSize = 16,
	BorderSizePixel = 0,
}, titleBar)
round(closeButton, 8)

local searchBox = create("TextBox", {
	Size = UDim2.new(1, -16, 0, 28),
	Position = UDim2.new(0, 8, 0, 48),
	BackgroundColor3 = Color3.fromRGB(26, 26, 34),
	PlaceholderText = "tìm tính năng...",
	Text = "",
	TextColor3 = Color3.fromRGB(230, 230, 240),
	PlaceholderColor3 = Color3.fromRGB(120, 120, 140),
	Font = Enum.Font.Gotham,
	TextSize = 12,
	ClearTextOnFocus = false,
	BorderSizePixel = 0,
}, root)
round(searchBox, 8)

local scroll = create("ScrollingFrame", {
	Name = "Body",
	Size = UDim2.new(1, -16, 1, -116),
	Position = UDim2.new(0, 8, 0, 82),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	ScrollBarThickness = 4,
	CanvasSize = UDim2.new(0, 0, 0, 0),
	ScrollBarImageColor3 = Color3.fromRGB(90, 90, 120),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
}, root)

create("UIListLayout", {
	Padding = UDim.new(0, 5),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, scroll)

local statusBar = create("TextButton", {
	Name = "Status",
	Size = UDim2.new(1, -16, 0, 26),
	Position = UDim2.new(0, 8, 1, -32),
	BackgroundColor3 = Color3.fromRGB(26, 26, 34),
	Text = "Nhật ký · 0 lỗi · chạm để xem",
	TextColor3 = Color3.fromRGB(170, 170, 200),
	Font = Enum.Font.Gotham,
	TextSize = 12,
	BorderSizePixel = 0,
}, root)
round(statusBar, 8)
gui.statusLabel = statusBar

local logPanel = create("ScrollingFrame", {
	Name = "Log",
	Size = UDim2.new(1, -16, 0, 160),
	Position = UDim2.new(0, 8, 1, -198),
	BackgroundColor3 = Color3.fromRGB(12, 12, 18),
	BorderSizePixel = 0,
	Visible = false,
	ScrollBarThickness = 4,
	CanvasSize = UDim2.new(0, 0, 0, 0),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
}, root)
round(logPanel, 10)
gui.logPanel = logPanel

gui.logText = create("TextLabel", {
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

local reopen = create("TextButton", {
	Name = "Reopen",
	Size = UDim2.new(0, 52, 0, 52),
	Position = UDim2.new(0, 12, 0, 70),
	BackgroundColor3 = Color3.fromRGB(60, 90, 220),
	Text = "ZK",
	TextColor3 = Color3.fromRGB(255, 255, 255),
	Font = Enum.Font.GothamBold,
	TextSize = 18,
	Visible = false,
	BorderSizePixel = 0,
}, screen)
round(reopen, 26)

--==========================================================================
-- 15. WIDGET
--==========================================================================

local order = 0
local function nextOrder()
	order = order + 1
	return order
end

local toggles = {}
local searchables = {}

refreshToggles = function()
	for key, button in pairs(toggles) do
		local label = button:GetAttribute("Label") or ""
		if S.F[key] then
			button.Text = label .. "   ·  BẬT"
			button.BackgroundColor3 = Color3.fromRGB(32, 105, 68)
			button.TextColor3 = Color3.fromRGB(215, 255, 230)
		else
			button.Text = label .. "   ·  TẮT"
			button.BackgroundColor3 = Color3.fromRGB(36, 36, 48)
			button.TextColor3 = Color3.fromRGB(200, 200, 215)
		end
	end
end
S.updateToggles = refreshToggles

local FARM_KEYS = { Farm = true, BossFarm = true, SeaHunt = true, Chest = true, Fruit = true,
	Egg = true, Drop = true, QuestLoop = true, ChestSnipe = true, FruitSnipe = true, PVP = true, Route = true }
local function setFlag(key, value)
	S.F[key] = value and true or false
	if S.F[key] and FARM_KEYS[key] then
		for other in pairs(FARM_KEYS) do
			if other ~= key then S.F[other] = false end
		end
		if key ~= "QuestLoop" then farm.questState = "idle" end
	end
	if key == "QuestLoop" and not S.F[key] then farm.questState = "idle" end
	if key == "Route" and S.F[key] then runRoute() end
	if key == "AutoBuso" and not S.F[key] then S.busoDone = false end
	if not S.F[key] and (key == "Speed" or key == "Jump") then
		local hum = getHum()
		if hum then
			pcall(function()
				if key == "Speed" then hum.WalkSpeed = movement.walk end
				if key == "Jump" then
					if hum.UseJumpPower then hum.JumpPower = movement.jump else hum.JumpHeight = movement.jump / 6 end
				end
			end)
		end
	end
	refreshToggles()
	local handler = S.onFlagChange and S.onFlagChange[key]
	if handler then pcall(handler, S.F[key]) end
end

local function addSection(text)
	local label = create("TextLabel", {
		Size = UDim2.new(1, 0, 0, 26),
		BackgroundColor3 = Color3.fromRGB(30, 30, 42),
		Text = text,
		TextColor3 = Color3.fromRGB(150, 190, 255),
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextXAlignment = Enum.TextXAlignment.Left,
		BorderSizePixel = 0,
		LayoutOrder = nextOrder(),
	}, scroll)
	round(label, 8)
	create("Frame", {
		Size = UDim2.new(0, 3, 1, -10),
		Position = UDim2.new(0, 6, 0, 5),
		BackgroundColor3 = Color3.fromRGB(60, 120, 255),
		BorderSizePixel = 0,
	}, label)
	return label
end

local function addButton(text, callback)
	local button = create("TextButton", {
		Size = UDim2.new(1, 0, 0, 30),
		BackgroundColor3 = Color3.fromRGB(40, 40, 54),
		Text = text,
		TextColor3 = Color3.fromRGB(225, 225, 240),
		Font = Enum.Font.Gotham,
		TextSize = 12,
		BorderSizePixel = 0,
		LayoutOrder = nextOrder(),
	}, scroll)
	round(button, 8)
	button.Activated:Connect(function()
		local ok, err = pcall(callback)
		if not ok then
			log("Lỗi nút [" .. text .. "]: " .. tostring(err), true)
		end
	end)
	searchables[#searchables + 1] = { object = button, label = lower(text) }
	return button
end

local function addToggle(label, key, onChange)
	local button = create("TextButton", {
		Size = UDim2.new(1, 0, 0, 30),
		BackgroundColor3 = Color3.fromRGB(36, 36, 48),
		Text = label .. "   ·  TẮT",
		TextColor3 = Color3.fromRGB(200, 200, 215),
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextWrapped = true,
		BorderSizePixel = 0,
		LayoutOrder = nextOrder(),
	}, scroll)
	round(button, 8)
	button:SetAttribute("Label", label)
	toggles[key] = button
	searchables[#searchables + 1] = { object = button, label = lower(label) }
	if onChange then
		S.onFlagChange = S.onFlagChange or {}
		S.onFlagChange[key] = onChange
	end
	button.Activated:Connect(function()
		setFlag(key, not S.F[key])
	end)
	return button
end

local function addNumber(label, key, minValue, maxValue)
	local row = create("Frame", {
		Size = UDim2.new(1, 0, 0, 30),
		BackgroundColor3 = Color3.fromRGB(34, 34, 46),
		BorderSizePixel = 0,
		LayoutOrder = nextOrder(),
	}, scroll)
	round(row, 8)

	create("TextLabel", {
		Size = UDim2.new(0.62, -6, 1, 0),
		Position = UDim2.new(0, 8, 0, 0),
		BackgroundTransparency = 1,
		Text = label,
		TextColor3 = Color3.fromRGB(205, 205, 220),
		Font = Enum.Font.Gotham,
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, row)

	local box = create("TextBox", {
		Size = UDim2.new(0.34, -8, 0, 22),
		Position = UDim2.new(0.64, 0, 0, 4),
		BackgroundColor3 = Color3.fromRGB(20, 20, 28),
		Text = tostring(S.N[key]),
		TextColor3 = Color3.fromRGB(240, 240, 255),
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		ClearTextOnFocus = false,
		BorderSizePixel = 0,
	}, row)
	round(box, 6)

	local function commit()
		local value = tonumber(box.Text)
		if not value then value = S.N[key] end
		value = math.clamp(value, minValue, maxValue)
		S.N[key] = value
		box.Text = tostring(value)
	end
	box.FocusLost:Connect(commit)
	box.Activated:Connect(commit)
	searchables[#searchables + 1] = { object = row, label = lower(label) }
	return row
end

local function addInput(label, placeholder, callback)
	local row = create("Frame", {
		Size = UDim2.new(1, 0, 0, 30),
		BackgroundColor3 = Color3.fromRGB(34, 34, 46),
		BorderSizePixel = 0,
		LayoutOrder = nextOrder(),
	}, scroll)
	round(row, 8)

	local box = create("TextBox", {
		Size = UDim2.new(0.58, -8, 0, 22),
		Position = UDim2.new(0, 8, 0, 4),
		BackgroundColor3 = Color3.fromRGB(20, 20, 28),
		PlaceholderText = placeholder,
		Text = "",
		TextColor3 = Color3.fromRGB(240, 240, 255),
		PlaceholderColor3 = Color3.fromRGB(120, 120, 140),
		Font = Enum.Font.Gotham,
		TextSize = 11,
		ClearTextOnFocus = false,
		BorderSizePixel = 0,
	}, row)
	round(box, 6)

	local button = create("TextButton", {
		Size = UDim2.new(0.40, -8, 0, 22),
		Position = UDim2.new(0.60, 0, 0, 4),
		BackgroundColor3 = Color3.fromRGB(60, 90, 220),
		Text = label,
		TextColor3 = Color3.fromRGB(255, 255, 255),
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		BorderSizePixel = 0,
	}, row)
	round(button, 6)

	button.Activated:Connect(function()
		local ok, err = pcall(callback, box.Text)
		if not ok then
			log("Lỗi [" .. label .. "]: " .. tostring(err), true)
		end
	end)
	searchables[#searchables + 1] = { object = row, label = lower(label) .. " " .. lower(placeholder) }
	return box
end

local function applySearch(text)
	local keyword = lower(text or "")
	for _, item in ipairs(searchables) do
		local visible = (keyword == "") or contains(item.label, keyword)
		pcall(function() item.object.Visible = visible end)
	end
end

searchBox:GetPropertyChangedSignal("Text"):Connect(function()
	applySearch(searchBox.Text)
end)

--==========================================================================
-- 16. CÁC NÚT
--==========================================================================

addSection("1. Nhân vật / di chuyển")
addToggle("Tốc độ chạy", "Speed")
addNumber("Tốc độ (16-300)", "Speed", 16, 300)
addToggle("Sức nhảy", "Jump")
addNumber("Nhảy (50-500)", "Jump", 50, 500)
addToggle("Bay (giữ độ cao, joystick để bay)", "Fly")
addNumber("Tốc độ bay", "FlySpeed", 10, 300)
addButton("Bay lên 20 stud", function()
	local root = getRoot()
	if root then
		S.flyY = (S.flyY or root.Position.Y) + 20
		log("Bay lên: " .. string.format("%.0f", S.flyY))
	end
end)
addButton("Bay xuống 20 stud", function()
	local root = getRoot()
	if root then
		S.flyY = (S.flyY or root.Position.Y) - 20
		log("Bay xuống: " .. string.format("%.0f", S.flyY))
	end
end)
addToggle("Nhảy vô hạn", "InfJump")
addToggle("Xuyên vật thể (noclip)", "Noclip", applyNoclip)
addToggle("Làm sáng cảnh (full bright)", "Bright", applyBright)
addToggle("Chống đứng yên (anti AFK)", "AFK")
addToggle("Tăng FPS (giảm đồ hoạ)", "FpsBoost", applyFpsBoost)
addButton("Lưu vị trí hiện tại", function()
	local root = getRoot()
	if not root then return log("Chưa có nhân vật", true) end
	S.saved = root.Position
	log(string.format("Đã lưu: %.0f, %.0f, %.0f", S.saved.X, S.saved.Y, S.saved.Z))
end)
addButton("Quay về vị trí đã lưu", function()
	if not S.saved then return log("Chưa lưu vị trí nào", true) end
	teleportTo(S.saved)
	log("Đã quay về vị trí đã lưu")
end)
addInput("Bay tới", "tên đảo / NPC / vật thể", function(text)
	teleportByKeyword(text)
end)
addInput("Tới toạ độ", "x,y,z  (vd: 100,20,-50)", function(text)
	local x, y, z = string.match(text or "", "([%-%d%.]+)%s*,%s*([%-%d%.]+)%s*,%s*([%-%d%.]+)")
	if not x then return log("Gõ đúng dạng x,y,z", true) end
	teleportTo(Vector3.new(tonumber(x), tonumber(y), tonumber(z)))
	log("Đã bay tới " .. text)
end)

addSection("2. ESP (nhìn xuyên tường)")
addToggle("ESP quái", "ESPEnemy")
addToggle("ESP boss", "ESPBoss")
addToggle("ESP trái", "ESPFruit")
addToggle("ESP rương", "ESPChest")
addToggle("ESP trứng", "ESPEgg")
addToggle("ESP sinh vật biển", "ESPSea")
addToggle("ESP người chơi", "ESPPlayer")
addButton("Xoá ESP + tắt hết nút ESP", function()
	for _, key in ipairs({ "ESPEnemy", "ESPBoss", "ESPFruit", "ESPChest", "ESPEgg", "ESPSea", "ESPPlayer" }) do
		S.F[key] = false
	end
	refreshToggles()
	clearEsp()
	log("Đã xoá ESP")
end)

addSection("3. Chiến đấu")
addToggle("Đánh liên tục (auto attack)", "Attack")
addToggle("Fast attack (giảm hồi chiêu đánh)", "FastAttack")
addToggle("Đánh mọi thứ quanh mình (kill aura)", "Aura")
addNumber("Bán kính aura", "AuraRange", 5, 120)
addToggle("Tự trang bị vũ khí", "AutoEquip")
addInput("Đặt vũ khí", "từ khoá tên (Sword, Melee...)", function(text)
	S.weaponKeyword = text
	log("Vũ khí ưu tiên: " .. (text == "" and "cái nào cũng được" or text))
end)
addNumber("Tốc độ đánh (giây)", "AttackDelay", 0.05, 2)

addSection("4. Auto farm")
addToggle("Farm quái gần nhất", "Farm")
addToggle("Farm boss", "BossFarm")
addToggle("Săn sự kiện biển", "SeaHunt")
addToggle("Tự bay tới rương", "Chest")
addToggle("Tự bay tới trái", "Fruit")
addToggle("Tự bay tới trứng", "Egg")
addToggle("Tự bay tới đồ rơi", "Drop")
addInput("Đặt boss", "tên boss (vd: Greybeard)", function(text)
	S.bossName = text
	log("Boss ưu tiên: " .. (text == "" and "tự dò" or text))
end)
addNumber("Tầm quét (stud)", "Range", 50, 3000)
addNumber("Độ cao khi bay", "Height", 0, 30)
addButton("Dừng toàn bộ farm", function()
	for _, key in ipairs({ "Farm", "BossFarm", "SeaHunt", "Chest", "Fruit", "Egg", "Drop", "QuestLoop" }) do
		S.F[key] = false
	end
	farm.questState = "idle"
	refreshToggles()
	log("Đã dừng farm")
end)

addSection("5. Nhiệm vụ (quest)")
local questLabel = create("TextLabel", {
	Size = UDim2.new(1, 0, 0, 30),
	BackgroundColor3 = Color3.fromRGB(30, 30, 42),
	Text = "",
	TextColor3 = Color3.fromRGB(220, 230, 255),
	Font = Enum.Font.GothamBold,
	TextSize = 11,
	BorderSizePixel = 0,
	LayoutOrder = nextOrder(),
	TextWrapped = true,
}, scroll)
round(questLabel, 8)

S.updateQuestLabel = function()
	local entry = currentQuest()
	if not entry then
		questLabel.Text = "Sea " .. S.quest.sea .. " · chưa chọn quest"
		return
	end
	questLabel.Text = string.format("Sea %d · %s (id %s, lv %s)", S.quest.sea, entry.name, tostring(entry.id), tostring(entry.level))
end

addButton("Đổi Sea (1 → 2 → 3)", function()
	S.quest.sea = (S.quest.sea % 3) + 1
	S.quest.index = 1
	S.quest.entry = questsForSea(S.quest.sea)[1]
	S.updateQuestLabel()
	log("Chọn Sea " .. S.quest.sea)
end)
addButton("Quest tiếp theo trong Sea", function()
	local list = questsForSea(S.quest.sea)
	if #list == 0 then return end
	S.quest.index = (S.quest.index % #list) + 1
	S.quest.entry = list[S.quest.index]
	S.updateQuestLabel()
	log("Quest: " .. S.quest.entry.name)
end)
addButton("Tới NPC quest", function()
	goToNpc(currentQuest())
end)
addButton("Nhận quest ngay", function()
	startQuest(currentQuest())
end)
addButton("Trả quest ngay (claim)", function()
	claimQuest(currentQuest())
end)
addToggle("AUTO FARM LEVEL (nhận → farm → trả → quest kế)", "QuestLoop")
addNumber("Timeout nhận lại quest (giây)", "QuestFarmTime", 60, 600)
addButton("HỌC quest ID (bật rồi nhận quest tay 1 lần)", function()
	installQuestHook()
end)
addButton("Danh sách quest đã học", function()
	if #learnedQuests == 0 then
		return log("Chưa học được quest nào")
	end
	local parts = {}
	for _, item in ipairs(learnedQuests) do
		parts[#parts + 1] = string.format("%s (lv %s)", tostring(item.id), tostring(item.level))
	end
	log("Đã học (" .. #learnedQuests .. "): " .. table.concat(parts, ", "))
end)

addSection("6. Mua / nâng cấp")
addButton("Mua Geppo (nhảy trên không)", function() learnHaki("Geppo") end)
addButton("Mua Buso (haki vũ trang)", function() learnHaki("Buso") end)
addButton("Mua Soru (chạy nhanh)", function() learnHaki("Soru") end)
addButton("Mua Ken (haki quan sát)", function() learnHaki("Ken") end)
addButton("Học Superhuman", function()
	local result = invoke("BuySuperhuman")
	log("Superhuman -> " .. tostring(result))
end)
addButton("Mua trái random (100k beli)", buyRandomFruit)
addButton("Cất trái vào kho", storeFruits)
addButton("Trang bị trái trong balo", equipFruit)
addButton("Thử thức tỉnh trái", tryAwaken)

addSection("7. Dịch chuyển nhanh")
for _, npc in ipairs(NPC_QUICK) do
	addButton(npc.label, function()
		teleportByKeyword(npc.keyword)
	end)
end
addButton("Đổi server (hop)", serverHop)
addButton("Vào lại server (rejoin)", rejoin)

addSection("8. Quét game (để biết tên thật)")
addButton("Quét danh sách remote", scanRemotes)
addButton("Quét tên quái / boss", scanUnits)
addButton("Quét vật thể gần đây (400 stud)", scanNearby)
addButton("Quét rương / trái / trứng trong map", scanLootNow)


addSection("9. Aimbot / parry / mastery")
addToggle("Aimbot (khoá camera vào mục tiêu)", "Aimbot")
addToggle("Tự đánh khi aim", "AimbotShoot")
addNumber("Tầm aim", "AimRange", 10, 600)
addInput("Đặt mục tiêu aim", "từ khoá tên (để trống = gần nhất)", function(text)
	S.aimKeyword = text
	log("Aim vào: " .. (text == "" and "gần nhất" or text))
end)
addToggle("Auto Ken (tự đỡ đòn)", "AutoKen")
addNumber("Tầm Ken", "KenRange", 10, 120)
addToggle("Auto Buso (haki vũ trang)", "AutoBuso")
addToggle("Auto Mastery (đứng yên đánh liên tục)", "Mastery")
addToggle("Chest sniper (bay tới rương xa)", "ChestSnipe")
addToggle("Fruit sniper (bay tới trái xa)", "FruitSnipe")
addToggle("Auto cất trái vào kho", "AutoStore")
addToggle("Chống bị đá (anti-kick)", "AntiKick", function(value)
	if value then enableAntiKick() end
end)
addButton("Đổi boss trong danh sách", cycleBoss)
addButton("Tự săn người chơi (bounty/PVP)", function()
	S.F.PVP = not S.F.PVP
	log("PVP bounty: " .. (S.F.PVP and "BẬT" or "TẮT"))
end)
addInput("Spam chat", "câu muốn spam (3 giây/lần)", function(text)
	S.chatMessage = text
	log("Chat spam: " .. (text == "" and "tắt" or text))
end)
addButton("Tới Cake Prince (raid)", function() teleportRaid("Cake Prince") end)
addButton("Tới Dough King (raid)", function() teleportRaid("Dough King") end)
addButton("Tới Kitsune (event)", function() teleportRaid("Kitsune") end)

addButton("Auto Elite Hunter (Sea 3, thử)", eliteHunter)
addButton("Farm Saber Expert (lấy Saber, thử)", saberFarm)

local infoLabel = create("TextLabel", {
	Size = UDim2.new(1, 0, 0, 26),
	BackgroundColor3 = Color3.fromRGB(26, 26, 36),
	Text = "Toạ độ ...",
	TextColor3 = Color3.fromRGB(160, 200, 255),
	Font = Enum.Font.Code,
	TextSize = 10,
	BorderSizePixel = 0,
	LayoutOrder = nextOrder(),
}, scroll)
round(infoLabel, 8)
S.infoLabel = infoLabel

addSection("9.5 Di chuyển / Route")
addButton("Chế độ di chuyển: TELEPORT", function() S.moveMode = "tp" log("Di chuyển: teleport") end)
addButton("Chế độ di chuyển: BAY từng chặng", function() S.moveMode = "fly" log("Di chuyển: bay") end)
addButton("Chế độ di chuyển: ĐI BỘ từng chặng", function() S.moveMode = "walk" log("Di chuyển: đi bộ") end)
addButton("Route: thêm điểm đang đứng", function()
	local root = getRoot()
	if root then S.route[#S.route + 1] = root.Position log("Route: " .. #S.route .. " điểm") end
end)
addToggle("Route: chạy các điểm đã lưu", "Route")
addToggle("Route: lặp lại", "RouteLoop")
addButton("Route: xoá hết điểm", function() S.route = {} log("Đã xoá route") end)

addSection("10. Hệ thống")
addButton("Tắt toàn bộ tính năng", function()
	for key in pairs(S.F) do
		S.F[key] = false
	end
	refreshToggles()
	clearEsp()
	applyBright()
	applyFpsBoost()
	farm.questState = "idle"
	if flyBody then pcall(function() flyBody:Destroy() end) flyBody = nil end
	log("Đã tắt hết và trả lại thuộc tính gốc")
end)
addButton("Gỡ script (dọn sạch)", function()
	if S.cleanup then S.cleanup() end
end)

S.updateQuestLabel()
refreshToggles()

--==========================================================================
-- 17. KÉO MENU / THU NHỎ / CO GIÃN
--==========================================================================

local dragging, dragStart, dragOrigin = false, nil, nil

titleBar.InputBegan:Connect(function(input)
	local kind = input and input.UserInputType
	if kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.Touch then
		dragging = true
		dragStart = input.Position
		dragOrigin = root.Position
	end
end)

if UserInputService then
	UserInputService.InputChanged:Connect(function(input)
		if not dragging then return end
		local kind = input and input.UserInputType
		if kind == Enum.UserInputType.MouseMovement or kind == Enum.UserInputType.Touch then
			local delta = input.Position - dragStart
			root.Position = UDim2.new(
				dragOrigin.X.Scale,
				dragOrigin.X.Offset + delta.X,
				dragOrigin.Y.Scale,
				dragOrigin.Y.Offset + delta.Y
			)
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		local kind = input and input.UserInputType
		if kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.Touch then
			dragging = false
		end
	end)
end

local function updateScale()
	local camera = Workspace.CurrentCamera
	local size = camera and camera.ViewportSize
	if not size then return end
	local factor = math.min(size.X / 480, size.Y / 820)
	factor = math.clamp(factor, 0.62, 1.1)
	pcall(function() uiScale.Scale = factor end)
end
updateScale()

local function minimize()
	root.Visible = false
	reopen.Visible = true
end

local function restore()
	root.Visible = true
	reopen.Visible = false
end

minimizeButton.Activated:Connect(minimize)
reopen.Activated:Connect(restore)

statusBar.Activated:Connect(function()
	logPanel.Visible = not logPanel.Visible
end)

--==========================================================================
-- 18. VÒNG LẶP CHÍNH
--==========================================================================

local timers = { esp = 0, scale = 0, fast = 0 }
local connections = {}

local function track(connection)
	connections[#connections + 1] = connection
	return connection
end

local function fastAttackTick(t)
	if (t - timers.fast) < 0.1 then return end
	timers.fast = t
	stopCameraShake()
	local module = getCombatModule()
	if not module then return end
	pcall(function()
		local controller = module.activeController
		if controller then
			controller.attackCD = 0
			controller.timeToNextAttack = 0
			controller.blocking = false
		end
	end)
end

local function auraTick()
	local target = nearestUnit(nil, S.N.AuraRange)
	if target then
		if (now() - farm.attackAt) >= S.N.AttackDelay then
			farm.attackAt = now()
			attackOnce()
		end
	end
end

local function onHeartbeat()
	if not S.alive then return end
	local t = now()

	local ok, err = pcall(function()
		applyMovement()
		applyNoclip()
		applyFly()

		if S.F.AutoEquip then
			local character = getChar()
			if character and not character:FindFirstChildWhichIsA("Tool") then
				equipWeapon()
			end
		end

		if S.F.Attack and (t - farm.attackAt) >= S.N.AttackDelay then
			farm.attackAt = t
			attackOnce()
		end

		if S.F.Aura then auraTick() end
		if S.F.FastAttack then fastAttackTick(t) end

		if (t - timers.esp) >= 0.45 then
			timers.esp = t
			refreshEsp()
		end

		if S.F.Aimbot then aimbotTick() end
		if S.F.AutoKen then kenTick() end
		if S.F.AutoBuso then busoTick() end
		if S.F.Mastery then masteryTick() end
		if S.F.ChestSnipe then sniperTick("chest") end
		if S.F.FruitSnipe then sniperTick("fruit") end
		if S.F.AutoStore then autoStoreTick() end
		if S.F.PVP then stepPvp() end
		if S.chatMessage ~= nil and S.chatMessage ~= "" then chatSpamTick() end

		if (t - extra.infoAt) >= 1 then
			extra.infoAt = t
			if S.infoLabel then S.infoLabel.Text = infoText() end
		end

		stepFarm()

		if (t - timers.scale) >= 3 then
			timers.scale = t
			updateScale()
		end
	end)
	if not ok then
		log("Lỗi vòng lặp: " .. tostring(err), true)
	end
end

track(RunService.Heartbeat:Connect(onHeartbeat))

--==========================================================================
-- 19. DỌN SẠCH
--==========================================================================

S.cleanup = function()
	S.alive = false
	for key in pairs(S.F) do
		S.F[key] = false
	end
	refreshToggles()
	clearEsp()

	if flyBody then
		pcall(function() flyBody:Destroy() end)
		flyBody = nil
	end

	for part, value in pairs(noclipped) do
		pcall(function() part.CanCollide = value end)
	end
	noclipped = {}

	local hum = getHum()
	if hum then
		pcall(function()
			hum.WalkSpeed = movement.walk
			if hum.UseJumpPower then
				hum.JumpPower = movement.jump
			else
				hum.JumpHeight = movement.jump / 6
			end
		end)
	end

	if original.Lighting then
		pcall(function()
			Lighting.Brightness = original.Lighting.Brightness
			Lighting.ClockTime = original.Lighting.ClockTime
			Lighting.FogEnd = original.Lighting.FogEnd
			Lighting.Ambient = original.Lighting.Ambient
			Lighting.OutdoorAmbient = original.Lighting.OutdoorAmbient
			Lighting.GlobalShadows = original.Lighting.GlobalShadows
		end)
	end

	for _, connection in ipairs(earlyConnections) do
		pcall(function() connection:Disconnect() end)
	end
	earlyConnections = {}
	for _, connection in ipairs(connections) do
		pcall(function() connection:Disconnect() end)
	end
	connections = {}

	pcall(function() screen:Destroy() end)
end

closeButton.Activated:Connect(function()
	log("Đang gỡ script...")
	S.cleanup()
end)

--==========================================================================
-- 20. KHỞI ĐỘNG
--==========================================================================

pcall(function() getgenv().ZakaHubCleanup = S.cleanup end)
log("ZakaHub v6.2 đã chạy - vào đúng game rồi mới bật tính năng")
if not commF() then
	log("Chưa thấy CommF_ → script chưa nhận được remote của game (vào trong game trước)", true)
else
	log("Đã thấy CommF_ - đúng game rồi")
end
notify("ZakaHub v6.2 đã chạy")
