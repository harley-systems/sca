#!/bin/bash
################################################################################
# make check-appliance: boots the sca appliance image under qemu and checks
# what an appliance image must be, with no board attached. not part of
# 'make check': under emulation (no kvm for an arm64 guest on an x86_64 host)
# a run takes minutes.
#
# the image is 'sca init sca_usb_stick --board uefi-arm64': armbian's generic
# arm64 uefi image with the same sca layer and appliance settings as the
# rock64's (src/appliance/platforms/uefi-arm64.conf). qemu-system-aarch64
# -M virt boots it through QEMU_EFI.fd. a pass shows that the image's software
# is right on arm64; it verifies no board (CONTRIBUTING.md, Integration tests).
#
# steps:
#   1. the prerequisites, before anything slow: qemu-system-aarch64 and the
#      firmware (exit 2 naming qemu-system-arm and qemu-efi-aarch64), ssh,
#      ssh-keygen, debugfs, partx, and docker unless APPLIANCE_IMAGE is set
#   2. the image is built in the privileged ubuntu container of 'make
#      integration' (tests/integration/appliance_image.sh), so it carries the
#      sca of this tree, never ~/bin/sca, and ~/.sca is never touched. it is
#      kept in build/appliance/
#   3. a throwaway copy of it, in a work folder under build/appliance/, gets a
#      test user with sudo and an ssh key made for this run, and a getty on
#      the serial console. debugfs writes into the root file system of the
#      copy, so no sudo, loop device or mount is needed on this host. nothing
#      else of the image is changed, unless APPLIANCE_FAULT asks for it
#   4. qemu boots the copy headless: the disk as usb storage, a user network
#      with no way out (restrict=on, like an air-gapped appliance) and only
#      ssh forwarded from a free port on 127.0.0.1, the serial console to a file
#   5. the checks, each a PASS, FAIL or SKIP line: the first-login wizard
#      (#242), the network wait (#242), the rtc in utc (#241), the time zone
#      and locale, sca installed from the bundled packages, 'sca appliance
#      verify' after commissioning, and verify failing on each fault injected
#      in the running guest
#   6. the guest is shut down, and qemu, the container and the work folder
#      are removed, also after a failure or an interrupt
#
# environment:
#   APPLIANCE_IMAGE        - a built uefi-arm64 .sca.img to boot instead of
#                            building one (it is copied, never changed)
#   APPLIANCE_FAULT        - wizard or local-rtc: break the copy before boot,
#                            to show the checks fail. wizard arms armbian's
#                            first-login wizard again, local-rtc sets the rtc
#                            to local time in /etc/adjtime
#   APPLIANCE_BOOT_TIMEOUT - seconds to wait for ssh (default 1200)
#   APPLIANCE_QEMU         - the qemu binary (default qemu-system-aarch64)
#   APPLIANCE_QEMU_EFI     - the firmware (default
#                            /usr/share/qemu-efi-aarch64/QEMU_EFI.fd)
#   SCA_APPLIANCE_CACHE    - the docker volume keeping the armbian image
#                            between runs (default sca-check-appliance-downloads)
#   UBUNTU_VERSION_ID      - set by the Makefile
#
# exits 0 when every check passed, 1 when one failed (a boot that never
# reaches ssh is a failure), 2 when the run could not be set up.

# the time zone and locale the image is fixed to, as disarm_armbian_first_login
# in src/init/sca_usb_stick/init_sca_usb_stick.sh sets them (#242)
expected_timezone=Etc/UTC
expected_lang=C.UTF-8
# what armbian-firstlogin of the pinned image prints on the console, from its
# first prompt on. the locale list and tzselect come only after the root
# password and the user, which nobody types here: the wizard check is the one
# that sees an armed wizard, the other two cover a wizard that gets further
wizard_prompts=("Press Enter to start the first login setup" "Waiting for system to finish booting"
  "Create root password")
locale_prompts=("Set user language based on your location" "Choose a locale"
  "At your location, more locales are possible")
tzselect_prompts=("Please identify a location" "tzselect")
# the systemd units that make the boot wait for a network
wait_online_units=(systemd-networkd-wait-online.service NetworkManager-wait-online.service)
# the test user, only ever on the throwaway copy
test_user=sca-qemu
test_uid=4242

