# Platform layer: the only code that differs between Linux and macOS (HISTORY decisions 36, 37).

detach() {   # detach cmd...: run cmd in a new session
  if command -v setsid >/dev/null; then setsid -f "$@"
  else perl -MPOSIX=setsid -e 'fork and exit; setsid; exec { $ARGV[0] } @ARGV or die "exec $ARGV[0]: $!\n"' -- "$@"; fi
}

locked() {   # locked <lockfile> cmd...: run cmd under an exclusive lock ($^F keeps the lock's fd open across exec)
  if command -v flock >/dev/null; then flock "$@"
  else perl -MFcntl=:flock -e '$^F = 255; open my $l, ">>", shift or die "$!\n"; flock $l, LOCK_EX or die "$!\n";
    exec { $ARGV[0] } @ARGV or die "$!\n"' -- "$@"; fi
}

now() { date +%FT%T%z | sed -E 's/([0-9]{2})$/:\1/'; }   # = GNU `date -Is`

open_page() {   # Linux `open` is openvt, not a browser
  if [ "$(uname)" = Darwin ]; then detach open "$1"; else detach xdg-open "$1"; fi >/dev/null 2>&1
}

# The box: an explainer can write only to the page dir, runs/ and its scratch dir (its TMPDIR). config_check keeps the
# page dir apart from the data dir and ~/.pi. With no box, no explainer runs.
box_init() {
  mkdir -p "$D/runs"
  if command -v bwrap >/dev/null; then BOX=bwrap
  elif command -v sandbox-exec >/dev/null; then BOX=sandbox-exec
  else echo "$(now) ERROR no sandbox (bwrap or sandbox-exec): explainer skipped (fail closed)" >>"$D/run.log"; return 1; fi
}

# box_run <scratch> cmd...  bwrap: later mounts cover earlier ones, and the data dir (the cwd) is bound again in case
# it sits under the throwaway /tmp. sandbox-exec needs real paths.
box_run() {
  local t=$1; shift
  case $BOX in
    bwrap) bwrap --ro-bind / / --tmpfs /tmp --bind "$OUT" "$OUT" --bind "$t" "$t" --ro-bind "$D" "$D" \
      --bind "$D/runs" "$D/runs" --dev /dev --proc /proc -- env TMPDIR="$t" "$@" ;;
    sandbox-exec) env TMPDIR="$t" sandbox-exec -p '(version 1) (allow default) (deny file-write*)
      (allow file-write* (subpath (param "OUT")) (subpath (param "RUNS")) (subpath (param "TMP"))
        (literal "/dev/null") (regex #"^/dev/fd/"))' \
      -D "OUT=$(readlink -f "$OUT")" -D "RUNS=$(readlink -f "$D/runs")" -D "TMP=$(readlink -f "$t")" "$@" ;;
  esac
}

# scratch_new: set SCRATCH to a new scratch dir, ve-box.<pid>.<random>, after removing this user's dirs whose run is
# gone (a killed run cannot remove its own). Random: /tmp may be shared. Call it directly, never in $(...): the pid
# would be that subshell's. `exec sh` makes $PPID the caller's pid on bash 3.2 too, which has no $BASHPID.
scratch_new() {
  local d p pid; pid=$(exec sh -c 'echo "$PPID"')
  command -v ps >/dev/null && for d in "${TMPDIR:-/tmp}"/ve-box.*; do   # no ps: no sweep, rather than all
    p=${d##*/ve-box.}; p=${p%%.*}
    [ -d "$d" ] && [ -O "$d" ] && ! ps -p "$p" >/dev/null 2>&1 && rm -rf "$d"
  done
  SCRATCH=$(mktemp -d "${TMPDIR:-/tmp}/ve-box.$pid.XXXXXX")
}
# scratch_fresh <scratch>: empty it (never remove it: the name must stay ours) and put a fresh copy of the pi profile
# in it, before every pi call. -L copies the catalog, not its link; a dangling link is skipped.
scratch_fresh() {
  local f; rm -rf "$1"/* "$1"/.[!.]* && mkdir "$1/pi-agent" || return 1
  for f in "$D/pi-agent"/* "$D/pi-agent"/.[!.]*; do [ -e "$f" ] && cp -RL "$f" "$1/pi-agent/"; done; return 0
}
