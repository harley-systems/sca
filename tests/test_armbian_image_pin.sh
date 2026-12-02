#!/bin/bash
# init sca_usb_stick --board rock64: the armbian image is used only when its
# size and sha256 are the ones pinned in the board table (#227). a downloaded
# image that does not match is removed; a local one is kept, with the command
# that removes it. an image already in the downloads folder is checked again
# and used without any network access, and a release with no pin fails before
# any download.
#
# wget is stubbed to copy from a local folder and log what it was asked for,
# so the test runs offline. a small fixture file plays the image, with the pin
# fields overridden for it.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

downloads="$HOME/.sca/downloads/"
server="$HOME/server"
pinned_release="26.11.0-trunk.137"
pinned_file="Armbian_community_26.11.0-trunk.137_Rock64_resolute_current_6.18.64_minimal.img.xz"
pinned_url="https://github.com/armbian/community/releases/download/${pinned_release}/${pinned_file}"
image_name="Armbian_test_rock64_resolute_minimal.img.xz"
image_url="https://example.invalid/${image_name}"
image="${downloads}${image_name}"
fixture="${tests_dir}/fixtures/iso_signature/SHA256SUMS"
fixture_size=$(stat -c %s "${fixture}")
fixture_sha256=$(sha256sum "${fixture}" | cut -d ' ' -f 1)

# run an sca function from the built sca, with wget serving ${server}/image for
# ${image_url} (and failing when wget_fails=true) and the pin of the rock64 for
# resolute naming the fixture, unless real_pin=true
# shellcheck disable=SC2317 # the stubs are called by sca
run_sca() {
  (
    # shellcheck source=/dev/null
    . "${SCA}"
    # shellcheck disable=SC2034 # read by sca
    log_file="$HOME/.sca/log"
    wget() {
      local out url
      while [ $# -gt 0 ]; do
        case "$1" in
          -O ) out=$2; shift 2 ;;
          --append-output ) shift 2 ;;
          -* ) shift ;;
          * ) url=$1; shift ;;
        esac
      done
      echo "${url}" >> "$HOME/wget.log"
      [ "${wget_fails:-false}" != true ] && [ "${url}" = "${image_url}" ] && \
        cp "${server}/image" "${out}" 2>/dev/null
    }
    if [ "${real_pin:-false}" != true ]; then
      eval "real_$(declare -f get_sca_usb_stick_board_field)"
      get_sca_usb_stick_board_field() {
        case "$1:$2:$3" in
          rock64:image_file:resolute ) echo "${image_name}" ;;
          rock64:image_size:resolute ) echo "${fixture_size}" ;;
          rock64:image_sha256:resolute ) echo "${fixture_sha256}" ;;
          rock64:image_url:resolute ) echo "${image_url}" ;;
          * ) real_get_sca_usb_stick_board_field "$@" ;;
        esac
      }
    fi
    "$@"
  )
}

# reset - an empty downloads folder and a server serving the fixture image
reset() {
  rm -rf "${downloads}" "${server}" "$HOME/wget.log"
  mkdir -p "${server}"
  cp "${fixture}" "${server}/image"
}

# expect_error MESSAGE COMMAND... - the command fails and says MESSAGE
expect_error() {
  local message=$1; shift
  local output
  output="$(run_sca "$@" 2>&1)" && fail "expected failure: $*"
  [[ "${output}" == *"${message}"* ]] || fail "expected '${message}' from $*, got: ${output}"
}

assert_no_image() {
  [ -e "${image}" ] && fail "$1: the image was kept"
  [ -e "${image}.part" ] && fail "$1: the partial image was kept"
}

assert_no_wget() {
  [ -s "$HOME/wget.log" ] && fail "$1: wget was called: $(cat "$HOME/wget.log")"
}

download() {
  run_sca download_armbian_image rock64 resolute "${downloads}"
}

sca config create all >/dev/null 2>&1 || fail "config create all"

