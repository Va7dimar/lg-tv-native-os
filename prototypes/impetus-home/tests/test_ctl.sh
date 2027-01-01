#!/bin/sh
# Host test of app/bin/impetus-ctl against a stand-in TV (tests/stubs).
# Run on Linux (or WSL): sh tests/test_ctl.sh
# Nothing here touches a real TV, /etc or a real mount: every path the helper
# uses is pointed into a scratch folder.

HERE=$(cd "$(dirname "$0")" && pwd)
CTL="$HERE/../app/bin/impetus-ctl"
W=$(mktemp -d)
FAKE=
trap 'stop_hooks; kill "$FAKE" 2>/dev/null; sh "$CTL" restore >/dev/null 2>&1; rm -rf "$W"' EXIT

export STUB_TV="$W/tv" IMPETUS_RUN="$W/run" IMPETUS_KEEP="$W/keep"
export IMPETUS_ETC_HOSTS="$W/etc-hosts" IMPETUS_HBC_HOSTS="$W/hbc-hosts" IMPETUS_MOUNTINFO="$W/mountinfo"
export IMPETUS_THERMAL="$W/temp" IMPETUS_LOGS="$W/log" IMPETUS_DISK=/
export PATH="$HERE/stubs:$PATH"

US=org.va7dimar.home
HDMI=com.webos.app.hdmi2
RUN=$IMPETUS_RUN
KEEP=$IMPETUS_KEEP

n=0; failed=0
ok() { n=$((n + 1)); echo "ok  $1"; }
bad() { n=$((n + 1)); failed=$((failed + 1)); echo "FAIL $1"; }
is() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (got '$2', want '$3')"; fi; }
yes() { name=$1; shift; if "$@"; then ok "$name"; else bad "$name"; fi; }
no() { name=$1; shift; if "$@"; then bad "$name"; else ok "$name"; fi; }

pic() { sed -n "s/^$2=//p" "$STUB_TV/pic.$1" 2>/dev/null | tail -n 1; }
calls() { grep -c -F -- "$1" "$STUB_TV/calls"; }
st() { sh "$CTL" state | sed -n "s/^$1=//p"; }
wait_for() { i=0; while [ "$i" -lt 75 ]; do if eval "$1"; then return 0; fi; sleep 0.2; i=$((i + 1)); done; return 1; }
# The lock is a symbolic link; a folder in its place also counts as held.
held() { [ -L "$RUN/lock" ] || [ -d "$RUN/lock" ]; }
settle() { sleep 0.3; wait_for '! held'; }
# The app in front, as the TV and the keeper's follower both see it.
tv_front() { echo "$1" > "$STUB_TV/front"; echo "$1" > "$RUN/front"; }
# The boot hook starts a watcher and a wake loop. Killing only the pid file
# leaves the wake loop, and a killed watcher can leave its subscription child.
hook_pids() { ps -eo pid=,args= | awk '$NF ~ /\/boot\/impetus-home$/ { print $1 }'; }
# A subshell, so the recursive call cannot overwrite this pid: POSIX sh has no locals.
kill_tree() (
  kt_pid=$1
  for kt_c in $(ps -eo pid=,ppid= | awk -v p="$kt_pid" '$2 == p { print $1 }'); do
    kill_tree "$kt_c"
  done
  kill "$kt_pid" 2>/dev/null
)
stop_hooks() {
  for sh_p in $(hook_pids); do kill_tree "$sh_p"; done
  wait_for '[ -z "$(hook_pids)" ]'
}
# A fresh TV. A sleeping process stands in for the keeper, so the helper does
# not start a real one and every turn of it is run by hand with `tick`.
reset() {
  stop_hooks
  kill "$FAKE" 2>/dev/null
  rm -rf "$RUN" "$KEEP" "$STUB_TV"
  mkdir -p "$RUN" "$STUB_TV"
  : > "$STUB_TV/calls"
  echo 20 > "$STUB_TV/volume"
  printf 'pictureMode=standard\nbacklight=80\ncolorTemperature=0\n' > "$STUB_TV/pic.$HDMI"
  printf 'pictureMode=vivid\nbacklight=70\n' > "$STUB_TV/pic.netflix"
  printf '127.0.0.1 localhost\n10.0.0.1 keepme\n' > "$W/hbc-hosts"
  rm -f "$W/etc-hosts"; ln "$W/hbc-hosts" "$W/etc-hosts"
  echo "36 25 0:31 /hosts $W/etc-hosts rw - tmpfs tmpfs rw" > "$W/mountinfo"
  echo 47000 > "$W/temp"
  echo "2026-11-14T21:03:15.330001Z [5555.310] user.info audiod [] volume changed 14 -> 12" > "$W/log"
  sleep 600 & FAKE=$!
  echo "$FAKE" > "$RUN/keeper.pid"
  tv_front "$US"
}

# ---------- words ----------
reset
refused() { # name want words...
  name=$1; want=$2; shift 2
  out=$(sh "$CTL" "$@"); code=$?
  if [ "$out" = "error=$want" ] && [ "$code" = 2 ]; then ok "refused: $name"; else bad "refused: $name (got '$out' exit $code)"; fi
}
refused "a semicolon" word state 'a;b'
refused "a command substitution" word state '$(reboot)'
refused "a space" word scene on 'id=x y'
refused "a backtick" word scene on id=film 'mode=`reboot`'
refused "shell text in a value" word scene on id=film 'set=backlight:30;reboot'
refused "an unknown picture key" set scene on id=film set=evil:1
refused "an unknown word" word scene on id=film bogus=1
refused "no scene id" id scene on launch=netflix
refused "sleep of 0 minutes" sleep scene on id=film sleep=0
refused "sleep of 601 minutes" sleep scene on id=film sleep=601
refused "volume above 100" volmax scene on id=film volmax=101
refused "screen off after 601 s" screenoff scene on id=film screenoff=601
refused "sleep with a leading zero" sleep scene on id=film sleep=09
refused "an end hour with a leading zero" end scene on id=film end=08
refused "night values without their hours" night scene on id=film night=backlight:30
refused "an unknown verb" verb bogus
refused "an unknown shield word" shield shield maybe
is "a refused call reaches no TV service" "$(wc -l < "$STUB_TV/calls" | tr -d ' ')" 0
no "a refused call leaves no scene" test -e "$RUN/scene.id"

# ---------- probe ----------
reset
tv_front "$HDMI"
p=$(sh "$CTL" probe | tr '\n' ' ')
is "probe: a TV that can do everything" "$p" "exec=1 capture=1 picture=1 screenoff=1 sleep=1 volume=1 shield=1 count=1 log=1 temp=1 "
: > "$STUB_TV/black"; rm -f "$W/log" "$W/temp"; : > "$W/mountinfo"; : > "$STUB_TV/nomount"; tv_front tennis
p=$(sh "$CTL" probe | tr '\n' ' ')
is "probe: black capture, no picture service, no mount, no log" "$p" "exec=1 capture=0 picture=0 screenoff=1 sleep=1 volume=1 shield=0 count=1 log=0 temp=0 "
is "probe changes no picture value" "$(calls setSystemSettings)" 0

# ---------- FILM NIGHT: mode now, night values after sunset, back at sunrise ----------
reset
out=$(IMPETUS_NOW=1000 sh "$CTL" scene on id=film launch=$HDMI mode=cinema night=backlight:30,colorTemperature:-20 nightstart=2000 end=5000)
is "film: scene on answers at once" "$out" "ok=1"
yes "film: picture mode set once the input is in front" wait_for '[ "$(pic $HDMI pictureMode)" = cinema ]'
settle
is "film: the input was opened" "$(cat "$STUB_TV/front")" "$HDMI"
is "film: state names the scene" "$(st scene)" film
is "film: state names the end" "$(st end)" 5000
is "film: the old mode is written down" "$(grep -c '^mode|pictureMode|standard|1$' "$RUN/orig.$HDMI")" 1
yes "film: and mirrored where it survives a restart" cmp -s "$RUN/orig.$HDMI" "$KEEP/orig.$HDMI"
is "film: before sunset the backlight is untouched" "$(pic $HDMI backlight)" 80
IMPETUS_NOW=1500 sh "$CTL" tick >/dev/null
is "film: still untouched just before sunset" "$(pic $HDMI backlight)" 80
IMPETUS_NOW=2100 sh "$CTL" tick >/dev/null
is "film: after sunset the backlight is dimmed" "$(pic $HDMI backlight)" 30
is "film: and the picture is warmer" "$(pic $HDMI colorTemperature)" -20
c=$(calls setSystemSettings)
IMPETUS_NOW=2200 sh "$CTL" tick >/dev/null
is "film: night values are set once, not every turn" "$(calls setSystemSettings)" "$c"
IMPETUS_NOW=5001 sh "$CTL" tick >/dev/null
is "film: at sunrise the backlight is back" "$(pic $HDMI backlight)" 80
is "film: the colour is back" "$(pic $HDMI colorTemperature)" 0
is "film: the mode is back" "$(pic $HDMI pictureMode)" standard
is "film: the scene is over" "$(st scene)" ""
no "film: nothing is left to put back" test -e "$RUN/orig.$HDMI"
no "film: nor in the surviving copy" test -e "$KEEP/orig.$HDMI"

# ---------- WIND DOWN: dim and quiet now, notice, stay up, put back later ----------
reset
echo netflix > "$RUN/last"
out=$(IMPETUS_NOW=10000 sh "$CTL" scene on id=winddown launch=@last fallback=$HDMI set=backlight:25 volmax=12 sleep=60)
is "wind down: scene on answers at once" "$out" "ok=1"
yes "wind down: what was on before is dimmed" wait_for '[ "$(pic netflix backlight)" = 25 ]'
settle
is "wind down: what was on before is opened again" "$(cat "$STUB_TV/front")" netflix
is "wind down: the volume is lowered" "$(cat "$STUB_TV/volume")" 12
is "wind down: standby is set 60 minutes ahead" "$(st sleep)" 13600
is "wind down: the Apple TV picture is not touched" "$(pic $HDMI backlight)" 80
IMPETUS_NOW=13400 sh "$CTL" tick >/dev/null
no "wind down: no notice before the last 2 minutes" test -e "$RUN/sleep.noticed"
IMPETUS_NOW=13490 sh "$CTL" tick >/dev/null
is "wind down: the notice opens Impetus with the hour" "$(calls '"id":"org.va7dimar.home","params":{"notice":"sleep","until":13600}')" 1
IMPETUS_NOW=13493 sh "$CTL" tick >/dev/null
is "wind down: the notice is shown once" "$(calls '"notice":"sleep"')" 1
tv_front "$US"
is "wind down: a key press cancels and names what was on" "$(sh "$CTL" sleep cancel)" "prev=netflix"
is "wind down: no standby is waiting" "$(st sleep)" ""
IMPETUS_NOW=13700 sh "$CTL" tick >/dev/null
is "wind down: the TV stays up" "$(calls tvpower/power/turnOff)" 0
is "wind down: scene off answers" "$(sh "$CTL" scene off)" "ok=1"
is "wind down: the volume is back at once" "$(cat "$STUB_TV/volume")" 20
is "wind down: the picture waits while another app is in front" "$(pic netflix backlight)" 25
yes "wind down: the wait is written down" test -e "$RUN/pending.netflix"
tv_front netflix
sh "$CTL" tick >/dev/null
is "wind down: the picture is back once its app is in front" "$(pic netflix backlight)" 70
no "wind down: nothing is left waiting" test -e "$RUN/pending.netflix"

# A volume the owner changed in between is left alone.
reset
echo netflix > "$RUN/last"
IMPETUS_NOW=10000 sh "$CTL" scene on id=winddown launch=@last volmax=12 >/dev/null
wait_for '[ -s "$RUN/vol" ]'; settle
echo 15 > "$STUB_TV/volume"
sh "$CTL" scene off >/dev/null
is "wind down: a volume changed by hand is not overwritten" "$(cat "$STUB_TV/volume")" 15

# With nothing on before, the fallback is used.
reset
IMPETUS_NOW=10000 sh "$CTL" scene on id=winddown launch=@last fallback=$HDMI sleep=1 >/dev/null
wait_for '[ -s "$RUN/sleep.until" ]'; settle
is "wind down: with nothing on before, the fallback opens" "$(cat "$STUB_TV/front")" "$HDMI"

# ---------- the sleep timer ends in a normal power-off ----------
IMPETUS_NOW=10061 sh "$CTL" tick >/dev/null
is "sleep: the first power-off call is tried" "$(calls tvpower/power/turnOff)" 1
is "sleep: the next one is taken when the first is unknown" "$(calls tvpower/power/shutDown)" 1
is "sleep: no further call after one is accepted" "$(calls machineOff)" 0
is "sleep: never a reboot" "$(calls reboot)" 0
is "sleep: the scene is over" "$(st scene)" ""
c=$(calls tvpower/power/)
IMPETUS_NOW=10070 sh "$CTL" tick >/dev/null
is "sleep: power-off is asked once" "$(calls tvpower/power/)" "$c"

