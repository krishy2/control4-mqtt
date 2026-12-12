--- @module "mqtt.irrigation"
--- Irrigation controller for a plain Tasmota relay board (Sonoff 4CH and the
--- like) with 24VAC valves: zones, programs, the sequence runner and the
--- weather adjustment. The driver is the brain; Tasmota only switches relays.
---
--- Safety model:
---   * The driver sends both ON and OFF for every run.
---   * Tasmota PulseTime<n> is a fixed last-resort cap (Max Run Minutes): a
---     valve closes by itself if the controller, the broker or Wi-Fi is gone.
---   * Tasmota PowerOnState 0: relays come back OFF after a reboot or power
---     loss. The driver then decides whether to resume the interrupted run.
---
--- Pure Lua: no Control4 calls. Time comes in as epoch seconds and an
--- os.date("*t") style table, so the tests can drive it.

local Irrigation = {}
Irrigation.__index = Irrigation

Irrigation.MAX_ZONES = 8
Irrigation.MAX_PROGRAMS = 4

-- Tasmota PulseTime: 1..111 = 0.1 s steps, 112..64900 = seconds + 100.
Irrigation.PULSETIME_MIN = 112
Irrigation.PULSETIME_MAX = 64900

-- After an ON is sent, an OFF report inside this window is a stale state
-- (e.g. the boot state of a device that just came back), not a stop.
Irrigation.ON_GRACE_SECONDS = 5
-- An OFF the device has not confirmed is sent again after this long.
Irrigation.OFF_RETRY_SECONDS = 10
Irrigation.OFF_RETRIES = 3
-- A run with less than this left is not resumed after a device restart.
Irrigation.MIN_RESUME_SECONDS = 60

local DAY_NAMES = { "sun", "mon", "tue", "wed", "thu", "fri", "sat" }

local function trim(s)
  return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function round(x)
  return math.floor(x + 0.5)
end

local function clamp(x, lo, hi)
  if x < lo then
    return lo
  end
  if x > hi then
    return hi
  end
  return x
end

-----------------------------------------------------------------------
-- Parsing (pure)
-----------------------------------------------------------------------

