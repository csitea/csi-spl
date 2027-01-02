# Box sleep policy: awake on AC; never sleep (section 3)

Issue SPL-2269. Owner HUM-10, poll 40d40bd0, answer A (msg 4a5233ef): "Keep it
awake while plugged in (agents keep running; lid close still sleeps)".

## 1. What the action sets

`cd csi-spl-orc && ./run -a do_box_sleep_policy`
(`csi-spl-orc/src/bash/run/box-sleep-policy.func.sh`, test
`csi-spl-orc/src/bash/tests/box-sleep-policy.tst.sh`)

| layer | setting | effect |
|---|---|---|
| systemd-logind drop-in `/etc/systemd/logind.conf.d/50-csi-spl-sleep-policy.conf` | `IdleAction=ignore`, `HandleLidSwitch=suspend`, `HandleLidSwitchExternalPower=suspend` | logind never idle-suspends; closing the lid suspends on battery and on AC alike |
| GNOME gsd-power, for the user who runs the action (the desktop user) | `sleep-inactive-ac-type 'nothing'` | no idle suspend on AC; the battery keys are not touched |

- `DRY_RUN=1` (the default) prints the drop-in and the commands. `DRY_RUN=0`
  writes them. A second run changes nothing.
- logind reads the drop-in on `systemctl reload systemd-logind` (SIGHUP). The
  action never restarts logind, because a restart can end the graphical session.
  A logind that cannot reload (`systemctl show systemd-logind -p CanReload` =
  `no`, systemd < 254, e.g. Debian 12) is not reloaded: the action prints a
  NOTE, goes on to the GNOME layer, and logind reads the drop-in on the next
  boot (SPL-7953). Both actions ask the same check,
  `spl_logind_can_reload` (`csi-spl-orc/lib/bash/funcs/spl-logind-can-reload.func.sh`).
- `SLEEP_POLICY_CMD=show` reads back logind's live properties, the drop-in,
  the gsettings keys, AC online, the battery and UPower's `CriticalPowerAction`.
- GNOME 48's default for a user who never changed the key is
  `sleep-inactive-ac-type 'suspend'` after 900 s. So run the action as the
  desktop user, since gsettings is per user.

## 2. What put the main box to sleep on 2026-10-16 (measured, n=1)

The sleep from 19:54Z to 20:01Z was **not** an idle suspend. It was UPower's
critical-battery action:

- `journalctl -b 0`: `19:54:21Z systemd-logind: The system will hybrid sleep now!`.
  That boot logged no lid event.
- `/etc/UPower/UPower.conf`: `CriticalPowerAction=HybridSleep`,
  `PercentageAction=2.0`.
- `/var/lib/upower/history-charge-*.dat` for BAT0: 79 % charging at 18:29Z,
  then discharging at about 33 W (`history-rate`) to 4 % at 19:52Z. The box
  slept at the action level and woke at 20:01Z, charging from 0 %.
- Idle suspend on AC was already off at the time: the desktop user's
  `sleep-inactive-ac-type` was `'nothing'`, and logind's `IdleAction` was
  `ignore`.
- The same drain came back that evening: 39 % at 20:56Z, 13 % at 21:27Z. AC
  `online=1` and the USB-C source reported 20 V / 5 A. Under the box's load the
  battery still drained in phases.

So the policy above pins the owner's choice, but it would not have prevented
that sleep. A battery that drains while plugged in reaches the critical action
whatever the idle settings are. The fix for that is on the power side: the
charger, the cable or dock, or the load. The action leaves the UPower critical
action alone, because without it the box powers off hard at 0 %. `show` prints
the critical action and the battery state, so a read-back makes the risk visible.

## 3. Never sleep: `do_box_no_sleep` (SPL-7849)

Owner HUM-10 (topic 50e26cfe, msg c138e52d): turn sleep off on the box, which
has no cable to move it to. It supersedes the "lid close still sleeps" choice
of section 1 on the boxes it runs on.

`cd csi-spl-utl && ./run -a do_box_no_sleep`
(`csi-spl-utl/src/bash/run/box-no-sleep.func.sh`, test
`csi-spl-utl/src/bash/tests/box-no-sleep.tst.sh`)

