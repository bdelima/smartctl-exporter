# smartctl-exporter

A container build of [prometheus-community/smartctl_exporter](https://github.com/prometheus-community/smartctl_exporter) with a small patch. SMART data
reaches Prometheus as usual, and two metrics say what upstream does not:

- `smartctl_device_standby{device="..."}`: 1 when the latest poll left the drive alone because it is in standby (or a deeper power mode), 0 otherwise.
- `smartctl_device_last_read_timestamp_seconds{device="..."}`: Unix time of the last successful SMART read, 0 if the drive has not been read since the
  exporter started.

Both are emitted for every configured drive, including one that has never been read because it was asleep when the exporter started. All of
upstream's metrics and labels are unchanged.

## Why

Upstream never wakes a sleeping drive (`--smartctl.powermode-check=standby` is its default), but it also never says a drive is asleep, and it keeps
serving the last good values for a sleeping drive with no age. Grafana then shows a drive that looks fine and unchanged for days. With the two metrics a
dashboard can show spun-down drives, and an alert can fire when a drive that is awake has not been read for too long:

```promql
smartctl_device_standby == 1
time() - smartctl_device_last_read_timestamp_seconds > 600 and smartctl_device_standby == 0
```

A drive's SMART values are only as fresh as its last read. While `smartctl_device_standby` is 1, the SMART series for that drive are the values from
before it went to sleep.

## How standby is detected

The exporter runs `smartctl --nocheck=standby` on each drive every poll interval (60 s by default). For a sleeping drive smartctl exits with
status bit 1 set (the bit also used for "device open failed"), prints an informational message `Device is in STANDBY mode, exit(2)` and, for ATA drives,
adds `power_mode.name` to the JSON. A drive that could not be opened gets an error message instead. The patch sets standby to 1 only when bit 1 is set,
no message has severity `error`, and one of the two skip signs is present. A real failure leaves standby at 0 and the last-read time stops advancing, so it
shows up as ageing data. NVMe drives are not affected by `--nocheck` (smartctl documents it for ATA and SCSI), so they report standby 0.

The patch also stops upstream from logging an error each poll for a sleeping drive ("Device open failed ... or device is in a low-power mode"); that is
now a debug line.

**Verified so far:** the patch applies to the pinned ref, and `go vet` and the unit tests (the classification of smartctl output, the state tracking and
the emitted gauges) run in the image build. The smartctl behavior above is from reading smartmontools 7.5 source. **Not verified:** a poll of a real
sleeping drive, that the poll does not wake it, NVMe behavior on real hardware, and the real `device` label values. Those need the drives.

## Run it

See [`docker-compose.example.yml`](docker-compose.example.yml). It needs `privileged: true` and root so smartctl can reach the drives. The image listens
on port 9633. By default every drive `smartctl --scan` finds is monitored; the upstream flags (`--smartctl.device-include`, `--smartctl.interval`,
`--smartctl.powermode-check` and the rest) work unchanged, since arguments after the image name go to the exporter.

The `device` label is the drive's name with `/dev/` and `disk/by-id/` removed, so a drive configured by id is labeled by id. To show friendlier names,
relabel in Prometheus (`metric_relabel_configs`); that is outside this image.

## Versions and releases

`VERSION` is this repository's version, not upstream's. The upstream release the image is built from is the `SMARTCTL_EXPORTER_REF` build argument in the
`Dockerfile` (a release tag or a full commit hash, never a branch), and it is written into the image's `smartctl_exporter` version string and description label.

Releases are cut by the code session only: bump `VERSION` in a reviewed PR and merge it; the release workflow does the rest, after approval in the `release`
Environment. Changes reach `main` only through pull requests.

### Moving the pin

1. Clone upstream at the new ref: `git clone --branch <new tag> https://github.com/prometheus-community/smartctl_exporter.git`
2. From this repository, check that the patch still applies: `git -C <clone> apply --check <path to>/patches/standby-and-data-age.patch`
3. If it does not, redo the edits by hand in the clone (the patch touches `main.go`, `metrics.go`, `readjson.go` and adds `readjson_standby_test.go`),
   then regenerate the file with `git diff` (including the new file) and replace the one in `patches/`.
4. Change `SMARTCTL_EXPORTER_REF` in the `Dockerfile` (both places), open a PR, and let CI build the image (it runs `go vet` and the tests), then bump `VERSION`.
5. Check the Go version in upstream's `go.mod` against the `golang:` tag in the `Dockerfile`.

A scheduled build that tracks upstream is deliberately not set up.

## License

The files in this repository are MIT licensed (see `LICENSE`); the patch is a derived work of Apache-2.0 code. See `ATTRIBUTION.md` for upstream, smartmontools
and the base images.
