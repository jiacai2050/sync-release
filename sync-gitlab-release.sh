#!/usr/bin/env bash
#
# Sync a GitHub release (tag, body, and asset links) to GitLab.
#
# Required environment variables:
#   TAG, GITLAB_TOKEN, GH_TOKEN
# Optional:
#   GITLAB_PROJECT - project path, defaults to GITHUB_REPOSITORY
#   GITLAB_PACKAGE_NAME - Generic Package Registry package name (default: release)
#   GITHUB_STEP_SUMMARY
#   PUSH_TAG - push tag to GitLab (default: true)

set -euo pipefail

: "${TAG:?TAG is required}"
: "${GITLAB_TOKEN:?GITLAB_TOKEN is required}"
: "${GH_TOKEN:?GH_TOKEN is required}"

GITLAB_PROJECT="${GITLAB_PROJECT:-${GITHUB_REPOSITORY}}"
GITLAB_API="https://gitlab.com/api/v4"
GITLAB_PROJECT_ID=$(printf '%s' "$GITLAB_PROJECT" | jq -sRr @uri)
GITLAB_TAG=$(printf '%s' "$TAG" | jq -sRr @uri)
AUTH_HEADER="PRIVATE-TOKEN: ${GITLAB_TOKEN}"
GITHUB_STEP_SUMMARY="${GITHUB_STEP_SUMMARY:-}"
UPLOAD_JOBS="${UPLOAD_JOBS:-4}"
PUSH_TAG="${PUSH_TAG:-true}"
PACKAGE_NAME="${GITLAB_PACKAGE_NAME:-release}"
PACKAGE_VERSION="$TAG"
if [[ "$PUSH_TAG" != "true" && "$PUSH_TAG" != "false" ]]; then
  echo "PUSH_TAG must be true or false." >&2
  exit 1
fi
if ! [[ "$UPLOAD_JOBS" =~ ^[1-9][0-9]*$ ]]; then
  echo "UPLOAD_JOBS must be a positive integer." >&2
  exit 1
fi

release_json=$(mktemp)
existing_links=$(mktemp)
download_dir=$(mktemp -d)
link_dir=$(mktemp -d)
failed_dir=$(mktemp -d)
release_response=""
cleanup() {
  rm -f "$release_json" "$existing_links" "$release_response"
  rm -rf "$download_dir" "$link_dir" "$failed_dir"
}
trap cleanup EXIT

release_web_url="https://gitlab.com/${GITLAB_PROJECT}/-/releases/${TAG}"
write_summary() {
  if [[ -z "$GITHUB_STEP_SUMMARY" ]]; then
    return
  fi
  {
    printf '## GitLab Release\n\n'
    printf '[%s](%s)\n' "$release_web_url" "$release_web_url"
    printf '\n### Uploaded assets\n\n'
    while IFS= read -r -d '' link_file; do
      local base
      base=$(basename "$link_file")
      printf -- "- \`%s\`\n" "${base%.json}"
    done < <(find "$link_dir" -type f -name '*.json' -print0 | sort -z)
    local failed_file
    failed_file=$(find "$failed_dir" -type f -print -quit)
    if [[ -n "$failed_file" ]]; then
      printf '\n### Failed assets\n\n'
      while IFS= read -r -d '' failed_file; do
        printf -- "- \`%s\`\n" "$(basename "$failed_file")"
      done < <(find "$failed_dir" -type f -print0 | sort -z)
    fi
  } >>"$GITHUB_STEP_SUMMARY"
}

if [[ "$PUSH_TAG" == "true" ]]; then
  echo "Pushing tag ${TAG} to GitLab ..."
  GIT_TERMINAL_PROMPT=0 git push --force \
    "https://oauth2:${GITLAB_TOKEN}@gitlab.com/${GITLAB_PROJECT}.git" \
    "refs/tags/${TAG}:refs/tags/${TAG}"
fi

echo "Reading GitHub release ${TAG} ..."
gh api "repos/${GITHUB_REPOSITORY}/releases/tags/${TAG}" >"$release_json"

