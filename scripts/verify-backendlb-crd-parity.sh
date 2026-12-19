#!/usr/bin/env bash
set -euo pipefail

chart_dir="${CHART_DIR:-charts/nantian-gw}"
tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

gateway_crd="${GATEWAY_BACKENDLB_CRD:-}"
if [[ -z "$gateway_crd" ]]; then
  candidate="${GATEWAY_REPO_DIR:-../gateway}/deploy/kubernetes/base/backendlbpolicy-crd.yaml"
  if [[ -f "$candidate" ]]; then
    gateway_crd="$candidate"
  fi
fi
if [[ -z "$gateway_crd" ]]; then
  gateway_ref="${GATEWAY_REF:-main}"
  gateway_crd="$tmp_dir/backendlbpolicy-crd.yaml"
  curl -fsSL --retry 5 --retry-all-errors --connect-timeout 20 \
    "https://raw.githubusercontent.com/nantian-gw/gateway/${gateway_ref}/deploy/kubernetes/base/backendlbpolicy-crd.yaml" \
    -o "$gateway_crd"
fi

helm template nantian-gw "$chart_dir" --set featureMode=experimental > "$tmp_dir/render.yaml"

if ! python3 - "$tmp_dir/render.yaml" "$gateway_crd" <<'PY'
import difflib
import json
import sys
from pathlib import Path

import yaml

CRD_NAME = "backendlbpolicies.gateway.networking.k8s.io"


def load_crd(path: str):
    for doc in yaml.safe_load_all(Path(path).read_text()):
        if (
            isinstance(doc, dict)
            and doc.get("kind") == "CustomResourceDefinition"
            and (doc.get("metadata") or {}).get("name") == CRD_NAME
        ):
            return doc
    raise SystemExit(f"{CRD_NAME} CRD not found in {path}")


def normalize(doc: dict) -> str:
    doc = json.loads(json.dumps(doc))
    annotations = (doc.get("metadata") or {}).get("annotations")
    if isinstance(annotations, dict):
        annotations.pop("api-approved.kubernetes.io", None)
        if not annotations:
            doc["metadata"].pop("annotations", None)
    return json.dumps(doc, indent=2, sort_keys=True)


rendered = normalize(load_crd(sys.argv[1]))
gateway = normalize(load_crd(sys.argv[2]))
if rendered != gateway:
    print(f"Helm {CRD_NAME} CRD schema drifted from gateway manifest:", file=sys.stderr)
    print(
        "\n".join(
            difflib.unified_diff(
                gateway.splitlines(),
                rendered.splitlines(),
                fromfile="gateway manifest",
                tofile="helm chart render",
                lineterm="",
            )
        ),
        file=sys.stderr,
    )
    raise SystemExit(1)
PY
then
  echo "BackendLBPolicy CRD in the chart drifted from the gateway manifest. Sync charts/nantian-gw/templates/backendlb-crd.yaml from gateway/deploy/kubernetes/base/backendlbpolicy-crd.yaml." >&2
  exit 1
fi

echo "BackendLBPolicy CRD matches the gateway manifest"
