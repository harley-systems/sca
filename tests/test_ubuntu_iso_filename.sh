#!/bin/bash
# init sca_usb_stick: get_latest_ubuntu_iso_filename picks the desktop amd64
# image with the highest (point, respin) listed in a SHA256SUMS file, a missing
# component counting as 0, and ignores every other image. it echoes nothing
# when no desktop amd64 image of the version is listed.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

fixtures="${tests_dir}/fixtures/iso_signature"
sums="$HOME/SHA256SUMS"

# run get_latest_ubuntu_iso_filename from the built sca on ${sums}
latest() {
  (
    # shellcheck source=/dev/null
    . "${SCA}"
    # shellcheck disable=SC2034 # read by sca
    log_file="$HOME/sca.log"
    # shellcheck disable=SC2034 # read by sca
    verbosity=${test_verbosity:-}
    get_latest_ubuntu_iso_filename "${1:-26.04}" "${2:-${sums}}"
  )
}

# write the given iso file names to ${sums}, with fake hashes
sums_of() {
  : > "${sums}"
  local file
  for file in "$@"; do
    echo "0000000000000000000000000000000000000000000000000000000000000000 ${file}" >> "${sums}"
  done
}

sums_of '*ubuntu-26.04-desktop-amd64.iso'
assert_eq "ubuntu-26.04-desktop-amd64.iso" "$(latest)" "plain release"

sums_of '*ubuntu-26.04-desktop-amd64.iso' '*ubuntu-26.04.1-desktop-amd64.iso'
assert_eq "ubuntu-26.04.1-desktop-amd64.iso" "$(latest)" "point release"

sums_of '*ubuntu-26.04.1-desktop-amd64.iso' '*ubuntu-26.04.1.1-desktop-amd64.iso'
assert_eq "ubuntu-26.04.1.1-desktop-amd64.iso" "$(latest)" "re-spin beats its point release"

sums_of '*ubuntu-26.04.1.1-desktop-amd64.iso' '*ubuntu-26.04.1-desktop-amd64.iso'
assert_eq "ubuntu-26.04.1.1-desktop-amd64.iso" "$(latest)" "re-spin listed first"

sums_of '*ubuntu-26.04.2-desktop-amd64.iso' '*ubuntu-26.04.1.1-desktop-amd64.iso'
assert_eq "ubuntu-26.04.2-desktop-amd64.iso" "$(latest)" "next point release beats a re-spin"

sums_of '*ubuntu-26.04.9-desktop-amd64.iso' '*ubuntu-26.04.10-desktop-amd64.iso'
assert_eq "ubuntu-26.04.10-desktop-amd64.iso" "$(latest)" "point release compared as a number"

sums_of '*ubuntu-26.04.1.10-desktop-amd64.iso' '*ubuntu-26.04.1.9-desktop-amd64.iso'
assert_eq "ubuntu-26.04.1.10-desktop-amd64.iso" "$(latest)" "re-spin compared as a number"

sums_of '*ubuntu-26.04.08-desktop-amd64.iso' '*ubuntu-26.04.7-desktop-amd64.iso'
assert_eq "ubuntu-26.04.08-desktop-amd64.iso" "$(latest)" "leading zero is not octal"

sums_of 'ubuntu-26.04-desktop-amd64.iso' 'ubuntu-26.04.1.1-desktop-amd64.iso'
assert_eq "ubuntu-26.04.1.1-desktop-amd64.iso" "$(latest)" "lines without '*'"

sums_of '*ubuntu-26.04.1-desktop-amd64.iso' \
  '*ubuntu-26.04.3-live-server-amd64.iso' \
  '*ubuntu-26.04.3-desktop-arm64.iso' \
  '*ubuntu-26.04.3-wsl-amd64.wsl' \
  '*ubuntu-26.04.3.1.1-desktop-amd64.iso' \
  '*ubuntu-26.040.3-desktop-amd64.iso' \
  '*ubuntu-24.04.5.1-desktop-amd64.iso'
assert_eq "ubuntu-26.04.1-desktop-amd64.iso" "$(latest)" "other images ignored"

sums_of '*ubuntu-26.04.3-live-server-amd64.iso' '*ubuntu-24.04.5.1-desktop-amd64.iso'
assert_eq "" "$(latest)" "no desktop amd64 image"

# the SHA256SUMS published for 24.04 lists the re-spin 24.04.5.1
assert_eq "ubuntu-24.04.5.1-desktop-amd64.iso" \
  "$(latest 24.04 "${fixtures}/ubuntu-24.04-SHA256SUMS")" "published 24.04 SHA256SUMS"

# with -v the log names each candidate and the pick; stdout is only the name
sums_of '*ubuntu-26.04.1-desktop-amd64.iso' '*ubuntu-26.04.1.1-desktop-amd64.iso'
assert_eq "ubuntu-26.04.1.1-desktop-amd64.iso" "$(test_verbosity=v latest)" "verbose output"
grep -qx "get_latest_ubuntu_iso_filename: candidate ubuntu-26.04.1-desktop-amd64.iso" "$HOME/sca.log" || \
  fail "verbose: candidate not logged"
grep -qx "get_latest_ubuntu_iso_filename: picked ubuntu-26.04.1.1-desktop-amd64.iso (version=26.04)" "$HOME/sca.log" || \
  fail "verbose: pick not logged"

test_done
