--!nonstrict
-- Rust draws the fjord and pixel HUD. Noctalia owns consent, location and time selection.
local TERMS = "https://api.met.no/doc/TermsOfService"
local UA = "PixelWeather/0.1.0 https://github.com/ovestokke/noctalia-plugins"
local tr = noctalia.tr
local place, socketPath, source, status, deadline, ready
local draft, generation, errorText, busy = nil, 0, nil, false
local render, start, editPlace
local selected, lastStatus, lastDate
local pending, pollStatus

local function text(value, props)
  props = props or {}
  props.text = value
  props.maxLines = 1
  return ui.label(props)
end

local function button(title, action, variant)
  return ui.button({text = title, onClick = action, controlSize = "sm", variant = variant or "ghost"})
end

local function link(title, url)
  return button(title, function() noctalia.runAsync({"xdg-open", url}) end)
end

local function offline()
  return noctalia.getSetting("shell.offline_mode") == true
end

local function number(value)
  return tonumber((tostring(value):gsub(",", ".")))
end

local function location(name, lat, lon)
  lat, lon = number(lat), number(lon)
  if not (lat and lon and math.abs(lat) <= 90 and math.abs(lon) <= 180) then return nil end
  name = type(name) == "string" and noctalia.string.trim(name) or ""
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

local function settingsPath()
  local dir = noctalia.pluginDataDir()
  return dir and dir .. "/place.json"
end

local function initialPlace()
  local saved = readJson(settingsPath())
  local chosen = saved and location(saved.name, saved.lat, saved.lon)
  if chosen then
    chosen.met = saved.met == true
    return chosen
  end
  -- A local suggestion only. Never turn on the host's automatic IP lookup.
  local host = noctalia.getSetting("location") or {}
  local auto = host.auto_locate == true
  local address = host.address or ""
  local cache = noctalia.getenv("XDG_CACHE_HOME") or noctalia.expandPath("~/.cache")
  local cached = readJson(cache .. "/noctalia/location.json")
  if cached and cached.auto_locate == auto and (auto or (address ~= "" and cached.address == address)) then
    chosen = location(cached.name, cached.latitude, cached.longitude)
  end
  if not chosen and not auto and address == "" then
    chosen = location(nil, host.latitude, host.longitude)
  end
  if chosen then chosen.hint = tr("suggestion"); return chosen end
  return {name = "Trondheim", lat = 63.4305, lon = 10.3951, hint = tr("default_location")}
end

local function stop()
  generation = generation + 1
  panel.setNeedsFrameTick(false)
  panel.setWantsSecondTicks(false)
  socketPath, ready, status = nil, false, nil
  selected, lastStatus, lastDate, pending = nil, nil, nil, nil
  panel.render(ui.box({})) -- disconnect the producer before changing locations
end

local function save(live)
  local nextPlace = location(draft.name, draft.lat, draft.lon)
  if not nextPlace then
    errorText = tr("invalid_coordinates")
    render(); return
  end
  if nextPlace.name ~= draft.originalName and nextPlace.lat == draft.originalLat and nextPlace.lon == draft.originalLon then
    errorText = tr("changed_name")
    render(); return
  end
  if source == "fixture" then place = nextPlace; start(); return end
  if live and offline() then render(); return end
  nextPlace.met = live
  local path = settingsPath()
  if not path or not noctalia.writeFile(path .. ".tmp", noctalia.json.encode(nextPlace))
      or not noctalia.renameFile(path .. ".tmp", path) then
    errorText = tr("save_failed")
    render(); return
  end
  place = nextPlace
  start()
end

local function lookup(ip)
  if busy or offline() then return end
  local query = noctalia.string.trim(draft.name)
  if not ip and query == "" then errorText = tr("missing_name"); render(); return end
  local url = "https://api.noctalia.dev/" .. (ip and "geolocate" or "geocode?city=" .. noctalia.string.urlEncode(query))
  local token = generation
  busy, errorText = true, nil
  render()
  local function done(response)
    if token ~= generation then return end
    busy = false
    local data = response.ok and response.status == 200 and noctalia.json.decode(response.body)
    local found = type(data) == "table" and location(data.city or data.name, data.lat, data.lng)
    if found then
      draft = found
      draft.originalName, draft.originalLat, draft.originalLon = found.name, found.lat, found.lon
      generation = generation + 1 -- reset the host's uncontrolled input fields
    else
      errorText = tr("not_found")
    end
    render()
  end
  if not noctalia.http({url = url}, done) then done({ok = false}) end
