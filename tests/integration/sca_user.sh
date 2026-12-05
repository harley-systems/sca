#!/bin/bash
################################################################################
# the user sca in the privileged integration container (see docker.sh), as a
# user would set it up. sourced by the scripts that run in the container:
# tests/integration/sca_usb_stick.sh and tests/integration/appliance_image.sh.
#
# they run as root, install packages and create the user sca, so this refuses
# to run outside a container.

if [ ! -f /.dockerenv ] || [ "$(id -u)" != 0 ]; then
  echo "error: run this through 'make integration' or 'make check-appliance', not directly" >&2
  exit 2
fi

src=/src
user=sca
home="/home/${user}"
sca_home="${home}/.sca/"
downloads="${sca_home}downloads/"

# run a command as the user sca, with its HOME (env rather than sudo -H, which
# not every sudo implementation has)
as_sca() { sudo -u "${user}" -- env HOME="${home}" "$@"; }

# prepare_sca_user [PACKAGE...] - installs the tools a user has (sudo, make,
# wget, gpgv) and PACKAGE, creates the user sca with sudo, builds sca from
# /src and installs it with 'sca install', which copies it to ~/bin, writes the
# config and installs the image tools. sets sca to the installed sca. exits on
# a failure.
prepare_sca_user() {
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq || exit 1
  apt-get install -y -qq --no-install-recommends sudo make ca-certificates wget gpg gpgv "$@" > /dev/null || exit 1
  if ! grep -qs '^Components:.*universe' /etc/apt/sources.list.d/ubuntu.sources; then
    echo "error: the apt sources of this image do not include universe, which the offline packages need" >&2
    exit 1
  fi
  id "${user}" > /dev/null 2>&1 || useradd -m -s /bin/bash "${user}" 2> /dev/null
  echo "${user} ALL=(ALL) NOPASSWD:ALL" > "/etc/sudoers.d/${user}"
  chmod 440 "/etc/sudoers.d/${user}"
  mkdir -p "${downloads}"
  chown -R "${user}:${user}" "${home}"
  as_sca cp -r "${src}" "${home}/src"
  as_sca make -s -C "${home}/src" sca > /dev/null || exit 1
  # sca install copies sca to ~/bin, writes ~/bin/sca_completion and the config,
  # and, with --usb-stick-tools in sca_install_flags, the iso image and qemu tools
  # shellcheck disable=SC2086 # the caller's flags, split on purpose
  as_sca "${home}/src/build/sca.sh" install ${sca_install_flags:-} > /dev/null || exit 1
  # shellcheck disable=SC2034 # used by the scripts that source this
  sca="${home}/bin/sca"
}
