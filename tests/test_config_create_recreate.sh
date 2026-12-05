#!/bin/bash
# config create --recreate: backs up each existing config file to
# <file>.<n>.bak, says so in one line per file, and writes the defaults. a
# failed backup stops before the default is written over the file.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

conf="$HOME/.sca/config"
files=(sca.config sca.conventions openssl_template.ini)

# no existing files: nothing to back up
output="$(sca config create --recreate all 2>&1)" \
  || fail "config create --recreate all on a fresh home: ${output}"
[[ "${output}" != *"backed up"* ]] \
  || fail "--recreate on a fresh home backs up nothing: ${output}"
for file in "${files[@]}"; do
  assert_file_exists "${conf}/${file}" "--recreate on a fresh home creates ${file}"
done

# existing files without --recreate are kept, with no backup
for file in "${files[@]}"; do
  echo "# marker ${file}" >> "${conf}/${file}"
done
output="$(sca config create all 2>&1)" || fail "config create all: ${output}"
[[ "${output}" != *"backed up"* ]] \
  || fail "config create all backs up nothing: ${output}"
for file in "${files[@]}"; do
  grep -q "# marker ${file}" "${conf}/${file}" \
    || fail "config create all keeps ${file}"
done
! compgen -G "${conf}/*.bak" > /dev/null || fail "config create all leaves no .bak"

# --recreate backs up each file, names the backup, and writes the default
output="$(sca config create --recreate all 2>&1)" \
  || fail "config create --recreate all: ${output}"
assert_eq 3 "$(grep -c '^backed up ' <<<"${output}")" \
  "one 'backed up' line per file: ${output}"
for file in "${files[@]}"; do
  line="$(grep "^backed up ${conf}/${file} to " <<<"${output}")" \
    || { fail "no 'backed up' line for ${file}: ${output}"; continue; }
  backup="${line#"backed up ${conf}/${file} to "}"
  [[ "${backup}" =~ ^"${conf}/${file}".[0-9]+\.bak$ ]] \
    || fail "${file} backup name: ${backup}"
  assert_file_exists "${backup}" "${file} backup"
  grep -q "# marker ${file}" "${backup}" \
    || fail "${file} backup holds the old content"
  ! grep -q "# marker ${file}" "${conf}/${file}" \
    || fail "--recreate writes the default ${file}"
done

# a backup that can't be made stops config create and leaves the file alone
if [ "$(id -u)" -ne 0 ]; then
  echo '# kept' >> "${conf}/sca.config"
  cp "${conf}/sca.config" "$HOME/sca.config.saved"
  chmod a-w "${conf}"
  output="$(sca config create --recreate all 2>&1)"
  status=$?
  chmod u+w "${conf}"
  [ "${status}" -ne 0 ] || fail "--recreate exits non-zero when the backup fails"
  [[ "${output}" == *"could not back up '${conf}/sca.config' to '${conf}/sca.config."*".bak'"* ]] \
    || fail "--recreate names the failed backup: ${output}"
  cmp -s "$HOME/sca.config.saved" "${conf}/sca.config" \
    || fail "--recreate leaves sca.config as it was when the backup fails"
fi

test_done
