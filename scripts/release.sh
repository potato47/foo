#!/bin/zsh
# Builds and publishes the version in project.yml.
#
#   scripts/release.sh dist       test, build, notarize and sign Foo.dmg and its appcast. Publishes nothing.
#   scripts/release.sh publish    push the tag and publish what `dist` has built
#
# The keychain needs a Developer ID certificate, the notarytool profile "foo-notary",
# and the key for updates, which Sparkle's generate_keys keeps in the account below.

set -euo pipefail
cd ${0:A:h}/..

repository=potato47/foo
identity="Developer ID Application"
profile=foo-notary
account=dev.semicoder.foo
sparkle=build/SourcePackages/artifacts/sparkle/Sparkle/bin

setting() { sed -nE "s/^ *$1: \"(.*)\"\$/\1/p" project.yml }
step() { print -r -- "==> $1" }
die() { print -ru2 -- "error: $1"; exit 1 }

version=$(setting MARKETING_VERSION)
build=$(setting CURRENT_PROJECT_VERSION)
[[ -n $version && -n $build ]] || die "project.yml has no version"
tag=v$version
notes=releases/$version.md
out=build/release/$version
# Only the files in this folder are published.
feed=$out/feed
# Copies of this many versions before it load only what has changed.
deltas=3

# GitHub remembers an answer for a while. Without this, installed copies would
# get the one from before the release.
fresh() { print -r -- "$1?$RANDOM$RANDOM" }

