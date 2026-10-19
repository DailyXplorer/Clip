BUILD := build
APP := $(BUILD)/Build/Products/Release/Clip.app
XCODEBUILD := xcodebuild -quiet -project Clip.xcodeproj -scheme Clip -derivedDataPath $(BUILD) -destination 'platform=macOS,arch=arm64'

.PHONY: app test install project clean

project:
	xcodegen generate --quiet

# -quiet prints only warnings and errors: a single "warning:" line fails the build.
app: project
	@mkdir -p $(BUILD)
	@$(XCODEBUILD) -configuration Release build > $(BUILD)/build.log 2>&1; status=$$?; cat $(BUILD)/build.log; \
	if [ $$status -ne 0 ]; then exit $$status; fi; \
	if grep -q "warning:" $(BUILD)/build.log; then echo "Failed: the build has warnings."; exit 1; fi; \
	echo "Build OK : $(APP)"

# ONLY=testName (in HistoryTests) or ONLY=Suite/testName, without parentheses, several separated by commas.
comma := ,
ONLY_TESTING = $(foreach test,$(subst $(comma), ,$(ONLY)),'-only-testing:ClipTests/$(if $(findstring /,$(test)),$(test),HistoryTests/$(test))()')

# Tests are signed ad hoc: they don't need the certificate, and an ssh session can't reach the keychain.
test: project
	@mkdir -p $(BUILD)
	@rm -rf $(BUILD)/test.xcresult
	@$(XCODEBUILD) -configuration Debug CODE_SIGN_IDENTITY=- -resultBundlePath $(BUILD)/test.xcresult test $(ONLY_TESTING) > $(BUILD)/test.log 2>&1; status=$$?; \
	grep -E "error:|warning:" $(BUILD)/test.log; \
	xcrun xcresulttool get test-results summary --path $(BUILD)/test.xcresult 2>/dev/null \
	  | python3 -I -c "import json,sys; d=json.load(sys.stdin); print(d['result'], '-', d['passedTests'], 'passed,', d['failedTests'], 'failed of', d['totalTestCount']); [print('  ✗', f['testName'], ':', f['failureText']) for f in d.get('testFailures', [])]"; \
	if [ $$status -ne 0 ]; then tail -n 12 $(BUILD)/test.log; fi; \
	exit $$status

install: app
	-@pkill -x Clip; sleep 0.5
	@rm -rf /Applications/Clip.app
	@ditto "$(APP)" /Applications/Clip.app
	@open /Applications/Clip.app
	@echo "Installed in /Applications/Clip.app"

clean:
	rm -rf $(BUILD)
