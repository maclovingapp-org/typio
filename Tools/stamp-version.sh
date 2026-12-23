#!/bin/sh
# Build phase: writes the git-derived version (Tools/version.sh) into the
# built app's Info.plist, before Xcode signs it.
set -e

plist="${TARGET_BUILD_DIR}/${INFOPLIST_PATH}"
[ -f "$plist" ] || { echo "warning: No Info.plist at $plist; version not stamped"; exit 0; }

eval "$("${SRCROOT}/Tools/version.sh")"
# Tools/release.sh builds a release before tagging it, so it says which
# version and build the release will be (build settings arrive as variables).
[ -n "${TYPIO_VERSION_OVERRIDE:-}" ] && TYPIO_VERSION="$TYPIO_VERSION_OVERRIDE"
[ -n "${TYPIO_BUILD_OVERRIDE:-}" ] && TYPIO_BUILD="$TYPIO_BUILD_OVERRIDE"
# The Macloving release pipeline builds a shallow clone of the tag and sets
# MARKETING_VERSION and CURRENT_PROJECT_VERSION (its build number, which
# always increases); the project's own values are 0.1.0 and 1.
if [ "${CURRENT_PROJECT_VERSION:-1}" != 1 ]; then
    TYPIO_VERSION="$MARKETING_VERSION"
    TYPIO_BUILD="$CURRENT_PROJECT_VERSION"
fi
/usr/libexec/PlistBuddy \
    -c "Set :CFBundleShortVersionString ${TYPIO_VERSION}" \
    -c "Set :CFBundleVersion ${TYPIO_BUILD}" \
    "$plist"
echo "Stamped Typio ${TYPIO_VERSION} (${TYPIO_BUILD})"
