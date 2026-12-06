#!/bin/bash
# install: a package that fails to install, a missing .deb, or a system without
# apt must make sca install fail and say which packages are affected.
#
# apt-get, dpkg-query, sudo and uname are stubbed as exported shell functions (see
# test_security_key_init.sh for why functions rather than scripts on PATH).
# the network probe reads /proc/net under SCA_INSTALL_ROOT, a fake root in
# $HOME/root, and its tcp connect goes through the timeout stub.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

# nothing is installed yet, unless ALL_INSTALLED is set; apt-get records what
# it was asked to install and fails for any package named in APT_FAIL
dpkg-query() {
  [ -n "${ALL_INSTALLED:-}" ] && echo "install ok installed"
  [ -n "${ALL_INSTALLED:-}" ]
}
apt-get() {
  echo "$*" >> "$HOME/apt-get.log"
  local arg
  for arg in "$@"; do
    [[ " ${APT_FAIL:-} " == *" ${arg} "* ]] && return 100
  done
  return 0
}
apt-add-repository() {
  return 0
}
# sudo records each call in ~/sudo.log and on stderr, so a test can see both
# whether it ran and what was printed just before it
sudo() {
  echo "$*" >> "$HOME/sudo.log"
  echo "sudo: $*" >&2
  "$@"
}
# uname -m reports FAKE_ARCH, x86_64 unless a case sets it, so the usb stick
# builder tools are installed with --usb-stick-tools whatever the architecture
# of the test host
uname() {
  if [ "$1" = -m ]; then echo "${FAKE_ARCH:-x86_64}"; else command uname "$@"; fi
}
# the probe's tcp connect: recorded in ~/probe.log, fails when PROBE_FAIL is set
timeout() {
  echo "$*" >> "$HOME/probe.log"
  [ -z "${PROBE_FAIL:-}" ]
}
# apt's proxy setting: APT_PROXY (under the key APT_PROXY_KEY) when set, else
# only a per-host proxy the probe must not read. a real apt-config with a proxy
# would change every probe target
apt-config() {
  echo "$*" >> "$HOME/apt-config.log"
  echo 'Acquire::http::Proxy::mirror.example "DIRECT";'
  [ -n "${APT_PROXY:-}" ] \
    && echo "${APT_PROXY_KEY:-Acquire::http::Proxy} \"${APT_PROXY}\";"
  return 0
}
export -f dpkg-query apt-get apt-add-repository apt-config sudo uname timeout
export SCA_INSTALL_ROOT="$HOME/root"
# a proxy on the test host would change the probe target
unset https_proxy HTTPS_PROXY http_proxy HTTP_PROXY

