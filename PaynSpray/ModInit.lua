local PaynSprayAddon = {
	Title = "Pay'n'Spray Zones",

	CreatedBy = "proFFF",
	Version = "0.0.1",
	
	Settings = {
		Enabled = 1,
		Debug   = 1,
	}
}

function PaynSprayAddon:Init()
	local ok, PayNSpray = pcall(include, "scripts/lua/PayNspray.lua")

	if not ok then
		print("[PnS] INCLUDE FAILED: " .. tostring(PayNSpray) .. "\n")
		return
	end
	if PayNSpray == nil then
		print("[PnS] include returned nil\n")
		return
	end
	print("[PnS] include ok\n")

	SetHudInitializedCallback("paynspray_zones", function(scheme)
		gameHUD:ShowScreenMessage("PnS: HUD CALLBACK FIRED", 5.0)

		local okCreate, err = pcall(function()
			scheme.PayNSpray = PayNSpray {
				Settings = self.Settings
			}
		end)

		if not okCreate then
			print("[PnS] CREATE FAILED: " .. tostring(err) .. "\n")
			gameHUD:ShowScreenMessage("PnS CREATE ERR: " .. tostring(err), 5.0)
		end
	end)
end

function PaynSprayAddon:DeInit()
	SetHudInitializedCallback("paynspray_zones", nil)
end

-- helper for settings menus
local function MakeSettingGetSet(setting)
	local getSet = {
		get = function()
			return PaynSprayAddon.Settings[setting]
		end,
		set = function(value)
			PaynSprayAddon.Settings[setting] = value
		end
	}
	return getSet
end

function PaynSprayAddon:GetSettingsMenu()
	local settingsElements = {
		MenuStack.MakeChoiceParam("#PAYNSPRAY_ENABLED", MakeSettingGetSet("Enabled"), {
			{ 0, "#MENU_OFF" },
			{ 1, "#MENU_ON" },
		}),
		MenuStack.MakeChoiceParam("#PAYNSPRAY_DEBUG", MakeSettingGetSet("Debug"), {
			{ 0, "#MENU_OFF" },
			{ 1, "#MENU_ON" },
		}),
	}

	return MenuStack.MakeSubMenu("#PAYNSPRAY_SETTINGS", settingsElements)
end

return PaynSprayAddon
