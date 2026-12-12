_: {
  flake.modules.nixos.avahi = {options, ...}: {
    services.avahi =
      {
        enable = true;
        nssmdns4 = true;
        openFirewall = true;
      }
      // (
        # rpi5-installer is pinned to a nixpkgs where Avahi still uses the
        # free-form settings; current nixpkgs uses the typed publish options.
        if options.services.avahi ? settings
        then {
          settings.publish = {
            disable-publishing = false;
            disable-user-service-publishing = false;
            publish-addresses = true;
            publish-domain = true;
            publish-hinfo = true;
            publish-workstation = true;
          };
        }
        else {
          publish = {
            enable = true;
            userServices = true;
            addresses = true;
            domain = true;
            hinfo = true;
            workstation = true;
          };
        }
      );
  };
}
