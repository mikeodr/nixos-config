# Pull from the home Attic cache on forge.
#
# CI (.github/workflows/build.yml) builds NixOS and Darwin configurations on
# main and pushes the closures there; hosts only read. The cache is public but
# only reachable over the tailnet, so no token is needed.
{ config
, lib
, system
, ...
}:
let
  cacheSettings = import ./attic-settings.nix;
in
{
  options.atticCache.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Use the home Attic cache on forge as a substituter";
  };

  config = lib.mkIf config.atticCache.enable (
    if (lib.systems.elaborate system).isDarwin
    then { determinateNix.customSettings = cacheSettings; }
    else { nix.settings = cacheSettings; }
  );
}
