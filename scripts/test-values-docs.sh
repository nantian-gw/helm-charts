#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
chart_dir="$repo_root/charts/nantian-gw"
docs="$chart_dir/VALUES.md"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

python3 - "$docs" "$tmp_dir" <<'PYEXTRACT'
import re
import sys
from pathlib import Path

import yaml

text = Path(sys.argv[1]).read_text()
out_dir = Path(sys.argv[2])
snippets = []
for block in re.findall(r"```yaml\n(.*?)```", text, flags=re.S):
    try:
        data = yaml.safe_load(block)
    except yaml.YAMLError:
        continue
    if not isinstance(data, dict):
        continue
    dashboard = data.get("dashboard")
    ingress = dashboard.get("ingress") if isinstance(dashboard, dict) else None
    if isinstance(ingress, dict) and "tls" in ingress:
        snippets.append(block)
if not snippets:
    raise SystemExit("VALUES.md must include at least one dashboard.ingress values example")
for index, block in enumerate(snippets):
    (out_dir / f"dashboard-ingress-{index}.yaml").write_text(block)
PYEXTRACT

shopt -s nullglob
snippets=("$tmp_dir"/dashboard-ingress-*.yaml)
if [ "${#snippets[@]}" -eq 0 ]; then
  echo "no dashboard ingress examples extracted from VALUES.md" >&2
  exit 1
fi

for snippet in "${snippets[@]}"; do
  name="$(basename "$snippet" .yaml)"
  render="$tmp_dir/$name.render.yaml"
  if ! helm template test "$chart_dir" --values "$snippet" >"$render" 2>"$tmp_dir/$name.err"; then
    echo "VALUES.md example $name fails helm template validation:" >&2
    cat "$tmp_dir/$name.err" >&2
    exit 1
  fi
  python3 - "$render" <<'PYASSERT'
import sys
from pathlib import Path

import yaml

docs = [
    doc
    for doc in yaml.safe_load_all(Path(sys.argv[1]).read_text())
    if isinstance(doc, dict)
]
ingresses = [
    doc
    for doc in docs
    if doc.get("kind") == "Ingress"
    and doc.get("metadata", {}).get("name") == "nantian-gw-dashboard"
]
if not ingresses:
    raise SystemExit("VALUES.md dashboard ingress example did not render the dashboard Ingress")
spec = ingresses[0].get("spec", {})
rules = spec.get("rules") or []
if not rules or rules[0].get("host") != "dashboard.example.com":
    raise SystemExit("VALUES.md dashboard ingress example must render host dashboard.example.com")
tls = spec.get("tls")
if not isinstance(tls, list) or not tls:
    raise SystemExit("VALUES.md dashboard ingress example must render spec.tls as a non-empty list")
entry = tls[0]
if entry.get("secretName") != "dashboard-example-tls":
    raise SystemExit("VALUES.md dashboard ingress example must render secretName dashboard-example-tls")
if "dashboard.example.com" not in (entry.get("hosts") or []):
    raise SystemExit("VALUES.md dashboard ingress example must render tls hosts dashboard.example.com")
PYASSERT
done

echo "VALUES.md dashboard ingress examples validated (${#snippets[@]} snippets)"
