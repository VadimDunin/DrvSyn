-- ================= КОНСТАНТЫ (значения по умолчанию) =================
local RADIUS_METERS      = 10.0   -- радиус, в котором коп считается "рядом" (база; теперь пересчитывается по felony)
local SPEED_LIMIT_KPH    = 30.0   -- выше этой скорости счётчик сбрасывается
local INSTANT_ARREST_ENABLED = false  -- мгновенный арест (пока отключён)
local INSTANT_SPEED_KPH  = 3.0    -- скорость для мгновенного ареста (игрок практически остановился, или очень медленно двигается; после серьёзной аварии)
local INSTANT_FELONY     = 0.90   -- felony для мгновенного ареста (шкала 0..1; 0.90 = 90%)
local DRAIN_PER_CAR      = 10.0   -- вычитание единиц в секунду за ОДНУ машину (база; теперь пересчитывается по felony)
local MAX_COUNTER        = 100.0  -- полный запас счётчика
local FAIL_DELAY_SEC     = 4.0    -- задержка перед рестартом сессии
local DEBUG_INTERVAL     = 1.0    -- раз в сколько секунд печатать статус

-- пороговые значения felony (шкала 0..1)
local FELONY_25  = 0.25  -- 25%
local FELONY_50  = 0.50  -- 50%
local FELONY_75  = 0.75  -- 75% (пока не используется)
local FELONY_100 = 1.00  -- 100%

local BustedTextTable = {
	["EN"] = "You are under arrest",
	["RU"] = "Вы арестованы",
}

-- радиус ареста в зависимости от felony:
--   меньше 25%  -> 5 м
--   25% .. 50%  -> 10 м
--   50% и выше  -> 20 м (до 100%)
local function GetRadiusByFelony(felony)
	if felony < FELONY_25 then
		return 5.0
	elseif felony < FELONY_50 then
		return 10.0
	else
		return 20.0
	end
end

-- скорость опустошения счётчика в зависимости от felony:
--   меньше 25%    -> 10 ед/сек
--   25% .. 75%    -> 15 ед/сек
--   больше 75%    -> 20 ед/сек
local function GetDrainByFelony(felony)
	if felony < FELONY_25 then
		return 10.0
	elseif felony <= FELONY_75 then
		return 15.0
	else
		return 20.0
	end
end

local BustedMeter = class(HudItemBase)

function BustedMeter:__init(overrides)
	self.resourceFile = "resources/hud/BustedMeter.res"
	self.meter_text = nil
	self.counter = MAX_COUNTER
	self.busted = false
	self.sessionCar = nil
	self.debugTimer = 0.0

	self.Settings = {
		Enabled = 1,
		Language = "RU",
		Debug = 1,
		Radius = RADIUS_METERS,
		SpeedLimit = SPEED_LIMIT_KPH,
		DrainRate = DRAIN_PER_CAR,
	}

	-- required and always must be last
	HudItemBase.__init(self, overrides)
end

function BustedMeter:Init(id)
	local mainElement = gameHUD:GetMainElement()

	self.meter_text = mainElement:FindChildRecursive("busted_meter_text")
	if self.meter_text == nil then
		MsgError("BustedMeter: busted_meter_text not found\n")
		return false
	end

	self.meter_text:SetVisible(false)
	return true
end

function BustedMeter:ResetState()
	self.counter = MAX_COUNTER
	self.busted = false
end

-- сколько машин-преследователей всего и сколько в радиусе
function BustedMeter:GetNearPoliceCount(playerPos, radius)
	local pursuers = felonySystem:GetPursuerCars()
	if pursuers == nil then
		return 0, -1
	end

	local nearCount = 0
	local total = 0
	for i, car in ipairs(pursuers) do
		total = total + 1
		if car ~= nil then
			if length(car:GetOrigin() - playerPos) <= radius then
				nearCount = nearCount + 1
			end
		end
	end
	return nearCount, total
end

