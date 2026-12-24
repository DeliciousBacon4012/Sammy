#!/bin/zsh
# Keeps the parts Billy, Sammy, and Manny share the same in each of them: <App>/Shared, these
# scripts, docs/DESIGN.md, and docs/SHARED.md. Each app carries its own copy, so each still builds alone.
#
#   scripts/shared.sh check           fails if a shared file changed since the last `update`
#   scripts/shared.sh update          accepts this app's shared files as they are now
#   scripts/shared.sh compare <app>…  lists what differs from other checkouts
#   scripts/shared.sh copy <app>…     copies this app's shared files into other checkouts
#
# An app may leave out a shared file it has no use for; `copy` only replaces what's already there.
set -euo pipefail
cd "${0:A:h}/.."
source scripts/app.sh
sums=scripts/shared.sums

# Paths are listed without the app's name, so they mean the same in every app.
shared_files() {
  print -l $APP/Shared/*.swift scripts/check.sh scripts/release.sh scripts/shared.sh docs/DESIGN.md docs/SHARED.md | sed "s#^$APP/#App/#"
}
write_sums() { for file in $(shared_files); do print "$(shasum -a 256 < ${file/#App\//$APP/} | cut -d' ' -f1)  $file"; done > $sums; }
app_in() { (source "$1/scripts/app.sh" && print $APP); }

case ${1:-} in
  check)
    before=$(<$sums); now=$(sums=/dev/stdout write_sums)
    if [[ $before != $now ]]; then
      print -u2 "A shared file changed. If you meant it, run scripts/shared.sh update, then copy it to the other apps:"
      diff <(print -r -- $before) <(print -r -- $now) | sed -n 's/^[<>] [0-9a-f]*  /  /p' | sort -u >&2
      exit 1
    fi ;;
  update) write_sums; print "shared.sh: $(wc -l < $sums | tr -d ' ') shared files recorded" ;;
  compare|copy)
    (( $# > 1 )) || { print -u2 "Name at least one other app's folder."; exit 1; }
    for other in ${@:2}; do
      name=$(app_in $other); same=0
      for file in $(shared_files); do
        mine=${file/#App\//$APP/}; theirs=$other/${file/#App\//$name/}
        [[ -e $theirs ]] || continue
        if cmp -s $mine $theirs; then same=$((same + 1))
        elif [[ $1 == copy ]]; then cp -p $mine $theirs; print "$name: updated $file"
        else print "$name: $file is different"; fi
      done
      print "$name: $same shared files already the same"
      if [[ $1 == copy ]]; then $other/scripts/shared.sh update; fi
    done ;;
  *) sed -n '2,11s/^# \{0,1\}//p' scripts/shared.sh; exit 1 ;;
esac
