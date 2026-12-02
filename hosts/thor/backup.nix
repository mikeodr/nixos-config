{ config
, pkgs
, ...
}:
let
  paths = [
    "/var/lib/plex/Plex Media Server"
  ];
  exclude = [
    "/var/lib/plex/Plex Media Server/Cache"
    "/var/lib/plex/Plex Media Server/Crash Reports"
  ];

  # Pings this job's uptime-kuma push monitor. $SERVICE_RESULT is set by
  # systemd on the ExecStopPost process that `backupCleanupCommand` becomes,
  # so it reflects whether the job's backup/prune/check commands all
  # succeeded.
  uptimeKumaPing = job: ''
    uri="$(cat ${config.sops.secrets."restic/thor/uptimeuri/${job}".path})"
    if [ "$SERVICE_RESULT" = success ]; then
      ${pkgs.curl}/bin/curl -fsS "$uri?status=up" >/dev/null
    else
      ${pkgs.curl}/bin/curl -fsS "$uri?status=down&msg=${job}" >/dev/null
    fi
  '';
in
{
  sops.secrets."restic/bucket_access" = { };
  sops.secrets."restic/thor/repository" = { };
  sops.secrets."restic/thor/password" = { };
  sops.secrets."restic/thor/uptimeuri/thor" = { };
  sops.secrets."restic/thor/uptimeuri/thor-check" = { };

  services.restic.backups.thor = {
    paths = paths;
    exclude = exclude;
    repositoryFile = config.sops.secrets."restic/thor/repository".path;
    passwordFile = config.sops.secrets."restic/thor/password".path;
    environmentFile = config.sops.secrets."restic/bucket_access".path;
    initialize = true;
    backupPrepareCommand = "systemctl stop plex.service";
    backupCleanupCommand =
      ''
        systemctl start plex.service
      ''
      + uptimeKumaPing "thor";
    timerConfig = {
      OnCalendar = "daily";
      Persistent = true;
    };
    extraOptions = [
      "s3.connections=50"
    ];
    extraBackupArgs = [
      "--pack-size 64"
      "--no-scan"
      "--retry-lock 3h"
    ];
    pruneOpts = [
      "--keep-daily 7"
      "--keep-weekly 2"
      "--keep-monthly 3"
      "--retry-lock 3h"
    ];
  };

  services.restic.backups.thor-check = {
    repositoryFile = config.sops.secrets."restic/thor/repository".path;
    passwordFile = config.sops.secrets."restic/thor/password".path;
    environmentFile = config.sops.secrets."restic/bucket_access".path;
    backupCleanupCommand = uptimeKumaPing "thor-check";
    initialize = false;
    runCheck = true;
    extraOptions = [
      "s3.connections=50"
    ];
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
