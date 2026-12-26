#!/bin/bash
# appliance verify and info: every check passes on a platform set up as intended,
# each silent misconfiguration from the ROCK64 bring-up fails its own row while
# the other rows still print, and verify exits non-zero on any failure.
#
# /proc and /sys are a fake tree under $HOME/root (SCA_APPLIANCE_ROOT), and the
# system tools are stubbed as exported shell functions that read their answers
# from $HOME/state, as in test_security_key_init.sh.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

export SCA_APPLIANCE_ROOT="${HOME}/root"
stub_state="${HOME}/state"
export stub_state

findmnt() {
  case "${*: -1}" in
    / ) cat "$stub_state/root_source" ;;
    /var/log ) [ -f "$stub_state/var_log_source" ] && cat "$stub_state/var_log_source" ;;
    * ) return 1 ;;
  esac
}
lsblk() {
  case "$*" in
    "-no PKNAME /dev/sda1" ) echo sda ;;
    "-no PKNAME /dev/mmcblk1p1" ) echo mmcblk1 ;;
    "-no PKNAME /dev/mmcblk0p1" ) echo mmcblk0 ;;
    "-no PKNAME /dev/vda1" ) echo vda ;;
    "-dno TRAN /dev/sda" ) echo usb ;;
    "-dno TRAN /dev/mmcblk1" ) echo ;;
    # recent util-linux reports mmc, older versions nothing
    "-dno TRAN /dev/mmcblk0" ) cat "$stub_state/mmcblk0_tran" 2>/dev/null ;;
    "-dno TRAN /dev/vda" ) echo ;;
    * ) return 1 ;;
  esac
}
timedatectl() {
  printf 'NTP=%s\nNTPSynchronized=%s\n' "$(cat "$stub_state/ntp")" "$(cat "$stub_state/ntp_synced")"
  [ -f "$stub_state/local_rtc" ] && printf 'LocalRTC=%s\n' "$(cat "$stub_state/local_rtc")"
  return 0
}
# the system time; any other use of date is passed on
date() {
  if [ "$*" = "-u +%s" ]; then
    cat "$stub_state/now_epoch"
  else
    command date "$@"
  fi
}
systemctl() {
  local unit=${*: -1}
  if [ -f "$stub_state/unit.$unit" ]; then
    cat "$stub_state/unit.$unit"
  else
    echo masked
  fi
}
journalctl() {
  case "$*" in
    "-k -b 0 --no-pager" )
      if [ -f "$stub_state/journal_denied" ]; then
        echo "Hint: You are currently not seeing messages from other users and the system." >&2
        echo "-- No entries --"
        return 0
      fi
      # the kernel sets the time from rtc0, whichever clock that is
      local rtc0
      rtc0=$(cat "${SCA_APPLIANCE_ROOT}/sys/class/rtc/rtc0/name")
      echo "Nov 06 14:23:29 rock64 kernel: ${rtc0}: registered as rtc0"
      echo "Nov 06 14:23:29 rock64 kernel: ${rtc0}: setting system clock to 2026-11-06T12:23:29 UTC ($(cat "$stub_state/boot_epoch"))"
      ;;
    "-b -1 -n 1 -o short-unix --no-pager -q" )
      [ -f "$stub_state/previous_epoch" ] || { echo "Data from the specified boot (-1) is not available" >&2; return 1; }
      echo "$(cat "$stub_state/previous_epoch").123456 rock64 systemd-shutdown[1]: Powering off."
      ;;
    * ) return 1 ;;
  esac
}
uname() {
  cat "$stub_state/machine"
}
vcgencmd() {
  echo "[all]"
  echo "BOOT_UART=0"
  echo "BOOT_ORDER=$(cat "$stub_state/boot_order")"
}
export -f findmnt lsblk timedatectl date systemctl journalctl uname vcgencmd

