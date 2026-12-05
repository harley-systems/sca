# Contributing to SCA

Thank you for your interest in contributing to SCA!

## How to Contribute

### Reporting Issues

- Check existing issues before creating a new one
- Include your OS, shell version, and SCA version
- Provide steps to reproduce the issue
- Include relevant error messages

### Submitting Changes

1. Fork the repository
2. Create a feature branch (`git checkout -b feature/my-feature`)
3. Make your changes following the patterns below
4. Test your changes (`make check`, then `make deploy && sca <your-command>`)
5. Commit with a clear message
6. Push and open a Pull Request

## Development Workflow

### Project Structure

```
sca/
├── src/                    # Source files
│   ├── sca.sh              # Main entry point
│   ├── common/             # Shared utilities
│   ├── <verb>/             # Top-level commands (create, export, etc.)
│   │   ├── <verb>.sh       # Command dispatcher
│   │   ├── complete_bash.sh # Bash completion for this command
│   │   ├── help/           # Help files for the command
│   │   └── <subcommand>/   # Subcommand implementation
│   │       ├── <verb>_<subcommand>.sh
│   │       └── help/       # Help files for subcommand
├── build/                  # Built artifacts (generated)
├── docs/                   # Documentation
└── Makefile                # Build system
```

### Adding a New Subcommand

For example, to add `sca export p12`:

#### 1. Create the directory structure

```bash
mkdir -p src/export/p12/help
```

#### 2. Create the implementation script

Create `src/export/p12/export_p12.sh`:

```bash
################################################################################
# Description of what this command does
#
# parameters
#   param1 - description
#
export_p12() {
  # Parse options with getopt
  local OPTS=`getopt -o hp: --long help,password: -n "export p12" -- "$@"`
  if [ $? != 0 ] ; then error "failed parsing options." 1; fi
  eval set -- "$OPTS"

  while true; do
    case "$1" in
      -h | --help )
        export_p12_help
        return
        ;;
      -p | --password )
        password="$2"
        shift 2
        ;;
      -- )
        shift
        break
        ;;
      * )
        break
        ;;
    esac
  done

  local entity=$1
  log_detailed "export_p12: start (entity=${entity})"

  # Implementation here...
  # Use variables like ${entity}_crt_file, ${entity}_key_file

  log_detailed "export_p12: finish"
}

export_p12_help() {
  echo "
@@@HELP@@@
  "
}
```

#### 3. Create help files

Create these files in `src/export/p12/help/`:

| File | Content |
|------|---------|
| `command_title.txt` | One-line description |
| `abstract.txt` | Detailed description paragraph |
| `syntax.txt` | Usage syntax and options |
| `options.txt` | Comma-separated list of options |
| `further_read.txt` | Additional references (see guidelines below) |
| `reference.md` | Optional: examples and notes for the command reference |

**Help file guidelines:**

- `command_title.txt` - Single line, no period at end (e.g., "Display PKCS#12 bundle contents")
- `abstract.txt` - 2-3 sentences explaining what the command does and when to use it
- `syntax.txt` - Include command syntax, arguments list, and options with descriptions
- `options.txt` - Comma-separated short and long options (e.g., "-p, --password, -h, --help")
- `further_read.txt` - Follow this pattern:
  - **Parent commands** (e.g., `display`, `config`, `export`): Add text pointing to subcommands
    - Example: "Run 'sca display <document_type> -h' for help on specific document types."
  - **Leaf commands** (e.g., `display crt`, `export p12`): Leave **empty** for consistency
- `reference.md` - Optional markdown appended to the command's section of the
  command reference (examples, notes, links to guides). Only add what the help
  text doesn't already say. Use `###` or smaller headings, and link other docs
  relative to `docs/commands/` (e.g. `../yubikey.md`)

#### 4. Update the parent command dispatcher

Edit `src/export/export.sh` to include the new subcommand in the case statement:

