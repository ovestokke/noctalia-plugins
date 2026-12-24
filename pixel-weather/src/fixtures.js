// Hand-authored visual fixtures. No network request is made by this prototype.
// Symbol names intentionally resemble MET Locationforecast symbol_code values.
const temperatures = [8, 8, 8, 9, 9, 10, 12, 14, 16, 17, 17, 17, 15, 14, 14, 15, 16, 17, 16, 15, 14, 12, 11, 10];
const clouds =       [1, .95, .1, .25, .2, .15, .1, .05, .05, .1, .15, .35, .85, 1, .95, .9, .45, .15, .1, .1, .1, .2, .2, .1];
const rain =         [1.4, .8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1.8, 4.2, 2.6, 0, 0, 0, 0, 0, 0, 0, 0, 0];
// Mid-September at 61.9°N, 6.0°E (NOAA approximation, same coordinates as the
// forecast fixture). The sun crosses the horizon at 06:59 and 20:03 local time.
const elevations =   [-22.3, -24.3, -24.4, -22.4, -18.7, -13.6, -7.5, -0.7, 6.4, 13.3, 19.6, 25.0, 29.0, 31.1, 31.2, 29.1, 25.2, 19.8, 13.4, 6.5, -0.5, -7.4, -13.6, -18.8];
const symbols = [
  "lightrain_night", "rain_night", "clearsky_night", "partlycloudy_night",
  "partlycloudy_night", "partlycloudy_night", "clearsky_night", "clearsky_day",
  "clearsky_day", "clearsky_day", "clearsky_day", "partlycloudy_day",
  "lightrain_day", "heavyrain_day", "rain_day", "cloudy",
  "partlycloudy_day", "clearsky_day", "clearsky_day", "clearsky_day",
  "clearsky_night", "clearsky_night", "clearsky_night", "clearsky_night",
];

export function conditionLabel(hour) {
  const rain = Number(hour.precipitation) || 0;
  const cloud = Number(hour.cloudCover) || 0;
  const elevation = Number(hour.solarElevation) || 0;
  const hourOfDay = Number(String(hour.time || "").slice(11, 13));
  if (hour.polarNight) {
    if (rain >= 3) return "KRAFTIG NATTREGN";
    if (rain > 0) return "REGN I NATT";
    if (cloud >= .75) return "TETT NATTSKY";
    return elevation >= -6 ? "MØRKETID · SKUMRING" : "MØRKETID · KLART";
  }
  if (rain >= 3) return elevation < -6 ? "KRAFTIG NATTREGN" : "KRAFTIG DAGSREGN";
  if (rain > 0) return elevation < -6 ? "REGN I NATT" : elevation < 0 ? "SKUMRINGSREGN" : "LETT REGN";
  if (cloud >= .75) return elevation < -6 ? "TETT NATTSKY" : "TETT SKYDEKKE";
  if (hour.polarDay) {
    if (hourOfDay === 23 || hourOfDay === 0 || hourOfDay === 1) return "MIDNATTSSOL";
    return cloud > .3 ? "POLAR DAG · SKYET" : "POLAR DAG";
  }
  if (elevation < -6) return "KLAR NATT";
  if (elevation < 0) return "SKUMRING";
  if (cloud > .3) return "SKYET OPP";
  return "KLART OG STILLE";
}

function hourlyEntry(fixture, i) {
  const hour = String(i).padStart(2, "0");
  const night = elevations[i] < -6;
  return {
    time: `${fixture.date}T${hour}:00:00${fixture.offset}`,
    temperature: temperatures[i],
    precipitation: rain[i],
    cloudCover: clouds[i],
    windSpeed: [2.1, 2.4, 1.2, 1.5, 1.4, 1.8, 2.2, 2.5, 2.9, 3.1, 3.4, 4.2, 5.8, 7.2, 6.8, 4.9, 3.7, 2.8, 2.4, 2, 1.8, 1.6, 1.3, 1.1][i],
    symbolCode: symbols[i] || (night ? "clearsky_night" : "clearsky_day"),
    solarElevation: elevations[i],
    polarDay: false,
    polarNight: false,
  };
}

function polarEntries(fixture, polarDay) {
  return Array.from({ length: 24 }, (_, i) => ({
    time: `${fixture.date}T${String(i).padStart(2, "0")}:00:00${fixture.offset}`,
    temperature: polarDay ? 9 + Math.round(Math.sin((i - 6) / 24 * Math.PI * 2) * 3) : -16 + Math.round(Math.sin((i - 6) / 24 * Math.PI * 2) * 2),
    precipitation: 0,
    cloudCover: .12,
    windSpeed: 2.5,
    symbolCode: polarDay ? "clearsky_day" : "clearsky_night",
    solarElevation: polarDay ? 12 + Math.round(Math.sin((i - 6) / 24 * Math.PI * 2) * 9) : -18 + Math.round(Math.sin((i - 6) / 24 * Math.PI * 2) * 5),
    polarDay,
    polarNight: !polarDay,
  }));
}

function fixture(definition, entries) {
  return { kind: "FIXTURE", ...definition, hours: entries };
}

export const FIXTURES = [
  (() => {
    const f = {
      id: "nordfjord", name: "NORDFJORD", place: "Nordfjord, Norge", date: "2026-09-15", offset: "+02:00",
      latitude: 61.9, longitude: 6.0, timezone: "Europe/Oslo",
      sourceForecast: "MET Locationforecast 2.0 · håndlaget fixture",
      sourceSun: "MET Sunrise 3.0 · håndlaget fixture",
      sunrise: "2026-09-15T06:59:00+02:00", sunset: "2026-09-15T20:03:00+02:00",
    };
    return fixture(f, Array.from({ length: 24 }, (_, i) => hourlyEntry(f, i)));
  })(),
  (() => {
    const f = {
      id: "midnight-sun", name: "TROMSØ", place: "Tromsø, Norge", date: "2026-06-21", offset: "+02:00",
      latitude: 69.6492, longitude: 18.9553, timezone: "Europe/Oslo",
      sourceForecast: "MET Locationforecast 2.0 · håndlaget fixture", sourceSun: "MET Sunrise 3.0 · håndlaget fixture",
      sunrise: null, sunset: null,
    };
    return fixture(f, polarEntries(f, true));
  })(),
  (() => {
    const f = {
      id: "polar-night", name: "SVALBARD", place: "Longyearbyen, Svalbard", date: "2026-12-21", offset: "+01:00",
      latitude: 78.2232, longitude: 15.6267, timezone: "Europe/Oslo",
      sourceForecast: "MET Locationforecast 2.0 · håndlaget fixture", sourceSun: "MET Sunrise 3.0 · håndlaget fixture",
      sunrise: null, sunset: null,
    };
    return fixture(f, polarEntries(f, false));
  })(),
];

export const SCENARIOS = [
  { id: "sun", label: "SOL", fixture: "nordfjord", hour: 9 },
  { id: "day-rain", label: "DAGSREGN", fixture: "nordfjord", hour: 13 },
  { id: "dusk", label: "SKUMRING", fixture: "nordfjord", hour: 20 },
  { id: "night", label: "NATTREGN", fixture: "nordfjord", hour: 0 },
];
