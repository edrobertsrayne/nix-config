{inputs, ...}: let
  inherit (inputs.self.settings) server ports;
  url = "home.${server.domain}";
in {
  flake.modules.nixos.homepage = {
    config,
    lib,
    ...
  }: {
    age.secrets.homepage.file = ../secrets/homepage.age;

    services.homepage-dashboard = {
      enable = true;
      listenPort = ports.homepage;
      openFirewall = false;
      environmentFiles = [config.age.secrets.homepage.path];
      allowedHosts = url;

      settings = {
        title = "Greensroad";
        theme = "dark";
        headerStyle = "boxed";
        hideVersion = true;
      };

      # Tiles come from every host: each service declares its own on the host
      # that runs it.
      services =
        lib.mapAttrsToList
        (group: items: {"${group}" = items;})
        (lib.zipAttrsWith (_: lib.concatLists) (map (c: c.homepage.services) inputs.self.lib.hostConfigs));

      widgets = [
        {
          resources = {
            cpu = true;
            memory = true;
            disk = "/";
          };
        }
        {search.provider = "duckduckgo";}
      ];
    };

    # Not mkService: homepage is the dashboard the tiles live on, so it has no
    # tile of its own.
    tunnel.ingress.${url} = "http://127.0.0.1:${toString ports.homepage}";
    monitoring.probeTargets.Homepage = "http://127.0.0.1:${toString ports.homepage}";
  };
}