```bash
case "$document_type" in
  crt_pub_ssh|csr|p12)  # Add p12 here
    shift
    eval export_$document_type "$@"
    ;;
```

#### 5. Update bash completion

Edit `src/export/complete_bash.sh` to include the new subcommand in completions.

#### 6. Update the Makefile

The Makefile uses macros to generate build rules automatically. Simply add your new subcommand to the appropriate `*_SUBCMDS` list:

```makefile
# Find this line in the Makefile:
EXPORT_SUBCMDS := crt_pub_ssh csr

# Add your new subcommand:
EXPORT_SUBCMDS := crt_pub_ssh csr p12
```

That's it! The macros will automatically generate the help and build rules for your new subcommand.

#### 7. Update documentation

- Run `make docs` to regenerate the command reference (`docs/commands.md` and
  `docs/commands/<command>.md`) from the help files, and commit the result.
  `make docs-check` fails when the committed reference is stale
- For a new top-level command, add a row to the Commands table in `README.md`
  and a line to `src/help/syntax.txt`. `make docs-check` fails, naming the
  command, while either is missing a command or lists one that doesn't exist
- Don't follow `sca approve X` with `sca create crt X` (or `crt_pub_ssh`, `pub`,
  `pub_ssh`) in an example: approve already writes the certificate, public key
  and SSH public key. Nor follow `sca create key X` with
  `sca security_key upload X key`: create key already uploads the key. Nor
  give `sca import` an argument (it takes none) or run `sca export X` with X
  other than `crt_pub_ssh`, `csr` or `p12`. `make docs-check` fails, naming
  the line
