import test from "node:test";
import assert from "node:assert/strict";
import { FIXTURES, SCENARIOS, conditionLabel } from "../src/fixtures.js";
import { canShowSun, hourIndexFromPointer, hash, rainDropPosition, sunPosition, MOON_POSITION } from "../src/weather.js";
import { paletteFor, contrastRatio, PALETTES } from "../src/palettes.js";

const nordfjord = FIXTURES.find(f => f.id === "nordfjord");
const midnightSun = FIXTURES.find(f => f.id === "midnight-sun");
const polarNight = FIXTURES.find(f => f.id === "polar-night");

test("all fixtures provide a local-time hourly series and shared coordinates", () => {
  for (const fixture of FIXTURES) {
    assert.equal(fixture.hours.length, 24);
    assert.equal(fixture.kind, "FIXTURE");
    assert.ok(fixture.timezone.includes("/"));
    for (const [index, hour] of fixture.hours.entries()) {
      assert.ok(hour.time.startsWith(`${fixture.date}T${String(index).padStart(2, "0")}:00:00`));
      assert.ok(hour.time.endsWith(fixture.offset));
      assert.equal(typeof hour.solarElevation, "number");
    }
  }
});

test("nordfjord fixture is internally consistent across its date and solar day", () => {
  assert.equal(nordfjord.date, "2026-09-15");
  assert.equal(nordfjord.sunrise, "2026-09-15T06:59:00+02:00");
  assert.equal(nordfjord.sunset, "2026-09-15T20:03:00+02:00");
  assert.ok(nordfjord.hours[0].solarElevation < -6, "night is really dark");
  assert.ok(nordfjord.hours[9].solarElevation > 0, "afternoon sun is above horizon");
  assert.ok(nordfjord.hours[20].solarElevation < 0 && nordfjord.hours[20].solarElevation >= -6, "dusk is civil twilight, not deep night or midday");
  assert.ok(nordfjord.hours[13].solarElevation > 0 && nordfjord.hours[13].precipitation > 0, "day rain has daylight");
});

test("sun is suppressed by horizon, rain and dense cloud", () => {
  assert.equal(canShowSun(nordfjord.hours[9]), true);
  assert.equal(canShowSun(nordfjord.hours[13]), false, "day rain");
  assert.equal(canShowSun(nordfjord.hours[15]), false, "dense overcast without rain");
  assert.equal(canShowSun(nordfjord.hours[20]), false, "twilight below horizon");
  assert.equal(canShowSun(nordfjord.hours[0]), false, "night rain");
});

test("polar rules never invent a sunrise or a dark midnight", () => {
  assert.equal(midnightSun.sunrise, null);
  assert.equal(midnightSun.sunset, null);
  assert.equal(midnightSun.hours[0].polarDay, true);
  assert.ok(midnightSun.hours[0].solarElevation > 0);
  assert.equal(canShowSun(midnightSun.hours[0]), true);
  assert.equal(polarNight.sunrise, null);
  assert.equal(polarNight.sunset, null);
  assert.equal(polarNight.hours[12].polarNight, true);
  assert.ok(polarNight.hours[12].solarElevation < 0);
  assert.equal(canShowSun(polarNight.hours[12]), false);
});

test("polar night can use civil twilight colour without allowing a sun disc", () => {
  const twilight = { solarElevation: -4, polarNight: true, precipitation: 0, cloudCover: 0.2 };
  assert.equal(paletteFor(twilight), PALETTES.clearTwilight);
  assert.equal(canShowSun(twilight), false);
  const wetTwilight = { ...twilight, precipitation: 1.2, cloudCover: 0.9 };
  assert.equal(paletteFor(wetTwilight), PALETTES.rainTwilight);
  assert.equal(canShowSun(wetTwilight), false);
});

