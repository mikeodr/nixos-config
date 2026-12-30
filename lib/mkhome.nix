# Standalone home-manager configuration for hosts not managed by NixOS or
# nix-darwin (e.g. a generic Linux box with Nix installed).
{ inputs
, nixpkgs
, overlays
, ...
}: name: { system
         , user ? "specter"
         , email ? "mike@unusedbytes.ca"
         , signingkey ? "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILOkkbCny2gXw85T1CEUdMIyizGrmDx9CqxzyLCu9WLk"
         , extraModules ? [ ]
         ,
         }:
inputs.home-manager.lib.homeManagerConfiguration {
  pkgs = import nixpkgs {
    inherit system overlays;
    config.allowUnfree = true;
  };

  extraSpecialArgs = {
    inherit inputs;
    currentSystem = system;
    currentSystemName = name;
    currentSystemUser = user;
  };

  modules = [
    (import ../home-manager {
      inherit inputs user email signingkey;
    })
    ../modules/home-cachix.nix
    {
      # Integrate with a non-NixOS distro (XDG data dirs, locales, etc.)
      targets.genericLinux.enable = nixpkgs.lib.hasSuffix "-linux" system;

      # genericLinux sets NIX_PATH to ~/.nix-defexpr/channels, which doesn't
      # exist (no channels) and masks nix.conf's nix-path, breaking <nixpkgs>
      # (e.g. `nix-shell -p`). Pin <nixpkgs> to this flake's nixpkgs instead.
      home.sessionVariables.NIX_PATH = nixpkgs.lib.mkForce "nixpkgs=${nixpkgs}";
    }
  ] ++ extraModules;
}
