local SWAP_SETTINGS = {
	Zones = {
		{ pos = vec3(...), radius = 8.0 },   -- координаты из PayNSpray, зона 1
		{ pos = vec3(...), radius = 8.0 },   -- зона 2
	},
	Cars = { "ferrazzi_gb", "modelo_2", "..." },  -- список моделей из src
	FadeTime    = 2.5,
	FadeWait    = 2.5,   -- сколько секунд держим чёрный экран
	Cooldown    = 5.0,   -- защита от повторного срабатывания в той же зоне
}

return function(userSettings)
	local S = {}
	for k, v in pairs(SWAP_SETTINGS) do S[k] = v end
	for k, v in pairs(userSettings or {}) do S[k] = v end

	local ST = {
		state      = "IDLE",    -- IDLE -> FADEOUT -> SWAP -> FADEIN -> COOLDOWN -> IDLE
		timer      = 0.0,
		oldCar     = nil,
		zoneCooldown = {},      -- zoneIndex -> оставшиеся секунды блокировки
	}

	local function playerInZone(pos)
		local car = gameses:GetPlayerCar()
		if car == nil then return nil end
		for i, zone in ipairs(S.Zones) do
			local ok, d = pcall(function() return distance(car:GetOrigin(), zone.pos) end)
			if ok and d <= zone.radius then
				return i
			end
		end
		return nil
	end

	local function beginSwap(zoneIdx, car)
		ST.oldCar = car
		ST.state = "FADEOUT"
		ST.timer = 0.0
		pcall(function() car:Lock(true) end)                 -- блокируем управление
		pcall(function() gameHUD:FadeIn(true, S.FadeTime) end)  -- затемняем
		print("[SWAP] enter zone " .. zoneIdx .. "\n")
	end

	local function doSpawn(car)
		-- запоминаем, где стояла старая машина
		local okP, pos = pcall(function() return car:GetOrigin() end)
		local okA, ang = pcall(function() return car:GetAngles() end)

		-- старую разлочиваем и возвращаем в трафик
		pcall(function() car:Lock(false) end)
		pcall(function() car:AddComponent(TrafficAIComponent) end)

		-- спавним новую на её месте
		local modelName = S.Cars[math.random(#S.Cars)]
		local okNew, newCar = pcall(function()
			return gameses:CreateCar(modelName, CAR_TYPE_NORMAL)
		end)
		if not okNew or newCar == nil then
			print("[SWAP] CreateCar failed: " .. tostring(newCar) .. "\n")
			ST.state = "IDLE"
			return
		end
		if okP then pcall(function() newCar:SetOrigin(pos) end) end
		if okA then pcall(function() newCar:SetAngles(ang) end) end
		pcall(function() newCar:Spawn() end)
		pcall(function() newCar:SetColorScheme(math.random(0, 3)) end)
		pcall(function() gameses:SetPlayerCar(newCar) end)

		print("[SWAP] new car: " .. modelName .. "\n")
	end

	local module = {}

	function module:Update(dt)
		-- кулдаун зон
		for i, t in pairs(ST.zoneCooldown) do
			ST.zoneCooldown[i] = t > dt and (t - dt) or nil
		end

		if ST.state == "IDLE" then
			local zoneIdx = playerInZone(nil)
			if zoneIdx == nil then return end
			if ST.zoneCooldown[zoneIdx] ~= nil then return end

			local car = gameses:GetPlayerCar()
			if car == nil then return end

			-- скорость близка к нулю? (в гаражах обычно и так медленно)
			ST.zoneCooldown[zoneIdx] = S.Cooldown
			beginSwap(zoneIdx, car)

		elseif ST.state == "FADEOUT" then
			ST.timer = ST.timer + dt
			if ST.timer >= S.FadeWait then
				ST.state = "SWAP"
			end

		elseif ST.state == "SWAP" then
			doSpawn(gameses:GetPlayerCar())
			ST.timer = 0.0
			pcall(function() gameHUD:FadeIn(false, S.FadeTime) end)
			ST.state = "FADEIN"

		elseif ST.state == "FADEIN" then
			ST.timer = ST.timer + dt
			if ST.timer >= S.FadeTime then
				local car = gameses:GetPlayerCar()
				if car ~= nil then
					pcall(function() car:Lock(false) end)  -- возвращаем управление
				end
				ST.state = "IDLE"
				print("[SWAP] done\n")
			end
		end
	end

	function module:DeInit()
		ST.state = "IDLE"
	end

	return module
end