# the board table pins the image of the release by file, size and sha256, at
# its github release, never at dl.armbian.com or a _current_ redirector
field() { real_pin=true run_sca get_sca_usb_stick_board_field rock64 "$1" "${2:-resolute}"; }
assert_eq "${pinned_release}" "$(field image_release)" "pinned release"
assert_eq "${pinned_file}" "$(field image_file)" "pinned file"
assert_eq "378962644" "$(field image_size)" "pinned size"
assert_eq "2f9a5005e1b14eb9e4877a2d135263f896d134d8cb89158b6fde220e2cc33091" "$(field image_sha256)" \
  "pinned sha256"
assert_eq "${pinned_url}" "$(field image_url)" "pinned url"
# other releases have no pin, but the other fields of the board
assert_eq "" "$(field image_file noble)" "noble: pinned file"
assert_eq "" "$(field image_url noble)" "noble: pinned url"
assert_eq "arm64" "$(field arch noble)" "noble: arch"

# a good image: downloaded from the pinned url, checked and kept
reset
assert_eq "${image}" "$(download 2>/dev/null)" "good image: downloaded image"
assert_file_exists "${image}" "good image"
[ -e "${image}.part" ] && fail "good image: the partial image was kept"
grep -qx "${image_url}" "$HOME/wget.log" || fail "good image: not downloaded from ${image_url}"
grep -v -x "${image_url}" "$HOME/wget.log" && fail "good image: other downloads"

# a second run: the image is checked again and used with no network access
rm -f "$HOME/wget.log"
assert_eq "${image}" "$(wget_fails=true download 2>/dev/null)" "second run: cached image"
assert_no_wget "second run"

# an image put into the downloads folder by hand is used the same way
reset
mkdir -p "${downloads}"
cp "${fixture}" "${image}"
assert_eq "${image}" "$(wget_fails=true download 2>/dev/null)" "by hand: image"
assert_no_wget "by hand"

# a local image of the wrong size is not used, and left alone
echo "tampered" >> "${image}"
expect_error "the local image ${image} is not the pinned rock64 image: its size is $((fixture_size + 9)), not ${fixture_size}. it is not used. remove it to download it again: rm -f ${image}" download
assert_file_exists "${image}" "local wrong size: the user's image was removed"
assert_no_wget "local wrong size"

# a local image of the right size and the wrong sha256 is not used, and left alone
reset
mkdir -p "${downloads}"
tr 'a-f' 'b-g' < "${fixture}" > "${image}"
bad_sha256=$(sha256sum "${image}" | cut -d ' ' -f 1)
expect_error "the local image ${image} is not the pinned rock64 image: its sha256 is ${bad_sha256}, not ${fixture_sha256}. it is not used. remove it to download it again: rm -f ${image}" download
assert_file_exists "${image}" "local wrong sha256: the user's image was removed"
assert_no_wget "local wrong sha256"

# a downloaded image of the wrong size is removed
reset
echo "tampered" >> "${server}/image"
expect_error "the downloaded ${image} is not the pinned rock64 image: its size is $((fixture_size + 9)), not ${fixture_size}. it was removed." download
assert_no_image "downloaded wrong size"

# a downloaded image of the right size and the wrong sha256 is removed
reset
tr 'a-f' 'b-g' < "${fixture}" > "${server}/image"
expect_error "the downloaded ${image} is not the pinned rock64 image: its sha256 is ${bad_sha256}, not ${fixture_sha256}. it was removed." download
assert_no_image "downloaded wrong sha256"

# a failed download names the url, the pinned file, its size and sha256, why
# no other image is used, and how to build offline
reset
output="$(wget_fails=true download 2>&1)" && fail "failed download: succeeded"
for expected in "could not download ${image_url}." \
    "armbian publishes no signed image of the rock64 and no longer mirrors it" \
    "the pinned ${image_name} (size ${fixture_size}, sha256 ${fixture_sha256})" \
    "put that file into ${downloads} by hand"; do
  [[ "${output}" == *"${expected}"* ]] || fail "failed download: lacks '${expected}', got: ${output}"
done
[[ "${output}" == *".sha"* || "${output}" == *latest* ]] && fail "failed download: mentions .sha or latest: ${output}"
assert_no_image "failed download"

# a release with no pin fails before any download
reset
expect_error "no pinned armbian image of the rock64 for noble." \
  download_armbian_image rock64 noble "${downloads}"
assert_no_wget "no pin"

test_done
