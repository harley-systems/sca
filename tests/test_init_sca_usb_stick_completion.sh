#!/bin/bash
# init sca_usb_stick: the stick ships the sca that runs the build, byte for
# byte, never ~/bin/sca, which may be an older install (#393). its bash
# completion is generated from that sca, and /opt/sca/build-info records which
# sca it is. the build fails when the copy differs from the running sca, when
# the sca shipped cannot run 'appliance verify', or when the completion cannot
# be generated, instead of a bare 'cp:' line followed by exit 0.
#
# add_sca is called directly with sudo stubbed to run the command as the user,
# so nothing needs root. the build host, tools and download checks are stubbed,
# so the test runs on any host and offline.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

live_filesystem="$HOME/live_filesystem/"
stick_sca="${live_filesystem}opt/sca/bin/sca"
stick_completion="${live_filesystem}etc/bash_completion.d/sca"
build_info="${live_filesystem}opt/sca/build-info"
download_log="$HOME/download.log"
stale_sca="$HOME/bin/sca"

# run add_sca from the built sca, with sudo running its command as the user.
# verbosity is detailed, so any log output leaking into the generated
# completion would show. the arguments are commands run before add_sca, to
# stub more of it
# shellcheck disable=SC2317 # the stubs are called by sca
add_sca_to_live_filesystem() {
  (
    # shellcheck source=/dev/null
    . "${SCA}"
    export verbosity=vv
    export log_file="$HOME/.sca/log"
    sudo() { "$@"; }
    local stub
    for stub in "$@"; do eval "${stub}"; done
    add_sca "${live_filesystem}" "${live_filesystem}opt/sca/" false test/ false false
  )
}

# run init sca_usb_stick from the built sca with the host checks and the
# download stubbed out. the download is logged, so the test can tell whether
# the build got that far. the arguments are commands run before the build
# shellcheck disable=SC2317 # the stubs are called by sca
init_sca_usb_stick() {
  (
    # shellcheck source=/dev/null
    . "${SCA}"
    check_build_host_ubuntu_version() { :; }
    check_iso_image_tools() { :; }
    download_ubuntu_image() { echo "download" >> "${download_log}"; return 1; }
    sudo() { return 1; }
    local stub
    for stub in "$@"; do eval "${stub}"; done
    sca init sca_usb_stick
  )
}

# build_info_value KEY - the value of KEY in the stick's build-info
build_info_value() {
  grep "^$1=" "${build_info}" | cut -d = -f 2-
}

sca config create all >/dev/null 2>&1 || fail "config create all"

# an old sca in ~/bin, from before 'appliance' existed, as on the host that
# built the stale appliance image of #393
mkdir -p "$HOME/bin"
cat > "${stale_sca}" <<'EOF'
#!/bin/bash
echo "invalid value '$1' for first argument - the command. supported commands are 'create' 'init' 'completion'" >&2
exit 1
EOF
chmod 755 "${stale_sca}"
# and a stale completion next to it, as 'sca install' leaves
echo "# stale completion" > "$HOME/bin/sca_completion"

expected_completion="$(bash "${SCA}" completion bash)"
[ -n "${expected_completion}" ] || fail "bash \${SCA} completion bash printed nothing"
sca_sha256="$(sha256sum "${SCA}" | cut -d ' ' -f 1)"
sca_version="$(grep -m 1 '^sca_version=' "${SCA}" | cut -d '"' -f 2)"
sca_commit="$(grep -m 1 '^sca_commit=' "${SCA}" | cut -d '"' -f 2)"
sca_commit_date="$(grep -m 1 '^sca_commit_date=' "${SCA}" | cut -d '"' -f 2)"
{ [ -n "${sca_commit}" ] && [[ "${sca_commit}" != *@@@* ]]; } || fail "\${SCA} has no commit stamped: '${sca_commit}'"

# the running sca is shipped, not ~/bin/sca
rm -rf "${live_filesystem}"
output="$(add_sca_to_live_filesystem 2>&1)" || fail "add_sca failed: ${output}"
assert_file_exists "${stick_sca}" "no sca on the stick"
cmp -s "${SCA}" "${stick_sca}" || fail "the stick's sca is not the running sca \${SCA}"
assert_eq "${expected_completion}" "$(cat "${stick_completion}")" \
  "the stick's completion is not \${SCA} completion bash"
bash "${stick_sca}" appliance verify --help >/dev/null 2>&1 || \
  fail "the stick's sca cannot run appliance verify"
