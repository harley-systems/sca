#!/bin/bash
# make check-appliance (tests/integration/appliance_qemu.sh), offline: with
# qemu or its firmware missing it fails at once, exit 2, naming the packages
# qemu-system-arm and qemu-efi-aarch64, before docker is touched; and each of
# its checks fails, naming itself, on the fault it is meant to catch. a check
# that cannot fail proves nothing (#142, #152).
#
# the checks are run with the guest stubbed: guest() answers from a table
# instead of running ssh. the real boot is make check-appliance itself.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

harness="$(dirname "${tests_dir}")/tests/integration/appliance_qemu.sh"
bin="$HOME/bin"
mkdir -p "${bin}"
# stub TOOL... - a tool in ${bin} that logs its call and succeeds
stub() {
  local tool
  for tool in "$@"; do
    printf '#!/bin/bash\necho "%s $*" >> "%s"\n' "${tool}" "$HOME/calls.log" > "${bin}/${tool}"
    chmod +x "${bin}/${tool}"
  done
}
ln -s "$(command -v dirname)" "${bin}/dirname"
stub docker sudo
# run_harness VAR=VALUE... - runs the harness with only ${bin} on the PATH
run_harness() {
  env -i HOME="$HOME" PATH="${bin}" UBUNTU_VERSION_ID=26.04-resolute "$@" \
    "$(command -v bash)" "${harness}" > "$HOME/out" 2>&1
}

# no qemu: exit 2 at once, naming both packages and the install line
SECONDS=0
run_harness APPLIANCE_QEMU_EFI="$HOME/none/QEMU_EFI.fd"
assert_eq 2 "$?" "no qemu: exit status"
for expected in qemu-system-arm qemu-efi-aarch64 "sudo apt install qemu-system-arm qemu-efi-aarch64" \
    "not found: qemu-system-aarch64 $HOME/none/QEMU_EFI.fd"; do
  grep -qF -- "${expected}" "$HOME/out" || fail "no qemu: lacks '${expected}': $(cat "$HOME/out")"
done
[ -s "$HOME/calls.log" ] && fail "no qemu: docker or sudo used: $(cat "$HOME/calls.log")"
[ ${SECONDS} -lt 10 ] || fail "no qemu: took ${SECONDS}s"

# qemu but no firmware: the same, naming the firmware
stub qemu-system-aarch64
run_harness APPLIANCE_QEMU_EFI="$HOME/none/QEMU_EFI.fd"
assert_eq 2 "$?" "no firmware: exit status"
grep -qF "qemu-system-arm and qemu-efi-aarch64. not found: $HOME/none/QEMU_EFI.fd" "$HOME/out" || \
  fail "no firmware: not named: $(cat "$HOME/out")"
[ -s "$HOME/calls.log" ] && fail "no firmware: docker or sudo used"

# the other tools are named too
touch "$HOME/QEMU_EFI.fd"
run_harness APPLIANCE_QEMU_EFI="$HOME/QEMU_EFI.fd"
assert_eq 2 "$?" "no ssh: exit status"
grep -qF "needs ssh ssh-keygen debugfs e2fsck partx timeout" "$HOME/out" || \
  fail "no ssh: tools not named: $(cat "$HOME/out")"
# an unknown fault, and a missing image, are setup errors
stub ssh ssh-keygen debugfs e2fsck partx timeout
run_harness APPLIANCE_QEMU_EFI="$HOME/QEMU_EFI.fd" APPLIANCE_FAULT=rtc
assert_eq 2 "$?" "unknown fault: exit status"
grep -qF "APPLIANCE_FAULT='rtc': it is wizard or local-rtc" "$HOME/out" || fail "unknown fault: $(cat "$HOME/out")"
run_harness APPLIANCE_QEMU_EFI="$HOME/QEMU_EFI.fd" APPLIANCE_IMAGE="$HOME/none.sca.img"
assert_eq 2 "$?" "missing image: exit status"
grep -qF "APPLIANCE_IMAGE=$HOME/none.sca.img: no such file" "$HOME/out" || fail "missing image: $(cat "$HOME/out")"
[ -s "$HOME/calls.log" ] && fail "setup errors: docker or sudo used: $(cat "$HOME/calls.log")"

