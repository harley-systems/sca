# The Air-Gapped CA Appliance

[← Back to README](../README.md) · [Air-Gapped Operations](air-gapped-operations.md)

`sca init sca_usb_stick` builds the boot media for an offline CA. This page
describes the machine that media is meant for: a small, battery-powered,
radio-less ARM board with the CA keys on a YubiKey and the CA bookkeeping on
encrypted storage. It records what to buy, how it fits together and why each
choice was made, so that you can build the same appliance, or make a different
choice knowingly.

> **Prices and stock.** The prices below were found in **2026-10**. Check them,
> and check stock, before you order. Pine64 stock in particular moves.

**Contents**

1. [Board revisions](#1-board-revisions)
2. [Design decisions](#2-design-decisions)
3. [Bill of materials](#3-bill-of-materials)
4. [Assembly and details](#4-assembly-and-details)
5. [Checking the appliance: `sca appliance verify`](#5-checking-the-appliance-sca-appliance-verify)

## 1. Board revisions

The reference board is a **PINE64 ROCK64 v2.0** (4 GB, RK3328). Some guidance
on this page differs by revision. The revision is printed on the board's
silkscreen.

| Topic | v2.0 | Rev3 (v3.0) |
|-------|------|-------------|
| RTC battery | No connector, no crystal or battery provision. Use a DS3231 ([2.4](#24-the-clock)) | Has an RTC battery connector; the Pine64 CR2032 holder fits |
| SPI flash, USB boot | 16 MB SPI confirmed present and readable; see [USB Boot on ARM](usb-boot-on-arm.md) | Expected to work the same way, **not verified**; see [USB Boot on ARM](usb-boot-on-arm.md#2-board-revisions) |
| Power input | 3.5 x 1.35 mm barrel jack, 5 V; no USB-C | Not covered here |

Early v1.x boards are not covered.

## 2. Design decisions

Each decision below had an alternative. Both are stated so that you can make
the trade yourself.

### 2.1 No radios

**Chosen: a ROCK64.** It has no WiFi and no Bluetooth hardware. The air gap is
then "this device has no wireless hardware", not "I trust that the radios are
off".

**Alternative: a Raspberry Pi.** It is far easier to buy, and it boots from USB
natively, without the SPI step in [USB Boot on ARM](usb-boot-on-arm.md). But it
has WiFi and Bluetooth on board. You can disable both in firmware, in
`config.txt`:

```
dtoverlay=disable-wifi
dtoverlay=disable-bt
```

The radios are then switched off, but they are still physically present, and
the air gap depends on that configuration staying in place.

| | ROCK64 | Raspberry Pi |
|---|---|---|
| Radios | None | Present, disabled in firmware |
| Availability | Limited; Pine64 stock moves | Widely available |
| USB boot | Needs U-Boot in SPI flash first | Native |
| Gives up | Easy sourcing and easy USB boot | A hardware-level air gap |

### 2.2 Keys in hardware, bookkeeping on disk

**Chosen: CA keys on the YubiKey, CA state on persistent storage.** The CA
private keys never leave the YubiKey. But a CA must also keep its bookkeeping
between sessions. Under `~/.sca/keys/<name>/`, for the CA and each sub-CA:

| File | What it is |
|------|------------|
| `*-db.txt` | The certificate index: every certificate issued |
| `*-srl.txt` | The certificate serial counter |
| `*-crl-srl.txt` | The CRL number counter |

Losing the serial counter means issuing a serial number twice. Duplicate
serials break revocation: a CRL entry then revokes the wrong certificate, or
two.

**Alternative: a purely amnesiac live boot**, where nothing survives power-off.
That is the right property for secrets, but not for a CA: its index and
counters would vanish with every session. So the appliance needs persistent
storage. Amnesia alone is not enough.

### 2.3 Encrypted storage, unlocked per session

**Chosen: LUKS on the partition that holds `~/.sca`, unlocked per session.**
sca keeps the YubiKey PIN, PUK and management key as cleartext files:

- `private/*-yubikey-pin.txt`
- `private/*-yubikey-puk.txt`
- `private/*-yubikey-key.txt`

On an amnesiac boot they vanish with the session. On a persistent disk they do
not, so that disk must be encrypted. Unlock it when you start a CA session and
lock it when you finish, rather than at boot:

```bash
sudo cryptsetup open /dev/<partition> sca
sudo mount /dev/mapper/sca ~/.sca
# ... CA work ...
sudo umount ~/.sca
sudo cryptsetup close sca
```

**Alternatives:** an unencrypted persistent partition leaves the PIN, PUK and
management key readable by anyone who takes the storage out of the case.
Unlocking at boot keeps the volume open for as long as the board runs, which is
longer than any CA operation needs.

### 2.4 The clock

**Chosen: a DS3231 RTC module on the I2C header** (on v2.0).

The ROCK64 v2.0 has no battery-backed RTC. The kernel does see `rk808-rtc`,
the clock in the RK805 PMIC, but the board has no crystal and no battery
provision to keep it running without power. The RTC battery connector is
documented for **Rev3 only**, so the Pine64 CR2032 holder does not fit a v2.0.

**Alternative: Armbian's `fake-hwclock`.** It restores the time of the last
shutdown at boot, so dates come back plausible but stale. For a CA, which
stamps validity periods into every certificate, a plausible but wrong clock is
arguably more dangerous than an obviously wrong one: nobody notices it. Worse,
its `load` can also move the clock **backwards**, over a correct RTC. Armbian
installs and enables it by default, so once the RTC is in, it must be masked;
see [The DS3231 RTC](#41-the-ds3231-rtc).

The DS3231 datasheet gives an accuracy of about 2 ppm, roughly a minute a year.
That figure has **not been measured** on this appliance: what has been verified
is that it keeps correct time across a power cut. See
[The DS3231 RTC](#41-the-ds3231-rtc). On a Rev3 board, the on-board RTC with
the Pine64 CR2032 holder is the alternative.

Whatever the clock, check the date before you sign anything:

```bash
date -u
```

**The RTC holds UTC, never local time.** The kernel reads the RTC as UTC at
boot, before any time zone is known, and an RTC in local time cannot record
which side of a daylight saving change it was set on, so the clock moves by an
hour twice a year. The image built by `sca init sca_usb_stick --board rock64`
ships `/etc/adjtime` with `UTC` for this. The time zone is only a display
setting (`timedatectl set-timezone`) and does not change what the RTC holds.
The clock is set once, at commissioning: see
[Setting the clock](#47-setting-the-clock).

**When the clock cannot be trusted: refuse to sign, with no override.**
(Decided in [#241](https://github.com/harley-systems/sca/issues/241).) This is
an offline appliance, so the RTC is the only time source it will ever have, and
every certificate's `notBefore`/`notAfter`, every CRL's
`thisUpdate`/`nextUpdate` and every entry in the CA database comes from it. A
backdated certificate is worse than a delayed one, and the fix, setting the
clock, takes a minute. The clock is provably wrong when:

- `rtc0`'s time cannot be read: the DS3231 lost its time, after a flat cell or
  a module that sat unpowered, or was never set;
- the time is before the date of the source the running sca was built from;
- the time is before the newest entry the CA has already issued.

A clock that is wrong but plausible, a few minutes stale, cannot be detected
from inside the box. For that, the `rtc time` and `power cut` rows of
[`sca appliance verify`](#5-checking-the-appliance-sca-appliance-verify) are
the loud warning, and setting the clock at commissioning is the control.

Today the signing commands (`create crt`, `create crl`, `revoke`, `approve`)
refuse in the third case: when the clock is earlier than the signing CA's newest
certificate or CRL. `sca appliance verify` detects the first two cases and fails
its `rtc time` row. Making the signing commands refuse in those two cases as
well is a follow-up: until then, run `sca appliance verify` before every
ceremony and do not sign if it fails. A clock that is only a little behind can
pass all of these checks, so look at it every time.

### 2.5 Off, not asleep

**Chosen: power off between sessions.**

**Alternative: suspend to RAM.** It is unreliable on these boards. It is also
not wanted: a suspended device keeps its RAM, including anything a CA session
left there. A powered-off device holds nothing in RAM, which is the right
property for a CA used in short sessions.

### 2.6 Battery outside the case

**Chosen: a USB power bank next to the case, not inside it.**

**Alternative: a lithium cell inside the case.** The aluminium case is designed
to conduct the SoC's heat into its walls. Sealing a lithium cell in there is a
bad idea. Outside, the bank can also be charged or swapped without opening
anything.

## 3. Bill of materials

Prices as found in **2026-10**. Verify prices and stock before ordering.

| Part | Source | Price | Note |
|------|--------|-------|------|
| ROCK64 v2.0, 4 GB, RK3328 | — | — | The reference board; 85 x 56 x 18.8 mm |
| eMMC module, 16 GB | pine64.com | $15.95 | 8 GB $11.95, 32 GB $24.95. Buy **Pine64's own**: Odroid and Radxa modules look alike and are not pin-compatible |
| ROCK64 Premium Aluminum Casing | pine64.com | $12.99 | Finned lid with a thermal pad onto the SoC, microSD cutout in the end panel; approx. 92 x 61 x 27 mm |
| DS3231 RTC module (ZS-042) | AliExpress | approx. ILS 6.25 | 39 x 23 x 14 mm; datasheet 2 ppm (about 1 min/year), not measured |
| CR2032 cell | Local | A few ILS | **Buy it separately.** Listings saying "with battery CR2032" usually mean the holder |
| microSD card, 4 GB or more | **A local shop that takes returns** | — | Counterfeit and worn cards are common; test with `f3write`/`f3read` before trusting one |
| F-F Dupont jumper wires | AliExpress | approx. ILS 5-10 | Buy the 40-way ribbon |
| USB-C to 3.5 x 1.35 mm barrel cable, 5 V PD | AliExpress | — | The ROCK64 jack is 3.5 x 1.35 mm, centre-positive; there is no USB-C on v2.0 |
| USB power bank with USB-C output | — | — | 72 x 61 x 27 mm in the reference build |
| 3.3 V USB-TTL serial adapter | AliExpress | — | Optional, for bring-up. **3.3 V only**: 5 V can damage the SoC |
| eMMC-to-microSD carrier | pine64.com | — | Optional, for writing the eMMC from another machine. Maskrom over the OTG port is an alternative, see [#111](https://github.com/harley-systems/sca/issues/111) |

A YubiKey is needed too; see [YubiKey Setup](yubikey.md).

## 4. Assembly and details

### 4.1 The DS3231 RTC

**On an image built with `sca init sca_usb_stick --board rock64`, the software
side is done by the build**: it enables I2C0, installs the alias overlay below
as `/boot/overlay-user/ds3231.dtbo` (`user_overlays=ds3231`) and masks
`fake-hwclock`. What is left is the [wiring](#wiring), [the cell](#the-cell)
and the [required setup steps](#required-setup-steps-set-the-clock-once-then-verify),
which no build can do for you.

The steps below are in the order you do them on a **hand-built** system; on
the built image they explain what the build did. Several of them are traps
that leave no useful error message; each is headed by what you see when you
hit it.

#### Wiring

Connect the module to the ROCK64's Pi-2 header. Pin 1 is the one nearest the
RK3328, and all four wires go on the **odd row**:

| DS3231 pin | ROCK64 header pin |
|------------|-------------------|
| VCC | **1 (3.3 V)** |
| SDA | 3 |
| SCL | 5 |
| GND | 9 |
| 32K, SQW | Not connected |

**Use 3.3 V, not 5 V.** Pins 2 and 4 are 5 V, and they are on the other row.
The module's own 4.7 kΩ pull-ups tie SDA and SCL to whatever VCC is, so VCC on
pin 2 or 4 would drive 5 V into the RK3328's 3.3 V I2C pins. With all four
wires on the odd row, VCC cannot reach 5 V. On the reference build the module's
spare VCC/GND holes measured **3.32 V**.

**The module does not fit on the header inside the case.** The header is
8.5 mm tall and the module 14 mm, against roughly 20 mm of clearance under the
lid. Mount the module flat and connect it with soldered wires instead.

![A DS3231 ZS-042 module wired to the Pi-2 header of a ROCK64 board](photos/rock64-ds3231-wiring.jpg)

*Bring-up on the bench, with jumper wires: the pins are the ones in the table
above, and the module is sitting on the board rather than mounted. In the case
it goes flat, on soldered wires, as the paragraph above says.*

#### The cell

The ZS-042 carries a trickle charger (a diode and a `201` resistor) meant for a
rechargeable LIR2032. Charging a non-rechargeable CR2032 is the usual warning
about this module, so it was measured: with the holder empty and the board
powered, the charge node read **3.00 V** against a 3.32 V rail. A fresh CR2032
sits at about 3.2 V, above that node, so the charge path is reverse-biased and
no current flows. **On 3.3 V an ordinary CR2032 is safe, and no rework is
needed.**

**On 5 V it is not**: the same module then charges the cell, which is why the
warning exists. A LIR2032 is the wrong choice here for the same reason the
CR2032 is safe: a 3.00 V node can never charge a 3.6 V cell.

![The underside of a DS3231 ZS-042 module, showing its empty CR2032 coin cell holder](photos/rock64-ds3231-cell.jpg)

*The underside of the same module, where the cell goes. The holder is empty
here, which is the condition the 3.00 V above was measured in. The four unused
pads along the top edge are the module's second SCL/SDA/VCC/GND header — the
spare VCC/GND holes that read 3.32 V.*

#### Module invisible, no error: enable I2C0

Header pins 3 and 5 are **I2C0** (`i2c@ff150000`, GPIO2_D0/GPIO2_D1), not I2C1,
and I2C0 is **disabled by default**. A correctly wired module is simply
invisible:

```
i2c@ff150000  status=disabled   i2c0, GPIO2_D0/GPIO2_D1  <- header pins 5/3
i2c@ff160000  status=okay       i2c1, GPIO2_A4/GPIO2_A5  <- header pins 28/27
```

Enable it in `/boot/armbianEnv.txt`, then reboot:

```
overlays=i2c0
```

The value is the name of Armbian's overlay file without the image's
`overlay_prefix`: with `overlay_prefix=rockchip-rk3328`, as on
`26.11.0-trunk.137`, `overlays=i2c0` loads
`/boot/dtb/rockchip/overlay/rockchip-rk3328-i2c0.dtbo`. Check that the file
exists: U-Boot **silently ignores** an overlay it cannot find. Older images
named it `rk3328-i2c0`. The build checks the file is in the image, and fails
if it is not.

Armbian's own `README.rockchip-overlays` confirms `I2C0 pins (SCL, SDA):
GPIO2_D0, GPIO2_D1`. Then check the bus (`i2cdetect` is in the `i2c-tools`
package):

```bash
sudo i2cdetect -y 0
```

It should show `68`, the DS3231, and `57`, the module's AT24C32 EEPROM. The
`rtc_ds1307` driver is **built into** this kernel, so there is nothing to
install.

> **Do not move the module to pins 27/28.** When it does not show up on 3/5,
> the enabled bus, `i2c-1`, looks like the easy fix. It would work, but `i2c-1`
> is the **PMIC bus**: it carries the `rk805` PMIC at `0x18`. That puts a
> third-party module on the power-management bus of a device meant to sit
> unattended in a safe. Enable I2C0 instead.

#### RTC registered but ignored: the overlay

Without a device-tree alias, everything looks right and the DS3231 is still
not used. The PMIC probes first and takes `rtc0`, so the DS3231 lands on
`rtc1`, and the kernel sets the system time at boot from `rtc0`, the
batteryless PMIC clock. Check with:

```bash
for r in /sys/class/rtc/rtc*; do echo "$(basename "$r") -> $(cat "$r/name")  hctosys=$(cat "$r/hctosys")"; done
```

```
rtc0 -> rk808-rtc           hctosys=1   <- no battery
rtc1 -> rtc-ds1307 0-0068   hctosys=0   <- the one with the battery
```

This overlay declares the DS3231 and fixes the ordering. Save it as
`rock64-ds3231.dts`:

```dts
/dts-v1/;
/plugin/;

/ {
	fragment@0 {
		target = <&i2c0>;
		__overlay__ {
			#address-cells = <1>;
			#size-cells = <0>;
			status = "okay";

			rtc@68 {
				compatible = "maxim,ds3231";
				reg = <0x68>;
				status = "okay";
			};
		};
	};

	fragment@1 {
		target-path = "/aliases";
		__overlay__ {
			rtc0 = "/i2c@ff150000/rtc@68";
			rtc1 = "/i2c@ff160000/pmic@18";
		};
	};
};
```

Install it with `armbian-add-overlay`, which is already on the image, then
reboot:

```bash
sudo armbian-add-overlay rock64-ds3231.dts
sudo reboot
```

**The aliases are literal paths, not `&label` references, on purpose.** Path
fixups are not applied to `/aliases` entries in an overlay, so a reference
there silently resolves wrong. The paths are those of the RK3328 v2.0 device
tree on the kernel below.

`trickle-resistor-ohms` is **deliberately omitted**, so the DS3231's internal
charger also stays off.

After the reboot, the same check shows:

```
rtc0 -> rtc-ds1307 0-0068  hctosys=1
```

#### Clock walks backwards at boot: remove `fake-hwclock`

With the RTC working, the kernel reads it correctly and then
`fake-hwclock-load.service` overwrites it with a stale saved value:

```
[14.331]  kernel: rtc-ds1307 0-0068: setting system clock to 2026-11-06T12:23:29 UTC
[14.396]  Starting fake-hwclock-load.service - Restore the current clock...
[15.078]  systemd-timesyncd: System clock time advanced to recorded timestamp: 14:15:10 IST
```

The RTC's 12:23 UTC is 14:23 IST. `fake-hwclock` stepped the clock back from
there; `systemd-timesyncd` then moved it forward to its own recorded timestamp,
14:15 IST, which was still behind. timesyncd's restore only moves the clock
forward and is not the problem; leave it alone.

The cause is in `/usr/sbin/fake-hwclock` line 59, package
`fake-hwclock 0.14build1`:

```sh
if [ "$FORCE"x = "false"x ] || [ $NOW_SEC -le $SAVED_SEC ] ; then
    date -u -s "$SAVED"
```

`FORCE=false` by default, so the first clause is always true and `load` sets
the clock unconditionally, backwards included. The refusal branch is only
reachable when `force` *is* passed: the exact inverse of its own message and
of the man page ("Otherwise it will only move it forwards"). This is
[Debian #1093227](https://bugs.debian.org/cgi-bin/bugreport.cgi?bug=1093227),
filed 2025-01 and still present.

For a CA this is not cosmetic: a clock walked backwards at every boot puts
**wrong `notBefore` dates on everything the CA issues**. `fake-hwclock` exists
for boards with no RTC; once there is one, it must go:

```bash
sudo systemctl disable --now fake-hwclock-save.timer fake-hwclock-save.service fake-hwclock-load.service
sudo systemctl mask fake-hwclock-load.service fake-hwclock-save.service fake-hwclock-save.timer
```

#### RTC present but no time: set it once

With the bus and the overlay in place, a DS3231 that has ever lost its backup
power, including a new module, still gives no time. Its oscillator-stop flag
is latched, and until the time is written once the driver refuses to read it:

```
rtc-ds1307 0-0068: SET TIME!
rtc-ds1307 0-0068: hctosys: unable to read the hardware clock
```

and `timedatectl` shows `RTC time: n/a`. The appliance then has **no** usable
clock, not a correct one. The remedy is the one-time set in the
[required setup steps](#required-setup-steps-set-the-clock-once-then-verify).
It works offline: `timedatectl set-time` writes the RTC even while
`System clock synchronized: no`.

#### Required setup steps: set the clock once, then verify

No build can know the time the appliance is first powered on at, and an
air-gapped appliance has no NTP. So on the first boot, **before the enclosure
is closed**:

1. Check that the RTC keeps UTC. `timedatectl` must show
   `RTC in local TZ: no`, as an image built by `sca init sca_usb_stick` sets
   it; if it shows `yes`, run `sudo timedatectl set-local-rtc 0` first, or the
   RTC is written in local time and the clock moves by the timezone offset at
   every boot.
2. Set the clock once, in UTC, from a trusted clock, as
   [Setting the clock](#47-setting-the-clock) describes:

   ```bash
   sudo timedatectl set-time 'YYYY-MM-DD HH:MM:SS UTC'
   ```

3. Reboot, so that the kernel takes the time from the RTC:

   ```bash
   sudo reboot
   ```

4. Run [`sudo sca appliance verify`](#5-checking-the-appliance-sca-appliance-verify).
   Every row must pass. Setup is not finished until it does: the `rtc` row
   fails until the clock has been set and the board rebooted, and names which
   of the two is missing.

Then do the acceptance test below.

#### Acceptance test

1. Power the board off and leave it off for a while.
2. **Disconnect the network**, so nothing can set the clock but the RTC.
3. Boot, and before reconnecting anything, run:

   ```bash
   date -u
   ```

**Result, 2026-11-06:** the time was correct after the power cut. That is all
that was verified: the RTC survived a power cut with no network. Its drift
over weeks or months has not been measured.

#### Tested on

- Board: PINE64 ROCK64 v2.0 (silkscreen `ROCK64_V2.0 2017-0713`).
- OS: Armbian `26.11.0-trunk.108`, kernel `6.18.57-current-rockchip64`.
- Module: ZS-042 (`DS3231SN` + `AT24C32`, silkscreen `V858`), with a CR2032.
- Date: 2026-11-06.

This procedure is verified on **v2.0 only**. Rev3 has its own RTC battery
connector ([1](#1-board-revisions)), and nothing here was tried on it.

### 4.2 Serial console

For bring-up and debugging, connect a 3.3 V USB-TTL adapter to UART2:

| ROCK64 header pin | Signal | Adapter |
|-------------------|--------|---------|
| 6 | GND | GND |
| 8 | TX | RX |
| 10 | RX | TX |

The speed is **1500000 baud**, not 115200. A wrong speed is the usual reason
people see garbage and blame the cable. See
[USB Boot on ARM](usb-boot-on-arm.md#3-serial-console) for adapters that
manage that speed and the terminal commands.

### 4.3 Boot order

The RK3328 boot ROM reads **eMMC, then SPI, then SD**, then falls into USB OTG
download mode (maskrom). Maskrom is for writing to the board from a host, not
for booting it.

> **Not confirmed on hardware.** [USB Boot on ARM](usb-boot-on-arm.md#1-why-usb-boot-needs-spi)
> describes SPI as read first, ahead of eMMC. Neither order has been recorded
> from a real board's serial console yet. Booting a rescue microSD past a
> bootable eMMC, below, works either way while SPI is blank.

The board has a **2-pin eMMC disable header**. Close it with a jumper at
power-on and the boot ROM skips the eMMC, so you can boot a rescue microSD
card past a bootable eMMC without unplugging the module. Open it again once
the board has booted if you need the eMMC.

Booting from a USB stick needs U-Boot in SPI flash. That procedure is in
[USB Boot on ARM](usb-boot-on-arm.md).

### 4.4 Power

| Load | Draw |
|------|------|
| ROCK64, idle | Roughly 2-3 W |
| YubiKey | About 0.25 W |

A 10000 mAh power bank gives around 31 Wh usable, so eight to ten hours of
running. A CA session takes minutes, so that is dozens of sessions per charge.

### 4.5 Assembled size

The case and the power bank stacked come to about **92 x 61 x 54 mm**: roughly
a deck of cards in footprint, and three decks thick.

![The assembled appliance: a ROCK64 in its closed Pine64 case, with power, HDMI and USB cables attached](photos/appliance-assembled.jpg)

*The assembled appliance, closed, with the three cables it is used over: the
angled barrel connector is power, and the HDMI and the USB-C go to a monitor
and to a hub with a keyboard and a mouse — together, the console. There is no
network cable, and in service there is none.*

### 4.6 Persistent journal

**Symptom:** however many times the board has booted, the journal only knows
the current boot:

```
$ journalctl --list-boots
IDX BOOT ID                          FIRST ENTRY                  LAST ENTRY
  0 483669c3b8af44df89719a173c6beb07 Fri 2026-11-06 14:47:44 IST  Fri 2026-11-06 15:12:03 IST
```

**Cause:** Armbian sets `Storage=volatile` in `/etc/systemd/journald.conf`, so
journald keeps the journal in `/run/log/journal`, in RAM, and it is gone at
every power-off. `/var/log/journal/` may well exist, empty: the directory does
not make the journal persistent, the `Storage=` setting does.

**Why it matters for a CA:**

- **Audit trail.** Key generation, signing, PIN changes and failed
  authentications are what you want to still be able to read next month. A
  volatile journal forgets every ceremony when the power goes.
- **Diagnosis.** Every fault in [4.1](#41-the-ds3231-rtc) was found from
  journal lines (`rtc-ds1307 0-0068: setting system clock to …`), and some of
  them were only visible because the board had not rebooted yet.
- **The `power cut` row.** [`sca appliance verify`](#5-checking-the-appliance-sca-appliance-verify)
  compares this boot's clock with the end of the previous boot. With no
  previous boot in the journal there is nothing to compare, and the row reads
  `skipped`.

**Fix:** a journald drop-in that keeps the journal on disk, with a bounded
size:

```bash
sudo mkdir -p /etc/systemd/journald.conf.d
sudo tee /etc/systemd/journald.conf.d/zz-sca-appliance.conf <<'CONF'
[Journal]
Storage=persistent
SystemMaxUse=64M
SystemMaxFileSize=8M
CONF
sudo systemctl restart systemd-journald
```

`Storage=persistent` creates `/var/log/journal` itself. `SystemMaxUse=64M`
caps the journal on the stick, and `SystemMaxFileSize=8M` makes journald
rotate in small files, so it can drop the oldest one at a time rather than
most of the journal at once. A CA appliance logs a few lines per session, so
64M holds years of ceremonies while bounding flash wear.

Drop-ins are read in alphabetical order and the last one wins, hence the `zz-`
prefix. Check that no other file overrides `Storage=`:

```bash
systemd-analyze cat-config systemd/journald.conf | grep -E '^# /|Storage=|SystemMax'
```

**Armbian ramlog (verified on hardware, 2026-11-07).** Armbian normally runs
`armbian-ramlog`, which keeps `/var/log` on a zram disk and copies it to
`/var/log.hdd` only periodically and at a clean shutdown. A persistent journal
under it would still lose everything since the last copy at a **power cut**,
which is exactly the case that matters. Check:

```bash
findmnt /var/log
zramctl
```

On the ROCK64 with the stock Armbian image ([#108](https://github.com/harley-systems/sca/issues/108)),
`findmnt /var/log` showed `/dev/zram1` as the source, and `zramctl` listed
`/dev/zram1` at 50 M: the journal was in RAM, so this step is required, not
optional.

If the source is a `zram` device, disable ramlog and reboot:

```bash
sudo sed -i 's/^ENABLED=.*/ENABLED=false/' /etc/default/armbian-ramlog
sudo reboot
```

ramlog exists to spare flash from a busy server's logs. An appliance that is
switched on for a few minutes per ceremony writes little, and the size limits
above bound it; keeping the log is worth more than that wear.

**Check:** after the next reboot, `findmnt /var/log` shows no zram, and
`journalctl --list-boots` lists more than one boot. journald writes to disk
every `SyncIntervalSec` (5 minutes by default), so after a power cut the
previous boot's last entry on disk can be a few minutes before the actual cut.
That only makes the `power cut` row more lenient by those minutes; it never
fails a good clock.

### 4.7 Setting the clock

**When:** once, during commissioning: after the first boot, and before
`sca appliance verify` and before any key or certificate is made. Again after
re-imaging an appliance, and whenever `sca appliance verify` fails its
`rtc time` row because `rtc0` cannot be read (a flat cell).

**Where the time comes from:** a trusted source in front of you, such as a
phone on network time. **Not** the time Armbian's first-boot wizard shows: an
RTC that was never set gives a date months off, and the wizard can land on the
wrong time zone.

**How:** in UTC, so the time zone plays no part:

```bash
sudo timedatectl set-time '2026-12-04 13:28:00 UTC'   # the time read from the source, in UTC
timedatectl
```

With the RTC in UTC, `set-time` writes the RTC as well. `timedatectl` must show
`RTC in local TZ: no`, `NTP service: inactive` and a `Universal time` that
matches the source. Then:

```bash
sudo sca appliance verify
```

and the `rtc time` row reads `ok`.

**An appliance from an older image** may keep its RTC in local time
(`RTC in local TZ: yes`, and `rtc time` fails with
`rtc in local time (set-local-rtc 0)`). Switch it to UTC, then set the time as
above:

```bash
sudo timedatectl set-local-rtc 0
sudo timedatectl set-time '<YYYY-MM-DD HH:MM:SS> UTC'
```

`set-local-rtc 0` alone leaves the RTC holding local time, now read as UTC, so
the clock is off by the zone's offset at the next boot: always set the time
after it. The same holds after re-imaging an appliance whose RTC was kept in
local time.

### 4.8 First boot and commissioning

**Symptom:** the stock Armbian image runs an interactive wizard on its first
boot. Before anyone types anything, the console logs root in by itself, waits
for a network (`IP address: Network connection timeout!`), and then asks for a
root password, a user, a locale from a list of about 300 and a timezone through
`tzselect`
([#242](https://github.com/harley-systems/sca/issues/242)).

**Why it matters for a CA:** the operator configures the machine at the moment
they are least able to check their answers, and the answers end up different on
every module. On the board where this was found, a typo in the timezone step
left the appliance on `Pacific/Niue`, UTC-11, 13 hours off the operator's own
time, on a machine whose output is timestamped certificates. The root password was also made up
at the console rather than recorded as a step of a procedure.

**What the image does instead.** `sca init sca_usb_stick --board rock64` builds
an image that is the same on every module and asks nothing at the console:

- **No wizard and no autologin.** `/root/.not_logged_in_yet`, which arms the
  wizard, is removed, and so are the getty drop-ins that log root in on the
  console and the serial port while it is there. The console asks for a login
  like any other.
- **Timezone `Etc/UTC`.** A deliberate choice: certificates carry UTC times, logs
  in UTC compare across machines without conversion, and UTC has no daylight
  saving changes. `/etc/localtime` points to `/usr/share/zoneinfo/Etc/UTC` and
  `/etc/timezone` reads `Etc/UTC`. Where the RTC itself keeps UTC or local time
  is a separate setting, `/etc/adjtime`, which this step does not change.
- **Locale `C.UTF-8`.** It is built into glibc, so nothing has to be generated
  and every module gets the same. `/etc/locale.conf` holds `LANG=C.UTF-8`, and
  `/etc/default/locale` is a link to it, as on stock Armbian.
- **No network wait at boot.** `systemd-networkd-wait-online.service` and
  `NetworkManager-wait-online.service` are masked. The network stack itself is
  still there, as SSH is used during bring-up; nothing at boot waits for it.
- **Root keeps Armbian's initial password, expired.** The image's root password
  is Armbian's initial `1234`. The build marks it expired (`/etc/shadow` field 3
  is `0`), so the first login must set a new one. The build fails if the image's
  root has no usable password, as nobody could then log in.

An uncommissioned module therefore accepts `root` / `1234` on its console, and
over SSH if it is on a network, and asks for a new password straight away. That
is acceptable for an offline box in physical custody, and the `firstboot` row of
[`sca appliance verify`](#5-checking-the-appliance-sca-appliance-verify) fails
until the module is commissioned. Modules written with an older image keep the
wizard until they are rewritten.

**Commissioning.** Once per module, after writing it:

1. Boot the module, with no network cable.
2. Log in on the console as `root` with the initial password, `1234`.
3. PAM makes you set a new root password at once. Choose it and record it as
   your procedure requires; it is the root credential of this appliance.
4. Create the operator account, which the wizard used to create:

   ```bash
   adduser operator
   usermod -aG sudo,systemd-journal operator
   ```

   sca installs itself into the home of whoever logs in, from the packages on
   the image, so log in as the operator once to install it there.
5. Run `sudo sca appliance verify` and check that `firstboot` reads
   `commissioned: no wizard, root password set`.

**Check:** `locale` shows `LANG=C.UTF-8`, `timedatectl` shows
`Time zone: Etc/UTC (UTC, +0000)`, and `systemctl is-enabled
systemd-networkd-wait-online.service` prints `masked`.

## 5. Checking the appliance: `sca appliance verify`

Every step in [4.1](#41-the-ds3231-rtc) can fail **silently**: the board boots,
the time looks right, and nothing reports an error. `sca appliance verify`
checks for each of those failures in one run, prints one row per check and
exits non-zero if any check fails, so it can also be used from a script. It is
the last of the [required setup steps](#required-setup-steps-set-the-clock-once-then-verify):
run it on every new appliance **before the enclosure is closed**, and do not
put an appliance into service until every row passes.

```bash
sudo sca appliance verify      # root reads the kernel log, /root and /etc/shadow
sca appliance info             # the raw values behind every row, always exits 0
```

Neither command changes anything on the appliance or needs an sca
configuration.

`sca appliance info` also shows which sca the appliance runs (`sca`: its
version, commit and commit date, as `sca version` prints them) and which sca its image was built with (`image`, from
`/opt/sca/build-info`, written by `sca init sca_usb_stick`). They match on an
appliance that runs the sca it was built with. The build itself fails if the
sca it ships cannot run `sca appliance verify`, and an ARM board's image always
has the YubiKey tools (`ykman`, `yubico-piv-tool`), as if built with `-y`.

Run verify with `sudo`. Root, or the `systemd-journal` group, is needed to
read the kernel log; and on a platform whose image has a first-login wizard
(the ROCK64), only root can read `/root` and `/etc/shadow`. Without it, the
`power cut` row and the `firstboot` row fail and say how to fix it; neither
passes silently. Neither command prints a password or its hash.

A check that applies but could not run this time reads `skipped`. That is not
a failure, so it does not change the exit status, and it is not a pass either.
Only the `power cut` row can be skipped, when the journal holds no previous
boot. That happens on every boot while the journal is volatile
(`journal is volatile: kept in /run/log/journal`) or `/var/log` is on zram
(`journal is in RAM: /var/log is on zram`), and on the first boot after
[Persistent journal](#46-persistent-journal) is set up
(`no previous boot in the journal`).

### 5.1 What each check catches

Six checks read only `/proc`, `/sys`, systemd and the journal, so they work
the same on every platform. The seventh, `boot`, is the one check that comes from
the platform profile. On a platform that boots USB out of the box
(`boot_prep=none`, an x86 mini PC) there is nothing to check, and the row shows
`n/a - platform boots USB natively` rather than a failure. On a ROCK64 whose
root is on its eMMC module the row is `n/a` too: U-Boot comes from the eMMC,
Armbian's build with the `_armbian` suffix, and SPI is only needed to boot a
USB root. The row then reads
`2026.10_armbian-… (root on eMMC: booted from the eMMC, not checked)`. The
eighth, `firstboot`, applies to a platform whose image has Armbian's
first-login wizard (`first_boot=armbian`, the ROCK64), and reads `n/a` on the
others.

| Row | Reads | Fails when | The trap |
|-----|-------|------------|----------|
| `boot` | ROCK64: `/proc/device-tree/chosen/u-boot,version`; x86: nothing (`n/a`) | the version carries the `_armbian` suffix: U-Boot came from the microSD card, not SPI. Not checked (`n/a`) with the root on the ROCK64's eMMC, where U-Boot comes from the eMMC | A jumper left on pins 23/25, or SPI not written: see [USB Boot on ARM](usb-boot-on-arm.md) |
| `root` | `findmnt /`, `lsblk -o PKNAME,TRAN`, `/sys/block/<disk>/device/type` | the root file system is not on a USB disk or the profile's eMMC (ROCK64 only). A microSD card fails | The board quietly booted the microSD card |
| `rtc` | `/sys/class/rtc/rtc*/name`, `hctosys`, `time` | `rtc0` is not the profile's battery-backed clock (the DS3231, or `rtc_cmos` on x86), or the kernel does not set the time from it. The row names the remedy for the first of: the clock holds no valid time (`set the clock once`); it is `rtc0` but did not set the time at this boot (`reboot`); it is not `rtc0` (`the alias overlay is missing`); there is no such clock (`check its I2C bus and wiring`). The last two list every RTC | [RTC present but no time](#rtc-present-but-no-time-set-it-once): never set; [RTC registered but ignored](#rtc-registered-but-ignored-the-overlay): the PMIC holds `rtc0`; [Module invisible: I2C0 disabled](#module-invisible-no-error-enable-i2c0) |
| `rtc time` | `/sys/class/rtc/rtc0/since_epoch`, `timedatectl show -p LocalRTC`, the system time | the first of: `rtc0`'s time cannot be read; the RTC holds local time; the system time is before the date of the source sca was built from; `rtc0` is more than 120 s from the system time | A flat cell; an RTC in local time, off by the zone's offset and by an hour at every daylight saving change; an RTC still in local time from an older image. See [Setting the clock](#47-setting-the-clock) |
| `clock` | `timedatectl show` | the clock is synchronised by NTP | NTP quietly correcting a wrong RTC, so the time looks right while the appliance is networked |
| `hwclock` | `systemctl is-enabled` | a `fake-hwclock` unit is neither masked nor absent | [Clock walks backwards at boot](#clock-walks-backwards-at-boot-remove-fake-hwclock) |
| `power cut` | `journalctl -k -b 0`, `journalctl -b -1` | the time the kernel read from `rtc0` at boot is earlier than the previous boot's last log entry, or the line is missing. `skipped`, not failed, when the journal holds no previous boot: see [Persistent journal](#46-persistent-journal) | The RTC lost time while the power was off: a flat or missing cell, on the DS3231 or in a mini PC's CMOS |
| `firstboot` | `/root/.not_logged_in_yet`, `/etc/shadow` (fields 2 and 3 of root, never printed) | the first-login wizard is still armed; root has no password; root's password is still the expired initial one; or `/root` or `/etc/shadow` cannot be read (run with sudo). A root locked after commissioning passes | A module written but never [commissioned](#48-first-boot-and-commissioning): its console still accepts the initial password |

### 5.2 Platform profiles, and what is verified

What differs between platforms lives in a platform profile,
`src/appliance/platforms/<platform>.conf`: how the platform is detected (the
device tree's `compatible` on an ARM board, the `arch` on x86), the `boot`
probe, the RTC's name, the units to mask, and what `sca appliance init` will
need later: the `arch` and base image, the boot preparation (`boot_prep`), the
kind of RTC (`rtc`: `builtin` or `i2c-ds3231`) and how it is enabled, the I2C
bus, and whether the boot preparation is **irreversible**. Adding a platform is
adding a file, and `--platform` names one when detection is not wanted.
`sca appliance init` is not implemented yet; `sca appliance info` shows those
values.

| `boot_prep` | Platform | Profile |
|-------------|----------|---------|
| `none` | x86 mini PC: boots today's `sca init sca_usb_stick` stick out of the box | `x86` (unverified) |
| `uboot-spi` | ROCK64: U-Boot written into SPI flash | `rock64` (verified, see below) |
| `rpi-eeprom` | Raspberry Pi 4/5: `BOOT_ORDER` in the SPI EEPROM | `raspberrypi` (unverified) |
| `rpi-otp` | Raspberry Pi 3: a one-time-programmable bit, **irreversible** | none yet |

| Row | `rock64` | `raspberrypi` | `x86` |
|-----|----------|---------------|-------|
| `boot` | Verified on hardware, 2026-11-06: U-Boot from SPI reports `2026.04`, from microSD `2026.04_armbian-…` ([USB Boot on ARM](usb-boot-on-arm.md)). With the root on the eMMC module, `n/a`: U-Boot from the eMMC reports `2026.10_armbian-…`, and SPI is not needed ([#424](https://github.com/harley-systems/sca/issues/424)) | Proposal: `vcgencmd bootloader_config`, USB (`4`) read before SD (`1`) in `BOOT_ORDER` | `n/a`: no boot preparation |
| `root` | Verified on hardware, 2026-11-07: `/` on `/dev/sda1` over USB with the microSD removed ([USB Boot on ARM](usb-boot-on-arm.md)) | Proposal | Proposal: the live stick's medium, `/cdrom`, on a USB disk |
| `rtc` | Verified on hardware, 2026-11-06 ([4.1](#41-the-ds3231-rtc)) | Proposal: `dtoverlay=i2c-rtc,ds3231`, on `i2c-1` | Proposal: the built-in CMOS clock, `rtc_cmos`. None of the DS3231 work applies; the trap is a dead CMOS cell |
| `rtc time` | Proposal: the image keeps the RTC in UTC, until checked on the board ([#241](https://github.com/harley-systems/sca/issues/241)) | Proposal | Proposal |
| `clock` | Verified on hardware, 2026-11-06: acceptance test with the network disconnected | Proposal | Proposal |
| `hwclock` | Verified on hardware, 2026-11-06: the three units masked | Proposal: Raspberry Pi OS ships `fake-hwclock` too | Proposal: Ubuntu does not ship `fake-hwclock`, and an absent unit passes |
| `power cut` | Verified on hardware, 2026-11-06: the [acceptance test](#acceptance-test). Again on 2026-11-07: after about five minutes unpowered, the clock came from the DS3231 500 s after the previous boot's last journal entry | Proposal | Proposal |
| `firstboot` | Proposal: Armbian 26.11.0-trunk.137's wizard and shadow entry were read from the image; not yet run on a commissioned board ([#242](https://github.com/harley-systems/sca/issues/242)) | `n/a` | `n/a` |

"Verified" means the state the row expects was set up and observed on that
board. `sca appliance verify` itself has run on the ROCK64 booted from a USB
stick ([#108](https://github.com/harley-systems/sca/issues/108)), and against
simulated readings in `tests/test_appliance_verify.sh`.

The `raspberrypi` profile is a **proposal throughout**: none of it has been run
on a Raspberry Pi. It covers the Pi 4 and 5, where USB boot is a setting in the
SPI EEPROM and can be changed back. A Pi 3 would need a profile with
`boot_prep=rpi-otp`, marked irreversible: there, USB boot burns a
one-time-programmable bit.

The `x86` profile is a proposal too: nobody has run `sca appliance verify` on a
mini PC yet. `verify` says so in its first line on both profiles.

**Expect `root` to fail on a ROCK64 that still boots its root from microSD.**
That is the correct answer, "not yet set up as intended", not a bug. An SD
card reports MMC device type `SD`, and the row reads `(mmc, SD card)`. A root
on the eMMC module reports type `MMC` and passes as `(mmc, eMMC)`.

### 5.3 Bootstrap and recovery medium

A platform with `boot_prep=none` needs none of this: the x86 mini PC boots the
USB stick directly.

A platform that needs boot preparation cannot boot from USB until that
preparation has been done on the platform itself. Its first boot has to come
from a medium its boot ROM can already read, in practice a **microSD card**
holding the same image as the USB stick. On the ROCK64, that is the microSD
from which the SPI flash is written ([USB Boot on ARM](usb-boot-on-arm.md#5-route-a-write-spi-from-armbian-on-microsd)).

**Keep that card.** It is also the recovery medium: if the SPI flash ever
needs to be undone, the recovery with a jumper on header pins 23 and 25 boots
from it ([USB Boot on ARM, section 7](usb-boot-on-arm.md#7-recovering-from-a-bad-spi-write)).
Store it in the safe beside the appliance.

---

## See Also

- [Air-Gapped Operations](air-gapped-operations.md) - Building and booting the SCA image
- [USB Boot on ARM](usb-boot-on-arm.md) - Booting a ROCK64 from USB via SPI flash
- [YubiKey Setup](yubikey.md) - Hardware key configuration
- [Configuration Reference](configuration.md) - Where sca keeps its files