# install needs no config, but most cases start from a home with the default
# config, as on a machine that has run sca before. either way the home holds
# a fake root with an ipv4 default route and no /opt/sca
fresh_home() {
  rm -rf "${HOME:?}"/* "${HOME}"/.[!.]*
  mkdir -p "$SCA_INSTALL_ROOT/proc/net"
  no_route
  printf 'eth0\t00000000\t010011AC\t0003\t0\t0\t0\t00000000\t0\t0\t0\n' \
    >> "$SCA_INSTALL_ROOT/proc/net/route"
  # the unreachable ::/0 route the kernel keeps on lo is not a way out
  echo '00000000000000000000000000000000 00 00000000000000000000000000000000 00 00000000000000000000000000000000 ffffffff 00000001 00000000 00200200       lo' \
    > "$SCA_INSTALL_ROOT/proc/net/ipv6_route"
}
reset_home() {
  fresh_home
  sca config create all > /dev/null 2>&1 || fail "config create all"
}
# no_route - leaves the fake root without a default route
no_route() {
  printf 'Iface\tDestination\tGateway\tFlags\tRefCnt\tUse\tMetric\tMask\tMTU\tWindow\tIRTT\n' \
    > "$SCA_INSTALL_ROOT/proc/net/route"
}
# sca_image - adds the /opt/sca layout of a booted sca image to the fake root
sca_image() {
  mkdir -p "$SCA_INSTALL_ROOT/opt/sca/bin" "$SCA_INSTALL_ROOT/opt/sca/packages"
  touch "$SCA_INSTALL_ROOT/opt/sca/bin/sca"
}

# a home that has never run sca: install with options is not refused for the
# missing config, installs sca and creates the config, like bare 'sca install'
fresh_home
output="$(sca install --yubikey-support 2>&1)" \
  || fail "install --yubikey-support on a fresh home: ${output}"
[[ "${output}" != *"configuration file"*"doesn't"* ]] \
  || fail "install --yubikey-support asks for a config: ${output}"
assert_file_exists "$HOME/bin/sca" "sca copied to ~/bin on a fresh home"
assert_file_exists "$HOME/.sca/config/sca.config" "config created on a fresh home"
grep -q 'install -y ykcs11' "$HOME/apt-get.log" 2>/dev/null \
  || fail "ykcs11 was not installed with --yubikey-support on a fresh home"
fresh_home
output="$(sca install --force 2>&1)" || fail "install --force on a fresh home: ${output}"
[[ "${output}" != *"configuration file"*"doesn't"* ]] \
  || fail "install --force asks for a config: ${output}"
assert_file_exists "$HOME/bin/sca" "sca copied to ~/bin by --force on a fresh home"
# --force overwrites ~/bin/sca but keeps an existing config byte for byte,
# online and offline, with no .bak left behind
for extra in '' --air-gapped; do
  reset_home
  if [ -n "${extra}" ]; then
    sca_image
    touch "$SCA_INSTALL_ROOT/opt/sca/packages/openssl.deb"
    no_route
  fi
  echo '# my settings' >> "$HOME/.sca/config/sca.config"
  echo '# my template' >> "$HOME/.sca/config/openssl_template.ini"
  mkdir -p "$HOME/saved"
  cp "$HOME/.sca/config/"{sca.config,sca.conventions,openssl_template.ini} "$HOME/saved/"
  output="$(sca install --force ${extra} 2>&1)" \
    || fail "install --force ${extra} with a config: ${output}"
  for file in sca.config sca.conventions openssl_template.ini; do
    cmp -s "$HOME/saved/${file}" "$HOME/.sca/config/${file}" \
      || fail "install --force ${extra} changed ${file}"
  done
  ! compgen -G "$HOME/.sca/config/*.bak" > /dev/null \
    || fail "install --force ${extra} left a .bak: $(ls "$HOME/.sca/config/")"
  [[ "${output}" != *"backed up"* ]] \
    || fail "install --force ${extra} backs up config: ${output}"
done
# /opt/sca/packages is missing in CI, so only check the config is not asked for
fresh_home
output="$(sca install --air-gapped 2>&1)"
[[ "${output}" != *"configuration file"*"doesn't"* ]] \
  || fail "install --air-gapped asks for a config: ${output}"
fresh_home
output="$(sca install --air-gapped --dry-run 2>&1)" \
  || fail "install --air-gapped --dry-run on a fresh home: ${output}"
fresh_home
output="$(sca install -h 2>&1)" || fail "install -h on a fresh home: ${output}"
[[ "${output}" == *"--yubikey-support"* ]] || fail "install -h prints the help: ${output}"

# a stray positional argument is refused, by name, before anything is installed
fresh_home
stderr="$(sca install foo 2>&1 >/dev/null)"
status=$?
[ "${status}" -ne 0 ] || fail "install foo exits non-zero"
assert_eq "sca install: unexpected argument 'foo'. use sca install -h for help." \
  "${stderr}" "install foo error"
[ ! -e "$HOME/bin/sca" ] || fail "install foo does not copy sca to ~/bin"
[ ! -e "$HOME/apt-get.log" ] || fail "install foo runs no apt-get"
[ ! -e "$HOME/sudo.log" ] || fail "install foo runs no sudo"
reset_home
assert_fails sca install --yubikey-support prerequisites
[ ! -e "$HOME/bin/sca" ] || fail "install --yubikey-support prerequisites installs nothing"

# a successful run installs sca and exits 0, as before
reset_home
assert_succeeds sca install --yubikey-support
assert_file_exists "$HOME/bin/sca" "sca copied to ~/bin"
grep -q 'install -y ykcs11' "$HOME/apt-get.log" 2>/dev/null \
  || fail "ykcs11 was not installed with --yubikey-support"
grep -q 'install -y yubikey-manager' "$HOME/apt-get.log" 2>/dev/null \
  || fail "yubikey-manager was not installed with --yubikey-support"
grep -q 'install -y gnupg' "$HOME/apt-get.log" 2>/dev/null \
  || fail "gnupg was not installed with --yubikey-support"
grep -q 'install -y libfido2-1' "$HOME/apt-get.log" 2>/dev/null \
  && fail "fido2 packages are only installed with --fido2"

# --openpgp and --fido2 install their package sets and yubikey-manager, once
reset_home
assert_succeeds sca install --openpgp --fido2
for package in gnupg scdaemon pcscd openssh-client libfido2-1 yubikey-manager \
    libpam-u2f pamu2fcfg; do
  grep -q "install -y ${package}\$" "$HOME/apt-get.log" 2>/dev/null \
    || fail "${package} was not installed with --openpgp --fido2"
done
[ "$(grep -c 'install -y yubikey-manager$' "$HOME/apt-get.log")" -eq 1 ] \
  || fail "yubikey-manager is installed once"
grep -q 'install -y ykcs11' "$HOME/apt-get.log" \
  && fail "PIV packages are only installed with --yubikey-support"
[ ! -e "$HOME/.gnupg/scdaemon.conf" ] \
  || fail "scdaemon.conf is not written without --configure-scdaemon"

# --fido2 warns when OpenSSH is older than 8.2
reset_home
output="$(ssh() { echo 'OpenSSH_7.6p1 Ubuntu-4, OpenSSL 1.0.2n' >&2; }
  export -f ssh; sca install --fido2 2>&1)" || fail "old OpenSSH is a warning only"
[[ "${output}" == *"OpenSSH 7.6 is installed"*"need OpenSSH 8.2 or later"* ]] \
  || fail "old OpenSSH is warned about: ${output}"
output="$(ssh() { echo 'OpenSSH_9.6p1 Ubuntu-3ubuntu13' >&2; }
  export -f ssh; sca install --fido2 --force 2>&1)"
[[ "${output}" != *"need OpenSSH 8.2"* ]] || fail "no warning on OpenSSH 9.6: ${output}"

# --openpgp with PIV support only prints the scdaemon.conf lines. pcsc-shared
# is offered even though gpgconf doesn't list it, as on gnupg 2.4.8
gpgconf() {
  [ "$*" = '--list-options scdaemon' ] && echo 'disable-ccid:16:1:...'
  return 0
}
export -f gpgconf
reset_home
output="$(sca install --openpgp --yubikey-support 2>&1)" \
  || fail "install --openpgp --yubikey-support: ${output}"
[[ "${output}" == *"disable-ccid"*"pcsc-shared"*"--configure-scdaemon"* ]] \
  || fail "scdaemon.conf lines are offered: ${output}"
[ ! -e "$HOME/.gnupg/scdaemon.conf" ] \
  || fail "scdaemon.conf is not written without --configure-scdaemon"

# --configure-scdaemon appends what is missing, keeps the rest, and is idempotent
reset_home
mkdir -p "$HOME/.gnupg"
printf 'reader-port Yubico\ndisable-ccid\n' > "$HOME/.gnupg/scdaemon.conf"
assert_succeeds sca install --openpgp --configure-scdaemon
assert_succeeds sca install --openpgp --configure-scdaemon --force
assert_eq "$(printf 'reader-port Yubico\ndisable-ccid\npcsc-shared')" \
  "$(cat "$HOME/.gnupg/scdaemon.conf")" "scdaemon.conf after two runs"
# a last line without a trailing newline is kept intact
reset_home
mkdir -p "$HOME/.gnupg"
printf 'reader-port Yubico' > "$HOME/.gnupg/scdaemon.conf"
assert_succeeds sca install --openpgp --configure-scdaemon
assert_eq "$(printf 'reader-port Yubico\ndisable-ccid\npcsc-shared')" \
  "$(cat "$HOME/.gnupg/scdaemon.conf")" "scdaemon.conf without a trailing newline"
# --dry-run says what it would add and leaves scdaemon.conf alone
reset_home
mkdir -p "$HOME/.gnupg"
printf 'reader-port Yubico\n' > "$HOME/.gnupg/scdaemon.conf"
output="$(sca install --openpgp --configure-scdaemon --dry-run 2>&1)" \
  || fail "install --openpgp --configure-scdaemon --dry-run: ${output}"
[[ "${output}" == *"would add to "*"scdaemon.conf: disable-ccid pcsc-shared"* ]] \
  || fail "dry run names the scdaemon.conf lines: ${output}"
assert_eq 'reader-port Yubico' "$(cat "$HOME/.gnupg/scdaemon.conf")" \
  "scdaemon.conf after a dry run"
unset -f gpgconf

# --yubikey-support installs scdaemon too: without the lines it explains the
# lockout and prints them, without creating ~/.gnupg
reset_home
output="$(sca install --yubikey-support 2>&1)" \
  || fail "install --yubikey-support: ${output}"
[[ "${output}" == *"PIV tools"*"disable-ccid"*"pcsc-shared"*"'sca install --yubikey-support --configure-scdaemon'"* ]] \
  || fail "--yubikey-support offers the scdaemon.conf lines: ${output}"
[ ! -e "$HOME/.gnupg" ] || fail "\$HOME/.gnupg is not created without --configure-scdaemon"
# only the missing lines are named
reset_home
mkdir -p "$HOME/.gnupg"
printf '  disable-ccid \n' > "$HOME/.gnupg/scdaemon.conf"
output="$(sca install --yubikey-support 2>&1)"
[[ "${output}" == *"  pcsc-shared"* && "${output}" != *"  disable-ccid"* ]] \
  || fail "only the missing scdaemon.conf line is named: ${output}"
# with both lines present, nothing is said about scdaemon.conf
printf 'disable-ccid\npcsc-shared\n' > "$HOME/.gnupg/scdaemon.conf"
output="$(sca install --yubikey-support --force 2>&1)"
[[ "${output}" != *"scdaemon.conf"* ]] \
  || fail "no scdaemon.conf hint when the lines are present: ${output}"
# offline, the suggested command keeps --air-gapped
reset_home
sca_image
output="$(sca install --air-gapped --yubikey-support 2>&1)"
[[ "${output}" == *"'sca install --air-gapped --yubikey-support --configure-scdaemon'"* ]] \
  || fail "offline hint names --air-gapped: ${output}"

# --yubikey-support --configure-scdaemon creates ~/.gnupg with mode 700
reset_home
output="$(sca install --yubikey-support --configure-scdaemon 2>&1)" \
  || fail "install --yubikey-support --configure-scdaemon: ${output}"
[[ "${output}" == *"run 'gpgconf --kill scdaemon'"* ]] \
  || fail "--configure-scdaemon says to restart scdaemon: ${output}"
assert_eq 700 "$(stat -c %a "$HOME/.gnupg")" "mode of \$HOME/.gnupg"
assert_eq "$(printf 'disable-ccid\npcsc-shared')" \
  "$(cat "$HOME/.gnupg/scdaemon.conf")" "scdaemon.conf from --yubikey-support"
# appends what is missing, keeps the rest, and is idempotent
reset_home
mkdir -p "$HOME/.gnupg"
printf 'reader-port Yubico\n' > "$HOME/.gnupg/scdaemon.conf"
assert_succeeds sca install --yubikey-support --configure-scdaemon
assert_eq "$(printf 'reader-port Yubico\ndisable-ccid\npcsc-shared\n_')" \
  "$(cat "$HOME/.gnupg/scdaemon.conf"; echo _)" "scdaemon.conf after one -y run"
assert_succeeds sca install --yubikey-support --configure-scdaemon --force
assert_eq "$(printf 'reader-port Yubico\ndisable-ccid\npcsc-shared\n_')" \
  "$(cat "$HOME/.gnupg/scdaemon.conf"; echo _)" "scdaemon.conf after two -y runs"
# --dry-run says what it would add and leaves scdaemon.conf alone
reset_home
mkdir -p "$HOME/.gnupg"
printf 'reader-port Yubico\n' > "$HOME/.gnupg/scdaemon.conf"
output="$(sca install --yubikey-support --configure-scdaemon --dry-run 2>&1)" \
  || fail "install --yubikey-support --configure-scdaemon --dry-run: ${output}"
[[ "${output}" == *"would add to "*"scdaemon.conf: disable-ccid pcsc-shared"* ]] \
  || fail "-y dry run names the scdaemon.conf lines: ${output}"
assert_eq 'reader-port Yubico' "$(cat "$HOME/.gnupg/scdaemon.conf")" \
  "scdaemon.conf after a -y dry run"

# --configure-scdaemon without --yubikey-support or --openpgp is refused before
# anything is installed, whatever else is given
for extra in '' --air-gapped --fido2 --exclude-pkcs11-support; do
  reset_home
  sca_image
  # shellcheck disable=SC2086 # an empty extra adds no argument
  output="$(sca install --configure-scdaemon ${extra} 2>&1)" \
    && fail "--configure-scdaemon ${extra} without -y or -g succeeds"
  [[ "${output}" == *"--configure-scdaemon needs --yubikey-support (-y) or --openpgp (-g). nothing was installed."* ]] \
    || fail "--configure-scdaemon ${extra} names both flags: ${output}"
  if [ -e "$HOME/apt-get.log" ] || [ -e "$HOME/sudo.log" ] || [ -e "$HOME/bin/sca" ]; then
    fail "nothing is installed for --configure-scdaemon ${extra}"
  fi
done

# one package fails: the rest are still attempted, the run fails and names it
reset_home
output="$(APT_FAIL="ykcs11 opensc" sca install --yubikey-support 2>&1)"
status=$?
[ "${status}" -ne 0 ] || fail "install exits non-zero when a package fails"
[[ "${output}" == *"ykcs11 - retry with: sudo apt-get install -y ykcs11"* ]] \
  || fail "failure message names ykcs11 and the retry command: ${output}"
[[ "${output}" == *"opensc - retry with: sudo apt-get install -y opensc"* ]] \
  || fail "all failures are reported together: ${output}"
grep -q 'install -y scdaemon' "$HOME/apt-get.log" 2>/dev/null \
  || fail "packages after the failed one are still attempted"

# every package is listed, and its name is printed right before sudo runs
reset_home
output="$(sca install 2>&1)"
[[ "${output}" == *"checking prerequisite packages:"* ]] \
  || fail "the package checks are announced: ${output}"
[[ "${output}" == *"  openssl: not installed, installing (sudo apt-get install -y openssl)"$'\n'"sudo: apt-get install -y openssl"* ]] \
  || fail "the package is named before sudo runs: ${output}"

# without --usb-stick-tools the usb stick builder tools are not installed on
# x86_64, and one line names the option. datefudge is never installed
iso_image_tools="squashfs-tools xorriso qemu-system-x86 qemu-utils apt-mirror device-tree-compiler"
skip_hint="  skipping the usb stick builder tools (add --usb-stick-tools to build the sca usb stick)"
reset_home
output="$(FAKE_ARCH=x86_64 sca install 2>&1)" || fail "install on x86_64: ${output}"
for package in ${iso_image_tools} datefudge; do
  grep -q "install -y ${package}\$" "$HOME/apt-get.log" 2>/dev/null \
    && fail "${package} is not installed without --usb-stick-tools"
done
assert_eq 1 "$(grep -cxF "${skip_hint}" <<< "${output}")" \
  "one skip line naming --usb-stick-tools: ${output}"

# with --usb-stick-tools they are installed on x86_64, with no skip line
reset_home
output="$(FAKE_ARCH=x86_64 sca install --usb-stick-tools 2>&1)" \
  || fail "install -u on x86_64: ${output}"
for package in ${iso_image_tools}; do
  grep -q "install -y ${package}\$" "$HOME/apt-get.log" 2>/dev/null \
    || fail "${package} is installed on x86_64 with --usb-stick-tools"
done
[[ "${output}" != *"skipping the usb stick builder tools"* ]] \
  || fail "no skip line on x86_64 with --usb-stick-tools: ${output}"

# dry runs: -k lists none of them and no datefudge, -u would install each
reset_home
output="$(FAKE_ARCH=x86_64 sca install --dry-run -k 2>&1)" \
  || fail "dry run -k on x86_64: ${output}"
for package in ${iso_image_tools} datefudge; do
  [[ "${output}" != *"${package}"* ]] \
    || fail "dry run -k does not list ${package}: ${output}"
done
assert_eq 1 "$(grep -cxF "${skip_hint}" <<< "${output}")" \
  "dry run -k prints the skip line once: ${output}"
reset_home
output="$(FAKE_ARCH=x86_64 sca install --dry-run -u 2>&1)" \
  || fail "dry run -u on x86_64: ${output}"
for package in ${iso_image_tools}; do
  [[ "${output}" == *"  ${package}: not installed, would install (sudo apt-get install -y ${package})"* ]] \
    || fail "dry run -u would install ${package}: ${output}"
done
[[ "${output}" != *"skipping the usb stick builder tools"* ]] \
  || fail "no skip line in a dry run with -u: ${output}"

# --usb-stick-tools with --air-gapped is refused before anything is installed
reset_home
sca_image
output="$(sca install -u -a 2>&1)" && fail "-u -a succeeds"
[[ "${output}" == *"--usb-stick-tools is for online installs; the sca usb stick is built on an online Ubuntu host. nothing was installed."* ]] \
  || fail "-u -a says why: ${output}"
if [ -e "$HOME/apt-get.log" ] || [ -e "$HOME/sudo.log" ] || [ -e "$HOME/bin/sca" ]; then
  fail "nothing is installed for -u -a"
fi

# on any other architecture they are skipped, with one line naming it, with or
# without --usb-stick-tools
reset_home
output="$(FAKE_ARCH=aarch64 sca install 2>&1)" || fail "install on aarch64: ${output}"
for package in ${iso_image_tools}; do
  grep -q "install -y ${package}\$" "$HOME/apt-get.log" 2>/dev/null \
    && fail "${package} is not installed on aarch64"
done
assert_eq 1 "$(grep -c 'skipping the usb stick builder tools' <<< "${output}")" \
  "one skip line on aarch64"
[[ "${output}" == *"skipping the usb stick builder tools"*"this host is aarch64."* ]] \
  || fail "the skip line names the architecture: ${output}"

reset_home
output="$(FAKE_ARCH=aarch64 sca install --usb-stick-tools 2>&1)" \
  || fail "install -u on aarch64: ${output}"
for package in ${iso_image_tools}; do
  grep -q "install -y ${package}\$" "$HOME/apt-get.log" 2>/dev/null \
    && fail "${package} is not installed on aarch64 with -u"
done
assert_eq 1 "$(grep -c 'skipping the usb stick builder tools' <<< "${output}")" \
  "one skip line on aarch64 with -u"
[[ "${output}" == *"skipping the usb stick builder tools"*"this host is aarch64."* ]] \
  || fail "the skip line with -u names the architecture: ${output}"

# a dry run on aarch64 prints the same skip line and no would-install for them
reset_home
output="$(FAKE_ARCH=aarch64 sca install --dry-run 2>&1)" \
  || fail "dry run on aarch64: ${output}"
[[ "${output}" == *"skipping the usb stick builder tools"*"this host is aarch64."* ]] \
  || fail "dry run prints the skip line: ${output}"
for package in ${iso_image_tools}; do
  [[ "${output}" != *"${package}: not installed, would install"* ]] \
    || fail "dry run on aarch64 would not install ${package}: ${output}"
done

# sca already installed and every package present: the packages are listed as
# skipped, the message says the checks go on, and sudo is never run
reset_home
sca install > /dev/null 2>&1
rm -f "$HOME/sudo.log"
output="$(ALL_INSTALLED=1 sca install 2>&1)"
status=$?
assert_eq 0 "${status}" "install on a provisioned host exits 0"
[[ "${output}" == *"skipping the sca script step"*"prerequisite checks continue."* ]] \
  || fail "already-installed message says the checks continue: ${output}"
[[ "${output}" == *"  openssl: already installed, skipping"* ]] \
  || fail "skipped packages are listed: ${output}"
[ ! -e "$HOME/sudo.log" ] || fail "sudo is not run on a provisioned host: $(cat "$HOME/sudo.log")"

# --dry-run: the missing packages are listed as would-install, exit 0, and
# nothing is run with sudo or written to ~/bin and ~/.bashrc
reset_home
output="$(sca install --dry-run --yubikey-support 2>&1)"
status=$?
assert_eq 0 "${status}" "dry run exits 0"
[[ "${output}" == *"  ykcs11: not installed, would install (sudo apt-get install -y ykcs11)"* ]] \
  || fail "dry run lists the missing package: ${output}"
[[ "${output}" == *"dry run: nothing was installed or changed."* ]] \
  || fail "dry run says nothing changed: ${output}"
[ ! -e "$HOME/sudo.log" ] || fail "dry run runs no sudo: $(cat "$HOME/sudo.log")"
[ ! -e "$HOME/bin" ] || fail "dry run does not touch ~/bin"
[ ! -e "$HOME/.bashrc" ] || fail "dry run does not edit ~/.bashrc"

# -n works offline too: a host without the sca image layout and a missing .deb
# do not fail the dry run
reset_home
output="$(sca install -n --air-gapped 2>&1)"
status=$?
assert_eq 0 "${status}" "offline dry run exits 0: ${output}"
[[ "${output}" == *"would fail: sca install: this host was not booted from an sca image"* ]] \
  || fail "offline dry run reports the missing layout: ${output}"
[ ! -e "$HOME/sudo.log" ] || fail "offline dry run runs no sudo: $(cat "$HOME/sudo.log")"
[ ! -e "$HOME/bin" ] || fail "offline dry run does not touch ~/bin"

# online with no default route: one message naming --air-gapped, no tcp probe,
# no package attempts, and ~/bin and ~/.bashrc are left alone
online_no_network="no network is reachable, so packages can't be installed \
from the repositories. on an air-gapped sca image, run 'sca install \
--air-gapped' instead. nothing was installed."
reset_home
no_route
output="$(sca install 2>&1)"
status=$?
[ "${status}" -ne 0 ] || fail "online install without a route exits non-zero"
[[ "${output}" == *"${online_no_network}"* ]] \
  || fail "no network names --air-gapped: ${output}"
[[ "${output}" != *"checking prerequisite packages"* ]] \
  || fail "no package is attempted without a network: ${output}"
[ ! -e "$HOME/probe.log" ] || fail "no tcp probe without a default route"
[ ! -e "$HOME/sudo.log" ] || fail "no sudo without a network: $(cat "$HOME/sudo.log")"
[ ! -e "$HOME/bin" ] || fail "nothing is written to ~/bin without a network"
[ ! -e "$HOME/.bashrc" ] || fail "nothing is written to ~/.bashrc without a network"
# an ipv6 default route on a real interface counts as a route
reset_home
no_route
echo '00000000000000000000000000000000 00 00000000000000000000000000000000 00 fe800000000000000000000000000001 00000400 00000001 00000000 00450003     eth0' \
  >> "$SCA_INSTALL_ROOT/proc/net/ipv6_route"
assert_succeeds sca install
assert_file_exists "$HOME/probe.log" "an ipv6 default route is probed"

# online with a route but a failed tcp connect: names the target and the
# firewall and proxy before --air-gapped, after a probe capped at 3 seconds.
# with no /etc/os-release, apt probes the ubuntu archive
online_no_connect="sca install: could not connect to archive.ubuntu.com:80 \
within 3 seconds, so packages can't be installed from the repositories. check \
the firewall and the proxy settings (https_proxy, http_proxy, apt's \
Acquire::http::Proxy, dnf.conf's proxy). on an air-gapped sca image, run 'sca \
install --air-gapped' instead. nothing was installed."
reset_home
output="$(PROBE_FAIL=1 sca install 2>&1)"
status=$?
[ "${status}" -ne 0 ] || fail "online install with a failed probe exits non-zero"
[[ "${output}" == *"${online_no_connect}"* ]] \
  || fail "failed probe names the target and --air-gapped: ${output}"
grep -qF '3 bash -c : > "/dev/tcp/$1/$2" _ archive.ubuntu.com 80' "$HOME/probe.log" 2>/dev/null \
  || fail "the tcp probe is capped at 3 seconds: $(cat "$HOME/probe.log" 2>/dev/null)"
[ ! -e "$HOME/sudo.log" ] || fail "no sudo after a failed probe: $(cat "$HOME/sudo.log")"
[ ! -e "$HOME/bin" ] || fail "nothing is written to ~/bin after a failed probe"

# dry runs of both report would fail and exit 0
reset_home
no_route
output="$(sca install -n 2>&1)"
status=$?
assert_eq 0 "${status}" "online dry run without a route exits 0: ${output}"
[[ "${output}" == *"would fail: sca install: ${online_no_network}"* ]] \
  || fail "online dry run without a route says would fail: ${output}"
reset_home
output="$(PROBE_FAIL=1 sca install -n 2>&1)"
status=$?
assert_eq 0 "${status}" "online dry run with a failed probe exits 0: ${output}"
[[ "${output}" == *"would fail: ${online_no_connect}"* ]] \
  || fail "online dry run with a failed probe says would fail: ${output}"
[ ! -e "$HOME/sudo.log" ] || fail "online dry run runs no sudo: $(cat "$HOME/sudo.log")"

# the probe target follows /etc/os-release on apt: debian and its derivatives
# probe deb.debian.org, ubuntu and its derivatives the ubuntu archive
# probed_target - the host and port the last probe in ~/probe.log connected to
probed_target() {
  tail -n 1 "$HOME/probe.log" 2>/dev/null | awk '{ print $(NF - 1) "/" $NF }'
}
for os_release in 'ID=debian|deb.debian.org/80' \
    'ID=raspbian\nID_LIKE=debian|deb.debian.org/80' \
    'ID=ubuntu\nID_LIKE=debian|archive.ubuntu.com/80' \
    'ID=linuxmint\nID_LIKE="ubuntu debian"|archive.ubuntu.com/80' \
    'ID=arch|archive.ubuntu.com/80'; do
  reset_home
  mkdir -p "$SCA_INSTALL_ROOT/etc"
  printf "${os_release%|*}\n" > "$SCA_INSTALL_ROOT/etc/os-release"
  sca install -n > /dev/null 2>&1
  assert_eq "${os_release##*|}" "$(probed_target)" "probe target for ${os_release%|*}"
done
reset_home
mkdir -p "$SCA_INSTALL_ROOT/etc"
echo 'ID=debian' > "$SCA_INSTALL_ROOT/etc/os-release"
output="$(PROBE_FAIL=1 sca install -n 2>&1)"
[[ "${output}" == *"could not connect to deb.debian.org:80 within 3 seconds"* ]] \
  || fail "failed debian probe names deb.debian.org: ${output}"

# a proxy is probed instead, and its user and password are never shown, even
# with -d. the first set of https_proxy, HTTPS_PROXY, http_proxy, HTTP_PROXY wins
for proxy in 'https_proxy=http://user:secret@proxy.example:3128/|proxy.example/3128' \
    'HTTPS_PROXY=https://proxy.example|proxy.example/443' \
    'http_proxy=proxy.example:8080|proxy.example/8080' \
    'HTTP_PROXY=proxy.example|proxy.example/80' \
    'http_proxy=http://[::1]:3128|::1/3128'; do
  reset_home
  proxy_value="${proxy#*=}"
  (export "${proxy%%=*}=${proxy_value%|*}"; sca install -n > /dev/null 2>&1)
  assert_eq "${proxy##*|}" "$(probed_target)" "probe target for ${proxy%|*}"
done
reset_home
output="$(https_proxy=http://proxyuser:s3cr3tpw@proxy.example:3128/ \
  http_proxy=http://other.example:80 PROBE_FAIL=1 sca -d install 2>&1)"
status=$?
[ "${status}" -ne 0 ] || fail "online install with a failed proxy probe exits non-zero"
[[ "${output}" == *"could not connect to proxy.example:3128 (the proxy in https_proxy) within 3 seconds"* ]] \
  || fail "failed proxy probe names the proxy: ${output}"
[[ "${output}" != *s3cr3tpw* && "${output}" != *proxyuser* ]] \
  || fail "the proxy credentials are not shown: ${output}"
grep -Eq 's3cr3tpw|proxyuser' "$HOME/probe.log" && fail "the proxy credentials are not probed"
grep -q 'connecting to proxy.example:3128' "$HOME/.sca/log" \
  || fail "-d logs the probe: $(cat "$HOME/.sca/log")"
grep -Eq 's3cr3tpw|proxyuser' "$HOME/.sca/log" && fail "the proxy credentials are not logged"

# a proxy variable with an empty host is skipped, never "(the proxy in )": the
# next one is probed, or the default when there is none
reset_home
http_proxy=http://:3128 HTTP_PROXY=proxy.example:8080 sca install -n > /dev/null 2>&1
assert_eq "proxy.example/8080" "$(probed_target)" "an empty-host http_proxy is skipped"
for proxy in 'http://:3128' ':3128' 'http://user@:8080'; do
  reset_home
  output="$(http_proxy="${proxy}" PROBE_FAIL=1 sca -d install -n 2>&1)"
  assert_eq "archive.ubuntu.com/80" "$(probed_target)" "empty-host ${proxy} falls back to the default"
  [[ "${output}" == *"could not connect to archive.ubuntu.com:80 within"* ]] \
    || fail "empty-host ${proxy} names the default: ${output}"
  grep -q 'skipping http_proxy: no host' "$HOME/.sca/log" \
    || fail "-d logs the skipped ${proxy}: $(cat "$HOME/.sca/log")"
done

# apt's Acquire::http::Proxy is probed when no proxy variable is set, and its
# user and password are never shown, even with -d. a variable beats it
reset_home
APT_PROXY=http://u:secret@aptproxy.example:3142/ sca install -n > /dev/null 2>&1
assert_eq "aptproxy.example/3142" "$(probed_target)" "apt's proxy is probed"
for apt_proxy_key in Acquire::http::proxy ACQUIRE::HTTP::PROXY; do
  reset_home
  APT_PROXY_KEY="${apt_proxy_key}" APT_PROXY=http://aptproxy.example:3142 \
    sca install -n > /dev/null 2>&1
  assert_eq "aptproxy.example/3142" "$(probed_target)" "apt's proxy as ${apt_proxy_key} is probed"
done
reset_home
output="$(APT_PROXY=http://u:secret@aptproxy.example:3142/ PROBE_FAIL=1 sca -d install 2>&1)"
[[ "${output}" == *"could not connect to aptproxy.example:3142 (the proxy in apt's Acquire::http::Proxy) within 3 seconds"* ]] \
  || fail "failed apt proxy probe names apt's proxy: ${output}"
[[ "${output}" != *secret* ]] || fail "apt's proxy credentials are not shown: ${output}"
grep -q secret "$HOME/probe.log" "$HOME/.sca/log" \
  && fail "apt's proxy credentials are not probed or logged"
grep -q 'connecting to aptproxy.example:3142' "$HOME/.sca/log" \
  || fail "-d logs the apt proxy probe: $(cat "$HOME/.sca/log")"
for apt_proxy in DIRECT ''; do
  reset_home
  APT_PROXY="${apt_proxy}" sca install -n > /dev/null 2>&1
  assert_eq "archive.ubuntu.com/80" "$(probed_target)" "apt proxy '${apt_proxy}' is no proxy"
done
reset_home
APT_PROXY=http://aptproxy.example:3142 http_proxy=proxy.example:8080 \
  sca install -n > /dev/null 2>&1
assert_eq "proxy.example/8080" "$(probed_target)" "a proxy variable beats apt's proxy"

# with no proxy, apt probes the host of its first http(s) deb source: one-line
# sources.list, then sources.list.d/*.list and *.sources (deb822). deb-src,
# comments, disabled stanzas and file: sources are skipped. apt's proxy beats it
# apt_sources <file> <content> - writes an apt sources file in the fake root
apt_sources() {
  mkdir -p "$SCA_INSTALL_ROOT/etc/apt/sources.list.d"
  printf '%b' "$2" > "$SCA_INSTALL_ROOT/etc/apt/$1"
}
ubuntu_sources='Types: deb\nURIs: http://mirror.lan:8080/ubuntu\nSuites: noble\nComponents: main\n'
reset_home
apt_sources sources.list.d/local.sources "${ubuntu_sources}"
sca install -n > /dev/null 2>&1
assert_eq "mirror.lan/8080" "$(probed_target)" "a deb822 mirror is probed"
reset_home
apt_sources sources.list.d/local.sources "${ubuntu_sources}"
output="$(PROBE_FAIL=1 sca install -n 2>&1)"
[[ "${output}" == *"could not connect to mirror.lan:8080 within 3 seconds"* ]] \
  || fail "failed mirror probe names the mirror, not a proxy: ${output}"
reset_home
apt_sources sources.list '# comment\ndeb-src http://src.lan/ubuntu noble main\ndeb [arch=amd64 signed-by=/k.gpg] https://mirror.lan/ubuntu noble main\n'
sca install -n > /dev/null 2>&1
assert_eq "mirror.lan/443" "$(probed_target)" "a one-line deb source is probed"
# ubuntu 24.04: a comment-only sources.list and ubuntu.sources
reset_home
apt_sources sources.list '# Ubuntu sources have moved to /etc/apt/sources.list.d/ubuntu.sources\n'
apt_sources sources.list.d/ubuntu.sources "# comment\n\n${ubuntu_sources}"
sca install -n > /dev/null 2>&1
assert_eq "mirror.lan/8080" "$(probed_target)" "ubuntu.sources is probed after a comment-only sources.list"
reset_home
apt_sources sources.list 'deb file:/media/cdrom noble main\ndeb [ trusted=yes ] cdrom:[Ubuntu]/ noble main\n'
apt_sources sources.list.d/a.sources 'Types: deb\nURIs: http://disabled.lan/ubuntu\nEnabled: no\n\nTypes: deb-src\nURIs: http://src.lan/ubuntu\n'
apt_sources sources.list.d/b.sources "${ubuntu_sources}"
sca install -n > /dev/null 2>&1
assert_eq "mirror.lan/8080" "$(probed_target)" "disabled, deb-src and file: sources are skipped"
reset_home
apt_sources sources.list 'deb file:/media/cdrom noble main\n'
apt_sources sources.list.d/broken.sources 'URIs\n'
output="$(sca install -n 2>&1)"
assert_eq "archive.ubuntu.com/80" "$(probed_target)" "no usable source falls back to the default"
[[ "${output}" != *awk* && "${output}" != *grep* && "${output}" != *"No such file"* ]] \
  || fail "no usable source prints no errors: ${output}"
reset_home
apt_sources sources.list.d/local.sources "${ubuntu_sources}"
APT_PROXY=http://aptproxy.example:3142 sca install -n > /dev/null 2>&1
assert_eq "aptproxy.example/3142" "$(probed_target)" "apt's proxy beats the sources"

# a proxy variable can't inject commands into the probe. the real timeout runs
# the probe here; the bogus host fails to resolve, capped at 3 seconds
reset_home
(unset -f timeout; export http_proxy='http://$(touch${IFS}injected):80'
  cd "$HOME" && sca install -n > /dev/null 2>&1)
[ ! -e "$HOME/injected" ] || fail "a proxy variable is not run as a command"

# offline on a host that was not booted from an sca image: fails, naming the
# missing paths, before sudo runs
reset_home
output="$(sca install --air-gapped 2>&1)"
status=$?
[ "${status}" -ne 0 ] || fail "offline install without /opt/sca exits non-zero"
[[ "${output}" == *"this host was not booted from an sca image"*"${SCA_INSTALL_ROOT}/opt/sca/bin/sca"*"${SCA_INSTALL_ROOT}/opt/sca/packages/"*"nothing was installed."* ]] \
  || fail "missing sca image layout is named: ${output}"
[ ! -e "$HOME/sudo.log" ] || fail "no sudo without the sca image: $(cat "$HOME/sudo.log")"
[ ! -e "$HOME/bin" ] || fail "nothing is written to ~/bin without the sca image"

# offline on an sca image that can reach the network: warns on stderr, and the
# install goes on and succeeds
reset_home
sca_image
touch "$SCA_INSTALL_ROOT/opt/sca/packages/openssl.deb"
output="$(sca install --air-gapped 2>&1 > /dev/null)"
status=$?
assert_eq 0 "${status}" "offline install with a network exits 0: ${output}"
[[ "${output}" == *"sca install: warning: this host can reach the network. an air-gapped sca appliance should not."* ]] \
  || fail "a reachable network is warned about on stderr: ${output}"
grep -q 'openssl.deb' "$HOME/apt-get.log" 2>/dev/null \
  || fail "the install goes on after the warning"
# offline on an sca image with no network: no warning
reset_home
sca_image
touch "$SCA_INSTALL_ROOT/opt/sca/packages/openssl.deb"
no_route
output="$(sca install --air-gapped 2>&1)"
status=$?
assert_eq 0 "${status}" "offline install without a network exits 0: ${output}"
[[ "${output}" != *"warning"* ]] || fail "no warning without a network: ${output}"
# ... and writes the bash completion, as the online install does
assert_file_exists "$HOME/bin/sca_completion" "offline install writes ~/bin/sca_completion"
bash -n "$HOME/bin/sca_completion" || fail "offline ~/bin/sca_completion is valid bash"
# bash -n accepts an empty file: check it really registers the completion
bash -c '. "$1" && complete -p sca' _ "$HOME/bin/sca_completion" 2>/dev/null \
  | grep -q -- '-F _sca_complete sca' \
  || fail "offline ~/bin/sca_completion registers the sca completion"
[[ "${output}" == *"run . ~/bin/sca_completion"* ]] \
  || fail "offline install tells how to load the completion: ${output}"
# --force rewrites a stale completion instead of deleting it
echo '# stale' > "$HOME/bin/sca_completion"
output="$(sca install --force --air-gapped 2>&1)" \
  || fail "offline install --force exits 0: ${output}"
assert_file_exists "$HOME/bin/sca_completion" "offline install --force keeps ~/bin/sca_completion"
! grep -q '# stale' "$HOME/bin/sca_completion" \
  || fail "offline install --force rewrites ~/bin/sca_completion"
bash -n "$HOME/bin/sca_completion" || fail "offline --force ~/bin/sca_completion is valid bash"
[ -s "$HOME/bin/sca_completion" ] || fail "offline install --force writes a non-empty ~/bin/sca_completion"
# without --force an installed sca is skipped and its completion left alone
echo '# kept' > "$HOME/bin/sca_completion"
output="$(sca install --air-gapped 2>&1)"
[[ "${output}" == *"sca is already installed in ~/bin/sca, skipping the sca script step"* ]] \
  || fail "offline install without --force skips an installed sca: ${output}"
assert_eq '# kept' "$(cat "$HOME/bin/sca_completion")" \
  "offline install without --force leaves ~/bin/sca_completion"
# a dry run names the completion file and writes nothing to ~/bin
reset_home
sca_image
output="$(sca install --air-gapped --dry-run 2>&1)" \
  || fail "offline dry run exits 0: ${output}"
[[ "${output}" == *"~/bin/sca_completion"* ]] \
  || fail "offline dry run names ~/bin/sca_completion: ${output}"
[ ! -e "$HOME/bin" ] || fail "offline dry run writes nothing to ~/bin"
# the online install still writes it
reset_home
output="$(sca install 2>&1)" || fail "online install exits 0: ${output}"
assert_file_exists "$HOME/bin/sca_completion" "online install writes ~/bin/sca_completion"
bash -n "$HOME/bin/sca_completion" || fail "online ~/bin/sca_completion is valid bash"
[[ "${output}" == *"run . ~/bin/sca_completion"* ]] \
  || fail "online install tells how to load the completion: ${output}"

# offline: a sca usb stick without its packages is an error
offline_packages="${SCA_INSTALL_ROOT}/opt/sca/packages/"
reset_home
sca_image
output="$(sca install --air-gapped 2>&1)"
status=$?
[ "${status}" -ne 0 ] || fail "offline install exits non-zero when the .deb files are missing"
[[ "${output}" == *"no .deb files in ${offline_packages}"* ]] \
  || fail "missing .deb files are reported: ${output}"
# the openpgp and fido2 sets must be installed after the stick's .deb files
reset_home
sca_image
output="$(sca install --air-gapped --openpgp 2>&1)"
[[ "${output}" == *"scdaemon - not installed and not among the .deb files in ${offline_packages}"* \
  && "${output}" == *"yubikey-manager - not installed"* ]] \
  || fail "missing openpgp packages are named: ${output}"
# a package the live image already ships is not a failure
reset_home
sca_image
output="$(dpkg-query() {
    [ "${*: -1}" = openssh-client ] && echo 'install ok installed' && return 0
    return 1
  }
  export -f dpkg-query; sca install --air-gapped --fido2 2>&1)"
[[ "${output}" == *"libfido2-1 - not installed"* ]] \
  || fail "missing fido2 package is named: ${output}"
[[ "${output}" != *"openssh-client - not installed"* ]] \
  || fail "an installed package is not reported missing offline: ${output}"
# pam_u2f is online only: the stick doesn't carry it
[[ "${output}" != *"libpam-u2f"* && "${output}" != *"pamu2fcfg"* ]] \
  || fail "pam_u2f is not looked for offline: ${output}"

# no apt-get / dpkg-query: fail before touching ~/bin, listing the packages.
# PATH is a folder linking every tool except those two, and dnf and rpm, which
# a runner may have.
reset_home
no_apt_bin="$(mktemp -d "${TMPDIR:-/tmp}/sca-test-bin.XXXXXX")" || exit 2
test_cleanup+=("${no_apt_bin}")
for dir in /usr/local/sbin /usr/local/bin /usr/sbin /usr/bin /sbin /bin; do
  for tool in "${dir}"/*; do
    case "${tool##*/}" in apt-get | dpkg-query | dnf | rpm ) continue ;; esac
    [ -e "${no_apt_bin}/${tool##*/}" ] || ln -s "${tool}" "${no_apt_bin}/${tool##*/}"
  done