function BustedMeter:DoBust()
	if self.busted then
		return
	end
	self.busted = true

	local debugMode = (self.Settings.Debug or 0) >= 1
	if debugMode then
		print("[Busted] BUSTED! session ended\n")
	end

	local playerCar = gameses:GetPlayerCar()
	if playerCar ~= nil then
		playerCar:Lock(true)
	end

	gameHUD:ShowScreenMessage(BustedTextTable[self.Settings.Language] or BustedTextTable["RU"], 3.5)

	MissionManager:SetRefreshFunc(function()
		return false
	end)

	gameses:SignalMissionStatus(MIS_STATUS_FAILED, FAIL_DELAY_SEC)
end

-- this function run on each game (mission) update
function BustedMeter:Update(dt)
	local playerCar = gameses:GetPlayerCar()
	if playerCar == nil then
		return
	end

	-- новая сессия (машина пересоздана) — сбрасываем состояние мода
	if playerCar ~= self.sessionCar then
		self.sessionCar = playerCar
		self:ResetState()
	end

	-- мод выключен в настройках
	if (self.Settings.Enabled or 0) < 1 then
		return
	end

	-- арест уже произошёл
	if self.busted then
		return
	end

	-- эффективные значения из меню настроек
	local speedLimit = self.Settings.SpeedLimit or SPEED_LIMIT_KPH
	local debugMode  = (self.Settings.Debug or 0) >= 1

	if felonySystem == nil then
		self.debugTimer = self.debugTimer - dt
		if debugMode and self.debugTimer <= 0 then
			self.debugTimer = DEBUG_INTERVAL
			gameHUD:ShowScreenMessage("Busted: no felonySystem", 1.0)
		end
		return
	end

	local playerPos = playerCar:GetOrigin()
	local speedKph  = playerCar:GetSpeed()
	local felony    = playerCar:GetFelony()

	-- динамические значения по felony
	local radius    = GetRadiusByFelony(felony)
	local drainRate = GetDrainByFelony(felony)

	local nearCount, pursuerCount = self:GetNearPoliceCount(playerPos, radius)

	-- "полиция видит игрока" — через активную погоню
	local seenByCops = false
	local pursuedOk, pursuedCount = pcall(function() return playerCar:GetPursuedCopCount() end)
	if pursuedOk and pursuedCount ~= nil then
		seenByCops = pursuedCount > 0
	end

	-- ===== ОТЛАДКА: строка статуса раз в секунду =====
	self.debugTimer = self.debugTimer - dt
	if debugMode and self.debugTimer <= 0 then
		self.debugTimer = DEBUG_INTERVAL
		print(string.format("[Busted] spd=%.0f fel=%.2f rad=%.0f drain=%.0f pursuers=%d near=%d seen=%s cnt=%.0f\n",
			speedKph, felony, radius, drainRate, pursuerCount, nearCount, tostring(seenByCops), self.counter))
		gameHUD:ShowScreenMessage(string.format("SPD:%d FEL:%d R:%d D:%d P:%d N:%d CNT:%d",
			math.floor(speedKph), math.floor(felony * 100 + 0.5),
			math.floor(radius), math.floor(drainRate),
			pursuerCount, nearCount, math.floor(self.counter)), 1.0)
	end

	-- МГНОВЕННЫЙ АРЕСТ (пока отключён константой)
	if INSTANT_ARREST_ENABLED
	   and felony >= INSTANT_FELONY
	   and speedKph <= INSTANT_SPEED_KPH
	   and nearCount >= 1 then
		self:DoBust()
		return
	end

	-- ОБЫЧНЫЙ ОТСЧЁТ
	if nearCount >= 1 and speedKph < speedLimit and seenByCops then
		self.counter = self.counter - drainRate * nearCount * dt

		if self.counter <= 0 then
			self.counter = 0
			self:DoBust()
			return
		end

		if self.meter_text then
			self.meter_text:SetVisible(true)
			if debugMode then
				self.meter_text:SetLabel(string.format("You are being arrested... %d%%", math.floor(self.counter)))
			else
				self.meter_text:SetLabel("You are being arrested...")
			end
		end
	else
		self.counter = MAX_COUNTER
		if self.meter_text then
			self.meter_text:SetVisible(false)
		end
	end
end

return BustedMeter