# ---------- MUSIC: screen off, sound on ----------
reset
out=$(IMPETUS_NOW=30000 sh "$CTL" scene on id=music launch=spotify-beehive screenoff=20)
wait_for '[ -s "$RUN/screenoff.at" ]'
# screenoff.at is written before the launch; wait until Spotify is actually in front.
wait_for '[ "$(cat "$STUB_TV/front")" = spotify-beehive ]'; settle
is "music: Spotify is opened" "$(cat "$STUB_TV/front")" spotify-beehive
is "music: the screen-off hour is set" "$(st screenoff)" 30020
is "music: a toast says so" "$(calls 'Screen off in 20 seconds')" 1
tv_front spotify-beehive
IMPETUS_NOW=30010 sh "$CTL" tick >/dev/null
is "music: the screen stays on until then" "$(calls turnOffScreen)" 0
IMPETUS_NOW=30021 sh "$CTL" tick >/dev/null
is "music: the screen goes off" "$(calls turnOffScreen)" 1
is "music: with nothing to undo the scene is over" "$(st scene)" ""
reset
IMPETUS_NOW=30000 sh "$CTL" scene on id=music launch=spotify-beehive screenoff=20 >/dev/null
wait_for '[ -s "$RUN/screenoff.at" ]'
wait_for '[ "$(cat "$STUB_TV/front")" = spotify-beehive ]'; settle
tv_front netflix
IMPETUS_NOW=30021 sh "$CTL" tick >/dev/null
is "music: the screen stays on when another app is in front" "$(calls turnOffScreen)" 0

# ---------- one scene replaces another ----------
reset
IMPETUS_NOW=1000 sh "$CTL" scene on id=film launch=$HDMI mode=cinema >/dev/null
wait_for '[ "$(pic $HDMI pictureMode)" = cinema ]'; settle
tv_front "$US"
IMPETUS_NOW=1100 sh "$CTL" scene on id=music launch=spotify-beehive screenoff=20 >/dev/null
wait_for '[ "$(cat "$RUN/scene.id" 2>/dev/null)" = music ]'; settle
is "switch: the new scene is on" "$(st scene)" music
yes "switch: the old scene's picture waits for its input" test -e "$RUN/pending.$HDMI"
tv_front "$HDMI"
sh "$CTL" tick >/dev/null
is "switch: and is put back when the input is in front" "$(pic $HDMI pictureMode)" standard

# ---------- the still ----------
reset
tv_front "$HDMI"
sh "$CTL" still > "$W/still"
is "still: a live frame says so" "$(head -n 1 "$W/still")" "kind=live age=0"
is "still: and carries the picture" "$(wc -c < "$W/still" | tr -d ' ')" 4016
: > "$STUB_TV/black"
is "still: a black frame with nothing kept is no still" "$(sh "$CTL" still | head -n 1)" "kind=none age=0"
head -c 3000 /dev/zero | tr '\0' 'y' > "$RUN/last.jpg"; echo 40000 > "$RUN/last.at"
IMPETUS_NOW=40720 sh "$CTL" still > "$W/still"
is "still: a black frame falls back to the kept one, with its age" "$(head -n 1 "$W/still")" "kind=last age=720"
is "still: the kept picture is the one sent" "$(tail -c 3000 "$W/still" | tr -d 'y' | wc -c | tr -d ' ')" 0
rm -f "$STUB_TV/black"
is "still: nolive skips the capture" "$(IMPETUS_NOW=40720 sh "$CTL" still nolive | head -n 1)" "kind=last age=720"
is "still: a kept one older than 6 hours is dropped" "$(IMPETUS_NOW=70000 sh "$CTL" still nolive | head -n 1)" "kind=none age=0"

# ---------- the shield, where Homebrew Channel already keeps hosts in memory ----------
reset
cp "$W/hbc-hosts" "$W/hosts.before"
is "shield: on answers" "$(sh "$CTL" shield on)" "ok=1"
is "shield: an LG ad host goes to the dead address" "$(grep -c '^127.66.66.66 lgads.tv$' "$W/etc-hosts")" 1
is "shield: on IPv6 too" "$(grep -c '^::1 lgads.tv$' "$W/etc-hosts")" 1
is "shield: the lines that were there stay" "$(grep -c '^10.0.0.1 keepme$' "$W/etc-hosts")" 1
is "shield: firmware update hosts are not in the list" "$(grep -c 'snu.lge.com' "$W/etc-hosts")" 0
is "shield: nothing but list lines between the markers" "$(sed -n '/^# impetus-shield begin/,/^# impetus-shield end/p' "$W/etc-hosts" | grep -v -c -e '^127.66.66.66 [a-z0-9.-]*$' -e '^::1 [a-z0-9.-]*$' -e '^# impetus-shield')" 0
yes "shield: the counter reports" wait_for '[ "$(st hits)" = 7 ]'
is "shield: state says on" "$(st shield)" on
yes "shield: on is remembered across a restart" test -e "$KEEP/shield.on"
sh "$CTL" shield on >/dev/null
is "shield: on twice adds the lines once" "$(grep -c '^# impetus-shield begin' "$W/etc-hosts")" 1
read -r _kind cpid < "$RUN/shield.count"
is "shield: off answers" "$(sh "$CTL" shield off)" "ok=1"
yes "shield: off leaves the hosts file as it was" cmp -s "$W/etc-hosts" "$W/hosts.before"
yes "shield: the counter is stopped" wait_for '! kill -0 "$cpid" 2>/dev/null'
is "shield: state says off" "$(st shield)" off
no "shield: off is remembered too" test -e "$KEEP/shield.on"
is "shield: no mount was made" "$(grep -c '^mount ' "$STUB_TV/calls")" 0

# ---------- the shield, with its own mount ----------
reset
rm -f "$W/etc-hosts"; printf '127.0.0.1 localhost\n' > "$W/etc-hosts"; : > "$W/mountinfo"
cp "$W/etc-hosts" "$W/hosts.before"
is "shield (own mount): on answers" "$(sh "$CTL" shield on)" "ok=1"
is "shield (own mount): the hosts file shows the list" "$(grep -c '^127.66.66.66 lgads.tv$' "$W/etc-hosts")" 1
is "shield (own mount): one mount" "$(grep -c '^mount ' "$STUB_TV/calls")" 1
sh "$CTL" shield off >/dev/null
yes "shield (own mount): off leaves the hosts file as it was" cmp -s "$W/etc-hosts" "$W/hosts.before"
: > "$STUB_TV/nomount"
out=$(sh "$CTL" shield on)
is "shield (own mount): a failed mount is reported" "$out" "error=nomount"
is "shield (own mount): and leaves the shield off" "$(st shield)" off
yes "shield (own mount): and the hosts file as it was" cmp -s "$W/etc-hosts" "$W/hosts.before"

# ---------- values go back in the form they were read in ----------
reset
: > "$STUB_TV/numeric"
IMPETUS_NOW=1000 sh "$CTL" scene on id=film launch=$HDMI set=backlight:30,colorTemperature:-20 >/dev/null
wait_for '[ "$(pic $HDMI colorTemperature)" = -20 ]'; settle
is "numbers: a TV that answers in numbers gets a number" "$(calls '"backlight":30}')" 1
is "numbers: a negative value is a number too" "$(calls '"colorTemperature":-20}')" 1
tv_front "$HDMI"
sh "$CTL" scene off >/dev/null
is "numbers: and the old value goes back as a number" "$(calls '"backlight":80}')" 1
reset
IMPETUS_NOW=1000 sh "$CTL" scene on id=film launch=$HDMI set=colorTemperature:-20 >/dev/null
wait_for '[ "$(pic $HDMI colorTemperature)" = -20 ]'; settle
is "numbers: a TV that answers in text gets text" "$(calls '"colorTemperature":"-20"')" 1

# ---------- a put-back the TV refuses is kept and tried again ----------
reset
IMPETUS_NOW=1000 sh "$CTL" scene on id=film launch=$HDMI mode=cinema >/dev/null
wait_for '[ "$(pic $HDMI pictureMode)" = cinema ]'; settle
tv_front "$HDMI"
: > "$STUB_TV/failset"
is "refused put-back: scene off still answers" "$(sh "$CTL" scene off)" "ok=1"
is "refused put-back: the picture is still the scene's" "$(pic $HDMI pictureMode)" cinema
yes "refused put-back: the old values are kept" test -s "$RUN/orig.$HDMI"
yes "refused put-back: on disk too" test -s "$KEEP/orig.$HDMI"
yes "refused put-back: and the put-back waits" test -e "$RUN/pending.$HDMI"
rm -f "$STUB_TV/failset"
sh "$CTL" tick >/dev/null
is "refused put-back: the next turn puts the picture back" "$(pic $HDMI pictureMode)" standard
no "refused put-back: nothing is left waiting" test -e "$RUN/pending.$HDMI"
no "refused put-back: nor on disk" test -e "$KEEP/orig.$HDMI"
# A TV that keeps refusing: the turns stop, the record stays for `restore`.
reset
IMPETUS_NOW=1000 sh "$CTL" scene on id=film launch=$HDMI mode=cinema >/dev/null
wait_for '[ "$(pic $HDMI pictureMode)" = cinema ]'; settle
tv_front "$HDMI"
: > "$STUB_TV/failset"
sh "$CTL" scene off >/dev/null
i=0; while [ "$i" -lt 19 ]; do sh "$CTL" tick >/dev/null; i=$((i + 1)); done
no "refused put-back: after 20 turns the keeper stops trying" test -e "$RUN/pending.$HDMI"
yes "refused put-back: but the record stays on disk" test -s "$KEEP/orig.$HDMI"
c=$(calls setSystemSettings)
sh "$CTL" tick >/dev/null
is "refused put-back: no further call once it stopped" "$(calls setSystemSettings)" "$c"
rm -f "$STUB_TV/failset"
is "refused put-back: restore still puts it back" "$(sh "$CTL" restore)" "ok=1"
is "refused put-back: the picture is back" "$(pic $HDMI pictureMode)" standard

# A key this TV never takes: nothing was changed, so nothing is left to put back.
reset
echo 'contrast=85' >> "$STUB_TV/pic.$HDMI"
echo contrast > "$STUB_TV/failkey"
IMPETUS_NOW=1000 sh "$CTL" scene on id=film launch=$HDMI mode=cinema set=backlight:30,contrast:50 >/dev/null
wait_for '[ "$(pic $HDMI backlight)" = 30 ]'; settle
tv_front "$HDMI"
sh "$CTL" scene off >/dev/null
is "refused key: the rest of the picture is back" "$(pic $HDMI backlight)$(pic $HDMI pictureMode)" 80standard
no "refused key: and no record is left to try again" test -e "$KEEP/orig.$HDMI"
# One value refused at put-back: the mode waits with it, and the values are
# never written into the mode from before.
reset
IMPETUS_NOW=1000 sh "$CTL" scene on id=film launch=$HDMI mode=cinema set=backlight:30 >/dev/null
wait_for '[ "$(pic $HDMI backlight)" = 30 ]'; settle
tv_front "$HDMI"
echo backlight > "$STUB_TV/failkey"
sh "$CTL" scene off >/dev/null
sh "$CTL" tick >/dev/null
is "refused value: the mode stays with its values" "$(pic $HDMI pictureMode)" cinema
is "refused value: the mode from before is not asked for yet" "$(calls '"pictureMode":"standard"')" 0
rm -f "$STUB_TV/failkey"
sh "$CTL" tick >/dev/null
is "refused value: once it is taken, value and mode go back" "$(pic $HDMI backlight)$(pic $HDMI pictureMode)" 80standard
is "refused value: the mode went back once" "$(calls '"pictureMode":"standard"')" 1

# ---------- a value that cannot be written down is not changed ----------
reset
: > "$KEEP"
echo netflix > "$RUN/last"
IMPETUS_NOW=10000 sh "$CTL" scene on id=winddown launch=@last volmax=12 >/dev/null
wait_for '[ -e "$RUN/scene.id" ]'; settle
is "no record, no change: the volume is untouched" "$(cat "$STUB_TV/volume")" 20
rm -f "$KEEP"
reset
: > "$KEEP"   # a file where the state folder should be
IMPETUS_NOW=1000 sh "$CTL" scene on id=film launch=$HDMI mode=cinema set=backlight:30 >/dev/null
wait_for '[ -e "$RUN/scene.apply" ]'; wait_for '[ ! -e "$RUN/scene.apply" ]'; settle
is "no record, no change: the mode is untouched" "$(pic $HDMI pictureMode)" standard
is "no record, no change: the backlight is untouched" "$(pic $HDMI backlight)" 80
is "no record, no change: the TV was not asked" "$(calls setSystemSettings)" 0
rm -f "$KEEP"

# ---------- restore never writes one input's picture to another ----------
reset
mkdir -p "$KEEP"
printf 'pic|backlight|70|1\n' > "$KEEP/orig.netflix"
printf 'pictureMode=vivid\nbacklight=25\n' > "$STUB_TV/pic.netflix"
: > "$STUB_TV/nolaunch"
out=$(IMPETUS_FRONTWAIT=1 sh "$CTL" restore); code=$?
is "restore: an app that will not open is named" "$out" "error=notrestored netflix"
is "restore: and the exit code says so" "$code" 1
is "restore: nothing was written to what is in front" "$(calls setSystemSettings)" 0
yes "restore: its record stays on disk" test -s "$KEEP/orig.netflix"
rm -f "$STUB_TV/nolaunch"
is "restore: a second try finishes the job" "$(sh "$CTL" restore)" "ok=1"
is "restore: the picture is back" "$(pic netflix backlight)" 70
no "restore: the record is gone" test -e "$KEEP/orig.netflix"