################################################################################
# the checks, with the guest stubbed. guest COMMAND answers from
# $HOME/guest/<command>, a file whose first line is the exit status and the
# rest the output; a command with no file fails
mkdir -p "$HOME/guest"
# answer STATUS OUTPUT COMMAND - what the guest answers to COMMAND
answer() {
  printf '%s\n%s' "$1" "$2" > "$HOME/guest/$(printf '%s' "$3" | md5sum | cut -d ' ' -f 1)"
}
# check FUNCTION [ARGS...] - runs a check of the harness in a subshell, its
# PASS/FAIL/SKIP lines in $HOME/out
# shellcheck disable=SC2317 # the stub is called by the harness
check() {
  (
    # shellcheck source=tests/integration/appliance_qemu.sh
    . "${harness}"
    guest() {
      local file
      file="$HOME/guest/$(printf '%s' "$*" | md5sum | cut -d ' ' -f 1)"
      [ -f "${file}" ] || return 1
      tail -n +2 "${file}"
      return "$(head -n 1 "${file}")"
    }
    work="$HOME"
    sca_script="${SCA}"
    "$@"
  ) > "$HOME/out" 2>&1
}
# expect LINE - the last check printed LINE
expect() {
  grep -qxF -- "$1" "$HOME/out" || fail "expected '$1', got: $(cat "$HOME/out")"
}
expect_no_fail() {
  grep -q '^FAIL' "$HOME/out" && fail "unexpected failure: $(cat "$HOME/out")"
}

# rtc (#241): LocalRTC=no passes, yes fails
answer 0 no "timedatectl show -p LocalRTC --value"
check check_local_rtc
expect "PASS: rtc: timedatectl reports RTC in local TZ: no"
answer 0 yes "timedatectl show -p LocalRTC --value"
check check_local_rtc
expect "FAIL: rtc: timedatectl reports LocalRTC=yes, not no: the rtc holds local time (#241)"

# network wait (#242): masked or absent passes, enabled fails naming the unit
answer 0 masked "systemctl is-enabled -- systemd-networkd-wait-online.service"
answer 1 "Failed to get unit file state for NetworkManager-wait-online.service: No such file or directory" \
  "systemctl is-enabled -- NetworkManager-wait-online.service"
check check_network_wait
expect "PASS: network wait: systemd-networkd-wait-online.service NetworkManager-wait-online.service masked or absent"
answer 0 enabled "systemctl is-enabled -- systemd-networkd-wait-online.service"
check check_network_wait
expect "FAIL: network wait: the boot waits for a network: systemd-networkd-wait-online.service is enabled"

# the wizard's files (#242)
answer 0 absent "if sudo -n test -e /root/.not_logged_in_yet; then echo present; else echo absent; fi"
answer 0 "[Service]
ExecStart=-/sbin/agetty -o '-p -- \\\\u' --noclear - \$TERM" "systemctl cat getty@tty1.service serial-getty@ttyAMA0.service"
check check_wizard_files
expect "PASS: wizard: no /root/.not_logged_in_yet"
expect "PASS: wizard: no getty logs root in automatically"
answer 0 present "if sudo -n test -e /root/.not_logged_in_yet; then echo present; else echo absent; fi"
answer 0 "[Service]
ExecStart=
ExecStart=-/sbin/agetty --noissue --autologin root %I \$TERM" "systemctl cat getty@tty1.service serial-getty@ttyAMA0.service"
check check_wizard_files
expect "FAIL: wizard: /root/.not_logged_in_yet is there, so armbian's first-login wizard runs at the first root login"
grep -q "^FAIL: wizard: a getty logs root in automatically: .*--autologin root" "$HOME/out" || \
  fail "autologin not caught: $(cat "$HOME/out")"
# no answer from the guest (ssh lost) fails both, never passes them (#142)
rm -f "$HOME/guest/"*
check check_wizard_files
expect "FAIL: wizard: could not look for /root/.not_logged_in_yet in the guest"
expect "FAIL: wizard: could not read the getty units of the guest"

# the time zone and locale fixed in the image
answer 0 Etc/UTC "timedatectl show -p Timezone --value"
answer 0 C.UTF-8 "sed -n s/^LANG=//p /etc/locale.conf"
check check_timezone_and_locale
expect "PASS: timezone: Etc/UTC"
expect "PASS: locale: LANG=C.UTF-8 in /etc/locale.conf"
answer 0 Europe/Berlin "timedatectl show -p Timezone --value"
answer 0 '"en_US.UTF-8"' "sed -n s/^LANG=//p /etc/locale.conf"
check check_timezone_and_locale
expect "FAIL: timezone: Europe/Berlin, not Etc/UTC"
expect "FAIL: locale: LANG=en_US.UTF-8 in /etc/locale.conf, not C.UTF-8"