check_source() {
    [[ -z $(git status --porcelain) ]] || die "there are uncommitted changes"
    [[ -s $notes ]] || die "$notes is missing"
    [[ $(curl -sSL -o /dev/null -w '%{http_code}' $(fresh https://github.com/$repository/releases/download/$tag/appcast.xml)) == 404 ]] \
        || die "$tag is already published"
    # An interrupted run may have pushed the tag already.
    local tagged=$(tagged_commit)
    [[ -z $tagged || $tagged == $(git rev-parse HEAD) ]] || die "$tag points to another commit"
}

# The commit of the tag on GitHub. The last line is the commit of an annotated tag.
tagged_commit() { git ls-remote origin "refs/tags/$tag" "refs/tags/$tag^{}" | tail -1 | cut -f1 }

push_tag() {
    git fetch --quiet origin main
    git merge-base --is-ancestor HEAD origin/main || die "push main first"
    [[ -z $(tagged_commit) ]] || return 0
    git rev-parse -q --verify refs/tags/$tag >/dev/null || git tag -a $tag -m "Foo $version"
    [[ $(git rev-parse "$tag^{commit}") == $(git rev-parse HEAD) ]] || die "the local tag $tag points to another commit"
    git push --quiet origin refs/tags/$tag
}

# Installed copies compare build numbers, so a lower one would never be offered.
check_build_number() {
    local url=https://github.com/$repository/releases/latest/download/appcast.xml
    local response code published
    response=$(curl -sSL -w '\n%{http_code}' $(fresh $url))
    code=${response##*$'\n'}
    [[ $code == 404 ]] && return
    [[ $code == 200 ]] || die "cannot read the published appcast (HTTP $code)"
    published=$(print -r -- $response | sed -nE 's/.*<sparkle:version>([0-9]+)<.*/\1/p' | sort -n | tail -1)
    [[ -n $published ]] || die "the published appcast has no version"
    (( build > published )) || die "the build number must be higher than $published"
}

# Foo.dmg gets an appcast and the differences to the versions before it. Sparkle
# loads the whole image when there is none for a copy, or when it does not fit.
make_appcast() {
    local work=$out/appcast published previous file signature
    rm -rf $work
    mkdir -p $work
    # On its own line, so that a failure ends the script.
    published=$(gh release list -R $repository --exclude-drafts --exclude-pre-releases -L $((deltas + 1)) \
        --json tagName -q "[.[].tagName | select(. != \"$tag\")][:$deltas][]")
    for previous in ${(f)published}; do
        gh release download $previous -R $repository -p Foo.dmg -O $work/Foo-$previous.dmg
    done
    cp $feed/Foo.dmg $work/Foo.dmg
    cp $notes $work/Foo.md
    $sparkle/generate_appcast --account $account --embed-release-notes --maximum-versions 1 --maximum-deltas $deltas \
        --download-url-prefix https://github.com/$repository/releases/download/$tag/ \
        --link https://github.com/$repository $work
    grep -q "<sparkle:version>$build<" $work/appcast.xml || die "the appcast does not contain build $build"
    mv $work/appcast.xml $work/*.delta(N) $feed/

    for file in $feed/Foo.dmg $feed/*.delta(N); do
        signature=$(sed -nE "s|.*<enclosure url=\"[^\"]*/${file:t}\".*sparkle:edSignature=\"([^\"]+)\".*|\1|p" $feed/appcast.xml)
        swift scripts/verify-update.swift $(plutil -extract SUPublicEDKey raw $out/export/Foo.app/Contents/Info.plist) \
            "$signature" $file
    done
}

dist() {
    check_source
    check_build_number
    xcrun notarytool history --keychain-profile $profile >/dev/null || die "the notarytool profile $profile does not work"

    step "Test"
    make test
    rm -rf $out
    mkdir -p $feed

    step "Archive Foo $version ($build)"
    make gen
    xcodebuild archive -project Foo.xcodeproj -scheme Foo -configuration Release \
        -derivedDataPath build -destination 'generic/platform=macOS' -archivePath $out/Foo.xcarchive -quiet
    # The export also signs the helpers inside Sparkle.
    xcodebuild -exportArchive -archivePath $out/Foo.xcarchive -exportPath $out/export \
        -exportOptionsPlist scripts/ExportOptions.plist -quiet
    codesign --verify --deep --strict $out/export/Foo.app

    step "Create Foo.dmg"
    mkdir $out/image
    ditto $out/export/Foo.app $out/image/Foo.app
    ln -s /Applications $out/image/Applications
    hdiutil create -quiet -volname Foo -srcfolder $out/image -fs APFS -format ULFO $feed/Foo.dmg
    codesign --sign $identity --timestamp $feed/Foo.dmg

    step "Notarize"
    xcrun notarytool submit $feed/Foo.dmg --keychain-profile $profile --wait --timeout 30m \
        --output-format json > $out/notarization.json || true
    if [[ $(plutil -extract status raw $out/notarization.json) != Accepted ]]; then
        xcrun notarytool log $(plutil -extract id raw $out/notarization.json) --keychain-profile $profile || true
        die "Apple did not accept the disk image"
    fi
    xcrun stapler staple -q $feed/Foo.dmg
    xcrun stapler validate -q $feed/Foo.dmg
    spctl --assess --type open --context context:primary-signature $feed/Foo.dmg
    spctl --assess --type execute $out/export/Foo.app

    step "Sign the appcast"
    make_appcast

    git rev-parse HEAD > $out/commit
    step "Ready: $feed"
    (cd $feed && shasum -a 256 *)
}

publish() {
    check_source
    check_build_number
    [[ -f $out/commit ]] || die "run \`make dist\` first"
    local commit=$(<$out/commit)
    [[ $commit == $(git rev-parse HEAD) ]] || die "the disk image was built from another commit"

    step "Publish $tag"
    push_tag
    # A draft is not visible, so nobody gets a release without its files. An
    # interrupted run may have left one.
    gh release view $tag -R $repository >/dev/null 2>&1 \
        || gh release create $tag -R $repository --verify-tag --draft --title "Foo $version" --notes-file $notes
    gh release upload $tag -R $repository --clobber $feed/*
    local file expected
    for file in $feed/*(:t); do
        expected=sha256:$(shasum -a 256 $feed/$file | cut -d' ' -f1)
        [[ $(gh release view $tag -R $repository --json assets -q ".assets[] | select(.name == \"$file\").digest") == $expected ]] \
            || die "$file was not uploaded correctly. The release is still a draft."
    done
    gh release edit $tag -R $repository --draft=false --latest
}

case ${1:-} in
    dist) dist ;;
    publish) publish ;;
    *) die "usage: scripts/release.sh dist|publish" ;;
esac
