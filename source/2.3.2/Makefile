# 川源輸入法｜Sengen IME
# 本 Makefile 取代上游唯音的發行捷徑，避免不小心打包或安裝 vChewing.app。
# 上游完整版本請參考 docs/third-party/UPSTREAM_SNAPSHOT.md 所列原始碼提交。
# 正式 App／PKG 仍僅在 Mac 本機建置、安裝與發行；獨立 Yukiba Swift 套件及 S4 合成 Release CLI 的 CI 見 .github/workflows/yukiba-engineering-ci.yml。
SHELL := /bin/bash
.DEFAULT_GOAL := help

.PHONY: stage-close-check stage-close-gate-test t2-module-scope-test t2-r91-provider-test t2-recovery-test t2-ab-test t2-app t2-setup t2-functional-assets t2-language-assets t2-assets t2-assets-test public-21-app public-21-setup docs-check help app setup final-app final-setup t0m-app t0m-setup t1-app t1-setup t0m-test t1-test t0m-portable-test pkg both release test verify prepare lexiconModern assets clean pkg-signed install-release stg stg-storage-test stg-boundary-test stg-lifecycle-test

help:
	@echo "  make docs-check DOC_BASE=<SHA> DOC_HEAD=<SHA-or-tree> - documentation growth gate"
	@echo "  make stage-close-check STAGE=<ID> CLOSE_CANDIDATE=<SHA> CLOSE_RECEIPT=<Git path> CLOSE_ARTIFACT=<ZIP> - mandatory risk-scoped pre-closure gate (v2 receipt)"
	@echo "Sengen IME local App/PKG commands (research synthetic CI: GitHub Actions):"
	@echo "  make app       - build dist/s8-exclusive/Sengen.app"
	@echo "  make stg       - build-only isolated STG candidate (runtime blocked)"
	@echo "  make stg-storage-test - standalone synthetic Swift path contract"
	@echo "  make stg-boundary-test - reverse path and synthetic preference probe tests"
	@echo "  make stg-lifecycle-test - synthetic STG filesystem and plan tests (no installation)"
	@echo "  make setup     - historical beta diagnostic Setup ZIP (embedded PKG)"
	@echo "  make final-app - build fixed-asset 2.0.0 private final App"
	@echo "  make final-setup - package verified private final App (requires receipt SHA)"
	@echo "  make t0m-app/t0m-setup - explicit T0-M split candidate lane (requires stage metadata and fixed inputs)"
	@echo "  make t0m-portable-test - full portable Release suite (no fixed assets)"
	@echo "  make t0m-test - fixed split-asset product regression (Mac, no regeneration or install)"
	@echo "  make t1-test - fixed split-asset regression including T1 named cases (Mac, no install)"
	@echo "  make t1-app/t1-setup - explicit private 2.2.0 T1 split-asset lane (requires stage metadata and receipt)"
	@echo "  make t2-functional-assets/t2-language-assets/t2-assets - independent frozen asset preparation (no install)"
	@echo "  make t2-app/t2-setup - explicit private 2.3.0 lane; requires T2-Beta.N metadata and verified asset set"
	@echo "  make t2-ab-test - fixed R6 native A/B replay, no install"
	@echo "  make t2-recovery-test - fixed R6 portable recovery parity, no install"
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

public-21-app:
	SENGEN_PUBLIC_21=1 bash Scripts/build-sengen-local.sh --private-final

public-21-setup:
	SENGEN_PUBLIC_21=1 bash Scripts/build-sengen-local.sh --private-final-setup

t0m-app:
	SENGEN_PRIVATE_T0M=1 bash Scripts/build-sengen-local.sh --private-final

t0m-setup:
	SENGEN_PRIVATE_T0M=1 bash Scripts/build-sengen-local.sh --private-final-setup

t1-app:
	SENGEN_PRIVATE_T1=1 bash Scripts/build-sengen-local.sh --private-final

t1-setup:
	SENGEN_PRIVATE_T1=1 bash Scripts/build-sengen-local.sh --private-final-setup

