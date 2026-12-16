_: {
  flake.modules.homeManager.utilities = {pkgs, ...}: {
    home.packages = [
      pkgs.ncdu
    ];
  };
}
