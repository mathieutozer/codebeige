# Generate the Xcode workspace and open it. Use this rather than a plain
# `tuist generate`, which leaves package dependencies on deployment targets
# Xcode 27 refuses (see scripts/generate.sh).
.PHONY: open generate build

open: generate
	open CodeBeige.xcworkspace

generate:
	./scripts/generate.sh

build: generate
	xcodebuild -workspace CodeBeige.xcworkspace -scheme CodeBeige -destination 'platform=macOS' build
