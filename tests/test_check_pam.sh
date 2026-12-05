#!/bin/bash
# tests/integration/pam.sh (make check-pam): runs one unprivileged container
# per PAM_IMAGES image with every check of pam_tests.sh, removes it, and exits
# non-zero on a FAIL line, a missing result or a container that exits
# non-zero. it is not part of 'make check'.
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

# shellcheck disable=SC2317 # called by pam.sh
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

checks=(setup baseline status-before enable module-path sudo-after-enable
  enable-again status-enabled disable sudo-after-disable status-after)
default_images="ubuntu:26.04 debian:trixie fedora:latest"

# every check has its function in the container script
for check in "${checks[@]}"; do
  grep -q "^check_${check//-/_}() {$" "${root}/tests/integration/pam_tests.sh" \
    || fail "pam_tests.sh has no check_${check//-/_}"
done

# stub_image IMAGE [CODE] - the container of IMAGE reports a PASS for every
# check, and exits CODE (default 0)
stub_image() {
  local name="${1//:/_}"
  printf 'PASS %s\n' "${checks[@]}" > "${STUB_DIR}/out/${name}"
  echo "${2:-0}" > "${STUB_DIR}/code/${name}"
}

run_pam() {
  rm -f "${STUB_DIR}/log"
  output="$(PAM_IMAGES="$1" bash "${root}/tests/integration/pam.sh" 2>&1)"
  status=$?
  log="$(cat "${STUB_DIR}/log" 2> /dev/null)"
}

# --- every image passes
for image in ${default_images}; do
  stub_image "${image}"
done
run_pam "${default_images}"
assert_eq 0 "${status}" "every image passes: ${output}"
assert_eq 3 "$(grep -c '^create ' <<< "${log}")" "one container per image: ${log}"
[[ "${log}" != *--privileged* ]] || fail "no privileged container: ${log}"
[[ "${log}" != *" -v "* && "${log}" != *--volume* && "${log}" != *--mount* ]] \
  || fail "no volumes or bind mounts: ${log}"
for image in ${default_images}; do
  create="$(grep "^create ${image} " <<< "${log}")"
  assert_eq "create ${image} bash /src/tests/integration/pam_tests.sh ${checks[*]}" "${create}" \
    "${image} runs every check, in order"
  grep -q "^cp ${root} cid-${image//:/_}:/src$" <<< "${log}" || fail "the tree is copied into ${image}: ${log}"
  grep -q "^start -a cid-${image//:/_}$" <<< "${log}" || fail "${image} is started: ${log}"
  grep -q "^rm -f cid-${image//:/_}$" <<< "${log}" || fail "${image}'s container is removed: ${log}"
  [[ "${output}" == *"PASS ${image} sudo-after-enable"* ]] \
    || fail "the summary names image and check for ${image}: ${output}"
done
[[ "${output}" != *FAIL* ]] || fail "no FAIL when all pass: ${output}"

# --- PAM_IMAGES picks the images
run_pam "debian:trixie"
assert_eq 0 "${status}" "one image passes: ${output}"
assert_eq "create debian:trixie" "$(grep '^create ' <<< "${log}" | cut -d' ' -f1,2)" \
  "only the named image runs"

# --- the default is ubuntu 26.04, debian trixie and the latest fedora
rm -f "${STUB_DIR}/log"
output="$(unset PAM_IMAGES; bash "${root}/tests/integration/pam.sh" 2>&1)"
assert_eq "create ubuntu:26.04
create debian:trixie
create fedora:latest" "$(grep '^create ' "${STUB_DIR}/log" | cut -d' ' -f1,2)" "the default images"
grep -q "^PAM_IMAGES ?= ${default_images}$" "${root}/Makefile" \
  || fail "the Makefile defaults to ${default_images}"
grep -q '^check-pam:$' "${root}/Makefile" || fail "the Makefile has check-pam"
grep -q '^\.PHONY:.* check-pam\( \|$\)' "${root}/Makefile" || fail "check-pam is phony"
check_rule="$(sed -n '/^check:/,/^$/p' "${root}/Makefile")"
[[ "${check_rule}" != *pam* ]] || fail "make check doesn't run check-pam: ${check_rule}"

# --- a FAIL in the first image: non-zero, the next image still runs
stub_image debian:trixie 1
sed -i 's/^PASS sudo-after-enable$/FAIL sudo-after-enable (sudo with the right password failed)/' \
  "${STUB_DIR}/out/debian_trixie"
run_pam "debian:trixie fedora:latest"
[ "${status}" -ne 0 ] || fail "a FAIL exits non-zero: ${output}"
grep -q '^start -a cid-fedora_latest$' <<< "${log}" || fail "the next image still runs: ${log}"
[[ "${output}" == *"FAIL debian:trixie sudo-after-enable (sudo with the right password failed)"* ]] \
  || fail "the summary names the failing image, check and reason: ${output}"
[[ "${output}" == *"PASS fedora:latest sudo-after-enable"* ]] \
  || fail "the summary still covers the passing image: ${output}"

# --- a chain stopped after enable: the rest have no result
{ printf 'PASS %s\n' setup baseline status-before; echo "FAIL enable (enable sudo -f failed)"; } \
  > "${STUB_DIR}/out/debian_trixie"
echo 1 > "${STUB_DIR}/code/debian_trixie"
run_pam "debian:trixie"
[ "${status}" -ne 0 ] || fail "a stopped chain exits non-zero: ${output}"
[[ "${output}" == *"FAIL debian:trixie module-path (no result)"* ]] \
  || fail "the checks after enable have no result: ${output}"
[[ "${output}" == *"FAIL debian:trixie status-after (no result)"* ]] \
  || fail "the last check has no result: ${output}"
[[ "${output}" != *"PASS debian:trixie disable"* ]] || fail "nothing after enable passes: ${output}"

# --- missing result lines: the container prints nothing and exits 0
: > "${STUB_DIR}/out/debian_trixie"
echo 0 > "${STUB_DIR}/code/debian_trixie"
run_pam "debian:trixie"
[ "${status}" -ne 0 ] || fail "no results exits non-zero: ${output}"
[[ "${output}" == *"FAIL debian:trixie setup (no result)"* ]] \
  || fail "the summary names the missing result: ${output}"

# --- every check passes but the container exits non-zero
stub_image debian:trixie 3
run_pam "debian:trixie"
[ "${status}" -ne 0 ] || fail "a failed container exits non-zero: ${output}"
[[ "${output}" == *"FAIL debian:trixie container exited 3"* ]] \
  || fail "the summary names the container's exit code: ${output}"

# --- an empty PAM_IMAGES: exit 2 with the message
run_pam ""
assert_eq 2 "${status}" "an empty PAM_IMAGES exits 2: ${output}"
assert_eq "error: PAM_IMAGES is empty" "${output}" "an empty PAM_IMAGES says so"

# --- docker create fails: non-zero, nothing started
# shellcheck disable=SC2317
docker() {
  echo "$*" >> "${STUB_DIR}/log"
  [ "$1" != create ]
}
export -f docker
run_pam "debian:trixie"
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
output="$(PATH="${tools_bin}" bash "${root}/tests/integration/pam.sh" 2>&1)"
assert_eq 2 "$?" "no docker exits 2: ${output}"
assert_eq "error: docker is required" "${output}" "no docker names docker"

test_done
