#!/usr/bin/env bash
set -Eeuo pipefail

# Download the latest unsigned LearningOS IPA built by GitHub Actions (ios-ipa.yml)
# and upload it to iCloud Drive (Apple:LearningOS-IPA/) via rclone.

REPO="${GITHUB_REPO:-zsyeh/time-tracker}"
WORKFLOW="${WORKFLOW_FILE:-ios-ipa.yml}"
BRANCH="${BUILD_BRANCH:-feat/ios-native-app}"
REMOTE_DIR="${ICLOUD_IPA_DIR:-Apple:LearningOS-IPA}"
RUN_ID="${1:-}"

if [[ -z "$RUN_ID" ]]; then
  RUN_ID=$(gh run list --repo "$REPO" --workflow "$WORKFLOW" --branch "$BRANCH" --status success --limit 1 --json databaseId --jq '.[0].databaseId')
fi

if [[ -z "$RUN_ID" || "$RUN_ID" == "null" ]]; then
  echo "No successful $WORKFLOW run found on $REPO ($BRANCH)." >&2
  exit 1
fi

STAGE=$(mktemp -d)
trap 'rm -rf -- "$STAGE"' EXIT

echo "Downloading IPA artifact from run $RUN_ID..."
gh run download "$RUN_ID" --repo "$REPO" --name "LearningOS-unsigned-ipa" --dir "$STAGE"

IPA_FILE=$(find "$STAGE" -maxdepth 2 -name '*.ipa' | head -n 1)
if [[ -z "$IPA_FILE" ]]; then
  echo "No .ipa found in downloaded artifact." >&2
  exit 1
fi

(cd "$(dirname "$IPA_FILE")" && sha256sum "$(basename "$IPA_FILE")" > "$(basename "$IPA_FILE").sha256")
echo "Uploading $(basename "$IPA_FILE") to $REMOTE_DIR..."
rclone mkdir "$REMOTE_DIR"
rclone copy "$IPA_FILE" "$REMOTE_DIR" --progress
rclone copy "${IPA_FILE}.sha256" "$REMOTE_DIR"
echo "Done! Current contents of $REMOTE_DIR:"
rclone lsl "$REMOTE_DIR"
