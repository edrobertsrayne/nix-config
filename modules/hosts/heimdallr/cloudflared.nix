{inputs, ...}: {
  flake.modules.nixos.heimdallr = {
    imports = [inputs.self.modules.nixos.cloudflared];
    tunnel.id = "6785e781-84e1-45e9-8050-af94e80b6a99";
    age.secrets.cloudflared.file = ../../../secrets/cloudflare-heimdallr.age;
  };
}
