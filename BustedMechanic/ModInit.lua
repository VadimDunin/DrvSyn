local BustedAddon = {
	Title = "Busted Arrest Mechanic",

	CreatedBy = "proFFF",
	Version = "0.0.2",
	
	Settings = {
		Enabled     = 1,
		Language    = "RU",
		Debug       = 1,
		Radius      = 10,
		SpeedLimit  = 30,
		DrainRate   = 20,
	}
}

function BustedAddon:Init()
	local BustedMeter = include("scripts/lua/BustedMeter.lua")

	SetHudInitializedCallback("busted_mechanic", function(scheme)
		scheme.BustedMeter = BustedMeter {
			Settings = self.Settings
		}
	end)
end

function BustedAddon:DeInit()
	SetHudInitializedCallback("busted_mechanic", nil)
end

-- helper for settings menus
local function MakeSettingGetSet(setting)
	local getSet = {
		get = function()
			return BustedAddon.Settings[setting]
		end,
		set = function(value)
			BustedAddon.Settings[setting] = value
		end
	}
	return getSet
end

function BustedAddon:GetSettingsMenu()
	local settingsElements = {
		MenuStack.MakeChoiceParam("#BUSTED_ENABLED", MakeSettingGetSet("Enabled"), {
			{ 0, "#MENU_OFF" },
			{ 1, "#MENU_ON" },
		}),
		MenuStack.MakeChoiceParam("#BUSTED_LANGUAGE", MakeSettingGetSet("Language"), {
			{ "EN", "English" },
			{ "RU", "Русский" },
		}),
		MenuStack.MakeChoiceParam("#BUSTED_DEBUG", MakeSettingGetSet("Debug"), {
			{ 0, "#MENU_OFF" },
			{ 1, "#MENU_ON" },
		}),
		MenuStack.MakeChoiceParam("#BUSTED_RADIUS", MakeSettingGetSet("Radius"), {
			{ 5,  "5 m" },
			{ 10, "10 m" },
			{ 15, "15 m" },
			{ 20, "20 m" },
		}),
		MenuStack.MakeChoiceParam("#BUSTED_SPEEDLIMIT", MakeSettingGetSet("SpeedLimit"), {
			{ 20, "20 kph" },
			{ 30, "30 kph" },
			{ 40, "40 kph" },
			{ 50, "50 kph" },
		}),
		MenuStack.MakeChoiceParam("#BUSTED_DRAINRATE", MakeSettingGetSet("DrainRate"), {
			{ 10, "10/sec" },
			{ 20, "20/sec" },
			{ 30, "30/sec" },
			{ 50, "50/sec" },
		}),
	}

	return MenuStack.MakeSubMenu("#BUSTED_SETTINGS", settingsElements)
end

return BustedAddon