# T2 independent source preparation; exclusive outputs, no old combined map.
# The assembled frozen stage is compatible with the current R6 relay.
T2_LANGUAGE_DIR ?= $(CURDIR)/LexiconZone/Build/t2-language
T2_FUNCTIONAL_DIR ?= $(CURDIR)/LexiconZone/Build/t2-functional
T2_ASSET_SET ?= t2-split
T2_ASSEMBLED_DIR ?= $(CURDIR)/LexiconZone/Build/$(T2_ASSET_SET)

.PHONY: public-23-app public-23-setup public-23-app-preflight public-23-setup-preflight
public-23-app:
	bash Scripts/build-sengen-local.sh --public-23-app

public-23-setup:
	bash Scripts/build-sengen-local.sh --public-23-setup

public-23-app-preflight:
	bash Scripts/build-sengen-local.sh --public-23-app-preflight

public-23-setup-preflight:
	bash Scripts/build-sengen-local.sh --public-23-setup-preflight

t2-app:
	SENGEN_CORE_TEST_SCOPE=all SENGEN_PRIVATE_T2=1 SENGEN_T2_ASSET_SET="$(T2_ASSET_SET)" bash Scripts/build-sengen-local.sh --private-final

t2-setup:
	SENGEN_CORE_TEST_SCOPE=all SENGEN_PRIVATE_T2=1 SENGEN_T2_ASSET_SET="$(T2_ASSET_SET)" bash Scripts/build-sengen-local.sh --private-final-setup

t2-functional-assets:
	mkdir -p "$(CURDIR)/LexiconZone/Build"
	python3 Scripts/prepare-t2-assets.py functional "$(T2_FUNCTIONAL_DIR)"

t2-language-assets:
	@test -n "$(T2_OWNER)" && test -n "$(T2_LEARNING)" && test -n "$(T2_MOE_ARCHIVE)" && test -n "$(T2_MOE_LICENSE)"
	mkdir -p "$(CURDIR)/LexiconZone/Build"
	python3 Scripts/prepare-t2-assets.py language "$(T2_LANGUAGE_DIR)" --owner "$(T2_OWNER)" --learning "$(T2_LEARNING)" --moe-archive "$(T2_MOE_ARCHIVE)" --moe-license "$(T2_MOE_LICENSE)"

t2-assets:
	python3 Scripts/prepare-t2-assets.py assemble "$(T2_ASSEMBLED_DIR)" --language "$(T2_LANGUAGE_DIR)" --functional "$(T2_FUNCTIONAL_DIR)"

t2-assets-test:
	python3 -m unittest discover -s Scripts/tests -p test_t2_independent_assets.py

# Manifest-only check; no native execution or private assets.
t2-module-scope-test:
	python3 Scripts/check-t2-module-scopes.py

# Fixed R91 stage only: full factory audit and 15 targeted manual choices.
# No install or modification of the chosen asset set or daily user data.
T2_R91_PROVIDER_SET ?= t2-split-r91
t2-r91-provider-test:
	@case "$(T2_R91_PROVIDER_SET)" in t2-split-r91|t2-split-r91-recovered) ;; *) exit 2 ;; esac
	@test "$$(uname -s)" = Darwin || { echo "R91 native provider requires macOS/CryptoKit"; exit 1; }
	python3 Scripts/prepare-t2-assets.py verify-set "$(T2_R91_PROVIDER_SET)"
	python3 Scripts/check-t2-module-scopes.py CoreTestScopes.test_r91_provider_graph
	@set -eu; tmp=$$(mktemp -d /tmp/sengen-r91.XXXXXX); \
	trap 'rm -rf "$$tmp"' EXIT; \
	python3 Scripts/prepare-t2-assets.py r91-provider-fixture "$$tmp/reach.json"; \
	status=0; \
	SENGEN_CORE_TEST_SCOPE=r91-provider SENGEN_YUKIBA_RUNTIME_BUILD=1 SENGEN_SPLIT_ASSETS=1 SENGEN_T1_R6_ASSETS=1 SENGEN_R91_ASSET_DIR="$(CURDIR)/LexiconZone/Build/$(T2_R91_PROVIDER_SET)" SENGEN_R93_REACH_FIXTURE="$$tmp/reach.json" swift test -c release --package-path Packages/SengenCore --scratch-path "$(CURDIR)/.build/t2-r91-provider-tests/$(T2_R91_PROVIDER_SET)" $(PRODUCT_TEST_FLAGS) -Xswiftc -DSENGEN_SPLIT_ASSETS -Xswiftc -DSENGEN_T1_R6_ASSETS --filter 'r93PrivateAssetCandidateReachability|r99PrivateAssetFactoryCoverage' > "$$tmp/test.log" 2>&1 || status=$$?; \
	cat "$$tmp/test.log"; test "$$status" -eq 0; \
	grep -F 'R99_FACTORY_COVERAGE 241917/241917 keys=134752' "$$tmp/test.log"; \
	grep -F 'R99_MANUAL_SELECTION 15/15' "$$tmp/test.log"

