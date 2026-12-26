--!nonstrict
-- Rust draws the scene and pixel HUD. Noctalia owns settings, location and time selection.
local UA = "PixelWeather/0.5.0 (https://github.com/ovestokke/noctalia-plugins)"
local tr = noctalia.tr
local MOTIFS = {fjord = true, bryggene = true, tjern = true, munkegata = true, new_york = true}
local TEMP_UNITS = {c = true, k = true}
local place, activeMotif, activeTempUnit, socketPath, source, status, deadline, ready
local generation, errorText = 0, nil
local render, start
local selected, lastStatus, lastDate, lastSavedKey
local pending, awaitingLive, pollStatus
local CACHE_TTL_SEC = 6 * 3600

local function text(value, props)
  props = props or {}
  props.text = value
  props.maxLines = 1
  return ui.label(props)
end

local function button(title, action, variant)
  return ui.button({text = title, onClick = action, controlSize = "sm", variant = variant or "ghost"})
end

local function offline()
  return noctalia.getSetting("shell.offline_mode") == true
end

local function trim(value)
  if type(value) ~= "string" then return "" end
  return noctalia.string.trim(value)
end

local function number(value)
  return tonumber((tostring(value):gsub(",", ".")))
end

local function location(name, lat, lon)
  lat, lon = number(lat), number(lon)
  if not (lat and lon and math.abs(lat) <= 90 and math.abs(lon) <= 180) then return nil end
  name = trim(name)
  if name == "" then name = string.format("%.4f, %.4f", lat, lon) end
  return {name = name, lat = lat, lon = lon}
end

local function readJson(path)
  if not path or not noctalia.fileExists(path) then return nil end
  local raw = noctalia.readFile(path)
  if not raw then return nil end
  local data = noctalia.json.decode(raw)
  if type(data) == "table" then return data end
  return nil
end

local function configValue(key)
  if type(noctalia.getConfig) ~= "function" then return nil end
  return noctalia.getConfig(key)
end

local function resolveMotif()
  local value = trim(configValue("motif"))
  if MOTIFS[value] then return value end
  return "fjord"
end

local function resolveTempUnit()
  local value = trim(configValue("temp_unit"))
  if TEMP_UNITS[value] then return value end
  return "c"
end

local function formatTemp(value, unit)
  if unit == "k" then
    return string.format("%.0fK", math.floor(value + 273.15 + 0.5))
  end
  local formatted = string.format("%.0f", value)
  if formatted == "-0" then formatted = "0" end
  return formatted .. "°"
end

local function publishBarWeather(p, nextStatus)
  if type(noctalia.state) ~= "table" or type(noctalia.state.set) ~= "function" then return end
  if source == "met" and type(nextStatus) == "table" and type(nextStatus.weather) == "table"
      and type(nextStatus.weather.temperature_c) == "number" then
    noctalia.state.set("current_weather", {
      temp_c = nextStatus.weather.temperature_c,
      place = p and p.name or nil,
      unit = activeTempUnit or "c",
    })
  elseif source == "offline" then
    noctalia.state.set("current_weather", nil)
  end
end

local function placeKey(p, motif)
  return string.format("%s:%.4f,%.4f", motif or "fjord", p.lat, p.lon)
end

local function cachePath()
  local dir = noctalia.pluginDataDir()
  return dir and dir .. "/last-status.json"
end

local function loadCachedStatus(p, motif)
  local cached = readJson(cachePath())
  if type(cached) ~= "table" or cached.key ~= placeKey(p, motif) then return nil end
  if type(cached.saved_at_unix) ~= "number" or math.abs(os.time() - cached.saved_at_unix) > CACHE_TTL_SEC then
    return nil
  end
  local snap = cached.status
  if type(snap) ~= "table" or snap.version ~= 1 or snap.source ~= "met" then return nil end
  return snap
end

