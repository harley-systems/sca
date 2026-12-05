#!/bin/bash
# init sca_usb_stick: the root partition of an armbian image is mounted even
# where no udev makes the loop partition's device node, as in the privileged
# container of make integration and make check-appliance (#284). the kernel
# lists the partition in sysfs, so sca makes the node from its major:minor,
# and removes it again once the loop device is detached. when the node cannot
# be had, the error says why rather than only naming the missing device.
#
# sysfs is a fake tree under $HOME/root (SCA_SYSFS_ROOT), the loop device lives
# under $HOME/dev, and sudo is stubbed: losetup adds and drops the partition in
# the fake sysfs, mknod makes a plain file, and mount only succeeds when the
# node is there. so nothing needs root.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

export SCA_SYSFS_ROOT="$HOME/root"
sys_partition="${SCA_SYSFS_ROOT}/sys/class/block/loop42p2"
test_loop="$HOME/dev/loop42"
test_node="${test_loop}p2"
mount_folder="$HOME/mnt/"
calls="$HOME/calls.log"

# run FUNCTION ARGS... - runs an sca function with sudo stubbed and every sudo
# call logged. the kernel has partition 2 when kernel_has_partition is true,
# and mknod fails when mknod_fails is true
# shellcheck disable=SC2317 # the stubs are called by sca
run() {
  (
    # shellcheck source=/dev/null
    . "${SCA}"
    sleep() { :; }
    sudo() {
      echo "sudo $*" >> "${calls}"
      case "$1" in
        losetup )
          if [ "$2" = -d ]; then
            rm -rf "${sys_partition}"
          else
            if [ "${kernel_has_partition}" = true ]; then
              mkdir -p "${sys_partition}"
              echo 259:4 > "${sys_partition}/dev"
            fi
            echo "${test_loop}"
          fi
          ;;
        mknod )
          [ "${mknod_fails}" = true ] && return 1
          touch "$2"
          ;;
        mount )
          if ! [ -e "$4" ]; then
            >&2 echo "mount: special device $4 does not exist."
            return 1
          fi
          mkdir -p "$5etc" "$5var/lib/dpkg"
          touch "$5etc/armbian-release" "$5var/lib/dpkg/status"
          ;;
        umount ) rm -rf "${2:?}"* ;;
        * ) "$@" ;;
      esac
    }
    "$@"
  )
}

reset() {
  rm -rf "${SCA_SYSFS_ROOT}" "${HOME:?}/dev" "${mount_folder}" "${calls}"
  mkdir -p "$HOME/dev"
  touch "$HOME/image.img"
  kernel_has_partition=true
  mknod_fails=false
}

# the kernel has the partition, nothing made its node: sca makes it from sysfs,
# mounts it, and removes it after detaching
reset
output="$(run attach_armbian_image "$HOME/image.img" 2 "${mount_folder}" 2>&1)" || \
  fail "attach without udev failed: ${output}"
assert_eq "${test_loop}" "${output}" "attach: the loop device"
grep -qx "sudo mknod ${test_node} b 259 4" "${calls}" || fail "attach: node not made from sysfs: $(cat "${calls}")"
grep -qx "sudo mount -t ext4 ${test_node} ${mount_folder}" "${calls}" || fail "attach: partition 2 not mounted"
run detach_armbian_image "${mount_folder}" "${test_loop}" 2 2>&1 || fail "detach failed"
grep -qx "sudo losetup -d ${test_loop}" "${calls}" || fail "detach: loop device not detached"
[ -e "${test_node}" ] && fail "detach: the node made is left behind"
[ -d "${mount_folder}" ] && fail "detach: mount folder left"

# a node of a partition the kernel still has is never removed
reset
mkdir -p "${sys_partition}" && echo 259:4 > "${sys_partition}/dev" && touch "${test_node}"
run remove_loop_partition_node "${test_node}"
[ -e "${test_node}" ] || fail "a node of a partition still there was removed"

# the node cannot be made: the error says the node is missing although the
# kernel has the partition, and nothing is left attached
reset
mknod_fails=true
output="$(run attach_armbian_image "$HOME/image.img" 2 "${mount_folder}" 2>&1)" && \
  fail "attach succeeded without a node"
[[ "${output}" == *"its device node is missing although the kernel has the partition: no udev made it"* ]] || \
  fail "no node: wrong message: ${output}"
[[ "${output}" == *"/sys/class/block/loop42p2/dev"* ]] || fail "no node: sysfs file not named: ${output}"
grep -qx "sudo losetup -d ${test_loop}" "${calls}" || fail "no node: loop device not detached"
[ -d "${mount_folder}" ] && fail "no node: mount folder left"

# the kernel found no such partition: no node is made, and the error blames
# the partition table, not the device node
reset
kernel_has_partition=false
output="$(run attach_armbian_image "$HOME/image.img" 2 "${mount_folder}" 2>&1)" && \
  fail "attach succeeded without a partition"
grep -q "^sudo mknod" "${calls}" && fail "no partition: a node was made"
[[ "${output}" == *"the kernel found no partition 2 on ${test_loop}"* ]] || \
  fail "no partition: wrong message: ${output}"
grep -qx "sudo losetup -d ${test_loop}" "${calls}" || fail "no partition: loop device not detached"

test_done
