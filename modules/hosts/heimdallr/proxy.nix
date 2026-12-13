{inputs, ...}: {
  # thor-side nginx vhosts for the services that run on heimdallr.
  flake.modules.nixos.heimdallr-proxy.imports = with inputs.self.modules.nixos; [
    grafana-proxy
    n8n-proxy
    ntfy-proxy
  ];
}
