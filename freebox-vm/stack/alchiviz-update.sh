#!/bin/sh
set -eu

cd "$(dirname "$0")"
build_context=$(docker compose config alchiviz | sed -n 's/^ *context: //p')
repository=${build_context%#*}
branch=${build_context#*#}
built_revision_file=${STATE_DIRECTORY:?}/revision

revision=$(git ls-remote "$repository" "refs/heads/$branch" | cut -f1)
[ -n "$revision" ]
if [ "$revision" = "$(cat "$built_revision_file" 2>/dev/null)" ]; then
    exit 0
fi

docker compose up --detach --build alchiviz
echo "$revision" > "$built_revision_file"
