-- PayNSpray.lua — бесплатный pay'n'spray в зонах (счётчик как bustedmeter)

-- ================= ГЛОБАЛЬНЫЕ ПЕРЕМЕННЫЕ =================
REPAIR_COUNTER_START = 120   -- начальное значение счётчика
REPAIR_STEP          = 5     -- сколько единиц снимать за секунду
MSG_THRESHOLD        = 100   -- порог вывода сообщения "Repar in progress..."
SPEED_STOP_EPS = 0.1  -- скорость ниже этого = машина стоит (единицы движка уточним по логу)


REPAIR_COUNTER   = REPAIR_COUNTER_START  -- текущее значение счётчика
REPAIR_MSG_SHOWN = false                 -- сообщение "Repar in progress" уже показано
REPAIR_DONE      = false                 -- починка в этой сессии в зоне уже сделана
REPAIR_SPOTTED   = false                 -- игрока заметили во время ремонта; блок до выезда из зоны

DEBUG_ON = 0  -- 1: отладочные выводы (строка Z:... POS:... и логи), 0: только игровые сообщения

DEBUG_INTERVAL      = 1.0
NOTAIL_MSG_INTERVAL = 3.0  -- период повтора сообщения о погоне

MSG_PAYNSPRAY = "Pay n spray... now its for free..."
MSG_REPAIRING = "Repair in progress... stand by..."
MSG_NOTAIL    = "Pay n Spray - no tail please... Getta out of there!!!"
MSG_SPOTTED   = "You got spotted - getta out of there!!!"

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
	{ -- Небезопасное место
		{ -242, 74 },
		{ -222, 74 },
		{ -222, 32 },
		{ -241, 32 },
	},
	{ -- Рядом с ним
		{ -270, 172 },
		{ -206, 174 },
		{ -206, 138 },
		{ -270, 138 },
	},
	{ -- Первое примеченное
		{ 600, 754 },
		{ 631, 758 },
		{ 631, 742 },
		{ 600, 742 },
	},
	{ -- Укромное место
		{ 561, 628 },
		{ 581, 628 },
		{ 581, 593 },
		{ 562, 594 },
	},
	{ -- Набережная
		{ 576, 427 },
		{ 611, 427 },
		{ 611, 401 },
		{ 576, 401 },
	},
	{ -- Проулок Bay Strip
		{ 396, 203 },
		{ 416, 203 },
		{ 416, 176 },
		{ 398, 176 },
	},
	{ -- Проулок между зданиями
		{ 1046, 178 },
		{ 1064, 160 },
		{ 1051, 160 },
	},
	{ -- Закуток у набережной
		{ 914, 183 },
		{ 939, 189 },
		{ 942, 183 },
		{ 942, 161 },
	},
	{ -- Скрытая арена
		{ 585, -296 },
		{ 620, -296 },
		{ 671, -441 },
		{ 623, -441 },
	},
	{ -- Большая арена (испр.)
		{ 571, -700 },
		{ 571, -582 },
		{ 657, -621 },
		{ 658, -699 },
	},
}

-- разовая диагностика: содержимое PursuitUtility в лог (только при debug)
local function dumpPursuitUtility(debugOn)
	if not debugOn then return end
	if type(PursuitUtility) ~= "table" then
		print("[PnS] PursuitUtility is not a table\n")
		return
	end
	for k, v in pairs(PursuitUtility) do
		print(string.format("[PnS] PursuitUtility.%s = %s\n", tostring(k), type(v)))
	end
end