# a ROCK64 set up as intended: U-Boot from SPI, root on a USB stick, the
# DS3231 as rtc0 holding utc, no NTP, fake-hwclock masked, the clock kept
# through a power cut, and commissioned: no first-login wizard, root's
# password set
setup_rock64() {
  [ -d "${SCA_APPLIANCE_ROOT}/root" ] && chmod 700 "${SCA_APPLIANCE_ROOT}/root"
  rm -rf "${SCA_APPLIANCE_ROOT}" "$stub_state"
  mkdir -p "$stub_state" "${SCA_APPLIANCE_ROOT}/proc/device-tree/chosen" \
    "${SCA_APPLIANCE_ROOT}/sys/class/rtc/rtc0" "${SCA_APPLIANCE_ROOT}/sys/class/rtc/rtc1" \
    "${SCA_APPLIANCE_ROOT}/sys/block/mmcblk0/device" "${SCA_APPLIANCE_ROOT}/sys/block/mmcblk1/device" \
    "${SCA_APPLIANCE_ROOT}/root" "${SCA_APPLIANCE_ROOT}/etc"
  set_root_password "${root_hash}" 20791
  # mmcblk0 is the eMMC module, mmcblk1 the microSD card
  echo MMC > "${SCA_APPLIANCE_ROOT}/sys/block/mmcblk0/device/type"
  echo SD > "${SCA_APPLIANCE_ROOT}/sys/block/mmcblk1/device/type"
  echo mmc > "$stub_state/mmcblk0_tran"
  printf 'pine64,rock64\0rockchip,rk3328\0' > "${SCA_APPLIANCE_ROOT}/proc/device-tree/compatible"
  printf 'Pine64 Rock64\0' > "${SCA_APPLIANCE_ROOT}/proc/device-tree/model"
  printf '2026.04\0' > "${SCA_APPLIANCE_ROOT}/proc/device-tree/chosen/u-boot,version"
  set_rtc rtc0 'rtc-ds1307 0-0068' 1
  set_rtc rtc1 'rk808-rtc' 0
  echo /dev/sda1 > "$stub_state/root_source"
  echo no > "$stub_state/ntp"
  echo no > "$stub_state/ntp_synced"
  echo no > "$stub_state/local_rtc"
  # now, as the clock cannot be earlier than the source sca was built from
  command date -u +%s > "$stub_state/now_epoch"
  set_rtc_time 0
  echo 1793017409 > "$stub_state/boot_epoch"
  echo 1793010000 > "$stub_state/previous_epoch"
  echo aarch64 > "$stub_state/machine"
}
# an x86 mini PC set up as intended: no device tree, the CMOS clock as rtc0,
# root on a USB stick, fake-hwclock not installed
setup_x86() {
  setup_rock64
  rm -rf "${SCA_APPLIANCE_ROOT}/proc" "${SCA_APPLIANCE_ROOT}/sys/class/rtc/rtc1"
  set_rtc rtc0 'rtc_cmos 00:01' 1
  echo x86_64 > "$stub_state/machine"
  for unit in fake-hwclock-load.service fake-hwclock-save.service fake-hwclock-save.timer; do
    echo "Failed to get unit file state for ${unit}: No such file or directory" \
      > "$stub_state/unit.${unit}"
  done
}
# set_root_password HASH CHANGED - root's /etc/shadow entry, CHANGED its field 3
set_root_password() {
  printf 'root:%s:%s:0:99999:7:::\ndaemon:*:20776:0:99999:7:::\n' "$1" "$2" \
    > "${SCA_APPLIANCE_ROOT}/etc/shadow"
}
# a yescrypt hash, of no password anybody uses
# shellcheck disable=SC2016 # a literal hash
root_hash='$y$j9T$c2NhdGVzdHNhbHQ$9ZbqJ3Xz4yM0b6p1oQe8nVfS2tLdWcKuR7hAiGxE5s1'
# set_rtc_time OFFSET - rtc0 holds the system time plus OFFSET seconds
set_rtc_time() {
  echo $(($(cat "$stub_state/now_epoch") + $1)) > "${SCA_APPLIANCE_ROOT}/sys/class/rtc/rtc0/since_epoch"
}
# set_rtc RTC NAME HCTOSYS [TIME] - an rtc. TIME is what its time attribute
# reads, 12:23:29 by default; 'unreadable' leaves it out, as the kernel fails
# the read of a DS3231 that holds no valid time
set_rtc() {
  echo "$2" > "${SCA_APPLIANCE_ROOT}/sys/class/rtc/$1/name"
  echo "$3" > "${SCA_APPLIANCE_ROOT}/sys/class/rtc/$1/hctosys"
  rm -f "${SCA_APPLIANCE_ROOT}/sys/class/rtc/$1/time"
  [ "${4:-12:23:29}" = unreadable ] || echo "${4:-12:23:29}" > "${SCA_APPLIANCE_ROOT}/sys/class/rtc/$1/time"
}
# rtc_detail - the detail of the rtc row of the last verify output
rtc_detail() {
  grep '^  rtc ' "${HOME}/out"
}

# row LABEL - the status of a row of the last verify output
row() {
  awk -v label="$1" 'index($0, sprintf("  %-9s ", label)) == 1 { print $NF }' "${HOME}/out"
}
# expect_fail LABEL - verify exits non-zero, LABEL is FAIL and the other rows
# still print. the firstboot row is n/a, not ok, while firstboot_na is set: on
# a profile without first_boot
expect_fail() {
  local label=$1 other expected
  if sca appliance verify > "${HOME}/out" 2>&1; then
    fail "$label: verify exited 0"
  fi
  assert_eq FAIL "$(row "$label")" "$label row"
  for other in boot root rtc "rtc time" clock hwclock "power cut" firstboot; do
    [ "$other" = "$label" ] && continue
    expected=ok
    [ "$other" = firstboot ] && [ -n "${firstboot_na:-}" ] && expected=n/a
    assert_eq "$expected" "$(row "$other")" "$label: $other row"
  done
  grep -q "appliance verify: 1 check(s) failed" "${HOME}/out" \
    || fail "$label: no failure summary"
}

# no ~/.sca/config is needed: verify must work on a platform with no CA
setup_rock64
if ! sca appliance verify > "${HOME}/out" 2>&1; then
  fail "verify failed on a platform set up as intended"
  cat "${HOME}/out" >&2
fi
for label in boot root rtc "rtc time" clock hwclock "power cut" firstboot; do
  assert_eq ok "$(row "$label")" "all ok: $label row"
