# Darwin-side wiring for a host's agent-sandbox micro VM.
#
# Provides:
#   * a `microvm` command for foreground/background VM lifecycle management.
#   * an opt-in NixOS linux-builder (aarch64-linux) needed to *build* the VM
#     closure. It is off by default; flip `microvm.linuxBuilder.enable = true`
#     and rebuild when you need to (re)build the VM, then turn it back off.
#
# Each enabled Darwin host selects its matching `agent-sandbox-<host>` output.
# The `microvm` wrapper builds the aarch64-linux VM closure LAZILY at runtime
# (via `nix build`) rather than embedding it as a build-time dependency of the
# darwin system. Embedding it would force every `darwin-rebuild` to build the
# VM, which requires the Linux builder and creates a chicken-and-egg problem.
{ config, host, lib, pkgs, self, ... }:
let
  cfg = config.microvm.linuxBuilder;

  flakeRef = self.outPath;
  guestAddress = "192.168.64.2";
  opencodeUrl = "http://${guestAddress}:4096";
  passwordFile = lib.escapeShellArg config.sops.secrets.opencode-server-password.path;
  runnerAttr = "nixosConfigurations.agent-sandbox-${host}.config.microvm.declaredRunner";
  opencodeAliases = {
    opencode = "opencode-vm";
    opencode-local = lib.getExe pkgs.opencode;
  };

  opencodeHealthy = pkgs.writeShellScript "microvm-opencode-health" ''
    set -o pipefail
    test -r ${passwordFile} || exit 1
    password="$(< ${passwordFile})"
    test -n "$password" || exit 1
    auth="$(printf 'opencode:%s' "$password" | ${lib.getExe' pkgs.coreutils "base64"} -w 0)" || exit 1
    printf 'header = "Authorization: Basic %s"\n' "$auth" |
      ${lib.getExe pkgs.curl} -q --config - --noproxy '*' --connect-timeout 2 --max-time 3 \
        --fail --silent ${opencodeUrl}/api/info |
      ${lib.getExe pkgs.jq} -e '.version | type == "string"' >/dev/null 2>&1
  '';

  opencode-vm = pkgs.writeShellScriptBin "opencode-vm" ''
    set -euo pipefail

    case "$PWD" in
      "$HOME/projects"|"$HOME/Projects")
        relative=""
        ;;
      "$HOME/projects/"*)
        relative="''${PWD#"$HOME/projects"}"
        ;;
      "$HOME/Projects/"*)
        relative="''${PWD#"$HOME/Projects"}"
        ;;
      *)
        echo "opencode-vm must be run under ~/projects" >&2
        exit 2
        ;;
    esac

    if ! ${opencodeHealthy}; then
      ${microvm}/bin/microvm start
    fi

    OPENCODE_PASSWORD="$(< ${passwordFile})"
    export OPENCODE_PASSWORD OPENCODE_VM_DIRECTORY="/root/projects$relative" OPENCODE_CONFIG_PROJECT_DISABLE=1
    exec ${lib.getExe pkgs.opencode} --server ${opencodeUrl} "$@"
  '';

  microvm = pkgs.writeShellScriptBin "microvm" ''
    set -euo pipefail

    statedir="$HOME/.local/share/microvm"
    pidfile="$statedir/vfkit.pid"
    logfile="$statedir/vfkit.log"
    launchlock="$statedir/launch.lock"

    cleanup() {
      if [ -n "''${saved_tty:-}" ]; then
        stty "$saved_tty" || true
      fi
      if [ "''${launch_locked:-false}" = true ]; then
        rm -f "$launchlock"
      fi
    }
    trap cleanup EXIT

    usage() {
      cat <<'EOF'
    Usage: microvm <command>

    Commands:
      start    Start the VM in the background
      run      Run the VM in the foreground
      stop     Stop the background VM
      restart  Stop and start the VM
      status   Show VM and OpenCode status
      logs     Follow the background VM console log
      help     Show this help
    EOF
    }

    vm_process() {
      [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null || return 1
      command="$(/bin/ps -p "$pid" -o command= 2>/dev/null)" || return 1
      case "$command" in
        *vfkit*|*microvm-run*|*microvm@agent-sandbox*) return 0 ;;
        *) return 1 ;;
      esac
    }

    running() {
      pid=""
      if [ -r "$pidfile" ]; then
        IFS= read -r pid < "$pidfile" || true
        vm_process && return 0
      fi

      # vfkit writes its PID before validating the VM. A failed second launch
      # can overwrite the live VM's PID, so also discover our runner by cwd.
      while IFS= read -r pid; do
        vm_process || continue
        cwd="$(/usr/sbin/lsof -a -p "$pid" -d cwd -Fn 2>/dev/null)" || continue
        case "$cwd" in
          *$'\n'"n$statedir")
            printf '%s\n' "$pid" > "$pidfile"
            return 0
            ;;
        esac
      done < <(/usr/bin/pgrep -f '^microvm@agent-sandbox( |$)' || true)
      return 1
    }

    disks_in_use() {
      /usr/sbin/lsof -t -- "$statedir/nix-store-overlay.img" \
        "$statedir/agent-state.img" "$statedir/dev-state.img" 2>/dev/null
    }

    healthy() {
      ${opencodeHealthy}
    }

    prepare() {
      mkdir -p "$statedir"
      if running; then
        echo "agent-sandbox is already running (PID $pid)." >&2
        return 1
      fi
      disk_pids="$(disks_in_use)" || true
      if [ -n "$disk_pids" ]; then
        echo "VM disk images are still in use by PID(s): $disk_pids" >&2
        echo "Wait for the previous VM to shut down before retrying." >&2
        return 1
      fi
      rm -f "$pidfile"

      echo "Building/substituting agent-sandbox micro VM for ${host}..." >&2
      runner="$statedir/runner"
      ${lib.getExe pkgs.nix} build --out-link "$runner" \
        "${flakeRef}#${runnerAttr}"
      cd "$statedir"
    }

    # Serialize launches, including image creation and the PID-file update.
    # shlock recovers locks left by dead launchers. Stop remains available while
    # a foreground run holds the launch lock.
    case "''${1:-help}" in
      start|run)
        mkdir -p "$statedir"
        if ! /usr/bin/shlock -p "$$" -f "$launchlock"; then
          if [ "$1" = start ] && running && healthy; then
            echo "agent-sandbox is already running (PID $pid)." >&2
            exit 0
          fi
          echo "Another VM launch is in progress; use microvm status or retry shortly." >&2
          exit 1
        fi
        launch_locked=true
        ;;
    esac

    case "''${1:-help}" in
      start)
        if ! [ -r ${passwordFile} ] || ! [ -s ${passwordFile} ]; then
          echo "OpenCode VM password is missing; provision opencode-server-password with SOPS." >&2
          exit 1
        fi
        if running; then
          if healthy; then
            echo "agent-sandbox is already running (PID $pid)." >&2
            exit 0
          fi
          echo "agent-sandbox is running, but OpenCode is unavailable." >&2
          exit 1
        fi
        prepare
        # vfkit's stdio console requires a terminal even when detached.
        ${lib.getExe' pkgs.coreutils "nohup"} /usr/bin/script -q "$logfile" \
          "$runner/bin/microvm-run" </dev/null >/dev/null 2>&1 &
        launcher_pid=$!
        for ((attempt = 0; attempt < 120; attempt++)); do
          if running && healthy; then
            echo "Started agent-sandbox (PID $pid)." >&2
            exit 0
          fi
          if ! kill -0 "$launcher_pid" 2>/dev/null; then
            echo "agent-sandbox failed to start; see $logfile" >&2
            exit 1
          fi
          sleep 1
        done
        echo "Timed out starting agent-sandbox; see $logfile" >&2
        exit 1
        ;;
      run)
        prepare
        saved_tty="$(stty -g)"
        stty intr undef quit undef susp undef
        "$runner/bin/microvm-run"
        ;;
      stop)
        if ! running; then
          echo "agent-sandbox is not running." >&2
          rm -f "$pidfile"
          exit 0
        fi
        kill -INT "$pid"
        for ((attempt = 0; attempt < 30; attempt++)); do
          if ! running && ! disks_in_use >/dev/null; then
            break
          fi
          sleep 1
        done
        if running || disks_in_use >/dev/null; then
          echo "Timed out stopping agent-sandbox or releasing its disk images." >&2
          exit 1
        fi
        rm -f "$pidfile"
        echo "Stopped agent-sandbox." >&2
        ;;
      restart)
        "$0" stop
        exec "$0" start
        ;;
      status)
        if ! running; then
          echo "agent-sandbox is stopped"
          exit 1
        fi
        if healthy; then
          echo "agent-sandbox is running (PID $pid, OpenCode healthy)"
        else
          echo "agent-sandbox is running (PID $pid, OpenCode unavailable)"
        fi
        ;;
      logs)
        mkdir -p "$statedir"
        touch "$logfile"
        exec ${lib.getExe' pkgs.coreutils "tail"} -n 200 -F "$logfile"
        ;;
      help|-h|--help)
        usage
        ;;
      *)
        usage >&2
        exit 2
        ;;
    esac
  '';
