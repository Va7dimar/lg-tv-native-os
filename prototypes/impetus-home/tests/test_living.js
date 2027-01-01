// Host checks for app/living-logic.js. Run: node tests/test_living.js
"use strict";
const assert = require("assert");
const fs = require("fs");
const path = require("path");
const S = require("../app/living-logic.js");
const L = require("../app/logic.js");

const AURORA = fs.readFileSync(path.join(__dirname, "fixtures", "vedur-aurora-2027-01-01.xml"), "utf8");
const CLOUD = fs.readFileSync(path.join(__dirname, "fixtures", "vedur-cloud-2027-01-01.xml"), "utf8");
const KP = fs.readFileSync(path.join(__dirname, "fixtures", "noaa-kp-2027-01-01.json"), "utf8");
const onUtc = new Date(2027, 0, 1).getTimezoneOffset() === 0;

let n = 0;
function t(name, fn) { fn(); n++; console.log("ok  " + name); }

t("moon: Reykjavik 1 Jan 2027 rise ~04:31, set ~12:02 UTC (+-15 min)", () => {
  const day = S.moonDay(new Date(2027, 0, 1, 12, 0));
  const mins = ms => new Date(ms).getUTCHours() * 60 + new Date(ms).getUTCMinutes();
  assert.ok(day.rise !== null && day.set !== null, "rise and set");
  if (onUtc) {
    assert.ok(Math.abs(mins(day.rise) - (4 * 60 + 31)) <= 15, "rise " + mins(day.rise));
    assert.ok(Math.abs(mins(day.set) - (12 * 60 + 2)) <= 15, "set " + mins(day.set));
  }
  assert.ok(day.peakAlt > 5 && day.peakAlt < 15, "peak " + day.peakAlt);
});

t("moon: up at 08:00 on 1 Jan 2027, down at 21:10 on 14 Nov 2026", () => {
  const up = Date.UTC(2027, 0, 1, 8, 0);
  const down = Date.UTC(2026, 10, 14, 21, 10);
  assert.ok(S.moonAltitude(up) > 5, "morning alt " + S.moonAltitude(up));
  assert.ok(S.moonAltitude(down) < 0, "evening alt " + S.moonAltitude(down));
  const phase = S.moonPhase(up);
  assert.ok(phase.illum > 0.28 && phase.illum < 0.42, "illum " + phase.illum);
  assert.strictEqual(phase.waxing, false);
  const place = S.moonPlace(up);
  assert.ok(place && place.y < 691 && place.illum > 0.28, "placed on the sky");
  assert.strictEqual(S.moonPlace(down), null);
});

t("moon: the living-room sun is unchanged", () => {
  const day = L.sunDay(new Date(2026, 10, 14, 12, 0));
  assert.ok(day.peakAlt > 5 && day.peakAlt < 12, "peak " + day.peakAlt);
});

t("aurora: the Met Office nights, tonight after noon, last night before", () => {
  const nights = S.parseAurora(AURORA);
  assert.ok(nights.length >= 8);
  assert.deepStrictEqual(nights[0], { date: "2027-01-01", activity: 3 });
  assert.strictEqual(nights[1].activity, 2);
  if (onUtc) {
    assert.strictEqual(S.auroraTonight(nights, Date.UTC(2027, 0, 1, 20, 0)), 3);
    assert.strictEqual(S.auroraTonight(nights, Date.UTC(2027, 0, 2, 8, 0)), 3);
  }
  assert.strictEqual(S.parseAurora("<html>busy</html>"), null);
  assert.strictEqual(S.parseAurora(""), null);
  const empty = S.parseAurora("<aurora><night_data><evening_date>2027-01-01</evening_date><activity_forecast></activity_forecast></night_data></aurora>");
  assert.deepStrictEqual(empty, [{ date: "2027-01-01", activity: null }]);
});

t("kp: the NOAA object list, and the older header-row list", () => {
  const at = Date.UTC(2027, 0, 1, 12, 30);
  const got = S.parseKp(KP, at);
  assert.ok(got && got.kp === 2, "latest " + (got && got.kp));
  const old = JSON.stringify([
    ["time_tag", "Kp", "a_running", "station_count"],
    ["2027-01-01 09:00:00", "3.67", "22", "8"],
    ["2027-01-01 12:00:00", "4.33", "32", "8"]
  ]);
  assert.strictEqual(S.parseKp(old, at).kp, 4.33);
  const oldT = JSON.stringify([
    ["time_tag", "Kp"],
    ["2027-01-01T09:00:00", "3.67"],
    ["2027-01-01T12:00:00", "4.33"]
  ]);
  assert.strictEqual(S.parseKp(oldT, at).kp, 4.33);
  assert.strictEqual(S.parseKp("not json", at), null);
  assert.strictEqual(S.parseKp("[]", at), null);
});