failures=0
skips=0
failed_checks=()
pass() { echo "PASS: $*"; }
fail() { echo "FAIL: $*"; failures=$((failures + 1)); failed_checks+=("$*"); }
skip() { echo "SKIP: $*"; skips=$((skips + 1)); }
step() { echo; echo "=== $*"; }
# setup_error MESSAGE - the run cannot go on: exit 2
setup_error() { echo "error: $*" >&2; exit 2; }

################################################################################
# 1. prerequisites

# check_prerequisites - exits 2, saying what to install, unless every tool the
# run needs is there and the environment names a valid image and fault
check_prerequisites() {
  local missing=()
  if ! command -v "${qemu}" > /dev/null || [ ! -r "${qemu_efi}" ]; then
    command -v "${qemu}" > /dev/null || missing+=("${qemu}")
    [ -r "${qemu_efi}" ] || missing+=("${qemu_efi}")
    echo "error: make check-appliance needs qemu-system-aarch64 and the arm64 uefi firmware" >&2
    echo "QEMU_EFI.fd, from the packages qemu-system-arm and qemu-efi-aarch64. not found: ${missing[*]}" >&2
    echo "install them with: sudo apt install qemu-system-arm qemu-efi-aarch64" >&2
    exit 2
  fi
  local tool
  for tool in ssh ssh-keygen debugfs e2fsck partx timeout; do
    command -v "${tool}" > /dev/null || missing+=("${tool}")
  done
  [ -z "${APPLIANCE_IMAGE}" ] && ! command -v docker > /dev/null && missing+=(docker)
  if [ ${#missing[@]} -gt 0 ]; then
    setup_error "make check-appliance needs ${missing[*]} (packages openssh-client, e2fsprogs, util-linux, coreutils, and docker to build the image)"
  fi
  case "${APPLIANCE_FAULT}" in
    '' | wizard | local-rtc ) ;;
    * ) setup_error "APPLIANCE_FAULT='${APPLIANCE_FAULT}': it is wizard or local-rtc" ;;
  esac
  if [ -n "${APPLIANCE_IMAGE}" ] && [ ! -f "${APPLIANCE_IMAGE}" ]; then
    setup_error "APPLIANCE_IMAGE=${APPLIANCE_IMAGE}: no such file"
  fi
  [[ "${boot_timeout}" =~ ^[0-9]+$ ]] || setup_error "APPLIANCE_BOOT_TIMEOUT='${boot_timeout}' is not a number of seconds"
}

################################################################################
# 2. the image