release_url="${GITLAB_API}/projects/${GITLAB_PROJECT_ID}/releases/${GITLAB_TAG}"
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
      echo "GitLab denied Release API access (HTTP 403). Check the token's Release permissions and project access." >&2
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
  local direct_asset_path
  local package_file
  local package_status
  name=$(basename "$file")
  link_file="${link_dir}/${name}.json"
  package_name=$(printf '%s' "$PACKAGE_NAME" | jq -sRr @uri)
  package_version=$(printf '%s' "$PACKAGE_VERSION" | jq -sRr @uri)
  package_url="${GITLAB_API}/projects/${GITLAB_PROJECT_ID}/packages/generic/${package_name}/${package_version}/$(printf '%s' "$name" | jq -sRr @uri)"
  if [[ "$name" =~ ^[A-Za-z0-9._-]*[A-Za-z0-9]$ ]] && ((${#name} <= 118)); then
    direct_asset_path="/binaries/${name}"
  else
    direct_asset_path="/binaries/asset-$(printf '%s' "$name" | shasum -a 256 | cut -c1-32)"
  fi

  package_file=$(mktemp)
  package_status=$(curl -sS -L -o "$package_file" -w '%{http_code}' \
    --header "$AUTH_HEADER" "$package_url") || {
    rm -f "$package_file"
    touch "$failed_dir/$name"
    return 1
  }
  if [[ "$package_status" == 200 ]] && cmp -s "$file" "$package_file"; then
    echo "Reusing GitLab package for ${name} ..."
  elif [[ "$package_status" == 200 || "$package_status" == 404 ]]; then
    upload_response=$(mktemp)
    echo "Uploading ${name} to GitLab Generic Package Registry ..."
    if ! curl -sS --fail-with-body --retry 3 --retry-delay 5 --retry-all-errors \
      --header "$AUTH_HEADER" \
      --upload-file "$file" \
      "$package_url" >"$upload_response"; then
      cat "$upload_response" >&2
      rm -f "$upload_response" "$package_file"
      touch "$failed_dir/$name"
      return 1
    fi
    rm -f "$upload_response"
  else
    echo "Failed to read GitLab package ${name} (HTTP ${package_status}); check Package Read permission." >&2
    rm -f "$package_file"
    touch "$failed_dir/$name"
    return 1
  fi
  rm -f "$package_file"

  jq -n --arg name "$name" --arg url "$package_url" --arg path "$direct_asset_path" \
    '{
      name: $name,
      url: $url,
      direct_asset_path: $path,
      link_type: "package"
    }' >"$link_file"
}
export -f upload_asset
export AUTH_HEADER GITLAB_API GITLAB_PROJECT_ID PACKAGE_NAME PACKAGE_VERSION existing_links link_dir failed_dir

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
  write_summary
  echo "One or more GitLab asset uploads failed (exit status: ${upload_status})." >&2
  exit "$upload_status"
fi

payload=$(jq -n --arg tag "$TAG" --slurpfile release "$release_json" '
  $release[0] as $r |
  {
    tag_name: $tag,
    name: ($r.name // $tag),
    description: ($r.body // "")
  }
')

echo "${method} GitLab release ${TAG} ..."
curl -fsS --request "$method" \
  --header "$AUTH_HEADER" \
  --header "Content-Type: application/json" \
  --data "$payload" \
  "$endpoint" >/dev/null

while IFS= read -r -d '' link_file; do
  name=$(jq -r '.name' "$link_file")
  link_id=$(jq -r --arg name "$name" 'first(.[] | select(.name == $name) | .id) // empty' "$existing_links")
  if [[ -n "$link_id" ]]; then
    link_method=PUT
    link_url="${release_url}/assets/links/${link_id}"
  else
    link_method=POST
    link_url="${release_url}/assets/links"
  fi
  echo "${link_method} GitLab release link ${name} ..."
  curl -fsS --request "$link_method" \
    --header "$AUTH_HEADER" \
    --header "Content-Type: application/json" \
    --data @"$link_file" \
    "$link_url" >/dev/null
done < <(find "$link_dir" -type f -print0)

write_summary

echo "Done: ${TAG} synced to GitLab."
