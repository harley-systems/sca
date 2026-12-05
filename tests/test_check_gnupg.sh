#!/bin/bash
# tests/integration/gnupg.sh (make check-gnupg): runs one unprivileged
# container per GNUPG_IMAGES image with every tests/test_security_key_openpgp_*.sh,
# removes it, and exits non-zero on a FAIL line, a gpg skip, a missing result
# or a container that exits non-zero.
#
# docker is a stub, an exported function (/tmp may be noexec), that logs its
# argv and answers from files in ${STUB_DIR}: for an image named I (with ':'
# as '_'), out/I is what 'start -a' prints and code/I its exit code.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

root="$(cd "$(dirname "$0")/.." && pwd)"
STUB_DIR="$(mktemp -d "${TMPDIR:-/tmp}/sca-test-docker.XXXXXX")" || exit 2
test_cleanup+=("${STUB_DIR}")
export STUB_DIR
mkdir -p "${STUB_DIR}/out" "${STUB_DIR}/code"

# shellcheck disable=SC2317 # called by gnupg.sh
docker() {
  local name
  echo "$*" >> "${STUB_DIR}/log"
  case "$1" in
    create) echo "cid-${2//:/_}" ;;
    start)
      name="${3#cid-}"
      cat "${STUB_DIR}/out/${name}" 2> /dev/null
      return "$(cat "${STUB_DIR}/code/${name}" 2> /dev/null || echo 0)"
      ;;
  esac
  return 0
}
export -f docker

tests=()
for f in "${root}"/tests/test_security_key_openpgp_*.sh; do
  tests+=("tests/${f##*/tests/}")
done
[ "${#tests[@]}" -gt 0 ] || fail "there are openpgp tests to run"

# stub_image IMAGE VERSION [CODE] - the container of IMAGE reports gnupg
# VERSION and a PASS for every test, and exits CODE (default 0)
stub_image() {
  local name="${1//:/_}"
  {
    echo "gnupg $2"
    printf 'PASS %s\n' "${tests[@]}"
  } > "${STUB_DIR}/out/${name}"
  echo "${3:-0}" > "${STUB_DIR}/code/${name}"
}

run_gnupg() {
  rm -f "${STUB_DIR}/log"
  output="$(GNUPG_IMAGES="$1" bash "${root}/tests/integration/gnupg.sh" 2>&1)"
  status=$?
  log="$(cat "${STUB_DIR}/log" 2> /dev/null)"
}

# --- both images pass
stub_image debian:bookworm 2.2.40
stub_image debian:trixie 2.4.7
run_gnupg "debian:bookworm debian:trixie"
assert_eq 0 "${status}" "both images pass: ${output}"
assert_eq 2 "$(grep -c '^create ' <<< "${log}")" "one container per image: ${log}"
[[ "${log}" != *--privileged* ]] || fail "no privileged container: ${log}"
[[ "${log}" != *" -v "* && "${log}" != *--volume* && "${log}" != *--mount* ]] \
  || fail "no volumes or bind mounts: ${log}"
for image in debian:bookworm debian:trixie; do
  create="$(grep "^create ${image} " <<< "${log}")"
  assert_eq "create ${image} bash /src/tests/integration/gnupg_tests.sh ${tests[*]}" "${create}" \
    "${image} runs every openpgp test"
  grep -q "^cp ${root} cid-${image//:/_}:/src$" <<< "${log}" || fail "the tree is copied into ${image}: ${log}"
  grep -q "^start -a cid-${image//:/_}$" <<< "${log}" || fail "${image} is started: ${log}"
  grep -q "^rm -f cid-${image//:/_}$" <<< "${log}" || fail "${image}'s container is removed: ${log}"
done
[[ "${output}" == *"PASS debian:bookworm (gpg 2.2.40) ${tests[0]}"* ]] \
  || fail "the summary names image, gpg version and test: ${output}"
[[ "${output}" == *"PASS debian:trixie (gpg 2.4.7) ${tests[0]}"* ]] \
  || fail "the summary covers the second image: ${output}"
[[ "${output}" != *FAIL* ]] || fail "no FAIL when all pass: ${output}"

# --- GNUPG_IMAGES picks the images
run_gnupg "debian:bookworm"
assert_eq 0 "${status}" "one image passes: ${output}"
assert_eq "create debian:bookworm" "$(grep '^create ' <<< "${log}" | cut -d' ' -f1,2)" \
  "only the named image runs"

