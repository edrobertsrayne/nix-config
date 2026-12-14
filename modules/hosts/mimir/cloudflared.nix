{inputs, ...}: {
  flake.modules.nixos.mimir = {
    imports = [inputs.self.modules.nixos.cloudflared];
    tunnel.id = "1df95d3b-d1ec-44bc-b014-9a780b04f5b8";
    age.secrets.cloudflared.file = ../../../secrets/cloudflare-mimir.age;
  };
}