done
output="$(unset -f apt-get dpkg-query; PATH="${no_apt_bin}" sca install --yubikey-support 2>&1)"
status=$?
[ "${status}" -ne 0 ] || fail "install exits non-zero without apt-get"
[ ! -e "$HOME/bin" ] || fail "\$HOME/bin is not touched without apt-get"
[[ "${output}" == *"ykcs11"* && "${output}" == *"opensc"* && "${output}" == *"openssl"* ]] \
  || fail "required packages are listed: ${output}"
[[ "${output}" != *"datefudge"* ]] || fail "datefudge is not listed: ${output}"
[[ "${output}" == *"docs/ssh-yubikey-options.md"* ]] \
  || fail "platform docs are referenced: ${output}"
[ ! -e "$HOME/apt-get.log" ] || fail "nothing is installed without apt-get"
# -k lists pam_u2f too
output="$(unset -f apt-get dpkg-query; PATH="${no_apt_bin}" sca install -k 2>&1)"
[[ "${output}" == *" libfido2-1 libpam-u2f pamu2fcfg"* ]] \
  || fail "-k lists the pam_u2f packages: ${output}"
# the builder tools are listed only with --usb-stick-tools on x86_64, as only
# there are they installed
output="$(unset -f apt-get dpkg-query; FAKE_ARCH=x86_64 PATH="${no_apt_bin}" sca install -u 2>&1)"
for package in ${iso_image_tools}; do
  [[ "${output}" == *" ${package}"* ]] || fail "${package} is listed on x86_64 with -u: ${output}"
