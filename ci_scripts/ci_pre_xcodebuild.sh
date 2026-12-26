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

# Only the internal-only workflow sets JOODLE_INTERNAL_CHANGELOG_214. This code
# keeps moods out of iCloud, so no other workflow may make an archive of it.
if [[ "${JOODLE_INTERNAL_CHANGELOG_214:-}" != 1 ]]; then
  echo "error: Mood 2.15 builds are internal only; use the internal TestFlight workflow" >&2
  exit 1
fi
echo "Joodle internal mood 2.15 build"
