#!/bin/bash
# import: every *.tgz in the transfer folder is extracted into the key folder
# and moved to imported/. a missing key or transfer folder fails before
# anything is written (never extracting into the current folder), an empty
# transfer folder is not an error, and an archive that fails to extract stays
# where it is while the others are still imported. paths may hold spaces.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

config="${HOME}/.sca/config/sca.config"
keys="${HOME}/.sca/keys/"
transfer="${HOME}/.sca/transfer/"

# run_sca - the built sca with stdin closed and a timeout
run_sca() {
  timeout -k 5 60 bash "${SCA}" "$@" < /dev/null
}

# import_in DIR - run sca import from DIR; sets out, err and status
import_in() {
  local errfile
  errfile="$(mktemp)"
  out="$(cd "$1" && run_sca import 2> "${errfile}")"
  status=$?
  err="$(cat "${errfile}")"
  rm -f "${errfile}"
}

# make_archive NAME FILE - a NAME.tgz in the transfer folder holding FILE
# (a path relative to the key folder) with FILE as its content
make_archive() {
  local tree
  tree="$(mktemp -d)"
  mkdir -p "${tree}/$(dirname "$2")"
  echo "$2" > "${tree}/$2"
  tar czf "${transfer}$1.tgz" -C "${tree}" "$2"
  rm -rf "${tree}"
}

# assert_contains HAYSTACK NEEDLE MESSAGE
assert_contains() {
  [[ "$1" == *"$2"* ]] || fail "$3: '$2' not in '$1'"
}

run_sca config create all > /dev/null 2>&1 || { fail "sca config create all"; test_done; }
mkdir -p "${transfer}"
scratch="$(mktemp -d)"
test_cleanup+=("${scratch}")

# missing key folder: exit 1, nothing written to the current folder, the
# archive is left where it is and imported/ isn't created
rm -rf "${keys}"
make_archive good ca/sub/file.txt
import_in "${scratch}"
assert_eq 1 "${status}" "missing key folder: exit status"
assert_contains "${err}" "import: key folder ${keys} does not exist. check key_folder in ${config}" "missing key folder: message"
assert_eq "" "$(ls -A "${scratch}")" "missing key folder: scratch folder is empty"
assert_file_exists "${transfer}good.tgz" "missing key folder: archive left in place"
[ -e "${transfer}imported" ] && fail "missing key folder: imported/ was created"
[ -e "${keys}" ] && fail "missing key folder: key folder was created"
rm -f "${transfer}good.tgz"
mkdir -p "${keys}"

# missing transfer folder: exit 1
rm -rf "${transfer}"
import_in "${scratch}"
assert_eq 1 "${status}" "missing transfer folder: exit status"
assert_contains "${err}" "import: transfer folder ${transfer} does not exist. check transfer_folder in ${config}" "missing transfer folder: message"
mkdir -p "${transfer}"

# empty transfer folder: exit 0, the message on stdout, nothing on stderr
import_in "${scratch}"
assert_eq 0 "${status}" "empty transfer folder: exit status"
assert_eq "import: nothing to import in ${transfer}" "${out}" "empty transfer folder: stdout"
assert_eq "" "${err}" "empty transfer folder: stderr"
[ -e "${transfer}imported" ] && fail "empty transfer folder: imported/ was created"

# one good and one corrupt archive: the good one is imported, the bad one
# stays and is named, exit 1
make_archive good ca/sub/good.txt
echo junk > "${transfer}bad.tgz"
import_in "${scratch}"
assert_eq 1 "${status}" "corrupt archive: exit status"
assert_contains "${err}" "import: failed to extract bad.tgz, left in ${transfer}" "corrupt archive: named"
assert_contains "${err}" "import: 1 archive(s) failed to import: bad.tgz" "corrupt archive: summary"
assert_file_exists "${keys}ca/sub/good.txt" "corrupt archive: good archive extracted"
assert_file_exists "${transfer}imported/good.tgz" "corrupt archive: good archive moved"
assert_file_exists "${transfer}bad.tgz" "corrupt archive: bad archive left in place"
[ -e "${transfer}imported/bad.tgz" ] && fail "corrupt archive: bad archive moved"
assert_eq "" "$(ls -A "${scratch}")" "corrupt archive: scratch folder is empty"
rm -f "${transfer}bad.tgz"

# happy path with a space in key_folder and transfer_folder
keys="${HOME}/my keys/"
transfer="${HOME}/my transfer/"
mkdir -p "${keys}" "${transfer}"
sed -i -e "s|^export key_folder_default=.*|export key_folder_default=\"${keys}\"|" \
  -e "s|^export transfer_folder_default=.*|export transfer_folder_default=\"${transfer}\"|" "${config}"
make_archive "one archive" ca/sub/one.txt
make_archive two ca/sub/two.txt
import_in "${scratch}"
assert_eq 0 "${status}" "spaced folders: exit status"
assert_eq "" "${err}" "spaced folders: stderr"
assert_eq "ca/sub/one.txt" "$(cat "${keys}ca/sub/one.txt" 2>/dev/null)" "spaced folders: first archive extracted"
assert_eq "ca/sub/two.txt" "$(cat "${keys}ca/sub/two.txt" 2>/dev/null)" "spaced folders: second archive extracted"
assert_file_exists "${transfer}imported/one archive.tgz" "spaced folders: first archive moved"
assert_file_exists "${transfer}imported/two.tgz" "spaced folders: second archive moved"
assert_eq "" "$(ls -A "${scratch}")" "spaced folders: scratch folder is empty"

test_done
