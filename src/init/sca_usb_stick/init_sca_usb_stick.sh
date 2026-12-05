################################################################################
# initialize the usb stick for booting offline secure environment
# by performing the following tasks
#
# - download live usb image
# - download ubuntu packages for offline installation
# - add a filesystem layer with the offline installations and sca to the live
#   usb image
# - create usb stick from live usb image
#
# parameters
#   ubuntu_version_id
#
# the ubuntu desktop iso boots with grub (bios and uefi) and its live root file
# system is a chain of squashfs layers, for example
#
#   minimal.squashfs <- minimal.standard.squashfs <- minimal.standard.live.squashfs
#
# the original iso image is not repacked. instead, the following files are added
# or replaced in a copy of it:
#
# /casper/<live layer>.sca.squashfs - a new layer on top of the live layer:
#     - /etc/apt/              - configuring apt to use local apt-mirror (only
#                                with --include-apt-mirror)
#     - /etc/bash_completion.d/- adding sca completion, generated from the sca
#                                running the build
#     - /etc/ssl/              - adding sca configuration related files
#     - /etc/profile.d/sca.sh  - installs sca on login, adds ~/bin/ to path,
#                                runs sca test on start as needed
#     - /opt/sca               - apt-mirror, packages, sca (the sca running the
#                                build), build-info (what sca it is, see add_sca)
# /boot/grub/grub.cfg          - boots directly into the live session with the
# /boot/grub/loopback.cfg        sca layer
# /md5sum.txt                  - checksums of the changed files
#
# the boot setup (el torito, mbr, efi partition) of the original image is
# replayed by xorriso unchanged.
#
# that is the image for --board pc, the default. for an arm board, such as
# --board rock64, the image is the armbian disk image of the board instead, see
# build_armbian_image. it gets the same /opt/sca, /etc/profile.d/sca.sh and
# packages, built for the board's architecture, copied into its root file
# system.