done
grep -qF 'rtc0 in UTC, 0s from system clock' "${HOME}/out" || fail "all ok: no rtc time detail"
grep -qF 'commissioned: no wizard, root password set' "${HOME}/out" || fail "all ok: no firstboot detail"
[ -e "${HOME}/.sca" ] && fail "verify wrote to ~/.sca"

# U-Boot from the microSD, not SPI: the boot ROM skipped SPI
setup_rock64
printf '2026.04_armbian-2026.04-S88dc\0' > "${SCA_APPLIANCE_ROOT}/proc/device-tree/chosen/u-boot,version"
expect_fail boot

# root still on the microSD card
setup_rock64
echo /dev/mmcblk1p1 > "$stub_state/root_source"
expect_fail root
grep -qF '/dev/mmcblk1p1 (mmc, SD card), not usb mmc-emmc' "${HOME}/out" \
  || fail "the root row does not name the SD card"

# root on the eMMC module written by init --write passes, whether lsblk reports
# TRAN mmc or nothing (#401)
for tran in mmc ''; do
  setup_rock64
  echo /dev/mmcblk0p1 > "$stub_state/root_source"
  echo "$tran" > "$stub_state/mmcblk0_tran"
  if ! sca appliance verify > "${HOME}/out" 2>&1; then
    fail "eMMC root (TRAN '$tran'): verify failed"
    cat "${HOME}/out" >&2
  fi
  assert_eq ok "$(row root)" "eMMC root (TRAN '$tran'): root row"
  assert_eq n/a "$(row boot)" "eMMC root (TRAN '$tran'): boot row"
  grep -qF '/dev/mmcblk0p1 (mmc, eMMC)' "${HOME}/out" \
    || fail "eMMC root (TRAN '$tran'): the root row does not say eMMC"
done

# root on the eMMC module: U-Boot comes from the eMMC, Armbian's build, and
# SPI is not needed, so the boot probe does not apply (#424)
setup_rock64
echo /dev/mmcblk0p1 > "$stub_state/root_source"
printf '2026.10_armbian-2026.10-S5508-Pbd8e\0' > "${SCA_APPLIANCE_ROOT}/proc/device-tree/chosen/u-boot,version"
if ! sca appliance verify > "${HOME}/out" 2>&1; then
  fail "eMMC root, _armbian U-Boot: verify failed"
  cat "${HOME}/out" >&2
fi
assert_eq n/a "$(row boot)" "eMMC root, _armbian U-Boot: boot row"
for label in root rtc "rtc time" clock hwclock "power cut"; do
  assert_eq ok "$(row "$label")" "eMMC root, _armbian U-Boot: $label row"
done
grep -qF 'boot      2026.10_armbian-2026.10-S5508-Pbd8e (root on eMMC: booted from the eMMC, not checked)' "${HOME}/out" \
  || fail "eMMC root, _armbian U-Boot: the boot row does not say why it is n/a: $(cat "${HOME}/out")"
grep -q FAIL "${HOME}/out" && fail "eMMC root, _armbian U-Boot: a FAIL row"
# no u-boot,version at all: not needed on this layout either
rm "${SCA_APPLIANCE_ROOT}/proc/device-tree/chosen/u-boot,version"
sca appliance verify > "${HOME}/out" 2>&1 || fail "eMMC root, no u-boot,version: verify failed"
assert_eq n/a "$(row boot)" "eMMC root, no u-boot,version: boot row"
grep -qF 'boot      root on eMMC: booted from the eMMC, not checked' "${HOME}/out" \
  || fail "eMMC root, no u-boot,version: the boot row does not say why it is n/a"

# root on a USB stick and _armbian U-Boot: still a failure, the boot ROM
# skipped SPI (also the case further up); with a bare version it passes
setup_rock64
printf '2026.10_armbian-2026.10-S5508-Pbd8e\0' > "${SCA_APPLIANCE_ROOT}/proc/device-tree/chosen/u-boot,version"
expect_fail boot
grep -qF '(matches /_armbian/)' "${HOME}/out" || fail "USB root, _armbian U-Boot: no reject detail"
setup_rock64
sca appliance verify > "${HOME}/out" 2>&1 || fail "USB root, bare U-Boot: verify failed"
assert_eq ok "$(row boot)" "USB root, bare U-Boot: boot row"

# root on the microSD card: the probe still runs, so boot and root both fail
setup_rock64
echo /dev/mmcblk1p1 > "$stub_state/root_source"
printf '2026.10_armbian-2026.10-S5508-Pbd8e\0' > "${SCA_APPLIANCE_ROOT}/proc/device-tree/chosen/u-boot,version"
sca appliance verify > "${HOME}/out" 2>&1 && fail "SD root, _armbian U-Boot: verify exited 0"
assert_eq FAIL "$(row boot)" "SD root, _armbian U-Boot: boot row"
assert_eq FAIL "$(row root)" "SD root, _armbian U-Boot: root row"
grep -q "appliance verify: 2 check(s) failed" "${HOME}/out" || fail "SD root, _armbian U-Boot: not 2 failures"
# an mmc disk of unknown type fails closed: the probe runs
setup_rock64
echo /dev/mmcblk0p1 > "$stub_state/root_source"
rm "${SCA_APPLIANCE_ROOT}/sys/block/mmcblk0/device/type"
printf '2026.10_armbian-2026.10-S5508-Pbd8e\0' > "${SCA_APPLIANCE_ROOT}/proc/device-tree/chosen/u-boot,version"
sca appliance verify > "${HOME}/out" 2>&1 && fail "unknown mmc root, _armbian U-Boot: verify exited 0"
assert_eq FAIL "$(row boot)" "unknown mmc root, _armbian U-Boot: boot row"
# so does a root that cannot be read
setup_rock64
echo overlay > "$stub_state/root_source"
printf '2026.10_armbian-2026.10-S5508-Pbd8e\0' > "${SCA_APPLIANCE_ROOT}/proc/device-tree/chosen/u-boot,version"
sca appliance verify > "${HOME}/out" 2>&1 && fail "unreadable root, _armbian U-Boot: verify exited 0"
assert_eq FAIL "$(row boot)" "unreadable root, _armbian U-Boot: boot row"