# Detached, read-only A/B comparison; no staging, install, or live data writes.
T2_AB_STAGE ?= $(CURDIR)/LexiconZone/Build/t1-r6-split
T2_AB_LOCAL ?= $(HOME)/Library/Application Support/Sengen/YukibaResearch/local.json
T2_AB_FICTION ?= $(HOME)/Library/Application Support/Sengen/YukibaResearch/fiction.json
T2_AB_CATALOG ?=

t2-ab-test:
	python3 Scripts/prepare-t1-r6-assets.py --verify-stage "$(T2_AB_STAGE)"
	SENGEN_YUKIBA_RUNTIME_BUILD=1 SENGEN_SPLIT_ASSETS=1 SENGEN_T1_R6_ASSETS=1 swift run -c release --package-path Packages/SengenYukibaBridge --scratch-path "$(CURDIR)/.build/t2-ab-replay" $(PRODUCT_TEST_FLAGS) -Xswiftc -DSENGEN_SPLIT_ASSETS -Xswiftc -DSENGEN_T1_R6_ASSETS YukibaS5AReachability --t2-ab "$(T2_AB_STAGE)" "$(T2_AB_LOCAL)" "$(T2_AB_FICTION)" $(if $(strip $(T2_AB_CATALOG)),"$(T2_AB_CATALOG)",)

# Normal Session versus detached preview; no IMK or live user-data writes.
t2-recovery-test:
	python3 Scripts/prepare-t1-r6-assets.py --verify-stage "$(T2_AB_STAGE)"
	SENGEN_CORE_TEST_SCOPE=t2-k SENGEN_YUKIBA_RUNTIME_BUILD=1 SENGEN_SPLIT_ASSETS=1 SENGEN_T1_R6_ASSETS=1 SENGEN_T2_RECOVERY_STAGE="$(T2_AB_STAGE)" swift test -c release --package-path Packages/SengenCore --scratch-path "$(CURDIR)/.build/t2-recovery-tests" $(PRODUCT_TEST_FLAGS) -Xswiftc -DSENGEN_SPLIT_ASSETS -Xswiftc -DSENGEN_T1_R6_ASSETS --filter 'SengenZhuyin|recoveryNormalSessionParity'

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
PRODUCT_TEST_FLAGS := -Xswiftc -DSENGEN_YUKIBA_RUNTIME -Xswiftc -DSENGEN_YUKIBA_EXCLUSIVE_BUILD

test: assets
	SENGEN_CORE_TEST_SCOPE=all SENGEN_YUKIBA_RUNTIME_BUILD=1 SENGEN_MOE_AUDIT_PATH="$(CURDIR)/Packages/SengenMacOS/Sources/SengenMacOS/Resources/SengenMOEIndex.tsv" swift test --package-path Packages/SengenCore --scratch-path "$(CURDIR)/Packages/SengenCore/.build/s9-product-tests" $(PRODUCT_TEST_FLAGS) --filter 'Sengen|exclusive|YukibaLocalMemoryScope'
	SENGEN_YUKIBA_RUNTIME_BUILD=1 swift test --package-path Packages/SengenMacOS --scratch-path "$(CURDIR)/Packages/SengenMacOS/.build/s9-product-tests" $(PRODUCT_TEST_FLAGS) --filter 'Sengen|sengenS8|sengenS87'
	SENGEN_YUKIBA_RUNTIME_BUILD=1 swift test --package-path Packages/SengenCandidateUI --scratch-path "$(CURDIR)/Packages/SengenCandidateUI/.build/s9-product-tests" $(PRODUCT_TEST_FLAGS) --filter Sengen
	python3 -m unittest discover -s Scripts/tests -p 'test_sengen_product_build_entry.py' -v
	python3 -m unittest discover -s Scripts/tests -p 'test_sengen_stg_contract.py' -v

