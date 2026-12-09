# 川源輸入法｜Sengen IME
# 本 Makefile 取代上游唯音的發行捷徑，避免不小心打包或安裝 vChewing.app。
# 上游完整版本請參考 docs/third-party/UPSTREAM_SNAPSHOT.md 所列原始碼提交。
# 正式 App／PKG 仍僅在 Mac 本機建置、安裝與發行；獨立 Yukiba Swift 套件及 S4 合成 Release CLI 的 CI 見 .github/workflows/yukiba-engineering-ci.yml。
SHELL := /bin/bash
.DEFAULT_GOAL := help

.PHONY: public-21-app public-21-setup docs-check help app setup final-app final-setup t0m-app t0m-setup t1-app t1-setup t0m-test t1-test t0m-portable-test pkg both release test verify prepare lexiconModern assets clean pkg-signed install-release stg stg-storage-test stg-boundary-test stg-lifecycle-test

help:
	@echo "  make docs-check DOC_BASE=<SHA> DOC_HEAD=<SHA-or-tree> - documentation growth gate"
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
	SENGEN_YUKIBA_RUNTIME_BUILD=1 SENGEN_MOE_AUDIT_PATH="$(CURDIR)/Packages/SengenMacOS/Sources/SengenMacOS/Resources/SengenMOEIndex.tsv" swift test --package-path Packages/SengenCore --scratch-path "$(CURDIR)/Packages/SengenCore/.build/s9-product-tests" $(PRODUCT_TEST_FLAGS) --filter 'Sengen|exclusive|YukibaLocalMemoryScope'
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
	SENGEN_YUKIBA_RUNTIME_BUILD=1 SENGEN_SPLIT_ASSETS=1 SENGEN_T1_R6_ASSETS=1 SENGEN_R6_STAGE="$(CURDIR)/LexiconZone/Build/t1-r6-split" SENGEN_MOE_AUDIT_PATH="$(CURDIR)/LexiconZone/Build/t1-r6-split/MOE/SengenMOEIndex.tsv" swift test --package-path Packages/SengenCore --scratch-path "$(CURDIR)/.build/t1-r6-tests/core" $(PRODUCT_TEST_FLAGS) -Xswiftc -DSENGEN_SPLIT_ASSETS -Xswiftc -DSENGEN_T1_R6_ASSETS --filter '$(T1_CORE_TEST_FILTER)'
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
	SENGEN_YUKIBA_RUNTIME_BUILD=1 SENGEN_SPLIT_ASSETS=1 SENGEN_MOE_AUDIT_PATH="$(CURDIR)/Packages/SengenMacOS/Sources/SengenMacOS/Resources/SengenMOEIndex.tsv" swift test --package-path Packages/SengenCore --scratch-path "$(CURDIR)/.build/t0m-tests/core" $(PRODUCT_TEST_FLAGS) -Xswiftc -DSENGEN_SPLIT_ASSETS --filter '$(T0M_CORE_TEST_FILTER)'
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

.PHONY: public-22-app public-22-setup
public-22-app:
	SENGEN_PUBLIC_22=1 bash Scripts/build-sengen-local.sh --private-final

public-22-setup:
	SENGEN_PUBLIC_22=1 bash Scripts/build-sengen-local.sh --private-final-setup
