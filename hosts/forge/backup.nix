{ config
, pkgs
, ...
}:
let
  # atticd is a DynamicUser service, so its state lives under
  # /var/lib/private/atticd. Only server.db is backed up: it holds every
  # cache's signing keypair and config, which can't be regenerated without
  # re-keying trusted-public-keys on all hosts. storage/ (NAR chunks) is
  # deliberately excluded - it's a cache, repopulated by CI pushes.
  stateDir = "/var/lib/private/atticd";
  paths = [
    "${stateDir}/server.db"
  ];
  # Pings this job's uptime-kuma push monitor. $SERVICE_RESULT is set by
  # systemd on the ExecStopPost process that `backupCleanupCommand` becomes,
  # so it reflects whether the job's backup/prune/check commands all
  # succeeded.
  uptimeKumaPing = job: ''
    uri="$(cat ${config.sops.secrets."restic/forge/uptimeuri/${job}".path})"
    if [ "$SERVICE_RESULT" = success ]; then
      ${pkgs.curl}/bin/curl -fsS "$uri?status=up" >/dev/null
    else
      ${pkgs.curl}/bin/curl -fsS "$uri?status=down&msg=${job}" >/dev/null
    fi
  '';
in
{
  sops.secrets."restic/bucket_access" = { };
  sops.secrets."restic/forge/repository" = { };
  sops.secrets."restic/forge/password" = { };
  sops.secrets."restic/forge/uptimeuri/forge" = { };
  sops.secrets."restic/forge/uptimeuri/forge-check" = { };

  services.restic.backups.forge = {
    inherit paths;
    repositoryFile = config.sops.secrets."restic/forge/repository".path;
    passwordFile = config.sops.secrets."restic/forge/password".path;
    environmentFile = config.sops.secrets."restic/bucket_access".path;
    initialize = true;
    # Stop atticd so the SQLite DB is consistent on disk.
    backupPrepareCommand = "systemctl stop atticd.service";
    backupCleanupCommand =
      ''
        systemctl start atticd.service
      ''
      + uptimeKumaPing "forge";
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

  services.restic.backups.forge-check = {
    repositoryFile = config.sops.secrets."restic/forge/repository".path;
    passwordFile = config.sops.secrets."restic/forge/password".path;
    environmentFile = config.sops.secrets."restic/bucket_access".path;
    backupCleanupCommand = uptimeKumaPing "forge-check";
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