# T0-M 的測試入口不重製、下載或覆寫固定資產；缺件即停止。
# 可攜套件使用 Release；產品測例沿用 DEBUG 合成時鐘與正式路由／分離資產旗標。
t0m-portable-test:
	swift test --package-path Packages/SengenPlatformContract --configuration release --scratch-path "$(CURDIR)/.build/t0m-tests/portable"

T0M_CORE_TEST_FILTER := Sengen|exclusive|YukibaLocalMemoryScope|test_IH_InputMode|YukibaBaseCoreTests
T1_CORE_TEST_FILTER := $(T0M_CORE_TEST_FILTER)|fullAndDecayedWholeMemoryActuallyChangeLexicalWinner|exactMissAdmitsBoundedGeneralWholeFallback|exclusiveUnreachableMemoryDoesNotSuppressLaterLegalMemory|manualEvidenceFollowsOriginalNodeNotRepeatedSurface|manualGlyphEligibilityAndAtomicExplicitWordRevision|manualWordRevisionWithoutLegalSurvivingGlyphPreservesOriginalGrid|negativePrefixScalarBoundariesAndNestedWeightsAreSegmentationIndependent|negativePrefixDefersPartialLearnedLockOnlyInMatchingContext|internalNegativePrefixOnlyPenalizesMatchingActualLeftPath|exclusiveNegativePrefixAcrossSplitAndCrossingEdges|exclusiveNegativePrefixIsSoftAndPreservesManualSelection|exclusiveContextFragmentOutranksOverlappingGeneralMemoryAndGlyphBias|unreachableContextualFragmentDoesNotSuppressSameSpanGeneralMemory|negativeManagementDeletesOnlyDisplayedEventAndSurvivesReopen|nativePathSwitchFlushesOriginalAndDoesNotImportIntoDestination|wholeContextKeepsGeneralFragmentForExactMissOrDecay|contextualFragmentKeepsSameSpanGeneralFallback|nativeCommitTokenIsTransientAndBoundToStore|staleImportAcrossProfiles|rejectedCorpusRootInvalidatesOldIndex|danglingCorpusLinkRejected|staleBatchDeletionPreservesDisk|batchDeletionAcrossProfiles|verifiedNegativeStoreIsBoundedIsolatedAndReversible|internalNegativeStoreRoundTripsAndRemainsSeparateFromHostContext|verifiedManualClockRollbackPreservesPendingAndLearnedMemory|internalManualRejectionCommitsAndPersistsWithoutHostSuffix|movedManualWordCommitUsesOriginalSelectionIdentity|verifiedContextManualCommitDoesNotOverwriteGeneralMemory|candidateWindowManualGlyphRejoinsWithoutConsolidatingNeighbours|deletingPartOfRejoinedWordDoesNotInventManualLocks|sequentialNativeCandidateConfirmationsKeepEarlierGlyphs|rejectedNativeWordRevisionDoesNotFallBackToConsolidation|structuralEditPreservesSurvivingManualWordGlyphs|structuralEditRejectsMissingSurvivingGlyphWithoutLosingWord|overlappingMultiwordSelectionPreservesOutsideManualGlyphs|overlappingWordSelectionBridgesTwoManualWordsAtomically|commitKeyRequiresVerifiedPrefixContext|rejectionRequiresRealContextualManualChange|singleGlyphRejectionNeedsVerifiedUnchangedPrefixWord|internalRejectionUsesActualUnchangedLeftPrefix|prefixStatePreservesLowerScoringAlternativeAndBoundedFallback|admittedRareReadingsDoNotLearnOrRecall|technicalGeneralizationCandidateIsReachable|largeCandidateNodeManualSelection|r6Beta3ActualCandidateCommit|r6StagedAdmissionAndRealSupply
T0M_MAC_TEST_FILTER := Sengen|sengenS8|sengenS87
T1_MAC_TEST_FILTER := $(T0M_MAC_TEST_FILTER)|lexiconRollbackReloadFailureIsNotReportedAsRestored

