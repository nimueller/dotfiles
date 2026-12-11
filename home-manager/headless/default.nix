{
  pkgs,
  lib,
  username,
  config,
  dotfilesLink,
  ...
}:
let
  signingKey = "~/.ssh/id_rsa_github.pub";
  allowedSigners = "${config.xdg.configHome}/git/allowed_signers";
  # GitHub's keys for the commits it signs itself (activation below); the
  # hash pins them, so a new key only comes in with a change here
  gitHubWebFlowKey = pkgs.fetchurl {
    url = "https://github.com/web-flow.gpg";
    hash = "sha256-bor2h/YM8/QDFRyPsbJuleb55CTKYMyPN4e9RGaj74Q=";
  };

  # A copy of a zsh plugin with every script compiled to a .zwc next to it,
  # which zsh loads instead of parsing the script. Plugins can't write them
  # into the read-only store themselves, so each new shell parsed them again
  # (powerlevel10k alone took about 0.45 s). Compiled by the zsh that runs
  # them, as a .zwc only fits the version that wrote it.
  zcompiled =
    package:
    pkgs.runCommand "${package.name}-zcompiled"
      {
        nativeBuildInputs = [ config.programs.zsh.package ];
      }
      ''
        # -L: powerlevel10k finds its files through its resolved path, which
        # has to lead to the compiled copies
        cp -rL ${package} $out
        chmod -R u+w $out
        find $out -type f \( -name '*.zsh' -o -name '*.zsh-theme' -o -name 'oh-my-zsh.sh' \) \
          -exec zsh -fc 'for script in "$@"; do zcompile "$script"; done' zcompile {} +
      '';