--- "06:00, 18:30" -> { {hour = 6, min = 0}, {hour = 18, min = 30} }
--- @param text string
--- @return table[] times
--- @return string|nil err the first entry that could not be read
function Irrigation.parseTimes(text)
  local out = {}
  for part in tostring(text or ""):gmatch("[^,;]+") do
    local p = trim(part)
    if p ~= "" then
      local h, m = p:match("^(%d%d?):(%d%d)$")
      h, m = tonumber(h), tonumber(m)
      if h == nil or h > 23 or m > 59 then
        return out, "bad time '" .. p .. "' (use HH:MM)"
      end
      out[#out + 1] = { hour = h, min = m }
    end
  end
  return out
end

--- Days a program runs on.
---   "" or "Daily"           every day
---   "Odd" / "Even"          odd / even day of the month
---   "Mon,Wed,Fri"           those weekdays
--- @param text string
--- @return table days { mode = "daily"|"odd"|"even"|"weekdays", set = {[wday] = true} }
--- @return string|nil err
function Irrigation.parseDays(text)
  local t = trim(text):lower()
  if t == "" or t == "daily" or t == "every day" then
    return { mode = "daily" }
  end
  if t == "odd" or t == "even" then
    return { mode = t }
  end
  local set, any = {}, false
  for part in t:gmatch("[^,;%s]+") do
    local found = false
    for i, name in ipairs(DAY_NAMES) do
      if part:sub(1, 3) == name then
        set[i] = true
        found, any = true, true
      end
    end
    if not found then
      return { mode = "daily" }, "bad day '" .. part .. "' (use Mon,Tue,... or Daily, Odd, Even)"
    end
  end
  if not any then
    return { mode = "daily" }
  end
  return { mode = "weekdays", set = set }
end

--- Does a day spec include this date?
--- @param days table from parseDays
--- @param lt table os.date("*t") style: day, wday
--- @return boolean
function Irrigation.dayMatches(days, lt)
  if days.mode == "daily" then
    return true
  elseif days.mode == "odd" then
    return lt.day % 2 == 1
  elseif days.mode == "even" then
    return lt.day % 2 == 0
  end
  return days.set ~= nil and days.set[lt.wday] == true
end

--- "1=10, 2=15, 4=7.5" (zone = minutes) -> { {zone = 1, seconds = 600}, ... }
--- The order is the run order; a zone may appear more than once (cycle and soak).
--- @param text string
--- @param zoneCount integer
--- @return table[] steps
--- @return string|nil err
function Irrigation.parseSteps(text, zoneCount)
  local out = {}
  for part in tostring(text or ""):gmatch("[^,;]+") do
    local p = trim(part)
    if p ~= "" then
      local z, mins = p:match("^(%d+)%s*[=:]%s*([%d%.]+)$")
      z, mins = tonumber(z), tonumber(mins)
      if z == nil or mins == nil then
        return out, "bad step '" .. p .. "' (use zone=minutes)"
      end
      if z < 1 or z > (zoneCount or Irrigation.MAX_ZONES) then
        return out, "zone " .. z .. " does not exist"
      end
      if mins > 0 then
        out[#out + 1] = { zone = z, seconds = round(mins * 60) }
      end
    end
  end
  return out
end

--- Tasmota PulseTime value for a cap in minutes.
--- @param minutes number
--- @return integer
function Irrigation.pulseTimeValue(minutes)
  return clamp(round((tonumber(minutes) or 60) * 60) + 100, Irrigation.PULSETIME_MIN, Irrigation.PULSETIME_MAX)
end

-----------------------------------------------------------------------
-- Weather (pure)
-----------------------------------------------------------------------

--- Open-Meteo request for what weatherAdjust needs.
--- @param lat number
--- @param lon number
--- @return string url
function Irrigation.weatherUrl(lat, lon)
  return string.format(
    "https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f"
      .. "&daily=et0_fao_evapotranspiration,precipitation_sum,temperature_2m_min,temperature_2m_max"
      .. "&past_days=1&forecast_days=2&timezone=auto",
    lat,
    lon
  )
end

--- Watering adjustment from an Open-Meteo daily forecast.
---
---   percent = today's reference evapotranspiration (ET0, FAO-56) / the
---             site's design ET0, clamped to [minPercent, maxPercent]
---   skip    = rain yesterday + rain forecast today >= rainSkipMm,
---             or today's minimum temperature < freezeC
---
--- @param body table decoded Open-Meteo response
--- @param today string "YYYY-MM-DD" in the site's time zone
--- @param cfg table { referenceEt0, minPercent, maxPercent, rainSkipMm, freezeC }
--- @return table result { percent, skip, reason, et0, rain, tmin, tmax, summary }
function Irrigation.weatherAdjust(body, today, cfg)
  cfg = cfg or {}
  local daily = type(body) == "table" and body.daily or nil
  if type(daily) ~= "table" or type(daily.time) ~= "table" then
    return { percent = 100, skip = false, reason = "no weather data", summary = "No weather data" }
  end
  local idx
  for i, d in ipairs(daily.time) do
    if d == today then
      idx = i
    end
  end
  if idx == nil then
    return { percent = 100, skip = false, reason = "forecast does not cover " .. tostring(today), summary = "Stale" }
  end
  local function at(key, i)
    local arr = daily[key]
    return type(arr) == "table" and tonumber(arr[i]) or nil
  end
  local et0 = at("et0_fao_evapotranspiration", idx)
  local rainToday = at("precipitation_sum", idx) or 0
  local rainYesterday = idx > 1 and at("precipitation_sum", idx - 1) or 0
  local rain = rainToday + rainYesterday
  local tmin = at("temperature_2m_min", idx)
  local tmax = at("temperature_2m_max", idx)

  local ref = tonumber(cfg.referenceEt0) or 5
  local minP = tonumber(cfg.minPercent) or 30
  local maxP = tonumber(cfg.maxPercent) or 150
  local percent = 100
  if et0 ~= nil and ref > 0 then
    percent = clamp(round(et0 / ref * 100), minP, maxP)
  end

  local skip, reason = false, nil
  local rainSkip = tonumber(cfg.rainSkipMm)
  local freeze = tonumber(cfg.freezeC)
  if rainSkip ~= nil and rainSkip > 0 and rain >= rainSkip then
    skip, reason = true, string.format("rain %.1f mm (yesterday + today)", rain)
  elseif freeze ~= nil and tmin ~= nil and tmin < freeze then
    skip, reason = true, string.format("freeze risk, min %.1f C", tmin)
  end

  local summary = string.format(
    "ET0 %s mm, rain %.1f mm, %s..%s C",
    et0 and string.format("%.1f", et0) or "?",
    rain,
    tmin and string.format("%.0f", tmin) or "?",
    tmax and string.format("%.0f", tmax) or "?"
  )
  return {
    percent = percent,
    skip = skip,
    reason = reason,
    et0 = et0,
    rain = rain,
    tmin = tmin,
    tmax = tmax,
    summary = summary,
  }
end

-----------------------------------------------------------------------
-- Controller
-----------------------------------------------------------------------

--- @param opts table {
---   publish = function(topic, payload),   -- MQTT publish
---   onEvent = function(name, data),        -- "Zone Started", "Program Skipped", ...
---   onChange = function(self),             -- state changed (variables, properties)
---   log = logger (optional)
--- }
function Irrigation.new(opts)
  local self = setmetatable({}, Irrigation)
  opts = opts or {}
  self.publish = opts.publish or function() end
  self.onEvent = opts.onEvent or function() end
  self.onChange = opts.onChange or function() end
  self.log = opts.log
  self.cfg = {
    topic = "",
    fullTopic = "%prefix%/%topic%/",
    zoneCount = 4,
    zoneNames = {},
    maxRunMinutes = 60,
    gapSeconds = 0,
    resume = true,
    stateOn = "ON",
    stateOff = "OFF",
    online = "Online",
    offline = "Offline",
    programs = {},
  }
  self.zoneOn = {} -- [zone] = true/false as reported by the device
  self.runs = {} -- [zone] = { endsAt, seconds, source, seq, graceUntil }
  self.queue = {} -- { zone, seconds, source }
  self.nextStepAt = 0
  self.pendingOff = {} -- [zone] = { at, tries }
  self.started = {} -- ["p:YYYY-MM-DD:HH:MM"] = true, scheduled starts already done
  self.online = nil -- nil = unknown
  self.rainDelayUntil = 0
  self.weather = nil -- last weatherAdjust result
  self.safety = {} -- what the device reported: pulse[n], powerOnState
  return self
end

function Irrigation:_log(level, fmt, ...)
  if self.log and self.log[level] then
    self.log[level](self.log, fmt, ...)
  end
end

--- @param cfg table see Irrigation.new for the keys; programs = { {index, name, enabled, times, days, steps, weather} }
function Irrigation:configure(cfg)
  for k, v in pairs(cfg or {}) do
    self.cfg[k] = v
  end
  self.cfg.zoneCount = clamp(tonumber(self.cfg.zoneCount) or 4, 1, Irrigation.MAX_ZONES)
  self.cfg.maxRunMinutes = clamp(tonumber(self.cfg.maxRunMinutes) or 60, 1, 1080)
  self.cfg.gapSeconds = math.max(0, tonumber(self.cfg.gapSeconds) or 0)
end

function Irrigation:zoneName(zone)
  local n = self.cfg.zoneNames[zone]
  if n == nil or n == "" then
    return "Zone " .. zone
  end
  return n
end

function Irrigation:maxRunSeconds()
  return round(self.cfg.maxRunMinutes * 60)
end

--- Build a topic from the Tasmota full topic pattern.
--- @param prefix string "cmnd" | "stat" | "tele"
--- @param command string
function Irrigation:topic(prefix, command)
  local ft = self.cfg.fullTopic
  if ft == nil or ft == "" then
    ft = "%prefix%/%topic%/"
  end
  local function rep(s, key, value)
    return (s:gsub("%%" .. key .. "%%", (tostring(value):gsub("%%", "%%%%"))))
  end
  ft = rep(ft, "prefix", (self.cfg.prefixes or {})[prefix] or prefix)
  ft = rep(ft, "topic", self.cfg.topic or "")
  ft = rep(ft, "hostname", self.cfg.hostname or "")
  ft = rep(ft, "id", self.cfg.deviceId or "")
  if ft:sub(-1) ~= "/" then
    ft = ft .. "/"
  end
  return ft .. command
end

--- Topics the driver must subscribe to.
function Irrigation:subscriptions()
  if self.cfg.topic == nil or self.cfg.topic == "" then
    return {}
  end
  local list = {
    self:topic("stat", "RESULT"),
    self:topic("stat", "POWER"),
    self:topic("tele", "STATE"),
    self:topic("tele", "LWT"),
  }
  for z = 1, self.cfg.zoneCount do
    list[#list + 1] = self:topic("stat", "POWER" .. z)
  end
  return list
end

--- Backlog that sets the device's safety settings.
function Irrigation:safetyBacklog()
  local parts = {}
  local pt = Irrigation.pulseTimeValue(self.cfg.maxRunMinutes)
  for z = 1, self.cfg.zoneCount do
    parts[#parts + 1] = "PulseTime" .. z .. " " .. pt
  end
  parts[#parts + 1] = "PowerOnState 0"
  return table.concat(parts, "; ")
end

--- Backlog that asks the device for its safety settings.
function Irrigation:safetyQueryBacklog()
  local parts = {}
  for z = 1, self.cfg.zoneCount do
    parts[#parts + 1] = "PulseTime" .. z
  end
  parts[#parts + 1] = "PowerOnState"
  return table.concat(parts, "; ")
end

--- Are the device's safety settings what they should be?
--- @return boolean|nil ok nil = not known yet
--- @return string text
function Irrigation:safetyStatus()
  local want = Irrigation.pulseTimeValue(self.cfg.maxRunMinutes)
  local problems, unknown = {}, false
  for z = 1, self.cfg.zoneCount do
    local v = self.safety.pulse and self.safety.pulse[z]
    if v == nil then
      unknown = true
    elseif v == 0 then
      problems[#problems + 1] = "PulseTime" .. z .. " off"
    elseif v > want then
      problems[#problems + 1] = "PulseTime" .. z .. " " .. v .. " > " .. want
    end
  end
  if self.safety.powerOnState == nil then
    unknown = true
  elseif self.safety.powerOnState ~= 0 then
    problems[#problems + 1] = "PowerOnState " .. self.safety.powerOnState .. " (want 0)"
  end
  if #problems > 0 then
    return false, table.concat(problems, ", ")
  end
  if unknown then
    return nil, "Unknown"
  end
  return true, "OK (cap " .. self.cfg.maxRunMinutes .. " min, PowerOnState 0)"
end

function Irrigation:applySafety()
  self.publish(self:topic("cmnd", "Backlog"), self:safetyBacklog())
  self.publish(self:topic("cmnd", "Backlog"), self:safetyQueryBacklog())
end

function Irrigation:requestState()
  local parts = {}
  for z = 1, self.cfg.zoneCount do
    parts[#parts + 1] = "Power" .. z
  end
  self.publish(self:topic("cmnd", "Backlog"), table.concat(parts, "; "))
end

-----------------------------------------------------------------------
-- Zones
-----------------------------------------------------------------------

function Irrigation:_send(zone, on)
  self.publish(self:topic("cmnd", "POWER" .. zone), on and "ON" or "OFF")
end

--- Start a zone.
--- @param zone integer
--- @param seconds number
--- @param now number epoch seconds
--- @param source string|nil "Manual", a program name, "Device"
--- @param seq boolean|nil part of a program sequence
--- @return boolean ok
--- @return string|nil err
function Irrigation:startZone(zone, seconds, now, source, seq)
  zone = tonumber(zone)
  if zone == nil or zone < 1 or zone > self.cfg.zoneCount then
    return false, "no such zone"
  end
  seconds = tonumber(seconds) or 0
  if seconds <= 0 then
    return false, "duration must be more than 0"
  end
  local cap = self:maxRunSeconds()
  if seconds > cap then
    self:_log("warn", "%s: %d s is longer than Max Run (%d s); capped", self:zoneName(zone), seconds, cap)
    seconds = cap
  end
  self.pendingOff[zone] = nil
  self.runs[zone] = {
    endsAt = now + seconds,
    seconds = seconds,
    source = source or "Manual",
    seq = seq or false,
    graceUntil = now + Irrigation.ON_GRACE_SECONDS,
  }
  self:_send(zone, true)
  self:_log("info", "%s on for %d s (%s)", self:zoneName(zone), seconds, source or "Manual")
  self.onEvent("Zone Started", { zone = zone, seconds = seconds, source = source or "Manual" })
  self.onChange(self)
  return true
end

--- Stop a zone.
--- @param zone integer
--- @param now number
--- @param reason string|nil
--- @param byDevice boolean|nil the device already reported OFF
function Irrigation:stopZone(zone, now, reason, byDevice)
  zone = tonumber(zone)
  if zone == nil or zone < 1 or zone > Irrigation.MAX_ZONES then
    return
  end
  local run = self.runs[zone]
  self.runs[zone] = nil
  if not byDevice then
    self:_send(zone, false)
    self.pendingOff[zone] = { at = now + Irrigation.OFF_RETRY_SECONDS, tries = 0 }
  end
  if run ~= nil then
    self:_log("info", "%s off (%s)", self:zoneName(zone), reason or "done")
    self.onEvent("Zone Stopped", { zone = zone, source = run.source, reason = reason or "done" })
    if run.seq then
      self.nextStepAt = now + self.cfg.gapSeconds
      self:_checkProgramFinished(run.source)
    end
  end
  self.onChange(self)
end

--- Stop everything: queue, running zones, and an OFF to every relay.
function Irrigation:stopAll(now, reason)
  local programs = {}
  for _, step in ipairs(self.queue) do
    programs[step.source] = true
  end
  self.queue = {}
  for z = 1, self.cfg.zoneCount do
    if self.runs[z] and self.runs[z].seq then
      programs[self.runs[z].source] = true
    end
    if self.runs[z] then
      self.runs[z].seq = false
      self:stopZone(z, now, reason or "stop all")
    else
      self:_send(z, false)
    end
  end
  for name in pairs(programs) do
    self.onEvent("Program Finished", { program = name, reason = reason or "stopped" })
  end
  self.onChange(self)
end

function Irrigation:_checkProgramFinished(name)
  for _, step in ipairs(self.queue) do
    if step.source == name then
      return
    end
  end
  for _, run in pairs(self.runs) do
    if run.seq and run.source == name then
      return
    end
  end
  self.onEvent("Program Finished", { program = name, reason = "done" })
end

--- Zones on now, in zone order.
function Irrigation:activeZones()
  local out = {}
  for z = 1, Irrigation.MAX_ZONES do
    if self.runs[z] then
      out[#out + 1] = z
    end
  end
  return out
end

function Irrigation:isWatering()
  return next(self.runs) ~= nil or #self.queue > 0
end

--- The program running now (sequence), or nil.
function Irrigation:currentProgram()
  for _, run in pairs(self.runs) do
    if run.seq then
      return run.source
    end
  end
  if self.queue[1] then
    return self.queue[1].source
  end
  return nil
end

--- Seconds left on the longest running zone (0 when idle).
function Irrigation:remaining(now)
  local left = 0
  for _, run in pairs(self.runs) do
    left = math.max(left, run.endsAt - now)
  end
  return math.max(0, left)
end

-----------------------------------------------------------------------
-- Programs
-----------------------------------------------------------------------

function Irrigation:program(index)
  for _, p in ipairs(self.cfg.programs or {}) do
    if p.index == index then
      return p
    end
  end
  return nil
end

--- Queue a program's steps.
--- @param index integer
--- @param now number
--- @param opts table|nil { manual = bool (ignore rain delay and weather skip) }
--- @return boolean started
--- @return string|nil why not
function Irrigation:runProgram(index, now, opts)
  opts = opts or {}
  local p = self:program(index)
  if p == nil then
    return false, "no such program"
  end
  local name = p.name ~= "" and p.name or ("Program " .. index)
  local function skip(reason)
    self:_log("info", "%s skipped: %s", name, reason)
    self.onEvent("Program Skipped", { program = name, reason = reason })
    return false, reason
  end
  if #(p.steps or {}) == 0 then
    return skip("no zones")
  end
  if not opts.manual then
    if now < self.rainDelayUntil then
      return skip("rain delay")
    end
    if self.online == false then
      return skip("device offline")
    end
  end
  local percent = 100
  if p.weather and self.weather ~= nil then
    if self.weather.skip and not opts.manual then
      return skip(self.weather.reason or "weather")
    end
    percent = self.weather.percent or 100
  end
  for _, q in ipairs(self.queue) do
    if q.source == name then
      return skip("already queued")
    end
  end
  for _, run in pairs(self.runs) do
    if run.seq and run.source == name then
      return skip("already running")
    end
  end
  local added = 0
  for _, step in ipairs(p.steps) do
    local seconds = round(step.seconds * percent / 100)
    if seconds > 0 then
      self.queue[#self.queue + 1] = { zone = step.zone, seconds = seconds, source = name }
      added = added + 1
    end
  end
  if added == 0 then
    return skip("nothing left after the weather adjustment")
  end
  self:_log("info", "%s queued: %d steps at %d%%", name, added, percent)
  self.onEvent("Program Started", { program = name, percent = percent })
  self:tick(now)
  self.onChange(self)
  return true
end

--- Scheduled starts due at this minute.
--- @param now number epoch seconds
--- @param lt table os.date("*t", now)
function Irrigation:checkSchedule(now, lt)
  local date = string.format("%04d-%02d-%02d", lt.year, lt.month, lt.day)
  for _, p in ipairs(self.cfg.programs or {}) do
    if p.enabled and Irrigation.dayMatches(p.days or { mode = "daily" }, lt) then
      for _, t in ipairs(p.times or {}) do
        if t.hour == lt.hour and t.min == lt.min then
          local key = string.format("%d:%s:%02d:%02d", p.index, date, t.hour, t.min)
          if not self.started[key] then
            self.started[key] = true
            self:runProgram(p.index, now)
          end
        end
      end
    end
  end
  -- Forget keys from other days.
  for key in pairs(self.started) do
    if not key:find(date, 1, true) then
      self.started[key] = nil
    end
  end
end

--- Run timers: end runs, start the next sequence step, re-send unconfirmed OFFs.
--- Call every few seconds, and whenever something changes.
--- @param now number
function Irrigation:tick(now)
  for z, run in pairs(self.runs) do
    if now >= run.endsAt then
      self:stopZone(z, now, "time up")
    end
  end
  local seqRunning = false
  for _, run in pairs(self.runs) do
    if run.seq then
      seqRunning = true
    end
  end
  if not seqRunning and #self.queue > 0 and now >= self.nextStepAt then
    local step = table.remove(self.queue, 1)
    self:startZone(step.zone, step.seconds, now, step.source, true)
  end
  for z, p in pairs(self.pendingOff) do
    if self.zoneOn[z] == false then
      self.pendingOff[z] = nil
    elseif now >= p.at then
      if p.tries >= Irrigation.OFF_RETRIES then
        self:_log("error", "%s does not confirm OFF", self:zoneName(z))
        self.pendingOff[z] = nil
      else
        p.tries = p.tries + 1
        p.at = now + Irrigation.OFF_RETRY_SECONDS
        self:_send(z, false)
      end
    end
  end
end

function Irrigation:setRainDelay(hours, now)
  hours = tonumber(hours) or 0
  self.rainDelayUntil = hours > 0 and (now + round(hours * 3600)) or 0
  self.onChange(self)
end

function Irrigation:setWeather(result)
  self.weather = result
  self.onChange(self)
end

-----------------------------------------------------------------------
-- Device messages
-----------------------------------------------------------------------

function Irrigation:_onPower(zone, value, now)
  if zone == nil or zone < 1 or zone > self.cfg.zoneCount then
    return
  end
  local v = tostring(value):upper()
  local on
  if v == tostring(self.cfg.stateOn):upper() or v == "ON" or v == "1" then
    on = true
  elseif v == tostring(self.cfg.stateOff):upper() or v == "OFF" or v == "0" then
    on = false
  else
    return
  end
  local was = self.zoneOn[zone]
  self.zoneOn[zone] = on
  local run = self.runs[zone]
  if on then
    self.pendingOff[zone] = nil
    if run == nil then
      -- Switched on at the device (web page, button) or a resumed run we no
      -- longer track: the driver still closes it at Max Run.
      self.runs[zone] = {
        endsAt = now + self:maxRunSeconds(),
        seconds = self:maxRunSeconds(),
        source = "Device",
        seq = false,
        graceUntil = now,
      }
      self:_log("info", "%s switched on at the device", self:zoneName(zone))
      self.onEvent("Zone Started", { zone = zone, seconds = self:maxRunSeconds(), source = "Device" })
    end
  else
    self.pendingOff[zone] = nil
    if run ~= nil and now >= run.graceUntil then
      -- PulseTime, the device's button or web page closed it.
      self:stopZone(zone, now, "stopped at the device", true)
    end
  end
  if was ~= on then
    self.onChange(self)
  end
end

local function decodeJson(payload)
  if type(payload) == "table" then
    return payload
  end
  if type(payload) ~= "string" or payload:sub(1, 1) ~= "{" then
    return nil
  end
  local ok, t = pcall(JSON.decode, JSON, payload)
  if ok and type(t) == "table" then
    return t
  end
  return nil
end

function Irrigation:_onJson(t, now)
  for k, v in pairs(t) do
    local key = tostring(k):upper()
    if key == "POWER" then
      self:_onPower(1, v, now)
    else
      local n = tonumber(key:match("^POWER(%d+)$"))
      if n then
        self:_onPower(n, v, now)
      end
      local p = tonumber(key:match("^PULSETIME(%d+)$"))
      if p then
        local set = type(v) == "table" and (v.Set or v.set) or v
        self.safety.pulse = self.safety.pulse or {}
        self.safety.pulse[p] = tonumber(set)
        self.onChange(self)
      end
      if key == "POWERONSTATE" then
        self.safety.powerOnState = tonumber(v)
        self.onChange(self)
      end
    end
  end
end

--- Device online state changed.
function Irrigation:setOnline(online, now)
  local was = self.online
  self.online = online
  if online == was then
    return
  end
  if online then
    self.onEvent("Device Online", {})
    if was == false then
      -- Back after a restart: relays came up OFF (PowerOnState 0).
      for z, run in pairs(self.runs) do
        local left = run.endsAt - now
        if self.cfg.resume and left >= Irrigation.MIN_RESUME_SECONDS then
          self:_log("info", "%s resumed after device restart, %d s left", self:zoneName(z), left)
          run.graceUntil = now + Irrigation.ON_GRACE_SECONDS
          self:_send(z, true)
        else
          self:stopZone(z, now, "device restarted")
        end
      end
    end
  else
    self.onEvent("Device Offline", {})
  end
  self.onChange(self)
end

--- An MQTT message on one of our topics.
--- @return boolean handled
function Irrigation:onMessage(topic, payload, now)
  if topic == self:topic("tele", "LWT") then
    local p = tostring(payload)
    if p == self.cfg.online then
      self:setOnline(true, now)
    elseif p == self.cfg.offline then
      self:setOnline(false, now)
    end
    return true
  end
  if topic == self:topic("stat", "POWER") then
    self:_onPower(1, payload, now)
    return true
  end
  local statPrefix = self:topic("stat", "")
  if topic:sub(1, #statPrefix) == statPrefix then
    local n = tonumber(topic:sub(#statPrefix + 1):match("^POWER(%d+)$"))
    if n then
      self:_onPower(n, payload, now)
      return true
    end
  end
  if topic == self:topic("stat", "RESULT") or topic == self:topic("tele", "STATE") then
    local t = decodeJson(payload)
    if t then
      self:_onJson(t, now)
    end
    return true
  end
  return false
end

--- One line for the status property.
function Irrigation:statusText(now)
  local parts = {}
  for _, z in ipairs(self:activeZones()) do
    local run = self.runs[z]
    local left = math.max(0, run.endsAt - now)
    parts[#parts + 1] = string.format("%s %d:%02d left", self:zoneName(z), math.floor(left / 60), left % 60)
  end
  if #self.queue > 0 then
    parts[#parts + 1] = #self.queue .. " queued"
  end
  if #parts == 0 then
    return "Idle"
  end
  return table.concat(parts, ", ")
end

return Irrigation