# an mmc disk whose type cannot be read fails closed
setup_rock64
echo /dev/mmcblk0p1 > "$stub_state/root_source"
rm "${SCA_APPLIANCE_ROOT}/sys/block/mmcblk0/device/type"
expect_fail root
grep -qF '/dev/mmcblk0p1 (mmc, type unknown)' "${HOME}/out" \
  || fail "unknown mmc type: the root row does not say so"

# an mmc disk of another type (SDIO) fails too
setup_rock64
echo /dev/mmcblk0p1 > "$stub_state/root_source"
echo SDIO > "${SCA_APPLIANCE_ROOT}/sys/block/mmcblk0/device/type"
expect_fail root

# a disk that is not mmc and reports no transport still fails
setup_rock64
echo /dev/vda1 > "$stub_state/root_source"
expect_fail root
grep -qF '/dev/vda1 (no transport), not usb mmc-emmc' "${HOME}/out" \
  || fail "no transport: the root row does not say so"

# the rtc row fails on an image built without the bring-up, naming the remedy
# of each state, and lists every rtc where the overlay or the bus is the cause.
# the PMIC holds rtc0, the DS3231 is ignored: the alias overlay is missing
setup_rock64
set_rtc rtc0 'rk808-rtc' 1
set_rtc rtc1 'rtc-ds1307 0-0068' 0
expect_fail rtc
grep -q 'rtc1 rtc-ds1307 0-0068 hctosys=0 time=12:23:29' "${HOME}/out" \
  || fail "the rtc row does not list every rtc"
[[ "$(rtc_detail)" == *"rtc-ds1307 is rtc1, not rtc0: the alias overlay is missing"* ]] \
  || fail "rtc on rtc1: $(rtc_detail)"

# no DS3231 at all, the shipped image of #392: I2C0 off, or not wired
setup_rock64
rm -rf "${SCA_APPLIANCE_ROOT}/sys/class/rtc/rtc1"
set_rtc rtc0 'rk808-rtc' 1
expect_fail rtc
[[ "$(rtc_detail)" == *"no rtc matches /^rtc-ds1307( |\$)/: no battery-backed rtc, check its I2C bus and wiring (rtc0 rk808-rtc hctosys=1 time=12:23:29)"* ]] \
  || fail "no DS3231: $(rtc_detail)"

# the DS3231 is rtc0 but never set: the oscillator-stop flag makes its time
# unreadable, the kernel cannot set the time from it, and the remedy is the
# one-time set, not the wiring
setup_rock64
set_rtc rtc0 'rtc-ds1307 0-0068' 0 unreadable
expect_fail rtc
[[ "$(rtc_detail)" == *"rtc-ds1307 (rtc0) holds no valid time: never set, or its cell is flat. set the clock once: sudo timedatectl set-time 'YYYY-MM-DD HH:MM:SS UTC', then reboot"* ]] \
  || fail "never set: $(rtc_detail)"
[[ "$(rtc_detail)" == *"I2C"* ]] && fail "never set reported as a missing rtc: $(rtc_detail)"
# never set, and on rtc1: the one-time set comes first
set_rtc rtc0 'rk808-rtc' 1
set_rtc rtc1 'rtc-ds1307 0-0068' 0 unreadable
expect_fail rtc
[[ "$(rtc_detail)" == *"rtc-ds1307 (rtc1) holds no valid time"* ]] || fail "never set on rtc1: $(rtc_detail)"

# the DS3231 is rtc0 and set, but the time is not set from it at this boot:
# the state right after the one-time set
setup_rock64
set_rtc rtc0 'rtc-ds1307 0-0068' 0
expect_fail rtc
[[ "$(rtc_detail)" == *"rtc-ds1307 is rtc0, but the kernel did not set the time from it at this boot (hctosys=0): reboot"* ]] \
  || fail "hctosys=0: $(rtc_detail)"

# NTP quietly corrects the time
setup_rock64
echo yes > "$stub_state/ntp"
echo yes > "$stub_state/ntp_synced"
expect_fail clock

# NTP enabled but not synchronised is fine
setup_rock64
echo yes > "$stub_state/ntp"
assert_succeeds sca appliance verify

# fake-hwclock left enabled
setup_rock64
echo enabled > "$stub_state/unit.fake-hwclock-load.service"
expect_fail hwclock
grep -q 'fake-hwclock-load.service is enabled' "${HOME}/out" \
  || fail "the hwclock row does not name the unit"

