{ self, inputs, config, lib, pkgs, ... }: {
  imports = [ ./primary.nix ./secrets ];

  programs = {
    fish.enable = true;
    zsh = {
      enable = true;
      enableCompletion = true;
      enableBashCompletion = true;
    };
  };

  nixpkgs.config.allowUnfree = true;

  nixpkgs.overlays = [
    (final: prev: {
      opencode = prev.opencode.overrideAttrs (old: {
        postPatch = old.postPatch + ''
          # v2's positional directory is local. Keep the guest path separate from
          # the host cwd, and fail instead of opening another directory if it is invalid.
          substituteInPlace packages/tui/src/app.tsx \
            --replace-fail '  const location = yield* Effect.tryPromise(() => api.file.list({ location: { directory: process.cwd() } })).pipe(' \
              '  const remoteDirectory = input.server.local === false ? process.env.OPENCODE_VM_DIRECTORY : undefined
          const location = yield* Effect.tryPromise(() => api.file.list({ location: { directory: remoteDirectory ?? process.cwd() } })).pipe(' \
            --replace-fail '    Effect.catch(() => Effect.tryPromise(() => api.location.get())),' \
              '    Effect.catch((error) => remoteDirectory ? Effect.fail(error) : Effect.tryPromise(() => api.location.get())),'

          # v2's client plugin discovery is separate from server project config.
          substituteInPlace packages/tui/src/plugin/discovery.ts \
            --replace-fail '  const projectDirectory = await localProjectDirectory(cwd)' \
              '  if (process.env.OPENCODE_CONFIG_PROJECT_DISABLE === "1") return [path.join(configDirectory, "plugins")]
          const projectDirectory = await localProjectDirectory(cwd)'
        '';
      });
    })
  ];

  user = {
    home = "${
        if pkgs.stdenvNoCC.hostPlatform.isDarwin then "/Users" else "/home"
      }/${config.user.name}";
    shell = pkgs.fish;
  };

  # bootstrap home manager using system config
  hm = import ./home-manager;

  # let nix manage home-manager profiles and use global nixpkgs
  home-manager = {
    extraSpecialArgs = { inherit self inputs; };
    useGlobalPkgs = true;
    useUserPackages = true;
    # backupFileExtension = "backup";
  };

  # environment setup
  environment = {
    # list of acceptable shells in /etc/shells
    shells = with pkgs; [ bash fish zsh ];
  };

  nix.extraOptions = ''
    experimental-features = nix-command flakes
  '';
}
