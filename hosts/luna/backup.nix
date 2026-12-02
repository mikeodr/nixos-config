{ config
, lib
, pkgs
, ...
}:
let
  # Shared between the "services" and "services-remote" restic jobs below.
  servicePaths = [
    "/var/lib/audiobookshelf/metadata/backups"
    "/var/lib/bambuddy/data"
    "/var/lib/couchdb"
    "/var/lib/freshrss"
    "/var/lib/golink"
    "/var/lib/jellyfin"
    "/var/lib/lidarr"
    "/var/lib/nzbget/nzbget.conf"
    "/var/lib/overseerr"
    "/var/lib/paperless/data"
    "/var/lib/paperless/media"
    # pg_dump of the paperless-db container, written by servicesPrepare.
    # pgdata/ itself is not backed up - copying a live Postgres data dir
    # isn't crash-consistent.
    paperlessDumpDir
    "/var/lib/pinchflat/db"
    "/var/lib/pods/mealie/data"
    "/var/lib/prowlarr"
    "/var/lib/radarr"
    "/var/lib/sonarr"
    "/var/stirlingpdf"
    # DynamicUser services keep their state under /var/lib/private.
    "/var/lib/private/ntfy-sh"
    "/var/lib/private/tsidp"
  ];

  serviceExcludes = [
    # Regenerable: re-fetched from metadata providers on library scan.
    "/var/lib/jellyfin/metadata"
    "/var/lib/jellyfin/log"
    "/var/stirlingpdf/logs"
  ];

  paperlessDumpDir = "/var/lib/paperless/db-dump";

  # Services stopped for the duration of the backup so their on-disk state
  # is consistent. paperless-app is stopped (not paperless-db) so documents
  # and the DB dump match; the DB has to stay up for pg_dump.
  stoppedServices = [
    "jellyfin.service"
    "couchdb.service"
    "docker-paperless-app.service"
  ];

  servicesPrepare = pkgs.writeShellScript "restic-services-prepare" ''
    set -euo pipefail
    systemctl stop ${lib.concatStringsSep " " stoppedServices}
    mkdir -p ${paperlessDumpDir}
    ${pkgs.docker}/bin/docker exec paperless-db \
      sh -c 'pg_dump -U "$POSTGRES_USER" -d paperless --format=custom' \
      > ${paperlessDumpDir}/paperless.dump.tmp
    mv ${paperlessDumpDir}/paperless.dump.tmp ${paperlessDumpDir}/paperless.dump
  '';

  servicesCleanup = ''
    systemctl start ${lib.concatStringsSep " " stoppedServices}
  '';

  # Pings this job's uptime-kuma push monitor. $SERVICE_RESULT is set by
  # systemd on the ExecStopPost process that `backupCleanupCommand` becomes,
  # so it reflects whether the job's backup/prune/check commands all
  # succeeded.
  uptimeKumaPing = job: ''
    uri="$(cat ${config.sops.secrets."restic/luna/uptimeuri/${job}".path})"
    # Uptime Kuma's UI copies push URLs with a default query string
    # (?status=up&msg=OK&ping=). Strip it so the status appended below is
    # the only one - otherwise a failed run would still be reported as up.
    uri="''${uri%%\?*}"
    # Bounded: an unreachable endpoint must not hang ExecStopPost until
    # systemd's stop timeout kills it (which marks a good backup as failed).
    curl="${pkgs.curl}/bin/curl -fsS --connect-timeout 10 --max-time 30 --retry 2"
    if [ "$SERVICE_RESULT" = success ]; then
      $curl "$uri?status=up" >/dev/null
    else
      $curl "$uri?status=down&msg=${job}" >/dev/null
    fi
  '';
