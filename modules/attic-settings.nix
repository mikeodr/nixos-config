# nix.conf settings for the home Attic cache on forge, shared by the
# NixOS/Darwin module (attic.nix) and the standalone home-manager one
# (home-attic.nix).
{
  extra-substituters = [ "https://forge.cerberus-basilisk.ts.net/home" ];
  extra-trusted-public-keys = [ "home:v1CLKzFHxA7D+LEUWCwVyX02Ua/aUzvDYkU5F4xHTJQ=" ];
  # Don't stall when forge/tailscale is unreachable (e.g. tailscaled
  # restarting mid-deploy); fall back to building locally.
  connect-timeout = 5;
  fallback = true;
  # Default 3600: a miss would be remembered for an hour after CI pushes.
  narinfo-cache-negative-ttl = 60;
}
