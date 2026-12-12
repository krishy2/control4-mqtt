-- Tests for the MQTT Irrigation driver: the controller (src/mqtt/irrigation.lua)
-- and the driver glue (broker connection, commands, safety settings).
--
-- Run from the repo root:
--   make test
-- or:
--   ./test/run_test.sh test_mqtt_irrigation.lua

local T = require("testlib")
require("c4_shim")
require("lib.utils")
require("drivers-common-public.global.handlers")
require("drivers-common-public.global.lib")
require("drivers-common-public.global.timer")
JSON = JSON or require("JSON")
local Irrigation = require("mqtt.irrigation")

-------------------------------------------------------------------------------
T.section("Parsing")
-------------------------------------------------------------------------------
local times, err = Irrigation.parseTimes("06:00, 18:30")
T.eq("two start times", times, { { hour = 6, min = 0 }, { hour = 18, min = 30 } })
T.eq("no error", err, nil)
local _, badTime = Irrigation.parseTimes("6am")
T.truthy("bad time reported", badTime)
T.eq("empty times", Irrigation.parseTimes(""), {})

T.eq("daily", Irrigation.parseDays("").mode, "daily")
T.eq("odd", Irrigation.parseDays("Odd").mode, "odd")
local wd = Irrigation.parseDays("Mon, Wednesday,fri")
T.eq("weekdays", { wd.mode, wd.set[2], wd.set[4], wd.set[6], wd.set[3] }, { "weekdays", true, true, true })
local _, badDay = Irrigation.parseDays("Mon,Funday")
T.truthy("bad day reported", badDay)
T.truthy("Monday matches", Irrigation.dayMatches(wd, { wday = 2, day = 7 }))
T.falsy("Tuesday does not", Irrigation.dayMatches(wd, { wday = 3, day = 8 }))
T.truthy("even day", Irrigation.dayMatches({ mode = "even" }, { wday = 1, day = 12 }))

local steps = Irrigation.parseSteps("1=10, 2:15 ,4=0.5, 3=0", 4)
T.eq(
  "steps in order, zero skipped",
  steps,
  { { zone = 1, seconds = 600 }, { zone = 2, seconds = 900 }, { zone = 4, seconds = 30 } }
)
local _, badZone = Irrigation.parseSteps("5=10", 4)
T.truthy("zone beyond the zone count reported", badZone)

T.eq("PulseTime for 60 min", Irrigation.pulseTimeValue(60), 3700)
T.eq("PulseTime clamped high", Irrigation.pulseTimeValue(5000), 64900)
T.eq("PulseTime clamped low", Irrigation.pulseTimeValue(0), 112)

-------------------------------------------------------------------------------
T.section("Weather adjustment")
-------------------------------------------------------------------------------
local function forecast(et0, rain, tmin)
  return {
    daily = {
      time = { "2026-12-11", "2026-12-12", "2026-12-13" },
      et0_fao_evapotranspiration = { 3, et0, 4 },
      precipitation_sum = { rain[1], rain[2], 0 },
      temperature_2m_min = { 10, tmin, 10 },
      temperature_2m_max = { 20, 22, 20 },
    },
  }
end
local cfg = { referenceEt0 = 5, minPercent = 30, maxPercent = 150, rainSkipMm = 6, freezeC = 2 }
local w = Irrigation.weatherAdjust(forecast(4, { 0, 0 }, 10), "2026-12-12", cfg)
T.eq("ET0 4 of 5 -> 80%", { w.percent, w.skip }, { 80, false })
w = Irrigation.weatherAdjust(forecast(10, { 0, 0 }, 10), "2026-12-12", cfg)
T.eq("capped at max", w.percent, 150)
w = Irrigation.weatherAdjust(forecast(0.5, { 0, 0 }, 10), "2026-12-12", cfg)
T.eq("floored at min", w.percent, 30)
w = Irrigation.weatherAdjust(forecast(4, { 4, 3 }, 10), "2026-12-12", cfg)
T.eq("rain yesterday + today skips", w.skip, true)
T.contains("reason names the rain", w.reason, "rain 7.0 mm")
w = Irrigation.weatherAdjust(forecast(4, { 0, 0 }, 1), "2026-12-12", cfg)
T.contains("freeze skips", w.reason or "", "freeze")
w = Irrigation.weatherAdjust({}, "2026-12-12", cfg)
T.eq("no data -> 100%, no skip", { w.percent, w.skip }, { 100, false })
w = Irrigation.weatherAdjust(forecast(4, { 0, 0 }, 10), "2027-01-01", cfg)
T.eq("stale forecast -> 100%", w.percent, 100)
T.contains("Open-Meteo URL", Irrigation.weatherUrl(32.8872, 13.1913), "latitude=32.8872&longitude=13.1913")

