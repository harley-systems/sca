#!/bin/bash
# tests/hw/run-all.sh (make check-hw): skips cleanly without a broker or test
# key, stops before any run when HEAD isn't pushed, runs tests/hw/suite in
# order (a pair line as one run), and maps exit codes to PASS, SKIP and FAIL.
# probe.sh's output is always shown, indented under its PASS line.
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
mkdir -p "${repo}/tests/hw"
cp "${root}/tests/hw/run-all.sh" "${repo}/tests/hw/"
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

present_status() {
  printf 'fixture: none attached\nslot %s: test key 38263298, present%s\n' "$1" "${2:-}" > "${stub}/status"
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
