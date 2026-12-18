#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

docs=(
  README.md
  charts/nantian-gw/VALUES.md
  .github/workflows/build-latest.yml
  .github/workflows/release.yml
)
canonical_chart_repo_url='https://chart.nantian.dev'
legacy_chart_repo_host='charts.nantian.dev'
combined="$(mktemp)"
trap 'rm -f "$combined"' EXIT

cat "${docs[@]}" >"$combined"

default_image_tag="$(python3 - charts/nantian-gw/values.yaml <<'PYPARSE'
import sys
from pathlib import Path

import yaml

values = yaml.safe_load(Path(sys.argv[1]).read_text())
tags = {
    "controlplane": (values.get("controlplane") or {}).get("image", {}).get("tag"),
    "dataplane": (values.get("dataplane") or {}).get("image", {}).get("tag"),
    "dashboard": (values.get("dashboard") or {}).get("image", {}).get("tag"),
}
if len(set(tags.values())) != 1:
    raise SystemExit(f"chart component image default tags diverge: {tags}")
tag = next(iter(tags.values()))
if not tag:
    raise SystemExit("chart component image default tag must not be empty")
print(tag)
PYPARSE
)"

if ! grep -F "$canonical_chart_repo_url" "$combined" >/dev/null; then
  echo "chart docs must mention $canonical_chart_repo_url" >&2
  exit 1
fi

if grep -F "https://${legacy_chart_repo_host}" "$combined" >/dev/null; then
  echo "chart docs must use $canonical_chart_repo_url" >&2
  exit 1
fi

if grep -E 'default `?tag`? is an immutable `?sha-|默认 `?tag`? 是.*不可变 `?sha-' "$combined" >/dev/null; then
  echo "chart docs still claim the default image tag is sha-pinned" >&2
  exit 1
fi

if grep -E 'defaults? use the `latest` tag|default `?tag`? is `?latest|默认使用了? `latest` tag|默认 `tag` 是 `?latest' "$combined" >/dev/null; then
  echo "chart docs still claim the default image tag is latest" >&2
  exit 1
fi

if ! grep -F "$default_image_tag" "$combined" >/dev/null; then
  echo "chart docs must describe the current default image tag ($default_image_tag)" >&2
  exit 1
fi
