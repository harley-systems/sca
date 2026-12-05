#!/bin/bash
# make check-armbian-image: a live check that the pinned armbian image of each
# armbian board (get_sca_usb_stick_boards, all but pc) is still what sca pins.
# it fails loudly when the image is gone, or when the size or the sha256 its
# publisher records for it is not the pinned one, i.e. it was replaced or
# deleted:
#   - an image from a github release (rock64): the asset of the pinned file in
#     the github releases api record of the pinned release, its size and digest
#   - an image from dl.armbian.com (uefi-arm64): the Content-Length of the
#     pinned url, and the sha256 in the .sha armbian publishes next to it
#
# the pins are read from the built sca, never repeated here. no image download,
# no auth, no privileges: a few KB. not part of make check, which stays offline.
#
# ARMBIAN_RELEASES_API overrides the releases api base url, for showing that a
# missing release fails.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/../lib.sh"

api=${ARMBIAN_RELEASES_API:-https://api.github.com/repos/armbian/community/releases}
for tool in wget jq; do
  command -v ${tool} >/dev/null || { fail "${tool} is needed for this check, and is not installed"; test_done; }
done

sca config create all >/dev/null 2>&1 || fail "config create all"
sca_get() {
  (
    # shellcheck source=/dev/null
    . "${SCA}"
    "$@"
  )
}

# check_github BOARD RELEASE FILE SIZE SHA256 - the asset in the github release
check_github() {
  local board=$1 release=$2 file=$3 size=$4 sha256=$5 json asset
  if ! json=$(wget --quiet -O - --header 'Accept: application/vnd.github+json' "${api}/tags/${release}"); then
    fail "${board}: could not read the github release ${release} from ${api}/tags/${release}: it is gone, or the api is unreachable"
    return
  fi
  asset=$(echo "${json}" | jq -c --arg name "${file}" '[.assets[]? | select(.name == $name)] | .[0] // empty')
  if [ -z "${asset}" ]; then
    fail "${board}: the github release ${release} has no asset ${file}: it was deleted or renamed"
    return
  fi
  local actual_size actual_digest
  actual_size=$(echo "${asset}" | jq -r '.size')
  actual_digest=$(echo "${asset}" | jq -r '.digest')
  assert_eq "${size}" "${actual_size}" "${board}: the size github records for ${file}"
  assert_eq "sha256:${sha256}" "${actual_digest}" "${board}: the digest github records for ${file}"
  echo "${board}: github records size ${actual_size} digest ${actual_digest}"
}

# check_published BOARD URL FILE SIZE SHA256 - the image at URL, and the .sha
# published next to it
check_published() {
  local board=$1 url=$2 file=$3 size=$4 sha256=$5 headers actual_size sha actual_sha256
  if ! headers=$(wget --spider --server-response --max-redirect 5 "${url}" 2>&1); then
    fail "${board}: ${url} is gone, or unreachable"
    return
  fi
  # the last Content-Length: the one of the file, after any redirect
  actual_size=$(printf '%s\n' "${headers}" | sed -n 's/^ *Content-Length: *\([0-9]*\).*/\1/p' | tail -n 1)
  if ! sha=$(wget --quiet -O - "${url}.sha"); then
    fail "${board}: could not read ${url}.sha"
    return
  fi
  actual_sha256=$(printf '%s\n' "${sha}" | awk -v name="${file}" '$2 == name || $2 == "*" name { print $1 }')
  assert_eq "${size}" "${actual_size}" "${board}: the size of ${url}"
  assert_eq "${sha256}" "${actual_sha256}" "${board}: the sha256 in ${url}.sha"
  echo "${board}: published size ${actual_size} sha256 ${actual_sha256}"
}

boards=$(sca_get get_sca_usb_stick_boards)
for board in ${boards}; do
  [ "${board}" = pc ] && continue
  release=$(sca_get get_sca_usb_stick_board_field "${board}" image_release resolute)
  file=$(sca_get get_sca_usb_stick_board_field "${board}" image_file resolute)
  size=$(sca_get get_sca_usb_stick_board_field "${board}" image_size resolute)
  sha256=$(sca_get get_sca_usb_stick_board_field "${board}" image_sha256 resolute)
  url=$(sca_get get_sca_usb_stick_board_field "${board}" image_url resolute)
  if [ -z "${release}" ] || [ -z "${file}" ] || [ -z "${size}" ] || [ -z "${sha256}" ] || [ -z "${url}" ]; then
    fail "no pinned ${board} image for resolute in ${SCA}"
    continue
  fi
  echo "${board} pinned: ${release} ${file} size ${size} sha256 ${sha256}"
  case "${url}" in
    https://github.com/* ) check_github "${board}" "${release}" "${file}" "${size}" "${sha256}" ;;
    * ) check_published "${board}" "${url}" "${file}" "${size}" "${sha256}" ;;
  esac
done

test_done
