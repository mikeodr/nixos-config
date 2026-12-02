# Restic backup jobs with uptime-kuma push monitoring.
#
# Each entry in `backups.restic.jobs.<name>` generates:
#   - services.restic.backups.<name>        the backup itself
#   - services.restic.backups.<name>-check  weekly integrity check (optional)
#   - the sops secrets both jobs need
#
# Secrets (in the default sops file, secrets/secrets.yaml):
#   restic/<secretPrefix>/repository        remote repository URL (unless `repository` is set)
#   restic/<secretPrefix>/password          repository password
#   restic/bucket_access                    S3/B2 credentials (env file, remote repos only)
#   restic/<hostname>/uptimeuri/<job>       uptime-kuma push URL, one per job and check job
{ config
, lib
, pkgs
, ...
}:
let
  inherit (lib) mkOption types;

  cfg = config.backups.restic;
  host = config.networking.hostName;
  secretPath = name: config.sops.secrets.${name}.path;

  # Pings the job's uptime-kuma push monitor. $SERVICE_RESULT is set by
  # systemd on the ExecStopPost process that `backupCleanupCommand` becomes,
  # so it reflects whether the job's backup/prune/check commands all
  # succeeded.
  uptimeKumaPing = job: ''
    uri="$(cat ${secretPath "restic/${host}/uptimeuri/${job}"})"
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

  jobModule = { name, config, ... }: {
    options = {
      paths = mkOption {
        type = types.listOf types.str;
        description = "Paths to back up.";
      };

      exclude = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Patterns to exclude.";
      };

      secretPrefix = mkOption {
        type = types.str;
        default = host;
        description = "Secrets are read from restic/<secretPrefix>/{repository,password}.";
      };

      repository = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = ''
          Local repository path. When null (the default) the repository URL
          is read from the restic/<secretPrefix>/repository secret and the
          job is treated as remote (S3/B2 credentials and tuning applied).
        '';
      };

      stopServices = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = ''
          Units stopped before the backup and started again afterwards, so
          their on-disk state is consistent.
        '';
      };

      prepare = mkOption {
        type = types.lines;
        default = "";
        description = ''
          Extra commands run after `stopServices` are stopped, before the
          backup. Runs under `set -euo pipefail`; a failure fails the job.
        '';
      };

      requiresMounts = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Mount points the backup unit requires (RequiresMountsFor).";
      };

      noScan = mkOption {
        type = types.bool;
        default = false;
        description = "Pass --no-scan; worthwhile for large repositories.";
      };

      schedule = mkOption {
        type = types.str;
        default = "daily";
        description = "systemd OnCalendar expression for the backup.";
      };

      prune = {
        daily = mkOption { type = types.int; default = 7; };
        weekly = mkOption { type = types.int; default = 2; };
        monthly = mkOption { type = types.int; default = 3; };
      };

      check = {
        enable = mkOption {
          type = types.bool;
          default = config.repository == null;
          defaultText = "true for remote repositories";
          description = "Generate a <name>-check job verifying repository integrity.";
        };

        schedule = mkOption {
          type = types.str;
          default = "Mon *-*-* 05:00:00";
        };

        # Reads a subset of the actual data each run rather than the full
        # repo, to limit egress while still catching bitrot over time.
        readDataSubset = mkOption {
          type = types.str;
          default = "5%";
        };
      };
    };
  };

  isRemote = job: job.repository == null;

  # Settings shared by a job and its check job.
  repoSettings = job:
    (if isRemote job then {
      repositoryFile = secretPath "restic/${job.secretPrefix}/repository";
      environmentFile = secretPath "restic/bucket_access";
      extraOptions = [ "s3.connections=50" ];
    } else {
      inherit (job) repository;
    })
    // {
      passwordFile = secretPath "restic/${job.secretPrefix}/password";
    };

  stopped = job: lib.concatStringsSep " " job.stopServices;
  hasPrepare = job: job.stopServices != [ ] || job.prepare != "";

  backupJob = name: job: repoSettings job // {
    inherit (job) paths exclude;
    initialize = true;
    backupPrepareCommand = lib.mkIf (hasPrepare job) "${pkgs.writeShellScript "restic-${name}-prepare" ''
      set -euo pipefail
      ${lib.optionalString (job.stopServices != [ ]) "systemctl stop ${stopped job}"}
      ${job.prepare}
    ''}";
    backupCleanupCommand =
      lib.optionalString (job.stopServices != [ ]) ''
        systemctl start ${stopped job}
      ''
      + uptimeKumaPing name;
    timerConfig = {
      OnCalendar = job.schedule;
      Persistent = true;
    };
    extraBackupArgs =
      lib.optional (isRemote job) "--pack-size 64"
        ++ lib.optional job.noScan "--no-scan"
        ++ [ "--retry-lock 3h" ];
    pruneOpts = [
      "--keep-daily ${toString job.prune.daily}"
      "--keep-weekly ${toString job.prune.weekly}"
      "--keep-monthly ${toString job.prune.monthly}"
      "--retry-lock 3h"
    ];
  };

  checkJob = name: job: repoSettings job // {
    initialize = false;
    runCheck = true;
    backupCleanupCommand = uptimeKumaPing "${name}-check";
    checkOpts = [
      "--read-data-subset=${job.check.readDataSubset}"
      "--retry-lock 3h"
    ];
    timerConfig = {
      OnCalendar = job.check.schedule;
      Persistent = true;
    };
  };

  jobSecrets = name: job:
    [
      "restic/${job.secretPrefix}/password"
      "restic/${host}/uptimeuri/${name}"
    ]
    ++ lib.optionals (isRemote job) [
      "restic/bucket_access"
      "restic/${job.secretPrefix}/repository"
    ]
    ++ lib.optional job.check.enable "restic/${host}/uptimeuri/${name}-check";
in
{
  options.backups.restic.jobs = mkOption {
    type = types.attrsOf (types.submodule jobModule);
    default = { };
    description = "Restic backup jobs; see the header of modules/restic.nix.";
  };

  config = lib.mkIf (cfg.jobs != { }) {
    services.restic.backups = lib.mkMerge (lib.mapAttrsToList
      (name: job:
        { ${name} = backupJob name job; }
        // lib.optionalAttrs job.check.enable { "${name}-check" = checkJob name job; })
      cfg.jobs);

    systemd.services = lib.mapAttrs'
      (name: job: lib.nameValuePair "restic-backups-${name}" {
        unitConfig.RequiresMountsFor = job.requiresMounts;
      })
      (lib.filterAttrs (_: job: job.requiresMounts != [ ]) cfg.jobs);

    sops.secrets = lib.genAttrs
      (lib.unique (lib.concatLists (lib.mapAttrsToList jobSecrets cfg.jobs)))
      (_: { });
  };
}
