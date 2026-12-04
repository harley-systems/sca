#!/bin/bash
# tests/hw/run-all.sh (make check-hw): skips cleanly without a broker or test
# key, stops before any run when HEAD isn't pushed, runs tests/hw/suite in
# order (a pair line as one run), maps exit codes to PASS, SKIP and FAIL, and
# warns when the broker's test image is stale or can't be checked. probe.sh's
# output is always shown, indented under its PASS line.
#
# the broker client is a stub (YUBIKEY_FIXTURE_CLIENT) that logs its argv and
# answers from files in ${STUB_DIR}: status (its output), status_exit, and for
# each first test of a run, code/<name> and out/<name>. the runner works on a
# throwaway repo whose origin is a local bare repo.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

root="$(cd "$(dirname "$0")/.." && pwd)"
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
unset HW_SLOT YUBIKEY_FIXTURE_SOCK

# --- the suite names every hardware test, and only tests that exist
listed="$(sed 's/#.*//' "${root}/tests/hw/suite" | tr -s ' \t' '\n' | sed '/^$/d' | sort)"
present="$(for f in "${root}"/tests/hw/*.sh; do
  f="$(basename "${f}")"
  [ "${f}" = lib.sh ] || [ "${f}" = run-all.sh ] || echo "${f}"
done | sort)"
assert_eq "${present}" "$(sort -u <<<"${listed}")" "tests/hw/suite lists exactly the tests in tests/hw"
assert_eq "$(sort -u <<<"${listed}")" "${listed}" "tests/hw/suite names each test once"

# --- image_paths in run-all.sh lists the Dockerfile and every COPY source
paths="$(sed -n 's/^image_paths=(\(.*\))$/\1/p' "${root}/tests/hw/run-all.sh" | tr ' ' '\n' | sort)"
copied="$({
  echo tools/yubikey-touch/broker/Dockerfile
  awk '$1 == "COPY" { for (i = 2; i < NF; i++) print "tools/yubikey-touch/" $i }' \
    "${root}/tools/yubikey-touch/broker/Dockerfile"
} | sort -u)"
assert_eq "${copied}" "${paths}" "image_paths is the Dockerfile and its COPY sources"
for f in ${paths}; do
  [ -e "${root}/${f}" ] || fail "image_paths names ${f}, which doesn't exist"
done

# --- no broker at all, with the real client: skip, exit 0
out="$(YUBIKEY_FIXTURE_SOCK="${HOME}/missing.sock" make -s -C "${root}" check-hw 2>&1)"
assert_eq 0 $? "make check-hw without a broker exits 0"
assert_eq "SKIP: no fixture broker (or test key) available" "$(head -n 1 <<<"${out}")" "skip line"

# --- the stub client
stub="${HOME}/stub"
mkdir -p "${stub}/code" "${stub}/out"
# an exported function, not a file: /tmp may be mounted noexec
# shellcheck disable=SC2317 # called by run-all.sh
fixture_stub() {
  echo "$*" >> "${STUB_DIR}/log"
  if [ "$1" = status ]; then
    cat "${STUB_DIR}/status"
    return "$(cat "${STUB_DIR}/status_exit")"
  fi
  local name
  name="$(basename "$2")"
  [ ! -f "${STUB_DIR}/out/${name}" ] || cat "${STUB_DIR}/out/${name}"
  return "$(cat "${STUB_DIR}/code/${name}" 2>/dev/null || echo 0)"
}
export -f fixture_stub
export STUB_DIR="${stub}" YUBIKEY_FIXTURE_CLIENT=fixture_stub

# --- a throwaway repo with the runner and a small suite, pushed to origin
repo="${HOME}/repo"
mkdir -p "${repo}/tests/hw" "${repo}/tools/yubikey-touch/broker"
cp "${root}/tests/hw/run-all.sh" "${repo}/tests/hw/"
echo "FROM debian:stable-slim" > "${repo}/tools/yubikey-touch/broker/Dockerfile"
cat > "${repo}/tests/hw/suite" <<'SUITE'
# a comment

