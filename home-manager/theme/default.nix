{ pkgs, ... }:
let
  theme = {
    btop = pkgs.fetchFromGitHub {
      owner = "catppuccin";
      repo = "btop";
      rev = "1.0.0";
      hash = "sha256-J3UezOQMDdxpflGax0rGBF/XMiKqdqZXuX4KMVGTxFk=";
    };
    # The repository has no releases, so a commit pins it
    atuin = pkgs.fetchurl {
      url = "https://raw.githubusercontent.com/catppuccin/atuin/68aa64b77573c235044b614e752a781701af4eec/themes/macchiato/catppuccin-macchiato-lavender.toml";
      hash = "sha256-nzPyZnGKMj2qxYFV878lc1KCUFBtuf/kA7svwsUre6s=";
    };
  };
in
{
  # btop++
  xdg.configFile."btop/themes/".source = "${theme.btop}/themes/";

  programs = {
    btop.settings.color_theme = "catppuccin_macchiato";

    # Lavender, like lazygit and Hyprland's window borders
    atuin = {
      themes.catppuccin-macchiato-lavender = theme.atuin;
      settings.theme.name = "catppuccin-macchiato-lavender";
    };

    # bat ships the Catppuccin themes itself
    bat = {
      enable = true;
      config.theme = "Catppuccin Macchiato";
    };
    # delta has the same themes built in
    delta.options.syntax-theme = "Catppuccin Macchiato";

    # Catppuccin Macchiato with lavender, like Hyprland's window borders:
    # catppuccin/lazygit v2.3.1, themes-mergable/macchiato/lavender.yml, with
    # authorColors moved under theme where lazygit 0.66 expects it
    lazygit.settings.gui.theme = {
      activeBorderColor = [
        "#b7bdf8"
        "bold"
      ];
      inactiveBorderColor = [ "#a5adcb" ];
      searchingActiveBorderColor = [ "#eed49f" ];
      optionsTextColor = [ "#8aadf4" ];
      selectedLineBgColor = [ "#363a4f" ];
      inactiveViewSelectedLineBgColor = [ "#6e738d" ];
      cherryPickedCommitFgColor = [ "#b7bdf8" ];
      cherryPickedCommitBgColor = [ "#494d64" ];
      markedBaseCommitFgColor = [ "#8aadf4" ];
      markedBaseCommitBgColor = [ "#eed49f" ];
      unstagedChangesColor = [ "#ed8796" ];
      defaultFgColor = [ "#cad3f5" ];
      authorColors."*" = "#b7bdf8";
    };
  };
}
