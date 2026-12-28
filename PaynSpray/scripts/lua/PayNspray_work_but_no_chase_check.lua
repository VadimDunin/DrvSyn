-- PayNSpray.lua — бесплатный pay'n'spray в зонах (счётчик как bustedmeter)

-- ================= ГЛОБАЛЬНЫЕ ПЕРЕМЕННЫЕ =================
REPAIR_COUNTER_START = 150   -- начальное значение счётчика
REPAIR_STEP          = 5     -- сколько единиц снимать за секунду
MSG_THRESHOLD        = 100   -- порог вывода сообщения "Repar in progress..."

REPAIR_COUNTER   = REPAIR_COUNTER_START  -- текущее значение счётчика
REPAIR_MSG_SHOWN = false                 -- сообщение уже показано
REPAIR_DONE      = false                 -- починка в этой сессии в зоне уже сделана

DEBUG_INTERVAL = 1.0

MSG_PAYNSPRAY = "pay n spray... now its for free..."
MSG_REPAIRING = "Repar in progress... stan by..."

-- ================= ЗОНЫ =================
ZONES = {
	{ -- гараж pay'n'spray
		{ 531, -531 },
		{ 537, -531 },
		{ 537, -546 },
		{ 529, -546 },
	},
	{ -- зона у старта
		{ 110, -63 },
		{ 98,  -63 },
		{ 97,  -18 },
		{ 110, -18 },
	},
}

local PayNSpray = class(HudItemBase)

function PayNSpray:__init(overrides)
	self.resourceFile = "resources/hud/PayNspray.res"
	self.debugTimer = 0.0

	self.Settings = {
		Enabled   = 1,
		Debug     = 1,
		Repaint   = 1,
	}

	HudItemBase.__init(self, overrides)

	-- __init базового класса мог затереть Settings из ресурсного файла —
	-- принудительно возвращаем дефолты для всего, что нам важно
	if self.Settings == nil then
		self.Settings = {}
	end

	local function ensureOn(v)
		if v == nil or v == false then return 1 end
		if type(v) == "number" and v < 1 then return 1 end
		if type(v) == "string" then
			local n = tonumber(v)
			if n == nil or n < 1 then return 1 end
			return n
		end
		return v
	end

	self.Settings.Enabled = ensureOn(self.Settings.Enabled)
	self.Settings.Debug   = ensureOn(self.Settings.Debug)
	self.Settings.Repaint = ensureOn(self.Settings.Repaint)

	print(string.format("[PnS] Settings after init: Enabled=%s Debug=%s Repaint=%s\n",
		tostring(self.Settings.Enabled), tostring(self.Settings.Debug), tostring(self.Settings.Repaint)))
end

function PayNSpray:Init(id)
	local mainElement = gameHUD:GetMainElement()

	self.dummy = mainElement:FindChildRecursive("paynspray_dummy")
	if self.dummy == nil then
		gameHUD:ShowScreenMessage("PnS: RES NOT FOUND", 5.0)
		return false
	end

	self.dummy:SetVisible(false)
	gameHUD:ShowScreenMessage("PnS: INIT OK", 5.0)
	return true
end

local function pointInQuad(px, py, pts)
	local inside = false
	local j = #pts
	for i = 1, #pts do
		local xi, yi = pts[i][1], pts[i][2]
		local xj, yj = pts[j][1], pts[j][2]
		if ((yi > py) ~= (yj > py)) and
		   (px < (xj - xi) * (py - yi) / (yj - yi) + xi) then
			inside = not inside
		end
		j = i
	end
	return inside
end

local function findZoneAt(px, py)
	for zi, zone in ipairs(ZONES) do
		if pointInQuad(px, py, zone) then
			return zi
		end
	end
	return nil
end

local function getDamage(car)
	local ok, dmg = pcall(function() return car:GetDamage() end)
	if ok then return dmg end
	return nil
end

function PayNSpray:ResetRepairCounter()
	print("[PnS] counter RESET\n")
	REPAIR_COUNTER   = REPAIR_COUNTER_START
	REPAIR_MSG_SHOWN = false
	REPAIR_DONE      = false
end

function PayNSpray:ResprayCar(car)
	pcall(function() car:SetFelony(0) end)
	if (self.Settings.Repaint or 0) >= 1 then
		pcall(function() car:SetColorScheme(math.random(0, 5)) end)
	end
end

function PayNSpray:DoUpdate(dt)
	local playerCar = gameses:GetPlayerCar()
	if playerCar == nil then
		return
	end

	local pos = playerCar:GetOrigin()
	local zoneIdx = findZoneAt(pos.x, pos.z)

	-- ===== ДЕБАГ раз в секунду =====
	if (self.Settings.Debug or 0) >= 1 then
		self.debugTimer = self.debugTimer - dt
		if self.debugTimer <= 0 then
			self.debugTimer = DEBUG_INTERVAL
			local dmg = getDamage(playerCar)
			gameHUD:ShowScreenMessage(string.format(
				"Z:%s POS:%.0f:%.0f DMG:%s CNT:%.1f EN:%s",
				tostring(zoneIdx),
				pos.x, pos.z,
				dmg and string.format("%.2f", dmg) or "ERR",
				REPAIR_COUNTER,
				tostring(self.Settings.Enabled)), 1.2)
		end
	end

	if (self.Settings.Enabled or 0) < 1 then
		return
	end

	-- машина вне зон: сброс счётчика
	if zoneIdx == nil then
		if REPAIR_COUNTER ~= REPAIR_COUNTER_START or REPAIR_MSG_SHOWN or REPAIR_DONE then
			self:ResetRepairCounter()
		end
		return
	end

	-- внутри зоны
	if REPAIR_DONE then
		return
	end

	if (not REPAIR_MSG_SHOWN) and REPAIR_COUNTER <= MSG_THRESHOLD then
		REPAIR_MSG_SHOWN = true
		gameHUD:ShowScreenMessage(MSG_REPAIRING, 3.0)
	end

	REPAIR_COUNTER = REPAIR_COUNTER - REPAIR_STEP * dt

	if REPAIR_COUNTER <= 0 then
		REPAIR_COUNTER = 0
		REPAIR_DONE = true

		local ok = pcall(function() playerCar:Repair(true) end)
		if ok then
			self:ResprayCar(playerCar)
			gameHUD:ShowScreenMessage(MSG_PAYNSPRAY, 3.0)
		else
			gameHUD:ShowScreenMessage("PnS: REPAIR ERR", 3.0)
		end
	end
end

function PayNSpray:Update(dt)
	local ok, err = pcall(self.DoUpdate, self, dt)
	if not ok then
		print("[PnS] UPDATE ERROR: " .. tostring(err) .. "\n")
		gameHUD:ShowScreenMessage("PnS ERR: " .. tostring(err), 2.0)
	end
end

print("[PnS] module loaded\n")
return PayNSpray
