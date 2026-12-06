#!/bin/bash
# init sca_usb_stick --board: pc, the default, builds the ubuntu iso as before;
# rock64 builds the sca image from the armbian image of the board; any other
# board, and the options a rock64 image does not support, fail before anything
# is downloaded.
#
# for rock64, the build runs end to end on a stand-in armbian root file system.
# the download, xz, losetup and mount are stubbed: "mounting" the image copies
# the stand-in root file system kept for it into the mount folder, unmounting
# copies it back. sudo runs every other command as the user, and apt-get
# records its options and leaves a stand-in .deb. so nothing needs root and the
# test runs offline, while every file sca puts into the image is checked.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

downloads="$HOME/.sca/downloads/"
image_name="Armbian_community_26.11.0-trunk.108_Rock64_resolute_current_6.18.57_minimal"
armbian_image_file="${downloads}${image_name}.img.xz"
sca_image="${downloads}${image_name}.sca.img"
rootfs="$HOME/rootfs/"
calls="$HOME/calls.log"

# run init sca_usb_stick from the built sca with the host checks, the downloads
# and the image tools stubbed out. every stubbed call is logged
# shellcheck disable=SC2317 # the stubs are called by sca
init_sca_usb_stick() {
  (
    # shellcheck source=/dev/null
    . "${SCA}"
    check_build_host_ubuntu_version() { :; }
    check_iso_image_tools() { echo "check_iso_image_tools $*" >> "${calls}"; }
    check_sca_to_ship() { :; }
    download_ubuntu_image() { echo "download_ubuntu_image $*" >> "${calls}"; return 1; }
    download_armbian_image() {
      echo "download_armbian_image $*" >> "${calls}"
      echo "${armbian_image_file}"
    }
    xz() { cat "$2"; }
    # records its arguments, and writes the output file unless DTC_FAILS
    dtc() {
      echo "dtc $*" >> "${calls}"
      [ -n "${DTC_FAILS}" ] && return 1
      local output=''
      while [ $# -gt 0 ]; do
        [ "$1" = -o ] && output=$2
        shift
      done
      echo "compiled overlay" > "${output}"
    }
    sleep() { :; }
    lsblk() { echo "NAME TRAN RM SIZE MODEL"; }
    sudo() {
      case "$1" in
        losetup )
          echo "sudo $*" >> "${calls}"
          [ "$2" = -d ] || echo /dev/loop7
          ;;
        mount )
          echo "sudo $*" >> "${calls}"
          cp -R "${rootfs}." "${!#}"
          ;;
        umount )
          echo "sudo $*" >> "${calls}"
          rm -rf "${rootfs}" && cp -R "$2" "${rootfs}" && rm -rf "${2:?}"/*
          ;;
        apt-get )
          echo "sudo $*" >> "${calls}"
          local option
          for option in "$@"; do
            [[ "${option}" == Dir::Cache::archives=* ]] && \
              touch "${option#Dir::Cache::archives=}pcscd_2.4.1-1_arm64.deb"
          done
          return 0
          ;;
        * ) "$@" ;;
      esac
    }
    sca init sca_usb_stick "$@"
  )
}

# reset - a stand-in armbian image and root file system, and no sca image. its
# first-login wizard is armed as on armbian 26.11.0-trunk.137: the marker, the
# getty autologin drop-ins, root with the initial password not expired, and
# /etc/default/locale a link to ../locale.conf. the timezone is another zone,
# as a wizard run leaves it. its boot/armbianEnv.txt and i2c0 overlay are as
# in trunk.137
reset() {
  rm -rf "${downloads}" "${rootfs}" "${calls}" "$HOME/.sca/armbian_image"
  mkdir -p "${downloads}" "${rootfs}etc/default" "${rootfs}var/lib/dpkg" "${rootfs}root" \
    "${rootfs}etc/systemd/system/getty@.service.d" "${rootfs}etc/systemd/system/serial-getty@.service.d" \
    "${rootfs}boot/dtb/rockchip/overlay"
  echo "not really an armbian image" > "${armbian_image_file}"
  echo "BOARD=rock64" > "${rootfs}etc/armbian-release"
  printf 'ENABLED=true\nSIZE=50M\n' > "${rootfs}etc/default/armbian-ramlog"
  # an rtc in local time, as found on the first boot of the rock64 (#241)
  printf '0.0 0 0.0\n0\nLOCAL\n' > "${rootfs}etc/adjtime"
  printf 'Package: openssl\nStatus: install ok installed\n' > "${rootfs}var/lib/dpkg/status"
  touch "${rootfs}root/.not_logged_in_yet"
  # shellcheck disable=SC2016 # the drop-ins' own $TERM
  printf '[Service]\nExecStart=-/sbin/agetty --noissue --autologin root %%I $TERM\n' \
    > "${rootfs}etc/systemd/system/getty@.service.d/override.conf"
  # shellcheck disable=SC2016
  printf '[Service]\nExecStart=-/usr/lib/armbian/armbian-autologin-agetty %%I $TERM\n' \
    > "${rootfs}etc/systemd/system/serial-getty@.service.d/override.conf"
  printf 'root:%s:20777:0:99999:7:::\ndaemon:*:20776:0:99999:7:::\n' "${root_hash}" > "${rootfs}etc/shadow"
  ln -s /usr/share/zoneinfo/Pacific/Niue "${rootfs}etc/localtime"
  echo "Pacific/Niue" > "${rootfs}etc/timezone"
  printf 'LANGUAGE=en_US.UTF-8\nLANG=en_US.UTF-8\n' > "${rootfs}etc/locale.conf"
  ln -s ../locale.conf "${rootfs}etc/default/locale"
  # as in trunk.137: no overlays= or user_overlays=, and the bus overlays named
  # without the rk3328- of older images
  printf 'verbosity=1\nbootlogo=false\nconsole=both\noverlay_prefix=rockchip-rk3328\nrootdev=UUID=0b2a\nrootfstype=ext4\n' \
    > "${rootfs}boot/armbianEnv.txt"
  echo "armbian's i2c0 overlay" > "${rootfs}boot/dtb/rockchip/overlay/rockchip-rk3328-i2c0.dtbo"
}

# expect_rtc_failure MESSAGE - the rock64 build fails and says MESSAGE, leaving
# nothing attached, mounted or partial
expect_rtc_failure() {
  local message=$1
  local output
  rm -f "${calls}"
  output="$(init_sca_usb_stick -y --board rock64 2>&1)" && fail "rock64 built: expected '${message}'"
  [[ "${output}" == *"${message}"* ]] || fail "expected '${message}', got: ${output}"
  assert_eq "$(grep -c '^sudo losetup --find' "${calls}")" "$(grep -c '^sudo losetup -d' "${calls}")" \
    "${message}: loop devices attached and detached"
  assert_eq "$(grep -c '^sudo mount' "${calls}")" "$(grep -c '^sudo umount' "${calls}")" \
    "${message}: mounts and unmounts"
  [ -e "${sca_image}" ] || [ -e "${sca_image}.part" ] && fail "${message}: image left"
}
# a yescrypt hash, of no password anybody uses
# shellcheck disable=SC2016 # a literal hash
root_hash='$y$j9T$c2NhdGVzdHNhbHQ$9ZbqJ3Xz4yM0b6p1oQe8nVfS2tLdWcKuR7hAiGxE5s1'

# expect_error MESSAGE ARGS... - init sca_usb_stick ARGS fails and says MESSAGE,
# downloading nothing
expect_error() {
  local message=$1; shift
  local output
  rm -f "${calls}"
  output="$(init_sca_usb_stick "$@" 2>&1)" && fail "expected failure: $*"
  [[ "${output}" == *"${message}"* ]] || fail "expected '${message}' from $*, got: ${output}"
  grep -q "^download" "${calls}" 2>/dev/null && fail "$*: downloaded before failing"
}

sca config create all >/dev/null 2>&1 || fail "config create all"

# the help covers --board
output="$(sca init sca_usb_stick --help 2>&1)"
[[ "${output}" == *"--board <board>"* ]] || fail "help: no --board"
[[ "${output}" == *"rock64"* ]] || fail "help: no rock64"

# bash completion offers the boards after --board, and the version id after it
# complete WORDS... - prints the completion of the last word
complete_words() {
  (
    # shellcheck source=/dev/null
    . <(sca completion bash)
    COMP_WORDS=("$@")
    COMP_CWORD=$((${#COMP_WORDS[@]} - 1))
    COMPREPLY=()
    _sca_complete
    echo "${COMPREPLY[*]}"
  )
}
assert_eq "pc rock64" "$(complete_words sca init sca_usb_stick --board '')" "completion: boards"
assert_eq "26.04-resolute" "$(complete_words sca init sca_usb_stick -y --board rock64 '')" \
  "completion: version id after the board"

# unknown boards fail, listing the supported ones
expect_error "unknown board 'rockpro64'. the supported boards are: pc rock64." --board rockpro64
expect_error "unknown board 'PC'" -b PC

# the options a rock64 image does not support fail, saying why
expect_error "--test-image is not supported with --board rock64. sca test boots the test image in qemu-system-x86_64" \
  --board rock64 --test-image
expect_error "--include-apt-mirror is not supported with --board rock64" --board rock64 -i
# the release check still applies
expect_error "unsupported ubuntu version id '24.04-noble'" --board rock64 24.04-noble

# no --board, and --board pc, build the ubuntu iso
for args in "" "--board pc" "-b pc" "--board=pc"; do
  rm -f "${calls}"
  # shellcheck disable=SC2086 # split the options
  init_sca_usb_stick ${args} >/dev/null 2>&1
  grep -q "^download_ubuntu_image " "${calls}" || fail "'${args}': no ubuntu download"
  grep -q "^download_armbian_image " "${calls}" && fail "'${args}': armbian download"
  grep -qx "check_iso_image_tools false pc" "${calls}" || fail "'${args}': pc tools not checked"
done

# --board rock64: built from the armbian image
reset
# files staged by an earlier pc run kept with -s, which must not reach the image
mkdir -p "$HOME/.sca/live_filesystem/opt/sca/packages" "$HOME/.sca/live_filesystem/opt/sca/test"
touch "$HOME/.sca/live_filesystem/opt/sca/packages/foo_amd64.deb" \
  "$HOME/.sca/live_filesystem/opt/sca/test/stale"
# no -y: an arm board always gets the yubikey tools (#393)
output="$(init_sca_usb_stick --board rock64 2>&1)" || fail "rock64 build failed: ${output}"
grep -qx "download_armbian_image rock64 resolute ${downloads}" "${calls}" || \
  fail "rock64: armbian image not downloaded: $(cat "${calls}")"
grep -q "^download_ubuntu_image " "${calls}" && fail "rock64: ubuntu download"
grep -qx "check_iso_image_tools false rock64" "${calls}" || fail "rock64: tools not checked"
assert_file_exists "${sca_image}" "rock64: no sca image"
[ -e "${sca_image}.part" ] && fail "rock64: partial image left"
assert_eq "$(printf 'yubikey_support=true\ninclude_apt_mirror=false\nexclude_pkcs11_support=false\nsca_sha256=%s' \
  "$(sha256sum "${SCA}" | cut -d ' ' -f 1)")" \
  "$(cat "${sca_image}.options" 2>/dev/null)" "rock64: options file"
assert_eq "not really an armbian image" "$(cat "${sca_image}" 2>/dev/null)" \
  "rock64: the sca image is not the decompressed armbian image"
# nothing left attached or mounted
assert_eq "$(grep -c '^sudo losetup --find' "${calls}")" "$(grep -c '^sudo losetup -d' "${calls}")" \
  "rock64: loop devices attached and detached"
assert_eq "$(grep -c '^sudo mount' "${calls}")" "$(grep -c '^sudo umount' "${calls}")" \
  "rock64: mounts and unmounts"
grep -q "^sudo mount -t ext4 /dev/loop7p1 " "${calls}" || fail "rock64: root partition 1 not mounted"
# the packages are resolved for arm64 from ports.ubuntu.com, against the
# image's dpkg status
grep "^sudo apt-get .* install " "${calls}" | grep -q "APT::Architecture=arm64" || \
  fail "rock64: packages not downloaded for arm64: $(grep apt-get "${calls}")"
grep "^sudo apt-get .* install " "${calls}" | grep -q "Dir::Etc::SourceList=/dev/null" || \
  fail "rock64: host apt sources used"
grep "^sudo apt-get .* install " "${calls}" | grep -q " yubico-piv-tool yubikey-manager " || \
  fail "rock64 without -y: yubikey tools not bundled: $(grep apt-get "${calls}")"
apt_options="$(
  # shellcheck source=/dev/null
  . "${SCA}"
  get_armbian_apt_options rock64 resolute "$HOME/apt/"
)"
[[ "${apt_options}" == *"-o APT::Architectures=arm64"* ]] || fail "rock64: apt options: ${apt_options}"
[[ "${apt_options}" == *"-o Dir::Etc::SourceParts=$HOME/apt/sources.list.d"* ]] || \
  fail "rock64: apt sources not kept apart: ${apt_options}"
assert_eq "Types: deb
URIs: http://ports.ubuntu.com/ubuntu-ports/
Suites: resolute resolute-security resolute-updates
Components: main restricted universe
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg" \
  "$(cat "$HOME/apt/sources.list.d/ubuntu-ports.sources")" "rock64: ports sources"
# what sca put into the image
assert_file_exists "${rootfs}opt/sca/bin/sca" "rock64: sca"
cmp -s "${SCA}" "${rootfs}opt/sca/bin/sca" || fail "rock64: the sca is not the running sca"
grep -qx "sca_sha256=$(sha256sum "${SCA}" | cut -d ' ' -f 1)" "${rootfs}opt/sca/build-info" 2>/dev/null || \
  fail "rock64: no build-info for the running sca"
assert_file_exists "${rootfs}etc/profile.d/sca.sh" "rock64: first login installer"
grep -q "/opt/sca/bin/sca -d install --air-gapped --yubikey-support" "${rootfs}etc/profile.d/sca.sh" || \
  fail "rock64: the first login installer does not install sca"
grep -q "sca test" "${rootfs}etc/profile.d/sca.sh" && fail "rock64: test commands in a regular image"
assert_file_exists "${rootfs}opt/sca/packages/pcscd_2.4.1-1_arm64.deb" "rock64: arm64 packages"
[ -e "${rootfs}opt/sca/packages/foo_amd64.deb" ] && fail "rock64: stale amd64 package in the image"
[ -e "${rootfs}opt/sca/test/stale" ] && fail "rock64: stale staged file in the image"
assert_file_exists "${rootfs}etc/ssl/sca/sca.config" "rock64: sca configuration"
assert_file_exists "${rootfs}etc/bash_completion.d/sca" "rock64: sca completion"
assert_file_exists "${rootfs}etc/armbian-release" "rock64: the image's own files"
for unit in fake-hwclock-load.service fake-hwclock-save.service fake-hwclock-save.timer; do
  assert_eq "/dev/null" "$(readlink "${rootfs}etc/systemd/system/${unit}")" "rock64: ${unit} masked"
done
assert_eq "$(printf '[Journal]\nStorage=persistent\nSystemMaxUse=64M\nSystemMaxFileSize=8M')" \
  "$(cat "${rootfs}etc/systemd/journald.conf.d/zz-sca-appliance.conf" 2>/dev/null)" \
  "rock64: persistent journal"
assert_eq "$(printf 'ENABLED=false\nSIZE=50M')" "$(cat "${rootfs}etc/default/armbian-ramlog")" \
  "rock64: armbian-ramlog disabled"
# no network wait at boot
for unit in systemd-networkd-wait-online.service NetworkManager-wait-online.service; do
  assert_eq "/dev/null" "$(readlink "${rootfs}etc/systemd/system/${unit}")" "rock64: ${unit} masked"
done
# the first-login wizard is disarmed, and nothing logs root in by itself
for file in root/.not_logged_in_yet etc/systemd/system/getty@.service.d/override.conf \
    etc/systemd/system/serial-getty@.service.d/override.conf; do
  [ -e "${rootfs}${file}" ] && fail "rock64: ${file} left in the image"
done
# root keeps the image's password, expired, so the first login must change it
assert_eq "$(printf 'root:%s:0:0:99999:7:::\ndaemon:*:20776:0:99999:7:::' "${root_hash}")" \
  "$(cat "${rootfs}etc/shadow")" "rock64: root password expired"
[[ "${output}" == *"${root_hash}"* ]] && fail "rock64: root's password hash printed"
# the timezone and the locale are fixed
assert_eq "/usr/share/zoneinfo/Etc/UTC" "$(readlink "${rootfs}etc/localtime")" "rock64: localtime"
assert_eq "Etc/UTC" "$(cat "${rootfs}etc/timezone")" "rock64: timezone"
assert_eq "LANG=C.UTF-8" "$(cat "${rootfs}etc/default/locale")" "rock64: locale"
assert_eq "../locale.conf" "$(readlink "${rootfs}etc/default/locale")" "rock64: /etc/default/locale link"
# the rtc bring-up of docs/air-gapped-appliance.md 4.1 (#392): i2c0 enabled,
# the alias overlay compiled on this host and enabled, the image's own lines
# kept
grep -q "^dtc -@ -q -I dts -O dtb -o .*ds3231.dtbo .*ds3231.dts$" "${calls}" || \
  fail "rock64: rtc overlay not compiled: $(grep '^dtc' "${calls}")"
assert_eq "compiled overlay" "$(cat "${rootfs}boot/overlay-user/ds3231.dtbo" 2>/dev/null)" \
  "rock64: rtc overlay in boot/overlay-user"
assert_eq "$(printf 'verbosity=1\nbootlogo=false\nconsole=both\noverlay_prefix=rockchip-rk3328\nrootdev=UUID=0b2a\nrootfstype=ext4\noverlays=i2c0\nuser_overlays=ds3231')" \
  "$(cat "${rootfs}boot/armbianEnv.txt")" "rock64: armbianEnv.txt"
# the rtc holds utc, replacing what the image had
assert_eq "$(printf '0.0 0 0.0\n0\nUTC')" "$(cat "${rootfs}etc/adjtime" 2>/dev/null)" "rock64: rtc in utc"
# the write instructions: the medium the board boots, the usb prerequisite,
# and never a concrete device
[[ "${output}" == *"written: ${sca_image}"* ]] || fail "rock64: image not named: ${output}"
[[ "${output}" == *"rock64 boots this image from a microSD card as written"* ]] || \
  fail "rock64: boot medium not named: ${output}"
[[ "${output}" == *"docs/usb-boot-on-arm.md"* ]] || fail "rock64: usb boot doc not named: ${output}"
[[ "${output}" == *"sudo dd bs=4M if=${sca_image} of=/dev/sdX conv=fdatasync"* ]] || \
  fail "rock64: no dd to /dev/sdX: ${output}"
printf '%s\n' "${output}" | grep -E '/dev/(sd[a-z]|mmcblk[0-9])' | grep -qvE '/dev/sdX' && \
  fail "rock64: concrete device named: ${output}"
[ -d "$HOME/.sca/live_filesystem" ] && fail "rock64: intermediary files left"

# the build prints the one-time clock set and verify as the next steps
[[ "${output}" == *"after the first boot, and before the enclosure is closed, set the clock once,"* ]] || \
  fail "rock64: no one-time clock set: ${output}"
[[ "${output}" == *"sudo timedatectl set-time 'YYYY-MM-DD HH:MM:SS UTC'"* ]] || fail "rock64: no set-time: ${output}"
[[ "${output}" == *"sudo sca appliance verify"* ]] || fail "rock64: no verify: ${output}"

# a second run reuses the image built with the same options, -y or not, as
# rock64 always has the yubikey tools, and refuses one asked with others
rm -f "${calls}"
output="$(init_sca_usb_stick -y --board rock64 2>&1)" || fail "rock64 reuse failed: ${output}"
[[ "${output}" == *"the image ${sca_image} already exists"* ]] || fail "rock64: not reused: ${output}"
grep -q "^sudo losetup" "${calls}" && fail "rock64 reuse: image attached"
expect_rebuild="$(init_sca_usb_stick -x --board rock64 2>&1)" && fail "rock64: reused with other options"
[[ "${expect_rebuild}" == *"was not built with the requested options"* ]] || \
  fail "rock64: no options mismatch: ${expect_rebuild}"

# an image without an armbian root file system on partition 1 is refused, and
# left neither attached nor mounted
reset
rm "${rootfs}etc/armbian-release"
output="$(init_sca_usb_stick --board rock64 2>&1)" && fail "rock64: a non-armbian image was used"
[[ "${output}" == *"does not have the expected layout"* ]] || fail "rock64 layout: ${output}"
assert_eq "$(grep -c '^sudo mount' "${calls}")" "$(grep -c '^sudo umount' "${calls}")" \
  "rock64 layout: mounts and unmounts"
grep -q "^sudo losetup -d /dev/loop7" "${calls}" || fail "rock64 layout: loop device not detached"
[ -e "${sca_image}" ] || [ -e "${sca_image}.part" ] && fail "rock64 layout: image left"

# root without a usable password: with the wizard disarmed nobody could log
# in, so the build fails and leaves no image
# shellcheck disable=SC2016 # a literal locked hash
for locked in '*' '!' '!$y$j9T$abc' ''; do
  reset
  printf 'root:%s:20777:0:99999:7:::\n' "${locked}" > "${rootfs}etc/shadow"
  output="$(init_sca_usb_stick -y --board rock64 2>&1)" && fail "rock64: built with root password '${locked}'"
  [[ "${output}" == *"root has no usable password"* ]] || fail "rock64 root '${locked}': ${output}"
  [ -e "${sca_image}" ] || [ -e "${sca_image}.part" ] && fail "rock64 root '${locked}': image left"
  assert_eq "$(grep -c '^sudo mount' "${calls}")" "$(grep -c '^sudo umount' "${calls}")" \
    "rock64 root '${locked}': mounts and unmounts"
done

# existing overlays= and user_overlays= lists are extended, never duplicated
reset
printf 'overlays=foo\nuser_overlays=ds3231\n' >> "${rootfs}boot/armbianEnv.txt"
output="$(init_sca_usb_stick -y --board rock64 2>&1)" || fail "rock64 with overlays: ${output}"
assert_eq "$(printf 'verbosity=1\nbootlogo=false\nconsole=both\noverlay_prefix=rockchip-rk3328\nrootdev=UUID=0b2a\nrootfstype=ext4\noverlays=foo i2c0\nuser_overlays=ds3231')" \
  "$(cat "${rootfs}boot/armbianEnv.txt")" "rock64: existing overlay lists"
for unit in fake-hwclock-load.service fake-hwclock-save.service fake-hwclock-save.timer; do
  assert_eq "/dev/null" "$(readlink "${rootfs}etc/systemd/system/${unit}")" "rock64 with overlays: ${unit} masked"
done

# the build fails, and leaves nothing behind, when the bring-up cannot be done:
# armbian renamed the i2c0 overlay (u-boot would silently ignore overlays=i2c0)
reset
rm "${rootfs}boot/dtb/rockchip/overlay/rockchip-rk3328-i2c0.dtbo"
expect_rtc_failure "the image has no boot/dtb/*/overlay/rockchip-rk3328-i2c0.dtbo, the armbian overlay that enables i2c-0"
# no armbianEnv.txt
reset
rm "${rootfs}boot/armbianEnv.txt"
expect_rtc_failure "the image has no boot/armbianEnv.txt"
# dtc fails
reset
DTC_FAILS=1 expect_rtc_failure "could not compile the rtc overlay"
# a profile rtc_method the build does not know
reset
output="$(
  # shellcheck source=/dev/null
  . "${SCA}"
  # shellcheck disable=SC2317 # called by get_armbian_rtc_method
  appliance_platform_profiles() { printf '[rock64]\nrtc=i2c-ds3231\nrtc_method=dt_overlay_magic\ni2c_bus=i2c-0\n'; }
  get_armbian_rtc_method rock64 2>&1
)" && fail "unknown rtc_method accepted"
[[ "${output}" == *"rtc_method=dt_overlay_magic, which sca init sca_usb_stick does not know"* ]] || \
  fail "unknown rtc_method: ${output}"
