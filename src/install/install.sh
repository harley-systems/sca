################################################################################
# perfoms installation of sca and it's prerequisites
#
install() {
  local mode=online
  local force=false
  local yubikey_support=false
  local exclude_pkcs11_support=false
  local openpgp_support=false
  local fido2_support=false
  local configure_scdaemon=false
  # when true, every step prints what it would do and changes nothing. read by
  # the install_* functions below, which install calls.
  local dry_run=false
  # apt, dnf or empty: picked once, read by the install_* functions below
  local package_manager
  package_manager="$(install_detect_package_manager)"

  # local sca_script_file_name="$(basename "$(test -L "$0" && readlink "$0" || echo "$0")")"
  local sca_script_file_name=$0

  local OPTS
  OPTS=$(getopt -o hafyxgkn --long help,air-gapped,force,yubikey-support,exclude-pkcs11-support,openpgp,fido2,configure-scdaemon,dry-run -n 'sca install' -- "$@") || error "failed parsing options. use sca install -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        install_help
        return
        ;;
      -a | --air-gapped )
        mode=offline; shift;
        ;;
      -f | --force )
        force=true; shift;
        ;;
      -y | --yubikey-support )
        yubikey_support=true
        shift
        ;;
      -x | --exclude-pkcs11-support )
        exclude_pkcs11_support=true
        shift
        ;;
      -g | --openpgp )
        openpgp_support=true
        shift
        ;;
      -k | --fido2 )
        fido2_support=true
        shift
        ;;
      --configure-scdaemon )
        configure_scdaemon=true
        shift
        ;;
      -n | --dry-run )
        dry_run=true
        shift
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
  [ $# -gt 0 ] && error "sca install: unexpected argument '$1'. use sca install -h for help." 1

  log_detailed "install: start (mode=${mode}, force=${force}, "\
"yubikey_support=${yubikey_support}, "\
"exclude_pkcs11_support=${exclude_pkcs11_support}, "\
"openpgp_support=${openpgp_support}, fido2_support=${fido2_support}, "\
"configure_scdaemon=${configure_scdaemon}, dry_run=${dry_run}, "\
"package_manager=${package_manager}, "\
"sca_script_file_name=${sca_script_file_name})"
  if [ "$configure_scdaemon" = true ] && [ "$yubikey_support" != true ] && \
    [ "$openpgp_support" != true ]; then
    error "sca install: --configure-scdaemon needs --yubikey-support (-y) or --openpgp (-g). nothing was installed." 1
  fi
  # automatic installs need apt or dnf (online only). check before touching
  # ~/bin, so a user on another platform is told what to install instead of
  # getting half an install
  install_check_package_manager $mode $yubikey_support $exclude_pkcs11_support \
    $openpgp_support $fido2_support
  local packages_folder="${SCA_INSTALL_ROOT}/opt/sca/packages/"
  # the mode must fit the host: checked before touching ~/bin or running apt-get
  install_check_mode $mode $packages_folder
  # every package that fails is added here, and reported once all were tried
  local -a install_failures=()
  if [ "$mode" = 'offline' ]; then
    install_offline $packages_folder $yubikey_support $exclude_pkcs11_support $force $sca_script_file_name
  else
    install_online $force $sca_script_file_name $yubikey_support \
      $exclude_pkcs11_support
  fi
  install_ssh_methods $mode $packages_folder $yubikey_support $openpgp_support \
    $fido2_support
  if [ "$mode" = online ] && [ "$package_manager" = dnf ] && \
    { [ "$exclude_pkcs11_support" != true ] || [ "$openpgp_support" = true ]; }; then
    install_check_pcscd_socket
  fi
  # both -y and -g install scdaemon
  if [ "$yubikey_support" = true ] || [ "$openpgp_support" = true ]; then
    install_scdaemon_config $configure_scdaemon $yubikey_support $mode
  fi
  [ "$dry_run" = true ] && echo "dry run: nothing was installed or changed."
  if [ ${#install_failures[@]} -gt 0 ]; then
    >&2 echo "sca install: ${#install_failures[@]} package(s) failed to install:"
    >&2 printf '  %s\n' "${install_failures[@]}"
    error "sca install did not complete. fix the above and run sca install again." 1
  fi
  log_detailed "install: finish (mode=${mode}, force=${force}, "\
"yubikey_support=${yubikey_support}, "\
"exclude_pkcs11_support=${exclude_pkcs11_support}, "\
"openpgp_support=${openpgp_support}, fido2_support=${fido2_support}, "\
"configure_scdaemon=${configure_scdaemon}, "\
"sca_script_file_name=${sca_script_file_name})"
}
################################################################################
# prints the package manager sca install uses on this host: apt when apt-get
# and dpkg-query exist, else dnf when dnf and rpm exist, else nothing. a host
# with both uses apt.
install_detect_package_manager() {
  if command -v apt-get > /dev/null && command -v dpkg-query > /dev/null; then
    echo apt
  elif command -v dnf > /dev/null && command -v rpm > /dev/null; then
    echo dnf
  fi
}
################################################################################
# prints the names of the packages in a group for the package manager in
# package_manager (set by install): fedora names for dnf, debian names
# otherwise. the installers and install_check_package_manager share these lists.
install_package_list() {
  [ "$package_manager" = dnf ] && { install_package_list_dnf "$1"; return; }
  case "$1" in
    core ) echo openssl openssh-client datefudge ;;
    pkcs11 ) echo libengine-pkcs11-openssl pcscd libccid opensc-pkcs11 opensc pkcs11-provider ;;
    yubikey ) echo yubico-piv-tool ykcs11 yubikey-manager gnupg scdaemon ;;
    # ykman, for --openpgp and --fido2 without --yubikey-support
    yubikey_manager ) echo yubikey-manager ;;
    openpgp ) echo gnupg scdaemon pcscd ;;
    fido2 ) echo openssh-client libfido2-1 ;;
    iso_image_tools ) echo squashfs-tools xorriso qemu-system-x86 qemu-utils apt-mirror ;;
  esac
}
################################################################################
# the fedora names of the groups in install_package_list. ykcs11 comes with
# yubico-piv-tool and opensc-pkcs11 with opensc, and since fedora 42 scdaemon
# is split out of gnupg2. the usb stick builder tools are not installed on
# fedora, as the sca usb stick is built on ubuntu.
install_package_list_dnf() {
  case "$1" in
    core ) echo openssl openssh-clients datefudge ;;
    pkcs11 ) echo openssl-pkcs11 pcsc-lite pcsc-lite-ccid opensc pkcs11-provider ;;
    yubikey ) echo yubico-piv-tool yubikey-manager gnupg2 gnupg2-scdaemon ;;
    yubikey_manager ) echo yubikey-manager ;;
    openpgp ) echo gnupg2 gnupg2-scdaemon pcsc-lite ;;
    fido2 ) echo openssh-clients libfido2 ;;
  esac
}
################################################################################
# stops with an error when no supported package manager is found, listing the
# packages the selected options need so they can be installed by hand, and
# when --air-gapped is used on a dnf host, as the sca image's packages are .deb
install_check_package_manager() {
  local mode=$1
  local yubikey_support=$2
  local exclude_pkcs11_support=$3
  local openpgp_support=$4
  local fido2_support=$5

  [ "$package_manager" = apt ] && return
  if [ "$package_manager" = dnf ]; then
    [ "$mode" != offline ] && return
    error "sca install: --air-gapped installs the .deb files of an sca image "\
"and needs apt-get. this host has dnf; run sca install without --air-gapped. "\
"nothing was installed." 1
  fi
  local packages="$(install_package_list core)"
  [ "$exclude_pkcs11_support" != true ] && packages+=" $(install_package_list pkcs11)"
  [ "$yubikey_support" = true ] && packages+=" $(install_package_list yubikey)"
  [ "$openpgp_support" = true ] && packages+=" $(install_package_list openpgp)"
  [ "$fido2_support" = true ] && packages+=" $(install_package_list fido2)"
  if [ "$yubikey_support" != true ] && \
    { [ "$openpgp_support" = true ] || [ "$fido2_support" = true ]; }; then
    packages+=" $(install_package_list yubikey_manager)"
  fi
  [ "$mode" != offline ] && is_usb_stick_build_host && \
    packages+=" $(install_package_list iso_image_tools)"
  >&2 echo "sca install: automatic installs need apt-get and dpkg-query (Ubuntu, Debian)"
  >&2 echo "or, online only, dnf and rpm (Fedora)."
  >&2 echo "install these packages (or your platform's equivalents) yourself:"
  >&2 echo "  ${packages}"
  >&2 echo "see docs/ssh-yubikey-options.md (Packages) and docs/yubikey.md (Prerequisites)"
  >&2 echo "for the package names on other platforms."
  error "sca install: no supported package manager found. nothing was installed." 1
}
################################################################################
# stops with an error when the mode does not fit the host: online with no
# network, or offline on a host that was not booted from an sca image. offline
# with a network only warns, as an air-gapped appliance should not reach one.
# with --dry-run a failing check is printed as "would fail" and the run goes on.
#
# both modes probe the same target, picked by install_probe_target: the mirror
# host of the package manager, or the proxy. online, no default route and a
# failed connect get different messages, the latter naming the target.
#
# SCA_INSTALL_ROOT (empty by default) is a test hook: the tests point it at a
# fake root holding /proc/net, /etc/os-release and /opt/sca.
install_check_mode() {
  local mode=$1
  local packages_folder=$2

  local probe_host probe_port probe_via
  read -r probe_host probe_port probe_via <<< "$(install_probe_target)"
  # not message: log_detailed and error set a global of that name
  local failure=''
  if [ "$mode" = offline ]; then
    local sca_file="${SCA_INSTALL_ROOT}/opt/sca/bin/sca"
    local -a missing=()
    [ -f "$sca_file" ] || missing+=("$sca_file")
    [ -d "$packages_folder" ] || missing+=("$packages_folder")
    log_detailed "install_check_mode: offline layout missing='${missing[*]}'"
    [ ${#missing[@]} -gt 0 ] && failure="sca install: this host was not booted "\
"from an sca image: ${missing[*]} not found, so there is nothing to install "\
"with --air-gapped. nothing was installed."
    if install_network_reachable "$probe_host" "$probe_port"; then
      >&2 echo "sca install: warning: this host can reach the network. an air-gapped sca appliance should not."
    fi
  else
    local reachable=0
    install_network_reachable "$probe_host" "$probe_port" || reachable=$?
    if [ "$reachable" -eq 1 ]; then
      failure="sca install: no network is reachable, so packages can't be "\
"installed from the repositories. on an air-gapped sca image, run "\
"'sca install --air-gapped' instead. nothing was installed."
    elif [ "$reachable" -ne 0 ]; then
      local via_text=''
      [ "$probe_via" != direct ] && via_text=" (the proxy in ${probe_via})"
      failure="sca install: could not connect to ${probe_host}:${probe_port}"\
"${via_text} within 3 seconds, so packages can't be installed from the "\
"repositories. check the firewall and the proxy settings (https_proxy, "\
"http_proxy). on an air-gapped sca image, run 'sca install --air-gapped' "\
"instead. nothing was installed."
    fi
  fi
  [ -z "$failure" ] && return
  if [ "$dry_run" = true ]; then
    echo "would fail: ${failure}"
    return
  fi
  error "$failure" 1
}
################################################################################
# prints the host and port the network probe connects to, and how it gets
# there: "host port via", where via is the proxy variable used, or direct.
#
# the first of https_proxy, HTTPS_PROXY, http_proxy and HTTP_PROXY that is set
# wins (no_proxy is not read), and its host and port are probed. its user and
# password are dropped here, so they are never printed or logged. a proxy with
# no port gets 443 for https:// and 80 otherwise.
#
# without a proxy: mirrors.fedoraproject.org:443 for dnf, deb.debian.org:80 for
# apt on debian and its derivatives that are not ubuntu ones, read from
# /etc/os-release (never sourced), and archive.ubuntu.com:80 otherwise.
install_probe_target() {
  local name value host port
  for name in https_proxy HTTPS_PROXY http_proxy HTTP_PROXY; do
    value="${!name:-}"
    [ -n "$value" ] || continue
    port=80
    [[ "$value" == [Hh][Tt][Tt][Pp][Ss]://* ]] && port=443
    value="${value#*://}"
    value="${value##*@}"
    value="${value%%/*}"
    if [[ "$value" == \[* ]]; then
      host="${value%%]*}"
      host="${host#[}"
      value="${value#*]}"
    else
      host="${value%%:*}"
      value="${value#"$host"}"
    fi
    value="${value#:}"
    [ -n "$value" ] && port="$value"
    echo "${host} ${port} ${name}"
    return
  done
  if [ "$package_manager" = dnf ]; then
    echo "mirrors.fedoraproject.org 443 direct"
    return
  fi
  local os_release="${SCA_INSTALL_ROOT}/etc/os-release"
  local os_id os_id_like
  os_id="$(sed -n 's/^ID=//p' "$os_release" 2> /dev/null | tr -d "\"'")"
  os_id_like="$(sed -n 's/^ID_LIKE=//p' "$os_release" 2> /dev/null | tr -d "\"'")"
  log_detailed "install_probe_target: os-release ID='${os_id}' ID_LIKE='${os_id_like}'"
  if [ "$os_id" = ubuntu ] || [[ " ${os_id_like} " == *" ubuntu "* ]]; then
    echo "archive.ubuntu.com 80 direct"
  elif [ "$os_id" = debian ] || [[ " ${os_id_like} " == *" debian "* ]]; then
    echo "deb.debian.org 80 direct"
  else
    echo "archive.ubuntu.com 80 direct"
  fi
}
################################################################################
# probes host:port. returns 0 when the host can reach it, 1 when there is no
# default route and 2 when the connect failed.
#
# a host with no default route can't, which is answered from /proc/net without
# any traffic or dns. with a route, one tcp connect is tried, capped by timeout
# so a dead dns or a black-holed route does not hang the install.
install_network_reachable() {
  local probe_host=$1
  local probe_port=$2
  local probe_seconds=3

  # ipv4: destination and mask 00000000. ipv6: ::/0 on an interface other than
  # lo, as the kernel keeps an unreachable ::/0 route on lo
  if ! awk 'NR > 1 && $2 == "00000000" && $8 == "00000000" { found = 1 }
      END { exit !found }' "${SCA_INSTALL_ROOT}/proc/net/route" 2> /dev/null \
    && ! awk '$1 == "00000000000000000000000000000000" && $2 == "00" && $10 != "lo" { found = 1 }
      END { exit !found }' "${SCA_INSTALL_ROOT}/proc/net/ipv6_route" 2> /dev/null; then
    log_detailed "install_network_reachable: no default route"
    return 1
  fi
  log_detailed "install_network_reachable: default route found, connecting to ${probe_host}:${probe_port}"
  # host and port are arguments, not part of the script, as a proxy variable
  # can hold anything
  # shellcheck disable=SC2016 # $1 and $2 expand in the probe's own bash
  if timeout $probe_seconds bash -c ': > "/dev/tcp/$1/$2"' _ "$probe_host" \
      "$probe_port" 2> /dev/null; then
    log_detailed "install_network_reachable: connected to ${probe_host}:${probe_port}"
    return 0
  fi
  log_detailed "install_network_reachable: could not connect to ${probe_host}:${probe_port}"
  return 2
}
install_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
################################################################################
# installs sca in offline mode
#
# when offline, we assume that functionalites related to image creation are not
# to be used, so no need to install the tooling. Also, part of the tooling to
# be installed needs to be installed from locally available packages when offline.
# therefore, separate installations fof offline and online modes.
install_offline() {
  local packages_folder=$1
  local yubikey_support=$2
  local exclude_pkcs11_support=$3
  local force=$4
  local sca_script_file_name=$5

  log_detailed "install_offline: start (packages_folder=${packages_folder}, "\
"yubikey_support=${yubikey_support}, "\
"exclude_pkcs11_support=${exclude_pkcs11_support}, "
  install_sca_offline $force $sca_script_file_name
  echo "checking prerequisite packages:"
  # the sca usb stick only carries the packages requested when it was created,
  # so all of them are installed
  install_packages_offline $packages_folder
  log_detailed "install_offline: finish (packages_folder=${packages_folder}, "\
"yubikey_support=${yubikey_support}, "\
"exclude_pkcs11_support=${exclude_pkcs11_support}, "
}
################################################################################
# installs sca in online mode
#
# when online on an x86_64 host, we will need image related tooling. other
# architectures cannot build the amd64 sca usb stick, so it is skipped there.
install_online() {
  local force=$1
  local sca_script_file_name=$2
  local yubikey_support=$3
  local exclude_pkcs11_support=$4

  log_detailed "install_online: start (force=${force}, "\
"yubikey_support=${yubikey_support}, "\
"exclude_pkcs11_support=${exclude_pkcs11_support}, "\
"sca_script_file_name=${sca_script_file_name})"
  install_sca_online $force $sca_script_file_name
  echo "checking prerequisite packages:"
  install_core_online
  [ $exclude_pkcs11_support != true ] && install_pkcs11_packages_online
  [ $yubikey_support == true ] && install_yubico_piv_tool
  if [ "$package_manager" = dnf ]; then
    echo "  skipping the usb stick builder tools: the sca usb stick is built on Ubuntu."
  elif is_usb_stick_build_host; then
    install_iso_image_tools
  else
    install_iso_image_tools_skipped
  fi
  log_detailed "install_online: finish (force=${force}, "\
"yubikey_support=${yubikey_support}, "\
"exclude_pkcs11_support=${exclude_pkcs11_support}, "\
"sca_script_file_name=${sca_script_file_name})"
}
###############################################################################
# we use xorriso for creating the hybrid bios and uefi sca iso image,
# squashfs-tools for reading and packing ubuntu live filesystem layers
# (unsquashfs and mksquashfs), apt-mirror for mirroring apt repositories and
# qemu for running the sca usb stick image in sca test. they are installed on
# x86_64 hosts only, the only ones that build the sca usb stick.
#
install_iso_image_tools() {
  log_detailed "install_iso_image_tools: start"
  local package_name
  for package_name in $(install_package_list iso_image_tools); do
    install_package_from_repos $package_name
  done
  log_detailed "install_iso_image_tools: finish"
}
################################################################################
# says why the usb stick builder tools are not installed on this host. printed
# the same way in a dry run and a real one.
install_iso_image_tools_skipped() {
  echo "  skipping the usb stick builder tools (xorriso, squashfs-tools, qemu, apt-mirror): they build the amd64 sca usb stick and this host is $(build_host_architecture)."
}
################################################################################
# in online mode, sca install is used to initialize the sca configuration.
# in offline mode we do not need to do it as sca was pre-deployed on the
# sca USB stick
install_sca_online() {
  local force=$1
  local sca_script_file_name=$2

  log_detailed "install_sca_online: start (force=${force}, "\
"sca_script_file_name=${sca_script_file_name})"
  if [ -f ~/bin/sca ] && [ ! $force = true ]; then
    install_sca_already_installed
    return
  fi
  if [ "$dry_run" = true ]; then
    echo "would install sca to ~/bin/sca, write ~/bin/sca_completion, add ~/bin to PATH and create the sca config."
    return
  fi
  mkdir -p ~/bin/
  #[ -f ~/bin/sca ] && [ "$force" = true  ] && rm ~/bin/sca
  [ -f ~/bin/sca_completion ] && [ "$force" = true  ] && rm ~/bin/sca_completion
  [ ! $sca_script_file_name == ~/bin/sca ] && /bin/cp -f $sca_script_file_name ~/bin/sca
  chmod 755 ~/bin/sca
  completion bash > ~/bin/sca_completion
  install_add_bin_to_path
  if [ $force = true ]; then
    config_create --recreate all
  else
    config_create all
  fi
  echo "run . ~/bin/sca_completion"
  log_detailed "install_sca_online: finish (force=${force}, "\
"sca_script_file_name=${sca_script_file_name})"
}
################################################################################
# tells the user that only the sca script step is skipped: the prerequisite
# package checks that follow still run, and may install packages with sudo
install_sca_already_installed() {
  echo "sca is already installed in ~/bin/sca, skipping the sca script step"
  echo "(use 'sca install --force' to overwrite it). prerequisite checks continue."
}
################################################################################
# in offline mode we need to copy sca form /opt/sca/bin/ to ~/bin/
install_sca_offline() {
  local force=$1
  local sca_script_file_name=$2
  log_detailed "install_sca_offline: start (force=${force}, "\
"sca_script_file_name=${sca_script_file_name})"
  if [ -f ~/bin/sca ] && [ ! $force = true ]; then
    install_sca_already_installed
    return
  fi
  if [ "$dry_run" = true ]; then
    echo "would install sca to ~/bin/sca and add ~/bin to PATH."
    return
  fi
  mkdir -p ~/bin/
  [ -f ~/bin/sca_completion ] && [ "$force" = true  ] && rm ~/bin/sca_completion
  [ ! $sca_script_file_name == ~/bin/sca ] && /bin/cp -f $sca_script_file_name ~/bin/sca
  chmod 755 ~/bin/sca
  install_add_bin_to_path
  log_detailed "install_sca_online: finish (force=${force}, "\
"sca_script_file_name=${sca_script_file_name})"
}
################################################################################
# makes sure ~/bin, where sca is installed, is on PATH in new shells.
#
# the snippet is appended to ~/.bashrc only when ~/bin is not on PATH yet and
# ~/.bashrc does not already hold it, so running sca install --force again never
# adds a second copy. an earlier copy is recognised by its marker line.
install_add_bin_to_path() {
  local marker="# set PATH so it includes user's private bin if it exists"

  log_detailed "install_add_bin_to_path: start"
  if [[ ":$PATH:" == *":$HOME/bin:"* ]]; then
    log_detailed "install_add_bin_to_path: ~/bin is already on PATH. skipping"
  elif grep -qsxF "${marker}" ~/.bashrc; then
    log_detailed "install_add_bin_to_path: ~/.bashrc already adds ~/bin. skipping"
  else
    # shellcheck disable=SC2016 # $HOME and $PATH expand when ~/.bashrc runs
    {
      echo
      echo "${marker}"
      echo 'if [ -d "$HOME/bin" ] ; then'
      echo '    PATH="$HOME/bin:$PATH"'
      echo 'fi'
    } >> ~/.bashrc
    echo "added ~/bin to PATH in ~/.bashrc. open a new shell or run . ~/.bashrc"
  fi
  log_detailed "install_add_bin_to_path: finish"
}
################################################################################
# core packages include key management packages
# we use datefudge package for faking the creation date of ca certificates
install_core_online() {
  log_detailed "install_core_online: start"
  local package_name
  for package_name in $(install_package_list core); do
    install_package_from_repos $package_name
  done
  log_detailed "install_core_online: finish"
}
install_datefudge_packages_online() {
  log_detailed "install_coinstall_datefudge_packages_onlinere_online: start"
  install_package_from_repos datefudge
  log_detailed "install_datefudge_packages_online: finish"
}
################################################################################
# builds and installs pkcs11-provider from source (required for OpenSSL 3
# provider API). the pkcs11-provider package is not available in standard
# Ubuntu repos, so we build from the latchset/pkcs11-provider GitHub project.
install_pkcs11_provider_from_source() {
  local version="${1:-v1.1.0}"
  local provider_target="/usr/lib/x86_64-linux-gnu/engines-3/pkcs11prov.so"

  # Skip if already installed
  if [ -f "$provider_target" ]; then
    log_detailed "install_pkcs11_provider_from_source: pkcs11prov.so already present at $provider_target"
    return 0
  fi

  log_detailed "install_pkcs11_provider_from_source: building pkcs11-provider $version from source"

  # Build dependencies
  install_package_from_repos meson
  install_package_from_repos pkg-config
  install_package_from_repos libssl-dev
  install_package_from_repos gcc

  local build_dir=$(mktemp -d /tmp/pkcs11-provider-build.XXXXXX)
  git clone --depth 1 --branch "$version" \
    https://github.com/latchset/pkcs11-provider.git "$build_dir/pkcs11-provider"
  cd "$build_dir/pkcs11-provider"
  meson setup builddir
  meson compile -C builddir

  # Install the provider .so to the OpenSSL engines directory
  sudo cp builddir/src/pkcs11.so "$provider_target"
  sudo chmod 644 "$provider_target"

  cd - > /dev/null
  rm -rf "$build_dir"

  log_detailed "install_pkcs11_provider_from_source: installed pkcs11prov.so to $provider_target"
}
################################################################################
# installs pkcs11 related packages in online mode
# we need pkcs11 packages for openssl integration with yubikey.
install_pkcs11_packages_online() {
  log_detailed "install_pkcs11_packages_online: start"
  local package_name
  for package_name in $(install_package_list pkcs11); do
    install_package_from_repos $package_name
  done
  log_detailed "install_pkcs11_packages_online: finish"
}
################################################################################
# installs all the packages bundled on the sca usb stick in offline mode
#
# the packages folder holds the requested packages along with the dependencies
# the live session is missing, so they are installed together in one go.
install_packages_offline() {
  local packages_folder=$1

  log_detailed "install_packages_offline: start (packages_folder=${packages_folder})"
  local redirect_output='> /dev/null'
  [[ $verbosity == vv* ]] && redirect_output=">> ${log_file}"
  local deb_files=(${packages_folder}*.deb)
  if ! [ -f "${deb_files[0]}" ]; then
    log_detailed "install_packages_offline: no packages found in ${packages_folder}"
    if [ "$dry_run" = true ]; then
      echo "  no .deb files in ${packages_folder}, would fail"
      return
    fi
    echo "  no .deb files in ${packages_folder}"
    install_failures+=("no .deb files in ${packages_folder}; was the sca usb stick created without its packages?")
    return
  fi
  if [ "$dry_run" = true ]; then
    echo "  ${#deb_files[@]} .deb file(s) in ${packages_folder}: would install (sudo apt-get install -y --no-install-recommends ${packages_folder}*.deb)"
    return
  fi
  echo "  ${#deb_files[@]} .deb file(s) in ${packages_folder}: installing (sudo apt-get install -y --no-install-recommends ${packages_folder}*.deb)"
  if ! eval sudo apt-get install -y --no-install-recommends ${deb_files[*]} ${redirect_output}; then
    log_detailed "install_packages_offline: failed installing the packages from ${packages_folder}"
    install_failures+=("the packages in ${packages_folder} - retry with: sudo apt-get install -y --no-install-recommends ${packages_folder}*.deb")
  fi
  log_detailed "install_packages_offline: finish (packages_folder=${packages_folder})"
}
################################################################################
# installs the yubikey tools in online mode, from the ubuntu archive
#
# we use yubico piv tool for managing yubikey credentials and storing
# certificates and keys into the device, ykcs11 for accessing the yubikey with
# pkcs11, yubikey-manager (ykman) for identifying the yubikey and gnupg with
# scdaemon for the yubikey openpgp applet.
install_yubico_piv_tool() {
  log_detailed "install_yubico_piv_tool: start"
  local package_name
  for package_name in $(install_package_list yubikey); do
    install_package_from_repos $package_name
  done
  log_detailed "install_yubico_piv_tool: finish"
}
################################################################################
# installs the openpgp and fido2 package sets when requested, with
# yubikey-manager when --yubikey-support has not installed it already.
#
# online, everything comes from the repositories. offline, install_offline has
# already installed every .deb on the sca usb stick, so a package that is still
# missing is reported as not on the stick.
install_ssh_methods() {
  local mode=$1
  local packages_folder=$2
  local yubikey_support=$3
  local openpgp_support=$4
  local fido2_support=$5

  log_detailed "install_ssh_methods: start (mode=${mode}, "\
"yubikey_support=${yubikey_support}, openpgp_support=${openpgp_support}, "\
"fido2_support=${fido2_support})"
  local groups=''
  [ "$openpgp_support" = true ] && groups+=' openpgp'
  [ "$fido2_support" = true ] && groups+=' fido2'
  [ -n "$groups" ] && [ "$yubikey_support" != true ] && \
    groups+=' yubikey_manager'
  local group package_name
  for group in $groups; do
    for package_name in $(install_package_list $group); do
      if [ "$mode" = offline ]; then
        # the live image may already ship it, or the stick's .deb files had it
        if dpkg-query -W --showformat='${Status}\n' "$package_name" 2> /dev/null \
            | grep -q "install ok installed"; then
          log_detailed "install_ssh_methods: ${package_name} already installed"
        else
          log_detailed "install_ssh_methods: ${package_name} is not installed"
          install_failures+=("${package_name} - not installed and not among the .deb files in ${packages_folder}")
        fi
      else
        install_package_from_repos $package_name
      fi
    done
  done
  [ "$fido2_support" = true ] && install_check_openssh_version
  log_detailed "install_ssh_methods: finish"
}
################################################################################
# warns when the installed OpenSSH client is older than 8.2, the first release
# with FIDO2 (sk-*) key support
install_check_openssh_version() {
  local version
  version="$(openssh_client_version)"
  log_detailed "install_check_openssh_version: version='${version}'"
  [ -z "$version" ] && return
  if ! openssh_version_at_least "$version" 8.2; then
    >&2 echo "sca install: warning: OpenSSH ${version} is installed. FIDO2 keys"
    >&2 echo "(ssh-keygen -t ed25519-sk) need OpenSSH 8.2 or later."
  fi
}
################################################################################
# on fedora pcscd is started by pcscd.socket, which is not always enabled. when
# the socket is not active, prints the command that enables it. the command is
# never run, and the same is printed in a dry run.
install_check_pcscd_socket() {
  if command -v systemctl > /dev/null && \
    systemctl is-active --quiet pcscd.socket 2> /dev/null; then
    log_detailed "install_check_pcscd_socket: pcscd.socket is active"
    return
  fi
  log_detailed "install_check_pcscd_socket: pcscd.socket is not active"
  echo "run 'sudo systemctl enable --now pcscd.socket' so the smart card tools can reach the yubikey."
}
################################################################################
# scdaemon talks to the yubikey over its own ccid driver, while ykman, opensc
# and ykcs11 go through pcscd, and both can't own the device at once. these
# lines make scdaemon use pcscd too. they are only written to
# ~/.gnupg/scdaemon.conf with --configure-scdaemon; otherwise, with
# --yubikey-support (which installs scdaemon too), they are only printed.
# existing lines are never changed.
install_scdaemon_config() {
  local configure_scdaemon=$1
  local yubikey_support=$2
  local mode=$3

  local scdaemon_conf=~/.gnupg/scdaemon.conf
  # gpgconf --list-options doesn't list pcsc-shared even where scdaemon
  # accepts it, so it can't be used to detect support; add both lines.
  local -a lines=(disable-ccid pcsc-shared)
  local -a missing=()
  local line
  for line in "${lines[@]}"; do
    grep -qx "[[:space:]]*${line}[[:space:]]*" "$scdaemon_conf" 2> /dev/null || \
      missing+=("$line")
  done
  log_detailed "install_scdaemon_config: configure_scdaemon=${configure_scdaemon}, "\
"missing=${missing[*]}"
  [ ${#missing[@]} -eq 0 ] && return
  if [ "$configure_scdaemon" = true ] && [ "$dry_run" = true ]; then
    echo "would add to ${scdaemon_conf}: ${missing[*]}"
  elif [ "$configure_scdaemon" = true ]; then
    mkdir -p ~/.gnupg && chmod 700 ~/.gnupg
    # don't glue the first new line onto a last line without a newline
    if [ -s "$scdaemon_conf" ] && [ -n "$(tail -c1 "$scdaemon_conf")" ]; then
      echo >> "$scdaemon_conf"
    fi
    printf '%s\n' "${missing[@]}" >> "$scdaemon_conf"
    echo "added to ${scdaemon_conf}: ${missing[*]}"
    echo "run 'gpgconf --kill scdaemon' for it to take effect."
  elif [ "$yubikey_support" = true ]; then
    local air_gapped=''
    [ "$mode" = 'offline' ] && air_gapped=' --air-gapped'
    echo "scdaemon (installed with gnupg) can take the yubikey for itself once anything"
    echo "runs gpg, and then the PIV tools (sca approve, sca security_key) can't reach it."
    echo "to let scdaemon and pcscd share the yubikey, these lines should be added to ${scdaemon_conf}:"
    printf '  %s\n' "${missing[@]}"
    echo "run 'sca install${air_gapped} --yubikey-support --configure-scdaemon' to add them."
  fi
}
################################################################################
# utility function that serves as a single point for package manager
# installation execution when installing from repositories, with apt or, when
# package_manager (set by install) is dnf, with dnf. a failure is added to
# install_failures (declared by install) and the install carries on.
#
# package_name is always a fixed name from install_package_list, as it goes
# through eval.
install_package_from_repos() {
  local package_name=$1

  log_detailed "install_package_from_repos: start (package_name=${package_name})"
  local redirect_output='2> /dev/null'
  if [[ $verbosity == vv* ]]; then redirect_output=">> ${log_file}"; else redirect_output='> /dev/null'; fi

  local package_is_ok install_command
  if [ "$package_manager" = dnf ]; then
    rpm -q --quiet "${package_name}" 2> /dev/null && package_is_ok=installed
    install_command="sudo dnf install -y ${package_name}"
  else
    package_is_ok=$(dpkg-query -W --showformat='${Status}\n' ${package_name} 2> /dev/null|grep "install ok installed")
    install_command="sudo apt-get install -y ${package_name}"
  fi
  log_detailed "install_package_from_repos: checking if ${package_name} is installed: $package_is_ok"
  if [ "" == "$package_is_ok" ] && [ "$dry_run" = true ]; then
    echo "  ${package_name}: not installed, would install (${install_command})"
  elif [ "" == "$package_is_ok" ]; then
    log_detailed "install_package_from_repos: not installed, installing..."
    echo "  ${package_name}: not installed, installing (${install_command})"
    if ! eval ${install_command} $redirect_output; then
      log_detailed "install_package_from_repos: failed to install ${package_name}"
      install_failures+=("${package_name} - retry with: ${install_command}")
    fi
    # sudo apt-get --force-yes --yes install $package_name
  else
    log_detailed "install_package_from_repos: already installed. skipping"
    echo "  ${package_name}: already installed, skipping"
  fi
  log_detailed "install_package_from_repos: finish (package_name=${package_name})"
}
