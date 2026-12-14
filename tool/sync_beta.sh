#!/bin/bash
# Update the dedicated beta clone without switching branches or rewriting history.
set -euo pipefail
cd "$(dirname "$0")/.."
branch=mvp/closed-beta-2027-01-03
stop() { echo "$1" >&2; exit 1; }

test "$(git rev-parse --show-prefix)" = "" || stop "Run in the Vibic checkout."
test "$(git symbolic-ref --quiet --short HEAD)" = "$branch" ||
  stop "Switch to the beta clone first. Current branch left untouched."
case "$(git remote get-url origin)" in
  https://github.com/Acedi-tech/vibic-android-flutter.git|https://github.com/Acedi-tech/vibic-android-flutter|git@github.com:Acedi-tech/vibic-android-flutter.git) ;;
  *) stop "Unexpected origin. Check the repository address." ;;
esac
changes=$(git status --porcelain --untracked-files=normal)
test -z "$changes" || stop "Local changes detected. Review git status before updating."
before=$(git rev-parse HEAD)
git fetch --no-tags origin "refs/heads/$branch"
target=$(git rev-parse --verify 'FETCH_HEAD^{commit}')
git merge-base --is-ancestor "$before" "$target" ||
  stop "Local history differs from GitHub. Review the commits before updating."
git merge --ff-only --no-overwrite-ignore "$target"
test "$(git rev-parse HEAD)" = "$target" || stop "Verify the checkout before building."
echo "Vibic beta $target"