-- проверка активной погони.
-- ВАЖНО: felony здесь НЕ учитывается — это heat, который после отрыва
-- висит ещё какое-то время, и по нему нельзя судить о факте погони.
-- Опираемся на CFelonySystem.GetPursuerCars + IsPursuerCarInPursuit.
local function isPursuitActive(playerCar, debugOn)
	local pursuers, queryOk, errMsg = nil, false, nil

	local ok1, r1 = pcall(function() return CFelonySystem.GetPursuerCars() end)
	if ok1 then
		pursuers, queryOk = r1, true
	else
		errMsg = tostring(r1)
		-- возможно, метод вызывается через двоеточие
		local ok1b, r1b = pcall(function() return CFelonySystem:GetPursuerCars() end)
		if ok1b then
			pursuers, queryOk = r1b, true
		else
			errMsg = errMsg .. " | " .. tostring(r1b)
		end
	end

	if not queryOk then
		-- API реально недоступен. Fail-safe = false (разрешить починку):
		-- лучше дать игроку починиться, чем навсегда заблокировать
		-- pay'n'spray из-за ошибки вызова.
		if debugOn then
			print("[PnS] GetPursuerCars unavailable, allowing repair: " .. tostring(errMsg) .. "\n")
		end
		return false, 0
	end

	-- API ответил — это авторитетный источник
	if type(pursuers) ~= "table" then
		return false, 0
	end

	local activeCount = 0
	for _, car in ipairs(pursuers) do
		if car ~= nil then
			local ok2, inPursuit = pcall(function() return CFelonySystem.IsPursuerCarInPursuit(car) end)
			if not ok2 then
				ok2, inPursuit = pcall(function() return CFelonySystem:IsPursuerCarInPursuit(car) end)
			end
			if ok2 and inPursuit then
				activeCount = activeCount + 1
			end
		end
	end
	return activeCount > 0, activeCount
end

local PayNSpray = class(HudItemBase)

function PayNSpray:__init(overrides)
	self.resourceFile = "resources/hud/PayNspray.res"
	self.debugTimer = 0.0
	self.msgTimer   = 0.0

	self.Settings = {
		Enabled   = 1,
		Debug     = DEBUG_ON,
		Repaint   = 1,
	}

	HudItemBase.__init(self, overrides)

	if self.Settings == nil then
		self.Settings = {}
	end

	-- нормализатор: nil/false/0/"" → 1 (числовой флаг включённости).
	-- Применяем ТОЛЬКО к флагам, для которых fail-safe — правильное поведение.
	-- Debug не нормализуем: иначе отладка самовключается навсегда.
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
	self.Settings.Repaint = ensureOn(self.Settings.Repaint)

	-- Debug устанавливаем жёстко: базовый класс мог затереть его из ресурсника
	self.Settings.Debug = DEBUG_ON

	print(string.format("[PnS] Settings after init: Enabled=%s Debug=%s Repaint=%s\n",
		tostring(self.Settings.Enabled), tostring(self.Settings.Debug), tostring(self.Settings.Repaint)))

	dumpPursuitUtility((self.Settings.Debug or 0) >= 1)
end

function PayNSpray:Init(id)
	local mainElement = gameHUD:GetMainElement()

	self.dummy = mainElement:FindChildRecursive("paynspray_dummy")
	if self.dummy == nil then
		if (self.Settings.Debug or 0) >= 1 then
			gameHUD:ShowScreenMessage("PnS: RES NOT FOUND", 5.0)
		end
		return false
	end

	self.dummy:SetVisible(false)
	if (self.Settings.Debug or 0) >= 1 then
		gameHUD:ShowScreenMessage("PnS: INIT OK", 5.0)
	end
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

local function getSpeed(car)
	local ok, v = pcall(function() return car:GetSpeed() end)
	if ok and type(v) == "number" then return v end
	return nil
end


