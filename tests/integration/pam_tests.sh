#!/bin/bash
################################################################################
# runs inside the container of tests/integration/pam.sh ('make check-pam'):
#   bash /src/tests/integration/pam_tests.sh CHECK...
#
# runs each CHECK, a check_<CHECK> function below ('-' as '_'), in order, as
# root, and prints exactly one line per check: 'PASS <check>' or
# 'FAIL <check> [(why)]', the failing check's output and /etc/pam.d/sudo
# following it, indented. a check that the later ones depend on (setup,
# baseline, an enable that fails) stops the run when it fails: pam.sh then
# reports the rest as having no result. exits non-zero if anything failed.
#
# sca runs as the user sca, the way users run it: it calls 'sudo cp' itself to
# change /etc/pam.d/sudo, which sudoers lets sca do without a password. every
# other sudo of sca asks PAM for the password, which the probes give on stdin.
# no YubiKey is attached, so pam_u2f finds no device and sudo must fall
# through to the password. pam_u2f with a key, and its touch, are not tested.

# shellcheck disable=SC2317 # the check_* functions are called by name

src=/src
user=sca
home="/home/${user}"
pam_file=/etc/pam.d/sudo
# dummy passwords of a throwaway container, only ever given on stdin
password='check-pam-dummy-1'
wrong_password='check-pam-wrong-2'
marker='# added by sca security_key fido2_login enable sudo'
pam_line='auth       sufficient   pam_u2f.so cue'
# what enable inserts pam_u2f before, as in security_key_fido2_login_enable
auth_rule='^[[:space:]]*(-?auth[[:space:]]|@include[[:space:]]+common-auth([[:space:]]|$))'

cd "${src}" || exit 1

as_user() {
  runuser -u "${user}" -- env HOME="${home}" "$@"
}

sca() {
  as_user bash "${src}/build/sca.sh" "$@"
}

# bad MESSAGE - fails the current check; its first MESSAGE is the reason
# on the FAIL line
bad() {
  echo "$*"
  [ "${check_status}" -ne 0 ] || check_reason="$*"
  check_status=1
}

# sudo_probe PASSWORD - sudo true as sca, with PASSWORD on stdin and nothing
# cached. faillock, where the image has it, would lock sca out after the
# wrong-password probes.
sudo_probe() {
  if command -v faillock > /dev/null; then
    faillock --user "${user}" --reset > /dev/null 2>&1
  fi
  as_user sudo -k
  printf '%s\n' "$1" | as_user sudo -S true
}

# sudo_works - the right password lets sca sudo, a wrong one doesn't
sudo_works() {
  sudo_probe "${password}" || bad "sudo with the right password failed"
  if sudo_probe "${wrong_password}"; then
    bad "sudo with a wrong password succeeded"
  fi
}

# file_mode FILE - owner, group and mode
file_mode() {
  stat -c '%U %G %a' "$1"
}

