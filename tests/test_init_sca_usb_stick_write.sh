#!/bin/bash
# init sca_usb_stick --write <device>: writes the built image to the device the
# user names, and only to a device it can safely overwrite. the device must be
# a whole disk, not hold the running system, be removable or attached over
# usb, be at least the image's size and have nothing mounted. each refusal
# names its reason and leaves the device untouched; the system disk is refused
# even with the confirmation given. the write is confirmed by typing the
# device's name and checked by reading the image's length back.
#
# lsblk is stubbed with a table of made-up disks, each a regular file standing
# in for the device, so dd really writes it. sudo runs dd and cmp as the user.
# without --write, the image is built and the dd hint printed, as before.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

downloads="$HOME/.sca/downloads/"
dev="$HOME/dev/"
image="$HOME/image.sca.img"
calls="$HOME/calls.log"
mkdir -p "${dev}" "${downloads}"
sca config create all >/dev/null 2>&1 || fail "config create all"
head -c 8192 /dev/urandom > "${image}"

# the made-up disks: lsblk TYPE, RM, TRAN, SIZE (bytes), PKNAME and the
# "<name> <mount point>" lines of what is mounted on it or inside it
declare -A dev_type dev_rm dev_tran dev_size dev_pkname dev_mounts
# add_device NAME TYPE RM TRAN SIZE [MOUNTS] [PKNAME]
add_device() {
  local device="${dev}$1"
  dev_type[${device}]=$2
  dev_rm[${device}]=$3
  dev_tran[${device}]=$4
  dev_size[${device}]=$5
  dev_mounts[${device}]=$6
  dev_pkname[${device}]=$7
  echo "the original content of $1" > "${device}"
}
add_device stick disk 1 usb 15660089344
add_device emmc_reader disk 0 usb 15634268160
add_device sd_card disk 1 "" 31914983424
add_device stick1 part 1 usb 15659040768 "" "${dev}stick"
add_device loop0 loop 0 "" 8192
add_device nvme0n1 disk 0 nvme 512110190592 \
  "$(printf '%s\n' "${dev}nvme0n1p1 /boot/efi" "${dev}nvme0n1p2 /" "${dev}dm-0 [SWAP]")"
add_device usb_root disk 1 usb 31914983424 "${dev}usb_root1 /"
add_device home_lvm disk 0 sata 1000204886016 "${dev}dm-1 /home"
add_device internal disk 0 sata 1000204886016
add_device small disk 1 usb 4096
add_device empty_reader disk 1 usb 0
add_device mounted disk 1 usb 15660089344 \
  "$(printf '%s\n' "${dev}mounted1 /media/user/MY\\x20STICK" "${dev}mounted2 /mnt")"
# a new eMMC module in a usb reader: one vfat file system with no partition
# table, which the desktop mounts on the whole disk
add_device emmc_automounted disk 0 usb 15634268160 "${dev}emmc_automounted /media/user/EMMC"

# run a function or command of the built sca with lsblk and sudo stubbed.
# sudo logs blockdev, and runs dd and cmp as the user. with corrupt=true dd
# writes one byte wrong
# shellcheck disable=SC2317 # the stubs are called by sca
in_sca() {
  (
    # shellcheck source=/dev/null
    . "${SCA}"
    lsblk() {
      local device=${!#}
      case "$1" in
        -dnbo )
          [ -n "${dev_type[${device}]+set}" ] || return 32
          case "$2" in
            TYPE ) echo "${dev_type[${device}]}" ;;
            RM ) echo "${dev_rm[${device}]}" ;;
            TRAN ) echo "${dev_tran[${device}]}" ;;
            SIZE ) echo "${dev_size[${device}]}" ;;
            PKNAME ) echo "${dev_pkname[${device}]}" ;;
          esac
          ;;
        -nrpo )
          [ -n "${dev_type[${device}]+set}" ] || return 32
          echo "${device} "
          [ -n "${dev_mounts[${device}]}" ] && echo "${dev_mounts[${device}]}"
          ;;
        -o ) echo "NAME SIZE TYPE FSTYPE LABEL MODEL SERIAL" ;;
        * ) echo "NAME TRAN RM SIZE MODEL" ;;
      esac
      return 0
    }
    sudo() {
      echo "sudo $*" >> "${calls}"
      case "$1" in
        blockdev ) ;;
        dd )
          "$@" 2>/dev/null || return
          [ "${corrupt}" = true ] && printf 'X' | dd of="${4#of=}" bs=1 seek=100 conv=notrunc 2>/dev/null
          return 0
          ;;
        * ) "$@" ;;
      esac
    }
    check_build_host_ubuntu_version() { :; }
    check_iso_image_tools() { :; }
    check_sca_to_ship() { :; }
    download_ubuntu_image() { echo "download_ubuntu_image" >> "${calls}"; echo "${downloads}ubuntu.iso"; }
    download_armbian_image() { echo "download_armbian_image" >> "${calls}"; echo "${downloads}armbian.img.xz"; }
    "$@"
  )
}

