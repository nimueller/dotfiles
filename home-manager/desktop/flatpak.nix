# GUI apps from Flathub (and the mirror below), installed and removed by
# home-manager switch (nix-flatpak), in the user installation. Preferred over
# the AUR: sandboxed, reviewed builds, and Flatpak brings the GPU driver
# matching the host's (also NVIDIA's), which Nix apps on Arch don't get.
# `pkg-sync` reports what differs from this list.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  my-pkgs = import ../../pkgs { inherit pkgs; };
  certutil = lib.getExe' pkgs.nss.tools "certutil";

  # The sandboxes can't see the Nix store, so they get read access to these
  # files in the dotfiles themselves, linked directly (activation below)
  dotfiles = "~/${lib.removePrefix "${config.home.homeDirectory}/" config.dotfiles}";
  proxy = "${config.dotfiles}/config/keepassxc/keepassxc-proxy.py";
  keepassxcSocket = "xdg-run/app/org.keepassxc.KeePassXC";

  # Apps whose projects only attach a Flatpak bundle to their GitHub
  # releases, without a remote of their own: a home server mirrors those
  # bundles into a signed Flatpak repo, so they update like the rest. Its
  # .flatpakrepo (URL and signing key) is this machine's, not in the repo:
  #   curl -o ~/.config/flatpak-mirror.flatpakrepo https://<server>/mirror.flatpakrepo
  # A service of its own adds the remote and installs these apps, and only
  # when that file exists (flatpak-mirror below). nix-flatpak can't leave
  # them out: its install script stops at the first remote it can't add,
  # so a missing file would also hold back every Flathub app. The mirror
  # carries x86_64 and aarch64 builds, so an app listed here has to publish
  # bundles for both. The daily update covers them, as it does every remote.
  mirrorRepo = "${config.xdg.configHome}/flatpak-mirror.flatpakrepo";
  mirrorApps = [
    "ai.storyteller.pdfcraft" # PdfCraft
  ];

  # KeePassXC-Browser: the browsers start the proxy from the dotfiles, which
  # talks to KeePassXC's socket (config/keepassxc/keepassxc-proxy.py). The
  # entry is the same for both, apart from how each names the extension.
  nativeHostName = "org.keepassxc.keepassxc_browser";
  nativeHostFile = "${nativeHostName}.json";
  nativeHost =
    extensions:
    pkgs.writeText nativeHostFile (
      builtins.toJSON (
        {
          name = nativeHostName;
          description = "KeePassXC integration with native messaging support";
          path = proxy;
          type = "stdio";
        }
        // extensions
      )
    );
  braveHost = nativeHost {
    allowed_origins = [
      "chrome-extension://pdffhmdngciaglkoonimfcmckehcpafo/"
      "chrome-extension://oboonakemofpalcgghocfoadofidjkkk/"
    ];
  };
  zenHost = nativeHost {
    allowed_extensions = [ "keepassxc-browser@keepassxc.org" ];
  };

