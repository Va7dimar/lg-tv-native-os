// Impetus Home controller: the living room, the control room, the engine
// room, Iceland, the sleep notice, the bedtime card, the morning room and the turns between them. Rules: DESIGN.md.
// Chromium 79: ES5 only.
(function () {
  "use strict";
  var L = window.ImpetusLogic, LUNA = window.ImpetusLuna, CFG = window.IMPETUS_CONFIG;
  var SKY = window.ImpetusLiving;
  var ML = window.ImpetusMusicLogic, MUSIC = window.ImpetusMusic;
  var $ = function (id) { return document.getElementById(id); };

  var HORIZON = 691, ARC_RISE = 330, X0 = -140, X1 = 2060;
  var KEY = { LEFT: 37, UP: 38, RIGHT: 39, DOWN: 40, OK: 13, BACK: 461, BACKSPACE: 8, ESC: 27 };
  var NOTICE_SECONDS = 120;   // the keeper brings the notice up this long before standby
  var TALK_ROWS = 9, LOG_LINES = 14, PHONE_ROWS = 4;

  var room = "living";        // living | control | engine | overhead | iceland | notice | bedtime | music | morning
  var focusIdx = 0, focusables = [];
  var idleTimer = null, stateTimer = null, stillTimer = null, engineTimer = null, noticeTimer = null;
  var caps = {}, state = {}, sceneKeys = [];
  var stillBusy = false, liveDead = false;
  var conns = [], hosts = {}, resolving = {};
  var noticeUntil = 0, dismissed = 0, cancelling = false;
  var musicTaken = 0;         // the "at" of the last {show: "music"} params taken
  var isleBuilt = false, isleState = null, isleBusy = 0, isleFetchTimer = null, isleAgeTimer = null;
  var flightState = null, flightBusy = 0, flightTimer = null, camBusy = 0, camTimer = null;
  var BED_CARD = 60;          // the keeper takes over (dims) when the card is left this long
  var bedAt = 0, bedAnswered = 0, bedTimer = null, bedSent = 0;
  var phonesSig = null, armedPhone = null, armTimer = null;
  var MORNING_ASK = 600;      // a lost launch: the state's ask still counts this long
  var morningSeen = 0, morningTimer = null, weatherTimer = null, weatherReply = null, weatherBusy = 0;
  var livingReply = null, livingBusy = 0, livingTimer = null;

  function every(seconds, fallback) { return (seconds || fallback) * 1000; }
  function noop() {}

  // ---------- Fit: lay out at 1920x1080, scale with zoom (never transform) ----------
  function fit() {
    var z = Math.min(window.innerWidth / 1920, window.innerHeight / 1080);
    document.body.style.zoom = z;
  }

  // ---------- Room 1: the living room ----------
  function pathFor(day, from, to) {
    var span = day.set - day.rise, d = "";
    for (var t = from; t <= to + 1; t += 5 * 60000) {
      var tt = Math.min(t, to);
      var x = X0 + (tt - day.rise) / span * (X1 - X0);
      var y = HORIZON - (L.sunAltitude(tt) + 0.833) / (day.peakAlt + 0.833) * ARC_RISE;
      d += (d ? " L" : "M") + x.toFixed(1) + " " + y.toFixed(1);
      if (tt === to) break;
    }
    return d;
  }

  function hm(ms) { return L.formatClock(new Date(ms)); }

  function drawSkyLayers(t) {
    if (!SKY) return;
    var layers = SKY.skyLayers(livingReply, t, L.sunAltitude(t));
    $("cloudwash").setAttribute("opacity", layers.cloudOpacity);
    $("aurora").setAttribute("opacity", layers.aurora ? layers.aurora.opacity : 0);
    var moon = $("moon"), place = layers.moon;
    if (!place) { moon.setAttribute("opacity", 0); return; }
    moon.setAttribute("opacity", 0.92);
    moon.removeAttribute("transform");
    $("moonclip").setAttribute("cx", place.x.toFixed(1));
    $("moonclip").setAttribute("cy", place.y.toFixed(1));
    $("moondiscfill").setAttribute("cx", place.x.toFixed(1));
    $("moondiscfill").setAttribute("cy", place.y.toFixed(1));
    // The shade sits toward the dark limb: left when waxing, right when waning.
    var shift = (place.waxing ? -1 : 1) * place.illum * 26;
    $("moonshade").setAttribute("cx", (place.x + shift).toFixed(1));
    $("moonshade").setAttribute("cy", place.y.toFixed(1));
  }

  function fetchLiving() {
    if (!caps.exec || !SKY) return;
    if (livingBusy && Date.now() - livingBusy < 30000) return;
    var mine = livingBusy = Date.now();
    LUNA.ctl(["living", "sky"]).then(function (text) {
      return SKY.parseLivingReply(text, Date.now());
    }, function () {
      return { aurora: null, kp: null, cloud: null };
    }).then(function (r) {
      if (livingBusy === mine) livingBusy = 0;
      livingReply = r;
      if (room === "living") drawLiving();
    });
  }

  function drawLiving() {
    var now = new Date(), t = now.getTime();
    $("clock").textContent = L.formatClock(now);
    $("date").textContent = L.formatDate(now);
    drawSkyLayers(t);

    var day = L.sunDay(now);
    var sun = $("sun"), glow = $("glow");
    if (day.rise === null || day.set === null) {
      $("arc").setAttribute("d", ""); $("travelled").setAttribute("d", "");
      sun.style.display = "none"; glow.style.display = "none";
      $("sunline").textContent = "";
      return;
    }
    $("arc").setAttribute("d", pathFor(day, day.rise, day.set));
    var x, y;
    if (t >= day.rise && t <= day.set) {
      $("travelled").setAttribute("d", pathFor(day, day.rise, t));
      x = X0 + (t - day.rise) / (day.set - day.rise) * (X1 - X0);
      y = HORIZON - (L.sunAltitude(t) + 0.833) / (day.peakAlt + 0.833) * ARC_RISE;
      sun.style.display = ""; glow.style.opacity = 1;
    } else {
      // Night: the point sinks under the line, a dim glow spills over it
      // on the side where the sun went down or will come up.
      $("travelled").setAttribute("d", t > day.set ? pathFor(day, day.rise, day.set) : "");
      x = t > day.set ? 1700 : 220;
      y = HORIZON + 12;
      sun.style.display = "none"; glow.style.opacity = 0.7;
    }
    sun.setAttribute("cx", x); sun.setAttribute("cy", y);
    glow.setAttribute("cx", x); glow.setAttribute("cy", y);
    glow.style.display = "";

    var sl = $("sunline");
    sl.innerHTML = "";
    function word(s) { sl.appendChild(document.createTextNode(s)); }
    function num(s) { sl.appendChild(span("n", s)); }
    function sep() { sl.appendChild(span("sep", "·")); }
    var mins = Math.round((day.set - day.rise) / 60000);
    word("sunrise "); num(hm(day.rise)); sep();
    word("sunset "); num(hm(day.set)); sep();
    num(String(Math.floor(mins / 60))); word(" h ");
    num(String(mins % 60)); word(" min");
  }

  // ---------- Building blocks ----------
  function span(cls, text) {
    var e = document.createElement("span");
    e.className = cls;
    e.textContent = text || "";
    return e;
  }

  function key(cls, onPress) {
    var b = document.createElement("button");
    b.className = "key " + cls;
    b.setAttribute("data-focus", "");
    b._press = onPress;
    return b;
  }

  // ---------- Room 2: the control room ----------
  function renderShortcuts() {
    var box = $("shortcuts");
    box.innerHTML = "";
    (CFG.shortcuts || []).slice(0, 3).forEach(function (s) {
      var b = key("shortcut", function () { return LUNA.launch(s.id, s.params); });
      b.appendChild(span("name", s.label));
      b.appendChild(span("place", s.place));
      box.appendChild(b);
    });
  }

  function renderApps(apps) {
    var box = $("apps");
    box.innerHTML = "";
    var all = L.pickApps(apps, CFG), list = all.slice(0, 12);
    for (var c = 0; c < 2; c++) {
      var col = document.createElement("section");
      col.className = "appcol";
      list.slice(c * 6, c * 6 + 6).forEach(function (a) {
        var b = key("appbar", function () { return LUNA.launch(a.id); });
        b.textContent = a.label.toUpperCase();
        col.appendChild(b);
      });
      box.appendChild(col);
    }
    var extra = all.length - list.length;
    $("note").hidden = extra <= 0;
    $("note").textContent = extra > 0 ? extra + " more: order them in config.js" : "";
  }

  function sceneCtx() {
    return { caps: caps, night: L.nightWindow(Date.now()), fallback: CFG.appleTv.id };
  }

  // A scene is drawn only when this TV can do at least one of its parts.
  function renderScenes() {
    var box = $("scenes");
    box.innerHTML = "";
    sceneKeys = [];
    L.scenesForHour(CFG.scenes, CFG.hour, Date.now()).forEach(function (scene) {
      if (sceneKeys.length >= 3 || !L.sceneWords(scene, sceneCtx())) return;
      var b = key("scene", function () { return pressScene(scene); });
      var st = span("state", "");
      b.appendChild(span("name", scene.label || scene.id.toUpperCase()));
      b.appendChild(span("does", scene.does));
      b.appendChild(st);
      box.appendChild(b);
      sceneKeys.push({ scene: scene, el: b, state: st });
    });
    $("sceneslabel").hidden = sceneKeys.length === 0;
  }

  // A latched key turns its scene off; any other starts its scene (the
  // helper ends the one that was on first).
  function pressScene(scene) {
    if (state.scene === scene.id) {
      return LUNA.ctl(["scene", "off"]).then(function () {
        state.scene = "";
        paintState();
        return refreshState();
      });
    }
    var words = L.sceneWords(scene, sceneCtx());
    if (!words) return Promise.reject(new Error("scene not available"));
    return LUNA.ctl(["scene", "on"].concat(words)).then(function (out) {
      if (L.parseKv(out).ok !== "1") throw new Error("scene refused: " + out);
      state.scene = scene.id; state.sleep = ""; state.end = ""; state.screenoff = "";
      paintState();
      setTimeout(refreshState, 2000);
    });
  }

  function paintState() {
    sceneKeys.forEach(function (k) {
      var line = L.sceneLine(state, k.scene.id);
      k.el.classList.toggle("latched", line !== null);
      k.state.textContent = line || "";
    });
    $("shieldcount").textContent = L.shieldText(state);
    $("shield").classList.toggle("latched", state.shield === "on");
    $("shieldstate").textContent = L.shieldLine(state);
    $("shielddoes").textContent = "Blocks LG's own ads, tracking and content recognition" +
      (Number(state.hosts) > 0 ? ": " + state.hosts + " hosts." : ".");
    // No web server on this TV (or no helper): no PHONE key, no list.
    $("phone").hidden = $("phones").hidden = !state.phone || state.phone === "none";
    $("phone").classList.toggle("latched", state.phone === "on");
    $("phonestate").textContent = L.phoneLine(state);
  }

  function refreshState() {
    if (!caps.exec) return Promise.resolve();
    return LUNA.ctl(["state"]).then(function (text) {
      state = L.parseKv(text);
      paintState();
      checkNotice();
      checkBedtime();
      checkMorning();
    }, noop);
  }

  // ---------- The APPLE TV still ----------
  function isDark(img) {
    try {
      var c = document.createElement("canvas");
      c.width = 32; c.height = 18;
      var g = c.getContext("2d");
      g.drawImage(img, 0, 0, 32, 18);
      var d = g.getImageData(0, 0, 32, 18).data, sum = 0;
      for (var i = 0; i < d.length; i += 4) sum += d[i] + d[i + 1] + d[i + 2];
      return sum / (d.length / 4 * 3) < 8;
    } catch (e) { return false; }
  }

  function showStill(s) {
    var img = $("still");
    if (!s) {
      img.hidden = true;
      $("appletv").classList.remove("has-still");
      $("stillage").textContent = "";
      return;
    }
    img.src = s.src;
    img.hidden = false;
    $("appletv").classList.add("has-still");
    $("stillage").textContent = L.stillAge(s.kind, s.age);
  }

  // A live capture first; when it is black (nothing on the video plane while
  // Impetus is in front) the helper is asked for the last still it kept.
  function refreshStill() {
    if (!caps.capture || stillBusy || room !== "control") return;
    stillBusy = true;
    var again = false;
    LUNA.still(liveDead).then(function (s) {
      if (!s || s.kind === "none" || !s.src) { showStill(null); return; }
      return new Promise(function (resolve) {
        var probe = new Image();
        probe.onload = function () {
          if (s.kind === "live" && isDark(probe)) { liveDead = true; again = true; }
          else showStill(s);
          resolve();
        };
        probe.onerror = function () { showStill(null); resolve(); };
        probe.src = s.src;
      });
    }).then(noop, noop).then(function () {
      stillBusy = false;
      if (again) refreshStill();
    });
  }

  // ---------- Room 3: the engine room ----------
  function drawVitals(v) {
    $("temp").textContent = v.tempC === null ? "–" : String(v.tempC);
    $("uptime").textContent = v.uptime || "–";
    $("memtext").textContent = v.mem ? v.mem.text : "–";
    $("membar").style.width = (v.mem ? v.mem.pct : 0) + "%";
    $("disktext").textContent = v.disk ? v.disk.text : "–";
    $("diskbar").style.width = (v.disk ? v.disk.pct : 0) + "%";
  }

  function drawTalkers() {
    var g = L.groupTalkers(conns, hosts), ol = $("talklist");
    $("talktotal").textContent = String(g.total);
    ol.innerHTML = "";
    var max = g.rows.length ? g.rows[0].count : 1;
    g.rows.slice(0, TALK_ROWS).forEach(function (r) {
      var li = document.createElement("li"), bar = span("bar", ""), who = span("who", "");
      bar.style.width = Math.max(2, Math.round(r.count / max * 100)) + "%";
      who.appendChild(document.createTextNode(r.prog));
      who.appendChild(span("arrow", " → "));
      who.appendChild(span("owner", r.owner));
      li.appendChild(bar); li.appendChild(who); li.appendChild(span("num", String(r.count)));
      ol.appendChild(li);
    });
  }

  function drawLog(lines) {
    var ol = $("loglist");
    ol.innerHTML = "";
    lines.slice().reverse().forEach(function (l) {
      var li = document.createElement("li");
      if (l.t) li.appendChild(document.createTextNode(l.t + " "));
      if (l.who) li.appendChild(span("who", l.who + " "));
      li.appendChild(document.createTextNode(l.msg));
      ol.appendChild(li);
    });
  }

  // Names for the far ends, a few new ones per refresh so the TV is not
  // flooded with lookups.
  function resolveHosts() {
    var budget = 4;
    conns.forEach(function (c) {
      if (budget <= 0 || hosts[c.ip] !== undefined || resolving[c.ip]) return;
      budget--;
      resolving[c.ip] = true;
      LUNA.hostOf(c.ip).then(function (h) { hosts[c.ip] = h; }, function () { hosts[c.ip] = null; })
        .then(function () { delete resolving[c.ip]; if (room === "engine") drawTalkers(); });
    });
  }

  function refreshEngine() {
    if (room !== "engine") return Promise.resolve();
    return LUNA.ctl(["engine"]).then(function (text) {
      var s = L.parseSections(text);
      drawVitals(L.parseVitals(L.parseKv(s.vitals)));
      state = L.parseKv(s.state);
      paintState();
      drawPhones(L.parsePhones(s.state));
      conns = L.parseNetstat(s.talk);
      resolveHosts();
      drawTalkers();
      drawLog(L.filterLog(s.log, LOG_LINES));
    }, noop);
  }

  function pressShield() {
    return LUNA.ctl(["shield", state.shield === "on" ? "off" : "on"]).then(function (out) {
      var kv = L.parseKv(out);
      if (kv.error) console.log("shield:", kv.error);
      return refreshEngine();
    });
  }

  // ---------- Room 4: Iceland ----------
  // Drawn at once from what it last had, then fetched on the way in and every
  // 120 s, one fetch at a time; the lights age once a minute. A failed fetch
  // only turns the source line to "feed down since"; keys never wait on it.
  function drawIceland() { window.ImpetusIceland.draw(isleState, Date.now()); }

  function fetchIceland() {
    if (isleBusy && Date.now() - isleBusy < 30000) return;   // one in flight; a lost answer frees the slot after 30 s
    var mine = isleBusy = Date.now();
    LUNA.ctl(["iceland", "quakes"]).then(function (text) {
      return L.parseQuakeReply(text, Date.now());
    }, function () {
      return { kind: "none", age: 0, quakes: null };
    }).then(function (r) {
      if (isleBusy === mine) isleBusy = 0;
      isleState = L.isleStep(isleState, r, Date.now());
      if (room === "iceland") drawIceland();
    });
  }

  // Aircraft: every 60 s while open, one fetch at a time, the same calm rule.
  function fetchFlights() {
    if (flightBusy && Date.now() - flightBusy < 30000) return;
    var mine = flightBusy = Date.now();
    LUNA.ctl(["iceland", "flights"]).then(function (text) {
      return L.parseFlightReply(text, Date.now());
    }, function () {
      return { kind: "none", age: 0, flights: null };
    }).then(function (r) {
      if (flightBusy === mine) flightBusy = 0;
      flightState = L.flightStep(flightState, r, Date.now());
      if (room === "iceland") window.ImpetusIceland.drawFlights(flightState, Date.now());
    });
  }

  // The road camera: a frame a minute while open. The window shows only a
  // young frame in daylight at the camera; otherwise it is simply not there.
  function fetchWebcam() {
    if (camBusy && Date.now() - camBusy < 30000) return;
    var mine = camBusy = Date.now();
    LUNA.webcam().then(null, function () { return { kind: "none", age: 0, src: null }; }).then(function (c) {
      if (camBusy === mine) camBusy = 0;
      if (room !== "iceland") return;
      var box = $("islecam"), now = Date.now();
      if (!c.src || !L.webcamShown(c.kind, c.age, now)) { box.classList.remove("on"); return; }
      $("islecamimg").src = c.src;
      $("islecamsrc").textContent = L.webcamCredit(c.age, now);
      box.classList.add("on");
    });
  }

  function openIceland() {
    var I = window.ImpetusIceland;
    if (!isleBuilt) { I.build($("islebase"), $("islequakes"), $("islemotion"), $("isleflights")); isleBuilt = true; }
    drawIceland();
    // Planes last seen over 3 min ago are not drawn again on the way back in.
    if (flightState) flightState = { trails: L.flightTrails(flightState.trails, [], Date.now()), goodAt: flightState.goodAt, down: flightState.down };
    I.drawFlights(flightState, Date.now());
    fetchIceland();
    fetchFlights();
    $("islecam").classList.remove("on");   // an old frame never shows on the way in
    fetchWebcam();
    isleFetchTimer = setInterval(fetchIceland, 120000);
    isleAgeTimer = setInterval(drawIceland, 60000);
    flightTimer = setInterval(fetchFlights, 60000);
    camTimer = setInterval(fetchWebcam, 60000);
  }

  // ?fps=1 (or launch params with "fps"): frames per second, top left, for the TV check.
  function showFps() {
    var box = document.createElement("div"), n = 0, t0 = Date.now();
    box.className = "fps";
    document.body.appendChild(box);
    (function tick() {
      n++;
      var t = Date.now();
      if (t - t0 >= 1000) { box.textContent = Math.round(n * 1000 / (t - t0)) + " fps"; n = 0; t0 = t; }
      requestAnimationFrame(tick);
    })();
  }

  // ---------- The phone remote (issue #21) ----------
  // The PHONE switch starts or stops the helper's web server; each paired
  // phone is a bar that revokes it on a second press within a few seconds.
  function pressPhone() {
    return LUNA.ctl(["phone", state.phone === "on" ? "stop" : "start"]).then(function (out) {
      var kv = L.parseKv(out);
      if (kv.error) console.log("phone:", kv.error);
      return refreshEngine();
    });
  }

  function disarmPhone() {
    clearTimeout(armTimer);
    armedPhone = null;
    var bars = document.querySelectorAll(".phonebar");
    for (var i = 0; i < bars.length; i++) {
      bars[i].classList.remove("armed");
      bars[i].lastChild.textContent = "REVOKE";
    }
  }

  function pressRevoke(p, bar) {
    if (armedPhone !== p.id) {
      disarmPhone();
      armedPhone = p.id;
      bar.classList.add("armed");
      bar.lastChild.textContent = "PRESS AGAIN TO REVOKE";
      armTimer = setTimeout(disarmPhone, 4000);
      return null;
    }
    disarmPhone();
    return LUNA.ctl(["phone", "revoke", "id=" + p.id]).then(refreshEngine);
  }

  // Redrawn only when the list changes, so focus and an armed bar stay put.
  function drawPhones(list) {
    list = list.slice(0, PHONE_ROWS);
    var sig = list.map(function (p) { return p.id; }).join(",");
    if (sig === phonesSig) return;
    phonesSig = sig;
    disarmPhone();
    var nav = $("phones");
    nav.innerHTML = "";
    list.forEach(function (p) {
      var b = key("phonebar", null);
      b._press = function () { return pressRevoke(p, b); };
      b.appendChild(document.createTextNode(p.name.toUpperCase()));
      b.appendChild(span("when", L.pairedLine(p.at)));
      b.appendChild(span("act", "REVOKE"));
      nav.appendChild(b);
    });
    if (room === "engine") { collect(); paintFocus(); }
  }

  // ---------- The sleep notice ----------
  function showNotice(until) {
    noticeUntil = until;
    setRoom("notice", true);
  }

  function drawNotice() {
    $("countdown").textContent = L.countdown(noticeUntil, Date.now());
    // Standby did not come (or the TV just woke up): back to the living room.
    if (Date.now() / 1000 > noticeUntil + 15) setRoom("living", true);
  }

  // Any key: drop the timer and go back to what was on.
  function cancelNotice() {
    if (cancelling) return;
    cancelling = true;
    dismissed = noticeUntil;
    LUNA.ctl(["sleep", "cancel"]).then(function (text) {
      var prev = L.parseKv(text).prev;
      setRoom("living", true);
      if (L.isSafeId(prev)) return LUNA.launch(prev);
    }).then(noop, noop).then(function () {
      cancelling = false;
      if (room === "notice") setRoom("living", true);
    });
  }

  // The keeper opens Impetus with {notice, until}; if those params are lost
  // on the way, the timer itself says a standby is near.
  function checkNotice() {
    var until = Number(state.sleep);
    if (room === "notice" || !(until > 0) || until === dismissed) return;
    var left = until - Date.now() / 1000;
    if (left > 0 && left <= NOTICE_SECONDS) showNotice(until);
  }

  // ---------- The bedtime card (#24) ----------
  // The keeper opens Impetus with {notice: "bedtime", at} at the set hour.
  // WIND DOWN runs that scene; NOT TONIGHT (or BACK) goes back to what was
  // on. Left alone, the keeper brings back what was on and dims it.

  function bedScene() {
    var id = CFG.bedtime && CFG.bedtime.scene, found = null;
    (CFG.scenes || []).forEach(function (s) { if (s.id === id) found = s; });
    return found && L.sceneWords(found, sceneCtx()) ? found : null;
  }

  // Tell the keeper when (tonight's or tomorrow's hour, local time). Sent at
  // start and again at most once an hour as Impetus is shown; no hour, no
  // exec or no scene to offer: no nudge.
  function sendBedtime(force) {
    if (!caps.exec || (!force && Date.now() - bedSent < 3600000)) return;
    bedSent = Date.now();
    var words = bedScene() ? L.bedtimeWords(CFG.bedtime, Date.now()) : null;
    LUNA.ctl(words || ["bedtime", "off"]).then(noop, noop);
  }

  function showBedtime(at) {
    var scene = bedScene();
    if (!scene) return;
    bedAt = at;
    $("bedclock").textContent = L.formatClock(new Date(at * 1000));
    $("bedname").textContent = scene.label || scene.id.toUpperCase();
    $("beddoes").textContent = scene.does || "";
    var b = CFG.bedtime || {};
    $("bednote").textContent = "Left alone, the picture dims a step every " + (b.everyMinutes || 15) +
      " min. Any key brings it back.";
    setRoom("bedtime", true);
  }

  function bedAnswer(word) {
    bedAnswered = bedAt;
    return LUNA.ctl(["bedtime", "answer", word]).then(function (text) { return L.parseKv(text).prev; }, noop);
  }

  function pressBedGo() {
    var scene = bedScene();
    return bedAnswer("winddown").then(function () {
      setRoom("living", true);
      if (scene) return pressScene(scene);
    });
  }

  function pressBedLater() {
    return bedAnswer("later").then(function (prev) {
      setRoom("living", true);
      if (L.isSafeId(prev)) return LUNA.launch(prev);
    });
  }

  // The keeper's params lost on the way: the state says a card is asked.
  // A dimming the state names ends here too: this page only asks it after a
  // key opened the control room.
  function checkBedtime() {
    var asked = Number(state.bedask);
    if (room !== "bedtime" && asked > 0 && asked !== bedAnswered && Date.now() / 1000 - asked < BED_CARD) {
      bedAnswered = asked;
      showBedtime(asked);
    }
    if (state.dim && room === "control") LUNA.ctl(["bedtime", "wake"]).then(noop, noop);
  }

  // ---------- The morning room (#25) ----------
  // The keeper opens Impetus with {notice: "morning", at} on the set days.
  // Weather from the Met Office through the helper; a failed fetch only
  // turns the source line to "feed down". Any key opens the control room.

  function drawMorningWeather() {
    var w = L.morningWeather(weatherReply && weatherReply.forecast, Date.now());
    $("mweather").hidden = !w;
    $("msource").textContent = L.weatherSource(weatherReply, Date.now(), /^[0-9]+$/.test(state.station || ""));
    if (!w) return;
    $("mtemp").textContent = L.formatTemp(w.now.temp);
    $("mnowwords").textContent = w.now.words;
    $("mwind").textContent = L.windLine(w.now);
    var ol = $("mlater");
    ol.innerHTML = "";
    w.later.forEach(function (r) {
      var li = document.createElement("li");
      li.appendChild(span("when", L.formatClock(new Date(r.t))));
      li.appendChild(span("t", L.formatTemp(r.temp)));
      li.appendChild(span("w", r.words));
      ol.appendChild(li);
    });
  }

  function drawMorning() {
    var now = new Date(), day = L.sunDay(now);
    $("mclock").textContent = L.formatClock(now);
    $("mdate").textContent = L.formatDate(now);
    $("msunline").textContent = day.rise === null || day.set === null ? "" :
      "sunrise " + hm(day.rise) + "  ·  sunset " + hm(day.set);
    drawMorningWeather();
  }

  // One fetch at a time. A failed fetch keeps the forecast it had, marked
  // as down since it was got.
  function fetchWeather() {
    if (weatherBusy && Date.now() - weatherBusy < 30000) return;
    var mine = weatherBusy = Date.now();
    LUNA.ctl(["morning", "weather"]).then(L.parseWeatherReply, function () {
      return { kind: "none", age: 0, forecast: null };
    }).then(function (r) {
      if (weatherBusy === mine) weatherBusy = 0;
      var now = Date.now();
      if (r.forecast) { weatherReply = r; weatherReply.gotAt = now - r.age * 1000; }
      else if (weatherReply && weatherReply.forecast) {
        weatherReply = { kind: "last", age: Math.round((now - weatherReply.gotAt) / 1000),
          forecast: weatherReply.forecast, gotAt: weatherReply.gotAt };
      } else weatherReply = r;
      if (room === "morning") drawMorningWeather();
    });
  }

  function showMorning(at) {
    morningSeen = at;
    LUNA.ctl(["morning", "seen"]).then(noop, noop);
    setRoom("morning", true);
  }

  // The keeper's params lost on the way: the state says the view is asked.
  function checkMorning() {
    var asked = Number(state.morningask);
    if (room !== "morning" && room !== "notice" && room !== "bedtime" && asked > 0 && asked !== morningSeen &&
        Date.now() / 1000 - asked < MORNING_ASK) showMorning(asked);
  }

  // ---------- Focus ----------
  function collect() {
    var keep = focusables[focusIdx];
    var sel = room === "engine" ? "#engine [data-focus]" : room === "iceland" ? "#iceland [data-focus]" :
      room === "bedtime" ? "#bedtime [data-focus]" : room === "overhead" ? "#overhead [data-focus]" :
      "#control [data-focus]";
    focusables = Array.prototype.slice.call(document.querySelectorAll(sel))
      .filter(function (el) { return !el.hidden; });
    var i = focusables.indexOf(keep);
    focusIdx = i >= 0 ? i : 0;
  }

  function paintFocus() {
    var old = document.querySelectorAll(".focused");
    for (var i = 0; i < old.length; i++) old[i].classList.remove("focused");
    if ((room === "control" || room === "engine" || room === "bedtime") && focusables[focusIdx]) {
      focusables[focusIdx].classList.add("focused");
    }
  }

  function moveFocus(dir) {
    if (!focusables.length) return;
    var rects = focusables.map(function (el) {
      var r = el.getBoundingClientRect();
      return { x: r.left, y: r.top, w: r.width, h: r.height };
    });
    focusIdx = L.nearest(rects, focusIdx, dir);
    paintFocus();
  }

  function press() {
    var el = focusables[focusIdx];
    if (!el || !el._press) return;
    el.classList.add("pressed");
    setTimeout(function () { el.classList.remove("pressed"); }, 140);
    var p = el._press();
    if (p && p.then) p.then(noop, function (e) { console.log("press failed", e && (e.errorText || e.message || e)); });
  }

  // ---------- The turns ----------
  function bumpIdle() {
    clearTimeout(idleTimer);
    idleTimer = setTimeout(function () { setRoom("living"); }, every(CFG.idleSeconds, 60));
  }

  function setRoom(next, instant) {
    if (next === room && !instant) return;
    var prev = room, b = document.body.classList;
    room = next;
    b.toggle("instant", !!instant);
    b.toggle("open", next === "control");
    b.toggle("deep", next === "engine");
    b.toggle("up", next === "overhead");
    b.toggle("isle", next === "iceland");
    b.toggle("notice", next === "notice");
    b.toggle("music", next === "music");
    b.toggle("bedtime", next === "bedtime");
    b.toggle("morning", next === "morning");
    ["control", "engine", "overhead", "iceland", "notice", "bedtime", "music", "morning"].forEach(function (id) {
      $(id).setAttribute("aria-hidden", next === id ? "false" : "true");
    });
    if (prev === "overhead" && next !== "overhead") window.ImpetusOverhead.leave();
    clearInterval(stateTimer); clearInterval(stillTimer); clearInterval(engineTimer);
    clearInterval(noticeTimer); clearTimeout(idleTimer); clearTimeout(bedTimer);
    clearInterval(isleFetchTimer); clearInterval(isleAgeTimer); clearInterval(flightTimer); clearInterval(camTimer);
    clearInterval(morningTimer); clearInterval(weatherTimer); clearInterval(livingTimer);
    if (next === "music") MUSIC.start(); else if (prev === "music") MUSIC.stop();
    // The scenes follow the hour of this visit; they stay put while the
    // room is open, so a boundary crossed mid-visit does not move a key.
    if (next === "control") renderScenes();
    collect();
    if (next === "control") {
      // Arriving from the living room lands on APPLE TV; coming back out of
      // the engine room, Iceland or the overhead room lands on that room's door.
      var back = prev === "engine" ? $("door") : prev === "iceland" ? $("isledoor") :
        prev === "overhead" ? $("skydoor") : null;
      focusIdx = back ? Math.max(0, focusables.indexOf(back)) : 0;
      liveDead = false;
      refreshState(); refreshStill();
      stateTimer = setInterval(refreshState, every(CFG.stateEverySeconds, 5));
      stillTimer = setInterval(refreshStill, every(CFG.stillEverySeconds, 3));
      bumpIdle();
    } else if (next === "engine") {
      focusIdx = 0;
      refreshEngine();
      engineTimer = setInterval(refreshEngine, every(CFG.engineEverySeconds, 5));
      bumpIdle();
    } else if (next === "overhead") {
      window.ImpetusOverhead.enter();
      bumpIdle();
    } else if (next === "music") {
      // The piece runs on its own; no timers of the rooms behind it.
    } else if (next === "iceland") {
      focusIdx = 0;
      openIceland();               // a resting view: no idle timer
    } else if (next === "bedtime") {
      focusIdx = 0;
      // Left alone: the keeper brings back what was on; this page steps aside.
      bedTimer = setTimeout(function () { bedAnswered = bedAt; setRoom("living", true); }, (BED_CARD + 5) * 1000);
    } else if (next === "morning") {
      drawMorning();               // a resting view: no idle timer
      fetchWeather();
      morningTimer = setInterval(drawMorning, 30000);
      weatherTimer = setInterval(fetchWeather, 900000);
    } else if (next === "notice") {
      drawNotice();
      noticeTimer = setInterval(drawNotice, 500);
    } else {
      drawLiving();
      fetchLiving();
      livingTimer = setInterval(fetchLiving, 3600000);
    }
    paintFocus();
  }

  function onKey(e) {
    var k = e.keyCode;
    e.preventDefault();
    if (room === "notice") { cancelNotice(); return; }
    if (room === "bedtime") {
      if (k === KEY.BACK || k === KEY.BACKSPACE || k === KEY.ESC) pressBedLater().then(noop, noop);
      else if (k === KEY.LEFT) moveFocus("left");
      else if (k === KEY.RIGHT) moveFocus("right");
      else if (k === KEY.UP) moveFocus("up");
      else if (k === KEY.DOWN) moveFocus("down");
      else if (k === KEY.OK) press();
      return;
    }
    if (room === "living" || room === "music" || room === "morning") { setRoom("control"); return; } // the opening key does nothing else
    if (room !== "iceland") bumpIdle();
    if (k === KEY.BACK || k === KEY.BACKSPACE || k === KEY.ESC) {
      setRoom(room === "engine" || room === "iceland" || room === "overhead" ? "control" : "living");
    }
    else if (k === KEY.LEFT) moveFocus("left");
    else if (k === KEY.RIGHT) moveFocus("right");
    else if (k === KEY.UP) moveFocus("up");
    else if (k === KEY.DOWN) moveFocus("down");
    else if (k === KEY.OK) press();
  }

  // Shown again (first launch, relaunch, back from an app): the sleep notice
  // when the keeper asked for it, else the living room.
  function arrive(raw) {
    var p = L.parseLaunchParams(raw), until = Number(p.until);
    if (p.notice === "sleep" && until > Date.now() / 1000 && until !== dismissed) { showNotice(until); return; }
    var at = Number(p.at);
    if (p.notice === "bedtime" && at > 0 && at !== bedAnswered && room !== "notice") { showBedtime(at); return; }
    // The MUSIC scene: the keeper opens Impetus with {show: "music", at}.
    // A relaunch and the page coming back in front both bring the same params:
    // the second one leaves the piece on.
    if (ML.showMusic(p, Date.now(), musicTaken)) { musicTaken = at; setRoom("music", true); return; }
    if (room === "music" && p.show === "music" && at === musicTaken) return;
    // The morning view never takes over the music piece (the keeper does not
    // ask while a scene is on; this is the page's own guard).
    if (p.notice === "morning" && at > 0 && at !== morningSeen && room !== "notice" && room !== "bedtime" && room !== "music") {
      showMorning(at); refreshState(); return;
    }
    if (room !== "notice" && room !== "bedtime" && room !== "morning") setRoom("living", true);
    sendBedtime(false);
    refreshState();
  }

  function launchParams() {
    // PC preview: ?notice=sleep|bedtime|morning shows that view, ?room=control|engine|iceland|music opens a room.
    var q = location.search || "";
    if (/[?&]notice=sleep/.test(q)) return { notice: "sleep", until: Math.round(Date.now() / 1000) + NOTICE_SECONDS };
    if (/[?&]notice=bedtime/.test(q)) return { notice: "bedtime", at: Math.round(Date.now() / 1000) };
    if (/[?&]notice=morning/.test(q)) return { notice: "morning", at: Math.round(Date.now() / 1000) };
    return window.PalmSystem ? window.PalmSystem.launchParams : null;
  }

  // ---------- Start ----------
  fit();
  if (/[?&]fps=1/.test(location.search || "") || /fps/.test(String((window.PalmSystem && window.PalmSystem.launchParams) || ""))) showFps();
  window.addEventListener("resize", fit);
  document.addEventListener("keydown", onKey);
  document.addEventListener("webOSRelaunch", function (e) { arrive(e && e.detail); });
  document.addEventListener("visibilitychange", function () {
    // The piece stops (no drawing, no asking Spotify) whenever another app is in front.
    if (document.hidden) { if (room === "music") setRoom("living", true); return; }
    arrive(launchParams());
  });

  $("appletv")._press = function () { return LUNA.launch(CFG.appleTv.id); };
  $("door")._press = function () { setRoom("engine"); };
  $("skydoor")._press = function () { setRoom("overhead"); };
  $("isledoor")._press = function () { setRoom("iceland"); };
  $("shield")._press = pressShield;
  $("bedgo")._press = pressBedGo;
  $("bedlater")._press = pressBedLater;
  $("phone")._press = pressPhone;

  drawLiving();
  setInterval(function () { if (room === "living") drawLiving(); }, 60000);
  renderShortcuts();
  paintState();
  LUNA.listApps().then(renderApps, function () {
    $("note").hidden = false; $("note").textContent = "The app list is not available.";
  }).then(function () { collect(); paintFocus(); });

  // Self-test: ask the helper what works on this TV and draw only that.
  LUNA.ctl(["probe"]).then(L.parseCaps, function () { return {}; }).then(function (c) {
    caps = c;
    renderScenes();
    $("door").hidden = !caps.exec;
    $("skydoor").hidden = !caps.exec;
    if (caps.exec) window.ImpetusOverhead.start(LUNA.ctl);
    $("isledoor").hidden = !caps.exec;
    $("shieldline").hidden = !caps.shield;
    $("shield").hidden = !caps.shield;
    collect(); paintFocus();
    if (caps.exec) LUNA.ctl(["start", "target=" + CFG.appleTv.id]).then(noop, noop);
    sendBedtime(true);
    if (room === "living") { fetchLiving(); livingTimer = setInterval(fetchLiving, 3600000); }
    arrive(launchParams());
    var m = /[?&]room=(control|engine|overhead|iceland|music)/.exec(location.search || "");
    if (m) setRoom(m[1], true);
  });
})();
