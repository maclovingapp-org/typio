#!/bin/sh
# Build phase: Typio is Apple silicon only, but Sparkle's package ships a
# universal framework. Strips every architecture not in ARCHS from the
# embedded frameworks, re-signs what changed (innermost first), and fails the
# build if anything in the app still carries another architecture.
set -e

app="${TARGET_BUILD_DIR}/${WRAPPER_NAME}"
frameworks="${TARGET_BUILD_DIR}/${FRAMEWORKS_FOLDER_PATH}"
[ -d "$frameworks" ] || exit 0

machos() { find "$1" -type f -print0 | xargs -0 file | grep Mach-O | cut -d: -f1 | sort -u; }

changed=""
for f in $(machos "$frameworks"); do
    for arch in $(lipo -archs "$f"); do
        case " ${ARCHS} " in *" $arch "*) ;; *)
            lipo -remove "$arch" "$f" -output "$f"
            changed="$changed $f" ;;
        esac
    done
done

if [ -n "$changed" ] && [ "${CODE_SIGNING_ALLOWED:-YES}" = YES ]; then
    sign() {
        codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" --timestamp=none \
            --preserve-metadata=identifier,entitlements,flags,runtime --options runtime "$1"
    }
    # Bundles deepest first, so each one is signed after the code inside it.
    for fw in "$frameworks"/*.framework; do
        find "$fw" -depth \( -name "*.xpc" -o -name "*.app" \) -type d | while read -r b; do sign "$b"; done
        find "$fw" -type f -perm -111 ! -path "*.xpc/*" ! -path "*.app/*" | while read -r f; do
            file "$f" | grep -q Mach-O && sign "$f"
        done
        sign "$fw"
    done
fi

for f in $(machos "$app"); do
    for arch in $(lipo -archs "$f"); do
        case " ${ARCHS} " in *" $arch "*) ;; *)
            echo "error: ${f#$app/} still contains $arch"; exit 1 ;;
        esac
    done
done
echo "Every binary in ${WRAPPER_NAME} is ${ARCHS} only"
