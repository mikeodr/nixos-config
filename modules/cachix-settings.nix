# nix.conf settings for the mikeodr Cachix cache, shared by the NixOS/Darwin
# module (cachix.nix) and the standalone home-manager one (home-cachix.nix).
{
  extra-substituters = [ "https://mikeodr.cachix.org" ];
  extra-trusted-public-keys = [ "mikeodr.cachix.org-1:9WDcLn649NkIXu32s6jVmKnz+Lux8YZV0B1dubkeRDU=" ];
  # Don't stall when the network is flaky (e.g. tailscaled restarting
  # mid-deploy); fall back to building locally.
  connect-timeout = 5;
  fallback = true;
  # Default 3600: a miss would be remembered for an hour after CI pushes.
  narinfo-cache-negative-ttl = 60;
}