in
{
  services.flatpak = {
    enable = true;
    remotes = [
      {
        name = "flathub";
        location = "https://dl.flathub.org/repo/flathub.flatpakrepo";
      }
    ];
    packages = [
      "app.zen_browser.zen" # Zen browser
      "com.brave.Browser"
      "de.bund.ausweisapp.ausweisapp2" # AusweisApp (eID)
      "org.libreoffice.LibreOffice"
      "com.github.tchx84.Flatseal" # Permissions of apps not in this list
    ]
    # No aarch64 build on Flathub (Yubico), or no use without Steam,
    # which is x86 only (ProtonPlus)
    ++ lib.optionals pkgs.stdenv.hostPlatform.isx86_64 [
      "com.vysp3r.ProtonPlus" # Proton versions for Steam and Lutris
      "com.yubico.yubioath" # Yubico Authenticator
    ];
    overrides = {
      # No app gets the network unless it's let in here (or in Flatseal),
      # also ones installed by hand: what an app is given can't leave the
      # machine. An app's own override wins over this one
      global.Context.shared = [ "!network" ];
      # Its flags (config/brave-flags.conf: Wayland), KeePassXC, and the
      # extensions in the dotfiles. Brave can't be told to load those (no
      # --load-extension in release builds): load each once in
      # brave://extensions, developer mode, "Load unpacked"
      "com.brave.Browser".Context = {
        shared = [ "network" ];
        filesystems = [
          keepassxcSocket
          "${dotfiles}/config/brave-flags.conf:ro"
          "${dotfiles}/config/brave/extensions:ro"
          "${dotfiles}/config/keepassxc:ro"
        ];
      };
      # KeePassXC; ~/.mozilla for the proxy's entry, as on the host
      "app.zen_browser.zen".Context = {
        shared = [ "network" ];
        filesystems = [
          keepassxcSocket
          "${dotfiles}/config/keepassxc:ro"
        ];
        persistent = [ ".mozilla" ];
      };
      # The eID server; Proton downloads; extensions and files on servers
      "de.bund.ausweisapp.ausweisapp2".Context.shared = [ "network" ];
      "com.vysp3r.ProtonPlus".Context.shared = [ "network" ];
      "org.libreoffice.LibreOffice".Context.shared = [ "network" ];
    };
    # Apps installed by hand (e.g. from the mirror through GNOME Software)
    # stay; one taken out of this list is still uninstalled, nix-flatpak
    # remembers what it installed. `pkg-sync` lists the undeclared ones
    uninstallUnmanaged = false;
    # pacman -Syu doesn't update Flatpaks: a daily timer does (browsers
    # need their security updates), switching doesn't wait for downloads
    update = {
      onActivation = false;
      auto = {
        enable = true;
        onCalendar = "daily";
      };
    };
  };

  # A sandbox gets KeePassXC's socket folder only if it exists when the
  # browser starts, which is usually before KeePassXC: created at login.
  # KeePassXC uses it as it is and never removes it
  systemd.user.tmpfiles.rules = [ "d %t/app/org.keepassxc.KeePassXC 0700 - - -" ];

  systemd.user.services = {
    # After an NVIDIA driver update the update's `flatpak update` still sees
    # the old kernel module; this installs the matching GL extension once the
    # new one is loaded, instead of at the next daily update
    # (pkgs/scripts/flatpak-nvidia-gl.py). Tried again while the network isn't
    # up yet after login.
    flatpak-nvidia-gl = {
      Unit = {
        Description = "Flatpak GL extension for the loaded NVIDIA driver";
        After = [ "graphical-session.target" ];
        StartLimitIntervalSec = "1h";
        StartLimitBurst = 5;
      };
      Service = {
        Type = "oneshot";
        ExecStart = lib.getExe my-pkgs.flatpak-nvidia-gl;
        Restart = "on-failure";
        RestartSec = "2min";
        # flatpak from the system (pacman), notify-send from Nix
        Environment = "PATH=${lib.makeBinPath [ pkgs.libnotify ]}:/usr/bin";
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };

    # The mirror's remote and apps (mirrorApps above), skipped without its
    # .flatpakrepo. Installing an installed app only skips it, so this runs at
    # every login and switch. Tried again while the network isn't up yet.
    flatpak-mirror = {
      Unit = {
        Description = "Flatpak apps from the release bundle mirror";
        After = [
          "graphical-session.target"
          "flatpak-managed-install.service"
        ];
        ConditionPathExists = mirrorRepo;
        StartLimitIntervalSec = "1h";
        StartLimitBurst = 5;
      };
      Service = {
        Type = "oneshot";
        ExecStart = pkgs.writeShellScript "flatpak-mirror" ''
          set -eu
          flatpak remote-add --user --if-not-exists mirror ${lib.escapeShellArg mirrorRepo}
          flatpak install --user --noninteractive mirror ${lib.escapeShellArgs mirrorApps}
        '';
        Restart = "on-failure";
        RestartSec = "2min";
        # flatpak from the system (pacman), as for the GL extension above
        Environment = "PATH=/usr/bin";
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };
  };

  # Brave's flags file and the browsers' KeePassXC entries, inside their
  # sandboxes: a direct link to the dotfiles (the sandbox can't follow one
  # through the Nix store), and copies of the entries
  home.activation.flatpakBrowsers = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    brave=$HOME/.var/app/com.brave.Browser/config
    brave_hosts=$brave/BraveSoftware/Brave-Browser/NativeMessagingHosts
    zen_hosts=$HOME/.var/app/app.zen_browser.zen/.mozilla/native-messaging-hosts
    run mkdir -p "$brave_hosts" "$zen_hosts"
    run ln -sfn ${config.dotfiles}/config/brave-flags.conf "$brave/brave-flags.conf"
    run install -m 644 ${braveHost} "$brave_hosts/${nativeHostFile}"
    run install -m 644 ${zenHost} "$zen_hosts/${nativeHostFile}"
  '';

  # The CA of one's own servers (system/setup.sh) in Brave's certificate
  # store too: the Flatpak doesn't read the system's. The store is created
  # here if Brave hasn't run yet; adding the CA again only renews it.
  home.activation.braveHomeCa = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    ca=${config.xdg.configHome}/home-ca.crt
    nssdb=$HOME/.var/app/com.brave.Browser/data/pki/nssdb
    if [ -f "$ca" ]; then
      run mkdir -p "$nssdb"
      if [ ! -f "$nssdb/cert9.db" ]; then
        run ${certutil} -N --empty-password -d "sql:$nssdb"
      fi
      run ${certutil} -A -n "Home CA" -t "C,," -i "$ca" -d "sql:$nssdb"
    fi
  '';

  # For pkg-sync: the mirror's apps count as declared, too
  xdg.configFile."pkg-sync/flatpaks".text = lib.concatMapStrings (appId: "${appId}\n") (
    map (package: package.appId) config.services.flatpak.packages ++ mirrorApps
  );
}
