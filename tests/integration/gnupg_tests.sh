#!/bin/bash
################################################################################
# runs inside the container of tests/integration/gnupg.sh ('make check-gnupg'):
#   bash /src/tests/integration/gnupg_tests.sh TEST...
#
# installs gnupg, make and git (needs the network for apt), builds sca and runs
# each TEST (a path relative to /src) as an unprivileged user, the way users
# run sca: several tests check mode-600 files and refusals that root bypasses.
#
# prints 'gnupg <version>', then exactly one line per test: 'PASS <test>',
# 'FAIL <test>', or 'FAIL <test> (gpg skipped)' when the test skipped because
# gpg is missing. a failed test's own output follows its FAIL line, indented.
# exits non-zero if anything failed.

src=/src
user=sca

cd "${src}" || exit 1

export DEBIAN_FRONTEND=noninteractive
apt_log="$(mktemp)"
if ! { apt-get update -qq && apt-get install -y -qq --no-install-recommends gnupg make git; } > "${apt_log}" 2>&1; then
  cat "${apt_log}" >&2
  echo "error: apt-get install gnupg make git failed" >&2
  exit 1
fi

if ! command -v gpg > /dev/null || ! command -v gpgconf > /dev/null; then
  echo "error: gpg or gpgconf is missing after installing gnupg" >&2
  exit 1
fi
echo "gnupg $(gpg --version | head -n1 | sed 's/.* //')"

id "${user}" > /dev/null 2>&1 || useradd -m -s /bin/bash "${user}" || exit 1
chown -R "${user}:${user}" "${src}" || exit 1

as_user() {
  runuser -u "${user}" -- env HOME="/home/${user}" "$@"
}

build_log="$(mktemp)"
if ! as_user make -s sca > "${build_log}" 2>&1; then
  cat "${build_log}" >&2
  echo "error: make failed" >&2
  exit 1
fi

status=0
for test_file in "$@"; do
  test_log="$(mktemp)"
  if as_user bash "${test_file}" > "${test_log}" 2>&1; then
    result="PASS ${test_file}"
  else
    result="FAIL ${test_file}"
  fi
  if grep -q 'skip: gpg is not installed' "${test_log}"; then
    result="FAIL ${test_file} (gpg skipped)"
  fi
  echo "${result}"
  if [[ "${result}" == FAIL* ]]; then
    status=1
    sed 's/^/    /' "${test_log}"
  fi
  rm -f "${test_log}"
done
exit "${status}"
