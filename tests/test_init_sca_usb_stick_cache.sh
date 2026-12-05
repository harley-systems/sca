#!/bin/bash
# init sca_usb_stick: a cached sca iso image is reused only when it was built
# with the options asked for. otherwise the run fails, so a stick is never
# written from an image missing what the user requested.
#
# the original ubuntu iso and the cached sca iso are empty stand-ins, so no
# download runs. the reuse cases either reuse or fail before a build; the build
# cases stub the iso extraction, the staging and create_live_iso. the build
# host, tools and download checks are stubbed, so the test runs on any host
# and offline.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

downloads="$HOME/.sca/downloads"
original_iso="${downloads}/ubuntu-26.04.1-desktop-amd64.iso"
iso="${downloads}/ubuntu-26.04.1-desktop-amd64.sca.iso"

# run init sca_usb_stick from the built sca with the host checks and the
# download stubbed out
# shellcheck disable=SC2317 # the stubs are called by sca
init_sca_usb_stick() {
  (
    # shellcheck source=/dev/null
    . "${SCA}"
    check_build_host_ubuntu_version() { :; }
    check_iso_image_tools() { :; }
    check_sca_to_ship() { :; }
    download_ubuntu_image() { echo "${original_iso}"; }
    sca init sca_usb_stick "$@"
  )
}

sca config create all >/dev/null 2>&1 || fail "config create all"
# an older sca in ~/bin, which is not the one building the image: the cache is
# keyed on the running sca (${SCA}), never on ~/bin/sca
mkdir -p "${downloads}" "$HOME/bin" && echo "# an older sca" > "$HOME/bin/sca"
touch "${original_iso}" "${iso}"
sca_sha256="$(sha256sum "${SCA}" | cut -d ' ' -f 1)"

# options_file YUBIKEY APT_MIRROR EXCLUDE_PKCS11 [SCA_SHA256] - record what the
# image has, built by the running sca unless another hash is given
options_file() {
  printf 'yubikey_support=%s\ninclude_apt_mirror=%s\nexclude_pkcs11_support=%s\nsca_sha256=%s\n' \
    "$1" "$2" "$3" "${4:-${sca_sha256}}" > "${iso}.options"
}

# an image from before the options were recorded is never reused silently
rm -f "${iso}.options"
assert_fails init_sca_usb_stick
output="$(init_sca_usb_stick -y 2>&1)"
[[ "${output}" == *"not built with the requested options"* ]] || \
  fail "unrecorded options: no mismatch message: ${output}"
[[ "${output}" == *"sudo dd"* ]] && fail "unrecorded options: write instructions printed"

# built without yubikey support, asked with it
options_file false false false
assert_fails init_sca_usb_stick --yubikey-support
output="$(init_sca_usb_stick --yubikey-support 2>&1 >/dev/null)"
[[ "${output}" == *"built with: yubikey_support=false"* ]] || \
  fail "mismatch: stderr does not say what the image has: ${output}"
[[ "${output}" == *"requested:  yubikey_support=true"* ]] || \
  fail "mismatch: stderr does not say what was requested: ${output}"
assert_file_exists "${iso}" "mismatch: the cached image must be left alone"

# the reverse: built with yubikey support, asked without
options_file true false false
assert_fails init_sca_usb_stick

# each of the other content options counts too
options_file false false false
assert_fails init_sca_usb_stick -x
assert_fails init_sca_usb_stick -i

# matching options: reused, with the write instructions
options_file true true true
assert_succeeds init_sca_usb_stick -y -i -x
output="$(init_sca_usb_stick -y -i -x 2>&1)"
[[ "${output}" == *"already exists"* ]] || fail "match: not reused: ${output}"
[[ "${output}" == *"sudo dd bs=4M if=${iso}"* ]] || \
  fail "match: no write instructions: ${output}"

# an image built by another sca (an upgrade, or make deploy) is not reused
other_sha256="$(echo other sca | sha256sum | cut -d ' ' -f 1)"
options_file true true true "${other_sha256}"
assert_fails init_sca_usb_stick -y -i -x
output="$(init_sca_usb_stick -y -i -x 2>&1 >/dev/null)"
[[ "${output}" == *"not built with the requested options"* ]] || \
  fail "other sca: no mismatch message: ${output}"
[[ "${output}" == *"built with: "*"sca_sha256=${other_sha256}"* ]] || \
  fail "other sca: stderr does not show the image's sca: ${output}"
[[ "${output}" == *"requested: "*"sca_sha256=${sca_sha256}"* ]] || \
  fail "other sca: stderr does not show the running sca: ${output}"
[[ "${output}" == *"rm -f ${iso} ${iso}.options"* ]] || \
  fail "other sca: no command to remove the image: ${output}"
assert_file_exists "${iso}" "other sca: the cached image must be left alone"

# an options file from before the sca was recorded is not reused either
printf 'yubikey_support=true\ninclude_apt_mirror=true\nexclude_pkcs11_support=true\n' > "${iso}.options"
assert_fails init_sca_usb_stick -y -i -x
assert_file_exists "${iso}" "no sca hash: the cached image must be left alone"

# builds: the extraction, the staging and the iso creation are stubbed. sudo
# runs the command as the user. the files under the staging folder when
# patch_live_filesystem runs are recorded in ${staged}
staging="$HOME/.sca/live_filesystem/"
staged="$HOME/staged.log"
# build ARGS... - init sca_usb_stick ARGS with create_live_iso running
# create_live_iso_stub
# shellcheck disable=SC2317 # the stubs are called by sca
build() {
  (
    # shellcheck source=/dev/null
    . "${SCA}"
    check_build_host_ubuntu_version() { :; }
    check_iso_image_tools() { :; }
    check_sca_to_ship() { :; }
    download_ubuntu_image() { echo "${original_iso}"; }
    sudo() { "$@"; }
    extract_iso_image_files() { echo minimal.standard.live.squashfs; }
    patch_live_filesystem() {
      mkdir -p "$1opt/sca/bin"
      find "$1" > "${staged}"
      touch "$1opt/sca/bin/sca"
    }
    create_live_iso() { create_live_iso_stub "$@"; }
    sca init sca_usb_stick "$@"
  )
}

