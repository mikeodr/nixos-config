# Pull from the home Attic cache on forge on standalone home-manager hosts
# (non-NixOS Linux with a multi-user Nix install).
#
# This writes ~/.config/nix/nix.conf, but the daemon ignores substituters from
# untrusted users unless they're also in its trusted-substituters, and only
# checks signatures against its own trusted-public-keys. So each such host
# needs a one-time root step (see README "Standalone home-manager hosts"):
#
#   extra-trusted-substituters = https://forge.cerberus-basilisk.ts.net/home
#   extra-trusted-public-keys = home:v1CLKzFHxA7D+LEUWCwVyX02Ua/aUzvDYkU5F4xHTJQ=
#
# in /etc/nix/nix.custom.conf (Determinate) or /etc/nix/nix.conf, and the
# host's tailnet identity must be allowed to reach forge:443.
{ config
, lib
, pkgs
, ...
}: {
  options.atticCache.enable = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = "Use the home Attic cache on forge as a substituter";
  };

  config = lib.mkIf config.atticCache.enable {
    # Only used to validate/generate nix.conf; not installed.
    nix.package = lib.mkDefault pkgs.nix;
    nix.settings = import ./attic-settings.nix;
  };
}
