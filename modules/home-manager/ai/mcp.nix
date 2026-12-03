{ lib, config, osConfig, ... }:
let
  name = "mcp";
  cfg = config.${name};

  inherit (lib) mkIf mkEnableOption;
in
{
  options.${name} = {
    enable = mkEnableOption "MCP servers for OpenCode";
  };

  config = mkIf (cfg.enable && config.opencode.enable) {
    programs.opencode.settings.mcp.servers = {
      honeycomb = mkIf (osConfig.sops.secrets ? honeycomb-api-key) {
        type = "remote";
        url = "https://mcp.honeycomb.io/mcp";
        disabled = false;
        oauth = false;
        headers.Authorization = "Bearer {file:${osConfig.sops.secrets.honeycomb-api-key.path}}";
      };
      incident-io = mkIf (osConfig.sops.secrets ? incident-io-api-key) {
        type = "remote";
        url = "https://mcp.incident.io/mcp";
        disabled = false;
        oauth = false;
        headers.Authorization = "Bearer {file:${osConfig.sops.secrets.incident-io-api-key.path}}";
      };
      linear = mkIf (osConfig.sops.secrets ? linear-api-key) {
        type = "remote";
        url = "https://mcp.linear.app/mcp";
        disabled = false;
        oauth = false;
        headers.Authorization = "Bearer {file:${osConfig.sops.secrets.linear-api-key.path}}";
      };
      notion = {
        type = "remote";
        url = "https://mcp.notion.com/mcp";
        disabled = true;
      };
      postman = mkIf (osConfig.sops.secrets ? postman-api-key) {
        type = "remote";
        url = "https://mcp.postman.com/mcp";
        disabled = false;
        oauth = false;
        headers.Authorization = "Bearer {file:${osConfig.sops.secrets.postman-api-key.path}}";
      };
      readable = {
        type = "remote";
        url = "https://readable.page/mcp";
        disabled = true;
      };
      spacelift = {
        type = "local";
        command = [ "spacectl" "mcp" "server" ];
        disabled = true;
      };

      # https://github.com/anomalyco/opencode/issues/8581
      # bigquery = {
      #   type = "remote";
      #   url = "https://bigquery.googleapis.com/mcp";
      #   disabled = true;
      # };
      # gke = {
      #   type = "remote";
      #   url = "https://container.googleapis.com/mcp";
      #   disabled = true;
      # };
    };
  };
}
