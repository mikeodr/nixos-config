{ config
, lib
, pkgs
, pkgs-unstable
, ...
}: {
  imports = [
    ./disk-config.nix
    ./hardware-configuration.nix
    ../../modules/server.nix
    ../../modules/ipset-firewall.nix
  ];

  ip_forwarding.enable = true;
  ip_forward_interfaces = [ "enp0s6" ];
  gro_forwarding.enable = true;
  gro_forwarding.interfaces = [ "enp0s6" ];

  boot = {
    tmp.cleanOnBoot = true;
    loader.grub = {
      # no need to set devices, disko will add all devices that have a EF02 partition to the list already
      # devices = [ ];
      efiSupport = true;
      efiInstallAsRemovable = true;
      configurationLimit = 3;
    };
  };

  # The disk can't be grown, so keep the store and logs on a short leash.
  nix = {
    gc = {
      dates = lib.mkForce "daily";
      options = lib.mkForce "--delete-older-than 3d";
    };
    settings = {
      # Deploys use remoteBuild, so builds land here: if free space drops
      # below min-free mid-build, Nix GCs until max-free is available.
      min-free = 3 * 1024 * 1024 * 1024;
      max-free = 8 * 1024 * 1024 * 1024;
    };
  };

  services.journald.settings.Journal.SystemMaxUse = "500M";

  networking.hostName = "tachi";
  networking.domain = "";
  services.openssh.enable = true;

  # Generate ACME Certs in custom module
  acmeCertGeneration.enable = true;

  # Ensure cert renewals reload caddy
  security.acme.certs."unusedbytes.ca".reloadServices = [ "caddy" ];

  # Override the path to include tailscale
  # from https://github.com/NixOS/nixpkgs/blob/6afb255d976f85f3359e4929abd6f5149c323a02/nixos/modules/services/monitoring/uptime-kuma.nix#L50
  systemd.services.uptime-kuma.path = [ pkgs.unixtools.ping pkgs-unstable.tailscale ] ++ lib.optional config.services.uptime-kuma.appriseSupport pkgs.apprise;

  services = {
    uptime-kuma = {
      enable = true;
      appriseSupport = true;
      package = pkgs-unstable.uptime-kuma.overrideAttrs (old: rec {
        version = "2.5.14";
        src = pkgs.fetchFromGitHub {
          owner = "louislam";
          repo = "uptime-kuma";
          tag = version;
          hash = "sha256-roh4Acy6CDA1DU1Ryg8gIkGYZ44OEGJX/KG+v/n2bTE=";
        };
        npmDeps = pkgs.fetchNpmDeps {
          inherit src;
          name = "uptime-kuma-${version}-npm-deps";
          hash = "sha256-N7Cdjd72Cv2UGB7Sy6a4oCKjl4UmPk4M9Djk4aaZXNs=";
        };
      });
    };

    cron = {
      enable = true;
      systemCronJobs = [
        "0 5 * * * systemctl restart caddy-api.service caddy.service"
      ];
    };

    ipsetFirewall = {
      enable = true;
      defaultDrop = true;
      allowedSets = {
        can_ips = {
          uptimerobotIps = true;
          asns = [
            # Rogers Communications
            "AS812" # Primary cable/internet ASN (~5.7M IPs)
            "AS3602" # Rogers Telecom backbone
            "AS19835" # Transit/peering ASN
            "AS26788" # Secondary ASN
            "AS40383" # Rogers subsidiary (RCC-CCTL)

            # Shaw Communications (acquired by Rogers 2023)
            "AS6327" # Primary Shaw ASN (~5.4M IPs)
            "AS10482" # Now under Rogers OrgId
            "AS19075" # Additional block
            "AS25983" # Envision/legacy cable

            # Bell Canada
            "AS577" # Primary wireline/internet ASN (~7M IPs)
            "AS601" # Secondary Bell ASN (BACOM4)
            "AS855" # Legacy Bell/CANET (~1M IPs)
            "AS6539" # Bell wireline (GT-BELL)
            "AS684" # Formerly MTS Manitoba (acquired by Bell)
            "AS7122" # Formerly MTS Manitoba (MTS-ASN)
            "AS36522" # Bell Mobility wireless

            # TELUS
            "AS852" # Primary wireline/internet ASN (~21M IPs)
            "AS14663" # TELUS Mobility wireless
            "AS54719" # Secondary/datacenter (TACE-MCC1320)

            # TekSavvy
            "AS5645" # Primary ASN (~733K IPs)
            "AS20375" # Western Canada operations

            # Oxio (reseller over Cogeco infrastructure)
            "AS398721" # Primary ASN (OXIO-ASN-01)
            "AS400424" # Secondary ASN

            # Cogeco Connexion (Oxio's upstream; Ontario/QC cable)
            "AS7992" # Primary Cogeco ASN
            "AS11290" # Secondary Cogeco ASN

            # Videotron (Quebec; owns Freedom Mobile)
            "AS5769" # Primary Videotron ASN

            # Eastlink (Atlantic Canada cable)
            "AS11260" # Primary Eastlink ASN

            # Distributel (national wholesale reseller)
            "AS11814" # Primary Distributel ASN

            # Beanfield Technologies (Toronto fibre)
            "AS21949" # Primary Beanfield ASN
            "AS40191" # Secondary Beanfield ASN

            # Starlink
            "AS14593"
          ];
        };
      };
    };
  };

  networking = {
    nameservers = [ "1.1.1.1" "1.0.0.1" ];
    firewall = {
      enable = true;
    };
  };

  # Uptime Kuma's state (SQLite DB, uploads). It's a DynamicUser service, so
  # the state lives under /var/lib/private. Goes to its own append-only
  # rsync.net repo, set up like luna's (see hosts/luna/backup.nix): the
  # server forces `rclone serve restic --stdio --append-only <path>` on this
  # job's SSH key, so pruning has to happen from a trusted machine.
  # Secrets: restic/tachi/{repository,password,ssh_key}; the rsync.net host
  # key is shared with luna's jobs.
  backups.restic.jobs.tachi = {
    paths = [ "/var/lib/private/uptime-kuma" ];
    # Stop uptime-kuma so the SQLite DB is consistent on disk.
    stopServices = [ "uptime-kuma.service" ];
    backend = "rclone-ssh";
    ssh.hostKeySecret = "restic/immich/host_key";
    prune.enable = false;
  };

  system.stateVersion = "23.05";
}
