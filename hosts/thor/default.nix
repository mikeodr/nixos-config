{ inputs
, pkgs
, ...
}: {
  imports = [
    ./hardware-configuration.nix
    ../../modules/server.nix
    ../../modules/i915_sriov_dkms.nix
    ./plex.nix
    ./backup.nix
    inputs.intel-gpu-exporter.nixosModules.default
  ];

  gro_forwarding.enable = true;

  boot = {
    loader.grub.device = "/dev/sda";
    tmp.cleanOnBoot = true;
  };

  # Custom module settings
  intelAcceleration.enable = true;
  acmeCertGeneration.enable = true;
  i915SriovDkms.enable = true;

  networking = {
    hostName = "thor";
    enableIPv6 = true;
  };

  fileSystems."/mnt/media" = {
    device = "172.16.0.3:/volume2/Media";
    fsType = "nfs4";
    options = [ "auto" "x-systemd.automount" "_netdev" ];
  };

  systemd.services = {
    auto-reboot = {
      description = "Reboot Service";
      startAt = [ "Tue 03:00:00" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "/run/current-system/sw/bin/reboot";
      };
    };
  };

  environment.systemPackages = with pkgs; [
    openssl
  ];

  services.prometheus.exporters.node.openFirewall = true;

  system.stateVersion = "24.05";
}