# ---------- the volume survives a restart ----------
reset
echo netflix > "$RUN/last"
IMPETUS_NOW=10000 sh "$CTL" scene on id=winddown launch=@last volmax=12 >/dev/null
wait_for '[ "$(cat "$STUB_TV/volume")" = 12 ]'; settle
is "volume: written down where it survives a restart" "$(cat "$KEEP/vol" 2>/dev/null)" "20 12"
kill "$FAKE" 2>/dev/null; rm -rf "$RUN"
sh "$CTL" start >/dev/null
yes "volume: put back after a restart" wait_for '[ "$(cat "$STUB_TV/volume")" = 20 ]'
yes "volume: and the record is gone" wait_for '[ ! -e "$KEEP/vol" ]'
sh "$CTL" restore >/dev/null
# A verb that runs before the keeper has looked: the record on disk still counts.
reset
mkdir -p "$KEEP"; echo "20 12" > "$KEEP/vol"; echo 12 > "$STUB_TV/volume"
sh "$CTL" scene off >/dev/null
is "volume: a record only on disk is used, not thrown away" "$(cat "$STUB_TV/volume")" 20
no "volume: and is gone once the volume is back" test -e "$KEEP/vol"
# A TV that does not answer at scene end: the record waits for the next turn.
reset
echo netflix > "$RUN/last"
IMPETUS_NOW=10000 sh "$CTL" scene on id=winddown launch=@last volmax=12 >/dev/null
wait_for '[ "$(cat "$STUB_TV/volume")" = 12 ]'; settle
: > "$STUB_TV/novolume"
sh "$CTL" scene off >/dev/null
is "volume: left alone while the TV does not answer" "$(cat "$STUB_TV/volume")" 12
yes "volume: the record waits" test -s "$RUN/vol"
rm -f "$STUB_TV/novolume"
sh "$CTL" tick >/dev/null
is "volume: back on the next turn" "$(cat "$STUB_TV/volume")" 20
no "volume: nothing is left waiting" test -e "$RUN/vol"

# ---------- the sleep timer puts the picture back before the power-off ----------
reset
echo netflix > "$RUN/last"
IMPETUS_NOW=10000 sh "$CTL" scene on id=winddown launch=@last set=backlight:25 sleep=1 >/dev/null
wait_for '[ "$(pic netflix backlight)" = 25 ]'; settle
IMPETUS_NOW=10000 sh "$CTL" tick >/dev/null
tv_front "$US"   # the notice put Impetus in front
IMPETUS_NOW=10061 sh "$CTL" tick >/dev/null
is "sleep: the picture is back before the TV goes off" "$(pic netflix backlight)" 70
a=$(grep -n -F '"backlight":"70"' "$STUB_TV/calls" | head -n 1 | cut -d: -f1)
b=$(grep -n -F 'power/shutDown' "$STUB_TV/calls" | head -n 1 | cut -d: -f1)
yes "sleep: the put-back comes first, then the power-off" test "${a:-9999}" -lt "${b:-0}"
no "sleep: nothing is left waiting" test -e "$RUN/pending.netflix"
no "sleep: nor on disk" test -e "$KEEP/orig.netflix"

# A timer cancelled while a turn waits for the lock: the TV stays on.
reset
IMPETUS_NOW=10000 sh "$CTL" scene on id=winddown launch=@last fallback=$HDMI sleep=1 >/dev/null
wait_for '[ -s "$RUN/sleep.until" ]'; settle
mkdir "$RUN/lock"
IMPETUS_NOW=10061 sh "$CTL" tick >/dev/null &
tp=$!
sleep 0.5; rm -f "$RUN/sleep.until"; rmdir "$RUN/lock"
wait "$tp"
is "sleep: a timer cancelled in the last second gives no power-off" "$(calls tvpower/power/)" 0
is "sleep: and the scene stays on" "$(st scene)" winddown

# A TV that takes no power call: asked 5 turns, then left on.
reset
IMPETUS_NOW=10000 sh "$CTL" scene on id=winddown launch=@last fallback=$HDMI sleep=1 >/dev/null
wait_for '[ -s "$RUN/sleep.until" ]'; settle
: > "$STUB_TV/nopower"
i=0; while [ "$i" -lt 7 ]; do IMPETUS_NOW=10061 sh "$CTL" tick >/dev/null; i=$((i + 1)); done
is "sleep: a refused power-off is asked 5 turns, no more" "$(calls machineOff)" 5
is "sleep: then no standby is waiting" "$(st sleep)" ""

# ---------- the shield: odd hosts files, refusals, one counter ----------
reset
printf '127.0.0.1 localhost\n10.0.0.1 keepme' > "$W/hbc-hosts"   # no newline at the end
sh "$CTL" shield on >/dev/null
is "shield: a last line without a newline stays whole" "$(grep -c '^10.0.0.1 keepme$' "$W/etc-hosts")" 1
is "shield: and the marker gets its own line" "$(grep -c '^# impetus-shield begin$' "$W/etc-hosts")" 1
sh "$CTL" shield off >/dev/null
is "shield: off leaves the two lines" "$(cat "$W/etc-hosts")" "127.0.0.1 localhost
10.0.0.1 keepme"
reset
printf '127.0.0.1 localhost\n# impetus-shield begin\n127.66.66.66 lgads.tv\n::1 lgads.tv\n127.66.66.66 old.example\n10.0.0.1 keepme\n::1 localhost6\n' > "$W/hbc-hosts"
sh "$CTL" shield on >/dev/null
is "shield: a block cut off earlier is replaced, not doubled" "$(grep -c '^# impetus-shield begin' "$W/etc-hosts")" 1
is "shield: its leftover lines are gone" "$(grep -c 'old.example' "$W/etc-hosts")" 0
is "shield: each host is there once" "$(grep -c '^127.66.66.66 lgads.tv$' "$W/etc-hosts")" 1
sh "$CTL" shield off >/dev/null
is "shield: off leaves only the lines that were not ours" "$(cat "$W/etc-hosts")" "127.0.0.1 localhost
10.0.0.1 keepme
::1 localhost6"
reset
sh "$CTL" shield on >/dev/null
wait_for '[ -s "$RUN/shield.count" ]'
read -r _kind cpid1 < "$RUN/shield.count"
sh "$CTL" shield on >/dev/null
read -r _kind cpid2 < "$RUN/shield.count"
yes "shield: on twice stops the first counter" wait_for '! kill -0 "$cpid1" 2>/dev/null'
yes "shield: and leaves one running" kill -0 "$cpid2"
sh "$CTL" shield off >/dev/null
# A TV whose awk fails: the hosts file is left alone rather than cut down.
reset
mkdir -p "$W/bin"; printf '#!/bin/sh\nexit 1\n' > "$W/bin/awk"; chmod 755 "$W/bin/awk"
cp "$W/hbc-hosts" "$W/hosts.before"
is "shield: without a working awk it stays off" "$(PATH="$W/bin:$PATH" sh "$CTL" shield on)" "error=nomount"
yes "shield: and the hosts file is untouched" cmp -s "$W/etc-hosts" "$W/hosts.before"
sh "$CTL" shield on >/dev/null
cp "$W/hbc-hosts" "$W/hosts.on"
is "shield: off without a working awk is reported" "$(PATH="$W/bin:$PATH" sh "$CTL" shield off)" "error=busy"
yes "shield: and the hosts file keeps every line" cmp -s "$W/etc-hosts" "$W/hosts.on"
is "shield: a later off finishes the job" "$(sh "$CTL" shield off)" "ok=1"
yes "shield: the hosts file is as it was" cmp -s "$W/etc-hosts" "$W/hosts.before"
rm -rf "$W/bin"
# A marker that cannot be written must not end the helper with the lock held.
reset
mkdir -p "$KEEP/shield.on"   # a folder where the marker file should be
is "shield: on still answers when its marker cannot be written" "$(sh "$CTL" shield on)" "ok=1"
no "shield: and the lock is free again" held
sh "$CTL" shield off >/dev/null 2>&1
# With its own mount: a mount that fails is not on record, one that will not
# let go keeps the shield on record.
reset
rm -f "$W/etc-hosts"; printf '127.0.0.1 localhost\n' > "$W/etc-hosts"; : > "$W/mountinfo"
: > "$STUB_TV/nomount"
sh "$CTL" shield on >/dev/null
no "shield (own mount): a failed mount is not on record" test -e "$RUN/shield.mode"
is "shield (own mount): so no unmount is tried" "$(grep -c '^umount ' "$STUB_TV/calls")" 0
no "shield (own mount): and it is not remembered" test -e "$KEEP/shield.on"
rm -f "$STUB_TV/nomount"
sh "$CTL" shield on >/dev/null
: > "$STUB_TV/noumount"
out=$(sh "$CTL" shield off); code=$?
is "shield (own mount): a mount that will not let go is reported" "$out exit $code" "error=busy exit 1"
is "shield (own mount): and the shield stays on record" "$(st shield)" on
yes "shield (own mount): across a restart too" test -e "$KEEP/shield.on"
rm -f "$STUB_TV/noumount"
is "shield (own mount): a later off finishes the job" "$(sh "$CTL" shield off)" "ok=1"
is "shield (own mount): the hosts file is as it was" "$(cat "$W/etc-hosts")" "127.0.0.1 localhost"

# ---------- the lock has an owner ----------
reset
owner() { ls -ld "$RUN/lock" 2>/dev/null | sed -n 's/.* -> //p' | cut -d. -f1; }
up() { cut -d. -f1 /proc/uptime; }
secs() { date +%s; }
# hold pid since: a lock in place, as that holder would have made it. The
# link is made aside and moved in, so there is no moment without a lock.
hold() { rm -rf "$RUN/lock.n"; ln -s "$1.$2" "$RUN/lock.n"; mv -f "$RUN/lock.n" "$RUN/lock"; }
# Its holder is running: a verb waits, goes on without it, and leaves it.
hold "$FAKE" "$(up)"
t0=$(secs); out=$(IMPETUS_LOCKWAIT=2 sh "$CTL" scene off); t1=$(secs)
is "lock: a verb that could not get it still answers" "$out" "ok=1"
yes "lock: after waiting for it" test $((t1 - t0)) -ge 1
is "lock: a running holder keeps its lock" "$(owner)" "$FAKE"
# Its holder is gone: taken over at once.
sleep 0 & gone=$!; wait "$gone"
hold "$gone" "$(up)"
t0=$(secs); out=$(sh "$CTL" scene off); t1=$(secs)
is "lock: one whose holder is gone is taken over" "$out" "ok=1"
yes "lock: and at once" test $((t1 - t0)) -le 2
no "lock: and given back afterwards" held
# The way back does not wait for a lock a stopped keeper left either.
hold "$gone" "$(up)"
t0=$(secs); out=$(sh "$CTL" restore); t1=$(secs)
is "lock: the way back takes a gone holder's lock" "$out" "ok=1"
yes "lock: and at once too" test $((t1 - t0)) -le 2
no "lock: and gives it back" held
reset
# Held longer than the limit, holder still running: taken over.
hold "$FAKE" "$(( $(up) - 5 ))"
IMPETUS_LOCKMAX=2 sh "$CTL" scene off >/dev/null
no "lock: one held far too long is taken over" held
# Something without a holder's name in its place: taken over after three tries.
mkdir "$RUN/lock"
t0=$(secs); sh "$CTL" scene off >/dev/null; t1=$(secs)
no "lock: a folder left in its place is taken over" held
yes "lock: after three tries, not at once" test $((t1 - t0)) -ge 2
is "lock: nothing is left of the old ones" "$(ls -d "$RUN"/lock.old.* 2>/dev/null | wc -l | tr -d ' ')" 0
# One or two tries without a name do not count once a holder's name is back.
ln -s nobody "$RUN/lock"
IMPETUS_LOCKWAIT=5 sh "$CTL" sleep cancel >/dev/null &
cp=$!
sleep 1.5; hold "$FAKE" "$(up)"
wait "$cp"
is "lock: a name that was missing for a moment is not a free lock" "$(owner)" "$FAKE"
rm -f "$RUN/lock"

# A call that never answers is given up; the holder that meanwhile lost its
# lock leaves the new holder's lock alone.
echo "30 10" > "$RUN/vol"; echo 10 > "$STUB_TV/volume"
echo getVolume > "$STUB_TV/hang"
t0=$(secs)
IMPETUS_LUNAWAIT=3 sh "$CTL" scene off > "$W/hang.out" &
hp=$!
wait_for '[ -n "$(owner)" ]'
is "lock: its holder is on record while it works" "$(owner)" "$hp"
hold "$FAKE" "$(up)"
wait "$hp"; t1=$(secs)
yes "no answer: the call is given up after its limit" test $((t1 - t0)) -le 8
is "no answer: the verb still answers" "$(cat "$W/hang.out")" "ok=1"
is "no answer: the volume record waits for the next turn" "$(cat "$RUN/vol")" "30 10"
is "lock: a holder that lost it leaves the new one" "$(owner)" "$FAKE"
rm -f "$RUN/lock" "$STUB_TV/hang"
sh "$CTL" tick >/dev/null
is "no answer: the next turn puts the volume back" "$(cat "$STUB_TV/volume")" 30

