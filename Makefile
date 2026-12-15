# Hako 的构建入口。默认发布流程：按 ABI 分架构打三个独立 Release APK。
FLUTTER ?= flutter
APK_DIR := build/app/outputs/flutter-apk
ABIS := arm64-v8a armeabi-v7a x86_64

.DEFAULT_GOAL := apk
.PHONY: apk apk-preview apk-universal analyze test check release-check

# 默认：arm64-v8a / armeabi-v7a / x86_64 各一个独立 APK。
apk:
	rm -f $(APK_DIR)/*.apk $(APK_DIR)/*.apk.sha1
	$(FLUTTER) build apk --release --split-per-abi $(HAKO_BUILD_FLAGS)
	@set -eu; for abi in $(ABIS); do \
		apk=$(APK_DIR)/app-$$abi-release.apk; \
		[ -f "$$apk" ] || { echo "缺少 $$apk"; exit 1; }; \
		got=$$(unzip -Z1 "$$apk" 'lib/*' | cut -d/ -f2 | sort -u); \
		[ "$$got" = "$$abi" ] || { echo "$$apk 的 ABI 不符：$$got（期望 $$abi）"; exit 1; }; \
		echo "OK $$apk 仅含 $$abi"; \
	done
	@ls -lh $(APK_DIR)/*.apk

# 通用 APK：三套 ABI 打在一个包里，体积约 3 倍，仅在需要单包时使用。
apk-universal:
	rm -f $(APK_DIR)/*.apk $(APK_DIR)/*.apk.sha1
	$(FLUTTER) build apk --release
	@apk=$(APK_DIR)/app-release.apk; \
	 got=$$(unzip -Z1 "$$apk" 'lib/*' | cut -d/ -f2 | sort -u | tr '\n' ' '); \
	 [ "$$got" = "$(ABIS) " ] || { echo "$$apk 的 ABI 不符：$$got（期望 $(ABIS)）"; exit 1; }; \
	 echo "OK $$apk 含 $(ABIS)"
	@ls -lh $(APK_DIR)/*.apk

analyze:
	$(FLUTTER) analyze --no-pub --fatal-infos

test:
	$(FLUTTER) test --no-pub

check:
	git diff --check
	$(MAKE) analyze
	$(MAKE) test
	$(MAKE) -n apk

# 复用分架构构建和 ABI 校验。
apk-preview:
	$(MAKE) apk HAKO_BUILD_FLAGS="--dart-define=HAKO_CHANNEL=preview"

release-check:
	@grep -Eq '^version: [0-9]+\.[0-9]+\.[0-9]+([+-][0-9A-Za-z.-]+)?\+[0-9]+' pubspec.yaml || { echo "版本号格式无效"; exit 1; }
	@test -s CHANGELOG.md && grep -q 'Unreleased' CHANGELOG.md
	$(MAKE) check
