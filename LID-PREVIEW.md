# Caffeine Lid Preview

Based on the Caffeine 1.4.3 source revision (96dabf1).
The local build uses a separate bundle ID and replaces the installed app by choice.
Upstream auto-updates are intentionally disabled.

Right-click the cup icon and enable **Keep awake with lid closed**, then activate Caffeine.
macOS requests administrator approval once to install a small sleep-only launchd helper.
Thereafter Caffeine opens or closes a local socket lease; no password is required.
Normal behavior is unchanged when the preference is off.

Lid-closed mode works on AC and battery above 10%; the helper monitors the
override so power transitions do not silently clear it. Deactivation, timeout,
session switching or app termination closes the lease. The helper restores
normal sleep when it has no lease, or at low or unknown battery charge.
A root-owned marker permits recovery on launchd restart after a helper crash.
The helper accepts only connections from the installing user's UID and no
commands or data; the app verifies its peer is root. No sudoers rule is installed.

**Preview:** Physical lid-close and one-time installation tests are required
before depending on this unattended. Never place an awake Mac in a bag.
Do not run multiple tools that change the system sleep override.

## Tests

`python3 tests/test_lid_helper.py` builds a test variant of the native helper
using fake power commands, an ordinary local Unix socket and a temporary
marker. It verifies leases, the battery cutoff, recovery after simulated
power transitions, helper crash recovery and refusal to claim an existing override.

## Build

`helper/build-local.sh` builds and ad-hoc signs the local app and helper.
The app should be installed at /Applications/Caffeine.app.
The helper and launchd configuration are installed only after administrator approval.

## Removal

Turn off the lid mode and quit Caffeine first. An administrator can then
unload and remove only this helper:
```
sudo launchctl bootout system/com.grantjenks.caffeine-lid-preview
sudo rm /Library/LaunchDaemons/com.grantjenks.caffeine-lid-preview.plist
sudo rm /Library/PrivilegedHelperTools/com.grantjenks.caffeine-lid-preview
```
Verify sleep is restored; if necessary use `sudo pmset -a disablesleep 0`.
