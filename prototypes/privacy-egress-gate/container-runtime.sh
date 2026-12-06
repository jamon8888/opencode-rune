require_rootless_runtime() {
  local runtime=$1 rootless=false
  if [[ $EUID -eq 0 ]]; then
    printf 'run this probe as an unprivileged user with a rootless container runtime\n' >&2
    return 1
  fi
  if ! command -v "$runtime" >/dev/null 2>&1; then
    printf 'container runtime not found: %s\n' "$runtime" >&2
    return 1
  fi
  case "$(basename "$(command -v "$runtime")")" in
    podman) rootless=$("$runtime" info --format '{{.Host.Security.Rootless}}' 2>/dev/null || true) ;;
    docker) rootless=$({ "$runtime" info --format '{{json .SecurityOptions}}' 2>/dev/null || true; } | grep -o 'name=rootless' || true) ;;
    *) printf 'rootless Podman or Docker is required for this probe\n' >&2; return 1 ;;
  esac
  if [[ "$rootless" != true && "$rootless" != *name=rootless* ]]; then
    printf 'rootless Podman or Docker is required for this probe\n' >&2
    return 1
  fi
}