done
output="$(unset -f apt-get dpkg-query; FAKE_ARCH=x86_64 PATH="${no_apt_bin}" sca install 2>&1)"
for package in ${iso_image_tools}; do
  [[ "${output}" != *" ${package}"* ]] || fail "${package} is not listed without -u: ${output}"
done
output="$(unset -f apt-get dpkg-query; FAKE_ARCH=aarch64 PATH="${no_apt_bin}" sca install -u 2>&1)"
[[ "${output}" == *"openssl"* ]] || fail "core packages are listed on aarch64: ${output}"
for package in ${iso_image_tools}; do
  [[ "${output}" != *" ${package}"* ]] || fail "${package} is not listed on aarch64: ${output}"
done

# a dnf host: no apt-get, and dnf, rpm and systemctl stubbed like apt above.
# rpm -q reports installed the names in RPM_INSTALLED, dnf records what it was
# asked to install and fails for names in DNF_FAIL, and pcscd.socket is active
# when PCSCD_ACTIVE is set
rpm() {
  [ "$1" = -q ] && [ "$2" = --quiet ] || return 1
  [[ " ${RPM_INSTALLED:-} " == *" $3 "* ]]
}
dnf() {
  echo "$*" >> "$HOME/dnf.log"
  local arg
  for arg in "$@"; do
    [[ " ${DNF_FAIL:-} " == *" ${arg} "* ]] && return 1
  done
  return 0
}
systemctl() {
  echo "$*" >> "$HOME/systemctl.log"
  [ "$*" = 'is-active --quiet pcscd.socket' ] && [ -n "${PCSCD_ACTIVE:-}" ]
}
export -f rpm dnf systemctl
dnf_install() {
  (unset -f apt-get dpkg-query; PATH="${no_apt_bin}" sca install "$@")
}

