# NixOS Configuration Flake

My NixOS configuration flake.

This is my personal config, please be inspired and copy from it as needed!

## Structure

- `home`: Home manager configuration settings
- `hosts`: Per host machine flake settings
- `modules`: Custom module configuration imported by host, home, other modules

## Secrets

Secrets are encrypted with [sops-nix](https://github.com/Mic92/sops-nix) for deploying to multiple hosts.

Please see [Vimjoyer's Excellent Video](https://www.youtube.com/watch?v=G5f6GC7SnhU) in addition to the `sops-nix` documentation.

## Inputs

Inputs are pinned with [tack](https://github.com/manic-systems/tack) instead of `flake.lock`.
Pins live in `.tack/pins.toml`, locked revisions in `.tack/pins.lock.json`.

- `tack look`: show upstream drift
- `tack update`: update all pins (`tack update <name>` for one)
- `tack add <name> <url> --follows nixpkgs`: add a pin
- `tack undo`: revert the last tack edit

`tack` is in nixpkgs (`nix shell nixpkgs#tack`). Set `GITHUB_TOKEN` to avoid GitHub API rate limits.

## Running

### Deploying

[deploy-rs](https://github.com/serokell/deploy-rs) is used to deploy to the NixOS hosts. Builds happen on the target host, and failed activations are rolled back automatically.

- `deploy .#<host>`: deploy one host
- `deploy .`: deploy all hosts
- `deploy --skip-checks .#<host>`: skip `nix flake check` for a faster deploy

### Adding a new host via deploy-rs

Every entry in `nixosConfigurations` becomes a deploy node automatically.

- Host should have a user set
- SSH key should be set
- Set `security.sudo.wheelNeedsPassword = false;`

### Standalone home-manager hosts and the Attic cache

Set `atticCache.enable = true;` in the host's `homeConfigurations` entry to
add forge as a substituter in `~/.config/nix/nix.conf`. The Nix daemon
ignores that for untrusted users, so on the host also run once:

```bash
sudo tee -a /etc/nix/nix.custom.conf <<'EOF'
extra-trusted-substituters = https://forge.cerberus-basilisk.ts.net/home
extra-trusted-public-keys = home:v1CLKzFHxA7D+LEUWCwVyX02Ua/aUzvDYkU5F4xHTJQ=
EOF
sudo systemctl restart nix-daemon
```

(`/etc/nix/nix.conf` instead of `nix.custom.conf` on non-Determinate installs.)
The host's tailnet identity (e.g. `tag:llm`) must also be allowed to reach
`forge:443` in the tailnet policy.

### Adding a new host to the secrets access

- For a new host run:  
  - `mkdir -p ~/.config/sops/age/`
  - `nix-shell -p age --run "age-keygen -o ~/.config/sops/age/keys.txt"`
- Add public key returned to `.sops.yaml`
- Update secrets/secrets.yaml with new keys:  
  - `nix-shell -p sops --run "sops updatekeys secrets/secrets.yaml"`
  - `nix-shell -p sops --run "sops updatekeys hosts/tachi/secrets.yaml"`
  - `nix-shell -p sops --run "sops updatekeys hosts/luna/secrets.yaml"`

### Infecting other hosts

```bash
nix run nixpkgs#nixos-anywhere -- --flake .#<host> --generate-hardware-config nixos-generate-config ./hosts/<hosts>/hardware-configuration.nix --build-on-remote root@<ip>
```

#### Credits

[BonusPlay/sysconf](https://github.com/BonusPlay/sysconf), a random repo I found that had a nice layout, and originally inspired the multi-host setup.
