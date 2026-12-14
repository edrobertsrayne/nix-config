{inputs, ...}: let
  inherit (inputs.self.settings) ports;
  inherit (inputs.self.settings.server) domain;
  port = ports.bentopdf;
in {
  flake.modules.nixos.bentopdf = {
    services.bentopdf = {
      enable = true;
      domain = "pdf.${domain}";
      nginx = {
        enable = true;
        # Static files from the store, on loopback like every other origin.
        virtualHost.listen = [
          {
            addr = "127.0.0.1";
            inherit port;
          }
        ];
      };
    };

    imports = [
      (inputs.self.lib.mkService {
        name = "BentoPDF";
        subdomain = "pdf";
        inherit port;
        group = "Tools";
        description = "PDF toolkit";
        icon = "bentopdf.png";
      })
    ];
  };
}
