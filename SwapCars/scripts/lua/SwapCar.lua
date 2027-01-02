-- ============================================================================
-- SwapCar 0.0.1 - смена машины игрока по сигналу из целевой зоны
-- (определение зон - как в Pay "n" Spray: четырёхугольники в плоскости XZ)
--
-- Как работает:
--   1. Игрок заезжает в одну из целевых зон и останавливается (IDLE).
--   2. Трижды сигналит (Horn). После третьего гудка управление
--      блокируется, экран плавно затемняется (FADEOUT).
--   3. Экран держится чёрным FadeWait секунд.
--   4. Старая машина остаётся стоять на месте (разлочена, без AI),
--      новая машина создаётся в случайной точке той же зоны -
--      не слишком близко к старой и не на месте других машин,
--      назначается игроку, экран плавно проявляется (SWAP -> FADEIN).
--   5. Через FadeTime секунд управление возвращается игроку (IDLE).
--
-- Гудки считаются только на стоящей машине. Выезд из зоны или движение
-- сбрасывают счётчик гудков. Повторное срабатывание зоны запрещено
-- Cooldown секунд (новая машина спавнится в той же зоне - без кулдауна
-- она бы менялась сразу снова).
-- ============================================================================

UNLOCK_THE_CAR = false	-- фикс бага, чтобы старая машина не могла ехать
CARS_LIST = { "torino", "rollo", "carla", "mustang", "van", "bruiser", "vette", "ferrazzi_gb" }
CHECK_ACTIVE_CHASE = true		-- Проверять, ведется ли за игроком активное преследовние
SWAP_COOLDOWN = 60		  		-- таймаут до следующей смены машины (чтобы не спамили)
SWAP_COST = 1000		  		-- цена смены машины (должна варьироваться от стоимости машины)
STORE_FILE = "STORE_FILE.txt"	-- Тут будут хранятся возможные игровые данные 
COMMON_MSG_SHOW_TIME = 3		-- Сколько показывается сообщение

DEBUG_MODE = 1				-- Режим отладки
DEBUG_MSG_SHOW_TIME = 2			-- Сколько показывать по времени

-- Список сообщений, выводимых в тексте
MSG_NOTAIL = "No tail!!!"
MSG_PLEASE_COMBACK_LATER = "Please come back later..."

local SWAP_SETTINGS = {
	Enabled = 1,
	Debug   = DEBUG_MODE,

	FadeTime = 2.5,   -- скорость затемнения/проявления экрана, сек
	FadeWait = 2.5,   -- сколько секунд экран держится чёрным перед спавном
	Cooldown = 60.0,   -- сек после срабатывания, когда зона не срабатывает снова

	-- модели для случайной замены (имена как в CreateCar("ferrazzi_gb", ...)):
	Cars = CARS_LIST,

	-- целевые зоны: четырёхугольники (x, z) - как в PayNSpray
	Zones = {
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
	},
}


local function write_to_file(filepath, data)
	-- Записывает данные а файл
	local f = io.open(filepath, "w")
	if f then
		f:write(tostring(data) .. "\n")
		f:close()
	end
end


local function read_from_file(path)
	-- читает даные из файла в переменную
	local ok, result = pcall(function()
		local f = io.open(path, "r")
		if f == nil then return nil end          -- файла нет или не открылся
		local content = f:read("*a")             -- "*a" = весь файл целиком
		f:close()
		return content
	end)
	if ok then return result end
	return nil                                  -- io недоступна - вернём nil
end


local timers = {}   -- name -> seconds left

local function startNamedTimer(name, seconds)
	timers[name] = seconds
end

local function updateTimers(dt)
	for name, left in pairs(timers) do
		left = left - dt
		if left <= 0 then
			timers[name] = nil          -- таймер закончился и самоудаляется
			print("[TIMER] '" .. name .. "' сработал\n")
			-- обработка события по имени
		else
			timers[name] = left
		end
	end
end

-- использование:
-- startNamedTimer("round60", 60)
-- в апдейте: updateTimers(dt)
-- проверка "жив ли таймер": if timers["round60"] ~= nil then ...




-- ============================================================================
-- Фабрика модуля: ModInit вызывает SwapCar { Settings = ... }
-- ============================================================================