# files staged by an earlier run (-s, -t, or a failed run) are not built in
rm -f "${iso}" "${iso}.options" "${staged}"
mkdir -p "${staging}opt/sca/test" "${staging}opt/sca/packages"
touch "${staging}opt/sca/test/stale" "${staging}opt/sca/packages/foo_amd64.deb"
# shellcheck disable=SC2317 # called by build
create_live_iso_stub() { echo "sca iso" > "$5"; }
output="$(build -s 2>&1)" || fail "build: failed: ${output}"
assert_file_exists "${staged}" "build: patch_live_filesystem not run"
grep -q "stale\|foo_amd64.deb" "${staged}" 2>/dev/null && \
  fail "build: files from an earlier run staged: $(cat "${staged}")"
# a successful build records its options, with the running sca
assert_file_exists "${iso}" "build: no image"
assert_eq "$(printf 'yubikey_support=false\ninclude_apt_mirror=false\nexclude_pkcs11_support=false\nsca_sha256=%s' "${sca_sha256}")" \
  "$(cat "${iso}.options" 2>/dev/null)" "build: options file"
# and the next run reuses it
output="$(init_sca_usb_stick 2>&1)" || fail "build: not reused: ${output}"
[[ "${output}" == *"already exists"* ]] || fail "build: not reused: ${output}"

# a failing create_live_iso leaves no options file, even next to a partial image
rm -f "${iso}" "${iso}.options"
# shellcheck disable=SC2317 # called by build
create_live_iso_stub() { echo "partial" > "$5"; return 1; }
assert_fails build
[ -e "${iso}.options" ] && fail "failed build: options file written"

# the real create_live_iso, with mksquashfs and xorriso stubbed
# run_create_live_iso MKSQUASHFS_STATUS XORRISO_STATUS [TEST_IMAGE] - xorriso
# writes to its -outdev before returning XORRISO_STATUS
# shellcheck disable=SC2317 # the stubs are called by create_live_iso
run_create_live_iso() {
  local mksquashfs_status=$1 xorriso_status=$2 test_image=${3:-false}
  (
    # shellcheck source=/dev/null
    . "${SCA}"
    # shellcheck disable=SC2034 # used by create_live_iso
    log_file="$HOME/sca.log"
    sudo() { "$@"; }
    mksquashfs() { touch "$2"; return "${mksquashfs_status}"; }
    xorriso() {
      local outdev
      while [ $# -gt 0 ]; do [ "$1" = -outdev ] && outdev=$2; shift; done
      [ -n "${outdev}" ] || return 0
      echo "image" > "${outdev}"
      return "${xorriso_status}"
    }
    create_live_iso "${staging}" minimal.standard.live.squashfs "${original_iso}" \
      "$HOME/iso_image_sca/" "${iso}" "${test_image}"
  ) >/dev/null 2>&1
}
mkdir -p "$HOME/iso_image_sca" "${staging}"

# a failing xorriso leaves neither the image nor a partial one
rm -f "${iso}" "${iso}.options"
run_create_live_iso 0 1 && fail "create_live_iso: a failing xorriso succeeded"
[ -e "${iso}" ] && fail "create_live_iso: image left after a failing xorriso"
[ -e "${iso}.part" ] && fail "create_live_iso: partial image left after a failing xorriso"

# a failing mksquashfs builds no image at all
run_create_live_iso 1 0 && fail "create_live_iso: a failing mksquashfs succeeded"
[ -e "${iso}" ] && fail "create_live_iso: image left after a failing mksquashfs"
[ -e "${iso}.part" ] && fail "create_live_iso: partial image left after a failing mksquashfs"

# a working xorriso leaves the complete image only
run_create_live_iso 0 0 || fail "create_live_iso: a working xorriso failed"
assert_eq "image" "$(cat "${iso}" 2>/dev/null)" "create_live_iso: image"
[ -e "${iso}.part" ] && fail "create_live_iso: partial image left after a working xorriso"

# grub.cfg boots straight into the live session with the sca layer. only a test
# image sends the kernel console to the serial port too, for sca test's log.
grub_cfg="$HOME/iso_image_sca/grub.cfg"
original_grub_cfg='set timeout=30
menuentry "Try or Install Ubuntu" {
	linux	/casper/vmlinuz  --- quiet splash
	initrd	/casper/initrd
}'
layer=minimal.standard.live.sca.squashfs
echo "${original_grub_cfg}" > "${grub_cfg}"
run_create_live_iso 0 0 || fail "create_live_iso: regular image failed"
assert_eq "set timeout=0
menuentry \"Try or Install Ubuntu\" {
	linux	/casper/vmlinuz layerfs-path=${layer}  --- quiet splash
	initrd	/casper/initrd
}" "$(cat "${grub_cfg}")" "create_live_iso: grub.cfg of a regular image"
echo "${original_grub_cfg}" > "${grub_cfg}"
run_create_live_iso 0 0 true || fail "create_live_iso: test image failed"
assert_eq "set timeout=0
menuentry \"Try or Install Ubuntu\" {
	linux	/casper/vmlinuz layerfs-path=${layer} console=ttyS0,115200 console=tty0  --- quiet splash
	initrd	/casper/initrd
}" "$(cat "${grub_cfg}")" "create_live_iso: grub.cfg of a test image"
rm -f "${grub_cfg}"

test_done
