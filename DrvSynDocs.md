# Driver Syndicate Modding: Busted Arrest Mechanic

Руководство и набор файлов для аддона, добавляющего механику ареста («Busted») в игру *The Driver Syndicate*. Механика отслеживает близость полицейских машин, скорость игрока и активную погоню, постепенно вычитая запас счётчика. При достижении нуля — управление блокируется, миссия проваливается с сообщением «You are under arrest» / «Вы арестованы».

## Структура проекта

Папки внутри `Game/Addons/`:

```
BustedMechanic/
├── ModInit.lua                 # Точка входа: регистрация аддона, меню настроек
├── scripts/
│   └── lua/
│       └── BustedMeter.lua     # Основная логика механики и HUD
└── resources/
    ├── hud/
    │   └── BustedMeter.res     # Элемент интерфейса (позиция, шрифт)
    └── text/
        └── busted_mechanic.txt # Токены для перевода меню (опционально)
```

---

## Файл 1: ModInit.lua

Регистрирует аддон, создаёт меню настроек и передаёт параметры в скрипт.

```lua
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
	localize.AddTokensFile("busted_mechanic")
	local BustedMeter = include("scripts/lua/BustedMeter.lua")

	SetHudInitializedCallback("busted_mechanic", function(scheme)
		scheme.BustedMeter = BustedMeter {
			Settings = self.Settings
		}
	end)
end

function BustedAddon:DeInit()
	localize.RemoveTokensFile("busted_mechanic")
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
```

Настройки применяются на лету: изменение в меню действует без перезапуска игры.

---

## Файл 2: scripts/lua/BustedMeter.lua

Основная логика. Считывает настройки из `ModInit.Settings`, считает расстояние до копов-преследователей, ведёт счётчик ареста.

```lua
-- ================= КОНСТАНТЫ (значения по умолчанию) =================
local RADIUS_METERS      = 10.0   -- радиус, в котором коп считается "рядом"
local SPEED_LIMIT_KPH    = 30.0   -- выше этой скорости счётчик сбрасывается
local INSTANT_ARREST_ENABLED = false  -- мгновенный арест (пока отключён)
local INSTANT_SPEED_KPH  = 10.0   -- скорость для мгновенного ареста
local INSTANT_FELONY     = 0.8    -- felony для мгновенного ареста (шкала 0..1!)
local DRAIN_PER_CAR      = 20.0   -- вычитание единиц в секунду за ОДНУ машину
local MAX_COUNTER        = 100.0  -- полный запас счётчика
local FAIL_DELAY_SEC     = 4.0    -- задержка перед рестартом сессии
local DEBUG_INTERVAL     = 1.0    -- раз в сколько секунд печатать статус

local BustedTextTable = {
	["EN"] = "You are under arrest",
	["RU"] = "Вы арестованы",
}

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
	local radius     = self.Settings.Radius or RADIUS_METERS
	local speedLimit = self.Settings.SpeedLimit or SPEED_LIMIT_KPH
	local drainRate  = self.Settings.DrainRate or DRAIN_PER_CAR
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
		print(string.format("[Busted] spd=%.0f fel=%.2f pursuers=%d near=%d seen=%s cnt=%.0f\n",
			speedKph, felony, pursuerCount, nearCount, tostring(seenByCops), self.counter))
		gameHUD:ShowScreenMessage(string.format("SPD:%d FEL:%d P:%d N:%d CNT:%d",
			math.floor(speedKph), math.floor(felony * 100 + 0.5),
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
```

---

## Файл 3: resources/hud/BustedMeter.res

Описание HUD-элемента. Позиция `20 100` — условная (отсчёт, судя по checkpoint.res, от левого верхнего угла), подбирается экспериментально.

```
child label "busted_meter_text"
{
	position	20 100;
	visible		0;

	size		400 24;
	scaling		inherit_min;

	label		"";
	font		FelonyBar;
	fontScale	14 14;
}
```

---

## Файл 4: resources/text/busted_mechanic.txt

Токены для меню. Без этого файла в меню будут видны коды вида `#BUSTED_SETTINGS`.