-------------------------------------------------------------------------------
T.section("Controller: zones and safety")
-------------------------------------------------------------------------------
local pubs, evs = {}, {}
local function newController(extra)
  pubs, evs = {}, {}
  local c = Irrigation.new({
    publish = function(topic, payload)
      pubs[#pubs + 1] = topic .. "=" .. payload
    end,
    onEvent = function(name, data)
      evs[#evs + 1] = name .. (data.zone and (":" .. data.zone) or "") .. (data.program and (":" .. data.program) or "")
    end,
  })
  local conf = { topic = "sonoff4ch", zoneCount = 4, maxRunMinutes = 60, gapSeconds = 5 }
  for k, v in pairs(extra or {}) do
    conf[k] = v
  end
  c:configure(conf)
  return c
end
local function lastPub()
  return pubs[#pubs]
end

local c = newController()
T.eq(
  "safety backlog",
  c:safetyBacklog(),
  "PulseTime1 3700; PulseTime2 3700; PulseTime3 3700; PulseTime4 3700; PowerOnState 0"
)
T.contains("subscribes to LWT", table.concat(c:subscriptions(), " "), "tele/sonoff4ch/LWT")
T.contains("subscribes to POWER4", table.concat(c:subscriptions(), " "), "stat/sonoff4ch/POWER4")
T.eq("safety unknown at first", (c:safetyStatus()), nil)
c:onMessage("stat/sonoff4ch/RESULT", '{"PulseTime1":{"Set":3700,"Remaining":0}}', 0)
c:onMessage("stat/sonoff4ch/RESULT", '{"PulseTime2":{"Set":0,"Remaining":0}}', 0)
c:onMessage("stat/sonoff4ch/RESULT", '{"PulseTime3":{"Set":3700,"Remaining":0}}', 0)
c:onMessage("stat/sonoff4ch/RESULT", '{"PulseTime4":{"Set":3700,"Remaining":0}}', 0)
c:onMessage("stat/sonoff4ch/RESULT", '{"PowerOnState":3}', 0)
local ok, text = c:safetyStatus()
T.eq("a zone without PulseTime is a problem", ok, false)
T.contains("names PulseTime2", text, "PulseTime2 off")
T.contains("names PowerOnState", text, "PowerOnState 3")
c:onMessage("stat/sonoff4ch/RESULT", '{"PulseTime2":{"Set":3700,"Remaining":0}}', 0)
c:onMessage("stat/sonoff4ch/RESULT", '{"PowerOnState":0}', 0)
T.eq("safety OK", (c:safetyStatus()), true)

c = newController()
T.truthy("start zone 2", c:startZone(2, 600, 1000, "Manual"))
T.eq("ON sent", lastPub(), "cmnd/sonoff4ch/POWER2=ON")
T.eq("Zone Started event", evs[#evs], "Zone Started:2")
c:startZone(3, 600, 1000, "Manual")
T.eq("two zones may run together (no interlock)", c:activeZones(), { 2, 3 })
c:tick(1599)
T.eq("still on before the end", c:activeZones(), { 2, 3 })
c:tick(1600)
T.eq("both off at the end", c:activeZones(), {})
T.contains("OFF sent", table.concat(pubs, " "), "cmnd/sonoff4ch/POWER2=OFF")
T.contains("Zone Stopped event", table.concat(evs, " "), "Zone Stopped:2")

c = newController()
c:startZone(1, 99999, 0, "Manual")
T.eq("run capped at Max Run", c.runs[1].seconds, 3600)

-- An OFF the device does not confirm is sent again.
c = newController()
c:startZone(1, 60, 0)
c:onMessage("stat/sonoff4ch/POWER1", "ON", 1)
c:tick(60)
local offs = 0
for _, p in ipairs(pubs) do
  if p == "cmnd/sonoff4ch/POWER1=OFF" then
    offs = offs + 1
  end
end
T.eq("one OFF", offs, 1)
c:tick(60 + Irrigation.OFF_RETRY_SECONDS)
T.eq("OFF re-sent", lastPub(), "cmnd/sonoff4ch/POWER1=OFF")
c:onMessage("stat/sonoff4ch/POWER1", "OFF", 75)
local n = #pubs
c:tick(200)
T.eq("no more OFFs once confirmed", #pubs, n)

-- PulseTime (or the button) closes the valve: the driver follows.
c = newController()
c:startZone(1, 600, 0)
c:onMessage("stat/sonoff4ch/RESULT", '{"POWER1":"OFF"}', 2)
T.eq("an OFF inside the grace window is ignored", c:activeZones(), { 1 })
c:onMessage("stat/sonoff4ch/RESULT", '{"POWER1":"OFF"}', 30)
T.eq("an OFF from the device ends the run", c:activeZones(), {})

-- Switched on at the device: tracked and closed at Max Run.
c = newController()
c:onMessage("stat/sonoff4ch/POWER3", "ON", 0)
T.eq("tracked", c:activeZones(), { 3 })
T.eq("source Device", c.runs[3].source, "Device")
c:tick(3600)
T.eq("closed at Max Run", lastPub(), "cmnd/sonoff4ch/POWER3=OFF")

-------------------------------------------------------------------------------
T.section("Controller: device restart")
-------------------------------------------------------------------------------
c = newController()
c:onMessage("tele/sonoff4ch/LWT", "Online", 0)
c:startZone(1, 600, 0)
c:onMessage("tele/sonoff4ch/LWT", "Offline", 100)
T.eq("offline event", evs[#evs], "Device Offline")
c:onMessage("tele/sonoff4ch/LWT", "Online", 200)
T.eq("resumed: ON sent again", lastPub(), "cmnd/sonoff4ch/POWER1=ON")
c:onMessage("stat/sonoff4ch/POWER1", "OFF", 201)
T.eq("boot OFF inside the grace window ignored", c:activeZones(), { 1 })
T.eq("end time kept", c.runs[1].endsAt, 600)

c = newController({ resume = false })
c:onMessage("tele/sonoff4ch/LWT", "Online", 0)
c:startZone(1, 600, 0)
c:onMessage("tele/sonoff4ch/LWT", "Offline", 100)
c:onMessage("tele/sonoff4ch/LWT", "Online", 200)
T.eq("not resumed when Resume is off", c:activeZones(), {})

c = newController()
c:onMessage("tele/sonoff4ch/LWT", "Online", 0)
c:startZone(1, 600, 0)
c:onMessage("tele/sonoff4ch/LWT", "Offline", 100)
c:onMessage("tele/sonoff4ch/LWT", "Online", 570)
T.eq("not resumed with under a minute left", c:activeZones(), {})

-------------------------------------------------------------------------------
T.section("Controller: programs")
-------------------------------------------------------------------------------
local function program(index, stepsText, extra)
  local p = {
    index = index,
    name = "P" .. index,
    enabled = true,
    times = Irrigation.parseTimes("06:00"),
    days = Irrigation.parseDays("Daily"),
    steps = Irrigation.parseSteps(stepsText, 4),
    weather = true,
  }
  for k, v in pairs(extra or {}) do
    p[k] = v
  end
  return p
end

c = newController({ programs = { program(1, "1=1,2=2") } })
local lt = { year = 2026, month = 12, day = 12, hour = 6, min = 0, wday = 7 }
c:checkSchedule(1000, lt)
T.eq("program started at its time", c:activeZones(), { 1 })
T.contains("Program Started event", table.concat(evs, " "), "Program Started:P1")
c:checkSchedule(1010, lt)
T.eq("not started twice in the same minute", #c.queue, 1)
c:tick(1060)
T.eq("zone 1 done, gap before zone 2", c:activeZones(), {})
c:tick(1065)
T.eq("zone 2 after the gap", c:activeZones(), { 2 })
c:tick(1185)
T.eq("program done", c:isWatering(), false)
T.eq("Program Finished event", evs[#evs], "Program Finished:P1")

c = newController({ programs = { program(1, "1=1", { days = Irrigation.parseDays("Mon") }) } })
c:checkSchedule(1000, lt)
T.eq("not on a Saturday", c:isWatering(), false)

c = newController({ programs = { program(1, "1=10,2=10") } })
c:setWeather({ percent = 50, skip = false })
c:runProgram(1, 0)
T.eq("weather scales the run time", c.runs[1].seconds, 300)
T.eq("and the queued step", c.queue[1].seconds, 300)

c = newController({ programs = { program(1, "1=10") } })
c:setWeather({ percent = 100, skip = true, reason = "rain" })
T.falsy("weather skip", (c:runProgram(1, 0)))
T.eq("Program Skipped event", evs[#evs], "Program Skipped:P1")
T.truthy("a manual run ignores the skip", (c:runProgram(1, 0, { manual = true })))

c = newController({ programs = { program(1, "1=10", { weather = false }) } })
c:setWeather({ percent = 50, skip = true })
c:runProgram(1, 0)
T.eq("Weather Adjust off: full time, no skip", c.runs[1].seconds, 600)

c = newController({ programs = { program(1, "1=10") } })
c:setRainDelay(24, 0)
T.falsy("rain delay skips", (c:runProgram(1, 3600)))
T.truthy("after the delay it runs", (c:runProgram(1, 24 * 3600 + 1)))

c = newController({ programs = { program(1, "1=10,2=10,3=10") } })
c:runProgram(1, 0)
c:stopAll(10)
T.eq("Stop All empties the queue", { #c.queue, #c:activeZones() }, { 0, 0 })
T.contains("Stop All sends OFF to every zone", table.concat(pubs, " "), "cmnd/sonoff4ch/POWER4=OFF")
T.eq("Program Finished after Stop All", evs[#evs], "Program Finished:P1")

c = newController({ programs = { program(1, "1=10") } })
c:onMessage("tele/sonoff4ch/LWT", "Offline", 0)
T.falsy("a scheduled program is skipped while the device is offline", (c:runProgram(1, 0)))

c = newController({ fullTopic = "%topic%/%prefix%/", programs = {} })
c:startZone(1, 60, 0)
T.eq("custom full topic", lastPub(), "sonoff4ch/cmnd/POWER1=ON")

-------------------------------------------------------------------------------
T.section("Driver")
-------------------------------------------------------------------------------
local sent = {}
C4.SendToProxy = function(_, binding, command, params)
  sent[#sent + 1] = { binding = binding, command = command, params = params or {} }
end
local function take(command)
  local out = {}
  for _, m in ipairs(sent) do
    if m.command == command then
      out[#out + 1] = m.params
    end
  end
  return out
end
local function published()
  local out = {}
  for _, p in ipairs(take("PUBLISH")) do
    out[#out + 1] = p.topic .. "=" .. p.payload
  end
  return out
end

local realGetDriverConfigInfo = C4.GetDriverConfigInfo
C4.GetDriverConfigInfo = function(c4, section)
  if section == "minimum_os_version" then
    return "3.3.0"
  end
  return realGetDriverConfigInfo(c4, section)
end
local xml = assert(io.open("drivers/cp_mqtt_irrigation/driver.xml")):read("*a")
for block in xml:gmatch("<property>(.-)</property>") do
  Properties[block:match("<name>(.-)</name>")] = block:match("<default>(.-)</default>") or ""
end
Properties["Log Level"] = "2 - Warning"
local lists = {}
C4.UpdateProperty = function(_, name, value)
  Properties[name] = value
end
C4.UpdatePropertyList = function(_, name, items, current)
  lists[name] = { items = items, current = current }
end
Properties["Tasmota Topic"] = "sonoff4ch"
Properties["Program 1 Enabled"] = "Yes"
Properties["Program 1 Start Times"] = "06:00"
Properties["Program 1 Zones"] = "1=10,2=5"
Properties["Program 2 Zones"] = "9=10"
ShimSetDevices({
  [900] = { deviceName = "MQTT Broker", driverFileName = "cp_mqtt_broker.c4z" },
  [12345] = { deviceName = "Irrigation", driverFileName = "cp_mqtt_irrigation.c4z" },
})
local okStart, errStart = T.capture(function()
  dofile("drivers/cp_mqtt_irrigation/driver.lua")
  OnDriverInit()
  OnDriverLateInit()
end)
T.check("the driver starts", okStart, errStart)
T.eq("it connects itself to the broker", C4:GetBoundProviderDevice(12345, 5002), 900)
T.contains("bad program settings are shown", Properties["Program Errors"], "P2: zone 9 does not exist")

sent = {}
T.capture(function()
  ReceivedFromProxy(5002, "BROKER_CONNECTED", {})
end)
local subs = {}
for _, m in ipairs(take("SUBSCRIBE")) do
  subs[m.topic] = true
end
T.truthy("subscribed to LWT", subs["tele/sonoff4ch/LWT"])
T.truthy("subscribed to RESULT", subs["stat/sonoff4ch/RESULT"])
T.contains(
  "safety settings applied on connect",
  table.concat(published(), " "),
  "cmnd/sonoff4ch/Backlog=PulseTime1 3700; PulseTime2 3700; PulseTime3 3700; PulseTime4 3700; PowerOnState 0"
)
T.truthy("asks for the discovered devices", #take("GET_TASMOTA_DEVICES") > 0)

sent = {}
T.capture(function()
  ExecuteCommand("Start Zone", { Zone = "3", Minutes = "2" })
end)
T.eq("Start Zone publishes ON", published()[1], "cmnd/sonoff4ch/POWER3=ON")
T.capture(function()
  ExecuteCommand("Stop All", {})
end)
T.contains("Stop All publishes OFF", table.concat(published(), " "), "cmnd/sonoff4ch/POWER3=OFF")

-- Discovery fills in the topic and zones.
sent = {}
T.capture(function()
  ExecuteCommand("TASMOTA_DEVICES", {
    devices = JSON:encode({
      { mac = "AA:BB:CC:DD:EE:FF", topic = "garden", name = "Garden", loads = { { id = "r1", label = "Relay 1" } } },
      { type = "shelly", mac = "11", topic = "shelly", name = "Shelly", loads = { { id = "x", label = "x" } } },
    }),
  })
end)
T.contains("Tasmota device listed", lists["Discovered Device"].items, "Garden [garden]")
T.excludes("Shelly left out", lists["Discovered Device"].items, "Shelly")
T.capture(function()
  Properties["Discovered Device"] = "Garden [garden]"
  OnPropertyChanged("Discovered Device")
end)
T.eq("device requested", take("GET_TASMOTA_DEVICE")[1].mac, "AA:BB:CC:DD:EE:FF")
sent = {}
T.capture(function()
  ExecuteCommand("TASMOTA_DEVICE", {
    mac = "AA:BB:CC:DD:EE:FF",
    device = JSON:encode({
      mac = "AA:BB:CC:DD:EE:FF",
      topic = "garden",
      fullTopic = "%prefix%/%topic%/",
      prefixes = { "cmnd", "stat", "tele" },
      relays = { 1, 1, 0, 0 },
      friendlyNames = { "Lawn", "Hedge" },
      online = "Online",
      offline = "Offline",
    }),
  })
end)
T.eq("topic from discovery", Properties["Tasmota Topic"], "garden")
T.eq("zone count from the relays", Properties["Zone Count"], "2")
T.eq("zone name from the friendly name", Properties["Zone 1 Name"], "Lawn")
T.contains(
  "safety settings sent to the new device",
  table.concat(published(), " "),
  "cmnd/garden/Backlog=PulseTime1 3700; PulseTime2 3700; PowerOnState 0"
)

T.finish()
