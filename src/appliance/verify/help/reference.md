```bash
$ sca appliance verify
  boot      2026.04                                  ok
  root      /dev/mmcblk1p1 (no transport), not usb   FAIL
  rtc       rtc-ds1307 is rtc0, hctosys=1            ok
  rtc time  rtc in local time (set-local-rtc 0)      FAIL
  clock     not synchronised by NTP                  ok
  hwclock   3 unit(s) masked or absent               ok
  power cut clock kept through power-off             ok
  firstboot commissioned: no wizard, root password set ok
appliance verify: 2 check(s) failed
```

The example is a ROCK64 whose root is still on a microSD card: `root` fails because the appliance does not boot from a USB stick yet, which is what it should report. `rtc time` fails because the RTC holds local time, as `timedatectl set-local-rtc 1` leaves it: run `sudo timedatectl set-local-rtc 0`, then set the clock ([Setting the clock](../air-gapped-appliance.md#47-setting-the-clock)). When `rtc` fails, its row lists every RTC with its name and `hctosys`, which shows a PMIC clock holding `rtc0`. `sca appliance info` shows the raw values behind every row.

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
