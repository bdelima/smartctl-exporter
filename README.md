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

The patch also stops upstream from logging, on every poll and scrape, an error ("Device open failed ... or device is in a low-power mode"), a warning for
smartctl's exit status 2 and a "device not found" warning for a sleeping drive; a skipped drive is now one debug line.

**Verified so far:** the patch applies to the pinned ref, and `go vet` and the unit tests (the classification of smartctl output, the state tracking and
the emitted gauges) run in the image build. The smartctl behavior above is from reading smartmontools 7.5 source. **Not verified:** a poll of a real
sleeping drive, that the poll does not wake it, NVMe behavior on real hardware, and the real `device` label values. Those need the drives.

## Run it

See [`docker-compose.example.yml`](docker-compose.example.yml). It needs `privileged: true` and root so smartctl can reach the drives. The image listens
on port 9633. By default every drive `smartctl --scan` finds is monitored; the upstream flags (`--smartctl.device-include`, `--smartctl.interval`,
`--smartctl.powermode-check` and the rest) work unchanged, since arguments after the image name go to the exporter.

The `device` label is the drive's name with `/dev/` and `disk/by-id/` removed. With no `--smartctl.device` flag the exporter scans, and the labels are the
kernel names (`sda`, `nvme0`), which can change between boots. A drive that is asleep when the exporter starts has no `smartctl_device` info metric (no serial
number) until it is first read, so there is nothing to map a kernel name to a drive. Give the drives explicitly by id instead, so the label is the id and stays
put (any `--smartctl.device` flag turns the scan off):

```yaml
    volumes:
      - /dev/disk:/dev/disk:ro   # the by-id names are udev symlinks; a privileged container does not get them by itself
    command:
      - --smartctl.device=/dev/disk/by-id/ata-EXAMPLE_MODEL_SERIAL
      - --smartctl.device=/dev/disk/by-id/nvme-EXAMPLE_MODEL_SERIAL
```

Each NVMe drive has two by-id names (one ends in `_1`) that point at the same drive; list only one, or the drive is polled twice and exported twice. Skip the
`nvme-eui.*` and `*-part*` names as well. Checked on a host with six SATA HDDs and two NVMe drives: the labels come out as the id, and the sleeping HDDs report
`smartctl_device_standby 1` under their ids.

To show friendlier names such as `disk1`, relabel in Prometheus (`metric_relabel_configs`); that is outside this image.

## Versions and releases

The image follows upstream. A scheduled workflow (daily at 06:17 UTC, `.github/workflows/auto-build-publish.yml`) finds the newest stable
`prometheus-community/smartctl_exporter` release. If `bdelima/smartctl-exporter:<that version>` is not on Docker Hub yet, it builds the release with the
patch applied (the Dockerfile runs `go vet` and the tests), smoke-tests it, pushes `<version>` and `latest`, and creates a GitHub Release. Otherwise the run
does nothing. The Go version for the build comes from upstream's `go.mod` at that release. Images are linux/amd64.

If a new upstream release breaks the patch, its tests, or needs a Go version that is not available yet, nothing is published and the workflow opens an
issue. Fix it as below. The previous image stays in place.

What does not rebuild by itself: a new `alpine:3` or smartmontools build with no new upstream release. Rebuild with the workflow's `force` input
(Actions, Build and publish, Run workflow) to pick those up; the force run replaces the existing `<version>` and `latest` tags.

Run the workflow by hand from the Actions tab: `tag` builds a specific upstream tag (for example `v0.15.0`), `force` rebuilds a version that is already
published (after changing the patch or the Dockerfile), `dry_run` builds and tests without pushing.

Image versions are upstream's (`0.15.0`). The `0.1.0` image and release came from this repository's first, hand-pinned setup and stay as history. Changes
to this repository reach `main` only through pull requests, and merging one does not publish anything; use `force` for that.

### When the patch no longer applies

1. Clone upstream at the new tag: `git clone --branch <new tag> https://github.com/prometheus-community/smartctl_exporter.git`
2. Check the patch: `git -C <clone> apply --check <path to>/patches/standby-and-data-age.patch`
3. If it fails, redo the edits by hand in the clone (the patch touches `main.go`, `metrics.go`, `readjson.go` and adds `readjson_standby_test.go`), then
   regenerate the file with `git diff` (including the new file) and replace the one in `patches/`.
4. Open a PR. CI builds the newest upstream release with the patch, running `go vet` and the tests. Merge it, then run the workflow with `tag` set to the
   release that failed and `force` on if a tag for it was ever pushed.

The `Dockerfile` defaults (`SMARTCTL_EXPORTER_REF`, `GO_VERSION`) only matter for a build by hand; the workflows pass the real values.

## License

The files in this repository are MIT licensed (see `LICENSE`); the patch is a derived work of Apache-2.0 code. See `ATTRIBUTION.md` for upstream, smartmontools
and the base images.
