#!/bin/bash
# make check-armbian-image: a live check that the pinned armbian image of the
# rock64 is still what sca pins. it reads the asset of the pinned file from the
# github releases api record of the pinned release and fails loudly when the
# release or the asset is gone, or when the size or the sha256 digest github
# records for it is not the pinned one, i.e. the asset was replaced or deleted.
#
# the pin is read from the built sca, never repeated here. no image download,
# no auth, no privileges: a couple of KB from api.github.com. not part of
# make check, which stays offline.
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
pin() {
  (
    # shellcheck source=/dev/null
    . "${SCA}"
    get_sca_usb_stick_board_field rock64 "$1" resolute
  )
}
release=$(pin image_release)
file=$(pin image_file)
size=$(pin image_size)
sha256=$(pin image_sha256)
if [ -z "${release}" ] || [ -z "${file}" ] || [ -z "${size}" ] || [ -z "${sha256}" ]; then
  fail "no pinned rock64 image for resolute in ${SCA}"
  test_done
fi
echo "pinned: ${release} ${file} size ${size} sha256 ${sha256}"

if ! json=$(wget --quiet -O - --header 'Accept: application/vnd.github+json' "${api}/tags/${release}"); then
  fail "could not read the github release ${release} from ${api}/tags/${release}: it is gone, or the api is unreachable"
  test_done
fi
asset=$(echo "${json}" | jq -c --arg name "${file}" '[.assets[]? | select(.name == $name)] | .[0] // empty')
if [ -z "${asset}" ]; then
  fail "the github release ${release} has no asset ${file}: it was deleted or renamed"
  test_done
fi
actual_size=$(echo "${asset}" | jq -r '.size')
actual_digest=$(echo "${asset}" | jq -r '.digest')
assert_eq "${size}" "${actual_size}" "the size github records for ${file}"
assert_eq "sha256:${sha256}" "${actual_digest}" "the digest github records for ${file}"
echo "github records: size ${actual_size} digest ${actual_digest}"

test_done