# T1 final regression uses the actual staged R6 asset set, never the old MOE index.
t1-test:
	@test "$$(uname -s)" = Darwin || (echo "T1 product tests require macOS; use t0m-portable-test for the portable package." >&2; exit 2)
	python3 Scripts/prepare-t1-r6-assets.py --verify-stage "$(CURDIR)/LexiconZone/Build/t1-r6-split"
	$(MAKE) t0m-portable-test
	SENGEN_YUKIBA_RUNTIME_BUILD=1 SENGEN_SPLIT_ASSETS=1 SENGEN_T1_R6_ASSETS=1 swift test --package-path Packages/SengenYukibaBridge --scratch-path "$(CURDIR)/.build/t1-r6-tests/bridge" $(PRODUCT_TEST_FLAGS) -Xswiftc -DSENGEN_SPLIT_ASSETS -Xswiftc -DSENGEN_T1_R6_ASSETS
	SENGEN_CORE_TEST_SCOPE=all SENGEN_YUKIBA_RUNTIME_BUILD=1 SENGEN_SPLIT_ASSETS=1 SENGEN_T1_R6_ASSETS=1 SENGEN_R6_STAGE="$(CURDIR)/LexiconZone/Build/t1-r6-split" SENGEN_MOE_AUDIT_PATH="$(CURDIR)/LexiconZone/Build/t1-r6-split/MOE/SengenMOEIndex.tsv" swift test --package-path Packages/SengenCore --scratch-path "$(CURDIR)/.build/t1-r6-tests/core" $(PRODUCT_TEST_FLAGS) -Xswiftc -DSENGEN_SPLIT_ASSETS -Xswiftc -DSENGEN_T1_R6_ASSETS --filter '$(T1_CORE_TEST_FILTER)'
	SENGEN_YUKIBA_RUNTIME_BUILD=1 SENGEN_SPLIT_ASSETS=1 SENGEN_T1_R6_ASSETS=1 swift test --package-path Packages/SengenMacOS --scratch-path "$(CURDIR)/.build/t1-r6-tests/macos" $(PRODUCT_TEST_FLAGS) -Xswiftc -DSENGEN_SPLIT_ASSETS -Xswiftc -DSENGEN_T1_R6_ASSETS --filter '$(T1_MAC_TEST_FILTER)'
	SENGEN_YUKIBA_RUNTIME_BUILD=1 SENGEN_SPLIT_ASSETS=1 SENGEN_T1_R6_ASSETS=1 swift test --package-path Packages/SengenCandidateUI --scratch-path "$(CURDIR)/.build/t1-r6-tests/candidate-ui" $(PRODUCT_TEST_FLAGS) -Xswiftc -DSENGEN_SPLIT_ASSETS -Xswiftc -DSENGEN_T1_R6_ASSETS --filter Sengen
	python3 -m unittest discover -s Scripts/tests -p 'test_sengen_product_build_entry.py' -v
	python3 -m unittest discover -s Scripts/tests -p 'test_sengen_stg_contract.py' -v
	python3 Scripts/audit-retired-homa-module.py

