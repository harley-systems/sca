#!/bin/bash
# make stamps sca with the commit it is built from and that commit's date
# (sca_commit, sca_commit_date), so a copy of sca, such as the one in an sca
# image, can be told apart from the tree (#393). building one commit twice
# gives the same file, as a cached sca image is keyed on its sha256. outside a
# git checkout these and the version (#412) are 'unknown' and the build still
# succeeds.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

repo_dir="$(dirname "${tests_dir}")"

# stamp FILE KEY - the value of the global KEY in the sca FILE
stamp() {
  grep -m 1 "^$2=" "$1" | cut -d '"' -f 2
}

grep -q '@@@SCA COMMIT' "${SCA}" && fail "\${SCA} has a placeholder left: $(grep -n '@@@SCA COMMIT' "${SCA}")"
commit="$(stamp "${SCA}" sca_commit)"
commit_date="$(stamp "${SCA}" sca_commit_date)"
if head="$(git -C "${repo_dir}" rev-parse --short=12 HEAD 2>/dev/null)"; then
  [[ "${commit}" == "${head}" || "${commit}" == "${head}-dirty" ]] || \
    fail "sca_commit '${commit}' is not HEAD ${head}"
  assert_eq "$(git -C "${repo_dir}" log -1 --format=%cI)" "${commit_date}" "sca_commit_date"
fi

# a copy of the tree with no .git: unknown, and two builds give the same file
copy="$HOME/sca-src"
mkdir -p "${copy}"
tar -C "${repo_dir}" --exclude=./.git --exclude=./build -cf - . | tar -C "${copy}" -xf - || \
  fail "copying the tree"
# GIT_CEILING_DIRECTORIES stops git finding a repository above $HOME
export GIT_CEILING_DIRECTORIES="$HOME"
make -s -C "${copy}" >/dev/null 2>&1 || fail "make outside a git checkout failed"
assert_eq "unknown" "$(stamp "${copy}/build/sca.sh" sca_commit)" "no git: sca_commit"
assert_eq "unknown" "$(stamp "${copy}/build/sca.sh" sca_commit_date)" "no git: sca_commit_date"
assert_eq "unknown" "$(stamp "${copy}/build/sca.sh" sca_version)" "no git: sca_version"
output="$(bash "${copy}/build/sca.sh" version 2>&1)" || fail "no git: sca version exited non-zero: ${output}"
assert_eq "sca_version=unknown" "$(head -1 <<< "${output}")" "no git: sca version"
bash "${copy}/build/sca.sh" --help | grep -qxF "simple certificate authority unknown" || \
  fail "no git: sca --help does not show version unknown"
first="$(sha256sum "${copy}/build/sca.sh" | cut -d ' ' -f 1)"
make -s -C "${copy}" >/dev/null 2>&1 || fail "second make failed"
assert_eq "${first}" "$(sha256sum "${copy}/build/sca.sh" | cut -d ' ' -f 1)" \
  "two builds of the same tree differ"

test_done
