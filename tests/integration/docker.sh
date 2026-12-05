#!/bin/bash
################################################################################
# the privileged ubuntu build container of the integration tests. sourced by
# tests/integration/run.sh ('make integration') and
# tests/integration/appliance_qemu.sh ('make check-appliance'), from the root
# of the source tree.
#
# a privileged container is root on this host: run it only on code you trust,
# never on pull requests.

# create_integration_container VERSION_ID CACHE SCRIPT - creates, without
# starting it, a privileged ubuntu container of the release of VERSION_ID that
# runs SCRIPT (a path under the source tree) with bash, copies the source tree
# into it at /src, and sets integration_cid to its id. the docker volume CACHE
# is mounted at /home/sca/.sca/downloads, so downloads are kept between runs.
# returns non-zero, leaving nothing behind, when docker fails.
create_integration_container() {
  local version_id=$1 cache=$2 script=$3
  integration_cid=''
  # the source tree is copied in with 'docker cp' rather than bind mounted: a
  # bind source is resolved on the docker host, so where the client sees the
  # repo at another path (a containerised CI job talking to the host's socket)
  # docker would mount an empty /src. 'docker cp' reads the tree on the client
  # side.
  integration_cid="$(docker create --privileged \
    -e UBUNTU_VERSION_ID="${version_id}" \
    -v "${cache}":/home/sca/.sca/downloads \
    "ubuntu:${version_id%%-*}" bash "/src/${script}")" || { integration_cid=''; return 1; }
  if ! docker cp "${PWD}" "${integration_cid}":/src; then
    remove_integration_container
    return 1
  fi
}

# remove_integration_container - removes the container, if there is one
remove_integration_container() {
  [ -n "${integration_cid}" ] && docker rm -f "${integration_cid}" > /dev/null 2>&1
  integration_cid=''
}
