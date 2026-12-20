# Attribution

This repository's own files (the Dockerfile, workflows, compose example and documentation) are licensed under the MIT License
(see `LICENSE`). The patch in `patches/` is a derived work of Apache-2.0 code and stays under the Apache License 2.0 (see below).
This is an unofficial project. It is not affiliated with or endorsed by the Prometheus project, the prometheus-community
organization or the smartmontools project. Each project below keeps its own license and copyright; nothing here relicenses them.

<!--
RULE: every repo keeps this file current. Any PR that adds a dependency, base
image, downloaded or bundled binary, vendored asset, or derived code updates
this file in the same PR. If an upstream has no stated license, say so here
and say how that was handled.
-->

## smartctl_exporter (derived: built from source with a patch applied)

- **Project:** [prometheus-community/smartctl_exporter](https://github.com/prometheus-community/smartctl_exporter)
- **License:** Apache License 2.0 (copyright The Prometheus Authors). Its `LICENSE` file says Apache-2.0, and the source files carry the Apache header.
- **How it's used:** the Dockerfile clones upstream at a pinned release tag (`SMARTCTL_EXPORTER_REF`), applies `patches/standby-and-data-age.patch`
  and compiles it. Nothing of upstream is vendored in this repository except what the patch itself contains (changed lines of `main.go`,
  `metrics.go` and `readjson.go`, and one new test file). The patch keeps upstream's copyright and license headers intact. Each changed file carries a
  one-line notice that it was modified here (Apache-2.0 section 4(b)). The upstream `LICENSE` is in the upstream source, not copied into this repository.
- **Go dependencies of upstream** (compiled into the binary, resolved from upstream's `go.mod`/`go.sum` at the pinned ref): `prometheus/client_golang`,
  `prometheus/common`, `prometheus/exporter-toolkit` (Apache-2.0), `alecthomas/kingpin` (MIT), `tidwall/gjson` (MIT). Not separately vendored here.

## smartmontools (installed in the image, not modified)

- **Project:** [smartmontools](https://www.smartmontools.org/)
- **License:** GPL-2.0-or-later (copyright Bruce Allen, Christian Franke and others; the SPDX identifier is in the source headers of `smartctl.cpp` and `ataprint.cpp`, checked at release 7.5).
- **How it's used:** installed with `apk add smartmontools` into the runtime image and run as a separate program (`smartctl`) by the exporter. Its source is available from the project and from Alpine's package sources.

## Base images

- **`golang:1.26-bookworm`** (build stage only, nothing from it is shipped except the compiled exporter). The Go toolchain is BSD-3-Clause; the image is Debian-based with its packages under their own licenses.
- **`alpine:3`** (runtime). Alpine Linux is a collection of packages under their own licenses (musl is MIT, BusyBox is GPL-2.0-only, and so on); see the Alpine package pages.

## Trademarks

Prometheus and Alpine Linux are trademarks of their owners and are named here only to say what this image is built from.
