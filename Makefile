# bakupu Meeting の .app を組み立てる。署名は既定で ad-hoc（SIGN_ID で証明書を選べる）。
MEETING_APP := dist/Meeting.app
MEETING_BUNDLE_ID := com.muramoto-co.bakupu-meeting
BIN_DIR = $(shell swift build -c release --show-bin-path)
SIGN_ID ?= -
sign_id = $(or $(strip $(1)),$(strip $(SIGN_ID)),-)

define copy_bundles
	mkdir -p "$(1)/Contents/Resources"
	find "$(BIN_DIR)" -maxdepth 1 -name '*.bundle' ! -name '*Tests.bundle' -exec cp -R {} "$(1)/Contents/Resources/" \;
	# swift build は .xcstrings を写すだけで訳の表（<言語>.lproj/Localizable.strings）を作らないことがあるので、ここで作る
	find "$(1)/Contents/Resources" -name '*.xcstrings' -print0 | while IFS= read -r -d '' f; do \
		xcrun xcstringstool compile "$$f" --output-directory "$$(dirname "$$f")" || exit 1; \
	done
endef

# テストも .app と同じく、バンドルの .xcstrings から訳の表を作ってから走らせる（作らないと文言を引くテストが鍵のまま返る）
define compile_strings
	find "$(1)" -maxdepth 2 -path '*.bundle/*' -name '*.xcstrings' -print0 | while IFS= read -r -d '' f; do \
		xcrun xcstringstool compile "$$f" --output-directory "$$(dirname "$$f")" || exit 1; \
	done
endef

.PHONY: build test meeting-app meeting-run clean

build:
	swift build

test:
	swift build --build-tests
	$(call compile_strings,$(shell swift build --show-bin-path))
	swift test --skip-build

meeting-app:
	swift build -c release --product BakupuMeeting
	swift build -c release --product meeting-mcp
	rm -rf "$(MEETING_APP)"
	mkdir -p "$(MEETING_APP)/Contents/MacOS"
	cp "$(BIN_DIR)/BakupuMeeting" "$(MEETING_APP)/Contents/MacOS/BakupuMeeting"
	cp "$(BIN_DIR)/meeting-mcp" "$(MEETING_APP)/Contents/MacOS/meeting-mcp"
	$(call copy_bundles,$(MEETING_APP))
	cp Support/Meeting-Info.plist "$(MEETING_APP)/Contents/Info.plist"
	codesign --force --sign "$(call sign_id,$(SIGN_ID))" --identifier "$(MEETING_BUNDLE_ID).meeting-mcp" "$(MEETING_APP)/Contents/MacOS/meeting-mcp"
	codesign --force --sign "$(call sign_id,$(SIGN_ID))" --identifier "$(MEETING_BUNDLE_ID)" "$(MEETING_APP)"
	@echo "built: $(MEETING_APP)"

meeting-run: meeting-app
	open "$(MEETING_APP)"

clean:
	rm -rf .build dist