# fake-hwclock not installed at all is fine
setup_rock64
for unit in fake-hwclock-load.service fake-hwclock-save.service fake-hwclock-save.timer; do
  echo "Failed to get unit file state for ${unit}: No such file or directory" \
    > "$stub_state/unit.${unit}"
done
assert_succeeds sca appliance verify

# expect_rtc_time_fail DETAIL - the rtc time row fails, saying DETAIL
expect_rtc_time_fail() {
  expect_fail "rtc time"
  grep -qF "rtc time  $1" "${HOME}/out" || fail "rtc time: the row does not say '$1'"
}

# the rtc holds local time, as on the first boot of the rock64 (#241)
setup_rock64
echo yes > "$stub_state/local_rtc"
expect_rtc_time_fail 'rtc in local time (set-local-rtc 0)'

# rtc0's time cannot be read: rtc-ds1307 returns EINVAL while the DS3231's
# oscillator-stop flag is set, after a flat cell
setup_rock64
rm "${SCA_APPLIANCE_ROOT}/sys/class/rtc/rtc0/since_epoch"
expect_rtc_time_fail 'rtc0 time unreadable: set the clock'
setup_rock64
: > "${SCA_APPLIANCE_ROOT}/sys/class/rtc/rtc0/since_epoch"
expect_rtc_time_fail 'rtc0 time unreadable: set the clock'
setup_rock64
chmod 000 "${SCA_APPLIANCE_ROOT}/sys/class/rtc/rtc0/since_epoch"
if ! cat "${SCA_APPLIANCE_ROOT}/sys/class/rtc/rtc0/since_epoch" > /dev/null 2>&1; then
  expect_rtc_time_fail 'rtc0 time unreadable: set the clock'
fi

# the system time is before sca's source date: the DS3231's reset value,
# 2000-01-01, with the rtc agreeing
setup_rock64
echo 946684800 > "$stub_state/now_epoch"
set_rtc_time 0
expect_rtc_time_fail "clock before sca's source "

# rtc0 and the system time disagree: an rtc that holds local time from an
# older image, now read as utc
setup_rock64
set_rtc_time 7200
expect_rtc_time_fail 'rtc0 7200s ahead of system clock'
setup_rock64
set_rtc_time -7200
expect_rtc_time_fail 'rtc0 7200s behind system clock'
# within the allowed drift is fine
setup_rock64
set_rtc_time -120
assert_succeeds sca appliance verify

# timedatectl does not report LocalRTC: only the rtc time row fails, the
# clock row is unchanged
setup_rock64
rm "$stub_state/local_rtc"
expect_rtc_time_fail 'timedatectl did not report LocalRTC'

# the clock went backwards across the power cut
setup_rock64
echo 1793020000 > "$stub_state/previous_epoch"
expect_fail "power cut"

# the clock moved forward across the power cut: a genuine pass
setup_rock64
sca appliance verify > "${HOME}/out" 2>&1 || fail "forward clock: verify exited non-zero"
assert_eq ok "$(row "power cut")" "forward clock: power cut row"
grep -qF 'clock kept through power-off' "${HOME}/out" || fail "forward clock: no detail"

# expect_skipped CASE DETAIL - verify exits 0, the power cut row is skipped
# with DETAIL, and the other rows are ok
expect_skipped() {
  local label
  sca appliance verify > "${HOME}/out" 2>&1 || fail "$1: verify exited non-zero"
  assert_eq skipped "$(row "power cut")" "$1: power cut row"
  for label in boot root rtc "rtc time" clock hwclock firstboot; do
    assert_eq ok "$(row "$label")" "$1: $label row"
  done
  grep -qF "power cut $2" "${HOME}/out" || fail "$1: the row does not say '$2'"
}
# runtime_journal - journald keeps its files in /run/log/journal, i.e. the
# journal is volatile
runtime_journal() {
  mkdir -p "${SCA_APPLIANCE_ROOT}/run/log/journal/c5d15c0b9de341cdb827cecfb49bce83"
  touch "${SCA_APPLIANCE_ROOT}/run/log/journal/c5d15c0b9de341cdb827cecfb49bce83/system.journal"
}

# no previous boot in a volatile journal: skipped, not ok, and not a failure
setup_rock64
rm "$stub_state/previous_epoch"
runtime_journal
expect_skipped "volatile journal" 'journal is volatile: kept in /run/log/journal'

# volatile although /var/log/journal exists, empty, as on Armbian (#152)
setup_rock64
rm "$stub_state/previous_epoch"
runtime_journal
mkdir -p "${SCA_APPLIANCE_ROOT}/var/log/journal"
expect_skipped "volatile journal with /var/log/journal" 'journal is volatile: kept in /run/log/journal'

# no previous boot in a persistent journal yet: skipped too
setup_rock64
rm "$stub_state/previous_epoch"
mkdir -p "${SCA_APPLIANCE_ROOT}/var/log/journal"
expect_skipped "persistent journal" 'no previous boot in the journal'