t("cloud: cover for the hour now from the Met Office N field", () => {
  if (!onUtc) return;
  const over = S.parseCloud(CLOUD, new Date(2027, 0, 1, 13, 10).getTime());
  assert.ok(over && over.cover === 100 && over.words === "Overcast", JSON.stringify(over));
  const clear = S.parseCloud(CLOUD, new Date(2027, 0, 1, 15, 10).getTime());
  assert.ok(clear && clear.cover === 0, JSON.stringify(clear));
  assert.strictEqual(S.parseCloud("<forecasts></forecasts>", Date.now()), null);
  assert.strictEqual(S.parseCloud(CLOUD.replace(/<N>\d+<\/N>/g, ""), Date.now()), null);
});

t("living reply: fresh layers parse, last and none disappear", () => {
  const now = Date.UTC(2027, 0, 1, 20, 0);
  const fresh = "@aurora\nkind=fresh age=0\n" + AURORA +
    "@kp\nkind=fresh age=0\n" + KP +
    "@cloud\nkind=fresh age=0\n" + CLOUD;
  const r = S.parseLivingReply(fresh, now);
  assert.ok(r.aurora && r.aurora[0].activity === 3);
  assert.ok(r.kp && r.kp.kp >= 0);
  if (onUtc) assert.ok(r.cloud && r.cloud.cover >= 0);
  const stale = S.parseLivingReply(fresh.replace(/kind=fresh age=0/g, "kind=last age=4000"), now);
  assert.strictEqual(stale.aurora, null);
  assert.strictEqual(stale.kp, null);
  assert.strictEqual(stale.cloud, null);
  const none = S.parseLivingReply("@aurora\nkind=none age=0\n@kp\nkind=none age=0\n@cloud\nkind=none age=0\n", now);
  assert.strictEqual(none.cloud, null);
});

t("sky layers: moon always, clouds and aurora only from a fresh dark sky", () => {
  const night = Date.UTC(2027, 0, 1, 20, 0);
  const morning = Date.UTC(2027, 0, 1, 8, 0);
  const sunNight = L.sunAltitude(night);
  const sunMorn = L.sunAltitude(morning);
  assert.ok(sunNight < -6, "night sun " + sunNight);
  const reply = S.parseLivingReply(
    "@aurora\nkind=fresh age=0\n" + AURORA +
    "@kp\nkind=fresh age=0\n" + KP +
    "@cloud\nkind=fresh age=0\n" + CLOUD, night);
  const layers = S.skyLayers(reply, night, sunNight);
  if (onUtc) {
    assert.ok(layers.cloud !== null);
    assert.ok(layers.cloudOpacity > 0);
    assert.ok(layers.aurora && layers.aurora.activity === 3, "aurora tonight");
  }
  const moonMorn = S.skyLayers(null, morning, sunMorn);
  assert.ok(moonMorn.moon, "moon is local");
  assert.strictEqual(moonMorn.cloud, null);
  assert.strictEqual(moonMorn.aurora, null);
  const offline = S.skyLayers({ aurora: null, kp: null, cloud: null }, night, sunNight);
  assert.strictEqual(offline.aurora, null);
  assert.strictEqual(offline.cloudOpacity, 0);
  // Daylight: no aurora even with a high grade.
  const day = S.skyLayers(reply, Date.UTC(2027, 0, 1, 13, 0), L.sunAltitude(Date.UTC(2027, 0, 1, 13, 0)));
  assert.strictEqual(day.aurora, null);
});

t("sky layers: overcast hides the aurora band", () => {
  const night = Date.UTC(2027, 0, 1, 22, 0);
  const reply = {
    aurora: [{ date: "2027-01-01", activity: 5 }],
    kp: { t: night, kp: 5 },
    cloud: { t: night, cover: 90, words: "Overcast" }
  };
  const layers = S.skyLayers(reply, night, -12);
  assert.strictEqual(layers.aurora, null);
  reply.cloud.cover = 20;
  assert.ok(S.skyLayers(reply, night, -12).aurora);
});

t("sky layers: Kp is the backup only when the Met Office night has no grade", () => {
  const night = Date.UTC(2027, 0, 1, 22, 0);
  const quiet = S.skyLayers({
    aurora: [{ date: "2027-01-01", activity: null }],
    kp: { t: night, kp: 2 },
    cloud: { t: night, cover: 10, words: "Clear sky" }
  }, night, -12);
  assert.strictEqual(quiet.aurora, null);
  const storm = S.skyLayers({
    aurora: [{ date: "2027-01-01", activity: null }],
    kp: { t: night, kp: 4 },
    cloud: { t: night, cover: 10, words: "Clear sky" }
  }, night, -12);
  assert.ok(storm.aurora && storm.aurora.activity === 4);
  const graded = S.skyLayers({
    aurora: [{ date: "2027-01-01", activity: 1 }],
    kp: { t: night, kp: 6 },
    cloud: { t: night, cover: 10, words: "Clear sky" }
  }, night, -12);
  assert.strictEqual(graded.aurora, null);
});

console.log(n + " tests, 0 failed");
