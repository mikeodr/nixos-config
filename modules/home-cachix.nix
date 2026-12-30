# Pull from the mikeodr Cachix cache on standalone home-manager hosts
# (non-NixOS Linux with a multi-user Nix install).
#
# This writes ~/.config/nix/nix.conf, but the daemon ignores substituters from
# untrusted users unless they're also in its trusted-substituters, and only
# checks signatures against its own trusted-public-keys. So each such host
# needs a one-time root step (see README "Standalone home-manager hosts"):
#
#   extra-trusted-substituters = https://mikeodr.cachix.org
#   extra-trusted-public-keys = mikeodr.cachix.org-1:9WDcLn649NkIXu32s6jVmKnz+Lux8YZV0B1dubkeRDU=
#
# in /etc/nix/nix.custom.conf (Determinate) or /etc/nix/nix.conf.
{ config
, lib
, pkgs
, ...
}: {
  options.cachixCache.enable = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = "Use the mikeodr Cachix cache as a substituter";
  };

  config = lib.mkIf config.cachixCache.enable {
    # Only used to validate/generate nix.conf; not installed.
    nix.package = lib.mkDefault pkgs.nix;
    nix.settings = import ./cachix-settings.nix;
  };
}