# -y -g -k install the fedora names, skip what rpm reports installed, and never
# use apt-get. the usb stick builder tools are skipped, even on x86_64
reset_home
output="$(RPM_INSTALLED="openssl gnupg2" FAKE_ARCH=x86_64 dnf_install -y -g -k 2>&1)" \
  || fail "install -y -g -k on dnf: ${output}"
for package in openssh-clients openssl-pkcs11 pcsc-lite pcsc-lite-ccid \
    opensc pkcs11-provider yubico-piv-tool yubikey-manager gnupg2-scdaemon libfido2 \
    pam-u2f pamu2fcfg; do
  grep -q "^install -y ${package}\$" "$HOME/dnf.log" 2>/dev/null \
    || fail "${package} is installed with dnf: $(cat "$HOME/dnf.log" 2>/dev/null)"
done
for package in openssl gnupg2; do
  grep -q "^install -y ${package}\$" "$HOME/dnf.log" \
    && fail "${package}, already installed, is not installed again"
  [[ "${output}" == *"  ${package}: already installed, skipping"* ]] \
    || fail "${package} is listed as skipped: ${output}"
done
[[ "${output}" == *"  libfido2: not installed, installing (sudo dnf install -y libfido2)"* ]] \
  || fail "the dnf command is named: ${output}"
