# Show current version
version:
    @grep 'MARKETING_VERSION' project.yml | head -1 | sed 's/.*"\(.*\)".*/\1/'

# Bump major version (X.0.0)
inc-major:
    @current=$(grep 'MARKETING_VERSION' project.yml | head -1 | sed 's/.*"\(.*\)".*/\1/') && \
    major=$(echo "$current" | cut -d. -f1) && \
    new="$((major + 1)).0.0" && \
    sed -i '' "s/MARKETING_VERSION: \"$current\"/MARKETING_VERSION: \"$new\"/" project.yml && \
    echo "Version: $current → $new"

# Bump minor version (x.Y.0)
inc-minor:
    @current=$(grep 'MARKETING_VERSION' project.yml | head -1 | sed 's/.*"\(.*\)".*/\1/') && \
    major=$(echo "$current" | cut -d. -f1) && \
    minor=$(echo "$current" | cut -d. -f2) && \
    new="$major.$((minor + 1)).0" && \
    sed -i '' "s/MARKETING_VERSION: \"$current\"/MARKETING_VERSION: \"$new\"/" project.yml && \
    echo "Version: $current → $new"

# Build Tempest.app (Release)
build:
    xcodegen generate
    xcodebuild build -scheme Tempest -configuration Release -destination 'platform=macOS' -derivedDataPath build

# Run all tests (unit + E2E)
test:
    xcodegen generate
    xcodebuild test -scheme Tempest -destination 'platform=macOS'

run:
    build/Build/Products/Release/Tempest.app/Contents/MacOS/Tempest

# Run unit tests only (no app launch)
test-unit:
    xcodegen generate
    xcodebuild test -scheme Tempest -destination 'platform=macOS' -only-testing:TempestTests -skip-testing:TempestUITests

# Build, archive, and open in Xcode Organizer for distribution (auto-bumps patch version)
release:
    #!/usr/bin/env bash
    set -euo pipefail
    current=$(grep 'MARKETING_VERSION' project.yml | head -1 | sed 's/.*"\(.*\)".*/\1/')
    major=$(echo "$current" | cut -d. -f1)
    minor=$(echo "$current" | cut -d. -f2)
    patch=$(echo "$current" | cut -d. -f3)
    new="$major.$minor.$((patch + 1))"
    build=$(grep 'CURRENT_PROJECT_VERSION' project.yml | head -1 | sed 's/.*"\(.*\)".*/\1/')
    newbuild=$((build + 1))
    sed -i '' "s/MARKETING_VERSION: \"$current\"/MARKETING_VERSION: \"$new\"/" project.yml
    sed -i '' "s/CURRENT_PROJECT_VERSION: \"$build\"/CURRENT_PROJECT_VERSION: \"$newbuild\"/" project.yml
    echo "Version: $current → $new (build $newbuild)"
    xcodegen generate
    rm -rf Tempest.xcarchive
    xcodebuild archive -project Tempest.xcodeproj -scheme Tempest -archivePath ./Tempest.xcarchive
    open Tempest.xcarchive

# Build and copy to /Applications
install: build
    rm -rf /Applications/Tempest.app
    cp -R build/Build/Products/Release/Tempest.app /Applications/
    @echo "Installed Tempest.app to /Applications"
