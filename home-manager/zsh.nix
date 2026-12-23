{ homeDir
, isDarwin
, lib
, pkgs
,
}:
let
  sshSessionVariables =
    if pkgs.stdenv.hostPlatform.system == "x86_64-darwin" || pkgs.stdenv.hostPlatform.system == "aarch64-darwin"
    then {
      SSH_AUTH_SOCK = "${homeDir}/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock";
    }
    else { };

  extraShellAliases =
    if isDarwin
    then {
      tailscale = "/Applications/Tailscale.app/Contents/MacOS/Tailscale";
    }
    else { };

  shellAliases = {
    cp = "cp -v";
    df = "df -h";
    du = "dust";
    mv = "mv -v";
    rm = "rm -i";
    pgrep = "pgrep -l";
    top = "htop";

    vim = "nvim";
    ls = "ls --color";
    ctrl-l = "clear";
    C-l = "ctrl-l";
    control-l = "clear";
    clean = "clear";
  };

  envs = { };

  pathJoin = builtins.concatStringsSep ":";
in
{
  enable = true;
  dotDir = "${homeDir}/.config/zsh";

  history.size = 10000;

  shellAliases = lib.mkMerge [ shellAliases extraShellAliases ];

  sessionVariables = lib.mkMerge [
    envs
    sshSessionVariables
    {
      PATH = pathJoin [
        "/Applications/Wireshark.app/Contents/MacOS"
        "${homeDir}/go/bin"
        "${homeDir}/bin"
        "${homeDir}/.local/bin"
        "$PATH"
      ];
    }
  ];

  initContent = ''
    eval "$(starship init zsh)"

    zstyle ':completion:*:-command-:*' tag-order '!parameters'

    if (( $+commands[rex] )); then
      source <(rex completion zsh)
    fi
  '';

  oh-my-zsh = {
    enable = true;
    plugins = lib.optional isDarwin "1password" ++ [
      "command-not-found"
      "direnv"
      "golang"
      "pass"
      "rust"
      "sudo"
    ];
  };

  envExtra = ''
    if [ -e /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh ]; then
      . /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh
    fi
  '';

}
