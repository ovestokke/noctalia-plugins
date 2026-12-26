-- Run from the repository root with Lua 5.4+. Never launches a helper or uses the network.
local tree, argv, disk, host, cfg, offline
local clock, ticks, reads = 100, false, 0
local openedSettings, closedPanel = false, false
local sharedState, stateWatchers = {}, {}
local function noop() end
local function identity(v) return v end
ui = setmetatable({}, {__index = function(_, kind)
  return function(props, children) return {kind=kind, props=props, children=children or {}} end
end})
panel = {
  render=function(t) tree=t end,
  close=function() closedPanel=true end,
  setWantsSecondTicks=noop,
  setNeedsFrameTick=function(v) ticks=v end,
}
noctalia = {
  pluginDataDir=function() return '/data' end, tr=identity,
  pluginDir=function() return '/plugin path' end,
  commandExists=function(name) return name=='pixel-weather' end,
  getSetting=function(k) if k=='location' then return host end; return offline end,
  getConfig=function(k) return cfg[k] end,
  openSettings=function() openedSettings=true end,
  setUpdateInterval=noop,
  togglePanel=noop,
  getenv=function() return '/run' end, nowMs=function() return clock end,
  fileExists=function(p) return disk[p] ~= nil end, readFile=function(p) reads=reads+1; return disk[p] end,
  writeFile=function(p,v) disk[p]=v; return true end,
  renameFile=function(p,q) disk[q]=disk[p]; disk[p]=nil; return true end,
  runAsync=function(args) argv=args; disk[args[2]]=true; return true end,
  json={encode=identity,decode=identity},
  state={
    get=function(k) return sharedState[k] end,
    set=function(k,v)
      sharedState[k]=v
      if stateWatchers[k] then stateWatchers[k](v) end
    end,
    watch=function(k,cb) stateWatchers[k]=cb end,
  },
  string={trim=function(s) return (s:gsub('^%s+', ''):gsub('%s+$', '')) end, urlEncode=identity},
}
local function find(node,kind,label)
  if node.kind==kind and (node.props.text==label or node.props.placeholder==label) then return node.props end
  for _,child in ipairs(node.children) do
    local found=find(child,kind,label)
    if found then return found end
  end
end
local function click(label) assert(find(tree,'button',label),label).onClick() end

host, disk, cfg, offline = {}, {}, {}, false
dofile('pixel-weather/panel.luau')

