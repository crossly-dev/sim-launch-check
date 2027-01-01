#!/usr/bin/env bash
# Runs one TV app on a simulator / emulator, signs it in, walks its screens with the remote, takes screenshots.
#   run.sh <tvos|androidtv> <seller|buyer>
# Needs: APP (tvOS: the .app folder) or APK (Android TV: the .apk); EMAIL + PASSWORD of the review account for the
# sign-in (without them it stops at the code screen). Writes shots/NN-name.png and shots/dumps/NN-name.txt.
# Prints no secret: the sign-in code is masked, the account never leaves approve.mjs.
set -uo pipefail
PLATFORM="$1"
case "$PLATFORM" in tvos) P=tvos ;; androidtv) P=android ;; *) echo "tvos or androidtv"; exit 64 ;; esac
VARIANT="$2"
HERE="$(cd "$(dirname "$0")" && pwd)"
SHOTS="${SHOTS:-$PWD/shots}"
mkdir -p "$SHOTS/dumps"
case "$VARIANT" in
  seller) BUNDLE=net.crossly.tv ;;
  buyer) BUNDLE=net.crossly.shop.tv ;;
  *) echo "seller or buyer"; exit 64 ;;
esac
N=0
LAST=""
LASTDUMP=""
RT=/private/tmp/tvremote
REMOTE_OK=0

# ---------------------------------------------------------------- Android TV
android_press() {
  local k
  case "$1" in
    up) k=DPAD_UP ;; down) k=DPAD_DOWN ;; left) k=DPAD_LEFT ;; right) k=DPAD_RIGHT ;;
    select) k=DPAD_CENTER ;; back) k=BACK ;; home) k=HOME ;; *) echo "unknown key $1"; return 1 ;;
  esac
  adb shell input keyevent "KEYCODE_$k" </dev/null
}
android_shot() { adb exec-out screencap -p > "$1" </dev/null; }
android_dump() {
  if adb shell uiautomator dump /sdcard/ui.xml </dev/null >/dev/null 2>&1; then
    adb exec-out cat /sdcard/ui.xml > "$1" </dev/null
  else
    echo "no dump" > "$1"
  fi
}
android_running() { adb shell pidof "$BUNDLE" </dev/null >/dev/null; }
android_setup() {
  adb install -r "$APK" </dev/null
  adb shell wm size </dev/null
  adb shell wm density </dev/null
  android_press home
  sleep 8
  snap launcher
  # The launcher's Apps view, where a sideloaded app shows its banner.
  adb shell am start -a android.intent.action.ALL_APPS </dev/null >/dev/null 2>&1 || true
  sleep 5
  snap launcher-apps
  android_press home
  sleep 3
  adb logcat -c </dev/null
  adb shell monkey -p "$BUNDLE" -c android.intent.category.LEANBACK_LAUNCHER 1 </dev/null
  sleep 45
}
android_logs() {
  adb logcat -d > "$SHOTS/logcat.txt" </dev/null
  echo "--- crashes"
  grep -n -A14 "FATAL EXCEPTION" "$SHOTS/logcat.txt" | head -80 || true
  echo "--- JS errors"
  grep "ReactNativeJS" "$SHOTS/logcat.txt" | grep -i -E "error|undefined is not|cannot|warn" | cut -c1-400 | tail -40 || true
}