# a persistent journal on a zram /var/log (armbian-ramlog) is still in RAM
setup_rock64
rm "$stub_state/previous_epoch"
echo /dev/zram1 > "$stub_state/var_log_source"
expect_skipped "zram /var/log" 'journal is in RAM: /var/log is on zram'

# volatile and zram: the volatile journal is named first
setup_rock64
rm "$stub_state/previous_epoch"
runtime_journal
echo /dev/zram1 > "$stub_state/var_log_source"
expect_skipped "volatile journal on zram" 'journal is volatile: kept in /run/log/journal'

# a skipped power cut does not hide a real failure, and is not counted as one
setup_rock64
rm "$stub_state/previous_epoch"
echo yes > "$stub_state/ntp_synced"
sca appliance verify > "${HOME}/out" 2>&1 && fail "skipped: verify exited 0 with NTP synced"
assert_eq skipped "$(row "power cut")" "skipped with a failure: power cut row"
grep -q "appliance verify: 1 check(s) failed" "${HOME}/out" || fail "skipped counted as a failure"

# the first-login wizard still armed: written, not commissioned
setup_rock64
touch "${SCA_APPLIANCE_ROOT}/root/.not_logged_in_yet"
expect_fail firstboot
grep -qF 'first-login wizard armed (/root/.not_logged_in_yet)' "${HOME}/out" || fail "armed: no detail"

# root's password still the initial one, expired as the image sets it
setup_rock64
set_root_password "${root_hash}" 0
expect_fail firstboot
grep -qF 'root password not set: still the initial one, expired' "${HOME}/out" || fail "expired: no detail"

# root with no password at all
setup_rock64
set_root_password '' 20791
expect_fail firstboot
grep -qF 'root has no password' "${HOME}/out" || fail "empty: no detail"

# a root locked after commissioning is fine
setup_rock64
set_root_password '!' 20791
sca appliance verify > "${HOME}/out" 2>&1 || fail "locked root: verify exited non-zero"
assert_eq ok "$(row firstboot)" "locked root: firstboot row"

# the hash is never printed, by verify or info
setup_rock64
sca appliance verify > "${HOME}/out" 2>&1
sca appliance info >> "${HOME}/out" 2>&1
grep -qF "${root_hash}" "${HOME}/out" && fail "root's password hash printed"

# /root or /etc/shadow the user cannot read fails, never passes silently
if [ "$(id -u)" -ne 0 ]; then
  setup_rock64
  chmod 000 "${SCA_APPLIANCE_ROOT}/root"
  expect_fail firstboot
  grep -qF 'cannot read /root or /etc/shadow: run with sudo' "${HOME}/out" || fail "unreadable /root: no sudo hint"
  setup_rock64
  chmod 000 "${SCA_APPLIANCE_ROOT}/etc/shadow"
  expect_fail firstboot
  grep -qF 'run with sudo' "${HOME}/out" || fail "unreadable /etc/shadow: no sudo hint"
fi

# a journal the user cannot read fails, never passes silently
setup_rock64
touch "$stub_state/journal_denied"
expect_fail "power cut"
grep -q 'systemd-journal' "${HOME}/out" || fail "no hint on how to read the journal"

# several failures are all reported, and counted
setup_rock64
echo /dev/mmcblk1p1 > "$stub_state/root_source"
echo yes > "$stub_state/ntp_synced"
sca appliance verify > "${HOME}/out" 2>&1 && fail "verify exited 0 with two failures"
grep -q "appliance verify: 2 check(s) failed" "${HOME}/out" || fail "two failures not counted"

# an unknown option or a stray argument is an error, not ignored: on a
# platform set up as intended, ignoring it would exit 0
setup_rock64
assert_fails sca appliance verify --platfrom raspberrypi
assert_fails sca appliance verify --board rock64
assert_fails sca appliance verify raspberrypi
assert_fails sca appliance verify --platform rock64 extra
assert_fails sca appliance info --platfrom rock64
assert_fails sca appliance info rock64
sca appliance verify raspberrypi > "${HOME}/out" 2>&1
grep -qF "unexpected argument 'raspberrypi'" "${HOME}/out" || fail "stray argument not named"
grep -q '^  boot ' "${HOME}/out" && fail "verify ran checks despite a stray argument"

# an unknown platform: exit 1 with the known platforms
setup_rock64
printf 'acme,widget\0' > "${SCA_APPLIANCE_ROOT}/proc/device-tree/compatible"
sca appliance verify > "${HOME}/out" 2>&1
assert_eq 1 "$?" "undetected platform exit status"
grep -q "known platforms: raspberrypi rock64 x86" "${HOME}/out" || fail "undetected platform: platforms not listed"
# --platform overrides detection
assert_succeeds sca appliance verify --platform rock64
assert_fails sca appliance verify --platform acme
# no device tree at all, on an arm64 machine no profile matches by arch
rm -rf "${SCA_APPLIANCE_ROOT}/proc"
assert_fails sca appliance verify
# nor on a machine sca knows no arch for
echo riscv64 > "$stub_state/machine"
assert_fails sca appliance verify

# an x86 mini PC: detected by arch with no device tree, the boot row is n/a
# and not a failure, and rtc_cmos passes as rtc0
setup_x86
if ! sca appliance verify > "${HOME}/out" 2>&1; then
  fail "verify failed on an x86 mini PC set up as intended"
  cat "${HOME}/out" >&2