in
{
  options.microvm.linuxBuilder.enable = lib.mkEnableOption ''
    the aarch64-linux NixOS linux-builder used to build the agent-sandbox
    micro VM. Enable temporarily while iterating on the VM config, then
    disable to free the builder VM's resources (see the sizing below)
  '';

  config = lib.mkMerge [
    {
      sops.secrets.opencode-server-password.owner = config.user.name;
      environment.systemPackages = [ microvm opencode-vm ];
      hm.programs = {
        fish.shellAliases = opencodeAliases;
        zsh.shellAliases = opencodeAliases;
      };
    }

    (lib.mkIf cfg.enable {
      nix = {
        distributedBuilds = true;
        linux-builder = {
          enable = true;
          # The default QEMU builder currently evaluates Linux-only virtiofsd
          # for the Darwin host. Use Virtualization.framework on Apple Silicon.
          # https://github.com/NixOS/nixpkgs/pull/552774
          # Fixed? Leaving for future reference https://github.com/NixOS/nixpkgs/pull/562444
          # package = pkgs.darwin.linux-builder-vz;
          systems = [ "aarch64-linux" ];

          # Beefed-up builder VM for faster aarch64-linux builds while iterating.
          # Defaults are ~1 vCPU / 3 GiB. Sized to leave headroom on a 16 GiB
          # M3 MacBook Air (8 cores): give the builder 6 cores / 6 GiB so macOS
          # keeps ~10 GiB and avoids heavy swapping.
          # (Only matters while linuxBuilder.enable = true.)
          maxJobs = 4;
          config = {
            virtualisation = {
              cores = 6;
              darwin-builder = {
                memorySize = 6144; # 6 GiB
                diskSize = 61440; # 60 GiB
              };
            };
          };
        };
      };
    })
  ];
}
