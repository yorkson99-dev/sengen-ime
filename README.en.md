# SENGEN IME

**Let the engine adapt to the user, not the user to the engine.**

Sengen is a macOS Zhuyin input method for Taiwanese Traditional Chinese, developed by 川源文部院. It aims for natural text entry, simple interaction and lightweight on-device processing.

[繁體中文](README.md) · [User guide (Traditional Chinese)](docs/USER_GUIDE.md) · [Privacy](PRIVACY.md) · [Releases](https://github.com/yorkson99-dev/sengen-ime/releases)

## Release status

Version 2.0.0 (build 15) is being prepared for its first closed beta. A private universal candidate has been built. The first closed beta will use ad hoc signing, without Apple Developer ID or notarization. The maintainer approved source-level conditional admission and personal-installation scope; isolated-account installer and basic input testing passed. Actual source and installer delivery and GitHub download verification remain pending. No approved download is available yet.

## Features and design

- Taiwanese Zhuyin composition, contextual candidate selection and dynamic segmentation.
- User-managed short- and long-term selection memory and personal dictionaries.
- Native candidate window, configurable Shift language switching and phrase creation.
- Local processing for normal composition, without requiring a cloud language model.

SENGEN is the input method, YUKIBA its semantic engine, and CHIHANE its integrated lexicon. The product aims to keep technical complexity away from the user. Full quantified accuracy and performance gates have not yet been demonstrated for release.

## Installation and feedback

Once released, obtain the versioned SengenSetup ZIP from [Releases](https://github.com/yorkson99-dev/sengen-ime/releases). Both arm64 and x86_64 candidate binaries have been built; actual macOS support and hardware compatibility will be stated with the release. No Windows build is available. macOS may block unnotarized software; ad hoc signing does not authenticate the developer. Personal installation is preferred, and the unsigned embedded system PKG is subject to installation testing.

Use [Issues](https://github.com/yorkson99-dev/sengen-ime/issues) for ordinary feedback, following the [reporting guide](CONTRIBUTING.md). For sensitive reports, see [SECURITY.md](SECURITY.md).

## Attribution and licensing

Sengen derives from [vChewing](https://github.com/vChewing/vChewing-macOS) and is not an official vChewing release. Applicable original authorship, copyrights and component licenses are retained. See [source and licensing information](SOURCE_AND_LICENSES.md) and [release history](CHANGELOG.md).

This independent distribution repository currently contains preparation documents only, not a released binary or complete corresponding source.
