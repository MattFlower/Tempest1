# Build Tempest.app (Release)
build:
    xcodegen generate
    xcodebuild build -scheme Tempest -configuration Release -destination 'platform=macOS' -derivedDataPath build

# Build and copy to /Applications
install: build
    rm -rf /Applications/Tempest.app
    cp -R build/Build/Products/Release/Tempest.app /Applications/
    @echo "Installed Tempest.app to /Applications"
