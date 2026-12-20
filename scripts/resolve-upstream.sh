#!/usr/bin/env bash
# Resolve what to build: the newest stable upstream smartctl_exporter release and the Go version it needs.
#
#   scripts/resolve-upstream.sh [tag]     (no tag: the newest stable release)
#
# Prints key=value lines (appended to $GITHUB_OUTPUT when that is set):
#   upstream_tag  e.g. v0.15.0
#   version       e.g. 0.15.0   (this is also the image tag)
#   go_version    e.g. 1.26     (the "go" line of upstream's go.mod at that tag, major.minor; the build stage is golang:<it>-bookworm)
#
# Needs: gh (authenticated via GH_TOKEN) and curl-free GitHub API access only.
set -euo pipefail

upstream="prometheus-community/smartctl_exporter"
tag="${1:-}"
if [ -z "$tag" ]; then
  # releases/latest = newest published release that is neither a draft nor a pre-release.
  tag="$(gh api "repos/${upstream}/releases/latest" --jq .tag_name)"
fi
[[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "unexpected upstream tag: $tag" >&2; exit 1; }
version="${tag#v}"

gomod="$(gh api "repos/${upstream}/contents/go.mod?ref=${tag}" -H "Accept: application/vnd.github.raw")"
go_version="$(printf '%s\n' "$gomod" | sed -n 's/^go \([0-9][0-9]*\.[0-9][0-9]*\).*/\1/p' | head -n1)"
[[ "$go_version" =~ ^[0-9]+\.[0-9]+$ ]] || { echo "could not read the go version from upstream's go.mod at $tag" >&2; exit 1; }

out() { echo "$1=$2"; [ -z "${GITHUB_OUTPUT:-}" ] || echo "$1=$2" >> "$GITHUB_OUTPUT"; }
out upstream_tag "$tag"
out version "$version"
out go_version "$go_version"
