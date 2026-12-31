local SwapCarAddon = {
	Title = "SwapCar",

	CreatedBy = "Alice AI",
	Version = "0.0.1",

	Settings = {
		Enabled = 1,
		Debug   = 1,

		FadeTime = 2.5,   -- скорость затемнения/проявления экрана, сек
		FadeWait = 2.5,   -- сколько секунд экран держится чёрным, сек
		Cooldown = 5.0,   -- пауза до повторного срабатывания зоны, сек
	},
}

function SwapCarAddon:Init()
	local ok, SwapCar = pcall(include, "scripts/lua/SwapCar.lua")

	if not ok then
		print("[SWAP] INCLUDE FAILED: " .. tostring(SwapCar) .. "\n")
		return
	end
	if SwapCar == nil then
		print("[SWAP] include returned nil\n")
		return
	end
	print("[SWAP] include ok\n")

	SetHudInitializedCallback("swap_car", function(scheme)
		local okCreate, err = pcall(function()
			scheme.SwapCar = SwapCar {
				Settings = self.Settings
			}
		end)

		if not okCreate then
			print("[SWAP] CREATE FAILED: " .. tostring(err) .. "\n")
		end
	end)
end

function SwapCarAddon:DeInit()
	SetHudInitializedCallback("swap_car", nil)
end

-- helper for settings menus
local function MakeSettingGetSet(setting)
	local getSet = {
		get = function()
			return SwapCarAddon.Settings[setting]
		end,
		set = function(value)
			SwapCarAddon.Settings[setting] = value
		end
	}
	return getSet
end

function SwapCarAddon:GetSettingsMenu()
	local settingsElements = {
		MenuStack.MakeChoiceParam("#SWAPCAR_ENABLED", MakeSettingGetSet("Enabled"), {
			{ 0, "#MENU_OFF" },
			{ 1, "#MENU_ON" },
		}),
		MenuStack.MakeChoiceParam("#SWAPCAR_DEBUG", MakeSettingGetSet("Debug"), {
			{ 0, "#MENU_OFF" },
			{ 1, "#MENU_ON" },
		}),
	}

	return MenuStack.MakeSubMenu("#SWAPCAR_SETTINGS", settingsElements)
end

return SwapCarAddon