# build_image - builds the image in the integration container and sets image
# to it, under build/appliance/
build_image() {
  # shellcheck source=tests/integration/docker.sh
  . tests/integration/docker.sh
  local version_id="${UBUNTU_VERSION_ID:?UBUNTU_VERSION_ID is not set. run 'make check-appliance'}"
  local cache="${SCA_APPLIANCE_CACHE:-sca-check-appliance-downloads}"
  echo "building the uefi-arm64 image in ubuntu:${version_id%%-*}, privileged, downloads cache in docker volume ${cache}"
  echo "the first run downloads the armbian image (~1 GB); every run the arm64 packages."
  create_integration_container "${version_id}" "${cache}" tests/integration/appliance_image.sh || \
    setup_error "could not create the build container"
  docker start -a "${integration_cid}" || setup_error "the image build failed, see above"
  rm -f build/appliance/*.sca.img build/appliance/*.sca.img.options
  docker cp "${integration_cid}":/out/. build/appliance/ || setup_error "could not copy the image out of the container"
  remove_integration_container
  image="$(find build/appliance -maxdepth 1 -name '*.sca.img' | head -n 1)"
  [ -n "${image}" ] || setup_error "the build container left no image"
  image="${PWD}/${image}"
}

################################################################################
# 3. the throwaway copy

# image_debugfs COMMAND_FILE - runs debugfs commands on the root file system
# of the copy. fails, showing the output, on any error message: debugfs
# itself exits 0 whatever happens. it echoes each command as 'debugfs: ...',
# and an error on a line of its own
image_debugfs() {
  local output
  output="$(debugfs -w -f "$1" "${copy}?offset=${root_offset}" 2>&1)"
  if printf '%s\n' "${output}" | grep -vE '^debugfs [0-9.]+ |^debugfs: |^Allocated inode: [0-9]+$|^$' | grep -q .; then
    printf '%s\n' "${output}" >&2
    return 1
  fi
}
# image_cat PATH - prints a file of the copy's root file system
image_cat() {
  debugfs -R "cat $1" "${copy}?offset=${root_offset}" 2> /dev/null
}
# put_file LOCAL PATH MODE [UID GID] - the debugfs commands that replace PATH
# of the image with LOCAL: a regular file with MODE (octal), owned by root or
# by UID:GID
put_file() {
  echo "rm $2"
  echo "write $1 $2"
  echo "sif $2 mode 0100$3"
  echo "sif $2 uid ${4:-0}"
  echo "sif $2 gid ${5:-0}"
}
# put_folder PATH MODE [UID GID] - the debugfs commands that make a folder
put_folder() {
  echo "mkdir $1"
  echo "sif $1 mode 040$2"
  echo "sif $1 uid ${3:-0}"
  echo "sif $1 gid ${4:-0}"
}

# prepare_copy - copies the image into the work folder, gives it room to grow,
# adds the test user and a serial getty, and injects APPLIANCE_FAULT
prepare_copy() {
  copy="${work}/disk.img"
  cp --sparse=always "${image}" "${copy}" || setup_error "could not copy ${image} to ${work}"
  local root_partition
  root_partition="$(bash -c ". '${sca_script}'; get_sca_usb_stick_board_field uefi-arm64 root_partition")"
  local start
  start="$(partx -g -o START -n "${root_partition}" "${copy}" 2> /dev/null | tr -d ' ')"
  [[ "${start}" =~ ^[0-9]+$ ]] || setup_error "${image}: no partition ${root_partition}"
  root_offset=$((start * 512))
  image_cat /etc/armbian-release | grep -q '^BOARD=uefi-arm64$' || \
    setup_error "${image}: partition ${root_partition} is not the root file system of an armbian uefi-arm64 image"

  # the test user: the harness cannot log in as root, whose password the image
  # expires (#242), and must not set it before the checks that look at it
  ssh-keygen -q -t ed25519 -N '' -C "${test_user}" -f "${work}/key" || setup_error "ssh-keygen failed"
  image_cat /etc/passwd > "${work}/passwd"
  image_cat /etc/shadow > "${work}/shadow"
  image_cat /etc/group > "${work}/group"
  if ! { grep -q '^root:' "${work}/passwd" && grep -q '^root:' "${work}/shadow" && \
      grep -q '^shadow:' "${work}/group"; }; then
    setup_error "could not read /etc/passwd, /etc/shadow and /etc/group of ${image}"
  fi
  local shadow_gid
  shadow_gid="$(awk -F: '$1 == "shadow" { print $3 }' "${work}/group")"
  echo "${test_user}:x:${test_uid}:${test_uid}:sca make check-appliance:/home/${test_user}:/bin/bash" >> "${work}/passwd"
  echo "${test_user}:*:20000:0:99999:7:::" >> "${work}/shadow"
  echo "${test_user}:x:${test_uid}:" >> "${work}/group"
  echo "${test_user} ALL=(ALL) NOPASSWD: ALL" > "${work}/sudoers"
  {
    put_file "${work}/passwd" /etc/passwd 644
    put_file "${work}/shadow" /etc/shadow 640 0 "${shadow_gid}"
    put_file "${work}/group" /etc/group 644
    put_file "${work}/sudoers" "/etc/sudoers.d/${test_user}" 440
    put_folder "/home/${test_user}" 750 ${test_uid} ${test_uid}
    put_folder "/home/${test_user}/.ssh" 700 ${test_uid} ${test_uid}
    put_file "${work}/key.pub" "/home/${test_user}/.ssh/authorized_keys" 600 ${test_uid} ${test_uid}
    # a getty on the serial console, where the wizard shows (the kernel's
    # console is tty1 only). it uses the image's own serial-getty@ drop-ins
    echo "symlink /etc/systemd/system/getty.target.wants/serial-getty@ttyAMA0.service /usr/lib/systemd/system/serial-getty@.service"
    # every connection reaches the guest from qemu's one user network address,
    # so sshd's penalties for a handshake cut short (slow under emulation)
    # would lock the harness out. only where this sshd knows the keyword: an
    # unknown one stops sshd
    if image_cat /usr/sbin/sshd | grep -aq PerSourcePenalties; then
      echo "PerSourcePenalties no" > "${work}/sshd.conf"
      put_file "${work}/sshd.conf" "/etc/ssh/sshd_config.d/zz-${test_user}.conf" 644
    fi
  } > "${work}/debugfs.user"
  # rm of a file that is not there is not an error
  grep -v '^rm ' "${work}/debugfs.user" > "${work}/debugfs.user.strict"
  grep '^rm ' "${work}/debugfs.user" > "${work}/debugfs.rm"
  debugfs -w -f "${work}/debugfs.rm" "${copy}?offset=${root_offset}" > /dev/null 2>&1
  image_debugfs "${work}/debugfs.user.strict" || setup_error "could not add the test user to the copy of ${image}"

  case "${APPLIANCE_FAULT}" in
    wizard )
      # armbian's marker and the root autologin on the consoles, as in the
      # image before #242
      : > "${work}/not_logged_in_yet"
      # shellcheck disable=SC2016 # $TERM is for systemd, not this shell
      printf '[Service]\nExecStart=\nExecStart=-/sbin/agetty --noissue --autologin root %%I $TERM\nType=idle\n' \
        > "${work}/autologin.conf"
      {
        put_file "${work}/not_logged_in_yet" /root/.not_logged_in_yet 644
        put_folder /etc/systemd/system/getty@.service.d 755
        put_file "${work}/autologin.conf" /etc/systemd/system/getty@.service.d/override.conf 644
        put_folder /etc/systemd/system/serial-getty@.service.d 755
        put_file "${work}/autologin.conf" /etc/systemd/system/serial-getty@.service.d/override.conf 644
      } > "${work}/debugfs.fault"
      ;;
    local-rtc )
      printf '0.0 0 0.0\n0\nLOCAL\n' > "${work}/adjtime"
      put_file "${work}/adjtime" /etc/adjtime 644 > "${work}/debugfs.fault"
      ;;
  esac
  if [ -n "${APPLIANCE_FAULT}" ]; then
    echo "APPLIANCE_FAULT=${APPLIANCE_FAULT}: injected into the copy. the run must fail."
    grep -E '^(rm|mkdir) ' "${work}/debugfs.fault" > "${work}/debugfs.rm"
    grep -vE '^(rm|mkdir) ' "${work}/debugfs.fault" > "${work}/debugfs.fault.strict"
    debugfs -w -f "${work}/debugfs.rm" "${copy}?offset=${root_offset}" > /dev/null 2>&1
    image_debugfs "${work}/debugfs.fault.strict" || setup_error "could not inject APPLIANCE_FAULT=${APPLIANCE_FAULT}"
  fi
  e2fsck -fn "${copy}?offset=${root_offset}" > "${work}/e2fsck.log" 2>&1 || \
    { cat "${work}/e2fsck.log" >&2; setup_error "the root file system of the copy is damaged after the changes"; }
  # room for the first boot's resize and the package install
  truncate -s +2G "${copy}" || setup_error "could not grow ${copy}"
}

################################################################################
# 4. the guest

# start_guest - boots the copy in qemu, in the background, with ssh forwarded
# from a free port on 127.0.0.1. a port taken since it was picked is retried
start_guest() {
  for _ in 1 2 3 4 5; do
    port=$((20000 + RANDOM % 40000))
    # acpi=off: with acpi, edk2 hands the kernel no device tree, so the
    # profile could not be detected. romfile= : no pxe rom (ipxe-qemu) is
    # needed. -cpu max,pauth-impdef=on is the fastest cpu under tcg.
    if "${qemu}" -M virt,acpi=off -cpu max,pauth-impdef=on -smp 4 -m 4G \
        -bios "${qemu_efi}" -display none -monitor none \
        -device qemu-xhci -drive if=none,id=disk,file="${copy}",format=raw -device usb-storage,drive=disk \
        -netdev user,id=net,restrict=on,hostfwd=tcp:127.0.0.1:${port}-:22 \
        -device virtio-net-pci,netdev=net,romfile= \
        -serial file:"${console}" -daemonize -pidfile "${work}/qemu.pid" 2> "${work}/qemu.err"; then
      echo "qemu started: ssh on 127.0.0.1:${port}, serial console in ${console}"
      return 0
    fi
    grep -qi 'forward' "${work}/qemu.err" || break
  done
  cat "${work}/qemu.err" >&2
  setup_error "qemu did not start"
}
# qemu_pid - the pid of the running qemu, empty when it is not running
qemu_pid() {
  local pid
  pid="$(cat "${work}/qemu.pid" 2> /dev/null)"
  [[ "${pid}" =~ ^[0-9]+$ ]] && [[ "$(cat "/proc/${pid}/comm" 2> /dev/null)" == qemu* ]] && echo "${pid}"
}
# guest_ssh ARGS... - ssh to the guest as the test user, over one shared
# connection: a handshake takes seconds under emulation
guest_ssh() {
  ssh -F /dev/null -p "${port}" -i "${work}/key" \
    -o BatchMode=yes -o IdentitiesOnly=yes -o StrictHostKeyChecking=no \
    -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=30 \
    -o ControlMaster=auto -o ControlPath="${work}/ssh.%C" -o ControlPersist=600 \
    "$@"
}
# guest COMMAND - runs a shell command in the guest as the test user. gives up
# after GUEST_TIMEOUT seconds (default 600). when ssh itself fails (255), the
# command never ran: that is recorded in ssh-failures, and fails the run, so
# no check passes on an answer it never got
guest() {
  local status
  timeout "${GUEST_TIMEOUT:-600}" guest_ssh "${test_user}@127.0.0.1" "$@"
  status=$?
  [ ${status} = 255 ] && [ -z "${GUEST_PROBE}" ] && echo "$*" >> "${work}/ssh-failures"
  return ${status}
}
# wait_for_ssh - waits for ssh in the guest, up to the boot timeout. fails
# when it never comes, or qemu exits
wait_for_ssh() {
  local deadline=$((SECONDS + boot_timeout))
  while [ ${SECONDS} -lt ${deadline} ]; do
    if [ -z "$(qemu_pid)" ]; then
      fail "boot: qemu exited before ssh came up"
      return 1
    fi
    GUEST_PROBE=1 GUEST_TIMEOUT=90 guest true 2> /dev/null && return 0
    sleep 5
  done
  fail "boot: no ssh within ${boot_timeout}s (APPLIANCE_BOOT_TIMEOUT)"
  return 1
}
# stop_guest - powers the guest off, and kills qemu if it does not stop
stop_guest() {
  local pid
  pid="$(qemu_pid)"
  [ -z "${pid}" ] && return
  GUEST_PROBE=1 GUEST_TIMEOUT=30 guest sudo -n systemctl poweroff > /dev/null 2>&1
  local tries=0
  while [ -n "$(qemu_pid)" ] && [ ${tries} -lt 60 ]; do
    sleep 1
    tries=$((tries + 1))
  done
  kill_guest
}
kill_guest() {
  local pid
  pid="$(qemu_pid)"
  [ -z "${pid}" ] && return
  kill "${pid}" 2> /dev/null
  local tries=0
  while [ -e "/proc/${pid}" ] && [ ${tries} -lt 10 ]; do
    sleep 1
    tries=$((tries + 1))
  done
  kill -9 "${pid}" 2> /dev/null
}

################################################################################
# 5. the checks

# unit_state UNIT - systemctl is-enabled of a unit in the guest, not-found
# when there is no such unit
unit_state() {
  local state
  state="$(guest systemctl is-enabled -- "$1" 2>&1)"
  case "${state}" in
    *"No such file or directory"* | *"not found"* ) state=not-found ;;
  esac
  printf '%s\n' "${state}" | head -n 1
}

# each check needs an answer from the guest: no answer is a failure, never
# the absence of what it looks for
check_wizard_files() {
  case "$(guest 'if sudo -n test -e /root/.not_logged_in_yet; then echo present; else echo absent; fi' 2> /dev/null)" in
    absent ) pass "wizard: no /root/.not_logged_in_yet" ;;
    present ) fail "wizard: /root/.not_logged_in_yet is there, so armbian's first-login wizard runs at the first root login" ;;
    * ) fail "wizard: could not look for /root/.not_logged_in_yet in the guest" ;;
  esac
  local units autologin
  if ! units="$(guest systemctl cat getty@tty1.service serial-getty@ttyAMA0.service 2> /dev/null)" || \
      [[ "${units}" != *ExecStart=* ]]; then
    fail "wizard: could not read the getty units of the guest"
    return
  fi
  autologin="$(printf '%s\n' "${units}" | grep -E '^[[:space:]]*ExecStart=.*(--autologin|armbian-autologin)')"
  if [ -n "${autologin}" ]; then
    fail "wizard: a getty logs root in automatically: ${autologin}"
  else
    pass "wizard: no getty logs root in automatically"
  fi
}

check_network_wait() {
  local unit state bad=''
  for unit in "${wait_online_units[@]}"; do
    state="$(unit_state "${unit}")"
    case "${state}" in
      masked | not-found ) ;;
      * ) bad="${bad:+${bad}, }${unit} is ${state}" ;;
    esac
  done
  if [ -n "${bad}" ]; then
    fail "network wait: the boot waits for a network: ${bad}"
  else
    pass "network wait: ${wait_online_units[*]} masked or absent"
  fi
}

# local_rtc - timedatectl's LocalRTC in the guest: no when the rtc holds utc
local_rtc() { guest timedatectl show -p LocalRTC --value 2> /dev/null; }
check_local_rtc() {
  local value
  value="$(local_rtc)"
  if [ "${value}" = no ]; then
    pass "rtc: timedatectl reports RTC in local TZ: no"
  else
    fail "rtc: timedatectl reports LocalRTC=${value:-nothing}, not no: the rtc holds local time (#241)"
  fi
}

check_timezone_and_locale() {
  local timezone lang
  timezone="$(guest timedatectl show -p Timezone --value 2> /dev/null)"
  if [ "${timezone}" = "${expected_timezone}" ]; then
    pass "timezone: ${timezone}"
  else
    fail "timezone: ${timezone:-none}, not ${expected_timezone}"
  fi
  lang="$(guest sed -n 's/^LANG=//p' /etc/locale.conf 2> /dev/null | tr -d '"')"
  if [ "${lang}" = "${expected_lang}" ]; then
    pass "locale: LANG=${lang} in /etc/locale.conf"
  else
    fail "locale: LANG=${lang:-none} in /etc/locale.conf, not ${expected_lang}"
  fi
}

# check_sca_install - a login shell runs /etc/profile.d/sca.sh, which installs
# sca from the packages bundled in the image (sca install --air-gapped)
check_sca_install() {
  GUEST_TIMEOUT=1800 guest bash -lc true > "${work}/install.log" 2>&1
  # shellcheck disable=SC2016 # $HOME of the guest
  if guest 'test -x "$HOME/bin/sca" && "$HOME/bin/sca" --help' > /dev/null 2>&1; then
    pass "sca install: the first login installed sca in ~/bin from the image"
  else
    fail "sca install: no working ~/bin/sca after the first login. its output ends with: $(tail -n 5 "${work}/install.log" | tr '\n' ' ')"
    return
  fi
  local packages not_installed
  packages="$(bash -c ". '${sca_script}'; install_package_list core; install_package_list pkcs11; install_package_list yubikey" | \
    tr ' ' '\n' | sort -u | tr '\n' ' ')"
  # shellcheck disable=SC2086 # one argument per package
  not_installed="$(guest dpkg-query -W -f "'\${Package} \${db:Status-Status}\n'" ${packages} 2>&1 | \
    awk '$2 != "installed"' | paste -sd ' ' -)"
  if [ -z "${not_installed}" ]; then
    pass "sca install: the packages of sca install --yubikey-support are installed on arm64"
  else
    fail "sca install: not installed on arm64: ${not_installed}"
  fi
}

# commission - sets root's password, the commissioning step of
# docs/air-gapped-appliance.md 4.7, which the firstboot row of verify needs.
# the password is random, kept in the work folder and never shown
commission() {
  (umask 077 && printf 'root:%s\n' "$(head -c 24 /dev/urandom | base64 | tr -d '/+=')" > "${work}/root-password")
  if guest sudo -n chpasswd < "${work}/root-password"; then
    pass "commissioning: root's password set"
  else
    fail "commissioning: could not set root's password"
  fi
}

# verify - runs sca appliance verify in the guest, with the platform detected.
# sets verify_output and verify_status
verify() {
  verify_output="$(guest sudo -n /opt/sca/bin/sca appliance verify 2>&1)"
  verify_status=$?
}
# verify_row LABEL - the status of a row of verify_output: ok, FAIL, n/a,
# skipped, or empty when there is no such row
verify_row() {
  printf '%s\n' "${verify_output}" | awk -v label="$1" 'index($0, "  " label " ") == 1 { print $NF }'
}

check_verify() {
  verify
  printf '%s\n' "${verify_output}" | sed 's/^/    /'
  if [[ "${verify_output}" == "profile uefi-arm64 is a QEMU test platform"* ]]; then
    pass "verify: detected the uefi-arm64 profile, and says a pass verifies no board"
  else
    fail "verify: did not detect the uefi-arm64 profile: $(printf '%s\n' "${verify_output}" | head -n 1)"
  fi
  local failed_rows
  failed_rows="$(printf '%s\n' "${verify_output}" | awk '/^  / && $NF == "FAIL"' | sed -E 's/^  //; s/ {2,}/: /g' | paste -sd ';' -)"
  if [ "${verify_status}" = 0 ] && [ -z "${failed_rows}" ]; then
    pass "verify: sca appliance verify passes"
  else
    fail "verify: sca appliance verify exited ${verify_status}${failed_rows:+, failed rows: ${failed_rows}}"
  fi
  local label
  for label in "power cut" "rtc time" firstboot; do
    case "$(verify_row "${label}")" in
      skipped ) echo "NOTE: the verify row '${label}' was skipped: it was not checked" ;;
      n/a ) echo "NOTE: the verify row '${label}' is n/a for this profile: it was not checked" ;;
    esac
  done
  baseline_output="${verify_output}"
}

# verify_catches ROW WHAT APPLY REVERT - injects a fault in the running guest
# with the shell command APPLY, runs verify and passes only when it exits
# non-zero with ROW FAIL, then reverts with REVERT. a row this sca does not
# have, or that did not pass before the fault, is a SKIP, never a PASS
verify_catches() {
  local row=$1 what=$2 apply=$3 revert=$4 before state
  before="$(verify_output="${baseline_output}" verify_row "${row}")"
  if [ -z "${before}" ]; then
    skip "verify catches ${what}: this sca has no '${row}' row"
    return
  fi
  if [ "${before}" != ok ]; then
    skip "verify catches ${what}: the '${row}' row is ${before} without the fault, so the fault would prove nothing"
    return
  fi
  if ! guest "${apply}" > /dev/null 2>&1; then
    fail "verify catches ${what}: could not inject it (${apply})"
    return
  fi
  verify
  state="$(verify_row "${row}")"
  guest "${revert}" > /dev/null 2>&1 || fail "verify catches ${what}: could not revert it (${revert})"
  if [ "${state}" = FAIL ] && [ "${verify_status}" != 0 ]; then
    pass "verify catches ${what}: the '${row}' row fails and verify exits ${verify_status}"
  else
    fail "verify misses ${what}: the '${row}' row is ${state:-missing}, verify exits ${verify_status}"
  fi
}

check_verify_catches_faults() {
  # the harness's own LocalRTC check sees the fault, whether or not this sca
  # has the 'rtc time' row (#241)
  if guest sudo -n timedatectl set-local-rtc 1 > /dev/null 2>&1; then
    if [ "$(local_rtc)" = yes ]; then
      pass "the rtc check catches set-local-rtc 1: LocalRTC=yes"
    else
      fail "the rtc check misses set-local-rtc 1: LocalRTC=$(local_rtc)"
    fi
    guest sudo -n timedatectl set-local-rtc 0 > /dev/null 2>&1 || fail "could not revert set-local-rtc 1"
  else
    fail "could not run timedatectl set-local-rtc 1 in the guest"
  fi
  verify_catches "rtc time" "an rtc in local time" \
    "sudo -n timedatectl set-local-rtc 1" "sudo -n timedatectl set-local-rtc 0"
  if guest systemctl cat fake-hwclock-load.service > /dev/null 2>&1; then
    verify_catches hwclock "fake-hwclock unmasked" \
      "sudo -n systemctl unmask fake-hwclock-load.service" "sudo -n systemctl mask fake-hwclock-load.service"
  else
    skip "verify catches fake-hwclock unmasked: the image has no fake-hwclock-load.service"
  fi
  verify_catches firstboot "an armed first-login wizard" \
    "sudo -n touch /root/.not_logged_in_yet" "sudo -n rm -f /root/.not_logged_in_yet"
}

# console_text CONSOLE_LOG - the serial console log, without carriage returns
# and terminal escapes
console_text() {
  tr -d '\r' < "$1" | sed -E $'s/\x1b\\[[0-9;?]*[A-Za-z]//g; s/\x1b\\][^\x07\x1b]*(\x07|\x1b\\\\)?//g'
}
# check_console CONSOLE_LOG - what the serial console showed: a login prompt,
# with no automatic root login and none of the first-login wizard's prompts
check_console() {
  local text prompt found
  text="$(console_text "$1")"
  if [[ "${text}" == *" login:"* ]]; then
    pass "console: a login prompt on the serial console"
  else
    fail "console: no login prompt on the serial console, so it cannot show what the wizard does"
  fi
  if [[ "${text}" == *"(automatic login)"* ]]; then
    fail "console: root is logged in automatically on the serial console"
  else
    pass "console: no automatic root login"
  fi
  local group prompts=()
  for group in "first-login wizard" "locale list" tzselect; do
    case "${group}" in
      "first-login wizard" ) prompts=("${wizard_prompts[@]}") ;;
      "locale list" ) prompts=("${locale_prompts[@]}") ;;
      tzselect ) prompts=("${tzselect_prompts[@]}") ;;
    esac
    found=''
    for prompt in "${prompts[@]}"; do
      [[ "${text}" == *"${prompt}"* ]] && found="${found:+${found}, }'${prompt}'"
    done
    if [ -n "${found}" ]; then
      fail "console: the ${group} shows: ${found}"
    else
      pass "console: no ${group}"
    fi
  done
}
# wait_for_console - waits for the system to finish booting, and a little for
# the consoles to settle, so that a wizard has had the time to show
wait_for_console() {
  guest systemctl is-system-running --wait > /dev/null 2>&1
  local tries=0
  while [ ${tries} -lt 60 ] && ! [[ "$(console_text "${console}")" == *" login:"* ]]; do
    sleep 2
    tries=$((tries + 1))
  done
  sleep 10
}

################################################################################
# 6. cleanup

cleanup() {
  [ -n "${work}" ] && [ -n "${port}" ] && guest_ssh -O exit "${test_user}@127.0.0.1" > /dev/null 2>&1
  [ -n "${work}" ] && kill_guest
  declare -F remove_integration_container > /dev/null && remove_integration_container
  [ -n "${work}" ] && rm -rf "${work}"
}

main() {
  cd "$(dirname "$0")/../.." || exit 2
  qemu="${APPLIANCE_QEMU:-qemu-system-aarch64}"
  qemu_efi="${APPLIANCE_QEMU_EFI:-/usr/share/qemu-efi-aarch64/QEMU_EFI.fd}"
  boot_timeout="${APPLIANCE_BOOT_TIMEOUT:-1200}"
  sca_script="${PWD}/build/sca.sh"
  check_prerequisites
  [ -f "${sca_script}" ] || setup_error "${sca_script} not found: run 'make check-appliance'"

  work=''
  port=''
  trap cleanup EXIT
  trap 'exit 130' INT TERM
  mkdir -p build/appliance || exit 2

  step "image"
  if [ -n "${APPLIANCE_IMAGE}" ]; then
    image="$(cd "$(dirname "${APPLIANCE_IMAGE}")" && pwd)/$(basename "${APPLIANCE_IMAGE}")"
    echo "using APPLIANCE_IMAGE=${image}"
  else
    build_image
  fi
  work="$(mktemp -d "${PWD}/build/appliance/qemu.XXXXXX")" || exit 2
  console="${work}/console.log"
  prepare_copy

  step "boot (under emulation this takes minutes)"
  start_guest
  local started=${SECONDS}
  if wait_for_ssh; then
    echo "ssh up after $((SECONDS - started))s"
    step "checks"
    check_wizard_files
    check_network_wait
    check_local_rtc
    check_timezone_and_locale
    check_sca_install
    commission
    check_verify
    step "verify fails on each fault it is meant to catch"
    check_verify_catches_faults
    step "serial console"
    wait_for_console
    check_console "${console}"
    stop_guest
  else
    echo "the serial console ends with:"
    console_text "${console}" | tail -n 20
  fi

  step "result"
  if [ -s "${work}/ssh-failures" ]; then
    fail "ssh: lost the guest $(wc -l < "${work}/ssh-failures") time(s), first on: $(head -n 1 "${work}/ssh-failures")"
  fi
  echo "${failures} failed, ${skips} skipped"
  local check
  for check in "${failed_checks[@]}"; do
    echo "  failed: ${check}"
  done
  [ -n "${APPLIANCE_FAULT}" ] && echo "APPLIANCE_FAULT=${APPLIANCE_FAULT} was injected: this run is expected to fail."
  echo "uefi-arm64 in qemu: a pass here does not verify a ROCK64 or any other board."
  [ ${failures} -eq 0 ] || exit 1
}

# sourced by tests/test_appliance_qemu.sh for its functions
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  main "$@"
fi