probe.sh   # reports
one.sh
two.sh   # a comment after a test
before.sh after.sh
three.sh
four.sh
SUITE
git init -q --bare "${HOME}/origin.git"
git -C "${repo}" init -q
git -C "${repo}" add .
git -C "${repo}" commit -q -m one
git -C "${repo}" remote add origin "${HOME}/origin.git"
git -C "${repo}" push -q origin HEAD:refs/heads/main 2>/dev/null
git -C "${repo}" fetch -q origin
sha="$(git -C "${repo}" rev-parse HEAD)"
printf '== versions\nykman 5.6.1\n== counters\npiv_pin_tries=3\n' > "${stub}/out/probe.sh"

# run_all [ENV=VALUE...] - run the runner in the throwaway repo; sets status,
# out and calls (the stub's log)
run_all() {
  rm -f "${stub}/log"
  out="$(env "$@" bash "${repo}/tests/hw/run-all.sh" 2>&1)"
  status=$?
  calls="$(cat "${stub}/log" 2>/dev/null)"
}

# present_status SLOT [BUSY] - the slot's key is present; the image line is
# ${image}, after "image: sca-yubikey-fixture, " (none when it is empty)
image="built from ${sha}"
present_status() {
  {
    [ -z "${image}" ] || echo "image: sca-yubikey-fixture, ${image}"
    printf 'fixture: none attached\nslot %s: test key 38263298, present%s\n' "$1" "${2:-}"
  } > "${stub}/status"
  echo 0 > "${stub}/status_exit"
}

# --- the broker refuses status: skip, with its reason
echo "yubikey-fixture: cannot reach the broker at /x: No such file or directory" > "${stub}/status"
echo 125 > "${stub}/status_exit"
run_all
assert_eq 0 "${status}" "unreachable broker exits 0"
assert_eq "SKIP: no fixture broker (or test key) available
yubikey-fixture: cannot reach the broker at /x: No such file or directory" "${out}" "unreachable broker output"
assert_eq "status" "${calls}" "no run without a broker"

# --- the slot's key is not present, or the slot is missing: skip
printf 'fixture: none attached\nslot 4: test key 38263298, not present\n' > "${stub}/status"
echo 0 > "${stub}/status_exit"
run_all
assert_eq 0 "${status}" "key not present exits 0"
assert_eq "SKIP: no fixture broker (or test key) available
slot 4: test key not present" "${out}" "key not present output"
assert_eq "status" "${calls}" "no run without the key"
present_status 5
run_all
assert_eq 0 "${status}" "no line for the slot exits 0"
assert_eq "status" "${calls}" "no run without the slot"

# --- every test passes, on a busy slot too
present_status 4 ", busy"
run_all
assert_eq 0 "${status}" "all passing exits 0"
assert_eq "status
run tests/hw/probe.sh ${sha} 4
run tests/hw/one.sh ${sha} 4
run tests/hw/two.sh ${sha} 4
run tests/hw/before.sh ${sha} 4 tests/hw/after.sh
run tests/hw/three.sh ${sha} 4
run tests/hw/four.sh ${sha} 4" "${calls}" "runs in suite order, a pair as one run, with the full sha"
assert_eq 40 "${#sha}" "the sha is the full one"
assert_eq "PASS  probe.sh
    == versions
    ykman 5.6.1
    == counters
    piv_pin_tries=3
PASS  one.sh
PASS  two.sh
PASS  before.sh after.sh
PASS  three.sh
PASS  four.sh

6 passed, 0 skipped, 0 failed" "${out}" "all passing output: the probe's output, indented, and no other"

# --- PASS, SKIP, FAIL and refused
printf 'checking\nSKIP: no ssh-keygen in the image\n' > "${stub}/out/two.sh"
echo 77 > "${stub}/code/two.sh"
printf 'step one\nFAIL: the CHUID changed\n' > "${stub}/out/before.sh"
echo 1 > "${stub}/code/before.sh"
echo "yubikey-fixture: slot 4 is busy" > "${stub}/out/three.sh"
echo 125 > "${stub}/code/three.sh"
present_status 4
run_all
assert_eq 1 "${status}" "a failure exits 1"
assert_eq "PASS  probe.sh
    == versions
    ykman 5.6.1
    == counters
    piv_pin_tries=3
PASS  one.sh
SKIP  two.sh: no ssh-keygen in the image
FAIL  before.sh after.sh (exit 1)
    step one
    FAIL: the CHUID changed
