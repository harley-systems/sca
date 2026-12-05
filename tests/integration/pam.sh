#!/bin/bash
################################################################################
# integration test: runs 'sca security_key fido2_login enable sudo' and
# 'disable sudo' against a real sudo and pam_u2f, one unprivileged container
# per distribution, and checks that password sudo still works after each.
#
# not part of 'make check'; run it with 'make check-pam'. it needs:
#
# - docker (no --privileged, no volumes, no bind mounts).
# - network: the images on the first run, the packages every run.
#
# no YubiKey: pam_u2f finds no device and must let sudo fall through to the
# password. PAM_IMAGES (space-separated, set by the Makefile) picks the images;
# the default is ubuntu:26.04 debian:trixie fedora:latest. in each container,
# tests/integration/pam_tests.sh installs sudo and pam_u2f, builds sca and runs
# the checks named below, in order. this script prints one summary line per
# check and image, and exits non-zero if any check failed or gave no result,
# or a container could not be run.

cd "$(dirname "$0")/../.." || exit 2

read -r -a images <<< "${PAM_IMAGES-ubuntu:26.04 debian:trixie fedora:latest}"
# the checks pam_tests.sh runs, in this order; see there for what each does
checks=(setup baseline status-before enable module-path sudo-after-enable
  enable-again status-enabled disable sudo-after-disable status-after)

command -v docker > /dev/null || { echo "error: docker is required" >&2; exit 2; }
[ "${#images[@]}" -gt 0 ] || { echo "error: PAM_IMAGES is empty" >&2; exit 2; }

cids=()
output="$(mktemp)" || exit 2
trap 'for cid in "${cids[@]}"; do docker rm -f "${cid}" > /dev/null 2>&1; done; rm -f "${output}"' EXIT
trap 'exit 130' INT TERM

summary=()
status=0
for image in "${images[@]}"; do
  echo "== ${image}"
  : > "${output}"
  container_status=0
  # the source tree is copied in with 'docker cp' rather than bind mounted, as
  # in gnupg.sh: a bind source is resolved on the docker host.
  if cid="$(docker create "${image}" bash /src/tests/integration/pam_tests.sh "${checks[@]}")" \
     && [ -n "${cid}" ]; then
    cids+=("${cid}")
    if docker cp "${PWD}" "${cid}":/src; then
      docker start -a "${cid}" 2>&1 | tee "${output}"
      container_status="${PIPESTATUS[0]}"
    else
      echo "error: docker cp into the ${image} container failed" >&2
      container_status=1
    fi
    docker rm -f "${cid}" > /dev/null 2>&1
  else
    echo "error: docker create ${image} failed" >&2
    container_status=1
  fi

  for check in "${checks[@]}"; do
    result="$(awk -v c="${check}" '($1 == "PASS" || $1 == "FAIL") && $2 == c { print; exit }' "${output}")"
    if [ -z "${result}" ]; then
      result="FAIL ${check} (no result)"
    fi
    [[ "${result}" == "PASS ${check}" ]] || status=1
    summary+=("${result%% *} ${image} ${result#* }")
  done
  if [ "${container_status}" -ne 0 ]; then
    summary+=("FAIL ${image} container exited ${container_status}")
    status=1
  fi
done

echo
echo "== check-pam summary"
printf '%s\n' "${summary[@]}"
exit "${status}"