t0m-test:
	@test "$$(uname -s)" = Darwin || (echo "T0-M product tests require macOS; use t0m-portable-test for the portable package." >&2; exit 2)
	python3 -c 'import hashlib,pathlib,sys; p=pathlib.Path(sys.argv[1]); sys.exit(0 if p.is_file() and not p.is_symlink() and hashlib.sha256(p.read_bytes()).hexdigest()==sys.argv[2] else "Fixed MOE index missing or fingerprint mismatch")' "$(CURDIR)/Packages/SengenMacOS/Sources/SengenMacOS/Resources/SengenMOEIndex.tsv" 2378be9352edf05001e30c98cc154a12fe0d6a78faa6beec2578d00775159910
	node Scripts/sengen-split-t0-assets.mjs --verify-split-directory "$(CURDIR)/LexiconZone/Build/VanguardFactoryDict4Typing.txtMap" "$(CURDIR)/LexiconZone/Build/t0m-split"
	$(MAKE) t0m-portable-test
	SENGEN_YUKIBA_RUNTIME_BUILD=1 SENGEN_SPLIT_ASSETS=1 swift test --package-path Packages/SengenYukibaBridge --scratch-path "$(CURDIR)/.build/t0m-tests/bridge" $(PRODUCT_TEST_FLAGS) -Xswiftc -DSENGEN_SPLIT_ASSETS
	SENGEN_CORE_TEST_SCOPE=all SENGEN_YUKIBA_RUNTIME_BUILD=1 SENGEN_SPLIT_ASSETS=1 SENGEN_MOE_AUDIT_PATH="$(CURDIR)/Packages/SengenMacOS/Sources/SengenMacOS/Resources/SengenMOEIndex.tsv" swift test --package-path Packages/SengenCore --scratch-path "$(CURDIR)/.build/t0m-tests/core" $(PRODUCT_TEST_FLAGS) -Xswiftc -DSENGEN_SPLIT_ASSETS --filter '$(T0M_CORE_TEST_FILTER)'
	SENGEN_YUKIBA_RUNTIME_BUILD=1 SENGEN_SPLIT_ASSETS=1 swift test --package-path Packages/SengenMacOS --scratch-path "$(CURDIR)/.build/t0m-tests/macos" $(PRODUCT_TEST_FLAGS) -Xswiftc -DSENGEN_SPLIT_ASSETS --filter '$(T0M_MAC_TEST_FILTER)'
	SENGEN_YUKIBA_RUNTIME_BUILD=1 SENGEN_SPLIT_ASSETS=1 swift test --package-path Packages/SengenCandidateUI --scratch-path "$(CURDIR)/.build/t0m-tests/candidate-ui" $(PRODUCT_TEST_FLAGS) -Xswiftc -DSENGEN_SPLIT_ASSETS --filter Sengen
	python3 -m unittest discover -s Scripts/tests -p 'test_sengen_product_build_entry.py' -v
	python3 -m unittest discover -s Scripts/tests -p 'test_sengen_stg_contract.py' -v
	python3 Scripts/audit-retired-homa-module.py

verify: test app

prepare:
	bash Scripts/prepare-sengen-test.sh

clean:
	rm -rf dist Build/Products/Release/Sengen.app

pkg-signed:
	@echo "Signed packaging locked pending S9.5 approval." >&2
	@exit 2

install-release:
	@echo "Automatic installation intentionally disabled. See docs/DEVELOPMENT.md." >&2
	@exit 1

# 文件治理：比較 Git tree，不安裝、不建置資產、不觸發 CI。
DOC_HEAD ?= HEAD
DOC_EVIDENCE ?=
DOC_APPROVED ?=
docs-check:
	@test -n "$(DOC_BASE)" || (echo "DOC_BASE is required (previous round HEAD)" >&2; exit 2)
	python3 Scripts/check-document-growth.py --base "$(DOC_BASE)" --head "$(DOC_HEAD)" $(foreach path,$(DOC_EVIDENCE),--evidence "$(path)") $(foreach path,$(DOC_APPROVED),--approved-doc "$(path)")

# Current STG shares product Release flags and split assets. Mutations require
# explicit local permission in addition to the pinned artifact fingerprint.
.PHONY: stg-app stg-verify stg-update stg-rollback stg-remove stg-acceptance
stg-app:
	bash Scripts/build-sengen-s8-trial.sh --stg-runtime

stg-verify stg-update stg-rollback stg-remove stg-acceptance:
	python3 Scripts/sengen-stg-channel.py $(@:stg-%=%) --expect-sha256 "$(STG_SHA256)" $(if $(STG_CANDIDATE),--candidate "$(STG_CANDIDATE)") $(if $(filter 1,$(STG_AUTHORIZE)),--authorize-local-stg) $(if $(STG_SCENARIO),--scenario "$(STG_SCENARIO)")

# Mandatory pre-closure evidence gate; not part of ordinary Beta build.
stage-close-check:
	python3 Scripts/check-stage-closure.py --stage "$(STAGE)" --candidate "$(CLOSE_CANDIDATE)" --receipt "$(CLOSE_RECEIPT)" --artifact "$(CLOSE_ARTIFACT)"

stage-close-gate-test:
	python3 -m unittest discover -s Scripts/tests -p test_stage_closure.py -v