function PayNSpray:ResetRepairCounter()
	if (self.Settings.Debug or 0) >= 1 then
		print("[PnS] counter RESET\n")
	end
	REPAIR_COUNTER   = REPAIR_COUNTER_START
	REPAIR_MSG_SHOWN = false
	REPAIR_DONE      = false
	REPAIR_SPOTTED   = false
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
	local debugOn = (self.Settings.Debug or 0) >= 1

	-- ===== ДЕБАГ раз в секунду =====
	if debugOn then
		self.debugTimer = self.debugTimer - dt
		if self.debugTimer <= 0 then
			self.debugTimer = DEBUG_INTERVAL
			local dmg = getDamage(playerCar)
			gameHUD:ShowScreenMessage(string.format(
				"Z:%s POS:%.0f:%.0f DMG:%s CNT:%.1f EN:%s SP:%s",
				tostring(zoneIdx),
				pos.x, pos.z,
				dmg and string.format("%.2f", dmg) or "ERR",
				REPAIR_COUNTER,
				tostring(self.Settings.Enabled),
				tostring(REPAIR_SPOTTED)), 1.2)
		end
	end

	if (self.Settings.Enabled or 0) < 1 then
		return
	end

	-- машина вне зон: сброс счётчика
	if zoneIdx == nil then
		if REPAIR_COUNTER ~= REPAIR_COUNTER_START
		   or REPAIR_MSG_SHOWN
		   or REPAIR_DONE
		   or REPAIR_SPOTTED then
			self:ResetRepairCounter()
		end
		return
	end

		-- таймер идёт только пока машина стоит в зоне
	local speed = getSpeed(playerCar)
	local standing = (speed == nil) or (speed <= SPEED_STOP_EPS)  -- fail-safe: API нет — считаем стоящей

	if not standing then
		-- едем: таймер на старт, сообщение отматываем, но DONE и SPOTTED не трогаем —
		-- они сбрасываются только выездом из зоны
		if REPAIR_COUNTER ~= REPAIR_COUNTER_START or REPAIR_MSG_SHOWN then
			REPAIR_COUNTER   = REPAIR_COUNTER_START
			REPAIR_MSG_SHOWN = false
			if debugOn then
				print(string.format("[PnS] counter RESET (moving, speed %.2f)\n", speed or -1))
			end
		end
		return
	end


	-- внутри зоны
	if REPAIR_DONE then
		return
	end

	-- spotted: игрока заметили во время отсчёта. Блок до выезда из зоны.
	if REPAIR_SPOTTED then
		return
	end

	-- активная погоня
	-- таймер msgTimer декрементируем всегда, чтобы избежать спама
	-- при мерцающей погоне
	self.msgTimer = self.msgTimer - dt

	local pursuit = isPursuitActive(playerCar, debugOn)
	if pursuit then
		-- Если счётчик уже успел упасть ниже стартового — это spotted:
		-- игрок начал ремонт, но полиция подъехала и увидела его.
		if REPAIR_COUNTER < REPAIR_COUNTER_START then
			self:ResetRepairCounter()
			REPAIR_SPOTTED = true
			gameHUD:ShowScreenMessage(MSG_SPOTTED, 3.0)
			return
		end

		-- Иначе: игрок только что заехал в зону, а погоня уже активна.
		if self.msgTimer <= 0 then
			self.msgTimer = NOTAIL_MSG_INTERVAL
			gameHUD:ShowScreenMessage(MSG_NOTAIL, 3.0)
		end
		return
	end

	-- не в погоне: msgTimer НЕ сбрасываем — пусть дозревает сам.
	-- Это защищает от спама MSG_NOTAIL при дребезге погони.

	if (not REPAIR_MSG_SHOWN) and REPAIR_COUNTER <= MSG_THRESHOLD then
		REPAIR_MSG_SHOWN = true
		playerCar:Lock(true)   -- забрать управление
		gameHUD:ShowScreenMessage(MSG_REPAIRING, 3.0)
	end

	REPAIR_COUNTER = REPAIR_COUNTER - REPAIR_STEP * dt

	if REPAIR_COUNTER <= 0 then
		REPAIR_COUNTER = 0
		REPAIR_DONE = true

		local ok = pcall(function() playerCar:Repair(true) end)
		playerCar:Lock(false)  -- вернуть
		if ok then
			self:ResprayCar(playerCar)
			gameHUD:ShowScreenMessage(MSG_PAYNSPRAY, 3.0)
		else
			if debugOn then
				gameHUD:ShowScreenMessage("PnS: REPAIR ERR", 3.0)
			end
		end
	end
end

function PayNSpray:Update(dt)
	local ok, err = pcall(self.DoUpdate, self, dt)
	if not ok then
		if (self.Settings.Debug or 0) >= 1 then
			print("[PnS] UPDATE ERROR: " .. tostring(err) .. "\n")
			gameHUD:ShowScreenMessage("PnS ERR: " .. tostring(err), 2.0)
		end
	end
end

print("[PnS] module loaded\n")
return PayNSpray