# and recorded in build-info
assert_file_exists "${build_info}" "no build-info on the stick"
assert_eq "${sca_sha256}" "$(build_info_value sca_sha256)" "build-info: sca_sha256"
assert_eq "${sca_version}" "$(build_info_value sca_version)" "build-info: sca_version"
assert_eq "${sca_commit}" "$(build_info_value sca_commit)" "build-info: sca_commit"
assert_eq "${sca_commit_date}" "$(build_info_value sca_commit_date)" "build-info: sca_commit_date"
[[ "$(build_info_value image_built)" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || \
  fail "build-info: image_built is not a UTC time: $(build_info_value image_built)"
# and shown by appliance info, run from the stick's copy on the stick's tree
output="$(SCA_APPLIANCE_ROOT="${live_filesystem%/}" bash "${stick_sca}" appliance info 2>&1)" || \
  fail "appliance info on the stick failed: ${output}"
[[ "${output}" == *"image     sca ${sca_version}, commit ${sca_commit} (${sca_commit_date}), built $(build_info_value image_built)"* ]] || \
  fail "appliance info does not show the build-info: ${output}"

# with no ~/bin/sca at all, the stick is built just the same
rm -f "${stale_sca}"
rm -rf "${live_filesystem}"
output="$(add_sca_to_live_filesystem 2>&1)" || fail "add_sca failed with no ~/bin/sca: ${output}"
cmp -s "${SCA}" "${stick_sca}" || fail "no ~/bin/sca: the stick's sca is not \${SCA}"

rm -f "${download_log}"
init_sca_usb_stick >/dev/null 2>&1
assert_file_exists "${download_log}" "init sca_usb_stick stopped before downloading with no ~/bin/sca"

# a copy that is not the running sca fails the build
rm -rf "${live_filesystem}"
# shellcheck disable=SC2016 # expanded by the eval in add_sca_to_live_filesystem
output="$(add_sca_to_live_filesystem \
  'sudo() { "$@"; [ "$1" = cp ] && [ "${!#}" = "${live_filesystem}opt/sca/bin/sca" ] && echo "# changed" >> "${!#}"; return 0; }' \
  2>&1)" && fail "a copy different from the running sca did not fail add_sca"
[[ "${output}" == *"is not the running sca"* ]] || \
  fail "the error does not say the copy differs: ${output}"

# a running sca that cannot run 'appliance verify' fails the build
rm -rf "${live_filesystem}"
cp "${SCA}" "$HOME/old_sca"
sed -i 's/|security_key|appliance|/|security_key|/' "$HOME/old_sca"
bash "$HOME/old_sca" appliance verify --help >/dev/null 2>&1 && \
  fail "could not make an sca without appliance for the test"
# shellcheck disable=SC2016 # expanded by the eval in add_sca_to_live_filesystem
output="$(add_sca_to_live_filesystem 'get_sca_script_file() { echo "$HOME/old_sca"; }' 2>&1)" && \
  fail "an sca without appliance verify did not fail add_sca"
[[ "${output}" == *"cannot run 'sca appliance verify'"* ]] || \
  fail "the error does not name appliance verify: ${output}"
[ -e "${build_info}" ] && fail "build-info written for an sca that failed the smoke check"

# a completion that cannot be generated fails the build
rm -rf "${live_filesystem}"
# shellcheck disable=SC2016 # expanded by the eval in add_sca_to_live_filesystem
output="$(add_sca_to_live_filesystem \
  'bash() { [ "$2" = completion ] && return 1; command bash "$@"; }' 2>&1)" && \
  fail "a failed completion generation did not fail add_sca"
[[ "${output}" == *"could not generate the sca completion"* ]] || \
  fail "the error does not name the completion step: ${output}"

# a running sca that is not a readable file (e.g. bash <(curl ...)) fails the
# build before anything is downloaded
rm -f "${download_log}"
output="$(init_sca_usb_stick 'get_sca_script_file() { echo /proc/self/fd/63; }' 2>&1)" && \
  fail "an unreadable running sca did not fail init sca_usb_stick"
[[ "${output}" == *"is not a readable file"* ]] || \
  fail "the init error does not say the running sca is not a file: ${output}"
[[ "${output}" == *"make deploy"* && "${output}" == *"build/sca.sh"* ]] || \
  fail "the init error does not say which sca to run: ${output}"
[ -e "${download_log}" ] && fail "init sca_usb_stick downloaded with an unreadable running sca"

test_done
