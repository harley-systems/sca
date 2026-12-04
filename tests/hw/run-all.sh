#!/bin/bash
################################################################################
# run every hardware test in tests/hw/suite through the fixture broker
# (make check-hw)
#
# skips (exit 0) when the broker can't be reached or the slot's test key isn't
# present. the broker only runs pushed commits, so it stops (exit 2) when HEAD
# is on no remote branch. prints PASS, SKIP or FAIL for each line of the suite,
# then a summary, and exits 1 if any test failed or the broker refused a run.
# a failed run's output follows its line, indented. so does probe.sh's, always:
# it only reports the test key's state, and that is what it is run for.
#
# before the first run it checks that the broker's test image was built from a
# commit that contains the last change to what goes into it (image_paths), as
# of HEAD. a stale image, or one it can't check, gets a warning before the runs
# and again after the summary.
#
#   HW_SLOT                 the broker slot of the test key (default 4)
#   HW_REQUIRE_CURRENT_IMAGE=1  exit 1 without running anything unless the
#                           image is current
#   YUBIKEY_FIXTURE_CLIENT  the broker client (default tools/yubikey-touch/yubikey-fixture)

cd "$(dirname "$0")/../.." || exit 2

client="${YUBIKEY_FIXTURE_CLIENT:-tools/yubikey-touch/yubikey-fixture}"
slot="${HW_SLOT:-4}"
# what goes into the test image: the Dockerfile and its COPY sources
image_paths=(tools/yubikey-touch/broker/Dockerfile tools/yubikey-touch/broker/run-step tools/yubikey-touch/yubikey-fixture)

# the broker, and the slot's test key. "not present" contains "present" too,
# so the whole line must match
if ! status="$("${client}" status 2>&1)"; then
  echo "SKIP: no fixture broker (or test key) available"
  echo "${status}" | tail -n 1
  exit 0
fi
if ! grep -Eq "^slot ${slot}: test key [0-9]+, present(, busy)?$" <<<"${status}"; then
  echo "SKIP: no fixture broker (or test key) available"
  echo "slot ${slot}: test key not present"
  exit 0
fi

sha="$(git rev-parse HEAD)" || exit 2
if [ -z "$(git branch -r --contains "${sha}" 2>/dev/null)" ]; then
  echo "HEAD ${sha:0:7} is not on any remote branch: push it first" \
    "(the broker only runs pushed commits)" >&2
  exit 2
fi

# the test image: current, stale, or can't tell. the client prints "image:
# <name>, " then "built from <sha>[ (with uncommitted changes)]", "commit
# unknown (...)", "not built (...)" or "cannot tell (<error>)"; an older broker
# prints no image line
image_warning=""
image="$(sed -n 's/^image: [^,]*, //p' <<<"${status}" | head -n 1)"
reason=""
case "${image}" in
  "")
    reason="the broker doesn't report its image"
    ;;
  "built from "*" (with uncommitted changes)")
    img="${image#built from }"
    img="${img%% *}"
    reason="image built from ${img:0:7} with uncommitted changes"
    ;;
  "built from "*)
    img="${image#built from }"
    if ! git cat-file -e "${img}^{commit}" 2>/dev/null; then
      reason="image built from ${img:0:7} is not in this clone"
    else
      changed="$(git log -1 --format=%H HEAD -- "${image_paths[@]}")"
      if [ -n "${changed}" ] && ! git merge-base --is-ancestor "${changed}" "${img}"; then
        image_warning="STALE image built from ${img:0:7}; ${changed:0:7} changed the image since:"
        image_warning+=" the owner must rerun tools/yubikey-touch/broker/install.sh"
      fi
    fi
    ;;
  "commit unknown"*)
    reason="commit unknown"
    ;;
  "not built"*)
    reason="image not built"
    ;;
  *)
    reason="${image}"
    ;;
esac
if [ -n "${reason}" ]; then
  image_warning="IMAGE?  cannot tell whether the test image is current: ${reason}"
fi
if [ -n "${image_warning}" ]; then
  echo "${image_warning}"
  [ "${HW_REQUIRE_CURRENT_IMAGE:-}" != 1 ] || exit 1
fi

passed=0
skipped=0
failed=0
while read -r line <&3 || [ -n "${line}" ]; do
  line="${line%%#*}"
  read -ra tests <<<"${line}"
  [ ${#tests[@]} -gt 0 ] || continue
  args=("tests/hw/${tests[0]}" "${sha}" "${slot}")
  for test in "${tests[@]:1}"; do
    args+=("tests/hw/${test}")
  done
  output="$("${client}" run "${args[@]}" 2>&1 </dev/null)"
  code=$?
  name="${tests[*]}"
  case "${code}" in
    0)
      echo "PASS  ${name}"
      passed=$((passed + 1))
      ;;
    77)
      reason="$(grep '^SKIP: ' <<<"${output}" | tail -n 1)"
      echo "SKIP  ${name}: ${reason#SKIP: }"
      skipped=$((skipped + 1))
      ;;
    125)
      reason="$(grep '^yubikey-fixture: ' <<<"${output}" | tail -n 1)"
      echo "FAIL  ${name}: refused by the broker: ${reason#yubikey-fixture: }"
      failed=$((failed + 1))
      ;;
    *)
      echo "FAIL  ${name} (exit ${code})"
      failed=$((failed + 1))
      ;;
  esac
  if { [ "${name}" = probe.sh ] || { [ "${code}" -ne 0 ] && [ "${code}" -ne 77 ]; }; } \
      && [ -n "${output}" ]; then
    while IFS= read -r out; do
      echo "    ${out}"
    done <<<"${output}"
  fi
done 3< tests/hw/suite

echo
echo "${passed} passed, ${skipped} skipped, ${failed} failed"
[ -z "${image_warning}" ] || echo "${image_warning}"
[ "${failed}" -eq 0 ]
