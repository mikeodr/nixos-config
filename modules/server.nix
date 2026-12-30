{ config
, currentSystemUser
, lib
, pkgs
, ...
}: {
  imports = [
    ./cachix.nix
    ./base.nix
    ./certs.nix
    ./intel_acceleration.nix
    ./restic.nix
    ./tailscale.nix
  ];

  options = {
    isVM = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable VM configs";
    };
  };

  config = {
    services.qemuGuest.enable = config.isVM;

    zramSwap.enable = true;

    programs.zsh.enable = true;

    # Decrypted before users are created so it can back hashedPasswordFile.
    sops.secrets.user_password_hash.neededForUsers = true;

    users = {
      users.${currentSystemUser} = {
        shell = pkgs.zsh;
        isNormalUser = true;
        extraGroups = [ "wheel" ];
        # Keep user services (e.g. the Rex server) running while logged out.
        linger = true;
        hashedPasswordFile = config.sops.secrets.user_password_hash.path;
        openssh.authorizedKeys.keys = [
          "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQCjcdyNE+47rLaNLHKsGMTmfaat+DZxt3rUaidtV+aXWICuUvpeZcdgKYiuvDsolqt1uLPVLBczp1M+zrCvB2YjAI9hTgcXscIKmx4zeMowkhQAWQ3m8AA9LcFrv5j+XOtTZlw9FVkaxJf1Yn38/HsazqG2GlP9chyZkl1saxpX2uZon1h49A5HKejR0XpSwZgXTMigjZX1U0o+fHEsUJvgbNjgO9TVS60mA00/HOZGFLeNCe3iP/n4ROfIbJgf4ua41ZkJW4nhqxGyuG/9O2cj5McSf1Y8GIubLUSIzJ5ngvAi+pGB7hcYpivEHaS0mwpTSeo1BM7GhcKMV+5gjZHiV4wVmrAPK+sGKGV3HiXWDehdvio/m8lxCLwYkFIGV6/ykQh9ukmVq7PMFSMv7pyU0MxOarTZxXaSdt7pzQaPxxGpt7LnV5CBET6dzEpMCEWrl/7SNjvq2l1qwERSiCtb928TrygJRjk02sLVawWQWq6LMSVIEAh3fEhpSP4iERs="
        ];
      };
    };

    services.prometheus.exporters = {
      node.enable = true;
      smartctl.enable = true;
    };
  };
}
