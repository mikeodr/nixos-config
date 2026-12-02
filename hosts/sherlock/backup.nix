{ config, ... }:
let
  inherit (config.services.grafana) dataDir;
in
{
  # grafana.db holds dashboards, users, datasources and alert config.
  # Prometheus TSDB and alertmanager state are intentionally not backed up:
  # metrics history is expendable and alertmanager only keeps silences.
  backups.restic.jobs.sherlock = {
    paths = [ dataDir ];
    exclude = [
      "${dataDir}/plugins"
      "${dataDir}/png"
    ];
    # Stop grafana so the SQLite DB is consistent on disk.
    stopServices = [ "grafana.service" ];
  };
}
