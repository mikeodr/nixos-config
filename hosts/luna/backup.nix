{ pkgs, ... }:
let
  paperlessDumpDir = "/var/lib/paperless/db-dump";

  # Shared between the "services" (local) and "services-remote" jobs.
  services = {
    paths = [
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
      # pg_dump of the paperless-db container, written by `prepare` below.
      # pgdata/ itself is not backed up - copying a live Postgres data dir
      # isn't crash-consistent.
      paperlessDumpDir
      "/var/lib/pinchflat/db"
      "/var/lib/pods/mealie/data"
      "/var/lib/prowlarr"
      "/var/lib/radarr"
      "/var/lib/sonarr"
      "/var/stirlingpdf"
      # tsidp is a DynamicUser service, so its state is under /var/lib/private.
      "/var/lib/private/tsidp"
    ];

    exclude = [
      # Regenerable: re-fetched from metadata providers on library scan.
      "/var/lib/jellyfin/metadata"
      "/var/lib/jellyfin/log"
      "/var/stirlingpdf/logs"
    ];

    # Stopped for the duration of the backup so their on-disk state is
    # consistent. paperless-app is stopped (not paperless-db) so documents
    # and the DB dump match; the DB has to stay up for pg_dump.
    stopServices = [
      "jellyfin.service"
      "couchdb.service"
      "docker-paperless-app.service"
    ];

    prepare = ''
      mkdir -p ${paperlessDumpDir}
      ${pkgs.docker}/bin/docker exec paperless-db \
        sh -c 'pg_dump -U "$POSTGRES_USER" -d paperless --format=custom' \
        > ${paperlessDumpDir}/paperless.dump.tmp
      mv ${paperlessDumpDir}/paperless.dump.tmp ${paperlessDumpDir}/paperless.dump
    '';

    secretPrefix = "luna";
  };
in
{
  backups.restic.jobs = {
    # Immich's docs (docs.immich.app/administration/backup-and-restore) list
    # upload/ and library/ as the directories holding original assets that
    # must be backed up; thumbs/ and encoded-video/ are regenerable caches
    # that are safe to skip. backups/ holds Immich's own daily pg_dump of the
    # database and is included so the DB stays backed up alongside the media.
    # (The check job verifies the remote repo, so it doesn't need the mount.)
    #
    # Goes to an append-only, the server forces
    # `rclone serve restic --stdio --append-only <path>` on the SSH key, so
    # this host can't delete snapshots. Pruning therefore can't run here -
    # do it periodically from a trusted machine with an unrestricted key.
    immich = {
      paths = [ "/mnt/immich" ];
      exclude = [
        "/mnt/immich/thumbs"
        "/mnt/immich/encoded-video"
      ];
      secretPrefix = "immich";
      backend = "rclone-ssh";
      # SSH user@host comes from restic/immich/repository, the private key
      # from restic/immich/ssh_key, the server host key from
      # restic/immich/host_key.
      requiresMounts = [ "/mnt/immich" ];
      noScan = true;
      readConcurrency = 8;
      schedule = "*-*-* 04:00:00";
      prune.enable = false;
    };

    services = services // {
      repository = "/mnt/media/resticBackup/luna";
      requiresMounts = [ "/mnt/media" ];
    };

    # Offsite counterpart of the local job above, in its own append-only
    # repo. The forced command pins one repo path per SSH key, so this job
    # has its own key; the server and therefore the host key are shared with
    # immich. Not pruned here - see the immich comment.
    services-remote = services // {
      backend = "rclone-ssh";
      # Own secrets, separate from the local job's restic/luna/*:
      #   restic/luna-services/repository  SSH user@host
      #   restic/luna-services/password    repo password
      #   restic/luna-services/ssh_key     private key
      secretPrefix = "luna-services";
      ssh.hostKeySecret = "restic/immich/host_key";
      # Offset from the local "services" job (midnight): both stop/start the
      # same services and write the same pg_dump, so they must not overlap.
      schedule = "*-*-* 06:00:00";
      prune.enable = false;
    };
  };
}
