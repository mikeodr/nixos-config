# Restic backup jobs with uptime-kuma push monitoring.
#
# Each entry in `backups.restic.jobs.<name>` generates:
#   - services.restic.backups.<name>        the backup itself
#   - services.restic.backups.<name>-check  weekly integrity check (optional)
#   - the sops secrets both jobs need
#
# Backends (`backend`):
#   s3          repository URL from a secret, S3/B2 credentials from restic/bucket_access
#   local       `repository` is a local path
#   rclone-ssh  `rclone serve restic --stdio` over SSH (e.g. rsync.net); the SSH
#               destination (user@host) is read from the repository secret at
#               runtime. Intended
#               for append-only setups where the server forces
#               `rclone serve restic --stdio --append-only <path>` on the key;
#               pair with `prune.enable = false`, since forget/prune would be
#               rejected and fail every run.
#
# Secrets (in the default sops file, secrets/secrets.yaml):
#   restic/<secretPrefix>/repository        repository URL (s3), or SSH user@host (rclone-ssh)
#   restic/<secretPrefix>/password          repository password
#   restic/bucket_access                    S3/B2 credentials (env file, s3 backend only)
#   <ssh.keySecret>                         SSH private key (rclone-ssh backend only)
#   <ssh.hostKeySecret>                     server host key, "<type> <base64>" (rclone-ssh backend only)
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
    # Retries cover ~45s of any error (refused, 502): when the job's own
    # stopServices include uptime-kuma, it's still starting up right here.
    curl="${pkgs.curl}/bin/curl -fsS --connect-timeout 10 --max-time 20 --retry 5 --retry-all-errors --retry-max-time 45"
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
        description = "Local repository path (local backend only).";
      };

      backend = mkOption {
        type = types.enum [ "s3" "local" "rclone-ssh" ];
        default = if config.repository != null then "local" else "s3";
        defaultText = ''"local" if `repository` is set, otherwise "s3"'';
        description = "Repository backend; see the header of modules/restic.nix.";
      };

      ssh = {
        hostKeySecret = mkOption {
          type = types.str;
          default = "restic/${config.secretPrefix}/host_key";
          defaultText = "restic/<secretPrefix>/host_key";
          description = ''
            sops secret holding the server's public host key as
            "<type> <base64>", e.g. from `ssh-keyscan -t ed25519 <host>` with
            the hostname dropped (rclone-ssh backend). Rendered into a
            per-job known_hosts file and pinned via HostKeyAlias, so it
            doesn't depend on the hostname in the repository secret.
          '';
        };

        keySecret = mkOption {
          type = types.str;
          default = "restic/${config.secretPrefix}/ssh_key";
          defaultText = "restic/<secretPrefix>/ssh_key";
          description = "sops secret holding the SSH private key (rclone-ssh backend).";
        };

        path = mkOption {
          type = types.str;
          default = name;
          description = ''
            Repository path on the server. Ignored if the server forces a
            command on the key (the forced command picks the path).
          '';
        };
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

      readConcurrency = mkOption {
        type = types.nullOr types.ints.positive;
        default = null;
        description = ''
          Files read in parallel (--read-concurrency; restic's default is 2).
          Raise for sources on network storage or spinning-disk arrays,
          where more outstanding reads hide per-file latency.
        '';
      };

      schedule = mkOption {
        type = types.str;
        default = "daily";
        description = "systemd OnCalendar expression for the backup.";
      };

      prune = {
        enable = mkOption {
          type = types.bool;
          default = true;
          description = ''
            Run `forget --prune` after each backup. Disable for append-only
            repositories and prune from a trusted machine instead.
          '';
        };
        daily = mkOption { type = types.int; default = 7; };
        weekly = mkOption { type = types.int; default = 2; };
        monthly = mkOption { type = types.int; default = 3; };
      };

      check = {
        enable = mkOption {
          type = types.bool;
          default = config.backend != "local";
          defaultText = "true for non-local repositories";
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

  isRemote = job: job.backend != "local";

  # restic runs `<rclone.program> <rclone.args> <path>`; the program is a
  # wrapper that reads the SSH destination from the repository secret at
  # runtime and runs rclone on the far side. The upstream module splices
  # extraOptions into shell and ExecStart unquoted, hence the quoting.
  # --append-only here is only a client-side default; real enforcement has to
  # be a forced command on the server.
  rcloneSshOptions = name: job:
    let
      alias = "restic-${name}";
      knownHosts = config.sops.templates."${alias}-known-hosts".path;
      wrapper = pkgs.writeShellScript "${alias}-ssh" ''
        set -euo pipefail
        dest="$(< ${secretPath "restic/${job.secretPrefix}/repository"})"
        dest="''${dest//[[:space:]]/}"
        if [ -z "$dest" ]; then
          echo "${alias}-ssh: empty SSH destination in restic/${job.secretPrefix}/repository" >&2
          exit 1
        fi
        exec ${pkgs.openssh}/bin/ssh \
          -i ${secretPath job.ssh.keySecret} \
          -o IdentitiesOnly=yes \
          -o StrictHostKeyChecking=yes \
          -o UserKnownHostsFile=${knownHosts} \
          -o HostKeyAlias=${alias} \
          -o BatchMode=yes \
          -o ServerAliveInterval=60 \
          -- "$dest" rclone "$@"
      '';
    in
    [
      "rclone.program=${wrapper}"
      (lib.escapeShellArg "rclone.args=serve restic --stdio --append-only")
    ];

  # Settings shared by a job and its check job.
  repoSettings = name: job:
    {
      s3 = {
        repositoryFile = secretPath "restic/${job.secretPrefix}/repository";
        environmentFile = secretPath "restic/bucket_access";
        extraOptions = [ "s3.connections=50" ];
      };
      local = {
        inherit (job) repository;
      };
      rclone-ssh = {
        repository = "rclone:${job.ssh.path}";
        extraOptions = rcloneSshOptions name job;
      };
    }.${job.backend}
    // {
      passwordFile = secretPath "restic/${job.secretPrefix}/password";
    };

  stopped = job: lib.concatStringsSep " " job.stopServices;
  hasPrepare = job: job.stopServices != [ ] || job.prepare != "";

  backupJob = name: job: repoSettings name job // {
    inherit (job) paths exclude;
    initialize = false;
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
        ++ lib.optional (job.readConcurrency != null) "--read-concurrency ${toString job.readConcurrency}"
        ++ [ "--retry-lock 3h" ];
    pruneOpts = lib.optionals job.prune.enable [
      "--keep-daily ${toString job.prune.daily}"
      "--keep-weekly ${toString job.prune.weekly}"
      "--keep-monthly ${toString job.prune.monthly}"
      "--retry-lock 3h"
    ];
  };

  checkJob = name: job: repoSettings name job // {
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
    ++ lib.optionals (job.backend == "s3") [
      "restic/bucket_access"
      "restic/${job.secretPrefix}/repository"
    ]
    ++ lib.optionals (job.backend == "rclone-ssh") [
      "restic/${job.secretPrefix}/repository"
      job.ssh.keySecret
      job.ssh.hostKeySecret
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
    assertions = lib.mapAttrsToList
      (name: job: {
        assertion = (job.backend == "local") == (job.repository != null);
        message = "backups.restic.jobs.${name}: `repository` must be set for, and only for, the local backend.";
      })
      cfg.jobs;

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

    sops.templates = lib.mapAttrs'
      (name: job: lib.nameValuePair "restic-${name}-known-hosts" {
        content = "restic-${name} ${config.sops.placeholder.${job.ssh.hostKeySecret}}\n";
      })
      (lib.filterAttrs (_: job: job.backend == "rclone-ssh") cfg.jobs);

    sops.secrets = lib.genAttrs
      (lib.unique (lib.concatLists (lib.mapAttrsToList jobSecrets cfg.jobs)))
      (_: { });
  };
}
