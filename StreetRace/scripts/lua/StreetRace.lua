-- ============================================================================
-- Street Race 0.0.2 + мягкое выбывание + лидер + страж игрока + ротация
-- персональностей + максимальный разгон соперника + диагностика повторной
-- конвертации
-- Уличные гонки: игрок стоит и трижды сигналит -> ближайшая стоящая машина
-- становится соперником. Отсчёт 3-2-1-Go, маршрут из чекпоинтов.
-- Маркер маршрута: точка на карте + указатель направления (механизм
-- gameHUD:AddMapTargetPoint из CheckpointGame).
--
-- ДОБАВЛЕНО:
--  1. МЯГКОЕ ВЫБЫВАНИЕ: деспавн соперника не отменяет гонку - игрок едет один.
--     Отмена осталась для застрявшего соперника и застрявшего игрока.
--  2. Индикация лидера: сравнение по номеру чекпоинта, затем по дистанции.
--     Сообщения только при смене лидера + стартовое объявление.
--  3. Страж игрока: стоит 5 секунд -> Race aborted.
--  4. Ротация персональностей соперника: racer -> gangster -> cop по кругу.
--  5. Максимальный разгон соперника: RivalTorqueScale + RivalMaxSpeed.
--  6. НОВОЕ: вчерашний соперник исключается из поиска (гипотеза: после
--     cleanup машина остаётся без рабочего AI), пошаговый лог конвертации
--     и возврата в трафик.
-- ============================================================================

local DEFAULTS = {
	StartRadius         = 15.0,   -- радиус поиска соперника, метры
	FinishRadius        = 5.0,    -- радиус финиша, метры
	CheckpointRadius    = 25.0,   -- радиус чекпоинта, если у точки радиус не задан
	CountdownStep       = 1.0,    -- секунды между сообщениями отсчёта
	MessageTime         = 2.5,    -- сколько секунд висит сообщение
	JumpStartSpeed      = 0.5,    -- м/с: порог "игрок тронулся с места"
	RivalSpeedEps       = 0.1,    -- м/с: порог "машина стоит на месте"
	RivalStuckTime      = 8.0,    -- секунд: соперник не едет вовсе -> отмена гонки
	CheckpointStuckTime = 3.0,    -- секунд: соперник застрял у чекпоинта -> пропустить
	PlayerStuckTime     = 5.0,    -- секунд: игрок стоит -> отмена гонки

	RaceLengthShort  = true,      -- гонка из 1 точки
	RaceLengthMedium = true,      -- гонка из 2 точек
	RaceLengthLong   = true,      -- гонка из 3 точек

	LeadMsgCooldown    = 3.0,     -- сек между сообщениями о лидере
	LeadAnnounceDelay  = 1.2,     -- задержка стартового объявления лидера
	ShowInitialLead    = true,    -- показывать стартовый статус лидера

	-- ротация персональностей соперника по номеру гонки
	RivalPersonalities = { "racer", "gangster", "cop" },

	RivalTorqueScale   = 2.0,     -- множитель тяги соперника
	RivalMaxSpeed      = 300.0,   -- потолок скорости соперника

	-- чекпоинты из миссий: { позиция, радиус }; радиус 0 = финиш (FinishRadius)
	RacePoints = {
		{ vec3( -64.00,  0.54,  33.28), 15.0 },
		{ vec3(  95.68,  3.14, 340.60), 15.0 },
		{ vec3(  95.12,  4.63, 551.80), 20.0 },
		{ vec3( 340.25, 15.13, 499.15), 15.0 },
		{ vec3( 598.41,  0.64, 400.80), 15.0 },
		{ vec3( 390.01,  4.64, 437.59), 0.0  },
		{ vec3( 140.00,  5.95, 670.00), 15.0 },
		{ vec3(  96.00,  3.05, 467.00), 15.0 },
		{ vec3( 339.00, 10.44, 437.00), 15.0 },
		{ vec3( 308.00,  0.34, 272.00), 15.0 },
		{ vec3( 439.00,  8.96, 500.00), 15.0 },
		{ vec3( 340.00, 17.83, 770.00), 0.0  },
	},
}

-- ============================================================================
-- Фабрика модуля: ModInit вызывает StreetRace { Settings = ... }
-- ============================================================================