in
{
  sops.secrets."restic/bucket_access" = { };
  sops.secrets."restic/immich/repository" = { };
  sops.secrets."restic/immich/password" = { };
  sops.secrets."restic/luna/repository" = { };
  sops.secrets."restic/luna/password" = { };
  sops.secrets."restic/luna/uptimeuri/immich" = { };
  sops.secrets."restic/luna/uptimeuri/immich-check" = { };
  sops.secrets."restic/luna/uptimeuri/services" = { };
  sops.secrets."restic/luna/uptimeuri/services-remote" = { };
  sops.secrets."restic/luna/uptimeuri/services-remote-check" = { };

  # Immich's docs (docs.immich.app/administration/backup-and-restore) list
  # upload/ and library/ as the directories holding original assets that
  # must be backed up; thumbs/ and encoded-video/ are regenerable caches
  # that are safe to skip. backups/ holds Immich's own daily pg_dump of the
  # database and is included so the DB stays backed up alongside the media.
  services.restic.backups.immich = {
    paths = [ "/mnt/immich" ];
    exclude = [
      "/mnt/immich/thumbs"
      "/mnt/immich/encoded-video"
    ];
    repositoryFile = config.sops.secrets."restic/immich/repository".path;
    passwordFile = config.sops.secrets."restic/immich/password".path;
    environmentFile = config.sops.secrets."restic/bucket_access".path;
    backupCleanupCommand = uptimeKumaPing "immich";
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
      "--keep-weekly 4"
      "--keep-monthly 6"
      "--retry-lock 3h"
    ];
  };

  # Check-only job: verifies repository/pack integrity against the remote
  # (not the /mnt/immich mount), so it doesn't need RequiresMountsFor. Reads
  # a subset of the actual data each run rather than the full repo, to limit
  # B2 egress while still catching bitrot/corruption over time.
  services.restic.backups.immich-check = {
    repositoryFile = config.sops.secrets."restic/immich/repository".path;
    passwordFile = config.sops.secrets."restic/immich/password".path;
    environmentFile = config.sops.secrets."restic/bucket_access".path;
    backupCleanupCommand = uptimeKumaPing "immich-check";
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

  systemd.services."restic-backups-immich".unitConfig.RequiresMountsFor = [ "/mnt/immich" ];

  services.restic.backups.services = {
    paths = servicePaths;
    exclude = serviceExcludes;
    repository = "/mnt/media/resticBackup/luna";
    passwordFile = config.sops.secrets."restic/luna/password".path;
    backupPrepareCommand = "${servicesPrepare}";
    backupCleanupCommand = servicesCleanup + uptimeKumaPing "services";
    timerConfig = {
      OnCalendar = "daily";
      Persistent = true;
    };
    pruneOpts = [
      "--keep-daily 7"
      "--keep-weekly 2"
      "--keep-monthly 3"
    ];
  };

  systemd.services."restic-backups-services".unitConfig.RequiresMountsFor = [ "/mnt/media" ];

  # Offsite counterpart of the job above, converted from the old
  services.restic.backups.services-remote = {
    paths = servicePaths;
    exclude = serviceExcludes;
    repositoryFile = config.sops.secrets."restic/luna/repository".path;
    passwordFile = config.sops.secrets."restic/luna/password".path;
    environmentFile = config.sops.secrets."restic/bucket_access".path;
    initialize = false;
    backupPrepareCommand = "${servicesPrepare}";
    backupCleanupCommand = servicesCleanup + uptimeKumaPing "services-remote";
    timerConfig = {
      # Offset from the local "services" job (midnight): both stop/start the
      # same services and write the same pg_dump, so they must not overlap.
      OnCalendar = "*-*-* 03:00:00";
      Persistent = true;
    };
    extraOptions = [
      "s3.connections=50"
    ];
    extraBackupArgs = [
      "--pack-size 64"
      "--retry-lock 3h"
    ];
    pruneOpts = [
      "--keep-daily 3"
      "--keep-weekly 2"
      "--keep-monthly 1"
      "--retry-lock 3h"
    ];
  };

  services.restic.backups.services-remote-check = {
    repositoryFile = config.sops.secrets."restic/luna/repository".path;
    passwordFile = config.sops.secrets."restic/luna/password".path;
    environmentFile = config.sops.secrets."restic/bucket_access".path;
    backupCleanupCommand = uptimeKumaPing "services-remote-check";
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
