# SENGEN IME

**Let the engine adapt to the user, not the user to the engine.**

Sengen is a macOS Zhuyin input method for Taiwanese Traditional Chinese, developed by 川源文部院. It aims for natural text entry, simple interaction and lightweight on-device processing.

[繁體中文](README.md) · [User guide (Traditional Chinese)](docs/USER_GUIDE.md) · [Privacy](PRIVACY.md) · [Releases](https://github.com/yorkson99-dev/sengen-ime/releases)

## Release status

**2.3.2 (Build 96) | Stable release**

This UI maintenance patch refreshes the About pages, module diagram, branding and navigation animations, and displays shortcuts using the actual configured modifier. The 2.3.1 engine, R91 lexicon and input behavior remain unchanged. Normal composition stays on-device.

Download the universal [Setup ZIP](https://github.com/yorkson99-dev/sengen-ime/releases/tag/v2.3.2), extract it, and choose personal installation. App and Setup are ad hoc signed and not notarized; the embedded system PKG is unsigned. Cold activation may still take about a second; full physical Intel validation remains pending.

[Corresponding source](source/2.3.2/) · [Rebuild and relink guide](docs/REBUILD_2.3.2.md)

## Features and design

- Taiwanese Zhuyin composition, contextual candidate selection and dynamic segmentation.
- User-managed short- and long-term selection memory and personal dictionaries.
- Native candidate window, configurable Shift language switching and phrase creation.
- Local processing for normal composition, without requiring a cloud language model.

SENGEN is the input method, YUKIBA its semantic engine, and CHIHANE its integrated lexicon. The product aims to keep technical complexity away from the user. Full quantified accuracy and performance gates have not yet been demonstrated for release.

## Installation and feedback

Download the versioned Setup ZIP from the [2.3.2](https://github.com/yorkson99-dev/sengen-ime/releases/tag/v2.3.2). The ZIP contains arm64 and x86_64 binaries. Prefer personal installation. No Windows build is available.

Use [Issues](https://github.com/yorkson99-dev/sengen-ime/issues) for ordinary feedback, following the [reporting guide](CONTRIBUTING.md). For sensitive reports, see [SECURITY.md](SECURITY.md).

## Attribution and licensing

Sengen derives from [vChewing](https://github.com/vChewing/vChewing-macOS) and is not an official vChewing release. Applicable original authorship, copyrights and component licenses are retained. See [source and licensing information](SOURCE_AND_LICENSES.md) and [release history](CHANGELOG.md).

This repository contains versioned corresponding source and distribution documentation.
