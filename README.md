# smartctl-exporter

Prometheus exporter for SMART data that also reports drive standby state and data age (smartctl_exporter with a small patch)

## Releasing

Releases are cut by the code session only: bump `VERSION` in a reviewed PR
and merge it; the release workflow does the rest. Changes reach `main` only
through pull requests.