| layer | setting |
|---|---|
| systemd | `systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target suspend-then-hibernate.target`: every suspend is refused, whoever asks |
| logind drop-in `/etc/systemd/logind.conf.d/60-csi-spl-no-sleep.conf` | `HandleLidSwitch`, `HandleLidSwitchExternalPower`, `HandleLidSwitchDocked`, `HandleSuspendKey`, `HandleHibernateKey`, `IdleAction` = `ignore`. It sorts after the `50-` file of section 1, so it wins |
| GDM greeter (login screen) | `/etc/dconf/db/gdm.d/90-csi-spl-no-sleep` (`sleep-inactive-ac-type='nothing'`, timeout 0) plus a lock, `/etc/dconf/profile/gdm` and `Debian-gdm` that add `system-db:gdm` (Debian's own profiles have none), then `dconf update` |
| the desktop user (the caller) | gsettings `sleep-inactive-ac-type 'nothing'`; the old value is kept for undo |

- `DRY_RUN=1` (the default) prints the plan. `DRY_RUN=0` applies it. A second
  run changes nothing. It never touches the network settings.
- `NO_SLEEP_CMD=undo` unmasks the targets, removes the files it wrote (a file
  that differs from its own content is left alone), runs `dconf update` and
  restores the desktop key.
- `NO_SLEEP_CMD=show` reads every layer back, the greeter's keys as
  `Debian-gdm` under `DCONF_PROFILE=gdm`, and exits 1 when any layer still
  lets the box sleep.
- logind reads the drop-in on its next start, or on
  `systemctl reload systemd-logind` (SIGHUP, the sessions keep running). The
  action reloads only with `NO_SLEEP_LOGIND_RELOAD=1`; until then the masked
  targets refuse the lid's suspend. A logind that cannot reload
  (`systemctl show systemd-logind -p CanReload` = `no`, systemd < 254, e.g.
  Debian 12) is not reloaded, signalled or restarted: the action says so and
  goes on to the greeter and desktop layers, and logind reads the drop-in on
  the next boot.

### 3.1 What put the box to sleep on 2026-12-13 (measured, n=2)

- **02:23Z to 07:12Z, on AC.** The box rebooted at 02:08Z and nobody logged in
  at the desktop, so the GDM greeter's power plugin ran with Debian's defaults:
  `sleep-inactive-ac-type 'suspend'` after `sleep-inactive-ac-timeout` 900 s
  (02:08Z + 900 s = 02:23Z; SPL-7860). The battery read `fully-charged` 97 %
  at 02:17Z (`/var/lib/upower/history-charge-*.dat`), and the desktop user's
  key was already `'nothing'` with logind `IdleAction=ignore`.
- **09:50Z, hybrid sleep, on battery.** `journalctl -b -1`:
  `09:49:55Z systemd-logind: The system will hybrid sleep now!`. The battery
  discharged from 08:35Z (86 %) to 2 % at 09:49Z, which is UPower's
  `PercentageAction=2.0` with `CriticalPowerAction=HybridSleep`: the case of
  section 2. The box powered off at 0 % shortly after it woke at 09:56Z.

With every target masked (the default, `NO_SLEEP_CRITICAL=off`), UPower's
critical action is refused too, so a battery that drains to 0 % ends in a hard
power-off instead of a hybrid sleep. The cure for a drained battery is the
power supply (section 2).

### 3.2 `NO_SLEEP_CRITICAL=hybrid`: hybrid sleep for the critical battery only

`NO_SLEEP_CRITICAL=hybrid` leaves `sleep.target` and `hybrid-sleep.target`
unmasked, so UPower's `CriticalPowerAction=HybridSleep` still saves the
session at 2 %. Every other path stays closed:

- `suspend`, `hibernate` and `suspend-then-hibernate` targets stay masked; the
  lid, the keys and the idle action are `ignore`; the greeter and the desktop
  user never idle-suspend.
- `/etc/polkit-1/rules.d/60-csi-spl-no-sleep.rules` refuses the login1
  `hibernate*` actions, which hybrid sleep also uses, to every caller but root.
  UPower runs as root with no capabilities (`CapabilityBoundingSet=` empty in
  `upower.service`), so logind asks polkit for it and the rule lets it through.
  polkitd reads the file by itself.
- `show` in this mode wants the two targets open, the rule in place and
  `CriticalPowerAction=HybridSleep`; anything else is RED.
- Switching back to `off` masks the two targets again and removes the rule.

### 3.3 `NO_SLEEP_LID_BATTERY=suspend`: sleep only when the lid closes on battery

Owner HUM-10 (SPL-10485, go `a52a246b` to `c23cb623`, 2027-01-02): a laptop ran on with lid closed on battery to 103 °C and powered off hard. `NO_SLEEP_LID_BATTERY=suspend` (default `off`) suspends only on battery lid close:

- Unmasks `sleep.target` and `suspend.target`; `hibernate.target` and `suspend-then-hibernate.target` stay masked (`hybrid-sleep.target` follows `NO_SLEEP_CRITICAL`).
- `60-csi-spl-no-sleep.conf`: `HandleLidSwitch=suspend`; `HandleLidSwitchExternalPower`, `HandleLidSwitchDocked`, `HandleSuspendKey`, `HandleHibernateKey` and `IdleAction` = `ignore`.
- Polkit `60-csi-spl-no-sleep.rules` blocks `org.freedesktop.login1.suspend*` to non-root (plus `hibernate*` if `hybrid`), so desktop/user suspend fails and only logind's lid switch runs `suspend.target`.
- **Charger pulled with lid already closed:** `systemd-logind` watches `input`/`drm`/`graphics`/`vc`, not `power_supply` (`logind.c`); `button_recheck` (`logind-button.c`) only runs when logind's event loop wakes. Udev rule `60-csi-spl-no-sleep.rules` matches `SUBSYSTEM=="power_supply"` (`POWER_SUPPLY_TYPE!=Battery`, `ONLINE=0` on `change`, or `remove`) and queries `org.freedesktop.login1.Manager LidClosed` via `busctl` so `button_recheck` evaluates `HandleLidSwitch`; `udevadm control --reload-rules` reloads it.
- GDM and desktop `gsettings` also set `sleep-inactive-battery-type='nothing'`; `show` checks all layers and `undo` removes all files without needing mode flags.