fi
assert_eq "profile x86 is a proposal (unverified)" "$(head -n 1 "${HOME}/out")" "x86 unverified banner"
assert_eq n/a "$(row boot)" "x86: boot row"
grep -qF 'platform boots USB natively' "${HOME}/out" || fail "x86: boot row does not say why it is n/a"
for label in root rtc "rtc time" clock hwclock "power cut"; do
  assert_eq ok "$(row "$label")" "x86: $label row"
done
grep -qF 'rtc_cmos is rtc0, hctosys=1' "${HOME}/out" || fail "x86: rtc_cmos not reported as rtc0"
# x86 images have no first-login wizard: n/a, even with an expired root
assert_eq n/a "$(row firstboot)" "x86: firstboot row"
set_root_password "${root_hash}" 0
assert_succeeds sca appliance verify
# an eMMC root passes only where the profile names it: not on x86
echo /dev/mmcblk0p1 > "$stub_state/root_source"
sca appliance verify > "${HOME}/out" 2>&1 && fail "x86: verify exited 0 with an eMMC root"
assert_eq FAIL "$(row root)" "x86: eMMC root row"
echo /dev/sda1 > "$stub_state/root_source"
# n/a does not hide a real failure elsewhere
echo yes > "$stub_state/ntp_synced"
sca appliance verify > "${HOME}/out" 2>&1 && fail "x86: verify exited 0 with NTP synced"
grep -q "appliance verify: 1 check(s) failed" "${HOME}/out" || fail "x86: n/a counted as a failure"
# the device tree still wins over the arch fallback
setup_rock64
echo x86_64 > "$stub_state/machine"
sca appliance verify > "${HOME}/out" 2>&1
assert_eq ok "$(row boot)" "rock64 detected by device tree despite the arch"

# two profiles that both qualify for the arch fallback: an error, not a guess
setup_x86
sed '/^APPLIANCE_PLATFORM_PROFILES$/i [x86b]\narch=amd64' "${SCA}" > "${HOME}/sca-two-x86.sh"
SCA="${HOME}/sca-two-x86.sh" sca appliance verify > "${HOME}/out" 2>&1
assert_eq 1 "$?" "two x86 profiles exit status"
grep -q 'profiles x86 x86b all match arch amd64' "${HOME}/out" \
  || fail "two x86 profiles: no error naming both"
SCA="${HOME}/sca-two-x86.sh" assert_succeeds sca appliance verify --platform x86

# the raspberrypi profile is detected, says it is unverified first, and runs
# its probe command
setup_rock64
printf 'raspberrypi,4-model-b\0brcm,bcm2711\0' > "${SCA_APPLIANCE_ROOT}/proc/device-tree/compatible"
echo 0xf14 > "$stub_state/boot_order"
sca appliance verify > "${HOME}/out" 2>&1 || { fail "raspberrypi verify failed"; cat "${HOME}/out" >&2; }
assert_eq "profile raspberrypi is a proposal (unverified)" "$(head -n 1 "${HOME}/out")" "unverified banner"
echo 0xf41 > "$stub_state/boot_order"
firstboot_na=1 expect_fail boot
# nor on the Raspberry Pi
echo 0xf14 > "$stub_state/boot_order"
echo /dev/mmcblk0p1 > "$stub_state/root_source"
firstboot_na=1 expect_fail root

# info shows what it finds and exits 0, even where verify fails
setup_rock64
echo /dev/mmcblk1p1 > "$stub_state/root_source"
set_rtc rtc0 'rk808-rtc' 1
set_rtc rtc1 'rtc-ds1307 0-0068' 0 unreadable
echo enabled > "$stub_state/unit.fake-hwclock-load.service"
if ! sca appliance info > "${HOME}/out" 2>&1; then
  fail "info exited non-zero"
fi
for expected in 'model     Pine64 Rock64' 'profile   rock64' 'irreversible: no' \
    'rtc0 rk808-rtc hctosys=1 time=12:23:29' 'rtc1 rtc-ds1307 0-0068 hctosys=0 time=unreadable' \
    'root      /dev/mmcblk1p1 on mmcblk1, transport: none' \
    'NTP=no NTPSynchronized=no' 'fake-hwclock-load.service enabled' 'boot      2026.04' \
    'time      LocalRTC=no' "rtc0=$(cat "$stub_state/now_epoch")" \
    "system=$(cat "$stub_state/now_epoch")" "(sca's source date, " \
    'first_boot: armbian' 'firstboot wizard armed: no, root password: set, expired: no'; do
  grep -qF -- "$expected" "${HOME}/out" || fail "info lacks '$expected'"
done
# the profile keys of the platform model are shown
for expected in 'arch: arm64' 'boot_prep: uboot-spi' 'rtc: i2c-ds3231'; do
  grep -qF -- "$expected" "${HOME}/out" || fail "info lacks '$expected'"
done
# the base image check is stated as it is: a pinned sha256, no signature (#227)
grep -qF -- 'base_image_check: size and sha256 pinned in sca' "${HOME}/out" || \
  fail "info lacks 'base_image_check: size and sha256 pinned in sca'"
grep -qF -- 'no upstream signature exists, so trust on first use' "${HOME}/out" || \
  fail "info lacks 'no upstream signature exists'"
