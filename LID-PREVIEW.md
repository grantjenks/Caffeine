# Caffeine Lid Preview

Based on the exact upstream source revision for Caffeine 1.4.3 (96dabf1).
The local build has its own bundle ID and replaces the installed app by choice. Upstream
auto-updates are intentionally disabled. Right-click the cup icon and enable
"Keep awake with lid closed (AC only)"; activate Caffeine. macOS will ask
for administrator authorization. Normal Caffeine behavior is unchanged when
this preference is off. Disconnecting AC power restores normal lid sleep.
Deactivation, timeout, session switching or app termination ends the lease;
a separate watchdog restores sleep within approximately two seconds.

**Preview, not fully qualified for unattended use.** Test with lid open
before closing the lid. If the privileged watchdog itself is forcibly killed,
the power override could remain set; restore it in Terminal using
`sudo pmset -a disablesleep 0`.
Never place a running Mac in a bag. The app deliberately does not override
normal battery sleep. Do not enable multiple sleep-override tools at once.

## Tests

`python3 tests/test_lid_watchdog.py` exercises AC, battery, reconnect, lease
termination and existing override behavior against a fake pmset only.
Physical lid closure and admin authorization require a user-assisted live test.

## Build

```
xcodebuild -project src/Caffeine.xcodeproj -scheme Caffeine -configuration Release \
  -derivedDataPath /tmp/caffeine-lid-build CODE_SIGN_IDENTITY=- \
  CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= CODE_SIGN_ENTITLEMENTS= \
  ONLY_ACTIVE_ARCH=YES ARCHS=arm64 build
```