FAIL  three.sh: refused by the broker: slot 4 is busy
    yubikey-fixture: slot 4 is busy
PASS  four.sh

3 passed, 1 skipped, 2 failed" "${out}" "mixed output"
assert_eq 7 "$(wc -l <<<"${calls}")" "keeps going after a failure"

# --- a skip alone doesn't fail the run
rm -f "${stub}/code/before.sh" "${stub}/code/three.sh"
run_all
assert_eq 0 "${status}" "skips alone exit 0"
assert_eq "5 passed, 1 skipped, 0 failed" "$(tail -n 1 <<<"${out}")" "skip summary"

# --- a refused run alone fails it
echo 125 > "${stub}/code/one.sh"
run_all
assert_eq 1 "${status}" "a refused run exits 1"

# --- HW_SLOT picks the slot for status and the runs
rm -f "${stub}/code/"*
present_status 7
run_all HW_SLOT=7
assert_eq 0 "${status}" "HW_SLOT=7 exits 0"
assert_eq "run tests/hw/probe.sh ${sha} 7" "$(sed -n 2p <<<"${calls}")" "HW_SLOT=7 in the runs"
run_all HW_SLOT=4
assert_eq "status" "${calls}" "HW_SLOT=4 skips when only slot 7 is present"

# --- a suite whose last line has no newline still runs that line
cp "${repo}/tests/hw/suite" "${stub}/suite"
printf 'one.sh\nfour.sh' > "${repo}/tests/hw/suite"
present_status 4
run_all
assert_eq 0 "${status}" "suite without a final newline exits 0"
assert_eq "status
run tests/hw/one.sh ${sha} 4
run tests/hw/four.sh ${sha} 4" "${calls}" "the last line without a newline runs"
cp "${stub}/suite" "${repo}/tests/hw/suite"

# --- the test image. "old" built the current image; "new" changes the
# Dockerfile, so an image built from old is stale; "later" changes nothing in
# the image, so one built from new is still current
old="${sha}"
echo "RUN true" >> "${repo}/tools/yubikey-touch/broker/Dockerfile"
git -C "${repo}" commit -q -am new
new="$(git -C "${repo}" rev-parse HEAD)"
git -C "${repo}" commit -q --allow-empty -m later
git -C "${repo}" push -q origin HEAD:refs/heads/main 2>/dev/null
git -C "${repo}" fetch -q origin
sha="$(git -C "${repo}" rev-parse HEAD)"
all_calls="status
run tests/hw/probe.sh ${sha} 4
run tests/hw/one.sh ${sha} 4
run tests/hw/two.sh ${sha} 4
run tests/hw/before.sh ${sha} 4 tests/hw/after.sh
run tests/hw/three.sh ${sha} 4
run tests/hw/four.sh ${sha} 4"
all_passed="PASS  probe.sh
    == versions
    ykman 5.6.1
    == counters
    piv_pin_tries=3
PASS  one.sh
PASS  two.sh
PASS  before.sh after.sh
PASS  three.sh
PASS  four.sh

6 passed, 0 skipped, 0 failed"

# current: built from a commit that has the last image change, but not HEAD
image="built from ${new}"
present_status 4
run_all
assert_eq 0 "${status}" "current image exits 0"
assert_eq "${all_passed}" "${out}" "current image: output unchanged"

# stale: warned before the first run and after the summary, still runs
stale="STALE image built from ${old:0:7}; ${new:0:7} changed the image since: the owner must rerun tools/yubikey-touch/broker/install.sh"
image="built from ${old}"
present_status 4
run_all
assert_eq 0 "${status}" "stale image with passing tests exits 0"
assert_eq "${stale}
${all_passed}
${stale}" "${out}" "stale image output"
assert_eq "${all_calls}" "${calls}" "stale image still runs the suite"
echo 1 > "${stub}/code/one.sh"
run_all
assert_eq 1 "${status}" "stale image with a failure exits 1"
assert_eq "${stale}" "$(tail -n 1 <<<"${out}")" "stale warning after a failing summary"
rm -f "${stub}/code/one.sh"

