# Mac shell commands for coilab. Loaded from ~/.zshrc (setup.sh adds the
# line); works in bash too.
#
#   coilab / cl          start and drive project sessions (bin/coilab; cl help)
#   coi                  coi itself, run in the Lima VM in the folder you're in:
#     cd ~/coilab/projects/<project>
#     coi shell                    # = limactl shell --workdir "$PWD" coi -- coi shell
#     coi list                     # works from any folder
#
# A session's workspace is the folder coi runs in. The VM sees only
# ~/coilab/projects, so `coi shell` and `coi run` refuse to start anywhere else
# (otherwise coi would use some other folder of the VM as the workspace).
# A container's only way out is its project's gateway socket, which is named
# in the profile coilab writes for the project, so `coi shell` and `coi run`
# get that profile here unless you pass --profile yourself.

case ":$PATH:" in
  *":$HOME/coilab/bin:"*) ;;
  *) PATH="$HOME/coilab/bin:$PATH" ;;
esac
alias cl=coilab

coi() {
  local projects="$HOME/coilab/projects" workdir=/ project profile sub
  case "$PWD/" in
    "$projects"/?*)
      workdir="$PWD"
      case "${1:-shell} $*" in
        "shell "*--profile*|"run "*--profile*) ;;
        "shell "*|"run "*)
          project="${PWD#"$projects"/}"; project="${project%%/*}"
          profile="$(coilab profile "$project")" || return 1
          sub="${1:-shell}"; [ $# -eq 0 ] || shift
          limactl shell --workdir "$workdir" "${COI_VM:-coi}" -- coi "$sub" --profile "$profile" "$@"
          return ;;
      esac ;;
    *)
      case "${1:-shell}" in
        shell|run)
          echo "coi: start sessions from a project folder in ~/coilab/projects (this is $PWD)." >&2
          echo "     cd ~/coilab/projects/<project>, then coi ${1:-shell} again; or: cl shell <project>" >&2
          return 1 ;;
      esac ;;
  esac
  limactl shell --workdir "$workdir" "${COI_VM:-coi}" -- coi "$@"
}
