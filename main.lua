-- ZakaHub loader
-- Dung: getgenv().Key = "ZAKA2026"
--       loadstring(game:HttpGet("https://raw.githubusercontent.com/thientamhoang08-wq/Osin/refs/heads/main/main.lua"))()
local key = ""
pcall(function() key = tostring(getgenv().Key or "") end)
if key ~= "ZAKA2026" then
	warn("[ZakaHub] Sai key.")
	return
end
loadstring(game:HttpGet("https://raw.githubusercontent.com/thientamhoang08-wq/Osin/refs/heads/main/zakahub.lua"))()