grep -qF -- 'gpg signature' "${HOME}/out" && fail "info claims a gpg signature for the base image"
grep -qF -- 'transport: none, mmc type: SD' "${HOME}/out" || fail "info lacks the SD card's mmc type"
# the running sca's version and commit, and the image's build-info (#393,
# #412), or that it is missing
sca_version="$(grep -m 1 '^sca_version=' "${SCA}" | cut -d '"' -f 2)"
sca_commit="$(grep -m 1 '^sca_commit=' "${SCA}" | cut -d '"' -f 2)"
sca_commit_date="$(grep -m 1 '^sca_commit_date=' "${SCA}" | cut -d '"' -f 2)"
grep -qF -- "sca       ${sca_version}, commit ${sca_commit} (${sca_commit_date})" "${HOME}/out" || \
  fail "info lacks the running sca's version and commit: $(cat "${HOME}/out")"
grep -qF -- 'image     no /opt/sca/build-info: not built by sca init sca_usb_stick' "${HOME}/out" || \
  fail "info does not say build-info is missing: $(cat "${HOME}/out")"
mkdir -p "${SCA_APPLIANCE_ROOT}/opt/sca"
# read, never sourced: the command substitution must not run
# shellcheck disable=SC2016 # the file holds it literally
printf 'sca_version=v9.9.9\nsca_commit=0123456789ab\nsca_commit_date=2026-12-01T10:00:00+00:00\nsca_sha256=$(touch %s/pwned)\nimage_built=2026-12-04T10:28:00Z\n' \
  "${HOME}" > "${SCA_APPLIANCE_ROOT}/opt/sca/build-info"
sca appliance info > "${HOME}/out" 2>&1 || fail "info with build-info exited non-zero"
grep -qF -- 'image     sca v9.9.9, commit 0123456789ab (2026-12-01T10:00:00+00:00), built 2026-12-04T10:28:00Z' "${HOME}/out" || \
  fail "info does not show the build-info: $(cat "${HOME}/out")"
[ -e "${HOME}/pwned" ] && fail "info ran code from build-info"
# a build-info from before sca_version was recorded
sed -i '/^sca_version=/d' "${SCA_APPLIANCE_ROOT}/opt/sca/build-info"
sca appliance info > "${HOME}/out" 2>&1 || fail "info with an old build-info exited non-zero"
grep -qF -- 'image     sca unknown, commit 0123456789ab (2026-12-01T10:00:00+00:00), built 2026-12-04T10:28:00Z' "${HOME}/out" || \
  fail "info does not show an old build-info: $(cat "${HOME}/out")"
rm -rf "${SCA_APPLIANCE_ROOT}/opt"
# an eMMC root shows its type, a USB root nothing extra
setup_rock64
echo /dev/mmcblk0p1 > "$stub_state/root_source"
sca appliance info > "${HOME}/out" 2>&1 || fail "eMMC: info exited non-zero"
grep -qF -- 'root      /dev/mmcblk0p1 on mmcblk0, transport: mmc, mmc type: MMC' "${HOME}/out" \
  || fail "info lacks the eMMC's mmc type"
# the raw probe value is still shown, with why verify does not check it (#424)
for expected in 'probe_skip_roots: mmc-emmc' 'boot      2026.04' \
    '          not checked by verify: root on mmc-emmc'; do
  grep -qF -- "$expected" "${HOME}/out" || fail "eMMC: info lacks '$expected'"
done
setup_rock64
sca appliance info > "${HOME}/out" 2>&1 || fail "usb: info exited non-zero"
grep -q 'not checked by verify' "${HOME}/out" && fail "usb: info says the boot probe is not checked"
grep -q 'mmc type' "${HOME}/out" && fail "info shows an mmc type for a USB root"
grep -qF -- 'root      /dev/sda1 on sda, transport: usb' "${HOME}/out" || fail "info lacks the USB root"
# on x86 the boot probe is n/a
setup_x86
sca appliance info > "${HOME}/out" 2>&1 || fail "x86: info exited non-zero"
for expected in 'profile   x86' 'arch: amd64' 'boot_prep: none' 'rtc: builtin' \
    'boot      n/a - platform boots USB natively' 'firstboot n/a - image has no first-login wizard'; do
  grep -qF -- "$expected" "${HOME}/out" || fail "x86: info lacks '$expected'"
done
# and without a matching profile
setup_rock64
printf 'acme,widget\0' > "${SCA_APPLIANCE_ROOT}/proc/device-tree/compatible"
assert_succeeds sca appliance info
sca appliance info 2>&1 | grep -q 'none matches' || fail "info does not say no profile matched"
# an unreadable rtc0 and no LocalRTC are shown, not hidden
setup_rock64
rm "${SCA_APPLIANCE_ROOT}/sys/class/rtc/rtc0/since_epoch" "$stub_state/local_rtc"
sca appliance info > "${HOME}/out" 2>&1 || fail "unreadable rtc0: info exited non-zero"
for expected in 'LocalRTC=unknown' 'rtc0 since_epoch: '; do
  grep -qF -- "$expected" "${HOME}/out" || fail "unreadable rtc0: info lacks '$expected'"
done

test_done