# pam_dir - the folder that holds pam_unix.so, where libpam looks for a module
# named without a path
pam_dir() {
  local dir file
  for dir in /lib /usr/lib /lib64 /usr/lib64; do
    for file in "${dir}/security/pam_unix.so" "${dir}"/*/security/pam_unix.so; do
      if [ -f "${file}" ]; then
        printf '%s\n' "${file%/*}"
        return 0
      fi
    done
  done
}

# install the packages, create sca with a password, sudo rights and a
# pam_u2f mapping line, build sca, and keep a copy of /etc/pam.d/sudo
check_setup() {
  local log
  log="$(mktemp)"
  if command -v apt-get > /dev/null; then
    export DEBIAN_FRONTEND=noninteractive
    if ! { apt-get update -qq \
        && apt-get install -y -qq --no-install-recommends sudo libpam-u2f make git diffutils; } \
        > "${log}" 2>&1; then
      cat "${log}"
      bad "apt-get install failed: an image or mirror problem, not fido2_login"
      return 2
    fi
  elif command -v dnf > /dev/null; then
    if ! dnf install -y -q sudo pam-u2f make git diffutils util-linux shadow-utils \
        > "${log}" 2>&1; then
      cat "${log}"
      bad "dnf install failed: an image or mirror problem, not fido2_login"
      return 2
    fi
  else
    bad "neither apt-get nor dnf is in the image"
    return 2
  fi
  echo "sudo: $(sudo -V 2>/dev/null | head -n1)" >&3
  [ -f "${pam_file}" ] || { bad "${pam_file} is missing after installing sudo"; return 2; }

  { id "${user}" > /dev/null 2>&1 || useradd -m -s /bin/bash "${user}"; } \
    || { bad "useradd ${user} failed"; return 2; }
  printf '%s:%s\n' "${user}" "${password}" | chpasswd \
    || { bad "chpasswd failed"; return 2; }
  # a password for everything but cp, which sca runs with sudo itself without
  # a terminal; and no cached sudo, so that one probe can't hide the next
  printf '%s\n' \
    "${user} ALL=(ALL) ALL" \
    "${user} ALL=(root) NOPASSWD: /usr/bin/cp, /bin/cp" \
    "Defaults:${user} timestamp_timeout=0" > /etc/sudoers.d/sca
  chmod 0440 /etc/sudoers.d/sca
  visudo -cf /etc/sudoers.d/sca || { bad "visudo rejects /etc/sudoers.d/sca"; return 2; }

  chown -R "${user}:${user}" "${src}" || { bad "chown ${src} failed"; return 2; }
  if ! as_user make -s sca > "${log}" 2>&1; then
    cat "${log}"
    bad "make failed"
    return 2
  fi

  # a line in pamu2fcfg's format: enable refuses without one. no key matches
  # it, and none is attached.
  as_user mkdir -p -m 0700 "${home}/.config/Yubico" \
    || { bad "can't create ${home}/.config/Yubico"; return 2; }
  local keys="${home}/.config/Yubico/u2f_keys"
  { printf '%s\n' "${user}:khCheckPamAbCdEfGhIjKlMnOp+/w==,pubCheckPamXyZ0123456789+/==,es256,+presence" > "${keys}" \
    && chown "${user}:${user}" "${keys}" && chmod 0600 "${keys}"; } \
    || { bad "can't write ${keys}"; return 2; }

  orig="$(mktemp)"
  cp -p "${pam_file}" "${orig}" || { bad "can't copy ${pam_file}"; return 2; }
  orig_mode="$(file_mode "${pam_file}")"
  rm -f "${log}"
}

# the image's PAM stack works before sca changes anything
check_baseline() {
  sudo_works
  [ "${check_status}" -eq 0 ] || return 2
}

check_status_before() {
  local output
  output="$(sca security_key fido2_login status 2>&1)" || bad "status failed"
  echo "${output}"
  [[ "${output}" == *"sudo: does not use pam_u2f"* ]] || bad "status: not 'sudo: does not use pam_u2f'"
  [[ "${output}" == *"pam_u2f.so: /"* ]] || bad "status: no 'pam_u2f.so: <path>'"
}

check_enable() {
  local output
  if ! output="$(sca security_key fido2_login enable sudo -f 2>&1)"; then
    echo "${output}"
    bad "enable sudo -f failed"
    return 2
  fi
  echo "${output}"
  cp -p "${pam_file}" "${enabled:=$(mktemp)}"
  assert_count "${marker}" 1
  assert_count "${pam_line}" 1
  # the first auth rule is sca's line, right after the marker, and the next
  # line is the auth rule that was first before
  local marker_at line_at first_rule next_rule
  marker_at="$(grep -nxF -- "${marker}" "${pam_file}" | head -n1 | cut -d: -f1)"
  line_at="$(grep -nxF -- "${pam_line}" "${pam_file}" | head -n1 | cut -d: -f1)"
  first_rule="$(grep -nE "${auth_rule}" "${pam_file}" | head -n1 | cut -d: -f1)"
  next_rule="$(grep -nE "${auth_rule}" "${pam_file}" | sed -n 2p | cut -d: -f1)"
  [[ -n "${marker_at}" && "${line_at}" == "$((marker_at + 1))" ]] \
    || bad "the marker (line ${marker_at:-none}) is not right before the pam_u2f line (line ${line_at:-none})"
  [[ -n "${line_at}" && "${first_rule}" == "${line_at}" ]] \
    || bad "the first auth rule is line ${first_rule:-none}, not the pam_u2f line"
  [[ -n "${line_at}" && "${next_rule}" == "$((line_at + 1))" ]] \
    || bad "the pam_u2f line is not right before the first auth rule (line ${next_rule:-none})"
  local backups=("${pam_file}".sca-backup-*)
  if [ "${#backups[@]}" -ne 1 ] || [ ! -f "${backups[0]}" ]; then
    bad "not one backup: ${backups[*]}"
  else
    cmp "${orig}" "${backups[0]}" || bad "the backup ${backups[0]} is not the original"
  fi
  assert_mode
}

# assert_count LINE N - LINE is in /etc/pam.d/sudo N times
assert_count() {
  local count
  count="$(grep -cxF -- "$1" "${pam_file}")"
  [ "${count}" -eq "$2" ] || bad "'$1' is in ${pam_file} ${count} times, not $2"
}

# assert_mode - /etc/pam.d/sudo kept its owner, group and mode
assert_mode() {
  local mode
  mode="$(file_mode "${pam_file}")"
  [ "${mode}" = "${orig_mode}" ] || bad "${pam_file} is '${mode}', was '${orig_mode}'"
}

# the module named in the line sca wrote is in the folder libpam looks in,
# and is the file status reports: a missing module under 'sufficient' is
# skipped, so the sudo checks can't catch a wrong name or path
check_module_path() {
  local module dir status_module output
  module="$(awk -v m="${marker}" 'prev == m { print $3; exit } { prev = $0 }' "${pam_file}")"
  dir="$(pam_dir)"
  echo "module: ${module:-none}, pam_unix.so in: ${dir:-none}"
  [ -n "${dir}" ] || { bad "no pam_unix.so found"; return 1; }
  [ -n "${module}" ] || { bad "no line after the marker"; return 1; }
  [[ "${module}" == /* ]] || module="${dir}/${module}"
  [ -f "${module}" ] || bad "${module} does not exist"
  output="$(sca security_key fido2_login status 2>&1)"
  status_module="$(sed -n 's/^pam_u2f\.so: //p' <<< "${output}")"
  [[ -n "${status_module}" && "$(readlink -f "${status_module}")" == "$(readlink -f "${module}")" ]] \
    || bad "status reports pam_u2f.so at '${status_module}', libpam loads ${module}"
}

check_sudo_after_enable() {
  sudo_works
}

check_enable_again() {
  local output
  output="$(sca security_key fido2_login enable sudo -f 2>&1)" || bad "a second enable sudo -f failed"
  echo "${output}"
  [[ "${output}" == *"nothing to do"* ]] || bad "a second enable doesn't say 'nothing to do'"
  cmp "${enabled}" "${pam_file}" || bad "a second enable changed ${pam_file}"
}

check_status_enabled() {
  local output
  output="$(sca security_key fido2_login status 2>&1)" || bad "status failed"
  echo "${output}"
  [[ "${output}" == *"sudo: uses pam_u2f (sca's line"* ]] || bad "status: not 'sudo: uses pam_u2f (sca's line'"
}

check_disable() {
  local output
  output="$(sca security_key fido2_login disable sudo -f 2>&1)" || bad "disable sudo -f failed"
  echo "${output}"
  cmp "${orig}" "${pam_file}" || bad "${pam_file} is not the original after disable"
  assert_mode
}

check_sudo_after_disable() {
  sudo_works
}

check_status_after() {
  local output
  output="$(sca security_key fido2_login status 2>&1)" || bad "status failed"
  echo "${output}"
  [[ "${output}" == *"sudo: does not use pam_u2f"* ]] || bad "status: not 'sudo: does not use pam_u2f'"
  output="$(sca security_key fido2_login disable sudo -f 2>&1)" || bad "a second disable sudo -f failed"
  echo "${output}"
  [[ "${output}" == *"nothing to do"* ]] || bad "a second disable doesn't say 'nothing to do'"
  cmp "${orig}" "${pam_file}" || bad "a second disable changed ${pam_file}"
}

# the versions go to the container's output, not to a check's log
exec 3>&1

status=0
for check in "$@"; do
  function="check_${check//-/_}"
  if ! declare -F "${function}" > /dev/null; then
    echo "FAIL ${check} (no such check in pam_tests.sh)"
    status=1
    continue
  fi
  log="$(mktemp)"
  check_status=0
  check_reason=''
  "${function}" > "${log}" 2>&1
  code=$?
  [ "${code}" -eq 0 ] || [ "${check_status}" -ne 0 ] || bad "exited ${code}" >> "${log}"
  if [ "${check_status}" -eq 0 ]; then
    echo "PASS ${check}"
  else
    echo "FAIL ${check} (${check_reason})"
    status=1
    sed 's/^/    /' "${log}"
    if [ -f "${pam_file}" ]; then
      echo "    ${pam_file}:"
      sed 's/^/      /' "${pam_file}"
    fi
  fi
  rm -f "${log}"
  if [ "${code}" -eq 2 ]; then
    echo "error: the checks after ${check} depend on it: not run" >&2
    break
  fi
done
exit "${status}"