end

local function editor()
  local function field(key, placeholder)
    return ui.input({key = key .. generation, value = tostring(draft[key]), placeholder = placeholder,
      enabled = not busy, flexGrow = 1, controlSize = "sm", onChange = function(value)
        draft[key] = value
      end})
  end
  local search = {field("name", tr("place_name"))}
  if not offline() and not busy then
    table.insert(search, button(tr("search"), function() lookup(false) end, "secondary"))
    table.insert(search, button(tr("ip_lookup"), function() lookup(true) end, "secondary"))
  end
  local children = {
    ui.row({align = "center"}, {text(tr("location"), {fontSize = 20, fontWeight = "bold", flexGrow = 1}), button(tr("cancel"), start)}),
    text(tr("place_name")),
    ui.row({gap = 8}, search),
    ui.label({text = tr(offline() and "lookup_offline" or "lookup_privacy"), fontSize = 12, maxLines = 2}),
    text(tr("coordinates")),
    ui.row({gap = 8}, {field("lat", tr("latitude")), field("lon", tr("longitude"))}),
    text(errorText or tr(busy and "searching" or "verify"), {color = errorText and "error" or "on_surface_variant"}),
    ui.separator({}),
  }
  if not busy then
    if source == "fixture" or offline() then
      table.insert(children, text(tr(source == "fixture" and "fixture_notice" or "offline")))
      table.insert(children, button(tr("use_offline"), function() save(false) end, "secondary"))
    else
      table.insert(children, ui.label({text = tr("met_privacy"), maxLines = 2}))
      table.insert(children, link(tr("terms"), TERMS))
      table.insert(children, button(tr("accept"), function() save(true) end, "primary"))
      table.insert(children, button(tr("save_offline"), function() save(false) end, "secondary"))
    end
  end
  return ui.column({gap = 12, width = 512}, children)
end

editPlace = function()
  stop()
  draft = location(place.name, place.lat, place.lon)
  draft.originalName, draft.originalLat, draft.originalLon = place.name, place.lat, place.lon
  busy, errorText = false, nil
  render()
end

local states = {disabled = tr("disabled"), fixture = tr("fixture"), loading = tr("loading"),
  fresh = "MET", cached = tr("cached"), stale = tr("stale"), unavailable = tr("unavailable")}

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

