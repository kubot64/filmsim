export DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer

.PHONY: test test-py test-swift lint lint-py lint-swift fmt xcode ci luts fixtures archive device device-test

test: test-py test-swift

test-py:
	cd research && uv run pytest -q -rs

test-swift:
	cd ios/FilmSimCore && swift test

lint: lint-py lint-swift

lint-py:
	cd research && uv run ruff check . && uv run ruff format --check .

# `swift format` ships with the Xcode toolchain (CI uses the same Xcode as local builds); .swift-format at the root holds the settings.
# Only the Swift files git tracks or would track: a build folder under ios/ (gitignored) holds generated ones.
SWIFT_FILES = git ls-files -z --cached --others --exclude-standard -- 'ios/*.swift'

lint-swift:
	$(SWIFT_FILES) | xargs -0 swift format lint --strict --parallel

fmt:
	cd research && uv run ruff check --fix . && uv run ruff format .
	$(SWIFT_FILES) | xargs -0 swift format --in-place --parallel

xcode:
	cd ios && xcodegen generate

luts:
	bash scripts/fetch_luts.sh

# Debug build on the connected iPhone (scripts/install_device.sh; TEAM and DEVICE in .device.env).
# CONSOLE=1 stays attached and prints the app's stdout.
device:
	bash scripts/install_device.sh

# Photos with both cameras and the metering check on the connected iPhone, checked on the Mac
# (scripts/device_smoke.sh). THIRDS=-1 sets −⅓ EV on the dial instead of the default +⅔.
# ONLY=<test> runs one UI test and exports what it attached.
device-test:
	bash scripts/device_smoke.sh

# Python outputs the Swift tests compare against (research/filmsim/fixtures.py).
fixtures:
	cd research && uv run python scripts/write_fixtures.py

# Local full check. GitHub Actions runs the same steps as parallel jobs in
# .github/workflows/ci.yml (python / swift-package / ios-app) so macOS runners
# are not blocked on the Linux Python job.
ci: luts
	cd research && uv sync --locked && uv run ruff check . && uv run ruff format --check . && uv run pytest -q -rs
	$(SWIFT_FILES) | xargs -0 swift format lint --strict --parallel
	cd ios/FilmSimCore && swift test
	cd ios && xcodegen generate && xcodebuild -project FilmSim.xcodeproj -scheme FilmSim -destination 'generic/platform=iOS Simulator' -configuration Debug CODE_SIGNING_ALLOWED=NO build -quiet
	cd ios && xcodebuild -project FilmSim.xcodeproj -scheme FilmSim -destination 'generic/platform=iOS Simulator' -configuration Release CODE_SIGNING_ALLOWED=NO build -quiet

# The App Store build (README "App Store に出す"). TEAM is the Apple Developer Team ID.
# Release leaves out Fujifilm's LUTs (ADR 0010). Upload the archive from Xcode's Organizer.
archive:
	test -n "$(TEAM)" || { echo "usage: make archive TEAM=<Team ID>"; exit 1; }
	cd ios && xcodegen generate && xcodebuild -project FilmSim.xcodeproj -scheme FilmSim -destination 'generic/platform=iOS' -configuration Release -archivePath build/Irocam.xcarchive -allowProvisioningUpdates DEVELOPMENT_TEAM=$(TEAM) archive