```
BUSTED_SETTINGS		"Busted settings"
BUSTED_ENABLED		"Enable mechanic"
BUSTED_LANGUAGE		"Message language"
BUSTED_DEBUG		"Debug overlay"
BUSTED_RADIUS		"Arrest radius (meters)"
BUSTED_SPEEDLIMIT	"Speed limit (kph)"
BUSTED_DRAINRATE	"Drain rate (units/sec)"
```

---

## Как работает механика

1. Пока копы-преследователи есть в радиусе (по умолчанию 10 м), скорость игрока ниже лимита (30 кпч) и погоня активна (`GetPursuedCopCount() > 0`), счётчик тает со скоростью `DrainRate × число копов в радиусе` в секунду. При 20/сек — арест за 5 секунд одной машины, за 2.5 секунды двумя.
2. Любое нарушение условий (коп дальше радиуса, разогнался, погоня прервана) — счётчик мгновенно сбрасывается на 100.
3. При нуле: `Lock(true)` отключает управление, выводится сообщение, сессия завершается со статусом FAILED через 4 секунды.
4. Отладка: строка `SPD/FEL/P/N/CNT` раз в секунду на экран и в консоль (`~`) — только при `Debug = On`.
5. Мгновенный арест (felony ≥ 0.8 и скорость ≤ 10 кпч при копе в радиусе) пока отключён флагом `INSTANT_ARREST_ENABLED`.

## Известные API игры (подтверждено родными скриптами)

- `gameses:GetPlayerCar()` — машина игрока
- `playerCar:GetOrigin()` — позиция (Vector3D); дистанция через `length(a - b)`
- `playerCar:GetSpeed()` — скорость, кпч
- `playerCar:GetFelony()` — уровень розыска (шкала 0..1, проверено в консоли)
- `playerCar:GetPursuedCopCount()` — число копов в активной погоне
- `playerCar:Lock(true/false)` — блокировка управления
- `felonySystem:GetPursuerCars()` — список машин-преследователей
- `felonySystem:SetPursuerTags(...)` и др. — настройка системы felony (см. DrvSynCopRequests.lua)
- `gameHUD:ShowScreenMessage(text, time)` — всплывающее сообщение по центру (координаты не принимает)
- `gameHUD:ShowAlert(token, time, HUD_ALERT_...)` — алерт
- `MissionManager:SetRefreshFunc(fn)` — функция обновления миссии (false = завершение)
- `gameses:SignalMissionStatus(MIS_STATUS_FAILED / MIS_STATUS_SUCCESS, delay)` — завершение сессии
- Родные скрипты лежат в `GameData/scripts/lua/` (session, missions, gamemodes) и редактируются блокнотом
- Файлы сообщений: `GameData/resources/text_english/missions.txt` (токены вида `WRECKED_VEHICLE_MESSAGE "Totaled!"`)

## Установка

1. Скопируй папку `BustedMechanic` в `Game/Addons/`.
2. Запусти игру — аддон появится в списке Addons (включается там же, `On`).
3. Настройки — в меню аддона: включение, язык сообщений, отладка, радиус, скоростной лимит, темп вычитания.

## Отладка

- Консоль: клавиша над Tab (`~`). Она исполняет Lua: `print(gameses:GetPlayerCar():GetFelony())` и т. п.
- Ошибка `busted_meter_text not found` — res-файл не подхвачен: проверь путь `resources/hud/BustedMeter.res` и перезапусти игру.
- Ошибка `attempt to call a nil value` — вызова не существует; проверь сигнатуру в исходниках движка или в родных скриптах.
- Список методов объектов: `for k,v in pairs(getmetatable(obj)) do print(k, type(v)) end`.

## Возможные доработки

- Включить и откалибровать мгновенный арест (`INSTANT_ARREST_ENABLED`).
- Перенести шкалу «ARREST %» в кастомный HUD-элемент (res) с произвольными координатами и красивым видом (полоска-заполнитель, крупный шрифт) — через `SetTransform`/`SetLabel` по образцу тахометра.
- Учитывать видимость копа (прямая линия обзора) вместо условия «погоня активна».
