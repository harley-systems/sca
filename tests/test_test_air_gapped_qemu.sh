#!/bin/bash
# sca test: the air-gapped vm runs headless with its serial console in a log,
# and a vm that never powers off is stopped after the time limit and reported
# as a FAIL that names that log.
#
# run_offline_tests and print_offline_test_results are called straight from
# the built sca, with sudo and qemu-system-x86_64 shims first on PATH: sudo
# runs its command but fails mount, so there are no guest results;
# qemu-system-x86_64 writes its argv to a file, then exits 0, or hangs when
# QEMU_HANG is set. it hangs with exec, so timeout stops the very process.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

shims="$HOME/shims"
mkdir -p "${shims}"
cat > "${shims}/sudo" <<'EOF'
#!/bin/bash
[ "$1" = mount ] && exit 1
exec "$@"
EOF
cat > "${shims}/qemu-system-x86_64" <<'EOF'
#!/bin/bash
printf '%s\n' "$@" > "$HOME/qemu-argv"
echo $$ > "$HOME/qemu-pid"
[ -n "${QEMU_HANG:-}" ] && exec sleep 600
exit "${QEMU_STATUS:-0}"
EOF
chmod +x "${shims}/sudo" "${shims}/qemu-system-x86_64"
export PATH="${shims}:${PATH}"

test_folder="$HOME/.sca/test/"
results="${test_folder}air-gapped-results.txt"
serial_log="${test_folder}air-gapped-serial.log"
mkdir -p "${test_folder}"

# run_offline TIMEOUT - run_offline_tests then print_offline_test_results;
# sets out (their output) and elapsed (whole seconds)
run_offline() {
  local start=$SECONDS
  rm -f "${results}" "$HOME/qemu-argv"
  out=$(
    # shellcheck source=/dev/null
    . "${SCA}"
    # shellcheck disable=SC2034 # used by run_offline_tests
    log_file="$HOME/sca.log"
    run_offline_tests "${test_folder}" "$HOME/test.iso" "$HOME/disk.img" "${results}" "$1"
    print_offline_test_results "${results}"
  )
  elapsed=$((SECONDS - start))
}

# assert_within LOW HIGH MESSAGE - elapsed is between LOW and HIGH seconds
assert_within() {
  if [ "$elapsed" -lt "$1" ] || [ "$elapsed" -gt "$2" ]; then
    fail "$3: took ${elapsed}s, expected $1-$2s"
  fi
}

assert_contains() {
  [[ "$1" == *"$2"* ]] || fail "$3: '$2' not in '$1'"
}

# --- a vm that powers off: headless, serial console to the log, no FAIL
unset QEMU_HANG QEMU_STATUS
run_offline 5
argv=$(cat "$HOME/qemu-argv" 2>/dev/null)
assert_contains "${argv}" $'-display\nnone' "headless"
assert_contains "${argv}" $'-serial\nfile:'"${serial_log}" "serial console to the log"
assert_file_exists "${serial_log}" "serial log created by the user"
[ -e "${results}" ] && fail "vm that powers off: unexpected results: $(cat "${results}")"

# --- a vm that never powers off is stopped after the limit and fails
export QEMU_HANG=1
run_offline 2
assert_within 2 6 "hanging vm, limit 2"
assert_contains "$(cat "${results}" 2>/dev/null)" \
  "FAIL the air-gapped vm did not power off within 2 seconds. its serial console is in ${serial_log}" \
  "hanging vm: FAIL line in the results"
assert_contains "${out}" "air-gapped-serial.log" "hanging vm: the printed results name the serial log"
kill -0 "$(cat "$HOME/qemu-pid")" 2>/dev/null && fail "hanging vm: qemu shim still running"
unset QEMU_HANG

# --- a qemu that fails is reported with its status
export QEMU_STATUS=3
run_offline 5
assert_contains "$(cat "${results}" 2>/dev/null)" "FAIL qemu exited with status 3" \
  "failing qemu: FAIL line in the results"
unset QEMU_STATUS

# --- the limit: --timeout, else test_timeout, else 1200. checked before
# anything is downloaded or built.
sca config create all >/dev/null 2>&1 || fail "config create all"
# shellcheck disable=SC2317 # the stubs are called by sca
run_sca_test() {
  (
    # shellcheck source=/dev/null
    . "${SCA}"
    check_air_gapped_test_tools() { :; }
    tests_online() { :; }
    download_ubuntu_sha256sums() { :; }
    get_ubuntu_sha256sums_file() { :; }
    get_latest_ubuntu_iso_filename() { echo ubuntu.iso; }
    air_gapped_test() { echo "timeout=$6"; }
    sca test "$@"
  ) 2>&1
}
out=$(sca test --timeout abc 2>&1) && fail "--timeout abc: expected failure"
assert_contains "${out}" "invalid value 'abc' for --timeout" "--timeout abc"
out=$(test_timeout=abc sca test -s 2>&1) && fail "test_timeout=abc: expected failure"
assert_contains "${out}" "invalid value 'abc' for test_timeout" "test_timeout=abc"
[ -e "$HOME/.sca/downloads" ] && fail "invalid limit: something was downloaded"
unset test_timeout
assert_contains "$(run_sca_test)" "timeout=1200" "default limit"
assert_contains "$(test_timeout=2 run_sca_test)" "timeout=2" "test_timeout"
assert_contains "$(test_timeout=2 run_sca_test --timeout 7)" "timeout=7" "--timeout beats test_timeout"
assert_contains "$(run_sca_test -t 0)" "timeout=0" "-t 0"

test_done
