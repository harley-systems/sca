```bash
$ sca appliance verify
  boot      2026.04                                  ok
  root      /dev/mmcblk1p1 (mmc, SD card), not usb mmc-emmc FAIL
  rtc       rtc-ds1307 is rtc0, hctosys=1            ok
  rtc time  rtc in local time (set-local-rtc 0)      FAIL
  clock     not synchronised by NTP                  ok
  hwclock   3 unit(s) masked or absent               ok
  power cut clock kept through power-off             ok
appliance verify: 2 check(s) failed
```

The example is a ROCK64 whose root is still on a microSD card: `root` fails because the appliance does not boot from a USB stick yet, which is what it should report. A root on the ROCK64's eMMC module, written with `sca init sca_usb_stick --write`, passes as `(mmc, eMMC)`: verify tells the two apart by the kernel's MMC device type, not by the transport. `rtc time` fails because the RTC holds local time, as `timedatectl set-local-rtc 1` leaves it: run `sudo timedatectl set-local-rtc 0`, then set the clock ([Setting the clock](../air-gapped-appliance.md#47-setting-the-clock)). When `rtc` fails, its row lists every RTC with its name and `hctosys`, which shows a PMIC clock holding `rtc0`. `sca appliance info` shows the raw values behind every row.

On a board whose journal does not remember the previous boot, the `power cut` row has nothing to compare and reads `skipped`, which is neither a pass nor a failure:

```bash
$ sudo sca appliance verify
  ...
  power cut journal is volatile: kept in /run/log/journal skipped
```

[Persistent journal](../air-gapped-appliance.md#46-persistent-journal) makes the journal keep earlier boots, so that the row really compares two boots.