# expect_refused DEVICE MESSAGE - writing DEVICE is refused, even when
# confirmed, saying MESSAGE, and leaves it untouched
expect_refused() {
  local device="${dev}$1" message=$2
  local before output
  before="$(cat "${device}")"
  rm -f "${calls}"
  output="$(echo "${device}" | in_sca write_sca_image "${image}" "${device}" 2>&1)" && \
    fail "$1: written"
  [[ "${output}" == *"--write ${device}: ${message}"* ]] || \
    fail "$1: expected '${message}', got: ${output}"
  [[ "${output}" == *"type ${device} to write it"* ]] && fail "$1: asked for confirmation"
  grep -q "^sudo dd" "${calls}" 2>/dev/null && fail "$1: dd ran"
  assert_eq "${before}" "$(cat "${device}")" "$1: device changed"
}

# a usb stick, a card or eMMC module in a usb reader: written and read back
for name in stick emmc_reader sd_card; do
  rm -f "${calls}"
  output="$(echo "${dev}${name}" | in_sca write_sca_image "${image}" "${dev}${name}" 2>&1)" || \
    fail "${name}: not written: ${output}"
  cmp -s "${image}" "${dev}${name}" || fail "${name}: does not hold the image"
  grep -qx "sudo dd bs=4M if=${image} of=${dev}${name} conv=fdatasync status=progress" "${calls}" || \
    fail "${name}: dd: $(cat "${calls}")"
  grep -qx "sudo blockdev --flushbufs ${dev}${name}" "${calls}" || fail "${name}: cache not dropped"
  grep -qx "sudo cmp -n 8192 ${image} ${dev}${name}" "${calls}" || fail "${name}: not read back"
  [[ "${output}" == *"EVERYTHING ON IT WILL BE LOST"* ]] || fail "${name}: no warning: ${output}"
  [[ "${output}" == *"written and read back: ${dev}${name} holds ${image}."* ]] || \
    fail "${name}: no success message: ${output}"
done

# a symlink, like /dev/disk/by-id/..., is checked and written as the disk
ln -s "${dev}stick" "${dev}usb-Generic_Flash_Disk-0:0"
echo "the original content of stick" > "${dev}stick"
output="$(echo "${dev}stick" | in_sca write_sca_image "${image}" "${dev}usb-Generic_Flash_Disk-0:0" 2>&1)" || \
  fail "by-id: not written: ${output}"
cmp -s "${image}" "${dev}stick" || fail "by-id: the disk does not hold the image"
[ -L "${dev}usb-Generic_Flash_Disk-0:0" ] || fail "by-id: the symlink was replaced"

# not confirmed: nothing written
for answer in "" "yes" "y" "stick" "${dev}stick1"; do
  echo "the original content of stick" > "${dev}stick"
  rm -f "${calls}"
  output="$(echo "${answer}" | in_sca write_sca_image "${image}" "${dev}stick" 2>&1)" && \
    fail "answer '${answer}': written"
  [[ "${output}" == *"not confirmed. nothing was written to ${dev}stick"* ]] || \
    fail "answer '${answer}': ${output}"
  grep -q "^sudo dd" "${calls}" 2>/dev/null && fail "answer '${answer}': dd ran"
  assert_eq "the original content of stick" "$(cat "${dev}stick")" "answer '${answer}': stick changed"
done
# no input at all
output="$(in_sca write_sca_image "${image}" "${dev}stick" 2>&1 < /dev/null)" && fail "no input: written"
assert_eq "the original content of stick" "$(cat "${dev}stick")" "no input: stick changed"

# a read back that differs fails
corrupt=true
output="$(echo "${dev}stick" | in_sca write_sca_image "${image}" "${dev}stick" 2>&1)" && \
  fail "corrupt write: succeeded"
[[ "${output}" == *"${dev}stick does not read back as the image ${image}. do not boot from it"* ]] || \
  fail "corrupt write: ${output}"
corrupt=false