# A call the TV carries out but answers too late: the record stays, so the
# volume still goes back.
reset
: > "$STUB_TV/latevolume"
IMPETUS_LUNAWAIT=2 sh "$CTL" scene on id=music launch=$HDMI volmax=10 >/dev/null
yes "late answer: the volume was lowered all the same" wait_for '[ "$(cat "$STUB_TV/volume")" = 10 ]'
yes "late answer: the scene's background part ends" wait_for '[ "$(st scene)" = music ] && ! held'
settle
is "late answer: the volume from before is still on record" "$(cat "$RUN/vol" 2>/dev/null)" "20 10"
rm -f "$STUB_TV/latevolume"
sh "$CTL" scene off >/dev/null
is "late answer: and goes back when the scene ends" "$(cat "$STUB_TV/volume")" 20

# A scene's own background part holds the lock under a pid that is running.
reset
echo getVolume > "$STUB_TV/hang"
IMPETUS_LUNAWAIT=3 sh "$CTL" scene on id=music launch=$HDMI volmax=10 >/dev/null
yes "lock: the background part of a scene is on record" wait_for '[ -n "$(owner)" ]'
yes "lock: and counts as running" kill -0 "$(owner)"
rm -f "$STUB_TV/hang"
yes "lock: it gives the lock back when done" wait_for '! held'
settle

# The keeper starting during a verb leaves the verb's lock.
reset
kill "$FAKE" 2>/dev/null; rm -f "$RUN/keeper.pid"
sleep 600 & HOLD=$!
hold "$HOLD" "$(up)"
sh "$CTL" start >/dev/null
yes "lock: a keeper starts" wait_for '[ "$(st keeper)" = 1 ]'
sleep 1
is "lock: a starting keeper leaves a verb's lock" "$(owner)" "$HOLD"
kp=$(cat "$RUN/keeper.pid"); kill "$kp" 2>/dev/null
yes "lock: a stopped keeper ends" wait_for '! kill -0 "$kp" 2>/dev/null'
is "lock: and still leaves it" "$(owner)" "$HOLD"
kill "$HOLD" 2>/dev/null; rm -f "$RUN/lock"

# ---------- the engine room's one answer ----------
reset
e=$(sh "$CTL" engine)
is "engine: four sections in order" "$(echo "$e" | grep '^@' | tr '\n' ' ')" "@vitals @state @talk @log "
is "engine: the temperature" "$(echo "$e" | sed -n 's/^temp=//p')" 47000
is "engine: the log's last line" "$(echo "$e" | tail -n 1 | grep -c 'volume changed 14 -> 12')" 1

# ---------- after a restart: the real keeper puts things back ----------
reset
kill "$FAKE" 2>/dev/null; rm -rf "$RUN"
mkdir -p "$KEEP"
echo 'pic|backlight|80|1' > "$KEEP/orig.$HDMI"; : > "$KEEP/shield.on"
printf 'pictureMode=standard\nbacklight=30\n' > "$STUB_TV/pic.$HDMI"
echo "$HDMI" > "$STUB_TV/front"
is "restart: start answers" "$(sh "$CTL" start target=$HDMI)" "ok=1"
yes "restart: the keeper is running" wait_for '[ "$(st keeper)" = 1 ]'
yes "restart: the interrupted scene's picture is put back" wait_for '[ "$(pic $HDMI backlight)" = 80 ]'
yes "restart: the shield is back on" wait_for '[ "$(st shield)" = on ]'
yes "restart: the keeper notes the app in front" wait_for '[ "$(cat "$RUN/last" 2>/dev/null)" = "$HDMI" ]'
is "restart: the still's target is kept" "$(cat "$RUN/still.target")" "$HDMI"
yes "restart: the keeper keeps a still of the target at once" wait_for '[ -s "$RUN/last.jpg" ] && [ -s "$RUN/last.at" ]'
kpid=$(cat "$RUN/keeper.pid")
sh "$CTL" start >/dev/null
is "restart: a second start keeps the same keeper" "$(cat "$RUN/keeper.pid")" "$kpid"

# ---------- the way back ----------
IMPETUS_NOW=1000 sh "$CTL" scene on id=film launch=$HDMI mode=cinema >/dev/null
wait_for '[ "$(pic $HDMI pictureMode)" = cinema ]'; settle
printf 'pic|backlight|70|1\n' > "$KEEP/orig.netflix"
printf 'pictureMode=vivid\nbacklight=25\n' > "$STUB_TV/pic.netflix"
is "way back: restore answers" "$(sh "$CTL" restore)" "ok=1"
is "way back: the scene's picture is back" "$(pic $HDMI pictureMode)" standard
is "way back: a set that was only on disk is back too" "$(pic netflix backlight)" 70
is "way back: the shield is off" "$(grep -c 'impetus-shield' "$W/etc-hosts")" 0
is "way back: no scene" "$(st scene)" ""
yes "way back: the keeper is stopped" wait_for '! kill -0 "$kpid" 2>/dev/null'
# An old keeper that ends late must not remove a new keeper's record.
sh "$CTL" start >/dev/null
wait_for '[ "$(st keeper)" = 1 ]'
k1=$(cat "$RUN/keeper.pid")
echo 999999 > "$RUN/keeper.pid"
yes "keeper: one that is no longer on record ends by itself" wait_for '! kill -0 "$k1" 2>/dev/null'
is "keeper: and leaves the record of the other alone" "$(cat "$RUN/keeper.pid")" 999999
rm -f "$RUN/keeper.pid"
is "way back: nothing is kept on disk" "$(ls "$KEEP" | wc -l | tr -d ' ')" 0
is "way back: no power call, no reboot" "$(calls tvpower/power/turnOff)$(calls reboot)" 00

# ---------- the boot hook: one watcher, and a brake ----------
reset
HOOK="$HERE/../boot/impetus-home"
export IMPETUS_CTL="$W/no-helper" IMPETUS_PAUSE="$W/pause" IMPETUS_HOOK_PID="$W/hook.pid" IMPETUS_HOOK_WAIT=0
i=0; while [ "$i" -lt 8 ]; do echo '{"appId":"com.webos.app.home","returnValue":true}'; i=$((i + 1)); done > "$STUB_TV/sub.lines"
tv_front com.webos.app.home
sh "$HOOK"
yes "boot hook: a watcher is on record" wait_for '[ -s "$W/hook.pid" ]'
hp=$(cat "$W/hook.pid")
yes "boot hook: stock Home in front opens Impetus" wait_for '[ "$(calls "\"id\":\"$US\"")" -ge 1 ]'
yes "boot hook: Impetus closing over and over ends in a rest" wait_for '[ -s "$W/hook.pid.rest" ]'
is "boot hook: 5 reopenings before the rest, no more" "$(calls "\"id\":\"$US\"")" 5
sh "$HOOK"
is "boot hook: a second run keeps the first watcher" "$(cat "$W/hook.pid")" "$hp"
stop_hooks
# Paused: stock Home is left alone.
reset
: > "$W/pause"; rm -f "$W/hook.pid" "$W/hook.pid.rest" "$W/hook.pid.count"
echo '{"appId":"com.webos.app.home","returnValue":true}' > "$STUB_TV/sub.lines"
sh "$HOOK"
wait_for '[ -s "$W/hook.pid" ]'
# The pid file is written before the watcher looks at the TV. Wait until it
# has subscribed, then until that turn has had time to open Impetus if it would.
wait_for '[ "$(calls getForegroundAppInfo)" -ge 1 ]'
i=0; while [ "$i" -lt 10 ]; do
  [ "$(calls applicationmanager/launch)" = 0 ] || break
  sleep 0.1; i=$((i + 1))
done
is "boot hook: paused, it opens nothing" "$(calls applicationmanager/launch)" 0
stop_hooks
# A wake: the TV shows its last input and stock Home never comes up. The
# hook opens Impetus once when it starts; a wake is one opening more.
export IMPETUS_HOOK_WAKE=0 IMPETUS_HOOK_LOG="$W/tvlog"
wake_run() {   # $1: the states the TV reports, one per line; $2: the log's last power line
  reset
  rm -f "$W/pause" "$W/hook.pid" "$W/hook.pid.rest" "$W/hook.pid.count"
  echo '{"appId":"com.webos.app.hdmi2","returnValue":true}' > "$STUB_TV/sub.lines"
  tv_front com.webos.app.hdmi2
  echo "$1" | while read -r s; do echo "{ \"returnValue\": true, \"state\": \"$s\" }"; done > "$STUB_TV/sub.power"
  echo "2026-11-14T15:29:37.3Z [1652.1] user.info tvpowerd [] tvpowerd NL_POWER_STATE $2" > "$W/tvlog"
  sh "$HOOK"
  wait_for '[ -s "$W/hook.pid" ]'
}
wake_run "Active
Suspend
Active" '{"old":"Suspend","new":"Active","PowerOnReason":"remoteKey"}'
yes "boot hook: a wake by the TV's remote opens Impetus" wait_for '[ "$(calls "\"id\":\"$US\"")" -ge 2 ]'
is "boot hook: once per wake" "$(calls "\"id\":\"$US\"")" 2
stop_hooks
wake_run "Active
Suspend
Active" '{"old":"Suspend","new":"Active","PowerOnReason":"hdmiCec"}'
sleep 1
is "boot hook: a wake by another device leaves it in front" "$(calls applicationmanager/launch)" 1
stop_hooks
wake_run "Active
Screen Off
Active" '{"old":"Screen Off","new":"Active"}'
sleep 1
is "boot hook: the screen coming back on is not a wake" "$(calls applicationmanager/launch)" 1
stop_hooks

# ---------- iceland quakes: the Met Office feed, read only ----------
reset
export IMPETUS_FETCHWAIT=2 IMPETUS_NOW=1794700000
QPAGE="$HERE/fixtures/vedur-quakeinfo-2026-11-15.txt"
{ echo "<html><script>"; cat "$QPAGE"; echo "</script>nothing else</html>"; } > "$STUB_TV/net.page"
out=$(sh "$CTL" iceland quakes)
is "iceland: a good page is fresh" "$(echo "$out" | head -n 1)" "kind=fresh age=0"
is "iceland: only the quakeInfo lines come back" "$(echo "$out" | sed 1d)" "$(cat "$QPAGE")"
is "iceland: the fixed address is fetched" "$(calls 'fetch curl https://en.vedur.is/earthquakes-and-volcanism/earthquakes/')" 1
no "iceland: no lock is left or taken" held
rm -f "$STUB_TV/net.page"
export IMPETUS_NOW=1794700300
out=$(sh "$CTL" iceland quakes)
is "iceland: no network gives the last copy with its age" "$(echo "$out" | head -n 1)" "kind=last age=300"
is "iceland: the last copy is whole" "$(echo "$out" | sed 1d)" "$(cat "$QPAGE")"
echo "<html>We are down for maintenance</html>" > "$STUB_TV/net.page"
is "iceland: a page without the list keeps the last copy" "$(sh "$CTL" iceland quakes | head -n 1)" "kind=last age=300"
rm -f "$STUB_TV/net.page"; touch "$STUB_TV/net.hang"
t0=$(date +%s); out=$(sh "$CTL" iceland quakes | head -n 1); t1=$(date +%s)
is "iceland: a hanging fetch falls back to the last copy" "$out" "kind=last age=300"
yes "iceland: a hanging fetch is given up within its wait" [ $((t1 - t0)) -le 4 ]
rm -f "$STUB_TV/net.hang" "$RUN/iceland/quakes.txt"
is "iceland: nothing kept and no network is none" "$(sh "$CTL" iceland quakes)" "kind=none age=0"
cp "$QPAGE" "$STUB_TV/net.page"
is "iceland: busybox wget works the same" "$(IMPETUS_FETCHER=wget sh "$CTL" iceland quakes | head -n 1)" "kind=fresh age=0"
is "iceland: wget was the one used" "$(calls 'fetch wget ')" 1
rm -f "$STUB_TV/net.page"

