#!/usr/bin/env bash
#
# Sync a GitHub release (tag, body, and asset links) to GitLab.
#
# Required environment variables:
#   TAG, GITLAB_TOKEN, GH_TOKEN
# Optional:
#   GITLAB_PROJECT - project path, defaults to GITHUB_REPOSITORY
#   GITHUB_STEP_SUMMARY

set -euo pipefail

: "${TAG:?TAG is required}"
: "${GITLAB_TOKEN:?GITLAB_TOKEN is required}"
: "${GH_TOKEN:?GH_TOKEN is required}"

GITLAB_PROJECT="${GITLAB_PROJECT:-${GITHUB_REPOSITORY}}"
GITLAB_API="https://gitlab.com/api/v4"
GITLAB_PROJECT_ID=$(printf '%s' "$GITLAB_PROJECT" | jq -sRr @uri)
AUTH_HEADER="PRIVATE-TOKEN: ${GITLAB_TOKEN}"
GITHUB_STEP_SUMMARY="${GITHUB_STEP_SUMMARY:-}"
UPLOAD_JOBS="${UPLOAD_JOBS:-4}"
PACKAGE_NAME="github-release"
PACKAGE_VERSION="${TAG#v}"
if ! [[ "$PACKAGE_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "TAG must be vX.Y.Z or X.Y.Z for GitLab Generic Package Registry uploads." >&2
  exit 1
fi
if ! [[ "$UPLOAD_JOBS" =~ ^[1-9][0-9]*$ ]]; then
  echo "UPLOAD_JOBS must be a positive integer." >&2
  exit 1
fi

release_json=$(mktemp)
askpass_file=$(mktemp)
existing_links=$(mktemp)
download_dir=$(mktemp -d)
link_dir=$(mktemp -d)
release_response=""
cleanup() {
  rm -f "$release_json" "$askpass_file" "$existing_links" "$release_response"
  rm -rf "$download_dir" "$link_dir"
}
trap cleanup EXIT

cat >"$askpass_file" <<'EOF'
#!/bin/sh
case "$1" in
  *Username*) printf '%s\n' oauth2 ;;
  *) printf '%s\n' "$GITLAB_TOKEN" ;;
esac
EOF
chmod 700 "$askpass_file"

echo "Pushing tag ${TAG} to GitLab ..."
GIT_ASKPASS="$askpass_file" GIT_TERMINAL_PROMPT=0 git push --force \
  "https://gitlab.com/${GITLAB_PROJECT}.git" \
  "refs/tags/${TAG}:refs/tags/${TAG}"

echo "Reading GitHub release ${TAG} ..."
gh api "repos/${GITHUB_REPOSITORY}/releases/tags/${TAG}" >"$release_json"

release_url="${GITLAB_API}/projects/${GITLAB_PROJECT_ID}/releases/${TAG}"
release_response=$(mktemp)
release_status=$(curl -sS -o "$release_response" -w '%{http_code}' \
  --header "$AUTH_HEADER" "$release_url")
case "$release_status" in
  200)
    method=PUT
    endpoint="$release_url"
    jq '(.assets.links // [])' "$release_response" >"$existing_links"
    ;;
  404)
    method=POST
    endpoint="${GITLAB_API}/projects/${GITLAB_PROJECT_ID}/releases"
    printf '[]\n' >"$existing_links"
    ;;
  *)
    if [[ "$release_status" == "403" ]]; then
      echo "GitLab denied Release API access (HTTP 403). Grant the fine-grained token Project features > Release > Read, Create, and Update; Package Registry > Generic Packages > Create; and Git and other operations > Code > Push, and ensure the token owner can access the project." >&2
    fi
    cat "$release_response" >&2
    echo "Failed to inspect GitLab release ${TAG} (HTTP ${release_status})." >&2
    exit 1
    ;;
esac
rm -f "$release_response"
release_response=""

upload_asset() {
  local file="$1"
  local name
  local upload_response
  local link_file
  local package_name
  local package_version
  local package_url
  local filepath
  name=$(basename "$file")
  link_file="${link_dir}/${name}.json"
  package_name=$(printf '%s' "$PACKAGE_NAME" | jq -sRr @uri)
  package_version=$(printf '%s' "$PACKAGE_VERSION" | jq -sRr @uri)
  package_url="${GITLAB_API}/projects/${GITLAB_PROJECT_ID}/packages/generic/${package_name}/${package_version}/$(printf '%s' "$name" | jq -sRr @uri)"
  filepath=$(printf '%s' "$name" | sed 's/[^A-Za-z0-9._-]/-/g')

  if jq -e --arg name "$name" \
    'any(.[]; .name == $name and (.url | contains("/packages/generic/")))' \
    "$existing_links" >/dev/null; then
    jq --arg name "$name" \
      'map(select(.name == $name and (.url | contains("/packages/generic/"))))[0]' \
      "$existing_links" >"$link_file"
    echo "Reusing GitLab package for ${name} ..."
    return
  fi

  upload_response=$(mktemp)
  echo "Uploading ${name} to GitLab Generic Package Registry ..."
  if ! curl -sS --fail-with-body --retry 3 --retry-delay 5 --retry-all-errors \
    --header "$AUTH_HEADER" \
    --upload-file "$file" \
    "$package_url" >"$upload_response"; then
    cat "$upload_response" >&2
    rm -f "$upload_response"
    return 1
  fi

  jq -n --arg name "$name" --arg url "$package_url" --arg filepath "$filepath" \
    '{
      name: $name,
      url: $url,
      filepath: ("/binaries/" + $filepath),
      link_type: "package"
    }' >"$link_file"
  rm -f "$upload_response"
}
export -f upload_asset
export AUTH_HEADER GITLAB_API GITLAB_PROJECT_ID PACKAGE_NAME PACKAGE_VERSION existing_links link_dir

gh release download "$TAG" --dir "$download_dir"
# shellcheck disable=SC2016
if find "$download_dir" -type f -print0 |
  xargs -0 -r -P "$UPLOAD_JOBS" -I {} bash -e -c \
    'upload_asset "$1"' _ {}; then
  upload_status=0
else
  upload_status=$?
fi
if (( upload_status != 0 )); then
  echo "One or more GitLab asset uploads failed (exit status: ${upload_status})." >&2
  exit "$upload_status"
fi

if find "$link_dir" -type f -print -quit | grep -q .; then
  links=$(find "$link_dir" -type f -print0 | xargs -0 jq -s .)
else
  links='[]'
fi

payload=$(jq -n --arg tag "$TAG" --slurpfile release "$release_json" \
  --argjson links "$links" '
  $release[0] as $r |
  {
    tag_name: $tag,
    name: ($r.name // $tag),
    description: ($r.body // ""),
    assets: {links: $links}
  }
')

echo "${method} GitLab release ${TAG} ..."
response=$(curl -fsS --request "$method" \
  --header "$AUTH_HEADER" \
  --header "Content-Type: application/json" \
  --data "$payload" \
  "$endpoint")

release_web_url="https://gitlab.com/${GITLAB_PROJECT}/-/releases/${TAG}"
if [[ -n "$GITHUB_STEP_SUMMARY" ]]; then
  {
    printf '## GitLab Release\n\n'
    printf '[%s](%s)\n' "$release_web_url" "$release_web_url"
  } >>"$GITHUB_STEP_SUMMARY"
fi

echo "$response" | jq -r '"Done: \(.tag_name) synced to GitLab with \((.assets.links // []) | length) asset links."'
