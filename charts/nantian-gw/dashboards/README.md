# Grafana Dashboards

Exported Grafana dashboard JSON files referenced by `templates/grafana-dashboards.yaml`.

- `overview.json`: global data plane traffic, 5xx error ratio, P99 latency, xDS push latency, and reconcile failures.

Enable via:
```yaml
observability:
  grafana:
    dashboards:
      enabled: true
```
