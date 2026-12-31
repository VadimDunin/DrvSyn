local StreetRaceAddon = {
	Title = "Street Race",

	CreatedBy = "Alice AI",
	Version = "0.0.2",

	Settings = {
		Enabled = 1,
		Debug   = 1,

		StartRadius         = 15.0,
		FinishRadius        = 5.0,
		CheckpointRadius    = 25.0,
		CountdownStep       = 1.0,
		MessageTime         = 2.5,
		JumpStartSpeed      = 0.5,
		RivalSpeedEps       = 0.1,
		RivalStuckTime      = 8.0,
		CheckpointStuckTime = 3.0,

		-- какие длины гонок предлагать рандомно
		RaceLengthShort  = true,   -- для теста: только короткие
		RaceLengthMedium = false,
		RaceLengthLong   = false,
	},
}

function StreetRaceAddon:Init()
	local ok, StreetRace = pcall(include, "scripts/lua/StreetRace.lua")

	if not ok then
		print("[SR] INCLUDE FAILED: " .. tostring(StreetRace) .. "\n")
		return
	end
	if StreetRace == nil then
		print("[SR] include returned nil\n")
		return
	end
	print("[SR] include ok\n")

	SetHudInitializedCallback("street_race", function(scheme)
		local okCreate, err = pcall(function()
			scheme.StreetRace = StreetRace {
				Settings = self.Settings
			}
		end)

		if not okCreate then
			print("[SR] CREATE FAILED: " .. tostring(err) .. "\n")
		end
	end)
end

function StreetRaceAddon:DeInit()
	SetHudInitializedCallback("street_race", nil)
end

-- helper for settings menus
local function MakeSettingGetSet(setting)
	local getSet = {
		get = function()
			return StreetRaceAddon.Settings[setting]
		end,
		set = function(value)
			StreetRaceAddon.Settings[setting] = value
		end
	}
	return getSet
end

function StreetRaceAddon:GetSettingsMenu()
	local settingsElements = {
		MenuStack.MakeChoiceParam("#STREETRACE_ENABLED", MakeSettingGetSet("Enabled"), {
			{ 0, "#MENU_OFF" },
			{ 1, "#MENU_ON" },
		}),
		MenuStack.MakeChoiceParam("#STREETRACE_DEBUG", MakeSettingGetSet("Debug"), {
			{ 0, "#MENU_OFF" },
			{ 1, "#MENU_ON" },
		}),
		MenuStack.MakeChoiceParam("#STREETRACE_LEN_SHORT", MakeSettingGetSet("RaceLengthShort"), {
			{ 0, "#MENU_OFF" },
			{ 1, "#MENU_ON" },
		}),
		MenuStack.MakeChoiceParam("#STREETRACE_LEN_MEDIUM", MakeSettingGetSet("RaceLengthMedium"), {
			{ 0, "#MENU_OFF" },
			{ 1, "#MENU_ON" },
		}),
		MenuStack.MakeChoiceParam("#STREETRACE_LEN_LONG", MakeSettingGetSet("RaceLengthLong"), {
			{ 0, "#MENU_OFF" },
			{ 1, "#MENU_ON" },
		}),
	}

	return MenuStack.MakeSubMenu("#STREETRACE_SETTINGS", settingsElements)
end

return StreetRaceAddon
