{ config, ... }: {
  sops.secrets = {
    openrouter-api-key.owner = config.user.name;
  };
}
