# Pull from the mikeodr Cachix cache.
#
# CI (.github/workflows/build.yml) builds NixOS and Darwin configurations on
# main and pushes the closures there; hosts only read. The cache is public, so
# no token is needed.
{ config
, lib
, system
, ...
}:
let
  cacheSettings = import ./cachix-settings.nix;
in
{
  options.cachixCache.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Use the mikeodr Cachix cache as a substituter";
  };

  config = lib.mkIf config.cachixCache.enable (
    if (lib.systems.elaborate system).isDarwin
    then { determinateNix.customSettings = cacheSettings; }
    else { nix.settings = cacheSettings; }
  );
}