test("day rain is materially brighter than night rain", () => {
  const day = paletteFor(nordfjord.hours[13]);
  const night = paletteFor(nordfjord.hours[0]);
  const channel = hex => parseInt(hex.slice(1, 3), 16) + parseInt(hex.slice(3, 5), 16) + parseInt(hex.slice(5, 7), 16);
  assert.ok(channel(day.skyTop) > channel(night.skyTop) * 1.8);
  assert.ok(channel(day.water) > channel(night.water) * 1.5);
  assert.match(conditionLabel(nordfjord.hours[0]), /NATT/);
});

test("daytime cabin glass is cool and night windows are warm", () => {
  const channel = hex => parseInt(hex.slice(1, 3), 16) + parseInt(hex.slice(3, 5), 16) + parseInt(hex.slice(5, 7), 16);
  const day = paletteFor(nordfjord.hours[9]);
  const night = paletteFor(nordfjord.hours[0]);
  assert.ok(channel(day.window) < channel(night.window) * 0.75);
});

test("all UI ink and muted labels meet 4.5:1 against their solid UI surfaces", () => {
  for (const [name, p] of Object.entries(PALETTES)) {
    assert.ok(contrastRatio(p.ink, p.ui) >= 4.5, `${name} ink`);
    assert.ok(contrastRatio(p.muted, p.ui) >= 4.5, `${name} muted`);
  }
});

test("weather labels keep night wording and distinguish polar day from polar night", () => {
  assert.match(conditionLabel({ ...nordfjord.hours[0], precipitation: 4.2 }), /NATT/);
  assert.match(conditionLabel({ ...nordfjord.hours[1], precipitation: 2.1 }), /NATT/);
  assert.equal(conditionLabel(midnightSun.hours[0]), "MIDNATTSSOL");
  assert.equal(conditionLabel(midnightSun.hours[13]), "POLAR DAG");
  assert.equal(conditionLabel(polarNight.hours[12]), "MØRKETID · KLART");
});

test("sun and moon stay in the open upper-left sky away from HUD and waterfall", () => {
  for (const fixture of FIXTURES) {
    for (const hour of fixture.hours) {
      if (!canShowSun(hour)) continue;
      const sun = sunPosition(hour);
      assert.ok(sun.x < 130, "sun is left of the temperature HUD");
      assert.ok(sun.y >= 60 && sun.y <= 102, "sun stays clear of title text and above the waterline");
    }
  }
  assert.ok(MOON_POSITION.x < 125);
  assert.ok(MOON_POSITION.y >= 50);
});

test("rain travel follows the diagonal streak direction", () => {
  let aligned = 0;
  for (let seed = 0; seed < 80; seed++) {
    const before = rainDropPosition(seed, 0);
    const after = rainDropPosition(seed, 3);
    const dx = after.x - before.x;
    const dy = after.y - before.y;
    if (Math.abs(dx) > 10 || Math.abs(dy) > 10) continue;
    assert.equal(dx, -3);
    assert.equal(dy, 6);
    aligned++;
  }
  assert.ok(aligned >= 10);
});

test("graph pointer mapping selects the slot under the pointer and clamps edges", () => {
  assert.equal(hourIndexFromPointer(-1), 0);
  assert.equal(hourIndexFromPointer(2), 23);
  assert.equal(hourIndexFromPointer(0), 0);
  assert.equal(hourIndexFromPointer(1), 23);
  assert.equal(hourIndexFromPointer(12 / 23), 12);
  assert.equal(hourIndexFromPointer(13 / 24), 13);
  assert.equal(hourIndexFromPointer(.5), 12);
  assert.equal(hourIndexFromPointer(.9999), 23);
});

test("scenario shortcuts cover the required four views", () => {
  assert.deepEqual(SCENARIOS.map(s => s.id), ["sun", "day-rain", "dusk", "night"]);
  assert.equal(SCENARIOS.find(s => s.id === "dusk").hour, 20);
});

test("procedural animation hashes are deterministic", () => {
  for (const n of [-100, -1, 0, 1, 42, 1000]) {
    assert.equal(hash(n), hash(n));
    assert.ok(hash(n) >= 0 && hash(n) < 1);
  }
});
