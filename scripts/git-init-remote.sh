# git init-remote <url> [dir]
#
# Creates a repository whose object format (sha1 or sha256) matches the
# remote's, then adds the remote as origin. `git clone` already follows the
# remote; this covers starting a repo locally that will push to an existing,
# possibly empty, remote.
#
# The repo is created first and the remote probed from inside it, so the
# directory's includeIf (SSH host alias, identity) applies to the probe.
# If the remote uses the other format, the just-created, empty .git is
# replaced.

usage() {
  echo "usage: git init-remote <url> [dir]" >&2
  exit 2
}

[ $# -ge 1 ] && [ $# -le 2 ] || usage
url=$1
if [ $# -eq 2 ]; then
  dir=$2
else
  dir=$(basename "${url%/}" .git)
  dir=${dir##*:}
fi

if [ -e "$dir" ] && [ -n "$(ls -A "$dir")" ]; then
  echo "git init-remote: '$dir' exists and is not empty" >&2
  exit 1
fi

git init -q "$dir"
git -C "$dir" remote add origin "$url"

# Protocol v2 servers state their format as a capability, even for an empty
# repository, so the trace carries it before any refs are sent.
if ! trace=$(GIT_TRACE_PACKET=1 git -C "$dir" -c protocol.version=2 \
  ls-remote origin 2>&1 >/dev/null); then
  printf '%s\n' "$trace" | grep -v 'packet:' >&2 || true
  echo "git init-remote: could not reach $url; left $dir with the default format" >&2
  exit 1
fi

fmt=$(printf '%s\n' "$trace" | grep -o 'object-format=[a-z0-9]*' | head -n1 | cut -d= -f2 || true)
if [ -z "$fmt" ]; then
  # Old servers that don't advertise a format only speak SHA-1.
  fmt=sha1
fi

current=$(git -C "$dir" rev-parse --show-object-format)
if [ "$fmt" != "$current" ]; then
  rm -rf "${dir:?}/.git"
  git init -q --object-format="$fmt" "$dir"
  git -C "$dir" remote add origin "$url"
fi

echo "Initialised $dir ($fmt, matching origin $url)"