init_sca_usb_stick() {
  local skip_cleanup=false
  local test_image=false
  local include_apt_mirror=false
  local yubikey_support=false
  local exclude_pkcs11_support=false
  local no_cache_iso=false
  local board=pc
  local write_device=''

  local OPTS
  OPTS=$(getopt -o hstiyxonb:w: --long help,skip-cleanup,test-image,include-apt-mirror,yubikey-support,exclude-pkcs11-support,no-cache-iso,no-cache,board:,write: -n "init sca_usb_stick" -- "$@") || error "failed parsing options. use sca init sca_usb_stick -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        sca_usb_stick_help
        return
        ;;
      -s | --skip-cleanup )
        skip_cleanup=true
        shift
        ;;
      -t | --test-image )
        test_image=true
        shift
        ;;
      -i | --include-apt-mirror )
        include_apt_mirror=true
        shift
        ;;
      -y | --yubikey-support )
        yubikey_support=true
        shift
        ;;
      -x | --exclude-pkcs11-support )
        exclude_pkcs11_support=true
        shift
        ;;
      -o | --no-cache-iso | -n | --no-cache )
        no_cache_iso=true
        shift
        ;;
      -b | --board )
        board=$2
        shift 2
        ;;
      -w | --write )
        write_device=$2
        shift 2
        ;;
      -- )
        shift
        break
        ;;
      * )
        break
        ;;
    esac
  done

  # an arm board is an sca appliance, which keeps its ca keys on a yubikey
  # (docs/air-gapped-appliance.md), so its image always has the yubikey tools
  [ "$board" != pc ] && yubikey_support=true

  # use ubuntu version id specified below for the offline environment on sca usb
  # stick
  local ubuntu_version_id=${1:-$sca_ubuntu_version_id}
  check_sca_usb_stick_board "$board" $test_image $include_apt_mirror
  check_ubuntu_version_id "$ubuntu_version_id" "init sca_usb_stick"
  check_build_host_ubuntu_version "init sca_usb_stick"
  check_iso_image_tools $include_apt_mirror $board
  check_sca_to_ship
  # a device that can never be written is refused before the long build. the
  # checks run again, with the image's size, right before writing
  [ -n "$write_device" ] && check_sca_image_write_device "$write_device"

  log_detailed "init_sca_usb_stick: start (skip_cleanup=${skip_cleanup}, test_image=${test_image}, "\
    "yubikey_support=${yubikey_support}, "\
    "exclude_pkcs11_support=${exclude_pkcs11_support}, "\
    "include_apt_mirror=${include_apt_mirror}, ubuntu_version_id=${ubuntu_version_id}, board=${board}, "\
    "write_device=${write_device})"
  # extract the version number as all text preceeding the first - character
  local ubuntu_version_number=${ubuntu_version_id%%-*}
  # extract the version name as all text following the first - character
  local ubuntu_version_name=${ubuntu_version_id#*-}
  # NOTE: this method shall be called only in online environment.
  # the sca home folder for this (online) sca. it is not necessarily the same in
  # the offline environment.
  local sca_home_folder=~/.sca/
  #
  local test_folder_relative=test/
  # for test image, we hereby define where to mount the test results drive and
  # output the test results
  local test_folder=${sca_home_folder}${test_folder_relative}
  # the sca home folder relative to live_filesystem_folder
  local sca_home_relative=opt/sca/
  # the relative folder name in which to keep downloaded packages for installation
  # in offline environment
  local packages_folder_relative=packages/
  # repos folder relative to live_filesystem_sca_home_folder
  local repos_relative=apt-mirror/
  # the folder to use for iso image download
  local downloads_folder=${sca_home_folder}downloads/
  # the folder in which the originally downloaded iso image is mounted
  local iso_image_mount_folder=${sca_home_folder}iso_image/
  # the folder in which we keep the files to add to or replace in the original
  # iso image
  local iso_image_sca_folder=${sca_home_folder}iso_image_sca/
  # the folder holding the content of the sca filesystem layer
  local live_filesystem_folder=${sca_home_folder}live_filesystem/
  # the dpkg status file of the original live filesystem, used to resolve which
  # packages the offline environment is missing
  local live_dpkg_status_file=${iso_image_sca_folder}dpkg-status
  # the sca home folder in live filesystem while preparing for offline
  local live_filesystem_sca_home_folder=${live_filesystem_folder}${sca_home_relative}
  # packages folder - the location in which to keep downloaded packages for installation
  # in either online or offline environment
  local live_filesystem_packages_folder=${live_filesystem_sca_home_folder}${packages_folder_relative}
  # the folder within the live_filesystem_folder in which to keep the offline repositories
  local live_filesystem_repos_folder=${live_filesystem_sca_home_folder}${repos_relative}
  # the sca home folder fullpath when running offline booted from the live usb
  local offline_sca_home_folder=/${sca_home_relative}
  # repos folder fullpath when running offline booted from the live usb
  local offline_repos_folder=${offline_sca_home_folder}${repos_relative}

  if [ $board != pc ]; then
    build_armbian_image \
      $board \
      $ubuntu_version_name \
      $downloads_folder \
      ${sca_home_folder}armbian_image/ \
      $iso_image_sca_folder \
      $live_filesystem_folder \
      $live_filesystem_repos_folder \
      $live_filesystem_sca_home_folder \
      $offline_repos_folder \
      $live_filesystem_packages_folder \
      $test_folder_relative \
      $yubikey_support \
      $exclude_pkcs11_support \
      $skip_cleanup \
      $no_cache_iso \
      "$write_device"
    log_detailed "init_sca_usb_stick: finish (skip_cleanup=${skip_cleanup}, "\
      "yubikey_support=${yubikey_support}, "\
      "exclude_pkcs11_support=${exclude_pkcs11_support}, "\
      "ubuntu_version_id=${ubuntu_version_id}, board=${board})"
    return
  fi

  local original_iso_image
  original_iso_image=$(download_ubuntu_image ${ubuntu_version_number} ${downloads_folder}) || exit 1

  local test_suffix=''
  [ $test_image = true ] && test_suffix='-test'
  local new_iso_image_file=${original_iso_image%.iso}.sca${test_suffix}.iso
  local new_iso_options_file=$(get_sca_iso_options_file ${new_iso_image_file})
  local requested_options=$(get_sca_iso_options ${yubikey_support} ${include_apt_mirror} ${exclude_pkcs11_support})
  log_detailed "init_sca_usb_stick: new_iso_image_file ${new_iso_image_file}"
  # a test image must carry the sca being tested, so never reuse an old one
  if [ $test_image = true ] && [ -f ${new_iso_image_file} ]; then
    log_detailed "init_sca_usb_stick: removing the existing test image ${new_iso_image_file}"
    sudo rm -f ${new_iso_image_file} ${new_iso_options_file}
  fi
  if reuse_sca_image ${new_iso_image_file} "${requested_options}" "iso image" pc "$write_device"; then
    log_detailed "init_sca_usb_stick: finish (skip_cleanup=${skip_cleanup}, test_image=${test_image}, "\
      "yubikey_support=${yubikey_support}, "\
      "exclude_pkcs11_support=${exclude_pkcs11_support}, "\
      "include_apt_mirror=${include_apt_mirror}, ubuntu_version_id=${ubuntu_version_id})"
    return
  fi

  local live_layer_file_name
  live_layer_file_name=$(extract_iso_image_files \
    $original_iso_image \
    $iso_image_mount_folder \
    $iso_image_sca_folder \
    $live_dpkg_status_file) || exit 1
  # files staged by an earlier run (kept by -s, a -t build, or a failed run)
  # may be for other options or the test mode, and must not reach the image
  sudo rm -rf $live_filesystem_folder
  patch_live_filesystem \
    $live_filesystem_folder \
    $live_filesystem_repos_folder \
    $live_filesystem_sca_home_folder \
    $offline_repos_folder \
    $live_filesystem_packages_folder \
    $test_image \
    $test_folder_relative \
    $ubuntu_version_name \
    $include_apt_mirror \
    $yubikey_support \
    $exclude_pkcs11_support \
    $live_dpkg_status_file
  # an options file left from an earlier image must not vouch for this one
  rm -f ${new_iso_options_file}
  create_live_iso \
    $live_filesystem_folder \
    $live_layer_file_name \
    $original_iso_image \
    $iso_image_sca_folder \
    $new_iso_image_file \
    $test_image || exit 1
  echo "${requested_options}" > ${new_iso_options_file}
  [ $skip_cleanup != true ] && clean_up_live_usb_intermediary_files \
    $live_filesystem_folder \
    $iso_image_sca_folder \
    $original_iso_image \
    $no_cache_iso
  deliver_sca_image ${new_iso_image_file} pc "$write_device"
  log_detailed "init_sca_usb_stick: finish (skip_cleanup=${skip_cleanup}, test_image=${test_image}, "\
    "yubikey_support=${yubikey_support}, "\
    "exclude_pkcs11_support=${exclude_pkcs11_support}, "\
    "include_apt_mirror=${include_apt_mirror}, ubuntu_version_id=${ubuntu_version_id})"
}
sca_usb_stick_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
################################################################################
# returns the file next to the sca iso image recording the options it was built
# with, so a cached image is reused only for a run asking for the same options
get_sca_iso_options_file() {
  local sca_iso_image_file=$1

  echo ${sca_iso_image_file}.options
}
################################################################################
# prints what changes the content of the sca image, including the sca shipped
# on it (the sca running the build, by its sha256), one per line, in the form
# kept in the options file. so an image built by another sca is not reused.
get_sca_iso_options() {
  local yubikey_support=$1
  local include_apt_mirror=$2
  local exclude_pkcs11_support=$3

  echo "yubikey_support=${yubikey_support}"
  echo "include_apt_mirror=${include_apt_mirror}"
  echo "exclude_pkcs11_support=${exclude_pkcs11_support}"
  echo "sca_sha256=$(sha256sum "$(get_sca_script_file)" 2> /dev/null | cut -d ' ' -f 1)"
}
################################################################################
# reuses a sca image built by an earlier run. succeeds, printing the write
# instructions, when the image exists and its options file records the
# requested options. fails when there is no image to reuse. stops with an error
# when the image exists but is not known to be built with the requested options.
#
# parameters
#   sca_image_file    - the sca image
#   requested_options - the options asked for, as printed by get_sca_iso_options
#   image_kind        - what to call the image in the messages, e.g. iso image
#   board             - the board the image is for
#   write_device      - the --write device, empty to print the write instructions
reuse_sca_image() {
  local sca_image_file=$1
  local requested_options=$2
  local image_kind=$3
  local board=$4
  local write_device=$5

  [ -f ${sca_image_file} ] || return 1
  local options_file=$(get_sca_iso_options_file ${sca_image_file})
  # reuse the image only if it is known to be built with the requested options
  if ! [ -f ${options_file} ] || \
    [ "$(cat ${options_file})" != "${requested_options}" ]; then
    local cached_options="unknown - no ${options_file}"
    [ -f ${options_file} ] && cached_options=$(paste -sd " " ${options_file})
    >&2 echo "the ${image_kind} ${sca_image_file} was not built with the requested options."
    >&2 echo "  built with: ${cached_options}"
    >&2 echo "  requested:  ${requested_options//$'\n'/ }"
    error "remove it to build a new one: rm -f ${sca_image_file} ${options_file}" 1
  fi
  echo "the ${image_kind} $sca_image_file already exists. please use that one, or remove it to create another one."
  deliver_sca_image $sca_image_file $board "$write_device"
}
################################################################################
# the boards the sca usb stick image is built for. pc is the ubuntu desktop iso
# image for an x86 pc. each other board is an armbian disk image for that
# board, described by its row in get_sca_usb_stick_board_field.
get_sca_usb_stick_boards() {
  echo "pc rock64"
}
################################################################################
# prints a field of an arm board's row in the board table. adding a board means
# adding its row here and its name to get_sca_usb_stick_boards.
#
#   image_release  - the armbian release (a github release tag) the pinned
#                    image of the board for an ubuntu release comes from
#   image_file     - the pinned armbian image (a .img.xz), the only one used
#   image_size     - its size in bytes
#   image_sha256   - its sha256
#   image_url      - where it is downloaded from: the github release asset,
#                    never a "latest" or _current_ redirector
#   arch           - the debian architecture of the packages the board needs
#   root_partition - the number of the partition holding the root file system
#   boot_medium    - the medium the board boots the image from as written
#
# the image fields exist only for the ubuntu releases with a pinned image.
# moving to another image is a reviewed change of the pin, of
# src/appliance/platforms/rock64.conf and of docs/usb-boot-on-arm.md.
#
# parameters
#   board               - the board, for example rock64
#   field               - the field to print
#   ubuntu_version_name - the ubuntu release name, for example resolute
get_sca_usb_stick_board_field() {
  local board=$1
  local field=$2
  local ubuntu_version_name=$3

  case "${board}:${field}:${ubuntu_version_name}" in
    # the armbian community nightly, fetched and checked by the owner on
    # 2026-12-02 (sha256, xz -t), equal to the sha256 digest the github
    # releases api records for the asset (#227). armbian publishes no checksum
    # or signature for it and no longer mirrors the board on dl.armbian.com
    # (#143, #227), so it is trusted on first use, with github as the trust
    # anchor. see make check-armbian-image
    rock64:image_release:resolute ) echo "26.11.0-trunk.137" ;;
    rock64:image_file:resolute ) echo "Armbian_community_26.11.0-trunk.137_Rock64_resolute_current_6.18.64_minimal.img.xz" ;;
    rock64:image_size:resolute ) echo "378962644" ;;
    rock64:image_sha256:resolute ) echo "2f9a5005e1b14eb9e4877a2d135263f896d134d8cb89158b6fde220e2cc33091" ;;
    rock64:image_url:resolute ) echo "https://github.com/armbian/community/releases/download/$(get_sca_usb_stick_board_field ${board} image_release ${ubuntu_version_name})/$(get_sca_usb_stick_board_field ${board} image_file ${ubuntu_version_name})" ;;
    rock64:arch:* ) echo "arm64" ;;
    rock64:root_partition:* ) echo "1" ;;
    # the rk3328 boot rom reads spi, emmc and microsd, never usb (docs/usb-boot-on-arm.md)
    rock64:boot_medium:* ) echo "microSD card" ;;
  esac
}
################################################################################
# fails unless the board is supported, and supported with the requested options
#
# parameters
#   board               - the --board value
#   test_image          - whether --test-image is set
#   include_apt_mirror  - whether --include-apt-mirror is set
check_sca_usb_stick_board() {
  local board=$1
  local test_image=$2
  local include_apt_mirror=$3

  if [[ " $(get_sca_usb_stick_boards) " != *" ${board} "* ]]; then
    error "init sca_usb_stick: unknown board '${board}'. the supported boards are: $(get_sca_usb_stick_boards)." 1
  fi
  [ "$board" = pc ] && return
  if [ "$test_image" = true ]; then
    error "init sca_usb_stick: --test-image is not supported with --board ${board}. sca test boots the test image in qemu-system-x86_64, which cannot boot a ${board} image. build the ${board} image without --test-image." 1
  fi
  if [ "$include_apt_mirror" = true ]; then
    error "init sca_usb_stick: --include-apt-mirror is not supported with --board ${board}: the ubuntu $(get_sca_usb_stick_board_field ${board} arch) archive does not fit in the root file system of the ${board} image. build it without --include-apt-mirror; the packages sca needs are bundled regardless." 1
  fi
}
################################################################################
# the filesystem label of the test results disk. sca test creates the disk with
# this label and the test image only ever mounts a disk carrying it, so it never
# picks a disk by kernel name (at most 16 characters - the ext4 limit)
get_test_results_disk_label() {
  echo "sca-test-results"
}
################################################################################
# fails unless this host can build the sca usb stick image, an x86_64 host,
# and the tools used for building it are present
#
# parameters
#   include_apt_mirror - whether apt-mirror is needed as well
#   board              - the board the image is for, pc by default
check_iso_image_tools() {
  local include_apt_mirror=$1
  local board=${2:-pc}

  if ! is_usb_stick_build_host; then
    error "init sca_usb_stick: this host is $(build_host_architecture). the sca usb stick is amd64 and can only be built on an ${sca_usb_stick_build_architecture} host." 1
  fi

  local tools=(wget gpgv base64 sha256sum md5sum xorriso mksquashfs unsquashfs apt-get)
  # an armbian image is decompressed and its root file system loop mounted, and
  # the board's rtc overlay is compiled with dtc
  [ "$board" != pc ] && tools=(wget gpgv base64 sha256sum xz losetup apt-get dtc)
  [ "$include_apt_mirror" = true ] && tools+=(apt-mirror)
  local missing_tools=()
  for tool in "${tools[@]}"; do
    command -v $tool > /dev/null || missing_tools+=($tool)
  done
  if [ ${#missing_tools[@]} != 0 ]; then
    error "init sca_usb_stick: missing tools: ${missing_tools[*]}. run 'sca install --usb-stick-tools' to install them." 1
  fi
}
################################################################################
# prints the file of the sca that is running, its symlinks resolved. that is
# the sca shipped on the sca usb stick, whether it was run from ~/bin/sca,
# build/sca.sh or another install, or sourced.
get_sca_script_file() {
  readlink -f "${BASH_SOURCE[0]}"
}
################################################################################
# fails unless the sca that is running, the sca shipped on the sca usb stick,
# is a file that can be read. it is not when sca was run from a pipe, e.g.
# bash <(curl ...). the stick's sca completion is generated from it as well.
check_sca_to_ship() {
  local sca_file=$(get_sca_script_file)
  if [ ! -f "${sca_file}" ] || [ ! -r "${sca_file}" ]; then
    error "init sca_usb_stick: the running sca (${BASH_SOURCE[0]}) is not a readable file: the stick ships the sca that builds it. run an installed sca ('make deploy' or 'sca install') or build/sca.sh." 1
  fi
}
################################################################################
# downloads the SHA256SUMS file of an ubuntu version and its signature,
# SHA256SUMS.gpg, into the downloads folder, checks the signature and echoes the
# url of the folder they were downloaded from.
#
# the current releases are at https://releases.ubuntu.com/<major>.<minor>/,
# older ones are moved to https://old-releases.ubuntu.com/releases/<major>.<minor>/
# if neither can be reached, the previously downloaded files are used, after
# checking their signature again.
#
# a SHA256SUMS file without a good signature of the ubuntu cd image signing key
# always stops the build, and is removed together with its signature.
#
# parameters
#     version           - the ubuntu version, of form <major>.<minor>
#     downloads_folder  - the folder into which to download the files
#
# example call:
# download_ubuntu_sha256sums '26.04' ~/.sca/downloads/
download_ubuntu_sha256sums() {
  local version=$1
  local downloads_folder=$2

  log_detailed "download_ubuntu_sha256sums: start (version=${version}, downloads_folder=${downloads_folder})"
  local sums_file=$(get_ubuntu_sha256sums_file ${version} ${downloads_folder})
  local signature_file=$(get_ubuntu_sha256sums_signature_file ${version} ${downloads_folder})
  mkdir -p $downloads_folder
  local base_url
  for base_url in "https://releases.ubuntu.com/${version}/" \
      "https://old-releases.ubuntu.com/releases/${version}/"; do
    if wget --quiet -O "${sums_file}.new" "${base_url}SHA256SUMS"; then
      if ! wget --quiet -O "${signature_file}.new" "${base_url}SHA256SUMS.gpg"; then
        rm -f "${sums_file}.new" "${signature_file}.new"
        error "could not download ${base_url}SHA256SUMS.gpg, the signature of SHA256SUMS. an unsigned SHA256SUMS is never used." 1
      fi
      check_ubuntu_sha256sums_signature "${sums_file}.new" "${signature_file}.new" || exit 1
      if [ -n "$(get_latest_ubuntu_iso_filename ${version} "${sums_file}.new")" ]; then
        mv "${sums_file}.new" "${sums_file}"
        mv "${signature_file}.new" "${signature_file}"
        log_detailed "download_ubuntu_sha256sums: finish (base_url=${base_url})"
        echo "$base_url"
        return
      fi
    fi
    log_detailed "download_ubuntu_sha256sums: no ubuntu ${version} desktop image listed at ${base_url}"
  done
  rm -f "${sums_file}.new" "${signature_file}.new"
  if [ -f "${sums_file}" ]; then
    >&2 echo "could not download the ubuntu ${version} SHA256SUMS file. using the previously downloaded ${sums_file}."
    if [ ! -f "${signature_file}" ]; then
      rm -f "${sums_file}"
      error "the previously downloaded ${sums_file} has no signature file ${signature_file}. it was removed. connect to the internet to download it again." 1
    fi
    check_ubuntu_sha256sums_signature "${sums_file}" "${signature_file}" || exit 1
    echo "https://releases.ubuntu.com/${version}/"
    return
  fi
  error "could not download the ubuntu ${version} SHA256SUMS file from releases.ubuntu.com or old-releases.ubuntu.com." 1
}
get_ubuntu_sha256sums_file() {
  local version=$1
  local downloads_folder=$2

  echo "${downloads_folder}ubuntu-${version}-SHA256SUMS"
}
get_ubuntu_sha256sums_signature_file() {
  local version=$1
  local downloads_folder=$2

  echo "$(get_ubuntu_sha256sums_file ${version} ${downloads_folder}).gpg"
}
################################################################################
# the fingerprint of the Ubuntu CD Image Automatic Signing Key, which signs the
# SHA256SUMS files of the ubuntu releases. a SHA256SUMS file is trusted only
# when signed by this key.
get_ubuntu_cdimage_signing_key_fingerprint() {
  echo "843938DF228D22F7B3742BC0D94AA3F0EFE21092"
}
################################################################################
# prints the bundled, ascii armored, public key of the ubuntu cd image signing
# key. the build embeds src/init/sca_usb_stick/ubuntu-cdimage-keyring.asc here,
# so the key is never fetched from a keyserver. docs/air-gapped-operations.md
# tells how to update it.
get_ubuntu_cdimage_keyring() {
  cat <<'UBUNTU_CDIMAGE_KEYRING'
@@@UBUNTU CDIMAGE KEYRING@@@
UBUNTU_CDIMAGE_KEYRING
}
################################################################################
# checks a detached signature with gpgv against a bundled keyring only, never
# the user's, and prints the gpgv status lines. the caller decides from them:
# a VALIDSIG line ends with the fingerprint of the signing primary key.
#
# parameters
#   keyring_function  - the function printing the ascii armored keyring
#   signature_file    - the detached signature
#   signed_file       - the file it signs
get_gpgv_status() {
  local keyring_function=$1
  local signature_file=$2
  local signed_file=$3

  local keyring_file
  keyring_file=$(mktemp "${TMPDIR:-/tmp}/sca-keyring.XXXXXX") || \
    error "could not create a temporary file for the keyring of ${keyring_function}." 1
  # strip the armor: the header up to the empty line, the checksum and the footer
  ${keyring_function} | \
    sed -e '1,/^$/d' -e '/^=/d' -e '/^-----END/d' | base64 -d > "${keyring_file}"
  gpgv --status-fd 1 --keyring "${keyring_file}" "${signature_file}" "${signed_file}" 2> /dev/null
  rm -f "${keyring_file}"
}
################################################################################
# checks with gpgv that a SHA256SUMS file carries a good signature of the ubuntu
# cd image signing key, pinned by its fingerprint. otherwise removes the
# SHA256SUMS file and its signature and stops with an error telling why:
#
# - the SHA256SUMS file does not match the signature (it was modified)
# - the signature is made by a key other than the pinned one
# - the signature could not be checked (corrupt, or by an unknown key)
#
# parameters
#     sums_file       - the SHA256SUMS file
#     signature_file  - its detached signature, SHA256SUMS.gpg
check_ubuntu_sha256sums_signature() {
  local sums_file=$1
  local signature_file=$2

  log_detailed "check_ubuntu_sha256sums_signature: start (sums_file=${sums_file}, signature_file=${signature_file})"
  local fingerprint=$(get_ubuntu_cdimage_signing_key_fingerprint)
  local status
  status=$(get_gpgv_status get_ubuntu_cdimage_keyring "${signature_file}" "${sums_file}") || exit 1
  log_detailed "check_ubuntu_sha256sums_signature: gpgv status: ${status}"
  # VALIDSIG <key fingerprint> ... <primary key fingerprint>
  local signers=$(echo "${status}" | awk '$2 == "VALIDSIG" { print $NF }')
  if echo "${status}" | grep -q '^\[GNUPG:\] BADSIG '; then
    rm -f "${sums_file}" "${signature_file}"
    error "${sums_file} does not match its signature: it was modified. it was removed with its signature." 1
  elif echo "${signers}" | grep -qx "${fingerprint}"; then
    log_detailed "check_ubuntu_sha256sums_signature: finish (signed by ${fingerprint})"
    return
  elif [ -n "${signers}" ]; then
    rm -f "${sums_file}" "${signature_file}"
    error "${sums_file} is signed by ${signers//$'\n'/ }, not by the ubuntu cd image signing key ${fingerprint}. it was removed with its signature." 1
  fi
  rm -f "${sums_file}" "${signature_file}"
  error "the signature ${signature_file} could not be checked with the ubuntu cd image signing key ${fingerprint}. ${sums_file} was removed with its signature." 1
}
################################################################################
# echoes the file name of the latest point release or re-spin desktop iso image
# listed in a SHA256SUMS file, for example ubuntu-24.04.5.1-desktop-amd64.iso.
# images are ordered by (point, respin), a missing component counting as 0, so
# 26.04 < 26.04.1 < 26.04.1.1 < 26.04.2. echoes nothing when none is listed.
#
# parameters
#     version   - the ubuntu version, of form <major>.<minor>
#     sums_file - the SHA256SUMS file
get_latest_ubuntu_iso_filename() {
  local version=$1
  local sums_file=$2

  local iso_regex="^ubuntu-${version//./\\.}(\\.([0-9]+)(\\.([0-9]+))?)?-desktop-amd64\\.iso$"
  local latest_file=""
  local latest_point=-1
  local latest_respin=-1
  local file point respin
  while read -r _ file; do
    file=${file#\*}
    if [[ $file =~ $iso_regex ]]; then
      log_verbose "get_latest_ubuntu_iso_filename: candidate ${file}"
      point=$((10#${BASH_REMATCH[2]:-0}))
      respin=$((10#${BASH_REMATCH[4]:-0}))
      if [ $point -gt $latest_point ] || \
         { [ $point -eq $latest_point ] && [ $respin -gt $latest_respin ]; }; then
        latest_point=$point
        latest_respin=$respin
        latest_file=$file
      fi
    fi
  done < "$sums_file"
  log_verbose "get_latest_ubuntu_iso_filename: picked ${latest_file:-none} (version=${version})"
  echo "$latest_file"
}
################################################################################
# downloads the latest point release of the ubuntu desktop iso image, checks it
# against the signed SHA256SUMS and echoes the downloaded image file name.
#
# an image already in the downloads folder, downloaded by an earlier run or put
# there by the user, is used only when it matches too. otherwise the build stops
# and the image is left for the user to remove: sca moves a download into place
# only after checking it, so a mismatch means the file changed afterwards.
#
# parameters
#     version           - the version of ubuntu to download iso file for. needs
#                         to be of form <major>.<minor>, for example 26.04
#     downloads_folder  - the folder into which to download the iso file
#
# example call:
# download_ubuntu_image '26.04' ~/.sca/downloads/
download_ubuntu_image() {
  local version=$1
  local downloads_folder=$2

  log_detailed "download_ubuntu_image: start (version=${version}, downloads_folder=${downloads_folder})"
  local base_url
  base_url=$(download_ubuntu_sha256sums ${version} ${downloads_folder}) || exit 1
  local sums_file=$(get_ubuntu_sha256sums_file ${version} ${downloads_folder})
  local file=$(get_latest_ubuntu_iso_filename ${version} ${sums_file})
  local downloaded_file=${downloads_folder}$file
  local expected_sum=$(grep -E " \*?${file//./\\.}$" ${sums_file} | cut -d ' ' -f 1)
  if [ -f $downloaded_file ]; then
    log_detailed "download_ubuntu_image: local image found. checking it."
    if [ "$(sha256sum $downloaded_file | cut -d ' ' -f 1)" = "$expected_sum" ]; then
      echo $downloaded_file
      log_detailed "download_ubuntu_image: finish (version=${version}, downloads_folder=${downloads_folder})"
      return
    fi
    error "the local image $downloaded_file does not match the signed SHA256SUMS. it is not used. remove it to download it again: rm -f $downloaded_file" 1
  fi
  >&2 echo "downloading ${base_url}${file}. this may take a while..."
  if ! wget --append-output ${log_file} -O ${downloaded_file}.part ${base_url}${file}; then
    rm -f ${downloaded_file}.part
    error "failed downloading ${base_url}${file}." 1
  fi
  if [ "$(sha256sum ${downloaded_file}.part | cut -d ' ' -f 1)" != "$expected_sum" ]; then
    rm -f ${downloaded_file}.part
    error "the downloaded ${file} does not match the signed SHA256SUMS. the image was removed." 1
  fi
  mv ${downloaded_file}.part ${downloaded_file}
  echo $downloaded_file
  log_detailed "download_ubuntu_image: finish (version=${version}, downloads_folder=${downloads_folder})"
}
################################################################################
# checks that an armbian image is the pinned image of the board for the ubuntu
# release: its size, then its sha256. otherwise stops with an error naming the
# expected value and the actual one, after removing the image if asked to.
#
# parameters
#     image_file          - the .img.xz image
#     board               - the board, for example rock64
#     ubuntu_version_name - the ubuntu release name, for example resolute
#     remove_image        - true to remove the image when the check fails
check_armbian_image() {
  local image_file=$1
  local board=$2
  local ubuntu_version_name=$3
  local remove_image=$4

  log_detailed "check_armbian_image: start (image_file=${image_file}, board=${board}, ubuntu_version_name=${ubuntu_version_name})"
  local expected_size=$(get_sca_usb_stick_board_field ${board} image_size ${ubuntu_version_name})
  local expected_sum=$(get_sca_usb_stick_board_field ${board} image_sha256 ${ubuntu_version_name})
  local what actual expected
  actual=$(stat -c %s "${image_file}")
  if [ "${actual}" != "${expected_size}" ]; then
    what="size"
    expected=${expected_size}
  else
    actual=$(sha256sum "${image_file}" | cut -d ' ' -f 1)
    if [ "${actual}" = "${expected_sum}" ]; then
      log_detailed "check_armbian_image: finish (size ${expected_size}, sha256 ${expected_sum})"
      return
    fi
    what="sha256"
    expected=${expected_sum}
  fi
  if [ "${remove_image}" = true ]; then
    rm -f "${image_file}"
    error "the downloaded ${image_file%.part} is not the pinned ${board} image: its ${what} is ${actual}, not ${expected}. it was removed." 1
  fi
  error "the local image ${image_file} is not the pinned ${board} image: its ${what} is ${actual}, not ${expected}. it is not used. remove it to download it again: rm -f ${image_file}" 1
}
################################################################################
# downloads the pinned armbian image of a board, checks its size and sha256
# against the pin in the board table and echoes the image file name, for example
# ~/.sca/downloads/Armbian_community_26.11.0-trunk.137_Rock64_resolute_current_6.18.64_minimal.img.xz
#
# an image already in the downloads folder under the pinned name, downloaded
# by an earlier run or put there by hand, is checked again and used without
# any network access. a downloaded image that fails the check is removed. an
# image already in the downloads folder that fails it is left for the user to
# remove, as download_ubuntu_image does.
#
# parameters
#     board               - the board, for example rock64
#     ubuntu_version_name - the ubuntu release name, for example resolute
#     downloads_folder    - the folder into which to download the image
#
# example call:
# download_armbian_image rock64 resolute ~/.sca/downloads/
download_armbian_image() {
  local board=$1
  local ubuntu_version_name=$2
  local downloads_folder=$3

  log_detailed "download_armbian_image: start (board=${board}, ubuntu_version_name=${ubuntu_version_name}, downloads_folder=${downloads_folder})"
  local file=$(get_sca_usb_stick_board_field ${board} image_file ${ubuntu_version_name})
  if [ -z "${file}" ]; then
    error "no pinned armbian image of the ${board} for ${ubuntu_version_name}." 1
  fi
  local image_url=$(get_sca_usb_stick_board_field ${board} image_url ${ubuntu_version_name})
  local downloaded_file=${downloads_folder}${file}
  mkdir -p ${downloads_folder}
  if [ -f "${downloaded_file}" ]; then
    log_detailed "download_armbian_image: local image found. checking it."
    check_armbian_image "${downloaded_file}" ${board} ${ubuntu_version_name} false || exit 1
    echo "${downloaded_file}"
    log_detailed "download_armbian_image: finish (board=${board}, ubuntu_version_name=${ubuntu_version_name}, downloads_folder=${downloads_folder})"
    return
  fi
  >&2 echo "downloading ${image_url}. this may take a while..."
  if ! wget --append-output ${log_file} -O "${downloaded_file}.part" "${image_url}"; then
    rm -f "${downloaded_file}.part"
    error "could not download ${image_url}. armbian publishes no signed image of the ${board} and no longer mirrors it, so sca uses only the pinned ${file} (size $(get_sca_usb_stick_board_field ${board} image_size ${ubuntu_version_name}), sha256 $(get_sca_usb_stick_board_field ${board} image_sha256 ${ubuntu_version_name})). to build offline, put that file into ${downloads_folder} by hand." 1
  fi
  check_armbian_image "${downloaded_file}.part" ${board} ${ubuntu_version_name} true || exit 1
  mv "${downloaded_file}.part" "${downloaded_file}"
  echo "${downloaded_file}"
  log_detailed "download_armbian_image: finish (board=${board}, ubuntu_version_name=${ubuntu_version_name}, downloads_folder=${downloads_folder})"
}
################################################################################
# builds the sca image for an arm board from the board's armbian image:
#
# - downloads and checks the armbian image, see download_armbian_image
# - decompresses it to <image>.sca.img
# - reads the dpkg status of its root file system
# - stages /opt/sca, /etc/profile.d/sca.sh and the packages for the board's
#   architecture with patch_live_filesystem, as for the pc image, plus the
#   appliance settings, see add_armbian_appliance_settings
# - stages the overlay that makes the board's battery-backed rtc rtc0, see
#   stage_armbian_rtc
# - copies the staged files into the root file system of the image, disarms
#   armbian's first-login wizard, see disarm_armbian_first_login, and enables
#   the rtc's i2c bus and the overlay in boot/armbianEnv.txt, see
#   enable_armbian_rtc
#
# nothing runs inside the image: sca is installed on the board at first login,
# as on the pc image, so no chroot or qemu-user is needed. the root file system
# is mounted only while reading the dpkg status and while copying, so a failed
# step in between leaves nothing mounted.
#
# parameters
#   board, ubuntu_version_name, downloads_folder, image_mount_folder (where to
#   mount the root file system), image_sca_folder (intermediary files), then
#   the folders and options patch_live_filesystem takes, then skip_cleanup,
#   no_cache_iso and write_device (the --write device, empty for none)
#
# NOTE: this function requires sudo priviledges to attach and mount the image
build_armbian_image() {
  local board=$1
  local ubuntu_version_name=$2
  local downloads_folder=$3
  local image_mount_folder=$4
  local image_sca_folder=$5
  local live_filesystem_folder=$6
  local live_filesystem_repos_folder=$7
  local live_filesystem_sca_home_folder=$8
  local offline_repos_folder=$9
  local live_filesystem_packages_folder=${10}
  local test_folder_relative=${11}
  local yubikey_support=${12}
  local exclude_pkcs11_support=${13}
  local skip_cleanup=${14}
  local no_cache_iso=${15}
  local write_device=${16}

  log_detailed "build_armbian_image: start (board=${board}, ubuntu_version_name=${ubuntu_version_name})"
  local original_image
  original_image=$(download_armbian_image ${board} ${ubuntu_version_name} ${downloads_folder}) || exit 1
  local new_image_file=${original_image%.img.xz}.sca.img
  local new_options_file=$(get_sca_iso_options_file ${new_image_file})
  local requested_options=$(get_sca_iso_options ${yubikey_support} false ${exclude_pkcs11_support})
  log_detailed "build_armbian_image: new_image_file ${new_image_file}"
  reuse_sca_image ${new_image_file} "${requested_options}" image ${board} "$write_device" && return
  local root_partition=$(get_sca_usb_stick_board_field ${board} root_partition)
  local live_dpkg_status_file=${image_sca_folder}dpkg-status
  # an options file left from an earlier image must not vouch for this one
  rm -f ${new_options_file}
  >&2 echo "decompressing ${original_image}..."
  if ! xz -dc ${original_image} > ${new_image_file}.part; then
    rm -f ${new_image_file}.part
    error "could not decompress ${original_image}." 1
  fi
  local loop_device
  loop_device=$(attach_armbian_image ${new_image_file}.part ${root_partition} ${image_mount_folder}) || \
    { rm -f ${new_image_file}.part; exit 1; }
  mkdir -p ${image_sca_folder}
  cp ${image_mount_folder}var/lib/dpkg/status ${live_dpkg_status_file}
  local copied=$?
  detach_armbian_image ${image_mount_folder} ${loop_device}
  if [ $copied != 0 ]; then
    rm -f ${new_image_file}.part
    error "could not read the dpkg status of ${original_image}." 1
  fi
  local apt_options=$(get_armbian_apt_options ${board} ${ubuntu_version_name} ${image_sca_folder}apt/)
  # files staged by an earlier run (kept by -s, or left by a failed run) may be
  # for another architecture or the test mode, and must not reach the image
  sudo rm -rf $live_filesystem_folder
  patch_live_filesystem \
    $live_filesystem_folder \
    $live_filesystem_repos_folder \
    $live_filesystem_sca_home_folder \
    $offline_repos_folder \
    $live_filesystem_packages_folder \
    false \
    $test_folder_relative \
    $ubuntu_version_name \
    false \
    $yubikey_support \
    $exclude_pkcs11_support \
    $live_dpkg_status_file \
    "${apt_options}"
  add_armbian_appliance_settings $live_filesystem_folder
  if ! stage_armbian_rtc ${board} $live_filesystem_folder $image_sca_folder; then
    rm -f ${new_image_file}.part
    error "could not stage the rtc bring-up of the ${board}. the image was removed." 1
  fi
  loop_device=$(attach_armbian_image ${new_image_file}.part ${root_partition} ${image_mount_folder}) || \
    { rm -f ${new_image_file}.part; exit 1; }
  copy_into_armbian_image $live_filesystem_folder $image_mount_folder && \
    enable_armbian_rtc ${board} $image_mount_folder
  copied=$?
  detach_armbian_image ${image_mount_folder} ${loop_device}
  if [ $copied != 0 ]; then
    rm -f ${new_image_file}.part
    error "could not add sca to ${new_image_file}. the image was removed." 1
  fi
  mv ${new_image_file}.part ${new_image_file}
  echo "${requested_options}" > ${new_options_file}
  echo "written: ${new_image_file}"
  [ $skip_cleanup != true ] && clean_up_live_usb_intermediary_files \
    $live_filesystem_folder \
    $image_sca_folder \
    $original_image \
    $no_cache_iso
  deliver_sca_image ${new_image_file} ${board} "$write_device"
  log_detailed "build_armbian_image: finish (board=${board}, ubuntu_version_name=${ubuntu_version_name})"
}
################################################################################
# attaches a disk image to a loop device, mounts the root file system on its
# partition and echoes the loop device. fails, leaving nothing attached or
# mounted, unless the partition holds an armbian root file system.
#
# parameters
#   image_file          - the disk image
#   root_partition      - the number of the root file system partition
#   image_mount_folder  - where to mount it
attach_armbian_image() {
  local image_file=$1
  local root_partition=$2
  local image_mount_folder=$3

  log_detailed "attach_armbian_image: start (image_file=${image_file}, root_partition=${root_partition}, image_mount_folder=${image_mount_folder})"
  local loop_device
  loop_device=$(sudo losetup --find --show --partscan ${image_file})
  if [ $? != 0 ] || [ -z "${loop_device}" ]; then
    error "could not attach ${image_file} to a loop device (sudo losetup failed, see above)." 1
  fi
  local root_device=${loop_device}p${root_partition}
  # the partition device node can show up a moment after losetup returns
  local tries=0
  while ! [ -b ${root_device} ] && [ $tries -lt 20 ]; do
    sleep 0.5
    tries=$((tries+1))
  done
  mkdir -p ${image_mount_folder}
  if ! sudo mount -t ext4 ${root_device} ${image_mount_folder}; then
    sudo losetup -d ${loop_device}
    rmdir ${image_mount_folder} 2> /dev/null
    error "could not mount ${root_device}, partition ${root_partition} of ${image_file}, at ${image_mount_folder} (sudo mount -t ext4 failed, see above)." 1
  fi
  if ! [ -f ${image_mount_folder}etc/armbian-release ] || \
      ! [ -f ${image_mount_folder}var/lib/dpkg/status ]; then
    detach_armbian_image ${image_mount_folder} ${loop_device}
    error "$(basename ${image_file}) does not have the expected layout: an armbian root file system, with etc/armbian-release and var/lib/dpkg/status, on partition ${root_partition}." 1
  fi
  echo ${loop_device}
  log_detailed "attach_armbian_image: finish (loop_device=${loop_device})"
}
################################################################################
# unmounts the root file system of a disk image and detaches its loop device
detach_armbian_image() {
  local image_mount_folder=$1
  local loop_device=$2

  log_detailed "detach_armbian_image: start (image_mount_folder=${image_mount_folder}, loop_device=${loop_device})"
  sudo umount ${image_mount_folder}
  sudo losetup -d ${loop_device}
  rmdir ${image_mount_folder}
  log_detailed "detach_armbian_image: finish"
}
################################################################################
# prints the apt-get options that resolve and download the packages for an arm
# board instead of this host: the board's architecture, from ports.ubuntu.com,
# where ubuntu publishes the arm archives. the sources are kept in apt_folder,
# so this host's apt configuration is never changed. the archive is checked
# with this host's ubuntu archive key, which signs ports.ubuntu.com too.
#
# parameters
#   board               - the board
#   ubuntu_version_name - the ubuntu release name, for example resolute
#   apt_folder          - the folder to keep the sources and lists in
get_armbian_apt_options() {
  local board=$1
  local ubuntu_version_name=$2
  local apt_folder=$3

  local arch=$(get_sca_usb_stick_board_field ${board} arch)
  mkdir -p ${apt_folder}sources.list.d ${apt_folder}lists/partial ${apt_folder}cache
  echo "Types: deb
URIs: http://ports.ubuntu.com/ubuntu-ports/
Suites: ${ubuntu_version_name} ${ubuntu_version_name}-security ${ubuntu_version_name}-updates
Components: main restricted universe
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg" > ${apt_folder}sources.list.d/ubuntu-ports.sources
  echo "-o APT::Architecture=${arch} -o APT::Architectures=${arch}" \
    "-o Dir::Etc::SourceList=/dev/null -o Dir::Etc::SourceParts=${apt_folder}sources.list.d" \
    "-o Dir::State::Lists=${apt_folder}lists -o Dir::Cache=${apt_folder}cache"
}
################################################################################
# adds the settings an armbian board needs as an air-gapped ca appliance to the
# staged files, as described in docs/air-gapped-appliance.md:
#
# - masks the fake-hwclock units (4.1): fake-hwclock-load sets the clock back
#   to a stale saved time at every boot (debian #1093227), which puts wrong
#   notBefore dates on the certificates the ca issues
# - keeps the journal on disk, bounded in size (4.6): armbian keeps it in RAM,
#   so it is gone at every power cut
# - masks the wait-online units (4.8): the appliance is offline by design, so
#   waiting for a network at boot only delays it
# - keeps the rtc in utc (2.4): the kernel reads the rtc as utc at boot, so the
#   time is right from the first instant, and it does not move an hour at a
#   daylight saving change, which an rtc in local time cannot record. the
#   time zone stays a display setting
#
# armbian-ramlog and the first-login wizard are disabled by
# copy_into_armbian_image, as that edits files of the image.
add_armbian_appliance_settings() {
  local live_filesystem_folder=$1

  log_detailed "add_armbian_appliance_settings: start (live_filesystem_folder=${live_filesystem_folder})"
  local systemd_system_folder=${live_filesystem_folder}etc/systemd/system/
  local journald_folder=${live_filesystem_folder}etc/systemd/journald.conf.d/
  sudo mkdir -p ${systemd_system_folder} ${journald_folder}
  local unit
  for unit in fake-hwclock-load.service fake-hwclock-save.service fake-hwclock-save.timer \
      systemd-networkd-wait-online.service NetworkManager-wait-online.service; do
    sudo ln -sfn /dev/null ${systemd_system_folder}${unit}
  done
  printf '[Journal]\nStorage=persistent\nSystemMaxUse=64M\nSystemMaxFileSize=8M\n' | \
    sudo tee ${journald_folder}zz-sca-appliance.conf > /dev/null
  printf '0.0 0 0.0\n0\nUTC\n' | sudo tee ${live_filesystem_folder}etc/adjtime > /dev/null
  log_detailed "add_armbian_appliance_settings: finish (live_filesystem_folder=${live_filesystem_folder})"
}
################################################################################
# copies the staged files into the mounted root file system of an armbian
# image, owned by root, disables armbian-ramlog, which keeps /var/log in RAM
# and so would lose the journal at a power cut (docs/air-gapped-appliance.md
# 4.6), and disarms the first-login wizard, see disarm_armbian_first_login.
# fails, saying why, if the files do not fit or root has no usable password.
#
# parameters
#   live_filesystem_folder  - the staged files
#   image_mount_folder      - where the root file system is mounted
copy_into_armbian_image() {
  local live_filesystem_folder=$1
  local image_mount_folder=$2

  log_detailed "copy_into_armbian_image: start (live_filesystem_folder=${live_filesystem_folder}, image_mount_folder=${image_mount_folder})"
  local needed=$(sudo du -sB1 ${live_filesystem_folder} | cut -f 1)
  local available=$(df --output=avail -B1 ${image_mount_folder} | tail -n 1 | tr -d ' ')
  if ! [ "${needed}" -lt "${available}" ] 2> /dev/null; then
    >&2 echo "the sca files (${needed} bytes) do not fit in the root file system of the image (${available} bytes free)."
    return 1
  fi
  # -d keeps the symbolic links, such as the unit masks. without -p, existing
  # folders of the image keep their owner and mode
  if ! sudo cp -dR ${live_filesystem_folder}. ${image_mount_folder}; then
    >&2 echo "could not copy ${live_filesystem_folder} into the image."
    return 1
  fi
  local ramlog_file=${image_mount_folder}etc/default/armbian-ramlog
  if [ -f ${ramlog_file} ]; then
    sudo sed -i 's/^ENABLED=.*/ENABLED=false/' ${ramlog_file} || return 1
  fi
  disarm_armbian_first_login ${image_mount_folder} || return 1
  log_detailed "copy_into_armbian_image: finish"
}
################################################################################
# makes the first boot of an armbian image the same on every module, with no
# questions at the console (docs/air-gapped-appliance.md 4.8):
#
# - removes /root/.not_logged_in_yet, which runs armbian's first-login wizard
#   (root password, user, locale, timezone, and a wait for a network), and the
#   getty drop-ins that log root in on the console and on serial while it is
#   there. without them, the console asks for a login
# - expires root's password (/etc/shadow field 3 = 0), so that the first login
#   with armbian's initial password must set a new one: that is the
#   commissioning step. the image's hash is kept, never logged, and the build
#   fails if root has no usable password, as nobody could then log in
# - sets the timezone to Etc/UTC and the locale to C.UTF-8, which is built into
#   glibc. on armbian, /etc/default/locale is a link to ../locale.conf
#
# files are replaced, not written through, so that a symbolic link in the
# image can never point a write outside of it. returns 1, saying why, on a
# failure.
#
# parameters
#   image_mount_folder  - where the root file system is mounted
disarm_armbian_first_login() {
  local image_mount_folder=$1

  log_detailed "disarm_armbian_first_login: start (image_mount_folder=${image_mount_folder})"
  local shadow_file=${image_mount_folder}etc/shadow
  local root_hash
  root_hash=$(sudo awk -F: '$1 == "root" { print $2; exit }' ${shadow_file})
  case "${root_hash}" in
    '' | '*'* | '!'* )
      >&2 echo "root has no usable password in ${shadow_file}: with the first-login wizard disarmed, nobody could log in to the appliance."
      return 1
      ;;
  esac
  sudo sed -i -E 's/^(root:[^:]*:)[^:]*:/\10:/' ${shadow_file} || return 1
  sudo rm -f ${image_mount_folder}root/.not_logged_in_yet \
    ${image_mount_folder}etc/systemd/system/getty@.service.d/override.conf \
    ${image_mount_folder}etc/systemd/system/getty@tty1.service.d/override.conf \
    ${image_mount_folder}etc/systemd/system/serial-getty@.service.d/override.conf \
    ${image_mount_folder}etc/systemd/system/serial-getty@ttyGS0.service.d/override.conf \
    ${image_mount_folder}etc/timezone ${image_mount_folder}etc/locale.conf || return 1
  sudo ln -sfn /usr/share/zoneinfo/Etc/UTC ${image_mount_folder}etc/localtime || return 1
  echo "Etc/UTC" | sudo tee ${image_mount_folder}etc/timezone > /dev/null || return 1
  echo "LANG=C.UTF-8" | sudo tee ${image_mount_folder}etc/locale.conf > /dev/null || return 1
  sudo mkdir -p ${image_mount_folder}etc/default || return 1
  sudo ln -sfn ../locale.conf ${image_mount_folder}etc/default/locale || return 1
  log_detailed "disarm_armbian_first_login: finish"
}
################################################################################
# prints how the board's profile, src/appliance/platforms/<board>.conf, says
# its battery-backed rtc is brought up: its rtc_method for an rtc=i2c-ds3231,
# nothing for a board without one, which needs no bring-up. fails, naming the
# method, for a method the build does not know: the image must never quietly
# ship without the bring-up its profile declares (#392).
#
# parameters
#   board - the board, for example rock64
get_armbian_rtc_method() {
  local board=$1

  [ "$(appliance_profile_get ${board} rtc)" = i2c-ds3231 ] || return 0
  local rtc_method=$(appliance_profile_get ${board} rtc_method)
  case "${rtc_method}" in
    '' | dt_overlay_aliases ) echo "${rtc_method}" ;;
    * )
      >&2 echo "the ${board} profile brings its rtc up with rtc_method=${rtc_method}, which sca init sca_usb_stick does not know."
      return 1
      ;;
  esac
}
################################################################################
# prints the device tree overlay that declares the board's ds3231 on its i2c bus
# and makes it rtc0 with /aliases, ahead of the batteryless pmic clock. it is
# the overlay of docs/air-gapped-appliance.md 4.1, word for word, which
# tests/test_init_sca_usb_stick_board.sh checks: the aliases are literal paths
# on purpose, and trickle-resistor-ohms is left out so the charger stays off.
# the paths are those of the rock64 v2.0.
#
# parameters
#   board - the board, for example rock64
get_armbian_rtc_overlay_dts() {
  local board=$1

  case "${board}" in
    rock64 )
      cat <<'ROCK64_DS3231_DTS'
/dts-v1/;
/plugin/;

/ {
	fragment@0 {
		target = <&i2c0>;
		__overlay__ {
			#address-cells = <1>;
			#size-cells = <0>;
			status = "okay";

			rtc@68 {
				compatible = "maxim,ds3231";
				reg = <0x68>;
				status = "okay";
			};
		};
	};

	fragment@1 {
		target-path = "/aliases";
		__overlay__ {
			rtc0 = "/i2c@ff150000/rtc@68";
			rtc1 = "/i2c@ff160000/pmic@18";
		};
	};
};
ROCK64_DS3231_DTS
      ;;
    * )
      >&2 echo "sca has no rtc overlay for the ${board}."
      return 1
      ;;
  esac
}
################################################################################
# stages the board's rtc overlay, compiled with dtc on this host, as
# boot/overlay-user/ds3231.dtbo, where armbian-add-overlay would put it on the
# board. does nothing for a board whose profile declares no rtc bring-up, and
# fails, saying why, if the overlay cannot be compiled.
#
# parameters
#   board                   - the board, for example rock64
#   live_filesystem_folder  - the staged files
#   image_sca_folder        - intermediary files
stage_armbian_rtc() {
  local board=$1
  local live_filesystem_folder=$2
  local image_sca_folder=$3

  log_detailed "stage_armbian_rtc: start (board=${board}, live_filesystem_folder=${live_filesystem_folder})"
  local rtc_method
  rtc_method=$(get_armbian_rtc_method ${board}) || return 1
  if [ -z "${rtc_method}" ]; then
    log_detailed "stage_armbian_rtc: finish (no rtc bring-up for ${board})"
    return 0
  fi
  local dts_file=${image_sca_folder}ds3231.dts
  local dtbo_file=${image_sca_folder}ds3231.dtbo
  mkdir -p ${image_sca_folder}
  get_armbian_rtc_overlay_dts ${board} > ${dts_file} || return 1
  if ! dtc -@ -q -I dts -O dtb -o ${dtbo_file} ${dts_file}; then
    >&2 echo "could not compile the rtc overlay ${dts_file} (dtc failed, see above)."
    return 1
  fi
  sudo mkdir -p ${live_filesystem_folder}boot/overlay-user && \
    sudo cp ${dtbo_file} ${live_filesystem_folder}boot/overlay-user/ds3231.dtbo || return 1
  log_detailed "stage_armbian_rtc: finish (board=${board})"
}
################################################################################
# enables, in boot/armbianEnv.txt of the mounted image, the i2c bus the board's
# profile names (i2c_bus) and the rtc overlay staged by stage_armbian_rtc, as
# docs/air-gapped-appliance.md 4.1 does by hand. the bus overlay is armbian's
# own boot/dtb/*/overlay/<overlay_prefix>-<bus>.dtbo, named in overlays= without
# the prefix, and must be in the image: u-boot silently ignores an overlay it
# cannot find, so a renamed one would leave the rtc off with no error. does
# nothing for a board whose profile declares no rtc bring-up, and fails, saying
# why, otherwise.
#
# parameters
#   board               - the board, for example rock64
#   image_mount_folder  - where the root file system is mounted
enable_armbian_rtc() {
  local board=$1
  local image_mount_folder=$2

  log_detailed "enable_armbian_rtc: start (board=${board}, image_mount_folder=${image_mount_folder})"
  local rtc_method
  rtc_method=$(get_armbian_rtc_method ${board}) || return 1
  if [ -z "${rtc_method}" ]; then
    log_detailed "enable_armbian_rtc: finish (no rtc bring-up for ${board})"
    return 0
  fi
  local env_file=${image_mount_folder}boot/armbianEnv.txt
  if ! [ -f ${env_file} ]; then
    >&2 echo "the image has no boot/armbianEnv.txt, so the rtc of the ${board} cannot be enabled."
    return 1
  fi
  local overlay_prefix=$(sed -n 's/^overlay_prefix=//p' ${env_file} | tail -n 1)
  if [ -z "${overlay_prefix}" ]; then
    >&2 echo "boot/armbianEnv.txt of the image sets no overlay_prefix, so the overlay of the rtc's i2c bus cannot be named."
    return 1
  fi
  local i2c_bus=$(appliance_profile_get ${board} i2c_bus)
  if [ -z "${i2c_bus}" ]; then
    >&2 echo "the ${board} profile names no i2c_bus for its rtc."
    return 1
  fi
  # i2c-0 is enabled by the overlay i2c0
  local i2c_overlay=${i2c_bus//-/}
  local i2c_dtbo="boot/dtb/*/overlay/${overlay_prefix}-${i2c_overlay}.dtbo"
  if ! compgen -G "${image_mount_folder}${i2c_dtbo}" > /dev/null; then
    >&2 echo "the image has no ${i2c_dtbo}, the armbian overlay that enables ${i2c_bus}, the bus of the ${board}'s rtc. armbian may have renamed it."
    return 1
  fi
  if ! [ -f ${image_mount_folder}boot/overlay-user/ds3231.dtbo ]; then
    >&2 echo "the image has no boot/overlay-user/ds3231.dtbo, the rtc overlay."
    return 1
  fi
  add_armbian_env_value ${env_file} overlays ${i2c_overlay} && \
    add_armbian_env_value ${env_file} user_overlays ds3231 || return 1
  log_detailed "enable_armbian_rtc: finish (board=${board}, overlays=${i2c_overlay}, user_overlays=ds3231)"
}
################################################################################
# adds a value to a space-separated list in armbianEnv.txt, such as overlays=,
# unless the list has it already. a missing list is added at the end, and every
# other line is kept as it is.
#
# parameters
#   env_file  - the armbianEnv.txt
#   key       - the list, for example overlays
#   value     - the value to add, for example i2c0
add_armbian_env_value() {
  local env_file=$1
  local key=$2
  local value=$3

  local updated
  updated=$(awk -v key="${key}" -v value="${value}" '
    BEGIN { prefix = key "=" }
    index($0, prefix) == 1 {
      found = 1
      n = split(substr($0, length(prefix) + 1), words, " ")
      for (i = 1; i <= n; i++) if (words[i] == value) { print; next }
      print (n ? $0 " " value : prefix value)
      next
    }
    { print }
    END { if (!found) print prefix value }' ${env_file}) || return 1
  printf '%s\n' "${updated}" | sudo tee ${env_file} > /dev/null
}
################################################################################
# mounts the original iso image and extracts the files needed for building the
# sca iso image:
#
# - boot/grub/grub.cfg, boot/grub/loopback.cfg and md5sum.txt into
#   $iso_image_sca_folder, for patching,
# - the dpkg status of the live filesystem into $live_dpkg_status_file
#
# then unmounts the iso image and echoes the file name of the live layer, the
# squashfs layer the live session boots, for example
# minimal.standard.live.squashfs
#
# parameters:
# - iso_image_file          - file name of the iso image
# - iso_image_mount_folder  - the folder under which to mount the original iso
#                             image
# - iso_image_sca_folder    - the folder into which to extract the files
# - live_dpkg_status_file   - the file into which to extract the dpkg status
#
# NOTE: this function requires sudo priviledges in order to mount the iso image
#
extract_iso_image_files() {
  local iso_image_file=$1
  local iso_image_mount_folder=$2
  local iso_image_sca_folder=$3
  local live_dpkg_status_file=$4

  log_detailed "extract_iso_image_files: start (iso_image_file=${iso_image_file}, "\
    "iso_image_mount_folder=${iso_image_mount_folder}, "\
    "iso_image_sca_folder=${iso_image_sca_folder}, "\
    "live_dpkg_status_file=${live_dpkg_status_file})"
  # check if iso image has already been mounted. if so, use existing mount
  if mount | grep ${iso_image_mount_folder%/} > /dev/null; then
    log_detailed "extract_iso_image_files: iso image folder ${iso_image_mount_folder} is already mounted to an iso image. using existing mount."
  else
    log_detailed "extract_iso_image_files: mounting iso image at ${iso_image_mount_folder}."
    mkdir -p $iso_image_mount_folder
    # a failed mount leaves the folder empty, which the layout check below
    # would misreport as a malformed iso image
    if ! sudo mount -r -t iso9660 $iso_image_file $iso_image_mount_folder; then
      rmdir $iso_image_mount_folder 2> /dev/null
      error "could not mount $iso_image_file at $iso_image_mount_folder (sudo mount -r -t iso9660 failed, see above)." 1
    fi
  fi
  local casper_folder=${iso_image_mount_folder}casper/
  local live_layers=(${casper_folder}*.live.squashfs)
  if [ ${#live_layers[@]} != 1 ] || ! [ -f "${live_layers[0]}" ] || \
      ! [ -f ${iso_image_mount_folder}boot/grub/grub.cfg ]; then
    sudo umount $iso_image_mount_folder
    error "$(basename $iso_image_file) does not have the expected layout: one casper/*.live.squashfs layer and boot/grub/grub.cfg." 1
  fi
  local live_layer_file_name=$(basename ${live_layers[0]})
  log_detailed "extract_iso_image_files: live layer ${live_layer_file_name}"
  mkdir -p ${iso_image_sca_folder}
  local file
  for file in boot/grub/grub.cfg boot/grub/loopback.cfg md5sum.txt; do
    if [ -f ${iso_image_mount_folder}${file} ]; then
      cp ${iso_image_mount_folder}${file} ${iso_image_sca_folder}
      chmod u+w ${iso_image_sca_folder}$(basename $file)
    fi
  done
  # the dpkg status is read from the top-most layer that has it. a layer named
  # a.b.c is stacked on a.b, which is stacked on a
  local layer_name=${live_layer_file_name%.squashfs}
  while ! unsquashfs -cat ${casper_folder}${layer_name}.squashfs var/lib/dpkg/status \
      > ${live_dpkg_status_file} 2> /dev/null || ! [ -s ${live_dpkg_status_file} ]; do
    if [ "${layer_name%.*}" = "${layer_name}" ]; then
      sudo umount $iso_image_mount_folder
      error "no layer of $(basename $iso_image_file) has var/lib/dpkg/status." 1
    fi
    layer_name=${layer_name%.*}
  done
  log_detailed "extract_iso_image_files: dpkg status read from ${layer_name}.squashfs"
  sudo umount $iso_image_mount_folder
  rmdir $iso_image_mount_folder
  echo $live_layer_file_name
  log_detailed "extract_iso_image_files: finish (iso_image_file=${iso_image_file}, "\
    "iso_image_mount_folder=${iso_image_mount_folder}, "\
    "iso_image_sca_folder=${iso_image_sca_folder}, "\
    "live_dpkg_status_file=${live_dpkg_status_file})"
}
################################################################################
# cleans up the
#   - live_filesystem_folder,
#   - iso_image_sca_folder,
#   - downloaded_iso_image, if no_cache_iso is set
clean_up_live_usb_intermediary_files () {
  local live_filesystem_folder=$1
  local iso_image_sca_folder=$2
  local downloaded_iso_image=$3
  local no_cache_iso=$4

  log_detailed "clean_up_live_usb_intermediary_files start (downloaded_iso_image=${downloaded_iso_image}, "\
    "iso_image_sca_folder=${iso_image_sca_folder}, "\
    "live_filesystem_folder=${live_filesystem_folder}, no_cache_iso=${no_cache_iso})"
  sudo rm -rf $live_filesystem_folder
  sudo rm -rf $iso_image_sca_folder
  [ $no_cache_iso = true ] && rm -f $downloaded_iso_image
  # we leave only the created iso sca image
  log_detailed "clean_up_live_usb_intermediary_files finish (downloaded_iso_image=${downloaded_iso_image}, "\
    "iso_image_sca_folder=${iso_image_sca_folder}, "\
    "live_filesystem_folder=${live_filesystem_folder}, no_cache_iso=${no_cache_iso})"
}
################################################################################
# populates the sca filesystem layer
#   - installs sca
#   - downloads repositories and packages for offline installation
#   - configures the offline machine to use the local repositories
#
# IMPORTANT NOTE: any changes in the live_filesystem_folder shall not leave
# current uids (user ids) in the file system. As there is only root account
# in the live session, all files shall be created with root uid (0)
patch_live_filesystem() {
  local live_filesystem_folder=$1
  local live_filesystem_repos_folder=$2
  local live_filesystem_sca_home_folder=$3
  local offline_repos_folder=$4
  local live_filesystem_packages_folder=$5
  local test_mode=$6
  local test_folder_relative=$7
  local ubuntu_version_name=$8
  local include_apt_mirror=$9
  local yubikey_support=${10}
  local exclude_pkcs11_support=${11}
  local live_dpkg_status_file=${12}
  local apt_options=${13}

  log_detailed "patch_live_filesystem start ("\
    "live_filesystem_folder=${live_filesystem_folder}, "\
    "live_filesystem_repos_folder=${live_filesystem_repos_folder}, "\
    "live_filesystem_sca_home_folder=${live_filesystem_sca_home_folder}, "\
    "offline_repos_folder=${offline_repos_folder}, "\
    "live_filesystem_packages_folder=${live_filesystem_packages_folder}, "\
    "test_mode=${test_mode}, test_folder_relative=${test_folder_relative}, "\
    "ubuntu_version_name=${ubuntu_version_name}, include_apt_mirror=${include_apt_mirror}, "\
    "yubikey_support=${yubikey_support}, exclude_pkcs11_support=${exclude_pkcs11_support})"
  add_sca $live_filesystem_folder $live_filesystem_sca_home_folder $test_mode $test_folder_relative $yubikey_support $include_apt_mirror
  add_repos $live_filesystem_repos_folder $ubuntu_version_name $include_apt_mirror
  add_sources_list $live_filesystem_folder $offline_repos_folder $ubuntu_version_name $include_apt_mirror
  add_packages $live_filesystem_packages_folder $exclude_pkcs11_support $yubikey_support $live_dpkg_status_file "${apt_options}"
  log_detailed "patch_live_filesystem finish ("\
    "live_filesystem_folder=${live_filesystem_folder}, "\
    "live_filesystem_repos_folder=${live_filesystem_repos_folder}, "\
    "live_filesystem_sca_home_folder=${live_filesystem_sca_home_folder}, "\
    "offline_repos_folder=${offline_repos_folder}, "\
    "live_filesystem_packages_folder=${live_filesystem_packages_folder}, "\
    "test_mode=${test_mode}, test_folder_relative=${test_folder_relative}, "\
    "ubuntu_version_name=${ubuntu_version_name}, include_apt_mirror=${include_apt_mirror}, "\
    "yubikey_support=${yubikey_support}, exclude_pkcs11_support=${exclude_pkcs11_support})"
}
################################################################################
# patches a grub config of the iso image so that it boots directly into the
# ubuntu live session, with the sca layer on top of the live filesystem.
#
# casper mounts the layer named by layerfs-path together with all the layers
# it is stacked on, so <live layer>.sca.squashfs brings in the live layer too.
#
# a test image (test_image=true) also sends the kernel console to the first
# serial port, which sca test saves to ~/.sca/test/air-gapped-serial.log. tty0
# comes last, so /dev/console and the desktop stay as on a regular image.
patch_to_boot_into_live() {
  local grub_config=$1
  local sca_layer_file_name=$2
  local test_image=${3:-false}

  local kernel_options="layerfs-path=${sca_layer_file_name}"
  [ "$test_image" = true ] && kernel_options+=" console=ttyS0,115200 console=tty0"
  sed -i \
    -e 's/^set timeout=.*/set timeout=0/' \
    -e "s|^\([[:space:]]*linux[[:space:]]\+/casper/vmlinuz\)|\1 ${kernel_options}|" \
    ${grub_config}
}
################################################################################
# replaces the md5sum.txt entry of a file in the iso image, or adds it
#
# parameters
#   md5sum_list - the md5sum.txt file
#   file        - the local file
#   iso_path    - the path of the file in the iso image, starting with /
update_md5sum_list() {
  local md5sum_list=$1
  local file=$2
  local iso_path=$3

  local md5=$(md5sum < ${file} | cut -d ' ' -f 1)
  grep -v "  \.${iso_path}$" ${md5sum_list} > ${md5sum_list}.new
  echo "${md5}  .${iso_path}" >> ${md5sum_list}.new
  mv ${md5sum_list}.new ${md5sum_list}
}
################################################################################
# create sca live usb iso image
#
# this method is called after populating the sca filesystem layer in order to
# create the final iso file ready to be placed on usb stick.
#
# the sca layer is compressed into a squashfs file and added to the original
# image next to the live layer, along with the patched grub configs. xorriso
# replays the boot setup of the original image, which it also reports with
# 'xorriso -indev <iso> -report_el_torito as_mkisofs', so the image stays a
# hybrid bios and uefi image.
#
# example call to xorriso
#
# xorriso -indev ~/.sca/downloads/ubuntu-26.04.1-desktop-amd64.iso \
#   -outdev ~/.sca/downloads/ubuntu-26.04.1-desktop-amd64.sca.iso \
#   -map ~/.sca/iso_image_sca/minimal.standard.live.sca.squashfs /casper/minimal.standard.live.sca.squashfs \
#   -map ~/.sca/iso_image_sca/grub.cfg /boot/grub/grub.cfg \
#   -boot_image any replay
#
create_live_iso() {
  local live_filesystem_folder=$1
  local live_layer_file_name=$2
  local iso_image_file=$3
  local iso_image_sca_folder=$4
  local new_iso_image_file=$5
  local test_image=${6:-false}

  log_detailed "create_live_iso: start ("\
    "live_filesystem_folder=${live_filesystem_folder}, live_layer_file_name=${live_layer_file_name}, "\
    "iso_image_file=${iso_image_file}, iso_image_sca_folder=${iso_image_sca_folder}, "\
    "new_iso_image_file=${new_iso_image_file}, test_image=${test_image})"
  local sca_layer_file_name=${live_layer_file_name%.squashfs}.sca.squashfs
  local sca_layer_file=${iso_image_sca_folder}${sca_layer_file_name}
  # mksquashfs appends to an existing file, so start from scratch
  sudo rm -f ${sca_layer_file}
  local redirect_output='> /dev/null'
  [[ $verbosity == vv* ]] && redirect_output=">> ${log_file}"
  eval sudo mksquashfs ${live_filesystem_folder} ${sca_layer_file} \
    -all-root -comp xz -Xbcj x86 -b 1024k ${redirect_output}
  if [ $? != 0 ]; then error "mksquashfs failed creating ${sca_layer_file}." 1; fi
  local xorriso_map_options=(-map ${sca_layer_file} /casper/${sca_layer_file_name})
  local md5sum_list=${iso_image_sca_folder}md5sum.txt
  [ -f ${md5sum_list} ] && update_md5sum_list ${md5sum_list} ${sca_layer_file} /casper/${sca_layer_file_name}
  local grub_config
  for grub_config in grub.cfg loopback.cfg; do
    [ -f ${iso_image_sca_folder}${grub_config} ] || continue
    patch_to_boot_into_live ${iso_image_sca_folder}${grub_config} ${sca_layer_file_name} ${test_image}
    xorriso_map_options+=(-map ${iso_image_sca_folder}${grub_config} /boot/grub/${grub_config})
    [ -f ${md5sum_list} ] && update_md5sum_list ${md5sum_list} ${iso_image_sca_folder}${grub_config} /boot/grub/${grub_config}
  done
  [ -f ${md5sum_list} ] && xorriso_map_options+=(-map ${md5sum_list} /md5sum.txt)
  log_detailed "create_live_iso: boot setup of the original image: $(xorriso -indev ${iso_image_file} -report_el_torito as_mkisofs 2> /dev/null)"
  # xorriso writes to a .part file, so the image only ever exists complete
  rm -f ${new_iso_image_file} ${new_iso_image_file}.part
  xorriso -indev ${iso_image_file} -outdev ${new_iso_image_file}.part \
    "${xorriso_map_options[@]}" \
    -boot_image any replay 2>> ${log_file}
  if [ $? != 0 ]; then
    rm -f ${new_iso_image_file}.part
    error "xorriso failed creating ${new_iso_image_file}. see ${log_file} for details." 1
  fi
  if ! mv ${new_iso_image_file}.part ${new_iso_image_file}; then
    rm -f ${new_iso_image_file}.part
    error "could not move ${new_iso_image_file}.part to ${new_iso_image_file}." 1
  fi
  log_detailed "create_live_iso: finish ("\
    "live_filesystem_folder=${live_filesystem_folder}, live_layer_file_name=${live_layer_file_name}, "\
    "iso_image_file=${iso_image_file}, iso_image_sca_folder=${iso_image_sca_folder}, "\
    "new_iso_image_file=${new_iso_image_file})"
}
################################################################################
# prints how to write the sca image to the medium the board boots
#
# parameters
#   new_iso_image_file  - the sca image
#   board               - the board the image is for, pc by default
print_sca_disk_image_help() {
  local new_iso_image_file=$1
  local board=${2:-pc}

  # never print a concrete device: a pasted command would overwrite whatever
  # disk happens to have that name on the user's machine
  if [ "$board" = pc ]; then
    echo "to write the image to a usb stick, insert the stick and identify its device"
    echo "(BE CAREFUL - wrong device = data loss). a usb stick usually shows TRAN=usb, RM=1:"
    print_block_devices stick
    echo "then, replacing sdX with your stick's device, type:"
  else
    local boot_medium=$(get_sca_usb_stick_board_field ${board} boot_medium)
    echo "${board} boots this image from a ${boot_medium} as written. to boot it from a usb"
    echo "stick instead, the board needs u-boot in its spi flash first - a one-time step"
    echo "per board, see docs/usb-boot-on-arm.md"
    echo
    echo "to write the image to a ${boot_medium}, insert the card and identify its device"
    echo "(BE CAREFUL - wrong device = data loss). a card in a usb reader usually shows"
    echo "TRAN=usb, RM=1; a built-in reader names it mmcblkN, its first partition mmcblkNp1:"
    print_block_devices card
    echo "then, replacing sdX with your card's device, type:"
  fi
  echo "sudo umount /dev/sdX1"
  echo "sudo dd bs=4M if=${new_iso_image_file} of=/dev/sdX conv=fdatasync"
  if [ "$board" != pc ]; then
    # no build knows the time the board is first powered on at, and an
    # air-gapped board has no ntp, so its rtc holds no valid time until set
    echo
    echo "after the first boot, and before the enclosure is closed, set the clock once,"
    echo "reboot, and check the appliance (docs/air-gapped-appliance.md, required setup steps):"
    echo "timedatectl                 # must show RTC in local TZ: no"
    echo "sudo timedatectl set-time 'YYYY-MM-DD HH:MM:SS UTC'"
    echo "sudo reboot"
    echo "sudo sca appliance verify   # every row must pass"
  fi
}
################################################################################
# lists the disks the image can be written to, never loop devices
#
# parameters
#   medium  - what to call the medium if the disks cannot be listed
print_block_devices() {
  local medium=$1

  # -e 7 hides loop devices (snaps etc.), which would bury the real disks
  if command -v lsblk >/dev/null 2>&1; then
    lsblk -do NAME,TRAN,RM,SIZE,MODEL -e 7 2>/dev/null \
      || echo "  (could not list devices; run: lsblk -do NAME,TRAN,RM,SIZE,MODEL -e 7)"
  else
    echo "  (lsblk not found; identify the ${medium} with your system's disk tools)"
  fi
}
################################################################################
# writes the sca image to the --write device, or, without --write, prints how
# to write it
#
# parameters
#   sca_image_file  - the sca image
#   board           - the board the image is for
#   write_device    - the --write device, empty to print the write instructions
deliver_sca_image() {
  local sca_image_file=$1
  local board=$2
  local write_device=$3

  if [ -z "$write_device" ]; then
    print_sca_disk_image_help "$sca_image_file" "$board"
    return
  fi
  write_sca_image "$sca_image_file" "$write_device"
}
################################################################################
# prints a column of a block device as lsblk reports it, sizes in bytes, with
# the padding trimmed. prints nothing for a path lsblk does not know.
#
# parameters
#   device  - the block device
#   column  - the lsblk column, for example TYPE
get_block_device_field() {
  local device=$1
  local column=$2

  local value
  read -r value < <(lsblk -dnbo "$column" "$device" 2>/dev/null)
  echo "$value"
}
################################################################################
# prints the arguments separated by ", "
join_by_comma() {
  local first=$1
  shift
  printf '%s' "$first"
  [ $# = 0 ] || printf ', %s' "$@"
}
################################################################################
# whether a mount point belongs to the running system rather than to a disk the
# user mounted, e.g. on /media: such a disk is never written, umounted or not
#
# parameters
#   mount_point - the mount point, or [SWAP]
is_system_mount_point() {
  local mount_point=$1

  case "$mount_point" in
    / | /boot | /boot/* | /home | /home/* | /usr | /usr/* | /var | /var/* | \
    /opt | /opt/* | /srv | /srv/* | /etc | /etc/* | /root | /root/* | '[SWAP]' )
      return 0
      ;;
  esac
  return 1
}
################################################################################
# fails, naming the reason, unless the device the user named with --write can
# be overwritten with the sca image. sca never picks the device: it only checks
# the one named, which must be
#
# - a whole disk, not a partition (nor a loop, raid or crypt device)
# - none of the disks of the running system: nothing on it, or on a partition,
#   lvm or crypt device inside it, is mounted on /, /boot, /home etc. or used as
#   swap
# - removable (RM=1) or attached over usb (TRAN=usb)
# - at least the size of the image
# - not mounted anywhere: sca prints the umount to run and unmounts nothing
#
# parameters
#   device      - the device named with --write
#   image_file  - the sca image. without it, the size is not checked: that is
#                 the check before the build, when there is no image yet
check_sca_image_write_device() {
  local device=$1
  local image_file=$2

  local name="init sca_usb_stick: --write ${device}"
  command -v lsblk >/dev/null 2>&1 || \
    error "${name}: lsblk not found, so the device cannot be checked. install util-linux." 1
  local type=$(get_block_device_field "$device" TYPE)
  [ -n "$type" ] || \
    error "${name}: not a block device. name the whole disk, as listed by lsblk -do NAME,TRAN,RM,SIZE,MODEL -e 7." 1
  if [ "$type" = part ]; then
    local disk=$(get_block_device_field "$device" PKNAME)
    error "${name}: is a partition${disk:+ of ${disk}}. name the whole disk${disk:+, ${disk}}: the image carries its own partition table." 1
  fi
  [ "$type" = disk ] || \
    error "${name}: is a ${type} device, not a disk. name the whole disk the image is to be written to." 1
  # every file system on the disk, on its partitions or on lvm or crypt devices
  # inside them
  local system_mounts=() user_mounts=() mounted_devices=()
  local mounted_device mount_point
  while read -r mounted_device mount_point; do
    [ -n "$mount_point" ] || continue
    # lsblk -r escapes a space in a mount point as \x20
    mount_point=$(printf '%b' "$mount_point")
    if is_system_mount_point "$mount_point"; then
      system_mounts+=("${mount_point} (${mounted_device})")
    else
      user_mounts+=("${mount_point} (${mounted_device})")
      mounted_devices+=("$mounted_device")
    fi
  done < <(lsblk -nrpo NAME,MOUNTPOINT "$device" 2>/dev/null)
  if [ ${#system_mounts[@]} != 0 ]; then
    error "${name}: holds the running system: $(join_by_comma "${system_mounts[@]}"). sca never writes a disk of the running system." 1
  fi
  local removable=$(get_block_device_field "$device" RM)
  local transport=$(get_block_device_field "$device" TRAN)
  if [ "$removable" != 1 ] && [ "$transport" != usb ]; then
    error "${name}: is neither removable nor attached over usb (RM=${removable:-?}, TRAN=${transport:-none}). sca writes only a usb stick, or a card or eMMC module in a usb reader." 1
  fi
  local device_size=$(get_block_device_field "$device" SIZE)
  if [ -z "$device_size" ] || [ "$device_size" = 0 ]; then
    error "${name}: has no medium (size 0). insert the stick, card or module." 1
  fi
  if [ -n "$image_file" ]; then
    local image_size=$(stat -c %s "$image_file")
    if [ "$device_size" -lt "$image_size" ]; then
      error "${name}: is ${device_size} bytes, smaller than the image ${image_file} (${image_size} bytes)." 1
    fi
  fi
  if [ ${#mounted_devices[@]} != 0 ]; then
    >&2 echo "${name}: is mounted: $(join_by_comma "${user_mounts[@]}")."
    >&2 echo "sca does not unmount it for you. unmount it, then run the command again:"
    error "sudo umount ${mounted_devices[*]}" 1
  fi
}
################################################################################
# writes the sca image to the device the user named with --write: checks the
# device (see check_sca_image_write_device), shows what is on it, asks the user
# to type the device's name to confirm, writes the image with dd and compares
# the image's length read back from the device with the image
#
# parameters
#   sca_image_file  - the sca image
#   device          - the device named with --write
write_sca_image() {
  local sca_image_file=$1
  local device=$2

  log_detailed "write_sca_image: start (sca_image_file=${sca_image_file}, device=${device})"
  # /dev/disk/by-id/... names the same disk as its kernel name, and the checks
  # and the messages are about that disk
  local disk
  disk=$(readlink -f -- "$device") || disk=$device
  log_detailed "write_sca_image: ${device} is ${disk}"
  check_sca_image_write_device "$disk" "$sca_image_file"
  echo
  echo "about to write ${sca_image_file}"
  echo "to ${disk}$([ "$disk" != "$device" ] && echo " (${device})"). EVERYTHING ON IT WILL BE LOST:"
  lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL,MODEL,SERIAL "$disk" 2>/dev/null | sed 's/^/  /'
  echo "type ${disk} to write it, anything else cancels:"
  local answer=''
  read -r answer || true
  if [ "$answer" != "$disk" ]; then
    error "init sca_usb_stick: not confirmed. nothing was written to ${disk}. the image is ${sca_image_file}." 1
  fi
  # a disk mounted, e.g. by the desktop, while the user read the prompt
  check_sca_image_write_device "$disk" "$sca_image_file"
  echo "writing ${disk}. this may take a while..."
  if ! sudo dd bs=4M if="$sca_image_file" of="$disk" conv=fdatasync status=progress; then
    error "init sca_usb_stick: writing ${disk} failed. its content is now undefined: write it again, or with the dd of sca init sca_usb_stick without --write." 1
  fi
  # drop the disk's cached blocks, so that the comparison reads the device
  sudo blockdev --flushbufs "$disk"
  local image_size=$(stat -c %s "$sca_image_file")
  echo "reading ${image_size} bytes back from ${disk}..."
  if ! sudo cmp -n "$image_size" "$sca_image_file" "$disk"; then
    error "init sca_usb_stick: ${disk} does not read back as the image ${sca_image_file}. do not boot from it: write it again, or try another stick, card or module." 1
  fi
  echo "written and read back: ${disk} holds ${sca_image_file}."
  log_detailed "write_sca_image: finish (sca_image_file=${sca_image_file}, device=${device}, disk=${disk})"
}
################################################################################
# mirrors the ubuntu main and restricted repositories into the sca layer, when
# --include-apt-mirror is set
add_repos() {
  local live_filesystem_repos_folder=$1
  local ubuntu_version_name=$2
  local include_apt_mirror=$3

  log_detailed "add_repos: start ("\
    "live_filesystem_repos_folder=${live_filesystem_repos_folder}, "\
    "ubuntu_version_name=${ubuntu_version_name}, include_apt_mirror=${include_apt_mirror})"
  if [ $include_apt_mirror != true ]; then
    log_detailed "add_repos: inclusion of apt-mirror had not been requested. skipping addition of repositories to the image alltogether."
    return
  fi
  local apt_mirror_lines='
  deb http://archive.ubuntu.com/ubuntu '${ubuntu_version_name}' main restricted
  deb http://archive.ubuntu.com/ubuntu '${ubuntu_version_name}'-security main restricted
  deb http://archive.ubuntu.com/ubuntu '${ubuntu_version_name}'-updates main restricted
  '
  if [ -d ${live_filesystem_repos_folder} ]; then
    log_detailed "skipping mirroring of apt repositories as the ${live_filesystem_repos_folder} folder exists."
    return
  fi
  sudo mkdir -p ${live_filesystem_repos_folder}
  sudo chown apt-mirror:apt-mirror ${live_filesystem_repos_folder}
  # selected ubuntu version
  local mirror_list="
  set base_path       ${live_filesystem_repos_folder}
  set run_postmirror  0
  set nthreads        20
  set _tilde          0
  ${apt_mirror_lines}
  clean               http://archive.ubuntu.com/ubuntu
  "
  [ -f /etc/apt/mirror.list.sca.bak ] && sudo rm /etc/apt/mirror.list.sca.bak
  [ -f /etc/apt/mirror.list ] && sudo cp /etc/apt/mirror.list /etc/apt/mirror.list.sca.bak
  local create_mirror_list_command="echo \"${mirror_list}\" > /etc/apt/mirror.list"
  sudo bash -c "${create_mirror_list_command}"
  echo "this may take a while..."
  local redirect_output='> /dev/null'
  [[ $verbosity == vv* ]] && redirect_output=">> ${log_file}"
  eval sudo -iu apt-mirror apt-mirror ${redirect_output}
  if [ $? != 0 ] ; then error "apt-mirror failed. check configuration." 1; fi
  [ -f /etc/apt/mirror.list.sca.bak ] && sudo cp /etc/apt/mirror.list.sca.bak /etc/apt/mirror.list

  log_detailed "add_repos: finish ("\
    "live_filesystem_repos_folder=${live_filesystem_repos_folder}, "\
    "ubuntu_version_name=${ubuntu_version_name}, include_apt_mirror=${include_apt_mirror})"
}
################################################################################
# adds sca to live_filesystem_folder so it will be available in offline boot:
# copies the sca that is running and the sca configuration, generates the sca
# completion from that sca, and records what sca it is in /opt/sca/build-info
# (key=value lines: sca_version, sca_commit, sca_commit_date, sca_sha256 and
# image_built, shown by sca appliance info). fails the build if any of them cannot be
# added, if the copy differs from the running sca, or if the copy cannot run
# appliance verify (an sca too old to check the appliance it is shipped on).
#
# parameters
#   - live_filesystem_folder  - the location of the sca filesystem layer
#   - live_filesystem_sca_home_folder         - the location of sca home within the
#                               live_filesystem_folder
# example call:
#
#   add_sca ~/.sca/live_filesystem/ ~/.sca/live_filesystem/opt/sca/ false test/ true false
#
add_sca() {
  local live_filesystem_folder=$1
  local live_filesystem_sca_home_folder=$2
  local test_mode=$3
  local test_folder_relative=$4
  local yubikey_support=$5
  local include_apt_mirror=$6

  log_detailed "add_sca: start (live_filesystem_folder=${live_filesystem_folder}, "\
    "live_filesystem_sca_home_folder=${live_filesystem_sca_home_folder}, "\
    "test_mode=${test_mode}, test_folder_relative=${test_folder_relative})"
  local sca_bin_folder=${live_filesystem_folder}opt/sca/bin/
  local sca_completion_folder=${live_filesystem_folder}etc/bash_completion.d/
  local sca_config_folder=${live_filesystem_folder}etc/ssl/sca/
  local profile_folder=${live_filesystem_folder}etc/profile.d/
  local systemd_user_folder=${live_filesystem_folder}etc/systemd/user/
  sudo mkdir -p ${sca_config_folder} ${sca_bin_folder} ${sca_completion_folder} ${profile_folder} ${systemd_user_folder}
  if [ $? != 0 ]; then error "add_sca: could not create the sca folders in ${live_filesystem_folder}." 1; fi
  # the sca running the build, not whatever sca happens to be in ~/bin, which
  # may be months older than the one the image is built by
  local sca_file=$(get_sca_script_file)
  local sca_sha256=$(sha256sum "${sca_file}" 2> /dev/null | cut -d ' ' -f 1)
  sudo cp "${sca_file}" ${sca_bin_folder}sca
  if [ $? != 0 ]; then error "add_sca: could not copy ${sca_file} to ${sca_bin_folder}." 1; fi
  local shipped_sha256=$(sha256sum ${sca_bin_folder}sca 2> /dev/null | cut -d ' ' -f 1)
  if [ -z "${sca_sha256}" ] || [ "${shipped_sha256}" != "${sca_sha256}" ]; then
    error "add_sca: the sca copied to ${sca_bin_folder}sca (sha256 ${shipped_sha256:-none}) is not the running sca ${sca_file} (sha256 ${sca_sha256:-none})." 1
  fi
  # the sca shipped must be able to check the appliance it is shipped on. only
  # its help is run: verify itself would judge this build host, not the board
  if ! bash ${sca_bin_folder}sca appliance verify --help > /dev/null 2>&1; then
    error "add_sca: the sca shipped (${sca_file}, commit ${sca_commit}) cannot run 'sca appliance verify'. build the image with a current sca: run 'make' and use build/sca.sh, or 'make deploy'." 1
  fi
  # the completion is generated from the sca shipped on the stick, so it matches
  # it whatever way sca was installed on this host (make deploy or sca install).
  # it is generated as the user, only the write runs as root.
  (
    set -o pipefail
    bash ${sca_bin_folder}sca completion bash | sudo tee ${sca_completion_folder}sca > /dev/null
  )
  if [ $? != 0 ]; then
    error "add_sca: could not generate the sca completion from ${sca_file} into ${sca_completion_folder}sca." 1
  fi
  printf 'sca_version=%s\nsca_commit=%s\nsca_commit_date=%s\nsca_sha256=%s\nimage_built=%s\n' \
    "${sca_version}" "${sca_commit}" "${sca_commit_date}" "${sca_sha256}" "$(date -u +%FT%TZ)" | \
    sudo tee ${live_filesystem_folder}opt/sca/build-info > /dev/null
  if [ $? != 0 ]; then error "add_sca: could not write ${live_filesystem_folder}opt/sca/build-info." 1; fi
  # copy only the configuration files, not the backups 'config create' leaves
  # next to them (*.bak, *.bak-<timestamp>)
  sudo cp ~/.sca/config/*.config ~/.sca/config/*.conventions ~/.sca/config/*.ini $sca_config_folder
  if [ $? != 0 ]; then error "add_sca: could not copy the sca configuration from ~/.sca/config/ to ${sca_config_folder}." 1; fi
  # the live session starts the desktop installer wizard from a systemd user
  # unit in a lower layer. mask it from the sca layer (/etc/systemd/user takes
  # precedence over /usr/lib/systemd/user), so the base layers stay untouched
  # and the machine boots straight into the live session. this only stops the
  # wizard: the installer backend (subiquity-server from the
  # ubuntu-desktop-bootstrap snap) is still started by another route.
  sudo ln -sfn /dev/null ${systemd_user_folder}ubuntu-desktop-installer.service
  local yubikey_parameter=""
  [ $yubikey_support = true ] && yubikey_parameter="--yubikey-support"
  local apt_update_command=""
  [ $include_apt_mirror = true ] && apt_update_command="sudo apt-get update"
  local start_test_commands=""
  # TODO: check if need to alter the copied online config for offline scenario,
  if [ $test_mode = true ]; then
    # the results disk is found by its filesystem label, never by kernel name,
    # and is never partitioned or formatted here: sca test prepares it on the
    # host. without it, nothing is touched and the machine stays up.
    # profile.d is sourced by more than one shell per session, so an atomic
    # mkdir lets only the first one run the tests. the marker lives in
    # ~/.sca, which sca owns and the install block above has just created:
    # something in the live session removes directories under /run between
    # logins, so a second shell got the lock there. the live home is in RAM,
    # so the marker is still gone after a reboot.
    local test_results_disk_label=$(get_test_results_disk_label)
    start_test_commands='
  echo \"sca test image: runs the sca air-gapped tests, writes the results to the disk labelled '${test_results_disk_label}' and shuts down.\"
  test_results_disk=/dev/disk/by-label/'${test_results_disk_label}'
  if ! mkdir ~/.sca/.test-image-lock 2>/dev/null; then
    echo \"sca test image: [\$\$ \$PPID \$(date +%T.%N) \$0] lock already held by another shell in this session. skipping.\" >> ~/.sca/log
  else
    echo \"sca test image: [\$\$ \$PPID \$(date +%T.%N) \$0] lock acquired.\" >> ~/.sca/log
    if ! [ -b \"\$test_results_disk\" ]; then
      echo \"sca test image: [\$\$ \$PPID \$(date +%T.%N) \$0] no disk labelled '${test_results_disk_label}' found. not running the tests, no disk was touched.\" >> ~/.sca/log
    elif ! { mkdir -p ~/.sca/'${test_folder_relative}' && sudo mount \"\$test_results_disk\" ~/.sca/'${test_folder_relative}'; }; then
      echo \"sca test image: [\$\$ \$PPID \$(date +%T.%N) \$0] could not mount \$test_results_disk. not running the tests.\" >> ~/.sca/log
    else
      sudo chown -R ubuntu:ubuntu ~/.sca/'${test_folder_relative}'
      sca -d test --air-gapped >> ~/.sca/log 2>&1
      cp ~/.sca/log ~/.sca/'${test_folder_relative}'
      sync
      sudo shutdown now
    fi
  fi
  '
  fi

  local profile_content='
  if ! [ -d \"\$HOME/.sca\" ]; then
    '"$apt_update_command"'
    mkdir -p \"\$HOME/.sca/config\"
    cp /etc/ssl/sca/* ~/.sca/config/
    /opt/sca/bin/sca -d install --air-gapped '$yubikey_parameter'
  fi

  # set PATH so it includes user private bin if it exists
  if [ -d \"\$HOME/bin\" ] ; then
      PATH=\"\$HOME/bin:\$PATH\"
  fi
  '"${start_test_commands}"

  local profile_file=${profile_folder}sca.sh
  local create_profile_command="echo \"${profile_content}\" > ${profile_file}"
  sudo bash -c "${create_profile_command}"
  log_detailed "add_sca: profile_content $profile_content"
  log_detailed "add_sca: create_profile_command $(echo \"$create_profile_command\")"
  log_detailed "add_sca: profile_file $(cat $profile_file)"
  log_detailed "add_sca: finish (live_filesystem_folder=${live_filesystem_folder}, "\
    "live_filesystem_sca_home_folder=${live_filesystem_sca_home_folder}, "\
    "test_mode=${test_mode}, test_folder_relative=${test_folder_relative})"
}
################################################################################
# configures the offline environment to install packages from local apt-mirror
#
# the sca layer replaces the ubuntu.sources of the live filesystem, which points
# to the online archive, with one pointing to the apt-mirror. the mirrored
# Release files are signed by the ubuntu archive key, which the live filesystem
# already has.
#
# parameters
#   - live_filesystem_folder  - the location of the sca filesystem layer
#   - offline_repos_folder    - the absoute path in offline environment to
#                               apt-mirror
#
# example call:
#
# add_sources_list ~/.sca/live_filesystem/ /opt/sca/apt-mirror/ resolute true
#
add_sources_list() {
  local live_filesystem_folder=$1
  local offline_repos_folder=$2
  local ubuntu_version_name=$3
  local include_apt_mirror=$4

  log_detailed "add_sources_list: start ("\
    "live_filesystem_folder=${live_filesystem_folder}, "\
    "offline_repos_folder=${offline_repos_folder}, "\
    "ubuntu_version_name=${ubuntu_version_name}, "\
    "include_apt_mirror=${include_apt_mirror})"
  if [ $include_apt_mirror != true ]; then
    log_detailed "apt-mirror was not requested. skipping adding to sources list alltogether."
    return
  fi

  local sources="Types: deb
URIs: file://${offline_repos_folder}mirror/archive.ubuntu.com/ubuntu/
Suites: ${ubuntu_version_name} ${ubuntu_version_name}-security ${ubuntu_version_name}-updates
Components: main restricted
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg"
  local sources_folder=${live_filesystem_folder}etc/apt/sources.list.d/
  sudo mkdir -p ${sources_folder}
  echo "${sources}" | sudo tee ${sources_folder}ubuntu.sources > /dev/null

  log_detailed "add_sources_list: finish ("\
    "live_filesystem_folder=${live_filesystem_folder}, "\
    "offline_repos_folder=${offline_repos_folder}, "\
    "ubuntu_version_name=${ubuntu_version_name}, "\
    "include_apt_mirror=${include_apt_mirror})"
}
################################################################################
# adds cruicial packages to live distribution so they will be available in
# offline use
#
# apt on this host resolves the packages against the dpkg status of the live
# filesystem, so exactly the packages, and the dependencies, the live session
# is missing are downloaded. this works because the host runs the same ubuntu
# release as the image.
#
# parameters
#   - live_filesystem_packages_folder - the folder to download the packages to
#   - exclude_pkcs11_support          - skip the pkcs11 packages
#   - yubikey_support                 - add the yubikey packages
#   - live_dpkg_status_file           - the dpkg status of the live filesystem
#   - apt_options                     - optional apt-get options, to download
#                                       the packages for an arm board, see
#                                       get_armbian_apt_options
#
# example call
#   add_packages ~/.sca/live_filesystem/opt/sca/packages/ false true ~/.sca/iso_image_sca/dpkg-status
#
add_packages() {
  local live_filesystem_packages_folder=$1
  local exclude_pkcs11_support=$2
  local yubikey_support=$3
  local live_dpkg_status_file=$4
  local apt_options=$5

  log_detailed "add_packages: start ("\
    "live_filesystem_packages_folder=${live_filesystem_packages_folder}, "\
    "exclude_pkcs11_support=${exclude_pkcs11_support}, yubikey_support=${yubikey_support})"
  local packages=(openssl)
  [ $exclude_pkcs11_support != true ] && packages+=(pcscd libccid opensc
    opensc-pkcs11 libengine-pkcs11-openssl pkcs11-provider)
  [ $yubikey_support = true ] && packages+=(ykcs11 yubico-piv-tool
    yubikey-manager gnupg scdaemon)
  sudo mkdir -p ${live_filesystem_packages_folder}partial
  local redirect_output='> /dev/null'
  [[ $verbosity == vv* ]] && redirect_output=">> ${log_file}"
  eval sudo apt-get ${apt_options} update ${redirect_output}
  eval sudo apt-get ${apt_options} install --download-only --yes --no-install-recommends \
    -o Dir::State::status=${live_dpkg_status_file} \
    -o Dir::Cache::archives=${live_filesystem_packages_folder} \
    ${packages[*]} ${redirect_output}
  if [ $? != 0 ]; then
    [ -n "${apt_options}" ] && \
      error "failed downloading ${packages[*]} for the offline environment from ports.ubuntu.com." 1
    error "failed downloading ${packages[*]} for the offline environment. check that this host's apt sources include the ubuntu universe component." 1
  fi
  sudo rm -rf ${live_filesystem_packages_folder}partial ${live_filesystem_packages_folder}lock
  log_detailed "add_packages: finish ("\
    "live_filesystem_packages_folder=${live_filesystem_packages_folder}, "\
    "exclude_pkcs11_support=${exclude_pkcs11_support}, yubikey_support=${yubikey_support})"
}
