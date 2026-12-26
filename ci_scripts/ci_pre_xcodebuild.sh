#!/bin/bash
set -e

# Create Secrets.xcconfig from Xcode Cloud environment variables
cat > "$CI_PRIMARY_REPOSITORY_PATH/Secrets.xcconfig" <<EOF
POSTHOG_API_KEY = $POSTHOG_API_KEY
POSTHOG_HOST = $POSTHOG_HOST
EOF

plist="$CI_PRIMARY_REPOSITORY_PATH/Joodle/Info.plist"
key=JoodleInternalChangelog214
if /usr/bin/plutil -extract "$key" raw "$plist" >/dev/null 2>&1; then
  /usr/bin/plutil -remove "$key" "$plist"
fi

# The internal-only workflow is the one that sets JOODLE_INTERNAL_CHANGELOG_214.
# Any other workflow would make an App Store-eligible archive of this branch.
mood_faces_branch=feat/2.14-whats-new-internal-mood-faces
if [[ "${CI_BRANCH:-}" == "$mood_faces_branch" ]]; then
  if [[ "${JOODLE_INTERNAL_CHANGELOG_214:-}" != 1 ]]; then
    echo "error: Mood Faces builds are internal only; use the internal TestFlight workflow" >&2
    exit 1
  fi
  echo "Joodle internal Mood Faces build"
  exit 0
fi

internal_branch=feat/2.14-whats-new-internal
if [[ "${CI_XCODEBUILD_ACTION:-}" == archive && "${JOODLE_INTERNAL_CHANGELOG_214:-}" == 1 && "${CI_BRANCH:-}" != "$internal_branch" ]]; then
  echo "error: JOODLE_INTERNAL_CHANGELOG_214=1 requires branch $internal_branch" >&2
  exit 1
fi

if [[ "${CI_XCODEBUILD_ACTION:-}" == archive && "${CI_BRANCH:-}" == "$internal_branch" ]]; then
  if [[ "${JOODLE_INTERNAL_CHANGELOG_214:-}" != 1 ]]; then
    echo "error: Internal 2.14 archives require JOODLE_INTERNAL_CHANGELOG_214=1" >&2
    exit 1
  fi
  /usr/bin/plutil -insert "$key" -string "https://portfolio-3ijoxosvz-xmliszts-projects.vercel.app/api/changelogs/joodle/2.14" "$plist"
  echo "Joodle internal 2.14 changelog enabled (6306416c)"
else
  echo "Joodle published changelogs only"
fi