# a board whose profile declares no ds3231 needs no bring-up
output="$(
  # shellcheck source=/dev/null
  . "${SCA}"
  get_armbian_rtc_method x86
)" || fail "x86 rtc_method failed"
assert_eq "" "${output}" "no rtc bring-up for rtc=builtin"

# the overlay sca compiles is the one docs/air-gapped-appliance.md 4.1 shows
doc_dts="$(awk '/^```dts$/ { in_dts = 1; next } in_dts && /^```$/ { exit } in_dts' \
  "$(dirname "$0")/../docs/air-gapped-appliance.md")"
[ -n "${doc_dts}" ] || fail "no dts block in docs/air-gapped-appliance.md"
sca_dts="$(
  # shellcheck source=/dev/null
  . "${SCA}"
  get_armbian_rtc_overlay_dts rock64
)"
assert_eq "${doc_dts}" "${sca_dts}" "the rtc overlay differs from docs/air-gapped-appliance.md 4.1"
# and, where dtc is installed, it compiles to the aliases of the rock64 v2.0
if command -v dtc > /dev/null; then
  printf '%s\n' "${sca_dts}" > "$HOME/ds3231.dts"
  dtc -@ -q -I dts -O dtb -o "$HOME/ds3231.dtbo" "$HOME/ds3231.dts" || fail "the rtc overlay does not compile"
  decompiled="$(dtc -q -I dtb -O dts "$HOME/ds3231.dtbo")"
  [[ "${decompiled}" == *'rtc0 = "/i2c@ff150000/rtc@68";'* ]] || fail "compiled overlay: ${decompiled}"
  [[ "${decompiled}" == *'compatible = "maxim,ds3231";'* ]] || fail "compiled overlay: ${decompiled}"
  [[ "${decompiled}" == *trickle* ]] && fail "compiled overlay turns the trickle charger on"
else
  echo "  skipped: compiling the rtc overlay (no dtc on this host)"
fi

test_done