local function timeline(hours, w, theme)
  local warm, cool, ink = theme.temperature, theme.precipitation, theme.selection
  if #hours == 0 then
    local hint = tr(source == "offline" and "enable" or "no_hours")
    return ui.column({height = 126, justify = "center", align = "center", fill = theme.surface}, {
      text(valid(w) and string.format("%s %.1f mm/h", tr("precipitation"), w.precipitation_mm_per_hour) or hint, {color = theme.muted})})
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
  local when = selected and os.date("%d.%m  %H:%M", selected) or tr(valid(w) and "now" or "pick_hour")
  return ui.column({height = 126, gap = 6, paddingV = 6, fill = theme.surface}, {
    ui.row({height = 32, paddingH = 12, align = "center", gap = 16}, {
      text(when, {fontSize = 15, fontWeight = "semibold", color = theme.foreground, flexGrow = 1}),
      text(tr("temperature"), {color = warm}),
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

local function week(samples, theme)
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
      local function degrees(value)
        return string.format("%.0f°", math.abs(value) < 0.5 and 0 or value)
      end
      table.insert(cards, ui.column({key = key, width = 72, align = "center", justify = "center", gap = 5}, {
        text(day.name, {fontSize = 13, fontWeight = "semibold", color = theme.foreground}),
        ui.glyph({name = day.icon, size = 20, color = theme.selection}),
        ui.row({align = "center", justify = "center", gap = 5}, {
          text(degrees(day.low), {fontSize = 12, color = theme.muted}),
          text(degrees(day.high), {fontSize = 12, fontWeight = "semibold", color = theme.foreground}),
        }),
      }))
    end
  end
  return ui.row({height = 83, width = 512, justify = "center", fill = theme.surface}, cards)
end

render = function()
  if draft then panel.render(editor()); return end
  local state = status and states[status.state] or tr("starting")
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
  if source == "offline" and place.hint then state = place.hint .. " · " .. state end
  if source == "met" and valid(w) and not selected then state = state .. " · " .. os.date("%H:%M", w.forecast_at_unix) end
  local view = ready and ui.pixelStream({key = socketPath, path = socketPath, width = 512, height = 380, fit = "contain"})
      or ui.column({width = 512, height = 380, justify = "center", align = "center"}, {text(errorText or tr("starting_scene"))})
  local footer = {text(errorText or state, {color = "on_surface_variant", flexGrow = 1})}
  if source == "met" then
    table.insert(footer, link("MET Norway ↗", "https://www.met.no/"))
    table.insert(footer, link("CC BY 4.0 ↗", "https://creativecommons.org/licenses/by/4.0/"))
  end
  table.insert(footer, button(tr("location"), editPlace, "secondary"))
  local theme = palette(status and status.theme)
  panel.render(ui.column({width = 512}, {
    view, timeline(hours, w, theme), ui.box({height = 1, fill = theme.divider}),
    week(status and status.daily_samples or {}, theme),
    ui.row({align = "center", height = 40}, footer),
  }))
end

start = function()
  stop()
  draft, errorText = nil, nil
  if source ~= "fixture" then source = place.met and not offline() and "met" or "offline" end
  -- The standalone catalog includes its own engine. The source-only edition uses PATH.
  local bundled = noctalia.pluginDir() .. "/bin/pixel-weather"
  local helper = noctalia.fileExists(bundled) and bundled or "pixel-weather"
  local path = noctalia.getenv("XDG_RUNTIME_DIR") .. "/pixel-weather-" .. noctalia.nowMs() .. "-" .. generation .. ".sock"
  local args = {helper, path, "fjord", "--lat", tostring(place.lat), "--lon", tostring(place.lon), "--status"}
  if source == "met" then
    table.insert(args, "--met-user-agent"); table.insert(args, UA)
  else
    table.insert(args, "--" .. source)
  end
  table.insert(args, "--hud-locale"); table.insert(args, "en")
  table.insert(args, "--place-label")
  table.insert(args, place.name)
  if helper ~= bundled and not noctalia.commandExists(helper) then
    errorText = tr("missing_engine")
  elseif not noctalia.runAsync(args) then
    errorText = tr("start_failed")
  else
    socketPath, deadline = path, noctalia.nowMs() + 2500
    panel.setNeedsFrameTick(true)
  end
  render()
end

function onOpen(context)
  place = initialPlace()
  source = context == "fixture" and "fixture" or "offline"
  if context == "location" then editPlace() else start() end
end

function onFrameTick()
  if not socketPath then return end
  if ready then
    if pending then pollStatus() end
    return
  end
  ready = noctalia.fileExists(socketPath)
  if not ready and noctalia.nowMs() < deadline then return end
  panel.setNeedsFrameTick(false)
  if ready then panel.setWantsSecondTicks(true) else errorText = tr("no_stream") end
  render()
end

pollStatus = function()
  local now = noctalia.nowMs()
  local expired = pending and now >= pending.expires
  if expired then
    pending = nil
    panel.setNeedsFrameTick(false)
  elseif pending then
    if now < pending.nextRead then return end
    pending.nextRead = now + 16
  end
  local raw = noctalia.readFile(socketPath .. ".json")
  local today = os.date("%Y-%m-%d")
  -- The old status may still match after a rapid A → B → A. Don't treat it
  -- as a new acknowledgement. On timeout reconcile even an unchanged file.
  if not expired and raw and raw == lastStatus and today == lastDate then return end
  local nextStatus = raw and noctalia.json.decode(raw)
  if type(nextStatus) ~= "table" or nextStatus.version ~= 1 or nextStatus.source ~= source then
    if expired then
      selected = status and status.selected_at_unix or nil
      errorText = tr("unconfirmed")
      render()
    elseif not status and now > deadline + 2500 and not errorText then
      errorText = tr("no_data")
      render()
    end
    return
  end
  local confirmed = type(nextStatus.selected_at_unix) == "number" and nextStatus.selected_at_unix or nil
  if pending then
    if confirmed ~= pending.target then return end
    pending = nil
    panel.setNeedsFrameTick(false)
  end
  status, lastStatus, lastDate, errorText = nextStatus, raw, today, nil
  selected = confirmed
  render()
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
  draft = nil
end
