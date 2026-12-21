# smartctl-exporter

A container build of [prometheus-community/smartctl_exporter](https://github.com/prometheus-community/smartctl_exporter) with a small patch, published as
[`bdelima/smartctl-exporter`](https://hub.docker.com/r/bdelima/smartctl-exporter) on Docker Hub. It exports SMART data to Prometheus exactly as upstream does,
and adds two metrics that say what upstream does not:

- `smartctl_device_standby{device="..."}`: 1 when the latest poll left the drive alone because it is in standby (or a deeper power mode), 0 otherwise.
- `smartctl_device_last_read_timestamp_seconds{device="..."}`: Unix time of the last successful SMART read, 0 if the drive has not been read since the
  exporter started.

Both are emitted for every configured drive, including one that has never been read because it was asleep when the exporter started. All of upstream's
metrics, labels and flags are unchanged. This is an unofficial build, not affiliated with the Prometheus project or smartmontools (see
[`ATTRIBUTION.md`](ATTRIBUTION.md)).

## Contents

- [Why](#why)
- [Quick start](#quick-start)
- [Metrics](#metrics)
- [Configuration](#configuration)
- [Drive labels](#drive-labels)
- [Prometheus and Grafana](#prometheus-and-grafana)
- [How standby is detected](#how-standby-is-detected)
- [What has been tested](#what-has-been-tested)
- [Troubleshooting](#troubleshooting)
- [Security](#security)
- [Versions and releases](#versions-and-releases)
- [Development](#development)
- [License](#license)

## Why

Upstream never wakes a sleeping drive (`--smartctl.powermode-check=standby` is its default), but it also never says a drive is asleep, and it keeps serving
the last good values for a sleeping drive with no age. Grafana then shows a drive that looks fine and unchanged for days. With the two metrics a dashboard
can show spun-down drives, and an alert can fire when a drive that is awake has not been read for too long.

A drive's SMART values are only as fresh as its last read. While `smartctl_device_standby` is 1, the SMART series for that drive are the values from before it
went to sleep.

## Quick start

```bash
docker run -d --name smartctl-exporter --restart unless-stopped \
  --privileged --user root -p 9633:9633 \
  bdelima/smartctl-exporter:latest
curl -s localhost:9633/metrics | grep -E '^smartctl_device_(standby|last_read_timestamp_seconds)\{'
```

Or as a stack: see [`docker-compose.example.yml`](docker-compose.example.yml). One container per host, monitoring that host's drives.

- **Needs:** `privileged: true` and root, so smartctl can reach the drives. Only the privileged setup has been tested. The image is linux/amd64 only.
- **Port:** 9633 (upstream's default). Change it with `--web.listen-address`.
- **Tags:** `<upstream version>` (for example `0.15.0`) and `latest`. Pin a version if you do not want to follow upstream automatically.
- **Healthcheck:** the compose example probes `/metrics` with `wget` from the Alpine base. The healthcheck is verified: on the naples stack the container reports `(healthy)`.
- **Default scope:** every drive `smartctl --scan` finds. See [Drive labels](#drive-labels) for listing the drives by id instead.

## Metrics

### Added by this image

| Metric | Type | Meaning |
| --- | --- | --- |
| `smartctl_device_standby{device}` | gauge | 1 if the latest poll skipped the drive for its power mode, 0 otherwise |
| `smartctl_device_last_read_timestamp_seconds{device}` | gauge | Unix time of the last successful read, 0 if never read since the exporter started |

A drive that smartctl could not open (a real failure) is **not** standby: its standby stays 0 and its last-read time stops advancing, so it shows up as
ageing data.

### From upstream

Everything upstream exports is unchanged: `smartctl_device` (info, with model and serial), `smartctl_device_smart_status`, `smartctl_device_temperature`,
`smartctl_device_power_on_seconds`, `smartctl_device_attribute` (ATA attributes), the NVMe counters, `smartctl_device_smartctl_exit_status`,
`smartctl_devices`, and the rest. See the
[upstream README](https://github.com/prometheus-community/smartctl_exporter) for the full list. The series are the same for a given upstream version; the
image tag is the upstream version it was built from.

Example, one HDD that was awake and read, one that is asleep and was never read:

```
smartctl_device_standby{device="ata-EXAMPLE_MODEL_SERIAL_A"} 0
smartctl_device_last_read_timestamp_seconds{device="ata-EXAMPLE_MODEL_SERIAL_A"} 1.797794796e+09
smartctl_device_standby{device="ata-EXAMPLE_MODEL_SERIAL_B"} 1
smartctl_device_last_read_timestamp_seconds{device="ata-EXAMPLE_MODEL_SERIAL_B"} 0
```

## Configuration

All of upstream's flags work unchanged; arguments after the image name go to the exporter (in compose, the `command:` list). The ones that matter here:

| Flag | Default | What it does |
| --- | --- | --- |
| `--smartctl.powermode-check` | `standby` | `never`, `sleep`, `standby` or `idle`: skip a drive that is in this power mode or a deeper one. Leave it at `standby` so sleeping drives are not woken. |
| `--smartctl.interval` | `60s` | A drive is polled when it is scraped and its last good read is older than this. A skipped drive is checked on every scrape (cheap, it does not wake it). |
| `--smartctl.device` | none | A drive to monitor, repeatable (`/dev/disk/by-id/...`, optionally `;type`). Any use turns the scan off. |
| `--smartctl.device-include` / `--smartctl.device-exclude` | none | Filter the scanned drives. |
| `--smartctl.rescan` | `10m` | How often the scan repeats. No rescan when `--smartctl.device` is used. |
| `--smartctl.scan-device-type` | none (smartctl's default) | The device type passed to `smartctl --scan`, repeatable. Upstream documents a special value `by-id` for predictable names; see [Drive labels](#drive-labels). |
| `--web.listen-address` | `:9633` | Listen address and port. `--web.config.file` enables TLS and basic auth. |

The exporter does not poll on a timer: a poll happens inside a scrape, for each drive whose last good read is older than `--smartctl.interval`. Scrape at
or above that interval (60 s is fine). A scrape that triggers polls takes as long as the slowest drive.

## Drive labels

The `device` label is the drive's name with `/dev/` and `disk/by-id/` removed. With no `--smartctl.device` flag the exporter scans, and the labels are the
kernel names (`sda`, `nvme0`), which can change between boots. A drive that is asleep when the exporter starts has no `smartctl_device` info metric (no
serial number) until it is first read, so there is nothing to map a kernel name to a drive. Give the drives explicitly by id instead, so the label is the id
and stays put (any `--smartctl.device` flag turns the scan off):

```yaml
    volumes:
      - /dev/disk:/dev/disk:ro   # the by-id names are udev symlinks; a privileged container does not get them by itself
    command:
      - --smartctl.device=/dev/disk/by-id/ata-EXAMPLE_MODEL_SERIAL
      - --smartctl.device=/dev/disk/by-id/nvme-EXAMPLE_MODEL_SERIAL
```

- Each NVMe drive has two by-id names (one ends in `_1`) that point at the same drive. List only one, or the drive is polled twice and exported twice.
- Skip the `nvme-eui.*` and `*-part*` names as well.
- To list the candidates: `ls /dev/disk/by-id/ | grep -E '^(ata|nvme)-' | grep -v -E 'part|_1$|nvme-eui'`
- Upstream also documents `--smartctl.scan-device-type=by-id`, which should make the scan itself report by-id names (and keep the periodic rescan). It has not been tried here, so the list above is what is documented as working.

To show friendlier names such as `disk1`, relabel in Prometheus (see below); that is outside this image.

## Prometheus and Grafana

Scrape job, with a relabel that adds a friendly `disk` label next to the by-id `device` label:

```yaml
scrape_configs:
  - job_name: smartctl
    scrape_interval: 60s
    static_configs:
      - targets: ["host.example:9633"]
    metric_relabel_configs:
      - source_labels: [device]
        regex: ata-EXAMPLE_MODEL_SERIAL_A
        target_label: disk
        replacement: disk1
      - source_labels: [device]
        regex: ata-EXAMPLE_MODEL_SERIAL_B
        target_label: disk
        replacement: disk2
```

Edit the mapping when a drive is swapped. Expressions for dashboards and alerts (the same PromQL works in Grafana alert rules and Prometheus rules):

```promql
# drives that are asleep right now
smartctl_device_standby == 1

# a drive that is awake (or never slept) but has not been read for an hour, or never: the SMART data is stale or the drive cannot be read
(time() - smartctl_device_last_read_timestamp_seconds) > 3600 and smartctl_device_standby == 0

# how long a sleeping drive has gone unread
(time() - smartctl_device_last_read_timestamp_seconds) and smartctl_device_standby == 1

# SMART overall health failed (upstream metric)
smartctl_device_smart_status == 0
```

Give the stale-data alert a `for:` of several minutes: a drive that has just woken is read on the next scrape. A drive that stays asleep is never alerted
as stale, because standby is 1; alert on `smartctl_device_standby == 1` for a long duration if you want to know about that.

## How standby is detected

The exporter runs `smartctl --nocheck=standby` on each drive. For a sleeping drive smartctl exits with status bit 1 set (the bit also used for "device open
failed"), prints an informational message `Device is in STANDBY mode, exit(2)` and, for ATA drives, adds `power_mode.name` to the JSON. A drive that could
not be opened gets an error message instead. The patch sets standby to 1 only when bit 1 is set, no message has severity `error`, and one of the two skip
signs is present. A real failure leaves standby at 0.

NVMe drives are not affected by `--nocheck` (smartctl documents it for ATA and SCSI), so they always report standby 0.

The patch also stops upstream from logging, on every poll and scrape, an error ("Device open failed ... or device is in a low-power mode"), a warning for
smartctl's exit status 2 and a "device not found" warning for a sleeping drive; a skipped drive is now one debug line.

## What has been tested

On a host with six 14 TB WD SATA HDDs and two NVMe drives, using the published image:

- **Sleeping drives:** smartctl returns `Device is in STANDBY mode, exit(2)` with exit status 2; the exporter reports `smartctl_device_standby 1` and a last-read
  time of 0 for each. Running the exporter did not wake them (`hdparm -C` still `standby` afterwards).
- **Awake drives:** after a read woke them, the next scrape reported `standby 0`, a last-read time, and real SMART data (smart status, temperature, power-on
  time). The `smartctl_device` info metric, with serial numbers, appeared.
- **Back to sleep:** after the drives were spun down again, the exporter reported `standby 1` and kept the old last-read time.
- **NVMe:** `standby 0` and a current last-read time throughout.
- **Labels by id:** listing the drives with `--smartctl.device` and mounting `/dev/disk` produced by-id labels, with the HDDs reporting standby under them.

Automatically, on every image build: the patch applies to the upstream release, `go vet` and the tests pass (the classification of smartctl output, the state
tracking and the emitted gauges), and the binary reports the upstream version.

**Not tested:** other drive models and controllers (RAID cards, USB bridges, SAS), running without `privileged`, other CPU
architectures, and a drive that fails to open for a real reason (covered by a unit test only).

## Troubleshooting

- **`device not found` or `exit status 2` warnings on every poll.** Those come from images built before the patch was fixed to skip them for sleeping drives.
  Use a current image.
- **Labels are `sda`, `sdb`, ...** The exporter is scanning. List the drives by id (see [Drive labels](#drive-labels)).
- **`docker run` with by-id drives shows no data or "device not found".** The `/dev/disk` mount is missing: a privileged container does not get the udev symlinks.
- **A drive reports `standby 1` for days.** It is asleep and nothing has read it. That is the point: its SMART series are old. It wakes when the system accesses it.
- **A drive never reports `standby 1` but its last-read time is old.** smartctl could not read it for a real reason. Run `smartctl -a /dev/disk/by-id/<drive>` on the host.
- **`standby 0` and last-read 0 right after start.** The drive has not been polled yet. A scrape triggers the first poll.
- **The build fails after an upstream release.** See [When the patch no longer applies](#when-the-patch-no-longer-applies).

## Security

- The container is privileged and runs as root so smartctl can reach the drives. Only run it on hosts you trust, and only publish the port to the network that
  scrapes it.
- The metrics include drive model and serial numbers. There is no authentication by default; upstream's `--web.config.file` adds TLS and basic auth.
- Report a vulnerability as described in [`SECURITY.md`](SECURITY.md).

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

## Development

| Path | What it is |
| --- | --- |
| `patches/standby-and-data-age.patch` | The one patch against upstream: the two metrics, the standby classification, the quieter logs, and a unit-test file |
| `Dockerfile` | Clones upstream at `SMARTCTL_EXPORTER_REF`, applies the patch, runs `go vet` and `go test`, builds a static binary; runtime is `alpine:3` plus `smartmontools` |
| `scripts/resolve-upstream.sh` | Finds the newest stable upstream release and the Go version its `go.mod` asks for |
| `.github/workflows/ci.yml` | Builds the newest upstream release with the patch on every pull request; pushes nothing, uses no secrets |
| `.github/workflows/auto-build-publish.yml` | The scheduled build and publish described above |
| `docker-compose.example.yml` | A stack for one host |

Build by hand (needs Docker; the defaults pin an upstream tag and its Go version, and the workflows pass the real values):

```bash
docker build -t smartctl-exporter-local \
  --build-arg SMARTCTL_EXPORTER_REF=v0.15.0 --build-arg GO_VERSION=1.26 .
docker run --rm smartctl-exporter-local --version
```

The tests live in the patch (`readjson_standby_test.go`) and run inside the image build, so `docker build` is the test run.

## License

The files in this repository are MIT licensed (see [`LICENSE`](LICENSE)); the patch is a derived work of Apache-2.0 code. See [`ATTRIBUTION.md`](ATTRIBUTION.md)
for upstream, smartmontools and the base images.
