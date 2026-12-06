```bash
$ sca appliance verify
  boot      2026.04                                  ok
  root      /dev/mmcblk1p1 (mmc, SD card), not usb mmc-emmc FAIL
  rtc       rtc-ds1307 is rtc0, hctosys=1            ok
  rtc time  rtc in local time (set-local-rtc 0)      FAIL
  clock     not synchronised by NTP                  ok
  hwclock   3 unit(s) masked or absent               ok
  power cut clock kept through power-off             ok
  firstboot commissioned: no wizard, root password set ok
appliance verify: 2 check(s) failed
```

The example is a ROCK64 whose root is still on a microSD card: `root` fails because the appliance does not boot from a USB stick yet, which is what it should report. A root on the ROCK64's eMMC module, written with `sca init sca_usb_stick --write`, passes as `(mmc, eMMC)`: verify tells the two apart by the kernel's MMC device type, not by the transport. With the root on the eMMC, U-Boot comes from the eMMC too, Armbian's build with the `_armbian` suffix, and SPI is not needed, so `boot` reads `n/a` with `(root on eMMC: booted from the eMMC, not checked)`; with the root on a USB disk, `_armbian` still fails `boot`. `rtc time` fails because the RTC holds local time, as `timedatectl set-local-rtc 1` leaves it: run `sudo timedatectl set-local-rtc 0`, then set the clock ([Setting the clock](../air-gapped-appliance.md#47-setting-the-clock)). When `rtc` fails, its row names the remedy. A DS3231 that was never set (or lost its cell) holds no valid time, and needs setting once:

```bash
$ sudo sca appliance verify
  ...
  rtc       rtc-ds1307 (rtc0) holds no valid time: never set, or its cell is flat. set the clock once: sudo timedatectl set-time 'YYYY-MM-DD HH:MM:SS UTC', then reboot FAIL
```

Right after that set, before the reboot, the row says `reboot`. When the DS3231 is not `rtc0` (the alias overlay is missing) or not there at all (its I2C bus is off or it is not wired), the row lists every RTC with its name, `hctosys` and `time`, which shows a PMIC clock holding `rtc0`. `sca appliance info` shows the raw values behind every row. See [Required setup steps](../air-gapped-appliance.md#required-setup-steps-set-the-clock-once-then-verify): verify must pass before the appliance is closed up.

On a board whose journal does not remember the previous boot, the `power cut` row has nothing to compare and reads `skipped`, which is neither a pass nor a failure:

```bash
$ sudo sca appliance verify
  ...
  power cut journal is volatile: kept in /run/log/journal skipped
```

[Persistent journal](../air-gapped-appliance.md#46-persistent-journal) makes the journal keep earlier boots, so that the row really compares two boots.

On a ROCK64 written but not yet commissioned, `firstboot` fails until root's initial password has been changed at the console:

```bash
$ sudo sca appliance verify
  ...
  firstboot root password not set: still the initial one, expired FAIL
```

[First boot and commissioning](../air-gapped-appliance.md#48-first-boot-and-commissioning) lists the steps.
