{ config
, inputs
, pkgs
, pkgs-unstable
, ...
}: {
  disabledModules = [
    "services/security/tsidp.nix"
  ];

  imports = [
    ./hardware-configuration.nix
    ../../modules/server.nix
    ../../modules/immich
    ../../modules/i915_sriov_dkms.nix
    ./backup.nix
    ./bambuddy.nix
    ./caddy.nix
    ./containers.nix
    ./obsidian.nix
    ./paperless.nix
    ./tailscale-relay.nix
    inputs.tailscale-golink.nixosModules.default
    inputs.tsidp.nixosModules.default
  ];

  boot = {
    # Use the stable by-id path rather than /dev/sda - QEMU/virtio device
    # naming for scsi disks isn't guaranteed stable across reboots, and this
    # has already drifted once (this is the scsi0 disk, holding root+swap).
    loader.grub.device = "/dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi0";
    tmp.cleanOnBoot = true;
  };

  # Enable intel acceleration in custom module
  intelAcceleration.enable = true;

  # Enable i915 SR-IOV DKMS kernel module
  i915SriovDkms.enable = true;

  # Enable Dynamic Downloaded Binary linking in custom module
  ldDynamicLink.enable = true;

  # Generate ACME Certs in custom module
  acmeCertGeneration.enable = true;

  # Custom module enable UDP GRO forwarding and IP forwarding
  ip_forwarding.enable = true;
  gro_forwarding.enable = true;

  sops.secrets.golink = {
    owner = config.services.golink.user;
    group = config.services.golink.group;
    mode = "440";
    sopsFile = ./secrets.yaml;
  };

  sops.secrets.pinchflat = {
    owner = config.services.pinchflat.user;
    group = config.services.pinchflat.group;
    mode = "440";
    sopsFile = ./secrets.yaml;
  };

  services = {
    golink = {
      enable = true;
      tailscaleAuthKeyFile = config.sops.secrets.golink.path;
    };

    tsidp = {
      enable = true;
    };

    pinchflat = {
      enable = true;
      package = pkgs.pinchflat-ngx;
      mediaDir = "/mnt/media/PinchFlat";
      openFirewall = true;
      extraConfig = {
        TZ = "America/Toronto";
      };
      secretsFile = config.sops.secrets.pinchflat.path;
    };
  };

  # nconnect spreads NFS traffic over several TCP connections, so parallel
  # reads (e.g. the immich backup's) aren't serialized on one socket. The
  # kernel shares one NFS client per server and the first mount fixes its
  # nconnect, so every mount from the NAS must use the same value or it
  # silently falls back to whichever mounted first. Only applies on a fresh
  # mount (reboot), not a remount.
  fileSystems =
    let
      nas = share: {
        device = "172.16.0.3:/volume2/${share}";
        fsType = "nfs4";
        options = [ "auto" "x-systemd.automount" "_netdev" "nconnect=4" ];
      };
    in
    {
      "/mnt/media" = nas "Media";
      "/mnt/music" = nas "Music";
      "/mnt/immich" = nas "immich";
    };

  environment.systemPackages = with pkgs; [
    deploy-rs
    immich-cli
  ];

  services.jellyfin = {
    enable = true;
    package = pkgs-unstable.jellyfin;
  };

  # Give jellyfin access to the GPU
  users.users.jellyfin.extraGroups = [ "render" "video" ];

  services.audiobookshelf = {
    enable = true;
    package = pkgs-unstable.audiobookshelf;
    host = "0.0.0.0";
    port = 8081;
  };
  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ 8081 ];

  programs.ssh.knownHosts = {
    "cubxc6s9.repo.borgbase.com".publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMS3185JdDy7ffnr0nLWqVy8FaAQeVh1QYUSiNpW5ESq";
  };

  # Used by the restic "services-remote" job in backup.nix (sftp backend
  # picks up the default identity at /root/.ssh/id_ed25519).
  sops.secrets."borg_ssh_key" = {
    sopsFile = ./secrets.yaml;
    owner = "root";
    path = "/root/.ssh/id_ed25519";
  };

  networking = {
    hostName = "luna";
  };

  services.prometheus.exporters.node.openFirewall = true;

  networking.firewall = {
    enable = true;
    allowedTCPPorts = [
      # HTTP/HTTPS for caddy
      80
      443
      # Bambuddy
      3000
      3002
      8883
      990
      322 # Bambuddy live camera
    ];
    allowedTCPPortRanges = [
      {
        from = 2024;
        to = 2026;
      } # P1S proprietary (Bambuddy)
      {
        from = 50000;
        to = 50009;
      } # VP 1 passive FTP data (Bambuddy)
    ];
    allowedUDPPorts = [
      2021 # SSDP (Bambuddy)
      41642 # Peer relay for Tailscale
    ];
  };

  system.stateVersion = "25.05";
}
