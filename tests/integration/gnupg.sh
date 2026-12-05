#!/bin/bash
################################################################################
# integration test: runs every tests/test_security_key_openpgp_*.sh (the
# software-key OpenPGP tests, which skip without gpg) under each GnuPG release
# sca supports, one unprivileged debian container per release.
#
# not part of 'make check'; run it with 'make check-gnupg'. it needs:
#
# - docker (no --privileged, no volumes, no bind mounts).
# - network: the debian images on the first run, the apt packages every run.
#
# GNUPG_IMAGES (space-separated, set by the Makefile) picks the images; the
# default, debian:bookworm debian:trixie, is GnuPG 2.2 and 2.4. in each
# container, tests/integration/gnupg_tests.sh installs gnupg, builds sca and
# runs the tests as a normal user. this script prints one summary line per test
# and image, and exits non-zero if any test failed, skipped for lack of gpg or
# gave no result, or a container could not be run.

cd "$(dirname "$0")/../.." || exit 2

read -r -a images <<< "${GNUPG_IMAGES:-debian:bookworm debian:trixie}"
tests=(tests/test_security_key_openpgp_*.sh)

command -v docker > /dev/null || { echo "error: docker is required" >&2; exit 2; }
[ "${#images[@]}" -gt 0 ] || { echo "error: GNUPG_IMAGES is empty" >&2; exit 2; }
[ -f "${tests[0]}" ] || { echo "error: no tests/test_security_key_openpgp_*.sh found" >&2; exit 2; }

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
  # in run.sh: a bind source is resolved on the docker host, so where the
  # client sees the repo at another path docker would mount an empty /src.
  # the container's own copy also keeps its build/ away from this checkout's.
  if cid="$(docker create "${image}" bash /src/tests/integration/gnupg_tests.sh "${tests[@]}")" \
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

  version="$(sed -n 's/^gnupg //p' "${output}" | head -n1)"
  label="${image} (gpg ${version:-unknown})"
  for test_file in "${tests[@]}"; do
    result="$(awk -v t="${test_file}" '($1 == "PASS" || $1 == "FAIL") && $2 == t { print; exit }' "${output}")"
    if [ -z "${result}" ]; then
      result="FAIL ${test_file} (no result)"
    fi
    [[ "${result}" == "PASS ${test_file}" ]] || status=1
    summary+=("${result%% *} ${label} ${result#* }")
  done
  if [ "${container_status}" -ne 0 ]; then
    summary+=("FAIL ${label} container exited ${container_status}")
    status=1
  fi
done

echo
echo "== check-gnupg summary"
printf '%s\n' "${summary[@]}"
exit "${status}"
