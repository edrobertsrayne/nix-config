{inputs, ...}: {
  flake.modules.nixos.thor = {
    imports = [inputs.self.modules.nixos.cloudflared];
    tunnel.id = "23c4423f-ec30-423b-ba18-ba18904ddb85";
    age.secrets.cloudflared.file = ../../../secrets/cloudflare-thor.age;
  };
}
