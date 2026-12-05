#!/bin/bash
################################################################################
# builds the uefi-arm64 appliance image that 'make check-appliance' boots in
# qemu: 'sca init sca_usb_stick --yubikey-support --board uefi-arm64', run by
# the user sca with the sca of this source tree, as a user would. the image and
# its options file are moved to /out, from where tests/integration/
# appliance_qemu.sh copies them out of the container.
#
# runs inside the privileged ubuntu container started by
# tests/integration/appliance_qemu.sh, as root: loop mounts need
# --privileged. needs the network (the armbian image, about 1 GB, on the first
# run, and the arm64 packages from ports.ubuntu.com every run), the sca source
# tree at /src, the downloads cache volume at /home/sca/.sca/downloads and
# UBUNTU_VERSION_ID.

# shellcheck source=tests/integration/sca_user.sh
. "$(dirname "$0")/sca_user.sh"

: "${UBUNTU_VERSION_ID:?UBUNTU_VERSION_ID is not set}"

echo "=== preparing the container as a user would"
prepare_sca_user xz-utils

echo "=== building the uefi-arm64 image"
# an image left in the cache by an earlier run carries another sca: sca would
# refuse to reuse it, and it must not be booted instead of this one
find "${downloads}" -maxdepth 1 -name '*.sca.img*' -delete
as_sca "${sca}" init sca_usb_stick --yubikey-support --board uefi-arm64 "${UBUNTU_VERSION_ID}" || exit 1
image="$(find "${downloads}" -maxdepth 1 -name '*_Uefi-arm64_*.sca.img')"
if [ -z "${image}" ] || [ ! -f "${image}.options" ]; then
  echo "error: sca init sca_usb_stick wrote no uefi-arm64 image with its options file to ${downloads}" >&2
  exit 1
fi
# moved out of the cache volume, which keeps only the armbian image
mkdir -p /out
mv "${image}" "${image}.options" /out/ || exit 1
echo "built: ${image##*/}"
