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

# Build, archive, and open in Xcode Organizer for distribution
release:
    xcodegen generate
    rm -rf Tempest.xcarchive
    xcodebuild archive -project Tempest.xcodeproj -scheme Tempest -archivePath ./Tempest.xcarchive
    open Tempest.xcarchive

# Build and copy to /Applications
install: build
    rm -rf /Applications/Tempest.app
    cp -R build/Build/Products/Release/Tempest.app /Applications/
    @echo "Installed Tempest.app to /Applications"
