_: {
  flake.modules.homeManager.utilities = {
    programs.fzf = {
      enable = true;
      # No host imports the nushell module, and heimdallr's pinned fzf is older than
      # the version Home Manager requires for nushell integration.
      enableNushellIntegration = false;
    };
  };
}
