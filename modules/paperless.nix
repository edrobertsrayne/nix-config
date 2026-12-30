{inputs, ...}: let
  inherit (inputs.self.settings) server ports;
  url = "paperless.${server.domain}";
  port = ports.paperless;
in {
  flake.modules.nixos.paperless = _: {
    imports = [
      (inputs.self.lib.mkService {
        name = "Paperless";
        subdomain = "paperless";
        inherit port;
        group = "Productivity";
        description = "Document management";
        icon = "paperless-ngx.png";
        # No probePath: no unauthenticated health endpoint; root 302s to login.
        tailnet = "paperless";
      })
    ];

    services.paperless = {
      enable = true;
      inherit port;
      # The tunnel and svc:paperless (no Access login, no Cloudflare upload or
      # timeout limits) both connect from loopback.
      address = "127.0.0.1";
      dataDir = "/srv/paperless";
      consumptionDir = "/srv/paperless/consume";
      consumptionDirIsPublic = true;
      # null = all languages; a language list forces a local tesseract,
      # ocrmypdf and paperless-ngx rebuild instead of the binary cache.
      tesseractLanguages = null;
      settings = {
        PAPERLESS_URL = "https://${url}";
        # PAPERLESS_URL's host is added to both automatically.
        PAPERLESS_ALLOWED_HOSTS = "paperless.${server.tailnet}";
        PAPERLESS_CSRF_TRUSTED_ORIGINS = inputs.self.lib.svcUrl "paperless";
        PAPERLESS_OCR_LANGUAGE = "eng";
        PAPERLESS_TIME_ZONE = "Europe/London";
      };
    };

    environment.persistence."/persist".directories = [
      "/var/lib/redis-paperless"
    ];
  };
}
