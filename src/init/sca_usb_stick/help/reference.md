Creates a bootable Ubuntu live USB with sca pre-installed for air-gapped root CA operations.

**Ubuntu version:** `26.04-resolute` only (the default). The image is built on an
x86_64 Ubuntu 26.04 host only; any other version id or host fails with an error. The
stick bundles OpenSSL 3.5, pkcs11-provider 1.2, OpenSC 0.27, pcscd/libccid,
yubico-piv-tool and ykcs11 2.7, yubikey-manager 5.8, and GnuPG with scdaemon
2.4, all from the Ubuntu 26.04 archive. See
[Tools on the stick](../air-gapped-operations.md#tools-on-the-stick).

**The sca on the stick:** the stick ships the sca you run the command with,
byte for byte, wherever it lives (`~/bin/sca`, `build/sca.sh`, another install),
and generates its bash completion from it. `~/bin/sca` is not read, so an older
copy there never reaches the image. The build fails if the copy on the stick
differs from the running sca, or cannot run `sca appliance verify`. If the
running sca is not a readable file (e.g. `bash <(curl ...)`), the command fails
before downloading anything. The host's own completion (`make deploy`'s
`$(COMPLETION_DIR)/sca`, `sca install`'s `~/bin/sca_completion`) is not used by
the stick.

**What the image records:** `/opt/sca/build-info` on the image holds the
shipped sca's version (`sca_version`, as `sca version` prints it), commit
(`sca_commit`, with `-dirty` if the tree had uncommitted changes) and commit
date, its sha256 and when the image was built
(`image_built`, UTC). `sca appliance info` shows it on the running appliance.

**YubiKey tools on ARM boards:** `-y` is always on for a board other than `pc`:
the appliance keeps its CA keys on a YubiKey, and without `ykman` it cannot
bring up its own sub-CA.

**Reusing a built image:** an existing image is reused only if its
`<image>.options` file matches the `-y`, `-i` and `-x` options requested;
otherwise the command fails (see the syntax above). To build a new one, remove
both files:

```bash
rm -f ~/.sca/downloads/ubuntu-26.04.1-desktop-amd64.sca.iso{,.options}
```

**Example:**

```bash
# Create USB image with YubiKey support
sca init sca_usb_stick --yubikey-support

# Write to USB (replace sdX with your device)
sudo dd bs=4M if=~/.sca/downloads/ubuntu-26.04.1-desktop-amd64.sca.iso of=/dev/sdX conv=fdatasync
```

**ARM boards:** `--board rock64` builds the image for a PINE64 ROCK64 from
one Armbian minimal image of the same Ubuntu release, pinned in sca. Armbian
publishes no checksum and no signature for it, so sca pins its size and sha256
and checks both on every run, also for a copy already in `~/.sca/downloads/`:
any other file stops the command. The pin is trust on first use, see
[USB Boot on ARM](../usb-boot-on-arm.md#the-microsd-image-and-its-integrity).
The image boots from a microSD card as written; booting it from a USB stick needs
U-Boot in the board's SPI flash first, see
[USB Boot on ARM](../usb-boot-on-arm.md). The image also gets the appliance
settings of [the air-gapped appliance](../air-gapped-appliance.md):
the DS3231 RTC brought up as the `rock64` platform profile says (I2C0 enabled,
and the overlay that makes it `rtc0`, compiled on the build host with `dtc`),
`fake-hwclock` masked, a persistent journal, `armbian-ramlog` disabled and the
RTC kept in UTC.
After the first boot, set the clock once and run `sudo sca appliance verify`:
see [Required setup steps](../air-gapped-appliance.md#required-setup-steps-set-the-clock-once-then-verify).
`--test-image` and `--include-apt-mirror` are not supported with it.

```bash
# Create the ROCK64 image with YubiKey support
sca init sca_usb_stick --yubikey-support --board rock64

# Write it to a microSD card (replace sdX with your card's device)
sudo dd bs=4M if=~/.sca/downloads/Armbian_community_26.11.0-trunk.137_Rock64_resolute_current_6.18.64_minimal.sca.img of=/dev/sdX conv=fdatasync
```

**Writing the image with sca:** `--write <device>` writes the image once it is
built and reads it back to check it, instead of printing the `dd` command. It
writes a USB stick, or a microSD card or eMMC module in a USB reader; the image
is the same for all three. sca never picks the device, and refuses a
partition, a disk of the running system, a disk neither removable nor on USB,
a mounted disk (printing the `umount` to run) and a disk smaller than the
image. It shows the disk's model, size, serial and contents and writes only
once you type the disk's device name. A ROCK64 boots an eMMC module before
microSD, see [Boot from an eMMC module](../usb-boot-on-arm.md#8-boot-from-an-emmc-module).

```bash
# Build the ROCK64 image and write it to an eMMC module in a USB reader
# (replace sdX with the module's device)
sca init sca_usb_stick --board rock64 --write /dev/sdX
```

See [Air-Gapped Operations](../air-gapped-operations.md) for complete workflow documentation.