-- Default: fjord motif, Celsius unit, Trondheim fallback, offline until met_consent is enabled, no footer.
onOpen(''); onFrameTick()
assert(argv[1]=='pixel-weather' and argv[3]=='fjord' and argv[#argv-5]=='--temp-unit' and argv[#argv-4]=='c')
assert(argv[#argv-3]=='--hud-locale' and argv[#argv-2]=='en')
assert(argv[4]=='--lat' and argv[5]=='63.4305' and argv[6]=='--lon' and argv[7]=='10.3951' and argv[9]=='--offline')
assert(find(tree,'pixelStream',nil))
assert(#tree.children == 4 and not find(tree,'button','location'))

-- Motif and temperature unit settings (only c or k; Fahrenheit is rejected back to c).
cfg = {motif='bryggene', temp_unit='k'}
onConfigChanged(); onFrameTick()
assert(argv[3]=='bryggene' and argv[#argv-5]=='--temp-unit' and argv[#argv-4]=='k')
cfg = {motif='tjern', temp_unit='f'}
onConfigChanged(); onFrameTick()
assert(argv[3]=='tjern' and argv[#argv-5]=='--temp-unit' and argv[#argv-4]=='c')
cfg = {motif='munkegata'}
onConfigChanged(); onFrameTick()
assert(argv[3]=='munkegata')
cfg = {motif='new_york'}
onConfigChanged(); onFrameTick()
assert(argv[3]=='new_york')
cfg = {motif='invalid-scene'}
onConfigChanged(); onFrameTick()
assert(argv[3]=='fjord' and argv[#argv-4]=='c')
cfg = {}

-- IPC "location" opens Noctalia's plugin settings and closes the panel.
openedSettings, closedPanel = false, false
onOpen('location')
assert(openedSettings and closedPanel)

-- Invalid coordinates in settings report an error without launching the engine.
argv = nil
cfg = {location_name='Oslo', latitude='91', longitude='10.75', met_consent=true}
onOpen('')
assert(not argv and find(tree,'label','invalid_coordinates'))

-- Decimal comma coordinates without MET consent stay offline.
cfg = {location_name='Oslo', latitude='59,91', longitude='10.75', met_consent=false}
onOpen(''); onFrameTick()
assert(argv[5]=='59.91' and argv[7]=='10.75' and argv[9]=='--offline')
assert(argv[#argv-1]=='--place-label' and argv[#argv]=='Oslo')

-- Enabling met_consent in settings switches to MET and updates live via onConfigChanged.
cfg = {location_name='Bergen', latitude='60.39', longitude='5.32', met_consent=true}
onConfigChanged(); onFrameTick()
assert(argv[9]=='--met-user-agent' and argv[10]:find('https://') and argv[5]=='60.39' and argv[#argv]=='Bergen')
disk[argv[2]..'.json']={source='met',version=1,state='fresh',weather={temperature_c=7,wind_mps=2,precipitation_mm_per_hour=0,forecast_at_unix=1}}
update();assert(find(tree,'label','7° · precipitation 0.0 mm/h'))
assert(not find(tree,'label','Bergen'))

local path, original = argv[2], argv
local current = disk[path..'.json'].weather
local future = {temperature_c=-3,wind_mps=6.5,wind_from_deg=315,precipitation_mm_per_hour=2,forecast_at_unix=10801}
local theme={surface='#221811',raised='#683118',foreground='#fff2cb',muted='#e1cbb9',
  temperature='#ff8531',precipitation='#64d9fc',selection='#ffe08a',divider='#754322'}
local function forecast(now, hours, selection, colors)
  disk[path..'.json']={source='met', version=1, state='fresh', weather=now, hourly=hours, selected_at_unix=selection,theme=colors}
  clock=clock+20;update()
end
local function hourClick(ts)
  local function visit(node)
    if node.props.key=='hour-'..ts then return node.props.onClick end
    for _,child in ipairs(node.children) do local action=visit(child); if action then return action end end
  end
  assert(visit(tree))()
end
forecast(current,{current,future})
hourClick(10801)
assert(disk[path..'.hour']=='10801' and argv==original)
assert(not find(tree,'label','-3.0 °C') and find(tree,'label','2.0 mm/h'))
assert(ticks)
local before=reads
clock=clock+10;onFrameTick();assert(reads==before)
clock=clock+6;onFrameTick();assert(reads==before+1 and ticks)
-- Click back to Now before the first request is acknowledged. Ignore a late reply.
click('reset');assert(ticks)
forecast(current,{current,future},10801,theme)
assert(ticks and find(tree,'label','0.0 mm/h'))
forecast(current,{current,future});assert(not ticks)
hourClick(10801)
disk[path..'.json']={source='met',version=1,state='fresh',weather=current,hourly={current,future},selected_at_unix=10801,theme=theme}
clock=clock+20;onFrameTick();assert(not ticks)
before=reads;clock=clock+30;onFrameTick();assert(reads==before)
local strip=tree.children[2]
assert(strip.props.fill==theme.surface and tree.children[4].props.fill==theme.surface)
assert(tree.children[3].props.fill==theme.divider and strip.children[2].children[2].props.fill==theme.raised)
assert(find(strip,'label','-3°').color==theme.temperature and find(strip,'label','2.0 mm/h').color==theme.precipitation)
click('reset');assert(disk[path..'.hour']=='now')
assert(find(tree,'label','0.0 mm/h') and argv==original)
forecast(nil,{future},nil,{surface='invalid'});assert(find(tree,'label','pick_hour') and not find(tree,'label','now'))
assert(tree.children[2].props.fill=='#162736' and tree.children[4].props.fill=='#162736')
hourClick(10801);assert(disk[path..'.hour']=='10801')
clock=clock+600;onFrameTick();assert(not ticks and find(tree,'label','pick_hour'))
forecast(current,{current});assert(find(tree,'label','7°') and not find(tree,'label','7.0 °C'))

-- Spring and autumn clock changes: do not shift midnight, fill in missing days, or render -0°.
local realTime = os.time
for _,date in ipairs({{3,28},{10,24}}) do
  local function at(day, hour)
    return realTime({year=2026,month=date[1],day=date[2]+day,hour=hour,min=0,sec=0})
  end
  os.time=function() return at(0,23) end
  local function sample(day,hour,temp,code)
    return {forecast_at_unix=at(day,hour),temperature_c=temp,symbol_code=code}
  end
  disk[path..'.json']={source='met',version=1,state='fresh',weather=current,hourly={current,future},theme=theme,
    daily_samples={sample(0,23,31,'fog'),sample(1,0,-0.5,'clearsky_night'),sample(1,12,6,'fair_day'),
      sample(1,23,2,'heavyrainandthunder_night'),sample(7,12,1,'snowshowers_day'),sample(8,0,27,'rain')}}
  local command=disk[path..'.hour'];update()
  local cells=tree.children[4].children
  assert(cells[1].children[2].props.color==theme.selection and find(cells[1],'label','0°').color==theme.muted)
  assert(not find(cells[1],'label','-0°'))
  assert(#cells==2 and cells[1].props.key==os.date('%Y-%m-%d',at(1,12)))
  assert(cells[1].children[2].props.name=='weather-cloud-lightning' and cells[2].children[2].props.name=='weather-cloud-snow')
  assert(find(cells[1],'label','0°') and find(cells[1],'label','6°'))
  assert(disk[path..'.hour']==command and argv==original)
end
os.time=realTime

offline=true;update();assert(argv[9]=='--offline');onClose()
offline=false;onOpen('fixture');assert(argv[9]=='--fixture');onFrameTick();onClose()

-- Cached hourly + daily forecast and theme render immediately on reopen (0 ms),
-- never bleed into another location, offline mode, or fixture mode, and refresh on first frame tick.
cfg = {location_name='Bergen', latitude='60.39', longitude='5.32', met_consent=true}
onOpen(''); onFrameTick()
local nowSec = os.time()
disk[argv[2]..'.json'] = {
  source='met', version=1, state='fresh', weather=current, hourly={current, future}, theme=theme,
  daily_samples={
    {forecast_at_unix=nowSec + 86400, temperature_c=1, symbol_code='clearsky_day'},
    {forecast_at_unix=nowSec + 2 * 86400, temperature_c=4, symbol_code='rain'},
  },
}
update(); onClose()
local savedCache = disk['/data/last-status.json']
assert(type(savedCache) == 'table' and savedCache.key == 'fjord:60.3900,5.3200')
onOpen('')
assert(tree.children[2].props.fill == theme.surface and tree.children[4].props.fill == theme.surface)
assert(find(tree.children[2], 'label', '7°'))
assert(#tree.children[4].children == 2)
-- Kelvin mode renders round(temp_c + 273.15) + "K" in hourly chart, 7-day row, and bar widget.
local barState = {text = '', tooltip = '', glyph = ''}
local barEnv = setmetatable({
  barWidget = {
    setGlyph = function(v) barState.glyph = v end,
    setText = function(v) barState.text = v end,
    setTooltip = function(v) barState.tooltip = v end,
  },
}, {__index = _G})
assert(loadfile('pixel-weather/bar.luau', 't', barEnv))()
assert(barState.glyph == 'cloud' and barState.text == '7°' and barState.tooltip == 'Bergen · 7°')
cfg = {motif='fjord', temp_unit='k', location_name='Bergen', latitude='60.39', longitude='5.32', met_consent=true}
onConfigChanged()
barEnv.onConfigChanged()
assert(argv[#argv-5] == '--temp-unit' and argv[#argv-4] == 'k')
assert(find(tree.children[2], 'label', '280K'))
assert(find(tree.children[4], 'label', '274K') and find(tree.children[4], 'label', '277K'))
assert(barState.text == '280K' and barState.tooltip == 'Bergen · 280K')
-- Fahrenheit in bar widget must also fall back to Celsius.
cfg = {motif='fjord', temp_unit='f', location_name='Bergen', latitude='60.39', longitude='5.32', met_consent=true}
barEnv.onConfigChanged()
assert(barState.text == '7°')
-- Switching motif must not reuse another motif's cached theme/status.
cfg = {motif='bryggene', temp_unit='c', location_name='Bergen', latitude='60.39', longitude='5.32', met_consent=true}
onConfigChanged()
assert(argv[3] == 'bryggene' and tree.children[2].props.fill == '#162736' and #tree.children[4].children == 0)
onClose()
cfg = {motif='fjord', temp_unit='c', location_name='Bergen', latitude='60.39', longitude='5.32', met_consent=true}
onOpen('')
-- Engine initially publishes state="loading" with empty arrays; cached forecast must stay visible
-- and fast frame-tick polling must keep running until live data lands.
disk[argv[2]..'.json'] = {source='met', version=1, state='loading', hourly={}, daily_samples={}}
onFrameTick()
assert(ticks and tree.children[2].props.fill == theme.surface and #tree.children[4].children == 2)
-- Live engine status is picked up on the very next frame tick (no 1s wait).
local freshTheme = {surface='#112233',raised='#223344',foreground='#ffffff',muted='#cccccc',
  temperature='#ffaa55',precipitation='#55ccff',selection='#ffeeaa',divider='#334455'}
disk[argv[2]..'.json'] = {source='met', version=1, state='cached', weather=current, hourly={current, future}, theme=freshTheme}
clock = clock + 16
onFrameTick()
assert(not ticks and tree.children[2].props.fill == freshTheme.surface)
onClose()
-- A different location must not show Bergen's cached forecast.
cfg = {location_name='Oslo', latitude='59.91', longitude='10.75', met_consent=true}
onOpen('')
assert(tree.children[2].props.fill == '#162736' and #tree.children[4].children == 0)
onClose()
-- Offline and fixture modes must never show cached MET forecasts.
cfg = {location_name='Bergen', latitude='60.39', longitude='5.32', met_consent=false}
onOpen('')
assert(tree.children[2].props.fill == '#162736' and #tree.children[4].children == 0)
onClose()
cfg = {location_name='Bergen', latitude='60.39', longitude='5.32', met_consent=true}
onOpen('fixture')
assert(tree.children[2].props.fill == '#162736' and #tree.children[4].children == 0)
onClose()

-- Host location fallback when coordinates in plugin settings are left empty.
host={latitude=62,longitude=11}; disk={}; cfg={}; onOpen('')
assert(argv[5]=='62' and argv[7]=='11' and argv[9]=='--offline'); onClose()

-- Missing engine fallback vs bundled engine.
noctalia.commandExists=function() return false end
argv=nil;onOpen('fixture');assert(not argv and not ticks and find(tree,'label','missing_engine'));onClose()
disk['/plugin path/bin/pixel-weather']=true
noctalia.commandExists=function() error('bundled engine must not search PATH') end
onOpen('fixture');onFrameTick()
assert(argv[1]=='/plugin path/bin/pixel-weather' and argv[9]=='--fixture' and find(tree,'pixelStream',nil));onClose()
print('Pixel Weather panel: settings, dropdown, offline, consent, forecast, weekly DST and fixture checks passed')
