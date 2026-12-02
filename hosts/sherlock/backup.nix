{ config
, pkgs
, ...
}:
let
  # grafana.db holds dashboards, users, datasources and alert config.
  # Prometheus TSDB and alertmanager state are intentionally not backed up:
  # metrics history is expendable and alertmanager only keeps silences.
  paths = [
    config.services.grafana.dataDir
  ];
  exclude = [
    "${config.services.grafana.dataDir}/plugins"
    "${config.services.grafana.dataDir}/png"
  ];
  # Pings this job's uptime-kuma push monitor. $SERVICE_RESULT is set by
  # systemd on the ExecStopPost process that `backupCleanupCommand` becomes,
  # so it reflects whether the job's backup/prune/check commands all
  # succeeded.
  uptimeKumaPing = job: ''
    uri="$(cat ${config.sops.secrets."restic/sherlock/uptimeuri/${job}".path})"
    if [ "$SERVICE_RESULT" = success ]; then
      ${pkgs.curl}/bin/curl -fsS "$uri?status=up" >/dev/null
    else
      ${pkgs.curl}/bin/curl -fsS "$uri?status=down&msg=${job}" >/dev/null
    fi
  '';
in
{
  sops.secrets."restic/bucket_access" = { };
  sops.secrets."restic/sherlock/repository" = { };
  sops.secrets."restic/sherlock/password" = { };
  sops.secrets."restic/sherlock/uptimeuri/sherlock" = { };
  sops.secrets."restic/sherlock/uptimeuri/sherlock-check" = { };

  services.restic.backups.sherlock = {
    inherit paths exclude;
    repositoryFile = config.sops.secrets."restic/sherlock/repository".path;
    passwordFile = config.sops.secrets."restic/sherlock/password".path;
    environmentFile = config.sops.secrets."restic/bucket_access".path;
    initialize = true;
    # Stop grafana so the SQLite DB is consistent on disk.
    backupPrepareCommand = "systemctl stop grafana.service";
    backupCleanupCommand =
      ''
        systemctl start grafana.service
      ''
      + uptimeKumaPing "sherlock";
    timerConfig = {
      OnCalendar = "daily";
      Persistent = true;
    };
    extraBackupArgs = [
      "--retry-lock 3h"
    ];
    pruneOpts = [
      "--keep-daily 7"
      "--keep-weekly 2"
      "--keep-monthly 3"
      "--retry-lock 3h"
    ];
  };

  services.restic.backups.sherlock-check = {
    repositoryFile = config.sops.secrets."restic/sherlock/repository".path;
    passwordFile = config.sops.secrets."restic/sherlock/password".path;
    environmentFile = config.sops.secrets."restic/bucket_access".path;
    backupCleanupCommand = uptimeKumaPing "sherlock-check";
    initialize = false;
    runCheck = true;
    checkOpts = [
      "--read-data-subset=5%"
      "--retry-lock 3h"
    ];
    timerConfig = {
      OnCalendar = "Mon *-*-* 05:00:00";
      Persistent = true;
    };
  };
}