[ ! -e "$HOME/apt-get.log" ] || fail "apt-get is not run on dnf"
for package in ${iso_image_tools}; do
  grep -q "install -y ${package}\$" "$HOME/dnf.log" \
    && fail "${package} is not installed on dnf"
done
[[ "${output}" == *"skipping the usb stick builder tools: the sca usb stick is built on Ubuntu."* ]] \
  || fail "the builder tools skip line on dnf: ${output}"
grep -q "install -y datefudge\$" "$HOME/dnf.log" && fail "datefudge is not installed on dnf"
assert_file_exists "$HOME/bin/sca" "sca copied to ~/bin on dnf"
assert_eq "mirrors.fedoraproject.org/443" "$(probed_target)" "dnf probes the fedora mirrors"
[ ! -e "$HOME/apt-config.log" ] || fail "apt-config is not run on dnf"

# dnf probes the proxy in the [main] section of /etc/dnf/dnf.conf. a proxy
# variable beats it, _none_ is no proxy, and other sections are not read. apt
# sources are not read on dnf
# dnf_conf <content> - writes /etc/dnf/dnf.conf in the fake root
dnf_conf() {
  mkdir -p "$SCA_INSTALL_ROOT/etc/dnf"
  printf '%b' "$1" > "$SCA_INSTALL_ROOT/etc/dnf/dnf.conf"
}
reset_home
dnf_conf '[main]\ngpgcheck=1\nproxy = http://dnfproxy.example:3128\n'
output="$(PROBE_FAIL=1 dnf_install -n 2>&1)"
assert_eq "dnfproxy.example/3128" "$(probed_target)" "dnf.conf's proxy is probed"
[[ "${output}" == *"could not connect to dnfproxy.example:3128 (the proxy in /etc/dnf/dnf.conf) within 3 seconds"* ]] \
  || fail "failed dnf proxy probe names dnf.conf: ${output}"