# the serial console: a login prompt and nothing of the wizard passes; root
# logged in automatically, the wizard, the locale list or tzselect fail,
# terminal escapes or not
console="$HOME/console.log"
printf 'Armbian 26.11.3 Resolute ttyAMA0\r\n\r\nuefi-arm64 login: ' > "${console}"
check check_console "${console}"
expect "PASS: console: a login prompt on the serial console"
expect "PASS: console: no automatic root login"
expect "PASS: console: no first-login wizard"
expect "PASS: console: no locale list"
expect "PASS: console: no tzselect"
expect_no_fail
printf 'uefi-arm64 login: root (automatic login)\r\n\e[0;31mWaiting for system to finish booting\e[0m\r\nCreate root \e[1mpassword\e[0m: ' > "${console}"
check check_console "${console}"
expect "FAIL: console: root is logged in automatically on the serial console"
expect "FAIL: console: the first-login wizard shows: 'Waiting for system to finish booting', 'Create root password'"
expect "PASS: console: no locale list"
printf 'login: \nAt your location, more locales are possible\nPlease identify a location\n' > "${console}"
check check_console "${console}"
expect "FAIL: console: the locale list shows: 'At your location, more locales are possible'"
expect "FAIL: console: the tzselect shows: 'Please identify a location'"
: > "${console}"
check check_console "${console}"
expect "FAIL: console: no login prompt on the serial console, so it cannot show what the wizard does"

# sca appliance verify: passes only on exit 0 with no FAIL row, names the
# failed rows, and says what was skipped was not checked
verify_command="sudo -n /opt/sca/bin/sca appliance verify"
table() {
  echo "profile uefi-arm64 is a QEMU test platform: a pass here does not verify a board"
  printf '  %-9s %-40s %s\n' boot "no boot preparation" n/a root "/dev/sda2 on sda, transport: usb" ok \
    rtc "rtc-efi rtc-efi.0 is rtc0, hctosys=1" ok clock "NTP=no NTPSynchronized=no" ok \
    hwclock "fake-hwclock-load.service masked" "$1" "power cut" "first boot, no previous boot" skipped
}
answer 0 "$(table ok)" "${verify_command}"
check check_verify
expect "PASS: verify: detected the uefi-arm64 profile, and says a pass verifies no board"
expect "PASS: verify: sca appliance verify passes"
expect "NOTE: the verify row 'power cut' was skipped: it was not checked"
expect_no_fail
answer 1 "$(table FAIL)" "${verify_command}"
check check_verify
expect "FAIL: verify: sca appliance verify exited 1, failed rows: hwclock: fake-hwclock-load.service masked: FAIL"
answer 0 "profile rock64 ...
$(table ok | tail -n +2)" "${verify_command}"
check check_verify
expect "FAIL: verify: did not detect the uefi-arm64 profile: profile rock64 ..."

# verify catches a fault injected in the guest: only when its row fails and
# verify exits non-zero; a row that does not exist, or did not pass before,
# is a SKIP, never a PASS
# shellcheck disable=SC2317 # called by check
catches() {
  # shellcheck disable=SC2034 # read by verify_catches
  baseline_output="$(table ok)"
  verify_catches hwclock "fake-hwclock unmasked" "apply" "revert"
}
answer 0 "" apply
answer 0 "" revert
answer 1 "$(table FAIL)" "${verify_command}"
check catches
expect "PASS: verify catches fake-hwclock unmasked: the 'hwclock' row fails and verify exits 1"
answer 0 "$(table ok)" "${verify_command}"
check catches
expect "FAIL: verify misses fake-hwclock unmasked: the 'hwclock' row is ok, verify exits 0"
answer 1 "" apply
check catches
expect "FAIL: verify catches fake-hwclock unmasked: could not inject it (apply)"
check verify_catches firstboot "an armed first-login wizard" apply revert
expect "SKIP: verify catches an armed first-login wizard: this sca has no 'firstboot' row"
# shellcheck disable=SC2317 # called by check
missing_row() {
  # shellcheck disable=SC2034 # read by verify_catches
  baseline_output="$(table FAIL)"
  verify_catches hwclock "fake-hwclock unmasked" apply revert
}
check missing_row
expect "SKIP: verify catches fake-hwclock unmasked: the 'hwclock' row is FAIL without the fault, so the fault would prove nothing"

test_done
