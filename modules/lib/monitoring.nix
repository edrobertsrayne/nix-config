{
  inputs,
  lib,
  ...
}: {
  # Every host's evaluated config, for the aspects that collect what each host
  # declares under monitoring.* (Prometheus jobs, Grafana dashboards).
  flake.lib.hostConfigs =
    lib.mapAttrsToList
    (host: _: inputs.self.nixosConfigurations.${host}.config)
    inputs.self.settings.hosts;
}
