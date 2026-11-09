# `coi` on the Mac: runs coi in the Lima VM, in the folder you're in.
# Loaded from ~/.zshrc (setup.sh adds the line); works in bash too.
#
#   cd ~/coi/projects/<project>
#   coi shell                    # = limactl shell --workdir "$PWD" coi -- coi shell
#   coi shell --profile node
#   coi list                     # works from any folder
#
# A session's workspace is the folder coi runs in. The VM sees only
# ~/coi/projects, so `coi shell` and `coi run` refuse to start anywhere else
# (otherwise coi would use some other folder of the VM as the workspace).
coi() {
  local projects="$HOME/coi/projects" workdir=/
  case "$PWD/" in
    "$projects"/?*) workdir="$PWD" ;;
    *)
      case "${1:-shell}" in
        shell|run)
          echo "coi: start sessions from a project folder in ~/coi/projects (this is $PWD)." >&2
          echo "     cd ~/coi/projects/<project>, then coi ${1:-shell} again." >&2
          return 1 ;;
      esac ;;
  esac
  limactl shell --workdir "$workdir" "${COI_VM:-coi}" -- coi "$@"
}
