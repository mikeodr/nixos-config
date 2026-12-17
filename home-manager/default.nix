{ inputs
, user
, email
, signingkey
, ...
}: { config
   , pkgs
   , lib
   , ...
   }:
let
  homeDir =
    if isDarwin
    then "/Users/${user}"
    else "/home/${user}";
  isDarwin = pkgs.stdenv.hostPlatform.isDarwin;
  isLinux = pkgs.stdenv.hostPlatform.isLinux;
in
{
  imports = [ inputs.rex.homeManagerModules.default ];

  programs.home-manager.enable = true;

  # Manpage generation builds options.json in a way that triggers a
  # "derivation without a proper context" warning on every evaluation.
  manual.manpages.enable = false;

  home.username = user;
  home.homeDirectory = lib.mkForce homeDir;
  home.stateVersion = "24.05";

  home.packages = with pkgs; [
    direnv
    dust # zsh.nix aliases du to dust
    git
    hack-font
    jq
    mtr
    nerd-fonts.hack
    zsh
  ];

  programs.zsh = import ./zsh.nix {
    homeDir = homeDir;
    isDarwin = isDarwin;
    lib = lib;
    pkgs = pkgs;
  };

  # Rex terminal multiplexer: https://www.superlogical.com/rex/docs
  programs.rex = {
    enable = true;
    # The ssh guard is added via programs.ssh, so it only works on hosts where
    # home-manager manages ~/.ssh/config. Elsewhere, run `rex terminfo setup`.
    sshGuard = config.programs.ssh.enable;
  };

  services.rex.enable = isLinux;

  programs.tmux = {
    enable = true;
    clock24 = true;
    mouse = true;
  };

  programs.neovim = {
    enable = true;
    defaultEditor = true;
    viAlias = true;
    vimAlias = true;
    withRuby = false;
    withPython3 = false;

    extraConfig = ''
      let mapleader = ","
      let maplocalleader = ","
    '';

    plugins = with pkgs.vimPlugins; [
      nerdtree
      vim-easymotion
    ];
  };

  programs.zoxide = {
    enable = true;
    enableZshIntegration = true;
    options = [ "--cmd cd" ];
  };

  # Ctrl-R: history search, Ctrl-T: insert file path, Alt-C: cd into subdir
  programs.fzf = {
    enable = true;
    enableZshIntegration = true;
    defaultOptions = [
      "--height=40%"
      "--layout=reverse"
      "--border"
    ];
  };

  programs.starship = {
    enable = true;
    enableBashIntegration = true;
    enableZshIntegration = true;
    settings = pkgs.lib.importTOML ./starship/starship.toml;
  };

  xdg.enable = true;
  xdg.configFile =
    {
      "git/ignore".text = ''
        # Ignore Claude workspace directory
        .claude/
      '';
    }
    // (
      if isDarwin
      then {
        # Rectangle.app. This has to be imported manually using the app.
        "rectangle/RectangleConfig.json".text = builtins.readFile ./RectangleConfig.json;
        "ghostty/config".text = builtins.readFile ./ghostty.darwin;
      }
      else { }
    )
    // (
      if isLinux
      then { }
      else { }
    );

  programs.git = {
    enable = true;
    settings = {
      user = {
        name = "Mike O'Driscoll";
        email = email;
        signingkey = lib.mkIf (signingkey != null) signingkey;
      };

      init = {
        defaultBranch = "main";
      };

      alias = {
        amend = "commit --amend";
        autosq = "rebase -i --autosquash";
        br = "branch";
        cdiff = "diff --cached";
        cm = "commit";
        co = "checkout";
        cob = "checkout -b";
        com = "!f() { git checkout main 2>/dev/null || git checkout master; }; f";
        credit = "commit --amend --author \"$1 <$2>\" -C HEAD";
        fpush = "push --force-with-lease";
        lg = "log -p";
        lsd = "log --graph --decorate --pretty=oneline --abbrev-commit --all";
        ol = "log --oneline";
        pushb = "push -u origin";
        st = "status -sb -uall";
        undo = "reset --soft HEAD^";
        unstage = "reset HEAD";
      };

      core.autocrlf = "input";
      core.excludesFile = "${homeDir}/.config/git/ignore";
      # Sign all commits using ssh key
      commit.gpgsign = signingkey != null;
      gpg.format = "ssh";
      push.autoSetupRemote = true;
    };
  };

  # macOS-specific targets to copy apps instead of linking
  # See: https://github.com/nix-community/home-manager/issues/8357
  targets =
    { }
    // (
      if isDarwin
      then {
        darwin.copyApps.enable = true;
        darwin.linkApps.enable = false;
      }
      else { }
    );
}
