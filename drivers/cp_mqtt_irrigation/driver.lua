--- MQTT Irrigation Driver
--- An irrigation controller for a plain Tasmota relay board (Sonoff 4CH and
--- the like) switching 24VAC valves. The driver runs the zones, programs,
--- sequences and the weather adjustment; Tasmota only switches the relays,
--- with PulseTime as a last-resort cap and PowerOnState 0.

require("lib.utils")
require("drivers-common-public.global.handlers")
require("drivers-common-public.global.lib")
require("drivers-common-public.global.timer")

local log = require("lib.logging")
local persist = require("lib.persist")
local http = require("lib.http")

local AutoBind = require("mqtt.autobind")
local Irrigation = require("mqtt.irrigation")

local MQTT_BINDING = 5002

local MANUAL = "(None - manual)"
local SELECTION_PERSIST_KEY = "DiscoveredSelection"
local STATE_PERSIST_KEY = "IrrigationState"
local WEATHER_PERSIST_KEY = "Weather"

local TICK_SECONDS = 5
local WEATHER_REFRESH = 3 * 60 * 60 -- seconds

--- @type table
local controller
local subscribed = {}
local brokerConnected = false
local discoveredChoices = {}
local discoveredSelection = nil
local lastWeatherFetch = 0
local lastVariables = {}

local function now()
  return os.time()
end

local function prop(name)
  local v = Properties[name]
  if v == nil then
    return ""
  end
  return v
end

local function deviceId()
  return tostring(C4:GetDeviceID())
end

-----------------------------------------------------------------------
-- Variables
-----------------------------------------------------------------------

