BUILD := build
APP := $(BUILD)/Build/Products/Release/Clip.app
XCODEBUILD := xcodebuild -quiet -project Clip.xcodeproj -scheme Clip -derivedDataPath $(BUILD) -destination 'platform=macOS,arch=arm64'

.PHONY: app test install project clean

project:
	xcodegen generate --quiet

# -quiet n'affiche que les warnings et les erreurs : la moindre ligne « warning: » fait échouer le build.
app: project
	@mkdir -p $(BUILD)
	@$(XCODEBUILD) -configuration Release build > $(BUILD)/build.log 2>&1; status=$$?; cat $(BUILD)/build.log; \
	if [ $$status -ne 0 ]; then exit $$status; fi; \
	if grep -q "warning:" $(BUILD)/build.log; then echo "Échec : le build contient des warnings."; exit 1; fi; \
	echo "Build OK : $(APP)"

# ONLY=nomDuTest (dans HistoryTests) ou ONLY=Suite/nomDuTest, sans parenthèses, plusieurs séparés par des virgules.
comma := ,
ONLY_TESTING = $(foreach test,$(subst $(comma), ,$(ONLY)),'-only-testing:ClipTests/$(if $(findstring /,$(test)),$(test),HistoryTests/$(test))()')

# Les tests sont signés ad hoc : ils n'ont pas besoin du certificat, et une session ssh n'accède pas au trousseau.
test: project
	@mkdir -p $(BUILD)
	@rm -rf $(BUILD)/test.xcresult
	@$(XCODEBUILD) -configuration Debug CODE_SIGN_IDENTITY=- -resultBundlePath $(BUILD)/test.xcresult test $(ONLY_TESTING) > $(BUILD)/test.log 2>&1; status=$$?; \
	grep -E "error:|warning:" $(BUILD)/test.log; \
	xcrun xcresulttool get test-results summary --path $(BUILD)/test.xcresult 2>/dev/null \
	  | python3 -I -c "import json,sys; d=json.load(sys.stdin); print(d['result'], '-', d['passedTests'], 'réussis,', d['failedTests'], 'échoués sur', d['totalTestCount']); [print('  ✗', f['testName'], ':', f['failureText']) for f in d.get('testFailures', [])]"; \
	if [ $$status -ne 0 ]; then tail -n 12 $(BUILD)/test.log; fi; \
	exit $$status

install: app
	-@pkill -x Clip; sleep 0.5
	@rm -rf /Applications/Clip.app
	@ditto "$(APP)" /Applications/Clip.app
	@open /Applications/Clip.app
	@echo "Installé dans /Applications/Clip.app"

clean:
	rm -rf $(BUILD)