# ---------- iceland flights: adsb.lol, read only ----------
FPAGE="$HERE/fixtures/adsb-lol-2026-11-15.json"
export IMPETUS_NOW=1794700000
cp "$FPAGE" "$STUB_TV/net.page"
out=$(sh "$CTL" iceland flights)
is "flights: a good answer is fresh" "$(echo "$out" | head -n 1)" "kind=fresh age=0"
is "flights: the answer comes back whole" "$(echo "$out" | sed 1d)" "$(cat "$FPAGE")"
is "flights: the fixed address is fetched" "$(calls 'fetch curl https://api.adsb.lol/v2/point/64.9/-19/250')" 1
no "flights: no lock is left or taken" held
export IMPETUS_NOW=1794700060
echo '{"error":"rate limited"}' > "$STUB_TV/net.page"
is "flights: an answer without aircraft keeps the last copy" "$(sh "$CTL" iceland flights | head -n 1)" "kind=last age=60"
rm -f "$STUB_TV/net.page"
out=$(sh "$CTL" iceland flights)
is "flights: no network gives the last copy with its age" "$(echo "$out" | head -n 1)" "kind=last age=60"
is "flights: the last copy is whole" "$(echo "$out" | sed 1d)" "$(cat "$FPAGE")"
yes "flights: the quake copy is untouched" [ -s "$RUN/iceland/quakes.txt" ]
rm -f "$RUN/iceland/flights.txt"
is "flights: nothing kept and no network is none" "$(sh "$CTL" iceland flights)" "kind=none age=0"
rm -f "$STUB_TV/net.page"

# ---------- iceland webcam: one road-camera frame, read only ----------
export IMPETUS_NOW=1794700000
{ printf '\377\330'; head -c 3000 /dev/zero; } > "$STUB_TV/net.page"
sh "$CTL" iceland webcam > "$W/cam.out"
is "webcam: a frame is fresh" "$(head -n 1 "$W/cam.out")" "kind=fresh age=0"
is "webcam: the frame's bytes come back whole" "$(sed 1d "$W/cam.out" | wc -c | tr -d ' ')" 3002
is "webcam: the fixed address is fetched" "$(calls 'fetch curl https://www.vegagerdin.is/vgdata/vefmyndavelar/gighaed_1.jpg')" 1
no "webcam: no lock is left or taken" held
export IMPETUS_NOW=1794700090
echo "Not Found" > "$STUB_TV/net.page"
is "webcam: a tiny answer keeps the last frame" "$(sh "$CTL" iceland webcam | head -n 1)" "kind=last age=90"
rm -f "$STUB_TV/net.page"
is "webcam: no network gives the last frame with its age" "$(sh "$CTL" iceland webcam | head -n 1)" "kind=last age=90"
rm -f "$RUN/iceland/cam.jpg"
is "webcam: nothing kept and no network is none" "$(sh "$CTL" iceland webcam)" "kind=none age=0"
refused "an unknown feed" iceland iceland planes
refused "an address from the page" word iceland quakes 'url=http://x;reboot'
unset IMPETUS_FETCHWAIT IMPETUS_NOW


# ---------- the bedtime nudge (#24) ----------
# A fifo stands in for the remote: nothing comes out of it until a test
# writes a byte, as a key press would.
export IMPETUS_INPUT="$W/input"
bed_reset() {
  [ -r "$RUN/bedtime.watch" ] && kill $(cat "$RUN/bedtime.watch") 2>/dev/null
  reset
  rm -f "$W/input"; mkfifo "$W/input"
  tv_front netflix
}
asks() { calls '"notice":"bedtime"'; }
AT=100000
reset
refused "a bedtime hour that is not a number" at bedtime set at=x
refused "a bedtime without an hour" at bedtime set step=5
refused "a dimming step of 0" step bedtime set at=$AT step=0
refused "a floor above 100" floor bedtime set at=$AT floor=101
refused "an unknown bedtime word" word bedtime set at=$AT bogus=1
refused "an unknown answer" answer bedtime answer maybe
refused "an unknown bedtime verb" bedtime bedtime soon

bed_reset
is "bedtime: set answers at once" "$(sh "$CTL" bedtime set at=$AT)" "ok=1"
is "bedtime: state names the hour" "$(st bedtime)" "$AT"
IMPETUS_NOW=$((AT - 10)) sh "$CTL" tick >/dev/null
is "bedtime: before the hour, no card" "$(asks)" 0
IMPETUS_NOW=$AT sh "$CTL" tick >/dev/null
is "bedtime: at the hour the card is opened" "$(asks)" 1
is "bedtime: state says the card is asked" "$(st bedask)" "$AT"
is "bedtime: the next hour is a day on" "$(st bedtime)" "$((AT + 86400))"
sh "$CTL" bedtime set at=$AT >/dev/null
is "bedtime: the page sending tonight's hour again does not ask again" "$(st bedtime)" "$((AT + 86400))"
IMPETUS_NOW=$((AT + 3)) sh "$CTL" tick >/dev/null
is "bedtime: asked once" "$(asks)" 1
is "bedtime: NOT TONIGHT names the app that was on" "$(sh "$CTL" bedtime answer later | head -n 1)" "prev=netflix"
tv_front "$US"
IMPETUS_NOW=$((AT + 61)) sh "$CTL" tick >/dev/null
is "bedtime: answered, nothing dims" "$(st dim)" ""
is "bedtime: answered, no picture change" "$(calls setSystemSettings)" 0

# Left alone: what was on comes back and steps down, never below the floor.
bed_reset
sh "$CTL" bedtime set at=$AT step=20 every=15 floor=25 >/dev/null
IMPETUS_NOW=$AT sh "$CTL" tick >/dev/null
tv_front "$US"
IMPETUS_NOW=$((AT + 61)) sh "$CTL" tick >/dev/null
is "bedtime: left alone, the app that was on is brought back" "$(cat "$STUB_TV/front")" netflix
is "bedtime: and it is dimming" "$(st dim)" netflix
is "bedtime: the card is no longer asked" "$(st bedask)" ""
tv_front netflix
IMPETUS_NOW=$((AT + 64)) sh "$CTL" tick >/dev/null
is "bedtime: first step down" "$(pic netflix backlight)" 50
is "bedtime: the backlight from before is kept where a restart finds it" "$(grep -c '^pic|backlight|70|' "$KEEP/orig.netflix")" 1
IMPETUS_NOW=$((AT + 300)) sh "$CTL" tick >/dev/null
is "bedtime: no step before 15 minutes" "$(pic netflix backlight)" 50
IMPETUS_NOW=$((AT + 64 + 900)) sh "$CTL" tick >/dev/null
is "bedtime: the next step after 15 minutes" "$(pic netflix backlight)" 30
IMPETUS_NOW=$((AT + 64 + 1800)) sh "$CTL" tick >/dev/null
is "bedtime: never below the floor" "$(pic netflix backlight)" 25
printf 'x' > "$W/input"
wait_for '[ -e "$RUN/bedtime.key" ]'
IMPETUS_NOW=$((AT + 64 + 1810)) sh "$CTL" tick >/dev/null
is "bedtime: a key brings the picture back" "$(pic netflix backlight)" 70
is "bedtime: and ends the dimming" "$(st dim)" ""
is "bedtime: nothing is left on disk" "$(ls "$KEEP" | wc -l | tr -d ' ')" 0
c=$(calls setSystemSettings)
IMPETUS_NOW=$((AT + 64 + 2800)) sh "$CTL" tick >/dev/null
is "bedtime: no step after the key" "$(calls setSystemSettings)" "$c"

# Another app in front ends it too; the backlight waits for its own app.
bed_reset
sh "$CTL" bedtime set at=$AT >/dev/null
IMPETUS_NOW=$AT sh "$CTL" tick >/dev/null
tv_front "$US"
IMPETUS_NOW=$((AT + 61)) sh "$CTL" tick >/dev/null
tv_front netflix
IMPETUS_NOW=$((AT + 62)) sh "$CTL" tick >/dev/null
is "bedtime: default step of 10" "$(pic netflix backlight)" 60
tv_front "$HDMI"
IMPETUS_NOW=$((AT + 100)) sh "$CTL" tick >/dev/null
is "bedtime: another app in front ends the dimming" "$(st dim)" ""
is "bedtime: its picture is untouched" "$(pic $HDMI backlight)" 80
tv_front netflix
IMPETUS_NOW=$((AT + 110)) sh "$CTL" tick >/dev/null
is "bedtime: the dimmed app gets its backlight back when it is in front" "$(pic netflix backlight)" 70

# The card left, but someone went elsewhere: up, so nothing dims.
bed_reset
sh "$CTL" bedtime set at=$AT >/dev/null
IMPETUS_NOW=$AT sh "$CTL" tick >/dev/null
tv_front "$HDMI"
IMPETUS_NOW=$((AT + 61)) sh "$CTL" tick >/dev/null
is "bedtime: card left for another app, nothing dims" "$(st dim)$(calls setSystemSettings)" "0"

# No card while a scene or a sleep timer runs, or long after the hour.
bed_reset
sh "$CTL" bedtime set at=$AT >/dev/null
echo winddown > "$RUN/scene.id"
IMPETUS_NOW=$AT sh "$CTL" tick >/dev/null
is "bedtime: no card while a scene is on" "$(asks)" 0
rm -f "$RUN/scene.id"
echo $((AT + 86400 + 5000)) > "$RUN/sleep.until"
IMPETUS_NOW=$((AT + 86400)) sh "$CTL" tick >/dev/null
is "bedtime: no card while the sleep timer runs" "$(asks)" 0
rm -f "$RUN/sleep.until"
IMPETUS_NOW=$((AT + 2 * 86400 + 4 * 3600)) sh "$CTL" tick >/dev/null
is "bedtime: no card four hours after the hour" "$(asks)" 0
is "bedtime: the hour still moves on to the next day" "$(st bedtime)" "$((AT + 3 * 86400))"
echo getPowerState > "$STUB_TV/hang"
IMPETUS_LUNAWAIT=1 IMPETUS_NOW=$((AT + 3 * 86400)) sh "$CTL" tick >/dev/null
is "bedtime: no card when the TV gives no power state" "$(asks)" 0
rm -f "$STUB_TV/hang"