- Update the Claude Code skill at `.claude/skills/sca-cskill/SKILL.md` and its quick reference at `.claude/skills/sca-cskill/references/commands-quick-ref.md`
- No separate step is needed to publish the skill: the
  [claude-skills](https://github.com/harley-systems/claude-skills) marketplace
  fetches `.claude/skills/sca-cskill/` from this repository's `main` branch, so a
  merge here is what publishes it

### Key Variables and Conventions

Entity file variables follow this pattern:
- `${entity}_crt_file` - Certificate file path
- `${entity}_key_file` - Private key file path
- `${entity}_csr_file` - CSR file path
- `${entity}_pub_file` - Public key file path
- `${entity}_transfer_files_folder` - Output folder for exports

Where `entity` is one of: `ca`, `subca`, `user`, `host`, `service`

### Build and Test

```bash
# Build and install to ~/bin (with bash completion)
make deploy

# Or specify a custom install location
make deploy INSTALL_DIR=/usr/local/bin COMPLETION_DIR=/etc/bash_completion.d

# Test your command
sca <verb> <subcommand> --help
sca <verb> <subcommand> <args>
```

`make deploy` puts sca in `$(INSTALL_DIR)/sca` (default `~/bin/sca`) and its
completion in `$(COMPLETION_DIR)/sca` (default
`~/.local/share/bash-completion/completions/sca`). `sca install` puts them in
`~/bin/sca` and `~/bin/sca_completion`. `sca init sca_usb_stick` ships the
sca you run it with (e.g. `build/sca.sh init sca_usb_stick` ships
`build/sca.sh`, not `~/bin/sca`) and generates the stick's completion from it,
so either route works. The build stamps sca with the commit it is built from
(`sca_commit`, `-dirty` with uncommitted changes); the image records it in
`/opt/sca/build-info`.

## Tests

The test suite lives in `tests/` and is plain bash: no extra tools to install.

### Running the tests

```bash
make check
```

This builds `build/sca.sh` and runs every `tests/test_*.sh`. It prints a
summary and exits non-zero if any test fails. The tests run offline and need no
YubiKey. `tests/test_ca_flow.sh` runs the software-key CA path end to end (root
CA, sub-CA, service certificate, p12) and checks the result with openssl; it is
the baseline for the hardware tests. If a hardware test fails while this one
passes, look at the key or PKCS#11 side first. YubiKey checks run on a test key
through the fixture broker
(see [YubiKey tests](#yubikey-tests-through-the-fixture-broker) below).

To run a single test file: `make && bash tests/test_smoke.sh`.

(`make check` rather than `make test`: the `test` target builds the
`sca test` environment-check subcommand.)

### Your real `~/.sca` is safe

Every test file sources `tests/lib.sh`, which points `HOME` at a fresh temporary
folder for that file (deleted when it exits) and clears `sca_conf_folder`,
`config_file`, `conventions_file` and `demo_folder` from the environment. So
`sca config create all` and friends in a test only ever write under that
temporary `HOME`.

### Writing a test

Create `tests/test_<topic>.sh`:

```bash
#!/bin/bash
# what this file tests
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

assert_succeeds sca config create all
assert_file_exists "$HOME/.sca/config/sca.config"
assert_eq "expected" "$(some command)" "what is being compared"
assert_fails sca config get no_such_setting

test_done
```

- `sca ...` runs the freshly built `build/sca.sh`.
- `assert_eq EXPECTED ACTUAL [MESSAGE]` compares two strings.
- `assert_file_exists FILE [MESSAGE]` checks a regular file exists.
- `assert_succeeds CMD...` / `assert_fails CMD...` check a command's exit status.
- `test_cleanup+=(PATH)` removes another temporary file or folder on exit, as
  `HOME` is. Don't set your own `EXIT` trap: it would replace lib.sh's.
- `test_done` must be the last line: it exits non-zero if any assertion failed.
  A file that exits without calling `test_done` (forgotten, or an early
  `exit`) fails too, with `exited without test_done`.
- Tests must pass whether or not `sca` is installed on `PATH`: `make deploy`
  puts it in `~/bin`, and the agent containers don't have it. Call `sca` through
  the `sca()` wrapper (or `bash "${SCA}"`), and check that a function is defined
  with `declare -F`, not `type -t` or `command -v`.

A failed assertion is reported and the file keeps going, so one run shows every
failure. Test files should pass `shellcheck`.

### YubiKey tests through the fixture broker

A test YubiKey is plugged into the owner's laptop, and the
[fixture broker](tools/yubikey-touch/README.md#fixture-broker) lets a session
without USB devices use it. In a developer or QA session the broker's socket
is `/run/services/yubikey-fixture.sock`, and the client is
`tools/yubikey-touch/yubikey-fixture`:

```bash
yubikey-fixture() { python3 tools/yubikey-touch/yubikey-fixture "$@"; }
yubikey-fixture status                  # is the broker up, and is the slot 4 test key present?
```

A hardware test is a bash script in `tests/hw/` (see `tests/hw/lib.sh` and the
existing tests). The broker runs it from a **pushed** commit, never from your
working tree, in a container that sees only the test key:

```bash
git push                                # the commit must be on a branch on GitHub
yubikey-fixture run tests/hw/piv_sign.sh "$(git rev-parse HEAD)" 4
yubikey-fixture run tests/hw/steps_before.sh "$(git rev-parse HEAD)" 4 tests/hw/steps_after.sh
```

`run` prints the test's output and exits with its exit code; 125 means the
broker refused the request (the message says why). The tests may reset the
key or change its PIN: it is a test key. Nothing touches the key, so use
touch policy `never` (PIV) or `off` (OpenPGP): see
[Touch is never tested](#touch-is-never-tested).

#### Touch is never tested

sca's tests never configure anything that needs a person at the key. That is
a decision, not a missing piece of equipment. It covers PIV touch policy
`always` or `cached`, OpenPGP touch other than `off`, FIDO2 user presence
(creating any FIDO2 credential, `sca security_key fido2_ssh create`, a FIDO2
reset, and signing with a key that needs user presence, including a restored
FIDO2 key as written) and a PIN typed at an interactive prompt. Tests pass
PINs themselves, from a PIN file or an askpass script.

The reason: a touch is the YubiKey's proof that a person is present, the test
suite does not fake it, and the team works with nobody at the desk.

- **A SKIP is the right result.** When a test needs a touch, it skips
  (exit 77) and says why. That SKIP is correct and permanent, not a gap that
  someone will close later.
- **What QA does.** When an acceptance criterion needs a touch, record it in
  the QA comment as `SKIP (needs a touch: <what>)` and pass or fail the ticket
  on its other criteria. Don't send the ticket to `human-qa` for it, and don't
  pause it for the owner.
- **Known limit.** sca's shipped defaults set touch policy `always` for the
  CA, sub-CA and user keys (`ca_yubikey_touch_policy_default`,
  `subca_yubikey_touch_policy_default` and `user_yubikey_touch_policy_default`
  in `src/config/create/default_sca_config.sh`), while the tests set `never`.
  So the default touch path of sca's most sensitive keys is never exercised on
  hardware. Whether those defaults should change is discussed on #233.

In the test's container `/src` is read-only and `/tmp` is mounted noexec,
so a test that needs sca calls `build_sca` from `tests/hw/lib.sh` and runs
`sca` (or `${SCA_BUILD}/build/sca.sh`, where a shell function won't do, as
with `timeout`). Anything else the test runs, such as a shim or an askpass
script, goes in a folder from `dir="$(exec_dir NAME)" || exit 1`, under
`/state`, which the broker deletes after the run.

A test exits 0 when it passes, 1 when it fails and 77 when it is skipped
(`skip` in `tests/hw/lib.sh`), with the reason.

To see the test key's state (firmware, PIV slots, OpenPGP and FIDO2 PIN
retries, FIDO2 credentials, OTP slots, `gpg --card-status`) and the test
image's OS and tool versions without writing a test, run the probe:

```bash
yubikey-fixture run tests/hw/probe.sh "$(git rev-parse origin/main)" 4
```

It changes nothing on the key and always exits 0. Its sections are labelled
`== <name>`; the last one, `== counters`, shows the PIN retry counters at its
start and end, and warns when one changed. The broker can't pass arguments to
a test, so to see one section, cut it out of the output. `make check-hw` runs
the probe first and always prints its output.

`make check` does not run `tests/hw/`; `make check-hw` runs all of it, in the
order listed in `tests/hw/suite`, through the broker, from the pushed `HEAD`.
Run it before asking for review of any change under `src/security_key/`, the
signing paths (`create crt`, `approve`, `create csr` with a security key) or
`tests/hw/`:

```bash
git push
make check-hw                           # HW_SLOT=N for another slot (default 4)
```

It prints one line per run, then a summary:

- `PASS  <test>`: the test exited 0.
- `SKIP  <test>: <reason>`: the test exited 77 and says why (often a stale
  test image, see below).
- `FAIL  <test> (exit N)`: the test failed; its output follows, indented.
- `FAIL  <test>: refused by the broker: <why>`: the broker refused the run
  (exit 125), for example because the slot is busy.
- `STALE image built from <sha>; <sha> changed the image since: ...`: the
  test image is out of date (see below). Printed before the first run and
  again after the summary.
- `IMAGE?  cannot tell whether the test image is current: <reason>`: the
  image couldn't be checked. Also printed before and after.

`make check-hw` exits 1 if any run failed and 0 otherwise. When the broker
can't be reached or the slot's test key isn't present, it prints `SKIP: no
fixture broker (or test key) available` and exits 0. When `HEAD` is on no
remote branch, it says to push first and exits 2, without running anything.

Add every new hardware test to `tests/hw/suite`, one broker run per line (a
two-step test is one line, `steps_before.sh steps_after.sh`), after any test
whose state it needs. `make check` fails when a test in `tests/hw/` is missing
from the suite. Nothing that needs a touch is tested: see
[Touch is never tested](#touch-is-never-tested). The test image is built by
`tools/yubikey-touch/broker/install.sh` from the owner's checkout, not from the
pushed commit: after `broker/Dockerfile` changes, the owner reruns `install.sh`.
`yubikey-fixture status` shows the commit the image was built from
(`image: sca-yubikey-fixture, built from <sha>`), and `make check-hw` checks
it before the first run: the image is current when its commit contains the last
commit, as of your `HEAD`, that changed what goes into it (`image_paths` in
`tests/hw/run-all.sh`: `broker/Dockerfile` and the files it copies). It
compares against `HEAD`, not `origin/main`, so a branch that changes the
Dockerfile reports an image built from `main` as stale. A current image prints
nothing; a stale one prints `STALE ...` naming the newer commit; and when it
can't tell (the image's commit isn't in your clone, it was built with
uncommitted changes, its commit is unknown, it isn't built, or the broker
doesn't report it) it prints `IMAGE?` with the reason. Either way the suite
still runs, unless `HW_REQUIRE_CURRENT_IMAGE=1` is set: then anything but a
current image exits 1 without running anything. When it can't tell, say so on
the ticket rather than guessing. A `tests/hw/` test that skips for a missing tool usually
means the image is stale.

#### Optional: a FIDO2 SSH credential for the FIDO2 tests

This is outside the test suite, and nobody is expected to do it. Without the
credential, the FIDO2 tests skip, and that is the normal result (see
[Touch is never tested](#touch-is-never-tested)).

`tests/hw/fido2_ssh_restore_sign.sh` restores a resident FIDO2 SSH key with
`sca security_key fido2_ssh restore` and signs with it (`fido2_git.sh` and
`fido2_credentials.sh` use the same key). A YubiKey asks for a touch to create
any FIDO2 credential, even with `-O no-touch-required`, so anyone who wants
the credential anyway creates it by hand, with only the test key plugged in:

```bash
ykman --device 38263298 fido access change-pin --new-pin 123456   # only if no FIDO2 PIN is set
ssh-keygen -t ed25519-sk -O resident -O no-touch-required -O application=ssh:sca-hwtest -N '' -f /tmp/hwtest
rm /tmp/hwtest /tmp/hwtest.pub   # the test only needs the credential on the key
```

The test checks for the credential first, with `ykman fido credentials list`
(the PIN, but no touch), and skips without it. No test creates,
deletes or resets FIDO2 credentials, or changes the FIDO2 PIN once one is set. `ssh-keygen -K`
restores every key with the user-presence flag set, whatever it was created
with, so the test signs with a copy that has the flag cleared, and checks that
the signature's own flags say nobody touched the key. What needs a touch is
not tested at all: see [Touch is never tested](#touch-is-never-tested).

When a check can run on the test key, write a `tests/hw/` test and run it
through the broker rather than sending the ticket to `human-qa`, and give QA
the command to rerun it. If `yubikey-fixture status` can't reach the broker,
say so on the ticket. Checks that still need a person are listed in the
fixture README under "What still needs a person".

### Integration tests

`make check` stubs `sudo`, `wget` and the ISO tools, so a green `make check`
does **not** mean the SCA USB stick builds. That is only shown by the
integration tests in `tests/integration/`, which `make check` never runs.
They need the network:

| Guarantee | `make check` | `make check-ubuntu-key` | `make integration` |
|-----------|:---:|:---:|:---:|
| The right commands are attempted (`mount`, `xorriso`, `apt-get`, ...) | ✓ | | |
| Error paths that need a tool to fail, e.g. the failed ISO mount message | ✓ | | |
| The signature and checksum logic, against fixtures | ✓ | | |
| The live Ubuntu `SHA256SUMS` is signed by the pinned key, and the manual `gpgv` check in `docs/air-gapped-operations.md` works | | ✓ | ✓ |
| The image really builds from a real Ubuntu ISO, keeps its boot setup and carries sca and the offline packages | | | ✓ |
| A rebuild with the Ubuntu release servers unreachable uses the cached ISO and `SHA256SUMS` (the apt archive is still used) | | | ✓ |
| A tampered local ISO stops the build before anything is mounted | | | ✓ |
| The documented `sha256sum -c` check passes on the cached ISO | | | ✓ |
| The air-gapped test image boots headless in QEMU and `sca test` passes, guest checks included | | | ✓ (needs `/dev/kvm`) |

- `make check-ubuntu-key` downloads a few kilobytes from `releases.ubuntu.com`
  and needs `wget`, `gpg` and `gpgv`. No ISO, no `sudo`. It is the check that
  fails first if Ubuntu ever re-signs with another key.
- `make integration` needs Docker with `--privileged` (loop mounts), the
  network and about 20 GB of disk. It runs `tests/integration/sca_usb_stick.sh`
  in an `ubuntu:<version>` container, as a non-root user with `sudo`. The ISO
  and its `SHA256SUMS` pair are kept between runs in the Docker volume
  `sca-integration-downloads` (set `SCA_INTEGRATION_CACHE` to use another), so
  only the first run downloads the ~6 GB ISO. A privileged container is root on
  the host: run it only on code you trust, never on pull requests.
- Its last scenario, E, runs `sca test`, which builds the test image (another
  ~6 GB) and boots it in QEMU. It needs `/dev/kvm` in the container; without it
  E prints `SKIP` and is not counted as a failure.
- `make check-armbian-image` checks the pinned image of each Armbian board
  against what its publisher records: for the ROCK64, the GitHub releases API
  record of the asset; for `uefi-arm64`, the size of the file on
  `dl.armbian.com` and the `.sha` published next to it. It fails if an image is
  gone or its size or sha256 is no longer the pinned one. It needs `wget` and
  `jq`, and downloads no image.
- `make check-appliance` boots the appliance image under QEMU, see below.

These are meant for a scheduled or manually started CI job on the self-hosted
runner, not for every pull request.

`make check` runs the software-key OpenPGP tests
(`tests/test_security_key_openpgp_*.sh`) with whatever gpg is on `PATH`, and parts
of them skip without one. `make check-gnupg` runs them under each GnuPG release
sca supports: 2.2 (`debian:bookworm`) and 2.4 (`debian:trixie`), one
unprivileged Docker container each, as a normal user. It needs Docker and the
network (the images, and `gnupg make git` from apt every run); no
`--privileged`, volumes or YubiKey. It prints `PASS`/`FAIL` per test and image
with the GnuPG version, and fails if a test fails, skips for lack of gpg or
gives no result. `make check-gnupg GNUPG_IMAGES=debian:bookworm` runs one image.
Run it after changing an `openpgp_*` command.

#### `make check-appliance`: the appliance image under QEMU

`make check-appliance` builds `sca init sca_usb_stick --yubikey-support --board
uefi-arm64` in the privileged container of `make integration` (so the image
carries this tree's sca, never `~/bin/sca`, and `~/.sca` is not touched), boots
a throwaway copy of it headless in `qemu-system-aarch64 -M virt` with no
outside network, and prints one `PASS`, `FAIL` or `SKIP` line per check. It
exits 1 if any check fails, 2 if the run could not be set up. Run it when QA
asks for it, or when a change touches the appliance image build
(`src/init/sca_usb_stick/`) or `src/appliance/`.

- **Needs** `qemu-system-arm` and `qemu-efi-aarch64`
  (`sudo apt install qemu-system-arm qemu-efi-aarch64`; without them it fails
  at once, naming both), `e2fsprogs` and `openssh-client`, Docker with
  `--privileged`, and the network. It changes the copy with `debugfs`, so it
  needs no `sudo`, loop device or mount on the host.
- **Takes minutes:** an arm64 guest on an x86_64 host runs without KVM. The
  first run also downloads the ~1 GB Armbian image, kept in the Docker volume
  `sca-check-appliance-downloads` (`SCA_APPLIANCE_CACHE`); the built image is
  kept in `build/appliance/`.
- `APPLIANCE_IMAGE=<.sca.img>` boots an image you built instead of building
  one, e.g. the image of a branch under QA. It is copied, never changed.
- `APPLIANCE_FAULT=wizard` (Armbian's first-login wizard armed again) or
  `APPLIANCE_FAULT=local-rtc` (`LOCAL` in `/etc/adjtime`) breaks the copy before
  boot. The run must then fail, naming the checks that caught it: a check that
  cannot fail proves nothing.
- The guest, its disk copy, the test SSH key and the root password it sets are
  removed afterwards, also after a failure or Ctrl-C.

`uefi-arm64` is **a second platform, not an emulated ROCK64**: QEMU cannot boot
the ROCK64 image (Rockchip bootloader, `rockchip64` kernel, RK3328 boot ROM).
It boots Armbian's generic arm64 UEFI image with the same sca layer and
appliance settings. So a green run shows the image's software is right on
arm64, and **a green run is not a verified ROCK64**:

| Checked by `make check-appliance` | Still needs the ROCK64 |
|---|---|
| No first-login wizard: no `/root/.not_logged_in_yet`, no root autologin, no wizard, locale list or `tzselect` on the console (#242) | Bootloader placement and boot order |
| No network wait at boot: the `*-wait-online` units masked or absent (#242) | eMMC shadowing a rescue microSD (#111) |
| `timedatectl`: `RTC in local TZ: no` (#241); the time zone and locale fixed in the image | The 2-pin eMMC disable header and recovery |
| sca installs from the bundled arm64 packages at the first login | The DS3231 overlay as `rtc0` (QEMU's clock is `rtc-efi`) |
| `sca appliance verify` passes, detecting the `uefi-arm64` profile, and fails its own row on each fault injected in the running guest (`rtc time`, `hwclock`, `firstboot`, where this sca has the row) | Power-cut behaviour: verify's `power cut` row is `skipped` on the one boot, and reported as not checked |
| | The CA flow end to end on arm64 (not checked yet) |

## Moving the pinned ROCK64 image

`sca init sca_usb_stick --board rock64` uses only the Armbian image pinned in
`get_sca_usb_stick_board_field` (`src/init/sca_usb_stick/init_sca_usb_stick.sh`),
never a "latest" one. Armbian signs none of these images, so moving the pin is
a reviewed change that records how the new image was checked:

1. Pick the release tag and the `.img.xz` file on
   `https://github.com/armbian/community/releases`, download it, and run
   `sha256sum`, `stat -c %s` and `xz -t` on it.
2. Compare the size and sha256 with the asset's record:
   `gh api repos/armbian/community/releases/tags/<tag> -q '.assets[] | select(.name=="<file>") | {size, digest}'`.
3. Update `image_release`, `image_file`, `image_size` and `image_sha256`, and
   the comment above them: who checked it, when, and the ticket.
4. Update `base_image` and `base_image_check` in
   `src/appliance/platforms/rock64.conf`, the section "The microSD image and its
   integrity" in `docs/usb-boot-on-arm.md`, the image names in
   `src/init/sca_usb_stick/help/`, then `make docs`.
5. Run `make check` and `make check-armbian-image`.

## Code Style

- Shell scripts should pass `shellcheck`
- Use meaningful variable names
- Add comments for complex logic
- Use `log_detailed` for debug logging
- Use `error "message" exit_code` for errors
- Follow existing patterns in the codebase

## Documentation

- The command reference (`docs/commands.md`, `docs/commands/`) is generated from
  the help files: don't edit it by hand. Change `src/**/help/*`, then run
  `make docs` and commit the result (`make docs-check` tells you if you forgot)
- Update the Claude Code skill (`.claude/skills/sca-cskill/`) to reflect command changes
- Add examples for new features
- Keep the README.md current. Its Commands table must name every command
  (`make docs-check` checks the names, not the descriptions)

## Areas for Contribution

- **Certificate revocation** - CRL generation and management
- **Shell completions** - Zsh, Fish support
- **Documentation** - Tutorials, examples, translations
- **Testing** - More test coverage

## Questions?

Open an issue for questions or discussion.
