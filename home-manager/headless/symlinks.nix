{ dotfilesLink, ... }:
{
  home.file.".ideavimrc".source = dotfilesLink "config/ideavimrc";
  xdg.configFile = {
    "nvim".source = dotfilesLink "config/nvim";
    "starship.toml".source = dotfilesLink "config/starship/starship.toml";
    "mimeapps.list" = {
      source = dotfilesLink "config/mimeapps.list";
      force = true;
    };
  };
}