reset_home
dnf_conf '[main]\nproxy=http://dnfproxy.example:3128\n'
https_proxy=http://proxy.example:8080 dnf_install -n > /dev/null 2>&1
assert_eq "proxy.example/8080" "$(probed_target)" "a proxy variable beats dnf.conf's proxy"
for conf in '[main]\nproxy=_none_\n' '[other]\nproxy=http://dnfproxy.example:3128\n'; do
  reset_home
  dnf_conf "${conf}"
  mkdir -p "$SCA_INSTALL_ROOT/etc/apt"
  echo 'deb http://mirror.lan/ubuntu noble main' > "$SCA_INSTALL_ROOT/etc/apt/sources.list"
  dnf_install -n > /dev/null 2>&1
  assert_eq "mirrors.fedoraproject.org/443" "$(probed_target)" "dnf.conf ${conf} is no proxy"
done
reset_home
dnf_install -n > /dev/null 2>&1
[ ! -e "$HOME/apt-config.log" ] || fail "apt-config is not run on dnf"

# --usb-stick-tools on dnf: the same skip line, nothing installed, exit 0
reset_home
output="$(FAKE_ARCH=x86_64 dnf_install --usb-stick-tools 2>&1)" \
  || fail "install -u on dnf: ${output}"
for package in ${iso_image_tools}; do
  grep -q "install -y ${package}\$" "$HOME/dnf.log" \
    && fail "${package} is not installed on dnf with -u"