local function hasForecastData(snap)
  if type(snap) ~= "table" then return false end
  return (type(snap.hourly) == "table" and #snap.hourly > 0)
    or (type(snap.daily_samples) == "table" and #snap.daily_samples > 0)
end

local function saveCachedStatus(p, motif, nextStatus, raw)
  if source ~= "met" or not p or not hasForecastData(nextStatus) then return end
  local key = placeKey(p, motif)
  local saveKey = key .. ":" .. tostring(raw)
  if saveKey == lastSavedKey then return end
  local path = cachePath()
  if not path then return end
  local payload = {
    key = key,
    place = p.name,
    saved_at_unix = os.time(),
    status = {
      version = 1,
      source = "met",
      state = nextStatus.state,
      weather = nextStatus.weather,
      hourly = nextStatus.hourly,
      daily_samples = nextStatus.daily_samples,
      theme = nextStatus.theme,
    },
  }
  local encoded = noctalia.json.encode(payload)
  if encoded and noctalia.writeFile(path .. ".tmp", encoded) and noctalia.renameFile(path .. ".tmp", path) then
    lastSavedKey = saveKey
  end
end

local function resolvePlace()
  local customName = trim(configValue("location_name"))
  local latText = trim(configValue("latitude"))
  local lonText = trim(configValue("longitude"))
  local met = configValue("met_consent") == true

  if latText ~= "" or lonText ~= "" then
    local configured = location(customName, latText, lonText)
    if not configured then
      return nil, tr("invalid_coordinates")
    end
    configured.met = met
    return configured, nil
  end

  -- Fall back to Noctalia's local settings or location cache. Never trigger an automatic IP lookup.
  local chosen = nil
  local host = noctalia.getSetting("location") or {}
  local auto = host.auto_locate == true
  local address = host.address or ""
  local cache = noctalia.getenv("XDG_CACHE_HOME") or noctalia.expandPath("~/.cache")
  local cached = readJson(cache .. "/noctalia/location.json")
  if cached and cached.auto_locate == auto and (auto or (address ~= "" and cached.address == address)) then
    chosen = location(customName ~= "" and customName or cached.name, cached.latitude, cached.longitude)
  end
  if not chosen and not auto and address == "" then
    chosen = location(customName, host.latitude, host.longitude)
  end
  if not chosen then
    chosen = {name = customName ~= "" and customName or "Trondheim", lat = 63.4305, lon = 10.3951}
  end
  chosen.met = met
  return chosen, nil
end

local function stop()
  generation = generation + 1
  panel.setNeedsFrameTick(false)
  panel.setWantsSecondTicks(false)
  socketPath, ready, status = nil, false, nil
  selected, lastStatus, lastDate, pending, awaitingLive = nil, nil, nil, nil, nil
  panel.render(ui.box({})) -- disconnect the producer before changing locations
end

local function valid(w)
  return type(w) == "table" and type(w.temperature_c) == "number" and type(w.wind_mps) == "number"
    and type(w.precipitation_mm_per_hour) == "number" and type(w.forecast_at_unix) == "number"
end

local function selectHour(timestamp)
  if not ready or selected == timestamp then return end
  local path = socketPath .. ".hour"
  local value = timestamp and string.format("%.0f", timestamp) or "now"
  if noctalia.writeFile(path .. ".tmp", value) and noctalia.renameFile(path .. ".tmp", path) then
    selected, errorText = timestamp, nil
    -- A separate table distinguishes a pending return to Now (nil) from idle.
    local now = noctalia.nowMs()
    pending = {target = timestamp, nextRead = now + 16, expires = now + 600}
    panel.setNeedsFrameTick(true)
  else
    errorText = tr("select_failed")
  end
  render()
end

local fallback = {
  surface = "#162736", raised = "#39485c", foreground = "#fff0cf", muted = "#b9cbd5",
  temperature = "#efab72", precipitation = "#75c9df", selection = "#fff0cf", divider = "#39485c",
}

local function palette(theme)
  if type(theme) ~= "table" then return fallback end
  for key in pairs(fallback) do
    if type(theme[key]) ~= "string" or not theme[key]:match("^#%x%x%x%x%x%x$") then return fallback end
  end
  return theme
end

local function timeline(hours, w, theme, unit)
  local warm, cool, ink = theme.temperature, theme.precipitation, theme.selection
  if #hours == 0 then
    local fallbackKey = source == "offline" and "enable"
      or ((awaitingLive or (status and status.state == "loading")) and "loading" or "no_hours")
    local hint = errorText or tr(fallbackKey)
    return ui.column({height = 126, justify = "center", align = "center", fill = theme.surface}, {
      text(valid(w) and string.format("%s · %s %.1f mm/h", formatTemp(w.temperature_c, unit), tr("precipitation"), w.precipitation_mm_per_hour) or hint, {color = theme.muted})})
  end
  local low, high, peak = math.huge, -math.huge, 1
  for _, hour in ipairs(hours) do
    low = math.min(low, hour.temperature_c)
    high = math.max(high, hour.temperature_c)
    peak = math.max(peak, hour.precipitation_mm_per_hour)
  end
  local bars = {}
  local baseWidth = math.floor(500 / #hours)
  for i, hour in ipairs(hours) do
    local timestamp = hour.forecast_at_unix
    local now = valid(status.weather) and timestamp == status.weather.forecast_at_unix
    local width = now and math.max(28, baseWidth) or baseWidth
    local active = (not selected and now) or timestamp == selected
    local temp = 8 + math.floor(36 * (hour.temperature_c - low) / math.max(1, high - low))
    local rain = hour.precipitation_mm_per_hour > 0 and math.max(1, math.floor(44 * hour.precipitation_mm_per_hour / peak + 0.5)) or 0
    local label = now and tr("now") or ((active or (i-1) % 4 == 0) and os.date("%H", timestamp) or "")
    local pair = {ui.box({width = 8, height = temp, fill = active and ink or warm})}
    if rain > 0 then table.insert(pair, ui.box({width = 4, height = rain, fill = cool})) end
    table.insert(bars, ui.column({key = "hour-" .. timestamp, width = width, height = 76, gap = 4,
      align = "center", justify = "end", fill = active and theme.raised or theme.surface,
      onClick = function() if now then selectHour(nil) else selectHour(timestamp) end end}, {
        ui.row({height = 44, gap = 1, align = "end", justify = "center"}, pair),
        -- Noctalia collapses empty labels. Reserve the same baseline for every bar.
        text(label == "" and "\u{00a0}" or label, {fontSize = 11, height = 16, color = active and ink or theme.muted}),
        ui.box({height = 3, width = width, fill = active and ink or theme.surface}),
      }))
  end
  local when = errorText or (selected and os.date("%d.%m  %H:%M", selected) or tr(valid(w) and "now" or "pick_hour"))
  local tempLabel = valid(w) and formatTemp(w.temperature_c, unit) or tr("temperature")
  return ui.column({height = 126, gap = 6, paddingV = 6, fill = theme.surface}, {
    ui.row({height = 32, paddingH = 12, align = "center", gap = 16}, {
      text(when, {fontSize = 15, fontWeight = "semibold", color = errorText and "error" or theme.foreground, flexGrow = 1}),
      text(tempLabel, {color = warm}),
      text(valid(w) and string.format("%.1f mm/h", w.precipitation_mm_per_hour) or tr("precipitation"), {color = cool}),
      selected and button(tr("reset"), function() selectHour(nil) end, "secondary") or ui.box({width = 1}),
    }),
    ui.row({height = 76, justify = "center"}, bars),
  })
end

local weekdays = {tr("sun"), tr("mon"), tr("tue"), tr("wed"), tr("thu"), tr("fri"), tr("sat")}
local function dayIcon(code)
  code = type(code) == "string" and code or ""
  if code:find("thunder") then return "weather-cloud-lightning", 7 end
  if code:find("snow") or code:find("sleet") then return "weather-cloud-snow", 6 end
  if code:find("rain") then return "weather-cloud-rain", 5 end
  if code:find("fog") then return "weather-cloud-haze", 4 end
  if code:find("partlycloudy") or code:find("fair") then return "weather-cloud-sun", 2 end
  if code:find("cloudy") then return "weather-cloud", 3 end
  if code:find("clearsky") then return "weather-sun", 1 end
  return "weather-cloud-off", 0
end

local function week(samples, theme, unit)
  local now = os.time()
  -- Step from near local noon, not midnight: a DST change can shift the hour.
  local noon = now + (12 - os.date("*t", now).hour) * 3600
  local dates, days = {}, {}
  for i = 1, 7 do
    local at = noon + i * 86400
    local key = os.date("%Y-%m-%d", at)
    dates[i] = key
    days[key] = {name = weekdays[os.date("*t", at).wday], low = math.huge, high = -math.huge, rank = -1}
  end
  for _, point in ipairs(samples) do
    if type(point) == "table" and type(point.forecast_at_unix) == "number" and type(point.temperature_c) == "number" then
      local day = days[os.date("%Y-%m-%d", point.forecast_at_unix)]
      if day then
        day.low = math.min(day.low, point.temperature_c)
        day.high = math.max(day.high, point.temperature_c)
        local icon, priority = dayIcon(point.symbol_code)
        -- Precipitation wins; otherwise prefer the observation closest to midday.
        local distance = math.abs(os.date("*t", point.forecast_at_unix).hour - 12)
        local rank = priority == 0 and 0 or (priority >= 4 and priority * 100 or 0) + 13 - distance
        if rank > day.rank then day.icon, day.rank = icon, rank end
      end
    end
  end
  local cards = {}
  for _, key in ipairs(dates) do
    local day = days[key]
    if day.icon then
      table.insert(cards, ui.column({key = key, width = 72, align = "center", justify = "center", gap = 5}, {
        text(day.name, {fontSize = 13, fontWeight = "semibold", color = theme.foreground}),
        ui.glyph({name = day.icon, size = 20, color = theme.selection}),
        ui.row({align = "center", justify = "center", gap = 5}, {
          text(formatTemp(day.low, unit), {fontSize = 12, color = theme.muted}),
          text(formatTemp(day.high, unit), {fontSize = 12, fontWeight = "semibold", color = theme.foreground}),
        }),
      }))
    end
  end
  return ui.row({height = 83, width = 512, justify = "center", fill = theme.surface}, cards)
end

render = function()
  local w = status and status.weather
  local hours = {}
  if status and type(status.hourly) == "table" then
    for _, hour in ipairs(status.hourly) do
      if valid(hour) and #hours < 25 then
        table.insert(hours, hour)
        if selected == hour.forecast_at_unix then w = hour end
      end
    end
    if selected and (not valid(w) or selected ~= w.forecast_at_unix) then selected = nil end
  end
  local view = ready and ui.pixelStream({key = socketPath, path = socketPath, width = 512, height = 380, fit = "contain"})
      or ui.column({width = 512, height = 380, justify = "center", align = "center"}, {text(errorText or tr("starting_scene"))})
  local theme = palette(status and status.theme)
  local unit = activeTempUnit or resolveTempUnit()
  panel.render(ui.column({width = 512}, {
    view, timeline(hours, w, theme, unit), ui.box({height = 1, fill = theme.divider}),
    week(status and status.daily_samples or {}, theme, unit),
  }))
end

start = function()
  stop()
  local resolved, err = resolvePlace()
  if not resolved then
    place, errorText = nil, err
    render(); return
  end
  place, activeMotif, activeTempUnit, errorText = resolved, resolveMotif(), resolveTempUnit(), nil
  if source ~= "fixture" then source = place.met and not offline() and "met" or "offline" end
  if source == "met" then status = loadCachedStatus(place, activeMotif) end
  publishBarWeather(place, status)
  -- The bundled catalog includes its own engine. Source-only checkouts fall back to PATH.
  local bundled = noctalia.pluginDir() .. "/bin/pixel-weather"
  local helper = noctalia.fileExists(bundled) and bundled or "pixel-weather"
  local path = noctalia.getenv("XDG_RUNTIME_DIR") .. "/pixel-weather-" .. noctalia.nowMs() .. "-" .. generation .. ".sock"
  local args = {helper, path, activeMotif, "--lat", tostring(place.lat), "--lon", tostring(place.lon), "--status"}
  if source == "met" then
    table.insert(args, "--met-user-agent"); table.insert(args, UA)
  else
    table.insert(args, "--" .. source)
  end
  table.insert(args, "--temp-unit"); table.insert(args, activeTempUnit)
  table.insert(args, "--hud-locale"); table.insert(args, "en")
  table.insert(args, "--place-label")
  table.insert(args, place.name)
  if helper ~= bundled and not noctalia.commandExists(helper) then
    errorText = tr("missing_engine")
  elseif not noctalia.runAsync(args) then
    errorText = tr("start_failed")
  else
    local now = noctalia.nowMs()
    socketPath, deadline = path, now + 2500
    awaitingLive = {nextRead = 0, expires = now + 5000}
    panel.setNeedsFrameTick(true)
  end
  render()
end

function onOpen(context)
  if context == "location" then
    if type(noctalia.openSettings) == "function" then noctalia.openSettings() end
    if type(panel.close) == "function" then panel.close() end
    return
  end
  source = context == "fixture" and "fixture" or "offline"
  start()
end

function onConfigChanged()
  if source == "fixture" then return end
  start()
end

function onFrameTick()
  if not socketPath then return end
  if not ready then
    ready = noctalia.fileExists(socketPath)
    if not ready then
      if noctalia.nowMs() < deadline then return end
      panel.setNeedsFrameTick(false)
      awaitingLive = nil
      errorText = tr("no_stream")
      render()
      return
    end
    panel.setWantsSecondTicks(true)
    if not pollStatus(true) then render() end
    if not pending and not awaitingLive then panel.setNeedsFrameTick(false) end
    return
  end
  if pending or awaitingLive then
    pollStatus(true)
  else
    panel.setNeedsFrameTick(false)
  end
end

pollStatus = function(throttled)
  local now = noctalia.nowMs()
  local expired = pending and now >= pending.expires
  if expired then
    pending = nil
  elseif pending then
    if throttled and now < pending.nextRead then return false end
    pending.nextRead = now + 16
  elseif awaitingLive then
    if now >= awaitingLive.expires then
      awaitingLive = nil
      if not pending then panel.setNeedsFrameTick(false) end
    elseif throttled and now < awaitingLive.nextRead then
      return false
    else
      awaitingLive.nextRead = now + 16
    end
  end
  if not pending and not awaitingLive then panel.setNeedsFrameTick(false) end
  local raw = noctalia.readFile(socketPath .. ".json")
  local today = os.date("%Y-%m-%d")
  -- The old status may still match after a rapid A → B → A. Don't treat it
  -- as a new acknowledgement. On timeout reconcile even an unchanged file.
  if not expired and raw and raw == lastStatus and today == lastDate then return false end
  local nextStatus = raw and noctalia.json.decode(raw)
  if type(nextStatus) ~= "table" or nextStatus.version ~= 1 or nextStatus.source ~= source then
    if expired then
      selected = status and status.selected_at_unix or nil
      errorText = tr("unconfirmed")
      render()
      return true
    elseif not status and now > deadline + 2500 and not errorText then
      errorText = tr("no_data")
      render()
      return true
    end
    return false
  end
  local confirmed = type(nextStatus.selected_at_unix) == "number" and nextStatus.selected_at_unix or nil
  if pending then
    if confirmed ~= pending.target then return false end
    pending = nil
  end
  -- Keep cached hourly/daily data visible while the engine is still loading its first MET response.
  if nextStatus.state == "loading" and not hasForecastData(nextStatus) then
    lastStatus, lastDate = raw, today
    if not hasForecastData(status) then
      status = nextStatus
      render()
      return true
    end
    return false
  end
  awaitingLive = nil
  if not pending then panel.setNeedsFrameTick(false) end
  status, lastStatus, lastDate, errorText = nextStatus, raw, today, nil
  selected = confirmed
  saveCachedStatus(place, activeMotif, nextStatus, raw)
  publishBarWeather(place, nextStatus)
  render()
  return true
end

function update()
  if not ready then return end
  if source == "met" and offline() then start(); return end
  if not noctalia.fileExists(socketPath) then
    stop(); errorText = tr("disconnected"); render(); return
  end
  pollStatus()
end

function onClose()
  stop()
end
