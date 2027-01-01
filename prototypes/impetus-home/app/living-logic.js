// Pure logic for the living-room sky (issue #9): the moon, computed on the
// TV like the sun, and the fetched aurora and cloud layers. No DOM, no luna.
// Host-tested with node. Chromium 79 on the TV: ES5 only.
(function (root) {
  "use strict";

  var RAD = Math.PI / 180;
  var REYKJAVIK = { lat: 64.1466, lon: -21.9426 };
  var DARK_SUN = -6;          // aurora only when the sun is this far down
  var AURORA_MIN = 2;         // IMO: even grade 2 can be seen
  var KP_MIN = 4;             // NOAA Kp, used when the IMO night has no grade
  var CLOUD_HIDE = 70;        // overcast: the band is not drawn
  var FRESH_MAX = 3600;       // a fetched layer older than an hour is gone

  function sind(x) { return Math.sin(x * RAD); }
  function cosd(x) { return Math.cos(x * RAD); }

  // Days since J2000.0, the same clock logic.js uses for the sun.
  function days(t) { return t / 86400000 + 2440587.5 - 2451545.0; }

  // The sun's ecliptic longitude, the short series of logic.js.
  function sunLon(t) {
    var n = days(t);
    var L = (280.460 + 0.9856474 * n) % 360;
    var g = (357.528 + 0.9856003 * n) * RAD;
    return (L + 1.915 * Math.sin(g) + 0.020 * Math.sin(2 * g) + 360) % 360;
  }

  // Low-precision moon: ecliptic longitude and latitude, then equatorial.
  // Good to a few tenths of a degree, enough to place the disc.
  function moonEcliptic(t) {
    var T = days(t) / 36525;
    var Lp = 218.3164477 + 481267.88123421 * T;
    var D = 297.8501921 + 445267.1114034 * T;
    var M = 357.5291092 + 35999.0502909 * T;
    var Mp = 134.9633964 + 477198.8675055 * T;
    var F = 93.2720950 + 483202.0175233 * T;
    var lon = Lp + 6.289 * sind(Mp) + 1.274 * sind(2 * D - Mp) + 0.658 * sind(2 * D) +
      0.214 * sind(2 * Mp) - 0.186 * sind(M) - 0.114 * sind(2 * F);
    var lat = 5.128 * sind(F) + 0.281 * sind(Mp + F) + 0.278 * sind(Mp - F) + 0.173 * sind(2 * D - F);
    return { lon: (lon % 360 + 360) % 360, lat: lat };
  }

  function moonEquatorial(t) {
    var m = moonEcliptic(t), n = days(t);
    var eps = 23.439 - 0.0000004 * n;
    var ra = Math.atan2(cosd(eps) * sind(m.lon) - Math.tan(m.lat * RAD) * sind(eps), cosd(m.lon));
    var dec = Math.asin(Math.max(-1, Math.min(1, sind(m.lat) * cosd(eps) + cosd(m.lat) * sind(eps) * sind(m.lon))));
    return { ra: ra, dec: dec, lon: m.lon };
  }

  // Altitude of the moon's centre in degrees at time t (ms) seen from loc.
  function moonAltitude(t, loc) {
    loc = loc || REYKJAVIK;
    var eq = moonEquatorial(t), n = days(t);
    var gmst = (18.697374558 + 24.06570982441908 * n) % 24;
    var ha = (gmst * 15 + loc.lon) * RAD - eq.ra;
    var lat = loc.lat * RAD;
    return Math.asin(Math.sin(lat) * Math.sin(eq.dec) + Math.cos(lat) * Math.cos(eq.dec) * Math.cos(ha)) / RAD;
  }

  // Illuminated fraction 0..1 and whether the moon is waxing.
  function moonPhase(t) {
    var elong = (moonEcliptic(t).lon - sunLon(t) + 360) % 360;
    return { illum: (1 - Math.cos(elong * RAD)) / 2, waxing: elong < 180, elong: elong };
  }

  // Moonrise and moonset around the local day of `day`, searched the same
  // way as sunDay. rise/set are null when the moon stays up or stays down.
  function moonDay(day, loc) {
    var start = new Date(day.getFullYear(), day.getMonth(), day.getDate()).getTime();
    var peak = start, best = -91, m, t, a;
    for (m = 0; m < 1440; m += 2) {
      t = start + m * 60000;
      a = moonAltitude(t, loc);
      if (a > best) { best = a; peak = t; }
    }
    function up(x) { return moonAltitude(x, loc) > 0; }
    var rise = null, set = null;
    if (up(peak) || up(start) || up(start + 1439 * 60000)) {
      for (m = 0; m <= 720 && rise === null; m++) {
        if (up(peak - m * 60000) && !up(peak - (m + 1) * 60000)) rise = peak - m * 60000;
      }
      for (m = 0; m <= 720 && set === null; m++) {
        if (up(peak + m * 60000) && !up(peak + (m + 1) * 60000)) set = peak + m * 60000;
      }
    }
    return { rise: rise, set: set, peak: peak, peakAlt: best, start: start };
  }

  // Where the moon sits on the living-room sky, or null when it is down
  // or too thin to draw. The path is the moon's own rise-to-set span,
  // mapped like the sun's day: left at rise, right at set.
  function moonPlace(t, loc, sky) {
    loc = loc || REYKJAVIK;
    sky = sky || { horizon: 691, rise: 330, x0: -140, x1: 2060 };
    var alt = moonAltitude(t, loc), phase = moonPhase(t);
    if (alt <= 0 || phase.illum < 0.04) return null;
    var day = moonDay(new Date(t), loc);
    var x, span, peak = Math.max(day.peakAlt, 1);
    if (day.rise !== null && day.set !== null && day.set > day.rise) {
      span = day.set - day.rise;
      x = sky.x0 + (Math.min(Math.max(t, day.rise), day.set) - day.rise) / span * (sky.x1 - sky.x0);
    } else {
      x = (sky.x0 + sky.x1) / 2;
    }
    return {
      x: x,
      y: sky.horizon - alt / peak * sky.rise,
      alt: alt,
      illum: phase.illum,
      waxing: phase.waxing
    };
  }

  // ---- fetched layers ----

  function xmlText(s) {
    return String(s || "").replace(/<!\[CDATA\[([\s\S]*?)\]\]>/g, "$1").replace(/&lt;/g, "<").replace(/&gt;/g, ">")
      .replace(/&quot;/g, '"').replace(/&#39;|&apos;/g, "'").replace(/&amp;/g, "&").trim();
  }

  function tag(src, name) {
    var m = new RegExp("<" + name + ">([\\s\\S]*?)</" + name + ">").exec(src);
    return m ? xmlText(m[1]) : "";
  }

  // "YYYY-MM-DD" -> that local calendar day, or null.
  function dayKey(d) {
    var y = d.getFullYear(), m = d.getMonth() + 1, day = d.getDate();
    return y + "-" + (m < 10 ? "0" : "") + m + "-" + (day < 10 ? "0" : "") + day;
  }

  // The Met Office aurora XML -> [{ date, activity }] or null.
  // activity is 0..9, or null when the night has no grade yet.
  function parseAurora(xml) {
    var s = typeof xml === "string" ? xml : "";
    if (s.indexOf("<night_data>") < 0) return null;
    var out = [], re = /<night_data>([\s\S]*?)<\/night_data>/g, n, date, act;
    while ((n = re.exec(s))) {
      date = tag(n[1], "evening_date");
      if (!/^\d{4}-\d\d-\d\d$/.test(date)) continue;
      act = tag(n[1], "activity_forecast");
      out.push({ date: date, activity: /^[0-9]$/.test(act) ? Number(act) : null });
    }
    return out.length ? out : null;
  }

  // Tonight's grade: today's evening after noon, else last night's.
  function auroraTonight(nights, nowMs) {
    if (!nights || !nights.length) return null;
    var d = new Date(nowMs), key = dayKey(d);
    if (d.getHours() < 12) {
      d = new Date(d.getFullYear(), d.getMonth(), d.getDate() - 1);
      key = dayKey(d);
    }
    for (var i = 0; i < nights.length; i++) if (nights[i].date === key) return nights[i].activity;
    return null;
  }

  function kpTime(s) {
    var m = /^(\d{4})-(\d\d)-(\d\d)[T ](\d\d):(\d\d):(\d\d)/.exec(String(s || ""));
    if (!m) return null;
    return Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3]), Number(m[4]), Number(m[5]), Number(m[6]));
  }

  // NOAA planetary K index JSON -> the latest Kp at or before now, or null.
  // Reads the object list of 2026 and the older header-row list.
  function parseKp(text, nowMs) {
    var data;
    try { data = JSON.parse(text); } catch (e) { return null; }
    if (!data || Object.prototype.toString.call(data) !== "[object Array]" || !data.length) return null;
    var rows = [], i, row, t, kp;
    if (data[0] && typeof data[0] === "object" && !Array.isArray(data[0]) && data[0].time_tag !== undefined) {
      for (i = 0; i < data.length; i++) {
        row = data[i];
        t = kpTime(row && row.time_tag);
        kp = row && (typeof row.Kp === "number" ? row.Kp : Number(row.Kp));
        if (t !== null && isFinite(kp) && kp >= 0 && kp <= 9) rows.push({ t: t, kp: kp });
      }
    } else if (Object.prototype.toString.call(data[0]) === "[object Array]") {
      var head = data[0], ti = -1, ki = -1;
      for (i = 0; i < head.length; i++) {
        if (head[i] === "time_tag") ti = i;
        if (head[i] === "Kp" || head[i] === "kp") ki = i;
      }
      if (ti < 0 || ki < 0) return null;
      for (i = 1; i < data.length; i++) {
        row = data[i];
        t = kpTime(row && row[ti]);
        kp = Number(row && row[ki]);
        if (t !== null && isFinite(kp) && kp >= 0 && kp <= 9) rows.push({ t: t, kp: kp });
      }
    }
    if (!rows.length) return null;
    rows.sort(function (a, b) { return a.t - b.t; });
    var best = null;
    for (i = 0; i < rows.length; i++) {
      if (typeof nowMs === "number" && rows[i].t > nowMs + 3 * 3600000) break;
      best = rows[i];
    }
    return best;
  }

  function metTime(s) {
    var m = /^(\d{4})-(\d\d)-(\d\d) (\d\d):(\d\d)/.exec(String(s || ""));
    if (!m) return null;
    return new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3]), Number(m[4]), Number(m[5])).getTime();
  }

  // Met Office forecast with cloud cover N (0..100) -> { cover, words, t } for
  // the hour now, or null.
  function parseCloud(xml, nowMs) {
    var s = typeof xml === "string" ? xml : "";
    var st = /<station\b[^>]*>([\s\S]*?)<\/station>/.exec(s);
    if (!st) return null;
    var rows = [], re = /<forecast>([\s\S]*?)<\/forecast>/g, f, t, n;
    while ((f = re.exec(st[1]))) {
      t = metTime(tag(f[1], "ftime"));
      n = tag(f[1], "N");
      if (t === null || !/^\d{1,3}$/.test(n)) continue;
      n = Number(n);
      if (n > 100) continue;
      rows.push({ t: t, cover: n, words: tag(f[1], "W").slice(0, 40) });
    }
    if (!rows.length) return null;
    rows.sort(function (a, b) { return a.t - b.t; });
    var cur = null, i;
    for (i = 0; i < rows.length; i++) if (rows[i].t <= nowMs) cur = rows[i];
    if (!cur || nowMs - cur.t > 3 * 3600000) cur = rows[0].t > nowMs ? rows[0] : null;
    return cur;
  }

  // One helper section: "kind=fresh|last|none age=<s>" then the body.
  function parseFeed(text) {
    var t = String(text || ""), nl = t.indexOf("\n");
    var head = nl < 0 ? t : t.slice(0, nl);
    var m = /^kind=(fresh|last|none) age=(\d+)/.exec(head);
    if (!m) return { kind: "none", age: 0, body: "" };
    return { kind: m[1], age: Number(m[2]), body: nl < 0 ? "" : t.slice(nl + 1) };
  }

  function parseSections(text) {
    var out = {}, name = null;
    String(text || "").split("\n").forEach(function (line) {
      var m = /^@([a-z]+)$/.exec(line);
      if (m) { name = m[1]; out[name] = ""; }
      else if (name) out[name] += (out[name] ? "\n" : "") + line;
    });
    return out;
  }

  // The helper's `living sky` answer -> parsed feeds. A layer is usable
  // only when it is fresh and under an hour old.
  function parseLivingReply(text, nowMs) {
    var sec = parseSections(text);
    var aurora = parseFeed(sec.aurora), kp = parseFeed(sec.kp), cloud = parseFeed(sec.cloud);
    function usable(feed) { return feed.kind === "fresh" && feed.age <= FRESH_MAX; }
    return {
      aurora: usable(aurora) ? parseAurora(aurora.body) : null,
      kp: usable(kp) ? parseKp(kp.body, nowMs) : null,
      cloud: usable(cloud) ? parseCloud(cloud.body, nowMs) : null,
      auroraKind: aurora.kind, kpKind: kp.kind, cloudKind: cloud.kind
    };
  }

  // What the sky draws besides the sun. Moon is always local. Clouds and
  // aurora appear only from a fresh fetch; otherwise they are absent.
  // sunAlt is the sun's altitude in degrees (from logic.js).
  function skyLayers(reply, nowMs, sunAlt) {
    var moon = moonPlace(nowMs);
    var cloud = reply && reply.cloud ? reply.cloud.cover : null;
    var activity = reply ? auroraTonight(reply.aurora, nowMs) : null;
    var fromKp = false;
    if (activity === null && reply && reply.kp) {
      activity = reply.kp.kp;
      fromKp = true;
    }
    var dark = typeof sunAlt === "number" && sunAlt <= DARK_SUN;
    var clearEnough = cloud === null || cloud <= CLOUD_HIDE;
    var aurora = null;
    var min = fromKp ? KP_MIN : AURORA_MIN;
    if (dark && clearEnough && activity !== null && activity >= min) {
      aurora = { activity: activity, opacity: Math.min(0.28, 0.06 + activity * 0.03) };
    }
    return {
      moon: moon,
      cloud: cloud,
      cloudOpacity: cloud === null ? 0 : Math.min(0.16, cloud / 100 * 0.16),
      aurora: aurora
    };
  }

  var api = {
    moonAltitude: moonAltitude, moonPhase: moonPhase, moonDay: moonDay, moonPlace: moonPlace,
    parseAurora: parseAurora, auroraTonight: auroraTonight, parseKp: parseKp, parseCloud: parseCloud,
    parseLivingReply: parseLivingReply, skyLayers: skyLayers, parseFeed: parseFeed
  };
  if (typeof module !== "undefined" && module.exports) module.exports = api;
  else root.ImpetusLiving = api;
})(this);