# ---------------------------------------------------------------- tvOS
remote() {
  [ "$REMOTE_OK" = 1 ] || return 1
  rm -f "$RT/ack"
  printf '%s\n' "$*" > "$RT/cmd.tmp" && mv "$RT/cmd.tmp" "$RT/cmd"
  local i
  for i in $(seq 1 300); do
    if [ -f "$RT/ack" ]; then rm -f "$RT/ack"; return 0; fi
    sleep 0.2
  done
  echo "THE REMOTE DID NOT ANSWER: $1"
  return 1
}
# Without the XCUITest remote: arrow keys typed into the Simulator window (needs the window and Accessibility).
tvos_key_fallback() {
  local code
  case "$1" in
    up) code=126 ;; down) code=125 ;; left) code=123 ;; right) code=124 ;; select) code=36 ;; back | menu) code=53 ;;
    *) return 1 ;;
  esac
  osascript -e 'tell application "Simulator" to activate' -e "tell application \"System Events\" to key code $code" >/dev/null 2>&1
}
tvos_press() {
  local key="$1"
  [ "$key" = back ] && key=menu
  if [ "$REMOTE_OK" = 1 ]; then remote "$key"; else tvos_key_fallback "$key"; fi
}
tvos_shot() { xcrun simctl io "$TV" screenshot "$1" >/dev/null 2>&1; }
# Reading the screen's text asks XCTest for a snapshot of an app that is never idle (React Native keeps a display
# link running); TVOS_DUMPS=0 turns it off (it is still tried once at the very end).
tvos_dump() {
  if [ "${TVOS_DUMPS:-1}" = 1 ]; then remote "dump $1" >/dev/null 2>&1 || echo "no dump" > "$1"; else echo "no dump" > "$1"; fi
}
tvos_running() {
  local list
  list=$(xcrun simctl spawn "$TV" launchctl list 2>/dev/null)
  grep -q "$BUNDLE" <<< "$list"
}
tvos_start_remote() {
  local dd="${RUNNER_TEMP:-/tmp}/remote-dd" gen="${RUNNER_TEMP:-/tmp}"
  rm -rf "$RT"; mkdir -p "$RT"
  curl -fsSL -o "$gen/xcodegen.zip" https://github.com/yonaskolb/XcodeGen/releases/download/2.44.1/xcodegen.zip || return 1
  unzip -q -o "$gen/xcodegen.zip" -d "$gen" || return 1
  (cd "$HERE/remote" && "$gen/xcodegen/bin/xcodegen" generate) || return 1
  if ! xcodebuild build-for-testing -project "$HERE/remote/Remote.xcodeproj" -scheme Remote \
    -destination "platform=tvOS Simulator,id=$TV" -derivedDataPath "$dd" > "$SHOTS/remote-build.log" 2>&1; then
    echo "THE REMOTE DID NOT BUILD"
    grep -E "error:|\*\* " "$SHOTS/remote-build.log" | head -30
    return 1
  fi
  nohup xcodebuild test-without-building -project "$HERE/remote/Remote.xcodeproj" -scheme Remote \
    -destination "platform=tvOS Simulator,id=$TV" -derivedDataPath "$dd" > "$SHOTS/remote-test.log" 2>&1 &
  local i
  for i in $(seq 1 120); do
    [ -f "$RT/ready" ] && break
    sleep 2
  done
  if [ ! -f "$RT/ready" ]; then
    echo "THE REMOTE DID NOT START"
    tail -30 "$SHOTS/remote-test.log"
    return 1
  fi
  REMOTE_OK=1
  echo "remote ready"
}
tvos_setup() {
  local xcode tv_runtime tv_type
  xcode=$(ls -d /Applications/Xcode_*.app | grep -v -i -E "beta|rc" | sort -V | tail -1)
  sudo xcode-select -s "$xcode/Contents/Developer"
  xcodebuild -version
  pick_runtime() {
    xcrun simctl list runtimes -j | jq -r '[.runtimes[] | select(.isAvailable and (.name | startswith("tvOS")))] | sort_by(.version | split(".") | map(tonumber? // 0)) | last | .identifier // empty'
  }
  tv_runtime=$(pick_runtime)
  if [ -z "$tv_runtime" ]; then
    echo "no tvOS runtime is installed: downloading the platform"
    xcodebuild -downloadPlatform tvOS 2>&1 | tail -5
    tv_runtime=$(pick_runtime)
  fi
  xcrun simctl list runtimes | grep -i tvos || true
  tv_type=$(xcrun simctl list devicetypes -j | jq -r '[.devicetypes[] | select(.name | startswith("Apple TV 4K"))] as $k | ([$k[] | select(.name | contains("1080p"))] | last | .identifier) // ($k | last | .identifier) // empty')
  [ -n "$tv_type" ] || tv_type=$(xcrun simctl list devicetypes -j | jq -r '[.devicetypes[] | select(.name | startswith("Apple TV"))] | last | .identifier // empty')
  echo "runtime $tv_runtime device $tv_type"
  if [ -z "$tv_runtime" ] || [ -z "$tv_type" ]; then echo "NO tvOS SIMULATOR AVAILABLE"; exit 1; fi
  TV=$(xcrun simctl create ci-tv "$tv_type" "$tv_runtime")
  export TV
  xcrun simctl boot "$TV"
  xcrun simctl bootstatus "$TV" -b | tail -2
  xcrun simctl install "$TV" "$APP"
  sleep 5
  snap home-screen
  # The remote first: its runner app comes to the front when it starts, and the TV app must be in front of it.
  tvos_start_remote || echo "CONTINUING WITHOUT THE XCUITest REMOTE (keys go through the Simulator window, if that works)"
  if [ "$REMOTE_OK" = 1 ]; then remote "app $BUNDLE"; else open -a Simulator --args -CurrentDeviceUDID "$TV" || true; fi
  xcrun simctl launch "$TV" "$BUNDLE"
  sleep 30
}
tvos_logs() {
  local proc
  proc=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP/Info.plist")
  xcrun simctl spawn "$TV" log show --last 40m --style compact --predicate "process == \"$proc\"" > "$SHOTS/app-log.txt" 2>/dev/null || true
  echo "--- errors in the app's log"
  grep -i -E "fatal|exception|unhandled|Error:|undefined is not" "$SHOTS/app-log.txt" | cut -c1-400 | tail -40 || true
  mkdir -p "$SHOTS/crash"
  cp ~/Library/Logs/DiagnosticReports/*Crossly* "$SHOTS/crash/" 2>/dev/null || true
  if [ "$REMOTE_OK" = 1 ]; then
    if remote "dump $SHOTS/dumps/final.txt"; then echo "final dump: $(wc -l < "$SHOTS/dumps/final.txt") lines"; else echo "final dump: the remote did not answer"; fi
    remote quit || true
  fi
}

# ---------------------------------------------------------------- both
press() { "${P}_press" "$@"; }
running() { "${P}_running"; }
snap() {
  N=$((N + 1))
  local name
  name=$(printf '%02d-%s' "$N" "$1")
  LAST="$SHOTS/$name.png"
  LASTDUMP="$SHOTS/dumps/$name.txt"
  "${P}_shot" "$LAST"
  "${P}_dump" "$LASTDUMP"
  echo "shot $name"
}
# A tour is a file of lines "<key> [name]": press the key, and with a name, wait and take a screenshot.
# Keys: up down left right select back; "shot <name>" takes one without a key; "wait <seconds>".
tour() {
  local key label
  echo "=== tour $(basename "$1")"
  while read -r key label <&3; do
    case "$key" in
      '' | \#*) continue ;;
      shot) snap "$label"; continue ;;
      wait) sleep "$label"; continue ;;
    esac
    press "$key" || echo "key $key failed"
    sleep 2
    if [ -n "$label" ]; then
      sleep 3
      snap "$label"
    fi
  done 3< "$1"
}
sign_in() {
  local code
  snap link
  code=$(cd "$HERE" && node readcode.mjs "$LAST" 2> "$SHOTS/readcode.txt") || code=""
  if [ -n "$code" ]; then
    echo "the code was read from the QR code on screen"
  else
    cat "$SHOTS/readcode.txt"
    code=$(grep -o 'Code [A-Z0-9][A-Z0-9 -]*' "$LASTDUMP" | head -1 | sed 's/^Code //; s/ //g')
    [ -n "$code" ] && echo "the code was read from the screen's text (the QR code did not decode)"
  fi
  if [ -z "$code" ]; then
    echo "SIGN-IN: NO CODE ON SCREEN"
    return 1
  fi
  echo "::add-mask::$code"
  if [ -z "${EMAIL:-}" ] || [ -z "${PASSWORD:-}" ]; then
    echo "SIGN-IN: no review account in this run, stopping at the code screen"
    return 1
  fi
  if ! (cd "$HERE" && node approve.mjs "$code"); then
    echo "SIGN-IN: THE APPROVAL DID NOT GO THROUGH"
    return 1
  fi
  # The TV asks every 5 seconds.
  sleep 15
  snap after-approval
  if (cd "$HERE" && node readcode.mjs "$LAST" >/dev/null 2>&1); then
    echo "SIGN-IN: APPROVED, BUT THE TV STILL SHOWS A CODE"
    return 1
  fi
  echo "SIGN-IN: COMPLETED"
}

(cd "$HERE" && node imgprobe.mjs) || echo "photo probe failed"
"${P}_setup"
snap launch
if running; then echo "APP RUNNING"; else echo "APP NOT RUNNING AFTER LAUNCH"; "${P}_logs"; exit 1; fi

[ -f "$HERE/tours/$VARIANT-signed-out.txt" ] && tour "$HERE/tours/$VARIANT-signed-out.txt"
if [ "${SIGNIN:-true}" = true ] && sign_in; then
  tour "$HERE/tours/$VARIANT-signed-in.txt"
else
  echo "NO SIGNED-IN TOUR"
fi
if running; then echo "APP RUNNING AT END"; else echo "APP NOT RUNNING AT END"; fi
"${P}_logs"
ls "$SHOTS"