return function(userSettings)

	------------------------------------------------------------------------
	-- настройки
	------------------------------------------------------------------------
	local Settings = {}
	for k, v in pairs(DEFAULTS) do
		Settings[k] = v
	end
	for k, v in pairs(userSettings or {}) do
		Settings[k] = v
	end

	-- ПЕРЕОПРЕДЕЛЕНИЕ ОТЛАДКИ.
	-- true  = Debug включается принудительно, независимо от ModInit.lua
	-- false = управлять Debug из ModInit.lua, как раньше
	local DEBUG_OVERRIDE = true

	if DEBUG_OVERRIDE then
		Settings.Debug = true
	end

	print(string.format(
		"[SR] Settings after init: Enabled=%s Debug=%s StartRadius=%g short=%s medium=%s long=%s personalities=%s\n",
		tostring(Settings.Enabled), tostring(Settings.Debug),
		Settings.StartRadius,
		tostring(Settings.RaceLengthShort), tostring(Settings.RaceLengthMedium), tostring(Settings.RaceLengthLong),
		tostring(#(Settings.RivalPersonalities or {}))))

	------------------------------------------------------------------------
	-- состояние гонки
	------------------------------------------------------------------------
	local RACE = {
		state          = "IDLE",  -- IDLE -> COUNTDOWN -> RACING -> IDLE
		hornCount      = 0,
		hornWasDown    = false,
		countdownTimer = 0.0,
		countdownShown = 0,
		rival          = nil,     -- nil, если соперник выбыл - гонка продолжается
		rivalStats     = nil,
		route          = nil,     -- массив точек маршрута
		playerIdx      = 0,       -- текущий чекпоинт игрока
		rivalIdx       = 0,       -- текущий чекпоинт соперника
		stuckTime      = 0.0,     -- сколько секунд соперник стоит
		playerStuck    = 0.0,     -- сколько секунд стоит игрок
		markerHandle   = nil,     -- хэндл точки-цели на карте

		-- лидерство: 1 - ведёт игрок, -1 - соперник, 0 - не определено
		leadState        = 0,
		leadAnnounced    = false, -- стартовое объявление уже показано
		leadPendingTimer = 0.0,   -- таймер задержки стартового объявления
		leadMsgCooldown  = 0.0,   -- кулдаун сообщений о смене лидера

		-- диагностика
		despawnGuard   = nil,     -- имя сработавшего флага удержания (или nil)
		startTime      = 0.0,     -- секунд с начала гонки
		lastRivalDist  = -1.0,    -- последняя измеренная дистанция до соперника
		lastRivalPos   = nil,     -- последняя известная позиция соперника
		lastDistLog    = 0.0,     -- таймер периодического лога дистанции

		-- ротация персональностей
		raceNumber     = 0,       -- номер начавшейся гонки (инкремент на "Go")
	}

	-- соперник предыдущей гонки - исключается из поиска в следующей
	local prevRivalRef = nil

	------------------------------------------------------------------------
	-- допрос API: геттеры скорости, имени и водителя
	------------------------------------------------------------------------
	local speedGetter, speedIsVector, speedLengthFunc = nil, false, nil

	local function probeSpeedGetter(car)
		local candidates = { "GetSpeed", "GetVelocity", "GetLinearVelocity", "GetVelocityLength" }
		for _, name in ipairs(candidates) do
			local ok, res = pcall(function() return car[name](car) end)
			if ok then
				if type(res) == "number" then
					speedGetter, speedIsVector = name, false
					print("[SR] speed getter found: " .. name .. "\n")
					return
				end
				for _, lenName in ipairs({ "GetLength", "Length" }) do
					local okL, len = pcall(function() return res[lenName](res) end)
					if okL and type(len) == "number" then
						speedGetter, speedIsVector, speedLengthFunc = name, true, lenName
						print("[SR] speed getter found: " .. name .. ":" .. lenName .. "\n")
						return
					end
				end
			end
		end
		print("[SR] no speed getter found\n")
	end

	local nameGetter = nil

	local function probeNameGetter(car)
		local candidates = { "GetName", "GetCarName", "GetModelName", "GetTypeName" }
		for _, name in ipairs(candidates) do
			local ok, res = pcall(function() return car[name](car) end)
			if ok and type(res) == "string" then
				nameGetter = name
				print("[SR] name getter: " .. name .. "\n")
				return
			end
		end
		print("[SR] no name getter found\n")
	end

	local driverGetter, driverKind = nil, nil

	local function probeDriverGetter(car)
		local candidates = {
			{ name = "GetDriver",        kind = "object"  },
			{ name = "HasDriver",        kind = "boolean" },
			{ name = "IsDriven",         kind = "boolean" },
			{ name = "GetOccupantCount", kind = "number"  },
		}
		for _, cand in ipairs(candidates) do
			local ok, res = pcall(function() return car[cand.name](car) end)
			if ok and res ~= nil and type(res) ~= "function" then
				driverGetter, driverKind = cand.name, cand.kind
				print("[SR] driver getter found: " .. cand.name .. "\n")
				return
			end
		end
		print("[SR] no driver getter found - driver filter disabled\n")
	end

	local function getSpeed(car)
		if speedGetter == nil then
			return nil
		end
		local ok, res = pcall(function() return car[speedGetter](car) end)
		if not ok then
			return nil
		end
		if speedIsVector then
			local okL, len = pcall(function() return res[speedLengthFunc](res) end)
			return okL and len or nil
		end
		return type(res) == "number" and res or nil
	end

	local function getName(car)
		if nameGetter == nil then
			return "?"
		end
		local ok, res = pcall(function() return car[nameGetter](car) end)
		return ok and tostring(res) or "?"
	end

	-- есть ли у машины водитель; если геттер не найден - пропускаем всех
	local function hasDriver(car)
		if driverGetter == nil then
			return true
		end
		local ok, res = pcall(function() return car[driverGetter](car) end)
		if not ok then
			return true
		end
		if driverKind == "boolean" then
			return res == true
		elseif driverKind == "number" then
			return (tonumber(res) or 0) > 0
		else
			return res ~= nil
		end
	end

	------------------------------------------------------------------------
	-- допрос API: запрос машин вокруг точки
	------------------------------------------------------------------------
	local goCarReported = false

	local function reportGoCar()
		if not goCarReported then
			goCarReported = true
			print("[SR] GO_CAR = " .. tostring(GO_CAR) .. "\n")
		end
	end

	local function safeGetType(obj)
		local ok, t = pcall(function() return obj:GetType() end)
		return ok and t or nil
	end

	local queryVariant = nil

	local function tryQuery(radius, pos, filter)
		local attempts = {
			function() return objects:QueryObjects(radius, pos, filter) end,
			function() return objects:QueryObjects(pos, radius, filter) end,
			function() return objects:QueryObjects(radius, pos) end,
		}

		if queryVariant then
			local ok, res = pcall(attempts[queryVariant])
			if ok then
				return res
			end
			queryVariant = nil
		end

		for i, attempt in ipairs(attempts) do
			local ok, res = pcall(attempt)
			if ok and res ~= nil then
				queryVariant = i
				print("[SR] query variant OK: " .. i .. "\n")
				return res
			else
				print("[SR] query variant " .. i .. " failed: " .. tostring(res) .. "\n")
			end
		end
		return nil
	end

	------------------------------------------------------------------------
	-- запрет деспавна соперника: пробники флагов удержания.
	-- Индексация несуществующего поля у машинных объектов бросает исключение,
	-- поэтому каждый доступ - внутри pcall-функции.
	------------------------------------------------------------------------
	local DESPAWN_GUARD_METHODS = {
		"SetPersistent", "SetUnremovable", "SetNeverDespawn",
		"SetKeepAlive", "SetDespawnDisabled",
	}

	local function applyDespawnGuard(car)
		if RACE.despawnGuard ~= nil then
			return -- уже включён
		end
		if car == nil then
			return
		end
		for _, name in ipairs(DESPAWN_GUARD_METHODS) do
			local okFn, fn = pcall(function() return car[name] end)
			if okFn and type(fn) == "function" then
				local okCall = pcall(fn, car, true)
				if okCall then
					RACE.despawnGuard = name
					print("[SR] despawn guard: " .. name .. "\n")
					return
				end
			end
		end
		print("[SR] despawn guard: none available\n")
	end

	local function removeDespawnGuard(car)
		local name = RACE.despawnGuard
		RACE.despawnGuard = nil
		if name == nil or car == nil then
			return
		end
		pcall(function() car[name](car, false) end)
	end

	------------------------------------------------------------------------
	-- форвард-объявления: abortRace и cleanupRival вызывают resetRace,
	-- а сама abortRace - showMessage; они определяются ниже по файлу
	------------------------------------------------------------------------
	local resetRace
	local showMessage

	------------------------------------------------------------------------
	-- отмена с диагностикой - причина всегда в логе
	-- (для застрявшего соперника и застрявшего игрока)
	------------------------------------------------------------------------
	local function abortRace(reason)
		print(string.format(
			"[SR] RACE ABORTED: %s | time=%.1fs | last dist=%.1fm\n",
			tostring(reason),
			RACE.startTime,
			RACE.lastRivalDist))

		resetRace()
		showMessage("Race aborted")
	end

	------------------------------------------------------------------------
	-- поиск соперника: ближайшая стоящая живая машина с водителем, без погони,
	-- не совпадающая с соперником предыдущей гонки
	------------------------------------------------------------------------
	local function findRival(playerPos)
		local playerCar = gameses:GetPlayerCar()
		if playerCar == nil then
			return nil
		end

		reportGoCar()

		local found = tryQuery(Settings.StartRadius, playerPos, function(obj)
			return safeGetType(obj) == GO_CAR
		end)

		if found == nil then
			print("[SR] all query variants failed\n")
			return nil
		end

		if Settings.Debug then
			print("[SR] cars in radius: " .. tostring(#found) .. "\n")
		end

		local best, bestDist = nil, Settings.StartRadius
		for i, obj in ipairs(found) do
			local okCast, car = pcall(function() return obj:Cast("CCar") end)
			if not okCast or car == nil then
				if Settings.Debug then
					print("[SR]  cand " .. i .. ": cast to CCar failed\n")
				end
			else
				local name    = getName(car)
				local speed   = getSpeed(car)
				local drv     = hasDriver(car)
				local okP, pursued = pcall(function() return car:GetPursuedCopCount() end)
				pursued = okP and pursued or 0
				local okA, alive = pcall(function() return car:IsAlive() end)
				alive = okA and alive or false
				local okD, d = pcall(function() return distance(car:GetOrigin(), playerPos) end)
				if not okD then
					d = -1
				end

				local isPrev = (car == prevRivalRef)

				if Settings.Debug then
					print(string.format("[SR]  cand %d: name='%s' speed=%s drv=%s pursued=%s alive=%s dist=%.1f prev=%s\n",
						i, name, tostring(speed), tostring(drv), tostring(pursued), tostring(alive), d, tostring(isPrev)))
				end

				if car ~= playerCar
					and not isPrev
					and alive
					and drv
					and speed ~= nil and speed <= Settings.RivalSpeedEps
					and pursued == 0
					and d >= 0 and d < bestDist
				then
					best, bestDist = car, d
				end
			end
		end

		if best == nil and Settings.Debug then
			print("[SR] no candidate passed filters\n")
		end
		return best
	end

	------------------------------------------------------------------------
	-- радиус чекпоинта: из точки или общий; 0/nil = финиш
	------------------------------------------------------------------------
	local function targetRadius(index)
		local point = RACE.route[index]
		local r = point[2]
		if r == nil or r <= 0 then
			if index == #RACE.route then
				return Settings.FinishRadius
			end
			return Settings.CheckpointRadius
		end
		return r
	end

	------------------------------------------------------------------------
	-- построение маршрута: уникальные точки, длины - по включённым типам
	------------------------------------------------------------------------
	local function buildRoute(playerPos, rivalPos)
		local lengths = {}
		if Settings.RaceLengthShort then
			table.insert(lengths, 1)
		end
		if Settings.RaceLengthMedium then
			table.insert(lengths, 2)
		end
		if Settings.RaceLengthLong then
			table.insert(lengths, 3)
		end
		if #lengths == 0 then
			print("[SR] all race lengths disabled, race denied\n")
			return nil
		end
		local wanted = lengths[math.random(#lengths)]

		local used = {}
		local route = {}
		for i = 1, wanted do
			local best, bestScore, bestIdx = nil, -1, nil
			for j, point in ipairs(Settings.RacePoints) do
				if not used[j] then
					local ok, score = pcall(function()
						if i == 1 then
							return distance(point[1], playerPos) + distance(point[1], rivalPos)
						end
						return distance(point[1], route[#route][1])
					end)
					if ok and score > bestScore then
						best, bestScore, bestIdx = point, score, j
					end
				end
			end
			if bestIdx == nil then
				break
			end
			used[bestIdx] = true
			table.insert(route, best)
		end

		if #route == 0 then
			return nil
		end
		return route
	end

	------------------------------------------------------------------------
	-- маркер маршрута: точка на карте + указатель направления
	-- (механизм из CheckpointGame.Checkpoint:Enable/Disable)
	------------------------------------------------------------------------
	local function disableMarker()
		if RACE.markerHandle == nil then
			return
		end
		pcall(function()
			gameHUD:RemoveTrackingObject(RACE.markerHandle)
		end)
		RACE.markerHandle = nil
	end

	local function enableMarker(pos)
		disableMarker()
		local ok, handle = pcall(function() return gameHUD:AddMapTargetPoint(pos) end)
		if ok then
			RACE.markerHandle = handle
		else
			RACE.markerHandle = nil
			print("[SR] AddMapTargetPoint failed: " .. tostring(handle) .. "\n")
		end
	end

	-- маркер всегда на текущей цели игрока
	local function syncMarker()
		if RACE.route == nil or RACE.playerIdx < 1 then
			disableMarker()
			return
		end
		enableMarker(RACE.route[RACE.playerIdx][1])
	end

	------------------------------------------------------------------------
	-- отладочный маркер в мире (DbgText3D), вызывать каждый кадр
	------------------------------------------------------------------------
	local function drawDebugMarker()
		if not Settings.Debug or RACE.route == nil or RACE.playerIdx < 1 then
			return
		end
		local pos = RACE.route[RACE.playerIdx][1]
		local label = "FINISH"
		if RACE.playerIdx < #RACE.route then
			label = string.format("CP %d/%d", RACE.playerIdx, #RACE.route)
		end
		local ok, err = pcall(function()
			DbgText3D():Text(label):Position(pos)
		end)
		if not ok and not RACE.markerWarned then
			RACE.markerWarned = true
			print("[SR] DbgText3D failed: " .. tostring(err) .. "\n")
		end
	end

	------------------------------------------------------------------------
	-- сообщения
	------------------------------------------------------------------------
	function showMessage(text)
		local ok, err = pcall(function()
			gameHUD:ShowScreenMessage(text, Settings.MessageTime)
		end)
		if not ok then
			print("[SR] ShowScreenMessage failed: " .. tostring(err) .. "\n")
		end
	end

	------------------------------------------------------------------------
	-- соперник: перевод в гонщика и обратно в трафик
	-- (с пошаговым логом каждого вызова - диагностика повторной конвертации)
	------------------------------------------------------------------------
	local function convertRivalToRacer(rival)
		local stats = {
			torqueScaleSaved  = 1.0,
			maxSpeedSaved     = nil,
			handlingTypeSaved = nil,
		}
		do
			local ok, v = pcall(function() return rival:GetTorqueScale() end)
			if ok then stats.torqueScaleSaved = v end
			ok, v = pcall(function() return rival:GetMaxSpeed() end)
			if ok then stats.maxSpeedSaved = v end
			ok, v = pcall(function() return rival:GetHandlingType() end)
			if ok then stats.handlingTypeSaved = v end
		end
		RACE.rivalStats = stats

		print(string.format(
			"[SR] convert: saved torque=%s maxSpeed=%s handling=%s\n",
			tostring(stats.torqueScaleSaved), tostring(stats.maxSpeedSaved), tostring(stats.handlingTypeSaved)))

		-- убираем обычный трафик-AI
		local okRm, errRm = pcall(function() rival:RemoveComponent(TrafficAIComponent) end)
		print(string.format("[SR] convert: remove TrafficAI ok=%s err=%s\n",
			tostring(okRm), tostring(errRm)))

		-- вешаем активную жизнь: едет по маршруту и останавливается на финише
		local okAdd, ai = pcall(function() return rival:AddComponent(ActiveLifeAIComponent) end)
		print(string.format("[SR] convert: add ActiveLifeAI ok=%s ai=%s\n",
			tostring(okAdd), tostring(ai)))

		if not okAdd then
			print("[SR] rival AI setup failed: add component\n")
			return false
		end
		if ai == nil then
			print("[SR] rival AI setup failed: AddComponent returned nil\n")
			return false
		end

		-- персональность по номеру гонки
		local persList = Settings.RivalPersonalities or {}
		local persName = persList[(RACE.raceNumber - 1) % #persList + 1] or "racer"
		print(string.format("[SR] rival personality: %s (race #%d)\n", persName, RACE.raceNumber))

		local okP1, errP1 = pcall(function() ai:SetPersonalityType(persName) end)
		print(string.format("[SR] convert: SetPersonalityType(%s) ok=%s err=%s\n",
			persName, tostring(okP1), tostring(errP1)))

		local okT, errT = pcall(function() ai:SetTargetPosition(RACE.route[1][1]) end)
		print(string.format("[SR] convert: SetTargetPosition ok=%s err=%s\n",
			tostring(okT), tostring(errT)))

		local okB, errB = pcall(function() ai:SetBehaviourType(AI_BEHAVIOUR_STOP_AT_POSITION) end)
		print(string.format("[SR] convert: SetBehaviourType ok=%s err=%s\n",
			tostring(okB), tostring(errB)))

		-- разгон соперника
		local okTor, errTor = pcall(function() rival:SetTorqueScale(Settings.RivalTorqueScale) end)
		print(string.format("[SR] convert: SetTorqueScale(%g) ok=%s err=%s\n",
			Settings.RivalTorqueScale, tostring(okTor), tostring(errTor)))

		local okSpd, errSpd = pcall(function() rival:SetMaxSpeed(Settings.RivalMaxSpeed) end)
		print(string.format("[SR] convert: SetMaxSpeed(%g) ok=%s err=%s\n",
			Settings.RivalMaxSpeed, tostring(okSpd), tostring(errSpd)))

		return true
	end

	local function cleanupRival()
		local rival = RACE.rival
		RACE.rival = nil

		if rival == nil then
			return
		end
		if not objects:IsValidObject(rival) then
			RACE.rivalStats = nil
			RACE.despawnGuard = nil -- объекта больше нет, снимать флаг нечем
			return
		end

		-- запоминаем: эту машину не берём в следующую гонку
		prevRivalRef = rival

		-- снимаем флаг удержания до возврата в трафик
		removeDespawnGuard(rival)

		local okGet, ai = pcall(function() return rival:GetComponent(ActiveLifeAIComponent) end)
		print(string.format("[SR] cleanup: GetComponent(ActiveLifeAI) ok=%s ai=%s\n",
			tostring(okGet), tostring(ai)))

		if okGet and ai ~= nil then
			local okRst, errRst = pcall(function() ai:ResetTarget() end)
			print(string.format("[SR] cleanup: ResetTarget ok=%s err=%s\n",
				tostring(okRst), tostring(errRst)))
		end

		local okRmA, errRmA = pcall(function() rival:RemoveComponent(ActiveLifeAIComponent) end)
		print(string.format("[SR] cleanup: remove ActiveLifeAI ok=%s err=%s\n",
			tostring(okRmA), tostring(errRmA)))

		local okAddT, errAddT = pcall(function() rival:AddComponent(TrafficAIComponent) end)
		print(string.format("[SR] cleanup: add TrafficAI ok=%s err=%s\n",
			tostring(okAddT), tostring(errAddT)))

		if RACE.rivalStats ~= nil then
			pcall(function() rival:SetTorqueScale(RACE.rivalStats.torqueScaleSaved) end)
			if RACE.rivalStats.maxSpeedSaved ~= nil then
				pcall(function() rival:SetMaxSpeed(RACE.rivalStats.maxSpeedSaved) end)
			end
			if RACE.rivalStats.handlingTypeSaved ~= nil then
				pcall(function() rival:SetHandlingType(RACE.rivalStats.handlingTypeSaved) end)
			end
		end
		RACE.rivalStats = nil
	end

	------------------------------------------------------------------------
	-- сброс состояния гонки (используется abortRace и завершениями)
	------------------------------------------------------------------------
	function resetRace()
		disableMarker()
		cleanupRival()
		RACE.state = "IDLE"
		RACE.hornCount = 0
		RACE.hornWasDown = false
		RACE.countdownTimer = 0.0
		RACE.countdownShown = 0
		RACE.route = nil
		RACE.playerIdx = 0
		RACE.rivalIdx = 0
		RACE.stuckTime = 0.0
		RACE.playerStuck = 0.0
		RACE.startTime = 0.0
		RACE.lastRivalDist = -1.0
		RACE.lastRivalPos = nil
		RACE.lastDistLog = 0.0
		RACE.leadState = 0
		RACE.leadAnnounced = false
		RACE.leadPendingTimer = 0.0
		RACE.leadMsgCooldown = 0.0
	end

	------------------------------------------------------------------------
	-- инициализация: допрос API на машине игрока
	------------------------------------------------------------------------
	local playerCarNow = nil
	pcall(function()
		playerCarNow = gameses:GetPlayerCar()
	end)
	if playerCarNow ~= nil then
		probeSpeedGetter(playerCarNow)
		probeNameGetter(playerCarNow)
		probeDriverGetter(playerCarNow)
	else
		print("[SR] player car not ready yet at init\n")
	end

	------------------------------------------------------------------------
	-- главный апдейт, вызывается схемой каждый кадр
	------------------------------------------------------------------------
	local module = {}

	function module:Update(dt)
		if Settings.Enabled == 0 or Settings.Enabled == false then
			return
		end

		local playerCar = gameses:GetPlayerCar()
		if playerCar == nil then
			return
		end

		if playerCarNow ~= playerCar then
			playerCarNow = playerCar
			if speedGetter == nil then
				probeSpeedGetter(playerCar)
			end
			if nameGetter == nil then
				probeNameGetter(playerCar)
			end
			if driverGetter == nil then
				probeDriverGetter(playerCar)
			end
		end

		--------------------------------------------------------------------
		if RACE.state == "IDLE" then
			local speed = getSpeed(playerCar)
			if speed == nil or speed > Settings.RivalSpeedEps then
				if RACE.hornCount > 0 and Settings.Debug then
					print("[SR] player moved, horn counter reset\n")
				end
				RACE.hornCount = 0
				RACE.hornWasDown = false
				return
			end

			local okCtrl, ctrl = pcall(function() return playerCar:GetControlButtons() end)
			if not okCtrl then
				return
			end
			local hornDown = (ctrl & IN_HORN) ~= 0
			if hornDown and not RACE.hornWasDown then
				RACE.hornCount = RACE.hornCount + 1
				if Settings.Debug then
					print("[SR] horn press: " .. RACE.hornCount .. "\n")
				end
			end
			RACE.hornWasDown = hornDown

			if RACE.hornCount >= 3 then
				RACE.hornCount = 0

				local okP, pursued = pcall(function() return playerCar:GetPursuedCopCount() end)
				if okP and pursued ~= nil and pursued > 0 then
					if Settings.Debug then
						print("[SR] pursuit active, race denied\n")
					end
					return
				end

				local rival = findRival(playerCar:GetOrigin())
				if rival == nil then
					if Settings.Debug then
						print("[SR] no idle rival in radius\n")
					end
					return
				end

				local route = buildRoute(playerCar:GetOrigin(), rival:GetOrigin())
				if route == nil then
					return
				end

				RACE.rival = rival
				RACE.route = route
				RACE.playerIdx = 1
				RACE.rivalIdx = 1
				RACE.countdownTimer = 0.0
				RACE.countdownShown = 1
				RACE.state = "COUNTDOWN"

				-- запрещаем деспавн соперника на всё время гонки
				applyDespawnGuard(rival)

				-- маркер маршрута: точка на карте + указатель направления
				syncMarker()

				showMessage("3")
				if Settings.Debug then
					print(string.format("[SR] race started, rival: %s, route: %d points\n",
						getName(rival), #route))
					for i, point in ipairs(route) do
						print(string.format("[SR]   point %d: (%.1f, %.1f, %.1f) r=%s\n",
							i, point[1].x, point[1].y, point[1].z, tostring(point[2])))
					end
				end
			end

		--------------------------------------------------------------------
		elseif RACE.state == "COUNTDOWN" then
			drawDebugMarker()

			local speed = getSpeed(playerCar)
			if speed ~= nil and speed > Settings.JumpStartSpeed then
				resetRace()
				showMessage("Jump start - you lose...")
				if Settings.Debug then
					print("[SR] jump start detected\n")
				end
				return
			end

			-- трекинг соперника во время отсчёта
			if RACE.rival ~= nil then
				local okV, valid = pcall(function() return objects:IsValidObject(RACE.rival) end)
				if okV and valid then
					local okD, d = pcall(function()
						return distance(RACE.rival:GetOrigin(), playerCar:GetOrigin())
					end)
					if okD then
						RACE.lastRivalDist = d
						RACE.lastRivalPos = RACE.rival:GetOrigin()
					end
				else
					-- МЯГКОЕ ВЫБЫВАНИЕ: соперник деспавнулся в отсчёте -
					-- гонка продолжается, игрок едет маршрут один
					print(string.format(
						"[SR] rival despawned during countdown (last dist %.1fm) - retiring, player leads until finish\n",
						RACE.lastRivalDist))
					cleanupRival()
					RACE.leadState = 1
					showMessage("You are leading now...")
				end
			end

			RACE.countdownTimer = RACE.countdownTimer + dt

			while RACE.countdownShown <= 3 and RACE.countdownTimer >= Settings.CountdownStep * (RACE.countdownShown) do
				RACE.countdownShown = RACE.countdownShown + 1
				if RACE.countdownShown <= 3 then
					showMessage(tostring(4 - RACE.countdownShown))
				else
					showMessage("Go go go!!!")

					-- номер гонки тратится только на реальном старте
					RACE.raceNumber = RACE.raceNumber + 1

					if RACE.rival ~= nil and objects:IsValidObject(RACE.rival) then
						local ok = convertRivalToRacer(RACE.rival)
						if not ok then
							resetRace()
							return
						end
					elseif RACE.rival ~= nil then
						-- невалиден прямо на старте: выбывает, гонка продолжается
						print("[SR] rival invalid at Go - retiring, player leads until finish\n")
						cleanupRival()
						RACE.leadState = 1
						showMessage("You are leading now...")
					end
					-- если RACE.rival == nil (выбыл в отсчёте) - просто едем один

					-- стартовое объявление лидера с задержкой
					RACE.leadPendingTimer = Settings.LeadAnnounceDelay
					RACE.leadAnnounced = false

					RACE.stuckTime = 0.0
					RACE.playerStuck = 0.0
					RACE.state = "RACING"
				end
			end

		--------------------------------------------------------------------
		elseif RACE.state == "RACING" then
			drawDebugMarker()

			local playerPos = playerCar:GetOrigin()

			----------------------------------------------------------------
			-- МЯГКОЕ ВЫБЫВАНИЕ: деспавн соперника не отменяет гонку
			----------------------------------------------------------------
			if RACE.rival ~= nil then
				local okV, rivalValid = pcall(function() return objects:IsValidObject(RACE.rival) end)
				if not okV or not rivalValid then
					local posStr = "n/a"
					if RACE.lastRivalPos ~= nil then
						local okP, px, py, pz = pcall(function()
							return RACE.lastRivalPos.x, RACE.lastRivalPos.y, RACE.lastRivalPos.z
						end)
						if okP then
							posStr = string.format("(%.1f, %.1f, %.1f)", px or 0, py or 0, pz or 0)
						end
					end
					print(string.format(
						"[SR] rival lost (despawn) at %s, dist %.1fm, time %.1fs - retiring, player leads until finish\n",
						posStr, RACE.lastRivalDist, RACE.startTime))
					cleanupRival()
					RACE.leadState = 1
					showMessage("You are leading now...")
				end
			end

			-- трекинг времени и дистанции (только пока есть соперник)
			RACE.startTime = RACE.startTime + dt
			if RACE.rival ~= nil then
				local okD, dRival = pcall(function() return distance(RACE.rival:GetOrigin(), playerPos) end)
				if okD then
					RACE.lastRivalDist = dRival
					RACE.lastRivalPos = RACE.rival:GetOrigin()
				end
				RACE.lastDistLog = RACE.lastDistLog + dt
				if RACE.lastDistLog >= 2.0 then
					RACE.lastDistLog = 0.0
					print(string.format("[SR] rival dist: %.1fm (elapsed %.1fs)\n",
						RACE.lastRivalDist, RACE.startTime))
				end
			end

			----------------------------------------------------------------
			-- прогресс игрока
			----------------------------------------------------------------
			local okPD, dp = pcall(function() return distance(playerPos, RACE.route[RACE.playerIdx][1]) end)
			if okPD and dp < targetRadius(RACE.playerIdx) then
				if RACE.playerIdx >= #RACE.route then
					-- игрок финишировал
					showMessage("You win!!!")
					print("[SR] race finished: player won\n")
					resetRace()
					return
				end
				RACE.playerIdx = RACE.playerIdx + 1
				showMessage(string.format("Checkpoint %d/%d", RACE.playerIdx, #RACE.route))
				syncMarker()
				if Settings.Debug then
					print("[SR] player -> checkpoint " .. RACE.playerIdx .. "\n")
				end
			end

			----------------------------------------------------------------
			-- страж игрока: стоит 5 секунд -> отмена гонки
			----------------------------------------------------------------
			local playerSpeed = getSpeed(playerCar) or 0
			if playerSpeed <= Settings.RivalSpeedEps then
				RACE.playerStuck = RACE.playerStuck + dt
				if RACE.playerStuck >= Settings.PlayerStuckTime then
					print(string.format("[SR] player stuck for %.1fs\n", RACE.playerStuck))
					abortRace("player stuck")
					return
				end
			else
				RACE.playerStuck = 0.0
			end

			----------------------------------------------------------------
			-- стартовое объявление лидера
			----------------------------------------------------------------
			if RACE.rival ~= nil and Settings.ShowInitialLead and not RACE.leadAnnounced then
				RACE.leadPendingTimer = RACE.leadPendingTimer - dt
				if RACE.leadPendingTimer <= 0 then
					RACE.leadAnnounced = true
					if RACE.leadState == 1 then
						showMessage("You are leading now...")
						print("[SR] initial leadership: player leads\n")
					elseif RACE.leadState == -1 then
						showMessage("You are second, hurry up...")
						print("[SR] initial leadership: rival leads\n")
					end
				end
			end

			----------------------------------------------------------------
			-- сравнение лидеров (только пока есть соперник)
			----------------------------------------------------------------
			if RACE.rival ~= nil then
				local rivalPos = RACE.rival:GetOrigin()
				local newLead = RACE.leadState

				if RACE.playerIdx > RACE.rivalIdx then
					newLead = 1
				elseif RACE.playerIdx < RACE.rivalIdx then
					newLead = -1
				else
					local okCmp, dP = pcall(function()
						return distance(playerPos, RACE.route[RACE.playerIdx][1])
					end)
					local okCmp2, dR = pcall(function()
						return distance(rivalPos, RACE.route[RACE.rivalIdx][1])
					end)
					if okCmp and okCmp2 then
						if dP < dR then
							newLead = 1
						elseif dP > dR then
							newLead = -1
						end
					end
				end

				if newLead ~= RACE.leadState then
					RACE.leadState = newLead
					RACE.leadMsgCooldown = Settings.LeadMsgCooldown
					if newLead == 1 then
						showMessage("You are leading now...")
						print("[SR] leadership: player leads\n")
					elseif newLead == -1 then
						showMessage("You are second, hurry up...")
						print("[SR] leadership: rival leads\n")
					end
				end

				if RACE.leadMsgCooldown > 0 then
					RACE.leadMsgCooldown = RACE.leadMsgCooldown - dt
				end

				----------------------------------------------------------------
				-- прогресс соперника
				----------------------------------------------------------------
				local okRD, dr = pcall(function() return distance(rivalPos, RACE.route[RACE.rivalIdx][1]) end)
				local rivalSpeed = getSpeed(RACE.rival) or 0

				if okRD and dr < targetRadius(RACE.rivalIdx) then
					RACE.stuckTime = 0.0
					if RACE.rivalIdx >= #RACE.route then
						-- соперник финишировал первым
						showMessage("You lost...")
						print("[SR] race finished: rival won\n")
						resetRace()
						return
					end
					RACE.rivalIdx = RACE.rivalIdx + 1
					pcall(function()
						RACE.rival:SetTargetPosition(RACE.route[RACE.rivalIdx][1])
					end)
					if Settings.Debug then
						print("[SR] rival -> checkpoint " .. RACE.rivalIdx .. "\n")
					end
				end

				----------------------------------------------------------------
				-- страж: соперник стоит на месте
				----------------------------------------------------------------
				if rivalSpeed <= Settings.RivalSpeedEps then
					RACE.stuckTime = RACE.stuckTime + dt

					-- застрял у своего чекпоинта - перебрасываем дальше
					if RACE.stuckTime > Settings.CheckpointStuckTime and okRD
						and dr < targetRadius(RACE.rivalIdx) * 1.5
					then
						RACE.stuckTime = 0.0
						if RACE.rivalIdx >= #RACE.route then
							showMessage("You win!!!")
							resetRace()
							return
						end
						RACE.rivalIdx = RACE.rivalIdx + 1
						pcall(function()
							RACE.rival:SetTargetPosition(RACE.route[RACE.rivalIdx][1])
						end)
						if Settings.Debug then
							print("[SR] rival stuck, skipped to checkpoint " .. RACE.rivalIdx .. "\n")
						end
					end

					-- не едет вообще - отменяем гонку
					if RACE.stuckTime > Settings.RivalStuckTime then
						print("[SR] rival stuck too long, race aborted\n")
						abortRace("rival stuck")
						return
					end
				else
					RACE.stuckTime = 0.0
				end
			end
		end
	end

	function module:DeInit()
		resetRace()
	end

	return module
end