# can't tell: the reason, before the runs and after the summary
cannot="IMAGE?  cannot tell whether the test image is current:"
missing="0123456789abcdef0123456789abcdef01234567"
check_cannot() {   # check_cannot IMAGE REASON
  image="$1"
  present_status 4
  run_all
  assert_eq 0 "${status}" "can't tell ($2) exits 0"
  assert_eq "${cannot} $2
${all_passed}
${cannot} $2" "${out}" "can't tell ($2) output"
  assert_eq "${all_calls}" "${calls}" "can't tell ($2) still runs the suite"
}
check_cannot "built from ${new} (with uncommitted changes)" "image built from ${new:0:7} with uncommitted changes"
check_cannot "commit unknown (unlabelled: rerun broker/install.sh)" "commit unknown"
check_cannot "not built (run broker/install.sh)" "image not built"
check_cannot "built from ${missing}" "image built from 0123456 is not in this clone"
check_cannot "cannot tell (docker: not found)" "cannot tell (docker: not found)"
check_cannot "" "the broker doesn't report its image"

# HW_REQUIRE_CURRENT_IMAGE=1: anything but current stops before any run
image="built from ${old}"
present_status 4
run_all HW_REQUIRE_CURRENT_IMAGE=1
assert_eq 1 "${status}" "HW_REQUIRE_CURRENT_IMAGE=1 with a stale image exits 1"
assert_eq "${stale}" "${out}" "HW_REQUIRE_CURRENT_IMAGE=1 with a stale image output"
assert_eq "status" "${calls}" "HW_REQUIRE_CURRENT_IMAGE=1: no run with a stale image"
image="commit unknown (unlabelled: rerun broker/install.sh)"
present_status 4
run_all HW_REQUIRE_CURRENT_IMAGE=1
assert_eq 1 "${status}" "HW_REQUIRE_CURRENT_IMAGE=1 when it can't tell exits 1"
assert_eq "${cannot} commit unknown" "${out}" "HW_REQUIRE_CURRENT_IMAGE=1 when it can't tell output"
assert_eq "status" "${calls}" "HW_REQUIRE_CURRENT_IMAGE=1: no run when it can't tell"
image="built from ${new}"
present_status 4
run_all HW_REQUIRE_CURRENT_IMAGE=1
assert_eq 0 "${status}" "HW_REQUIRE_CURRENT_IMAGE=1 with a current image exits 0"
assert_eq "${all_passed}" "${out}" "HW_REQUIRE_CURRENT_IMAGE=1 with a current image runs the suite"
# the skips still come first
present_status 5
run_all HW_REQUIRE_CURRENT_IMAGE=1
assert_eq 0 "${status}" "HW_REQUIRE_CURRENT_IMAGE=1 without the key still skips"

# a branch that changes the image makes an image built from main stale
image="built from ${sha}"
echo "RUN false" >> "${repo}/tools/yubikey-touch/broker/Dockerfile"
git -C "${repo}" commit -q -am branch
git -C "${repo}" push -q origin HEAD:refs/heads/branch 2>/dev/null
git -C "${repo}" fetch -q origin
branch="$(git -C "${repo}" rev-parse HEAD)"
present_status 4
run_all
assert_eq "STALE image built from ${sha:0:7}; ${branch:0:7} changed the image since: the owner must rerun tools/yubikey-touch/broker/install.sh" \
  "$(head -n 1 <<<"${out}")" "an image change on HEAD's branch makes the image stale"
image="built from ${branch}"

# --- HEAD on no remote branch: push first, exit 2, no runs
present_status 4
git -C "${repo}" commit -q --allow-empty -m two
run_all
assert_eq 2 "${status}" "unpushed HEAD exits 2"
short="$(git -C "${repo}" rev-parse --short=7 HEAD)"
assert_eq "HEAD ${short} is not on any remote branch: push it first (the broker only runs pushed commits)" \
  "${out}" "unpushed HEAD message"
assert_eq "status" "${calls}" "no run with an unpushed HEAD"

# --- without a broker, an unpushed HEAD still skips (the real client)
run_all YUBIKEY_FIXTURE_CLIENT="${root}/tools/yubikey-touch/yubikey-fixture" \
  YUBIKEY_FIXTURE_SOCK="${HOME}/missing.sock"
assert_eq 0 "${status}" "no broker and unpushed HEAD exits 0"
assert_eq "SKIP: no fixture broker (or test key) available" "$(head -n 1 <<<"${out}")" \
  "no broker and unpushed HEAD skips"

test_done