# off, wake and the way back.
bed_reset
sh "$CTL" bedtime set at=$AT >/dev/null
IMPETUS_NOW=$AT sh "$CTL" tick >/dev/null
tv_front "$US"
IMPETUS_NOW=$((AT + 61)) sh "$CTL" tick >/dev/null
tv_front netflix
IMPETUS_NOW=$((AT + 62)) sh "$CTL" tick >/dev/null
is "bedtime: wake answers" "$(sh "$CTL" bedtime wake)" "ok=1"
is "bedtime: wake puts the backlight back" "$(pic netflix backlight)" 70
IMPETUS_NOW=$AT sh "$CTL" tick >/dev/null
IMPETUS_NOW=$((AT + 86400)) sh "$CTL" tick >/dev/null
tv_front "$US"
IMPETUS_NOW=$((AT + 86461)) sh "$CTL" tick >/dev/null
tv_front netflix
IMPETUS_NOW=$((AT + 86462)) sh "$CTL" tick >/dev/null
is "bedtime: dimming again the next night" "$(pic netflix backlight)" 60
sh "$CTL" restore >/dev/null
is "way back: a dimmed backlight is put back" "$(pic netflix backlight)" 70
is "way back: no bedtime is left" "$(ls "$RUN" | grep -c '^bedtime')" 0
bed_reset
sh "$CTL" bedtime set at=$AT >/dev/null
is "bedtime: off answers" "$(sh "$CTL" bedtime off)" "ok=1"
IMPETUS_NOW=$AT sh "$CTL" tick >/dev/null
is "bedtime: off, no card" "$(asks)" 0
unset IMPETUS_INPUT
# ---------- the phone remote (issue #21) ----------
# tests/stubs/httpd stands in for busybox httpd; the CGI door is run by hand
# the way httpd runs it: POST, CONTENT_LENGTH, the body on stdin.
reset
api() { # body lines...
  ap_b=$(printf '%s\n' "$@")
  printf '%s\n' "$ap_b" | REQUEST_METHOD=POST CONTENT_LENGTH=$((${#ap_b} + 1)) sh "$RUN/www/cgi-bin/api" | tr -d '\r' | sed '1,/^$/d'
}
kv() { echo "$1" | sed -n "s/^$2=//p" | head -n 1; }
is "phone: state says off when a server is here" "$(st phone)" off
is "phone: probe output has no phone line" "$(sh "$CTL" probe | grep -c '^phone')" 0
is "phone: start answers on the first port" "$(sh "$CTL" phone start | tr '\n' ' ')" "ok=1 port=8090 "
is "phone: state says on" "$(st phone)" on
is "phone: state names the port" "$(st phoneport)" 8090
is "phone: httpd serves the www copy with its conf" "$(cat "$STUB_TV/httpd.args")" "-f -p 8090 -h $RUN/www -c $RUN/phone-httpd.conf"
yes "phone: the www copy has the page" test -s "$RUN/www/index.html"
yes "phone: the www copy has logic.js and the font" test -s "$RUN/www/logic.js" -a -s "$RUN/www/fonts/Saira-Variable.woff2"
yes "phone: the CGI door is executable" test -x "$RUN/www/cgi-bin/api"
no "phone: the www copy holds no state" test -e "$RUN/www/state"
is "phone: httpd allows the home network only" "$(tail -n 2 "$RUN/phone-httpd.conf" | head -n 1)" "D:*"
yes "phone: the wish is kept for a restart" test -e "$KEEP/phone.on"
sp=$(cut -d' ' -f1 "$RUN/phone.server")
sh "$CTL" phone start >/dev/null
is "phone: a second start keeps the same server" "$(cut -d' ' -f1 "$RUN/phone.server")" "$sp"

is "phone cgi: GET is refused" "$(REQUEST_METHOD=GET sh "$RUN/www/cgi-bin/api" | tr -d '\r' | sed '1,/^$/d')" "error=method"
is "phone cgi: a body over 4096 bytes is refused" "$(REQUEST_METHOD=POST CONTENT_LENGTH=5000 sh "$RUN/www/cgi-bin/api" </dev/null | tr -d '\r' | sed '1,/^$/d')" "error=body"
is "phone cgi: shell text is refused" "$(api op=hello 't=$(reboot)')" "error=word"
is "phone cgi: an unknown key is refused" "$(api op=hello x=1)" "error=word"
is "phone cgi: an unknown op is refused" "$(api op=restore)" "error=op"
is "phone cgi: no token, not paired" "$(api op=hello)" "paired=0"
is "phone cgi: a made-up token, not paired" "$(api op=state t=0123456789abcdef0123456789abcdef)" "paired=0"
is "phone cgi: no token, no action" "$(api op=do w=scene w=off)" "paired=0"

: > "$STUB_TV/calls"
out=$(IMPETUS_NOW=1000 api op=pair)
is "pair: answers with the code's life" "$(echo "$out" | tr '\n' ' ')" "ok=1 life=120 "
code=$(cut -d' ' -f1 "$RUN/phone.code")
yes "pair: the code is six digits" sh -c "echo '$code' | grep -qx '[0-9][0-9][0-9][0-9][0-9][0-9]'"
is "pair: the code is shown on the TV" "$(grep -c "createToast.*Phone pairing code: ${code%???} ${code#???}" "$STUB_TV/calls")" 1
IMPETUS_NOW=1002 api op=pair >/dev/null
is "pair: asked again at once, no second toast" "$(calls createToast)" 1
IMPETUS_NOW=1010 api op=pair >/dev/null
is "pair: asked again later, the same code again" "$(cut -d' ' -f1 "$RUN/phone.code") $(calls createToast)" "$code 2"
wrong=$(echo "$code" | awk '{ printf "%06d", ($1 + 1) % 1000000 }')
is "confirm: a wrong code, four tries left" "$(IMPETUS_NOW=1020 api op=confirm code=$wrong | tr '\n' ' ')" "error=code left=4 "
is "confirm: letters are not a code" "$(IMPETUS_NOW=1020 api op=confirm code=12a45b)" "error=code"
out=$(IMPETUS_NOW=1030 api op=confirm code=$code n=iPhone)
tok=$(kv "$out" token); pid=$(kv "$out" id)
yes "confirm: a 32-hex token" sh -c "echo '$tok' | grep -qx '[0-9a-f]\{32\}'"
yes "confirm: a 6-hex id" sh -c "echo '$pid' | grep -qx '[0-9a-f]\{6\}'"
no "confirm: the code is used up" test -e "$RUN/phone.code"
is "confirm: the phones file is the owner's only" "$(ls -l "$KEEP/phones" | cut -c1-10)" "-rw-------"
is "confirm: the phone is listed with its name" "$(sh "$CTL" phone list)" "phone=$pid iPhone 1030"
is "confirm: paired toast" "$(calls 'Phone paired: iPhone')" 1
is "confirm: the same code twice does not pair again" "$(IMPETUS_NOW=1031 api op=confirm code=$code)" "error=expired"
IMPETUS_NOW=2000 api op=pair >/dev/null
is "confirm: an old code has expired" "$(IMPETUS_NOW=2200 api op=confirm code="$(cut -d' ' -f1 "$RUN/phone.code" 2>/dev/null || echo 000000)")" "error=expired"
IMPETUS_NOW=3000 api op=pair >/dev/null
c3=$(cut -d' ' -f1 "$RUN/phone.code"); w3=$(echo "$c3" | awk '{ printf "%06d", ($1 + 1) % 1000000 }')
for i in 1 2 3 4; do IMPETUS_NOW=3001 api op=confirm code=$w3 >/dev/null; done
is "confirm: the fifth wrong code drops the code" "$(IMPETUS_NOW=3001 api op=confirm code=$w3)" "error=expired"
is "confirm: and the right one is no good after it" "$(IMPETUS_NOW=3002 api op=confirm code=$c3)" "error=expired"
is "confirm: a name is cut to its safe letters" "$(IMPETUS_NOW=4000 api op=pair >/dev/null; IMPETUS_NOW=4001 api op=confirm code="$(cut -d' ' -f1 "$RUN/phone.code")" n=My.Phone:Pro >/dev/null; sh "$CTL" phone list | tail -n 1 | cut -d' ' -f2)" "MyPhonePro"

h=$(api op=hello t=$tok)
is "hello: paired, with the phone's id" "$(echo "$h" | head -n 2 | tr '\n' ' ')" "paired=1 id=$pid "
is "hello: caps and state sections" "$(echo "$h" | grep '^@' | tr '\n' ' ')" "@caps @state "
is "hello: the state says the phone server is on" "$(echo "$h" | sed -n 's/^phone=//p')" on
is "state: through the CGI door" "$(api op=state t=$tok | sed -n 's/^shield=//p')" off
is "apps: the TV's app list" "$(api op=apps t=$tok | grep -c returnValue)" 1
for v in "restore" "keeper" "phone stop" "phone revoke id=$pid" "start" "sleep cancel" "engine" "tick"; do
  # shellcheck disable=SC2086
  set -- $v; ws=; for x in "$@"; do ws="$ws w=$x"; done
  # shellcheck disable=SC2086
  is "do: a phone may not send '$v'" "$(api op=do t=$tok $ws)" "error=verb"
done
yes "do: the server still runs after the refusals" test -e "$RUN/phone.server"
: > "$STUB_TV/calls"
is "do: shield on" "$(api op=do t=$tok w=shield w=on)" "ok=1"
is "do: the shield is on" "$(st shield)" on
is "do: shield off" "$(api op=do t=$tok w=shield w=off)" "ok=1"
is "do: a word with shell text is refused before the helper" "$(api op=do t=$tok w=open 'w=id=x;reboot')" "error=word"
is "open: an app" "$(api op=do t=$tok w=open w=id=netflix)" "ok=1"
is "open: the launch call" "$(grep -c 'applicationmanager/launch {"id":"netflix"}' "$STUB_TV/calls")" 1
pj=$(printf '{"contentTarget":"x1"}' | base64 | tr -d '\n')
is "open: with deep-link params" "$(api op=do t=$tok w=open w=id=netflix w=params=$pj)" "ok=1"
is "open: the params reach the launch" "$(grep -c 'launch {"id":"netflix","params":{"contentTarget":"x1"}}' "$STUB_TV/calls")" 1
pb=$(printf 'not json' | base64 | tr -d '\n')
api op=do t=$tok w=open w=id=netflix w=params=$pb >/dev/null
is "open: params that are not an object are dropped" "$(tail -n 1 "$STUB_TV/calls")" 'luna://com.webos.service.applicationmanager/launch {"id":"netflix"}'
is "open: no id" "$(sh "$CTL" open)" "error=id"
: > "$STUB_TV/nolaunch"
is "open: the TV refuses" "$(api op=do t=$tok w=open w=id=netflix)" "error=refused"
rm -f "$STUB_TV/nolaunch"
: > "$STUB_TV/calls"
is "standby: answers" "$(api op=do t=$tok w=standby)" "ok=1"
is "standby: one power-off call" "$(calls 'power/turnOff {')" 1
: > "$STUB_TV/nopower"
is "standby: the TV refuses" "$(sh "$CTL" standby)" "error=refused"
rm -f "$STUB_TV/nopower"

eng=$(sh "$CTL" engine)
is "engine: the paired phones ride in the state part" "$(echo "$eng" | sed -n '/^@state/,/^@talk/p' | grep -c '^paired=')" 2
is "revoke: a bad id" "$(sh "$CTL" phone revoke id=xyz)" "error=id"
is "revoke: an unknown id" "$(sh "$CTL" phone revoke id=000000)" "error=unknown"
is "revoke: forgets the phone" "$(sh "$CTL" phone revoke id=$pid)" "ok=1"
is "revoke: its token no longer works" "$(api op=hello t=$tok)" "paired=0"
is "revoke: the other phone stays" "$(sh "$CTL" phone list | wc -l | tr -d ' ')" 1

# Eight phones at most.
i=0; while [ "$i" -lt 7 ]; do echo "a0000$i 0000000000000000000000000000000$i P$i 1" >> "$KEEP/phones"; i=$((i + 1)); done
is "pair: eight phones, no more" "$(api op=pair)" "error=full"

# The keeper brings the server back; restore and stop end it.
kill "$(cut -d' ' -f1 "$RUN/phone.server")" 2>/dev/null; sleep 0.2
IMPETUS_NOW=5000 sh "$CTL" tick >/dev/null
is "keeper: the server is back after it died" "$(st phone)" on
kill "$(cut -d' ' -f1 "$RUN/phone.server")" 2>/dev/null; sleep 0.2
IMPETUS_NOW=5010 sh "$CTL" tick >/dev/null
is "keeper: tries again once a minute at most" "$(st phone)" off
IMPETUS_NOW=5061 sh "$CTL" tick >/dev/null
is "keeper: and a minute later it is back" "$(st phone)" on
is "phone stop: answers" "$(sh "$CTL" phone stop)" "ok=1"
is "phone stop: off" "$(st phone)" off
no "phone stop: the wish is dropped" test -e "$KEEP/phone.on"
no "phone stop: the www copy is gone" test -e "$RUN/www"
yes "phone stop: paired phones stay" test -s "$KEEP/phones"
IMPETUS_NOW=6000 sh "$CTL" tick >/dev/null
is "phone stop: the keeper leaves it off" "$(st phone)" off
echo 8090 > "$STUB_TV/httpd.busy"
is "phone: a taken port, the next one" "$(sh "$CTL" phone start | tr '\n' ' ')" "ok=1 port=8091 "
sp=$(cut -d' ' -f1 "$RUN/phone.server")
sh "$CTL" restore >/dev/null
no "restore: the phone server ends" kill -0 "$sp" 2>/dev/null
no "restore: and is not wanted back" test -e "$KEEP/phone.on"
printf '8090\n8091\n8092\n8093\n' > "$STUB_TV/httpd.busy"
is "phone: every port taken" "$(sh "$CTL" phone start)" "error=noport"
is "phone: an unknown phone word" "$(sh "$CTL" phone maybe)" "error=phone"
is "phone helper: an unknown mode" "$(sh "$HERE/../app/bin/impetus-phone" bogus)" "error=mode"

# ---------- the overhead room (issue #23) ----------
# tests/stubs/curl is the network: it serves net.page for any URL. The
# fixtures are real answers cut down: CelesTrak's elements (the ISS, the
# Starlink launches of 2026 and four of 2019 that are no trains) and adsb.lol.
reset
FIX="$HERE/fixtures"
export IMPETUS_FETCHER=curl
sky() { sh "$CTL" sky "$@"; }
is "sky place: none set" "$(sky place | tr '\n' ' ')" "ok=1 place=none "
is "sky place set: answers" "$(sky place set lat=64.1466 lon=-21.9426)" "ok=1"
is "sky place: read back" "$(sky place | tr '\n' ' ')" "ok=1 lat=64.1466 lon=-21.9426 "
is "sky place: the owner's only" "$(ls -l "$KEEP/place" | cut -c1-10)" "-rw-------"
for v in "lat=91 lon=0" "lat=-90.5 lon=0" "lat=64.1 lon=181" "lat=64.123456 lon=1" "lat=064.1 lon=1" \
         "lat=6.4.1 lon=1" "lat=. lon=1" "lat=64. lon=1" "lat=1e2 lon=0" "lat=64.1" "lat=64 lon=1 x=2"; do
  # shellcheck disable=SC2086
  out=$(sky place set $v)
  case "$out" in error=*) ok "sky place set: refused '$v'" ;; *) bad "sky place set: refused '$v' (got '$out')" ;; esac
done
refused "sky: shell text in a place" word sky place set 'lat=64;reboot' lon=1
is "sky place: a refusal keeps the good one" "$(sky place | sed -n 's/^lat=//p')" "64.1466"
is "sky place: a mangled file reads as none" "$(echo 'lat=$(reboot)' > "$KEEP/place"; sky place | tr '\n' ' ')" "ok=1 place=none "
is "sky place clear: answers" "$(sky place clear)" "ok=1"
no "sky place clear: the file is gone" test -e "$KEEP/place"
is "sky: an unknown sky mode" "$(sky bogus)" "error=sky"
is "sky: an unknown place word" "$(sky place maybe)" "error=place"
is "sky: no TV service was asked" "$(grep -c -v '^fetch ' "$STUB_TV/calls")" 0

# Orbits: answered at once from the copy, fetched in the background.
cp "$FIX/celestrak-2026-11-15.tle" "$STUB_TV/net.page"
o=$(sky orbits)
is "orbits: nothing kept yet, both sections none" "$(echo "$o" | tr '\n' ' ')" "@iss kind=none age=0 @trains kind=none age=0 "
yes "orbits: the background fetch lands" wait_for '[ -s "$RUN/sky/iss.tle" ] && [ -s "$RUN/sky/trains.tle" ] && [ ! -e "$RUN/sky/orbits.pid" ]'
o=$(sky orbits)
is "orbits: now both fresh" "$(echo "$o" | grep -c '^kind=fresh age=')" 2
is "orbits: the ISS alone in its section" "$(echo "$o" | sed -n '/^@iss/,/^@trains/p' | grep '^[12] ' | cut -c1-7 | tr '\n' ' ')" "1 25544 2 25544 "
is "orbits: its name kept" "$(echo "$o" | sed -n '3p' | sed 's/ *$//')" "ISS (ZARYA)"
tr_sec=$(echo "$o" | sed -n '/^@trains/,$p')
is "orbits: the trains are the 8 newest launches" "$(echo "$tr_sec" | grep '^1 ' | cut -c10-14 | sort -u | wc -l | tr -d ' ')" 8
is "orbits: an old launch is no train" "$(echo "$tr_sec" | grep -c '^1 .\{8\}19074')" 0
is "orbits: every train line 1 has its line 2" "$(echo "$tr_sec" | grep -c '^1 ')" "$(echo "$tr_sec" | grep -c '^2 ')"
is "orbits: two fetches, ISS and Starlink, from CelesTrak" "$(grep -c '^fetch curl https://celestrak.org/NORAD/elements/gp.php?' "$STUB_TV/calls")" 2
sky orbits >/dev/null; sleep 0.5
is "orbits: a fresh copy is not fetched again" "$(calls 'fetch curl')" 2
no "orbits: no lock is taken" held
later=$(( $(date +%s) + 21601 ))
rm -f "$STUB_TV/net.page"
o=$(IMPETUS_NOW=$later sky orbits)
is "orbits: an old copy is answered as last" "$(echo "$o" | grep -c '^kind=last')" 2
yes "orbits: a failed fetch is written down" wait_for '[ -e "$RUN/sky/orbits.fail" ] && [ ! -e "$RUN/sky/orbits.pid" ]'
yes "orbits: and the old copy is kept" test -s "$RUN/sky/iss.tle"
c=$(calls 'fetch curl')
IMPETUS_NOW=$((later + 600)) sky orbits >/dev/null; sleep 0.5
is "orbits: no new try for half an hour after a failure" "$(calls 'fetch curl')" "$c"
awk '{ printf "%s%c%c", $0, 13, 10 }' "$FIX/celestrak-2026-11-15.tle" > "$STUB_TV/net.page"
IMPETUS_NOW=$((later + 1801)) sky orbits >/dev/null
yes "orbits: tried again after it" wait_for '[ ! -e "$RUN/sky/orbits.fail" ] && [ ! -e "$RUN/sky/orbits.pid" ]'
is "orbits: CRLF lines are kept as plain lines" "$(cat "$RUN/sky/iss.tle" "$RUN/sky/trains.tle" | tr -d -c '\r' | wc -c | tr -d ' ')" 0
echo '<html>Maintenance</html>' > "$STUB_TV/net.page"
rm -f "$RUN/sky/iss.tle.at"
IMPETUS_NOW=$((later + 1802)) sky orbits >/dev/null
yes "orbits: a page that is no elements is not kept" wait_for '[ -e "$RUN/sky/orbits.fail" ] && [ ! -e "$RUN/sky/orbits.pid" ]'
is "orbits: the copy before it stays" "$(grep -c '^1 25544' "$RUN/sky/iss.tle")" 1
: > "$STUB_TV/net.hang"
rm -f "$RUN/sky/orbits.fail"
t0=$(date +%s)
IMPETUS_ORBITWAIT=2 sh "$CTL" sky orbits >/dev/null
t1=$(date +%s)
yes "orbits: a hung network never holds up the answer" [ $((t1 - t0)) -le 1 ]
yes "orbits: the hung fetch is given up" wait_for '[ ! -e "$RUN/sky/orbits.pid" ]'
rm -f "$STUB_TV/net.hang"

# Planes: the rounded point only, a short copy, never a lock.
cp "$FIX/adsb-lol-sky.json" "$STUB_TV/net.page"
: > "$STUB_TV/calls"
is "planes: two decimals are refused" "$(sky planes at=64.15,-21.9)" "error=at"
is "planes: two decimals in the longitude too" "$(sky planes at=64.1,-21.94)" "error=at"
is "planes: no point" "$(sky planes)" "error=at"
is "planes: a point without its comma" "$(sky planes at=64.1)" "error=at"
is "planes: a point off the earth" "$(sky planes at=95.0,1.0)" "error=at"
is "planes: an unknown word" "$(sky planes at=64.1,-21.9 x=1)" "error=word"
is "planes: nothing fetched for a refusal" "$(calls 'fetch')" 0
p=$(IMPETUS_NOW=5000 sky planes at=64.1,-21.9)
is "planes: fresh" "$(echo "$p" | head -n 1)" "kind=fresh age=0"
is "planes: the body is adsb.lol's" "$(echo "$p" | grep -c '"ACA7054')" 1
is "planes: asked about the rounded point, 54 nm" "$(calls 'fetch curl https://api.adsb.lol/v2/point/64.1/-21.9/54')" 1
IMPETUS_NOW=5010 sky planes at=64.1,-21.9 >/dev/null
is "planes: asked again within 20 s, the copy" "$(calls 'fetch')" 1
rm -f "$STUB_TV/net.page"
p=$(IMPETUS_NOW=5070 sky planes at=64.1,-21.9)
is "planes: network gone, the last copy" "$(echo "$p" | head -n 1)" "kind=last age=70"
is "planes: another point has no copy" "$(IMPETUS_NOW=5080 sky planes at=64.2,-21.9)" "kind=none age=0"
echo '{"msg":"rate limited"}' > "$STUB_TV/net.page"
is "planes: an answer without aircraft is not kept" "$(IMPETUS_NOW=5200 sky planes at=64.0,-22.0)" "kind=none age=0"
: > "$STUB_TV/net.hang"
t0=$(date +%s)
IMPETUS_FETCHWAIT=1 sh "$CTL" sky planes at=64.0,-22.0 >/dev/null
t1=$(date +%s)
yes "planes: a hung network is given up in seconds" [ $((t1 - t0)) -le 3 ]
rm -f "$STUB_TV/net.hang"
no "planes: no lock is taken" held

# The phone may set and read the home position, nothing else of the sky.
mkdir -p "$KEEP"
echo "a1b2c3 0123456789abcdef0123456789abcdef Test 1000" > "$KEEP/phones"
papi() {
  ap_b=$(printf '%s\n' "$@")
  printf '%s\n' "$ap_b" | REQUEST_METHOD=POST CONTENT_LENGTH=$((${#ap_b} + 1)) sh "$HERE/../app/bin/impetus-phone" cgi | tr -d '\r' | sed '1,/^$/d'
}
T=t=0123456789abcdef0123456789abcdef
is "phone: may set the home position" "$(papi op=do $T w=sky w=place w=set w=lat=64.1466 w=lon=-21.9426)" "ok=1"
is "phone: may read it back" "$(papi op=do $T w=sky w=place | tr '\n' ' ')" "ok=1 lat=64.1466 lon=-21.9426 "
is "phone: may clear it" "$(papi op=do $T w=sky w=place w=clear)" "ok=1"
is "phone: may not ask for the orbits" "$(papi op=do $T w=sky w=orbits)" "error=verb"
is "phone: may not ask for planes" "$(papi op=do $T w=sky w=planes w=at=64.1,-21.9)" "error=verb"
is "phone: a bad position is refused by the helper" "$(papi op=do $T w=sky w=place w=set w=lat=99 w=lon=1)" "error=lat"
sh "$CTL" phone start >/dev/null
yes "phone: the www copy has sky-logic.js" test -s "$RUN/www/sky-logic.js"
sh "$CTL" phone stop >/dev/null

# The shield must never block a feed of the overhead room.
is "shield: no feed host is in its list" "$(grep -c -i -E 'celestrak|adsb' "$HERE/../app/shield/hosts.txt")" 0
unset IMPETUS_FETCHER

# ---------- #22: MUSIC with the piece instead of a dark screen ----------
reset
refused "the piece after 601 s" piece scene on id=music piece=601
refused "the piece with a leading zero" piece scene on id=music piece=020
reset
IMPETUS_NOW=40000 sh "$CTL" scene on id=music launch=spotify-beehive piece=20 screenoff=20 >/dev/null
wait_for '[ -s "$RUN/piece.at" ]'
wait_for '[ "$(cat "$STUB_TV/front")" = spotify-beehive ]'; settle
is "piece: Spotify is opened" "$(cat "$STUB_TV/front")" spotify-beehive
is "piece: the hour is set" "$(st piece)" 40020
is "piece: it takes the place of the dark screen" "$(st screenoff)" ""
is "piece: no screen-off toast" "$(calls 'Screen off in')" 0
tv_front spotify-beehive
IMPETUS_NOW=40010 sh "$CTL" tick >/dev/null
is "piece: nothing opens before its hour" "$(calls '"show":"music"')" 0
IMPETUS_NOW=40021 sh "$CTL" tick >/dev/null
is "piece: Impetus opens with the piece" "$(calls "{\"id\":\"$US\",\"params\":{\"show\":\"music\",\"at\":40021}}")" 1
is "piece: the screen is never turned off" "$(calls turnOffScreen)" 0
is "piece: once" "$(st piece)" ""
is "piece: the scene stays on" "$(st scene)" music
IMPETUS_NOW=40030 sh "$CTL" tick >/dev/null
is "piece: not opened again" "$(calls '"show":"music"')" 1
reset
IMPETUS_NOW=40000 sh "$CTL" scene on id=music launch=spotify-beehive piece=20 >/dev/null
wait_for '[ -s "$RUN/piece.at" ]'
wait_for '[ "$(cat "$STUB_TV/front")" = spotify-beehive ]'; settle
tv_front netflix
IMPETUS_NOW=40021 sh "$CTL" tick >/dev/null
is "piece: not over another app in front" "$(calls '"show":"music"')" 0
reset
IMPETUS_NOW=40000 sh "$CTL" scene on id=music launch=spotify-beehive piece=20 >/dev/null
wait_for '[ -s "$RUN/piece.at" ]'; settle
sh "$CTL" scene off >/dev/null
no "piece: scene off drops its hour" test -e "$RUN/piece.at"

# ---------- #22: the Spotify sign-in file ----------
reset
is "spotify: no sign-in" "$(sh "$CTL" spotify get)" "linked=0"
refused "spotify: an unknown sub-verb" spotify spotify show
refused "spotify: shell text in a token" word spotify set client=abc 'refresh=a;b'
refused "spotify: no client" client spotify set refresh=abc
refused "spotify: no refresh token" refresh spotify set client=abc
refused "spotify: an unknown word" word spotify set client=abc refresh=def extra=1
is "spotify: set" "$(IMPETUS_NOW=50000 sh "$CTL" spotify set client=c0ffee12 refresh=AQB-x_y.z1)" "ok=1"
is "spotify: get" "$(sh "$CTL" spotify get | tr '\n' ' ')" "linked=1 client=c0ffee12 refresh=AQB-x_y.z1 "
is "spotify: the file format" "$(tr '\n' ' ' < "$KEEP/spotify")" "v=1 client=c0ffee12 refresh=AQB-x_y.z1 saved=50000 "
is "spotify: only root reads it" "$(ls -l "$KEEP/spotify" | cut -c1-10)" "-rw-------"
out=$(sh "$CTL" spotify set client=c0ffee12 refresh=NEWNEW was=OLDOLD)
is "spotify: a token turn after a new sign-in is refused" "$out" "error=changed"
is "spotify: and the new sign-in stays" "$(sh "$CTL" spotify get | sed -n 's/^refresh=//p')" "AQB-x_y.z1"
is "spotify: a token turn on the kept token" "$(sh "$CTL" spotify set client=c0ffee12 refresh=NEWNEW was=AQB-x_y.z1)" "ok=1"
is "spotify: the turned token is kept" "$(sh "$CTL" spotify get | sed -n 's/^refresh=//p')" "NEWNEW"
no "spotify: no lock left" held
printf 'v=1\nclient=c0ffee12\nrefresh=bad token\n' > "$KEEP/spotify"
is "spotify: a damaged file is no sign-in" "$(sh "$CTL" spotify get)" "linked=0"
sh "$CTL" spotify set client=c0ffee12 refresh=AQB >/dev/null
sh "$CTL" restore >/dev/null
yes "spotify: restore keeps the sign-in" test -s "$KEEP/spotify"
is "spotify: forget" "$({ sh "$CTL" spotify forget; sh "$CTL" spotify get; } | tr '\n' ' ')" "ok=1 linked=0 "
no "spotify: forget leaves no file" test -e "$KEEP/spotify"
yes "spotify: the shipped shield blocks no Spotify host" sh -c "! grep -qiE 'spotify|scdn' '$HERE/../app/shield/hosts.txt'"

# ---------- the morning room (issue #25) ----------
# Local time is UTC here. MON is Monday 2026-11-16 07:30. A wrapper in front
# of the stub answers getPowerState from $STUB_TV/power.state when it is there.
export TZ=UTC
MON=1794814200
DAY=86400
mkdir -p "$W/mstubs"
cat > "$W/mstubs/luna-send" <<EOF
#!/bin/sh
case " \$* " in *" -i "*) ;; *tvpower/power/getPowerState*)
  if [ -r "\$STUB_TV/power.state" ]; then
    echo "luna://com.webos.service.tvpower/power/getPowerState {}" >> "\$STUB_TV/calls"
    echo "{\"returnValue\":true,\"state\":\"\$(cat "\$STUB_TV/power.state")\"}"; exit 0
  fi ;;
esac
exec "$HERE/stubs/luna-send" "\$@"
EOF
chmod +x "$W/mstubs/luna-send"
PATH="$W/mstubs:$PATH"
mtick() { IMPETUS_NOW=$1 sh "$CTL" tick >/dev/null; }
mviews() { grep -c '"notice":"morning"' "$STUB_TV/calls"; }

reset
refused "morning: no time" at morning set days=12345
refused "morning: a three-digit time" at morning set at=730
refused "morning: 24:00" at morning set at=2400
refused "morning: minute 60" at morning set at=0760
refused "morning: day 8" days morning set at=0730 days=8
refused "morning: no days" days morning set at=0730 days=
refused "morning: eight days" days morning set at=0730 days=12345671
refused "morning: a station with a leading zero" station morning set at=0730 station=01
refused "morning: a station of eight digits" station morning set at=0730 station=12345678
refused "morning: an unknown word" word morning set at=0730 bogus=1
refused "morning: shell text" word morning set 'at=$(reboot)'
refused "morning: an unknown morning word" morning morning maybe
no "morning: nothing kept after refusals" test -e "$KEEP/morning"
is "morning: set answers" "$(sh "$CTL" morning set at=0730 station=1)" "ok=1"
is "morning: state has the time" "$(st morningat)" 0730
is "morning: days default to Monday to Friday" "$(st morningdays)" 12345
is "morning: state has the station" "$(st station)" 1
sh "$CTL" morning set at=0730 days=12345 >/dev/null
is "morning: a station left out keeps the one before" "$(st station)" 1

: > "$STUB_TV/calls"
mtick $((MON - 60))
is "morning: not before the time" "$(mviews)" 0
mtick $MON
is "morning: at the time with Impetus in front, the view" "$(mviews)" 1
is "morning: the view is opened in Impetus" "$(grep -c "applicationmanager/launch {\"id\":\"$US\",\"params\":{\"notice\":\"morning\",\"at\":$MON}}" "$STUB_TV/calls")" 1
is "morning: the ask is in the state" "$(st morningask)" "$MON"
is "morning: the day is marked done" "$(sed -n 's/^done=//p' "$KEEP/morning")" 20261116
mtick $((MON + 30))
is "morning: not twice the same day" "$(mviews)" 1
rm -rf "$RUN"/morning*; mkdir -p "$RUN"; echo "$FAKE" > "$RUN/keeper.pid"; echo "$US" > "$RUN/front"
mtick $((MON + 60))
is "morning: not twice after a restart either" "$(mviews)" 1
is "morning seen: answers" "$(sh "$CTL" morning seen)" "ok=1"
is "morning seen: the ask is forgotten" "$(st morningask)" ""

mtick $((MON + 5 * DAY))
is "morning: Saturday is not a set day" "$(mviews)" 1

# Tuesday: the TV sits in Screen Off at the time.
echo "Screen Off" > "$STUB_TV/power.state"
mtick $((MON + DAY))
is "morning: Screen Off, the screen is asked on" "$(calls 'power/turnOnScreen')" 1
is "morning: Screen Off, no view yet" "$(mviews)" 1
mtick $((MON + DAY + 10))
is "morning: the screen is asked once a day" "$(calls 'power/turnOnScreen')" 1
echo "Active" > "$STUB_TV/power.state"
mtick $((MON + DAY + 20))
is "morning: on again with Impetus in front, the view" "$(mviews)" 2
echo "Suspend" > "$STUB_TV/power.state"
mtick $((MON + 2 * DAY))
is "morning: suspended, no screen call and no view" "$(calls 'power/turnOnScreen') $(mviews)" "1 2"

# Wednesday, cont.: turned on later, another app in front for 15 s.
echo "Active" > "$STUB_TV/power.state"
tv_front netflix
mtick $((MON + 2 * DAY + 600))
mtick $((MON + 2 * DAY + 610))
no "morning: another app in front, not yet given up" grep -q '^done=20261118' "$KEEP/morning"
mtick $((MON + 2 * DAY + 616))
yes "morning: another app in front for 15 s, the day is given up" grep -q '^done=20261118' "$KEEP/morning"
tv_front "$US"
mtick $((MON + 2 * DAY + 620))
is "morning: and Home later that morning shows nothing" "$(mviews)" 2

# Thursday: first on more than three hours after the time.
mtick $((MON + 3 * DAY + 181 * 60))
is "morning: past the window, no view" "$(mviews)" 2
yes "morning: past the window, the day is done" grep -q '^done=20261119' "$KEEP/morning"

# Friday: stock Home in front counts as Home.
tv_front com.webos.app.home
mtick $((MON + 4 * DAY + 5))
is "morning: stock Home in front, the view" "$(mviews)" 3

# Sunday set as a day: a scene on (the MUSIC piece keeps Impetus in front).
sh "$CTL" morning set at=0730 days=7 >/dev/null
tv_front "$US"
echo music > "$RUN/scene.id"
mtick $((MON + 6 * DAY))
mtick $((MON + 6 * DAY + 16))
is "morning: a scene on with Impetus in front, no view" "$(mviews)" 3
yes "morning: a scene on, the day is given up" grep -q '^done=20261122' "$KEEP/morning"
rm -f "$RUN/scene.id"

# A time with an 8 in it is not read as octal.
sh "$CTL" morning set at=0805 days=1 >/dev/null
tv_front "$US"
mtick $((MON + 7 * DAY + 34 * 60))
is "morning: 08:04 is before 08:05" "$(mviews)" 3
mtick $((MON + 7 * DAY + 35 * 60))
is "morning: 08:05 is the time" "$(mviews)" 4
is "morning off: answers" "$(sh "$CTL" morning off)" "ok=1"
no "morning off: the settings are gone" test -e "$KEEP/morning"
mtick $((MON + 8 * DAY))
is "morning off: no view" "$(mviews)" 4
rm -f "$STUB_TV/power.state"

# The weather: the Met Office forecast for the set station.
VPAGE="$HERE/fixtures/vedur-forecast-2026-11-15.xml"
is "weather: no station is none" "$(IMPETUS_NOW=$MON sh "$CTL" morning weather)" "kind=none age=0"
is "weather: no fetch without a station" "$(calls 'fetch ')" 0
sh "$CTL" morning set at=0730 station=1 >/dev/null
cp "$VPAGE" "$STUB_TV/net.page"
out=$(IMPETUS_NOW=$MON sh "$CTL" morning weather)
is "weather: a good page is fresh" "$(echo "$out" | head -n 1)" "kind=fresh age=0"
is "weather: the page comes back whole" "$(echo "$out" | sed 1d)" "$(cat "$VPAGE")"
is "weather: the fixed address with the station" "$(calls 'fetch curl https://xmlweather.vedur.is/?op_w=xml&type=forec&lang=en&view=xml&ids=1')" 1
no "weather: no lock is left or taken" held
rm -f "$STUB_TV/net.page"
is "weather: no network gives the last copy with its age" "$(IMPETUS_NOW=$((MON + 300)) sh "$CTL" morning weather | head -n 1)" "kind=last age=300"
printf '<?xml version="1.0"?>\n<forecasts></forecasts>\n' > "$STUB_TV/net.page"
is "weather: an empty answer keeps the last copy" "$(IMPETUS_NOW=$((MON + 300)) sh "$CTL" morning weather | head -n 1)" "kind=last age=300"
cp "$VPAGE" "$STUB_TV/net.page"
sh "$CTL" morning set at=0730 station=2 >/dev/null
is "weather: another station's page is not this one's" "$(IMPETUS_NOW=$((MON + 400)) sh "$CTL" morning weather)" "kind=none age=0"
rm -f "$STUB_TV/net.page"
is "weather: and the old station's copy is dropped" "$(IMPETUS_NOW=$((MON + 400)) sh "$CTL" morning weather)" "kind=none age=0"

# The phone page sets the time; it cannot fetch the weather.
sh "$CTL" morning off >/dev/null
sh "$CTL" phone start >/dev/null
IMPETUS_NOW=1000 api op=pair >/dev/null
code=$(cut -d' ' -f1 "$RUN/phone.code")
tok=$(kv "$(IMPETUS_NOW=1010 api op=confirm code=$code n=Phone)" token)
is "phone: morning set" "$(api op=do t=$tok w=morning w=set w=at=0645 w=days=12345 w=station=1)" "ok=1"
is "phone: the time reached the TV" "$(st morningat)" 0645
is "phone: the state shows it" "$(api op=state t=$tok | sed -n 's/^morningat=//p')" 0645
is "phone: a bad time is refused" "$(api op=do t=$tok w=morning w=set w=at=2560)" "error=at"
is "phone: the weather fetch is not a phone verb" "$(api op=do t=$tok w=morning w=weather)" "error=verb"
is "phone: the living sky fetch is not a phone verb" "$(api op=do t=$tok w=living w=sky)" "error=verb"
is "phone: morning seen is not a phone verb" "$(api op=do t=$tok w=morning w=seen)" "error=verb"
is "phone: morning off" "$(api op=do t=$tok w=morning w=off)" "ok=1"
is "phone: off reached the TV" "$(st morningat)" ""
sh "$CTL" phone stop >/dev/null

is "shield: no Met Office name is in the list" "$(grep -c -i 'vedur' "$HERE/../app/shield/hosts.txt")" 0
is "shield: no NOAA name is in the list" "$(grep -c -i 'swpc.noaa.gov' "$HERE/../app/shield/hosts.txt")" 0

# ---------- living sky (#9): aurora, K index, cloud cover ----------
reset
export IMPETUS_FETCHWAIT=2 IMPETUS_NOW=1798761600
cp "$HERE/fixtures/vedur-aurora-2027-01-01.xml" "$STUB_TV/net.aurora"
cp "$HERE/fixtures/noaa-kp-2027-01-01.json" "$STUB_TV/net.kp"
cp "$HERE/fixtures/vedur-cloud-2027-01-01.xml" "$STUB_TV/net.cloud"
out=$(sh "$CTL" living sky)
is "living: aurora is fresh" "$(echo "$out" | sed -n '/^@aurora$/,/^@kp$/p' | sed -n '2p')" "kind=fresh age=0"
is "living: kp is fresh" "$(echo "$out" | sed -n '/^@kp$/,/^@cloud$/p' | sed -n '2p')" "kind=fresh age=0"
is "living: cloud is fresh" "$(echo "$out" | sed -n '/^@cloud$/,$p' | sed -n '2p')" "kind=fresh age=0"
yes "living: the aurora body is the fixture" grep -q 'activity_forecast>3' "$RUN/living/aurora.xml"
is "living: the three fixed addresses are fetched" "$(calls 'fetch curl https://xmlweather.vedur.is/aurora?op=xml&lang=en&type=index')" 1
is "living: NOAA K index is fetched" "$(calls 'fetch curl https://services.swpc.noaa.gov/products/noaa-planetary-k-index.json')" 1
is "living: Reykjavik cloud cover is fetched" "$(calls 'fetch curl https://xmlweather.vedur.is/?op_w=xml&type=forec&lang=en&view=xml&ids=1&params=N;W;T')" 1
no "living: no lock is left or taken" held
: > "$STUB_TV/calls"
export IMPETUS_NOW=1798761600
out=$(IMPETUS_NOW=$((1798761600 + 600)) sh "$CTL" living sky)
is "living: within the hour, aurora stays fresh from the copy" "$(echo "$out" | sed -n '/^@aurora$/,/^@kp$/p' | sed -n '2p')" "kind=fresh age=600"
is "living: within the hour, nothing is fetched again" "$(calls 'fetch ')" 0
rm -f "$STUB_TV/net.aurora" "$STUB_TV/net.kp" "$STUB_TV/net.cloud" "$STUB_TV/net.page"
export IMPETUS_NOW=$((1798761600 + 3700))
out=$(sh "$CTL" living sky)
is "living: after the hour, no network gives the last aurora" "$(echo "$out" | sed -n '/^@aurora$/,/^@kp$/p' | sed -n '2p')" "kind=last age=3700"
is "living: after the hour, no network gives the last cloud" "$(echo "$out" | sed -n '/^@cloud$/,$p' | sed -n '2p')" "kind=last age=3700"
rm -rf "$RUN/living"
is "living: nothing kept and no network is none" "$(sh "$CTL" living sky | grep -c 'kind=none age=0')" 3
refused "living without sky" living living
refused "an unknown living word" living living moon

echo "$n checks, $failed failed"
[ "$failed" = 0 ]