in
{
  # Basic Home Manager settings
  programs.home-manager.enable = true;
  services.home-manager.autoExpire = {
    enable = true;
    frequency = "weekly";
    store = {
      cleanup = true;
      options = "--delete-older-than 7d";
    };
    timestamp = "-7 days";
  };

  imports = [
    ./neovim.nix
    ./symlinks.nix
    ../theme/default.nix
  ];

  home = {
    inherit username;
    homeDirectory = "/home/${username}";
    stateVersion = "23.05";

    packages = with pkgs; [
      # Terminal programs
      fzf # Lifesaver!
      tldr
      lsd
      jq
      lua
      tree
    ];

    # Before the system's directories: pipx/uv tools and cargo install
    sessionPath = [
      "$HOME/.local/bin"
      "$HOME/.cargo/bin"
    ];

    file = {
      ".p10k.zsh".source = dotfilesLink "config/zsh/p10k.zsh";
      # Claude Code's instructions for every project
      ".claude/CLAUDE.md".source = dotfilesLink "config/claude/CLAUDE.md";
      # Its settings (theme, plugins); `claude plugin enable`/`disable` and
      # /config write through the link into the repository
      ".claude/settings.json".source = dotfilesLink "config/claude/settings.json";
    };
  };

  programs = {
    zsh = {
      enable = true;
      # The files stay in ~ (the default before stateVersion 26.05)
      dotDir = config.home.homeDirectory;
      history = {
        size = 100000;
        save = 100000;
        extended = true; # with time stamps
        ignoreAllDups = true;
        ignoreSpace = true;
        share = true;
      };
      autosuggestion.enable = true;
      syntaxHighlighting = {
        enable = true;
        package = zcompiled pkgs.zsh-syntax-highlighting;
      };
      oh-my-zsh = {
        enable = true;
        package = zcompiled pkgs.oh-my-zsh;
        plugins = [
          "colored-man-pages"
          "docker"
          "fzf"
          "git"
          "sudo"
          "colorize"
        ];
        # The completion cache in ~/.cache instead of a .zcompdump-<host>-<version>
        # in ~ for every host and zsh version
        extraConfig = ''
          ZSH_COMPDUMP="$ZSH_CACHE_DIR/zcompdump-$ZSH_VERSION"
        '';
      };
      plugins = [
        {
          name = "powerlevel10k";
          src = zcompiled pkgs.zsh-powerlevel10k;
          file = "share/zsh-powerlevel10k/powerlevel10k.zsh-theme";
        }
        # Tab completes through fzf, with a preview (zstyles in
        # init-content.zsh). Plugins load after oh-my-zsh's compinit, which
        # fzf-tab needs.
        {
          name = "fzf-tab";
          src = zcompiled pkgs.zsh-fzf-tab;
          file = "share/fzf-tab/fzf-tab.plugin.zsh";
        }
      ];
      initContent = lib.mkMerge [
        # Before everything else, at the top of .zshrc (p10k's instant prompt)
        (lib.mkBefore (builtins.readFile ../../config/zsh/instant-prompt.zsh))
        # After the integrations at the default 1000 (nix-index, direnv): an
        # alias like `cat` would otherwise be expanded inside the functions they
        # define, e.g. bat printing command-not-found's message with a frame
        (lib.mkOrder 1050 (builtins.readFile ../../config/zsh/init-content.zsh))
      ];
    };

    # `j <part of a path>` jumps to the best match of the visited directories
    # (the command autojump had)
    zoxide = {
      enable = true;
      options = [
        "--cmd"
        "j"
      ];
    };

    # An unknown command names the Nix packages that have it (oh-my-zsh's
    # command-not-found needs pkgfile, which isn't installed); `, <command>`
    # runs one of them without installing it
    nix-index.enable = true;
    nix-index-database.comma.enable = true;

    # `nh home switch`: home-manager switch for this machine's configuration,
    # with a diff of the packages before activating. Its `clean` stays off:
    # services.home-manager.autoExpire above already removes old generations.
    nh = {
      enable = true;
      homeFlake = "${config.dotfiles}#${config.homeConfiguration}";
    };

    # Ctrl+R searches the history in atuin's database, which also keeps each
    # command's directory, exit code and duration. Local only: no sync, no
    # account. The up arrow stays zsh's own history.
    atuin = {
      enable = true;
      flags = [ "--disable-up-arrow" ];
      settings = {
        auto_sync = false;
        update_check = false;
        # Its databases and logs under the XDG directories instead of
        # ~/.atuin; data_dir moves every database (history, key, records)
        data_dir = "${config.xdg.dataHome}/atuin";
        logs.dir = "${config.xdg.stateHome}/atuin/logs";
      };
    };

    # .envrc per project, e.g. `use flake` for its toolchain
    direnv = {
      enable = true;
      nix-direnv.enable = true;
    };

    btop = {
      enable = true;
      settings.vim_keys = true;
    };

    git = {
      enable = true;
      lfs.enable = true;
      signing = {
        signByDefault = true;
        key = signingKey;
        format = "ssh";
      };
      settings = {
        user = {
          name = "Nico Müller";
          email = "mueller@cryptospace.dev";
        };

        init.defaultBranch = "main";
        difftool.prompt = false;
        diff.tool = "nvimdiff";
        merge.tool = "nvimdiff";
        diff.algorithm = "histogram";
        merge.conflictStyle = "zdiff3";
        push.autoSetupRemote = true;
        pull.rebase = true;
        rebase.autoStash = true;
        fetch.prune = true;
        rerere.enabled = true;
        # `git log --show-signature` verifies the own commits (activation below)
        gpg.ssh.allowedSignersFile = allowedSigners;

        alias = {
          tree = "log --oneline --graph --all";
        };
      };

      ignores = [
        "*~"
        "*.swp"
        ".direnv/"
        ".claude/settings.local.json"
      ];

      # Identities that belong to one machine (another account's name, email
      # and signing key for some directories, with includeIf "gitdir:...")
      # go into this untracked file; it's included last, so it wins
      includes = [ { path = "~/.config/git/config.local"; } ];
    };

    # Git in the terminal; diffs through delta like on the command line
    lazygit = {
      enable = true;
      settings.git.diffRenderers = [
        { command = "delta --dark --paging=never --width={{width}}"; }
      ];
    };

    # Syntax-highlighted diffs in git diff, log -p and show
    delta = {
      enable = true;
      enableGitIntegration = true;
      options = {
        navigate = true; # n / N jump between files
        line-numbers = true;
      };
    };

    ssh = {
      enable = true;
      enableDefaultConfig = false;
      # The hosts, users and keys of this machine: untracked, in ~/.ssh
      includes = [ "config.local" ];
      settings."*" = {
        ServerAliveInterval = 60;
        ServerAliveCountMax = 3;
        # Unlocked keys stay in the agent (gcr on the desktop) for the session
        AddKeysToAgent = "yes";
        # Only the IdentityFile of the host (or ssh's default keys), not every
        # key in the agent: servers give up after a few wrong ones
        IdentitiesOnly = true;
        # Further connections to a host reuse the first one, for 10 minutes
        ControlMaster = "auto";
        ControlPath = "~/.ssh/master-%C";
        ControlPersist = "10m";
      };
    };

    gh = {
      enable = true;
      settings.git_protocol = "ssh";
    };
  };

  # Git's list of trusted signing keys, made from the signing key's public
  # half where this machine has it. Not in the repository: the key belongs
  # to the machine, and the runner in CI has none.
  home.activation.gitAllowedSigners = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    key=${lib.replaceStrings [ "~" ] [ config.home.homeDirectory ] signingKey}
    email=${lib.escapeShellArg config.programs.git.settings.user.email}
    if [[ -f $key && ! -v DRY_RUN ]]; then
      mkdir -p "$(dirname ${allowedSigners})"
      # The key's type and the key itself, without its comment
      public_key=$(cut -d' ' -f1,2 "$key")
      printf '%s namespaces="git" %s\n' "$email" "$public_key" >${allowedSigners}
    fi
  '';

  # GitHub signs the commits it makes itself (squash merges, edits in the
  # web interface) with GPG, so their signatures need its public keys in
  # the GPG keyring. Without a key of our own to certify them with, only
  # ultimate owner trust makes them valid: `git log --show-signature` then
  # says good instead of unknown.
  #
  # The owner trust list takes "<fingerprint>:6:" (6: ultimate) per primary
  # key: the first fingerprint after each "pub" line, not those of subkeys.
  home.activation.gitHubWebFlowKey = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    gpg=${lib.getExe' pkgs.gnupg "gpg"}
    awk=${lib.getExe pkgs.gawk}
    run $gpg --batch --quiet --import ${gitHubWebFlowKey}
    $gpg --show-keys --with-colons ${gitHubWebFlowKey} |
      $awk -F: '
        $1 == "pub" {
          is_primary = 1
        }
        $1 == "fpr" && is_primary {
          print $10 ":6:"
          is_primary = 0
        }
      ' |
      run $gpg --batch --quiet --import-ownertrust
  '';
}
