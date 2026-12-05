#!/bin/bash
# sca version prints the version, commit and commit date sca was built with,
# one key=value line each, with no configuration (#412). the version is
# 'git describe' of the nearest v* tag, so a build at a tag reports exactly
# the tag, and every --help title shows the same version. the generated docs
# never carry it, so they do not change from one commit to the next.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

repo_dir="$(dirname "${tests_dir}")"

# stamp FILE KEY - the value of the global KEY in the sca FILE
stamp() {
  grep -m 1 "^$2=" "$1" | cut -d '"' -f 2
}

grep -q '@@@SCA VERSION' "${SCA}" && fail "\${SCA} has a placeholder left: $(grep -n '@@@SCA VERSION' "${SCA}")"
version="$(stamp "${SCA}" sca_version)"
commit="$(stamp "${SCA}" sca_commit)"
commit_date="$(stamp "${SCA}" sca_commit_date)"
[ -n "${version}" ] || fail "\${SCA} has no sca_version stamped"

# exactly three lines, the stamped values, under an empty HOME (no ~/.sca)
output="$(sca version 2>"${HOME}/err")" || fail "sca version exited non-zero: $(cat "${HOME}/err")"
assert_eq "sca_version=${version}
sca_commit=${commit}
sca_commit_date=${commit_date}" "${output}" "sca version output"
[ -s "${HOME}/err" ] && fail "sca version wrote to stderr: $(cat "${HOME}/err")"
[ -e "${HOME}/.sca/config" ] && fail "sca version created a configuration"
sca version -h | grep -q 'Show the version, commit and commit date' || fail "sca version -h shows no help"
sca version extra > /dev/null 2>&1 && fail "sca version accepted an argument"

# every help title shows the same version
title="simple certificate authority ${version}"
sca --help | grep -qxF "${title}" || fail "sca --help lacks '${title}': $(sca --help | head -3)"
sca create key --help | grep -qxF "${title}" || fail "sca create key --help lacks '${title}'"
sca version --help | grep -qxF "${title}" || fail "sca version --help lacks '${title}'"
grep -q 'v0\.0\.1' "${SCA}" && fail "\${SCA} still says v0.0.1"

# the docs carry neither the placeholder nor a help title
grep -rlF -e '@@@SCA VERSION' -e 'simple certificate authority v' "${repo_dir}/docs" && \
  fail "docs carry the version or its placeholder"

# a repository of the working tree, tagged v9.9.9 the way a release is
# GIT_CEILING_DIRECTORIES stops git finding a repository above $HOME
export GIT_CEILING_DIRECTORIES="$HOME"
repo="$HOME/repo"
mkdir -p "${repo}"
tar -C "${repo_dir}" --exclude=./.git --exclude=./build -cf - . | tar -C "${repo}" -xf - || \
  fail "copying the tree"
git_() {
  git -C "${repo}" -c user.name=t -c user.email=t@t -c commit.gpgsign=false -c tag.gpgsign=false "$@"
}
git_ init -q && git_ add -A && git_ commit -q -m tree && git_ tag v9.9.9 || fail "making the repository"
# a tag that is not a release must not become the version
git_ tag not-a-release || fail "tagging not-a-release"

make -s -C "${repo}" >/dev/null 2>&1 || fail "make at the tag failed"
assert_eq "sca_version=v9.9.9" "$(bash "${repo}/build/sca.sh" version | head -1)" "at the tag"
bash "${repo}/build/sca.sh" --help | grep -qxF "simple certificate authority v9.9.9" || \
  fail "at the tag: sca --help does not show v9.9.9"

# the release workflow builds from a checkout of the tag
release="$HOME/release"
git clone -q --depth 1 --branch v9.9.9 "file://${repo}" "${release}" 2>/dev/null || fail "cloning the tag"
make -s -C "${release}" >/dev/null 2>&1 || fail "make in a checkout of the tag failed"
assert_eq "v9.9.9" "$(stamp "${release}/build/sca.sh" sca_version)" "checkout of the tag"

# past the tag: a different version, the tag plus the commits since it
git_ commit -q --allow-empty -m next || fail "committing past the tag"
make -s -C "${repo}" >/dev/null 2>&1 || fail "make past the tag failed"
next="$(stamp "${repo}/build/sca.sh" sca_version)"
assert_eq "v9.9.9-1-g$(git_ rev-parse --short=7 HEAD)" "${next}" "past the tag"
# and the generated docs are the same at both commits
make -s -C "${repo}" docs >/dev/null 2>&1 || fail "make docs failed"
git_ diff --quiet -- docs/ && [ -z "$(git_ ls-files --others -- docs/)" ] || \
  fail "the docs change with the commit: $(git_ status --short -- docs/)"

# a shallow clone past the tag has no tag in reach: unknown, not an error
shallow="$HOME/shallow"
git clone -q --depth 1 "file://${repo}" "${shallow}" 2>/dev/null || fail "cloning shallow"
make -s -C "${shallow}" >/dev/null 2>&1 || fail "make in a shallow clone failed"
assert_eq "unknown" "$(stamp "${shallow}/build/sca.sh" sca_version)" "shallow clone"
[ "$(stamp "${shallow}/build/sca.sh" sca_commit)" = unknown ] && fail "shallow clone: no sca_commit"

# uncommitted changes to a tracked file: both the version and the commit say so
echo >> "${repo}/README.md"
make -s -C "${repo}" >/dev/null 2>&1 || fail "make with a change failed"
assert_eq "${next}-dirty" "$(stamp "${repo}/build/sca.sh" sca_version)" "dirty: sca_version"
assert_eq "$(git_ rev-parse --short=12 HEAD)-dirty" "$(stamp "${repo}/build/sca.sh" sca_commit)" "dirty: sca_commit"

test_done