local VARIABLES = {
  { name = "WATERING", type = "BOOL", default = "0" },
  { name = "ACTIVE_ZONES", type = "STRING", default = "" },
  { name = "CURRENT_PROGRAM", type = "STRING", default = "" },
  { name = "REMAINING_SECONDS", type = "NUMBER", default = "0" },
  { name = "DEVICE_ONLINE", type = "BOOL", default = "0" },
  { name = "RAIN_DELAY", type = "BOOL", default = "0" },
  { name = "WEATHER_ADJUST_PERCENT", type = "NUMBER", default = "100" },
  { name = "WEATHER_SKIP", type = "BOOL", default = "0" },
}
for z = 1, Irrigation.MAX_ZONES do
  VARIABLES[#VARIABLES + 1] = { name = "ZONE_" .. z .. "_ON", type = "BOOL", default = "0" }
end

local function addVariables()
  for _, v in ipairs(VARIABLES) do
    C4:AddVariable(v.name, v.default, v.type, true, false)
  end
end

local function setVariable(name, value)
  value = tostring(value)
  if lastVariables[name] ~= value then
    lastVariables[name] = value
    C4:SetVariable(name, value)
  end
end

local function b(v)
  return v and "1" or "0"
end

-----------------------------------------------------------------------
-- State shown in Composer and variables
-----------------------------------------------------------------------

local function saveState()
  if controller == nil then
    return
  end
  -- Runs survive a driver restart, so a valve that is open gets its OFF.
  local runs = {}
  for z, run in pairs(controller.runs) do
    runs[tostring(z)] = { endsAt = run.endsAt, seconds = run.seconds, source = run.source, seq = run.seq }
  end
  persist:set(STATE_PERSIST_KEY, {
    runs = runs,
    queue = controller.queue,
    rainDelayUntil = controller.rainDelayUntil,
    started = controller.started,
  })
end

local function refreshStatus()
  if controller == nil then
    return
  end
  local t = now()
  local zones = controller:activeZones()
  local names = {}
  for _, z in ipairs(zones) do
    names[#names + 1] = controller:zoneName(z)
  end
  UpdateProperty("Watering", controller:statusText(t))
  UpdateProperty("Current Program", controller:currentProgram() or "")
  if controller.rainDelayUntil > t then
    UpdateProperty("Rain Delay Until", os.date("%Y-%m-%d %H:%M", controller.rainDelayUntil))
  else
    UpdateProperty("Rain Delay Until", "")
  end
  local online = controller.online
  local status
  if not brokerConnected then
    status = "Broker disconnected"
  elseif IsEmpty(controller.cfg.topic) then
    status = "Set the Tasmota Topic or pick a Discovered Device"
  elseif online == false then
    status = "Device offline"
  elseif online == true then
    status = "Connected"
  else
    status = "Waiting for the device"
  end
  UpdateProperty("Driver Status", status)
  local _, safetyText = controller:safetyStatus()
  UpdateProperty("Safety Status", safetyText)

  setVariable("WATERING", b(controller:isWatering()))
  setVariable("ACTIVE_ZONES", table.concat(names, ", "))
  setVariable("CURRENT_PROGRAM", controller:currentProgram() or "")
  setVariable("REMAINING_SECONDS", controller:remaining(t))
  setVariable("DEVICE_ONLINE", b(online == true))
  setVariable("RAIN_DELAY", b(controller.rainDelayUntil > t))
  local w = controller.weather
  setVariable("WEATHER_ADJUST_PERCENT", w and w.percent or 100)
  setVariable("WEATHER_SKIP", b(w and w.skip))
  for z = 1, Irrigation.MAX_ZONES do
    setVariable("ZONE_" .. z .. "_ON", b(controller.runs[z] ~= nil))
  end
end

local function onChange()
  saveState()
  refreshStatus()
end

local function onEvent(name, data)
  data = data or {}
  if data.zone then
    setVariable("LAST_ZONE", data.zone)
  end
  log:debug("Event %s %s", name, data)
  C4:FireEvent(name)
end

-----------------------------------------------------------------------
-- MQTT
-----------------------------------------------------------------------

local function publish(topic, payload)
  if not brokerConnected then
    log:warn("Not connected to the broker; dropped %s %s", topic, payload)
    return
  end
  log:debug("Publish %s %s", topic, payload)
  SendToProxy(MQTT_BINDING, "PUBLISH", { topic = topic, payload = payload, qos = "1", retain = "false" })
end

local function syncSubscriptions()
  if not brokerConnected then
    return
  end
  local wanted = {}
  for _, t in ipairs(controller:subscriptions()) do
    wanted[t] = true
  end
  for t in pairs(subscribed) do
    if not wanted[t] then
      SendToProxy(MQTT_BINDING, "UNSUBSCRIBE", { topic = t, device_id = deviceId() })
      subscribed[t] = nil
    end
  end
  for t in pairs(wanted) do
    if not subscribed[t] then
      SendToProxy(MQTT_BINDING, "SUBSCRIBE", { topic = t, qos = "1", device_id = deviceId() })
      subscribed[t] = true
    end
  end
end

local function onDeviceReady()
  if not brokerConnected or IsEmpty(controller.cfg.topic) then
    return
  end
  if prop("Apply Safety Settings") == "Yes" then
    controller:applySafety()
  else
    publish(controller:topic("cmnd", "Backlog"), controller:safetyQueryBacklog())
  end
  controller:requestState()
end

-----------------------------------------------------------------------
-- Configuration
-----------------------------------------------------------------------

local function buildPrograms(zoneCount)
  local programs = {}
  local notes = {}
  for i = 1, Irrigation.MAX_PROGRAMS do
    local pre = "Program " .. i .. " "
    local times, errT = Irrigation.parseTimes(prop(pre .. "Start Times"))
    local days, errD = Irrigation.parseDays(prop(pre .. "Days"))
    local steps, errS = Irrigation.parseSteps(prop(pre .. "Zones"), zoneCount)
    for _, e in pairs({ errT or false, errD or false, errS or false }) do
      if e then
        notes[#notes + 1] = "P" .. i .. ": " .. e
      end
    end
    programs[#programs + 1] = {
      index = i,
      name = IsEmpty(prop(pre .. "Name")) and ("Program " .. i) or prop(pre .. "Name"),
      enabled = prop(pre .. "Enabled") == "Yes",
      times = times,
      days = days,
      steps = steps,
      weather = prop(pre .. "Weather Adjust") ~= "No",
    }
  end
  return programs, notes
end

local function applyConfig()
  local zoneCount = tonumber(prop("Zone Count")) or 4
  local names = {}
  for z = 1, Irrigation.MAX_ZONES do
    names[z] = prop("Zone " .. z .. " Name")
    C4:SetPropertyAttribs("Zone " .. z .. " Name", z <= zoneCount and 0 or 1)
  end
  local programs, notes = buildPrograms(zoneCount)
  local mac = discoveredSelection and discoveredSelection.mac or ""
  controller:configure({
    topic = prop("Tasmota Topic"),
    fullTopic = IsEmpty(prop("Full Topic")) and "%prefix%/%topic%/" or prop("Full Topic"),
    deviceId = mac:gsub("[^%x]", ""):sub(-6):upper(),
    zoneCount = zoneCount,
    zoneNames = names,
    maxRunMinutes = tonumber(prop("Max Run Minutes")) or 60,
    gapSeconds = tonumber(prop("Zone Gap Seconds")) or 0,
    resume = prop("Resume After Device Restart") ~= "No",
    programs = programs,
  })
  UpdateProperty("Program Errors", #notes > 0 and table.concat(notes, "; ") or "None")
  if #notes > 0 then
    log:warn("Program settings: %s", table.concat(notes, "; "))
  end
  syncSubscriptions()
  refreshStatus()
end

-----------------------------------------------------------------------
-- Weather
-----------------------------------------------------------------------

local function weatherConfig()
  return {
    referenceEt0 = tonumber(prop("Reference ET0 mm per day")) or 5,
    minPercent = tonumber(prop("Min Adjustment Percent")) or 30,
    maxPercent = tonumber(prop("Max Adjustment Percent")) or 150,
    rainSkipMm = tonumber(prop("Rain Skip mm")) or 6,
    freezeC = tonumber(prop("Freeze Skip C")),
  }
end

local function applyWeather(body)
  local result = Irrigation.weatherAdjust(body, os.date("%Y-%m-%d"), weatherConfig())
  local text = string.format("%d%%", result.percent)
  if result.skip then
    text = "Skip: " .. tostring(result.reason)
  end
  UpdateProperty("Weather Today", result.summary or "")
  UpdateProperty("Weather Adjustment", text)
  controller:setWeather(result)
  log:info("Weather: %s -> %s", result.summary or "", text)
end

local function fetchWeather(force)
  if prop("Weather Enabled") ~= "Yes" then
    controller:setWeather(nil)
    UpdateProperty("Weather Adjustment", "Off (100%)")
    return
  end
  local lat, lon = tonumber(prop("Latitude")), tonumber(prop("Longitude"))
  if lat == nil or lon == nil then
    UpdateProperty("Weather Adjustment", "Set Latitude and Longitude")
    controller:setWeather(nil)
    return
  end
  local t = now()
  if not force and t - lastWeatherFetch < WEATHER_REFRESH then
    return
  end
  lastWeatherFetch = t
  http:get(Irrigation.weatherUrl(lat, lon), { ["Accept"] = "application/json" }):next(function(response)
    local body = response.body
    if type(body) == "string" then
      local ok, decoded = pcall(JSON.decode, JSON, body)
      body = ok and decoded or nil
    end
    if type(body) ~= "table" then
      log:warn("Weather: could not read the Open-Meteo response")
      return
    end
    persist:set(WEATHER_PERSIST_KEY, body)
    UpdateProperty("Weather Updated", os.date("%Y-%m-%d %H:%M"))
    applyWeather(body)
  end, function(err)
    log:warn("Weather: %s", type(err) == "table" and err.error or tostring(err))
    lastWeatherFetch = t - WEATHER_REFRESH + 15 * 60 -- try again in 15 minutes
  end)
end

-----------------------------------------------------------------------
-- Timer
-----------------------------------------------------------------------

local function tick()
  local t = now()
  controller:tick(t)
  controller:checkSchedule(t, os.date("*t", t))
  fetchWeather(false)
  setVariable("REMAINING_SECONDS", controller:remaining(t))
  if controller:isWatering() then
    UpdateProperty("Watering", controller:statusText(t))
  end
end

-----------------------------------------------------------------------
-- Driver lifecycle
-----------------------------------------------------------------------

local function connectToBroker()
  local function try()
    local ok, err = pcall(AutoBind.connectSelf, MQTT_BINDING)
    if not ok then
      log:warn("Could not connect to the MQTT Broker driver automatically: %s", err)
    end
  end
  try()
  SetTimer("AutoBind", 15 * ONE_SECOND, try)
end

local function restoreState()
  local s = persist:get(STATE_PERSIST_KEY, nil)
  if type(s) ~= "table" then
    return
  end
  for z, run in pairs(s.runs or {}) do
    local zone = tonumber(z)
    if zone then
      run.graceUntil = 0
      controller.runs[zone] = run
    end
  end
  controller.queue = s.queue or {}
  controller.rainDelayUntil = tonumber(s.rainDelayUntil) or 0
  controller.started = s.started or {}
end

function OnDriverInit()
  C4:AllowExecute(true)
  gInitialized = false
  log:setLogName(C4:GetDeviceData(C4:GetDeviceID(), "name"))
  log:setLogLevel(Properties["Log Level"])
  log:setLogMode(Properties["Log Mode"])
  log:trace("OnDriverInit()")
  controller = Irrigation.new({
    publish = publish,
    onEvent = onEvent,
    onChange = onChange,
    log = log,
  })
  discoveredSelection = persist:get(SELECTION_PERSIST_KEY, nil)
  addVariables()
  C4:AddVariable("LAST_ZONE", "0", "NUMBER", true, false)
end

function OnDriverLateInit()
  log:trace("OnDriverLateInit()")
  if not CheckMinimumVersion("Driver Status") then
    return
  end
  UpdateProperty("Driver Status", "Initializing")
  for p, _ in pairs(Properties) do
    local status, err = pcall(OnPropertyChanged, p)
    if not status and err ~= nil then
      log:error(err)
    end
  end
  gInitialized = true
  restoreState()
  applyConfig()
  local cached = persist:get(WEATHER_PERSIST_KEY, nil)
  if type(cached) == "table" and prop("Weather Enabled") == "Yes" then
    applyWeather(cached)
  end
  connectToBroker()
  SendToProxy(MQTT_BINDING, "GET_STATUS", {}, "NOTIFY")
  SetTimer("Tick", TICK_SECONDS * ONE_SECOND, tick, true)
  fetchWeather(true)
end

function OnDriverDestroyed()
  CancelTimer("Tick")
  CancelTimer("AutoBind")
end

-----------------------------------------------------------------------
-- Property change handlers
-----------------------------------------------------------------------

function OPC.Driver_Version()
  C4:UpdateProperty("Driver Version", C4:GetDriverConfigInfo("version"))
end

function OPC.Log_Mode(propertyValue)
  log:setLogMode(propertyValue)
  CancelTimer("LogMode")
  if not log:isEnabled() then
    return
  end
  log:warn("Log mode '%s' will expire in 3 hours", propertyValue)
  SetTimer("LogMode", 3 * ONE_HOUR, function()
    log:warn("Setting log mode to 'Off' (timer expired)")
    UpdateProperty("Log Mode", "Off", true)
  end)
end

function OPC.Log_Level(propertyValue)
  log:setLogLevel(propertyValue)
  local debug = log:getLogLevel() >= 6 and log:isPrintEnabled()
  DEBUGPRINT, DEBUG_TIMER, DEBUG_RFN, DEBUG_URL = debug, debug, debug, debug
end

local function handlerName(name)
  local s = string.gsub(name, "%W", "_")
  s = string.gsub(s, "[_]+", "_")
  s = string.gsub(s, "^[_| ]+", "")
  s = string.gsub(s, "[_| ]+$", "")
  return s
end

local CONFIG_PROPERTIES = {
  "Tasmota Topic",
  "Full Topic",
  "Zone Count",
  "Max Run Minutes",
  "Zone Gap Seconds",
  "Resume After Device Restart",
}
for z = 1, Irrigation.MAX_ZONES do
  CONFIG_PROPERTIES[#CONFIG_PROPERTIES + 1] = "Zone " .. z .. " Name"
end
for i = 1, Irrigation.MAX_PROGRAMS do
  for _, f in ipairs({ "Enabled", "Name", "Start Times", "Days", "Zones", "Weather Adjust" }) do
    CONFIG_PROPERTIES[#CONFIG_PROPERTIES + 1] = "Program " .. i .. " " .. f
  end
end

local function onConfigPropertyChanged()
  if gInitialized then
    applyConfig()
  end
end

for _, name in ipairs(CONFIG_PROPERTIES) do
  OPC[handlerName(name)] = onConfigPropertyChanged
end

--- Changing the cap or the zone count re-applies the device safety settings.
local function onSafetyPropertyChanged()
  if gInitialized then
    applyConfig()
    onDeviceReady()
  end
end
OPC.Max_Run_Minutes = onSafetyPropertyChanged
OPC.Zone_Count = onSafetyPropertyChanged
OPC.Apply_Safety_Settings = onSafetyPropertyChanged
OPC.Tasmota_Topic = onSafetyPropertyChanged
OPC.Full_Topic = onSafetyPropertyChanged

local function onWeatherPropertyChanged()
  if gInitialized then
    fetchWeather(true)
  end
end
for _, name in ipairs({
  "Weather Enabled",
  "Latitude",
  "Longitude",
  "Reference ET0 mm per day",
  "Min Adjustment Percent",
  "Max Adjustment Percent",
  "Rain Skip mm",
  "Freeze Skip C",
}) do
  OPC[handlerName(name)] = onWeatherPropertyChanged
end

-----------------------------------------------------------------------
-- Discovery: pick a Tasmota relay board, the topic and zones follow
-----------------------------------------------------------------------

local function requestDiscoveredList()
  SendToProxy(MQTT_BINDING, "GET_TASMOTA_DEVICES", { device_id = deviceId() })
end

local function requestDiscoveredDevice(mac)
  SendToProxy(MQTT_BINDING, "GET_TASMOTA_DEVICE", { device_id = deviceId(), mac = mac })
end

local function updateDiscoveredList()
  local labels = {}
  for label in pairs(discoveredChoices) do
    labels[#labels + 1] = label
  end
  table.sort(labels, function(a, c)
    return a:lower() < c:lower()
  end)
  local current = MANUAL
  if discoveredSelection ~= nil then
    current = discoveredSelection.label
    if discoveredChoices[current] == nil then
      labels[#labels + 1] = current
    end
  end
  table.insert(labels, 1, MANUAL)
  C4:UpdatePropertyList("Discovered Device", table.concat(labels, ","), current)
end

--- Settings from a Tasmota discovery record (see mqtt.tasmota parse()).
local function applyDiscoveredDevice(dev)
  local relays = 0
  for _, v in ipairs(dev.relays or {}) do
    if v ~= 0 then
      relays = relays + 1
    end
  end
  local settings = {
    ["Tasmota Topic"] = dev.topic,
    ["Full Topic"] = dev.fullTopic or "%prefix%/%topic%/",
  }
  if relays > 0 then
    settings["Zone Count"] = tostring(math.min(relays, Irrigation.MAX_ZONES))
  end
  for z = 1, math.min(relays, Irrigation.MAX_ZONES) do
    local fn = (dev.friendlyNames or {})[z]
    if not IsEmpty(fn) and IsEmpty(prop("Zone " .. z .. " Name")) then
      settings["Zone " .. z .. " Name"] = fn
    end
  end
  for name, value in pairs(settings) do
    if Properties[name] ~= value then
      UpdateProperty(name, value)
      Properties[name] = value
    end
  end
  local p = dev.prefixes or {}
  controller.cfg.prefixes = { cmnd = p[1] or "cmnd", stat = p[2] or "stat", tele = p[3] or "tele" }
  controller.cfg.hostname = dev.hostname or ""
  controller.cfg.online = dev.online or "Online"
  controller.cfg.offline = dev.offline or "Offline"
  controller.cfg.stateOn = dev.stateOn or "ON"
  controller.cfg.stateOff = dev.stateOff or "OFF"
  log:info("Using Tasmota device %s (%s), %d relays", tostring(dev.name), tostring(dev.topic), relays)
  applyConfig()
  onDeviceReady()
end

function OPC.Discovered_Device(propertyValue)
  if not gInitialized then
    return
  end
  if IsEmpty(propertyValue) or propertyValue == MANUAL then
    discoveredSelection = nil
    persist:set(SELECTION_PERSIST_KEY, nil)
    return
  end
  local choice = discoveredChoices[propertyValue]
  if choice == nil then
    return -- the stored selection, shown before the list arrived
  end
  discoveredSelection = { mac = choice.mac, label = propertyValue }
  persist:set(SELECTION_PERSIST_KEY, discoveredSelection)
  requestDiscoveredDevice(choice.mac)
end

function EC.TASMOTA_DEVICES(tParams)
  local ok, list = pcall(JSON.decode, JSON, Select(tParams, "devices") or "[]")
  if not ok or type(list) ~= "table" then
    log:warn("Could not read the discovered device list")
    return
  end
  discoveredChoices = {}
  for _, dev in ipairs(list) do
    -- Tasmota only (Shelly, Zigbee and ESPSomfy summaries carry a type), with outputs.
    if dev.mac and dev.topic and type(dev.loads) == "table" and #dev.loads > 0 and dev.type == nil then
      local label = string.format("%s [%s]", tostring(dev.name), tostring(dev.topic)):gsub(",", " ")
      discoveredChoices[label] = { mac = dev.mac }
      if discoveredSelection and discoveredSelection.mac == dev.mac and discoveredSelection.label ~= label then
        discoveredSelection.label = label
        persist:set(SELECTION_PERSIST_KEY, discoveredSelection)
      end
    end
  end
  updateDiscoveredList()
end

function EC.TASMOTA_DEVICE(tParams)
  local mac = Select(tParams, "mac")
  if discoveredSelection == nil or mac ~= discoveredSelection.mac then
    return
  end
  local payload = Select(tParams, "device") or ""
  if payload == "" then
    log:warn("The broker does not know the selected device any more")
    return
  end
  local ok, dev = pcall(JSON.decode, JSON, payload)
  if not ok or type(dev) ~= "table" then
    log:warn("Could not read discovered device %s", mac)
    return
  end
  applyDiscoveredDevice(dev)
end

function RFP.TASMOTA_DEVICES_CHANGED(idBinding)
  if idBinding ~= MQTT_BINDING then
    return
  end
  requestDiscoveredList()
end

-----------------------------------------------------------------------
-- Broker connection
-----------------------------------------------------------------------

function RFP.BROKER_CONNECTED(idBinding)
  if idBinding ~= MQTT_BINDING then
    return
  end
  brokerConnected = true
  subscribed = {}
  syncSubscriptions()
  requestDiscoveredList()
  if discoveredSelection ~= nil then
    requestDiscoveredDevice(discoveredSelection.mac)
  end
  onDeviceReady()
  refreshStatus()
end

function RFP.BROKER_DISCONNECTED(idBinding)
  if idBinding ~= MQTT_BINDING then
    return
  end
  brokerConnected = false
  subscribed = {}
  refreshStatus()
end

OBC[MQTT_BINDING] = function(idBinding, strClass, bIsBound)
  brokerConnected = false
  subscribed = {}
  refreshStatus()
  if bIsBound then
    SendToProxy(MQTT_BINDING, "GET_STATUS", {}, "NOTIFY")
  end
end

function EC.MQTT_MESSAGE(tParams)
  local topic = Select(tParams, "topic")
  local payload = Select(tParams, "payload") or ""
  if IsEmpty(topic) then
    return
  end
  log:debug("Received MQTT message: topic=%s payload=%s", topic, payload)
  local wasOnline = controller.online
  controller:onMessage(topic, payload, now())
  if controller.online == true and wasOnline ~= true then
    onDeviceReady()
  end
end

-----------------------------------------------------------------------
-- Programming commands and actions
-----------------------------------------------------------------------

local function num(tParams, key)
  return tonumber(Select(tParams, key))
end

function EC.Start_Zone(tParams)
  local ok, err = controller:startZone(num(tParams, "Zone"), (num(tParams, "Minutes") or 0) * 60, now(), "Manual")
  if not ok then
    log:warn("Start Zone: %s", err)
  end
end

function EC.Stop_Zone(tParams)
  controller:stopZone(num(tParams, "Zone"), now(), "stopped")
end

function EC.Stop_All()
  controller:stopAll(now(), "stop all")
end

function EC.Run_Program(tParams)
  local ignore = Select(tParams, "Ignore Weather") == "Yes"
  controller:runProgram(num(tParams, "Program"), now(), { manual = ignore })
end

function EC.Set_Rain_Delay(tParams)
  controller:setRainDelay(num(tParams, "Hours") or 24, now())
end

function EC.Clear_Rain_Delay()
  controller:setRainDelay(0, now())
end

-- Actions tab
function EC.StopAll()
  EC.Stop_All()
end

function EC.ApplySafetySettings()
  if IsEmpty(controller.cfg.topic) then
    log:print("Set the Tasmota Topic first")
    return
  end
  controller:applySafety()
  log:print("Sent: %s", controller:safetyBacklog())
end

function EC.RefreshWeather()
  fetchWeather(true)
end

function EC.TestZones()
  -- One minute per zone, one after another: checks the wiring.
  local steps = {}
  for z = 1, controller.cfg.zoneCount do
    steps[#steps + 1] = { zone = z, seconds = 60, source = "Zone Test" }
  end
  for _, s in ipairs(steps) do
    controller.queue[#controller.queue + 1] = s
  end
  controller:tick(now())
  onChange()
end

function EC.PrintStatus()
  local t = now()
  local lines = {
    "Status: " .. controller:statusText(t),
    "Device: " .. (controller.online == true and "online" or controller.online == false and "offline" or "unknown"),
    "Safety: " .. select(2, controller:safetyStatus()),
    "Rain delay: "
      .. (controller.rainDelayUntil > t and os.date("%Y-%m-%d %H:%M", controller.rainDelayUntil) or "none"),
    "Weather: "
      .. (controller.weather and (controller.weather.summary .. ", " .. controller.weather.percent .. "%") or "off"),
  }
  for _, p in ipairs(controller.cfg.programs) do
    local steps = {}
    for _, s in ipairs(p.steps) do
      steps[#steps + 1] = s.zone .. "=" .. (s.seconds / 60)
    end
    lines[#lines + 1] = string.format(
      "%s: %s, %d start time(s), zones %s",
      p.name,
      p.enabled and "on" or "off",
      #p.times,
      table.concat(steps, ",")
    )
  end
  for _, l in ipairs(lines) do
    log:print(l)
  end
end
