# 川源輸入法｜Sengen IME
# 本 Makefile 取代上游唯音的發行捷徑，避免不小心打包或安裝 vChewing.app。
# 上游完整版本請參考 UPSTREAM_SNAPSHOT.md 所列原始碼提交。
# 正式 App／PKG 仍僅在 Mac 本機建置、安裝與發行；獨立 Yukiba Swift 套件及 S4 合成 Release CLI 的 CI 見 .github/workflows/yukiba-engineering-ci.yml。
SHELL := /bin/bash
.DEFAULT_GOAL := help

.PHONY: help app setup final-app final-setup pkg both release test verify prepare lexiconModern assets clean pkg-signed install-release stg stg-storage-test stg-boundary-test stg-lifecycle-test

help:
	@echo "Sengen IME local App/PKG commands (research synthetic CI: GitHub Actions):"
	@echo "  make app       - build dist/s8-exclusive/Sengen.app"
	@echo "  make stg       - build-only isolated STG candidate (runtime blocked)"
	@echo "  make stg-storage-test - standalone synthetic Swift path contract"
	@echo "  make stg-boundary-test - reverse path and synthetic preference probe tests"
	@echo "  make stg-lifecycle-test - synthetic STG filesystem and plan tests (no installation)"
	@echo "  make setup     - historical beta diagnostic Setup ZIP (embedded PKG)"
	@echo "  make final-app - build fixed-asset 2.0.0 private final App"
	@echo "  make final-setup - package verified private final App (requires receipt SHA)"
	@echo "  make pkg/both  - compatibility aliases for make setup; no standalone PKG"
	@echo "  make test      - run Yukiba-exclusive product regression tests"
	@echo "  make verify    - run all local tests, then build Sengen.app"
	@echo "  make prepare   - guided Mac preflight, lexicon, tests, build, optional user install"
	@echo "  make release   - alias for local exclusive app build; not public release"
	@echo "  make clean     - remove local Sengen staging artifacts"

# 上游 LexiconAssetRelayPlugin 必須先拿到已產製的原廠辭典。
# 舊 Makefile 移除 lexiconModern 後會使整個 SwiftPM 測試／組建提早失敗。
# 保留單獨的 host-only 生成入口；正常編譯只在資產缺漏或版本改變時重新建置。
lexiconModern:
	$(MAKE) -C LexiconZone/LexiconBuildTrigger -f makefile collect COLLECT_DIR="$(CURDIR)/LexiconZone/Build"

assets:
	sh Scripts/ensure-lexicon-assets.sh "$(CURDIR)"
	bash Scripts/ensure-moe-assets.sh "$(CURDIR)"

app: assets
	bash Scripts/build-sengen-local.sh --app

setup: assets
	bash Scripts/build-sengen-local.sh --setup

final-app:
	bash Scripts/build-sengen-local.sh --private-final

final-setup:
	bash Scripts/build-sengen-local.sh --private-final-setup

pkg both: setup

stg:
	bash Scripts/build-sengen-s8-trial.sh --stg

stg-storage-test:
	bash Scripts/test-sengen-stg-storage.sh

stg-boundary-test:
	bash Scripts/test-sengen-stg-boundary.sh

stg-lifecycle-test:
	python3 -m unittest discover -s Scripts/tests -p 'test_sengen_stg_lifecycle.py' -v
	python3 -m unittest discover -s Scripts/tests -p 'test_sengen_stg_transaction.py' -v

release: app

# DEBUG retains synthetic memory clocks; the two product route flags match
# the Release candidate. Separate scratch paths prevent mixed build reuse.
PRODUCT_TEST_FLAGS := -Xswiftc -DSENGEN_S8_TRIAL -Xswiftc -DSENGEN_YUKIBA_EXCLUSIVE_BUILD

test: assets
	SENGEN_S8_TRIAL_BUILD=1 SENGEN_MOE_AUDIT_PATH="$(CURDIR)/Packages/vChewing_MainAssembly4Darwin/Sources/MainAssembly4Darwin/Resources/SengenMOEIndex.tsv" swift test --package-path Packages/vChewing_OSNeutral_LibVanguard --scratch-path "$(CURDIR)/Packages/vChewing_OSNeutral_LibVanguard/.build/s9-product-tests" $(PRODUCT_TEST_FLAGS) --filter 'Sengen|exclusive|YukibaLocalMemoryScope'
	SENGEN_S8_TRIAL_BUILD=1 swift test --package-path Packages/vChewing_MainAssembly4Darwin --scratch-path "$(CURDIR)/Packages/vChewing_MainAssembly4Darwin/.build/s9-product-tests" $(PRODUCT_TEST_FLAGS) --filter 'Sengen|sengenS8|sengenS87'
	SENGEN_S8_TRIAL_BUILD=1 swift test --package-path Packages/vChewing_CandidateWindow --scratch-path "$(CURDIR)/Packages/vChewing_CandidateWindow/.build/s9-product-tests" $(PRODUCT_TEST_FLAGS) --filter Sengen
	python3 -m unittest discover -s Scripts/tests -p 'test_sengen_product_build_entry.py' -v
	python3 -m unittest discover -s Scripts/tests -p 'test_sengen_stg_contract.py' -v

verify: test app

prepare:
	bash Scripts/prepare-sengen-test.sh

clean:
	rm -rf dist Build/Products/Release/Sengen.app

pkg-signed:
	@echo "Signed packaging locked pending S9.5 approval." >&2
	@exit 2

install-release:
	@echo "Automatic installation intentionally disabled. See docs/LOCAL_BUILD.md." >&2
	@exit 1
