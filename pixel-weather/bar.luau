--!nonstrict
local CACHE_TTL_SEC = 6 * 3600
local current = nil

local function configValue(key)
  if type(noctalia.getConfig) ~= "function" then return nil end
  return noctalia.getConfig(key)
end

local function resolveTempUnit()
  local value = configValue("temp_unit")
  if type(value) == "string" then
    value = noctalia.string.trim(value)
    if value == "k" or value == "c" then return value end
  end
  return "c"
end

local function formatTemp(tempC, unit)
  if unit == "k" then
    return string.format("%.0fK", math.floor(tempC + 273.15 + 0.5))
  end
  local formatted = string.format("%.0f", tempC)
  if formatted == "-0" then formatted = "0" end
  return formatted .. "°"
end

local function readCachedWeather()
  if configValue("met_consent") ~= true then return nil end
  if type(noctalia.getSetting) == "function" and noctalia.getSetting("shell.offline_mode") == true then return nil end
  if type(noctalia.pluginDataDir) ~= "function" or type(noctalia.fileExists) ~= "function" then return nil end
  local dir = noctalia.pluginDataDir()
  if not dir then return nil end
  local path = dir .. "/last-status.json"
  if not noctalia.fileExists(path) then return nil end
  local raw = noctalia.readFile(path)
  if not raw then return nil end
  local data = noctalia.json.decode(raw)
  if type(data) ~= "table" or type(data.saved_at_unix) ~= "number" then return nil end
  if math.abs(os.time() - data.saved_at_unix) > CACHE_TTL_SEC then return nil end
  local w = type(data.status) == "table" and data.status.weather or nil
  if type(w) == "table" and type(w.temperature_c) == "number" then
    return {temp_c = w.temperature_c, place = type(data.place) == "string" and data.place or nil}
  end
  return nil
end

local function render()
  barWidget.setGlyph("cloud")
  if configValue("met_consent") ~= true then
    barWidget.setText("")
    barWidget.setTooltip("Pixel Weather")
    return
  end
  local info = current or readCachedWeather()
  if type(info) == "table" and type(info.temp_c) == "number" then
    local label = formatTemp(info.temp_c, resolveTempUnit())
    barWidget.setText(label)
    local place = type(info.place) == "string" and info.place ~= "" and info.place or "Pixel Weather"
    barWidget.setTooltip(place .. " · " .. label)
  else
    barWidget.setText("")
    barWidget.setTooltip("Pixel Weather")
  end
end

if type(noctalia.state) == "table" then
  if type(noctalia.state.get) == "function" then
    current = noctalia.state.get("current_weather")
  end
  if type(noctalia.state.watch) == "function" then
    noctalia.state.watch("current_weather", function(value)
      current = type(value) == "table" and value or nil
      render()
    end)
  end
end

render()

function update()
  if type(noctalia.setUpdateInterval) == "function" then
    noctalia.setUpdateInterval(5000)
  end
  render()
end

function onConfigChanged()
  render()
end

function onClick()
  noctalia.togglePanel("ovestokke/pixel-weather:panel")
end
