{
  nixConfig = {
    extra-substituters = [
      "https://nix-community.cachix.org"
    ];
    extra-trusted-public-keys = [
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
    ];
  };

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Declared Flatpaks (home-manager/desktop/flatpak.nix)
    nix-flatpak.url = "github:gmodena/nix-flatpak/?ref=latest";
    # nix-index's database, built weekly upstream: the shell's
    # command-not-found and `comma` without indexing nixpkgs here
    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # The music player, with Pear Desktop as its backend
    # (home-manager/desktop); following nixpkgs, it uses the same Pear as
    # the one installed there
    music-player = {
      url = "github:nimueller/music-player";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      nixpkgs,
      home-manager,
      nix-flatpak,
      nix-index-database,
      music-player,
      ...
    }:
    let
      forAllSystems = nixpkgs.lib.genAttrs [
        "x86_64-linux"
        "aarch64-linux"
      ];

      # Unfree packages (Steam, Discord, ...) are allowed everywhere; setting
      # it here instead of in a module spares home-manager a second nixpkgs
      # import
      pkgsFor =
        system:
        import nixpkgs {
          inherit system;
          config.allowUnfree = true;
        };

      mkHome =
        {
          name,
          system ? "x86_64-linux",
          username ? "nico",
          modules,
        }:
        home-manager.lib.homeManagerConfiguration {
          pkgs = pkgsFor system;
          extraSpecialArgs = {
            inherit username;
            music-player = music-player.packages.${system}.default;
          };
          modules = [
            ./options
            nix-index-database.homeModules.nix-index
            { homeConfiguration = name; }
          ]
          ++ modules;
        };
      desktopModules = [
        ./home-manager/headless
        ./home-manager/desktop
        nix-flatpak.homeManagerModules.nix-flatpak
      ];
    in
    {
      # `nix fmt`: nixfmt over every .nix file
      formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.nixfmt-tree);

      # The tools of check.sh (`nix develop` for a shell with them): linters
      # and formatters for Nix, shell, Python, Lua and QML, and a Python with
      # the libraries the helpers import, so pyright knows their types
      devShells = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          default = pkgs.mkShellNoCC {
            packages = with pkgs; [
              nixfmt
              statix
              deadnix
              shellcheck
              ruff
              pyright
              stylua
              shfmt
              quickshell
              qt6.qtdeclarative
              (python3.withPackages (ps: [
                ps.pygobject3
                ps.pygobject-stubs
                ps.icalendar
                ps.recurring-ical-events
              ]))
            ];
          };
        }
      );

      # Each configuration knows its own name (`homeConfiguration`), so
      # `nh home switch` picks it without `#<name>`
      homeConfigurations = builtins.mapAttrs (name: arguments: mkHome (arguments // { inherit name; })) {
        headless = {
          modules = [ ./home-manager/headless ];
        };

        headless_aarch64 = {
          system = "aarch64-linux";
          modules = [ ./home-manager/headless ];
        };

        desktop = {
          modules = desktopModules;
        };

        # ARM laptops; what has no aarch64 build is left out
        # in the modules themselves (stdenv.hostPlatform.isx86_64). Without
        # the dev tools: TeX Live and the toolchains are most of 16 GB.
        desktop_aarch64 = {
          system = "aarch64-linux";
          modules = desktopModules ++ [ { devTools = false; } ];
        };

        # GitHub Actions runner (CI)
        runner = {
          username = "runner";
          modules = [ ./home-manager/headless ];
        };
      };
    };
}
