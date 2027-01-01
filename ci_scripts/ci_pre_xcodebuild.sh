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

# Only the internal-only workflow sets JOODLE_INTERNAL_CHANGELOG_214. These builds
# are for the internal group only, so no other workflow may build them.
if [[ "${JOODLE_INTERNAL_CHANGELOG_214:-}" != 1 ]]; then
  echo "error: Photo 2.16 builds are internal only; use the internal TestFlight workflow" >&2
  exit 1
fi

# What's New of 2.16 is not public yet. This key opens it in internal builds.
/usr/bin/plutil -insert "$key" -string "https://portfolio-git-joodle-216-xmliszts-projects.vercel.app/api/changelogs/joodle/2.16" "$plist"
echo "Joodle internal photo 2.16 build, What's New 2.16 enabled"