local function isPursuitActive(playerCar)
	-- проверка активной погони (именно факт, что игрока в данный момент преследует полиция)
	-- ВАЖНО: felony уровень нарушений не учитывается
	-- висит ещё какое-то время, и по нему нельзя судить о факте погони.
	-- Опираемся на CFelonySystem.GetPursuerCars + IsPursuerCarInPursuit.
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
		if DEBUG_MODE then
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


return function(userSettings)

	------------------------------------------------------------------------
	-- настройки: копируем дефолты, затем перекрываем пользовательскими
	------------------------------------------------------------------------
	local S = {}
	for k, v in pairs(SWAP_SETTINGS) do
		S[k] = v
	end
	for k, v in pairs(userSettings or {}) do
		S[k] = v
	end

	print(string.format("[SWAP] init: Enabled=%s zones=%d cars=%d\n",
		tostring(S.Enabled), tostring(#(S.Zones or {})), tostring(#(S.Cars or {}))))

	------------------------------------------------------------------------
	-- геометрия зон - из PayNSpray без изменений
	------------------------------------------------------------------------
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
		for zi, zone in ipairs(S.Zones) do
			if pointInQuad(px, py, zone) then
				return zi
			end
		end
		return nil
	end

	local function getSpeed(car)
		local ok, v = pcall(function() return car:GetSpeed() end)
		if ok and type(v) == "number" then return v end
		return nil
	end

	------------------------------------------------------------------------
	-- блокировка управления (как в PayNSpray - через Lock)
	------------------------------------------------------------------------
	local function lockCar(car)
		local ok = pcall(function() car:Lock(true) end)
		if not ok then
			print("[SWAP] Lock(true) failed\n")
		end
		return ok
	end

	local function unlockCar(car)
		local ok = pcall(function() car:Lock(false) end)
		if not ok then
			print("[SWAP] Lock(false) failed\n")
		end
		return ok
	end

	------------------------------------------------------------------------
	-- состояние автомата:
	-- IDLE -> FADEOUT -> SWAP -> FADEIN -> IDLE
	------------------------------------------------------------------------
	local ST = {
		state        = "IDLE",  -- текущее состояние
		timer        = 0.0,     -- секунд в текущем состоянии
		oldCar       = nil,     -- машина, которую меняем (на время FADEOUT)
		zoneIdx      = 0,       -- номер зоны, в которой сработали (для лога)
		zoneCooldown = {},      -- zoneIndex -> оставшиеся секунды блокировки

		-- трекинг гудков (как в StreetRace: состояние кнопки + счётчик)
		hornCount   = 0,
		hornWasDown = false,
	}

	local SPEED_STOP_EPS = 0.1  -- скорость ниже этого = машина стоит (как в PnS)

	------------------------------------------------------------------------
	-- выбор точки спавна: случайная точка внутри зоны, не совпадающая
	-- с местом старой машины и не занятая другими машинами
	------------------------------------------------------------------------
	local MIN_CLEAR_DIST = 8.0   -- минимум от старой машины (примерно две длины авто)
	local PICK_RADIUS    = 4.0   -- радиус проверки "не стоит ли кто-то в точке"
	local MAX_PICK_TRIES = 40    -- попыток найти чистую точку


	local function showMessage(text)
		local ok, err = pcall(function()
			gameHUD:ShowScreenMessage(text, COMMON_MSG_SHOW_TIME)
		end)
		if not ok then
			print("[SR] ShowScreenMessage failed: " .. tostring(err) .. "\n")
		end
	end

	local function showDebugMessage(text)
		if DEBUG_MODE then
			text = string.format( "[DEBUG]: %s", tostring(text))
			local ok, err = pcall(function()
				gameHUD:ShowScreenMessage(text, DEBUG_MSG_SHOW_TIME)
			end)
			if not ok then
				print("[SR] ShowScreenMessage failed: " .. tostring(err) .. "\n")
			end
		end

	end

	local function isSpotClear(pos, oldPos)
		-- не слишком близко к старой машине
		if distance(pos, oldPos) < MIN_CLEAR_DIST then
			return false
		end
		-- в самой точке не стоит другая машина (приём из Zap: QueryObjects)
		local ok, carsAround = pcall(function()
			return objects:QueryObjects(PICK_RADIUS, pos,
				function(obj) return obj:GetType() == GO_CAR end)
		end)
		if ok and type(carsAround) == "table" and #carsAround > 0 then
			return false
		end
		return true
	end

	local function pickSpotInZone(zone, oldPos)
		-- границы квада по X и Z
		local minX, maxX = math.huge, -math.huge
		local minZ, maxZ = math.huge, -math.huge
		for _, p in ipairs(zone) do
			minX = math.min(minX, p[1])
			maxX = math.max(maxX, p[1])
			minZ = math.min(minZ, p[2])
			maxZ = math.max(maxZ, p[2])
		end

		for _ = 1, MAX_PICK_TRIES do
			local x = minX + (maxX - minX) * math.random()
			local z = minZ + (maxZ - minZ) * math.random()
			if pointInQuad(x, z, zone) then
				local cand = vec3(x, oldPos.y, z)
				if isSpotClear(cand, oldPos) then
					return cand
				end
			end
		end
		return nil
	end




	------------------------------------------------------------------------
	-- сама замена: старая машина остаётся стоять, новая спавнится в зоне
	------------------------------------------------------------------------
	local function doSpawn(car)
		if car == nil then
			print("[SWAP] swap aborted: no player car\n")
			return
		end


		-- запоминаем позицию старой машины (высота нужна для точки спавна)
		local okP, oldPos = pcall(function() return car:GetOrigin() end)
		if not okP or oldPos == nil then
			print("[SWAP] swap aborted: no origin\n")
			return
		end

		-- старую машину не трогаем: пусть стоит на месте,
		-- только снимаем блокировку управления
		if UNLOCK_THE_CAR == true then
			-- Нужно чтобы нельзя было заставить старую машину бесконечно двигаться(как будто залипла клавиша)
			unlockCar(car)			
		end


		-- ищем точку спавна внутри зоны срабатывания
		local spawnPos = nil
		if ST.zoneIdx ~= nil and S.Zones[ST.zoneIdx] ~= nil then
			spawnPos = pickSpotInZone(S.Zones[ST.zoneIdx], oldPos)
		end

		-- резерв: если зона вся занята - рядом со старой машиной вдоль её носа
		if spawnPos == nil then
			local okF, fwd = pcall(function() return car:GetForwardVector() end)
			if okF and fwd ~= nil then
				spawnPos = oldPos + fwd * (MIN_CLEAR_DIST + 4.0)
			else
				spawnPos = vec3(oldPos.x + MIN_CLEAR_DIST, oldPos.y, oldPos.z)
			end
			print("[SWAP] no clear spot in zone, fallback offset\n")
		end

		-- случайно выбираем модель из списка
		local cars = S.Cars or {}
		local modelName = cars[math.random(#cars)] or cars[1]

		local okNew, newCar = pcall(function()
			return gameses:CreateCar(modelName, CAR_TYPE_NORMAL)
		end)
		if not okNew or newCar == nil then
			print("[SWAP] CreateCar failed: " .. tostring(newCar) .. "\n")
			return
		end

		-- ставим на выбранную точку (до Spawn!), высоту берём у старой машины
		pcall(function() newCar:SetOrigin(spawnPos) end)
		pcall(function() newCar:Spawn() end)
		pcall(function() newCar:Enable(true) end)
		pcall(function() newCar:SetColorScheme(math.random(0, 5)) end)
		pcall(function() gameses:SetPlayerCar(newCar) end)

		print("[SWAP] new car: " .. tostring(modelName) .. " at " ..
			string.format("%.0f:%.0f", spawnPos.x, spawnPos.z) .. "\n")
	end

	------------------------------------------------------------------------
	-- главный апдейт, вызывается схемой каждый кадр
	------------------------------------------------------------------------
	local module = {}

	function module:Update(dt)

		updateTimers(dt) -- пересчитываем таймеры, если они есть

		if S.Enabled == 0 or S.Enabled == false then
			return
		end

		local playerCar = gameses:GetPlayerCar()
		if playerCar == nil then
			return
		end

		local pos = playerCar:GetOrigin()
		local zoneIdx = findZoneAt(pos.x, pos.z)
		local DEBUG_MODE = (S.Debug or 0) >= 1

		-- тикаем кулдауны зон
		for i, t in pairs(ST.zoneCooldown) do
			ST.zoneCooldown[i] = t > dt and (t - dt) or nil
		end

		--------------------------------------------------------------------
		if ST.state == "IDLE" then
			-- счётчик гудков живёт только внутри зоны
			if zoneIdx == nil then
				if ST.hornCount > 0 and DEBUG_MODE then
					print("[SWAP] left zone, horn counter reset\n")
				end
				ST.hornCount = 0
				ST.hornWasDown = false
				return
			end

			-- эта зона недавно срабатывала?
			if ST.zoneCooldown[zoneIdx] ~= nil then
				return
			end

			-- гудки считаем только на стоящей машине (как в PnS)
			local speed = getSpeed(playerCar)
			if speed ~= nil and speed > SPEED_STOP_EPS then
				if ST.hornCount > 0 and DEBUG_MODE then
					print("[SWAP] player moving, horn counter reset\n")
				end
				ST.hornCount = 0
				ST.hornWasDown = false
				return
			end

			-- фронт гудка: считаем только нажатие, а не удержание
			local okCtrl, ctrl = pcall(function() return playerCar:GetControlButtons() end)
			if not okCtrl then
				return
			end
			local hornDown = (ctrl & IN_HORN) ~= 0
			if hornDown and not ST.hornWasDown then
				ST.hornCount = ST.hornCount + 1
				if DEBUG_MODE then
					print("[SWAP] horn press: " .. ST.hornCount .. "\n")
				end
			end
			ST.hornWasDown = hornDown

			-- три гудка - запускаем смену
			if ST.hornCount >= 3 then

				-- если копы на хвосте, не производим SWAP 
				if isPursuitActive(playerCar) and CHECK_ACTIVE_CHASE then
					showMessage(MSG_NOTAIL)
					ST.hornCount = 0
					ST.hornWasDown = false
					return
				end

				-- Проверка локального таймера (как если бы он работал один для всех зон)
				if timers["TIMER_SWAP_COOLDOWN"] ~= nil then
					showMessage(MSG_PLEASE_COMBACK_LATER)
					ST.hornCount = 0
					ST.hornWasDown = false
					return
				end


				ST.hornCount = 0
				ST.hornWasDown = false

				ST.oldCar  = playerCar
				ST.zoneIdx = zoneIdx
				ST.zoneCooldown[zoneIdx] = S.Cooldown
				ST.state   = "FADEOUT"
				ST.timer   = 0.0

				lockCar(playerCar)                          -- управление выключено
				-- pcall(function() gameHUD:FadeIn(true, S.FadeTime) end)  -- экран гаснет

				print("[SWAP] 3 horns in zone " .. zoneIdx .. ", fading out\n")
			end

		--------------------------------------------------------------------
		elseif ST.state == "FADEOUT" then
			-- ждём, пока экран догаснет
			ST.timer = ST.timer + dt
			if ST.timer >= S.FadeWait then
				ST.state = "SWAP"
			end

		--------------------------------------------------------------------
		elseif ST.state == "SWAP" then
			-- заменяем машину, проявляем экран
			doSpawn(gameses:GetPlayerCar())
			ST.timer = 0.0
			pcall(function() gameHUD:FadeIn(false, S.FadeTime) end)
			ST.state = "FADEIN"

		--------------------------------------------------------------------
		elseif ST.state == "FADEIN" then
			-- ждём, пока экран проявится, потом возвращаем управление
			ST.timer = ST.timer + dt
			if ST.timer >= S.FadeTime then
				local car = gameses:GetPlayerCar()
				if car ~= nil then
					unlockCar(car)
				end
				ST.state = "IDLE"
				print("[SWAP] done\n")
				-- startNamedTimer("TIMER_SWAP_COOLDOWN", SWAP_COOLDOWN)
			end
		end
	end

	------------------------------------------------------------------------
	-- деинициализация: сбрасываем автомат и на всякий случай разлочиваем
	------------------------------------------------------------------------
	function module:DeInit()
		local car = gameses:GetPlayerCar()
		if car ~= nil then
			unlockCar(car)
		end
		ST.state = "IDLE"
	end

	return module
end