# guard: a partition, or any other block device that is not a disk
expect_refused stick1 "is a partition of ${dev}stick. name the whole disk, ${dev}stick"
expect_refused loop0 "is a loop device, not a disk"
# not a block device at all
output="$(echo x | in_sca write_sca_image "${image}" "${dev}nothing" 2>&1)" && fail "nothing: written"
[[ "${output}" == *"--write ${dev}nothing: not a block device"* ]] || fail "nothing: ${output}"
# guard: the disks of the running system, even when confirmed and even when
# removable and on usb, like a board booted from a usb stick
expect_refused nvme0n1 "holds the running system: /boot/efi (${dev}nvme0n1p1), / (${dev}nvme0n1p2), [SWAP] (${dev}dm-0)"
expect_refused usb_root "holds the running system: / (${dev}usb_root1)"
expect_refused home_lvm "holds the running system: /home (${dev}dm-1)"
# guard: neither removable nor on usb
expect_refused internal "is neither removable nor attached over usb (RM=0, TRAN=sata)"
# guard: smaller than the image, or no medium in the reader
expect_refused small "is 4096 bytes, smaller than the image ${image} (8192 bytes)"
expect_refused empty_reader "has no medium (size 0)"
# guard: a mounted disk, with the umount to run; sca unmounts nothing
expect_refused mounted "is mounted: /media/user/MY STICK (${dev}mounted1), /mnt (${dev}mounted2)"
output="$(echo "${dev}mounted" | in_sca write_sca_image "${image}" "${dev}mounted" 2>&1)"
[[ "${output}" == *"sudo umount ${dev}mounted1 ${dev}mounted2"* ]] || fail "mounted: no umount: ${output}"
grep -q "umount" "${calls}" 2>/dev/null && fail "mounted: sca unmounted it"
expect_refused emmc_automounted "is mounted: /media/user/EMMC (${dev}emmc_automounted)"

# init sca_usb_stick checks the device before building anything
for name in stick1 nvme0n1 internal empty_reader; do
  for board in pc rock64; do
    rm -f "${calls}"
    output="$(in_sca sca init sca_usb_stick --board ${board} --write "${dev}${name}" 2>&1)" && \
      fail "init ${board} ${name}: succeeded"
    [[ "${output}" == *"--write ${dev}${name}: "* ]] || fail "init ${board} ${name}: ${output}"
    grep -q "^download" "${calls}" 2>/dev/null && fail "init ${board} ${name}: downloaded before refusing"
  done
done

# init sca_usb_stick --write writes the image it built, for each board: here
# the images of an earlier build, which are reused
echo "an sca pc image" > "${downloads}ubuntu.sca.iso"
echo "an sca rock64 image" > "${downloads}armbian.sca.img"
# built by the running sca with the default options of each board (an arm
# image always has yubikey support), so they are reused
options() {
  printf 'yubikey_support=%s\ninclude_apt_mirror=false\nexclude_pkcs11_support=false\nsca_sha256=%s\n' \
    "$1" "$(sha256sum "${SCA}" | cut -d ' ' -f 1)"
}
options false > "${downloads}ubuntu.sca.iso.options"
options true > "${downloads}armbian.sca.img.options"
for board in pc rock64; do
  sca_image="${downloads}ubuntu.sca.iso"
  [ "${board}" = rock64 ] && sca_image="${downloads}armbian.sca.img"
  echo "the original content of stick" > "${dev}stick"
  output="$(echo "${dev}stick" | in_sca sca init sca_usb_stick -b ${board} -w "${dev}stick" 2>&1)" || \
    fail "init ${board} --write: failed: ${output}"
  cmp -s "${sca_image}" "${dev}stick" || fail "init ${board} --write: the stick does not hold the image"
  [[ "${output}" == *"sudo dd bs=4M"* ]] && fail "init ${board} --write: printed the dd hint"

  # without --write: unchanged, the dd hint with no concrete device
  echo "the original content of stick" > "${dev}stick"
  output="$(in_sca sca init sca_usb_stick --board ${board} 2>&1 < /dev/null)" || \
    fail "init ${board}: failed: ${output}"
  [[ "${output}" == *"sudo dd bs=4M if=${sca_image} of=/dev/sdX conv=fdatasync"* ]] || \
    fail "init ${board}: no dd hint: ${output}"
  assert_eq 1 "$(grep -c "sudo dd bs=4M" <<< "${output}")" "init ${board}: the dd hint is not printed exactly once"
  [[ "${output}" == *"type "*" to write it"* ]] && fail "init ${board}: asked to write"
  assert_eq "the original content of stick" "$(cat "${dev}stick")" "init ${board}: stick changed"
done

# the help and the completion cover --write
output="$(sca init sca_usb_stick --help 2>&1)"
[[ "${output}" == *"-w, --write <device>"* ]] || fail "help: no --write"
completion="$(sca completion bash)"
[[ "${completion}" == *" --board --write"* ]] || fail "completion: no --write"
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
# no device is ever suggested; the version id still follows it
assert_eq "" "$(complete_words sca init sca_usb_stick --write '')" "completion: a device suggested"
assert_eq "26.04-resolute" "$(complete_words sca init sca_usb_stick -w /dev/sdb --board rock64 '')" \
  "completion: version id after --write"

test_done