# --- the default is bookworm and trixie
rm -f "${STUB_DIR}/log"
output="$(unset GNUPG_IMAGES; bash "${root}/tests/integration/gnupg.sh" 2>&1)"
assert_eq "create debian:bookworm
create debian:trixie" "$(grep '^create ' "${STUB_DIR}/log" | cut -d' ' -f1,2)" "the default images"
grep -q '^GNUPG_IMAGES ?= debian:bookworm debian:trixie$' "${root}/Makefile" \
  || fail "the Makefile defaults to bookworm and trixie"

# --- a FAIL in the first image: non-zero, the second image still runs
stub_image debian:bookworm 2.2.40 1
sed -i "s|^PASS ${tests[0]}$|FAIL ${tests[0]}|" "${STUB_DIR}/out/debian_bookworm"
run_gnupg "debian:bookworm debian:trixie"
[ "${status}" -ne 0 ] || fail "a FAIL exits non-zero: ${output}"
grep -q '^start -a cid-debian_trixie$' <<< "${log}" || fail "the next image still runs: ${log}"
[[ "${output}" == *"FAIL debian:bookworm (gpg 2.2.40) ${tests[0]}"* ]] \
  || fail "the summary names the failing image and test: ${output}"
[[ "${output}" == *"PASS debian:trixie (gpg 2.4.7) ${tests[0]}"* ]] \
  || fail "the summary still covers the passing image: ${output}"

# --- a gpg skip: non-zero, even if the container exits 0
stub_image debian:bookworm 2.2.40
sed -i "s|^PASS ${tests[0]}$|FAIL ${tests[0]} (gpg skipped)|" "${STUB_DIR}/out/debian_bookworm"
run_gnupg "debian:bookworm"
[ "${status}" -ne 0 ] || fail "a gpg skip exits non-zero: ${output}"
[[ "${output}" == *"FAIL debian:bookworm (gpg 2.2.40) ${tests[0]} (gpg skipped)"* ]] \
  || fail "the summary names the skip: ${output}"

# --- missing result lines: the container prints nothing and exits 0
: > "${STUB_DIR}/out/debian_bookworm"
echo 0 > "${STUB_DIR}/code/debian_bookworm"
run_gnupg "debian:bookworm"
[ "${status}" -ne 0 ] || fail "no results exits non-zero: ${output}"
[[ "${output}" == *"FAIL debian:bookworm (gpg unknown) ${tests[0]} (no result)"* ]] \
  || fail "the summary names the missing result: ${output}"

# --- one result missing
stub_image debian:bookworm 2.2.40
sed -i '$d' "${STUB_DIR}/out/debian_bookworm"
run_gnupg "debian:bookworm"
[ "${status}" -ne 0 ] || fail "a missing result exits non-zero: ${output}"
[[ "${output}" == *"FAIL debian:bookworm (gpg 2.2.40) ${tests[-1]} (no result)"* ]] \
  || fail "the summary names the test without a result: ${output}"

# --- every test passes but the container exits non-zero
stub_image debian:bookworm 2.2.40 3
run_gnupg "debian:bookworm"
[ "${status}" -ne 0 ] || fail "a failed container exits non-zero: ${output}"
[[ "${output}" == *"FAIL debian:bookworm (gpg 2.2.40) container exited 3"* ]] \
  || fail "the summary names the container's exit code: ${output}"

# --- docker create fails: non-zero, nothing started
# shellcheck disable=SC2317
docker() {
  echo "$*" >> "${STUB_DIR}/log"
  [ "$1" != create ]
}
export -f docker
run_gnupg "debian:bookworm"
[ "${status}" -ne 0 ] || fail "a failed docker create exits non-zero: ${output}"
[[ "${log}" != *start* ]] || fail "nothing is started after a failed create: ${log}"

# --- no docker: exit 2 with the message
unset -f docker
tools_bin="$(mktemp -d "${TMPDIR:-/tmp}/sca-test-bin.XXXXXX")" || exit 2
test_cleanup+=("${tools_bin}")
for dir in /usr/local/sbin /usr/local/bin /usr/sbin /usr/bin /sbin /bin; do
  for tool in "${dir}"/*; do
    [ "${tool##*/}" != docker ] || continue
    [ -e "${tools_bin}/${tool##*/}" ] || ln -s "${tool}" "${tools_bin}/${tool##*/}"
  done
done
output="$(PATH="${tools_bin}" bash "${root}/tests/integration/gnupg.sh" 2>&1)"
assert_eq 2 "$?" "no docker exits 2: ${output}"
assert_eq "error: docker is required" "${output}" "no docker names docker"

test_done