done
[[ "${output}" == *"skipping the usb stick builder tools: the sca usb stick is built on Ubuntu."* ]] \
  || fail "the builder tools skip line on dnf with -u: ${output}"

# pcscd.socket: the enable command is printed when inactive, never run, and
# not printed when active or when neither pkcs11 nor openpgp is installed
pcscd_hint="run 'sudo systemctl enable --now pcscd.socket' so the smart card tools can reach the yubikey."
[[ "${output}" == *"${pcscd_hint}"* ]] || fail "pcscd hint when inactive: ${output}"
grep -q enable "$HOME/systemctl.log" "$HOME/sudo.log" 2>/dev/null \
  && fail "systemctl enable is never run"
reset_home
output="$(PCSCD_ACTIVE=1 dnf_install -y 2>&1)" || fail "install -y on dnf: ${output}"
[[ "${output}" != *"pcscd.socket"* ]] || fail "no pcscd hint when active: ${output}"
reset_home
output="$(dnf_install -x -k 2>&1)" || fail "install -x -k on dnf: ${output}"
[[ "${output}" != *"pcscd.socket"* ]] || fail "no pcscd hint without pkcs11 or openpgp: ${output}"
reset_home
output="$(dnf_install -x -g 2>&1)" || fail "install -x -g on dnf: ${output}"
[[ "${output}" == *"${pcscd_hint}"* ]] || fail "pcscd hint with --openpgp: ${output}"

# -n: the would-install lines name dnf, and nothing is run or written
reset_home
output="$(dnf_install -n -y -g -k 2>&1)"
status=$?
assert_eq 0 "${status}" "dry run on dnf exits 0: ${output}"
[[ "${output}" == *"  libfido2: not installed, would install (sudo dnf install -y libfido2)"* ]] \
  || fail "dry run on dnf lists the missing package: ${output}"
[[ "${output}" == *"${pcscd_hint}"* ]] || fail "dry run prints the pcscd hint: ${output}"
[ ! -e "$HOME/sudo.log" ] || fail "dry run on dnf runs no sudo: $(cat "$HOME/sudo.log")"
[ ! -e "$HOME/dnf.log" ] || fail "dry run on dnf runs no dnf: $(cat "$HOME/dnf.log")"
[ ! -e "$HOME/bin" ] || fail "dry run on dnf does not touch ~/bin"

# a failing dnf install is reported with its retry command, the rest are tried
reset_home
output="$(DNF_FAIL=libfido2 dnf_install -k 2>&1)"
status=$?
[ "${status}" -ne 0 ] || fail "install on dnf exits non-zero when a package fails"
[[ "${output}" == *"libfido2 - retry with: sudo dnf install -y libfido2"* ]] \
  || fail "the dnf failure names the retry command: ${output}"
grep -q '^install -y yubikey-manager$' "$HOME/dnf.log" 2>/dev/null \
  || fail "packages after the failed one are still attempted on dnf"

# --air-gapped on dnf: one clear error, with or without -n, before ~/bin
air_gapped_dnf="sca install: --air-gapped installs the .deb files of an sca \
image and needs apt-get. this host has dnf; run sca install without \
--air-gapped. nothing was installed."
for dry_run in '' -n; do
  reset_home
  sca_image
  touch "$SCA_INSTALL_ROOT/opt/sca/packages/openssl.deb"
  output="$(dnf_install --air-gapped ${dry_run} 2>&1)"
  status=$?
  [ "${status}" -ne 0 ] || fail "install --air-gapped ${dry_run} on dnf exits non-zero"
  [[ "${output}" == *"${air_gapped_dnf}"* ]] \
    || fail "install --air-gapped ${dry_run} on dnf names the reason: ${output}"
  [ ! -e "$HOME/bin" ] || fail "install --air-gapped ${dry_run} on dnf does not touch ~/bin"
  [ ! -e "$HOME/sudo.log" ] || fail "install --air-gapped ${dry_run} on dnf runs no sudo"
done

test_done
